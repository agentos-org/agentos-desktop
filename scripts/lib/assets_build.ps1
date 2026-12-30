# lib/assets_build.ps1
# Shared library that builds the contents of assets\bin (binaries and bundled apps). It is dot-sourced by
#   - scripts\build_assets.ps1  (used by scripts\setup.ps1 and for local debug builds)
#   - scripts\build_windows.ps1 (release build: the same phase functions, followed by flutter build / installer / appcast)
# so that setup never has to run the release script.
#
# The caller must define $ScriptDir and $ProjectDir before dot-sourcing, and the option variables read by the functions:
#   $SkipPull $SkipBinaries $SkipTools $SkipHarness $SkipApps $SkipBuild $NoFailOnPullError $NoPub $FlutterSdk
# (they are parameters of the calling script). This file deliberately has no param() block: dot-sourcing a script with
# one would overwrite the caller's variables with the defaults.

$ParentDir = Split-Path -Parent $ProjectDir

# Source layout helpers: Resolve-SrcDir picks the git submodule (apps\ or packages\) when it is initialised
# and falls back to the sibling directory ..\<name>. Override with $env:AGENTOS_SRC_MODE = auto|submodule|sibling.
. (Join-Path $ScriptDir "lib\src_layout.ps1")
$AssetsBin = Join-Path $ProjectDir "assets\bin"
$Platform = "windows-x64"
# The Harness (engine repository: server/runtime, web UI, Codex / DeepSeek engines) is a submodule under packages\.
$HarnessSubmodulePath = "packages/agentos-harness"
$HarnessRoot = Join-Path $ProjectDir "packages\agentos-harness"

# Common build preflight functions (Dart SDK version / Harness workspace)
. (Join-Path $ScriptDir "build_preflight.ps1")

# Shared functions to work around the Windows 260-character path limit (git core.longpaths / short-path build root directory / long-path-safe deletion and copying)
. (Join-Path $ScriptDir "build_longpath.ps1")

# Root directory of an explicitly specified Flutter SDK (-FlutterSdk takes precedence over the FLUTTER_SDK environment variable)
if (-not $FlutterSdk -and $env:FLUTTER_SDK) { $FlutterSdk = $env:FLUTTER_SDK }

$script:PulledRepos = @{}
$script:PulledCount = 0

# China mirror of Flutter/Dart pub.dev (pub.dev cannot be reached directly from networks in China)
if (-not $env:PUB_HOSTED_URL) {
    $env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"
}
if (-not $env:FLUTTER_STORAGE_BASE_URL) {
    $env:FLUTTER_STORAGE_BASE_URL = "https://storage.flutter-io.cn"
}

# ============================================================================
# Utility functions
# ============================================================================
function Log-Info    { param([string]$Msg) Write-Host "[INFO] $Msg" -ForegroundColor Blue }
function Log-Warn    { param([string]$Msg) Write-Host "[WARN] $Msg" -ForegroundColor Yellow }
function Log-Error   { param([string]$Msg) Write-Host "[ERROR] $Msg" -ForegroundColor Red }
function Log-Success { param([string]$Msg) Write-Host "[OK] $Msg" -ForegroundColor Green }

# Conspicuous hint when git pull fails
function Log-GitPullFailedBanner {
    param(
        [string]$RepoName,
        [string]$Branch,
        [string]$Path
    )
    Write-Host ""
    Write-Host "========================================================================" -ForegroundColor Red
    Write-Host "  GIT PULL FAILED" -ForegroundColor Red
    Write-Host "  Repo: $RepoName  Branch: $Branch" -ForegroundColor Red
    Write-Host "  Path: $Path" -ForegroundColor Red
    Write-Host "========================================================================" -ForegroundColor Red
    Write-Host ""
}

function Log-Step {
    param([string]$Msg)
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "  $Msg" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host ""
}

