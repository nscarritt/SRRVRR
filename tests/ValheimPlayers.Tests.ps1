# modules\ValheimPlayers.psm1: the Valheim console log -> joins and leaves -> the Discord message.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1') -Force
    $script:Steam = '76561198000000001'
    $script:Steam2 = '76561198000000002'
    function script:Feed([string]$Line) { @($T.Apply((ConvertFrom-ValheimLogLine $Line))) }
}

Describe 'ConvertFrom-ValheimLogLine' {
    It 'T110-01 reads a connection, a character name and a leave' {
        (ConvertFrom-ValheimLogLine "12/05/2026 10:00:00: Got connection SteamID $Steam").Kind | Should -Be 'connect'
        $n = ConvertFrom-ValheimLogLine '12/05/2026 10:00:09: Got character ZDOID from Ragnar the Red : 123456:1'
        $n.Kind | Should -Be 'name'; $n.Name | Should -Be 'Ragnar the Red'
        $l = ConvertFrom-ValheimLogLine "12/05/2026 10:30:00: Closing socket $Steam"
        $l.Kind | Should -Be 'leave'; $l.Id | Should -Be $Steam
    }
    It 'T110-01 ignores other lines' {
        ConvertFrom-ValheimLogLine '12/05/2026 10:00:00: Game server connected' | Should -BeNullOrEmpty
        ConvertFrom-ValheimLogLine '' | Should -BeNullOrEmpty
    }
}

