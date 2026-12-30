<#
.SYNOPSIS
    One-step setup after cloning AgentOS Desktop on Windows: afterwards `flutter run` (debug) and scripts\build_windows.ps1
    (release) work. PowerShell counterpart of scripts/setup.sh. The assets are built by scripts\build_assets.ps1; setup
    never runs the release script.

.DESCRIPTION
    A plain `scripts\setup.ps1` sets up EVERYTHING and always redoes the work: nothing is skipped because its output already
    exists or looks current, so an old or hand-built output is replaced. In this order (every stage reports its own failure and
    the next one still runs, the summary at the end lists what failed and the script then exits non-zero; run it again, or only
    the failed parts, to retry):
      1. submodules  the sources of the parts below (shallow clones, moved to the commit this repository pins)
      2. pub         flutter pub get
      3. bins        the pinned llama-server release (downloaded, SHA-256 verified)
      4. tools       assets\bin\agent_server, opentool-cli, opentool-daemon (built from source)
      5. harness     assets\bin\harness_server (built from source)
      6. apps        assets\bin\bundled_apps
      7. servers     assets\bin\opentool-server\*\windows-x64\server.ots (scripts\build_opentool_servers.ps1), built with the
                     opentool CLI and daemon
      8. a report of what assets\bin now contains
    Name one or more parts (-Pub -Bins -Tools -Harness -Apps -Servers) to set up only those: nothing else is initialised,
    downloaded or built. Submodules are only ever moved to the commit this repository pins (never to the remote's latest);
    scripts\bump_submodule.ps1 changes a pin on purpose (build_windows.ps1 -Bump runs it for all submodules).
    Removed options: -Minimal -All -NoBins -NoBuild -NoOts -NoPub -Force -Build -Ots (a plain run is the full rebuild, the
    parts above select).

.PARAMETER Pub
    The Dart packages (packages\agentos_runtime, packages\agentos-api) and flutter pub get.
.PARAMETER Bins
    The llama.cpp binaries.
.PARAMETER Tools
    agent_server, opentool CLI / daemon.
.PARAMETER Harness
    harness_server.
.PARAMETER Apps
    The bundled apps (apps\*, packages\agentos-sdk-ts and the Harness web UI they are built from).
.PARAMETER Servers
    The OpenTool servers (their sources; the opentool CLI / daemon are built first when they are missing).
.PARAMETER Build
    Build from source instead of downloading prebuilt components (default: download when components.lock exists).
.PARAMETER Help
    Show this help.

.NOTES
    $env:GITHUB_PROXY_PREFIX  prefix for github.com downloads and clones, e.g. https://gh-proxy.com/
    $env:LLAMA_PLATFORMS      llama.cpp folders to fetch (default windows-x64; also windows-x64-vulkan)
    $env:AGENTOS_SRC_MODE     auto | submodule | sibling, see scripts/lib/src_layout.ps1
    $env:OPENTOOL_BUILD_HOME  run the OpenTool daemon with this user profile (default: build\opentool-home), so the .opentool of an installed
                              AgentOS Desktop is never touched
#>
param(
    [switch]$Pub,
    [switch]$Bins,
    [switch]$Tools,
    [switch]$Harness,
    [switch]$Apps,
    [switch]$Servers,
    [switch]$Build,
    [switch]$Help,
    # anything else, in particular the removed options, ends up here and is rejected below
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

if ($Help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    exit 0
}
if ($Rest) {
    Write-Host "[ERROR] Unknown or removed option: $($Rest -join ' '). A plain scripts\setup.ps1 sets up and rebuilds everything; pass -Pub -Bins -Tools -Harness -Apps -Servers to set up only those parts (see -Help)" -ForegroundColor Red
    exit 2
}

$ErrorActionPreference = "Continue"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
$ParentDir = Split-Path -Parent $ProjectDir
Set-Location $ProjectDir

. (Join-Path $ScriptDir "lib\src_layout.ps1")
. (Join-Path $ScriptDir "lib\component_download.ps1")

# ---------------------------------------------------------------------------
# Options: the parts to set up (none given = all of them)
# ---------------------------------------------------------------------------
$selPub = [bool]$Pub; $selBins = [bool]$Bins; $selTools = [bool]$Tools
$selHarness = [bool]$Harness; $selApps = [bool]$Apps; $selServers = [bool]$Servers
$buildMode = [bool]$Build
if (-not ($selPub -or $selBins -or $selTools -or $selHarness -or $selApps -or $selServers)) {
    $selPub = $true; $selBins = $true; $selTools = $true; $selHarness = $true; $selApps = $true; $selServers = $true
}

$StampDir = if ($env:AGENTOS_STAMP_DIR) { $env:AGENTOS_STAMP_DIR } else { Join-Path $ProjectDir "build\setup-stamps" }

function Log  { param([string]$Message) Write-Host "[setup] $Message" }
function Warn { param([string]$Message) Write-Host "[setup][WARN] $Message" -ForegroundColor Yellow }

$stageFails = New-Object System.Collections.ArrayList
function Stage-Failed {
    param([string]$Stage, [string]$Message)
    [void]$stageFails.Add("  - ${Stage}: $Message")
    Warn "$Stage failed: $Message"
}

# For a submodule hosted on github.com: how to get past a network where it is not reachable directly.
function Get-GithubHint {
    param([string]$SubmodulePath)
    $url = (& git config -f .gitmodules --get "submodule.$SubmodulePath.url" 2>$null)
    if ($url -like "https://github.com/*" -and -not $env:GITHUB_PROXY_PREFIX) {
        return "; github.com is not reachable directly from this network: set GITHUB_PROXY_PREFIX=https://gh-proxy.com/ or set HTTPS_PROXY, then run scripts\setup.ps1 again"
    }
    return ""
}

& git rev-parse --is-inside-work-tree 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] $ProjectDir is not a git checkout; submodules cannot be initialised" -ForegroundColor Red
    exit 1
}

