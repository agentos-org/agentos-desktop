"""Local macOS Harness build cache. Engine binaries use Harness's own cache."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys


def sha(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def key(*values):
    return hashlib.sha256(json.dumps(values, sort_keys=True).encode()).hexdigest()


def files(root, names):
    """Walk only regular files. A staged symlink must never be a cache hit."""
    for name in sorted(names):
        path = root / name
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink in Harness output: {path}")
        if path.is_dir():
            yield from files(root, [name + "/" + entry for entry in os.listdir(path)])
        elif path.is_file():
            yield name, path
        else:
            raise ValueError(f"Missing or invalid Harness output: {path}")


def checksums(root):
    names = ["server", "ui", "source-revision", "contract-version"]
    with (root / "SHA256SUMS.tmp").open("w") as out:
        for name, path in sorted(files(root, names)):
            out.write(f"{sha(path)}  {name}\n")
    (root / "SHA256SUMS.tmp").replace(root / "SHA256SUMS")


def fingerprint(root, names):
    # Include names and permissions so deletion, injection and lost +x invalidate.
    return key([(name, path.stat().st_mode, sha(path)) for name, path in files(root, names)])


def inputs(project, platform, node):
    root = project / "packages/agentos-harness"

    def git(*args):
        return subprocess.check_output(["git", "-C", root, *args]).decode()

    paths = git("ls-files", "-z", "--cached", "--others", "--exclude-standard",
                "--", "lib", "pubspec*", "web").split("\0")
    dart, ui = {}, {}
    for name in paths:
        if not name or name.startswith(("web/test/", "web/server/test/")):
            continue
        target = ui if name.startswith("web/") and not name.startswith("web/server/") else dart
        path = root / name
        if path.is_file():
            target[name] = sha(path)
    for path in (root / "web").glob(".env*"):
        if path.is_file():
            ui[path.name] = sha(path)
    for name in ("pubspec_overrides.yaml", "web/server/pubspec_overrides.yaml"):
        if (root / name).is_file():
            dart[name] = sha(root / name)

    env = os.environ
    dart_version = subprocess.check_output([env.get("HARNESS_DART_BIN") or "dart", "--version"],
                                           stderr=subprocess.STDOUT).decode().strip()
    node_key = key(platform, sha(node), sha(node.parent.parent / "LICENSE"))
    pnpm = env.get("HARNESS_PNPM_BIN") or "pnpm"
    vite = {k: v for k, v in env.items() if k.startswith("VITE_") or k == "NODE_ENV"}
    rust = {k: v for k, v in env.items() if k.startswith(("CARGO_PROFILE_", "CARGO_TARGET_"))
            or k in ("RUSTFLAGS", "CARGO_ENCODED_RUSTFLAGS", "RUSTUP_TOOLCHAIN", "MACOSX_DEPLOYMENT_TARGET")}
    revision = git("rev-parse", "HEAD").strip()
    dirty = git("status", "--porcelain", "--ignore-submodules=none")
    recipe = key(platform, sha(project / "scripts/build_harness.sh"),
                 sha(root / "tool/build_agentos_bundle.sh"))
    result = {
        "dart": key(recipe, dart, dart_version, env.get("PUB_HOSTED_URL", "https://pub.dev")),
        "ui": key(recipe, ui, node_key, pnpm, vite),
        "rust": key(platform, rust),
        "deepseek": key(node_key, pnpm, sha(root / "tool/materialize_node_runtime.mjs"),
                        sha(project / "scripts/materialize_harness_node_runtime.mjs")),
        "revision": revision,
    }
    if env.get("HARNESS_SERVER_BUNDLE"):
        result["dart"] = None
    overrides = ("HARNESS_CODEX_APP_SERVER_BIN", "HARNESS_CODEX_RELAY_BIN",
                 "HARNESS_DEEPSEEK_RUNTIME_DIR", "HARNESS_VENDOR_ARTIFACTS_DIR")
    if dirty or not result["dart"] or any(env.get(k) for k in overrides):
        result["bundle"] = None
    else:
        result["bundle"] = key(result)
    return result


PARTS = {"dart": ["bundle/bin", "bundle/lib"], "ui": ["bundle/ui"],
         "bundle": ["bundle/vendor", "bundle/node", "bundle/node-LICENSE"]}


def valid_metadata(stage, output, revision):
    for root in (stage, output):
        if (root / "source-revision").read_text().strip() != revision:
            return False
        if (root / "contract-version").read_text().strip() != "remote-harness-v3":
            return False
    if not (output / "server/bundle/bin/server").is_file() or not (output / "ui/index.html").is_file():
        return False
    return {p.name for p in (stage / "bundle").iterdir()} == {
        "bin", "lib", "ui", "vendor", "node", "node-LICENSE"}


def matches(old, current, stage, output, part):
    if not current[part] or old.get("inputs", {}).get(part) != current[part]:
        return False
    try:
        if part == "bundle":
            if not valid_metadata(stage, output, current["revision"]):
                return False
            if old.get("checksums") != sha(output / "SHA256SUMS"):
                return False
        return old["outputs"][part] == fingerprint(stage, PARTS[part])
    except (KeyError, TypeError, OSError, ValueError):
        return False


def plan(manifest, work, current, stage, output):
    (work / "inputs.json").write_text(json.dumps(current))
    for profile in ("rust", "deepseek"):
        (work / profile).write_text(current[profile])
    try:
        old = json.loads(manifest.read_text())
        if not isinstance(old, dict) or not isinstance(old.get("inputs"), dict):
            old = {}
    except (OSError, ValueError):
        old = {}
    if os.getenv("HARNESS_FORCE_REBUILD") == "1":
        old = {}
    for part in PARTS:
        if part == "bundle" and not all((work / p).exists() for p in ("dart", "ui")):
            continue
        if matches(old, current, stage, output, part):
            (work / part).touch()
            print(f"==> Harness cache hit: {part}")


def record(work, current, stage, output):
    if current != json.loads((work / "inputs.json").read_text()):
        raise SystemExit("Harness inputs changed while building. Please rebuild.")
    outputs = {p: fingerprint(stage, names) for p, names in PARTS.items() if current[p]}
    data = {"inputs": current, "outputs": outputs, "checksums": sha(output / "SHA256SUMS")}
    (work / "manifest.json").write_text(json.dumps(data, indent=2))


if __name__ == "__main__":
    if sys.argv[1] == "checksums":
        checksums(Path(sys.argv[2]))
    else:
        action, project, platform, node, work, stage = sys.argv[1:]
        project, work = Path(project), Path(work)
        manifest = project / "build/harness" / f"{platform}.json"
        output = project / "build/harness" / platform
        current = inputs(project, platform, Path(node))
        if action == "plan":
            plan(manifest, work, current, Path(stage), output)
        elif action == "record":
            record(work, current, Path(stage), output)
        else:
            raise SystemExit(f"Unknown cache action: {action}")
