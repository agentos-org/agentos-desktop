<#
.SYNOPSIS
    Package the built components from assets\bin, upload them as GitHub release assets
    and generate/update components.lock. PowerShell counterpart of publish_components.sh.

.PARAMETER Tag
    Release tag (default: components/v<YYYY-MM-DD>).
.PARAMETER DryRun
    Package and compute digests, do not upload or modify components.lock.
.PARAMETER Platform
    Only package the specified platform (default: windows-x64).
.PARAMETER Repo
    Target repository owner/repo (default: inferred from git remote).
.PARAMETER Help
    Show this help.
#>
param(
    [string]$Tag = "",
    [switch]$DryRun,
    [string]$Platform = "windows-x64",
    [string]$Repo = "",
    [string]$Token = "",
    [switch]$Help
)

if ($Help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    exit 0
}

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
Set-Location $ProjectDir

. (Join-Path $ScriptDir "lib\src_layout.ps1")
. (Join-Path $ScriptDir "lib\forge_config.ps1")

$AssetsBin = Join-Path $ProjectDir "assets\bin"
$PackDir = Join-Path $ProjectDir "build\component-packages"
$StampDir = if ($env:AGENTOS_STAMP_DIR) { $env:AGENTOS_STAMP_DIR } else { Join-Path $ProjectDir "build\setup-stamps" }

function Log  { param([string]$Message) Write-Host "[publish] $Message" }
function Warn { param([string]$Message) Write-Host "[publish][WARN] $Message" -ForegroundColor Yellow }

# ---------------------------------------------------------------------------
# Detect repository and forge type (defaults to GitHub)
# ---------------------------------------------------------------------------
Initialize-ForgeConfig
$Repo = Get-PrebuildsRepo -CliOverride $Repo
$Token = Get-ResolvedGiteaToken -CliOverride $Token
$ForgeType = $script:ForgeType
$ForgeBaseUrl = $script:ForgeWebBase
$ForgeApiBase = $script:ForgeApiBase
$LockFile = Get-PublishLockFile

# ---------------------------------------------------------------------------
# Detect tag
# ---------------------------------------------------------------------------
if (-not $Tag) {
    $Tag = "components-v" + (Get-Date -Format "yyyy-MM-dd-HHmmss")
}

Write-Host "[publish] Forge:      $ForgeType ($ForgeBaseUrl)"
Write-Host "[publish] Lock file:  $(Split-Path -Leaf $LockFile)"
Write-Host "[publish] Platform:   $Platform"
Write-Host "[publish] Repository: $Repo"
Write-Host "[publish] Tag:        $Tag"
Write-Host "[publish] Dry run:    $DryRun"
Write-Host ""

# ---------------------------------------------------------------------------
# Check prerequisites
# ---------------------------------------------------------------------------
if (-not $DryRun) {
    if ($ForgeType -eq "github") {
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
            Write-Host "[ERROR] gh CLI is required for uploading to GitHub. Install it from https://cli.github.com/" -ForegroundColor Red
            exit 1
        }
        & gh auth status 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[ERROR] gh CLI is not authenticated. Run: gh auth login" -ForegroundColor Red
            exit 1
        }
    } elseif ($ForgeType -eq "gitea") {
        if (-not $Token) {
            Write-Host "[ERROR] Gitea API token is required. Set GITEA_TOKEN env var or use -Token <token>" -ForegroundColor Red
            Write-Host "        Create one at: $ForgeBaseUrl/user/settings/applications"
            exit 1
        }
        try {
            $resp = Invoke-WebRequest -Uri "$ForgeApiBase/user" -Headers @{ "Authorization" = "token $Token" } -UseBasicParsing -ErrorAction Stop
            if ($resp.StatusCode -ne 200) {
                Write-Host "[ERROR] Gitea token verification failed (HTTP $($resp.StatusCode)). Check your token." -ForegroundColor Red
                exit 1
            }
        } catch {
            Write-Host "[ERROR] Gitea token verification failed: $_" -ForegroundColor Red
            exit 1
        }
    }
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLowerInvariant()
}