# ---------------------------------------------------------------------------
# What is already in assets\bin
# ---------------------------------------------------------------------------
$MinBinaryBytes = 1024
$MinOtsBytes = 1MB
$OtsServers = @("file", "websearch", "markitdown", "crawler", "pty")
$Platform = "windows-x64"
$AssetsBin = Join-Path $ProjectDir "assets\bin"

function Test-RealBinary {
    param([string]$Path)
    return (Test-Path $Path -PathType Leaf) -and ((Get-Item $Path).Length -gt $MinBinaryBytes)
}

# assets\bin\<component> contains at least one file with one of the names (tracked metadata does not count)
function Test-Payload {
    param([string]$Component, [string[]]$Names)
    $dir = Join-Path $AssetsBin $Component
    if (-not (Test-Path $dir)) { return $false }
    foreach ($n in $Names) {
        if (Get-ChildItem -Path $dir -Recurse -File -Filter $n -ErrorAction SilentlyContinue | Select-Object -First 1) { return $true }
    }
    return $false
}

function Get-MissingOts {
    $missing = @()
    foreach ($name in $OtsServers) {
        if (-not ((Test-Path (Join-Path $AssetsBin "opentool-server\$name\$Platform\server.ots")) -and
                  ((Get-Item (Join-Path $AssetsBin "opentool-server\$name\$Platform\server.ots")).Length -gt $MinOtsBytes))) {
            $missing += $name
        }
    }
    return $missing
}

function Get-MissingApps {
    $manifest = Join-Path $AssetsBin "bundled_apps\manifest.json"
    if (-not (Test-Path $manifest)) { return @("(no manifest)") }
    $data = Get-Content $manifest -Raw | ConvertFrom-Json
    $missing = @()
    foreach ($id in (@($data.apps) + @($data.systemApps))) {
        if (-not $id) { continue }
        $dir = Join-Path $AssetsBin "bundled_apps\$id\$Platform"
        if (-not ((Test-Path $dir) -and (Get-ChildItem -Path $dir -ErrorAction SilentlyContinue | Select-Object -First 1))) {
            $missing += $id
        }
    }
    return $missing
}

