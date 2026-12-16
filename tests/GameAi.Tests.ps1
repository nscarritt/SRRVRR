# The AI alert during a game (#143, test plan 6.31, Task 10). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1') -Force
    $script:Gb = 1073741824L
    function script:Reading([long[]]$StartedTs, [object[]]$Holds) {
        $games = @(foreach ($t in $StartedTs) { @{ appId = 1; name = 'G'; startedTs = $t } })
        $ai = @(for ($i = 0; $i -lt $Holds.Count; $i++) { @{ name = @('Main', 'Second')[$i]; state = 'up'; holds = [long]$Holds[$i] } })
        @{ games = $games; ai = $ai }
    }
    function script:Ev($Watch, $Reading, [long]$Now) { , @(Get-GameAiEvents -Watch $Watch -Reading $Reading -NowMs $Now) }
}

Describe 'T143-01 to T143-05 game-ai-vram and Discord' {
    It 'T143-01 Get-GameAiEvents fires after 10,000 ms of the AI server holding 15.2 GB during a game, not before' {
        $w = New-GameAiWatch
        $r = Reading @(5000) @([long](15.2 * $Gb))
        (Ev $w $r 100000).Count | Should -Be 0
        (Ev $w $r 109999).Count | Should -Be 0
        $e = Ev $w $r 110000
        $e.Count | Should -Be 1
        $e[0].Type | Should -Be 'game-ai-vram'
        $e[0].Key | Should -Be 'game-ai-vram|5000'
        @($e[0].Data.entries).Count | Should -Be 1
        $e[0].Data.entries[0].name | Should -Be 'Main'
        $e[0].Data.entries[0].holdsGb | Should -Be 15.2
    }
    It 'T143-02 Get-GameAiEvents fires once per game session' {
        $w = New-GameAiWatch
        $r = Reading @(5000) @(15 * $Gb)
        Ev $w $r 0 | Out-Null
        (Ev $w $r 10000).Count | Should -Be 1
        (Ev $w $r 20000).Count | Should -Be 0
        (Ev $w $r 90000).Count | Should -Be 0
        # a new game session (another start time) can fire again; the earliest running game gives the key
        Ev $w (Reading @() @(15 * $Gb)) 91000 | Out-Null
        $r2 = Reading @(95000, 80000) @(15 * $Gb)
        Ev $w $r2 100000 | Out-Null
        $e = Ev $w $r2 110000
        $e.Count | Should -Be 1
        $e[0].Key | Should -Be 'game-ai-vram|80000'
    }
    It 'T143-03 Get-GameAiEvents fires 10 s after the AI server starts holding memory during a game' {
        $w = New-GameAiWatch
        $none = Reading @(1000) @(0)
        (Ev $w $none 5000).Count | Should -Be 0
        (Ev $w $none 60000).Count | Should -Be 0
        $held = Reading @(1000) @((12 * $Gb), (3 * $Gb))
        (Ev $w $held 70000).Count | Should -Be 0
        (Ev $w $held 79999).Count | Should -Be 0
        $e = Ev $w $held 80000
        $e.Count | Should -Be 1
        $e[0].Key | Should -Be 'game-ai-vram|1000'
        @($e[0].Data.entries | ForEach-Object { $_.name }) | Should -Be @('Main', 'Second')
        $e[0].Data.entries[1].holdsGb | Should -Be 3
    }
    It 'T143-04 Get-GameAiEvents ignores 0.9 GiB and no game, and restarts the hold when the clock goes back' {
        $w = New-GameAiWatch
        $small = Reading @(1000) @([long](0.9 * $Gb))
        (Ev $w $small 0).Count | Should -Be 0
        (Ev $w $small 50000).Count | Should -Be 0
        $nogame = Reading @() @(15 * $Gb)
        (Ev $w $nogame 60000).Count | Should -Be 0
        (Ev $w $nogame 90000).Count | Should -Be 0
        $w.SinceMs | Should -BeNullOrEmpty
        # two rows summing to 1 GiB count; a row under 0.1 GB is not listed
        $sum = Reading @(1000) @([long](0.5 * $Gb), [long](0.5 * $Gb))
        Ev $w $sum 100000 | Out-Null
        $e = Ev $w $sum 110000
        $e.Count | Should -Be 1
        @($e[0].Data.entries).Count | Should -Be 2
        # the clock going back restarts the hold
        $w2 = New-GameAiWatch
        $r = Reading @(1000) @(15 * $Gb)
        Ev $w2 $r 100000 | Out-Null
        (Ev $w2 $r 50000).Count | Should -Be 0
        (Ev $w2 $r 55000).Count | Should -Be 0
        (Ev $w2 $r 60000).Count | Should -Be 1
        # a break in the rule resets the hold
        $w3 = New-GameAiWatch
        Ev $w3 $r 0 | Out-Null
        Ev $w3 $small 8000 | Out-Null
        (Ev $w3 $r 9000).Count | Should -Be 0
        (Ev $w3 $r 18999).Count | Should -Be 0
        (Ev $w3 $r 19000).Count | Should -Be 1
    }
    It 'T143-05 Get-NoticeRoute sends game-start, game-stop and game-ai-vram nowhere and vram-spill to general' {
        function New-Ev($Type, $Severity, $Data = @{}) { [pscustomobject]@{ type = $Type; severity = $Severity; data = $Data; maintenance = $false; time = 1700000000000 } }
        Get-NoticeRoute (New-Ev 'game-start' 'info') | Should -BeNullOrEmpty
        Get-NoticeRoute (New-Ev 'game-stop' 'info' @{ minutes = 5 }) | Should -BeNullOrEmpty
        Get-NoticeRoute (New-Ev 'game-ai-vram' 'warn' @{ entries = @(@{ name = 'Main'; holdsGb = 15.2 }) }) | Should -BeNullOrEmpty
        Get-NoticeRoute (New-Ev 'vram-spill' 'warn') | Should -Be 'general'
    }
}
