# The SRRVRR mark: icon files, the page's head, /favicon.ico, the web app manifest and the shortcut script (stories IC1 to IC4).
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Web.psm1') -Force
    $script:Root = Get-RepoRoot
    $script:Img = Join-Path $script:Root 'web\img'
    $script:Identity = @{ Names = @('SRRVRR'); Addresses = @('10.0.0.5') }
    function Get-PngSize([string]$Path) {
        $b = [IO.File]::ReadAllBytes($Path)
        if ($b.Length -lt 24 -or $b[1] -ne 0x50 -or $b[2] -ne 0x4E -or $b[3] -ne 0x47) { return $null }
        @([int]($b[16] * 16777216 + $b[17] * 65536 + $b[18] * 256 + $b[19]), [int]($b[20] * 16777216 + $b[21] * 65536 + $b[22] * 256 + $b[23]))
    }
    function Get-IcoCount([string]$Path) { $b = [IO.File]::ReadAllBytes($Path); if ($b[0] -ne 0 -or $b[1] -ne 0 -or $b[2] -ne 1) { -1 } else { [int]$b[4] + 256 * [int]$b[5] } }
    function Invoke-Route([string]$Path, [hashtable]$Headers = @{ Host = 'localhost:8091' }, [hashtable]$State = @{ ready = $true; hostName = 'ALEXANDRIA' }) {
        $ctx = @{ State = $State; WebRoot = (Join-Path $script:Root 'web'); Identity = $script:Identity; Port = 8091
            BootTime = [DateTimeOffset]::UtcNow; Clock = { [DateTimeOffset]::UtcNow }; LogError = { param($m) } }
        Invoke-SrrRoute -Method GET -Path $Path -Query @{} -Headers $Headers -Body '' -RemoteAddress '127.0.0.1' -LocalPort 8091 -Context $ctx
    }
}

Describe 'T159 bookmarks keep the SRRVRR mark' {
    It 'T159-01 the icons, /favicon.ico and the manifest are cached for a day, with nosniff' {
        foreach ($p in '/img/srrvrr-32.png', '/img/plex.svg', '/favicon.ico', '/manifest.webmanifest') {
            $r = Invoke-Route $p
            $r.Status | Should -Be 200 -Because $p
            $r.Headers['Cache-Control'] | Should -Be 'max-age=86400' -Because $p
            $r.Headers['X-Content-Type-Options'] | Should -Be 'nosniff' -Because $p
        }
    }
    It 'T159-02 the page, its code, the live data and misses stay no-store' {
        foreach ($p in '/', '/app.js', '/style.css', '/stats', '/history', '/events', '/img/nope.png') {
            $r = Invoke-Route $p
            $r.Headers['Cache-Control'] | Should -Be 'no-store' -Because $p
        }
        (Invoke-Route '/img/nope.png').Status | Should -Be 404 -Because 'a missing image is not found, not a server error'
        $ctx = @{ State = @{ ready = $true; hostName = 'ALEXANDRIA' }; WebRoot = (Join-Path $script:Root 'web'); Identity = $script:Identity; Port = 8091
            BootTime = [DateTimeOffset]::UtcNow; Clock = { [DateTimeOffset]::UtcNow }; LogError = { param($m) } }
        $post = Invoke-SrrRoute -Method POST -Path '/stats' -Query @{} -Headers @{ Host = 'localhost:8091' } -Body '' -RemoteAddress '127.0.0.1' -LocalPort 8091 -Context $ctx
        $post.Headers['Cache-Control'] | Should -Be 'no-store'
    }
    It 'T159-03 the page head lists the PNG icon first, then /favicon.ico; favicon.ico holds 16, 32 and 48 pixel images' {
        $html = Get-Content -Raw (Join-Path $script:Root 'web\index.html')
        $iPng = $html.IndexOf('<link rel="icon" href="/img/srrvrr-32.png"')
        $iIco = $html.IndexOf('<link rel="icon" href="/favicon.ico" sizes="16x16 32x32 48x48">')
        $iPng | Should -BeGreaterThan -1
        $iIco | Should -BeGreaterThan $iPng
        $b = [IO.File]::ReadAllBytes((Join-Path $script:Root 'web\favicon.ico'))
        $n = [int]$b[4] + 256 * [int]$b[5]
        $sizes = @(0..($n - 1) | ForEach-Object { $w = [int]$b[6 + 16 * $_]; if ($w -eq 0) { 256 } else { $w } } | Sort-Object)
        ($sizes -join ',') | Should -Be '16,32,48'
    }
}