function Test-BinPresent {
    param([string]$Component)
    switch ($Component) {
        "whisper"         { return (Test-RealBinary (Join-Path $AssetsBin "whisper\windows-x64\whisper-server.exe")) }
        "qwen3-tts"       { return (Test-RealBinary (Join-Path $AssetsBin "qwen3-tts\windows-x64\qwen3-tts-server.exe")) }
        "llama"           { return (Test-Payload "llama" @("llama-server.exe")) }
        "agent_server"    { return (Test-Payload "agent_server" @("server.exe")) }
        "opentool-cli"    { return (Test-Payload "opentool-cli" @("opentool.exe")) }
        "opentool-daemon" { return (Test-Payload "opentool-daemon" @("opentoold.exe")) }
        "opentool-server" { return ((Get-MissingOts).Count -eq 0) }
        "bundled_apps"    { return ((Get-MissingApps).Count -eq 0) }
        "harness_server"  {
            $dir = Join-Path $AssetsBin "harness_server"
            return ((Test-Path $dir) -and [bool](Get-ChildItem -Path $dir -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1))
        }
    }
    return $false
}

# The setup.ps1 switch that produces a component
function Get-SetupPart {
    param([string]$Component)
    switch ($Component) {
        "llama"           { return "-Bins" }
        { @("agent_server", "opentool-cli", "opentool-daemon") -contains $_ } { return "-Tools" }
        "harness_server"  { return "-Harness" }
        "bundled_apps"    { return "-Apps" }
        "opentool-server" { return "-Servers" }
    }
    return ""
}

function Get-BinHint {
    param([string]$Component)
    switch ($Component) {
        { @("whisper", "qwen3-tts") -contains $_ } { return "tracked in git, restore it with: git checkout -- assets/bin/$Component" }
        "llama"           { return "run: scripts\setup.ps1 -Bins" }
        { @("agent_server", "opentool-cli", "opentool-daemon") -contains $_ } { return "run: scripts\setup.ps1 -Tools" }
        "harness_server"  { return "run: scripts\setup.ps1 -Harness (needs packages/agentos-harness)" }
        "opentool-server" { return "missing: $((Get-MissingOts) -join ' ') - run: scripts\setup.ps1 -Servers" }
        "bundled_apps"    { return "missing: $((Get-MissingApps) -join ' ') - run: scripts\setup.ps1 -Apps" }
    }
    return ""
}

# ---------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------
# The OpenTool servers are built with the opentool CLI and daemon: when -Servers runs without -Tools and they are missing,
# they are built first (agent_server comes with them, build_assets.ps1 builds the three together).
$buildTools = $selTools
$toolsForServers = $false
if ($buildMode -and $selServers -and -not $buildTools -and -not ((Test-BinPresent "opentool-cli") -and (Test-BinPresent "opentool-daemon"))) {
    $buildTools = $true
    $toolsForServers = $true
}

# ---------------------------------------------------------------------------
# Outdated outputs
# ---------------------------------------------------------------------------
# An output that exists is outdated when it was built from other submodule commits than the ones pinned now (build stamps, see
# scripts\lib\src_layout.ps1). Outputs without a stamp are never reported as outdated.

# The submodule a binary is built from.
function Get-BinarySrc {
    param([string]$Component)
    switch ($Component) {
        "agent_server"    { return "packages/liteagent_server_dart" }
        "opentool-cli"    { return "packages/opentool-util-cli" }
        "opentool-daemon" { return "packages/opentool-util-daemon" }
        "harness_server"  { return "packages/agentos-harness" }
    }
    return ""
}

function Get-BinaryComponents {
    return @("agent_server", "opentool-cli", "opentool-daemon", "harness_server")
}

# The binaries that exist but were built from an older pin of their source.
function Get-StaleBinaries {
    $stale = @()
    foreach ($c in (Get-BinaryComponents)) {
        if ((Test-BinPresent $c) -and ((Get-StampStatus -Key $c -Pins (Get-StampPins -Paths @(Get-BinarySrc $c))) -eq "stale")) {
            $stale += $c
        }
    }
    return $stale
}

# Record the pins the given binaries were just built from
function Write-BinaryStamps {
    param([string[]]$Components)
    foreach ($c in $Components) {
        if (Test-BinPresent $c) { Write-Stamp -Key $c -Heads (Get-StampHeads -Paths @(Get-BinarySrc $c)) }
    }
}

# The bundled app ids (from manifest.json).
$AppIds = @("agentos-chat", "harness", "fenn-files", "bret-browser", "cory-text", "agentos-pet")

# The submodule path the bundled app is built from.
function Get-AppSrcPath {
    param([string]$AppId)
    switch ($AppId) {
        "harness" { return "packages/agentos-harness" }
        default   { return "apps/$AppId" }
    }
}