# ============================================================================
# Repair-FlutterBuildEnvironment: repair the Flutter Windows build environment
#   1. Clean the old VS generator CMake cache
#   2. Patch the record_windows plugin's cmake_minimum_required
#   3. Make sure the native_assets directory exists
# ============================================================================
function Repair-FlutterBuildEnvironment {
    param([string]$WorkDir)

    # Clean the old CMake cache (must be cleaned after switching the VS generator version)
    $cmakeCacheFile = Join-Path $WorkDir "build\windows\x64\CMakeCache.txt"
    if (Test-Path $cmakeCacheFile) {
        $cacheContent = Get-Content $cmakeCacheFile -Raw
        if ($cacheContent -match "Visual Studio 16 2019" -or $cacheContent -match "Visual Studio 15 2017") {
            Log-Info "  Detected a stale VS generator cache, cleaning build\windows..."
            Remove-Item (Join-Path $WorkDir "build\windows") -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # Patch: the CMake 3.20 bundled with VS 2019 does not satisfy cmake_minimum_required(VERSION 3.23) of some plugins
    $pubCacheHost = Join-Path $env:LOCALAPPDATA "Pub\Cache\hosted\pub.flutter-io.cn"
    if (-not (Test-Path $pubCacheHost)) {
        $pubCacheHost = Join-Path $env:LOCALAPPDATA "Pub\Cache\hosted\pub.dev"
    }
    if (Test-Path $pubCacheHost) {
        Get-ChildItem $pubCacheHost -Directory -Filter "record_windows*" | ForEach-Object {
            $cmakeFile = Join-Path $_.FullName "windows\CMakeLists.txt"
            if (Test-Path $cmakeFile) {
                $content = Get-Content $cmakeFile -Raw
                if ($content -match "cmake_minimum_required\(VERSION 3\.(2[3-9]|[3-9]\d)") {
                    $content = $content -replace "cmake_minimum_required\(VERSION 3\.\d+\)", "cmake_minimum_required(VERSION 3.14)"
                    Set-Content $cmakeFile $content -NoNewline
                    Log-Info "  Patched $($_.Name) CMakeLists.txt: cmake_minimum_required -> 3.14"
                }
            }
        }
    }

    # The Flutter native_assets directory must exist beforehand, otherwise the cmake install step reports an error
    $nativeAssetsDir = Join-Path $WorkDir "build\native_assets\windows"
    if (-not (Test-Path $nativeAssetsDir)) {
        New-Item -ItemType Directory -Path $nativeAssetsDir -Force | Out-Null
    }
}

# ============================================================================
# Git-PullRepo: run pull on a single git repository
#   Get-PositiveIntEnv / Test-GitNetworkError are defined in build_longpath.ps1 (shared with build_harness_windows.ps1)
# ============================================================================
function Git-PullRepo {
    param([string]$RepoPath)

    $resolved = (Resolve-Path $RepoPath -ErrorAction SilentlyContinue).Path
    if (-not $resolved) { return }

    if ($script:PulledRepos.ContainsKey($resolved)) { return }

    # A submodule is pinned to the commit recorded in this repository: pulling would move it and dirty the superproject.
    # Use scripts/bump_submodule.sh to update the pin deliberately.
    if (Test-IsSubmoduleCheckout -Dir $resolved) {
        $script:PulledRepos[$resolved] = $true
        Log-Info "Submodule is pinned, skipping git pull: $(Split-Path -Leaf $resolved)"
        return
    }

    if (-not (Test-Path (Join-Path $resolved ".git"))) {
        Log-Warn "Not a git repository, skipping: $resolved"
        return
    }

    $script:PulledRepos[$resolved] = $true
    $script:PulledCount++

    $repoName = Split-Path -Leaf $resolved
    Log-Info "Pulling latest code: $repoName ($resolved)"

    Push-Location $resolved
    try {
        $branch = git branch --show-current 2>$null
        if ($branch) {
            # Reset pubspec.lock to the git version to avoid pull conflicts caused by local modifications
            $pubspecLock = Join-Path $resolved "pubspec.lock"
            if (Test-Path $pubspecLock) {
                Log-Info "  Resetting pubspec.lock to the git version: $repoName"
                $oldEAP = $ErrorActionPreference
                $ErrorActionPreference = "Continue"
                git checkout -- pubspec.lock 2>$null
                $ErrorActionPreference = $oldEAP
            }

            # The LAN git server / github.com is intermittently unreachable (connect timeout 21s, early EOF, etc.): retry only on network-type errors,
            # fail immediately on non-network errors such as conflicts or local modifications being overwritten, to avoid pointless waiting.
            $pullMaxAttempts = Get-PositiveIntEnv -Name "AGENTOS_GIT_PULL_MAX_ATTEMPTS" -Default 6
            $pullRetryDelay = Get-PositiveIntEnv -Name "AGENTOS_GIT_PULL_RETRY_DELAY" -Default 5
            $oldEAP = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            for ($pullAttempt = 1; $pullAttempt -le $pullMaxAttempts; $pullAttempt++) {
                $pullOutput = & git pull origin $branch 2>&1
                $pullExit = $LASTEXITCODE
                $pullOutput | ForEach-Object { Write-Host "  $_" }
                if ($pullExit -eq 0) { break }
                if ($pullAttempt -ge $pullMaxAttempts -or -not (Test-GitNetworkError -Text ($pullOutput | Out-String))) { break }
                Log-Warn "  git pull hit a network error ($pullAttempt/$pullMaxAttempts): $repoName, retrying in ${pullRetryDelay}s..."
                Start-Sleep -Seconds $pullRetryDelay
            }
            $ErrorActionPreference = $oldEAP
            if ($pullExit -ne 0) {
                Log-GitPullFailedBanner -RepoName $repoName -Branch $branch -Path $resolved
                if (-not $NoFailOnPullError) {
                    Log-Error "git pull failed and -NoFailOnPullError is not set, aborting the build"
                    exit 1
                }
            }
        } else {
            Log-Warn "Cannot determine the current branch: $repoName"
        }
    } catch {
        Log-GitPullFailedBanner -RepoName $repoName -Branch "(unknown)" -Path $resolved
        if (-not $NoFailOnPullError) {
            Log-Error "git pull raised an exception and -NoFailOnPullError is not set, aborting the build"
            exit 1
        }
        Log-Warn "git pull exception: $repoName, continuing..."
    } finally {
        Pop-Location
    }
}

# ============================================================================
# Pull-LocalDeps: recursively resolve path dependencies in pubspec.yaml and pull them
# ============================================================================
function Pull-LocalDeps {
    param([string]$ProjectPath)

    $resolved = (Resolve-Path $ProjectPath -ErrorAction SilentlyContinue).Path
    if (-not $resolved) { return }

    $pubspec = Join-Path $resolved "pubspec.yaml"
    if (-not (Test-Path $pubspec)) { return }

    $lines = Get-Content $pubspec -Encoding UTF8
    $depPaths = @()

    foreach ($line in $lines) {
        if ($line -match 'path:\s*(.+)') {
            $relPath = $Matches[1].Trim().Trim("'", '"')
            if ($relPath) {
                $absPath = Join-Path $resolved $relPath
                if (Test-Path $absPath) {
                    $depPaths += (Resolve-Path $absPath).Path
                }
            }
        }
    }

    foreach ($depPath in $depPaths) {
        Git-PullRepo -RepoPath $depPath
        Pull-LocalDeps -ProjectPath $depPath
    }
}

# ============================================================================
# Submodule bump + sync (release scripts only)
#   Git-PullRepo never moves a submodule, and the `git pull` of this repository does not update submodules either (unless
#   submodule.recurse is configured). The release scripts run, in this order:
#     1. only with -Pull: git pull of this repository and of the local path dependencies (Git-PullRepo / Pull-LocalDeps);
#     2. only with -Bump: Bump-AssetsSubmodules moves the pin of every submodule to the tip of the branch it tracks
#        (bump_submodule.ps1 -All), except the ones a release build never uses ($script:AssetsBumpExcludes): the new pins are
#        checked out and staged in this repository (never committed). A release is built from the pins that are committed, so
#        this is a deliberate maintainer action and never the default;
#     3. always: Sync-AssetsSubmodules checks out the commits this repository pins now for every submodule the run builds from,
#        and initialises the ones that are not checked out yet (a no-op for what the bump has just moved).
#   scripts\setup.ps1 has its own submodule stage and scripts\build_assets.ps1 never pulls, so neither calls these.
#   The Harness (and its nested engines) is handled by Initialize-AssetsHarness, the OpenTool server sources are not needed by a
#   release build (the .ots files are built by scripts\build_opentool_servers.ps1).
# ============================================================================

# Submodules that a release build never uses: they are neither fetched, initialised nor bumped (bump_submodule.ps1 -Exclude wildcards).
# The OpenTool server sources only matter for the .ots files, which scripts\build_opentool_servers.ps1 builds.
# SearXNG is no longer a submodule: it is cloned on demand by the websearch server build (Ensure-WebsearchSearxngSources).
$script:AssetsBumpExcludes = @("packages/opentool-server-*")

# ============================================================================
# Bump-AssetsSubmodules: run `scripts\bump_submodule.ps1 -All -Exclude ...` (the release scripts call it only with -Bump,
#   after the optional git pull of the project and before Sync-AssetsSubmodules)
#   - skipped for a detached HEAD: like Git-PullRepo, a fixed-version checkout (a CI / Jenkins tag build) keeps the pins it was made with
#   - the submodules in $script:AssetsBumpExcludes are left alone
#   - bump_submodule.ps1 honours $env:GITHUB_PROXY_PREFIX and carries on after a submodule that cannot be updated, then exits with 1
#   A failure aborts the build unless -NoFailOnPullError is given.
# ============================================================================
function Bump-AssetsSubmodules {
    if (-not (Test-Path (Join-Path $ProjectDir ".gitmodules"))) { return }

    if (-not (Test-Path (Join-Path $ProjectDir ".git"))) {
        Log-Warn "Not a git repository, skipping submodule upgrade: $ProjectDir"
        return
    }
    $currentBranch = & git -C $ProjectDir branch --show-current 2>$null
    if (-not $currentBranch) {
        Log-Warn "detached HEAD (pinned checkout), skipping submodule upgrade (keeping the currently pinned commit)"
        return
    }

    $bumpScript = Join-Path $ScriptDir "bump_submodule.ps1"
    # the same command line as text (quoted wildcards), for the log and the retry hint
    $excludeHint = (@($script:AssetsBumpExcludes) | ForEach-Object { '"' + $_ + '"' }) -join ","
    $bumpHint = "-All -Exclude $excludeHint"
    Log-Info "Upgrading submodules to the latest commit of their tracked branches (scripts\bump_submodule.ps1 $bumpHint; submodules not needed by the release build are not upgraded, new pins are only staged, not committed)..."
    $bumpOk = $false
    if (-not (Test-Path $bumpScript)) {
        Log-Error "Cannot find $bumpScript"
    } else {
        # bump_submodule.ps1 ends with an explicit exit code; reset the stale one of an earlier native command first
        $global:LASTEXITCODE = 0
        try {
            & $bumpScript -All -Exclude @($script:AssetsBumpExcludes) | Out-Host
            $bumpOk = ($LASTEXITCODE -eq 0)
        } catch {
            Log-Error "bump_submodule.ps1 exception: $($_.Exception.Message)"
        }
        if (-not $bumpOk) {
            Log-Error "submodule upgrade failed (see the output above); retry manually: scripts\bump_submodule.ps1 $bumpHint"
        }
    }

    if ($bumpOk) {
        Log-Success "submodule upgrade completed"
        return
    }
    if (-not $NoFailOnPullError) {
        Log-Error "submodule upgrade failed and -NoFailOnPullError is not set, aborting the build"
        exit 1
    }
    Log-Warn "Ignored submodule upgrade failure (-NoFailOnPullError): failed submodules stay on the currently pinned commit"
}

# Submodule paths queued by the Add-AssetsSync* helpers
$script:AssetsSyncPaths = @()

# Add-AssetsSyncPath: queue a submodule path (once)
function Add-AssetsSyncPath {
    param([string]$RelPath)

    if ($RelPath -and ($script:AssetsSyncPaths -notcontains $RelPath)) {
        $script:AssetsSyncPaths += $RelPath
    }
}

# Add-AssetsSyncName: queue the submodule whose last path component is $Name (nothing when it is no submodule)
function Add-AssetsSyncName {
    param([string]$Name)

    Add-AssetsSyncPath -RelPath (Get-SubmoduleRelPath -Name $Name)
}

# Add-AssetsSyncPubspecDeps: queue the path dependencies of the Desktop pubspec.yaml that are submodules
#   (packages/agentos_runtime, packages/agentos-api): they are resolved from packages\ whatever AGENTOS_SRC_MODE says.
function Add-AssetsSyncPubspecDeps {
    $pubspec = Join-Path $ProjectDir "pubspec.yaml"
    $gitmodules = Join-Path $ProjectDir ".gitmodules"
    if (-not (Test-Path $pubspec)) { return }

    $smPaths = @()
    foreach ($entry in @(& git config -f $gitmodules --get-regexp '^submodule\..*\.path$' 2>$null)) {
        $smPath = ($entry -split ' ', 2)[1]
        if ($smPath) { $smPaths += $smPath }
    }

    foreach ($line in (Get-Content $pubspec -Encoding UTF8)) {
        if ($line -match 'path:\s*(.+)') {
            $relPath = $Matches[1].Trim().Trim("'", '"')
            $relPath = ($relPath -replace '^\./', '').TrimEnd('/')
            if ($relPath -and ($smPaths -contains $relPath)) {
                Add-AssetsSyncPath -RelPath $relPath
            }
        }
    }
}

# ============================================================================
# Sync-AssetsSubmodule: check out the commit this repository pins for one submodule, initialising it when it is not checked out yet
#   Argument: -RelPath = submodule path relative to the repository root (forward slashes, as in .gitmodules)
#   Returns $true on success and $false when git fails (git prints its own message).
#   The update is shallow (--depth 1, like scripts\setup.ps1); $env:GITHUB_PROXY_PREFIX is honoured for github.com remotes.
#   git writes to the console only (Out-Host): nothing may leak into the success stream, which is the return value.
# ============================================================================
function Sync-AssetsSubmodule {
    param([string]$RelPath)

    $dir = Join-Path $ProjectDir ($RelPath -replace '/', '\')
    $before = "-"
    $after = "-"

    if (Test-IsSubmoduleCheckout -Dir $dir) {
        $h = & git -C $dir rev-parse --short HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $h) { $before = [string]$h }
    }

    $gitArgs = @()
    if ($env:GITHUB_PROXY_PREFIX) {
        $gitArgs += @("-c", "url.$($env:GITHUB_PROXY_PREFIX)https://github.com/.insteadOf=https://github.com/")
    }

    Log-Info "Syncing submodule: $RelPath"
    & git -C $ProjectDir @gitArgs submodule update --init --depth 1 -- $RelPath | Out-Host
    if ($LASTEXITCODE -ne 0) {
        Log-Error "  submodule sync failed: $RelPath (network issue, or the submodule has local changes that would be overwritten, see the git output above)"
        return $false
    }

    if (Test-IsSubmoduleCheckout -Dir $dir) {
        $h = & git -C $dir rev-parse --short HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $h) { $after = [string]$h }
    }
    if ($before -eq "-") {
        Log-Success "  Initialized: $RelPath @ $after"
    } elseif ($before -ne $after) {
        Log-Success "  Moved to the new pin: $RelPath $before -> $after"
    } else {
        Log-Info "  Already on the pinned commit: $RelPath @ $after"
    }
    return $true
}

# ============================================================================
# Sync-AssetsSubmodules: sync every submodule this run builds from (call it after the optional pull / bump of the project)
#   - the path dependencies of the Desktop pubspec.yaml that are submodules (always)
#   - agent_server / opentool CLI / daemon sources (unless -SkipBinaries)
#   - the sources of the bundled apps that are built (unless -SkipApps), plus agentos-sdk-ts for bret-browser
#   With $env:AGENTOS_SRC_MODE=sibling only the first group is synced: the others are taken from the sibling directories then.
#   A failure aborts the build unless -NoFailOnPullError is given.
# ============================================================================
function Sync-AssetsSubmodules {
    if (-not (Test-Path (Join-Path $ProjectDir ".gitmodules"))) { return }

    $script:AssetsSyncPaths = @()
    Add-AssetsSyncPubspecDeps

    if ($script:AgentosSrcMode -ne "sibling") {
        if (-not $SkipBinaries) {
            Add-AssetsSyncName "liteagent_server_dart"
            Add-AssetsSyncName "opentool-util-cli"
            Add-AssetsSyncName "opentool-util-daemon"
        }
        if (-not $SkipApps) {
            foreach ($appId in @(Get-AssetsAppList)) {
                # the harness app lives in this repository (apps\harness-desktop); its Web UI comes from the Harness submodule
                if ($appId -eq "harness") { continue }
                $mapping = Get-AppMapping -AppId $appId
                if (-not $mapping) { continue }
                Add-AssetsSyncName $mapping.SrcDirName
                if ($appId -eq "bret-browser") { Add-AssetsSyncName "agentos-sdk-ts" }
            }
        }
    }

    if ($script:AssetsSyncPaths.Count -eq 0) {
        Log-Info "No submodules need syncing"
        return
    }

    Log-Info "Syncing submodules to the commits currently pinned by this repository (uninitialized ones are initialized first)..."
    $failed = @()
    $count = 0
    foreach ($rel in @($script:AssetsSyncPaths)) {
        # [-1]: the last element is the status, whatever else a native command may have leaked into the output
        $ok = (@(Sync-AssetsSubmodule -RelPath $rel))[-1]
        if ($ok -eq $true) { $count++ } else { $failed += $rel }
    }

    if ($failed.Count -gt 0) {
        Log-Error "The following submodules failed to sync: $($failed -join ' ')"
        Log-Error "  Retry manually: git submodule update --init --depth 1 -- <path>"
        if (-not $NoFailOnPullError) {
            Log-Error "submodule sync failed and -NoFailOnPullError is not set, aborting the build"
            exit 1
        }
        Log-Warn "Ignored submodule sync failure (-NoFailOnPullError): they stay on the currently checked-out commit ($count succeeded)"
    } else {
        Log-Success "submodule sync completed: $count already on the pinned commit"
    }
}

# ============================================================================
# Test-OfficialBuild: $true when this run builds an OFFICIAL release
#   Official builds get the built-in update feed (lib/services/update/update_config.dart): the release scripts then pass
#   --dart-define=AGENTOS_OFFICIAL_BUILD=true to `flutter build`. Anybody else (a fork, a contributor packaging the app for
#   themselves) must not, or their build would offer to replace itself with the official one.
#   The flag is AGENTOS_OFFICIAL_BUILD=true|1|yes in the environment or in scripts\.env (only the maintainers have one).
# ============================================================================
function Test-OfficialBuild {
    $value = $env:AGENTOS_OFFICIAL_BUILD
    $envFile = Join-Path $ScriptDir ".env"
    if ([string]::IsNullOrWhiteSpace($value) -and (Test-Path -LiteralPath $envFile)) {
        $line = Get-Content -LiteralPath $envFile -Encoding UTF8 |
            Where-Object { $_ -match '^\s*(export\s+)?AGENTOS_OFFICIAL_BUILD\s*=' } |
            Select-Object -Last 1
        if ($line) {
            $value = ($line -replace '^\s*(export\s+)?AGENTOS_OFFICIAL_BUILD\s*=', '').Trim().Trim('"', "'").Trim()
        }
    }
    if ([string]::IsNullOrWhiteSpace($value)) { return $false }
    return @("1", "true", "yes") -contains $value.Trim().ToLowerInvariant()
}

# ============================================================================
# Invoke-DartPubGet: `dart pub get` that rewrites git SSH URLs to HTTPS
#   Some pubspecs reference their git dependencies through ssh (git@<host>:...).
#   Rewrite that to HTTPS so a machine without an ssh key can resolve them too.
#   Override with AGENTOS_GIT_SSH_HOST / AGENTOS_GIT_HTTPS_BASE (see .env.example).
# ============================================================================
function Invoke-DartPubGet {
    $savedCount = $env:GIT_CONFIG_COUNT
    $savedKey = $env:GIT_CONFIG_KEY_0
    $savedValue = $env:GIT_CONFIG_VALUE_0
    $sshHost = if ($env:AGENTOS_GIT_SSH_HOST) { $env:AGENTOS_GIT_SSH_HOST.Trim() } else { "github.com" }
    $httpsBase = if ($env:AGENTOS_GIT_HTTPS_BASE) { $env:AGENTOS_GIT_HTTPS_BASE.Trim() } else { "https://github.com/" }
    if (-not $httpsBase.EndsWith("/")) { $httpsBase += "/" }
    $env:GIT_CONFIG_COUNT = "1"
    $env:GIT_CONFIG_KEY_0 = "url.${httpsBase}.insteadOf"
    $env:GIT_CONFIG_VALUE_0 = "git@${sshHost}:"
    try {
        dart pub get
    } finally {
        $env:GIT_CONFIG_COUNT = $savedCount
        $env:GIT_CONFIG_KEY_0 = $savedKey
        $env:GIT_CONFIG_VALUE_0 = $savedValue
    }
}

# ============================================================================
# Build-DartBinary: build the Dart binary and copy it to assets/bin
# ============================================================================
function Build-DartBinary {
    param(
        [string]$SrcDir,
        [string]$EntryFile,
        [string]$OutputName,
        [string]$TargetDirName,
        [string]$TargetFileName
    )

    $targetPath = Join-Path $AssetsBin "$TargetDirName\$Platform\$TargetFileName"

    if (-not (Test-Path $SrcDir)) {
        throw "Source directory does not exist: $SrcDir (initialize the submodule: git submodule update --init --depth 1 packages/$(Split-Path -Leaf $SrcDir), or clone it to a sibling directory)"
    }

    $name = Split-Path -Leaf $SrcDir
    Log-Info "Building Dart binary: $name"

    # pub get may rewrite tracked files (pubspec.lock): revert them afterwards when this is a submodule checkout
    Add-BuildSideEffectTracking $SrcDir

    if (-not $SkipPull) {
        Git-PullRepo -RepoPath $SrcDir
        Pull-LocalDeps -ProjectPath $SrcDir
    }

    Push-Location $SrcDir
    try {
        if ($NoPub) {
            Log-Info "  Skipping dart pub get (-NoPub)"
        } else {
            Log-Info "  dart pub get..."
            Invoke-DartPubGet 2>&1 | ForEach-Object { Write-Host "    $_" }
            if ($LASTEXITCODE -ne 0) { throw "dart pub get failed" }
        }

        Log-Info "  dart build cli -t $EntryFile -> $OutputName..."
        dart build cli -t $EntryFile -o build 2>&1 | ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) { throw "dart build cli failed" }

        $entryBaseName = [System.IO.Path]::GetFileNameWithoutExtension((Split-Path -Leaf $EntryFile))
        $builtExe = Join-Path "build" "bundle\bin\$entryBaseName.exe"
        if (-not (Test-Path $builtExe)) { throw "Build output does not exist: $builtExe" }

        $targetDir = Split-Path -Parent $targetPath
        if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }

        Copy-Item -Path $builtExe -Destination $targetPath -Force
        Log-Success "  Copied to: $targetPath"

        $bundleLibDir = Join-Path "build" "bundle\lib"
        if (Test-Path $bundleLibDir) {
            $targetLibDir = Join-Path $targetDir "lib"
            if (Test-Path $targetLibDir) { Remove-Item -Path $targetLibDir -Recurse -Force }
            Copy-Item -Path $bundleLibDir -Destination $targetLibDir -Recurse -Force
            Log-Success "  Copied native libraries to: $targetLibDir"
        }
    } catch {
        Log-Error "  Build failed: $_"
        throw
    } finally {
        Pop-Location
    }
    return $true
}

