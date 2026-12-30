# bump_submodule.ps1
# PowerShell counterpart of bump_submodule.sh: move the commit that a git submodule is pinned to forward to the tip of its
# configured branch (the `branch` entry in .gitmodules). The change is only staged, never committed, so you can review it first.
#
# Pins are deliberately not moved by `git pull`, scripts\setup.ps1 or scripts\build_assets.ps1: the superproject records exactly
# which commit of every app / server / package a build was made from. A pin moves here, by hand, and in scripts\build_windows.ps1
# only when a maintainer asks for it with -Bump: it then runs `bump_submodule.ps1 -All -Exclude ...` (never by default, and never
# with -SkipPull).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\bump_submodule.ps1 [-DryRun] [-Exclude <glob>,...] -All
#   powershell -ExecutionPolicy Bypass -File scripts\bump_submodule.ps1 [-DryRun] [-Exclude <glob>,...] <path-or-name> [<path-or-name> ...]
#
# Examples:
#   scripts\bump_submodule.ps1 cory-text
#   scripts\bump_submodule.ps1 packages/agentos_runtime packages/agentos-api
#   scripts\bump_submodule.ps1 -DryRun -All
#   scripts\bump_submodule.ps1 -All -Exclude "packages/opentool-server-*"
#
# -Exclude <glob>,... leaves the matching submodules alone: they are neither fetched nor initialised. A glob is a PowerShell wildcard
# matched against the submodule path or its last path component.
# The release script excludes what a release build never uses: packages/opentool-server-*.
#
# The options of bump_submodule.sh (--all, --dry-run, --exclude <glob>, --help) are accepted as well.
# A submodule that is not initialised yet is initialised first (shallow). One that cannot be updated (network, local changes that
# the new commit would overwrite) is reported and skipped: the others are still bumped, and the exit status is 1 at the end.
# Exit status: 0 = done, 1 = at least one submodule could not be bumped, 2 = usage error.
#
# Environment variables:
#   GITHUB_PROXY_PREFIX             prefix for github.com remotes (e.g. https://gh-proxy.com/), like in the build scripts
#   AGENTOS_SUBMODULE_MAX_ATTEMPTS  attempts of the fetch of one submodule (default 2)
#   AGENTOS_SUBMODULE_RETRY_DELAY   seconds to wait between two attempts (default 5)

# PositionalBinding = $false: only $Targets (explicit Position) takes unnamed arguments, so $Exclude cannot swallow a target.
[CmdletBinding(PositionalBinding = $false)]
param(
    [switch]$All,
    [switch]$DryRun,
    [switch]$Help,
    [string[]]$Exclude = @(),
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Targets = @()
)

# Native commands (git) write progress and errors to stderr: that must not become a terminating error. Every exit code is checked.
# This script runs in its own scope when build_windows.ps1 calls it, so the caller's preference is not changed.
$ErrorActionPreference = "Continue"

$ProjectDir = Split-Path -Parent $PSScriptRoot

# Submodules that contain file names git refuses to check out on Windows. They are updated with core.protectNTFS=false; the colon
# names end up as NTFS alternate data streams of their sibling files, which nothing here uses. Only trusted submodules may be
# listed. (SearXNG was the only entry and is no longer a submodule: cloned on demand by the websearch build.)
$NtfsRelaxedSubmodules = @()

function Show-Usage {
    $lines = Get-Content -LiteralPath $PSCommandPath | Select-Object -Skip 1
    foreach ($line in $lines) {
        if ($line -notmatch '^#') { break }
        Write-Host ($line -replace '^# ?', '')
    }
}

function Write-Err {
    param([string]$Message)
    Write-Host $Message -ForegroundColor Red
}

function Get-RelaxedArgs {
    param([string]$Rel)
    if ($NtfsRelaxedSubmodules -contains $Rel) { return @("-c", "core.protectNTFS=false") }
    return @()
}

# The files git cannot represent in the Windows worktree show up as deleted: mark them so the submodule is not reported as modified.
function Hide-UncheckoutableFiles {
    param([string]$Dir, [string]$Rel)
    $gone = @()
    foreach ($line in @(& git -C $Dir status --porcelain)) {
        if ("$line" -match '^ D (.+)$') { $gone += $Matches[1] }
    }
    if ($gone.Count -gt 0 -and $gone.Count -le 20) {
        $relaxedArgs = @(Get-RelaxedArgs $Rel)
        & git @relaxedArgs -C $Dir update-index --skip-worktree -- @gone
    }
}

