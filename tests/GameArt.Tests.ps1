# The /game-art route (#140, test plan 6.28, Task 5). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Web.psm1') -Force

    $script:Hash1 = 'a' * 40
    $script:Hash2 = '0123456789abcdef0123456789abcdef01234567'
    $script:Steam = 'C:\Steam'
    $script:Lib = Join-Path $script:Steam 'appcache\librarycache'

    # A fake Steam folder: a table of directory -> names (the same shape the production ListDir returns).
    function New-ListDir([hashtable]$Dirs) {
        { param($Dir) if ($Dirs.ContainsKey($Dir)) { , @($Dirs[$Dir]) } else { $null } }.GetNewClosure()
    }
    function New-ArtContext([hashtable]$Seen, $Names, [byte[]]$Bytes = [byte[]](255, 216, 255, 3), $Steam = 'C:\Steam') {
        $dirs = @{ (Join-Path $script:Lib '892970') = @($Names) }
        $log = New-Object System.Collections.Generic.List[string]
        $ctx = @{
            GameArt = @{
                SteamPath = { $Steam }.GetNewClosure()
                Seen      = $Seen
                ListDir   = { param($Dir) $log.Add("list:$Dir"); if ($dirs.ContainsKey($Dir)) { , @($dirs[$Dir]) } else { $null } }.GetNewClosure()
                ReadBytes = { param($Path) $log.Add("read:$Path"); , $Bytes }.GetNewClosure()
            }
            Log = $log
        }
        $ctx
    }
}

