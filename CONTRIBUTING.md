# Contributing

Thanks for your interest in AgentOS Desktop. This document explains how to get a working checkout and how changes are expected to look.

## Getting a working checkout

```bash
git clone https://github.com/agentos-org/agentos-desktop.git agentos-desktop
cd agentos-desktop
./scripts/setup.sh --pub      # packages/agentos_runtime and packages/agentos-api (shallow) + `flutter pub get`: enough to analyse and test
flutter analyze --no-pub
flutter test
```

No Git LFS is needed. A plain `./scripts/setup.sh` (on Windows `scripts\setup.ps1`) sets up everything instead, so that `flutter run`
and the release scripts work afterwards: all submodules, llama.cpp, and every `assets/bin` component built from source (LiteAgent server,
OpenTool CLI / daemon, Harness server, bundled apps and the built-in OpenTool servers). Every stage reports its own failure and the
next one still runs. A plain run always redoes everything, also what already exists, so an old or hand-built output is replaced (see
README.md). Name the parts to set up only those (on Windows `-Pub -Bins -Tools -Harness -Apps -Servers`); they are always rebuilt:

```bash
./scripts/setup.sh --pub               # packages/agentos_runtime, packages/agentos-api and flutter pub get
./scripts/setup.sh --apps              # the bundled apps (their sources are initialised first)
./scripts/setup.sh --tools --harness   # agent_server, opentool CLI / daemon and harness_server
./scripts/setup.sh --servers           # the OpenTool servers (the opentool CLI / daemon are built first when they are missing)
./scripts/setup.sh --bins              # the llama.cpp binaries
```

Requirements: Flutter >= 3.47.0, Dart >= 3.13.0, Git. The full setup also needs Node.js and pnpm, a Rust toolchain, Python 3.12.1+
(python.org build recommended) and, on macOS, Homebrew; see [scripts/build_opentool_server.md](scripts/build_opentool_server.md).

## Development modes

Setup supports two modes for obtaining the native components in `assets/bin`:

- **Download mode** (default): `./scripts/setup.sh` reads `components.lock` and downloads prebuilt archives
  from a GitHub release. This is fast (5-10 minutes), needs only `git`, `curl`, `python3` and `flutter`,
  and is recommended for most contributors who do not need to modify the native components.
- **Build mode**: `./scripts/setup.sh --build` compiles everything from the git submodule sources.
  This requires the full toolchain (Node.js, pnpm, Rust, Python 3.12.1+, Homebrew on macOS).
  Use it when you need to change `agent_server`, the OpenTool CLI/daemon, the bundled apps or the
  OpenTool servers.

You can mix: `./scripts/setup.sh --build --apps` builds only the apps from source while downloading the rest.
When `components.lock` is missing or its schema version does not match, setup falls back to build mode
automatically.

See [docs/components-lock.md](docs/components-lock.md) for the lock file format and
`scripts/publish_components.sh` for how maintainers publish new prebuilt archives.

## Repository layout

| Path | Content |
|---|---|
| `lib/`, `macos/`, `windows/`, `linux/`, `test/` | The Flutter desktop application |
| `packages/agentos_runtime`, `packages/agentos-api` | Shared runtime and API gateway (git submodules, Dart packages) |
| `apps/*` | Built-in apps (git submodules) |
| `packages/opentool-server-*` | OpenTool servers (git submodules) |
| `packages/liteagent_server_dart`, `packages/opentool-util-cli`, `packages/opentool-util-daemon` | Sources of `assets/bin/agent_server`, `opentool-cli`, `opentool-daemon` (git submodules) |
| `packages/agentos-harness` | Harness engine repository: server/runtime and Web UI (git submodule); `apps/harness-desktop` is only the Vitul shell around its Web UI |
| `assets/bin` | Native components, see [assets/bin/README.md](assets/bin/README.md) |
| `scripts/` | Build, packaging and maintenance scripts |