Describe 'T114 the SRRVRR mark' {
    It 'T114-01 every PNG exists and is square at its stated size' {
        foreach ($n in @{ 'srrvrr-32.png' = 32; 'srrvrr-180.png' = 180; 'srrvrr-192.png' = 192; 'srrvrr-512.png' = 512; 'srrvrr-512-maskable.png' = 512 }.GetEnumerator()) {
            $size = Get-PngSize (Join-Path $script:Img $n.Key)
            $size | Should -Not -BeNullOrEmpty -Because $n.Key
            $size[0] | Should -Be $n.Value -Because $n.Key
            $size[1] | Should -Be $n.Value -Because $n.Key
        }
    }
    It 'T114-02 favicon.ico holds 3 images and SRRVRR.ico holds 7' {
        Get-IcoCount (Join-Path $script:Root 'web\favicon.ico') | Should -Be 3
        Get-IcoCount (Join-Path $script:Root 'SRRVRR.ico') | Should -Be 7
    }
    It 'T114-03 the master art is a 1024 square PNG with a transparent corner and an opaque centre, and no SVG is left' {
        $path = Join-Path $script:Root 'tools\icon\srrvrr-master.png'
        (Get-PngSize $path) -join 'x' | Should -Be '1024x1024'
        Add-Type -AssemblyName System.Drawing
        $bmp = [System.Drawing.Bitmap]::FromFile($path)
        try { $bmp.GetPixel(2, 2).A | Should -Be 0; $bmp.GetPixel(370, 440).A | Should -Be 255 } finally { $bmp.Dispose() }
        @(Get-ChildItem (Join-Path $script:Img '*.svg') -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'srrvrr*' }).Count | Should -Be 0
    }
    It 'T114-04 the page head names the icons, the manifest and a theme colour, and each file exists' {
        $html = Get-Content -Raw (Join-Path $script:Root 'web\index.html')
        $head = [regex]::Match($html, '(?s)<head>.*?</head>').Value
        $refs = [regex]::Matches($head, '<link rel="(?:icon|apple-touch-icon)" href="(/[^"]+)"') | ForEach-Object { $_.Groups[1].Value }
        @($refs).Count | Should -BeGreaterOrEqual 2
        foreach ($r in $refs) { (Get-StaticRoute $r) | Should -Not -BeNullOrEmpty -Because $r; Test-Path (Join-Path $script:Root ('web' + ($r -replace '/', '\'))) | Should -BeTrue -Because $r }
        $head | Should -Match '<link rel="manifest" href="/manifest.webmanifest">'
        $head | Should -Match '<meta name="theme-color"'
    }
    It 'T114-05 /favicon.ico is served for a good Host, refused for a foreign one, and no other .ico is' {
        $ok = Invoke-Route '/favicon.ico'
        $ok.Status | Should -Be 200
        $ok.ContentType | Should -Be 'image/x-icon'
        (Invoke-Route '/favicon.ico' @{ Host = 'evil.example' }).Status | Should -Be 421
        (Invoke-Route '/anything.ico').Status | Should -Be 404
        (Invoke-Route '/img/../favicon.ico').Status | Should -Be 404
    }
    It 'T114-06 the manifest takes the page''s name, cuts the short name at a word, and survives odd characters' {
        $m = New-WebManifest 'ALEXANDRIA' | ConvertFrom-Json
        $m.name | Should -Be 'ALEXANDRIA'; $m.short_name | Should -Be 'ALEXANDRIA'
        $m.display | Should -Be 'standalone'; $m.start_url | Should -Be '/'
        @($m.icons).Count | Should -Be 3
        (@($m.icons) | Where-Object { $_.purpose -eq 'maskable' }).sizes | Should -Be '512x512'
        (New-WebManifest 'Black Mesa Test Box' | ConvertFrom-Json).short_name | Should -Be 'Black Mesa'
        (New-WebManifest 'ABCDEFGHIJKLMNOPQRST' | ConvertFrom-Json).short_name | Should -Be 'ABCDEFGHIJKL'
        (New-WebManifest 'a"b\c<d>' | ConvertFrom-Json).name | Should -Be 'a"b\c<d>'
        (New-WebManifest '' | ConvertFrom-Json).name | Should -Be 'SRRVRR'
        (New-WebManifest 'One' | ConvertFrom-Json).name | Should -Not -Be (New-WebManifest 'Two' | ConvertFrom-Json).name
    }
    It 'T114-07 /manifest.webmanifest uses the page''s name, is cached for a day, and obeys the Host check' {
        $r = Invoke-Route '/manifest.webmanifest'
        $r.Status | Should -Be 200
        $r.ContentType | Should -Match '^application/manifest\+json'
        $r.Headers['Cache-Control'] | Should -Be 'max-age=86400'
        ($r.Body | ConvertFrom-Json).name | Should -Be 'ALEXANDRIA'
        (Invoke-Route '/manifest.webmanifest' @{ Host = 'localhost:8091' } @{ ready = $true }).Status | Should -Be 200
        (Invoke-Route '/manifest.webmanifest' @{ Host = 'evil.example' }).Status | Should -Be 421
    }
    It 'T114-08 Create-Shortcuts.ps1 -WhatIf lists the 3 shortcuts and writes none' {
        $desk = [Environment]::GetFolderPath('Desktop')
        $before = @(Get-ChildItem -LiteralPath $desk -Filter '*SRRVRR*.lnk' -ErrorAction SilentlyContinue).Count
        $out = & (Join-Path $script:Root 'Create-Shortcuts.ps1') -Desktop -WhatIf 6>&1 | Out-String
        $out | Should -Match 'SRRVRR\.lnk'
        $out | Should -Match 'Stop SRRVRR\.lnk'
        $out | Should -Match 'SRRVRR Control\.lnk'
        @([regex]::Matches($out, '\.lnk\s+->')).Count | Should -Be 3
        $out | Should -Match 'nothing was written'
        @(Get-ChildItem -LiteralPath $desk -Filter '*SRRVRR*.lnk' -ErrorAction SilentlyContinue).Count | Should -Be $before
    }
}
