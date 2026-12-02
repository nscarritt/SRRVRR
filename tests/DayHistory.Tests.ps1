# modules\DayHistory.psm1: the 24-hour store, its hourly files and the history line set (#100, test plan 6.14).
# Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\DayHistory.psm1') -Force
    $script:NaN = [double]::NaN
    function ConvertTo-Sample([long]$T, [double[]]$Values) {
        $s = New-Object SrrDaySample
        $s.T = $T; $s.Values = $Values
        , $s
    }
    # One line of a parsed reply (or any list of numbers) as text: "3,9,null". NaN shows as null too.
    function Format-Line($Values) {
        (@($Values) | ForEach-Object {
            if ($null -eq $_ -or ($_ -is [double] -and [double]::IsNaN($_))) { 'null' }
            else { ([double]$_).ToString([Globalization.CultureInfo]::InvariantCulture) }
        }) -join ','
    }
}

Describe 'T100-01 the history line set' {
    It 'T100-01 Get-HistoryLineSet for <case> is exactly <expected>' -ForEach @(
        @{ case = 'a Server with Plex, Valheim, a GPU and nvidia-smi'
           plan = @{ Workstation = $false }; services = @('Plex', 'Valheim'); gpu = $true; smi = $true; prefix = 'clocks_event_reasons'
           expected = 'cpu, mem, gpu, gpuTemp, rx, tx, plexStreams, plexTranscodes, valheimPlayers' }
        @{ case = 'a Server with no services and no nvidia-smi'
           plan = @{ Workstation = $false }; services = @(); gpu = $true; smi = $false; prefix = 'none'
           expected = 'cpu, mem, gpu, rx, tx' }
        @{ case = 'a Workstation with prefix clocks_event_reasons'
           plan = @{ Workstation = $true }; services = @(); gpu = $true; smi = $true; prefix = 'clocks_event_reasons'
           expected = 'cpu, mem, gpu, gpuTemp, rx, tx, vram, vramShared, gpuPower' }
        @{ case = 'a Workstation with prefix none'
           plan = @{ Workstation = $true }; services = @(); gpu = $true; smi = $true; prefix = 'none'
           expected = 'cpu, mem, gpu, gpuTemp, rx, tx, vram, vramShared' }
        @{ case = 'a Workstation with no GPU'
           plan = @{ Workstation = $true }; services = @(); gpu = $false; smi = $true; prefix = 'clocks_event_reasons'
           expected = 'cpu, mem, gpu, rx, tx, vram, vramShared' }
        @{ case = 'a Server with Plex only'
           plan = @{ Workstation = $false }; services = @('Plex'); gpu = $true; smi = $true; prefix = 'none'
           expected = 'cpu, mem, gpu, gpuTemp, rx, tx, plexStreams, plexTranscodes' }
        @{ case = 'a Server with Valheim only'
           plan = @{ Workstation = $false }; services = @('Valheim'); gpu = $false; smi = $false; prefix = 'none'
           expected = 'cpu, mem, gpu, rx, tx, valheimPlayers' }
        @{ case = 'a Server with no GPU but nvidia-smi (no gpuTemp)'
           plan = @{ Workstation = $false }; services = @(); gpu = $false; smi = $true; prefix = 'none'
           expected = 'cpu, mem, gpu, rx, tx' }
        @{ case = 'a Server with a GPU but no nvidia-smi (no gpuTemp)'
           plan = @{ Workstation = $false }; services = @('Plex'); gpu = $true; smi = $false; prefix = 'none'
           expected = 'cpu, mem, gpu, rx, tx, plexStreams, plexTranscodes' }
        @{ case = 'a Workstation given Plex and Valheim in Services (ignored)'
           plan = @{ Workstation = $true }; services = @('Plex', 'Valheim'); gpu = $true; smi = $true; prefix = 'clocks_event_reasons'
           expected = 'cpu, mem, gpu, gpuTemp, rx, tx, vram, vramShared, gpuPower' }
        @{ case = 'a Workstation with a GPU but no nvidia-smi, whatever the prefix'
           plan = @{ Workstation = $true }; services = @(); gpu = $true; smi = $false; prefix = 'clocks_event_reasons'
           expected = 'cpu, mem, gpu, rx, tx, vram, vramShared' }
    ) {
        $lines = @(Get-HistoryLineSet -Plan $plan -Services $services -Gpu $gpu -Smi $smi -SmiPrefix $prefix)
        ($lines -join ', ') | Should -BeExactly $expected
        foreach ($l in $lines) { $l | Should -BeOfType [string] }
    }
}

