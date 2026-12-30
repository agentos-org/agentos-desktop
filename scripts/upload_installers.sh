#!/bin/bash
# upload_installers.sh
# Upload macOS (.dmg) and/or Windows (.exe) installers to a formal release
# on the git forge (GitHub or Gitea). Designed to be run after build_macos.sh
# or a Windows build has produced the installer(s).
#
# Usage: ./scripts/upload_installers.sh [options]
#   --tag <name>          Release tag (default: v<version> from pubspec.yaml)
#   --dmg <path>          Path to the macOS DMG installer
#   --exe <path>          Path to the Windows EXE installer
#   --repo <owner/repo>   Target repository (default: inferred from git remote)
#   --token <token>       API token for Gitea (or set GITEA_TOKEN env var)
#   --dry-run             Show what would be uploaded without actually uploading
#   --create-release      Create the release if it does not exist (default: error when missing)
#   -h, --help            Show this help
#
# When --dmg / --exe are not specified, the script auto-detects the current
# platform and looks for the installer in dist/<version>/:
#   macOS:   dist/<version>/AgentOSDesktop_macOS_arm64_v<version>.dmg
#   Windows: dist/<version>/AgentOSDesktop_windows_x64_v<version>.exe
#
# Both --dmg and --exe can be specified together to upload both installers
# in a single invocation (e.g. when both files are available on the same machine).
#
# Examples:
#   # Auto-detect (run on macOS after build_macos.sh):
#   ./scripts/upload_installers.sh
#
#   # Specify both installers explicitly:
#   ./scripts/upload_installers.sh --dmg ~/builds/AgentOS.dmg --exe ~/builds/AgentOS.exe
#
#   # Upload to a specific tag with Gitea token:
#   ./scripts/upload_installers.sh --tag v1.0.0 --token ghp_xxx --dmg ./AgentOS.dmg
#
# Compatible with the macOS default bash 3.2.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR" || exit 1

# shellcheck source=lib/forge_config.sh
source "$SCRIPT_DIR/lib/forge_config.sh"

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
TAG=""
DMG_PATH=""
EXE_PATH=""
REPO=""
TOKEN=""
DRY_RUN=false
CREATE_RELEASE=false

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)      shift; TAG="$1" ;;
    --tag=*)    TAG="${1#--tag=}" ;;
    --dmg)      shift; DMG_PATH="$1" ;;
    --dmg=*)    DMG_PATH="${1#--dmg=}" ;;
    --exe)      shift; EXE_PATH="$1" ;;
    --exe=*)    EXE_PATH="${1#--exe=}" ;;
    --repo)     shift; REPO="$1" ;;
    --repo=*)   REPO="${1#--repo=}" ;;
    --token)    shift; TOKEN="$1" ;;
    --token=*)  TOKEN="${1#--token=}" ;;
    --dry-run)  DRY_RUN=true ;;
    --create-release) CREATE_RELEASE=true ;;
    -h|--help)
      sed -n '2,/^# Compatible/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "[ERROR] Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log()  { echo "[upload] $*"; }
warn() { echo "[upload][WARN] $*" >&2; }

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    python3 -c "import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$1"
  fi
}

file_size_human() {
  local bytes
  bytes=$(wc -c < "$1" | tr -d ' ')
  if [ "$bytes" -ge 1073741824 ]; then
    python3 -c "print(f'{$bytes / 1073741824:.2f} GB')"
  elif [ "$bytes" -ge 1048576 ]; then
    python3 -c "print(f'{$bytes / 1048576:.1f} MB')"
  else
    python3 -c "print(f'{$bytes / 1024:.1f} KB')"
  fi
}

file_size_bytes() {
  wc -c < "$1" | tr -d ' '
}

# ---------------------------------------------------------------------------
# Read version from pubspec.yaml
# ---------------------------------------------------------------------------
VERSION=$(grep -E '^version:' "$PROJECT_DIR/pubspec.yaml" | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"')
SHORT_VERSION="${VERSION%%+*}"

if [ -z "$SHORT_VERSION" ]; then
  echo "[ERROR] Cannot read version from pubspec.yaml" >&2
  exit 1
fi

# Default tag
if [ -z "$TAG" ]; then
  TAG="v${SHORT_VERSION}"
fi

# ---------------------------------------------------------------------------
# Auto-detect installer paths when not specified
# ---------------------------------------------------------------------------
DIST_DIR="$PROJECT_DIR/dist/${SHORT_VERSION}"

if [ -z "$DMG_PATH" ] && [ -z "$EXE_PATH" ]; then
  # No explicit paths: auto-detect based on current platform
  case "$(uname -s)" in
    Darwin)
      DMG_CANDIDATE="$DIST_DIR/AgentOSDesktop_macOS_arm64_v${SHORT_VERSION}.dmg"
      if [ -f "$DMG_CANDIDATE" ]; then
        DMG_PATH="$DMG_CANDIDATE"
        log "Auto-detected macOS DMG: $DMG_PATH"
      else
        echo "[ERROR] No macOS DMG found at: $DMG_CANDIDATE" >&2
        echo "        Build the installer first (./scripts/build_macos.sh) or specify --dmg <path>" >&2
        exit 1
      fi
      ;;
    MINGW*|MSYS*|CYGWIN*)
      EXE_CANDIDATE="$DIST_DIR/AgentOSDesktop_Windows_x64_v${SHORT_VERSION}.exe"
      if [ -f "$EXE_CANDIDATE" ]; then
        EXE_PATH="$EXE_CANDIDATE"
        log "Auto-detected Windows EXE: $EXE_PATH"
      else
        echo "[ERROR] No Windows EXE found at: $EXE_CANDIDATE" >&2
        echo "        Build the installer first or specify --exe <path>" >&2
        exit 1
      fi
      ;;
    *)
      echo "[ERROR] Cannot auto-detect platform; specify --dmg and/or --exe explicitly" >&2
      exit 1
      ;;
  esac
