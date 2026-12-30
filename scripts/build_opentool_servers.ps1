<#
.SYNOPSIS
    Build the built-in OpenTool servers (file, websearch, markitdown, crawler, pty) into .ots packages for Windows x64 and
    install them as assets\bin\opentool-server\<name>\windows-x64\server.ots.

.DESCRIPTION
    PowerShell counterpart of scripts/build_opentool_servers.sh; automates scripts/build_opentool_server.md for Windows.
    For every server it resolves the sources (submodule packages\opentool-server-<name>, or a sibling directory), prepares
    what the build needs (SearXNG junction, Recoll sources, ..\opentool-python), runs `opentool server build` through the
    opentool daemon, exports the .ots and moves it into assets\bin. It finishes by regenerating and verifying
    manifest.windows-x64.json.

    Every server is built independently: a failure is reported at the end and does not stop the others. A server is built when
      - its server.ots is missing, or
      - the tag inside it differs from the version in assets\bin\opentool-server\<name>\server.json (that version is what the
        server is built and registered as; manifest.<platform>.json declares no per-server version), or
      - the submodule commits it was built from (build\setup-stamps) differ from the ones this repository pins now, or
      - -Force is given.
    Otherwise it is skipped. When server.json and the version declared by the server's own sources (pyproject.toml /
    package.json) differ, a prominent warning is printed (the build goes on with server.json's version).

    Prerequisites: assets\bin\opentool-cli and opentool-daemon (built by build_assets.ps1 / setup.ps1 / build_windows.ps1); Python 3.12 through
    the `py` launcher (`py -3.12`) for file / websearch / markitdown / crawler; Node.js + npm for pty; git; network access.

.PARAMETER Only
    Comma separated list of servers to build (default: all five).

.PARAMETER Force
    Rebuild servers that already have a server.ots.

.PARAMETER KeepRegistered
    Keep the built servers registered in the daemon after exporting them (default: remove them again).

.PARAMETER KeepDaemon
    Leave the daemon this script started running when it finishes.

.NOTES
    $env:OPENTOOL_BUILD_HOME  run the daemon with this user profile so its data directory (.opentool) is isolated
                              (default: build\opentool-home, so the registry of an installed AgentOS Desktop is never touched)
    $env:OPENTOOL_BUNDLE_VERSION  version written to the builtin manifest (default 0.5.3, as build_assets.ps1 / build_windows.ps1)
    $env:AGENTOS_SRC_MODE     auto | submodule | sibling, see scripts/lib/src_layout.ps1
#>
param(
    [string]$Only = "",
    [switch]$Force,
    [switch]$KeepRegistered,
    [switch]$KeepDaemon
)

$ErrorActionPreference = "Continue"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
$ParentDir = Split-Path -Parent $ProjectDir
$AssetsBin = Join-Path $ProjectDir "assets\bin"
$Platform = "windows-x64"
$ServerRoot = Join-Path $AssetsBin "opentool-server"
$Cli = Join-Path $AssetsBin "opentool-cli\$Platform\opentool.exe"
$Daemon = Join-Path $AssetsBin "opentool-daemon\$Platform\opentoold.exe"
$DaemonUrl = "http://127.0.0.1:19627/opentool-daemon"
$BundleVersion = if ($env:OPENTOOL_BUNDLE_VERSION) { $env:OPENTOOL_BUNDLE_VERSION } else { "0.5.3" }
$LogDir = Join-Path $ProjectDir "build\opentool-servers"
# The builds register their servers in the registry of the daemon they run in. In the default user profile that is the registry of an installed
# AgentOS Desktop, whose protected built-in servers carry the same name:version (e.g. opentool-server-markitdown:0.1.1): the export of a build then fails
# with "Ambiguous Server reference", and a failed build leaves a stray entry behind. So the daemon runs with a profile of its own (build\opentool-home)
# unless $env:OPENTOOL_BUILD_HOME names another one.
$BuildHome = if ($env:OPENTOOL_BUILD_HOME) { $env:OPENTOOL_BUILD_HOME } else { Join-Path $ProjectDir "build\opentool-home" }
$MinOtsBytes = 1MB
$AllServers = @("file", "websearch", "markitdown", "crawler", "pty")

. (Join-Path $ScriptDir "lib\src_layout.ps1")

# server name -> Opentoolfile used on Windows
$OpentoolFiles = @{
    "file"       = "Opentoolfile.windows"
    "websearch"  = "Opentoolfile.windows"
    "markitdown" = "Opentoolfile"
    "crawler"    = "Opentoolfile"
    "pty"        = "Opentoolfile"
}

function Log-Info    { param([string]$Message) Write-Host "[ots] $Message" -ForegroundColor Cyan }
function Log-Warn    { param([string]$Message) Write-Host "[ots][WARN] $Message" -ForegroundColor Yellow }
function Log-Error   { param([string]$Message) Write-Host "[ots][ERROR] $Message" -ForegroundColor Red }
function Log-Success { param([string]$Message) Write-Host "[ots][OK] $Message" -ForegroundColor Green }

$servers = $AllServers
if ($Only) { $servers = @($Only -split '[,\s]+' | Where-Object { $_ }) }
foreach ($name in $servers) {
    if ($AllServers -notcontains $name) {
        Log-Error "Unknown server '$name' (available: $($AllServers -join ' '))"
        exit 2
    }
}

if (-not ([Environment]::Is64BitOperatingSystem)) {
    Log-Error "This script builds the windows-x64 packages and needs a 64-bit Windows."
    exit 2
}

$okList = New-Object System.Collections.ArrayList
$skipList = New-Object System.Collections.ArrayList
$failList = New-Object System.Collections.ArrayList
$versionWarnings = New-Object System.Collections.ArrayList   # server.json version differs from the version the sources declare (warned, not fatal)
$unstamped = New-Object System.Collections.ArrayList         # skipped servers without a build stamp: a moved source pin cannot be noticed for them
$workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agentos-ots-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $workDir | Out-Null
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$script:DaemonProc = $null

function Record-Fail {
    param([string]$Name, [string]$Message)
    [void]$failList.Add("  - ${Name}: $Message")
    Log-Error "${Name}: $Message"
}

# ---------------------------------------------------------------------------
# Daemon
# ---------------------------------------------------------------------------
function Test-DaemonUp {
    try {
        $null = Invoke-WebRequest -Uri $DaemonUrl -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
        return $true
    } catch {
        # any HTTP answer (the daemon replies 404 for this route) means it is up; only connection errors mean it is not
        return [bool]($_.Exception.Response)
    }
}

$DaemonPidFile = Join-Path $LogDir "daemon.pid"   # pid of the daemon started by the latest run (tells a leftover from a foreign daemon)
$script:DaemonBlocked = $false                     # set once a daemon this script does not own occupies the port

function Stop-OwnDaemon {
    if ($script:DaemonProc -and -not $script:DaemonProc.HasExited) {
        Stop-Process -Id $script:DaemonProc.Id -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
    }
    if ($script:DaemonProc) { Remove-Item $DaemonPidFile -Force -ErrorAction SilentlyContinue }
    $script:DaemonProc = $null
}

function Get-DaemonListenerPid {
    try {
        $c = Get-NetTCPConnection -LocalPort 19627 -State Listen -ErrorAction Stop | Select-Object -First 1
        return [int]$c.OwningProcess
    } catch {
        return 0
    }
}

# Something already answers on the daemon port. A daemon left over by an earlier run of this script (-KeepDaemon, interrupted
# run) is stopped so it can be restarted. Anything else - typically the installed AgentOS Desktop app - is NOT touched and not
# used: its environment is unknown and the builds would register / remove servers in its live registry.
function Release-RunningDaemon {
    $lp = Get-DaemonListenerPid
    $recorded = ""
    if (Test-Path $DaemonPidFile) { $recorded = [string](Get-Content $DaemonPidFile -ErrorAction SilentlyContinue | Select-Object -First 1) }
    if ($lp -gt 0 -and $recorded -eq [string]$lp) {
        Log-Info "Stopping the opentool daemon left over from an earlier run (pid $lp)..."
        Stop-Process -Id $lp -Force -ErrorAction SilentlyContinue
        for ($i = 0; $i -lt 20 -and (Test-DaemonUp); $i++) { Start-Sleep -Seconds 1 }
        Remove-Item $DaemonPidFile -Force -ErrorAction SilentlyContinue
        if (Test-DaemonUp) {
            Log-Error "The leftover opentool daemon (pid $lp) did not stop; stop it manually and re-run."
            return $false
        }
        return $true
    }
    $who = if ($lp -gt 0) { " (pid $lp)" } else { "" }
    Log-Error "Port 19627 is already served by an opentool daemon that this script did not start$who."
    Log-Error "It is not reused: its environment is unknown, and the builds would change the server registry of that daemon."
    Log-Error "Quit AgentOS Desktop (or stop that daemon), then re-run: scripts\build_opentool_servers.ps1"
    return $false
}

# The daemon must run in its own console (a daemon without one exits), so it is started in a minimized window.
function Ensure-Daemon {
    if ($script:DaemonBlocked) { return $false }
    if ($script:DaemonProc -and -not $script:DaemonProc.HasExited -and (Test-DaemonUp)) { return $true }
    $script:DaemonProc = $null
    if (Test-DaemonUp) {
        if (-not (Release-RunningDaemon)) { $script:DaemonBlocked = $true; return $false }
    }

    Log-Info "Starting the opentool daemon..."
    $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME }
    New-Item -ItemType Directory -Force -Path $BuildHome | Out-Null
    $env:USERPROFILE = $BuildHome
    $env:HOME = $BuildHome
    try {
        $script:DaemonProc = Start-Process -FilePath $Daemon -WindowStyle Minimized -PassThru
        New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
        Set-Content -Path $DaemonPidFile -Value $script:DaemonProc.Id
    } finally {
        $env:USERPROFILE = $saved.USERPROFILE
        $env:HOME = $saved.HOME
    }

    for ($i = 0; $i -lt 120; $i++) {
        if (Test-DaemonUp) { return $true }
        if ($script:DaemonProc.HasExited) {
            Log-Error "The opentool daemon exited right after starting."
            $script:DaemonProc = $null
            return $false
        }
        Start-Sleep -Seconds 1
    }
    Log-Error "The opentool daemon did not answer on $DaemonUrl within 120s."
    Stop-OwnDaemon
    return $false
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
# The version of a server is read with Get-OtsDeclaredVersion (scripts\lib\src_layout.ps1) from
# assets\bin\opentool-server\<name>\server.json; it becomes the --tag of the build and the tag inside the exported server.ots.

# Why Get-OtsState asked for a rebuild.
function Get-RebuildReason {
    param([string]$Name, [string]$State)
    switch ($State) {
        "tag-mismatch" {
            $builtFile = Join-Path $ServerRoot "$Name\$Platform\server.ots"
            return "the built server.ots is tagged $(Get-OtsBuiltVersion -File $builtFile) but server.json declares $(Get-OtsDeclaredVersion -Name $Name)"
        }
        "stale" { return "the pinned sources changed since it was built ($((Get-OtsSourcePaths -Name $Name) -join ' '))" }
    }
    return "no server.ots"
}

# The sources declare another version than server.json: warn loudly, the build goes on.
function Write-SourceVersionWarning {
    param([string]$Name, [string]$Tag, [string]$Src)
    $sv = Get-OtsSourceVersion -Dir $Src
    if (-not $sv -or $sv -eq $Tag) { return }
    [void]$versionWarnings.Add("  - ${Name}: server.json declares $Tag, the sources declare $sv ($Src)")
    Log-Warn "!!!! VERSION MISMATCH in ${Name}: server.json declares $Tag, the server's own sources declare $sv"
    Log-Warn "!!!! The build goes on and the package is built and registered as $Tag (server.json decides); make the two agree"
}

function Test-OtsReady {
    param([string]$Path)
    return (Test-Path $Path -PathType Leaf) -and ((Get-Item $Path).Length -gt $MinOtsBytes)
}

# Drop earlier registrations of the same name:tag so the build does not collide with them.
function Remove-Registered {
    param([string]$ServerName, [string]$Tag)
    try {
        $json = & $Cli server ls --json 2>$null | Out-String
        $data = $json | ConvertFrom-Json
        foreach ($s in @($data.servers)) {
            if ($s.name -eq $ServerName -and $s.version -eq $Tag -and $s.id) {
                & $Cli server rm $s.id 2>&1 | Out-Null
            }
        }
    } catch {
        # nothing registered / daemon not answering: nothing to remove
    }
}

# markitdown / crawler run `python tool/build_binary.py ...` through the daemon, whose build shell has its own PATH (not the one of this
# script): the first python there is often 3.13/3.14. build_binary.py creates `.venv` with the interpreter that runs it, but reuses an
# existing one. Python 3.14 has no wheels for part of the pinned dependencies (crawler: lxml is compiled from source and fails;
# pip reports "ResolutionImpossible"), so `.venv` is created here with Python 3.12 (`py -3.12`) and an existing `.venv` that
# was created by another interpreter is dropped first. `.venv` is an ignored build artifact.
function Initialize-PythonVenv {
    param([string]$ServerDir)
    $venv = Join-Path $ServerDir ".venv"
    $cfg = Join-Path $venv "pyvenv.cfg"
    if (Test-Path $cfg -PathType Leaf) {
        $line = Get-Content $cfg | Where-Object { $_ -match '^\s*version\s*=' } | Select-Object -First 1
        if ($line -match '=\s*3\.12\.') { return $true }
        Log-Warn "Removing $venv ($(if ($line) { $line.Trim() } else { 'unknown python version' })): it was not created by Python 3.12"
    }
    if (Test-Path $venv) { Remove-Item -Recurse -Force $venv }
    & py -3.12 -m venv $venv
    if ($LASTEXITCODE -ne 0) { Log-Error "py -3.12 -m venv $venv failed"; return $false }
    Log-Info "Created $venv with Python 3.12"
    return $true
}

# file / markitdown / crawler / websearch install ..\opentool-python in editable mode.
# opentool-python is cloned on demand from scripts\pins\opentool-python.pin (not a submodule).
function Ensure-OpentoolPythonSibling {
    param([string]$ServerDir)
    $want = Join-Path (Split-Path -Parent $ServerDir) "opentool-python"
    if (Test-Path $want) { return }
    Ensure-OpentoolPythonSources
    $pythonSrc = Resolve-SrcDir "opentool-python"
    if (Test-Path (Join-Path $pythonSrc "pyproject.toml")) {
        New-Item -ItemType Junction -Path $want -Target $pythonSrc | Out-Null
        return
    }
    Log-Warn "opentool-python is not available next to $(Split-Path -Leaf $ServerDir)"
}

# vendor\recoll is a gitlink of the file server repository without a .gitmodules entry, so git never fetches it.
# Clone the revision pinned in vendor\recoll-source.json.
function Ensure-RecollSources {
    param([string]$ServerDir)
    $dest = Join-Path $ServerDir "vendor\recoll"
    $meta = Join-Path $ServerDir "vendor\recoll-source.json"
    if (Test-Path (Join-Path $dest "src\meson.build")) { return $true }
    if (-not (Test-Path $meta)) { Log-Error "Missing $meta"; return $false }
    $info = Get-Content $meta -Raw | ConvertFrom-Json
    Log-Info "Fetching Recoll sources ($($info.revision)) from $($info.repository) ..."
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    if (-not (Test-Path (Join-Path $dest ".git"))) {
        & git -C $dest init -q
        & git -C $dest remote add origin $info.repository
    }
    & git -C $dest fetch -q --depth 1 origin $info.revision 2>$null
    if ($LASTEXITCODE -ne 0) {
        Log-Warn "The server does not serve single commits; fetching the full Recoll history (slower)"
        & git -C $dest fetch -q origin
        if ($LASTEXITCODE -ne 0) { return $false }
    }
    & git -C $dest checkout -q --detach $info.revision
    if ($LASTEXITCODE -ne 0) { return $false }
    return (Test-Path (Join-Path $dest "src\meson.build"))
}

# ---------------------------------------------------------------------------
# Build one server
# ---------------------------------------------------------------------------
function Build-Server {
    param([string]$Name)

    $serverName = "opentool-server-$Name"
    $destDir = Join-Path $ServerRoot "$Name\$Platform"
    $dest = Join-Path $destDir "server.ots"
    $log = Join-Path $LogDir "$Name.log"

    if ($script:DaemonBlocked) {
        Record-Fail $Name "not built: the opentool daemon port is occupied by a daemon this script does not own (see the error above)"
        return
    }

    $tag = Get-OtsDeclaredVersion -Name $Name
    if (-not $tag) { Record-Fail $Name "cannot read the version from $ServerRoot\$Name\server.json"; return }
    $src = Resolve-SrcDir $serverName
    $opentoolfile = $OpentoolFiles[$Name]
    if (-not (Test-Path (Join-Path $src $opentoolfile))) {
        Record-Fail $Name "no sources at $src (needs $opentoolfile). Initialise them with: git submodule update --init --depth 1 packages/$serverName"
        return
    }

    Log-Info "=== $Name $tag ===  (sources: $src)"
    Write-SourceVersionWarning -Name $Name -Tag $tag -Src $src
    Add-BuildSideEffectTracking -Dir $src

    switch ($Name) {
        { @("file", "markitdown", "crawler", "websearch") -contains $_ } {
            & py -3.12 -c "import venv, ensurepip" 2>$null
            if ($LASTEXITCODE -ne 0) {
                Record-Fail $Name "Python 3.12 with venv is required through the py launcher (py -3.12); install it from https://www.python.org/downloads/"
                return
            }
            Ensure-OpentoolPythonSibling -ServerDir $src
            if (@("markitdown", "crawler") -contains $Name) {
                if (-not (Initialize-PythonVenv -ServerDir $src)) { Record-Fail $Name "could not create the Python 3.12 virtual environment"; return }
            }
            Add-BuildSideEffectTracking -Dir (Resolve-SrcDir "opentool-python")
            Add-ExcludeInRepo -Dir (Resolve-SrcDir "opentool-python") -Patterns @("__pycache__/", "*.egg-info/")
        }
        "pty" {
            if (-not (Get-Command node -ErrorAction SilentlyContinue) -or -not (Get-Command npm -ErrorAction SilentlyContinue)) {
                Record-Fail $Name "Node.js and npm are required (https://nodejs.org)"
                return
            }
            Add-ExcludeInRepo -Dir $src -Patterns @("/build/")
        }
    }
    if ($Name -eq "websearch") {
        Ensure-WebsearchSearxngSources
        if (-not (Test-Path (Join-Path $src "libs\searxng\requirements.txt"))) {
            Record-Fail $Name "libs\searxng is missing (Ensure-WebsearchSearxngSources did not produce a valid checkout)"
            return
        }
        Add-ExcludeInRepo -Dir $src -Patterns @("/libs/")
    }
    if ($Name -eq "file") {
        if (-not (Ensure-RecollSources -ServerDir $src)) { Record-Fail $Name "could not fetch the Recoll sources"; return }
        Add-ExcludeInRepo -Dir $src -Patterns @("/libs/")
    }

    if (-not (Ensure-Daemon)) { Record-Fail $Name "the opentool daemon is not available (see the error above)"; return }
    Remove-Registered -ServerName $serverName -Tag $tag

    Log-Info "${Name}: opentool server build (log: $log)"
    Push-Location $src
    try {
        & $Cli server build --file ".\$opentoolfile" --name $serverName --tag $tag 2>&1 | Tee-Object -FilePath $log
        $rc = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($rc -ne 0) { Record-Fail $Name "opentool server build failed (exit $rc), see $log"; return }

    $exported = Join-Path $workDir "export-$Name"
    if (Test-Path $exported) { Remove-Item -Recurse -Force $exported }
    New-Item -ItemType Directory -Force -Path $exported | Out-Null
    & $Cli server export "${serverName}:${tag}" --output $exported 2>&1 | Tee-Object -FilePath $log -Append
    if ($LASTEXITCODE -ne 0) { Record-Fail $Name "opentool server export failed, see $log"; return }
    $otsFile = Get-ChildItem -Path $exported -Filter "*.ots" -File | Select-Object -First 1
    if (-not $otsFile -or -not (Test-OtsReady $otsFile.FullName)) {
        Record-Fail $Name "export produced no usable .ots (looked in $exported), see $log"
        return
    }

    $builtTag = Get-OtsBuiltVersion -File $otsFile.FullName
    if ($builtTag -and $builtTag -ne $tag) {
        Record-Fail $Name "the exported package is tagged $builtTag but server.json declares $tag; it was not installed"
        return
    }

    New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    Move-Item -Force -Path $otsFile.FullName -Destination "$dest.tmp"
    Move-Item -Force -Path "$dest.tmp" -Destination $dest
    # remember which pinned sources this package was built from (a later `git pull` that moves a pin makes it stale)
    Write-Stamp -Key "ots-$Name" -Heads (Get-StampHeads -Paths @(Get-OtsSourcePaths -Name $Name))
    Log-Success "${Name}: $dest ($([math]::Round((Get-Item $dest).Length / 1MB)) MB)"
    [void]$okList.Add($Name)

    if (-not $KeepRegistered) { Remove-Registered -ServerName $serverName -Tag $tag }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
try {
    foreach ($tool in @($Cli, $Daemon)) {
        if (-not (Test-Path $tool)) {
            Log-Error "Missing $tool. Build the opentool CLI and daemon first: scripts\setup.ps1 -Tools (or scripts\build_assets.ps1 -SkipApps -SkipHarness)."
            exit 1
        }
    }

    $pending = @()
    foreach ($name in $servers) {
        $state = Get-OtsState -Name $name
        if ((-not $Force) -and $state -eq "ok") {
            [void]$skipList.Add($name)
            $pins = Get-StampPins -Paths @(Get-OtsSourcePaths -Name $name)
            if ((Get-StampStatus -Key "ots-$name" -Pins $pins) -eq "unknown") { [void]$unstamped.Add($name) }
        } else {
            $pending += $name
            if (@("tag-mismatch", "stale") -contains $state) {
                Log-Info "${name}: will be rebuilt, $(Get-RebuildReason -Name $name -State $state)"
            }
        }
    }

    if ($pending.Count -gt 0) {
        # fail before any download when the daemon port is occupied by a daemon that is not ours
        if ((Test-DaemonUp) -and -not (Release-RunningDaemon)) { $script:DaemonBlocked = $true }
        if (-not $script:DaemonBlocked) {
            Log-Info "Building OpenTool servers: $($pending -join ' ')  (this downloads dependencies and takes a while; Chromium for crawler alone is ~700 MB)"
        }
        foreach ($name in $pending) { Build-Server -Name $name }
    } else {
        Log-Info "All requested servers are up to date (server.ots present, tag = server.json version); nothing to build (use -Force to rebuild)."
    }

    # manifest + verification (also refreshed when nothing was built: it must always match the files on disk)
    try {
        & (Join-Path $ScriptDir "generate_opentool_builtin_manifest.ps1") -Root $ServerRoot -Platform $Platform -Version $BundleVersion | Out-Null
        & (Join-Path $ScriptDir "verify_opentool_v2_assets.ps1") -Root $AssetsBin -Platform $Platform | Out-Null
        Log-Success "manifest.$Platform.json regenerated and verified"
    } catch {
        Record-Fail "manifest" "could not generate/verify manifest.$Platform.json: $($_.Exception.Message)"
    }
} finally {
    if (-not $KeepDaemon) { Stop-OwnDaemon }
    Restore-BuildSideEffects
    Remove-Item -Recurse -Force $workDir -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "OpenTool servers: built: $($okList -join ' ')  skipped (up to date): $($skipList -join ' ')"
if ($unstamped.Count -gt 0) {
    Write-Host "No build stamp yet for: $($unstamped -join ' ') (built before stamps existed or by hand): kept as they are; a moved source pin is only"
    Write-Host "noticed for them once they have been rebuilt (-Force -Only <name>) by this script."
}
if ($versionWarnings.Count -gt 0) {
    Write-Host ""
    Write-Host "[ots][WARN] Version mismatch between server.json and the server sources (built with the server.json version):" -ForegroundColor Yellow
    $versionWarnings | ForEach-Object { Write-Host $_ }
}
if ($failList.Count -gt 0) {
    Write-Host "Failed:"
    $failList | ForEach-Object { Write-Host $_ }
    Write-Host "Fix the cause and re-run scripts\build_opentool_servers.ps1 (finished servers are skipped)."
    exit 1
}
exit 0
