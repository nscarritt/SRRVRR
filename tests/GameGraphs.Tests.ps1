# T150-01 to T150-07: the Game card's graphs, kept by the fast sampler (#150).
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Events.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1') -Force -Global
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Counters.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Web.psm1') -Force
    function New-TrendRow([long]$Started = 1765795680000, [int]$AppId = 892970, [string]$State = 'ok', $Fps = 82.0, $Cpu = 4.0, $Gpu = 34.0, $Mem = 1000, $Vram = 2000) {
        @{ appId = $AppId; startedTs = $Started; fpsState = $State; fps = $Fps; cpu = $Cpu; gpu = $Gpu; mem = $Mem; vram = $Vram }
    }
}

Describe 'T150-01 the ring holds 60' {
    It 'T150-01 61 samples leave 60, oldest first, in all five arrays' {
        $trend = @{}
        $r = $null
        foreach ($i in 1..61) { $r = Update-GameTrend -Trend $trend -Games @(New-TrendRow -Cpu $i) }
        $t = $r['892970:1765795680000']
        $t.cpu.Count | Should -Be 60
        $t.cpu[0] | Should -Be 2
        $t.cpu[59] | Should -Be 61
        foreach ($k in 'fps', 'cpu', 'gpu', 'mem', 'vram') { @($t[$k]).Count | Should -Be 60 -Because $k }
    }
}

Describe 'T150-02 what an entry is' {
    It 'T150-02 fps is null unless fpsState is ok, and the rounding is as the contract says' {
        $trend = @{}
        $null = Update-GameTrend -Trend $trend -Games @(New-TrendRow -State 'ok' -Fps 82.0)
        $null = Update-GameTrend -Trend $trend -Games @(New-TrendRow -State 'waiting' -Fps 90.0)
        $r = Update-GameTrend -Trend $trend -Games @(New-TrendRow -State 'off' -Fps 91.0)
        $f = $r['892970:1765795680000'].fps
        $f[0] | Should -Be 82.0
        $f[1] | Should -BeNullOrEmpty
        $f[2] | Should -BeNullOrEmpty
        @($f).Count | Should -Be 3

        $r = Update-GameTrend -Trend @{} -Games @(New-TrendRow -Fps 82.04 -Cpu 4.55 -Gpu 97.25 -Mem 1234.6 -Vram 1234.6)
        $t = $r['892970:1765795680000']
        $t.fps[0] | Should -Be 82
        $t.cpu[0] | Should -Be ([math]::Round(4.55, 1))
        $t.gpu[0] | Should -Be ([math]::Round(97.25, 1))
        $t.mem[0] | Should -Be 1235
        $t.mem[0] | Should -BeOfType [long]
        $t.vram[0] | Should -Be 1235
        $t.vram[0] | Should -BeOfType [long]

        $r = Update-GameTrend -Trend @{} -Games @(New-TrendRow -Cpu $null)
        $r['892970:1765795680000'].cpu[0] | Should -BeNullOrEmpty
        @($r['892970:1765795680000'].cpu).Count | Should -Be 1
    }
}

Describe 'T150-03 one ring per running game' {
    It 'T150-03 a new startedTs is a new ring, and a game that is gone loses its ring' {
        $trend = @{}
        foreach ($i in 1..5) { $null = Update-GameTrend -Trend $trend -Games @(New-TrendRow -Started 100) }
        $r = Update-GameTrend -Trend $trend -Games @(New-TrendRow -Started 200)
        $r.ContainsKey('892970:200') | Should -BeTrue
        @($r['892970:200'].cpu).Count | Should -Be 1
        $r.ContainsKey('892970:100') | Should -BeFalse
        $trend.ContainsKey('892970:100') | Should -BeFalse
        $r = Update-GameTrend -Trend $trend -Games @()
        $trend.Count | Should -Be 0
        $r.Count | Should -Be 0
    }
}