# A single bundled app was built from an older pin.
function Test-AppStale {
    param([string]$AppId)
    return ((Get-StampStatus -Key "bundled_apps-$AppId" -Pins (Get-StampPins -Paths @(Get-AppSrcPath $AppId))) -eq "stale")
}

# Any bundled app was built from an older pin.
function Test-AppsStale {
    foreach ($id in $AppIds) {
        if (Test-AppStale $id) { return $true }
    }
    return $false
}

# Why an existing component is outdated ("" when it is not).
function Get-OutdatedNote {
    param([string]$Component)
    switch ($Component) {
        { @("agent_server", "opentool-cli", "opentool-daemon", "harness_server") -contains $_ } {
            if (@(Get-StaleBinaries) -contains $Component) { return "built from an older pin of $(Get-BinarySrc $Component)" }
        }
        "bundled_apps" {
            $staleApps = @()
            foreach ($aid in $AppIds) {
                if (Test-AppStale $aid) { $staleApps += $aid }
            }
            if ($staleApps.Count -gt 0) { return "built from older pins: $($staleApps -join ' ')" }
        }
        "opentool-server" {
            $parts = @()
            foreach ($name in $OtsServers) {
                $state = Get-OtsState -Name $name
                if (@("tag-mismatch", "stale") -contains $state) { $parts += "$name($state)" }
            }
            if ($parts.Count -gt 0) { return "rebuild needed for $($parts -join ' ')" }
        }
    }
    return ""
}

function Show-BinReport {
    Write-Host ""
    Log "State of assets\bin (see assets\bin\README.md for how each component is produced):"
    $missing = 0
    foreach ($component in @("whisper", "qwen3-tts", "llama", "agent_server", "opentool-cli", "opentool-daemon", "opentool-server", "bundled_apps", "harness_server")) {
        if (Test-BinPresent $component) {
            $note = Get-OutdatedNote $component
            $suffix = if ($note) { " - OUTDATED: $note (run scripts\setup.ps1 $(Get-SetupPart $component))" } else { "" }
            Write-Host ("  {0,-18} {1}" -f $component, "present$suffix")
        } else {
            $missing++
            Write-Host ("  {0,-18} {1}" -f $component, "MISSING - $(Get-BinHint $component)")
        }
    }
    if ($missing -gt 0) { Write-Host ""; Log "$missing component(s) are missing." }
    Write-Host ""
}

# ---------------------------------------------------------------------------
# Tool check (only informs: a missing tool makes the stages that need it fail)
# ---------------------------------------------------------------------------
function Test-Tools {
    $missing = @()
    $required = @("git")
    if ($selPub -or $buildTools -or $selHarness -or $selApps) { $required += "flutter" }
    if ($buildTools -or $selHarness -or $selApps -or $selServers) { $required += @("node", "npm") }
    # the Harness and the Vitul apps are Tauri projects
    if ($selHarness -or $selApps) { $required += @("pnpm", "cargo") }
    foreach ($tool in $required) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { $missing += $tool }
    }
    if ($selServers -and -not (Get-Command py -ErrorAction SilentlyContinue)) { $missing += "py (Python launcher)" }
    if ($missing.Count -gt 0) {
        Warn "Missing tools: $($missing -join ' ') - the stages that need them will fail (see README.md / CONTRIBUTING.md for the toolchain)."
    }
}

# ---------------------------------------------------------------------------
# 1. Submodules
# ---------------------------------------------------------------------------
# Submodules that contain file names git refuses to check out on Windows. They check out with core.protectNTFS=false; the colon
# names are then written as NTFS alternate data streams of their sibling files, which nothing here uses. Only trusted, pinned
# submodules may be listed. (SearXNG was the only entry and is no longer a submodule: cloned on demand by the websearch build.)
$NtfsRelaxedSubmodules = @()

function Get-NtfsRelaxedArgs {
    param([string]$SubmodulePath)
    if ($NtfsRelaxedSubmodules -contains $SubmodulePath) { return @("-c", "core.protectNTFS=false") }
    return @()
}