# ============================================================================
# Test-AgentServerBundle: validate the complete bundle generated/copied by dart build cli
# ============================================================================
function Test-AgentServerBundle {
    param(
        [string]$BundleDir,
        [datetime]$BuildStartedUtc,
        [string]$ProjectDir = "",
        [string]$ReferenceBundleDir = ""
    )

    # A native library is required only when needed (after upstream removed llamadart, liteagent_server depends only on sqlite3 2.x,
    # so an empty bundle\lib is normal):
    #   - ReferenceBundleDir passed (packaging phase): the build artifact is authoritative; the number of native libraries after packaging must not be less than it
    #   - ProjectDir passed (build phase): at least one is required only if a dependency has a build hook (native assets)
    #   - Neither passed or cannot be determined: handled by strict rules
    $nativeExpected = $true
    $minNativeCount = 1
    if ($ReferenceBundleDir) {
        $referenceLibDir = Join-Path $ReferenceBundleDir "lib"
        $referenceCount = 0
        if (Test-Path -Path $referenceLibDir -PathType Container) {
            $referenceCount = @(Get-ChildItem -Path $referenceLibDir -File -Recurse | Where-Object {
                $_.Extension -in @('.dll', '.so', '.dylib')
            }).Count
        }
        $minNativeCount = $referenceCount
        $nativeExpected = ($referenceCount -gt 0)
    } elseif ($ProjectDir -and -not (Test-DartProjectHasBuildHooks -ProjectDir $ProjectDir)) {
        $nativeExpected = $false
    }

    $serverPath = Join-Path $BundleDir "bin\server.exe"
    $libDir = Join-Path $BundleDir "lib"
    if (-not (Test-Path -Path $serverPath -PathType Leaf)) {
        throw "agent_server executable does not exist: $serverPath"
    }
    $server = Get-Item $serverPath
    if ($server.LastWriteTimeUtc -lt $BuildStartedUtc) {
        throw "agent_server artifact was not produced by this build: $serverPath"
    }
    if ($nativeExpected -and -not (Test-Path -Path $libDir -PathType Container)) {
        throw "agent_server native library directory does not exist: $libDir"
    }

    $nativeLibraries = @()
    if (Test-Path -Path $libDir -PathType Container) {
        $nativeLibraries = @(Get-ChildItem -Path $libDir -File -Recurse | Where-Object {
            $_.Extension -in @('.dll', '.so', '.dylib')
        })
    }
    if ($nativeExpected -and $nativeLibraries.Count -lt $minNativeCount) {
        throw "agent_server bundle does not contain enough native libraries ($($nativeLibraries.Count) < $minNativeCount): $libDir"
    }

    if ($nativeExpected) {
        Log-Success "  agent_server bundle verified: executable + $($nativeLibraries.Count) native library(s)"
    } else {
        Log-Success "  agent_server bundle verified: executable (dependencies have no build hook, no native library needed; currently $($nativeLibraries.Count))"
    }
}

