# The Workstation role (docs/specs/2026-11-26-srrvrr-workstation-design.md): the role plan and host name, video
# memory and GPU detail, memory detail and top programs, the AI server. Pure functions: no clock, counter, process,
# file or network calls; callers pass readings, readers and times in. The one exception is Read-LocalHttp (region
# 93), the only network call, which is fixed to GET on 127.0.0.1. One region per story
# (docs/plans/2026-11-26-srrvrr-v0.10.0-implementation-plan.md, Shared interfaces): change only your own.
# Every function is exported (no Export-ModuleMember), so the regions never share a line.
# v1.4.0 adds regions 140 to 143 (the Game card, FPS, what holds a game back, the AI alert during a game): each is one
# story of docs/plans/2026-12-15-srrvrr-v1.4.0-implementation-plan.md, and changes only its own region.
Set-StrictMode -Version 2

#region 90 Roles and the host name (#90)
# What runs for a role (validated before this is called; any case).
function Get-RolePlan {
    param([string]$Role)
    if ($Role -eq 'Workstation') {
        return @{ Role = 'workstation'; Processes = $false; Tracer = $false; Workstation = $true
                  HistoryLines = [string[]]@('cpu', 'mem', 'gpu', 'rx', 'tx', 'vram', 'vramShared') }
    }
    @{ Role = 'server'; Processes = $true; Tracer = $true; Workstation = $false
       HistoryLines = [string[]]@('cpu', 'mem', 'gpu', 'rx', 'tx') }
}

# The name on the page: the setting, else the computer name on a Workstation, else SRRVRR.
function Resolve-DisplayName {
    param([string]$Setting, [string]$Role, [string]$ComputerName)
    if ($Setting) { return [string]$Setting }
    if ($Role -eq 'workstation' -and $ComputerName) { return [string]$ComputerName }
    'SRRVRR'
}

# The startup lines for a plan, printed with Write-Status and logged.
function Format-RoleLines {
    param([hashtable]$Plan)
    if ($Plan.Workstation) {
        return [string[]]@('Role: Workstation. Off: Processes. On: video memory, top programs, AI server',
                           'Not used on a workstation: Processes, ValheimPort')
    }
    [string[]]@('Role: Server')
}
#endregion 90

#region 91 Video memory and GPU detail (#91)
# The nvidia-smi query for the detail fields. Returns the two arguments (the comma binds tighter than +, so the
# first is built in parentheses).
function Get-SmiArguments {
    param([Parameter(Mandatory)][ValidateSet('clocks_event_reasons', 'clocks_throttle_reasons')][string]$Prefix)
    $query = '--query-gpu=name,temperature.gpu,power.draw,power.limit,clocks.sm,clocks.max.sm,fan.speed,pstate,' +
        "$Prefix.sw_power_cap,$Prefix.hw_slowdown,$Prefix.sw_thermal_slowdown,$Prefix.hw_thermal_slowdown,$Prefix.hw_power_brake_slowdown," +
        'utilization.memory'   # #177: how busy the video memory is, last so the reasons keep their places
    [string[]]@($query, '--format=csv,noheader,nounits')
}

# Which field-name prefix this driver knows. Each query is @{ Lines = [string[]]; ExitCode = [int] } or $null.
function Select-SmiPrefix {
    param([hashtable]$Event, [hashtable]$Throttle)
    if ($null -eq $Event) { return 'none' }
    if ($Event.ExitCode -eq 0) { return 'clocks_event_reasons' }
    $unknown = $false
    foreach ($l in @($Event.Lines)) { if ("$l" -match 'is not a valid field to query') { $unknown = $true } }
    if ($unknown -and $null -ne $Throttle -and $Throttle.ExitCode -eq 0) { return 'clocks_throttle_reasons' }
    'none'
}

# One bounded nvidia-smi run for the startup probe: stdout and stderr merged into Lines, plus the exit code. A driver
# that never answers can't hold startup up: after TimeoutMs the process (and anything it started) is killed and the
# result says TimedOut. A run that can't start at all gives $null.
function Invoke-SmiProbe {
    param([Parameter(Mandatory)][string]$SmiPath, [Parameter(Mandatory)][string[]]$Arguments, [int]$TimeoutMs = 10000)
    $p = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $SmiPath
        $psi.Arguments = (@($Arguments | ForEach-Object { '"' + $_ + '"' }) -join ' ')
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit([Math]::Max(1, $TimeoutMs))) {
            try { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null } catch { $null = $_ }
            try { $p.Kill() } catch { $null = $_ }
            return @{ Lines = [string[]]@(); ExitCode = -1; TimedOut = $true }
        }
        $p.WaitForExit()   # lets the output readers finish
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($text in @($outTask.Result, $errTask.Result)) {
            foreach ($l in ($text -split "`r?`n")) { if ($l.Trim()) { $lines.Add($l) } }
        }
        @{ Lines = [string[]]$lines.ToArray(); ExitCode = [int]$p.ExitCode; TimedOut = $false }
    } catch { $null } finally { if ($p) { $p.Dispose() } }
}

# One nvidia-smi line's number, or $null for [N/A], empty, Not Supported or anything not a number.
function ConvertTo-SmiNumber {
    param([string[]]$Fields, [int]$Index)
    if ($Index -ge $Fields.Count) { return $null }
    $d = 0.0
    if ([double]::TryParse($Fields[$Index], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    $null
}

# The reading for the named card (or the only line); $null when there is no such line or it isn't a reading.
function ConvertFrom-SmiDetail {
    param([string[]]$Lines, [string]$GpuName)
    $rows = @()
    foreach ($l in @($Lines)) { if ($l -and $l.Trim()) { $rows += , @($l -split ',' | ForEach-Object { $_.Trim() }) } }
    $pick = $null
    foreach ($r in $rows) { if ($r[0] -eq $GpuName) { $pick = $r; break } }
    if (-not $pick -and $rows.Count -eq 1) { $pick = $rows[0] }
    if (-not $pick -or $pick.Count -lt 8) { return $null }
    $f = [string[]]$pick
    $int = { param($i) $v = ConvertTo-SmiNumber -Fields $f -Index $i; if ($null -eq $v) { $null } else { [int]$v } }
    $state = ''
    if ($f[7] -match '^P\d+$') { $state = $f[7] }
    $active = { param($i) ($i -lt $f.Count) -and ($f[$i] -eq 'Active') }
    $limits = New-Object System.Collections.Generic.List[string]
    if ((& $active 8) -or (& $active 12)) { $limits.Add('power') }
    if ((& $active 10) -or (& $active 11)) { $limits.Add('thermal') }
    if (& $active 9) { $limits.Add('slowed') }
    # The memory busy percent (#177), only from a full line (all five reasons, then it) and only 0 to 100.
    $busy = if ($f.Count -ge 14) { & $int 13 } else { $null }
    if ($null -ne $busy -and ($busy -lt 0 -or $busy -gt 100)) { $busy = $null }
    @{ gpuTemp = (& $int 1); gpuPower = (& $int 2); gpuPowerLimit = (& $int 3); gpuClock = (& $int 4); gpuClockMax = (& $int 5)
       gpuFan = (& $int 6); gpuPState = $(if ($state) { $state } else { $null }); gpuLimits = [string[]]$limits.ToArray(); gpuMemBusy = $busy }
}

# The card's full video memory, asked once at startup. Windows' DedicatedVideoMemory leaves out a slice the driver
# keeps (23.6 of 24 GB on an RTX 4090), so on NVIDIA the Video memory total is nvidia-smi's, the figure Task Manager
# and nvidia-smi show (UAT 2026-11-28, F2).
function Get-SmiMemoryArguments {
    [string[]]@('--query-gpu=name,memory.total', '--format=csv,noheader,nounits')
}

# Bytes for the named card (or the only line) from "name, MiB" lines; $null when there is no such card or no number.
function ConvertFrom-SmiMemoryTotal {
    param([string[]]$Lines, [string]$GpuName)
    $rows = @()
    foreach ($l in @($Lines)) { if ($l -and $l.Trim()) { $rows += , @($l -split ',' | ForEach-Object { $_.Trim() }) } }
    $pick = $null
    foreach ($r in $rows) { if ($r[0] -eq $GpuName) { $pick = $r; break } }
    if (-not $pick -and $rows.Count -eq 1) { $pick = $rows[0] }
    if (-not $pick -or $pick.Count -lt 2) { return $null }
    $mib = ConvertTo-SmiNumber -Fields ([string[]]$pick) -Index 1
    if ($null -eq $mib -or $mib -le 0) { return $null }
    [double]$mib * 1MB
}

# Writes a reading into the shared state, or clears all nine detail keys when there is no reading (no card line,
# or nvidia-smi failed): a stale Hot or Power limit badge must not outlive the reading it came from.
function Set-GpuDetail {
    param([hashtable]$State, [AllowNull()][hashtable]$Detail)
    if ($Detail) { foreach ($k in $Detail.Keys) { $State[$k] = $Detail[$k] }; return }
    foreach ($k in 'gpuTemp', 'gpuPower', 'gpuPowerLimit', 'gpuClock', 'gpuClockMax', 'gpuFan', 'gpuPState', 'gpuLimits', 'gpuMemBusy') { $State[$k] = $null }
}

# Events from two detection readings (SRRVRR.ps1 adds each with Add-SrrEvent). The spill: gpuSpill changing; the AI
# server: Get-AiWatchEvents (region 93); a game starting or ending: Get-GameEvents (region 140).
function Get-WorkstationEvents {
    param([object]$Old, [object]$New)
    $out = New-Object System.Collections.Generic.List[hashtable]
    if ($null -eq $Old -or $null -eq $New) { return }
    if ($Old.ContainsKey('gpuSpill') -and $New.ContainsKey('gpuSpill') -and $Old.gpuSpill -ne $New.gpuSpill) {
        if ($New.gpuSpill) {
            $mem = if ($New.ContainsKey('gpuMem')) { [double]$New.gpuMem } else { 0.0 }
            $shared = if ($New.ContainsKey('gpuShared')) { [double]$New.gpuShared } else { 0.0 }
            $out.Add(@{ Type = 'vram-spill'; Key = 'vram-spill'
                        Data = @{ dedicatedGb = [math]::Round($mem / 1GB, 1); sharedGb = [math]::Round($shared / 1GB, 1) } })
        } else {
            $out.Add(@{ Type = 'vram-spill-ended'; Key = 'vram-spill-ended'; Data = @{} })
        }
    }
    foreach ($e in @(Get-AiWatchEvents -Old $Old -New $New)) { $out.Add($e) }
    foreach ($e in @(Get-GameEvents -Old $Old -New $New)) { $out.Add($e) }   # game-start and game-stop (region 140)
    $out.ToArray()
}
#endregion 91

#region 92 Memory detail and top programs (#92)
# Memory detail, the WSL VM and the top programs. Every reading comes through the $Readers the context holds, so
# nothing here reads the machine itself. Snapshots are shaped like PerformanceCounterCategory.ReadCategory():
# category -> counter -> instance -> object with .Sample, .RawValue and .InstanceName (the real collections have
# .Contains, not .ContainsKey, and lower-case keys).

# The value of one counter of a single-instance category (Memory), or $null.
function Get-SingleRaw {
    param($Snapshot, [string]$Category, [string]$Counter)
    if (-not $Snapshot -or -not $Snapshot.Contains($Category)) { return $null }
    $c = $Snapshot[$Category]
    if (-not $c.Contains($Counter)) { return $null }
    foreach ($inst in $c[$Counter].Values) { return $inst }   # the first (only) instance
    $null
}

# Commit and its limit are the current raw values (CounterSample.Calculate goes through a float and loses bytes); paging
# in is Pages Input/sec times the page size, or $null with no previous reading.
function Get-MemoryDetail {
    param($Previous, $Current, [int]$PageSize = 4096)
    $commit = Get-SingleRaw $Current 'Memory' 'Committed Bytes'
    $limit = Get-SingleRaw $Current 'Memory' 'Commit Limit'
    if ($null -eq $commit -or $null -eq $limit) { throw 'the Memory counters have no Committed Bytes or Commit Limit' }
    $pageIn = $null
    $now = Get-SingleRaw $Current 'Memory' 'Pages Input/sec'
    $old = Get-SingleRaw $Previous 'Memory' 'Pages Input/sec'
    if ($now -and $old) {
        $rate = [Diagnostics.CounterSample]::Calculate($old.Sample, $now.Sample)
        $pageIn = [long][math]::Round($rate * $PageSize)
    }
    @{ memCommit = [long]$commit.RawValue; memCommitLimit = [long]$limit.RawValue; memPageIn = $pageIn }
}

# The WSL VM's memory cap: memory= under [wsl2] (a number with KB, MB, GB or TB, or bytes with no unit), else half of
# RAM. # and ; start a comment, on a line of its own or after a value.
function ConvertFrom-WslConfig {
    param([string]$Text, [double]$TotalRam)
    $default = @{ Cap = [double]($TotalRam / 2); Source = 'default' }
    if (-not $Text) { return $default }
    $inWsl2 = $false
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = ($raw -replace '[#;].*$', '').Trim()
        if ($line -match '^\[(.*)\]$') { $inWsl2 = ($Matches[1].Trim() -ieq 'wsl2'); continue }
        if (-not $inWsl2) { continue }
        if ($line -match '^memory\s*=\s*(.*)$') {
            if ($Matches[1].Trim() -match '^(\d+(?:\.\d+)?)\s*(KB|MB|GB|TB)?$') {
                $n = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture)
                $suffix = if ($Matches.Contains(2)) { $Matches[2].ToUpperInvariant() } else { '' }   # no unit: bytes
                $unit = switch ($suffix) { 'KB' { 1KB } 'MB' { 1MB } 'GB' { 1GB } 'TB' { 1TB } default { 1 } }
                if ($n * $unit -gt 0) { return @{ Cap = [double]($n * $unit); Source = 'config' } }
            }
            return $default
        }
    }
    $default
}

