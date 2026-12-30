#!/bin/bash
set -euo pipefail

#=============================================================================
# AgentOS Desktop - code signing & notarization & packaging script
# Usage: ./scripts/codesign_notarize.sh [sign|sign-file <path>|notarize|notarize-zip <path>|notarize-dmg <path>|package|dmg|all]
#   sign              - code signing only
#   sign-file <p>     - sign a single file (e.g. an update zip) (with timestamp service retries)
#   notarize          - notarize only (requires signing and packaging first)
#   notarize-zip <p>  - notarize the specified zip file + staple the .app
#   notarize-dmg <p>  - notarize + staple an existing DMG (without re-creating it)
#   package           - package the zip only
#   dmg               - create the dmg only
#   all               - run the whole flow: sign -> package -> notarize -> staple -> dmg
#=============================================================================

#=============================================================================
# >>> Configuration - load account information from the .env file <<<
#=============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"

if [ ! -f "$ENV_FILE" ]; then
    echo "Error: config file not found ${ENV_FILE}"
    echo "Copy .env.example to .env and fill in the real values: cp scripts/.env.example scripts/.env"
    exit 1
fi

# shellcheck source=/dev/null
source "$ENV_FILE"

# Validate required variables
for var in SIGN_IDENTITY TEAM_ID APPLE_ID APP_PASSWORD KEYCHAIN_PROFILE; do
    if [ -z "${!var:-}" ]; then
        echo "Error: required variable missing in .env ${var}"
        exit 1
    fi
done

#=============================================================================
# >>> Path configuration <<<
#=============================================================================

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${PROJECT_ROOT}/build/macos/Build/Products/Release"
APP_BUNDLE="${BUILD_DIR}/AgentOS Desktop.app"
ZIP_PATH="${BUILD_DIR}/AgentOS Desktop.zip"

