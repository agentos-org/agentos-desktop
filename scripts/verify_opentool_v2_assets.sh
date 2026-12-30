#!/bin/bash
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)/assets/bin}"
PLATFORM="${2:-darwin-arm64}"
MANIFEST="$ROOT/opentool-server/manifest.$PLATFORM.json"
# The app finds the bundled opentool-server directory through manifest.json (written next to the platform manifest)
DISCOVERY_MANIFEST="$ROOT/opentool-server/manifest.json"

case "$PLATFORM" in
  darwin-arm64)
    DAEMON="$ROOT/opentool-daemon/$PLATFORM/opentoold"
    CLI="$ROOT/opentool-cli/$PLATFORM/opentool"
    ;;
  windows-x64)
    DAEMON="$ROOT/opentool-daemon/$PLATFORM/opentoold.exe"
    CLI="$ROOT/opentool-cli/$PLATFORM/opentool.exe"
    ;;
  *) echo "unsupported platform: $PLATFORM" >&2; exit 1 ;;
esac
for asset in "$DAEMON" "$CLI" "$MANIFEST" "$DISCOVERY_MANIFEST"; do [ -f "$asset" ] || { echo "missing: $asset" >&2; exit 1; }; done
case "$PLATFORM" in
  darwin-arm64)
    file "$DAEMON" | grep -q 'Mach-O 64-bit.*arm64'
    file "$CLI" | grep -q 'Mach-O 64-bit.*arm64'
    ;;
  windows-x64)
    file "$DAEMON" | grep -q 'PE32+.*x86-64'
    file "$CLI" | grep -q 'PE32+.*x86-64'
    ;;
esac

python3 - "$ROOT/opentool-server" "$PLATFORM" "$MANIFEST" <<'PY'
import hashlib, json, pathlib, sys
root, platform = pathlib.Path(sys.argv[1]).resolve(), sys.argv[2]
manifest = pathlib.Path(sys.argv[3]).resolve()
data = json.loads(manifest.read_text())
assert data['schemaVersion'] == 1 and data['bundleFamily'] == 'agentos-desktop'
assert data['bundleId'].endswith('-' + platform) and isinstance(data['items'], list)
for item in data['items']:
    target = (root / item['path']).resolve()
    assert root in target.parents and target.is_file()
    content = target.read_bytes()
    assert len(content) == item['size']
    assert 'sha256:' + hashlib.sha256(content).hexdigest() == item['digest']
print('OpenTool V2 assets verified')
PY
