#!/bin/bash
# build_macos.sh
# AgentOS Desktop macOS one-click build script
# Features:
#   1. check out the pinned commits of the submodules this build uses, initialising the ones that are not checked out yet. A release
#      is built from exactly what is committed: nothing is pulled and no pin is moved unless you ask for it
#        --pull  git pull of this repository and of the local path dependencies
#        --bump  move the submodules to the tip of the branch they track (scripts/bump_submodule.sh --all, without
#                packages/opentool-server-*, which a release build never uses: the new pins are staged,
#                never committed)
#      (the whole phase is skipped with --skip-pull)
#   2. build all binary services (liteagent_server, opentool-cli, opentool-daemon)
#   3. build all bundled_apps (Flutter and Vitul macOS apps); like Harness, Fenn and Cory regenerate their launcher icon
#      (assets/bin/bundled_apps/<id>/icon.png) from their app-icon.png on every build (scripts/build_vitul_bundled_apps.sh)
#   4. build the agentos_desktop macOS Release package (AGENTOS_OFFICIAL_BUILD=true in the environment or in scripts/.env marks
#      an official release: only then is the built-in update feed enabled, see lib/services/update/update_config.dart)
#   5. code sign the .app
#   6. generate the Appcast (zip + EdDSA signature + appcast.xml) & notarize
#   Produces a DMG installer by default (can be skipped with --no-dmg)
#
# Usage: ./scripts/build_macos.sh [--pull] [--bump] [--skip-pull] [--skip-binaries] [--skip-harness] [--skip-apps] [--skip-app id1,id2] [--skip-build] [--skip-codesign] [--notarize-only] [--no-dmg] [--appcast-base-url <url>] [--appcast-notes <url>] [--no-fail-on-pull-error] [--no-pub] [--flutter-sdk <dir>]
#
# Build preflight checks (after phase 1 and before the time-consuming builds):
#   - the Dart/Flutter SDK must meet the environment.sdk lower bound of each pubspec.yaml; when it does not, the
#     SDK specified by --flutter-sdk / FLUTTER_SDK is used, or a version that meets the requirement is picked automatically from the sibling directories of the current Flutter SDK
#   - the packages/agentos-harness workspace must be clean (for local debugging set HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1)
#   See scripts/build_preflight.sh for details
#
# Phases 2 and 3 (binaries, bundled apps) live in scripts/lib/assets_build.sh and are also what scripts/build_assets.sh
# (used by scripts/setup.sh) runs on its own, without any of the release steps of this script.
#
# Compatible with the macOS default bash 3.2 (no associative arrays)

set -e
set -o pipefail

# ============================================================================
# Global variables
# ============================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# Shared asset-building library (also used by scripts/build_assets.sh / setup.sh): logging, git pull helpers, the Dart
# SDK preflight, Harness submodule init and the phase 2 (binaries) / phase 3 (bundled apps) functions. It defines
# PARENT_DIR, ASSETS_BIN, PLATFORM, HARNESS_ROOT and the option defaults (SKIP_PULL, SKIP_BINARIES, SKIP_APPS, ...).
# (SKIP_PULL is derived from --pull below; --skip-pull is SKIP_PHASE1.)
# shellcheck source=lib/assets_build.sh
source "$SCRIPT_DIR/lib/assets_build.sh"

# Release-only options
RELEASE_PULL=false          # --pull: git pull this repository and the local path dependencies (default: build what is committed)
RELEASE_BUMP=false          # --bump: move the submodule pins to the tip of their tracked branches (default: keep the pins)
SKIP_PHASE1=false           # --skip-pull: skip the whole phase 1 (submodule checkout / sync included) and every pull / bump
SKIP_CODESIGN=false
NOTARIZE_ONLY=false
BUILD_DMG=true
APPCAST_BASE_URL=""
APPCAST_NOTES=""
APPCAST_DESCRIPTION=""