Describe 'New-PlayerTracker' {
    BeforeEach { $script:T = New-PlayerTracker }
    It 'T110-02 announces a join once the character has a name, and the leave with that name' {
        Feed "Got connection SteamID $Steam" | Should -BeNullOrEmpty
        $j = Feed 'Got character ZDOID from Ragnar : 1:1'
        $j.Type | Should -Be 'join'; $j.Name | Should -Be 'Ragnar'; $j.Id | Should -Be $Steam
        $l = Feed "Closing socket $Steam"
        $l.Type | Should -Be 'leave'; $l.Name | Should -Be 'Ragnar'
    }
    It 'T110-03 a respawn announces no join or leave' {
        Feed "Got connection SteamID $Steam" | Out-Null
        Feed 'Got character ZDOID from Ragnar : 1:1' | Out-Null
        (Feed 'Got character ZDOID from Ragnar : 0:0').Type | Should -Be 'death'
        Feed 'Got character ZDOID from Ragnar : 1:50' | Should -BeNullOrEmpty
    }
    It 'T110-04 says nothing about a connection that never got a character' {
        Feed "Got connection SteamID $Steam" | Out-Null
        Feed "Closing socket $Steam" | Should -BeNullOrEmpty
    }
    It 'T110-05 gives each name to the newest unnamed connection, and forgets everything on Forget' {
        Feed "Got connection SteamID $Steam" | Out-Null
        (Feed 'Got character ZDOID from A : 1:1').Id | Should -Be $Steam
        Feed "Got connection SteamID $Steam2" | Out-Null
        (Feed 'Got character ZDOID from B : 2:1').Id | Should -Be $Steam2
        $T.Forget()
        Feed "Closing socket $Steam" | Should -BeNullOrEmpty
    }
    It 'T181-04 a death while someone loads in never names the newcomer' {
        Feed "Got connection SteamID $Steam" | Out-Null; Feed 'Got character ZDOID from Ragnar : 111:1' | Out-Null
        Feed "Got connection SteamID $Steam2" | Out-Null
        (Feed 'Got character ZDOID from Ragnar : 0:0').Type | Should -Be 'death'
        Feed 'Got character ZDOID from Ragnar : 111:50' | Should -BeNullOrEmpty
        $j = Feed 'Got character ZDOID from Ivar : 222:1'
        $j.Type | Should -Be 'join'; $j.Name | Should -Be 'Ivar'; $j.Id | Should -Be $Steam2
        (Feed "Closing socket $Steam2").Name | Should -Be 'Ivar'
    }
    It 'T181-04 a death line names nobody, even with only a newcomer there' {
        Feed "Got connection SteamID $Steam" | Out-Null
        Feed 'Got character ZDOID from Ragnar : 0:0' | Should -BeNullOrEmpty
        (Feed 'Got character ZDOID from Ragnar : 111:1').Type | Should -Be 'join'
    }
    It 'T181-49 two connections waiting for a name: the match is marked unsure, for both' {
        Feed "Got connection SteamID $Steam" | Out-Null; Feed "Got connection SteamID $Steam2" | Out-Null
        (Feed 'Got character ZDOID from Ragnar : 111:1').Unsure | Should -BeTrue
        (Feed 'Got character ZDOID from Ivar : 222:1').Unsure | Should -BeTrue -Because 'the one left over is only as sure as the first guess'
        (Feed "Closing socket $Steam").Unsure | Should -BeTrue
        Feed "Got connection SteamID $Steam" | Out-Null
        (Feed 'Got character ZDOID from Ragnar : 333:1').Unsure | Should -BeFalse -Because 'alone, there is nothing to mix up'
    }
    It 'T181-49 everyone rejoining after a crash gets their own name, from the pairs seen before' {
        Feed "Got connection SteamID $Steam" | Out-Null; Feed 'Got character ZDOID from Ragnar : 111:1' | Out-Null
        Feed "Got connection SteamID $Steam2" | Out-Null; Feed 'Got character ZDOID from Ivar : 222:1' | Out-Null
        $T.Down(1000) | Out-Null
        Feed "Got connection SteamID $Steam" | Out-Null; Feed "Got connection SteamID $Steam2" | Out-Null
        $r = Feed 'Got character ZDOID from Ragnar : 333:1'; $r.Id | Should -Be $Steam; $r.Unsure | Should -BeFalse
        $i = Feed 'Got character ZDOID from Ivar : 444:1'; $i.Id | Should -Be $Steam2; $i.Unsure | Should -BeFalse
    }
    It 'T181-50 a player who reconnects before the old socket closes leaves once and joins again' {
        Feed "Got connection SteamID $Steam" | Out-Null; Feed 'Got character ZDOID from Ragnar : 111:1' | Out-Null
        Feed "Got connection SteamID $Steam" | Should -BeNullOrEmpty
        (Feed "Closing socket $Steam").Type | Should -Be 'leave'
        $j = Feed 'Got character ZDOID from Ragnar : 222:1'; $j.Type | Should -Be 'join'; $j.Id | Should -Be $Steam
        (Feed "Closing socket $Steam").Type | Should -Be 'leave'
    }
    It 'T181-50 the same when the new character comes before the old socket closes' {
        function At($Ms, $Line) { @($T.Apply((ConvertFrom-ValheimLogLine $Line), $Ms)) }
        At 1000 "Got connection SteamID $Steam" | Out-Null; At 2000 'Got character ZDOID from Ragnar : 111:1' | Out-Null
        At 100000 "Got connection SteamID $Steam" | Out-Null
        $e = @(At 109000 'Got character ZDOID from Ragnar : 222:1')
        $e.Type | Should -Be 'leave', 'join'; $e[0].AtMs | Should -Be 100000 -Because 'the old connection was over by then'
        @(At 115000 "Closing socket $Steam").Count | Should -Be 0 -Because 'that is the old socket'
        (At 900000 "Closing socket $Steam").Type | Should -Be 'leave'
    }
    It 'T181-05 Down closes every session once' {
        $T.Apply((ConvertFrom-ValheimLogLine "Got connection SteamID $Steam"), 1000) | Out-Null
        $T.Apply((ConvertFrom-ValheimLogLine 'Got character ZDOID from Ragnar : 111:1'), 5000) | Out-Null
        $d = @($T.Down(65000))
        $d.Count | Should -Be 1; $d[0].Type | Should -Be 'leave'; $d[0].Down | Should -BeTrue
        $d[0].JoinedMs | Should -Be 5000; $d[0].AtMs | Should -Be 65000; $d[0].Name | Should -Be 'Ragnar'
        @($T.Down(66000)).Count | Should -Be 0
    }
    It 'T181-06 two players with one name keep their own sessions, and a death counts for neither' {
        Feed "Got connection SteamID $Steam" | Out-Null; Feed 'Got character ZDOID from Bjorn : 111:1' | Out-Null
        Feed "Got connection SteamID $Steam2" | Out-Null
        (Feed 'Got character ZDOID from Bjorn : 222:1').Id | Should -Be $Steam2
        Feed 'Got character ZDOID from Bjorn : 0:0' | Should -BeNullOrEmpty
        (Feed "Closing socket $Steam").Id | Should -Be $Steam
    }
    It 'T181-07 a join says when the connection began, and a timeout and a save come through' {
        $T.Apply((ConvertFrom-ValheimLogLine "Got connection SteamID $Steam"), 1000) | Out-Null
        $j = @($T.Apply((ConvertFrom-ValheimLogLine 'Got character ZDOID from Ragnar : 111:1'), 5000))
        $j[0].ConnectedMs | Should -Be 1000; $j[0].AtMs | Should -Be 5000
        (Feed 'ZRpc timeout detected').Type | Should -Be 'timeout'
        $s = Feed 'World saved ( 3200.5ms )'; $s.Type | Should -Be 'save'; $s.Ms | Should -Be 3200.5
    }
}

