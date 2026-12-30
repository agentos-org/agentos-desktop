# OpenTool Server 构建与部署指南

本文档指导如何构建所有 `opentool-server-*` 项目，并将产物部署到 `agentos_desktop/assets/` 中。适用于 macOS (arm64) 和 Windows (x64) 平台。

## 核心原则：完全自包含（Zero External Dependencies）

**所有构建产物必须是完全自包含的，禁止依赖宿主机器上的任何运行时环境。** 这意味着：

1. **禁止依赖宿主 Python 环境**：PyInstaller 打包产物必须包含所有 Python 运行时、标准库和第三方依赖。目标机器无需安装 Python。
2. **禁止依赖宿主 Node.js 环境**：Node.js 类 server 的 node 二进制必须打包在产物中（macOS 已通过复制 `$(which node)` 实现，Windows 通过 pkg/nexe 或直接携带 node.exe）。
3. **禁止依赖宿主 VC++ Redistributable**：PyInstaller 会自动打包 `vcruntime140.dll` 和 `vcruntime140_1.dll`。Windows 10+ 系统自带 UCRT（Universal C Runtime），无需额外处理。若需支持 Windows 10 以下系统，需手动打包 `api-ms-win-crt-*.dll` 和 `ucrtbase.dll`。
4. **禁止依赖宿主浏览器**：crawler、headless-browser 等需要浏览器的 server，必须将 Chromium 浏览器文件打包到产物中。产物部署到任意机器后应直接可运行。
5. **统一使用 onedir 模式**：所有平台（macOS 和 Windows）的 Python 类 server 统一使用 PyInstaller `--onedir` 模式构建。onedir 模式启动更快（无需解压到临时目录）、路径引用更稳定（`sys.executable` 直接在产物目录中），且浏览器等外部资源可直接放在可执行文件旁边。

> **验证方法**：在一台干净的（未安装任何开发工具的）Windows / macOS 机器上，将构建产物部署后直接运行。如果产物报告缺少 DLL、Python、Node.js 或浏览器等错误，则构建不合格。

## 前置条件

### 工具链

| 工具 | 用途 | 安装说明 |
|------|------|----------|
| opentool CLI | 构建/导出 | 位于 `opentool-hub/opentool-util-cli/build/bundle/bin/opentool` |
| opentool daemon | 后台服务 | 位于 `opentool-hub/opentool-util-daemon/build/bundle/bin/opentool_daemon` |
| Node.js + npm | headless-browser / pty / serial-port 构建 | macOS 构建会将 node 二进制打包进产物 |
| Python 3.12.1+ (python.org universal2) | modbus / ni-visa / crawler / markitdown / file 构建 | **必须使用 python.org 官方 universal2 安装包**（不可使用 Homebrew Python），详见下方说明 |
| Dart SDK | stock / websearch 构建 | - |

### 目录结构约定

> **一键构建**：`./scripts/setup.sh`（或单独运行 `./scripts/build_opentool_servers.sh`，Windows 为 `scripts\build_opentool_servers.ps1`）
> 会自动完成本文的全部步骤，只构建内置的 5 个 server（`file`、`websearch`、`markitdown`、`crawler`、`pty`）：选择 Python 解释器、启动 daemon、
> 准备 `libs/searxng` 源码（从 GitHub 自动 clone）和 `vendor/recoll` 源码、`opentool server build`、导出 `.ots`、重新生成并校验 `manifest.<platform>.json`。
> 每个 server 独立构建、独立报告失败。单独运行脚本时，已存在且是最新的 `server.ots` 会被跳过（`--force` 强制重建，`--only file,pty` 只构建指定的）；`setup.sh --servers` 总是带 `--force` 重建全部。
> 环境变量：`OPENTOOL_PYTHON`（指定 Python）、`OPENTOOL_BUILD_HOME`（让 daemon 使用独立的 HOME，不动你自己的 `~/.opentool`）。
> Python 解释器会先做一次 venv 冒烟测试（与各 server 的 `build_binary.py` 一样复制解释器）：uv / python-build-standalone 之类的发行版无法通过，会被跳过。
> **构建前请先退出 AgentOS Desktop**：daemon 固定监听 19627 端口，脚本只使用自己启动的 daemon（它决定构建看到的 PATH，并会在注册表里注册 / 删除 server），
> 发现端口已被不是它启动的 daemon 占用时会直接报错退出，不会复用也不会改动它。
> 下文是手工构建方式，也适用于不在内置 5 个之内的 server。
>
> **开源仓库中的布局**：构建所需的源码都是 git submodule：`packages/opentool-server-{file,websearch,markitdown,crawler,pty}`，以及它们的构建依赖
> `opentool-python`（file / markitdown / crawler 以 `../opentool-python` 引用，构建脚本按 `scripts/pins/opentool-python.pin` 按需 clone）；
> SearXNG 也按 `SEARXNG_REVISION` 按需 clone 到 `libs/searxng`。CLI 与 daemon 的源码是 `packages/opentool-util-cli`、`packages/opentool-util-daemon`。
> PTY、无头浏览器和串口服务通过 `npm ci` 安装各自锁文件指定的 `opentool-ts`，无需单独检出或编译 TypeScript SDK。
> 用 `./scripts/setup.sh --servers` 初始化它们并构建（CLI 与 daemon 缺失时会先构建它们）。下文的同级目录布局仍然有效：构建脚本默认优先使用已初始化的 submodule，
> 否则回退到同级目录（`../<名称>`，OpenTool 相关仓库还会找 `../opentool-hub/<名称>`）；用 `AGENTOS_SRC_MODE=sibling` 可强制使用同级目录。

所有 `opentool-server-*` 项目与 `agentos-desktop` 在同级目录下独立存在或在`opentool-hub`目录下存在，`opentool-hub` 包含 CLI、Daemon 和 opentool-dart：

