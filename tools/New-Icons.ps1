<#
.SYNOPSIS
    Draws the SRRVRR mark and writes every icon file the page, the phone and the Windows shortcut use.
.DESCRIPTION
    The files are committed, so this only needs to run when the mark changes. It uses .NET drawing classes, makes no
    network requests, and gives the same files every time. The master drawing is web\img\srrvrr.svg (keep the two in step).
    PLACEHOLDER ART: replace the mark here and in the SVG when the final icon is ready (the tracked GitHub issue says how).
.PARAMETER Contact
    Also write a contact sheet of the sizes to out\icons-contact.png so the mark can be checked by eye.
#>
[CmdletBinding()]
param([switch]$Contact)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot

$script:Blue = [System.Drawing.ColorTranslator]::FromHtml('#2F7DE1')

function New-Mark([int]$Size, [bool]$Maskable) {
    $bmp = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.Clear([System.Drawing.Color]::Transparent)
    $s = [double]$Size
    $blue = New-Object System.Drawing.SolidBrush $script:Blue
    $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $rr = {
        param($x, $y, $w, $h, $r)
        $p = New-Object System.Drawing.Drawing2D.GraphicsPath
        $d = [Math]::Max(1.0, 2 * $r)
        $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
        $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90); $p.CloseFigure()
        $p
    }
    if ($Maskable) { $g.FillRectangle($blue, 0, 0, $Size, $Size) }
    else { $p = & $rr 0 0 $s $s ($s * 0.22); $g.FillPath($blue, $p); $p.Dispose() }
    # The glyph is drawn in a 512 unit space. A maskable icon keeps it inside the central 80 percent.
    $k = $s / 512.0; $off = 0.0
    if ($Maskable) { $k = $k * 0.8; $off = $s * 0.1 }
    $m = { param($v) [single]($v * $k) }
    $mx = { param($v) [single]($off + $v * $k) }
    foreach ($y in 123, 236) {
        $p = & $rr (& $mx 113) (& $mx $y) (& $m 286) (& $m 82) (& $m 20); $g.FillPath($white, $p); $p.Dispose()
        $g.FillEllipse($blue, (& $mx (154 - 12)), (& $mx ($y + 41 - 12)), (& $m 24), (& $m 24))
    }
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), (& $m 23)
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
    $pts = @(@(113, 389), @(195, 389), @(236, 338), @(277, 440), @(318, 364), @(346, 389), @(399, 389)) | ForEach-Object { New-Object System.Drawing.PointF (& $mx $_[0]), (& $mx $_[1]) }
    $g.DrawLines($pen, [System.Drawing.PointF[]]$pts)
    $pen.Dispose(); $blue.Dispose(); $white.Dispose(); $g.Dispose()
    $bmp
}

function ConvertTo-PngBytes($Bitmap) {
    $ms = New-Object System.IO.MemoryStream
    $Bitmap.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    , $ms.ToArray()
}

function Write-Ico([string]$Path, [int[]]$Sizes) {
    $imgs = foreach ($n in $Sizes) { $b = New-Mark $n $false; $bytes = ConvertTo-PngBytes $b; $b.Dispose(); , @($n, $bytes) }
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$imgs.Count)
    $offset = 6 + 16 * $imgs.Count
    foreach ($i in $imgs) {
        $n = $i[0]; $len = $i[1].Length
        $w.Write([byte]$(if ($n -ge 256) { 0 } else { $n })); $w.Write([byte]$(if ($n -ge 256) { 0 } else { $n }))
        $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$len); $w.Write([uint32]$offset)
        $offset += $len
    }
    foreach ($i in $imgs) { $w.Write([byte[]]$i[1]) }
    $w.Flush(); [System.IO.File]::WriteAllBytes($Path, $ms.ToArray()); $w.Dispose()
}

$img = Join-Path $root 'web\img'
foreach ($spec in @(@('srrvrr-32.png', 32, $false), @('srrvrr-180.png', 180, $false), @('srrvrr-192.png', 192, $false),
        @('srrvrr-512.png', 512, $false), @('srrvrr-512-maskable.png', 512, $true))) {
    $b = New-Mark $spec[1] $spec[2]
    [System.IO.File]::WriteAllBytes((Join-Path $img $spec[0]), (ConvertTo-PngBytes $b)); $b.Dispose()
}
Write-Ico (Join-Path $root 'web\favicon.ico') @(16, 32, 48)
Write-Ico (Join-Path $root 'SRRVRR.ico') @(16, 24, 32, 48, 64, 128, 256)
Write-Host 'Wrote web\img\srrvrr-*.png, web\favicon.ico and SRRVRR.ico'

if ($Contact) {
    $out = Join-Path $root 'out'; if (-not (Test-Path $out)) { New-Item -ItemType Directory -Path $out | Out-Null }
    $sheet = New-Object System.Drawing.Bitmap 420, 140; $g = [System.Drawing.Graphics]::FromImage($sheet); $g.Clear([System.Drawing.Color]::White)
    $x = 10
    foreach ($n in 16, 32, 48, 64, 128) { $b = New-Mark $n $false; $g.DrawImage($b, $x, 10, $n, $n); $x += $n + 12; $b.Dispose() }
    $g.Dispose(); $sheet.Save((Join-Path $out 'icons-contact.png'), [System.Drawing.Imaging.ImageFormat]::Png); $sheet.Dispose()
    Write-Host 'Wrote out\icons-contact.png'
}
