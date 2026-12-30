# build_windows.ps1
# AgentOS Desktop Windows one-click build script
# Features:
#   1. check out the pinned commits of the submodules this build uses, initialising the ones that are not checked out yet. A release
#      is built from exactly what is committed: nothing is pulled and no pin is moved unless you ask for it
#        -Pull  git pull of this repository and of the local path dependencies
#        -Bump  move the submodules to the tip of the branch they track (scripts\bump_submodule.ps1 -All, without
#               packages/opentool-server-*, which a release build never uses: the new pins are staged,
#               never committed)
#      (the whole phase is skipped with -SkipPull)
#   2. build all binary services (liteagent_server, opentool-cli, opentool-daemon)
#   3. Build all bundled_apps (Flutter and Vitul Windows apps); Fenn and Cory regenerate their launcher icon
#      (assets\bin\bundled_apps\<id>\icon.png) from their app-icon.png on every build (scripts\build_vitul_bundled_apps.ps1)
#   4. Build the agentos_desktop Windows Release package (AGENTOS_OFFICIAL_BUILD=true in the environment or in scripts\.env marks
#      an official release: only then is the built-in update feed enabled, see lib/services/update/update_config.dart)
#   5. Generate the Windows installer using Inno Setup
#
# Usage: powershell -ExecutionPolicy Bypass -File scripts\build_windows.ps1 [-Pull] [-Bump] [-SkipPull] [-SkipBinaries] [-SkipHarness] [-SkipApps] [-SkipBuild] [-SkipInstaller] [-NoFailOnPullError] [-NoPub] [-FlutterSdk <dir>] [-InnoSetupPath <path>]
#
# Inno Setup compiler (ISCC.exe) lookup order (phase 5):
#   -InnoSetupPath / INNO_SETUP_PATH (an ISCC.exe file or the Inno Setup install directory; never silently replaced by another
#   installation, an invalid path aborts the build up front) > default install directories (Inno Setup 7 / 6 / 5) > PATH
#
# Build preflight checks (after phase 1 and before the time-consuming builds):
#   - the Dart/Flutter SDK must meet the environment.sdk lower bound of each pubspec.yaml; when it does not, the
#     the SDK specified by -FlutterSdk / FLUTTER_SDK, or automatically use a satisfying version in the sibling directories of the current Flutter SDK
#   - The packages\agentos-harness worktree must be clean (for local debugging, HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 can be set)
#   See scripts\build_preflight.ps1 for details
#
# Phases 2 and 3 (binaries, bundled apps) live in scripts\lib\assets_build.ps1 and are also what scripts\build_assets.ps1
# (used by scripts\setup.ps1) runs on its own, without any of the release steps of this script.

param(
    [switch]$Pull,
    [switch]$Bump,
    [switch]$SkipPull,
    [switch]$SkipBinaries,
    [switch]$SkipHarness,
    [switch]$SkipApps,
    [switch]$SkipBuild,
    [switch]$SkipInstaller,
    [switch]$SkipAppcast,
    [string]$AppcastBaseUrl = "",
    [string]$AppcastNotes = "",
    [string]$AppcastDescription = "",
    [switch]$NoFailOnPullError,
    [switch]$NoPub,
    [string]$FlutterSdk = "",
    [string]$InnoSetupPath = "",
    [switch]$Help
)

# Force UTF-8 encoding to avoid garbled Chinese text (the file does not need a BOM)
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
chcp 65001 | Out-Null

$ErrorActionPreference = "Stop"

# ============================================================================
# Global variables
# ============================================================================
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir

# -SkipPull is the "touch nothing" switch (skips the whole phase 1, submodule checkout included): it wins over -Pull / -Bump
$SkipPhase1 = [bool]$SkipPull
if ($SkipPhase1) {
    $Pull = $false
    $Bump = $false
}
# $SkipPull is what the shared library reads: phases 2 and 3 `git pull` the source directory of every binary / app they build
# unless it is set. A release is built from what is committed, so that happens only with -Pull.
$SkipPull = -not [bool]$Pull

# Shared asset-building library (also used by scripts\build_assets.ps1 / setup.ps1): logging, git pull helpers, the Dart
# SDK preflight, Harness submodule init and the phase 2 (binaries) / phase 3 (bundled apps) functions. It defines
# $ParentDir, $AssetsBin, $Platform, $HarnessRoot, sources src_layout / build_preflight / build_longpath and sets
# the pub mirrors. It reads the parameters of this script ($SkipPull, $SkipBinaries, $SkipApps, ...).
# ($SkipPull is derived from -Pull above; -SkipPull itself is $SkipPhase1.)
. (Join-Path $ScriptDir "lib\assets_build.ps1")

# Inno Setup compiler location (-InnoSetupPath takes precedence over the INNO_SETUP_PATH environment variable)
if (-not $InnoSetupPath -and $env:INNO_SETUP_PATH) { $InnoSetupPath = $env:INNO_SETUP_PATH }