Describe 'Reading the log for reports' {
    It 'T181-07 reads a timeout, a save time and a line''s own time' {
        (ConvertFrom-ValheimLogLine '12/27/2026 20:09:01: ZRpc timeout detected').Kind | Should -Be 'timeout'
        (ConvertFrom-ValheimLogLine '12/27/2026 20:10:00: World saved ( 1234.5ms )').Ms | Should -Be 1234.5
        (ConvertFrom-ValheimLogLine '12/27/2026 20:10:00: World saved ( 1234,5ms )').Ms | Should -Be 1234.5
        $want = (New-Object DateTimeOffset ([datetime]'2026-12-27T20:10:00')).ToUnixTimeMilliseconds()
        Get-ValheimLogTimeMs '12/27/2026 20:10:00: World saved ( 1234.5ms )' | Should -Be $want
        Get-ValheimLogTimeMs 'no time here' | Should -BeNullOrEmpty
        Get-ValheimLogTimeMs '13/45/2026 20:10:00: x' | Should -BeNullOrEmpty
        Get-ValheimLogPath @{ ServerAppsFolder = 'D:\Apps' } | Should -Be 'D:\Apps\Logs\Valheim-console.log'
    }
    It 'T181-09 a host stop is Maintenance, or the Stop button within 10 minutes' {
        Test-HostStopped -StopRequestedMs 0 -NowMs 1000000 -MaintenanceOn $true | Should -BeTrue
        Test-HostStopped -StopRequestedMs 400000 -NowMs 1000000 -MaintenanceOn $false | Should -BeTrue
        Test-HostStopped -StopRequestedMs 399999 -NowMs 1000000 -MaintenanceOn $false | Should -BeFalse
        Test-HostStopped -StopRequestedMs 0 -NowMs 1000000 -MaintenanceOn $false | Should -BeFalse
        Test-HostStopped -StopRequestedMs 1005000 -NowMs 1000000 -MaintenanceOn $false | Should -BeFalse -Because 'a stop from the future is a clock step, not a request'
    }
}

