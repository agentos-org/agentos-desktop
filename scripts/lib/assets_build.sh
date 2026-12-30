#!/bin/bash
# lib/assets_build.sh
# Shared library that builds the contents of assets/bin (binaries and bundled apps). It is sourced by
#   - scripts/build_assets.sh (used by scripts/setup.sh and for local debug builds)
#   - scripts/build_macos.sh  (release build: the same phase functions, followed by flutter build / codesign / DMG / appcast)
# so that setup never has to run the release script.
#
# The caller must define SCRIPT_DIR (the scripts/ directory) and PROJECT_DIR before sourcing, and may override the defaults
# below after sourcing (argument parsing). The library does not change shell options (set -e / pipefail belong to the caller).
#
# Compatible with the macOS default bash 3.2 (no associative arrays)

# ============================================================================
# Colors and formatting
# ============================================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# ============================================================================
# Global variables
# ============================================================================
PARENT_DIR="$(dirname "$PROJECT_DIR")"
ASSETS_BIN="$PROJECT_DIR/assets/bin"
PLATFORM="darwin-arm64"
# The Harness (engine repository: server/runtime, web UI, Codex / DeepSeek engines) is a submodule under packages/.
HARNESS_SUBMODULE_PATH="packages/agentos-harness"
HARNESS_ROOT="$PROJECT_DIR/$HARNESS_SUBMODULE_PATH"

# Common build preflight functions (Dart SDK version / Harness workspace)
# shellcheck source=../build_preflight.sh
source "$SCRIPT_DIR/build_preflight.sh"

# Source layout helpers: resolve_src_dir picks the git submodule (apps/ or packages/) when it is initialised
# and falls back to the sibling directory ../<name> (../opentool-hub/<name> for the OpenTool repositories).
# Override with AGENTOS_SRC_MODE=auto|submodule|sibling.
# shellcheck source=src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

# Option defaults (the callers parse their arguments into these variables)
SKIP_PULL=false
SKIP_BINARIES=false
SKIP_TOOLS=false            # skip agent_server / opentool CLI / daemon (harness_server is controlled by SKIP_HARNESS_SERVER)
SKIP_HARNESS_SERVER=false
SKIP_APPS=false
SKIP_APP_LIST=""
SKIP_BUILD=false
FAIL_ON_PULL_ERROR=true
NO_PUB=false
# Explicitly specified Flutter SDK root directory (--flutter-sdk takes precedence over the environment variable FLUTTER_SDK)
FLUTTER_SDK_OVERRIDE="${FLUTTER_SDK:-}"

PULLED_REPOS=""
PULLED_COUNT=0

# ============================================================================
# Utility functions
# ============================================================================
log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }

# Conspicuous hint when git pull fails
log_git_pull_failed_banner() {
  local repo_name="$1"
  local branch="$2"
  local repo_path="$3"
  echo ""
  echo -e "${BOLD}${RED}========================================================================${NC}"
  echo -e "${BOLD}${RED}  GIT PULL FAILED${NC}"
  echo -e "${BOLD}${RED}  Repo: ${repo_name}${NC}  ${BOLD}${RED}Branch: ${branch}${NC}"
  echo -e "${BOLD}${RED}  Path: ${repo_path}${NC}"
  echo -e "${BOLD}${RED}========================================================================${NC}"
  echo ""
}

log_step() {
  echo ""
  echo -e "${BOLD}${CYAN}========================================${NC}"
  echo -e "${BOLD}${CYAN}  $1${NC}"
  echo -e "${BOLD}${CYAN}========================================${NC}"
  echo ""
}

is_app_skipped() {
  local app_id="$1"
  echo "$SKIP_APP_LIST" | grep -qF "|${app_id}|" 2>/dev/null
}

is_repo_pulled() {
  local path="$1"
  echo "$PULLED_REPOS" | grep -qF "|${path}|" 2>/dev/null
}

mark_repo_pulled() {
  local path="$1"
  PULLED_REPOS="${PULLED_REPOS}|${path}|"
  PULLED_COUNT=$((PULLED_COUNT + 1))
}

# ============================================================================
# git_pull_repo: run pull on a single git repository
#   Argument: $1 = absolute path of the repository
# ============================================================================
git_pull_repo() {
  local repo_path
  repo_path="$(cd "$1" 2>/dev/null && pwd)" || return 1

  if is_repo_pulled "$repo_path"; then
    return 0
  fi

  # A submodule is pinned to the commit recorded in this repository: pulling would move it and dirty the superproject.
  # Use scripts/bump_submodule.sh to update the pin deliberately.
  if is_submodule_checkout "$repo_path"; then
    mark_repo_pulled "$repo_path"
    log_info "Submodule is pinned, skipping git pull: $(basename "$repo_path") (update it with scripts/bump_submodule.sh)"
    return 0
  fi

  if [ ! -d "$repo_path/.git" ]; then
    log_warn "Not a git repository, skipping: $repo_path"
    return 0
  fi

  # A detached HEAD (such as a Jenkins / CI pinned-version checkout) has no branch to pull: the version is decided by the checkout side,
  # so the pull is skipped to avoid `git pull origin ""` failing; it is only recorded as handled and not counted in the "repositories pulled" count
  local current_branch
  current_branch="$(git -C "$repo_path" branch --show-current 2>/dev/null)"
  if [ -z "$current_branch" ]; then
    PULLED_REPOS="${PULLED_REPOS}|${repo_path}|"
    log_warn "detached HEAD (pinned checkout), skipping git pull: $(basename "$repo_path") @ $(git -C "$repo_path" rev-parse --short HEAD 2>/dev/null)"
    return 0
  fi

  mark_repo_pulled "$repo_path"

  local repo_name
  repo_name="$(basename "$repo_path")"
  log_info "Pulling latest code: ${BOLD}$repo_name${NC} ($repo_path)"

  pushd "$repo_path" > /dev/null
  local branch
  branch="$(git branch --show-current)"

  # Reset lockfiles that get rewritten automatically during the build to the git version, to avoid local modifications causing pull conflicts
  #   pubspec.lock (dart/flutter pub get), package-lock.json (npm install), pnpm-lock.yaml (pnpm install)
  local lock_file
  for lock_file in pubspec.lock package-lock.json pnpm-lock.yaml; do
    if [ -f "$lock_file" ] && ! git diff --quiet -- "$lock_file" 2>/dev/null; then
      log_info "  Resetting $lock_file to the git version: $repo_name"
      git checkout -- "$lock_file" 2>/dev/null || true
    fi
  done

  local pull_out pull_status
  set +e
  pull_out="$(git pull origin "$branch" 2>&1)"
  pull_status=$?
  set -e
  while IFS= read -r line; do echo "  $line"; done <<< "$pull_out"

  if [ "$pull_status" -ne 0 ]; then
    log_git_pull_failed_banner "$repo_name" "$branch" "$repo_path"
    if [ "$FAIL_ON_PULL_ERROR" = true ]; then
      log_error "git pull failed and FAIL_ON_PULL_ERROR=true, aborting the build"
      popd > /dev/null
      exit 1
    fi
  fi
  popd > /dev/null
}