# ============================================================================
# Build-AgentServerBundle: build a service with native assets using dart build cli
#   Keep bundle\bin + bundle\lib, and replace the platform directory after all checks pass.
# ============================================================================
function Build-AgentServerBundle {
    param([string]$SrcDir)

    if (-not (Test-Path $SrcDir)) {
        throw "Source directory does not exist: $SrcDir (initialize the submodule: git submodule update --init --depth 1 packages/$(Split-Path -Leaf $SrcDir), or clone it to a sibling directory)"
    }
    Add-BuildSideEffectTracking $SrcDir

    $buildStartedUtc = [datetime]::UtcNow
    $targetPlatformDir = Join-Path $AssetsBin "agent_server\$Platform"
    $stageDir = Join-Path $AssetsBin "agent_server\.$Platform.staging.$PID"
    Log-Info "Building Dart CLI bundle: $(Split-Path -Leaf $SrcDir)"

    if (-not $SkipPull) {
        Git-PullRepo -RepoPath $SrcDir
        Pull-LocalDeps -ProjectPath $SrcDir
    }

    Push-Location $SrcDir
    try {
        if ($NoPub) {
            Log-Info "  Skipping dart pub get (-NoPub)"
        } else {
            Log-Info "  dart pub get..."
            dart pub get 2>&1 | ForEach-Object { Write-Host "    $_" }
            if ($LASTEXITCODE -ne 0) { throw "dart pub get failed" }
        }

        $cliOutput = Join-Path $SrcDir "build\cli"
        if (Test-Path $cliOutput) { Remove-Item -Path $cliOutput -Recurse -Force }
        Log-Info "  dart build cli --target bin/server.dart --output build/cli..."
        dart build cli --target "bin\server.dart" --output "build\cli" 2>&1 | ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) { throw "dart build cli failed" }

        $sourceBundle = Join-Path $cliOutput "bundle"
        Copy-Item -Path (Join-Path $SrcDir "bin\config.json") -Destination (Join-Path $sourceBundle "bin\config.json") -Force
        Copy-Item -Path (Join-Path $SrcDir "bin\model_mapping.json") -Destination (Join-Path $sourceBundle "bin\model_mapping.json") -Force

        Test-AgentServerBundle -BundleDir $sourceBundle -BuildStartedUtc $buildStartedUtc -ProjectDir $SrcDir

        if (Test-Path $stageDir) { Remove-Item -Path $stageDir -Recurse -Force }
        New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
        Copy-Item -Path $sourceBundle -Destination (Join-Path $stageDir "bundle") -Recurse -Force
        Test-AgentServerBundle -BundleDir (Join-Path $stageDir "bundle") -BuildStartedUtc $buildStartedUtc -ProjectDir $SrcDir

        if (Test-Path $targetPlatformDir) { Remove-Item -Path $targetPlatformDir -Recurse -Force }
        Move-Item -Path $stageDir -Destination $targetPlatformDir
        Test-AgentServerBundle -BundleDir (Join-Path $targetPlatformDir "bundle") -BuildStartedUtc $buildStartedUtc -ProjectDir $SrcDir
        Log-Success "  Copied the full CLI bundle to: $targetPlatformDir\bundle"
    } catch {
        Log-Error "  agent_server build failed: $_"
        throw
    } finally {
        Pop-Location
    }
}

