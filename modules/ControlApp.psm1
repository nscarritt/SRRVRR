# What SRRVRR Control does, without any window (docs\specs\2026-12-17-srrvrr-v1.6.0-design.md, decision D4): the status
# of the copy in one folder, Start (with the release check on a Workstation), Stop and Restart. Everything that touches
# the machine (the HTTP answer, the process list, the launch, the stop command, GitHub) is a replaceable scriptblock,
# so tests use fakes. Progress and plain step lines go to -Progress (0 to 100) and -Log (text).
# Time comes from a -Clock scriptblock; waiting is measured with a stopwatch.

Import-Module -Name (Join-Path $PSScriptRoot 'Settings.psm1')
Import-Module -Name (Join-Path $PSScriptRoot 'Control.psm1')
Import-Module -Name (Join-Path $PSScriptRoot 'Release.psm1')

$script:PollMs = 250

# GET http://localhost:<port>/stats as an object, or $null when nothing (or nothing SRRVRR) answers. localhost, not
# 127.0.0.1: SRRVRR without administrator listens on http://localhost:<port>/ only, and Windows refuses any other host name.
function Read-SrrStats {
    param([int]$Port)
    $response = $null
    try {
        $request = [Net.HttpWebRequest]::Create('http://localhost:' + $Port + '/stats')
        $request.Method = 'GET'
        $request.Timeout = 2000
        $request.ReadWriteTimeout = 2000
        $request.Proxy = $null
        $request.AllowAutoRedirect = $false
        $request.KeepAlive = $false
        $response = $request.GetResponse()
        $reader = New-Object IO.StreamReader ($response.GetResponseStream(), [Text.Encoding]::UTF8)
        try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $text | ConvertFrom-Json
    } catch { $null }
    finally { if ($response) { $response.Close() } }
}

function Get-SrrFolderProcesses([string]$Folder) {
    $all = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'")
    @(Select-SRRVRRProcess -Folder $Folder -Processes $all)
}

function Write-Line([scriptblock]$Log, [string]$Text) { if ($Log) { & $Log $Text } }
function Write-Percent([scriptblock]$Progress, [int]$Percent) { if ($Progress) { & $Progress $Percent } }

# The state of the copy in Folder: @{ State ('running', 'stopped', 'other'); Version; Role; Port; Answering; Text }.
# running: a process runs this folder's SRRVRR.ps1; other: nothing of this folder's runs, yet something answers /stats
# on this folder's port; stopped: neither. Http (port -> the /stats object or $null) and Processes (-> this folder's
# SRRVRR processes) are replaceable.
function Get-SrrControlStatus {
    param([Parameter(Mandatory)][string]$Folder, [scriptblock]$Http, [scriptblock]$Processes)
    try { $settings = (Import-SrrSettings -Folder $Folder).Settings }
    catch { return @{ State = 'stopped'; Version = $null; Role = $null; Port = $null; Answering = $false; Text = "The settings file can't be used: $($_.Exception.Message)"; Problem = $true } }
    $port = [int]$settings.Port
    $role = [string]$settings.Role
    $mine = @(if ($Processes) { & $Processes } else { Get-SrrFolderProcesses $Folder })
    $stats = if ($Http) { & $Http $port } else { Read-SrrStats -Port $port }
    $installed = Get-SrrInstalledVersion -Folder $Folder
    $answerVersion = if ($stats -and $stats.version) { [string]$stats.version } else { $null }
    $answering = $null -ne $stats
    if ($mine.Count -gt 0) {
        $version = if ($answerVersion) { $answerVersion } else { $installed }
        $label = if ($version) { "Running $version" } else { 'Running' }
        $text = if ($answering) { "$label ($role) on port $port" } else { "Starting: $label ($role) is not answering on port $port yet" }
        return @{ State = 'running'; Version = $version; Role = $role; Port = $port; Answering = $answering; Text = $text }
    }
    if ($answering) {
        return @{ State = 'other'; Version = $answerVersion; Role = $role; Port = $port; Answering = $true; Text = "Another SRRVRR copy answers on port $port" }
    }
    @{ State = 'stopped'; Version = $installed; Role = $role; Port = $port; Answering = $false; Text = 'Stopped' }
}

