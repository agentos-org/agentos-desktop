#!/bin/bash
# build_vitul_bundled_apps.sh
# Build the built-in Vitul apps (agentos-chat, cory-text, fenn-files, agentos-pet) for macOS arm64.
#
# lib/assets_build.sh calls this script for the built-in Vitul apps. The process is:
#   toolchain checks -> pinned pnpm (or `npm ci`) -> `vitul build --bundles app` -> artifact verification ->
#   launcher icon (cory-text, fenn-files: `vitul icon app-icon.png --png 512` -> <output-dir>/<app-id>/icon.png) ->
#   copy to the output name -> write the package.json version into app.json.
# The source is NOT pulled here (the caller already did that). It is resolved with lib/src_layout.sh: the git submodule when it is
# initialised, otherwise the sibling directory ../<name> (override with AGENTOS_SRC_MODE=auto|submodule|sibling).
#
# Usage: ./scripts/build_vitul_bundled_apps.sh [--apps id1,id2,...|all] [--output-dir <dir>]
#       Available app ids: agentos-chat, cory-text, fenn-files, agentos-pet
#       Note: "agentos-pet" is built with npm (package-lock.json); the other projects use pnpm.
#
# Build artifacts are output to <output-dir>/<app-id>/darwin-arm64/ (default assets/bin/bundled_apps),
# with the same structure as assets/bin/bundled_apps/.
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
OUTPUT_DIR="$ASSETS_BIN/bundled_apps"
PLATFORM="darwin-arm64"
SUPPORTED_APPS="agentos-chat cory-text fenn-files agentos-pet"

# Source layout helpers: resolve_src_dir picks the git submodule (apps/ or packages/) when it is initialised
# and falls back to the sibling directory ../<name>. Override with AGENTOS_SRC_MODE=auto|submodule|sibling.
# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

BUILD_APP_LIST=""

# ============================================================================
# Argument parsing
# ============================================================================
NEXT_IS_APPS=false
NEXT_IS_OUTPUT_DIR=false
for arg in "$@"; do
  if [ "$NEXT_IS_APPS" = true ]; then
    for id in $(echo "$arg" | tr ',' ' '); do
      BUILD_APP_LIST="${BUILD_APP_LIST}|${id}|"
    done
    NEXT_IS_APPS=false
    continue
  fi
  if [ "$NEXT_IS_OUTPUT_DIR" = true ]; then
    OUTPUT_DIR="$arg"
    NEXT_IS_OUTPUT_DIR=false
    continue
  fi
  case $arg in
    --apps)                  NEXT_IS_APPS=true ;;
    --output-dir)            NEXT_IS_OUTPUT_DIR=true ;;
    --output-dir=*)          OUTPUT_DIR="${arg#--output-dir=}" ;;
    --apps=*)
      for id in $(echo "${arg#--apps=}" | tr ',' ' '); do
        BUILD_APP_LIST="${BUILD_APP_LIST}|${id}|"
      done
      ;;
    --help|-h)
      echo "Usage: $0 [options]"
      echo "  --apps <id1,id2,...|all> Bundled Vitul apps to build (comma-separated; builds nothing if omitted)"
      echo "                           Pass 'all' to build everything"
      echo "                           Available ids: $(echo "$SUPPORTED_APPS" | tr ' ' ',')"
      echo "                           agentos-pet is built with npm (package-lock.json), the rest with pnpm"
      echo "  --output-dir <dir>       Build output directory (default assets/bin/bundled_apps)"
      echo ""
      echo "Source directory: prefers the initialized git submodule, otherwise falls back to the sibling directory (AGENTOS_SRC_MODE=auto|submodule|sibling)"
      echo "Build output goes to: <output-dir>/<app-id>/$PLATFORM/"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg (use --help for help)"
      exit 1
      ;;
  esac
done