```
FlutterProjects/                        # 父级目录
├── opentool-hub/
│   ├── opentool-util-cli/              # CLI 工具（已编译）
│   ├── opentool-util-daemon/           # Daemon 二进制（已编译）
│   └── opentool-dart/                  # opentool Dart SDK
├── opentool-server-headless-browser/   # Node.js + Playwright
├── opentool-server-modbus/             # Python
├── opentool-server-ni-visa/            # Python
├── opentool-server-pty/                # Node.js
├── opentool-server-serial-port/        # Node.js
├── opentool-server-stock/              # Dart
├── opentool-server-crawler/            # Python
├── opentool-server-markitdown/         # Python
├── opentool-server-file/               # Python (平台特定 Opentoolfile)
├── opentool-server-websearch/          # Dart/Shell
├── opentool-python/                    # Python SDK (被多个 server 依赖)
└── agentos-desktop/                    # 主项目
    └── assets/bin/opentool-server/     # 部署目标
```

### 确保 Daemon 运行

构建前必须确保 `opentool_daemon` 正在运行。**daemon 必须在前台运行**（后台运行会自动退出）。

推荐在独立终端中前台启动：
```bash
# macOS / Linux - 必须在前台运行
cd opentool-hub/opentool-util-daemon
./build/bundle/bin/opentool_daemon
```

```powershell
# Windows (PowerShell) - 新开一个终端窗口
cd opentool-hub\opentool-util-daemon
.\build\bundle\bin\opentool_daemon.exe
```

验证 daemon 是否在运行：
```bash
curl -s http://127.0.0.1:19627/opentool-daemon
# 正常返回: Route not found（表示 HTTP 服务正常）
```

> **注意**: daemon 通过 `nohup` 或 `&` 后台启动后会自动退出。必须在前台（或通过 AgentOS Desktop 自动启动）运行。

---

## 构建流程

### 更新代码
先更新opentool-util-cli、opentool-util-daemon、opentool-dart和每个opentool-server-*的git代码，碰到.lockfile之类的由本机生成的文件的冲突自动帮我解决并继续更新

### 变量定义

后续命令中使用以下变量，请根据实际路径调整：

```bash
# macOS / Linux
OPENTOOL_CLI="<path-to>/opentool-hub/opentool-util-cli/build/bundle/bin/opentool"
PARENT_DIR="<path-to>/FlutterProjects"
ASSETS_DIR="<path-to>/agentos-desktop/assets/bin/opentool-server"
TAG="0.1.0"
```

```powershell
# Windows (PowerShell)
$OPENTOOL_CLI = "<path-to>\opentool-hub\opentool-util-cli\build\bundle\bin\opentool.exe"
$PARENT_DIR = "<path-to>\FlutterProjects"
$ASSETS_DIR = "<path-to>\agentos-desktop\assets\bin\opentool-server"
$TAG = "0.1.0"
```

### 待构建项目清单

| 源项目目录名 | 构建名称 (--name) | assets 子目录名 | 类型 | macOS Opentoolfile | Windows Opentoolfile | TAG |
|---|---|---|---|---|---|---|
| opentool-server-headless-browser | opentool-server-headless-browser | headless-browser | Node.js | `./Opentoolfile.macos` | `./Opentoolfile.windows` | 0.1.0 |
| opentool-server-modbus | opentool-server-modbus | modbus | Python | `./Opentoolfile.macos` | `./Opentoolfile.windows` | 0.1.0 |
| opentool-server-ni-visa | opentool-server-ni-visa | ni-visa | Python | `./Opentoolfile.macos` | `./Opentoolfile.windows` | 0.1.0 |
| opentool-server-pty | opentool-server-pty | pty | Node.js | `./Opentoolfile.macos` | `./Opentoolfile` | 0.2.1 |
| opentool-server-serial-port | opentool-server-serial-port | serial-port | Node.js | `./Opentoolfile.macos` | `./Opentoolfile` | 0.1.0 |
| opentool-server-stock | opentool-server-stock | stock | Python/Dart | `./Opentoolfile.macos` | `./Opentoolfile.windows` | 0.1.0 |
| opentool-server-crawler | opentool-server-crawler | crawler | Python | `./Opentoolfile.macos` | `./Opentoolfile` | 0.2.0 |
| opentool-server-markitdown | opentool-server-markitdown | markitdown | Python | `./Opentoolfile.macos` | `./Opentoolfile` | 0.1.1 |
| opentool-server-file | opentool-server-file | file | Python | `./Opentoolfile.macos` | `./Opentoolfile.windows` | 0.1.1 |
| opentool-server-websearch | opentool-server-websearch | websearch | Python/Shell | `./Opentoolfile.macos` | `./Opentoolfile.windows` | 0.1.2 |

> **映射规则**：assets 子目录名 = 源项目目录名去掉 `opentool-server-` 前缀。
>
> **TAG 以 `assets/bin/opentool-server/<name>/server.json` 的 `version` 为准**：`scripts/build_opentool_servers.sh|ps1` 直接读取它作为 `--tag`，构建出的 `server.ots` 内部 `Opentoolfile.json` 的 `tag` 就是这个版本，daemon 也以此注册。`manifest.<平台>.json` 是由磁盘上的 `.ots` 生成的校验清单（path / digest / size + bundle id），**不声明单个 server 的版本**。手动构建时请让下表和下面的数组与 `server.json` 保持一致；`server.json` 与 server 源码自身声明的版本（`pyproject.toml` / `package.json`）不一致时，脚本会给出醒目警告（不中断）。

> **构建模式**：所有平台（macOS 和 Windows）的 Python 类 server 统一使用 PyInstaller `--onedir` 模式（产物为目录）。macOS 使用 `Opentoolfile.macos`，Windows 使用 `Opentoolfile` 或 `Opentoolfile.windows`，其 WORKDIR 均指向 `dist/<name>/`（onedir 产物目录）。onedir 模式启动更快、路径引用更稳定，且浏览器等外部资源可直接放在可执行文件旁边，无需依赖 `sys._MEIPASS` 临时目录。