# The WSL VM (the vmmemWSL process): running or not, its working set, and the cap.
function Get-WslReading {
    param([object]$Process, [hashtable]$Cap)
    $mem = $null
    $running = $null -ne $Process
    if ($running) {
        try {
            $ws = $Process.WorkingSet64
            if ($null -ne $ws) { $mem = [long]$ws }   # a property that throws reads as $null, and [long]$null is 0
        } catch { $mem = $null }
    }
    @{ running = $running; mem = $mem
       cap = $(if ($Cap) { $Cap.Cap } else { $null }); capSource = $(if ($Cap) { $Cap.Source } else { $null }) }
}

# Programs (processes grouped by name), the top $Count by video memory and by RAM, at most $MaxRows rows. A program's
# CPU adds up only the processes (by id) that are in both readings, and is $null with none.
function Get-TopPrograms {
    # ElapsedSeconds is part of the plan's shared interface and the tests pass it; the CPU maths doesn't read it
    # (CounterSample.Calculate uses the two samples' own timestamps, which is exact).
    param($Previous, $Current, [double]$ElapsedSeconds, [int]$Cores, [string]$GpuLuid, [int]$Count = 5, [int]$MaxRows = 8)
    if (-not $Current -or -not $Current.Contains('Process')) { return }
    $proc = $Current['Process']
    if (-not $proc.Contains('ID Process') -or -not $proc.Contains('Working Set - Private')) { return }
    $oldProc = if ($Previous -and $Previous.Contains('Process')) { $Previous['Process'] } else { $null }
    # The previous reading's % Processor Time sample, per process id. Windows renumbers instances (chrome#5 becomes
    # chrome#4 when chrome#4 exits), so the instance name can't pair the readings; the id can.
    $oldCpu = @{}
    if ($oldProc -and $Cores -gt 0 -and $oldProc.Contains('ID Process') -and $oldProc.Contains('% Processor Time')) {
        foreach ($k in @($oldProc['ID Process'].Keys)) {
            if ($oldProc['% Processor Time'].Contains($k)) { $oldCpu[[int]$oldProc['ID Process'][$k].RawValue] = $oldProc['% Processor Time'][$k].Sample }
        }
    }
    # Video memory on the chosen card, per process id.
    $vramOf = @{}
    if ($Current.Contains('GPU Process Memory') -and $Current['GPU Process Memory'].Contains('Dedicated Usage')) {
        $ded = $Current['GPU Process Memory']['Dedicated Usage']
        foreach ($k in $ded.Keys) {
            if ($k -notmatch '^pid_(\d+)_luid_(\w+?_\w+?)_phys_\d+') { continue }
            if ($GpuLuid -and $Matches[2] -ne $GpuLuid) { continue }
            $id = [int]$Matches[1]
            if (-not $vramOf.Contains($id)) { $vramOf[$id] = [long]0 }
            $vramOf[$id] += [long]$ded[$k].RawValue
        }
    }
    $programs = @{}
    foreach ($inst in @($proc['ID Process'].Keys)) {
        if ($inst -eq '_Total' -or $inst -eq 'Idle') { continue }
        $name = ([string]$proc['ID Process'][$inst].InstanceName) -replace '#\d+$', ''   # the real collection's keys are lower-case; InstanceName keeps the case
        if ($name -eq 'vmmemWSL') { $name = 'WSL VM' }
        if (-not $programs.Contains($name)) { $programs[$name] = @{ name = $name; count = 0; vram = [long]0; mem = [long]0; cpu = $null } }
        $p = $programs[$name]
        $id = [int]$proc['ID Process'][$inst].RawValue
        $p.count++
        if ($proc['Working Set - Private'].Contains($inst)) { $p.mem += [long]$proc['Working Set - Private'][$inst].RawValue }
        if ($vramOf.Contains($id)) { $p.vram += $vramOf[$id] }
        # CPU: the same process (by id) in both readings, whatever instance number Windows gave it in each.
        if ($oldCpu.Contains($id) -and $proc.Contains('% Processor Time') -and $proc['% Processor Time'].Contains($inst)) {
            try {
                $v = [Diagnostics.CounterSample]::Calculate($oldCpu[$id], $proc['% Processor Time'][$inst].Sample) / $Cores
                if ($v -ge 0 -and -not [double]::IsNaN($v)) { $p.cpu = [double]$p.cpu + $v }
            } catch { $null = $_ }   # not comparable: no number from this process
        }
    }
    $all = @($programs.Values)
    foreach ($p in $all) { if ($null -ne $p.cpu) { $p.cpu = [math]::Round($p.cpu, 1) } }
    $byVram = @($all | Where-Object { $_.vram -gt 0 } | Sort-Object -Property @{ Expression = { $_.vram }; Descending = $true }, @{ Expression = { $_.mem }; Descending = $true } | Select-Object -First $Count)
    $byMem = @($all | Sort-Object -Property @{ Expression = { $_.mem }; Descending = $true } | Select-Object -First $Count)
    $chosen = @{}
    foreach ($p in $byVram + $byMem) { $chosen[$p.name] = $p }
    $rows = @($chosen.Values | Sort-Object -Property @{ Expression = { $_.vram }; Descending = $true }, @{ Expression = { $_.mem }; Descending = $true } | Select-Object -First $MaxRows)
    foreach ($r in $rows) { $r }
}

# The slow sampler's memory, keeping what it needs from one pass to the next, with the AI server watch (#93).
# ErrorLog is an optional queue ([Collections.Concurrent.ConcurrentQueue[string]]) for the full text of an error, which
# the page must not see: /stats gets a fixed label (see Invoke-WorkstationTick), and SRRVRR.ps1 writes the queue to the log.
function New-WorkstationContext {
    param([object[]]$ComfyEntries = @(), [string]$GpuLuid, [int]$Cores, [double]$TotalRam, [int]$PageSize = 4096,
          [hashtable]$Readers, [int]$WslConfigEveryMs = 60000, [object]$ErrorLog = $null, [hashtable]$GameLink = $null)
    @{ ComfyEntries = $ComfyEntries; GpuLuid = $GpuLuid; Cores = $Cores; TotalRam = $TotalRam; PageSize = $PageSize
       Readers = $Readers; WslConfigEveryMs = $WslConfigEveryMs; ErrorLog = $ErrorLog
       Previous = $null; PreviousMs = $null; WslCap = $null; WslCapReadMs = $null; Ai = (New-AiWatch -Entries $ComfyEntries)
       OwnError = $null; LastDetail = $null
       GameWatch = (New-GameWatch); HeldBack = @{}; GameLink = $GameLink }   # the Game card (region 140): HeldBack is appId -> New-HeldBackWatch
}