# ============================================================================
# Argument parsing
# ============================================================================
NEXT_IS_SKIP_APP=false
NEXT_IS_APPCAST_BASE_URL=false
NEXT_IS_APPCAST_NOTES=false
NEXT_IS_APPCAST_DESCRIPTION=false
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
  if [ "$NEXT_IS_APPCAST_BASE_URL" = true ]; then
    APPCAST_BASE_URL="$arg"
    NEXT_IS_APPCAST_BASE_URL=false
    continue
  fi
  if [ "$NEXT_IS_APPCAST_NOTES" = true ]; then
    APPCAST_NOTES="$arg"
    NEXT_IS_APPCAST_NOTES=false
    continue
  fi
  if [ "$NEXT_IS_APPCAST_DESCRIPTION" = true ]; then
    APPCAST_DESCRIPTION="$arg"
    NEXT_IS_APPCAST_DESCRIPTION=false
    continue
  fi
  case $arg in
    --pull)          RELEASE_PULL=true ;;
    --bump)          RELEASE_BUMP=true ;;
    --skip-pull)     SKIP_PHASE1=true ;;
    --skip-binaries) SKIP_BINARIES=true ;;
    --skip-harness)  SKIP_HARNESS_SERVER=true ;;
    --skip-apps)     SKIP_APPS=true ;;
    --skip-app)      NEXT_IS_SKIP_APP=true ;;
    --skip-app=*)
      for id in $(echo "${arg#--skip-app=}" | tr ',' ' '); do
        SKIP_APP_LIST="${SKIP_APP_LIST}|${id}|"
      done
      ;;
    --skip-build)    SKIP_BUILD=true ;;
    --skip-codesign) SKIP_CODESIGN=true ;;
    --notarize-only) NOTARIZE_ONLY=true ;;
    --no-dmg)        BUILD_DMG=false ;;
    --appcast-base-url) NEXT_IS_APPCAST_BASE_URL=true ;;
    --appcast-base-url=*) APPCAST_BASE_URL="${arg#--appcast-base-url=}" ;;
    --appcast-notes) NEXT_IS_APPCAST_NOTES=true ;;
    --appcast-notes=*) APPCAST_NOTES="${arg#--appcast-notes=}" ;;
    --appcast-description) NEXT_IS_APPCAST_DESCRIPTION=true ;;
    --appcast-description=*) APPCAST_DESCRIPTION="${arg#--appcast-description=}" ;;
    --no-fail-on-pull-error) FAIL_ON_PULL_ERROR=false ;;
    --no-pub)              NO_PUB=true ;;
    --flutter-sdk)         NEXT_IS_FLUTTER_SDK=true ;;
    --flutter-sdk=*)       FLUTTER_SDK_OVERRIDE="${arg#--flutter-sdk=}" ;;
    --help|-h)
      echo "Usage: $0 [options]"
      echo "  (default)                   Build from the committed content: only check out the submodules used by this build at their pinned commits (initializing them first if needed),"
      echo "                           no git pull, and the submodule pins are not moved"
      echo "  --pull                   Phase 1: git pull this repository and the recursive local dependencies first (does not move submodules)"
      echo "  --bump                   Phase 1: upgrade the submodules to the latest commit of their tracked branches and stage them (no commit),"
      echo "                           i.e. runs scripts/bump_submodule.sh --all, excluding the ones release builds do not need:"
      echo "                           packages/opentool-server-*; the upgraded pins must be reviewed and committed manually"
      echo "  --skip-pull              Skip the whole phase 1 (including submodule checkout/sync)"
      echo "  --skip-binaries          Skip the binary build"
      echo "  --skip-harness           Skip building the HarnessKit sidecar (harness_server) during the binary build"
      echo "  --skip-apps              Skip building all bundled_apps"
      echo "  --skip-app <id1,id2,...>  Skip the specified bundled_apps (comma-separated)"
      echo "                           Available ids: agentos-chat, harness, fenn-files, bret-browser, cory-text, agentos-pet"
      echo "  --skip-build             Skip the final flutter build"
      echo "  --skip-codesign          Skip code signing and notarization"
      echo "  --notarize-only          Skip build and signing, only run the notarization and DMG steps"
      echo "                           (for retrying after signing succeeded but notarization failed / timed out)"
      echo "  --no-dmg                 Skip creating the DMG installer (created by default)"
      echo "  --appcast-base-url <url> Base URL of the appcast file service"
      echo "  --appcast-notes <url>    appcast Release notes URL"
      echo "  --appcast-description <text>  Update description (extracted from CHANGELOG.md automatically if not specified)"
      echo "  --no-fail-on-pull-error  Do not abort when git pull / submodule upgrade and sync fails (aborts by default)"
      echo "  --no-pub                 Add --no-pub to all flutter/dart commands (offline build)"
      echo "  --flutter-sdk <dir>      Specify the Flutter SDK root directory (the environment variable FLUTTER_SDK also works)"
      echo "                           When not specified and the current Dart is below the pubspec requirement, a version that satisfies it is picked automatically from the directory next to the current Flutter SDK"
      echo "Environment variables:"
      echo "  AGENTOS_OFFICIAL_BUILD=true        Official release build (can also be set in scripts/.env): adds --dart-define=AGENTOS_OFFICIAL_BUILD=true to flutter build,"
      echo "                                     enables the built-in official update feed; when unset, the built App does not check for updates automatically (default for forks / self-built packages)"
      echo "  HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1  Allow a dirty packages/agentos-harness worktree (local debugging only, the artifact carries -dirty-local)"
      echo "  FLUTTER_SDK_SEARCH_DIRS            Additional Flutter SDK search directories (colon-separated, subdirectories are SDKs of each version)"
      echo "  GITHUB_PROXY_PREFIX                GitHub proxy prefix (e.g. https://gh-proxy.com/), used to clone the codex / codex-relay / deepseek-harness engine submodules of Harness"
      echo "  AGENTOS_SUBMODULE_MAX_ATTEMPTS     Maximum attempts to initialize the Harness submodule (default 2, interval AGENTOS_SUBMODULE_RETRY_DELAY seconds, default 5)"
      exit 0
      ;;
  esac
