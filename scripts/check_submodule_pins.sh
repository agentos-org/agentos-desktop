#!/bin/bash
# check_submodule_pins.sh
# Check that every submodule pin recorded in this repository can be fetched by somebody else.
#
# A pin is a commit id stored in this repository (the gitlink). It only works for a fresh clone when that commit exists on the
# submodule's public remote: a commit that was only ever made locally, or that was lost by a force-push, makes
# `git submodule update --init` (and therefore scripts/setup.sh) fail for everybody but its author. Run it by hand before pushing
# a change that moves a pin (scripts/bump_submodule.sh); the CI workflow does not run it.
#
# For every gitlink of HEAD it checks, using a throw-away repository (nothing is written to the working tree or the submodules):
#   1. the gitlink has an entry in .gitmodules, and that entry has an https:// URL (a fresh clone has no ssh key);
#   2. the pinned commit can be fetched from that URL without credentials. Reachable from the tracked branch is the good case;
#      fetchable only by its id (it is on another branch) is reported as a warning, because such a commit can disappear;
#   3. it also warns about .gitmodules entries that have no gitlink.
# Errors make the script exit with 1; warnings only fail it with --strict.
#
# Usage: ./scripts/check_submodule_pins.sh [--strict] [--no-branch-check] [<submodule-path> ...]
#   --strict            treat warnings as errors
#   --no-branch-check   only check that the commit can be fetched, not that it is on the tracked branch (faster)
#   <submodule-path>    check only these submodules (default: all)
#
# Needs network access to the submodule remotes. Compatible with the macOS default bash 3.2 (no associative arrays).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
GITMODULES="$PROJECT_DIR/.gitmodules"

STRICT=false
BRANCH_CHECK=true
ONLY_PATHS=""

for arg in "$@"; do
  case "$arg" in
    --strict)           STRICT=true ;;
    --no-branch-check)  BRANCH_CHECK=false ;;
    --help|-h)
      sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "Unknown option: $arg (see --help)" >&2
      exit 2
      ;;
    *)                  ONLY_PATHS="${ONLY_PATHS}|${arg%/}|" ;;
  esac
done

# Never wait for a username / password on a remote that is not public
export GIT_TERMINAL_PROMPT=0

ERRORS=0
WARNINGS=0
CHECKED=0

# In GitHub Actions the messages become annotations of the run
report() { # <error|warning> <message>
  local level="$1" msg="$2"
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo "::${level}::${msg}"
  else
    echo "  $(echo "$level" | tr '[:lower:]' '[:upper:]'): ${msg}"
  fi
  if [ "$level" = "error" ]; then
    ERRORS=$((ERRORS + 1))
  else
    WARNINGS=$((WARNINGS + 1))
  fi
}

if [ ! -f "$GITMODULES" ]; then
  echo "No .gitmodules in $PROJECT_DIR: nothing to check."
  exit 0
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/check-submodule-pins.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

# The "submodule.<name>" key of the .gitmodules entry whose path is $1 (nothing when there is none)
key_for_path() {
  git config -f "$GITMODULES" --get-regexp '^submodule\..*\.path$' 2>/dev/null | while read -r key value; do
    if [ "$value" = "$1" ]; then
      echo "${key%.path}"
      break
    fi
  done
}

# is_wanted <path>: whether the path is selected on the command line (everything when none is)
is_wanted() {
  [ -z "$ONLY_PATHS" ] && return 0
  case "$ONLY_PATHS" in
    *"|$1|"*) return 0 ;;
  esac
  return 1
}

