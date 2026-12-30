#!/bin/bash
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)/assets/bin/opentool-server}"
PLATFORM="${2:-darwin-arm64}"
VERSION="${3:-0.5.3}"
OUTPUT="$ROOT/manifest.$PLATFORM.json"
TEMP="$OUTPUT.tmp.$$"

case "$PLATFORM" in darwin-arm64|windows-x64) ;; *) echo "unsupported platform: $PLATFORM" >&2; exit 1 ;; esac

printf '{\n  "schemaVersion": 1,\n  "bundleFamily": "agentos-desktop",\n  "bundleId": "agentos-desktop@%s-%s",\n  "items": [' \
  "$VERSION" "$PLATFORM" > "$TEMP"
first=true
while IFS= read -r file; do
  key="$(basename "$(dirname "$(dirname "$file")")")"
  case "$key" in *[!a-zA-Z0-9._-]*) echo "invalid builtin key: $key" >&2; exit 1 ;; esac
  relative="$key/$PLATFORM/server.ots"
  digest="$(shasum -a 256 "$file" | awk '{print $1}')"
  if stat -f%z "$file" >/dev/null 2>&1; then size="$(stat -f%z "$file")"; else size="$(stat -c%s "$file")"; fi
  if [ "$first" = false ]; then printf ',' >> "$TEMP"; fi
  first=false
  printf '\n    {"key":"%s","path":"%s","digest":"sha256:%s","size":%s}' \
    "$key" "$relative" "$digest" "$size" >> "$TEMP"
done < <(find "$ROOT" -mindepth 3 -maxdepth 3 -path "*/$PLATFORM/server.ots" -type f | LC_ALL=C sort)

printf '\n  ]\n}\n' >> "$TEMP"
mv "$TEMP" "$OUTPUT"
echo "generated $OUTPUT"

# The app locates the bundled opentool-server directory by manifest.json, so publish the same content under that name.
# OpenToolBuiltinSync still prefers manifest.<platform>.json when it exists.
ALIAS="$ROOT/manifest.json"
ALIAS_TEMP="$ALIAS.tmp.$$"
cp "$OUTPUT" "$ALIAS_TEMP"
mv "$ALIAS_TEMP" "$ALIAS"
echo "generated $ALIAS"
