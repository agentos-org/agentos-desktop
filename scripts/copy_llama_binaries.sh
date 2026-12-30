#!/bin/bash
# copy_llama_binaries.sh
# Copy the compiled llama.cpp binaries to the project assets/bin directory
#
# Usage:
#   ./scripts/copy_llama_binaries.sh <source_dir> <platform>
#
# Example:
#   ./scripts/copy_llama_binaries.sh /path/to/llama.cpp/build/bin macos-arm64-metal
#   ./scripts/copy_llama_binaries.sh /path/to/llama.cpp/build/bin windows-x86_64-avx2
#   ./scripts/copy_llama_binaries.sh /path/to/llama.cpp/build/bin linux-x86_64-avx2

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
    echo "    - windows-x86_64-avx2  (modern CPU, AVX2)"
    echo "    - windows-x86_64-avx   (older CPU, AVX)"
    echo "    - windows-x86_64-sse   (minimum compatibility, SSE4.2)"
    echo "    - windows-arm64        (ARM64)"
    echo ""
    echo "  Linux:"
    echo "    - linux-x86_64-avx2    (modern CPU, AVX2)"
    echo "    - linux-x86_64-avx     (older CPU, AVX)"
    echo "    - linux-x86_64-sse     (minimum compatibility, SSE4.2)"
    echo "    - linux-arm64     (ARM64 + NEON)"
    echo ""
    echo "Examples:"
    echo "  $0 /path/to/llama.cpp/build/bin macos-arm64-metal"
    exit 1
fi

SOURCE_DIR="$1"
PLATFORM="$2"
TARGET_DIR="$ASSETS_BIN_DIR/llama/$PLATFORM"

# Validate the source directory
if [ ! -d "$SOURCE_DIR" ]; then
    echo -e "${RED}Error: source directory does not exist: $SOURCE_DIR${NC}"
    exit 1
fi

# Determine the file list based on the platform
case "$PLATFORM" in
    macos-arm64-metal|macos-x86_64)
        BINARY="llama-server"
        LIBS=(
            "libllama.*.dylib:libllama.dylib"
            "libggml.*.dylib:libggml.dylib"
            "libggml-base.*.dylib:libggml-base.dylib"
            "libggml-cpu.*.dylib:libggml-cpu.dylib"
            "libmtmd.*.dylib:libmtmd.dylib"
        )
        if [[ "$PLATFORM" == "macos-arm64-metal" ]]; then
            LIBS+=(
                "libggml-metal.*.dylib:libggml-metal.dylib"
                "libggml-blas.*.dylib:libggml-blas.dylib"
            )
            ASSETS=("ggml-metal.metal")
        fi
        ;;
    windows-*)
        BINARY="llama-server.exe"
        LIBS=(
            "llama.dll:llama.dll"
            "ggml.dll:ggml.dll"
            "ggml-base.dll:ggml-base.dll"
            "ggml-cpu.dll:ggml-cpu.dll"
        )
        if [[ "$PLATFORM" == *"cuda"* ]]; then
            LIBS+=("ggml-cuda.dll:ggml-cuda.dll")
        fi
        ASSETS=()
        ;;
    linux-*)
        BINARY="llama-server"
        LIBS=(
            "libllama.so*:libllama.so"
            "libggml.so*:libggml.so"
            "libggml-base.so*:libggml-base.so"
            "libggml-cpu.so*:libggml-cpu.so"
        )
        ASSETS=()
        ;;
    *)
        echo -e "${RED}Error: unsupported platform: $PLATFORM${NC}"
        exit 1
        ;;
esac

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Copying llama.cpp binaries${NC}"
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
    cp "$SOURCE_DIR/$BINARY" "$TARGET_DIR/$BINARY"
    chmod +x "$TARGET_DIR/$BINARY"
    echo "  ✓ $BINARY"
else
    echo -e "${RED}  ✗ $BINARY does not exist${NC}"
    exit 1
