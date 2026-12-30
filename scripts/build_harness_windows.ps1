param()

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir

# Windows 260-character path limit workaround: git core.longpaths / short-path build root / long-path-safe delete and copy
. (Join-Path $ScriptDir "build_longpath.ps1")
Initialize-LongPathEnvironment -ProjectDir $ProjectDir
$ShortBuildRoot = Get-ShortBuildRoot -ProjectDir $ProjectDir
# Put cargo's target directory on a short path under the drive root rather than inside the submodule (following the CARGO_TARGET_DIR practice of Codex CI)
$CodexTargetDir = Join-Path $ShortBuildRoot "cx"
$RelayTargetDir = Join-Path $ShortBuildRoot "rl"

$HarnessRoot = Join-Path $ProjectDir "packages\agentos-harness"
$WebRoot = Join-Path $HarnessRoot "web"
$ServerRoot = Join-Path $WebRoot "server"
$CodexRoot = Join-Path $HarnessRoot "vendor\codex"
$RelayRoot = Join-Path $HarnessRoot "vendor\codex-relay"
$DeepSeekRoot = Join-Path $HarnessRoot "vendor\deepseek-harness"
$Platform = "windows-x64"
$AssetsHarnessRoot = Join-Path $ProjectDir "assets\bin\harness_server"
$PlatformRoot = Join-Path $AssetsHarnessRoot $Platform
$StagingPlatform = Join-Path $AssetsHarnessRoot ".${Platform}.staging.$PID"
$BuildRoot = Join-Path $ProjectDir "build\harness\$Platform"
$ServerBuildRoot = Join-Path $BuildRoot "dart-output"
# The pnpm deploy artifacts (hoisted node_modules, very deeply nested) are likewise put on a short path and then copied into the bundle with robocopy
$DeepSeekDeployRoot = Join-Path $ShortBuildRoot "ds"
# Records the deepseek-harness revision of the last successful build; used to detect submodule version switches (see "Build DeepSeek Harness runtime")
$DeepSeekBuildStamp = Join-Path $BuildRoot "deepseek-build-revision"
$NodeVersion = if ($env:HARNESS_NODE_VERSION) { $env:HARNESS_NODE_VERSION } else { "24.22.3" }
$NodeDistBaseUrl = if ($env:HARNESS_NODE_DIST_BASE_URL) { $env:HARNESS_NODE_DIST_BASE_URL.TrimEnd('/') } else { "https://nodejs.org/dist" }
$NodeArchiveName = "node-v$NodeVersion-win-x64.zip"
$NodeCacheRoot = Join-Path $BuildRoot "node-runtime"
$NodeArchive = Join-Path $NodeCacheRoot $NodeArchiveName
$NodeChecksums = Join-Path $NodeCacheRoot "SHASUMS256-v$NodeVersion.txt"
$NodeExtractRoot = Join-Path $NodeCacheRoot "node-v$NodeVersion-win-x64"
$BundledNode = Join-Path $NodeExtractRoot "node.exe"

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments, [string]$FailureMessage)

    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$FailureMessage (exit=$LASTEXITCODE)"
    }
}

function Copy-DirectoryContents {
    param([string]$Source, [string]$Destination, [switch]$ExcludeNodeModules)

    # robocopy natively supports paths >260 characters (see build_longpath.ps1)
    if ($ExcludeNodeModules) {
        Copy-DirectoryLongAware -Source $Source -Destination $Destination -ExcludeDirs @((Join-Path $Source "node_modules"))
    } else {
        Copy-DirectoryLongAware -Source $Source -Destination $Destination
    }
}

# Delete a directory (best effort): retry on failure, and if it still fails in the end only warn without throwing an exception
function Remove-DirectoryBestEffort {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            # Remove-PathLongAware supports paths >260 characters (Remove-Item of Windows PowerShell 5.1 does not)
            Remove-PathLongAware -Path $Path
            return
        } catch {
            Start-Sleep -Seconds 1
        }
    }
    Write-Host "[WARN] Cannot delete directory: $Path, please clean it up manually" -ForegroundColor Yellow
}

