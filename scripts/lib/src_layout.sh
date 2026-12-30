#!/bin/bash
# src_layout.sh
# Shared helpers that locate the source checkouts the build scripts need (bundled apps, opentool servers, SDKs).
#
# A source repository can live in one of two places:
#   * a git submodule of this repository (apps/<name> or packages/<name>), pinned to a known commit;
#   * a sibling directory of this repository (../<name>, or ../opentool-hub/<name> for the OpenTool repositories),
#     the layout internal developers have always used.
#
# AGENTOS_SRC_MODE selects between them:
#   auto       (default) use the submodule when it has been initialised, otherwise fall back to the sibling directory
#   submodule  always use the submodule path (the build fails with a hint when it has not been initialised)
#   sibling    always use the sibling directory (ignore the submodules)
#
# Usage (from a script that has already defined PROJECT_DIR and PARENT_DIR):
#   source "$SCRIPT_DIR/lib/src_layout.sh"
#   src_dir="$(resolve_src_dir cory-text)"
#
# Compatible with the macOS default bash 3.2.

AGENTOS_SRC_MODE="${AGENTOS_SRC_MODE:-auto}"

# submodule_rel_path <name>
# Print the submodule path (relative to the repository root) whose last path component is <name>.
submodule_rel_path() {
  local name="$1" line sm_path
  [ -f "$PROJECT_DIR/.gitmodules" ] || return 1
  while IFS= read -r line; do
    sm_path="${line#* }"
    if [ "$(basename "$sm_path")" = "$name" ]; then
      echo "$sm_path"
      return 0
    fi
  done < <(git config -f "$PROJECT_DIR/.gitmodules" --get-regexp '^submodule\..*\.path$' 2>/dev/null)
  return 1
}

# _sibling_src_dir <name>
# Print the sibling checkout of <name>: ../<name> when it exists, otherwise ../opentool-hub/<name> when that exists
# (the OpenTool repositories are grouped in an opentool-hub directory), otherwise ../<name>.
_sibling_src_dir() {
  local name="$1"
  if [ -e "$PARENT_DIR/$name" ]; then
    echo "$PARENT_DIR/$name"
  elif [ -e "$PARENT_DIR/opentool-hub/$name" ]; then
    echo "$PARENT_DIR/opentool-hub/$name"
  else
    echo "$PARENT_DIR/$name"
  fi
}

# resolve_src_dir <name>
# Print the absolute path of the source checkout for repository <name>. The path is printed even when the directory
# does not exist, so callers can report it in their own "not found" message.
resolve_src_dir() {
  local name="$1" rel sub="" sibling
  sibling="$(_sibling_src_dir "$name")"
  rel="$(submodule_rel_path "$name" 2>/dev/null || true)"
  [ -n "$rel" ] && sub="$PROJECT_DIR/$rel"

  case "$AGENTOS_SRC_MODE" in
    sibling)
      echo "$sibling"
      ;;
    submodule)
      echo "${sub:-$sibling}"
      ;;
    *)
      if [ -n "$sub" ] && [ -e "$sub/.git" ]; then
        echo "$sub"
      else
        echo "$sibling"
      fi
      ;;
  esac
}

# is_submodule_checkout <dir>
# Succeeds when <dir> is a git submodule checkout of this repository (its .git is a file pointing into .git/modules).
is_submodule_checkout() {
  local dir="$1"
  [ -f "$dir/.git" ] || return 1
  [ -n "$(git -C "$dir" rev-parse --show-superproject-working-tree 2>/dev/null)" ]
}

# src_dir_hint <name>
# Print a one-line hint explaining how to get the sources of <name> when they are missing.
src_dir_hint() {
  local name="$1" rel
  rel="$(submodule_rel_path "$name" 2>/dev/null || true)"
  if [ -n "$rel" ]; then
    echo "initialise it with: git submodule update --init --depth 1 $rel   (or clone it next to this repository and use AGENTOS_SRC_MODE=sibling)"
  else
    echo "clone it next to this repository: $PARENT_DIR/$name"
  fi
}

