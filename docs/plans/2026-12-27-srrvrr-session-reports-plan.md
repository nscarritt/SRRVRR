# Session reports Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:executing-plans to implement this plan task by task.
> Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** when a player leaves Valheim, one Discord message rates the session, says why, and says whose side it was on.

**Architecture:** `modules\ValheimPlayers.psm1` turns Valheim's log into neutral events (join, leave, death, timeout,
save) and stays the only module that talks to Discord. A new `modules\Sessions.psm1` holds everything that is not about
Valheim: sessions, limits, rating, report text and the outbox, with sending injected. A new `modules\PlayerTraffic.psm1`
tallies packets per address, fed by the network tracker already in `SRRVRR.ps1`.

**Tech Stack:** Windows PowerShell 5.1, C# 5 in `Add-Type`, Pester 6.2.0. No page code.

**Spec:** `docs/specs/2026-12-27-srrvrr-session-reports-design.md` (read it first; D1 to D7 are binding).

## Order, and the one gate

| Task | Needs | Ships alone? |
|---|---|---|
| 1. The recorder | nothing | no (a tool, never in a release) |
| 2. The two fixes | nothing | **yes** |
| 3. Sessions and the rating | 2 | no |
| 4. The report in Discord | 3 | **yes** (connection says "not measured") |
| 5. Freezes and whose side | 4, **and the owner's evening with the recorder** | yes |
| 6. UAT and budgets | 4, and 5 if it was built | - |

Tasks 2 to 4 do not wait for the evening. **Task 5 is not started until its results are written into the spec's D6.** If
check 1 or 2 fails there, Task 5 is dropped and Task 6 follows Task 4.

**Base:** `main`. The open v1.6.0 stack touches none of the modules here. It does change `SRRVRR.ps1` (25 lines in other
places), one line of `tests\Static.Tests.ps1` and the test plan, so merge `main` in when v1.6.0 lands. This releases after it.

## Global Constraints

- Windows PowerShell 5.1 only. `Add-Type` is C# 5: no `$"..."`, no `=>` bodies, no `?.`.
- `SRRVRR.ps1`, every module and every new script are pure ASCII (`tools\Test-Ascii.ps1`).
- No personal details in a committed file: no real Steam IDs, player names, addresses or machine names. Tests use
  `7656119800000000N`, names like Ragnar and Ivar, and `203.0.113.x`.
- Every Pester `It` starts with an id defined in section 6 of `docs\plans\2026-10-29-srrvrr-core-test-plan.md` and traced
  in section 7. This work uses `T181-01` to `T181-39` and requirement ids `SR1` to `SR7`. Each task adds its own rows in
  the commit that adds the tests, under one new section at the end of section 6 (6.44, or the next free number).
- A player's address never reaches Discord, a log, `/stats` or a file. A player's name never reaches a file.
- Modules other than `ValheimPlayers.psm1` make no network call (T93 checks this). `Sessions.psm1` contains no game's name.
- Times inside the code are UTC milliseconds since 1970 (`[long]`). Callers pass the time in; no module reads the clock.
- Limits live only in `Get-SessionLimits`. Names shown in Discord always go through `Get-SafePlayerName`.
- Run before each commit:
  `powershell -NoProfile -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1 -Level Static,Unit`. Expected: every row
  `pass`. On a machine without Windows PowerShell, push and read the `checks` run on the PR instead.

## Review Focus

1. **Two players with the same character name.** Each keeps their own session. (Task 2, T181-06)
2. **SRRVRR restarts beside a Valheim log of many megabytes.** The page keeps answering while the log is re-read.
   (Task 2, T181-10)
3. **The clock steps back during a session** (a time sync, or the daylight-saving hour in a re-read log). No negative
   duration and no false problem. (Task 3, T181-19)
4. **Discord is down when a report posts, and the player then returns.** Nothing throws, and no other message is edited.
   (Task 4, T181-27)
5. **Strangers' packets reach the game port** (internet scanners). They are never taken for a player. (Task 5, T181-33)

---

### Task 1: The recorder

**Files:** create `tools\Measure-PlayerTraffic.ps1`, `tests\PlayerTrafficTool.Tests.ps1`, `docs\uat\181-player-traffic.md`.
Modify the test plan (requirement SR1).

**Interfaces, produced:** one self-contained script, so it can be copied to the server alone.
- `param([string]$LogFile = 'C:\ServerApps\Logs\Valheim-console.log', [int]$Port = 2456, [double]$Hours = 4, [string]$OutFile = '.\player-traffic.txt', [switch]$LoadOnly)`.
  `-LoadOnly` defines the functions and returns (for tests).
- `New-LineMasker` -> object with `.Mask([string]$Line)` -> masked text, or `$null` for a line that isn't on the list below.
- `Get-GapBucket([double]$Ms)` -> `'<250'`, `'250-1000'`, `'1000-2000'`, `'2000-5000'` or `'>5000'`.
- Its own ETW session, `SRRVRRTrafficProbe`, on the Kernel-Network provider. It never touches `SRRVRRNet`.

**Rules:**
- Only lines containing `Got connection`, `Got character ZDOID`, `Got handshake`, `Closing socket`, `Disposing socket`,
  `timeout`, `disconnect` or `World saved` are written. In them, a 17-digit ID becomes `player N`, a character name
  `name N`, the connection number `number N`, an IPv4 address `address N`; the same value always gets the same N.
