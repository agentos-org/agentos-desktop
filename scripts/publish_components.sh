#!/bin/bash
# publish_components.sh
# Package the built components from assets/bin, upload them as release assets
# and generate/update components.lock. Supports both GitHub (via gh CLI) and
# Gitea (via curl + API token).
#
# Usage: ./scripts/publish_components.sh [options]
#   --tag <name>        Release tag (default: components/v<YYYY-MM-DD>)
#   --dry-run           Package and compute digests, do not upload or modify components.lock
#   --platform <plat>   Only package the specified platform (default: auto-detect)
#   --repo <owner/repo> Target repository (default: inferred from git remote)
#   --token <token>     API token for Gitea (or set GITEA_TOKEN env var)
#   -h, --help          Show this help
#
# Compatible with the macOS default bash 3.2.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR" || exit 1

# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

# shellcheck source=lib/forge_config.sh
source "$SCRIPT_DIR/lib/forge_config.sh"

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
TAG=""
DRY_RUN=false
PLATFORM=""
REPO=""
TOKEN=""
ASSETS_BIN="$PROJECT_DIR/assets/bin"
PACK_DIR="$PROJECT_DIR/build/component-packages"
STAMP_DIR="${AGENTOS_STAMP_DIR:-${PROJECT_DIR}/build/setup-stamps}"

# Forge config is loaded after argument parsing

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --tag)      shift; TAG="$1" ;;
    --tag=*)    TAG="${1#--tag=}" ;;
    --dry-run)  DRY_RUN=true ;;
    --platform) shift; PLATFORM="$1" ;;
    --platform=*) PLATFORM="${1#--platform=}" ;;
    --repo)     shift; REPO="$1" ;;
    --repo=*)   REPO="${1#--repo=}" ;;
    --token)    shift; TOKEN="$1" ;;
    --token=*)  TOKEN="${1#--token=}" ;;
    -h|--help)
      sed -n '2,/^# Compatible/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "[ERROR] Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# Detect platform
# ---------------------------------------------------------------------------
if [ -z "$PLATFORM" ]; then
  case "$(uname -s)" in
    Darwin)
      case "$(uname -m)" in
        arm64) PLATFORM="darwin-arm64" ;;
        *)     PLATFORM="darwin-x64" ;;
      esac
      ;;
    MINGW*|MSYS*|CYGWIN*) PLATFORM="windows-x64" ;;
    *) echo "[ERROR] Cannot detect platform; use --platform" >&2; exit 1 ;;
  esac
fi

# ---------------------------------------------------------------------------
# Detect repository and forge type (defaults to GitHub)
# ---------------------------------------------------------------------------
load_forge_config
REPO="$(resolve_prebuilds_repo "$REPO")"
TOKEN="$(resolve_gitea_token "$TOKEN")"
LOCK_FILE="$(resolve_publish_lock_file)"

# ---------------------------------------------------------------------------
# Detect tag
# ---------------------------------------------------------------------------
if [ -z "$TAG" ]; then
  TAG="components-v$(date +%Y-%m-%d-%H%M%S)"
fi

echo "[publish] Forge:      $FORGE_TYPE ($FORGE_WEB_BASE)"
echo "[publish] Lock file:  $(basename "$LOCK_FILE")"
echo "[publish] Platform:   $PLATFORM"
echo "[publish] Repository: $REPO"
echo "[publish] Tag:        $TAG"
echo "[publish] Dry run:    $DRY_RUN"
echo ""

# ---------------------------------------------------------------------------
# Check prerequisites
# ---------------------------------------------------------------------------
if [ "$DRY_RUN" = false ]; then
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
    # Verify the token works
    HTTP_CODE="$(curl -s -o /dev/null -w '%{http_code}' \
      -H "Authorization: token $TOKEN" \
      "${FORGE_API_BASE}/user")"
    if [ "$HTTP_CODE" != "200" ]; then
      echo "[ERROR] Gitea token verification failed (HTTP $HTTP_CODE). Check your token." >&2
      exit 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log()  { echo "[publish] $*"; }
