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
        ReturnedAfterMs = $null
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
                    if ($s.Id -eq $Event.Id -and $null -eq $s.ReturnedAfterMs -and -not $s.HostStopped -and $s.End -ne 'down' -and $gap -ge 0 -and $gap -le $this.Limits.ReturnMs) {
                        $s.ReturnedAfterMs = $gap; $this.Update($s)
                    }
                }
                $this.Open[$Event.Id] = New-Session -Id $Event.Id -Name $Event.Name -JoinMs $Event.AtMs -MeasuredFromMs $(if ($live) { $null } else { $this.StartMs })
            }
            'leave' {
                $s = $this.Open[$Event.Id]
                if ($s) { $this.Close($s, 'quit', $Event.AtMs); if ($live) { $this.Left.Add($s) } }
            }
            'death' { $s = $this.Open[$Event.Id]; if ($s) { $s.Deaths++ } }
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
            if ($s.End -eq 'down' -or $s.HostStopped -or $gap -lt 0 -or $gap -gt $this.Limits.DownAfterLeaveMs) { continue }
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

Export-ModuleMember -Function Get-SessionLimits, Format-SessionLength, New-Session, Get-SessionRating, New-SessionBook