# git_fetch <repo> <err-file> <fetch args...>: `git fetch` with one retry (the network of a CI runner is not perfect) that honours
# GITHUB_PROXY_PREFIX for github.com remotes, like the build scripts do. The stderr of the last attempt is left in <err-file>.
git_fetch() {
  local repo="$1" err="$2" attempt git_args=()
  shift 2
  if [ -n "${GITHUB_PROXY_PREFIX:-}" ]; then
    git_args=(-c "url.${GITHUB_PROXY_PREFIX}https://github.com/.insteadOf=https://github.com/")
  fi
  for attempt in 1 2; do
    if git -C "$repo" ${git_args[@]+"${git_args[@]}"} fetch -q --no-tags "$@" 2>"$err"; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# check_pin <path> <sha> <url> <branch>: fetch the pin into a fresh repository
check_pin() {
  local path="$1" sha="$2" url="$3" branch="$4"
  local repo="$WORK_DIR/repo" err="$WORK_DIR/err.txt" short="${2:0:10}"
  local branch_state="unchecked"   # unchecked | not-fetched | not-on-branch
  rm -rf "$repo"
  git init -q "$repo"

  # Commits only (no trees, no blobs): the whole history of a branch is a few MB even for a big repository
  if [ "$BRANCH_CHECK" = true ] && [ -n "$branch" ]; then
    if git_fetch "$repo" "$err" --filter=tree:0 "$url" "+refs/heads/${branch}:refs/remotes/pin-check/${branch}"; then
      if git -C "$repo" merge-base --is-ancestor "$sha" "refs/remotes/pin-check/${branch}" 2>/dev/null; then
        echo "  ok       $path @ $short (on $branch)"
        return 0
      fi
      branch_state="not-on-branch"
    else
      branch_state="not-fetched"
    fi
  fi

  # Not on the tracked branch (or it was not checked): can the commit still be fetched by its id, like `submodule update --depth 1` does?
  if git_fetch "$repo" "$err" --depth 1 --filter=blob:none "$url" "$sha" ||
     git_fetch "$repo" "$err" --depth 1 "$url" "$sha"; then
    case "$branch_state" in
      not-on-branch)
        report warning "$path: pinned commit $short exists but is not on the tracked branch '$branch' of $url (it can disappear; merge or push it there)"
        ;;
      not-fetched)
        report warning "$path: pinned commit $short is fetchable, but the tracked branch '$branch' of $url could not be fetched to verify that the pin is on it"
        ;;
      *)
        echo "  ok       $path @ $short (fetchable)"
        ;;
    esac
    return 0
  fi

  report error "$path: pinned commit $sha cannot be fetched from $url without credentials (not pushed, force-pushed away, a private repository, or no network). A fresh clone fails to initialise this submodule."
  sed 's/^/      git: /' "$err" | tail -3
  return 1
}

echo "Checking the submodule pins of $PROJECT_DIR"

SEEN_PATHS=""
while read -r mode sha stage path; do
  [ "$mode" = "160000" ] || continue
  SEEN_PATHS="${SEEN_PATHS}|${path}|"
  is_wanted "$path" || continue
  CHECKED=$((CHECKED + 1))

  key="$(key_for_path "$path")"
  if [ -z "$key" ]; then
    report error "$path: has a gitlink but no entry in .gitmodules (a fresh clone cannot initialise it)"
    continue
  fi
  url="$(git config -f "$GITMODULES" "$key.url" 2>/dev/null || true)"
  branch="$(git config -f "$GITMODULES" "$key.branch" 2>/dev/null || true)"
  case "$url" in
    https://*) ;;
    *)
      report error "$path: URL '$url' is not an https:// URL (a fresh clone usually has no ssh key)"
      continue
      ;;
  esac

  check_pin "$path" "$sha" "$url" "$branch" || true
done < <(git -C "$PROJECT_DIR" ls-files --stage)

# .gitmodules entries without a gitlink are dead configuration
if [ -z "$ONLY_PATHS" ]; then
  while read -r key value; do
    case "$SEEN_PATHS" in
      *"|$value|"*) ;;
      *) report warning "${key%.path}: .gitmodules lists '$value' but this repository has no such gitlink" ;;
    esac
  done < <(git config -f "$GITMODULES" --get-regexp '^submodule\..*\.path$' 2>/dev/null)
fi

echo ""
echo "Checked $CHECKED submodule pin(s): $ERRORS error(s), $WARNINGS warning(s)"

if [ "$ERRORS" -gt 0 ]; then
  exit 1
fi
if [ "$STRICT" = true ] && [ "$WARNINGS" -gt 0 ]; then
  exit 1
fi
exit 0
