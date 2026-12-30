#!/bin/bash
# bump_submodule.sh
# Move the commit that a git submodule is pinned to forward to the tip of its configured branch
# (the `branch` entry in .gitmodules). The change is only staged, never committed, so you can review it first.
#
# Pins are deliberately not moved by `git pull`, scripts/setup.sh or scripts/build_assets.sh: the superproject records exactly
# which commit of every app / server / package a build was made from. A pin moves here, by hand, and in the release scripts
# (scripts/build_macos.sh, scripts/build_windows.ps1 -> bump_submodule.ps1) only when a maintainer asks for it with --bump / -Bump:
# they then run `bump_submodule --all --exclude ...` (never by default, and never with --skip-pull / -SkipPull).
#
# Usage:
#   ./scripts/bump_submodule.sh [--dry-run] [--exclude <glob>]... --all
#   ./scripts/bump_submodule.sh [--dry-run] [--exclude <glob>]... <path-or-name> [<path-or-name> ...]
#
# Examples:
#   ./scripts/bump_submodule.sh cory-text
#   ./scripts/bump_submodule.sh packages/agentos_runtime packages/agentos-api
#   ./scripts/bump_submodule.sh --dry-run --all
#   ./scripts/bump_submodule.sh --all --exclude 'packages/opentool-server-*'
#
# --exclude <glob> (repeatable, also --exclude=<glob>) leaves the matching submodules alone: they are neither fetched nor initialised.
# <glob> is a shell pattern matched against the submodule path or its last path component; quote it.
# The release scripts exclude what a release build never uses: packages/opentool-server-*.
#
# A submodule that is not initialised yet is initialised first (shallow). One that cannot be updated (network, local changes that
# the new commit would overwrite) is reported and skipped: the others are still bumped, and the exit status is 1 at the end.
#
# Environment variables:
#   GITHUB_PROXY_PREFIX             prefix for github.com remotes (e.g. https://gh-proxy.com/), like in the build scripts
#   AGENTOS_SUBMODULE_MAX_ATTEMPTS  attempts of the fetch of one submodule (default 2)
#   AGENTOS_SUBMODULE_RETRY_DELAY   seconds to wait between two attempts (default 5)
#
# Compatible with the macOS default bash 3.2.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR"

DRY_RUN=false
ALL=false
TARGETS=""
EXCLUDES=""
NEXT_IS_EXCLUDE=false

for arg in "$@"; do
  if [ "$NEXT_IS_EXCLUDE" = true ]; then
    NEXT_IS_EXCLUDE=false
    EXCLUDES="$EXCLUDES
$arg"
    continue
  fi
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    --all)     ALL=true ;;
    --exclude) NEXT_IS_EXCLUDE=true ;;
    --exclude=*) EXCLUDES="$EXCLUDES
${arg#--exclude=}" ;;
    -h|--help) sed -n '2,/^$/p' "$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*)        echo "[ERROR] Unknown option: $arg (see --help)" >&2; exit 2 ;;
    *)         TARGETS="$TARGETS
$arg" ;;
  esac
done

if [ "$NEXT_IS_EXCLUDE" = true ]; then
  echo "[ERROR] --exclude needs a pattern (see --help)" >&2
  exit 2
fi

if [ ! -f .gitmodules ]; then
  echo "[ERROR] No .gitmodules in $PROJECT_DIR" >&2
  exit 1
fi

# is_excluded <submodule-path>: succeeds when the path (or its last component) matches one of the --exclude globs
is_excluded() {
  local path="$1" name pattern
  name="$(basename "$path")"
  while IFS= read -r pattern; do
    [ -n "$pattern" ] || continue
    # the patterns are meant to be globs, so $pattern stays unquoted
    case "$path" in $pattern) return 0 ;; esac
    case "$name" in $pattern) return 0 ;; esac
  done <<< "$EXCLUDES"
  return 1
}

ALL_PATHS="$(git config -f .gitmodules --get-regexp '^submodule\..*\.path$' | awk '{print $2}')"

# Expand the requested targets to submodule paths (a target may be the full path or just the last path component)
SELECTED=""
if [ "$ALL" = true ]; then
  SELECTED="$ALL_PATHS"
else
  if [ -z "$TARGETS" ]; then
    echo "[ERROR] Nothing to bump: pass --all or one or more submodule paths/names (see --help)" >&2
    exit 2
  fi
  for target in $TARGETS; do
    found=""
    for sm_path in $ALL_PATHS; do
      if [ "$sm_path" = "${target%/}" ] || [ "$(basename "$sm_path")" = "$target" ]; then
        found="$sm_path"
        break
      fi
    done
    if [ -z "$found" ]; then
      echo "[ERROR] Not a submodule: $target" >&2
      echo "        Known submodules:" >&2
      for sm_path in $ALL_PATHS; do echo "          $sm_path" >&2; done
      exit 2
    fi
    SELECTED="$SELECTED
