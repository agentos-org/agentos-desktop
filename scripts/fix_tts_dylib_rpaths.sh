#!/bin/bash
# fix_tts_dylib_rpaths.sh
# Fix hard-coded dylib paths in the qwen3-tts binary package
# Replace Homebrew absolute paths with @loader_path relative paths so that it can run in environments without Homebrew
#
# Usage: ./scripts/fix_tts_dylib_rpaths.sh [target_dir]
#   target_dir: optional, defaults to assets/bin/qwen3-tts/macos-arm64-metal

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

TARGET_DIR="${1:-$PROJECT_DIR/assets/bin/qwen3-tts/macos-arm64-metal}"

if [ ! -d "$TARGET_DIR" ]; then
    echo -e "${RED}Error: target directory does not exist: $TARGET_DIR${NC}"
    exit 1
fi

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Fixing qwen3-tts dylib rpath${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Target dir: $TARGET_DIR"
echo ""

fix_install_name() {
    local dylib="$1"
    local new_id="$2"
    local basename_dylib
    basename_dylib="$(basename "$dylib")"

    local current_id
    current_id=$(otool -D "$dylib" 2>/dev/null | tail -1)

    if [ "$current_id" = "$new_id" ]; then
        echo -e "  ${YELLOW}Skipping install_name (already correct): $basename_dylib${NC}"
        return
    fi

    echo "  Fixing install_name: $basename_dylib"
    echo "    $current_id -> $new_id"
    install_name_tool -id "$new_id" "$dylib"
}

fix_dependency() {
    local dylib="$1"
    local old_dep="$2"
    local new_dep="$3"
    local basename_dylib
    basename_dylib="$(basename "$dylib")"

    local deps
    deps=$(otool -L "$dylib" 2>/dev/null)

    if echo "$deps" | grep -qF "$old_dep"; then
        echo "  Fixing dependency ($basename_dylib): $(basename "$old_dep")"
        echo "    $old_dep -> $new_dep"
        install_name_tool -change "$old_dep" "$new_dep" "$dylib"
    fi
}

fix_all_homebrew_deps() {
    local dylib="$1"
    local basename_dylib
    basename_dylib="$(basename "$dylib")"

    local deps
    deps=$(otool -L "$dylib" 2>/dev/null | awk '{print $1}' | grep -E '^/opt/homebrew/' || true)

    for dep in $deps; do
        local dep_basename
        dep_basename="$(basename "$dep")"
        local new_dep="@loader_path/$dep_basename"
        echo "  Fixing dependency ($basename_dylib): $dep_basename"
        echo "    $dep -> $new_dep"
        install_name_tool -change "$dep" "$new_dep" "$dylib"
    done
}

echo -e "${YELLOW}Fixing OpenSSL dylib...${NC}"

if [ -f "$TARGET_DIR/libcrypto.3.dylib" ]; then
    fix_install_name "$TARGET_DIR/libcrypto.3.dylib" "@loader_path/libcrypto.3.dylib"
fi

if [ -f "$TARGET_DIR/libssl.3.dylib" ]; then
    fix_install_name "$TARGET_DIR/libssl.3.dylib" "@loader_path/libssl.3.dylib"
    fix_all_homebrew_deps "$TARGET_DIR/libssl.3.dylib"
fi

echo ""
echo -e "${YELLOW}Fixing Brotli dylib...${NC}"

if [ -f "$TARGET_DIR/libbrotlicommon.1.dylib" ]; then
    fix_install_name "$TARGET_DIR/libbrotlicommon.1.dylib" "@loader_path/libbrotlicommon.1.dylib"
fi

if [ -f "$TARGET_DIR/libbrotlidec.1.dylib" ]; then
    fix_install_name "$TARGET_DIR/libbrotlidec.1.dylib" "@loader_path/libbrotlidec.1.dylib"
    fix_all_homebrew_deps "$TARGET_DIR/libbrotlidec.1.dylib"
fi

if [ -f "$TARGET_DIR/libbrotlienc.1.dylib" ]; then
    fix_install_name "$TARGET_DIR/libbrotlienc.1.dylib" "@loader_path/libbrotlienc.1.dylib"
    fix_all_homebrew_deps "$TARGET_DIR/libbrotlienc.1.dylib"
fi

echo ""
echo -e "${YELLOW}Verifying the fix...${NC}"
echo ""

HAS_ERROR=false
for dylib in "$TARGET_DIR"/*.dylib; do
    [ -f "$dylib" ] || continue
    basename_dylib="$(basename "$dylib")"
    bad_deps=$(otool -L "$dylib" 2>/dev/null | awk '{print $1}' | grep -E '^/opt/homebrew/' || true)
    bad_id=$(otool -D "$dylib" 2>/dev/null | tail -1 | grep -E '^/opt/homebrew/' || true)

    if [ -n "$bad_deps" ] || [ -n "$bad_id" ]; then
        echo -e "${RED}  ✗ $basename_dylib still has hardcoded paths:${NC}"
        [ -n "$bad_id" ] && echo "    install_name: $bad_id"
        [ -n "$bad_deps" ] && echo "    deps: $bad_deps"
        HAS_ERROR=true
    else
        echo -e "${GREEN}  ✓ $basename_dylib${NC}"
    fi
done

echo ""
if [ "$HAS_ERROR" = true ]; then
    echo -e "${RED}Fix incomplete, check the errors above${NC}"
    exit 1
else
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}All dylib rpaths fixed!${NC}"
    echo -e "${GREEN}========================================${NC}"
fi
