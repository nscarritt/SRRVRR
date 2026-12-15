# Events decided on the server (spec section 4): ids that keep increasing, a shared queue any thread can add to, and
# one drain on the main thread that assigns ids, suppresses repeats, hands logged events and errors to the writers
# and publishes the in-memory events as a new array each time.
Set-StrictMode -Version 2

# The larger of now in ms and the last id + 1, so a clock that steps back can't reuse or reorder ids.
function New-EventId {
    param([long]$NowMs, [long]$LastId)
    [Math]::Max($NowMs, $LastId + 1)
}

# An event before the drain gives it an id and a time. Banner and Logged say where it goes; the drain marks it
# maintenance when Maintenance is on. Group names the thing the event is about (default: its key); a key is a repeat only
# when it's also the last kept in its group, so offline, back, offline again are three events.
function New-SrrEvent {
    param(
        [string]$Type, [ValidateSet('info', 'ok', 'warn', 'flag')][string]$Severity, [string]$Key, [hashtable]$Data = @{},
        [bool]$Banner = $false, [bool]$Logged = $false, [string]$Group
    )
    if (-not $Type) { throw 'An event needs a type.' }
    if (-not $Severity) { throw 'An event needs a severity.' }
    if (-not $Key) { throw "Event '$Type' needs a key for repeat suppression." }
    [pscustomobject]@{
        id = 0L; time = 0L; type = $Type; severity = $Severity; key = $Key; group = $(if ($Group) { $Group } else { $Key }); data = $Data
        maintenance = $false; banner = $Banner; logged = $Logged
    }
}

# An error for the crash and error log, raised from any thread like an event.
function New-SrrError {
    param([string]$Source, [string]$Message)
    [pscustomobject]@{ kind = 'error'; source = $Source; message = $Message }
}

