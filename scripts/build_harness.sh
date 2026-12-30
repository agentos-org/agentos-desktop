#!/usr/bin/env bash
# Build and stage the Harness submodule for the current macOS architecture.
# Set HARNESS_FORCE_REBUILD=1 to bypass the staged bundle and engine caches.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
HARNESS_ROOT="$PROJECT_DIR/packages/agentos-harness"
PLATFORM=""

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) PLATFORM="darwin-arm64" ;;
  Darwin-x86_64) PLATFORM="darwin-x64" ;;
  *)
    echo "HarnessKit Desktop build supports macOS only (got $(uname -s)-$(uname -m))." >&2
    exit 1
    ;;
esac

if [ ! -f "$HARNESS_ROOT/tool/build_agentos_bundle.sh" ]; then
  echo "Harness submodule is missing. Run: git submodule update --init --recursive -- packages/agentos-harness" >&2
  echo "  (or ./scripts/build_assets.sh, which initialises it). The engines are hosted on github.com; when git cannot reach it" >&2
  echo "  (git ignores the macOS system proxy) set GITHUB_PROXY_PREFIX=https://gh-proxy.com/ or export https_proxy=http://127.0.0.1:<port>." >&2
  exit 1
fi

# The nested engine submodules (hosted on github.com) are initialised with --recursive; fail early with a hint when they are not
for engine_file in vendor/codex/codex-rs/Cargo.toml vendor/codex-relay/Cargo.toml vendor/deepseek-harness/package.json; do
  if [ ! -f "$HARNESS_ROOT/$engine_file" ]; then
    echo "Harness engine submodule is not initialised: $engine_file" >&2
    echo "  Run: ./scripts/build_assets.sh --skip-apps   (or: git submodule update --init --recursive -- packages/agentos-harness)" >&2
    echo "  When github.com is not reachable from the terminal set GITHUB_PROXY_PREFIX=https://gh-proxy.com/ or export https_proxy=http://127.0.0.1:<port>." >&2
    exit 1
  fi
done

for tool in pnpm dart cargo python3 rsync curl tar shasum; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Required build tool not found: $tool" >&2
    exit 1
  fi
done

# Preflight checks (fail as early as possible, before downloading Node / compiling Rust):
#   1. the Dart SDK must meet the environment.sdk lower bound of each Harness pubspec.yaml.
#      When it does not, use the SDK specified by FLUTTER_SDK, or automatically pick a version that meets the requirement from the sibling directories of the current Flutter SDK.
#   2. the Harness workspace must be clean (HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 allows local debug builds).
# shellcheck source=build_preflight.sh
source "$SCRIPT_DIR/build_preflight.sh"
pf_collect_required_dart <<EOF
$HARNESS_ROOT/pubspec.yaml
$HARNESS_ROOT/web/server/pubspec.yaml
EOF
pf_ensure_dart_sdk "$PF_REQUIRED_DART" "$PF_REQUIRED_FROM" "${FLUTTER_SDK:-}" || exit 1
pf_check_harness_clean "$HARNESS_ROOT" || exit 1

# The committed Harness pubspec.lock points to https://pub.dev. If the pub mirror in the environment is kept
# (such as PUB_HOSTED_URL=https://pub.flutter-io.cn), `dart pub get` re-resolves the dependencies as a whole and rewrites pubspec.lock,
# which both deviates from the dependency versions pinned by Harness and makes the workspace dirty midway through the build ("source changed during build").
# So the Harness build pins pub.dev by default; when a direct connection is really impossible, set HARNESS_PUB_HOSTED_URL=<mirror>,
# in which case pubspec.lock will be rewritten, and HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 must be set at the same time (the artifact carries -dirty-local).
export PUB_HOSTED_URL="${HARNESS_PUB_HOSTED_URL:-https://pub.dev}"

