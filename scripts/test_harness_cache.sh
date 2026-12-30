#!/usr/bin/env bash
# Exercise the real Desktop adapter and pinned Harness packager with tiny local
# Git repositories and stand-ins for the expensive compilers. No network needed.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) platform=darwin-arm64 ;;
  Darwin-x86_64) platform=darwin-x64 ;;
  *) echo "Skipping macOS Harness test"; exit 0 ;;
esac
tmp="$(mktemp -d "${TMPDIR:-/tmp}/harness-cache-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls"
unset HARNESS_SERVER_BUNDLE HARNESS_CODEX_APP_SERVER_BIN HARNESS_CODEX_RELAY_BIN \
  HARNESS_DEEPSEEK_RUNTIME_DIR HARNESS_VENDOR_ARTIFACTS_DIR HARNESS_FORCE_REBUILD \
  HARNESS_DART_BIN HARNESS_PNPM_BIN FLUTTER_SDK HARNESS_NODE_VERSION HARNESS_VENDOR_ARTIFACTS_UPDATE
root="$tmp/packages/agentos-harness"
vendor="$root/vendor"
runtime="build/harness/node-runtime"
node="node-v24.22.3-$platform"
mkdir -p scripts bin "$runtime/$node/bin" "$root"/{lib,web/src,web/server/bin,tool}
cp "$scripts"/{build_harness.sh,harness_cache.py,build_preflight.sh,materialize_harness_node_runtime.mjs} scripts/
cp "$scripts/../packages/agentos-harness/tool"/{build_agentos_bundle.sh,materialize_node_runtime.mjs} "$root/tool/"
touch "$runtime/$node/LICENSE" "$runtime/$node.tar.gz"
(cd "$runtime" && shasum -a 256 "$node.tar.gz" > SHASUMS256-v24.22.3.txt)
printf '#!/bin/bash\nexit 0\n' > "$runtime/$node/bin/node"
cat >bin/dart <<'EOF'
#!/bin/bash
set -eu
case "$1" in
  --version) echo 'Dart SDK version: 3.14.2 (stable)' ;;
  pub) exit 0 ;;
  build)
    echo dart >> "$CALLS"
    mkdir -p "$6/bundle/bin" "$6/bundle/lib"
    cp ../../lib/code.dart "$6/bundle/bin/server"
    chmod +x "$6/bundle/bin/server"
    touch "$6/bundle/lib/library" ;;
esac
EOF
cat >bin/pnpm <<'EOF'
#!/bin/bash
set -eu
case "$1" in
  install) mkdir -p node_modules ;;
  build) echo ui >> "$CALLS"; mkdir -p dist; cp src/page.ts dist/index.html ;;
  run)
    echo dsh >> "$CALLS"
    mkdir -p lib node_modules/@deepseek-ai/dsh-llm-deepseek/lib
    cp package.json lib/bin.js
    touch node_modules/@deepseek-ai/dsh-llm-deepseek/lib/index.js ;;
  *) exit 1 ;;
esac
EOF
cat >bin/cargo <<'EOF'
#!/bin/bash
set -eu
case "$3" in
  */codex-rs/*) name=codex-app-server ;;
  *) name=codex-relay ;;
esac
echo "$name" >> "$CALLS"
out="$(dirname "$3")/target/release"
mkdir -p "$out"
cp "$3" "$out/$name"
chmod +x "$out/$name"
EOF
chmod +x bin/* "$runtime/$node/bin/node"
commit_fixture() {
  git -C "$1" add .
  git -C "$1" commit -qm fixture
}
git init -q "$root"
printf 'environment:\n  sdk: ">=3.8.0 <4.0.0"\n' > "$root/pubspec.yaml"
cp "$root/pubspec.yaml" "$root/web/server/"
echo dart > "$root/lib/code.dart"
echo ui > "$root/web/src/page.ts"
touch "$root/web/package.json"
printf 'dist/\nnode_modules/\n' > "$root/.gitignore"
mkdir -p "$vendor"/{codex/codex-rs,codex-relay,deepseek-harness}
touch "$vendor"/{codex/codex-rs/Cargo.toml,codex-relay/Cargo.toml,deepseek-harness/package.json}
for name in codex codex-relay deepseek-harness; do
  git init -q "$vendor/$name"
  printf 'target/\nlib/\nnode_modules/\n' > "$vendor/$name/.gitignore"
  commit_fixture "$vendor/$name"
  printf '[submodule "%s"]\n path = vendor/%s\n url = ./%s\n' "$name" "$name" "$name" >> "$root/.gitmodules"
  git -C "$root" update-index --add --cacheinfo 160000 "$(git -C "$vendor/$name" rev-parse HEAD)" "vendor/$name"
done
commit_fixture "$root"
build() {
  : > "$CALLS"
  if ! bash scripts/build_harness.sh > log 2>&1 || [ "$(paste -sd, "$CALLS")" != "$1" ]; then
    cat log; echo "Expected $1, got $(paste -sd, "$CALLS")"; exit 1
  fi
  echo "PASS ${2:-$1}"
}
all=ui,dart,codex-app-server,codex-relay,dsh
bundle="assets/bin/harness_server/$platform/bundle"
build "$all" cold
build "" unchanged
grep -q 'HarnessKit unchanged' log
echo dirty > "$root/lib/code.dart"
HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 build dart dirty-local
grep -q -- '-dirty-local' "assets/bin/harness_server/$platform/source-revision"
echo changed > "$root/lib/code.dart"
commit_fixture "$root"
build dart
cmp "$root/lib/code.dart" "$bundle/bin/server"
echo changed > "$root/web/src/page.ts"
commit_fixture "$root"
build ui
cmp "$root/web/src/page.ts" "$bundle/ui/index.html"
for item in codex/codex-rs/Cargo.toml codex-relay/Cargo.toml deepseek-harness/package.json; do
  echo change >> "$vendor/$item"
  commit_fixture "$vendor/${item%%/*}"
  commit_fixture "$root"
  case "$item" in
    codex/*) build codex-app-server ;;
    codex-relay/*) build codex-relay ;;
    *) build dsh ;;
  esac
done
echo bad > "$bundle/ui/index.html"
build ui damaged-ui
echo bad > "$bundle/vendor/deepseek-harness/lib/bin.js"
build "" damaged-staging
cmp "$bundle/vendor/deepseek-harness/lib/bin.js" "$vendor/deepseek-harness/package.json"
HARNESS_CODEX_APP_SERVER_BIN="$tmp/bin/cargo" build "" explicit-override
cmp "$tmp/bin/cargo" "$bundle/vendor/codex/codex-rs/target/release/codex-app-server"
build "" restore-default
cmp "$vendor/codex/codex-rs/Cargo.toml" "$bundle/vendor/codex/codex-rs/target/release/codex-app-server"
echo corrupted > "build/harness/engine-cache/$platform/codex-relay"
echo corrupted > "build/harness/$platform/SHA256SUMS"
build codex-relay corrupted-engine-cache
echo changed >> "$runtime/$node/LICENSE"
build ui,dsh node-runtime
RUSTFLAGS=-Cdebuginfo=0 build codex-app-server,codex-relay rust-flags
HARNESS_FORCE_REBUILD=1 build "$all" forced
(cd "build/harness/$platform" && shasum -a 256 -c SHA256SUMS >/dev/null)
