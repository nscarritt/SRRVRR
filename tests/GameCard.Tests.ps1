# The Game card (#140, test plan 6.28): Steam's libraries, sessions, the game's numbers, events and the module's regions.
# Every It starts with its test id. T140-23 checks that no v1.4.0 placeholder is still skipped.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Events.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1') -Force -Global
    Import-Module "$PSScriptRoot\fakes\FakeCounterReader.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Counters.psm1') -Force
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
        # A 10-digit id is allowed (as /game-art does) when it fits an [int]; an installdir that is rooted or climbs out is not.
        (ConvertFrom-SteamAppManifest -Text '"AppState" { "appid" "2000000000" "installdir" "X" }').AppId | Should -Be 2000000000
        ConvertFrom-SteamAppManifest -Text '"AppState" { "appid" "99999999999" "installdir" "X" }' | Should -BeNullOrEmpty
        foreach ($bad in '..', '..\\Other', 'a\\..\\b', 'C:\\Windows', '\\Windows', '/etc') {
            ConvertFrom-SteamAppManifest -Text ('"AppState" { "appid" "5" "installdir" "' + $bad + '" }') | Should -BeNullOrEmpty -Because $bad
        }
        (ConvertFrom-SteamAppManifest -Text '"AppState" { "appid" "5" "installdir" "Mod..Name" }').InstallDir | Should -BeExactly 'Mod..Name'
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
        # "Not found" and "could not tell" are told apart: only the second sets Outcome.Error.
        $o = @{}
        Resolve-SteamGameFolder -AppId 12345 -SteamPath 'C:\Steam' -ReadText $read -Outcome $o | Should -BeNullOrEmpty
        $o.Error | Should -BeFalse -Because 'a clean "no manifest in any library"'
        Resolve-SteamGameFolder -AppId 892970 -SteamPath 'C:\Steam' -ReadText $throws -Outcome $o | Should -BeNullOrEmpty
        $o.Error | Should -BeTrue
        Resolve-SteamGameFolder -AppId 892970 -SteamPath '' -ReadText $read -Outcome $o | Should -BeNullOrEmpty
        $o.Error | Should -BeTrue -Because 'no Steam path is not an answer'
        # One unreadable file does not end the search: the first library's manifest throws, the second still has it.
        $partly = { param($p) if ($p -like 'C:\Steam\steamapps\appmanifest_*') { throw 'locked' }; if ($files.ContainsKey($p)) { $files[$p] } else { $null } }.GetNewClosure()
        Resolve-SteamGameFolder -AppId 892970 -SteamPath 'C:\Steam' -ReadText $partly -Outcome $o | Should -BeExactly 'D:\Steam Library\steamapps\common\Valheim\'
        $o.Error | Should -BeFalse -Because 'found: a definite answer'
        # A locked libraryfolders.vdf still leaves the Steam folder itself to try.
        $noVdf = { param($p) if ($p -like '*libraryfolders.vdf') { throw 'locked' }; if ($p -eq 'C:\Steam\steamapps\appmanifest_892970.acf') { $files['D:\Steam Library\steamapps\appmanifest_892970.acf'] } else { $null } }.GetNewClosure()
        Resolve-SteamGameFolder -AppId 892970 -SteamPath 'C:\Steam' -ReadText $noVdf | Should -BeExactly 'C:\Steam\steamapps\common\Valheim\'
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
    It 'T183-18 Update-GameSessions: an app Steam marks running with no process in its folder yet, or no folder, leaves the games unknown' {
        $read = { param($p) if ($p -like '*appmanifest_10.acf') { '"AppState" { "appid" "10" "installdir" "Game" }' } else { $null } }
        $report = @{ Unknown = $false }
        @(Update-GameSessions -Watch (New-GameWatch) -Running @(@{ AppId = 10; Name = 'G' }) -SteamPath 'C:\Steam' -ReadText $read -Processes @() -Report $report).Count | Should -Be 0
        $report.Unknown | Should -BeTrue -Because 'Steam says it runs but nothing runs from its folder yet (still launching)'
        $report = @{ Unknown = $false }
        @(Update-GameSessions -Watch (New-GameWatch) -Running @(@{ AppId = 20; Name = 'H' }) -SteamPath 'C:\Steam' -ReadText $read -Processes @() -Report $report).Count | Should -Be 0
        $report.Unknown | Should -BeTrue -Because 'an app with no manifest has no folder to look in'
        $report = @{ Unknown = $false }
        @(Update-GameSessions -Watch (New-GameWatch) -Running @() -SteamPath 'C:\Steam' -ReadText $read -Processes @() -Report $report).Count | Should -Be 0
        $report.Unknown | Should -BeFalse -Because 'nothing marked running is a real "no game"'
    }
    It 'T140-07 Update-GameSessions: launcher and game start, launcher exits, game exits' {
        $files = @{
            'C:\Steam\steamapps\libraryfolders.vdf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'libraryfolders.vdf') -Raw)
            'C:\Steam\steamapps\appmanifest_1174180.acf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'appmanifest_1174180.acf') -Raw)
        }
        $calls = @{ n = 0 }
        $read = { param($p) $calls.n++; if ($files.ContainsKey($p)) { $files[$p] } else { $null } }.GetNewClosure()
        $dir = 'C:\Steam\steamapps\common\Red Dead Redemption 2'
        $launcher = @{ Id = 10; Name = 'PlayRDR2'; Path = "$dir\PlayRDR2.exe"; StartMs = 1000 }
        $game = @{ Id = 11; Name = 'RDR2'; Path = "$dir\RDR2.exe"; StartMs = 5000 }
        $game2 = @{ Id = 12; Name = 'RDR2'; Path = "$dir\RDR2.exe"; StartMs = 5100 }
        $running = @(@{ AppId = 1174180; Name = 'Red Dead Redemption 2' })
        $watch = New-GameWatch
        $watch.Folders | Should -BeOfType [hashtable]
        $watch.Sessions | Should -BeOfType [hashtable]

        # The launcher alone: the session starts from its start time.
        $r = @(Update-GameSessions -Watch $watch -Running $running -SteamPath 'C:\Steam' -ReadText $read -Processes @($launcher))
        $r.Count | Should -Be 1
        $r[0].AppId | Should -Be 1174180
        $r[0].AppId | Should -BeOfType [int]
        $r[0].Name | Should -BeExactly 'Red Dead Redemption 2'
        $r[0].StartedTs | Should -Be 1000
        $r[0].StartedTs | Should -BeOfType [long]
        @($r[0].Pids) | Should -Be @(10)
        # The launcher and the game: still one session, the same start.
        $r = @(Update-GameSessions -Watch $watch -Running $running -SteamPath 'C:\Steam' -ReadText $read -Processes @($launcher, $game, $game2, @{ Id = 99; Name = 'chrome'; Path = 'C:\Chrome\chrome.exe'; StartMs = 1 }))
        $r.Count | Should -Be 1
        $r[0].StartedTs | Should -Be 1000
        @($r[0].Pids | Sort-Object) | Should -Be @(10, 11, 12)
        $r[0].Pids | Should -BeOfType [int]
        $p = @($r[0].Procs | Sort-Object { $_.name })
        $p.Count | Should -Be 2
        $p[0].name | Should -BeExactly 'PlayRDR2'; $p[0].count | Should -Be 1
        $p[1].name | Should -BeExactly 'RDR2'; $p[1].count | Should -Be 2
        $afterTwo = $calls.n
        # The launcher exits while the game keeps running: one session, its start time kept.
        $r = @(Update-GameSessions -Watch $watch -Running $running -SteamPath 'C:\Steam' -ReadText $read -Processes @($game))
        $r.Count | Should -Be 1
        $r[0].StartedTs | Should -Be 1000 -Because 'the session keeps the start time it began with'
        @($r[0].Pids) | Should -Be @(11)
        $calls.n | Should -Be $afterTwo -Because 'the folder is resolved once per app'
        # The game exits: no session. A later start is a new session from its own earliest process.
        @(Update-GameSessions -Watch $watch -Running $running -SteamPath 'C:\Steam' -ReadText $read -Processes @()).Count | Should -Be 0
        $r = @(Update-GameSessions -Watch $watch -Running $running -SteamPath 'C:\Steam' -ReadText $read -Processes @($game2))
        $r[0].StartedTs | Should -Be 5100
        # Steam clears the mark while the process is still there: no session.
        @(Update-GameSessions -Watch $watch -Running @() -SteamPath 'C:\Steam' -ReadText $read -Processes @($game2)).Count | Should -Be 0
        $watch.Sessions.Count | Should -Be 0
    }
    It 'T140-08 Update-GameSessions: marked running with no process; a process but no mark; two apps at once; a folder that is not found or not readable; then Update-WorkstationGames reads Steam only while an app is marked, writes Link.Games whole, sets Link.Seen, and survives a failing pass' {
        $files = @{
            'C:\Steam\steamapps\libraryfolders.vdf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'libraryfolders.vdf') -Raw)
            'C:\Steam\steamapps\appmanifest_892970.acf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'appmanifest_892970.acf') -Raw)
            'C:\Steam\steamapps\appmanifest_1174180.acf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'appmanifest_1174180.acf') -Raw)
        }
        $calls = @{ n = 0 }
        $read = { param($p) $calls.n++; if ($files.ContainsKey($p)) { $files[$p] } else { $null } }.GetNewClosure()
        $valheim = @{ AppId = 892970; Name = 'Valheim' }
        $rdr = @{ AppId = 1174180; Name = 'Red Dead Redemption 2' }
        $vProc = @{ Id = 1; Name = 'valheim'; Path = 'C:\Steam\steamapps\common\Valheim\valheim.exe'; StartMs = 300 }
        $rProc = @{ Id = 2; Name = 'RDR2'; Path = 'C:\Steam\steamapps\common\Red Dead Redemption 2\RDR2.exe'; StartMs = 200 }
        $wallpaper = @{ Id = 3; Name = 'wallpaper64'; Path = 'C:\Steam\steamapps\common\wallpaper_engine\bin\wallpaper64.exe'; StartMs = 50 }
        $watch = New-GameWatch
        @(Update-GameSessions -Watch $watch -Running @($valheim) -SteamPath 'C:\Steam' -ReadText $read -Processes @($wallpaper)).Count | Should -Be 0 -Because 'marked running, no process'
        @(Update-GameSessions -Watch $watch -Running @() -SteamPath 'C:\Steam' -ReadText $read -Processes @($wallpaper, $vProc)).Count | Should -Be 0 -Because 'a process, but not marked'
        $r = @(Update-GameSessions -Watch $watch -Running @($valheim, $rdr) -SteamPath 'C:\Steam' -ReadText $read -Processes @($wallpaper, $vProc, $rProc))
        $r.Count | Should -Be 2
        ($r | Where-Object { $_.AppId -eq 892970 }).StartedTs | Should -Be 300
        ($r | Where-Object { $_.AppId -eq 1174180 }).StartedTs | Should -Be 200
        # An app Steam marks but whose manifest isn't found: no session, and the answer ($null) is kept, not read again.
        $unknown = @{ AppId = 4242; Name = 'Elsewhere' }
        @(Update-GameSessions -Watch $watch -Running @($unknown) -SteamPath 'C:\Steam' -ReadText $read -Processes @($wallpaper)).Count | Should -Be 0
        $watch.Folders.ContainsKey(4242) | Should -BeTrue
        $n = $calls.n
        @(Update-GameSessions -Watch $watch -Running @($unknown) -SteamPath 'C:\Steam' -ReadText $read -Processes @($wallpaper)).Count | Should -Be 0
        $calls.n | Should -Be $n
        # An error is not an answer: a read that throws, or no Steam path yet, is not kept and is tried again on the next pass.
        $w2 = New-GameWatch
        $flaky = @{ Throw = $true }
        $read2 = { param($p) if ($flaky.Throw) { throw 'locked' }; if ($files.ContainsKey($p)) { $files[$p] } else { $null } }.GetNewClosure()
        @(Update-GameSessions -Watch $w2 -Running @($valheim) -SteamPath 'C:\Steam' -ReadText $read2 -Processes @($vProc)).Count | Should -Be 0
        $w2.Folders.ContainsKey(892970) | Should -BeFalse -Because 'a thrown read is not cached'
        @(Update-GameSessions -Watch $w2 -Running @($valheim) -SteamPath '' -ReadText $read -Processes @($vProc)).Count | Should -Be 0
        $w2.Folders.ContainsKey(892970) | Should -BeFalse -Because 'an empty Steam path is not cached'
        $flaky.Throw = $false
        @(Update-GameSessions -Watch $w2 -Running @($valheim) -SteamPath 'C:\Steam' -ReadText $read2 -Processes @($vProc)).Count | Should -Be 1 -Because 'the next pass finds it'
        $w2.Folders.ContainsKey(892970) | Should -BeTrue

        # ---- Update-WorkstationGames (the same id): Steam is read only while an app is marked.
        $files = @{
            'C:\Steam\steamapps\libraryfolders.vdf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'libraryfolders.vdf') -Raw)
            'C:\Steam\steamapps\appmanifest_892970.acf' = (Get-Content -LiteralPath (Join-Path $script:Fixtures 'appmanifest_892970.acf') -Raw)
        }
        $marked = @{ Running = 0 }
        $counts = @{ path = 0; procs = 0 }
        $readers = @{
            SteamPath = { $counts.path++; 'C:\Steam' }.GetNewClosure()
            SteamApps = { @(@{ AppId = 892970; Name = 'Valheim'; Running = $marked.Running }, @{ AppId = 431960; Name = 'Wallpaper Engine'; Running = 0 }) }.GetNewClosure()
            ReadText = { param($p) if ($files.ContainsKey($p)) { $files[$p] } else { $null } }.GetNewClosure()
            GameProcesses = { $counts.procs++; @(@{ Id = 7; Name = 'valheim'; Path = 'C:\Steam\steamapps\common\Valheim\valheim.exe'; StartMs = 1765795680000 }) }.GetNewClosure()
            GameThreads = { param($p) @{} }
        }
        $link = [hashtable]::Synchronized(@{ Games = @(); Gpu5 = @{ Sum = 180.0; N = 2 }; Seen = [hashtable]::Synchronized(@{}) })
        $ctx = @{ Readers = $readers; GameLink = $link; GameWatch = (New-GameWatch); HeldBack = @{}; Previous = $null; Cores = 10; GpuLuid = 'x_y' }
        $state = @{ gpu = 12.0; gpuLimits = @('power'); gpuSpill = $true }
        Mock -ModuleName Workstation Get-GameHeldBack { 'cpu' }

        Update-WorkstationGames -State $state -Context $ctx -Snapshot $null -NowMs 1000
        $counts.path | Should -Be 0
        $counts.procs | Should -Be 0
        @($link.Games).Count | Should -Be 0
        $link.Gpu5.N | Should -Be 0 -Because 'the slow pass reads the mean and resets it'
        $link.Seen.Count | Should -Be 0

        $marked.Running = 1
        $link.Gpu5 = @{ Sum = 180.0; N = 2 }
        Update-WorkstationGames -State $state -Context $ctx -Snapshot $null -NowMs 2000
        $counts.procs | Should -Be 1
        $rows = @($link.Games)
        $rows.Count | Should -Be 1
        $g = $rows[0]
        $g.appId | Should -Be 892970
        $g.name | Should -BeExactly 'Valheim'
        $g.startedTs | Should -Be 1765795680000
        @($g.pids) | Should -Be @(7)
        @($g.procs).Count | Should -Be 1
        $g.procs[0].name | Should -BeExactly 'valheim'
        $g.heldBack | Should -BeExactly 'cpu'
        foreach ($k in 'cpu', 'cores', 'mem', 'vram') { $g.ContainsKey($k) | Should -BeTrue -Because $k }
        $link.Seen['892970'] | Should -BeTrue
        $link.Gpu5.N | Should -Be 0
        Should -Invoke Get-GameHeldBack -ModuleName Workstation -Times 1 -ParameterFilter { $Gpu -eq 90 -and $Spill -eq $true -and $Limits -contains 'power' -and $Pids -contains 7 }

        $marked.Running = 0
        Update-WorkstationGames -State $state -Context $ctx -Snapshot $null -NowMs 7000
        @($link.Games).Count | Should -Be 0
        $ctx.HeldBack.Count | Should -Be 0 -Because 'the badge memory of an ended game is dropped'

        # A failed counter read (no Snapshot) keeps the game's last numbers instead of showing zeros.
        $marked.Running = 1
        $link.Games = @(@{ appId = 892970; name = 'Valheim'; startedTs = [long]1; pids = @(7); procs = @(); cpu = 4.5; cores = 0.9; mem = [long]1234; vram = [long]5678; heldBack = '' })
        Update-WorkstationGames -State $state -Context $ctx -Snapshot $null -NowMs 12000
        $g = @($link.Games)[0]
        $g.cpu | Should -Be 4.5; $g.cores | Should -Be 0.9; $g.mem | Should -Be 1234; $g.vram | Should -Be 5678

        # A held-back badge that throws keeps the card, with a fixed label (never the exception's text).
        Mock -ModuleName Workstation Get-GameHeldBack { throw 'broke at D:\\Games\\SecretGame' }
        $labels = New-Object 'System.Collections.Generic.List[string]'; $details = New-Object 'System.Collections.Generic.List[string]'
        Update-WorkstationGames -State $state -Context $ctx -Snapshot $null -NowMs 17000 -Labels $labels -Details $details
        @($link.Games).Count | Should -Be 1
        @($link.Games)[0].heldBack | Should -BeExactly ''
        ($labels -join ';') | Should -BeExactly 'held-back badge unavailable'
        ($details -join ';') | Should -BeExactly 'held-back badge unavailable'

        # A pass that fails before it writes Link.Games clears the rows (a closed game must not look running), and the log
        # and the page get only fixed labels. The reader's message names a game folder.
        $secret = 'Access denied: D:\\Games\\SecretGame\\steamapps'
        $readers2 = @{ Counters = { $null }; WslProcess = { $null }; WslConfig = { $null }; SteamApps = { throw $secret }.GetNewClosure() }
        $log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
        $ctx2 = New-WorkstationContext -GpuLuid 'x_y' -Cores 4 -TotalRam ([double]8GB) -Readers $readers2 -ErrorLog $log -GameLink $link
        $link.Games = @(@{ appId = 892970; name = 'Valheim'; startedTs = [long]1; pids = @(7); procs = @(); cpu = 1.0; cores = 0.1; mem = [long]1; vram = [long]1; heldBack = '' })
        $st = @{}
        Invoke-WorkstationTick -State $st -Context $ctx2 -NowMs 20000
        @($link.Games).Count | Should -Be 0 -Because 'a failed pass shows no game until one succeeds'
        $st.workstationError | Should -Match 'game readings unavailable'
        $line = $null; [void]$log.TryDequeue([ref]$line)
        $line | Should -Match 'game readings unavailable'
        $line | Should -Not -Match 'SecretGame|Access denied|D:'
        ($st | ConvertTo-Json -Depth 5 -Compress) | Should -Not -Match 'SecretGame'
    }
    It 'T140-09 Get-GameSlowNumbers on two recorded snapshots sums only the game''s pids' {
        $luid = '0x00000000_0x0000a1b2'
        function New-Inst([string]$Name, [long]$Raw, [long]$Ts100, $Type = [Diagnostics.PerformanceCounterType]::NumberOfItems64) {
            $s = New-Object Diagnostics.CounterSample $Raw, ([long]0), ([long]10000000), ([long]10000000), $Ts100, $Ts100, $Type
            [pscustomobject]@{ InstanceName = $Name; Sample = $s; RawValue = $Raw }
        }
        function New-Snap([long]$Ts, [hashtable]$CpuRaw) {
            $ids = @{}; $cpu = @{}; $ws = @{}
            $rows = @(@('valheim', 100, 1000), @('valheim#1', 101, 2000), @('other', 200, 9000))
            foreach ($r in $rows) {
                $ids[$r[0]] = New-Inst $r[0] $r[1] $Ts
                $ws[$r[0]] = New-Inst $r[0] $r[2] $Ts
                $cpu[$r[0]] = New-Inst $r[0] $CpuRaw[$r[1]] $Ts ([Diagnostics.PerformanceCounterType]::Timer100Ns)
            }
            $ded = @{
                "pid_100_luid_${luid}_phys_0" = (New-Inst 'a' 500 $Ts)
                "pid_101_luid_${luid}_phys_0" = (New-Inst 'b' 300 $Ts)
                "pid_100_luid_0x00000000_0x0000ffff_phys_0" = (New-Inst 'c' 7000 $Ts)   # another card
                "pid_200_luid_${luid}_phys_0" = (New-Inst 'd' 4000 $Ts)                   # not the game
            }
            @{ 'Process' = @{ 'ID Process' = $ids; '% Processor Time' = $cpu; 'Working Set - Private' = $ws }
               'GPU Process Memory' = @{ 'Dedicated Usage' = $ded } }
        }
        $prev = New-Snap 100000000 @{ 100 = 0; 101 = 0; 200 = 0 }
        $cur = New-Snap 150000000 @{ 100 = 10000000; 101 = 5500000; 200 = 40000000 }   # 5 s later: 20%, 11% and 80% of one core
        $r = Get-GameSlowNumbers -Pids @(100, 101) -Previous $prev -Current $cur -Cores 10 -GpuLuid $luid
        $r.cpu | Should -Be 3.1 -Because '(20 + 11) / 10 cores'
        $r.cores | Should -Be 0.3 -Because '3.1% of 10 cores, one decimal'
        $r.mem | Should -Be 3000
        $r.mem | Should -BeOfType [long]
        $r.vram | Should -Be 800
        $r.vram | Should -BeOfType [long]
        # No previous reading: no CPU number, the rest still there. No snapshot at all: zeros.
        $r = Get-GameSlowNumbers -Pids @(100, 101) -Previous $null -Current $cur -Cores 10 -GpuLuid $luid
        $r.cpu | Should -Be 0; $r.mem | Should -Be 3000; $r.vram | Should -Be 800
        $r = Get-GameSlowNumbers -Pids @(100) -Previous $prev -Current $null -Cores 10 -GpuLuid $luid
        $r.cpu | Should -Be 0; $r.cores | Should -Be 0; $r.mem | Should -Be 0; $r.vram | Should -Be 0
        $r = Get-GameSlowNumbers -Pids @() -Previous $prev -Current $cur -Cores 10 -GpuLuid $luid
        $r.mem | Should -Be 0
    }
    It 'T140-10 Get-GameGpuPercent with two pids on two engines' {
        $by = @{
            100 = @{ 'l|0|1' = 30.0; 'l|0|2' = 10.0 }
            101 = @{ 'l|0|1' = 5.0; 'l|0|2' = 50.0 }
            200 = @{ 'l|0|1' = 99.0 }
        }
        Get-GameGpuPercent -Pids @(100, 101) -GpuByProcess $by | Should -Be 60 -Because 'engine 1 holds 35, engine 2 holds 60'
        Get-GameGpuPercent -Pids @(100) -GpuByProcess $by | Should -Be 30
        Get-GameGpuPercent -Pids @(555) -GpuByProcess $by | Should -Be 0
        Get-GameGpuPercent -Pids @(100) -GpuByProcess @{} | Should -Be 0
        Get-GameGpuPercent -Pids @(100) -GpuByProcess $null | Should -Be 0
        Get-GameGpuPercent -Pids @(100, 101, 200) -GpuByProcess $by | Should -Be 100 -Because 'capped at 100'
    }
    It 'T183-10 gamesOk is true only after a good game pass, and false when a pass or a folder lookup fails' {
        $marked = @{ Running = 0; Path = 'C:\Steam'; Fail = $false }
        $readers = @{
            SteamPath = { $marked.Path }.GetNewClosure()
            SteamApps = { if ($marked.Fail) { throw 'denied' }; @{ AppId = 892970; Name = 'Valheim'; Running = $marked.Running } }.GetNewClosure()
            ReadText = { param($p) $null }; GameProcesses = { @() }; GameThreads = { param($p) @{} }
            Counters = { $null }; WslProcess = { $null }; WslConfig = { $null }
        }
        $link = [hashtable]::Synchronized(@{ Games = @(); Gpu5 = @{ Sum = 0.0; N = 0 }; Seen = [hashtable]::Synchronized(@{}); Ok = $false })
        $ctx = New-WorkstationContext -GpuLuid 'x_y' -Cores 4 -TotalRam ([double]8GB) -Readers $readers -GameLink $link
        $state = @{}
        $tick = { Invoke-GameFastTick -State $state -Link $link -GpuByProcess @{} -Fps @{} -FpsReader { $null } -NowMs 1 }
        & $tick
        $state.gamesOk | Should -BeExactly $false -Because 'no game pass has run yet'
        Invoke-WorkstationTick -State $state -Context $ctx -NowMs 1000
        & $tick
        $state.gamesOk | Should -BeExactly $true
        $marked.Fail = $true
        Invoke-WorkstationTick -State $state -Context $ctx -NowMs 6000
        $link.Ok | Should -BeExactly $false
        & $tick
        $state.gamesOk | Should -BeExactly $false
        $marked.Fail = $false
        Invoke-WorkstationTick -State $state -Context $ctx -NowMs 11000
        & $tick
        $state.gamesOk | Should -BeExactly $true
        # Steam marks an app but its folder can't be looked up (no Steam path): whether it runs is not known.
        $marked.Running = 1; $marked.Path = ''
        Invoke-WorkstationTick -State $state -Context $ctx -NowMs 16000
        & $tick
        $state.gamesOk | Should -BeExactly $false
    }
    It 'T183-11 SRRVRR starts with gamesOk false on a Workstation, and both samplers'' catches set it false' {
        $main = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'SRRVRR.ps1'))
        $main | Should -Match '\$state\.gamesOk = \$false'
        $counters = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\Counters.psm1'))
        $counters | Should -Match '(?s)catch \{\s*\$State\.gamesOk = \$false\s*\$State\.games = @\(\)'
        $counters | Should -Match '\$State\.error = \$_\.Exception\.Message\s+if \(\$Context\.GameLink\) \{ \$State\.gamesOk = \$false \}'
    }
    It 'T140-11 Invoke-GameFastTick publishes the link''s rows with gpu and the FPS fields, without pids' {
        Mock -ModuleName Workstation Update-GameFps { @{ fpsState = 'ok'; fps = 82.04; frameMs = 12.071; low1 = 68.0; resX = 3440; resY = 1440; api = 'D3D11' } }
        $row = @{ appId = 892970; name = 'Valheim'; startedTs = [long]1765795680000; pids = [int[]]@(100, 101)
                  procs = @(@{ name = 'valheim'; count = 1 }); cpu = 4.0; cores = 0.9; mem = [long]11811160064; vram = [long]21904333210; heldBack = 'cpu' }
        $link = [hashtable]::Synchronized(@{ Games = @($row); Gpu5 = @{ Sum = 0.0; N = 0 }; Seen = [hashtable]::Synchronized(@{}) })
        $state = @{ gpu = 34.0 }
        $fps = @{ 892970 = @{ keep = 1 }; 5 = @{ stale = 1 } }
        $by = @{ 100 = @{ 'l|0|1' = 20.04 }; 101 = @{ 'l|0|1' = 14.0 } }
        Invoke-GameFastTick -State $state -Link $link -GpuByProcess $by -Fps $fps -FpsReader { $null } -NowMs 1765799999000
        $link.Gpu5.N | Should -Be 1
        $link.Gpu5.Sum | Should -Be 34
        $g = @($state.games)
        $g.Count | Should -Be 1
        $g[0].ContainsKey('pids') | Should -BeFalse
        $g[0].gpu | Should -Be 34.0 -Because 'the busiest engine, one decimal'
        $g[0].fpsState | Should -BeExactly 'ok'
        $g[0].fps | Should -Be 82.0
        $g[0].frameMs | Should -Be 12.07
        $g[0].low1 | Should -Be 68.0
        $g[0].resX | Should -Be 3440; $g[0].resY | Should -Be 1440; $g[0].api | Should -BeExactly 'D3D11'
        foreach ($k in 'appId', 'name', 'startedTs', 'cpu', 'cores', 'mem', 'vram', 'heldBack') { $g[0][$k] | Should -Be $row[$k] -Because $k }
        $g[0].procs[0].name | Should -BeExactly 'valheim'
        $row.ContainsKey('pids') | Should -BeTrue -Because 'the link''s own row is left alone'
        $fps.ContainsKey(5) | Should -BeFalse -Because 'an app no longer running loses its FPS window'
        $fps.ContainsKey(892970) | Should -BeTrue
        Should -Invoke Update-GameFps -ModuleName Workstation -Times 1 -ParameterFilter { $AppId -eq 892970 -and $Pids -contains 101 -and $NowMs -eq 1765799999000 }
        # No game: an empty array, a new one each time, and the GPU still adds up.
        $link.Games = @()
        Invoke-GameFastTick -State $state -Link $link -GpuByProcess $by -Fps $fps -FpsReader { $null } -NowMs 1
        @($state.games).Count | Should -Be 0
        $fps.Count | Should -Be 0
        $link.Gpu5.N | Should -Be 2

        # The Game card never costs the rest of the fast tick (ts, ready, history): a game that throws leaves no games, nothing more.
        $snap = New-FakeSnapshot @{ 'Processor' = @{ '% Processor Time' = @{ '_Total' = 1 } }; 'Memory' = @{ 'Available Bytes' = @{ '' = 250 } } }
        $good = @{ appId = 1; name = 'G'; startedTs = [long]1; pids = [int[]]@(5); procs = @(); cpu = 0.0; cores = 0.0; mem = [long]0; vram = [long]0; heldBack = '' }
        $bad = @{ appId = 2; name = 'B'; startedTs = [long]2; pids = 'not a pid list'; procs = @() }
        $tickLink = [hashtable]::Synchronized(@{ Games = @($good); Gpu5 = @{ Sum = 0.0; N = 0 }; Seen = [hashtable]::Synchronized(@{}) })
        $ctx = New-FastTickContext -Reader (New-FakeCounterReader @($snap, $snap, $snap)) -Processes { @() } -Tracer { $null } -Services @() -TotalRam 1000 `
            -GpuLuid $null -Cores 4 -CpuCounter @('Processor', '% Processor Time') -TickStopwatch (New-FakeStopwatch 5) -IntervalStopwatch (New-FakeStopwatch 1000) `
            -Workstation $true -GpuTotal 0 -GameLink $tickLink -FpsReader { $null }
        $t0 = [DateTimeOffset]::new(2026, 1, 5, 12, 0, 0, [TimeSpan]::Zero)
        $st = @{}
        $prev = Invoke-FastTick -State $st -Context $ctx -Previous $null -Now $t0
        $prev = Invoke-FastTick -State $st -Context $ctx -Previous $prev -Now $t0.AddSeconds(1)
        $st.ready | Should -BeTrue
        @($st.games).Count | Should -Be 1 -Because 'a good row is published (Update-GameFps is the mock above; T141-09 covers a throwing reader)'
        $tickLink.Games = @($good, $bad)
        $prev = Invoke-FastTick -State $st -Context $ctx -Previous $prev -Now $t0.AddSeconds(2)
        $st.ts | Should -Be ($t0.AddSeconds(2).ToUnixTimeMilliseconds()) -Because 'the tick finished'
        $st.ready | Should -BeTrue
        $st.error | Should -BeNullOrEmpty
        $null -ne $st.tickMs | Should -BeTrue
        @($st.games).Count | Should -Be 0
        ($st | ConvertTo-Json -Depth 5 -Compress) | Should -Not -Match 'SecretGame|not a pid'
    }
    It 'T140-12 Get-GameEvents for a start, no change and a stop after 72 minutes' {
        $start = [long]1765795680000
        $none = @{ games = @() }
        $before = @{ games = @(@{ appId = 892970; name = 'Valheim'; startedTs = $start; seenTs = $start + 100000 }) }
        $later = @{ games = @(@{ appId = 892970; name = 'Valheim'; startedTs = $start; seenTs = $start + 72 * 60000 + 20000 }) }
        $e = @(Get-GameEvents -Old $none -New $later)
        $e.Count | Should -Be 1
        $e[0].Type | Should -BeExactly 'game-start'
        $e[0].Key | Should -BeExactly "game-start|$start"
        @($e[0].Data.Keys).Count | Should -Be 0
        @(Get-GameEvents -Old $before -New $later).Count | Should -Be 0
        $e = @(Get-GameEvents -Old $later -New $none)
        $e.Count | Should -Be 1
        $e[0].Type | Should -BeExactly 'game-stop'
        $e[0].Key | Should -BeExactly "game-stop|$start"
        $e[0].Data.minutes | Should -Be 72
        $e[0].Data.minutes | Should -BeOfType [int]
        foreach ($x in $e) { ($x.Data | ConvertTo-Json -Compress) | Should -Not -Match 'Valheim|892970' }
        # Under a minute still says 1; a row with no seenTs says 1 too; two games at once.
        @(Get-GameEvents -Old @{ games = @(@{ startedTs = $start; seenTs = $start + 5000 }) } -New $none)[0].Data.minutes | Should -Be 1
        @(Get-GameEvents -Old @{ games = @(@{ startedTs = $start }) } -New $none)[0].Data.minutes | Should -Be 1
        $two = @{ games = @(@{ startedTs = $start; seenTs = $start }, @{ startedTs = $start + 1000; seenTs = $start + 1000 }) }
        $e = @(Get-GameEvents -Old $none -New $two)
        $e.Count | Should -Be 2
        # No reading to compare, or no games on a side (an older reading): nothing.
        @(Get-GameEvents -Old $null -New $later).Count | Should -Be 0
        @(Get-GameEvents -Old $later -New $null).Count | Should -Be 0
        @(Get-GameEvents -Old @{} -New $later).Count | Should -Be 0
        @(Get-GameEvents -Old $later -New @{}).Count | Should -Be 0
    }
    It 'T140-13 Get-SteamStartupLine with a path and with null' {
        Get-SteamStartupLine -SteamPath 'C:\Steam' | Should -BeExactly 'Games: Steam found, watching for a running game'
        Get-SteamStartupLine -SteamPath $null | Should -BeExactly 'Games: Steam not found, no Game card'
        Get-SteamStartupLine -SteamPath '' | Should -BeExactly 'Games: Steam not found, no Game card'
    }
}

Describe 'T140-23 no placeholder left' {
    It 'T140-23 the four new Pester files and four JavaScript files have no skipped Appendix A id' {
        $files = @('GameCard.Tests.ps1', 'GameArt.Tests.ps1', 'GameFps.Tests.ps1', 'GameHeldBack.Tests.ps1', 'GameAi.Tests.ps1', 'GameGraphs.Tests.ps1',
            'js\game.test.js', 'js\gamefps.test.js', 'js\heldback.test.js', 'js\aiondemand.test.js')
        $id = 'T14[0-3]-\d\d'
        $skipped = foreach ($f in $files) {
            $path = Join-Path $PSScriptRoot $f
            Test-Path -LiteralPath $path | Should -BeTrue -Because $f
            Select-String -LiteralPath $path -Pattern ("It '" + $id + "[^']*'.*-Skip"), ("test\.skip\('" + $id) | ForEach-Object { "${f}:$($_.LineNumber)" }
        }
        @($skipped) | Should -BeNullOrEmpty
    }
}
