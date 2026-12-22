# Standalone install: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task by task.
> Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** SRRVRR installs, starts, restarts and updates on a server by itself, and a workstation can start it at sign-in.

**Architecture:** Modules hold the rules and take everything that touches Windows as scriptblocks, so tests use fakes. Thin
scripts connect them to Windows. A repeatable integration suite runs the real thing on GitHub's throwaway Windows machine for
every pull request.

**Tech Stack:** Windows PowerShell 5.1, Task Scheduler cmdlets, Windows Forms, Pester 6.2.0, node's test runner for the page.

**Spec:** `docs/specs/2026-12-21-srrvrr-standalone-install-design.md`

**Method:** cost-efficient agents write the code and tests; the session that owns the plan writes these requirements, reviews
every diff, and does the final review and UAT (owner, 2026-12-22). One branch and one draft pull request per task, stacked.

## Global Constraints

- Windows PowerShell 5.1, plain ASCII in every code file, `.bat` files with CRLF, nothing to install first.
- Files in `modules\` never use `Get-Date`, `[DateTime]::Now`, `Write-Host`, `Read-Host`, `exit`, `$global:` or `[Console]`; time
  comes from a `-Clock` scriptblock that returns `[DateTimeOffset]`; `Import-Module` uses `$PSScriptRoot` (tests T47-08, T47-09).
- Every `It` name starts with its test id (`T170-01 ...`). Each id gets one row in section 6 of
  `docs\plans\2026-10-29-srrvrr-core-test-plan.md` (a new `### 6.NN` heading per task, before `## 7. Traceability`) and appears in
  a requirement row in section 7. `Traceability.Tests.ps1` fails otherwise. The ids are this plan's numbers, not issue numbers.
- Every new shipped top-level file is named in the README paragraph that starts "When updating," (T51-02 reads `git ls-tree HEAD`,
  so commit before running it).
- `/stats` fields are only added, never renamed, removed or retyped. Exit codes 0, 2, 3, `SRRVRR.ps1 -Stop` and
  `state\stop-requested` keep their meaning.
- An existing settings file of either role behaves exactly as before.
- The repo is public: no real machine names, folders, addresses or user names. `tools\Test-NoPrivateInfo.ps1` must pass; do not
  write a path under a Windows profile folder, even as an example.
- Tests on a real machine never touch a live SRRVRR, ports 8090 to 8099, or a task they didn't make. Test copies use 8190 to 8199.
- `@($list)` on an empty `List[object]` throws in PowerShell 5.1: use `.ToArray()`.
- Messages a person reads are full sentences that say what happened and what to do.

## The integration suite (owner, 2026-12-22: "when a PR is ready to merge, we should be most confident it works")

- `tests\integration\*.Tests.ps1`, tag `Install`. Run by `tools\Invoke-Checks.ps1 -Install`, which refuses outside GitHub Actions
  exactly as `-Elevated` does, because the tests make SYSTEM tasks and change permissions.
- CI runs it as its own job, `integration`, beside `checks`, on every pull request.
- `tests\integration\Harness.psm1` builds releases, starts and stops, waits for `/stats`, and always cleans up.
- `docs\integration-tests.md` lists each scenario in one plain line. Every story adds its own. A pull request is marked ready only
  when both jobs pass.

## Review Focus

1. **A folder with a space or an apostrophe in its path:** the task and the runner start the right file (T170-08, I-01).
2. **The clock jumps during a crash loop:** never more than 3 restarts without a 10-minute gap (T170-03).
3. **The installer is stopped half way:** the next run finishes it, and the message says how to get back (T171-08).
4. **`installed.sha256` is missing or cut short:** SRRVRR does not start, and the log says what to do (T170-05).
5. **The old copy can't be stopped:** nothing is changed and the old task stays on (T172-04).

---

### Task 1: The runner, the file check and the integration suite

**Files:**
- Exists as an uncommitted draft, correct it to match this text: `modules\Runner.psm1`, `Run-SRRVRR.ps1`
- Create: `tests\Runner.Tests.ps1`, `tests\integration\Harness.psm1`, `tests\integration\Runner.Tests.ps1`, `docs\integration-tests.md`
- Modify: `modules\EventLog.psm1`, `tests\EventLog.Tests.ps1`, `tools\Invoke-Checks.ps1`, `tests\PesterConfiguration.psd1`,
  the workflow file in `.github\workflows`, `README.md`, the core test plan

