# Counter math for the samplers. Counters are read a whole category at a time, and each value is worked out
# from the change since the previous read. Snapshots are shaped like PerformanceCounterCategory.ReadCategory():
# category -> counter -> instance -> object with .Sample and .RawValue. Nothing here reads counters, processes or
# the clock itself: the fast sampler passes them in (see New-FastTickContext).

# @{ instance = value } for one counter, between the previous read and this one.
function Get-CounterDelta {
    param($Previous, $Current, [string]$Category, [string]$Counter)
    $out = @{}
    if (-not $Previous -or -not $Current -or -not $Current.ContainsKey($Category) -or -not $Previous.ContainsKey($Category)) { return $out }
    $now = $Current[$Category][$Counter]; $old = $Previous[$Category][$Counter]
    if (-not $now -or -not $old) { return $out }
    foreach ($inst in $now.Keys) {
        $o = $old[$inst]
        if ($o) { $out[$inst] = [Diagnostics.CounterSample]::Calculate($o.Sample, $now[$inst].Sample) }
    }
    $out
}

function Get-CounterSum([hashtable]$Values) {
    $t = 0.0
    foreach ($v in $Values.Values) { $t += $v }
    $t
}

function Get-CpuTotal([hashtable]$Values) {
    $cpu = 0
    if ($Values.ContainsKey('_Total')) { $cpu = $Values['_Total'] }
    [math]::Min(100.0, $cpu)
}

# Like Task Manager: add up every process on each engine, then report the busiest engine.
function Get-GpuUsage {
    param([hashtable]$Utilization, [string]$GpuLuid)
    $engines = @{}
    $byProcess = @{}   # process id -> @{ engine = utilization }
    foreach ($k in $Utilization.Keys) {
        if ($k -match 'pid_(\d+)_luid_(\w+?_\w+?)_phys_(\d+)_eng_(\d+)_engtype_(.*)$') {
            if ($GpuLuid -and $matches[2] -ne $GpuLuid) { continue }   # another GPU
            $key = "$($matches[2])|$($matches[3])|$($matches[4])"
            if (-not $engines.ContainsKey($key)) { $engines[$key] = @{ v = 0.0; t = $matches[5] } }
            $engines[$key].v += $Utilization[$k]
            $procId = [int]$matches[1]
            if (-not $byProcess.ContainsKey($procId)) { $byProcess[$procId] = @{} }
            $byProcess[$procId][$key] += $Utilization[$k]
        }
    }
    $gpu = 0; $engine = ''
    foreach ($e in $engines.Values) { if ($e.v -gt $gpu) { $gpu = $e.v; $engine = $e.t } }
    @{ Gpu = $gpu; Engine = $engine; ByProcess = $byProcess }
}

function Get-GpuMemory {
    param([hashtable]$Values, [string]$GpuLuid)
    $total = 0
    foreach ($k in $Values.Keys) { if (-not $GpuLuid -or $k -like "luid_${GpuLuid}_*") { $total += $Values[$k] } }
    $total
}

# Read/write speed per drive letter (the LogicalDisk counters' "C:", "D:" ... instances).
function Get-DiskIO {
    param([hashtable]$Reads, [hashtable]$Writes)
    $io = @{}
    foreach ($k in $Reads.Keys) {
        if ($k -match '^[A-Za-z]:$') { $io[$k.ToUpper()] = @{ r = [math]::Round($Reads[$k]); w = [math]::Round($Writes[$k]) } }
    }
    $io
}

# Process id -> private working set, from the Process category.
function Get-PrivateMemory($Current) {
    $out = @{}
    if ($Current -and $Current.ContainsKey('Process')) {
        $ids = $Current['Process']['ID Process']; $ws = $Current['Process']['Working Set - Private']
        if ($ids -and $ws) { foreach ($k in $ws.Keys) { $i = $ids[$k]; if ($i) { $out[[int]$i.RawValue] = $ws[$k].RawValue } } }
    }
    $out
}

