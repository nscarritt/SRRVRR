# Smoke tests on real test builds started unelevated from their own folders (tag Smoke: tools\Invoke-Checks.ps1 -Smoke).
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    $script:Root = Get-RepoRoot
    $script:Exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    function New-Build([string]$Ref, [int]$Port) {
        $dest = Join-Path (New-TestDataPath) 'copy'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', $Ref, '-Destination', $dest, '-Port', "$Port")
        if ($r.ExitCode -ne 0) { throw "New-TestBuild failed: $($r.Output)" }
        $dest
    }
    # Starts a copy the way Start SRRVRR.bat does, without administrator; waits until /stats says ready.
    function Start-Build([string]$Folder, [int]$Port, [hashtable]$Environment = @{}) {
        $saved = @{}
        foreach ($k in $Environment.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $Environment[$k]) }
        try {
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Folder\SRRVRR.ps1`"" -WindowStyle Minimized -PassThru
        } finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
        $deadline = [DateTime]::UtcNow.AddSeconds(90)
        while ([DateTime]::UtcNow -lt $deadline) {
            Start-Sleep -Milliseconds 500
            try { $s = Invoke-TestRequest -Url "http://localhost:$Port/stats"; if ($s.Status -eq 200 -and ($s.Body | ConvertFrom-Json).ready) { return $p } } catch { $null = $_ }
            if ($p.HasExited) { throw "the copy exited early with code $($p.ExitCode)" }
        }
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        throw 'the copy never became ready'
    }
    function Stop-Build($Process) { if ($Process) { Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue } }

    # The history lines a build should record (T100-01), from what its startup log says it found: nvidia-smi
    # ("Temperature from ...", logged only for an NVIDIA card SRRVRR picked, so it also means a GPU) and, on a
    # Workstation, the nvidia-smi detail fields. A Server with the default settings reads Valheim and Plex; a
    # Workstation reads no Processes. Gpu is passed as Smi: without nvidia-smi a GPU on its own adds no line.
    Import-Module (Join-Path $Root 'modules\DayHistory.psm1') -Force
    function Get-BuildLineSet([string]$DataFolder, [bool]$Workstation) {
        $log = (Get-ChildItem (Join-Path $DataFolder 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n"
        $smi = [bool]($log -match 'INFO startup: Temperature from ')
        $prefix = if ($Workstation -and $log -match 'INFO startup: nvidia-smi detail fields: (\S+)') { $Matches[1] } else { 'none' }
        $services = if ($Workstation) { @() } else { @('Valheim', 'Plex') }
        @(Get-HistoryLineSet -Plan @{ Workstation = $Workstation } -Services $services -Gpu $smi -Smi $smi -SmiPrefix $prefix)
    }
    # A file's lines, read while SRRVRR may be appending to it.
    function Read-SharedLines([string]$Path) {
        $fs = New-Object IO.FileStream -ArgumentList $Path, ([IO.FileMode]::Open), ([IO.FileAccess]::Read), ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
        try { $text = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
        @($text -split "`n" | ForEach-Object { $_.TrimEnd("`r") })
    }
    # The rows of every hour file in a state\history24 folder, by file name: @{ File; T; Line } (a row cut off
    # mid-write is skipped).
    function Get-DayRows([string]$Folder) {
        if (-not (Test-Path -LiteralPath $Folder)) { return }
        foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter '*.csv' -File | Sort-Object Name)) {
            foreach ($l in @(Read-SharedLines $f.FullName | Select-Object -Skip 1)) {
                $t = 0L
                if ($l -and [long]::TryParse($l.Split(',')[0], [ref]$t)) { [pscustomobject]@{ File = $f.Name; T = $t; Line = $l } }
            }
        }
    }
}

Describe 'Test builds' -Tag 'Smoke' {
    BeforeAll {
        # An elevated test copy shares the live copy's firewall rule and network trace until #48 gives each copy its own.
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated -and -not $env:GITHUB_ACTIONS) { throw 'Run the smoke tests without administrator: an elevated test copy would change the live SRRVRR''s firewall rule.' }
    }
    It 'T48-55 a module the sampler can''t load stops SRRVRR with a crash code, and the log says which' {
        $port = Get-FreeTestPort
        $folder = New-Build 'HEAD' $port
        # Main loads Counters too, so break only the copy the sampler loads: an unreadable file would stop both.
        [IO.File]::WriteAllText((Join-Path $folder 'modules\Counters.psm1'), "function Invoke-FastTick { }`r`nthrow 'broken module'")
        $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Minimized -PassThru
        $null = $p.Handle
        try {
            $p.WaitForExit(90000) | Should -BeTrue
            $p.ExitCode | Should -Not -Be 0
            $log = (Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n"
            $log | Should -Match 'broken module|Counters\.psm1'
            $log | Should -Match 'stopped: (crash|refused).*\(exit [13]\)'
        } finally { Stop-Build $p }
    }
    It 'T48-25 a settings error exits 2 with one plain line, a log line and the stopped line' {
        foreach ($bad in "@{ ValheimPort = 0 }", "@{ FirewallScope = 'Open' }", "@{ ValheimPort = ", "@{ LogRetentionDays = 3 }") {
            $port = Get-FreeTestPort
            $folder = New-Build 'HEAD' $port
            [IO.File]::WriteAllText((Join-Path $folder 'SRRVRR.config.psd1'), $bad)
            $out = Join-Path $folder 'console.txt'
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError (Join-Path $folder 'err.txt')
            $null = $p.Handle
            $p.WaitForExit(60000) | Should -BeTrue
            $p.ExitCode | Should -Be 2 -Because $bad
            @(Get-Content $out | Where-Object { $_ -match '^SRRVRR stopped:' }).Count | Should -Be 1
            [IO.File]::ReadAllText((Join-Path $folder 'err.txt')) | Should -Not -Match 'CategoryInfo'
            $lines = @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)
            $lines[-1] | Should -Match 'stopped: settings error \(exit 2\)$'
        }
    }
    It 'T48-56 a crash exits 1, with the exception''s type, message, line and stack in the log' {
        $port = Get-FreeTestPort
        $folder = New-Build 'HEAD' $port
        # A module only the main script loads, broken: the error stops startup before anything is served. (A taken
        # port used to be the crash here; it is a refusal now, T107-05.)
        [IO.File]::WriteAllText((Join-Path $folder 'modules\Maintenance.psm1'), "throw 'broken main module'")
        $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru
        $null = $p.Handle
        try {
            $p.WaitForExit(90000) | Should -BeTrue
            $p.ExitCode | Should -Be 1
            $lines = @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)
            ($lines -join "`n") | Should -Match 'ERROR srrvrr: System\.[\w.]+Exception: .+ \| at SRRVRR\.ps1:\d+ \| stack: '
            $lines[-1] | Should -Match 'stopped: crash: System\.[\w.]+ \(exit 1\)$'
        } finally { Stop-Build $p }
    }
    It 'T107-04 a test copy whose Port is outside 8190-8199 exits 2 with one plain line and opens nothing' {
        foreach ($bad in 8091, 8099, 8189, 8200) {
            $port = Get-FreeTestPort
            $folder = New-Build 'HEAD' $port
            [IO.File]::WriteAllText((Join-Path $folder 'SRRVRR.config.psd1'), "@{ Port = $bad }")
            $out = Join-Path $folder 'console.txt'
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError (Join-Path $folder 'err.txt')
            $null = $p.Handle
            $p.WaitForExit(60000) | Should -BeTrue
            $p.ExitCode | Should -Be 2 -Because "$bad"
            @(Get-Content $out | Where-Object { $_ -match '^SRRVRR stopped:.*8190 to 8199.*\b' + $bad + '\b' }).Count | Should -Be 1 -Because "$bad"
            @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match 'stopped: settings error \(exit 2\)$'
        }
    }
    It 'T107-05 a taken port exits 3 with "port N is already in use by another program", for any program holding it' {
        $port = Get-FreeTestPort
        $folder = New-Build 'HEAD' $port
        $taken = New-Object Net.HttpListener; $taken.Prefixes.Add("http://localhost:$port/")
        $taken.Start()
        try {
            $out = Join-Path $folder 'console.txt'
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -RedirectStandardError (Join-Path $folder 'err.txt')
            $null = $p.Handle
            $p.WaitForExit(90000) | Should -BeTrue
            $p.ExitCode | Should -Be 3
            @(Get-Content $out | Where-Object { $_ -match "^SRRVRR stopped: port $port is already in use by another program" }).Count | Should -Be 1
            @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match "stopped: refused: port $port is already in use by another program \(exit 3\)`$"
        } finally { $taken.Stop(); $taken.Close() }
    }
    It 'T107-06 a second copy on a running copy''s port exits 3, and the first keeps serving' {
        $port = Get-FreeTestPort
        $a = New-Build 'HEAD' $port; $b = New-Build 'HEAD' $port
        $pa = Start-Build $a $port
        try {
            $pb = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$b\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru
            $null = $pb.Handle
            $pb.WaitForExit(90000) | Should -BeTrue
            $pb.ExitCode | Should -Be 3
            (Invoke-TestRequest -Url "http://localhost:$port/stats").Status | Should -Be 200
            @(Get-ChildItem (Join-Path $b 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match "stopped: refused: port $port is already in use by another program \(exit 3\)`$"
        } finally { Stop-Build $pa }
    }
    It 'T48-17 a second copy pointed at a running copy''s data folder exits 3, and the first keeps running' {
        $data = Join-Path (New-TestDataPath) 'shared-data'
        New-Item -ItemType Directory $data | Out-Null
        $portA = Get-FreeTestPort; $portB = Get-FreeTestPort
        $a = Join-Path (New-TestDataPath) 'a'; $b = Join-Path (New-TestDataPath) 'b'
        foreach ($x in @(@($a, $portA), @($b, $portB))) {
            $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $x[0], '-Port', "$($x[1])", '-DataPath', $data)
            if ($r.ExitCode -ne 0) { throw $r.Output }
        }
        $pa = Start-Build $a $portA
        try {
            $pb = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$b\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru
            $null = $pb.Handle
            $pb.WaitForExit(90000) | Should -BeTrue
            $pb.ExitCode | Should -Be 3
            (Invoke-TestRequest -Url "http://localhost:$portA/stats").Status | Should -Be 200
            $last = @(Get-ChildItem (Join-Path $b 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1]
            $last | Should -Match 'stopped: refused: another SRRVRR is using the data folder .* \(exit 3\)$'
        } finally { Stop-Build $pa }
    }
    It 'T48-52 Stop SRRVRR.bat stops the copy cleanly: marker, exit 0 within 10 s, "stopped: requested"' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        $null = $p.Handle
        $sw = [Diagnostics.Stopwatch]::StartNew()
        & cmd /c "`"$folder\Stop SRRVRR.bat`"" | Out-Null
        $LASTEXITCODE | Should -Be 0
        $p.WaitForExit(10000) | Should -BeTrue
        $p.ExitCode | Should -Be 0
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 10
        Test-Path (Join-Path $folder 'state\stop-requested') | Should -BeTrue
        @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match 'INFO srrvrr: stopped: requested \(exit 0\)$'
    }
    It 'T50-53 a start and a -Stop log "started" and "stopped" (requested) as events, and the crash log ends "stopped: requested (exit 0)"' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        $null = $p.Handle
        Start-Sleep -Seconds 2   # the drain runs once a second
        & cmd /c "`"$folder\Stop SRRVRR.bat`"" | Out-Null
        $p.WaitForExit(10000) | Should -BeTrue
        $events = @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'events-*.jsonl' | Get-Content | ForEach-Object { $_ | ConvertFrom-Json })
        @($events | ForEach-Object type) | Should -Contain 'started'
        $stopped = @($events | Where-Object type -eq 'stopped')
        $stopped.Count | Should -Be 1
        $stopped[0].data.reason | Should -Be 'requested'
        $events[-1].type | Should -Be 'stopped'
        @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match 'INFO srrvrr: stopped: requested \(exit 0\)$'
    }
    It 'T50-52 Maintenance turned on stays on across a restart, with the same untilMs' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        try {
            $headers = @{ Origin = "http://localhost:$port"; 'X-SRRVRR' = '1' }
            $r = Invoke-WebRequest -Uri "http://localhost:$port/maintenance" -Method Post -Headers $headers -ContentType 'application/json' -Body '{"on":true}' -UseBasicParsing
            $r.StatusCode | Should -Be 200
            $until = ($r.Content | ConvertFrom-Json).untilMs
            $until | Should -BeGreaterThan 0
            & cmd /c "`"$folder\Stop SRRVRR.bat`"" | Out-Null
            $p.WaitForExit(10000) | Should -BeTrue
            $p = Start-Build $folder $port
            $doc = (Invoke-TestRequest -Url "http://localhost:$port/stats").Body | ConvertFrom-Json
            $doc.maintenance.on | Should -BeTrue
            $doc.maintenance.untilMs | Should -Be $until
        } finally { Stop-Build $p }
    }
    It 'T48-53 one copy''s -Stop never stops another copy' {
        $pa = Get-FreeTestPort; $pb = Get-FreeTestPort
        $a = New-Build 'HEAD' $pa; $b = New-Build 'HEAD' $pb
        $procA = Start-Build $a $pa; $procB = Start-Build $b $pb
        try {
            $null = $procA.Handle
            & $Exe -NoProfile -ExecutionPolicy Bypass -File "$a\SRRVRR.ps1" -Stop | Out-Null
            $procA.WaitForExit(10000) | Should -BeTrue
            (Invoke-TestRequest -Url "http://localhost:$pb/stats").Status | Should -Be 200
            Test-Path (Join-Path $b 'state\stop-requested') | Should -BeFalse
        } finally { Stop-Build $procA; Stop-Build $procB }
    }
    It 'T48-54 a stop sent during the startup takes effect at the next step' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        Import-Module (Join-Path $Root 'modules\Control.psm1') -Force
        $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru
        $null = $p.Handle
        $name = Get-StopEventName -Folder $folder -Elevated $elevated
        $deadline = [DateTime]::UtcNow.AddSeconds(30)
        while (-not (Send-StopSignal -Name $name) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
        $p.WaitForExit(30000) | Should -BeTrue
        $p.ExitCode | Should -Be 0
        $lines = @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)
        $lines[-1] | Should -Match 'stopped: requested \(exit 0\)$'
        ($lines -join "`n") | Should -Not -Match 'serving at'
    }
    It 'T48-57 Ctrl+C is a clean stop: exit 0 and "stopped: Ctrl+C"' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        $null = $p.Handle
        $sender = Join-Path (New-TestDataPath) 'send-ctrlc.ps1'
        Copy-Item (Join-Path $PSScriptRoot 'fakes\Send-CtrlC.ps1') $sender
        $s = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$sender`" -TargetId $($p.Id)" -WindowStyle Hidden -PassThru
        $s.WaitForExit(20000) | Out-Null
        $p.WaitForExit(15000) | Should -BeTrue
        $p.ExitCode | Should -Be 0
        @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match 'stopped: Ctrl\+C \(exit 0\)$'
    }
    It 'T48-58 a forced kill leaves a crash-looking exit code, no "stopped:" line and no marker' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        $null = $p.Handle
        Stop-Process -Id $p.Id -Force
        $p.WaitForExit(10000) | Should -BeTrue
        $p.ExitCode | Should -Not -BeIn @(0, 2, 3)
        @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Not -Match 'stopped:'
        Test-Path (Join-Path $folder 'state\stop-requested') | Should -BeFalse
    }
    It 'T48-36 a stop event name someone else took first refuses the start (exit 3)' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        Import-Module (Join-Path $Root 'modules\Control.psm1') -Force
        $open = New-Object System.Security.AccessControl.EventWaitHandleSecurity
        $open.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-1-0'), 'FullControl', 'Allow')))
        $made = $false
        $squat = New-Object System.Threading.EventWaitHandle($false, 'ManualReset', (Get-StopEventName -Folder $folder -Elevated $elevated), [ref]$made, $open)
        try {
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru
            $null = $p.Handle
            $p.WaitForExit(60000) | Should -BeTrue
            $p.ExitCode | Should -Be 3
            @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content)[-1] | Should -Match 'stopped: refused: The stop event name .* \(exit 3\)$'
        } finally { $squat.Dispose() }
    }
    It 'T49-23 the history survives a clean restart, with a gap for the time it was stopped' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        Start-Sleep -Seconds 20
        $null = Invoke-InChildPowerShell -File (Join-Path $folder 'SRRVRR.ps1') -Arguments @('-Stop')
        $p.WaitForExit(30000) | Should -BeTrue
        Test-Path (Join-Path $folder 'state\history.json') | Should -BeTrue
        Start-Sleep -Seconds 10
        $p = Start-Build $folder $port
        try {
            $cpu = @(((Invoke-TestRequest -Url "http://localhost:$port/history").Body | ConvertFrom-Json).lines.cpu)
            $kinds = (($cpu | ForEach-Object { if ($null -eq $_) { 'g' } else { 'd' } }) -join '') -replace '(.)\1*', '$1'
            $kinds | Should -Match 'dgd?$' -Because 'the earlier readings, then a gap, then (soon) new readings'
            @($cpu | Where-Object { $null -ne $_ }).Count | Should -BeGreaterThan 10
        } finally { Stop-Build $p }
    }
    It 'T49-24 a damaged history.json is renamed .bad, logged once, and the copy serves' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        New-Item -ItemType Directory -Force (Join-Path $folder 'state') | Out-Null
        [IO.File]::WriteAllText((Join-Path $folder 'state\history.json'), '{"version":1,"newe')
        $p = Start-Build $folder $port
        try {
            Test-Path (Join-Path $folder 'state\history.json.bad') | Should -BeTrue
            (Invoke-TestRequest -Url "http://localhost:$port/history").Status | Should -Be 200
            @(Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content | Select-String 'ERROR history: history.json not used \(damaged\)').Count | Should -Be 1
        } finally { Stop-Build $p }
    }
    It 'T48-21 the log holds the settings source, every startup step in order and the serving line' {
        $port = Get-FreeTestPort
        $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        try {
            $text = (Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n"
            $text | Should -Match 'INFO startup: Settings loaded from .*SRRVRR\.config\.psd1'
            $steps = @([regex]::Matches($text, 'INFO startup: \[(\d+)/(\d+)\]') | ForEach-Object { [int]$_.Groups[1].Value })
            $steps | Should -Be (1..$steps.Count)
            $text | Should -Match "INFO startup: serving at http://(localhost|$env:COMPUTERNAME):$port"   # elevated (as in CI) it serves by name
        } finally { Stop-Build $p }
    }
    It 'T47-18 v0.6.0 and HEAD side by side: the same /stats shape apart from tickMs and #50''s event fields, and the same headers' {
        $oldPort = Get-FreeTestPort; $newPort = Get-FreeTestPort
        $old = Start-Build (New-Build 'v0.6.0' $oldPort) $oldPort
        try {
            $new = Start-Build (New-Build 'HEAD' $newPort) $newPort
            try {
                Start-Sleep -Seconds 12   # both have read Plex, Valheim and the drives at least once
                $a = Invoke-TestRequest -Url "http://localhost:$oldPort/stats"; $b = Invoke-TestRequest -Url "http://localhost:$newPort/stats"
                $pa = @(Get-JsonPaths ($a.Body | ConvertFrom-Json) | Where-Object { $_ -notmatch '^diskIO\.' } | Sort-Object -Unique)
                $pb = @(Get-JsonPaths ($b.Body | ConvertFrom-Json) | Where-Object { $_ -notmatch '^diskIO\.' } | Sort-Object -Unique)
                @($pa | Where-Object { $pb -notcontains $_ }) | Should -BeNullOrEmpty
                # Added on purpose: tickMs (#47), and the events, Maintenance and log retention (#50, T50-39), the version (#62), each drive's level (#65), and the host's name and role (#90).
                @($pb | Where-Object { $pa -notcontains $_ }) | Should -Be @('drives[].level', 'events', 'hostName', 'lastEventId', 'logRetentionDays', 'maintenance', 'maintenance.on', 'maintenance.untilMs', 'role', 'tickMs', 'version')
                foreach ($path in '/', '/stats') {
                    $x = Invoke-TestRequest -Url "http://localhost:$oldPort$path"; $y = Invoke-TestRequest -Url "http://localhost:$newPort$path"
                    $y.Headers['Content-Type'] | Should -Be $x.Headers['Content-Type']
                    $y.Headers['Cache-Control'] | Should -Be 'no-store'
                }
            } finally { Stop-Build $new }
        } finally { Stop-Build $old }
    }
    It 'T47-10 a decoy Counters module on PSModulePath is never loaded' {
        $decoy = Join-Path (New-TestDataPath) 'decoy'
        $canary = Join-Path $decoy 'loaded.txt'
        New-Item -ItemType Directory -Force (Join-Path $decoy 'Counters') | Out-Null
        [IO.File]::WriteAllText((Join-Path $decoy 'Counters\Counters.psm1'), "Set-Content -LiteralPath '$canary' 'loaded'`r`nfunction Invoke-FastTick { }")
        $port = Get-FreeTestPort
        $p = Start-Build (New-Build 'HEAD' $port) $port -Environment @{ PSModulePath = "$decoy;$env:PSModulePath" }
        try {
            (Invoke-TestRequest -Url "http://localhost:$port/stats").Status | Should -Be 200
            Test-Path $canary | Should -BeFalse
        } finally { Stop-Build $p }
    }
    It 'T47-40 a build whose files carry the downloaded mark still loads every module' {
        $port = Get-FreeTestPort
        $folder = New-Build 'HEAD' $port
        Get-ChildItem $folder -Recurse -File | ForEach-Object { Set-Content -LiteralPath $_.FullName -Stream 'Zone.Identifier' -Value "[ZoneTransfer]`r`nZoneId=3" }
        $p = Start-Build $folder $port
        try {
            $s = (Invoke-TestRequest -Url "http://localhost:$port/stats").Body | ConvertFrom-Json
            $s.ready | Should -BeTrue
            $s.error | Should -BeNullOrEmpty
            (Invoke-TestRequest -Url "http://localhost:$port/app.js").Status | Should -Be 200
        } finally { Stop-Build $p }
    }
}

#region 90 Roles and the host name (#90)
Describe 'T90-07 to T90-09 roles on a test build' -Tag 'Smoke' {
    BeforeAll {
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated -and -not $env:GITHUB_ACTIONS) { throw 'Run the smoke tests without administrator: an elevated test copy would change the live SRRVRR''s firewall rule.' }
        # A HEAD test build with these settings (Port is added).
        function New-RoleBuild([int]$Port, [string]$Settings = '') {
            $folder = New-Build 'HEAD' $Port
            [IO.File]::WriteAllText((Join-Path $folder 'SRRVRR.config.psd1'), "@{ Port = $Port; $Settings }")
            $folder
        }
        # Starts a copy with its console going to console.txt; waits until /stats says ready.
        function Start-LoggedBuild([string]$Folder, [int]$Port) {
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Folder\SRRVRR.ps1`"" -WindowStyle Hidden -PassThru `
                -RedirectStandardOutput (Join-Path $Folder 'console.txt') -RedirectStandardError (Join-Path $Folder 'console-err.txt')
            $null = $p.Handle
            $deadline = [DateTime]::UtcNow.AddSeconds(90)
            while ([DateTime]::UtcNow -lt $deadline) {
                Start-Sleep -Milliseconds 500
                try { $s = Invoke-TestRequest -Url "http://localhost:$Port/stats"; if ($s.Status -eq 200 -and ($s.Body | ConvertFrom-Json).ready) { return $p } } catch { $null = $_ }
                if ($p.HasExited) { throw "the copy exited early with code $($p.ExitCode)" }
            }
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            throw 'the copy never became ready'
        }
        # /stats once the slow sampler has finished its first pass (the drives, then the restart check, then Valheim
        # and Plex; the first drive health read can take over a minute unelevated).
        function Get-SettledStats([int]$Port) {
            $deadline = [DateTime]::UtcNow.AddSeconds(180)
            while ([DateTime]::UtcNow -lt $deadline) {
                $doc = (Invoke-TestRequest -Url "http://localhost:$Port/stats").Body | ConvertFrom-Json
                if ($doc.PSObject.Properties.Name -contains 'restartPending') { Start-Sleep -Seconds 6; return (Invoke-TestRequest -Url "http://localhost:$Port/stats").Body | ConvertFrom-Json }
                Start-Sleep -Seconds 2
            }
            throw 'the slow sampler never finished its first pass'
        }
        function Get-LogText([string]$Folder) { (Get-ChildItem (Join-Path $Folder 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n" }
    }
    It 'T90-07 a Workstation runs no Processes readers and no tracer: no services, no activity, no Valheim, Plex or tracker lines' {
        $port = Get-FreeTestPort
        $folder = New-RoleBuild $port "Role = 'Workstation'; Processes = @{ Valheim = `$true; Plex = `$true }"
        $p = Start-LoggedBuild $folder $port
        try {
            $doc = Get-SettledStats $port
            $doc.PSObject.Properties.Name | Should -Contain 'services'
            @($doc.services).Count | Should -Be 0
            $doc.PSObject.Properties.Name | Should -Not -Contain 'activity'
        } finally { Stop-Build $p; $null = $p.WaitForExit(10000) }
        $console = [IO.File]::ReadAllText((Join-Path $folder 'console.txt'))
        $log = Get-LogText $folder
        foreach ($text in @(@{ Name = 'console'; Text = $console }, @{ Name = 'log'; Text = $log })) {
            $lines = @($text.Text -split '\r?\n')
            $text.Text | Should -Match 'Per-program network tracking: not used on a workstation' -Because "the $($text.Name) says the tracer isn't used"
            $text.Text | Should -Match ([regex]::Escape('Role: Workstation. Off: Processes. On: video memory, top programs, AI server')) -Because "the $($text.Name) names the role"
            $text.Text | Should -Match ([regex]::Escape('Not used on a workstation: Processes, ValheimPort')) -Because "the $($text.Name) says the server-only settings are ignored"
            # The one line allowed to name them is the one saying they're not used.
            @($lines | Where-Object { $_ -match 'Valheim|Plex' -and $_ -notmatch 'Not used on a workstation: Processes, ValheimPort' }) | Should -BeNullOrEmpty -Because "the $($text.Name) has no Valheim or Plex reader lines"
            @($lines | Where-Object { $_ -match 'network tracking is (on|off)' }) | Should -BeNullOrEmpty -Because "the $($text.Name) shows the tracer never started"
        }
    }
    It 'T90-08 with no Role, /stats has v0.8.0''s key paths plus hostName and role only; hostName SRRVRR, role server' {
        $old = @((Get-Content -Raw (Join-Path $PSScriptRoot 'fixtures\stats\v0.8.0-shape.json') | ConvertFrom-Json).paths)
        # The fixture is /stats as v0.8.0 produced it: its key paths are identical to main at 3c11a06 (the only code change
        # between the tag and that commit is the #81 percent cap, which adds no key). v0.6.0's fixture adds the keys of
        # a process that answers, which a machine running Valheim or Plex produces and the fixture's machine did not.
        $answering = @((Get-Content -Raw (Join-Path $PSScriptRoot 'fixtures\stats\v0.6.0-shape.json') | ConvertFrom-Json).paths)
        # Keys that come and go with the machine, not the version: the drives' per-disk readings and the temperatures.
        $varies = '^(diskIO\.|(cpu|mem)Temps?$|gpuTemp$)'
        # Sub-keys of these are compared whenever this machine produces any (an empty memSticks, say, has none).
        $subtrees = @('activity.', 'services[].', 'memSticks[].')
        $port = Get-FreeTestPort
        $p = Start-Build (New-RoleBuild $port) $port
        try {
            $doc = Get-SettledStats $port
            $new = @(Get-JsonPaths $doc | Sort-Object -Unique)
            $inSubtree = { param($path) [bool]($subtrees | Where-Object { $path.StartsWith($_, [StringComparison]::Ordinal) }) }
            @($old | Where-Object { $_ -notmatch $varies -and -not (& $inSubtree $_) -and $new -notcontains $_ }) | Should -BeNullOrEmpty -Because 'every v0.8.0 key path stays'
            @($new | Where-Object { $_ -notmatch $varies -and -not (& $inSubtree $_) -and $old -notcontains $_ }) | Should -Be @('hostName', 'role') -Because 'only hostName and role are new on the Server'
            foreach ($prefix in $subtrees) {
                $newSub = @($new | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) })
                if (-not $newSub) { continue }
                # v0.8.0's keys stay; except an activity .error, which a server that answers doesn't have.
                $gone = @($old | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) -and $new -notcontains $_ -and -not ($prefix -eq 'activity.' -and $_ -like '*.error') })
                $gone | Should -BeNullOrEmpty -Because "every v0.8.0 $prefix key stays"
                # Nothing new, except a process's answering keys (the memory sticks have no such variant).
                $extra = @($newSub | Where-Object { $old -notcontains $_ -and ($prefix -eq 'memSticks[].' -or $answering -notcontains $_) })
                $extra | Should -BeNullOrEmpty -Because "no $prefix key is new on the Server"
            }
            foreach ($k in 'activity', 'services', 'memSticks') { $new | Should -Contain $k }
            $doc.hostName | Should -BeExactly 'SRRVRR'
            $doc.role | Should -BeExactly 'server'
        } finally { Stop-Build $p }
    }
    It 'T90-09 a Workstation named TEST-PC: hostName TEST-PC, role workstation, /history lines exactly the line set for a Workstation build (T100-01)' {
        $port = Get-FreeTestPort
        $folder = New-RoleBuild $port "Role = 'Workstation'; DisplayName = 'TEST-PC'"
        $p = Start-Build $folder $port
        try {
            $doc = (Invoke-TestRequest -Url "http://localhost:$port/stats").Body | ConvertFrom-Json
            $doc.hostName | Should -BeExactly 'TEST-PC'
            $doc.role | Should -BeExactly 'workstation'
            $history = (Invoke-TestRequest -Url "http://localhost:$port/history").Body | ConvertFrom-Json
            $names = @($history.lines.PSObject.Properties.Name)
            @(@('cpu', 'mem', 'gpu', 'rx', 'tx', 'vram', 'vramShared') | Where-Object { $names -cnotcontains $_ }) | Should -BeNullOrEmpty -Because 'v0.10.0''s lines are a subset'
            $names | Should -BeExactly @(Get-BuildLineSet $folder $true) -Because 'the lines are Get-HistoryLineSet''s for what this build found (#100)'
        } finally { Stop-Build $p }
    }
}
#endregion 90
#region 91
# Video memory and GPU detail on a Workstation test build (test plan 6.11). What it can check depends on the PC:
# a GPU (the CI runner has none) and nvidia-smi (NVIDIA cards only).
Describe 'T91 a Workstation test build' -Tag 'Smoke' {
    BeforeAll {
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated -and -not $env:GITHUB_ACTIONS) { throw 'Run the smoke tests without administrator: an elevated test copy would change the live SRRVRR''s firewall rule.' }
        function Get-Stats([int]$Port) { (Invoke-TestRequest -Url "http://localhost:$Port/stats").Body | ConvertFrom-Json }
    }
    It 'T91-16 /stats has gpuMemTotal, gpuShared, gpuSpill and gamesOk; with nvidia-smi the detail fields and their log line; with a GPU the Video memory line' {
        $port = Get-FreeTestPort
        $folder = New-Build 'HEAD' $port
        [IO.File]::WriteAllText((Join-Path $folder 'SRRVRR.config.psd1'), "@{`r`n    Port = $port`r`n    Role = 'Workstation'`r`n}`r`n")
        $p = Start-Build $folder $port
        try {
            $s = Get-Stats $port
            $names = @($s.PSObject.Properties.Name)
            foreach ($k in 'gpuMemTotal', 'gpuShared', 'gpuSpill', 'gamesOk') { $names | Should -Contain $k }
            $s.role | Should -Be 'workstation' -Because 'the build runs the Workstation role (#90)'
            $s.gpuSpill | Should -BeOfType [bool]
            $s.gpuShared | Should -BeGreaterOrEqual 0
            $log = (Get-ChildItem (Join-Path $folder 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n"
            if ($s.gpuLabel) {
                $s.gpuMemTotal | Should -BeGreaterThan 0 -Because 'it is the picked GPU''s dedicated size'
                $log | Should -Match ('INFO startup: Video memory: ' + [regex]::Escape($s.gpuLabel) + ' .{1,3} \d+(\.\d)? GB, watching for spill \(95% full and 1 GB shared\)')
            } else {
                $s.gpuMemTotal | Should -Be 0 -Because 'no GPU was picked'
                $log | Should -Not -Match 'watching for spill'
            }
            if ($log -match 'INFO startup: Temperature from ') {   # SRRVRR found nvidia-smi for the picked card
                $log | Should -Match 'INFO startup: nvidia-smi detail fields: (clocks_event_reasons|clocks_throttle_reasons|none)'
                if ($log -notmatch 'nvidia-smi detail fields: none') {
                    $deadline = [DateTime]::UtcNow.AddSeconds(20)   # the slow sampler reads nvidia-smi every 5 s
                    while (@($s.PSObject.Properties.Name) -notcontains 'gpuPState' -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 500; $s = Get-Stats $port }
                    $names = @($s.PSObject.Properties.Name)
                    foreach ($k in 'gpuPower', 'gpuPowerLimit', 'gpuClock', 'gpuClockMax', 'gpuFan', 'gpuPState', 'gpuLimits', 'gpuMemBusy') { $names | Should -Contain $k }
                    if ($null -ne $s.gpuPState) { $s.gpuPState | Should -Match '^P\d+$' }   # a card that reports [N/A] has a null P-state
                }
            } else {
                $log | Should -Not -Match 'nvidia-smi detail fields:'
            }
        } finally { Stop-Build $p }
    }
}
#endregion 91
#region 92
Describe 'T92-12 memory detail and top programs on test builds' -Tag 'Smoke' {
    BeforeAll {
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated -and -not $env:GITHUB_ACTIONS) { throw 'Run the smoke tests without administrator: an elevated test copy would change the live SRRVRR''s firewall rule.' }
        $script:Fields92 = @('memCommit', 'memCommitLimit', 'memPageIn', 'wsl', 'top')
        $script:CapLine = 'WSL VM: memory cap [\d.]+ GB \((from \.wslconfig|default: half of RAM)\)'
    }
    It 'T92-12 a Workstation build serves memCommit, memCommitLimit, memPageIn, wsl and top and logs the WSL VM cap; a Server build has none of them' {
        $wsPort = Get-FreeTestPort; $ws = New-Build 'HEAD' $wsPort
        [IO.File]::WriteAllText((Join-Path $ws 'SRRVRR.config.psd1'), "# Test copy settings (T92-12).`r`n@{`r`n    Port = $wsPort`r`n    Role = 'Workstation'`r`n}`r`n")
        $svPort = Get-FreeTestPort; $sv = New-Build 'HEAD' $svPort
        $pWs = $null; $pSv = $null
        try {
            $pWs = Start-Build $ws $wsPort
            $pSv = Start-Build $sv $svPort
            # The slow sampler fills these every 5 s, so top waits for its first pass.
            $deadline = [DateTime]::UtcNow.AddSeconds(30)
            do {
                Start-Sleep -Seconds 1
                $s = (Invoke-TestRequest -Url "http://localhost:$wsPort/stats").Body | ConvertFrom-Json
            } while (-not @($s.top | Where-Object { $_ }).Count -and [DateTime]::UtcNow -lt $deadline)
            $names = @($s.PSObject.Properties.Name)
            foreach ($k in $Fields92) { $names | Should -Contain $k -Because 'the Workstation''s /stats' }
            @($s.top).Count | Should -BeGreaterThan 0
            $s.memCommit | Should -BeGreaterThan 0
            $s.memCommitLimit | Should -BeGreaterThan 0
            foreach ($k in 'running', 'mem', 'cap', 'capSource') { @($s.wsl.PSObject.Properties.Name) | Should -Contain $k -Because 'wsl' }
            $wsLog = (Get-ChildItem (Join-Path $ws 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n"
            $wsLog | Should -Match $CapLine
            $v = (Invoke-TestRequest -Url "http://localhost:$svPort/stats").Body | ConvertFrom-Json
            $svNames = @($v.PSObject.Properties.Name)
            foreach ($k in $Fields92) { $svNames | Should -Not -Contain $k -Because 'the Server''s /stats is unchanged' }
            $svLog = (Get-ChildItem (Join-Path $sv 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n"
            $svLog | Should -Not -Match 'WSL VM: memory cap'
        } finally { Stop-Build $pWs; Stop-Build $pSv }
    }
}
#endregion 92
#region 93 The AI server on test builds (#93, test plan 6.13): the fake ComfyUI (tests\fakes\FakeComfyUi.psm1) on a
# random port, never the real AI server. These need #90's Role and #92's workstation tick under #93.
Describe 'T93 the AI server on test builds' -Tag 'Smoke' {
    BeforeAll {
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated -and -not $env:GITHUB_ACTIONS) { throw 'Run the smoke tests without administrator: an elevated test copy would change the live SRRVRR''s firewall rule.' }
        Import-Module (Join-Path $Root 'tests\fakes\FakeComfyUi.psm1') -Force
        $comfy = [IO.File]::ReadAllText((Join-Path $Root 'tests\fixtures\workstation\system_stats.json')) | ConvertFrom-Json
        $script:ComfyVersion = $comfy.system.comfyui_version
        $script:ComfyHolds = $comfy.devices[0].torch_vram_total
        function Write-BuildConfig([string]$Folder, [string[]]$Lines) {
            [IO.File]::WriteAllText((Join-Path $Folder 'SRRVRR.config.psd1'), "@{`r`n" + (($Lines | ForEach-Object { "    $_" }) -join "`r`n") + "`r`n}`r`n")
        }
        function Get-LogText([string]$DataFolder) { (Get-ChildItem (Join-Path $DataFolder 'logs') -Filter 'srrvrr-*.log' | Get-Content) -join "`n" }
        function Get-Stats([int]$Port) { (Invoke-TestRequest -Url "http://localhost:$Port/stats").Body | ConvertFrom-Json }
        function Get-AiRow([int]$Port, [string]$Name) { @((Get-Stats $Port).ai) | Where-Object { $_ -and $_.name -eq $Name } | Select-Object -First 1 }
        # Polls /stats until entry Name is in State (one of them, given several); throws with the last state seen.
        function Wait-AiState([int]$Port, [string]$Name, [string[]]$State, [int]$TimeoutSeconds) {
            $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
            $last = '(no ai row)'
            while ([DateTime]::UtcNow -lt $deadline) {
                try { $row = Get-AiRow $Port $Name; if ($row) { $last = $row.state; if ($State -contains $row.state) { return $row } } } catch { $last = $_.Exception.Message }
                Start-Sleep -Milliseconds 500
            }
            throw "'$Name' never reached '$State' within $TimeoutSeconds s; last seen: $last"
        }
    }

    It 'T93-02 a Server test build with a ComfyUi entry logs that it is ignored, never asks the AI server, and has no ai in /stats' {
        $fake = Start-FakeComfyUi -Mode answer
        $p = $null
        try {
            $port = Get-FreeTestPort
            $folder = New-Build 'HEAD' $port
            Write-BuildConfig $folder @("Port = $port", "ComfyUi = @(@{ Name = 'Main'; Port = $($fake.Port) })")
            $p = Start-Build $folder $port
            Start-Sleep -Seconds 7   # past the slow sampler's first passes, so any reader would have asked by now
            $stats = Get-Stats $port
            @($stats.PSObject.Properties.Name) | Should -Not -Contain 'ai'
            Get-LogText $folder | Should -Match ('(?m) (INFO|WARN) startup: ' + [regex]::Escape('ComfyUi is used only on a workstation; ignored.') + '$')
            @($fake.Requests).Count | Should -Be 0 -Because 'the Server role never reads the AI server'
        } finally { Stop-Build $p; & $fake.Stop }
    }

    Context 'a Workstation test build with Main on the fake and Second on a closed port' {
        BeforeAll {
            $script:Fake = Start-FakeComfyUi -Mode answer -Queue 0
            $script:ClosedPort = Get-FreeTestPort
            $script:WsPort = Get-FreeTestPort
            $script:WsData = Join-Path (New-TestDataPath) 'data'
            New-Item -ItemType Directory $WsData | Out-Null
            $script:WsFolder = Join-Path (New-TestDataPath) 'copy'
            $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $WsFolder, '-Port', "$WsPort", '-DataPath', $WsData)
            if ($r.ExitCode -ne 0) { throw "New-TestBuild failed: $($r.Output)" }
            Write-BuildConfig $WsFolder @("Port = $WsPort", "DataPath = '$($WsData.Replace("'", "''"))'", "Role = 'Workstation'",
                "ComfyUi = @(@{ Name = 'Main'; Port = $($Fake.Port) }, @{ Name = 'Second'; Port = $ClosedPort })")
            $script:WsProcess = Start-Build $WsFolder $WsPort
        }
        AfterAll {
            Stop-Build $WsProcess
            if ($Fake) { & $Fake.Stop }
        }

        It 'T93-17 the startup log has the probe line of each entry: answering (ComfyUI and its version) and not answering (off or starting)' {
            $log = Get-LogText $WsData
            $log | Should -Match ('(?m) (INFO|WARN) startup: ' + [regex]::Escape("AI server 'Main': ComfyUI on 127.0.0.1:$($Fake.Port), answering (ComfyUI $ComfyVersion)") + '$')
            $log | Should -Match ('(?m) (INFO|WARN) startup: ' + [regex]::Escape("AI server 'Second': ComfyUI on 127.0.0.1:$ClosedPort, not answering (off or starting)") + '$')
        }

        It 'T93-14 idle, working at queue 1, idle at 0, not-answering within 30 s of the fake stopping; only the two GETs; no CANARY anywhere' {
            $row = Wait-AiState $WsPort 'Main' 'idle' 30
            $row.queue | Should -Be 0
            $row.holds | Should -Be $ComfyHolds
            $row.version | Should -BeExactly $ComfyVersion
            (Get-AiRow $WsPort 'Second').state | Should -BeIn @('off', 'starting') -Because 'Second has never answered'
            & $Fake.SetQueue 1
            (Wait-AiState $WsPort 'Main' 'working' 20).queue | Should -Be 1
            & $Fake.SetQueue 0
            $null = Wait-AiState $WsPort 'Main' 'idle' 20
            $sw = [Diagnostics.Stopwatch]::StartNew()
            & $Fake.Stop
            # The fake runs on Windows: with no WSL VM it is Off after the misses (rule 5a); with a VM up, Not answering.
            $null = Wait-AiState $WsPort 'Main' @('off', 'not-answering') 40
            $sw.Elapsed.TotalSeconds | Should -BeLessOrEqual 30 -Because 'three missed passes, 5 s apart, each at most a 300 ms connect check on the closed port'
            # The boundary, end to end: every request the fake saw was a plain GET of one of the two paths.
            $seen = @($Fake.Requests)
            @($seen | Where-Object { $_.Line -ceq 'GET /prompt HTTP/1.1' }).Count | Should -BeGreaterThan 0
            $odd = @($seen | Where-Object {
                $_.Line -cnotmatch '^GET /(system_stats|prompt) HTTP/1\.1$' -or $_.Host -cne "127.0.0.1:$($Fake.Port)" -or $_.ContentLength -or $_.TransferEncoding -or $_.BodyBytes -ne 0
            } | ForEach-Object { "$($_.Line) [Host $($_.Host)]" })
            $odd | Should -BeNullOrEmpty
            # Nothing the reader drops reaches /stats, the logs or any file under DataPath (after a clean stop, so every file is written and closed).
            (Invoke-TestRequest -Url "http://localhost:$WsPort/stats").Body | Should -Not -Match 'CANARY'
            $null = $WsProcess.Handle
            & cmd /c "`"$WsFolder\Stop SRRVRR.bat`"" | Out-Null
            $WsProcess.WaitForExit(15000) | Should -BeTrue
            $files = @(Get-ChildItem $WsData -Recurse -File)
            $files.Count | Should -BeGreaterThan 0
            @($files | Where-Object { [IO.File]::ReadAllText($_.FullName) -match 'CANARY' } | ForEach-Object { $_.FullName }) | Should -BeNullOrEmpty
        }
    }

    Context 'a Workstation test build whose AI server stops answering during a job' {
        BeforeAll {
            $script:JobFake = Start-FakeComfyUi -Mode answer -Queue 1
            $script:JobPort = Get-FreeTestPort
            $script:JobData = Join-Path (New-TestDataPath) 'data'
            New-Item -ItemType Directory $JobData | Out-Null
            $script:JobFolder = Join-Path (New-TestDataPath) 'copy'
            $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $JobFolder, '-Port', "$JobPort", '-DataPath', $JobData)
            if ($r.ExitCode -ne 0) { throw "New-TestBuild failed: $($r.Output)" }
            Write-BuildConfig $JobFolder @("Port = $JobPort", "DataPath = '$($JobData.Replace("'", "''"))'", "Role = 'Workstation'",
                "ComfyUi = @(@{ Name = 'Main'; Port = $($JobFake.Port) })")
            $script:JobProcess = Start-Build $JobFolder $JobPort
        }
        AfterAll {
            Stop-Build $JobProcess
            if ($JobFake) { & $JobFake.Stop }
        }

        It 'T93-11 working, then the fake stops: not-answering, and one ai-stopped-answering event reaches /stats events and the event log' {
            $null = Wait-AiState $JobPort 'Main' 'working' 30
            # A page asks for events with ?since=<the last id it has seen>; the first request gets none.
            $since = (Get-Stats $JobPort).lastEventId
            $sw = [Diagnostics.Stopwatch]::StartNew()
            & $JobFake.Stop
            $null = Wait-AiState $JobPort 'Main' @('off', 'not-answering') 40   # Off with no WSL VM (rule 5a)
            $rowSeconds = $sw.Elapsed.TotalSeconds
            $event = $null
            while (-not $event -and $sw.Elapsed.TotalSeconds -lt 60) {
                $event = @((Invoke-TestRequest -Url "http://localhost:$JobPort/stats?since=$since").Body | ConvertFrom-Json | ForEach-Object events) | Where-Object { $_ -and $_.type -eq 'ai-stopped-answering' } | Select-Object -First 1
                if (-not $event) { Start-Sleep -Milliseconds 250 }
            }
            Write-Host ("not-answering row after {0:N1} s; event in /stats after {1:N1} s" -f $rowSeconds, $sw.Elapsed.TotalSeconds)
            $event | Should -Not -BeNullOrEmpty -Because 'working to not-answering raises ai-stopped-answering'
            $event.data.name | Should -BeExactly 'Main'
            $event.banner | Should -BeTrue
            $event.logged | Should -BeTrue
            @(((Invoke-TestRequest -Url "http://localhost:$JobPort/stats?since=$since").Body | ConvertFrom-Json).events | Where-Object { $_.type -eq 'ai-stopped-answering' }).Count | Should -Be 1
            $logged = @(Get-ChildItem (Join-Path $JobData 'logs') -Filter 'events-*.jsonl' | Get-Content | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object type -eq 'ai-stopped-answering')
            $logged.Count | Should -Be 1
        }
    }
}
#endregion 93
#region 100 The 24-hour history on test builds (#100, test plan 6.14): state\history24\, the restart and the stop.
Describe 'T100-23 to T100-26 the 24-hour history on test builds' -Tag 'Smoke' {
    BeforeAll {
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated -and -not $env:GITHUB_ACTIONS) { throw 'Run the smoke tests without administrator: an elevated test copy would change the live SRRVRR''s firewall rule.' }
        Import-Module (Join-Path $Root 'modules\Control.psm1') -Force
        $script:OldServerLines = @('cpu', 'mem', 'gpu', 'rx', 'tx')
        $script:OldWorkstationLines = @('cpu', 'mem', 'gpu', 'rx', 'tx', 'vram', 'vramShared')
        function Get-NowMs { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
        function Get-LogLines([string]$Folder) { @(Get-ChildItem (Join-Path $Folder 'logs') -Filter 'srrvrr-*.log' | Get-Content) }
        # The log's lines while SRRVRR is writing it (a read that meets the writer counts as no lines yet).
        function Get-SharedLogLines([string]$Folder) {
            foreach ($f in @(Get-ChildItem (Join-Path $Folder 'logs') -Filter 'srrvrr-*.log')) { try { Read-SharedLines $f.FullName } catch { $null = $_ } }
        }
        function Get-Json([int]$Port, [string]$Path) { (Invoke-TestRequest -Url "http://localhost:$Port$Path").Body | ConvertFrom-Json }
        # Starts a copy the way Start SRRVRR.bat does, without waiting for it to answer.
        function Start-BuildProcess([string]$Folder) {
            $p = Start-Process $Exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Folder\SRRVRR.ps1`"" -WindowStyle Minimized -PassThru
            $null = $p.Handle
            $p
        }
    }

    It 'T100-23 an hour file with a header and rows within 20 s of serving; after a restart, range=1h holds the earlier samples, a gap and new ones; loading goes true then false; /stats p95 under 30 ms while a 24-hour folder loads' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $dayDir = Join-Path $folder 'state\history24'
        $p = Start-Build $folder $port
        $served = [Diagnostics.Stopwatch]::StartNew()
        try {
            $header = 't,' + (@(Get-BuildLineSet $folder $false) -join ',')
            $first = $null
            while (-not $first -and $served.Elapsed.TotalSeconds -lt 20) {
                $first = @(Get-DayRows $dayDir) | Select-Object -First 1
                if (-not $first) { Start-Sleep -Milliseconds 250 }
            }
            $first | Should -Not -BeNullOrEmpty -Because 'state\history24\<hour>.csv has a header and a row within 20 s of serving'
            Write-Host ("    T100-23: the first row was in {0} {1:N1} s after the copy answered" -f $first.File, $served.Elapsed.TotalSeconds)
            $now = Get-NowMs
            $first.File | Should -BeIn @((Get-DayFileName -TimeMs $now), (Get-DayFileName -TimeMs ($now - 3600000))) -Because 'the file is named for its UTC hour'
            (Read-SharedLines (Join-Path $dayDir $first.File))[0] | Should -BeExactly $header -Because 'the header is t and the build''s line set'
            while ($served.Elapsed.TotalSeconds -lt 35) { Start-Sleep -Milliseconds 500 }
            $null = Invoke-InChildPowerShell -File (Join-Path $folder 'SRRVRR.ps1') -Arguments @('-Stop')
            $p.WaitForExit(30000) | Should -BeTrue
        } finally { Stop-Build $p }
        $stoppedMs = Get-NowMs
        # A first start (no state\history24 yet) is not an error: nothing about the history is logged as ERROR or "couldn't".
        $firstLog = @(Get-SharedLogLines $folder)
        @($firstLog | Where-Object { $_ -match ' ERROR ' -and $_ -match 'history' }).Count | Should -Be 0 -Because ($firstLog -join "`n")
        @($firstLog | Where-Object { $_ -match 'couldn.t' -and $_ -match 'history' }).Count | Should -Be 0
        $before = @(Get-DayRows $dayDir)
        $before.Count | Should -BeGreaterOrEqual 2 -Because 'about 35 s of running finishes at least two 10-second samples'
        $cols = $header.Split(',').Count
        foreach ($r in $before) { $r.Line | Should -Match ('^\d+(,(-?\d+(\.\d+)?)?){' + ($cols - 1) + '}$') -Because 'a row is t and numbers only' }
        $firstBefore = [long]($before | Measure-Object T -Minimum).Minimum
        $lastBefore = [long]($before | Measure-Object T -Maximum).Maximum

        # A generated 24-hour folder near its 10 MB bound: a sample every 10 s in each of the 24 hours before the first
        # run's hour (an hour file the run wrote is left as it is), numbers in every column, then the hour's rows
        # again up to about 380 KB a file (repeats, as a clock stepped back could leave; the load skips them as out
        # of order). The size is what makes the load last long enough to be seen: about 0.4 s on the home server.
        $h0 = $firstBefore - ($firstBefore % 3600000)
        $fill = ',' + ((2..($cols - 1) | ForEach-Object { $_ % 7 + 1 }) -join ',')
        $made = 0
        for ($k = 1; $k -le 24; $k++) {
            $start = $h0 - $k * 3600000
            $path = Join-Path $dayDir (Get-DayFileName -TimeMs $start)
            if (Test-Path -LiteralPath $path) { continue }
            $rows = New-Object Text.StringBuilder
            for ($t = $start; $t -lt $start + 3600000; $t += 10000) { [void]$rows.Append($t).Append(',').Append(($t / 10000) % 90 + 5).Append($fill).Append("`n") }
            $sb = New-Object Text.StringBuilder
            [void]$sb.Append($header).Append("`n").Append($rows.ToString())
            while ($sb.Length + $rows.Length -le 380KB) { [void]$sb.Append($rows.ToString()) }
            [IO.File]::WriteAllText($path, $sb.ToString(), (New-Object Text.UTF8Encoding $false))
            $made++
        }
        $made | Should -BeGreaterOrEqual 23
        $folderBytes = (Get-ChildItem -LiteralPath $dayDir -File | Measure-Object Length -Sum).Sum
        $folderBytes | Should -BeLessThan 10MB -Because 'the folder stays inside its bound, so the cleanup at the start deletes none of it'
        # At least 20 s stopped: two whole 10-second windows with no sample, whatever the restart takes.
        while ((Get-NowMs) - $stoppedMs -lt 20000) { Start-Sleep -Milliseconds 250 }

        # The restart: ask the moment the log says it serves (the listener is up then, so the request waits in its
        # queue and is answered first thing), so the first answer comes while the folder is still loading. Asking
        # before that would not help: a refused connection to localhost takes Windows about 2 s to report.
        $servingBefore = @(Get-LogLines $folder | Where-Object { $_ -match 'INFO startup: serving at ' }).Count
        $p = Start-BuildProcess $folder
        try {
            $deadline = [DateTime]::UtcNow.AddSeconds(90)
            while (@(Get-SharedLogLines $folder | Where-Object { $_ -match 'INFO startup: serving at ' }).Count -le $servingBefore) {
                if ([DateTime]::UtcNow -gt $deadline) { throw 'the copy never logged serving at' }
                if ($p.HasExited) { throw "the copy exited early with code $($p.ExitCode)" }
                Start-Sleep -Milliseconds 10
            }
            $sinceServing = [Diagnostics.Stopwatch]::StartNew()
            $o = $null
            while (-not $o) {
                if ([DateTime]::UtcNow -gt $deadline) { throw 'the copy never answered /history?range=1h' }
                if ($p.HasExited) { throw "the copy exited early with code $($p.ExitCode)" }
                try { $r = Invoke-TestRequest -Url "http://localhost:$port/history?range=1h"; if ($r.Status -eq 200) { $o = $r.Body | ConvertFrom-Json } }
                catch { Start-Sleep -Milliseconds 20 }
            }
            $firstAnswerMs = $sinceServing.Elapsed.TotalMilliseconds
            $loading = New-Object System.Collections.Generic.List[bool]
            $loading.Add([bool]$o.loading)
            foreach ($i in 1..2) { $null = Invoke-TestRequest -Url "http://localhost:$port/stats" }   # the first requests compile the code path
            $sw = New-Object Diagnostics.Stopwatch
            $stats = foreach ($i in 1..20) {
                $sw.Restart(); $s = Invoke-TestRequest -Url "http://localhost:$port/stats"; $sw.Stop()
                $s.Status | Should -Be 200
                $sw.Elapsed.TotalMilliseconds
            }
            $loading.Add([bool](Get-Json $port '/history?range=1h').loading)
            $statsDuring = $loading[1]
            while ($loading[$loading.Count - 1] -and [DateTime]::UtcNow -lt $deadline) {
                Start-Sleep -Milliseconds 100
                $loading.Add([bool](Get-Json $port '/history?range=1h').loading)
            }
            $seq = (($loading | ForEach-Object { if ($_) { 't' } else { 'f' } }) -join '') -replace '(.)\1*', '$1'
            $p95 = @($stats | Sort-Object)[[int][Math]::Ceiling(0.95 * @($stats).Count) - 1]
            Write-Host ("    T100-23: {0:N0} bytes generated; first answer {1:N0} ms after the serving line; loading {2} over {3} answers; /stats p95 {4:N1} ms (still loading after them: {5})" -f $folderBytes, $firstAnswerMs, $seq, $loading.Count, $p95, $statsDuring)
            # loading goes from true to false, once. Whether an answer still sees true is a race the copy usually,
            # not always, loses to its own load (about 0.4 s against about 0.5 s to the first answer here), so the
            # true part is pinned by the log: the load ends after the copy serves, and every answer until then says
            # loading. When an answer did see true, the sequence shows it.
            $seq | Should -Match '^t?f$' -Because "loading ends false and never comes back (seen: $seq)"
            $logUntil = [DateTime]::UtcNow.AddSeconds(10)   # the line is written within a second of the load ending
            do {
                $log = @(Get-SharedLogLines $folder)
                $servedAt = [Array]::FindLastIndex([string[]]$log, [Predicate[string]] { param($l) $l -match 'INFO startup: serving at ' })
                $loadedAt = [Array]::FindLastIndex([string[]]$log, [Predicate[string]] { param($l) $l -match '24-hour history loaded: \d+ samples from \d+ files' })
                if ($loadedAt -gt $servedAt) { break }
                Start-Sleep -Milliseconds 250
            } while ([DateTime]::UtcNow -lt $logUntil)
            $loadedAt | Should -BeGreaterThan $servedAt -Because 'the 24-hour folder is loaded after the copy serves, so it served with loading true'
            [regex]::Match($log[$loadedAt], 'loaded: (\d+) samples from (\d+) files').Groups[1].Value -as [int] | Should -BeGreaterThan 8000 -Because $log[$loadedAt]
            if (-not $env:GITHUB_ACTIONS) { $p95 | Should -BeLessThan 30 -Because '/stats stays fast while the folder loads' }

            # The generated day is in the store: range=24h has a reading in nearly every bucket before the first run.
            $day = Get-Json $port '/history?range=24h'
            $filled = @(@($day.lines.cpu) | Where-Object { $null -ne $_ }).Count
            Write-Host "    T100-23: range=24h has $filled of $(@($day.lines.cpu).Count) buckets filled"
            $filled | Should -BeGreaterThan 800 -Because 'the generated 24-hour folder was loaded'

            # range=1h: the first run's samples, the gap while it was stopped, then (soon) new samples.
            $gapT = $lastBefore + 10000
            $until = [DateTime]::UtcNow.AddSeconds(40)
            do {
                $o = Get-Json $port '/history?range=1h'
                $cpu = @($o.lines.cpu); $b = [long]$o.bucketMs; $from = [long]$o.fromMs
                $gapAt = [int][Math]::Floor(($gapT - $from) / $b)
                $new = @(for ($i = $gapAt + 1; $i -lt $cpu.Count; $i++) { if ($null -ne $cpu[$i]) { $i } })
                if ($new.Count) { break }
                Start-Sleep -Seconds 1
            } while ([DateTime]::UtcNow -lt $until)
            $b | Should -Be 10000
            foreach ($r in $before) {
                $at = [int][Math]::Floor(($r.T - $from) / $b)
                $at | Should -BeGreaterOrEqual 0 -Because "the first run's sample at $($r.T) is in the last hour"
                $null -ne $cpu[$at] | Should -BeTrue -Because "the first run's sample at $($r.T) is back after the restart"
            }
            $null -eq $cpu[$gapAt] | Should -BeTrue -Because 'the time it was stopped is a gap'
            $new.Count | Should -BeGreaterThan 0 -Because 'new samples follow the gap'
        } finally { Stop-Build $p }
    }

    It 'T100-23 a state\history24 that is a file, not a folder: the copy serves, the log has history errors once, and history-save-failed is an event' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        New-Item -ItemType Directory -Force -Path (Join-Path $folder 'state') | Out-Null
        [IO.File]::WriteAllText((Join-Path $folder 'state\history24'), 'in the way')
        $p = Start-Build $folder $port
        try {
            (Invoke-TestRequest -Url "http://localhost:$port/stats").Status | Should -Be 200
            $found = $false; $until = [DateTime]::UtcNow.AddSeconds(40)
            while (-not $found -and [DateTime]::UtcNow -lt $until) {
                $ev = (Invoke-TestRequest -Url "http://localhost:$port/events?days=1").Body
                $found = $ev -match 'history-save-failed'
                if (-not $found) { Start-Sleep -Milliseconds 500 }
            }
            $found | Should -BeTrue -Because 'the failed write raised history-save-failed'
            Start-Sleep -Seconds 3   # a failure that lasts must not be logged again every second
            $errLines = @(Get-SharedLogLines $folder | Where-Object { $_ -match ' ERROR ' -and $_ -match 'history' })
            $errLines.Count | Should -Be 1 -Because ($errLines -join "`n")
            (Invoke-TestRequest -Url "http://localhost:$port/stats").Status | Should -Be 200
        } finally { Stop-Build $p }
    }

    It 'T100-24 /history with no query from a Server and a Workstation build: every v0.10.0 line, plus exactly the build''s new lines' {
        foreach ($role in 'Server', 'Workstation') {
            $ws = $role -eq 'Workstation'
            $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
            if ($ws) { [IO.File]::WriteAllText((Join-Path $folder 'SRRVRR.config.psd1'), "@{`r`n    Port = $port`r`n    Role = 'Workstation'`r`n}`r`n") }
            $p = Start-Build $folder $port
            try {
                $r = Invoke-TestRequest -Url "http://localhost:$port/history"
                $r.Status | Should -Be 200 -Because $role
                $o = $r.Body | ConvertFrom-Json
                $o.version | Should -Be 1 -Because $role
                $o.stepMs | Should -Be 1000 -Because $role
                $names = @($o.lines.PSObject.Properties.Name)
                $old = if ($ws) { $OldWorkstationLines } else { $OldServerLines }
                $expected = @(Get-BuildLineSet $folder $ws)
                Write-Host "    T100-24: the $role build has $($names -join ', '); its line set is $($expected -join ', ')"
                @($old | Where-Object { $names -cnotcontains $_ }) | Should -BeNullOrEmpty -Because "every v0.10.0 $role line stays"
                $names | Should -BeExactly $expected -Because "the $role build's new lines are exactly its line set's"
                foreach ($n in $names) { @($o.lines.$n).Count | Should -Be 900 -Because "$role $n" }
            } finally { Stop-Build $p }
        }
    }

    It 'T100-26 a build that runs 30 s and is stopped has its last finished sample in the file, and the log says stopped: requested' {
        $port = Get-FreeTestPort; $folder = New-Build 'HEAD' $port
        $p = Start-Build $folder $port
        try {
            Start-Sleep -Seconds 30
            # The stop goes just after a 10-second mark: the window that closed there waits in Pending for up to a
            # second (until the next once-a-second write), so most runs it is the stop saver that writes it. The
            # stop is the same named event -Stop sets, sent directly so it can be timed.
            $mark = [long]([Math]::Ceiling((Get-NowMs) / 10000.0) * 10000)
            while ((Get-NowMs) -lt $mark + 400) { Start-Sleep -Milliseconds 10 }
            $signalMs = Get-NowMs
            Send-StopSignal -Name (Get-StopEventName -Folder $folder -Elevated $elevated) | Should -BeTrue
            $p.WaitForExit(30000) | Should -BeTrue
            $p.ExitCode | Should -Be 0
        } finally { Stop-Build $p }
        $lastFinished = $signalMs - ($signalMs % 10000) - 10000
        $rows = @(Get-DayRows (Join-Path $folder 'state\history24'))
        $rows.Count | Should -BeGreaterOrEqual 2 -Because '30 s of running finishes at least two samples'
        $ts = @($rows | ForEach-Object T)
        for ($i = 1; $i -lt $ts.Count; $i++) { $ts[$i] | Should -BeGreaterThan $ts[$i - 1] -Because 'rows are in time order, none twice' }
        $ts[$ts.Count - 1] | Should -Be $lastFinished -Because 'the window that ended just before the stop is in the file'
        (Get-LogLines $folder)[-1] | Should -Match 'INFO srrvrr: stopped: requested \(exit 0\)$'
    }
}
#endregion 100