# ============================================================================
# Expand "all" to all supported apps
# ============================================================================
if echo "$BUILD_APP_LIST" | grep -qF "|all|" 2>/dev/null; then
  BUILD_APP_LIST=""
  for id in $SUPPORTED_APPS; do
    BUILD_APP_LIST="${BUILD_APP_LIST}|${id}|"
  done
fi

# ============================================================================
# pnpm supply-chain policy preprocessing: disable minimumReleaseAge
# ============================================================================
# pnpm 11 defaults to minimumReleaseAge=1440 (newly published packages must wait 24 hours before they can be installed),
# and when verifying the lockfile under CI (frozen-lockfile), it rejects freshly published internal packages (such as agentos-sdk-ts),
# reporting ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION. --dangerously-allow-all-builds only allows
# postinstall scripts and has no effect on this policy.
# Turn it off uniformly via an environment variable; all pnpm invocations inherit it,
# and there is no need to modify pnpm-workspace.yaml in each app project (the original project's git state is not polluted).
export pnpm_config_minimum_release_age=0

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

is_app_selected() {
  local app_id="$1"
  echo "$BUILD_APP_LIST" | grep -qF "|${app_id}|" 2>/dev/null
}

# get_app_mapping <app id>: print "<source directory name>|<output app name>"
get_app_mapping() {
  case "$1" in
    # agentos-chat: GitHub agentos-org/agentos-chat (apps/agentos-chat). Its productName is "AgentOS Chat"; the output name Chat.app is kept for app.json.
    agentos-chat)  echo "agentos-chat|Chat.app" ;;
    cory-text)     echo "cory-text|Cory.app" ;;
    fenn-files)    echo "fenn-files|Fenn.app" ;;
    agentos-pet)   echo "agentos-pet|AgentOS Pet.app" ;;
    *)             echo "" ;;
  esac
}

# get_app_icon_source <app id>: print the source icon (relative to the app source directory) that the launcher icon
# <output-dir>/<app-id>/icon.png is generated from at build time; print nothing for apps that keep a hand-maintained icon.png.
# Only pnpm projects are listed here: generate_bundled_app_icon runs `pnpm vitul icon`.
get_app_icon_source() {
  case "$1" in
    cory-text|fenn-files) echo "app-icon.png" ;;
    *)                    echo "" ;;
  esac
}

# Initialize the app output directory: create it automatically if app.json does not exist
init_app_output_dir() {
  local app_id="$1"
  local app_name="$2"
  local app_output="$OUTPUT_DIR/$app_id"
  mkdir -p "$app_output"

  local dst_json="$app_output/app.json"
  if [ ! -f "$dst_json" ]; then
    python3 -c "
import json
data = {'id': '$app_id', 'name': '$app_name', 'version': '0.0.0', 'platforms': {}}
with open('$dst_json', 'w', encoding='utf-8') as f:
    json.dump(data, f, indent=4, ensure_ascii=False)
" 2>/dev/null
    log_info "  Created app.json: $dst_json"
  fi
}

# json_field <json file> <dotted path>: read a JSON field; output an empty string if it does not exist
json_field() {
  python3 -c '
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8-sig") as f:
        value = json.load(f)
    for key in sys.argv[2].split("."):
        value = value.get(key) if isinstance(value, dict) else None
    print(value if value is not None else "")
except Exception:
    print("")
' "$1" "$2" 2>/dev/null || true
}

# version_ge <actual version> <minimum version>: compare numerically as major.minor.patch; return 0 if the actual version >= the minimum version
version_ge() {
  local actual="${1#v}"
  local required="${2#v}"
  local IFS=.
  local -a a_parts=($actual)
  local -a r_parts=($required)
  local i x y
  for i in 0 1 2; do
    x="${a_parts[$i]:-0}"
    y="${r_parts[$i]:-0}"
    # Strip suffixes such as -beta / +build and keep only the leading digits
    x="${x%%[!0-9]*}"
    y="${y%%[!0-9]*}"
    x="${x:-0}"
    y="${y:-0}"
    if [ "$x" -gt "$y" ]; then return 0; fi
    if [ "$x" -lt "$y" ]; then return 1; fi
  done
  return 0
}