# ============================================================================
# pull_local_deps: recursively resolve the path dependencies in pubspec.yaml and pull them
#   Argument: $1 = absolute path of the project directory
# ============================================================================
pull_local_deps() {
  local project_dir
  project_dir="$(cd "$1" 2>/dev/null && pwd)" || return 1

  local pubspec="$project_dir/pubspec.yaml"
  if [ ! -f "$pubspec" ]; then
    return 0
  fi

  local dep_paths=""
  while IFS= read -r line; do
    case "$line" in
      *path:*)
        local rel_path
        rel_path="$(echo "$line" | sed 's/.*path:[[:space:]]*//' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//' | tr -d "'" | tr -d '"')"
        if [ -n "$rel_path" ]; then
          local abs_path
          abs_path="$(cd "$project_dir" && cd "$rel_path" 2>/dev/null && pwd)" || continue
          dep_paths="$dep_paths $abs_path"
        fi
        ;;
    esac
  done < "$pubspec"

  for dep_path in $dep_paths; do
    git_pull_repo "$dep_path"
    pull_local_deps "$dep_path"
  done
}

# ============================================================================
# Submodule bump + sync (release scripts only)
#   git_pull_repo never moves a submodule, and the `git pull` of this repository does not update submodules either (unless
#   submodule.recurse is configured). The release scripts run, in this order:
#     1. only with --pull: git pull of this repository and of the local path dependencies (git_pull_repo / pull_local_deps);
#     2. only with --bump: assets_bump_submodules moves the pin of every submodule to the tip of the branch it tracks
#        (bump_submodule.sh --all), except the ones a release build never uses (ASSETS_BUMP_EXCLUDES): the new pins are checked
#        out and staged in this repository (never committed). A release is built from the pins that are committed, so this is
#        a deliberate maintainer action and never the default;
#     3. always: assets_sync_submodules checks out the commits this repository pins now for every submodule the run builds
#        from, and initialises the ones that are not checked out yet (a no-op for what the bump has just moved).
#   scripts/setup.sh has its own submodule stage and scripts/build_assets.sh never pulls, so neither calls these.
#   The Harness (and its nested engines) is handled by assets_init_harness, the OpenTool server sources are not needed by a
#   release build (the .ots files are built by scripts/build_opentool_servers.sh).
# ============================================================================

# Submodules that a release build never uses: they are neither fetched, initialised nor bumped (bump_submodule.sh --exclude globs).
# The OpenTool server sources only matter for the .ots files, which scripts/build_opentool_servers.sh builds.
# SearXNG is no longer a submodule: it is cloned on demand by the websearch server build (ensure_websearch_searxng_sources).
ASSETS_BUMP_EXCLUDES=("packages/opentool-server-*")

# ============================================================================
# assets_bump_submodules: run `scripts/bump_submodule.sh --all --exclude ...` (the release scripts call it only with --bump,
#   after the optional git pull of the project and before assets_sync_submodules)
#   - skipped for a detached HEAD: like git_pull_repo, a fixed-version checkout (a CI / Jenkins tag build) keeps the pins it was made with
#   - the submodules in ASSETS_BUMP_EXCLUDES are left alone
#   - bump_submodule.sh honours GITHUB_PROXY_PREFIX and carries on after a submodule that cannot be updated, then exits with 1
#   A failure aborts the build unless FAIL_ON_PULL_ERROR=false (--no-fail-on-pull-error).
# ============================================================================
assets_bump_submodules() {
  [ -f "$PROJECT_DIR/.gitmodules" ] || return 0

  if [ ! -e "$PROJECT_DIR/.git" ]; then
    log_warn "Not a git repository, skipping submodule upgrade: $PROJECT_DIR"
    return 0
  fi
  if [ -z "$(git -C "$PROJECT_DIR" branch --show-current 2>/dev/null)" ]; then
    log_warn "detached HEAD (pinned checkout), skipping submodule upgrade (keeping the currently pinned commit)"
    return 0
  fi

  # bump_hint is the same command line, quoted so that it can be pasted into a shell (the globs must not be expanded there)
  local bump_script="$SCRIPT_DIR/bump_submodule.sh" bump_args=(--all) bump_hint="--all" pattern
  for pattern in "${ASSETS_BUMP_EXCLUDES[@]}"; do
    bump_args+=(--exclude "$pattern")
    bump_hint="$bump_hint --exclude '$pattern'"
  done
  log_info "Upgrading submodules to the latest commit of their tracked branches (scripts/bump_submodule.sh $bump_hint; submodules not needed by the release build are not upgraded, new pins are only staged, not committed)..."
  if [ ! -f "$bump_script" ]; then
    log_error "Cannot find $bump_script"
  elif bash "$bump_script" "${bump_args[@]}"; then
    log_success "submodule upgrade completed"
    return 0
  else
    log_error "submodule upgrade failed (see the output above); retry manually: ./scripts/bump_submodule.sh $bump_hint"
  fi
  if [ "$FAIL_ON_PULL_ERROR" = true ]; then
    log_error "submodule upgrade failed and FAIL_ON_PULL_ERROR=true, aborting the build"
    exit 1
  fi
  log_warn "Ignored submodule upgrade failure (--no-fail-on-pull-error): failed submodules stay on the currently pinned commit"
}

# Submodule paths queued by the _sync_add_* helpers (newline separated, every entry ends with a newline)
ASSETS_SYNC_PATHS=""

# _list_has <newline separated list> <item>: succeeds when the list contains the item
_list_has() {
  case $'\n'"$1"$'\n' in
    *$'\n'"$2"$'\n'*) return 0 ;;
  esac
  return 1
}

# _sync_add_path <submodule-path>: queue a submodule path (once)
_sync_add_path() {
  [ -n "$1" ] || return 0
  if _list_has "$ASSETS_SYNC_PATHS" "$1"; then
    return 0
  fi
  ASSETS_SYNC_PATHS="${ASSETS_SYNC_PATHS}$1"$'\n'
}

# _sync_add_name <repository-name>: queue the submodule whose last path component is <name> (nothing when it is no submodule)
_sync_add_name() {
  local rel
  rel="$(submodule_rel_path "$1" 2>/dev/null || true)"
  _sync_add_path "$rel"
}

# _sync_add_pubspec_deps: queue the path dependencies of the Desktop pubspec.yaml that are submodules
#   (packages/agentos_runtime, packages/agentos-api): they are resolved from packages/ whatever AGENTOS_SRC_MODE says.
_sync_add_pubspec_deps() {
  local pubspec="$PROJECT_DIR/pubspec.yaml" sm_paths line rel_path
  [ -f "$pubspec" ] || return 0
  sm_paths="$(git config -f "$PROJECT_DIR/.gitmodules" --get-regexp '^submodule\..*\.path$' 2>/dev/null | sed 's/^[^ ]* //' || true)"
  while IFS= read -r line; do
    case "$line" in
      *path:*)
        rel_path="$(echo "$line" | sed 's/.*path:[[:space:]]*//' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//' | tr -d "'" | tr -d '"')"
        rel_path="${rel_path#./}"
        rel_path="${rel_path%/}"
        if [ -n "$rel_path" ] && _list_has "$sm_paths" "$rel_path"; then
          _sync_add_path "$rel_path"
        fi
        ;;
    esac
  done < "$pubspec"
}

