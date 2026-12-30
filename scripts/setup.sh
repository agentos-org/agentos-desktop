#!/bin/bash
# setup.sh
# One-step setup after cloning AgentOS Desktop: afterwards `flutter run` (debug) and scripts/build_macos.sh (release) work.
# The assets are built by scripts/build_assets.sh; setup never runs the release script.
#
# A plain `./scripts/setup.sh` sets up EVERYTHING and always redoes the work: nothing is skipped because its output already
# exists or looks current, so an old or hand-built output (for example a previous Chat.app) is replaced. In this order (every
# stage reports its own failure and the next one still runs, the summary at the end lists what failed and the script then
# exits non-zero; run it again, or only the failed parts, to retry):
#   1. submodules  the sources of the parts below (shallow clones, moved to the commit this repository pins)
#   2. pub         flutter pub get for Desktop, dart pub get for the checked-out Dart and Flutter projects
#   3. bins        the pinned llama-server release (downloaded, SHA-256 verified)
#   4. tools       assets/bin/agent_server, opentool-cli, opentool-daemon (built from source)
#   5. harness     assets/bin/harness_server (built from source)
#   6. apps        assets/bin/bundled_apps (agentos-chat, cory-text, fenn-files, bret-browser, agentos-pet, harness)
#   7. servers     assets/bin/opentool-server/*/server.ots (file, websearch, markitdown, crawler, pty), built with the
#                  opentool CLI and daemon (scripts/build_opentool_servers.sh)
#   8. a report of what assets/bin now contains
# Name one or more parts to set up only those: nothing else is initialised, downloaded or built. Submodules are only ever
# moved to the commit this repository pins (never to the remote's latest); scripts/bump_submodule.sh changes a pin on purpose
# (build_macos.sh --bump runs it for all submodules).
# The first full run downloads a lot (toolchains' packages, Chromium, ...) and takes a long time; the packages are cached.
#
# Usage: ./scripts/setup.sh [part...] [--build]
#   --pub        the Dart packages (packages/agentos_runtime, packages/agentos-api) and pub get
#   --bins       the llama.cpp binaries
#   --tools      agent_server, opentool CLI / daemon
#   --harness    harness_server
#   --apps       the bundled apps (apps/* and the Harness web UI they are built from)
#   --servers    the OpenTool servers (their sources; the opentool CLI / daemon are built first when they are missing)
#   --build      build from source instead of downloading prebuilt components (default: download when components.lock exists)
#   -h, --help   show this help
# Examples:
#   ./scripts/setup.sh                    download prebuilt components (fast, 5-10 minutes)
#   ./scripts/setup.sh --build            build everything from source
#   ./scripts/setup.sh --build --apps     build only apps from source, download the rest
#   ./scripts/setup.sh --apps             download only the apps component
#
# Environment:
#   GITHUB_PROXY_PREFIX    prefix for github.com downloads and clones, e.g. https://gh-proxy.com/ (for networks where
#                          github.com is slow or blocked)
#   AGENTOS_SRC_MODE       auto | submodule | sibling: where the builds take sources from, see scripts/lib/src_layout.sh
#   OPENTOOL_PYTHON        Python for the OpenTool servers (default: picked automatically)
#   OPENTOOL_BUILD_HOME    override the OpenTool build daemon's isolated HOME (default: build/opentool-home)
#
# Windows: run scripts\setup.ps1 (this script forwards to it from Git Bash).
#
# Compatible with the macOS default bash 3.2.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PARENT_DIR="$(dirname "$PROJECT_DIR")"
cd "$PROJECT_DIR" || exit 1

# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

case "$(uname -s)" in
  Darwin) HOST=macos ;;
  MINGW*|MSYS*|CYGWIN*)
    if command -v powershell.exe >/dev/null 2>&1; then
      # PowerShell binds -Name switches, not --name: translate the parts
      ps_args=()
      for arg in "$@"; do
        case "$arg" in
          --pub)     ps_args+=(-Pub) ;;
          --bins)    ps_args+=(-Bins) ;;
          --tools)   ps_args+=(-Tools) ;;
          --harness) ps_args+=(-Harness) ;;
          --apps)    ps_args+=(-Apps) ;;
          --servers) ps_args+=(-Servers) ;;
          --build)   ps_args+=(-Build) ;;
          -h|--help) ps_args+=(-Help) ;;
          *)         ps_args+=("$arg") ;;
        esac
      done
      exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$SCRIPT_DIR/setup.ps1")" ${ps_args[@]+"${ps_args[@]}"}
    fi
    echo "[ERROR] On Windows run scripts\\setup.ps1 from PowerShell." >&2
    exit 1
    ;;
  *) HOST=other ;;
