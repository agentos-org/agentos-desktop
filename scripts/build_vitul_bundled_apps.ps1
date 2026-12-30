# build_vitul_bundled_apps.ps1
# Build the built-in Vitul apps (agentos-chat, cory-text, fenn-files, agentos-pet) for Windows x64.
#
# lib\assets_build.ps1 calls this script for the built-in Vitul apps. The process is:
#   toolchain checks -> pinned pnpm (or `npm ci`) -> `vitul build --no-bundle` ->
#   launcher icon (cory-text, fenn-files: `vitul icon app-icon.png --png 512` -> <OutputDir>\<app-id>\icon.png) ->
#   collect the exe, DLLs and resources -> write the package.json version into app.json.
# The source is NOT pulled here (the caller already did that). It is resolved with lib\src_layout.ps1: the git submodule when it is
# initialised, otherwise the sibling directory ..\<name> (override with $env:AGENTOS_SRC_MODE = auto|submodule|sibling).
#
# Usage: powershell -ExecutionPolicy Bypass -File scripts\build_vitul_bundled_apps.ps1 [-Apps id1,id2,...|all] [-OutputDir <dir>]
#       Available app ids: agentos-chat, cory-text, fenn-files, agentos-pet
#       Note: "agentos-pet" is built with npm (package-lock.json); the other projects use pnpm.
#
# Build artifacts are output to <OutputDir>\<app-id>\windows-x64\ (default assets\bin\bundled_apps),
# with the same structure as assets\bin\bundled_apps\.

param(
    # Use string[]: in PowerShell the comma is the array operator, so `-Apps a,b` binds to two elements rather than a single string containing a comma
    [string[]]$Apps = @(),
    # Output directory of the build artifacts (default: assets\bin\bundled_apps)
    [string]$OutputDir = "",
    [switch]$Help
)

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
chcp 65001 | Out-Null

$ErrorActionPreference = "Continue"

# Rust/cargo: make sure ~/.cargo/bin is on PATH
$cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
if ((Test-Path $cargoBin) -and ($env:PATH -notlike "*$cargoBin*")) {
    $env:PATH = "$cargoBin;$env:PATH"
}

# ============================================================================
# Global variables
# ============================================================================
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
$ParentDir = Split-Path -Parent $ProjectDir

# Source layout helpers: Resolve-SrcDir picks the git submodule (apps\ or packages\) when it is initialised
# and falls back to the sibling directory ..\<name>. Override with $env:AGENTOS_SRC_MODE = auto|submodule|sibling.
. (Join-Path $ScriptDir "lib\src_layout.ps1")
$AssetsBin = Join-Path $ProjectDir "assets\bin"
if (-not $OutputDir) { $OutputDir = Join-Path $AssetsBin "bundled_apps" }
$Platform = "windows-x64"
$SupportedApps = @("agentos-chat", "cory-text", "fenn-files", "agentos-pet")

# ============================================================================
# Help
# ============================================================================
if ($Help) {
    Write-Host "Usage: build_vitul_bundled_apps.ps1 [options]"
    Write-Host "  -Apps <id1,id2,...|all> Bundled Vitul apps to build (comma-separated; may also be written as -Apps id1 -Apps id2; builds nothing if omitted)"
    Write-Host "                         Pass 'all' to build everything"
    Write-Host "                         Available ids: $($SupportedApps -join ',')"
    Write-Host "                         agentos-pet is built with npm (package-lock.json), the rest with pnpm"
    Write-Host "  -OutputDir <dir>       Build output directory (default assets\bin\bundled_apps)"
    Write-Host "  -Help                  Show help"
    Write-Host ""
    Write-Host "Source directory: prefers the initialized git submodule, otherwise falls back to the sibling directory (`$env:AGENTOS_SRC_MODE = auto|submodule|sibling)"
    Write-Host "Build output goes to: <OutputDir>\<app-id>\$Platform\"
    exit 0
}