**Interfaces, produced:**
- `Get-SrrCodeFiles -Folder` -> `[string[]]` sorted relative paths. Skips, at the top level only, `SRRVRR.config.psd1`,
  `SystemMonitor.config.psd1`, `install.json`, `installed.sha256`, and the folders `state`, `logs`, `backup`, `staging`.
- `Write-SrrFileList -Folder [-Only <top folder>]` writes `installed.sha256`, one `<64 lower-case hex>  <relative path>` per line.
  `-Only lib` replaces just the lines under `lib\` and keeps every other line as it is; it throws when the list is missing or
  damaged, so it can never approve a changed file elsewhere.
- `Test-SrrFileList -Folder` -> `[string[]]` problems, empty when all is well.
- `Get-SrrEndReason -ExitCode -MarkerAt -StartedAt -EndedAt` -> `@{ Restart; Text }`.
- `Test-SrrRestartAllowed -Restarts -Now` -> `[bool]`.
- `Lock-SrrRunner -Folder` -> the open lock file or `$null`.
- `Invoke-SrrRunner -Folder -Clock -Start -Log -Wait` -> `'ended'`, `'gave up'` or `'refused'`.
- `Harness.psm1`: `New-TestRelease -Destination [-Version v9.0.0] [-Port 8190]` (built with `git archive HEAD` like
  `tools\New-TestBuild.ps1`, but with `VERSION` set to the given version and no `TESTBUILD.txt`, and a settings file with that
  port), `Wait-Stats -Port -Seconds` -> the `/stats` object or `$null`, `Stop-Install -Folder`.

**Corrections to the draft:** add `staging` to the skipped folders; add `-Only`; the refusal text ends "Unpack the release again and
run its Install SRRVRR.bat to put them right."; `Run-SRRVRR.ps1` calls `Remove-OldLogs` on its own `logs` folder before each
start (days from `LogRetentionDays`, or 31 when the settings can't be read), because with a `DataPath` nothing else cleans it.
`EventLog.psm1`'s `$script:LogNamePattern` accepts `runner` beside `events` and `srrvrr`.

- [ ] **Step 1: Write the failing unit tests** in `tests\Runner.Tests.ps1`:
  - T170-01 `Get-SrrEndReason` with no marker: 0, 2 and 3 give `Restart = $false` and texts matching `stopped normally`,
    `SRRVRR.config.psd1` and `refused to start`; 1, -1 and 1067 give `$true` and name the code.
  - T170-02 a marker 59 s before the end is a requested stop even with exit code -1; 61 s before is a crash; one written before
    this start is ignored; one 5 s after the end counts, 6 s after does not.
  - T170-03 restarts at 0, 1 and 2 minutes: a 4th at 9 min 59 s is refused, at 10 min 1 s allowed; a restart 1 hour in the
    future still counts.
  - T170-04 a folder with one file in each of the top level, `modules`, `web\img`, `lib\X`, `state`, `logs`, `backup`, `staging` and
    the four skipped files: exactly the first four are listed. A file `modules\state\x.psm1` is listed too.
  - T170-05 no problems right after writing; then one test each for: a changed file, a missing file, an extra `modules\evil.psm1`
    (each named in its own sentence), an extra `modules\note.txt` (no problem), a missing list, an empty list, a line cut
    short, a list without `SRRVRR.ps1`.
  - T170-06 `Invoke-SrrRunner` with a fake start: codes 1, 1, 0 start 3 times and wait 10 s twice, `ended`; 1, 1, 1, 1 with a
    steady clock start 4 times, `gave up`; a file changed during the first run gives `refused` after 1 start; the marker file is
    deleted after a requested stop; the log has "restart 1 of 3" and "restart 2 of 3".
  - T170-07 `Lock-SrrRunner` twice for one folder: the second is `$null`; after disposing the first, it works again.
  - T170-08 (tag `Integration`) the real `Run-SRRVRR.ps1`, copied with the modules it imports to a folder named `it's a test`, with
    a stub `SRRVRR.ps1` that writes a file and exits 0: exit code 0, the stub ran, and `logs\runner-<date>.log` holds
    "Starting SRRVRR." and "stopped normally". With a stub that exits 3: exit code 0, one start.
  - T170-09 `Write-SrrFileList -Only lib` after changing both `lib\a.dll` and `modules\x.psm1`: only `modules\x.psm1` is still a problem.
  - In `tests\EventLog.Tests.ps1`, T170-10 `Remove-OldLogs` removes an old `runner-2026-01-10.log` and keeps `runner-2026-1-1.log`.