esac

# ---------------------------------------------------------------------------
# Options: the parts to set up (none given = all of them)
# ---------------------------------------------------------------------------
SEL_PUB=false; SEL_BINS=false; SEL_TOOLS=false; SEL_HARNESS=false; SEL_APPS=false; SEL_SERVERS=false
SELECTED=false
BUILD_MODE=false

for arg in "$@"; do
  case "$arg" in
    --pub)     SEL_PUB=true;     SELECTED=true ;;
    --bins)    SEL_BINS=true;    SELECTED=true ;;
    --tools)   SEL_TOOLS=true;   SELECTED=true ;;
    --harness) SEL_HARNESS=true; SELECTED=true ;;
    --apps)    SEL_APPS=true;    SELECTED=true ;;
    --servers) SEL_SERVERS=true; SELECTED=true ;;
    --build)   BUILD_MODE=true ;;
    -h|--help) sed -n '3,/^# Compatible/p' "$SCRIPT_DIR/setup.sh" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    --minimal|--all|--force|--ots|--no-pub|--no-bins|--no-build|--no-ots)
      echo "[ERROR] $arg was removed: a plain ./scripts/setup.sh sets up and rebuilds everything, pass --pub --bins --tools --harness --apps --servers to set up only those parts (see --help)" >&2
      exit 2 ;;
    *) echo "[ERROR] Unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

if [ "$SELECTED" = false ]; then
  SEL_PUB=true; SEL_BINS=true; SEL_TOOLS=true; SEL_HARNESS=true; SEL_APPS=true; SEL_SERVERS=true
fi

if [ "$HOST" != macos ] && { [ "$SEL_TOOLS" = true ] || [ "$SEL_HARNESS" = true ] || [ "$SEL_APPS" = true ] || [ "$SEL_SERVERS" = true ]; }; then
  echo "[setup] The binaries, apps and OpenTool servers are built on macOS (Apple Silicon) or Windows only; skipping those parts on $(uname -s)." >&2
  SEL_TOOLS=false; SEL_HARNESS=false; SEL_APPS=false; SEL_SERVERS=false
fi

log()  { echo "[setup] $*"; }
warn() { echo "[setup][WARN] $*" >&2; }

STAGE_FAILS=""
stage_failed() {
  STAGE_FAILS="${STAGE_FAILS}  - $1: $2"$'\n'
  warn "$1 failed: $2"
}

# github_hint <submodule-path>: for a submodule hosted on github.com, how to get past a network where it is not reachable
# (git and curl ignore the macOS system proxy, so a browser can open github.com while `git clone` cannot)
github_hint() {
  local url
  url="$(git config -f .gitmodules --get "submodule.$1.url" 2>/dev/null)"
  case "$url" in
    https://github.com/*)
      [ -n "${GITHUB_PROXY_PREFIX:-}" ] || echo "; github.com is not reachable directly from this network: set GITHUB_PROXY_PREFIX=https://gh-proxy.com/ or export https_proxy=http://127.0.0.1:<proxy-port>, then run ./scripts/setup.sh again"
      ;;
  esac
}

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "[ERROR] $PROJECT_DIR is not a git checkout; submodules cannot be initialised" >&2
  exit 1
fi

# Install the post-merge git hook so `git pull` reports what needs re-setup
if [ -d "$SCRIPT_DIR/githooks" ] && [ "$(git config core.hooksPath 2>/dev/null)" != "scripts/githooks" ]; then
  git config core.hooksPath scripts/githooks
  log "Installed git hooks (scripts/githooks): git pull will report what needs re-setup"
fi

# ---------------------------------------------------------------------------
# What is already in assets/bin
# ---------------------------------------------------------------------------
# A Git LFS pointer file is ~130 bytes; a real native binary is always larger than this.
MIN_BINARY_BYTES=1024
OTS_SERVERS="file websearch markitdown crawler pty"
MIN_OTS_BYTES=1048576

# is_real_binary <path>: the file exists and is not a Git LFS pointer / placeholder
is_real_binary() {
  [ -f "$1" ] && [ "$(wc -c < "$1" | tr -d ' ')" -gt "$MIN_BINARY_BYTES" ]
}

# has_payload <component> <find args...>: assets/bin/<component> contains at least one match.
# Checking that the directory exists is not enough: tracked metadata (config.json, app.json, server.json, ...) and stray
# files such as .DS_Store keep the directories alive after the binaries are gone (for example after pulling the commit
# that moved them out of git).
has_payload() {
  local component="$1"
  shift
  [ -d "assets/bin/$component" ] || return 1
  [ -n "$(find "assets/bin/$component" "$@" 2>/dev/null | head -n 1)" ]
}

