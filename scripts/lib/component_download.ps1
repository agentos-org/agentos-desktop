# component_download.ps1
# Functions for downloading prebuilt components from a release, guided by components.lock.
# Dot-sourced by setup.ps1; not meant to be run directly.
#
# Requires: $ProjectDir, $ScriptDir, $StampDir, $Platform (from the calling script) and python3.
# Respects $env:GITHUB_PROXY_PREFIX for networks where github.com is slow or blocked.
# Respects $env:GITEA_TOKEN for authenticated downloads from Gitea/Forgejo instances.
#
# Lock file selection:
#   - When AGENTOS_FORGE=gitea and components.local.lock exists, it is used.
#   - Otherwise components.lock is used (the committed GitHub version).

# Source forge_config if not already loaded
if (-not $script:ForgeType) {
    . (Join-Path $ScriptDir "lib\forge_config.ps1")
    Initialize-ForgeConfig
}

$_LockFile = Get-ResolvedLockFile

# ---------------------------------------------------------------------------
# Test-LockAvailable: components.lock exists and its schemaVersion matches
# ---------------------------------------------------------------------------
function Test-LockAvailable {
    if (-not (Test-Path $_LockFile)) { return $false }
    try {
        $d = Get-Content $_LockFile -Raw | ConvertFrom-Json
        return ($d.schemaVersion -eq 1)
    } catch {
        return $false
    }
}

# ---------------------------------------------------------------------------
# Read-LockField <key> <field>: read a field from components.lock for the current platform
# ---------------------------------------------------------------------------
function Read-LockField {
    param([string]$Key, [string]$Field)
    try {
        $d = Get-Content $_LockFile -Raw | ConvertFrom-Json
        $plat = if ($script:DownloadPlatform) { $script:DownloadPlatform } else { $Platform }
        $entry = $d.components.$Key.$plat
        if ($entry) { return $entry.$Field }
    } catch {}
    return ""
}

# ---------------------------------------------------------------------------
# Read-LockTop <field>: read a top-level field from components.lock
# ---------------------------------------------------------------------------
function Read-LockTop {
    param([string]$Field)
    try {
        $d = Get-Content $_LockFile -Raw | ConvertFrom-Json
        return $d.$Field
    } catch {}
    return ""
}

# ---------------------------------------------------------------------------
# Get-ForgeBase: return the forge base URL from forge_config (.env) or default to github.com
# ---------------------------------------------------------------------------
$script:_forgeBaseCache = $null
function Get-ForgeBase {
    if ($script:_forgeBaseCache) { return $script:_forgeBaseCache }
    # Use the forge config (populated by forge_config.ps1 / .env), default to github.com
    if ($script:ForgeWebBase) {
        $script:_forgeBaseCache = $script:ForgeWebBase
    } else {
        $script:_forgeBaseCache = "https://github.com"
    }
    return $script:_forgeBaseCache
}

# ---------------------------------------------------------------------------
# Get-LockUrl <key>: construct the full download URL for a component
# ---------------------------------------------------------------------------
function Get-LockUrl {
    param([string]$Key)
    $repo = Read-LockTop "repository"
    $file = Read-LockField $Key "file"
    if (-not $file) { return "" }
    $base = Get-ForgeBase
    # releaseTag may be a plain string (legacy) or a per-platform dict.
    try {
        $d = Get-Content $_LockFile -Raw | ConvertFrom-Json
        $rt = $d.releaseTag
        $plat = if ($script:DownloadPlatform) { $script:DownloadPlatform } else { $Platform }
        if ($rt -is [string]) {
            $tag = $rt
        } else {
            $tag = $rt.$plat
        }
    } catch {
        $tag = ""
    }
    if (-not $tag) { return "" }
    # GITHUB_PROXY_PREFIX is only applied to github.com URLs
    if ($base -eq "https://github.com" -and $env:GITHUB_PROXY_PREFIX) {
        return "$($env:GITHUB_PROXY_PREFIX)${base}/${repo}/releases/download/${tag}/${file}"
    }
    return "${base}/${repo}/releases/download/${tag}/${file}"
}

# ---------------------------------------------------------------------------
# Test-ComponentUpToDate <key>: check if the downloaded component matches the lock
# ---------------------------------------------------------------------------
function Test-ComponentUpToDate {
    param([string]$Key)
    $expectedDigest = Read-LockField $Key "digest"
    if (-not $expectedDigest) { return $false }

    $stampKey = $Key -replace '/', '-'
    $stampFile = Join-Path $StampDir "$stampKey.stamp"
    if (-not (Test-Path $stampFile)) { return $false }
    $stampContent = (Get-Content $stampFile -Raw).Trim()
    return ($stampContent -eq "download:$expectedDigest")
}