# ============================================================================
# sync_submodule: check out the commit this repository pins for one submodule, initialising it when it is not checked out yet
#   Argument: $1 = submodule path relative to the repository root
#   Returns 1 when git fails (git prints its own message)
#   The update is shallow (--depth 1, like scripts/setup.sh); GITHUB_PROXY_PREFIX is honoured for github.com remotes.
# ============================================================================
sync_submodule() {
  local rel="$1" dir="$PROJECT_DIR/$1" before="-" after="-" git_args=()

  if is_submodule_checkout "$dir"; then
    before="$(git -C "$dir" rev-parse --short HEAD 2>/dev/null || echo -)"
  fi
  if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
    git_args=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
  fi

  log_info "Syncing submodule: ${BOLD}$rel${NC}"
  if ! git -C "$PROJECT_DIR" ${git_args[@]+"${git_args[@]}"} submodule update --init --depth 1 -- "$rel"; then
    log_error "  submodule sync failed: $rel (network issue, or the submodule has local changes that would be overwritten, see the git output above)"
    return 1
  fi

  if is_submodule_checkout "$dir"; then
    after="$(git -C "$dir" rev-parse --short HEAD 2>/dev/null || echo -)"
  fi
  if [ "$before" = "-" ]; then
    log_success "  Initialized: $rel @ $after"
  elif [ "$before" != "$after" ]; then
    log_success "  Moved to the new pin: $rel $before -> $after"
  else
    log_info "  Already on the pinned commit: $rel @ $after"
  fi
  return 0
}

# ============================================================================
# assets_sync_submodules: sync every submodule this run builds from (call it after the optional pull / bump of the project)
#   - the path dependencies of the Desktop pubspec.yaml that are submodules (always)
#   - agent_server / opentool CLI / daemon sources (unless SKIP_BINARIES)
#   - the sources of the bundled apps that are built (unless SKIP_APPS / --skip-app)
#   With AGENTOS_SRC_MODE=sibling only the first group is synced: the others are taken from the sibling directories then.
#   A failure aborts the build unless FAIL_ON_PULL_ERROR=false (--no-fail-on-pull-error).
# ============================================================================
assets_sync_submodules() {
  [ -f "$PROJECT_DIR/.gitmodules" ] || return 0

  local app_id mapping rel failed="" count=0
  ASSETS_SYNC_PATHS=""

  _sync_add_pubspec_deps

  if [ "$AGENTOS_SRC_MODE" != sibling ]; then
    if [ "$SKIP_BINARIES" = false ]; then
      _sync_add_name liteagent_server_dart
      _sync_add_name opentool-util-cli
      _sync_add_name opentool-util-daemon
    fi
    if [ "$SKIP_APPS" = false ]; then
      for app_id in $(assets_app_list); do
        # the harness app lives in this repository (apps/harness-desktop); its Web UI comes from the Harness submodule
        if [ "$app_id" = "harness" ] || is_app_skipped "$app_id"; then
          continue
        fi
        mapping="$(get_app_mapping "$app_id")"
        [ -n "$mapping" ] || continue
        _sync_add_name "${mapping%%|*}"
        # agentos-sdk-ts is no longer a submodule: cloned on demand by build_electron_bundled_app
      done
    fi
  fi

  if [ -z "$ASSETS_SYNC_PATHS" ]; then
    log_info "No submodules need syncing"
    return 0
  fi

  log_info "Syncing submodules to the commits currently pinned by this repository (uninitialized ones are initialized first)..."
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if sync_submodule "$rel"; then
      count=$((count + 1))
    else
      failed="${failed} ${rel}"
    fi
  done <<< "$ASSETS_SYNC_PATHS"

  if [ -n "$failed" ]; then
    log_error "The following submodules failed to sync:$failed"
    log_error "  Retry manually: git submodule update --init --depth 1 -- <path>"
    if [ "$FAIL_ON_PULL_ERROR" = true ]; then
      log_error "submodule sync failed and FAIL_ON_PULL_ERROR=true, aborting the build"
      exit 1
    fi
    log_warn "Ignored submodule sync failure (--no-fail-on-pull-error): they stay on the currently checked-out commit ($count succeeded)"
  else
    log_success "submodule sync completed: $count already on the pinned commit"
  fi
}

# ============================================================================
# assets_official_build_enabled: succeeds when this run builds an OFFICIAL release
#   Official builds get the built-in update feed (lib/services/update/update_config.dart): the release scripts then pass
#   --dart-define=AGENTOS_OFFICIAL_BUILD=true to `flutter build`. Anybody else (a fork, a contributor packaging the app for
#   themselves) must not, or their build would offer to replace itself with the official one.
#   The flag is AGENTOS_OFFICIAL_BUILD=true|1|yes in the environment or in scripts/.env (only the maintainers have one).
# ============================================================================
assets_official_build_enabled() {
  local value="${AGENTOS_OFFICIAL_BUILD:-}" env_file="$SCRIPT_DIR/.env"
  if [ -z "$value" ] && [ -f "$env_file" ]; then
    value="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\{1,\}\)\{0,1\}AGENTOS_OFFICIAL_BUILD=//p' "$env_file" | tail -1 | tr -d "\"' \r")"
  fi
  case "$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes) return 0 ;;
  esac
  return 1
}

# ============================================================================
# dart_pub_get: `dart pub get` that rewrites git SSH URLs to HTTPS
#   Some pubspecs reference their git dependencies through ssh (git@<host>:...).
#   Rewrite that to HTTPS so a machine without an ssh key can resolve them too.
#   Override with AGENTOS_GIT_SSH_HOST / AGENTOS_GIT_HTTPS_BASE (see .env.example).
# ============================================================================
dart_pub_get() {
  local ssh_host="${AGENTOS_GIT_SSH_HOST:-github.com}"
  local https_base="${AGENTOS_GIT_HTTPS_BASE:-https://github.com/}"
  [[ "$https_base" != */ ]] && https_base="${https_base}/"
  GIT_CONFIG_COUNT=1 \
  GIT_CONFIG_KEY_0="url.${https_base}.insteadOf" \
  GIT_CONFIG_VALUE_0="git@${ssh_host}:" \
    dart pub get
}

# ============================================================================
# build_dart_binary: build a Dart binary and replace it
#   Arguments: $1=source directory $2=entry file $3=output name $4=target directory name $5=target file name
# ============================================================================
build_dart_binary() {
  local src_dir="$1"
  local entry_file="$2"
  local output_name="$3"
  local target_dir_name="$4"
  local target_file_name="$5"
  local target_path="$ASSETS_BIN/$target_dir_name/$PLATFORM/$target_file_name"

  if [ ! -d "$src_dir" ]; then
    log_error "Source directory does not exist: $src_dir"
    log_error "  $(src_dir_hint "$(basename "$src_dir")")"
    return 1
  fi

  local name
  name="$(basename "$src_dir")"
  log_info "Building Dart binary: ${BOLD}$name${NC}"

  # pub get may rewrite tracked files (pubspec.lock): revert them afterwards when this is a submodule checkout
  track_build_side_effects "$src_dir"

  if [ "$SKIP_PULL" = false ]; then
    git_pull_repo "$src_dir"
    pull_local_deps "$src_dir"
  fi

  pushd "$src_dir" > /dev/null

  if [ "$NO_PUB" = true ]; then
    log_info "  Skipping dart pub get (--no-pub)"
  else
    log_info "  dart pub get..."
    dart_pub_get 2>&1 | while IFS= read -r line; do echo "    $line"; done
  fi

  log_info "  dart build cli -t $entry_file -> $output_name..."
  dart build cli -t "$entry_file" -o build 2>&1 | while IFS= read -r line; do echo "    $line"; done

  local entry_base_name
  entry_base_name="$(basename "$entry_file" .dart)"
  local built_exe="build/bundle/bin/$entry_base_name"
  if [ ! -f "$built_exe" ]; then
    log_error "Build output does not exist: $built_exe"
    popd > /dev/null
    return 1
  fi

  mkdir -p "$(dirname "$target_path")"
  cp -f "$built_exe" "$target_path"
  chmod +x "$target_path"
  log_success "  Copied to: $target_path"

  local bundle_lib_dir="build/bundle/lib"
  if [ -d "$bundle_lib_dir" ]; then
    local target_lib_dir
    target_lib_dir="$(dirname "$target_path")/lib"
    rm -rf "$target_lib_dir"
    cp -rf "$bundle_lib_dir" "$target_lib_dir"
    log_success "  Copied native libraries to: $target_lib_dir"
  fi

  popd > /dev/null
}