# One slow-sampler pass: each part in its own try/catch, so one failing leaves the others running. A part that fails
# clears only its own fields (memory: memCommit, memCommitLimit, memPageIn; top programs: top). workstationError holds
# short fixed labels, never the exception text (it can carry a user's path); the full text goes to Context.ErrorLog once
# per distinct error. The pass clears workstationError only if it holds what this pass set last, so an error set
# elsewhere (the module failing to load) stays until its owner clears it.
function Invoke-WorkstationTick {
    param([hashtable]$State, [hashtable]$Context, [long]$NowMs, [long]$NowEpochMs = -1)
    $readers = $Context.Readers
    $labels = New-Object 'System.Collections.Generic.List[string]'
    $details = New-Object 'System.Collections.Generic.List[string]'
    $snap = $null
    $readFailed = $false

    try { $snap = & $readers.Counters } catch { $readFailed = $true; $details.Add("counters: $($_.Exception.Message)") }

    try {   # memory: commit and paging
        if ($readFailed) { throw 'the counter read failed' }
        $d = Get-MemoryDetail -Previous $Context.Previous -Current $snap -PageSize $Context.PageSize
        $State.memCommit = $d.memCommit; $State.memCommitLimit = $d.memCommitLimit; $State.memPageIn = $d.memPageIn
    } catch {
        $State.memCommit = $null; $State.memCommitLimit = $null; $State.memPageIn = $null
        $labels.Add('memory counters unavailable')
        if (-not $readFailed) { $details.Add("memory: $($_.Exception.Message)") }
    }

    try {   # wsl: the VM now, and .wslconfig when it is due
        $due = $null -eq $Context.WslCapReadMs -or $NowMs -lt $Context.WslCapReadMs -or ($NowMs - $Context.WslCapReadMs) -ge $Context.WslConfigEveryMs
        if ($due) {
            $Context.WslCapReadMs = $NowMs
            $Context.WslCap = ConvertFrom-WslConfig -Text (& $readers.WslConfig) -TotalRam $Context.TotalRam
        }
        $State.wsl = Get-WslReading -Process (& $readers.WslProcess) -Cap $Context.WslCap
    } catch { $labels.Add('WSL settings unreadable'); $details.Add("wsl: $($_.Exception.Message)") }

    try {   # top programs: from the same reading
        if ($readFailed) { throw 'the counter read failed' }
        $elapsed = if ($null -ne $Context.PreviousMs) { ($NowMs - $Context.PreviousMs) / 1000.0 } else { 0.0 }
        $State.top = @(Get-TopPrograms -Previous $Context.Previous -Current $snap -ElapsedSeconds $elapsed -Cores $Context.Cores -GpuLuid $Context.GpuLuid)
    } catch {
        $State.top = @()
        $labels.Add('process list unavailable')
        if (-not $readFailed) { $details.Add("top programs: $($_.Exception.Message)") }
    }

    try {   # the game, when Steam marks one running (region 140): its slow numbers and the badge
        if ($Context.GameLink) { Update-WorkstationGames -State $State -Context $Context -Snapshot $snap -NowMs $NowMs -Labels $labels -Details $details }
    } catch {
        # A failed pass writes nothing, so the old rows would keep a closed game on the page (and game-stop never fire)
        # for as long as the failure lasts. Deliberate choice: show no game until a pass succeeds. The text of the error
        # is not logged, because it can hold a game's install folder.
        try { $Context.GameLink.Ok = $false; $Context.GameLink.Games = @() } catch { $null = $_ }
        $labels.Add('game readings unavailable'); $details.Add('game readings unavailable')
    }

    if (@($Context.ComfyEntries).Count -gt 0) {
        try {   # ai server: each entry's replies, after the wsl part so the VM state is this pass's
            Update-WorkstationAi -State $State -Context $Context -NowMs $NowMs -NowEpochMs $NowEpochMs
        } catch { $labels.Add('AI server readings unavailable'); $details.Add("ai server: $($_.Exception.Message)") }
    }

    # Each part's next comparison is with this reading, whichever other part failed.
    if (-not $readFailed -and $snap) { $Context.Previous = $snap; $Context.PreviousMs = $NowMs }

    if ($labels.Count) {
        $label = $labels -join '; '
        $State.workstationError = $label
        $Context.OwnError = $label
        $detail = $details -join '; '
        if ($detail -ne $Context.LastDetail -and $Context.ErrorLog) { try { $Context.ErrorLog.Enqueue($detail) } catch { $null = $_ } }
        $Context.LastDetail = $detail
    } else {
        if ($null -ne $Context.OwnError -and $State['workstationError'] -ceq $Context.OwnError) { $State.workstationError = $null }
        $Context.OwnError = $null; $Context.LastDetail = $null
    }
}
#endregion 92

#region 93 The AI server (#93)
# The AI server (spec section 6; plan, region 93). Every reading of ComfyUI goes through Read-LocalHttp: two GETs
# (/system_stats and /prompt) on 127.0.0.1, nothing else. Everything below it is pure.

# The one network call in this module. Port and Path are validated before the body runs, so no other host, port
# range or path can be asked for. Replies are capped at MaxBytes, counted as they are read (a reply may have no
# Content-Length). TimeoutMs is one deadline for the whole request (connect, headers and body), so a server that
# trickles its reply cannot hold the caller longer. Never throws: a refusal, a timeout, a status other than 200
# or a reply that is too large is Ok = $false with the reason in Error.
function Read-LocalHttp {
    param([ValidateRange(1024, 65535)][int]$Port, [ValidateSet('/system_stats', '/prompt')][string]$Path,
          [int]$TimeoutMs = 2000, [int]$MaxBytes = 262144)
    $result = @{ Ok = $false; Status = 0; Body = ''; Error = '' }
    $response = $null
    $timer = [Diagnostics.Stopwatch]::StartNew()
    try {
        $request = [Net.HttpWebRequest]::Create('http://127.0.0.1:' + $Port + $Path)
        $request.Method = 'GET'
        $request.Timeout = $TimeoutMs
        $request.ReadWriteTimeout = $TimeoutMs
        $request.Proxy = $null
        $request.AllowAutoRedirect = $false
        $request.KeepAlive = $false
        try {
            $response = $request.GetResponse()
        } catch [Net.WebException] {
            # A 4xx or 5xx arrives as an exception that still carries the reply.
            if ($_.Exception.Response) {
                $result.Status = [int]$_.Exception.Response.StatusCode
                $_.Exception.Response.Close()
                $result.Error = "HTTP $($result.Status)"
            } else {
                $result.Error = $_.Exception.Message
            }
            return $result
        }
        $result.Status = [int]$response.StatusCode
        if ($result.Status -ne 200) { $result.Error = "HTTP $($result.Status)"; return $result }
        $stream = $response.GetResponseStream()
        $held = New-Object IO.MemoryStream
        $buffer = New-Object byte[] 8192
        $limit = [long]$MaxBytes + 1
        while ($held.Length -lt $limit) {
            # Each Read may wait only for what is left of the one deadline.
            $left = $TimeoutMs - [int]$timer.ElapsedMilliseconds
            if ($left -le 0) { $result.Error = 'reply too slow'; return $result }
            $stream.ReadTimeout = $left
            $want = [int][Math]::Min([long]$buffer.Length, $limit - $held.Length)
            try { $got = $stream.Read($buffer, 0, $want) }
            catch [IO.IOException] { $result.Error = 'reply too slow'; return $result }
            if ($got -le 0) { break }
            $held.Write($buffer, 0, $got)
        }
        if ($held.Length -gt $MaxBytes) { $result.Error = 'reply too large'; return $result }
        $result.Body = [Text.Encoding]::UTF8.GetString($held.ToArray())
        $result.Ok = $true
        $result
    } catch {
        $result.Ok = $false
        $result.Body = ''
        $result.Error = $_.Exception.Message
        $result
    } finally {
        if ($response) { $response.Close() }
    }
}

# A member of a parsed JSON object, or $null (strict mode safe).
function Get-ComfyMember {
    param($Object, [string]$Name)
    if ($Object -is [pscustomobject]) {
        $p = $Object.PSObject.Properties[$Name]
        if ($p) { return $p.Value }
    }
    $null
}

# A whole number of zero or more as a [long], else $null (strings, fractions, negatives and booleans are not numbers).
function ConvertTo-ComfyCount {
    param($Value)
    if ($Value -is [int] -or $Value -is [long]) {
        if ($Value -ge 0) { return [long]$Value }
        return $null
    }
    if ($Value -is [double] -or $Value -is [decimal]) {
        if ($Value -ge 0 -and $Value -lt 9e15 -and $Value -eq [Math]::Floor($Value)) { return [long]$Value }
    }
    $null
}

# The kept fields of /system_stats and nothing else: the ComfyUI version, and for the first device the card's total
# and free video memory (as ComfyUI sees them), what its PyTorch holds (torch_vram_total) and what is free of that.
# $null for anything that isn't that shape. Everything else in the reply (argv, paths, library versions) is dropped.
function ConvertFrom-ComfyStats {
    param([string]$Body)
    if ([string]::IsNullOrWhiteSpace($Body)) { return $null }
    try {
        $json = ConvertFrom-Json -InputObject $Body -ErrorAction Stop
        $version = Get-ComfyMember (Get-ComfyMember $json 'system') 'comfyui_version'
        if ($version -isnot [string] -or $version -cnotmatch '^[A-Za-z0-9._+-]{1,32}\z') { return $null }
        $devices = @(Get-ComfyMember $json 'devices')
        if ($devices.Count -lt 1) { return $null }
        $card = $devices[0]
        $total = ConvertTo-ComfyCount (Get-ComfyMember $card 'vram_total')
        $free = ConvertTo-ComfyCount (Get-ComfyMember $card 'vram_free')
        $holds = ConvertTo-ComfyCount (Get-ComfyMember $card 'torch_vram_total')
        $torchFree = ConvertTo-ComfyCount (Get-ComfyMember $card 'torch_vram_free')
        if ($null -eq $total -or $null -eq $free -or $null -eq $holds -or $null -eq $torchFree) { return $null }
        @{ version = $version; vramTotal = $total; vramFree = $free; holds = $holds; torchFree = $torchFree }
    } catch { $null }
}

# The queue count (running and waiting) from /prompt's exec_info.queue_remaining, or $null.
function ConvertFrom-ComfyQueue {
    param([string]$Body)
    if ([string]::IsNullOrWhiteSpace($Body)) { return $null }
    try {
        $json = ConvertFrom-Json -InputObject $Body -ErrorAction Stop
        $n = ConvertTo-ComfyCount (Get-ComfyMember (Get-ComfyMember $json 'exec_info') 'queue_remaining')
        if ($null -eq $n -or $n -gt [int]::MaxValue) { return $null }
        [int]$n
    } catch { $null }
}

# One state record per configured entry, by name.
function New-AiWatch {
    param([object[]]$Entries = @())
    $watch = @{}
    foreach ($e in $Entries) {
        $watch[[string]$e.Name] = @{ State = 'off'; Misses = 0; AnsweredThisVm = $false; AnsweredWithVm = $false
                                     WorkingSinceMs = $null; LastDoneTs = $null; LastDoneSec = $null; LastRow = $null; VmWas = $null }
    }
    $watch
}

# The page's row for one entry. Readings are $null when there is none (off, starting, not answering, unknown).
function New-AiRow {
    param([hashtable]$W, [string]$Name, [string]$State, $Queue = $null, $WorkingSec = $null, $Stats = $null)
    @{ name = $Name; state = $State; queue = $Queue; workingSec = $WorkingSec
       holds = $(if ($Stats) { $Stats.holds } else { $null })
       vramTotal = $(if ($Stats) { $Stats.vramTotal } else { $null })
       vramFree = $(if ($Stats) { $Stats.vramFree } else { $null })
       version = $(if ($Stats) { $Stats.version } else { $null })
       lastDoneTs = $W.LastDoneTs; lastDoneSec = $W.LastDoneSec }
}

