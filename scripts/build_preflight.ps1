# build_preflight.ps1
# Shared function library for pre-build checks (dot-source only; do not execute directly)
#
# Referenced by build_windows.ps1 / build_harness_windows.ps1; catches two kinds of problems early, before the time-consuming build starts:
#   1. The Dart/Flutter SDK version is lower than the environment.sdk lower bound of some pubspec.yaml
#      (e.g. upstream raised the minimum SDK to 3.13.0 while the local machine still has Dart 3.12).
#      When the SDK is too old, it tries the SDK specified by -FlutterSdk / FLUTTER_SDK, or automatically looks for a satisfying version in the sibling
#      directories of the current Flutter SDK (e.g. C:\flutter\flutter3.47.9) and adds it to PATH.
#   2. The packages\agentos-harness worktree is not clean. The Harness's own build_agentos_bundle.sh
#      rejects a dirty worktree in formal builds ("source revision will not be forged"); Windows stays consistent with it.
#      For local debugging, set the environment variable HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 to allow it (the source-revision will carry -dirty-local).
#
# Extra Flutter SDK search directories can be specified via the FLUTTER_SDK_SEARCH_DIRS environment variable (semicolon-separated; their subdirectories are the SDKs of each version).

function Write-PfInfo  { param([string]$Msg) Write-Host "[INFO] $Msg" -ForegroundColor Blue }
function Write-PfWarn  { param([string]$Msg) Write-Host "[WARN] $Msg" -ForegroundColor Yellow }
function Write-PfOk    { param([string]$Msg) Write-Host "[OK] $Msg" -ForegroundColor Green }
function Write-PfError { param([string]$Msg) Write-Host "[ERROR] $Msg" -ForegroundColor Red }

# ============================================================================
# Get-PubspecMinDartVersion: return the lower bound of environment.sdk in pubspec.yaml ([version]); return $null if not declared
#   Supports forms such as ^3.13.0 / ">=3.13.0 <4.0.0"
# ============================================================================
function Get-PubspecMinDartVersion {
    param([string]$Pubspec)

    if (-not (Test-Path -LiteralPath $Pubspec)) { return $null }
    $inEnvironment = $false
    foreach ($line in (Get-Content -LiteralPath $Pubspec -Encoding UTF8)) {
        if ($line -match '^environment:') { $inEnvironment = $true; continue }
        if ($inEnvironment -and $line -match '^[^\s#]') { $inEnvironment = $false }
        if ($inEnvironment -and $line -match '^\s+sdk:\s*(.*)$') {
            $match = [regex]::Match($Matches[1], '\d+\.\d+(\.\d+)?')
            if (-not $match.Success) { return $null }
            $text = $match.Value
            if ($text -notmatch '^\d+\.\d+\.\d+$') { $text = "$text.0" }
            return [version]$text
        }
    }
    return $null
}

# ============================================================================
# Get-PathDepPubspecs: recursively return the pubspec.yaml paths of ProjectDir and all its local path dependencies
# ============================================================================
function Get-PathDepPubspecs {
    param(
        [string]$ProjectDir,
        [System.Collections.Generic.HashSet[string]]$Visited
    )

    if ($null -eq $Visited) { $Visited = New-Object 'System.Collections.Generic.HashSet[string]' }
    $resolved = Resolve-Path -LiteralPath $ProjectDir -ErrorAction SilentlyContinue
    if (-not $resolved) { return @() }
    $dir = $resolved.ProviderPath
    if (-not $Visited.Add($dir.ToLowerInvariant())) { return @() }
    $pubspec = Join-Path $dir "pubspec.yaml"
    if (-not (Test-Path -LiteralPath $pubspec)) { return @() }

    $result = @($pubspec)
    foreach ($line in (Get-Content -LiteralPath $pubspec -Encoding UTF8)) {
        if ($line -match 'path:\s*(.+?)\s*$') {
            $rel = ($Matches[1] -replace '\s+#.*$', '').Trim([char]39, [char]34).Trim()
            if (-not $rel) { continue }
            $result += Get-PathDepPubspecs -ProjectDir (Join-Path $dir $rel) -Visited $Visited
        }
    }
    return $result
}