warn() { echo "[publish][WARN] $*" >&2; }

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    python3 -c "import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$1"
  fi
}

file_size() {
  wc -c < "$1" | tr -d ' '
}

# read_stamp <key>: read the stamp file content
read_stamp() {
  local file="$STAMP_DIR/$1.stamp"
  [ -f "$file" ] && cat "$file" 2>/dev/null || echo ""
}

# source_commit_from_stamp <stamp-content>: extract the first commit from a stamp
source_commit_from_stamp() {
  echo "$1" | head -1 | sed 's/.*@//'
}

# ---------------------------------------------------------------------------
# Gitea API helpers (used when FORGE_TYPE=gitea)
# ---------------------------------------------------------------------------

# gitea_get_release_id <tag>: returns release id or empty string
gitea_get_release_id() {
  local tag="$1"
  curl -s -H "Authorization: token $TOKEN" \
    "${FORGE_API_BASE}/repos/${REPO}/releases/tags/${tag}" \
    2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('id',''))" 2>/dev/null || echo ""
}

# gitea_create_release <tag>: creates release, prints release id
gitea_create_release() {
  local tag="$1"
  curl -s -X POST \
    -H "Authorization: token $TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"tag_name\":\"${tag}\",\"name\":\"Component prebuilds ${tag}\",\"body\":\"Prebuilt component archives for AgentOS Desktop.\\nPlatform: ${PLATFORM}\\nGenerated: $(date -u +"%Y-%m-%dT%H:%M:%SZ")\"}" \
    "${FORGE_API_BASE}/repos/${REPO}/releases" \
    2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('id',''))" 2>/dev/null || echo ""
}

# gitea_upload_asset <release_id> <filepath>: upload a file as release attachment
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

# gitea_delete_asset <release_id> <asset_name>: delete existing asset before re-upload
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
  fi
}

mkdir -p "$PACK_DIR"

# ---------------------------------------------------------------------------
# Package components
# ---------------------------------------------------------------------------
# Each entry: component_key dest_subdir is_ots
PACKAGES=()
PACKAGE_FILES=()
PACKAGE_KEYS=()
PACKAGE_DIGESTS=()
PACKAGE_SIZES=()
PACKAGE_COMMITS=()

package_tar() {
  local key="$1" src_dir="$2" stamp_key="$3"
  local filename="${key}-${PLATFORM}.tar.gz"
  local out="$PACK_DIR/$filename"

  if [ ! -d "$src_dir" ]; then
    warn "Skipping $key: $src_dir does not exist"
    return
  fi

  log "Packaging $key -> $filename"
  tar czf "$out" -C "$(dirname "$src_dir")" "$(basename "$src_dir")"

  local digest size commit stamp
  digest="$(sha256_file "$out")"
  size="$(file_size "$out")"
  stamp="$(read_stamp "$stamp_key")"
  commit="$(source_commit_from_stamp "$stamp")"

  PACKAGE_FILES+=("$out")
  PACKAGE_KEYS+=("$key")
  PACKAGE_DIGESTS+=("sha256:$digest")
  PACKAGE_SIZES+=("$size")
  PACKAGE_COMMITS+=("$commit")
}

package_ots() {
  local server_name="$1"
  local key="opentool-server/$server_name"
  local ots_file="$ASSETS_BIN/opentool-server/$server_name/$PLATFORM/server.ots"
  local filename="opentool-server-${server_name}-${PLATFORM}.ots"
  local out="$PACK_DIR/$filename"

  if [ ! -f "$ots_file" ]; then
    warn "Skipping $key: $ots_file does not exist"
    return
  fi

  log "Packaging $key -> $filename (copying .ots directly)"
  cp "$ots_file" "$out"

  local digest size commit stamp
  digest="$(sha256_file "$out")"
  size="$(file_size "$out")"
  stamp="$(read_stamp "ots-$server_name")"
  commit="$(source_commit_from_stamp "$stamp")"

  PACKAGE_FILES+=("$out")
  PACKAGE_KEYS+=("$key")
  PACKAGE_DIGESTS+=("sha256:$digest")
  PACKAGE_SIZES+=("$size")
  PACKAGE_COMMITS+=("$commit")
}

