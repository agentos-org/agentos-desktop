# upload_installers.ps1
# Upload macOS (.dmg) and/or Windows (.exe) installers to a formal release
# on the git forge (GitHub or Gitea). Designed to be run after build_windows.ps1
# or when both installers are available on the same machine.
#
# Usage: powershell -ExecutionPolicy Bypass -File scripts\upload_installers.ps1 [options]
#   -Tag <name>          Release tag (default: v<version> from pubspec.yaml)
#   -Dmg <path>          Path to the macOS DMG installer
#   -Exe <path>          Path to the Windows EXE installer
#   -Repo <owner/repo>   Target repository (default: inferred from git remote)
#   -Token <token>       API token for Gitea (or set GITEA_TOKEN env var)
#   -DryRun              Show what would be uploaded without actually uploading
#   -CreateRelease       Create the release if it does not exist (default: error when missing)
#   -Help                Show this help
#
# When -Dmg / -Exe are not specified, the script auto-detects the Windows
# installer in dist\<version>\:
#   Windows: dist\<version>\AgentOSDesktop_Windows_x64_v<version>.exe
#
# Both -Dmg and -Exe can be specified together to upload both installers
# in a single invocation (e.g. when both files are available on the same machine).
#
# Examples:
#   # Auto-detect (run on Windows after build_windows.ps1):
#   .\scripts\upload_installers.ps1 -Token $env:GITEA_TOKEN
#
#   # Specify both installers explicitly:
#   .\scripts\upload_installers.ps1 -Dmg C:\builds\AgentOS.dmg -Exe C:\builds\AgentOS.exe -Token xxx
#
#   # Upload to a specific tag:
#   .\scripts\upload_installers.ps1 -Tag v1.0.0 -Exe .\AgentOS.exe -Token xxx

param(
    [string]$Tag = "",
    [string]$Dmg = "",
    [string]$Exe = "",
    [string]$Repo = "",
    [string]$Token = "",
    [switch]$DryRun,
    [switch]$CreateRelease,
    [switch]$Help
)

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
chcp 65001 | Out-Null

$ErrorActionPreference = "Stop"

# ============================================================================
# Global variables
# ============================================================================
$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
Push-Location $ProjectDir

# ============================================================================
# Help
# ============================================================================
if ($Help) {
    Write-Host "Usage: upload_installers.ps1 [options]"
    Write-Host "  -Tag <name>          Release tag (default: v<version> from pubspec.yaml)"
    Write-Host "  -Dmg <path>          Path to the macOS DMG installer"
    Write-Host "  -Exe <path>          Path to the Windows EXE installer"
    Write-Host "  -Repo <owner/repo>   Target repository (default: inferred from git remote)"
    Write-Host "  -Token <token>       API token for Gitea (or set GITEA_TOKEN env var)"
    Write-Host "  -DryRun              Show what would be uploaded without actually uploading"
    Write-Host "  -CreateRelease       Create the release if it does not exist"
    Write-Host "  -Help                Show this help"
    Write-Host ""
    Write-Host "When -Dmg / -Exe are not specified, the script auto-detects the Windows"
    Write-Host "installer in dist\<version>\AgentOSDesktop_Windows_x64_v<version>.exe"
    Write-Host ""
    Write-Host "Examples:"
    Write-Host "  # Auto-detect (run on Windows after build_windows.ps1):"
    Write-Host "  .\scripts\upload_installers.ps1 -Token `$env:GITEA_TOKEN"
    Write-Host ""
    Write-Host "  # Specify both installers explicitly:"
    Write-Host "  .\scripts\upload_installers.ps1 -Dmg C:\builds\AgentOS.dmg -Exe C:\builds\AgentOS.exe -Token xxx"
    Pop-Location
    exit 0
}

# ============================================================================
# Utility functions
# ============================================================================
function Log-Upload  { param([string]$Msg) Write-Host "[upload] $Msg" }
function Log-UWarn   { param([string]$Msg) Write-Host "[upload][WARN] $Msg" -ForegroundColor Yellow }
function Log-UError  { param([string]$Msg) Write-Host "[upload][ERROR] $Msg" -ForegroundColor Red }

function Get-Sha256 {
    param([string]$FilePath)
    (Get-FileHash -Path $FilePath -Algorithm SHA256).Hash.ToLower()
}

