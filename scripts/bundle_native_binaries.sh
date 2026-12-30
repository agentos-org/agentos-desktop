#!/bin/bash
# bundle_native_binaries.sh
# Copy native binaries (llama-server, whisper-server, etc.) at the macOS build stage
# into the Contents/Resources/bin/ directory of the .app bundle
#
# This script is invoked automatically by the Xcode Build Phase, and can also be run manually:
#   ./scripts/bundle_native_binaries.sh <app_bundle_path>
#
# Xcode environment variables:
#   $BUILT_PRODUCTS_DIR - build output directory
#   $PRODUCT_NAME       - product name (e.g. AgentOS Desktop)
#   $SRCROOT            - Xcode project root directory (macos/)

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Detect the current build platform identifier
# Returns formats such as darwin-arm64, darwin-x64, linux-arm64, etc.
detect_platform() {
    local os arch

    case "$(uname -s)" in
        Darwin)  os="darwin" ;;
        Linux)   os="linux"  ;;
        MINGW*|MSYS*|CYGWIN*) os="windows" ;;
        *) os="unknown" ;;
    esac

    case "$(uname -m)" in
        arm64|aarch64) arch="arm64" ;;
        x86_64|amd64)  arch="x64"  ;;
        armv7*)        arch="arm"  ;;
        *) arch="x64" ;;
    esac

    echo "${os}-${arch}"
}

CURRENT_PLATFORM="$(detect_platform)"

# Determine the project root directory and the .app bundle path
if [ -n "$BUILT_PRODUCTS_DIR" ] && [ -n "$PRODUCT_NAME" ]; then
    APP_BUNDLE="$BUILT_PRODUCTS_DIR/$PRODUCT_NAME.app"
    PROJECT_DIR="$(cd "$SRCROOT/.." && pwd)"
elif [ $# -ge 1 ]; then
    APP_BUNDLE="$1"
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
else
    echo -e "${RED}Error: app bundle path not specified${NC}"
    echo "Usage: $0 <path/to/AgentOS Desktop.app>"
    echo "  or invoked automatically from an Xcode Build Phase"
    exit 1
fi

ASSETS_BIN="$PROJECT_DIR/assets/bin"
RESOURCES_BIN="$APP_BUNDLE/Contents/Resources/bin"

if [ ! -d "$APP_BUNDLE" ]; then
    echo -e "${RED}Error: App bundle does not exist: $APP_BUNDLE${NC}"
    exit 1
fi

if [ ! -d "$ASSETS_BIN" ]; then
    echo -e "${RED}Error: assets/bin directory does not exist: $ASSETS_BIN${NC}"
    exit 1
fi

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Bundling native binaries into the .app bundle${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Project dir: $PROJECT_DIR"
echo "App Bundle: $APP_BUNDLE"
echo "Source dir:  $ASSETS_BIN"
echo "Target dir:  $RESOURCES_BIN"
echo "Platform:    $CURRENT_PLATFORM"
echo ""

# Clear the old bin directory to avoid leaving files of non-current platforms during incremental builds
if [ -d "$RESOURCES_BIN" ]; then
    echo -e "${YELLOW}Clearing the old Resources/bin/ directory...${NC}"
    rm -rf "$RESOURCES_BIN"
fi
mkdir -p "$RESOURCES_BIN"

# List of binary directories to copy
BIN_DIRS=(
    "harness_server"
    "llama"
    "whisper"
    "qwen3-tts"
    "agent_server"
    "opentool-daemon"
    "opentool-cli"
    "opentool-server"
    "bundled_apps"
)

# Determine whether a subdirectory name is a platform identifier directory
is_platform_dir() {
    local dirname="$1"
    case "$dirname" in
        darwin-*|linux-*|windows-*|macos-*)
            return 0 ;;
        *)
            return 1 ;;
    esac
}