# check_vitul_toolchain <label> <source dir> <Rust target>
# Validate the development requirements: Node.js >= package.json engines.node (default 22.13.0),
# Rust >= 1.88.0, and make sure the target Rust target is installed (installed automatically when missing and rustup is available).
check_vitul_toolchain() {
  local label="$1"
  local src_dir="$2"
  local rust_target="$3"

  local min_node min_rust="1.88.0"
  min_node="$(json_field "$src_dir/package.json" engines.node)"
  min_node="${min_node#>=}"
  min_node="${min_node#v}"
  min_node="${min_node:-22.13.0}"

  if ! command -v node > /dev/null 2>&1; then
    log_error "  $label build requires Node.js >= $min_node, but node was not found"
    return 1
  fi
  local node_version
  node_version="$(node -v)"
  if ! version_ge "$node_version" "$min_node"; then
    log_error "  $label build requires Node.js >= $min_node, current is $node_version"
    return 1
  fi

  if ! command -v rustc > /dev/null 2>&1 || ! command -v cargo > /dev/null 2>&1; then
    log_error "  $label build requires Rust >= $min_rust, but rustc/cargo was not found"
    return 1
  fi
  local rust_version
  rust_version="$(rustc --version | awk '{print $2}')"
  if ! version_ge "$rust_version" "$min_rust"; then
    log_error "  $label build requires Rust >= $min_rust, current is $rust_version"
    return 1
  fi

  local target_libdir
  target_libdir="$(rustc --print target-libdir --target "$rust_target" 2>/dev/null || true)"
  if [ -z "$target_libdir" ] || [ ! -d "$target_libdir" ]; then
    if command -v rustup > /dev/null 2>&1; then
      log_warn "  Rust target $rust_target is not installed, running rustup target add..."
      rustup target add "$rust_target" 2>&1 | while IFS= read -r line; do echo "    $line"; done
      if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        log_error "  rustup target add $rust_target failed"
        return 1
      fi
    else
      log_error "  Rust target $rust_target is not installed and rustup was not found, please install the target manually"
      return 1
    fi
  fi

  log_info "  Toolchain check passed: node $node_version, rustc $rust_version, target $rust_target"
  return 0
}

