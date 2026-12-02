# tools\SRRVRR.Tools.psm1, tools\Measure-SRRVRR.ps1 and tools\New-TestBuild.ps1.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    $script:Root = Get-RepoRoot
    Import-Module (Join-Path $Root 'tools\SRRVRR.Tools.psm1') -Force
}

Describe 'T47-26 shared tool code' {
    It 'T47-26 percentiles of known lists' {
        Get-Percentile -Values (1..100) -P 50 | Should -Be 50
        Get-Percentile -Values (1..100) -P 95 | Should -Be 95
        Get-Percentile -Values @(7) -P 95 | Should -Be 7
        Get-Percentile -Values @(30, 10, 20) -P 50 | Should -Be 20
    }
    It 'T47-26 a measurement is under, equal to or over its budget' {
        Compare-Budget -Value 0.4 -Max 1 | Should -Be 'under'
        Compare-Budget -Value 1 -Max 1 | Should -Be 'equal'
        Compare-Budget -Value 1.2 -Max 1 | Should -Be 'over'
    }
    It 'T47-26 of two copies in two folders only the one in -Folder is picked' {
        $procs = @(
            [pscustomobject]@{ ProcessId = 10; CommandLine = 'powershell.exe -NoProfile -File "C:\Live\SRRVRR.ps1"' },
            [pscustomobject]@{ ProcessId = 11; CommandLine = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Test Copy\SRRVRR.ps1" -Port 8091' },
            [pscustomobject]@{ ProcessId = 12; CommandLine = 'powershell.exe -File "C:\Test Copy\SRRVRR.ps1" -Stop' },
            [pscustomobject]@{ ProcessId = 13; CommandLine = $null }
        )
        @(Find-SRRVRRProcess -Folder 'C:\Test Copy' -Processes $procs | ForEach-Object ProcessId) | Should -Be @(11)
        @(Find-SRRVRRProcess -Folder 'c:\live\' -Processes $procs | ForEach-Object ProcessId) | Should -Be @(10)
    }
}

Describe 'T47-27 Measure-SRRVRR.ps1' -Tag 'Integration' {
    BeforeAll {
        $web = Join-Path (New-TestDataPath) 'web'
        Copy-Item -Recurse (Join-Path $Root 'web') $web
        $script:Ctx = @{
            State = @{ ready = $true; cpu = 1; tickMs = 40 }; WebRoot = $web; Identity = @{ Names = @(); Addresses = @() }
            BootTime = [DateTimeOffset]::Now; Clock = { [DateTimeOffset]::Now }; LogError = { }
            Errors = (New-Object System.Collections.Generic.List[string]); Requests = (New-Object System.Collections.Generic.List[string])
        }
        $script:Server = Start-TestServer -Context $Ctx
    }
    AfterAll { Stop-TestServer $Server }

    It 'T47-27 every budget row is in the table, -Informational exits 0, and only GETs are made' {
        $out = Join-Path (New-TestDataPath) 'measure.md'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\Measure-SRRVRR.ps1') -Arguments @('-BaseUrl', "http://localhost:$($Server.Port)", '-Folder', (Join-Path $env:TEMP 'no-such-copy'), '-Seconds', '3', '-Informational', '-OutFile', $out) -TimeoutSeconds 120
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $table = [IO.File]::ReadAllText($out)
        foreach ($row in 'CPU', 'Memory', '/stats p95', '/stats size', 'Page load', 'Tick median') { $table | Should -Match ([regex]::Escape("| $row")) }
        @($Ctx.Requests | Where-Object { $_ -notmatch '^GET ' }) | Should -BeNullOrEmpty
        $Ctx.Requests.Count | Should -BeGreaterThan 10
    }
    It 'T47-27 a copy that isn''t found fails the run unless -Informational' {
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\Measure-SRRVRR.ps1') -Arguments @('-BaseUrl', "http://localhost:$($Server.Port)", '-Folder', (Join-Path $env:TEMP 'no-such-copy'), '-Seconds', '2') -TimeoutSeconds 120
        $r.ExitCode | Should -Be 1
        $r.Output | Should -Match 'no SRRVRR found'
    }
    It 'T47-27 failed requests are counted as failures, not timed as successes' {
        $port = Get-FreePort
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\Measure-SRRVRR.ps1') -Arguments @('-BaseUrl', "http://localhost:$port", '-Folder', (Join-Path $env:TEMP 'no-such-copy'), '-Seconds', '2', '-Informational') -TimeoutSeconds 120
        $r.Output | Should -Match '\| Failed requests \| [1-9]'
        $r.Output | Should -Not -Match '\| /stats p95 \| [0-9]'
    }
}

Describe 'T100-25 Measure-SRRVRR.ps1 and the /history?range=24h budget' -Tag 'Integration' {
    BeforeAll {
        Import-Module (Join-Path $Root 'modules\History.psm1') -Force
        Import-Module (Join-Path $Root 'modules\DayHistory.psm1') -Force
        $web = Join-Path (New-TestDataPath) 'web'
        Copy-Item -Recurse (Join-Path $Root 'web') $web
        $lines = [string[]]@('cpu', 'mem', 'rx')
        $t0 = [DateTimeOffset]::new(2026, 1, 5, 12, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $hist = New-HistoryStore -Lines $lines
        for ($i = 0; $i -lt 900; $i++) { foreach ($n in $lines) { $hist.Append($n, ($i % 97) + 0.5, $t0 - (899 - $i) * 1000) } }
        $day = New-DayStore -Lines $lines
        $r = New-Object double[] $lines.Count
        for ($i = 0; $i -le 300; $i++) {
            for ($c = 0; $c -lt $r.Length; $c++) { $r[$c] = (($i + $c) % 89) + 0.25 }
            $day.Offer($t0 - (300 - $i) * 10000, $r)
        }
        $script:NewCtx = @{
            State = @{ ready = $true; cpu = 1; tickMs = 40 }; WebRoot = $web; Identity = @{ Names = @(); Addresses = @() }
            BootTime = [DateTimeOffset]::Now; Clock = { [DateTimeOffset]::Now }; LogError = { }
            Errors = (New-Object System.Collections.Generic.List[string]); Requests = (New-Object System.Collections.Generic.List[string])
            History = $hist; Day = $day
        }
        $script:NewServer = Start-TestServer -Context $NewCtx
        # A build without range support: it has the 15-minute store but no Day, so /history?range= is 404.
        $script:OldCtx = @{
            State = @{ ready = $true; cpu = 1; tickMs = 40 }; WebRoot = $web; Identity = @{ Names = @(); Addresses = @() }
            BootTime = [DateTimeOffset]::Now; Clock = { [DateTimeOffset]::Now }; LogError = { }
            Errors = (New-Object System.Collections.Generic.List[string]); Requests = (New-Object System.Collections.Generic.List[string])
            History = $hist
        }
        $script:OldServer = Start-TestServer -Context $OldCtx
        # A build whose range answer fails: RangeJson throws from the Nth call on (the route answers 500). FailFrom 1: every call.
        function New-BrokenDay([int]$FailFrom, $Hist) {   # (RangeJson is the call that fails: a throwing script property would read as $null)
            $o = [pscustomobject]@{ Real = $day; Hist = $Hist; N = 0; FailFrom = $FailFrom; StepMs = $day.StepMs }
            $o | Add-Member -MemberType ScriptMethod -Name Copy -Value { $this.Real.Copy() }
            $o | Add-Member -MemberType ScriptProperty -Name NewestT -Value { $this.Real.NewestT }
            $o | Add-Member -MemberType ScriptMethod -Name RangeJson -Value { param($f, $t, $m) $this.N++; if ($this.FailFrom -gt 0 -and $this.N -ge $this.FailFrom) { throw 'broken day store' }; if ($this.FailFrom -eq 0) { [SrrHistoryStore]::ToJson($this.Hist.Copy()) } else { $this.Real.RangeJson($f, $t, $m) } }
            $o
        }
        foreach ($case in @(@{ Name = 'Broken'; From = 1 }, @{ Name = 'Flaky'; From = 6 }, @{ Name = 'OldV1'; From = 0 })) {
            $c = @{
                State = @{ ready = $true; cpu = 1; tickMs = 40 }; WebRoot = $web; Identity = @{ Names = @(); Addresses = @() }
                BootTime = [DateTimeOffset]::Now; Clock = { [DateTimeOffset]::Now }; LogError = { }
                Errors = (New-Object System.Collections.Generic.List[string]); Requests = (New-Object System.Collections.Generic.List[string])
                History = $hist; Day = (New-BrokenDay $case.From $hist)
            }
            Set-Variable -Scope Script -Name "$($case.Name)Server" -Value (Start-TestServer -Context $c)
        }
        function Get-Budgets([string]$Ms, [string]$KB) {
            $text = [IO.File]::ReadAllText((Join-Path $Root 'tools\budgets.psd1')) -replace 'HistoryRangeMsMax\s*=\s*[0-9.]+', "HistoryRangeMsMax = $Ms" -replace 'HistoryRangeKBMax\s*=\s*[0-9.]+', "HistoryRangeKBMax = $KB"
            $p = Join-Path (New-TestDataPath) 'budgets.psd1'
            [IO.File]::WriteAllText($p, $text)
            $p
        }
        function Invoke-Measure($Server, [string]$BudgetFile) {
            Invoke-InChildPowerShell -File (Join-Path $Root 'tools\Measure-SRRVRR.ps1') -Arguments @('-BaseUrl', "http://localhost:$($Server.Port)", '-Folder', (Join-Path $env:TEMP 'no-such-copy'), '-Seconds', '2', '-Informational', '-Budgets', $BudgetFile) -TimeoutSeconds 120
        }
    }
    AfterAll { Stop-TestServer $NewServer; Stop-TestServer $OldServer; Stop-TestServer $BrokenServer; Stop-TestServer $FlakyServer; Stop-TestServer $OldV1Server }

    It 'T100-25 both budget files have the two new keys' {
        foreach ($f in 'budgets.psd1', 'budgets.workstation.psd1') {
            $b = Import-PowerShellDataFile (Join-Path $Root "tools\$f")
            $b.HistoryRangeMsMax | Should -Be 50 -Because $f
            $b.HistoryRangeKBMax | Should -Be 100 -Because $f
        }
    }
    It 'T100-25 it prints the range=24h p95 and size, makes 20 or more such GETs, and is within budget at 50 ms and 100 KB' {
        $r = Invoke-Measure $NewServer (Join-Path $Root 'tools\budgets.psd1')
        $r.Output | Should -Match '\| /history\?range=24h p95 \| [0-9.]+ ms \| 50 ms \|'
        $r.Output | Should -Match '\| /history\?range=24h size \| [0-9.]+ KB \| 100 KB \|'
        $r.Output | Should -Not -Match 'OVER BUDGET'
        # The request log keeps the path only; /history is asked for nowhere else in Measure.
        @($NewCtx.Requests | Where-Object { $_ -eq 'GET /history' }).Count | Should -BeGreaterOrEqual 20
    }
    It 'T100-25 over HistoryRangeMsMax it fails with a line naming that budget' {
        $r = Invoke-Measure $NewServer (Get-Budgets '0.001' '100')
        $r.Output | Should -Match 'OVER BUDGET: HistoryRangeMsMax'
        $r.Output | Should -Not -Match 'OVER BUDGET: HistoryRangeKBMax'
    }
    It 'T100-25 over HistoryRangeKBMax it fails with a line naming that budget' {
        $r = Invoke-Measure $NewServer (Get-Budgets '50' '0.5')
        $r.Output | Should -Match 'OVER BUDGET: HistoryRangeKBMax'
        $r.Output | Should -Not -Match 'OVER BUDGET: HistoryRangeMsMax'
    }
    It 'T100-25 a build without range support prints n/a (no range support), and neither fails nor counts it as a failed request' {
        $r = Invoke-Measure $OldServer (Get-Budgets '0.001' '0.5')
        $r.Output | Should -Match '\| /history\?range=24h p95 \| n/a \(no range support\) \|'
        $r.Output | Should -Match '\| /history\?range=24h size \| n/a \(no range support\) \|'
        $r.Output | Should -Not -Match 'OVER BUDGET'
        $r.Output | Should -Match '\| Failed requests \| 0 \|'
        $r.Output | Should -Match 'no range support: HTTP 404'
    }
    It 'T100-25 a build that has range support but answers 500 is a failed request, not "no range support", and fails the run' {
        $r = Invoke-Measure $BrokenServer (Join-Path $Root 'tools\budgets.psd1')
        $r.Output | Should -Not -Match 'no range support'
        $r.Output | Should -Match '\| /history\?range=24h p95 \| n/a \(request failed\) \|'
        $r.Output | Should -Match '\| Failed requests \| [1-9]'
        $r.Output | Should -Match '\| Failed requests \| [1-9][^|]*\| 0 \| - \| over \|'
        # Without -Informational the failed request alone fails the run, as it does for the other endpoints.
        $run = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\Measure-SRRVRR.ps1') -Arguments @('-BaseUrl', "http://localhost:$($BrokenServer.Port)", '-Folder', (Join-Path $env:TEMP 'no-such-copy'), '-Seconds', '2') -TimeoutSeconds 120
        $run.ExitCode | Should -Be 1
    }
    It 'T100-25 one failed answer among the 20 is also a failed request, not "no range support"' {
        $r = Invoke-Measure $FlakyServer (Join-Path $Root 'tools\budgets.psd1')
        $r.Output | Should -Not -Match 'no range support'
        $r.Output | Should -Match '\| /history\?range=24h p95 \| n/a \(request failed\) \|'
        $r.Output | Should -Match '\| Failed requests \| [1-9]'
    }
    It 'T100-25 a 200 with a version 1 body says why it is not measured, and is not a failure' {
        $v1 = Invoke-Measure $OldV1Server (Join-Path $Root 'tools\budgets.psd1')
        $v1.Output | Should -Match 'no range support: version 1 body'
        $v1.Output | Should -Match '\| /history\?range=24h p95 \| n/a \(no range support\) \|'
        $v1.Output | Should -Match '\| Failed requests \| 0 \|'
    }
}

Describe 'T47-35 Invoke-UatChecks.ps1' -Tag 'Integration' {
    BeforeAll {
        $web = Join-Path (New-TestDataPath) 'web'
        Copy-Item -Recurse (Join-Path $Root 'web') $web
        # tickMs alternates 40 and 70: one reading can be over the budget, the median (40-70 ... ) decides.
        $script:Ctx = @{
            State = @{ ready = $true; tickMs = 40 }; WebRoot = $web; Identity = @{ Names = @(); Addresses = @() }
            BootTime = [DateTimeOffset]::Now; Clock = { [DateTimeOffset]::Now }; LogError = { }
            Errors = (New-Object System.Collections.Generic.List[string])
        }
        $script:Server = Start-TestServer -Context $Ctx
    }
    AfterAll { Stop-TestServer $Server }
    It 'T47-35 the tick check uses the median of several readings, not one' {
        $flip = [powershell]::Create().AddScript({ param($s) while ($true) { $s.tickMs = 70; Start-Sleep -Milliseconds 150; $s.tickMs = 40; Start-Sleep -Milliseconds 450 } }).AddArgument($Ctx.State)
        $h = $flip.BeginInvoke()
        try {
            $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\Invoke-UatChecks.ps1') -Arguments @('-Story', '47', '-BaseUrl', "http://localhost:$($Server.Port)") -TimeoutSeconds 60
            $r.Output | Should -Match 'PASS 2 tickMs median'
        } finally { $flip.Stop(); $flip.Dispose() }
    }
}

Describe 'New-TestBuild.ps1 refusals' -Tag 'Integration' {
    It 'T48-49 refuses a destination inside the live folder and a non-empty folder without -Force' {
        $base = New-TestDataPath
        $live = Join-Path $base 'live'; New-Item -ItemType Directory $live | Out-Null
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', (Join-Path $live 'test'), '-LiveFolder', $live)
        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Match 'inside the live'
        $busy = Join-Path $base 'busy'; New-Item -ItemType Directory $busy | Out-Null; Set-Content (Join-Path $busy 'x.txt') 'x'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $busy)
        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Match 'not empty'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $busy, '-Force')
        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Match 'TESTBUILD\.txt'
        Remove-TestDataPath $base
    }
    It 'T48-50 builds only runtime files, writes TESTBUILD.txt and a test config, never the live config' {
        $dest = Join-Path (New-TestDataPath) 'copy'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $dest, '-Port', '8093')
        $r.ExitCode | Should -Be 0 -Because $r.Output
        Test-Path (Join-Path $dest 'SRRVRR.ps1') | Should -BeTrue
        Test-Path (Join-Path $dest 'modules\Counters.psm1') | Should -BeTrue
        Test-Path (Join-Path $dest 'web\index.html') | Should -BeTrue
        Test-Path (Join-Path $dest 'tests') | Should -BeFalse
        [IO.File]::ReadAllText((Join-Path $dest 'TESTBUILD.txt')) | Should -Match 'commit [0-9a-f]{40}'
        (Import-PowerShellDataFile (Join-Path $dest 'SRRVRR.config.psd1')).Port | Should -Be 8093
    }
    It 'T62-05 writes VERSION as test-REF+COMMIT7, one ASCII line with no BOM' {
        $dest = Join-Path (New-TestDataPath) 'copy'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $dest, '-Port', '8093')
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $bytes = [IO.File]::ReadAllBytes((Join-Path $dest 'VERSION'))
        @($bytes | Where-Object { $_ -lt 0x20 -or $_ -gt 0x7E }) | Should -BeNullOrEmpty   # ASCII, no BOM, no line break
        $text = [Text.Encoding]::ASCII.GetString($bytes)
        $text | Should -Match '^test-HEAD\+[0-9a-f]{7}$'
        $commit = [IO.File]::ReadAllText((Join-Path $dest 'TESTBUILD.txt')) -replace '(?s).*commit ([0-9a-f]{40}).*', '$1'
        $text | Should -Be ('test-HEAD+' + $commit.Substring(0, 7))
    }
    It 'T62-05 keeps letters, digits, dot, underscore, slash and hyphen in the ref and replaces the rest with a hyphen' {
        Get-TestBuildVersion -Ref 'feature/x' -Commit 'abcdef0123456789' | Should -Be 'test-feature/x+abcdef0'
        Get-TestBuildVersion -Ref 'my branch' -Commit 'abcdef0123456789' | Should -Be 'test-my-branch+abcdef0'
        Get-TestBuildVersion -Ref 'a"b''c' -Commit 'abcdef0123456789' | Should -Be 'test-a-b-c+abcdef0'
        Get-TestBuildVersion -Ref 'v1.2_3-x' -Commit '0123456789abcdef' | Should -Be 'test-v1.2_3-x+0123456'
        Get-TestBuildVersion -Ref "caf$([char]0xE9)" -Commit '0123456789abcdef' | Should -Be 'test-caf-+0123456'
    }
}