# dart is not checked here: the bin directory of the Flutter SDK only has dart.bat and no dart.exe, which is resolved by Resolve-DartExecutable below
foreach ($tool in @("git", "pnpm.cmd", "cargo.exe", "robocopy.exe")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Missing HarnessKit build tool: $tool"
    }
}

# Preflight checks (fail as early as possible, before downloading Node / compiling Rust):
#   1. the Dart SDK must meet the environment.sdk lower bound of each Harness pubspec.yaml.
#      When it does not, use the SDK specified by FLUTTER_SDK, or automatically pick a version that meets the requirement from the sibling directories of the current Flutter SDK.
#   2. the Harness workspace must be clean (HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 allows local debug builds, with revision carrying -dirty-local).
. (Join-Path $ScriptDir "build_preflight.ps1")
$HarnessRequiredDart = Get-RequiredDartVersion -Pubspecs @(
    (Join-Path $HarnessRoot "pubspec.yaml"),
    (Join-Path $ServerRoot "pubspec.yaml")
)
Assert-DartSdk -Required $HarnessRequiredDart.Version -From $HarnessRequiredDart.From -ExplicitSdk $env:FLUTTER_SDK
# Must be resolved after Assert-DartSdk: at that point PATH is settled (it may have switched to a Flutter SDK that meets the requirement)
$DartExe = Resolve-DartExecutable
if (-not $DartExe) {
    throw "Missing HarnessKit build tool: dart (dart / dart.exe not found on PATH, install the Dart/Flutter SDK, or set FLUTTER_SDK to the Flutter SDK directory)"
}
Write-Host "[INFO] dart used by HarnessKit: $DartExe" -ForegroundColor Blue
$HarnessDirtyLocalBuild = Assert-HarnessWorktree -HarnessRoot $HarnessRoot

foreach ($submodulePath in @("vendor\codex\codex-rs\Cargo.toml", "vendor\codex-relay\Cargo.toml", "vendor\deepseek-harness\package.json")) {
    if (-not (Test-Path (Join-Path $HarnessRoot $submodulePath))) {
        throw "Harness submodule is not initialized: $submodulePath. Run scripts\build_assets.ps1 -SkipApps (or git submodule update --init --recursive -- packages/agentos-harness). The engine is hosted on github.com; if git in the terminal cannot connect, set `$env:GITHUB_PROXY_PREFIX='https://gh-proxy.com/' or `$env:https_proxy='http://127.0.0.1:<port>'."
    }
}

New-Item -ItemType Directory -Path $BuildRoot -Force | Out-Null
New-Item -ItemType Directory -Path $NodeCacheRoot -Force | Out-Null
Remove-PathLongAware -Path $ServerBuildRoot
Remove-PathLongAware -Path $DeepSeekDeployRoot
# Old versions put the deploy artifacts in build\harness\<platform>\deepseek-runtime (path too long), so leftover directories are cleaned up along the way
Remove-PathLongAware -Path (Join-Path $BuildRoot "deepseek-runtime")

# The archive is downloaded to a temporary name and renamed only when the download succeeded: an interrupted download must
# never be left under the cached name, or every later run would fail the checksum.
function Get-NodeArchive {
    $part = "$NodeArchive.part"
    Remove-Item $part -Force -ErrorAction SilentlyContinue
    Invoke-WebRequest "$NodeDistBaseUrl/v$NodeVersion/$NodeArchiveName" -OutFile $part
    Move-Item -Path $part -Destination $NodeArchive -Force
}