function Get-FileSizeHuman {
    param([long]$Bytes)
    if ($Bytes -ge 1073741824) { return "{0:N2} GB" -f ($Bytes / 1073741824) }
    if ($Bytes -ge 1048576)    { return "{0:N1} MB" -f ($Bytes / 1048576) }
    return "{0:N1} KB" -f ($Bytes / 1024)
}

# ============================================================================
# Read version from pubspec.yaml
# ============================================================================
$PubspecPath = Join-Path $ProjectDir "pubspec.yaml"
$Version = ""
$ShortVersion = ""
Get-Content $PubspecPath -Encoding UTF8 | ForEach-Object {
    if ($_ -match '^\s*version:\s*(.+)') {
        $Version = $Matches[1].Trim().Trim("'", '"')
    }
}

if (-not $Version) {
    Log-UError "Cannot read version from pubspec.yaml"
    Pop-Location
    exit 1
}

$ShortVersion = ($Version -split '\+')[0]

# Default tag
if (-not $Tag) { $Tag = "v$ShortVersion" }

# ============================================================================
# Auto-detect installer paths when not specified
# ============================================================================
$DistDir = Join-Path $ProjectDir "dist\$ShortVersion"

if (-not $Dmg -and -not $Exe) {
    # No explicit paths: auto-detect the Windows installer
    $ExeCandidate = Join-Path $DistDir "AgentOSDesktop_Windows_x64_v${ShortVersion}.exe"
    if (Test-Path $ExeCandidate) {
        $Exe = $ExeCandidate
        Log-Upload "Auto-detected Windows EXE: $Exe"
    } else {
        Log-UError "No Windows EXE found at: $ExeCandidate"
        Write-Host "        Build the installer first (.\scripts\build_windows.ps1) or specify -Exe <path>"
        Pop-Location
        exit 1
    }
}

# Validate that at least one file is specified and exists
$UploadFiles = @()
$UploadLabels = @()

if ($Dmg) {
    if (-not (Test-Path $Dmg)) {
        Log-UError "DMG file does not exist: $Dmg"
        Pop-Location
        exit 1
    }
    $UploadFiles += (Resolve-Path $Dmg).Path
    $UploadLabels += "macOS DMG"
}

if ($Exe) {
    if (-not (Test-Path $Exe)) {
        Log-UError "EXE file does not exist: $Exe"
        Pop-Location
        exit 1
    }
    $UploadFiles += (Resolve-Path $Exe).Path
    $UploadLabels += "Windows EXE"
}

if ($UploadFiles.Count -eq 0) {
    Log-UError "No installer files to upload. Specify -Dmg and/or -Exe"
    Pop-Location
    exit 1
}

# ============================================================================
# Detect repository and forge type (defaults to GitHub)
# ============================================================================
. (Join-Path $ScriptDir "lib\forge_config.ps1")
Initialize-ForgeConfig
$Repo = Get-InstallersRepo -CliOverride $Repo
$Token = Get-ResolvedGiteaToken -CliOverride $Token
$ForgeType = $script:ForgeType
$ForgeWebBase = $script:ForgeWebBase
$ForgeApiBase = $script:ForgeApiBase

# ============================================================================
# Print plan
# ============================================================================
Write-Host ""
Log-Upload "Forge:          $ForgeType ($ForgeWebBase)"
Log-Upload "Repository:     $Repo"
Log-Upload "Release tag:    $Tag"
Log-Upload "Create release: $CreateRelease"
Log-Upload "Dry run:        $DryRun"
Log-Upload "Files to upload:"
for ($i = 0; $i -lt $UploadFiles.Count; $i++) {
    $f = $UploadFiles[$i]
    $fInfo = Get-Item $f
    $fHash = Get-Sha256 $f
    $fSize = Get-FileSizeHuman $fInfo.Length
    Write-Host ("  {0,-14} {1} ({2}, sha256:{3})" -f $UploadLabels[$i], $fInfo.Name, $fSize, $fHash)
}
Write-Host ""

# ============================================================================
# Dry run
# ============================================================================
if ($DryRun) {
    Log-Upload "Dry run: skipping upload"
    Pop-Location
    exit 0
}

