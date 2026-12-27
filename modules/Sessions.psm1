# How a player's time on a game server went: sessions, what counts as a problem, and the rating (session reports,
# docs\specs\2026-12-27-srrvrr-session-reports-design.md). Nothing here knows which game it is: a game's own module turns
# its log into events (join, leave, death, timeout, save) and the caller passes them in with the time. Nothing here reads
# the clock, a file or the network. Times are milliseconds since 1970.
Set-StrictMode -Version 2

# Every limit, in one place, to be tuned after some weeks of real sessions (spec D3).
function Get-SessionLimits {
    @{
        FreezeMs         = 2000     # no packet from a player for this long is a freeze
        OverlapMs        = 1000     # and shared with another player's when they overlap this much
        SlowReplyMs      = 250      # a server reply over this is slow (the page's amber limit)
        SlowReplyShare   = 0.05     # Rough: more than this share of the replies slow,
        SlowReplyMin     = 3        # and at least this many
        ReplyEveryMs     = 10000    # how far apart the server is asked
        NoReplyMs        = 30000    # Bad: no reply for this long in a row
        BadFreezeMaxMs   = 60000    # Bad: freezes adding up to this,
        BadFreezeShare   = 0.05     # or to this share of the session when that is less,
        BadFreezeMinMs   = 10000    # and never for less than this
        RoughFreezeCount = 3        # Rough: this many freezes,
        RoughFreezeMs    = 10000    # or this much in all
        ReturnMs         = 300000   # back within this long of leaving
        ShortMs          = 300000   # shorter than this, with no problem, is too short to rate
        DownAfterLeaveMs = 60000    # the server going down this soon after a leave explains the leave
        SettleMs         = 2000     # a timeout line this close to a leave, before or after, belongs to it
        SaveShownMs      = 2000     # a save pause worth showing
    }
}

# How long a session was, in plain units, rounded down.
function Format-SessionLength([long]$Ms) {
    $s = [Math]::Floor([Math]::Max([long]0, $Ms) / 1000)   # [long]: 0 alone picks the 32-bit Max, which ends at 24 days
    if ($s -lt 60) { return "$s s" }
    $m = [Math]::Floor($s / 60)
    if ($m -lt 60) { return "$m min" }
    $h = [Math]::Floor($m / 60); $m = $m % 60
    if ($m) { "$h h $m min" } else { "$h h" }
}

# One player's time on the server. End is '' while they are online, then 'quit', 'lost' (the connection) or 'down' (the
# server). MeasuredFromMs is set only when the player was already online when SRRVRR started.
function New-Session {
    param([Parameter(Mandatory)][string]$Id, [string]$Name, [Parameter(Mandatory)][long]$JoinMs, $MeasuredFromMs = $null)
    [pscustomobject]@{
        Id = $Id; Name = $Name; JoinMs = $JoinMs; MeasuredFromMs = $MeasuredFromMs; LeaveMs = $null; End = ''; HostStopped = $false
        Deaths = 0; LongestSaveMs = 0
        Replies = (New-Object System.Collections.Generic.List[int]); NoReplyMs = [long]0; NoReplySinceMs = $null
        Freezes = (New-Object System.Collections.Generic.List[object]); TrafficMeasured = $false
        ReturnedAfterMs = $null; Unsure = $false   # Unsure: the name may be another player's
        LeftAtMs = $null; Reported = $false   # the book's own: the leave as it was given, and whether its report went out
    }
}

