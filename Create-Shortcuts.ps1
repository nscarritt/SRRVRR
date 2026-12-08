<#
.SYNOPSIS
    Makes Desktop and/or Start-menu shortcuts to Start SRRVRR.bat and Stop SRRVRR.bat, with the SRRVRR icon.
.DESCRIPTION
    A .bat file cannot carry an icon, so a shortcut does. Nothing is installed or registered. It asks before writing,
    writes only the shortcuts you pick, and can be run again: an existing shortcut with the same name is replaced.
.PARAMETER Desktop
    Make the shortcuts on the Desktop.
.PARAMETER StartMenu
    Make the shortcuts in the Start menu (the current user's Programs folder).
.PARAMETER Yes
    Do not ask first.
.PARAMETER WhatIf
    Say what would be made and write nothing.
#>
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Desktop, [switch]$StartMenu, [switch]$Yes)
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$icon = Join-Path $root 'SRRVRR.ico'
$links = @(
    @{ Name = 'SRRVRR'; Target = (Join-Path $root 'Start SRRVRR.bat') },
    @{ Name = 'Stop SRRVRR'; Target = (Join-Path $root 'Stop SRRVRR.bat') }
)
foreach ($f in @($icon) + @($links | ForEach-Object { $_.Target })) { if (-not (Test-Path -LiteralPath $f)) { throw "Missing $f. Run this from the SRRVRR folder." } }
if (-not $Desktop -and -not $StartMenu) { $Desktop = $true; $StartMenu = $true }

$folders = @()
if ($Desktop) { $folders += [Environment]::GetFolderPath('Desktop') }
if ($StartMenu) { $folders += (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs') }

$plan = foreach ($d in $folders) { foreach ($l in $links) { [pscustomobject]@{ Path = (Join-Path $d "$($l.Name).lnk"); Target = $l.Target } } }
$plan | ForEach-Object { Write-Host "  $($_.Path)  ->  $($_.Target)" }

if ($WhatIfPreference) { Write-Host 'WhatIf: nothing was written.'; return }
if (-not $Yes) {
    $answer = Read-Host "Make these $(@($plan).Count) shortcuts? (y/N)"
    if ($answer -notmatch '^(y|yes)$') { Write-Host 'Nothing was written.'; return }
}
$shell = New-Object -ComObject WScript.Shell
foreach ($p in $plan) {
    $lnk = $shell.CreateShortcut($p.Path)
    $lnk.TargetPath = $p.Target
    $lnk.WorkingDirectory = $root
    $lnk.IconLocation = "$icon,0"
    $lnk.Save()
}
Write-Host "Made $(@($plan).Count) shortcuts."
