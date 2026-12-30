#!/bin/bash
# generate_components_json.sh
# Generate build/COMPONENTS.json: a machine-readable snapshot of every component in assets/bin,
# its version, source commit, build stamp and state. Used for internal tracing and diagnostics;
# does not affect the build or the app itself. Non-fatal: failures are reported but do not block
# the build.
#
# Usage: bash scripts/generate_components_json.sh
#   The output is written to build/COMPONENTS.json (git-ignored).
#
# Compatible with the macOS default bash 3.2.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR" || exit 1

# shellcheck source=lib/src_layout.sh
source "$SCRIPT_DIR/lib/src_layout.sh"

STAMP_DIR="${AGENTOS_STAMP_DIR:-${PROJECT_DIR}/build/setup-stamps}"
OUTPUT_DIR="$PROJECT_DIR/build"
OUTPUT_FILE="$OUTPUT_DIR/COMPONENTS.json"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# app_version: read version from pubspec.yaml
app_version() {
  grep '^version:' "$PROJECT_DIR/pubspec.yaml" 2>/dev/null | head -1 | awk '{print $2}' | tr -d "'" | tr -d '"'
}

# flutter_versions: get Flutter/Dart version as JSON fragment
flutter_versions() {
  local flutter_json
  flutter_json="$(flutter --version --machine 2>/dev/null)" || true
  if [ -n "$flutter_json" ]; then
    local fv dv ch
    fv="$(echo "$flutter_json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("frameworkVersion",""))' 2>/dev/null)" || fv=""
    dv="$(echo "$flutter_json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("dartSdkVersion","").split(" ")[0])' 2>/dev/null)" || dv=""
    ch="$(echo "$flutter_json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("channel",""))' 2>/dev/null)" || ch=""
    echo "\"flutter\": \"$fv\", \"dart\": \"$dv\", \"channel\": \"$ch\""
  else
    echo "\"flutter\": \"\", \"dart\": \"\", \"channel\": \"\""
  fi
}

# detect_platform: darwin-arm64, darwin-x64, windows-x64
detect_platform() {
  case "$(uname -s)" in
    Darwin)
      case "$(uname -m)" in
        arm64) echo "darwin-arm64" ;;
        *)     echo "darwin-x64" ;;
      esac
      ;;
    MINGW*|MSYS*|CYGWIN*) echo "windows-x64" ;;
    Linux)
      case "$(uname -m)" in
        aarch64) echo "linux-arm64" ;;
        *)       echo "linux-x64" ;;
      esac
      ;;
    *) echo "unknown" ;;
  esac
}

# read_stamp <key>: read the stamp file content
read_stamp() {
  local file="$STAMP_DIR/$1.stamp"
  [ -f "$file" ] && cat "$file" 2>/dev/null || echo ""
}

# submodule_describe <path>: try to get a tag description from a submodule
submodule_describe() {
  local dir="$PROJECT_DIR/$1"
  [ -d "$dir/.git" ] || [ -f "$dir/.git" ] || { echo ""; return; }
  git -C "$dir" describe --tags 2>/dev/null || git -C "$dir" rev-parse --short HEAD 2>/dev/null || echo ""
}

# submodule_head <path>: get HEAD commit of a submodule
submodule_head() {
  local dir="$PROJECT_DIR/$1"
  [ -d "$dir/.git" ] || [ -f "$dir/.git" ] || { echo ""; return; }
  git -C "$dir" rev-parse HEAD 2>/dev/null || echo ""
}

# json_escape <string>: escape a string for safe JSON embedding
json_escape() {
  echo "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read().strip()))' 2>/dev/null || echo "\"$1\""
}

# ots_version_from_server_json <name>: read the version from server.json
ots_version_from_server_json() {
  local file="$PROJECT_DIR/assets/bin/opentool-server/$1/server.json"
  [ -f "$file" ] || { echo ""; return; }
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$file" 2>/dev/null || echo ""
}

# ots_version_from_ots <name> <platform>: read the tag from a built .ots file
ots_version_from_ots() {
  local file="$PROJECT_DIR/assets/bin/opentool-server/$1/$2/server.ots"
  [ -f "$file" ] || { echo ""; return; }
  python3 - "$file" <<'PY' 2>/dev/null || echo ""
import json, sys, zipfile
try:
    with zipfile.ZipFile(sys.argv[1]) as z:
        print(json.loads(z.read("Opentoolfile.json")).get("tag") or "")
except Exception:
    pass
PY
}

# ---------------------------------------------------------------------------
# Collect component information
# ---------------------------------------------------------------------------

PLATFORM="$(detect_platform)"
APP_VER="$(app_version)"
GENERATED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