- [ ] **Step 2: Run them.** `powershell -NoProfile -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1 -Path tests\Runner.Tests.ps1`.
  Expected: failures for the corrections, not for missing files.
- [ ] **Step 3: Correct the module and script** until they pass.
- [ ] **Step 4: The integration suite.** Add `-Install`, the tag's exclusion, the CI job and the harness. First scenario, in
  `tests\integration\Runner.Tests.ps1`, T170-11 "I-00": a real SRRVRR built by the harness on port 8190, started with
  `Run-SRRVRR.ps1`, answers `/stats` within 120 s; its `SRRVRR.ps1` process is killed and it answers again within 60 s, and the log
  says it crashed; `SRRVRR.ps1 -Stop` ends both processes, and nothing starts again within 20 s.
- [ ] **Step 5: README and test plan rows; run the whole of `tools\Invoke-Checks.ps1`; commit.**

### Task 2: The installer

**Files:**
- Create: `modules\Protection.psm1`, `modules\Install.psm1`, `modules\InstallWindows.psm1`, `Install-SRRVRR.ps1`,
  `Install SRRVRR.bat`, `tests\Protection.Tests.ps1`, `tests\Install.Tests.ps1`, `tests\integration\Install.Tests.ps1`
- Modify: `modules\Release.psm1`, `modules\ControlApp.psm1` (export `Read-SrrStats`), `Install-TemperatureSensors.ps1`, README, test plan

**Interfaces, consumed:** Task 1's file list; `Install-SrrRelease`; `Resolve-SrrPath`, `Test-PathInShare`, `Get-ShareList`,
`Get-SrrFileSystem`, `Get-SrrDriveType` from `DataFolder.psm1`; `Get-SrrVersion`, `Get-SrrCopyKind`, `Select-SRRVRRProcess`,
`Get-FirewallRulePlan` from `Control.psm1`.

**Interfaces, produced:**
- `Protection.psm1`. Trusted accounts: SYSTEM `S-1-5-18`, Administrators `S-1-5-32-544`, TrustedInstaller
  `S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464`. A rule that is inherit-only does not count for the item itself.
  - `Get-SrrAclProblem -Acl <FileSystemSecurity> -Name <text> -Kind Item|Parent|Drive|Secret` -> `[string[]]`. `Item`: owner not
    trusted, or another account has any write, delete, change-permissions or take-ownership right, including the generic
    forms `0x10000000` and `0x40000000`. `Parent`: owner not trusted, or another account may delete it, delete what is in it,
    change permissions or take ownership (adding files is fine). `Drive`: as `Parent`, but a delete right on the root itself is
    fine. `Secret`: as `Item`, and another account may not read either.
  - `Test-SrrProtectedPath -Path [-ReadAcl {param($path)}]` -> `[string[]]`: the item as `Item`, every folder above it as `Parent`,
    the root as `Drive`, and any junction or link on the way is a problem.
  - `New-SrrFolderAcl -Kind Folder|Secret|Child` -> the security object to write. Folder, as SDDL:
    `O:BAG:BAD:PAI(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)`. Secret: `O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)`. Child:
    owner BA, no rules of its own, inheriting.
  - `Set-SrrFolderProtection -Folder` applies them to the folder, everything in it, and both settings file names, and throws on a
    junction or link inside. `Test-SrrFolderProtection -Folder` -> `[string[]]`, at most 5 plus "and N more".