# ============================================================================
# Get-RequiredDartVersion: take the highest SDK lower bound among multiple pubspec.yaml files
#   Return object: Version ([version]) / From (source pubspec path)
# ============================================================================
function Get-RequiredDartVersion {
    param([string[]]$Pubspecs)

    $required = [version]"0.0.0"
    $from = ""
    foreach ($pubspec in $Pubspecs) {
        $version = Get-PubspecMinDartVersion -Pubspec $pubspec
        if ($version -and $version -gt $required) {
            $required = $version
            $from = $pubspec
        }
    }
    return [pscustomobject]@{ Version = $required; From = $from }
}

# ============================================================================
# Get-ActiveDartVersion: return the version of the dart on PATH ([version]); return $null if not installed
# ============================================================================
function Get-ActiveDartVersion {
    if (-not (Get-Command dart -ErrorAction SilentlyContinue)) { return $null }
    # Some Dart versions print --version to stderr, which is treated as a terminating error under $ErrorActionPreference=Stop
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = (& dart --version 2>&1 | Out-String)
    } finally {
        $ErrorActionPreference = $previousPreference
    }
    $match = [regex]::Match($output, '(\d+\.\d+\.\d+)')
    if ($match.Success) { return [version]$match.Groups[1].Value }
    return $null
}

# ============================================================================
# Get-FlutterSdkDartVersion: read the version of the Dart bundled in a Flutter SDK directory (return $null for an SDK that has never been run and has no cache)
# ============================================================================
function Get-FlutterSdkDartVersion {
    param([string]$SdkRoot)

    $versionFile = Join-Path $SdkRoot "bin\cache\dart-sdk\version"
    if (-not (Test-Path -LiteralPath $versionFile)) { return $null }
    $match = [regex]::Match((Get-Content -LiteralPath $versionFile -Raw).Trim(), '^\d+\.\d+\.\d+')
    if ($match.Success) { return [version]$match.Value }
    return $null
}

# ============================================================================
# Resolve-DartExecutable: return the full path of the executable that dart on the current PATH corresponds to; return $null if not found
#   The Flutter SDK's bin directory only provides a dart.bat wrapper script; the real dart.exe is in bin\cache\dart-sdk\bin (usually not on PATH),
#   so Get-Command dart.exe cannot be relied on. Resolution order:
#     1. The command that dart on PATH actually resolves to (the same one Get-ActiveDartVersion checks); if it is an .exe, use it directly
#     2. If it is dart.bat / dart.cmd, use bin\cache\dart-sdk\bin\dart.exe of the Flutter SDK it belongs to (the one dart.bat calls internally)
#     3. If that dart.exe does not exist (the SDK cache has not been downloaded yet), fall back to dart.bat itself and let the wrapper script handle the download
#     4. If there is no dart on PATH, finally try dart.exe on PATH
# ============================================================================
function Resolve-DartExecutable {
    $dartCommand = Get-Command dart -All -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandType -eq "Application" -and $_.Source } |
        Select-Object -First 1
    if ($dartCommand) {
        if ([System.IO.Path]::GetExtension($dartCommand.Source) -ieq ".exe") { return $dartCommand.Source }

        $flutterRoot = Split-Path -Parent (Split-Path -Parent $dartCommand.Source)
        $sdkDartExe = Join-Path $flutterRoot "bin\cache\dart-sdk\bin\dart.exe"
        if (Test-Path -LiteralPath $sdkDartExe -PathType Leaf) { return $sdkDartExe }
        return $dartCommand.Source
    }

    $dartExeCommand = Get-Command dart.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($dartExeCommand -and $dartExeCommand.Source) { return $dartExeCommand.Source }
    return $null
}

# ============================================================================
# Use-FlutterSdk: put the specified Flutter SDK at the front of PATH (affects only the current process and its child processes)
# ============================================================================
function Use-FlutterSdk {
    param([string]$SdkRoot)

    # Build scripts call dart.exe directly, so the SDK's bundled dart-sdk\bin is also added, to avoid hitting the dart.exe of an old SDK on PATH
    $pathEntries = @(Join-Path $SdkRoot "bin")
    $dartSdkBin = Join-Path $SdkRoot "bin\cache\dart-sdk\bin"
    if (Test-Path -LiteralPath $dartSdkBin) { $pathEntries = @($dartSdkBin) + $pathEntries }
    $env:Path = (($pathEntries + $env:Path) -join ';')
    if ($env:FLUTTER_ROOT) { $env:FLUTTER_ROOT = $SdkRoot }
}