# ensure_project_pnpm <source dir>
# Make sure `pnpm -v` inside the source directory matches the packageManager (pnpm@x.y.z) in package.json.
# Background: some projects pin a pnpm version whose corepack shim cannot start (the pnpm 12 extracted by corepack 0.34.x only has bin/pnpm.mjs,
# and cannot find the bin/pnpm.cjs required by the corepack metadata, so the pnpm shim on PATH fails directly with MODULE_NOT_FOUND).
# Approach: do not rely on corepack; use npm to install the corresponding pnpm version (including native binaries) to
# ~/.cache/agentos-desktop/pnpm/<version>, and prepend its .bin to the current shell's PATH (without modifying the global installation).
# The caller should use it in a subshell, so that PATH changes do not leak into the builds of other apps.
ensure_project_pnpm() {
  local src_dir="$1"
  local required_version=""
  local pm_spec
  pm_spec="$(json_field "$src_dir/package.json" packageManager)"
  case "$pm_spec" in
    pnpm@*)
      required_version="${pm_spec#pnpm@}"
      required_version="${required_version%%+*}"
      ;;
  esac

  local current_version
  current_version="$(cd "$src_dir" && pnpm -v 2>/dev/null | tail -n 1 || true)"

  if [ -z "$required_version" ]; then
    if [ -n "$current_version" ]; then
      log_info "  pnpm $current_version (package.json does not pin a pnpm version)"
      return 0
    fi
    log_error "  No usable pnpm found"
    return 1
  fi

  if [ "$current_version" = "$required_version" ]; then
    log_info "  pnpm $current_version (matches packageManager)"
    return 0
  fi

  if [ -n "$current_version" ]; then
    log_warn "  Current pnpm $current_version does not match the $required_version required by packageManager, using a standalone pnpm@$required_version instead"
  else
    log_warn "  Current pnpm is unavailable in $(basename "$src_dir") (common cause: corepack cannot start pnpm@$required_version), using a standalone pnpm@$required_version"
  fi

  if ! command -v npm > /dev/null 2>&1; then
    log_error "  npm not found, cannot install pnpm@$required_version"
    return 1
  fi

  local tools_dir="${AGENTOS_BUILD_TOOLS_DIR:-$HOME/.cache/agentos-desktop}/pnpm/$required_version"
  local tools_bin="$tools_dir/node_modules/.bin"

  if [ ! -x "$tools_bin/pnpm" ] || [ "$("$tools_bin/pnpm" -v 2>/dev/null | tail -n 1)" != "$required_version" ]; then
    log_info "  npm install pnpm@$required_version -> $tools_dir"
    rm -rf "$tools_dir"
    mkdir -p "$tools_dir"
    npm install --prefix "$tools_dir" "pnpm@$required_version" --no-audit --no-fund --loglevel=error 2>&1 | while IFS= read -r line; do echo "    $line"; done
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
      log_error "  npm install pnpm@$required_version failed"
      return 1
    fi
  fi

  export PATH="$tools_bin:$PATH"
  hash -r

  current_version="$(cd "$src_dir" && pnpm -v 2>/dev/null | tail -n 1 || true)"
  if [ "$current_version" != "$required_version" ]; then
    log_error "  pnpm version still does not match: expected $required_version, actual ${current_version:-unavailable}"
    return 1
  fi
  log_success "  Enabled pnpm $current_version ($tools_bin)"
  return 0
}

# run_indented <command...>: run the command, indent the output uniformly by 4 spaces, and return the command's own exit code.
# `cmd | while read` swallows cmd's exit code; PIPESTATUS is used here to retrieve it, so callers can explicitly detect failures.
run_indented() {
  "$@" 2>&1 | while IFS= read -r line; do echo "    $line"; done
  return "${PIPESTATUS[0]}"
}

# vitul_bundle_name <source dir>: print "<productName>.app" taken from vitul.conf.json (prints nothing if it cannot be read)
vitul_bundle_name() {
  local product_name
  product_name="$(json_field "$1/vitul.conf.json" productName)"
  if [ -n "$product_name" ]; then
    echo "${product_name}.app"
  fi
}

# detect_node_package_manager <source dir>
# Prints "npm" for a project that only ships package-lock.json (agentos-pet), and "pnpm" for everything else (every other Vitul project has pnpm-lock.yaml).
detect_node_package_manager() {
  local src_dir="$1"
  if [ ! -f "$src_dir/pnpm-lock.yaml" ] && [ -f "$src_dir/package-lock.json" ]; then
    echo "npm"
  else
    echo "pnpm"
  fi
}

