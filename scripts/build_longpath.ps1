# build_longpath.ps1
# Utility functions working around the Windows 260-character (MAX_PATH) path length limit (dot-source only, do not execute directly)
#
# Referenced by build_windows.ps1 / build_harness_windows.ps1. Background:
#   - the system-level LongPathsEnabled needs administrator permission, and Windows PowerShell 5.1 / cl.exe / link.exe / cmake / ISCC
#     do not necessarily support long paths even after it is enabled, so the scripts do not depend on it and only detect and hint.
#   - following Codex's own Windows CI (vendor/codex/.github/actions/setup-ci/action.yml):
#       1. git config core.longpaths true
#       2. CARGO_TARGET_DIR points to a short directory under the drive root (rather than the target inside the submodule)
#       3. use extremely short directory names (Bazel output_base uses "o" / "b"), to avoid Windows path overflow
#   - Remove-Item / Copy-Item / Get-ChildItem of Windows PowerShell 5.1 fail or silently miss entries for paths >260 characters,
#     so deletion uses `cmd /c rd /s /q \\?\path` (native long paths, and does not follow junctions), and copying uses robocopy.
#
# Environment variables:
#   AGENTOS_SHORT_BUILD_ROOT   short-path build root (default <drive of the project>\aosb, falling back to %LOCALAPPDATA%\aosb when it cannot be created)
#   AGENTOS_SKIP_GIT_GLOBAL_LONGPATHS=1   do not modify the git global config core.longpaths
#   AGENTOS_NET_MAX_ATTEMPTS / AGENTOS_NET_RETRY_DELAY   retry count (default 8) / interval seconds (default 15) of network commands such as cargo
#   AGENTOS_INSTALL_PATH_BUDGET   maximum length of the relative path of files inside the installer (default = 259 - default install directory length - 1, minus another 12 for directories; the default install directory length
#                                 is parsed from installer_windows.iss, currently C:\Program Files (x86)\AgentOS Desktop = 38 characters => files 220 / directories 208)
#   AGENTOS_ALLOW_OVERLONG_INSTALL_PATHS=1   keep generating the installer even when over-budget files that cannot be trimmed automatically exist (the build aborts by default)
#   AGENTOS_GIT_SSH_TO_HTTPS   auto (default: rewrite only when SSH is unavailable) | 1 (force) | 0 (off) -- rewrite git@<host>: to HTTPS during the build
#   AGENTOS_GIT_SSH_HOST / AGENTOS_GIT_HTTPS_BASE   SSH host name / HTTPS prefix to rewrite (default github.com / https://github.com/)
#
# This file also provides common network retry functions (Get-PositiveIntEnv / Test-GitNetworkError / Invoke-NativeWithNetworkRetry),
# shared by the git pull of build_windows.ps1 and the cargo build of build_harness_windows.ps1.

function Write-LpInfo { param([string]$Msg) Write-Host "[INFO] $Msg" -ForegroundColor Blue }
function Write-LpWarn { param([string]$Msg) Write-Host "[WARN] $Msg" -ForegroundColor Yellow }

$script:LpShortRoot = $null

