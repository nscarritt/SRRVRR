# UAT: #183 SRRVRR Control shows the version and updates itself

About 30 minutes, on the gaming PC (Workstation role). You test; nothing merges until you say so.

Already done by the lead, so you don't need to:
- every automated check (Pester, the static checks and the JavaScript tests);
- a real update: a v1.5.1 copy restarted by Control's Restart code installed v1.6.0 from GitHub (51 files, each checked
  by SHA-256, the old ones backed up, the settings kept) and answered as v1.6.0;
- the real window, without administrator: "v1.6.0 is the newest release" on a running copy, and "Stopped (v1.5.1
  installed)" with "v1.6.0 is out (installed v1.5.1)" on a stopped one, which installed nothing.

## Setup
1. The lead stages the test copy in `C:\SRRVRR-test\183` (a Workstation settings file on port 8191) and an untouched
   second copy of it in `C:\SRRVRR-test\183-fresh`.
2. Don't run `Create-Shortcuts.ps1` in a test copy: its shortcuts would replace the live ones.
3. An elevated test copy adds its own firewall rules, "SRRVRR (test)", for its port; it never touches the live
   "SRRVRR" rules. The clean up removes them.

**Until this is released, the newest release (v1.6.0) does not have this change.** An update therefore puts v1.6.0's
files back over the test copy. The window you already have open then logs "Failed: ... Get-SrrControlRelease ... is
not recognized" and its version line goes blank. That is expected in this test only.

Commands used below:
- **Open** (opens Control):
  `powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\SRRVRR-test\183\SRRVRR Control.ps1'`
- **Older** (makes the copy look like an older install):
  `Set-Content -LiteralPath 'C:\SRRVRR-test\183\VERSION' -Value 'v1.5.1' -Encoding Ascii`
- **Fresh** (after an update, with Control closed):
  `powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\SRRVRR-test\183\SRRVRR.ps1' -Stop; Remove-Item -LiteralPath 'C:\SRRVRR-test\183' -Recurse -Force; Copy-Item -LiteralPath 'C:\SRRVRR-test\183-fresh' -Destination 'C:\SRRVRR-test\183' -Recurse`

## Steps
| # | Do | Expect |
|---|---|---|
| 1 | **Open**, say Yes to administrator | "Stopped (v1.6.0 installed)" and under it "v1.6.0 is the newest release" |
| 2 | Close Control, disconnect the network, **Open** again, then reconnect | "Couldn't check GitHub for a newer release" |
| 3 | Close Control, run **Older**, **Open** | "Stopped (v1.5.1 installed)" and "v1.6.0 is out (installed v1.5.1)"; nothing installs or starts by itself |
| 4 | Press **Restart** | It downloads and installs v1.6.0 and starts; the settings are kept and `C:\SRRVRR-test\183\backup` has the old files |
| 5 | Close Control, run **Fresh**, run **Older**, then run `powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\SRRVRR-test\183\SRRVRR Control.ps1' -Start` (what the new **SRRVRR** shortcut runs) | One administrator prompt; Control opens, Start runs by itself and installs v1.6.0 |
| 6 | Close Control, run **Fresh**, **Open**, press **Start**, start a game and wait for the Game card; close Control, run **Older**, **Open** | "v1.6.0 is out: it installs when your game has closed"; SRRVRR keeps running |
| 7 | Close the game and wait (the Game card keeps it 75 seconds; Control also wants the copy to have answered for 2 minutes since it was opened) | The log says "v1.6.0 is out: installing it and restarting SRRVRR (no game is running).", it installs and restarts once, and does not restart again |
| 8 | A failed install. Close Control, run **Fresh**, **Open**, press **Start**, close Control, run **Older**. In a second PowerShell window run **Lock** (below). **Open** and wait about 3 minutes | It downloads, stops SRRVRR, the log says "The update failed" (README.md) and "The previous files were put back from ...", SRRVRR starts again as before, and the version line says "v1.6.0 couldn't be installed automatically: press Restart to try again". It does not restart again |
| 9 | When the **Lock** window has finished (5 minutes), press **Restart** | It installs v1.6.0 and starts |

**Lock** (keeps one file of the test copy from being written for 5 minutes; it changes nothing):
`$f = [IO.File]::Open('C:\SRRVRR-test\183\README.md', 'Open', 'Read', 'Read'); Start-Sleep -Seconds 300; $f.Close()`

A failed download that must not stop SRRVRR is covered by tests (T183-12), not by a step here.

After the release (not in this UAT): run `Create-Shortcuts.ps1` in the live folder, then check that the **SRRVRR**
shortcut opens Control and presses Start.

## Results
Paste into the PR:

```
Story #183 UAT on <date>: steps 1-9 pass / step <x> failed: <what happened>
```

## Clean up
Close Control. In an administrator PowerShell:
`powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\SRRVRR-test\183\SRRVRR.ps1' -Stop; Get-NetFirewallRule -Group 'SRRVRR (test)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule; Remove-Item -LiteralPath 'C:\SRRVRR-test\183','C:\SRRVRR-test\183-fresh' -Recurse -Force`