# ============================================================================
# Find-FlutterSdk: find a Flutter SDK that satisfies the version requirement and return its root directory ($null if not found)
#   Search scope: sibling directories of the directory holding the current flutter + FLUTTER_SDK_SEARCH_DIRS (semicolon-separated); among multiple candidates, pick the one with the highest Dart version
#   Supports two directory layouts: <dir>\bin\flutter.bat (flat) and <dir>\flutter\bin\flutter.bat (the nested layout after extracting the official zip).
#   When the current SDK uses the nested layout (<version dir>\flutter), SDKs of other versions are usually siblings of the "version dir", so the grandparent directory is also searched.
# ============================================================================
function Find-FlutterSdk {
    param([version]$Required)

    $searchDirs = @()
    $flutterCommand = Get-Command flutter -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($flutterCommand -and $flutterCommand.Source) {
        $flutterRoot = Split-Path -Parent (Split-Path -Parent $flutterCommand.Source)
        $flutterParent = Split-Path -Parent $flutterRoot
        $searchDirs += $flutterParent
        if ($flutterParent -and (Split-Path -Leaf $flutterRoot) -eq "flutter") {
            $flutterGrandParent = Split-Path -Parent $flutterParent
            if ($flutterGrandParent) { $searchDirs += $flutterGrandParent }
        }
    }
    if ($env:FLUTTER_SDK_SEARCH_DIRS) {
        $searchDirs += ($env:FLUTTER_SDK_SEARCH_DIRS -split ';' | Where-Object { $_ })
    }

    $best = $null
    $bestVersion = [version]"0.0.0"
    foreach ($searchDir in $searchDirs) {
        if (-not $searchDir -or -not (Test-Path -LiteralPath $searchDir)) { continue }
        foreach ($candidate in (Get-ChildItem -LiteralPath $searchDir -Directory -ErrorAction SilentlyContinue)) {
            $sdkRoot = $null
            foreach ($root in @($candidate.FullName, (Join-Path $candidate.FullName "flutter"))) {
                if (Test-Path -LiteralPath (Join-Path $root "bin\flutter.bat")) { $sdkRoot = $root; break }
            }
            if (-not $sdkRoot) { continue }
            $version = Get-FlutterSdkDartVersion -SdkRoot $sdkRoot
            if (-not $version -or $version -lt $Required) { continue }
            if ($version -gt $bestVersion) {
                $best = $sdkRoot
                $bestVersion = $version
            }
        }
    }
    return $best
}

# ============================================================================
# Assert-DartSdk: make sure the Dart on PATH satisfies the requirement; switch to a suitable Flutter SDK if necessary, otherwise throw an error with guidance
# ============================================================================
function Assert-DartSdk {
    param(
        [version]$Required,
        [string]$From = "",
        [string]$ExplicitSdk = ""
    )

    if ($ExplicitSdk) {
        if (-not (Test-Path -LiteralPath (Join-Path $ExplicitSdk "bin\flutter.bat"))) {
            throw "The specified Flutter SDK is invalid (not found: $ExplicitSdk\bin\flutter.bat)"
        }
        $ExplicitSdk = (Resolve-Path -LiteralPath $ExplicitSdk).ProviderPath
        Use-FlutterSdk -SdkRoot $ExplicitSdk
        Write-PfInfo "Using the specified Flutter SDK: $ExplicitSdk"
    }

    $current = Get-ActiveDartVersion
    if ($current -and $current -ge $Required) {
        Write-PfOk "Dart SDK $current satisfies the build requirement (>= $Required)"
        return
    }

    if (-not $ExplicitSdk) {
        $found = Find-FlutterSdk -Required $Required
        if ($found) {
            $currentText = if ($current) { "$current" } else { "not found" }
            Write-PfWarn "Current Dart SDK $currentText is below the build requirement $Required, switching automatically to: $found (Dart $(Get-FlutterSdkDartVersion -SdkRoot $found))"
            Use-FlutterSdk -SdkRoot $found
            $current = Get-ActiveDartVersion
            if ($current -and $current -ge $Required) {
                Write-PfOk "Dart SDK $current satisfies the build requirement (>= $Required)"
                return
            }
        }
    }

    $currentText = if ($current) { "$current" } else { "not found" }
    $message = @(
        "Dart SDK $currentText is below the build requirement $Required",
        "  Required by: $From",
        "  Install a Flutter stable that contains Dart >= $Required, for example:",
        "    git clone --depth 1 --branch <flutter version> https://github.com/flutter/flutter.git <dir>",
        "  Then re-run with -FlutterSdk <dir> (or the environment variable FLUTTER_SDK=<dir>);",
        "  You can also place the new SDK next to the current Flutter SDK, the script will pick it up automatically."
    ) -join [Environment]::NewLine
    throw $message
}

