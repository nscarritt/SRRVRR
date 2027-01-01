# Valheim players: watches the server's console log (Logs\Valheim-console.log, written by the server apps' launcher) for
# players joining, leaving, dying and timing out, and tells a Discord channel through a webhook. Server only, and only with
# DiscordWebhookUrl set. Nothing here reads the clock or the network on its own: the caller passes the time, and the
# webhook sender is an injected scriptblock, so the tests need neither.
#
# What the log gives (it holds no Steam persona names, only the character's name the player chose in game):
#   Got connection SteamID 76561198000000000      a player connected (not yet in the world)
#   Got character ZDOID from Name : 123456:1       the character entered the world. The first number is that player's own for
#                                                 as long as they are connected: a new one is the newest unnamed player, a
#                                                 known one is somebody coming back after a death
#   Got character ZDOID from Name : 0:0            the character died
#   Closing socket 76561198000000000               the player left (or a connection failed)
#   ZRpc timeout detected                          a player's connection was lost (it doesn't say whose)
#   World saved ( 1234.5ms )                       a save, during which the server stands still
# A connection that never got a character (a wrong password, a mod mismatch) is never announced, joined or left.
Set-StrictMode -Version 2

# The one HttpClient Send-DiscordWebhook reuses. Set here because strict mode refuses to read a variable that was never set.
$script:Http = $null

# The picture every notice carries as its avatar: the SRRVRR logo, from the public repository.
$script:AvatarUrl = 'https://raw.githubusercontent.com/nscarritt/SRRVRR/main/web/img/srrvrr-512.png'

# One line of the log -> @{ Kind = 'connect' | 'name' | 'death' | 'leave' | 'timeout' | 'save'; Id; Name; User; Ms } or $null.
function ConvertFrom-ValheimLogLine([string]$Line) {
    if (-not $Line) { return $null }
    $r = @{ Kind = ''; Id = $null; Name = $null; User = $null; Ms = $null }
    if ($Line -match 'Got connection SteamID (\d{17})\s*$') { $r.Kind = 'connect'; $r.Id = $matches[1]; return $r }
    if ($Line -match 'Closing socket (?:Steam_)?(\d{17})\s*$') { $r.Kind = 'leave'; $r.Id = $matches[1]; return $r }
    if ($Line -match 'Got character ZDOID from (.+?) : (-?\d+):(-?\d+)\s*$') {
        $r.Name = $matches[1]
        if ($matches[2] -eq '0' -and $matches[3] -eq '0') { $r.Kind = 'death' } else { $r.Kind = 'name'; $r.User = $matches[2] }
        return $r
    }
    if ($Line -match 'ZRpc timeout detected') { $r.Kind = 'timeout'; return $r }
    if ($Line -match 'World saved \(\s*(\d+(?:[.,]\d+)?)\s*ms\s*\)') {   # some Windows languages write the comma
        $r.Kind = 'save'; $r.Ms = [double]::Parse($matches[1].Replace(',', '.'), [Globalization.CultureInfo]::InvariantCulture); return $r
    }
    $null
}

