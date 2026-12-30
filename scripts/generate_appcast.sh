#!/bin/bash
# generate_appcast.sh
# Generate the appcast.xml update manifest required by auto_updater
#
# Features:
#   1. Package the built macOS .app into a .zip
#   2. Sign the .zip with Ed25519 using the in-house updater CLI (agentos-updater)
#      (fully compatible with the Sparkle sign_update output format, signature algorithm and key, so old clients online can keep verifying)
#   3. Generate/update appcast.xml (Sparkle RSS 2.0 format, format unchanged)
#
# Prerequisites:
#   - build_macos.sh or flutter build macos --release has been run
#   - The Dart SDK is installed (shipped with Flutter), and flutter pub get has been run for this project
#   - SPARKLE_ED_PRIVATE_KEY is set in scripts/.env (the original Sparkle EdDSA private key, base64)
#     This script no longer reads/modifies the macOS Keychain, nor generates new keys;
#     the key pair must stay unchanged; public key = SUPublicEDKey in Info.plist
#
# Usage: ./scripts/generate_appcast.sh [--base-url <url>] [--notes <url>] [--description <text>]
#
# Example:
#   ./scripts/generate_appcast.sh \
#     --base-url https://releases.liteagent.cn/agentos-desktop \
#     --notes https://releases.liteagent.cn/agentos-desktop/release_notes.html

set -e

# ============================================================================
# Colors
# ============================================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }

# ============================================================================
# Global variables
# ============================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# Load .env (gets configuration such as SPARKLE_ED_PRIVATE_KEY)
ENV_FILE="${SCRIPT_DIR}/.env"
if [ -f "$ENV_FILE" ]; then
  source "$ENV_FILE"
fi

BASE_URL="https://download.agent-os.net/agentos/desktop/update/appcast/macos"
RELEASE_NOTES_URL=""
DESCRIPTION=""

# Read the version from pubspec.yaml
VERSION=$(grep -E '^version:' "$PROJECT_DIR/pubspec.yaml" | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"')
SHORT_VERSION="${VERSION%%+*}"

APP_BUNDLE="$PROJECT_DIR/build/macos/Build/Products/Release/AgentOS Desktop.app"
DIST_DIR="$PROJECT_DIR/dist/${SHORT_VERSION}"

# ============================================================================
# Argument parsing
# ============================================================================
while [ $# -gt 0 ]; do
  case "$1" in
    --base-url)
      BASE_URL="$2"
      shift 2
      ;;
    --notes)
      RELEASE_NOTES_URL="$2"
      shift 2
      ;;
    --description)
      DESCRIPTION="$2"
      shift 2
      ;;
    --help|-h)
      echo "Usage: $0 [options]"
      echo "  --base-url <url>      Base URL of the file service (default: $BASE_URL)"
      echo "  --notes <url>         Release notes page URL"
      echo "  --description <text>  Update description (HTML supported; extracted from CHANGELOG.md automatically if not specified)"
      exit 0
      ;;
    *)
      log_error "Unknown argument: $1"
      exit 1
      ;;
  esac
done

# ============================================================================
# Main flow
# ============================================================================
log_info "Version: ${BOLD}$SHORT_VERSION${NC}"
log_info "Base URL: $BASE_URL"
echo ""

# --- Step 1: package .zip ---
log_info "Step 1/3: Packaging .app -> .zip"

if [ ! -d "$APP_BUNDLE" ]; then
  log_error "Build output does not exist: $APP_BUNDLE"
  log_error "Run first: ./scripts/build_macos.sh or flutter build macos --release"
  exit 1
fi

APPCAST_MACOS_DIR="$DIST_DIR/update/appcast/macos"
mkdir -p "$APPCAST_MACOS_DIR"
ZIP_NAME="AgentOS-Desktop-${SHORT_VERSION}-macos.zip"
ZIP_PATH="$APPCAST_MACOS_DIR/$ZIP_NAME"

# ditto preserves macOS resource forks and signatures
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
ZIP_SIZE=$(stat -f%z "$ZIP_PATH")
log_success "Packaged: $ZIP_PATH ($ZIP_SIZE bytes)"

# --- Step 2: EdDSA signing ---
log_info "Step 2/3: Generating EdDSA signature"

if ! command -v dart >/dev/null 2>&1; then
  log_error "dart command not found, make sure the Flutter/Dart SDK is on PATH"
  exit 1
fi