# missing_ots: the OpenTool servers without a real server.ots for this platform
missing_ots() {
  local name out=""
  for name in $OTS_SERVERS; do
    [ -n "$(find "assets/bin/opentool-server/$name/darwin-arm64" -maxdepth 1 -type f -name server.ots -size +"$MIN_OTS_BYTES"c 2>/dev/null | head -n 1)" ] || out="$out $name"
  done
  echo "${out# }"
}

# missing_apps: the bundled apps listed in assets/bin/bundled_apps/manifest.json whose build output is absent
missing_apps() {
  local manifest="assets/bin/bundled_apps/manifest.json" id out=""
  [ -f "$manifest" ] || { echo "(no manifest)"; return; }
  for id in $(python3 -c '
import json, sys
data = json.load(open(sys.argv[1]))
print(" ".join(data.get("apps", []) + data.get("systemApps", [])))' "$manifest" 2>/dev/null); do
    [ -n "$(find "assets/bin/bundled_apps/$id/darwin-arm64" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ] || out="$out $id"
  done
  echo "${out# }"
}

# bin_present <component>: succeeds when the component contains its real files (not just metadata)
bin_present() {
  case "$1" in
    whisper)         is_real_binary assets/bin/whisper/macos-arm64-metal/whisper-server \
                       || is_real_binary assets/bin/whisper/windows-x64/whisper-server.exe ;;
    qwen3-tts)       is_real_binary assets/bin/qwen3-tts/macos-arm64-metal/qwen3-tts-server \
                       || is_real_binary assets/bin/qwen3-tts/windows-x64/qwen3-tts-server.exe ;;
    llama)           has_payload llama -maxdepth 2 -type f \( -name llama-server -o -name llama-server.exe \) ;;
    agent_server)    has_payload agent_server -type f \( -name server -o -name server.exe \) ;;
    opentool-cli)    has_payload opentool-cli -type f \( -name opentool -o -name opentool.exe \) ;;
    opentool-daemon) has_payload opentool-daemon -type f \( -name opentoold -o -name opentoold.exe \) ;;
    opentool-server) [ -z "$(missing_ots)" ] ;;
    bundled_apps)    [ -z "$(missing_apps)" ] ;;
    harness_server)  has_payload harness_server -mindepth 1 -maxdepth 1 -type d ;;
    *)               return 1 ;;
  esac
}

# setup_part <component>: the setup.sh option that produces a component
setup_part() {
  case "$1" in
    llama)                                      echo --bins ;;
    agent_server|opentool-cli|opentool-daemon)  echo --tools ;;
    harness_server)                             echo --harness ;;
    bundled_apps)                               echo --apps ;;
    opentool-server)                            echo --servers ;;
  esac
}

# bin_hint <component>: how a missing component is produced
bin_hint() {
  case "$1" in
    whisper|qwen3-tts) echo "tracked in git, restore it with: git checkout -- assets/bin/$1" ;;
    llama)             echo "run: ./scripts/setup.sh --bins (or scripts/update_llama_binaries.sh)" ;;
    agent_server|opentool-cli|opentool-daemon)
                       echo "run: ./scripts/setup.sh --tools (builds packages/liteagent_server_dart and packages/opentool-util-*)" ;;
    opentool-server)   echo "missing: $(missing_ots) - run: ./scripts/setup.sh --servers (see scripts/build_opentool_server.md)" ;;
    bundled_apps)      echo "missing: $(missing_apps) - run: ./scripts/setup.sh --apps" ;;
    harness_server)    echo "run: ./scripts/setup.sh --harness (needs packages/agentos-harness)" ;;
  esac
}

# ---------------------------------------------------------------------------
# Outdated outputs
# ---------------------------------------------------------------------------
# An output that exists is outdated when it was built from other submodule commits than the ones pinned now (build stamps, see
# scripts/lib/src_layout.sh). Outputs without a stamp are never reported as outdated.

# binary_src <component>: the submodule a binary is built from
binary_src() {
  case "$1" in
    agent_server)    echo packages/liteagent_server_dart ;;
    opentool-cli)    echo packages/opentool-util-cli ;;
    opentool-daemon) echo packages/opentool-util-daemon ;;
    harness_server)  echo packages/agentos-harness ;;
  esac
}

binary_components() {
  echo "agent_server opentool-cli opentool-daemon harness_server"
}