# The time a log line starts with (MM/dd/yyyy HH:mm:ss, this PC's time) in milliseconds since 1970, or $null.
function Get-ValheimLogTimeMs([string]$Line) {
    if ($Line -notmatch '^\s*(\d\d/\d\d/\d{4} \d\d:\d\d:\d\d)') { return $null }
    $t = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParseExact($matches[1], 'MM/dd/yyyy HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$t)) { return $null }
    $t.ToUnixTimeMilliseconds()
}

# Where Valheim's console log is. The only place that builds this path.
function Get-ValheimLogPath([Parameter(Mandatory)][hashtable]$Settings) {
    ([string]$Settings.ServerAppsFolder).TrimEnd('\') + '\Logs\Valheim-console.log'
}

# Follows a growing file. The first Poll starts at the end, or with -FromStart at the beginning, in pieces of 256 KB, one
# a Poll, so a long log never holds up the page; CaughtUp says when the end was reached. A file that got shorter (the
# launcher empties it at each Valheim start) is read from its start. Returns the new whole lines; a half-written last line
# waits for the next Poll. A missing or locked file gives no lines.
function New-LogTail([Parameter(Mandatory)][string]$Path, [switch]$FromStart) {
    $t = [pscustomobject]@{
        Path = $Path; Offset = $(if ($FromStart) { 0L } else { -1L }); Partial = ''; CaughtUp = (-not $FromStart)
        WasReset = $false   # the file restarted since the caller last cleared this
        Decoder = [Text.Encoding]::UTF8.GetDecoder()   # keeps a letter whose bytes are split over two Polls
    }
    $t | Add-Member ScriptMethod Poll {
        $out = New-Object System.Collections.Generic.List[string]
        try {
            if (-not (Test-Path -LiteralPath $this.Path -PathType Leaf)) { if ($this.CaughtUp) { $this.Offset = -1L }; return @() }
            $fs = New-Object IO.FileStream($this.Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                if ($this.Offset -lt 0) { $this.Offset = $fs.Length; return @() }
                if ($fs.Length -lt $this.Offset) { $this.Offset = 0L; $this.Partial = ''; $this.Decoder.Reset(); $this.WasReset = $true }
                if ($fs.Length -eq $this.Offset) { $this.CaughtUp = $true; return @() }
                $fs.Seek($this.Offset, [IO.SeekOrigin]::Begin) | Out-Null
                $count = [int][Math]::Min($fs.Length - $this.Offset, $(if ($this.CaughtUp) { 1048576 } else { 262144 }))
                $buffer = New-Object byte[] $count
                $n = $fs.Read($buffer, 0, $count)
                $this.Offset += $n
                if ($this.Offset -ge $fs.Length) { $this.CaughtUp = $true }
                $chars = New-Object char[] ($n + 1)
                $text = $this.Partial + (New-Object string ($chars, 0, $this.Decoder.GetChars($buffer, 0, $n, $chars, 0)))
            } finally { $fs.Dispose() }
            $parts = $text -split "`r?`n"
            $this.Partial = $parts[$parts.Count - 1]
            for ($i = 0; $i -lt $parts.Count - 1; $i++) { if ($parts[$i]) { $out.Add($parts[$i]) } }
        } catch { return @() }
        , @($out)
    }
    $t
}

# Turns parsed lines into what happened. Apply(parsed, now) returns @(@{ Type = 'join' | 'leave' | 'death' | 'timeout' |
# 'save'; Id; Name; AtMs; ConnectedMs (a join); Ms (a save) }). Down(now) closes everyone online: a leave for each, with
# Down and JoinedMs. Forget() clears everyone without a word.
# The log never says which connection a character belongs to. With one connection waiting it can only be that one. With
# more, a pair seen before decides; else it is a guess, and the join and leave say Unsure.
function New-PlayerTracker {
    # Online: Steam ID -> @{ Name; User; JoinedMs; Unsure }. Pending: connected, no character yet, oldest first.
    # Doubt: waiting while another was guessed. Known: Steam ID -> the last character that was certain (memory only).
    # OldSocket: Steam ID -> when it reconnected before its old socket closed, so that close isn't taken for a leave.
    $p = [pscustomobject]@{ Pending = (New-Object System.Collections.Generic.List[string]); ConnectedAt = @{}; Online = @{}; Doubt = @{}; Known = @{}; OldSocket = @{} }
    $p | Add-Member ScriptMethod Apply {
        param($Parsed, [long]$AtMs)
        $out = @()
        if (-not $Parsed) { return , $out }
        switch ($Parsed.Kind) {
            'connect' {
                if (-not $this.Pending.Contains($Parsed.Id)) { $this.Pending.Add($Parsed.Id); $this.ConnectedAt[$Parsed.Id] = $AtMs }
            }
            'name' {
                # A number somebody online already has: that player coming back after a death. A new one: a connection
                # that has no name yet.
                $known = @($this.Online.Values | Where-Object { $_.User -eq $Parsed.User }).Count
                if (-not $known -and $this.Pending.Count -gt 0) {
                    $same = @($this.Pending | Where-Object { $this.Known[$_] -ceq $Parsed.Name })
                    if ($same.Count -eq 1) { $id = $same[0]; $unsure = $false }
                    else {
                        $new = @($this.Pending | Where-Object { -not $this.Known.ContainsKey($_) })   # rather than somebody known under another name
                        $id = if ($new.Count) { $new[-1] } else { $this.Pending[$this.Pending.Count - 1] }
                        $unsure = $this.Pending.Count -gt 1 -or $this.Doubt.ContainsKey($id)
                    }
                    $this.Pending.Remove($id) | Out-Null; $this.Doubt.Remove($id)
                    if ($unsure) { foreach ($other in $this.Pending) { $this.Doubt[$other] = $true } } else { $this.Known[$id] = $Parsed.Name }
                    if ($this.Online.ContainsKey($id)) {   # back before the old socket closed: the old visit ended by the time of the new connection
                        $old = $this.Online[$id]; $this.OldSocket[$id] = $this.ConnectedAt[$id]
                        $out += @{ Type = 'leave'; Id = $id; Name = $old.Name; AtMs = $this.ConnectedAt[$id]; ConnectedMs = $null; Ms = $null; Unsure = $old.Unsure }
                    }
                    $this.Online[$id] = @{ Name = $Parsed.Name; User = $Parsed.User; JoinedMs = $AtMs; Unsure = $unsure }
                    $out += @{ Type = 'join'; Id = $id; Name = $Parsed.Name; AtMs = $AtMs; ConnectedMs = $this.ConnectedAt[$id]; Ms = $null; Unsure = $unsure }
                    $this.ConnectedAt.Remove($id)
                }
            }
            'death' {
                # Two players with the same character name: the line can't say which, so it counts for neither.
                $ids = @($this.Online.Keys | Where-Object { $this.Online[$_].Name -ceq $Parsed.Name })
                if ($ids.Count -eq 1) { $out += @{ Type = 'death'; Id = $ids[0]; Name = $Parsed.Name; AtMs = $AtMs; ConnectedMs = $null; Ms = $null } }
            }
            'leave' {
                $since = $this.OldSocket[$Parsed.Id]; $this.OldSocket.Remove($Parsed.Id)
                if ($null -ne $since -and $AtMs -ge $since -and $AtMs - $since -le 60000) { return , $out }   # Valheim drops a dead connection after 30 s
                if ($this.Online.ContainsKey($Parsed.Id)) {   # with a new connection waiting too, this is the old one
                    $o = $this.Online[$Parsed.Id]
                    $out += @{ Type = 'leave'; Id = $Parsed.Id; Name = $o.Name; AtMs = $AtMs; ConnectedMs = $null; Ms = $null; Unsure = $o.Unsure }
                    $this.Online.Remove($Parsed.Id)
                }
                else { $this.Pending.Remove($Parsed.Id) | Out-Null; $this.ConnectedAt.Remove($Parsed.Id); $this.Doubt.Remove($Parsed.Id) }
            }
            'timeout' { $out += @{ Type = 'timeout'; Id = $null; Name = $null; AtMs = $AtMs; ConnectedMs = $null; Ms = $null } }
            'save' { $out += @{ Type = 'save'; Id = $null; Name = $null; AtMs = $AtMs; ConnectedMs = $null; Ms = $Parsed.Ms } }
        }
        , $out
    }
    $p | Add-Member ScriptMethod Down {
        param([long]$AtMs)
        $out = @(foreach ($id in @($this.Online.Keys)) {
            $o = $this.Online[$id]
            @{ Type = 'leave'; Id = $id; Name = $o.Name; AtMs = $AtMs; ConnectedMs = $null; Ms = $null; Down = $true; JoinedMs = $o.JoinedMs; Unsure = $o.Unsure }
        })
        $this.Forget()
        , @($out | Sort-Object { $_.JoinedMs })
    }
    $p | Add-Member ScriptMethod Forget { foreach ($t in $this.Pending, $this.ConnectedAt, $this.Online, $this.Doubt, $this.OldSocket) { $t.Clear() } }
    $p
}

# Whether the host meant Valheim to stop: Maintenance is on, or the page's Stop button ran in the last 10 minutes (the
# same window as Resolve-ValheimOffline in modules\Events.psm1; a request from the future is a clock step).
function Test-HostStopped([long]$StopRequestedMs, [long]$NowMs, [bool]$MaintenanceOn) {
    if ($MaintenanceOn) { return $true }
    $StopRequestedMs -gt 0 -and $NowMs -ge $StopRequestedMs -and ($NowMs - $StopRequestedMs) -le 600000
}

# Everything the once-a-second player watch decides, apart from sending. Step(now, serverUp, hostStopped) reads the new
# lines and returns what happened, in order: the tracker's events and, when Valheim stopped, one
# @{ Type = 'down'; Players = <a leave for each player online>; HostStopped; AtMs; Live }. serverUp is $null until known.
# Live is $false for lines from before SRRVRR started: they say who is online, and are never announced. Type 'forget':
# everyone so far was from a Valheim run that is over, so nothing more is said about them.
function New-PlayerWatch([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][long]$StartMs) {
    $w = [pscustomobject]@{ Tail = (New-LogTail -Path $Path -FromStart); Tracker = (New-PlayerTracker); StartMs = $StartMs; ServerUp = $null; Settled = $false; LineMs = $StartMs }
    $w | Add-Member ScriptMethod Forget {
        param($Out, [long]$NowMs)
        if ($this.Tracker.Online.Count) { $Out.Add(@{ Type = 'forget'; Id = $null; Name = $null; AtMs = $NowMs; Live = $false }) }
        $this.Tracker.Forget()
    }
    $w | Add-Member ScriptMethod Step {
        param([long]$NowMs, $ServerUp, [bool]$HostStopped)
        $out = New-Object System.Collections.Generic.List[object]
        $following = $this.Tail.CaughtUp   # before this read: every line it gives is new
        $lines = @($this.Tail.Poll())
        if ($this.Tail.WasReset) {
            # Valheim started again. Seen offline first, or its log not read to the end: there is nobody left to close.
            $this.Tail.WasReset = $false
            if ($following -and $this.ServerUp -ne $false) { $out.Add(@{ Type = 'down'; Players = $this.Tracker.Down($NowMs); HostStopped = $HostStopped; AtMs = $NowMs; Live = $true }) }
            else { $this.Forget($out, $NowMs) }
        }
        foreach ($line in @($lines -match 'SteamID|Closing socket|Got character ZDOID|ZRpc timeout|World saved')) {   # one pass over the whole read
            $live = $following; $at = $NowMs
            if (-not $following) {
                $t = Get-ValheimLogTimeMs $line
                if ($null -ne $t) { $this.LineMs = $t }
                $live = $null -ne $t -and $t -ge $this.StartMs -and $t -le ($NowMs + 60000)   # later than now: the hour that comes twice in autumn
                $at = $this.LineMs
            }
            foreach ($e in $this.Tracker.Apply((ConvertFrom-ValheimLogLine $line), $at)) { $e.Live = $live; $out.Add($e) }
        }
        if (-not $this.Settled) {
            if ($this.Tail.CaughtUp -and $null -ne $ServerUp) {
                $this.Settled = $true
                if (-not $ServerUp) { $this.Forget($out, $NowMs) }   # the log of a run that ended before SRRVRR started
            }
        }
        elseif ($this.ServerUp -and $ServerUp -eq $false) { $out.Add(@{ Type = 'down'; Players = $this.Tracker.Down($NowMs); HostStopped = $HostStopped; AtMs = $NowMs; Live = $true }) }
        if ($null -ne $ServerUp) { $this.ServerUp = [bool]$ServerUp }
        , $out.ToArray()
    }
    $w
}

# A player's name is typed by the player: keep it short, and stop it from pinging anyone (allowed_mentions), breaking
# out of the Markdown (back-ticks and asterisks removed) or being a link (brackets and :// removed).
function Get-SafePlayerName([string]$Name) {
    $n = ($Name -replace '[\x00-\x1f`*_~|<>\\\[\]]', '' -replace '://', ' ').Trim()
    if ($n.Length -gt 40) { $n = $n.Substring(0, 40) }
    if (-not $n) { '(unnamed)' } else { $n }
}

# The JSON body for the webhook: one embed with the name, the Steam ID and the time (Discord shows it in each
# reader's own time zone). Green for a join, grey for a leave.
function New-DiscordPayload {
    param([Parameter(Mandatory)][ValidateSet('join', 'leave')][string]$Type, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][DateTimeOffset]$Time, [string]$ServerName = 'Valheim', [switch]$Unsure)
    $safe = Get-SafePlayerName $Name
    $verb = if ($Type -eq 'join') { 'joined' } else { 'left' }
    $unix = $Time.ToUnixTimeSeconds()
    $steam = if ($Unsure) { 'not sure, two players joined at once' } else { '`' + $Id + '`' }
    $embed = [ordered]@{
        title       = "$safe $verb $ServerName"
        description = "Steam ID: $steam`nTime: <t:${unix}:T> (<t:${unix}:R>)"
        color       = $(if ($Type -eq 'join') { 5763719 } else { 9807270 })
        timestamp   = $Time.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        url         = "https://steamcommunity.com/profiles/$Id"
    }
    if ($Unsure) { $embed.Remove('url') }
    ConvertTo-Json -Compress -Depth 5 -InputObject ([ordered]@{ username = 'SRRVRR'; avatar_url = $script:AvatarUrl; allowed_mentions = @{ parse = @() }; embeds = @($embed) })
}

# The one message for Valheim stopping with players online that nobody asked for: who was on (Players: @{ Name; Length },
# Length as text) and for how long. Red.
function New-DownPayload {
    param([Parameter(Mandatory)][object[]]$Players, [Parameter(Mandatory)][DateTimeOffset]$Time, [string]$ServerName = 'Valheim', [switch]$Rated)
    $n = $Players.Count
    $text = @($Players | ForEach-Object { "$(Get-SafePlayerName $_.Name) ($($_.Length))" }) -join ', '
    $embed = [ordered]@{
        title       = "$ServerName went down with $n player$(if ($n -ne 1) { 's' }) online$(if ($Rated) { ': BAD' })"
        description = $(if ($text.Length -gt 4000) { $text.Substring(0, 4000) } else { $text })   # Discord takes 4096
        color       = 15548997
        timestamp   = $Time.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
    }
    ConvertTo-Json -Compress -Depth 5 -InputObject ([ordered]@{ username = 'SRRVRR'; avatar_url = $script:AvatarUrl; allowed_mentions = @{ parse = @() }; embeds = @($embed) })
}

# The JSON body for a player's report (modules\Sessions.psm1 writes the text). The title links to the Steam profile.
function New-ReportPayload {
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][string[]]$Lines, [Parameter(Mandatory)][string]$Rating, [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][DateTimeOffset]$Time, [switch]$Unsure)
    $embed = [ordered]@{
        title       = $Title
        description = $Lines -join "`n"
        color       = $(switch ($Rating) { 'Bad' { 15548997 } 'Rough' { 16705372 } 'Good' { 5763719 } default { 9807270 } })
        timestamp   = $Time.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        url         = "https://steamcommunity.com/profiles/$Id"
    }
    if ($Unsure) { $embed.Remove('url') }
    ConvertTo-Json -Compress -Depth 5 -InputObject ([ordered]@{ username = 'SRRVRR'; avatar_url = $script:AvatarUrl; allowed_mentions = @{ parse = @() }; embeds = @($embed) })
}