# generate_bundled_app_icon <app id> <source dir> <destination png>
# Write the launcher icon of a bundled app (assets/bin/bundled_apps/<id>/icon.png: what Desktop shows in its launcher, it is no longer
# extracted from the .app) from the app's source icon on every build, the way the Harness build does, instead of relying on a
# hand-copied file that goes stale when the app icon changes. `vitul icon --png 512` renders into a temporary directory, so the
# tracked src-vitul/icons of the app checkout are never rewritten. Run it after the dependencies are installed, and in a context where
# `pnpm` is the project's pinned version (see build_vitul_macos_app); the working directory must be the app source directory.
generate_bundled_app_icon() {
  local app_id="$1"
  local src_dir="$2"
  local dest="$3"

  local icon_name icon_source
  icon_name="$(get_app_icon_source "$app_id")"
  icon_source="$src_dir/$icon_name"
  if [ -z "$icon_name" ] || [ ! -f "$icon_source" ]; then
    log_error "  $app_id source icon does not exist: ${icon_source}, cannot generate icon.png for bundled_apps"
    return 1
  fi

  local icon_dir
  icon_dir="$(mktemp -d "${TMPDIR:-/tmp}/agentos-app-icon.XXXXXX")" || return 1

  log_info "  pnpm vitul icon $icon_name --png 512 (generating the launcher icon)..."
  if ! run_indented pnpm vitul icon "$icon_source" --output "$icon_dir" --png 512; then
    rm -rf "$icon_dir"
    log_error "  $app_id pnpm vitul icon failed"
    return 1
  fi
  if [ ! -s "$icon_dir/512x512.png" ]; then
    rm -rf "$icon_dir"
    log_error "  $app_id vitul icon did not produce 512x512.png"
    return 1
  fi

  if ! mkdir -p "$(dirname "$dest")" || ! cp -f "$icon_dir/512x512.png" "$dest"; then
    rm -rf "$icon_dir"
    log_error "  $app_id cannot write the icon: $dest"
    return 1
  fi
  rm -rf "$icon_dir"
  log_success "  Generated launcher icon: $dest"
  return 0
}