done

# --notarize-only implicitly skips the build and signing phases
if [ "$NOTARIZE_ONLY" = true ]; then
  SKIP_PHASE1=true
  SKIP_BINARIES=true
  SKIP_APPS=true
  SKIP_BUILD=true
fi

# --skip-pull is the "touch nothing" switch: it wins over --pull / --bump
if [ "$SKIP_PHASE1" = true ]; then
  RELEASE_PULL=false
  RELEASE_BUMP=false
fi

# SKIP_PULL is what the shared library reads: phases 2 and 3 `git pull` the source directory of every binary / app they build
# unless it is true. A release is built from what is committed, so that happens only with --pull.
if [ "$RELEASE_PULL" = true ]; then
  SKIP_PULL=false
else
  SKIP_PULL=true
fi


# ============================================================================
# dmg_is_fresh: determine whether an existing DMG is newer than the currently signed .app
#   --notarize-only reuses an existing DMG; a DMG left over from an older build must not be notarized and copied to dist as this build's artifact.
#   Args: $1 = DMG path; returns 0 if usable, 1 if it does not exist or is stale
# ============================================================================
dmg_is_fresh() {
  local dmg="$1"
  local marker="$PROJECT_DIR/build/macos/Build/Products/Release/AgentOS Desktop.app/Contents/_CodeSignature/CodeResources"
  [ -f "$dmg" ] || return 1
  # Without a signing marker file the age cannot be determined; keep the original behavior (treat as usable)
  [ -f "$marker" ] || return 0
  [ "$dmg" -nt "$marker" ]
}

