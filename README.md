# AgentOS Desktop

<p align="center">
  <img src="assets/images/logo_red.png" alt="AgentOS Logo" width="128" height="128">
</p>

<p align="center">
  <strong>A Cross-Platform Desktop OS with Local AI Capabilities</strong>
</p>

<p align="center">
  <a href="#features">Features</a> •
  <a href="#installation">Installation</a> •
  <a href="README-zh_CN.md">中文文档</a>
</p>

---

## Overview

AgentOS Desktop is a Flutter-based cross-platform desktop application that delivers a modern operating system experience. It features a complete window management system, a built-in application ecosystem, and integrated local AI inference powered by [llama.cpp](https://github.com/ggml-org/llama.cpp) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp).

## Features

### Desktop Environment

- **Window Manager**: Full-featured window management with drag, resize, minimize, maximize, and always-on-top
- **Dock**: Customizable dock with drag-and-drop reordering, context menus, and running app indicators
- **Launchpad**: Grid-based app launcher for all registered applications
- **Status Bar**: System status bar with time and system info
- **Wallpaper**: Configurable desktop wallpaper
- **System Tray**: Quick access to model management and system controls

### Nearby Device Discovery & File Transfer

- **Device Discovery**: Automatic nearby AgentOS device discovery via mDNS/TLS with real-time peer status streaming
- **File Transfer**: Secure cross-device file transfer with progress tracking, drag-and-drop support, and transfer history
- **Receive Policy**: Independent file receive policy (auto-accept / manual confirmation)
- **Transfer History**: Persistent transfer history with file locating and batch management
- **Drag & Drop**: Support adding files via drag and drop for device-to-device transfers

### Local AI Services

**API Gateway**: `http://localhost:8888/agentos`

All services are exposed via a unified Kit-based routing architecture:

| Path | Kit | Service |
|------|-----|---------|
| `/agentkit/*` | AgentKit | LiteAgent intelligent agent |
| `/appkit/*` | AppKit | App registration & subscription |
| `/toolkit/*` | ToolKit | OpenTool daemon |
| `/modelkit/chat/*` | ModelKit | Chat / Vision (llama.cpp); OpenAI Chat Completions, OpenAI Responses (`/v1/responses`) and Anthropic Messages (`/v1/messages`) |
| `/modelkit/embedding/*` | ModelKit | Text Embedding |
| `/modelkit/asr/*` | ModelKit | Speech-to-Text (whisper.cpp) |
| `/modelkit/tts/*` | ModelKit | Text-to-Speech |
| `/discoverykit/*` | DiscoveryKit | Nearby device discovery |
| `/transferkit/*` | TransferKit | Cross-device file transfer |
| `/authkit/*` | AuthKit | Third-party app authentication |
| `/harnesskit/*` | HarnessKit | Codex and DeepSeek Harness workspace |
| `/health` | System | Health Check |
| `/services` | System | Service Discovery |

### HarnessKit app access

AgentOS Desktop starts one shared HarnessKit runtime. The built-in Harness and
third-party Apps use the token from their single AppKit registration to call
`/harnesskit/*`; no separate HarnessKit grant or manifest entry is required.
The Gateway scopes third-party conversations, runs, and workspaces by the AppKit
token's `bundleId`. Third-party Apps can register and manage their own local
workspaces; registration does not prompt for directory approval. Each run can
limit its tools with `toolPolicy.allowedToolIds`;
no manifest-level toolkit switch is needed. All Apps can read the current
engine status; switching the global engine remains a host-management operation.
AppKit currently lets callers declare their own `bundleId`, so app scoping does
not prevent a malicious app from impersonating another app.

### Model Management

- Download models from HuggingFace Mirror
- Import local GGUF/GGML model files
- Automatic hardware compatibility detection
- Smart model recommendations based on system RAM
- Auto-run models on startup
- Support for remote model configuration
- Supported model types:
  - Text Generation (Qwen3, Llama 3.x, DeepSeek R1, Gemma 2)
  - Vision Language Models (Qwen3-VL)
  - Embedding Models (BGE, BGEM3)
  - Text-to-Speech (Cosyvoice2) (support pending)
  - Speech-to-Text (Whisper)

## Supported Platforms

| Platform | Architecture | Acceleration |
|----------|-------------|--------------|
| macOS | ARM64 (Apple Silicon) | Metal GPU |
| macOS | x86_64 (Intel) | CPU |
| Windows | x86_64 | AVX2/AVX/SSE |

## Installation

### Prerequisites

- Flutter SDK >= 3.47.0
- Dart SDK >= 3.13.0
- Git (Git LFS is **not** needed)
- Node.js and pnpm, plus the Rust toolchain (only to build the Vitul Harness desktop app)

### Get the sources

```bash
git clone https://github.com/agentos-org/agentos-desktop.git agentos-desktop
cd agentos-desktop
./scripts/setup.sh              # download prebuilt components (fast, 5-10 minutes)
./scripts/setup.sh --build      # build everything from source (slower, needs full toolchain)
```

`setup.sh` is the only step needed before `flutter run` (debug) and `./scripts/build_macos.sh` (release); on Windows run
`powershell -ExecutionPolicy Bypass -File scripts\setup.ps1`. By default it **downloads prebuilt component archives** from
`components.lock` (agent_server, opentool-cli, opentool-daemon, harness_server, bundled apps and OpenTool servers), which is
much faster than compiling from source. Use `--build` (Windows: `-Build`) to compile from source instead, which requires the full
toolchain. You can also mix: `./scripts/setup.sh --build --apps` builds only the apps from source while downloading the rest.

A plain run sets up everything and always redoes the work (nothing is skipped
because its output already exists, so an old or hand-built output is replaced), in this order (every stage reports its own failure and
the next one still runs; the summary at the end lists what failed):

1. initialises the submodules (shallow, at the commits this repository pins) and runs `flutter pub get`;
2. downloads the pinned llama.cpp binaries;
3. builds the LiteAgent server, the OpenTool CLI and daemon and the Harness server from their submodules into `assets/bin`;
4. builds the bundled apps (`assets/bin/bundled_apps`);
5. builds the built-in OpenTool servers (`file`, `websearch`, `markitdown`, `crawler`, `pty`) into `assets/bin/opentool-server/*/server.ots`
   with [scripts/build_opentool_servers.sh](scripts/build_opentool_servers.sh) (the automated form of
   [scripts/build_opentool_server.md](scripts/build_opentool_server.md)).

The first run downloads and compiles a lot (Chromium for the crawler, Python and npm packages, Rust crates) and takes a long time;
the results are cached. Besides Flutter and Git it needs Node.js and pnpm, a Rust toolchain, Python 3.12.1+ (the python.org build is
recommended, Homebrew Python makes packages that only run on the newest macOS) and, on macOS, Homebrew (the file server compiles Recoll
natively; an old Homebrew that does not know your macOS version needs `brew update` first). Missing tools are reported at the start and
make only the stages that need them fail. Quit AgentOS Desktop before the OpenTool servers are built: the build starts its own
daemon on port 19627 and refuses to use (or change) a daemon it did not start.

To set up only some parts, name them (on Windows `-Pub -Bins -Tools -Harness -Apps -Servers`): `--pub` (the two Dart packages and
`flutter pub get`, enough to analyse, test and run the Flutter app), `--bins` (llama.cpp), `--tools` (LiteAgent server, OpenTool CLI and
daemon), `--harness` (Harness server), `--apps` (bundled apps) and `--servers` (OpenTool servers; they are built with the CLI and daemon,
which are built first when they are missing). Only the named parts are initialised, downloaded and built, and they are always rebuilt:
`./scripts/setup.sh --apps` replaces `assets/bin/bundled_apps`. `./scripts/setup.sh --help` lists them.

Everything that a build needs is a git submodule (shallow, pinned; never recursive by default):

| Path | Content |
|------|---------|
| `packages/agentos_runtime`, `packages/agentos-api` | Shared runtime core and API gateway (Dart packages used by `pubspec.yaml`) |
| `packages/liteagent_server_dart` | Source of `assets/bin/agent_server` |
| `packages/opentool-util-cli`, `packages/opentool-util-daemon` | Source of `assets/bin/opentool-cli` and `opentool-daemon` |
| `packages/opentool-server-*` | OpenTool servers: `file`, `websearch`, `markitdown`, `crawler`, `pty` |
| `apps/*` | Built-in apps: `agentos-chat`, `cory-text`, `fenn-files`, `bret-browser`, `agentos-pet` |
| `packages/agentos-harness` | Harness (with its own Codex / DeepSeek engine submodules) |

> All submodules are hosted on GitHub and track the `main` branch: the built-in apps and AgentOS packages under [agentos-org](https://github.com/agentos-org) and
> [agentos-apps](https://github.com/agentos-apps) (`bret-browser`, `cory-text`, `fenn-files`), the OpenTool repositories under
> [opentool-hub](https://github.com/opentool-hub), `liteagent_server_dart` under [LiteVar](https://github.com/LiteVar) and `searxng` from its upstream.
> The built-in apps (`agentos-chat`, `cory-text`, `fenn-files`, `agentos-pet`) are Vitul projects built by `scripts/build_vitul_bundled_apps.sh|ps1`.

Submodules are pinned to the commit recorded here; build scripts never `git pull` them. Move a pin deliberately with
`./scripts/bump_submodule.sh <path>` (`bump_submodule.ps1` on Windows; the release scripts run it for all of them with `--bump`, see below). To work on a package together with the app, clone it next to this repository and run
`./scripts/dev_link.sh` (see [CONTRIBUTING.md](CONTRIBUTING.md)). The build scripts use an initialised submodule and otherwise fall back
to a sibling checkout (`../<name>`, or `../opentool-hub/<name>` for the OpenTool repositories); `AGENTOS_SRC_MODE=sibling|submodule`
forces one of them.

**After a `git pull`, run `./scripts/setup.sh` again.** A `post-merge` git hook (installed automatically
by setup.sh) reports which components need re-setup after every pull. You can also run
`bash scripts/post_pull_check.sh` manually to see the same report. A submodule that already exists is only moved to the commit this repository pins
(never to the remote's latest) and every output of `assets/bin` is rebuilt from it. Setup records the commits an output was built from
(`build/setup-stamps/`), so after a partial run (`--apps`, ...) the final report marks the components it left alone as `OUTDATED` when a
pin has moved since. A submodule whose uncommitted changes conflict with the new pin is
reported as a failure and left alone, and commits made on a detached HEAD inside a submodule survive only in its reflog, so put them on
a branch first. If a `.gitmodules` URL changes, run `git submodule sync` once.

Each built-in OpenTool server is built under the version in `assets/bin/opentool-server/<name>/server.json`: it becomes the `--tag`, so the
`server.ots` and the daemon's registration carry it. `manifest.<platform>.json` is generated from the `.ots` files on disk and declares no
per-server version; the generator also writes the same content to `manifest.json`, which is how the app locates the bundled server directory. A `server.ots` whose tag differs from `server.json` is rebuilt, and the build prints a warning (without stopping) when
`server.json` differs from the version the server's own sources declare (`pyproject.toml` / `package.json`).

After pulling a checkout that predates the submodule layout, `flutter pub get` fails with `No pubspec.yaml found for package agentos_api`.
Fix it once with either `./scripts/setup.sh --pub` (initialises the `packages/agentos_runtime`
and `packages/agentos-api` submodules) or, if you keep sibling checkouts, `./scripts/dev_link.sh`; then run `flutter pub get`.

Submodules are only used under `apps/` and `packages/`. Build tools rewrite a few tracked files inside
them (for example `flutter pub get` upgrades `analysis_options.yaml`, `pod install` changes `macos/Podfile.lock`); the build scripts
restore those files when they finish, so the submodules stay clean and never show up as "modified" or "uncommitted" in the superproject.
`bret-browser` expects the SDK as its sibling (`file:../agentos-sdk-ts`); the build scripts clone
`agentos-sdk-ts` on demand from `scripts/pins/agentos-sdk-ts.pin` and create the git-ignored link.

### Native binaries (`assets/bin`)

No binary lives in Git LFS. `whisper` and `qwen3-tts` are committed as plain files together with their licenses; `llama.cpp` is
downloaded from the upstream release (pinned and checksummed); the LiteAgent server, OpenTool components, bundled apps, Harness server
and OpenTool servers are built from source. `./scripts/setup.sh` produces all of them and ends with a report of which components really
contain binaries (and how to produce a missing one). See [assets/bin/README.md](assets/bin/README.md) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). If github.com is slow or blocked, set `GITHUB_PROXY_PREFIX` (for example
`https://gh-proxy.com/`); it is used for the llama.cpp download and for github.com submodules. Git and curl ignore the macOS system
proxy even when a browser can open github.com; `export https_proxy=http://127.0.0.1:<port>` is the alternative.

Pulling the commit that dropped Git LFS also removes the old LFS-managed copies of those components from an existing checkout;
`./scripts/setup.sh` rebuilds them.

### Run and build

```bash
# Prepare everything (see above); needed once, and again after pulling new submodule pins
./scripts/setup.sh

# Run in development mode
flutter run -d macos  # or windows

# Build release
./scripts/build_macos.sh
powershell -ExecutionPolicy Bypass -File scripts/build_windows.ps1
```

`setup.sh` never runs the release scripts: it calls `scripts/build_assets.sh` (`build_assets.ps1` on Windows), which builds `assets/bin`
(binaries and bundled apps) from the submodules and can be run on its own (`--skip-binaries`, `--skip-tools`, `--skip-harness`, `--skip-apps`, ...).
`build_macos.sh` / `build_windows.ps1` share the same build functions (`scripts/lib/assets_build.sh|ps1`) for their phases 2 and 3 and add
the release-only steps (pull, `flutter build`, signing, DMG / installer, appcast). The OpenTool servers are built by
`build_opentool_servers.sh` (`setup.sh` runs it with `--force`; run on its own it skips the servers whose `.ots` is already up to date).

**A release is built from exactly what is committed.** By default the release scripts do not `git pull` and do not move any submodule pin;
they only bring the submodules they build from (the Desktop path dependencies, the sources of `agent_server` / the OpenTool CLI and daemon,
and of the bundled apps) to the commits this repository pins, and initialise the ones that are not checked out yet. Two opt-in switches
change that, for a maintainer who is preparing a release:

- `--pull` (`-Pull` on Windows): `git pull` this repository and the local path dependencies first (it never moves a submodule).
- `--bump` (`-Bump` on Windows): run `./scripts/bump_submodule.sh --all` (`scripts\bump_submodule.ps1 -All` on Windows): the submodules
  are moved to the tip of the branch `.gitmodules` tracks for them (initialised first when needed) and the new pins are **staged in this
  repository, never committed**. `packages/opentool-server-*` is left out (`--exclude`): a release build never
  uses them, so they are not fetched or initialised either (`setup.sh` and `build_opentool_servers.sh` handle them). Review them with
  `git diff --cached --submodule` and commit them when the release is good. A build from a detached HEAD (a CI / Jenkins tag checkout)
  keeps the pins it was made with and skips the bump.

`--skip-pull` / `-SkipPull` skips the whole of this phase (pull, bump and the pin sync); `--no-fail-on-pull-error` /
`-NoFailOnPullError` turns a failed pull, bump or sync (network, or local changes in a submodule that the new commit would overwrite) into
a warning; `GITHUB_PROXY_PREFIX` applies to the bump as well; with `AGENTOS_SRC_MODE=sibling` only the Desktop path dependencies are synced.
Staged, uncommitted pins make a later `git pull` fail when upstream changes the same pins: commit or reset them first.

**Official builds and updates.** The in-app updater only talks to the official update feed in an official release build: the release
scripts add `--dart-define=AGENTOS_OFFICIAL_BUILD=true` to `flutter build` when `AGENTOS_OFFICIAL_BUILD=true` is set in the environment or in
`scripts/.env` (see `scripts/.env.example`; only the maintainers who sign and publish the releases set it). A build from a fork, a
`flutter run` and any other package you make yourself has no automatic update check (the About page says so); update it by pulling and
rebuilding. A custom update server (the update debug page, which opens after tapping the version number on the About page several times; it applies after a restart) or an edition that brings its own feed still works.

The Harness submodule has nested engine submodules (Codex, codex-relay, DeepSeek) hosted on github.com; `build_assets.sh` and
`build_macos.sh` / `build_windows.ps1` initialise them when `harness_server` is built and honour `GITHUB_PROXY_PREFIX` (with a retry and
a hint when github.com cannot be reached).

Harness source is managed by the `main` submodule at `packages/agentos-harness` (the engine repository: server/runtime and the Web UI). `apps/harness-desktop` is only the Vitul native shell of this repository that loads the Web UI built from that submodule. AgentOS Desktop builds the shared Harness server/runtime and ships its Web frontend as a Vitul-built native app for macOS and Windows. The app uses `agentos-sdk-ts` through the shared Harness frontend and connects to the desktop Gateway. Flutter owns desktop integration; the Harness window runs as a separate bundled app. Release scripts build and stage both pieces automatically. Windows requires the Microsoft Edge WebView2 Runtime.

On macOS, `./scripts/build_harness.sh` and the HarnessKit server step of `./scripts/build_macos.sh` use incremental builds by default. The script verifies staged files and checks the Dart server and WebUI separately. Codex, Codex Relay and DeepSeek Harness each have their own platform, submodule revision, build settings and SHA-256 checks. Cleaning `build/harness/` clears the cache. Explicitly supplied binaries and runtimes are excluded from the default engine cache.

Run `HARNESS_FORCE_REBUILD=1 ./scripts/build_harness.sh` to bypass reuse. Explicit prebuilt paths still take precedence. Run `bash scripts/test_harness_cache.sh` to test cache behavior with stand-in compilers in an isolated directory.

Third-party native apps can expose their own OpenTool functions to Desktop. See the [App OpenTool integration guide](docs/app-opentool.zh-CN.md) for registration, per-function authorization, and current platform limits (Chinese).

## Contributing and License

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). AgentOS Desktop is released under the [MIT License](LICENSE);
bundled and downloaded third-party components are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