$found"
  done
fi

# github.com remotes go through a proxy prefix when GITHUB_PROXY_PREFIX is set (git's url.<base>.insteadOf rewrite)
GIT_ARGS=()
if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
  GIT_ARGS=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
fi

MAX_ATTEMPTS="${AGENTOS_SUBMODULE_MAX_ATTEMPTS:-2}"
RETRY_DELAY="${AGENTOS_SUBMODULE_RETRY_DELAY:-5}"
case "$MAX_ATTEMPTS" in ''|*[!0-9]*|0) MAX_ATTEMPTS=2 ;; esac
case "$RETRY_DELAY" in ''|*[!0-9]*|0) RETRY_DELAY=5 ;; esac

BUMPED=""
FAILED=""
for sm_path in $SELECTED; do
  if is_excluded "$sm_path"; then
    echo "[SKIP] $sm_path (excluded)"
    continue
  fi

  branch="$(git config -f .gitmodules "submodule.$sm_path.branch" || true)"
  [ -n "$branch" ] || branch="main"
  if ! old="$(git rev-parse ":$sm_path")"; then
    echo "[ERROR] $sm_path: no commit is recorded for it in the index of this repository" >&2
    FAILED="$FAILED $sm_path"
    continue
  fi

  if [ ! -e "$sm_path/.git" ]; then
    echo "[INFO] $sm_path is not initialised, fetching it first"
    if ! git ${GIT_ARGS[@]+"${GIT_ARGS[@]}"} submodule update --init --depth 1 -- "$sm_path"; then
      echo "[ERROR] $sm_path: could not initialise it (see the git output above), skipped" >&2
      FAILED="$FAILED $sm_path"
      continue
    fi
  fi

  fetched=false
  attempt=1
  while [ "$attempt" -le "$MAX_ATTEMPTS" ]; do
    if git ${GIT_ARGS[@]+"${GIT_ARGS[@]}"} -C "$sm_path" fetch --quiet --depth 1 origin "$branch"; then
      fetched=true
      break
    fi
    if [ "$attempt" -lt "$MAX_ATTEMPTS" ]; then
      echo "[WARN] $sm_path: fetch of branch '$branch' failed ($attempt/$MAX_ATTEMPTS), retrying in ${RETRY_DELAY}s" >&2
      sleep "$RETRY_DELAY"
    fi
    attempt=$((attempt + 1))
  done
  if [ "$fetched" != true ]; then
    echo "[ERROR] $sm_path: could not fetch branch '$branch', skipped" >&2
    FAILED="$FAILED $sm_path"
    continue
  fi
  if ! new="$(git -C "$sm_path" rev-parse FETCH_HEAD)"; then
    echo "[ERROR] $sm_path: could not resolve the fetched commit, skipped" >&2
    FAILED="$FAILED $sm_path"
    continue
  fi

  if [ "$old" = "$new" ]; then
    echo "[OK]   $sm_path is already at the tip of '$branch' (${new:0:9})"
    continue
  fi

  subject="$(git -C "$sm_path" log -1 --format=%s FETCH_HEAD)"
  if [ "$DRY_RUN" = true ]; then
    echo "[DRY]  $sm_path ($branch): ${old:0:9} -> ${new:0:9}  $subject"
    continue
  fi

  if ! git -C "$sm_path" checkout --quiet FETCH_HEAD; then
    echo "[ERROR] $sm_path: could not check out ${new:0:9} (local changes that it would overwrite?), skipped" >&2
    FAILED="$FAILED $sm_path"
    continue
  fi
  if ! git add -- "$sm_path"; then
    echo "[ERROR] $sm_path: could not stage the new pin, skipped" >&2
    FAILED="$FAILED $sm_path"
    continue
  fi
  BUMPED="$BUMPED $(basename "$sm_path")"
  echo "[BUMP] $sm_path ($branch): ${old:0:9} -> ${new:0:9}  $subject"
done

if [ -n "$BUMPED" ] && [ "$DRY_RUN" = false ]; then
  echo ""
  echo "[INFO] The new pins are staged. Review with 'git diff --cached --submodule', then commit, for example:"
  echo "         git commit -m \"chore: bump${BUMPED}\""
fi

if [ -n "$FAILED" ]; then
  echo "" >&2
  echo "[ERROR] These submodules could not be bumped:$FAILED" >&2
  exit 1
fi