# Sends without waiting: returns the task, which Get-DiscordTaskProblem checks later. Never blocks the page's listener.
# Windows PowerShell needs TLS 1.2 asked for, and its HttpClient has no PatchAsync, so the request is built by hand.
function Invoke-DiscordRequest([string]$Method, [string]$Url, [string]$Json) {
    Add-Type -AssemblyName System.Net.Http
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { $null = $_ }
    if (-not $script:Http) { $script:Http = New-Object System.Net.Http.HttpClient; $script:Http.Timeout = [TimeSpan]::FromSeconds(10) }
    $request = New-Object System.Net.Http.HttpRequestMessage((New-Object System.Net.Http.HttpMethod($Method)), $Url)
    $request.Content = New-Object System.Net.Http.StringContent($Json, [Text.Encoding]::UTF8, 'application/json')
    $script:Http.SendAsync($request)
}
# A new message. With -Wait Discord answers with the message, so Get-DiscordMessageId can read its id.
function Send-DiscordWebhook([string]$Url, [string]$Json, [switch]$Wait) { Invoke-DiscordRequest 'POST' "$Url$(if ($Wait) { '?wait=true' })" $Json }
# Replaces a message this webhook posted.
function Edit-DiscordWebhook([string]$Url, [string]$MessageId, [string]$Json) { Invoke-DiscordRequest 'PATCH' "$Url/messages/$MessageId" $Json }

