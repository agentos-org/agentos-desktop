#!/bin/bash
# build_assets.sh
# Build the contents of assets/bin (binary services and bundled apps) from the pinned source submodules.
#
# This is what scripts/setup.sh runs. It contains only the asset-producing phases of the release build and none of the
# release steps (the optional git pull / submodule bump of the project, flutter release build, code signing, DMG, appcast, notarization), which stay in
# scripts/build_macos.sh. Both scripts share scripts/lib/assets_build.sh, so the produced assets are identical.
#
# Phases:
#   - Harness submodule init (only when harness_server / the harness app are built; honours GITHUB_PROXY_PREFIX)
#   - Dart SDK preflight (see scripts/build_preflight.sh)
#   - binaries: agent_server, opentool CLI / daemon, harness_server, OpenTool builtin manifest
#   - bundled apps: agentos-chat, harness, fenn-files, bret-browser, cory-text, agentos-pet
#   The OpenTool server .ots files are built by scripts/build_opentool_servers.sh (setup.sh runs it).
#
# Usage: ./scripts/build_assets.sh [--skip-binaries] [--skip-tools] [--skip-harness] [--skip-apps] [--skip-app id1,id2] [--pull]
#                                  [--no-fail-on-pull-error] [--no-pub] [--flutter-sdk <dir>]
#
# Compatible with the macOS default bash 3.2 (no associative arrays)

set -e
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# shellcheck source=lib/assets_build.sh
source "$SCRIPT_DIR/lib/assets_build.sh"

# The sources are pinned submodules: nothing is pulled unless --pull is given (it only affects sibling checkouts,
# submodules are never moved). The flutter release build is not part of this script.
SKIP_PULL=true
SKIP_BUILD=true

NEXT_IS_SKIP_APP=false
NEXT_IS_FLUTTER_SDK=false
for arg in "$@"; do
  if [ "$NEXT_IS_FLUTTER_SDK" = true ]; then
    FLUTTER_SDK_OVERRIDE="$arg"
    NEXT_IS_FLUTTER_SDK=false
    continue
  fi
  if [ "$NEXT_IS_SKIP_APP" = true ]; then
    for id in $(echo "$arg" | tr ',' ' '); do
      SKIP_APP_LIST="${SKIP_APP_LIST}|${id}|"
    done
    NEXT_IS_SKIP_APP=false
    continue
  fi
  case $arg in
    --skip-binaries) SKIP_BINARIES=true ;;
    --skip-tools)    SKIP_TOOLS=true ;;
    --skip-harness)  SKIP_HARNESS_SERVER=true ;;
    --skip-apps)     SKIP_APPS=true ;;
    --skip-app)      NEXT_IS_SKIP_APP=true ;;
    --skip-app=*)
      for id in $(echo "${arg#--skip-app=}" | tr ',' ' '); do
        SKIP_APP_LIST="${SKIP_APP_LIST}|${id}|"
      done
      ;;
    --skip-pull)     SKIP_PULL=true ;;
    --pull)          SKIP_PULL=false ;;
    --no-fail-on-pull-error) FAIL_ON_PULL_ERROR=false ;;
    --no-pub)        NO_PUB=true ;;
    --flutter-sdk)   NEXT_IS_FLUTTER_SDK=true ;;
    --flutter-sdk=*) FLUTTER_SDK_OVERRIDE="${arg#--flutter-sdk=}" ;;
    --help|-h)
      echo "Usage: $0 [options]"
      echo "  --skip-binaries          Skip the binary build (agent_server / opentool CLI / daemon / harness_server)"
      echo "  --skip-tools             Skip building agent_server / opentool CLI / daemon during the binary build"
      echo "  --skip-harness           Skip building the HarnessKit sidecar (harness_server) during the binary build"
      echo "  --skip-apps              Skip building all bundled_apps"
      echo "  --skip-app <id1,id2,...>  Skip the specified bundled_apps (comma-separated)"
      echo "                           Available ids: agentos-chat, harness, fenn-files, bret-browser, cory-text, agentos-pet"
      echo "  --pull                   git pull the sibling source directories before building; not pulled by default, submodules always stay pinned to the commits recorded by the parent repository"
      echo "  --no-fail-on-pull-error  Do not abort when git pull fails (only together with --pull)"
      echo "  --no-pub                 Add --no-pub to all flutter/dart commands (offline build)"
      echo "  --flutter-sdk <dir>      Specify the Flutter SDK root directory (the environment variable FLUTTER_SDK also works)"
      echo "Environment variables:"
      echo "  GITHUB_PROXY_PREFIX                GitHub proxy prefix (e.g. https://gh-proxy.com/), used to clone the codex / codex-relay / deepseek-harness engine submodules of Harness"
      echo "  AGENTOS_SUBMODULE_MAX_ATTEMPTS     Maximum attempts to initialize the Harness submodule (default 2, interval AGENTOS_SUBMODULE_RETRY_DELAY seconds, default 5)"
      echo "  HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1  Allow a dirty packages/agentos-harness worktree (local debugging only, the artifact carries -dirty-local)"
      echo "  OPENTOOL_BUNDLE_VERSION            Version written to the OpenTool builtin manifest (default 0.5.3)"
      echo "  FLUTTER_SDK_SEARCH_DIRS            Additional Flutter SDK search directories (colon-separated, subdirectories are SDKs of each version)"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg (use --help for usage)" >&2
      exit 2
      ;;
  esac
done

main() {
  # Revert files that the build tools rewrite inside the submodule checkouts (also when the build fails)
  trap restore_build_side_effects EXIT

  log_step "AgentOS assets/bin build (binaries + bundled_apps)"
  echo "Project dir:  $PROJECT_DIR"
  echo "Platform:     $PLATFORM"
  echo "Options: skip-binaries=$SKIP_BINARIES skip-tools=$SKIP_TOOLS skip-harness=$SKIP_HARNESS_SERVER skip-apps=$SKIP_APPS skip-app='$SKIP_APP_LIST' pull=$([ "$SKIP_PULL" = true ] && echo false || echo true) no-pub=$NO_PUB"
  echo ""

  # Harness submodule (+ nested engines when harness_server is built): only when this run needs it
  assets_init_harness || exit 1

  # Pre-build checks: Dart SDK version / Harness worktree
  preflight_toolchain

  log_step "Building binary services"
  assets_build_binaries

  log_step "Building bundled_apps"
  assets_build_apps

  log_success "assets/bin build completed"
}

main