# stale_binaries: the binaries that exist but were built from an older pin of their source
stale_binaries() {
  local c out=""
  for c in $(binary_components); do
    if bin_present "$c" && [ "$(stamp_status "$c" "$(stamp_pins "$(binary_src "$c")")")" = stale ]; then
      out="$out $c"
    fi
  done
  echo "${out# }"
}

# stamp_binaries <component>...: record the pins the given binaries were just built from
stamp_binaries() {
  local c
  for c in "$@"; do
    bin_present "$c" && stamp_write "$c" "$(stamp_heads "$(binary_src "$c")")"
  done
  return 0
}

# the bundled app ids (from manifest.json)
APP_IDS="agentos-chat harness fenn-files bret-browser cory-text agentos-pet"

# app_src_path <app-id>: the submodule path the bundled app is built from
app_src_path() {
  case "$1" in
    harness) echo "packages/agentos-harness" ;;
    *)       echo "apps/$1" ;;
  esac
}

# app_stale <app-id>: the bundled app was built from an older pin
app_stale() {
  [ "$(stamp_status "bundled_apps-$1" "$(stamp_pins "$(app_src_path "$1")")")" = stale ]
}

# apps_stale: any bundled app was built from an older pin
apps_stale() {
  local id
  for id in $APP_IDS; do
    app_stale "$id" && return 0
  done
  return 1
}

# outdated_note <component>: why an existing component is outdated (nothing when it is not)
outdated_note() {
  local name out="" state
  case "$1" in
    agent_server|opentool-cli|opentool-daemon|harness_server)
      case " $(stale_binaries) " in *" $1 "*) echo "built from an older pin of $(binary_src "$1")" ;; esac ;;
    bundled_apps)
      local stale_apps="" aid
      for aid in $APP_IDS; do
        app_stale "$aid" && stale_apps="$stale_apps $aid"
      done
      [ -n "$stale_apps" ] && echo "built from older pins:$stale_apps" ;;
    opentool-server)
      for name in $OTS_SERVERS; do
        state="$(ots_state "$name")"
        case "$state" in tag-mismatch|stale) out="$out $name($state)" ;; esac
      done
      [ -n "$out" ] && echo "rebuild needed for$out" ;;
  esac
  return 0
}

# report_bins: print which components of assets/bin really contain binaries
report_bins() {
  local component missing=0 note
  echo ""
  log "State of assets/bin (see assets/bin/README.md for how each component is produced):"
  for component in whisper qwen3-tts llama agent_server opentool-cli opentool-daemon opentool-server bundled_apps harness_server; do
    if bin_present "$component"; then
      note="$(outdated_note "$component")"
      printf '  %-18s %s\n' "$component" "present${note:+ - OUTDATED: $note (run ./scripts/setup.sh $(setup_part "$component"))}"
    else
      missing=$((missing + 1))
      printf '  %-18s %s\n' "$component" "MISSING - $(bin_hint "$component")"
    fi
  done
  if [ "$missing" -gt 0 ]; then
    echo ""
    log "$missing component(s) are missing."
  fi
  echo ""
}

# ---------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------
# The OpenTool servers are built with the opentool CLI and daemon: when --servers runs without --tools and they are missing,
# they are built first (agent_server comes with them, build_assets.sh builds the three together).
# In download mode this dependency is not needed (servers are downloaded as .ots files).
BUILD_TOOLS="$SEL_TOOLS"
if [ "$BUILD_MODE" = true ] && [ "$SEL_SERVERS" = true ] && [ "$BUILD_TOOLS" = false ] && ! { bin_present opentool-cli && bin_present opentool-daemon; }; then
  BUILD_TOOLS=true
  TOOLS_FOR_SERVERS=true
fi

