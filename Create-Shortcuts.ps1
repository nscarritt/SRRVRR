<#
.SYNOPSIS
    Makes Desktop and/or Start-menu shortcuts named SRRVRR, Stop SRRVRR and SRRVRR Control, with the SRRVRR icon.
.DESCRIPTION
    SRRVRR opens SRRVRR Control and presses Start, so a Workstation gets the newest release first. Stop SRRVRR runs
    Stop SRRVRR.bat. A .bat file cannot carry an icon, so a shortcut does. Nothing is installed or registered. It asks before writing,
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
# SRRVRR Control opens its own window (it asks for administrator itself), so its console stays hidden.
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$control = Join-Path $root 'SRRVRR Control.ps1'
$runControl = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $control
$links = @(
    @{ Name = 'SRRVRR'; Target = $powershell; Script = $control; Arguments = "$runControl -Start" },
    @{ Name = 'Stop SRRVRR'; Target = (Join-Path $root 'Stop SRRVRR.bat') },
    @{ Name = 'SRRVRR Control'; Target = $powershell; Script = $control; Arguments = $runControl }
)
foreach ($f in @($icon) + @($links | ForEach-Object { if ($_.Script) { $_.Script } else { $_.Target } })) { if (-not (Test-Path -LiteralPath $f)) { throw "Missing $f. Run this from the SRRVRR folder." } }
if (-not $Desktop -and -not $StartMenu) { $Desktop = $true; $StartMenu = $true }

$folders = @()
if ($Desktop) { $folders += [Environment]::GetFolderPath('Desktop') }
if ($StartMenu) { $folders += (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs') }

$plan = foreach ($d in $folders) { foreach ($l in $links) { [pscustomobject]@{ Path = (Join-Path $d "$($l.Name).lnk"); Target = $l.Target; Arguments = $l.Arguments } } }
$plan | ForEach-Object { Write-Host ("  $($_.Path)  ->  $($_.Target) $($_.Arguments)".TrimEnd()) }

if ($WhatIfPreference) { Write-Host 'WhatIf: nothing was written.'; return }
if (-not $Yes) {
    $answer = Read-Host "Make these $(@($plan).Count) shortcuts? (y/N)"
    if ($answer -notmatch '^(y|yes)$') { Write-Host 'Nothing was written.'; return }
}
$shell = New-Object -ComObject WScript.Shell
foreach ($p in $plan) {
    $lnk = $shell.CreateShortcut($p.Path)
    $lnk.TargetPath = $p.Target
    if ($p.Arguments) { $lnk.Arguments = $p.Arguments }
    $lnk.WorkingDirectory = $root
    $lnk.IconLocation = "$icon,0"
    $lnk.Save()
}
Write-Host "Made $(@($plan).Count) shortcuts."
