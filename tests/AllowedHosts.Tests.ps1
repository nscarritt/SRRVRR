# AllowedHostNames: names a reverse proxy (such as `tailscale serve`) puts in the Host and Origin headers.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Maintenance.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Web.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Settings.psm1') -Force
    $script:Id = @{ Names = @('SRRVRR'); Addresses = @('203.0.113.10'); ProxyNames = @('alexandria.tail1234.ts.net') }
    $script:NoProxy = @{ Names = @('SRRVRR'); Addresses = @('203.0.113.10') }
}

Describe 'AllowedHostNames' {
    It 'T112-01 the Host check allows a listed name with no port, in any case, and nothing else' {
        Test-HostAllowed -HostHeader 'alexandria.tail1234.ts.net' -Port 8099 -Identity $Id | Should -BeTrue
        Test-HostAllowed -HostHeader 'ALEXANDRIA.tail1234.TS.net' -Port 8099 -Identity $Id | Should -BeTrue
        Test-HostAllowed -HostHeader 'alexandria.tail1234.ts.net:4444' -Port 8099 -Identity $Id | Should -BeFalse
        Test-HostAllowed -HostHeader 'evil.example' -Port 8099 -Identity $Id | Should -BeFalse
        Test-HostAllowed -HostHeader 'alexandria.tail1234.ts.net.' -Port 8099 -Identity $Id | Should -BeFalse
        Test-HostAllowed -HostHeader 'x.alexandria.tail1234.ts.net' -Port 8099 -Identity $Id | Should -BeFalse
    }
    It 'T112-02 with no listed names the Host check is unchanged' {
        Test-HostAllowed -HostHeader 'alexandria.tail1234.ts.net' -Port 8099 -Identity $NoProxy | Should -BeFalse
        Test-HostAllowed -HostHeader 'SRRVRR:8099' -Port 8099 -Identity $NoProxy | Should -BeTrue
        Test-HostAllowed -HostHeader 'SRRVRR:8099' -Port 8099 -Identity $Id | Should -BeTrue
    }
    It 'T112-03 the Origin check allows https or http for a listed name with no port, and nothing else' {
        $h = @{ 'X-SRRVRR' = '1'; 'Content-Type' = 'application/json' }
        foreach ($o in 'https://alexandria.tail1234.ts.net', 'http://alexandria.tail1234.ts.net', 'https://ALEXANDRIA.tail1234.ts.net') {
            (Test-MaintenanceRequest -Headers ($h + @{ Origin = $o }) -Identity $Id -Port 8099).Ok | Should -BeTrue -Because $o
        }
        foreach ($o in 'https://alexandria.tail1234.ts.net:8443', 'https://evil.example', 'https://alexandria.tail1234.ts.net.evil.example', 'https://alexandria.tail1234.ts.net/x') {
            (Test-MaintenanceRequest -Headers ($h + @{ Origin = $o }) -Identity $Id -Port 8099).Ok | Should -BeFalse -Because $o
        }
        (Test-MaintenanceRequest -Headers ($h + @{ Origin = 'https://alexandria.tail1234.ts.net' }) -Identity $NoProxy -Port 8099).Ok | Should -BeFalse
    }
    It 'T112-04 Get-HostIdentity carries the listed names' {
        (Get-HostIdentity -ProxyNames 'a.example.com').ProxyNames | Should -Be @('a.example.com')
        @((Get-HostIdentity).ProxyNames).Count | Should -Be 0
    }
    It 'T112-05 the setting takes up to 8 DNS names, and refuses a scheme, a port, a path, an address, a trailing dot or a bad type' {
        $s = Get-SrrDefaultSettings
        { Test-SrrSettings $s } | Should -Not -Throw
        $s.AllowedHostNames = @('alexandria.tail1234.ts.net', 'srrvrr.example.com')
        { Test-SrrSettings $s } | Should -Not -Throw
        foreach ($bad in 'https://a.example.com', 'a.example.com:443', 'a.example.com/x', '10.0.0.5', 'a.example.com.', 'localhost', 'a b.example.com', '') {
            $s.AllowedHostNames = @($bad)
            { Test-SrrSettings $s } | Should -Throw '*AllowedHostNames*' -Because "'$bad'"
        }
        $s.AllowedHostNames = 'a.example.com'
        { Test-SrrSettings $s } | Should -Throw '*AllowedHostNames*'
        $s.AllowedHostNames = @(1..9 | ForEach-Object { "h$_.example.com" })
        { Test-SrrSettings $s } | Should -Throw '*AllowedHostNames*'
    }
}
