# modules\Sessions.psm1: how a player's session went, for any game (session reports, D3).
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Sessions.psm1') -Force
    # A finished one-hour session with 360 replies of 5 ms and its traffic measured, then the overrides.
    function script:S([hashtable]$Set = @{}) {
        $s = New-Session -Id '76561198000000001' -Name 'Ragnar' -JoinMs 0
        $s.LeaveMs = 3600000; $s.End = 'quit'; $s.Replies = @(5) * 360; $s.TrafficMeasured = $true
        foreach ($k in $Set.Keys) { if ($k -eq 'LengthMs') { $s.LeaveMs = $s.JoinMs + $Set[$k] } else { $s.$k = $Set[$k] } }
        $s
    }
    # Freezes of these lengths, a minute apart.
    function script:Freeze([long[]]$Ms, [string]$Side = 'unknown') { $at = 60000; foreach ($m in $Ms) { @{ StartMs = $at; EndMs = $at + $m; Side = $Side }; $at += 60000 + $m } }
    function script:Join($Book, [string]$Id, [long]$At, [bool]$Live = $true) { $Book.Apply(@{ Type = 'join'; Id = $Id; Name = "name $Id"; AtMs = $At; ConnectedMs = $At; Ms = $null; Live = $Live }) }
    function script:Happened([string]$Type, [string]$Id, [long]$At, $Ms = $null, [bool]$Live = $true) { @{ Type = $Type; Id = $Id; Name = "name $Id"; AtMs = $At; ConnectedMs = $null; Ms = $Ms; Live = $Live } }
    function script:Leave([string]$Id, [long]$At) { Happened 'leave' $Id $At }
    function script:Timeout([long]$At) { Happened 'timeout' '' $At }
}