# Looks for a newer release and installs it; returns $true when one was installed. A failed check, download or unpack
# is logged and returns $false (Start goes on with the installed version); a failed install throws, because the
# folder may then be half updated (the message says where the backup is).
function Update-SrrFolder {
    param([string]$Folder, [scriptblock]$Clock, [scriptblock]$Log, [scriptblock]$Progress, [hashtable]$Release)
    $installed = Get-SrrInstalledVersion -Folder $Folder
    if (-not $installed) { Write-Line $Log 'This folder has no release version (a checkout or a test copy), so it is not updated.'; return $false }
    $latest = $null; $temp = $null
    try {
        Write-Line $Log 'Checking GitHub for a newer release.'
        $latest = if ($Release -and $Release.Latest) { & $Release.Latest } else { Get-SrrLatestRelease }
        if ((Compare-SrrVersion $latest.Tag $installed) -le 0) { Write-Line $Log "SRRVRR $installed is the newest release."; return $false }
        Write-Line $Log "A newer release is out: $($latest.Tag) (installed $installed). Downloading it."
        Write-Percent $Progress 15
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('srrvrr-update-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Force -Path $temp | Out-Null
        $zip = Join-Path $temp 'release.zip'
        if ($Release -and $Release.Download) { & $Release.Download $latest.ZipUrl $zip } else { Save-SrrRelease -ZipUrl $latest.ZipUrl -Path $zip }
        Write-Percent $Progress 35
        Write-Line $Log 'Unpacking and checking the download.'
        $source = Expand-SrrRelease -ZipPath $zip -Destination (Join-Path $temp 'unpacked') -Tag $latest.Tag
    } catch {
        Write-Line $Log "The update was skipped: $($_.Exception.Message)"
        if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
        return $false
    }
    try {
        Write-Percent $Progress 50
        Write-Line $Log "Installing $($latest.Tag) over $installed (settings, history and logs are not touched)."
        $result = Install-SrrRelease -Source $source -Folder $Folder -Clock $Clock
        if ($result.Backup) { Write-Line $Log "The previous files are saved in $($result.Backup)." }
        Write-Line $Log "Installed $($latest.Tag): $($result.Copied) files copied and checked (SHA-256)."
        $true
    } finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}

# Starts the copy in Folder. Returns 'started', 'already running', 'other copy', 'timed out' or 'failed: <message>'.
# NoUpdate skips the release check; the Server role never has one. Launch (-> starts Start SRRVRR.bat), Http, Processes
# and Release (@{ Latest = {-> @{ Tag; ZipUrl }}; Download = {param(url, path)} }) are replaceable.
function Invoke-SrrControlStart {
    param(
        [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][scriptblock]$Clock, [switch]$NoUpdate,
        [scriptblock]$Log, [scriptblock]$Progress, [hashtable]$Release, [scriptblock]$Launch,
        [scriptblock]$Http, [scriptblock]$Processes, [int]$TimeoutSec = 120
    )
    try {
        $probe = @{ Folder = $Folder }
        if ($Http) { $probe.Http = $Http }
        if ($Processes) { $probe.Processes = $Processes }
        Write-Percent $Progress 5
        Write-Line $Log 'Looking at this folder.'
        $status = Get-SrrControlStatus @probe
        if ($status.Problem) { Write-Line $Log $status.Text; return "failed: $($status.Text)" }
        if ($status.State -eq 'running') { Write-Line $Log "SRRVRR is already running here ($($status.Text)). Nothing to do."; Write-Percent $Progress 100; return 'already running' }
        if ($status.State -eq 'other') {
            Write-Line $Log "Another SRRVRR copy (not this folder's) answers on port $($status.Port), so a second copy was not started. Stop that copy first, or give this folder another Port."
            Write-Percent $Progress 100
            return 'other copy'
        }
        if ($status.Role -eq 'Workstation' -and -not $NoUpdate) { [void](Update-SrrFolder -Folder $Folder -Clock $Clock -Log $Log -Progress $Progress -Release $Release) }
        elseif ($status.Role -ne 'Workstation') { Write-Line $Log "Role $($status.Role): the version is not checked or changed here." }

        Write-Percent $Progress 60
        Write-Line $Log 'Starting SRRVRR (its own window opens).'
        if ($Launch) { & $Launch } else { Start-Process -FilePath (Join-Path $Folder 'Start SRRVRR.bat') -WorkingDirectory $Folder }
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while ($wait.Elapsed.TotalSeconds -lt $TimeoutSec) {
            $now = Get-SrrControlStatus @probe
            if ($now.State -eq 'running' -and $now.Answering) {
                Write-Line $Log "Started: $($now.Text)."
                Write-Percent $Progress 100
                return 'started'
            }
            Write-Percent $Progress ([int](60 + 38 * [Math]::Min(1.0, $wait.Elapsed.TotalSeconds / $TimeoutSec)))
            Start-Sleep -Milliseconds $script:PollMs
        }
        Write-Line $Log "SRRVRR did not answer within $TimeoutSec seconds. Look at its window and at the logs folder."
        'timed out'
    } catch {
        Write-Line $Log "Failed: $($_.Exception.Message)"
        "failed: $($_.Exception.Message)"
    }
}

# Stops the copy in Folder with its own clean stop (SRRVRR.ps1 -Stop), then waits until its process is gone. Returns
# 'stopped', 'not running', 'timed out' or 'failed: <message>'. Run (-> the stop command's output lines) is replaceable.
function Invoke-SrrControlStop {
    param(
        [Parameter(Mandatory)][string]$Folder, [scriptblock]$Log, [scriptblock]$Progress, [scriptblock]$Run,
        [scriptblock]$Processes, [int]$TimeoutSec = 30
    )
    try {
        $list = { if ($Processes) { @(& $Processes) } else { Get-SrrFolderProcesses $Folder } }
        Write-Percent $Progress 5
        if (@(& $list).Count -eq 0) { Write-Line $Log "SRRVRR isn't running from this folder."; Write-Percent $Progress 100; return 'not running' }
        Write-Line $Log 'Asking SRRVRR to save and close.'
        Write-Percent $Progress 15
        $lines = if ($Run) { @(& $Run) } else {
            @(& (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Folder 'SRRVRR.ps1') -Stop 2>&1)
        }
        foreach ($l in $lines) { $t = ([string]$l).Trim(); if ($t) { Write-Line $Log $t } }
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while ($wait.Elapsed.TotalSeconds -lt $TimeoutSec) {
            if (@(& $list).Count -eq 0) { Write-Line $Log 'Stopped.'; Write-Percent $Progress 100; return 'stopped' }
            Write-Percent $Progress ([int](20 + 75 * [Math]::Min(1.0, $wait.Elapsed.TotalSeconds / $TimeoutSec)))
            Start-Sleep -Milliseconds $script:PollMs
        }
        Write-Line $Log "SRRVRR was still running after $TimeoutSec seconds."
        'timed out'
    } catch {
        Write-Line $Log "Failed: $($_.Exception.Message)"
        "failed: $($_.Exception.Message)"
    }
}

# Stop, then Start without the release check. Returns Start's result, or Stop's when Stop failed or timed out.
function Invoke-SrrControlRestart {
    param(
        [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][scriptblock]$Clock, [scriptblock]$Log, [scriptblock]$Progress,
        [scriptblock]$Run, [scriptblock]$Launch, [scriptblock]$Http, [scriptblock]$Processes, [hashtable]$Release,
        [int]$StopTimeoutSec = 30, [int]$StartTimeoutSec = 120
    )
    $stopArgs = @{ Folder = $Folder; TimeoutSec = $StopTimeoutSec }
    $startArgs = @{ Folder = $Folder; Clock = $Clock; NoUpdate = $true; TimeoutSec = $StartTimeoutSec }
    foreach ($pair in @(@('Log', $Log), @('Progress', $Progress), @('Processes', $Processes))) { if ($pair[1]) { $stopArgs[$pair[0]] = $pair[1]; $startArgs[$pair[0]] = $pair[1] } }
    if ($Run) { $stopArgs.Run = $Run }
    foreach ($pair in @(@('Launch', $Launch), @('Http', $Http), @('Release', $Release))) { if ($pair[1]) { $startArgs[$pair[0]] = $pair[1] } }
    $stopped = Invoke-SrrControlStop @stopArgs
    if ($stopped -notin 'stopped', 'not running') { return $stopped }
    Invoke-SrrControlStart @startArgs
}

# The tag of a newer release than this folder's, or $null: nothing newer, not a Workstation, no release version, or
# the check failed (the window shows "Update available" only for a real answer). Latest (-> @{ Tag }) is replaceable.
function Get-SrrControlUpdate {
    param([Parameter(Mandatory)][string]$Folder, [scriptblock]$Latest)
    try {
        if ((Import-SrrSettings -Folder $Folder).Settings.Role -ne 'Workstation') { return $null }
        $installed = Get-SrrInstalledVersion -Folder $Folder
        if (-not $installed) { return $null }
        $newest = if ($Latest) { & $Latest } else { Get-SrrLatestRelease }
        if ((Compare-SrrVersion $newest.Tag $installed) -gt 0) { [string]$newest.Tag } else { $null }
    } catch { $null }
}

Export-ModuleMember -Function Get-SrrControlStatus, Invoke-SrrControlStart, Invoke-SrrControlStop, Invoke-SrrControlRestart, Get-SrrControlUpdate