# The 24-hour store (#100, plan "The 24-hour store"). The clock is a plain [long] of milliseconds passed to Offer.
Describe 'T100-03 to T100-10 the 24-hour store' {
    BeforeAll {
        $script:T0Ms = [DateTimeOffset]::new(2026, 1, 5, 12, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        function Get-Range($Store, [long]$From, [long]$To, [int]$MaxPoints = 900) {
            $Store.RangeJson($From, $To, $MaxPoints) | ConvertFrom-Json
        }
        # Every value in a copy, whatever its layout.
        function Get-CopyValue($Copy) { foreach ($row in @($Copy.Values)) { foreach ($v in $row) { $v } } }
    }

    Context 'T100-03 the 10-second window' {
        It 'T100-03 one sample at the window start with each column''s highest reading, NaN for a column with none, and nothing visible until the window closes' {
            $s = New-DayStore -Lines @('cpu', 'mem') -Slots 5
            $cpu = @(5, 9, 3, $NaN, 3, 5, $NaN, 3, 5, 3)
            for ($i = 0; $i -lt 10; $i++) { $s.Offer($T0Ms + $i * 1000, [double[]]@($cpu[$i], $NaN)) }

            $c = $s.Copy()
            $c.NewestT | Should -Be 0
            @(Get-CopyValue $c | Where-Object { -not [double]::IsNaN($_) }).Count | Should -Be 0
            @($c.T | Where-Object { $_ -ge $T0Ms }).Count | Should -Be 0
            $s.Pending.Count | Should -Be 0
            $o = Get-Range $s ($T0Ms - 100000) ($T0Ms + 100000)
            @($o.lines.cpu).Count | Should -Be 0

            $s.Offer($T0Ms + 10000, [double[]]@(50, 50))   # a later window: closes the first, opens one never shown
            $p = @($s.Pending.ToArray())
            $p.Count | Should -Be 1
            $p[0].T | Should -Be $T0Ms
            $p[0].Values.Count | Should -Be 2
            $p[0].Values[0] | Should -Be 9
            [double]::IsNaN($p[0].Values[1]) | Should -BeTrue
            $s.Copy().NewestT | Should -Be $T0Ms
            $o = Get-Range $s ($T0Ms - 100000) ($T0Ms + 100000)
            $o.fromMs | Should -Be ($T0Ms - 40000)
            $o.toMs | Should -Be ($T0Ms + 10000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,null,9'
            Format-Line $o.lines.mem | Should -Be 'null,null,null,null,null'
        }
    }

    Context 'T100-04 the clock stepping back and jumping forward' {
        It 'T100-04 the window open at the step is dropped, no sample repeats a stored T, Pending is strictly increasing, and a jump leaves NaN slots' {
            $s = New-DayStore -Lines @('cpu') -Slots 20
            for ($i = 0; $i -le 25; $i++) { $s.Offer($T0Ms + $i * 1000, [double[]]@(100 + $i)) }
            for ($i = 5; $i -le 40; $i++) { $s.Offer($T0Ms + $i * 1000, [double[]]@($i)) }   # the clock stepped back to t0+5 s
            $s.Offer($T0Ms + 120000, [double[]]@(120))                                     # then jumped to t0+120 s
            $s.Offer($T0Ms + 130000, [double[]]@(1))

            $p = @($s.Pending.ToArray())
            (@($p | ForEach-Object { $_.T - $T0Ms }) -join ',') | Should -Be '0,10000,20000,30000,40000,120000'
            for ($i = 1; $i -lt $p.Count; $i++) { $p[$i].T | Should -BeGreaterThan $p[$i - 1].T }
            Format-Line @($p | ForEach-Object { $_.Values[0] }) | Should -Be '109,119,29,39,40,120'
            $s.Copy().NewestT | Should -Be ($T0Ms + 120000)
            $o = Get-Range $s $T0Ms ($T0Ms + 130000)
            Format-Line $o.lines.cpu | Should -Be '109,119,29,39,40,null,null,null,null,null,null,null,120'
        }
        It 'T100-04 a live window older than the ring is still enqueued on Pending and counts as the last live T, but is not written to the ring (lead ruling 14)' {
            $s = New-DayStore -Lines @('cpu') -Slots 5
            $s.Merge((ConvertTo-Sample ($T0Ms + 100000) @(77)), ($T0Ms + 600000)) | Should -BeExactly $true   # the ring now starts at t0+60 s
            $s.Offer($T0Ms, [double[]]@(3))
            $s.Offer($T0Ms + 10000, [double[]]@(4))      # closes t0: older than the ring
            $s.Offer($T0Ms + 20000, [double[]]@(5))      # closes t0+10 s: older than the ring
            $s.Offer($T0Ms + 5000, [double[]]@(6))       # the clock steps back: drops t0+20, opens t0
            $s.Offer($T0Ms + 10000, [double[]]@(7))      # closes t0 again: not after the last live T, refused
            (@($s.Pending.ToArray() | ForEach-Object { $_.T - $T0Ms }) -join ',') | Should -Be '0,10000'
            Format-Line @($s.Pending.ToArray() | ForEach-Object { $_.Values[0] }) | Should -Be '3,4'
            $s.Copy().NewestT | Should -Be ($T0Ms + 100000)
            Format-Line (Get-Range $s 0 ($T0Ms + 1000000)).lines.cpu | Should -Be 'null,null,null,null,77'
            $s.Merge((ConvertTo-Sample ($T0Ms + 110000) @(1)), ($T0Ms + 600000)) | Should -BeExactly $false   # a live sample is stored
        }
    }

    Context 'T100-05 the ring' {
        It 'T100-05 a store of 5 slots after 7 windows holds the last 5, oldest first, with the 7th''s T as NewestT' {
            $s = New-DayStore -Lines @('cpu') -Slots 5
            for ($i = 0; $i -le 7; $i++) { $s.Offer($T0Ms + $i * 10000, [double[]]@($i + 1)) }   # the 8th opens a window
            $c = $s.Copy()
            $c.NewestT | Should -Be ($T0Ms + 60000)
            $c.StepMs | Should -Be 10000
            (@($c.Columns) -join ',') | Should -Be 'cpu'
            (@($c.T | ForEach-Object { $_ - $T0Ms }) -join ',') | Should -Be '20000,30000,40000,50000,60000'
            Format-Line @(Get-CopyValue $c) | Should -Be '3,4,5,6,7'
            $o = Get-Range $s 0 ($T0Ms + 1000000)
            $o.fromMs | Should -Be ($T0Ms + 20000)
            $o.toMs | Should -Be ($T0Ms + 70000)
            Format-Line $o.lines.cpu | Should -Be '3,4,5,6,7'
        }
        It 'T100-05 the default New-DayStore has 8,640 slots of 10,000 ms and the given lines as its columns' {
            $d = New-DayStore -Lines @('cpu', 'mem', 'rx')
            $d.GetType().FullName | Should -Be 'SrrDayStore'
            $d.Slots | Should -Be 8640
            $d.StepMs | Should -Be 10000
            (@($d.Columns) -join ',') | Should -Be 'cpu,mem,rx'
            $d.Copy().NewestT | Should -Be 0
        }
        It 'T100-05 a fresh store has Loading true (lead ruling 11)' {
            (New-DayStore -Lines @('cpu')).Loading | Should -BeExactly $true
            (New-DayStore -Lines @('cpu', 'mem') -Slots 5).Loading | Should -BeExactly $true
        }
        It 'T100-05 the constructor and Offer refuse bad input: slots or step 0 or less, no columns, a repeated name, a wrong-length readings array' {
            { New-Object SrrDayStore -ArgumentList ([string[]]@('cpu')), 0, 10000 } | Should -Throw
            { New-Object SrrDayStore -ArgumentList ([string[]]@('cpu')), 5, 0 } | Should -Throw
            { New-Object SrrDayStore -ArgumentList ([string[]]@()), 5, 10000 } | Should -Throw
            { New-Object SrrDayStore -ArgumentList ([string[]]@('cpu', 'cpu')), 5, 10000 } | Should -Throw
            { New-DayStore -Lines @('cpu') -Slots -1 } | Should -Throw
            $s = New-DayStore -Lines @('cpu', 'mem') -Slots 5
            { $s.Offer($T0Ms, [double[]]@(1)) } | Should -Throw
            { $s.Offer($T0Ms, [double[]]@(1, 2, 3)) } | Should -Throw
            { $s.Offer($T0Ms, $null) } | Should -Throw
            $s.Offer($T0Ms, [double[]]@(1, 2))
            $s.Pending.Count | Should -Be 0
            (Get-Command New-DayStore).Parameters['Lines'].Attributes.Where({ $_ -is [System.Management.Automation.ParameterAttribute] }).Mandatory | Should -BeTrue
        }
    }

    Context 'T100-06 merging loaded samples' {
        It 'T100-06 Merge writes an older missing slot, keeps a live sample, ignores a T older than the ring, after NewestT, after now or off a step' {
            $s = New-DayStore -Lines @('cpu', 'mem') -Slots 10
            foreach ($sec in 0, 10, 30, 40, 50) { $s.Offer($T0Ms + $sec * 1000, [double[]]@(($sec / 10 + 1), ($sec / 10 + 11))) }
            $s.Copy().NewestT | Should -Be ($T0Ms + 40000)   # stored: t0, t0+10, t0+30, t0+40; t0+20 is missing
            $now = $T0Ms + 60000
            $r = [ordered]@{}
            # Each refusal is down to one rule only: the slot it would land on (mod 10 slots) is missing.
            $r['after now'] = $s.Merge((ConvertTo-Sample ($T0Ms + 20000) @(77, 77)), ($T0Ms + 15000))
            $r['older than the ring'] = $s.Merge((ConvertTo-Sample ($T0Ms - 80000) @(99, 99)), $now)   # t0+20's slot
            $r['after NewestT'] = $s.Merge((ConvertTo-Sample ($T0Ms + 50000) @(99, 99)), $now)        # t0-50's slot
            $r['off a step'] = $s.Merge((ConvertTo-Sample ($T0Ms - 15000) @(99, 99)), $now)
            $r['an older missing slot'] = $s.Merge((ConvertTo-Sample ($T0Ms + 20000) @(42, 43)), $now)
            $r['a slot holding a live sample'] = $s.Merge((ConvertTo-Sample ($T0Ms + 10000) @(99, 99)), $now)
            foreach ($k in $r.Keys) { $r[$k] | Should -BeOfType [bool] -Because $k }
            (@($r.Keys | ForEach-Object { "${_}=$($r[$_])" }) -join '; ') |
                Should -Be 'after now=False; older than the ring=False; after NewestT=False; off a step=False; an older missing slot=True; a slot holding a live sample=False'
            $s.Copy().NewestT | Should -Be ($T0Ms + 40000)
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            $o.fromMs | Should -Be ($T0Ms - 50000)
            $o.toMs | Should -Be ($T0Ms + 50000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,null,null,1,2,42,4,5'
            Format-Line $o.lines.mem | Should -Be 'null,null,null,null,null,11,12,43,14,15'
        }
        It 'T100-06 an empty store takes a merged sample and sets NewestT' {
            $s = New-DayStore -Lines @('cpu', 'mem') -Slots 10
            $s.Merge((ConvertTo-Sample $T0Ms @(7, 8)), ($T0Ms + 60000)) | Should -BeExactly $true
            $s.Copy().NewestT | Should -Be $T0Ms
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,null,null,null,null,null,null,7'
            Format-Line $o.lines.mem | Should -Be 'null,null,null,null,null,null,null,null,null,8'
        }
        It 'T100-06 an oldest-first merge into an empty store keeps every sample, with NewestT the last (lead ruling 9)' {
            $s = New-DayStore -Lines @('cpu', 'mem') -Slots 10
            $now = $T0Ms + 600000
            $r = foreach ($sec in 0, 10, 40, 50) { $s.Merge((ConvertTo-Sample ($T0Ms + $sec * 1000) @(($sec + 1), ($sec + 2))), $now) }
            (@($r) -join ',') | Should -Be 'True,True,True,True'
            $s.Copy().NewestT | Should -Be ($T0Ms + 50000)
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            $o.fromMs | Should -Be ($T0Ms - 40000)
            $o.toMs | Should -Be ($T0Ms + 60000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,null,1,11,null,null,41,51'   # t0+20 and t0+30 skipped: NaN
            Format-Line $o.lines.mem | Should -Be 'null,null,null,null,2,12,null,null,42,52'
        }
        It 'T100-06 after an oldest-first merge, a live Offer is stored normally, and then Merge needs T <= NewestT (lead rulings 9 and 11)' {
            $s = New-DayStore -Lines @('cpu') -Slots 10
            $now = $T0Ms + 600000
            foreach ($sec in 0, 10, 40, 50) { $s.Merge((ConvertTo-Sample ($T0Ms + $sec * 1000) @($sec + 1)), $now) | Should -BeExactly $true }
            $s.Offer($T0Ms + 60000, [double[]]@(7))
            $s.Offer($T0Ms + 65000, [double[]]@(8))
            $s.Offer($T0Ms + 70000, [double[]]@(100))   # closes the live t0+60 window
            $s.Copy().NewestT | Should -Be ($T0Ms + 60000)
            @($s.Pending.ToArray() | Where-Object { $_.T -eq $T0Ms + 60000 }).Count | Should -Be 1
            $s.Merge((ConvertTo-Sample ($T0Ms + 80000) @(99)), $now) | Should -BeExactly $false   # after NewestT, now that a live one is stored
            $s.Merge((ConvertTo-Sample ($T0Ms + 20000) @(21)), $now) | Should -BeExactly $true    # an older missing slot still merges
            $s.Copy().NewestT | Should -Be ($T0Ms + 60000)
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            $o.fromMs | Should -Be ($T0Ms - 30000)
            $o.toMs | Should -Be ($T0Ms + 70000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,1,11,21,null,41,51,8'
        }
        It 'T100-06 Offer''s "after the last stored T" rule counts only live samples: a live window older than the merged ones is stored, and one not after the last live one is not (lead ruling 11)' {
            $s = New-DayStore -Lines @('cpu') -Slots 10
            $now = $T0Ms + 600000
            foreach ($sec in 0, 10, 40, 50) { $s.Merge((ConvertTo-Sample ($T0Ms + $sec * 1000) @($sec + 1)), $now) | Should -BeExactly $true }
            $s.Offer($T0Ms + 20000, [double[]]@(7))
            $s.Offer($T0Ms + 30000, [double[]]@(100))   # closes the live t0+20 window: stored, though merged t0+50 is newer
            $s.Offer($T0Ms + 15000, [double[]]@(66))    # the clock stepped back: t0+30 is dropped, t0+10 opens
            $s.Offer($T0Ms + 20000, [double[]]@(5))     # closes t0+10: not after the last live T (t0+20), refused
            $s.Offer($T0Ms + 30000, [double[]]@(100))   # closes t0+20 again: refused
            (@($s.Pending.ToArray() | ForEach-Object { $_.T - $T0Ms }) -join ',') | Should -Be '20000'
            $s.Copy().NewestT | Should -Be ($T0Ms + 50000)
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,null,1,11,7,null,41,51'
        }
        It 'T100-06 Merge writes the ring''s oldest slot (T = NewestT + StepMs - Slots * StepMs) and ignores the step before it (lead ruling 10)' {
            $s = New-DayStore -Lines @('cpu') -Slots 10
            foreach ($sec in 0, 10, 20, 30, 40, 50) { $s.Offer($T0Ms + $sec * 1000, [double[]]@($sec / 10 + 1)) }
            $s.Copy().NewestT | Should -Be ($T0Ms + 40000)   # the oldest slot is t0+40+10-100 s = t0-50 s
            $now = $T0Ms + 60000
            $s.Merge((ConvertTo-Sample ($T0Ms - 60000) @(98)), $now) | Should -BeExactly $false
            $s.Merge((ConvertTo-Sample ($T0Ms - 50000) @(99)), $now) | Should -BeExactly $true
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            $o.fromMs | Should -Be ($T0Ms - 50000)
            Format-Line $o.lines.cpu | Should -Be '99,null,null,null,null,1,2,3,4,5'
        }
        It 'T100-06 a live sample overwrites a merged value in its slot: a live sample always wins (lead ruling 12)' {
            $s = New-DayStore -Lines @('cpu', 'mem') -Slots 10
            $now = $T0Ms + 600000
            $s.Merge((ConvertTo-Sample $T0Ms @(77, 78)), $now) | Should -BeExactly $true
            $s.Offer($T0Ms + 2000, [double[]]@(4, $NaN))
            $s.Offer($T0Ms + 7000, [double[]]@(6, $NaN))
            $s.Offer($T0Ms + 10000, [double[]]@(100, 100))   # closes the live t0 window, the first live sample
            $s.Copy().NewestT | Should -Be $T0Ms
            $s.Pending.Count | Should -Be 1                    # Merge never enqueues: only the live sample is there
            $o = Get-Range $s ($T0Ms - 200000) ($T0Ms + 200000)
            Format-Line $o.lines.cpu | Should -Be 'null,null,null,null,null,null,null,null,null,6'
            Format-Line $o.lines.mem | Should -Be 'null,null,null,null,null,null,null,null,null,null'   # the live NaN replaced the merged 78
        }
    }

    Context 'T100-07 offers and copies from two runspaces' -Tag 'Integration' {
        It 'T100-07 100,000 offers in one runspace while another copies and asks for ranges: no exception, every copy in time order' {
            $s = New-DayStore -Lines @('cpu')
            $ps = [PowerShell]::Create()
            [void]$ps.AddScript({
                param($s, $t)
                for ($i = 0; $i -lt 100000; $i++) { $s.Offer($t + [long]$i * 1000, [double[]]@($i % 100)) }
            }).AddArgument($s).AddArgument($T0Ms)
            $copies = 0; $bad = 0
            try {
                $h = $ps.BeginInvoke()
                $sw = [Diagnostics.Stopwatch]::StartNew()
                do {
                    $c = $s.Copy()
                    $t = [long[]]@($c.T)
                    $v = [double[]]@($c.Values[0])
                    $copies++
                    for ($i = 0; $i -lt $t.Length; $i++) {
                        if ($i -gt 0 -and $t[$i] -le $t[$i - 1]) { $bad++; break }
                        if (-not [double]::IsNaN($v[$i])) {
                            # the offers are i % 100 once a second, so window m (10 offers) peaks at (10 m % 100) + 9
                            $m = ($t[$i] - $T0Ms) / 10000
                            if ($m -lt 0 -or $m -ne [math]::Floor($m) -or $v[$i] -ne (($m * 10) % 100) + 9) { $bad++; break }
                        }
                    }
                    $o = $s.RangeJson(0, $T0Ms + 200000000, 900) | ConvertFrom-Json
                    if ($o.version -ne 2 -or @($o.lines.cpu).Count -gt 900) { $bad++ }
                } while (-not $h.IsCompleted -and $sw.Elapsed.TotalSeconds -lt 120)
                $h.IsCompleted | Should -BeTrue -Because 'the offers finish well inside the 120 s bound'
                $ps.EndInvoke($h)
                $ps.HadErrors | Should -BeFalse
            } finally { $ps.Stop(); $ps.Dispose() }
            $copies | Should -BeGreaterThan 0
            $bad | Should -Be 0
            $s.Copy().NewestT | Should -Be ($T0Ms + 99980000)   # the last window (t0+99,990 s) is still open
            $s.Pending.Count | Should -Be 9999
        }
    }

    Context 'T100-08 range buckets' {
        BeforeAll {
            # A full default store. The oldest sample is t0+10 s, so the end is off the 30 s and 100 s grids.
            $script:First = $T0Ms + 10000
            $script:End = $First + 86400000                   # NewestT + StepMs
            $script:B = $T0Ms + 86400000 - 3600000            # on the 30 s and 100 s grids: samples 3, 9 and NaN
            $script:E = $B + 1200000                          # ten NaN samples: an empty bucket at 30 s and at 100 s
            $script:Cpu = New-Object 'double[]' 8640
            $script:Mem = New-Object 'double[]' 8640
            $script:Day = New-DayStore -Lines @('cpu', 'mem')
            for ($n = 0; $n -lt 8640; $n++) {
                $t = $First + [long]$n * 10000
                $Cpu[$n] = if ($t -eq $B) { 3 } elseif ($t -eq $B + 10000) { 9 } elseif ($t -eq $B + 20000) { $NaN }
                           elseif ($t -ge $E -and $t -lt $E + 100000) { $NaN } else { $n % 7 }
                $Mem[$n] = $n % 5
                $Day.Offer($t, [double[]]@($Cpu[$n], $Mem[$n]))
            }
            $Day.Offer($End, [double[]]@(1000, 1000))   # opens the next window, which is never shown
            # The expected line: each bucket's highest sample with T in [b, b + bucket) and in [from, to), else null.
            function Get-ExpectedLine([double[]]$Values, [long]$From, [long]$To, [long]$FromMs, [long]$Bucket, [long]$Count) {
                $out = New-Object 'object[]' $Count
                for ($n = 0; $n -lt $Values.Length; $n++) {
                    $t = $script:First + [long]$n * 10000
                    $v = $Values[$n]
                    if ($t -lt $From -or $t -ge $To -or [double]::IsNaN($v)) { continue }
                    $i = [long][math]::Floor(($t - $FromMs) / $Bucket)
                    if ($null -eq $out[$i] -or $v -gt $out[$i]) { $out[$i] = $v }
                }
                Format-Line $out
            }
        }
        It 'T100-08 <name>: bucketMs <bucket>, at most <most> points, fromMs on the grid, toMs the end of the last bucket, each bucket its peak' -ForEach @(
            @{ name = '24 h'; back = 86400000; toBack = 0; max = 900; bucket = 100000; most = 865 }
            @{ name = '6 h'; back = 21600000; toBack = 0; max = 900; bucket = 30000; most = 900 }
            @{ name = '1 h'; back = 3600000; toBack = 0; max = 900; bucket = 10000; most = 900 }
            @{ name = 'a 9-minute window'; back = 3730000; toBack = 3190000; max = 900; bucket = 10000; most = 900 }
            # The smallest k: 360 steps fit 360 points exactly; with 359 the bucket doubles.
            @{ name = '1 h with maxPoints 360'; back = 3600000; toBack = 0; max = 360; bucket = 10000; most = 360 }
            @{ name = '1 h with maxPoints 359'; back = 3600000; toBack = 0; max = 359; bucket = 20000; most = 359 }
        ) {
            $from = $End - $back; $to = $End - $toBack
            $o = $Day.RangeJson($from, $to, $max) | ConvertFrom-Json
            $o.version | Should -Be 2
            $o.stepMs | Should -Be 10000
            $o.bucketMs | Should -Be $bucket
            ($o.fromMs % $bucket) | Should -Be 0
            $fromMs = [long]([math]::Floor($from / $bucket) * $bucket)
            $toMs = [long]([math]::Ceiling($to / $bucket) * $bucket)
            $o.fromMs | Should -Be $fromMs
            $o.toMs | Should -Be $toMs
            $count = ($toMs - $fromMs) / $bucket
            $count | Should -BeLessOrEqual $most
            (@($o.lines.PSObject.Properties.Name) -join ',') | Should -Be 'cpu,mem'
            @($o.lines.cpu).Count | Should -Be $count
            @($o.lines.mem).Count | Should -Be $count
            Format-Line $o.lines.cpu | Should -Be (Get-ExpectedLine $Cpu $from $to $fromMs $bucket $count)
            Format-Line $o.lines.mem | Should -Be (Get-ExpectedLine $Mem $from $to $fromMs $bucket $count)
        }
        It 'T100-08 a bucket holding samples 3, 9 and NaN gives 9; a bucket with no samples gives null (<name>)' -ForEach @(
            @{ name = '6 h'; back = 21600000; bucket = 30000 }
            @{ name = '24 h'; back = 86400000; bucket = 100000 }
        ) {
            $o = Get-Range $Day ($End - $back) $End 900
            $o.bucketMs | Should -Be $bucket
            $cpu = @($o.lines.cpu)
            $cpu[($B - $o.fromMs) / $bucket] | Should -Be 9
            $null -eq $cpu[($E - $o.fromMs) / $bucket] | Should -BeTrue
        }
    }

    Context 'T100-09 empty replies, loading and number format' {
        BeforeAll {
            $script:Small = New-DayStore -Lines @('cpu', 'mem') -Slots 5
            $cpuV = @(12.25, -0.04, 1234.56, 7, $NaN)
            $memV = @(0, $NaN, -2.25, 3.14159, 100)
            for ($i = 0; $i -lt 5; $i++) { $Small.Offer($T0Ms + $i * 10000, [double[]]@($cpuV[$i], $memV[$i])) }
            $Small.Offer($T0Ms + 50000, [double[]]@(1, 1))   # stored t0 to t0+40 s; the end is t0+50 s
        }
        It 'T100-09 <name>: empty arrays with every column present, bucketMs 10000, fromMs = toMs = t0 + <at> ms' -ForEach @(
            @{ name = 'a window before the store'; from = -100000; to = -50000; at = 0 }
            @{ name = 'a window after the store'; from = 100000; to = 200000; at = 100000 }
            @{ name = 'to == from'; from = 20000; to = 20000; at = 20000 }
        ) {
            $json = $Small.RangeJson($T0Ms + $from, $T0Ms + $to, 900)
            $json | Should -Match '"lines":\{"cpu":\[\],"mem":\[\]\}'
            $o = $json | ConvertFrom-Json
            $o.version | Should -Be 2
            $o.stepMs | Should -Be 10000
            $o.bucketMs | Should -Be 10000
            $o.fromMs | Should -Be ($T0Ms + $at)
            $o.toMs | Should -Be ($T0Ms + $at)
            (@($o.lines.PSObject.Properties.Name) -join ',') | Should -Be 'cpu,mem'
            @($o.lines.cpu).Count | Should -Be 0
            @($o.lines.mem).Count | Should -Be 0
        }
        It 'T100-09 Loading true gives "loading":true, and false gives "loading":false' {
            try {
                $Small.Loading = $true
                $json = $Small.RangeJson($T0Ms, $T0Ms + 50000, 900)
                $json | Should -Match '"loading":true'
                ($json | ConvertFrom-Json).loading | Should -BeExactly $true
                $Small.Loading = $false
                $json = $Small.RangeJson($T0Ms, $T0Ms + 50000, 900)
                $json | Should -Match '"loading":false'
                ($json | ConvertFrom-Json).loading | Should -BeExactly $false
            } finally { $Small.Loading = $false }
        }
        It 'T100-09 under de-DE: rounded to 1 decimal away from zero, . as the decimal point, and 0 for -0.04, not -0' {
            $old = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = 'de-DE'
                $json = $Small.RangeJson($T0Ms, $T0Ms + 50000, 900)
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
            $json | Should -Match '"cpu":\[12\.3,0,1234\.6,7,null\],"mem":\[0,null,-2\.3,3\.1,100\]'
            $json | Should -Not -Match '-0'
            $o = $json | ConvertFrom-Json
            $o.fromMs | Should -Be $T0Ms
            $o.toMs | Should -Be ($T0Ms + 50000)
        }
    }

    Context 'T100-10 the 24-hour reply''s size' {
        It 'T100-10 a full store of 12 lines: the 24 h reply is at most 100 KB (its median time is printed)' {
            $names = @('cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes', 'valheimPlayers', 'vram', 'vramShared', 'gpuPower')
            $s = New-DayStore -Lines $names
            $r = New-Object Random 7
            $first = $T0Ms + 10000
            # Busy but believable readings: percentages, degrees, bytes a second on a 10 Gb link, counts, GB, watts.
            for ($n = 0; $n -le 8640; $n++) {
                $s.Offer($first + [long]$n * 10000, [double[]]@(
                    ($r.NextDouble() * 100), ($r.NextDouble() * 100), ($r.NextDouble() * 100), (30 + $r.NextDouble() * 60),
                    [math]::Round($r.NextDouble() * 1.25e9), [math]::Round($r.NextDouble() * 1.25e9),
                    $r.Next(0, 6), $r.Next(0, 6), $r.Next(0, 11),
                    ($r.NextDouble() * 24), ($r.NextDouble() * 32), ($r.NextDouble() * 450)))
            }
            $end = $first + 86400000
            $times = foreach ($i in 1..20) { (Measure-Command { $null = $s.RangeJson($end - 86400000, $end, 900) }).TotalMilliseconds }
            $median = ($times | Sort-Object)[10]
            $json = $s.RangeJson($end - 86400000, $end, 900)
            $bytes = [Text.Encoding]::UTF8.GetByteCount($json)
            Write-Host ("    T100-10: RangeJson 24 h median {0:N1} ms, {1:N0} bytes" -f $median, $bytes)
            $bytes | Should -BeLessOrEqual 100KB
            $o = $json | ConvertFrom-Json
            (@($o.lines.PSObject.Properties.Name) -join ',') | Should -Be ($names -join ',')
            foreach ($n in $names) { @($o.lines.$n).Count | Should -BeLessOrEqual 865 -Because $n }
        }
    }
}

# The hourly files (#100, plan "SrrDayCsv / SrrDayParse" and "The file functions"). The fixtures in
# tests\fixtures\history24\ are hand-made, on whole 10-second marks of 2026-11-29 UTC. The 2 MB and 10 MB cases are
# generated here, in TestDrive:. Times are plain [long] milliseconds; nothing here reads the clock.
Describe 'T100-11 to T100-16 the hourly files' {
    BeforeAll {
        $script:DayMs = [DateTimeOffset]::new(2026, 11, 29, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $script:HourMs = [long]3600000
        $script:Fixtures24 = Join-Path (Get-RepoRoot) 'tests\fixtures\history24'
        $script:ServerLines = [string[]]@('cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes', 'valheimPlayers')
        $script:ServerHeader = 't,' + ($ServerLines -join ',')
        $script:Utf8NoBom = New-Object Text.UTF8Encoding $false
        $script:Inv = [Globalization.CultureInfo]::InvariantCulture
        # A file's lines as Parse gets them: split on "\n", so a final "\n" leaves an empty last line. A checkout
        # that turned the fixtures' LF into CRLF (core.autocrlf) is read as LF.
        function Read-FixtureLine([string]$Path) {
            , [string[]](([IO.File]::ReadAllText($Path) -replace "`r`n", "`n") -split "`n")
        }
        # Copies files into a folder with LF endings, as Write-DaySamples writes them.
        function Copy-Fixture([string[]]$Path, [string]$Folder) {
            New-Item -ItemType Directory -Force -Path $Folder | Out-Null
            foreach ($p in $Path) {
                $text = [IO.File]::ReadAllText($p) -replace "`r`n", "`n"
                [IO.File]::WriteAllText((Join-Path $Folder (Split-Path -Leaf $p)), $text, $Utf8NoBom)
            }
        }
        # The name of the UTC hour holding $Ms, worked out here so the tests don't lean on Get-DayFileName.
        function Get-HourName([long]$Ms) {
            [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).UtcDateTime.ToString('yyyy-MM-dd''T''HH', $Inv) + '.csv'
        }
        # Parsed samples as text: "<seconds after BaseMs>:<values>; ...".
        function Format-SampleList($Samples, [long]$BaseMs) {
            if ($null -eq $Samples) { return '' }
            (@($Samples) | ForEach-Object { '{0}:{1}' -f (($_.T - $BaseMs) / 1000), (Format-Line $_.Values) }) -join '; '
        }
        # Runs $Script with the thread's culture set to $Name.
        function Invoke-InCulture([string]$Name, [scriptblock]$Script) {
            $old = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = $Name
                & $Script
            } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $old }
        }
        # A file's bytes: no BOM, no CR, and exactly $Expected as ASCII.
        function Assert-FileText([string]$Path, [string]$Expected) {
            $bytes = [IO.File]::ReadAllBytes($Path)
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse -Because "$Path has no BOM"
            [Array]::IndexOf($bytes, [byte]13) | Should -Be -1 -Because "$Path has \n endings, no \r"
            [Text.Encoding]::ASCII.GetString($bytes) | Should -BeExactly $Expected
        }
    }

    Context 'T100-11 file names' {
        It 'T100-11 Get-DayFileName names the UTC hour of <when>: <expected>, in any culture' -ForEach @(
            @{ when = '2026-11-01 05:30 UTC (before US clocks fall back at 06:00 UTC)'; expected = '2026-11-01T05.csv'
               ms = [DateTimeOffset]::new(2026, 11, 1, 5, 30, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds() }
            @{ when = '2026-11-01 06:30 UTC (after US clocks fall back)'; expected = '2026-11-01T06.csv'
               ms = [DateTimeOffset]::new(2026, 11, 1, 6, 30, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds() }
            @{ when = '2026-11-29 23:59:59.999 UTC'; expected = '2026-11-29T23.csv'
               ms = [DateTimeOffset]::new(2026, 11, 29, 23, 59, 59, 999, [TimeSpan]::Zero).ToUnixTimeMilliseconds() }
        ) {
            $n = Get-DayFileName -TimeMs $ms
            $n | Should -BeOfType [string]
            $n | Should -BeExactly $expected
            # th-TH counts years in the Buddhist calendar (2569): the name must not follow the culture.
            Invoke-InCulture 'th-TH' { Get-DayFileName -TimeMs $ms } | Should -BeExactly $expected
            Invoke-InCulture 'de-DE' { Get-DayFileName -TimeMs $ms } | Should -BeExactly $expected
        }
        It 'T100-11 no local time is used: Get-DayFileName has no local-time or clock call' {
            $body = (Get-Command Get-DayFileName -ErrorAction Stop).ScriptBlock.ToString()
            $body | Should -Not -Match '(?i)ToLocalTime|LocalDateTime|TimeZoneInfo|Get-Date|::Now\b|::Today\b|DateTimeKind\]::Local'
        }
    }

    Context 'T100-12 writing samples' {
        It 'T100-12 into an empty folder, across an hour boundary, under de-DE: two files, each a header then rows, NaN as an empty field, . decimals, rounded to 1 decimal, UTF-8 with no BOM and \n endings' {
            $dir = Join-Path $TestDrive 'w12-empty'
            New-Item -ItemType Directory -Path $dir | Out-Null
            $s = New-DayStore -Lines @('cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx')
            $t = $DayMs + 14 * $HourMs   # 14:00:00
            $s.Offer($t - 20000, [double[]]@(12.34, 45.67, 0, $NaN, 1250000000, 7))           # 13:59:40
            $s.Offer($t - 10000, [double[]]@(99.96, 0.04, 100, 61, 0, $NaN))                  # 13:59:50
            $s.Offer($t, [double[]]@($NaN, $NaN, $NaN, $NaN, $NaN, $NaN))                     # 14:00:00, every source failed
            $s.Offer($t + 10000, [double[]]@(3.14159, 2.71828, 1, 62, 123456789, 987654321))  # 14:00:10
            $s.Offer($t + 20000, [double[]]@(1, 1, 1, 1, 1, 1))                               # opens 14:00:20, never written
            $s.Pending.Count | Should -Be 4

            $r = Invoke-InCulture 'de-DE' { Write-DaySamples -Folder $dir -Store $s -HeaderCache @{} }
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 4
            $r.Error | Should -BeNullOrEmpty
            $s.Pending.Count | Should -Be 0
            (@(Get-ChildItem -LiteralPath $dir | ForEach-Object { $_.Name } | Sort-Object) -join ', ') | Should -BeExactly '2026-11-29T13.csv, 2026-11-29T14.csv'
            Assert-FileText (Join-Path $dir '2026-11-29T13.csv') (
                "t,cpu,mem,gpu,gpuTemp,rx,tx`n" +
                "$($t - 20000),12.3,45.7,0,,1250000000,7`n" +
                "$($t - 10000),100,0,100,61,0,`n")
            Assert-FileText (Join-Path $dir '2026-11-29T14.csv') (
                "t,cpu,mem,gpu,gpuTemp,rx,tx`n" +
                "$t,,,,,,`n" +
                "$($t + 10000),3.1,2.7,1,62,123456789,987654321`n")
        }
        It 'T100-12 into an existing file whose header lacks gpuTemp and has fanRpm: rows in that file''s columns (fanRpm empty, gpuTemp not written), the header not repeated' {
            $dir = Join-Path $TestDrive 'w12-existing'
            New-Item -ItemType Directory -Path $dir | Out-Null
            $t = $DayMs + 15 * $HourMs   # 15:00:00
            $path = Join-Path $dir '2026-11-29T15.csv'
            $before = "t,cpu,mem,gpu,fanRpm,rx,tx`n$t,1,2,3,1500,5,6`n"
            [IO.File]::WriteAllText($path, $before, $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx')
            $s.Offer($t + 10000, [double[]]@(10.5, 20.5, 30, 70, 400, 500))
            $s.Offer($t + 20000, [double[]]@(11, $NaN, 31, 71, 401, 501))
            $s.Offer($t + 30000, [double[]]@(1, 1, 1, 1, 1, 1))   # closes 15:00:20

            $r = Invoke-InCulture 'de-DE' { Write-DaySamples -Folder $dir -Store $s -HeaderCache @{} }
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 2
            Assert-FileText $path ($before +
                "$($t + 10000),10.5,20.5,30,,400,500`n" +
                "$($t + 20000),11,,31,,401,501`n")
        }
        It 'T100-12 drains at most Max samples a call; the next call appends the rest under the same header' {
            $dir = Join-Path $TestDrive 'w12-max'
            $t = $DayMs + 16 * $HourMs
            $s = New-DayStore -Lines @('cpu', 'mem')
            for ($i = 0; $i -le 5; $i++) { $s.Offer($t + $i * 10000, [double[]]@($i, (10 + $i))) }   # 5 closed windows
            $cache = @{}
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache $cache -Max 2
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 2
            $s.Pending.Count | Should -Be 3
            Assert-FileText (Join-Path $dir '2026-11-29T16.csv') "t,cpu,mem`n$t,0,10`n$($t + 10000),1,11`n"
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache $cache
            $r.Written | Should -Be 3
            $s.Pending.Count | Should -Be 0
            Assert-FileText (Join-Path $dir '2026-11-29T16.csv') (
                "t,cpu,mem`n$t,0,10`n$($t + 10000),1,11`n$($t + 20000),2,12`n$($t + 30000),3,13`n$($t + 40000),4,14`n")
        }
    }

    Context 'T100-12 damaged existing files' {
        It 'T100-12 an existing file whose last byte is not \n (a crash mid-append): the append starts with \n, so the cut row stays one bad row and the new rows parse' {
            $dir = Join-Path $TestDrive 'w12-cut'
            New-Item -ItemType Directory -Path $dir | Out-Null
            $t = $DayMs + 17 * $HourMs
            $path = Join-Path $dir '2026-11-29T17.csv'
            $before = "t,cpu,mem`n$t,1,2`n$($t + 10000),3"
            [IO.File]::WriteAllText($path, $before, $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu', 'mem')
            $s.Offer($t + 20000, [double[]]@(5, 6)); $s.Offer($t + 30000, [double[]]@(7, 8))
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache @{}
            $r.Ok | Should -BeExactly $true
            Assert-FileText $path ($before + "`n$($t + 20000),5,6`n")
            $p = [SrrDayCsv]::Parse((Read-FixtureLine $path), [string[]]@('cpu', 'mem'), [long]0, [long]($t + $HourMs))
            $p.BadRows | Should -Be 1
            Format-SampleList $p.Samples $t | Should -BeExactly '0:1,2; 20:5,6'
        }
        It 'T100-12 an existing file whose first line is not a valid header is renamed .bad (replacing an older .bad), and a new file with the store''s header is started' {
            $dir = Join-Path $TestDrive 'w12-badhead'
            New-Item -ItemType Directory -Path $dir | Out-Null
            $t = $DayMs + 18 * $HourMs
            $path = Join-Path $dir '2026-11-29T18.csv'
            [IO.File]::WriteAllText("$path.bad", "an older bad file`n", $Utf8NoBom)
            [IO.File]::WriteAllText($path, "cpu,mem`n1,2`n", $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu', 'mem')
            $s.Offer($t, [double[]]@(5, 6)); $s.Offer($t + 10000, [double[]]@(7, 8))
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache @{}
            $r.Ok | Should -BeExactly $true
            Assert-FileText "$path.bad" "cpu,mem`n1,2`n"
            $r.Written | Should -Be 1 -Because 'the hour-18 sample at t is closed by the one after it'
            Assert-FileText $path "t,cpu,mem`n$t,5,6`n"
            # A repeated name is just as invalid.
            $path2 = Join-Path $dir '2026-11-29T19.csv'
            [IO.File]::WriteAllText($path2, "t,cpu,cpu`n", $Utf8NoBom)
            $s.Offer($t + 3600000, [double[]]@(1, 2)); $s.Offer($t + 3610000, [double[]]@(3, 4))
            (Write-DaySamples -Folder $dir -Store $s -HeaderCache @{}).Ok | Should -BeExactly $true
            Assert-FileText "$path2.bad" "t,cpu,cpu`n"
        }
    }

    Context 'T100-12 a non-empty file with an empty first line' {
        It 'T100-12 a non-empty file whose first line is empty is a bad header: renamed .bad, and a new file with the store''s header is started' {
            $dir = Join-Path $TestDrive 'w12-blankhead'
            New-Item -ItemType Directory -Path $dir | Out-Null
            $t = $DayMs + 20 * $HourMs
            $path = Join-Path $dir '2026-11-29T20.csv'
            [IO.File]::WriteAllText($path, "`nt,cpu,mem`n$t,1,2`n", $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu', 'mem')
            $s.Offer($t + 10000, [double[]]@(5, 6)); $s.Offer($t + 20000, [double[]]@(7, 8))
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache @{}
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 1
            Assert-FileText "$path.bad" "`nt,cpu,mem`n$t,1,2`n"
            Assert-FileText $path "t,cpu,mem`n$($t + 10000),5,6`n"
        }
        It 'T100-12 a file this run wrote is not re-read: a second call appends under the cached header and columns, and a cache entry for a file that is gone starts a new one' {
            $dir = Join-Path $TestDrive 'w12-cache'
            $t = $DayMs + 21 * $HourMs
            $path = Join-Path $dir '2026-11-29T21.csv'
            $s = New-DayStore -Lines @('cpu', 'mem')
            $cache = @{}
            $s.Offer($t, [double[]]@(1, 2)); $s.Offer($t + 10000, [double[]]@(3, 4))
            (Write-DaySamples -Folder $dir -Store $s -HeaderCache $cache).Written | Should -Be 1
            $cache.ContainsKey($path) | Should -BeTrue
            $s.Offer($t + 20000, [double[]]@(5, 6))
            (Write-DaySamples -Folder $dir -Store $s -HeaderCache $cache).Written | Should -Be 1
            Assert-FileText $path "t,cpu,mem`n$t,1,2`n$($t + 10000),3,4`n"
            Remove-Item -LiteralPath $path
            $s.Offer($t + 30000, [double[]]@(7, 8))
            (Write-DaySamples -Folder $dir -Store $s -HeaderCache $cache).Written | Should -Be 1
            Assert-FileText $path "t,cpu,mem`n$($t + 20000),5,6`n"
        }
    }

    Context 'T100-13 when writing fails, and a folder that moves' {
        BeforeAll {
            # A store with two closed windows, at $T and $T + 10 s.
            function Get-TwoSampleStore([long]$T) {
                $s = New-DayStore -Lines @('cpu', 'mem')
                $s.Offer($T, [double[]]@(1, 2)); $s.Offer($T + 10000, [double[]]@(3, 4)); $s.Offer($T + 20000, [double[]]@(5, 6))
                , $s
            }
        }
        # An ACL deny or the ReadOnly attribute doesn't hold for an administrator (CI), so a failure is made by other
        # means: a file held open with FileShare.None, and a directory where the hour's file should be.
        It 'T100-13 unwritable first file: Ok = $false with a message, never a throw or an error record, even with ErrorActionPreference Stop; both drained samples are Lost' {
            $dir = Join-Path $TestDrive 'ro\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $t = $DayMs + 14 * $HourMs
            $existing = Join-Path $dir '2026-11-29T13.csv'
            [IO.File]::WriteAllText($existing, "t,cpu,mem`n$($t - 20000),9,9`n", $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu', 'mem')
            $s.Offer($t - 10000, [double[]]@(1, 2))   # 13:59:50, into the existing file
            $s.Offer($t, [double[]]@(3, 4)); $s.Offer($t + 10000, [double[]]@(5, 6))   # 14:00:00, a new file
            $hold = [IO.File]::Open($existing, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            try {
                $ErrorActionPreference = 'Stop'
                { $script:Out = @(Write-DaySamples -Folder $dir -Store $s -HeaderCache @{} 2>&1) } | Should -Not -Throw
                @($Out | Where-Object { $_ -is [Management.Automation.ErrorRecord] }).Count | Should -Be 0 -Because 'nothing may escape, not even a non-terminating error'
                $r = $Out[-1]
                $r.Ok | Should -BeExactly $false
                $r.Error | Should -Not -BeNullOrEmpty
                $r.Error | Should -BeOfType [string]
                $r.Lost | Should -Be 2 -Because 'both drained samples were lost'
                $r.Written | Should -Be 0
            } finally {
                $ErrorActionPreference = 'Continue'
                $hold.Dispose()
            }
            [IO.File]::ReadAllText($existing) | Should -BeExactly "t,cpu,mem`n$($t - 20000),9,9`n"
            Test-Path -LiteralPath (Join-Path $dir '2026-11-29T14.csv') | Should -BeFalse
        }
        It 'T100-13 unwritable second file: the first hour is written, Ok = $false, and Lost counts only what was not written' {
            $dir = Join-Path $TestDrive 'ro2\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $t = $DayMs + 14 * $HourMs
            $existing = Join-Path $dir '2026-11-29T13.csv'
            [IO.File]::WriteAllText($existing, "t,cpu,mem`n$($t - 20000),9,9`n", $Utf8NoBom)
            New-Item -ItemType Directory -Path (Join-Path $dir '2026-11-29T14.csv') | Out-Null   # appending to a directory fails
            $s = New-DayStore -Lines @('cpu', 'mem')
            $s.Offer($t - 10000, [double[]]@(1, 2))
            $s.Offer($t, [double[]]@(3, 4)); $s.Offer($t + 10000, [double[]]@(5, 6))
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache @{}
            $r.Ok | Should -BeExactly $false
            $r.Error | Should -Not -BeNullOrEmpty
            $r.Written | Should -Be 1
            $r.Lost | Should -Be 1
            [IO.File]::ReadAllText($existing) | Should -BeExactly "t,cpu,mem`n$($t - 20000),9,9`n$($t - 10000),1,2`n"
        }
        It 'T100-13 nothing to write: an empty Pending with a missing folder that cannot be created gives Ok and creates nothing' {
            $dir = Join-Path $TestDrive 'nothing\state\history24'
            $s = New-DayStore -Lines @('cpu', 'mem')
            $r = Write-DaySamples -Folder $dir -Store $s -HeaderCache @{}
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 0
            $r.Lost | Should -Be 0
            Test-Path -LiteralPath (Join-Path $TestDrive 'nothing') | Should -BeFalse
            # A drive letter that does not exist now: the first of Z to D that is neither a PSDrive nor a DriveInfo.
            $have = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() }) + @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Name.ToUpperInvariant() })
            $letter = [string[]]@([char[]](68..90) | Sort-Object -Descending | ForEach-Object { [string]$_ } | Where-Object { $have -notcontains $_ }) | Select-Object -First 1
            $letter | Should -Not -BeNullOrEmpty
            $bad = Write-DaySamples -Folder ($letter + ':\no\such\drive\history24') -Store $s -HeaderCache @{}
            $bad.Ok | Should -BeExactly $true -Because 'an unusable folder is no failure while there is nothing to write'
        }
        It 'T100-12 while a reader holds the hour with FileShare.ReadWrite, Write-DaySamples still appends' {
            $dir = Join-Path $TestDrive 'shared\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $t = $DayMs + 14 * $HourMs
            $path = Join-Path $dir '2026-11-29T14.csv'
            [IO.File]::WriteAllText($path, "t,cpu,mem`n$($t - 10000),9,9`n", $Utf8NoBom)
            $hold = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try { $r = Write-DaySamples -Folder $dir -Store (Get-TwoSampleStore $t) -HeaderCache @{} } finally { $hold.Dispose() }
            $r.Ok | Should -BeExactly $true -Because $r.Error
            $r.Written | Should -Be 2
            [IO.File]::ReadAllText($path) | Should -BeExactly "t,cpu,mem`n$($t - 10000),9,9`n$t,1,2`n$($t + 10000),3,4`n"
        }
        It 'T100-13 missing folder: it is created, with its missing parents, and written' {
            $dir = Join-Path $TestDrive 'gone\state\history24'
            Test-Path -LiteralPath (Join-Path $TestDrive 'gone') | Should -BeFalse
            $t = $DayMs + 14 * $HourMs
            $r = Write-DaySamples -Folder $dir -Store (Get-TwoSampleStore $t) -HeaderCache @{}
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 2
            Assert-FileText (Join-Path $dir '2026-11-29T14.csv') "t,cpu,mem`n$t,1,2`n$($t + 10000),3,4`n"
        }
        It 'T100-13 moved folder: a $Folder changed between calls (a switch to the fallback folder), with the same HeaderCache: the second call writes to the new folder, header first' {
            $a = Join-Path $TestDrive 'data\state\history24'
            $b = Join-Path $TestDrive 'fallback\state\history24'
            $t = $DayMs + 14 * $HourMs
            $s = Get-TwoSampleStore $t
            $cache = @{}
            (Write-DaySamples -Folder $a -Store $s -HeaderCache $cache).Ok | Should -BeExactly $true
            $s.Offer($t + 30000, [double[]]@(7, 8)); $s.Offer($t + 40000, [double[]]@(9, 10))   # closes 14:00:20 and 14:00:30
            $r = Write-DaySamples -Folder $b -Store $s -HeaderCache $cache
            $r.Ok | Should -BeExactly $true
            $r.Written | Should -Be 2
            Assert-FileText (Join-Path $a '2026-11-29T14.csv') "t,cpu,mem`n$t,1,2`n$($t + 10000),3,4`n"
            Assert-FileText (Join-Path $b '2026-11-29T14.csv') "t,cpu,mem`n$($t + 20000),5,6`n$($t + 30000),7,8`n"
        }
    }

    Context 'T100-14 parsing' {
        BeforeAll {
            $script:FixtureNow = $DayMs + 10 * $HourMs + 1800000   # the fixture clock: 2026-11-29 10:30:00 UTC
        }
        It 'T100-14 <file>: <what>' -ForEach @(
            @{ file = 'mixed\2026-11-29T06.csv'; hour = 6; bad = 0; what = 'the extra column fanRpm is ignored'
               expected = '0:10.5,40.1,3,51,1500,700,1,0,2; 10:11.5,40.2,4,52,1600,710,1,1,2; 20:12.5,40.3,null,53,1700,720,0,0,3' }
            @{ file = 'mixed\2026-11-29T07.csv'; hour = 7; bad = 0; what = 'gpuTemp, missing from the header, is NaN'
               expected = '0:20.5,41.1,5,null,2500,800,2,1,0; 10:21.5,41.2,6,null,2600,810,2,0,1; 20:22.5,41.3,7,null,2700,820,1,0,1' }
            @{ file = 'mixed\2026-11-29T08.csv'; hour = 8; bad = 1; what = 'the damaged row (cut mid-line) counts once in BadRows, and the empty last line is skipped without counting'
               expected = '0:30.5,42.1,8,61,3500,900,0,0,4; 10:31.5,42.2,9,62,3600,910,0,0,4; 30:33.5,42.4,11,64,3800,930,1,0,5; 40:34.5,42.5,12,65,3900,940,1,1,5' }
            @{ file = 'mixed\2026-11-29T09.csv'; hour = 9; bad = 0; what = 'the row whose t is out of order is skipped without counting'
               expected = '0:40.5,43.1,13,66,4500,1000,2,0,6; 10:41.5,43.2,14,67,4600,1010,2,1,6; 20:42.5,43.3,15,68,4700,1020,3,1,6; 30:43.5,43.4,16,69,4800,1030,3,0,7' }
            @{ file = 'mixed\2026-11-29T10.csv'; hour = 10; bad = 0; what = 'the row after the fixture clock (10:30:10) is skipped without counting; the row at it (10:30:00) is kept'
               expected = '1780:50.5,44.1,17,70,5500,1100,0,0,8; 1790:51.5,44.2,18,71,5600,1110,0,0,8; 1800:52.5,44.3,19,72,5700,1120,1,0,9' }
        ) {
            $lines = Read-FixtureLine (Join-Path $Fixtures24 $file)
            $lines[-1] | Should -BeExactly '' -Because 'the fixture ends with "\n", as an append leaves it'
            $p = [SrrDayCsv]::Parse($lines, $ServerLines, [long]0, [long]$FixtureNow)
            $p.GetType().FullName | Should -Be 'SrrDayParse'
            $p.BadHeader | Should -BeExactly $false
            $p.BadRows | Should -Be $bad
            Format-SampleList $p.Samples ($DayMs + $hour * $HourMs) | Should -BeExactly $expected
            foreach ($x in $p.Samples) { $x.Values.Count | Should -Be $ServerLines.Count }
        }
        It 'T100-14 bad-header\: a first line of cpu,mem gives BadHeader with no samples' {
            $p = [SrrDayCsv]::Parse((Read-FixtureLine (Join-Path $Fixtures24 'bad-header\2026-11-29T04.csv')), $ServerLines, [long]0, [long]$FixtureNow)
            $p.BadHeader | Should -BeExactly $true
            ($null -eq $p.Samples -or $p.Samples.Count -eq 0) | Should -BeTrue
        }
        It 'T100-14 a file with CRLF endings parses the same as one with LF: one trailing CR is stripped from each line' {
            $lf = Read-FixtureLine (Join-Path $Fixtures24 'mixed\2026-11-29T06.csv')
            $crlf = [string[]]@($lf | ForEach-Object { if ($_ -eq '') { $_ } else { $_ + "`r" } })
            $a = [SrrDayCsv]::Parse($lf, $ServerLines, [long]0, [long]$FixtureNow)
            $b = [SrrDayCsv]::Parse($crlf, $ServerLines, [long]0, [long]$FixtureNow)
            $b.BadHeader | Should -BeExactly $false
            $b.BadRows | Should -Be 0
            $a.Samples.Count | Should -Be 3
            Format-SampleList $b.Samples ($DayMs + 6 * $HourMs) | Should -BeExactly (Format-SampleList $a.Samples ($DayMs + 6 * $HourMs))
        }
        It 'T100-14 under de-DE: a repeated name or a header not starting with t, is BadHeader; a t off the step counts in BadRows; a field that is not a number is NaN; a t at or before afterMs is skipped without counting' {
            $t0 = $DayMs + 12 * $HourMs
            $cols = [string[]]@('cpu', 'mem')
            $now = $t0 + $HourMs
            $repeat = Invoke-InCulture 'de-DE' { [SrrDayCsv]::Parse([string[]]@('t,cpu,cpu', "$t0,1,2", ''), $cols, [long]0, [long]$now) }
            $notT = Invoke-InCulture 'de-DE' { [SrrDayCsv]::Parse([string[]]@('time,cpu,mem', "$t0,1,2", ''), $cols, [long]0, [long]$now) }
            $p = Invoke-InCulture 'de-DE' {
                [SrrDayCsv]::Parse([string[]]@('t,cpu,mem', "$t0,1.5,2", "$($t0 + 5000),3,4", "$($t0 + 10000),abc,6.5",
                                               "$($t0 + 20000),,8", "$($t0 + 30000),2.5,0.5", ''), $cols, [long]$t0, [long]$now)
            }
            foreach ($x in $repeat, $notT) {
                $x.BadHeader | Should -BeExactly $true
                ($null -eq $x.Samples -or $x.Samples.Count -eq 0) | Should -BeTrue
            }
            $p.BadHeader | Should -BeExactly $false
            $p.BadRows | Should -Be 1
            Format-SampleList $p.Samples $t0 | Should -BeExactly '10:null,6.5; 20:null,8; 30:2.5,0.5'
        }
    }

    Context 'T100-15 loading the files' {
        BeforeAll {
            $script:LoadNow = $DayMs + 5 * $HourMs           # 05:00:00: the hours 00 to 04 have all ended
            $script:LiveT = $DayMs + 4 * $HourMs - 10000     # 03:59:50, also the last row of good\2026-11-29T03.csv
            $script:LiveValues = [double[]]@(500, 501, 502, 503, 504, 505, 506, 507, 508)
            # A store of the Server's lines holding one live sample, at $LiveT.
            function Get-LiveStore {
                $s = New-DayStore -Lines $ServerLines
                $s.Offer($LiveT, $LiveValues)
                $s.Offer($LiveT + 10000, [double[]]@(1, 1, 1, 1, 1, 1, 1, 1, 1))   # closes 03:59:50
                , $s
            }
            # Valid rows for every 10 s of the hour starting at $StartMs, then empty lines up to $Bytes.
            function Write-PaddedHour([string]$Path, [long]$StartMs, [long]$Bytes) {
                $sb = New-Object Text.StringBuilder
                [void]$sb.Append($ServerHeader).Append("`n")
                for ($i = 0; $i -lt 360; $i++) { [void]$sb.Append($StartMs + $i * 10000).Append(",1,2,3,4,5,6,7,8,9`n") }
                if ($sb.Length -gt $Bytes) { throw 'Write-PaddedHour: $Bytes is too small' }
                [void]$sb.Append([char]10, [int]($Bytes - $sb.Length))
                [IO.File]::WriteAllText($Path, $sb.ToString(), $Utf8NoBom)
            }
            # good\'s three hours as each line's text, 01:00:00 to 03:59:50, with the live sample's values at $LiveT.
            function Get-GoodLine {
                $out = @{}
                foreach ($c in $ServerLines) { $out[$c] = New-Object System.Collections.Generic.List[string] }
                foreach ($h in 1, 2, 3) {
                    $lines = Read-FixtureLine (Join-Path $Fixtures24 ('good\2026-11-29T{0:00}.csv' -f $h))
                    $lines[0] | Should -BeExactly $ServerHeader
                    foreach ($line in $lines[1..($lines.Count - 1)]) {
                        if ($line -eq '') { continue }
                        $f = $line.Split(',')
                        for ($c = 0; $c -lt $ServerLines.Count; $c++) {
                            $v = if ([long]$f[0] -eq $LiveT) { $LiveValues[$c].ToString($Inv) }
                                 elseif ($f[$c + 1] -eq '') { 'null' }
                                 else { [double]::Parse($f[$c + 1], $Inv).ToString($Inv) }
                            $out[$ServerLines[$c]].Add($v)
                        }
                    }
                }
                $text = @{}
                foreach ($c in $ServerLines) { $text[$c] = $out[$c] -join ',' }
                $text
            }
            $script:GoodFiles = [string[]]@(1, 2, 3 | ForEach-Object { Join-Path $Fixtures24 ('good\2026-11-29T{0:00}.csv' -f $_) })
        }
        It 'T100-15 good\ plus a 2 MB + 1 byte hour and bad-header\, into a store holding one live sample: merged oldest first, the live sample kept, the big file skipped and never opened, the bad one renamed .bad, Loading false' {
            $dir = Join-Path $TestDrive 'load\state\history24'
            Copy-Fixture ($GoodFiles + (Join-Path $Fixtures24 'bad-header\2026-11-29T04.csv')) $dir
            [IO.File]::WriteAllText((Join-Path $dir '2026-11-29T04.csv.bad'), "an older bad file`n", $Utf8NoBom)
            $big = Join-Path $dir '2026-11-29T00.csv'
            Write-PaddedHour $big $DayMs (2MB + 1)
            (Get-Item -LiteralPath $big).Length | Should -Be (2MB + 1)
            $s = Get-LiveStore
            $s.Loading | Should -BeExactly $true

            # Held with FileShare.None, the big file can't be opened by anyone else while the import runs.
            $hold = [IO.File]::Open($big, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            try { $r = Import-DayHistory -Folder $dir -Store $s -NowMs $LoadNow }
            finally { $hold.Dispose() }

            $r.Merged | Should -Be 1079 -Because 'three hours of 360 rows read oldest first, less the slot the live sample holds'
            (@($r.Skipped | ForEach-Object { Split-Path -Leaf $_ }) -join ', ') | Should -BeExactly '2026-11-29T00.csv'
            @($r.Bad | Where-Object { $_ }).Count | Should -Be 1
            @($r.Bad)[0] | Should -BeExactly '2026-11-29T04.csv' -Because 'Bad holds the name the file had, before the rename'
            $r.BadRows | Should -Be 0
            $r.Error | Should -BeNullOrEmpty -Because 'the skipped file was never opened, so nothing failed'
            $s.Loading | Should -BeExactly $false
            Test-Path -LiteralPath (Join-Path $dir '2026-11-29T04.csv') | Should -BeFalse
            [IO.File]::ReadAllText((Join-Path $dir '2026-11-29T04.csv.bad')) | Should -BeExactly "cpu,mem`n12.5,40.1`n13.5,40.2`n"
            (Get-Item -LiteralPath $big).Length | Should -Be (2MB + 1)

            $s.Copy().NewestT | Should -Be $LiveT
            $o = $s.RangeJson($DayMs + $HourMs, $DayMs + 4 * $HourMs, 1080) | ConvertFrom-Json
            $o.bucketMs | Should -Be 10000
            $o.loading | Should -BeExactly $false
            $expected = Get-GoodLine
            foreach ($c in $ServerLines) { Format-Line $o.lines.$c | Should -BeExactly $expected[$c] -Because $c }
            $o = $s.RangeJson($DayMs, $DayMs + $HourMs, 360) | ConvertFrom-Json
            @($o.lines.cpu | Where-Object { $null -ne $_ }).Count | Should -Be 0 -Because 'nothing came from the big hour'
        }
        It 'T100-15 the file of NowMs''s own hour is merged: a restart mid-hour brings back the minutes before it' {
            $dir = Join-Path $TestDrive 'loadcur\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $h5 = $DayMs + 5 * $HourMs
            [IO.File]::WriteAllText((Join-Path $dir '2026-11-29T05.csv'), "t,cpu`n$h5,1`n$($h5 + 10000),2`n$($h5 + 20000),3`n$($h5 + 30000),4`n", $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu')
            $r = Import-DayHistory -Folder $dir -Store $s -NowMs ($h5 + 20000)
            $r.Merged | Should -Be 3 -Because 'the rows up to NowMs in the current hour, not the one after it'
            $s.Copy().NewestT | Should -Be ($h5 + 20000)
        }
        It 'T100-15 an hour of exactly 2 MB is read' {
            $dir = Join-Path $TestDrive 'load2mb\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Write-PaddedHour (Join-Path $dir '2026-11-29T00.csv') $DayMs 2MB
            $s = New-DayStore -Lines $ServerLines
            $r = Import-DayHistory -Folder $dir -Store $s -NowMs $LoadNow
            $r.Merged | Should -Be 360
            @($r.Skipped | Where-Object { $_ }).Count | Should -Be 0
            $r.BadRows | Should -Be 0 -Because 'the empty lines that pad it are skipped without counting'
            $s.Copy().NewestT | Should -Be ($DayMs + $HourMs - 10000)
        }
        It 'T100-15 the running afterMs carries across files: a row in a later hour''s file at or before the earlier file''s last row is skipped' {
            $dir = Join-Path $TestDrive 'loadafter\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $h1 = $DayMs + $HourMs
            [IO.File]::WriteAllText((Join-Path $dir '2026-11-29T01.csv'), "t,cpu`n$h1,1`n$($h1 + 20000),3`n", $Utf8NoBom)
            # 01:00:10 lands on an empty slot, but it is not after 01:00:20, the last row already read.
            [IO.File]::WriteAllText((Join-Path $dir '2026-11-29T02.csv'), "t,cpu`n$($h1 + 10000),99`n$($h1 + $HourMs),4`n", $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu')
            $r = Import-DayHistory -Folder $dir -Store $s -NowMs $LoadNow
            $r.Merged | Should -Be 3
            $r.BadRows | Should -Be 0
            $o = $s.RangeJson($h1, $h1 + 30000, 900) | ConvertFrom-Json
            Format-Line $o.lines.cpu | Should -Be '1,null,3'
        }
        It 'T100-15 Loading is false afterwards also when a file throws (an hour held open with FileShare.None)' {
            $null = Get-Command Import-DayHistory -ErrorAction Stop
            $dir = Join-Path $TestDrive 'loadthrow\state\history24'
            Copy-Fixture $GoodFiles $dir
            $s = New-DayStore -Lines $ServerLines
            $hold = [IO.File]::Open((Join-Path $dir '2026-11-29T02.csv'), [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            try {
                $r = Import-DayHistory -Folder $dir -Store $s -NowMs $LoadNow
            } finally { $hold.Dispose() }
            $s.Loading | Should -BeExactly $false
            $r.Error | Should -Not -BeNullOrEmpty -Because 'the held hour could not be read'
            $r.Merged | Should -Be 720 -Because 'the hours 01 and 03 were still merged'
        }
        It 'T100-15 the current hour held open for append with FileShare.Read (as AppendAllText holds it) is still read' {
            $dir = Join-Path $TestDrive 'loadheld\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $h5 = $DayMs + 5 * $HourMs
            $path = Join-Path $dir '2026-11-29T05.csv'
            [IO.File]::WriteAllText($path, "t,cpu`n$h5,1`n$($h5 + 10000),2`n", $Utf8NoBom)
            $s = New-DayStore -Lines @('cpu')
            $hold = [IO.File]::Open($path, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            try { $r = Import-DayHistory -Folder $dir -Store $s -NowMs ($h5 + 20000) } finally { $hold.Dispose() }
            $r.Error | Should -BeNullOrEmpty
            $r.Merged | Should -Be 2
        }
        It 'T100-15 a full day (24 hours, 8,640 rows) is merged, and the import time is printed' {
            $dir = Join-Path $TestDrive 'loadday\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $first = $LoadNow - 24 * $HourMs   # 2026-11-28 05:00:00 to 2026-11-29 04:59:50
            for ($h = 0; $h -lt 24; $h++) {
                $start = $first + $h * $HourMs
                $sb = New-Object Text.StringBuilder
                [void]$sb.Append($ServerHeader).Append("`n")
                for ($i = 0; $i -lt 360; $i++) {
                    [void]$sb.Append([string]::Format($Inv, '{0},{1},{2},{3},{4},{5},{6},{7},{8},{9}', ($start + $i * 10000), (($i % 1000) / 10),
                        (40 + ($i % 50) / 10), ($i % 100), (45 + $i % 20), (1000000 + $i * 1234), (50000 + $i * 17), ($i % 4), ($i % 2), ($i % 6))).Append("`n")
                }
                [IO.File]::WriteAllText((Join-Path $dir (Get-HourName $start)), $sb.ToString(), $Utf8NoBom)
            }
            $s = New-DayStore -Lines $ServerLines
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $r = Import-DayHistory -Folder $dir -Store $s -NowMs $LoadNow
            $sw.Stop()
            Write-Host ("    T100-15: Import-DayHistory of a full day (8,640 rows) took {0:N0} ms (plan: under 3 s on CI; informational)" -f $sw.Elapsed.TotalMilliseconds)
            $r.Merged | Should -Be 8640
            $r.BadRows | Should -Be 0
            $s.Loading | Should -BeExactly $false
            $s.Copy().NewestT | Should -Be ($LoadNow - 10000)
        }
    }

    Context 'T100-16 the folder''s bounds' {
        BeforeAll {
            $script:RemoveNow = [DateTimeOffset]::new(2026, 11, 30, 8, 30, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        }
        It 'T100-16 at 2026-11-30 08:30 UTC: the hour that ended 25 h 30 min before and notes.txt are deleted, the hours that ended 24 h 30 min and 23 h 30 min before are kept, the subfolder is kept, and the old .bad is deleted by age' {
            $dir = Join-Path $TestDrive 'rm\state\history24'
            # mixed\: hours 06 (ended 25 h 30 min before), 07 (24 h 30 min), 08 (23 h 30 min), 09 and 10; 05.csv.bad; notes.txt.
            Copy-Fixture @(Get-ChildItem -LiteralPath (Join-Path $Fixtures24 'mixed') -File | ForEach-Object { $_.FullName }) $dir
            $sub = Join-Path $dir 'sub'
            New-Item -ItemType Directory -Path $sub | Out-Null
            [IO.File]::WriteAllText((Join-Path $sub '2026-11-28T00.csv'), "t,cpu`n", $Utf8NoBom)

            $r = Remove-OldDayFiles -Folder $dir -NowMs $RemoveNow
            (@($r.Deleted | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object) -join ', ') | Should -BeExactly '2026-11-29T05.csv.bad, 2026-11-29T06.csv, notes.txt'
            @($r.Errors | Where-Object { $_ }).Count | Should -Be 0
            (@(Get-ChildItem -LiteralPath $dir -File | ForEach-Object { $_.Name } | Sort-Object) -join ', ') |
                Should -BeExactly '2026-11-29T07.csv, 2026-11-29T08.csv, 2026-11-29T09.csv, 2026-11-29T10.csv'
            Test-Path -LiteralPath (Join-Path $sub '2026-11-28T00.csv') | Should -BeTrue
        }
        It 'T100-16 a folder that does not exist (a first start) gives no deletions and no errors' {
            $r = Remove-OldDayFiles -Folder (Join-Path $TestDrive 'firststart\state\history24') -NowMs $RemoveNow
            @($r.Deleted).Count | Should -Be 0
            @($r.Errors).Count | Should -Be 0
            Test-Path -LiteralPath (Join-Path $TestDrive 'firststart') | Should -BeFalse
        }
        It 'T100-16 12 MB of hours: the oldest hours are deleted until the folder is at most 10 MB' {
            $dir = Join-Path $TestDrive 'rm12\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $first = $DayMs + 20 * $HourMs   # 2026-11-29 20:00 to 2026-11-30 07:00, all well inside 25 hours
            $names = for ($h = 0; $h -lt 12; $h++) {
                $name = Get-HourName ($first + $h * $HourMs)
                $text = $ServerHeader + "`n" + ('0' * (1MB - $ServerHeader.Length - 2)) + "`n"
                [IO.File]::WriteAllText((Join-Path $dir $name), $text, $Utf8NoBom)
                $name
            }
            (Get-ChildItem -LiteralPath $dir -File | Measure-Object -Property Length -Sum).Sum | Should -Be 12MB

            $r = Remove-OldDayFiles -Folder $dir -NowMs $RemoveNow
            (@($r.Deleted | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object) -join ', ') | Should -BeExactly '2026-11-29T20.csv, 2026-11-29T21.csv'
            @($r.Errors | Where-Object { $_ }).Count | Should -Be 0
            $left = @(Get-ChildItem -LiteralPath $dir -File)
            ($left | Measure-Object -Property Length -Sum).Sum | Should -Be 10MB
            (@($left | ForEach-Object { $_.Name } | Sort-Object) -join ', ') | Should -BeExactly ($names[2..11] -join ', ')
        }
        It 'T100-16 future-dated hours: one that starts more than 25 h after NowMs is deleted, one that starts 24 h 30 min after is kept' {
            $dir = Join-Path $TestDrive 'rmfuture\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            foreach ($n in '2026-11-30T08.csv', '2026-12-01T09.csv', '2026-12-01T10.csv', '2026-12-01T10.csv.bad') { [IO.File]::WriteAllText((Join-Path $dir $n), "t,cpu`n", $Utf8NoBom) }
            $r = Remove-OldDayFiles -Folder $dir -NowMs $RemoveNow
            (@($r.Deleted | Sort-Object) -join ', ') | Should -BeExactly '2026-12-01T10.csv, 2026-12-01T10.csv.bad'
            @($r.Errors | Where-Object { $_ }).Count | Should -Be 0
            (@(Get-ChildItem -LiteralPath $dir -File | ForEach-Object { $_.Name } | Sort-Object) -join ', ') | Should -BeExactly '2026-11-30T08.csv, 2026-12-01T09.csv'
        }
        It 'T100-16 12 MB with 4 future hours: the future hours go first (the farthest ahead first), before any real hour' {
            $dir = Join-Path $TestDrive 'rmfuture12\state\history24'
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $hours = 0..7 | ForEach-Object { '2026-11-30T{0:00}.csv' -f $_ }   # all ended before 08:30
            $hours += 10..13 | ForEach-Object { '2026-11-30T{0:00}.csv' -f $_ }  # not started yet
            foreach ($name in $hours) {
                [IO.File]::WriteAllText((Join-Path $dir $name), ($ServerHeader + "`n" + ('0' * (1MB - $ServerHeader.Length - 2)) + "`n"), $Utf8NoBom)
            }
            (Get-ChildItem -LiteralPath $dir -File | Measure-Object -Property Length -Sum).Sum | Should -Be 12MB
            $r = Remove-OldDayFiles -Folder $dir -NowMs $RemoveNow
            (@($r.Deleted | Sort-Object) -join ', ') | Should -BeExactly '2026-11-30T12.csv, 2026-11-30T13.csv'
            (Get-ChildItem -LiteralPath $dir -File | Measure-Object -Property Length -Sum).Sum | Should -Be 10MB
        }
    }
}