# The ports something listens on that 127.0.0.1 reaches (a listener on 127.0.0.1, any IPv4 address or any IPv6
# address), as a hashtable keyed by port. One call per pass; a read that fails gives $null (can't tell).
function Get-LocalListenPorts {
    try {
        $ports = @{}
        foreach ($ep in [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()) {
            $a = $ep.Address
            if ($a.Equals([System.Net.IPAddress]::Loopback) -or $a.Equals([System.Net.IPAddress]::Any) -or $a.Equals([System.Net.IPAddress]::IPv6Any)) { $ports[[int]$ep.Port] = $true }
        }
        $ports
    } catch { $null }
}

# One bounded TCP connect to the literal 127.0.0.1:Port, nothing sent: $true when it connects within TimeoutMs. For an
# entry the listener table does not show (WSL2 mirrored networking may not list a server inside WSL).
function Test-LocalPort {
    param([ValidateRange(1024, 65535)][int]$Port, [int]$TimeoutMs = 300)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $pending = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $pending.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($pending)
        $client.Connected
    } catch { $false } finally { $client.Close() }
}

# One reading of one entry (spec section 6; the rules in the plan's order). $Answer is @{ Ok; Stats; Queue };
# $VmRunning is $true, $false or $null (can't tell). Returns the row.
function Update-AiWatch {
    param([hashtable]$Watch, [string]$Name, [hashtable]$Answer, [object]$VmRunning, [long]$NowMs,
          [int]$MinJobSec = 60, [int]$MissesToFail = 3, [long]$NowEpochMs = -1)
    $w = $Watch[$Name]
    # NowMs is a stopwatch (durations only); NowEpochMs is the wall clock, ms since 1970, which LastDoneTs keeps and the page shows as a time.
    $ok = $Answer -and $Answer.Ok
    # 1. A VM that was down and is up again is a new VM: this entry has not answered in it yet.
    if ($null -ne $VmRunning) {
        if ($w.VmWas -eq $false -and $VmRunning -eq $true) { $w.AnsweredThisVm = $false }
        $w.VmWas = $VmRunning
    }
    $row = $null
    if ($ok) {
        # 2. Answered.
        $w.Misses = 0
        $w.AnsweredThisVm = $true
        $w.AnsweredWithVm = ($VmRunning -eq $true)
        if ($null -eq $Answer.Stats -or $null -eq $Answer.Queue) {
            $w.State = 'unknown'
            $row = New-AiRow $w $Name 'unknown'
        } elseif ($Answer.Queue -ge 1) {
            if ($null -eq $w.WorkingSinceMs) { $w.WorkingSinceMs = $NowMs }
            $w.State = 'working'
            $row = New-AiRow $w $Name 'working' $Answer.Queue ([long][Math]::Round([Math]::Max(0, $NowMs - $w.WorkingSinceMs) / 1000)) $Answer.Stats
        } else {
            if ($null -ne $w.WorkingSinceMs) {
                $ms = $NowMs - $w.WorkingSinceMs
                if ($ms -ge ($MinJobSec * 1000)) { $w.LastDoneTs = $NowEpochMs; $w.LastDoneSec = [long][Math]::Round($ms / 1000) }
                $w.WorkingSinceMs = $null
            }
            $w.State = 'idle'
            $row = New-AiRow $w $Name 'idle' 0 $null $Answer.Stats
        }
    } elseif ($VmRunning -eq $false -and $w.AnsweredWithVm) {
        # 3. The VM it ran in has gone: off at once.
        $w.WorkingSinceMs = $null; $w.AnsweredThisVm = $false; $w.AnsweredWithVm = $false; $w.Misses = 0
        $w.State = 'off'
        $row = New-AiRow $w $Name 'off'
    } else {
        # 4. A miss. One or two keep the last row (a slow reply during a model load must not flicker).
        $w.Misses++
        if ($w.State -in 'idle', 'working', 'unknown' -and $w.Misses -lt $MissesToFail -and $w.LastRow) {
            $row = $w.LastRow.Clone()
            $row.lastDoneTs = $w.LastDoneTs; $row.lastDoneSec = $w.LastDoneSec
            if ($row.state -eq 'working' -and $null -ne $w.WorkingSinceMs) {
                $row.workingSec = [long][Math]::Round([Math]::Max(0, $NowMs - $w.WorkingSinceMs) / 1000)
            }
        } elseif ($w.AnsweredThisVm -and $VmRunning -eq $false -and -not $w.AnsweredWithVm) {
            # 5a. Answered with no WSL VM at all (a ComfyUI on Windows itself), and no longer: off, as the spec's Off
            # row says (no answer and no WSL VM running). A job it was doing raises ai-stopped-answering (Get-AiWatchEvents).
            $w.WorkingSinceMs = $null
            $w.State = 'off'
            $row = New-AiRow $w $Name 'off'
        } elseif ($w.AnsweredThisVm) {
            # 5. Answered before in this VM, and no longer: not answering.
            $w.WorkingSinceMs = $null
            $w.State = 'not-answering'
            $row = New-AiRow $w $Name 'not-answering'
        } else {
            $w.State = $(if ($VmRunning -eq $true) { 'starting' } else { 'off' })
            $row = New-AiRow $w $Name $w.State
        }
    }
    $w.LastRow = $row
    $row.Clone()
}

# The AI part of the workstation tick (spec section 6): for each entry, /system_stats and then /prompt only if that
# was Ok (at most 2 calls an entry), then Update-AiWatch with the VM state from $State.wsl.running ($null when
# there is no WSL reading). $State.ai becomes a new array of rows. A reader that throws counts as a miss for that
# entry, the other entries still run, and the first such error is thrown at the end for the tick to report.
function Update-WorkstationAi {
    param([hashtable]$State, [hashtable]$Context, [long]$NowMs, [long]$NowEpochMs = -1)
    $vm = $null
    $wslReading = $State['wsl']   # the index form; a missing key gives $null (dot access would too, even under strict mode)
    if ($wslReading -is [System.Collections.IDictionary] -and $wslReading.Contains('running')) { $vm = $wslReading['running'] }
    $rows = New-Object System.Collections.Generic.List[object]
    $failure = $null
    # One look at what listens, per pass: an entry whose port has no listener is a miss without a connect (Windows
    # takes about 2 s to refuse one). No reader, a reader that fails or one that gives nothing means "can't tell":
    # every entry is then tried.
    $listening = $null
    if ($Context.Readers.ContainsKey('Listeners') -and $Context.Readers.Listeners) {
        try { $listening = & $Context.Readers.Listeners } catch { $listening = $null }
        if ($listening -isnot [System.Collections.IDictionary]) { $listening = $null }
    }
    foreach ($entry in @($Context.ComfyEntries)) {
        $name = [string]$entry.Name
        $answer = @{ Ok = $false; Stats = $null; Queue = $null }
        # Not in the listener table is not proof (WSL2 mirrored networking may not list it): one short connect decides.
        $noListener = $false
        if ($null -ne $listening -and -not $listening.Contains([int]$entry.Port)) {
            $reachable = $false
            if ($Context.Readers.ContainsKey('PortOpen') -and $Context.Readers.PortOpen) {
                try { $reachable = [bool](& $Context.Readers.PortOpen ([int]$entry.Port)) } catch { $reachable = $false }
            }
            $noListener = -not $reachable
        }
        try {
            if ($noListener) { throw [System.OperationCanceledException]::new('no listener') }
            $s = & $Context.Readers.Http $entry.Port '/system_stats'
            if ($s -and $s.Ok) {
                $q = & $Context.Readers.Http $entry.Port '/prompt'
                if ($q -and $q.Ok) {
                    $answer = @{ Ok = $true; Stats = (ConvertFrom-ComfyStats -Body ([string]$s.Body)); Queue = (ConvertFrom-ComfyQueue -Body ([string]$q.Body)) }
                }
            }
        } catch [System.OperationCanceledException] {
            # nothing listens: no answer
        } catch {
            if (-not $failure) { $failure = $_.Exception.Message }
        }
        $rows.Add((Update-AiWatch -Watch $Context.Ai -Name $name -Answer $answer -VmRunning $vm -NowMs $NowMs -NowEpochMs $NowEpochMs))
    }
    $State.ai = $rows.ToArray()
    if ($failure) { throw $failure }
}

# The entries that entered the Unknown state between two readings (each @{ ai = rows }), by name, for the log
# (spec section 6: "Unknown reply" is logged once, so again only after the entry leaves it and comes back). A first
# reading (Old $null) counts as coming from not unknown. Names only, never the reply.
function Get-AiUnknownEntered {
    param([object]$Old, [object]$New)
    $found = New-Object System.Collections.Generic.List[string]
    if ($New -isnot [System.Collections.IDictionary] -or -not $New.Contains('ai')) { return }
    $was = @{}
    if ($Old -is [System.Collections.IDictionary] -and $Old.Contains('ai')) {
        foreach ($r in @($Old['ai'])) { if ($r) { $was[[string]$r.name] = ($r.state -eq 'unknown') } }
    }
    foreach ($r in @($New['ai'])) {
        if ($r -and $r.state -eq 'unknown' -and -not $was[[string]$r.name]) { $found.Add([string]$r.name) }
    }
    $found.ToArray()
}

# The AI events between two readings (each @{ ai = rows }): a job that was working and now isn't answering, and a
# new lastDoneTs. Records @{ Type; Data; Key }, unrolled; counts and the owner's entry names only.
function Get-AiWatchEvents {
    param([object]$Old, [object]$New)
    $found = New-Object System.Collections.Generic.List[object]
    if ($Old -isnot [System.Collections.IDictionary] -or $New -isnot [System.Collections.IDictionary]) { return }
    if (-not $Old.Contains('ai') -or -not $New.Contains('ai')) { return }
    $before = @{}
    foreach ($r in @($Old['ai'])) { if ($r) { $before[[string]$r.name] = $r } }
    foreach ($r in @($New['ai'])) {
        if (-not $r) { continue }
        $name = [string]$r.name
        if (-not $before.ContainsKey($name)) { continue }
        $was = $before[$name]
        # Working to Not answering; or Working to Off with no WSL VM before or after (a ComfyUI on Windows that stopped:
        # rule 5a). Off because the VM went away (aiVm was $true) is the owner shutting WSL down, and raises nothing.
        $noVm = $Old.Contains('aiVm') -and $Old['aiVm'] -eq $false -and $New.Contains('aiVm') -and $New['aiVm'] -eq $false
        if ($was.state -eq 'working' -and ($r.state -eq 'not-answering' -or ($r.state -eq 'off' -and $noVm))) {
            $found.Add(@{ Type = 'ai-stopped-answering'; Data = @{ name = $name }; Key = "ai-stopped-answering|$name" })
        }
        if ($null -ne $r.lastDoneTs -and $r.lastDoneTs -ne $was.lastDoneTs) {
            $found.Add(@{ Type = 'ai-job-done'; Data = @{ name = $name; seconds = $r.lastDoneSec }; Key = "ai-job-done|$name|$($r.lastDoneTs)" })
        }
    }
    $found.ToArray()
}
#endregion 93

#region 140 The Game card (#140)
# Spotting a running game from Steam's own "running" mark, its processes, its numbers and its start and end
# (docs/specs/2026-12-15-srrvrr-game-card-design.md, sections 2 and 3). Every reading comes through the $Readers the
# context holds. The slow sampler works out a game's slow numbers and writes the game link's Games; the fast sampler
# adds GPU % and FPS and is the only writer of $State.games.