# ---------------------------------------------------------------------------
# Build side effects
# ---------------------------------------------------------------------------
# Build tools rewrite tracked files of the source checkouts: `flutter pub get` upgrades analysis_options.yaml, `pod install`
# recomputes macos/Podfile.lock, the pnpm helpers touch pnpm-workspace.yaml. Inside a submodule that makes the superproject
# report "modified content" (and IDEs such as Sourcetree ask about "uncommitted submodules"), although nothing is meant to be
# committed there.
#
#   track_build_side_effects <dir>    call BEFORE building from <dir>
#   restore_build_side_effects        call when the builds are done, or from an EXIT trap (it is safe to call repeatedly)
#
# Only submodule checkouts are tracked: a sibling checkout belongs to the developer who works in it (a refreshed pubspec.lock
# is a legitimate change there). Files that were already modified before the build are never touched.
_BUILD_TRACK_DIR=""
_BUILD_TRACKED_DIRS=""

_build_track_key() {
  echo "$1" | cksum | awk '{print $1}'
}

track_build_side_effects() {
  local dir="$1" key
  is_submodule_checkout "$dir" || return 0
  [ -n "$_BUILD_TRACK_DIR" ] || _BUILD_TRACK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agentos-build-track.XXXXXX")"
  key="$(_build_track_key "$dir")"
  # keep the earliest snapshot when a checkout is tracked more than once
  [ -f "$_BUILD_TRACK_DIR/$key" ] && return 0
  git -C "$dir" diff --name-only --relative HEAD -- > "$_BUILD_TRACK_DIR/$key" 2>/dev/null || : > "$_BUILD_TRACK_DIR/$key"
  _BUILD_TRACKED_DIRS="${_BUILD_TRACKED_DIRS}${dir}"$'\n'
}

restore_build_side_effects() {
  local dir key file count
  [ -n "$_BUILD_TRACK_DIR" ] || return 0
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    key="$(_build_track_key "$dir")"
    count=0
    while IFS= read -r file; do
      [ -n "$file" ] || continue
      grep -qxF -- "$file" "$_BUILD_TRACK_DIR/$key" 2>/dev/null && continue
      if git -C "$dir" checkout HEAD -- "$file" 2>/dev/null; then
        count=$((count + 1))
      fi
    done < <(git -C "$dir" diff --name-only --relative HEAD -- 2>/dev/null)
    if [ "$count" -gt 0 ]; then
      echo "[src_layout] restored $count file(s) rewritten by the build in $(basename "$dir")"
    fi
  done <<EOF
$_BUILD_TRACKED_DIRS
EOF
  rm -rf "$_BUILD_TRACK_DIR"
  _BUILD_TRACK_DIR=""
  _BUILD_TRACKED_DIRS=""
}