- For each address on `$Port`: first and last seen, packets in, a count per gap bucket, and each gap of 1 s or more with
  its start time. One raw event of each kind (sent, received) is described by saying which of its two addresses had
  `$Port`, which settles the field order for Task 5.

- [ ] **Step 1: Failing tests**

```powershell
It 'T181-01 masks IDs, names, numbers and addresses the same way each time' {
    $m = New-LineMasker
    $m.Mask('12/27/2026 20:00:00: Got connection SteamID 76561198000000001') | Should -Be '12/27/2026 20:00:00: Got connection SteamID player 1'
    $m.Mask('12/27/2026 20:00:09: Got character ZDOID from Ragnar : 111:1')  | Should -Be '12/27/2026 20:00:09: Got character ZDOID from name 1 : number 1:1'
    $m.Mask('12/27/2026 20:05:00: Got character ZDOID from Ragnar : 0:0')    | Should -Be '12/27/2026 20:05:00: Got character ZDOID from name 1 : 0:0'
    $m.Mask('12/27/2026 20:09:00: Closing socket 76561198000000001')         | Should -Be '12/27/2026 20:09:00: Closing socket player 1'
    $m.Mask('12/27/2026 20:09:01: ZRpc timeout detected 203.0.113.7')        | Should -Be '12/27/2026 20:09:01: ZRpc timeout detected address 1'
}
It 'T181-02 drops every line that is not on the list' {
    (New-LineMasker).Mask('12/27/2026 20:00:00: Loading world secretname password hunter2') | Should -BeNullOrEmpty
}
It 'T181-03 puts a gap in the right bucket at each edge' {
    249, 250, 1000, 2000, 5000, 5001 | ForEach-Object { Get-GapBucket $_ } | Should -Be '<250', '250-1000', '1000-2000', '2000-5000', '2000-5000', '>5000'
}
```

- [ ] **Step 2:** Run them. Expected: FAIL, `New-LineMasker` is not recognized.
- [ ] **Step 3:** Write the script. The trace set-up follows `ProcessNetTrace` in `SRRVRR.ps1`; Ctrl+C and the end of
  `$Hours` both stop the session and write the file.
- [ ] **Step 4:** Write `docs\uat\181-player-traffic.md`: one numbered row per check in the spec's D6, with what to do and
  what to look for. It starts with copying the file and running it as administrator beside the live SRRVRR. In order: 10
  minutes of normal play with two players, a portal, a death, a clean quit and return, Alt+F4, a pulled cable for 60 s.
- [ ] **Step 5:** Run the checks. Commit: `Recorder for player traffic on the server (session reports, D6)`.

**The owner then runs it for one evening** and sends back `player-traffic.txt`. The answers go into D6 and settle three
things: whether Task 5 is built, the wording Task 2 matches for a timeout, and whether the 2 s freeze limit stands.

---

### Task 2: The two fixes, and the quiet re-read