# ============================================================================
# ConvertTo-LongPathLiteral: convert a path to an extended-length path with the \\?\ prefix (bypassing the Win32 path normalization of MAX_PATH)
# ============================================================================
function ConvertTo-LongPathLiteral {
    param([Parameter(Mandatory = $true)][string]$Path)

    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.StartsWith('\\?\')) { return $full }
    if ($full.StartsWith('\\')) { return '\\?\UNC\' + $full.Substring(2) }
    return '\\?\' + $full
}

# ============================================================================
# Enable-GitLongPaths: inject git configuration at process level (without modifying the user's global/repository git configuration)
#   core.longpaths=true         : no "Filename too long" error when checking out a repository containing very long file names (such as codex's insta snapshots)
#   http.lowSpeedLimit/Time     : fail fast when the connection stalls (<1KB/s for 60s) and leave it to the upper layer to retry, instead of hanging forever
#   Passed through GIT_CONFIG_COUNT/KEY_n/VALUE_n: git keeps GIT_CONFIG_COUNT when recursing into submodules,
#   so clone/checkout of nested submodules (packages/agentos-harness/vendor/*) takes effect as well.
# ============================================================================
function Enable-GitLongPaths {
    $count = 0
    $parsed = 0
    if ([int]::TryParse("$env:GIT_CONFIG_COUNT", [ref]$parsed) -and $parsed -ge 0) { $count = $parsed }

    $settings = [ordered]@{
        "core.longpaths"     = "true"
        "http.lowSpeedLimit" = "1024"
        "http.lowSpeedTime"  = "60"
    }

    # Do not override when a key with the same name already exists (injected by the user)
    $existingKeys = @{}
    for ($i = 0; $i -lt $count; $i++) {
        $existingKey = [Environment]::GetEnvironmentVariable("GIT_CONFIG_KEY_$i")
        if ($existingKey) { $existingKeys[$existingKey] = $true }
    }

    foreach ($key in $settings.Keys) {
        if ($existingKeys.ContainsKey($key)) { continue }
        [Environment]::SetEnvironmentVariable("GIT_CONFIG_KEY_$count", $key)
        [Environment]::SetEnvironmentVariable("GIT_CONFIG_VALUE_$count", $settings[$key])
        $count++
    }
    $env:GIT_CONFIG_COUNT = "$count"

    Enable-GitGlobalLongPaths
}

# ============================================================================
# Enable-GitGlobalLongPaths: make sure the git global configuration has core.longpaths=true
#   cargo uses libgit2 (git2-rs) to check out git dependencies and their submodules (even with CARGO_NET_GIT_FETCH_WITH_CLI set, only the fetch goes through the
#   git CLI, while checkout still goes through libgit2). libgit2 only reads configuration files such as ~/.gitconfig and does not recognize the GIT_CONFIG_COUNT environment variable,
#   so process-level environment variables alone cannot let cargo check out the very long file names of rusty_v8 (path too long ... icu_calendar ... .snap).
#   Codex's own CI (setup-ci/action.yml) likewise runs `git config --global core.longpaths true`.
#   Set AGENTOS_SKIP_GIT_GLOBAL_LONGPATHS=1 to skip modifying the global configuration.
# ============================================================================
function Enable-GitGlobalLongPaths {
    if ($env:AGENTOS_SKIP_GIT_GLOBAL_LONGPATHS -eq "1") {
        Write-LpWarn "Skipped the git global core.longpaths setting (AGENTOS_SKIP_GIT_GLOBAL_LONGPATHS=1); cargo may fail to check out git dependencies with very long file names"
        return
    }

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $current = "$(& git config --global --get core.longpaths 2>$null)".Trim()
        if ($current -ne "true") {
            & git config --global core.longpaths true 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Write-LpInfo "Set the git global config core.longpaths=true (needed by cargo/libgit2 to check out dependencies with long file names; also recommended by Codex CI and the Flutter docs)"
            } else {
                Write-LpWarn "Failed to set git global core.longpaths, run manually: git config --global core.longpaths true"
            }
        }
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }
}

# ============================================================================
# Get-ShortBuildRoot: return (and create) the short-path build root, used for deep outputs such as cargo target / pnpm deploy
#   Priority: AGENTOS_SHORT_BUILD_ROOT > <drive of the project>\aosb > %LOCALAPPDATA%\aosb
# ============================================================================
function Get-ShortBuildRoot {
    param([Parameter(Mandatory = $true)][string]$ProjectDir)

    if ($script:LpShortRoot) { return $script:LpShortRoot }

    $candidates = @()
    if ($env:AGENTOS_SHORT_BUILD_ROOT) { $candidates += $env:AGENTOS_SHORT_BUILD_ROOT }
    $driveRoot = [System.IO.Path]::GetPathRoot($ProjectDir)
    if ($driveRoot) { $candidates += (Join-Path $driveRoot "aosb") }
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA "aosb") }

    foreach ($candidate in $candidates) {
        try {
            New-Item -ItemType Directory -Path $candidate -Force -ErrorAction Stop | Out-Null
            $probe = Join-Path $candidate ".write-probe"
            Set-Content -LiteralPath $probe -Value "ok" -ErrorAction Stop
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            $script:LpShortRoot = $candidate
            return $script:LpShortRoot
        } catch {
            Write-LpWarn "Short-path build root is unavailable: $candidate ($($_.Exception.Message))"
        }
    }
    throw "Cannot create the short-path build root, set AGENTOS_SHORT_BUILD_ROOT to a writable short-path directory (e.g. D:\aosb)"
}

# ============================================================================
# Remove-PathLongAware: delete a file or directory tree, supporting paths >260 characters, without following junctions/symlinks
#   1. cmd /c rd /s /q \\?\path  (native long paths)
#   2. if leftovers remain, empty it with an empty-directory robocopy /MIR and then rd (robocopy likewise natively supports long paths)
#   If it still cannot be deleted in the end an exception is thrown; returns directly when the path does not exist.
# ============================================================================
function Remove-PathLongAware {
    param([Parameter(Mandatory = $true)][string]$Path)

    $literal = ConvertTo-LongPathLiteral $Path

    if ([System.IO.File]::Exists($literal)) {
        [System.IO.File]::SetAttributes($literal, [System.IO.FileAttributes]::Normal)
        [System.IO.File]::Delete($literal)
        return
    }
    if (-not [System.IO.Directory]::Exists($literal)) { return }

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            & cmd.exe /d /c "rd /s /q `"$literal`"" 2>&1 | Out-Null
            if (-not [System.IO.Directory]::Exists($literal)) { return }

            # Fallback: empty it by mirroring an empty directory (retrying on read-only/in-use), then delete the empty directory tree
            $emptyDir = Join-Path ([System.IO.Path]::GetTempPath()) ("aos-empty-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
            try {
                & robocopy.exe $emptyDir ([System.IO.Path]::GetFullPath($Path)) /MIR /R:1 /W:1 /NFL /NDL /NJH /NJS /NP 2>&1 | Out-Null
            } finally {
                Remove-Item -LiteralPath $emptyDir -Force -Recurse -ErrorAction SilentlyContinue
            }
            & cmd.exe /d /c "rd /s /q `"$literal`"" 2>&1 | Out-Null
            if (-not [System.IO.Directory]::Exists($literal)) { return }
            Start-Sleep -Seconds 1
        }
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }

    if ([System.IO.Directory]::Exists($literal)) {
        throw "Cannot delete directory (possibly in use by another process): $Path"
    }
}

