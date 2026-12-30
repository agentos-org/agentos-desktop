#!/usr/bin/env bash
# build_ffmpeg.sh
# Build a minimal, LGPL-only FFmpeg for the bundled whisper-server.
#
# whisper-server (started with --convert) shells out to
#     ffmpeg -i <input> -y -ar 16000 -ac 1 -c:a pcm_s16le <output.wav>
# to turn whatever audio the user uploads into 16 kHz mono WAV. That is the only job of this ffmpeg, so the
# build keeps just the demuxers / decoders / filters needed for it and nothing else:
#   * no GPL / version3 / nonfree code and no external libraries (--disable-autodetect), so the result is plain
#     LGPL-2.1-or-later and can be redistributed with the application;
#   * no network stack, no devices, no ffplay / ffprobe, no video decoders or encoders.
# The source is an unmodified upstream release, pinned in scripts/bin/versions.env.
#
# Usage:
#   ./scripts/bin/build_ffmpeg.sh [--arch arm64|x86_64] [--out <dir>] [--work <dir>] [--jobs <n>] [--no-test] [--keep]
#
#   --arch   target architecture (default: the host architecture). Cross-building x86_64 on an arm64 Mac works,
#            but the self test is skipped because the binary cannot run there.
#   --out    directory that receives the ffmpeg binary (default: assets/bin/whisper/<platform dir>)
#   --work   build directory (default: <repo>/.cache/ffmpeg-build)
#   --jobs   parallel make jobs (default: number of CPUs)
#   --no-test  skip the self test
#   --keep   keep the extracted source and build tree
#
# Environment:
#   GITHUB_PROXY_PREFIX     prefix prepended to the GitHub archive URL (e.g. https://ghfast.top/) for networks where
#                           github.com is slow or blocked
#   FFMPEG_SOURCE_URL       full source archive URL (overrides the GitHub archive)
#   FFMPEG_SOURCE_SHA256    verify the archive with this SHA-256 instead of the git commit embedded in GitHub archives
#                           (needed when FFMPEG_SOURCE_URL points to a release tarball)
#   MACOSX_DEPLOYMENT_TARGET  minimum macOS version of the binary (default: 13.0)
#
# Windows: run it from an MSYS2 "MINGW64" shell with
#     pacman -S --needed make diffutils mingw-w64-x86_64-gcc
# The output is a statically linked ffmpeg.exe.
#
# Compatible with the macOS default bash 3.2.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=versions.env
source "$SCRIPT_DIR/versions.env"

ARCH=""
OUT_DIR=""
WORK_DIR="$PROJECT_DIR/.cache/ffmpeg-build"
JOBS=""
RUN_TEST=true
KEEP=false

while [ $# -gt 0 ]; do
  case "$1" in
    --arch)    ARCH="$2"; shift 2 ;;
    --out)     OUT_DIR="$2"; shift 2 ;;
    --work)    WORK_DIR="$2"; shift 2 ;;
    --jobs)    JOBS="$2"; shift 2 ;;
    --no-test) RUN_TEST=false; shift ;;
    --keep)    KEEP=true; shift ;;
    -h|--help) sed -n '2,36p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "[ERROR] Unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
done

log()  { echo "[ffmpeg] $*"; }
die()  { echo "[ffmpeg][ERROR] $*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Host / target detection
# ---------------------------------------------------------------------------
HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64|aarch64) HOST_ARCH=arm64 ;;
  x86_64|amd64)  HOST_ARCH=x86_64 ;;
esac
[ -n "$ARCH" ] || ARCH="$HOST_ARCH"

case "$(uname -s)" in
  Darwin)               TARGET_OS=macos ;;
  MINGW*|MSYS*|CYGWIN*) TARGET_OS=windows ;;
  Linux)                TARGET_OS=linux ;;
  *) die "Unsupported host OS: $(uname -s)" ;;
esac

EXE=""
[ "$TARGET_OS" = windows ] && EXE=".exe"

DEFAULT_OUT=false
if [ -z "$OUT_DIR" ]; then
  DEFAULT_OUT=true
  case "$TARGET_OS-$ARCH" in
    macos-arm64)    OUT_DIR="$PROJECT_DIR/assets/bin/whisper/macos-arm64-metal" ;;
    macos-x86_64)   OUT_DIR="$PROJECT_DIR/assets/bin/whisper/macos-x86_64" ;;
    windows-x86_64) OUT_DIR="$PROJECT_DIR/assets/bin/whisper/windows-x64" ;;
    *) die "No default output directory for $TARGET_OS-$ARCH, pass --out <dir>" ;;
  esac
fi

if [ -z "$JOBS" ]; then
  JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"
fi

for tool in curl tar make git; do
  command -v "$tool" >/dev/null 2>&1 || die "Required tool not found: $tool"
done