function Read-Stamp {
    param([string]$Key)
    $f = Join-Path $StampDir "$Key.stamp"
    if (Test-Path $f) { return (Get-Content $f -Raw).Trim() }
    return ""
}

function Get-SourceCommitFromStamp {
    param([string]$Stamp)
    if (-not $Stamp) { return "" }
    $first = ($Stamp -split "`n")[0]
    if ($first -match '@(.+)$') { return $Matches[1] }
    return ""
}

if (-not (Test-Path $PackDir)) { New-Item -ItemType Directory -Force -Path $PackDir | Out-Null }

# ---------------------------------------------------------------------------
# Package components
# ---------------------------------------------------------------------------
$packages = @()

function Package-Tar {
    param([string]$Key, [string]$SrcDir, [string]$StampKey)
    $filename = "$Key-$Platform.tar.gz"
    $out = Join-Path $PackDir $filename

    if (-not (Test-Path $SrcDir)) {
        Warn "Skipping $Key`: $SrcDir does not exist"
        return
    }

    Log "Packaging $Key -> $filename"
    & tar czf $out -C (Split-Path -Parent $SrcDir) (Split-Path -Leaf $SrcDir)

    $digest = Get-Sha256 $out
    $size = (Get-Item $out).Length
    $stamp = Read-Stamp $StampKey
    $commit = Get-SourceCommitFromStamp $stamp

    $script:packages += @{
        Key = $Key; File = $out; Filename = $filename;
        Digest = "sha256:$digest"; Size = $size; Commit = $commit
    }
}

function Package-Ots {
    param([string]$ServerName)
    $key = "opentool-server/$ServerName"
    $otsFile = Join-Path $AssetsBin "opentool-server\$ServerName\$Platform\server.ots"
    $filename = "opentool-server-$ServerName-$Platform.ots"
    $out = Join-Path $PackDir $filename

    if (-not (Test-Path $otsFile)) {
        Warn "Skipping $key`: $otsFile does not exist"
        return
    }

    Log "Packaging $key -> $filename (copying .ots directly)"
    Copy-Item $otsFile $out -Force

    $digest = Get-Sha256 $out
    $size = (Get-Item $out).Length
    $stamp = Read-Stamp "ots-$ServerName"
    $commit = Get-SourceCommitFromStamp $stamp

    $script:packages += @{
        Key = $key; File = $out; Filename = $filename;
        Digest = "sha256:$digest"; Size = $size; Commit = $commit
    }
}

# Package a single bundled app as a tar.gz archive.
# The key in components.lock is "bundled_apps/<app_id>", and the archive filename
# uses a dash instead of a slash: "bundled_apps-<app_id>-<platform>.tar.gz".
function Package-App {
    param([string]$AppId)
    $key = "bundled_apps/$AppId"
    $srcDir = Join-Path $AssetsBin "bundled_apps\$AppId"
    $filename = "bundled_apps-$AppId-$Platform.tar.gz"
    $out = Join-Path $PackDir $filename

    if (-not (Test-Path $srcDir)) {
        Warn "Skipping $key`: $srcDir does not exist"
        return
    }

    Log "Packaging $key -> $filename"
    & tar czf $out -C (Split-Path -Parent $srcDir) (Split-Path -Leaf $srcDir)

    $digest = Get-Sha256 $out
    $size = (Get-Item $out).Length
    $stamp = Read-Stamp "bundled_apps-$AppId"
    $commit = Get-SourceCommitFromStamp $stamp

    $script:packages += @{
        Key = $key; File = $out; Filename = $filename;
        Digest = "sha256:$digest"; Size = $size; Commit = $commit
    }
}

# Dart-compiled components
Package-Tar "agent_server"    (Join-Path $AssetsBin "agent_server")    "agent_server"
Package-Tar "opentool-cli"    (Join-Path $AssetsBin "opentool-cli")    "opentool-cli"
Package-Tar "opentool-daemon" (Join-Path $AssetsBin "opentool-daemon") "opentool-daemon"
Package-Tar "harness_server"  (Join-Path $AssetsBin "harness_server")  "harness_server"
# Bundled apps (each app is packaged individually)
foreach ($appId in @("agentos-chat", "harness", "fenn-files", "bret-browser", "cory-text", "agentos-pet")) {
    Package-App $appId
}