# Read the version from pubspec.yaml for DMG naming
_VERSION=$(grep -E '^version:' "$PROJECT_ROOT/pubspec.yaml" | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"')
_SHORT_VERSION="${_VERSION%%+*}"
DMG_PATH="${BUILD_DIR}/AgentOSDesktop_macOS_arm64_v${_SHORT_VERSION}.dmg"

# Release entitlements for the main app (without get-task-allow)
ENTITLEMENTS="${PROJECT_ROOT}/macos/Runner/Release.entitlements"

# Entitlements for signing sub-apps (minimal permissions needed at runtime)
CHILD_APP_ENTITLEMENTS="${PROJECT_ROOT}/scripts/child_app.entitlements"

# Entitlements for signing Electron sub-apps (additionally needs allow-jit for V8 JIT)
ELECTRON_APP_ENTITLEMENTS="${PROJECT_ROOT}/scripts/electron_app.entitlements"

# Entitlements for signing the FinderSync Extension
FINDER_SYNC_ENTITLEMENTS="${PROJECT_ROOT}/macos/FinderSyncExtension/FinderSyncExtension.entitlements"

#=============================================================================
# >>> Common functions <<<
#=============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# codesign --timestamp depends on Apple's timestamp service (timestamp.apple.com);
# a full signing run makes hundreds of requests, and occasionally fails with "The timestamp service is not available."
# Notarization requires a secure timestamp and cannot fall back to --timestamp=none, so retry timestamp-related errors with exponential backoff.
CODESIGN_MAX_ATTEMPTS="${CODESIGN_MAX_ATTEMPTS:-6}"
CODESIGN_RETRY_DELAY="${CODESIGN_RETRY_DELAY:-5}"
CODESIGN_RETRY_MAX_DELAY="${CODESIGN_RETRY_MAX_DELAY:-60}"

# codesign_with_retry: equivalent to codesign "$@", retrying only on timestamp-service-related errors; other errors fail immediately
codesign_with_retry() {
    local attempt=1
    local delay="$CODESIGN_RETRY_DELAY"
    local output=""
    local status=0

    while true; do
        if output=$(codesign "$@" 2>&1); then
            if [ -n "$output" ]; then
                echo "$output" >&2
            fi
            return 0
        else
            status=$?
        fi

        if echo "$output" | grep -qi "timestamp" && [ "$attempt" -lt "$CODESIGN_MAX_ATTEMPTS" ]; then
            log_warn "codesign timestamp service error (attempt ${attempt}/${CODESIGN_MAX_ATTEMPTS}), retrying in ${delay}s: $(echo "$output" | tail -n 1)"
            sleep "$delay"
            attempt=$((attempt + 1))
            delay=$((delay * 2))
            if [ "$delay" -gt "$CODESIGN_RETRY_MAX_DELAY" ]; then
                delay="$CODESIGN_RETRY_MAX_DELAY"
            fi
            continue
        fi

        echo "$output" >&2
        log_error "codesign failed (exit=${status}, attempt ${attempt}/${CODESIGN_MAX_ATTEMPTS})"
        return "$status"
    done
}

sign_binary() {
    local binary="$1"
    local entitlements="${2:-}"

    if [ -n "$entitlements" ]; then
        codesign_with_retry --force --verify --verbose \
            --sign "$SIGN_IDENTITY" \
            --timestamp \
            --options runtime \
            --entitlements "$entitlements" \
            "$binary"
    else
        codesign_with_retry --force --verify --verbose \
            --sign "$SIGN_IDENTITY" \
            --timestamp \
            --options runtime \
            "$binary"
    fi
}

sign_framework() {
    local fw_path="$1"
    local fw_name
    fw_name=$(basename "$fw_path" .framework)

    # Signing order: inner components -> main binary (from the inside out)
    # Some frameworks (e.g. Sparkle.framework) contain nested .app, .xpc, and standalone executables

    if [ -d "${fw_path}/Versions" ]; then
        for ver_dir in "${fw_path}/Versions"/*/; do
            [ -d "$ver_dir" ] || continue
            [ -L "${ver_dir%/}" ] && continue

            # 1) Sign nested XPC services (.xpc bundles)
            while IFS= read -r -d '' xpc_bundle; do
                local xpc_name
                xpc_name=$(basename "$xpc_bundle" .xpc)
                local xpc_exe="${xpc_bundle}/Contents/MacOS/${xpc_name}"
                if [ -f "$xpc_exe" ]; then
                    sign_binary "$xpc_exe"
                    log_ok "  Framework XPC: ${fw_name}/$(basename "$ver_dir")/.../$(basename "$xpc_bundle")/${xpc_name}"
                fi
                sign_binary "$xpc_bundle"
                log_ok "  Framework XPC bundle: $(basename "$xpc_bundle")"
            done < <(find "$ver_dir" -name "*.xpc" -type d -print0 2>/dev/null)

            # 2) Sign nested .app
            while IFS= read -r -d '' nested_app; do
                local nested_app_name
                nested_app_name=$(basename "$nested_app" .app)
                local nested_exe="${nested_app}/Contents/MacOS/${nested_app_name}"
                if [ -f "$nested_exe" ]; then
                    sign_binary "$nested_exe"
                    log_ok "  Framework nested app exe: ${fw_name}/$(basename "$ver_dir")/.../$(basename "$nested_app")/${nested_app_name}"
                fi
                sign_binary "$nested_app"
                log_ok "  Framework nested app bundle: $(basename "$nested_app")"
            done < <(find "$ver_dir" -name "*.app" -type d -maxdepth 2 -print0 2>/dev/null)

            # 3) Sign standalone Mach-O executables (excluding the main binary)
            #    Search only direct child files of ver_dir (maxdepth 1); the insides of .app/.xpc were already signed above
            while IFS= read -r -d '' candidate; do
                [ -f "$candidate" ] || continue
                [ -L "$candidate" ] && continue
                local base_name
                base_name=$(basename "$candidate")
                [ "$base_name" = "$fw_name" ] && continue
                local filetype
                filetype=$(file -b "$candidate")
                if echo "$filetype" | grep -q "Mach-O"; then
                    sign_binary "$candidate"
                    log_ok "  Framework internal: ${fw_name}/$(basename "$ver_dir")/${base_name}"
                fi
            done < <(find "$ver_dir" -maxdepth 1 -type f -not -name "*.plist" -not -name "*.h" -print0 2>/dev/null)

            # 4) Sign the main binary
            local bin="${ver_dir}${fw_name}"
            if [ -f "$bin" ] && [ ! -L "$bin" ]; then
                sign_binary "$bin"
                local ver_name
                ver_name=$(basename "$ver_dir")
                log_ok "  Framework: ${fw_name} (Versions/${ver_name})"
            fi
        done
    fi

    # Fallback: binaries located directly at the framework root (no Versions structure)
    local root_bin="${fw_path}/${fw_name}"
    if [ -f "$root_bin" ] && [ ! -L "$root_bin" ] && [ ! -d "${fw_path}/Versions" ]; then
        sign_binary "$root_bin"
        log_ok "  Framework: ${fw_name} (root)"
    fi
}

sign_all_frameworks_in() {
    local frameworks_dir="$1"
    if [ ! -d "$frameworks_dir" ]; then
        return
    fi

    for fw in "$frameworks_dir"/*.framework; do
        [ -d "$fw" ] || continue
        sign_framework "$fw"
    done

    # Sign scattered dylibs
    for dylib in "$frameworks_dir"/*.dylib; do
        [ -f "$dylib" ] || continue
        # Skip symlinks; sign only real files
        [ -L "$dylib" ] && continue
        sign_binary "$dylib"
        log_ok "  dylib: $(basename "$dylib")"
    done
}

#=============================================================================
# >>> Layer 1: sign sub-apps embedded in bundled_apps <<<
#=============================================================================

fix_framework_structure() {
    local frameworks_dir="$1"
    [ -d "$frameworks_dir" ] || return

    for fw in "$frameworks_dir"/*.framework; do
        [ -d "$fw" ] || continue
        [ -d "${fw}/Versions" ] || continue

        # Find the actual version directory (A, 147.0.7727.15, etc.), excluding Current
        local ver_target=""
        for ver_candidate in "${fw}/Versions"/*/; do
            [ -d "$ver_candidate" ] || continue
            [ -L "${ver_candidate%/}" ] && continue
            local ver_base
            ver_base=$(basename "$ver_candidate")
            if [ "$ver_base" != "Current" ]; then
                ver_target="$ver_base"
                break
            fi
        done
        [ -z "$ver_target" ] && continue

        local fw_name
        fw_name=$(basename "$fw" .framework)

        # 1) Fix Versions/Current: standalone directory -> symlink to the actual version directory
        local current="${fw}/Versions/Current"
        if [ -d "$current" ] && [ ! -L "$current" ]; then
            rm -rf "$current"
            ln -s "$ver_target" "$current"
            log_ok "  Fixed: $(basename "$fw")/Versions/Current -> $ver_target"
        fi

        # 2) Fix Resources at the framework root: standalone directory -> symlink
        local root_res="${fw}/Resources"
        if [ -d "$root_res" ] && [ ! -L "$root_res" ]; then
            rm -rf "$root_res"
            ln -s Versions/Current/Resources "$root_res"
            log_ok "  Fixed: $(basename "$fw")/Resources -> Versions/Current/Resources"
        fi

        # 3) Fix the binary at the framework root: standalone file -> symlink
        local root_bin="${fw}/${fw_name}"
        if [ -f "$root_bin" ] && [ ! -L "$root_bin" ]; then
            rm -f "$root_bin"
            ln -s "Versions/Current/${fw_name}" "$root_bin"
            log_ok "  Fixed: $(basename "$fw")/${fw_name} -> Versions/Current/${fw_name}"
        fi

        # 4) Fix Headers at the framework root: standalone directory -> symlink (if present)
        local root_headers="${fw}/Headers"
        if [ -d "$root_headers" ] && [ ! -L "$root_headers" ]; then
            rm -rf "$root_headers"
            ln -s Versions/Current/Headers "$root_headers"
            log_ok "  Fixed: $(basename "$fw")/Headers -> Versions/Current/Headers"
        fi

        # 5) Fix Libraries at the framework root: standalone directory -> symlink (if present)
        local root_libs="${fw}/Libraries"
        if [ -d "$root_libs" ] && [ ! -L "$root_libs" ]; then
            rm -rf "$root_libs"
            ln -s Versions/Current/Libraries "$root_libs"
            log_ok "  Fixed: $(basename "$fw")/Libraries -> Versions/Current/Libraries"
        fi

        # 6) Fix Helpers at the framework root: standalone directory -> symlink (if present)
        local root_helpers="${fw}/Helpers"
        if [ -d "$root_helpers" ] && [ ! -L "$root_helpers" ]; then
            rm -rf "$root_helpers"
            ln -s Versions/Current/Helpers "$root_helpers"
            log_ok "  Fixed: $(basename "$fw")/Helpers -> Versions/Current/Helpers"
        fi
    done
}

sign_bundled_app() {
    local app_path="$1"
    local app_name
    app_name=$(basename "$app_path")

    log_info "--- Signing child app: ${app_name} ---"

    local frameworks_dir="${app_path}/Contents/Frameworks"

    # 0) Fix the framework directory structure (symlinks such as Current / Resources / binary)
    fix_framework_structure "$frameworks_dir"

    # 1) Sign all frameworks first
    sign_all_frameworks_in "$frameworks_dir"

    # 2) Sign the main executable (with entitlements, removing get-task-allow)
    local main_exe="${app_path}/Contents/MacOS/$(basename "$app_name" .app)"
    if [ -f "$main_exe" ]; then
        sign_binary "$main_exe" "$CHILD_APP_ENTITLEMENTS"
        log_ok "  Executable: $(basename "$main_exe")"
    fi

    # 2.5) Recursively scan all Mach-O binaries under Contents/Resources and sign them
    local resources_dir="${app_path}/Contents/Resources"
    if [ -d "$resources_dir" ]; then
        while IFS= read -r -d '' candidate; do
            [ -f "$candidate" ] || continue
            [ -L "$candidate" ] && continue
            local filetype
            filetype=$(file -b "$candidate")
            if echo "$filetype" | grep -q "Mach-O"; then
                sign_binary "$candidate" "$CHILD_APP_ENTITLEMENTS"
                local rel_path="${candidate#"$app_path"/}"
                log_ok "  Resource binary: ${rel_path}"
            fi
        done < <(find "$resources_dir" -type f -not -name "*.framework" -not -path "*/Frameworks/*" -print0)
    fi

    # 3) Sign the whole .app bundle
    sign_binary "$app_path" "$CHILD_APP_ENTITLEMENTS"
    log_ok "  Bundle: ${app_name}"
}

is_electron_bundled_app() {
    local app_path="$1"
    # Electron app signature: contains Electron Framework.framework
    [ -d "${app_path}/Contents/Frameworks/Electron Framework.framework" ]
}

is_tauri_bundled_app() {
    local app_path="$1"
    local executable
    executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "${app_path}/Contents/Info.plist" 2>/dev/null || true)
    # Tauri may name its Rust executable differently from the visible .app bundle.
    [ -n "$executable" ] && \
    [ -f "${app_path}/Contents/MacOS/${executable}" ] && \
    [ ! -d "${app_path}/Contents/Frameworks/Electron Framework.framework" ] && \
    [ ! -d "${app_path}/Contents/Frameworks/FlutterMacOS.framework" ] && \
    [ ! -d "${app_path}/Contents/Frameworks/App.framework" ]
}

