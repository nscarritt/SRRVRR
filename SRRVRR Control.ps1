<#
.SYNOPSIS
    SRRVRR Control: a small window that starts, restarts and stops the SRRVRR in this folder.
.DESCRIPTION
    Shows what SRRVRR is doing (running, stopped, or another copy on the port), and has Start, Restart and Stop buttons.
    On a Workstation, Start first looks for a newer release on GitHub and installs it (the settings file, history and
    logs are never touched). The Server role is never updated here. It controls only the copy in its own folder.
    It asks for administrator once when it opens, because SRRVRR runs as administrator and only an administrator can
    stop it. Closing the window does not stop SRRVRR.
.PARAMETER NoElevate
    Do not ask for administrator (for tests).
#>
param([switch]$NoElevate)
$ErrorActionPreference = 'Stop'

$script:Root = $PSScriptRoot
$script:ModulePath = Join-Path $PSScriptRoot 'modules\ControlApp.psm1'

# The work of one button (or one status read), run in a background runspace so the window never freezes. It writes
# plain messages to the queue: log lines (with the time), progress, the final result, the status.
$script:WorkerText = @'
param($Action, $Folder, $ModulePath, $Queue)
$ErrorActionPreference = 'Stop'
try {
    Import-Module -Name $ModulePath
    $log = { param($line) $Queue.Enqueue(@{ Kind = 'log'; Text = ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $line) }) }.GetNewClosure()
    $progress = { param($percent) $Queue.Enqueue(@{ Kind = 'progress'; Value = [int]$percent }) }.GetNewClosure()
    $clock = { [DateTimeOffset]::Now }
    switch ($Action) {
        'start'   { $result = Invoke-SrrControlStart -Folder $Folder -Clock $clock -Log $log -Progress $progress }
        'restart' { $result = Invoke-SrrControlRestart -Folder $Folder -Clock $clock -Log $log -Progress $progress }
        'stop'    { $result = Invoke-SrrControlStop -Folder $Folder -Log $log -Progress $progress }
        'status'  { $result = $null }
        'update'  { $result = $null }
    }
    if ($Action -eq 'update') { $Queue.Enqueue(@{ Kind = 'update'; Tag = (Get-SrrControlUpdate -Folder $Folder) }) }
    else { $Queue.Enqueue(@{ Kind = 'status'; Status = (Get-SrrControlStatus -Folder $Folder) }) }
    if ($Action -in 'start', 'restart', 'stop') { $Queue.Enqueue(@{ Kind = 'done'; Action = $Action; Result = $result }) }
} catch {
    $Queue.Enqueue(@{ Kind = 'log'; Text = ('{0}  Failed: {1}' -f (Get-Date -Format 'HH:mm:ss'), $_.Exception.Message) })
    if ($Action -in 'start', 'restart', 'stop') { $Queue.Enqueue(@{ Kind = 'done'; Action = $Action; Result = 'failed' }) }
}
'@