if [ -z "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
  log_error "SPARKLE_ED_PRIVATE_KEY is not configured"
  log_error "Fill in the original Sparkle EdDSA private key (base64) in scripts/.env; the key pair must not be replaced"
  exit 1
fi

# The private key is passed only via stdin, to avoid appearing in process arguments/logs
set +e
SIGN_OUTPUT=$(cd "$PROJECT_DIR" && printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | dart run agentos_updater:agentos_update sign --ed-key-file - "$ZIP_PATH" 2>&1)
SIGN_STATUS=$?
set -e
echo "  $SIGN_OUTPUT"

if [ "$SIGN_STATUS" -ne 0 ]; then
  log_error "Signing failed (exit code: $SIGN_STATUS)"
  log_error "Check SPARKLE_ED_PRIVATE_KEY in scripts/.env"
  exit 1
fi

ED_SIGNATURE=$(echo "$SIGN_OUTPUT" | grep -o 'sparkle:edSignature="[^"]*"' | sed 's/sparkle:edSignature="//' | sed 's/"$//')

if [ -z "$ED_SIGNATURE" ]; then
  log_error "Cannot extract the EdDSA signature from the signing output"
  log_error "Updater CLI output: $SIGN_OUTPUT"
  exit 1
fi

log_success "EdDSA signature: $ED_SIGNATURE"

# Self-check: verify the freshly generated signature with the public key shipped in Info.plist, to prevent the private key from mismatching the public key online
PUBLIC_ED_KEY=$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$PROJECT_DIR/macos/Runner/Info.plist" 2>/dev/null || true)
if [ -z "$PUBLIC_ED_KEY" ]; then
  log_error "Cannot read SUPublicEDKey from Info.plist"
  exit 1
fi
if (cd "$PROJECT_DIR" && dart run agentos_updater:agentos_update verify "$ZIP_PATH" --ed-signature "$ED_SIGNATURE" --ed-public-key "$PUBLIC_ED_KEY" >/dev/null 2>&1); then
  log_success "Signature self-check passed (matches the Info.plist public key)"
else
  log_error "Signature self-check failed: SPARKLE_ED_PRIVATE_KEY does not match SUPublicEDKey in Info.plist"
  exit 1
fi

# --- Step 3: generate appcast.xml ---
log_info "Step 3/3: Generating appcast.xml"

PUB_DATE=$(date -R)
DOWNLOAD_URL="${BASE_URL}/${ZIP_NAME}"

RELEASE_NOTES_BLOCK=""
if [ -n "$RELEASE_NOTES_URL" ]; then
  RELEASE_NOTES_BLOCK="            <sparkle:releaseNotesLink>
                ${RELEASE_NOTES_URL}
            </sparkle:releaseNotesLink>"
fi

APPCAST_PATH="$APPCAST_MACOS_DIR/appcast.xml"

cat > "$APPCAST_PATH" << XMLEOF
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>AgentOS Desktop</title>
        <description>AgentOS Desktop Updates</description>
        <language>en</language>
        <item>
            <title>Version ${SHORT_VERSION}</title>
            <description><![CDATA[${DESCRIPTION:-}]]></description>
            <sparkle:version>${SHORT_VERSION}</sparkle:version>
            <sparkle:shortVersionString>${SHORT_VERSION}</sparkle:shortVersionString>
${RELEASE_NOTES_BLOCK}
            <pubDate>${PUB_DATE}</pubDate>
            <enclosure url="${DOWNLOAD_URL}"
                       sparkle:edSignature="${ED_SIGNATURE}"
                       sparkle:os="macos"
                       length="${ZIP_SIZE}"
                       type="application/octet-stream" />
        </item>
    </channel>
</rss>
XMLEOF

log_success "appcast.xml generated: $APPCAST_PATH"

# ============================================================================
# Hints for the following steps
# ============================================================================
echo ""
echo -e "${BOLD}Next steps:${NC}"
echo "1. Upload the files under dist/${SHORT_VERSION}/ to the file service:"
echo "   - $ZIP_PATH"
echo "   - $APPCAST_PATH"
echo ""
echo "2. Make sure appcast.xml is reachable at the following URL:"
echo "   ${BASE_URL}/appcast.xml"
echo ""
echo "3. Make sure the .zip can be downloaded from the following URL:"
echo "   ${DOWNLOAD_URL}"
echo ""
echo "To accumulate multiple versions, manually add more <item> entries in the <channel> of appcast.xml."