$nodeArchiveDownloaded = $false
if (-not (Test-Path $NodeArchive)) {
    Get-NodeArchive
    $nodeArchiveDownloaded = $true
}
if (-not (Test-Path $NodeChecksums)) {
    Invoke-WebRequest "$NodeDistBaseUrl/v$NodeVersion/SHASUMS256.txt" -OutFile "$NodeChecksums.part"
    Move-Item -Path "$NodeChecksums.part" -Destination $NodeChecksums -Force
}
$checksumEntry = Get-Content $NodeChecksums | Where-Object { $_ -match "\s+$([regex]::Escape($NodeArchiveName))$" } | Select-Object -First 1
if (-not $checksumEntry) { throw "Node.js checksum file does not contain $NodeArchiveName" }
$expectedNodeHash = ($checksumEntry -split '\s+')[0].ToLowerInvariant()
$actualNodeHash = (Get-FileHash $NodeArchive -Algorithm SHA256).Hash.ToLowerInvariant()
if (($expectedNodeHash -ne $actualNodeHash) -and (-not $nodeArchiveDownloaded)) {
    # a cached archive left behind by an older, interrupted run: download it again once
    Write-Host "Cached Node.js archive is corrupt, downloading it again: $NodeArchiveName"
    Remove-Item $NodeArchive -Force
    Get-NodeArchive
    $actualNodeHash = (Get-FileHash $NodeArchive -Algorithm SHA256).Hash.ToLowerInvariant()
}
if ($expectedNodeHash -ne $actualNodeHash) { throw "Node.js archive checksum verification failed: $NodeArchiveName" }
if (-not (Test-Path $BundledNode)) {
    Remove-PathLongAware -Path $NodeExtractRoot
    Expand-Archive -Path $NodeArchive -DestinationPath $NodeCacheRoot -Force
}
if (-not (Test-Path $BundledNode)) { throw "Portable Node.js runtime does not exist: $BundledNode" }
$bundledNodeVersion = (& $BundledNode -p "process.versions.node").Trim()
$nodeRuntime = [version]$bundledNodeVersion
if (-not (($nodeRuntime.Major -eq 24 -and $nodeRuntime -ge [version]'24.22.3') -or $nodeRuntime -ge [version]'26.13.1')) {
    throw "DeepSeek Harness requires Node.js ^24.22.3 || >=26.13.1. Found $bundledNodeVersion"
}
$env:Path = "$NodeExtractRoot;$env:Path"

Write-Host "==> Build Harness Web UI ($Platform)"
$env:VITE_BASE_PATH = "/apps/harness/"
$env:VITE_HARNESS_API_URL = ""
Invoke-Checked "pnpm.cmd" @("--dir", $WebRoot, "install", "--frozen-lockfile", "--package-import-method", "copy") "Harness Web dependency install failed"
Invoke-Checked "pnpm.cmd" @("--dir", $WebRoot, "build") "Harness Web UI build failed"
if (-not (Test-Path (Join-Path $WebRoot "dist\index.html"))) { throw "Harness Web UI did not produce dist/index.html" }

Write-Host "==> Build Harness Dart server"
Push-Location $ServerRoot
try {
    Invoke-Checked $DartExe @("pub", "get") "Harness Dart dependency install failed"
    Invoke-Checked $DartExe @("build", "cli", "--target", "bin/server.dart", "--output", $ServerBuildRoot) "Harness Dart server build failed"
} finally {
    Pop-Location
}
# Under a mainland China mirror (PUB_HOSTED_URL), dart pub get rewrites the committed web\server\pubspec.lock, and only after restoring it will the Harness workspace not be judged dirty by the next build
Restore-HarnessPubspecLocks -HarnessRoot $HarnessRoot
$BuiltServerBundle = Join-Path $ServerBuildRoot "bundle"
if (-not (Test-Path (Join-Path $BuiltServerBundle "bin\server.exe"))) { throw "Dart CLI did not produce bundle/bin/server.exe" }
if (-not (Test-Path (Join-Path $BuiltServerBundle "lib"))) { throw "Dart CLI did not produce bundle/lib" }

