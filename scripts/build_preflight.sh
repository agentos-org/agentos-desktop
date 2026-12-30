#!/bin/bash
# build_preflight.sh
# Shared function library for pre-build checks (source only; do not execute directly)
#
# Referenced by build_macos.sh / build_harness.sh; catches two kinds of problems early, before the time-consuming build starts:
#   1. The Dart/Flutter SDK version is lower than the environment.sdk lower bound of some pubspec.yaml
#      (e.g. upstream raised the minimum SDK to 3.13.0 while the local machine still has Flutter 3.44 / Dart 3.12).
#      When the SDK is too old, it tries the SDK specified by --flutter-sdk / FLUTTER_SDK, or automatically looks for a satisfying version in the sibling
#      directories of the current Flutter SDK (e.g. .../flutter/flutter3.47.9) and adds it to PATH.
#   2. The packages/agentos-harness worktree is not clean. The Harness's own build_agentos_bundle.sh
#      rejects a dirty worktree in formal builds ("source revision will not be forged").
#      For local debugging, set HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 to allow it (the artifact revision will carry -dirty-local).
#
# Compatible with the default macOS bash 3.2 (no associative arrays / empty-array expansion), and with set -euo pipefail.

# --- Logging: reuse the caller's colored output if it defined log_*, otherwise fall back to plain echo ---------------
pf_info() {
  if declare -F log_info >/dev/null 2>&1; then log_info "$*"; else echo "[INFO] $*"; fi
}
pf_warn() {
  if declare -F log_warn >/dev/null 2>&1; then log_warn "$*"; else echo "[WARN] $*" >&2; fi
}
pf_ok() {
  if declare -F log_success >/dev/null 2>&1; then log_success "$*"; else echo "[OK] $*"; fi
}
pf_err() {
  if declare -F log_error >/dev/null 2>&1; then log_error "$*" >&2; else echo "[ERROR] $*" >&2; fi
}

# ============================================================================
# pf_version_ge: determine whether $1 >= $2 (dotted numeric versions, missing parts treated as 0, suffixes such as -beta ignored)
#   Returns 0 if $1 >= $2
# ============================================================================
pf_version_ge() {
  local IFS=.
  local a b
  read -r -a a <<< "$1"
  read -r -a b <<< "$2"
  local i x y
  for i in 0 1 2; do
    x="${a[$i]:-0}"
    y="${b[$i]:-0}"
    x="${x%%[!0-9]*}"
    y="${y%%[!0-9]*}"
    x="${x:-0}"
    y="${y:-0}"
    if [ "$((10#$x))" -gt "$((10#$y))" ]; then
      return 0
    fi
    if [ "$((10#$x))" -lt "$((10#$y))" ]; then
      return 1
    fi
  done
  return 0
}

# ============================================================================
# pf_pubspec_min_dart: print the lower bound (x.y.z) of environment.sdk in pubspec.yaml
#   Supports forms such as ^3.13.0 / ">=3.13.0 <4.0.0"; prints nothing if the file does not exist or nothing is declared
# ============================================================================
pf_pubspec_min_dart() {
  local pubspec="$1"
  [ -f "$pubspec" ] || return 0
  awk '
    /^environment:/ { in_env = 1; next }
    in_env && /^[^[:space:]#]/ { in_env = 0 }
    in_env && /^[[:space:]]+sdk:/ {
      line = $0
      sub(/^[[:space:]]+sdk:[[:space:]]*/, "", line)
      if (match(line, /[0-9]+\.[0-9]+(\.[0-9]+)?/)) {
        v = substr(line, RSTART, RLENGTH)
        if (split(v, parts, ".") == 2) v = v ".0"
        print v
      }
      exit
    }
  ' "$pubspec"
}

# ============================================================================
# pf_path_dep_pubspecs: recursively print the pubspec.yaml paths of <project_dir> and all its local path dependencies
#   Args: $1 = project directory; $2 = (internal use) list of visited directories
# ============================================================================
pf_path_dep_pubspecs() {
  local project_dir
  project_dir="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
  local visited="${2:-}"
  case "$visited" in
    *"|${project_dir}|"*) return 0 ;;
  esac
  visited="${visited}|${project_dir}|"

  local pubspec="$project_dir/pubspec.yaml"
  [ -f "$pubspec" ] || return 0
  echo "$pubspec"

  local line rel_path dep_dir
  while IFS= read -r line; do
    case "$line" in
      *path:*)
        rel_path="$(echo "$line" | sed 's/.*path:[[:space:]]*//' | sed 's/[[:space:]]*$//' | tr -d "'" | tr -d '"')"
        [ -n "$rel_path" ] || continue
        dep_dir="$(cd "$project_dir" && cd "$rel_path" 2>/dev/null && pwd -P)" || continue
        pf_path_dep_pubspecs "$dep_dir" "$visited"
        ;;
    esac
  done < "$pubspec"
  return 0
}

