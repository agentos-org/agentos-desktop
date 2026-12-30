#!/bin/bash
# forge_config.sh
# Shared forge configuration loader for all publish/upload/download scripts.
#
# Determines the forge type (github or gitea), base URL, repository names,
# API token and the correct components lock file path.
#
# Configuration priority (highest to lowest):
#   1. CLI arguments (--repo, --token) passed by the calling script
#   2. Environment variables (AGENTOS_FORGE, AGENTOS_FORGE_URL, etc.)
#   3. scripts/.env file
#   4. Hardcoded defaults (GitHub / agentos-org)
#
# Usage (from a script that has already defined SCRIPT_DIR and PROJECT_DIR):
#   source "$SCRIPT_DIR/lib/forge_config.sh"
#   load_forge_config          # populates FORGE_TYPE, FORGE_WEB_BASE, etc.
#   LOCK_FILE="$(resolve_lock_file)"
#
# Compatible with the macOS default bash 3.2.

# ---------------------------------------------------------------------------
# GitHub defaults (used when no override is configured)
# ---------------------------------------------------------------------------
_DEFAULT_FORGE_TYPE="github"
_DEFAULT_FORGE_WEB_BASE="https://github.com"
_DEFAULT_PREBUILDS_REPO="agentos-org/agentos-desktop"
_DEFAULT_INSTALLERS_REPO="agentos-org/agentos-desktop"

# ---------------------------------------------------------------------------
# _load_env_file: source scripts/.env if it exists (only the AGENTOS_FORGE*
# and GITEA_TOKEN variables are used here; other variables are left alone).
# ---------------------------------------------------------------------------
_forge_env_loaded=""
_load_env_file() {
  [ -n "$_forge_env_loaded" ] && return
  _forge_env_loaded=1

  # Clear any residual forge env vars from previous runs in this session
  # so that commenting out .env entries actually takes effect.
  unset AGENTOS_FORGE
  unset AGENTOS_FORGE_URL
  unset AGENTOS_FORGE_REPO
  unset AGENTOS_FORGE_PREBUILDS_REPO
  unset GITEA_TOKEN

  local env_file="${SCRIPT_DIR}/.env"
  if [ -f "$env_file" ]; then
    # Only import the variables we care about (avoid overwriting caller's vars)
    local line key val
    while IFS= read -r line || [ -n "$line" ]; do
      # Skip comments and blank lines
      case "$line" in
        '#'*|'') continue ;;
      esac
      key="${line%%=*}"
      val="${line#*=}"
      # Strip surrounding quotes
      val="${val%\"}" ; val="${val#\"}"
      val="${val%\'}" ; val="${val#\'}"
      case "$key" in
        AGENTOS_FORGE)               [ -z "${AGENTOS_FORGE:-}" ]               && export AGENTOS_FORGE="$val" ;;
        AGENTOS_FORGE_URL)           [ -z "${AGENTOS_FORGE_URL:-}" ]           && export AGENTOS_FORGE_URL="$val" ;;
        AGENTOS_FORGE_REPO)          [ -z "${AGENTOS_FORGE_REPO:-}" ]          && export AGENTOS_FORGE_REPO="$val" ;;
        AGENTOS_FORGE_PREBUILDS_REPO) [ -z "${AGENTOS_FORGE_PREBUILDS_REPO:-}" ] && export AGENTOS_FORGE_PREBUILDS_REPO="$val" ;;
        GITEA_TOKEN)                 [ -z "${GITEA_TOKEN:-}" ]                 && export GITEA_TOKEN="$val" ;;
      esac
    done < "$env_file"
  fi
}

# ---------------------------------------------------------------------------
# load_forge_config: populate FORGE_TYPE, FORGE_WEB_BASE, FORGE_API_BASE
# ---------------------------------------------------------------------------
load_forge_config() {
  _load_env_file

  local forge="${AGENTOS_FORGE:-}"
  case "$forge" in
    gitea|Gitea|GITEA)
      FORGE_TYPE="gitea"
      FORGE_WEB_BASE="${AGENTOS_FORGE_URL:-}"
      if [ -z "$FORGE_WEB_BASE" ]; then
        echo "[forge] ERROR: AGENTOS_FORGE=gitea but AGENTOS_FORGE_URL is not set" >&2
        exit 1
      fi
      FORGE_API_BASE="${FORGE_WEB_BASE}/api/v1"
      ;;
    *)
      FORGE_TYPE="$_DEFAULT_FORGE_TYPE"
      FORGE_WEB_BASE="$_DEFAULT_FORGE_WEB_BASE"
      FORGE_API_BASE=""
      ;;
  esac
}

# ---------------------------------------------------------------------------
# resolve_prebuilds_repo [cli_override]: return the repo for publish_components
# ---------------------------------------------------------------------------
resolve_prebuilds_repo() {
  local cli_override="${1:-}"
  if [ -n "$cli_override" ]; then echo "$cli_override"; return; fi
  _load_env_file
  local env_repo="${AGENTOS_FORGE_PREBUILDS_REPO:-}"
  if [ -n "$env_repo" ]; then echo "$env_repo"; return; fi
  if [ "$FORGE_TYPE" = "github" ]; then
    echo "$_DEFAULT_PREBUILDS_REPO"
  else
    echo "$_DEFAULT_PREBUILDS_REPO"
  fi
}

# ---------------------------------------------------------------------------
# resolve_installers_repo [cli_override]: return the repo for upload_installers
# ---------------------------------------------------------------------------
resolve_installers_repo() {
  local cli_override="${1:-}"
  if [ -n "$cli_override" ]; then echo "$cli_override"; return; fi
  _load_env_file
  local env_repo="${AGENTOS_FORGE_REPO:-}"
  if [ -n "$env_repo" ]; then echo "$env_repo"; return; fi
  if [ "$FORGE_TYPE" = "github" ]; then
    echo "$_DEFAULT_INSTALLERS_REPO"
  else
    echo "$_DEFAULT_INSTALLERS_REPO"
  fi
}

# ---------------------------------------------------------------------------
# resolve_gitea_token [cli_override]: return the Gitea API token
# ---------------------------------------------------------------------------
resolve_gitea_token() {
  local cli_override="${1:-}"
  if [ -n "$cli_override" ]; then echo "$cli_override"; return; fi
  _load_env_file
  echo "${GITEA_TOKEN:-}"
}

# ---------------------------------------------------------------------------
# resolve_lock_file: return the path to the correct components lock file
#   - Gitea mode:  components.local.lock (fall back to components.lock)
#   - GitHub mode: components.lock
# ---------------------------------------------------------------------------
resolve_lock_file() {
  local local_lock="${PROJECT_DIR}/components.local.lock"
  local main_lock="${PROJECT_DIR}/components.lock"
  if [ "$FORGE_TYPE" = "gitea" ] && [ -f "$local_lock" ]; then
    echo "$local_lock"
  else
    echo "$main_lock"
  fi
}

# ---------------------------------------------------------------------------
# resolve_publish_lock_file: return the lock file path for publish_components
#   - Gitea mode:  always components.local.lock
#   - GitHub mode: always components.lock
# ---------------------------------------------------------------------------
resolve_publish_lock_file() {
  if [ "$FORGE_TYPE" = "gitea" ]; then
    echo "${PROJECT_DIR}/components.local.lock"
  else
    echo "${PROJECT_DIR}/components.lock"
  fi
}