# package_app <app_id>: package a single bundled app as a tar.gz archive.
# The key in components.lock is "bundled_apps/<app_id>", and the archive filename
# uses a dash instead of a slash: "bundled_apps-<app_id>-<platform>.tar.gz".
package_app() {
  local app_id="$1"
  local key="bundled_apps/$app_id"
  local src_dir="$ASSETS_BIN/bundled_apps/$app_id"
  local filename="bundled_apps-${app_id}-${PLATFORM}.tar.gz"
  local out="$PACK_DIR/$filename"

  if [ ! -d "$src_dir" ]; then
    warn "Skipping $key: $src_dir does not exist"
    return
  fi

  log "Packaging $key -> $filename"
  tar czf "$out" -C "$(dirname "$src_dir")" "$(basename "$src_dir")"

  local digest size commit stamp
  digest="$(sha256_file "$out")"
  size="$(file_size "$out")"
  stamp="$(read_stamp "bundled_apps-$app_id")"
  commit="$(source_commit_from_stamp "$stamp")"

  PACKAGE_FILES+=("$out")
  PACKAGE_KEYS+=("$key")
  PACKAGE_DIGESTS+=("sha256:$digest")
  PACKAGE_SIZES+=("$size")
  PACKAGE_COMMITS+=("$commit")
}

# Dart-compiled components
package_tar "agent_server"    "$ASSETS_BIN/agent_server"    "agent_server"
package_tar "opentool-cli"    "$ASSETS_BIN/opentool-cli"    "opentool-cli"
package_tar "opentool-daemon" "$ASSETS_BIN/opentool-daemon" "opentool-daemon"
package_tar "harness_server"  "$ASSETS_BIN/harness_server"  "harness_server"
# Bundled apps (each app is packaged individually)
for app_id in agentos-chat harness fenn-files bret-browser cory-text agentos-pet; do
  package_app "$app_id"
done

# OpenTool servers (.ots files, not compressed further)
for name in file websearch markitdown crawler pty; do
  package_ots "$name"
done

# ---------------------------------------------------------------------------
# Generate / update components.lock
# ---------------------------------------------------------------------------
log "Generating components.lock"

python3 - "$LOCK_FILE" "$TAG" "$REPO" "$PLATFORM" "${#PACKAGE_KEYS[@]}" \
  "${PACKAGE_KEYS[@]}" \
  "${PACKAGE_DIGESTS[@]}" \
  "${PACKAGE_SIZES[@]}" \
  "${PACKAGE_COMMITS[@]}" \
  "${PACKAGE_FILES[@]}" <<'PYEOF'
import json, os, sys
from datetime import datetime, timezone

lock_file = sys.argv[1]
tag = sys.argv[2]
repo = sys.argv[3]
platform = sys.argv[4]
count = int(sys.argv[5])

keys    = sys.argv[6            : 6 + count]
digests = sys.argv[6 + count    : 6 + 2*count]
sizes   = sys.argv[6 + 2*count  : 6 + 3*count]
commits = sys.argv[6 + 3*count  : 6 + 4*count]
files   = sys.argv[6 + 4*count  : 6 + 5*count]

# Load existing lock or create new
lock = {
    "schemaVersion": 1,
    "releaseTag": {},
    "repository": repo,
    "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "components": {},
}
if os.path.isfile(lock_file):
    try:
        lock = json.load(open(lock_file))
    except Exception:
        pass

# Migrate releaseTag from a plain string to a per-platform dict so that
# publishing one platform does not overwrite the tag of another platform.
existing_tag = lock.get("releaseTag", "")
if isinstance(existing_tag, str):
    # First migration: preserve the old string for every platform that already
    # has at least one component entry, then switch to the dict format.
    old_tag = existing_tag
    lock["releaseTag"] = {}
    if old_tag:
        for comp in lock.get("components", {}).values():
            for plat in comp:
                if plat not in lock["releaseTag"]:
                    lock["releaseTag"][plat] = old_tag