# ============================================================================
# Ensure-AgentServerConfig: make sure the lite_oneapi config file needed by agent_server at runtime exists
#   liteagent_server depends on lite_oneapi, which reads model_mapping.json from the executable directory at runtime;
#   if it is missing, lite_oneapi requests throw PathNotFoundException. This guarantees it exists in the same
#   directory as config.json (agent_server\bin\); an empty mapping is enough, since base_url/adapter are carried explicitly by requests.
# ============================================================================
function Ensure-AgentServerConfig {
    $binDir = Join-Path $AssetsBin "agent_server\bin"
    if (-not (Test-Path $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }

    $mappingFile = Join-Path $binDir "model_mapping.json"
    if (-not (Test-Path $mappingFile)) {
        Log-Info "Generating lite_oneapi model mapping file: $mappingFile"
        $content = "{`r`n  `"models`": []`r`n}`r`n"
        # Write without a BOM to avoid Dart jsonDecode parse failures
        [System.IO.File]::WriteAllText($mappingFile, $content, (New-Object System.Text.UTF8Encoding($false)))
        Log-Success "Generated model_mapping.json"
    } else {
        Log-Info "model_mapping.json already exists, skipping generation: $mappingFile"
    }
}

# ============================================================================
# Build-BundledApp: build the Flutter Windows app and copy it to assets/bin
# ============================================================================
function Build-BundledApp {
    param(
        [string]$AppId,
        [string]$SrcDir,
        [string]$AppName
    )

    $bundledDir = Join-Path $AssetsBin "bundled_apps\$AppId"
    $targetDir = Join-Path $bundledDir $Platform

    if (-not (Test-Path $SrcDir)) {
        Log-Error "bundled_app source directory does not exist: $SrcDir ($AppId)"
        return $false
    }

    Log-Info "Building bundled_app: $AppId"

    if (-not $SkipPull) {
        Git-PullRepo -RepoPath $SrcDir
        Pull-LocalDeps -ProjectPath $SrcDir
    }

    Push-Location $SrcDir
    try {
        # Log-Info "  flutter clean..."
        # flutter clean 2>&1 | ForEach-Object { Write-Host "    $_" }
        # if ($LASTEXITCODE -ne 0) { Log-Warn "flutter clean returned non-zero, continuing..." }

        $noPubFlag = if ($NoPub) { "--no-pub" } else { "" }

        if ($NoPub) {
            Log-Info "  Skipping flutter pub get (-NoPub)"
        } else {
            Log-Info "  flutter pub get..."
            $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
            flutter pub get 2>&1 | ForEach-Object { Write-Host "    $_" }
            $ErrorActionPreference = $prevEAP
            if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
        }

        Repair-FlutterBuildEnvironment -WorkDir $SrcDir

        Log-Info "  flutter build windows --release $noPubFlag..."
        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        if ($NoPub) {
            flutter build windows --release --no-pub 2>&1 | ForEach-Object { Write-Host "    $_" }
        } else {
            flutter build windows --release 2>&1 | ForEach-Object { Write-Host "    $_" }
        }
        $ErrorActionPreference = $prevEAP
        if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed" }

        $buildOutput = Join-Path $SrcDir "build\windows\x64\runner\Release"
        if (-not (Test-Path $buildOutput)) {
            $buildOutput = Join-Path $SrcDir "build\windows\runner\Release"
        }
        if (-not (Test-Path $buildOutput)) {
            throw "Build output does not exist: $buildOutput"
        }

        if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }

        $appTargetDir = Join-Path $targetDir $AppName
        if (Test-Path $appTargetDir) { Remove-Item -Path $appTargetDir -Recurse -Force }

        Copy-Item -Path $buildOutput -Destination $appTargetDir -Recurse -Force
        Log-Success "  Copied to: $appTargetDir"

        # Read the version and package name from pubspec.yaml
        $version = ""
        $pkgName = ""
        $pubspecPath = Join-Path $SrcDir "pubspec.yaml"
        if (Test-Path $pubspecPath) {
            $pubLines = Get-Content $pubspecPath -Encoding UTF8
            foreach ($l in $pubLines) {
                if ($l -match '^\s*version:\s*(.+)') {
                    $version = $Matches[1].Trim().Trim("'", '"')
                    $version = ($version -split '\+')[0]
                }
                if ($l -match '^\s*name:\s*(.+)') {
                    $pkgName = $Matches[1].Trim().Trim("'", '"')
                }
            }
        }

        # platforms points to the concrete exe path - find the actual .exe file in the packaged output
        $appTargetExes = Get-ChildItem -Path $appTargetDir -Filter "*.exe" -File -ErrorAction SilentlyContinue
        if ($appTargetExes -and $appTargetExes.Count -gt 0) {
            $actualExe = ($appTargetExes | Select-Object -First 1).Name
            $platformBinaryPath = "$Platform/$AppName/$actualExe"
            Log-Info "  Detected the actual exe in the package output: $actualExe"
        } else {
            if ($pkgName) { $exeName = "$pkgName.exe" } else { $exeName = "$AppName.exe" }
            $platformBinaryPath = "$Platform/$AppName/$exeName"
            Log-Warn "  No .exe file found in the package output, falling back to the guessed name: $exeName"
        }

        $appJsonPath = Join-Path $bundledDir "app.json"
        if ($version -and (Test-Path $appJsonPath)) {
            Log-Info "  Updating app.json version -> $version, platform -> $platformBinaryPath"
            try {
                $jsonContent = Get-Content $appJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $jsonContent.version = $version

                if (-not $jsonContent.platforms) {
                    $jsonContent | Add-Member -NotePropertyName "platforms" -NotePropertyValue @{} -Force
                }
                $jsonContent.platforms | Add-Member -NotePropertyName "$Platform" -NotePropertyValue $platformBinaryPath -Force

                $jsonContent | ConvertTo-Json -Depth 10 | Set-Content $appJsonPath -Encoding UTF8
                Log-Success "  app.json updated version=$version platform=$platformBinaryPath"
            } catch {
                Log-Warn "  app.json update failed: $_"
            }
        }
        # Restore files auto-generated by Flutter to avoid git diffs after the build
        $gitDir = Join-Path $SrcDir ".git"
        if (Test-Path $gitDir) {
            $oldEAP = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            $filesToRestore = @("windows/flutter/generated_plugins.cmake", "linux/flutter/generated_plugins.cmake", "macos/Flutter/GeneratedPluginRegistrant.swift")
            foreach ($f in $filesToRestore) {
                $fPath = Join-Path $SrcDir $f
                if (Test-Path $fPath) {
                    git checkout -- $f 2>$null
                }
            }
            $ErrorActionPreference = $oldEAP
            Log-Info "  Restored Flutter auto-generated files to the git version"
        }
    } catch {
        Log-Error "  Build failed: $_"
        return $false
    } finally {
        Pop-Location
    }
    return $true
}

# ==========================================================================
# Build-VitulHarnessApp: build the Harness native Windows app using @litevar/vitul
# ===========================================================================
function Build-VitulHarnessApp {
    param([string]$SrcDir)

    $bundledDir = Join-Path $AssetsBin "bundled_apps\harness"
    $targetDir = Join-Path $bundledDir $Platform
    if (-not (Test-Path (Join-Path $SrcDir "package.json"))) {
        Log-Error "Vitul Harness App project does not exist: $SrcDir"
        return $false
    }

    Log-Info "Building Vitul Harness App: $Platform"
    Push-Location $SrcDir
    $previousTauriAppPath = $env:TAURI_APP_PATH
    try {
        & pnpm.cmd install --frozen-lockfile --package-import-method copy
        if ($LASTEXITCODE -ne 0) { throw "Vitul project dependency installation failed" }

        $env:TAURI_APP_PATH = Join-Path $SrcDir "src-vitul"
        & node.exe (Join-Path $SrcDir "scripts\create-app-icon.mjs")
        if ($LASTEXITCODE -ne 0) { throw "Harness App icon source generation failed" }
        $iconSource = Join-Path $SrcDir "build\harness-app-icon.svg"
        & pnpm.cmd exec vitul icon $iconSource --output src-vitul/icons --macos-mode passthrough --macos-kind square
        if ($LASTEXITCODE -ne 0) { throw "Harness App icon generation failed" }

        & pnpm.cmd exec vitul build --no-bundle
        if ($LASTEXITCODE -ne 0) { throw "Vitul Windows App build failed" }

        $builtExe = Join-Path $SrcDir "src-vitul\target\release\agentos-harness-desktop.exe"
        if (-not (Test-Path $builtExe)) { throw "Vitul Windows executable does not exist: $builtExe" }

        $appTargetDir = Join-Path $targetDir "AgentOS Harness"
        $legacyAppTargetDir = Join-Path $targetDir "Harness"
        if (Test-Path $legacyAppTargetDir) { Remove-Item $legacyAppTargetDir -Recurse -Force }
        if (Test-Path $appTargetDir) { Remove-Item $appTargetDir -Recurse -Force }
        New-Item -ItemType Directory -Path $appTargetDir -Force | Out-Null
        Copy-Item $builtExe (Join-Path $appTargetDir "AgentOS Harness.exe") -Force

        $package = Get-Content (Join-Path $SrcDir "package.json") -Raw -Encoding UTF8 | ConvertFrom-Json
        $appJsonPath = Join-Path $bundledDir "app.json"
        $appJson = Get-Content $appJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $appJson.version = $package.version
        $appJson.platforms | Add-Member -NotePropertyName $Platform -NotePropertyValue "$Platform/AgentOS Harness/AgentOS Harness.exe" -Force
        $appJson | ConvertTo-Json -Depth 10 | Set-Content $appJsonPath -Encoding UTF8
        Log-Success "Harness Vitul App copied to: $appTargetDir\AgentOS Harness.exe"
        return $true
    } catch {
        Log-Error "Harness Vitul App build failed: $_"
        return $false
    } finally {
        if ($null -eq $previousTauriAppPath) {
            Remove-Item Env:TAURI_APP_PATH -ErrorAction SilentlyContinue
        } else {
            $env:TAURI_APP_PATH = $previousTauriAppPath
        }
        Pop-Location
    }
}

# ============================================================================
# Build-VitulBundledApp: build a Vitul (Tauri 2 compatible) Windows app straight into assets\bin\bundled_apps
# ============================================================================
# agentos-chat / cory-text / fenn-files were migrated from Flutter to Vitul, so Build-BundledApp (flutter pub get / flutter build windows / pubspec.yaml version) no longer applies.
# agentos-pet is a Vitul project as well (an npm project: package-lock.json only, so the shared builder runs `npm ci` and `npm run vitul -- build --no-bundle`).
# The build itself (toolchain preflight, pinned-version pnpm, pnpm install, `pnpm vitul build --no-bundle`, stability settings such as CARGO_BUILD_JOBS=1,
# writing <AppName>.exe into windows-x64\<AppName>\ after removing the old directory, version / platforms of app.json) is the one maintained in
# build_vitul_bundled_apps.ps1, which is reused here with -OutputDir pointing at assets\bin\bundled_apps. This function only adds the git pull of the app
# repository (keeping the -SkipPull semantics of this script) and checks that a fresh exe really came out.
# The exe is the success signal checked here (the builder's exit code is not inspected). The builder's output is discarded with
# `| Out-Null` (Write-Host is not affected): it emits its boolean result into the success stream, which would otherwise become part of this function's return value.
function Build-VitulBundledApp {
    param(
        [string]$AppId,
        [string]$SrcDir,
        [string]$AppName
    )

    $bundledRoot = Join-Path $AssetsBin "bundled_apps"
    $builtExe = Join-Path $bundledRoot "$AppId\$Platform\$AppName\$AppName.exe"
    $builder = Join-Path $ScriptDir "build_vitul_bundled_apps.ps1"

    if (-not (Test-Path -LiteralPath $SrcDir)) {
        Log-Error "bundled_app source directory does not exist: $SrcDir ($AppId)"
        return $false
    }
    if (-not (Test-Path -LiteralPath $builder)) {
        Log-Error "Cannot find Vitul build script: $builder"
        return $false
    }

    Log-Info "Building Vitul bundled_app: $AppId"

    if (-not $SkipPull) {
        # Out-Null: anything Git-PullRepo writes to the success stream would otherwise be merged into the return value of this function
        # (an array is always truthy, so `return $false` would be read as a success by the caller)
        Git-PullRepo -RepoPath $SrcDir | Out-Null
    }

    # The exe copied by build_vitul_bundled_apps.ps1 keeps the LastWriteTime of the exe that was just linked (it deletes the old one before building),
    # so an exe older than this moment is a leftover of an earlier run and must not pass as a success.
    $startTime = (Get-Date).AddSeconds(-2)

    try {
        & $builder -Apps $AppId -OutputDir $bundledRoot | Out-Null
    } catch {
        Log-Error "  $AppId Vitul build failed: $_"
        return $false
    }

    if (-not (Test-Path -LiteralPath $builtExe) -or (Get-Item -LiteralPath $builtExe).LastWriteTime -lt $startTime) {
        Log-Error "  $AppId build output does not exist or was not produced by this build: $builtExe"
        return $false
    }

    Log-Success "  $AppId built to: $builtExe"
    return $true
}

# ============================================================================
# Get-AppMapping: get the source directory and output name of a bundled_app
# ============================================================================
function Get-AppMapping {
    param([string]$AppId)

    switch ($AppId) {
        # agentos-chat is a Vitul project now (GitHub agentos-org/agentos-chat, submodule apps\agentos-chat). The exe is Cargo's agentos-chat.exe, which is renamed to
        # <AppName>.exe: app.json references windows-x64/Chat/Chat.exe.
        "agentos-chat"  { return @{ SrcDirName = "agentos-chat";  AppName = "Chat" } }
        # cory-text / fenn-files are Vitul projects now (built by Build-VitulBundledApp). The exe is Cargo's cory-text.exe / fenn-files.exe, which is renamed to
        # <AppName>.exe: assets\bin\bundled_apps\*\app.json reference windows-x64/Cory/Cory.exe and windows-x64/Fenn/Fenn.exe.
        "cory-text"     { return @{ SrcDirName = "cory-text";     AppName = "Cory" } }
        "fenn-files"    { return @{ SrcDirName = "fenn-files";    AppName = "Fenn" } }
        # agentos-pet is the AgentOS desktop pet (Vitul project, source directory ..\agentos-pet). The exe is Cargo's agentos-pet.exe, which is renamed to
        # <AppName>.exe: app.json references windows-x64/AgentOS Pet/AgentOS Pet.exe, which AgentOS Desktop starts as the system built-in pet.
        "agentos-pet"   { return @{ SrcDirName = "agentos-pet";   AppName = "AgentOS Pet" } }
        "bret-browser"  { return @{ SrcDirName = "bret-browser";  AppName = "Bret" } }
        "harness"       { return @{ SrcDirName = "apps\harness-desktop"; AppName = "AgentOS Harness" } }
        default         { return $null }
    }
}

function Test-IsElectronApp {
    param([string]$AppId)
    return ($AppId -eq "bret-browser")
}

# Vitul (Tauri 2 compatible) bundled apps; "harness" is also a Vitul app but has its own builder (Build-VitulHarnessApp)
function Test-IsVitulBundledApp {
    param([string]$AppId)
    return ($AppId -eq "agentos-chat" -or $AppId -eq "cory-text" -or $AppId -eq "fenn-files" -or $AppId -eq "agentos-pet")
}

# ============================================================================
# Build-ElectronBundledApp: build the Electron Windows app and copy it to assets/bin
# ============================================================================
function Build-ElectronBundledApp {
    param(
        [string]$AppId,
        [string]$SrcDir,
        [string]$AppName
    )

    $bundledDir = Join-Path $AssetsBin "bundled_apps\$AppId"
    $targetDir = Join-Path $bundledDir $Platform

    if (-not (Test-Path $SrcDir)) {
        Log-Error "bundled_app source directory does not exist: $SrcDir ($AppId)"
        return $false
    }

    if (-not $env:ELECTRON_MIRROR) {
        $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/"
    }
    $env:ELECTRON_BUILDER_BINARIES_MIRROR = "https://npmmirror.com/mirrors/electron-builder-binaries/"

    Log-Info "Building Electron bundled_app: $AppId"

    if (-not $SkipPull) {
        Git-PullRepo -RepoPath $SrcDir
    }

    # Determine the actual build working directory and the package.json path
    $buildWorkDir = $SrcDir
    $pkgJsonForVersion = Join-Path $SrcDir "package.json"
    $prebuiltOutput = $null

    Push-Location $SrcDir
    try {
        # Disable the pnpm minimumReleaseAge supply-chain policy to avoid freshly published internal packages being rejected
        # pnpm 11+ requires configuration to be written to pnpm-workspace.yaml instead of .npmrc
        $pnpmWs = Join-Path $SrcDir "pnpm-workspace.yaml"
        if (Test-Path $pnpmWs) {
            $wsContent = Get-Content $pnpmWs -Raw -Encoding UTF8
            if ($wsContent -notmatch 'minimumReleaseAge') {
                Add-Content -Path $pnpmWs -Value "`nminimumReleaseAge: 0" -Encoding UTF8
            }
        } else {
            Set-Content -Path $pnpmWs -Value "minimumReleaseAge: 0" -Encoding UTF8
        }

        switch ($AppId) {
            "bret-browser" {
                # bret-browser needs the agentos-sdk-ts dependency installed first;
                # it is not a submodule, so clone it from the pinned commit on demand
                if (-not (Ensure-SdkTsSources)) {
                    Log-Warn "  Could not clone agentos-sdk-ts from the pinned commit"
                }
                # Resolve-SrcDir falls back to the sibling path when the repository is not
                # registered in .gitmodules; use packages\ directly when it was cloned there.
                $sdkDir = Resolve-SrcDir "agentos-sdk-ts"
                $pkgSdkDir = Join-Path $ProjectDir "packages\agentos-sdk-ts"
                if (-not (Test-Path $sdkDir) -and (Test-Path $pkgSdkDir)) { $sdkDir = $pkgSdkDir }
                Add-BuildSideEffectTracking $sdkDir
                Ensure-AppSiblingLink "agentos-sdk-ts"
                if (Test-Path $sdkDir) {
                    Log-Info "  Installing dependencies: agentos-sdk-ts (npm install)"
                    if (-not $SkipPull) {
                        Git-PullRepo -RepoPath $sdkDir
                    }
                    Push-Location $sdkDir
                    try {
                        Log-Info "  npm install (agentos-sdk-ts)..."
                        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                        $npmOutput = & npm.cmd install --no-audit --no-fund 2>&1
                        $npmExit = $LASTEXITCODE
                        $ErrorActionPreference = $prevEAP
                        $npmOutput | ForEach-Object { Write-Host "    $_" }
                        if ($npmExit -ne 0) { throw "npm install (agentos-sdk-ts) failed (exit=$npmExit)" }

                        Log-Info "  npm run build (agentos-sdk-ts)..."
                        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                        $buildOutput = & npm.cmd run build 2>&1
                        $buildExit = $LASTEXITCODE
                        $ErrorActionPreference = $prevEAP
                        $buildOutput | ForEach-Object { Write-Host "    $_" }
                        if ($buildExit -ne 0) { throw "npm run build (agentos-sdk-ts) failed (exit=$buildExit)" }

                        Log-Success "  agentos-sdk-ts installed and built"
                    } catch {
                        Log-Error "  agentos-sdk-ts install/build failed: $_"
                        return $false
                    } finally {
                        Pop-Location
                    }
                } else {
                    Log-Warn "  agentos-sdk-ts directory does not exist: $sdkDir, skipping SDK installation"
                }

                $env:npm_config_electron_mirror = $env:ELECTRON_MIRROR
                Log-Info "  pnpm install --force..."
                pnpm install --force 2>&1 | ForEach-Object { Write-Host "    $_" }
                if ($LASTEXITCODE -ne 0) { throw "pnpm install --force failed" }

                # Verify that the electron binary is installed correctly
                # Match with Where-Object to avoid unreliable handling of the @ character by -Filter
                $pnpmDir = Join-Path $SrcDir "node_modules\.pnpm"
                $electronPkgDir = $null
                if (Test-Path $pnpmDir) {
                    $electronPkgDir = Get-ChildItem -Path $pnpmDir -Directory -Force -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -match '^electron@\d' } |
                        ForEach-Object { Join-Path $_.FullName "node_modules\electron" } |
                        Where-Object { Test-Path (Join-Path $_ "package.json") } | Select-Object -First 1
                }
                if (-not $electronPkgDir) {
                    $fallback = Join-Path $SrcDir "node_modules\electron"
                    if ((Test-Path $fallback) -and (Test-Path (Join-Path $fallback "package.json"))) {
                        $electronPkgDir = $fallback
                    }
                }

                if (-not $electronPkgDir) {
                    Log-Warn "  electron package directory is missing or is an invalid symlink, cleaning up and reinstalling..."
                    $brokenLink = Join-Path $SrcDir "node_modules\electron"
                    if (Test-Path $brokenLink) {
                        Remove-Item -Path $brokenLink -Force -Recurse -ErrorAction SilentlyContinue
                    }
                    Remove-Item -Path (Join-Path $SrcDir "node_modules") -Force -Recurse -ErrorAction SilentlyContinue
                    pnpm install 2>&1 | ForEach-Object { Write-Host "    $_" }
                    if ($LASTEXITCODE -ne 0) { throw "pnpm install failed" }
                    if (Test-Path $pnpmDir) {
                        $electronPkgDir = Get-ChildItem -Path $pnpmDir -Directory -Force -ErrorAction SilentlyContinue |
                            Where-Object { $_.Name -match '^electron@\d' } |
                            ForEach-Object { Join-Path $_.FullName "node_modules\electron" } |
                            Where-Object { Test-Path (Join-Path $_ "package.json") } | Select-Object -First 1
                    }
                    if (-not $electronPkgDir) {
                        $fallback = Join-Path $SrcDir "node_modules\electron"
                        if ((Test-Path $fallback) -and (Test-Path (Join-Path $fallback "package.json"))) {
                            $electronPkgDir = $fallback
                        }
                    }
                    if (-not $electronPkgDir) {
                        throw "electron package installation failed, check the network or set the ELECTRON_MIRROR environment variable manually"
                    }
                }

                $electronPathTxt = Join-Path $electronPkgDir "path.txt"
                if (-not (Test-Path $electronPathTxt)) {
                    Log-Warn "  electron binary is not installed correctly (path.txt does not exist), trying to repair..."
                    $electronDistDir = Join-Path $electronPkgDir "dist"
                    if (Test-Path $electronDistDir) {
                        Remove-Item -Path $electronDistDir -Recurse -Force -ErrorAction SilentlyContinue
                    }

                    # Try node install.js (under pnpm v11 + Windows, __dirname may resolve to a relative path and fail silently)
                    $electronInstallJs = Join-Path $electronPkgDir "install.js"
                    if (Test-Path $electronInstallJs) {
                        Log-Info "  Running node install.js (ELECTRON_MIRROR=$($env:ELECTRON_MIRROR))..."
                        Push-Location $electronPkgDir
                        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                        & node install.js 2>&1 | ForEach-Object { Write-Host "    $_" }
                        $ErrorActionPreference = $prevEAP
                        Pop-Location
                    }

                    # If node install.js fails (pnpm v11 __dirname bug), download with @electron/get and extract with Expand-Archive
                    if (-not (Test-Path $electronPathTxt)) {
                        Log-Warn "  node install.js failed to install the electron binary, using the fallback (download + Expand-Archive)..."
                        if (Test-Path $electronDistDir) {
                            Remove-Item -Path $electronDistDir -Recurse -Force -ErrorAction SilentlyContinue
                        }
                        $absElectronDir = (Resolve-Path $electronPkgDir).Path.Replace('\', '/')
                        $downloadScript = @"
const { downloadArtifact } = require('@electron/get');
const path = require('path');
const { version } = require(path.join('$absElectronDir', 'package.json'));
downloadArtifact({ version, artifactName: 'electron', force: process.env.force_no_cache === 'true', platform: 'win32', arch: 'x64' })
  .then(zip => { console.log(zip); })
  .catch(e => { console.error(e.message); process.exit(1); });
"@
                        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                        $env:force_no_cache = "true"
                        $zipPath = (& node -e $downloadScript 2>&1 | Where-Object { $_ -match '\.zip$' } | Select-Object -First 1)
                        $ErrorActionPreference = $prevEAP

                        if ($zipPath -and (Test-Path $zipPath)) {
                            Log-Info "  Downloaded electron zip: $zipPath"
                            Log-Info "  Extracting with Expand-Archive to: $electronDistDir"
                            Expand-Archive -Path $zipPath -DestinationPath $electronDistDir -Force
                            $electronExe = Join-Path $electronDistDir "electron.exe"
                            if (Test-Path $electronExe) {
                                Set-Content -Path $electronPathTxt -Value "electron.exe" -NoNewline
                                Log-Success "  electron binary installation repaired (Expand-Archive)"
                            } else {
                                throw "electron.exe not found after extracting the electron zip"
                            }
                        } else {
                            throw "electron zip download failed (zipPath=$zipPath), check the network or the ELECTRON_MIRROR environment variable"
                        }
                    } else {
                        Log-Success "  electron binary installation repaired (node install.js)"
                    }
                } else {
                    Log-Success "  electron binary is installed correctly"
                }

                Log-Info "  pnpm build:dir..."
                $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                pnpm build:dir 2>&1 | ForEach-Object { Write-Host "    $_" }
                $ErrorActionPreference = $prevEAP
                if ($LASTEXITCODE -ne 0) { throw "pnpm build:dir failed" }
            }

            default {
                Log-Info "  pnpm install --force..."
                pnpm install --force 2>&1 | ForEach-Object { Write-Host "    $_" }
                if ($LASTEXITCODE -ne 0) { throw "pnpm install --force failed" }

                Log-Info "  pnpm build:dir..."
                $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
                pnpm build:dir 2>&1 | ForEach-Object { Write-Host "    $_" }
                $ErrorActionPreference = $prevEAP
                if ($LASTEXITCODE -ne 0) { throw "pnpm build:dir failed" }
            }
        }

        # Read the version from package.json
        $version = ""
        if (Test-Path $pkgJsonForVersion) {
            try {
                $pkgJson = Get-Content $pkgJsonForVersion -Raw -Encoding UTF8 | ConvertFrom-Json
                $version = $pkgJson.version
            } catch {
                Log-Warn "  Failed to read the package.json version"
            }
        }

        # Find the electron-builder output: it is under build/release/<version>/win-unpacked/
        $buildOutput = $null
        if ($version) {
            $candidate = Join-Path $buildWorkDir "build\release\$version\win-unpacked"
            if (Test-Path $candidate) { $buildOutput = $candidate }
        }
        if (-not $buildOutput) {
            $candidates = Get-ChildItem -Path (Join-Path $buildWorkDir "build\release") -Directory -ErrorAction SilentlyContinue |
                ForEach-Object { Join-Path $_.FullName "win-unpacked" } |
                Where-Object { Test-Path $_ }
            if ($candidates) { $buildOutput = $candidates | Select-Object -First 1 }
        }

        if (-not $buildOutput -or -not (Test-Path $buildOutput)) {
            throw "Build output does not exist: win-unpacked (search directory: $buildWorkDir)"
        }

        if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }

        $appTargetDir = Join-Path $targetDir $AppName
        if (Test-Path $appTargetDir) {
            robocopy "$appTargetDir" "$appTargetDir\__del__" /MIR /NFL /NDL /NJH /NJS /nc /ns /np 2>&1 | Out-Null
            Remove-Item -Path $appTargetDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        robocopy "$buildOutput" "$appTargetDir" /E /NFL /NDL /NJH /NJS /nc /ns /np 2>&1 | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy copy failed (exit=$LASTEXITCODE)" }
        $LASTEXITCODE = 0
        Log-Success "  Copied to: $appTargetDir"

        # Clean up node-gyp compilation intermediate files
        $unpackedDir = Join-Path $appTargetDir "resources\app.asar.unpacked"
        if (Test-Path $unpackedDir) {
            $buildDirs = Get-ChildItem -Path $unpackedDir -Recurse -Directory -Filter "build" -ErrorAction SilentlyContinue |
                Where-Object { (Test-Path (Join-Path $_.FullName "Release\obj")) -or (Test-Path (Join-Path $_.FullName "deps")) }
            foreach ($bd in $buildDirs) {
                $removeDirs = @("deps", "Release\obj", "Debug\obj")
                foreach ($sub in $removeDirs) {
                    $subPath = Join-Path $bd.FullName $sub
                    if (Test-Path $subPath) {
                        Remove-Item -Path $subPath -Recurse -Force -ErrorAction SilentlyContinue
                        Log-Info "  Cleaning build intermediates: $subPath"
                    }
                }
                Get-ChildItem -Path $bd.FullName -Recurse -Include "*.vcxproj","*.vcxproj.filters","*.sln","*.recipe","*.log" -ErrorAction SilentlyContinue |
                    ForEach-Object { Remove-Item -Path $_.FullName -Force -ErrorAction SilentlyContinue }
            }
            Log-Success "  Cleaned node-gyp build intermediates"
        }

        # Update app.json
        $appJsonPath = Join-Path $bundledDir "app.json"
        if ($version -and (Test-Path $appJsonPath)) {
            Log-Info "  Updating app.json version -> $version"
            Log-Info "  app.json version is only updated in build_macos"
            try {
                $jsonContent = Get-Content $appJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $jsonContent.version = $version

                $exeFiles = Get-ChildItem -Path $appTargetDir -Filter "*.exe" -File -ErrorAction SilentlyContinue
                if ($exeFiles -and $exeFiles.Count -gt 0) {
                    $actualExe = ($exeFiles | Select-Object -First 1).Name
                    $platformBinaryPath = "$Platform/$AppName/$actualExe"
                } else {
                    $platformBinaryPath = "$Platform/$AppName/$AppName.exe"
                }

                if (-not $jsonContent.platforms) {
                    $jsonContent | Add-Member -NotePropertyName "platforms" -NotePropertyValue @{} -Force
                }
                $jsonContent.platforms | Add-Member -NotePropertyName "$Platform" -NotePropertyValue $platformBinaryPath -Force

                $jsonContent | ConvertTo-Json -Depth 10 | Set-Content $appJsonPath -Encoding UTF8
                Log-Success "  app.json updated version=$version platform=$platformBinaryPath"
            } catch {
                Log-Warn "  app.json update failed: $_"
            }
        }
    } catch {
        Log-Error "  Build failed: $_"
        return $false
    } finally {
        Pop-Location
    }
    return $true
}