Describe 'T150-04 the fast tick publishes the trend' {
    BeforeEach {
        Mock -ModuleName Workstation Update-GameFps { @{ fpsState = 'ok'; fps = 82.04; frameMs = 12.071; low1 = 68.0; resX = 3440; resY = 1440; api = 'D3D11' } }
        $row = @{ appId = 892970; name = 'Valheim'; startedTs = [long]1765795680000; pids = [int[]]@(100, 101)
                  procs = @(@{ name = 'valheim'; count = 1 }); cpu = 4.0; cores = 0.9; mem = [long]11811160064; vram = [long]21904333210; heldBack = 'cpu' }
        $script:link = [hashtable]::Synchronized(@{ Games = @($row); Gpu5 = @{ Sum = 0.0; N = 0 }; Seen = [hashtable]::Synchronized(@{}) })
        $script:by = @{ 100 = @{ 'l|0|1' = 20.04 }; 101 = @{ 'l|0|1' = 14.0 } }
    }
    It 'T150-04 rows carry trend with -Trend, lose only the trend when the update throws, and carry none without -Trend' {
        $state = @{ gpu = 34.0 }
        $trend = @{}
        Invoke-GameFastTick -State $state -Link $link -GpuByProcess $by -Fps @{} -FpsReader { $null } -NowMs 1765799999000 -Trend $trend
        $t = @($state.games)[0].trend
        foreach ($k in 'fps', 'cpu', 'gpu', 'mem', 'vram') { @($t[$k]).Count | Should -Be 1 -Because $k }
        Invoke-GameFastTick -State $state -Link $link -GpuByProcess $by -Fps @{} -FpsReader { $null } -NowMs 1765800000000 -Trend $trend
        $t = @($state.games)[0].trend
        foreach ($k in 'fps', 'cpu', 'gpu', 'mem', 'vram') { @($t[$k]).Count | Should -Be 2 -Because $k }

        Mock -ModuleName Workstation Update-GameTrend { throw 'ring broke' }
        Invoke-GameFastTick -State $state -Link $link -GpuByProcess $by -Fps @{} -FpsReader { $null } -NowMs 1765800001000 -Trend $trend
        $g = @($state.games)
        $g.Count | Should -Be 1
        $g[0].name | Should -BeExactly 'Valheim'
        $g[0].gpu | Should -Be 34.0
        $g[0].seenTs | Should -Be 1765800001000
        $g[0].ContainsKey('trend') | Should -BeFalse
        $trend.Count | Should -Be 0 -Because 'a failed update clears the rings so the next tick starts clean'

        $state2 = @{ gpu = 34.0 }
        Invoke-GameFastTick -State $state2 -Link $link -GpuByProcess $by -Fps @{} -FpsReader { $null } -NowMs 1765800002000
        @($state2.games)[0].ContainsKey('trend') | Should -BeFalse
    }
}

Describe 'T150-05 /stats keeps the arrays as arrays' {
    It 'T150-05 a full worst-case trend goes through the real route as 60 numbers and stays within 3072 bytes' {
        $t = @{}
        foreach ($k in 'fps', 'cpu', 'gpu', 'mem', 'vram') {
            $v = switch ($k) { 'fps' { 999.9 } 'cpu' { 100 } 'gpu' { 100 } default { [long]99999999999 } }
            $t[$k] = [object[]]@(1..60 | ForEach-Object { $v })
        }
        $game = @{ appId = 892970; name = 'Valheim'; startedTs = [long]1765795680000; trend = $t }
        $state = [hashtable]::Synchronized(@{ ready = $true; games = @($game) })
        $ctx = @{
            State = $state; WebRoot = $PSScriptRoot
            Identity = @{ Names = @('SRRVRR'); Addresses = @('10.0.0.5') }; Port = 8091
            BootTime = [DateTimeOffset]::new(2026, 1, 5, 11, 0, 0, [TimeSpan]::Zero)
            Clock = { [DateTimeOffset]::new(2026, 1, 5, 12, 0, 0, [TimeSpan]::Zero) }
            LogError = { param($m) }
        }
        $r = Invoke-SrrRoute -Method GET -Path '/stats' -Query @{} -Headers @{ Host = 'localhost:8091' } -Body '' -RemoteAddress '127.0.0.1' -LocalPort 8091 -Context $ctx
        $r.Status | Should -Be 200
        $doc = $r.Body | ConvertFrom-Json
        $fps = @($doc.games[0].trend.fps)
        $fps.Count | Should -Be 60
        foreach ($x in $fps) { ($x -is [string]) | Should -BeFalse; ($x -is [ValueType]) | Should -BeTrue; [double]$x | Should -Be 999.9 }
        $json = $doc.games[0].trend | ConvertTo-Json -Compress -Depth 3
        [Text.Encoding]::UTF8.GetByteCount($json) | Should -BeLessOrEqual 3072
    }
}