# The library folders in Steam's libraryfolders.vdf ("path" values, \\ unescaped to \), as a list of strings.
function ConvertFrom-SteamLibraryFolders {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return }
    # Not a parser: every "path" "value" pair (a regex: a quoted key, white space, a quoted value). \\ in the file is one \.
    foreach ($m in [regex]::Matches($Text, '"path"\s+"([^"]*)"', 'IgnoreCase')) {
        $p = $m.Groups[1].Value.Replace('\\', '\')
        if ($p) { $p }
    }
}

# One appmanifest_<id>.acf: @{ AppId = [int]; Name = [string]; InstallDir = [string] }, or $null for anything else.
function ConvertFrom-SteamAppManifest {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $pairs = @{}
    foreach ($m in [regex]::Matches($Text, '"([^"]+)"\s+"([^"]*)"')) {
        $k = $m.Groups[1].Value.ToLowerInvariant()
        if (-not $pairs.ContainsKey($k)) { $pairs[$k] = $m.Groups[2].Value }
    }
    # An app id is up to 10 digits (like /game-art), and must fit the [int] the rest of the code uses.
    if ($pairs['appid'] -notmatch '^[0-9]{1,10}$' -or [long]$pairs['appid'] -gt [int]::MaxValue -or -not $pairs['installdir']) { return $null }
    # The folder is under <library>\steamapps\common: a rooted path or a '..' would widen what Select-GameProcesses matches.
    if ($pairs['installdir'] -match '(^|[\\/])\.\.([\\/]|$)|^[\\/]|^[A-Za-z]:') { return $null }
    $name = $null
    if ($pairs['name']) { $name = [string]$pairs['name'] }
    @{ AppId = [int]$pairs['appid']; Name = $name; InstallDir = [string]$pairs['installdir'] }
}

# The apps Steam marks running, from rows of @{ AppId; Name; Running }: @{ AppId = [int]; Name = [string] }, unrolled.
function Select-RunningSteamApps {
    param([object[]]$Apps)
    foreach ($a in @($Apps)) {
        if ($null -eq $a -or [int]$a.Running -ne 1) { continue }
        @{ AppId = [int]$a.AppId; Name = $(if ($a.Name) { [string]$a.Name } else { $null }) }
    }
}