- `Install.psm1`:
  - `Read-SrrInstallRecord -Folder` -> hashtable or `$null` (missing, damaged, or `Format` not 1). `Write-SrrInstallRecord -Folder
    -Record`. Keys: `Format` = 1, `Complete`, `Task`, `Version`, `InstalledAt` (round-trip text), `OldTask`, `MovedFrom`.
  - `Get-SrrInstallProblem -Plan -Facts` -> `[string[]]`. `Plan`: `Source`, `Folder`, `Task`, `MoveFrom`, `ReplaceTask`. `Facts` is what
    was read from the machine, so this is a pure function.
  - `Invoke-SrrInstall -Plan -Actions -Clock -Log -Progress` -> `@{ Ok; Step; Text }`.
  - `Invoke-SrrUninstall -Folder -Actions -Log` -> the same.
  - `Complete-SrrUpdate -Folder -Version -Clock`: after new code was copied into an installed folder, writes the file list and
    the record's version. Task 4 uses it.
- `InstallWindows.psm1`: `Get-SrrInstallFacts -Plan`, `New-SrrInstallActions -Plan` -> the hashtable of scriptblocks `Stop`, `Protect`,
  `CheckProtection`, `RegisterTask`, `StartTask`, `StopTask`, `RemoveTask`, `DisableTask`, `EnableTask`, `Stats`, `RemoveFirewall`,
  `RemoveShortcuts`. Nothing else in the project makes or changes a task.
- `Install-SrrRelease` gains `-RemoveStale`: files in the folder that aren't kept and aren't in the release go to the backup.
  `install.json`, `installed.sha256` and the `staging` folder join the kept items.

**Rules:**
- The steps, in this order, with these names: `check`, `stop`, `folder`, `record`, `copy`, `protect`, `files`, `task`, `start`, `answer`.
  The folder is protected in `folder`, before any code is copied into it, so nobody can swap a file in between. The record is
  written with `Complete = $false` in `record` and `$true` after `answer`.
- The task: at startup, as SYSTEM with highest privileges, runs
  `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "<folder>\Run-SRRVRR.ps1"` by its full path in System32,
  works in the folder, has no time limit, ignores a second start, runs on batteries, priority 5. Default name `SRRVRR`.
- Refused in `check`, each with its own sentence, and nothing changed: not an administrator; the source is the install folder itself;
  the source has no `SRRVRR.ps1` or no release version; the source has `TESTBUILD.txt` unless the task name starts `SRRVRR-test`;
  the folder is a drive root, on a network or removable drive, not NTFS, or inside a shared folder; it has content but no
  install record; a link in its path or a folder above it that others can change; the settings file is not valid; `Role` is
  `Workstation` (the sentence names `Start SRRVRR.bat`); the port is in use and no copy being replaced is running.
- Settings: the install folder's own file wins; else the source folder's file is copied; else the defaults are used.
- `answer` waits up to 120 s for `/stats` with the new version. If it doesn't come, the text gives the last line of the runner's log.
- `-WhatIf` prints the steps and changes nothing, and needs no administrator. `-NoPause` for unattended use. Asking for
  administrator passes every parameter on, as `Install-TemperatureSensors.ps1` does.
- `-Uninstall` runs only with an install record; keeps the settings file, `state` and `logs`, says where they are; removes everything
  else in the folder, the task, the firewall rules from `Get-FirewallRulePlan`, and only shortcuts that point into this folder.
- `Install-TemperatureSensors.ps1` ends with `Write-SrrFileList -Only lib` when the folder has an install record.