# ---------------------------------------------------------------------------
# Tool check
# ---------------------------------------------------------------------------
# Only informs: a missing tool makes the stages that need it fail, the others still run.
check_tools() {
  local missing="" tool
  command -v git >/dev/null 2>&1 || missing="$missing git"
  # In download mode, most build tools are not needed
  if [ "$BUILD_MODE" = true ] || ! lock_available; then
    if [ "$SEL_PUB" = true ] || [ "$BUILD_TOOLS" = true ] || [ "$SEL_HARNESS" = true ] || [ "$SEL_APPS" = true ]; then
      command -v flutter >/dev/null 2>&1 || missing="$missing flutter"
    fi
    if [ "$BUILD_TOOLS" = true ] || [ "$SEL_HARNESS" = true ] || [ "$SEL_APPS" = true ] || [ "$SEL_SERVERS" = true ]; then
      for tool in python3 node npm; do
        command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
      done
    fi
    if [ "$SEL_HARNESS" = true ] || [ "$SEL_APPS" = true ]; then
      # the Harness and the Vitul apps are Tauri projects
      for tool in pnpm cargo; do
        command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
      done
    fi
    if [ "$SEL_SERVERS" = true ] && ! command -v brew >/dev/null 2>&1; then
      missing="$missing brew(for the file server)"
    fi
  else
    # Download mode: only need curl and python3 (for JSON parsing)
    command -v curl >/dev/null 2>&1 || missing="$missing curl"
    command -v python3 >/dev/null 2>&1 || missing="$missing python3"
    if [ "$SEL_PUB" = true ]; then
      command -v flutter >/dev/null 2>&1 || missing="$missing flutter"
    fi
  fi
  if [ -n "$missing" ]; then
    warn "Missing tools:$missing - the stages that need them will fail (see README.md / CONTRIBUTING.md for the toolchain)."
  fi
}

