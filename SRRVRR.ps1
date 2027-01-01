<#
  SRRVRR.ps1 - a tiny live CPU / memory / GPU / network monitor for the SRRVRR server.

  Run it on the machine you want to watch, then open http://<that-machine>:8099
  in any browser. Press Ctrl+C in this window to stop it, or run Stop SRRVRR.bat
  (SRRVRR.ps1 -Stop) from anywhere on the machine.

  Settings (port, firewall, GPU, processes) live in SRRVRR.config.psd1 next to
  this script; copy SRRVRR.config.example.psd1 to create it.
  Run as administrator so other PCs can open the page and the firewall rule
  can be managed.
#>
param(
    [int]$Port,   # overrides Port from the config file
    [switch]$Stop # stop a running SRRVRR (the live or the test copy) instead of starting one
)

$ErrorActionPreference = 'Stop'

# --- Stop ---------------------------------------------------------------------
# -Stop (what Stop SRRVRR.bat runs) stops the SRRVRR running from this folder only: it signals that copy's stop
# event, so the copy saves and logs why it stopped, and ends the process only if it hasn't exited after 10 seconds
# (modules\Control.psm1). A copy started as administrator can only be signalled by administrator, so when nothing
# here can reach it, this asks for administrator and tries again. Its Start SRRVRR window is closed too.
if ($Stop) {
    Import-Module -Name (Join-Path $PSScriptRoot 'modules\Control.psm1') -Force
    $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $all = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'")
    $windows = @(Select-SRRVRRProcess -Folder $PSScriptRoot -Processes $all | ForEach-Object { Get-CimInstance Win32_Process -Filter "ProcessId=$($_.ParentProcessId)" -ErrorAction SilentlyContinue })
    try { $result = Invoke-StopCommand -Folder $PSScriptRoot -Clock { [DateTimeOffset]::Now } } catch [UnauthorizedAccessException] { $result = @{ Action = 'denied' } }
    if ($result.Action -in 'not running', 'denied' -and -not $elevated) {
        Write-Host 'Looking for an SRRVRR started as administrator from this folder; Windows will ask for administrator.'
        try { Start-Process powershell -Verb RunAs -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Stop" }
        catch { Write-Host 'Not stopped: the administrator prompt was declined.'; exit 1 }
        exit 0
    }
    switch ($result.Action) {
        'not running' { Write-Host "SRRVRR isn't running from $PSScriptRoot." }
        'stopped'     { Write-Host 'Stopped SRRVRR: it saved and closed.' }
        'forced'      { Write-Host "SRRVRR didn't stop within 10 seconds, so it was ended (process $($result.Ids -join ', '))." }
        default       { Write-Host "Couldn't stop SRRVRR: $($result.Action)." }
    }
    # The Start SRRVRR window would otherwise wait at "Press any key".
    foreach ($w in $windows) { if ($w -and $w.Name -eq 'cmd.exe' -and $w.CommandLine -match '(?i)Start SRRVRR.*\.bat') { Stop-Process -Id $w.ProcessId -Force -ErrorAction SilentlyContinue } }
    if (-not [Console]::IsOutputRedirected) { Start-Sleep -Seconds 4 }   # time to read the result before the window closes
    exit 0
}

# --- Startup steps ------------------------------------------------------------
# Each startup step prints its own numbered line, with anything it finds on the
# lines under it, so it's clear what the script is doing. A spinner on a
# background thread sits below the current step while it works. Messages go
# through Write-Status so they don't collide with the spinner line. The spinner
# is skipped when output goes to a file.
# The crash and error log, logs\srrvrr-YYYY-MM-DD.log (modules\Logging.psm1): startup steps, settings problems,
# sampler and worker errors, crashes with their details, and a last line saying why SRRVRR stopped. Only this
# thread writes it.
$srrLog = $null; $srrThrottle = $null
try {
    Import-Module -Name (Join-Path $PSScriptRoot 'modules\Logging.psm1') -Force -ErrorAction Stop
    # No folder yet: lines wait in memory until the data folder is chosen, so a day's log stays in one place.
    $srrLog = New-DailyLog -Folder '' -Prefix 'srrvrr' -Extension 'log' -Clock { [DateTimeOffset]::Now }
    $srrThrottle = New-ErrorThrottle -Clock { [DateTimeOffset]::Now }
} catch { }   # no log is better than no SRRVRR
function Write-SrrLog([string]$Level, [string]$Source, [string]$Message, [switch]$Always) {
    if (-not $srrLog) { return }
    $srrLog.Write((Format-LogLine -Time ([DateTimeOffset]::Now) -Level $Level -Source $Source -Message $Message), [bool]$Always)
    # A log write that failed on the data drive switches everything to SRRVRR's own folder (spec section 3).
    if ($srrLog.Failed -and $script:dataFolder -and -not $script:dataFolder.IsFallback) {
        $srrLog.Failed = $false
        Switch-DataToFallback "writing the log to $($srrLog.Folder) failed"
        $srrLog.Write((Format-LogLine -Time ([DateTimeOffset]::Now) -Level $Level -Source $Source -Message $Message), [bool]$Always)
    }
}
# The data folder (modules\DataFolder.psm1) is set up after the settings; until then logs wait in memory.
$dataFolder = $null
$script:runMarkerPath = $null   # the running marker (#133), set once the data folder is known
$script:valheimStopAtMs = 0   # when the page's Stop button last ran (#133); 0 again after its Start
function Switch-DataToFallback([string]$Why) {
    $script:dataFolder.Path = $PSScriptRoot; $script:dataFolder.IsFallback = $true
    if ($script:dataDrives) { $script:dataDrives.Paths = @($settings.DataPath, $PSScriptRoot) | Where-Object { $_ } }
    $srrLog.SetFolder((Join-Path $PSScriptRoot 'logs'))
    if ($script:eventLog) { $script:eventLog.SetFolder((Join-Path $PSScriptRoot 'logs')) }
    Write-SrrLog 'FLAG' 'data' "$Why; history and logs now go to $PSScriptRoot until the next restart" -Always
    Add-SrrEvent 'data-fallback' @{ reason = $Why }
}
# Raises an event (modules\Events.psm1); the main loop's drain gives it an id, logs it and publishes it.
function Add-SrrEvent([string]$Type, [hashtable]$Data = @{}, [string]$Key) {
    if (-not $script:eventQueue) { return }
    Add-SrrQueueItem -Queue $script:eventQueue -Item (New-TypedEvent -Type $Type -Data $Data -Key $Key)
}
function Invoke-EventDrain {
    if (-not $script:eventQueue) { return }
    $maintenanceOn = { $script:maintenance -and $script:maintenance.IsOn() }
    try { Invoke-QueueDrain -Queue $script:eventQueue -Store $script:eventStore -Writers $script:eventWriters -Clock { [DateTimeOffset]::Now } -Maintenance $maintenanceOn | Out-Null }
    catch { Write-SrrError 'events' "couldn't handle the events: $($_.Exception.Message)" }
}
# An error, written at most once a minute with a count of repeats (key: the error itself).
function Write-SrrError([string]$Source, [string]$Message) {
    if (-not $srrThrottle) { return }
    $repeats = $srrThrottle.ShouldWrite("$Source|$Message")
    if ($null -ne $repeats) { Write-SrrLog 'ERROR' $Source ($Message + $(if ($repeats) { " (repeated $repeats times)" })) }
}

$startup = [hashtable]::Synchronized(@{
    Step   = 0
    Steps  = 8        # number of Set-Step calls below
    Active = -not [Console]::IsOutputRedirected
    Lock   = New-Object Object
    Width  = 70
})
if ($startup.Active) {
    try { $startup.Width = [Math]::Min(70, [Console]::WindowWidth - 1); [Console]::CursorVisible = $false } catch { }
    $startupSpinner = [powershell]::Create()
    [void]$startupSpinner.AddScript({
        param($s)
        $frames = '|', '\', '-', '/'; $i = 0
        while ($s.Active) {
            [System.Threading.Monitor]::Enter($s.Lock)
            try {
                if ($s.Active) {
                    [Console]::Write("`r" + "      $($frames[$i++ % 4])  working...".PadRight($s.Width))
                }
            } finally { [System.Threading.Monitor]::Exit($s.Lock) }
            Start-Sleep -Milliseconds 150
        }
    }).AddArgument($startup)
    [void]$startupSpinner.BeginInvoke()
}
function Write-Status([string]$message, [switch]$Warning, [switch]$Step) {
    [System.Threading.Monitor]::Enter($startup.Lock)
    try {
        if ($startup.Active) { [Console]::Write("`r" + (' ' * $startup.Width) + "`r") }   # clear the spinner line
        if ($Warning) { Write-Warning $message }
        elseif ($Step) { Write-Host $message }
        else { Write-Host "      $message" }   # details sit under their step
    } finally { [System.Threading.Monitor]::Exit($startup.Lock) }
    Write-SrrLog $(if ($Warning) { 'WARN' } else { 'INFO' }) 'startup' $message   # every startup line goes in the log too
}
function Set-Step([string]$label) {
    # A stop that arrives during the startup takes effect at the next step.
    if ($script:stopEvent -and $script:stopEvent.WaitOne(0)) { Stop-StartupSpinner; Invoke-GracefulStop 'requested' }
    $startup.Step++
    Write-Status -Step "[$($startup.Step)/$($startup.Steps)] $label"
}
# Runs Windows commands in their own PowerShell pipeline so that any progress
# PowerShell reports while doing them (e.g. "Preparing modules for first use")
# is printed as plain lines under the current step, instead of a progress box.
# Returns the commands' output; errors come back as normal errors.
function Invoke-Reported([scriptblock]$Script, [hashtable]$Arguments = @{}) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($Script.ToString()).AddParameters($Arguments)
    $handle = $ps.BeginInvoke()
    $seen = 0; $last = ''
    while (-not $handle.IsCompleted -or $seen -lt $ps.Streams.Progress.Count) {
        while ($seen -lt $ps.Streams.Progress.Count) {
            $p = $ps.Streams.Progress[$seen++]
            $status = "$($p.StatusDescription)".Trim()
            $text = "PowerShell: $($p.Activity.Trim())" + $(if ($status -and $status -ne $p.Activity.Trim()) { " - $status" } else { '' })
            if ($p.RecordType -ne 'Completed' -and $text -ne $last) { Write-Status $text; $last = $text }
        }
        Start-Sleep -Milliseconds 50
    }
    try { $ps.EndInvoke($handle) }
    catch { if ($_.Exception.InnerException) { throw $_.Exception.InnerException } else { throw } }
    finally { $ps.Dispose() }
}
function Stop-StartupSpinner {
    [System.Threading.Monitor]::Enter($startup.Lock)
    try {
        if ($startup.Active) { $startup.Active = $false; [Console]::Write("`r" + (' ' * $startup.Width) + "`r") }
    } finally { [System.Threading.Monitor]::Exit($startup.Lock) }
}
# The one way SRRVRR ends itself, so whatever started it can tell why from the exit code (spec section 5):
# 0 a clean stop, 2 a settings error, 3 a refusal to start, anything else a crash.
function Exit-SRRVRR([int]$Code, [string]$Reason) {
    $script:srrExiting = $true   # the loop's finally then knows this isn't a Ctrl+C
    if ($srrLog -and $null -ne $srrLog.Buffer) { $srrLog.SetFolder((Join-Path $PSScriptRoot 'logs')) }   # stopped before a data folder was chosen
    if ($srrThrottle) {
        $pending = $srrThrottle.Flush()
        foreach ($k in $pending.Keys) { $src, $msg = $k -split '\|', 2; Write-SrrLog 'ERROR' $src "$msg (repeated $($pending[$k]) more times)" -Always }
    }
    # A clean stop is a warning, anything else (a crash, a refusal, a bad setting) is an error (#133).
    Add-SrrEvent $(if ($Code -eq 0) { 'stopped' } else { 'crashed' }) @{ reason = $Reason; exitCode = $Code }
    Invoke-EventDrain
    if ($script:runMarkerPath) { Remove-RunMarker $script:runMarkerPath }
    $line = if (Get-Command Format-StopLine -ErrorAction SilentlyContinue) { Format-StopLine -Reason $Reason -Code $Code } else { "stopped: $Reason (exit $Code)" }
    Write-SrrLog $(if ($Code) { 'ERROR' } else { 'INFO' }) 'srrvrr' $line -Always
    exit $Code
}
# What a clean stop saves first (history and Maintenance arrive in #49 and #50). A saver that fails is logged and
# the stop goes on.
$stopSavers = New-Object System.Collections.Generic.List[object]
function Invoke-StopSavers {
    foreach ($s in $stopSavers) { try { & $s.Save } catch { Write-SrrLog 'ERROR' 'stop' "couldn't save $($s.Name): $($_.Exception.Message)" -Always } }
}
# A requested stop (the stop event): save, then end with exit 0. Also checked between startup steps.
function Invoke-GracefulStop([string]$Reason) {
    Invoke-StopSavers
    Write-Host ''; Write-Host "SRRVRR stopped ($Reason)."
    Exit-SRRVRR -Code 0 -Reason $Reason
}
$stopEvent = $null
# Any error that stops the script: clear the spinner and show one plain message
# instead of PowerShell's error block. Settings errors exit 2 and refusals 3 (modules\Settings.psm1).
trap {
    Stop-StartupSpinner
    try { [Console]::CursorVisible = $true } catch { }
    Write-Host ''
    Write-Host "SRRVRR stopped: $($_.Exception.Message)" -ForegroundColor Red
    $details = if (Get-Command Format-SrrException -ErrorAction SilentlyContinue) { Format-SrrException -ErrorRecord $_ } else { "$($_.Exception.GetType().FullName): $($_.Exception.Message)" }
    Write-SrrLog 'ERROR' 'srrvrr' $details -Always
    if (Get-Command Get-SrrExitCode -ErrorAction SilentlyContinue) {
        Exit-SRRVRR -Code (Get-SrrExitCode $_.Exception) -Reason (Get-SrrStopReason $_.Exception)
    }
    Exit-SRRVRR -Code 1 -Reason "crash: $($_.Exception.GetType().FullName)"
}

# --- Window icon (v1.6.0, #158) -----------------------------------------------
# The SRRVRR mark on this console window's taskbar button and title bar. Never stops startup: the result is one log line.
try {
    Import-Module -Name (Join-Path $PSScriptRoot 'modules\WindowIcon.psm1') -Force -ErrorAction Stop
    Write-SrrLog 'INFO' 'srrvrr' ('Window icon: ' + (Set-SrrWindowIcon -IconPath (Join-Path $PSScriptRoot 'SRRVRR.ico')))
} catch { Write-SrrLog 'INFO' 'srrvrr' ('Window icon: failed: ' + $_.Exception.Message) }