# ---------------------------------------------------------------------------
# Download and verify the source archive
# ---------------------------------------------------------------------------
CACHE_DIR="$PROJECT_DIR/.cache/ffmpeg-src"
mkdir -p "$CACHE_DIR"
ARCHIVE="$CACHE_DIR/ffmpeg-n${FFMPEG_VERSION}.tar.gz"
SOURCE_URL="${FFMPEG_SOURCE_URL:-${GITHUB_PROXY_PREFIX}https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n${FFMPEG_VERSION}.tar.gz}"

verify_archive() {
  [ -s "$ARCHIVE" ] || return 1
  gzip -t "$ARCHIVE" 2>/dev/null || return 1
  if [ -n "$FFMPEG_SOURCE_SHA256" ]; then
    local actual
    actual="$( (shasum -a 256 "$ARCHIVE" 2>/dev/null || sha256sum "$ARCHIVE") | awk '{print $1}')"
    [ "$actual" = "$FFMPEG_SOURCE_SHA256" ]
  else
    # GitHub archives carry the commit id of the tag in the tar header
    [ "$(gzip -dc "$ARCHIVE" | git get-tar-commit-id 2>/dev/null)" = "$FFMPEG_COMMIT" ]
  fi
}

if ! verify_archive; then
  log "Downloading FFmpeg n${FFMPEG_VERSION} from $SOURCE_URL"
  rm -f "$ARCHIVE"
  curl -fL --retry 3 --connect-timeout 20 -o "$ARCHIVE" "$SOURCE_URL" || die "Download failed"
  verify_archive || { rm -f "$ARCHIVE"; die "Source archive verification failed (expected commit $FFMPEG_COMMIT)"; }
fi
log "Source archive verified: $ARCHIVE"

SRC_DIR="$WORK_DIR/src"
BUILD_DIR="$WORK_DIR/build-$TARGET_OS-$ARCH"
rm -rf "$SRC_DIR" "$BUILD_DIR"
mkdir -p "$SRC_DIR" "$BUILD_DIR"
tar -xzf "$ARCHIVE" -C "$SRC_DIR" --strip-components=1

# The extracted source has no .git of its own. Stop git from finding the enclosing repository (this checkout),
# otherwise FFmpeg would stamp this repository's commit id into "ffmpeg -version" instead of the release version.
export GIT_CEILING_DIRECTORIES="$WORK_DIR"

# ---------------------------------------------------------------------------
# Configure
# ---------------------------------------------------------------------------
# Containers that carry speech / music / video-with-audio the user may upload (WeChat amr, browser webm/opus,
# phone m4a, mp3, wav, flac, ogg ...)
DEMUXERS="wav,w64,aiff,caf,au,mp3,flac,ogg,matroska,mov,aac,ac3,eac3,amr,asf,avi,mpegts,mpegps,flv,wv,tta,ape"
DECODERS="pcm_s8,pcm_u8,pcm_s16le,pcm_s16be,pcm_u16le,pcm_u16be,pcm_s24le,pcm_s24be,pcm_u24le,pcm_s32le,pcm_s32be,pcm_u32le,pcm_f32le,pcm_f32be,pcm_f64le,pcm_f64be,pcm_alaw,pcm_mulaw"
DECODERS="$DECODERS,adpcm_ima_wav,adpcm_ima_qt,adpcm_ms,adpcm_g722,adpcm_swf"
DECODERS="$DECODERS,mp1,mp1float,mp2,mp2float,mp3,mp3float,aac,aac_latm,ac3,eac3,flac,alac,opus,vorbis,wavpack,wmav1,wmav2,amrnb,amrwb,tta,ape"
PARSERS="aac,aac_latm,ac3,flac,mpegaudio,opus,vorbis,amr"
FILTERS="aresample,aformat,anull,atrim"

CONFIGURE_ARGS=(
  --disable-everything
  --disable-autodetect
  --disable-network
  --disable-debug
  --disable-doc
  --disable-ffplay
  --disable-ffprobe
  --disable-avdevice
  --disable-swscale
  --disable-stripping
  --enable-small
  --enable-protocol=file,pipe
  --enable-demuxer="$DEMUXERS"
  --enable-decoder="$DECODERS"
  --enable-parser="$PARSERS"
  --enable-filter="$FILTERS"
  --enable-muxer=wav
  --enable-encoder=pcm_s16le
)

CAN_RUN=true
case "$TARGET_OS" in
  macos)
    MIN_MACOS="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
    export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"
    CONFIGURE_ARGS+=(--extra-cflags="-mmacosx-version-min=$MIN_MACOS" --extra-ldflags="-mmacosx-version-min=$MIN_MACOS")
    if [ "$ARCH" != "$HOST_ARCH" ]; then
      CONFIGURE_ARGS+=(--enable-cross-compile --target-os=darwin --arch="$ARCH" --cc="clang -arch $ARCH")
      CAN_RUN=false
    fi
    # Standalone x86 assembly needs nasm; audio decoding does not need it
    [ "$ARCH" = x86_64 ] && CONFIGURE_ARGS+=(--disable-x86asm)
    ;;
  windows)
    CONFIGURE_ARGS+=(--target-os=mingw32 --arch=x86_64 --disable-x86asm --extra-ldflags="-static")
    ;;
  linux)
    CONFIGURE_ARGS+=(--disable-x86asm --extra-ldflags="-static")
    ;;
