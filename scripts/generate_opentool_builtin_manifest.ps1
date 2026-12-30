param(
    [string]$Root = (Join-Path (Split-Path -Parent $PSScriptRoot) "assets\bin\opentool-server"),
    [ValidateSet("darwin-arm64", "windows-x64")][string]$Platform = "windows-x64",
    [string]$Version = "0.5.3"
)
$ErrorActionPreference = "Stop"
$items = @()
Get-ChildItem -Path $Root -Filter server.ots -File -Recurse | Where-Object {
    $_.Directory.Name -eq $Platform
} | Sort-Object FullName | ForEach-Object {
    $key = $_.Directory.Parent.Name
    $items += [ordered]@{
        key = $key
        path = "$key/$Platform/server.ots"
        digest = "sha256:$((Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant())"
        size = $_.Length
    }
}
$manifest = [ordered]@{
    schemaVersion = 1
    bundleFamily = "agentos-desktop"
    bundleId = "agentos-desktop@$Version-$Platform"
    items = $items
}
$output = Join-Path $Root "manifest.$Platform.json"
$temp = "$output.tmp.$PID"
$json = $manifest | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -Force $temp $output
Write-Host "generated $output"

# The app locates the bundled opentool-server directory by manifest.json, so publish the same content under that name.
# OpenToolBuiltinSync still prefers manifest.<platform>.json when it exists.
$alias = Join-Path $Root "manifest.json"
$aliasTemp = "$alias.tmp.$PID"
Copy-Item -Force $output $aliasTemp
Move-Item -Force $aliasTemp $alias
Write-Host "generated $alias"
