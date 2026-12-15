# The Game card (#140, test plan 6.28): Steam's libraries, sessions, the game's numbers, events and the module's regions.
# Tasks 2 and 3 fill in their own placeholders (remove the -Skip on their ids only). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Events.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1') -Force
    $script:Fixtures = Join-Path (Get-RepoRoot) 'tests\fixtures\games'
}

Describe 'T140-01 and T140-02 the groundwork' {
    It 'T140-01 Get-EventTypes holds game-start, game-stop and game-ai-vram exactly as the plan''s Event types table says' {
        $t = Get-EventTypes
        $want = [ordered]@{ 'game-start' = @('info', $false, $true); 'game-stop' = @('info', $false, $true); 'game-ai-vram' = @('warn', $true, $true) }
        foreach ($k in $want.Keys) {
            $t.ContainsKey($k) | Should -BeTrue -Because $k
            $t[$k].Severity | Should -BeExactly $want[$k][0] -Because $k
            $t[$k].Banner | Should -Be $want[$k][1] -Because $k
            $t[$k].Logged | Should -Be $want[$k][2] -Because $k
        }
    }
    It 'T140-02 Workstation.psm1 has regions 140 to 143, each header names its issue, and every function the plan names is exported' {
        $text = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\Workstation.psm1'))
        foreach ($r in @(@(140, 'The Game card'), @(141, 'FPS from RivaTuner'), @(142, 'What is holding the game back'), @(143, 'The AI alert during a game'))) {
            $text | Should -Match ('(?m)^#region {0} {1} \(#{0}\)\r?$' -f $r[0], $r[1]) -Because "region $($r[0])"
            $text | Should -Match ('(?m)^#endregion {0}\r?$' -f $r[0]) -Because "region $($r[0]) ends"
        }
        $names = @(
            'ConvertFrom-SteamLibraryFolders', 'ConvertFrom-SteamAppManifest', 'Select-RunningSteamApps', 'Resolve-SteamGameFolder'
            'Select-GameProcesses', 'New-GameWatch', 'Update-GameSessions', 'Get-GameSlowNumbers', 'Get-GameGpuPercent'
            'Update-WorkstationGames', 'Invoke-GameFastTick', 'Get-GameEvents', 'Get-SteamStartupLine'
            'Read-RtssHeader', 'Read-RtssSlot', 'New-FpsWindow', 'Update-FpsWindow', 'Update-GameFps', 'New-RtssReader', 'Get-RtssStartupLine'
            'Get-BusiestThreadPercent', 'Select-HeldBack', 'New-HeldBackWatch', 'Update-HeldBack', 'Get-GameHeldBack'
            'New-GameAiWatch', 'Get-GameAiEvents'
        )
        $exported = @((Get-Module Workstation).ExportedFunctions.Keys)
        @($names | Where-Object { $exported -notcontains $_ }) | Should -BeNullOrEmpty
    }
}

Describe 'T140-03 to T140-13 Steam, sessions and the game''s numbers (Tasks 2 and 3)' {
    It 'T140-03 ConvertFrom-SteamLibraryFolders on the fixture; on an empty string; on junk' -Skip {}
    It 'T140-04 ConvertFrom-SteamAppManifest on the three manifests; on junk' -Skip {}
    It 'T140-05 Resolve-SteamGameFolder for 892970 with the manifest only in the second library; for an app with no manifest' -Skip {}
    It 'T140-06 Select-GameProcesses with Valheim''s folder, other-case and look-alike folders and a null path' -Skip {}
    It 'T140-07 Update-GameSessions: launcher and game start, launcher exits, game exits' -Skip {}
    It 'T140-08 Update-GameSessions: marked running with no process; a process but no mark; two apps at once' -Skip {}
    It 'T140-09 Get-GameSlowNumbers on two recorded snapshots sums only the game''s pids' -Skip {}
    It 'T140-10 Get-GameGpuPercent with two pids on two engines' -Skip {}
    It 'T140-11 Invoke-GameFastTick publishes the link''s rows with gpu and the FPS fields, without pids' -Skip {}
    It 'T140-12 Get-GameEvents for a start, no change and a stop after 72 minutes' -Skip {}
    It 'T140-13 Get-SteamStartupLine with a path and with null' -Skip {}
}

Describe 'T140-23 no placeholder left' {
    It 'T140-23 the four new Pester files and four JavaScript files have no -Skip left on an Appendix A id' -Skip {}
}
