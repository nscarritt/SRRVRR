# The Workstation role (docs/specs/2026-11-26-srrvrr-workstation-design.md): the role plan and host name, video
# memory and GPU detail, memory detail and top programs, the AI server. Pure functions: no clock, counter, process,
# file or network calls; callers pass readings, readers and times in. The one exception is Read-LocalHttp (region
# 93), the only network call, which is fixed to GET on 127.0.0.1. One region per story
# (docs/plans/2026-11-26-srrvrr-v0.10.0-implementation-plan.md, Shared interfaces): change only your own.
# Every function is exported (no Export-ModuleMember), so the regions never share a line.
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
        "$Prefix.sw_power_cap,$Prefix.hw_slowdown,$Prefix.sw_thermal_slowdown,$Prefix.hw_thermal_slowdown,$Prefix.hw_power_brake_slowdown"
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
    @{ gpuTemp = (& $int 1); gpuPower = (& $int 2); gpuPowerLimit = (& $int 3); gpuClock = (& $int 4); gpuClockMax = (& $int 5)
       gpuFan = (& $int 6); gpuPState = $(if ($state) { $state } else { $null }); gpuLimits = [string[]]$limits.ToArray() }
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

# Writes a reading into the shared state, or clears all eight detail keys when there is no reading (no card line,
# or nvidia-smi failed): a stale Hot or Power limit badge must not outlive the reading it came from.
function Set-GpuDetail {
    param([hashtable]$State, [AllowNull()][hashtable]$Detail)
    if ($Detail) { foreach ($k in $Detail.Keys) { $State[$k] = $Detail[$k] }; return }
    foreach ($k in 'gpuTemp', 'gpuPower', 'gpuPowerLimit', 'gpuClock', 'gpuClockMax', 'gpuFan', 'gpuPState', 'gpuLimits') { $State[$k] = $null }
}

# Events from two detection readings (SRRVRR.ps1 adds each with Add-SrrEvent). The spill: gpuSpill changing.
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

# The slow sampler's memory, keeping what it needs from one pass to the next. Ai stays $null until story #93.
# ErrorLog is an optional queue ([Collections.Concurrent.ConcurrentQueue[string]]) for the full text of an error, which
# the page must not see: /stats gets a fixed label (see Invoke-WorkstationTick), and SRRVRR.ps1 writes the queue to the log.
function New-WorkstationContext {
    param([object[]]$ComfyEntries = @(), [string]$GpuLuid, [int]$Cores, [double]$TotalRam, [int]$PageSize = 4096,
          [hashtable]$Readers, [int]$WslConfigEveryMs = 60000, [object]$ErrorLog = $null)
    @{ ComfyEntries = $ComfyEntries; GpuLuid = $GpuLuid; Cores = $Cores; TotalRam = $TotalRam; PageSize = $PageSize
       Readers = $Readers; WslConfigEveryMs = $WslConfigEveryMs; ErrorLog = $ErrorLog
       Previous = $null; PreviousMs = $null; WslCap = $null; WslCapReadMs = $null; Ai = $null
       OwnError = $null; LastDetail = $null }
}

# One slow-sampler pass: each part in its own try/catch, so one failing leaves the others running. A part that fails
# clears only its own fields (memory: memCommit, memCommitLimit, memPageIn; top programs: top). workstationError holds
# short fixed labels, never the exception text (it can carry a user's path); the full text goes to Context.ErrorLog once
# per distinct error. The pass clears workstationError only if it holds what this pass set last, so an error set
# elsewhere (the module failing to load) stays until its owner clears it.
function Invoke-WorkstationTick {
    param([hashtable]$State, [hashtable]$Context, [long]$NowMs)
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
#endregion 93
