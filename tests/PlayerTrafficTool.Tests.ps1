# tools\Measure-PlayerTraffic.ps1: the recorder for one evening on the server (session reports, D6). Only its pure parts:
# what it writes from the log, and how it sorts gaps. The trace itself is the evening's own check.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    . (Join-Path (Get-RepoRoot) 'tools\Measure-PlayerTraffic.ps1') -LoadOnly
}

Describe 'The recorder' {
    It 'T181-01 masks IDs, names, numbers and addresses the same way each time' {
        $m = New-LineMasker
        $m.Mask('12/27/2026 20:00:00: Got connection SteamID 76561198000000001') | Should -Be '12/27/2026 20:00:00: Got connection SteamID player 1'
        $m.Mask('12/27/2026 20:00:09: Got character ZDOID from Ragnar : 111:1') | Should -Be '12/27/2026 20:00:09: Got character ZDOID from name 1 : number 1:1'
        $m.Mask('12/27/2026 20:05:00: Got character ZDOID from Ragnar : 0:0') | Should -Be '12/27/2026 20:05:00: Got character ZDOID from name 1 : 0:0'
        $m.Mask('12/27/2026 20:06:00: Got character ZDOID from Ivar : -222:7') | Should -Be '12/27/2026 20:06:00: Got character ZDOID from name 2 : number 2:7'
        $m.Mask('12/27/2026 20:09:00: Closing socket 76561198000000001') | Should -Be '12/27/2026 20:09:00: Closing socket player 1'
        $m.Mask('12/27/2026 20:09:01: ZRpc timeout detected 203.0.113.7') | Should -Be '12/27/2026 20:09:01: ZRpc timeout detected address 1'
        $m.Mask('12/27/2026 20:09:02: Disconnected Ragnar 76561198000000002') | Should -Be '12/27/2026 20:09:02: Disconnected name 1 player 2'
    }
    It 'T181-02 drops every line that is not on the list' {
        (New-LineMasker).Mask('12/27/2026 20:00:00: Loading world secretname password hunter2') | Should -BeNullOrEmpty
        (New-LineMasker).Mask('') | Should -BeNullOrEmpty
    }
    It 'T181-03 puts a gap in the right bucket at each edge' {
        249, 250, 999.9, 1000, 2000, 5000, 5001 | ForEach-Object { Get-GapBucket $_ } |
            Should -Be '<250', '250-1000', '250-1000', '1000-2000', '2000-5000', '2000-5000', '>5000'
    }
    It 'T181-03 counts packets and silences for each address' {
        $t = 1798402500000
        [SrrTrafficProbe]::Note(1, 1, $t, $true)
        [SrrTrafficProbe]::Note(1, 1, $t + 100, $true)
        [SrrTrafficProbe]::Note(1, 1, $t + 600, $false)     # sent by the server: never ends a silence
        [SrrTrafficProbe]::Note(1, 1, $t + 3100, $true)
        [SrrTrafficProbe]::Note(2, 1, $t + 3200, $true)
        $a, $b = [SrrTrafficProbe]::Peers() | Sort-Object Number
        $a.In, $a.Out, $b.In | Should -Be 3, 1, 1
        $a.Buckets | Should -Be 1, 0, 0, 1, 0
        @($a.Silences).Count | Should -Be 1
        $a.Silences[0] | Should -Be ($t + 100), 3000
        $b.Address | Should -Be $a.Address
    }
    It 'T181-52 looks for valheim_server by name unless the tests give a process ID' {
        Mock Get-Process { if ($Name) { [pscustomobject]@{ Id = 11 }; [pscustomobject]@{ Id = 12 } } else { [pscustomobject]@{ Id = $Id[0] } } }
        @(Get-RecordedProcess 0).Id | Should -Be 11
        Should -Invoke Get-Process -Times 1 -Exactly -ParameterFilter { $Name -eq 'valheim_server' }
        @(Get-RecordedProcess 77).Id | Should -Be 77
        Should -Invoke Get-Process -Times 1 -Exactly -ParameterFilter { $Name }
    }
    It 'T181-03 says what it saw when no address turns up on the game port' {
        [SrrTrafficProbe]::Elsewhere(59, 0); [SrrTrafficProbe]::Elsewhere(43, 50123); [SrrTrafficProbe]::Elsewhere(43, 50123); [SrrTrafficProbe]::Elsewhere(42, 50200)
        [SrrTrafficProbe]::ElsewhereText() | Should -Be 'Valheim packets not on the game port: 1 over IPv6, 3 over IPv4 (its busiest other ports: 50123 with 2, 50200 with 1).'
    }
}