# --- Click-to-select off (v1.6.0, #173) ---------------------------------------
# A click in this window would start a text selection, and Windows pauses SRRVRR until it is cleared, freezing the
# page. Copying still works from the window menu (Edit > Mark). Never stops startup: the result is one log line.
try {
    Import-Module -Name (Join-Path $PSScriptRoot 'modules\ConsoleMode.psm1') -Force -ErrorAction Stop
    Write-SrrLog 'INFO' 'srrvrr' ('Click-to-select: ' + (Disable-SrrQuickEdit))
} catch { Write-SrrLog 'INFO' 'srrvrr' ('Click-to-select: failed: ' + $_.Exception.Message) }

# --- Settings -----------------------------------------------------------------
Set-Step 'Reading settings'
# Defaults, replaced by anything set in SRRVRR.config.psd1. That file is not part of the code (see .gitignore),
# so updates never overwrite it. Loading and validation are in modules\Settings.psm1.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Settings.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Web.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Counters.psm1') -Force   # Get-TracerLogEntry, for the watcher
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Workstation.psm1') -Force   # the Workstation role (v0.10.0)
Import-Module -Name (Join-Path $PSScriptRoot 'modules\GpuStock.psm1') -Force   # the GPU's stock top clock (v1.6.0, #176)
$loaded = if ($PSBoundParameters.ContainsKey('Port')) { Import-SrrSettings -Folder $PSScriptRoot -Port $Port } else { Import-SrrSettings -Folder $PSScriptRoot }
foreach ($n in $loaded.Notes) { if ($n.Level -eq 'Warning') { Write-Status -Warning $n.Text } else { Write-Status $n.Text } }
$settings = $loaded.Settings
# The version: the one line in VERSION next to this script, read once (modules\Control.psm1). /stats and the page show it.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Control.psm1') -Force
$srrVersion = Get-SrrVersion -Folder $PSScriptRoot
if ($srrVersion.Note) { Write-Status -Warning $srrVersion.Note }

# A test copy keeps to ports 8190-8199 (settings error, exit 2), and no copy starts on a port something already
# listens on (refusal, exit 3). Both are checked before anything is opened, so a refused copy leaves nothing behind (#107).
$copyKind = Get-SrrCopyKind -Folder $PSScriptRoot
Test-SrrCopyPort -Kind $copyKind -Port $settings.Port
$listening = try { @([System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object { [int]$_.Port }) } catch { @() }
Assert-SrrPortFree -Port $settings.Port -Listening $listening

# The data folder: DataPath if it's there and writable, else this folder; never inside a network share, one copy
# at a time (the lock stays open while SRRVRR runs), and when elevated only SYSTEM and Administrators can write.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\DataFolder.psm1') -Force
$shareList = try { Get-ShareList } catch { $null }
$data = Resolve-DataPath -Setting $settings.DataPath -OwnFolder $PSScriptRoot -Shares $shareList -IsElevated (Test-Elevated)
$dataLock = $data.Lock
$dataFolder = New-DataFolder -Path $data.Path -FallbackPath $PSScriptRoot -IsFallback $data.IsFallback -OnFallback { param($why) Switch-DataToFallback $why }
$srrLog.SetFolder((Join-Path $data.Path 'logs'))
foreach ($n in $data.Notes) { if ($n.Level -eq 'Warning') { Write-Status -Warning $n.Text } else { Write-Status $n.Text } }
if ($data.IsFallback) { Write-SrrLog 'FLAG' 'data' "DataPath $($settings.DataPath) is $($data.Reason); using $($data.Path)" -Always }
Write-Status "History and logs go to $($data.Path)"

# The role (modules\Workstation.psm1): what runs, and the name the page shows. The Server runs what v0.8.0 ran.
$rolePlan = Get-RolePlan -Role $settings.Role
$displayName = Resolve-DisplayName -Setting $settings.DisplayName -Role $rolePlan.Role -ComputerName $env:COMPUTERNAME
foreach ($line in @(Format-RoleLines -Plan $rolePlan)) { Write-Status $line }   # Write-Status logs it too
# The AI server (v0.10.0): only a Workstation reads it. On the Server the setting is ignored, with a line.
if (-not $rolePlan.Workstation -and @($settings.ComfyUi).Count -gt 0) {
    $line = 'ComfyUi is used only on a workstation; ignored.'
    Write-Status $line
}
# On a Workstation, one startup probe per entry: GET /system_stats on 127.0.0.1 only (spec section 6), 1 s, kept version only.
# An entry with nothing listening on its port isn't probed: Windows takes about 2 s to refuse a connect.
if ($rolePlan.Workstation) {
    $probeListening = if (@($settings.ComfyUi).Count -gt 0) { Get-LocalListenPorts } else { $null }
    foreach ($entry in @($settings.ComfyUi)) {
        $probe = if ($probeListening -and -not $probeListening.Contains([int]$entry.Port) -and -not (Test-LocalPort -Port $entry.Port)) { @{ Ok = $false; Body = '' } }
                  else { Read-LocalHttp -Port $entry.Port -Path '/system_stats' -TimeoutMs 1000 }
        $probeStats = if ($probe.Ok) { ConvertFrom-ComfyStats -Body $probe.Body } else { $null }
        $answer = if ($probeStats) { "answering (ComfyUI $($probeStats.version))" } elseif ($probe.Ok) { 'answering (unexpected reply)' } else { 'not answering (off or starting)' }
        $line = "AI server '$($entry.Name)': ComfyUI on 127.0.0.1:$($entry.Port), $answer"
        Write-Status $line
    }
}

# Events (modules\Events.psm1): any thread adds to the queue; the main loop drains it once a second, writing the
# logged ones to logs\events-YYYY-MM-DD.jsonl and keeping the last 200 for /stats.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Events.psm1') -Force
$eventLog = New-DailyLog -Folder (Join-Path $data.Path 'logs') -Prefix 'events' -Extension 'jsonl' -Clock { [DateTimeOffset]::Now }
$eventQueue = New-SrrQueue
$eventStore = New-EventStore -Clock { [DateTimeOffset]::Now }
$eventLogWriter = New-EventLogWriter -Log $eventLog
# The index of logged events (modules\EventLog.psm1) answers /events from memory; it's loaded once SRRVRR serves.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\EventLog.psm1') -Force
$eventIndex = $null
$eventWriters = @{
    Event = { param($e) & $eventLogWriter $e; if ($script:eventIndex) { [void]$script:eventIndex.Add((ConvertTo-LoggedEvent $e)) }; Send-EventNotice $e }
    Error = { param($source, $message) Write-SrrError $source $message }
}
if ($data.IsFallback) { Add-SrrEvent 'data-fallback' @{ reason = "DataPath $($settings.DataPath) is $($data.Reason)" } }

# Maintenance (modules\Maintenance.psm1): kept on the server in state\maintenance.json, so every browser and a
# restart agree. While it's on, events are still logged, marked maintenance, and pages show no banners.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Maintenance.psm1') -Force
$maintenanceLoad = Import-Maintenance -StatePath (Join-Path $data.Path 'state') -Now ([DateTimeOffset]::Now) -MaxHours $settings.MaintenanceMaxHours
if ($maintenanceLoad.Error) { Write-SrrError 'maintenance' $maintenanceLoad.Error }
$maintenance = New-MaintenanceState -Clock { [DateTimeOffset]::Now } -Hours $settings.MaintenanceHours -MaxHours $settings.MaintenanceMaxHours -UntilMs $maintenanceLoad.UntilMs
if ($maintenance.IsOn()) { Write-Status "Maintenance is on until $([DateTimeOffset]::FromUnixTimeMilliseconds($maintenance.UntilMs).ToLocalTime().ToString('HH:mm'))" }
$maintenanceLimiter = New-RateLimiter -Clock { [DateTimeOffset]::Now }
# A Maintenance change record -> an event; each one is its own (never suppressed as a repeat).
function Add-MaintenanceEvent($Change) {
    Add-SrrEvent $Change.type $Change.data "$($Change.type)|$([DateTimeOffset]::Now.ToUnixTimeMilliseconds())"
}
function Save-MaintenanceNow {
    $r = Save-Maintenance -State $maintenance -StatePath ([IO.Path]::Combine($dataFolder.Path, 'state'))
    if (-not $r.Ok) { Write-SrrError 'maintenance' $r.Error }
}
if ($maintenanceLoad.Change) { Add-MaintenanceEvent $maintenanceLoad.Change; Save-MaintenanceNow }   # it ended while stopped
$stopSavers.Add(@{ Name = 'Maintenance'; Save = { Save-MaintenanceNow } })
# POST /maintenance (Invoke-MaintenanceChange); an accepted change is logged as an event and saved at once.
function Invoke-MaintenanceRequest($Headers, [string]$Body, [string]$Address) {
    $r = Invoke-MaintenanceChange -Headers $Headers -Body $Body -Address $Address -State $maintenance -Limiter $maintenanceLimiter -Identity $webContext.Identity -Port $settings.Port
    if ($r.Change) { Add-MaintenanceEvent $r.Change; Save-MaintenanceNow }
    $r
}

# Valheim Start and Stop buttons (modules\ValheimControl.psm1): Server only, and only with ValheimControlToken set.
# They run the server apps' Start-ServerApps.ps1 / Stop-ServerApps.ps1 with -App Valheim, which need administrator.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\ValheimControl.psm1') -Force
$valheimToken = ''
if ($settings.ValheimControlToken) {
    if ($rolePlan.Workstation) { Write-Status 'ValheimControlToken is used only on a server; ignored.' }
    elseif (-not (Test-Elevated)) { Write-Status -Warning 'ValheimControlToken is set, but SRRVRR is not running as administrator, so the Valheim buttons are off.' }
    else { $valheimToken = $settings.ValheimControlToken; Write-Status 'The Valheim Start and Stop buttons are on.' }
}
$valheimLimiter = New-RateLimiter -Clock { [DateTimeOffset]::Now } -PerAddressSeconds 20 -PerDay 40
$script:valheimProcess = $null
function Invoke-ValheimRequest($Headers, [string]$Body, [string]$Address) {
    $r = Invoke-ValheimControl -Headers $Headers -Body $Body -Address $Address -Token $valheimToken -Folder $settings.ServerAppsFolder `
        -Identity $webContext.Identity -Port $settings.Port -Limiter $valheimLimiter `
        -Busy { $script:valheimProcess -and -not $script:valheimProcess.HasExited } `
        -Launch { param($command) $script:valheimProcess = Start-Process -FilePath 'powershell.exe' -ArgumentList $command.Arguments -WindowStyle Hidden -PassThru }
    if ($r.Run) {
        $type = if ($r.Run.action -eq 'refused') { 'valheim-control-refused' } else { "valheim-$($r.Run.action)" }
        Add-SrrEvent $type @{ address = $r.Run.address } "$type|$([DateTimeOffset]::Now.ToUnixTimeMilliseconds())"
        if ($r.Run.action -eq 'stop') { $script:valheimStopAtMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds() }   # so Valheim going offline now is a warning, not an error
        if ($r.Run.action -eq 'start') { $script:valheimStopAtMs = 0 }   # a crash from here on was not asked for (#181)
    }
    $r
}

# Discord notices for Valheim players joining and leaving, and for Valheim going down with players online
# (modules\ValheimPlayers.psm1): Server only, and only with DiscordWebhookUrl set. Follows Valheim's console log once a
# second (the page's own join and leave banners come from the status query; this adds the Steam ID). At the start the log
# is read from its beginning, silently, so SRRVRR knows who is already online.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\ValheimPlayers.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Sessions.psm1') -Force
$script:playerWatch = $null; $script:playerBook = $null; $script:playerOutbox = $null; $script:playerReading = $null
$script:discordTasks = New-Object System.Collections.Generic.List[object]
$script:discordProblemAt = [DateTime]::MinValue
# With PlayerReports (the default) a leave is a report: how the session went, from the log and Valheim's replies to the
# status query (modules\Sessions.psm1). It can still change for a few minutes, so its message is edited, never posted twice.
function Start-PlayerWatch {
    $startMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    $script:playerWatch = New-PlayerWatch -Path (Get-ValheimLogPath $settings) -StartMs $startMs
    $script:playerBook = $null; $script:playerOutbox = $null; $script:playerReading = $null
    if ($settings.PlayerReports) {
        $script:playerBook = New-SessionBook -StartMs $startMs
        $script:playerOutbox = New-ReportOutbox -Send { param($json) Send-DiscordWebhook $settings.DiscordWebhookUrl $json -Wait } `
            -Edit { param($id, $json) Edit-DiscordWebhook $settings.DiscordWebhookUrl $id $json } -ReadId { param($task) Get-DiscordMessageId $task }
    }
}
if ($settings.DiscordWebhookUrl) {
    if ($rolePlan.Workstation) { Write-Status 'DiscordWebhookUrl is used only on a server; ignored.' }
    else {
        Start-PlayerWatch
        Write-Status "Discord notices for Valheim players are on (watching $(Get-ValheimLogPath $settings))."
    }
}
# A logged event's notice (Get-NoticeRoute): Valheim ones to DiscordWebhookUrl (server only), other warnings and flags to DiscordNoticeWebhookUrl.
function Send-EventNotice($Event) {
    try {
        $url = switch (Get-NoticeRoute $Event) { 'valheim' { if (-not $rolePlan.Workstation) { $settings.DiscordWebhookUrl } } 'general' { $settings.DiscordNoticeWebhookUrl } }
        if ($url) { $script:discordTasks.Add((Send-DiscordWebhook $url (New-NoticePayload -Event $Event -Machine $env:COMPUTERNAME))) }
    }
    catch { Write-SrrError 'discord' "couldn't send the Discord notice: $($_.Exception.Message)" }
}
function Send-PlayerNotice([string]$Json) {
    try { $script:discordTasks.Add((Send-DiscordWebhook $settings.DiscordWebhookUrl $Json)) }
    catch { Write-SrrError 'discord' "couldn't send the Discord message: $($_.Exception.Message)" }
}
# One thing the book has to say: a report, a report that changed, or everyone who was on when Valheim went down.
function Send-PlayerReport($Item, [DateTimeOffset]$Now) {
    try {
        if ($Item.Action -eq 'down') {
            $players = @($Item.Sessions | ForEach-Object { @{ Name = $_.Name; Length = (Format-SessionLength ($_.LeaveMs - $_.JoinMs)) } })
            Send-PlayerNotice (New-DownPayload -Players $players -Time $Now -Rated)
            return
        }
        $s = $Item.Sessions[0]; $rating = Get-SessionRating -Session $s
        $text = Get-ReportText -Session $s -Rating $rating -Place 'Valheim'
        $json = New-ReportPayload -Title $text.Title -Lines $text.Lines -Rating $rating.Rating -Id $s.Id -Time ([DateTimeOffset]::FromUnixTimeMilliseconds($s.LeaveMs)) -Unsure:$s.Unsure
        if ($Item.Action -eq 'update') { $script:playerOutbox.Update($s, $json) } else { $script:playerOutbox.Post($s, $json) }
    } catch { Write-SrrError 'discord' "couldn't send the player report: $($_.Exception.Message)" }
}
function Invoke-PlayerWatch {
    if ($script:playerWatch) {
        $now = [DateTimeOffset]::Now; $nowMs = $now.ToUnixTimeMilliseconds()
        $up = $null   # not known until the first reading, or with Valheim's row switched off
        foreach ($s in $state.services) { if ($s -is [Collections.IDictionary] -and $s['name'] -eq 'Valheim') { $up = [bool]$s['online'] } }
        $hostStopped = Test-HostStopped -StopRequestedMs ([long]$script:valheimStopAtMs) -NowMs $nowMs -MaintenanceOn ($maintenance.IsOn())
        foreach ($e in @($script:playerWatch.Step($nowMs, $up, $hostStopped))) {
            if ($e.Type -eq 'join' -and $e.Live) { Send-PlayerNotice (New-DiscordPayload -Type join -Name $e.Name -Id $e.Id -Time $now -Unsure:$e.Unsure) }
            if ($script:playerBook) {
                if ($e.Type -eq 'down') { $script:playerBook.Down($nowMs, $e.HostStopped); continue }
                $e.Name = Get-SafePlayerName $e.Name   # the report's text is built from it
                $script:playerBook.Apply($e)
            }
            elseif ($e.Type -eq 'leave' -and $e.Live) { Send-PlayerNotice (New-DiscordPayload -Type leave -Name $e.Name -Id $e.Id -Time $now -Unsure:$e.Unsure) }
            elseif ($e.Type -eq 'down' -and @($e.Players).Count) {
                if ($e.HostStopped) { foreach ($p in $e.Players) { Send-PlayerNotice (New-DiscordPayload -Type leave -Name $p.Name -Id $p.Id -Time $now -Unsure:$p.Unsure) } }
                else { Send-PlayerNotice (New-DownPayload -Players @($e.Players | ForEach-Object { @{ Name = $_.Name; Length = (Format-SessionLength ($_.AtMs - $_.JoinedMs)) } }) -Time $now) }
            }
        }
        if ($script:playerBook) {
            # Valheim's own reply time, asked every 10 seconds by the slow sampler, which publishes a new table each time.
            $reading = if ($state.activity) { $state.activity['Valheim'] } else { $null }
            if ($reading -and -not [object]::ReferenceEquals($reading, $script:playerReading)) {
                $script:playerReading = $reading
                if ($null -ne $reading['replyMs']) { $script:playerBook.Reply($nowMs, $reading['replyMs']) }
                elseif ($reading['alert']) { $script:playerBook.Reply($nowMs, $null) }   # it used to answer; a query that is off says nothing
            }
            foreach ($item in @($script:playerBook.Tick($nowMs))) { Send-PlayerReport $item $now }
            foreach ($task in @($script:playerOutbox.Poll($nowMs))) { $script:discordTasks.Add($task) }
        }
    }
    # Finished sends: a problem is logged (at most once a minute, never with the address in it).
    foreach ($task in $script:discordTasks.ToArray()) {   # not @(...): an empty List[object] throws "Argument types do not match" in Windows PowerShell
        $problem = Get-DiscordTaskProblem $task
        if ($problem -is [bool]) { continue }   # still running
        $script:discordTasks.Remove($task) | Out-Null
        if ($problem -and ([DateTime]::UtcNow - $script:discordProblemAt).TotalSeconds -ge 60) {
            $script:discordProblemAt = [DateTime]::UtcNow
            Write-SrrLog 'WARN' 'discord' $problem
        }
    }
}