# ============================================================================
# validate_agent_server_bundle: validate the complete bundle generated/copied by dart build cli
#   Arguments: $1=bundle directory $2=timestamp marker file created before this build started $3=service source directory
#   A native library is required to exist only when the dependencies have a build hook (native assets):
#   after upstream removed llamadart, liteagent_server only depends on sqlite3 2.x (using the system libsqlite3 at runtime),
#   and an empty bundle/lib is normal; when it cannot be determined, the strict rule still applies and at least one native library is required.
# ============================================================================
validate_agent_server_bundle() {
  local bundle_dir="$1"
  local build_marker="$2"
  local src_dir="${3:-}"
  local server_path="$bundle_dir/bin/server"
  local lib_dir="$bundle_dir/lib"
  local native_expected=true
  if [ -n "$src_dir" ] && ! pf_dart_project_has_build_hooks "$src_dir"; then
    native_expected=false
  fi

  if [ ! -f "$server_path" ]; then
    log_error "agent_server executable does not exist: $server_path"
    return 1
  fi
  if [ ! -x "$server_path" ]; then
    log_error "agent_server is not executable: $server_path"
    return 1
  fi
  if [ ! "$server_path" -nt "$build_marker" ]; then
    log_error "agent_server artifact was not produced by this build: $server_path"
    return 1
  fi
  if [ "$native_expected" = true ] && [ ! -d "$lib_dir" ]; then
    log_error "agent_server native library directory does not exist: $lib_dir"
    return 1
  fi

  local native_count=0
  if [ -d "$lib_dir" ]; then
    native_count=$(find "$lib_dir" -type f \( -name '*.dylib' -o -name '*.so' -o -name '*.dll' \) | wc -l | tr -d ' ')
  fi
  if [ "$native_expected" = true ] && [ "$native_count" -eq 0 ]; then
    log_error "agent_server bundle does not contain native libraries: $lib_dir"
    return 1
  fi

  if [ "$native_expected" = true ]; then
    log_success "  agent_server bundle verified: executable + $native_count native library(s)"
  else
    log_success "  agent_server bundle verified: executable (dependencies have no build hook, no native library needed; currently $native_count)"
  fi
}

# ============================================================================
# ensure_sqlite3_lib: make sure the sqlite3 dynamic library exists in the given directory
#   macOS ships /usr/lib/libsqlite3.dylib, which is simply copied.
#   Argument: $1=target lib directory
# ============================================================================
ensure_sqlite3_lib() {
  local lib_dir="$1"
  mkdir -p "$lib_dir"

  local lib_name
  if [ "$(uname)" = "Darwin" ]; then
    lib_name="libsqlite3.dylib"
    local system_lib="/usr/lib/libsqlite3.dylib"
    local target_lib="$lib_dir/$lib_name"
    if [ -f "$target_lib" ]; then
      return
    fi
    if [ -f "$system_lib" ]; then
      cp -f "$system_lib" "$target_lib"
      log_success "  Copied system $lib_name to the bundle"
    else
      # macOS 12+ hides the dylibs under /usr/lib; try to get it from the SDK
      local sdk_lib
      sdk_lib="$(xcrun --show-sdk-path 2>/dev/null)/usr/lib/libsqlite3.dylib"
      if [ -f "$sdk_lib" ]; then
        cp -f "$sdk_lib" "$target_lib"
        log_success "  Copied $lib_name from the SDK to the bundle"
      else
        log_warn "  ${lib_name} not found, the runtime will rely on the system dynamic linker"
      fi
    fi
  else
    lib_name="libsqlite3.so"
    local target_lib="$lib_dir/$lib_name"
    if [ -f "$target_lib" ]; then
      return
    fi
    # Linux: try to find it on the system
    local system_lib
    system_lib="$(ldconfig -p 2>/dev/null | grep 'libsqlite3.so ' | head -1 | awk '{print $NF}')"
    if [ -n "$system_lib" ] && [ -f "$system_lib" ]; then
      cp -f "$system_lib" "$target_lib"
      log_success "  Copied system $lib_name to the bundle"
    else
      log_warn "  ${lib_name} not found, the runtime will rely on the system dynamic linker"
    fi
  fi
}

# ============================================================================
# build_agent_server_bundle: build a service with native assets using dart build cli
#   Keep bundle/bin + bundle/lib, and atomically replace the platform directory after all checks pass.
# ============================================================================
build_agent_server_bundle() {
  local src_dir="$1"
  local target_platform_dir="$ASSETS_BIN/agent_server/$PLATFORM"
  local stage_dir="$ASSETS_BIN/agent_server/.${PLATFORM}.staging.$$"
  local build_marker
  build_marker=$(mktemp "${TMPDIR:-/tmp}/agent-server-build.XXXXXX")

  if [ ! -d "$src_dir" ]; then
    rm -f "$build_marker"
    log_error "Source directory does not exist: $src_dir"
    log_error "  $(src_dir_hint "$(basename "$src_dir")")"
    return 1
  fi

  log_info "Building Dart CLI bundle: ${BOLD}$(basename "$src_dir")${NC}"
  track_build_side_effects "$src_dir"
  if [ "$SKIP_PULL" = false ]; then
    git_pull_repo "$src_dir"
    pull_local_deps "$src_dir"
  fi

  pushd "$src_dir" > /dev/null
  if [ "$NO_PUB" = true ]; then
    log_info "  Skipping dart pub get (--no-pub)"
  else
    log_info "  dart pub get..."
    dart pub get 2>&1 | while IFS= read -r line; do echo "    $line"; done
  fi

  rm -rf build/cli
  log_info "  dart build cli --target bin/server.dart --output build/cli..."
  dart build cli --target bin/server.dart --output build/cli 2>&1 | while IFS= read -r line; do echo "    $line"; done

  local source_bundle="$src_dir/build/cli/bundle"
  chmod +x "$source_bundle/bin/server"
  cp -f "$src_dir/bin/config.json" "$source_bundle/bin/config.json"
  cp -f "$src_dir/bin/model_mapping.json" "$source_bundle/bin/model_mapping.json"

  # Make sure bundle/lib contains libsqlite3.dylib (sqlite3 2.x does not bundle it automatically)
  ensure_sqlite3_lib "$source_bundle/lib"

  validate_agent_server_bundle "$source_bundle" "$build_marker" "$src_dir"

  rm -rf "$stage_dir"
  mkdir -p "$stage_dir"
  cp -R "$source_bundle" "$stage_dir/bundle"
  validate_agent_server_bundle "$stage_dir/bundle" "$build_marker" "$src_dir"

  mkdir -p "$(dirname "$target_platform_dir")"
  rm -rf "$target_platform_dir"
  mv "$stage_dir" "$target_platform_dir"
  validate_agent_server_bundle "$target_platform_dir/bundle" "$build_marker" "$src_dir"
  log_success "  Copied the full CLI bundle to: $target_platform_dir/bundle"

  popd > /dev/null
  rm -f "$build_marker"
}