# The rating and its reasons (spec D3): @{ Rating = 'Bad' | 'Rough' | 'Good' | 'NoProblems' | 'TooShort'; Why }. Why holds
# the reasons for that rating only.
function Get-SessionRating {
    param([Parameter(Mandatory)]$Session, [hashtable]$Limits = (Get-SessionLimits))
    $s = $Session; $length = [long]$s.LeaveMs - [long]$s.JoinMs
    $frozen = [long]0; $freezes = 0; foreach ($f in $s.Freezes) { $freezes++; $frozen += [long]$f.EndMs - [long]$f.StartMs }
    $froze = if ($freezes -eq 1) { "connection froze once, for $(Format-SessionLength $frozen)" } else { "connection froze $freezes times, $(Format-SessionLength $frozen) in all" }
    $replies = 0; $slow = 0; foreach ($r in $s.Replies) { $replies++; if ($r -gt $Limits.SlowReplyMs) { $slow++ } }

    $bad = New-Object System.Collections.Generic.List[string]
    if ($s.End -eq 'lost') { $bad.Add('lost connection' + $(if ($null -ne $s.ReturnedAfterMs) { ", came back $(Format-SessionLength $s.ReturnedAfterMs) later" })) }
    if ($s.End -eq 'down') { $bad.Add('the server went down') }
    if ($s.NoReplyMs -ge $Limits.NoReplyMs) { $bad.Add("the server gave no reply for $(Format-SessionLength $s.NoReplyMs)") }
    if ($frozen -ge [Math]::Max([double]$Limits.BadFreezeMinMs, [Math]::Min([double]$Limits.BadFreezeMaxMs, $Limits.BadFreezeShare * $length))) { $bad.Add($froze) }
    if ($bad.Count) { return @{ Rating = 'Bad'; Why = $bad.ToArray() } }

    $rough = New-Object System.Collections.Generic.List[string]
    if ($slow -ge $Limits.SlowReplyMin -and $slow / $replies -gt $Limits.SlowReplyShare) { $rough.Add("the server was slow to reply for $(Format-SessionLength ($slow * $Limits.ReplyEveryMs))") }
    if ($freezes -ge $Limits.RoughFreezeCount -or $frozen -ge $Limits.RoughFreezeMs) { $rough.Add($froze) }
    if ($null -ne $s.ReturnedAfterMs -and -not $s.HostStopped) { $rough.Add("came back $(Format-SessionLength $s.ReturnedAfterMs) after leaving") }
    if ($rough.Count) { return @{ Rating = 'Rough'; Why = $rough.ToArray() } }

    $rating = if ($length -lt $Limits.ShortMs) { 'TooShort' } elseif ($replies -and $s.TrafficMeasured) { 'Good' } else { 'NoProblems' }
    @{ Rating = $rating; Why = @() }
}

