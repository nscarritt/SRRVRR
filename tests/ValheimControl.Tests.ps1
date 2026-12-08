# modules\ValheimControl.psm1 and POST /valheim: the Valheim Start and Stop buttons' server side.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Maintenance.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimControl.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Web.psm1') -Force
    $script:Token = 'abcdefghijklmnopqrstuvwxyz012345'
    $script:Identity = @{ Names = @('SRRVRR'); Addresses = @('203.0.113.10') }
    $script:Folder = Join-Path (New-TestDataPath) 'ServerApps'
    New-Item -ItemType Directory -Force -Path $Folder | Out-Null
    Set-Content -LiteralPath (Join-Path $Folder 'Start-ServerApps.ps1') -Value '# fake'
    Set-Content -LiteralPath (Join-Path $Folder 'Stop-ServerApps.ps1') -Value '# fake'
    $script:Now = [DateTimeOffset]::new(2026, 1, 5, 12, 0, 0, [TimeSpan]::Zero)
    function script:Get-Headers([hashtable]$Change = @{}) {
        $h = @{ 'Host' = 'SRRVRR:8091'; 'X-SRRVRR' = '1'; 'Content-Type' = 'application/json'; 'Origin' = 'http://SRRVRR:8091'; 'X-SRRVRR-Token' = $Token }
        foreach ($k in $Change.Keys) { if ($null -eq $Change[$k]) { $h.Remove($k) } else { $h[$k] = $Change[$k] } }
        $h
    }
    # Runs one request; $Launched collects what would have been started.
    function script:Send([hashtable]$Headers, [string]$Body = '{"action":"start"}', [bool]$Busy = $false, [string]$Tok = $Token, $Limiter = $null) {
        $script:Launched = New-Object System.Collections.Generic.List[object]
        $l = $Launched
        if (-not $Limiter) { $Limiter = New-RateLimiter -Clock { $script:Now } }
        Invoke-ValheimControl -Headers $Headers -Body $Body -Address '203.0.113.7' -Token $Tok -Folder $Folder -Identity $Identity -Port 8091 `
            -Limiter $Limiter -Busy { $Busy }.GetNewClosure() -Launch { param($c) $l.Add($c) }.GetNewClosure()
    }
}

Describe 'Invoke-ValheimControl' {
    It 'T111-02 a good start request runs Start-ServerApps.ps1 for Valheim only, with no pause' {
        $r = Send (Get-Headers)
        $r.Status | Should -Be 202
        $Launched.Count | Should -Be 1
        $Launched[0].Arguments | Should -Contain '-App'
        $Launched[0].Arguments[($Launched[0].Arguments.IndexOf('-App') + 1)] | Should -Be 'Valheim'
        $Launched[0].Arguments | Should -Contain '-NoPause'
        $Launched[0].Script | Should -BeLike '*Start-ServerApps.ps1'
        $r.Run.action | Should -Be 'start'
    }
    It 'T111-03 stop runs Stop-ServerApps.ps1' {
        (Send (Get-Headers) '{"action":"stop"}').Status | Should -Be 202
        $Launched[0].Script | Should -BeLike '*Stop-ServerApps.ps1'
    }
    It 'T111-04 no token set means 404 and nothing runs' {
        (Send (Get-Headers) -Tok '').Status | Should -Be 404
        $Launched.Count | Should -Be 0
    }
    It 'T111-05 a wrong or missing token is 401, nothing runs, and it is recorded as refused' {
        $r = Send (Get-Headers @{ 'X-SRRVRR-Token' = 'wrong' })
        $r.Status | Should -Be 401; $r.Run.action | Should -Be 'refused'
        (Send (Get-Headers @{ 'X-SRRVRR-Token' = $null })).Status | Should -Be 401
        $Launched.Count | Should -Be 0
    }
    It 'T111-06 the header, content type and origin guard still applies (403)' {
        (Send (Get-Headers @{ 'X-SRRVRR' = $null })).Status | Should -Be 403
        (Send (Get-Headers @{ 'Content-Type' = 'text/plain' })).Status | Should -Be 403
        (Send (Get-Headers @{ 'Origin' = 'http://evil.example' })).Status | Should -Be 403
        (Send (Get-Headers @{ 'Origin' = $null })).Status | Should -Be 403
        $Launched.Count | Should -Be 0
    }
    It 'T111-07 only {"action":"start"} or {"action":"stop"} is accepted (400)' {
        foreach ($b in '', 'nope', '{}', '{"action":"restart"}', '{"action":"start","app":"Plex"}', '{"action":5}', '[]') {
            (Send (Get-Headers) $b).Status | Should -Be 400 -Because "body '$b'"
        }
        $Launched.Count | Should -Be 0
    }
    It 'T111-08 a run still going is 409; the rate limit is 429' {
        (Send (Get-Headers) -Busy $true).Status | Should -Be 409
        $lim = New-RateLimiter -Clock { $script:Now } -PerAddressSeconds 20
        (Send (Get-Headers) -Limiter $lim).Status | Should -Be 202
        (Send (Get-Headers) -Limiter $lim).Status | Should -Be 429
    }
    It 'T111-09 a missing script is 500 and a failing launch is 500, with no secret in the message' {
        $empty = Join-Path (New-TestDataPath) 'none'
        New-Item -ItemType Directory -Force -Path $empty | Out-Null
        $r = Invoke-ValheimControl -Headers (Get-Headers) -Body '{"action":"start"}' -Address 'a' -Token $Token -Folder $empty -Identity $Identity -Port 8091 `
            -Limiter (New-RateLimiter -Clock { $script:Now }) -Busy { $false } -Launch { }
        $r.Status | Should -Be 500
        $r2 = Invoke-ValheimControl -Headers (Get-Headers) -Body '{"action":"start"}' -Address 'a' -Token $Token -Folder $Folder -Identity $Identity -Port 8091 `
            -Limiter (New-RateLimiter -Clock { $script:Now }) -Busy { $false } -Launch { throw 'no powershell' }
        $r2.Status | Should -Be 500
        ($r.Body.error + $r2.Body.error) | Should -Not -BeLike "*$Token*"
    }
    It 'T111-10 Test-TokenEqual compares the whole text' {
        Test-TokenEqual $Token $Token | Should -BeTrue
        Test-TokenEqual ($Token + 'x') $Token | Should -BeFalse
        Test-TokenEqual 'abc' $Token | Should -BeFalse
        Test-TokenEqual '' $Token | Should -BeFalse
    }
}

Describe 'POST /valheim through the router' {
    BeforeAll {
        $script:Ctx = @{ State = @{ ready = $true }; WebRoot = (Join-Path (New-TestDataPath) 'web'); Identity = $Identity; Port = 8091
            Clock = { $script:Now }; LogError = { }; BootTime = $Now }
    }
    It 'T111-11 404 when the buttons are off, 405 for a GET, and the handler answer when on' {
        (Invoke-SrrRoute -Method POST -Path '/valheim' -Query @{} -Headers @{ Host = 'SRRVRR:8091' } -Body '{}' -RemoteAddress 'a' -LocalPort 8091 -Context $Ctx).Status | Should -Be 404
        (Invoke-SrrRoute -Method GET -Path '/valheim' -Query @{} -Headers @{ Host = 'SRRVRR:8091' } -Body '' -RemoteAddress 'a' -LocalPort 8091 -Context $Ctx).Status | Should -Be 405
        $Ctx.ValheimControl = $true
        $Ctx.HandleValheim = { param($h, $b, $a) @{ Status = 202; Body = @{ started = $true } } }
        $r = Invoke-SrrRoute -Method POST -Path '/valheim' -Query @{} -Headers @{ Host = 'SRRVRR:8091' } -Body '{}' -RemoteAddress 'a' -LocalPort 8091 -Context $Ctx
        $r.Status | Should -Be 202
        ($r.Body | ConvertFrom-Json).started | Should -BeTrue
    }
    It 'T111-12 /stats says valheimControl only when the buttons are on' {
        $Ctx.ValheimControl = $true
        $doc = (Invoke-SrrRoute -Method GET -Path '/stats' -Query @{} -Headers @{ Host = 'SRRVRR:8091' } -Body '' -RemoteAddress 'a' -LocalPort 8091 -Context $Ctx).Body | ConvertFrom-Json
        $doc.valheimControl | Should -BeTrue
        $Ctx.ValheimControl = $false
        $doc = (Invoke-SrrRoute -Method GET -Path '/stats' -Query @{} -Headers @{ Host = 'SRRVRR:8091' } -Body '' -RemoteAddress 'a' -LocalPort 8091 -Context $Ctx).Body | ConvertFrom-Json
        $doc.PSObject.Properties.Name | Should -Not -Contain 'valheimControl'
    }
}
