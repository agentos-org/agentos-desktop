# build_assets.ps1
# Build the contents of assets\bin (binary services and bundled apps) from the pinned source submodules.
#
# This is what scripts\setup.ps1 runs. It contains only the asset-producing phases of the release build and none of the
# release steps (the optional git pull / submodule bump of the project, flutter release build, installer, appcast), which stay in
# scripts\build_windows.ps1. Both scripts share scripts\lib\assets_build.ps1, so the produced assets are identical.
#
# Phases:
#   - Harness submodule init (only when harness_server / the harness app are built; honours $env:GITHUB_PROXY_PREFIX)
#   - Dart SDK preflight (see scripts\build_preflight.ps1)
#   - binaries: agent_server, opentool CLI / daemon, harness_server, OpenTool builtin manifest
#   - bundled apps: agentos-chat, harness, fenn-files, bret-browser, cory-text, agentos-pet
#   The OpenTool server .ots files are built by scripts\build_opentool_servers.ps1 (setup.ps1 runs it).
#
# Usage: powershell -ExecutionPolicy Bypass -File scripts\build_assets.ps1 [-SkipBinaries] [-SkipTools] [-SkipHarness] [-SkipApps] [-Pull]
#                                                                     [-NoFailOnPullError] [-NoPub] [-FlutterSdk <dir>]

param(
    [switch]$SkipBinaries,
    [switch]$SkipTools,
    [switch]$SkipHarness,
    [switch]$SkipApps,
    [switch]$Pull,
    [switch]$SkipPull,
    [switch]$NoFailOnPullError,
    [switch]$NoPub,
    [string]$FlutterSdk = "",
    [switch]$Help
)

# Force UTF-8 encoding to avoid garbled Chinese text (the file needs a BOM for Windows PowerShell 5.1)
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
chcp 65001 | Out-Null

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir

# The sources are pinned submodules: nothing is pulled unless -Pull is given (it only affects sibling checkouts,
# submodules are never moved). The flutter release build is not part of this script.
$SkipPull = -not $Pull
$SkipBuild = $true

if ($Help) {
    Write-Host "Usage: build_assets.ps1 [options]"
    Write-Host "  -SkipBinaries          Skip the binary build (agent_server / opentool CLI / daemon / harness_server)"
    Write-Host "  -SkipTools             Skip building agent_server / opentool CLI / daemon during the binary build"
    Write-Host "  -SkipHarness           Skip building the HarnessKit sidecar (harness_server) during the binary build"
    Write-Host "  -SkipApps              Skip building all bundled_apps"
    Write-Host "  -Pull                  git pull the sibling source directories before building; not pulled by default, submodules always stay pinned to the commits recorded by the parent repository"
    Write-Host "  -NoFailOnPullError     Do not abort when git pull fails (only together with -Pull)"
    Write-Host "  -NoPub                 Add --no-pub to all flutter/dart commands (offline build)"
    Write-Host "  -FlutterSdk <dir>      Specify the Flutter SDK root directory (the environment variable FLUTTER_SDK also works)"
    Write-Host "Environment variables:"
    Write-Host "  GITHUB_PROXY_PREFIX                GitHub proxy prefix (e.g. https://gh-proxy.com/), used to clone the codex / codex-relay / deepseek-harness engine submodules of Harness"
    Write-Host "  AGENTOS_SUBMODULE_MAX_ATTEMPTS     Maximum attempts to initialize the Harness submodule (default 2, interval AGENTOS_SUBMODULE_RETRY_DELAY seconds, default 5)"
    Write-Host "  HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1  Allow a dirty packages\agentos-harness worktree (local debugging only, the source-revision carries -dirty-local)"
    Write-Host "  OPENTOOL_BUNDLE_VERSION            Version written to the OpenTool builtin manifest (default 0.5.3)"
    Write-Host "  FLUTTER_SDK_SEARCH_DIRS            Additional Flutter SDK search directories (semicolon-separated, subdirectories are SDKs of each version)"
    exit 0
}

# Shared asset-building library (also used by scripts\build_windows.ps1): logging, git pull helpers, the Dart SDK
# preflight, Harness submodule init and the phase functions. It reads the parameters of this script.
. (Join-Path $ScriptDir "lib\assets_build.ps1")

function Main {
    Log-Step "AgentOS assets\bin build (binaries + bundled_apps)"
    Write-Host "Project dir:  $ProjectDir"
    Write-Host "Platform:     $Platform"
    Write-Host "Options: SkipBinaries=$SkipBinaries SkipTools=$SkipTools SkipHarness=$SkipHarness SkipApps=$SkipApps SkipPull=$SkipPull NoPub=$NoPub"
    Write-Host ""

    # Work around the Windows 260-character path limit: must run before any git pull / submodule update / cargo / pnpm call
    Initialize-LongPathEnvironment -ProjectDir $ProjectDir

    # Harness submodule (+ nested engines when harness_server is built): only when this run needs it
    Initialize-AssetsHarness

    # Pre-build checks: Dart SDK version / Harness worktree
    Assert-BuildToolchain

    Log-Step "Building binary services"
    Invoke-AssetsBuildBinaries

    Log-Step "Building bundled_apps"
    Invoke-AssetsBuildApps

    Log-Success "assets\bin build completed"
}

try {
    Main
} finally {
    # Revert files that the build tools rewrote inside the submodule checkouts (also when the build fails)
    Restore-BuildSideEffects
}