Describe 'Get-SessionRating' {
    It 'T181-12 rates <Name> as <Want>' -ForEach @(
        @{ Name = 'a clean hour'; Set = @{}; Want = 'Good' }
        @{ Name = 'a lost connection'; Set = @{ End = 'lost' }; Want = 'Bad' }
        @{ Name = 'the server going down'; Set = @{ End = 'down' }; Want = 'Bad' }
        @{ Name = 'a host stop'; Set = @{ HostStopped = $true }; Want = 'Good' }
        @{ Name = 'a host stop and a return when it is back'; Set = @{ HostStopped = $true; ReturnedAfterMs = 90000 }; Want = 'Good' }
        @{ Name = '30 s without a reply'; Set = @{ NoReplyMs = 30000 }; Want = 'Bad' }
        @{ Name = '20 s without a reply'; Set = @{ NoReplyMs = 20000 }; Want = 'Good' }
        @{ Name = 'a quick return after a quit'; Set = @{ ReturnedAfterMs = 300000 }; Want = 'Rough' }
        @{ Name = 'three deaths'; Set = @{ Deaths = 3 }; Want = 'Good' }
        @{ Name = 'no traffic measured'; Set = @{ TrafficMeasured = $false }; Want = 'NoProblems' }
        @{ Name = 'no replies'; Set = @{ Replies = @() }; Want = 'NoProblems' }
    ) { (Get-SessionRating -Session (S $Set)).Rating | Should -Be $Want }

    It 'T181-12 says why, in the order of the table, for the winning rating only' {
        (Get-SessionRating -Session (S)).Why.Count | Should -Be 0
        $bad = S @{ End = 'lost'; ReturnedAfterMs = 40000; NoReplyMs = 40000; Freezes = @(Freeze 9000, 5000, 5000, 5000, 5000, 5000, 30000); Replies = @(300) * 36 + @(5) * 324 }
        (Get-SessionRating -Session $bad).Why | Should -Be 'lost connection, came back 40 s later', 'the server gave no reply for 40 s', 'connection froze 7 times, 1 min in all'
        (Get-SessionRating -Session (S @{ End = 'down'; ReturnedAfterMs = 40000 })).Why | Should -Be @('the server went down')
        $rough = S @{ ReturnedAfterMs = 40000; Freezes = @(Freeze 12000); Replies = @(300) * 36 + @(5) * 324 }
        (Get-SessionRating -Session $rough).Why | Should -Be 'the server was slow to reply for 6 min', 'connection froze once, for 12 s', 'came back 40 s after leaving'
    }
    It 'T181-13 slow replies are Rough above 5%, not at 5%, and never for fewer than 3' {
        (Get-SessionRating -Session (S @{ Replies = @(251) * 18 + @(5) * 342 })).Rating | Should -Be 'Good'
        (Get-SessionRating -Session (S @{ Replies = @(251) * 19 + @(5) * 341 })).Rating | Should -Be 'Rough'
        (Get-SessionRating -Session (S @{ Replies = @(250) * 360 })).Rating | Should -Be 'Good'
        (Get-SessionRating -Session (S @{ Replies = @(251) * 2 + @(5) * 8 })).Rating | Should -Be 'Good'
    }
    It 'T181-14 freezes: 2 short ones Good, 3 Rough, 10 s in all Rough, 60 s in all Bad' {
        (Get-SessionRating -Session (S @{ Freezes = @(Freeze 2000, 2000) })).Rating | Should -Be 'Good'
        (Get-SessionRating -Session (S @{ Freezes = @(Freeze 2000, 2000, 2000) })).Rating | Should -Be 'Rough'
        (Get-SessionRating -Session (S @{ Freezes = @(Freeze 10000) })).Rating | Should -Be 'Rough'
        (Get-SessionRating -Session (S @{ Freezes = @(Freeze 30000, 30000) })).Rating | Should -Be 'Bad'
    }
    It 'T181-15 in a 10-minute session 30 s of freezes is Bad; in a 2-minute one 10 s is' {
        (Get-SessionRating -Session (S @{ LengthMs = 600000; Freezes = @(Freeze 29999) })).Rating | Should -Be 'Rough'
        (Get-SessionRating -Session (S @{ LengthMs = 600000; Freezes = @(Freeze 30000) })).Rating | Should -Be 'Bad'
        (Get-SessionRating -Session (S @{ LengthMs = 120000; Freezes = @(Freeze 10000) })).Rating | Should -Be 'Bad'
    }
    It 'T181-16 under 5 minutes is TooShort, unless something went wrong' {
        (Get-SessionRating -Session (S @{ LengthMs = 299999 })).Rating | Should -Be 'TooShort'
        (Get-SessionRating -Session (S @{ LengthMs = 300000 })).Rating | Should -Be 'Good'
        (Get-SessionRating -Session (S @{ LengthMs = 299999; End = 'lost' })).Rating | Should -Be 'Bad'
    }
    It 'T181-11 a session length reads in plain units' {
        45000, 59999, 2400000, 3600000, 3720000, 90000000, 2592000000, -5 | ForEach-Object { Format-SessionLength $_ } | Should -Be '45 s', '59 s', '40 min', '1 h', '1 h 2 min', '25 h', '720 h', '0 s'
    }
}