# ============================================================================
# build_vitul_macos_app: build a plain Vitul desktop app (no sidecar) for macOS arm64
# ============================================================================
# agentos-chat / cory-text / fenn-files (migrated from Flutter) share one layout; agentos-pet uses the same layout, but it is an npm project:
# `npm ci` and `npm run vitul -- build` replace the pnpm commands, see detect_node_package_manager:
#   - package.json exposes `pnpm vitul` (scripts/vitul.mjs in cory-text / fenn-files / agentos-pet, the plain `vitul` CLI in agentos-chat); the wrapper only
#     pins TAURI_APP_PATH=src-vitul and never bumps the version, so it is safe to call directly,
#   - the backend (fenn-core / vitul-backend) is a Rust crate linked into the app process, so there is no sidecar to bundle,
#   - `pnpm vitul build --bundles app` writes <productName>.app and skips the DMG.
# cory-text and fenn-files are Cargo workspaces rooted at the project directory, so the bundle lands in target/release/bundle/macos/;
# agentos-chat and agentos-pet are standalone crates (src-vitul), so theirs lands in src-vitul/target/release/bundle/macos/. Both locations are searched.
# The bundle is named after productName (e.g. "Cory Text.app"), which differs from the output name kept for assets/bin/bundled_apps
# (e.g. "Cory.app"): <bundle_name> here is the productName-based name, and the caller copies the result to the output name.
# When <icon_dest> (4th argument, optional) is given, the launcher icon of the app is also generated into that file after the build succeeded,
# see generate_bundled_app_icon: it needs the pnpm pinned here, which is why it runs inside this function.
# Define the function body in a subshell: PATH changes made by ensure_project_pnpm do not leak into the builds of other apps.
# Note: this function is invoked as `build_vitul_macos_app ... || return 1`, so set -e has no effect inside it,
# so every step checks the exit code explicitly; old bundles are deleted before the build, so leftovers in target cannot mask a build failure.
build_vitul_macos_app() (
  local app_id="$1"
  local src_dir="$2"
  local bundle_name="$3"
  local icon_dest="${4:-}"
  local triple="aarch64-apple-darwin"

  if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
    log_error "  $app_id is only built for darwin-arm64 in this script, Apple silicon macOS is required (current: $(uname -s)/$(uname -m))"
    return 1
  fi
  if ! xcode-select -p > /dev/null 2>&1; then
    log_error "  $app_id requires Xcode Command Line Tools, run first: xcode-select --install"
    return 1
  fi

  local pkg_manager
  pkg_manager="$(detect_node_package_manager "$src_dir")"

  check_vitul_toolchain "$app_id" "$src_dir" "$triple" || return 1
  if [ "$pkg_manager" = "pnpm" ]; then
    ensure_project_pnpm "$src_dir" || return 1
  fi

  cd "$src_dir" || return 1

  if [ "$pkg_manager" = "npm" ]; then
    # `npm ci` installs strictly from package-lock.json (the npm counterpart of `pnpm install --frozen-lockfile`) and recreates node_modules.
    # It empties the old node_modules itself, and on macOS Finder / Spotlight may drop a .DS_Store into a directory right after npm emptied it,
    # which fails its rmdir with ENOTEMPTY and leaves a half-deleted node_modules. Remove it up front (retrying) so npm has nothing to rmdir.
    local attempt
    for attempt in 1 2 3; do
      rm -rf node_modules 2> /dev/null
      [ ! -e node_modules ] && break
      sleep 1
    done
    [ -e node_modules ] && log_warn "  $app_id cannot pre-clean node_modules, npm ci may fail with ENOTEMPTY; close the directory if it is open in Finder and retry"
    log_info "  npm ci..."
    if ! run_indented npm ci --no-audit --no-fund; then
      log_error "  $app_id npm ci failed"
      return 1
    fi
  else
    # pnpm 11+ hard-fails with ERR_PNPM_IGNORED_BUILDS on unapproved build scripts, so approve them on the command line, but not when the
    # project already declares build permissions (cory-text has allowBuilds in pnpm-workspace.yaml): stacking both reports
    # ERR_PNPM_CONFIG_CONFLICT_BUILT_DEPENDENCIES and makes the install fail.
    local install_args="--frozen-lockfile"
    if ! grep -qE '^(allowBuilds|onlyBuiltDependencies|neverBuiltDependencies):' pnpm-workspace.yaml 2>/dev/null; then
      install_args="$install_args --dangerously-allow-all-builds"
    fi
    log_info "  pnpm install $install_args..."
    # install_args is intentionally unquoted so that it splits into separate arguments
    if ! run_indented pnpm install $install_args; then
      log_error "  $app_id pnpm install failed"
      return 1
    fi
  fi

  # Record the package.json version before the build: it is both the version written into app.json and what is used after the build to assert the version was not changed
  local version_before
  version_before="$(json_field "$src_dir/package.json" version)"
  if [ -z "$version_before" ]; then
    log_error "  Cannot read the version of $app_id from $src_dir/package.json"
    return 1
  fi
  log_info "  $app_id version taken from package.json: $version_before (packaging does not modify the version)"

  local bundle_dirs=(
    "$src_dir/target/release/bundle/macos"
    "$src_dir/src-vitul/target/release/bundle/macos"
  )
  local bundle_dir
  for bundle_dir in "${bundle_dirs[@]}"; do
    rm -rf "${bundle_dir:?}/$bundle_name"
  done

  if [ "$pkg_manager" = "npm" ]; then
    # npm needs `--` to forward the arguments to the `vitul` script (scripts/vitul.mjs)
    log_info "  APPLE_SIGNING_IDENTITY=\"-\" npm run vitul -- build --bundles app (frontend + Rust, skipping DMG)..."
    if ! run_indented env APPLE_SIGNING_IDENTITY="-" npm run vitul -- build --bundles app; then
      log_error "  $app_id npm run vitul build failed"
      return 1
    fi
  else
    log_info "  APPLE_SIGNING_IDENTITY=\"-\" pnpm vitul build --bundles app (frontend + Rust, skipping DMG)..."
    if ! run_indented env APPLE_SIGNING_IDENTITY="-" pnpm vitul build --bundles app; then
      log_error "  $app_id pnpm vitul build failed"
      return 1
    fi
  fi

  # ---- Artifact verification ----
  local app_path=""
  for bundle_dir in "${bundle_dirs[@]}"; do
    if [ -d "$bundle_dir/$bundle_name" ]; then
      app_path="$bundle_dir/$bundle_name"
      break
    fi
  done
  if [ -z "$app_path" ]; then
    log_error "  $app_id Build output does not exist: $bundle_name (searched: ${bundle_dirs[*]})"
    return 1
  fi

  if ! run_indented codesign --verify --deep --strict "$app_path"; then
    log_error "  $app_id .app signature verification failed (codesign --verify --deep --strict)"
    return 1
  fi

  local plist="$app_path/Contents/Info.plist"
  local exe_name exe_path
  exe_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist" 2>/dev/null || true)"
  exe_path="$app_path/Contents/MacOS/$exe_name"
  if [ -z "$exe_name" ] || [ ! -x "$exe_path" ]; then
    log_error "  $app_id main executable is missing or not executable: ${exe_name:-<CFBundleExecutable is empty>}"
    return 1
  fi
  if ! file "$exe_path" | grep -q 'arm64'; then
    log_error "  $app_id main executable is not arm64: $(file "$exe_path")"
    return 1
  fi

  local expected_id actual_id
  expected_id="$(json_field "$src_dir/vitul.conf.json" identifier)"
  actual_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || true)"
  if [ -n "$expected_id" ] && [ "$actual_id" != "$expected_id" ]; then
    log_error "  $app_id Bundle ID mismatch: expected $expected_id, actual ${actual_id:-<empty>}"
    return 1
  fi

  # Assertion: packaging did not change the version in package.json
  local version_after
  version_after="$(json_field "$src_dir/package.json" version)"
  if [ "$version_after" != "$version_before" ]; then
    log_error "  package.json version changed during packaging: $version_before -> ${version_after:-empty}, packaging must not modify the version"
    return 1
  fi

  # Launcher icon (bundled_apps/<id>/icon.png), written only after the build and its checks passed
  if [ -n "$icon_dest" ]; then
    generate_bundled_app_icon "$app_id" "$src_dir" "$icon_dest" || return 1
  fi

  log_success "  $app_id v$version_before build completed: $app_path"
  return 0
)