# Build the JSON using python3 for correctness
python3 - "$PROJECT_DIR" "$PLATFORM" "$APP_VER" "$GENERATED_AT" "$STAMP_DIR" <<'PYEOF'
import json, os, sys, subprocess, zipfile, re
from pathlib import Path

project_dir = sys.argv[1]
platform = sys.argv[2]
app_version = sys.argv[3]
generated_at = sys.argv[4]
stamp_dir = sys.argv[5]

assets_bin = os.path.join(project_dir, "assets", "bin")

def read_stamp(key):
    f = os.path.join(stamp_dir, f"{key}.stamp")
    if os.path.isfile(f):
        return open(f).read().strip()
    return ""

def submodule_head(rel_path):
    d = os.path.join(project_dir, rel_path)
    git_marker = os.path.join(d, ".git")
    if not (os.path.isdir(git_marker) or os.path.isfile(git_marker)):
        return ""
    try:
        return subprocess.check_output(["git", "-C", d, "rev-parse", "HEAD"],
                                       stderr=subprocess.DEVNULL).decode().strip()
    except Exception:
        return ""

def submodule_describe(rel_path):
    d = os.path.join(project_dir, rel_path)
    git_marker = os.path.join(d, ".git")
    if not (os.path.isdir(git_marker) or os.path.isfile(git_marker)):
        return ""
    try:
        return subprocess.check_output(["git", "-C", d, "describe", "--tags"],
                                       stderr=subprocess.DEVNULL).decode().strip()
    except Exception:
        try:
            return subprocess.check_output(["git", "-C", d, "rev-parse", "--short", "HEAD"],
                                           stderr=subprocess.DEVNULL).decode().strip()
        except Exception:
            return ""

def dir_exists_with_content(path, min_files=1):
    if not os.path.isdir(path):
        return False
    count = 0
    for root, dirs, files in os.walk(path):
        count += len(files)
        if count >= min_files:
            return True
    return False

def ots_built_version(ots_path):
    if not os.path.isfile(ots_path):
        return ""
    try:
        with zipfile.ZipFile(ots_path) as z:
            return json.loads(z.read("Opentoolfile.json")).get("tag", "")
    except Exception:
        return ""

# -- Dart-compiled components --
dart_components = {
    "agent_server": "packages/liteagent_server_dart",
    "opentool-cli": "packages/opentool-util-cli",
    "opentool-daemon": "packages/opentool-util-daemon",
    "harness_server": "packages/agentos-harness",
}

components = {}

for key, src_path in dart_components.items():
    stamp = read_stamp(key)
    head = submodule_head(src_path)
    desc = submodule_describe(src_path)
    comp_dir = os.path.join(assets_bin, key)
    state = "present" if dir_exists_with_content(comp_dir) else "missing"
    components[key] = {
        "source": "submodule",
        "submodulePath": src_path,
        "sourceCommit": head,
        "sourceDescribe": desc,
        "stamp": stamp,
        "state": state,
    }

# -- OpenTool servers --
ots_names = ["file", "websearch", "markitdown", "crawler", "pty"]
for name in ots_names:
    server_json = os.path.join(assets_bin, "opentool-server", name, "server.json")
    declared_version = ""
    if os.path.isfile(server_json):
        try:
            declared_version = json.load(open(server_json))["version"]
        except Exception:
            pass

    ots_file = os.path.join(assets_bin, "opentool-server", name, platform, "server.ots")
    built_version = ots_built_version(ots_file)
    ots_exists = os.path.isfile(ots_file) and os.path.getsize(ots_file) > 1048576
    stamp = read_stamp(f"ots-{name}")

    state = "present" if ots_exists else "missing"
    if ots_exists and declared_version and built_version and declared_version != built_version:
        state = "tag-mismatch"

    components[f"opentool-server/{name}"] = {
        "source": "submodule",
        "declaredVersion": declared_version,
        "builtVersion": built_version,
        "stamp": stamp,
        "state": state,
    }

# -- Bundled apps --
manifest_path = os.path.join(assets_bin, "bundled_apps", "manifest.json")
app_ids = []
if os.path.isfile(manifest_path):
    try:
        mdata = json.load(open(manifest_path))
        app_ids = mdata.get("apps", []) + mdata.get("systemApps", [])
    except Exception:
        pass

app_src_paths = ["apps/agentos-chat", "apps/cory-text", "apps/fenn-files",
                 "apps/bret-browser", "apps/agentos-pet"]