Describe 'New-SessionBook' {
    It 'T181-17 a timeout line beside the leave means lost; one line for two leavers marks neither' {
        $b = New-SessionBook; Join $b 'A' 0
        $b.Apply((Leave 'A' 900000)); $b.Apply((Timeout 900500))
        @($b.Tick(901999)).Count | Should -Be 0
        $r = @($b.Tick(902000)); $r.Count | Should -Be 1; $r[0].Action | Should -Be 'report'; $r[0].Sessions[0].End | Should -Be 'lost'
        $b = New-SessionBook; Join $b 'A' 0; Join $b 'B' 0
        $b.Apply((Leave 'A' 900000)); $b.Apply((Leave 'B' 900100)); $b.Apply((Timeout 900200))
        @($b.Tick(903000) | ForEach-Object { $_.Sessions[0].End }) | Should -Be 'quit', 'quit'
    }
    It 'T181-17 a timeout line just before the leave counts too, and two lines cover two leavers' {
        $b = New-SessionBook; Join $b 'A' 0; Join $b 'B' 0
        $b.Apply((Timeout 899000)); $b.Apply((Timeout 899100)); $b.Apply((Leave 'A' 900000)); $b.Apply((Leave 'B' 900100))
        [void]$b.Tick(901000)
        @($b.Tick(902100) | ForEach-Object { $_.Sessions[0].End }) | Should -Be 'lost', 'lost'
        $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Timeout 800000)); [void]$b.Tick(850000); $b.Apply((Leave 'A' 900000))
        @($b.Tick(902000))[0].Sessions[0].End | Should -Be 'quit' -Because 'that timeout was long before'
    }
    It 'T181-18 a return within 5 minutes gives one update, a later one none' {
        $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Leave 'A' 900000)); $b.Tick(902000) | Out-Null
        Join $b 'A' 940000
        $u = @($b.Tick(941000)); $u[0].Action | Should -Be 'update'; $u[0].Sessions[0].ReturnedAfterMs | Should -Be 40000
        @($b.Tick(942000)).Count | Should -Be 0
        $b.Apply((Leave 'A' 2000000)); $b.Tick(2002000) | Out-Null
        Join $b 'A' 2300001; @($b.Tick(2301000)).Count | Should -Be 0
    }
    It 'T181-18 a return before the report is ready is part of it' {
        $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Leave 'A' 900000)); Join $b 'A' 901000
        $r = @($b.Tick(902000)); $r.Count | Should -Be 1; $r[0].Action | Should -Be 'report'; $r[0].Sessions[0].ReturnedAfterMs | Should -Be 1000
    }
    It 'T181-19 a clock that steps back an hour never gives a negative length or a false problem' {
        $b = New-SessionBook; Join $b 'A' 7200000; $b.Apply((Leave 'A' 5400000))
        $s = @($b.Tick(5402000))[0].Sessions[0]
        $s.LeaveMs | Should -Be $s.JoinMs; (Get-SessionRating -Session $s).Rating | Should -Be 'TooShort'
        $b = New-SessionBook; Join $b 'A' 0; $b.Reply(5000000, $null); $b.Reply(1400000, $null); $b.Apply((Leave 'A' 5010000))
        $s = @($b.Tick(1420000))[0].Sessions[0]   # stepped back while settling: reported at once, not an hour later
        $s.NoReplyMs | Should -Be 0
    }
    It 'T181-20 the server dying just after a leave updates that report, once' {
        $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Leave 'A' 900000)); $b.Tick(902000) | Out-Null
        $b.Down(960000, $false)
        $u = @($b.Tick(960000)); $u.Count | Should -Be 1; $u[0].Action | Should -Be 'update'; $u[0].Sessions[0].End | Should -Be 'down'
        $b.Down(960000, $false); Join $b 'A' 961000; @($b.Tick(962000)).Count | Should -Be 0 -Because 'the report already says so'
        $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Leave 'A' 900000)); $b.Tick(902000) | Out-Null
        $b.Down(960001, $false); @($b.Tick(960001)).Count | Should -Be 0
    }
    It 'T181-20 everyone online, and whoever was just leaving, shares one down item' {
        $b = New-SessionBook; Join $b 'A' 0; Join $b 'B' 60000; Join $b 'C' 120000; $b.Apply((Leave 'C' 899000))
        $b.Down(900000, $false)
        $r = @($b.Tick(900000)); $r.Count | Should -Be 1; $r[0].Action | Should -Be 'down'
        @($r[0].Sessions | ForEach-Object { $_.Id }) | Should -Be 'A', 'B', 'C'; @($r[0].Sessions | ForEach-Object { $_.End }) | Should -Be 'down', 'down', 'down'
        $r[0].Sessions[0].LeaveMs | Should -Be 900000; $r[0].Sessions[2].LeaveMs | Should -Be 899000
        @($b.Tick(990000)).Count | Should -Be 0
    }
    It 'T181-20 a stop by the host gives each player their own report, and does not wipe out a lost connection' {
        $b = New-SessionBook; Join $b 'A' 0; Join $b 'B' 0; Join $b 'C' 0
        $b.Apply((Leave 'C' 890000)); $b.Apply((Timeout 890000)); $b.Tick(892000) | Out-Null
        $b.Down(900000, $true)
        $r = @($b.Tick(900000))
        @($r | ForEach-Object { $_.Action } | Sort-Object) | Should -Be 'report', 'report', 'update'
        @($r | ForEach-Object { $_.Sessions[0].HostStopped }) | Should -Be $true, $true, $true
        ($r | Where-Object { $_.Action -eq 'update' }).Sessions[0].End | Should -Be 'lost'
        @($r | Where-Object { $_.Action -eq 'report' } | ForEach-Object { $_.Sessions[0].End }) | Should -Be 'quit', 'quit'
        Join $b 'A' 960000; @($b.Tick(961000)).Count | Should -Be 0 -Because 'coming back after the host stopped it says nothing'
    }
    It 'T181-45 each session keeps the replies of its own time, and its longest run without one' {
        $b = New-SessionBook; Join $b 'A' 0; $b.Reply(10000, 5); $b.Reply(20000, $null); $b.Reply(30000, $null); $b.Reply(40000, 7)
        Join $b 'B' 45000; $b.Reply(50000, $null); $b.Reply(60000, 9)
        $b.Apply((Leave 'A' 900000)); $b.Apply((Leave 'B' 900000))
        $a, $c = @($b.Tick(902000) | ForEach-Object { $_.Sessions[0] })
        $a.Replies.ToArray() | Should -Be 5, 7, 9; $a.NoReplyMs | Should -Be 10000
        $c.Replies.ToArray() | Should -Be @(9); $c.NoReplyMs | Should -Be 0 -Because 'one missed answer has no length'
    }
    It 'T181-46 players from before SRRVRR started are measured from its start, and old leaves are not reported' {
        $b = New-SessionBook -StartMs 500000
        Join $b 'A' 0 $false; Join $b 'B' 0 $false; $b.Apply((Happened 'death' 'A' 1000 $null $false)); $b.Apply((Happened 'leave' 'B' 400000 $null $false)); $b.Apply((Happened 'timeout' '' 400000 $null $false))
        @($b.Tick(501000)).Count | Should -Be 0
        Join $b 'B' 550000; Join $b 'C' 600000; foreach ($id in 'A', 'B', 'C') { $b.Apply((Leave $id 1000000)) }
        $r = @($b.Tick(1002000) | ForEach-Object { $_.Sessions[0] })
        $r.Count | Should -Be 3; $r[0].MeasuredFromMs | Should -Be 500000; $r[0].JoinMs | Should -Be 0; $r[0].Deaths | Should -Be 1
        $r[1].MeasuredFromMs | Should -BeNullOrEmpty; $r[1].End | Should -Be 'quit'; $r[2].MeasuredFromMs | Should -BeNullOrEmpty
    }
    It 'T181-47 a death counts for its player and a save for everyone online' {
        $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Happened 'save' '' 1000 5000.5)); Join $b 'B' 2000
        $b.Apply((Happened 'save' '' 3000 3200.0)); $b.Apply((Happened 'death' 'A' 4000)); $b.Apply((Happened 'death' 'A' 5000)); $b.Apply((Happened 'death' 'nobody' 5000))
        $b.Apply((Leave 'A' 900000)); $b.Apply((Leave 'B' 900000)); $b.Apply((Leave 'nobody' 900000))
        $a, $c = @($b.Tick(902000) | ForEach-Object { $_.Sessions[0] })
        $a.Deaths, $c.Deaths | Should -Be 2, 0; $a.LongestSaveMs, $c.LongestSaveMs | Should -Be 5000.5, 3200
    }
    It 'T181-21 the shared module names no game' {
        [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\Sessions.psm1')) | Should -Not -Match '(?i)valheim|steam|zdo'
    }
}