# The files git cannot represent in the Windows worktree show up as deleted: mark them so the submodule is not reported as modified.
function Hide-UncheckoutableFiles {
    param([string]$SubmodulePath)
    # `git status` is the only command that reports them (ls-files -d / diff-files do not); update-index rejects the names without core.protectNTFS=false
    $gone = @(& git -C $SubmodulePath status --porcelain | Where-Object { $_ -match '^ D (.+)$' } | ForEach-Object { $Matches[1] })
    if ($gone.Count -gt 0 -and $gone.Count -le 20) {
        $relaxedArgs = @(Get-NtfsRelaxedArgs $SubmodulePath)
        & git @relaxedArgs -C $SubmodulePath update-index --skip-worktree -- @gone
    }
}

# An interrupted `git submodule update` can leave a submodule cloned (--no-checkout) but never checked out. HEAD may already equal the pinned
# commit, so git considers it up to date and keeps an EMPTY worktree for good (shown as `m` in `git submodule status`, every file deleted).
function Repair-UncheckedSubmodule {
    param([string]$SubmodulePath)
    $gitLink = Join-Path $ProjectDir (Join-Path $SubmodulePath ".git")
    if (-not (Test-Path $gitLink -PathType Leaf)) { return }
    $line = Get-Content $gitLink -TotalCount 1
    if ($line -notmatch '^gitdir:\s*(.+)$') { return }
    $gitDir = [System.IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $gitLink) $Matches[1].Trim()))
    # a git dir with an index was checked out at least once
    if ((-not (Test-Path $gitDir)) -or (Test-Path (Join-Path $gitDir "index"))) { return }
    & git -C $SubmodulePath rev-parse --verify -q "HEAD^{commit}" 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { return }
    Log "Submodule $SubmodulePath was cloned but never checked out (interrupted update): checking out HEAD"
    $relaxedArgs = @(Get-NtfsRelaxedArgs $SubmodulePath)
    & git @relaxedArgs -C $SubmodulePath checkout -f HEAD
    if ($LASTEXITCODE -eq 0) {
        if ($NtfsRelaxedSubmodules -contains $SubmodulePath) { Hide-UncheckoutableFiles -SubmodulePath $SubmodulePath }
    } else {
        Warn "git checkout -f HEAD failed in $SubmodulePath (see the message above)"
    }
}

# Only the submodules of the selected parts are initialised (a plain run selects all of them). Every one is updated even when
# it already exists: that is cheap when it is at the pinned commit and moves it after a `git pull`.
function Initialize-Submodules {
    $paths = @(& git config -f .gitmodules --get-regexp '^submodule\..*\.path$' | ForEach-Object { ($_ -split ' ', 2)[1] })
    $wanted = @()
    foreach ($p in $paths) {
        switch -Wildcard ($p) {
            "packages/agentos_runtime"  { if ($selPub) { $wanted += $p } }
            "packages/agentos-api"      { if ($selPub) { $wanted += $p } }
            "apps/*"                    { if ($selApps -and $buildMode) { $wanted += $p } }
            # the harness app is built from its web UI, harness_server from the whole repository
            "packages/agentos-harness"  { if (($selHarness -or $selApps) -and $buildMode) { $wanted += $p } }
            "packages/opentool-server-*" { if ($selServers -and $buildMode) { $wanted += $p } }
            "packages/liteagent_server_dart" { if ($buildTools -and $buildMode) { $wanted += $p } }
            "packages/opentool-util-*"  { if ($buildTools -and $buildMode) { $wanted += $p } }
        }
    }
    if ($wanted.Count -eq 0) { return }

    $gitArgs = @()
    if ($env:GITHUB_PROXY_PREFIX) {
        $gitArgs = @("-c", "url.$($env:GITHUB_PROXY_PREFIX)https://github.com/.insteadOf=https://github.com/")
    }

    Log "Initialising submodules (shallow): $($wanted -join ' ')"
    foreach ($p in $wanted) {
        # never --recursive here: the Harness has nested (github.com) submodules that build_assets.ps1 initialises when it builds harness_server
        Repair-UncheckedSubmodule -SubmodulePath $p
        $relaxedArgs = @(Get-NtfsRelaxedArgs $p)
        & git @gitArgs @relaxedArgs submodule update --init --depth 1 -- $p
        if ($LASTEXITCODE -ne 0) {
            Stage-Failed "submodule $p" "git submodule update failed (network? see the message above); retry with: git submodule update --init --depth 1 -- $p$(Get-GithubHint $p)"
        } elseif ($NtfsRelaxedSubmodules -contains $p) {
            Hide-UncheckoutableFiles -SubmodulePath $p
        }
    }

    if ($selApps) {
        # agentos-sdk-ts is not a submodule: clone it from the pinned commit before creating the sibling link
        if (-not (Ensure-SdkTsSources)) {
            Stage-Failed "agentos-sdk-ts" "could not clone agentos-sdk-ts from the pinned commit (network? check GITHUB_PROXY_PREFIX)"
        }
        Ensure-AppSiblingLink "agentos-sdk-ts"
    }
}