# Codex pins its Rust toolchain in codex-rs\rust-toolchain.toml, usually a release newer than the default toolchain of the machine (the sources use
# std APIs that older releases do not have yet, e.g. VecDeque::retain_back). rustup only honours that file when cargo runs inside codex-rs, but the
# build below runs from another directory with --manifest-path: rustup then silently falls back to the default toolchain and the compilation fails
# deep inside the dependency tree. So the pinned toolchain is selected explicitly (RUSTUP_TOOLCHAIN) and installed first when it is missing.
function Get-CodexRustToolchain {
    $file = Join-Path $CodexRoot "codex-rs\rust-toolchain.toml"
    if (-not (Test-Path -LiteralPath $file)) { return "" }
    $match = Select-String -LiteralPath $file -Pattern '^\s*channel\s*=\s*"([^"]+)"' | Select-Object -First 1
    if (-not $match) { return "" }
    return $match.Matches[0].Groups[1].Value
}

# Returns the toolchain name to build Codex with ("" = use the default toolchain).
function Initialize-CodexRustToolchain {
    $channel = Get-CodexRustToolchain
    if (-not $channel) { return "" }
    if (-not (Get-Command "rustup.exe" -ErrorAction SilentlyContinue)) {
        Write-Host "[WARN] rustup not found, cannot select the toolchain specified by codex-rs\rust-toolchain.toml (Rust $channel), building with the default toolchain (compilation fails if the version is too old)" -ForegroundColor Yellow
        return ""
    }
    $installed = @(& rustup.exe toolchain list 2>$null | Where-Object { $_ -match "^$([regex]::Escape($channel))(-|\s|$)" })
    if ($installed.Count -eq 0) {
        Write-Host "    Installing the Rust toolchain needed by Codex: $channel (rustup toolchain install, minimal profile only) ..."
        Invoke-NativeWithNetworkRetry -Command "rustup.exe" -Arguments @("toolchain", "install", $channel, "--profile", "minimal") -FailureMessage "Rust toolchain $channel install failed"
    }
    return $channel
}

Write-Host "==> Build Codex app-server and relay"
# Windows 260-character limit: cargo's target directory (build\<crate>-<hash>\out\... is deeply nested, and cl.exe / link.exe / cmake do not support long paths)
# is put on a short path under the drive root (CARGO_TARGET_DIR), consistent with Codex's own Windows CI; cargo also fetches git dependencies through the git CLI
# (reusing the core.longpaths and network retry configuration), and the number of network retries is raised to cope with github.com jitter.
Write-Host "    codex target: $CodexTargetDir"
Write-Host "    relay target: $RelayTargetDir"
$savedCargoEnv = Save-EnvVars -Names @("CARGO_TARGET_DIR", "CARGO_NET_GIT_FETCH_WITH_CLI", "CARGO_NET_RETRY", "RUSTUP_TOOLCHAIN")
try {
    $env:CARGO_NET_GIT_FETCH_WITH_CLI = "true"
    if (-not $env:CARGO_NET_RETRY) { $env:CARGO_NET_RETRY = "10" }

    # Network-type errors (github.com connection reset / timeout, etc.) are retried automatically; the submodules of rusty_v8 total about 1GB, and the submodules already fetched are kept in ~/.cargo/git/db
    $env:CARGO_TARGET_DIR = $CodexTargetDir
    # An explicit RUSTUP_TOOLCHAIN set by the user wins over the toolchain pinned by Codex
    if (-not $env:RUSTUP_TOOLCHAIN) {
        $codexToolchain = Initialize-CodexRustToolchain
        if ($codexToolchain) {
            $env:RUSTUP_TOOLCHAIN = $codexToolchain
            Write-Host "    codex toolchain: $codexToolchain (codex-rs\rust-toolchain.toml)"
        }
    }
    Invoke-NativeWithNetworkRetry -Command "cargo.exe" -Arguments @("build", "--manifest-path", (Join-Path $CodexRoot "codex-rs\Cargo.toml"), "-p", "codex-app-server", "--release") -FailureMessage "Codex app-server build failed"

    # The relay has no toolchain file of its own: build it with the toolchain the user had selected before
    [Environment]::SetEnvironmentVariable("RUSTUP_TOOLCHAIN", $savedCargoEnv["RUSTUP_TOOLCHAIN"])
    $env:CARGO_TARGET_DIR = $RelayTargetDir
    Invoke-NativeWithNetworkRetry -Command "cargo.exe" -Arguments @("build", "--manifest-path", (Join-Path $RelayRoot "Cargo.toml"), "--release") -FailureMessage "Codex relay build failed"
} finally {
    Restore-EnvVars -Saved $savedCargoEnv
}
# cargo rewrites the committed Cargo.lock in the vendor submodules, and only after restoring it will the Harness workspace not be judged dirty by the next build
Restore-VendorCargoLocks -HarnessRoot $HarnessRoot