# ============================================================================
# Copy-DirectoryLongAware: copy directory contents (robocopy /E, natively supports long paths)
#   ExcludeFiles: file names/wildcards for robocopy /XF; ExcludeDirs: directory names or full paths for robocopy /XD
#   robocopy exit codes <8 all mean success, and $LASTEXITCODE is reset at the end of the function to avoid a non-zero success code leaking to the caller.
# ============================================================================
function Copy-DirectoryLongAware {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [string[]]$ExcludeFiles = @(),
        [string[]]$ExcludeDirs = @()
    )

    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $copyArgs = @($Source, $Destination, "/E", "/COPY:DAT", "/DCOPY:DAT", "/R:2", "/W:1", "/NFL", "/NDL", "/NJH", "/NJS", "/NP")
    if ($ExcludeFiles.Count -gt 0) { $copyArgs += @("/XF") + $ExcludeFiles }
    if ($ExcludeDirs.Count -gt 0) { $copyArgs += @("/XD") + $ExcludeDirs }

    & robocopy.exe @copyArgs | Out-Null
    $robocopyExit = $LASTEXITCODE
    $global:LASTEXITCODE = 0
    if ($robocopyExit -ge 8) {
        throw "Directory copy failed: $Source -> $Destination (robocopy=$robocopyExit)"
    }
}

# ============================================================================
# Get-OverlongPaths: count the maximum path length in a directory tree and the overlong paths (>Limit characters)
#   Enumerated with cmd /c dir /s /b \\?\root, which does not silently miss entries beyond 260 the way Get-ChildItem -Recurse does.
#   Returned object: Total (number of entries) / Max (maximum length) / OverCount (number of entries exceeding Limit) / Longest (the 5 longest paths)
# ============================================================================
function Get-OverlongPaths {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [int]$Limit = 259
    )

    $total = 0
    $max = 0
    $overCount = 0
    $longest = New-Object System.Collections.Generic.List[string]

    $literal = ConvertTo-LongPathLiteral $Root
    if (-not [System.IO.Directory]::Exists($literal)) {
        return [pscustomobject]@{ Total = 0; Max = 0; OverCount = 0; Longest = @() }
    }

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & cmd.exe /d /c "dir /s /b /a `"$literal`"" 2>$null | ForEach-Object {
            $line = "$_"
            if (-not $line) { return }
            $display = if ($line.StartsWith('\\?\')) { $line.Substring(4) } else { $line }
            $length = $display.Length
            $total++
            if ($length -gt $max) { $max = $length }
            if ($length -gt $Limit) { $overCount++ }
            if ($length -gt $Limit -and $longest.Count -lt 5) { $longest.Add($display) }
        }
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }

    return [pscustomobject]@{ Total = $total; Max = $max; OverCount = $overCount; Longest = @($longest) }
}

# ============================================================================
# Common network retry functions (shared by the git pull of build_windows.ps1 and the cargo build of build_harness_windows.ps1)
#   This machine's connections to github.com / the LAN git server are intermittently unreachable (connect timeout 21s, Connection was reset, early EOF, etc.),
#   and any failed git / cargo network request would abort the whole build, so "network-type errors" are retried and other errors fail immediately.
# ============================================================================
function Get-PositiveIntEnv {
    param([string]$Name, [int]$Default)

    $parsed = 0
    $raw = [Environment]::GetEnvironmentVariable($Name)
    if ([int]::TryParse("$raw", [ref]$parsed) -and $parsed -ge 1) { return $parsed }
    return $Default
}

# Test-GitNetworkError: decide whether git / cargo output is a retryable network-type error
function Test-GitNetworkError {
    param([string]$Text)

    # A path that is too long is not a network problem, and retrying is pointless
    if ($Text -match 'path too long|Filename too long') { return $false }

    $patterns = @(
        'Failed to connect', 'Could not connect', "Couldn't connect", 'Could not resolve host', 'Connection timed out',
        'Connection reset', 'Connection was reset', 'Connection refused', 'Operation timed out', 'unable to access',
        'Recv failure', 'early EOF', 'unexpected disconnect', 'RPC failed', 'The remote end hung up',
        'SSL_ERROR', 'SSL connect error', 'schannel', 'Empty reply from server', 'transfer closed', 'TLS connection',
        'invalid index-pack output', 'Direct fetching of that commit failed',
        # cargo
        'spurious network error', 'network failure seems to have happened', 'failed to download', 'timed out',
        # The LAN git server occasionally reports "Failed to authenticate user" under high load, and retrying right away succeeds
        'Failed to authenticate', 'Authentication failed'
    )
    foreach ($pattern in $patterns) {
        if ($Text -match [regex]::Escape($pattern)) { return $true }
    }
    return $false
}

# ============================================================================
# Invoke-NativeWithNetworkRetry: run a native command, retrying only when the output is a network-type error (output echoed in real time)
#   On retry, downloads already completed are kept by the cache of cargo / git itself (such as the submodules already fetched in ~/.cargo/git/db).
#   Environment variables: AGENTOS_NET_MAX_ATTEMPTS (default 8), AGENTOS_NET_RETRY_DELAY (default 15 seconds)
# ============================================================================
function Invoke-NativeWithNetworkRetry {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [string[]]$Arguments = @(),
        [Parameter(Mandatory = $true)][string]$FailureMessage
    )

    $maxAttempts = Get-PositiveIntEnv -Name "AGENTOS_NET_MAX_ATTEMPTS" -Default 8
    $retryDelay = Get-PositiveIntEnv -Name "AGENTOS_NET_RETRY_DELAY" -Default 15

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $recent = New-Object System.Collections.Generic.Queue[string]
        $previousEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            # cargo / git write progress to stderr, and 2>&1 is treated as a terminating error under EAP=Stop, so it is temporarily relaxed here
            & $Command @Arguments 2>&1 | ForEach-Object {
                $line = "$_"
                Write-Host $line
                $recent.Enqueue($line)
                if ($recent.Count -gt 200) { [void]$recent.Dequeue() }
            }
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $previousEap
        }

        if ($exitCode -eq 0) {
            if ($attempt -gt 1) { Write-LpInfo "$Command succeeded on attempt $attempt" }
            return
        }
        if ($attempt -ge $maxAttempts -or -not (Test-GitNetworkError -Text ($recent -join "`n"))) {
            throw "$FailureMessage (exit=$exitCode)"
        }
        Write-LpWarn "$Command hit a network error ($attempt/$maxAttempts), retrying in ${retryDelay}s (already downloaded git data is kept)..."
        Start-Sleep -Seconds $retryDelay
    }
}