# Test-Excluded: $true when the submodule path (or its last path component) matches one of the -Exclude wildcards
function Test-Excluded {
    param([string]$Rel, [string[]]$Patterns)
    $name = $Rel.Substring($Rel.LastIndexOf('/') + 1)
    foreach ($pattern in $Patterns) {
        if ($Rel -like $pattern -or $name -like $pattern) { return $true }
    }
    return $false
}

function Get-ShortHash {
    param([string]$Hash)
    if ($Hash.Length -gt 9) { return $Hash.Substring(0, 9) }
    return $Hash
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
$doAll = [bool]$All
$dry = [bool]$DryRun
$showHelp = [bool]$Help
$targetList = @()
$excludeList = @($Exclude | Where-Object { $_ })
$items = @($Targets)
for ($i = 0; $i -lt $items.Count; $i++) {
    $t = $items[$i]
    if (-not $t) { continue }
    if ($t -eq "--all") { $doAll = $true }
    elseif ($t -eq "--dry-run") { $dry = $true }
    elseif ($t -eq "--help" -or $t -eq "-h") { $showHelp = $true }
    elseif ($t -eq "--exclude") {
        if ($i + 1 -ge $items.Count) {
            Write-Err "[ERROR] --exclude needs a pattern (see -Help)"
            exit 2
        }
        $i++
        $excludeList += $items[$i]
    }
    elseif ($t.StartsWith("--exclude=")) { $excludeList += $t.Substring("--exclude=".Length) }
    elseif ($t.StartsWith("-")) {
        Write-Err "[ERROR] Unknown option: $t (see -Help)"
        exit 2
    }
    else { $targetList += $t }
}

if ($showHelp) {
    Show-Usage
    exit 0
}

if (-not (Test-Path (Join-Path $ProjectDir ".gitmodules"))) {
    Write-Err "[ERROR] No .gitmodules in $ProjectDir"
    exit 1
}

$allPaths = @()
foreach ($entry in @(& git -C $ProjectDir config -f .gitmodules --get-regexp '^submodule\..*\.path$')) {
    $parts = "$entry" -split ' ', 2
    if ($parts.Count -eq 2 -and $parts[1]) { $allPaths += $parts[1] }
}

# Expand the requested targets to submodule paths (a target may be the full path or just the last path component)
$selected = @()
if ($doAll) {
    $selected = $allPaths
} else {
    if ($targetList.Count -eq 0) {
        Write-Err "[ERROR] Nothing to bump: pass -All or one or more submodule paths/names (see -Help)"
        exit 2
    }
    foreach ($target in $targetList) {
        $wanted = $target.Replace('\', '/').TrimEnd('/')
        $found = $null
        foreach ($p in $allPaths) {
            if ($p -eq $wanted -or $p.Substring($p.LastIndexOf('/') + 1) -eq $wanted) {
                $found = $p
                break
            }
        }
        if (-not $found) {
            Write-Err "[ERROR] Not a submodule: $target"
            Write-Err "        Known submodules:"
            foreach ($p in $allPaths) { Write-Err "          $p" }
            exit 2
        }
        $selected += $found
    }
}

# github.com remotes go through a proxy prefix when GITHUB_PROXY_PREFIX is set (git's url.<base>.insteadOf rewrite)
$gitArgs = @()
if ($env:GITHUB_PROXY_PREFIX) {
    $gitArgs = @("-c", "url.$($env:GITHUB_PROXY_PREFIX)https://github.com/.insteadOf=https://github.com/")
}

$maxAttempts = 2
$retryDelay = 5
$parsed = 0
if ([int]::TryParse("$env:AGENTOS_SUBMODULE_MAX_ATTEMPTS", [ref]$parsed) -and $parsed -ge 1) { $maxAttempts = $parsed }
if ([int]::TryParse("$env:AGENTOS_SUBMODULE_RETRY_DELAY", [ref]$parsed) -and $parsed -ge 1) { $retryDelay = $parsed }

# ---------------------------------------------------------------------------
# Bump
# ---------------------------------------------------------------------------
$bumped = @()
$failed = @()
foreach ($rel in $selected) {
    if (Test-Excluded -Rel $rel -Patterns $excludeList) {
        Write-Host "[SKIP] $rel (excluded)"
        continue
    }

    $dir = Join-Path $ProjectDir ($rel -replace '/', [string][System.IO.Path]::DirectorySeparatorChar)

    $branchRaw = & git -C $ProjectDir config -f .gitmodules "submodule.$rel.branch" 2>$null
    $branch = "$branchRaw".Trim()
    if (-not $branch) { $branch = "main" }

    $oldRaw = & git -C $ProjectDir rev-parse ":$rel" 2>$null
    $oldExit = $LASTEXITCODE
    $old = "$oldRaw".Trim()
    if ($oldExit -ne 0 -or -not $old) {
        Write-Err "[ERROR] ${rel}: no commit is recorded for it in the index of this repository"
        $failed += $rel
        continue
    }

    if (-not (Test-Path (Join-Path $dir ".git"))) {
        Write-Host "[INFO] $rel is not initialised, fetching it first"
        $relaxedArgs = @(Get-RelaxedArgs $rel)
        & git @gitArgs @relaxedArgs -C $ProjectDir submodule update --init --depth 1 -- $rel
        if ($LASTEXITCODE -ne 0) {
            Write-Err "[ERROR] ${rel}: could not initialise it (see the git output above), skipped"
            $failed += $rel
            continue
        }
        if ($relaxedArgs.Count -gt 0) { Hide-UncheckoutableFiles -Dir $dir -Rel $rel }
    }

    $fetched = $false
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        & git @gitArgs -C $dir fetch --quiet --depth 1 origin $branch
        if ($LASTEXITCODE -eq 0) { $fetched = $true; break }
        if ($attempt -lt $maxAttempts) {
            Write-Host "[WARN] ${rel}: fetch of branch '$branch' failed ($attempt/$maxAttempts), retrying in ${retryDelay}s" -ForegroundColor Yellow
            Start-Sleep -Seconds $retryDelay
        }
    }
    if (-not $fetched) {
        Write-Err "[ERROR] ${rel}: could not fetch branch '$branch', skipped"
        $failed += $rel
        continue
    }

    $newRaw = & git -C $dir rev-parse FETCH_HEAD 2>$null
    $newExit = $LASTEXITCODE
    $new = "$newRaw".Trim()
    if ($newExit -ne 0 -or -not $new) {
        Write-Err "[ERROR] ${rel}: could not resolve the fetched commit, skipped"
        $failed += $rel
        continue
    }

    $oldShort = Get-ShortHash $old
    $newShort = Get-ShortHash $new
    if ($old -eq $new) {
        Write-Host "[OK]   $rel is already at the tip of '$branch' ($newShort)"
        continue
    }

    $subjectRaw = & git -C $dir log -1 --format=%s FETCH_HEAD 2>$null
    $subject = "$subjectRaw".Trim()
    if ($dry) {
        Write-Host "[DRY]  $rel ($branch): $oldShort -> $newShort  $subject"
        continue
    }

    $relaxedArgs = @(Get-RelaxedArgs $rel)
    & git @relaxedArgs -C $dir checkout --quiet FETCH_HEAD
    if ($LASTEXITCODE -ne 0) {
        Write-Err "[ERROR] ${rel}: could not check out $newShort (local changes that it would overwrite?), skipped"
        $failed += $rel
        continue
    }
    if ($relaxedArgs.Count -gt 0) { Hide-UncheckoutableFiles -Dir $dir -Rel $rel }

    & git -C $ProjectDir add -- $rel
    if ($LASTEXITCODE -ne 0) {
        Write-Err "[ERROR] ${rel}: could not stage the new pin, skipped"
        $failed += $rel
        continue
    }
    $bumped += $rel.Substring($rel.LastIndexOf('/') + 1)
    Write-Host "[BUMP] $rel ($branch): $oldShort -> $newShort  $subject"
}

if ($bumped.Count -gt 0 -and -not $dry) {
    Write-Host ""
    Write-Host "[INFO] The new pins are staged. Review with 'git diff --cached --submodule', then commit, for example:"
    Write-Host "         git commit -m `"chore: bump $($bumped -join ' ')`""
}

# An explicit exit code: $LASTEXITCODE would otherwise be that of the last native command (git config exits with 1 for a missing key)
if ($failed.Count -gt 0) {
    Write-Host ""
    Write-Err "[ERROR] These submodules could not be bumped: $($failed -join ' ')"
    exit 1
}
exit 0
