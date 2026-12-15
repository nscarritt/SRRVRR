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
    It 'T114-07 /manifest.webmanifest uses the page''s name, is never cached, and obeys the Host check' {
        $r = Invoke-Route '/manifest.webmanifest'
        $r.Status | Should -Be 200
        $r.ContentType | Should -Match '^application/manifest\+json'
        $r.Headers['Cache-Control'] | Should -Be 'no-store'
        ($r.Body | ConvertFrom-Json).name | Should -Be 'ALEXANDRIA'
        (Invoke-Route '/manifest.webmanifest' @{ Host = 'localhost:8091' } @{ ready = $true }).Status | Should -Be 200
        (Invoke-Route '/manifest.webmanifest' @{ Host = 'evil.example' }).Status | Should -Be 421
    }
    It 'T114-08 Create-Shortcuts.ps1 -WhatIf lists the shortcuts and writes none' {
        $desk = [Environment]::GetFolderPath('Desktop')
        $before = @(Get-ChildItem -LiteralPath $desk -Filter '*SRRVRR*.lnk' -ErrorAction SilentlyContinue).Count
        $out = & (Join-Path $script:Root 'Create-Shortcuts.ps1') -Desktop -WhatIf 6>&1 | Out-String
        $out | Should -Match 'SRRVRR\.lnk'
        $out | Should -Match 'Stop SRRVRR\.lnk'
        $out | Should -Match 'nothing was written'
        @(Get-ChildItem -LiteralPath $desk -Filter '*SRRVRR*.lnk' -ErrorAction SilentlyContinue).Count | Should -Be $before
    }
}