Describe 'A crash after somebody came back' {
    It 'T181-51 leaves the first report alone' {
        $b = New-SessionBook
        $b.Apply(@{ Type = 'join'; Id = 'A'; Name = 'A'; AtMs = 0 }); $b.Apply(@{ Type = 'leave'; Id = 'A'; Name = 'A'; AtMs = 600000 }); $b.Tick(603000) | Out-Null
        $b.Apply(@{ Type = 'join'; Id = 'A'; Name = 'A'; AtMs = 630000 }); $b.Tick(631000) | Out-Null
        $b.Down(650000, $false)
        @($b.Tick(651000)).Action | Should -Be 'down' -Because 'the visit that ended by quitting did not end in the crash'
    }
}

Describe 'Get-ReportText' {
    BeforeAll { function script:Text($Session) { Get-ReportText -Session $Session -Rating (Get-SessionRating -Session $Session) -Place 'Valheim' } }
    It 'T181-22 a good session reads exactly as designed' {
        $r = Text (S @{ Name = 'Ivar'; LengthMs = 3720000 })
        $r.Title | Should -Be 'Ivar left Valheim: GOOD (1 h 2 min)'
        $r.Lines | Should -Be @('No problems seen. Server reply 5 ms. Deaths: 0')
        (Text (S @{ LongestSaveMs = 3240.5 })).Lines | Should -Be @('No problems seen. Server reply 5 ms, longest save pause 3.2 s. Deaths: 0')
    }
    It 'T181-23 a bad session says why, whose side, the server and the deaths' {
        $s = S @{ Name = 'Ragnar'; LengthMs = 8040000; End = 'lost'; ReturnedAfterMs = 40000; Deaths = 3
            Replies = @(4) * 803 + @(180); Freezes = @(Freeze 9000, 2000, 2000, 2000, 2000, 2000 -Side player) }
        $r = Text $s
        $r.Title | Should -Be 'Ragnar left Valheim: BAD (2 h 14 min)'
        $r.Lines | Should -Be @('Why: lost connection, came back 40 s later',
            'Connection: froze 6 times, longest 9 s, only on Ragnar''s side', 'Server: reply 4 ms typical, 180 ms slowest', 'Deaths: 3')
    }
    It 'T181-23 the connection line says whose side in each case' {
        $line = { param($f) (Text (S @{ ReturnedAfterMs = 1000; Freezes = @($f) })).Lines[1] }
        & $line @() | Should -Be 'Connection: no freezes'
        & $line (Freeze 3500 -Side player) | Should -Be 'Connection: froze once, for 3 s, on Ragnar''s side'
        & $line (Freeze 2000, 3000 -Side server) | Should -Be 'Connection: froze 2 times, longest 3 s, only on the server''s side'
        & $line (Freeze 2000, 3000) | Should -Be 'Connection: froze 2 times, longest 3 s, can''t tell whose side'
        & $line (@(Freeze 2000, 2000, 2000, 2000 -Side player) + @(Freeze 5000, 2000 -Side server)) | Should -Be 'Connection: froze 6 times, longest 5 s, 4 on Ragnar''s side, 2 on the server''s side'
        & $line (@(Freeze 2000 -Side player) + @(Freeze 2000)) | Should -Be 'Connection: froze 2 times, longest 2 s, 1 on Ragnar''s side, 1 can''t tell'
    }
    It 'T181-24 what was not measured says so' {
        $r = Text (S @{ Replies = @(); TrafficMeasured = $false })
        $r.Title | Should -BeLike '*: NO PROBLEMS SEEN (*'
        $r.Lines | Should -Be @('Connection: not measured', 'Server: not measured', 'Deaths: 0')
    }
    It 'T181-25 a host stop and a restart partway each add their line, and a short visit only counts deaths' {
        (Text (S @{ HostStopped = $true })).Lines | Should -Contain 'The host stopped the server.'
        (Text (S @{ MeasuredFromMs = 1798402500000 })).Lines | Should -Contain 'Measured from <t:1798402500:t>'
        $r = Text (S @{ LengthMs = 90000 }); $r.Title | Should -Be 'Ragnar left Valheim: TOO SHORT TO RATE (1 min)'; $r.Lines | Should -Be @('Deaths: 0')
        (Text (S @{ ReturnedAfterMs = 40000 })).Title | Should -BeLike '*: ROUGH (1 h)'
    }
}

