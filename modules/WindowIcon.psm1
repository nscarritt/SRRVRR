# The SRRVRR mark on SRRVRR's own console window (v1.6.0, #158): WM_SETICON with SRRVRR.ico, big and small, once at
# startup. Nothing here may throw or stop startup; the result is a short string the caller logs.

# The three Windows calls, compiled once in a namespace of this module's own (C# 5, as Windows PowerShell 5.1 compiles it).
if (-not ('SrrWindowIconNative.WinT' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace SrrWindowIconNative
{
    public static class WinT
    {
        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")]
        public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam, uint flags, uint timeoutMs, out UIntPtr result);
    }
}
'@
}

# The icons from the last successful call, kept for the life of the process: a window shows an icon only while its
# handle is alive. A second call replaces and disposes the previous pair, so handles don't pile up.
$script:keptIcons = @()

function Get-SrrRealNative {
    @{
        GetConsoleWindow = { [int64][SrrWindowIconNative.WinT]::GetConsoleWindow() }
        IsWindowVisible  = { param($Window) [SrrWindowIconNative.WinT]::IsWindowVisible([IntPtr]$Window) }
        SendMessage      = { param($Window, $Message, $WParam, $LParam)
            # SendMessageTimeout with SMTO_ABORTIFHUNG (2) and 1 second: a hung console window cannot hold up startup.
            $r = [UIntPtr]::Zero
            if ([SrrWindowIconNative.WinT]::SendMessageTimeout([IntPtr]$Window, [uint32]$Message, [IntPtr]$WParam, [IntPtr]$LParam, 2, 1000, [ref]$r) -eq [IntPtr]::Zero) { throw 'the window did not answer within 1 second' } }
    }
}

# Returns 'set', 'no icon file', 'no window', 'hosted' (the console's window is not visible: Windows Terminal owns
# the visible one and can't be re-iconed) or 'failed: <message>'. Never throws.
# -Native is for tests: scriptblocks GetConsoleWindow, IsWindowVisible and SendMessage.
function Set-SrrWindowIcon {
    param([Parameter(Mandatory)][string]$IconPath, [hashtable]$Native)
    $big = $null; $small = $null; $sent = $false
    try {
        if (-not (Test-Path -LiteralPath $IconPath -PathType Leaf)) { return 'no icon file' }
        if (-not $Native) { $Native = Get-SrrRealNative }
        $window = [int64](& $Native.GetConsoleWindow)
        if ($window -eq 0) { return 'no window' }
        if (-not (& $Native.IsWindowVisible $window)) { return 'hosted' }
        Add-Type -AssemblyName System.Drawing
        $big = New-Object System.Drawing.Icon $IconPath, 32, 32
        $small = New-Object System.Drawing.Icon $IconPath, 16, 16
        $WM_SETICON = 0x80
        $sent = $true   # once a handle has been sent the window may use it, so the new pair must be kept even on failure
        & $Native.SendMessage $window $WM_SETICON 1 ([int64]$big.Handle)     # ICON_BIG
        & $Native.SendMessage $window $WM_SETICON 0 ([int64]$small.Handle)   # ICON_SMALL
        'set'
    } catch {
        'failed: ' + $_.Exception.Message
    } finally {
        if ($sent) {
            $old = $script:keptIcons
            $script:keptIcons = @($big, $small)
            foreach ($i in $old) { try { $i.Dispose() } catch { } }
        } else {
            foreach ($i in @($big, $small)) { if ($i) { try { $i.Dispose() } catch { } } }
        }
    }
}

Export-ModuleMember -Function Set-SrrWindowIcon