function New-SrrQueue { , (New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]') }

function Add-SrrQueueItem {
    param([System.Collections.Concurrent.ConcurrentQueue[object]]$Queue, [object]$Item)
    $Queue.Enqueue($Item)
}

# The last Size events in memory. Published is replaced, never changed in place, so a reader serializing it can't
# fail with "collection was modified".
function New-EventStore {
    param([Parameter(Mandatory)][scriptblock]$Clock, [int]$Size = 200, [TimeSpan]$SuppressFor = [TimeSpan]::FromMinutes(10))
    [pscustomobject]@{ Clock = $Clock; Size = $Size; SuppressFor = $SuppressFor; Published = [object[]]@(); LastId = 0L; LastKept = @{} }
}

# Empties the queue. Writers: @{ Event = { param($event) }; Error = { param($source, $message) } }, either optional.
# Maintenance, when given, says whether Maintenance is on. Returns the number of events kept.
function Invoke-QueueDrain {
    param(
        [System.Collections.Concurrent.ConcurrentQueue[object]]$Queue, [object]$Store, [hashtable]$Writers = @{},
        [scriptblock]$Clock, [scriptblock]$Maintenance
    )
    $kept = New-Object System.Collections.Generic.List[object]
    $item = $null
    while ($Queue.TryDequeue([ref]$item)) {
        if ($item.PSObject.Properties['kind'] -and $item.kind -eq 'error') {
            if ($Writers['Error']) { & $Writers['Error'] $item.source $item.message }
            continue
        }
        $now = & $Clock
        $nowMs = $now.ToUnixTimeMilliseconds()
        $last = $Store.LastKept[$item.group]
        if ($last -and $last.Key -eq $item.key -and ($nowMs - $last.Ms) -lt $Store.SuppressFor.TotalMilliseconds) { continue }
        $Store.LastKept[$item.group] = @{ Key = $item.key; Ms = $nowMs }
        $item.id = New-EventId -NowMs $nowMs -LastId $Store.LastId
        $item.time = $nowMs
        if ($Maintenance) { $item.maintenance = [bool](& $Maintenance) }
        $Store.LastId = $item.id
        if ($item.logged -and $Writers['Event']) { & $Writers['Event'] $item }
        $kept.Add($item)
    }
    if ($kept.Count) {
        $all = New-Object System.Collections.Generic.List[object]
        $all.AddRange([object[]]$Store.Published)
        $all.AddRange($kept)
        $skip = [Math]::Max(0, $all.Count - $Store.Size)
        $Store.Published = [object[]]$all.GetRange($skip, $all.Count - $skip).ToArray()
    }
    $kept.Count
}

# The starting set of events (spec section 4, with the alerting changes of #133): severity (info, ok for a problem that has ended, warn, flag), whether it shows a banner, whether it's logged.
$script:EventTypes = @{
    'player-join' = @{ Severity = 'info'; Banner = $true; Logged = $false }
    'player-leave' = @{ Severity = 'info'; Banner = $true; Logged = $false }
    'service-offline' = @{ Severity = 'warn'; Banner = $true; Logged = $true }
    'service-back' = @{ Severity = 'ok'; Banner = $true; Logged = $true }
    'query-stopped' = @{ Severity = 'warn'; Banner = $true; Logged = $true }
    'query-back' = @{ Severity = 'ok'; Banner = $true; Logged = $true }
    'restart-pending' = @{ Severity = 'info'; Banner = $false; Logged = $true }
    'drive-health' = @{ Severity = 'flag'; Banner = $true; Logged = $true }
    'data-drive-missing' = @{ Severity = 'flag'; Banner = $true; Logged = $true }
    'drive-filling' = @{ Severity = 'warn'; Banner = $true; Logged = $true }
    'drive-full' = @{ Severity = 'flag'; Banner = $true; Logged = $true }
    'drive-space-ok' = @{ Severity = 'ok'; Banner = $false; Logged = $true }
    'data-fallback' = @{ Severity = 'flag'; Banner = $true; Logged = $true }
    'share-found' = @{ Severity = 'flag'; Banner = $true; Logged = $true }
    'vram-spill' = @{ Severity = 'warn'; Banner = $true; Logged = $true }   # 91
    'vram-spill-ended' = @{ Severity = 'ok'; Banner = $false; Logged = $true }   # 91
    'history-save-failed' = @{ Severity = 'warn'; Banner = $true; Logged = $true }
    'sampler-error' = @{ Severity = 'warn'; Banner = $false; Logged = $true }
    'worker-stopped' = @{ Severity = 'warn'; Banner = $false; Logged = $true }
    'maintenance-on' = @{ Severity = 'info'; Banner = $false; Logged = $true }
    'maintenance-off' = @{ Severity = 'info'; Banner = $false; Logged = $true }
    'valheim-start' = @{ Severity = 'info'; Banner = $false; Logged = $true }
    'valheim-stop' = @{ Severity = 'info'; Banner = $false; Logged = $true }
    'valheim-control-refused' = @{ Severity = 'warn'; Banner = $false; Logged = $true }
    'ai-job-done' = @{ Severity = 'info'; Banner = $true; Logged = $false }
    'ai-stopped-answering' = @{ Severity = 'warn'; Banner = $true; Logged = $true }
    'game-start' = @{ Severity = 'info'; Banner = $false; Logged = $true }   # 140: the Game card (v1.4.0)
    'game-stop' = @{ Severity = 'info'; Banner = $false; Logged = $true }   # 140
    'game-ai-vram' = @{ Severity = 'warn'; Banner = $true; Logged = $true }   # 143: the AI server holds video memory during a game
    'started' = @{ Severity = 'info'; Banner = $false; Logged = $true }
    'stopped' = @{ Severity = 'warn'; Banner = $false; Logged = $true }   # a clean stop (exit code 0)
    'crashed' = @{ Severity = 'flag'; Banner = $true; Logged = $true }   # #133: SRRVRR ended with a non-zero exit code
    'unclean-shutdown' = @{ Severity = 'flag'; Banner = $true; Logged = $true }   # #133: the last run left its marker behind (killed, or the PC lost power)
    'valheim-offline-unexpected' = @{ Severity = 'flag'; Banner = $true; Logged = $true }   # #133: Valheim went offline and nobody asked it to
}

# Valheim going offline is a warning when somebody asked for it (the page's Stop button, within WindowMs) and an error
# when nobody did. Any other event comes back as it was.
function Resolve-ValheimOffline {
    param([Parameter(Mandatory)]$Event, [long]$StopRequestedMs, [Parameter(Mandatory)][long]$NowMs, [long]$WindowMs = 600000)
    if ($Event.type -ne 'service-offline') { return $Event }
    if ((Get-Field $Event.data 'name') -ne 'Valheim') { return $Event }
    if ($StopRequestedMs -gt 0 -and $NowMs -ge $StopRequestedMs -and ($NowMs - $StopRequestedMs) -le $WindowMs) { return $Event }
    New-TypedEvent -Type 'valheim-offline-unexpected' -Data $Event.data -Key $Event.key -Group $Event.group
}

# What the marker left from the last run means. The PC did not restart since it was written (it started after the boot):
# SRRVRR was killed. The PC did restart: a power loss or crash if Windows logged an unexpected shutdown, else a planned restart.
function Get-ShutdownVerdict {
    param([long]$MarkerStartedMs, [long]$BootMs, [bool]$UnexpectedShutdownLogged)
    if ($MarkerStartedMs -ge $BootMs) { return 'killed' }
    if ($UnexpectedShutdownLogged) { return 'power-loss' }
    'restart'
}

# The marker: written at start, removed on any stop SRRVRR itself reports. Never throws; a folder that can't be written is no marker.
function Write-RunMarker([string]$Path, [long]$StartedMs, [int]$ProcessId) {
    try {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($Path, (ConvertTo-Json -Compress -InputObject ([ordered]@{ startedMs = $StartedMs; pid = $ProcessId })))
        $true
    } catch { $false }
}
function Read-RunMarker([string]$Path) {
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $null }
        $j = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
        if ($null -eq $j.startedMs) { return $null }
        @{ StartedMs = [long]$j.startedMs; ProcessId = [int]$j.pid }
    } catch { $null }
}
function Remove-RunMarker([string]$Path) { try { if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force } } catch { $null = $_ } }