fi

# Validate that at least one file is specified and exists
UPLOAD_FILES=()
UPLOAD_LABELS=()

if [ -n "$DMG_PATH" ]; then
  if [ ! -f "$DMG_PATH" ]; then
    echo "[ERROR] DMG file does not exist: $DMG_PATH" >&2
    exit 1
  fi
  UPLOAD_FILES+=("$DMG_PATH")
  UPLOAD_LABELS+=("macOS DMG")
fi

if [ -n "$EXE_PATH" ]; then
  if [ ! -f "$EXE_PATH" ]; then
    echo "[ERROR] EXE file does not exist: $EXE_PATH" >&2
    exit 1
  fi
  UPLOAD_FILES+=("$EXE_PATH")
  UPLOAD_LABELS+=("Windows EXE")
fi

if [ ${#UPLOAD_FILES[@]} -eq 0 ]; then
  echo "[ERROR] No installer files to upload. Specify --dmg and/or --exe" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Detect repository and forge type (defaults to GitHub)
# ---------------------------------------------------------------------------
load_forge_config
REPO="$(resolve_installers_repo "$REPO")"
TOKEN="$(resolve_gitea_token "$TOKEN")"

# ---------------------------------------------------------------------------
# Print plan
# ---------------------------------------------------------------------------
echo ""
log "Forge:          $FORGE_TYPE ($FORGE_WEB_BASE)"
log "Repository:     $REPO"
log "Release tag:    $TAG"
log "Create release: $CREATE_RELEASE"
log "Dry run:        $DRY_RUN"
log "Files to upload:"
for i in "${!UPLOAD_FILES[@]}"; do
  local_file="${UPLOAD_FILES[$i]}"
  printf '  %-14s %s (%s, sha256:%s)\n' \
    "${UPLOAD_LABELS[$i]}" \
    "$(basename "$local_file")" \
    "$(file_size_human "$local_file")" \
    "$(sha256_file "$local_file")"
done
echo ""

# ---------------------------------------------------------------------------
# Check prerequisites
# ---------------------------------------------------------------------------
if [ "$DRY_RUN" = true ]; then
  log "Dry run: skipping upload"
  exit 0
fi

if [ "$FORGE_TYPE" = "github" ]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "[ERROR] gh CLI is required for uploading to GitHub. Install it from https://cli.github.com/" >&2
    exit 1
  fi
  if ! gh auth status >/dev/null 2>&1; then
    echo "[ERROR] gh CLI is not authenticated. Run: gh auth login" >&2
    exit 1
  fi
elif [ "$FORGE_TYPE" = "gitea" ]; then
  if [ -z "$TOKEN" ]; then
    echo "[ERROR] Gitea API token is required. Set GITEA_TOKEN env var or use --token <token>" >&2
    echo "        Create one at: ${FORGE_WEB_BASE}/user/settings/applications" >&2
    exit 1
  fi
  HTTP_CODE="$(curl -s -o /dev/null -w '%{http_code}' \
    -H "Authorization: token $TOKEN" \
    "${FORGE_API_BASE}/user")"
  if [ "$HTTP_CODE" != "200" ]; then
    echo "[ERROR] Gitea token verification failed (HTTP $HTTP_CODE). Check your token." >&2
    exit 1
  fi
fi

# ---------------------------------------------------------------------------
# Gitea API helpers
# ---------------------------------------------------------------------------
gitea_get_release_id() {
  local tag="$1"
  curl -s -H "Authorization: token $TOKEN" \
    "${FORGE_API_BASE}/repos/${REPO}/releases/tags/${tag}" \
    2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('id',''))" 2>/dev/null || echo ""
}

gitea_create_release() {
  local tag="$1"
  curl -s -X POST \
    -H "Authorization: token $TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"tag_name\":\"${tag}\",\"name\":\"AgentOS Desktop ${tag}\",\"body\":\"AgentOS Desktop ${tag} release installers.\\nUploaded: $(date -u +"%Y-%m-%dT%H:%M:%SZ")\"}" \
    "${FORGE_API_BASE}/repos/${REPO}/releases" \
    2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('id',''))" 2>/dev/null || echo ""
}