fi

# Copy the dynamic libraries
echo -e "${YELLOW}Copying dynamic libraries...${NC}"
for lib_spec in "${LIBS[@]}"; do
    IFS=':' read -r pattern target <<< "$lib_spec"
    
    # Find matching files (the actual versioned files, not symlinks)
    found=false
    for file in "$SOURCE_DIR"/$pattern; do
        if [ -f "$file" ] && [ ! -L "$file" ]; then
            cp "$file" "$TARGET_DIR/$target"
            echo "  ✓ $target (from $(basename "$file"))"
            found=true
            break
        fi
    done
    
    # If no actual file is found, try copying the file the symlink points to
    if [ "$found" = false ]; then
        for file in "$SOURCE_DIR"/$pattern; do
            if [ -L "$file" ]; then
                real_file=$(readlink -f "$file" 2>/dev/null || readlink "$file")
                if [ -f "$real_file" ]; then
                    cp "$real_file" "$TARGET_DIR/$target"
                    echo "  ✓ $target (from $(basename "$real_file"))"
                    found=true
                    break
                fi
            fi
        done
    fi
    
    if [ "$found" = false ]; then
        echo -e "${YELLOW}  ⚠ $target not found (may be optional)${NC}"
    fi
done

# Copy resource files
if [ ${#ASSETS[@]} -gt 0 ]; then
    echo -e "${YELLOW}Copying resource files...${NC}"
    for asset in "${ASSETS[@]}"; do
        if [ -f "$SOURCE_DIR/$asset" ]; then
            cp "$SOURCE_DIR/$asset" "$TARGET_DIR/$asset"
            echo "  ✓ $asset"
        else
            echo -e "${YELLOW}  ⚠ $asset not found${NC}"
        fi
    done
fi

# macOS: fix rpath and create versioned symlinks
if [[ "$PLATFORM" == macos-* ]]; then
    echo -e "${YELLOW}Fixing macOS rpath...${NC}"
    
    # Get all hard-coded rpaths
    old_rpaths=$(otool -l "$TARGET_DIR/$BINARY" 2>/dev/null | grep -A2 "LC_RPATH" | grep "path " | awk '{print $2}' | grep -v "^@")
    
    # Remove all hard-coded absolute paths
    for rpath in $old_rpaths; do
        echo "  Removing hardcoded path: $rpath"
        install_name_tool -delete_rpath "$rpath" "$TARGET_DIR/$BINARY" 2>/dev/null || true
    done
    
    # Check whether @executable_path already exists
    has_exec_path=$(otool -l "$TARGET_DIR/$BINARY" 2>/dev/null | grep -A2 "LC_RPATH" | grep "@executable_path" || true)
    if [ -z "$has_exec_path" ]; then
        echo "  Adding relative path: @executable_path"
        install_name_tool -add_rpath "@executable_path" "$TARGET_DIR/$BINARY" 2>/dev/null || true
    fi
    
    # Verify the changes
    echo "  Current rpath:"
    otool -l "$TARGET_DIR/$BINARY" 2>/dev/null | grep -A2 "LC_RPATH" | grep "path " | awk '{print "    " $2}'
    echo "  ✓ rpath fix completed"
    
    # Create versioned symlinks (dylibs carry version numbers, such as libxxx.0.dylib)
    echo -e "${YELLOW}Creating version symlinks...${NC}"
    cd "$TARGET_DIR"
    for lib in *.dylib; do
        # Get the library's install_name
        install_name=$(otool -D "$lib" 2>/dev/null | tail -1)
        basename=$(basename "$install_name")
        
        # If the install_name carries a version number and the symlink does not exist, create it
        if [[ "$basename" == *.0.dylib ]] && [ ! -e "$basename" ]; then
            ln -sf "$lib" "$basename"
            echo "  ✓ $basename -> $lib"
        fi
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