$BuildAppList = @()
foreach ($segment in $Apps) {
    if ([string]::IsNullOrWhiteSpace($segment)) { continue }
    $BuildAppList += $segment -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

# Expand "all" to all supported apps
if ($BuildAppList -contains "all") {
    $BuildAppList = $SupportedApps
}

# ============================================================================
# Utility functions
# ============================================================================
function Log-Info    { param([string]$Msg) Write-Host "[INFO] $Msg" -ForegroundColor Blue }
function Log-Warn    { param([string]$Msg) Write-Host "[WARN] $Msg" -ForegroundColor Yellow }
function Log-Error   { param([string]$Msg) Write-Host "[ERROR] $Msg" -ForegroundColor Red }
function Log-Success { param([string]$Msg) Write-Host "[OK] $Msg" -ForegroundColor Green }

function Log-Step {
    param([string]$Msg)
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "  $Msg" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host ""
}

# Get-AppMapping: SrcDirName is the source directory name, AppName is the output app name, ExeName is the Cargo binary that Vitul builds
function Get-AppMapping {
    param([string]$AppId)
    switch ($AppId) {
        "agentos-chat" { return @{ SrcDirName = "agentos-chat"; AppName = "Chat";        ExeName = "agentos-chat" } }
        "cory-text"   { return @{ SrcDirName = "cory-text";   AppName = "Cory";         ExeName = "cory-text" } }
        "fenn-files"  { return @{ SrcDirName = "fenn-files";  AppName = "Fenn";         ExeName = "fenn-files" } }
        "agentos-pet" { return @{ SrcDirName = "agentos-pet"; AppName = "AgentOS Pet";  ExeName = "agentos-pet" } }
        default       { return $null }
    }
}

# Get-AppIconSource: the source icon (relative to the app source directory) that the launcher icon <OutputDir>\<app-id>\icon.png is
# generated from at build time; an empty string for apps that keep a hand-maintained icon.png.
# Only pnpm projects are listed here: New-BundledAppIcon runs `pnpm.cmd vitul icon`.
function Get-AppIconSource {
    param([string]$AppId)
    switch ($AppId) {
        "cory-text"  { return "app-icon.png" }
        "fenn-files" { return "app-icon.png" }
        default      { return "" }
    }
}

function Init-AppOutputDir {
    param(
        [string]$AppId,
        [string]$AppName
    )

    $appOutput = Join-Path $OutputDir $AppId
    if (-not (Test-Path $appOutput)) { New-Item -ItemType Directory -Path $appOutput -Force | Out-Null }

    $dstJson = Join-Path $appOutput "app.json"
    if (-not (Test-Path $dstJson)) {
        $initJson = @{
            id = $AppId
            name = $AppName
            version = "0.0.0"
            platforms = @{}
        }
        $initJson | ConvertTo-Json -Depth 10 | Set-Content $dstJson -Encoding UTF8
        Log-Info "  Created app.json: $dstJson"
    }
}

# ============================================================================
# Shared pre-check helper functions for Vitul projects
# ============================================================================

# Get-JsonField: read a nested field (e.g. engines.node) from a JSON file; return an empty string if it does not exist
function Get-JsonField {
    param(
        [string]$JsonPath,
        [string[]]$Path
    )
    if (-not (Test-Path $JsonPath)) { return "" }
    try {
        $value = Get-Content $JsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($key in $Path) {
            if ($null -eq $value) { return "" }
            $value = $value.$key
        }
        if ($null -eq $value) { return "" }
        return [string]$value
    } catch {
        return ""
    }
}

# ConvertTo-VersionParts: parse "v22.22.0" / "1.98.0-nightly" into three integers [major, minor, patch]
function ConvertTo-VersionParts {
    param([string]$Text)
    $clean = ($Text.Trim() -replace '^[vV]', '')
    $nums = @()
    foreach ($part in ($clean -split '\.')) {
        if ($part -match '^(\d+)') { $nums += [int]$Matches[1] } else { $nums += 0 }
    }
    while ($nums.Count -lt 3) { $nums += 0 }
    return , @($nums[0], $nums[1], $nums[2])
}

# Test-VersionAtLeast: return $true if the actual version >= the minimum version
function Test-VersionAtLeast {
    param(
        [string]$Actual,
        [string]$Required
    )
    $a = ConvertTo-VersionParts -Text $Actual
    $r = ConvertTo-VersionParts -Text $Required
    for ($i = 0; $i -lt 3; $i++) {
        if ($a[$i] -gt $r[$i]) { return $true }
        if ($a[$i] -lt $r[$i]) { return $false }
    }
    return $true
}

# Test-VitulToolchain: validate Node.js / Rust against the development requirements, and make sure the Rust target is installed
#   Node.js >= package.json engines.node (default 22.13.0); Rust >= 1.88.0; a missing target is installed automatically when rustup is available
function Test-VitulToolchain {
    param(
        [string]$Label,
        [string]$SrcDir,
        [string]$RustTarget
    )

    $minNode = Get-JsonField -JsonPath (Join-Path $SrcDir "package.json") -Path @("engines", "node")
    $minNode = ($minNode -replace '^>=\s*', '') -replace '^[vV]', ''
    if (-not $minNode) { $minNode = "22.13.0" }
    $minRust = "1.88.0"

    if (-not (Get-Command "node" -ErrorAction SilentlyContinue)) {
        throw "$Label build requires Node.js >= $minNode, but node was not found"
    }
    $nodeVersion = ("$(& node -v)").Trim()
    if (-not (Test-VersionAtLeast -Actual $nodeVersion -Required $minNode)) {
        throw "$Label build requires Node.js >= $minNode, current is $nodeVersion"
    }

    if (-not (Get-Command "rustc" -ErrorAction SilentlyContinue) -or -not (Get-Command "cargo" -ErrorAction SilentlyContinue)) {
        throw "$Label build requires Rust >= $minRust, but rustc/cargo was not found"
    }
    $rustcOut = ("$(& rustc --version)").Trim()
    $rustVersion = ""
    if ($rustcOut -match '^rustc\s+(\S+)') { $rustVersion = $Matches[1] }
    if (-not $rustVersion -or -not (Test-VersionAtLeast -Actual $rustVersion -Required $minRust)) {
        throw "$Label build requires Rust >= $minRust, current is $rustcOut"
    }

    $targetLibDir = ""
    try { $targetLibDir = ("$(& rustc --print target-libdir --target $RustTarget 2>$null)").Trim() } catch { $targetLibDir = "" }
    if (-not $targetLibDir -or -not (Test-Path $targetLibDir)) {
        if (-not (Get-Command "rustup" -ErrorAction SilentlyContinue)) {
            throw "Rust target $RustTarget is not installed and rustup was not found, please install the target manually"
        }
        Log-Warn "  Rust target $RustTarget is not installed, running rustup target add..."
        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        & rustup target add $RustTarget 2>&1 | ForEach-Object { Write-Host "    $_" }
        $rustupExit = $LASTEXITCODE
        $ErrorActionPreference = $prevEAP
        if ($rustupExit -ne 0) { throw "rustup target add $RustTarget failed" }
    }

    Log-Info "  Toolchain check passed: node $nodeVersion, rustc $rustVersion, target $RustTarget"
}

# Get-PnpmVersion: run `<PnpmCommand> -v` in the given directory; return an empty string when unavailable (e.g. corepack cannot start)
#   PnpmCommand defaults to "pnpm". After pnpm 12 is installed via npm, PowerShell resolves to pnpm.ps1, which invokes the extensionless
#   pnpm\pnpm; PowerShell cannot execute extensionless files, which shows up as exit code 0 with no output (version read as empty, install silently not run);
#   in that case "pnpm.cmd" should be passed explicitly (the cmd shim executes properly).
function Get-PnpmVersion {
    param(
        [string]$SrcDir,
        [string]$PnpmCommand = "pnpm"
    )
    if (-not (Get-Command $PnpmCommand -ErrorAction SilentlyContinue)) { return "" }
    Push-Location $SrcDir
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & $PnpmCommand -v 2>$null
        if ($LASTEXITCODE -ne 0) { return "" }
        $line = ("$($out | Select-Object -Last 1)").Trim()
        if ($line -match '^\d+\.\d+\.\d+') { return $line }
        return ""
    } catch {
        return ""
    } finally {
        $ErrorActionPreference = $prevEAP
        Pop-Location
    }
}