gitea_delete_asset() {
  local release_id="$1" asset_name="$2"
  local asset_id
  asset_id="$(curl -s -H "Authorization: token $TOKEN" \
    "${FORGE_API_BASE}/repos/${REPO}/releases/${release_id}/assets" \
    2>/dev/null | python3 -c "
import json,sys
assets=json.load(sys.stdin)
for a in assets:
    if a.get('name')=='${asset_name}':
        print(a['id']); break
" 2>/dev/null || echo "")"
  if [ -n "$asset_id" ]; then
    curl -s -X DELETE \
      -H "Authorization: token $TOKEN" \
      "${FORGE_API_BASE}/repos/${REPO}/releases/${release_id}/assets/${asset_id}" >/dev/null 2>&1
    log "Deleted existing asset: $asset_name"
  fi
}

gitea_upload_asset() {
  local release_id="$1" filepath="$2"
  local filename
  filename="$(basename "$filepath")"
  local http_code
  http_code="$(curl -s -o /dev/null -w '%{http_code}' \
    -X POST \
    -H "Authorization: token $TOKEN" \
    -F "attachment=@${filepath}" \
    "${FORGE_API_BASE}/repos/${REPO}/releases/${release_id}/assets?name=${filename}")"
  if [ "$http_code" != "201" ]; then
    warn "Upload of $filename returned HTTP $http_code"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Upload
# ---------------------------------------------------------------------------
if [ "$FORGE_TYPE" = "github" ]; then
  # ---- GitHub: use gh CLI ----
  if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    if [ "$CREATE_RELEASE" = true ]; then
      log "Release $TAG does not exist, creating..."
      gh release create "$TAG" --repo "$REPO" \
        --title "AgentOS Desktop $TAG" \
        --notes "AgentOS Desktop $TAG release installers.
Uploaded: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
      log "Release created"
    else
      echo "[ERROR] Release $TAG does not exist on $REPO." >&2
      echo "        Create it first, or use --create-release to create it automatically." >&2
      exit 1
    fi
  fi

  log "Uploading ${#UPLOAD_FILES[@]} installer(s) to release $TAG"
  for i in "${!UPLOAD_FILES[@]}"; do
    local_file="${UPLOAD_FILES[$i]}"
    log "  Uploading ${UPLOAD_LABELS[$i]}: $(basename "$local_file") ($(file_size_human "$local_file"))..."
    gh release upload "$TAG" "$local_file" --repo "$REPO" --clobber
    log "  Done: $(basename "$local_file")"
  done

elif [ "$FORGE_TYPE" = "gitea" ]; then
  # ---- Gitea: use curl + API ----
  RELEASE_ID="$(gitea_get_release_id "$TAG")"
  if [ -z "$RELEASE_ID" ]; then
    if [ "$CREATE_RELEASE" = true ]; then
      log "Release $TAG does not exist, creating..."
      RELEASE_ID="$(gitea_create_release "$TAG")"
      if [ -z "$RELEASE_ID" ]; then
        echo "[ERROR] Failed to create release $TAG on Gitea" >&2
        exit 1
      fi
      log "Release created (id=$RELEASE_ID)"
    else
      echo "[ERROR] Release $TAG does not exist on $REPO." >&2
      echo "        Create it first, or use --create-release to create it automatically." >&2
      exit 1
    fi
  else
    log "Release found (id=$RELEASE_ID)"
  fi

  log "Uploading ${#UPLOAD_FILES[@]} installer(s) to release $TAG"
  for i in "${!UPLOAD_FILES[@]}"; do
    local_file="${UPLOAD_FILES[$i]}"
    local_name="$(basename "$local_file")"
    log "  Uploading ${UPLOAD_LABELS[$i]}: $local_name ($(file_size_human "$local_file"))..."
    # Remove existing asset with the same name (clobber)
    gitea_delete_asset "$RELEASE_ID" "$local_name"
    if ! gitea_upload_asset "$RELEASE_ID" "$local_file"; then
      echo "[ERROR] Failed to upload $local_name" >&2
      exit 1
    fi
    log "  Done: $local_name"
  done
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
log "Upload completed successfully!"
echo "  Release: ${FORGE_WEB_BASE}/${REPO}/releases/tag/$TAG"
echo "  Uploaded:"
for i in "${!UPLOAD_FILES[@]}"; do
  local_file="${UPLOAD_FILES[$i]}"
  printf '    %-14s %-50s %s  sha256:%s\n' \
    "${UPLOAD_LABELS[$i]}" \
    "$(basename "$local_file")" \
    "$(file_size_bytes "$local_file") bytes" \
    "$(sha256_file "$local_file")"
done
echo ""
log "The installers are now available for download at:"
echo "  ${FORGE_WEB_BASE}/${REPO}/releases/tag/$TAG"