# Everyone's sessions, from the events. Apply(event), Reply(now, ms or $null for no answer), Down(now, hostStopped) and
# Tick(now), which returns what there is to say, in order: @{ Action; Sessions } with Action 'report' (one session that has
# settled), 'down' (everyone online when the server died, together) or 'update' (one reported session that changed).
# An event with Live = $false is from before SRRVRR started (StartMs): it says who is online and is never reported.
function New-SessionBook([hashtable]$Limits = (Get-SessionLimits), $StartMs = $null) {
    $b = [pscustomobject]@{
        Limits = $Limits; StartMs = $StartMs; Open = @{}
        Left = (New-Object System.Collections.Generic.List[object])       # ended, still settling or able to change
        Timeouts = (New-Object System.Collections.Generic.List[long])
        Items = (New-Object System.Collections.Generic.List[object])      # what the next Tick returns
    }
    $b | Add-Member ScriptMethod Close {
        param($Session, [string]$End, [long]$AtMs)
        $Session.End = $End; $Session.LeftAtMs = $AtMs
        $Session.LeaveMs = [Math]::Max($Session.JoinMs, $AtMs)   # a clock that stepped back gives 0, never less
        $this.Open.Remove($Session.Id)
    }
    $b | Add-Member ScriptMethod Update { param($Session) if ($Session.Reported) { $this.Items.Add(@{ Action = 'update'; Sessions = @($Session) }) } }
    $b | Add-Member ScriptMethod Apply {
        param($Event)
        $live = -not $Event.ContainsKey('Live') -or $Event.Live
        switch ($Event.Type) {
            'join' {
                # Back soon after leaving. It says nothing after a stop by the host or a server that went down.
                foreach ($s in $this.Left) {
                    $gap = $Event.AtMs - $s.LeftAtMs
                    if ($s.Id -eq $Event.Id -and -not $s.Unsure -and -not $Event['Unsure'] -and $null -eq $s.ReturnedAfterMs -and -not $s.HostStopped -and $s.End -ne 'down' -and $gap -ge 0 -and $gap -le $this.Limits.ReturnMs) {
                        $s.ReturnedAfterMs = $gap; $this.Update($s)
                    }
                }
                $this.Open[$Event.Id] = New-Session -Id $Event.Id -Name $Event.Name -JoinMs $Event.AtMs -MeasuredFromMs $(if ($live) { $null } else { $this.StartMs })
                $this.Open[$Event.Id].Unsure = [bool]$Event['Unsure']
            }
            'leave' {
                $s = $this.Open[$Event.Id]
                if ($s) { $this.Close($s, 'quit', $Event.AtMs); if ($live) { $this.Left.Add($s) } }
            }
            'death' { $s = $this.Open[$Event.Id]; if ($s) { $s.Deaths++ } }
            'forget' { $this.Open.Clear() }   # they were on in a run of the server that is over
            'timeout' { if ($live) { $this.Timeouts.Add([long]$Event.AtMs) } }
            'save' { foreach ($s in $this.Open.Values) { if ($Event.Ms -gt $s.LongestSaveMs) { $s.LongestSaveMs = $Event.Ms } } }
        }
    }
    $b | Add-Member ScriptMethod Reply {
        param([long]$NowMs, $ReplyMs)
        foreach ($s in $this.Open.Values) {
            if ($null -ne $ReplyMs) { $s.Replies.Add([int]$ReplyMs); $s.NoReplySinceMs = $null }
            elseif ($null -eq $s.NoReplySinceMs -or $NowMs -lt $s.NoReplySinceMs) { $s.NoReplySinceMs = $NowMs }
            else { $s.NoReplyMs = [Math]::Max([long]$s.NoReplyMs, $NowMs - $s.NoReplySinceMs) }   # from the first missed answer to the latest
        }
    }
    $b | Add-Member ScriptMethod Down {
        param([long]$NowMs, [bool]$HostStopped)
        $together = New-Object System.Collections.Generic.List[object]
        foreach ($s in @($this.Open.Values)) {
            if ($HostStopped) { $s.HostStopped = $true; $this.Close($s, 'quit', $NowMs); $s.Reported = $true; $this.Items.Add(@{ Action = 'report'; Sessions = @($s) }) }
            else { $this.Close($s, 'down', $NowMs); $together.Add($s) }
            $this.Left.Add($s)
        }
        foreach ($s in $this.Left) {
            $gap = $NowMs - $s.LeftAtMs
            if ($s.End -eq 'down' -or $s.HostStopped -or $null -ne $s.ReturnedAfterMs -or $gap -lt 0 -or $gap -gt $this.Limits.DownAfterLeaveMs) { continue }
            if ($HostStopped) { $s.HostStopped = $true } else { $s.End = 'down'; if (-not $s.Reported) { $together.Add($s) } }
            $this.Update($s)
        }
        if ($together.Count) {
            foreach ($s in $together) { $s.Reported = $true }
            $this.Items.Add(@{ Action = 'down'; Sessions = @($together | Sort-Object JoinMs) })
        }
    }
    $b | Add-Member ScriptMethod Tick {
        param([long]$NowMs)
        $settle = $this.Limits.SettleMs
        foreach ($s in $this.Left.ToArray()) {
            if ($s.Reported -or ($NowMs -ge $s.LeftAtMs -and $NowMs - $s.LeftAtMs -lt $settle)) { continue }   # a clock that stepped back doesn't hold a report up
            # The log doesn't say whose timeout it was, so it counts only when there is one for everyone who left with it.
            $lines = 0; foreach ($t in $this.Timeouts) { if ([Math]::Abs($t - $s.LeftAtMs) -le $settle) { $lines++ } }
            $leavers = 0; foreach ($o in $this.Left) { if ([Math]::Abs($o.LeftAtMs - $s.LeftAtMs) -le $settle) { $leavers++ } }
            if ($s.End -eq 'quit' -and $lines -and $lines -ge $leavers) { $s.End = 'lost' }
            $s.Reported = $true
            $this.Items.Add(@{ Action = 'report'; Sessions = @($s) })
        }
        $keep = [Math]::Max($this.Limits.ReturnMs, $this.Limits.DownAfterLeaveMs)
        foreach ($s in $this.Left.ToArray()) { if ($s.Reported -and ($NowMs -lt $s.LeftAtMs - $settle -or $NowMs - $s.LeftAtMs -gt $keep)) { [void]$this.Left.Remove($s) } }
        foreach ($t in $this.Timeouts.ToArray()) { if ([Math]::Abs($NowMs - $t) -gt 5 * $settle) { [void]$this.Timeouts.Remove($t) } }
        $out = $this.Items.ToArray(); $this.Items.Clear()
        , $out
    }
    $b
}