- [ ] **Step 1: Write the failing unit tests:**
  - T171-01 `Get-SrrAclProblem`, from SDDL text: Program Files' own rules are fine as `Parent`; the default rules of a drive root are
    fine as `Drive`; a Users modify rule is a problem as `Item` and as `Parent`; an inherit-only full-control rule is not; an untrusted
    owner is; a generic-write rule is; a Users read rule is a problem only as `Secret`.
  - T171-02 `Test-SrrProtectedPath` with fake ACLs: a bad folder two levels up is named; a link on the way is named.
  - T171-03 the record round-trips; missing, empty, half-written and `Format = 2` all read as `$null`.
  - T171-04 `Get-SrrInstallProblem`: one case for each refusal above, checking the words that tell the user what to do; and no
    problem for a good plan, a good re-run, and a busy port held by the copy being replaced.
  - T171-05 `Invoke-SrrInstall` with recording fakes: exactly the ten steps in order; `Protect` runs before the first file is
    copied; the record says `Complete` only at the end.
  - T171-06 a second install over the first: settings, `state`, `logs` and `lib` are byte-identical, a stale `modules\old.psm1` is in
    the backup and gone from `modules`.
  - T171-07 `/stats` answering with the old version until the time runs out: not Ok, step `answer`, and the text holds the runner
    log's last line.
  - T171-08 a throw injected at each step after `check`: `Step` names it, the text says what to do, and a clean second run ends Ok.
  - T171-09 uninstall with fakes keeps exactly the settings, `state` and `logs`; without a record it refuses and deletes nothing.
  - T171-10 `Install-SRRVRR.ps1 -WhatIf` as a real process without administrator: exit 0, lists the steps, and the target folder
    is not made.
  - T171-11 `Complete-SrrUpdate` makes `Test-SrrFileList` clean again and changes only the record's version and time.
- [ ] **Step 2: Run them, see them fail, write the code, see them pass.**
- [ ] **Step 3: Integration scenarios** (`tests\integration\Install.Tests.ps1`, task names `SRRVRR-test-<8 hex>`, ports 8190 to 8199,
  a folder with a space and an apostrophe under `%ProgramFiles%`):
  - T171-12 "I-01" install: Ok; `/stats` answers with the version; the process runs as SYSTEM; every file passes
    `Test-SrrFolderProtection`; a standard user made for the test can read `SRRVRR.ps1`, can't write to `modules`, and can't read the
    settings file.
  - T171-13 "I-02" install a newer release over it: the settings and history files are unchanged, the new version answers.
  - T171-14 "I-03" a changed module: after a stop, starting the task does not start SRRVRR, and the runner log names the file; installing
    again repairs it.
  - T171-15 "I-04" uninstall: no task, no process, no firewall rule, no code; settings, `state` and `logs` still there.
- [ ] **Step 4: README ("Installing on a server"), test plan rows, `docs\integration-tests.md`, all checks, commit.**

### Task 3: Moving from another copy, and going back

**Files:** modify `modules\Install.psm1`, `modules\InstallWindows.psm1`, `Install-SRRVRR.ps1`, `tests\Install.Tests.ps1`, README, test
plan; create `tests\integration\Move.Tests.ps1`.

**Interfaces, produced:** `Invoke-SrrGoBack -Folder -Actions -Log -Progress` -> `@{ Ok; Step; Text }`; `Copy-SrrData -From -To -DataPath` ->
the number of files. Parameters `-MoveFrom <folder>`, `-ReplaceTask <\path\name>`, `-GoBack`.

**Rules:**
- With `-MoveFrom`, the steps gain `old task` after `record` and `move` before `copy`. `stop` stops the old copy with its own
  `SRRVRR.ps1 -Stop` and checks that it is gone before anything is changed.
- `Copy-SrrData` copies the settings file (either name), `state`, `logs` and `lib`, never `*.lock` or `stop-requested`, and checks every
  copy's SHA-256. With a `DataPath` in the old settings, only the settings file and `lib` are copied. The old folder is never written to,
  except the stop marker that `-Stop` itself makes.
- `-ReplaceTask` disables the named task and never deletes it. A task that doesn't exist is refused in `check`. Without it, a line
  warns that whatever started the old copy may start it again.
- Refused: the old folder has no `SRRVRR.ps1` or no settings that load; it is the new folder or one contains the other; its role is
  Workstation; the install record is already `Complete` (nothing is copied over live data).
- `-GoBack` needs a record with `OldTask`: stops this copy, disables its task, enables and starts the old one, and waits up to 120 s for
  `/stats` on the port. The text says history since the move stays in this folder, and where that is.
- After a failure in any step past `old task`, the text gives the exact `-GoBack` command.