> **Node.js 类 server**：headless-browser、pty、serial-port 不使用 PyInstaller。macOS 下使用 `Opentoolfile.macos`，会将 node 二进制打包进产物中（通过 `cp "$(which node)"` 复制），ENTRYPOINT 使用相对路径 `./node`。Windows 下 pty 和 serial-port 使用通用 `Opentoolfile`，headless-browser 使用 `Opentoolfile.windows`（原 `Opentoolfile` 包含 bash 语法在 Windows daemon 上无法执行，`Opentoolfile.windows` 通过 `tool/prepare_build.js` 完成构建目录准备）。

> **Python 版本要求**：
> 1. **必须使用 python.org 官方 universal2 安装包**（如 `python-3.13.x-macos11.pkg`），**禁止使用 Homebrew Python**。Homebrew 编译的 Python 其 `MACOSX_DEPLOYMENT_TARGET` 等于构建机器的 macOS 版本（如 26.0/27.0），PyInstaller 打包产物中的 `pyexpat.so` 等动态库会链接仅在新版 macOS 才有的 `libexpat` 符号（如 `_XML_SetAllocTrackerActivationThreshold`），导致在旧版 macOS 上运行时 `ImportError: Symbol not found`。python.org 的 universal2 安装包部署目标为 macOS 10.13，且 expat 为静态链接，可兼容 macOS 11+。
> 2. **必须 Python 3.12.1+**。3.12.0 有 CPython bug 导致 scipy 打包失败。推荐 **Python 3.13.x**（python.org universal2 安装包）。
>
> 安装路径：`/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13`
> 下载地址：https://www.python.org/downloads/

> **Windows Python 版本要求**：Windows 上应使用 **Python 3.12**（通过 `py -3.12` 调用）创建 venv。Python 3.14 的部分 C 扩展库（如 `lxml`、`msgspec`）尚无预编译 wheel，源码编译需要 `libxml2` 等系统库头文件，在 Windows 上不易配置。Python 3.12 的这些库均有预编译 wheel 可直接安装。注意 Python 3.12.0 存在 CPython bug（同上），如条件允许建议使用 3.12.1+。

> **`file` server 特殊说明**：`file` server 使用平台特定的 Opentoolfile，macOS 用 `Opentoolfile.macos`，Windows 用 `Opentoolfile.windows`。构建过程会自动从 `vendor/recoll` 编译 Recoll 原生模块（不再需要系统安装 recoll）。首次构建前需确保 `vendor/recoll` 源码已就绪（见 Step 0.6）。

> **`stock` server 特殊说明**：`stock` 的通用 `Opentoolfile` 调用 bash 脚本 `./tool/build_binary.sh`，在 Windows daemon 上无法执行。Windows 下需使用 `Opentoolfile.windows`，通过 `py -3.12 tool\build_binary_win.py` 构建。

> **`headless-browser` 特殊说明**：headless-browser 的通用 `Opentoolfile` 包含 `rm -rf`、`cp -R`、`PLAYWRIGHT_BROWSERS_PATH=0 npx ...` 等 bash 语法。Windows 下需使用 `Opentoolfile.windows`，通过 `node tool/prepare_build.js` 完成构建目录准备。**首次构建前**需在终端中手动运行 `npx playwright install chromium --no-shell`（设置 `$env:PLAYWRIGHT_BROWSERS_PATH = "0"`）安装浏览器到 node_modules 中。

### Step 0: Python 环境准备（Python 类 server 必需）

Python 类 server（modbus、ni-visa、crawler、markitdown、file、stock、websearch）使用 venv，构建前需确保 venv 使用 **python.org universal2 安装的 Python 3.13+** 且 pip 为最新版本：

```bash
# macOS / Linux
# 对每个 Python 类 server 执行（以 modbus 为例）
cd "${PARENT_DIR}/opentool-server-modbus"
rm -rf .venv
python3.14 -m venv .venv    # 或 python3.12（必须 >= 3.12.1）
.venv/bin/python -m pip install --upgrade pip
```

```powershell
# Windows (PowerShell)
# 使用 py -3.12 创建 venv（Python 3.14 的部分 C 扩展库如 lxml 无预编译 wheel，会导致构建失败）
cd "$PARENT_DIR\opentool-server-modbus"
Remove-Item -Recurse -Force .venv -ErrorAction SilentlyContinue
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install --upgrade pip
```