lock["releaseTag"][platform] = tag

lock["repository"] = repo
lock.pop("forgeBaseUrl", None)
lock["generatedAt"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

for i in range(count):
    key = keys[i]
    if key not in lock.get("components", {}):
        lock.setdefault("components", {})[key] = {}
    lock["components"][key][platform] = {
        "file": os.path.basename(files[i]),
        "digest": digests[i],
        "size": int(sizes[i]),
        "sourceCommit": commits[i],
    }

with open(lock_file, "w") as f:
    json.dump(lock, f, indent=2, ensure_ascii=False)
    f.write("\n")

print(f"[publish] components.lock updated ({count} entries for {platform})")
PYEOF

# ---------------------------------------------------------------------------
# Upload
# ---------------------------------------------------------------------------
if [ "$DRY_RUN" = true ]; then
  log "Dry run: skipping upload and lock file update"
  log "Packaged files in $PACK_DIR:"
  for f in "${PACKAGE_FILES[@]}"; do
    echo "  $(basename "$f")  $(file_size "$f") bytes  sha256:$(sha256_file "$f")"
  done
  exit 0
fi

if [ "$FORGE_TYPE" = "github" ]; then
  # ---- GitHub: use gh CLI ----
  log "Creating release $TAG on $REPO (GitHub)"
  if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    gh release create "$TAG" --repo "$REPO" \
      --title "Component prebuilds $TAG" \
      --notes "Prebuilt component archives for AgentOS Desktop.
Platform: $PLATFORM
Generated: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  fi

  log "Uploading ${#PACKAGE_FILES[@]} assets"
  for f in "${PACKAGE_FILES[@]}"; do
    log "  Uploading $(basename "$f")..."
    gh release upload "$TAG" "$f" --repo "$REPO" --clobber
  done

elif [ "$FORGE_TYPE" = "gitea" ]; then
  # ---- Gitea: use curl + API ----
  log "Creating release $TAG on $REPO (Gitea)"
  RELEASE_ID="$(gitea_get_release_id "$TAG")"
  if [ -z "$RELEASE_ID" ]; then
    RELEASE_ID="$(gitea_create_release "$TAG")"
    if [ -z "$RELEASE_ID" ]; then
      echo "[ERROR] Failed to create release $TAG on Gitea" >&2
      exit 1
    fi
    log "Release created (id=$RELEASE_ID)"
  else
    log "Release already exists (id=$RELEASE_ID)"
  fi

  log "Uploading ${#PACKAGE_FILES[@]} assets"
  for f in "${PACKAGE_FILES[@]}"; do
    local_name="$(basename "$f")"
    log "  Uploading $local_name..."
    # Remove existing asset with the same name (clobber)
    gitea_delete_asset "$RELEASE_ID" "$local_name"
    if ! gitea_upload_asset "$RELEASE_ID" "$f"; then
      echo "[ERROR] Failed to upload $local_name" >&2
      exit 1
    fi
  done
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
log "Done. Summary:"
echo "  Release:    ${FORGE_WEB_BASE}/${REPO}/releases/tag/$TAG"
echo "  Lock file:  $LOCK_FILE"
echo "  Assets:"
for i in "${!PACKAGE_KEYS[@]}"; do
  printf '    %-30s %s  %s bytes\n' "${PACKAGE_KEYS[$i]}" "${PACKAGE_DIGESTS[$i]}" "${PACKAGE_SIZES[$i]}"
done
echo ""
LOCK_BASENAME="$(basename "$LOCK_FILE")"
if echo "$PLATFORM" | grep -q "^darwin"; then
  OTHER_PLATFORM="Windows to upload windows-x64"
else
  OTHER_PLATFORM="macOS to upload darwin-arm64"
fi
log "Next steps:"
echo "  1. Review and commit $LOCK_BASENAME"
echo "  2. Run the same script on $OTHER_PLATFORM assets"