# The id in Discord's answer to a post with -Wait, or $null for a failed post or any other answer. Never throws: the id
# goes into an address, so only digits will do.
function Get-DiscordMessageId($Task) {
    try {
        if (-not $Task.IsCompleted -or $Task.IsFaulted -or $Task.IsCanceled -or -not $Task.Result.IsSuccessStatusCode) { return $null }
        $id = [string]($Task.Result.Content.ReadAsStringAsync().Result | ConvertFrom-Json).id   # already read in full: no wait
        if ($id -cmatch '^\d{15,25}\z') { return $id }
    } catch { $null = $_ }
    $null
}

# A finished send's problem as one line (never including the URL, which is a secret), or $null when it worked.
# $null Done = still running.
function Get-DiscordTaskProblem($Task) {
    if (-not $Task.IsCompleted) { return $false }
    if ($Task.IsFaulted) { return 'Discord could not be reached.' }
    if ($Task.IsCanceled) { return 'Discord did not answer in 10 seconds.' }
    $code = [int]$Task.Result.StatusCode
    if ($code -ge 200 -and $code -lt 300) { return $null }
    "Discord refused the message (HTTP $code)."
}

# Where a logged event's Discord notice goes, first match wins: $null when Maintenance is on (it silences banners);
# 'valheim' for valheim-* events or anything about Valheim (info included); $null for game-* events (game-start, game-stop,
# game-ai-vram): they stay on the page and in the log, never Discord (spec section 7); 'general' for warn, flag and ok
# severities and for SRRVRR starting or stopping; $null for everything else (other info).
function Get-NoticeRoute($Event) {
    if ($Event.maintenance) { return $null }
    $data = $Event.data
    $name = if ($data -is [Collections.IDictionary] -and $data.Contains('name')) { [string]$data['name'] } else { '' }
    if ($Event.type -like 'valheim-*' -or $name -eq 'Valheim') { return 'valheim' }
    if ($Event.type -like 'game-*') { return $null }   # game notices stay on the page and in the log (spec section 7)
    if ($Event.severity -in 'warn', 'flag', 'ok' -or $Event.type -in 'started', 'stopped') { return 'general' }
    $null
}