sign_tauri_bundled_app() {
    local app_path="$1"
    local app_name
    app_name=$(basename "$app_path")

    log_info "--- Signing Tauri child app: ${app_name} ---"

    local frameworks_dir="${app_path}/Contents/Frameworks"

    if [ -d "$frameworks_dir" ]; then
        # 0) Fix the framework directory structure
        fix_framework_structure "$frameworks_dir"

        # 1) Sign all frameworks
        sign_all_frameworks_in "$frameworks_dir"
    fi

    # 2) Scan all Mach-O binaries under Contents/Resources and sign them
    local resources_dir="${app_path}/Contents/Resources"
    if [ -d "$resources_dir" ]; then
        while IFS= read -r -d '' candidate; do
            [ -f "$candidate" ] || continue
            [ -L "$candidate" ] && continue
            local filetype
            filetype=$(file -b "$candidate")
            if echo "$filetype" | grep -q "Mach-O"; then
                sign_binary "$candidate" "$CHILD_APP_ENTITLEMENTS"
                local rel_path="${candidate#"$app_path"/}"
                log_ok "  Resource binary: ${rel_path}"
            fi
        done < <(find "$resources_dir" -type f -not -name "*.framework" -not -path "*/Frameworks/*" -print0)
    fi

    # 3) Sign the main executable
    local executable
    executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "${app_path}/Contents/Info.plist" 2>/dev/null || basename "$app_name" .app)
    local main_exe="${app_path}/Contents/MacOS/${executable}"
    if [ -f "$main_exe" ]; then
        sign_binary "$main_exe" "$CHILD_APP_ENTITLEMENTS"
        log_ok "  Executable: $(basename "$main_exe")"
    fi

    # 4) Sign the whole .app bundle
    sign_binary "$app_path" "$CHILD_APP_ENTITLEMENTS"
    log_ok "  Bundle: ${app_name}"
}

sign_electron_bundled_app() {
    local app_path="$1"
    local app_name
    app_name=$(basename "$app_path")

    log_info "--- Signing Electron child app: ${app_name} ---"

    local frameworks_dir="${app_path}/Contents/Frameworks"

    # 0) Fix the framework directory structure
    fix_framework_structure "$frameworks_dir"

    # The signing order is crucial: it must start from the innermost layer and proceed outward
    # Signing a framework's main binary seals the hashes of all its internal resources,
    # so the internal files must be signed first, then the main binary

    if [ -d "$frameworks_dir" ]; then

        # 1) Sign each framework: internal files first, then the main binary
        for fw in "$frameworks_dir"/*.framework; do
            [ -d "$fw" ] || continue
            local fw_name
            fw_name=$(basename "$fw" .framework)

            # 1a) First deep-scan and sign all non-main Mach-O binaries inside the framework
            while IFS= read -r -d '' candidate; do
                [ -f "$candidate" ] || continue
                [ -L "$candidate" ] && continue
                local base_candidate
                base_candidate=$(basename "$candidate")
                if [ "$base_candidate" = "$fw_name" ]; then
                    continue
                fi
                local filetype
                filetype=$(file -b "$candidate")
                if echo "$filetype" | grep -q "Mach-O"; then
                    sign_binary "$candidate"
                    local rel_path="${candidate#"$app_path"/}"
                    log_ok "  Inside Framework: ${rel_path}"
                fi
            done < <(find "$fw" -type f -print0)

            # 1b) Finally sign the framework's main binary (seals the internal resource hashes)
            sign_framework "$fw"
        done

        # 2) Sign the Helper .app under Frameworks (Electron-specific)
        for helper_app in "$frameworks_dir"/*.app; do
            [ -d "$helper_app" ] || continue
            local helper_name
            helper_name=$(basename "$helper_app" .app)
            local helper_exe="${helper_app}/Contents/MacOS/${helper_name}"
            if [ -f "$helper_exe" ]; then
                sign_binary "$helper_exe" "$ELECTRON_APP_ENTITLEMENTS"
                log_ok "  Helper: ${helper_name}"
            fi
            sign_binary "$helper_app" "$ELECTRON_APP_ENTITLEMENTS"
            log_ok "  Helper Bundle: $(basename "$helper_app")"
        done
    fi

    # 3) Scan all Mach-O binaries under Contents/Resources (native addons, etc.)
    local resources_dir="${app_path}/Contents/Resources"
    if [ -d "$resources_dir" ]; then
        while IFS= read -r -d '' candidate; do
            [ -f "$candidate" ] || continue
            [ -L "$candidate" ] && continue
            local filetype
            filetype=$(file -b "$candidate")
            if echo "$filetype" | grep -q "Mach-O"; then
                sign_binary "$candidate" "$ELECTRON_APP_ENTITLEMENTS"
                local rel_path="${candidate#"$app_path"/}"
                log_ok "  Resource binary: ${rel_path}"
            fi
        done < <(find "$resources_dir" -type f -print0)
    fi

    # 4) Sign the main executable
    local main_exe="${app_path}/Contents/MacOS/$(basename "$app_name" .app)"
    if [ -f "$main_exe" ]; then
        sign_binary "$main_exe" "$ELECTRON_APP_ENTITLEMENTS"
        log_ok "  Executable: $(basename "$main_exe")"
    fi

    # 5) Sign the whole .app bundle
    sign_binary "$app_path" "$ELECTRON_APP_ENTITLEMENTS"
    log_ok "  Bundle: ${app_name}"
}

sign_all_bundled_apps() {
    local bundled_dir="${APP_BUNDLE}/Contents/Resources/bin/bundled_apps"
    if [ ! -d "$bundled_dir" ]; then
        log_warn "bundled_apps directory does not exist, skipping"
        return
    fi

    log_info "====== Signing bundled_apps ======"

    for app_dir in "$bundled_dir"/*/; do
        [ -d "$app_dir" ] || continue
        local app_name
        app_name=$(basename "$app_dir")

        # macOS may be Apple Silicon or Intel; sign the apps of every architecture present in the current directory.
        for platform_dir in "$app_dir"darwin-*/; do
            [ -d "$platform_dir" ] || continue
            for app in "$platform_dir"*.app; do
                [ -d "$app" ] || continue
                if is_electron_bundled_app "$app"; then
                    sign_electron_bundled_app "$app"
                elif is_tauri_bundled_app "$app"; then
                    sign_tauri_bundled_app "$app"
                else
                    sign_bundled_app "$app"
                fi
            done
        done
    done
}