# ---------------------------------------------------------------------------
# 1. Submodules
# ---------------------------------------------------------------------------
# Only the submodules of the selected parts are initialised (a plain run selects all of them). Every one is updated even when
# it already exists: that is cheap when it is at the pinned commit and moves it after a `git pull`.
init_submodules() {
  local sm_entry sm_path wanted=() git_args=()

  while IFS= read -r -d '' sm_entry; do
    sm_path="${sm_entry#*$'\n'}"
    case "$sm_path" in
      packages/agentos_runtime|packages/agentos-api)
        [ "$SEL_PUB" = true ] || continue ;;
      apps/*)
        # In download mode, apps are downloaded: skip their submodules unless --build
        if [ "$BUILD_MODE" = false ] && [ "$SEL_APPS" = true ]; then continue; fi
        [ "$SEL_APPS" = true ] || continue ;;
      packages/agentos-harness)
        # the harness app is built from its web UI, harness_server from the whole repository
        # In download mode, skip unless --build
        if [ "$BUILD_MODE" = false ] && { [ "$SEL_HARNESS" = true ] || [ "$SEL_APPS" = true ]; }; then continue; fi
        [ "$SEL_HARNESS" = true ] || [ "$SEL_APPS" = true ] || continue ;;
      packages/liteagent_server_dart|packages/opentool-util-*)
        # In download mode, tools are downloaded: skip their submodules unless --build
        if [ "$BUILD_MODE" = false ] && [ "$BUILD_TOOLS" = true ]; then continue; fi
        [ "$BUILD_TOOLS" = true ] || continue ;;
      packages/opentool-server-*)
        # In download mode, servers are downloaded: skip their submodules unless --build
        if [ "$BUILD_MODE" = false ] && [ "$SEL_SERVERS" = true ]; then continue; fi
        [ "$SEL_SERVERS" = true ] || continue ;;
      *) continue ;;
    esac
    wanted+=("$sm_path")
  done < <(git config --null -f .gitmodules --get-regexp '^submodule\..*\.path$')

  if [ ${#wanted[@]} -gt 0 ]; then
    if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
      git_args=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
    fi

    log "Initialising submodules (shallow): ${wanted[*]}"
    for sm_path in "${wanted[@]}"; do
      # never --recursive here: the Harness has nested (github.com) submodules that scripts/build_assets.sh initialises when it builds harness_server.
      if ! git ${git_args[@]+"${git_args[@]}"} submodule update --init --depth 1 -- "$sm_path"; then
        stage_failed "submodule $sm_path" "git submodule update failed (network? see the message above); retry with: git submodule update --init --depth 1 -- $sm_path$(github_hint "$sm_path")"
      fi
    done
  fi

  # bret-browser expects the SDK as its sibling ("file:../agentos-sdk-ts"); provide apps/agentos-sdk-ts as a git-ignored link
  # agentos-sdk-ts is not a submodule: clone it from the pinned commit before creating the sibling link
  if [ "$SEL_APPS" = true ]; then
    if ! ensure_sdk_ts_sources; then
      stage_failed "agentos-sdk-ts" "could not clone agentos-sdk-ts from the pinned commit (network? check GITHUB_PROXY_PREFIX)"
    fi
    ensure_app_sibling_link agentos-sdk-ts
  fi
}

# ---------------------------------------------------------------------------
# 2. Dart dependencies
# ---------------------------------------------------------------------------
# Resolve child projects with Flutter's Dart SDK. The Dart command generates
# package configs without running Flutter's project migrations.
pub_get_project() (
  local project="$1" flutter_sdk="$2" lock_backup args=(--no-example)
  cd "$project" || exit 1

  if git ls-files --error-unmatch -- pubspec.lock >/dev/null 2>&1; then
    if [ -f pubspec.lock ]; then
      # A path dependency can make a committed lock stale. Preserve the
      # checkout's original lock and keep the freshly resolved package config.
      lock_backup="$(mktemp "${TMPDIR:-/tmp}/agentos-setup-pub-lock.XXXXXX")" || exit 1
      if ! cp -p pubspec.lock "$lock_backup"; then
        rm -f "$lock_backup"
        exit 1
      fi
      trap '
        pub_result=$?
        if ! cmp -s "$lock_backup" pubspec.lock && ! cp -p "$lock_backup" pubspec.lock; then
          warn "Could not restore $PWD/pubspec.lock (original: $lock_backup)"
          exit 1
        fi
        rm -f "$lock_backup"
        exit "$pub_result"
      ' EXIT
    else
      args+=(--enforce-lockfile)
    fi
  fi

  FLUTTER_ROOT="$flutter_sdk" "$flutter_sdk/bin/cache/dart-sdk/bin/dart" pub get "${args[@]}"
)

# Discover tracked manifests, including nested tools, outside archived sources.
pub_get_checkout() {
  local flutter_sdk="$1" checkout="$2" manifest project
  shift 2
  while IFS= read -r -d '' manifest; do
    [ -f "$checkout/$manifest" ] || continue
    project="$(dirname "$checkout/$manifest")"
    log "Running dart pub get in ${project#./}"
    pub_get_project "$project" "$flutter_sdk" \
      || stage_failed "dart pub get (${project#./})" "failed (see the output above)"
  done < <(git -C "$checkout" ls-files -z -- "$@" \
    ':(exclude,glob)**/vendor/**' ':(exclude,glob)**/vender/**' \
    ':(exclude,glob)tool/**')
}

resolve_pub_dependencies() {
  local entry checkout flutter_bin flutter_sdk
  if ! flutter_bin="$(command -v flutter)"; then
    stage_failed "flutter pub get" "flutter not found in PATH"
    return
  fi
  if [ ! -f packages/agentos_runtime/pubspec.yaml ]; then
    stage_failed "flutter pub get" "packages/agentos_runtime is not initialised"
  else
    log "Running flutter pub get"
    flutter pub get || stage_failed "flutter pub get" "failed (see the output above)"
  fi

  flutter_bin="$(realpath "$flutter_bin" 2>/dev/null || printf '%s\n' "$flutter_bin")"
  flutter_sdk="$(dirname "$(dirname "$flutter_bin")")"
  if [ ! -x "$flutter_sdk/bin/cache/dart-sdk/bin/dart" ] && [ "$HOST" = macos ]; then
    # Version-manager shims may sit outside the SDK they launch.
    flutter_sdk="$(flutter --version --machine | /usr/bin/plutil -extract flutterRoot raw -o - - 2>/dev/null)"
  fi
  if [ ! -x "$flutter_sdk/bin/cache/dart-sdk/bin/dart" ]; then
    stage_failed "dart pub get" "could not find the Dart SDK used by Flutter"
    return
  fi

  pub_get_checkout "$flutter_sdk" . ':(glob)**/pubspec.yaml' ':(exclude)pubspec.yaml'
  # Every submodule that is checked out (this run or an earlier one) may need its own package config.
  while IFS= read -r -d '' entry; do
    checkout="${entry#*$'\n'}"
    [ -e "$checkout/.git" ] || continue
    pub_get_checkout "$flutter_sdk" "$checkout" ':(glob)**/pubspec.yaml'
  done < <(git config --null -f .gitmodules --get-regexp '^submodule\..*\.path$')
}

# ---------------------------------------------------------------------------
# 3. llama.cpp
# ---------------------------------------------------------------------------
fetch_llama() {
  if ! command -v zsh >/dev/null 2>&1; then
    stage_failed "llama.cpp" "zsh not found: scripts/update_llama_binaries.sh needs it"
    return 0
  fi
  log "Fetching the pinned llama.cpp binaries"
  # Only download the llama binary for the current host platform (not all existing ones)
  local llama_plat
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)   llama_plat="macos-arm64-metal" ;;
    MINGW*-*|MSYS*-*) llama_plat="windows-x64" ;;
  esac
  LLAMA_PLATFORMS="${llama_plat:-}" zsh "$SCRIPT_DIR/update_llama_binaries.sh"
  # the downloader exits 0 even when a download failed, so judge by the result
  bin_present llama \
    || stage_failed "llama.cpp" "download failed (see the output above; behind a slow/blocked github.com set GITHUB_PROXY_PREFIX), retry: ./scripts/setup.sh --bins"
}