# Per-process rows: CPU and GPU the way Task Manager counts them, memory as a share of RAM.
# Returns @{ Rows; CpuTimes }, CpuTimes being each process's CPU seconds for the next call.
function Get-ServiceRows {
    param(
        [object[]]$Services, [object[]]$Processes, [hashtable]$PrivateMemory, [hashtable]$CpuTimes,
        [hashtable]$GpuByProcess, $Net, [double]$Elapsed, [int]$Cores, [double]$TotalRam
    )
    $nextCpuTimes = @{}
    $rows = @()
    foreach ($svc in $Services) {
        $group = @($Processes | Where-Object { $_.ProcessName -like $svc.match })
        if (-not ($group | Where-Object { $_.ProcessName -eq $svc.main })) {
            $rows += @{ name = $svc.name; icon = $svc.icon; online = $false }
            continue
        }
        $cpuSec = 0.0; $mem = 0; $sent = 0; $recv = 0; $gpuEngines = @{}
        foreach ($p in $group) {
            $mem += if ($PrivateMemory.ContainsKey($p.Id)) { $PrivateMemory[$p.Id] } else { $p.WorkingSet64 }
            try {
                $t = $p.TotalProcessorTime.TotalSeconds
                if ($null -ne $t) {   # $null when the property can't be read
                    if ($CpuTimes.ContainsKey($p.Id)) { $cpuSec += $t - $CpuTimes[$p.Id] }
                    $nextCpuTimes[$p.Id] = $t
                }
            } catch { $null = $_ }   # process exited or is not readable
            if ($GpuByProcess.ContainsKey($p.Id)) {
                foreach ($e in $GpuByProcess[$p.Id].Keys) { $gpuEngines[$e] += $GpuByProcess[$p.Id][$e] }
            }
            $bytes = $null
            if ($Net -and $Net.TryGetValue($p.Id, [ref]$bytes)) { $sent += $bytes[0]; $recv += $bytes[1] }
        }
        $procGpu = 0
        foreach ($v in $gpuEngines.Values) { if ($v -gt $procGpu) { $procGpu = $v } }
        $rows += @{
            name      = $svc.name
            icon      = $svc.icon
            online    = $true
            cpu       = [math]::Round([math]::Min(100.0, 100 * $cpuSec / ($Elapsed * $Cores)), 1)
            # The same CPU time in whole cores (1.0 = one core flat out); shows when a mostly single-threaded
            # server like Valheim is maxing out its main thread.
            coresUsed = [math]::Round($cpuSec / $Elapsed, 1)
            mem       = [math]::Round(100 * $mem / $TotalRam, 1)
            gpu       = [math]::Round([math]::Min(100.0, $procGpu), 1)
            tx        = if ($Net) { [math]::Round($sent / $Elapsed) } else { $null }
            rx        = if ($Net) { [math]::Round($recv / $Elapsed) } else { $null }
        }
    }
    @{ Rows = $rows; CpuTimes = $nextCpuTimes }
}

# What to log about the network tracer, given its status now and when it was last logged (each a hashtable of
# ErrorText, ErrorType, ErrorCount, Alive): $null, or @{ Level; Message } when the error count rose or the
# tracer's thread stopped.
function Get-TracerLogEntry {
    param([hashtable]$Current, [hashtable]$LastLogged)
    if ($LastLogged.Alive -and -not $Current.Alive) { return @{ Level = 'ERROR'; Message = "network tracer thread stopped$(if ($Current.ErrorText) { " (last error: $($Current.ErrorType): $($Current.ErrorText))" })" } }
    if ($Current.ErrorCount -gt $LastLogged.ErrorCount) {
        $new = $Current.ErrorCount - $LastLogged.ErrorCount   # errors since the last line, this one included
        return @{ Level = 'ERROR'; Message = "network tracer: $($Current.ErrorType): $($Current.ErrorText)$(if ($new -gt 1) { " ($new more since the last line)" })" }
    }
    $null
}

