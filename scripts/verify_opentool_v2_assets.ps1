param(
    [string]$Root = (Join-Path (Split-Path -Parent $PSScriptRoot) "assets\bin"),
    [string]$Platform = "windows-x64"
)
$ErrorActionPreference = "Stop"
$daemon = Join-Path $Root "opentool-daemon\$Platform\opentoold.exe"
$cli = Join-Path $Root "opentool-cli\$Platform\opentool.exe"
$manifestPath = Join-Path $Root "opentool-server\manifest.$Platform.json"
# The app finds the bundled opentool-server directory through manifest.json (written next to the platform manifest)
$discoveryManifestPath = Join-Path $Root "opentool-server\manifest.json"
foreach ($file in @($daemon, $cli, $manifestPath, $discoveryManifestPath)) { if (-not (Test-Path $file)) { throw "missing: $file" } }
foreach ($file in @($daemon, $cli)) {
    $bytes = [System.IO.File]::ReadAllBytes($file)
    if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x4d -or $bytes[1] -ne 0x5a) { throw "not a PE executable: $file" }
    $peOffset = [BitConverter]::ToInt32($bytes, 0x3c)
    if ($peOffset + 6 -gt $bytes.Length -or [BitConverter]::ToUInt16($bytes, $peOffset + 4) -ne 0x8664) { throw "not a Windows x64 executable: $file" }
}
$manifest = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.schemaVersion -ne 1 -or $manifest.bundleFamily -ne "agentos-desktop" -or -not $manifest.bundleId.EndsWith("-$Platform")) { throw "invalid manifest" }
foreach ($item in $manifest.items) {
    $file = Join-Path (Join-Path $Root "opentool-server") ($item.path -replace '/', '\')
    if (-not (Test-Path $file)) { throw "missing builtin: $file" }
    $info = Get-Item $file
    $digest = "sha256:$((Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant())"
    if ($info.Length -ne $item.size -or $digest -ne $item.digest) { throw "builtin checksum mismatch: $file" }
}
Write-Host "OpenTool V2 assets verified"