# ============================================================================
# Save-EnvVars / Restore-EnvVars: save and restore process environment variables (used together with try/finally)
# ============================================================================
function Save-EnvVars {
    param([string[]]$Names)

    $saved = @{}
    foreach ($name in $Names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
    return $saved
}

function Restore-EnvVars {
    param([hashtable]$Saved)

    foreach ($name in $Saved.Keys) {
        [Environment]::SetEnvironmentVariable($name, $Saved[$name])
    }
}

# ============================================================================
# Initialize-LongPathEnvironment: enable the long path workarounds uniformly before the build starts
#   1. process-level git long path configuration (must come before any git pull / submodule update)
#   2. detect the system LongPathsEnabled, only hinting and not modifying system settings
# ============================================================================
function Initialize-LongPathEnvironment {
    param([Parameter(Mandatory = $true)][string]$ProjectDir)

    Enable-GitLongPaths

    $systemLongPaths = $null
    try {
        $systemLongPaths = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction Stop).LongPathsEnabled
    } catch {
        $systemLongPaths = $null
    }

    if ($systemLongPaths -eq 1) {
        Write-LpInfo "LongPathsEnabled is enabled on the system; the script still uses core.longpaths / short-path target directories (cl.exe / cmake / ISCC are not affected by this switch)"
    } else {
        Write-LpInfo "LongPathsEnabled is not enabled on the system (requires administrator rights, the script does not change it); workarounds enabled: git core.longpaths=true, cargo target and pnpm deploy use short directories, delete/copy use robocopy / rd \\?\"
    }
    Write-LpInfo "Short-path build root: $(Get-ShortBuildRoot -ProjectDir $ProjectDir)"

    # Machines without an SSH private key: rewrite git@host: style dependency addresses to HTTPS during the build (see Enable-GitSshToHttpsFallback)
    Enable-GitSshToHttpsFallback
}

# ============================================================================
# Add-GitEnvConfigEntry: append a process-level git configuration entry via GIT_CONFIG_COUNT/KEY_n/VALUE_n
#   The same key may appear several times (such as multiple values of url.<base>.insteadOf); when both key and value are identical it is not appended again.
# ============================================================================
function Add-GitEnvConfigEntry {
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$Value
    )

    $count = 0
    $parsed = 0
    if ([int]::TryParse("$env:GIT_CONFIG_COUNT", [ref]$parsed) -and $parsed -ge 0) { $count = $parsed }

    for ($i = 0; $i -lt $count; $i++) {
        if (([Environment]::GetEnvironmentVariable("GIT_CONFIG_KEY_$i") -eq $Key) -and
            ([Environment]::GetEnvironmentVariable("GIT_CONFIG_VALUE_$i") -eq $Value)) {
            return
        }
    }

    [Environment]::SetEnvironmentVariable("GIT_CONFIG_KEY_$count", $Key)
    [Environment]::SetEnvironmentVariable("GIT_CONFIG_VALUE_$count", $Value)
    $env:GIT_CONFIG_COUNT = "$($count + 1)"
}