# ============================================================================
# Repair-BrokenSubmoduleGitDirs: repair the leftovers of an interrupted `git submodule update --recursive` in the submodules nested in $SubmoduleDir.
#   git cannot recover from these states by itself, and every retry of `git submodule update` then fails or silently does nothing:
#   1. The git dir (.git/modules/...) has no HEAD: the clone was interrupted while the git dir was being created. Every later update fails with
#      "fatal: not a git repository". Drop the git dir and the "<path>\.git" gitlink file so the next update clones it again.
#   2. The git dir has a commit but no index: the clone (--no-checkout) finished but the checkout never ran, because a later submodule failed first.
#      HEAD may already match the pinned commit, so git considers it up to date and leaves an empty worktree, which then shows up as a dirty
#      worktree (every file deleted). Check HEAD out now; an update that still has to move to the pinned commit does that afterwards.
function Repair-BrokenSubmoduleGitDirs {
    param([string]$SubmoduleDir)

    if (-not (Test-Path (Join-Path $SubmoduleDir ".gitmodules"))) { return }
    $entries = @(& git -C $SubmoduleDir config -f .gitmodules --get-regexp '^submodule\..*\.path$' 2>$null)
    foreach ($entry in $entries) {
        $nestedPath = ($entry -split ' ', 2)[1]
        if (-not $nestedPath) { continue }
        $nestedDir = Join-Path $SubmoduleDir $nestedPath
        $gitLink = Join-Path $nestedDir ".git"
        if (-not (Test-Path $gitLink -PathType Leaf)) { continue }
        $line = Get-Content $gitLink -TotalCount 1
        if ($line -notmatch '^gitdir:\s*(.+)$') { continue }
        $gitDir = [System.IO.Path]::GetFullPath((Join-Path $nestedDir $Matches[1].Trim()))

        if (-not (Test-Path (Join-Path $gitDir "HEAD"))) {
            Log-Warn "Submodule $nestedPath has an incomplete git directory (the previous clone was interrupted), cleaning up and cloning again: $gitDir"
            if (Test-Path $gitDir) { Remove-Item -Recurse -Force $gitDir -ErrorAction SilentlyContinue }
            Remove-Item -Force $gitLink -ErrorAction SilentlyContinue
            continue
        }

        if (-not (Test-Path (Join-Path $gitDir "index"))) {
            & git -C $nestedDir rev-parse --verify -q "HEAD^{commit}" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Log-Warn "Submodule $nestedPath was cloned but never checked out (the previous update was interrupted), checking out HEAD now"
                & git -C $nestedDir checkout -f HEAD
            }
        }
    }
}

