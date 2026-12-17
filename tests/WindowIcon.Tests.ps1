# modules\WindowIcon.psm1 (#158): the SRRVRR mark on SRRVRR's console window.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\WindowIcon.psm1') -Force
    $script:Ico = Join-Path (Get-RepoRoot) 'SRRVRR.ico'
    # Fake natives that record every SendMessage call. $Window is what GetConsoleWindow returns; $Visible what IsWindowVisible says.
    function New-FakeNative([int64]$Window, [bool]$Visible = $true, [switch]$Throw) {
        $log = New-Object System.Collections.Generic.List[object]
        $n = @{ Calls = $log; Window = $Window; Visible = $Visible; Throw = [bool]$Throw }
        $n.GetConsoleWindow = { $n.Window }.GetNewClosure()
        $n.IsWindowVisible = { param($w) $n.Visible }.GetNewClosure()
        $n.SendMessage = { param($w, $m, $wp, $lp)
            if ($n.Throw) { throw 'SendMessage refused' }
            $log.Add(@{ Window = $w; Message = $m; WParam = $wp; LParam = $lp }) }.GetNewClosure()
        $n
    }
}

Describe 'T158-01 no usable icon file' {
    It 'T158-01 a missing icon path is "no icon file"' {
        $n = New-FakeNative 100
        $missing = Join-Path (New-TestDataPath) 'nope.ico'
        { $script:r = Set-SrrWindowIcon -IconPath $missing -Native $n } | Should -Not -Throw
        $r | Should -Be 'no icon file'
        $n.Calls.Count | Should -Be 0
    }
    It 'T158-01 a file that is not an icon is "failed: ..." with no SendMessage call' {
        $n = New-FakeNative 100
        $bad = Join-Path (New-TestDataPath) 'notanicon.ico'
        [IO.File]::WriteAllText($bad, 'this is not an icon')
        { $script:r = Set-SrrWindowIcon -IconPath $bad -Native $n } | Should -Not -Throw
        $r | Should -Match '^failed: .+'
        $n.Calls.Count | Should -Be 0
    }
}

Describe 'T158-02 the window cases, with fake natives' {
    It 'T158-02 no console window is "no window"' {
        $n = New-FakeNative 0
        Set-SrrWindowIcon -IconPath $Ico -Native $n | Should -Be 'no window'
        $n.Calls.Count | Should -Be 0
    }
    It 'T158-02 a window that is not visible is "hosted" and gets no message' {
        $n = New-FakeNative 100 $false
        Set-SrrWindowIcon -IconPath $Ico -Native $n | Should -Be 'hosted'
        $n.Calls.Count | Should -Be 0
    }
    It 'T158-02 a visible window is "set": WM_SETICON big then small, with non-zero handles' {
        $n = New-FakeNative 100
        Set-SrrWindowIcon -IconPath $Ico -Native $n | Should -Be 'set'
        $n.Calls.Count | Should -Be 2
        $n.Calls[0].Window | Should -Be 100
        $n.Calls[0].Message | Should -Be 0x80
        $n.Calls[0].WParam | Should -Be 1
        $n.Calls[1].Message | Should -Be 0x80
        $n.Calls[1].WParam | Should -Be 0
        $n.Calls[0].LParam | Should -Not -Be 0
        $n.Calls[1].LParam | Should -Not -Be 0
        $n.Calls[0].LParam | Should -Not -Be $n.Calls[1].LParam
    }
    It 'T158-02 a SendMessage that throws is "failed: ..." and does not throw' {
        $n = New-FakeNative 100 -Throw
        { $script:r = Set-SrrWindowIcon -IconPath $Ico -Native $n } | Should -Not -Throw
        $r | Should -Be 'failed: SendMessage refused'
    }
}

Describe 'T158-03 the icons are kept' {
    It 'T158-03 twice is "set" twice; the module holds only the latest pair' {
        $n = New-FakeNative 100
        Set-SrrWindowIcon -IconPath $Ico -Native $n | Should -Be 'set'
        $firstBig = $n.Calls[0].LParam
        $held1 = & (Get-Module WindowIcon) { , @($script:keptIcons) }
        $held1.Count | Should -Be 2
        $held1[0].Handle -ne 0 | Should -BeTrue    # still alive after the call returned
        Set-SrrWindowIcon -IconPath $Ico -Native $n | Should -Be 'set'
        $n.Calls.Count | Should -Be 4
        $held2 = & (Get-Module WindowIcon) { , @($script:keptIcons) }
        $held2.Count | Should -Be 2
        [object]::ReferenceEquals($held1[0], $held2[0]) | Should -BeFalse
        $held2[0].Handle -ne 0 | Should -BeTrue
        [int64]$held2[0].Handle | Should -Be ([int64]$n.Calls[2].LParam)
        $firstBig | Should -Not -Be 0
    }
}