# The folder of a game, <library>\steamapps\common\<installdir>\ (ends with a backslash), or $null.
# $null is either "no library holds a manifest" (a definite answer) or "could not tell" (an empty SteamPath, or a read
# that threw): pass -Outcome @{} and read Outcome.Error afterwards to tell them apart. Each library is tried on its own,
# so one unreadable file does not end the search.
function Resolve-SteamGameFolder {
    param([int]$AppId, [string]$SteamPath, [scriptblock]$ReadText, [hashtable]$Outcome = @{})
    $Outcome.Error = $false
    if (-not $SteamPath) { $Outcome.Error = $true; return $null }
    $steam = $SteamPath.Replace('/', '\').TrimEnd('\')
    $libs = New-Object System.Collections.Generic.List[string]
    $libs.Add($steam)
    try {
        foreach ($l in @(ConvertFrom-SteamLibraryFolders -Text ([string](& $ReadText "$steam\steamapps\libraryfolders.vdf")))) {
            $l = $l.Replace('/', '\').TrimEnd('\')
            if (-not $libs.Contains($l) -and @($libs | Where-Object { $_ -ieq $l }).Count -eq 0) { $libs.Add($l) }
        }
    } catch { $Outcome.Error = $true }   # the Steam library itself is still tried
    foreach ($lib in $libs) {
        try {
            $m = ConvertFrom-SteamAppManifest -Text ([string](& $ReadText "$lib\steamapps\appmanifest_$AppId.acf"))
            if ($m -and $m.AppId -eq $AppId) { $Outcome.Error = $false; return "$lib\steamapps\common\$($m.InstallDir)\" }
        } catch { $Outcome.Error = $true }
    }
    $null
}

# The processes (rows of @{ Id; Name; Path; StartMs }) whose program is inside the folder: @{ Id; Name; StartMs }, unrolled.
function Select-GameProcesses {
    param([string]$Folder, [object[]]$Processes)
    if (-not $Folder) { return }
    if (-not $Folder.EndsWith('\')) { $Folder += '\' }   # so "Valheim" doesn't match "Valheim dedicated server"
    foreach ($p in @($Processes)) {
        if ($null -eq $p -or -not $p.Path) { continue }
        if (([string]$p.Path).StartsWith($Folder, [System.StringComparison]::OrdinalIgnoreCase)) {
            @{ Id = [int]$p.Id; Name = [string]$p.Name; StartMs = [long]$p.StartMs }
        }
    }
}

# What the slow sampler keeps between passes: each app's folder, and the sessions in progress.
function New-GameWatch {
    @{ Folders = @{}; Sessions = @{} }
}

# The games running now, as sessions: @{ AppId; Name; Pids = [int[]]; Procs = @(@{ name; count }); StartedTs = [long] }, unrolled.
# A session starts when Steam marks the app running and a process is in its folder, and ends when either stops; its
# StartedTs is the earliest process start seen when it began, and stays. Each app's folder is resolved once and kept
# (a clean "no manifest" too), but never an error or an empty SteamPath: those are tried again on the next pass. NowMs is only the start time to use when no process has a readable start time.
function Update-GameSessions {
    # Report.Unknown is set when Steam marks an app running but no session can be made for it: its folder couldn't be
    # looked up, it has no folder, or nothing runs from its folder yet (still launching). Whether a game runs is not known.
    param([hashtable]$Watch, [object[]]$Running, [string]$SteamPath, [scriptblock]$ReadText, [object[]]$Processes, [long]$NowMs = 0, [hashtable]$Report = $null)
    $live = @{}
    foreach ($app in @($Running)) {
        if ($null -eq $app) { continue }
        $id = [int]$app.AppId
        if (-not $Watch.Folders.ContainsKey($id)) {
            $outcome = @{}
            $resolved = Resolve-SteamGameFolder -AppId $id -SteamPath $SteamPath -ReadText $ReadText -Outcome $outcome
            if ($outcome.Error) {   # could not tell (a locked file, no Steam path yet): not cached, asked again next pass
                if ($null -ne $Report) { $Report.Unknown = $true }
                continue
            }
            $Watch.Folders[$id] = $resolved
        }
        $folder = $Watch.Folders[$id]
        if (-not $folder) { if ($null -ne $Report) { $Report.Unknown = $true }; continue }
        $procs = @(Select-GameProcesses -Folder $folder -Processes $Processes)
        if ($procs.Count -eq 0) { if ($null -ne $Report) { $Report.Unknown = $true }; continue }
        if (-not $Watch.Sessions.ContainsKey($id)) {
            $starts = @($procs | Where-Object { $_.StartMs -gt 0 } | ForEach-Object { $_.StartMs })
            $Watch.Sessions[$id] = @{ StartedTs = $(if ($starts.Count) { [long]($starts | Measure-Object -Minimum).Minimum } else { [long]$NowMs }) }
        }
        $live[$id] = $true
        $counts = @{}
        foreach ($p in $procs) { $counts[[string]$p.Name] = 1 + [int]$counts[[string]$p.Name] }
        $groups = @($counts.Keys | Sort-Object | ForEach-Object { @{ name = [string]$_; count = [int]$counts[$_] } })
        @{ AppId = $id; Name = $(if ($app.Name) { [string]$app.Name } else { $null })
           Pids = [int[]]@($procs | ForEach-Object { $_.Id } | Sort-Object); Procs = $groups; StartedTs = [long]$Watch.Sessions[$id].StartedTs }
    }
    foreach ($id in @($Watch.Sessions.Keys)) { if (-not $live.ContainsKey($id)) { $Watch.Sessions.Remove($id) } }
}

# The game's CPU, cores used, RAM and video memory, summed over its process ids from two counter snapshots. Like
# Get-TopPrograms, but by process id: cpu is the share of the whole machine (each process's % Processor Time over
# Cores, no previous reading gives 0), cores is that as cores (1.0 = one core flat out), mem is Working Set - Private,
# vram is GPU Process Memory Dedicated Usage on the chosen card.
function Get-GameSlowNumbers {
    param([int[]]$Pids, $Previous, $Current, [int]$Cores, [string]$GpuLuid)
    $cpu = 0.0; $mem = [long]0; $vram = [long]0
    $want = @{}
    foreach ($p in @($Pids)) { $want[[int]$p] = $true }
    if ($Current -and $Current.Contains('Process') -and $want.Count) {
        $proc = $Current['Process']
        $oldProc = if ($Previous -and $Previous.Contains('Process')) { $Previous['Process'] } else { $null }
        $oldCpu = @{}   # process id -> the previous % Processor Time sample
        if ($oldProc -and $Cores -gt 0 -and $oldProc.Contains('ID Process') -and $oldProc.Contains('% Processor Time')) {
            foreach ($k in @($oldProc['ID Process'].Keys)) {
                if ($oldProc['% Processor Time'].Contains($k)) { $oldCpu[[int]$oldProc['ID Process'][$k].RawValue] = $oldProc['% Processor Time'][$k].Sample }
            }
        }
        if ($proc.Contains('ID Process')) {
            foreach ($inst in @($proc['ID Process'].Keys)) {
                $id = [int]$proc['ID Process'][$inst].RawValue
                if (-not $want.ContainsKey($id)) { continue }
                if ($proc.Contains('Working Set - Private') -and $proc['Working Set - Private'].Contains($inst)) { $mem += [long]$proc['Working Set - Private'][$inst].RawValue }
                if ($Cores -gt 0 -and $oldCpu.ContainsKey($id) -and $proc.Contains('% Processor Time') -and $proc['% Processor Time'].Contains($inst)) {
                    try {
                        $v = [Diagnostics.CounterSample]::Calculate($oldCpu[$id], $proc['% Processor Time'][$inst].Sample) / $Cores
                        if ($v -ge 0 -and -not [double]::IsNaN($v)) { $cpu += $v }
                    } catch { $null = $_ }   # not comparable: no number from this process
                }
            }
        }
    }
    if ($Current -and $Current.Contains('GPU Process Memory') -and $Current['GPU Process Memory'].Contains('Dedicated Usage') -and $want.Count) {
        $ded = $Current['GPU Process Memory']['Dedicated Usage']
        foreach ($k in $ded.Keys) {
            if ($k -notmatch '^pid_(\d+)_luid_(\w+?_\w+?)_phys_\d+') { continue }
            if ($GpuLuid -and $Matches[2] -ne $GpuLuid) { continue }
            if ($want.ContainsKey([int]$Matches[1])) { $vram += [long]$ded[$k].RawValue }
        }
    }
    @{ cpu = [math]::Round($cpu, 1); cores = [math]::Round($cpu * $Cores / 100.0, 1); mem = $mem; vram = $vram }
}

# The game's GPU %: Get-GpuUsage's ByProcess shape (process id -> engine -> utilization), per engine summed over the
# pids, then the busiest engine, at most 100.
function Get-GameGpuPercent {
    param([int[]]$Pids, [hashtable]$GpuByProcess)
    if (-not $GpuByProcess) { return 0.0 }
    $engines = @{}
    foreach ($p in @($Pids)) {
        if (-not $GpuByProcess.ContainsKey([int]$p)) { continue }
        foreach ($e in $GpuByProcess[[int]$p].Keys) {
            if (-not $engines.ContainsKey($e)) { $engines[$e] = 0.0 }
            $engines[$e] += [double]$GpuByProcess[[int]$p][$e]
        }
    }
    $best = 0.0
    foreach ($v in $engines.Values) { if ($v -gt $best) { $best = $v } }
    [math]::Min(100.0, $best)
}

# The slow sampler's pass for games: reads Steam only while an app is marked running, and writes Link.Games whole.
# SteamApps (a registry read) is the mark itself; SteamPath and GameProcesses are read only when an app is marked.
function Update-WorkstationGames {
    param([hashtable]$State, [hashtable]$Context, $Snapshot, [long]$NowMs, [object]$Labels = $null, [object]$Details = $null)
    $link = $Context.GameLink
    $readers = $Context.Readers
    # The GPU's mean since the last pass (the fast sampler adds a sample a second), then start again.
    $mean = $null
    [System.Threading.Monitor]::Enter($link.SyncRoot)
    try {
        $g5 = $link.Gpu5
        if ($g5 -and $g5.N -gt 0) { $mean = [double]($g5.Sum / $g5.N) }
        $link.Gpu5 = @{ Sum = 0.0; N = 0 }
    } finally { [System.Threading.Monitor]::Exit($link.SyncRoot) }
    if ($null -eq $mean) { $mean = if ($null -ne $State['gpu']) { [double]$State['gpu'] } else { 0.0 } }

    $running = @(Select-RunningSteamApps -Apps @(& $readers.SteamApps))
    $steamPath = $null; $procs = @()
    if ($running.Count) {
        $steamPath = [string](& $readers.SteamPath)
        $procs = @(& $readers.GameProcesses)
    }
    $report = @{ Unknown = $false }
    $sessions = @(Update-GameSessions -Watch $Context.GameWatch -Running $running -SteamPath $steamPath -ReadText $readers.ReadText -Processes $procs -NowMs $NowMs -Report $report)

    $rows = New-Object System.Collections.Generic.List[object]
    $live = @{}
    $before = @{}   # the last pass's rows by app id: a failed counter read keeps their numbers instead of showing zeros
    foreach ($r in @($link.Games)) { if ($r) { $before[[int]$r.appId] = $r } }
    foreach ($s in $sessions) {
        $live[$s.AppId] = $true
        $n = Get-GameSlowNumbers -Pids $s.Pids -Previous $Context.Previous -Current $Snapshot -Cores $Context.Cores -GpuLuid $Context.GpuLuid
        if ($null -eq $Snapshot -and $before.ContainsKey([int]$s.AppId)) {
            $o = $before[[int]$s.AppId]
            $n = @{ cpu = $o.cpu; cores = $o.cores; mem = $o.mem; vram = $o.vram }
        }
        if (-not $Context.HeldBack.ContainsKey($s.AppId)) { $Context.HeldBack[$s.AppId] = New-HeldBackWatch }
        $held = ''
        try {
            $held = [string](Get-GameHeldBack -Watch $Context.HeldBack[$s.AppId] -Pids $s.Pids -ThreadReader $readers.GameThreads -NowMs $NowMs `
                -Gpu $mean -Limits @($State['gpuLimits'] | Where-Object { $_ }) -Spill ([bool]$State['gpuSpill']))
        } catch {   # the badge is a nicety: never lose the card for it, but say so (a fixed label: the text can hold a path)
            $held = ''
            foreach ($list in $Labels, $Details) { if ($null -ne $list -and -not $list.Contains('held-back badge unavailable')) { $list.Add('held-back badge unavailable') } }
        }
        $name = if ($s.Name) { [string]$s.Name } else { 'Steam app' }
        $rows.Add(@{ appId = [int]$s.AppId; name = $name; startedTs = [long]$s.StartedTs; pids = [int[]]$s.Pids; procs = @($s.Procs)
                     cpu = $n.cpu; cores = $n.cores; mem = $n.mem; vram = $n.vram; heldBack = $held })
        $link.Seen[[string]$s.AppId] = $true
    }
    foreach ($id in @($Context.HeldBack.Keys)) { if (-not $live.ContainsKey($id)) { $Context.HeldBack.Remove($id) } }
    # Ok is /stats' gamesOk (the fast sampler publishes it). False is written before the rows and true after them.
    if ($report.Unknown) { $link.Ok = $false }
    $link.Games = $rows.ToArray()   # a new array each pass: the fast sampler reads it whole
    $link.Ok = -not $report.Unknown
}

# The fast sampler's pass for games: adds each game's GPU % and FPS to the link's rows and publishes $State.games.
# seenTs (when this row was published) lets Get-GameEvents work out how long a game ran without reading a clock.
function Invoke-GameFastTick {
    param([hashtable]$State, [hashtable]$Link, [hashtable]$GpuByProcess, [hashtable]$Fps, [scriptblock]$FpsReader, [long]$NowMs, [hashtable]$Trend = $null)
    [System.Threading.Monitor]::Enter($Link.SyncRoot)
    try {
        $g5 = $Link.Gpu5
        $g5.Sum = [double]$g5.Sum + $(if ($null -ne $State['gpu']) { [double]$State['gpu'] } else { 0.0 })
        $g5.N = [int]$g5.N + 1
    } finally { [System.Threading.Monitor]::Exit($Link.SyncRoot) }
    $out = New-Object System.Collections.Generic.List[object]
    $apps = @{}
    $ok = [bool]$Link['Ok']   # read before the rows, and again after them: the slow sampler may write in between
    foreach ($row in @($Link.Games)) {
        if ($null -eq $row) { continue }
        $apps[[int]$row.appId] = $true
        $f = Update-GameFps -Fps $Fps -AppId ([int]$row.appId) -Pids ([int[]]@($row.pids)) -Reader $FpsReader -NowMs $NowMs
        $g = @{}
        foreach ($k in $row.Keys) { if ($k -ne 'pids') { $g[$k] = $row[$k] } }
        $g.gpu = [math]::Round((Get-GameGpuPercent -Pids ([int[]]@($row.pids)) -GpuByProcess $GpuByProcess), 1)
        foreach ($k in 'fpsState', 'fps', 'frameMs', 'low1', 'resX', 'resY', 'api') { $g[$k] = $f[$k] }
        if ($null -ne $g.fps) { $g.fps = [math]::Round([double]$g.fps, 1) }
        if ($null -ne $g.low1) { $g.low1 = [math]::Round([double]$g.low1, 1) }
        if ($null -ne $g.frameMs) { $g.frameMs = [math]::Round([double]$g.frameMs, 2) }
        $g.seenTs = [long]$NowMs
        $out.Add($g)
    }
    if ($Fps) { foreach ($k in @($Fps.Keys)) { if (-not $apps.ContainsKey([int]$k)) { $Fps.Remove($k) } } }
    # The 60-second rings (region 150) have their own try/catch: a failure costs the trend, never the rows.
    if ($null -ne $Trend) {
        try {
            $rings = Update-GameTrend -Trend $Trend -Games $out.ToArray()
            foreach ($g in $out) { $g.trend = $rings["$($g.appId):$($g.startedTs)"] }
        } catch {
            foreach ($g in $out) { $g.Remove('trend') }
            $Trend.Clear()
        }
    }
    $ok = $ok -and [bool]$Link['Ok']
    if (-not $ok) { $State.gamesOk = $false }
    $State.games = $out.ToArray()
    $State.gamesOk = $ok   # true: the games were read, so an empty list means no game runs
}

# game-start and game-stop between two detection readings, keyed by startedTs. No name or Steam app number in Data.
# The minutes of a game are from startedTs to the last time its row was published (seenTs), at least 1.
function Get-GameEvents {
    param([object]$Old, [object]$New)
    if ($Old -isnot [System.Collections.IDictionary] -or $New -isnot [System.Collections.IDictionary]) { return }
    if (-not $Old.Contains('games') -or -not $New.Contains('games')) { return }
    $was = @{}; $is = @{}
    foreach ($g in @($Old['games'])) { if ($g) { $was[[long]$g['startedTs']] = $g } }
    foreach ($g in @($New['games'])) { if ($g) { $is[[long]$g['startedTs']] = $g } }
    foreach ($ts in @($is.Keys | Sort-Object)) {
        if (-not $was.ContainsKey($ts)) { @{ Type = 'game-start'; Data = @{}; Key = "game-start|$ts" } }
    }
    foreach ($ts in @($was.Keys | Sort-Object)) {
        if ($is.ContainsKey($ts)) { continue }
        $end = $was[$ts]['seenTs']
        $min = if ($null -ne $end) { [math]::Round(([long]$end - $ts) / 60000.0) } else { 1 }
        @{ Type = 'game-stop'; Data = @{ minutes = [int][math]::Max(1, $min) }; Key = "game-stop|$ts" }
    }
}

# The startup line for Steam: found, or not.
function Get-SteamStartupLine {
    param([string]$SteamPath)
    if ($SteamPath) { return 'Games: Steam found, watching for a running game' }
    'Games: Steam not found, no Game card'
}
#endregion 140

#region 141 FPS from RivaTuner (#141)
# FPS, frame time, resolution and the 1% low from RivaTuner Statistics Server's shared memory, opened read-only
# (spec section 4). -Read and -Reader are { param([long]$Offset, [int]$Count) } and give [byte[]] or $null.
# A reader called with a Count of 0 closes its mapping (it opens again on the next real read).

# Exactly Count bytes from a reader, or $null.
function Get-RtssBytes {
    param([scriptblock]$Read, [long]$Offset, [int]$Count)
    $b = & $Read $Offset $Count
    if ($null -eq $b) { return $null }
    if ($b -isnot [byte[]]) { $b = [byte[]]$b }
    if ($b.Length -lt $Count) { return $null }
    , $b
}

# The header of the shared memory: @{ Version; EntrySize; ArrOffset; ArrSize }, or $null when it isn't a usable one.
function Read-RtssHeader {
    param([scriptblock]$Read)
    if ($null -eq $Read) { return $null }
    $b = Get-RtssBytes $Read 0 80
    if ($null -eq $b) { return $null }
    if ([BitConverter]::ToUInt32($b, 0) -ne 0x52545353) { return $null }   # 'RTSS'; 0xDEAD means RivaTuner is shutting down
    $version = [BitConverter]::ToUInt32($b, 4)
    if ($version -lt 0x00020005) { return $null }
    # From v2.18 the header says how far apart per-process counters are; anything but 9344 is a layout we don't know.
    if ($version -ge 0x00020012 -and [BitConverter]::ToUInt32($b, 76) -ne 9344) { return $null }
    $entry = [BitConverter]::ToUInt32($b, 8)
    $arrOff = [BitConverter]::ToUInt32($b, 12)
    $arrSize = [BitConverter]::ToUInt32($b, 16)
    if ($entry -lt 5024 -or $entry -gt 65536 -or $arrSize -lt 1 -or $arrSize -gt 1024 -or $arrOff -lt 80) { return $null }
    @{ Version = [int]$version; EntrySize = [int]$entry; ArrOffset = [long]$arrOff; ArrSize = [int]$arrSize }
}

# The slot of the game (one of Pids, with frames): @{ Pid; Frames; Time0; Time1; FrameTimeUs; Api; ResX; ResY; RingPos; Ring; Index }, or $null.
# Hint is the slot index a game was found at before (checked first, so the usual read is three small ones, not a scan of 256).
# ScanFrom and ScanCount limit the scan to a stretch of slots (wrapping), so a caller can spread the scan over several ticks.
function Read-RtssSlot {
    param([scriptblock]$Read, [hashtable]$Header, [int[]]$Pids, [int]$Hint = -1, [int]$ScanFrom = 0, [int]$ScanCount = 1024)
    if ($null -eq $Read -or $null -eq $Header -or -not $Pids) { return $null }
    if ($Hint -ge 0 -and $Hint -lt $Header.ArrSize) {
        $slot = Read-RtssSlotAt -Read $Read -Header $Header -Pids $Pids -Index $Hint
        if ($slot) { return $slot }
    }
    for ($n = 0; $n -lt [math]::Min($ScanCount, $Header.ArrSize); $n++) {
        $i = ($ScanFrom + $n) % $Header.ArrSize
        if ($i -eq $Hint) { continue }
        $slot = Read-RtssSlotAt -Read $Read -Header $Header -Pids $Pids -Index $i
        if ($slot) { return $slot }
    }
    $null
}

# One slot, if it is one of the pids' and has frames; else $null.
function Read-RtssSlotAt {
    param([scriptblock]$Read, [hashtable]$Header, [int[]]$Pids, [int]$Index)
    $apiNames = @{ 1 = 'OpenGL'; 2 = 'DirectDraw'; 3 = 'D3D8'; 4 = 'D3D9'; 5 = 'D3D9Ex'; 6 = 'D3D10'; 7 = 'D3D11'; 8 = 'D3D12'; 9 = 'D3D12 AFR'; 10 = 'Vulkan' }
    $base = $Header.ArrOffset + [long]$Index * $Header.EntrySize
    $p = Get-RtssBytes $Read $base 4
    if ($null -eq $p) { return $null }
    $slotPid = [BitConverter]::ToUInt32($p, 0)
    if ($slotPid -eq 0 -or $slotPid -gt [int]::MaxValue -or $Pids -notcontains [int]$slotPid) { return $null }
    $h = Get-RtssBytes $Read $base 284
    if ($null -eq $h) { return $null }
    $frames = [BitConverter]::ToUInt32($h, 276)
    if ($frames -eq 0) { return $null }
    $tail = Get-RtssBytes $Read ($base + 924) 4100   # the frame-time ring (1,024 values) and the ring position
    if ($null -eq $tail) { return $null }
    $ring = New-Object 'uint32[]' 1024
    [Buffer]::BlockCopy($tail, 0, $ring, 0, 4096)
    $resX = $null; $resY = $null
    if ($Header.Version -ge 0x00020014 -and $Header.EntrySize -ge 9232) {
        $r = Get-RtssBytes $Read ($base + 9224) 8
        if ($r) {
            $x = [BitConverter]::ToUInt32($r, 0); $y = [BitConverter]::ToUInt32($r, 4)
            if ($x -gt 0 -and $y -gt 0) { $resX = [int]$x; $resY = [int]$y }
        }
    }
    $api = $null
    $apiId = [int]([BitConverter]::ToUInt32($h, 264) -band 0xFFFF)
    if ($apiNames.ContainsKey($apiId)) { $api = $apiNames[$apiId] }
    @{
        Pid = [int]$slotPid; Frames = [long]$frames; Time0 = [long][BitConverter]::ToUInt32($h, 268); Time1 = [long][BitConverter]::ToUInt32($h, 272)
        FrameTimeUs = [long][BitConverter]::ToUInt32($h, 280); Api = $api; ResX = $resX; ResY = $resY
        RingPos = [int]([BitConverter]::ToUInt32($tail, 4096) % 1024); Ring = $ring; Index = $Index
    }
}

# The last 60 seconds of frame times, kept between reads: two parallel queues (the ms each was read at, and its
# frame time in microseconds, both [long]) and the running sum of the microseconds. Low1 and LowMs are the last 1% low
# and when it was worked out (it is worked out at most every 2 s: sorting the whole window every second costs several ms).
# ChangeMs is when RivaTuner's Time1 last changed (Update-GameFps).
function New-FpsWindow {
    @{ ReadMs = (New-Object 'System.Collections.Generic.Queue[long]'); FrameUs = (New-Object 'System.Collections.Generic.Queue[long]'); TotalUs = [long]0
       Low1 = $null; LowMs = $null; ChangeMs = $null
       RingPos = $null; Pid = $null; Time1 = $null; LastMs = $null; SlotIndex = -1; ScanNext = 0 }
}

# Takes the frame times written since the last read and gives the 1% low, or $null before 10 s of frames.
# The sorted 1% low is recomputed at most every LowEveryMs; between, the last value is reused.
function Update-FpsWindow {
    param([hashtable]$Window, [hashtable]$Slot, [long]$NowMs, [int]$WindowMs = 60000, [int]$LowEveryMs = 2000)
    $ring = $Slot.Ring
    $pos = [int]$Slot.RingPos
    $whole = $false
    if ($null -eq $Window.RingPos -or $Window.Pid -ne $Slot.Pid) {
        # A new process (or the first read): start over with everything the ring holds.
        $Window.ReadMs.Clear(); $Window.FrameUs.Clear(); $Window.TotalUs = [long]0; $Window.Low1 = $null; $Window.LowMs = $null
        $whole = $true
    } elseif ($null -ne $Window.Time1 -and $null -ne $Slot.Time1 -and $Window.Time1 -eq $Slot.Time1) {
        $count = 0   # RivaTuner wrote nothing since the last read
    } else {
        $count = (($pos - [int]$Window.RingPos) % 1024 + 1024) % 1024
        # More frames than the ring holds: the gap since the last read is longer than the whole ring's time.
        $ringUs = 0L; foreach ($u in $ring) { $ringUs += $u }
        if ($null -ne $Window.LastMs -and $ringUs -gt 0 -and ($NowMs - [long]$Window.LastMs) * 1000 -ge $ringUs) { $whole = $true }
    }
    if ($whole) { $count = 1024 }
    for ($k = $count; $k -ge 1; $k--) {
        $us = [long]$ring[(($pos - $k) % 1024 + 1024) % 1024]
        if ($us -gt 0) { $Window.ReadMs.Enqueue($NowMs); $Window.FrameUs.Enqueue($us); $Window.TotalUs += $us }
    }
    $Window.RingPos = $pos; $Window.Pid = $Slot.Pid; $Window.Time1 = $Slot.Time1; $Window.LastMs = $NowMs
    while ($Window.ReadMs.Count -gt 0 -and $NowMs - $Window.ReadMs.Peek() -gt $WindowMs) {
        [void]$Window.ReadMs.Dequeue(); $Window.TotalUs -= $Window.FrameUs.Dequeue()
    }
    $n = $Window.FrameUs.Count
    if ($n -eq 0 -or $Window.TotalUs -lt 10000000) { $Window.Low1 = $null; $Window.LowMs = $null; return $null }
    if ($null -ne $Window.LowMs -and $NowMs -ge $Window.LowMs -and $NowMs - $Window.LowMs -lt $LowEveryMs) { return $Window.Low1 }
    $sorted = $Window.FrameUs.ToArray()
    [Array]::Sort($sorted)
    $idx = [int][math]::Floor((99 * $n + 99) / 100) - 1   # ceil(0.99 * n) - 1, in whole numbers
    $Window.Low1 = [math]::Round(1000000.0 / $sorted[$idx], 1); $Window.LowMs = $NowMs
    $Window.Low1
}

# One game's FPS reading: @{ fpsState = 'ok'|'off'|'waiting'; fps; frameMs; low1; resX; resY; api }.
function Update-GameFps {
    param([hashtable]$Fps, [int]$AppId, [int[]]$Pids, [scriptblock]$Reader, [long]$NowMs, [int]$StaleMs = 3000)
    $empty = @{ fpsState = 'off'; fps = $null; frameMs = $null; low1 = $null; resX = $null; resY = $null; api = $null }
    if ($null -eq $Reader) { return $empty }
    $header = $null
    try { $header = Read-RtssHeader -Read $Reader } catch { $header = $null }
    if ($null -eq $header) {
        # RivaTuner is gone or restarted: forget this app's window, so the 1% low is not mixed across the restart.
        if ($null -ne $Fps) { $Fps.Remove($AppId) }
        return $empty
    }
    if (-not $Fps.ContainsKey($AppId)) { $Fps[$AppId] = New-FpsWindow }
    $win = $Fps[$AppId]
    $slot = $null
    # Without a known slot, looking at all 256 costs tens of milliseconds, so 16 are looked at per call (a full pass in 16 s).
    $scanFrom = [int]$win.ScanNext
    try { $slot = Read-RtssSlot -Read $Reader -Header $header -Pids $Pids -Hint $win.SlotIndex -ScanFrom $scanFrom -ScanCount 16 } catch { $slot = $null }
    if ($slot) { $win.SlotIndex = $slot.Index } else { $win.SlotIndex = -1; $win.ScanNext = ($scanFrom + 16) % $header.ArrSize }
    $dt = 0L
    if ($slot) { $dt = ($slot.Time1 - $slot.Time0 + 4294967296) % 4294967296 }
    if ($null -eq $slot -or $dt -le 0) { $empty.fpsState = 'waiting'; return $empty }
    try {
        # Time1 is the time of the game's last frame: unchanged for StaleMs means a paused, minimized or hung game.
        if ($null -eq $win.ChangeMs -or $win.Pid -ne $slot.Pid -or $win.Time1 -ne $slot.Time1) { $win.ChangeMs = $NowMs }
        $low1 = Update-FpsWindow -Window $win -Slot $slot -NowMs $NowMs
        if ($NowMs - [long]$win.ChangeMs -ge $StaleMs) { $empty.fpsState = 'waiting'; return $empty }
    } catch {
        $Fps.Remove($AppId)   # a bad slot: start the window again next time
        $empty.fpsState = 'waiting'; return $empty
    }
    @{
        fpsState = 'ok'; fps = [math]::Round(1000.0 * $slot.Frames / $dt, 1); frameMs = [math]::Round($slot.FrameTimeUs / 1000.0, 2)
        low1 = $low1; resX = $slot.ResX; resY = $slot.ResY; api = $slot.Api
    }
}

# The production reader: opens the mapping read-only, and reopens it after RivaTuner restarts.
function New-RtssReader {
    $s = @{ Map = $null; View = $null; Clock = [Diagnostics.Stopwatch]::StartNew(); NextTryMs = 0L }
    $close = {
        if ($s.View) { try { $s.View.Dispose() } catch { $null = $_ } }
        if ($s.Map) { try { $s.Map.Dispose() } catch { $null = $_ } }
        $s.View = $null; $s.Map = $null
    }.GetNewClosure()
    {
        param([long]$Offset, [int]$Count)
        if ($Count -le 0) { & $close; return $null }
        if ($null -eq $s.View) {
            if ($s.Clock.ElapsedMilliseconds -lt $s.NextTryMs) { return $null }
            $s.NextTryMs = $s.Clock.ElapsedMilliseconds + 5000
            try {
                $s.Map = [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting('RTSSSharedMemoryV2', [IO.MemoryMappedFiles.MemoryMappedFileRights]::Read)
                $s.View = $s.Map.CreateViewAccessor(0, 0, [IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read)
                $s.NextTryMs = 0L   # opened: only a failed try waits 5 s
            } catch { & $close; return $null }
        }
        try {
            if ($Offset -lt 0 -or $Offset + $Count -gt $s.View.Capacity) { return $null }
            $bytes = New-Object byte[] $Count
            [void]$s.View.ReadArray($Offset, $bytes, 0, $Count)
            # RivaTuner writes 0xDEAD as it shuts down: let go now so a restarted RivaTuner is picked up again.
            if ($Offset -eq 0 -and $Count -ge 4 -and [BitConverter]::ToUInt32($bytes, 0) -eq 0xDEAD) { & $close; $s.NextTryMs = 0L }
            , $bytes
        } catch { & $close; $null }
    }.GetNewClosure()
}

# The startup line for RivaTuner: found (with its layout), or not running. It closes the mapping again afterwards.
function Get-RtssStartupLine {
    param([scriptblock]$Reader)
    $header = $null
    try { $header = Read-RtssHeader -Read $Reader } catch { $header = $null }
    try { $null = & $Reader 0 0 } catch { $null = $_ }
    if ($null -eq $header) { return 'RivaTuner: not running, no FPS until it starts' }
    'RivaTuner: shared memory found (layout {0}.{1})' -f (($header.Version -shr 16) -band 0xFFFF), ($header.Version -band 0xFFFF)
}
#endregion 141

#region 142 What is holding the game back (#142)
# The one badge on the Game card (spec section 5): video memory, throttled, GPU or CPU, shown after two passes in a row.

# The busiest thread's share of one core, from two readings of thread id -> CPU ms over ElapsedMs.
# A thread only in Current counts from 0; no elapsed time gives 0. Not rounded (round it where it is shown).
function Get-BusiestThreadPercent {
    param([hashtable]$Previous, [hashtable]$Current, [double]$ElapsedMs)
    $best = 0.0
    if ($ElapsedMs -le 0 -or -not $Current) { return $best }
    foreach ($id in @($Current.Keys)) {
        $before = 0.0
        if ($Previous -and $Previous.ContainsKey($id)) { $before = [double]$Previous[$id] }
        $pct = 100.0 * ([double]$Current[$id] - $before) / $ElapsedMs
        if ($pct -gt $best) { $best = $pct }
    }
    $best   # not rounded: the 90 rule compares this figure, so 89.96 must stay under it
}

# The first reason that holds: '' or 'vram', 'throttled', 'gpu', 'cpu'.
function Select-HeldBack {
    param([bool]$Spill, [string[]]$Limits, [double]$Gpu, [double]$BusiestThread)
    $lim = @($Limits)
    if ($Spill) { return 'vram' }
    if ($lim -contains 'thermal' -or $lim -contains 'slowed') { return 'throttled' }
    if ($Gpu -ge 95 -or $lim -contains 'power') { return 'gpu' }
    if ($BusiestThread -ge 90 -and $Gpu -lt 90) { return 'cpu' }
    ''
}

# What one game's badge remembers between passes.
function New-HeldBackWatch {
    @{ Shown = ''; Candidate = ''; Streak = 0; Misses = 0; Threads = $null; ThreadsMs = $null }
}

# The badge to show after this pass's candidate: it shows after 2 passes in a row and clears after 2 without it.
function Update-HeldBack {
    param([hashtable]$Watch, [string]$Candidate)
    if ($Candidate -and $Candidate -ceq $Watch.Candidate) { $Watch.Streak = [int]$Watch.Streak + 1 }
    elseif ($Candidate) { $Watch.Streak = 1 }
    else { $Watch.Streak = 0 }
    $Watch.Candidate = $Candidate
    if ($Watch.Shown -ceq '') {
        if ($Candidate -and $Watch.Streak -ge 2) { $Watch.Shown = $Candidate }
        $Watch.Misses = 0
    } elseif ($Candidate -ceq $Watch.Shown) {
        $Watch.Misses = 0
    } else {
        $Watch.Misses = [int]$Watch.Misses + 1
        if ($Watch.Misses -ge 2) {
            $Watch.Shown = if ($Candidate -and $Watch.Streak -ge 2) { $Candidate } else { '' }
            $Watch.Misses = 0
        }
    }
    [string]$Watch.Shown
}

# One pass for one game: reads its threads, and gives the badge to show.
function Get-GameHeldBack {
    param([hashtable]$Watch, [int[]]$Pids, [scriptblock]$ThreadReader, [long]$NowMs, [double]$Gpu, [string[]]$Limits, [bool]$Spill)
    $cur = $null
    try { $cur = & $ThreadReader $Pids } catch { $cur = $null }
    $busiest = 0.0
    if ($cur -is [hashtable] -and $Watch.Threads -is [hashtable] -and $null -ne $Watch.ThreadsMs) {
        $busiest = Get-BusiestThreadPercent -Previous $Watch.Threads -Current $cur -ElapsedMs ([double]($NowMs - [long]$Watch.ThreadsMs))
    }
    if ($cur -is [hashtable]) { $Watch.Threads = $cur; $Watch.ThreadsMs = $NowMs }
    $candidate = Select-HeldBack -Spill $Spill -Limits $Limits -Gpu $Gpu -BusiestThread $busiest
    Update-HeldBack -Watch $Watch -Candidate $candidate
}
#endregion 142

#region 143 The AI alert during a game (#143)
# game-ai-vram (spec section 7): a game is running and the AI server's rows hold 1 GiB or more for 10 s, once per game session.

# What the alert remembers: when the rule began to hold, and the sessions already alerted.
function New-GameAiWatch {
    @{ SinceMs = $null; Fired = @{} }
}

# The events for one detection reading (it carries games and ai): @{ Type; Data; Key }, unrolled.
function Get-GameAiEvents {
    param([hashtable]$Watch, [hashtable]$Reading, [long]$NowMs, [int]$HoldMs = 10000, [long]$MinBytes = 1073741824)
    $games = @($Reading['games'] | Where-Object { $_ })
    $rows = @($Reading['ai'] | Where-Object { $_ } | ForEach-Object {
        $h = if ($_ -is [Collections.IDictionary]) { $_['holds'] } else { $_.holds }
        $n = if ($_ -is [Collections.IDictionary]) { $_['name'] } else { $_.name }
        if ($null -ne $h -and [long]$h -gt 0) { @{ name = [string]$n; holds = [long]$h } }
    })
    $total = [long]0
    foreach ($r in $rows) { $total += $r.holds }
    if ($games.Count -eq 0 -or $total -lt $MinBytes) { $Watch.SinceMs = $null; return }
    # The clock going back restarts the hold.
    if ($null -eq $Watch.SinceMs -or $NowMs -lt [long]$Watch.SinceMs) { $Watch.SinceMs = $NowMs }
    if ($NowMs - [long]$Watch.SinceMs -lt $HoldMs) { return }
    $first = $null
    foreach ($g in $games) {
        $t = [long]$(if ($g -is [Collections.IDictionary]) { $g['startedTs'] } else { $g.startedTs })
        if ($null -eq $first -or $t -lt $first) { $first = $t }
    }
    $key = "game-ai-vram|$first"
    if ($Watch.Fired.ContainsKey($key)) { return }
    $Watch.Fired[$key] = $true
    $entries = @($rows | Where-Object { $_.holds -ge 107374183 } | ForEach-Object {
        @{ name = $_.name; holdsGb = [math]::Round($_.holds / 1073741824.0, 1) }
    })
    @{ Type = 'game-ai-vram'; Data = @{ entries = $entries }; Key = $key }
}
#endregion 143

#region 150 The Game card's graphs (#150)
# One ring per running game, kept by the fast sampler: the last 60 seconds of fps, cpu, gpu, mem and vram, published as
# games[].trend (spec 2026-12-16). Never saved: an SRRVRR restart starts the rings again.

# A reading as a rounded number, or $null when it is missing or not finite. -Digits -1 means whole bytes ([long]).
function ConvertTo-TrendNumber {
    param($Value, [int]$Digits)
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [bool]) { return $null }
    try { $d = [double]$Value } catch { return $null }
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
    if ($Digits -lt 0) { return [long][math]::Round($d) }
    [math]::Round($d, $Digits)
}

# Adds this tick's sample for each of -Games to its ring (key "appId:startedTs"), keeps 60, drops the rings of games
# not in -Games, and returns a hashtable of the same keys: @{ fps; cpu; gpu; mem; vram } as new [object[]] each call.
# fps is null unless that row's fpsState is 'ok'. -Trend holds the rings between ticks.
function Update-GameTrend {
    param([hashtable]$Trend, [object[]]$Games)
    $fields = @(@('fps', 1), @('cpu', 1), @('gpu', 1), @('mem', -1), @('vram', -1))
    $live = @{}
    $result = @{}
    foreach ($g in @($Games)) {
        if ($null -eq $g) { continue }
        $key = "$($g['appId']):$($g['startedTs'])"
        $live[$key] = $true
        if (-not $Trend.ContainsKey($key)) {
            $ring = @{}
            foreach ($f in $fields) { $ring[$f[0]] = New-Object 'System.Collections.Generic.List[object]' }
            $Trend[$key] = $ring
        }
        $ring = $Trend[$key]
        $out = @{}
        foreach ($f in $fields) {
            $name = $f[0]
            $v = $g[$name]
            if ($name -eq 'fps' -and $g['fpsState'] -ne 'ok') { $v = $null }
            $list = $ring[$name]
            $list.Add((ConvertTo-TrendNumber -Value $v -Digits $f[1]))
            if ($list.Count -gt 60) { $list.RemoveRange(0, $list.Count - 60) }
            $out[$name] = $list.ToArray()
        }
        $result[$key] = $out
    }
    foreach ($k in @($Trend.Keys)) { if (-not $live.ContainsKey($k)) { $Trend.Remove($k) } }
    $result
}
#endregion 150
