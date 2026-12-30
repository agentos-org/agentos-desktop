#!/bin/bash
# build_opentool_servers.sh
# Build the built-in OpenTool servers (file, websearch, markitdown, crawler, pty) into self-contained .ots packages and
# install them as assets/bin/opentool-server/<name>/darwin-arm64/server.ots. macOS Apple Silicon only
# (Windows: scripts/build_opentool_servers.ps1).
#
# This automates scripts/build_opentool_server.md. For every server it:
#   1. resolves the source checkout (git submodule packages/opentool-server-<name>, or a sibling directory);
#   2. prepares what the build needs (SearXNG link, Recoll sources, ../opentool-python, a suitable Python interpreter);
#   3. runs `opentool server build` through the opentool daemon, exports the .ots and moves it into assets/bin.
# It finishes by regenerating assets/bin/opentool-server/manifest.darwin-arm64.json and verifying it.
#
# Every server is built independently: a failure is reported at the end and does not stop the others, so the script can simply
# be re-run after a failure. A server is built when
#   - its server.ots is missing, or
#   - the tag inside it differs from the version in assets/bin/opentool-server/<name>/server.json (that version is what the
#     server is built and registered as; manifest.<platform>.json declares no per-server version), or
#   - the submodule commits it was built from (build/setup-stamps) differ from the ones this repository pins now, or
#   - --force is given.
# Otherwise it is skipped. When server.json and the version declared by the server's own sources (pyproject.toml / package.json)
# differ, a prominent warning is printed (the build goes on with server.json's version).
#
# Prerequisites (checked per server, a missing one fails only that server):
#   - assets/bin/opentool-cli and opentool-daemon (built by scripts/build_assets.sh / scripts/setup.sh / scripts/build_macos.sh)
#   - Python 3.12.1+ with venv (python.org universal2 build preferred, see build_opentool_server.md) for file / websearch /
#     markitdown / crawler; Node.js + npm for pty; Homebrew + git for the file server (Recoll native build)
#   - network access: PyPI, npm, Playwright CDN (crawler's Chromium), framagit.org (Recoll), GitLab
#
# Usage: ./scripts/build_opentool_servers.sh [--only file,websearch,...] [--force] [--keep-registered] [--keep-daemon]
#
# Environment:
#   OPENTOOL_PYTHON         Python interpreter to build the Python servers with (default: picked automatically)
#   OPENTOOL_BUILD_HOME     override the daemon's isolated HOME (default: build/opentool-home)
#   OPENTOOL_BUNDLE_VERSION version written to the builtin manifest (default 0.5.3, as build_assets.sh / build_macos.sh)
#   AGENTOS_SRC_MODE        auto | submodule | sibling, see scripts/lib/src_layout.sh
#
# Compatible with the macOS default bash 3.2. Deliberately no `set -e`: failures are handled per server.

set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PARENT_DIR="$(dirname "$PROJECT_DIR")"
ASSETS_BIN="$PROJECT_DIR/assets/bin"
PLATFORM="darwin-arm64"
SERVER_ROOT="$ASSETS_BIN/opentool-server"
CLI="$ASSETS_BIN/opentool-cli/$PLATFORM/opentool"
DAEMON="$ASSETS_BIN/opentool-daemon/$PLATFORM/opentoold"
DAEMON_URL="http://127.0.0.1:19627/opentool-daemon"
BUNDLE_VERSION="${OPENTOOL_BUNDLE_VERSION:-0.5.3}"
LOG_DIR="$PROJECT_DIR/build/opentool-servers"
# The Desktop registry can contain protected servers with the same name and tag.
OPENTOOL_BUILD_HOME="${OPENTOOL_BUILD_HOME:-$PROJECT_DIR/build/opentool-home}"
MIN_OTS_BYTES=1048576   # a server.ots below 1 MiB is a stub, not a real build

# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

