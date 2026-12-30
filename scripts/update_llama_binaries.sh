#!/bin/zsh
# update_llama_binaries.sh
# Download from the latest llama.cpp release and update the binaries in assets/bin/llama
#
# Usage:
#   ./scripts/update_llama_binaries.sh            # the version pinned in scripts/bin/versions.env (LLAMA_TAG)
#   ./scripts/update_llama_binaries.sh latest     # automatically pick the latest bNNNNN build
#   ./scripts/update_llama_binaries.sh b11559     # specify the build version
#   LLAMA_TAG=b11559 ./scripts/update_llama_binaries.sh
#
# Environment:
#   LLAMA_PLATFORMS       space separated platform folders to fetch (macos-arm64-metal, windows-x64, windows-x64-vulkan).
#                         Default: the folders that already exist in assets/bin/llama, or the host platform on a fresh clone.
#   GITHUB_PROXY_PREFIX   prefix prepended to the GitHub download URL (e.g. https://ghfast.top/) for networks where
#                         github.com is slow or blocked
#   LLAMA_SKIP_VERIFY=1   do not verify the SHA-256 of the downloaded archives against scripts/bin/llama.lock
#
# Notes:
#   llama.cpp's releases/latest is now a v0.x.y version tag (containing only nightly-tag.txt),
#   while the real binary assets hang under (pre)releases of the form bNNNNN, so the tag_name
#   of releases/latest can no longer be used directly.
#
# Dependencies: curl, jq, tar, unzip

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
LLAMA_DIR="$PROJECT_DIR/assets/bin/llama"
TEMP_DIR="$(mktemp -d)"

# Release list including prereleases (newest first), used to pick the latest bNNNNN build
GITHUB_API="https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=30"
# nightly-tag.txt on releases/latest records the nightly build number, used as a fallback when the API is unavailable
GITHUB_NIGHTLY_TAG_URL="https://github.com/ggml-org/llama.cpp/releases/latest/download/nightly-tag.txt"
GITHUB_DOWNLOAD="${GITHUB_PROXY_PREFIX}https://github.com/ggml-org/llama.cpp/releases/download"

cleanup() {
    rm -rf "$TEMP_DIR"
}
trap cleanup EXIT

# Local folder name -> release asset name suffix + archive format
get_asset_info() {
    case "$1" in
        macos-arm64-metal)
            ASSET_SUFFIX="macos-arm64"
            FORMAT="tar.gz"
            ;;
        windows-x64)
            ASSET_SUFFIX="win-cpu-x64"
            FORMAT="zip"
            ;;
        windows-x64-vulkan)
            ASSET_SUFFIX="win-vulkan-x64"
            FORMAT="zip"
            ;;
        *)
            ASSET_SUFFIX=""
            FORMAT=""
            ;;
    esac
}