# ============================================================================
# build_vitul_bundled_app: build one Vitul app and copy it to <output-dir>/<app-id>/darwin-arm64/<app_name>
# ============================================================================
build_vitul_bundled_app() {
  local app_id="$1"
  local src_dir="$2"
  local app_name="$3"
  local bundled_dir="$OUTPUT_DIR/$app_id"
  local target_dir="$bundled_dir/$PLATFORM"

  if [ ! -d "$src_dir" ]; then
    log_error "bundled_app source directory does not exist: $src_dir ($app_id)"
    return 1
  fi

  log_info "Building Vitul bundled_app: ${BOLD}$app_id${NC}"

  init_app_output_dir "$app_id" "${app_name%.app}"

  # tauri-cli 2.x only accepts true/false when reading CI environment variables; normalize non-standard values
  if [ -n "$CI" ] && [ "$CI" != "true" ] && [ "$CI" != "false" ]; then
    export CI=true
  fi

  # The Vitul bundle is named after productName in vitul.conf.json (e.g. "Cory Text.app"), which differs from the output name $app_name.
  # The pre-checks, pinned-version pnpm, pnpm vitul build and artifact verification are all encapsulated in build_vitul_macos_app
  # (a subshell, so pnpm's PATH changes do not leak into other apps).
  local built_app_name
  built_app_name="$(vitul_bundle_name "$src_dir")"
  if [ -z "$built_app_name" ]; then
    log_error "  $app_id is not a Vitul project (missing $src_dir/vitul.conf.json or it has no productName), make sure you have pulled the latest code that includes the Vitul migration"
    return 1
  fi
  # Apps with a source icon also get their launcher icon (<output-dir>/<app-id>/icon.png) regenerated by this build
  local icon_dest=""
  if [ -n "$(get_app_icon_source "$app_id")" ]; then
    icon_dest="$bundled_dir/icon.png"
  fi
  build_vitul_macos_app "$app_id" "$src_dir" "$built_app_name" "$icon_dest" || return 1

  local version=""
  version="$(json_field "$src_dir/package.json" version)"

  local build_app=""
  if [ -d "$src_dir/src-vitul/target/aarch64-apple-darwin/release/bundle/macos/$built_app_name" ]; then
    build_app="$src_dir/src-vitul/target/aarch64-apple-darwin/release/bundle/macos/$built_app_name"
  elif [ -d "$src_dir/target/release/bundle/macos/$built_app_name" ]; then
    build_app="$src_dir/target/release/bundle/macos/$built_app_name"
  elif [ -d "$src_dir/src-vitul/target/release/bundle/macos/$built_app_name" ]; then
    build_app="$src_dir/src-vitul/target/release/bundle/macos/$built_app_name"
  fi

  if [ -z "$build_app" ] || [ ! -d "$build_app" ]; then
    log_error "  Build output does not exist: $built_app_name (searched: target, src-vitul/target)"
    return 1
  fi

  mkdir -p "$target_dir"
  rm -rf "${target_dir:?}/$app_name"
  cp -R "$build_app" "$target_dir/$app_name"
  log_success "  Copied to: $target_dir/$app_name"

  local copied_app="$target_dir/$app_name"
  local info_plist="$copied_app/Contents/Info.plist"
  if [ -f "$info_plist" ]; then
    local declared_exe=""
    declared_exe=$(/usr/libexec/PlistBuddy -c "Print CFBundleExecutable" "$info_plist" 2>/dev/null || true)
    if [ -n "$declared_exe" ] && [ ! -f "$copied_app/Contents/MacOS/$declared_exe" ]; then
      local actual_exe=""
      actual_exe=$(ls "$copied_app/Contents/MacOS/" 2>/dev/null | head -1)
      if [ -n "$actual_exe" ]; then
        log_warn "  CFBundleExecutable '$declared_exe' does not match the actual binary '$actual_exe', fixing Info.plist..."
        /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $actual_exe" "$info_plist"
        codesign --force --sign - "$copied_app" 2>/dev/null || true
        log_success "  Fixed CFBundleExecutable -> $actual_exe"
      fi
    fi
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
}