# What Invoke-PlayerWatch decides each second: Step(now, whether Valheim runs, whether the host stopped it).
Describe 'New-PlayerWatch' {
    BeforeEach {
        $script:Log = Join-Path $TestDrive 'console.log'
        $script:Now = 1798402500000
        function script:At([long]$Ms, [string]$Text) { [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToLocalTime().ToString('MM/dd/yyyy HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) + ": $Text`r`n" }
        # Ragnar joined 2 hours ago and is still on; Ivar came and went an hour ago.
        [IO.File]::WriteAllText($Log, (At ($Now - 7200000) "Got connection SteamID $Steam") + (At ($Now - 7190000) 'Got character ZDOID from Ragnar : 111:1') +
            (At ($Now - 3600000) "Got connection SteamID $Steam2") + (At ($Now - 3590000) 'Got character ZDOID from Ivar : 222:1') + (At ($Now - 3500000) "Closing socket $Steam2"))
        $script:W = New-PlayerWatch -Path $Log -StartMs $Now
        function script:Add([string]$Text) { [IO.File]::AppendAllText($Log, $Text) }
    }
    It 'T181-41 a restart of SRRVRR announces nothing old, and still knows who is online and since when' {
        $r = @($W.Step($Now + 1000, $true, $false))
        @($r | Where-Object { $_.Live }).Count | Should -Be 0
        @($r | Where-Object { $_.Type -eq 'join' } | ForEach-Object { $_.AtMs }) | Should -Be ($Now - 7190000), ($Now - 3590000)
        Add (At ($Now + 60000) "Closing socket $Steam")
        $e = @($W.Step($Now + 60500, $true, $false))
        $e.Count | Should -Be 1; $e[0].Live | Should -BeTrue; $e[0].Name | Should -Be 'Ragnar'; $e[0].AtMs | Should -Be ($Now + 60500)
    }
    It 'T181-41 a line written after SRRVRR started is announced even while the log is still being read' {
        Add ((At ($Now + 1000) "Got connection SteamID $Steam2") + (At ($Now + 2000) 'Got character ZDOID from Ivar : 333:1'))
        $live = @($W.Step($Now + 3000, $true, $false) | Where-Object { $_.Live })
        $live.Count | Should -Be 1; $live[0].Name | Should -Be 'Ivar'
    }
    It 'T181-42 Valheim going offline closes everyone once, after the last lines are read' {
        [void]$W.Step($Now + 1000, $true, $false)
        Add ((At ($Now + 2000) "Got connection SteamID $Steam2") + (At ($Now + 3000) 'Got character ZDOID from Ivar : 333:1'))
        $r = @($W.Step($Now + 4000, $false, $false))
        $r.Count | Should -Be 2; $r[0].Type | Should -Be 'join'; $r[1].Type | Should -Be 'down'; $r[1].HostStopped | Should -BeFalse; $r[1].Live | Should -BeTrue
        @($r[1].Players | ForEach-Object { $_.Name } | Sort-Object) | Should -Be 'Ivar', 'Ragnar'
        ($r[1].Players | Where-Object { $_.Name -eq 'Ragnar' }).JoinedMs | Should -Be ($Now - 7190000)
        @($W.Step($Now + 5000, $false, $false)).Count | Should -Be 0
        [IO.File]::WriteAllText($Log, (At ($Now + 30000) 'starting'))
        @($W.Step($Now + 31000, $true, $false)).Count | Should -Be 0 -Because 'the restart belongs to the same stop'
    }
    It 'T181-42 it says so with nobody online too, and passes on that the host did it' {
        [void]$W.Step($Now + 1000, $true, $false)
        Add (At ($Now + 2000) "Closing socket $Steam")
        $r = @($W.Step($Now + 3000, $false, $true))
        $r[0].Type | Should -Be 'leave'; $r[1].Type | Should -Be 'down'; @($r[1].Players).Count | Should -Be 0; $r[1].HostStopped | Should -BeTrue
    }
    It 'T181-43 a restart too quick to be seen offline still closes everyone, before the new lines' {
        [void]$W.Step($Now + 1000, $true, $false)
        [IO.File]::WriteAllText($Log, (At ($Now + 2000) "Got connection SteamID $Steam") + (At ($Now + 2000) 'Got character ZDOID from Ragnar : 9:1'))
        $r = @($W.Step($Now + 3000, $true, $false))
        $r[0].Type | Should -Be 'down'; $r[0].Players[0].Name | Should -Be 'Ragnar'; $r[1].Type | Should -Be 'join'
        @($W.Step($Now + 4000, $true, $false)).Count | Should -Be 0
    }
    It 'T181-44 players in the log of a Valheim that is not running are forgotten without a message' {
        @($W.Step($Now + 1000, $false, $false) | Where-Object { $_.Live }).Count | Should -Be 0
        [void]$W.Step($Now + 2000, $true, $false)
        @(@($W.Step($Now + 3000, $false, $false))[0].Players).Count | Should -Be 0
    }
    It 'T181-44 not knowing yet whether Valheim runs forgets nobody' {
        [void]$W.Step($Now + 1000, $null, $false); [void]$W.Step($Now + 2000, $true, $false)
        @($W.Step($Now + 3000, $false, $false))[0].Players[0].Name | Should -Be 'Ragnar'
    }
}

Describe 'New-LogTail' {
    BeforeEach { $script:Path = Join-Path $TestDrive 'v.log'; $script:Tail = New-LogTail -Path $Path }
    It 'T110-06 starts at the end, then returns whole new lines only' {
        Set-Content -LiteralPath $Path -Value 'old line' -Encoding UTF8
        @($Tail.Poll()).Count | Should -Be 0
        [IO.File]::AppendAllText($Path, "new one`r`nhalf")
        @($Tail.Poll()) | Should -Be @('new one')
        [IO.File]::AppendAllText($Path, " done`r`n")
        @($Tail.Poll()) | Should -Be @('half done')
    }
    It 'T110-07 reads from the start again when the file is emptied, and says so' {
        Set-Content -LiteralPath $Path -Value 'a long old line here' -Encoding UTF8
        $Tail.Poll() | Out-Null
        Set-Content -LiteralPath $Path -Value 'x' -Encoding UTF8
        @($Tail.Poll()) | Should -Be @('x')
        $Tail.WasReset | Should -BeTrue
    }
    It 'T181-10 a 1 MB log is re-read in bounded pieces, then followed' {
        [IO.File]::WriteAllText($Path, ('x' * 98 + "`r`n") * 10486)
        $t = New-LogTail -Path $Path -FromStart
        $t.Poll() | Out-Null; $t.Offset | Should -Be 262144; $t.CaughtUp | Should -BeFalse
        1..4 | ForEach-Object { $t.Poll() | Out-Null }; $t.CaughtUp | Should -BeTrue
        [IO.File]::AppendAllText($Path, "new`r`n"); @($t.Poll()) | Should -Be @('new')
    }
    It 'T181-10 without -FromStart a tail is caught up at once; with it, a log that appears later is read whole' {
        $Tail.CaughtUp | Should -BeTrue
        $t = New-LogTail -Path $Path -FromStart
        Remove-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        @($t.Poll()).Count | Should -Be 0; $t.CaughtUp | Should -BeFalse
        [IO.File]::WriteAllText($Path, "first`r`n"); @($t.Poll()) | Should -Be @('first'); $t.CaughtUp | Should -BeTrue
    }
    It 'T181-10 a letter cut in two between reads stays whole' {
        $name = 'Bj' + [char]0xF6 + 'rn'; $bytes = [Text.Encoding]::UTF8.GetBytes("$name`r`n")
        [IO.File]::WriteAllBytes($Path, [byte[]]@()); $Tail.Poll() | Out-Null
        foreach ($part in @(, $bytes[0..2]) + @(, $bytes[3..($bytes.Count - 1)])) {
            $fs = [IO.File]::Open($Path, 'Append'); $fs.Write([byte[]]$part, 0, $part.Count); $fs.Dispose()
            $script:Got = @($Tail.Poll())
        }
        $Got | Should -Be @($name)
    }
    It 'T110-08 gives nothing for a missing file' {
        @((New-LogTail -Path (Join-Path $TestDrive 'nope.log')).Poll()).Count | Should -Be 0
    }
}

Describe 'Discord message' {
    It 'T110-09 has the name, Steam ID and time, and pings nobody' {
        $t = [DateTimeOffset]::new(2026, 12, 5, 18, 30, 0, [TimeSpan]::Zero)
        $o = New-DiscordPayload -Type join -Name '@everyone `Bob*' -Id $Steam -Time $t | ConvertFrom-Json
        $o.allowed_mentions.parse.Count | Should -Be 0
        $o.embeds[0].title | Should -Be '@everyone Bob joined Valheim'
        $o.embeds[0].description | Should -BeLike "*$Steam*<t:$($t.ToUnixTimeSeconds()):T>*"
        $o.embeds[0].timestamp | Should -Be '2026-12-05T18:30:00Z'
    }
    It 'T110-10 says left for a leave and shortens a long name' {
        $o = New-DiscordPayload -Type leave -Name ('x' * 100) -Id $Steam -Time ([DateTimeOffset]::UtcNow) | ConvertFrom-Json
        $o.embeds[0].title | Should -Be (('x' * 40) + ' left Valheim')
    }
    It 'T181-49 an unsure match shows no Steam ID and no profile' {
        $o = New-DiscordPayload -Type join -Name 'Ragnar' -Id $Steam -Time ([DateTimeOffset]::UtcNow) -Unsure
        $o | Should -Not -Match $Steam; ($o | ConvertFrom-Json).embeds[0].description | Should -BeLike '*not sure*'
        New-ReportPayload -Title 'T' -Lines 'x' -Rating Bad -Id $Steam -Time ([DateTimeOffset]::UtcNow) -Unsure | Should -Not -Match $Steam
    }
    It 'T181-08 the down message lists everyone, cleans names and pings nobody' {
        $two = @(@{ Name = '@everyone *Ragnar*'; Length = '2 h 14 min' }, @{ Name = 'Ivar'; Length = '40 min' })
        $o = New-DownPayload -Players $two -Time ([DateTimeOffset]::UtcNow) | ConvertFrom-Json
        $o.embeds[0].title | Should -Be 'Valheim went down with 2 players online'
        $o.embeds[0].description | Should -Be '@everyone Ragnar (2 h 14 min), Ivar (40 min)'
        $o.embeds[0].color | Should -Be 15548997
        $o.allowed_mentions.parse.Count | Should -Be 0
        (New-DownPayload -Players $two -Time ([DateTimeOffset]::UtcNow) -Rated | ConvertFrom-Json).embeds[0].title | Should -Be 'Valheim went down with 2 players online: BAD'
        $link = (New-DownPayload -Players @(@{ Name = '[prize](https://evil.example)'; Length = '1 min' }) -Time ([DateTimeOffset]::UtcNow) | ConvertFrom-Json).embeds[0].description
        $link | Should -Not -Match '[\[\]<]|://' -Because 'a name is text, never a link'; $link | Should -BeLike 'prize*(1 min)'
        (New-DownPayload -Players $two[1] -Time ([DateTimeOffset]::UtcNow) | ConvertFrom-Json).embeds[0].title | Should -Be 'Valheim went down with 1 player online'
    }
}

Describe 'Player reports in Discord' {
    BeforeAll {
        Import-Module (Join-Path (Get-RepoRoot) 'modules\Settings.psm1') -Force
        Add-Type -AssemblyName System.Net.Http
        function script:Answer([int]$Code, [string]$Body) {
            $r = New-Object System.Net.Http.HttpResponseMessage ([Net.HttpStatusCode]$Code); $r.Content = New-Object System.Net.Http.StringContent $Body
            $t = New-Object 'System.Threading.Tasks.TaskCompletionSource[System.Net.Http.HttpResponseMessage]'; $t.SetResult($r); $t.Task
        }
    }
    It 'T181-28 PlayerReports takes only true or false' {
        $s = Get-SrrDefaultSettings; $s.PlayerReports | Should -BeTrue; { Test-SrrSettings $s } | Should -Not -Throw
        $s.PlayerReports = $false; { Test-SrrSettings $s } | Should -Not -Throw
        $s.PlayerReports = 'yes'; { Test-SrrSettings $s } | Should -Throw '*PlayerReports*'
    }
    It 'T181-29 a message id is read from Discord''s answer, and anything else is no id' {
        Get-DiscordMessageId (Answer 200 '{"author":{"id":"999999999999999999"},"id":"111111111111111111"}') | Should -Be '111111111111111111'
        Get-DiscordMessageId (Answer 200 '{"id":"../../x"}') | Should -BeNullOrEmpty
        Get-DiscordMessageId (Answer 200 '{}') | Should -BeNullOrEmpty
        Get-DiscordMessageId (Answer 500 '{"id":"111111111111111111"}') | Should -BeNullOrEmpty
        Get-DiscordMessageId (Answer 200 'oops') | Should -BeNullOrEmpty
        $failed = New-Object 'System.Threading.Tasks.TaskCompletionSource[System.Net.Http.HttpResponseMessage]'; $failed.SetException((New-Object Exception 'x'))
        Get-DiscordMessageId $failed.Task | Should -BeNullOrEmpty
    }
    It 'T181-29 a report has its colour, its lines and the player''s profile, and pings nobody' {
        $t = [DateTimeOffset]::new(2026, 12, 5, 18, 30, 0, [TimeSpan]::Zero)
        foreach ($c in @{ R = 'Bad'; C = 15548997 }, @{ R = 'Rough'; C = 16705372 }, @{ R = 'Good'; C = 5763719 }, @{ R = 'NoProblems'; C = 9807270 }, @{ R = 'TooShort'; C = 9807270 }) {
            $o = New-ReportPayload -Title 'T' -Lines 'one', 'two' -Rating $c.R -Id $Steam -Time $t | ConvertFrom-Json
            $o.embeds[0].color | Should -Be $c.C
        }
        $o.embeds[0].title | Should -Be 'T'; $o.embeds[0].description | Should -Be "one`ntwo"; $o.embeds[0].url | Should -Be "https://steamcommunity.com/profiles/$Steam"
        $o.allowed_mentions.parse.Count | Should -Be 0; $o.username | Should -Be 'SRRVRR'
    }
    It 'T181-29 a post asks for the message only with -Wait, and an edit is a PATCH to that message' {
        # A real listener, so what goes over the wire is what is checked.
        $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0; $l.Start()
        try {
            $url = "http://127.0.0.1:$($l.LocalEndpoint.Port)/api/webhooks/1/t"
            function Wire($Task) {
                $c = $l.AcceptTcpClient(); $st = $c.GetStream(); $st.ReadTimeout = 5000; $buf = New-Object byte[] 8192; $text = ''
                while ($text -notmatch '\{"n":\d\}') { $n = $st.Read($buf, 0, 8192); if (-not $n) { break }; $text += [Text.Encoding]::ASCII.GetString($buf, 0, $n) }
                $b = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: 27`r`nConnection: close`r`n`r`n{`"id`":`"333333333333333333`"}"); $st.Write($b, 0, $b.Length); $c.Close()
                [void]$Task.Wait(5000); $text
            }
            Wire (Send-DiscordWebhook $url '{"n":1}') | Should -Match '^POST /api/webhooks/1/t HTTP/1\.1\r\n'
            $task = Send-DiscordWebhook $url '{"n":2}' -Wait
            Wire $task | Should -Match '^POST /api/webhooks/1/t\?wait=true HTTP/1\.1\r\n'; Get-DiscordMessageId $task | Should -Be '333333333333333333'
            Wire (Edit-DiscordWebhook $url '333333333333333333' '{"n":3}') | Should -Match '(?s)^PATCH /api/webhooks/1/t/messages/333333333333333333 HTTP/1\.1\r\n.*application/json'
        } finally { $l.Stop() }
    }
}

Describe 'DiscordWebhookUrl setting' {
    BeforeAll { Import-Module (Join-Path (Get-RepoRoot) 'modules\Settings.psm1') -Force }
    It 'T110-11 accepts empty and a webhook address, and refuses anything else' {
        $s = Get-SrrDefaultSettings
        { Test-SrrSettings $s } | Should -Not -Throw
        $s.DiscordWebhookUrl = 'https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz_-ABC'
        { Test-SrrSettings $s } | Should -Not -Throw
        $s.DiscordWebhookUrl = 'https://example.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz'
        { Test-SrrSettings $s } | Should -Throw '*DiscordWebhookUrl*'
    }
}

Describe 'General Discord notices' {
    BeforeAll {
        Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1') -Force
        Import-Module (Join-Path (Get-RepoRoot) 'modules\Settings.psm1') -Force
        function New-TestEvent($Type, $Severity, $Data = @{}, $Maintenance = $false) {
            [pscustomobject]@{ type = $Type; severity = $Severity; data = $Data; maintenance = $Maintenance; time = 1700000000000 }
        }
    }
    It 'T110-13 sends Valheim events to the Valheim channel and other warnings and flags to the general one' {
        Get-NoticeRoute (New-TestEvent 'service-offline' 'warn' @{ name = 'Valheim' }) | Should -Be 'valheim'
        Get-NoticeRoute (New-TestEvent 'valheim-start' 'info') | Should -Be 'valheim'
        Get-NoticeRoute (New-TestEvent 'service-offline' 'warn' @{ name = 'Plex' }) | Should -Be 'general'
        Get-NoticeRoute (New-TestEvent 'drive-full' 'flag') | Should -Be 'general'
        Get-NoticeRoute (New-TestEvent 'started' 'info') | Should -Be 'general'
        Get-NoticeRoute (New-TestEvent 'maintenance-on' 'info') | Should -BeNullOrEmpty
    }
    It 'T110-14 sends nothing while Maintenance is on' {
        Get-NoticeRoute (New-TestEvent 'drive-full' 'flag' @{} $true) | Should -BeNullOrEmpty
    }
    It 'T110-15 builds a notice that names the machine and cannot ping anyone' {
        $o = New-NoticePayload -Event (New-TestEvent 'drive-full' 'flag' @{ drive = '@everyone `C`' }) -Machine 'ALEXANDRIA' | ConvertFrom-Json
        $o.allowed_mentions.parse.Count | Should -Be 0
        $o.embeds[0].title | Should -Be 'ALEXANDRIA: drive-full'
        $o.embeds[0].description | Should -Not -Match '`'
    }
    It 'T110-16 validates DiscordNoticeWebhookUrl like the Valheim one' {
        $s = Get-SrrDefaultSettings
        $s.DiscordNoticeWebhookUrl = 'https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz_-ABC'
        { Test-SrrSettings $s } | Should -Not -Throw
        $s.DiscordNoticeWebhookUrl = 'https://example.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz'
        { Test-SrrSettings $s } | Should -Throw '*DiscordNoticeWebhookUrl*'
    }
}

Describe 'The Discord sender' {
    It 'T131-01 Send-DiscordWebhook under strict mode returns a task, and a refused connection is reported as a problem, never a throw' {
        $task = Send-DiscordWebhook 'http://127.0.0.1:9/api/webhooks/1' '{}'
        $task | Should -Not -BeNullOrEmpty
        try { [void]$task.Wait(15000) } catch { $null = $_ }
        Get-DiscordTaskProblem $task | Should -Be 'Discord could not be reached.'
    }
}

Describe 'Alert notices (#133)' {
    BeforeAll {
        Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1') -Force
        function New-NoticeEvent($Type, $Severity, $Data = @{}) { [pscustomobject]@{ type = $Type; severity = $Severity; data = $Data; maintenance = $false; time = 1700000000000 } }
    }
    It 'T133-02 a problem that ended is told to the channel the problem went to' {
        Get-NoticeRoute (New-NoticeEvent 'service-back' 'ok' @{ name = 'Plex' }) | Should -Be 'general'
        Get-NoticeRoute (New-NoticeEvent 'service-back' 'ok' @{ name = 'Valheim' }) | Should -Be 'valheim'
        Get-NoticeRoute (New-NoticeEvent 'drive-space-ok' 'ok' @{ drive = 'D:' }) | Should -Be 'general'
        Get-NoticeRoute (New-NoticeEvent 'vram-spill-ended' 'ok') | Should -Be 'general'
        Get-NoticeRoute (New-NoticeEvent 'stopped' 'warn') | Should -Be 'general'
    }
    It 'T133-03 every notice carries the logo as its avatar, and an ok notice is green' {
        $ok = New-NoticePayload -Event (New-NoticeEvent 'service-back' 'ok' @{ name = 'Plex' }) -Machine 'ALEXANDRIA' | ConvertFrom-Json
        $ok.embeds[0].color | Should -Be 5763719
        (New-NoticePayload -Event (New-NoticeEvent 'drive-full' 'flag') -Machine 'ALEXANDRIA' | ConvertFrom-Json).embeds[0].color | Should -Be 15548997
        (New-NoticePayload -Event (New-NoticeEvent 'vram-spill' 'warn') -Machine 'BLACKMESA' | ConvertFrom-Json).embeds[0].color | Should -Be 16705372
        $ok.avatar_url | Should -Match '^https://raw\.githubusercontent\.com/nscarritt/SRRVRR/main/web/img/srrvrr-512\.png$'
        $ok.embeds[0].footer.text | Should -Be 'OK'
        (New-NoticePayload -Event (New-NoticeEvent 'crashed' 'flag') -Machine 'A' | ConvertFrom-Json).embeds[0].footer.text | Should -Be 'Error'
        (New-NoticePayload -Event (New-NoticeEvent 'stopped' 'warn') -Machine 'A' | ConvertFrom-Json).embeds[0].footer.text | Should -Be 'Warning'
        Get-NoticeRoute (New-NoticeEvent 'valheim-offline-unexpected' 'flag') | Should -Be 'valheim'
        Get-NoticeRoute (New-NoticeEvent 'crashed' 'flag') | Should -Be 'general'
        Get-NoticeRoute (New-NoticeEvent 'unclean-shutdown' 'flag') | Should -Be 'general'
        $join = New-DiscordPayload -Type 'join' -Name 'Ragnar' -Id '76561198000000001' -Time ([DateTimeOffset]::FromUnixTimeSeconds(1700000000)) | ConvertFrom-Json
        $join.avatar_url | Should -Be $ok.avatar_url
    }
    It 'T133-04 a failed reading says which reading failed and why' {
        $p = { param($e) (New-NoticePayload -Event (New-NoticeEvent 'sampler-error' 'warn' @{ source = 'slow-sampler'; error = $e }) -Machine 'BLACKMESA' | ConvertFrom-Json).embeds[0].description }
        & $p 'tempError: the PawnIO driver is missing; run Install Temperature Sensors.bat' | Should -Be 'Temperatures failed: the PawnIO driver is missing; run Install Temperature Sensors.bat'
        & $p 'drivesError: Access is denied' | Should -Be 'Drives failed: Access is denied'
        & $p 'workstationError: workstation readings unavailable' | Should -Be 'Workstation readings failed: workstation readings unavailable'
        & $p 'something odd' | Should -Be 'A reading failed: something odd'
        (New-NoticePayload -Event (New-NoticeEvent 'worker-stopped' 'warn' @{ error = 'boom' }) -Machine 'BLACKMESA' | ConvertFrom-Json).embeds[0].description | Should -Be 'A background worker stopped: boom'
    }
}
