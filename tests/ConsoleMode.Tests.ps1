# modules\ConsoleMode.psm1 (#173): a click in SRRVRR's console window must not start a selection that pauses SRRVRR.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\ConsoleMode.psm1') -Force
    # Fake natives. $Handle is what GetInputHandle returns; $Mode what GetMode returns ($null = the call failed);
    # $SetResult what SetMode returns. Every SetMode call is recorded.
    function New-FakeConsole([int64]$Handle = 100, $Mode = 0x1F7, [bool]$SetResult = $true, [switch]$Throw) {
        $log = New-Object System.Collections.Generic.List[object]
        $n = @{ Calls = $log; Handle = $Handle; Mode = $Mode; SetResult = $SetResult; Throw = [bool]$Throw }
        $n.GetInputHandle = { $n.Handle }.GetNewClosure()
        $n.GetMode = { param($h) $n.Mode }.GetNewClosure()
        $n.SetMode = { param($h, $m)
            if ($n.Throw) { throw 'SetConsoleMode refused' }
            $log.Add(@{ Handle = $h; Mode = $m }); $n.SetResult }.GetNewClosure()
        $n
    }
}

Describe 'T173-01 click-to-select is turned off' {
    It 'T173-01 the usual console mode (0x1F7) loses QuickEdit (0x40) and keeps the rest, extended flags (0x80) on' {
        $n = New-FakeConsole -Mode 0x1F7
        Disable-SrrQuickEdit -Native $n | Should -Be 'off'
        $n.Calls.Count | Should -Be 1
        $n.Calls[0].Handle | Should -Be 100
        $n.Calls[0].Mode | Should -Be 0x1B7
    }
    It 'T173-01 QuickEdit on without the extended flags bit (0x47) is set to 0x87: the bit Windows needs to apply the change' {
        $n = New-FakeConsole -Mode 0x47
        Disable-SrrQuickEdit -Native $n | Should -Be 'off'
        $n.Calls[0].Mode | Should -Be 0x87
    }
    It 'T173-01 QuickEdit already off (0x1B7) is "already off" with no SetMode call' {
        $n = New-FakeConsole -Mode 0x1B7
        Disable-SrrQuickEdit -Native $n | Should -Be 'already off'
        $n.Calls.Count | Should -Be 0
    }
}

Describe 'T173-02 no console, and failures, never stop startup' {
    It 'T173-02 an input handle of <Handle> is "no console"' -TestCases @(@{ Handle = 0 }, @{ Handle = -1 }) {
        param($Handle)
        $n = New-FakeConsole -Handle $Handle
        Disable-SrrQuickEdit -Native $n | Should -Be 'no console'
        $n.Calls.Count | Should -Be 0
    }
    It 'T173-02 GetConsoleMode failing (input redirected, not a console) is "no console"' {
        $n = New-FakeConsole -Mode $null
        Disable-SrrQuickEdit -Native $n | Should -Be 'no console'
        $n.Calls.Count | Should -Be 0
    }
    It 'T173-02 SetConsoleMode returning false is "failed: ..."' {
        $n = New-FakeConsole -SetResult $false
        { $script:r = Disable-SrrQuickEdit -Native $n } | Should -Not -Throw
        $r | Should -Match '^failed: .+'
    }
    It 'T173-02 SetConsoleMode throwing is "failed: ..." and does not throw' {
        $n = New-FakeConsole -Throw
        { $script:r = Disable-SrrQuickEdit -Native $n } | Should -Not -Throw
        $r | Should -Be 'failed: SetConsoleMode refused'
    }
    It 'T173-02 the real Windows calls in this test process return one of the known results and never throw' {
        { $script:r = Disable-SrrQuickEdit } | Should -Not -Throw
        $r | Should -Match '^(off|already off|no console|failed: .+)$'
    }
}

Describe 'T173-03 a real console window' -Tag 'Integration' {
    It 'T173-03 a minimized console running the module ends with QuickEdit off and extended flags on' {
        $dir = New-TestDataPath
        $child = Join-Path $dir 'child.ps1'
        $result = Join-Path $dir 'result.txt'
        $script = @'
param([string]$Module, [string]$Out)
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace SrrTest173
{
    public static class Con
    {
        [DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int n);
        [DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
    }
}
"@
    Import-Module -Name $Module -Force -ErrorAction Stop
    $r = Disable-SrrQuickEdit
    $m = [uint32]0
    $null = [SrrTest173.Con]::GetConsoleMode([SrrTest173.Con]::GetStdHandle(-10), [ref]$m)
    [IO.File]::WriteAllText($Out, "$r|$m")
} catch { [IO.File]::WriteAllText($Out, 'error|' + $_.Exception.Message) }
'@
        [IO.File]::WriteAllText($child, $script)
        $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Module "{1}" -Out "{2}"' -f $child, (Join-Path (Get-RepoRoot) 'modules\ConsoleMode.psm1'), $result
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
            if ($parts[0] -eq 'no console') { Set-ItResult -Skipped -Because 'this machine gave the child no console input'; return }
            $parts[0] | Should -BeIn 'off', 'already off'
            ([int64]$parts[1] -band 0x40) | Should -Be 0
            ([int64]$parts[1] -band 0x80) | Should -Be 0x80
        } finally { Remove-TestDataPath $dir }
    }
}

Describe 'T173-04 SRRVRR.ps1 makes the call' {
    It 'T173-04 one Disable-SrrQuickEdit call, in a try, after the log module import and before Set-Step Reading settings, result logged, 8 steps' {
        $path = Join-Path (Get-RepoRoot) 'SRRVRR.ps1'
        $ast = Get-ScriptAst $path
        $cmd = [Management.Automation.Language.CommandAst]
        $calls = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Disable-SrrQuickEdit' }, $true))
        $calls.Count | Should -Be 1
        $try = $calls[0].Parent; while ($try -and $try -isnot [Management.Automation.Language.TryStatementAst]) { $try = $try.Parent }
        $try | Should -Not -BeNullOrEmpty
        $logImport = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Import-Module' -and $n.Extent.Text -match 'Logging\.psm1' }, $true))
        $logImport.Count | Should -Be 1
        $reading = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Set-Step' -and $n.CommandElements[1].Value -eq 'Reading settings' }, $true))
        $reading.Count | Should -Be 1
        $calls[0].Extent.StartOffset | Should -BeGreaterThan $logImport[0].Extent.EndOffset
        $calls[0].Extent.EndOffset | Should -BeLessThan $reading[0].Extent.StartOffset
        $try.Body.Extent.Text | Should -Match ([regex]::Escape("Write-SrrLog 'INFO' 'srrvrr' ('Click-to-select: ' + (Disable-SrrQuickEdit"))
        [regex]::Match([IO.File]::ReadAllText($path), 'Steps\s*=\s*(\d+)').Groups[1].Value | Should -Be '8'
    }
}