# ============================================================================
# Test-GitSshUsable: non-interactively detect whether this machine can authenticate git@<host> over SSH
#   BatchMode=yes does not pop up a passphrase prompt; StrictHostKeyChecking=yes does not write known_hosts (an unknown host is treated as unusable).
#   When GitLab authentication succeeds the exit code of `ssh -T` is 0; with no private key / not authorized (Permission denied) it is 255.
# ============================================================================
function Test-GitSshUsable {
    param([Parameter(Mandatory = $true)][string]$SshHost)

    $ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
    if (-not $ssh) { return $false }

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & $ssh.Source -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=yes -T "git@$SshHost" 2>&1 | Out-Null
        return ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }
}

# ============================================================================
# Enable-GitSshToHttpsFallback: when this machine cannot authenticate over SSH, rewrite git's SSH addresses to HTTPS during the build
#   Background: some pubspec.yaml files declare git dependencies in the git@<host>:... form,
#   `dart pub get` runs `git clone --mirror git@...`; a machine without an SSH private key gets Permission denied.
#   The HTTPS address of the same host can authenticate through Git Credential Manager.
#   Approach: inject url.<https>.insteadOf through GIT_CONFIG_* (effective only for the current build process and its child processes, without modifying ~/.gitconfig or pubspec).
#   When SSH is usable (auto-detected) it is kept as is, with no rewriting at all.
#   Environment variables:
#     AGENTOS_GIT_SSH_TO_HTTPS    auto (default, rewrite only when SSH is detected as unavailable) | 1 (force rewriting) | 0 (off)
#     AGENTOS_GIT_SSH_HOST        SSH host name (default github.com)
#     AGENTOS_GIT_HTTPS_BASE      corresponding HTTPS prefix (default https://github.com/)
# ============================================================================
function Enable-GitSshToHttpsFallback {
    $mode = "$env:AGENTOS_GIT_SSH_TO_HTTPS".Trim().ToLowerInvariant()
    if ($mode -eq "0") { return }

    $sshHost = if ($env:AGENTOS_GIT_SSH_HOST) { $env:AGENTOS_GIT_SSH_HOST.Trim() } else { "github.com" }
    $httpsBase = if ($env:AGENTOS_GIT_HTTPS_BASE) { $env:AGENTOS_GIT_HTTPS_BASE.Trim() } else { "https://github.com/" }
    if (-not $httpsBase.EndsWith("/")) { $httpsBase += "/" }

    if ($mode -ne "1" -and (Test-GitSshUsable -SshHost $sshHost)) { return }

    $key = "url.$httpsBase.insteadOf"
    Add-GitEnvConfigEntry -Key $key -Value "git@${sshHost}:"
    Add-GitEnvConfigEntry -Key $key -Value "ssh://git@$sshHost/"
    Write-LpInfo "SSH authentication to ${sshHost} is unavailable on this machine, rewriting git@${sshHost}: to $httpsBase during the build (process-level only, git config is not modified; set AGENTOS_GIT_SSH_TO_HTTPS=0 to disable)"
}