# The report as text: @{ Title; Lines }. Place is the server's name to a reader (the game). A part that wasn't measured
# says so. The caller has already cleaned the player's name.
function Get-ReportText {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)]$Rating, [Parameter(Mandatory)][string]$Place, [hashtable]$Limits = (Get-SessionLimits))
    $s = $Session; $culture = [Globalization.CultureInfo]::InvariantCulture
    $word = @{ Bad = 'BAD'; Rough = 'ROUGH'; Good = 'GOOD'; NoProblems = 'NO PROBLEMS SEEN'; TooShort = 'TOO SHORT TO RATE' }[$Rating.Rating]
    $lines = New-Object System.Collections.Generic.List[string]
    $replies = [int[]]@(foreach ($r in $s.Replies) { $r }); [Array]::Sort($replies)
    $typical = if ($replies.Count) { $replies[[Math]::Floor(($replies.Count - 1) / 2)] } else { 0 }   # the median
    $save = if ($s.LongestSaveMs -ge $Limits.SaveShownMs) { ', longest save pause ' + ([Math]::Floor($s.LongestSaveMs / 100) / 10).ToString('0.0', $culture) + ' s' } else { '' }

    if ($Rating.Rating -eq 'Good') { $lines.Add("No problems seen. Server reply $typical ms$save. Deaths: $($s.Deaths)") }
    elseif ($Rating.Rating -eq 'TooShort') { $lines.Add("Deaths: $($s.Deaths)") }
    else {
        if (@($Rating.Why).Count) { $lines.Add('Why: ' + ($Rating.Why -join '; ')) }
        $lines.Add('Connection: ' + (Get-ConnectionText $s))
        $lines.Add('Server: ' + $(if ($replies.Count) { "reply $typical ms typical, $($replies[-1]) ms slowest" } else { 'not measured' }) + $save)
        $lines.Add("Deaths: $($s.Deaths)")
    }
    if ($s.HostStopped) { $lines.Add('The host stopped the server.') }
    if ($s.Unsure) { $lines.Add('Joined at the same time as someone else, so this may be the other player''s session.') }
    if ($null -ne $s.MeasuredFromMs) { $lines.Add("Measured from <t:$([Math]::Floor($s.MeasuredFromMs / 1000)):t>") }   # Discord shows it in each reader's own time
    @{ Title = "$($s.Name) left ${Place}: $word ($(Format-SessionLength ($s.LeaveMs - $s.JoinMs)))"; Lines = $lines.ToArray() }
}