- [ ] **Step 1: Write the failing unit tests:** T172-01 every file arrives with the same SHA-256, and the old folder's files are all
  unchanged; T172-02 with a `DataPath`, `state` and `logs` are not copied; T172-03 the old task is disabled after the stop and before the
  first copy, is in the record, and `RemoveTask` is never called for it; T172-04 an old copy that stays running: not Ok, step `stop`,
  and no other action was called; T172-05 going back calls stop, disable, enable, start in that order; without `OldTask` it refuses;
  T172-06 each refusal above; T172-07 a failure in `copy` names the `-GoBack` command.
- [ ] **Step 2: Run, write, run.**
- [ ] **Step 3: Integration:** T172-08 "I-05": an old copy with history, started by its own SYSTEM test task, is moved: it is stopped, its
  task is disabled, and the new copy answers with the old graph history. T172-09 "I-06": `-GoBack` puts the old copy back on the same port.
- [ ] **Step 4: README, test plan rows, `docs\integration-tests.md`, all checks, commit.**

### Task 4: SRRVRR Control for the server

**Files:** create `modules\ControlView.psm1`, `tests\ControlView.Tests.ps1`; modify `modules\ControlApp.psm1`, `modules\InstallWindows.psm1`,
`SRRVRR Control.ps1`, `Create-Shortcuts.ps1`, `tests\SrrvrrControl.Tests.ps1`, README, test plan, spec D4 and D5.

**Interfaces, produced** (`ControlView.psm1`, no window code):
- `Read-SrrNewLines -Path -Offset` -> `@{ Lines; Offset }`: whole lines only, opened so SRRVRR can keep writing, at most 256 KB a read, starts
  again at 0 when the file got shorter, no lines when it isn't there.
- `Get-SrrStartProgress -Lines` -> `@{ Step; Steps; Label; Percent; Details; Done }`. Log lines look like
  `2026-12-22T01:02:03.004-06:00 INFO startup: [5/8] Starting the background samplers`; the newest `[1/` line begins the current start;
  `serving at http` ends it.
- `Get-SrrRunnerStory -Lines` -> the last outcome as a sentence, with "restart 2 of 3" when that is what happened, or `''`.
- `Get-SrrControlView -Folder -DataFolder -Memory -Clock -Status` -> `@{ Headline; Step; Percent; NewLines; Story; Alive; SilentSince }`.

**Rules:**
- On a Workstation, Control shows "SRRVRR Control is for a server. On this PC, use Start SRRVRR.bat and Stop SRRVRR.bat." and closes, before
  asking for administrator when the settings can be read. `Create-Shortcuts.ps1` makes no Control shortcut there.
- With a complete install record, Start and Restart start the task; without one they run `Start SRRVRR.bat` as today.
- Start never installs an update. When a newer release exists and the folder is installed, a button **Install v1.7.0** does: stop, install with
  `-RemoveStale`, `Complete-SrrUpdate`, start. The download is unpacked in the folder's `staging`, which only administrators can write,
  and removed after. A folder without a record is never updated and never shows the button.
- **Start with Windows** is a checkbox shown for an installed folder. It turns the task's startup trigger on or off, not the task, so
  that Start keeps working. Change the spec's D4 line to say so.
- The window shows the step, its count and the progress bar while SRRVRR starts, each detail line as it is written, and while it runs the
  version, address, how long this SRRVRR has been up (from its process), and a mark that moves only when `/stats` answers. When answers
  stop it says since when. This works whoever started SRRVRR, and when Control is opened half way through.

- [ ] **Step 1: Write the failing tests:** T173-01 progress from lines for step 5 of 8, a second start after a first, warnings kept as
  details, and `Done`; T173-02 the story for a normal stop, a requested stop, a crash with "restart 2 of 3", giving up, and refused
  files; T173-03 reading while another handle writes, half a line, a file that got shorter, a missing file; T173-04 opening half way
  shows steps 1 to 5 at once and then only new lines; T173-05 silence for 10 s gives `Alive = $false` and the time; T173-06 a Workstation
  gets the message and no action runs; T173-07 Start with a newer release out installs nothing; the update runs only with a record, and
  the file list is clean after it; T173-08 Start uses the task when installed and the `.bat` when not; T173-09 the checkbox changes only the
  trigger; T173-10 no Control shortcut on a Workstation.
