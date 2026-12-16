# Valheim players: watches the server's console log (Logs\Valheim-console.log, written by the server apps' launcher) for
# players joining and leaving, and tells a Discord channel through a webhook. Server only, and only with
# DiscordWebhookUrl set. Nothing here reads the clock or the network on its own: the caller passes the time, and the
# webhook sender is an injected scriptblock, so the tests need neither.
#
# What the log gives (it holds no Steam persona names, only the character's name the player chose in game):
#   Got connection SteamID 76561198000000000      a player connected (not yet in the world)
#   Got character ZDOID from Name : 123456:1       the character entered the world: its name, for the newest unnamed player
#   Closing socket 76561198000000000               the player left (or a connection failed)
# A connection that never got a character (a wrong password, a mod mismatch) is never announced, joined or left.
Set-StrictMode -Version 2

# The one HttpClient Send-DiscordWebhook reuses. Set here because strict mode refuses to read a variable that was never set.
$script:Http = $null

# The picture every notice carries as its avatar: the SRRVRR logo, from the public repository.
$script:AvatarUrl = 'https://raw.githubusercontent.com/nscarritt/SRRVRR/main/web/img/srrvrr-512.png'

# One line of the log -> @{ Kind = 'connect' | 'name' | 'leave'; Id; Name } or $null.
function ConvertFrom-ValheimLogLine([string]$Line) {
    if (-not $Line) { return $null }
    if ($Line -match 'Got connection SteamID (\d{17})\s*$') { return @{ Kind = 'connect'; Id = $matches[1]; Name = $null } }
    if ($Line -match 'Closing socket (?:Steam_)?(\d{17})\s*$') { return @{ Kind = 'leave'; Id = $matches[1]; Name = $null } }
    if ($Line -match 'Got character ZDOID from (.+?) : -?\d+:-?\d+\s*$') { return @{ Kind = 'name'; Id = $null; Name = $matches[1] } }
    $null
}

# Follows the end of a growing file. First Poll starts at the end (history is never announced again after SRRVRR
# restarts); a file that got shorter (the launcher empties it at each Valheim start) is read from its start. Returns the
# new whole lines; a half-written last line waits for the next Poll. A missing or locked file gives no lines.
function New-LogTail([Parameter(Mandatory)][string]$Path) {
    $t = [pscustomobject]@{ Path = $Path; Offset = -1L; Partial = ''; WasReset = $false }   # WasReset: the file restarted since the caller last cleared this
    $t | Add-Member ScriptMethod Poll {
        $out = New-Object System.Collections.Generic.List[string]
        try {
            if (-not (Test-Path -LiteralPath $this.Path -PathType Leaf)) { $this.Offset = -1L; return @() }
            $fs = New-Object IO.FileStream($this.Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                if ($this.Offset -lt 0) { $this.Offset = $fs.Length; return @() }
                if ($fs.Length -lt $this.Offset) { $this.Offset = 0L; $this.Partial = ''; $this.WasReset = $true }
                if ($fs.Length -eq $this.Offset) { return @() }
                $fs.Seek($this.Offset, [IO.SeekOrigin]::Begin) | Out-Null
                $count = [int][Math]::Min($fs.Length - $this.Offset, 1048576)
                $buffer = New-Object byte[] $count
                $n = $fs.Read($buffer, 0, $count)
                $this.Offset += $n
                $text = $this.Partial + [Text.Encoding]::UTF8.GetString($buffer, 0, $n)
            } finally { $fs.Dispose() }
            $parts = $text -split "`r?`n"
            $this.Partial = $parts[$parts.Count - 1]
            for ($i = 0; $i -lt $parts.Count - 1; $i++) { if ($parts[$i]) { $out.Add($parts[$i]) } }
        } catch { return @() }
        , @($out)
    }
    $t
}

