# Third-party notices

AgentOS Desktop itself is released under the [MIT License](LICENSE). This file lists the third-party software that is
shipped with, downloaded by, or built into AgentOS Desktop outside of the Dart / Flutter package graph.

## Native programs committed to this repository

These live under [`assets/bin/`](assets/bin/README.md); every directory has its own `LICENSE` and a `THIRD_PARTY_NOTICES.md`
with the full license texts, versions and build information.

| Component | Project | License | Notes |
|---|---|---|---|
| `whisper-server` | [ggml-org/whisper.cpp](https://github.com/ggml-org/whisper.cpp) | MIT | macOS arm64 built from source (1.8.2), Windows x64 from the official release (1.8.4) |
| `ffmpeg` | [FFmpeg](https://ffmpeg.org/) 8.1.4 | LGPL-2.1-or-later | Unmodified source, audio-only minimal build with no external libraries and no GPL / version3 / nonfree options; started as a separate process. Build script: `scripts/bin/build_ffmpeg.sh`. Corresponding source: https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n8.1.4.tar.gz |
| `qwen3-tts-server` | [predict-woo/qwen3-tts.cpp](https://github.com/predict-woo/qwen3-tts.cpp) | MIT | The HTTP server source file comes from [khimaros/qwen3-tts.cpp](https://github.com/khimaros/qwen3-tts.cpp), which publishes **no license**. See the note below. |
| ggml, cpp-httplib, nlohmann/json, Brotli, OpenSSL, SDL2 | upstream projects | MIT, MIT, MIT, MIT, Apache-2.0, zlib | Compiled into or shipped next to the binaries above; texts in `assets/bin/*/THIRD_PARTY_NOTICES.md` |

### qwen3-tts server license risk

`assets/bin/qwen3-tts/` ships binaries whose HTTP server part was taken from a fork without a published license. This is a
known and accepted risk of the current release. It is planned to replace the server with a compatible service built on
`qwen3tts_c_api` of `predict-woo/qwen3-tts.cpp`; until then, anyone redistributing AgentOS Desktop should review it, and can
remove the `assets/bin/qwen3-tts/` directory to build without it.

## Programs downloaded by scripts (not committed)

| Component | Project | License | Fetched by |
|---|---|---|---|
| `llama-server` and libraries | [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) release `b12973` | MIT | `scripts/update_llama_binaries.sh` (pinned tag, SHA-256 verified) |

## Programs built from source at release time

Source repositories are included as git submodules (`.gitmodules`) or as sibling checkouts, each with its own license:
`apps/*`, `packages/agentos_runtime`, `packages/agentos-api`, `packages/opentool-server-*` and `packages/agentos-harness` (which in turn pulls the
Codex and DeepSeek engines as submodules; see the licenses in those repositories). Release builds additionally bundle a Node.js
runtime and, for the crawler server, a Chromium browser, which are distributed under their own licenses.

## Models

Model weights (GGUF / GGML files for llama.cpp, whisper.cpp and qwen3-tts.cpp) are **not** part of this repository. They are
downloaded or imported by the user and are governed by the license of each model.

## Dart and Flutter packages

The licenses of the Dart and Flutter packages that the application links are collected at build time by Flutter and shown in
the application's license page (`showLicensePage`); `flutter pub deps` lists the packages.