# ============================================================================
# Help
# ============================================================================
if ($Help) {
    Write-Host "Usage: build_windows.ps1 [options]"
    Write-Host "  (default)                 Build from the committed content: only check out the submodules used by this build at their pinned commits (initializing them first if needed),"
    Write-Host "                         no git pull, and the submodule pins are not moved"
    Write-Host "  -Pull                  Phase 1: git pull this repository and the recursive local dependencies first (does not move submodules)"
    Write-Host "  -Bump                  Phase 1: upgrade the submodules to the latest commit of their tracked branches and stage them (no commit),"
    Write-Host "                         i.e. runs scripts\bump_submodule.ps1 -All, excluding the ones release builds do not need:"
    Write-Host "                         packages/opentool-server-*; the upgraded pins must be reviewed and committed manually"
    Write-Host "  -SkipPull              Skip the whole phase 1 (including submodule checkout/sync)"
    Write-Host "  -SkipBinaries          Skip the binary build"
    Write-Host "  -SkipApps              Skip building bundled_apps"
    Write-Host "  -SkipBuild             Skip the final flutter build"
    Write-Host "  -SkipInstaller         Skip generating the Inno Setup installer"
    Write-Host "  -SkipAppcast           Skip Appcast generation"
    Write-Host "  -AppcastBaseUrl <url>  Base URL of the appcast file service"
    Write-Host "  -AppcastNotes <url>    appcast Release notes URL"
    Write-Host "  -AppcastDescription <text>  Update description (empty if not specified)"
    Write-Host "  -NoFailOnPullError     Do not abort when git pull / submodule upgrade and sync fails (aborts by default)"
    Write-Host "  -NoPub                 Add --no-pub to all flutter/dart commands (offline build)"
    Write-Host "  -FlutterSdk <dir>      Specify the Flutter SDK root directory (the environment variable FLUTTER_SDK also works)"
    Write-Host "                         When not specified and the current Dart is below the pubspec requirement, a version that satisfies it is picked automatically from the directory next to the current Flutter SDK"
    Write-Host "  -InnoSetupPath <path>  Specify the Inno Setup compiler: the ISCC.exe file path, or the Inno Setup install directory (the environment variable INNO_SETUP_PATH also works)"
    Write-Host "                         When not specified, the default install directories (Inno Setup 7/6/5) and PATH are searched in turn; an invalid path fails immediately and does not fall back to other installs"
    Write-Host "Environment variables:"
    Write-Host "  AGENTOS_OFFICIAL_BUILD=true        Official release build (can also be set in scripts\.env): adds --dart-define=AGENTOS_OFFICIAL_BUILD=true to flutter build,"
    Write-Host "                                     enables the built-in official update feed; when unset, the built App does not check for updates automatically (default for forks / self-built packages)"
    Write-Host "  HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1  Allow a dirty packages\agentos-harness worktree (local debugging only, the source-revision carries -dirty-local)"
    Write-Host "  FLUTTER_SDK_SEARCH_DIRS            Additional Flutter SDK search directories (semicolon-separated, subdirectories are SDKs of each version)"
    Write-Host "  INNO_SETUP_PATH                    Inno Setup compiler: the ISCC.exe file path or the Inno Setup install directory (equivalent to -InnoSetupPath, the parameter takes precedence)"
    Write-Host "  AGENTOS_SHORT_BUILD_ROOT           Short-path build root, used to work around the Windows 260-character path limit (cargo target / pnpm deploy output; default <project drive>\aosb)"
    Write-Host "  AGENTOS_NET_MAX_ATTEMPTS           Maximum attempts when a cargo build (including git dependency downloads) hits a network error (default 8, interval AGENTOS_NET_RETRY_DELAY seconds, default 15)"
    Write-Host "  AGENTOS_SKIP_GIT_GLOBAL_LONGPATHS=1  Do not modify the git global config core.longpaths (needed by cargo/libgit2 to check out dependencies with long file names)"
    Write-Host "  AGENTOS_GIT_PULL_MAX_ATTEMPTS      Maximum attempts when git pull hits a network error (default 6)"
    Write-Host "  AGENTOS_GIT_PULL_RETRY_DELAY       Seconds to wait after a git pull network error (default 5)"
    Write-Host "  GITHUB_PROXY_PREFIX                GitHub proxy prefix (e.g. https://gh-proxy.com/), used to clone the codex / codex-relay / deepseek-harness engine submodules of Harness"
    Write-Host "  AGENTOS_SUBMODULE_MAX_ATTEMPTS     Maximum attempts to initialize the Harness submodule (default 2)"
    Write-Host "  AGENTOS_SUBMODULE_RETRY_DELAY      Seconds to wait after a Harness submodule initialization failure (default 5)"
    Write-Host "  -Help                  Show help"
    exit 0
}


# ============================================================================
# Name patterns of other platform directories (used to exclude resources of non-current platforms)
# ============================================================================
$OtherPlatformPatterns = @("darwin-*", "linux-*", "macos-*")

function Test-IsOtherPlatformDir {
    param([string]$DirName)
    foreach ($pattern in $OtherPlatformPatterns) {
        if ($DirName -like $pattern) { return $true }
    }
    return $false
}


# ============================================================================
# Copy-BundledAppsForPlatform: copy only the content of bundled_apps relevant to the current platform
# Exclude other platform directories (e.g. darwin-arm64 contains macOS .app symlinks, whose copy would fail on Windows)
# Electron apps containing long paths skip automatic copying and are handled manually by the user
# ============================================================================
$script:ManualCopyApps = @()