# ---------------------------------------------------------------------------
# 3. llama.cpp
# ---------------------------------------------------------------------------
function Get-LlamaAssetSuffix {
    param([string]$Platform)
    switch ($Platform) {
        "windows-x64"        { return "win-cpu-x64" }
        "windows-x64-vulkan" { return "win-vulkan-x64" }
    }
    return $null
}

function Get-Llama {
    $versions = Get-Content (Join-Path $ScriptDir "bin\versions.env")
    $tag = ($versions | Where-Object { $_ -match '^LLAMA_TAG=' } | Select-Object -First 1) -replace '^LLAMA_TAG=', ''
    if (-not $tag) { Stage-Failed "llama.cpp" "LLAMA_TAG is not set in scripts\bin\versions.env"; return }
    $lock = Get-Content (Join-Path $ScriptDir "bin\llama.lock")
    $platforms = if ($env:LLAMA_PLATFORMS) { @($env:LLAMA_PLATFORMS -split '\s+' | Where-Object { $_ }) } else { @("windows-x64") }
    $prefix = if ($env:GITHUB_PROXY_PREFIX) { $env:GITHUB_PROXY_PREFIX } else { "" }

    Log "Fetching the pinned llama.cpp binaries ($tag)"
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("agentos-llama-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        foreach ($platform in $platforms) {
            $suffix = Get-LlamaAssetSuffix $platform
            if (-not $suffix) { Stage-Failed "llama.cpp" "unknown platform '$platform'"; continue }

            # Skip download when the correct version is already installed
            $target = Join-Path $AssetsBin "llama\$platform"
            $versionStamp = Join-Path $target ".llama-version"
            if ((Test-Path $versionStamp) -and ((Get-Content $versionStamp -Raw).Trim() -eq $tag)) {
                $serverExe = Join-Path $target "llama-server.exe"
                if (Test-Path $serverExe -PathType Leaf) {
                    Log "[$platform] Already at version $tag (skipping download)"
                    continue
                }
            }

            $asset = "llama-$tag-bin-$suffix.zip"
            $url = "${prefix}https://github.com/ggml-org/llama.cpp/releases/download/$tag/$asset"
            $zip = Join-Path $tmp $asset
            Log "[$platform] downloading $asset ..."
            try {
                Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
            } catch {
                Stage-Failed "llama.cpp" "download of $url failed: $($_.Exception.Message) (behind a slow/blocked github.com set GITHUB_PROXY_PREFIX)"
                continue
            }
            $expected = ($lock | Where-Object { $_ -match "\s$([regex]::Escape($asset))$" } | Select-Object -First 1) -replace '^\s*(\S+)\s+.*$', '$1'
            $actual = (Get-FileHash -Algorithm SHA256 -Path $zip).Hash.ToLowerInvariant()
            if (-not $expected) {
                Warn "scripts\bin\llama.lock has no checksum for $asset, skipping verification"
            } elseif ($expected.ToLowerInvariant() -ne $actual) {
                Stage-Failed "llama.cpp" "SHA-256 mismatch for $asset (expected $expected, got $actual)"
                continue
            }
            $extract = Join-Path $tmp "extract-$platform"
            Expand-Archive -Path $zip -DestinationPath $extract -Force
            $content = $extract
            $subdirs = @(Get-ChildItem -Path $extract -Directory)
            $files = @(Get-ChildItem -Path $extract -File)
            if ($subdirs.Count -eq 1 -and $files.Count -eq 0) { $content = $subdirs[0].FullName }
            if (Test-Path $target) { Remove-Item -Recurse -Force $target }
            New-Item -ItemType Directory -Force -Path $target | Out-Null
            Copy-Item -Path (Join-Path $content "*") -Destination $target -Recurse -Force
            # Write version stamp for future skip checks
            $tag | Set-Content (Join-Path $target ".llama-version") -NoNewline -Encoding ASCII
            Log "[$platform] installed into $target"
        }
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
    if (-not (Test-BinPresent "llama")) {
        Stage-Failed "llama.cpp" "no llama-server.exe after the download, retry: scripts\setup.ps1 -Bins"
    }
}