# ============================================================================
# Check prerequisites
# ============================================================================
if ($ForgeType -eq "github") {
    if (-not (Get-Command "gh" -ErrorAction SilentlyContinue)) {
        Log-UError "gh CLI is required for uploading to GitHub. Install it from https://cli.github.com/"
        Pop-Location
        exit 1
    }
    $ghAuth = & gh auth status 2>&1
    if ($LASTEXITCODE -ne 0) {
        Log-UError "gh CLI is not authenticated. Run: gh auth login"
        Pop-Location
        exit 1
    }
} elseif ($ForgeType -eq "gitea") {
    if (-not $Token) {
        Log-UError "Gitea API token is required. Set GITEA_TOKEN env var or use -Token <token>"
        Write-Host "        Create one at: $ForgeWebBase/user/settings/applications"
        Pop-Location
        exit 1
    }
    try {
        $resp = Invoke-WebRequest -Uri "$ForgeApiBase/user" -Headers @{ "Authorization" = "token $Token" } -UseBasicParsing -ErrorAction Stop
        if ($resp.StatusCode -ne 200) {
            Log-UError "Gitea token verification failed (HTTP $($resp.StatusCode)). Check your token."
            Pop-Location
            exit 1
        }
    } catch {
        Log-UError "Gitea token verification failed: $_"
        Pop-Location
        exit 1
    }
}

# ============================================================================
# Gitea API helpers
# ============================================================================
function Gitea-GetReleaseId {
    param([string]$TagName)
    try {
        $r = Invoke-RestMethod -Uri "$ForgeApiBase/repos/$Repo/releases/tags/$TagName" `
            -Headers @{ "Authorization" = "token $Token" } -Method Get -ErrorAction Stop
        return $r.id
    } catch {
        return $null
    }
}

function Gitea-CreateRelease {
    param([string]$TagName)
    $body = @{
        tag_name = $TagName
        name     = "AgentOS Desktop $TagName"
        body     = "AgentOS Desktop $TagName release installers.`nUploaded: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
    } | ConvertTo-Json
    try {
        $r = Invoke-RestMethod -Uri "$ForgeApiBase/repos/$Repo/releases" `
            -Headers @{ "Authorization" = "token $Token"; "Content-Type" = "application/json" } `
            -Method Post -Body $body -ErrorAction Stop
        return $r.id
    } catch {
        return $null
    }
}

function Gitea-DeleteAsset {
    param([string]$ReleaseId, [string]$AssetName)
    try {
        $assets = Invoke-RestMethod -Uri "$ForgeApiBase/repos/$Repo/releases/$ReleaseId/assets" `
            -Headers @{ "Authorization" = "token $Token" } -Method Get -ErrorAction Stop
        $target = $assets | Where-Object { $_.name -eq $AssetName } | Select-Object -First 1
        if ($target) {
            Invoke-RestMethod -Uri "$ForgeApiBase/repos/$Repo/releases/$ReleaseId/assets/$($target.id)" `
                -Headers @{ "Authorization" = "token $Token" } -Method Delete -ErrorAction Stop
            Log-Upload "Deleted existing asset: $AssetName"
        }
    } catch {
        # Ignore errors during asset deletion
    }
}