# 15 minutes of graph history (modules\History.psm1): the fast sampler adds a reading a second; it's saved every
# 5 minutes and on a clean stop, and loaded at the start when its newest reading is under 15 minutes old.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\History.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'modules\DayHistory.psm1') -Force   # the 24-hour store and its hourly files (v0.11.0)
# A failed save is never fatal (spec H8): one console line and the error log, and it's tried again in 5 minutes.
function Save-HistoryNow {
    $script:historySavedAt = [DateTimeOffset]::Now
    try {
        $r = Save-History -Store $history -StatePath ([IO.Path]::Combine($dataFolder.Path, 'state'))
        if ($r.Ok) { return }
        $why = $r.Error
    } catch { $why = "couldn't save the history: $($_.Exception.Message)" }
    try { [Console]::WriteLine(''); Write-Host "  $why" -ForegroundColor Yellow } catch { }
    Write-SrrError 'history' $why
    Add-SrrEvent 'history-save-failed' @{ error = $why }
}

# The stop event this copy waits on, tied to its folder (modules\Control.psm1). A name someone else made first
# with open permissions is refused (exit 3). An old stop-requested marker from an earlier stop is cleared.
Import-Module -Name (Join-Path $PSScriptRoot 'modules\Control.psm1') -Force
$stopEvent = New-StopEvent -Folder $PSScriptRoot -Elevated (Test-Elevated)
Remove-Item -LiteralPath (Join-Path $PSScriptRoot 'state\stop-requested') -ErrorAction SilentlyContinue
# A test copy (tools\New-TestBuild.ps1 puts TESTBUILD.txt in its folder) has its own firewall rules and trace session.
$copyKind = Get-SrrCopyKind -Folder $PSScriptRoot
# The data drives the Storage card watches: the configured DataPath and the folder in use (they differ on fallback).
$dataDrives = [hashtable]::Synchronized(@{ Paths = @($settings.DataPath, $data.Path) | Where-Object { $_ } })
if ($copyKind -eq 'test') { Write-Status 'This is a test copy: it uses its own firewall rules and network trace, never the live copy''s.' }

# --- Processes shown in the table under the graphs ----------------------------
# name:  label on the page, and the switch name under Processes in the config
# main:  process that must be running for the row to show as online
# match: every process counted toward the row (wildcards allowed)
# icon:  logo shown before the name (a .plogo-<icon> style in the page); optional
$services = @(
    @{ name = 'Valheim'; main = 'valheim_server';    match = 'valheim_server'; icon = 'valheim' }
    @{ name = 'Plex';    main = 'Plex Media Server'; match = 'Plex*';          icon = 'plex' }   # includes Plex Transcoder etc.
) | Where-Object { $rolePlan.Processes -and $settings.Processes[$_.name] -ne $false }   # a Workstation shows no Processes rows
$services = @($services)

# --- Which counters exist on this machine ------------------------------------
Set-Step 'Checking Windows performance counters'
$cat = [System.Diagnostics.PerformanceCounterCategory]
if ($cat::Exists('Processor Information') -and $cat::CounterExists('% Processor Utility', 'Processor Information')) {
    $cpuCounter = 'Processor Information', '% Processor Utility'   # same number Task Manager shows
} else {
    $cpuCounter = 'Processor', '% Processor Time'
}
$categories = @($cpuCounter[0], 'Memory', 'Network Interface')
$hasGpu = $cat::Exists('GPU Engine')
if ($hasGpu) { $categories += 'GPU Engine' }
if ($cat::Exists('GPU Adapter Memory')) { $categories += 'GPU Adapter Memory' }
if ($cat::CounterExists('Disk Read Bytes/sec', 'LogicalDisk')) { $categories += 'LogicalDisk' }   # per-drive read/write speed
if ($rolePlan.Processes -and $cat::CounterExists('Working Set - Private', 'Process')) { $categories += 'Process' }   # per-process memory, as Task Manager counts it

Set-Step 'Finding the processor, memory and graphics card'
# Processor: the name Windows reports, without the trademark marks and clock speed
# ("13th Gen Intel(R) Core(TM) i7-13700K" -> "Intel Core i7-13700K"), and its maker for the logo.
$cpuInfo = @(Get-CimInstance Win32_Processor)
$cpuName = ([string]$cpuInfo[0].Name) -replace '\((R|TM|C)\)', '' -replace '\b\d+(st|nd|rd|th) Gen\s+', '' -replace '\s+@.*$', '' -replace '\s+\d+-Core Processor', '' -replace '\s+(CPU|Processor)\b', '' -replace '\s+with Radeon.*$', '' -replace '\s+', ' '
$cpuName = $cpuName.Trim()
if ($cpuInfo.Count -gt 1) { $cpuName = "$($cpuInfo.Count) x $cpuName" }   # more than one socket
$cpuVendor = switch -Wildcard ([string]$cpuInfo[0].Manufacturer) { '*Intel*' { 'intel' } '*AMD*' { 'amd' } default { '' } }
Write-Status $cpuName

# Memory: who made each stick, and its type. Windows reports the maker as a name
# ("G Skill Intl"), as a raw JEDEC ID code (e.g. "04CD": continuation byte, then the
# maker's ID byte, in either order), or not at all; the part number's prefix is the
# fallback. icon picks the logo; Crucial is Micron's brand and uses its logo.
$ramMakers = @(
    @{ label = 'Samsung';  icon = 'samsung';  name = 'samsung';         jedec = '0-CE'; part = '^M[34]\d\d' }
    @{ label = 'SK hynix'; icon = 'skhynix';  name = 'hynix';           jedec = '0-AD'; part = '^HM[ACT]' }
    @{ label = 'Micron';   icon = 'micron';   name = 'micron';          jedec = '0-2C'; part = '^MT[ACF]' }
    @{ label = 'Crucial';  icon = 'micron';   name = 'crucial';         jedec = '5-9B'; part = '^(CT|BL)\d' }
    @{ label = 'Kingston'; icon = 'kingston'; name = 'kingston';        jedec = '1-98'; part = '^(KF|KVR|KHX|KCP|9905)' }
    @{ label = 'Corsair';  icon = 'corsair';  name = 'corsair';         jedec = '2-9E'; part = '^CM[A-Z]' }
    @{ label = 'G.Skill';  icon = 'gskill';   name = 'g\.?\s*skill';    jedec = '4-CD'; part = '^F[345]-' }
    @{ label = 'ADATA';    icon = 'adata';    name = 'a-?data|xpg';     jedec = '4-CB'; part = '^A[DX][45]' }
)
function Get-RamMaker([string]$maker, [string]$part) {
    $maker = $maker.Trim(); $part = $part.Trim()
    $codes = @()
    if ($maker -match '^([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})') {
        $a = [Convert]::ToInt32($matches[1], 16); $b = [Convert]::ToInt32($matches[2], 16)
        $codes = ('{0}-{1:X2}' -f ($a -band 0x7F), $b), ('{0}-{1:X2}' -f ($b -band 0x7F), $a)   # top bit is parity
    }
    foreach ($m in $ramMakers) { if ($maker -match $m.name -or $codes -contains $m.jedec) { return $m } }
    foreach ($m in $ramMakers) { if ($part -match $m.part) { return $m } }
    $plain = if ($maker -and $maker -notmatch '^(unknown|undefined|[0-9A-Fa-f]{4,})$') { $maker } else { '' }
    @{ label = $plain; icon = '' }
}
$ramTypes = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }
$memSticks = @(foreach ($m in Get-CimInstance Win32_PhysicalMemory) {
    $maker = Get-RamMaker ([string]$m.Manufacturer) ([string]$m.PartNumber)
    [pscustomobject]@{
        slot  = ([string]$m.DeviceLocator).Trim()
        maker = $maker.label
        icon  = $maker.icon
        type  = $ramTypes[[int]$m.SMBIOSMemoryType]
        part  = ([string]$m.PartNumber).Trim()
        size  = [double]$m.Capacity
        mts   = [int]$(if ($m.ConfiguredClockSpeed) { $m.ConfiguredClockSpeed } else { $m.Speed })   # speed it runs at now
    }
})
# One label for the tile: "G.Skill DDR5", or "Mixed" when the sticks come from different makers.
$makers = @($memSticks | ForEach-Object maker | Where-Object { $_ } | Select-Object -Unique)
$types = @($memSticks | ForEach-Object type | Where-Object { $_ } | Select-Object -Unique)
$memLabel = ((@($(if ($makers.Count -eq 1) { $makers[0] } elseif ($makers.Count -gt 1) { 'Mixed' })) + @($(if ($types.Count -eq 1) { $types[0] }))) | Where-Object { $_ }) -join ' '
$icons = @($memSticks | ForEach-Object icon | Select-Object -Unique)
$memVendor = if ($icons.Count -eq 1) { $icons[0] } else { '' }
if ($memSticks) { Write-Status ("{0} {1} {2} {3}, {4:0} GB" -f $(if ($memLabel) { $memLabel } else { 'Memory' }), [char]0x00B7, $memSticks.Count, $(if ($memSticks.Count -eq 1) { 'stick' } else { 'sticks' }), (($memSticks | Measure-Object size -Sum).Sum / 1GB)) }