Describe 'T140-19 to T140-22 the game icon route' {
    It 'T140-19 Find-SteamIcon with the newer layout (hashed folders and a 40-hex jpg), the older flat one, and no match' {
        $dir = Join-Path $script:Lib '892970'
        # Newer layout: other art lives in hashed subfolders (names with no extension); the icon is the top-level 40-hex jpg.
        $newer = New-ListDir @{ $dir = @($script:Hash2, 'library_600x900.jpg', 'header.jpg', "$($script:Hash1).jpg") }
        Find-SteamIcon -SteamPath $script:Steam -AppId 892970 -ListDir $newer | Should -Be (Join-Path $dir "$($script:Hash1).jpg")
        # Older flat layout: just the one jpg.
        $flat = New-ListDir @{ $dir = @("$($script:Hash2).jpg") }
        Find-SteamIcon -SteamPath $script:Steam -AppId 892970 -ListDir $flat | Should -Be (Join-Path $dir "$($script:Hash2).jpg")
        # No match: wrong length, upper case, wrong extension, a path-like name, an empty folder, a missing folder.
        $none = New-ListDir @{ $dir = @(('a' * 39) + '.jpg', ('A' * 40) + '.jpg', "$($script:Hash1).png", "..\$($script:Hash1).jpg", "$($script:Hash1).jpg.exe", 'x.jpg') }
        Find-SteamIcon -SteamPath $script:Steam -AppId 892970 -ListDir $none | Should -BeNullOrEmpty
        Find-SteamIcon -SteamPath $script:Steam -AppId 892970 -ListDir (New-ListDir @{ $dir = @() }) | Should -BeNullOrEmpty
        Find-SteamIcon -SteamPath $script:Steam -AppId 1 -ListDir $newer | Should -BeNullOrEmpty
        Find-SteamIcon -SteamPath '' -AppId 892970 -ListDir $newer | Should -BeNullOrEmpty
        Find-SteamIcon -SteamPath $script:Steam -AppId 892970 -ListDir { throw 'disk' } | Should -BeNullOrEmpty
    }

    It 'T140-20 Get-GameArtResult for a seen app, letters, 11 digits, a path, an unseen app, a 70,000-byte file and no icon' {
        $seen = @{ '892970' = $true }
        $icon = "$($script:Hash1).jpg"

        $ctx = New-ArtContext $seen @($icon) ([byte[]](255, 216, 255, 7))
        $r = Get-GameArtResult -Query @{ app = '892970' } -Context $ctx
        $r.Status | Should -Be 200
        $r.ContentType | Should -Be 'image/jpeg'
        $r.Headers['Cache-Control'] | Should -Be 'max-age=86400'
        $r.Headers.ContainsKey('Access-Control-Allow-Origin') | Should -BeFalse
        , $r.Body | Should -BeOfType [byte[]]
        ($r.Body -join ',') | Should -Be '255,216,255,7'

        # Everything that is not 1 to 10 digits, and an app never seen running: 404, and no disk was touched.
        foreach ($bad in 'abc', '', '89297a', '12345678901', '..\..\x', '892970/..', '892970%00', "892970`n", ' 892970', '8929 70', '-1', '0892970', '9999999999') {
            $c = New-ArtContext $seen @($icon)
            $x = Get-GameArtResult -Query @{ app = $bad } -Context $c
            $x.Status | Should -Be 404 -Because "app='$bad'"
            $c.Log.Count | Should -Be 0 -Because "app='$bad'"
        }
        $c = New-ArtContext $seen @($icon)
        (Get-GameArtResult -Query @{} -Context $c).Status | Should -Be 404
        (Get-GameArtResult -Query $null -Context $c).Status | Should -Be 404
        (Get-GameArtResult -Query @{ app = '1234' } -Context $c).Status | Should -Be 404
        $c.Log.Count | Should -Be 0

        # A file over 65,536 bytes is 404; exactly 65,536 is served.
        $big = New-ArtContext $seen @($icon) (New-Object byte[] 70000)
        (Get-GameArtResult -Query @{ app = '892970' } -Context $big).Status | Should -Be 404
        $edgeBytes = New-Object byte[] 65536
        $edgeBytes[0] = 255; $edgeBytes[1] = 216; $edgeBytes[2] = 255
        $edge = New-ArtContext $seen @($icon) $edgeBytes
        (Get-GameArtResult -Query @{ app = '892970' } -Context $edge).Status | Should -Be 200

        # A file that is not a JPEG (first three bytes not FF D8 FF), or shorter than three bytes: 404.
        foreach ($notJpeg in @(([byte[]](137, 80, 78, 71)), ([byte[]](255, 216, 0, 1)), ([byte[]](0, 216, 255, 1)), ([byte[]](255, 216)))) {
            $nj = New-ArtContext $seen @($icon) $notJpeg
            (Get-GameArtResult -Query @{ app = '892970' } -Context $nj).Status | Should -Be 404 -Because ($notJpeg -join ',')
        }

        # No icon in the folder, no Steam path, a failing reader: 404.
        $noIcon = New-ArtContext $seen @('header.jpg')
        (Get-GameArtResult -Query @{ app = '892970' } -Context $noIcon).Status | Should -Be 404
        $noSteam = New-ArtContext $seen @($icon) -Steam $null
        (Get-GameArtResult -Query @{ app = '892970' } -Context $noSteam).Status | Should -Be 404
        $boom = New-ArtContext $seen @($icon)
        $boom.GameArt.ReadBytes = { param($Path) throw 'locked' }
        (Get-GameArtResult -Query @{ app = '892970' } -Context $boom).Status | Should -Be 404
    }

    It 'T140-21 Web.psm1 builds the route''s path only from the Steam path, appcache\librarycache, the matched digits and the matched file name' {
        $icon = "$($script:Hash1).jpg"
        # Hostile extras in the query and in the folder listing never reach the paths.
        $ctx = New-ArtContext @{ '892970' = $true } @($icon, '..\..\boot.ini', 'C:\x.jpg')
        $r = Get-GameArtResult -Query @{ app = '892970'; file = '..\..\secret.jpg'; dir = 'C:\Windows' } -Context $ctx
        $r.Status | Should -Be 200
        $dir = Join-Path $script:Lib '892970'
        @($ctx.Log) | Should -Be @("list:$dir", "read:$(Join-Path $dir $icon)")
        # The route in Invoke-SrrRoute, end to end through the Host check, with a path-like query value.
        $ctx2 = New-ArtContext @{ '892970' = $true } @($icon)
        $ctx2.Identity = @{ Names = @('SRRVRR'); Addresses = @() }
        $ctx2.State = @{}; $ctx2.WebRoot = 'C:\nowhere'; $ctx2.LogError = { param($m) }
        $ok = Invoke-SrrRoute -Method GET -Path '/game-art' -Query @{ app = '892970' } -Headers @{ Host = 'localhost:8091'; Origin = 'http://other.example' } -Body '' -RemoteAddress '127.0.0.1' -LocalPort 8091 -Context $ctx2
        $ok.Status | Should -Be 200
        $ok.Headers.ContainsKey('Access-Control-Allow-Origin') | Should -BeFalse
        $ok.Headers['X-Content-Type-Options'] | Should -Be 'nosniff'
        $evil = Invoke-SrrRoute -Method GET -Path '/game-art' -Query @{ app = '..\..\Windows\win' } -Headers @{ Host = 'localhost:8091' } -Body '' -RemoteAddress '127.0.0.1' -LocalPort 8091 -Context $ctx2
        $evil.Status | Should -Be 404
        # The only path-building lines in the route's functions use Join-Path on the four allowed parts.
        $src = Get-Content -LiteralPath (Join-Path (Get-RepoRoot) 'modules\Web.psm1') -Raw
        $src | Should -Match "librarycache"
        ([regex]::Matches($src, "(?m)^\s*\`$\w+\s*=\s*Join-Path[^\r\n]*librarycache[^\r\n]*")).Count | Should -Be 1
    }

    It 'T140-22 Invoke-SrrRoute GET /game-art without GameArt in the context (the Server) is a 404' {
        $ctx = @{ State = @{}; WebRoot = 'C:\nowhere'; Identity = @{ Names = @('SRRVRR'); Addresses = @() }; LogError = { param($m) } }
        $r = Invoke-SrrRoute -Method GET -Path '/game-art' -Query @{ app = '892970' } -Headers @{ Host = 'localhost:8091' } -Body '' -RemoteAddress '127.0.0.1' -LocalPort 8091 -Context $ctx
        $r.Status | Should -Be 404
        $r.ContentType | Should -Be 'text/plain; charset=utf-8'
    }
}