function Gitea-UploadAsset {
    param([string]$ReleaseId, [string]$FilePath)
    $fileName = Split-Path $FilePath -Leaf
    $uri = "$ForgeApiBase/repos/$Repo/releases/$ReleaseId/assets?name=$fileName"

    # Use curl for large file upload (Invoke-RestMethod loads the entire file into memory)
    if (Get-Command "curl.exe" -ErrorAction SilentlyContinue) {
        $httpCode = & curl.exe -s -o NUL -w "%{http_code}" `
            -X POST `
            -H "Authorization: token $Token" `
            -F "attachment=@$FilePath" `
            $uri
        if ($httpCode -ne "201") {
            Log-UWarn "Upload of $fileName returned HTTP $httpCode"
            return $false
        }
        return $true
    }

    # Fallback: Invoke-RestMethod multipart upload
    $boundary = [System.Guid]::NewGuid().ToString()
    $fileBytes = [System.IO.File]::ReadAllBytes($FilePath)
    $encoding = [System.Text.Encoding]::GetEncoding("iso-8859-1")

    $bodyLines = @(
        "--$boundary",
        "Content-Disposition: form-data; name=`"attachment`"; filename=`"$fileName`"",
        "Content-Type: application/octet-stream",
        "",
        $encoding.GetString($fileBytes),
        "--$boundary--"
    )
    $bodyStr = $bodyLines -join "`r`n"

    try {
        Invoke-RestMethod -Uri $uri `
            -Headers @{ "Authorization" = "token $Token" } `
            -Method Post `
            -ContentType "multipart/form-data; boundary=$boundary" `
            -Body $bodyStr `
            -ErrorAction Stop | Out-Null
        return $true
    } catch {
        Log-UWarn "Upload of $fileName failed: $_"
        return $false
    }
}

# ============================================================================
# Upload
# ============================================================================
if ($ForgeType -eq "github") {
    # ---- GitHub: use gh CLI ----
    $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    $ghView = & gh release view $Tag --repo $Repo 2>&1
    $ghViewExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEAP

    if ($ghViewExit -ne 0) {
        if ($CreateRelease) {
            Log-Upload "Release $Tag does not exist, creating..."
            & gh release create $Tag --repo $Repo `
                --title "AgentOS Desktop $Tag" `
                --notes "AgentOS Desktop $Tag release installers.`nUploaded: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
            if ($LASTEXITCODE -ne 0) {
                Log-UError "Failed to create release $Tag"
                Pop-Location
                exit 1
            }
            Log-Upload "Release created"
        } else {
            Log-UError "Release $Tag does not exist on $Repo."
            Write-Host "        Create it first, or use -CreateRelease to create it automatically."
            Pop-Location
            exit 1
        }
    }

    Log-Upload "Uploading $($UploadFiles.Count) installer(s) to release $Tag"
    for ($i = 0; $i -lt $UploadFiles.Count; $i++) {
        $f = $UploadFiles[$i]
        $fInfo = Get-Item $f
        $fSize = Get-FileSizeHuman $fInfo.Length
        Log-Upload "  Uploading $($UploadLabels[$i]): $($fInfo.Name) ($fSize)..."
        & gh release upload $Tag $f --repo $Repo --clobber
        if ($LASTEXITCODE -ne 0) {
            Log-UError "Failed to upload $($fInfo.Name)"
            Pop-Location
            exit 1
        }
        Log-Upload "  Done: $($fInfo.Name)"
    }

} elseif ($ForgeType -eq "gitea") {
    # ---- Gitea: use API ----
    $ReleaseId = Gitea-GetReleaseId -TagName $Tag
    if (-not $ReleaseId) {
        if ($CreateRelease) {
            Log-Upload "Release $Tag does not exist, creating..."
            $ReleaseId = Gitea-CreateRelease -TagName $Tag
            if (-not $ReleaseId) {
                Log-UError "Failed to create release $Tag on Gitea"
                Pop-Location
                exit 1
            }
            Log-Upload "Release created (id=$ReleaseId)"
        } else {
            Log-UError "Release $Tag does not exist on $Repo."
            Write-Host "        Create it first, or use -CreateRelease to create it automatically."
            Pop-Location
            exit 1
        }
    } else {
        Log-Upload "Release found (id=$ReleaseId)"
    }

    Log-Upload "Uploading $($UploadFiles.Count) installer(s) to release $Tag"
    for ($i = 0; $i -lt $UploadFiles.Count; $i++) {
        $f = $UploadFiles[$i]
        $fInfo = Get-Item $f
        $fSize = Get-FileSizeHuman $fInfo.Length
        $fName = $fInfo.Name
        Log-Upload "  Uploading $($UploadLabels[$i]): $fName ($fSize)..."
        Gitea-DeleteAsset -ReleaseId $ReleaseId -AssetName $fName
        $ok = Gitea-UploadAsset -ReleaseId $ReleaseId -FilePath $f
        if (-not $ok) {
            Log-UError "Failed to upload $fName"
            Pop-Location
            exit 1
        }
        Log-Upload "  Done: $fName"
    }
}

# ============================================================================
# Summary
# ============================================================================
Write-Host ""
Log-Upload "Upload completed successfully!"
Write-Host "  Release: $ForgeWebBase/$Repo/releases/tag/$Tag"
Write-Host "  Uploaded:"
for ($i = 0; $i -lt $UploadFiles.Count; $i++) {
    $f = $UploadFiles[$i]
    $fInfo = Get-Item $f
    $fHash = Get-Sha256 $f
    Write-Host ("    {0,-14} {1,-50} {2} bytes  sha256:{3}" -f $UploadLabels[$i], $fInfo.Name, $fInfo.Length, $fHash)
}
Write-Host ""
Log-Upload "The installers are now available for download at:"
Write-Host "  $ForgeWebBase/$Repo/releases/tag/$Tag"

Pop-Location