# OpenTool servers
foreach ($name in @("file", "websearch", "markitdown", "crawler", "pty")) {
    Package-Ots $name
}

# ---------------------------------------------------------------------------
# Generate / update components.lock
# ---------------------------------------------------------------------------
Log "Generating components.lock"

# Detect available Python executable.
# On Windows, Get-Command may find the Microsoft Store stub (python3.exe in
# WindowsApps) which passes the lookup but fails at runtime. We therefore
# verify the candidate by actually running it.
$PythonCmd = $null
foreach ($candidate in @("python3", "python")) {
    try {
        & $candidate --version 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $PythonCmd = $candidate; break }
    } catch {}
}
if (-not $PythonCmd) {
    Write-Host "[ERROR] Python is required but not found in PATH" -ForegroundColor Red
    exit 1
}

# Write package data as a JSON file for the Python merge script to read.
# This avoids PowerShell array-splatting pitfalls where empty strings are
# silently dropped, and also avoids command-line length limits on Windows.
$pkgList = @()
foreach ($pkg in $packages) {
    $pkgList += @{
        key = $pkg.Key
        file = $pkg.Filename
        digest = $pkg.Digest
        size = $pkg.Size
        sourceCommit = $pkg.Commit
    }
}
$inputData = @{
    lockFile = $LockFile
    tag = $Tag
    repo = $Repo
    platform = $Platform
    packages = $pkgList
}
$pyDataFile = Join-Path $PackDir "_lock_input.json"
$jsonText = $inputData | ConvertTo-Json -Depth 5 -Compress
[System.IO.File]::WriteAllText($pyDataFile, $jsonText, (New-Object System.Text.UTF8Encoding $false))

# Write the merge script to a temp file. Python handles the full
# read-merge-write cycle to ensure consistent formatting (indent=2)
# and proper merging of existing platform data.
$pyTmpFile = Join-Path $PackDir "_update_lock.py"
$pyScript = @'
import json, os, sys
from datetime import datetime, timezone

with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)

lock_file = data["lockFile"]
tag = data["tag"]
repo = data["repo"]
platform = data["platform"]
packages = data["packages"]

lock = {
    "schemaVersion": 1,
    "releaseTag": {},
    "repository": repo,
    "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "components": {},
}
if os.path.isfile(lock_file):
    try:
        with open(lock_file, encoding="utf-8") as f:
            lock = json.load(f)
    except Exception:
        pass

# Migrate releaseTag from a plain string to a per-platform dict so that
# publishing one platform does not overwrite the tag of another platform.
existing_tag = lock.get("releaseTag", "")
if isinstance(existing_tag, str):
    # First migration: preserve the old string for every platform that already
    # has at least one component entry, then switch to the dict format.
    old_tag = existing_tag
    lock["releaseTag"] = {}
    if old_tag:
        for comp in lock.get("components", {}).values():
            for plat in comp:
                if plat not in lock["releaseTag"]:
                    lock["releaseTag"][plat] = old_tag
lock["releaseTag"][platform] = tag