# ============================================================================
# Main flow
# ============================================================================
main() {
  # Revert files that the build tools rewrite inside the submodule checkouts (also when the build fails)
  trap restore_build_side_effects EXIT

  log_step "Build built-in Vitul apps (macOS)"
  echo "Project dir:  $PROJECT_DIR"
  echo "Parent dir:   $PARENT_DIR"
  echo "Platform:     $PLATFORM"
  echo "Output dir:   $OUTPUT_DIR"
  echo "Build list:   ${BUILD_APP_LIST:-(none)}"
  echo ""

  if [ -z "$BUILD_APP_LIST" ]; then
    log_warn "No app specified to build (use --apps, e.g. --apps cory-text,fenn-files)"
    return 0
  fi

  # Reject ids this script cannot build instead of silently skipping them
  local requested_id
  for requested_id in $(echo "$BUILD_APP_LIST" | tr '|' '\n' | sort -u); do
    [ -n "$requested_id" ] || continue
    if [ -z "$(get_app_mapping "$requested_id")" ]; then
      log_error "Unsupported app: $requested_id (available: $SUPPORTED_APPS)"
      exit 1
    fi
  done

  mkdir -p "$OUTPUT_DIR"

  local app_id
  for app_id in $SUPPORTED_APPS; do
    if ! is_app_selected "$app_id"; then
      continue
    fi

    local mapping
    mapping="$(get_app_mapping "$app_id")"
    local src_dir_name="${mapping%%|*}"
    local app_name="${mapping##*|}"
    local src_dir
    src_dir="$(resolve_src_dir "$src_dir_name")"
    track_build_side_effects "$src_dir"
    if [ ! -d "$src_dir" ]; then
      log_warn "Source directory not found for $app_id: $src_dir"
      log_warn "  $(src_dir_hint "$src_dir_name")"
    fi

    build_vitul_bundled_app "$app_id" "$src_dir" "$app_name" || exit 1
  done

  log_success "Build finished"
  log_step "Done"
  echo "Build output directory: $OUTPUT_DIR"
}

main "$@"