# The video memory spill rule (#91). One watch per fast sampler; a state flips only after its condition has held
# for the hold time. A clock that goes back, or a forward gap of more than MaxGapMs between readings (a sleep, a
# stalled sampler), restarts the hold; a total of 0 or less forces not spilling.
function New-SpillWatch {
    @{ Spilling = $false; SinceMs = $null; LastMs = $null }
}

function Update-SpillWatch {
    param([hashtable]$Watch, [double]$Dedicated, [double]$Total, [double]$Shared, [long]$NowMs,
          [double]$StartPercent = 95, [double]$StartShared = 1GB, [int]$StartMs = 10000,
          [double]$EndPercent = 90, [double]$EndShared = 512MB, [int]$EndMs = 30000, [int]$MaxGapMs = 5000)
    if ($null -ne $Watch.LastMs -and ($NowMs -lt $Watch.LastMs -or $NowMs - $Watch.LastMs -gt $MaxGapMs)) { $Watch.SinceMs = $null }
    $Watch.LastMs = $NowMs
    if ($Total -le 0) { $Watch.Spilling = $false; $Watch.SinceMs = $null; return [bool]$false }
    if ($Watch.Spilling) {
        $cond = ($Dedicated -lt $Total * $EndPercent / 100) -or ($Shared -lt $EndShared); $hold = $EndMs
    } else {
        $cond = ($Dedicated -ge $Total * $StartPercent / 100) -and ($Shared -ge $StartShared); $hold = $StartMs
    }
    if (-not $cond) { $Watch.SinceMs = $null; return [bool]$Watch.Spilling }
    if ($null -eq $Watch.SinceMs) { $Watch.SinceMs = $NowMs }
    if ($NowMs - $Watch.SinceMs -ge $hold) { $Watch.Spilling = -not $Watch.Spilling; $Watch.SinceMs = $null }
    [bool]$Watch.Spilling
}

# Everything the fast tick needs that isn't the state itself. CpuTimes is kept here between ticks.
function New-FastTickContext {
    param(
        [scriptblock]$Reader, [scriptblock]$Processes, [scriptblock]$Tracer, [object[]]$Services, [double]$TotalRam,
        [string]$GpuLuid, [int]$Cores, [string[]]$CpuCounter, $TickStopwatch, $IntervalStopwatch, $History,
        [bool]$Workstation = $false, [double]$GpuTotal = 0, $Day = $null, [string[]]$Lines = $null,
        [hashtable]$GameLink = $null, [scriptblock]$FpsReader = $null, [hashtable]$Trend = $null
    )
    # Without -Lines the history lines are what v0.10.0 kept (the 15-minute store ignores names it doesn't hold).
    if (-not $Lines) { $Lines = @('cpu', 'mem', 'gpu', 'rx', 'tx') + $(if ($Workstation) { @('vram', 'vramShared') } else { @() }) }
    @{
        Reader = $Reader; Processes = $Processes; Tracer = $Tracer; Services = $Services; TotalRam = $TotalRam
        GpuLuid = $GpuLuid; Cores = $Cores; CpuCounter = $CpuCounter; TickStopwatch = $TickStopwatch
        IntervalStopwatch = $IntervalStopwatch; CpuTimes = @{}; History = $History
        Workstation = $Workstation; GpuTotal = $GpuTotal; Spill = (New-SpillWatch); Day = $Day; Lines = $Lines
        GameLink = $GameLink; FpsReader = $FpsReader; Fps = @{}; Trend = $Trend   # the Game card (Workstation.psm1, region 140): the link the slow sampler writes, and RivaTuner's reader
    }
}

