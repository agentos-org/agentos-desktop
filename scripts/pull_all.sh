#!/bin/bash
# pull_all.sh
# AgentOS Desktop: pull all related code in one go
# Features:
#   1. Pull the latest git code of agentos_desktop itself
#   2. Recursively pull the latest git code of all local path dependencies
#   3. Pull the repositories related to binary services (liteagent_server, opentool-*)
#   4. Pull all bundled_apps repositories
#
# Usage: ./scripts/pull_all.sh [--dry-run]
#
# Compatible with the macOS default bash 3.2 (no associative arrays)

set -e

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
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PARENT_DIR="$(dirname "$PROJECT_DIR")"
ASSETS_BIN="$PROJECT_DIR/assets/bin"

# Source layout helpers: resolve_src_dir picks the git submodule (apps/ or packages/) when it is initialised
# and falls back to the sibling directory ../<name>. Override with AGENTOS_SRC_MODE=auto|submodule|sibling.
# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

DRY_RUN=false
PULLED_REPOS=""
PULLED_COUNT=0
FAILED_COUNT=0
FAILED_LIST=""

# ============================================================================
# Argument parsing
# ============================================================================
for arg in "$@"; do
  case $arg in
    --dry-run)
      DRY_RUN=true
      ;;
    --help|-h)
      echo "Usage: $0 [options]"
      echo "  --dry-run    Only list the repositories that would be pulled, do not perform any action"
      exit 0
      ;;
  esac
done

# ============================================================================
# Utility functions
# ============================================================================
log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }

log_step() {
  echo ""
  echo -e "${BOLD}${CYAN}========================================${NC}"
  echo -e "${BOLD}${CYAN}  $1${NC}"
  echo -e "${BOLD}${CYAN}========================================${NC}"
  echo ""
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

  mark_repo_pulled "$repo_path"

  local repo_name
  repo_name="$(basename "$repo_path")"

  if [ "$DRY_RUN" = true ]; then
    log_info "[DRY-RUN] Will pull: ${BOLD}$repo_name${NC} ($repo_path)"
    return 0
  fi

  log_info "Pulling the latest code: ${BOLD}$repo_name${NC} ($repo_path)"

  pushd "$repo_path" > /dev/null
  local branch
  branch="$(git branch --show-current)"

  if git pull origin "$branch" 2>&1 | while IFS= read -r line; do echo "  $line"; done; then
    log_success "$repo_name (branch: $branch) pulled"
  else
    log_error "git pull failed: $repo_name (branch: $branch)"
    FAILED_COUNT=$((FAILED_COUNT + 1))
    FAILED_LIST="${FAILED_LIST}\n  - $repo_name ($repo_path)"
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
# pull_local_deps_npm: recursively resolve file:/link: local dependencies in package.json and pull them
#   Argument: $1 = absolute path of the project directory
# ============================================================================
pull_local_deps_npm() {
  local project_dir
  project_dir="$(cd "$1" 2>/dev/null && pwd)" || return 1

  local pkg_json="$project_dir/package.json"
  if [ ! -f "$pkg_json" ]; then
    return 0
  fi

  local dep_paths=""
  dep_paths=$(python3 -c "
import json, os, sys
with open('$pkg_json') as f:
    data = json.load(f)
seen = set()
for section in ('dependencies', 'devDependencies'):
    deps = data.get(section, {})
    if not isinstance(deps, dict):
        continue
    for name, ver in deps.items():
        if not isinstance(ver, str):
            continue
        rel = ''
        if ver.startswith('file:'):
            rel = ver[5:]
        elif ver.startswith('link:'):
            rel = ver[5:]
        if rel and rel not in seen:
            seen.add(rel)
            abs_path = os.path.normpath(os.path.join('$project_dir', rel))
            if os.path.isdir(abs_path):
                print(abs_path)
" 2>/dev/null)

  for dep_path in $dep_paths; do
    git_pull_repo "$dep_path"
    pull_local_deps_npm "$dep_path"
  done
}

# ============================================================================
# get_app_mapping: get the source directory name of a bundled_app
#   Args: $1=app_id  Output: echo "source dir name"
# ============================================================================
get_app_mapping() {
  case "$1" in
    agentos-chat)  echo "agentos-chat" ;;
    kora-note)     echo "kora-note" ;;
    cory-text)     echo "cory-text" ;;
    agentos-pet)   echo "agentos-pet" ;;
    fenn-files)    echo "fenn-files" ;;
    toney-music)   echo "toney-music" ;;
    moss-office)   echo "moss-office" ;;
    bret-browser)  echo "bret-browser" ;;
    devi-code)     echo "devi-code" ;;
    enya-memo)     echo "enya_memo" ;;
    oban-code)     echo "oban-code" ;;
    xavi-claw)     echo "xavi-claw" ;;
    *)             echo "" ;;
  esac
}