# ============================================================================
# Initialize-HarnessSubmodule: initialize the Harness submodule (and optionally its nested engine submodules), with retries
#   -Recursive also initializes the nested engines (vendor/codex, vendor/codex-relay, vendor/deepseek-harness), which are needed
#   to build harness_server; the web UI of the Harness app only needs the top-level checkout.
#   The nested submodules are configured with shallow = true in .gitmodules: git first shallow-clones the default branch, then fetches the pinned commit
#   by SHA additionally. That second fetch is NOT shallow unless --depth is passed to `git submodule update`: it downloads the whole history of the
#   engine (hundreds of MB for openai/codex), which never finishes on a slow github.com link. So --depth 1 is always passed here.
#   Any single request failing during a github.com network flap fails the whole thing, so retry here.
#   git submodule update is idempotent: already checked-out repositories are skipped, and failed ones continue to fetch and check out next time.
#   An interrupted update can leave half-created / never checked-out nested submodules behind that git does not recover from by itself:
#   Repair-BrokenSubmoduleGitDirs (above) repairs such leftovers before each attempt.
#   The engines are hosted on github.com. $env:GITHUB_PROXY_PREFIX (e.g. https://gh-proxy.com/) is applied through git's
#   url.<prefix>https://github.com/.insteadOf rewrite for networks where github.com is blocked or slow.
#   Environment variables:
#     GITHUB_PROXY_PREFIX             prefix for github.com clones
#     AGENTOS_SUBMODULE_MAX_ATTEMPTS  maximum number of attempts (default 2)
#     AGENTOS_SUBMODULE_RETRY_DELAY   seconds to wait after each failure (default 5)
function Initialize-HarnessSubmodule {
    param(
        [string]$RepoDir,
        [string]$SubmodulePath = $HarnessSubmodulePath,
        [bool]$Recursive = $true
    )

    $maxAttempts = 2
    $retryDelay = 5
    $parsed = 0
    if ([int]::TryParse("$env:AGENTOS_SUBMODULE_MAX_ATTEMPTS", [ref]$parsed) -and $parsed -ge 1) { $maxAttempts = $parsed }
    if ([int]::TryParse("$env:AGENTOS_SUBMODULE_RETRY_DELAY", [ref]$parsed) -and $parsed -ge 1) { $retryDelay = $parsed }

    $gitArgs = @()
    if ($env:GITHUB_PROXY_PREFIX) {
        $gitArgs += @("-c", "url.$($env:GITHUB_PROXY_PREFIX)https://github.com/.insteadOf=https://github.com/")
        Log-Info "github.com via proxy prefix: $($env:GITHUB_PROXY_PREFIX)"
    }
    $updateArgs = @("submodule", "update", "--init", "--depth", "1")
    if ($Recursive) { $updateArgs += "--recursive" }
    $updateArgs += @("--", $SubmodulePath)

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        Repair-BrokenSubmoduleGitDirs -SubmoduleDir (Join-Path $RepoDir $SubmodulePath)
        & git -C $RepoDir @gitArgs @updateArgs
        if ($LASTEXITCODE -eq 0) {
            if ($attempt -gt 1) { Log-Success "Harness submodule initialized (attempt $attempt)" }
            return
        }

        if ($attempt -lt $maxAttempts) {
            Log-Warn "Harness submodule initialization failed (attempt $attempt/$maxAttempts, usually GitHub network flakiness), retrying in ${retryDelay}s..."
            Start-Sleep -Seconds $retryDelay
        }
    }

    Log-Error "Engine submodules (codex / codex-relay / deepseek-harness) are hosted on github.com. git in the terminal does not use the system proxy, and being able to open github.com in a browser does not mean git can connect. Pick one of the following and run again:"
    Log-Error "  `$env:GITHUB_PROXY_PREFIX = 'https://gh-proxy.com/'          # clone via a GitHub proxy prefix"
    Log-Error "  `$env:https_proxy = 'http://127.0.0.1:<proxy-port>'            # make git use the local proxy"
    Log-Error "  Skip it when Harness is not needed: -SkipHarness (to also skip the harness app, add -SkipApps)"
    throw "Harness submodule initialization failed: retried $maxAttempts times. Check the network connectivity to github.com and run the script again (this step is idempotent, already downloaded parts are not fetched again)."
}