Describe 'New-ReportOutbox' {
    BeforeEach {
        $script:Posts = @{}; $script:Edits = @(); $script:EditTasks = @()
        $script:A = New-Session -Id 'A' -Name 'A' -JoinMs 0; $script:B = New-Session -Id 'B' -Name 'B' -JoinMs 0
        function script:Outbox {
            New-ReportOutbox -Send { param($json) $t = [pscustomobject]@{ IsCompleted = $false; Id = $null }; $script:Posts[$json] = $t; $t } `
                -Edit { param($id, $json) $script:Edits += "$id $json"; $t = [pscustomobject]@{ IsCompleted = $false; Id = $null }; $script:EditTasks += $t; $t } -ReadId { param($task) $task.Id }
        }
        function script:Complete($Json, $Id) { $script:Posts[$Json].Id = $Id; $script:Posts[$Json].IsCompleted = $true }
    }
    It 'T181-26 an update edits its own message, even when it comes before Discord has answered' {
        $o = Outbox; $o.Post($A, 'a1'); $o.Post($B, 'b1'); $o.Update($A, 'a2'); $script:Edits | Should -BeNullOrEmpty
        @($o.Poll(500)).Count | Should -Be 0
        Complete 'a1' '111111111111111111'; Complete 'b1' '222222222222222222'
        @($o.Poll(1000)).Count | Should -Be 2 -Because 'both answers go on to the problem log'
        $script:Edits | Should -Be @('111111111111111111 a2')
        @($o.Poll(2000)).Count | Should -Be 0
    }
    It 'T181-26 two updates in a row go one at a time, and the last one wins' {
        $o = Outbox; $o.Post($A, 'a1'); Complete 'a1' '1'; $o.Poll(1000) | Out-Null
        $o.Update($A, 'a2'); $o.Update($A, 'a3'); $o.Update($A, 'a4'); $o.Poll(2000) | Out-Null
        $script:Edits | Should -Be @('1 a2') -Because 'two edits under way could land in either order'
        $script:EditTasks[0].IsCompleted = $true
        @($o.Poll(3000)).Count | Should -Be 1; $script:Edits | Should -Be '1 a2', '1 a4'
    }
    It 'T181-26 a full server leaving at once goes out two a second, none lost, each with its newest text' {
        $o = Outbox; $all = 1..7 | ForEach-Object { New-Session -Id "P$_" -Name "P$_" -JoinMs 0 }
        foreach ($p in $all) { $o.Post($p, $p.Id) }
        $script:Posts.Count | Should -Be 2 -Because 'Discord refuses more than about 5 in 2 seconds'
        $o.Update($all[6], 'P7 changed')
        foreach ($second in 1..4) { foreach ($j in @($script:Posts.Keys)) { Complete $j "$j" }; $o.Poll(1000 * $second) | Out-Null; $script:Posts.Count | Should -Be ([Math]::Min(7, 2 + 2 * $second)) }
        @($script:Posts.Keys | Sort-Object) | Should -Be 'P1', 'P2', 'P3', 'P4', 'P5', 'P6', 'P7 changed'; $script:Edits | Should -BeNullOrEmpty
    }
    It 'T181-27 a failed post followed by a return edits nothing and does not throw' {
        $o = Outbox; $o.Post($A, 'a1'); Complete 'a1' $null; { $o.Poll(1000); $o.Update($A, 'a2'); $o.Poll(2000); $o.Update($B, 'never posted') } | Should -Not -Throw
        $script:Edits | Should -BeNullOrEmpty
    }
    It 'T181-27 a message is forgotten 6 minutes after it was posted' {
        $o = Outbox; $o.Post($A, 'a1'); Complete 'a1' '1'; $o.Poll(1000) | Out-Null; $o.Poll(361000) | Out-Null; $o.Sent.Count | Should -Be 1
        $o.Poll(361001) | Out-Null; $o.Sent.Count | Should -Be 0; $o.Update($A, 'a2'); $script:Edits | Should -BeNullOrEmpty
    }
}

# The player block of SRRVRR.ps1 itself, once a second against a real log file, with only Discord and the clock's owner faked.
Describe 'The player block of SRRVRR.ps1' {
    BeforeAll {
        Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1') -Force
        Add-Type -AssemblyName System.Net.Http
        $ast = Get-ScriptAst (Join-Path (Get-RepoRoot) 'SRRVRR.ps1')
        foreach ($name in 'Invoke-ValheimRequest', 'Start-PlayerWatch', 'Send-PlayerNotice', 'Send-PlayerReport', 'Invoke-PlayerWatch') {
            $f = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
            . ([scriptblock]::Create(($f.Extent.Text -replace "^function $name", "function script:$name")))
        }
        function script:Get-ValheimLogPath($Settings) { Join-Path $TestDrive 'console.log' }   # T181-07 checks the real one
        function script:Answer([string]$Body) {
            $r = New-Object System.Net.Http.HttpResponseMessage ([Net.HttpStatusCode]200); $r.Content = New-Object System.Net.Http.StringContent $Body
            $t = New-Object 'System.Threading.Tasks.TaskCompletionSource[System.Net.Http.HttpResponseMessage]'; $t.SetResult($r); $t.Task
        }
        function script:Note([string]$How, [string]$Json) { $e = ($Json | ConvertFrom-Json).embeds[0]; $script:Sent += "$How$($e.title) | $((@($e.description -split "`n") | Where-Object { $_ -notmatch '^(Steam ID|Time):' }) -join ' / ')" }
        function script:Send-DiscordWebhook([string]$Url, [string]$Json, [switch]$Wait) { Note $(if ($Wait) { '+' } else { '' }) $Json; $script:Id++; Answer "{`"id`":`"$(100000000000000000 + $script:Id)`"}" }
        function script:Edit-DiscordWebhook([string]$Url, [string]$MessageId, [string]$Json) { Note "edit $($MessageId.Substring(17)): " $Json; Answer '{}' }
        function script:Write-SrrError($Source, $Text) { $script:Sent += "ERROR $Text" }
        function script:Write-SrrLog($Level, $Source, $Text) { $script:Sent += "$Level $Text" }
        function script:Line([string]$Text) { [IO.File]::AppendAllText((Get-ValheimLogPath $settings), [DateTime]::Now.ToString('MM/dd/yyyy HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) + ": $Text`r`n") }
        function script:Valheim([bool]$Online) { $script:state.services = @(@{ name = 'Plex'; online = $true }, @{ name = 'Valheim'; online = $Online }); Invoke-PlayerWatch }
        function script:Reading($Value) { $script:state.activity = @{ Valheim = $Value }; Invoke-PlayerWatch }
        # Moves the book's clock on by ending the wait for a timeout line, instead of sleeping 2 seconds.
        function script:Settle { $script:playerBook.Limits.SettleMs = 0; Invoke-PlayerWatch; Invoke-PlayerWatch; $script:playerBook.Limits.SettleMs = 2000 }
        function script:NewBlock([bool]$Reports) {
            $script:settings = @{ DiscordWebhookUrl = 'https://discord.example/x'; PlayerReports = $Reports }
            $script:state = @{ services = $null; activity = $null }; $script:valheimStopAtMs = 0; $script:Sent = @(); $script:Id = 0
            $script:maintenance = [pscustomobject]@{}; $script:maintenance | Add-Member ScriptMethod IsOn { $false }
            $script:discordTasks = New-Object System.Collections.Generic.List[object]; $script:discordProblemAt = [DateTime]::MinValue
            # Ragnar has been on since New Year's Day.
            [IO.File]::WriteAllText((Get-ValheimLogPath $settings), "01/01/2026 10:00:00: Got connection SteamID 76561198000000001`r`n01/01/2026 10:00:09: Got character ZDOID from Ragnar : 111:1`r`n")
            Start-PlayerWatch; Invoke-PlayerWatch; Valheim $true
            Line 'Got connection SteamID 76561198000000002'; Line 'Got character ZDOID from *Ivar* : 222:1'; Invoke-PlayerWatch
        }
    }
    It 'T181-48 a leave posts one report with the cleaned name, and a return edits that report' {
        NewBlock $true
        $Sent | Should -Be @('Ivar joined Valheim | '); $script:Sent = @()
        1..4 | ForEach-Object { Reading @{ replyMs = 300 } }; Line 'Got character ZDOID from *Ivar* : 0:0'; Line 'Closing socket 76561198000000002'
        Invoke-PlayerWatch; $Sent | Should -BeNullOrEmpty -Because 'a timeout line may still come'
        Settle
        $Sent | Should -Be @('+Ivar left Valheim: ROUGH (0 s) | Why: the server was slow to reply for 40 s / Connection: not measured / Server: reply 300 ms typical, 300 ms slowest / Deaths: 1')
        $script:Sent = @(); Line 'Got connection SteamID 76561198000000002'; Line 'Got character ZDOID from *Ivar* : 333:1'; Invoke-PlayerWatch
        $Sent.Count | Should -Be 2; $Sent[0] | Should -Be 'Ivar joined Valheim | '
        $Sent[1] | Should -BeLike 'edit 2: Ivar left Valheim: ROUGH (0 s) | Why: the server was slow to reply for 40 s; came back * after leaving / *'
    }
    It 'T181-48 the same reading is not counted twice, a missed answer is one, and a query that is off is none' {
        NewBlock $true
        $r = @{ replyMs = 5 }; Reading $r; Reading $r; Invoke-PlayerWatch; Reading @{ error = 'off' }; Reading @{ error = 'stopped'; alert = $true }
        $s = $script:playerBook.Open['76561198000000002']
        $s.Replies.ToArray() | Should -Be @(5); $s.NoReplySinceMs | Should -Not -BeNullOrEmpty
    }
    It 'T181-48 Valheim going down is one rated message; stopped by the host, a report each' {
        NewBlock $true; $script:Sent = @(); Valheim $false; Invoke-PlayerWatch
        $Sent.Count | Should -Be 1; $Sent[0] | Should -Match '^Valheim went down with 2 players online: BAD \| Ragnar \(\d+ h.*\), Ivar \(0 s\)$'
        NewBlock $true; $script:Sent = @(); $script:valheimStopAtMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds(); Valheim $false; Invoke-PlayerWatch
        $Sent.Count | Should -Be 2
        ($Sent | Sort-Object)[0] | Should -Be '+Ivar left Valheim: TOO SHORT TO RATE (0 s) | Deaths: 0 / The host stopped the server.'
        ($Sent | Sort-Object)[1] | Should -Match '^\+Ragnar left Valheim: NO PROBLEMS SEEN \(.*\) \| .* / The host stopped the server\. / Measured from <t:\d+:t>$'
    }
    It 'T181-51 players from the log of a Valheim that was not running are in no later message' {
        NewBlock $true
        $script:state.services = $null; Start-PlayerWatch; Invoke-PlayerWatch; $script:Sent = @()   # SRRVRR starting again
        $script:playerBook.Open.Count | Should -Be 2
        Valheim $false   # the first thing known: that log is of an old run
        Valheim $true; Valheim $false; Invoke-PlayerWatch
        $Sent | Should -BeNullOrEmpty -Because 'nobody joined this run'
        $script:playerBook.Open.Count | Should -Be 0
    }
    It 'T181-49 two players loading in together: the report says the names may be swapped, without a profile' {
        NewBlock $true; $script:Sent = @()
        Line 'Got connection SteamID 76561198000000003'; Line 'Got connection SteamID 76561198000000004'
        Line 'Got character ZDOID from Bjorn : 444:1'; Line 'Closing socket 76561198000000004'; Invoke-PlayerWatch; Settle
        $Sent.Count | Should -Be 2; $Sent[1] | Should -BeLike '+Bjorn left Valheim:*Joined at the same time as someone else*'
    }
    It 'T181-53 a crash after Stop and then Start is Valheim going down, not a stop the host asked for' {
        NewBlock $true
        function script:Invoke-ValheimControl { @{ Run = @{ action = $script:Action; address = 'a' } } }   # the request is accepted
        function script:Add-SrrEvent { }
        foreach ($action in 'stop', 'start') { $script:Action = $action; $null = Invoke-ValheimRequest @{} '' 'a' }
        $script:Sent = @(); Valheim $false; Invoke-PlayerWatch
        $Sent.Count | Should -Be 1; $Sent[0] | Should -BeLike 'Valheim went down with 2 players online: BAD | *'
    }
    It 'T181-48 with PlayerReports off the messages are the plain ones' {
        NewBlock $false; Line 'Closing socket 76561198000000002'; Invoke-PlayerWatch
        $Sent | Should -Be 'Ivar joined Valheim | ', 'Ivar left Valheim | '
        $script:Sent = @(); Valheim $false; $Sent.Count | Should -Be 1; $Sent[0] | Should -Match '^Valheim went down with 1 player online \| Ragnar \('
        NewBlock $false; $script:Sent = @(); $script:valheimStopAtMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds(); Valheim $false
        $Sent | Should -Be 'Ragnar left Valheim | ', 'Ivar left Valheim | '
    }
}
