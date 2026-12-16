# What is holding the game back (#142, test plan 6.30, Task 8 fills these in). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Events.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1') -Force
}

Describe 'T142-01 to T142-06 the busiest thread and the badge' {
    It 'T142-01 Get-BusiestThreadPercent for three threads and for a thread only in the current reading' {
        $prev = @{ 1 = 1000.0; 2 = 500.0; 3 = 70.0 }
        $cur = @{ 1 = 5600.0; 2 = 1500.0; 3 = 120.0 }
        Get-BusiestThreadPercent -Previous $prev -Current $cur -ElapsedMs 5000 | Should -Be 92.0
        # a thread only in Current counts from 0
        $cur2 = @{ 1 = 1100.0; 9 = 4000.0 }
        Get-BusiestThreadPercent -Previous @{ 1 = 1000.0 } -Current $cur2 -ElapsedMs 5000 | Should -Be 80.0
        Get-BusiestThreadPercent -Previous $prev -Current $cur -ElapsedMs 0 | Should -Be 0.0
        # The figure is not rounded: 89.96 stays under the 90 rule.
        $near = Get-BusiestThreadPercent -Previous @{ 1 = 0.0 } -Current @{ 1 = 4498.0 } -ElapsedMs 5000
        $near | Should -BeLessThan 90
        Select-HeldBack -Spill $false -Limits @() -Gpu 50 -BusiestThread $near | Should -BeExactly ''
    }
    It 'T142-02 Select-HeldBack for each reason and for none' {
        Select-HeldBack -Spill $true -Limits @() -Gpu 10 -BusiestThread 0 | Should -BeExactly 'vram'
        Select-HeldBack -Spill $false -Limits @('thermal') -Gpu 10 -BusiestThread 0 | Should -BeExactly 'throttled'
        Select-HeldBack -Spill $false -Limits @('slowed') -Gpu 10 -BusiestThread 0 | Should -BeExactly 'throttled'
        Select-HeldBack -Spill $false -Limits @('power') -Gpu 60 -BusiestThread 0 | Should -BeExactly 'gpu'
        Select-HeldBack -Spill $false -Limits @() -Gpu 96 -BusiestThread 0 | Should -BeExactly 'gpu'
        Select-HeldBack -Spill $false -Limits @() -Gpu 85 -BusiestThread 92 | Should -BeExactly 'cpu'
        Select-HeldBack -Spill $false -Limits @() -Gpu 91 -BusiestThread 92 | Should -BeExactly ''
        Select-HeldBack -Spill $false -Limits @() -Gpu 50 -BusiestThread 50 | Should -BeExactly ''
    }
    It 'T142-03 Select-HeldBack puts video memory first when everything holds' {
        Select-HeldBack -Spill $true -Limits @('thermal', 'power') -Gpu 99 -BusiestThread 95 | Should -BeExactly 'vram'
        Select-HeldBack -Spill $false -Limits @('thermal', 'power') -Gpu 99 -BusiestThread 95 | Should -BeExactly 'throttled'
    }
    It 'T142-04 Update-HeldBack shows a candidate after two passes in a row' {
        $w = New-HeldBackWatch
        Update-HeldBack -Watch $w -Candidate 'cpu' | Should -BeExactly ''
        Update-HeldBack -Watch $w -Candidate 'cpu' | Should -BeExactly 'cpu'
        $w2 = New-HeldBackWatch
        Update-HeldBack -Watch $w2 -Candidate 'cpu' | Should -BeExactly ''
        Update-HeldBack -Watch $w2 -Candidate 'gpu' | Should -BeExactly ''
        Update-HeldBack -Watch $w2 -Candidate 'cpu' | Should -BeExactly ''
    }
    It 'T142-05 Update-HeldBack clears after two passes without the badge and switches after two of another' {
        $w = New-HeldBackWatch; $w.Shown = 'cpu'
        $got = foreach ($c in @('', 'cpu', '', '')) { Update-HeldBack -Watch $w -Candidate $c }
        ($got -join ',') | Should -BeExactly 'cpu,cpu,cpu,'
        $w = New-HeldBackWatch; $w.Shown = 'cpu'
        $got = foreach ($c in @('gpu', 'gpu')) { Update-HeldBack -Watch $w -Candidate $c }
        ($got -join ',') | Should -BeExactly 'cpu,gpu'
    }
    It 'T142-06 Get-GameHeldBack over two passes with a thread reader stub' {
        $w = New-HeldBackWatch
        $script:reads = @(@{ 1 = 1000.0; 2 = 10.0 }, @{ 1 = 5600.0; 2 = 20.0 })
        $script:n = 0
        $reader = { param([int[]]$Pids) $r = $script:reads[$script:n]; $script:n++; $r }
        $a = Get-GameHeldBack -Watch $w -Pids @(4) -ThreadReader $reader -NowMs 100000 -Gpu 50 -Limits @() -Spill $false
        $a | Should -BeExactly ''
        $w.Candidate | Should -BeExactly ''
        $b = Get-GameHeldBack -Watch $w -Pids @(4) -ThreadReader $reader -NowMs 105000 -Gpu 50 -Limits @() -Spill $false
        $w.Candidate | Should -BeExactly 'cpu'
        $w.Streak | Should -Be 1
        $b | Should -BeExactly ''
        $w.ThreadsMs | Should -Be 105000
        # A third pass with the thread busy again: the badge shows (two passes in a row).
        $script:reads += @{ 1 = 10200.0; 2 = 30.0 }
        $c = Get-GameHeldBack -Watch $w -Pids @(4) -ThreadReader $reader -NowMs 110000 -Gpu 50 -Limits @() -Spill $false
        $w.Streak | Should -Be 2
        $c | Should -BeExactly 'cpu'
        # A thread reader that throws, and one that gives $null: the busiest figure is 0, the old reading is kept, and the card is not lost.
        $w2 = New-HeldBackWatch; $w2.Shown = 'cpu'; $w2.Threads = @{ 1 = 1000.0 }; $w2.ThreadsMs = 100000
        $t = Get-GameHeldBack -Watch $w2 -Pids @(4) -ThreadReader { throw 'no access' } -NowMs 105000 -Gpu 50 -Limits @() -Spill $false
        $w2.Candidate | Should -BeExactly ''
        $w2.ThreadsMs | Should -Be 100000
        $t | Should -BeExactly 'cpu' -Because 'one pass without the reason does not clear a shown badge'
        $w3 = New-HeldBackWatch; $w3.Shown = 'cpu'; $w3.Threads = @{ 1 = 1000.0 }; $w3.ThreadsMs = 100000
        $n = Get-GameHeldBack -Watch $w3 -Pids @(4) -ThreadReader { $null } -NowMs 105000 -Gpu 50 -Limits @() -Spill $false
        $w3.ThreadsMs | Should -Be 100000
        $n | Should -BeExactly 'cpu'
    }
}
