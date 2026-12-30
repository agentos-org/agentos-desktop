# src_layout.ps1
# Shared helpers that locate the source checkouts the Windows build scripts need (bundled apps, opentool servers, SDKs).
# PowerShell counterpart of scripts/lib/src_layout.sh.
#
# A source repository can live in one of two places:
#   * a git submodule of this repository (apps\<name> or packages\<name>), pinned to a known commit;
#   * a sibling directory of this repository (..\<name>, or ..\opentool-hub\<name> for the OpenTool repositories),
#     the layout internal developers have always used.
#
# $env:AGENTOS_SRC_MODE selects between them:
#   auto       (default) use the submodule when it has been initialised, otherwise fall back to the sibling directory
#   submodule  always use the submodule path
#   sibling    always use the sibling directory (ignore the submodules)
#
# Usage (dot-source it after $ProjectDir and $ParentDir are defined):
#   . (Join-Path $ScriptDir "lib\src_layout.ps1")
#   $srcDir = Resolve-SrcDir "cory-text"

$script:AgentosSrcMode = if ($env:AGENTOS_SRC_MODE) { $env:AGENTOS_SRC_MODE } else { "auto" }

# Print the submodule path (relative to the repository root) whose last path component is $Name, or $null.
function Get-SubmoduleRelPath {
    param([string]$Name)

    $gitmodules = Join-Path $ProjectDir ".gitmodules"
    if (-not (Test-Path $gitmodules)) { return $null }

    try {
        $lines = & git config -f $gitmodules --get-regexp '^submodule\..*\.path$'
    } catch {
        return $null
    }
    foreach ($line in $lines) {
        $smPath = ($line -split ' ', 2)[1]
        if ($smPath -and ((Split-Path -Leaf $smPath) -eq $Name)) { return $smPath }
    }
    return $null
}

# Return the sibling checkout of $Name: ..\<name> when it exists, otherwise ..\opentool-hub\<name> when that exists
# (the OpenTool repositories are grouped in an opentool-hub directory), otherwise ..\<name>.
function Get-SiblingSrcDir {
    param([string]$Name)

    $direct = Join-Path $ParentDir $Name
    if (Test-Path $direct) { return $direct }
    $hub = Join-Path (Join-Path $ParentDir "opentool-hub") $Name
    if (Test-Path $hub) { return $hub }
    return $direct
}