# ============================================================================
# Test-DartProjectHasBuildHooks: determine whether the dependencies of a Dart project include a package that declares build/link hooks (native assets)
#   A package with hooks makes `dart build cli` produce a native library in bundle\lib, in which case lib should not be empty;
#   When there are no hooks (e.g. depending only on sqlite3 2.x), an empty bundle\lib is normal.
#   Requires dart pub get to have been run (reads .dart_tool\package_config.json).
#   Returns $true: has hooks, or cannot be determined (treated strictly); $false: confirmed to have no hooks
# ============================================================================
function Test-DartProjectHasBuildHooks {
    param([string]$ProjectDir)

    $configPath = Join-Path $ProjectDir ".dart_tool\package_config.json"
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) { return $true }

    try {
        $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $configDir = Split-Path -Parent (Resolve-Path -LiteralPath $configPath).Path
        foreach ($package in @($config.packages)) {
            $rootUri = [string]$package.rootUri
            if ([string]::IsNullOrEmpty($rootUri)) { continue }
            if ($rootUri.StartsWith("file:")) {
                $root = ([System.Uri]$rootUri).LocalPath
            } else {
                $root = [System.IO.Path]::GetFullPath(
                    (Join-Path $configDir ([System.Uri]::UnescapeDataString($rootUri))))
            }
            foreach ($hook in @("build.dart", "link.dart")) {
                if (Test-Path -LiteralPath (Join-Path $root "hook\$hook") -PathType Leaf) { return $true }
            }
        }
    } catch {
        return $true
    }
    return $false
}

# ============================================================================
# Restore-VendorCargoLocks: restore Cargo.lock files in vendor submodules that cargo rewrote automatically
#   Codex release tags set the workspace version in Cargo.toml while the upstream Cargo.lock still records 0.0.0,
#   so every cargo build rewrites Cargo.lock, making the Harness worktree dirty, and the next build is rejected with "worktree is dirty".
#   Cargo.lock is a cargo-generated file; restoring it to the version committed in the submodule does not affect the already completed build artifacts.
#   Only restore Cargo.lock files that are "tracked and modified"; do not touch other files.
# ============================================================================
function Restore-VendorCargoLocks {
    param([string]$HarnessRoot)

    # git's CRLF/LF conversion prints a warning to stderr (always occurs after cargo rewrites Cargo.lock), and PS 5.1 treats it as a terminating error under Stop;
    # downgrade locally to Continue inside the function (affects only this function's scope and is restored automatically on return), and rely on $LASTEXITCODE to decide whether git succeeded
    $ErrorActionPreference = "Continue"
    $vendorRoot = Join-Path $HarnessRoot "vendor"
    if (-not (Test-Path -LiteralPath $vendorRoot -PathType Container)) { return }

    foreach ($vendorDir in @(Get-ChildItem -LiteralPath $vendorRoot -Directory -ErrorAction SilentlyContinue)) {
        # Only handle initialized standalone git repositories; otherwise git would resolve to the parent repository
        $top = (& git -C $vendorDir.FullName rev-parse --show-toplevel 2>$null)
        if ($LASTEXITCODE -ne 0 -or -not "$top".Trim()) { continue }
        $topFull = [System.IO.Path]::GetFullPath("$top".Trim()).TrimEnd('\', '/')
        $vendorFull = [System.IO.Path]::GetFullPath($vendorDir.FullName).TrimEnd('\', '/')
        if ($topFull -ine $vendorFull) { continue }

        $changed = @(& git -C $vendorDir.FullName diff --name-only -- '*Cargo.lock' 2>$null | Where-Object { $_ })
        foreach ($lockPath in $changed) {
            & git -C $vendorDir.FullName checkout -- $lockPath 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-PfWarn "Restored the lockfile rewritten by cargo: vendor\$($vendorDir.Name)\$lockPath"
            }
        }
    }
}

# ============================================================================
# Restore-HarnessPubspecLocks: restore pubspec.lock files in the Harness repository that dart pub get rewrote
#   The build scripts set PUB_HOSTED_URL=https://pub.flutter-io.cn (a mirror in China), which is inconsistent with the
#   url: https://pub.dev in the Harness's committed lockfile, so dart pub get re-resolves and rewrites web\server\pubspec.lock (url + versions),
#   making the Harness worktree dirty, and the next build is rejected with "worktree is dirty".
#   The lockfile is a pub-generated file; restoring it to the committed version does not affect the already completed build artifacts.
#   Only restore pubspec.lock files that are "tracked and modified"; do not touch other files.
# ============================================================================
function Restore-HarnessPubspecLocks {
    param([string]$HarnessRoot)

    # Same as Restore-VendorCargoLocks: prevent git's stderr warnings from becoming terminating errors under Stop
    $ErrorActionPreference = "Continue"
    if (-not (Test-Path -LiteralPath $HarnessRoot -PathType Container)) { return }
    $insideWorkTree = (& git -C $HarnessRoot rev-parse --is-inside-work-tree 2>$null)
    if ($LASTEXITCODE -ne 0 -or "$insideWorkTree".Trim() -ne "true") { return }

    $changed = @(& git -C $HarnessRoot diff --name-only -- '*pubspec.lock' 2>$null | Where-Object { $_ })
    foreach ($lockPath in $changed) {
        & git -C $HarnessRoot checkout -- $lockPath 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-PfWarn "Restored the lockfile rewritten by dart pub get: $lockPath"
        }
    }
}

