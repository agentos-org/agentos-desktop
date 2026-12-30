# assets/bin

Native components that are bundled into AgentOS Desktop. This repository does **not** use Git LFS: a component is either
committed here as a plain file, fetched from its upstream project by a script, or built from source.

| Directory | What it is | In git | How to get it |
|---|---|---|---|
| `whisper/` | `whisper-server` (whisper.cpp, MIT) and a minimal LGPL `ffmpeg` helper, macOS arm64 and Windows x64 | yes | already here |
| `qwen3-tts/` | `qwen3-tts-server` (qwen3-tts.cpp, MIT; see the license note below), macOS arm64 and Windows x64 | yes | already here |
| `llama/` | llama.cpp `llama-server` and its libraries, taken unmodified from the upstream release | no | `scripts/update_llama_binaries.sh` (included in `scripts/setup.sh`) |
| `agent_server/` | LiteAgent server bundle | no | built from `packages/liteagent_server_dart` by `scripts/build_assets.sh` / `scripts/build_assets.ps1` (run by `scripts/setup.sh`) |
| `opentool-cli/`, `opentool-daemon/` | OpenTool CLI and daemon | no | built from `packages/opentool-util-cli` and `packages/opentool-util-daemon` by `scripts/build_assets.sh` / `scripts/build_assets.ps1` (run by `scripts/setup.sh`) |
| `opentool-server/` | OpenTool servers (`file`, `websearch`, `markitdown`, `crawler`, `pty`) as `.ots` packages | no | built from `packages/opentool-server-*` by `scripts/build_opentool_servers.sh` / `.ps1` (run by `scripts/setup.sh`), see [scripts/build_opentool_server.md](../../scripts/build_opentool_server.md) |
| `bundled_apps/` | Built-in apps (`agentos-chat`, `cory-text`, `fenn-files`, `bret-browser`, `harness`, ...) | metadata only | built from `apps/*` by `scripts/build_assets.sh` / `scripts/build_assets.ps1` (run by `scripts/setup.sh`) |
| `harness_server/` | HarnessKit server, Web UI, engines and Node runtime | no | built from `packages/agentos-harness` by `scripts/build_harness.sh` / `scripts/build_harness_windows.ps1` (run by `scripts/setup.sh`) |

Everything marked "no" is ignored by git on purpose (see `.gitignore`); only the small metadata files (`manifest.json`,
`app.json`, `icon.png`, `server.json`, `config.json`) that the app needs to recognise a component are tracked.

`./scripts/setup.sh` fills every directory marked "no" (see its `--help` for selecting parts; it always rebuilds what it sets up) and ends with a report of
which components really contain binaries. A directory that only holds the tracked metadata counts as missing. A component that exists but
was built from older submodule commits than the ones pinned now is marked `OUTDATED` together with the setup option that rebuilds it
(setup records the commits in `build/setup-stamps/`; components without a record are never marked).

`opentool-server/<name>/server.json` (tracked) declares the version of each server: setup builds the `.ots` under that version, and the tag
inside the `.ots` must match it (a mismatch is rebuilt). `opentool-server/manifest.<platform>.json` is generated from the `.ots` files and
declares no per-server version; the generator also writes the same content to `opentool-server/manifest.json`, which the app uses to locate the bundled server directory.

## Fetching llama.cpp

```bash
./scripts/update_llama_binaries.sh                 # the pinned release, for the platform(s) already present or this host
LLAMA_PLATFORMS="macos-arm64-metal windows-x64-vulkan" ./scripts/update_llama_binaries.sh
./scripts/update_llama_binaries.sh latest          # the newest upstream release (not pinned, no checksum)
```

The release tag is pinned in [`scripts/bin/versions.env`](../../scripts/bin/versions.env) (`LLAMA_TAG`) and every archive is
verified against the SHA-256 digests in [`scripts/bin/llama.lock`](../../scripts/bin/llama.lock). If github.com is slow or
blocked, set `GITHUB_PROXY_PREFIX` to a GitHub proxy prefix such as `https://gh-proxy.com/`.

## Building ffmpeg

`whisper-server --convert` needs an `ffmpeg` executable next to it. The one in `whisper/macos-arm64-metal/` is built from the
unmodified FFmpeg source with [`scripts/bin/build_ffmpeg.sh`](../../scripts/bin/build_ffmpeg.sh): an audio-only, LGPL-2.1-or-later
configuration without any external library (the exact `configure` line is recorded in
[`whisper/THIRD_PARTY_NOTICES.md`](whisper/THIRD_PARTY_NOTICES.md)). The script refuses to produce a GPL, version3 or nonfree build.

```bash
./scripts/bin/build_ffmpeg.sh                                    # macOS, native architecture
./scripts/bin/build_ffmpeg.sh --out assets/bin/whisper/windows-x64   # from an MSYS2 MINGW64 shell on Windows
```

The Windows `ffmpeg.exe` has **not been built and committed yet**; until it is, speech-to-text on Windows reports that ffmpeg is
missing unless an `ffmpeg.exe` is placed next to `whisper-server.exe`.

## License notes

Each tracked component directory carries its own `LICENSE` and `THIRD_PARTY_NOTICES.md`. See also the repository-level
[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).

The `qwen3-tts-server` executable is built from the MIT-licensed engine https://github.com/predict-woo/qwen3-tts.cpp plus an
HTTP server source file (`src/server.cpp`) from the fork https://github.com/khimaros/qwen3-tts.cpp, **which publishes no license
file**. The binaries are shipped with that risk acknowledged; the plan is to replace the server part with a compatible service
written on top of `qwen3tts_c_api`. If you redistribute AgentOS Desktop, review this point first.