# ---------------------------------------------------------------------------
# Invoke-ComponentDownload <key> <dest_dir>
# ---------------------------------------------------------------------------
function Invoke-ComponentDownload {
    param([string]$Key, [string]$DestDir)

    $file   = Read-LockField $Key "file"
    $digest = Read-LockField $Key "digest"
    $size   = Read-LockField $Key "size"
    $url    = Get-LockUrl $Key

    if (-not $file) {
        Write-Host "[download] No entry for $Key / $Platform in components.lock" -ForegroundColor Red
        return $false
    }
    if (-not $url) {
        Write-Host "[download] Cannot construct URL for $Key" -ForegroundColor Red
        return $false
    }

    $sizeMB = if ($size) { [math]::Floor([int64]$size / 1048576) } else { "?" }
    Write-Host "[download] ${Key}: $file ($sizeMB MB)"

    $tmpFile = Join-Path ([System.IO.Path]::GetTempPath()) "agentos-dl-$PID-$(Split-Path -Leaf $file)"
    $headers = @{}
    if ((Get-ForgeBase) -ne "https://github.com" -and $env:GITEA_TOKEN) {
        $headers["Authorization"] = "token $($env:GITEA_TOKEN)"
    }
    try {
        Invoke-WebRequest -Uri $url -OutFile $tmpFile -UseBasicParsing -Headers $headers
    } catch {
        Write-Host "[download] Failed to download $url`: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }

    # SHA-256 verification
    if ($digest) {
        $expectedHex = $digest -replace '^sha256:', ''
        $actualDigest = (Get-FileHash -Algorithm SHA256 -Path $tmpFile).Hash.ToLowerInvariant()
        if ($actualDigest -ne $expectedHex) {
            Write-Host "[download] SHA-256 mismatch for $Key`: expected $expectedHex, got $actualDigest" -ForegroundColor Red
            Remove-Item -Force $tmpFile -ErrorAction SilentlyContinue
            return $false
        }
        Write-Host "[download] SHA-256 verified: $actualDigest"
    }

    # Extract
    if ($file -match '\.(tar\.gz|tgz)$') {
        if (-not (Test-Path $DestDir)) { New-Item -ItemType Directory -Force -Path $DestDir | Out-Null }
        & tar xzf $tmpFile -C $DestDir --strip-components=1
    } elseif ($file -match '\.ots$') {
        $plat = if ($script:DownloadPlatform) { $script:DownloadPlatform } else { $Platform }
        $platDir = Join-Path $DestDir $plat
        if (-not (Test-Path $platDir)) { New-Item -ItemType Directory -Force -Path $platDir | Out-Null }
        Copy-Item $tmpFile (Join-Path $platDir "server.ots") -Force
    } elseif ($file -match '\.zip$') {
        if (-not (Test-Path $DestDir)) { New-Item -ItemType Directory -Force -Path $DestDir | Out-Null }
        Expand-Archive -Path $tmpFile -DestinationPath $DestDir -Force
    } else {
        Write-Host "[download] Unknown archive format: $file" -ForegroundColor Red
        Remove-Item -Force $tmpFile -ErrorAction SilentlyContinue
        return $false
    }

    Remove-Item -Force $tmpFile -ErrorAction SilentlyContinue

    # Write stamp
    $stampKey = $Key -replace '/', '-'
    if (-not (Test-Path $StampDir)) { New-Item -ItemType Directory -Force -Path $StampDir | Out-Null }
    "download:$digest" | Set-Content (Join-Path $StampDir "$stampKey.stamp") -Encoding ASCII

    Write-Host "[download] $Key installed to $DestDir"
    return $true
}

# ---------------------------------------------------------------------------
# Invoke-DownloadComponentGroup <key[]>
# ---------------------------------------------------------------------------
function Invoke-DownloadComponentGroup {
    param([string[]]$Keys)
    $failures = 0
    foreach ($key in $Keys) {
        if (Test-ComponentUpToDate $key) {
            Write-Host "[download] $key is up to date (skipping)"
            continue
        }
        $dest = if ($key -match '^opentool-server/(.+)$') {
            Join-Path $AssetsBin "opentool-server\$($Matches[1])"
        } else {
            Join-Path $AssetsBin $key
        }
        if (-not (Invoke-ComponentDownload $key $dest)) {
            $failures++
        }
    }
    return ($failures -eq 0)
}