Write-Host "==> Build DeepSeek Harness runtime"
$previousCi = $env:CI
try {
    # The upstream postinstall only installs git hooks. CI=true skips that
    # developer-only step, which is incompatible with nested Git submodules.
    $env:CI = "true"
    Invoke-Checked "pnpm.cmd" @("--dir", $DeepSeekRoot, "install", "--frozen-lockfile", "--package-import-method", "copy") "DeepSeek Harness dependency install failed"

    # The incremental outputs of `tsc -b` (lib/ and *.tsbuildinfo, all gitignored) are not tied to the source revision. After the submodule
    # switches revision (upgrade, downgrade or branch switch), stale declaration files in lib/types make the aggregate programs type-check
    # the new tests against old types and report hundreds of bogus errors (e.g. "Property 'click' does not exist on type 'CuaApp'").
    # So when the revision differs from the last successful build (or is unknown), run the upstream `clean` first. This must happen after
    # `install` (clean.ts needs tsx / typescript) and before `build`. The stamp is removed before cleaning and only written after the
    # build succeeds, so a failed clean or build is retried with a clean on the next run.
    $DeepSeekRevision = (& git -C $DeepSeekRoot rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $DeepSeekRevision) { throw "Failed to read the DeepSeek Harness submodule revision" }
    $DeepSeekBuiltRevision = if (Test-Path -LiteralPath $DeepSeekBuildStamp) { (Get-Content -LiteralPath $DeepSeekBuildStamp -Raw).Trim() } else { "" }
    if ($DeepSeekBuiltRevision -ne $DeepSeekRevision) {
        $previousRevisionText = if ($DeepSeekBuiltRevision) { $DeepSeekBuiltRevision } else { "none recorded" }
        Write-Host "    DeepSeek Harness version changed ($previousRevisionText -> $DeepSeekRevision), cleaning the old incremental build cache" -ForegroundColor Yellow
        Remove-Item -LiteralPath $DeepSeekBuildStamp -Force -ErrorAction SilentlyContinue
        Invoke-Checked "pnpm.cmd" @("--dir", $DeepSeekRoot, "run", "clean") "DeepSeek Harness build cache cleanup failed"
    }

    Invoke-Checked "pnpm.cmd" @("--dir", $DeepSeekRoot, "run", "build") "DeepSeek Harness build failed"
    $DeepSeekRevision | Set-Content -LiteralPath $DeepSeekBuildStamp -Encoding ascii
    Invoke-Checked "pnpm.cmd" @(
        "--dir", $DeepSeekRoot,
        "--filter", "@deepseek-ai/dsh", "deploy", "--prod", "--legacy",
        "--config.allow-unused-patches=true", "--config.node-linker=hoisted",
        "--config.auto-install-peers=false", "--config.link-workspace-packages=true",
        $DeepSeekDeployRoot
    ) "DeepSeek Harness production runtime deployment failed"
} finally {
    if ($null -eq $previousCi) {
        Remove-Item Env:CI -ErrorAction SilentlyContinue
    } else {
        $env:CI = $previousCi
    }
}