# Ensure-ProjectPnpm: make sure `pnpm -v` inside the source directory matches the packageManager (pnpm@x.y.z) in package.json
#   Some projects pin a pnpm version whose corepack shim cannot start (the pnpm 12 extracted by corepack 0.34.x only has bin/pnpm.mjs,
#   and cannot find the bin/pnpm.cjs required by the corepack metadata, so the pnpm shim on PATH fails directly with MODULE_NOT_FOUND).
#   Approach: do not rely on corepack; use npm to install the corresponding pnpm version (including native binaries) to
#   %LOCALAPPDATA%\agentos-desktop\pnpm\<version>, and prepend its .bin to the current process PATH (without modifying the global installation).
#   The caller is responsible for restoring $env:PATH after use, to avoid affecting the builds of other apps.
function Ensure-ProjectPnpm {
    param(
        [string]$SrcDir,
        [string]$PnpmCommand = "pnpm"
    )

    $requiredVersion = ""
    $pmSpec = Get-JsonField -JsonPath (Join-Path $SrcDir "package.json") -Path @("packageManager")
    if ($pmSpec -match '^pnpm@([^+]+)') { $requiredVersion = $Matches[1] }

    $currentVersion = Get-PnpmVersion -SrcDir $SrcDir -PnpmCommand $PnpmCommand

    if (-not $requiredVersion) {
        if ($currentVersion) {
            Log-Info "  pnpm $currentVersion (package.json does not pin a pnpm version)"
            return
        }
        throw "No usable pnpm found"
    }

    if ($currentVersion -eq $requiredVersion) {
        Log-Info "  pnpm $currentVersion (matches packageManager)"
        return
    }

    if ($currentVersion) {
        Log-Warn "  Current pnpm $currentVersion does not match the $requiredVersion required by packageManager, using a standalone pnpm@$requiredVersion instead"
    } else {
        Log-Warn "  Current pnpm is unavailable in $(Split-Path -Leaf $SrcDir) (common cause: corepack cannot start pnpm@$requiredVersion), using a standalone pnpm@$requiredVersion"
    }

    if (-not (Get-Command "npm.cmd" -ErrorAction SilentlyContinue)) {
        throw "npm not found, cannot install pnpm@$requiredVersion"
    }

    $toolsRoot = if ($env:AGENTOS_BUILD_TOOLS_DIR) { $env:AGENTOS_BUILD_TOOLS_DIR } else { Join-Path $env:LOCALAPPDATA "agentos-desktop" }
    $toolsDir = Join-Path $toolsRoot "pnpm\$requiredVersion"
    $toolsBin = Join-Path $toolsDir "node_modules\.bin"
    $toolsPnpm = Join-Path $toolsBin "pnpm.cmd"

    $needInstall = -not (Test-Path $toolsPnpm)
    if (-not $needInstall) {
        $cachedVersion = ""
        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try { $cachedVersion = ("$(& $toolsPnpm -v 2>$null | Select-Object -Last 1)").Trim() } catch { $cachedVersion = "" }
        $ErrorActionPreference = $prevEAP
        $needInstall = ($cachedVersion -ne $requiredVersion)
    }

    if ($needInstall) {
        if (Test-Path $toolsDir) { Remove-Item -LiteralPath $toolsDir -Recurse -Force }
        New-Item -ItemType Directory -Path $toolsDir -Force | Out-Null
        Log-Info "  npm install pnpm@$requiredVersion -> $toolsDir"
        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        & npm.cmd install --prefix $toolsDir "pnpm@$requiredVersion" --no-audit --no-fund --loglevel=error 2>&1 | ForEach-Object { Write-Host "    $_" }
        $installExit = $LASTEXITCODE
        $ErrorActionPreference = $prevEAP
        if ($installExit -ne 0) { throw "npm install pnpm@$requiredVersion failed" }
    }

    $env:PATH = "$toolsBin;$env:PATH"
    $currentVersion = Get-PnpmVersion -SrcDir $SrcDir -PnpmCommand $PnpmCommand
    if ($currentVersion -ne $requiredVersion) {
        $shownVersion = if ($currentVersion) { $currentVersion } else { "unavailable" }
        throw "pnpm version still does not match: expected $requiredVersion, actual $shownVersion"
    }
    Log-Success "  Enabled pnpm $currentVersion ($toolsBin)"
}