# ---------------------------------------------------------------------------
# 4-6. Build
# ---------------------------------------------------------------------------
# scripts/build_assets.sh builds assets/bin from the pinned submodules: no pull, no flutter release build, no signing, no DMG.
# It shares its build functions with scripts/build_macos.sh (scripts/lib/assets_build.sh) but setup never runs the release script.
build_assets() {
  bash "$SCRIPT_DIR/build_assets.sh" "$@"
}

# build_binaries: agent_server + opentool CLI / daemon (BUILD_TOOLS) and / or harness_server (SEL_HARNESS), always rebuilt
build_binaries() {
  local extra=(--skip-apps) built=""
  if [ "$BUILD_TOOLS" = true ]; then
    built="agent_server opentool-cli opentool-daemon"
  else
    extra+=(--skip-tools)
  fi
  if [ "$SEL_HARNESS" = true ]; then
    built="$built harness_server"
  else
    extra+=(--skip-harness)
  fi
  [ "${TOOLS_FOR_SERVERS:-false}" = true ] && log "The opentool CLI / daemon are missing and the OpenTool servers are built with them: building them first"
  log "Building ${built# }"
  if build_assets "${extra[@]}"; then
    # shellcheck disable=SC2086
    stamp_binaries $built
  else
    stage_failed "binaries" "scripts/build_assets.sh failed while building${built:+ $built} (see the output above); retry: ./scripts/setup.sh$([ "$BUILD_TOOLS" = true ] && echo ' --tools')$([ "$SEL_HARNESS" = true ] && echo ' --harness')"
  fi
}

build_apps() {
  log "Building the bundled apps"
  if build_assets --skip-binaries; then
    local aid
    for aid in $APP_IDS; do
      local app_dir="assets/bin/bundled_apps/$aid"
      [ -d "$app_dir" ] && [ -n "$(find "$app_dir/$DOWNLOAD_PLATFORM" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ] \
        && stamp_write "bundled_apps-$aid" "$(stamp_heads "$(app_src_path "$aid")")"
    done
  else
    stage_failed "bundled apps" "scripts/build_assets.sh failed while building the apps (see the output above); retry: ./scripts/setup.sh --apps"
  fi
}

# build_all: build both binaries and apps in a single build_assets.sh invocation (no skip flags).
# Used when --build mode selects both binaries and apps, so the user sees a single consistent run.
build_all() {
  local extra=() built=""
  if [ "$BUILD_TOOLS" = true ]; then
    built="agent_server opentool-cli opentool-daemon"
  else
    extra+=(--skip-tools)
  fi
  if [ "$SEL_HARNESS" = true ]; then
    built="$built harness_server"
  else
    extra+=(--skip-harness)
  fi
  [ "${TOOLS_FOR_SERVERS:-false}" = true ] && log "The opentool CLI / daemon are missing and the OpenTool servers are built with them: building them first"
  log "Building ${built# } + bundled_apps"
  if build_assets ${extra[@]+"${extra[@]}"}; then
    # shellcheck disable=SC2086
    stamp_binaries $built
    local aid
    for aid in $APP_IDS; do
      local app_dir="assets/bin/bundled_apps/$aid"
      [ -d "$app_dir" ] && [ -n "$(find "$app_dir/$DOWNLOAD_PLATFORM" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ] \
        && stamp_write "bundled_apps-$aid" "$(stamp_heads "$(app_src_path "$aid")")"
    done
  else
    stage_failed "build all" "scripts/build_assets.sh failed (see the output above); retry: ./scripts/setup.sh --build"
  fi
}

build_ots() {
  bash "$SCRIPT_DIR/build_opentool_servers.sh" --force \
    || stage_failed "opentool servers" "see the summary above; fix the cause and re-run: ./scripts/setup.sh --servers"
}

# ---------------------------------------------------------------------------
# Download mode support
# ---------------------------------------------------------------------------
# shellcheck source=lib/component_download.sh
source "$SCRIPT_DIR/lib/component_download.sh"

# Detect download platform
case "$(uname -s)" in
  Darwin)
    case "$(uname -m)" in
      arm64) DOWNLOAD_PLATFORM="darwin-arm64" ;;
      *)     DOWNLOAD_PLATFORM="darwin-x64" ;;
    esac
    ;;
  MINGW*|MSYS*|CYGWIN*) DOWNLOAD_PLATFORM="windows-x64" ;;
  *) DOWNLOAD_PLATFORM="unknown" ;;