foreach ($vendorPackage in (Get-ChildItem -Path (Join-Path $DeepSeekRoot "vendor") -Directory)) {
    $packageJsonPath = Join-Path $vendorPackage.FullName "package.json"
    if (-not (Test-Path $packageJsonPath)) { continue }
    $vendorPackageName = (Get-Content $packageJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json).name
    if ($vendorPackageName -notlike "@deepseek-ai/*") { continue }
    $targetRelativePath = $vendorPackageName.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
    $target = Join-Path (Join-Path $DeepSeekDeployRoot "node_modules") $targetRelativePath
    Remove-PathLongAware -Path $target
    Copy-DirectoryContents $vendorPackage.FullName $target -ExcludeNodeModules
}
$DeepSeekCli = Join-Path $DeepSeekRoot "apps\cli"
$TargetCli = Join-Path $DeepSeekDeployRoot "node_modules\@deepseek-ai\dsh"
Remove-PathLongAware -Path $TargetCli
Copy-DirectoryContents (Join-Path $DeepSeekCli "lib") (Join-Path $TargetCli "lib")
Copy-Item (Join-Path $DeepSeekCli "package.json") (Join-Path $TargetCli "package.json") -Force
$cliPackage = Get-Content (Join-Path $DeepSeekCli "package.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$productionDependencies = @{}
foreach ($dependencyGroup in @($cliPackage.dependencies, $cliPackage.optionalDependencies)) {
    if ($dependencyGroup) {
        foreach ($dependencyName in $dependencyGroup.PSObject.Properties.Name) {
            $productionDependencies[$dependencyName] = $true
        }
    }
}
foreach ($dependencyName in $cliPackage.devDependencies.PSObject.Properties.Name) {
    if ($productionDependencies.ContainsKey($dependencyName)) { continue }
    $relativeDependencyPath = $dependencyName.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
    $dependencyPath = Join-Path (Join-Path $DeepSeekDeployRoot "node_modules") $relativeDependencyPath
    $dependencyItem = Get-Item -LiteralPath $dependencyPath -Force -ErrorAction SilentlyContinue
    if ($dependencyItem -and ($dependencyItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        Remove-PathLongAware -Path $dependencyPath
    }
}
Invoke-Checked $BundledNode @(
    (Join-Path $ProjectDir "scripts\materialize_harness_node_runtime.mjs"),
    $DeepSeekRoot,
    $DeepSeekDeployRoot,
    (Join-Path $HarnessRoot "tool\materialize_node_runtime.mjs")
) "DeepSeek runtime dependency materialization failed"
Remove-Item (Join-Path $DeepSeekDeployRoot "node_modules\.modules.yaml") -Force -ErrorAction SilentlyContinue
$NodePtyRoot = Join-Path $DeepSeekDeployRoot "node_modules\node-pty"
if (Test-Path $NodePtyRoot) {
    $NodePtyPrebuilds = Join-Path $NodePtyRoot "prebuilds"
    $ExpectedNodePtyPrebuild = Join-Path $NodePtyPrebuilds "win32-x64"
    if (-not (Test-Path $ExpectedNodePtyPrebuild)) { throw "DeepSeek node-pty has no prebuilt Windows x64 runtime" }
    Get-ChildItem $NodePtyPrebuilds -Directory | Where-Object { $_.Name -ne "win32-x64" } | ForEach-Object { Remove-PathLongAware -Path $_.FullName }
}

$dshHome = Join-Path $BuildRoot "dsh-home"
Remove-PathLongAware -Path $dshHome
New-Item -ItemType Directory -Path $dshHome -Force | Out-Null
$oldDshHome = $env:DSH_HOME
$env:DSH_HOME = $dshHome
try {
    Invoke-Checked $BundledNode @((Join-Path $DeepSeekDeployRoot "lib\bin.js"), "--help") "DeepSeek runtime self-check failed"
} finally {
    if ($null -eq $oldDshHome) { Remove-Item Env:DSH_HOME -ErrorAction SilentlyContinue } else { $env:DSH_HOME = $oldDshHome }
    Remove-DirectoryBestEffort $dshHome
}

Remove-PathLongAware -Path $StagingPlatform
$StageBundle = Join-Path $StagingPlatform "bundle"
New-Item -ItemType Directory -Path $StageBundle -Force | Out-Null
Copy-DirectoryContents $BuiltServerBundle $StageBundle
Copy-DirectoryContents (Join-Path $WebRoot "dist") (Join-Path $StageBundle "ui")
$CodexTarget = Join-Path $StageBundle "vendor\codex\codex-rs\target\release"
$RelayTarget = Join-Path $StageBundle "vendor\codex-relay\target\release"
New-Item -ItemType Directory -Path $CodexTarget, $RelayTarget -Force | Out-Null
# The internal bundle layout stays vendor\codex\codex-rs\target\release (looked up by this path at runtime); only the build artifacts are now taken from the short-path target directory
Copy-Item (Join-Path $CodexTargetDir "release\codex-app-server.exe") (Join-Path $CodexTarget "codex-app-server.exe") -Force
Copy-Item (Join-Path $RelayTargetDir "release\codex-relay.exe") (Join-Path $RelayTarget "codex-relay.exe") -Force
Copy-DirectoryContents $DeepSeekDeployRoot (Join-Path $StageBundle "vendor\deepseek-harness")
Copy-Item $BundledNode (Join-Path $StageBundle "node.exe") -Force
Copy-Item (Join-Path $NodeExtractRoot "LICENSE") (Join-Path $StageBundle "node-LICENSE") -Force
$HarnessRevision = (& git -C $HarnessRoot rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0) { throw "Failed to read the Harness submodule revision" }
# Do not fake the revision: when the workspace is not clean (reached here only when HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1) mark it explicitly
if ($HarnessDirtyLocalBuild) { $HarnessRevision = "$HarnessRevision-dirty-local" }
$HarnessRevision | Set-Content (Join-Path $StagingPlatform "source-revision") -Encoding ascii
"remote-harness-v3" | Set-Content (Join-Path $StagingPlatform "contract-version") -Encoding ascii

foreach ($required in @(
    (Join-Path $StageBundle "bin\server.exe"),
    (Join-Path $StageBundle "lib"),
    (Join-Path $StageBundle "ui\index.html"),
    (Join-Path $StageBundle "node.exe"),
    (Join-Path $StageBundle "vendor\codex\codex-rs\target\release\codex-app-server.exe"),
    (Join-Path $StageBundle "vendor\codex-relay\target\release\codex-relay.exe"),
    (Join-Path $StageBundle "vendor\deepseek-harness\lib\bin.js"),
    (Join-Path $StageBundle "vendor\deepseek-harness\node_modules")
)) {
    if (-not (Test-Path $required)) { throw "Harness bundle is missing a required artifact: $required" }
}

New-Item -ItemType Directory -Path $AssetsHarnessRoot -Force | Out-Null
$BackupPlatform = "$PlatformRoot.backup.$PID"
Remove-DirectoryBestEffort $BackupPlatform
if (Test-Path $PlatformRoot) { Move-Item $PlatformRoot $BackupPlatform }
try {
    Move-Item $StagingPlatform $PlatformRoot
} catch {
    Remove-PathLongAware -Path $PlatformRoot
    if (Test-Path $BackupPlatform) { Move-Item $BackupPlatform $PlatformRoot }
    throw
}
# The new bundle is already in place and cleaning up the old backup is only the wrap-up: a failure (such as antivirus/indexing service briefly holding files) only warns, and cannot roll back the replacement that already succeeded
Remove-DirectoryBestEffort $BackupPlatform

Write-Host "HarnessKit bundle staged: $(Join-Path $PlatformRoot 'bundle')" -ForegroundColor Green