# ============================================================================
# Assert-HarnessWorktree: check whether the packages\agentos-harness worktree is clean
#   Returns $false: clean; returns $true: not clean but HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 has been set (the caller should add -dirty-local to the revision)
#   Throw an error with remediation guidance when it is not clean and not allowed
# ============================================================================
function Assert-HarnessWorktree {
    param([string]$HarnessRoot)

    # Same as Restore-VendorCargoLocks: git status/diff may print CRLF warnings to stderr, which must not interrupt the build
    $ErrorActionPreference = "Continue"
    if (-not (Test-Path -LiteralPath $HarnessRoot)) { return $false }
    $insideWorkTree = (& git -C $HarnessRoot rev-parse --is-inside-work-tree 2>$null)
    if ($LASTEXITCODE -ne 0 -or "$insideWorkTree".Trim() -ne "true") { return $false }

    # First restore Cargo.lock rewritten by cargo (see Restore-VendorCargoLocks) and pubspec.lock rewritten by dart pub get
    # (see Restore-HarnessPubspecLocks), then determine whether the worktree is clean
    Restore-VendorCargoLocks -HarnessRoot $HarnessRoot
    Restore-HarnessPubspecLocks -HarnessRoot $HarnessRoot

    $statusLines = @(& git -C $HarnessRoot status --porcelain=v1 --untracked-files=all 2>$null | Where-Object { $_ })
    if ($statusLines.Count -eq 0) {
        Write-PfOk "Harness submodule worktree is clean"
        return $false
    }

    $listing = @($statusLines | Select-Object -First 20 | ForEach-Object { "    $_" })
    if ($statusLines.Count -gt 20) { $listing += "    ... $($statusLines.Count) item(s) in total" }

    if ($env:HARNESS_ALLOW_DIRTY_LOCAL_BUILD -eq "1") {
        Write-PfWarn "Harness submodule worktree is dirty, HARNESS_ALLOW_DIRTY_LOCAL_BUILD=1 is set, the source-revision will carry -dirty-local:"
        $listing | ForEach-Object { Write-Host $_ -ForegroundColor Yellow }
        return $true
    }

    $message = @(
        "Harness submodule worktree is dirty, refusing to build (formal release refused: worktree is dirty):"
    ) + $listing + @(
        "  Path: $HarnessRoot",
        "  How to fix:",
        "    1) Restore to the pinned version:  git -C `"$HarnessRoot`" checkout -- .   (and clean untracked files)",
        "    2) Local debugging only:      set `$env:HARNESS_ALLOW_DIRTY_LOCAL_BUILD = `"1`" then re-run (the revision carries -dirty-local, not usable for formal releases)",
        "  Note: do not bypass the version check by lowering the sdk lower bound in pubspec.yaml, dependency packages (e.g. opentool_daemon) also require a newer Dart."
    )
    throw ($message -join [Environment]::NewLine)
}