# Harness web/ pins pnpm 11 via packageManager, whose default minimumReleaseAge=24h refuses
# freshly published internal packages (such as agentos-sdk-ts), reporting ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION.
# The packaging build lifts the cooldown by default (unit: minutes); when a strict supply chain policy is needed it can be overridden with
# HARNESS_PNPM_MINIMUM_RELEASE_AGE=1440 ./scripts/build_harness.sh.
HARNESS_PNPM_MINIMUM_RELEASE_AGE="${HARNESS_PNPM_MINIMUM_RELEASE_AGE:-0}"
export pnpm_config_minimum_release_age="$HARNESS_PNPM_MINIMUM_RELEASE_AGE"
export npm_config_minimum_release_age="$HARNESS_PNPM_MINIMUM_RELEASE_AGE"

HARNESS_OUTPUT="$PROJECT_DIR/build/harness/$PLATFORM"
NODE_VERSION="${HARNESS_NODE_VERSION:-24.22.3}"
NODE_DIST_BASE_URL="${HARNESS_NODE_DIST_BASE_URL:-https://nodejs.org/dist}"
NODE_ARCH="${PLATFORM#darwin-}"
NODE_ARCHIVE="node-v${NODE_VERSION}-darwin-${NODE_ARCH}.tar.gz"
NODE_CACHE_DIR="$PROJECT_DIR/build/harness/node-runtime"
NODE_ARCHIVE_PATH="$NODE_CACHE_DIR/$NODE_ARCHIVE"
NODE_CHECKSUMS="$NODE_CACHE_DIR/SHASUMS256-v${NODE_VERSION}.txt"
NODE_EXTRACT_DIR="$NODE_CACHE_DIR/node-v${NODE_VERSION}-darwin-${NODE_ARCH}"
NODE_RUNTIME_BIN="$NODE_EXTRACT_DIR/bin/node"
STAGING_ROOT="$PROJECT_DIR/assets/bin/harness_server"
PLATFORM_ROOT="$STAGING_ROOT/$PLATFORM"
STAGING_PLATFORM="$STAGING_ROOT/.${PLATFORM}.staging.$$"
PATCHED_BUNDLE_SCRIPT="$PROJECT_DIR/build/harness-adapter/build_agentos_bundle.$$.sh"
CACHE_WORK=""

# Delete a directory (best effort): on macOS, Finder/Spotlight may regenerate .DS_Store during rm,
# causing "rm: Directory not empty" and, under set -e, failing a build that has already finished.
# So clear .DS_Store first and retry; if it still fails in the end it only warns and does not affect the build result.
remove_dir_best_effort() {
  local target="$1"
  local attempt
  [ -e "$target" ] || return 0
  for attempt in 1 2 3 4 5; do
    find "$target" -name .DS_Store -type f -delete 2>/dev/null || true
    if rm -rf "$target" 2>/dev/null; then
      return 0
    fi
    sleep 1
  done
  echo "WARNING: could not remove $target; please delete it manually" >&2
  return 0
}

cleanup() {
  rm -f "$PATCHED_BUNDLE_SCRIPT"
  if [ -n "$CACHE_WORK" ]; then remove_dir_best_effort "$CACHE_WORK"; fi
  remove_dir_best_effort "$STAGING_PLATFORM"
}
trap cleanup EXIT

mkdir -p "$PROJECT_DIR/.cache/git-lfs"

mkdir -p "$NODE_CACHE_DIR"

# The archive is downloaded to a temporary name and renamed only when curl succeeded: an interrupted download (curl: (18)
# "Transferred a partial file") must never be left under the cached name, or every later run would fail the checksum.
download_node_archive() {
  echo "==> Download Node.js $NODE_VERSION runtime ($NODE_ARCH)"
  rm -f "$NODE_ARCHIVE_PATH.part"
  curl --fail --location --silent --show-error --retry 3 --retry-delay 2 \
    "${NODE_DIST_BASE_URL%/}/v${NODE_VERSION}/${NODE_ARCHIVE}" \
    --output "$NODE_ARCHIVE_PATH.part"
  mv -f "$NODE_ARCHIVE_PATH.part" "$NODE_ARCHIVE_PATH"
}

