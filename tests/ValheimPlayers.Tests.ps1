# modules\ValheimPlayers.psm1: the Valheim console log -> joins and leaves -> the Discord message.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1') -Force
    $script:Steam = '76561198000000001'
    $script:Steam2 = '76561198000000002'
    function script:Feed([string]$Line) { @($T.Apply((ConvertFrom-ValheimLogLine $Line))) }
}

Describe 'ConvertFrom-ValheimLogLine' {
    It 'T110-01 reads a connection, a character name and a leave' {
        (ConvertFrom-ValheimLogLine "12/05/2026 10:00:00: Got connection SteamID $Steam").Kind | Should -Be 'connect'
        $n = ConvertFrom-ValheimLogLine '12/05/2026 10:00:09: Got character ZDOID from Ragnar the Red : 123456:1'
        $n.Kind | Should -Be 'name'; $n.Name | Should -Be 'Ragnar the Red'
        $l = ConvertFrom-ValheimLogLine "12/05/2026 10:30:00: Closing socket $Steam"
        $l.Kind | Should -Be 'leave'; $l.Id | Should -Be $Steam
    }
    It 'T110-01 ignores other lines' {
        ConvertFrom-ValheimLogLine '12/05/2026 10:00:00: Game server connected' | Should -BeNullOrEmpty
        ConvertFrom-ValheimLogLine '' | Should -BeNullOrEmpty
    }
}

Describe 'New-PlayerTracker' {
    BeforeEach { $script:T = New-PlayerTracker }
    It 'T110-02 announces a join once the character has a name, and the leave with that name' {
        Feed "Got connection SteamID $Steam" | Should -BeNullOrEmpty
        $j = Feed 'Got character ZDOID from Ragnar : 1:1'
        $j.Type | Should -Be 'join'; $j.Name | Should -Be 'Ragnar'; $j.Id | Should -Be $Steam
        $l = Feed "Closing socket $Steam"
        $l.Type | Should -Be 'leave'; $l.Name | Should -Be 'Ragnar'
    }
    It 'T110-03 does not announce a respawn again' {
        Feed "Got connection SteamID $Steam" | Out-Null
        Feed 'Got character ZDOID from Ragnar : 1:1' | Out-Null
        Feed 'Got character ZDOID from Ragnar : 0:0' | Should -BeNullOrEmpty
    }
    It 'T110-04 says nothing about a connection that never got a character' {
        Feed "Got connection SteamID $Steam" | Out-Null
        Feed "Closing socket $Steam" | Should -BeNullOrEmpty
    }
    It 'T110-05 gives each name to the newest unnamed connection, and forgets everything on Forget' {
        Feed "Got connection SteamID $Steam" | Out-Null
        (Feed 'Got character ZDOID from A : 1:1').Id | Should -Be $Steam
        Feed "Got connection SteamID $Steam2" | Out-Null
        (Feed 'Got character ZDOID from B : 2:1').Id | Should -Be $Steam2
        $T.Forget()
        Feed "Closing socket $Steam" | Should -BeNullOrEmpty
    }
}

Describe 'New-LogTail' {
    BeforeEach { $script:Path = Join-Path $TestDrive 'v.log'; $script:Tail = New-LogTail -Path $Path }
    It 'T110-06 starts at the end, then returns whole new lines only' {
        Set-Content -LiteralPath $Path -Value 'old line' -Encoding UTF8
        @($Tail.Poll()).Count | Should -Be 0
        [IO.File]::AppendAllText($Path, "new one`r`nhalf")
        @($Tail.Poll()) | Should -Be @('new one')
        [IO.File]::AppendAllText($Path, " done`r`n")
        @($Tail.Poll()) | Should -Be @('half done')
    }
    It 'T110-07 reads from the start again when the file is emptied, and says so' {
        Set-Content -LiteralPath $Path -Value 'a long old line here' -Encoding UTF8
        $Tail.Poll() | Out-Null
        Set-Content -LiteralPath $Path -Value 'x' -Encoding UTF8
        @($Tail.Poll()) | Should -Be @('x')
        $Tail.WasReset | Should -BeTrue
    }
    It 'T110-08 gives nothing for a missing file' {
        @((New-LogTail -Path (Join-Path $TestDrive 'nope.log')).Poll()).Count | Should -Be 0
    }
}

Describe 'Discord message' {
    It 'T110-09 has the name, Steam ID and time, and pings nobody' {
        $t = [DateTimeOffset]::new(2026, 12, 5, 18, 30, 0, [TimeSpan]::Zero)
        $o = New-DiscordPayload -Type join -Name '@everyone `Bob*' -Id $Steam -Time $t | ConvertFrom-Json
        $o.allowed_mentions.parse.Count | Should -Be 0
        $o.embeds[0].title | Should -Be '@everyone Bob joined Valheim'
        $o.embeds[0].description | Should -BeLike "*$Steam*<t:$($t.ToUnixTimeSeconds()):T>*"
        $o.embeds[0].timestamp | Should -Be '2026-12-05T18:30:00Z'
    }
    It 'T110-10 says left for a leave and shortens a long name' {
        $o = New-DiscordPayload -Type leave -Name ('x' * 100) -Id $Steam -Time ([DateTimeOffset]::UtcNow) | ConvertFrom-Json
        $o.embeds[0].title | Should -Be (('x' * 40) + ' left Valheim')
    }
}

Describe 'DiscordWebhookUrl setting' {
    BeforeAll { Import-Module (Join-Path (Get-RepoRoot) 'modules\Settings.psm1') -Force }
    It 'T110-11 accepts empty and a webhook address, and refuses anything else' {
        $s = Get-SrrDefaultSettings
        { Test-SrrSettings $s } | Should -Not -Throw
        $s.DiscordWebhookUrl = 'https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz_-ABC'
        { Test-SrrSettings $s } | Should -Not -Throw
        $s.DiscordWebhookUrl = 'https://example.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz'
        { Test-SrrSettings $s } | Should -Throw '*DiscordWebhookUrl*'
    }
}