# Windows lists each graphics card under this registry key, with the name dxdiag
# shows, its vendor, and the same ID (LUID) the GPU counters use, which lets us
# pick out one card.
$gpus = @{}   # luid -> card
if ($hasGpu) {
    $live = (New-Object System.Diagnostics.PerformanceCounterCategory 'GPU Adapter Memory').GetInstanceNames()
    foreach ($key in Get-ChildItem HKLM:\SOFTWARE\Microsoft\DirectX -ErrorAction SilentlyContinue) {
        $adapter = Get-ItemProperty $key.PSPath
        if (-not $adapter.Description -or $null -eq $adapter.AdapterLuid) { continue }
        if ($adapter.VendorId -eq 0x1414) { continue }   # Microsoft Basic Render Driver (software, not a GPU)
        $l = [int64]$adapter.AdapterLuid
        $luid = '0x{0:x8}_0x{1:x8}' -f ($l -shr 32), ($l -band 4294967295)
        if (-not ($live | Where-Object { $_ -like "luid_${luid}_*" })) { continue }   # not present right now
        $vendor = switch ([int]$adapter.VendorId) { 0x10DE { 'nvidia' } 0x1002 { 'amd' } 0x1022 { 'amd' } 0x8086 { 'intel' } default { '' } }
        $gpus[$luid] = [pscustomobject]@{ Name = $adapter.Description.Trim(); Luid = $luid; Vendor = $vendor; Dedicated = [int64]$adapter.DedicatedVideoMemory }
    }
}
# PreferredGpu is the card's exact name; otherwise (or if it isn't found) use the
# GPU with the most video memory, which is the graphics card rather than built-in graphics.
$gpu = $null; $gpuNote = $null
$byMemory = @($gpus.Values | Sort-Object Dedicated -Descending)
if ($settings.PreferredGpu) {
    $gpu = $byMemory | Where-Object { $_.Name -eq $settings.PreferredGpu.Trim() } | Select-Object -First 1
    if (-not $gpu) {
        $gpuNote = "$($settings.PreferredGpu) not found"
        $names = if ($byMemory) { ($byMemory | ForEach-Object { "'$($_.Name)'" }) -join ', ' } else { 'none' }
        Write-Status -Warning "No GPU named '$($settings.PreferredGpu)'. GPUs on this machine: $names. Using the one with the most video memory."
    }
}
if (-not $gpu -and $byMemory) { $gpu = $byMemory[0] }
if ($gpu) {
    # Just the card and its size, as Windows reports them, e.g. "NVIDIA T600 (dot) 4 GB".
    $gb = $gpu.Dedicated / 1GB
    $size = if ($gb -ge 2) { ' {0} {1:0} GB' -f [char]0x00B7, $gb } elseif ($gb -gt 0) { ' {0} {1:0.#} GB' -f [char]0x00B7, $gb } else { '' }
    Write-Status "$($gpu.Name)$size"
}
$gpuLuid = if ($gpu) { $gpu.Luid } else { $null }
$gpuLabel = if ($gpu) { $gpu.Name } else { $null }
$gpuVendor = if ($gpu) { $gpu.Vendor } else { '' }
# GPU temperature comes from nvidia-smi, the command-line tool NVIDIA's driver
# installs. AMD and Intel have no built-in equivalent, so their cards show none.
$smiPath = $null
if ($gpuVendor -eq 'nvidia') {
    $smiPath = (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue).Source
    if (-not $smiPath -and (Test-Path "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe")) { $smiPath = "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe" }
    Write-Status $(if ($smiPath) { "Temperature from $smiPath" } else { 'No nvidia-smi found, so no GPU temperature.' })
}
# The Workstation also reads power, clocks, fan and throttle reasons from nvidia-smi. Newer drivers name the reason
# fields clocks_event_reasons, older ones clocks_throttle_reasons: ask once, here, and tell the slow sampler which.
$smiPrefix = 'none'
$smiMemTotal = $null   # the card's memory in bytes from nvidia-smi, when the Workstation could read it
$gpuClockStock = $null   # the card's stock top clock in MHz (#176): the page colours the clock against it
if ($rolePlan.Workstation -and $smiPath) {
    # Bounded to about 10 s in all: a wedged driver must not hold startup up.
    $probeClock = [Diagnostics.Stopwatch]::StartNew()
    $probe = {
        param([string]$prefix)
        Invoke-SmiProbe -SmiPath $smiPath -Arguments @(Get-SmiArguments -Prefix $prefix) -TimeoutMs ([int][Math]::Max(1, 10000 - $probeClock.ElapsedMilliseconds))
    }
    $eventQuery = & $probe 'clocks_event_reasons'
    $throttleQuery = if ($eventQuery -and -not $eventQuery.TimedOut -and $eventQuery.ExitCode -ne 0) { & $probe 'clocks_throttle_reasons' } else { $null }
    if (($eventQuery -and $eventQuery.TimedOut) -or ($throttleQuery -and $throttleQuery.TimedOut)) {
        Write-Status 'nvidia-smi did not answer within 10 seconds, so no GPU detail fields.'
        $smiPrefix = 'none'
    } else {
        $smiPrefix = Select-SmiPrefix -Event $eventQuery -Throttle $throttleQuery
        # The stock top clock (#176): the top clock this probe reported, kept the first time this card is seen.
        $detailQuery = if ($smiPrefix -eq 'clocks_event_reasons') { $eventQuery } elseif ($smiPrefix -eq 'clocks_throttle_reasons') { $throttleQuery } else { $null }
        $probeDetail = if ($detailQuery) { ConvertFrom-SmiDetail -Lines ([string[]]$detailQuery.Lines) -GpuName $gpuLabel } else { $null }
        $stock = Resolve-GpuStockClock -StatePath (Join-Path $data.Path 'state') -GpuName $gpuLabel -MaxMhz $(if ($probeDetail) { $probeDetail.gpuClockMax } else { $null })
        $gpuClockStock = $stock.Mhz
        if ($stock.Error) { Write-SrrError 'startup' $stock.Error }
        if ($gpuClockStock) { Write-Status ("GPU stock top clock: $gpuClockStock MHz (" + $(if ($stock.Source -eq 'new') { 'first seen now' } else { 'remembered' }) + ')') }
        # The card's full memory, in what is left of the same 10 s (Windows' figure is a little short).
        $memQuery = Invoke-SmiProbe -SmiPath $smiPath -Arguments @(Get-SmiMemoryArguments) -TimeoutMs ([int][Math]::Max(1, 10000 - $probeClock.ElapsedMilliseconds))
        if ($memQuery -and -not $memQuery.TimedOut -and $memQuery.ExitCode -eq 0) { $smiMemTotal = ConvertFrom-SmiMemoryTotal -Lines ([string[]]$memQuery.Lines) -GpuName $gpuLabel }
    }
    Write-Status "nvidia-smi detail fields: $smiPrefix"
}

# The history lines this build keeps, in both stores (modules\DayHistory.psm1): one list, so they always match.
$historyLines = Get-HistoryLineSet -Plan $rolePlan -Services @($services | ForEach-Object { $_.name }) -Gpu ([bool]$gpu) -Smi ([bool]$smiPath) -SmiPrefix $smiPrefix
$history = New-HistoryStore -Lines $historyLines
$dayStore = New-DayStore -Lines $historyLines
$dayFolder = { [IO.Path]::Combine($dataFolder.Path, 'state', 'history24') }   # a scriptblock, so a switch to the fallback folder is followed
$dayHeaders = @{}   # Write-DaySamples' header cache, kept for the life of the run
$historyLoad = Import-History -StatePath (Join-Path $data.Path 'state') -Store $history -Now ([DateTimeOffset]::Now)
if ($historyLoad.Loaded) { Write-Status 'Graph history from before the restart loaded' }
elseif ($historyLoad.Reason -in 'stale', 'future') { Write-SrrLog 'INFO' 'history' "history.json not used: it's $($historyLoad.Reason)" }
elseif ($historyLoad.Reason -ne 'none') { Write-SrrError 'history' "history.json not used ($($historyLoad.Reason)); it was renamed history.json.bad" }
$historySavedAt = [DateTimeOffset]::Now
# Savers are registered only now that the stores exist, so a stop during the early steps has nothing to save.
$stopSavers.Add(@{ Name = 'the graph history'; Save = { Save-HistoryNow } })
# The 24-hour history: a finished 10 s sample is written within a second; a stop writes whatever is still waiting.
$stopSavers.Add(@{ Name = 'the 24-hour history'; Save = {
    $r = Write-DaySamples -Folder (& $dayFolder) -Store $dayStore -HeaderCache $dayHeaders -Max 100000
    if (-not $r.Ok) { throw $r.Error }
} })

$totalRam = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
# Windows' start time, read once; uptime is worked out from it on every request.
$bootTime = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
# The WSL VM's memory cap (Workstation): read from .wslconfig once here for the startup line; the slow sampler re-reads it every minute.
if ($rolePlan.Workstation) {
    $wslConfigText = $null
    try { $wslConfigPath = Join-Path $env:USERPROFILE '.wslconfig'; if (Test-Path -LiteralPath $wslConfigPath) { $wslConfigText = [IO.File]::ReadAllText($wslConfigPath) } } catch { $wslConfigText = $null }
    $wslCap = ConvertFrom-WslConfig -Text $wslConfigText -TotalRam ([double]$totalRam)
    $capGb = ([math]::Round($wslCap.Cap / 1GB, 1)).ToString([Globalization.CultureInfo]::InvariantCulture)
    $msg = "WSL VM: memory cap $capGb GB " + $(if ($wslCap.Source -eq 'config') { '(from .wslconfig)' } else { '(default: half of RAM)' })
    Write-Status $msg   # Write-Status logs it too
}
$state = [hashtable]::Synchronized(@{
    ready = $false
    version = $srrVersion.Version   # set once, here
    cores = [int]$env:NUMBER_OF_PROCESSORS
    memTotal = $totalRam
    hasGpu = $hasGpu
    gpuLabel = $gpuLabel
    gpuNote = $gpuNote
    gpuVendor = $gpuVendor
    cpuName = $cpuName
    cpuVendor = $cpuVendor
    memLabel = $memLabel
    memVendor = $memVendor
    memSticks = $memSticks
    tickMs = $null   # the fast sampler's own time per reading, once it has one
    hostName = $displayName   # the name the page shows (DisplayName, the computer name on a Workstation, else SRRVRR)
    role = $rolePlan.Role   # 'server' or 'workstation'
})
# The picked card's size: nvidia-smi's on a Workstation that could read it, else Windows' DedicatedVideoMemory.
$gpuMemTotal = if (-not $gpu) { 0.0 } elseif ($smiMemTotal) { [double]$smiMemTotal } else { [double]$gpu.Dedicated }
if ($rolePlan.Workstation) {
    $state.gpuMemTotal = $gpuMemTotal   # the picked GPU's dedicated size in bytes (0 without a GPU); the page scales the Video memory tile with it
    $state.gpuClockStock = $gpuClockStock   # MHz or $null (#176)
    if ($gpu) {
        $gpuGb = $gpuMemTotal / 1GB
        $msg = [string]::Format([Globalization.CultureInfo]::InvariantCulture, 'Video memory: {0} {1} {2:0.#} GB, watching for spill (95% full and 1 GB shared)', $gpu.Name, [char]0x00B7, $gpuGb)
        Write-Status $msg
    }
}
# The Game card (v1.4.0, Workstation only): the two samplers share this one table, so nothing internal reaches /stats (which
# copies every state key). The slow sampler writes Games (rows without their GPU % and FPS) and adds each running app to Seen;
# the fast sampler adds to Gpu5, reads Games and publishes $state.games. Null on a Server.
$gameLink = $null
if ($rolePlan.Workstation) {
    $gameLink = [hashtable]::Synchronized(@{ Games = @(); Gpu5 = @{ Sum = 0.0; N = 0 }; Seen = [hashtable]::Synchronized(@{}) })
    $steamPath = $null
    try { $steamPath = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath } catch { $steamPath = $null }
    $line = Get-SteamStartupLine -SteamPath ([string]$steamPath)
    if ($line) { Write-Status $line }
    $line = Get-RtssStartupLine -Reader (New-RtssReader)
    if ($line) { Write-Status $line }
}