# ---------------------------------------------------------------------------
# 4-6. Build
# ---------------------------------------------------------------------------
# scripts\build_assets.ps1 builds assets\bin from the pinned submodules: no pull, no flutter release build, no installer.
# It shares its build functions with scripts\build_windows.ps1 (scripts\lib\assets_build.ps1) but setup never runs the release script.
# $Extra holds the named switches of build_assets.ps1 (hashtable splatting, so that they bind as parameters).
function Invoke-BuildAssets {
    param([hashtable]$Extra)
    $splat = @{}
    foreach ($key in $Extra.Keys) { $splat[$key] = $Extra[$key] }
    $global:LASTEXITCODE = 0
    & (Join-Path $ScriptDir "build_assets.ps1") @splat
    return ($global:LASTEXITCODE -eq 0)
}

# agent_server + opentool CLI / daemon ($buildTools) and / or harness_server ($selHarness), always rebuilt
function Build-Binaries {
    $extra = @{ SkipApps = $true }
    $built = @()
    if ($buildTools) { $built += @("agent_server", "opentool-cli", "opentool-daemon") } else { $extra["SkipTools"] = $true }
    if ($selHarness) { $built += "harness_server" } else { $extra["SkipHarness"] = $true }
    if ($toolsForServers) { Log "The opentool CLI / daemon are missing and the OpenTool servers are built with them: building them first" }
    Log "Building $($built -join ', ')"
    try {
        if (-not (Invoke-BuildAssets -Extra $extra)) { throw "build_assets.ps1 exited with code $LASTEXITCODE" }
        Write-BinaryStamps -Components $built
    } catch {
        $retry = "scripts\setup.ps1$(if ($buildTools) { ' -Tools' })$(if ($selHarness) { ' -Harness' })"
        Stage-Failed "binaries" "scripts\build_assets.ps1 failed while building $($built -join ' ') ($($_.Exception.Message)); retry: $retry"
    }
}