# ============================================================================
# ensure_agent_server_config: make sure the lite_oneapi config file needed by agent_server at runtime exists
#   liteagent_server depends on lite_oneapi, which reads model_mapping.json from the executable directory at runtime;
#   if it is missing, lite_oneapi requests throw PathNotFoundException. This guarantees it exists in the same
#   directory as config.json (agent_server/bin/); an empty mapping is enough, since base_url/adapter are carried explicitly by requests.
# ============================================================================
ensure_agent_server_config() {
  local bin_dir="$ASSETS_BIN/agent_server/bin"
  mkdir -p "$bin_dir"

  local mapping_file="$bin_dir/model_mapping.json"
  if [ ! -f "$mapping_file" ]; then
    log_info "Generating lite_oneapi model mapping file: $mapping_file"
    printf '%s\n' '{' '  "models": []' '}' > "$mapping_file"
    log_success "Generated model_mapping.json"
  else
    log_info "model_mapping.json already exists, skipping generation: $mapping_file"
  fi
}

# ============================================================================
# build_bundled_app: build the Flutter macOS app and replace it
#   Args: $1=bundled_app_id $2=source directory $3=output app name
# ============================================================================
build_bundled_app() {
  local app_id="$1"
  local src_dir="$2"
  local app_name="$3"
  local bundled_dir="$ASSETS_BIN/bundled_apps/$app_id"
  local target_dir="$bundled_dir/$PLATFORM"

  if [ ! -d "$src_dir" ]; then
    log_error "bundled_app source directory does not exist: $src_dir ($app_id)"
    return 1
  fi

  log_info "Building bundled_app: ${BOLD}$app_id${NC}"

  if [ "$SKIP_PULL" = false ]; then
    git_pull_repo "$src_dir"
    pull_local_deps "$src_dir"
  fi

  pushd "$src_dir" > /dev/null

  if [ "$NO_PUB" = true ]; then
    log_info "  Skipping flutter pub get (--no-pub)"
  else
    log_info "  flutter pub get..."
    flutter pub get 2>&1 | while IFS= read -r line; do echo "    $line"; done
  fi

  local no_pub_flag=""
  if [ "$NO_PUB" = true ]; then
    no_pub_flag="--no-pub"
  fi

  log_info "  flutter build macos --release $no_pub_flag..."
  flutter build macos --release $no_pub_flag 2>&1 | while IFS= read -r line; do echo "    $line"; done

  local build_app="$src_dir/build/macos/Build/Products/Release/$app_name"
  if [ ! -d "$build_app" ]; then
    log_error "  Build output does not exist: $build_app"
    popd > /dev/null
    return 1
  fi

  mkdir -p "$target_dir"
  rm -rf "${target_dir:?}/$app_name"
  cp -R "$build_app" "$target_dir/$app_name"
  log_success "  Copied to: $target_dir/$app_name"

  local version=""
  if [ -f "$src_dir/pubspec.yaml" ]; then
    version=$(grep -E '^version:' "$src_dir/pubspec.yaml" | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"')
    version="${version%%+*}"
  fi

  if [ -n "$version" ] && [ -f "$bundled_dir/app.json" ]; then
    log_info "  Updating app.json version -> $version"
    local tmp_file
    tmp_file=$(mktemp)
    python3 -c "
import json
with open('$bundled_dir/app.json', 'r', encoding='utf-8-sig') as f:
    data = json.load(f)
data['version'] = '$version'
with open('$tmp_file', 'w', encoding='utf-8') as f:
    json.dump(data, f, indent=4, ensure_ascii=False)
" 2>/dev/null
    if [ -s "$tmp_file" ]; then
      mv "$tmp_file" "$bundled_dir/app.json"
      log_success "  app.json version updated to $version"
    else
      rm -f "$tmp_file"
      log_warn "  app.json version update failed"
    fi
  fi

  # Restore files auto-generated by Flutter to avoid git diffs after the build
  if [ -e "$src_dir/.git" ]; then
    pushd "$src_dir" > /dev/null
    for f in windows/flutter/generated_plugins.cmake \
             linux/flutter/generated_plugins.cmake \
             macos/Flutter/GeneratedPluginRegistrant.swift; do
      if [ -f "$f" ]; then
        git checkout -- "$f" 2>/dev/null || true
      fi
    done
    popd > /dev/null
    log_info "  Restored Flutter auto-generated files to the git version"
  fi

  popd > /dev/null
}

# ==========================================================================
# build_vitul_harness_app: build the Harness native macOS app using @litevar/vitul
# ===========================================================================
build_vitul_harness_app() {
  local src_dir="$PROJECT_DIR/apps/harness-desktop"
  local bundled_dir="$ASSETS_BIN/bundled_apps/harness"
  local target_dir="$bundled_dir/$PLATFORM"
  local icon_source="$src_dir/build/harness-app-icon.svg"
  local dock_icon_dir="$src_dir/build/macos-dock-icons"
  local launcher_icon_dir="$src_dir/build/launcher-icons"

  if [ ! -f "$src_dir/package.json" ]; then
    log_error "Vitul Harness App project does not exist: $src_dir"
    return 1
  fi

  log_info "Building Vitul Harness App: ${BOLD}$PLATFORM${NC}"
  pushd "$src_dir" > /dev/null

  log_info "  pnpm install --frozen-lockfile..."
  pnpm install --frozen-lockfile 2>&1 | while IFS= read -r line; do echo "    $line"; done

  log_info "  Generating Harness App icon..."
  node "$src_dir/scripts/create-app-icon.mjs"
  TAURI_APP_PATH="$src_dir/src-vitul" \
    pnpm exec vitul icon "$icon_source" --output src-vitul/icons --macos-mode passthrough \
      2>&1 | while IFS= read -r line; do echo "    $line"; done
  TAURI_APP_PATH="$src_dir/src-vitul" \
    pnpm exec vitul icon "$src_dir/build/harness-dock-icon.svg" --output "$dock_icon_dir" --macos-mode passthrough \
      2>&1 | while IFS= read -r line; do echo "    $line"; done
  cp "$dock_icon_dir/icon.icns" "$dock_icon_dir/icon.icns.vitul.json" src-vitul/icons/
  TAURI_APP_PATH="$src_dir/src-vitul" \
    pnpm exec vitul icon "$src_dir/build/harness-launcher-icon.svg" --output "$launcher_icon_dir" --png 512 \
      2>&1 | while IFS= read -r line; do echo "    $line"; done
  cp "$launcher_icon_dir/512x512.png" "$bundled_dir/icon.png"

  log_info "  Vitul build --bundles app..."
  APPLE_SIGNING_IDENTITY="${APPLE_SIGNING_IDENTITY:--}" \
    TAURI_APP_PATH="$src_dir/src-vitul" \
      pnpm exec vitul build --bundles app 2>&1 | while IFS= read -r line; do echo "    $line"; done

  local build_app="$src_dir/src-vitul/target/release/bundle/macos/AgentOS Harness.app"
  if [ ! -d "$build_app" ]; then
    log_error "Vitul macOS App output does not exist: $build_app"
    popd > /dev/null
    return 1
  fi

  mkdir -p "$target_dir"
  rm -rf "$target_dir/Harness.app" "$target_dir/AgentOS Harness.app"
  cp -R "$build_app" "$target_dir/AgentOS Harness.app"

  local version
  version=$(python3 -c "import json; print(json.load(open('$src_dir/package.json'))['version'])")
  python3 -c "import json; p='$bundled_dir/app.json'; d=json.load(open(p)); d['version']='$version'; json.dump(d, open(p,'w'), indent=2, ensure_ascii=False); print()"
  log_success "Harness Vitul App copied to: $target_dir/AgentOS Harness.app"
  popd > /dev/null
}

# ============================================================================
# build_vitul_bundled_app: build a Vitul (Tauri 2 compatible) macOS app straight into assets/bin/bundled_apps
#   Args: $1=bundled_app_id $2=source directory $3=output app name (e.g. Cory.app)
# ============================================================================
# agentos-chat / cory-text / fenn-files were migrated from Flutter to Vitul, so build_bundled_app (flutter pub get / flutter build macos / pubspec.yaml version) no longer applies.
# agentos-pet is a Vitul project as well (an npm project: package-lock.json only, so the shared builder runs `npm ci` and `npm run vitul -- build`).
# The build itself (toolchain preflight, pinned-version pnpm, pnpm install, `pnpm vitul build --bundles app`, signature / arch / Bundle ID verification,
# renaming "<productName>.app" to the output name, replacing the old app, writing the version of package.json into app.json) is the one maintained in
# build_vitul_bundled_apps.sh, which is reused here with --output-dir pointing at assets/bin/bundled_apps. This function only adds the git pull of the app
# repository (keeping the --skip-pull / --no-fail-on-pull-error semantics of this script) and checks that a fresh app really came out.
# pull_local_deps is deliberately not called: it walks the pubspec.yaml path dependencies, which the Vitul projects do not have.
build_vitul_bundled_app() {
  local app_id="$1"
  local src_dir="$2"
  local app_name="$3"
  local bundled_root="$ASSETS_BIN/bundled_apps"
  local built_app="$bundled_root/$app_id/$PLATFORM/$app_name"
  local builder="$SCRIPT_DIR/build_vitul_bundled_apps.sh"

  if [ ! -d "$src_dir" ]; then
    log_error "bundled_app source directory does not exist: $src_dir ($app_id)"
    return 1
  fi
  if [ ! -f "$builder" ]; then
    log_error "Cannot find Vitul build script: $builder"
    return 1
  fi

  log_info "Building Vitul bundled_app: ${BOLD}$app_id${NC}"

  if [ "$SKIP_PULL" = false ]; then
    git_pull_repo "$src_dir"
  fi

  # The old app in assets is only replaced after a successful build, so a failed build must not pass as success because of it:
  # the marker proves that the Info.plist below was written by this very run.
  # bash 3.2 `-nt` only compares whole seconds, so the marker is backdated by 2s to never reject an app written within the same second.
  local marker
  marker="$(mktemp)"
  touch -t "$(date -v-2S +%Y%m%d%H%M.%S)" "$marker"

  if ! bash "$builder" --output-dir "$bundled_root" --apps "$app_id"; then
    rm -f "$marker"
    log_error "  $app_id Vitul build failed (build_vitul_bundled_apps.sh returned non-zero)"
    return 1
  fi

  if [ ! -f "$built_app/Contents/Info.plist" ] || [ ! "$built_app/Contents/Info.plist" -nt "$marker" ]; then
    rm -f "$marker"
    log_error "  $app_id build output does not exist or was not produced by this build: $built_app"
    return 1
  fi
  rm -f "$marker"

  log_success "  $app_id built to: $built_app"
}

# ============================================================================
# get_app_mapping: get the source directory and output name of a bundled_app
#   Args: $1=app_id  Output: echo "source dir name|output name"
# ============================================================================
get_app_mapping() {
  case "$1" in
    # agentos-chat / cory-text / fenn-files are Vitul projects now (built by build_vitul_bundled_app). Vitul names the bundle after productName
    # ("AgentOS Chat.app", "Cory Text.app"), but the output names below are kept: assets/bin/bundled_apps/*/app.json reference them
    # (darwin-arm64/Chat.app, darwin-arm64/Cory.app ...). The source is the apps/agentos-chat submodule (GitHub: agentos-org/agentos-chat).
    agentos-chat)  echo "agentos-chat|Chat.app" ;;
    cory-text)     echo "cory-text|Cory.app" ;;
    fenn-files)    echo "fenn-files|Fenn.app" ;;
    # agentos-pet is the AgentOS desktop pet (Vitul project, source directory ../agentos-pet). Its productName is "AgentOS Pet", so nothing is renamed.
    agentos-pet)   echo "agentos-pet|AgentOS Pet.app" ;;
    bret-browser)  echo "bret-browser|Bret.app" ;;
    harness)       echo "apps/harness-desktop|AgentOS Harness.app" ;;
    *)             echo "" ;;
  esac
}

