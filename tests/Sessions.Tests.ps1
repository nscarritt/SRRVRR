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