# --- Per-process network ------------------------------------------------------
Set-Step 'Preparing per-program network tracking (Windows network events)'
# Windows has no per-process network counter, so this listens to the kernel's
# network events (the same source Resource Monitor uses) and adds up bytes per
# process ID. Needs administrator.
if ($rolePlan.Tracer) {
Write-Status 'Compiling the network event reader (C# code built into this script)'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

public static class ProcessNetTrace {
    // Set before Start(): the live copy's session is SRRVRRNet; a test copy's has its own name (modules\Control.psm1),
    // and only the live copy clears the name used before the rename.
    public static string SessionName = "SRRVRRNet";
    public static bool StopLegacy = true;
    const string LegacySessionName = "SystemMonitorNet";   // name used before the rename to SRRVRR
    static readonly Guid KernelNetwork = new Guid("7DD42A49-5329-4832-8DFD-43D979153A88");

    delegate void EventRecordCallback(IntPtr record);
    static EventRecordCallback callback;   // must stay referenced while the trace runs
    static Dictionary<int, long[]> totals = new Dictionary<int, long[]>();   // pid -> [sent, received]
    static readonly object gate = new object();
    public static string Error;
    public static long EventsSeen;           // every event delivered, for troubleshooting
    public static int TraceResult = -1;      // ProcessTrace's return code once it stops
    // PowerShell can't run a handler on this class's own thread, so errors are kept here for the main loop to
    // log (spec section 4): the last error's type and text, how many there have been, and whether the thread runs.
    public static volatile string LastErrorType = "";
    public static volatile string LastErrorText = "";
    public static int ErrorCount;
    public static volatile bool Alive;

    static void Record(Exception e) {
        LastErrorType = e.GetType().FullName;
        LastErrorText = e.Message;
        Interlocked.Increment(ref ErrorCount);
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int StartTraceW(out ulong handle, string name, IntPtr properties);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int ControlTraceW(ulong handle, string name, IntPtr properties, uint code);
    [DllImport("advapi32.dll")]
    static extern int EnableTraceEx2(ulong handle, ref Guid provider, uint controlCode, byte level,
        ulong matchAny, ulong matchAll, uint timeout, IntPtr parameters);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern ulong OpenTraceW(IntPtr logfile);
    [DllImport("advapi32.dll")]
    static extern int ProcessTrace(ulong[] handles, uint count, IntPtr start, IntPtr end);

    static IntPtr Zeroed(int size) {
        IntPtr p = Marshal.AllocHGlobal(size);
        for (int i = 0; i < size; i++) Marshal.WriteByte(p, i, 0);
        return p;
    }

    // EVENT_TRACE_PROPERTIES (120 bytes on x64) followed by room for the session name.
    static IntPtr NewProperties() {
        int size = 120 + 1024 * 2;
        IntPtr p = Zeroed(size);
        Marshal.WriteInt32(p, 0, size);          // Wnode.BufferSize
        Marshal.WriteInt32(p, 40, 1);            // Wnode.ClientContext: QPC timestamps
        Marshal.WriteInt32(p, 44, 0x00020000);   // Wnode.Flags: WNODE_FLAG_TRACED_GUID
        Marshal.WriteInt32(p, 48, 64);           // BufferSize (KB)
        Marshal.WriteInt32(p, 52, 16);           // MinimumBuffers
        Marshal.WriteInt32(p, 56, 128);          // MaximumBuffers: room for bursts without dropping events
        Marshal.WriteInt32(p, 64, 0x100);        // LogFileMode: EVENT_TRACE_REAL_TIME_MODE
        Marshal.WriteInt32(p, 68, 1);            // FlushTimer (seconds)
        Marshal.WriteInt32(p, 116, 120);         // LoggerNameOffset
        return p;
    }

    public static void Stop() { StopSession(SessionName); }

    static void StopSession(string name) {
        IntPtr p = NewProperties();
        ControlTraceW(0, name, p, 1);            // EVENT_TRACE_CONTROL_STOP
        Marshal.FreeHGlobal(p);
    }

    public static bool Start() {
        if (IntPtr.Size != 8) { Error = "needs 64-bit PowerShell"; return false; }
        Stop();                                  // clear a session left behind by an earlier run
        if (StopLegacy) { StopSession(LegacySessionName); }
        ulong session;
        IntPtr props = NewProperties();
        int rc = StartTraceW(out session, SessionName, props);
        Marshal.FreeHGlobal(props);
        if (rc != 0) { Error = rc == 5 ? "needs administrator" : "StartTrace error " + rc; return false; }

        Guid provider = KernelNetwork;
        rc = EnableTraceEx2(session, ref provider, 1, 5, ulong.MaxValue, 0, 0, IntPtr.Zero);
        if (rc != 0) { Error = "EnableTrace error " + rc; Stop(); return false; }

        // EVENT_TRACE_LOGFILE (448 bytes on x64)
        IntPtr log = Zeroed(448);
        Marshal.WriteIntPtr(log, 8, Marshal.StringToHGlobalUni(SessionName));   // LoggerName
        Marshal.WriteInt32(log, 28, 0x100 | 0x10000000);   // ProcessTraceMode: real time, event records
        callback = OnEvent;
        Marshal.WriteIntPtr(log, 424, Marshal.GetFunctionPointerForDelegate(callback));   // EventRecordCallback
        ulong trace = OpenTraceW(log);
        if (trace == ulong.MaxValue) { Error = "OpenTrace error " + Marshal.GetLastWin32Error(); Stop(); return false; }

        Thread t = new Thread(() => {
            Alive = true;
            try { TraceResult = ProcessTrace(new ulong[] { trace }, 1, IntPtr.Zero, IntPtr.Zero); }
            catch (Exception e) { Record(e); }
            finally { Alive = false; }
        });
        t.IsBackground = true;
        t.Start();
        return true;
    }

    static void OnEvent(IntPtr record) {
        try { Count(record); } catch (Exception e) { Record(e); }   // an exception must never cross into ETW
    }

    static void Count(IntPtr record) {
        Interlocked.Increment(ref EventsSeen);
        bool sent;
        switch ((ushort)Marshal.ReadInt16(record, 40)) {   // EventHeader.EventDescriptor.Id
            case 10: case 26: case 42: case 58: sent = true; break;    // TCP/UDP send, IPv4/IPv6
            case 11: case 27: case 43: case 59: sent = false; break;   // TCP/UDP receive, IPv4/IPv6
            default: return;
        }
        if ((ushort)Marshal.ReadInt16(record, 86) < 8) return;   // UserDataLength
        IntPtr data = Marshal.ReadIntPtr(record, 96);             // UserData: PID, size, ...
        int pid = Marshal.ReadInt32(data, 0);
        long size = (uint)Marshal.ReadInt32(data, 4);
        lock (gate) {
            long[] t;
            if (!totals.TryGetValue(pid, out t)) { t = new long[2]; totals[pid] = t; }
            t[sent ? 0 : 1] += size;
        }
    }

    // Bytes per process since the previous call.
    public static Dictionary<int, long[]> Drain() {
        lock (gate) {
            Dictionary<int, long[]> d = totals;
            totals = new Dictionary<int, long[]>();
            return d;
        }
    }
}
'@
[ProcessNetTrace]::SessionName = Get-TraceSessionName -Folder $PSScriptRoot -Copy $copyKind
[ProcessNetTrace]::StopLegacy = ($copyKind -eq 'live')
$netPerProcess = [ProcessNetTrace]::Start()
$state.netError = [ProcessNetTrace]::Error
Write-Status $(if ($netPerProcess) { 'Per-program network tracking is on.' } else { "Per-program network tracking is off ($([ProcessNetTrace]::Error))." })
} else {
    # A Workstation shows no Processes table, so nothing is compiled or started (the Set-Step above still counts).
    $netPerProcess = $null
    $msg = 'Per-program network tracking: not used on a workstation'
    Write-Status $msg   # Write-Status logs it too
}

# --- Background sampler: one reading per second -------------------------------
# Reads whole counter categories at once (much faster than Get-Counter when there
# are hundreds of GPU engine instances) and works out each value from the change
# since the previous read. The math is in modules\Counters.psm1.
$sampler = {
    param($state, $categories, $cpuCounter, $totalRam, $services, $netPerProcess, $gpuLuid, $modulePath, $history, $readProcesses, $workstation, $gpuTotal, $dayStore, $historyLines, $workstationModulePath, $gameLink)
    # The module is loaded here, by full path, so a missing or broken file shows on the page instead of leaving
    # it on "Starting..." with no reason.
    try { Import-Module -Name $modulePath -Force -ErrorAction Stop }
    catch { $state.error = "Couldn't load modules\Counters.psm1: $($_.Exception.Message)"; return }
    $cats = @{}
    foreach ($n in $categories) { $cats[$n] = New-Object System.Diagnostics.PerformanceCounterCategory $n }
    $reader = { $s = @{}; foreach ($n in $cats.Keys) { $s[$n] = $cats[$n].ReadCategory() }; $s }.GetNewClosure()
    $tracer = { if ($netPerProcess) { [ProcessNetTrace]::Drain() } else { $null } }.GetNewClosure()
    # The Game card (Workstation only): this runspace needs the Workstation module for Invoke-GameFastTick and RivaTuner's
    # reader. If it can't load, the card is off (the slow sampler reports the same failure).
    $gameArgs = @{}
    if ($workstation -and $gameLink) {
        try {
            Import-Module -Name $workstationModulePath -Force -ErrorAction Stop
            $gameArgs = @{ GameLink = $gameLink; FpsReader = (New-RtssReader); Trend = @{} }
        } catch { $gameArgs = @{} }
    }
    $ctx = New-FastTickContext -Reader $reader -Processes $(if ($readProcesses) { { Get-Process } } else { { @() } }) -Tracer $tracer -Services $services `
        -TotalRam $totalRam -GpuLuid $gpuLuid -Cores ([Environment]::ProcessorCount) -CpuCounter $cpuCounter `
        -TickStopwatch (New-Object System.Diagnostics.Stopwatch) -IntervalStopwatch ([System.Diagnostics.Stopwatch]::StartNew()) -History $history `
        -Workstation ([bool]$workstation) -GpuTotal ([double]$gpuTotal) -Day $dayStore -Lines ([string[]]@($historyLines)) @gameArgs
    $prev = $null
    while ($true) {
        $prev = Invoke-FastTick -State $state -Context $ctx -Previous $prev -Now ([DateTimeOffset]::Now)
        Start-Sleep -Milliseconds (Get-TickWait -Now ([DateTime]::UtcNow))
    }
}

Set-Step 'Starting the background samplers'
# Each runspace imports SRRVRR's own modules by full path, never by name (at the top of its script).
$samplerSession = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
$samplerSession.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
$runspace = [runspacefactory]::CreateRunspace($samplerSession)
$runspace.Open()
$worker = [powershell]::Create()
$worker.Runspace = $runspace
[void]$worker.AddScript($sampler).AddArgument($state).AddArgument($categories).AddArgument($cpuCounter).AddArgument($totalRam).AddArgument($services).AddArgument($netPerProcess).AddArgument($gpuLuid).AddArgument((Join-Path $PSScriptRoot 'modules\Counters.psm1')).AddArgument($history).AddArgument($rolePlan.Processes).AddArgument($rolePlan.Workstation).AddArgument($gpuMemTotal).AddArgument($dayStore).AddArgument($historyLines).AddArgument((Join-Path $PSScriptRoot 'modules\Workstation.psm1')).AddArgument($gameLink)
[void]$worker.BeginInvoke()
Write-Status $(if ($rolePlan.Processes) { 'Every second: CPU, memory, GPU, network and the Processes table' } else { 'Every second: CPU, memory, GPU and network' })
Write-Status 'Graph history: 15 minutes at 1 s, 24 hours at 10 s'

# --- Slow checks --------------------------------------------------------------
# Things that change slowly and take a few hundred milliseconds to read (like
# disk health) run on their own background thread every few seconds, so they
# never stall the once-a-second graphs. The loop ticks every 5 seconds; each
# check runs on its own multiple of that.
$slowChecks = {
    param($state, $smiPath, $gpuName, $plexUrl, $valheimQueryPort, $sensorDir, $dataDrives, $dataModulePath, $driveWarn, $driveFull, $smiPrefix, $workstationModulePath, $workstation)
    # Select-DrivesToShow; a failure shows as drivesError on the page.
    try { Import-Module -Name $dataModulePath -Force -ErrorAction Stop } catch { $state.drivesError = "Couldn't load modules\DataFolder.psm1: $($_.Exception.Message)" }
    # Get-DriveLevel (DataFolder.psm1, loaded above) decides ok, filling or full; driveLevels remembers each letter's last level.
    $driveLevels = @{}
    # The Workstation's nvidia-smi detail (ConvertFrom-SmiDetail); the Server never loads it.
    if ($smiPrefix -and $smiPrefix -ne 'none') {
        try { Import-Module -Name $workstationModulePath -Force -ErrorAction Stop } catch {
            $state.workstationError = 'Workstation module unavailable'; $smiPrefix = 'none'
            if ($workstation -and $workstation.ErrorLog) { $workstation.ErrorLog.Enqueue("Couldn't load modules\Workstation.psm1: $($_.Exception.Message)") }
        }
    }

    # CPU and memory temperatures come from LibreHardwareMonitor's sensor library (set up by
    # Install-TemperatureSensors.ps1). CPU: the package temperature the processor reports for
    # itself (AMD calls it Tctl), else its hottest core. Memory: each stick's own sensor ("DIMM
    # #n"; DDR5 and some DDR4 sticks have one), hottest first. The other temperature readings
    # (sensor limits, distance to the maximum) are left out.
    function Read-Temperatures($computer) {
        $cpu = @(); $cores = @(); $sticks = @()
        foreach ($hw in $computer.Hardware) {
            $hw.Update()
            $temps = @($hw.Sensors | Where-Object { [string]$_.SensorType -eq 'Temperature' -and $null -ne $_.Value })
            switch ([string]$hw.HardwareType) {
                'Cpu' {
                    $package = @($temps | Where-Object { $_.Name -match 'Package|Tctl' })
                    if (-not $package) { $package = @($temps | Where-Object { $_.Name -match 'Tdie' }) }
                    $each = @($temps | Where-Object { $_.Name -match 'Core #\d+$|^Core \d+$|CCD\d+' })
                    $cpu += if ($package) { [double]$package[0].Value } elseif ($each) { ($each | Measure-Object Value -Maximum).Maximum }
                    $cores += $each | ForEach-Object { @{ name = $_.Name; t = [math]::Round([double]$_.Value) } }
                }
                'Memory' {
                    $sticks += $temps | Where-Object { $_.Name -match '^DIMM' } | ForEach-Object { @{ name = $_.Name; t = [math]::Round([double]$_.Value, 1) } }
                }
            }
        }
        @{
            cpuTemp  = if ($cpu) { [math]::Round(($cpu | Measure-Object -Maximum).Maximum) } else { $null }
            cpuTemps = $cores
            memTemp  = if ($sticks) { ($sticks | ForEach-Object { $_.t } | Measure-Object -Maximum).Maximum } else { $null }
            memTemps = @($sticks | Sort-Object { $_.t } -Descending)
        }
    }
    # Opening the library scans the hardware and takes a few seconds, so it happens here
    # rather than at startup. The C# part lets it find the files it needs in its own folder.
    $sensors = $null
    if ($sensorDir) {
        try {
            Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
public static class SrrvrrSensorLoader {
    static string dir;
    public static void Init(string folder) {
        if (dir != null) return;
        dir = folder;
        AppDomain.CurrentDomain.AssemblyResolve += (s, e) => {
            string path = Path.Combine(dir, new AssemblyName(e.Name).Name + ".dll");
            return File.Exists(path) ? Assembly.LoadFrom(path) : null;
        };
    }
}
'@
            [SrrvrrSensorLoader]::Init($sensorDir)
            [void][Reflection.Assembly]::LoadFrom((Join-Path $sensorDir 'LibreHardwareMonitorLib.dll'))
            $sensors = New-Object LibreHardwareMonitor.Hardware.Computer
            $sensors.IsCpuEnabled = $true
            $sensors.IsMemoryEnabled = $true
            $sensors.Open()
        } catch { $sensors = $null; $state.tempError = "the sensor library didn't start: $($_.Exception.Message)" }
    }

    # Plex keeps its sign-in token in the registry of the Windows account it runs
    # under. That account's registry is only loaded while it is signed in or Plex is
    # running, so the loop below keeps looking until it's found. The token is only
    # ever sent to Plex itself on this machine, never printed or shown on the page.
    function Find-PlexToken {
        $hives = @('HKCU:') + @(Get-ChildItem Registry::HKEY_USERS -ErrorAction SilentlyContinue | ForEach-Object { "Registry::HKEY_USERS\$($_.PSChildName)" })
        foreach ($h in $hives) {
            try { $t = (Get-ItemProperty -LiteralPath "$h\Software\Plex, Inc.\Plex Media Server" -Name PlexOnlineToken -ErrorAction Stop).PlexOnlineToken } catch { $t = $null }
            if ($t) { return $t }
        }
        $null
    }

    # Valve's A2S server query over UDP, which Valheim answers on its game port + 1.
    # Sends one request and returns the reply bytes; when the server answers with a
    # challenge (0x41 + 4 bytes, an anti-spoofing step), repeats the request with
    # that challenge appended. $base is the request without any challenge.
    function Invoke-A2S([byte[]]$base, [byte[]]$challenge, [int]$port) {
        $udp = New-Object System.Net.Sockets.UdpClient
        try {
            $udp.Client.ReceiveTimeout = 1000
            $udp.Connect('127.0.0.1', $port)
            # (+ on two arrays gives a generic object[]; cast back to bytes for sending)
            $request = if ($challenge) { [byte[]]($base + $challenge) } else { $base }
            foreach ($attempt in 1, 2) {
                [void]$udp.Send($request, $request.Length)
                $from = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Any, 0)
                $reply = $udp.Receive([ref]$from)
                if ($reply.Length -ge 9 -and $reply[4] -eq 0x41) { $request = [byte[]]($base + $reply[5..8]); continue }
                return $reply
            }
            throw 'no answer after the challenge'
        } finally { $udp.Close() }
    }
    # Reads a zero-terminated UTF-8 string starting at $pos (passed by reference).
    function Read-A2SString([byte[]]$b, [ref]$pos) {
        $start = $pos.Value
        while ($pos.Value -lt $b.Length -and $b[$pos.Value] -ne 0) { $pos.Value++ }
        $text = [Text.Encoding]::UTF8.GetString($b, $start, $pos.Value - $start)
        $pos.Value++
        $text
    }
    # The Workstation's part (memory detail, the WSL VM, top programs): its context is built here, in this runspace, so
    # its readers belong to this thread. Null on a Server.
    $wsCtx = $null
    $wsClock = [System.Diagnostics.Stopwatch]::StartNew()
    if ($workstation) {
        try {
            $wsModulePath = $workstation.ModulePath
            Import-Module -Name $wsModulePath -Force -ErrorAction Stop
            $wsCats = @{}
            foreach ($n in 'Memory', 'Process', 'GPU Process Memory') {
                if ([System.Diagnostics.PerformanceCounterCategory]::Exists($n)) { $wsCats[$n] = New-Object System.Diagnostics.PerformanceCounterCategory $n }
            }
            $wsReaders = @{
                Counters   = { $s = @{}; foreach ($n in $wsCats.Keys) { $s[$n] = $wsCats[$n].ReadCategory() }; $s }.GetNewClosure()
                WslProcess = { Get-Process -Name vmmemWSL -ErrorAction SilentlyContinue | Select-Object -First 1 }
                WslConfig  = { $f = Join-Path $env:USERPROFILE '.wslconfig'; if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f) } else { $null } }
                # The AI server: GET on 127.0.0.1 only, through the one reader in modules\Workstation.psm1 (spec section 6).
                Http       = { param($Port, $Path) Read-LocalHttp -Port $Port -Path $Path }
                # Which ports something listens on, once a pass: an entry with no listener costs no connect.
                Listeners  = { Get-LocalListenPorts }
                PortOpen   = { param($Port) Test-LocalPort -Port $Port }
                # The Game card (v1.4.0): Steam's registry mark and files, the processes and their threads. Read only while an app is marked running.
                SteamPath  = { (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
                SteamApps  = {
                    # Opens the key directly and reads only 'Running' per app (about 100 apps, microseconds each); 'Name' only for a running one.
                    $apps = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Valve\Steam\Apps')
                    if ($null -ne $apps) {
                        try {
                            foreach ($sub in $apps.GetSubKeyNames()) {
                                $id = 0
                                if (-not [int]::TryParse($sub, [ref]$id)) { continue }
                                $k = $apps.OpenSubKey($sub)
                                if ($null -eq $k) { continue }
                                try {
                                    $running = $k.GetValue('Running')
                                    if ($null -eq $running) { $running = 0 }
                                    $name = $null
                                    if ($running -eq 1) { $name = $k.GetValue('Name') }
                                    @{ AppId = $id; Name = [string]$name; Running = $running }
                                } finally { $k.Dispose() }
                            }
                        } finally { $apps.Dispose() }
                    }
                }
                ReadText   = { param($Path) if (Test-Path -LiteralPath $Path) { [IO.File]::ReadAllText($Path) } else { $null } }
                GameProcesses = {
                    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
                        $path = $null; $startMs = $null
                        try { $path = $p.Path } catch { $path = $null }
                        try { $startMs = [DateTimeOffset]::new($p.StartTime.ToUniversalTime()).ToUnixTimeMilliseconds() } catch { $startMs = $null }
                        @{ Id = $p.Id; Name = $p.ProcessName; Path = $path; StartMs = $startMs }
                    }
                }
                # Each thread's CPU time in ms (thread id -> TotalProcessorTime), for the game's processes.
                GameThreads = {
                    param([int[]]$Pids)
                    $t = @{}
                    if (@($Pids).Count) {
                        foreach ($p in @(Get-Process -Id $Pids -ErrorAction SilentlyContinue)) {
                            try { foreach ($th in $p.Threads) { $t[[int]$th.Id] = [double]$th.TotalProcessorTime.TotalMilliseconds } } catch { $null = $_ }
                        }
                    }
                    $t
                }
            }
            $wsCtx = New-WorkstationContext -ComfyEntries @($workstation.ComfyEntries) -GpuLuid $workstation.GpuLuid -Cores $workstation.Cores `
                -TotalRam ([double]$workstation.TotalRam) -Readers $wsReaders -ErrorLog $workstation.ErrorLog -GameLink $workstation.GameLink
        } catch {
            $state.workstationError = 'workstation readings unavailable'
            if ($workstation.ErrorLog) { $workstation.ErrorLog.Enqueue("Couldn't set up the workstation readings: $($_.Exception.Message)") }
        }
    }
    $activity = @{}   # process name -> what it's doing (players, streams); published as $state.activity
    $valheimAnswered = $false
    $plexToken = $null
    $ProgressPreference = 'SilentlyContinue'   # no window to show progress in; don't let records pile up in memory
    $tick = 0
    while ($true) {
        # GPU temperature, every 5 seconds: one line per NVIDIA card, "name, degrees C".
        if ($smiPath -and $smiPrefix -and $smiPrefix -ne 'none') {
            # Workstation: temperature, power, clocks, fan and throttle reasons in one call.
            try {
                $lines = @(& $smiPath @(Get-SmiArguments -Prefix $smiPrefix) 2>$null)
                $detail = ConvertFrom-SmiDetail -Lines ([string[]]$lines) -GpuName $gpuName
                Set-GpuDetail -State $state -Detail $detail
            } catch { Set-GpuDetail -State $state -Detail $null }
        } elseif ($smiPath) {
            try {
                $lines = @(& $smiPath --query-gpu=name,temperature.gpu --format=csv,noheader,nounits 2>$null)
                $temp = $null
                foreach ($line in $lines) {
                    $name, $degrees = $line -split ',\s*', 2
                    if ($name.Trim() -eq $gpuName -or $lines.Count -eq 1) { $temp = [int]$degrees; break }
                }
                $state.gpuTemp = $temp
            } catch { $state.gpuTemp = $null }
        }
        # Memory detail, the WSL VM and the top programs, every 5 seconds (Workstation only).
        if ($wsCtx) {
            try { Invoke-WorkstationTick -State $state -Context $wsCtx -NowMs $wsClock.ElapsedMilliseconds -NowEpochMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) }
            catch {
                $state.workstationError = 'workstation readings unavailable'
                if ($workstation.ErrorLog) { $workstation.ErrorLog.Enqueue("workstation: $($_.Exception.Message)") }
            }
        }
        # CPU and memory temperatures, every 5 seconds.
        if ($sensors) {
            try {
                $r = Read-Temperatures $sensors
                foreach ($k in $r.Keys) { $state[$k] = $r[$k] }
                $state.tempError = if ($null -eq $r.cpuTemp) { 'the processor reported no temperature' } else { $null }
            } catch { $state.cpuTemp = $null; $state.memTemp = $null; $state.tempError = "reading the sensors failed: $($_.Exception.Message)" }
        }
        # Drives, every 30 seconds: space per volume, health of the disk it's on.
        if ($tick % 6 -eq 0) {
            try {
                $diskOf = @{}   # drive letter -> disk number
                foreach ($part in Get-Partition -ErrorAction SilentlyContinue) {
                    if ($part.DriveLetter) { $diskOf[[string]$part.DriveLetter] = [int]$part.DiskNumber }
                }
                # Physical disks report SMART-based health; Get-Disk also covers
                # virtual disks such as Storage Spaces.
                $health = @{}   # disk number -> @{ name; health; bus; media }
                foreach ($d in Get-Disk -ErrorAction SilentlyContinue) { $health[[int]$d.Number] = @{ name = $d.FriendlyName; health = [string]$d.HealthStatus; bus = [string]$d.BusType; media = '' } }
                foreach ($d in Get-PhysicalDisk -ErrorAction SilentlyContinue) {
                    $n = 0
                    if ([int]::TryParse($d.DeviceId, [ref]$n)) { $health[$n] = @{ name = $d.FriendlyName; health = [string]$d.HealthStatus; bus = [string]$d.BusType; media = [string]$d.MediaType } }
                }
                # Windows doesn't report a drive's maximum speed, so use the typical ceiling
                # for its connection and media type (decimal MB/s, as drive makers quote them).
                function Get-DriveCeiling($bus, $media) {
                    if ($media -eq 'HDD')  { return @{ bytes = 200e6;  kind = 'hard drive' } }    # spinning disks top out near 200 MB/s
                    switch -Regex ($bus) {
                        '^NVMe$'          { return @{ bytes = 3500e6; kind = 'NVMe SSD' } }
                        '^(SATA|ATA|SAS)$' { return @{ bytes = 550e6; kind = 'SATA SSD' } }       # the SATA III link limit
                        '^USB$'           { return @{ bytes = 400e6;  kind = 'USB drive' } }
                    }
                    @{ bytes = 500e6; kind = 'drive' }                                            # unknown or virtual: a middle estimate
                }
                $drives = @()
                # Fixed drives of 1 GB or more (tiny system partitions aren't storage people use), plus the drive
                # that holds the data folder, even removable, shown as Missing when it's gone (spec section 3).
                # Get-DriveFilter keeps WMI from asking mapped network and CD drives: a disconnected one stalled this pass for about 21 s,
                # and the AI server and top programs readings with it. A data folder's drive is always asked, whatever its type.
                foreach ($v in Select-DrivesToShow -Volumes @(Get-CimInstance Win32_LogicalDisk -Filter (Get-DriveFilter -DataPaths $dataDrives.Paths)) -DataPaths $dataDrives.Paths) {
                    $disk = $null
                    $letter = $v.DeviceID.TrimEnd(':')
                    if ($diskOf.ContainsKey($letter)) { $disk = $health[$diskOf[$letter]] }
                    $ceiling = if ($disk) { Get-DriveCeiling $disk.bus $disk.media } else { Get-DriveCeiling '' '' }
                    $level = $null
                    if (-not $v.Missing -and $v.Size -gt 0) {
                        $usedPercent = 100.0 * ($v.Size - $v.FreeSpace) / $v.Size
                        $level = Get-DriveLevel -UsedPercent $usedPercent -Previous $driveLevels[$v.DeviceID] -Warn $driveWarn -Full $driveFull
                        $driveLevels[$v.DeviceID] = $level
                    }
                    $drives += @{
                        ceiling = $ceiling.bytes
                        kind   = $ceiling.kind
                        letter = $v.DeviceID
                        label  = $v.VolumeName
                        size   = [double]$v.Size
                        free   = [double]$v.FreeSpace
                        disk   = if ($disk) { $disk.name } else { $null }
                        health = if ($v.Missing) { 'Missing' } elseif ($disk) { $disk.health } else { $null }
                        level  = $level
                    }
                }
                $state.drives = $drives
                $state.drivesError = $null
            } catch { $state.drivesError = $_.Exception.Message }
        }
        # Pending Windows restart, every 60 seconds: Windows Update and the servicing
        # stack each leave a registry marker while an installed update waits for a restart.
        if ($tick % 12 -eq 0) {
            $reasons = @()
            if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $reasons += 'Windows Update' }
            if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $reasons += 'Windows component servicing' }
            $state.restartPending = [bool]$reasons
            $state.restartReason = $reasons -join ', '
        }
        # Plex token, every 60 seconds until found (and right away at start).
        if ($plexUrl -and -not $plexToken -and $tick % 12 -eq 0) {
            $plexToken = Find-PlexToken
            if (-not $plexToken) { $activity.Plex = @{ error = 'no Plex token found yet (checking every minute)' }; $state.activity = $activity }
        }
        # Plex activity, every 10 seconds: who is watching and whether Plex has to
        # transcode (re-encode on the fly, which is what loads the GPU) or can play
        # the file directly. Plex's local API lists active sessions as XML.
        if ($tick % 2 -eq 0 -and $plexToken) {
            try {
                $xml = Invoke-RestMethod -Uri "$plexUrl/status/sessions" -Headers @{ 'X-Plex-Token' = $plexToken; Accept = 'application/xml' } -TimeoutSec 3 -UseBasicParsing
                if ($xml -is [string]) { $xml = [xml]$xml }
                $items = @()
                foreach ($s in @($xml.MediaContainer.ChildNodes | Where-Object { $_.NodeType -eq 'Element' })) {
                    $ts = $s.TranscodeSession
                    $transcoding = [bool]($ts -and ($ts.videoDecision -eq 'transcode' -or $ts.audioDecision -eq 'transcode'))
                    # A title can have several versions (e.g. 4K and 1080p); the one playing is marked selected.
                    $media = @($s.Media | Where-Object { $_.selected -eq '1' })[0]
                    if (-not $media) { $media = @($s.Media)[0] }
                    $items += @{
                        key         = if ($s.Session.id) { [string]$s.Session.id } else { [string]$s.sessionKey }   # tells streams apart
                        user        = [string]$s.User.title
                        title       = if ($s.grandparentTitle) { "$($s.grandparentTitle) - $($s.title)" } else { [string]$s.title }
                        transcoding = $transcoding
                        device      = [string]$s.Player.title     # e.g. "Living Room TV"
                        app         = [string]$s.Player.product   # e.g. "Plex for Roku"
                        # Direct play sends the file as is; direct stream only repackages it; transcode re-encodes it.
                        playback    = if ($transcoding) { 'transcode' } elseif ($ts) { 'direct stream' } else { 'direct play' }
                        source      = if ($media.videoResolution) { [string]$media.videoResolution } else { ([string]$media.audioCodec).ToUpper() }   # "1080", "4k"; music: "FLAC"
                        target      = if ($ts -and $ts.videoDecision -eq 'transcode') { [string]$ts.height } else { '' }   # transcoded height, e.g. "720"
                        hardware    = [bool]($ts -and $ts.transcodeHwEncoding)   # encoding on the GPU (e.g. NVENC) rather than the CPU
                        kbps        = [int]$s.Session.bandwidth
                    }
                }
                $activity.Plex = @{ streams = $items.Count; transcoding = @($items | Where-Object { $_.transcoding }).Count; items = $items }
            } catch { $activity.Plex = @{ error = "Plex didn't answer"; alert = $true } }
            $state.activity = $activity
        }
        # Valheim activity, every 10 seconds: players online (A2S_INFO), their names and
        # time connected (A2S_PLAYER), and how long the server takes to answer. The
        # server answers from its main game loop, so a slow or missing reply is a sign
        # that loop is bogged down. Per-player ping is not part of the query.
        if ($tick % 2 -eq 0 -and $valheimQueryPort) {
            try {
                $header = [byte[]](0xFF, 0xFF, 0xFF, 0xFF)
                $infoRequest = $header + [byte]0x54 + [Text.Encoding]::ASCII.GetBytes("Source Engine Query`0")
                $timer = [System.Diagnostics.Stopwatch]::StartNew()
                $info = Invoke-A2S $infoRequest $null $valheimQueryPort
                $replyMs = [int]$timer.Elapsed.TotalMilliseconds
                if ($info[4] -ne 0x49) { throw 'unexpected reply' }
                # 0x49 reply: protocol byte, then name, map, folder, game strings, a 2-byte
                # app ID, then players, max players, bots (one byte each).
                $pos = 6
                foreach ($i in 1..4) { [void](Read-A2SString $info ([ref]$pos)) }
                $pos += 2
                $players = [int]$info[$pos]; $maxPlayers = [int]$info[$pos + 1]

                $names = @()
                try {
                    $list = Invoke-A2S ($header + [byte]0x55) ([byte[]](0xFF, 0xFF, 0xFF, 0xFF)) $valheimQueryPort
                    if ($list[4] -eq 0x44) {
                        # 0x44 reply: count, then per player: index, name, 4-byte score, 4-byte seconds connected.
                        $pos = 6
                        $count = [int]$list[5]
                        # (guard: in PowerShell 1..0 counts down instead of being empty)
                        if ($count -gt 0) { foreach ($i in 1..$count) {
                            $pos++
                            $n = Read-A2SString $list ([ref]$pos)
                            $pos += 4
                            $secs = [BitConverter]::ToSingle($list, $pos); $pos += 4
                            if ($n) { $names += @{ name = $n; minutes = [int]($secs / 60) } }
                        } }
                    }
                } catch { }   # names are a nice-to-have; the count above already worked
                $activity.Valheim = @{ players = $players; maxPlayers = $maxPlayers; replyMs = $replyMs; names = $names }
                $valheimAnswered = $true
            } catch {
                # Stopping after it used to answer is a real warning sign. Never answering usually
                # means the query is off (servers started with -public 0, or crossplay servers,
                # don't answer it), so say so quietly and name the fix.
                $activity.Valheim = if ($valheimAnswered) { @{ error = 'stopped answering the status query'; alert = $true } }
                                    else { @{ error = 'status query off; start the server with -public 1 (crossplay servers never answer)' } }
            }
            $state.activity = $activity
        }
        $tick++
        Start-Sleep -Seconds 5
    }
}
# Plex's sign-in token is looked up by the slow sampler (Find-PlexToken), so it is
# found even when Plex starts after SRRVRR.
$plexUrl = $null
if ($services | Where-Object { $_.name -eq 'Plex' }) { $plexUrl = 'http://127.0.0.1:32400' }

