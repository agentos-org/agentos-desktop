#!/bin/bash
# component_download.sh
# Functions for downloading prebuilt components from a release, guided by components.lock.
# Sourced by setup.sh; not meant to be run directly.
#
# Requires: PROJECT_DIR, SCRIPT_DIR, STAMP_DIR, PLATFORM (from the calling script) and python3.
# Respects GITHUB_PROXY_PREFIX for networks where github.com is slow or blocked.
# Respects GITEA_TOKEN for authenticated downloads from Gitea/Forgejo instances.
#
# Lock file selection:
#   - When AGENTOS_FORGE=gitea and components.local.lock exists, it is used.
#   - Otherwise components.lock is used (the committed GitHub version).
#
# Compatible with the macOS default bash 3.2.

# Source forge_config if not already loaded
if [ -z "${FORGE_TYPE:-}" ]; then
  # shellcheck source=forge_config.sh
  source "$SCRIPT_DIR/lib/forge_config.sh"
  load_forge_config
fi

_LOCK_FILE="$(resolve_lock_file)"

# ---------------------------------------------------------------------------
# lock_available: components.lock exists and its schemaVersion matches
# ---------------------------------------------------------------------------
lock_available() {
  [ -f "$_LOCK_FILE" ] || return 1
  local sv
  sv="$(python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    print(d.get("schemaVersion", 0))
except Exception:
    print(0)
' "$_LOCK_FILE" 2>/dev/null)"
  [ "$sv" = "1" ]
}

# ---------------------------------------------------------------------------
# lock_read <key> <field>: read a field from components.lock for the current platform
# ---------------------------------------------------------------------------
lock_read() {
  local key="$1" field="$2"
  python3 -c '
import json, sys
key, field, platform = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.load(open(sys.argv[4]))
entry = d.get("components", {}).get(key, {}).get(platform, {})
print(entry.get(field, ""))
' "$key" "$field" "${DOWNLOAD_PLATFORM:-$PLATFORM}" "$_LOCK_FILE" 2>/dev/null
}

# ---------------------------------------------------------------------------
# lock_read_top <field>: read a top-level field from components.lock
# ---------------------------------------------------------------------------
lock_read_top() {
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(d.get(sys.argv[2], ""))
' "$_LOCK_FILE" "$1" 2>/dev/null
}

# ---------------------------------------------------------------------------
# _detect_forge_base: return the forge base URL from forge_config (.env) or default to github.com
# ---------------------------------------------------------------------------
_FORGE_BASE_CACHE=""
_detect_forge_base() {
  if [ -n "$_FORGE_BASE_CACHE" ]; then echo "$_FORGE_BASE_CACHE"; return; fi
  # Use the forge config (populated by forge_config.sh / .env), default to github.com
  if [ -n "${FORGE_WEB_BASE:-}" ]; then
    _FORGE_BASE_CACHE="$FORGE_WEB_BASE"
  else
    _FORGE_BASE_CACHE="https://github.com"
  fi
  echo "$_FORGE_BASE_CACHE"
}

# ---------------------------------------------------------------------------
# lock_url <key>: construct the full download URL for a component
# ---------------------------------------------------------------------------
lock_url() {
  local key="$1"
  local repo tag file base
  repo="$(lock_read_top "repository")"
  file="$(lock_read "$key" "file")"
  base="$(_detect_forge_base)"
  [ -n "$file" ] || return 1
  # releaseTag may be a plain string (legacy) or a per-platform dict.
  tag="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
rt = d.get("releaseTag", "")
plat = sys.argv[2]
if isinstance(rt, dict):
    print(rt.get(plat, ""))
else:
    print(rt)
' "$_LOCK_FILE" "${DOWNLOAD_PLATFORM:-$PLATFORM}" 2>/dev/null)"
  [ -n "$tag" ] || return 1
  # GITHUB_PROXY_PREFIX is only applied to github.com URLs
  if [ "$base" = "https://github.com" ]; then
    echo "${GITHUB_PROXY_PREFIX:-}${base}/${repo}/releases/download/${tag}/${file}"
  else
    echo "${base}/${repo}/releases/download/${tag}/${file}"
  fi
}

# ---------------------------------------------------------------------------
# component_up_to_date <key>: check if the downloaded component matches the lock
#   Returns 0 (up to date, skip), 1 (needs download)
# ---------------------------------------------------------------------------
component_up_to_date() {
  local key="$1"
  local expected_digest stamp_file stamp_content

  expected_digest="$(lock_read "$key" "digest")"
  [ -n "$expected_digest" ] || return 1

  stamp_file="$STAMP_DIR/${key//\//-}.stamp"
  [ -f "$stamp_file" ] || return 1
  stamp_content="$(cat "$stamp_file" 2>/dev/null)"

  case "$stamp_content" in
    "download:$expected_digest") return 0 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# component_download <key> <dest_dir>