#=============================================================================
# >>> Layer 2: sign standalone binaries (llama / whisper / dart) <<<
#=============================================================================

sign_llama_binaries() {
    local llama_dir="${APP_BUNDLE}/Contents/Resources/bin/llama/macos-arm64-metal"
    if [ ! -d "$llama_dir" ]; then
        log_warn "llama directory does not exist, skipping"
        return
    fi

    log_info "====== Signing llama binaries ======"

    # Sign dylibs first (only real files; skip symlinks)
    for dylib in "$llama_dir"/*.dylib; do
        [ -f "$dylib" ] || continue
        [ -L "$dylib" ] && continue
        sign_binary "$dylib"
        log_ok "  $(basename "$dylib")"
    done

    # Sign all Mach-O executables (auto-scan, excluding already signed dylibs)
    while IFS= read -r -d '' candidate; do
        [ -f "$candidate" ] || continue
        [ -L "$candidate" ] && continue
        case "$candidate" in *.dylib) continue ;; esac
        local filetype
        filetype=$(file -b "$candidate")
        if echo "$filetype" | grep -q "Mach-O"; then
            sign_binary "$candidate"
            log_ok "  $(basename "$candidate")"
        fi
    done < <(find "$llama_dir" -maxdepth 1 -type f -print0)
}

fix_whisper_rpaths() {
    local whisper_dir="$1"

    log_info "Fixing rpath of whisper dylibs..."

    for dylib in "$whisper_dir"/*.dylib; do
        [ -f "$dylib" ] || continue
        [ -L "$dylib" ] && continue

        local dylib_name
        dylib_name=$(basename "$dylib")
        local needs_fix=false

        while IFS= read -r old_rpath; do
            old_rpath=$(echo "$old_rpath" | xargs)
            [ -z "$old_rpath" ] && continue
            case "$old_rpath" in
                @loader_path*|@executable_path*|@rpath*)
                    ;;
                *)
                    install_name_tool -delete_rpath "$old_rpath" "$dylib" 2>/dev/null || true
                    log_ok "  ${dylib_name}: Removed absolute rpath: ${old_rpath}"
                    needs_fix=true
                    ;;
            esac
        done < <(otool -l "$dylib" | awk '/cmd LC_RPATH/{getline;getline;print $2}')

        if [ "$needs_fix" = true ]; then
            if ! otool -l "$dylib" | awk '/cmd LC_RPATH/{getline;getline;print $2}' | grep -q '@loader_path$'; then
                install_name_tool -add_rpath @loader_path "$dylib"
                log_ok "  ${dylib_name}: Added @loader_path rpath"
            fi
        fi
    done

    for bin in "$whisper_dir"/whisper-server; do
        [ -f "$bin" ] || continue
        local bin_name
        bin_name=$(basename "$bin")

        while IFS= read -r old_rpath; do
            old_rpath=$(echo "$old_rpath" | xargs)
            [ -z "$old_rpath" ] && continue
            case "$old_rpath" in
                @loader_path*|@executable_path*|@rpath*)
                    ;;
                *)
                    install_name_tool -delete_rpath "$old_rpath" "$bin" 2>/dev/null || true
                    log_ok "  ${bin_name}: Removed absolute rpath: ${old_rpath}"
                    ;;
            esac
        done < <(otool -l "$bin" | awk '/cmd LC_RPATH/{getline;getline;print $2}')
    done
}

sign_whisper_binaries() {
    local whisper_dir="${APP_BUNDLE}/Contents/Resources/bin/whisper/macos-arm64-metal"
    if [ ! -d "$whisper_dir" ]; then
        log_warn "whisper directory does not exist, skipping"
        return
    fi

    log_info "====== Signing whisper binaries ======"

    fix_whisper_rpaths "$whisper_dir"

    # Sign dylibs first (only real files; skip symlinks)
    for dylib in "$whisper_dir"/*.dylib; do
        [ -f "$dylib" ] || continue
        [ -L "$dylib" ] && continue
        sign_binary "$dylib"
        log_ok "  $(basename "$dylib")"
    done

    # Sign ffmpeg
    if [ -f "$whisper_dir/ffmpeg" ]; then
        sign_binary "$whisper_dir/ffmpeg"
        log_ok "  ffmpeg"
    fi

    # Sign whisper-server
    if [ -f "$whisper_dir/whisper-server" ]; then
        sign_binary "$whisper_dir/whisper-server"
        log_ok "  whisper-server"
    fi
}

sign_tts_binaries() {
    local tts_dir="${APP_BUNDLE}/Contents/Resources/bin/qwen3-tts/macos-arm64-metal"
    if [ ! -d "$tts_dir" ]; then
        log_warn "qwen3-tts directory does not exist, skipping"
        return
    fi

    log_info "====== Signing qwen3-tts binaries ======"

    for dylib in "$tts_dir"/*.dylib; do
        [ -f "$dylib" ] || continue
        [ -L "$dylib" ] && continue
        sign_binary "$dylib"
        log_ok "  $(basename "$dylib")"
    done

    if [ -f "$tts_dir/ggml-metal.metal" ]; then
        sign_binary "$tts_dir/ggml-metal.metal"
        log_ok "  ggml-metal.metal"
    fi

    if [ -f "$tts_dir/qwen3-tts-server" ]; then
        sign_binary "$tts_dir/qwen3-tts-server"
        log_ok "  qwen3-tts-server"
    fi

    if [ -f "$tts_dir/qwen3-tts-cli" ]; then
        sign_binary "$tts_dir/qwen3-tts-cli"
        log_ok "  qwen3-tts-cli"
    fi
}

sign_ots_app_bundle() {
    local app_path="$1"
    local ots_rel="$2"
    local app_name
    app_name=$(basename "$app_path")

    local frameworks_dir="${app_path}/Contents/Frameworks"

    if [ -d "$frameworks_dir" ]; then
        fix_framework_structure "$frameworks_dir"

        for fw in "$frameworks_dir"/*.framework; do
            [ -d "$fw" ] || continue
            local fw_name
            fw_name=$(basename "$fw" .framework)

            # Deep-scan and sign all Mach-O inside the framework (excluding the main binary and symlinks)
            while IFS= read -r -d '' candidate; do
                [ -f "$candidate" ] || continue
                [ -L "$candidate" ] && continue
                local base_candidate
                base_candidate=$(basename "$candidate")
                [ "$base_candidate" = "$fw_name" ] && continue
                local filetype
                filetype=$(file -b "$candidate")
                if echo "$filetype" | grep -q "Mach-O"; then
                    sign_binary "$candidate"
                    log_ok "  $(basename "$candidate") (in ${ots_rel})"
                fi
            done < <(find "$fw" -not -type l -type f -print0)

            sign_framework "$fw"
        done

        # Sign the Helper .app under Frameworks
        for helper_app in "$frameworks_dir"/*.app; do
            [ -d "$helper_app" ] || continue
            local helper_name
            helper_name=$(basename "$helper_app" .app)
            local helper_exe="${helper_app}/Contents/MacOS/${helper_name}"
            if [ -f "$helper_exe" ]; then
                sign_binary "$helper_exe"
                log_ok "  ${helper_name} (in ${ots_rel})"
            fi
            sign_binary "$helper_app"
            log_ok "  $(basename "$helper_app") (in ${ots_rel})"
        done
    fi

    # Sign Mach-O under Resources (native addons, etc.)
    local resources_dir="${app_path}/Contents/Resources"
    if [ -d "$resources_dir" ]; then
        while IFS= read -r -d '' candidate; do
            [ -f "$candidate" ] || continue
            [ -L "$candidate" ] && continue
            local filetype
            filetype=$(file -b "$candidate")
            if echo "$filetype" | grep -q "Mach-O"; then
                sign_binary "$candidate"
                log_ok "  $(basename "$candidate") (in ${ots_rel})"
            fi
        done < <(find "$resources_dir" -not -type l -type f -print0)
    fi

    # Sign the main executable
    local main_exe="${app_path}/Contents/MacOS/$(basename "$app_name" .app)"
    if [ -f "$main_exe" ]; then
        sign_binary "$main_exe"
        log_ok "  $(basename "$main_exe") (in ${ots_rel})"
    fi

    # Sign the whole .app bundle
    sign_binary "$app_path"
    log_ok "  ${app_name} (in ${ots_rel})"
}

sign_opentool_server_binaries() {
    local ots_root="${APP_BUNDLE}/Contents/Resources/bin/opentool-server"
    if [ ! -d "$ots_root" ]; then
        log_warn "opentool-server directory does not exist, skipping"
        return
    fi

    log_info "====== Signing binaries embedded in opentool-server .ots ======"

    while IFS= read -r -d '' ots_file; do
        local ots_rel="${ots_file#"$ots_root"/}"
        log_info "--- Processing: ${ots_rel} ---"

        local tmp_dir
        tmp_dir=$(mktemp -d)

        unzip -q "$ots_file" -d "$tmp_dir"

        local signed_count=0

        # 1) Sign the .app bundle (inside out: framework -> helper -> resource -> exe -> bundle)
        while IFS= read -r -d '' app_bundle; do
            # Skip .app nested inside other .app (they are handled recursively when the parent app is signed)
            local app_parent="${app_bundle%/*}"
            local is_nested=false
            while [ "$app_parent" != "$tmp_dir" ] && [ "$app_parent" != "/" ]; do
                case "$app_parent" in
                    *.app) is_nested=true; break ;;
                esac
                app_parent="${app_parent%/*}"
            done
            if [ "$is_nested" = true ]; then
                continue
            fi

            sign_ots_app_bundle "$app_bundle" "$ots_rel"
            signed_count=$((signed_count + 1))
        done < <(find "$tmp_dir" -name "*.app" -type d -print0 2>/dev/null)

        # 1.5a) Delete old SDK binaries known to fail Apple notarization
        while IFS= read -r -d '' old_bin; do
            rm -f "$old_bin"
            log_warn "  Removed old SDK binary: $(basename "$old_bin") (in ${ots_rel})"
        done < <(find "$tmp_dir" -name "flac-mac" -type f -print0 2>/dev/null)

        # 1.5b) Repair and sign standalone .framework not inside an .app (e.g. Python.framework)
        #       Unzipping breaks the framework's symlink structure; it must be repaired before signing
        local _fw_processed=""
        while IFS= read -r -d '' fw_dir; do
            case "$fw_dir" in
                *.app/*) continue ;;
                *.framework/*) continue ;;
            esac

            local fw_canon
            fw_canon=$(cd "$fw_dir" 2>/dev/null && pwd)
            case "$_fw_processed" in
                *"|${fw_canon}|"*) continue ;;
            esac
            _fw_processed="${_fw_processed}|${fw_canon}|"

            local fw_parent
            fw_parent=$(dirname "$fw_dir")
            fix_framework_structure "$fw_parent"

            local fw_name
            fw_name=$(basename "$fw_dir" .framework)

            while IFS= read -r -d '' candidate; do
                [ -f "$candidate" ] || continue
                [ -L "$candidate" ] && continue
                local base_candidate
                base_candidate=$(basename "$candidate")
                [ "$base_candidate" = "$fw_name" ] && continue
                local filetype
                filetype=$(file -b "$candidate")
                if echo "$filetype" | grep -q "Mach-O"; then
                    sign_binary "$candidate"
                    log_ok "  $(basename "$candidate") (in ${ots_rel})"
                    signed_count=$((signed_count + 1))
                fi
            done < <(find "$fw_dir" -not -type l -type f -print0)

            sign_framework "$fw_dir"
            signed_count=$((signed_count + 1))
        done < <(find "$tmp_dir" -name "*.framework" -type d -print0 2>/dev/null)

        # 2) Sign standalone Mach-O binaries not inside an .app
        while IFS= read -r -d '' bin_file; do
            [ -f "$bin_file" ] || continue
            [ -L "$bin_file" ] && continue

            # Skip files inside .app and .framework (already handled above)
            case "$bin_file" in
                *.app/*|*.framework/*) continue ;;
            esac

            local filetype
            filetype=$(file -b "$bin_file")
            if echo "$filetype" | grep -q "Mach-O"; then
                sign_binary "$bin_file" "$CHILD_APP_ENTITLEMENTS"
                log_ok "  $(basename "$bin_file") (in ${ots_rel})"
                signed_count=$((signed_count + 1))
            fi
        done < <(find "$tmp_dir" -type f -print0)

        if [ "$signed_count" -gt 0 ]; then
            local new_ots="${tmp_dir}.ots"
            (cd "$tmp_dir" && find . -mindepth 1 -print | LC_ALL=C sort | zip -q -X -y "$new_ots" -@)
            mv "$new_ots" "$ots_file"
            log_ok "  Repacked: ${ots_rel} (signed ${signed_count} component(s))"
        fi

        rm -rf "$tmp_dir"
    done < <(find "$ots_root" -name "*.ots" -type f -print0)
}

sign_dart_binaries() {
    log_info "====== Signing Dart-compiled binaries ======"

    local bins=(
        "agent_server/darwin-arm64/bundle/bin/server"
        "opentool-daemon/darwin-arm64/opentoold"
        "opentool-cli/darwin-arm64/opentool"
    )

    local bin_base="${APP_BUNDLE}/Contents/Resources/bin"

    # The native assets of dart build cli are signed before the AOT executable.
    local agent_lib_dir="${bin_base}/agent_server/darwin-arm64/bundle/lib"
    if [ -d "$agent_lib_dir" ]; then
        while IFS= read -r -d '' native_lib; do
            if file -b "$native_lib" | grep -q "Mach-O"; then
                sign_binary "$native_lib"
                log_ok "  ${native_lib#$bin_base/}"
            fi
        done < <(find "$agent_lib_dir" -type f -print0)
    fi

    # The Dart AOT runtime needs the allow-unsigned-executable-memory entitlement
    for bin_rel in "${bins[@]}"; do
        local bin_path="${bin_base}/${bin_rel}"
        if [ -f "$bin_path" ]; then
            sign_binary "$bin_path" "$CHILD_APP_ENTITLEMENTS"
            log_ok "  ${bin_rel}"
        else
            log_warn "  Not found: ${bin_rel}"
        fi
    done
}

sign_harness_binaries() {
    local harness_dir="${APP_BUNDLE}/Contents/Resources/bin/harness_server"
    if [ ! -d "$harness_dir" ]; then
        log_warn "HarnessKit bundle does not exist, skipping signing of its native binaries"
        return
    fi

    log_info "====== Signing HarnessKit native binaries ======"
    while IFS= read -r -d '' candidate; do
        [ -f "$candidate" ] || continue
        [ -L "$candidate" ] && continue
        if ! file -b "$candidate" | grep -q "Mach-O"; then
            continue
        fi

        # Dart AOT needs unsigned executable memory, while Node/V8 also needs
        # JIT and library validation for its native addons under the hardened
        # runtime. Rust and addon binaries only need the standard signature.
        # The paths are relative to harness_server and always carry the
        # platform directory (e.g. darwin-arm64/bundle/node), so every branch
        # must be anchored with a leading "*/" glob.
        case "${candidate#$harness_dir/}" in
            */bundle/bin/server)
                sign_binary "$candidate" "$CHILD_APP_ENTITLEMENTS"
                ;;
            */bundle/node)
                sign_binary "$candidate" "$ELECTRON_APP_ENTITLEMENTS"
                ;;
            *)
                sign_binary "$candidate"
                ;;
        esac
        log_ok "  ${candidate#$harness_dir/}"
    done < <(find "$harness_dir" -type f -print0)

    verify_harness_node_entitlements "$harness_dir"
}