- [ ] **Step 2: Change T160-05 to T160-09 where they hold the old rules,** in the tests and in their test plan rows. Say in the row that v1.7.0
  changed it.
- [ ] **Step 3: Run, write, run.** Integration T173-11 "I-07": the update path on a real install, with a local release zip in place of GitHub.
- [ ] **Step 4: README, test plan rows, `docs\integration-tests.md`, all checks, commit.**

### Task 5: Starting at sign-in on a workstation

**Files:** create `modules\Autostart.psm1`, `Set-Autostart.ps1`, `tests\Autostart.Tests.ps1`, `tests\integration\Autostart.Tests.ps1`; modify
`Start SRRVRR.bat`, README, test plan.

**Interfaces, produced:** `Get-SrrAutostart -Folder -Actions` -> `'Off'`, `'Shortcut'` or `'Task'`; `Set-SrrAutostart -Folder -Mode Off|Shortcut|Task -User
-Actions` -> the lines to show. Script: `-On`, `-Off`, `-Administrator`, `-Protect`, `-WhatIf`; with none of them it says which is on.

**Rules:**
- `-On` makes `SRRVRR.lnk` in the user's Startup folder: `Start SRRVRR.bat` with the argument `minimized`, minimized, working in the folder. The
  `.bat` passes it on, so the administrator window opens minimized too. `Start SRRVRR.bat` with no argument behaves exactly as before.
- `-Off` removes only a shortcut that points into this folder, and only this folder's task.
- `-On -Administrator` makes a sign-in task for the user who ran it, highest privileges, visible, no time limit. It is refused unless
  `Test-SrrProtectedPath` passes for `Start SRRVRR.bat`, `SRRVRR.ps1`, `modules`, `web`, `lib` and the settings file; the refusal names `-Protect`,
  which applies `Set-SrrFolderProtection`. `-Protect` is refused in a git checkout. The user's name is passed on when asking for
  administrator, so another administrator's account is never the one that gets the task.
- Turning one on turns the other off. A folder with an install record is refused: Windows already starts it.

- [ ] **Step 1: Failing tests:** T174-01 on, off, and on twice, with a real shortcut in a temporary folder; T174-02 another program's
  `SRRVRR.lnk` is left alone by `-Off` and refused by `-On`; T174-03 `-Administrator` refused for an unprotected folder; T174-04 the
  task's settings; T174-05 each mode turns the other off; T174-06 `-WhatIf` changes nothing; T174-07 an installed folder and a checkout
  are refused; T174-08 `Start SRRVRR.bat` has the `minimized` path and still starts `"%~dp0SRRVRR.ps1"`.
- [ ] **Step 2: Run, write, run.** Integration T174-09 "I-08": `-Protect`, then the sign-in task exists for the right user with highest privileges.
- [ ] **Step 3: README "Starting at sign-in", test plan rows, all checks, commit.**

### Task 6: The Valheim paths

**Files:** modify `modules\Settings.psm1`, `modules\ValheimControl.psm1`, `modules\Web.psm1`, `SRRVRR.ps1`, `web\app.js`, `SRRVRR.config.example.psd1`, README,
`tests\Settings.Tests.ps1`, `tests\ValheimControl.Tests.ps1`, test plan.

**Interfaces, produced:** `Resolve-ValheimPaths -Settings -Exists {param($p)} -Problems {param($p)}` -> `@{ Start; Stop; LogFile; Notes }`, where `Start` and `Stop`
are `@{ Script; Arguments }` or `$null`. `Invoke-ValheimControl` takes `-Commands @{ start; stop }` in place of `-Folder`.

**Rules:** `ValheimStartScript` and `ValheimStopScript` are `''` or a full local path ending `.ps1`; `ValheimLogFile` is `''` or a full local path;
anything else is a settings error. Empty means today's script, arguments and log. A named script gets
`-NoProfile -ExecutionPolicy Bypass -File <script>` and nothing more. A missing script, or one that fails `Test-SrrProtectedPath`, turns off only
its own button, with one startup line. `/stats` keeps `valheimControl` (true when either works) and gains `valheimActions`, such as
`["start","stop"]`; the page hides a button not in it, and shows both when an older SRRVRR doesn't send it. Asking for a button that is
off answers 404.