#   Download, verify and extract a component from the GitHub release.
#   dest_dir is the final location under assets/bin (e.g. assets/bin/agent_server).
# ---------------------------------------------------------------------------
component_download() {
  local key="$1" dest_dir="$2"
  local file digest size url tmp_file actual_digest

  file="$(lock_read "$key" "file")"
  digest="$(lock_read "$key" "digest")"
  size="$(lock_read "$key" "size")"
  url="$(lock_url "$key")"

  [ -n "$file" ] || { echo "[download] No entry for $key / ${DOWNLOAD_PLATFORM:-$PLATFORM} in components.lock" >&2; return 1; }
  [ -n "$url" ]  || { echo "[download] Cannot construct URL for $key" >&2; return 1; }

  echo "[download] $key: $file ($(( ${size:-0} / 1048576 )) MB)"

  tmp_file="${TMPDIR:-/tmp}/agentos-dl-$$-$(basename "$file")"
  trap 'rm -f "$tmp_file"' RETURN

  local curl_auth=()
  if [ "$(_detect_forge_base)" != "https://github.com" ] && [ -n "${GITEA_TOKEN:-}" ]; then
    curl_auth=(-H "Authorization: token $GITEA_TOKEN")
  fi
  if ! curl -fSL --retry 3 "${curl_auth[@]+"${curl_auth[@]}"}" -o "$tmp_file" "$url"; then
    echo "[download] Failed to download $url" >&2
    return 1
  fi

  # SHA-256 verification
  if [ -n "$digest" ]; then
    local expected_hex="${digest#sha256:}"
    if command -v shasum >/dev/null 2>&1; then
      actual_digest="$(shasum -a 256 "$tmp_file" | awk '{print $1}')"
    elif command -v sha256sum >/dev/null 2>&1; then
      actual_digest="$(sha256sum "$tmp_file" | awk '{print $1}')"
    else
      actual_digest="$(python3 -c "import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$tmp_file")"
    fi
    if [ "$actual_digest" != "$expected_hex" ]; then
      echo "[download] SHA-256 mismatch for $key: expected $expected_hex, got $actual_digest" >&2
      return 1
    fi
    echo "[download] SHA-256 verified: $actual_digest"
  fi

  # Extract
  case "$file" in
    *.tar.gz|*.tgz)
      mkdir -p "$dest_dir"
      # tar.gz archives are created with the component directory as the root entry;
      # strip it so the content lands directly in dest_dir
      tar xzf "$tmp_file" -C "$dest_dir" --strip-components=1
      ;;
    *.ots)
      # .ots files are placed directly into the platform subdirectory
      local platform_dir="$dest_dir/${DOWNLOAD_PLATFORM:-$PLATFORM}"
      mkdir -p "$platform_dir"
      cp "$tmp_file" "$platform_dir/server.ots"
      ;;
    *.zip)
      mkdir -p "$dest_dir"
      unzip -qo "$tmp_file" -d "$dest_dir"
      ;;
    *)
      echo "[download] Unknown archive format: $file" >&2
      return 1
      ;;
  esac

  # Write stamp
  local stamp_key="${key//\//-}"
  mkdir -p "$STAMP_DIR"
  echo "download:${digest}" > "$STAMP_DIR/${stamp_key}.stamp"

  echo "[download] $key installed to $dest_dir"
  return 0
}

# ---------------------------------------------------------------------------
# download_component_group <key>...
#   Download a list of components, skipping those that are up to date.
#   Returns 0 if all succeeded, 1 if any failed.
# ---------------------------------------------------------------------------
download_component_group() {
  local key failures=0
  for key in "$@"; do
    if component_up_to_date "$key"; then
      echo "[download] $key is up to date (skipping)"
      continue
    fi
    local dest
    case "$key" in
      opentool-server/*)
        local name="${key#opentool-server/}"
        dest="$PROJECT_DIR/assets/bin/opentool-server/$name"
        ;;
      *)
        dest="$PROJECT_DIR/assets/bin/$key"
        ;;
    esac
    if ! component_download "$key" "$dest"; then
      failures=$((failures + 1))
    fi
  done
  [ "$failures" -eq 0 ]
}