is_electron_app() {
  case "$1" in
    bret-browser) return 0 ;;
    *)            return 1 ;;
  esac
}

# Vitul (Tauri 2 compatible) bundled apps; "harness" is also a Vitul app but has its own builder (build_vitul_harness_app)
is_vitul_bundled_app() {
  case "$1" in
    agentos-chat|cory-text|fenn-files|agentos-pet) return 0 ;;
    *)                                             return 1 ;;
  esac
}

# ============================================================================
# build_electron_bundled_app: build the Electron macOS app and replace it
#   Args: $1=bundled_app_id $2=source directory $3=output app name
# ============================================================================
build_electron_bundled_app() {
  local app_id="$1"
  local src_dir="$2"
  local app_name="$3"
  local bundled_dir="$ASSETS_BIN/bundled_apps/$app_id"
  local target_dir="$bundled_dir/$PLATFORM"

  if [ ! -d "$src_dir" ]; then
    log_error "bundled_app source directory does not exist: $src_dir ($app_id)"
    return 1
  fi

  log_info "Building Electron bundled_app: ${BOLD}$app_id${NC}"

  if [ "$SKIP_PULL" = false ]; then
    git_pull_repo "$src_dir"
  fi

  # Determine the actual build working directory (monorepo sub-project vs. single-repo root)
  local build_work_dir="$src_dir"
  local pkg_json_for_version="$src_dir/package.json"
  local prebuilt_app=""

  # bret-browser needs agentos-sdk-ts to be installed and built first (dist/ is ignored by git, while the package's main/types/exports all point to dist,
  # and bret-browser depends on it via file:../agentos-sdk-ts: the SDK must be built first, then run pnpm install for bret-browser).
  # agentos-sdk-ts is cloned on demand from scripts/pins/agentos-sdk-ts.pin (not a submodule).
  if [ "$app_id" = "bret-browser" ]; then
    ensure_sdk_ts_sources || { log_error "Failed to fetch agentos-sdk-ts sources"; return 1; }
    # resolve_src_dir falls back to the sibling path when the repository is not
    # registered in .gitmodules; use packages/ directly when it was cloned there.
    local sdk_dir; sdk_dir="$(resolve_src_dir agentos-sdk-ts)"
    if [ ! -d "$sdk_dir" ] && [ -d "$PROJECT_DIR/packages/agentos-sdk-ts" ]; then
      sdk_dir="$PROJECT_DIR/packages/agentos-sdk-ts"
    fi
    track_build_side_effects "$sdk_dir"
    ensure_app_sibling_link agentos-sdk-ts
    if [ -d "$sdk_dir" ]; then
      log_info "  Installing dependencies: agentos-sdk-ts (npm install)"
      if [ "$SKIP_PULL" = false ]; then
        git_pull_repo "$sdk_dir"
      fi
      pushd "$sdk_dir" > /dev/null
      log_info "  npm install (agentos-sdk-ts)..."
      npm install 2>&1 | while IFS= read -r line; do echo "    $line"; done
      log_info "  npm run build (agentos-sdk-ts)..."
      if ! npm run build 2>&1 | while IFS= read -r line; do echo "    $line"; done; then
        log_error "  npm run build (agentos-sdk-ts) failed"
        popd > /dev/null
        return 1
      fi
      popd > /dev/null
      log_success "  agentos-sdk-ts installed and built"
    else
      log_warn "  agentos-sdk-ts directory does not exist: $sdk_dir, skipping SDK installation"
    fi
  fi

  pushd "$src_dir" > /dev/null
  # Disable the pnpm minimumReleaseAge supply-chain policy to avoid freshly published internal packages being rejected
  # pnpm 11+ requires configuration to be written to pnpm-workspace.yaml instead of .npmrc
  if [ -f pnpm-workspace.yaml ]; then
    if ! grep -q 'minimumReleaseAge' pnpm-workspace.yaml 2>/dev/null; then
      printf '\nminimumReleaseAge: 0\n' >> pnpm-workspace.yaml
    fi
  else
    echo 'minimumReleaseAge: 0' > pnpm-workspace.yaml
  fi
  log_info "  pnpm install --force..."
  pnpm install --force 2>&1 | while IFS= read -r line; do echo "    $line"; done
  log_info "  CSC_IDENTITY_AUTO_DISCOVERY=false pnpm build:dir -- --arm64..."
  CSC_IDENTITY_AUTO_DISCOVERY=false pnpm build:dir -- --arm64 2>&1 | while IFS= read -r line; do echo "    $line"; done
  popd > /dev/null

  # Read the version from package.json
  local version=""
  if [ -f "$pkg_json_for_version" ]; then
    version=$(python3 -c "
import json
with open('$pkg_json_for_version') as f:
    data = json.load(f)
print(data.get('version', ''))
" 2>/dev/null)
  fi

  # Find the electron-builder output: it is under build/release/<version>/mac-arm64/
  local build_app=""
  local search_base="$build_work_dir"

  if [ -n "$version" ]; then
    build_app="$search_base/build/release/$version/mac-arm64/$app_name"
  fi
  if [ -z "$build_app" ] || [ ! -d "$build_app" ]; then
    build_app=$(find "$search_base/build/release" -maxdepth 3 -type d -name "$app_name" -path "*/mac-arm64/*" 2>/dev/null | head -1)
  fi

  if [ -z "$build_app" ] || [ ! -d "$build_app" ]; then
    log_error "  Build output does not exist: $app_name (search directory: $search_base)"
    return 1
  fi

  mkdir -p "$target_dir"
  rm -rf "${target_dir:?}/$app_name"
  cp -R "$build_app" "$target_dir/$app_name"
  log_success "  Copied to: $target_dir/$app_name"

  if [ -n "$version" ] && [ -f "$bundled_dir/app.json" ]; then
    log_info "  Updating app.json version -> $version"
    local tmp_file
    tmp_file=$(mktemp)
    python3 -c "
import json
with open('$bundled_dir/app.json', 'r', encoding='utf-8-sig') as f:
    data = json.load(f)
data['version'] = '$version'
with open('$tmp_file', 'w', encoding='utf-8') as f:
    json.dump(data, f, indent=4, ensure_ascii=False)
" 2>/dev/null
    if [ -s "$tmp_file" ]; then
      mv "$tmp_file" "$bundled_dir/app.json"
      log_success "  app.json version updated to $version"
    else
      rm -f "$tmp_file"
      log_warn "  app.json version update failed"
    fi
  fi
}

# ============================================================================
# init_harness_submodule: initialise the Harness submodule (and optionally its nested engine submodules)
#   Args: $1 = "true" to also initialise the nested engines (vendor/codex, vendor/codex-relay, vendor/deepseek-harness),
#              which are needed to build harness_server; the web UI of the Harness app only needs the top-level checkout.
#   The nested engines are hosted on github.com. git (like curl) ignores the macOS system proxy, so a browser may open
#   github.com while `git clone` fails with SSL_ERROR_SYSCALL. Therefore:
#     - GITHUB_PROXY_PREFIX (e.g. https://gh-proxy.com/) is applied through git's url.<prefix>https://github.com/.insteadOf rewrite
#     - network failures are retried (AGENTOS_SUBMODULE_MAX_ATTEMPTS, default 2; AGENTOS_SUBMODULE_RETRY_DELAY seconds, default 5)
#     - when it still fails, an actionable hint is printed and the function returns 1
#   git submodule update is idempotent: repositories that are already at the pinned commit are not fetched again.
# ============================================================================
init_harness_submodule() {
  local recursive="${1:-false}"
  [ -f "$PROJECT_DIR/.gitmodules" ] || return 0

  local max_attempts="${AGENTOS_SUBMODULE_MAX_ATTEMPTS:-2}"
  local retry_delay="${AGENTOS_SUBMODULE_RETRY_DELAY:-5}"
  case "$max_attempts" in ''|*[!0-9]*|0) max_attempts=2 ;; esac
  case "$retry_delay" in ''|*[!0-9]*) retry_delay=5 ;; esac

  # Keep fetches for pins other than the cloned branch tips shallow too.
  local git_args=() update_args=(--init --depth 1)
  if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
    git_args=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
    log_info "github.com via proxy prefix: $GITHUB_PROXY_PREFIX"
  fi
  [ "$recursive" = true ] && update_args+=(--recursive)

  if [ "$recursive" = true ]; then
    log_info "Initializing the pinned Harness submodule and engine submodules ($HARNESS_SUBMODULE_PATH)..."
  else
    log_info "Initializing the pinned Harness submodule ($HARNESS_SUBMODULE_PATH, without engine submodules)..."
  fi
  mkdir -p "$PROJECT_DIR/.cache/git-lfs"

  local attempt=1
  while true; do
    if GIT_CONFIG_COUNT=1 \
       GIT_CONFIG_KEY_0=lfs.storage \
       GIT_CONFIG_VALUE_0="$PROJECT_DIR/.cache/git-lfs" \
       git -C "$PROJECT_DIR" ${git_args[@]+"${git_args[@]}"} submodule update "${update_args[@]}" -- "$HARNESS_SUBMODULE_PATH"; then
      [ "$attempt" -gt 1 ] && log_success "Harness submodule initialized (attempt $attempt)"
      return 0
    fi
    if [ "$attempt" -ge "$max_attempts" ]; then
      break
    fi
    log_warn "Harness submodule initialization failed (attempt $attempt/$max_attempts, usually a github.com network issue), retrying in ${retry_delay}s..."
    sleep "$retry_delay"
    attempt=$((attempt + 1))
  done

  log_error "Harness submodule initialization failed: tried $max_attempts times ($HARNESS_SUBMODULE_PATH)"
  log_error "  Engine submodules (codex / codex-relay / deepseek-harness) are hosted on github.com. git in the terminal does not use the macOS system proxy,"
  log_error "  Being able to open github.com in a browser does not mean git can connect. Pick one of the following and run again (already downloaded parts are not fetched again):"
  log_error "    export GITHUB_PROXY_PREFIX=https://gh-proxy.com/            # clone via a GitHub proxy prefix"
  log_error "    export https_proxy=http://127.0.0.1:<proxy-port>            # make git use the local proxy"
  log_error "  Skip it when Harness is not needed: --skip-harness --skip-app harness"
  return 1
}

