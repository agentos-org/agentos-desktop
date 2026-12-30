# forge_config.ps1
# Shared forge configuration loader for all publish/upload/download scripts.
#
# Determines the forge type (github or gitea), base URL, repository names,
# API token and the correct components lock file path.
#
# Configuration priority (highest to lowest):
#   1. CLI arguments (-Repo, -Token) passed by the calling script
#   2. Environment variables (AGENTOS_FORGE, AGENTOS_FORGE_URL, etc.)
#   3. scripts\.env file
#   4. Hardcoded defaults (GitHub / agentos-org)
#
# Usage (from a script that has already defined $ScriptDir and $ProjectDir):
#   . (Join-Path $ScriptDir "lib\forge_config.ps1")
#   Initialize-ForgeConfig
#   $lockFile = Get-ResolvedLockFile

# ---------------------------------------------------------------------------
# GitHub defaults
# ---------------------------------------------------------------------------
$script:_DefaultForgeType       = "github"
$script:_DefaultForgeWebBase    = "https://github.com"
$script:_DefaultPrebuildsRepo   = "agentos-org/agentos-desktop"
$script:_DefaultInstallersRepo  = "agentos-org/agentos-desktop"

# ---------------------------------------------------------------------------
# _LoadEnvFile: parse scripts\.env for AGENTOS_FORGE* and GITEA_TOKEN
# ---------------------------------------------------------------------------
$script:_forgeEnvLoaded = $false
function _LoadEnvFile {
    if ($script:_forgeEnvLoaded) { return }
    $script:_forgeEnvLoaded = $true

    # Clear any residual forge env vars from previous runs in this session
    # so that commenting out .env entries actually takes effect.
    Remove-Item Env:\AGENTOS_FORGE               -ErrorAction SilentlyContinue
    Remove-Item Env:\AGENTOS_FORGE_URL           -ErrorAction SilentlyContinue
    Remove-Item Env:\AGENTOS_FORGE_REPO          -ErrorAction SilentlyContinue
    Remove-Item Env:\AGENTOS_FORGE_PREBUILDS_REPO -ErrorAction SilentlyContinue
    Remove-Item Env:\GITEA_TOKEN                 -ErrorAction SilentlyContinue

    $envFile = Join-Path $ScriptDir ".env"
    if (-not (Test-Path $envFile)) { return }
    Get-Content $envFile -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if (-not $line -or $line.StartsWith('#')) { return }
        $eqIdx = $line.IndexOf('=')
        if ($eqIdx -lt 1) { return }
        $key = $line.Substring(0, $eqIdx)
        $val = $line.Substring($eqIdx + 1).Trim('"', "'", ' ')
        switch ($key) {
            'AGENTOS_FORGE'               { if (-not $env:AGENTOS_FORGE)               { $env:AGENTOS_FORGE = $val } }
            'AGENTOS_FORGE_URL'           { if (-not $env:AGENTOS_FORGE_URL)           { $env:AGENTOS_FORGE_URL = $val } }
            'AGENTOS_FORGE_REPO'          { if (-not $env:AGENTOS_FORGE_REPO)          { $env:AGENTOS_FORGE_REPO = $val } }
            'AGENTOS_FORGE_PREBUILDS_REPO' { if (-not $env:AGENTOS_FORGE_PREBUILDS_REPO) { $env:AGENTOS_FORGE_PREBUILDS_REPO = $val } }
            'GITEA_TOKEN'                 { if (-not $env:GITEA_TOKEN)                 { $env:GITEA_TOKEN = $val } }
        }
    }
}

# ---------------------------------------------------------------------------
# Initialize-ForgeConfig: populate $script:ForgeType, ForgeWebBase, ForgeApiBase
# ---------------------------------------------------------------------------
function Initialize-ForgeConfig {
    _LoadEnvFile

    $forge = $env:AGENTOS_FORGE
    if ($forge -and $forge -match '^gitea$') {
        $script:ForgeType    = "gitea"
        $script:ForgeWebBase = $env:AGENTOS_FORGE_URL
        if (-not $script:ForgeWebBase) {
            Write-Host "[forge] ERROR: AGENTOS_FORGE=gitea but AGENTOS_FORGE_URL is not set" -ForegroundColor Red
            exit 1
        }
        $script:ForgeApiBase = "$($script:ForgeWebBase)/api/v1"
    } else {
        $script:ForgeType    = $script:_DefaultForgeType
        $script:ForgeWebBase = $script:_DefaultForgeWebBase
        $script:ForgeApiBase = ""
    }
}

# ---------------------------------------------------------------------------
# Get-PrebuildsRepo [CliOverride]: return the repo for publish_components
# ---------------------------------------------------------------------------
function Get-PrebuildsRepo {
    param([string]$CliOverride = "")
    if ($CliOverride) { return $CliOverride }
    _LoadEnvFile
    if ($env:AGENTOS_FORGE_PREBUILDS_REPO) { return $env:AGENTOS_FORGE_PREBUILDS_REPO }
    return $script:_DefaultPrebuildsRepo
}

# ---------------------------------------------------------------------------
# Get-InstallersRepo [CliOverride]: return the repo for upload_installers
# ---------------------------------------------------------------------------
function Get-InstallersRepo {
    param([string]$CliOverride = "")
    if ($CliOverride) { return $CliOverride }
    _LoadEnvFile
    if ($env:AGENTOS_FORGE_REPO) { return $env:AGENTOS_FORGE_REPO }
    return $script:_DefaultInstallersRepo
}

# ---------------------------------------------------------------------------
# Get-ResolvedGiteaToken [CliOverride]
# ---------------------------------------------------------------------------
function Get-ResolvedGiteaToken {
    param([string]$CliOverride = "")
    if ($CliOverride) { return $CliOverride }
    _LoadEnvFile
    return $env:GITEA_TOKEN
}

# ---------------------------------------------------------------------------
# Get-ResolvedLockFile: return the path to the correct components lock file
# ---------------------------------------------------------------------------
function Get-ResolvedLockFile {
    $localLock = Join-Path $ProjectDir "components.local.lock"
    $mainLock  = Join-Path $ProjectDir "components.lock"
    if ($script:ForgeType -eq "gitea" -and (Test-Path $localLock)) {
        return $localLock
    }
    return $mainLock
}

# ---------------------------------------------------------------------------
# Get-PublishLockFile: return the lock file path for publish_components
# ---------------------------------------------------------------------------
function Get-PublishLockFile {
    if ($script:ForgeType -eq "gitea") {
        return (Join-Path $ProjectDir "components.local.lock")
    }
    return (Join-Path $ProjectDir "components.lock")
}