# The JSON body for an event's notice: the machine and type as the title, the details as text, no pings.
function New-NoticePayload {
    param([Parameter(Mandatory)]$Event, [Parameter(Mandatory)][string]$Machine)
    $details = New-Object System.Collections.Generic.List[string]
    $d = $Event.data
    if ($Event.type -eq 'sampler-error' -and $d -is [Collections.IDictionary] -and $d.Contains('error')) {
        # "tempError: the sensor library didn't start: ..." -> "Temperatures failed: the sensor library didn't start: ..." (the cause, in words)
        $what = @{ error = 'Fast readings'; drivesError = 'Drives'; tempError = 'Temperatures'; workstationError = 'Workstation readings' }
        $m = [regex]::Match([string]$d['error'], '^(\w+Error|error): (.*)$')
        if ($m.Success -and $what.ContainsKey($m.Groups[1].Value)) { $details.Add("$($what[$m.Groups[1].Value]) failed: $($m.Groups[2].Value)") }
        else { $details.Add("A reading failed: $($d['error'])") }
    }
    elseif ($Event.type -eq 'worker-stopped' -and $d -is [Collections.IDictionary] -and $d.Contains('error')) { $details.Add("A background worker stopped: $($d['error'])") }
    elseif ($d -is [Collections.IDictionary]) { foreach ($k in $d.Keys) { $details.Add("${k}: $($d[$k])") } }
    $text = ($details -join "`n") -replace '[\x00-\x09\x0b-\x1f`*_~|>\\]', ''
    if ($text.Length -gt 1000) { $text = $text.Substring(0, 1000) }
    $color = switch ($Event.severity) { 'flag' { 15548997 } 'warn' { 16705372 } 'ok' { 5763719 } default { 9807270 } }
    $label = switch ($Event.severity) { 'flag' { 'Error' } 'warn' { 'Warning' } 'ok' { 'OK' } default { 'Info' } }
    $embed = [ordered]@{
        title = "${Machine}: $($Event.type)"; description = $text; color = $color; footer = @{ text = $label }
        timestamp = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$Event.time).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
    }
    ConvertTo-Json -Compress -Depth 5 -InputObject ([ordered]@{ username = 'SRRVRR'; avatar_url = $script:AvatarUrl; allowed_mentions = @{ parse = @() }; embeds = @($embed) })
}

Export-ModuleMember -Function ConvertFrom-ValheimLogLine, Get-ValheimLogTimeMs, Get-ValheimLogPath, New-LogTail, New-PlayerTracker, Test-HostStopped,
    New-PlayerWatch, Get-SafePlayerName, New-DiscordPayload, New-DownPayload, New-ReportPayload,
    Send-DiscordWebhook, Edit-DiscordWebhook, Get-DiscordMessageId, Get-DiscordTaskProblem, Get-NoticeRoute, New-NoticePayload