Describe 'T150-06 nothing about the rings is saved' {
    It 'T150-06 the history and day-store readings and the game events hold no trend' {
        $g = @{ appId = 892970; name = 'Valheim'; startedTs = [long]100; seenTs = [long]200000
                trend = @{ fps = [object[]]@(80, 81); cpu = [object[]]@(1, 2); gpu = [object[]]@(1, 2); mem = [object[]]@(1, 2); vram = [object[]]@(1, 2) } }
        $state = @{ cpu = 10.0; gpu = 20.0; memUsed = 500.0; gpuMem = 1GB; gpuShared = 1GB; games = @($g) }
        $lines = @('cpu', 'mem', 'gpu', 'rx', 'tx', 'vram', 'vramShared')
        $readings = [double[]]@(Get-HistoryReadings -State $state -TotalRam 1000 -Lines $lines)
        $j1 = ConvertTo-Json -Compress -InputObject $readings
        $ev = @(Get-GameEvents -Old $state -New @{ games = @() })
        $ev.Count | Should -BeGreaterThan 0
        $j2 = ConvertTo-Json -Compress -Depth 5 -InputObject $ev
        foreach ($j in $j1, $j2) {
            $j | Should -Not -Match 'trend'
            $j | Should -Not -Match 'fps":\['
        }
    }
}

Describe 'T150-07 the plumbing' {
    It 'T150-07 $gameArgs has Trend, the fast tick passes -Trend, and region 150 holds Update-GameTrend' {
        $root = Get-RepoRoot
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'SRRVRR.ps1'), [ref]$null, [ref]$null)
        $tables = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.HashtableAst] }, $true) | Where-Object {
            $keys = @($_.KeyValuePairs | ForEach-Object { $_.Item1.Value })
            $keys -contains 'GameLink' -and $keys -contains 'FpsReader'
        })
        $tables.Count | Should -BeGreaterThan 0
        @($tables[0].KeyValuePairs | ForEach-Object { $_.Item1.Value }) | Should -Contain 'Trend'

        $cast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'modules\Counters.psm1'), [ref]$null, [ref]$null)
        $calls = @($cast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Invoke-GameFastTick' }, $true))
        $calls.Count | Should -BeGreaterThan 0
        @($calls[0].CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName }) | Should -Contain 'Trend'

        $text = [IO.File]::ReadAllText((Join-Path $root 'modules\Workstation.psm1'))
        $m = [regex]::Match($text, '(?ms)^#region 150 The Game card''s graphs \(#150\)\r?$(.*?)^#endregion 150\r?$')
        $m.Success | Should -BeTrue
        $m.Groups[1].Value | Should -Match 'function Update-GameTrend'
    }

    It 'T150-07 the catch around Invoke-GameFastTick empties games and clears the rings, inside its own try' {
        $cast = [Management.Automation.Language.Parser]::ParseFile((Join-Path (Get-RepoRoot) 'modules\Counters.psm1'), [ref]$null, [ref]$null)
        $tries = @($cast.FindAll({ param($n)
            $n -is [Management.Automation.Language.TryStatementAst] -and
            @($n.Body.FindAll({ param($c) $c -is [Management.Automation.Language.CommandAst] -and $c.GetCommandName() -eq 'Invoke-GameFastTick' }, $true)).Count -gt 0
        }, $true) | Where-Object { $_.CatchClauses[0].Body.Extent.Text -match '\$State\.games\b' })
        $tries.Count | Should -Be 1
        $catchText = $tries[0].CatchClauses[0].Body.Extent.Text
        $catchText | Should -Match '\$State\.games\s*=\s*@\(\)'
        $catchText | Should -Match '\$Context\.Trend\.Clear\(\)'
        $inner = @($tries[0].CatchClauses[0].Body.FindAll({ param($n) $n -is [Management.Automation.Language.TryStatementAst] }, $true))
        $inner.Count | Should -BeGreaterThan 0
    }
}