# Turns parsed lines into joins and leaves. Apply(parsed) returns @(@{ Type = 'join' | 'leave'; Id; Name }).
# Forget() clears everything (the server restarted).
function New-PlayerTracker {
    $p = [pscustomobject]@{ Pending = (New-Object System.Collections.Generic.List[string]); Names = @{} }
    $p | Add-Member ScriptMethod Apply {
        param($Parsed)
        $out = @()
        if (-not $Parsed) { return , $out }
        switch ($Parsed.Kind) {
            'connect' { if (-not $this.Names.ContainsKey($Parsed.Id) -and -not $this.Pending.Contains($Parsed.Id)) { $this.Pending.Add($Parsed.Id) } }
            'name' {
                # The newest connection that has no name yet. A respawn repeats the name line: that one has no pending id.
                if ($this.Pending.Count -gt 0) {
                    $id = $this.Pending[$this.Pending.Count - 1]
                    $this.Pending.Remove($id) | Out-Null
                    $this.Names[$id] = $Parsed.Name
                    $out += @{ Type = 'join'; Id = $id; Name = $Parsed.Name }
                }
            }
            'leave' {
                $this.Pending.Remove($Parsed.Id) | Out-Null
                if ($this.Names.ContainsKey($Parsed.Id)) {
                    $out += @{ Type = 'leave'; Id = $Parsed.Id; Name = $this.Names[$Parsed.Id] }
                    $this.Names.Remove($Parsed.Id)
                }
            }
        }
        , $out
    }
    $p | Add-Member ScriptMethod Forget { $this.Pending.Clear(); $this.Names.Clear() }
    $p
}

# A player's name is typed by the player: keep it short, and stop it from pinging anyone (allowed_mentions) or
# breaking out of the Markdown (back-ticks and asterisks removed).
function Get-SafePlayerName([string]$Name) {
    $n = ($Name -replace '[\x00-\x1f`*_~|>\\]', '').Trim()
    if ($n.Length -gt 40) { $n = $n.Substring(0, 40) }
    if (-not $n) { '(unnamed)' } else { $n }
}

# The JSON body for the webhook: one embed with the name, the Steam ID and the time (Discord shows it in each
# reader's own time zone). Green for a join, grey for a leave.
function New-DiscordPayload {
    param([Parameter(Mandatory)][ValidateSet('join', 'leave')][string]$Type, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][DateTimeOffset]$Time, [string]$ServerName = 'Valheim')
    $safe = Get-SafePlayerName $Name
    $verb = if ($Type -eq 'join') { 'joined' } else { 'left' }
    $unix = $Time.ToUnixTimeSeconds()
    $embed = [ordered]@{
        title       = "$safe $verb $ServerName"
        description = "Steam ID: ``$Id```nTime: <t:${unix}:T> (<t:${unix}:R>)"
        color       = $(if ($Type -eq 'join') { 5763719 } else { 9807270 })
        timestamp   = $Time.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        url         = "https://steamcommunity.com/profiles/$Id"
    }
    ConvertTo-Json -Compress -Depth 5 -InputObject ([ordered]@{ username = 'SRRVRR'; avatar_url = $script:AvatarUrl; allowed_mentions = @{ parse = @() }; embeds = @($embed) })
}

# Sends the body to the webhook without waiting: returns the task, which Test-DiscordTask checks later. Never blocks
# the page's listener. Windows PowerShell needs TLS 1.2 asked for.
function Send-DiscordWebhook([string]$Url, [string]$Json) {
    Add-Type -AssemblyName System.Net.Http
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { $null = $_ }
    if (-not $script:Http) { $script:Http = New-Object System.Net.Http.HttpClient; $script:Http.Timeout = [TimeSpan]::FromSeconds(10) }
    $content = New-Object System.Net.Http.StringContent($Json, [Text.Encoding]::UTF8, 'application/json')
    $script:Http.PostAsync($Url, $content)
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

Export-ModuleMember -Function ConvertFrom-ValheimLogLine, New-LogTail, New-PlayerTracker, Get-SafePlayerName, New-DiscordPayload, Send-DiscordWebhook, Get-DiscordTaskProblem, Get-NoticeRoute, New-NoticePayload