# ============================================================================
# Main flow
# ============================================================================
main() {
  # Revert files that the build tools rewrite inside the submodule checkouts (also when the build fails)
  trap restore_build_side_effects EXIT

  log_step "AgentOS Desktop macOS build script"
  echo "Project dir:  $PROJECT_DIR"
  echo "Parent dir:   $PARENT_DIR"
  echo "Platform:     $PLATFORM"
  echo "Options: pull=$RELEASE_PULL bump=$RELEASE_BUMP skip-pull=$SKIP_PHASE1 skip-binaries=$SKIP_BINARIES skip-apps=$SKIP_APPS skip-app='$SKIP_APP_LIST' skip-build=$SKIP_BUILD skip-codesign=$SKIP_CODESIGN notarize-only=$NOTARIZE_ONLY no-dmg=$([ "$BUILD_DMG" = true ] && echo false || echo true) fail-on-pull-error=$FAIL_ON_PULL_ERROR no-pub=$NO_PUB"
  echo ""

  # ===========================================================================
  # Phase 1: submodule checkout (and, only when asked for, pull / bump)
  # ===========================================================================
  log_step "Phase 1/6: Check out submodules (optional: pull the latest code with --pull, upgrade submodules with --bump)"

  if [ "$SKIP_PHASE1" = false ]; then
    # A release is built from what is committed. Pulling and bumping are deliberate, opt-in maintainer actions.
    if [ "$RELEASE_PULL" = true ]; then
      git_pull_repo "$PROJECT_DIR"
    fi
    if [ "$RELEASE_BUMP" = true ]; then
      # Move the submodule pins to the tip of their tracked branches (scripts/bump_submodule.sh --all; staged, not committed).
      # The submodules a release build never uses (packages/opentool-server-*) are left alone.
      # Skipped for a detached HEAD (fixed-version checkout), like the pull itself.
      assets_bump_submodules
    fi
    # The pull and the bump may have moved the submodule pins: check out the pinned commits of the submodules this run builds from
    # (initialising the ones that are not checked out yet) before anything is built from them.
    assets_sync_submodules
    if [ "$RELEASE_PULL" = true ]; then
      pull_local_deps "$PROJECT_DIR"
      log_success "Phase 1 completed: pulled $PULLED_COUNT repo(s)"
    else
      log_success "Phase 1 completed: submodules checked out at the committed pins (no git pull, use --pull)"
    fi
    if [ "$RELEASE_BUMP" = false ]; then
      log_info "The submodule pins are unchanged (add --bump to upgrade them to the latest commit of their branches)"
    fi
  else
    log_warn "Skipping phase 1: git pull / submodule upgrade / submodule sync (--skip-pull)"
  fi

  # Initialise the pinned Harness submodule (and its nested engines) when harness_server / the harness app are built.
  # Honours GITHUB_PROXY_PREFIX and prints an actionable hint when github.com is unreachable.
  assets_init_harness || exit 1

  # Pre-build checks: Dart SDK version / Harness worktree (--notarize-only does not build, so no check is needed)
  if [ "$NOTARIZE_ONLY" = false ]; then
    preflight_toolchain
  fi

  # ===========================================================================
  # Phase 2: build binary services
  # ===========================================================================
  log_step "Phase 2/6: Build binary services"

  assets_build_binaries

  # ===========================================================================
  # Phase 3: build bundled_apps
  # ===========================================================================
  log_step "Phase 3/6: Build bundled_apps"

  assets_build_apps

  # ===========================================================================
  # Phase 4: build AgentOS Desktop macOS Release
  # ===========================================================================
  log_step "Phase 4/6: Build AgentOS Desktop macOS Release"

  if [ "$SKIP_BUILD" = false ]; then
    pushd "$PROJECT_DIR" > /dev/null

    if [ "$NO_PUB" = true ]; then
      log_info "Skipping flutter pub get (--no-pub)"
    else
      log_info "flutter pub get..."
      flutter pub get 2>&1 | while IFS= read -r line; do echo "  $line"; done
    fi

    # Only an official release enables the built-in update feed (see assets_official_build_enabled)
    local build_args=(--release)
    if assets_official_build_enabled; then
      build_args+=(--dart-define=AGENTOS_OFFICIAL_BUILD=true)
      log_info "Official release build (AGENTOS_OFFICIAL_BUILD=true): built-in official update feed enabled"
    else
      log_warn "Unofficial build: the built App will not check for updates automatically. For official releases set AGENTOS_OFFICIAL_BUILD=true in the environment or scripts/.env"
    fi
    if [ "$NO_PUB" = true ]; then
      build_args+=(--no-pub)
    fi
    log_info "flutter build macos ${build_args[*]}..."
    flutter build macos "${build_args[@]}" 2>&1 | while IFS= read -r line; do echo "  $line"; done

    local app_bundle="$PROJECT_DIR/build/macos/Build/Products/Release/AgentOS Desktop.app"
    if [ -d "$app_bundle" ]; then
      log_success "macOS App built successfully: $app_bundle"

      log_info "Running bundle_native_binaries.sh to bundle native binaries..."
      if [ -f "$SCRIPT_DIR/bundle_native_binaries.sh" ]; then
        bash "$SCRIPT_DIR/bundle_native_binaries.sh" "$app_bundle" 2>&1 | while IFS= read -r line; do echo "  $line"; done
        log_success "Native binaries bundled into the .app bundle"
      else
        log_warn "bundle_native_binaries.sh does not exist, skipping native binary bundling"
      fi
    else
      log_error "Build failed: $app_bundle does not exist"
      popd > /dev/null
      exit 1
    fi

    # Generate the machine-readable component snapshot (non-fatal)
    bash "$SCRIPT_DIR/generate_components_json.sh" 2>/dev/null || true

    popd > /dev/null

    log_success "Phase 4 completed: AgentOS Desktop macOS build succeeded"
  else
    log_warn "Skipping flutter build (--skip-build)"
  fi

  # ===========================================================================
  # Phase 5: code signing & Appcast
  # ===========================================================================
  log_step "Phase 5/6: Code signing"

  local codesign_script="$SCRIPT_DIR/codesign_notarize.sh"

  if [ "$SKIP_CODESIGN" = false ] && [ "$SKIP_BUILD" = false ] && [ "$NOTARIZE_ONLY" = false ]; then
    if [ -f "$codesign_script" ]; then
      log_info "Running code signing: $codesign_script sign"
      bash "$codesign_script" sign
      log_success "Phase 5 completed: code signing done"
    else
      log_error "codesign_notarize.sh does not exist: $codesign_script"
      exit 1
    fi
  else
    if [ "$NOTARIZE_ONLY" = true ]; then
      log_warn "Skipping code signing (--notarize-only)"
    elif [ "$SKIP_BUILD" = true ]; then
      log_warn "Skipping code signing (no build output with --skip-build)"
    else
      log_warn "Skipping code signing (--skip-codesign)"
    fi
  fi

  # ===========================================================================
  # Phase 6: Appcast generation & notarization & (optional) DMG
  # ===========================================================================
  log_step "Phase 6/6: Appcast & notarization"

  # Read the version (needed by both notarization and DMG)
  local version
  version=$(grep -E '^version:' "$PROJECT_DIR/pubspec.yaml" | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"')
  local short_version="${version%%+*}"
  local dist_dir="$PROJECT_DIR/dist/${short_version}"
  local update_zip="$dist_dir/update/appcast/macos/AgentOS-Desktop-${short_version}-macos.zip"

  if [ "$NOTARIZE_ONLY" = true ]; then
    # --notarize-only mode: skip appcast generation and notarize the existing artifacts directly
    log_info "Notarize-only mode (--notarize-only)"

    # Notarize the update zip
    if [ -f "$update_zip" ]; then
      log_info "Found an existing update zip: $update_zip"

      local env_file="$SCRIPT_DIR/.env"
      if [ -f "$env_file" ]; then
        source "$env_file"

        # Check whether the zip is signed; re-sign it if not
        if codesign --verify "$update_zip" 2>/dev/null; then
          log_success "The update zip is already signed, skipping re-signing"
        else
          log_info "The update zip is unsigned or its signature is invalid, re-signing..."
          bash "$codesign_script" sign-file "$update_zip"
          log_success "Update zip code signing completed: $update_zip"
        fi

        log_info "Submitting the update zip for notarization..."
        bash "$codesign_script" notarize-zip "$update_zip"
        log_success "Update zip notarization completed"
      else
        log_warn ".env file not found, skipping update zip signing and notarization"
      fi
    else
      log_error "The update zip does not exist: $update_zip"
      log_error "Run the full build flow first to generate the update zip"
      exit 1
    fi

    # DMG notarization
    if [ "$BUILD_DMG" = true ]; then
      local dmg_name="AgentOSDesktop_macOS_arm64_v${short_version}.dmg"
      local build_dmg="$PROJECT_DIR/build/macos/Build/Products/Release/$dmg_name"
      local dist_dmg="$dist_dir/$dmg_name"

      # A DMG left over from an older build (older than the signed .app) must not be notarized and copied to dist as this build's artifact; it needs to be rebuilt
      if [ -f "$build_dmg" ] && ! dmg_is_fresh "$build_dmg"; then
        log_warn "The existing DMG is older than the currently signed .app (left over from an older build), it will be recreated: $build_dmg"
        rm -f "$build_dmg"
      fi
      if [ -f "$dist_dmg" ] && ! dmg_is_fresh "$dist_dmg"; then
        log_warn "The DMG in dist is older than the currently signed .app, it will be recreated: $dist_dmg"
        rm -f "$dist_dmg"
      fi

      if [ -f "$build_dmg" ]; then
        log_info "Found an existing DMG: $build_dmg"
        log_info "Submitting DMG for notarization..."
        bash "$codesign_script" notarize-dmg "$build_dmg"

        mkdir -p "$dist_dir"
        cp -f "$build_dmg" "$dist_dmg"
        log_success "DMG copied to: $dist_dmg"
        log_success "DMG notarization completed"
      elif [ -f "$dist_dmg" ]; then
        log_info "Found an existing DMG (dist): $dist_dmg"
        log_info "Submitting DMG for notarization..."
        bash "$codesign_script" notarize-dmg "$dist_dmg"
        log_success "DMG notarization completed"
      else
        log_warn "DMG file does not exist, recreating..."
        bash "$codesign_script" dmg

        if [ -f "$build_dmg" ]; then
          mkdir -p "$dist_dir"
          cp -f "$build_dmg" "$dist_dmg"
          log_success "DMG copied to: $dist_dmg"
        fi
        log_success "DMG created"
      fi
    else
      log_warn "Skipping DMG (--no-dmg)"
    fi

    log_success "Phase 6 completed"
  elif [ "$SKIP_CODESIGN" = false ]; then
    # Normal full flow
    local appcast_script="$SCRIPT_DIR/generate_appcast.sh"
    if [ -f "$appcast_script" ]; then
      local appcast_args=""
      if [ -n "$APPCAST_BASE_URL" ]; then
        appcast_args="$appcast_args --base-url $APPCAST_BASE_URL"
      fi
      if [ -n "$APPCAST_NOTES" ]; then
        appcast_args="$appcast_args --notes $APPCAST_NOTES"
      fi
      if [ -n "$APPCAST_DESCRIPTION" ]; then
        appcast_args="$appcast_args --description $APPCAST_DESCRIPTION"
      fi

      log_info "Running Appcast generation: $appcast_script $appcast_args"
      bash "$appcast_script" $appcast_args
      log_success "Appcast generation done"

      if [ -f "$update_zip" ]; then
        log_info "Applying Apple code signing to the update zip..."

        local env_file="$SCRIPT_DIR/.env"
        if [ -f "$env_file" ]; then
          source "$env_file"

          bash "$codesign_script" sign-file "$update_zip"
          log_success "Update zip code signing completed: $update_zip"

          log_info "Submitting the update zip for notarization..."
          bash "$codesign_script" notarize-zip "$update_zip"
          log_success "Update zip notarization completed"
        else
          log_warn ".env file not found, skipping update zip signing and notarization"
        fi
      else
        log_error "The update zip does not exist: $update_zip"
        exit 1
      fi
    else
      log_error "generate_appcast.sh does not exist: $appcast_script"
      exit 1
    fi

    if [ "$BUILD_DMG" = true ]; then
      log_info "Creating the DMG installer..."
      bash "$codesign_script" dmg

      local dmg_name="AgentOSDesktop_macOS_arm64_v${short_version}.dmg"
      local build_dmg="$PROJECT_DIR/build/macos/Build/Products/Release/$dmg_name"
      if [ -f "$build_dmg" ]; then
        mkdir -p "$dist_dir"
        cp -f "$build_dmg" "$dist_dir/$dmg_name"
        log_success "DMG copied to: $dist_dir/$dmg_name"
      else
        log_warn "DMG file does not exist: $build_dmg"
      fi

      log_success "DMG created"
    else
      log_warn "Skipping DMG creation (--no-dmg)"
    fi

    log_success "Phase 6 completed"
  else
    log_warn "Skipping Appcast & notarization (--skip-codesign)"
  fi

  # ===========================================================================
  # Done
  # ===========================================================================
  log_step "Build completed"
  echo "Repositories pulled: $PULLED_COUNT"
  echo ""
  if [ "$SKIP_BUILD" = false ]; then
    local output_dir="$PROJECT_DIR/build/macos/Build/Products/Release"
    local final_version
    final_version=$(grep -E '^version:' "$PROJECT_DIR/pubspec.yaml" | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"')
    final_version="${final_version%%+*}"
    local dist_output="$PROJECT_DIR/dist/${final_version}"
    echo "App output path: ${output_dir}/AgentOS Desktop.app"
    if [ -d "$dist_output" ]; then
      echo "Dist output path: ${dist_output}/"
    fi
    echo ""
    if [ -d "$dist_output" ]; then
      log_info "Opening the dist directory: $dist_output"
      open "$dist_output"
    fi
  fi
}

main "$@"