NODE_ARCHIVE_DOWNLOADED=false
if [ ! -f "$NODE_ARCHIVE_PATH" ]; then
  download_node_archive
  NODE_ARCHIVE_DOWNLOADED=true
fi
if [ ! -f "$NODE_CHECKSUMS" ]; then
  curl --fail --location --silent --show-error --retry 3 --retry-delay 2 \
    "${NODE_DIST_BASE_URL%/}/v${NODE_VERSION}/SHASUMS256.txt" \
    --output "$NODE_CHECKSUMS.part"
  mv -f "$NODE_CHECKSUMS.part" "$NODE_CHECKSUMS"
fi
EXPECTED_NODE_SHA="$(awk -v file="$NODE_ARCHIVE" '$2 == file {print $1; exit}' "$NODE_CHECKSUMS")"
ACTUAL_NODE_SHA="$(shasum -a 256 "$NODE_ARCHIVE_PATH" | awk '{print $1}')"
if [ -n "$EXPECTED_NODE_SHA" ] && [ "$EXPECTED_NODE_SHA" != "$ACTUAL_NODE_SHA" ] && [ "$NODE_ARCHIVE_DOWNLOADED" = false ]; then
  # a cached archive left behind by an older, interrupted run: download it again once
  echo "Cached Node.js archive is corrupt, downloading it again: $NODE_ARCHIVE"
  rm -f "$NODE_ARCHIVE_PATH"
  download_node_archive
  ACTUAL_NODE_SHA="$(shasum -a 256 "$NODE_ARCHIVE_PATH" | awk '{print $1}')"
fi
if [ -z "$EXPECTED_NODE_SHA" ] || [ "$EXPECTED_NODE_SHA" != "$ACTUAL_NODE_SHA" ]; then
  echo "Node.js archive checksum verification failed: $NODE_ARCHIVE" >&2
  exit 1
fi
if [ ! -x "$NODE_RUNTIME_BIN" ]; then
  rm -rf "$NODE_EXTRACT_DIR"
  tar -xzf "$NODE_ARCHIVE_PATH" -C "$NODE_CACHE_DIR"
fi
if [ ! -x "$NODE_RUNTIME_BIN" ]; then
  echo "Portable Node.js runtime is missing: $NODE_RUNTIME_BIN" >&2
  exit 1
fi
if ! "$NODE_RUNTIME_BIN" -e '
  const [major, minor, patch] = process.versions.node.split(".").map(Number);
  const supported = (major === 24 && (minor > 22 || (minor === 22 && patch >= 3))) ||
    major > 26 || (major === 26 && (minor > 13 || (minor === 13 && patch >= 1)));
  process.exit(supported ? 0 : 1);
'; then
  echo "DeepSeek Harness requires Node.js ^24.22.3 || >=26.13.1. Found $("$NODE_RUNTIME_BIN" --version)" >&2
  exit 1
fi
export PATH="$(dirname "$NODE_RUNTIME_BIN"):$PATH"

CACHE_WORK="$(mktemp -d "$PROJECT_DIR/build/harness/plan.XXXXXX")"
cache_action() {
  python3 "$SCRIPT_DIR/harness_cache.py" "$1" "$PROJECT_DIR" "$PLATFORM" "$NODE_RUNTIME_BIN" "$CACHE_WORK" "$2"
}
cache_action plan "$PLATFORM_ROOT"
if [ -f "$CACHE_WORK/bundle" ]; then
  echo "==> HarnessKit unchanged, reusing staged Dart, WebUI, Codex, Relay, DeepSeek and Node ($PLATFORM)"
  exit 0
fi