# ---------------------------------------------------------------------------
# Sibling links
# ---------------------------------------------------------------------------
# ensure_app_sibling_link <name>
# Some apps reference a repository as their sibling by a relative path (bret-browser: "agentos-sdk-ts": "file:../agentos-sdk-ts").
# In the submodule layout the repository lives in packages/, so provide apps/<name> as a link to it. The link is created
# only when it is needed, is git-ignored and never replaces an existing path. Needs PROJECT_DIR (and PARENT_DIR).
ensure_app_sibling_link() {
  local name="$1" real link
  real="$(resolve_src_dir "$name")"
  link="$PROJECT_DIR/apps/$name"
  case "$real" in
    "$PROJECT_DIR"/packages/*) ;;
    # resolve_src_dir may fall back to the sibling path when the repository is not a submodule
    # (e.g. agentos-sdk-ts, cloned on demand from a pin file). Check packages/ directly as well.
    *) if [ -d "$PROJECT_DIR/packages/$name" ]; then real="$PROJECT_DIR/packages/$name"; else return 0; fi ;;
  esac
  [ -d "$real" ] || return 0
  if [ -e "$link" ] || [ -L "$link" ]; then
    return 0
  fi
  mkdir -p "$PROJECT_DIR/apps"
  ln -s "../packages/$name" "$link"
}

# ---------------------------------------------------------------------------
# Untracked build output inside source checkouts
# ---------------------------------------------------------------------------
# exclude_untracked_in_repo <dir> <pattern>...
# Append the patterns to the checkout's private ignore file (<git dir>/info/exclude) when they are not listed yet. Build tools
# leave untracked output inside the source checkouts (libs/, __pycache__/, *.egg-info/ ...). In a submodule that would make the
# superproject report "untracked content", and the checkout's own .gitignore must not be edited, so use the private file.
exclude_untracked_in_repo() {
  local dir="$1" gitdir exclude pattern
  shift
  [ -e "$dir/.git" ] || return 0
  gitdir="$(git -C "$dir" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  exclude="$gitdir/info/exclude"
  mkdir -p "$(dirname "$exclude")"
  [ -f "$exclude" ] || : > "$exclude"
  for pattern in "$@"; do
    grep -qxF -- "$pattern" "$exclude" 2>/dev/null || printf '%s\n' "$pattern" >> "$exclude"
  done
}

# ensure_websearch_searxng_sources
# opentool-server-websearch bundles SearXNG from libs/searxng, which must be a git checkout at the revision pinned in its
# SEARXNG_REVISION file. SearXNG is cloned on demand from GitHub (like ensure_recoll_sources for the file server) instead of
# being kept as a submodule of this repository. An existing libs/searxng (a developer's own checkout or link) is kept as-is.
ensure_websearch_searxng_sources() {
  local ws dest rev url="https://github.com/searxng/searxng.git"
  ws="$(resolve_src_dir opentool-server-websearch)"
  [ -d "$ws" ] || return 0
  dest="$ws/libs/searxng"
  rev="$(cat "$ws/SEARXNG_REVISION" 2>/dev/null | tr -d '[:space:]')"
  [ -n "$rev" ] || { echo "[src_layout] SEARXNG_REVISION not found in $ws" >&2; return 1; }

  # Already present and at the right revision: nothing to do
  if [ -d "$dest/searx" ] && [ -d "$dest/.git" ]; then
    local current
    current="$(git -C "$dest" rev-parse HEAD 2>/dev/null)"
    if [ "$current" = "$rev" ]; then
      return 0
    fi
  fi

  # An existing symlink, junction or non-empty directory not managed by us is never replaced
  if [ -L "$dest" ]; then
    return 0
  fi

  mkdir -p "$dest"
  if [ ! -d "$dest/.git" ]; then
    git -C "$dest" init -q && git -C "$dest" remote add origin "$url" || return 1
  fi
  if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
    git -C "$dest" -c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/" fetch -q --depth 1 origin "$rev" 2>/dev/null \
      || git -C "$dest" -c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/" fetch -q origin || return 1
  else
    git -C "$dest" fetch -q --depth 1 origin "$rev" 2>/dev/null \
      || git -C "$dest" fetch -q origin || return 1
  fi
  git -C "$dest" checkout -q --detach "$rev" || return 1
  exclude_untracked_in_repo "$ws" "/libs/"
  [ -d "$dest/searx" ]
}

# ---------------------------------------------------------------------------
# On-demand source clones (build-only dependencies, not submodules)
# ---------------------------------------------------------------------------
# _clone_pinned_repo <pin-file> <url> <dest-dir> <verify-file>
# Clone a repository at the commit recorded in <pin-file> into <dest-dir>. The clone is shallow (--depth 1) and
# honours GITHUB_PROXY_PREFIX. An existing <dest-dir> that is already at the right commit is left alone; an existing
# symlink or junction is never replaced.
_clone_pinned_repo() {
  local pin_file="$1" url="$2" dest="$3" verify="$4"
  local rev
  rev="$(cat "$pin_file" 2>/dev/null | tr -d '[:space:]')"
  [ -n "$rev" ] || { echo "[src_layout] pin file not found or empty: $pin_file" >&2; return 1; }

  if [ -d "$dest/.git" ]; then
    local current
    current="$(git -C "$dest" rev-parse HEAD 2>/dev/null)"
    [ "$current" = "$rev" ] && return 0
  fi
  [ -L "$dest" ] && return 0

  mkdir -p "$dest"
  if [ ! -d "$dest/.git" ]; then
    git -C "$dest" init -q && git -C "$dest" remote add origin "$url" || return 1
  fi
  local git_args=()
  if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
    git_args=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
  fi
  git -C "$dest" ${git_args[@]+"${git_args[@]}"} fetch -q --depth 1 origin "$rev" 2>/dev/null \
    || git -C "$dest" ${git_args[@]+"${git_args[@]}"} fetch -q origin || return 1
  git -C "$dest" checkout -q --detach "$rev" || return 1
  [ -e "$dest/$verify" ]
}

# ensure_sdk_ts_sources: clone agentos-sdk-ts on demand for building bret-browser
ensure_sdk_ts_sources() {
  local pin="$SCRIPT_DIR/pins/agentos-sdk-ts.pin"
  local dest="$PROJECT_DIR/packages/agentos-sdk-ts"
  _clone_pinned_repo "$pin" "https://github.com/agentos-org/agentos-sdk-ts.git" "$dest" "package.json"
}

# ensure_opentool_python_sources: clone opentool-python on demand for building Python OTS servers
ensure_opentool_python_sources() {
  local pin="$SCRIPT_DIR/pins/opentool-python.pin"
  local dest="$PROJECT_DIR/packages/opentool-python"
  _clone_pinned_repo "$pin" "https://github.com/opentool-hub/opentool-python.git" "$dest" "pyproject.toml"
}

# ---------------------------------------------------------------------------
# Build stamps: which pinned sources an output of assets/bin was built from
# ---------------------------------------------------------------------------
# A file in assets/bin does not say which source commit it was built from, so after a `git pull` that moves a submodule pin
# a plain "does the output exist" check would keep the old output. A stamp records the commits of the submodules an output
# was built from (build/setup-stamps/<key>.stamp, git-ignored); it is compared with the commits this repository pins now.
#
#   stamp_pins   <submodule-path>...   the commits this repository pins (index gitlinks), one "<path>@<commit>" line each
#   stamp_heads  <submodule-path>...   the commits that are actually checked out ("-" when it is not a submodule checkout)
#   stamp_status <key> <pins>          current | stale | unknown
#   stamp_write  <key> <heads>         record a successful build (nothing is recorded when a source was not a submodule checkout)
#   stamp_clear  <key>
#
# "unknown" means there is no stamp: the output was built before stamps existed, by hand, from sibling sources, or build/ was
# cleaned. Such an output is kept and never rebuilt on a guess. The stamp stores the commit that was really checked out, so a
# failed `git submodule update` leaves the output "stale" and the next run tries again. AGENTOS_SRC_MODE=sibling switches stamps
# off: there the pins do not decide what is built.
STAMP_DIR="${AGENTOS_STAMP_DIR:-${PROJECT_DIR:-.}/build/setup-stamps}"

_stamp_file() { echo "$STAMP_DIR/$1.stamp"; }

stamp_pins() {
  local p sha
  for p in "$@"; do
    sha="$(git -C "$PROJECT_DIR" ls-files -s -- "$p" 2>/dev/null | awk '$1 == "160000" { print $2; exit }')"
    printf '%s@%s\n' "$p" "${sha:--}"
  done
}

stamp_heads() {
  local p dir head
  for p in "$@"; do
    dir="$PROJECT_DIR/$p"
    head="-"
    is_submodule_checkout "$dir" && head="$(git -C "$dir" rev-parse HEAD 2>/dev/null || echo -)"
    printf '%s@%s\n' "$p" "$head"
  done
}

stamp_status() {
  local file content
  [ "$AGENTOS_SRC_MODE" = sibling ] && { echo unknown; return 0; }
  file="$(_stamp_file "$1")"
  [ -f "$file" ] || { echo unknown; return 0; }
  content="$(cat "$file" 2>/dev/null)"
  # A download stamp (written by component_download) is not comparable with build pins
  case "$content" in download:*) echo unknown; return 0 ;; esac
  if [ "$content" = "$2" ]; then echo current; else echo stale; fi
}

stamp_clear() { rm -f "$(_stamp_file "$1")"; }

stamp_write() {
  [ "$AGENTOS_SRC_MODE" = sibling ] && return 0
  case "$2" in
    *@-|*@-$'\n'*) stamp_clear "$1"; return 0 ;;   # built from a sibling checkout: there is no pin to record
  esac
  mkdir -p "$STAMP_DIR" && printf '%s\n' "$2" > "$(_stamp_file "$1")"
}

# ---------------------------------------------------------------------------
# OpenTool server versions
# ---------------------------------------------------------------------------
# The version of a built-in server is declared in assets/bin/opentool-server/<name>/server.json. It is passed to
# `opentool server build --tag`, so the exported server.ots carries it as the "tag" of its Opentoolfile.json, and the daemon
# registers the server under that tag. manifest.<platform>.json declares no per-server version: it is generated from the
# .ots files on disk (path / digest / size) plus the bundle id.
#
#   ots_declared_version <name>   version in server.json
#   ots_built_version <file>      tag inside a server.ots ("" when it cannot be read)
#   ots_source_version <dir>      version the server's own sources declare (pyproject.toml, or package.json for pty)
#   ots_source_paths <name>       the submodules a server.ots is built from
#   ots_state <name>              missing | tag-mismatch | stale | ok   (what a plain setup does about it: build / build / build / skip)
# They use SERVER_ROOT (default assets/bin/opentool-server) and OTS_PLATFORM (default darwin-arm64).
OTS_PLATFORM="${OTS_PLATFORM:-darwin-arm64}"

_ots_root() { echo "${SERVER_ROOT:-$PROJECT_DIR/assets/bin/opentool-server}"; }

ots_declared_version() {
  local file
  file="$(_ots_root)/$1/server.json"
  [ -f "$file" ] || return 1
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$file" 2>/dev/null
}

ots_built_version() {
  python3 - "$1" <<'PY' 2>/dev/null
import json, sys, zipfile
try:
    with zipfile.ZipFile(sys.argv[1]) as z:
        print(json.loads(z.read("Opentoolfile.json")).get("tag") or "")
except Exception:
    pass
PY
}

ots_source_version() {
  if [ -f "$1/pyproject.toml" ]; then
    python3 - "$1/pyproject.toml" <<'PY' 2>/dev/null
import re, sys
m = re.search(r'^version\s*=\s*["\']([^"\']+)["\']', open(sys.argv[1], encoding="utf-8").read(), re.M)
print(m.group(1) if m else "")
PY
  elif [ -f "$1/package.json" ]; then
    python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version") or "")' "$1/package.json" 2>/dev/null
  fi
}

ots_source_paths() {
  case "$1" in
    file|markitdown|crawler) echo "packages/opentool-server-$1" ;;
    websearch)               echo "packages/opentool-server-websearch" ;;
    pty)                     echo "packages/opentool-server-pty" ;;
  esac
}

ots_state() {
  local name="$1" file want got stamp_file stamp_content
  file="$(_ots_root)/$name/$OTS_PLATFORM/server.ots"
  if [ ! -f "$file" ] || [ "$(wc -c < "$file" | tr -d ' ')" -le "${MIN_OTS_BYTES:-1048576}" ]; then
    echo missing
    return 0
  fi
  # A downloaded .ots is always considered ok (tag-mismatch / stale checks only apply to local builds)
  # Download stamps are written as opentool-server-<name>.stamp (from key opentool-server/<name>)
  stamp_content="$(cat "$STAMP_DIR/opentool-server-$name.stamp" 2>/dev/null || true)"
  case "$stamp_content" in download:*) echo ok; return 0 ;; esac
  want="$(ots_declared_version "$name")"
  got="$(ots_built_version "$file")"
  if [ -n "$want" ] && [ -n "$got" ] && [ "$want" != "$got" ]; then
    echo tag-mismatch
    return 0
  fi
  # shellcheck disable=SC2046
  if [ "$(stamp_status "ots-$name" "$(stamp_pins $(ots_source_paths "$name"))")" = stale ]; then
    echo stale
    return 0
  fi
  echo ok
}
