# Click-to-select off for SRRVRR's own console window (v1.6.0, #173). With QuickEdit on, a click in a classic console
# window starts a text selection, and while it is open Windows pauses every program that writes to that console, so
# SRRVRR stops answering its page. Copying text still works from the window menu (Edit > Mark). Nothing here may throw
# or stop startup; the result is a short string the caller logs.

# The three Windows calls, compiled once in a namespace of this module's own (C# 5, as Windows PowerShell 5.1 compiles it).
if (-not ('SrrConsoleModeNative.ConT' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace SrrConsoleModeNative
{
    public static class ConT
    {
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern IntPtr GetStdHandle(int nStdHandle);
        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
    }
}
'@
}

function Get-SrrRealConsole {
    @{
        GetInputHandle = { [int64][SrrConsoleModeNative.ConT]::GetStdHandle(-10) }   # STD_INPUT_HANDLE
        GetMode        = { param($Handle)
            $m = [uint32]0
            if ([SrrConsoleModeNative.ConT]::GetConsoleMode([IntPtr]$Handle, [ref]$m)) { [int64]$m } else { $null } }
        SetMode        = { param($Handle, $Mode) [SrrConsoleModeNative.ConT]::SetConsoleMode([IntPtr]$Handle, [uint32]$Mode) }
    }
}

# Returns 'off' (it was on and is now off), 'already off', 'no console' (no console input, e.g. redirected) or
# 'failed: <message>'. Never throws.
# -Native is for tests: scriptblocks GetInputHandle, GetMode (null when the call fails) and SetMode (true or false).
function Disable-SrrQuickEdit {
    param([hashtable]$Native)
    try {
        if (-not $Native) { $Native = Get-SrrRealConsole }
        $handle = [int64](& $Native.GetInputHandle)
        if ($handle -eq 0 -or $handle -eq -1) { return 'no console' }   # none, or INVALID_HANDLE_VALUE
        $mode = & $Native.GetMode $handle
        if ($null -eq $mode) { return 'no console' }
        $ENABLE_QUICK_EDIT_MODE = 0x40
        $ENABLE_EXTENDED_FLAGS = 0x80   # must be set for Windows to apply a QuickEdit change
        if (([int64]$mode -band $ENABLE_QUICK_EDIT_MODE) -eq 0) { return 'already off' }
        $new = ([int64]$mode -band (-bnot [int64]$ENABLE_QUICK_EDIT_MODE)) -bor $ENABLE_EXTENDED_FLAGS
        if (-not (& $Native.SetMode $handle $new)) { return 'failed: Windows refused the new console mode' }
        'off'
    } catch {
        'failed: ' + $_.Exception.Message
    }
}

Export-ModuleMember -Function Disable-SrrQuickEdit