$valheimQueryPort = if ($services | Where-Object { $_.name -eq 'Valheim' }) { $settings.ValheimPort + 1 } else { $null }

# What the slow sampler needs to build the Workstation's readings (null on a Server: no reader, no counter read).
$workstation = if ($rolePlan.Workstation) {
    @{ ModulePath = (Join-Path $PSScriptRoot 'modules\Workstation.psm1'); GpuLuid = $gpuLuid; Cores = [int]$env:NUMBER_OF_PROCESSORS
       TotalRam = [double]$totalRam; ComfyEntries = @($settings.ComfyUi)
       GameLink = $gameLink
       ErrorLog = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]' }   # full error text for the log; /stats gets short labels
} else { $null }
$slowRunspace = [runspacefactory]::CreateRunspace()
$slowRunspace.Open()
$slowWorker = [powershell]::Create()
$slowWorker.Runspace = $slowRunspace
# CPU and memory temperatures need LibreHardwareMonitor's sensor library and its PawnIO
# driver (Install-TemperatureSensors.ps1 sets up both), and administrator. When one is
# missing, the page says so where the temperature would be.
$sensorDir = Join-Path $PSScriptRoot 'lib\LibreHardwareMonitor'
$tempError = $null
$elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not (Test-Path -LiteralPath (Join-Path $sensorDir 'LibreHardwareMonitorLib.dll'))) { $tempError = 'not set up; run Install Temperature Sensors.bat' }
elseif (-not (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO')) { $tempError = 'the PawnIO driver is missing; run Install Temperature Sensors.bat' }
elseif (-not $elevated) { $tempError = 'needs administrator' }
if ($tempError) { $sensorDir = $null; $state.tempError = $tempError }

[void]$slowWorker.AddScript($slowChecks).AddArgument($state).AddArgument($smiPath).AddArgument($gpuLabel).AddArgument($plexUrl).AddArgument($valheimQueryPort).AddArgument($sensorDir).AddArgument($dataDrives).AddArgument((Join-Path $PSScriptRoot 'modules\DataFolder.psm1')).AddArgument($settings.DriveWarnPercent).AddArgument($settings.DriveFullPercent).AddArgument($smiPrefix).AddArgument((Join-Path $PSScriptRoot 'modules\Workstation.psm1')).AddArgument($workstation)
if ($smiPath) { Write-Status 'Every 5 seconds: GPU temperature' }
Write-Status $(if ($sensorDir) { 'Every 5 seconds: CPU and memory temperatures (LibreHardwareMonitor)' } else { "No CPU or memory temperature: $tempError" })
if ($plexUrl) { Write-Status "Every 10 seconds: Plex streams and transcodes (using the token from Plex's own settings; until it's found, checked every minute)" }
if ($valheimQueryPort) { Write-Status "Every 10 seconds: Valheim players and response time (query port $valheimQueryPort)" }
[void]$slowWorker.BeginInvoke()
Write-Status 'Every 30 seconds: drive space and drive health'
Write-Status 'Every 60 seconds: whether Windows is waiting to restart for updates'

# --- Web page -----------------------------------------------------------------
# The page itself is in web\ (index.html, app.js, style.css, img\), read from disk on every request.

# --- HTTP server --------------------------------------------------------------
Set-Step 'Setting up the Windows Firewall rule'
# Other PCs can only reach the page through the firewall, so the rule is always
# set up, and rebuilt on every start to match the current settings.
try {
    # This copy's own rules only (modules\Control.psm1): a test copy's names never touch the live copy's.
    $firewallPlan = Get-FirewallRulePlan -Copy $copyKind -Scope $settings.FirewallScope -Addresses $settings.FirewallAddresses -Port $settings.Port
    Invoke-Reported -Arguments @{ Plan = $firewallPlan } -Script {
        param($Plan)
        Get-NetFirewallRule -DisplayName $Plan.Remove -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction Stop
        foreach ($r in $Plan.Add) {
            New-NetFirewallRule -DisplayName $r.DisplayName -Group $r.Group -Direction Inbound -Protocol TCP -LocalPort $r.LocalPort `
                -RemoteAddress $r.RemoteAddress -Action $r.Action -ErrorAction Stop | Out-Null
        }
    } | Out-Null
    $who = if ($settings.FirewallScope -in 'Allowlist', 'Blocklist') { "$($settings.FirewallScope): $($settings.FirewallAddresses -join ', ')" } else { $settings.FirewallScope }
    Write-Status "Firewall: port $($settings.Port) open ($who)."
} catch {
    Write-Status -Warning "Could not update the firewall rule (needs administrator): $($_.Exception.Message)"
}

Set-Step 'Starting the web page server'
# Elevated, it listens on every address this machine has: its network IP, its name and localhost. Not elevated,
# on localhost only (Windows refuses the rest), so only this machine can open the page.
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add((Get-ListenerPrefix -Elevated (Test-Elevated) -Port $settings.Port))
try {
    if (-not (Test-Elevated)) { throw 'not elevated' }   # straight to the localhost listener below
    $listener.Start()
    $url = "http://$($env:COMPUTERNAME):$($settings.Port)"
    # Also show the network IP (of the adapter with the default route), which works even where names don't.
    try {
        $ip = Invoke-Reported -Script {
            $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric | Select-Object -First 1
            (Get-NetIPAddress -InterfaceIndex $route.ifIndex -AddressFamily IPv4 -ErrorAction Stop | Select-Object -First 1).IPAddress
        } | Select-Object -First 1
        if ($ip) { $url += "  or  http://${ip}:$($settings.Port)" }
    } catch { }
} catch {
    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://localhost:$($settings.Port)/")
    try { $listener.Start() }
    catch [System.Net.HttpListenerException] {   # lost a race for the port after the check at startup
        if ($_.Exception.ErrorCode -in 32, 183) { throw (New-Object SrrRefusalException "port $($settings.Port) is already in use by another program") }
        throw
    }
    $url = "http://localhost:$($settings.Port)"
    Write-Status -Warning 'Not running as administrator, so only this machine can open the page.'
}

# A nod to SimCity 2000 and The Sims, whose loading screens famously did this too.
Set-Step 'Reticulating Splines...'
Stop-StartupSpinner
Write-Host "SRRVRR running at $url"
Write-SrrLog 'INFO' 'startup' "serving at $url"
# A body that never finishes can't hold the one listener thread for long (POST /maintenance).
try { $listener.TimeoutManager.EntityBody = [TimeSpan]::FromSeconds(5) } catch { }
# Now that the page is up: the event index for /events (ids carry on from the last logged one), then old logs go.
$logsFolder = [IO.Path]::Combine($dataFolder.Path, 'logs')
try {
    $eventIndex = Initialize-EventIndex -LogDir $logsFolder -Days $settings.LogRetentionDays -Now ([DateTimeOffset]::Now)
    if ($eventIndex.BadLineMessage) { Write-SrrError 'events' $eventIndex.BadLineMessage }
    if ($eventIndex.LastId -gt $eventStore.LastId) { $eventStore.LastId = $eventIndex.LastId }
} catch { Write-SrrError 'events' "couldn't read the event log: $($_.Exception.Message)" }
$cleanedAt = $null
function Invoke-LogCleanup {
    $script:cleanedAt = [DateTimeOffset]::Now
    try {
        $r = Remove-OldLogs -LogDir ([IO.Path]::Combine($dataFolder.Path, 'logs')) -RetentionDays $settings.LogRetentionDays -Now ([DateTimeOffset]::Now)
        foreach ($e in $r.Errors) { Write-SrrError 'cleanup' $e }
        if ($r.Deleted.Count) { Write-SrrLog 'INFO' 'cleanup' "removed $($r.Deleted.Count) old log files: $($r.Deleted -join ', ')" }
    } catch { Write-SrrError 'cleanup' "couldn't clean up the logs: $($_.Exception.Message)" }
}
Invoke-LogCleanup
# The 24-hour history's hourly files: old ones go now and when the UTC hour changes; the files of the last 25 hours are
# loaded in a runspace of their own, so serving never waits on them (the page shows "loading" until it's done).
$dayCleanedHour = -1.0
$dayWriteError = ''
function Invoke-DayCleanup {
    $script:dayCleanedHour = [math]::Floor([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 3600000.0)
    $dayHeaders.Clear()   # the header cache is only a saving; a file still being written is read again when needed
    try {
        $r = Remove-OldDayFiles -Folder (& $dayFolder) -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        foreach ($e in $r.Errors) { Write-SrrError 'history' $e }
        if ($r.Deleted.Count) { Write-SrrLog 'INFO' 'history' "removed $($r.Deleted.Count) old 24-hour history files" }
    } catch { Write-SrrError 'history' "couldn't clean up the 24-hour history files: $($_.Exception.Message)" }
}
Invoke-DayCleanup
$dayLoad = $null
try {
    $loadSession = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $loadSession.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
    $loadRunspace = [runspacefactory]::CreateRunspace($loadSession)
    $loadRunspace.Open()
    $loadPs = [powershell]::Create()
    $loadPs.Runspace = $loadRunspace
    [void]$loadPs.AddScript({
        param($dayModulePath, $folder, $store, $nowMs)
        Import-Module -Name $dayModulePath -Force -ErrorAction Stop
        Import-DayHistory -Folder $folder -Store $store -NowMs $nowMs
    }).AddArgument((Join-Path $PSScriptRoot 'modules\DayHistory.psm1')).AddArgument((& $dayFolder)).AddArgument($dayStore).AddArgument([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    $dayLoad = @{ Ps = $loadPs; Runspace = $loadRunspace; Handle = $loadPs.BeginInvoke() }
} catch {
    $dayStore.Loading = $false   # the page must not show "loading" for ever
    Write-SrrError 'history' "couldn't start the 24-hour history loader: $($_.Exception.Message)"
}
Add-SrrEvent 'started' @{ copy = $copyKind }

# Was the last run closed without SRRVRR knowing (killed, or the PC lost power)? It left its marker behind (#133).
$script:runMarkerPath = [IO.Path]::Combine($dataFolder.Path, 'state', 'running.json')
try {
    $leftover = Read-RunMarker $script:runMarkerPath
    if ($leftover -and $leftover.ProcessId -ne $PID) {
        $bootMs = ([DateTimeOffset]$bootTime).ToUnixTimeMilliseconds()
        $badShutdown = $false
        if ($leftover.StartedMs -lt $bootMs) {   # the PC restarted since: did Windows log an unexpected shutdown (event 6008)?
            $badShutdown = [bool](Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 6008; StartTime = ([DateTime]$bootTime).AddMinutes(-1) } -MaxEvents 1 -ErrorAction SilentlyContinue)
        }
        $ran = [DateTimeOffset]::FromUnixTimeMilliseconds($leftover.StartedMs).ToLocalTime().ToString('g')
        switch (Get-ShutdownVerdict -MarkerStartedMs $leftover.StartedMs -BootMs $bootMs -UnexpectedShutdownLogged $badShutdown) {
            'killed' { Add-SrrEvent 'unclean-shutdown' @{ reason = "SRRVRR was closed without warning (killed or crashed hard); it had been running since $ran" } }
            'power-loss' { Add-SrrEvent 'unclean-shutdown' @{ reason = "the PC shut down unexpectedly (power loss or crash); SRRVRR had been running since $ran" } }
            default { Add-SrrEvent 'stopped' @{ reason = 'the PC was restarted'; exitCode = 0 } }
        }
    }
    [void](Write-RunMarker $script:runMarkerPath ([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) $PID)
} catch { Write-SrrError 'events' "couldn't check how the last run ended: $($_.Exception.Message)" }

# A spinner on the last console line shows the monitor is alive. Skipped when
# output goes to a file instead of a console window.
$spinner = -not [Console]::IsOutputRedirected
$spinFrames = '|', '\', '-', '/'
$spinFrame = 0
$lastSpin = [DateTime]::MinValue
function Show-Spinner {
    if (-not $spinner) { return }
    $now = [DateTime]::UtcNow
    if (($now - $script:lastSpin).TotalMilliseconds -lt 150) { return }
    $script:lastSpin = $now
    [Console]::Write("`r  $($spinFrames[$script:spinFrame++ % 4])  Running... press Ctrl+C to stop ")
}
if ($spinner) { try { [Console]::CursorVisible = $false } catch { } }

# A request whose Host names anything but this machine is refused (Get-HostIdentity, modules\Web.psm1).
$webContext = @{
    State    = $state
    History  = $history
    Day      = $dayStore
    WebRoot  = Join-Path $PSScriptRoot 'web'
    Identity = Get-HostIdentity -ProxyNames $settings.AllowedHostNames
    PeerOrigins = @($settings.PeerOrigins)
    PeerUrl  = [string]$settings.PeerUrl
    BootTime = [DateTimeOffset]$bootTime
    Clock    = { [DateTimeOffset]::Now }
    LogError = { param($message) [Console]::WriteLine(''); Write-Host "  $message" -ForegroundColor Yellow }
    Events   = $eventStore
    LogRetentionDays = $settings.LogRetentionDays
    Maintenance = $maintenance
    ReadEvents = { param($days) if ($script:eventIndex) { Get-IndexedEvents -Index $script:eventIndex -Days $days -Now ([DateTimeOffset]::Now) } else { @() } }
    HandleMaintenance = { param($headers, $body, $address) Invoke-MaintenanceRequest $headers $body $address }
    ValheimControl = [bool]$valheimToken
    HandleValheim = { param($headers, $body, $address) Invoke-ValheimRequest $headers $body $address }
}
# The game icon route (v1.4.0, Workstation only; the Server has no GameArt, so /game-art is a 404 there). Seen is the game
# link's table of app ids seen running; the reader skips a file over 64 KB before reading it.
if ($rolePlan.Workstation -and $gameLink) {
    $webContext['GameArt'] = @{
        SteamPath = { try { [string](Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath } catch { '' } }
        Seen      = $gameLink.Seen
        ListDir   = { param($Dir) if ([IO.Directory]::Exists($Dir)) { , @([IO.Directory]::GetFiles($Dir) | ForEach-Object { [IO.Path]::GetFileName($_) }) } }
        ReadBytes = { param($Path) if ((New-Object IO.FileInfo $Path).Length -le 65536) { , [IO.File]::ReadAllBytes($Path) } }
    }
}
$identityRead = [DateTime]::UtcNow

# Once a second, between requests: log sampler errors (throttled), the network tracer's errors, and stop with a
# crash code if a background worker has died, so whatever started SRRVRR starts it again (spec section 4).
$workers = @(@{ Name = 'fast sampler'; PowerShell = $worker }, @{ Name = 'slow sampler'; PowerShell = $slowWorker })
$tracerLogged = @{ ErrorText = ''; ErrorType = ''; ErrorCount = 0; Alive = $netPerProcess }
$watched = [DateTime]::UtcNow
$shareCheckedAt = [DateTime]::UtcNow; $shareFlagged = $false; $lastStateErrors = @{}
$lastReading = $null; $refusalsLoggedAt = [DateTime]::UtcNow
$script:gameAiWatch = New-GameAiWatch   # the AI server holding video memory during a game (v1.4.0, modules\Workstation.psm1 region 143)
# What event detection compares from one second to the next. The slow sampler changes its activity table in place,
# so the Valheim and Plex entries (replaced whole on each reading) are copied out of it.
function Get-DetectionReading {
    $activity = $state.activity
    $reading = @{
        activity = if ($activity) { @{ Valheim = $activity['Valheim']; Plex = $activity['Plex'] } } else { $null }
        services = $state.services; drives = $state.drives
        restartPending = $state.restartPending; restartReason = $state.restartReason
    }
    # The Workstation's video memory spill (the fast sampler decides it; Get-WorkstationEvents compares it).
    if ($rolePlan.Workstation -and $state.ContainsKey('gpuSpill')) {
        $reading.gpuSpill = [bool]$state.gpuSpill; $reading.gpuMem = $state.gpuMem; $reading.gpuShared = $state.gpuShared
    }
    # The AI server rows (the slow sampler publishes a new array each pass; Get-WorkstationEvents compares them).
    if ($rolePlan.Workstation -and $state.ContainsKey('ai')) {
        $reading.ai = @($state.ai)
        # Whether the WSL VM runs ($null: can't tell), so a stopped ComfyUI on Windows can raise its alert (rule 5a).
        $wslNow = $state['wsl']
        $reading.aiVm = $(if ($wslNow -is [System.Collections.IDictionary] -and $null -ne $wslNow['running']) { [bool]$wslNow['running'] } else { $null })
    }
    # The running games (the fast sampler publishes a new array each second; Get-GameEvents and Get-GameAiEvents compare them).
    if ($rolePlan.Workstation) { $reading.games = @($state['games'] | Where-Object { $_ }) }
    $reading
}
# Closes the loader runspace, each part on its own so one failure leaves the other done.
function Remove-DayLoader($l) {
    try { if ($l.Handle -and -not $l.Handle.IsCompleted) { $l.Ps.Stop() } } catch { }
    try { $l.Ps.Dispose() } catch { }
    try { $l.Runspace.Dispose() } catch { }
}
# The loader runspace is done: log its one line (once), then close it.
function Complete-DayLoad {
    $l = $script:dayLoad; $script:dayLoad = $null
    try {
        $out = @($l.Ps.EndInvoke($l.Handle))
        $r = $out | Where-Object { $_ -is [System.Collections.IDictionary] } | Select-Object -Last 1
        if ($l.Ps.HadErrors -and -not $r) { Write-SrrError 'history' "couldn't load the 24-hour history: $($l.Ps.Streams.Error | Select-Object -First 1)" }
        elseif ($r) {
            if ($r.Error) { Write-SrrError 'history' "24-hour history load: $($r.Error)" }
            $line = "24-hour history loaded: $($r.Merged) samples from $($r.Files) files"
            if (@($r.Skipped).Count) { $line += "; skipped $(@($r.Skipped).Count) over 2 MB" }
            if (@($r.Bad).Count) { $line += "; $(@($r.Bad).Count) damaged files renamed .bad" }
            Write-SrrLog 'INFO' 'history' $line
        }
    } catch { Write-SrrError 'history' "couldn't load the 24-hour history: $($_.Exception.Message)" }
    finally {
        $dayStore.Loading = $false
        Remove-DayLoader $l
    }
}
function Invoke-Watch {
    # The Workstation sampler's full error text (it can hold a path, so /stats only gets a label): into the log, throttled.
    if ($workstation -and $workstation.ErrorLog) {
        $full = $null
        while ($workstation.ErrorLog.TryDequeue([ref]$full)) { Write-SrrError 'slow-sampler' "workstation: $full" }
    }
    # A sampler message is logged when it appears or changes, not every second it stays the same (a missing sensor
    # library would otherwise fill the log); errors that come and go are still held to once a minute.
    foreach ($k in 'error', 'drivesError', 'tempError', 'workstationError') {
        $v = $state[$k]
        if ($v -and $v -ne $script:lastStateErrors[$k]) {
            $source = if ($k -eq 'error') { 'fast-sampler' } else { 'slow-sampler' }
            Write-SrrError $source "${k}: $v"
            Add-SrrEvent 'sampler-error' @{ source = $source; error = "${k}: $v" } "sampler-error|$k|$v"
        }
        $script:lastStateErrors[$k] = $v
    }
    # Events decided on the server, with or without a page open (spec section 4).
    $reading = Get-DetectionReading
    try { foreach ($e in Get-StateEvents -Old $script:lastReading -New $reading) { Add-SrrQueueItem -Queue $eventQueue -Item (Resolve-ValheimOffline -Event $e -StopRequestedMs ([long]$script:valheimStopAtMs) -NowMs ([DateTimeOffset]::Now.ToUnixTimeMilliseconds())) } }
    catch { Write-SrrError 'events' "couldn't compare the readings: $($_.Exception.Message)" }
    if ($rolePlan.Workstation) {
        try { foreach ($r in @(Get-WorkstationEvents -Old $script:lastReading -New $reading)) { Add-SrrEvent $r.Type $r.Data $r.Key } }
        catch { Write-SrrError 'events' "couldn't compare the Workstation readings: $($_.Exception.Message)" }
        try { foreach ($r in @(Get-GameAiEvents -Watch $script:gameAiWatch -Reading $reading -NowMs ([DateTimeOffset]::Now.ToUnixTimeMilliseconds()))) { Add-SrrEvent $r.Type $r.Data $r.Key } }
        catch { Write-SrrError 'events' "couldn't check the AI server during a game: $($_.Exception.Message)" }
        # Spec section 6: "Unknown reply" is logged once, when an entry enters it (its name only, never the reply).
        try { foreach ($n in @(Get-AiUnknownEntered -Old $script:lastReading -New $reading)) { Write-SrrLog 'INFO' 'ai-server' "AI server '$n' answers, but not with what SRRVRR expects (Unknown reply)" } }
        catch { Write-SrrError 'events' "couldn't check the AI server replies: $($_.Exception.Message)" }
    }
    $script:lastReading = $reading
    # Maintenance that ran out switches itself off (once), and the rate limit's refusals make one line a minute.
    $expired = $maintenance.Poll()
    if ($expired) { Add-MaintenanceEvent $expired; Save-MaintenanceNow }
    if (([DateTime]::UtcNow - $script:refusalsLoggedAt).TotalSeconds -ge 60) {
        $script:refusalsLoggedAt = [DateTime]::UtcNow
        $refused = $maintenanceLimiter.TakeRefused()
        if ($refused) { Write-SrrLog 'WARN' 'maintenance' "$refused Maintenance changes refused by the rate limit in the last minute" }
    }
    if (Test-CleanupDue -LastRun $script:cleanedAt -Now ([DateTimeOffset]::Now)) { Invoke-LogCleanup }
    try { Invoke-PlayerWatch } catch { Write-SrrError 'discord' "couldn't watch the Valheim log: $($_.Exception.Message)" }
    Invoke-EventDrain
    if ($netPerProcess) {
        $now = @{ ErrorText = [ProcessNetTrace]::LastErrorText; ErrorType = [ProcessNetTrace]::LastErrorType; ErrorCount = [ProcessNetTrace]::ErrorCount; Alive = [ProcessNetTrace]::Alive }
        $entry = Get-TracerLogEntry -Current $now -LastLogged $script:tracerLogged
        if ($entry) { Write-SrrLog $entry.Level 'network-tracer' $entry.Message; $script:tracerLogged = $now }
    }
    # Once a day: a share that appeared on the data folder since the start is flagged (once), not a stop.
    if (([DateTime]::UtcNow - $script:shareCheckedAt).TotalHours -ge 24) {
        $script:shareCheckedAt = [DateTime]::UtcNow
        try {
            $share = Test-PathInShare -Path $dataFolder.Path -Shares (Get-ShareList)
            if ($share -and -not $script:shareFlagged) {
                $script:shareFlagged = $true
                Write-SrrLog 'FLAG' 'data' "the data folder $($dataFolder.Path) is now shared on the network (share '$($share.Name)'); stop sharing it" -Always
                Add-SrrEvent 'share-found' @{ reason = 'the data folder is now shared on the network' }
            }
        } catch { Write-SrrError 'data' "couldn't check the shared folders: $($_.Exception.Message)" }
    }
    if (Test-HistorySaveDue -LastSave $script:historySavedAt -Now ([DateTimeOffset]::Now)) { Save-HistoryNow }
    # The 24-hour history: finished 10 s samples to the hour's file (the folder is asked each time, so a switch to the
    # fallback folder is followed); a failure is handled like Save-HistoryNow's; and old files go when the UTC hour changes.
    try {
        $w = Write-DaySamples -Folder (& $dayFolder) -Store $dayStore -HeaderCache $dayHeaders
        if ($w.Ok) { if ($w.Written -gt 0) { $script:dayWriteError = '' } }   # an empty queue says nothing about a failure that lasts
        elseif ($w.Error -ne $script:dayWriteError) {   # once per distinct failure, not every second it lasts
            $script:dayWriteError = $w.Error
            try { [Console]::WriteLine(''); Write-Host "  $($w.Error)" -ForegroundColor Yellow } catch { }
            Write-SrrError 'history' $w.Error
            Add-SrrEvent 'history-save-failed' @{ error = $w.Error }
        }
    } catch { Write-SrrError 'history' "couldn't write the 24-hour history: $($_.Exception.Message)" }
    if ($script:dayLoad -and $script:dayLoad.Handle.IsCompleted) { Complete-DayLoad }
    if ([math]::Floor([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 3600000.0) -ne $script:dayCleanedHour) { Invoke-DayCleanup }
    $health = Test-WorkerHealth -Workers $workers
    if (-not $health.Healthy) {
        $why = $health.Reason + $(if ($state.error) { " ($($state.error))" })
        foreach ($e in $health.Errors) { Write-SrrLog 'ERROR' 'worker' $e -Always }
        Write-SrrLog 'ERROR' 'worker' $why -Always
        Add-SrrEvent 'worker-stopped' @{ error = $why }
        Write-Host ''; Write-Host "SRRVRR stopped: $why" -ForegroundColor Red
        Exit-SRRVRR -Code $health.ExitCode -Reason "crash: $($health.Reason)"
    }
}

try {
    while ($listener.IsListening) {
        $pending = $listener.BeginGetContext($null, $null)
        # Wait for a request or the stop event, 50 ms at a time so Ctrl+C stays responsive.
        while ($true) {
            $woke = [System.Threading.WaitHandle]::WaitAny(@($pending.AsyncWaitHandle, $stopEvent), 50)
            if ($woke -eq 0) { break }
            if ($woke -eq 1) { Invoke-GracefulStop 'requested' }
            Show-Spinner
            if (([DateTime]::UtcNow - $watched).TotalSeconds -ge 1) { $watched = [DateTime]::UtcNow; Invoke-Watch }
        }
        Show-Spinner
        $ctx = $listener.EndGetContext($pending)
        # Addresses can change (a new DHCP lease), so the allowlist is rebuilt once a minute.
        if (([DateTime]::UtcNow - $identityRead).TotalSeconds -ge 60) {
            try { $webContext.Identity = Get-HostIdentity -ProxyNames $settings.AllowedHostNames } catch { }
            $identityRead = [DateTime]::UtcNow
        }
        Invoke-SrrRequest -ListenerContext $ctx -Context $webContext
        if (([DateTime]::UtcNow - $watched).TotalSeconds -ge 1) { $watched = [DateTime]::UtcNow; Invoke-Watch }   # busy pages too
    }
} finally {
    if ($spinner) { [Console]::WriteLine("`r  Stopped.                                "); try { [Console]::CursorVisible = $true } catch { } }
    # Ctrl+C ends the loop without passing through Exit-SRRVRR; it's a clean stop too (spec section 5).
    $ctrlC = -not $script:srrExiting
    if ($ctrlC) { Invoke-StopSavers }
    if ($dayLoad) { $l = $dayLoad; $dayLoad = $null; Remove-DayLoader $l }   # a loader still reading when the stop comes
    $listener.Stop()
    if ($netPerProcess) { [ProcessNetTrace]::Stop() }
    $worker.Stop()
    $runspace.Close()
    $slowWorker.Stop()
    $slowRunspace.Close()
    if ($ctrlC) { Exit-SRRVRR -Code 0 -Reason 'Ctrl+C' }
}