# Determine whether a platform directory matches the current platform
matches_current_platform() {
    local dirname="$1"
    if [ "$dirname" = "$CURRENT_PLATFORM" ]; then
        return 0
    fi
    local normalized_os="${CURRENT_PLATFORM%%-*}"
    local normalized_arch="${CURRENT_PLATFORM##*-}"
    if [[ "$dirname" == "macos-${normalized_arch}"* ]] && [ "$normalized_os" = "darwin" ]; then
        return 0
    fi
    return 1
}

# Fix the symlink structure inside a macOS .framework
# Standard structure: Versions/Current -> A (symlink), top-level Resources -> Versions/Current/Resources, etc.
fix_framework_symlinks() {
    local framework_dir="$1"
    local versions_dir="$framework_dir/Versions"

    [ -d "$versions_dir/A" ] || return 0
    [ -d "$versions_dir/Current" ] || return 0

    # If Current is already a symlink, no fix is needed
    [ -L "$versions_dir/Current" ] && return 0

    echo "    Fixing framework symlink: $(basename "$framework_dir")"

    # Delete the real Current directory and replace it with a symlink pointing to A
    rm -rf "$versions_dir/Current"
    ln -s A "$versions_dir/Current"

    # Fix top-level symlinks (Resources, Headers, etc. pointing to Versions/Current/xxx)
    local framework_name
    framework_name="$(basename "$framework_dir" .framework)"
    for item in "$versions_dir/A"/*; do
        [ -e "$item" ] || continue
        local item_name
        item_name="$(basename "$item")"
        local top_item="$framework_dir/$item_name"
        # If a real directory/file with the same name exists at the top level and is not a symlink, replace it with a symlink
        if [ -e "$top_item" ] && [ ! -L "$top_item" ]; then
            rm -rf "$top_item"
            ln -s "Versions/Current/$item_name" "$top_item"
        elif [ ! -e "$top_item" ]; then
            ln -s "Versions/Current/$item_name" "$top_item"
        fi
    done
}

# Run the symlink repair on all .framework in the target .app
fix_all_frameworks_in_app() {
    local app_dir="$1"
    find "$app_dir" -name "*.framework" -type d | while read -r fw; do
        if [ -d "$fw/Versions/A" ]; then
            fix_framework_symlinks "$fw"
        fi
    done
}

# Copy the .app bundle using ditto (preserves symlinks, permissions and code signatures)
# For directories that are not .app, fall back to rsync
copy_platform_content() {
    local src="$1"
    local dst="$2"

    if [[ "$src" == *.app ]] || [[ "$src" == *.app/ ]]; then
        local app_name
        app_name="$(basename "$src")"
        mkdir -p "$(dirname "$dst")"
        ditto "$src" "$dst"
    else
        mkdir -p "$dst"
        # Dotfiles are skipped as build noise, except runtime data files that are loaded by name.
        # Filter order matters (first match wins): .manifest.json must be included before '.*' is excluded.
        # @earendil-works/pi-ai imports dist/providers/data/.manifest.json at startup; without it the
        # DeepSeek Harness llm-pi-ai plugin fails to load and the AgentOS ModelKit route is never advertised.
        rsync -a \
            --exclude='.DS_Store' \
            --exclude='._*' \
            --include='.manifest.json' \
            --exclude='.*' \
            --exclude='*.db' \
            --exclude='log/' \
            "$src"/ "$dst"/
    fi
}

COPIED_COUNT=0

for bin_dir in "${BIN_DIRS[@]}"; do
    SRC="$ASSETS_BIN/$bin_dir"
    DST="$RESOURCES_BIN/$bin_dir"
    
    if [ ! -d "$SRC" ]; then
        echo -e "${YELLOW}Skipping: $bin_dir (directory does not exist)${NC}"
        continue
    fi
    
    file_count=$(find "$SRC" -not -name '.DS_Store' -not -name '._*' -not -name '.*' -not -name '*.db' -not -path '*/log/*' -type f | head -1 | wc -l)
    if [ "$file_count" -eq 0 ]; then
        echo -e "${YELLOW}Skipping: $bin_dir (no file content)${NC}"
        continue
    fi
    
    echo -e "${GREEN}Copying: $bin_dir${NC}"
    mkdir -p "$DST"

    # Copy the files directly under the bin_dir root (manifest.json, version.json, etc.)
    find "$SRC" -maxdepth 1 -type f \
        ! -name '.DS_Store' ! -name '._*' ! -name '.*' ! -name '*.db' \
        | while read -r f; do
            cp "$f" "$DST/"
        done

    # Iterate over direct subdirectories
    for item in "$SRC"/*/; do
        [ -d "$item" ] || continue
        subdir_name="$(basename "$item")"

        if is_platform_dir "$subdir_name"; then
            # First-level platform directory (e.g. agent_server/darwin-arm64)
            if matches_current_platform "$subdir_name"; then
                echo "  [platform] Copying: $subdir_name"
                copy_platform_content "$item" "$DST/$subdir_name"
            else
                echo -e "  ${YELLOW}[platform] Skipping: $subdir_name (not the current platform)${NC}"
            fi
        else
            # Non-platform subdirectory (e.g. bundled_apps/agentos-chat, opentool-server/file)
            mkdir -p "$DST/$subdir_name"

            # Copy the files directly under that subdirectory (app.json, icon.png, etc.)
            find "$item" -maxdepth 1 -type f \
                ! -name '.DS_Store' ! -name '._*' ! -name '.*' ! -name '*.db' \
                | while read -r f; do
                    cp "$f" "$DST/$subdir_name/"
                done

            # Iterate over second-level subdirectories
            for sub_item in "$item"/*/; do
                [ -d "$sub_item" ] || continue
                sub_name="$(basename "$sub_item")"

                if is_platform_dir "$sub_name"; then
                    # Second-level platform directory (e.g. bundled_apps/agentos-chat/darwin-arm64)
                    if matches_current_platform "$sub_name"; then
                        echo "  [platform] Copying: $subdir_name/$sub_name"
                        # Check whether there is an .app bundle inside
                        app_found=0
                        for app_candidate in "$sub_item"/*.app; do
                            if [ -d "$app_candidate" ]; then
                                app_name="$(basename "$app_candidate")"
                                echo "    ditto: $app_name"
                                mkdir -p "$DST/$subdir_name/$sub_name"
                                ditto "$app_candidate" "$DST/$subdir_name/$sub_name/$app_name"
                                fix_all_frameworks_in_app "$DST/$subdir_name/$sub_name/$app_name"
                                app_found=1
                            fi
                        done
                        if [ "$app_found" -eq 0 ]; then
                            copy_platform_content "$sub_item" "$DST/$subdir_name/$sub_name"
                        fi
                    else
                        echo -e "  ${YELLOW}[platform] Skipping: $subdir_name/$sub_name (not the current platform)${NC}"
                    fi
                else
                    # Non-platform second-level subdirectory
                    copy_platform_content "$sub_item" "$DST/$subdir_name/$sub_name"
                fi
            done
        fi
    done

    # Make sure all executables have execute permission
    find "$DST" -type f \( -name "llama-server" -o -name "whisper-server" \
        -o -name "qwen3-tts-server" -o -name "qwen3-tts-cli" \
        -o -name "server" -o -name "opentoold" \
        -o -name "*.sh" \) -exec chmod +x {} \;
    
    # macOS: remove the quarantine attributes
    xattr -rd com.apple.quarantine "$DST" 2>/dev/null || true
    
    COPIED_COUNT=$((COPIED_COUNT + 1))
done

# agent_server uses dart build cli, whose bundle/bin and bundle/lib must be kept as a whole.
# Verify again in the Xcode/Flutter copy phase to avoid packaging an old single-file server from an incremental build.
AGENT_SOURCE_BUNDLE="$ASSETS_BIN/agent_server/$CURRENT_PLATFORM/bundle"
AGENT_PACKAGED_BUNDLE="$RESOURCES_BIN/agent_server/$CURRENT_PLATFORM/bundle"
if [ -d "$AGENT_SOURCE_BUNDLE" ]; then
    agent_executable="$AGENT_PACKAGED_BUNDLE/bin/server"
    if [ ! -x "$agent_executable" ]; then
        echo -e "${RED}Error: bundled agent_server does not exist or is not executable: $agent_executable${NC}"
        exit 1
    fi
    # The native library count is based on the build artifact (the source bundle): when dependencies have build hooks, dart build cli produces native libraries,
    # and the packaged result must not have fewer; when dependencies have no build hook (e.g. only sqlite3 2.x's system libsqlite3 is used), bundle/lib is empty to begin with.
    source_native_count=$(find "$AGENT_SOURCE_BUNDLE/lib" -type f \( -name '*.dylib' -o -name '*.so' -o -name '*.dll' \) 2>/dev/null | wc -l | tr -d ' ')
    native_count=$(find "$AGENT_PACKAGED_BUNDLE/lib" -type f \( -name '*.dylib' -o -name '*.so' -o -name '*.dll' \) 2>/dev/null | wc -l | tr -d ' ')
    if [ "$native_count" -lt "$source_native_count" ]; then
        echo -e "${RED}Error: bundled agent_server has fewer native libraries than the build output ($native_count < $source_native_count)${NC}"
        exit 1
    fi
    if ! cmp -s "$AGENT_SOURCE_BUNDLE/bin/server" "$agent_executable"; then
        echo -e "${RED}Error: bundled agent_server does not match this build output${NC}"
        exit 1
    fi
    echo -e "${GREEN}agent_server bundle check passed: executable + $native_count native library(s)${NC}"
elif [ -d "$ASSETS_BIN/agent_server/$CURRENT_PLATFORM" ]; then
    echo -e "${RED}Error: agent_server platform directory exists but bundle/bin and bundle/lib are missing${NC}"
    exit 1
fi

# harness_server: verify that runtime dotfiles (.manifest.json) survived the copy.
# They are skipped by the generic dotfile exclusion, which silently breaks the bundled DeepSeek Harness
# (llm-pi-ai plugin import failure -> "DeepSeek ACP does not advertise model route agentos-modelkit/...").
HARNESS_SOURCE_BUNDLE="$ASSETS_BIN/harness_server/$CURRENT_PLATFORM/bundle"
HARNESS_PACKAGED_BUNDLE="$RESOURCES_BIN/harness_server/$CURRENT_PLATFORM/bundle"
if [ -d "$HARNESS_SOURCE_BUNDLE" ]; then
    source_manifest_count=$(find "$HARNESS_SOURCE_BUNDLE" -name '.manifest.json' -type f 2>/dev/null | wc -l | tr -d ' ')
    packaged_manifest_count=$(find "$HARNESS_PACKAGED_BUNDLE" -name '.manifest.json' -type f 2>/dev/null | wc -l | tr -d ' ')
    if [ "$packaged_manifest_count" -lt "$source_manifest_count" ]; then
        echo -e "${RED}Error: bundled harness_server is missing .manifest.json ($packaged_manifest_count < $source_manifest_count)${NC}"
        exit 1
    fi
    echo -e "${GREEN}harness_server runtime dotfile check passed: $packaged_manifest_count .manifest.json file(s)${NC}"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Done! Bundled $COPIED_COUNT service dir(s)${NC}"
echo -e "${GREEN}========================================${NC}"

# Show the final bin directory structure
echo ""
echo "Resources/bin/ directory structure:"
find "$RESOURCES_BIN" -maxdepth 3 \( -type f -o -type l \) | while read -r f; do
    rel_path="${f#$RESOURCES_BIN/}"
    echo "  $rel_path"
done | head -50