esac

# download_tools: download agent_server, opentool-cli, opentool-daemon from the lock
download_tools() {
  log "Downloading prebuilt tools (agent_server, opentool-cli, opentool-daemon)"
  if ! download_component_group agent_server opentool-cli opentool-daemon; then
    stage_failed "download tools" "one or more tool downloads failed (see the output above); retry: ./scripts/setup.sh --tools, or use --build to compile from source"
  fi
}

# download_harness: download harness_server from the lock
download_harness() {
  log "Downloading prebuilt harness_server"
  if ! download_component_group harness_server; then
    stage_failed "download harness" "harness_server download failed (see the output above); retry: ./scripts/setup.sh --harness, or use --build to compile from source"
  fi
}

# download_apps: download each bundled app individually from the lock
download_apps() {
  local app_keys=""
  local aid
  for aid in $APP_IDS; do
    app_keys="$app_keys bundled_apps/$aid"
  done
  log "Downloading prebuilt bundled_apps (${APP_IDS})"
  # shellcheck disable=SC2086
  if ! download_component_group $app_keys; then
    stage_failed "download apps" "one or more bundled_app downloads failed (see the output above); retry: ./scripts/setup.sh --apps, or use --build to compile from source"
  fi
}

# download_servers: download all opentool servers from the lock
download_servers() {
  log "Downloading prebuilt OpenTool servers"
  if ! download_component_group \
    opentool-server/file opentool-server/websearch opentool-server/markitdown \
    opentool-server/crawler opentool-server/pty; then
    stage_failed "download servers" "one or more server downloads failed (see the output above); retry: ./scripts/setup.sh --servers, or use --build to compile from source"
  fi
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
check_tools

init_submodules

[ "$SEL_PUB" = true ] && resolve_pub_dependencies
[ "$SEL_BINS" = true ] && fetch_llama

# When both binaries and apps need to be built from source, build everything in a single build_assets.sh
# invocation so the user sees one consistent run instead of two passes with confusing skip flags.
BUILD_BINARIES=false
{ [ "$BUILD_TOOLS" = true ] || [ "$SEL_HARNESS" = true ]; } && BUILD_BINARIES=true

# Determine whether to use the combined build path (single build_assets.sh invocation)
USE_BUILD_ALL=false
if [ "$BUILD_BINARIES" = true ] && [ "$SEL_APPS" = true ]; then
  if [ "$BUILD_MODE" = true ]; then
    USE_BUILD_ALL=true
  elif ! lock_available; then
    USE_BUILD_ALL=true
  fi
fi

if [ "$USE_BUILD_ALL" = true ]; then
  [ "$USE_BUILD_ALL" = true ] && [ "$BUILD_MODE" = false ] && warn "components.lock not found or invalid, falling back to build from source"
  build_all
else
  # Tools (agent_server, opentool-cli, opentool-daemon) + harness_server
  if [ "$BUILD_BINARIES" = true ]; then
    if [ "$BUILD_MODE" = true ]; then
      build_binaries
    elif lock_available; then
      [ "$BUILD_TOOLS" = true ] && download_tools
      [ "$SEL_HARNESS" = true ] && download_harness
    else
      warn "components.lock not found or invalid, falling back to build from source"
      build_binaries
    fi
  fi

  # Bundled apps
  if [ "$SEL_APPS" = true ]; then
    if [ "$BUILD_MODE" = true ]; then
      build_apps
    elif lock_available; then
      download_apps
    else
      warn "components.lock not found or invalid, falling back to build from source"
      build_apps
    fi
  fi
fi

# OpenTool servers
if [ "$SEL_SERVERS" = true ]; then
  if [ "$BUILD_MODE" = true ]; then
    build_ots
  elif lock_available; then
    download_servers
  else
    warn "components.lock not found or invalid, falling back to build from source"
    build_ots
  fi
fi

report_bins

# Generate the machine-readable component snapshot (non-fatal)
bash "$SCRIPT_DIR/generate_components_json.sh" 2>/dev/null \
  || warn "Could not generate build/COMPONENTS.json (non-fatal)"

if [ -n "$STAGE_FAILS" ]; then
  echo "[setup] Finished with failures:"
  printf '%s' "$STAGE_FAILS"
  echo "[setup] Fix the causes and run ./scripts/setup.sh again (or only the failed parts: --pub --bins --tools --harness --apps --servers)."
  exit 1
fi
log "Done."