esac

log "Configuring FFmpeg n${FFMPEG_VERSION} for $TARGET_OS-$ARCH"
( cd "$BUILD_DIR" && "$SRC_DIR/configure" "${CONFIGURE_ARGS[@]}" ) || die "configure failed (see $BUILD_DIR/ffbuild/config.log)"

# Refuse to continue if the configuration is not LGPL-only
if grep -Eq '^(CONFIG_GPL|CONFIG_VERSION3|CONFIG_NONFREE)=yes|^#define CONFIG_(GPL|VERSION3|NONFREE) 1' "$BUILD_DIR/ffbuild/config.mak" "$BUILD_DIR/config.h" 2>/dev/null; then
  die "The configuration enabled GPL / version3 / nonfree code, refusing to build"
fi

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
log "Building with $JOBS jobs"
( cd "$BUILD_DIR" && make -j"$JOBS" "ffmpeg$EXE" ) || die "make failed"

mkdir -p "$OUT_DIR"
cp "$BUILD_DIR/ffmpeg$EXE" "$OUT_DIR/ffmpeg$EXE"
case "$TARGET_OS" in
  macos)   strip -x "$OUT_DIR/ffmpeg$EXE" ;;
  *)       strip "$OUT_DIR/ffmpeg$EXE" 2>/dev/null || true ;;
esac
chmod +x "$OUT_DIR/ffmpeg$EXE"

# The license text that must accompany the binary (LGPL-2.1, taken from the exact source that was built).
# With the default output layout one copy lives next to the platform directories (assets/bin/whisper/).
LICENSE_DIR="$OUT_DIR"
[ "$DEFAULT_OUT" = true ] && LICENSE_DIR="$PROJECT_DIR/assets/bin/whisper"
cp "$SRC_DIR/COPYING.LGPLv2.1" "$LICENSE_DIR/LICENSE-FFmpeg-LGPL-2.1.txt"

# ---------------------------------------------------------------------------
# Verify
# ---------------------------------------------------------------------------
if [ "$CAN_RUN" = true ]; then
  FF="$OUT_DIR/ffmpeg$EXE"
  VERSION_OUT="$("$FF" -hide_banner -version)"
  echo "$VERSION_OUT" | head -3
  if echo "$VERSION_OUT" | grep -Eq -- '--enable-(gpl|version3|nonfree)'; then
    die "Built binary reports a GPL / version3 / nonfree configuration"
  fi
  # The license text is line-wrapped, so join the lines before matching
  "$FF" -hide_banner -L | tr '\n' ' ' | grep -qi 'GNU Lesser General Public License' || die "Built binary does not report the LGPL license"

  if [ "$RUN_TEST" = true ]; then
    log "Self test: 8 kHz mono PCM -> 16 kHz mono WAV"
    TMP="$(mktemp -d)"
    le32() { printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' $(( $1 & 255 )) $(( ($1 >> 8) & 255 )) $(( ($1 >> 16) & 255 )) $(( ($1 >> 24) & 255 )))"; }
    le16() { printf "$(printf '\\x%02x\\x%02x' $(( $1 & 255 )) $(( ($1 >> 8) & 255 )))"; }
    {
      printf 'RIFF'; le32 $((36 + 8000)); printf 'WAVEfmt '; le32 16; le16 1; le16 1; le32 8000; le32 16000; le16 2; le16 16
      printf 'data'; le32 8000
      head -c 8000 /dev/zero
    } > "$TMP/in.wav"
    "$FF" -hide_banner -loglevel error -i "$TMP/in.wav" -y -ar 16000 -ac 1 -c:a pcm_s16le "$TMP/out.wav" || die "Self test: conversion failed"
    OUT_SIZE="$(wc -c < "$TMP/out.wav" | tr -d ' ')"
    rm -rf "$TMP"
    # 0.5 s at 16 kHz, 16-bit mono = 16000 bytes of samples + 44 bytes of header
    if [ "$OUT_SIZE" -lt 15500 ] || [ "$OUT_SIZE" -gt 16600 ]; then
      die "Self test: unexpected output size $OUT_SIZE bytes"
    fi
    log "Self test passed ($OUT_SIZE bytes)"
  fi
else
  log "Cross-built for $ARCH on a $HOST_ARCH host: skipping verification (the binary cannot run here)"
fi

SIZE="$(wc -c < "$OUT_DIR/ffmpeg$EXE" | tr -d ' ')"
SUM="$( (shasum -a 256 "$OUT_DIR/ffmpeg$EXE" 2>/dev/null || sha256sum "$OUT_DIR/ffmpeg$EXE") | awk '{print $1}')"
log "Output: $OUT_DIR/ffmpeg$EXE ($SIZE bytes)"
log "SHA-256: $SUM"
log "Configure flags: ${CONFIGURE_ARGS[*]}"

if [ "$KEEP" = false ]; then
  rm -rf "$SRC_DIR" "$BUILD_DIR"
fi
