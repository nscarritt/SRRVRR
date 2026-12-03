# Test copies keep to ports 8190-8199 and every copy refuses a taken port (#107).
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    $script:Root = Get-RepoRoot
    Import-Module (Join-Path $Root 'modules\Settings.psm1') -Force
    function Get-CaughtError([scriptblock]$Code) { try { & $Code; $null } catch { $_.Exception } }
}

Describe 'T107-01 the ports a test copy may use' {
    It 'T107-01 a test copy accepts 8190 to 8199' {
        foreach ($port in 8190..8199) { Get-CaughtError { Test-SrrCopyPort -Kind test -Port $port } | Should -BeNullOrEmpty -Because "$port" }
    }
    It 'T107-01 a test copy refuses 8091, 8099, 8189, 8200 and 80 as a settings error naming the range and the port' {
        foreach ($port in 8091, 8099, 8189, 8200, 80) {
            $e = Get-CaughtError { Test-SrrCopyPort -Kind test -Port $port }
            $e | Should -BeOfType ([SrrSettingsException]) -Because "$port"
            $e.Message | Should -Match "8190 to 8199.*\(it is $port\)"
            Get-SrrExitCode $e | Should -Be 2
        }
    }
    It 'T107-01 the live copy is not limited: 8099, 8090 and 8091 pass' {
        foreach ($port in 8090, 8091, 8099, 9000) { Get-CaughtError { Test-SrrCopyPort -Kind live -Port $port } | Should -BeNullOrEmpty -Because "$port" }
    }
    It 'T107-01 a folder with TESTBUILD.txt is a test copy' {
        $f = New-TestDataPath
        Import-Module (Join-Path $Root 'modules\Control.psm1') -Force
        Get-SrrCopyKind -Folder $f | Should -Be 'live'
        Set-Content (Join-Path $f 'TESTBUILD.txt') 'x'
        Get-SrrCopyKind -Folder $f | Should -Be 'test'
        Remove-TestDataPath $f
    }
}

Describe 'T107-02 a taken port is a refusal' {
    It 'T107-02 a port with a listener is refused: exit 3 and "port N is already in use by another program"' {
        $e = Get-CaughtError { Assert-SrrPortFree -Port 8199 -Listening @(80, 8199, 445) }
        $e | Should -BeOfType ([SrrRefusalException])
        $e.Message | Should -Be 'port 8199 is already in use by another program'
        Get-SrrExitCode $e | Should -Be 3
        Get-SrrStopReason $e | Should -Be 'refused: port 8199 is already in use by another program'
    }
    It 'T107-02 a port with no listener, and a machine with no listeners at all, pass' {
        Get-CaughtError { Assert-SrrPortFree -Port 8199 -Listening @(80, 445) } | Should -BeNullOrEmpty
        Get-CaughtError { Assert-SrrPortFree -Port 8199 -Listening @() } | Should -BeNullOrEmpty
        Get-CaughtError { Assert-SrrPortFree -Port 8199 } | Should -BeNullOrEmpty
    }
    It 'T107-02 a real listener on a port is seen by the check SRRVRR.ps1 makes' {
        $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0
        $l.Start()
        try {
            $port = $l.LocalEndpoint.Port
            $listening = @([System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object { [int]$_.Port })
            (Get-CaughtError { Assert-SrrPortFree -Port $port -Listening $listening }).Message | Should -Match "port $port is already in use"
        } finally { $l.Stop() }
    }
}

Describe 'T107-03 SRRVRR.ps1 makes both checks before it opens anything' {
    It 'T107-03 the main script checks the copy kind and the taken port right after the settings and the version' {
        $text = [IO.File]::ReadAllText((Join-Path $Root 'SRRVRR.ps1'))
        $i = $text.IndexOf('Test-SrrCopyPort -Kind $copyKind -Port $settings.Port')
        $j = $text.IndexOf('Assert-SrrPortFree -Port $settings.Port')
        $k = $text.IndexOf('Resolve-DataPath')
        $i | Should -BeGreaterThan 0
        $j | Should -BeGreaterThan $i
        $k | Should -BeGreaterThan $j -Because 'a refused copy must not have opened the data folder or its lock'
    }
}

Describe 'T107-08 New-TestBuild.ps1 and the port helper' -Tag 'Integration' {
    It 'T107-08 refuses a port outside 8190-8199 and writes nothing' {
        foreach ($port in '8091', '8099', '8200') {
            $dest = Join-Path (New-TestDataPath) 'copy'
            $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $dest, '-Port', $port)
            $r.ExitCode | Should -Be 1 -Because $port
            $r.Output | Should -Match '8190 to 8199'
            Test-Path $dest | Should -BeFalse
        }
    }
    It 'T107-08 with no -Port the copy gets 8199, the shadow of production 8099' {
        $dest = Join-Path (New-TestDataPath) 'copy'
        $r = Invoke-InChildPowerShell -File (Join-Path $Root 'tools\New-TestBuild.ps1') -Arguments @('-Ref', 'HEAD', '-Destination', $dest)
        $r.ExitCode | Should -Be 0 -Because $r.Output
        (Import-PowerShellDataFile (Join-Path $dest 'SRRVRR.config.psd1')).Port | Should -Be 8199
    }
    It 'T107-08 Get-FreeTestPort gives ports from 8190 to 8199, never the same one twice in a row, and skips a taken one' {
        $a = Get-FreeTestPort; $b = Get-FreeTestPort
        $a | Should -BeIn (8190..8199); $b | Should -BeIn (8190..8199); $b | Should -Not -Be $a
        $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Any), $a
        try { $l.Start(); foreach ($i in 1..12) { Get-FreeTestPort | Should -Not -Be $a } } finally { $l.Stop() }
    }
}