## Working on a submodule together with the app

Submodules are pinned: `git pull`, `scripts/setup.sh`, `scripts/build_assets.sh` and `scripts/pull_all.sh` never move them, and neither do
the release scripts (`build_macos.sh`, `build_windows.ps1`) by default: they build exactly what is committed. Only a maintainer who is
preparing a release asks them to with `--bump` / `-Bump` (`bump_submodule --all`, minus `packages/opentool-server-*`,
which a release build never uses; the new pins are staged, never committed), and to `git pull` first with `--pull` / `-Pull`. To change one by hand:

1. Commit and push in the submodule repository (`cd packages/agentos_runtime && git switch -c my-change`).
2. Update the pin in this repository with `./scripts/bump_submodule.sh packages/agentos_runtime` (stages the new commit), review the diff and commit it.
   A path dependency that changes its version also changes the root `pubspec.lock`: run `flutter pub get` and commit the lock too.
3. Push the submodule commit **before** the commit that pins it: `./scripts/check_submodule_pins.sh` checks that every pin can be fetched
   from the public remote by a fresh clone (run it by hand before pushing a change that moves a pin; CI does not run it).

To develop against sibling checkouts instead of the pinned submodules, clone the packages next to this repository and run
`./scripts/dev_link.sh` (add `--all` to link more packages). It writes a git-ignored `pubspec_overrides.yaml`; delete it to go back.
Without `--all` the script keeps an initialised submodule and only falls back to the sibling `agentos_runtime` / `agentos-api` when the
submodule is empty, so running it once after a pull is enough on a machine that keeps sibling checkouts (otherwise run `./scripts/setup.sh --pub`).
If `flutter pub get` fails with `No pubspec.yaml found for package agentos_api`, the package config is not refreshed and the IDE reports
packages as missing: apply one of the two fixes above and run `flutter pub get`.
The build scripts use an initialised submodule and otherwise fall back to the sibling checkout (`AGENTOS_SRC_MODE=auto`, the
default; `../<name>`, or `../opentool-hub/<name>` for the OpenTool repositories); set `AGENTOS_SRC_MODE=sibling` to always build from the
sibling checkouts, or `submodule` to always use the pinned ones.

## After `git pull`

`setup.sh` installs a `post-merge` git hook (`scripts/githooks/post-merge`) that runs
`scripts/post_pull_check.sh` after every pull. It reports which components may need re-setup
(moved submodule pins, changed `components.lock`, updated `pubspec.yaml`, etc.) without modifying
anything. Run `./scripts/setup.sh` to apply the updates, or `bash scripts/post_pull_check.sh`
to see the report again.

The hook is installed via `git config core.hooksPath scripts/githooks`. If you use your own
hooks, you can call `bash scripts/post_pull_check.sh` from your own `post-merge` hook instead.

## Pull requests

- Keep a pull request focused on one change and describe what and why.
- `flutter analyze` must report no errors and `flutter test` must pass for the code you touch. Add or update tests for behaviour changes.
- Follow the existing code style; write code comments in English.
- The root `pubspec.lock` is committed, so everybody resolves the same versions from pub.dev. When you change a dependency in
  `pubspec.yaml`, run `flutter pub get` and commit the updated `pubspec.lock` with it (CI runs `flutter pub get --enforce-lockfile`
  and fails when the two are out of sync). The lock files of the packages under `packages/` and of `tool/` are not committed.
  If a global gitignore of yours lists `pubspec.lock`, add the lock with `git add -f pubspec.lock`.
- Do not commit build outputs, model files, credentials or machine-specific paths. Native binaries belong in `assets/bin` only if they are
  open-source and come with their license text (see `assets/bin/*/THIRD_PARTY_NOTICES.md`); otherwise add a fetch or build script instead.
- Commit messages are a single line in the form `type: summary` (for example `fix: handle empty model list`).

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