> **为什么必须使用 python.org universal2 安装包**：
> - **Homebrew Python 的 MACOSX_DEPLOYMENT_TARGET 过高**：Homebrew 编译 Python 时使用当前系统 SDK，产出的 `.so` 文件（如 `pyexpat.cpython-3xx-darwin.so`）会动态链接系统 `libexpat.1.dylib`，并要求仅在新版 macOS 中才有的符号（如 `_XML_SetAllocTrackerActivationThreshold`）。当产物在旧版 macOS 上运行时，系统 `libexpat` 缺少这些符号，导致 `ImportError: Symbol not found`。
> - **python.org universal2 安装包** 编译时 `MACOSX_DEPLOYMENT_TARGET=10.13`，`pyexpat` 等模块静态链接 expat，不依赖系统 `libexpat`，可兼容 macOS 11+ (Big Sur 及以上)。
> - Python 3.10 的 `dis.py` 模块与部分依赖包编译的 `.pyc` 字节码不兼容，导致 PyInstaller 在分析模块时抛出 `IndexError: tuple index out of range`。
> - **Python 3.12.0 存在 CPython bug**（[cpython#111774](https://github.com/python/cpython/issues/111774)，在 3.12.1 中修复），导致 PyInstaller 打包含 scipy 的项目（如 crawler，通过 crawl4ai -> nltk -> scipy 间接依赖）在运行时报 `NameError: name 'obj' is not defined`。
> - 推荐使用 **python.org Python 3.13.x**（下载地址：https://www.python.org/downloads/ ，选择 macOS universal2 installer）。

### Step 0.5: crawler 浏览器准备（构建 crawler 前必需）

crawler 现在会将 Chromium 浏览器一起打包到 `dist/` 中，使产物可独立运行。构建前需要准备浏览器缓存文件。

#### 方式一：使用 prefetch 脚本自动下载

```bash
# macOS / Linux
cd "${PARENT_DIR}/opentool-server-crawler"
.venv/bin/python tool/prefetch_browser.py
```

```powershell
# Windows (PowerShell)
cd "$PARENT_DIR\opentool-server-crawler"
.\.venv\Scripts\python.exe tool\prefetch_browser.py
```

#### 方式二：手工放置浏览器 ZIP（优先）

从 Playwright CDN 下载对应平台的 Chromium 压缩包（或使用已有的 ZIP 文件）：

- macOS ARM64: `chrome-mac-arm64.zip`
- Windows x64: `chrome-win64.zip`

先查询当前 Playwright 所需的 Chromium revision 号：

```bash
cd "${PARENT_DIR}/opentool-server-crawler"
.venv/bin/python -c "
import json; from pathlib import Path; import playwright
f = Path(playwright.__file__).resolve().parent / 'driver' / 'package' / 'browsers.json'
bs = json.loads(f.read_text())['browsers']
print(next(b['revision'] for b in bs if b['name'] == 'chromium'))
"
```

假设输出为 `1228`，则将 ZIP 解压到 `.playwright-browsers/chromium-1228/`：

```bash
# macOS
cd "${PARENT_DIR}/opentool-server-crawler"
REVISION=1228
mkdir -p ".playwright-browsers/chromium-${REVISION}"
unzip -q -o chrome-mac-arm64.zip -d ".playwright-browsers/chromium-${REVISION}/"
unzip -q -o chrome-win64.zip -d ".playwright-browsers/chromium-${REVISION}/"
xattr -dr com.apple.quarantine ".playwright-browsers/chromium-${REVISION}"
```

```powershell
# Windows (PowerShell)
cd "$PARENT_DIR\opentool-server-crawler"
$REVISION = "1228"
$cacheDir = ".playwright-browsers\chromium-$REVISION"
New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
Expand-Archive -Path chrome-win64.zip -DestinationPath $cacheDir -Force
Expand-Archive -Path chrome-mac-arm64.zip -DestinationPath $cacheDir -Force
```

解压后，确保以下路径的可执行文件存在：

```text
# macOS
.playwright-browsers/chromium-<revision>/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing

# Windows
.playwright-browsers/chromium-<revision>/chrome-win64/chrome.exe
```

> **同时打包两个平台**：可以在同一台机器上将 macOS 和 Windows 的浏览器文件都解压到同一个 `chromium-<revision>/` 目录中。构建脚本只会复制当前平台对应的浏览器文件到 `dist/`。

> **ZIP 文件可保留**：原始 ZIP 可留在 `chromium-<revision>/` 目录下，构建会自动排除 `.zip` 文件不复制到产物中。

> **macOS onedir 模式**：macOS 下 crawler 使用 onedir 构建，浏览器会被复制到 `dist/<name>/ms-playwright/` 目录下（与可执行文件同级），运行时自动从该路径查找浏览器。

### Step 0.55: websearch searxng 准备（构建 websearch 前必需）

websearch server 将 [SearXNG](https://github.com/searxng/searxng) 源码打包到产物中。构建脚本会根据 `SEARXNG_REVISION` 文件中记录的 commit 自动从 GitHub clone 到 `libs/searxng`（`--depth 1`），无需手动操作。

如果你需要使用自定义的 SearXNG 源码（开发/调试），可以手动将 `libs/searxng` 创建为符号链接或目录，构建脚本检测到它已存在时不会替换。

> **验证**：确保 `libs/searxng/searx/` 目录和 `libs/searxng/requirements.txt` 存在。

### Step 0.6: file server 构建准备（构建 file 前必需）

file server 使用 `build_standalone.sh` 从 `vendor/recoll` 源码编译 Recoll 原生模块。首次构建需要：

#### 1. 准备 vendor/recoll 源码

`vendor/recoll` 目录需包含 Recoll 源码。如果该目录为空，根据 `vendor/recoll-source.json` 中的信息克隆：

```bash
cd "${PARENT_DIR}/opentool-server-file"
git clone https://framagit.org/medoc92/recoll.git vendor/recoll
git -C vendor/recoll checkout --detach $(python3 -c "import json; print(json.load(open('vendor/recoll-source.json'))['revision'])")
```

#### 2. 安装系统构建依赖

macOS 需要通过 Homebrew 安装以下依赖：

```bash
brew install xapian libxslt libxml2 libiconv zlib meson ninja pkgconf
```

> **macOS 27 (Tahoe) 注意**：如果 `brew install` 报 `unknown or unsupported macOS version: :dunno`，先执行 `brew update` 更新 Homebrew，再重试安装。meson 和 ninja 也可通过 `pip3 install meson ninja` 作为替代方案。

> **keg-only 包说明**：Homebrew 安装的 libxslt、zlib、libiconv、libxml2 为 keg-only 包，不会自动链接到系统路径。`build_standalone.sh` 中的 `configure_macos_environment` 函数会自动从 `brew --prefix` 获取这些包的 `PKG_CONFIG_PATH`，但如果通过 opentool daemon 构建，daemon 进程需要能找到 `brew` 命令。

#### 3. 确保 opentool-python 存在

file server 构建时需要 `../opentool-python` 目录。`build_standalone.sh` 会自动从 GitLab 克隆（如果不存在），但如果已存在则直接使用。

### Step 1: 构建

进入每个项目目录，执行 `opentool server build`。macOS 下所有 server 统一使用 `Opentoolfile.macos`：Python 类使用 onedir 模式，Node.js 类会将 node 二进制打包进产物：

```bash
# macOS / Linux
# 所有使用 Opentoolfile.macos 的标准 TAG server
STANDARD_SERVERS=(headless-browser pty serial-port modbus ni-visa crawler stock)

for SERVER in "${STANDARD_SERVERS[@]}"; do
  echo "========== Building opentool-server-${SERVER} =========="
  cd "${PARENT_DIR}/opentool-server-${SERVER}"
  ${OPENTOOL_CLI} server build \
    --opentoolfile ./Opentoolfile.macos \
    --name "opentool-server-${SERVER}" \
    --tag "${TAG}"
done

# websearch（使用 Opentoolfile.macos）
echo "========== Building opentool-server-websearch =========="
cd "${PARENT_DIR}/opentool-server-websearch"
${OPENTOOL_CLI} server build \
  --opentoolfile ./Opentoolfile.macos \
  --name "opentool-server-websearch" \
  --tag "${TAG}"

# markitdown (TAG 为 0.1.1, 使用 Opentoolfile.macos)
echo "========== Building opentool-server-markitdown =========="
cd "${PARENT_DIR}/opentool-server-markitdown"
${OPENTOOL_CLI} server build \
  --opentoolfile ./Opentoolfile.macos \
  --name "opentool-server-markitdown" \
  --tag "0.1.1"

# file (使用 Opentoolfile.macos, TAG 为 0.1.1)
echo "========== Building opentool-server-file =========="
cd "${PARENT_DIR}/opentool-server-file"
${OPENTOOL_CLI} server build \
  --opentoolfile ./Opentoolfile.macos \
  --name "opentool-server-file" \
  --tag "0.1.1"
```

```powershell
# Windows (PowerShell) — 统一使用 onedir 模式
# 使用通用 Opentoolfile 的 server（Opentoolfile 内部已兼容 Windows）
$GENERIC_SERVERS = @("pty", "serial-port", "crawler", "markitdown")
foreach ($SERVER in $GENERIC_SERVERS) {
    Write-Host "========== Building opentool-server-$SERVER =========="
    Set-Location "$PARENT_DIR\opentool-server-$SERVER"

    $serverTag = $TAG
    if ($SERVER -eq "markitdown") { $serverTag = "0.1.1" }

    & $OPENTOOL_CLI server build `
        --opentoolfile .\Opentoolfile `
        --name "opentool-server-$SERVER" `
        --tag $serverTag
}

# 使用 Opentoolfile.windows 的 server
$WINDOWS_SERVERS = @("headless-browser", "modbus", "ni-visa", "stock", "websearch")
foreach ($SERVER in $WINDOWS_SERVERS) {
    Write-Host "========== Building opentool-server-$SERVER =========="
    Set-Location "$PARENT_DIR\opentool-server-$SERVER"

    & $OPENTOOL_CLI server build `
        --opentoolfile .\Opentoolfile.windows `
        --name "opentool-server-$SERVER" `
        --tag $TAG
}

# file (使用 Opentoolfile.windows, TAG 为 0.1.1)
Write-Host "========== Building opentool-server-file =========="
Set-Location "$PARENT_DIR\opentool-server-file"
& $OPENTOOL_CLI server build `
    --opentoolfile .\Opentoolfile.windows `
    --name "opentool-server-file" `
    --tag "0.1.1"
```

### Step 2: 导出并部署到 assets

构建完成后，将 .ots 文件导出到 `agentos_desktop/assets/bin/opentool-server/<server>/<platform>/server.ots`。

导出后的文件命名格式为 `native-opentool-server-{name}-{tag}-{os}-{cpuArch}.ots`，需要重命名为 `server.ots` 并放到对应的平台目录中。

#### 平台标识对照表

| 环境 | os | cpuArch | 平台目录名 |
|------|-----|---------|-----------|
| macOS Apple Silicon | macos | arm64 | darwin-arm64 |
| macOS Intel | macos | x64 | darwin-x64 |
| Windows x64 | windows | x64 | windows-x64 |

```bash
# macOS / Linux
PLATFORM="darwin-arm64"
OS_ARCH="macos-arm64"
TMPDIR=$(mktemp -d)

# Node.js 类 server
NODEJS_SERVERS=(headless-browser pty serial-port)
for SERVER in "${NODEJS_SERVERS[@]}"; do
  echo "========== Exporting opentool-server-${SERVER} =========="
  ${OPENTOOL_CLI} server export \
    "opentool-server-${SERVER}:${TAG}" \
    --output "${TMPDIR}"

  TARGET_DIR="${ASSETS_DIR}/${SERVER}/${PLATFORM}"
  mkdir -p "${TARGET_DIR}"
  mv "${TMPDIR}/native-opentool-server-${SERVER}-${TAG}-${OS_ARCH}.ots" \
     "${TARGET_DIR}/server.ots"
  echo "  -> ${TARGET_DIR}/server.ots"
done

# Python 类 server
PYTHON_SERVERS=(modbus ni-visa crawler stock websearch)
for SERVER in "${PYTHON_SERVERS[@]}"; do
  echo "========== Exporting opentool-server-${SERVER} =========="
  ${OPENTOOL_CLI} server export \
    "opentool-server-${SERVER}:${TAG}" \
    --output "${TMPDIR}"

  TARGET_DIR="${ASSETS_DIR}/${SERVER}/${PLATFORM}"
  mkdir -p "${TARGET_DIR}"
  mv "${TMPDIR}/native-opentool-server-${SERVER}-${TAG}-${OS_ARCH}.ots" \
     "${TARGET_DIR}/server.ots"
  echo "  -> ${TARGET_DIR}/server.ots"
done

# markitdown (TAG 0.1.1)
echo "========== Exporting opentool-server-markitdown =========="
${OPENTOOL_CLI} server export \
  "opentool-server-markitdown:0.1.1" \
  --output "${TMPDIR}"
TARGET_DIR="${ASSETS_DIR}/markitdown/${PLATFORM}"
mkdir -p "${TARGET_DIR}"
mv "${TMPDIR}/native-opentool-server-markitdown-0.1.1-${OS_ARCH}.ots" \
   "${TARGET_DIR}/server.ots"

# file (TAG 0.1.1)
echo "========== Exporting opentool-server-file =========="
${OPENTOOL_CLI} server export \
  "opentool-server-file:0.1.1" \
  --output "${TMPDIR}"
TARGET_DIR="${ASSETS_DIR}/file/${PLATFORM}"
mkdir -p "${TARGET_DIR}"
mv "${TMPDIR}/native-opentool-server-file-0.1.1-${OS_ARCH}.ots" \
   "${TARGET_DIR}/server.ots"

rm -rf "${TMPDIR}"
```

```powershell
# Windows (PowerShell)
$PLATFORM = "windows-x64"
$OS_ARCH = "windows-x64"
$TMPDIR = Join-Path $env:TEMP "opentool-export-$(Get-Random)"
New-Item -ItemType Directory -Path $TMPDIR -Force | Out-Null

$STANDARD_SERVERS = @("headless-browser", "modbus", "ni-visa", "pty", "serial-port", "stock", "crawler", "websearch")
foreach ($SERVER in $STANDARD_SERVERS) {
    Write-Host "========== Exporting opentool-server-$SERVER =========="
    & $OPENTOOL_CLI server export `
        "opentool-server-${SERVER}:${TAG}" `
        --output $TMPDIR

    $TARGET_DIR = Join-Path $ASSETS_DIR "$SERVER\$PLATFORM"
    New-Item -ItemType Directory -Path $TARGET_DIR -Force | Out-Null
    Move-Item -Force `
        (Join-Path $TMPDIR "native-opentool-server-${SERVER}-${TAG}-${OS_ARCH}.ots") `
        (Join-Path $TARGET_DIR "server.ots")
    Write-Host "  -> $TARGET_DIR\server.ots"
}

# markitdown (TAG 0.1.1)
Write-Host "========== Exporting opentool-server-markitdown =========="
& $OPENTOOL_CLI server export "opentool-server-markitdown:0.1.1" --output $TMPDIR
$TARGET_DIR = Join-Path $ASSETS_DIR "markitdown\$PLATFORM"
New-Item -ItemType Directory -Path $TARGET_DIR -Force | Out-Null
Move-Item -Force (Join-Path $TMPDIR "native-opentool-server-markitdown-0.1.1-${OS_ARCH}.ots") (Join-Path $TARGET_DIR "server.ots")

# file (TAG 0.1.1)
Write-Host "========== Exporting opentool-server-file =========="
& $OPENTOOL_CLI server export "opentool-server-file:0.1.1" --output $TMPDIR
$TARGET_DIR = Join-Path $ASSETS_DIR "file\$PLATFORM"
New-Item -ItemType Directory -Path $TARGET_DIR -Force | Out-Null
Move-Item -Force (Join-Path $TMPDIR "native-opentool-server-file-0.1.1-${OS_ARCH}.ots") (Join-Path $TARGET_DIR "server.ots")

Remove-Item -Recurse -Force $TMPDIR
```

### Step 3: 更新 server.json

每个 server 子目录下有一个 `server.json`，记录该 server 支持的平台。当新增平台时需要更新。

格式如下：
```json
{
    "id": "<server-name>",
    "version": "0.1.0",
    "platforms": {
        "darwin-arm64": "darwin-arm64/server.ots",
        "windows-x64": "windows-x64/server.ots"
    }
}
```

> 新增平台构建时，需在 `platforms` 中追加对应条目。`id` 对应 assets 子目录名（不含 `opentool-server-` 前缀）。

### Step 4: 更新 manifest.json（仅新增 server 时）

如果新增了全新的 server，需要在 `assets/bin/opentool-server/manifest.json` 的 `servers` 数组中添加对应条目：

```json
{
    "version": 1,
    "servers": [
        "file",
        "websearch",
        "stock",
        "modbus",
        "ni-visa",
        "headless-browser",
        "pty",
        "serial-port",
        "crawler",
        "markitdown"
    ]
}
```

---

## 最终 assets 目录结构

```
agentos_desktop/assets/bin/opentool-server/
├── manifest.json
├── headless-browser/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── modbus/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── ni-visa/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── pty/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── serial-port/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── stock/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── crawler/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── markitdown/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
├── file/
│   ├── server.json
│   ├── darwin-arm64/
│   │   └── server.ots
│   └── windows-x64/
│       └── server.ots
└── websearch/
    ├── server.json
    ├── darwin-arm64/
    │   └── server.ots
    └── windows-x64/
        └── server.ots
```

---

## 一键脚本

### macOS (bash/zsh)

```bash
#!/bin/bash
set -e

OPENTOOL_CLI="<path-to>/opentool-hub/opentool-util-cli/build/bundle/bin/opentool"
PARENT_DIR="<path-to>/FlutterProjects"
ASSETS_DIR="<path-to>/agentos-desktop/assets/bin/opentool-server"
TAG="0.1.0"
PLATFORM="darwin-arm64"
OS_ARCH="macos-arm64"

# 构建配置: server名 -> TAG:Opentoolfile
# 格式: "server_name|tag|opentoolfile"
# macOS 下所有 server 统一使用 Opentoolfile.macos
SERVERS=(
  "headless-browser|0.1.0|./Opentoolfile.macos"
  "modbus|0.1.0|./Opentoolfile.macos"
  "ni-visa|0.1.0|./Opentoolfile.macos"
  "pty|0.2.1|./Opentoolfile.macos"
  "serial-port|0.1.0|./Opentoolfile.macos"
  "stock|0.1.0|./Opentoolfile.macos"
  "crawler|0.2.0|./Opentoolfile.macos"
  "markitdown|0.1.1|./Opentoolfile.macos"
  "file|0.1.1|./Opentoolfile.macos"
  "websearch|0.1.2|./Opentoolfile.macos"
)

TMPDIR=$(mktemp -d)

for ENTRY in "${SERVERS[@]}"; do
  IFS='|' read -r SERVER SERVER_TAG OPENTOOLFILE <<< "$ENTRY"

  echo ""
  echo "=============================="
  echo "  Processing: ${SERVER} (tag=${SERVER_TAG})"
  echo "=============================="

  # Build
  cd "${PARENT_DIR}/opentool-server-${SERVER}"
  ${OPENTOOL_CLI} server build \
    --opentoolfile "${OPENTOOLFILE}" \
    --name "opentool-server-${SERVER}" \
    --tag "${SERVER_TAG}"

  # Export
  ${OPENTOOL_CLI} server export \
    "opentool-server-${SERVER}:${SERVER_TAG}" \
    --output "${TMPDIR}"

  # Deploy
  TARGET_DIR="${ASSETS_DIR}/${SERVER}/${PLATFORM}"
  mkdir -p "${TARGET_DIR}"
  mv "${TMPDIR}/native-opentool-server-${SERVER}-${SERVER_TAG}-${OS_ARCH}.ots" \
     "${TARGET_DIR}/server.ots"

  echo "  Done -> ${TARGET_DIR}/server.ots"
done

rm -rf "${TMPDIR}"
echo ""
echo "All servers built and deployed successfully."
```

### Windows (PowerShell)

```powershell
$ErrorActionPreference = "Stop"

$OPENTOOL_CLI = "<path-to>\opentool-hub\opentool-util-cli\build\bundle\bin\opentool.exe"
$PARENT_DIR = "<path-to>\FlutterProjects"
$ASSETS_DIR = "<path-to>\agentos-desktop\assets\bin\opentool-server"
$TAG = "0.1.0"
$PLATFORM = "windows-x64"
$OS_ARCH = "windows-x64"

# 构建配置: @{ Name; Tag; Opentoolfile }
# 统一使用 onedir 模式
# headless-browser、stock 在 Windows 下需要专用 Opentoolfile.windows（原 Opentoolfile 包含 bash 语法）
$SERVERS = @(
    @{ Name = "headless-browser"; Tag = "0.1.0"; Otf = ".\Opentoolfile.windows" },
    @{ Name = "modbus";           Tag = "0.1.0"; Otf = ".\Opentoolfile.windows" },
    @{ Name = "ni-visa";          Tag = "0.1.0"; Otf = ".\Opentoolfile.windows" },
    @{ Name = "pty";              Tag = "0.2.1"; Otf = ".\Opentoolfile" },
    @{ Name = "serial-port";      Tag = "0.1.0"; Otf = ".\Opentoolfile" },
    @{ Name = "stock";            Tag = "0.1.0"; Otf = ".\Opentoolfile.windows" },
    @{ Name = "crawler";          Tag = "0.2.0"; Otf = ".\Opentoolfile" },
    @{ Name = "markitdown";       Tag = "0.1.1"; Otf = ".\Opentoolfile" },
    @{ Name = "file";             Tag = "0.1.1"; Otf = ".\Opentoolfile.windows" },
    @{ Name = "websearch";        Tag = "0.1.2"; Otf = ".\Opentoolfile.windows" }
)

$TMPDIR = Join-Path $env:TEMP "opentool-export-$(Get-Random)"
New-Item -ItemType Directory -Path $TMPDIR -Force | Out-Null

foreach ($S in $SERVERS) {
    $SERVER = $S.Name
    $SERVER_TAG = $S.Tag

    Write-Host ""
    Write-Host "=============================="
    Write-Host "  Processing: $SERVER (tag=$SERVER_TAG)"
    Write-Host "=============================="

    # Build
    Set-Location "$PARENT_DIR\opentool-server-$SERVER"
    & $OPENTOOL_CLI server build `
        --opentoolfile $S.Otf `
        --name "opentool-server-$SERVER" `
        --tag $SERVER_TAG

    # Export
    & $OPENTOOL_CLI server export `
        "opentool-server-${SERVER}:${SERVER_TAG}" `
        --output $TMPDIR

    # Deploy
    $TARGET_DIR = Join-Path $ASSETS_DIR "$SERVER\$PLATFORM"
    New-Item -ItemType Directory -Path $TARGET_DIR -Force | Out-Null
    Move-Item -Force `
        (Join-Path $TMPDIR "native-opentool-server-${SERVER}-${SERVER_TAG}-${OS_ARCH}.ots") `
        (Join-Path $TARGET_DIR "server.ots")

    Write-Host "  Done -> $TARGET_DIR\server.ots"
}

Remove-Item -Recurse -Force $TMPDIR
Write-Host ""
Write-Host "All servers built and deployed successfully."
```

---

## 常见问题

### python 命令找不到

macOS 上默认只有 `python3`，部分 Opentoolfile 中写的是 `python`。解决方式是在 Opentoolfile 的 RUN 命令中使用 fallback 语法：

```
RUN python tool/build_binary.py || python3 tool/build_binary.py || py -3 tool/build_binary.py
```

### PyInstaller 与 Python 版本兼容性

**Python 3.10**：PyInstaller 会因 `dis.py` 模块的兼容性问题抛出 `IndexError: tuple index out of range`。

**Python 3.12.0**：CPython bug 导致 PyInstaller 打包的 scipy 在运行时报 `NameError: name 'obj' is not defined`。该 bug 在 3.12.1 中修复。

**Homebrew Python (任何版本)**：`MACOSX_DEPLOYMENT_TARGET` 等于构建机器 macOS 版本，产物中 `pyexpat.so` 等动态库会链接系统 `libexpat` 的新符号（如 `_XML_SetAllocTrackerActivationThreshold`），导致在旧版 macOS 上报 `ImportError: Symbol not found ... (built for macOS 26.0 which is newer than running OS)`。

解决方式：使用 **python.org universal2 安装包**（如 Python 3.13.x）创建 venv。

```bash
rm -rf .venv
/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13 -m venv .venv
.venv/bin/python -m pip install --upgrade pip
```

### Python venv pip 版本过旧

Python 3.10 自带的 pip 21.x 不支持 `pyproject.toml` 的 editable 安装。即使使用 Python 3.12，建议也先升级 pip：

```bash
.venv/bin/python -m pip install --upgrade pip
```

### daemon 无法在后台运行

`opentool_daemon` 通过 `nohup`、`&`、`disown` 等方式后台运行时会自动退出。必须在前台运行：

```bash
# 在独立终端窗口中运行
./opentool-hub/opentool-util-daemon/build/bundle/bin/opentool_daemon
```

### daemon 锁文件冲突

如果遇到 `servers.lock` 相关错误，说明有其他 daemon 实例正在运行或异常退出后留下了锁文件。解决方式：

```bash
rm -f ~/.opentool/db/servers.lock ~/.opentool/db/tools.lock ~/.opentool/db/internal_servers.lock
```

### crawler 构建产物很大 (800M+)

crawler 从最新版本起会将 Chromium 浏览器打包到产物中，使目标机器无需安装 Python、Playwright 或浏览器。这导致 `.ots` 文件约 800M。这是正常的。macOS onedir 模式下，浏览器位于 `dist/<name>/ms-playwright/`。

### crawler 浏览器 revision 不匹配

如果升级了 Playwright 版本，浏览器 revision 号会变化。需要重新准备浏览器缓存：

```bash
# 查看新 revision 和下载地址
.venv/bin/python -m playwright install --dry-run chromium --no-shell
# 重新下载或手工准备对应 revision 的浏览器文件
.venv/bin/python tool/prefetch_browser.py --force
```

### file server 构建报 recoll 错误

file server 从 v0.1.1 起使用 `build_standalone.sh` 自动从 `vendor/recoll` 源码编译 Recoll 原生模块。常见问题：

1. **`vendor/recoll` 目录为空**：需手动克隆 Recoll 源码，参见 Step 0.6。
2. **缺少系统构建依赖**（meson, ninja, xapian-core, libxslt, zlib）：macOS 通过 `brew install` 安装，参见 Step 0.6。
3. **Compiler cc cannot compile programs**：检查 `$TMPDIR` 目录是否存在（`mkdir -p "$TMPDIR"`），macOS 上 clang 需要有效的临时目录。
4. **keg-only 包 pkg-config 找不到**：`build_standalone.sh` 的 `configure_macos_environment` 会自动设置 `PKG_CONFIG_PATH`，但需确保 formula 列表包含 `zlib`。如通过 daemon 构建失败，可尝试先手动运行 `./tool/build_standalone.sh` 验证。

### Windows 构建：Opentoolfile 中 bash 语法不兼容

opentool daemon 在 Windows 上通过 `cmd.exe` 执行 Opentoolfile 中的 RUN 指令。以下 bash 语法会导致构建失败：

- `./script.sh`（bash 脚本调用）
- `VAR=value command`（内联环境变量）
- `rm -rf`、`cp -R`、`mkdir -p` 等 Unix 命令

因此部分 server 需要独立的 `Opentoolfile.windows`：

**headless-browser**：原 `Opentoolfile` 使用 `rm -rf`、`cp -R`、`cp -RL` 和 `PLAYWRIGHT_BROWSERS_PATH=0 npx ...` 等 bash 语法。`Opentoolfile.windows` 改为调用 `node tool/prepare_build.js` 完成构建目录准备（使用 `robocopy` 替代 `cp`），并需要提前通过 `npx playwright install chromium --no-shell` 安装浏览器（daemon 内执行此命令可能卡住，建议在终端中手动执行一次）。

**stock**：原 `Opentoolfile` 调用 `./tool/build_binary.sh`（bash 脚本）。`Opentoolfile.windows` 改为调用 `py -3.12 tool\build_binary_win.py`，该脚本等效执行 venv 内的 PyInstaller 构建。

**file**：Windows 下 `build_recoll_windows.py` 中 CMake 参数使用 `pathlib.Path` 生成的 Windows 路径（包含反斜杠 `\`），CMake 会将其解释为转义字符导致报 `Invalid character escape`。已通过 `_cmake_path()` 函数将路径中的 `\` 转为 `/` 修复。

### Windows 构建：Python 版本选择

Windows 上应使用 `py -3.12` 而非 `python` 或 `python3` 来创建 venv。原因是 Python 3.14 的部分 C 扩展库（如 `lxml`）尚无预编译 wheel，源码编译需要 `libxml2` 等系统库头文件，在 Windows 上通常不可用。Python 3.12 的这些库均有预编译 wheel 可直接安装。

### 全平台 onedir 模式说明

所有平台（macOS 和 Windows）的 Python 类 server（modbus、ni-visa、crawler、markitdown、file、stock、websearch）统一使用 PyInstaller `--onedir` 模式构建。产出目录 `dist/<name>/`，包含可执行文件和依赖目录 `dist/<name>/_internal/`。

onedir 优势：启动更快（无需解压到临时目录）、路径引用稳定（`sys.executable` 直接在产物目录中）、调试更方便、兼容性更好。浏览器等外部资源可直接放在可执行文件旁边，无需依赖 `sys._MEIPASS` 临时解压目录。所有依赖（包括动态链接库）均已打包在 `_internal/` 目录中，不依赖宿主机任何环境。

### 查看已构建的 server 列表

```bash
opentool server ls
```

### 删除旧的构建产物

```bash
opentool server rm <serverId>
```