- [ ] **Step 1: Failing tests:** T175-01 with nothing set, both commands and the log equal `Get-ControlCommand`'s results of v1.6.0; T175-02 a named
  script's exact arguments; T175-03 a relative path, a network path and a `.bat` are settings errors; T175-04 a script others can change is
  off, with the reason in `Notes`; T175-05 a missing stop script leaves start on, and `POST` for stop is 404; T175-06 (JS) the page shows
  one, both, and both for an older peer.
- [ ] **Step 2: Run, write, run; settings table, example file, test plan rows; all checks; commit.**

### Task 7: Features instead of a machine type

**Files:** modify `modules\Workstation.psm1` (region 90), `modules\DayHistory.psm1`, `modules\Counters.psm1`, `modules\Settings.psm1`, `SRRVRR.ps1`, `web\app.js`,
`SRRVRR.config.example.psd1`, README, `tests\Workstation.Tests.ps1`, `tests\DayHistory.Tests.ps1`, `tests\Smoke.Tests.ps1`, `tests\js\workstation.test.js`, test plan.

**Interfaces, produced:** `Get-RolePlan -Role [-Features]` keeps `Role`, `Processes`, `Tracer`, `Workstation`, `HistoryLines` and gains `Features`, an
ordered table of six booleans: `Processes`, `VideoMemory`, `MemoryDetail`, `TopPrograms`, `AiServer`, `Games`. `Workstation` stays
`Role -eq 'Workstation'` and is used only for the rules in the last row below.

| Where the code asks for the workstation today | Ask for instead |
|---|---|
| The service list, the `Process` counters, the network tracer | `Features.Processes` |
| nvidia-smi detail and memory size, `gpuMemTotal`, `gpuShared`, `gpuSpill`, the spill events, `vram`, `vramShared` and `gpuPower` history | `Features.VideoMemory` |
| Memory detail, committed memory and paging | `Features.MemoryDetail` |
| Top programs | `Features.TopPrograms` |
| ComfyUI probes, `ai`, `wsl`, the `.wslconfig` line, AI events | `Features.AiServer` |
| The game link, RivaTuner, Steam, `/game-art`, `games`, game events | `Features.Games` |
| The slow sampler's workstation part | any of the last four |
| Plex and Valheim history lines | `Features.Processes` |
| Valheim buttons, Discord player notices, the default page name, Control | `Role`, unchanged |

- The game-and-AI alert needs both `Games` and `AiServer`.
- With `Games` or `AiServer` on and SRRVRR running as SYSTEM, one startup line says that FPS, Steam and `.wslconfig` belong to a
  signed-in user, so those readings will be missing.
- The page: `cardsFor(s)` reads `s.features` and falls back to `s.role`. `wk.vram` and the rest keep their names.

- [ ] **Step 1: Failing tests:** T176-01 each role's six defaults; T176-02 each switch alone changes only its own feature, for both roles;
  T176-03 `Features` that isn't a table, an unknown name and a non-boolean are settings errors naming the key; T176-04 (Smoke) for a settings
  file of each role `/stats` has v1.6.0's key paths plus `features` only, and `/history` the same lines; T176-05 history lines for a Server with
  `VideoMemory` and for a Workstation with `Processes`, and turning a feature off and on keeps the other lines' past; T176-06 (JS)
  `cardsFor` with features, without, and with a partial table from another machine; T176-07 a Workstation with `Processes` on still has no
  Valheim buttons or player notices; T176-08 (Smoke) a Server with all six on starts, serves, and logs no errors.
- [ ] **Step 2: Run, write, run; settings table, example file, test plan rows; all checks; commit.**

### Task 8: Documents, UAT and the release notes

**Files:** modify README (Contents, "Running SRRVRR at boot", "SRRVRR Control", "Recovery"), `CHANGELOG.md`; create `docs\uat\v1.7.0-standalone.md` from
`docs\uat\_template.md`.

- [ ] The README's boot section starts with the installer and keeps the contract for other launchers. The changelog has upgrade notes for a server
  started by another launcher and for a workstation. The UAT script covers spec "Owner UAT", each step with what should be seen.
- [ ] All checks; commit; pull request.