Describe 'T158-04 a real console window' -Tag 'Integration' {
    It 'T158-04 a minimized console running the module gets the icon (WM_GETICON is non-zero)' {
        $dir = New-TestDataPath
        $child = Join-Path $dir 'child.ps1'
        $result = Join-Path $dir 'result.txt'
        $script = @'
param([string]$Module, [string]$Icon, [string]$Out)
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace SrrTest158
{
    public static class Win
    {
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    }
}
"@
    Import-Module -Name $Module -Force -ErrorAction Stop
    $r = Set-SrrWindowIcon -IconPath $Icon
    $big = [int64][SrrTest158.Win]::SendMessage([SrrTest158.Win]::GetConsoleWindow(), 0x7F, [IntPtr]1, [IntPtr]0)
    [IO.File]::WriteAllText($Out, "$r|$big")
} catch { [IO.File]::WriteAllText($Out, 'error|' + $_.Exception.Message) }
'@
        [IO.File]::WriteAllText($child, $script)
        $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Module "{1}" -Icon "{2}" -Out "{3}"' -f $child, (Join-Path (Get-RepoRoot) 'modules\WindowIcon.psm1'), $Ico, $result
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -WindowStyle Minimized -PassThru
        try {
            $null = $p.Handle
            if (-not $p.WaitForExit(60000)) { throw 'the console child did not finish in 60 s' }
        } finally { if (-not $p.HasExited) { $p.Kill() } }
        try {
        Test-Path -LiteralPath $result | Should -BeTrue
        $text = [IO.File]::ReadAllText($result).Trim()
        $text | Should -Not -Match '^error\|' -Because $text
        $parts = $text -split '\|'
        if ($parts[0] -in 'no window', 'hosted') { Set-ItResult -Skipped -Because "this machine gave the child no visible console window ($($parts[0]))"; return }
        $parts[0] | Should -Be 'set'
        [int64]$parts[1] | Should -Not -Be 0
        } finally { Remove-TestDataPath $dir }
    }
}

Describe 'T158-05 SRRVRR.ps1 makes the call' {
    It 'T158-05 one Set-SrrWindowIcon call, in a try, after the log module import and before Set-Step Reading settings, result logged, 8 steps' {
        $path = Join-Path (Get-RepoRoot) 'SRRVRR.ps1'
        $ast = Get-ScriptAst $path
        $cmd = [Management.Automation.Language.CommandAst]
        $calls = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Set-SrrWindowIcon' }, $true))
        $calls.Count | Should -Be 1
        $inTry = $false; $p = $calls[0].Parent
        while ($p) { if ($p -is [Management.Automation.Language.TryStatementAst]) { $inTry = $true }; $p = $p.Parent }
        $inTry | Should -BeTrue
        $logImport = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Import-Module' -and $n.Extent.Text -match 'Logging\.psm1' }, $true))
        $logImport.Count | Should -Be 1
        $reading = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Set-Step' -and $n.CommandElements[1].Value -eq 'Reading settings' }, $true))
        $reading.Count | Should -Be 1
        $calls[0].Extent.StartOffset | Should -BeGreaterThan $logImport[0].Extent.EndOffset
        $calls[0].Extent.EndOffset | Should -BeLessThan $reading[0].Extent.StartOffset
        # The result is logged.
        $try = $calls[0].Parent; while ($try -and $try -isnot [Management.Automation.Language.TryStatementAst]) { $try = $try.Parent }
        $try.Body.Extent.Text | Should -Match ([regex]::Escape("Write-SrrLog 'INFO' 'srrvrr' ('Window icon: ' + (Set-SrrWindowIcon"))
        # No new startup step: the Steps count is still 8.
        [regex]::Match([IO.File]::ReadAllText($path), 'Steps\s*=\s*(\d+)').Groups[1].Value | Should -Be '8'
    }
}