bundled_apps_stamp = read_stamp("bundled_apps")
for app_id in app_ids:
    app_dir = os.path.join(assets_bin, "bundled_apps", app_id, platform)
    state = "present" if dir_exists_with_content(app_dir) else "missing"
    components[f"bundled_apps/{app_id}"] = {
        "source": "submodule",
        "stamp": bundled_apps_stamp,
        "state": state,
    }

# -- llama --
versions_env = os.path.join(project_dir, "scripts", "bin", "versions.env")
llama_tag = ""
if os.path.isfile(versions_env):
    for line in open(versions_env):
        if line.startswith("LLAMA_TAG="):
            llama_tag = line.strip().split("=", 1)[1]
            break

llama_dir = os.path.join(assets_bin, "llama")
llama_state = "present" if dir_exists_with_content(llama_dir, 2) else "missing"
components["llama"] = {
    "source": "download",
    "version": llama_tag,
    "state": llama_state,
}

# -- whisper, qwen3-tts (committed in git) --
for name in ["whisper", "qwen3-tts"]:
    comp_dir = os.path.join(assets_bin, name)
    state = "present" if dir_exists_with_content(comp_dir) else "missing"
    components[name] = {
        "source": "repository",
        "state": state,
    }

# -- Version drift detection --
version_notes = []

# Read pubspec.yaml dependency constraints
pubspec_path = os.path.join(project_dir, "pubspec.yaml")
pubspec_lock_path = os.path.join(project_dir, "pubspec.lock")

def read_pubspec_constraint(dep_name):
    """Read a dependency constraint from pubspec.yaml (simple version only)."""
    if not os.path.isfile(pubspec_path):
        return ""
    try:
        content = open(pubspec_path).read()
        m = re.search(rf'^\s*{re.escape(dep_name)}:\s*(\S+)', content, re.M)
        if m:
            return m.group(1).strip('"').strip("'")
    except Exception:
        pass
    return ""

def read_lock_version(dep_name):
    """Read a resolved version from pubspec.lock."""
    if not os.path.isfile(pubspec_lock_path):
        return ""
    try:
        content = open(pubspec_lock_path).read()
        # pubspec.lock YAML format: find the package, then its version
        pattern = rf'^\s*{re.escape(dep_name)}:\n.*?version:\s*"([^"]+)"'
        m = re.search(pattern, content, re.M | re.S)
        if m:
            return m.group(1)
    except Exception:
        pass
    return ""

checked_deps = ["opentool_daemon", "opentool_dart", "liteagent_sdk_dart",
                "agentos_kernel", "agentos_auth", "agentos_updater"]
for dep in checked_deps:
    constraint = read_pubspec_constraint(dep)
    lock_ver = read_lock_version(dep)
    if constraint and lock_ver:
        # Simple check: just note them for visibility
        version_notes.append({
            "package": dep,
            "constraint": constraint,
            "resolved": lock_ver,
        })

# Read OPENTOOL_BUNDLE_VERSION from scripts/.env if it exists
env_file = os.path.join(project_dir, "scripts", ".env")
opentool_bundle_ver = ""
if os.path.isfile(env_file):
    for line in open(env_file):
        if line.startswith("OPENTOOL_BUNDLE_VERSION="):
            opentool_bundle_ver = line.strip().split("=", 1)[1].strip('"').strip("'")
            break
if opentool_bundle_ver:
    version_notes.append({
        "package": "OPENTOOL_BUNDLE_VERSION",
        "constraint": opentool_bundle_ver,
        "resolved": opentool_bundle_ver,
    })

# -- Flutter / Dart versions --
flutter_info = {}
try:
    raw = subprocess.check_output(["flutter", "--version", "--machine"],
                                  stderr=subprocess.DEVNULL).decode()
    fdata = json.loads(raw)
    flutter_info = {
        "flutter": fdata.get("frameworkVersion", ""),
        "dart": fdata.get("dartSdkVersion", "").split(" ")[0],
        "channel": fdata.get("channel", ""),
    }
except Exception:
    flutter_info = {"flutter": "", "dart": "", "channel": ""}

# -- Assemble the output --
output = {
    "schemaVersion": 1,
    "generatedAt": generated_at,
    "appVersion": app_version,
    "platform": platform,
    "toolchain": flutter_info,
    "components": components,
    "versionNotes": version_notes,
}

os.makedirs(os.path.dirname(os.path.join(project_dir, "build", "COMPONENTS.json")), exist_ok=True)
with open(os.path.join(project_dir, "build", "COMPONENTS.json"), "w") as f:
    json.dump(output, f, indent=2, ensure_ascii=False)
    f.write("\n")

print(f"[generate_components_json] Written to build/COMPONENTS.json ({len(components)} components)")
PYEOF