# ============================================================================
# pf_collect_required_dart: read pubspec.yaml paths line by line from stdin and take the highest SDK lower bound
#   The result is written to the global variables PF_REQUIRED_DART / PF_REQUIRED_FROM
#   Usage: pf_collect_required_dart <<< "$pubspec_list"   (do not use a pipe, otherwise the global variables are lost)
# ============================================================================
pf_collect_required_dart() {
  PF_REQUIRED_DART="0.0.0"
  PF_REQUIRED_FROM=""
  local file ver
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    ver="$(pf_pubspec_min_dart "$file")"
    if [ -n "$ver" ] && ! pf_version_ge "$PF_REQUIRED_DART" "$ver"; then
      PF_REQUIRED_DART="$ver"
      PF_REQUIRED_FROM="$file"
    fi
  done
  return 0
}

# ============================================================================
# pf_active_dart_version: print the version (x.y.z) of the dart on PATH; return 1 if not installed
# ============================================================================
pf_active_dart_version() {
  command -v dart >/dev/null 2>&1 || return 1
  local out
  out="$(dart --version 2>&1)" || true
  if [[ "$out" =~ ([0-9]+\.[0-9]+\.[0-9]+) ]]; then
    echo "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

# ============================================================================
# pf_sdk_dart_version: read the version of the Dart bundled in a Flutter SDK directory (prints nothing for an SDK that has never been run and has no cache)
# ============================================================================
pf_sdk_dart_version() {
  local version_file="$1/bin/cache/dart-sdk/version"
  [ -f "$version_file" ] || return 0
  tr -d '[:space:]' < "$version_file"
}

# ============================================================================
# pf_use_flutter_sdk: put the specified Flutter SDK at the front of PATH (affects only the current script and its subprocesses)
# ============================================================================
pf_use_flutter_sdk() {
  local sdk_root="$1"
  export PATH="$sdk_root/bin:$PATH"
  if [ -n "${FLUTTER_ROOT:-}" ]; then
    export FLUTTER_ROOT="$sdk_root"
  fi
}

# ============================================================================
# pf_find_flutter_sdk: find a Flutter SDK that satisfies the version requirement and print its root directory (prints nothing if not found)
#   Search scope: sibling directories of the directory holding the current flutter + FLUTTER_SDK_SEARCH_DIRS (colon-separated)
#   Among multiple candidates, pick the one with the highest bundled Dart version
#   Args: $1 = minimum required Dart version
# ============================================================================
pf_find_flutter_sdk() {
  local required="$1"
  local search_dirs="${FLUTTER_SDK_SEARCH_DIRS:-}"

  local flutter_bin flutter_root
  flutter_bin="$(command -v flutter 2>/dev/null || true)"
  if [ -n "$flutter_bin" ]; then
    flutter_root="$(cd "$(dirname "$flutter_bin")/.." 2>/dev/null && pwd -P)" || flutter_root=""
    if [ -n "$flutter_root" ]; then
      search_dirs="$(dirname "$flutter_root"):${search_dirs}"
    fi
  fi

  local best="" best_ver="0.0.0"
  local dir cand ver
  while IFS= read -r dir; do
    [ -n "$dir" ] && [ -d "$dir" ] || continue
    for cand in "$dir"/*/; do
      cand="${cand%/}"
      [ -x "$cand/bin/flutter" ] || continue
      ver="$(pf_sdk_dart_version "$cand")"
      [ -n "$ver" ] || continue
      pf_version_ge "$ver" "$required" || continue
      if pf_version_ge "$ver" "$best_ver"; then
        best="$cand"
        best_ver="$ver"
      fi
    done
  done <<< "$(echo "$search_dirs" | tr ':' '\n')"

  if [ -n "$best" ]; then
    echo "$best"
  fi
  return 0
}

# ============================================================================
# pf_ensure_dart_sdk: make sure the Dart on PATH satisfies the requirement; switch to a suitable Flutter SDK if necessary
#   Args: $1=required minimum Dart version  $2=the pubspec the requirement comes from  $3=explicitly specified Flutter SDK directory (may be empty)
#   Returns: 0 satisfied; 1 not satisfied (remediation guidance has been printed)
# ============================================================================
pf_ensure_dart_sdk() {
  local required="$1"
  local from="${2:-}"
  local explicit="${3:-}"

  if [ -n "$explicit" ]; then
    if [ ! -x "$explicit/bin/flutter" ]; then
      pf_err "The specified Flutter SDK is invalid (not found: $explicit/bin/flutter)"
      return 1
    fi
    explicit="$(cd "$explicit" && pwd -P)"
    pf_use_flutter_sdk "$explicit"
    pf_info "Using the specified Flutter SDK: $explicit"
  fi

  local current
  current="$(pf_active_dart_version || true)"
  if [ -n "$current" ] && pf_version_ge "$current" "$required"; then
    pf_ok "Dart SDK $current satisfies the build requirement (>= $required)"
    return 0
  fi

  if [ -z "$explicit" ]; then
    local found
    found="$(pf_find_flutter_sdk "$required")"
    if [ -n "$found" ]; then
      pf_warn "Current Dart SDK ${current:-not found} is below the build requirement $required, switching automatically to: $found (Dart $(pf_sdk_dart_version "$found"))"
      pf_use_flutter_sdk "$found"
      current="$(pf_active_dart_version || true)"
      if [ -n "$current" ] && pf_version_ge "$current" "$required"; then
        pf_ok "Dart SDK $current satisfies the build requirement (>= $required)"
        return 0
      fi
    fi
  fi

  pf_err "Dart SDK ${current:-not found} is below the build requirement $required"
  [ -n "$from" ] && pf_err "  Required by: $from"
  pf_err "  Install a Flutter stable that contains Dart >= $required, for example:"
  pf_err "    git clone --depth 1 --branch <flutter version> https://github.com/flutter/flutter.git <dir>"
  pf_err "  Then re-run with --flutter-sdk <dir> (or the environment variable FLUTTER_SDK=<dir>);"
  pf_err "  You can also place the new SDK next to the current Flutter SDK, the script will pick it up automatically."
  return 1
}

# ============================================================================
# pf_dart_project_has_build_hooks: determine whether the dependencies of a Dart project include a package that declares build/link hooks (native assets)
#   A package with hooks makes `dart build cli` produce a native library in bundle/lib, in which case lib should not be empty;
#   When there are no hooks (e.g. depending only on sqlite3 2.x and using the system libsqlite3 at runtime), an empty bundle/lib is normal.
#   Args: $1 = project directory (dart pub get must have been run; reads .dart_tool/package_config.json)
#   Returns: 0 has hooks, or cannot be determined (treated strictly); 1 confirmed to have no hooks
# ============================================================================
pf_dart_project_has_build_hooks() {
  local config="$1/.dart_tool/package_config.json"
  [ -f "$config" ] || return 0
  local rc=0
  python3 - "$config" <<'PY' || rc=$?
import json
import os
import sys
from urllib.parse import unquote, urlparse

try:
    config_path = os.path.abspath(sys.argv[1])
    base = os.path.dirname(config_path)
    with open(config_path, encoding="utf-8") as handle:
        config = json.load(handle)
    for package in config.get("packages", []):
        root_uri = package.get("rootUri", "")
        if root_uri.startswith("file://"):
            root = unquote(urlparse(root_uri).path)
        else:
            root = os.path.normpath(os.path.join(base, unquote(root_uri)))
        for hook in ("build.dart", "link.dart"):
            if os.path.isfile(os.path.join(root, "hook", hook)):
                sys.exit(0)
except Exception:
    sys.exit(2)
sys.exit(1)
PY
  # Only an explicit return of 1 from python (scan finished with no hooks at all) counts as "no hooks"; otherwise stay strict
  if [ "$rc" -eq 1 ]; then
    return 1
  fi
  return 0
}

# ============================================================================
# pf_restore_vendor_cargo_locks: restore Cargo.lock files in vendor submodules that cargo rewrote automatically
#   Codex release tags set the workspace version in Cargo.toml while the upstream Cargo.lock still records 0.0.0,
#   every cargo build rewrites Cargo.lock, making the Harness worktree dirty midway through the build:
#     - build_agentos_bundle.sh reports "formal release refused: source changed during build"
#     - the vendor artifact cache is skipped because "the source has been modified", so Codex has to be recompiled next time (about 1 hour)
#   Cargo.lock is a cargo-generated file; restoring it to the version committed in the submodule does not affect the already completed build artifacts.
#   Only restore Cargo.lock files that are "tracked and modified"; do not touch other files.
#   Args: $1 = harness root directory
# ============================================================================
pf_restore_vendor_cargo_locks() {
  local harness_root="$1"
  local vendor_dir top changed lock_path
  [ -d "$harness_root/vendor" ] || return 0
  for vendor_dir in "$harness_root"/vendor/*/; do
    vendor_dir="${vendor_dir%/}"
    [ -d "$vendor_dir" ] || continue
    # Only handle initialized standalone git repositories; otherwise git would resolve to the parent repository
    top="$(git -C "$vendor_dir" rev-parse --show-toplevel 2>/dev/null)" || continue
    [ "$(cd "$top" && pwd -P)" = "$(cd "$vendor_dir" && pwd -P)" ] || continue
    changed="$(git -C "$vendor_dir" diff --name-only -- '*Cargo.lock' 2>/dev/null)" || continue
    [ -n "$changed" ] || continue
    while IFS= read -r lock_path; do
      [ -n "$lock_path" ] || continue
      if git -C "$vendor_dir" checkout -- "$lock_path" 2>/dev/null; then
        pf_warn "Restored the lockfile rewritten by cargo: ${vendor_dir#"$harness_root"/}/$lock_path"
      fi
    done <<< "$changed"
  done
  return 0
}

# ============================================================================
# pf_restore_harness_pubspec_locks: restore pubspec.lock files in the Harness worktree that dart/flutter pub rewrote automatically
#   The Harness's committed pubspec.lock points to https://pub.dev; if the build machine has set a pub mirror
#   (e.g. PUB_HOSTED_URL=https://pub.flutter-io.cn), `dart pub get` considers the lockfile source mismatched,
#   re-resolves everything (upgrading dozens of dependencies) and rewrites pubspec.lock, making the Harness worktree dirty, after which
#   Harness refuses to build with "formal release refused: worktree is dirty" (the same applies to dirty state left over from a previous build).
#   pubspec.lock is a pub-generated file; restoring it to the committed version does not affect the sources; only restore pubspec.lock files that are "tracked and modified".
#   Args: $1 = harness root directory
# ============================================================================
pf_restore_harness_pubspec_locks() {
  local harness_root="$1"
  local changed lock_path
  changed="$(git -C "$harness_root" diff --name-only -- '*pubspec.lock' 2>/dev/null)" || return 0
  [ -n "$changed" ] || return 0
  while IFS= read -r lock_path; do
    [ -n "$lock_path" ] || continue
    if git -C "$harness_root" checkout -- "$lock_path" 2>/dev/null; then
      pf_warn "Restored the lockfile rewritten by pub: $lock_path (Harness)"
    fi
  done <<< "$changed"
  return 0
}

# ============================================================================
# pf_check_harness_clean: check in advance whether the packages/agentos-harness worktree is clean
#   Args: $1 = harness root directory
#   Returns: 0 clean / dirty tree allowed; 1 dirty and not allowed
#   Before checking, first restore Cargo.lock rewritten by cargo (see pf_restore_vendor_cargo_locks)
#   and pubspec.lock rewritten by pub (see pf_restore_harness_pubspec_locks).
# ============================================================================
pf_check_harness_clean() {
  local harness_root="$1"
  [ -d "$harness_root" ] || return 0
  if [ "$(git -C "$harness_root" rev-parse --is-inside-work-tree 2>/dev/null)" != "true" ]; then
    return 0
  fi

  pf_restore_vendor_cargo_locks "$harness_root"
  pf_restore_harness_pubspec_locks "$harness_root"

  local status
  status="$(git -C "$harness_root" status --porcelain=v1 --untracked-files=all 2>/dev/null)"
  if [ -z "$status" ]; then
    pf_ok "Harness submodule worktree is clean"
    return 0
  fi

  local line count=0
  local listing=""
  while IFS= read -r line; do
    count=$((count + 1))
    if [ "$count" -le 20 ]; then
      listing="${listing}    ${line}"$'\n'
    fi
  done <<< "$status"
  if [ "$count" -gt 20 ]; then
    listing="${listing}    ... ${count} item(s) in total"$'\n'
  fi

  if [ "${HARNESS_ALLOW_DIRTY_LOCAL_BUILD:-0}" = "1" ]; then
    pf_warn "Harness submodule worktree is dirty, HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 is set, the artifact revision will carry -dirty-local:"
    printf '%s' "$listing"
    return 0
  fi

  pf_err "Harness submodule worktree is dirty, Harness refuses to build (formal release refused: worktree is dirty):"
  printf '%s' "$listing" >&2
  pf_err "  Path: $harness_root"
  pf_err "  How to fix:"
  pf_err "    1) Restore to the pinned version:  git -C \"$harness_root\" checkout -- .   (and clean untracked files)"
  pf_err "    2) Local debugging only:      HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 re-run (the artifact revision carries -dirty-local, not usable for formal releases)"
  pf_err "  Note: do not bypass the version check by lowering the sdk lower bound in pubspec.yaml, dependency packages (e.g. opentool_daemon) also require a newer Dart."
  return 1
}