function Copy-BundledAppsForPlatform {
    param(
        [string]$SrcDir,
        [string]$DstDir,
        [string]$Platform
    )

    $skipApps = @()

    Get-ChildItem -Path $SrcDir -File -ErrorAction SilentlyContinue | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination $DstDir -Force
    }

    Get-ChildItem -Path $SrcDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Name -in $skipApps) {
            $skipAppDir = Join-Path $DstDir $_.Name
            if (-not (Test-Path $skipAppDir)) { New-Item -ItemType Directory -Path $skipAppDir -Force | Out-Null }
            Get-ChildItem -Path $_.FullName -File -ErrorAction SilentlyContinue | ForEach-Object {
                Copy-Item -Path $_.FullName -Destination $skipAppDir -Force
            }
            $appSrc = Join-Path $_.FullName $Platform
            $appDst = Join-Path $skipAppDir $Platform
            if (Test-Path $appSrc) {
                $script:ManualCopyApps += @{ Name = $_.Name; Src = $appSrc; Dst = $appDst }
                Log-Warn "Skipping the automatic copy (path too long): $($_.Name) -- you will be prompted to copy it manually before packaging"
            }
            return
        }

        $appSrc = $_.FullName
        $appDst = Join-Path $DstDir $_.Name
        if (-not (Test-Path $appDst)) { New-Item -ItemType Directory -Path $appDst -Force | Out-Null }

        Get-ChildItem -Path $appSrc -File -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -Path $_.FullName -Destination $appDst -Force
        }

        $platformDir = Join-Path $appSrc $Platform
        if (Test-Path $platformDir) {
            $platformDst = Join-Path $appDst $Platform
            if (-not (Test-Path $platformDst)) { New-Item -ItemType Directory -Path $platformDst -Force | Out-Null }
            # robocopy natively supports paths longer than 260 characters (Copy-Item does not under Windows PowerShell 5.1)
            Copy-DirectoryLongAware -Source $platformDir -Destination $platformDst
        }
    }
}

# ============================================================================
# Copy-ServiceForPlatform: copy only the current platform's and shared content of the service directory
# Skip other platform subdirectories such as darwin-*, linux-*, macos-*
# ============================================================================
function Copy-ServiceForPlatform {
    param(
        [string]$SrcDir,
        [string]$DstDir
    )

    $excludePatterns = @('.DS_Store', '._*', '*.db')

    Get-ChildItem -Path $SrcDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch '^\.' -and $_.Extension -ne '.db' } |
        ForEach-Object { Copy-Item -Path $_.FullName -Destination $DstDir -Force }

    Get-ChildItem -Path $SrcDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        if (Test-IsOtherPlatformDir $_.Name) {
            Log-Info "    Skipping other platform directory: $($_.Name)"
            return
        }
        $subDst = Join-Path $DstDir $_.Name
        if (-not (Test-Path $subDst)) { New-Item -ItemType Directory -Path $subDst -Force | Out-Null }

        # Copy the files directly under that subdirectory
        Get-ChildItem -Path $_.FullName -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch '^\.' -and $_.Extension -ne '.db' } |
            ForEach-Object { Copy-Item -Path $_.FullName -Destination $subDst -Force }

        # Iterate over second-level subdirectories and filter by platform
        Get-ChildItem -Path $_.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            if (Test-IsOtherPlatformDir $_.Name) {
                Log-Info "    Skipping other platform directory: $($_.Parent.Name)\$($_.Name)"
                return
            }
            $subSubDst = Join-Path $subDst $_.Name
            if (-not (Test-Path $subSubDst)) { New-Item -ItemType Directory -Path $subSubDst -Force | Out-Null }
            # Deep directories such as harness_server\windows-x64\bundle\vendor\deepseek-harness\node_modules exceed 260 characters,
            # so robocopy (native long path support) must be used instead of Copy-Item
            Copy-DirectoryLongAware -Source $_.FullName -Destination $subSubDst -ExcludeFiles $excludePatterns
        }
    }
}


# ============================================================================
# Resolve-IsccPath: locate the Inno Setup compiler (ISCC.exe), returns $null when it cannot be found
#   -ExplicitPath given (-InnoSetupPath / INNO_SETUP_PATH): an ISCC.exe file, or the Inno Setup install directory containing ISCC.exe.
#                   It is never silently replaced by another installation: an invalid path returns $null instead of falling back.
#   -ExplicitPath empty: default install directories (Inno Setup 7 / 6 / 5), then PATH
# ============================================================================
function Resolve-IsccPath {
    param([string]$ExplicitPath = "")

    if ($ExplicitPath) {
        # Tolerate surrounding quotes / whitespace and %VAR% references; the path may contain spaces
        $explicit = [Environment]::ExpandEnvironmentVariables($ExplicitPath.Trim().Trim('"', "'").Trim())
        if (-not $explicit) { return $null }

        if (Test-Path -LiteralPath $explicit -PathType Container) {
            $explicit = Join-Path $explicit "ISCC.exe"
        }
        if (Test-Path -LiteralPath $explicit -PathType Leaf) {
            return (Resolve-Path -LiteralPath $explicit).ProviderPath
        }
        return $null
    }

    $isccCandidates = @(
        "${env:ProgramFiles}\Inno Setup 7\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 7\ISCC.exe",
        "${env:ProgramFiles}\Inno Setup 6\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 5\ISCC.exe",
        "${env:ProgramFiles}\Inno Setup 5\ISCC.exe"
    )
    foreach ($candidate in $isccCandidates) {
        if (Test-Path $candidate) { return $candidate }
    }

    $isccInPath = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
    if ($isccInPath) { return $isccInPath.Source }
    return $null
}


# ============================================================================
# Main flow
# ============================================================================