# Verify whether the extracted server library contains the /v1/systemone endpoint (the decision model depends on it)
# Note: path literals of the Windows (MSVC) build may be stored split up, so only search for the "systemone" substring
has_systemone() {
    local dir="$1"
    local f
    for f in "$dir"/*llama-server*(N.); do
        if grep -aq "systemone" "$f" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

echo -e "${GREEN}========================================"
echo -e "  Updating llama.cpp binaries"
echo -e "========================================${NC}"
echo ""

# Determine the build tag to download: argument > environment variable > the version pinned in
# scripts/bin/versions.env. The special value "latest" asks GitHub for the newest bNNNNN build.
PINNED_TAG="$(sed -n 's/^LLAMA_TAG=//p' "$SCRIPT_DIR/bin/versions.env" 2>/dev/null | head -1)"
TAG="${1:-${LLAMA_TAG:-$PINNED_TAG}}"

if [ "$TAG" = "latest" ] || [ -z "$TAG" ]; then
    echo -e "${BLUE}Fetching the latest release info...${NC}"
    TAG=$(curl -fsS "$GITHUB_API" 2>/dev/null \
        | jq -r '[.[]? | select(.draft == false) | select(.tag_name | test("^b[0-9]+$"))][0].tag_name // empty' \
        2>/dev/null || true)

    if [ -z "$TAG" ]; then
        echo -e "${YELLOW}  GitHub API unavailable, falling back to nightly-tag.txt ...${NC}"
        TAG=$(curl -fsSL "$GITHUB_NIGHTLY_TAG_URL" 2>/dev/null | tr -d '[:space:]' || true)
    fi
fi

if [ -z "$TAG" ] || [ "$TAG" = "null" ]; then
    echo -e "${RED}Cannot fetch the latest release info (can be specified manually: $0 b11559)${NC}"
    exit 1
fi

if ! [[ "$TAG" =~ ^b[0-9]+$ ]]; then
    echo -e "${RED}Invalid build tag: $TAG (expected form like b11559)${NC}"
    exit 1
fi

echo -e "  Using version: ${GREEN}$TAG${NC}"
echo ""

# Platform folders to fetch: LLAMA_PLATFORMS, else the folders that already exist, else the host platform (fresh clone)
PLATFORMS=()
if [ -n "${LLAMA_PLATFORMS:-}" ]; then
    PLATFORMS=(${=LLAMA_PLATFORMS})
else
    for dir in "$LLAMA_DIR"/*/(N); do
        [ -d "$dir" ] && PLATFORMS+=($(basename "$dir"))
    done
fi

if [ ${#PLATFORMS[@]} -eq 0 ]; then
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64)   PLATFORMS=(macos-arm64-metal) ;;
        MINGW*|MSYS*)   PLATFORMS=(windows-x64) ;;
    esac
fi

if [ ${#PLATFORMS[@]} -eq 0 ]; then
    echo -e "${RED}Cannot determine the platforms to download, set LLAMA_PLATFORMS (e.g. LLAMA_PLATFORMS=\"macos-arm64-metal windows-x64\")${NC}"
    exit 1
fi

echo -e "${BLUE}Will update the following platforms:${NC}"
for platform in "${PLATFORMS[@]}"; do
    echo "  - $platform"
done
echo ""

SUCCESS_COUNT=0
FAIL_COUNT=0

for platform in "${PLATFORMS[@]}"; do
    get_asset_info "$platform"

    if [ -z "$ASSET_SUFFIX" ]; then
        echo -e "${YELLOW}Skipping unknown platform: $platform${NC}"
        FAIL_COUNT=$((FAIL_COUNT + 1))
        continue
    fi

    ASSET_NAME="llama-${TAG}-bin-${ASSET_SUFFIX}.${FORMAT}"
    DOWNLOAD_URL="${GITHUB_DOWNLOAD}/${TAG}/${ASSET_NAME}"
    TARGET_DIR="$LLAMA_DIR/$platform"
    DOWNLOAD_PATH="$TEMP_DIR/$ASSET_NAME"
    EXTRACT_DIR="$TEMP_DIR/extract-$platform"

    # Skip download when the correct version is already installed
    VERSION_STAMP="$TARGET_DIR/.llama-version"
    if [ -f "$VERSION_STAMP" ] && [ "$(cat "$VERSION_STAMP" 2>/dev/null)" = "$TAG" ]; then
        # Verify that at least one llama-server binary exists
        if [ -n "$(find "$TARGET_DIR" -maxdepth 1 -type f \( -name 'llama-server' -o -name 'llama-server.exe' \) 2>/dev/null | head -n 1)" ]; then
            echo -e "${GREEN}[$platform]${NC} Already at version $TAG (skipping download)"
            SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
            continue
        fi
    fi

    echo -e "${BLUE}[$platform]${NC} Downloading $ASSET_NAME ..."
    
    HTTP_CODE=$(curl -L -w '%{http_code}' -o "$DOWNLOAD_PATH" "$DOWNLOAD_URL" 2>/dev/null)
    
    if [ "$HTTP_CODE" != "200" ]; then
        echo -e "${RED}  Download failed (HTTP $HTTP_CODE): $DOWNLOAD_URL${NC}"
        FAIL_COUNT=$((FAIL_COUNT + 1))
        continue
    fi

    FILE_SIZE=$(ls -lh "$DOWNLOAD_PATH" | awk '{print $5}')
    echo -e "  Download completed ($FILE_SIZE)"

    # Verify the archive against the pinned checksums (only entries present in llama.lock are checked)
    if [ "${LLAMA_SKIP_VERIFY:-0}" != "1" ]; then
        EXPECTED_SHA=$(awk -v n="$ASSET_NAME" '$2 == n {print $1}' "$SCRIPT_DIR/bin/llama.lock" 2>/dev/null | head -1)
        ACTUAL_SHA=$(shasum -a 256 "$DOWNLOAD_PATH" | awk '{print $1}')
        if [ -z "$EXPECTED_SHA" ]; then
            echo -e "${YELLOW}  Warning: no checksum for $ASSET_NAME in scripts/bin/llama.lock, skipping verification${NC}"
        elif [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
            echo -e "${RED}  Verification failed: $ASSET_NAME${NC}"
            echo -e "${RED}    Expected $EXPECTED_SHA${NC}"
            echo -e "${RED}    Actual $ACTUAL_SHA${NC}"
            FAIL_COUNT=$((FAIL_COUNT + 1))
            continue
        else
            echo -e "  SHA-256 check: ${GREEN}OK${NC}"
        fi
    fi

    # Extract
    mkdir -p "$EXTRACT_DIR"
    echo -e "  Extracting..."

    if [ "$FORMAT" = "tar.gz" ]; then
        tar -xzf "$DOWNLOAD_PATH" -C "$EXTRACT_DIR"
    elif [ "$FORMAT" = "zip" ]; then
        unzip -q -o "$DOWNLOAD_PATH" -d "$EXTRACT_DIR"
    fi

    # Find the actual content directory after extraction (there may be one level of subdirectory)
    CONTENT_DIR="$EXTRACT_DIR"
    SUBDIRS=("$EXTRACT_DIR"/*(N/))
    if [ ${#SUBDIRS[@]} -eq 1 ]; then
        CONTENT_DIR="${SUBDIRS[1]}"
    fi

    # Empty the target directory and copy the new files
    echo -e "  Updating $TARGET_DIR ..."
    rm -rf "$TARGET_DIR"
    mkdir -p "$TARGET_DIR"
    cp -a "$CONTENT_DIR"/. "$TARGET_DIR"/

    # macOS: fix rpath
    if [[ "$platform" == macos-* ]]; then
        LLAMA_SERVER="$TARGET_DIR/llama-server"
        if [ -f "$LLAMA_SERVER" ]; then
            echo -e "  Fixing macOS rpath..."
            old_rpaths=$(otool -l "$LLAMA_SERVER" 2>/dev/null | grep -A2 "LC_RPATH" | grep "path " | awk '{print $2}' | grep -v "^@" || true)
            for rpath in $old_rpaths; do
                install_name_tool -delete_rpath "$rpath" "$LLAMA_SERVER" 2>/dev/null || true
            done
            has_exec_path=$(otool -l "$LLAMA_SERVER" 2>/dev/null | grep -A2 "LC_RPATH" | grep "@executable_path" || true)
            if [ -z "$has_exec_path" ]; then
                install_name_tool -add_rpath "@executable_path" "$LLAMA_SERVER" 2>/dev/null || true
            fi
        fi
    fi

    # Verify the /v1/systemone endpoint (the decision model depends on it; only warn when missing, other features are unaffected)
    if has_systemone "$TARGET_DIR"; then
        echo -e "  Check /v1/systemone: ${GREEN}OK${NC}"
    else
        echo -e "${YELLOW}  Warning: systemone not found in the llama-server libraries, the decision model will be unavailable${NC}"
    fi

    # Write version stamp for future skip checks
    echo -n "$TAG" > "$TARGET_DIR/.llama-version"

    # Count the files
    FILE_COUNT=$(find "$TARGET_DIR" -type f | wc -l | tr -d ' ')
    echo -e "${GREEN}  Done ($FILE_COUNT file(s))${NC}"
    echo ""
    SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
done

echo -e "${GREEN}========================================"
echo -e "  Update completed"
echo -e "========================================${NC}"
echo ""
echo -e "  Version: $TAG"
echo -e "  Succeeded: ${GREEN}$SUCCESS_COUNT${NC}"
if [ $FAIL_COUNT -gt 0 ]; then
    echo -e "  Failed: ${RED}$FAIL_COUNT${NC}"
fi
echo ""