function Get-ConnectionText($Session) {
    if (-not $Session.TrafficMeasured) { return 'not measured' }
    $n = 0; $longest = [long]0; $side = @{ player = 0; server = 0; unknown = 0 }
    foreach ($f in $Session.Freezes) { $n++; $side[$f.Side]++; $longest = [Math]::Max($longest, [long]$f.EndMs - [long]$f.StartMs) }
    if (-not $n) { return 'no freezes' }
    $theirs = "on $($Session.Name)'s side"; $ours = "on the server's side"; $only = if ($n -gt 1) { 'only ' } else { '' }
    $whose = if ($side.unknown -eq $n) { "can't tell whose side" } elseif ($side.player -eq $n) { "$only$theirs" } elseif ($side.server -eq $n) { "$only$ours" }
    else { @($(if ($side.player) { "$($side.player) $theirs" }), $(if ($side.server) { "$($side.server) $ours" }), $(if ($side.unknown) { "$($side.unknown) can't tell" }) | Where-Object { $_ }) -join ', ' }
    if ($n -eq 1) { "froze once, for $(Format-SessionLength $longest), $whose" } else { "froze $n times, longest $(Format-SessionLength $longest), $whose" }
}

# Reports on their way, and the few minutes in which one can still change. Send(json) and Edit(message id, json) return a
# task; ReadId(task) reads the new message's id from a finished one, or $null when it failed (then there is nothing to
# edit). Poll(now), once a second, returns the tasks that finished, for the caller's problem log. At most two posts are
# under way at a time, so everybody leaving at once doesn't run into the channel's limit (about 5 in 2 seconds).
function New-ReportOutbox([Parameter(Mandatory)][scriptblock]$Send, [Parameter(Mandatory)][scriptblock]$Edit, [Parameter(Mandatory)][scriptblock]$ReadId, [hashtable]$Limits = (Get-SessionLimits)) {
    $o = [pscustomobject]@{ Send = $Send; Edit = $Edit; ReadId = $ReadId; KeepMs = $Limits.ReturnMs + 60000; Sent = (New-Object System.Collections.Generic.List[object]) }
    $o | Add-Member ScriptMethod Post { 
        param($Session, [string]$Json)
        $m = @{ Session = $Session; Task = $null; Posting = $false; Posted = $false; MessageId = $null; Next = $Json; SinceMs = $null }
        $this.Sent.Add($m); $this.Advance($m)
    }
    $o | Add-Member ScriptMethod Update {
        param($Session, [string]$Json)
        foreach ($m in $this.Sent) { if ([object]::ReferenceEquals($m.Session, $Session)) { $m.Next = $Json; $this.Advance($m) } }
    }
    # One request at a time for each message, so two edits can't land in the wrong order; only the newest text waits.
    $o | Add-Member ScriptMethod Advance {
        param($Message)
        if ($Message.Task -or -not $Message.Next -or ($Message.Posted -and -not $Message.MessageId)) { return }
        if (-not $Message.Posted) { $busy = 0; foreach ($m in $this.Sent) { if ($m.Posting) { $busy++ } }; if ($busy -ge 2) { return } }
        $json = $Message.Next; $Message.Next = $null   # cleared first: a send that throws is not tried for ever
        if ($Message.Posted) { $Message.Task = & $this.Edit $Message.MessageId $json }
        else { $Message.Posted = $true; $Message.Task = & $this.Send $json; $Message.Posting = $true }
    }
    $o | Add-Member ScriptMethod Poll {
        param([long]$NowMs)
        $done = @()
        foreach ($m in $this.Sent.ToArray()) {   # first what finished, so there is room for the next posts
            if (-not $m.Task -or -not $m.Task.IsCompleted) { continue }
            $done += $m.Task
            if ($m.Posting) { $m.Posting = $false; $m.MessageId = & $this.ReadId $m.Task }
            $m.Task = $null
        }
        foreach ($m in $this.Sent.ToArray()) {
            $this.Advance($m)
            if ($null -eq $m.SinceMs -and $m.Posted) { $m.SinceMs = $NowMs }
            if ($m.Posted -and -not $m.Task -and (-not $m.MessageId -or $NowMs - $m.SinceMs -gt $this.KeepMs)) { [void]$this.Sent.Remove($m) }
        }
        , $done
    }
    $o
}

Export-ModuleMember -Function Get-SessionLimits, Format-SessionLength, New-Session, Get-SessionRating, New-SessionBook, Get-ReportText, New-ReportOutbox
