# SRRVRR on its own: a server install that needs nothing else

Status: the owner said to build it, 2026-12-21. Project 1 of 2. Project 2 is the deploy pipeline (#138), which gets
its own design; what it needs from this one is in "What the pipeline builds on".

"The boot launcher" below is the separate project that starts the home server's apps at boot and, today, also ships
SRRVRR.

## Why

The owner wants the latest release on both machines, the server and the workstation, at the same time. Today that can't
happen: the server takes SRRVRR only inside a boot launcher release, which has to be built, staged and installed by hand
for each SRRVRR release. On 2026-12-21 the server ran v1.3.0 while the newest release was v1.5.1.

SRRVRR therefore has to stop being a part of the server's setup, and be installed, started and updated by its own
release. The workstation already works that way: it runs from `Start SRRVRR.bat`, and keeps doing so.

## Goals

- **G1.** One installer sets SRRVRR up as a server on any machine, with or without the boot launcher, Valheim or Plex.
- **G2.** An installed SRRVRR starts by itself, restarts after a crash, and stays stopped after a requested stop, a
  settings error or a refusal to start.
- **G3.** A SRRVRR release reaches the server with no boot launcher release.
- **G4.** What a copy shows is chosen by feature, not by which machine it is. Both existing settings files keep working
  unchanged.
- **G5.** The server moves over with its settings, history, logs and sensor library, and can go back.
- **G6.** The workstation keeps `Start SRRVRR.bat`, its own window and `Stop SRRVRR.bat`, and can start by itself when the
  user signs in (owner, 2026-12-21).

## Non-goals

- Automatic updates, tests of a new release on the machine, and going back by itself: project 2.
- Managing Valheim or Plex. The boot launcher keeps both.
- The server's installer, runner or SRRVRR Control for the workstation (owner, 2026-12-21).
- Any machine that isn't Windows, or a package manager (winget, MSI).

## What would make this a failure

- The server needs a boot launcher release for a SRRVRR release, for any reason.
- On an installed server, a program without administrator rights can change code that SRRVRR runs as SYSTEM.
- The workstation loses its window, or its FPS, Steam or WSL readings.
- An update or the move loses settings, history or logs.

## Constraints

- Windows PowerShell 5.1, plain ASCII, nothing to install first.
- The web API has been frozen since 1.0.0: fields may be added, never renamed, removed or changed in type.
- The exit codes (0, 2, 3, anything else), `SRRVRR.ps1 -Stop` and `state\stop-requested` keep their meaning.
- This repo is public: no machine names, install folders or addresses beyond the defaults and the existing examples.
- Running from a plain folder with `Start SRRVRR.bat`, a git checkout and test copies all keep working with no install.
- Builds on SRRVRR Control (#160, v1.6.0), which must merge first: its `modules\Release.psm1` already downloads,
  unpacks, backs up and copies a release.

## Approaches

**How SRRVRR relates to the boot launcher**

| | Trade-off |
|---|---|
| **Completely separate (chosen)** | SRRVRR brings its own boot start, crash restarts and file check. The same on any server. |
| Started by the launcher, versioned by SRRVRR | Less to build, but the server stays a special case and the pipeline needs two ways to restart SRRVRR. |
| Automate the launcher's release for each SRRVRR release | Keeps everything as it is, but every release still replaces the server's whole setup to change one app. |

The owner's reason for the work (both machines at the same time) settles this on the first.

**How the pipeline delivers a release** (owner's choice, 2026-12-21): each machine pulls the published release. Rejected:
one machine pushing to the other (each would need administrator access to the other, and both must be on), and pulling
with an agreed switch time (one machine being off blocks the other).

## Decisions

### D1 How each role runs (owner, 2026-12-21)

| Role | Starts | Runs as | Managed by |
|---|---|---|---|
| `Server`, installed | With Windows, before anyone signs in | SYSTEM | The installer, the runner and SRRVRR Control |
| `Workstation` | `Start SRRVRR.bat`, run by the user or at sign-in | That user, in its own window | The `.bat` files |

- The workstation has to run in the user's session anyway: FPS (RivaTuner's shared memory), Steam and `.wslconfig` belong
  to the signed-in user, and SYSTEM can't see them.
- The installer with `Role = 'Workstation'` changes nothing: it says to use `Start SRRVRR.bat` and ends.
- A Server can still run from a plain folder with `Start SRRVRR.bat`, as today.
- **Starting at sign-in (workstation).** `Set-Autostart.ps1 -On` or `-Off`; `-WhatIf` says what it would do.
  - First step, the default: a shortcut in the user's Startup folder that runs `Start SRRVRR.bat` minimized. Windows'
    administrator prompt appears as it does today and the user answers it. Turning this on needs no administrator.
  - Later, `-Administrator`: a sign-in task for that user with highest privileges, so there is no prompt. It is refused
    unless only SYSTEM and Administrators can change the folder's code and settings, and it offers to set that. Otherwise
    any program the user runs could change what starts as administrator.
  - Only one of the two is ever on. A copy already running from the folder is left alone.

### D2 The install folder

- Default `%ProgramFiles%\SRRVRR`; `-Folder` chooses another. Local NTFS drives only, never inside a network share
  (the rules `Resolve-DataPath` already has).
- Only SYSTEM and Administrators can change anything in the folder, because SYSTEM runs it. The installer sets this and
  checks it afterwards, and stops if it isn't so. Others can read the folder except
  `SRRVRR.config.psd1`, which holds secrets and is readable by SYSTEM and Administrators only.
- This is for installed servers. A workstation's folder is the user's own, as today.
- `DataPath` works as before.

### D3 The installer

`Install SRRVRR.bat` runs `Install-SRRVRR.ps1`, which asks for administrator once. It is run from an unpacked release.

- **Install:** checks first and changes nothing if a check fails (Windows version, folder, port free or held by the copy
  being replaced, settings file valid). Then it copies the release with `Install-SrrRelease`, sets permissions, writes the
  install record, registers the task, starts it, and waits up to 120 seconds for `/stats` to answer with the new version.
- **Run again** on an installed folder: updates or repairs it. Settings, `state`, `logs` and `lib` are never written.
  Code files the old version had and the new one doesn't are moved to the backup, so no stale code is left to load.
- **`-MoveFrom <folder>`:** copies the settings file, `state`, `logs` and `lib` from another SRRVRR folder, after stopping
  that copy cleanly. The old folder is left as it was. If its settings name a `DataPath`, the data already lives there
  and is used in place, not copied.
- **`-ReplaceTask <path\name>`:** disables (never deletes) the task that started the old copy, and records its name.
- **`-GoBack`:** stops this copy, disables its task, enables the recorded old task and starts it.
- **`-Uninstall`:** removes the task, the shortcuts, the firewall rules and the code; keeps settings, `state` and `logs`
  and says where they are.
- `-WhatIf` lists what would change. Every question has a parameter, so it can run with no questions.
- If a step fails after changes began, it says which step, what was changed and how to get back, in plain words.

**The install record,** `install.json` in the folder: format version, task name, the SRRVRR version, the time, and the old task if one was replaced. It has no secrets. Its presence is what makes a folder
"installed".

### D4 The runner

On an installed server the task runs `Run-SRRVRR.ps1`, which starts `SRRVRR.ps1`, waits for it and decides what its end means. These are the
rules the boot launcher applies today, now in SRRVRR:

| SRRVRR ended | Runner |
|---|---|
| Within 60 s of `state\stop-requested` being written | Requested stop: ends |
| Exit code 0, 2 or 3 | Ends, and logs which |
| Anything else | Crash: restarts after 10 s, up to 3 times in 10 minutes, then ends and logs it |

- It writes `logs\runner-YYYY-MM-DD.log` in plain sentences, kept for `LogRetentionDays`.
- SRRVRR's console output goes to a file in `logs`, with the previous one kept.
- It does not wait for the network, unlike the launcher: SRRVRR rechecks the machine's addresses every minute.
- **File check.** At install, every code file's SHA-256 is written to `installed.sha256`, including the sensor library in
  `lib` (`Install-TemperatureSensors.ps1` updates those lines). Before each start the runner compares them. A changed,
  missing or extra code file (outside the settings, `state`, `logs` and `backup`) means it doesn't start, logs the file's name, and says to run the installer again. This
  catches damage and accidents; the folder's permissions are the protection.
- Only one runner per folder: a second one says so and ends.
- SRRVRR Control gets a **Start with Windows** checkbox. It turns the task's startup trigger on or off, not the task, so Start keeps
  working.

### D5 SRRVRR Control is for the server

- SRRVRR Control works only with `Role = 'Server'`. On a Workstation it says to use `Start SRRVRR.bat` and
  `Stop SRRVRR.bat`, and closes; `Create-Shortcuts.ps1` makes no shortcut for it there.
- In an installed folder, Start and Restart run the task instead of `Start SRRVRR.bat`. Stop is unchanged.
- **Control replaces the console window, so it shows what the window showed (owner, 2026-12-21).**
  - While SRRVRR starts: the current step and its count ("Step 5 of 8: Starting the background samplers"), a progress bar
    that follows the steps, and each detail line and warning as it is written.
  - While it runs: version, address, how long it has been up, and a sign of life that moves only while `/stats` answers. If
    answers stop, it says so and since when.
  - When it stops, crashes, restarts or refuses to start: what happened and why, in a sentence, and "restart 2 of 3".
  - This holds whoever started it: Windows at boot, a button, or an update. Opening Control halfway through shows the steps
    so far, then follows along. It reads SRRVRR's own log (which already gets every startup line), the runner's log and
    `/stats`; closing it stops nothing.
  - An install shows its steps the same way. The view takes any named list of steps, so project 2 can show downloading,
    testing, switching and going back in it.
- Start never installs an update. When a newer release is out, a button names it and installs it.
- It updates only an installed folder. A plain folder, a checkout, or a copy the boot launcher owns has no install record
  and is never updated.
- This turns v1.6.0's rule around (#160: update a Workstation, never a Server). The reason for not updating a Server was the
  launcher's pinned hashes, which go away here. How a workstation gets its updates is project 2's to design, around
  `Start SRRVRR.bat`.

### D6 Features instead of a machine type

A new setting, `Features`, is a table of switches. Anything left out follows `Role`:

| Feature | Server | Workstation |
|---|---|---|
| `Processes` (the Valheim and Plex table, with per-program network) | on | off |
| `VideoMemory` (the tile, spill warning and GPU power detail) | off | on |
| `MemoryDetail` (committed memory and paging) | off | on |
| `TopPrograms` | off | on |
| `AiServer` | off | on |
| `Games` | off | on |

- `Role` stays, as the set of defaults, so a settings file without `Features` gives exactly what it gives today.
- An unknown feature name or a value that isn't `$true` or `$false` is a settings error (exit code 2).
- `ComfyUi` now follows the `AiServer` feature, not the role. Anything that controls or watches the server stays with
  `Role = 'Server'` whatever the features say: the Valheim buttons, the Discord player notices and SRRVRR Control (D5).
- `/stats` gains `features`, a table of booleans. `role` stays. The page uses `features`, and falls back to `role` for an
  older peer.
- The history lines follow the features. Turning one on or off keeps the history of the others.
- `Games` or `AiServer`'s WSL row on an installed server: allowed, with a startup line saying which readings will be missing.

### D7 Valheim without the boot launcher's folder

| New setting | Default | What it is |
|---|---|---|
| `ValheimStartScript` | `''` | The `.ps1` the Start button runs |
| `ValheimStopScript` | `''` | The `.ps1` the Stop button runs |
| `ValheimLogFile` | `''` | The console log that Discord player notices follow |

- An empty one is worked out from `ServerAppsFolder`, as today, including the `-App Valheim -NoPause` arguments. So the
  server's settings file needs no change. A script named directly gets no arguments.
- A missing script turns that button off with one startup line. It is not an error, and nothing else is affected.
- These scripts run as administrator or SYSTEM, so a script that others can change is refused, with a line saying why.

### D8 Moving the server

1. Publish the SRRVRR release with the installer.
2. On the server, run the installer once: `-MoveFrom` the current folder, `-ReplaceTask` the launcher's
   SRRVRR task. SRRVRR is on the new version when this ends. Expected downtime: under 2 minutes.
3. Release a boot launcher version that no longer ships, starts, stops, checks or lists SRRVRR. Tracked in that project.
4. After a week without trouble, the owner deletes the old folder.

- **Between 2 and 3** the launcher's own status window shows SRRVRR as off, and its "start everything" can't start it.
  Valheim and Plex are unaffected. Its installer must not be run in this time, because it would set its SRRVRR task up
  again. If the old copy is ever started, it refuses with exit code 3, because the port is taken.
- **Going back** is `-GoBack`. History recorded since the move stays in the new folder and isn't copied back.

### D9 Documents

- The README's Quick start stays `Start SRRVRR.bat`; a new section, "Installing on a server", covers the installer.
- "Running SRRVRR at boot" describes the installer, and keeps the launcher contract for anyone with their own launcher.
- `Role` is described as a set of defaults. The changelog carries upgrade notes for both.

## What the pipeline builds on

Owner's decisions so far, for project 2: each machine pulls; "latest" means a published release; new releases are tested
automatically, a bad one is reverted automatically, and the reason is written in words a person can read.

This project provides, so project 2 doesn't have to reopen it: the install record (which server folders may be updated, and
how to restart them), one install function that works on any folder, backups that can be put back, a file
check, a runner that reports why SRRVRR ended, and a server folder that is safe for
unattended updates.

For the workstation, project 2 has to work with a copy started from `Start SRRVRR.bat`: the likely shape is that the `.bat`
applies a waiting release and starts SRRVRR again in the same window, and that a copy that isn't running updates the next
time it is started. It also needs the workstation to run from an unpacked release: a git checkout has no version to compare.

## Testing

- **Unit (Pester):** the runner's decision table with a fake clock and stub scripts (the cases of `FakeLauncher.ps1`), the
  file check, permission rules, the install record, feature defaults for both roles, the Valheim paths.
- **No change for existing settings:** for a settings file of each role, `/stats` differs from v1.6.0's only by
  `features`, and the history lines are the same.
- **On a test copy:** install, run again, `-MoveFrom`, crash and restart, requested stop, `-GoBack` and `-Uninstall`, with a
  test task name, a temporary folder and a port from 8190 to 8199.
- **A repeatable integration suite (owner, 2026-12-22).** A pull request that is ready to merge should be one we are most confident
  works, and that confidence is built up over time. The scenarios above run on every pull request on GitHub's throwaway Windows
  machine, with a real SYSTEM task and real permissions. Every story adds its own, listed in `docs/integration-tests.md`.
- **Owner UAT:** the server after a real restart with nobody signed in; the workstation from `Start SRRVRR.bat` and at sign-in,
  with a game showing FPS; the Valheim buttons; opening both pages from a phone.

## Order of work

Each is one story and one PR, and `main` stays releasable after each.

1. The runner and the file check.
2. The installer: install, run again, uninstall.
3. Moving and going back.
4. Control: Server only, installed folders, the update rule, Start with Windows.
5. Starting at sign-in on a workstation.
6. The Valheim paths.
7. Features.
8. README, UAT and the release. Then the server's move, then the launcher's release.

## Calls made here, not by the owner

- `%ProgramFiles%\SRRVRR` as the default folder.
- SRRVRR Control closes with a message on a Workstation, rather than being left out of the release.
- The runner doesn't wait for the network.
- Scripts that others can change are refused for the Valheim buttons.
- One switch for the Processes table and per-program network, since the numbers only show there.
- Old tasks are disabled, never deleted.
- `-GoBack` doesn't merge history.

## Left to the builder

Function names and module split, the wording of messages, the exact checks before an install, and how the installer asks
its questions, within the decisions above.
