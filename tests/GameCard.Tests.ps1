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
    It 'T140-03 ConvertFrom-SteamLibraryFolders on the fixture; on an empty string; on junk' {
        $text = Get-Content -LiteralPath (Join-Path $script:Fixtures 'libraryfolders.vdf') -Raw
        $r = @(ConvertFrom-SteamLibraryFolders -Text $text)
        $r.Count | Should -Be 2
        $r[0] | Should -BeExactly 'C:\Program Files (x86)\Steam'
        $r[1] | Should -BeExactly 'D:\Steam Library'
        @(ConvertFrom-SteamLibraryFolders -Text '').Count | Should -Be 0
        @(ConvertFrom-SteamLibraryFolders -Text $null).Count | Should -Be 0
        @(ConvertFrom-SteamLibraryFolders -Text 'not a vdf { "x" ').Count | Should -Be 0
    }
    It 'T140-04 ConvertFrom-SteamAppManifest on the three manifests; on junk' {
        $want = @{ '892970' = @('Valheim', 'Valheim'); '896660' = @('Valheim Dedicated Server', 'Valheim dedicated server'); '1174180' = @('Red Dead Redemption 2', 'Red Dead Redemption 2') }
        foreach ($id in $want.Keys) {
            $text = Get-Content -LiteralPath (Join-Path $script:Fixtures "appmanifest_$id.acf") -Raw
            $m = ConvertFrom-SteamAppManifest -Text $text
            $m.AppId | Should -BeOfType [int]
            $m.AppId | Should -Be ([int]$id)
            $m.Name | Should -BeExactly $want[$id][0]
            $m.InstallDir | Should -Not -BeNullOrEmpty
        }
        (ConvertFrom-SteamAppManifest -Text (Get-Content -LiteralPath (Join-Path $script:Fixtures 'appmanifest_892970.acf') -Raw)).InstallDir | Should -BeExactly 'Valheim'
        ConvertFrom-SteamAppManifest -Text 'junk' | Should -BeNullOrEmpty
        ConvertFrom-SteamAppManifest -Text '' | Should -BeNullOrEmpty
        ConvertFrom-SteamAppManifest -Text $null | Should -BeNullOrEmpty
        ConvertFrom-SteamAppManifest -Text '"AppState" { "appid" "abc" "installdir" "X" }' | Should -BeNullOrEmpty
    }
    It 'T140-05 Resolve-SteamGameFolder for 892970 with the manifest only in the second library; for an app with no manifest' {
        $files = @{
            'C:\Steam\steamapps\libraryfolders.vdf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'libraryfolders.vdf') -Raw)
            'D:\Steam Library\steamapps\appmanifest_892970.acf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'appmanifest_892970.acf') -Raw)
        }
        $read = { param($p) if ($files.ContainsKey($p)) { $files[$p] } else { $null } }.GetNewClosure()
        Resolve-SteamGameFolder -AppId 892970 -SteamPath 'C:/Steam' -ReadText $read | Should -BeExactly 'D:\Steam Library\steamapps\common\Valheim\'
        Resolve-SteamGameFolder -AppId 12345 -SteamPath 'C:\Steam' -ReadText $read | Should -BeNullOrEmpty
        Resolve-SteamGameFolder -AppId 892970 -SteamPath '' -ReadText $read | Should -BeNullOrEmpty
        $throws = { param($p) throw 'unreadable' }
        Resolve-SteamGameFolder -AppId 892970 -SteamPath 'C:\Steam' -ReadText $throws | Should -BeNullOrEmpty
    }
    It 'T140-06 Select-GameProcesses with Valheim''s folder, other-case and look-alike folders and a null path; Select-RunningSteamApps keeps the marked ones' {
        $folder = 'D:\Steam Library\steamapps\common\Valheim\'
        $procs = @(
            @{ Id = 1; Name = 'valheim'; Path = 'D:\Steam Library\steamapps\common\Valheim\valheim.exe'; StartMs = 100 },
            @{ Id = 2; Name = 'helper'; Path = 'D:\STEAM LIBRARY\steamapps\common\VALHEIM\x\helper.exe'; StartMs = 200 },
            @{ Id = 3; Name = 'ds'; Path = 'D:\Steam Library\steamapps\common\Valheim dedicated server\ds.exe'; StartMs = 300 },
            @{ Id = 4; Name = 'none'; Path = $null; StartMs = 400 }
        )
        $r = @(Select-GameProcesses -Folder $folder -Processes $procs)
        $r.Count | Should -Be 2
        $r[0].Id | Should -Be 1
        $r[0].Name | Should -BeExactly 'valheim'
        $r[0].StartMs | Should -Be 100
        $r[1].Id | Should -Be 2
        @(Select-GameProcesses -Folder '' -Processes $procs).Count | Should -Be 0
        @(Select-GameProcesses -Folder $folder -Processes $null).Count | Should -Be 0
        $r = @(Select-RunningSteamApps -Apps @(
            @{ AppId = 892970; Name = 'Valheim'; Running = 1 },
            @{ AppId = 228980; Name = $null; Running = 0 },
            @{ AppId = 1174180; Name = $null; Running = 1 }))
        $r.Count | Should -Be 2
        $r[0].AppId | Should -Be 892970
        $r[0].Name | Should -BeExactly 'Valheim'
        $r[1].AppId | Should -Be 1174180
        $r[1].Name | Should -BeNullOrEmpty
        @(Select-RunningSteamApps -Apps $null).Count | Should -Be 0
    }
    It 'T140-07 Update-GameSessions: launcher and game start, launcher exits, game exits' -Skip {}
    It 'T140-08 Update-GameSessions: marked running with no process; a process but no mark; two apps at once' -Skip {}
    It 'T140-09 Get-GameSlowNumbers on two recorded snapshots sums only the game''s pids' -Skip {}
    It 'T140-10 Get-GameGpuPercent with two pids on two engines' -Skip {}
    It 'T140-11 Invoke-GameFastTick publishes the link''s rows with gpu and the FPS fields, without pids' -Skip {}
    It 'T140-12 Get-GameEvents for a start, no change and a stop after 72 minutes' -Skip {}
    It 'T140-13 Get-SteamStartupLine with a path and with null' {
        Get-SteamStartupLine -SteamPath 'C:\Steam' | Should -BeExactly 'Games: Steam found, watching for a running game'
        Get-SteamStartupLine -SteamPath $null | Should -BeExactly 'Games: Steam not found, no Game card'
        Get-SteamStartupLine -SteamPath '' | Should -BeExactly 'Games: Steam not found, no Game card'
    }
}

Describe 'T140-23 no placeholder left' {
    It 'T140-23 the four new Pester files and four JavaScript files have no -Skip left on an Appendix A id' -Skip {}
}