function Get-EventTypes { $script:EventTypes.Clone() }

# An event of a known type, its severity, banner and logging taken from the table. Key defaults to the type.
function New-TypedEvent {
    param([string]$Type, [hashtable]$Data = @{}, [string]$Key, [string]$Group)
    $t = $script:EventTypes[$Type]
    if (-not $t) { throw "Unknown event type '$Type'." }
    if (-not $Key) { $Key = $Type }
    New-SrrEvent -Type $Type -Severity $t.Severity -Key $Key -Data $Data -Banner $t.Banner -Logged $t.Logged -Group $Group
}

# A list comes back unrolled, so an empty one is $null.
function Get-Field([object]$Table, [string]$Name) {
    if ($Table -is [Collections.IDictionary] -and $Table.Contains($Name)) { $Table[$Name] } else { $null }
}
# The Field value of each row (a hashtable) in Rows, as a list.
function Get-RowValues([object]$Rows, [string]$Field) {
    $values = New-Object System.Collections.Generic.List[object]
    foreach ($r in $Rows) { if ($r -is [Collections.IDictionary] -and $null -ne $r[$Field]) { $values.Add($r[$Field]) } }
    , $values
}

# What changed between two readings of the state. Nothing on the first observation (no replay): a section missing
# from either reading raises nothing (drive space excepted: a drive not seen before counts as coming from ok). Maintenance, start and stop, the data folder, history saves and errors are
# raised by their owners with New-TypedEvent.
function Get-StateEvents {
    param([object]$Old, [object]$New)
    $out = New-Object System.Collections.Generic.List[object]
    # The first reading (no Old) still raises drive-space events: a drive first seen as full counts as coming from ok.
    if (-not $New) { return }
    $oa = Get-Field $Old 'activity'; $na = Get-Field $New 'activity'
    foreach ($name in 'Valheim', 'Plex') {
        $o = Get-Field $oa $name; $n = Get-Field $na $name
        if (-not $o -or -not $n) { continue }
        $oErr = Get-Field $o 'error'; $nErr = Get-Field $n 'error'
        if (-not $oErr -and $nErr -and (Get-Field $n 'alert')) { $out.Add((New-TypedEvent -Type 'query-stopped' -Data @{ name = $name; error = [string]$nErr } -Key "query-stopped|$name" -Group "query|$name")) }
        elseif ($oErr -and (Get-Field $o 'alert') -and -not $nErr) { $out.Add((New-TypedEvent -Type 'query-back' -Data @{ name = $name } -Key "query-back|$name" -Group "query|$name")) }
        # Plex streams raise no event (#57: a banner for every short episode was constant); only Valheim players do.
        if ($oErr -or $nErr -or $name -ne 'Valheim') { continue }
        $op = Get-Field $o 'players'; $np = Get-Field $n 'players'
        if ($null -eq $op -or $null -eq $np -or $op -eq $np) { continue }
        $oNames = Get-RowValues (Get-Field $o 'names') 'name'
        $nNames = Get-RowValues (Get-Field $n 'names') 'name'
        $up = $np -gt $op
        $who = New-Object System.Collections.Generic.List[object]
        if ($up) { foreach ($x in $nNames) { if (-not $oNames.Contains($x)) { $who.Add($x) } } }
        else { foreach ($x in $oNames) { if (-not $nNames.Contains($x)) { $who.Add($x) } } }
        $type = if ($up) { 'player-join' } else { 'player-leave' }
        $out.Add((New-TypedEvent -Type $type -Data @{ players = [int]$np; change = [int][Math]::Abs($np - $op); who = $who.ToArray() } -Key "$type|$np|$($who -join ',')" -Group 'valheim-players'))
    }
    # Plain loops below, not pipelines: this runs every second, and Where-Object / ForEach-Object cost about 10 ms.
    $os = @{}
    foreach ($s in (Get-Field $Old 'services')) { if ($s -is [Collections.IDictionary]) { $os[[string]$s['name']] = [bool]$s['online'] } }
    foreach ($s in (Get-Field $New 'services')) {
        if ($s -isnot [Collections.IDictionary]) { continue }
        $name = [string]$s['name']; $on = [bool]$s['online']
        if (-not $os.ContainsKey($name) -or $os[$name] -eq $on) { continue }
        $type = if ($on) { 'service-back' } else { 'service-offline' }
        $out.Add((New-TypedEvent -Type $type -Data @{ name = $name } -Key "$type|$name" -Group "service|$name"))
    }
    # Only a real false counts as "was not pending": $null means the slow sampler hasn't checked yet.
    if ((Get-Field $Old 'restartPending') -is [bool] -and -not (Get-Field $Old 'restartPending') -and (Get-Field $New 'restartPending') -eq $true) {
        $out.Add((New-TypedEvent -Type 'restart-pending' -Data @{ reason = [string](Get-Field $New 'restartReason') }))
    }
    $od = @{}
    foreach ($d in (Get-Field $Old 'drives')) { if ($d -is [Collections.IDictionary]) { $od[[string]$d['letter']] = [string]$d['health'] } }
    foreach ($d in (Get-Field $New 'drives')) {
        if ($d -isnot [Collections.IDictionary]) { continue }
        $letter = [string]$d['letter']; $health = [string]$d['health']
        if (-not $od.ContainsKey($letter) -or $od[$letter] -eq $health) { continue }
        $type = if ($health -eq 'Missing') { 'data-drive-missing' } else { 'drive-health' }
        $out.Add((New-TypedEvent -Type $type -Data @{ letter = $letter; health = $health; was = $od[$letter] } -Key "$type|$letter|$health" -Group "drive|$letter"))
    }
    # Drive space (spec 0.8 section 3): the slow sampler puts a level (ok, filling, full) on each drive. A drive not in
    # Old, even on the very first reading, counts as coming from ok. Missing drives and drives without a level are skipped.
    $ol = @{}
    foreach ($d in (Get-Field $Old 'drives')) { if ($d -is [Collections.IDictionary] -and $d['level']) { $ol[[string]$d['letter']] = [string]$d['level'] } }
    foreach ($d in (Get-Field $New 'drives')) {
        if ($d -isnot [Collections.IDictionary] -or [string]$d['health'] -eq 'Missing' -or -not $d['level']) { continue }
        $letter = [string]$d['letter']; $level = [string]$d['level']
        $was = if ($ol.ContainsKey($letter)) { $ol[$letter] } else { 'ok' }
        if ($was -eq $level) { continue }
        $type = if ($level -eq 'full') { 'drive-full' } elseif ($level -eq 'ok') { 'drive-space-ok' } elseif ($was -eq 'ok') { 'drive-filling' } else { $null }
        if (-not $type) { continue }
        $size = [double]$d['size']
        $free = [double]$d['free']
        $used = if ($size -gt 0) { 100.0 * ($size - $free) / $size } else { 0.0 }
        $out.Add((New-TypedEvent -Type $type -Data @{ letter = $letter; usedPercent = [int][Math]::Round($used); freeGB = [Math]::Round($free / 1GB, 1) } -Key "$type|$letter" -Group "drive-space|$letter"))
    }
    $out
}
# The copy of an event that goes to a log: no player, user or device names and no titles, only counts (spec 4).
function ConvertTo-LoggedEvent {
    param([object]$Item)
    $data = [ordered]@{}
    foreach ($k in @($Item.data.Keys)) { if ($k -notin 'who', 'names', 'user', 'title', 'device', 'app', 'key') { $data[$k] = $Item.data[$k] } }
    [ordered]@{ id = $Item.id; time = $Item.time; type = $Item.type; severity = $Item.severity; maintenance = $Item.maintenance; data = $data }
}

# The drain's Event writer for an events-YYYY-MM-DD.jsonl daily log: one JSON object per line, flags written past
# the daily cap.
function New-EventLogWriter {
    param([Parameter(Mandatory)][object]$Log)
    $convert = ${function:ConvertTo-LoggedEvent}
    { param($e) $Log.Write((ConvertTo-Json -InputObject (& $convert $e) -Compress -Depth 5), ($e.severity -eq 'flag')) }.GetNewClosure()
}

Export-ModuleMember -Function New-EventId, New-SrrEvent, New-SrrError, New-SrrQueue, Add-SrrQueueItem, New-EventStore, Invoke-QueueDrain,
    Get-EventTypes, New-TypedEvent, Get-StateEvents, Resolve-ValheimOffline, Get-ShutdownVerdict, Write-RunMarker, Read-RunMarker, Remove-RunMarker, ConvertTo-LoggedEvent, New-EventLogWriter