function Build-BundledApps {
    Log "Building the bundled apps"
    try {
        if (-not (Invoke-BuildAssets -Extra @{ SkipBinaries = $true })) { throw "build_assets.ps1 exited with code $LASTEXITCODE" }
        foreach ($aid in $AppIds) {
            $appDir = Join-Path $AssetsBin "bundled_apps\$aid\$Platform"
            if ((Test-Path $appDir) -and (Get-ChildItem -Path $appDir -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                Write-Stamp -Key "bundled_apps-$aid" -Heads (Get-StampHeads -Paths @(Get-AppSrcPath $aid))
            }
        }
    } catch {
        Stage-Failed "bundled apps" "scripts\build_assets.ps1 failed while building the apps ($($_.Exception.Message)); retry: scripts\setup.ps1 -Apps"
    }
}

# Build both binaries and bundled apps in a single build_assets.ps1 invocation (no skip flags).
# Used when --build mode selects both binaries and apps, so the user sees a single consistent run.
function Build-All {
    $built = @()
    $extra = @{}
    if ($buildTools) { $built += @("agent_server", "opentool-cli", "opentool-daemon") } else { $extra["SkipTools"] = $true }
    if ($selHarness) { $built += "harness_server" } else { $extra["SkipHarness"] = $true }
    if ($toolsForServers) { Log "The opentool CLI / daemon are missing and the OpenTool servers are built with them: building them first" }
    Log "Building $($built -join ', ') + bundled_apps"
    try {
        if (-not (Invoke-BuildAssets -Extra $extra)) { throw "build_assets.ps1 exited with code $LASTEXITCODE" }
        Write-BinaryStamps -Components $built
        foreach ($aid in $AppIds) {
            $appDir = Join-Path $AssetsBin "bundled_apps\$aid\$Platform"
            if ((Test-Path $appDir) -and (Get-ChildItem -Path $appDir -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                Write-Stamp -Key "bundled_apps-$aid" -Heads (Get-StampHeads -Paths @(Get-AppSrcPath $aid))
            }
        }
    } catch {
        Stage-Failed "build all" "scripts\build_assets.ps1 failed ($($_.Exception.Message)); retry: scripts\setup.ps1 -Build"
    }
}

function Build-OpentoolServers {
    $global:LASTEXITCODE = 0
    & (Join-Path $ScriptDir "build_opentool_servers.ps1") -Force
    if ($LASTEXITCODE -ne 0) {
        Stage-Failed "opentool servers" "see the summary above; fix the cause and re-run: scripts\setup.ps1 -Servers"
    }
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
Test-Tools

Initialize-Submodules

# 2. Dart dependencies
if ($selPub) {
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        Stage-Failed "flutter pub get" "flutter not found in PATH"
    } elseif (-not (Test-Path (Join-Path $ProjectDir "packages\agentos_runtime\pubspec.yaml"))) {
        Stage-Failed "flutter pub get" "packages\agentos_runtime is not initialised"
    } else {
        Log "Running flutter pub get"
        & flutter pub get
        if ($LASTEXITCODE -ne 0) { Stage-Failed "flutter pub get" "failed (see the output above)" }
    }
}

if ($selBins) { Get-Llama }

# When both binaries and apps need to be built from source, build everything in a single build_assets.ps1
# invocation so the user sees one consistent run instead of two passes with confusing skip flags.
$buildBinaries = $buildTools -or $selHarness

# Determine whether to use the combined build path (single build_assets.ps1 invocation)
$useBuildAll = $false
if ($buildBinaries -and $selApps) {
    if ($buildMode) {
        $useBuildAll = $true
    } elseif (-not (Test-LockAvailable)) {
        $useBuildAll = $true
    }
}

if ($useBuildAll) {
    if (-not $buildMode) { Warn "components.lock not found or invalid, falling back to build from source" }
    Build-All
} else {
    # Tools + harness
    if ($buildBinaries) {
        if ($buildMode) {
            Build-Binaries
        } elseif (Test-LockAvailable) {
            if ($buildTools) {
                Log "Downloading prebuilt tools (agent_server, opentool-cli, opentool-daemon)"
                if (-not (Invoke-DownloadComponentGroup @("agent_server", "opentool-cli", "opentool-daemon"))) {
                    Stage-Failed "download tools" "one or more tool downloads failed; retry or use -Build"
                }
            }
            if ($selHarness) {
                Log "Downloading prebuilt harness_server"
                if (-not (Invoke-DownloadComponentGroup @("harness_server"))) {
                    Stage-Failed "download harness" "harness_server download failed; retry or use -Build"
                }
            }
        } else {
            Warn "components.lock not found or invalid, falling back to build from source"
            Build-Binaries
        }
    }

    # Bundled apps
    if ($selApps) {
        if ($buildMode) {
            Build-BundledApps
        } elseif (Test-LockAvailable) {
            $appKeys = $AppIds | ForEach-Object { "bundled_apps/$_" }
            Log "Downloading prebuilt bundled_apps ($($AppIds -join ', '))"
            if (-not (Invoke-DownloadComponentGroup $appKeys)) {
                Stage-Failed "download apps" "one or more bundled_app downloads failed; retry or use -Build"
            }
        } else {
            Warn "components.lock not found or invalid, falling back to build from source"
            Build-BundledApps
        }
    }
}

# OpenTool servers
if ($selServers) {
    if ($buildMode) {
        Build-OpentoolServers
    } elseif (Test-LockAvailable) {
        Log "Downloading prebuilt OpenTool servers"
        if (-not (Invoke-DownloadComponentGroup @("opentool-server/file", "opentool-server/websearch", "opentool-server/markitdown", "opentool-server/crawler", "opentool-server/pty"))) {
            Stage-Failed "download servers" "one or more server downloads failed; retry or use -Build"
        }
    } else {
        Warn "components.lock not found or invalid, falling back to build from source"
        Build-OpentoolServers
    }
}

Show-BinReport

# Generate the machine-readable component snapshot (non-fatal)
try { & bash (Join-Path $ScriptDir "generate_components_json.sh") 2>$null } catch {}

if ($stageFails.Count -gt 0) {
    Write-Host "[setup] Finished with failures:"
    $stageFails | ForEach-Object { Write-Host $_ }
    Write-Host "[setup] Fix the causes and run scripts\setup.ps1 again (or only the failed parts: -Pub -Bins -Tools -Harness -Apps -Servers)."
    exit 1
}
Log "Done."