# ============================================================================
# assets_init_harness: initialise the Harness submodule only when this run builds something from it
#   harness_server (binaries phase, needs the nested engines) and the harness app (apps phase, needs web/ only).
# ============================================================================
assets_init_harness() {
  local need=false recursive=false
  if [ "$SKIP_BINARIES" = false ] && [ "$SKIP_HARNESS_SERVER" = false ]; then
    need=true
    recursive=true
  fi
  if [ "$SKIP_APPS" = false ] && ! is_app_skipped harness; then
    need=true
  fi
  if [ "$need" = false ]; then
    log_info "Skipping Harness submodule initialization (harness_server / harness app are not built this time)"
    return 0
  fi
  init_harness_submodule "$recursive"
}

# ============================================================================
# preflight_toolchain: pre-build checks (fail as early as possible, before the time-consuming build starts)
#   1. The Dart/Flutter SDK satisfies the environment.sdk lower bound of every pubspec.yaml (switch SDK if necessary)
#   2. The Harness submodule worktree is clean (only checked when HarnessKit needs to be built)
#   Must run after git pull / submodule update: upstream updates may raise the SDK lower bound.
# ============================================================================
preflight_toolchain() {
  log_step "Build preflight checks"

  if [ "$SKIP_BINARIES" = true ] && [ "$SKIP_APPS" = true ] && [ "$SKIP_BUILD" = true ]; then
    log_info "Binaries / bundled_apps / final build are all skipped, no need to check the Dart SDK"
  else
    local pubspec_list
    pubspec_list="$(pf_path_dep_pubspecs "$PROJECT_DIR")"
    if [ "$SKIP_BINARIES" = false ] && [ -f "$HARNESS_ROOT/pubspec.yaml" ]; then
      pubspec_list="${pubspec_list}"$'\n'"$HARNESS_ROOT/pubspec.yaml"$'\n'"$HARNESS_ROOT/web/server/pubspec.yaml"
    fi
    pf_collect_required_dart <<< "$pubspec_list"
    log_info "Minimum Dart SDK required: $PF_REQUIRED_DART (from ${PF_REQUIRED_FROM:-none})"
    if ! pf_ensure_dart_sdk "$PF_REQUIRED_DART" "$PF_REQUIRED_FROM" "$FLUTTER_SDK_OVERRIDE"; then
      exit 1
    fi
    log_info "flutter: $(command -v flutter || echo 'not found')"
    log_info "dart:    $(command -v dart || echo 'not found')"
  fi

  if [ "$SKIP_BINARIES" = false ] && [ -f "$HARNESS_ROOT/tool/build_agentos_bundle.sh" ]; then
    if ! pf_check_harness_clean "$HARNESS_ROOT"; then
      exit 1
    fi
  fi
}