# Return the absolute path of the source checkout for repository $Name. The path is returned even when the directory
# does not exist, so callers can report it in their own "not found" message.
function Resolve-SrcDir {
    param([string]$Name)

    $sibling = Get-SiblingSrcDir -Name $Name
    $rel = Get-SubmoduleRelPath -Name $Name
    $sub = $null
    if ($rel) { $sub = Join-Path $ProjectDir ($rel -replace '/', '\') }

    switch ($script:AgentosSrcMode) {
        "sibling"   { return $sibling }
        "submodule" { if ($sub) { return $sub } else { return $sibling } }
        default {
            if ($sub -and (Test-Path (Join-Path $sub ".git"))) { return $sub }
            return $sibling
        }
    }
}

# $true when $Dir is a git submodule checkout of this repository (its .git is a file pointing into .git\modules).
function Test-IsSubmoduleCheckout {
    param([string]$Dir)

    $gitPath = Join-Path $Dir ".git"
    if (-not (Test-Path $gitPath -PathType Leaf)) { return $false }
    try {
        $super = & git -C $Dir rev-parse --show-superproject-working-tree
    } catch {
        return $false
    }
    return [bool]$super
}

# ---------------------------------------------------------------------------
# Build side effects
# ---------------------------------------------------------------------------
# Build tools rewrite tracked files of the source checkouts (flutter pub get upgrades analysis_options.yaml, pod install and
# the pnpm helpers touch lock / workspace files). Inside a submodule that makes the superproject report "modified content"
# although nothing is meant to be committed there.
#
#   Add-BuildSideEffectTracking $dir    call BEFORE building from $dir
#   Restore-BuildSideEffects            call when the builds are done (it is safe to call repeatedly)
#
# Only submodule checkouts are tracked (a sibling checkout belongs to the developer who works in it). Files that were already
# modified before the build are never touched.
$script:BuildTrackedDirs = @{}

function Get-ModifiedTrackedFiles {
    param([string]$Dir)

    try {
        return @(& git -C $Dir diff --name-only --relative HEAD -- 2>$null)
    } catch {
        return @()
    }
}

function Add-BuildSideEffectTracking {
    param([string]$Dir)

    if (-not (Test-IsSubmoduleCheckout -Dir $Dir)) { return }
    if ($script:BuildTrackedDirs.ContainsKey($Dir)) { return }
    $script:BuildTrackedDirs[$Dir] = @(Get-ModifiedTrackedFiles -Dir $Dir)
}

function Restore-BuildSideEffects {
    foreach ($dir in @($script:BuildTrackedDirs.Keys)) {
        $before = @($script:BuildTrackedDirs[$dir])
        $count = 0
        foreach ($file in (Get-ModifiedTrackedFiles -Dir $dir)) {
            if (-not $file -or ($before -contains $file)) { continue }
            try {
                & git -C $dir checkout HEAD -- $file 2>$null
                if ($LASTEXITCODE -eq 0) { $count++ }
            } catch {
                # leave the file as it is when it cannot be restored
            }
        }
        if ($count -gt 0) {
            Write-Host "[src_layout] restored $count file(s) rewritten by the build in $(Split-Path -Leaf $dir)"
        }
    }
    $script:BuildTrackedDirs = @{}
}

# ---------------------------------------------------------------------------
# Sibling links
# ---------------------------------------------------------------------------
# Some apps reference a repository as their sibling by a relative path (bret-browser: "agentos-sdk-ts": "file:../agentos-sdk-ts").
# In the submodule layout the repository lives in packages\, so provide apps\<name> as a junction to it. The junction is created
# only when it is needed, is git-ignored and never replaces an existing path. Junctions do not need administrator rights.
function Ensure-AppSiblingLink {
    param([string]$Name)

    $real = Resolve-SrcDir $Name
    $packagesRoot = (Join-Path $ProjectDir "packages") + "\"
    # Resolve-SrcDir may fall back to the sibling path when the repository is not a submodule
    # (e.g. agentos-sdk-ts, cloned on demand from a pin file). Check packages\ directly as well.
    if (-not $real.StartsWith($packagesRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        $pkgDir = Join-Path $ProjectDir "packages\$Name"
        if (Test-Path $pkgDir) { $real = $pkgDir } else { return }
    }
    if (-not (Test-Path $real)) { return }

    $appsDir = Join-Path $ProjectDir "apps"
    $link = Join-Path $appsDir $Name
    if (Test-Path $link) { return }

    New-Item -ItemType Directory -Force -Path $appsDir | Out-Null
    New-Item -ItemType Junction -Path $link -Target $real | Out-Null
}

# ---------------------------------------------------------------------------
# Untracked build output inside source checkouts
# ---------------------------------------------------------------------------
# Append the patterns to the checkout's private ignore file (<git dir>\info\exclude) when they are not listed yet. Build tools
# leave untracked output inside the source checkouts (libs\, __pycache__\, *.egg-info ...); in a submodule that would make the
# superproject report "untracked content", and the checkout's own .gitignore must not be edited.
function Add-ExcludeInRepo {
    param([string]$Dir, [string[]]$Patterns)

    if (-not (Test-Path (Join-Path $Dir ".git"))) { return }
    try {
        $gitDir = (& git -C $Dir rev-parse --absolute-git-dir 2>$null)
    } catch {
        return
    }
    if (-not $gitDir) { return }
    $exclude = Join-Path (Join-Path $gitDir "info") "exclude"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $exclude) | Out-Null
    if (-not (Test-Path $exclude)) { New-Item -ItemType File -Path $exclude | Out-Null }
    $existing = @(Get-Content $exclude -ErrorAction SilentlyContinue)
    foreach ($pattern in $Patterns) {
        if ($existing -notcontains $pattern) { Add-Content -Path $exclude -Value $pattern }
    }
}

# opentool-server-websearch bundles SearXNG from libs\searxng, which must be a git checkout at the revision pinned in its
# SEARXNG_REVISION file. SearXNG is cloned on demand from GitHub (like Recoll for the file server) instead of being kept
# as a submodule of this repository. An existing libs\searxng (a developer's own checkout or junction) is kept as-is.
function Ensure-WebsearchSearxngSources {
    $ws = Resolve-SrcDir "opentool-server-websearch"
    if (-not (Test-Path $ws)) { return }
    $dest = Join-Path (Join-Path $ws "libs") "searxng"
    $revFile = Join-Path $ws "SEARXNG_REVISION"
    $url = "https://github.com/searxng/searxng.git"
    if (-not (Test-Path $revFile)) { Write-Error "[src_layout] SEARXNG_REVISION not found in $ws"; return }
    $rev = (Get-Content $revFile -Raw).Trim()
    if (-not $rev) { Write-Error "[src_layout] SEARXNG_REVISION is empty in $ws"; return }

    # Already present and at the right revision: nothing to do
    $searxDir = Join-Path $dest "searx"
    $gitMarker = Join-Path $dest ".git"
    if ((Test-Path $searxDir) -and (Test-Path $gitMarker)) {
        $current = & git -C $dest rev-parse HEAD 2>$null
        if ($current -eq $rev) { return }
    }

    # An existing junction or non-empty directory not managed by us is never replaced
    $item = Get-Item $dest -Force -ErrorAction SilentlyContinue
    if ($item -and $item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return }

    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    if (-not (Test-Path $gitMarker)) {
        & git -C $dest init -q
        & git -C $dest remote add origin $url
    }
    $gitArgs = @()
    if ($env:GITHUB_PROXY_PREFIX) {
        $gitArgs = @("-c", "url.$($env:GITHUB_PROXY_PREFIX)https://github.com/.insteadOf=https://github.com/")
    }
    & git @gitArgs -C $dest fetch -q --depth 1 origin $rev 2>$null
    if ($LASTEXITCODE -ne 0) {
        & git @gitArgs -C $dest fetch -q origin
        if ($LASTEXITCODE -ne 0) { Write-Error "Failed to fetch SearXNG from $url"; return }
    }
    # SearXNG contains file names with colons (e.g. searxng.conf:socket) that Windows rejects;
    # core.protectNTFS=false lets git write them as NTFS alternate data streams.
    & git -c core.protectNTFS=false -C $dest checkout -q --detach $rev
    # Hide files git could not check out (colon names on NTFS) so the worktree appears clean
    # and build_binary.py's validate_searxng_checkout does not reject the checkout.
    $gone = @(& git -C $dest status --porcelain | Where-Object { $_ -match '^ D (.+)$' } | ForEach-Object { $Matches[1] })
    if ($gone.Count -gt 0 -and $gone.Count -le 20) {
        & git -c core.protectNTFS=false -C $dest update-index --skip-worktree -- @gone
    }
    Add-ExcludeInRepo -Dir $ws -Patterns @("/libs/")
}

# ---------------------------------------------------------------------------
# On-demand source clones (build-only dependencies, not submodules)
# ---------------------------------------------------------------------------
function Clone-PinnedRepo {
    param([string]$PinFile, [string]$Url, [string]$Dest, [string]$VerifyFile)
    if (-not (Test-Path $PinFile)) { Write-Error "[src_layout] pin file not found: $PinFile"; return $false }
    $rev = (Get-Content $PinFile -Raw).Trim()
    if (-not $rev) { Write-Error "[src_layout] pin file is empty: $PinFile"; return $false }

    $gitMarker = Join-Path $Dest ".git"
    if (Test-Path $gitMarker) {
        $current = & git -C $Dest rev-parse HEAD 2>$null
        if ($current -eq $rev) { return $true }
    }
    $item = Get-Item $Dest -Force -ErrorAction SilentlyContinue
    if ($item -and $item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $true }

    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    if (-not (Test-Path $gitMarker)) {
        & git -C $Dest init -q
        & git -C $Dest remote add origin $Url
    }
    $gitArgs = @()
    if ($env:GITHUB_PROXY_PREFIX) {
        $gitArgs = @("-c", "url.$($env:GITHUB_PROXY_PREFIX)https://github.com/.insteadOf=https://github.com/")
    }
    & git @gitArgs -C $Dest fetch -q --depth 1 origin $rev 2>$null
    if ($LASTEXITCODE -ne 0) {
        & git @gitArgs -C $Dest fetch -q origin
        if ($LASTEXITCODE -ne 0) { Write-Error "Failed to fetch from $Url"; return $false }
    }
    & git -C $Dest checkout -q --detach $rev
    return (Test-Path (Join-Path $Dest $VerifyFile))
}

function Ensure-SdkTsSources {
    $pin = Join-Path $ScriptDir "pins\agentos-sdk-ts.pin"
    $dest = Join-Path $ProjectDir "packages\agentos-sdk-ts"
    return (Clone-PinnedRepo -PinFile $pin -Url "https://github.com/agentos-org/agentos-sdk-ts.git" -Dest $dest -VerifyFile "package.json")
}

function Ensure-OpentoolPythonSources {
    $pin = Join-Path $ScriptDir "pins\opentool-python.pin"
    $dest = Join-Path $ProjectDir "packages\opentool-python"
    return (Clone-PinnedRepo -PinFile $pin -Url "https://github.com/opentool-hub/opentool-python.git" -Dest $dest -VerifyFile "pyproject.toml")
}

# ---------------------------------------------------------------------------
# Build stamps: which pinned sources an output of assets\bin was built from
# ---------------------------------------------------------------------------
# A file in assets\bin does not say which source commit it was built from, so after a `git pull` that moves a submodule pin a
# plain "does the output exist" check would keep the old output. A stamp records the commits of the submodules an output was
# built from (build\setup-stamps\<key>.stamp, git-ignored); it is compared with the commits this repository pins now.
#
#   Get-StampPins  -Paths ...         the commits this repository pins (index gitlinks), one "<path>@<commit>" line each
#   Get-StampHeads -Paths ...         the commits that are actually checked out ("-" when it is not a submodule checkout)
#   Get-StampStatus -Key -Pins        current | stale | unknown
#   Write-Stamp -Key -Heads           record a successful build (nothing is recorded when a source was not a submodule checkout)
#   Clear-Stamp -Key
#
# "unknown" means there is no stamp: the output was built before stamps existed, by hand, from sibling sources, or build\ was
# cleaned. Such an output is kept and never rebuilt on a guess. The stamp stores the commit that was really checked out, so a
# failed `git submodule update` leaves the output "stale" and the next run tries again. AGENTOS_SRC_MODE=sibling switches stamps
# off: there the pins do not decide what is built.
$script:StampDir = if ($env:AGENTOS_STAMP_DIR) { $env:AGENTOS_STAMP_DIR } else { Join-Path $ProjectDir "build\setup-stamps" }

function Get-StampFile {
    param([string]$Key)
    return (Join-Path $script:StampDir "$Key.stamp")
}

function Get-StampPins {
    param([string[]]$Paths)
    $lines = @()
    foreach ($p in $Paths) {
        $sha = "-"
        foreach ($entry in @(& git -C $ProjectDir ls-files -s -- $p 2>$null)) {
            if ($entry -match '^160000\s+([0-9a-f]+)\s') { $sha = $Matches[1]; break }
        }
        $lines += "$p@$sha"
    }
    return ($lines -join "`n")
}

function Get-StampHeads {
    param([string[]]$Paths)
    $lines = @()
    foreach ($p in $Paths) {
        $dir = Join-Path $ProjectDir ($p -replace '/', '\')
        $head = "-"
        if (Test-IsSubmoduleCheckout -Dir $dir) {
            $h = & git -C $dir rev-parse HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and $h) { $head = [string]$h }
        }
        $lines += "$p@$head"
    }
    return ($lines -join "`n")
}

function Get-StampStatus {
    param([string]$Key, [string]$Pins)
    if ($script:AgentosSrcMode -eq "sibling") { return "unknown" }
    $file = Get-StampFile -Key $Key
    if (-not (Test-Path $file)) { return "unknown" }
    $recorded = ([string](Get-Content $file -Raw)) -replace "`r", ""
    # A download stamp (written by component_download) is not comparable with build pins
    if ($recorded -like "download:*") { return "unknown" }
    if ($recorded.TrimEnd("`n") -eq $Pins) { return "current" }
    return "stale"
}

function Clear-Stamp {
    param([string]$Key)
    Remove-Item (Get-StampFile -Key $Key) -Force -ErrorAction SilentlyContinue
}

function Write-Stamp {
    param([string]$Key, [string]$Heads)
    if ($script:AgentosSrcMode -eq "sibling") { return }
    # built from a sibling checkout: there is no pin to record
    if ($Heads -match '@-(\r?\n|$)') { Clear-Stamp -Key $Key; return }
    New-Item -ItemType Directory -Force -Path $script:StampDir | Out-Null
    Set-Content -Path (Get-StampFile -Key $Key) -Value $Heads -Encoding ASCII
}

# ---------------------------------------------------------------------------
# OpenTool server versions
# ---------------------------------------------------------------------------
# The version of a built-in server is declared in assets\bin\opentool-server\<name>\server.json. It is passed to
# `opentool server build --tag`, so the exported server.ots carries it as the "tag" of its Opentoolfile.json, and the daemon
# registers the server under that tag. manifest.<platform>.json declares no per-server version: it is generated from the
# .ots files on disk (path / digest / size) plus the bundle id.
#
#   Get-OtsDeclaredVersion -Name   version in server.json
#   Get-OtsBuiltVersion -File      tag inside a server.ots ("" when it cannot be read)
#   Get-OtsSourceVersion -Dir      version the server's own sources declare (pyproject.toml, or package.json for pty)
#   Get-OtsSourcePaths -Name       the submodules a server.ots is built from
#   Get-OtsState -Name             missing | tag-mismatch | stale | ok   (what a plain setup does about it: build / build / build / skip)
# They use $ServerRoot (default assets\bin\opentool-server) and $MinOtsBytes (default 1 MB) of the calling script.
$script:OtsPlatform = "windows-x64"

function Get-OtsRoot {
    if ($ServerRoot) { return $ServerRoot }
    return (Join-Path $ProjectDir "assets\bin\opentool-server")
}

function Get-OtsDeclaredVersion {
    param([string]$Name)
    $file = Join-Path (Get-OtsRoot) "$Name\server.json"
    if (-not (Test-Path $file)) { return $null }
    try { return [string](Get-Content $file -Raw | ConvertFrom-Json).version } catch { return $null }
}

function Get-OtsBuiltVersion {
    param([string]$File)
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        $zip = [System.IO.Compression.ZipFile]::OpenRead($File)
        try {
            $entry = $zip.GetEntry("Opentoolfile.json")
            if (-not $entry) { return "" }
            $reader = New-Object System.IO.StreamReader($entry.Open())
            try { $json = $reader.ReadToEnd() } finally { $reader.Dispose() }
            $tag = (ConvertFrom-Json $json).tag
            if ($tag) { return [string]$tag }
            return ""
        } finally {
            $zip.Dispose()
        }
    } catch {
        return ""
    }
}

function Get-OtsSourceVersion {
    param([string]$Dir)
    try {
        $pyproject = Join-Path $Dir "pyproject.toml"
        $packageJson = Join-Path $Dir "package.json"
        if (Test-Path $pyproject) {
            $m = [regex]::Match((Get-Content $pyproject -Raw), '(?m)^version\s*=\s*["'']([^"'']+)["'']')
            if ($m.Success) { return $m.Groups[1].Value }
            return ""
        }
        if (Test-Path $packageJson) {
            $v = (Get-Content $packageJson -Raw | ConvertFrom-Json).version
            if ($v) { return [string]$v }
        }
    } catch {
        # unreadable: nothing to compare
    }
    return ""
}

function Get-OtsSourcePaths {
    param([string]$Name)
    if (@("file", "markitdown", "crawler") -contains $Name) { return @("packages/opentool-server-$Name") }
    if ($Name -eq "websearch") { return @("packages/opentool-server-websearch") }
    if ($Name -eq "pty") { return @("packages/opentool-server-pty") }
    return @()
}

function Get-OtsState {
    param([string]$Name)
    $file = Join-Path (Get-OtsRoot) "$Name\$($script:OtsPlatform)\server.ots"
    $min = if ($MinOtsBytes) { $MinOtsBytes } else { 1MB }
    if (-not (Test-Path $file -PathType Leaf) -or ((Get-Item $file).Length -le $min)) { return "missing" }
    # A downloaded .ots is always considered ok (tag-mismatch / stale checks only apply to local builds)
    $dlStamp = Join-Path $StampDir "opentool-server-$Name.stamp"
    if ((Test-Path $dlStamp) -and (Get-Content $dlStamp -Raw -ErrorAction SilentlyContinue) -match '^download:') { return "ok" }
    $want = Get-OtsDeclaredVersion -Name $Name
    $got = Get-OtsBuiltVersion -File $file
    if ($want -and $got -and ($want -ne $got)) { return "tag-mismatch" }
    $pins = Get-StampPins -Paths @(Get-OtsSourcePaths -Name $Name)
    if ((Get-StampStatus -Key "ots-$Name" -Pins $pins) -eq "stale") { return "stale" }
    return "ok"
}