# One reading: reads the counters, works out every value, and writes it into the shared state.
# Returns the snapshot to pass as -Previous next time (the old one again if this read failed).
function Invoke-FastTick {
    param([hashtable]$State, [hashtable]$Context, $Previous, [DateTimeOffset]$Now)
    $Context.TickStopwatch.Restart()
    try {
        $cur = & $Context.Reader
        $elapsed = $Context.IntervalStopwatch.Elapsed.TotalSeconds
        $Context.IntervalStopwatch.Restart()
        if ($Previous) {
            $cpu = Get-CpuTotal (Get-CounterDelta $Previous $cur $Context.CpuCounter[0] $Context.CpuCounter[1])
            $gpu = Get-GpuUsage -Utilization (Get-CounterDelta $Previous $cur 'GPU Engine' 'Utilization Percentage') -GpuLuid $Context.GpuLuid
            $rows = Get-ServiceRows -Services $Context.Services -Processes @(& $Context.Processes) `
                -PrivateMemory (Get-PrivateMemory $cur) -CpuTimes $Context.CpuTimes -GpuByProcess $gpu.ByProcess `
                -Net (& $Context.Tracer) -Elapsed $elapsed -Cores $Context.Cores -TotalRam $Context.TotalRam
            $Context.CpuTimes = $rows.CpuTimes
            $State.services = $rows.Rows
            $State.cpu = [math]::Round($cpu, 1)
            $State.memUsed = $Context.TotalRam - (Get-CounterSum (Get-CounterDelta $Previous $cur 'Memory' 'Available Bytes'))
            $State.rx = [math]::Round((Get-CounterSum (Get-CounterDelta $Previous $cur 'Network Interface' 'Bytes Received/sec')))
            $State.tx = [math]::Round((Get-CounterSum (Get-CounterDelta $Previous $cur 'Network Interface' 'Bytes Sent/sec')))
            $State.gpu = [math]::Round([math]::Min(100.0, $gpu.Gpu), 1)
            $State.gpuEngine = $gpu.Engine
            $State.gpuMem = Get-GpuMemory -Values (Get-CounterDelta $Previous $cur 'GPU Adapter Memory' 'Dedicated Usage') -GpuLuid $Context.GpuLuid
            if ($Context.Workstation) {   # video memory on the Workstation (#91): shared memory and the spill rule
                $State.gpuShared = Get-GpuMemory -Values (Get-CounterDelta $Previous $cur 'GPU Adapter Memory' 'Shared Usage') -GpuLuid $Context.GpuLuid
                $State.gpuSpill = [bool](Update-SpillWatch -Watch $Context.Spill -Dedicated $State.gpuMem -Total $Context.GpuTotal `
                    -Shared $State.gpuShared -NowMs $Now.ToUnixTimeMilliseconds())
                if ($Context.GameLink) {
                    # The Game card must never cost the rest of the tick (ts, ready, history): a failure here gives no games.
                    # The message is dropped, not kept in State.error: it can hold a game's install folder.
                    try { Invoke-GameFastTick -State $State -Link $Context.GameLink -GpuByProcess $gpu.ByProcess -Fps $Context.Fps -FpsReader $Context.FpsReader -NowMs $Now.ToUnixTimeMilliseconds() -Trend $Context.Trend }
                    catch {
                        $State.gamesOk = $false
                        $State.games = @()
                        # No rows, so no rings either: a game that comes back must not continue an old line.
                        try { if ($Context.Trend) { $Context.Trend.Clear() } } catch { $null = $_ }
                    }
                }
            }
            $State.diskIO = Get-DiskIO -Reads (Get-CounterDelta $Previous $cur 'LogicalDisk' 'Disk Read Bytes/sec') `
                -Writes (Get-CounterDelta $Previous $cur 'LogicalDisk' 'Disk Write Bytes/sec')
            $State.ts = $Now.ToUnixTimeMilliseconds()
            $State.tickMs = [int][math]::Round($Context.TickStopwatch.Elapsed.TotalMilliseconds)
            $State.error = $null
            $State.ready = $true
            # The graph history (modules\History.psm1): memory as a percent of the total, like the page draws it.
            if ($Context.History) {
                $ms = $Now.ToUnixTimeMilliseconds(); $h = $Context.History
                $lines = $Context.Lines
                $readings = [double[]]@(Get-HistoryReadings -State $State -TotalRam $Context.TotalRam -Lines $lines)
                for ($i = 0; $i -lt $lines.Count; $i++) { $h.Append($lines[$i], $readings[$i], $ms) }
                if ($Context.Day) { $Context.Day.Offer($ms, $readings) }   # the 24-hour store, same readings (modules\DayHistory.psm1)
            }
        }
        return $cur
    } catch {
        $State.error = $_.Exception.Message
        if ($Context.GameLink) { $State.gamesOk = $false }   # the games on the page are now old
        return $Previous
    }
}

# How long the fast sampler sleeps: until 20 ms past the next whole second, so each tick lands in its own second
# (a plain 1000 ms sleep drifts and skips a second every minute or two, which shows as a gap in the graphs).
function Get-TickWait([DateTime]$Now) {
    $wait = 1020 - $Now.Millisecond
    if ($wait -gt 1000) { $wait -= 1000 }
    $wait
}

# One history reading as a double: only real numbers count (a string, even '12', and infinity are missing).
function ConvertTo-HistoryNumber($Value) {
    if ($null -eq $Value) { return [double]::NaN }
    if ($Value -is [System.Management.Automation.PSObject]) { $Value = $Value.BaseObject }
    if ($Value -is [double] -or $Value -is [float] -or $Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or
        $Value -is [byte] -or $Value -is [decimal] -or $Value -is [uint32] -or $Value -is [uint64] -or
        $Value -is [uint16] -or $Value -is [sbyte]) {
        $d = [double]$Value
        if ([double]::IsInfinity($d)) { return [double]::NaN }
        return $d
    }
    [double]::NaN
}

# A key of a hashtable (or object), or $null when there is no such key.
function Get-HistoryField($Table, [string]$Key) {
    if ($null -eq $Table) { return $null }
    if ($Table -is [System.Collections.IDictionary]) { if ($Table.Contains($Key)) { return $Table[$Key] }; return $null }
    $p = $Table.PSObject.Properties[$Key]
    if ($p) { return $p.Value }
    $null
}

# The history readings for $Lines, in that order ([double[]]; NaN where a reading is missing, never 0) (T100-02).
function Get-HistoryReadings {
    param([hashtable]$State, [double]$TotalRam, [string[]]$Lines)
    $activity = Get-HistoryField $State 'activity'
    foreach ($name in $Lines) {
        $v = [double]::NaN
        switch ($name) {
            { $_ -in 'cpu', 'gpu', 'rx', 'tx', 'gpuTemp', 'gpuPower' } { $v = ConvertTo-HistoryNumber (Get-HistoryField $State $name) }
            'mem' {
                $used = ConvertTo-HistoryNumber (Get-HistoryField $State 'memUsed')
                if ($TotalRam -ne 0 -and -not [double]::IsNaN($used)) { $v = [math]::Round(100 * $used / $TotalRam, 1) }
            }
            'plexStreams'    { $v = ConvertTo-HistoryNumber (Get-HistoryField (Get-HistoryField $activity 'Plex') 'streams') }
            'plexTranscodes' { $v = ConvertTo-HistoryNumber (Get-HistoryField (Get-HistoryField $activity 'Plex') 'transcoding') }
            'valheimPlayers' { $v = ConvertTo-HistoryNumber (Get-HistoryField (Get-HistoryField $activity 'Valheim') 'players') }
            'vram'       { $g = ConvertTo-HistoryNumber (Get-HistoryField $State 'gpuMem'); if (-not [double]::IsNaN($g)) { $v = [math]::Round($g / 1GB, 2) } }
            'vramShared' { $g = ConvertTo-HistoryNumber (Get-HistoryField $State 'gpuShared'); if (-not [double]::IsNaN($g)) { $v = [math]::Round($g / 1GB, 2) } }
        }
        [double]$v
    }
}

Export-ModuleMember -Function Get-TickWait, Get-CounterDelta, Get-CounterSum, Get-CpuTotal, Get-GpuUsage, Get-GpuMemory, Get-DiskIO,
    Get-PrivateMemory, Get-ServiceRows, Get-TracerLogEntry, New-FastTickContext, Invoke-FastTick, New-SpillWatch, Update-SpillWatch, Get-HistoryReadings