# The whole evening in 20 seconds, on the CI runner: a stand-in server (a plain PowerShell script that echoes on a port,
# followed with -ProcessId; never a renamed copy of powershell.exe, which antivirus rightly treats as malware), packets
# with a silence in them, a log that grows, and the real script beside it.
Describe 'The recorder on Windows' -Tag 'Elevated' {
    It 'T181-40 records a player''s packets, a silence and the log, end to end' {
        $dir = Join-Path $TestDrive 'evening'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $log = Join-Path $dir 'console.log'; $out = Join-Path $dir 'traffic.txt'
        Set-Content -LiteralPath $log -Value '12/27/2026 19:00:00: Got connection SteamID 76561198000000009'
        $port = 24560
        $echo = Join-Path $dir 'echo-server.ps1'
        Set-Content -LiteralPath $echo -Value "`$u = New-Object Net.Sockets.UdpClient $port; `$from = New-Object Net.IPEndPoint ([Net.IPAddress]::Any), 0; while (`$true) { `$b = `$u.Receive([ref]`$from); [void]`$u.Send(`$b, `$b.Length, `$from) }"
        $client = $null
        $fake = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$echo`"" -PassThru -WindowStyle Hidden
        try {
            $deadline = [DateTime]::UtcNow.AddSeconds(20)
            while (@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveUdpListeners() | Where-Object Port -eq $port).Count -eq 0 -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 200 }
            $script = Join-Path (Get-RepoRoot) 'tools\Measure-PlayerTraffic.ps1'
            $rec = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$script`"", '-LogFile', "`"$log`"", '-Port', $port, '-Hours', '0.004', '-OutFile', "`"$out`"", '-ProcessId', $fake.Id -PassThru -WindowStyle Hidden
            $null = $rec.Handle
            $deadline = [DateTime]::UtcNow.AddSeconds(30)
            while (-not (Test-Path -LiteralPath $out) -and -not $rec.HasExited -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 200 }
            Test-Path -LiteralPath $out | Should -BeTrue -Because 'the file is written at the start'
            Start-Sleep -Seconds 3
            Add-Content -LiteralPath $log -Value '12/27/2026 20:00:00: Got connection SteamID 76561198000000001'
            $client = New-Object Net.Sockets.UdpClient
            $client.Connect('127.0.0.1', $port)
            foreach ($burst in 1, 2) {
                1..20 | ForEach-Object { [void]$client.Send([byte[]](1..50), 50); Start-Sleep -Milliseconds 50 }
                if ($burst -eq 1) { Start-Sleep -Milliseconds 1500 }
            }
            $rec.WaitForExit(40000) | Should -BeTrue
        } finally {
            if ($client) { $client.Close() }
            Stop-Process -Id $fake.Id -Force -ErrorAction SilentlyContinue
        }
        $text = [IO.File]::ReadAllText($out)
        Write-Host $text
        $rec.ExitCode | Should -Be 0
        $text | Should -Match 'Valheim: running\. Its log: read\.'
        $text | Should -Match 'Addresses that sent 10 packets or more: 1\.'
        $text | Should -Match 'Address 1: .* 40 packets in, 40 out'
        $text | Should -Match '  silent at \d\d:\d\d:\d\d for [12](\.\d)? s'
        $text | Should -Match 'Log:\r?\n  12/27/2026 20:00:00: Got connection SteamID player 1\r?\n$'
        $text | Should -Not -Match '7656119|127\.0\.0\.1'
    }
}