ALL_SERVERS="file websearch markitdown crawler pty"
SERVERS="$ALL_SERVERS"
FORCE=false
KEEP_REGISTERED=false
KEEP_DAEMON=false

BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; NC='\033[0m'
log_info()    { echo -e "${BLUE}[ots]${NC} $*"; }
log_warn()    { echo -e "${YELLOW}[ots][WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ots][ERROR]${NC} $*" >&2; }
log_success() { echo -e "${GREEN}[ots][OK]${NC} $*"; }

usage() {
  sed -n '2,/^# Compatible/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --only)             SERVERS="$(echo "${2:-}" | tr ',' ' ')"; shift ;;
    --only=*)           SERVERS="$(echo "${1#--only=}" | tr ',' ' ')" ;;
    --force)            FORCE=true ;;
    --keep-registered)  KEEP_REGISTERED=true ;;
    --keep-daemon)      KEEP_DAEMON=true ;;
    -h|--help)          usage; exit 0 ;;
    *) log_error "Unknown option: $1"; usage >&2; exit 2 ;;
  esac
  shift
done

for name in $SERVERS; do
  case " $ALL_SERVERS " in
    *" $name "*) ;;
    *) log_error "Unknown server '$name' (available: $ALL_SERVERS)"; exit 2 ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
  log_error "This script builds the darwin-arm64 packages and needs macOS on Apple Silicon (Windows: build_opentool_servers.ps1)."
  exit 2
fi

OK_LIST=""
SKIP_LIST=""
FAIL_LIST=""
VERSION_WARNINGS=""    # servers whose server.json version differs from the version their sources declare (warned, not fatal)
UNSTAMPED=""           # skipped servers without a build stamp: a moved source pin cannot be noticed for them
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agentos-ots.XXXXXX")"
DAEMON_PID=""          # pid of the daemon this script started ("" when none was started by this run)
DAEMON_ENV_KEY=""      # interpreter and optional source metadata of this daemon
DAEMON_BLOCKED=false   # set once a daemon this script does not own occupies the port: nothing more can be built
DAEMON_PID_FILE="$LOG_DIR/daemon.pid"   # pid of the daemon started by the latest run (tells a leftover from a foreign daemon)

