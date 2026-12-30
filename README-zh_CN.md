# AgentOS Desktop

<p align="center">
  <img src="assets/images/logo_red.png" alt="AgentOS Logo" width="128" height="128">
</p>

<p align="center">
  <strong>跨平台桌面操作系统 + 本地 AI 能力</strong>
</p>

<p align="center">
  <a href="#功能特性">功能特性</a> •
  <a href="#安装">安装</a> •
  <a href="README.md">English</a>
</p>

---

## 概述

AgentOS Desktop 是一个基于 Flutter 开发的跨平台桌面应用程序，提供现代操作系统体验。它具有完整的窗口管理系统、内置应用生态系统，并集成了由 [llama.cpp](https://github.com/ggml-org/llama.cpp) 和 [whisper.cpp](https://github.com/ggml-org/whisper.cpp) 驱动的本地 AI 推理能力。

## 功能特性

### 桌面环境

- **窗口管理器**：完整的窗口管理功能，支持拖拽、调整大小、最小化、最大化、置顶
- **程序坞 (Dock)**：可自定义的程序坞，支持拖拽排序、右键菜单、运行中应用指示
- **启动台 (Launchpad)**：网格式应用启动器
- **状态栏**：系统状态栏，显示时间和系统信息
- **壁纸**：可配置的桌面壁纸
- **系统托盘**：快速访问模型管理和系统控制

### 附近设备发现与文件传输

- **设备发现**：通过 mDNS/TLS 自动发现附近 AgentOS 设备，支持实时状态流
- **文件传输**：跨设备安全文件传输，支持进度追踪、拖拽添加文件、传输历史
- **接收策略**：独立的文件接收策略（自动接收 / 手动确认）
- **传输历史**：持久化传输记录，支持定位文件与批量管理
- **拖放支持**：设备间传输时支持通过拖放方式添加文件

### 本地 AI 服务

**API 网关地址**：`http://localhost:8888/agentos`

所有服务通过统一的 Kit 路由架构暴露：

| 路径 | Kit | 服务 |
|------|-----|------|
| `/agentkit/*` | AgentKit | LiteAgent 智能体 |
| `/appkit/*` | AppKit | 应用注册与订阅 |
| `/toolkit/*` | ToolKit | OpenTool 工具守护进程 |
| `/modelkit/chat/*` | ModelKit | 对话 / 视觉 (llama.cpp)；支持 OpenAI Chat Completions、OpenAI Responses（`/v1/responses`）与 Anthropic Messages（`/v1/messages`） |
| `/modelkit/embedding/*` | ModelKit | 文本嵌入 |
| `/modelkit/asr/*` | ModelKit | 语音转文字 (whisper.cpp) |
| `/modelkit/tts/*` | ModelKit | 文本转语音 |
| `/discoverykit/*` | DiscoveryKit | 附近设备发现 |
| `/transferkit/*` | TransferKit | 跨设备文件传输 |
| `/authkit/*` | AuthKit | 第三方应用认证 |
| `/harnesskit/*` | HarnessKit | Codex 与 DeepSeek Harness 工作区 |
| `/health` | System | 健康检查 |
| `/services` | System | 服务发现 |

### HarnessKit 应用接入

AgentOS Desktop 启动一个共享的 HarnessKit runtime。内置 Harness 和第三方 App 完成一次
AppKit 注册后，都使用该 token 调用 `/harnesskit/*`；无需单独申请 HarnessKit 权限或在
App 清单中登记。Gateway 按 AppKit token 对应的 `bundleId` 隔离第三方 App 的对话、运行数据和工作区。
第三方 App 可以注册和管理自己的本机工作区；这不会自动弹出目录授权确认。每次运行都可用
`toolPolicy.allowedToolIds` 限定工具，无需在清单中设置 toolkit 开关。所有 App 均可读取当前引擎
状态；切换全局引擎仍属于宿主管理操作。
当前 AppKit 的 `bundleId` 可由调用方自行声明，应用隔离不能防止恶意应用冒充其他应用。

### 模型管理

- 从 HuggingFace 镜像下载模型
- 导入本地 GGUF/GGML 模型文件
- 自动硬件兼容性检测
- 基于系统内存的智能模型推荐
- 启动时自动运行模型
- 支持远端模型配置
- 支持的模型类型：
  - 文本生成（Qwen3、Llama 3.x、DeepSeek R1、Gemma 2）
  - 视觉语言模型（Qwen3-VL）
  - 嵌入模型（BGE、BGEM3）
  - 文本转语音（Cosyvoice2）(待支持)
  - 语音转文字（Whisper）

## 支持的平台

| 平台 | 架构 | 加速方式 |
|------|-----|---------|
| macOS | ARM64 (Apple Silicon) | Metal GPU |
| macOS | x86_64 (Intel) | CPU |
| Windows | x86_64 | AVX2/AVX/SSE |

## 安装

### 前置要求

- Flutter SDK >= 3.47.0
- Dart SDK >= 3.13.0
- Git（**不需要** Git LFS）
- Node.js、pnpm 和 Rust toolchain（仅构建 Vitul Harness 桌面 App 时需要）

### 获取源码

```bash
git clone https://github.com/agentos-org/agentos-desktop.git agentos-desktop
cd agentos-desktop
./scripts/setup.sh              # 下载预构建组件（快速，5-10 分钟）
./scripts/setup.sh --build      # 从源码完整构建（较慢，需要完整工具链）
```

在 `flutter run`（debug）和 `./scripts/build_macos.sh`（release）之前只需要这一步；Windows 上运行
`powershell -ExecutionPolicy Bypass -File scripts\setup.ps1`。默认情况下会**从 `components.lock` 下载预构建的组件压缩包**
（agent_server、opentool-cli、opentool-daemon、harness_server、内置 App 和 OpenTool server），比源码编译快得多。
使用 `--build`（Windows: `-Build`）可切换为源码编译模式，需要完整的工具链。
也可以混合使用：`./scripts/setup.sh --build --apps` 只从源码构建 App，其余组件走下载。

直接运行会安装全部内容并且总是重新执行（不会因为产物已存在就跳过，
所以旧的或手动构建的产物会被替换），按顺序执行（每个阶段单独报告失败，后面的阶段仍会继续；结束时汇总失败项）：

1. 初始化 submodule（浅克隆，固定在本仓库记录的提交）并执行 `flutter pub get`；
2. 下载固定版本的 llama.cpp 二进制；
3. 从 submodule 构建 LiteAgent server、OpenTool CLI 与 daemon、Harness server 到 `assets/bin`；
4. 构建内置 App（`assets/bin/bundled_apps`）；
5. 用 [scripts/build_opentool_servers.sh](scripts/build_opentool_servers.sh) 构建内置 OpenTool server（`file`、`websearch`、`markitdown`、
   `crawler`、`pty`）到 `assets/bin/opentool-server/*/server.ots`（即 [scripts/build_opentool_server.md](scripts/build_opentool_server.md)
   的自动化版本）。

首次运行要下载并编译很多内容（crawler 的 Chromium、Python / npm 包、Rust crates），耗时较长，结果会被缓存。除 Flutter 和 Git 外还需要
Node.js 与 pnpm、Rust toolchain、Python 3.12.1+（推荐 python.org 安装包，Homebrew Python 打出的包只能在最新的 macOS 上运行），
macOS 上还需要 Homebrew（file server 会本地编译 Recoll；过旧的 Homebrew 不认识当前 macOS 版本时需要先 `brew update`）。缺少的工具会在开始时提示，
只会导致依赖它们的阶段失败。构建 OpenTool server 前请先退出 AgentOS Desktop：构建会在 19627 端口启动自己的 daemon，
不会复用（也不会改动）不是它自己启动的 daemon。

只安装部分内容时，指定要安装的部分（Windows 上为 `-Pub -Bins -Tools -Harness -Apps -Servers`）：`--pub`（两个 Dart 包加 `flutter pub get`，
只做分析、测试和运行 Flutter 应用时够用）、`--bins`（llama.cpp）、`--tools`（LiteAgent server、OpenTool CLI 与 daemon）、`--harness`（Harness server）、
`--apps`（内置 App）、`--servers`（OpenTool server；它们要用 CLI 与 daemon 构建，二者缺失时会先构建）。只会初始化、下载、构建所指定的部分，并且总是重新构建：
`./scripts/setup.sh --apps` 会替换 `assets/bin/bundled_apps`。`./scripts/setup.sh --help` 列出这些选项。

构建需要的所有源码都是 git submodule（浅克隆、固定版本，默认不递归）：

| 路径 | 内容 |
|------|------|
| `packages/agentos_runtime`、`packages/agentos-api` | 共享运行时核心与 API 网关（`pubspec.yaml` 使用的 Dart 包） |
| `packages/liteagent_server_dart` | `assets/bin/agent_server` 的源码 |
| `packages/opentool-util-cli`、`packages/opentool-util-daemon` | `assets/bin/opentool-cli`、`opentool-daemon` 的源码 |
| `packages/opentool-server-*` | OpenTool server：`file`、`websearch`、`markitdown`、`crawler`、`pty` |
| `apps/*` | 内置 App：`agentos-chat`、`cory-text`、`fenn-files`、`bret-browser`、`agentos-pet` |
| `packages/agentos-harness` | Harness（自带 Codex / DeepSeek 引擎 submodules） |

> 所有 submodule 都托管在 GitHub，并跟踪 `main` 分支：内置 App 和 AgentOS 相关包位于 [agentos-org](https://github.com/agentos-org) 与
> [agentos-apps](https://github.com/agentos-apps)（`bret-browser`、`cory-text`、`fenn-files`），OpenTool 相关仓库位于
> [opentool-hub](https://github.com/opentool-hub)，`liteagent_server_dart` 位于 [LiteVar](https://github.com/LiteVar)，`searxng` 使用其上游。
> 内置 App（`agentos-chat`、`cory-text`、`fenn-files`、`agentos-pet`）都是 Vitul 工程，由 `scripts/build_vitul_bundled_apps.sh|ps1` 构建。

Submodule 固定在本仓库记录的提交上，构建脚本不会对其执行 `git pull`；需要升级时用 `./scripts/bump_submodule.sh <路径>`
（Windows 为 `bump_submodule.ps1`；发布脚本加 `--bump` 时会对全部 submodule 调用它，见下文）主动移动版本指针。要与应用联调某个包，可把它克隆到本仓库同级目录并运行 `./scripts/dev_link.sh`（见 [CONTRIBUTING.md](CONTRIBUTING.md)）。
构建脚本优先使用已初始化的 submodule，否则回退到同级目录检出（`../<名称>`，OpenTool 相关仓库还会找 `../opentool-hub/<名称>`）；
可用 `AGENTOS_SRC_MODE=sibling|submodule` 强制选择其一。

**`git pull` 之后请再运行一次 `./scripts/setup.sh`。** setup.sh 会自动安装一个 `post-merge` git hook，
每次 pull 后自动报告哪些组件需要重新 setup。也可以手动运行 `bash scripts/post_pull_check.sh` 查看同样的报告。 已存在的 submodule 只会被移动到本仓库固定的提交（不会更新到远端最新），
`assets/bin` 里的全部产物都会重新构建。setup 会记录产物构建时所用的提交（`build/setup-stamps/`），所以只运行了部分内容（`--apps` 等）之后，
结束时的报告会把没有被重新构建、且固定提交已经变化的组件标为 `OUTDATED`。submodule 里有与新固定提交冲突的未提交改动时，
该 submodule 会被报告为失败且保持原样；在 submodule 内的游离 HEAD 上做的提交只留在它的 reflog 里，请先放到分支上。
`.gitmodules` 的地址变更后需要执行一次 `git submodule sync`。

每个内置 OpenTool server 都按 `assets/bin/opentool-server/<name>/server.json` 里的版本构建：它会作为 `--tag`，所以 `server.ots` 和 daemon 里的注册信息
都带这个版本。`manifest.<平台>.json` 由磁盘上的 `.ots` 生成，**不声明单个 server 的版本**；生成脚本同时会写一份内容相同的 `manifest.json`，App 靠它定位内置 server 目录。`server.ots` 内部的 tag 与 `server.json` 不一致时会被重建；
`server.json` 与 server 源码自身声明的版本（`pyproject.toml` / `package.json`）不一致时，构建会给出警告（不中断）。

如果拉取的是 submodule 布局之前的旧检出，`flutter pub get` 会报 `No pubspec.yaml found for package agentos_api`，随后 IDE 会提示
部分包找不到（只是 pub 解析没有完成）。一次性修复：运行
`./scripts/setup.sh --pub`（初始化 `packages/agentos_runtime` 和 `packages/agentos-api` 两个 submodule），或者在保留同级目录检出的情况下运行
`./scripts/dev_link.sh`，然后再执行 `flutter pub get`。

Submodule 只放在 `apps/` 和 `packages/` 下。构建工具会改写 submodule 里的少数已跟踪文件
（例如 `flutter pub get` 会升级 `analysis_options.yaml`，`pod install` 会改 `macos/Podfile.lock`），构建脚本在结束时会把这些文件还原，
所以 submodule 不会在主仓库里显示为“已修改 / 未提交”。`bret-browser` 以同级目录方式依赖 SDK（`file:../agentos-sdk-ts`），
构建脚本会按 `scripts/pins/agentos-sdk-ts.pin` 按需 clone 并创建被 git 忽略的链接。

### 原生二进制（`assets/bin`）

不再使用 Git LFS。`whisper` 与 `qwen3-tts` 以普通文件形式随仓库提交并附带许可证；`llama.cpp` 从官方 release 下载（固定版本并校验 SHA-256）；
LiteAgent server、OpenTool 组件、内置 App、Harness server 和 OpenTool server 由源码构建。`./scripts/setup.sh` 会产出以上全部，
结束时打印 `assets/bin` 各组件是否真的包含二进制，以及缺失组件的获取方式。详见 [assets/bin/README.md](assets/bin/README.md) 与
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。访问 github.com 较慢或被屏蔽时，可设置 `GITHUB_PROXY_PREFIX`
（例如 `https://gh-proxy.com/`），它同时用于 llama.cpp 下载和 github.com 上的 submodule。注意 git / curl 不会使用 macOS 系统代理（浏览器能开 github.com 不代表终端能），
也可以先 `export https_proxy=http://127.0.0.1:<端口>`。

已有检出拉取“移除 Git LFS”的提交后，这些组件原先由 LFS 管理的副本会被一并删除，运行 `./scripts/setup.sh` 即可重新构建。

### 运行与构建

```bash
# 准备好一切（见上文）；只需要执行一次，之后拉取了新的 submodule 版本时再执行
./scripts/setup.sh

# 开发模式运行
flutter run -d macos  # 或 windows

# 构建发布版本
./scripts/build_macos.sh
powershell -ExecutionPolicy Bypass -File scripts/build_windows.ps1
```

`setup.sh` 不会执行发布脚本：它调用 `scripts/build_assets.sh`（Windows 为 `build_assets.ps1`），从 submodule 构建 `assets/bin`
（二进制与 bundled apps），也可以单独运行（`--skip-binaries`、`--skip-tools`、`--skip-harness`、`--skip-apps` 等）。
`build_macos.sh` / `build_windows.ps1` 的阶段 2、3 与它共用同一份构建函数（`scripts/lib/assets_build.sh|ps1`），再加上发布专属步骤
（拉取代码、`flutter build`、签名、DMG / 安装包、appcast）。OpenTool server 由 `build_opentool_servers.sh` 构建（`setup.sh` 以 `--force` 调用它；单独运行时会跳过 `.ots` 已是最新的 server）。

**发布版本严格按已提交的内容构建。** 默认情况下发布脚本不会 `git pull`，也不会移动任何 submodule 的 pin，只会把本次构建用到的 submodule
（Desktop 的 path 依赖、`agent_server` / OpenTool CLI 与 daemon 的源码、各内置 App 的源码）检出到本仓库当前固定的提交，尚未初始化的会先初始化。
准备发布的维护者可以用两个显式开关改变这一行为：

- `--pull`（Windows 为 `-Pull`）：先 `git pull` 本仓库及本地 path 依赖（不会移动 submodule）。
- `--bump`（Windows 为 `-Bump`）：运行 `./scripts/bump_submodule.sh --all`（Windows 为 `scripts\bump_submodule.ps1 -All`）：把 submodule
  升级到 `.gitmodules` 中跟踪分支的最新提交（需要时先初始化），新的 pin **只暂存在本仓库、不会提交**；
  发布构建用不到的 `packages/opentool-server-*` 会被排除（`--exclude`），既不 fetch 也不初始化（它们由 `setup.sh` 和 `build_opentool_servers.sh` 处理）；用 `git diff --cached --submodule` 检查，
  发布没问题后再自行提交。从 detached HEAD 构建（CI / Jenkins 检出 tag）时保持原有固定的 pin，跳过升级。

`--skip-pull` / `-SkipPull` 会跳过整个阶段（pull、升级和 pin 同步）；`--no-fail-on-pull-error` / `-NoFailOnPullError` 会把 pull、升级或同步失败
（网络问题，或 submodule 内有会被新提交覆盖的本地改动）降级为警告；`GITHUB_PROXY_PREFIX` 对升级同样生效；
`AGENTOS_SRC_MODE=sibling` 时只同步 Desktop 的 path 依赖。已暂存但未提交的 pin 会让之后的 `git pull` 在上游修改同一 pin 时失败：请先提交或重置它们。

**官方构建与更新。** 应用内更新器只在官方发布构建中访问官方更新源：当环境变量或 `scripts/.env` 中设置了 `AGENTOS_OFFICIAL_BUILD=true`
（见 `scripts/.env.example`，只有负责签名和发布的维护者才会设置）时，发布脚本会给 `flutter build` 加上 `--dart-define=AGENTOS_OFFICIAL_BUILD=true`。
fork 构建、`flutter run` 以及你自己打的任何其他包都没有自动检查更新（“关于”页会说明），更新方式是拉取代码后重新构建。
自定义更新服务器（在“关于”页连续点击版本号打开的更新调试页，重启后生效）或自带更新源的 edition 不受影响。

Harness submodule 自带的引擎 submodules（Codex、codex-relay、DeepSeek）托管在 github.com；构建 `harness_server` 时
`build_assets.sh` 和 `build_macos.sh` / `build_windows.ps1` 会初始化它们，并支持 `GITHUB_PROXY_PREFIX`（失败会重试，仍连不上 github.com 时给出提示）。

Harness 源码统一由 `packages/agentos-harness` 的 `main` submodule 管理（引擎仓库：server/runtime 与 Web UI）；`apps/harness-desktop` 只是本仓库内的 Vitul 原生壳，加载由该 submodule 构建出的 Web UI。AgentOS Desktop 构建共享的 Harness server/runtime，并将同一份 Web 前端通过 Vitul 构建为 macOS 和 Windows 原生 App；App 通过 Harness 前端内置的 `agentos-sdk-ts` 连接桌面 Gateway。Flutter 负责桌面系统集成，Harness 窗口作为独立的内置 App 运行。发布脚本会自动构建并打包两部分；Windows 端需要系统安装 Microsoft Edge WebView2 Runtime。

macOS 上，`./scripts/build_harness.sh` 和 `./scripts/build_macos.sh` 的 HarnessKit 服务打包步骤默认使用增量构建。脚本会校验已暂存的产物，分别判断是否需要编译 Dart 服务和 WebUI。Codex、Codex Relay 和 DeepSeek Harness 按平台、子模块提交、构建配置和 SHA-256 分别复用。缓存保存在 `build/harness/`，清理该目录后需要重新生成。显式指定的外部产物不会写入默认引擎缓存。

需要强制重新构建时运行 `HARNESS_FORCE_REBUILD=1 ./scripts/build_harness.sh`。显式指定的预构建路径仍优先。运行 `bash scripts/test_harness_cache.sh` 可在隔离目录中用模拟编译器验证缓存行为。

第三方原生 App 可以向 Desktop 暴露自身的 OpenTool 函数；接入方法、逐函数授权和当前平台限制见 [App OpenTool 开发文档](docs/app-opentool.zh-CN.md)。

## 贡献与许可证

参见 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [SECURITY.md](SECURITY.md)。AgentOS Desktop 使用 [MIT 许可证](LICENSE) 发布；
内置和下载的第三方组件见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