lock["repository"] = repo
lock.pop("forgeBaseUrl", None)
lock["generatedAt"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

for pkg in packages:
    key = pkg["key"]
    if key not in lock.get("components", {}):
        lock.setdefault("components", {})[key] = {}
    lock["components"][key][platform] = {
        "file": pkg["file"],
        "digest": pkg["digest"],
        "size": int(pkg["size"]),
        "sourceCommit": pkg["sourceCommit"],
    }

with open(lock_file, "w", encoding="utf-8") as f:
    json.dump(lock, f, indent=2, ensure_ascii=False)
    f.write("\n")

print(f"{len(packages)} entries for {platform}")
'@
[System.IO.File]::WriteAllText($pyTmpFile, $pyScript, (New-Object System.Text.UTF8Encoding $false))

# Temporarily lower ErrorActionPreference so that stderr output from Python
# (e.g. tracebacks) is not treated as a PowerShell terminating error.
$prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
$result = & $PythonCmd $pyTmpFile $pyDataFile 2>&1
$pyExit = $LASTEXITCODE
$ErrorActionPreference = $prevEAP

# Separate stdout from stderr in captured output
$pyStdout = ($result | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
$pyStderr = ($result | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) -join "`n"

Remove-Item $pyTmpFile, $pyDataFile -ErrorAction SilentlyContinue
if ($pyExit -ne 0) {
    Write-Host "[ERROR] Failed to update lock file (exit=$pyExit): $pyStderr" -ForegroundColor Red
    exit 1
}
Log "components.lock updated ($pyStdout)"

# ---------------------------------------------------------------------------
# Gitea API helpers (used when ForgeType=gitea)
# ---------------------------------------------------------------------------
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
        name     = "Component prebuilds $TagName"
        body     = "Prebuilt component archives for AgentOS Desktop.`nPlatform: $Platform`nGenerated: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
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
            Log "Deleted existing asset: $AssetName"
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
            Warn "Upload of $fileName returned HTTP $httpCode"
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
        Warn "Upload of $fileName failed: $_"
        return $false
    }
}

# ---------------------------------------------------------------------------
# Upload
# ---------------------------------------------------------------------------
if ($DryRun) {
    Log "Dry run: skipping upload"
    Log "Packaged files in $PackDir`:"
    foreach ($pkg in $packages) {
        Write-Host "  $($pkg.Filename)  $($pkg.Size) bytes  $($pkg.Digest)"
    }
    exit 0
}

if ($ForgeType -eq "github") {
    # ---- GitHub: use gh CLI ----
    Log "Creating release $Tag on $Repo (GitHub)"
    $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    $ghView = & gh release view $Tag --repo $Repo 2>&1
    $ghViewExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEAP

    if ($ghViewExit -ne 0) {
        & gh release create $Tag --repo $Repo `
            --title "Component prebuilds $Tag" `
            --notes "Prebuilt component archives for AgentOS Desktop.`nPlatform: $Platform`nGenerated: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
    }

    Log "Uploading $($packages.Count) assets"
    foreach ($pkg in $packages) {
        Log "  Uploading $($pkg.Filename)..."
        & gh release upload $Tag $pkg.File --repo $Repo --clobber
    }

} elseif ($ForgeType -eq "gitea") {
    # ---- Gitea: use API ----
    Log "Creating release $Tag on $Repo (Gitea)"
    $ReleaseId = Gitea-GetReleaseId -TagName $Tag
    if (-not $ReleaseId) {
        $ReleaseId = Gitea-CreateRelease -TagName $Tag
        if (-not $ReleaseId) {
            Write-Host "[ERROR] Failed to create release $Tag on Gitea" -ForegroundColor Red
            exit 1
        }
        Log "Release created (id=$ReleaseId)"
    } else {
        Log "Release already exists (id=$ReleaseId)"
    }

    Log "Uploading $($packages.Count) assets"
    foreach ($pkg in $packages) {
        Log "  Uploading $($pkg.Filename)..."
        Gitea-DeleteAsset -ReleaseId $ReleaseId -AssetName $pkg.Filename
        $ok = Gitea-UploadAsset -ReleaseId $ReleaseId -FilePath $pkg.File
        if (-not $ok) {
            Write-Host "[ERROR] Failed to upload $($pkg.Filename)" -ForegroundColor Red
            exit 1
        }
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
Write-Host ""
Log "Done. Summary:"
Write-Host "  Release:    $ForgeBaseUrl/$Repo/releases/tag/$Tag"
Write-Host "  Lock file:  $LockFile"
Write-Host "  Assets:"
foreach ($pkg in $packages) {
    Write-Host ("    {0,-30} {1}  {2} bytes" -f $pkg.Key, $pkg.Digest, $pkg.Size)
}
Write-Host ""
$lockBaseName = Split-Path -Leaf $LockFile
$otherPlatform = if ($Platform -match "^darwin") { "Windows to upload windows-x64" } else { "macOS to upload darwin-arm64" }
Log "Next steps:"
Write-Host "  1. Review and commit $lockBaseName"
Write-Host "  2. Run the same script on $otherPlatform assets"
