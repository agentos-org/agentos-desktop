#!/bin/bash
# copy_whisper_binaries.sh
# Copy the compiled whisper.cpp binaries to the project assets/bin directory
#
# Usage:
#   ./scripts/copy_whisper_binaries.sh <source_dir> <platform>
#
# Example:
#   ./scripts/copy_whisper_binaries.sh /path/to/whisper.cpp/build macos-arm64-metal

set -e

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
ASSETS_BIN_DIR="$PROJECT_DIR/assets/bin"

# Argument check
if [ $# -lt 2 ]; then
    echo -e "${RED}Error: missing arguments${NC}"
    echo ""
    echo "Usage: $0 <source_dir> <platform>"
    echo ""
    echo "Supported platforms:"
    echo "  macOS:"
    echo "    - macos-arm64-metal    (Apple Silicon + Metal)"
    echo "    - macos-x86_64         (Intel Mac)"
    echo ""
    echo "  Windows:"
    echo "    - windows-x86_64       (x64)"
    echo "    - windows-arm64        (ARM64)"
    echo ""
    echo "  Linux:"
    echo "    - linux-x86_64         (x64)"
    echo "    - linux-arm64          (ARM64)"
    echo ""
    echo "Examples:"
    echo "  $0 /path/to/whisper.cpp/build macos-arm64-metal"
    exit 1
fi

SOURCE_DIR="$1"
PLATFORM="$2"
TARGET_DIR="$ASSETS_BIN_DIR/whisper/$PLATFORM"

# Validate the source directory
if [ ! -d "$SOURCE_DIR" ]; then
    echo -e "${RED}Error: source directory does not exist: $SOURCE_DIR${NC}"
    exit 1
fi

# Determine the file list based on the platform
case "$PLATFORM" in
    macos-arm64-metal|macos-x86_64)
        BINARY="bin/whisper-server"
        LIBS=(
            "src/libwhisper.dylib"
            "ggml/src/libggml.dylib"
            "ggml/src/libggml-base.dylib"
            "ggml/src/libggml-cpu.dylib"
        )
        if [[ "$PLATFORM" == "macos-arm64-metal" ]]; then
            LIBS+=(
                "ggml/src/ggml-metal/libggml-metal.dylib"
                "ggml/src/ggml-blas/libggml-blas.dylib"
            )
            ASSETS=("bin/ggml-metal.metal")
        fi
        ;;
    windows-*)
        BINARY="bin/whisper-server.exe"
        LIBS=(
            "bin/whisper.dll"
            "bin/ggml.dll"
            "bin/ggml-base.dll"
            "bin/ggml-cpu.dll"
        )
        ASSETS=()
        ;;
    linux-*)
        BINARY="bin/whisper-server"
        LIBS=(
            "src/libwhisper.so"
            "ggml/src/libggml.so"
            "ggml/src/libggml-base.so"
            "ggml/src/libggml-cpu.so"
        )
        ASSETS=()
        ;;
    *)
        echo -e "${RED}Error: unsupported platform: $PLATFORM${NC}"
        exit 1
        ;;