function Main {
    Log-Step "AgentOS Desktop Windows build script"
    Write-Host "Project dir:  $ProjectDir"
    Write-Host "Parent dir:   $ParentDir"
    Write-Host "Platform:     $Platform"
    Write-Host "Options: Pull=$Pull Bump=$Bump SkipPull=$SkipPhase1 SkipBinaries=$SkipBinaries SkipApps=$SkipApps SkipBuild=$SkipBuild SkipInstaller=$SkipInstaller SkipAppcast=$SkipAppcast NoFailOnPullError=$NoFailOnPullError NoPub=$NoPub InnoSetupPath=$InnoSetupPath"
    Write-Host ""

    # Validate an explicitly specified Inno Setup path up front, so a typo does not surface only after the time-consuming builds
    if (-not $SkipInstaller -and $InnoSetupPath) {
        if (-not (Resolve-IsccPath -ExplicitPath $InnoSetupPath)) {
            Log-Error "The specified Inno Setup path is invalid: $InnoSetupPath"
            Log-Warn "-InnoSetupPath / INNO_SETUP_PATH should point to the ISCC.exe file, or to an Inno Setup install directory containing ISCC.exe"
            exit 1
        }
    }

    # Work around the Windows 260-character path limit: must run before any git pull / submodule update / cargo / pnpm call
    Initialize-LongPathEnvironment -ProjectDir $ProjectDir

    # ===========================================================================
    # Phase 1: submodule checkout (and, only when asked for, pull / bump)
    # ===========================================================================
    Log-Step "Phase 1/6: Check out submodules (optional: pull the latest code with -Pull, upgrade submodules with -Bump)"

    if (-not $SkipPhase1) {
        # A release is built from what is committed. Pulling and bumping are deliberate, opt-in maintainer actions.
        if ($Pull) {
            Git-PullRepo -RepoPath $ProjectDir
        }
        if ($Bump) {
            # Move the submodule pins to the tip of their tracked branches (scripts\bump_submodule.ps1 -All; staged, not committed).
            # The submodules a release build never uses (packages/opentool-server-*) are left alone.
            # Skipped for a detached HEAD (fixed-version checkout), like the pull itself.
            Bump-AssetsSubmodules
        }
        # The pull and the bump may have moved the submodule pins: check out the pinned commits of the submodules this run builds from
        # (initialising the ones that are not checked out yet) before anything is built from them.
        Sync-AssetsSubmodules
        if ($Pull) {
            Pull-LocalDeps -ProjectPath $ProjectDir
            Log-Success "Phase 1 completed: pulled $($script:PulledCount) repo(s)"
        } else {
            Log-Success "Phase 1 completed: submodules checked out at the committed pins (no git pull, use -Pull)"
        }
        if (-not $Bump) {
            Log-Info "The submodule pins are unchanged (add -Bump to upgrade them to the latest commit of their branches)"
        }
    } else {
        Log-Warn "Skipping phase 1: git pull / submodule upgrade / submodule sync (-SkipPull)"
    }

    # Initialise the pinned Harness submodule (and its nested engines) when harness_server / the harness app are built.
    # Honours $env:GITHUB_PROXY_PREFIX and prints an actionable hint when github.com is unreachable.
    Initialize-AssetsHarness

    # Pre-build checks: Dart SDK version / Harness worktree
    Assert-BuildToolchain

    # ===========================================================================
    # Phase 2: build binary services
    # ===========================================================================
    Log-Step "Phase 2/6: Build binary services"

    Invoke-AssetsBuildBinaries

    # ===========================================================================
    # Phase 3: build bundled_apps
    # ===========================================================================
    Log-Step "Phase 3/6: Build bundled_apps"

    Invoke-AssetsBuildApps

    # ===========================================================================
    # Phase 4: build AgentOS Desktop Windows Release
    # ===========================================================================
    Log-Step "Phase 4/6: Build AgentOS Desktop Windows Release"

    if (-not $SkipBuild) {
        Push-Location $ProjectDir
        try {
            # Log-Info "flutter clean..."
            # flutter clean 2>&1 | ForEach-Object { Write-Host "  $_" }
            # if ($LASTEXITCODE -ne 0) { Log-Warn "flutter clean returned non-zero, continuing..." }

            if ($NoPub) {
                Log-Info "Skipping flutter pub get (-NoPub)"
            } else {
                Log-Info "flutter pub get..."
                $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                flutter pub get 2>&1 | ForEach-Object { Write-Host "  $_" }
                $ErrorActionPreference = $prevEAP
                if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
            }

            Repair-FlutterBuildEnvironment -WorkDir $ProjectDir

            $flutterBuildArgs = @("build", "windows", "--release")
            # Only an official release enables the built-in update feed (see Test-OfficialBuild)
            if (Test-OfficialBuild) {
                $flutterBuildArgs += "--dart-define=AGENTOS_OFFICIAL_BUILD=true"
                Log-Info "Official release build (AGENTOS_OFFICIAL_BUILD=true): built-in official update feed enabled"
            } else {
                Log-Warn "Unofficial build: the built App will not check for updates automatically. For official releases set AGENTOS_OFFICIAL_BUILD=true in the environment or scripts\.env"
            }
            if ($NoPub) { $flutterBuildArgs += "--no-pub" }

            $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
            Log-Info "flutter $($flutterBuildArgs -join ' ')..."
            & flutter @flutterBuildArgs 2>&1 | ForEach-Object { Write-Host "  $_" }
            $ErrorActionPreference = $prevEAP
            if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed" }

            $buildOutput = Join-Path $ProjectDir "build\windows\x64\runner\Release"
            if (-not (Test-Path $buildOutput)) {
                $buildOutput = Join-Path $ProjectDir "build\windows\runner\Release"
            }

            if (Test-Path $buildOutput) {
                Log-Success "Windows build succeeded: $buildOutput"

                # Copy native binaries to the build output directory
                Log-Info "Copying native binaries into the build output..."
                $dataBinDir = Join-Path $buildOutput "data\bin"
                if (-not (Test-Path $dataBinDir)) { New-Item -ItemType Directory -Path $dataBinDir -Force | Out-Null }

                $binDirs = @("llama", "whisper", "qwen3-tts", "agent_server", "harness_server", "opentool-daemon", "opentool-cli", "opentool-server", "bundled_apps")
                $copiedCount = 0

                foreach ($binDir in $binDirs) {
                    $src = Join-Path $AssetsBin $binDir
                    $dst = Join-Path $dataBinDir $binDir

                    if (-not (Test-Path $src)) {
                        Log-Warn "Skipping: $binDir (directory does not exist)"
                        continue
                    }

                    $hasFiles = Get-ChildItem -Path $src -File -Recurse -ErrorAction SilentlyContinue |
                                Where-Object { $_.Name -notmatch '^\.' -and $_.Extension -ne '.db' } |
                                Select-Object -First 1
                    if (-not $hasFiles) {
                        Log-Warn "Skipping: $binDir (no file content)"
                        continue
                    }

                    Log-Info "  Copying: $binDir"
                    # Clean the target service directory first to avoid leftover old single-file agent_server from incremental packaging.
                    # The directory left over from the previous build may contain paths longer than 260 characters (node_modules); delete it in a long-path-safe way
                    if (Test-Path $dst) { Remove-PathLongAware -Path $dst }
                    New-Item -ItemType Directory -Path $dst -Force | Out-Null

                    if ($binDir -eq "bundled_apps") {
                        # Clean up old app subdirectories in the target directory that are not in manifest.json
                        $manifestForClean = Join-Path $src "manifest.json"
                        if (Test-Path $manifestForClean) {
                            try {
                                $mData = Get-Content $manifestForClean -Raw -Encoding UTF8 | ConvertFrom-Json
                                $allowedApps = @($mData.apps)
                                if ($mData.PSObject.Properties['systemApps']) { $allowedApps += @($mData.systemApps) }
                                Get-ChildItem -Path $dst -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                                    if ($_.Name -notin $allowedApps) {
                                        Log-Info "    Cleaning up old apps that are not in the manifest: $($_.Name)"
                                        Remove-Item -Path $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                                    }
                                }
                            } catch {
                                Log-Warn "    Failed to read manifest.json, skipping the old app cleanup"
                            }
                        }
                        Copy-BundledAppsForPlatform -SrcDir $src -DstDir $dst -Platform $Platform
                    } else {
                        Copy-ServiceForPlatform -SrcDir $src -DstDir $dst
                    }
                    $copiedCount++
                }

                $agentSourceBundle = Join-Path $AssetsBin "agent_server\$Platform\bundle"
                $agentPackagedBundle = Join-Path $dataBinDir "agent_server\$Platform\bundle"
                if (Test-Path $agentSourceBundle) {
                    Test-AgentServerBundle -BundleDir $agentPackagedBundle -BuildStartedUtc ([datetime]::MinValue) -ReferenceBundleDir $agentSourceBundle
                    $sourceHash = (Get-FileHash (Join-Path $agentSourceBundle "bin\server.exe") -Algorithm SHA256).Hash
                    $packagedHash = (Get-FileHash (Join-Path $agentPackagedBundle "bin\server.exe") -Algorithm SHA256).Hash
                    if ($sourceHash -ne $packagedHash) {
                        throw "The bundled agent_server does not match this build output"
                    }
                    Log-Success "agent_server bundle check passed"
                } elseif (Test-Path (Join-Path $AssetsBin "agent_server\$Platform")) {
                    throw "The agent_server platform directory exists, but bundle\bin and bundle\lib are missing"
                }

                Log-Success "Bundled $copiedCount service dir(s) into the build output"
            } else {
                Log-Error "Build failed: the output directory does not exist"
                exit 1
            }
        } catch {
            Log-Error "Phase 4 failed: $_"
            exit 1
        } finally {
            Pop-Location
        }

        # Generate the machine-readable component snapshot (non-fatal)
        try { & bash (Join-Path $ScriptDir "generate_components_json.sh") 2>$null } catch {}

        Log-Success "Phase 4 completed: AgentOS Desktop Windows build succeeded"
    } else {
        Log-Warn "Skipping flutter build (-SkipBuild)"
    }

    # ===========================================================================
    # Phase 5: generate the Inno Setup installer
    # ===========================================================================
    Log-Step "Phase 5/6: Generate the Inno Setup installer"

    if (-not $SkipInstaller) {
        $issFile = Join-Path $ScriptDir "installer_windows.iss"
        if (-not (Test-Path $issFile)) {
            Log-Error "The Inno Setup script does not exist: $issFile"
            Log-Warn "Skipping installer generation"
        } else {
            # -InnoSetupPath / INNO_SETUP_PATH first (already validated at startup), then default install directories and PATH
            $iscc = Resolve-IsccPath -ExplicitPath $InnoSetupPath

            if (-not $iscc) {
                Log-Error "Inno Setup compiler (ISCC.exe) not found"
                Log-Warn "Install Inno Setup 6: https://jrsoftware.org/isdl.php"
                Log-Warn "or add the directory containing ISCC.exe to the PATH environment variable"
                Log-Warn "or specify its location with -InnoSetupPath <ISCC.exe or Inno Setup install directory> (environment variable INNO_SETUP_PATH)"
            } else {
                if ($InnoSetupPath) {
                    Log-Info "Inno Setup compiler (specified by -InnoSetupPath / INNO_SETUP_PATH): $iscc"
                } else {
                    Log-Info "Inno Setup compiler: $iscc"
                }
                Log-Info "Compiling the installer script: $issFile"

                $installerDir = Join-Path $ProjectDir "build\windows\x64\installer"
                if (-not (Test-Path $installerDir)) {
                    New-Item -ItemType Directory -Path $installerDir -Force | Out-Null
                }

                # Read the version from pubspec.yaml and pass it to Inno Setup to keep the output file name consistent
                $insVersion = ""
                $insPubspec = Join-Path $ProjectDir "pubspec.yaml"
                if (Test-Path $insPubspec) {
                    Get-Content $insPubspec -Encoding UTF8 | ForEach-Object {
                        if ($_ -match '^\s*version:\s*(.+)') {
                            $insVersion = $Matches[1].Trim().Trim("'", '"')
                            $insVersion = ($insVersion -split '\+')[0]
                        }
                    }
                }

                # Clean up old installers in the installer directory that may be locked, to prevent ISCC writes
                # from failing with ERROR_SHARING_VIOLATION (Error 32)
                $oldExes = Get-ChildItem -Path $installerDir -Filter "AgentOSDesktop_*.exe" -File -ErrorAction SilentlyContinue
                foreach ($oldExe in $oldExes) {
                    try {
                        Remove-Item $oldExe.FullName -Force -ErrorAction Stop
                        Log-Info "Cleaned up the old installer: $($oldExe.Name)"
                    } catch {
                        Log-Warn "The old installer is in use: $($oldExe.Name), trying to release the lock..."
                        $lockingProcs = Get-Process | Where-Object {
                            try { $_.Modules | Where-Object { $_.FileName -eq $oldExe.FullName } } catch {}
                        }
                        foreach ($proc in $lockingProcs) {
                            Log-Warn "  Terminating the process holding the file: $($proc.Name) (PID $($proc.Id))"
                            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                        }
                        Start-Sleep -Seconds 2
                        try {
                            Remove-Item $oldExe.FullName -Force -ErrorAction Stop
                            Log-Info "Cleaned up the old installer: $($oldExe.Name)"
                        } catch {
                            Log-Error "Cannot delete the old installer $($oldExe.Name): $_"
                            Log-Warn "Manually close the program holding the file (e.g. antivirus / Explorer), then retry"
                        }
                    }
                }

                # Manually copy the skipped Electron apps to the Release directory
                if ($script:ManualCopyApps.Count -gt 0) {
                    Write-Host ""
                    Write-Host "============================================================" -ForegroundColor Yellow
                    Write-Host "  Copying the Electron app with robocopy (bypassing the path length limit)..." -ForegroundColor Yellow
                    Write-Host "============================================================" -ForegroundColor Yellow
                    foreach ($mca in $script:ManualCopyApps) {
                        Log-Info "  Copying: $($mca.Name)"
                        if (-not (Test-Path $mca.Dst)) { New-Item -ItemType Directory -Path $mca.Dst -Force | Out-Null }
                        $rcArgs = @($mca.Src, $mca.Dst, "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NC", "/NS", "/NP")
                        & robocopy @rcArgs | Out-Null
                        if ($LASTEXITCODE -le 7) {
                            Log-Success "  $($mca.Name) copy completed"
                        } else {
                            Log-Error "  $($mca.Name) copy failed (robocopy exit $LASTEXITCODE)"
                        }
                    }
                }

                # Clean up development/test artifacts in node_modules under Release,
                # these files have very long filenames that ISCC cannot handle (MAX_PATH 260 limit)
                $releaseDir = Join-Path $ProjectDir "build\windows\x64\runner\Release"
                $prunePatterns = @("__image_snapshots__", "__snapshots__", ".turbo")
                $prunedCount = 0
                foreach ($pat in $prunePatterns) {
                    Get-ChildItem -Path $releaseDir -Recurse -Directory -Filter $pat -ErrorAction SilentlyContinue |
                        ForEach-Object {
                            Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                            $prunedCount++
                        }
                }
                $testExts = @("*.test.ts", "*.test.js", "*.spec.ts", "*.spec.js", "*.node.test.ts")
                Get-ChildItem -Path $releaseDir -Recurse -Directory -Filter "node_modules" -ErrorAction SilentlyContinue |
                    ForEach-Object {
                        $nmDir = $_.FullName
                        foreach ($ext in $testExts) {
                            Get-ChildItem -Path $nmDir -Recurse -File -Filter $ext -ErrorAction SilentlyContinue |
                                ForEach-Object {
                                    Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
                                    $prunedCount++
                                }
                        }
                    }
                if ($prunedCount -gt 0) {
                    Log-Info "Cleaned up $prunedCount dev/test file(s) (snapshots and tests in node_modules)"
                }

                # Install path budget (measured locally: Setup.exe of Inno Setup has no long-path support; on systems without LongPathsEnabled,
                #   file destination path > 259 characters -> "Error 3: The system cannot find the path specified"; directory containing the file path > 241 characters -> also Error 3 (Setup writes files via temp files);
                #   any directory destination path > 247 characters -> "Error 206: The filename or extension is too long"; createallsubdirs creates empty directories, so directories must be checked just like files;
                #   the ISCC compiler also cannot read source paths > 260 characters).
                # The default install directory length is parsed from the .iss: ArchitecturesInstallIn64BitMode is currently not declared, so {autopf} is C:\Program Files (x86),
                # i.e. C:\Program Files (x86)\AgentOS Desktop = 38 characters => relative file path <= 220, directory containing the file <= 202, any directory <= 208.
                # Among over-budget files: test fixtures/docs inside node_modules are removed automatically; nested package copies whose per-file SHA256 is identical to the upper-level node_modules are deduplicated automatically;
                # directories that become empty are cleaned up as well. Other files/directories abort the build, to avoid silently losing runtime files.
                $installDirLength = Get-InstallerDefaultDirLength -IssFile $issFile
                $installPathBudget = Get-PositiveIntEnv -Name "AGENTOS_INSTALL_PATH_BUDGET" -Default (259 - ($installDirLength + 1))
                $installDirBudget = $installPathBudget - 12
                $installFileParentBudget = $installPathBudget - 18
                Log-Info "Default install directory is $installDirLength characters, install path budget: relative file path inside Release <= $installPathBudget, file parent directory <= $installFileParentBudget, any directory <= $installDirBudget"
                $budgetResult = Invoke-InstallPathBudget -Root $releaseDir -Budget $installPathBudget -DirBudget $installDirBudget -FileParentBudget $installFileParentBudget
                if ($budgetResult.Pruned -gt 0 -or $budgetResult.PrunedDirs -gt 0 -or $budgetResult.DedupedPackages.Count -gt 0) {
                    Log-Warn "To keep the default install directory installable, removed $($budgetResult.Pruned) optional file(s) with overlong paths (test fixtures/docs, $([Math]::Round($budgetResult.PrunedBytes / 1KB, 1)) KB in total), $($budgetResult.DedupedPackages.Count) duplicated nested package(s), and $($budgetResult.PrunedDirs) overlong/emptied director(ies):"
                    $budgetResult.PrunedPackages.GetEnumerator() | Sort-Object Name | ForEach-Object {
                        Log-Warn "  $($_.Name): $($_.Value) file(s)"
                    }
                    $budgetResult.DedupedPackages | ForEach-Object {
                        Log-Warn "  Deduplicated (the upper node_modules contains a file-by-file identical copy of the same version): $_"
                    }
                }
                if ($budgetResult.Remaining.Count -gt 0) {
                    Log-Error "Still $($budgetResult.Remaining.Count) file(s)/director(ies) exceed the relative path budget (file $installPathBudget / file parent directory $installFileParentBudget / any directory $installDirBudget), installation under the default install directory would fail because of MAX_PATH, first 10:"
                    $budgetResult.Remaining | Select-Object -First 10 | ForEach-Object {
                        Log-Warn "  [$($_.Length)] $_"
                    }
                    if ($env:AGENTOS_ALLOW_OVERLONG_INSTALL_PATHS -ne "1") {
                        Log-Warn "Shorten these paths or add them to the pruning rules (Invoke-InstallPathBudget); set AGENTOS_ALLOW_OVERLONG_INSTALL_PATHS=1 to force-continue (the installer may fail to install)"
                        exit 1
                    }
                    Log-Warn "AGENTOS_ALLOW_OVERLONG_INSTALL_PATHS=1 is set, continuing to generate the installer"
                }

                # Path length diagnostics: enumerate using cmd dir \\?\ (Get-ChildItem -Recurse silently misses entries beyond 260 characters)
                $pathReport = Get-OverlongPaths -Root $releaseDir -Limit 259
                Log-Info "Release directory has $($pathReport.Total) entries, max path length $($pathReport.Max) (longest relative to the Release directory: $([Math]::Max(0, $pathReport.Max - $releaseDir.Length - 1)))"

                # subst creates a short-path virtual drive letter to shorten the paths visible to ISCC further
                $useSubst = $false
                $substDrive = $null
                $origProjectDir = $ProjectDir
                $candidate = [char[]](90..65) | ForEach-Object { [string][char]$_ } |
                    Where-Object { -not (Test-Path "${_}:\") } | Select-Object -First 1
                if ($candidate) {
                    $substDrive = "${candidate}:"
                    & subst $substDrive $ProjectDir 2>$null
                    if ($LASTEXITCODE -eq 0) {
                        $useSubst = $true
                        $ProjectDir = $substDrive
                        Log-Info "Mapped $substDrive -> $origProjectDir"
                    }
                }

                $env:AGENTOS_PROJECT_DIR = $ProjectDir
                $isccArgs = @("`"$issFile`"")
                if ($insVersion) {
                    $isccArgs += "/DMyAppVersion=$insVersion"
                }
                # Map the Release directory itself to a drive letter as well: ISCC sees "Y:\data\..." when reading source files instead of
                # "X:\build\windows\x64\runner\Release\data\..." (the prefix drops from 35 characters to 3), avoiding deep node_modules exceeding 260 characters
                $releaseDrive = New-SubstDrive -Path $releaseDir
                if ($releaseDrive) {
                    $isccArgs += "/DReleaseDir=$releaseDrive"
                    Log-Info "Mapped $releaseDrive -> $releaseDir (for ISCC to read the source files)"
                } else {
                    Log-Warn "Cannot map the Release directory to a virtual drive letter, ISCC will read the source files by their full paths"
                }

                $isccCompressCount = 0
                $isccExit = 1
                # ISCC writes error messages to stderr: under $ErrorActionPreference=Stop this becomes a terminating error, causing the later drive letter release to be skipped
                $isccPrevEap = $ErrorActionPreference
                $ErrorActionPreference = "Continue"
                try {
                    & "$iscc" @isccArgs 2>&1 | ForEach-Object {
                        if ($_ -match '^\s*Compressing:') {
                            $isccCompressCount++
                            if ($isccCompressCount % 100 -eq 0) {
                                Write-Host "  [ISCC] Compressed $isccCompressCount file(s)..." -ForegroundColor DarkGray
                            }
                        } else {
                            Write-Host "  $_"
                        }
                    }
                    $isccExit = $LASTEXITCODE
                } finally {
                    $ErrorActionPreference = $isccPrevEap
                    Remove-SubstDrive -Drive $releaseDrive
                    if ($useSubst) {
                        & subst /d $substDrive 2>$null
                        $ProjectDir = $origProjectDir
                        $env:AGENTOS_PROJECT_DIR = $origProjectDir
                        Log-Info "Released the virtual drive letter $substDrive"
                    }
                }
                if ($isccCompressCount -gt 0) {
                    Log-Info "ISCC compression completed, processed $isccCompressCount file(s)"
                }
                if ($isccExit -ne 0) {
                    Log-Error "Inno Setup compilation failed"
                } else {
                    $installerFile = Join-Path $installerDir "AgentOSDesktop_Windows_x64_v${insVersion}.exe"
                    if (Test-Path $installerFile) {
                        Log-Success "Installer generated successfully: $installerFile"

                        # Copy the installer to dist/{version}/
                        $insDistDir = Join-Path $ProjectDir "dist\$insVersion"
                        if (-not (Test-Path $insDistDir)) { New-Item -ItemType Directory -Path $insDistDir -Force | Out-Null }
                        $insDistFile = Join-Path $insDistDir "AgentOSDesktop_Windows_x64_v${insVersion}.exe"
                        Copy-Item -Path $installerFile -Destination $insDistFile -Force
                        Log-Success "Installer copied to: $insDistFile"
                    } else {
                        Log-Warn "Compilation completed but the expected output was not found: $installerFile"
                    }
                }
            }
        }
    } else {
        Log-Warn "Skipping installer generation (-SkipInstaller)"
    }

    # ===========================================================================
    # Phase 6: Appcast generation (DSA signature + appcast.xml)
    # ===========================================================================
    Log-Step "Phase 6/6: Appcast generation"

    if (-not $SkipAppcast -and -not $SkipInstaller -and -not $SkipBuild) {
        $appcastScript = Join-Path $ScriptDir "generate_appcast_windows.ps1"
        if (Test-Path $appcastScript) {
            $appcastArgs = @()
            if ($AppcastBaseUrl) {
                $appcastArgs += "-BaseUrl"
                $appcastArgs += $AppcastBaseUrl
            }
            if ($AppcastNotes) {
                $appcastArgs += "-Notes"
                $appcastArgs += $AppcastNotes
            }
            if ($AppcastDescription) {
                $appcastArgs += "-Description"
                $appcastArgs += $AppcastDescription
            }

            Log-Info "Running Appcast generation: $appcastScript"
            try {
                & powershell -ExecutionPolicy Bypass -File $appcastScript @appcastArgs
                if ($LASTEXITCODE -ne 0) {
                    Log-Error "Appcast generation failed (exit code: $LASTEXITCODE)"
                } else {
                    Log-Success "Phase 6 completed: Appcast generation done"
                }
            } catch {
                Log-Error "Appcast generation error: $_"
                Log-Warn "An Appcast generation failure does not affect the installer, it can be run manually later"
            }
        } else {
            Log-Error "generate_appcast_windows.ps1 does not exist: $appcastScript"
            Log-Warn "Skip Appcast generation"
        }
    } else {
        if ($SkipAppcast) {
            Log-Warn "Skipping Appcast generation (-SkipAppcast)"
        } elseif ($SkipBuild) {
            Log-Warn "Skipping Appcast generation (no build output with -SkipBuild)"
        } else {
            Log-Warn "Skipping Appcast generation (no installer with -SkipInstaller)"
        }
    }

    # ===========================================================================
    # Done
    # ===========================================================================
    Log-Step "Build completed"
    Write-Host "Repositories pulled: $($script:PulledCount)"
    Write-Host ""

    # Read the version for the dist path
    $finalVersion = ""
    $finalPubspec = Join-Path $ProjectDir "pubspec.yaml"
    if (Test-Path $finalPubspec) {
        Get-Content $finalPubspec -Encoding UTF8 | ForEach-Object {
            if ($_ -match '^\s*version:\s*(.+)') {
                $finalVersion = $Matches[1].Trim().Trim("'", '"')
                $finalVersion = ($finalVersion -split '\+')[0]
            }
        }
    }
    $distOutput = Join-Path $ProjectDir "dist\$finalVersion"
    if (-not $SkipBuild) {
        $outputPath = Join-Path $ProjectDir "build\windows\x64\runner\Release"
        Write-Host "Build output path: $outputPath"
    }
    if (Test-Path $distOutput) {
        Write-Host "Dist output:    $distOutput"
    }

    if (Test-Path $distOutput) {
        Log-Info "Opening the dist directory: $distOutput"
        explorer.exe $distOutput
    }
}

try {
    Main
} finally {
    # Revert files that the build tools rewrote inside the submodule checkouts (also when the build fails)
    Restore-BuildSideEffects
}