# A hardened-runtime Node without allow-jit dies at startup with "Fatal process
# out of memory: Failed to reserve virtual memory for CodeRange", which the
# Harness surfaces only as "ACP stdout closed unexpectedly". Fail the build
# here instead of shipping (and notarizing) a bundle whose DeepSeek engine
# cannot start.
verify_harness_node_entitlements() {
    local harness_dir="$1"
    local node_bin
    local entitlements
    local checked=0

    while IFS= read -r -d '' node_bin; do
        [ -L "$node_bin" ] && continue
        if ! file -b "$node_bin" | grep -q "Mach-O"; then
            continue
        fi
        entitlements=$(codesign -d --entitlements :- "$node_bin" 2>/dev/null || true)
        if [[ "$entitlements" != *"com.apple.security.cs.allow-jit"* ]]; then
            log_error "HarnessKit Node is missing the com.apple.security.cs.allow-jit entitlement, it will crash at runtime: ${node_bin#$harness_dir/}"
            return 1
        fi
        checked=$((checked + 1))
    done < <(find "$harness_dir" -type f -path '*/bundle/node' -print0)

    if [ "$checked" -gt 0 ]; then
        log_ok "  HarnessKit Node JIT entitlement check passed (${checked})"
    fi
}

#=============================================================================
# >>> Layer 3(a): sign the main app's PlugIns (App Extensions) <<<
#=============================================================================