# ============================================================================
# assets_build_binaries: build the binary services into assets/bin (agent_server, opentool CLI / daemon, harness_server)
#   and regenerate / verify the OpenTool builtin manifest. The OpenTool server .ots files are built by
#   scripts/build_opentool_servers.sh, not here.
# ============================================================================
assets_build_binaries() {
  # Whether or not the binary build is skipped, make sure the agent_server lite_oneapi config file exists,
  # so that the later packaging phase can copy it into the .app bundle.
  ensure_agent_server_config

  if [ "$SKIP_BINARIES" = false ]; then

    if [ "$SKIP_TOOLS" = false ]; then
      # 2.1 liteagent_server -> agent_server
      build_agent_server_bundle "$(resolve_src_dir liteagent_server_dart)"

      # 2.3 opentool-cli
      build_dart_binary \
        "$(resolve_src_dir opentool-util-cli)" \
        "bin/opentool.dart" \
        "opentool" \
        "opentool-cli" \
        "opentool"

      # 2.4 opentool-daemon
      build_dart_binary \
        "$(resolve_src_dir opentool-util-daemon)" \
        "bin/opentool_daemon.dart" \
        "opentoold" \
        "opentool-daemon" \
        "opentoold"
    else
      log_warn "Skipping agent_server / opentool CLI / daemon build (--skip-tools)"
    fi

    # HarnessKit sidecar shares the Harness main submodule with the other hosts.
    if [ "$SKIP_HARNESS_SERVER" = false ]; then
      log_info "Building HarnessKit submodule and Codex/DeepSeek engines..."
      bash "$SCRIPT_DIR/build_harness.sh"
    else
      log_warn "Skipping HarnessKit sidecar build (--skip-harness)"
    fi

    # 2.6 opentool-server (opentool-dart): only pull the code, do not rebuild .ots
    # opentool-dart is not a submodule (pub resolves it through the pinned git refs of the CLI / daemon pubspecs),
    # so it is only pulled when a sibling checkout exists.
    local opentool_dart_dir
    opentool_dart_dir="$(resolve_src_dir opentool-dart)"
    if [ "$SKIP_PULL" = false ] && [ -d "$opentool_dart_dir/.git" ]; then
      log_info "opentool-server (opentool-dart): pull code only"
      git_pull_repo "$opentool_dart_dir"
      pull_local_deps "$opentool_dart_dir"
    fi
    log_success "opentool-server: .ots is built by scripts/build_opentool_servers.sh (setup.sh runs it automatically)"

    log_success "Phase 2 done: binary services built"
  else
    log_warn "Skipping binary build (--skip-binaries)"
  fi

  bash "$SCRIPT_DIR/generate_opentool_builtin_manifest.sh" \
    "$ASSETS_BIN/opentool-server" "$PLATFORM" "${OPENTOOL_BUNDLE_VERSION:-0.5.3}"
  bash "$SCRIPT_DIR/verify_opentool_v2_assets.sh" "$ASSETS_BIN" "$PLATFORM"
}

# ============================================================================
# assets_app_list: the bundled app ids of this run (manifest.json "apps" + "systemApps"), whitespace separated;
#   falls back to the built-in default list when the manifest is missing or unreadable
# ============================================================================
assets_app_list() {
  local manifest="$ASSETS_BIN/bundled_apps/manifest.json"
  local app_list=""

  if [ -f "$manifest" ]; then
    app_list=$(python3 -c "
import json
with open('$manifest') as f:
    data = json.load(f)
for app in data.get('apps', []) + data.get('systemApps', []):
    print(app)
" 2>/dev/null)
  fi

  if [ -z "$app_list" ]; then
    app_list="agentos-chat harness fenn-files bret-browser cory-text agentos-pet"
  fi
  echo "$app_list"
}

# ============================================================================
# assets_build_apps: build the bundled apps (assets/bin/bundled_apps/<platform>/...)
# ============================================================================
assets_build_apps() {
  if [ "$SKIP_APPS" = false ]; then

    local app_list
    app_list="$(assets_app_list)"

    for app_id in $app_list; do
      if is_app_skipped "$app_id"; then
        log_warn "Skipping bundled_app: $app_id (--skip-app)"
        continue
      fi

      local mapping
      mapping="$(get_app_mapping "$app_id")"
      if [ -z "$mapping" ]; then
        log_warn "Unknown bundled_app: $app_id, skipping"
        continue
      fi

      local src_dir_name="${mapping%%|*}"
      local app_name="${mapping##*|}"
      local src_dir
      src_dir="$(resolve_src_dir "$src_dir_name")"
      track_build_side_effects "$src_dir"
      if [ "$app_id" != "harness" ] && [ ! -d "$src_dir" ]; then
        log_warn "Source directory not found for $app_id: $src_dir"
        log_warn "  $(src_dir_hint "$src_dir_name")"
      fi

      if [ "$app_id" = "harness" ]; then
        build_vitul_harness_app
        continue
      fi

      if is_vitul_bundled_app "$app_id"; then
        build_vitul_bundled_app "$app_id" "$src_dir" "$app_name"
        continue
      fi

      if is_electron_app "$app_id"; then
        build_electron_bundled_app "$app_id" "$src_dir" "$app_name"
      else
        build_bundled_app "$app_id" "$src_dir" "$app_name"
      fi
    done

    log_success "Phase 3 done: bundled_apps built"
  else
    log_warn "Skipping bundled_apps build (--skip-apps)"
  fi
}