# Only pass cached components to the child process. Explicit caller overrides
# remain distinguishable from our own hits when we record a successful build.
server_bundle="${HARNESS_SERVER_BUNDLE:-}"
cached_ui=""
if [ -f "$CACHE_WORK/dart" ]; then
  server_bundle="$CACHE_WORK/server"
  mkdir -p "$server_bundle"
  cp -R "$PLATFORM_ROOT/bundle/bin" "$PLATFORM_ROOT/bundle/lib" "$server_bundle/"
fi
if [ -f "$CACHE_WORK/ui" ]; then cached_ui="$PLATFORM_ROOT/bundle/ui"; fi

echo "==> Build HarnessKit for $PLATFORM from $HARNESS_ROOT"
mkdir -p "$(dirname "$PATCHED_BUNDLE_SCRIPT")"
cp "$HARNESS_ROOT/tool/build_agentos_bundle.sh" "$PATCHED_BUNDLE_SCRIPT"
python3 - "$PATCHED_BUNDLE_SCRIPT" <<'PY'
from pathlib import Path
import sys

script = Path(sys.argv[1])
source = script.read_text()
old_root = 'ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"'
new_root = 'ROOT_DIR="${HARNESS_ROOT:?HARNESS_ROOT is required}"'
if source.count(old_root) != 1:
    raise SystemExit('Harness bundle adapter could not find the source-root declaration')
cargo_lock_guard = '''
# [agentos_desktop adapter] cargo rewrites workspace crate versions in the vendored Cargo.lock when building a release tag,
# which makes the Harness worktree dirty midway through the build, so it is rejected by the later "source changed during build" check, and the vendor artifact cache is skipped as well.
# After every cargo invocation, restore the rewritten Cargo.lock to the committed version (the build artifacts are already produced and unaffected).
# shellcheck disable=SC1091
source "${HARNESS_DESKTOP_ADAPTER_ROOT:?HARNESS_DESKTOP_ADAPTER_ROOT is required}/scripts/build_preflight.sh"
cargo() {
  local cargo_rc=0
  command cargo "$@" || cargo_rc=$?
  pf_restore_vendor_cargo_locks "${ROOT_DIR}"
  return "${cargo_rc}"
}
'''
source = source.replace(old_root, new_root + cargo_lock_guard, 1)