# ============================================================================
# Main flow
# ============================================================================
main() {
  log_step "AgentOS Desktop - Pulling all related code"
  echo "Project dir: $PROJECT_DIR"
  echo "Parent dir:  $PARENT_DIR"
  if [ "$DRY_RUN" = true ]; then
    echo -e "Mode:     ${YELLOW}DRY-RUN (list only, nothing is executed)${NC}"
  fi
  echo ""

  # ===========================================================================
  # Phase 1: pull agentos_desktop itself and its recursive local dependencies
  # ===========================================================================
  log_step "Phase 1/3: agentos_desktop and local path dependencies"

  git_pull_repo "$PROJECT_DIR"
  pull_local_deps "$PROJECT_DIR"

  if [ -f "$PROJECT_DIR/.gitmodules" ]; then
    if [ "$DRY_RUN" = true ]; then
      log_info "[DRY-RUN] Will update Harness main and initialize the engine submodules at the pinned gitlink"
    else
      log_info "Updating the main branch of the Harness submodule and initializing the engine submodules at the pinned version..."
      mkdir -p "$PROJECT_DIR/.cache/git-lfs"
      # The nested engine submodules are hosted on github.com (git ignores the macOS system proxy): honour GITHUB_PROXY_PREFIX
      local gh_args=()
      if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
        gh_args=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
      fi
      if submodule_output="$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=lfs.storage GIT_CONFIG_VALUE_0="$PROJECT_DIR/.cache/git-lfs" git -C "$PROJECT_DIR" ${gh_args[@]+"${gh_args[@]}"} submodule update --init --remote -- packages/agentos-harness 2>&1 && \
        GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=lfs.storage GIT_CONFIG_VALUE_0="$PROJECT_DIR/.cache/git-lfs" git -C "$PROJECT_DIR" ${gh_args[@]+"${gh_args[@]}"} submodule update --init --recursive -- packages/agentos-harness 2>&1)"; then
        printf '%s\n' "$submodule_output" | while IFS= read -r line; do echo "  $line"; done
        log_success "Harness main updated, engine submodules initialized at the pinned gitlink; the parent repository gitlink change needs review"
      else
        printf '%s\n' "$submodule_output" >&2
        log_error "Harness submodule update failed"
        log_error "  The engine submodules are hosted on github.com; if git in the terminal cannot connect, set GITHUB_PROXY_PREFIX=https://gh-proxy.com/ or export https_proxy=http://127.0.0.1:<proxy-port> and retry"
        FAILED_COUNT=$((FAILED_COUNT + 1))
        FAILED_LIST="${FAILED_LIST}\n  - Harness submodule ($PROJECT_DIR/packages/agentos-harness)"
      fi
    fi
  fi

  local phase1_count=$PULLED_COUNT
  log_success "Phase 1 completed: processed $phase1_count repo(s)"

  # ===========================================================================
  # Phase 2: pull the repositories related to binary services
  # ===========================================================================
  log_step "Phase 2/3: binary service repositories"

  # liteagent_server_dart
  if [ -d "$PARENT_DIR/liteagent_server_dart" ]; then
    git_pull_repo "$PARENT_DIR/liteagent_server_dart"
    pull_local_deps "$PARENT_DIR/liteagent_server_dart"
  fi

  # Sub-projects under opentool-hub
  if [ -d "$PARENT_DIR/opentool-hub" ]; then
    for sub_dir in opentool-util-cli opentool-util-daemon opentool-dart; do
      if [ -d "$PARENT_DIR/opentool-hub/$sub_dir" ]; then
        git_pull_repo "$PARENT_DIR/opentool-hub/$sub_dir"
        pull_local_deps "$PARENT_DIR/opentool-hub/$sub_dir"
      fi
    done
    # Also pull opentool-hub itself
    git_pull_repo "$PARENT_DIR/opentool-hub"
  fi

  local phase2_count=$((PULLED_COUNT - phase1_count))
  log_success "Phase 2 completed: processed $phase2_count more repo(s)"

  # ===========================================================================
  # Phase 3: pull the bundled_apps repositories
  # ===========================================================================
  log_step "Phase 3/3: bundled_apps repositories"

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
    app_list="agentos-chat bret-browser devi-code oban-code xavi-claw cory-text fenn-files kora-note toney-music moss-office enya-memo agentos-pet"
  fi

  local phase2_total=$PULLED_COUNT
  for app_id in $app_list; do
    local src_dir_name
    src_dir_name="$(get_app_mapping "$app_id")"
    if [ -z "$src_dir_name" ]; then
      log_warn "Unknown bundled_app: $app_id, skipping"
      continue
    fi

    local src_dir
    src_dir="$(resolve_src_dir "$src_dir_name")"
    if [ -d "$src_dir" ]; then
      git_pull_repo "$src_dir"
      pull_local_deps "$src_dir"
      pull_local_deps_npm "$src_dir"
    else
      log_warn "bundled_app directory does not exist: $src_dir ($app_id)"
    fi
  done

  local phase3_count=$((PULLED_COUNT - phase2_total))
  log_success "Phase 3 completed: processed $phase3_count more repo(s)"

  # ===========================================================================
  # Summary
  # ===========================================================================
  log_step "Pull completed"
  echo -e "Total repositories processed: ${BOLD}${GREEN}$PULLED_COUNT${NC}"

  if [ "$FAILED_COUNT" -gt 0 ]; then
    echo -e "${RED}Failed repositories: $FAILED_COUNT${NC}"
    echo -e "${RED}Failed list:${FAILED_LIST}${NC}"
  else
    if [ "$DRY_RUN" = false ]; then
      echo -e "${GREEN}All pulls succeeded${NC}"
    fi
  fi
  echo ""
}

main "$@"