function Test-Administrator {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Starts one background job. Returns an object to poll: IsCompleted, then Dispose.
function Start-ControlJob([string]$Action, [string]$Folder, $Queue) {
    $rs = [RunspaceFactory]::CreateRunspace()
    $rs.Open()
    $ps = [PowerShell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($script:WorkerText).AddArgument($Action).AddArgument($Folder).AddArgument($script:ModulePath).AddArgument($Queue)
    [pscustomobject]@{ PS = $ps; Runspace = $rs; Handle = $ps.BeginInvoke() }
}

function Stop-ControlJob($Job) {
    if (-not $Job) { return }
    try { $Job.PS.Dispose() } catch { $null = $_ }
    try { $Job.Runspace.Dispose() } catch { $null = $_ }
}

# Builds the window and wires it up. Returns the form (not shown).
function New-ControlWindow([string]$Folder) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
    # Handlers are closures, which can't see this script's functions, so they call these copies.
    $startJob = ${function:Start-ControlJob}; $stopJob = ${function:Stop-ControlJob}
    $ui = @{ Busy = $false; Job = $null; StatusJob = $null; Ticks = 0; UpdateJob = $null; UpdateWatch = $null }

    $form = New-Object Windows.Forms.Form
    $form.Text = 'SRRVRR Control'
    $form.StartPosition = 'CenterScreen'
    $form.ClientSize = New-Object Drawing.Size (640, 460)
    $form.MinimumSize = New-Object Drawing.Size (480, 360)
    $iconPath = Join-Path $Folder 'SRRVRR.ico'
    if (Test-Path -LiteralPath $iconPath) { try { $form.Icon = New-Object Drawing.Icon $iconPath } catch { $null = $_ } }

    $logBox = New-Object Windows.Forms.TextBox
    $logBox.Multiline = $true; $logBox.ReadOnly = $true; $logBox.ScrollBars = 'Vertical'; $logBox.WordWrap = $true
    $logBox.Dock = 'Fill'; $logBox.Font = New-Object Drawing.Font ('Consolas', 9); $logBox.BackColor = [Drawing.Color]::White

    $bar = New-Object Windows.Forms.ProgressBar
    $bar.Dock = 'Top'; $bar.Height = 18; $bar.Minimum = 0; $bar.Maximum = 100

    $buttons = New-Object Windows.Forms.FlowLayoutPanel
    $buttons.Dock = 'Top'; $buttons.Height = 48; $buttons.Padding = New-Object Windows.Forms.Padding (8, 8, 8, 4)
    $btn = @{}
    foreach ($name in 'Start', 'Restart', 'Stop') {
        $b = New-Object Windows.Forms.Button
        $b.Text = $name; $b.Width = 110; $b.Height = 32; $b.Tag = $name.ToLowerInvariant()
        $buttons.Controls.Add($b); $btn[$name] = $b
    }

    $note = New-Object Windows.Forms.Label
    $note.Dock = 'Top'; $note.Height = 22; $note.Padding = New-Object Windows.Forms.Padding (10, 0, 0, 0)
    $note.ForeColor = [Drawing.Color]::DarkGoldenrod; $note.Text = ''

    $status = New-Object Windows.Forms.Label
    $status.Dock = 'Top'; $status.Height = 40; $status.Padding = New-Object Windows.Forms.Padding (10, 8, 0, 0)
    $status.Font = New-Object Drawing.Font ('Segoe UI', 12, [Drawing.FontStyle]::Bold); $status.Text = 'Looking...'

    # Docking: the control added last is placed first, so this order puts the status line at the top.
    $form.Controls.Add($logBox); $form.Controls.Add($bar); $form.Controls.Add($buttons); $form.Controls.Add($note); $form.Controls.Add($status)

    $addLog = { param($text) $logBox.AppendText($text + [Environment]::NewLine) }.GetNewClosure()
    $setBusy = {
        param($busy)
        $ui.Busy = $busy
        foreach ($b in $btn.Values) { $b.Enabled = -not $busy }
        if (-not $busy) { $bar.Value = 0 }
    }.GetNewClosure()

    $showStatus = {
        param($s)
        $status.Text = $s.Text
        $status.ForeColor = switch ($s.State) { 'running' { [Drawing.Color]::DarkGreen } 'other' { [Drawing.Color]::DarkOrange } default { [Drawing.Color]::DimGray } }
    }.GetNewClosure()

    $runAction = {
        param($action)
        if ($ui.Busy) { return }
        & $setBusy $true
        $bar.Value = 0
        & $addLog ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), "--- $action ---")
        $ui.Job = & $startJob $action $Folder $queue
    }.GetNewClosure()
    foreach ($b in $btn.Values) { $b.Add_Click({ param($sender, $e) try { & $runAction $sender.Tag } catch { & $addLog ('Failed: ' + $_.Exception.Message); & $setBusy $false } }.GetNewClosure()) }

    $timer = New-Object Windows.Forms.Timer
    $timer.Interval = 100
    $timer.Add_Tick({
      # An error here must never reach Windows Forms (it would show a crash dialog): it goes to the log instead.
      try {
        $item = $null
        while ($queue.TryDequeue([ref]$item)) {
            switch ($item.Kind) {
                'log'      { & $addLog $item.Text }
                'progress' { $bar.Value = [Math]::Max(0, [Math]::Min(100, $item.Value)) }
                'status'   { & $showStatus $item.Status }
                'update'   { $note.Text = if ($item.Tag) { 'Update available: ' + $item.Tag + ' (Start installs it)' } else { '' } }
                'done'     {
                    & $addLog ('{0}  Result: {1}' -f (Get-Date -Format 'HH:mm:ss'), $item.Result); $bar.Value = 100
                    # Start may have installed the release the note offered: clear it and check again as soon as the window is idle
                    # (also replacing a check that was already running during the install and answered for the old version).
                    if ($item.Action -in 'start', 'restart') { $note.Text = ''; $ui.UpdateWatch = $null }
                }
            }
            $item = $null
        }
        # A finished action job frees the buttons (also when it died without reporting).
        if ($ui.Job -and $ui.Job.Handle.IsCompleted) {
            try { [void]$ui.Job.PS.EndInvoke($ui.Job.Handle) } catch { & $addLog ('Failed: ' + $_.Exception.Message) }
            & $stopJob $ui.Job; $ui.Job = $null
            & $setBusy $false
        }
        foreach ($slot in 'StatusJob', 'UpdateJob') {
            if ($ui[$slot] -and $ui[$slot].Handle.IsCompleted) { & $stopJob $ui[$slot]; $ui[$slot] = $null }
        }
        # Idle: the status every 3 seconds, the release check when opened and every 30 minutes.
        $ui.Ticks++
        if (-not $ui.Busy -and -not $ui.StatusJob -and $ui.Ticks % 30 -eq 1) { $ui.StatusJob = & $startJob 'status' $Folder $queue }
        if (-not $ui.Busy -and -not $ui.UpdateJob -and (-not $ui.UpdateWatch -or $ui.UpdateWatch.Elapsed.TotalMinutes -ge 30)) {
            $ui.UpdateWatch = [Diagnostics.Stopwatch]::StartNew()
            $ui.UpdateJob = & $startJob 'update' $Folder $queue
        }
      } catch { try { & $addLog ('Failed: ' + $_.Exception.Message) } catch { $null = $_ } }
    }.GetNewClosure())

    $form.Add_FormClosing({
        param($sender, $e)
        if ($ui.Busy) {
            $e.Cancel = $true
            [void][Windows.Forms.MessageBox]::Show('An action is still running. Wait for it to finish (it may be installing an update).', 'SRRVRR Control')
        }
    }.GetNewClosure())
    # A job still running (a status read, or a GitHub check of up to 15 s) is asked to stop without waiting for it,
    # so the window closes at once; the process ends right after.
    $form.Add_FormClosed({
        $timer.Stop(); $timer.Dispose()
        foreach ($j in @($ui.StatusJob, $ui.UpdateJob, $ui.Job)) {
            if (-not $j) { continue }
            if ($j.Handle.IsCompleted) { & $stopJob $j } else { try { [void]$j.PS.BeginStop($null, $null) } catch { $null = $_ } }
        }
    }.GetNewClosure())
    $form.Add_Shown({ & $addLog ('{0}  SRRVRR Control for {1}' -f (Get-Date -Format 'HH:mm:ss'), $Folder); $timer.Start() }.GetNewClosure())
    $form
}

# Dot-sourced (by a check that builds the window without showing it): stop here, the functions are defined.
if ($MyInvocation.InvocationName -eq '.') { return }

# --- Administrator -------------------------------------------------------------
if (-not $NoElevate -and -not (Test-Administrator)) {
    # An administrator window does not see mapped drive letters, so a mapped path becomes its network path.
    $self = $PSCommandPath
    $drive = Get-PSDrive -Name $self.Substring(0, 1) -ErrorAction SilentlyContinue
    if ($drive -and $drive.DisplayRoot) { $self = $drive.DisplayRoot + $self.Substring(2) }
    try {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -WindowStyle Hidden -ErrorAction Stop `
            -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $self)
    } catch {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show('SRRVRR Control needs administrator to start and stop SRRVRR. Open it again and choose Yes.', 'SRRVRR Control')
    }
    return
}

$form = New-ControlWindow -Folder $script:Root
[void]$form.ShowDialog()