cleanup() {
  if [ -n "$DAEMON_PID" ] && [ "$KEEP_DAEMON" = false ]; then
    kill "$DAEMON_PID" 2>/dev/null
    wait "$DAEMON_PID" 2>/dev/null
    rm -f "$DAEMON_PID_FILE"
  fi
  # undo what the builds rewrote in tracked files of the submodules (e.g. opentool-python/__pycache__/*.pyc, package-lock.json)
  restore_build_side_effects
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

record_ok()   { OK_LIST="$OK_LIST $1"; }
record_skip() { SKIP_LIST="$SKIP_LIST $1"; }
record_fail() { FAIL_LIST="${FAIL_LIST}  - $1: $2"$'\n'; log_error "$1: $2"; }

# ---------------------------------------------------------------------------
# Python selection
# ---------------------------------------------------------------------------
# py_venv_ok <python>: a venv created the way the servers' build_binary.py does (EnvBuilder defaults: the interpreter is
# COPIED, not symlinked) can run. python-build-standalone builds (uv, ...) cannot: their binary needs
# @executable_path/../lib/libpython3.x.dylib and dies with SIGABRT inside the venv. The verdict is cached per interpreter.
py_venv_ok() {
  local key tmp rc
  key="$WORK_DIR/venv-$(printf '%s' "$1" | cksum | awk '{print $1}')"
  [ -f "$key.ok" ] && return 0
  [ -f "$key.bad" ] && return 1
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/agentos-venvcheck.XXXXXX")" || return 1
  "$1" -c 'import sys, venv; venv.EnvBuilder(with_pip=False, clear=True).create(sys.argv[1])' "$tmp/v" >/dev/null 2>&1 &&
    "$tmp/v/bin/python" -c 'import ssl' >/dev/null 2>&1
  rc=$?
  rm -rf "$tmp"
  if [ "$rc" -eq 0 ]; then : >"$key.ok"; else : >"$key.bad"; fi
  return "$rc"
}

# py_meets <python> <min-version>: runs, has venv + ensurepip, is at least <min-version> (e.g. 3.12.1) and builds a usable venv
py_meets() {
  "$1" -c '
import sys
need = tuple(int(p) for p in sys.argv[1].split("."))
import venv, ensurepip
raise SystemExit(0 if sys.version_info[:3] >= need else 1)' "$2" >/dev/null 2>&1 || return 1
  py_venv_ok "$1"
}

py_version() { "$1" -c 'import platform; print(platform.python_version())' 2>/dev/null; }

is_python_org() { case "$1" in /Library/Frameworks/Python.framework/*) return 0 ;; esac; return 1; }
is_homebrew_py() { case "$1" in /opt/homebrew/*|*/Cellar/*|/usr/local/opt/*|/home/linuxbrew/*) return 0 ;; esac; return 1; }

# python_candidates: every interpreter worth trying, python.org framework builds first
python_candidates() {
  local v c
  for v in 3.14 3.13 3.12 3.11 3.10; do
    [ -x "/Library/Frameworks/Python.framework/Versions/$v/bin/python3" ] && echo "/Library/Frameworks/Python.framework/Versions/$v/bin/python3"
  done
  # every match on PATH (not only the first), then the usual per-user install locations (uv, pipx, pyenv ...)
  for c in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
    type -aP "$c" 2>/dev/null
  done
  for c in "$HOME/.local/bin/python3.14" "$HOME/.local/bin/python3.13" "$HOME/.local/bin/python3.12" \
           /opt/homebrew/bin/python3.14 /opt/homebrew/bin/python3.13 /opt/homebrew/bin/python3.12 /usr/local/bin/python3.12; do
    [ -x "$c" ] && echo "$c"
  done
}

# pick_python <strict>: print the interpreter to build with, best first:
#   1. python.org build >= 3.12.1   2. other non-Homebrew build >= 3.12.1   3. python.org build >= 3.10 (not when <strict>)
#   4. Homebrew build >= 3.12.1
# <strict>=true (crawler) never accepts a python older than 3.12.1: its CPython bug breaks scipy inside PyInstaller bundles.
pick_python() {
  local strict="$1" pass c
  if [ -n "${OPENTOOL_PYTHON:-}" ]; then
    if py_meets "$OPENTOOL_PYTHON" 3.10.0; then echo "$OPENTOOL_PYTHON"; return 0; fi
    return 1
  fi
  for pass in 1 2 3 4; do
    for c in $(python_candidates); do
      case "$pass" in
        1) is_python_org "$c" && py_meets "$c" 3.12.1 && { echo "$c"; return 0; } ;;
        2) ! is_python_org "$c" && ! is_homebrew_py "$c" && py_meets "$c" 3.12.1 && { echo "$c"; return 0; } ;;
        3) [ "$strict" = false ] && is_python_org "$c" && py_meets "$c" 3.10.0 && { echo "$c"; return 0; } ;;
        4) is_homebrew_py "$c" && py_meets "$c" 3.12.1 && { echo "$c"; return 0; } ;;
      esac
    done
  done
  return 1
}

# python_note <python>: print a warning when <python> is not the ideal build interpreter (nothing when it is)
python_note() {
  local py="$1" ver
  ver="$(py_version "$py")"
  if is_python_org "$py"; then
    py_meets "$py" 3.12.1 || echo "python.org $ver is older than 3.12.1 (CPython bug): acceptable for this server, not for crawler"
  elif is_homebrew_py "$py"; then
    echo "Homebrew Python $ver ($py): its binaries target the newest macOS only (see build_opentool_server.md); install python.org Python 3.13 for portable packages"
  else
    echo "Python $ver ($py) is not a python.org universal2 build: the package runs on this macOS version or newer, but may not on older ones"
  fi
}

# ---------------------------------------------------------------------------
# Daemon
# ---------------------------------------------------------------------------
daemon_up() {
  local code
  code="$(curl -s -m 3 -o /dev/null -w '%{http_code}' "$DAEMON_URL" 2>/dev/null)"
  [ -n "$code" ] && [ "$code" != "000" ]
}

stop_own_daemon() {
  if [ -n "$DAEMON_PID" ]; then
    kill "$DAEMON_PID" 2>/dev/null
    wait "$DAEMON_PID" 2>/dev/null
    rm -f "$DAEMON_PID_FILE"
    DAEMON_PID=""
    DAEMON_ENV_KEY=""
    sleep 1
  fi
}

# pid of the process listening on the daemon port ("" when unknown)
daemon_listener_pid() {
  lsof -nP -iTCP:19627 -sTCP:LISTEN -t 2>/dev/null | head -n 1
}

# release_running_daemon: something already answers on the daemon port. A daemon left over by an earlier run of this script
# (--keep-daemon, interrupted run) is stopped so it can be restarted with the right PATH. Anything else - typically the
# installed AgentOS Desktop app - is NOT touched and not used: its PATH is unknown (builds fail with "python: command not
# found") and the builds would register / remove servers in its live registry.
release_running_daemon() {
  local lp waited=0 cmd
  lp="$(daemon_listener_pid)"
  if [ -n "$lp" ] && [ -f "$DAEMON_PID_FILE" ] && [ "$(cat "$DAEMON_PID_FILE" 2>/dev/null)" = "$lp" ] &&
     ps -o command= -p "$lp" 2>/dev/null | grep -qF "$DAEMON"; then
    log_info "Stopping the opentool daemon left over from an earlier run (pid $lp)..."
    kill "$lp" 2>/dev/null
    while daemon_up && [ "$waited" -lt 20 ]; do
      sleep 1
      waited=$((waited + 1))
    done
    rm -f "$DAEMON_PID_FILE"
    if daemon_up; then
      log_error "The leftover opentool daemon (pid $lp) did not stop; stop it manually (kill $lp) and re-run."
      return 1
    fi
    return 0
  fi

  cmd="$(ps -o command= -p "${lp:-0}" 2>/dev/null | cut -c1-160)"
  log_error "Port 19627 is already served by an opentool daemon that this script did not start${lp:+ (pid $lp: ${cmd:-unknown})}."
  log_error "It is not reused: its PATH decides which Python/Node the builds see, and the builds would change the server registry of that daemon."
  log_error "Quit AgentOS Desktop (or stop that daemon), then re-run: ./scripts/build_opentool_servers.sh"
  return 1
}

# ensure_daemon <python-or-empty> <searxng-repository-or-empty>
# The daemon runs the Opentoolfile commands with its own environment, so it is (re)started per interpreter with a PATH whose
# python / python3 point at the chosen one. Only a daemon started by this script is used (see release_running_daemon).
ensure_daemon() {
  local py="${1:-}" searxng_repository="${2:-}" key waited=0 shim
  local envargs=()
  key="${py:-none}:$searxng_repository"
  [ "$DAEMON_BLOCKED" = true ] && return 1
  if [ -n "$DAEMON_PID" ] && kill -0 "$DAEMON_PID" 2>/dev/null && daemon_up && [ "$DAEMON_ENV_KEY" = "$key" ]; then
    return 0
  fi
  stop_own_daemon

  if daemon_up; then
    release_running_daemon || { DAEMON_BLOCKED=true; return 1; }
  fi

  shim="$WORK_DIR/shim-$(echo "$key" | cksum | awk '{print $1}')"
  mkdir -p "$shim" "$LOG_DIR"
  envargs=("PATH=$shim:$PATH" "HOMEBREW_NO_AUTO_UPDATE=1")
  if [ -n "$py" ]; then
    ln -sf "$py" "$shim/python"
    ln -sf "$py" "$shim/python3"
    envargs+=("PYTHON=$py")
  fi
  if [ -n "$searxng_repository" ]; then
    # SearXNG accepts explicit metadata when its pinned checkout has no Git upstream.
    envargs+=("GITHUB_REPOSITORY=$searxng_repository" "GITHUB_REF_NAME=master")
  fi
  if [ -n "${OPENTOOL_BUILD_HOME:-}" ]; then
    mkdir -p "$OPENTOOL_BUILD_HOME"
    envargs+=("HOME=$OPENTOOL_BUILD_HOME")
  fi

  log_info "Starting the opentool daemon${OPENTOOL_BUILD_HOME:+ (data dir: $OPENTOOL_BUILD_HOME/.opentool)}..."
  env "${envargs[@]}" nohup "$DAEMON" >"$LOG_DIR/daemon.log" 2>&1 </dev/null &
  DAEMON_PID=$!
  DAEMON_ENV_KEY="$key"
  echo "$DAEMON_PID" >"$DAEMON_PID_FILE"

  # the very first launch of a freshly built binary can take a while (macOS verifies it)
  while [ "$waited" -lt 120 ]; do
    if daemon_up; then return 0; fi
    if ! kill -0 "$DAEMON_PID" 2>/dev/null; then
      log_error "The opentool daemon exited right after starting. Log: $LOG_DIR/daemon.log"
      tail -n 20 "$LOG_DIR/daemon.log" >&2
      DAEMON_PID=""
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  log_error "The opentool daemon did not answer on $DAEMON_URL within 120s. Log: $LOG_DIR/daemon.log"
  stop_own_daemon
  return 1
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
# The version of a server is read with ots_declared_version (scripts/lib/src_layout.sh) from
# assets/bin/opentool-server/<name>/server.json; it becomes the --tag of the build and the tag inside the exported server.ots.

# rebuild_reason <name> <state>: why ots_state asked for a rebuild
rebuild_reason() {
  case "$2" in
    tag-mismatch) echo "the built server.ots is tagged $(ots_built_version "$SERVER_ROOT/$1/$PLATFORM/server.ots") but server.json declares $(ots_declared_version "$1")" ;;
    stale)        echo "the pinned sources changed since it was built ($(ots_source_paths "$1"))" ;;
    *)            echo "no server.ots" ;;
  esac
}

# warn_source_version <name> <server.json version> <source dir>: the sources declare another version than server.json
warn_source_version() {
  local name="$1" tag="$2" src="$3" sv
  sv="$(ots_source_version "$src")"
  { [ -n "$sv" ] && [ "$sv" != "$tag" ]; } || return 0
  VERSION_WARNINGS="${VERSION_WARNINGS}  - $name: server.json declares $tag, the sources declare $sv ($src)"$'\n'
  log_warn "!!!! VERSION MISMATCH in $name: server.json declares ${BOLD}$tag${NC}, the server's own sources declare ${BOLD}$sv${NC}"
  log_warn "!!!! The build goes on and the package is built and registered as $tag (server.json decides); make the two agree"
}

ots_ready() { [ -f "$1" ] && [ "$(stat -f%z "$1" 2>/dev/null || echo 0)" -gt "$MIN_OTS_BYTES" ]; }

# remove_registered <server-name> <tag>: drop earlier registrations of the same name:tag so the build does not collide with them
remove_registered() {
  local sname="$1" tag="$2" id
  "$CLI" server ls --json 2>/dev/null | python3 -c '
import json, sys
name, tag = sys.argv[1], sys.argv[2]
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for s in data.get("servers", []):
    if s.get("name") == name and s.get("version") == tag:
        print(s.get("id", ""))' "$sname" "$tag" | while IFS= read -r id; do
    [ -n "$id" ] && "$CLI" server rm "$id" >/dev/null 2>&1
  done
  return 0
}

# ensure_opentool_python_sibling <server-dir>: file / markitdown / crawler / websearch install ../opentool-python in editable mode.
# opentool-python is cloned on demand from scripts/pins/opentool-python.pin (not a submodule).
ensure_opentool_python_sibling() {
  local server_dir="$1" want python_src
  want="$(cd "$server_dir/.." 2>/dev/null && pwd)/opentool-python"
  [ -e "$want" ] && return 0
  ensure_opentool_python_sources || { log_warn "Failed to fetch opentool-python sources"; return 0; }
  python_src="$(resolve_src_dir opentool-python)"
  if [ -d "$python_src" ] && [ -e "$python_src/pyproject.toml" ]; then
    ln -s "$python_src" "$want" && return 0
  fi
  log_warn "opentool-python is not available next to $(basename "$server_dir")"
  return 0
}

# ensure_recoll_sources <file-server-dir>
# vendor/recoll is a gitlink of the file server repository without a .gitmodules entry, so git never fetches it. Clone the
# revision pinned in vendor/recoll-source.json (what build_opentool_server.md Step 0.6 does by hand).
ensure_recoll_sources() {
  local server_dir="$1" dest="$1/vendor/recoll" meta="$1/vendor/recoll-source.json" url rev
  [ -f "$dest/src/meson.build" ] && return 0
  [ -f "$meta" ] || { log_error "Missing $meta"; return 1; }
  url="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["repository"])' "$meta")" || return 1
  rev="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["revision"])' "$meta")" || return 1
  log_info "Fetching Recoll sources ($rev) from $url ..."
  if [ -d "$dest" ] && [ -n "$(ls -A "$dest" 2>/dev/null)" ] && [ ! -d "$dest/.git" ]; then
    log_error "$dest exists, is not empty and has no Recoll sources; remove it and re-run"
    return 1
  fi
  mkdir -p "$dest"
  if [ ! -d "$dest/.git" ]; then
    git -C "$dest" init -q && git -C "$dest" remote add origin "$url" || return 1
  fi
  if ! git -C "$dest" fetch -q --depth 1 origin "$rev" 2>/dev/null; then
    log_warn "The server does not serve single commits; fetching the full Recoll history (slower)"
    git -C "$dest" fetch -q origin || return 1
  fi
  git -C "$dest" checkout -q --detach "$rev" || return 1
  [ -f "$dest/src/meson.build" ]
}

# ---------------------------------------------------------------------------
# Build one server
# ---------------------------------------------------------------------------
build_server() {
  local name="$1" sname="opentool-server-$1" src dest tag py="" strict=false log exported rc note searxng_repository=""
  local dest_dir="$SERVER_ROOT/$name/$PLATFORM"
  dest="$dest_dir/server.ots"
  log="$LOG_DIR/$name.log"

  if [ "$FORCE" = false ] && [ "$(ots_state "$name")" = ok ]; then
    log_info "$name: server.ots already present ($(du -h "$dest" | awk '{print $1}'), tag $(ots_declared_version "$name")), skipping (use --force to rebuild)"
    record_skip "$name"
    return 0
  fi

  if [ "$DAEMON_BLOCKED" = true ]; then
    record_fail "$name" "not built: the opentool daemon port is occupied by a daemon this script does not own (see the error above)"
    return 1
  fi

  tag="$(ots_declared_version "$name")" || { record_fail "$name" "cannot read the version from $SERVER_ROOT/$name/server.json"; return 1; }
  src="$(resolve_src_dir "$sname")"
  if [ ! -f "$src/Opentoolfile.macos" ]; then
    record_fail "$name" "no sources at $src (needs Opentoolfile.macos). $(src_dir_hint "$sname")"
    return 1
  fi

  log_info "${BOLD}=== $name $tag ===${NC}  (sources: $src)"
  warn_source_version "$name" "$tag" "$src"
  mkdir -p "$LOG_DIR"
  track_build_side_effects "$src"

  # per-server preparation
  case "$name" in
    file|markitdown|crawler|websearch)
      [ "$name" = crawler ] && strict=true
      py="$(pick_python "$strict")" || { record_fail "$name" "no suitable Python found (need 3.12.1+ with venv; install python.org Python 3.13 or set OPENTOOL_PYTHON)"; return 1; }
      note="$(python_note "$py")"
      [ -n "$note" ] && log_warn "$name: $note"
      log_info "$name: Python $(py_version "$py") ($py)"
      ensure_opentool_python_sibling "$src"
      track_build_side_effects "$(resolve_src_dir opentool-python)"
      exclude_untracked_in_repo "$(resolve_src_dir opentool-python)" "__pycache__/" "*.egg-info/"
      ;;
    pty)
      if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
        record_fail "$name" "Node.js and npm are required (https://nodejs.org)"
        return 1
      fi
      if otool -L "$(command -v node)" 2>/dev/null | grep -qE '/opt/homebrew|/usr/local/(opt|Cellar)'; then
        log_warn "$name: $(command -v node) is a Homebrew node linked against Homebrew libraries; the package will not run on machines without them. Prefer the official nodejs.org build."
      fi
      exclude_untracked_in_repo "$src" "/build/"
      ;;
  esac
  case "$name" in
    websearch)
      ensure_websearch_searxng_sources || { record_fail "$name" "failed to fetch SearXNG sources into libs/searxng"; return 1; }
      if [ ! -f "$src/libs/searxng/requirements.txt" ]; then
        record_fail "$name" "libs/searxng is missing (ensure_websearch_searxng_sources did not produce a valid checkout)"
        return 1
      fi
      case "$(git -C "$src/libs/searxng" config --get remote.origin.url 2>/dev/null)" in
        https://github.com/searxng/searxng|https://github.com/searxng/searxng.git|git@github.com:searxng/searxng.git)
          searxng_repository="searxng/searxng" ;;
      esac
      exclude_untracked_in_repo "$src" "/libs/"
      ;;
    file)
      if ! command -v brew >/dev/null 2>&1; then
        log_warn "file: Homebrew was not found; tool/build_standalone.sh needs it to install xapian, libxslt, libxml2, ..."
      elif ! brew --prefix xapian >/dev/null 2>&1; then
        # an old Homebrew aborts on a macOS version it does not know; tool/build_standalone.sh would die on its first brew call
        record_fail "$name" "Homebrew does not work on this macOS ($(brew --prefix xapian 2>&1 | head -n 1 | sed -E "s/^[^ ]*:[0-9]+:in '[^']*': //" | cut -c1-110)); update it (brew update) and re-run"
        return 1
      fi
      ensure_recoll_sources "$src" || { record_fail "$name" "could not fetch the Recoll sources"; return 1; }
      exclude_untracked_in_repo "$src" "/libs/"
      ;;
  esac

  ensure_daemon "$py" "$searxng_repository" || { record_fail "$name" "the opentool daemon is not available (see the error above)"; return 1; }
  remove_registered "$sname" "$tag"

  log_info "$name: opentool server build (log: $log)"
  ( cd "$src" && "$CLI" server build --file ./Opentoolfile.macos --name "$sname" --tag "$tag" ) 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -ne 0 ]; then
    record_fail "$name" "opentool server build failed (exit $rc), see $log"
    return 1
  fi

  exported="$WORK_DIR/export-$name"
  rm -rf "$exported"; mkdir -p "$exported"
  if ! "$CLI" server export "$sname:$tag" --output "$exported" 2>&1 | tee -a "$log"; then
    record_fail "$name" "opentool server export failed, see $log"
    return 1
  fi
  local ots_file built_tag
  ots_file="$(ls "$exported"/*.ots 2>/dev/null | head -n 1)"
  if [ -z "$ots_file" ] || ! ots_ready "$ots_file"; then
    record_fail "$name" "export produced no usable .ots (looked in $exported), see $log"
    return 1
  fi

  built_tag="$(ots_built_version "$ots_file")"
  if [ -n "$built_tag" ] && [ "$built_tag" != "$tag" ]; then
    record_fail "$name" "the exported package is tagged $built_tag but server.json declares $tag; it was not installed"
    return 1
  fi

  mkdir -p "$dest_dir"
  mv -f "$ots_file" "$dest.tmp" && mv -f "$dest.tmp" "$dest" || { record_fail "$name" "could not install $dest"; return 1; }
  # remember which pinned sources this package was built from (a later `git pull` that moves a pin makes it stale)
  # shellcheck disable=SC2046
  stamp_write "ots-$name" "$(stamp_heads $(ots_source_paths "$name"))"
  log_success "$name: $dest ($(du -h "$dest" | awk '{print $1}'))"
  record_ok "$name"

  if [ "$KEEP_REGISTERED" = false ]; then
    remove_registered "$sname" "$tag"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
for tool in "$CLI" "$DAEMON"; do
  if [ ! -x "$tool" ]; then
    log_error "Missing $tool. Build the opentool CLI and daemon first: ./scripts/setup.sh --tools (or scripts/build_assets.sh --skip-apps --skip-harness)."
    exit 1
  fi
done

pending=""
for name in $SERVERS; do
  state="$(ots_state "$name")"
  if [ "$FORCE" = false ] && [ "$state" = ok ]; then
    record_skip "$name"
    # shellcheck disable=SC2046
    [ "$(stamp_status "ots-$name" "$(stamp_pins $(ots_source_paths "$name"))")" = unknown ] && UNSTAMPED="$UNSTAMPED $name"
  else
    pending="$pending $name"
    case "$state" in
      tag-mismatch|stale) log_info "$name: will be rebuilt, $(rebuild_reason "$name" "$state")" ;;
    esac
  fi
done

if [ -n "$pending" ]; then
  # fail before any download when the daemon port is occupied by a daemon that is not ours
  if daemon_up && ! release_running_daemon; then
    DAEMON_BLOCKED=true
  fi
  [ "$DAEMON_BLOCKED" = false ] &&
    log_info "Building OpenTool servers:${pending}  (this downloads dependencies and takes a while; Chromium for crawler alone is ~700 MB)"
  for name in $pending; do
    build_server "$name"
  done
else
  log_info "All requested servers are up to date (server.ots present, tag = server.json version); nothing to build (use --force to rebuild)."
fi

# manifest + verification (also refreshed when nothing was built: it must always match the files on disk)
if bash "$SCRIPT_DIR/generate_opentool_builtin_manifest.sh" "$SERVER_ROOT" "$PLATFORM" "$BUNDLE_VERSION" >/dev/null &&
   bash "$SCRIPT_DIR/verify_opentool_v2_assets.sh" "$ASSETS_BIN" "$PLATFORM" >/dev/null; then
  log_success "manifest.$PLATFORM.json regenerated and verified"
else
  record_fail "manifest" "could not generate/verify manifest.$PLATFORM.json"
fi

echo ""
echo "OpenTool servers: built:${OK_LIST:- -}  skipped(up to date):${SKIP_LIST:- -}"
if [ -n "$UNSTAMPED" ]; then
  echo "No build stamp yet for:${UNSTAMPED} (built before stamps existed or by hand): kept as they are; a moved source pin is only"
  echo "noticed for them once they have been rebuilt (--force --only <name>) by this script."
fi
if [ -n "$VERSION_WARNINGS" ]; then
  echo ""
  echo -e "${YELLOW}[ots][WARN] Version mismatch between server.json and the server sources (built with the server.json version):${NC}"
  printf '%s' "$VERSION_WARNINGS"
fi
if [ -n "$FAIL_LIST" ]; then
  echo "Failed:"
  printf '%s' "$FAIL_LIST"
  echo "Fix the cause and re-run ./scripts/build_opentool_servers.sh (finished servers are skipped)."
  exit 1
fi
exit 0