# ============================================================================
# New-SubstDrive / Remove-SubstDrive: map a directory to a free drive letter (searching backwards from Z:), shortening the path seen by tools that do not support long paths
#   Mapping failure (no free drive letter / subst unavailable) returns $null, and the caller should fall back to the original path.
#   The caller must call Remove-SubstDrive in finally, otherwise the drive letter stays around when the script exits abnormally.
# ============================================================================
function New-SubstDrive {
    param([Parameter(Mandatory = $true)][string]$Path)

    $candidate = (90..65 | ForEach-Object { [string][char]$_ } | Where-Object { -not (Test-Path "${_}:\") } | Select-Object -First 1)
    if (-not $candidate) { return $null }

    $drive = "${candidate}:"
    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & subst.exe $drive $Path 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { return $null }
        return $drive
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }
}

function Remove-SubstDrive {
    param([string]$Drive)

    if (-not $Drive) { return }
    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & subst.exe $Drive /d 2>&1 | Out-Null
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }
}

# ============================================================================
# Get-InstallerDefaultDirLength: estimate the number of characters of the default install directory from DefaultDirName in the .iss
#   Where {autopf} lands depends on whether [Setup] declares ArchitecturesInstallIn64BitMode:
#     declared -> C:\Program Files; not declared -> C:\Program Files (x86) (32-bit install mode).
#   This project's iss does not declare it, so it installs by default into `C:\Program Files (x86)\AgentOS Desktop` (38 characters), not 32 characters -- earlier an estimate based on
#   `C:\Program Files` made the budget 6 characters too large, and the directory `...\preview-architecture-review` failed to be created on users' machines.
#   When it cannot be parsed (including unknown constants / preprocessor expressions) the conservative value 38 is returned.
# ============================================================================
function Get-InstallerDefaultDirLength {
    param([Parameter(Mandatory = $true)][string]$IssFile)

    $fallback = 38
    if (-not (Test-Path -LiteralPath $IssFile)) { return $fallback }

    try {
        $text = [System.IO.File]::ReadAllText($IssFile, [System.Text.Encoding]::UTF8)
        $dirMatch = [regex]::Match($text, '(?im)^\s*DefaultDirName\s*=\s*(.+?)\s*$')
        if (-not $dirMatch.Success) { return $fallback }

        $pf86 = [Environment]::GetEnvironmentVariable("ProgramFiles(x86)")
        if (-not $pf86) { $pf86 = "C:\Program Files (x86)" }
        $pf64 = [Environment]::GetEnvironmentVariable("ProgramW6432")
        if (-not $pf64) { $pf64 = "C:\Program Files" }

        $is64 = [regex]::IsMatch($text, '(?im)^\s*ArchitecturesInstallIn64BitMode\s*=\s*\S+')
        $autopf = if ($is64) { $pf64 } else { $pf86 }

        $expanded = $dirMatch.Groups[1].Value.Trim()
        $expanded = [regex]::Replace($expanded, '(?i)\{autopf32\}', { param($m) $pf86 })
        $expanded = [regex]::Replace($expanded, '(?i)\{autopf64\}', { param($m) $pf64 })
        $expanded = [regex]::Replace($expanded, '(?i)\{autopf\}', { param($m) $autopf })

        # When unresolved constants / preprocessor expressions remain the length cannot be determined, so a conservative value is used
        if ($expanded.Contains('{') -or $expanded.Contains('#')) { return $fallback }
        return $expanded.Length
    } catch {
        return $fallback
    }
}

# ============================================================================
# Get-DirectoryFileMap: enumerate all files under a directory, returning @{ lowercase relative path = full \\?\ path }; returns $null when the directory does not exist
#   Uses cmd /c dir /s /b (Get-ChildItem of PS 5.1 silently misses entries beyond 260).
# ============================================================================
function Get-DirectoryFileMap {
    param([Parameter(Mandatory = $true)][string]$Dir)

    $literal = ConvertTo-LongPathLiteral $Dir
    if (-not [System.IO.Directory]::Exists($literal)) { return $null }

    $map = @{}
    $prefixLength = $literal.Length + 1
    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & cmd.exe /d /c "dir /s /b /a-d `"$literal`"" 2>$null | ForEach-Object {
            $line = "$_"
            if ($line.Length -gt $prefixLength) { $map[$line.Substring($prefixLength).ToLowerInvariant()] = $line }
        }
    } finally {
        $ErrorActionPreference = $previousEap
        $global:LASTEXITCODE = 0
    }
    return $map
}

# ============================================================================
# Test-DirectoryTreeIdentical: returns $true only when the file lists / sizes / SHA256 of two directory trees are all identical
# ============================================================================
function Test-DirectoryTreeIdentical {
    param(
        [Parameter(Mandatory = $true)][string]$DirA,
        [Parameter(Mandatory = $true)][string]$DirB
    )

    $mapA = Get-DirectoryFileMap -Dir $DirA
    $mapB = Get-DirectoryFileMap -Dir $DirB
    if ($null -eq $mapA -or $null -eq $mapB) { return $false }
    if ($mapA.Count -eq 0 -or $mapA.Count -ne $mapB.Count) { return $false }

    foreach ($key in $mapA.Keys) {
        if (-not $mapB.ContainsKey($key)) { return $false }
        try {
            $lengthA = (New-Object System.IO.FileInfo $mapA[$key]).Length
            $lengthB = (New-Object System.IO.FileInfo $mapB[$key]).Length
            if ($lengthA -ne $lengthB) { return $false }
            $hashA = (Get-FileHash -LiteralPath $mapA[$key] -Algorithm SHA256).Hash
            $hashB = (Get-FileHash -LiteralPath $mapB[$key] -Algorithm SHA256).Hash
            if ($hashA -ne $hashB) { return $false }
        } catch {
            return $false
        }
    }
    return $true
}

# ============================================================================
# Get-NodeModulesPackageRoot: from a file's relative path, take the innermost node_modules package it belongs to
#   Returns $null (not inside a node_modules package) or [pscustomobject]@{ Segments; NodeModulesIndex; Name; RelRoot }
#   Name looks like "lodash" or "@scope\pkg"; RelRoot is the package root directory's relative path.
# ============================================================================
function Get-NodeModulesPackageRoot {
    param([Parameter(Mandatory = $true)][string]$RelativePath)

    $segments = @($RelativePath -split '\\')
    $index = -1
    for ($i = $segments.Count - 2; $i -ge 0; $i--) {
        if ($segments[$i] -ieq 'node_modules') { $index = $i; break }
    }
    if ($index -lt 0 -or ($index + 1) -ge ($segments.Count - 1)) { return $null }

    $nameLength = 1
    if ($segments[$index + 1].StartsWith('@')) { $nameLength = 2 }
    $rootIndex = $index + $nameLength
    # The file must be inside the package directory, not directly under node_modules
    if ($rootIndex -gt ($segments.Count - 2)) { return $null }

    return [pscustomobject]@{
        Segments         = $segments
        NodeModulesIndex = $index
        Name             = ($segments[($index + 1)..$rootIndex] -join '\')
        RelRoot          = ($segments[0..$rootIndex] -join '\')
    }
}

# ============================================================================
# Invoke-InstallPathBudget: guarantee that the files and directories in the installer do not exceed the path length Setup.exe can handle under the default install directory
#   Background (measured, Inno Setup 6.7.1, LongPathsEnabled=0 i.e. the Windows default; probed with a 38-character install directory, converted into relative paths inside Release):
#     - full file path > 259 characters (relative > 220)             -> Error 3 "The system cannot find the path specified", and the whole install aborts
#     - full path of the directory containing the file > 241 characters (relative > 202)   -> same as above (the directory itself can be created, but writing files into it fails; Setup writes files through temporary files)
#     - any directory (including an empty one) with a full path > 247 characters (relative > 208) -> Error 206 "The filename or extension is too long" (the CreateDirectory limit MAX_PATH-12)
#   When Source uses createallsubdirs / recursesubdirs, empty directories are created too, so directories must be checked like files.
#   The ISCC compiler itself cannot read source paths >260 characters either (see the subst mapping of the Release directory in build_windows.ps1).
#   Budget (path length relative to $Root): Budget = 259 - (default install directory length + 1); FileParentBudget = Budget - 18; DirBudget = Budget - 12.
#   Order of handling over-budget files:
#     1. optional content inside node_modules (tests / fixtures / docs / examples directories, *.md, *.map): deleted and summarized by package
#     2. other files inside node_modules packages: if the package has a copy with a file-by-file identical SHA256 in the nearest upper node_modules
#        (pnpm deploy often places the same workspace package once more in a nested node_modules), the nested copy is deleted;
#        Node resolution looks upward and finds the upper copy of the same version, so behavior is unchanged. Compare only with the "nearest upper copy of the same name", because Node takes the nearest one.
#     3. parent directories that become empty after deletion are cleaned up too (otherwise createallsubdirs would still create these empty directories on users' machines)
#     4. other over-budget directories: empty directories are deleted directly, and non-empty ones become Remaining
#     5. other over-budget files: not deleted and become Remaining, and the caller decides whether to abort the build (to avoid silently losing runtime files)
#   Returned object: Budget / FileParentBudget / DirBudget / OverCount (number of over-budget files) / Pruned / PrunedBytes /
#             PrunedPackages (hashtable: package name -> file count) / PrunedDirs (number of empty directories deleted) /
#             DedupedPackages (array, relative paths of the duplicate nested packages deleted) / Remaining (array, files as relative paths, directories prefixed with "[dir] ")
# ============================================================================
function Invoke-InstallPathBudget {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [int]$Budget = 220,
        [int]$DirBudget = 0,
        [int]$FileParentBudget = 0
    )

    if ($DirBudget -le 0) { $DirBudget = $Budget - 12 }
    if ($FileParentBudget -le 0) { $FileParentBudget = $Budget - 18 }

    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $prefixLength = $rootFull.Length + 1
    $literalRoot = ConvertTo-LongPathLiteral $rootFull

    # Enumerate over-budget entries (relative paths): $Kind = "a-d" (files: total length or parent directory length exceeded) or "ad" (directories: length exceeded)
    function Get-RelativePathsOver {
        param([string]$Kind, [int]$Limit, [int]$ParentLimit)

        $found = New-Object System.Collections.Generic.List[string]
        if (-not [System.IO.Directory]::Exists($literalRoot)) { return @() }
        $previousEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & cmd.exe /d /c "dir /s /b /$Kind `"$literalRoot`"" 2>$null | ForEach-Object {
                $line = "$_"
                if (-not $line) { return }
                $display = if ($line.StartsWith('\\?\')) { $line.Substring(4) } else { $line }
                $relLength = $display.Length - $prefixLength
                $over = $relLength -gt $Limit
                if (-not $over -and $Kind -eq "a-d") {
                    $slash = $display.LastIndexOf('\')
                    if (($slash - $prefixLength) -gt $ParentLimit) { $over = $true }
                }
                if ($over) { $found.Add($display.Substring($prefixLength)) }
            }
        } finally {
            $ErrorActionPreference = $previousEap
            $global:LASTEXITCODE = 0
        }
        return @($found)
    }

    # Delete a directory when it is empty (non-recursive, never deleting a non-empty directory); returns whether it was deleted
    function Remove-DirectoryIfEmpty {
        param([string]$RelativeDir)

        $literal = ConvertTo-LongPathLiteral (Join-Path $rootFull $RelativeDir)
        try {
            if (-not [System.IO.Directory]::Exists($literal)) { return $false }
            if (@([System.IO.Directory]::GetFileSystemEntries($literal)).Count -ne 0) { return $false }
            [System.IO.Directory]::Delete($literal)
            return $true
        } catch {
            return $false
        }
    }

    # Clean up parent directories that became empty, going upward from a relative path, and return the number of directories cleaned
    function Remove-EmptyParents {
        param([string]$RelativePath)

        $removed = 0
        $parent = $RelativePath
        while ($true) {
            $slash = $parent.LastIndexOf('\')
            if ($slash -lt 0) { break }
            $parent = $parent.Substring(0, $slash)
            if (Remove-DirectoryIfEmpty -RelativeDir $parent) { $removed++ } else { break }
        }
        return $removed
    }

    $overFiles = Get-RelativePathsOver -Kind "a-d" -Limit $Budget -ParentLimit $FileParentBudget

    # Only tests / fixtures / docs / sourcemaps inside node_modules are treated as optional content
    $optionalPatterns = @(
        '(?i)(^|\\)node_modules\\.+\\(tests?|__tests__|__fixtures__|fixtures|examples?|docs?)\\',
        '(?i)(^|\\)node_modules\\.+\.(md|markdown|map)$'
    )

    $pruned = 0
    $prunedBytes = [long]0
    $prunedDirs = 0
    $prunedPackages = @{}
    $dedupedPackages = New-Object System.Collections.Generic.List[string]
    $remaining = New-Object System.Collections.Generic.List[string]

    foreach ($rel in $overFiles) {
        $fullLiteral = ConvertTo-LongPathLiteral (Join-Path $rootFull $rel)
        # Other violating files in the same deduplicated package were already deleted with the package
        if (-not [System.IO.File]::Exists($fullLiteral)) { continue }

        $isOptional = $false
        foreach ($pattern in $optionalPatterns) {
            if ($rel -match $pattern) { $isOptional = $true; break }
        }

        if ($isOptional) {
            try {
                $size = [long]0
                try { $size = (New-Object System.IO.FileInfo $fullLiteral).Length } catch { $size = 0 }
                Remove-PathLongAware -Path (Join-Path $rootFull $rel)
                $pruned++
                $prunedBytes += $size
                $package = "(other)"
                if ($rel -match '(?i)^.*node_modules\\((?:@[^\\]+\\)?[^\\]+)\\') { $package = $Matches[1] }
                if ($prunedPackages.ContainsKey($package)) { $prunedPackages[$package]++ } else { $prunedPackages[$package] = 1 }
                $prunedDirs += Remove-EmptyParents -RelativePath $rel
            } catch {
                $remaining.Add($rel)
            }
            continue
        }

        # Non-optional file: try to deduplicate the nested package of the same version
        $deduped = $false
        $packageInfo = Get-NodeModulesPackageRoot -RelativePath $rel
        if ($null -ne $packageInfo) {
            for ($k = $packageInfo.NodeModulesIndex - 1; $k -ge 0; $k--) {
                if ($packageInfo.Segments[$k] -ine 'node_modules') { continue }
                $ancestorRel = ($packageInfo.Segments[0..$k] -join '\') + '\' + $packageInfo.Name
                $ancestorLiteral = ConvertTo-LongPathLiteral (Join-Path $rootFull $ancestorRel)
                if (-not [System.IO.Directory]::Exists($ancestorLiteral)) { continue }
                # Node takes the nearest upper package of the same name: compare only with the first one that exists, and give up if they are inconsistent
                if (Test-DirectoryTreeIdentical -DirA (Join-Path $rootFull $packageInfo.RelRoot) -DirB (Join-Path $rootFull $ancestorRel)) {
                    try {
                        Remove-PathLongAware -Path (Join-Path $rootFull $packageInfo.RelRoot)
                        $dedupedPackages.Add($packageInfo.RelRoot)
                        $prunedDirs += Remove-EmptyParents -RelativePath $packageInfo.RelRoot
                        $deduped = $true
                    } catch {
                        $deduped = $false
                    }
                }
                break
            }
        }
        if (-not $deduped) { $remaining.Add($rel) }
    }

    # Directory check: over-budget empty directories are deleted directly (they would still be created at install time), and non-empty directories become Remaining
    $overDirs = Get-RelativePathsOver -Kind "ad" -Limit $DirBudget -ParentLimit 0 | Sort-Object { $_.Length } -Descending
    foreach ($relDir in $overDirs) {
        if (Remove-DirectoryIfEmpty -RelativeDir $relDir) { $prunedDirs++; continue }
        if ([System.IO.Directory]::Exists((ConvertTo-LongPathLiteral (Join-Path $rootFull $relDir)))) {
            $remaining.Add("[dir] $relDir")
        }
    }

    return [pscustomobject]@{
        Budget           = $Budget
        FileParentBudget = $FileParentBudget
        DirBudget        = $DirBudget
        OverCount        = $overFiles.Count
        Pruned           = $pruned
        PrunedBytes      = $prunedBytes
        PrunedPackages   = $prunedPackages
        PrunedDirs       = $prunedDirs
        DedupedPackages  = @($dedupedPackages)
        Remaining        = @($remaining)
    }
}
