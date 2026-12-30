#!/bin/bash
# post_pull_check.sh
# Lightweight check that runs after `git pull` (or the post-merge hook). It reports which
# components need to be re-setup, but does not automatically run setup or modify anything.
#
# Usage: bash scripts/post_pull_check.sh
#
# Compatible with the macOS default bash 3.2.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR" || exit 1

# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

STAMP_DIR="${AGENTOS_STAMP_DIR:-${PROJECT_DIR}/build/setup-stamps}"
NEEDS_SETUP=()

log()  { echo "[post-pull] $*"; }
warn() { echo "[post-pull][WARN] $*"; }

# ---------------------------------------------------------------------------
# Check: pubspec.yaml / pubspec.lock changed
# ---------------------------------------------------------------------------
check_pub() {
  local changed
  changed="$(git diff HEAD@{1}..HEAD --name-only -- pubspec.yaml pubspec.lock 2>/dev/null)" || return
  if [ -n "$changed" ]; then
    NEEDS_SETUP+=("--pub (pubspec.yaml or pubspec.lock changed)")
  fi
}

# ---------------------------------------------------------------------------
# Check: llama versions changed
# ---------------------------------------------------------------------------
check_bins() {
  local changed
  changed="$(git diff HEAD@{1}..HEAD --name-only -- scripts/bin/versions.env scripts/bin/llama.lock 2>/dev/null)" || return
  if [ -n "$changed" ]; then
    NEEDS_SETUP+=("--bins (llama.cpp version or checksum changed)")
  fi
}

# ---------------------------------------------------------------------------
# Check: components.lock changed (also remind about components.local.lock)
# ---------------------------------------------------------------------------
check_lock() {
  local changed
  changed="$(git diff HEAD@{1}..HEAD --name-only -- components.lock 2>/dev/null)" || return
  if [ -n "$changed" ]; then
    NEEDS_SETUP+=("setup (components.lock changed: component versions updated)")
    if [ -f "$PROJECT_DIR/components.local.lock" ]; then
      warn "components.local.lock exists; you may need to regenerate it for Gitea if the GitHub lock was updated"
    fi
  fi
}

# ---------------------------------------------------------------------------
# Check: submodule pins moved
# ---------------------------------------------------------------------------
check_submodule_pins() {
  local sm_entry sm_path pinned_now stamp_file stamp_content pin_sha
  while IFS= read -r -d '' sm_entry; do
    sm_path="${sm_entry#*$'\n'}"
    pin_sha="$(git ls-files -s -- "$sm_path" 2>/dev/null | awk '$1 == "160000" { print $2; exit }')"
    [ -n "$pin_sha" ] || continue

    local key=""
    case "$sm_path" in
      packages/liteagent_server_dart) key="agent_server" ;;
      packages/opentool-util-cli)     key="opentool-cli" ;;
      packages/opentool-util-daemon)  key="opentool-daemon" ;;
      packages/agentos-harness)       key="harness_server" ;;
      apps/*)                         key="bundled_apps" ;;
      packages/opentool-server-*)
        local name="${sm_path##*/}"
        name="${name#opentool-server-}"
        key="ots-$name"
        ;;
      *) continue ;;
    esac

    stamp_file="$STAMP_DIR/$key.stamp"
    [ -f "$stamp_file" ] || continue
    stamp_content="$(cat "$stamp_file" 2>/dev/null)"

    # Check if the pin commit appears in the stamp
    case "$stamp_content" in
      *"$pin_sha"*) ;;
      *) NEEDS_SETUP+=("$(basename "$sm_path") pin moved ($key)") ;;
    esac
  done < <(git config --null -f .gitmodules --get-regexp '^submodule\..*\.path$' 2>/dev/null)
}

# ---------------------------------------------------------------------------
# Run all checks
# ---------------------------------------------------------------------------
check_pub
check_bins
check_lock
check_submodule_pins

if [ ${#NEEDS_SETUP[@]} -eq 0 ]; then
  log "Everything looks up to date after pull."
  exit 0
fi

echo ""
log "The following may need re-setup after this pull:"
for item in "${NEEDS_SETUP[@]}"; do
  echo "  - $item"
done
echo ""
log "Run ./scripts/setup.sh to update (or ./scripts/setup.sh --build for source builds)."
echo ""
exit 0