# New-BundledAppIcon: write the launcher icon of a bundled app (assets\bin\bundled_apps\<id>\icon.png: what Desktop shows in its launcher)
# from the app's source icon on every build (the way the macOS Harness build does), instead of relying on a hand-copied file that goes
# stale when the app icon changes. `vitul icon --png 512` renders into a temporary directory, so the tracked src-vitul\icons of the app checkout
# are never rewritten. Run it after the dependencies are installed and while `pnpm.cmd` is the project's pinned version
# (see Invoke-VitulDesktopBuild); the working directory must be the app source directory.
# Throws on failure (Build-VitulBundledApp reports it and returns $false).
function New-BundledAppIcon {
    param(
        [string]$AppId,
        [string]$SrcDir,
        [string]$Destination
    )

    $iconName = Get-AppIconSource -AppId $AppId
    $iconSource = if ($iconName) { Join-Path $SrcDir $iconName } else { "" }
    if (-not $iconSource -or -not (Test-Path -LiteralPath $iconSource)) {
        throw "$AppId source icon does not exist: ${iconSource}, cannot generate icon.png for bundled_apps"
    }

    $iconDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agentos-app-icon-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $iconDir -Force | Out-Null
    try {
        Log-Info "  pnpm vitul icon $iconName --png 512 (generating the launcher icon)..."
        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        pnpm.cmd vitul icon $iconSource --output $iconDir --png 512 2>&1 | ForEach-Object { Write-Host "    $_" }
        $iconExit = $LASTEXITCODE
        $ErrorActionPreference = $prevEAP
        if ($iconExit -ne 0) { throw "pnpm vitul icon failed" }

        $generated = Join-Path $iconDir "512x512.png"
        if (-not (Test-Path -LiteralPath $generated) -or (Get-Item -LiteralPath $generated).Length -eq 0) {
            throw "vitul icon did not produce 512x512.png"
        }

        $destDir = Split-Path -Parent $Destination
        if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        Copy-Item -LiteralPath $generated -Destination $Destination -Force
        Log-Success "  Generated launcher icon: $Destination"
    } finally {
        Remove-Item -LiteralPath $iconDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ============================================================================
# Invoke-VitulDesktopBuild: build a plain Vitul desktop app (no sidecar) for Windows x64
# ============================================================================
# agentos-chat / cory-text / fenn-files (migrated from Flutter) share one layout; agentos-pet uses the same layout, but it is an npm project:
# `npm ci` and `npm run vitul -- build` replace the pnpm commands when only package-lock.json exists:
#   - package.json exposes `pnpm vitul` (scripts/vitul.mjs in cory-text / fenn-files / agentos-pet, the plain `vitul` CLI in agentos-chat); the wrapper only
#     pins TAURI_APP_PATH=src-vitul and never bumps the version, so it is safe to call directly,
#   - the backend (fenn-core / vitul-backend) is a Rust crate linked into the app process, so there is no sidecar to bundle,
#   - `pnpm vitul build --no-bundle` only produces the exe (no NSIS installer); Build-VitulBundledApp then copies the exe, DLLs and resources.
# cory-text and fenn-files are Cargo workspaces rooted at the project directory (artifacts in target\release\), agentos-chat and agentos-pet are
# standalone crates (artifacts in src-vitul\target\release\); Build-VitulBundledApp searches both.
# When -IconDest is given, the launcher icon of the app is also generated into that file after the build succeeded, see New-BundledAppIcon:
# it needs the pnpm pinned here, which is why it runs inside this function.
# Any exception thrown here is caught by Build-VitulBundledApp, which reports the failure and returns $false.
function Invoke-VitulDesktopBuild {
    param(
        [string]$AppId,
        [string]$SrcDir,
        [string]$IconDest = ""
    )

    if (-not (Test-Path (Join-Path $SrcDir "vitul.conf.json"))) {
        throw "$AppId is not a Vitul project (missing $SrcDir\vitul.conf.json), make sure you have pulled the latest code that includes the Vitul migration"
    }

    $appCfg = Get-AppMapping -AppId $AppId
    $exeName = if ($appCfg -and $appCfg.ExeName) { $appCfg.ExeName } else { $AppId }

    # Package manager: agentos-pet only ships package-lock.json (npm); every other Vitul project has pnpm-lock.yaml (pnpm)
    $usesNpm = (-not (Test-Path (Join-Path $SrcDir "pnpm-lock.yaml"))) -and (Test-Path (Join-Path $SrcDir "package-lock.json"))

    # The pnpm modification to PATH only takes effect during this app's build
    $savedPath = $env:PATH
    Push-Location $SrcDir
    try {
        Test-VitulToolchain -Label $AppId -SrcDir $SrcDir -RustTarget "x86_64-pc-windows-msvc"

        if ($usesNpm) {
            # `npm ci` installs strictly from package-lock.json (the npm counterpart of `pnpm install --frozen-lockfile`) and recreates node_modules.
            # Explicitly use npm.cmd, like pnpm.cmd below: the npm.ps1 shim is not guaranteed to be executable from every PowerShell host.
            Log-Info "  npm ci..."
            $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
            npm.cmd ci --no-audit --no-fund 2>&1 | ForEach-Object { Write-Host "    $_" }
            $installExit = $LASTEXITCODE
            $ErrorActionPreference = $prevEAP
            if ($installExit -ne 0) { throw "npm ci failed" }
        } else {
            # Explicitly use pnpm.cmd: the pnpm.ps1 of an npm-installed pnpm 12 cannot be executed by PowerShell (exit code 0 with no output, install is silently skipped)
            Ensure-ProjectPnpm -SrcDir $SrcDir -PnpmCommand "pnpm.cmd"

            # pnpm 11+ hard-fails with ERR_PNPM_IGNORED_BUILDS on unapproved build scripts, so approve them on the command line, but not when the
            # project already declares build permissions (cory-text has allowBuilds in pnpm-workspace.yaml): stacking both reports
            # ERR_PNPM_CONFIG_CONFLICT_BUILT_DEPENDENCIES and makes the install fail.
            $installArgs = @("install", "--frozen-lockfile")
            $workspaceYaml = Join-Path $SrcDir "pnpm-workspace.yaml"
            $declaresBuilds = (Test-Path $workspaceYaml) -and (Select-String -Path $workspaceYaml -Pattern '^(allowBuilds|onlyBuiltDependencies|neverBuiltDependencies):' -Quiet)
            if (-not $declaresBuilds) { $installArgs += "--dangerously-allow-all-builds" }

            Log-Info "  pnpm $($installArgs -join ' ')..."
            $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
            pnpm.cmd @installArgs 2>&1 | ForEach-Object { Write-Host "    $_" }
            $installExit = $LASTEXITCODE
            $ErrorActionPreference = $prevEAP
            if ($installExit -ne 0) { throw "pnpm install failed" }
        }

        # Record the package.json version before the build: it is both the version written into app.json and what is used after the build to assert the version was not changed
        $versionBefore = Get-JsonField -JsonPath (Join-Path $SrcDir "package.json") -Path @("version")
        if (-not $versionBefore) { throw "Cannot read the version of $AppId from package.json" }
        Log-Info "  $AppId version taken from package.json: ${versionBefore} (packaging does not modify the version)"

        # Delete the old exe first, so a leftover in target cannot mask a build failure and the collection logic is guaranteed to pick up this build's exe.
        foreach ($releaseSub in @("target\release", "src-vitul\target\release")) {
            $stalePath = Join-Path $SrcDir "$releaseSub\$exeName.exe"
            if (Test-Path $stalePath) { Remove-Item -LiteralPath $stalePath -Force -ErrorAction SilentlyContinue }
        }

        if ($usesNpm) {
            # npm needs `--` to forward the arguments to the `vitul` script (scripts/vitul.mjs)
            Log-Info "  npm run vitul -- build --no-bundle (Tauri 2 + Rust + Vite)..."
            $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
            npm.cmd run vitul -- build --no-bundle 2>&1 | ForEach-Object { Write-Host "    $_" }
            $buildExit = $LASTEXITCODE
            $ErrorActionPreference = $prevEAP
            if ($buildExit -ne 0) { throw "npm run vitul build failed" }
        } else {
            Log-Info "  pnpm vitul build --no-bundle (Tauri 2 + Rust + Vite)..."
            $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
            pnpm.cmd vitul build --no-bundle 2>&1 | ForEach-Object { Write-Host "    $_" }
            $buildExit = $LASTEXITCODE
            $ErrorActionPreference = $prevEAP
            if ($buildExit -ne 0) { throw "pnpm vitul build failed" }
        }

        # Assertion: packaging did not change the version in package.json
        $versionAfter = Get-JsonField -JsonPath (Join-Path $SrcDir "package.json") -Path @("version")
        if ($versionAfter -ne $versionBefore) {
            throw "package.json version changed during packaging: ${versionBefore} -> ${versionAfter}, packaging must not modify the version"
        }

        # Launcher icon (bundled_apps\<id>\icon.png), written only after the build and its checks passed
        if ($IconDest) {
            New-BundledAppIcon -AppId $AppId -SrcDir $SrcDir -Destination $IconDest
        }
    } finally {
        Pop-Location
        $env:PATH = $savedPath
    }
}

# ============================================================================
# Build-VitulBundledApp: build one Vitul app and copy it to <OutputDir>\<app-id>\windows-x64\<AppName>\<AppName>.exe
# ============================================================================
function Build-VitulBundledApp {
    param(
        [string]$AppId,
        [string]$SrcDir,
        [string]$AppName
    )

    $bundledDir = Join-Path $OutputDir $AppId
    $targetDir = Join-Path $bundledDir $Platform

    if (-not (Test-Path $SrcDir)) {
        Log-Error "bundled_app source directory does not exist: $SrcDir ($AppId)"
        return $false
    }

    Log-Info "Building Vitul bundled_app: $AppId"

    Init-AppOutputDir -AppId $AppId -AppName $AppName

    # tauri-cli 2.x only accepts true/false when reading CI environment variables; normalize non-standard values
    if ($env:CI -and $env:CI -ne "true" -and $env:CI -ne "false") {
        $env:CI = "true"
    }

    # Windows CI: parallel rustc easily triggers STATUS_HEAP_CORRUPTION / STATUS_ACCESS_VIOLATION,
    # force serial compilation and disable incremental builds, to prevent half-finished targets from polluting later builds.
    $prevCargoJobs = $env:CARGO_BUILD_JOBS
    $prevCargoInc = $env:CARGO_INCREMENTAL
    $env:CARGO_BUILD_JOBS = "1"
    $env:CARGO_INCREMENTAL = "0"
    Log-Info "  Cargo stability settings: CARGO_BUILD_JOBS=1, CARGO_INCREMENTAL=0"

    Push-Location $SrcDir
    try {
        # The exe is Cargo's <ExeName>.exe, which the collection logic below renames to $AppName.exe (e.g. Cory.exe)
        # Apps with a source icon also get their launcher icon (<OutputDir>\<app-id>\icon.png) regenerated by this build
        $iconDest = ""
        if (Get-AppIconSource -AppId $AppId) { $iconDest = Join-Path $bundledDir "icon.png" }
        Invoke-VitulDesktopBuild -AppId $AppId -SrcDir $SrcDir -IconDest $iconDest

        $version = ""
        $pkgJsonPath = Join-Path $SrcDir "package.json"
        if (Test-Path $pkgJsonPath) {
            try {
                $pkgJson = Get-Content $pkgJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $version = $pkgJson.version
            } catch {
                Log-Warn "  Failed to read the package.json version"
            }
        }

        $buildExe = $null
        $releaseDir = $null
        $appCfg = Get-AppMapping -AppId $AppId
        $exeBaseName = if ($appCfg -and $appCfg.ExeName) { $appCfg.ExeName } else { $AppName }
        $exeCandidates = @($exeBaseName)
        if ($exeBaseName -ne $AppName) { $exeCandidates += $AppName }
        if ($AppId -ne $exeBaseName -and $AppId -ne $AppName) { $exeCandidates += $AppId }
        foreach ($candidate in $exeCandidates) {
            $rootExe = Join-Path $SrcDir "target\release\$candidate.exe"
            $srcVitulExe = Join-Path $SrcDir "src-vitul\target\release\$candidate.exe"
            if (Test-Path $rootExe) {
                $buildExe = $rootExe
                $releaseDir = Join-Path $SrcDir "target\release"
                break
            } elseif (Test-Path $srcVitulExe) {
                $buildExe = $srcVitulExe
                $releaseDir = Join-Path $SrcDir "src-vitul\target\release"
                break
            }
        }

        if (-not $buildExe -or -not (Test-Path $buildExe)) {
            throw "Build output does not exist: $($exeCandidates -join ', ').exe (searched: target\release and src-vitul\target\release)"
        }

        if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }

        $appTargetDir = Join-Path $targetDir $AppName
        if (Test-Path $appTargetDir) { Remove-Item -Path $appTargetDir -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Path $appTargetDir -Force | Out-Null

        $targetExePath = Join-Path $appTargetDir "$AppName.exe"
        Copy-Item -Path $buildExe -Destination $targetExePath -Force
        Get-ChildItem -Path $releaseDir -File -Filter "*.dll" -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -Path $_.FullName -Destination $appTargetDir -Force
        }
        # Tauri 2 resource_dir() returns the exe's directory on Windows,
        # so the content under resources/ is copied directly to appTargetDir (the resources/ subdirectory is not kept).
        $releaseResDir = Join-Path $releaseDir "resources"
        if (Test-Path $releaseResDir) {
            Get-ChildItem -Path $releaseResDir | ForEach-Object {
                Copy-Item -Path $_.FullName -Destination $appTargetDir -Recurse -Force
            }
            Log-Info "  Copied resources contents next to the exe"
        }
        # Copy the binaries subdirectory under the release directory (Tauri bundled binaries)
        $releaseBinDir = Join-Path $releaseDir "binaries"
        if (Test-Path $releaseBinDir) {
            Copy-Item -Path $releaseBinDir -Destination (Join-Path $appTargetDir "binaries") -Recurse -Force
            Log-Info "  Copied binaries directory"
        }
        # Copy the dist subdirectory under the release directory (frontend resources mapped by the Tauri resources config)
        $releaseDistDir = Join-Path $releaseDir "dist"
        if (Test-Path $releaseDistDir) {
            Copy-Item -Path $releaseDistDir -Destination (Join-Path $appTargetDir "dist") -Recurse -Force
            Log-Info "  Copied dist directory"
        }
        Log-Success "  Copied to: $appTargetDir"

        $appJsonPath = Join-Path $bundledDir "app.json"
        if ($version -and (Test-Path $appJsonPath)) {
            Log-Info "  Updating app.json version -> $version"
            try {
                $jsonContent = Get-Content $appJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $jsonContent.version = $version

                $platformBinaryPath = "$Platform/$AppName/$AppName.exe"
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
        if ($null -ne $prevCargoJobs) { $env:CARGO_BUILD_JOBS = $prevCargoJobs } else { Remove-Item Env:CARGO_BUILD_JOBS -ErrorAction SilentlyContinue }
        if ($null -ne $prevCargoInc) { $env:CARGO_INCREMENTAL = $prevCargoInc } else { Remove-Item Env:CARGO_INCREMENTAL -ErrorAction SilentlyContinue }
        Pop-Location
    }
    return $true
}

# ============================================================================
# Main flow
# ============================================================================
function Main {
    Log-Step "Build built-in Vitul apps (Windows)"
    Write-Host "Project dir:  $ProjectDir"
    Write-Host "Parent dir:   $ParentDir"
    Write-Host "Platform:     $Platform"
    Write-Host "Output dir:   $OutputDir"
    Write-Host "Build list:   $(if ($BuildAppList.Count -gt 0) { $BuildAppList -join ', ' } else { '(none)' })"
    Write-Host ""

    if ($BuildAppList.Count -eq 0) {
        Log-Warn "No app specified to build (use -Apps, e.g. -Apps cory-text,fenn-files)"
        return $true
    }

    # Reject ids this script cannot build instead of silently skipping them
    foreach ($requestedId in $BuildAppList) {
        if (-not (Get-AppMapping -AppId $requestedId)) {
            Log-Error "Unsupported app: $requestedId (available: $($SupportedApps -join ', '))"
            return $false
        }
    }

    if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }

    $allOk = $true
    foreach ($appId in $SupportedApps) {
        if ($appId -notin $BuildAppList) { continue }

        $mapping = Get-AppMapping -AppId $appId
        $srcDir = Resolve-SrcDir $mapping.SrcDirName
        Add-BuildSideEffectTracking $srcDir

        $built = Build-VitulBundledApp -AppId $appId -SrcDir $srcDir -AppName $mapping.AppName
        if (-not ($built | Select-Object -Last 1)) {
            $allOk = $false
            break
        }
    }

    if ($allOk) { Log-Success "Build finished" }
    Log-Step "Done"
    Write-Host "Build output directory: $OutputDir"
    return $allOk
}

# Revert files that the build tools rewrite inside the submodule checkouts (also when the build fails)
$mainOk = $false
try {
    $mainOk = [bool]((Main) | Select-Object -Last 1)
} finally {
    Restore-BuildSideEffects
}
if (-not $mainOk) { exit 1 }