**Files:** modify `modules\ValheimPlayers.psm1`, `SRRVRR.ps1` (the player block and `Invoke-PlayerWatch`),
`tests\ValheimPlayers.Tests.ps1`, `CHANGELOG.md` (`### Fixed`), test plan (SR2, SR3; and T110-03's row, below).

**Interfaces, produced:**
- `ConvertFrom-ValheimLogLine([string]$Line)` -> `$null` or `@{ Kind; Id; Name; User; Ms }`. `Kind` is one of:
  - `connect`, `leave`: as today.
  - `name`: `User` is the first number (`111` in `111:1`).
  - `death`: the line ends `: 0:0`; `Name` is set.
  - `timeout`: the line contains `ZRpc timeout detected`; no `Id`. Use the recorder's wording if it differs.
  - `save`: from `World saved ( 1234.5ms )`; `Ms` is a `[double]`, read with the invariant culture.
- `Get-ValheimLogTimeMs([string]$Line)` -> `[long]` or `$null`, from a leading `MM/dd/yyyy HH:mm:ss` in local time.
- `Get-ValheimLogPath([hashtable]$Settings)` -> the console log's path. The only place that builds it.
- `New-LogTail -Path [-FromStart]`: with it, the first `Poll` starts at 0, reads at most 262144 bytes a call until the end
  is reached, then sets the new property `CaughtUp` to `$true`. Without it, `CaughtUp` is `$true` from the start.
- `New-PlayerTracker`: `.Apply($Parsed, $AtMs)` -> events `@{ Type; Id; Name; AtMs; ConnectedMs; Ms }` with `Type` `join`,
  `leave`, `death`, `timeout` or `save`. `.Down($AtMs)` -> one `leave` for each player online, each with `Down = $true` and
  `JoinedMs`, then forgets everyone. `.Forget()` as today.
- `Format-SessionLength([long]$Ms)` -> `'45 s'`, `'40 min'`, `'1 h 2 min'`. Rounds down; negative counts as 0.
- `New-DownPayload -Players <@{ Name; LengthMs }[]> -Time [-ServerName] [-Rated]` -> JSON. Title
  `Valheim went down with 2 players online`, plus `: BAD` with `-Rated`; one player reads `1 player online`. Description
  `Ragnar (2 h 14 min), Ivar (40 min)`. Colour 15548997.
- `Test-HostStopped -StopRequestedMs -NowMs -MaintenanceOn` -> `$true` when Maintenance is on, or the Stop button was used
  at most 600000 ms before `NowMs`.

**Rules:**
- A `name` whose `User` belongs to a player online is a respawn: no event. A new `User` names the newest unnamed
  connection, as today. `0:0` never names anybody.
- A death goes to the player online with that name. If two share it, to neither.
- `Invoke-PlayerWatch`: after the new lines, if Valheim's row in `$state.services` went from online to offline, or
  `WasReset` is set with players online, call `Down`. Not a host stop: post one `New-DownPayload`. A host stop: post
  today's "left" message for each.
- At startup the tail uses `-FromStart`. A line dated before SRRVRR started, or undated while not `CaughtUp`, updates the
  tracker and posts nothing. If Valheim is not running once caught up, `Forget()`. Lines are first filtered with one array
  `-match`, so a long log costs one regex pass per poll.

- [ ] **Step 1: Failing tests.** T110-03 changes to "a respawn announces no join or leave", because `0:0` now gives a
  `death` event; its row changes in this commit. The rest of T110 must pass unedited.

```powershell
It 'T181-04 a death while someone loads in never names the newcomer' {
    Feed "Got connection SteamID $Steam" | Out-Null; Feed 'Got character ZDOID from Ragnar : 111:1' | Out-Null
    Feed "Got connection SteamID $Steam2" | Out-Null
    (Feed 'Got character ZDOID from Ragnar : 0:0').Type    | Should -Be 'death'
    Feed 'Got character ZDOID from Ragnar : 111:50'        | Should -BeNullOrEmpty
    $j = Feed 'Got character ZDOID from Ivar : 222:1'
    $j.Type | Should -Be 'join'; $j.Name | Should -Be 'Ivar'; $j.Id | Should -Be $Steam2
    (Feed "Closing socket $Steam2").Name | Should -Be 'Ivar'
}
It 'T181-05 Down closes every session once' {
    $T.Apply((ConvertFrom-ValheimLogLine "Got connection SteamID $Steam"), 1000) | Out-Null
    $T.Apply((ConvertFrom-ValheimLogLine 'Got character ZDOID from Ragnar : 111:1'), 5000) | Out-Null
    $d = @($T.Down(65000))
    $d.Count | Should -Be 1; $d[0].Down | Should -BeTrue; $d[0].JoinedMs | Should -Be 5000
    @($T.Down(66000)).Count | Should -Be 0
}
It 'T181-06 two players with one name keep their own sessions, and a death counts for neither' {
    Feed "Got connection SteamID $Steam" | Out-Null; Feed 'Got character ZDOID from Bjorn : 111:1' | Out-Null
    Feed "Got connection SteamID $Steam2" | Out-Null
    (Feed 'Got character ZDOID from Bjorn : 222:1').Id | Should -Be $Steam2
    Feed 'Got character ZDOID from Bjorn : 0:0' | Should -BeNullOrEmpty
    (Feed "Closing socket $Steam").Id | Should -Be $Steam
}
It 'T181-07 reads a timeout, a save time and a line''s own time' {
    (ConvertFrom-ValheimLogLine '12/27/2026 20:09:01: ZRpc timeout detected').Kind | Should -Be 'timeout'
    (ConvertFrom-ValheimLogLine '12/27/2026 20:10:00: World saved ( 1234.5ms )').Ms | Should -Be 1234.5
    $want = (New-Object DateTimeOffset ([datetime]'2026-12-27T20:10:00')).ToUnixTimeMilliseconds()
    Get-ValheimLogTimeMs '12/27/2026 20:10:00: World saved ( 1234.5ms )' | Should -Be $want
    Get-ValheimLogTimeMs 'no time here' | Should -BeNullOrEmpty
}
It 'T181-08 the down message lists everyone, cleans names and pings nobody' {
    $o = New-DownPayload -Players @(@{ Name = '@everyone *Ragnar*'; LengthMs = 8040000 }, @{ Name = 'Ivar'; LengthMs = 2400000 }) -Time ([DateTimeOffset]::UtcNow) | ConvertFrom-Json
    $o.embeds[0].title | Should -Be 'Valheim went down with 2 players online'
    $o.embeds[0].description | Should -Be '@everyone Ragnar (2 h 14 min), Ivar (40 min)'
    $o.allowed_mentions.parse.Count | Should -Be 0
}
It 'T181-09 a host stop is Maintenance, or the Stop button within 10 minutes' {
    Test-HostStopped -StopRequestedMs 0 -NowMs 1000000 -MaintenanceOn $true        | Should -BeTrue
    Test-HostStopped -StopRequestedMs 400000 -NowMs 1000000 -MaintenanceOn $false  | Should -BeTrue
    Test-HostStopped -StopRequestedMs 399999 -NowMs 1000000 -MaintenanceOn $false  | Should -BeFalse
    Test-HostStopped -StopRequestedMs 0 -NowMs 1000000 -MaintenanceOn $false       | Should -BeFalse
}
It 'T181-10 a 1 MB log is re-read in bounded pieces, then followed' {
    [IO.File]::WriteAllText($Path, ("x" * 98 + "`r`n") * 10486)
    $t = New-LogTail -Path $Path -FromStart
    $t.Poll() | Out-Null; $t.Offset | Should -Be 262144; $t.CaughtUp | Should -BeFalse
    1..4 | ForEach-Object { $t.Poll() | Out-Null }; $t.CaughtUp | Should -BeTrue
    [IO.File]::AppendAllText($Path, "new`r`n"); @($t.Poll()) | Should -Be @('new')
}
It 'T181-11 a session length reads in plain units' {
    45000, 2400000, 3720000, -5 | ForEach-Object { Format-SessionLength $_ } | Should -Be '45 s', '40 min', '1 h 2 min', '0 s'
}
```

- [ ] **Step 2:** Run them. Expected: T181-04 fails with `join` where `death` was wanted; the others fail on missing
  functions.
- [ ] **Step 3:** Implement the module, then the `SRRVRR.ps1` block.
- [ ] **Step 4:** Run the checks. Expected: all pass.
- [ ] **Step 5:** Commit: `Player notices: the right name after a death, and a message when Valheim goes down`.

---

### Task 3: Sessions and the rating

**Files:** create `modules\Sessions.psm1`, `tests\Sessions.Tests.ps1`. Modify the test plan (SR4).

**Interfaces:**
- Consumes: Task 2's tracker events.
- Produces:
  - `Get-SessionLimits` -> hashtable: `FreezeMs 2000`, `OverlapMs 1000`, `SlowReplyMs 250`, `SlowReplyShare 0.05`,
    `SlowReplyMin 3`, `NoReplyMs 30000`, `BadFreezeMaxMs 60000`, `BadFreezeMinMs 10000`, `BadFreezeShare 0.05`,
    `RoughFreezeCount 3`, `RoughFreezeMs 10000`, `ReturnMs 300000`, `ShortMs 300000`, `DownAfterLeaveMs 60000`,
    `SettleMs 2000`, `SaveShownMs 2000`.
  - `New-Session -Id -Name -JoinMs [-MeasuredFromMs]` -> object with those and `LeaveMs`, `End` (`''`, `quit`, `lost`,
    `down`), `HostStopped`, `Deaths`, `LongestSaveMs`, `Replies` (list of ms), `NoReplyMs` (the longest run without an
    answer), `Freezes` (list of `@{ StartMs; EndMs; Side }`), `TrafficMeasured`, `ReturnedAfterMs` (`$null` until they do).
  - `Get-SessionRating -Session [-Limits]` -> `@{ Rating; Why }`; `Rating` is `Bad`, `Rough`, `Good`, `NoProblems` or
    `TooShort`; `Why` lists the reasons for that rating only (a Bad session's Rough reasons are left out), in the order of
    the spec's D3 table.
  - `New-SessionBook [-Limits]` -> object with `.Apply($Event)`, `.Reply($NowMs, $ReplyMs)` (`$null` = no answer),
    `.Down($Events, $NowMs, $HostStopped)`, `.Tick($NowMs)`. `Tick` returns `@{ Action; Sessions }` items: `report` (a
    session that has settled, one per item), `down` (everyone online when the server died, in one item) or `update` (one
    reported session that changed).

**Rules:**
- A leave settles for `SettleMs` before it is reported, so a timeout line on either side of it counts. Timeout lines within
  that window mark the leavers `lost` only when there are at least as many lines as leavers; otherwise none are marked.
- Within `ReturnMs` of a reported leave, a join with the same `Id` sets `ReturnedAfterMs` and gives one `update`. Within
  `DownAfterLeaveMs` of one, `Down` sets `End = 'down'` (or `HostStopped`) and gives one `update`.
- `Down` after a host stop closes each open session as `quit` with `HostStopped`, and each gets its own `report`. Otherwise
  they close as `down` and share one `down` item.
- A session's length is never negative: `LeaveMs` is at least `JoinMs`. Settling is timed from the leave as it was given.
- The Bad limit for freezes is `max(BadFreezeMinMs, min(BadFreezeMaxMs, BadFreezeShare * length))`.
- `Good` needs at least one reply and `TrafficMeasured`; otherwise `NoProblems`. `TooShort` only applies with no reason.
- A freeze counts whoever's side it was on: the player had a bad time either way.
- Reason texts: `lost connection` (then `, came back 40 s later`), `the server went down`, `the server gave no reply for
  40 s`, `connection froze 6 times, 34 s in all`, `the server was slow to reply for 6 min` (slow readings times 10 s),
  `came back 40 s after leaving`.

- [ ] **Step 1: Failing tests.** `S` builds a finished one-hour session with 360 replies of 5 ms and traffic measured, then
  applies overrides.

```powershell
It 'T181-12 rates <Name> as <Want>' -ForEach @(
    @{ Name = 'a clean hour';               Set = @{};                                    Want = 'Good' }
    @{ Name = 'a lost connection';          Set = @{ End = 'lost' };                      Want = 'Bad' }
    @{ Name = 'the server going down';      Set = @{ End = 'down' };                      Want = 'Bad' }
    @{ Name = 'a host stop';                Set = @{ HostStopped = $true };               Want = 'Good' }
    @{ Name = '30 s without a reply';       Set = @{ NoReplyMs = 30000 };                 Want = 'Bad' }
    @{ Name = '20 s without a reply';       Set = @{ NoReplyMs = 20000 };                 Want = 'Good' }
    @{ Name = 'a quick return after a quit'; Set = @{ ReturnedAfterMs = 300000 };         Want = 'Rough' }
    @{ Name = 'three deaths';               Set = @{ Deaths = 3 };                        Want = 'Good' }
    @{ Name = 'no traffic measured';        Set = @{ TrafficMeasured = $false };          Want = 'NoProblems' }
    @{ Name = 'no replies';                 Set = @{ Replies = @() };                     Want = 'NoProblems' }
) { (Get-SessionRating -Session (S $Set)).Rating | Should -Be $Want }

It 'T181-13 slow replies are Rough above 5%, not at 5%' {
    (Get-SessionRating -Session (S @{ Replies = @(251) * 18 + @(5) * 342 })).Rating | Should -Be 'Good'
    (Get-SessionRating -Session (S @{ Replies = @(251) * 19 + @(5) * 341 })).Rating | Should -Be 'Rough'
    (Get-SessionRating -Session (S @{ Replies = @(250) * 360 })).Rating             | Should -Be 'Good'
}
It 'T181-14 freezes: 2 short ones Good, 3 Rough, 10 s in all Rough, 60 s in all Bad' {
    (Get-SessionRating -Session (S @{ Freezes = Freeze 2000, 2000 })).Rating       | Should -Be 'Good'
    (Get-SessionRating -Session (S @{ Freezes = Freeze 2000, 2000, 2000 })).Rating | Should -Be 'Rough'
    (Get-SessionRating -Session (S @{ Freezes = Freeze 10000 })).Rating            | Should -Be 'Rough'
    (Get-SessionRating -Session (S @{ Freezes = Freeze 30000, 30000 })).Rating     | Should -Be 'Bad'
}
It 'T181-15 in a 10-minute session 30 s of freezes is Bad; in a 2-minute one 10 s is' {
    (Get-SessionRating -Session (S @{ LengthMs = 600000; Freezes = Freeze 29999 })).Rating | Should -Be 'Rough'
    (Get-SessionRating -Session (S @{ LengthMs = 600000; Freezes = Freeze 30000 })).Rating | Should -Be 'Bad'
    (Get-SessionRating -Session (S @{ LengthMs = 120000; Freezes = Freeze 10000 })).Rating | Should -Be 'Bad'
}
It 'T181-16 under 5 minutes is TooShort, unless something went wrong' {
    (Get-SessionRating -Session (S @{ LengthMs = 299999 })).Rating               | Should -Be 'TooShort'
    (Get-SessionRating -Session (S @{ LengthMs = 299999; End = 'lost' })).Rating | Should -Be 'Bad'
}
It 'T181-17 a timeout line beside the leave means lost; one line for two leavers marks neither' {
    $b = New-SessionBook; Join $b 'A' 0
    $b.Apply((Leave 'A' 900000)); $b.Apply((Timeout 900500))
    @($b.Tick(901999)).Count | Should -Be 0
    @($b.Tick(902000))[0].Sessions[0].End | Should -Be 'lost'
    $b = New-SessionBook; Join $b 'A' 0; Join $b 'B' 0
    $b.Apply((Leave 'A' 900000)); $b.Apply((Leave 'B' 900100)); $b.Apply((Timeout 900200))
    @($b.Tick(903000)).Sessions.End | Should -Be 'quit', 'quit'
}
It 'T181-18 a return within 5 minutes gives one update, a later one none' {
    $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Leave 'A' 900000)); $b.Tick(902000) | Out-Null
    Join $b 'A' 940000
    $u = @($b.Tick(941000)); $u[0].Action | Should -Be 'update'; $u[0].Sessions[0].ReturnedAfterMs | Should -Be 40000
    @($b.Tick(942000)).Count | Should -Be 0
    $b.Apply((Leave 'A' 2000000)); $b.Tick(2002000) | Out-Null
    Join $b 'A' 2300001; @($b.Tick(2301000)).Count | Should -Be 0
}
It 'T181-19 a clock that steps back an hour never gives a negative length or a false problem' {
    $b = New-SessionBook; Join $b 'A' 7200000; $b.Apply((Leave 'A' 5400000))
    $s = @($b.Tick(5402000))[0].Sessions[0]
    $s.LeaveMs | Should -Be $s.JoinMs; (Get-SessionRating -Session $s).Rating | Should -Be 'TooShort'
}
It 'T181-20 the server dying just after a leave updates that report' {
    $b = New-SessionBook; Join $b 'A' 0; $b.Apply((Leave 'A' 900000)); $b.Tick(902000) | Out-Null
    $b.Down(@(), 960000, $false)
    $u = @($b.Tick(960000)); $u[0].Action | Should -Be 'update'; $u[0].Sessions[0].End | Should -Be 'down'
}
It 'T181-21 the shared module names no game' {
    [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\Sessions.psm1')) | Should -Not -Match '(?i)valheim|steam|zdo'
}
```

- [ ] **Step 2:** Run them. Expected: FAIL, the module is not found.
- [ ] **Step 3:** Implement `modules\Sessions.psm1`.
- [ ] **Step 4:** Run the checks. Expected: all pass.
- [ ] **Step 5:** Commit: `Sessions and their rating (session reports, D3)`.

---

### Task 4: The report in Discord

**Files:** modify `modules\Sessions.psm1`, `modules\ValheimPlayers.psm1`, `modules\Settings.psm1`,
`SRRVRR.config.example.psd1`, `SRRVRR.ps1`, `README.md` (settings table, and a short "Player reports" part under Alerts),
`CHANGELOG.md` (`### Added`, `### Changed`), `tests\Sessions.Tests.ps1`, `tests\ValheimPlayers.Tests.ps1`, test plan (SR5, SR6).

**Interfaces:**
- Consumes: Task 3's `Tick` items and `Get-SessionRating`; Task 2's `New-DownPayload`.
- Produces, in `Sessions.psm1`:
  - `Get-ReportText -Session -Rating -Place <string>` -> `@{ Title; Lines }`. `Place` is the game's name (`Valheim`).
  - `New-ReportOutbox -Send {param($json)} -Edit {param($messageId, $json)} -ReadId {param($task)}` -> object with
    `.Post($Session, $Json)`, `.Update($Session, $Json)`, `.Poll($NowMs)`. `Poll` returns finished tasks for the existing
    problem log, and forgets a message `ReturnMs` + 60 s after it was posted.
- Produces, in `ValheimPlayers.psm1`:
  - `New-ReportPayload -Title -Lines -Rating -Id -Time` -> JSON in the shape of `New-DiscordPayload`. Colours: Bad 15548997,
    Rough 16705372, Good 5763719, others 9807270.
  - `Send-DiscordWebhook [string]$Url [string]$Json [-Wait]`: `-Wait` adds `?wait=true`, so Discord answers with the message.
  - `Get-DiscordMessageId($Task)` -> the reply's `id` when it is 15 to 25 digits, else `$null`. Never throws.
  - `Edit-DiscordWebhook [string]$Url [string]$MessageId [string]$Json` -> a task. `HttpClient` has no `PatchAsync` in
    Windows PowerShell 5.1, so send an `HttpRequestMessage` with the method `PATCH` to `$Url/messages/$MessageId`.
- Setting `PlayerReports = $true`; anything but `$true` or `$false` is a settings error naming it.

**Report text** (exact; a line whose fact is absent is left out only where stated):

| Part | Text |
|---|---|
| Title | `Ivar left Valheim: GOOD (1 h 2 min)`; the word is `BAD`, `ROUGH`, `GOOD`, `NO PROBLEMS SEEN` or `TOO SHORT TO RATE` |
| Good | one line: `No problems seen. Server reply 5 ms. Deaths: 0` (the median reply) |
| Too short | one line: `Deaths: 0` |
| Why (Bad, Rough) | `Why: ` and the reasons joined with `; ` |
| Connection | `Connection: froze 6 times, longest 9 s, only on Ragnar's side`, or `only on the server's side`, `can't tell whose side`, `4 on Ragnar's side, 2 on the server's side`; `Connection: no freezes`; `Connection: not measured` |
| Server | `Server: reply 4 ms typical, 180 ms slowest`, then `, longest save pause 3.2 s` from 2 s up; `Server: not measured` |
| Deaths | `Deaths: 3` |
| Host stop | `The host stopped the server.` (only then) |
| After a restart | `Measured from <t:1798402500:t>` (only then; Discord shows it in each reader's own time) |

**Wiring:** `Invoke-PlayerWatch` keeps one book and one outbox. A new object in `$state.activity.Valheim` (compared by
reference, about every 10 s) is one `Reply`: its `replyMs`, or `$null` when `alert` is set; an `error` without `alert` (the
query is off) is not a reply at all. With `PlayerReports = $false` nothing here runs and Task 2's messages are sent.

- [ ] **Step 1: Failing tests**

```powershell
It 'T181-22 a good session reads exactly as designed' {
    $r = Text (S @{ Name = 'Ivar'; LengthMs = 3720000 })
    $r.Title | Should -Be 'Ivar left Valheim: GOOD (1 h 2 min)'
    $r.Lines | Should -Be @('No problems seen. Server reply 5 ms. Deaths: 0')
}
It 'T181-23 a bad session says why, whose side, the server and the deaths' {
    $s = S @{ Name = 'Ragnar'; LengthMs = 8040000; End = 'lost'; ReturnedAfterMs = 40000; Deaths = 3
              Replies = @(4) * 803 + @(180); Freezes = Freeze 9000, 2000, 2000, 2000, 2000, 2000 -Side player }
    $r = Text $s
    $r.Title | Should -Be 'Ragnar left Valheim: BAD (2 h 14 min)'
    $r.Lines | Should -Be @('Why: lost connection, came back 40 s later',
        'Connection: froze 6 times, longest 9 s, only on Ragnar''s side', 'Server: reply 4 ms typical, 180 ms slowest', 'Deaths: 3')
}
It 'T181-24 what was not measured says so' {
    $r = Text (S @{ Replies = @(); TrafficMeasured = $false })
    $r.Title | Should -BeLike '*: NO PROBLEMS SEEN (*'
    $r.Lines | Should -Be @('Connection: not measured', 'Server: not measured', 'Deaths: 0')
}
It 'T181-25 a host stop and a restart partway each add their line' {
    (Text (S @{ HostStopped = $true })).Lines | Should -Contain 'The host stopped the server.'
    (Text (S @{ MeasuredFromMs = 1798402500000 })).Lines | Should -Contain 'Measured from <t:1798402500:t>'
}
It 'T181-26 an update edits its own message, even when it comes before Discord has answered' {
    $o = Outbox; $o.Post($A, 'a1'); $o.Post($B, 'b1'); $o.Update($A, 'a2'); $script:Edits | Should -BeNullOrEmpty
    Complete 'a1' '111111111111111111'; Complete 'b1' '222222222222222222'; $o.Poll(1000) | Out-Null
    $script:Edits | Should -Be @('111111111111111111 a2')
}
It 'T181-27 a failed post followed by a return edits nothing and does not throw' {
    $o = Outbox; $o.Post($A, 'a1'); Fail 'a1'; { $o.Poll(1000); $o.Update($A, 'a2'); $o.Poll(2000) } | Should -Not -Throw
    $script:Edits | Should -BeNullOrEmpty
}
It 'T181-28 PlayerReports takes only true or false' {
    $s = Get-SrrDefaultSettings; $s.PlayerReports | Should -BeTrue; { Test-SrrSettings $s } | Should -Not -Throw
    $s.PlayerReports = 'yes'; { Test-SrrSettings $s } | Should -Throw '*PlayerReports*'
}
It 'T181-29 a message id is read from Discord''s answer, and anything else is no id' {
    Get-DiscordMessageId (Answer 200 '{"id":"111111111111111111"}') | Should -Be '111111111111111111'
    Get-DiscordMessageId (Answer 200 '{"id":"../../x"}') | Should -BeNullOrEmpty
    Get-DiscordMessageId (Answer 500 'oops') | Should -BeNullOrEmpty
}
```

- [ ] **Step 2:** Run them. Expected: FAIL on missing functions, and T181-28 on a missing setting.
- [ ] **Step 3:** Implement the text, the sender, the outbox, the setting, then the wiring.
- [ ] **Step 4:** Add T181-30 (Static): in `SRRVRR.ps1`, `Send-DiscordWebhook` and `Edit-DiscordWebhook` appear only in the
  notice sender and the player block, and `Sessions.psm1` has no URL.
- [ ] **Step 5:** Run the checks, and CI's Smoke test. Expected: all pass, and a default-settings start logs no new line.
- [ ] **Step 6:** Commit: `Player reports in Discord (session reports, D4)`.

---

### Task 5: Freezes, and whose side (only after the evening)

**Files:** create `modules\PlayerTraffic.psm1`, `tests\PlayerTraffic.Tests.ps1`. Modify `SRRVRR.ps1` (`ProcessNetTrace` and
the player block), `modules\Sessions.psm1`, `README.md`, `CHANGELOG.md`, test plan (SR7).

**Interfaces, produced:**
- In `ProcessNetTrace`: `public static volatile int PeerPid`, `PeerPort`; `public static Action<ulong, long> PeerSink`;
  `public static ulong PeerKey(uint daddr, uint saddr, ushort dport, ushort sport, int gamePort)`, which gives the other
  end as `address << 16 | port`, or 0 when neither port is `gamePort`. `Count` calls the sink only for event 43 (IPv4 UDP
  received) from `PeerPid`, with at least 20 bytes of data and the event's own time (`EventHeader.TimeStamp`, offset 16).
  Ports are big-endian. Confirm the order of the two addresses with the recorder's result.
- In `PlayerTraffic.psm1`, compiled C#: `SrrPeerTally.Note(ulong key, long fileTime)`, `.Drain()` -> `SrrPeer[]`
  (`Key`, `FirstMs`, `LastMs`, `Packets`, `Gaps` of 1000 ms or more since the last drain, each `StartMs` and `EndMs`),
  `.Clear()`. At most 256 peers, the longest silent dropped first. After 30 s of silence, the next packet records the gap
  and starts the peer afresh (`FirstMs`, `Packets`), so a reconnect from the same port can be matched again.
- `Find-NewPeer -Peers -ConnectedMs -Taken <ulong[]>` -> the key, or `$null` unless exactly one untaken peer has at least
  10 packets and `FirstMs` from 10000 ms before `ConnectedMs` to 1000 ms after it.
- `Get-FreezeSide -Freeze -Others <gap lists, one per other player> -ServerSlow <bool>` -> `player`, `server`, `unknown`.
- In the book: `.Traffic($NowMs, $Peers)`.

**Rules:**
- The match is made at the join, so the ten packets have had time to arrive. The key lives only in the book, is dropped when
  the session is reported, and is on no object that is logged, serialized or sent.
- Only gaps after the join count, and only those of `FreezeMs` or more are freezes. A gap still open at the leave counts.
- Whose side is decided 5 s after a freeze ends, or at the leave. `ServerSlow` means a reply over `SlowReplyMs`, or none,
  from 10 s before the freeze to 10 s after it. Slow: `server`. Else no others: `unknown`. Else at least half the others have
  a gap overlapping the freeze by `OverlapMs`: `server`. Else `player`.
- If the tracker is off or its thread has stopped, `TrafficMeasured` is `$false` for every open session. So it is for
  anyone already online when SRRVRR started, and for a join with no single match.
- `PeerPid` is looked up by the Valheim row's process name when Valheim comes online, and again every 10 s until found.

- [ ] **Step 1: Failing tests**

```powershell
It 'T181-31 a silence is one gap, timed by the packets, not by when they are read' {
    0, 50, 100, 3100, 3150 | ForEach-Object { Note 7 $_ }
    $p = [SrrPeerTally]::Drain()[0]
    $p.Packets | Should -Be 5; $p.Gaps.Count | Should -Be 1; ($p.Gaps[0].EndMs - $p.Gaps[0].StartMs) | Should -Be 3000
    [SrrPeerTally]::Drain()[0].Gaps.Count | Should -Be 0
}
It 'T181-32 matches the one new address, and nothing when two could be it' {
    $one = Peer 1 -First 95000; $two = Peer 2 -First 96000
    Find-NewPeer -Peers @($one) -ConnectedMs 100000 -Taken @()        | Should -Be 1
    Find-NewPeer -Peers @($one, $two) -ConnectedMs 100000 -Taken @()  | Should -BeNullOrEmpty
    Find-NewPeer -Peers @($one, $two) -ConnectedMs 100000 -Taken @(1) | Should -Be 2
    Find-NewPeer -Peers @((Peer 3 -First 89999)) -ConnectedMs 100000 -Taken @() | Should -BeNullOrEmpty
}
It 'T181-33 a stranger''s few packets are never a player, and a flood of addresses stays bounded' {
    Find-NewPeer -Peers @((Peer 1 -First 95000), (Peer 9 -First 96000 -Packets 9)) -ConnectedMs 100000 -Taken @() | Should -Be 1
    1..1000 | ForEach-Object { Note $_ $_ }; [SrrPeerTally]::Drain().Count | Should -BeLessOrEqual 256
}
It 'T181-34 <Name> is <Want>' -ForEach @(
    @{ Name = 'one silent, the other sending'; Others = @(, @());                                     Slow = $false; Want = 'player' }
    @{ Name = 'both silent';                   Others = @(, @(@{ StartMs = 10500; EndMs = 14000 }));  Slow = $false; Want = 'server' }
    @{ Name = 'an overlap under 1 s';          Others = @(, @(@{ StartMs = 14100; EndMs = 17000 }));  Slow = $false; Want = 'player' }
    @{ Name = 'one of three others silent';    Others = @(@(@{ StartMs = 10000; EndMs = 15000 }), @(), @()); Slow = $false; Want = 'player' }
    @{ Name = 'alone, server fine';            Others = @();                                          Slow = $false; Want = 'unknown' }
    @{ Name = 'alone, server slow';            Others = @();                                          Slow = $true;  Want = 'server' }
) { Get-FreezeSide -Freeze @{ StartMs = 10000; EndMs = 15000 } -Others $Others -ServerSlow $Slow | Should -Be $Want }

It 'T181-35 PeerKey finds the other end whichever way round the event is, and ignores other ports' {
    $a = [ProcessNetTrace]::PeerKey(1, 2, (Swap 2456), (Swap 50000), 2456); $b = [ProcessNetTrace]::PeerKey(2, 1, (Swap 50000), (Swap 2456), 2456)
    $a | Should -Be $b; $a | Should -Not -Be 0
    [ProcessNetTrace]::PeerKey(1, 2, (Swap 2457), (Swap 50000), 2456) | Should -Be 0
}
It 'T181-36 gaps before the join and under 2 s are not freezes; one still open at the leave is' {
    # Connected at 100000, joined at 110000, left at 900000. Last packet at 895000.
    $s = Play -ConnectedMs 100000 -JoinMs 110000 -LeaveMs 900000 -LastMs 895000 -Gaps @(
        @{ StartMs = 102000; EndMs = 107000 }, @{ StartMs = 200000; EndMs = 201999 })
    $s.TrafficMeasured | Should -BeTrue; $s.Freezes.Count | Should -Be 1
    $s.Freezes[0].StartMs | Should -Be 895000; $s.Freezes[0].EndMs | Should -Be 900000
}
It 'T181-37 no address in the session, the report or the log' {
    # one full session with key 0xCB007107C350 (203.0.113.7:50000)
    ($AllOutput -join "`n") | Should -Not -Match '203\.0\.113\.7|50000|223202756772688|CB007107'
}
```

  `Play` runs one player through a book with the given peer. T181-35 loads the class from `SRRVRR.ps1` the way T48-29 does,
  in a child process, and is tagged Integration.
- [ ] **Step 2:** Run them. Expected: FAIL, the module is not found.
- [ ] **Step 3:** Implement the tally and the matching, then the tracker's sink, then the book's `Traffic`, then the wiring.
  Create the sink with `[Delegate]::CreateDelegate`, never a scriptblock: a scriptblock can't run on the trace's thread.
- [ ] **Step 4:** Run the checks. Expected: all pass, T48-29 and T48-30 included.
- [ ] **Step 5:** Commit: `Player reports: freezes, and whose side they were on (session reports, D2)`.

---

### Task 6: UAT on the server, and budgets

**Files:** create `docs\uat\181-session-reports.md` from `docs\uat\_template.md`.

- [ ] **Step 1:** Write the sheet, one row each, with the exact message to expect: a clean quit after 6 minutes; a cable
  pulled until the drop, then a return within 5 minutes (the message changes in place); a quit and a return within a minute;
  a death while a second player loads in; the page's Stop button with a player online; `valheim_server.exe` ended in Task
  Manager with a player online; an SRRVRR restart with a player online; `PlayerReports = $false`.
- [ ] **Step 2:** T181-38 (manual): `tools\Measure-SRRVRR.ps1` with two players online, against `tools\budgets.psd1`.
  Expected: exit code 0.
- [ ] **Step 3:** T181-39 (manual): after the UAT, search `logs\` and `state\` for each test player's name and address.
  Expected: none found.
- [ ] **Step 4:** Commit. The owner runs the sheet. The release PR follows the owner's usual steps.

After two weeks of real sessions, look at how many were Bad, Rough and Good, and move the numbers in `Get-SessionLimits` if
the ratings don't match what players said.