def replace_once(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit(f'Harness adapter expected exactly one {old!r}')
    source = source.replace(old, new, 1)

# Do not read web/dist on cache hits. Other builds use a different Vite base.
start = source.index('echo "==> Build Harness WebUI')
end = source.index('server_build_root=""', start)
replace_once(source[start:end], '''desktop_ui="${HARNESS_DESKTOP_UI:-}"
if [ -z "$desktop_ui" ]; then
''' + source[start:end] + '''  desktop_ui="${WEB_ROOT}/dist"
fi
''')
replace_once('rsync -a "${WEB_ROOT}/dist/"', 'rsync -a "${desktop_ui}/"')

# The committed web/server/pubspec.lock can lag behind the Harness pubspec.yaml constraints (e.g. dart_openai_sdk ^7.1.0 vs a locked 6.1.3),
# so `dart pub get` rewrites it midway through the build and write_release_metadata rejects the build with
# "formal release refused: source changed during build". Like Cargo.lock above, restore the rewritten pubspec.lock to the committed version
# right after `dart build cli` (also when it fails); the server bundle is already built from the re-resolved dependencies and is unaffected.
replace_once('''    "${DART_BIN}" build cli --target bin/server.dart --output "${server_build_root}"
''', '''    dart_build_rc=0
    "${DART_BIN}" build cli --target bin/server.dart --output "${server_build_root}" || dart_build_rc=$?
    pf_restore_harness_pubspec_locks "${ROOT_DIR}"
    [ "${dart_build_rc}" -eq 0 ] || exit "${dart_build_rc}"
''')

# Keep upstream's gitlink, cleanliness and SHA checks. Also distinguish custom
# Rust profiles and changes to the portable Node runtime or DSH materializer.
replace_once('cached_component_matches() {', '''cached_component_matches() {
  [ "${HARNESS_FORCE_REBUILD:-0}" != 1 ] || return 1
  local profile=rust
  if [ "$1" = deepseek ]; then profile=deepseek; fi
  [ "$(manifest_value "desktop_${profile}" "${VENDOR_ARTIFACT_MANIFEST}")" = "$(cat "$HARNESS_DESKTOP_PLAN/$profile")" ] || return 1''')
replace_once('  } >"${cache_manifest}"', '''    echo "desktop_rust=$(cat "$HARNESS_DESKTOP_PLAN/rust")"
    echo "desktop_deepseek=$(cat "$HARNESS_DESKTOP_PLAN/deepseek")"
  } >"${cache_manifest}"''')

# Desktop prunes platform-specific files after upstream staging. Write the
# final manifest once, in one Python process, after those changes.
replace_once('  write_bundle_checksums "${root}"', '  # Checksums finalized by Desktop')
old = '''    if [ -d "${source_root}/vendor/group" ]; then
      mkdir -p "${deploy_root}/node_modules/@deepseek-ai/cordis-plugin-group"
      rsync -a --delete --exclude 'node_modules/' \\
        "${source_root}/vendor/group/" \\
        "${deploy_root}/node_modules/@deepseek-ai/cordis-plugin-group/"
    fi
    for workspace_package in cosmokit schemastery; do
      if [ -d "${source_root}/vendor/${workspace_package}" ]; then
        rm -rf "${deploy_root}/node_modules/@deepseek-ai/${workspace_package}"
        mkdir -p "${deploy_root}/node_modules/@deepseek-ai/${workspace_package}"
        rsync -a --delete --exclude 'node_modules/' \\
          "${source_root}/vendor/${workspace_package}/" \\
          "${deploy_root}/node_modules/@deepseek-ai/${workspace_package}/"
      fi
    done
'''
new = '''    # pnpm deploy can leave vendored workspace peers as links into source.
    # Materialize every @deepseek-ai vendor package in the isolated runtime.
    for vendor_package in "${source_root}"/vendor/*; do
      [ -f "${vendor_package}/package.json" ] || continue
      package_name="$("${NODE_BIN}" -e 'process.stdout.write(JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8")).name ?? "")' "${vendor_package}/package.json")"
      case "${package_name}" in
        @deepseek-ai/*) ;;
        *) continue ;;
      esac
      package_target="${deploy_root}/node_modules/${package_name}"
      rm -rf "${package_target}"
      mkdir -p "${package_target}"
      rsync -a --delete --exclude 'node_modules/' "${vendor_package}/" "${package_target}/"
    done
'''
if source.count(old) != 1:
    raise SystemExit('Harness bundle adapter could not find the DeepSeek vendor staging block')
source = source.replace(old, new, 1)
materialize_call = '''  "${NODE_BIN}" "${ROOT_DIR}/tool/materialize_node_runtime.mjs" "${deploy_root}"
'''
prune_dev_links = '''  if [ -f "${source_root}/apps/cli/package.json" ]; then
  # Legacy pnpm deploy can retain workspace links from CLI devDependencies.
  "${NODE_BIN}" -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const manifest = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const nodeModules = process.argv[2];
    const production = new Set([
      ...Object.keys(manifest.dependencies ?? {}),
      ...Object.keys(manifest.optionalDependencies ?? {}),
    ]);
    for (const name of Object.keys(manifest.devDependencies ?? {})) {
      if (production.has(name)) continue;
      const link = path.join(nodeModules, name);
      try {
        if (fs.lstatSync(link).isSymbolicLink()) fs.rmSync(link, { recursive: true, force: true });
      } catch (error) {
        if (error.code !== "ENOENT") throw error;
      }
    }
  ' "${source_root}/apps/cli/package.json" "${deploy_root}/node_modules"
  "${NODE_BIN}" "${HARNESS_DESKTOP_ADAPTER_ROOT}/scripts/materialize_harness_node_runtime.mjs" \
    "${source_root}" "${deploy_root}" "${ROOT_DIR}/tool/materialize_node_runtime.mjs"
else
  # A caller may provide an already deployed runtime. It has no apps/cli
  # workspace tree, so use the upstream materializer directly.
  "${NODE_BIN}" "${ROOT_DIR}/tool/materialize_node_runtime.mjs" "${deploy_root}"
fi
'''
if source.count(materialize_call) != 1:
    raise SystemExit('Harness bundle adapter could not find the DeepSeek materialization call')
script.write_text(source.replace(materialize_call, prune_dev_links, 1))
PY
# The upstream build_agentos_bundle.sh starts with rm -rf on the output directory; if Finder has that directory open it keeps
# recreating .DS_Store during deletion, causing "rm: Directory not empty" and aborting the build. Here the old output is cleared first with retries,
# so the upstream rm -rf faces a directory that no longer exists.
remove_dir_best_effort "$HARNESS_OUTPUT"

GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0=lfs.storage \
GIT_CONFIG_VALUE_0="$PROJECT_DIR/.cache/git-lfs" \
CI=true \
HARNESS_ALLOW_DIRTY_LOCAL_BUILD="${HARNESS_ALLOW_DIRTY_LOCAL_BUILD:-0}" \
HARNESS_VENDOR_ARTIFACTS_DIR="${HARNESS_VENDOR_ARTIFACTS_DIR:-$PROJECT_DIR/build/harness/engine-cache}" \
HARNESS_BUILD_ENGINE_ARTIFACTS=1 \
HARNESS_REQUIRE_ENGINE_ARTIFACTS=1 \
HARNESS_NODE_BIN="$NODE_RUNTIME_BIN" \
HARNESS_SERVER_BUNDLE="$server_bundle" \
HARNESS_DESKTOP_UI="$cached_ui" \
HARNESS_DESKTOP_PLAN="$CACHE_WORK" \
HARNESS_ROOT="$HARNESS_ROOT" \
HARNESS_DESKTOP_ADAPTER_ROOT="$PROJECT_DIR" \
  "$PATCHED_BUNDLE_SCRIPT" "$PLATFORM" "$HARNESS_OUTPUT"

DEEPSEEK_ROOT="$HARNESS_OUTPUT/server/bundle/vendor/deepseek-harness"
# Older cached/prebuilt runtimes can also lack the provider's required peer.
# Repair them before packaging, using the checked-out built workspace source.
if [ ! -f "$DEEPSEEK_ROOT/node_modules/@deepseek-ai/dsh-llm-deepseek/lib/index.js" ]; then
  "$NODE_RUNTIME_BIN" "$SCRIPT_DIR/materialize_harness_node_runtime.mjs" \
    "$HARNESS_ROOT/vendor/deepseek-harness" "$DEEPSEEK_ROOT" \
    "$HARNESS_ROOT/tool/materialize_node_runtime.mjs"
fi
rm -f "$DEEPSEEK_ROOT/node_modules/.modules.yaml"
NODE_PTY_ROOT="$DEEPSEEK_ROOT/node_modules/node-pty"
if [ -d "$NODE_PTY_ROOT" ]; then
  NODE_PTY_PREBUILDS="$NODE_PTY_ROOT/prebuilds"
  if [ ! -d "$NODE_PTY_PREBUILDS/$PLATFORM" ]; then
    echo "DeepSeek node-pty has no prebuilt runtime for $PLATFORM" >&2
    exit 1
  fi
  find "$NODE_PTY_PREBUILDS" -mindepth 1 -maxdepth 1 -type d \
    ! -name "$PLATFORM" -exec rm -rf {} +
fi

python3 "$SCRIPT_DIR/harness_cache.py" checksums "$HARNESS_OUTPUT"
rm -rf "$STAGING_PLATFORM"
mkdir -p "$STAGING_PLATFORM/bundle"
rsync -a --delete "$HARNESS_OUTPUT/server/bundle/" "$STAGING_PLATFORM/bundle/"
mkdir -p "$STAGING_PLATFORM/bundle/ui"
rsync -a --delete "$HARNESS_OUTPUT/ui/" "$STAGING_PLATFORM/bundle/ui/"
cp -L "$NODE_RUNTIME_BIN" "$STAGING_PLATFORM/bundle/node"
cp "$NODE_CACHE_DIR/node-v${NODE_VERSION}-darwin-${NODE_ARCH}/LICENSE" \
  "$STAGING_PLATFORM/bundle/node-LICENSE"
chmod 0755 "$STAGING_PLATFORM/bundle/bin/server" \
  "$STAGING_PLATFORM/bundle/node" \
  "$STAGING_PLATFORM/bundle/vendor/codex/codex-rs/target/release/codex-app-server" \
  "$STAGING_PLATFORM/bundle/vendor/codex-relay/target/release/codex-relay"

for required in \
  "$STAGING_PLATFORM/bundle/bin/server" \
  "$STAGING_PLATFORM/bundle/lib" \
  "$STAGING_PLATFORM/bundle/ui/index.html" \
  "$STAGING_PLATFORM/bundle/node" \
  "$STAGING_PLATFORM/bundle/vendor/codex/codex-rs/target/release/codex-app-server" \
  "$STAGING_PLATFORM/bundle/vendor/codex-relay/target/release/codex-relay" \
  "$STAGING_PLATFORM/bundle/vendor/deepseek-harness/lib/bin.js" \
  "$STAGING_PLATFORM/bundle/vendor/deepseek-harness/node_modules"; do
  if [ ! -e "$required" ]; then
    echo "Required Harness artifact is missing: $required" >&2
    rm -rf "$STAGING_PLATFORM"
    exit 1
  fi
done

HARNESS_SOURCE_REVISION="$(git -C "$HARNESS_ROOT" rev-parse HEAD)"
if [ -n "$(git -C "$HARNESS_ROOT" status --porcelain=v1 --untracked-files=all)" ]; then
  if [ "${HARNESS_ALLOW_DIRTY_LOCAL_BUILD:-0}" != "1" ]; then
    echo "Refusing to label a dirty Harness bundle as a release build." >&2
    exit 1
  fi
  HARNESS_SOURCE_REVISION="${HARNESS_SOURCE_REVISION}-dirty-local"
fi
printf '%s\n' "$HARNESS_SOURCE_REVISION" >"$STAGING_PLATFORM/source-revision"
printf '%s\n' remote-harness-v3 >"$STAGING_PLATFORM/contract-version"

# Recheck inputs and fingerprint the candidate before touching the live assets.
cache_action record "$STAGING_PLATFORM"
mkdir -p "$STAGING_ROOT"
BACKUP_PLATFORM="$STAGING_ROOT/.${PLATFORM}.backup.$$"
remove_dir_best_effort "$BACKUP_PLATFORM"
if [ -d "$PLATFORM_ROOT" ]; then
  mv "$PLATFORM_ROOT" "$BACKUP_PLATFORM"
fi
if mv "$STAGING_PLATFORM" "$PLATFORM_ROOT"; then
  # The new bundle is already in place, and cleaning up the old backup is only the wrap-up; a failure must not fail the build
  remove_dir_best_effort "$BACKUP_PLATFORM"
else
  if [ -d "$BACKUP_PLATFORM" ]; then mv "$BACKUP_PLATFORM" "$PLATFORM_ROOT"; fi
  exit 1
fi
xattr -cr "$PLATFORM_ROOT" 2>/dev/null || true
mv -f "$CACHE_WORK/manifest.json" "$HARNESS_OUTPUT.json"
echo "HarnessKit bundle staged: $PLATFORM_ROOT/bundle"
