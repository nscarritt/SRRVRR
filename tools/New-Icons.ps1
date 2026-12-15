<#
.SYNOPSIS
    Writes every icon file the page, the phone and the Windows shortcut use, from the master art.
.DESCRIPTION
    The master is tools\icon\srrvrr-master.png: the SRRVRR mark on a transparent background, 1024 by 1024. Each icon is the
    mark on a white rounded tile, so it reads on a dark taskbar or tab as well as a light one. The files are committed,
    so this only needs to run when the master changes. It uses .NET drawing classes, makes no network requests, and gives
    the same files every time. To change the logo, replace the master and run this script.
.PARAMETER Contact
    Also write a contact sheet of the sizes to out\icons-contact.png so the icons can be checked by eye.
#>
[CmdletBinding()]
param([switch]$Contact)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$master = [System.Drawing.Bitmap]::FromFile((Join-Path $PSScriptRoot 'icon\srrvrr-master.png'))

# The mark's own bounds in the master (340,319 to 682,702), so the tile is filled evenly.
$crop = New-Object System.Drawing.Rectangle 340, 319, 343, 384

function New-Mark([int]$Size, [bool]$Maskable) {
    $bmp = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.InterpolationMode = 'HighQualityBicubic'
    $g.Clear([System.Drawing.Color]::Transparent)
    $s = [double]$Size
    $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    if ($Maskable) { $g.FillRectangle($white, 0, 0, $Size, $Size) }
    else {
        $r = $s * 0.22; $d = 2 * $r
        $p = New-Object System.Drawing.Drawing2D.GraphicsPath
        $p.AddArc(0, 0, $d, $d, 180, 90); $p.AddArc($s - $d, 0, $d, $d, 270, 90)
        $p.AddArc($s - $d, $s - $d, $d, $d, 0, 90); $p.AddArc(0, $s - $d, $d, $d, 90, 90); $p.CloseFigure()
        $g.FillPath($white, $p); $p.Dispose()
    }
    # The mark fills 70 percent of the tile (a maskable icon keeps it inside the central 60 percent).
    $fill = if ($Maskable) { 0.60 } else { 0.70 }
    $scale = $s * $fill / $crop.Height
    $w = $crop.Width * $scale; $h = $crop.Height * $scale
    $dest = New-Object System.Drawing.RectangleF (($s - $w) / 2), (($s - $h) / 2), $w, $h
    $g.DrawImage($master, $dest, (New-Object System.Drawing.RectangleF $crop.X, $crop.Y, $crop.Width, $crop.Height), 'Pixel')
    $white.Dispose(); $g.Dispose()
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
    $sheet = New-Object System.Drawing.Bitmap 420, 140; $g = [System.Drawing.Graphics]::FromImage($sheet); $g.Clear([System.Drawing.Color]::FromArgb(31, 32, 35))
    $x = 10
    foreach ($n in 16, 32, 48, 64, 128) { $b = New-Mark $n $false; $g.DrawImage($b, $x, 10, $n, $n); $x += $n + 12; $b.Dispose() }
    $g.Dispose(); $sheet.Save((Join-Path $out 'icons-contact.png'), [System.Drawing.Imaging.ImageFormat]::Png); $sheet.Dispose()
    Write-Host 'Wrote out\icons-contact.png'
}
$master.Dispose()