sign_plugins() {
    local plugins_dir="${APP_BUNDLE}/Contents/PlugIns"

    if [ ! -d "$plugins_dir" ]; then
        log_info "====== No PlugIns directory, skipping ======"
        return
    fi

    log_info "====== Signing main app PlugIns (App Extensions) ======"

    local found=0
    for appex in "$plugins_dir"/*.appex; do
        [ -d "$appex" ] || continue
        found=1
        local appex_name
        appex_name="$(basename "$appex")"
        local appex_exe="${appex}/Contents/MacOS/${appex_name%.appex}"

        local ent_file="$FINDER_SYNC_ENTITLEMENTS"
        if [ "$appex_name" != "FinderSyncExtension.appex" ]; then
            ent_file="$CHILD_APP_ENTITLEMENTS"
        fi

        if [ -d "${appex}/Contents/Frameworks" ]; then
            log_info "  Signing Frameworks embedded in ${appex_name}..."
            sign_all_frameworks_in "${appex}/Contents/Frameworks"
        fi

        if [ -f "$appex_exe" ]; then
            sign_binary "$appex_exe" "$ent_file"
            log_ok "  ${appex_name} executable"
        fi

        sign_binary "$appex" "$ent_file"
        log_ok "  ${appex_name} bundle"
    done

    if [ "$found" -eq 0 ]; then
        log_info "  PlugIns directory is empty, nothing to sign"
    fi
}

#=============================================================================
# >>> Layer 3(b): sign the main app's Frameworks <<<
#=============================================================================

sign_main_app_frameworks() {
    local frameworks_dir="${APP_BUNDLE}/Contents/Frameworks"

    log_info "====== Signing main app Frameworks ======"
    sign_all_frameworks_in "$frameworks_dir"
}

#=============================================================================
# >>> Layer 4: sign the main app <<<
#=============================================================================

sign_main_app() {
    log_info "====== Signing main app ======"

    local main_exe="${APP_BUNDLE}/Contents/MacOS/AgentOS Desktop"
    if [ -f "$main_exe" ]; then
        sign_binary "$main_exe" "$ENTITLEMENTS"
        log_ok "  Main executable: AgentOS Desktop"
    fi

    sign_binary "$APP_BUNDLE" "$ENTITLEMENTS"
    log_ok "  Main bundle: AgentOS Desktop.app"
}

#=============================================================================
# >>> Verify signatures <<<
#=============================================================================

verify_signature() {
    log_info "====== Verifying signatures ======"

    codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE" 2>&1 && \
        log_ok "codesign verification passed" || \
        log_error "codesign verification failed"

    spctl -a -vvv "$APP_BUNDLE" 2>&1 && \
        log_ok "spctl verification passed" || \
        log_warn "spctl verification failed (may be expected before notarization)"
}

#=============================================================================
# >>> Package <<<
#=============================================================================

package_zip() {
    log_info "====== Packaging ZIP ======"

    cd "$BUILD_DIR"
    [ -f "$ZIP_PATH" ] && rm "$ZIP_PATH"
    ditto -c -k --keepParent "AgentOS Desktop.app" "AgentOS Desktop.zip"
    log_ok "ZIP packaged: ${ZIP_PATH}"
}

#=============================================================================
# >>> Notarize <<<
#=============================================================================

NOTARIZE_LOG_DIR="${SCRIPT_DIR}/notarize-logs"

# notarytool authentication parameters: use the keychain profile (KEYCHAIN_PROFILE) by default;
# when the keychain is unavailable (screen locked / no interaction permission, common in long unattended builds, reporting "User interaction is not allowed"
# or "No Keychain password item found"), fall back to using APPLE_ID / TEAM_ID / APP_PASSWORD from .env directly.
NOTARY_AUTH_MODE="keychain"
NOTARY_AUTH_ARGS=()
set_notary_auth_args() {
    if [ "$NOTARY_AUTH_MODE" = "direct" ]; then
        NOTARY_AUTH_ARGS=(--apple-id "$APPLE_ID" --team-id "$TEAM_ID" --password "$APP_PASSWORD")
    else
        NOTARY_AUTH_ARGS=(--keychain-profile "$KEYCHAIN_PROFILE")
    fi
}
set_notary_auth_args

setup_notary_credentials() {
    log_info "Storing notarization credentials..."
    xcrun notarytool store-credentials "$KEYCHAIN_PROFILE" \
        --apple-id "$APPLE_ID" \
        --team-id "$TEAM_ID" \
        --password "$APP_PASSWORD" 2>&1 || true
}

fetch_notarize_log() {
    local submission_id="$1"
    local label="$2"

    mkdir -p "$NOTARIZE_LOG_DIR"
    local timestamp
    timestamp=$(date +"%Y%m%d_%H%M%S")
    local log_file="${NOTARIZE_LOG_DIR}/${timestamp}_${label}_${submission_id}.json"

    log_info "Fetching detailed notarization log (submission: ${submission_id})..."
    if xcrun notarytool log "$submission_id" \
        "${NOTARY_AUTH_ARGS[@]}" \
        "$log_file" 2>&1; then
        log_ok "Notarization log saved: ${log_file}"
    else
        log_error "Cannot fetch the notarization log"
    fi
}

submit_and_check_notarize() {
    local file_path="$1"
    local label="$2"

    local file_size
    file_size=$(du -h "$file_path" | cut -f1 | xargs)
    log_info "Preparing to upload for notarization: ${file_path} (${file_size})"

    # Phase 1: upload (with retries, to handle transient errors such as network timeouts)
    local max_upload_retries=3
    local upload_retry_delay=30
    local upload_attempt=0
    local submit_output=""
    local submit_status=1
    local upload_start=$SECONDS

    while [ "$upload_attempt" -lt "$max_upload_retries" ]; do
        upload_attempt=$((upload_attempt + 1))
        if [ "$upload_attempt" -gt 1 ]; then
            log_warn "Upload retry (${upload_attempt}/${max_upload_retries}), waiting ${upload_retry_delay}s..."
            sleep "$upload_retry_delay"
            upload_retry_delay=$((upload_retry_delay * 2))
        fi

        log_info "Uploading to the Apple notarization service... (attempt ${upload_attempt}/${max_upload_retries})"

        set +e
        submit_output=$(xcrun notarytool submit "$file_path" \
            "${NOTARY_AUTH_ARGS[@]}" \
            2>&1)
        submit_status=$?
        set -e

        echo "$submit_output"

        if [ "$submit_status" -eq 0 ] && ! echo "$submit_output" | grep -qi "error\|abortedUpload\|connectTimeout"; then
            break
        fi

        log_warn "Upload failed (exit=$submit_status)"
        if echo "$submit_output" | grep -qi "abortedUpload\|connectTimeout\|timeout\|connectionReset"; then
            log_warn "Detected a network timeout / connection error, will retry"
        elif [ "$NOTARY_AUTH_MODE" = "keychain" ] && \
            echo "$submit_output" | grep -qi "No Keychain password item found\|User interaction is not allowed"; then
            # The notarization credentials profile cannot be read from the keychain (screen locked / keychain not interactive / profile cleaned up),
            # in which case store-credentials would fail as well; retry directly with the credentials from .env
            log_warn "No usable notarization credentials in the keychain (profile: ${KEYCHAIN_PROFILE}), retrying with APPLE_ID / TEAM_ID / APP_PASSWORD from .env directly"
            NOTARY_AUTH_MODE="direct"
            set_notary_auth_args
        elif [ "$submit_status" -gt 128 ]; then
            # When uploading a GB-scale zip, notarytool is occasionally killed by a signal (e.g. exit=138, i.e. SIGBUS) with no error text; this is a transient error, just retry
            log_warn "notarytool terminated by signal $((submit_status - 128)) (exit=${submit_status}), treated as a transient error, will retry"
        else
            log_error "Not a network error, aborting retries"
            exit 1
        fi
    done

    local upload_elapsed=$(( SECONDS - upload_start ))

    local submission_id
    submission_id=$(echo "$submit_output" | grep -m1 "id:" | awk '{print $2}' || true)

    if [ -z "$submission_id" ]; then
        log_error "Upload failed, no submission id obtained (retried ${max_upload_retries} time(s))"
        echo "$submit_output"
        exit 1
    fi

    if [ "$submit_status" -ne 0 ] || echo "$submit_output" | grep -qi "error\|abortedUpload"; then
        log_error "Upload ultimately failed (retried ${max_upload_retries} time(s))"
        echo "$submit_output"
        exit 1
    fi

    log_ok "Upload completed (took ${upload_elapsed}s, ${upload_attempt} attempt(s)), submission id: ${submission_id}"

    # Phase 2: poll and wait for the notarization result
    log_info "Waiting for Apple notarization review..."
    local wait_start=$SECONDS
    local poll_interval=15
    local max_wait=7200  # 120-minute timeout

    while true; do
        local elapsed=$(( SECONDS - wait_start ))
        if [ "$elapsed" -ge "$max_wait" ]; then
            log_error "Notarization wait timed out (${max_wait}s)"
            fetch_notarize_log "$submission_id" "$label"
            exit 1
        fi

        local mins=$(( elapsed / 60 ))
        local secs=$(( elapsed % 60 ))
        printf "\r${CYAN}[INFO]${NC}  Notarization in progress... waited %02d:%02d" "$mins" "$secs"

        local info_output
        info_output=$(xcrun notarytool info "$submission_id" \
            "${NOTARY_AUTH_ARGS[@]}" 2>&1) || true

        if echo "$info_output" | grep -q "status: Invalid"; then
            echo ""
            log_error "Notarization failed (status: Invalid, took ${elapsed}s)"
            echo "$info_output"
            fetch_notarize_log "$submission_id" "$label"
            exit 1
        elif echo "$info_output" | grep -q "status: Accepted"; then
            echo ""
            log_ok "Notarization accepted (status: Accepted, review took ${elapsed}s, upload took ${upload_elapsed}s)"
            return
        elif echo "$info_output" | grep -q "status: In Progress"; then
            sleep "$poll_interval"
        else
            echo ""
            log_warn "Unknown notarization status, continuing to wait..."
            echo "$info_output"
            sleep "$poll_interval"
        fi
    done
}

notarize_app() {
    log_info "====== Submitting APP for notarization ======"

    if [ ! -f "$ZIP_PATH" ]; then
        log_error "ZIP file does not exist: ${ZIP_PATH}"
        log_error "Run the package step first"
        exit 1
    fi

    setup_notary_credentials
    submit_and_check_notarize "$ZIP_PATH" "app"
}

staple_app() {
    log_info "====== Stapling notarization result ======"
    xcrun stapler staple "$APP_BUNDLE"
    log_ok "Staple completed"
}

#=============================================================================
# >>> Create DMG <<<
#=============================================================================

make_dmg() {
    log_info "====== Creating DMG ======"

    cd "$BUILD_DIR"
    [ -f "$DMG_PATH" ] && rm "$DMG_PATH"

    local dmg_filename
    dmg_filename=$(basename "$DMG_PATH")

    # create-dmg by default drives Finder via AppleScript to beautify the window (window size / icon positions).
    # In a session without a GUI (e.g. a build machine logged in via SSH), Finder cannot be authorized and this step times out with the error
    # "Finder got an error: AppleEvent timed out (-1712)", making the whole DMG creation fail and leaving behind rw.*.dmg.
    # In that case add --skip-jenkins to skip the beautification (the DMG still contains the Applications shortcut and only uses Finder's default window layout).
    #   DMG_SKIP_FINDER_STYLING=1  force skipping the beautification
    #   DMG_SKIP_FINDER_STYLING=0  force the beautification (even in an SSH session)
    #   When unset: an SSH session is detected and skipped automatically; a local graphical session keeps the original beautification behavior
    local skip_finder_flag=""
    case "${DMG_SKIP_FINDER_STYLING:-auto}" in
        1) skip_finder_flag="--skip-jenkins" ;;
        0) ;;
        *)
            if [ -n "${SSH_CONNECTION:-}${SSH_TTY:-}" ]; then
                skip_finder_flag="--skip-jenkins"
            fi
            ;;
    esac
    if [ -n "$skip_finder_flag" ]; then
        log_warn "No GUI session (SSH) or DMG_SKIP_FINDER_STYLING=1 is set, skipping Finder window styling (--skip-jenkins)"
    fi

    # shellcheck disable=SC2086  # skip_finder_flag is empty or a single option and needs to be expanded unquoted
    create-dmg \
        $skip_finder_flag \
        --volname "AgentOS Desktop" \
        --volicon "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" \
        --window-size 600 400 \
        --icon-size 120 \
        --icon "AgentOS Desktop.app" 150 165 \
        --app-drop-link 450 165 \
        --hide-extension "AgentOS Desktop.app" \
        "$dmg_filename" \
        "$APP_BUNDLE"

    log_ok "DMG created: ${DMG_PATH}"

    # Sign the DMG
    log_info "Signing DMG..."
    codesign_with_retry --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
    log_ok "DMG signed"

    # Notarize the DMG
    log_info "Submitting DMG for notarization..."
    submit_and_check_notarize "$DMG_PATH" "dmg"
    xcrun stapler staple "$DMG_PATH"
    log_ok "DMG notarization & Staple completed"
}

#=============================================================================
# >>> Full signing flow <<<
#=============================================================================

do_sign() {
    log_info "============================================"
    log_info "  AgentOS Desktop code signing"
    log_info "============================================"

    if [ ! -d "$APP_BUNDLE" ]; then
        log_error "App bundle does not exist: ${APP_BUNDLE}"
        log_error "Run flutter build macos --release first"
        exit 1
    fi

    if [ ! -f "$CHILD_APP_ENTITLEMENTS" ]; then
        log_error "Child app entitlements file does not exist: ${CHILD_APP_ENTITLEMENTS}"
        log_error "Create this file first"
        exit 1
    fi

    if [ ! -f "$ELECTRON_APP_ENTITLEMENTS" ]; then
        log_error "Electron child app entitlements file does not exist: ${ELECTRON_APP_ENTITLEMENTS}"
        log_error "Create this file first"
        exit 1
    fi

    # Clear all extended attributes (quarantine / provenance, etc.) to prevent Gatekeeper from blocking embedded subprocesses
    log_info "Clearing app bundle extended attributes..."
    xattr -cr "$APP_BUNDLE"
    log_ok "Extended attributes cleared"

    # Sign layer by layer from the inside out
    sign_all_bundled_apps            # Layer 1: embedded sub-apps
    sign_opentool_server_binaries    # Layer 2: opentool-server .ots embedded binaries
    bash "$SCRIPT_DIR/generate_opentool_builtin_manifest.sh" \
        "$APP_BUNDLE/Contents/Resources/bin/opentool-server" "darwin-arm64" "0.5.3"
    bash "$SCRIPT_DIR/verify_opentool_v2_assets.sh" \
        "$APP_BUNDLE/Contents/Resources/bin" "darwin-arm64"
    sign_llama_binaries              # Layer 2: llama
    sign_whisper_binaries            # Layer 2: whisper
    sign_tts_binaries                # Layer 2: qwen3-tts
    sign_dart_binaries               # Layer 2: dart binary
    sign_harness_binaries            # Layer 2: HarnessKit Node/Rust/native addons
    sign_plugins             # Layer 3(a): PlugIns (App Extensions)
    sign_main_app_frameworks # Layer 3(b): main app frameworks
    sign_main_app           # Layer 4: the main app itself

    verify_signature
}

do_all() {
    do_sign
    package_zip
    notarize_app
    staple_app
    make_dmg

    log_info "============================================"
    log_ok "  All steps completed!"
    log_info "============================================"

    if [ -d "$BUILD_DIR" ]; then
        log_info "Opening the output directory: $BUILD_DIR"
        open "$BUILD_DIR"
    fi
}

#=============================================================================
# >>> Entry point <<<
#=============================================================================

ACTION="${1:-all}"

open_build_dir() {
    if [ -d "$BUILD_DIR" ]; then
        log_info "Opening the output directory: $BUILD_DIR"
        open "$BUILD_DIR"
    fi
}

case "$ACTION" in
    sign)
        do_sign
        open_build_dir
        ;;
    notarize)
        notarize_app
        staple_app
        open_build_dir
        ;;
    notarize-zip)
        CUSTOM_ZIP="${2:-}"
        if [ -z "$CUSTOM_ZIP" ] || [ ! -f "$CUSTOM_ZIP" ]; then
            log_error "Usage: $0 notarize-zip <zip file path>"
            exit 1
        fi
        log_info "====== Submitting custom ZIP for notarization ======"
        setup_notary_credentials
        submit_and_check_notarize "$CUSTOM_ZIP" "sparkle-zip"
        staple_app
        log_ok "Custom ZIP notarization & Staple completed"
        ;;
    sign-file)
        CUSTOM_FILE="${2:-}"
        if [ -z "$CUSTOM_FILE" ] || [ ! -f "$CUSTOM_FILE" ]; then
            log_error "Usage: $0 sign-file <file path>"
            exit 1
        fi
        codesign_with_retry --force --sign "$SIGN_IDENTITY" --timestamp "$CUSTOM_FILE"
        log_ok "File signed: $CUSTOM_FILE"
        ;;
    notarize-dmg)
        CUSTOM_DMG="${2:-}"
        if [ -z "$CUSTOM_DMG" ] || [ ! -f "$CUSTOM_DMG" ]; then
            log_error "Usage: $0 notarize-dmg <dmg file path>"
            exit 1
        fi
        log_info "====== Submitting existing DMG for notarization ======"
        setup_notary_credentials
        submit_and_check_notarize "$CUSTOM_DMG" "dmg"
        xcrun stapler staple "$CUSTOM_DMG"
        log_ok "DMG notarization & Staple completed: $CUSTOM_DMG"
        ;;
    package)
        package_zip
        open_build_dir
        ;;
    dmg)
        make_dmg
        open_build_dir
        ;;
    all)
        do_all
        ;;
    *)
        echo "Usage: $0 [sign|sign-file <path>|notarize|notarize-zip <path>|notarize-dmg <path>|package|dmg|all]"
        exit 1
        ;;
esac