esac

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Copying whisper.cpp binaries${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Source dir: $SOURCE_DIR"
echo "Target dir: $TARGET_DIR"
echo "Platform:   $PLATFORM"
echo ""

# Create the target directory
mkdir -p "$TARGET_DIR"

# Copy the main executable
echo -e "${YELLOW}Copying main program...${NC}"
if [ -f "$SOURCE_DIR/$BINARY" ]; then
    cp "$SOURCE_DIR/$BINARY" "$TARGET_DIR/$(basename "$BINARY")"
    chmod +x "$TARGET_DIR/$(basename "$BINARY")"
    echo "  ✓ $(basename "$BINARY")"
else
    echo -e "${RED}  ✗ $BINARY does not exist${NC}"
    exit 1
fi

# Copy the dynamic libraries
echo -e "${YELLOW}Copying dynamic libraries...${NC}"
for lib in "${LIBS[@]}"; do
    libname=$(basename "$lib")
    if [ -f "$SOURCE_DIR/$lib" ]; then
        cp "$SOURCE_DIR/$lib" "$TARGET_DIR/$libname"
        echo "  ✓ $libname"
    else
        # Try to find versioned files
        found=false
        for versioned in "$SOURCE_DIR"/$(dirname "$lib")/${libname%.*}*.${libname##*.}; do
            if [ -f "$versioned" ] && [ ! -L "$versioned" ]; then
                cp "$versioned" "$TARGET_DIR/$libname"
                echo "  ✓ $libname (from $(basename "$versioned"))"
                found=true
                break
            fi
        done
        if [ "$found" = false ]; then
            echo -e "${YELLOW}  ⚠ $libname not found (may be optional)${NC}"
        fi
    fi
done

# Copy resource files
if [ ${#ASSETS[@]} -gt 0 ]; then
    echo -e "${YELLOW}Copying resource files...${NC}"
    for asset in "${ASSETS[@]}"; do
        assetname=$(basename "$asset")
        if [ -f "$SOURCE_DIR/$asset" ]; then
            cp "$SOURCE_DIR/$asset" "$TARGET_DIR/$assetname"
            echo "  ✓ $assetname"
        else
            echo -e "${YELLOW}  ⚠ $assetname not found${NC}"
        fi
    done
fi

# macOS: fix rpath (remove hard-coded absolute paths)
if [[ "$PLATFORM" == macos-* ]]; then
    echo -e "${YELLOW}Fixing macOS rpath...${NC}"
    
    BINARY_NAME=$(basename "$BINARY")
    
    # Fix the main executable's rpath
    old_rpaths=$(otool -l "$TARGET_DIR/$BINARY_NAME" 2>/dev/null | grep -A2 "LC_RPATH" | grep "path " | awk '{print $2}' | grep -v "^@")
    for rpath in $old_rpaths; do
        echo "  [$BINARY_NAME] Removing: $rpath"
        install_name_tool -delete_rpath "$rpath" "$TARGET_DIR/$BINARY_NAME" 2>/dev/null || true
    done
    
    # Fix the rpath of all dylibs
    for lib in "$TARGET_DIR"/*.dylib; do
        libname=$(basename "$lib")
        old_rpaths=$(otool -l "$lib" 2>/dev/null | grep -A2 "LC_RPATH" | grep "path " | awk '{print $2}' | grep -v "^@")
        
        for rpath in $old_rpaths; do
            echo "  [$libname] Removing: $rpath"
            install_name_tool -delete_rpath "$rpath" "$lib" 2>/dev/null || true
        done
        
        # If the library has @rpath dependencies, add @loader_path
        has_rpath_deps=$(otool -L "$lib" 2>/dev/null | grep "@rpath" || true)
        if [ -n "$has_rpath_deps" ]; then
            has_loader_path=$(otool -l "$lib" 2>/dev/null | grep -A2 "LC_RPATH" | grep "@loader_path" || true)
            if [ -z "$has_loader_path" ]; then
                echo "  [$libname] Adding: @loader_path"
                install_name_tool -add_rpath "@loader_path" "$lib" 2>/dev/null || true
            fi
        fi
    done
    
    echo "  ✓ rpath fix completed"
    
    # Create versioned symlinks
    echo -e "${YELLOW}Creating version symlinks...${NC}"
    cd "$TARGET_DIR"
    for lib in *.dylib; do
        install_name=$(otool -D "$lib" 2>/dev/null | tail -1)
        linkname=$(basename "$install_name")
        
        # If the install_name carries a version number and the symlink does not exist
        if [[ "$linkname" == *.0.dylib ]] && [ ! -e "$linkname" ]; then
            ln -sf "$lib" "$linkname"
            echo "  ✓ $linkname -> $lib"
        fi
    done
    
    # Extra check: make sure every @rpath dependency has a corresponding symlink
    for lib in *.dylib whisper-server; do
        deps=$(otool -L "$lib" 2>/dev/null | grep "@rpath" | awk '{print $1}' | sed 's/@rpath\///')
        for dep in $deps; do
            if [ ! -e "$dep" ]; then
                # Try to create the symlink
                base=$(echo "$dep" | sed 's/\.[0-9]*\.dylib/.dylib/')
                if [ -f "$base" ]; then
                    ln -sf "$base" "$dep"
                    echo "  ✓ $dep -> $base"
                fi
            fi
        done
    done
    cd - > /dev/null
fi

# Show the result
echo ""
echo -e "${GREEN}Copy completed!${NC}"
echo ""
echo "Target directory contents:"
ls -lh "$TARGET_DIR"

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Done!${NC}"
echo -e "${GREEN}========================================${NC}"