# ============================================================================
# Initialize-AssetsHarness: initialize the Harness submodule only when this run builds something from it
#   harness_server (binaries phase, needs the nested engines) and the harness app (apps phase, needs web\ only).
# ============================================================================
function Initialize-AssetsHarness {
    if (-not (Test-Path (Join-Path $ProjectDir ".gitmodules"))) { return }

    $need = $false
    $recursive = $false
    if ((-not $SkipBinaries) -and (-not $SkipHarness)) { $need = $true; $recursive = $true }
    if (-not $SkipApps) { $need = $true }
    if (-not $need) {
        Log-Info "Skipping Harness submodule initialization (harness_server / harness app are not built this time)"
        return
    }

    if ($recursive) {
        Log-Info "Initializing the pinned Harness submodule and engine submodules ($HarnessSubmodulePath)..."
    } else {
        Log-Info "Initializing the pinned Harness submodule ($HarnessSubmodulePath, without engine submodules)..."
    }
    Initialize-HarnessSubmodule -RepoDir $ProjectDir -Recursive $recursive
}

# ============================================================================
# Assert-BuildToolchain: pre-build checks (fail as early as possible, before the time-consuming build starts)
#   1. The Dart/Flutter SDK satisfies the environment.sdk lower bound of every pubspec.yaml (switch SDK if necessary)
#   2. The Harness submodule worktree is clean (only checked when HarnessKit needs to be built)
#   Must run after git pull / submodule update: upstream updates may raise the SDK lower bound.
# ============================================================================
function Assert-BuildToolchain {
    Log-Step "Build preflight checks"

    if ($SkipBinaries -and $SkipApps -and $SkipBuild) {
        Log-Info "Binaries / bundled_apps / final build are all skipped, no need to check the Dart SDK"
    } else {
        $pubspecs = @(Get-PathDepPubspecs -ProjectDir $ProjectDir)
        if (-not $SkipBinaries) {
            foreach ($harnessPubspec in @((Join-Path $HarnessRoot "pubspec.yaml"), (Join-Path $HarnessRoot "web\server\pubspec.yaml"))) {
                if (Test-Path $harnessPubspec) { $pubspecs += $harnessPubspec }
            }
        }
        $required = Get-RequiredDartVersion -Pubspecs $pubspecs
        $requiredFrom = if ($required.From) { $required.From } else { "none" }
        Log-Info "Minimum Dart SDK required: $($required.Version) (from $requiredFrom)"
        Assert-DartSdk -Required $required.Version -From $required.From -ExplicitSdk $FlutterSdk
        $flutterPath = (Get-Command flutter -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        $dartPath = (Get-Command dart -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        Log-Info "flutter: $flutterPath"
        Log-Info "dart:    $dartPath"
    }

    if ((-not $SkipBinaries) -and (Test-Path (Join-Path $HarnessRoot "pubspec.yaml"))) {
        Assert-HarnessWorktree -HarnessRoot $HarnessRoot | Out-Null
    }
}

# ============================================================================
# Invoke-AssetsBuildBinaries: build the binary services into assets\bin (agent_server, opentool CLI / daemon, harness_server)
#   and regenerate / verify the OpenTool builtin manifest. The OpenTool server .ots files are built by
#   scripts\build_opentool_servers.ps1, not here.
# ============================================================================
function Invoke-AssetsBuildBinaries {
    # Whether or not the binary build is skipped, make sure the agent_server lite_oneapi config file exists,
    # so that the later packaging phase can copy it into the build artifacts.
    Ensure-AgentServerConfig

    if (-not $SkipBinaries) {
        # -SkipTools is only a parameter of build_assets.ps1 (build_windows.ps1 never defines it, so it reads as $false there)
        if (-not $SkipTools) {
            # 2.1 liteagent_server -> agent_server
            Build-AgentServerBundle -SrcDir (Resolve-SrcDir "liteagent_server_dart")
        } else {
            Log-Warn "Skipping agent_server / opentool CLI / daemon build (-SkipTools)"
        }

        # HarnessKit sidecar shares the Harness main submodule with the other hosts.
        if (-not $SkipHarness) {
            $harnessBuildScript = Join-Path $ScriptDir "build_harness_windows.ps1"
            if (-not (Test-Path $harnessBuildScript)) { throw "HarnessKit build script does not exist: $harnessBuildScript" }
            Log-Info "Building HarnessKit submodule and Codex/DeepSeek engines..."
            & $harnessBuildScript
        } else {
            Log-Warn "Skipping HarnessKit sidecar build (-SkipHarness)"
        }

        if (-not $SkipTools) {
            # 2.3 opentool-cli
            Build-DartBinary `
                -SrcDir (Resolve-SrcDir "opentool-util-cli") `
                -EntryFile "bin\opentool.dart" `
                -OutputName "opentool.exe" `
                -TargetDirName "opentool-cli" `
                -TargetFileName "opentool.exe"

            # 2.4 opentool-daemon
            Build-DartBinary `
                -SrcDir (Resolve-SrcDir "opentool-util-daemon") `
                -EntryFile "bin\opentool_daemon.dart" `
                -OutputName "opentoold.exe" `
                -TargetDirName "opentool-daemon" `
                -TargetFileName "opentoold.exe"
        }

        # 2.5 opentool-server (opentool-dart): only pull the code, do not rebuild .ots
        # opentool-dart is not a submodule (pub resolves it through the pinned git refs of the CLI / daemon pubspecs),
        # so it is only pulled when a sibling checkout exists.
        $opentoolDart = Resolve-SrcDir "opentool-dart"
        if ((-not $SkipPull) -and (Test-Path (Join-Path $opentoolDart ".git"))) {
            Log-Info "opentool-server (opentool-dart): pull code only"
            Git-PullRepo -RepoPath $opentoolDart
            Pull-LocalDeps -ProjectPath $opentoolDart
        }
        Log-Success "opentool-server: .ots is built by scripts\build_opentool_servers.ps1 (setup.ps1 runs it automatically)"

        Log-Success "Phase 2 done: binary services built"
    } else {
        Log-Warn "Skipping binary build (-SkipBinaries)"
    }

    & (Join-Path $ScriptDir "generate_opentool_builtin_manifest.ps1") `
        -Root (Join-Path $AssetsBin "opentool-server") -Platform $Platform -Version $(if ($env:OPENTOOL_BUNDLE_VERSION) { $env:OPENTOOL_BUNDLE_VERSION } else { "0.5.3" })
    & (Join-Path $ScriptDir "verify_opentool_v2_assets.ps1") -Root $AssetsBin -Platform $Platform
}

# ============================================================================
# Get-AssetsAppList: the bundled app ids of this run (manifest.json "apps" + "systemApps");
#   falls back to the built-in default list when the manifest is missing or unreadable
# ============================================================================
function Get-AssetsAppList {
    $manifestPath = Join-Path $AssetsBin "bundled_apps\manifest.json"
    $appList = @()

    if (Test-Path $manifestPath) {
        try {
            $manifest = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            # `apps` are the third-party built-in apps, `systemApps` the system built-in ones (e.g. agentos-pet); both get built.
            $appList = @($manifest.apps)
            if ($manifest.PSObject.Properties['systemApps']) { $appList += @($manifest.systemApps) }
        } catch {
            Log-Warn "Failed to read manifest.json, using the default list"
        }
    }

    if ($appList.Count -eq 0) {
        $appList = @("agentos-chat", "harness", "fenn-files", "bret-browser", "cory-text", "agentos-pet")
    }
    return $appList
}

# ============================================================================
# Invoke-AssetsBuildApps: build the bundled apps (assets\bin\bundled_apps\<platform>\...)
# ============================================================================
function Invoke-AssetsBuildApps {
    if (-not $SkipApps) {
        $appList = @(Get-AssetsAppList)

        foreach ($appId in $appList) {
            $mapping = Get-AppMapping -AppId $appId
            if (-not $mapping) {
                Log-Warn "Unknown bundled_app: $appId, skipping"
                continue
            }

            $srcDir = if ($appId -eq "harness") {
                Join-Path $ProjectDir $mapping.SrcDirName
            } else {
                Resolve-SrcDir $mapping.SrcDirName
            }
            Add-BuildSideEffectTracking $srcDir

            if ($appId -eq "harness") {
                if (-not (Build-VitulHarnessApp -SrcDir $srcDir)) {
                    throw "Harness Vitul App build failed"
                }
            } elseif (Test-IsVitulBundledApp -AppId $appId) {
                # Abort like the harness build above: continuing would ship a stale or missing sub-app
                if (-not (Build-VitulBundledApp -AppId $appId -SrcDir $srcDir -AppName $mapping.AppName)) {
                    throw "$appId Vitul build failed"
                }
            } elseif (Test-IsElectronApp -AppId $appId) {
                Build-ElectronBundledApp -AppId $appId -SrcDir $srcDir -AppName $mapping.AppName
            } else {
                Build-BundledApp -AppId $appId -SrcDir $srcDir -AppName $mapping.AppName
            }
        }

        Log-Success "Phase 3 done: bundled_apps built"
    } else {
        Log-Warn "Skipping bundled_apps build (-SkipApps)"
    }
}
