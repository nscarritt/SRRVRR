# SRRVRR core (v0.7.0): test plan

Status: draft for the owner's review. Covers stories #47 to #51 (milestone v0.7.0) against the design spec
`docs/specs/2026-10-28-srrvrr-core-design.md`. Extended for v0.8.0 (#62, #63, #65, #66): sections 6.6 to 6.9
and their rows in section 7, against `docs/specs/2026-11-06-srrvrr-v0.8.0-design.md`; and for v0.10.0 (#90 to
#93): sections 6.10 to 6.13 and their rows in section 7, against `docs/specs/2026-11-26-srrvrr-workstation-design.md`;
and for v0.11.0 (#100 to #103): sections 6.14 to 6.17 and their rows in section 7, against
`docs/specs/2026-11-29-srrvrr-v0.11.0-history-design.md`; and for v1.4.0 (#140 to #143): sections 6.28 to 6.31 and
their rows in section 7, against `docs/specs/2026-12-15-srrvrr-game-card-design.md`.

## Contents
- [1. Scope and coverage goals](#1-scope-and-coverage-goals)
- [2. Test levels](#2-test-levels)
- [3. Design-for-testability rules for the build](#3-design-for-testability-rules-for-the-build)
- [4. Reusable test assets in the repo](#4-reusable-test-assets-in-the-repo)
- [5. CI](#5-ci)
- [6. Test cases per story](#6-test-cases-per-story)
- [7. Traceability](#7-traceability)
- [8. Test data, environments and running the tests](#8-test-data-environments-and-running-the-tests)
- [9. Risks and open questions](#9-risks-and-open-questions)

## 1. Scope and coverage goals

**In scope:** everything the spec adds or changes in v0.7.0: the modules, the page moved to `web\` with its fixed path table, the
`Host` and `Origin` checks, history, events, the two logs, Maintenance, the Flagged list, `DataPath` with its fallback, share check, lock and permissions,
the graceful stop, the exit codes, test builds and their firewall rules, the drives card change, the new settings, the
budgets, CI, and the README (#51). Existing behavior that #47 moves without changing (the `/stats` fields, the
page, the counter math, the settings validation that already exists) is covered by parity and regression tests.

**Out of scope:** v0.8.0 and later (spec "Not in this release"); the boot launcher itself (a separate project:
this plan only tests the contract SRRVRR offers it: exit codes, the stop signal, the runtime file list); the
temperature library and its installer, beyond "SRRVRR still starts with and without it".

### What "100%" means here

There are three numbers, each measured, and one explicit gap list. None of them is "100% of everything".

| Measure | Target | How it's measured | Gate |
|---|---|---|---|
| **Requirement coverage** | 100% of spec requirements (section 7) have at least one test id; every one that can be automated has an automated test | `tests\Traceability.Tests.ps1` reads the table in section 7 of this plan and checks that every test id it names exists in a `tests\*.Tests.ps1` file (as an `It` name prefix) or in a `docs\uat\*.md` checklist | Required from #47 |
| **Code coverage, modules** | 100% of commands in `modules\*.psm1` except `Platform.psm1` (Pester 5 "commands" coverage, which is what Pester measures; the JaCoCo report's line figure is reported next to it, also 100%) | Pester 5 `CodeCoverage` over `modules\*.psm1`, run in-process | Reported from #47; enforced at 100% once CI becomes required (after three green PRs in a row, section 5) |
| **Code coverage, `Platform.psm1`** | No percentage; every function in it is listed in the gap table below with its covering test | Same run (reported) | Review |
| **Code coverage, tool module** | 90% of commands in `tools\SRRVRR.Tools.psm1` | Same run | Advisory |
| **Residual script size** | `SRRVRR.ps1` keeps no decision logic outside the regions listed in the gap table below; anything with a branch that isn't OS plumbing moves to a module | Code review against the gap table; `tests\Static.Tests.ps1` counts functions defined in `SRRVRR.ps1` and fails if a new one appears that isn't on its allow list | Required from #48 |

Pester can't measure code that runs inside another runspace or another process (its coverage hooks are per
runspace). So **all logic is exercised by calling module functions directly in the test's own runspace,** and
the runspaces in `SRRVRR.ps1` are kept as thin loops that call those functions (section 3). That's what makes
100% of the modules reachable, and it's why `SRRVRR.ps1` itself has no percentage target.

**Pester has no "ignore this line" pragma.** 100% on the modules therefore means: no dead branches. A defensive
`catch` that can't be reached with a fake or a mock is removed, or moved to `modules\Platform.psm1` (below).

### The explicit gap: what can't be unit-covered in-process, and what covers it instead

`modules\Platform.psm1` holds the thin wrappers around the operating system (each a few lines with no decisions
of their own). It's excluded from the 100% target and listed here instead, with its covering tests.

| Code | Why not unit-covered | Covered by | Where it runs |
|---|---|---|---|
| Runspace bootstrapping in `SRRVRR.ps1` (creating runspaces, importing modules into them, the loops) | Another runspace; Pester coverage can't see it | Integration test that starts the samplers' loop functions in a real runspace with fakes (T47-14); smoke tests on a test build (T48-51 to T48-58) | Local and CI |
| The startup spinner, `Write-Status`, `Set-Step`, console cursor | Console UI | Static check of the `Steps` count (T47-07); smoke log check that every step is logged (T48-21) | Local and CI |
| The C# ETW network tracer (`ProcessNetTrace`) and the two C# exception classes | Kernel session needs administrator; C# isn't measured by Pester | Every `Add-Type` block compiled by the parse step (T47-32); unelevated child-process test: `Start()` returns false with "needs administrator" (T48-29). Elevated, CI only: `Start()` succeeds, the alive flag is set, `Drain()` sees bytes (T48-30) | Local (unelevated part), CI (elevated part) |
| Firewall cmdlets (`Get/New/Remove-NetFirewallRule`) | Change machine state; never run on the dev PC | Pure rule-plan function unit-covered (T48-43 to T48-46); the wrapper tested CI-only, elevated, on the throwaway runner (T48-47, T48-48) | CI only |
| Named stop event in the machine-wide namespace, with its access rules; the data folder permissions fix | Need administrator | Access rules built and checked by pure functions, unit-covered (T48-18, T48-33, T48-35); CI-only tests that create them and read them back (T48-19, T48-34) | CI only |
| Network share list (`Win32_Share`) | Real shares need administrator to create | Pure share check with a fake share list, unit-covered (T48-01 to T48-08); CI-only test with real shares above and below the data folder (T48-09) | Local (fake), CI (real) |
| `HttpListener` binding to all addresses (`http://+:port/`) | Needs administrator or a URL reservation | The router and the prefix choice are unit-covered (T48-46); the listener is integration-tested on `localhost`; the all-addresses bind is smoke-tested on CI (elevated) and in UAT | CI and UAT |
| Elevation checks, `-Stop`'s administrator prompt | Needs UAC interaction | Decision function unit-covered (T48-38); the prompt itself in UAT (`docs\uat\48-running-safely.md`) | UAT |
| Drive health, removable drives, mount points (`Get-Disk`, `Get-PhysicalDisk`, `Win32_Volume`) | Real hardware | Pure drive selection unit-covered (T48-65, T48-66); UAT with a spare removable drive | UAT |
| The page's JavaScript | Not PowerShell | `node --test` unit tests of the pure functions in `web\app.js` (section 2), CI only; the rest in UAT | CI and UAT |
| Hard process death (killed, out of memory, console window closed) | Can't write a last line by design | Test that a killed copy leaves no "stopped:" line and a crash-looking exit code (T48-58); the launcher's own records and the `stop-requested` marker | Local and CI |
| The boot launcher's restart policy | Another project | A reference fake launcher in `tests\fakes\` that implements the documented contract, driven by stub scripts (T48-67); the real launcher's own tests | Local and CI |

**Each release reports the gap as numbers,** in the PR description of #50 and in the release notes: modules
command coverage (target 100%), tool module coverage, number of requirements with an automated test, number
covered only by UAT (target: the ones marked "UAT only" in section 7, no more).

## 2. Test levels

Each test file declares its level with a Pester tag. `tools\Invoke-Checks.ps1` picks levels by tag.

| Level | Tag | What it tests | Tools and fakes | Where | Time budget |
|---|---|---|---|---|---|
| Static | `Static` | Parse, ASCII, structure rules (section 3) checked on the source with the PowerShell parser's AST | `tools\Test-Ascii.ps1`, `tools\Test-Parse.ps1`, `tests\Static.Tests.ps1` | Local, CI | 10 s |
| Unit | `Unit` | Pure functions in `modules\*.psm1` and `tools\SRRVRR.Tools.psm1` | Pester 5 `Mock`, the fake clock, fake counter reader, fake share list, fixtures, `TestDrive:` | Local, CI | 30 s |
| JS unit | `Js` (run by `node --test`, not Pester) | Pure functions in `web\app.js`: banner choice, `since` tracking, Maintenance gating, graph range memory | `tests\js\*.test.js`, no npm packages | CI (skipped locally when `node` isn't on the path) | 5 s |
| Integration | `Integration` | Modules working with real files and a real `HttpListener` on `http://localhost:<free port>/` with a temp `DataPath`; a sampler loop in a real runspace with fakes; the C# tracer compiled in a child process | `tests\TestHelpers.psm1` (`Start-TestServer`, `New-TestDataPath`, `Get-FreePort`, HTTP helpers) | Local, CI | 60 s |
| Elevated integration | `Elevated` | Firewall rules per copy, the machine-wide stop event and its access rules, a real network share, the ETW session | Same helpers; runs only when `$env:GITHUB_ACTIONS -eq 'true'` and the process is elevated | CI only (the runner is a throwaway machine; never the dev PC or the server) | 30 s |
| Smoke (end to end) | `Smoke` | A real test build started from its own folder, unelevated, as a child `powershell.exe`: starts, serves `/`, `/stats`, `/history`, `/events`; stops gracefully on `-Stop`; exit codes for settings errors, refusals and crashes; two copies don't touch each other | `tools\New-TestBuild.ps1`, `Start-TestBuild` / `Stop-TestBuild` in `TestHelpers` | Local (opt-in `-Smoke`), CI | 3 min |
| Performance | `Perf` (not Pester) | The spec's budgets | `tools\Measure-SRRVRR.ps1` against a test build on port 8091 (local) or on the runner (CI, informational only) | Local before every PR; CI informational | 2 min quick, 60 min soak |
| Security / negative | `Security` (also carries its level tag) | Request-forgery guard, stop-signal access rules, share check, cleanup deleting only matching old files, size caps, path traversal on `web\`, names never in logs | Mixed: mostly Unit and Integration | Local, CI | inside the levels above |
| Owner UAT | (markdown) | What only the owner can judge or do: two PCs, real drives, the look of the page, the boot launcher | `docs\uat\<story>.md` checklists plus `tools\Invoke-UatChecks.ps1` (read-only) | The owner's test build on port 8091 | about 15 min per PR |

**Unit** tests never touch the network, the registry, performance counters, the real clock or files outside
`TestDrive:`. Anything that would is passed in (section 3) or mocked with `Mock -ModuleName`.

**Integration** tests use a fresh temp `DataPath` per `Describe` (under `$env:TEMP\srrvrr-tests\<guid>`, removed
in `AfterAll`), a random free port (never 8091, so a running test build isn't disturbed), and real files. They wait
with `Wait-Until` (poll with a timeout), never a bare `Start-Sleep`.

**Smoke** tests build the copy under test with `tools\New-TestBuild.ps1 -Ref HEAD` into a temp folder, give it a
config with a free port, start it unelevated with `powershell.exe -NoProfile -ExecutionPolicy Bypass -File`, and
read its exit code with `-PassThru`. They never start anything from the live install, never use the live
install's stop event name, and refuse to run if the test build's folder is the live install (`New-TestBuild`
checks a `-LiveFolder` the owner passes, or `$env:SRRVRR_LIVE_FOLDER`; nothing in the repo names that folder).

**Performance** runs `tools\Measure-SRRVRR.ps1 -BaseUrl http://localhost:8091 -Folder <test build folder>` and
compares against `tools\budgets.psd1` (the spec's table as data). It only reads: HTTP GETs, performance counters,
process information and file sizes. On the CI runner the numbers are recorded but never fail a build (shared
hardware); on the owner's machine they go in the PR description next to the baseline.

**Security / negative** tests are listed with an `X` in the level column in section 6; each has its own id. The
main groups:
- `Host` allowlist (421, including a DNS-rebinding request) and the request-forgery guard on
  `POST /maintenance`: header, content type, `Origin` (required: no `Referer` fallback), scheme, port, `null`
  origin, preflight never answered, other methods refused, the rate limit (429).
- Stop signal: access rules (only SYSTEM and Administrators when elevated, only the current user when not), a
  name someone else created first (exit 3), one copy's `-Stop` never stopping another copy, the forced stop
  matching only this folder's script.
- Share check: equal, above, below, junctions, a sibling with a shared prefix, whole folder names, case and
  trailing separators, special shares ignored but hidden user shares counted, network paths and mapped drives, an
  unreadable share list. The data folder lock and the permissions fix.
- Cleanup: deletes only regular files with exact-pattern names older than retention by the name's date; never
  links or junctions, never the newest 7 days, nothing when the clock looks wrong.
- Size caps: the 20 MB daily cap on both logs (flags and the stopped line still written), `/stats?since=` at 50
  events, `/events` at 1,000, `history.json` read up to 2 MB, `maintenance.json` up to 4 KB, the Maintenance end
  time held to the maximum.
- Static files: no path traversal out of `web\`, the config file is never served.
- Privacy: a canary player name and stream title never reach any file under `DataPath`.

## 3. Design-for-testability rules for the build

These are requirements on the build, checked in code review and, where marked (S), by `tests\Static.Tests.ps1`.
Without them the coverage targets in section 1 can't be reached.

### 3.1 Where the logic lives

The spec names five modules. Three more are needed to make the rest of the logic in `SRRVRR.ps1` testable (open question OQ1 in section 9; the boot launcher checks every file in `modules\`, so it picks them up):

| Module | Holds | Extracted from today's `SRRVRR.ps1` |
|---|---|---|
| `modules\Counters.psm1` (spec) | Counter deltas, CPU total, GPU engine sums, per-process CPU / GPU / memory / network rows, disk IO per letter, `tickMs`, `Get-TracerLogEntry` | The fast sampler's body |
| `modules\History.psm1` (spec) | `double[]` rings per line with the newest reading's time and a lock, line registration, the hand-built JSON writer, save (tmp and swap), load (size cap, age, version, damage) | New |
| `modules\Events.psm1` (spec) | Event ids, the shared queue, the drain (ids, suppression, writes, publishing a new array), change detection (old state vs new), the JSONL writer, the in-memory index for `/events`, cleanup | New, plus the page's `watchValheim` / `watchPlex` comparisons moved to the server |
| `modules\Logging.psm1` (spec) | Log line format, the once-a-minute throttle, the 20 MB daily cap (flags and the stopped line exempt), the trap's exception formatter | New |
| `modules\Web.psm1` (spec) | `Invoke-SrrRoute` (routing as a plain function), the `Host` allowlist (421), the `POST /maintenance` guard (header, content type, `Origin`), the fixed static path table, method rules (405), `/stats` snapshot building, `?since=` and `?days=` parsing and limits, the Maintenance rate limit | HTTP loop |
| `modules\Settings.psm1` (new) | Defaults, `$retired`, reading the config, validation (old and new settings), `Test-PrivateAddress`, `Test-SingleAddress`, `DataPath` resolution and fallback, the share check, the lock, the permissions plan, Maintenance state and its file, the exit code map | Settings section, firewall address checks |
| `modules\Control.psm1` (new) | Path normalization for the stop event, stop event naming and trust check, the stopper's decision logic, process selection for the forced stop, the firewall rule plan, the listener prefix choice, drive selection for the drives card, the worker watcher's decisions | `-Stop` block, firewall reconcile, slow sampler's drive list |
| `modules\Platform.psm1` (new) | Thin wrappers only: `Get-ShareList`, `Test-Elevated`, `New-StopEvent`, `Open-StopEvent`, `Set-DataFolderAcl`, `Sync-FirewallRule`, `Get-SRRVRRProcessList`, `Get-VolumeInfo`, `Read-CounterCategory` | OS calls |

`SRRVRR.ps1` is the composition root: it reads settings through `Settings.psm1`, wires real dependencies into the
modules, creates the runspaces, and runs the listener loop, which drains the event queue between requests and
calls `Invoke-SrrRoute` for every request, only copying its result to the response.

The two C# exception classes (`SrrSettingsException`, `SrrRefusalException`) are compiled once, early in
`SRRVRR.ps1`, and also by `TestHelpers` for unit tests (the source lives in one place: a here-string the tests read
with `Get-AddTypeSource`, open question OQ1).

### 3.2 Rules

1. **Inject the clock.** No module calls `Get-Date`, `[DateTime]::Now`, `[DateTime]::UtcNow` or
   `[DateTimeOffset]::*Now` directly (S). Pure functions take `-Now` (a `[DateTimeOffset]`); stateful objects
   (`New-HistoryStore`, `New-EventStore`, `New-ErrorThrottle`, `New-DailyLog`) take `-Clock`, a scriptblock that
   returns a `[DateTimeOffset]`, defaulting to `{ [DateTimeOffset]::Now }` set in `SRRVRR.ps1` only. Durations
   are measured with an injectable stopwatch (`-Stopwatch`, default `[Diagnostics.Stopwatch]::StartNew()`), so
   `tickMs` is testable.
2. **Inject the file system root.** Every function that reads or writes data takes `-DataPath` (or `-LogDir`,
   `-StateDir`, `-WebRoot`). No module uses `$PSScriptRoot` except to find its sibling modules (S). Writes go
   through one function, `Write-DataFile -Path -Content` in `Settings.psm1`, which is where a write failure
   triggers the fallback, so the fallback can be tested by pointing it at a read-only folder.
3. **Inject the counter source.** `Counters.psm1` never creates `PerformanceCounterCategory` objects. It takes
   snapshots shaped like `ReadCategory()`'s result (category -> counter -> instance -> `CounterSample`), from a
   reader scriptblock. The real reader is `Read-CounterCategory` in `Platform.psm1`; tests use
   `tests\fakes\FakeCounterReader.psm1`. The same applies to `Get-Process` output (passed in as objects with
   `Id`, `ProcessName`, `TotalProcessorTime`, `WorkingSet64`) and to the tracer's `Drain()` result (passed in as
   a dictionary).
4. **Inject the share list and elevation.** `Test-PathInShare -Path -Shares` and `Resolve-DataPath -Shares
   -IsElevated -TestWritable` take plain data. Only `Platform.psm1` calls `Get-CimInstance Win32_Share`.
5. **Request handlers are plain functions.** `Invoke-SrrRoute -Method -Path -Query -Headers -Body -RemoteAddress
   -LocalPort -Context` returns `@{ Status; ContentType; Body; Headers }` and never touches `HttpListener`
   objects. `-Context` is a hashtable holding the state, the stores and the settings. The listener loop is the
   only code that reads `$ctx.Request` and writes `$ctx.Response`.
6. **No `Write-Host`, `Write-Output` for messages, `exit`, `$global:`, `Read-Host` or `[Console]` in modules**
   (S). Modules return values or throw; messages for the console go back to `SRRVRR.ps1` as data (for example a
   `Notes` list from `Test-SrrSettings`).
7. **Exit codes through one function.** Modules throw `SrrSettingsException` (exit 2) or `SrrRefusalException`
   (exit 3), the spec's C# classes. `Get-SrrExitCode -ErrorRecord` maps an error to its code by exception type,
   looking through `InnerException` and PowerShell's wrapping (anything else: 1). `SRRVRR.ps1` has one function, `Exit-SRRVRR -Code -Reason`, that writes the last log
   line ("stopped: <reason> (exit <code>)") and calls `exit`. `Static.Tests.ps1` checks that `exit` appears in
   `SRRVRR.ps1` only inside `Exit-SRRVRR` and the `-Stop` block (S).
8. **Limits are parameters with the spec's defaults:** ring size 900, store size 200, suppression 10 minutes,
   throttle 60 s, daily cap 20 MB, stop wait 10 s, history max age 15 minutes, save interval 5 minutes, `since`
   limit 50, `/events` limit 1,000, history read cap 2 MB, Maintenance read cap 4 KB, rate limit 10 s and 60 a day,
   cleanup floor 7 days, launcher-facing marker window 60 s. Tests pass small values (a 2 KB cap, a 5-slot ring) to stay fast; one test per
   limit checks the default value.
9. **Modules load by full path.** `SRRVRR.ps1` imports `Join-Path $PSScriptRoot 'modules\<Name>.psm1'`, and each
   runspace gets the same full paths through `InitialSessionState.ImportPSModule`. No `Import-Module <Name>`
   without a path, no `#Requires -Modules`, no use of `$env:PSModulePath` (S).
10. **The runspace loops are thin.** Each loop body is one call: `Invoke-FastTick -State -Reader ...` and
    `Invoke-SlowTick -State -Tick ...`, defined in modules, with a `try/catch` that hands the error to the
    throttled log. Any branch inside the loop beyond "call, catch, sleep" belongs in the module (review rule).
11. **The page's logic is testable without a browser.** `web\app.js` keeps its pure functions (`shouldBanner`,
    `nextSince`, `rangeFromStorage`, `bits`, `size`, `speed`, `since`, `plexRes`, ...) free of DOM access and ends
    with `if (typeof module !== 'undefined') { module.exports = { ... }; }`, so `node --test` can load it. The DOM
    code calls them.
12. **The C# stays C# 5 and reports, never throws, across the callback.** `ProcessNetTrace` wraps its callback
    and thread body in `try/catch` and keeps the last error's text and type, an error count and a thread-alive
    flag in public static fields. The fast sampler reads them through `Get-TracerLogEntry -Current -LastLogged`
    (pure, in `Counters.psm1`), so what gets logged is unit-tested.
13. **Static files come from a fixed table.** `Get-StaticRoute -UrlPath` returns one of `/`, `/app.js`,
    `/style.css`, or `/img/<name>` with `<name>` matching `^[a-z0-9-]+\.(svg|png)$`, each with its fixed file and
    content type; anything else is `$null` (404). The file path is never built from more of the URL than that
    checked name.
14. **Saved files carry a format version and their own times** (`history.json`: `version`, `newestMs`, `stepMs`;
    `maintenance.json`: `version`, `on`, `untilMs`), and loaders decide on those, not the file's modified time, so
    tests don't need to change file times.
15. **Cross-thread work goes through the shared queue.** Samplers and the web code only call
    `Add-SrrQueueItem` (event or error). `Invoke-QueueDrain -Queue -Store -Writers -Clock` does ids, suppression,
    throttling, writes and publishing, and is called by the main loop; tests call it directly.
16. **Wait points are functions.** The request loop and every `Set-Step` call `Test-StopSignal`, which tests mock
    to simulate a stop arriving at a given step.
17. **Which copy am I** is one function, `Get-SrrCopyKind -Folder` (`live` or `test`), so the firewall names and
    the stop event follow from it in tests (open question OQ2: how a test copy is recognized).

## 4. Reusable test assets in the repo

All paths are relative to the repo root. Everything under `tests\`, `tools\`, `docs\` and `.github\` is
`export-ignore`, so none of it ships in a release. "Copyable" marks assets with nothing SRRVRR-specific in them,
which other PowerShell 5.1 repos can take as they are.

### 4.1 Test infrastructure

| Path | What it does | Copyable |
|---|---|---|
| `tests\TestHelpers.psm1` | Imported by every test file (`BeforeAll { Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force }`). Functions below. | Mostly (the `*-TestBuild` functions are SRRVRR's) |
| `tests\PesterConfiguration.psd1` | The one Pester 5 configuration: `Run.Path = tests`, `TestResult` (NUnitXml to `out\test-results.xml`), `CodeCoverage` (paths `modules\*.psm1` and `tools\SRRVRR.Tools.psm1`, JaCoCo to `out\coverage.xml`, `CoveragePercentTarget = 100`, `UseBreakpoints = $false`), `Output.Verbosity = Detailed`. `Invoke-Checks.ps1` loads it with `New-PesterConfiguration -Hashtable` and overrides tags | Yes |
| `tools\Invoke-Checks.ps1` | The one entry point, used locally and by CI. Parameters: `-Level Static,Unit,Integration` (default), `-Smoke`, `-Elevated` (refused unless on CI), `-Coverage`, `-CI` (fails on coverage below target once required). Steps: import the pinned versions first thing (`Import-Module Pester -RequiredVersion <x>` and `Import-Module PSScriptAnalyzer -RequiredVersion <y>`, the versions written once at the top; removing an autoloaded 3.4 first; a plain message and exit 2 if the pinned version isn't installed, so the built-in Pester 3.4 is never used by mistake), run `Test-Parse.ps1` and `Test-Ascii.ps1`, run PSScriptAnalyzer, run Pester, run `node --test tests\js` if `node` is found (required with `-CI`), write a summary table to the console and `out\summary.md`. Exit code: 0 all passed, 1 failures | Yes (paths at the top) |
| `tools\Test-Ascii.ps1` | Lists every non-ASCII byte in `*.ps1`, `*.psm1`, `*.psd1`, `*.bat` with file, line and column; exit 1 if any. `web\` is skipped (may be UTF-8). Also checks `.bat` files are CRLF | Yes |
| `tools\Test-Parse.ps1` | Parses every `*.ps1` / `*.psm1` / `*.psd1` with `[Management.Automation.Language.Parser]::ParseFile`, then compiles every `Add-Type -TypeDefinition` block it finds (the network tracer, the exception classes, the temperature reader) in a child `powershell.exe`, so C# 6+ syntax fails here and not at start; prints errors with line numbers; exit 1 if any | Yes |
| `tools\Test-NoPrivateInfo.ps1` | Scans tracked files (`git ls-files`) for IPv4 addresses outside the documentation ranges and private examples on an allow list, UNC paths, drive-letter paths, e-mail addresses, and any word in an optional local deny list (`$env:SRRVRR_DENYLIST` or `.git\info\private-words.txt`, never committed). Exit 1 with file and line | Yes |
| `tools\Test-PathLength.ps1` | Fails if any runtime file under a given root would exceed 259 characters (the long path limit on these machines) | Yes |
| `tools\PSScriptAnalyzerSettings.psd1` | Rules for all code (`PSUseCompatibleSyntax` for 5.1, `PSAvoidUsingInvokeExpression`, `PSAvoidGlobalVars`, `PSUseDeclaredVarsMoreThanAssignments`, ...). `PSAvoidUsingWriteHost` is excluded for `SRRVRR.ps1` and `tools\` only (console UI); modules get it as an error | Yes |
| `tools\SRRVRR.Tools.psm1` | Shared code for the tools: percentile, budget comparison, process lookup by folder (HttpListener's port is owned by the System process, so the port can't identify SRRVRR), git archive extraction. Unit-tested to 90% | Partly |
| `tools\budgets.psd1` | The spec's budget table as data: `ProcessCpuPercentOfMachineMax = 1`, `MemoryVsPreviousReleaseMBMax = 25` (private bytes after 60 minutes), `StatsP95MsMax = 30` (also under `/history` and `/events` load), `HistoryMsMax = 50`, `EventsMsMax = 50`, `PageLoadMsMax = 150`, `StartupSecondsMax = 20`, `DiskWriteMBPerDayMax = 100`, `TickMedianTolerance = 10%` or 5 ms of `TickMsBaseline`, plus the v0.6.0 baseline values. `TickMsBaseline` and each release's memory figure are filled in from measurements (#47 for the tick) | Pattern |

**`tests\TestHelpers.psm1` functions:**

| Function | Does |
|---|---|
| `New-FakeClock -Start <DateTimeOffset>` | Object with `.Now()`, `.Advance([TimeSpan])`, `.AdvanceSeconds(n)`, `.Set(t)` and `.Clock` (a scriptblock for `-Clock` parameters). Starts at a fixed date that crosses no daylight-saving change unless asked |
| `New-TestDataPath` | Creates `$env:TEMP\srrvrr-tests\<guid>` with `state\` and `logs\`; returns the path; `Remove-TestDataPath` deletes only folders under `srrvrr-tests` |
| `New-ReadOnlyFolder` / `Remove-ReadOnlyFolder` | A folder the current user can't write (deny-write ACE for the current user), for fallback tests; removes the ACE before deleting |
| `Get-FreePort` | Binds a `TcpListener` to `127.0.0.1:0`, reads the port, releases it; skips 8091 and any port in `-Exclude` |
| `Start-TestServer -Context -Port` / `Stop-TestServer` | Runs a real `HttpListener` on `http://localhost:<port>/` in a background runspace that calls `Invoke-SrrRoute` for each request: the production router behind a real socket, without starting SRRVRR. Retries once on a port clash |
| `Invoke-TestRequest -Method -Url -Headers -Body` | `HttpWebRequest` wrapper that returns `@{ Status; Headers; Body; Json; Ms }` and never throws on 4xx/5xx (PowerShell 5.1's `Invoke-WebRequest` throws and needs IE settings) |
| `Read-JsonLines -Path` | Returns each line as an object; reports bad lines as `@{ Line; Error }` instead of throwing |
| `ConvertTo-JsonShape -Json` | Reduces a JSON document to its key paths and types (`services[].cpu: number`), for parity checks |
| `Wait-Until -Condition -TimeoutSeconds -IntervalMs` | Polls; throws with the last value on timeout |
| `Get-ScriptAst -Path` / `Get-HereString -Path -Variable` / `Get-AddTypeSource -Path -TypeName` | Read `SRRVRR.ps1` (or an old version from `git show`) without running it: the page here-string of v0.6.0, the C# source of `ProcessNetTrace` |
| `Invoke-InChildPowerShell -Script -TimeoutSeconds` | Runs a script in a new `powershell.exe -NoProfile` (needed for `Add-Type`, which can't be unloaded), returns output and exit code |
| `New-TestBuild` / `Start-TestBuild` / `Stop-TestBuild` | Wrap `tools\New-TestBuild.ps1`; start the copy unelevated as a child process with `-PassThru`; stop it with its own `-Stop` and return the exit code; always kill leftovers in `AfterAll` (only processes whose command line points into the test build's folder) |
| `Assert-NoCanary -Root -Words` | Fails if any file under `Root` contains one of the canary words (player name, stream title, process name) |
| `New-FakeShareList` | Share objects (`Name`, `Path`, `Type`) from a short list, including special shares (type bit 0x80000000) and hidden user shares |
| `New-TestJunction -Path -Target` | A directory junction (`mklink /J` needs no administrator), removed in `AfterAll` without touching the target |
| `New-SquattedStopEvent -Folder -Everyone` | Creates the copy's `Local\` stop event name first with an open access rule, to test the taken-name refusal; returns a handle to close |
| `Lock-TestDataPath -DataPath` | Holds `state\srrvrr.lock` open exclusively, as a running copy would |

### 4.2 Fixtures (`tests\fixtures\`)

All fixtures are made-up data: no real names, titles, addresses or paths from the owner's machines. Drive
letters in fixtures are arbitrary.

| Path | Contents | Used by |
|---|---|---|
| `tests\fixtures\stats\v0.6.0-shape.json` | Key paths and types of v0.6.0's `/stats`, produced once with `ConvertTo-JsonShape` from a real response with values removed | #47 parity, every later PR |
| `tests\fixtures\stats\v0.7.0-sample.json` | A full `/stats` with `tickMs`, `maintenance` and three events | JS tests, `/stats` contract tests |
| `tests\fixtures\history\good.json` | `version: 1`, `newestMs` = fixture time, `stepMs: 1000`, five lines of 900 numbers with a few `null`s | History load |
| `tests\fixtures\history\stale.json` | Same, `newestMs` 15 minutes and 1 second before the fixture time (plus `edge.json` at 14:59) | Age check |
| `tests\fixtures\history\damaged.json` | Cut off mid-array | `.bad` rename |
| `tests\fixtures\history\unknown-version.json` | `version: 99`, otherwise valid | Version check, rollback |
| `tests\fixtures\history\wrong-types.json` | Valid JSON with strings and nested objects in the arrays | "Numbers only" |
| `tests\fixtures\history\oversize.json` | Generated at test time (not committed): 2 MB + 1 byte, and exactly 2 MB | Size cap |
| `tests\fixtures\maintenance\on.json`, `expired.json`, `far-future.json` (`untilMs` a year ahead), `damaged.json`, `unknown-version.json`, plus a generated 4 KB + 1 byte file | Maintenance state files | Maintenance load, clamp, size cap |
| `tests\fixtures\events\events-good.jsonl` | 20 events across severities, one with `maintenance: true` | `/events`, Flagged list |
| `tests\fixtures\events\events-bad-lines.jsonl` | Good lines plus an empty line, a non-JSON line and a cut-off last line | Reader robustness |
| `tests\fixtures\logs\names.txt` | File names for the cleanup test: matching old, matching new, look-alikes (`events-2026-01-01.jsonl.bak`, `events-2026-1-1.jsonl`, `Events-2026-01-01.jsonl` (case), `events-2026-01-01.log` (wrong pairing is still matched by the spec's pattern, so it's listed to pin that), `srrvrr-2026-13-40.log`, `notes.txt`, `history.json`), created at test time in a temp `logs\` folder, plus a junction and a symbolic link with matching names | Cleanup |
| `tests\fixtures\counters\*.json` | Pairs of counter snapshots (previous, current) as raw values, base values, frequencies, timestamps and counter types, with the expected results: CPU `_Total`, GPU engines for two adapters, network adapters, disk instances (letters, volumes, `_Total`), process IDs and private working sets | Counters |
| `tests\fixtures\processes\*.json` | Process lists (id, name, CPU seconds, working set) for Valheim and Plex present, missing, and exiting between reads | Per-process rows |
| `tests\fixtures\cmdlines\*.json` | Process command lines for `-Stop`: quoted and unquoted `-File` paths, spaces, two copies in two folders, the legacy test file name, a `-Stop` process, the caller's own id | Process selection |
| `tests\fixtures\drives\*.json` | Volumes (`Win32_Volume`, including a folder mount point) and disk health: fixed, removable holding `DataPath`, a data drive under 1 GB, a missing data drive, health `Unknown` | Drives card |
| `tests\fixtures\config\*.psd1` | One valid config per new setting's boundary, one invalid per rule, a config that doesn't parse, a legacy-named file | Settings, exit code 2 |
| `tests\fixtures\activity\*.json` | Valheim and Plex activity before and after (joins, leaves, new stream, offline, query errors) with canary names | Event detection, privacy |

### 4.3 Fakes (`tests\fakes\`)

| Path | Does |
|---|---|
| `tests\fakes\FakeCounterReader.psm1` | `New-FakeCounterReader -Snapshots <fixture>` returns a reader scriptblock that hands out the snapshots in order, building real `System.Diagnostics.CounterSample` values (it has a public constructor), and can be told to throw on the Nth read |
| `tests\fakes\FakeShareList.psm1` | `New-FakeShareList` (also re-exported by `TestHelpers`): disk shares, hidden user shares (name ending in `$` but not administrative), administrative shares (`ADMIN$`, `IPC$`, drive-root shares) |
| `tests\fakes\FakeProcessSource.psm1` | Process lists from `tests\fixtures\processes\`, with exiting processes that throw on `TotalProcessorTime` |
| `tests\fakes\FakeLauncher.ps1` | A reference implementation of the launcher contract (spec, Dependencies and section 5): starts a script, restarts only on crash codes, at most 3 times in 10 minutes, treats an exit within 60 s of `state\stop-requested` as requested and deletes the marker; logs each decision. Driven by stub scripts that exit with a given code. The launcher project can copy it as its own test oracle |
| `tests\fakes\FakeStatsServer.ps1` | A tiny `HttpListener` that serves a fixed `/stats` (and `/history`) from a fixture, for testing `tools\Measure-SRRVRR.ps1` and `tools\Invoke-UatChecks.ps1` without SRRVRR |

### 4.4 Tools that also serve the owner

| Path | Does |
|---|---|
| `tools\New-TestBuild.ps1` | `-Ref <branch or tag> -Destination <folder> [-Port 8199] [-DataPath <folder>] [-LiveFolder <folder>] [-Force]`. Runs `git archive --format=zip <ref>` (so only runtime files, by `export-ignore`) and expands it into `Destination`; writes a test config (`Port`, `DataPath`, `Processes` as in the example); marks the folder as a test copy (OQ2); writes `TESTBUILD.txt` with the ref, commit and time. Refuses: a destination inside `-LiveFolder` (or `$env:SRRVRR_LIVE_FOLDER`), a non-empty destination without `-Force`, `-Force` on a folder without `TESTBUILD.txt`, paths that `Test-PathLength.ps1` rejects. Never reads or copies the live config |
| `tools\Measure-SRRVRR.ps1` | `-BaseUrl -Folder [-Seconds 60] [-SoakMinutes 0] [-Budgets tools\budgets.psd1] [-OutFile]`. Read-only: SRRVRR's own CPU as a percentage of the whole machine over the window (process found by folder; `% Processor Time` of that process / logical CPUs), its private bytes (at start, at the end, and after 60 minutes with `-SoakMinutes 60`), `/stats` median and p95 over 120 requests both idle and while a second thread requests `/history` and `/events` in a loop, `/history` and `/events?days=31` times, `/stats` size, page load (`/` plus its assets), `tickMs` median and max from `/stats` (compared with the baseline: within 10% or 5 ms), startup time (when given `-StartedAt`, or read from the crash log's first and "serving" lines), disk writes (growth of `state\` and `logs\` over the window, scaled to a day; process write bytes as an upper bound). Prints a markdown table with the budget and the baseline beside each number, for the PR description; exit 1 if a budget is exceeded (exit 0 with `-Informational`) |
| `tools\Invoke-UatChecks.ps1` | `-Story 47..51 -BaseUrl -Folder`. Runs the read-only checks for one story's checklist (fields in `/stats`, the history file's age and size, the last lines of today's logs, the newest events, the Maintenance state, the drives card's entries) and prints pass / fail / "look" lines matching the checklist's numbers |
| `docs\uat\47-foundation.md` ... `docs\uat\51-readme.md` | One checklist per story: setup (build the test copy), numbered steps, what to look for, which steps `Invoke-UatChecks.ps1` checks for you, and a results block to paste into the PR. About 15 minutes each |

### 4.5 Notes on reuse

- **Copyable as they are:** `Test-Ascii.ps1`, `Test-Parse.ps1`, `Test-NoPrivateInfo.ps1`, `Test-PathLength.ps1`,
  `PSScriptAnalyzerSettings.psd1`, `PesterConfiguration.psd1`, `Invoke-Checks.ps1`, and the generic half of
  `TestHelpers.psm1` (clock, temp folders, free port, HTTP helpers, JSONL reader, `Wait-Until`, AST helpers,
  child process runner, canary check). If two or more repos adopt them, they can move into their own module
  with a version, copied into each repo (a vendored copy, not a dependency fetched at test time).
- **Reusable workflows:** a public repo can't call a reusable workflow kept in a private repo. If the owner wants
  one shared CI workflow, it has to live in a public repo (or be copied into each repo). This plan keeps
  SRRVRR's workflow self-contained.
- **Checklists** follow one template (`docs\uat\_template.md`) so other projects can copy the format.

## 5. CI

File: `.github\workflows\checks.yml` (spec section 1). Every step runs in **Windows PowerShell 5.1**
(`shell: powershell`), never `pwsh`, because 5.1 is what SRRVRR runs on.

**Triggers:** `pull_request` (all branches, so stacked PRs are checked), `push` to `main`, and
`workflow_dispatch`. **Permissions:** `contents: read` only. **Runner:** a pinned Windows image (for example
`windows-2022`), not `windows-latest`, so an image change doesn't silently change results; bump it in its own PR.
Third-party actions are pinned to a full commit SHA. **Concurrency:** one run per branch, newer cancels older.

| Job | Steps | Needs | Time |
|---|---|---|---|
| `static` | Checkout; `tools\Test-Parse.ps1` (including compiling every `Add-Type` block); `tools\Test-Ascii.ps1`; `tools\Test-NoPrivateInfo.ps1`; `tools\Test-PathLength.ps1 -Root .` | - | 1 min |
| `analyze` | Checkout; restore the module cache; install PSScriptAnalyzer at a pinned version (`Install-Module -Scope CurrentUser -RequiredVersion <x> -Force`, after `Install-PackageProvider NuGet -Force` and TLS 1.2, which 5.1 needs); `Invoke-ScriptAnalyzer -Recurse -Settings tools\PSScriptAnalyzerSettings.psd1`; upload the findings as SARIF (`out\psscriptanalyzer.sarif`) | - | 2 min |
| `test` | Checkout (full history, for the parity test's `git show`); restore the module cache; install Pester at a pinned 5.x version the same way; `tools\Invoke-Checks.ps1 -CI -Coverage -Level Static,Unit,Integration,Elevated -Smoke` (its first lines are the `Import-Module ... -RequiredVersion` calls, so CI and local runs use the same pinned versions); `node --test tests\js` (Node is on the runner image); upload `out\test-results.xml`, `out\coverage.xml`, `out\summary.md` as the `test-results` artifact (always, also on failure); write `out\summary.md` to the job summary | - | 5 min |
| `measure` | Build a test copy with `tools\New-TestBuild.ps1 -Ref HEAD`; start it; `tools\Measure-SRRVRR.ps1 -Informational -Seconds 30`; upload the table; stop the copy and check exit code 0 | `test` | 3 min |

**Elevated tests in CI.** GitHub's Windows runners run as an administrator on a machine that's thrown away after
the job, so the `Elevated` tests (firewall rules, the machine-wide stop event and its access rules, a real share,
the ETW session) run there and only there. `Invoke-Checks.ps1 -Elevated` refuses unless `$env:GITHUB_ACTIONS` is
`true` and the process is elevated, so they can't run on the dev PC or the server by mistake.

**Advisory, then required.**

| Stage | When | What fails the check |
|---|---|---|
| Advisory | From #47 until the checks have passed on three PRs in a row (spec section 7) | Nothing blocks merging. The jobs still report red/green; coverage is reported, not enforced. `continue-on-error: true` on the jobs. `out\summary.md` keeps a "green streak" line the owner can read |
| Required | After the third green PR in a row | `static`, `analyze` (errors only) and `test` become required status checks on `main` (branch protection, set by the owner). Coverage enforced: modules 100% commands. Tool module 90% stays advisory. A red run before that resets the streak |
| Informational, always | - | `measure` (shared hardware). Lowering any target needs a note in the PR and an update to this plan |

Turning a stage on is one change: removing `continue-on-error` and passing `-CI` thresholds; the owner adds the
required checks in the branch protection settings.

**What CI can't do:** it can't measure the budgets on the server's hardware (the owner's local run does, section
8), can't open the page on two PCs, and can't reach the owner's machines (it never should).

## 6. Test cases per story

**How to read the tables.** `Req` uses the requirement ids from section 7. `Lvl`: S static, U unit, J JS unit, I
integration, E elevated integration (CI only), K smoke on a test build, P performance, A owner UAT; a trailing X
marks a security / negative test. `Asset` names what the test uses: TH `tests\TestHelpers.psm1`, CLK fake clock,
FCR fake counter reader, FSL fake share list, FPS fake process source, FSS fake stats server, FCU fake AI server
`tests\fakes\FakeComfyUi.psm1` (v0.10.0), FX `tests\fixtures\...`, NTB `tools\New-TestBuild.ps1`, MS
`tools\Measure-SRRVRR.ps1`, UC `tools\Invoke-UatChecks.ps1`.
Every Pester `It` starts with its id (`It 'T48-07 refuses a fallback folder inside a share'`), so
`Traceability.Tests.ps1` can find it. Test file per area: `Counters.Tests.ps1`, `History.Tests.ps1`,
`Events.Tests.ps1`, `Logging.Tests.ps1`, `Settings.Tests.ps1`, `Server.Tests.ps1`, `Static.Tests.ps1`,
`Parity.Tests.ps1`, `Smoke.Tests.ps1`, `Elevated.Tests.ps1`, `Tools.Tests.ps1`, `Traceability.Tests.ps1`, and
`tests\js\app.test.js`.

Where a case says "pinned", the expected value is this plan's proposal for something the spec leaves open; the
matching question is in section 9, and the test changes if the owner decides otherwise.

### 6.1 #47 Foundation, no change in behavior

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T47-01 | F1 | S | Repo tree | `modules\Counters.psm1`, `web\index.html`, `web\app.js`, `web\style.css`, `web\img\`, `tests\`, `tools\Measure-SRRVRR.ps1`, `.github\workflows\checks.yml` exist | - |
| T47-02 | F4 | S | All `*.ps1`, `*.psm1`, `*.psd1`, `*.bat` | No non-ASCII byte; `.bat` files are CRLF; `web\index.html` declares `charset=utf-8` | Test-Ascii |
| T47-03 | F4, Q2 | S | Same files | Parser reports no errors | Test-Parse |
| T47-04 | F2 | S | `SRRVRR.ps1` AST; `Stop SRRVRR.bat`; `Start SRRVRR.bat` | `param()` has exactly `Port` (int) and `Stop` (switch); the .bat files still call `SRRVRR.ps1` by the same relative path | TH (AST) |
| T47-05 | F6, DEP3 | I | `git archive --format=zip HEAD`, listed | No entry under `tests/`, `tools/`, `docs/`, `.github/`, and no `.gitattributes` or `.gitignore`; contains `SRRVRR.ps1`, every `modules/*.psm1`, every `web/` file, the .bat files, the config example, `Install-TemperatureSensors.ps1` | - |
| T47-06 | F7 | I | `git check-ignore state/history.json logs/srrvrr-2026-01-01.log SRRVRR.config.psd1` | All three ignored | - |
| T47-07 | F1 | S | `SRRVRR.ps1` AST | Number of `Set-Step` calls equals `Steps`; the last `Set-Step` is `'Reticulating Splines...'` | TH (AST) |
| T47-08 | F5 | S | `SRRVRR.ps1` and module ASTs | Every `Import-Module` is `Import-Module -Name <full path> -Force` with the path built from SRRVRR's own folder and `modules\`, and each runspace script starts with its imports; no import by bare name; no `$env:PSModulePath`; no `#Requires -Modules` | TH (AST) |
| T47-09 | F1 | S | Module ASTs | No `Write-Host`, `exit`, `$global:`, `Read-Host`, `[Console]`, `Get-Date`, `[DateTime]::Now`/`UtcNow`, `[DateTimeOffset]::Now`/`UtcNow` in any module (section 3, rules 1 and 6) | TH (AST) |
| T47-10 | F5, SEC4 | K X | Test build started with `$env:PSModulePath` pointing at a decoy folder holding a `Counters` module that writes a canary file on import | Copy serves `/stats`; canary file never created | NTB, TH |
| T47-11 | F1 | U | Counter snapshot pairs (CPU) | `_Total` CPU equals the fixture's expected value to 0.1; first snapshot (no previous) gives no values; an instance missing from the previous snapshot is skipped; result capped at 100, and a fractional value such as 79.9 kept, not rounded (#81); no module writes a percentage cap as `[math]::Min(100, ...)` | FCR, FX counters |
| T47-12 | F1 | U | GPU engine snapshots for two adapters | Engines summed across processes; busiest engine and its type reported; the other adapter's LUID excluded; no `GPU Engine` category gives 0 and `''`; GPU memory summed for the chosen LUID only | FCR, FX counters |
| T47-13 | F1 | U | Process lists + snapshots | Per-row CPU % = CPU seconds / (elapsed x cores), capped at 100; fractional CPU and GPU (79.9) kept, not rounded (#81); `coresUsed`; memory % uses private working set, falling back to `WorkingSet64`; row `online = $false` when the main process is missing; a process that throws on `TotalProcessorTime` is skipped, not fatal; `tx`/`rx` null without the tracer, bytes per second with it | FPS, FCR |
| T47-14 | F1, F8 | I | `Invoke-FastTick` in a real runspace (module imported by full path), fake reader | State becomes `ready` with `ts` and `tickMs`; when the reader throws on the 3rd read, `state.error` is set and the 4th tick succeeds and clears it | FCR, TH |
| T47-15 | F1 | U | Disk and network snapshots | Only letter instances (`X:`) in `diskIO`, uppercased; `HarddiskVolume*` and `_Total` excluded; network rx/tx summed over adapters | FCR |
| T47-16 | B9, D1 | U | Fake stopwatch reading 37.4 ms | `tickMs` = 37 (number, rounded) in the state; with no tick yet, `tickMs` is `null` (pinned) | CLK |
| T47-17 | D6, DEP1 | I | `/stats` from the router with a fixture state | Its shape contains every key path and type in `v0.6.0-shape.json`; the only new path is `tickMs: number` | FX stats, TH |
| T47-18 | D6, DEP1 | K | v0.6.0 tag and HEAD built side by side with NTB on two free ports | Same `/stats` shape apart from `tickMs`; same `Content-Type` and `Cache-Control: no-store` on `/` and `/stats` | NTB, TH |
| T47-19 | F1 | U | v0.6.0's `$html` here-string (via `git show v0.6.0:SRRVRR.ps1`) and HEAD's `web\` files | Same set of element ids; script text equal to `app.js` after whitespace normalization (ignoring the `module.exports` tail); CSS equal to `style.css` after normalization; every `data:` image in the old page decodes to the same bytes as a file in `web\img\` that the new page references in the same place | TH (AST, here-string) |
| T47-20 | F3 | I | GET `/`, then each asset `index.html` references | 200 each; fixed content types `text/html; charset=utf-8`, `application/javascript`, `text/css`, `image/png` / `image/svg+xml`; every one has `X-Content-Type-Options: nosniff`; total page size reported | TH (test server) |
| T47-21 | F3 | I | Temp web root; GET `/`; edit `index.html`; GET `/` | Second response has the edit, without a restart | TH |
| T47-22 | W1, SEC4 | U X | `Get-StaticRoute` with `/../SRRVRR.ps1`, `/%2e%2e/SRRVRR.config.psd1`, `/img/..%5c..%5cSRRVRR.config.psd1`, `/img/%2e%2e%2fx.png`, `/img/A.png` (upper case), `/img/a_b.png`, `/img/a.png.exe`, `/img/a.gif`, `/img/`, `/app.js/`, `/web/app.js`, a NUL character, a 4 KB path | `$null` (404) for each; for the good names, the file is exactly `web\img\<name>`; no file read happens for a refused path (Mock on the reader, `-Times 0`) | - |
| T47-23 | W2 | I | GET `/anything-else`, `/stats/`, `/index.html` | 404 with a plain body (the spec's one intended change from v0.6.0, where every unknown path returned the page) | TH |
| T47-36 | W3, SEC2 | I X | `POST`, `PUT`, `DELETE`, `HEAD`, `OPTIONS` on `/`, `/stats`, `/app.js`, `/img/<good>.png`; `OPTIONS /maintenance` with `Access-Control-Request-Method: POST` | 405 each (`OPTIONS /maintenance` included); no response ever carries an `Access-Control-*` header (checked on every response in the whole suite by a shared `AfterEach` in `Server.Tests.ps1`) | TH |
| T47-37 | W4 | I | Temp web root with `app.js` missing, and with `style.css` locked for reading | 500 with a plain message; one error-log line naming the file; the next request still works | TH |
| T47-38 | W5, SEC2 | U X | `Test-HostAllowed` with the allow list built from a fake machine identity (name, full DNS name, two IPv4, one IPv6): each of those with the port; `localhost`, `127.0.0.1`, `[::1]` with the port; the same names with another port or no port; `evil.example:<port>`; an IP of another machine; upper-case name; a trailing dot; an empty `Host` | Allowed / allowed / refused / refused / refused / allowed (case-insensitive) / refused (pinned; OQ4) / refused | - |
| T47-39 | W5, DEP1 | I X | GET `/stats`, `/` and `/app.js` with `Host: evil.example:<port>` (DNS rebinding) | 421 with an empty body and no other headers beyond the minimum; a normal `Host` still gets 200 | TH |
| T47-40 | F9 | K | Test build whose files all carry the downloaded-from-the-internet mark (a `Zone.Identifier` stream with `ZoneId=3`), started the way `Start SRRVRR.bat` starts it (`-ExecutionPolicy Bypass`) | Starts and serves; every module loads in every runspace (no security prompt or error in the log) | NTB, TH |
| T47-24 | Q2 | S | PSScriptAnalyzer with `tools\PSScriptAnalyzerSettings.psd1` | No errors; warnings listed | PSSA |
| T47-25 | Q2 | S | `.github\workflows\checks.yml` as text | Jobs `static`, `analyze`, `test`, `measure`; `shell: powershell` and no `pwsh`; `permissions: contents: read`; artifacts uploaded with `if: always()`; actions pinned to SHAs | - |
| T47-26 | B9 | U | Percentile, budget comparison, process-by-folder lookup in `SRRVRR.Tools.psm1` | p50/p95 of known lists correct; over / equal / under budget classified; of two fake processes in two folders, only the one in `-Folder` is picked | - |
| T47-27 | B9 | I | `Measure-SRRVRR.ps1` against the fake stats server | Every budget row present in the table; exit 0 with `-Informational`; makes no request other than GET | FSS |
| T47-28 | B1-B6 | P | Test build on port 8091, 60 s | Within budgets (SRRVRR's own CPU at most 1% of the machine; `/stats` p95 30 ms; page 150 ms; start 20 s); `tickMs` median recorded in `tools\budgets.psd1` as `TickMsBaseline`, which later PRs must stay within 10% or 5 ms of; table in the PR | NTB, MS |
| T47-29 | ST7 | U | Configs for every existing rule | `ValheimPort` 0 / 1 / 65534 / 65535; `FirewallScope` values; Allowlist / Blocklist without addresses; private blocks and their edges (172.15.x, 172.32.x rejected, 172.16.0.0/12 accepted, 10.0.0.0/7 rejected, fe80::/9 rejected, fc00::/7 accepted); public addresses only with Allowlist plus `AllowPublicAddresses`, single IPs only, `0.0.0.0` and broadcast rejected; retired keys give a note; unknown keys a warning; the legacy file name is read when it's the only one | FX config |
| T47-30 | F2 | U | Config `Port = 8099`, `-Port 8091` | 8091 used | FX config |
| T47-31 | F1 | J | `bits`, `niceMax`, `since`, `size`, `speed`, `plexRes`, `plexDevice` with table cases | Same outputs as the v0.6.0 functions for the same inputs (golden values captured once) | tests\js |
| T47-32 | DEP4, Q2 | S | Every `Add-Type -TypeDefinition` block in `SRRVRR.ps1` and the modules, compiled by `Test-Parse.ps1` in a child Windows PowerShell 5.1; plus a deliberately bad block (C# 6 string interpolation) in a temp file | All real blocks compile (C# 5 compiler); the bad one is reported with its file and line; `ProcessNetTrace.Drain()` returns an empty dictionary | TH (child process) |
| T47-33 | Q1 | S | This plan's section 7 table and the test files | Every test id in the table exists as an `It` prefix or a UAT checklist step; no `It` without an id | Traceability.Tests.ps1 |
| T47-34 | Q4 | S | `CHANGELOG.md`, `README.md` on the PR branch | An `[Unreleased]` entry exists; README mentions `modules\` and `web\` (advisory) | - |
| T47-35 | B8, Q3, W2 | A | `docs\uat\47-foundation.md` | The page on the test build looks and behaves like the live one side by side: graphs, tiles, drives, Processes table, Valheim and Plex banners (still page-side in #47), sound toggle; `Invoke-UatChecks.ps1 -Story 47` all pass | UC |

### 6.2 #48 Running safely

Events raised here (the fallback, a share appearing, the data drive missing, a worker stopping) go to the status
line and the crash log in #48; their event-log side is tested in #50 (T50-13, T50-14).

**Share check and data folder**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-01 | P3, SEC6 | U X | A share whose folder equals the data folder | Refuse (`SrrRefusalException`, exit 3) naming the data folder | FSL |
| T48-02 | P3, SEC6 | U X | A share on a folder above the data folder (parent, and grandparent) | Refuse | FSL |
| T48-03 | P3, SEC6 | U X | A share on a folder below the data folder (`state\`, `logs\`, and an unrelated subfolder two levels down) | Refuse in each case | FSL |
| T48-04 | P3 | U X | Share `<root>\Log` with data folder `<root>\Logs`; share `<root>\Data` with `<root>\DataX`; share `<root>\Logs` with `<root>\logs\` | No match, no match, match (whole folder names, case-insensitive, trailing separator ignored) | FSL |
| T48-05 | P3 | I X | Data folder reached through a junction whose target is under a shared folder; data folder that is itself a junction to a shared folder; share path written with `..` and `/` | Refuse each time (both sides resolved with junctions followed before comparing) | FSL, TH (junction) |
| T48-06 | P3 | U X | Shares with the 0x80000000 type bit (`ADMIN$`, `IPC$`, a drive-root share) covering the data folder; a user-made hidden share `Data$` without the bit | Special shares ignored (start allowed); the hidden user share counts (refuse) | FSL |
| T48-07 | P3, ST1 | U X | Data folder on a mapped network drive (fake drive type 4); SRRVRR's own folder on a mapped drive while it's the fallback; own folder on a UNC path | Refuse with exit 3 in each case (a UNC `DataPath` setting itself is a settings error, T48-24) | Mock |
| T48-08 | P3 | U X | Share list read throws; elevated, then unelevated | Elevated: refuse (exit 3) with a plain message. Unelevated: a warning on the console and in the log, start goes on | Mock |
| T48-09 | P3, X3 | E X | Runner: a real share (`New-SmbShare`) above a test build's `DataPath`; then one below it | Exit 3 both times; one plain console line; "stopped: refused ... (exit 3)" as the last line in the own folder's `logs\`; shares removed in `AfterAll` | NTB |
| T48-10 | P3, P10 | U | The share check schedule: at start on `DataPath` and on the fallback folder; daily in the slow sampler with a share added between two checks (fake clock + 24 h) | Start checks both folders; the daily check after the share appears reports it once (flag, status line, log) and doesn't stop SRRVRR | FSL, CLK |
| T48-11 | P1 | U | `DataPath = ''` | `state\` and `logs\` created under SRRVRR's own folder | TH |
| T48-12 | P2, P6 | U | `DataPath` doesn't exist at start | Falls back to the own folder with reason `missing`; status line says where data goes now; the `DataPath` folder is **not** created (`Test-Path` still false afterwards) | TH |
| T48-13 | P2 | U | `DataPath` read-only at start (deny-write rule for the current user) | Falls back; reason `read-only`; `DataPath` left untouched | TH (read-only folder) |
| T48-14 | P2 | I | Start on a writable `DataPath`; make it read-only; write twice; make it writable again; write | First failed write switches to the fallback and is written there; one fallback notice; every later write (including after it's writable again) goes to the fallback; no day's log exists in both places after the switch | TH (read-only folder) |
| T48-72 | P2 | U | Review Focus 2: the data drive fills up (`IOException`, disk full) on a write | The same fallback and flag as a read-only folder, and the write lands in the fallback folder | TH |
| T48-73 | D6 | I | A thread writes to the shared state as fast as it can while `/stats` copies it, for 3 s | Every copy succeeds (found live after the #48 deploy: "Collection was modified") | TH |
| T48-15 | P7, X3 | U X | `Lock-TestDataPath` holds `state\srrvrr.lock`; resolve the data folder | Refuse (exit 3) with a message naming the folder | TH |
| T48-16 | P7 | U | Lock file left on disk by a crashed copy (exists, not held); a copy that stops cleanly | Start succeeds and takes the lock; after a clean stop the lock is released (the file opens exclusively) | TH |
| T48-17 | P7, X3 | K X | Test build B configured with the same `DataPath` as running test build A (stand-in for "pointed at the live data folder") | B exits 3 naming the folder; A keeps running and its history and logs are unchanged. Second case: A's data folder also made read-only for B (as an elevated live copy would): B still exits 3, not a fallback (OQ10) | NTB, TH |
| T48-18 | P8, SEC3 | U X | `Get-DataFolderAclPlan` (pure) from an ACL that grants Users write, Everyone read, the owner's account full control, inheritance on | Write removed for everyone but SYSTEM and Administrators; read access left as it was (the owner keeps read); inheritance off; SYSTEM and Administrators full control | - |
| T48-19 | P8 | E X | Runner, elevated: apply the plan to a temp `DataPath`; then a case where `Set-DataFolderAcl` throws (Mock) | ACL read back matches the plan on `state\` and `logs\`; on failure the reason is logged and start refuses with exit 3 | TH, Mock |
| T48-20 | P8 | U | Unelevated start | Permissions step skipped; console says so; `Set-DataFolderAcl` called 0 times | Mock |
| T48-21 | C1 | K | Test build started and stopped | Today's `srrvrr-*.log` holds the settings source, each startup step label in order, a "serving" line with the URL, then "stopped: requested (exit 0)" | NTB |

**Settings and exit codes**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-22 | ST2 | U | `LogRetentionDays` 6, 7, 31, 366, 367, 31.5, `'31'`, `$null` | 7, 31, 366 accepted; the rest: one plain message naming the setting and its range, as `SrrSettingsException`; default 31 | FX config |
| T48-23 | ST3, ST4 | U | `MaintenanceMaxHours` 0.99, 1, 24, 24.01; `MaintenanceHours` 0.24, 0.25, equal to the maximum, the maximum + 0.01, with the maximum both default and set in the same file | Boundaries as the spec's table; defaults 2 and 8 | FX config |
| T48-24 | ST1 | U | `DataPath` relative (`data`), drive-relative (`X:data`), UNC, `\\?\` form, no drive letter (`\data`), a number; a full local path that exists; one that doesn't; one that's read-only | Relative, drive-relative, UNC, `\\?\`, no letter, non-string: settings error. The three full local paths: accepted (missing and read-only fall back at start, never a settings error) | FX config |
| T48-25 | ST5, X2 | K | Test build with each invalid config, a config that doesn't parse, and an old invalid one (`FirewallScope = 'Open'`) | Exit 2 (the old one was 1 before); one plain console line, no PowerShell error block; a "settings error" line in the own folder's `logs\`; last line "stopped: settings error (exit 2)" | NTB, FX config |
| T48-26 | ST6 | S | `SRRVRR.config.example.psd1` parsed, and `Get-SrrDefaultSettings` | Each new setting present, commented, with the same default as the code; `$retired` unchanged | - |
| T48-27 | X1-X5 | U | `Get-SrrExitCode` with: `SrrSettingsException`; `SrrRefusalException`; either one wrapped in a `RuntimeException`, a `MethodInvocationException` or an `ErrorRecord` from a nested call; a plain exception; `$null` | 2; 3; the inner type's code; 1; 1 | TH (C# classes) |
| T48-28 | C4 | U | `Format-StopLine` for requested, Ctrl+C, settings error, refusal, crash | `stopped: requested (exit 0)`, `stopped: Ctrl+C (exit 0)`, `stopped: settings error (exit 2)`, `stopped: refused: <why> (exit 3)`, `stopped: crash: <type> (exit 1)` | - |

**Network tracer and log lines**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-29 | C3 | I | `ProcessNetTrace` source from `SRRVRR.ps1` compiled in an unelevated child process; `Start()` | Returns false; last error text "needs administrator" with its type; error count 0; alive flag false; `Drain()` empty | TH (child process) |
| T48-30 | C3 | E | Same, elevated on the runner; a download; `Drain()`; `Stop()` | `Start()` true; alive flag true; bytes counted for the child's process id; after `Stop()` the alive flag goes false and no `SRRVRRNet` session remains | TH |
| T48-31 | C3 | U | `Get-TracerLogEntry` with: no error; count 0 to 1; same count again; count 1 to 4; alive flag true to false; false again | Nothing; one entry with text and type; nothing; one entry noting 3 more; one entry "network tracer thread stopped"; nothing | - |
| T48-32 | C1 | U | `Format-LogLine` with a fixed time, level, source and a message containing a newline | Matches `^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}[+-]\d\d:\d\d (INFO|WARN|ERROR|FLAG) [a-z-]+: .+$`; the newline escaped so the entry stays one line (format pinned; OQ6) | CLK |

**Stop signal**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-33 | S2, S3, SEC5 | U X | `New-StopEventSecurity -Elevated` and `-Elevated:$false` (pure) | Elevated: exactly SYSTEM (S-1-5-18) and Administrators (S-1-5-32-544), allowed to signal and change; no Everyone, Users or Authenticated Users. Unelevated: only the current user's SID. Inheritance off in both | - |
| T48-34 | S2, SEC5 | E X | Runner, elevated: `New-StopEvent` for a temp folder | `Global\SRRVRR-stop-<hash>` exists; owner and access rules read back as T48-33 | TH |
| T48-35 | S6, SEC5 | U X | `Test-StopEventTrusted` over owner and rule combinations: owner SYSTEM or Administrators with no one else allowed to signal; the same plus an Everyone signal rule; owner another user; unelevated, owner the current user, no one else; unelevated with an extra Users rule | Trusted; refused; refused; trusted; refused. A refusal is `SrrRefusalException` (exit 3) and logs the owner it found | - |
| T48-36 | S6, X3 | K X | `New-SquattedStopEvent` creates the test build's `Local\` name first with an Everyone rule; start the copy | Exit 3; the log says the stop event name is taken and by whom; after the squatter's handle closes, the copy starts normally | NTB, TH |
| T48-37 | S1 | U | `ConvertTo-StopPath` and `Get-StopEventName` with: one folder in different case; with and without a trailing `\`; through a mapped drive letter (fake mapping to a UNC path) and through that UNC path; an 8.3 short name and its long name (skipped when the test volume has no short names) | Equal names for each pair; the normalized path is upper case, long names, no trailing `\`, UNC for mapped drives; the name is `SRRVRR-stop-` plus the first 16 hex characters of the SHA-256 of that path (checked against a precomputed value for a fixed path); two different folders give different names | Mock |
| T48-38 | S5, S7, S8 | U | `Invoke-StopCommand` with mocked openers: `Global\` name exists and opens; only `Local\` exists; neither; `Global\` gives access denied | Opens with signal rights only (asserted on the mock); tries `Global\` first, then `Local\`; writes `state\stop-requested` (time and who asked) before signalling; "not running" when neither exists; on access denied relaunches itself elevated once (`Start-Process -Verb RunAs` mocked) | Mock, TH |
| T48-39 | S11, S12, T1 | U X | `Select-SRRVRRProcess -Folder` over the command line fixtures | Picks only processes whose `-File` argument resolves (by T48-37's rules, plus quotes, spaces, and a relative path against the process's working folder) to this folder's `SRRVRR.ps1`; never the caller's own id; never a `-Stop` process; an `SRRVRR.ps1` in another folder and a legacy `SRRVRR - test.ps1` in the same folder are not picked | FX cmdlines |
| T48-40 | S5, S11 | U | `Invoke-StopCommand` where the signal is sent but the copy doesn't exit within the timeout (2 s in the test) | After the timeout, `Stop-Process` is called only for the processes T48-39 picks; the result says it was forced | Mock |
| T48-41 | S1, S3 | I | Unelevated: a runspace waits on the folder's stop event; `Send-StopSignal` from another runspace; then from a different folder | Wakes within 1 s; the other folder's signal doesn't wake it | TH |
| T48-42 | S9 | U | Startup step helper with `Test-StopSignal` mocked to return true at step 3 of 9 | Steps 4 to 9 don't run; the stop path runs; "stopped: requested", exit 0 | Mock |
| T48-43 | S4 | U | `Invoke-GracefulStop` with fakes for the history and Maintenance savers (no-ops until #49 and #50), the log and the listener | Calls the savers, writes "stopped: requested (exit 0)", closes the listener, returns 0; a saver that throws is logged and the stop still returns 0 | Mock |

**Firewall and listener**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-44 | SEC1, T4 | U | `Get-FirewallRulePlan -Copy live` for LocalSubnet, Allowlist, Blocklist | One `SRRVRR` allow rule (LocalSubnet or the addresses); Blocklist adds `SRRVRR (blocked)`; TCP inbound on the port; both in the live copy's rule group | - |
| T48-45 | T2, T4, T5 | U X | `-Copy test` (all scopes) and `-Copy live` removal lists | Test: `SRRVRR (test)` and `SRRVRR (test, blocked)` in the test group; it removes only rules in its own group, never the old `System Monitor` rules. Live: removes rules in the live group plus the old `System Monitor` rules | - |
| T48-46 | T3, T6 | U | Unelevated, both copies | Plan is "no rule" (`Sync-FirewallRule` called 0 times); listener prefix `http://localhost:<port>/` only; status line says only this machine can open the page | Mock |
| T48-47 | T2, T4 | E X | Runner: live rule `SRRVRR` (port A, live group) and a legacy `System Monitor` rule exist; run the test copy's sync on port B | `SRRVRR (test)` exists on port B in the test group; the `SRRVRR` and `System Monitor` rules are unchanged; everything removed in `AfterAll` | - |
| T48-48 | SEC1, T5 | E | Runner: live sync twice with Blocklist, with a legacy `System Monitor` rule present | One `SRRVRR` and one `SRRVRR (blocked)` after the second run; the legacy rule removed; remote addresses LocalSubnet or the listed private addresses | - |

**Test build tool**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-49 | T1 | U X | `New-TestBuild.ps1` with a destination inside `-LiveFolder`; a non-empty destination; `-Force` on a folder without `TESTBUILD.txt`; a destination whose files would pass 259 characters; `-DataPath` equal to or inside `-LiveFolder` | Refuses each, writes nothing | TH |
| T48-50 | T1, T7 | I | `New-TestBuild.ps1 -Ref HEAD` into a temp folder, with and without `-DataPath` | Only runtime files (as T47-05) plus the test config, the test marker and `TESTBUILD.txt`; the config's `DataPath` is the given folder or empty; nothing read from any live folder | TH |

**Smoke on a test build** (each starts its own copy unelevated on a free port)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-51 | T1, T3, T6, B5 | K | Start the copy from its own folder | `/stats` ready within 20 s (time logged); listening on `localhost` only (a request to the machine's own IPv4 address isn't answered); no `SRRVRR (test)` rule exists (read-only check) | NTB, TH |
| T48-52 | S4, S5, S8, X1, C4 | K | Run the copy's own `Stop SRRVRR.bat` (via `cmd /c`) | `state\stop-requested` written; the copy exits 0 within 10 s; last log line "stopped: requested (exit 0)"; the stopper exits 0 | NTB, TH |
| T48-53 | S1, S12, T1 | K X | Copies A and B in two folders; `-Stop` from A | A exits 0; B still answers `/stats`; B's folder has no `stop-requested`; then B stopped the same way | NTB, TH |
| T48-54 | S9 | K | Send the stop signal 3 s after starting the copy (during startup) | Exits 0 at the next step; "stopped: requested (exit 0)"; no crash line | NTB, TH |
| T48-55 | X4, C2 | K | Copy with `modules\Events.psm1` removed | Crash exit (not 0, 2 or 3; the `trap` gives 1); the log names the missing module file and the exception | NTB |
| T48-56 | C2, C4, X4 | K | Port taken first by an `HttpListener` on `http://localhost:<port>/` in the test process; start the copy on that port | Exit 1; one plain console line; the log holds the exception's type, message, script line number and stack, then "stopped: crash: ... (exit 1)" | NTB, TH |
| T48-57 | S10, X1 | K | Copy started in its own console, then Ctrl+C sent (`GenerateConsoleCtrlEvent` from a helper attached to that console) | Exit 0; last line "stopped: Ctrl+C (exit 0)"; history and Maintenance saved (once #49 and #50 exist) | NTB, TH |
| T48-58 | C4, X4 | K | `Stop-Process -Force` on a running copy | Exit code not 0, 2 or 3; no "stopped:" line for that run; no `stop-requested` marker | NTB |

**Crash log, worker watcher, cap**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-59 | C2 | U | `Format-SrrException` with a nested exception from a script | Type, message, script name and line, `ScriptStackTrace`, and each inner exception's type and message | - |
| T48-60 | C5 | U | Same error 5 times in 59 s, then once at 60 s; two different errors interleaved; a stop with a pending repeat count | One line, then one line "(repeated 4 times)"; the two errors throttle separately; the pending count is written on stop | CLK |
| T48-61 | C6 | U X | Crash log with `-CapBytes 2048`: write past the cap; more INFO and ERROR lines; a FLAG line and the stopped line; clock past local midnight; write | Lines until the cap, then exactly one "daily size cap reached" line; later INFO/ERROR dropped; the FLAG line and the stopped line still written; the next day's file is written again; the cap counts bytes (a multi-byte message); the default is 20 MB | CLK, TH |
| T48-62 | C8 | U | `Test-WorkerHealth` with fake workers: Running; Failed with a reason and errors; Completed | Nothing; a log line with the reason and the worker's errors, the status line set, and the decision "exit with a crash code"; the same for Completed ("worker ended") | - |
| T48-63 | C8 | I | A real runspace whose loop function throws a terminating error after 2 ticks, watched by the main loop's watcher (checked once a second) | Within 2 s the watcher logs the failure and returns a crash exit code | TH |
| T48-64 | C1 | I | `Invoke-FastTick` with a reader that throws every time, 3 ticks; clock + 61 s; one more | Status line shows the error; one log line, then one with the repeat count (through the queue, drained by `Invoke-QueueDrain`) | FCR, CLK, TH |

**Drives card**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-65 | P4 | U | `Select-DrivesToShow` with fixed drives, a removable drive holding `DataPath`, another removable drive, a data drive under 1 GB, `DataPath` on a folder mount point | Fixed drives of 1 GB or more as today; the removable data drive shown; the other removable not; the small data drive shown; the mount point's volume (from `Win32_Volume`) is the one marked | FX drives |
| T48-66 | P4 | U | Data drive health `Unknown`; data drive already fixed; data drive missing; on the fallback | Shown as "Unknown"; listed once; stays on the card as missing; while on the fallback, the fallback's drive is the one watched | FX drives |
| T48-71 | P4 | U | Review Focus 1: on the fallback, the configured data drive comes back | Both the configured drive and the fallback's are watched; the configured drive shows present again, not missing | - |

**Launcher contract, README text, performance and UAT**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T48-67 | DEP3 | I | `tests\fakes\FakeLauncher.ps1` with stub scripts exiting 0, 2, 3, then 1 four times (fake clock); a stub that exits 1 within 60 s of a `stop-requested` marker; one 61 s after | No restart on 0, 2, 3; restarts on 1 up to 3 times in 10 minutes, then stops and logs it; the marker case is treated as requested (no restart, marker deleted); the 61 s case is a crash | CLK |
| T48-68 | DEP2 | S | `README.md` | The `-Stop` text says it stops only its own folder's copy; the test-copy text says to use the test folder's `Stop SRRVRR.bat`; closing the console window is a hard stop that can lose up to 5 minutes of history and the last log line | - |
| T48-69 | B1-B7 | P | Test build, 60 s; disk writes from the logs only | Within budgets; numbers in the PR | NTB, MS |
| T48-70 | B8, P2, P3, P4, P7, P8, S5, S6, T1-T3 | A | `docs\uat\48-running-safely.md` (the live data folder step also checks OQ10) | Force an error (port taken): in the log. Make the test data folder read-only (or remove a spare removable drive holding it): falls back, flag on the status line. The test folder's `Stop SRRVRR.bat` stops only the test copy, exit 0. Create the stop event's name first as an ordinary user: exit 3. Share a throwaway folder below the test data folder (owner, elevated): exit 3. Point a test build at the live data folder while the live copy runs: exit 3, live copy unaffected. The data drive on the drives card. An elevated test copy creates only the test rules, in their own group (owner checks in the firewall console) | UC |

### 6.3 #49 History

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T49-01 | H1 | U | Ring of 5 slots; append 7 readings | Copy holds the last 5, oldest first; the newest reading's time is the 7th's; default size is 900; the default lines are cpu, mem, gpu, rx, tx | CLK |
| T49-02 | H1 | U | Appends at t, t+1 s, then t+4 s (two ticks missed), then two in the same second | The missed seconds are `NaN` in the ring and `null` in JSON; two in one second: the later one wins, nothing shifts | CLK |
| T49-03 | H1 | I | Two runspaces: one appends 10,000 readings, the other takes copies in a loop | No exception; every copy is 900 long and in time order (the lock covers append and copy) | TH |
| T49-04 | H2 | U | Append a string, `$null`, a hashtable, `[double]::PositiveInfinity` | Stored as missing (`null` in JSON); only numbers ever reach the ring | - |
| T49-05 | H3 | U | `Register-HistoryLine 'test-line'`; register it again; append to an unregistered name | Saved, loaded and served like the built-in lines; the second register is a no-op; the unregistered append throws a clear error (caught by the sampler's try) | - |
| T49-06 | H1, D3 | U | `ConvertTo-HistoryJson` (the hand-built `StringBuilder` writer) for full rings with `NaN`, negative zero, very small and very large values | Parses with `ConvertFrom-Json`; numbers round-trip to 3 significant decimals (pinned); `NaN` written as `null`; invariant culture (`.` decimal point even under a culture that uses `,`: run with `de-DE` set for the thread) | - |
| T49-07 | H1, B3 | U | Same writer, 5 lines x 900 values, timed 20 times | Median under 20 ms on the CI runner (informational), and much faster than `ConvertTo-Json` on the same data (both printed); output under 150 KB | - |
| T49-08 | H4 | U | `Save-History` to `TestDrive:\state` with no existing file; then with one | Writes `history.json.tmp`, then moves it (first time) or `[IO.File]::Replace`s it (later); no `.tmp` left; content has `version: 1`, `newestMs`, `stepMs: 1000` and the arrays | TH |
| T49-09 | H4 | U X | A partial `history.json.tmp` left next to a good `history.json` (a crash mid-write) | Load uses `history.json`; the next save overwrites the `.tmp` and succeeds | TH, FX history |
| T49-10 | H8 | U | Save into a read-only `state\`; save while `history.json` is locked by another handle | Returns a failure result, doesn't throw; status line text set; one error-log line through the queue; the next save is tried again on schedule | TH, Mock |
| T49-11 | H6 | U | `good.json` with `newestMs` 5 minutes before now; `edge.json` at 14 min 59 s; `stale.json` at 15 min 1 s | First two loaded; the gap from `newestMs` to now is missing values at the end of each ring (300 and 899 of them); the stale one is ignored (history starts empty) and left as it is, not renamed | FX history, CLK |
| T49-12 | H6 | U | `newestMs` in the future (clock stepped back) by 1 minute and by 1 hour | Pinned: treated as unusable and ignored, not renamed (OQ7) | FX history, CLK |
| T49-13 | H7 | U X | `damaged.json`; `wrong-types.json`; an existing older `history.json.bad` | Renamed to `history.json.bad` (the older `.bad` replaced); history starts empty; one error-log line; no crash | FX history |
| T49-14 | H5, H7, Q6 | U | `unknown-version.json` (`version: 99`) | Renamed to `.bad`, history starts empty, no crash; the next save writes a version 1 file (this is also the rollback case: an older SRRVRR meeting a newer file) | FX history |
| T49-15 | H7, P9 | U X | Generated file of 2 MB + 1 byte; one of exactly 2 MB that's valid | The first renamed `.bad` without being read past 2 MB (the reader is mocked to count bytes read); the second loaded | TH |
| T49-16 | H1 | U | File with an extra unknown line and a missing registered line; lines of the wrong length | The unknown line dropped; the missing line starts empty; wrong-length arrays: the newest values kept, aligned to `newestMs` (pinned) | FX history |
| T49-17 | H4 | U | `Test-HistorySaveDue` on a fake clock over 16 minutes; `Invoke-GracefulStop` with a real history saver | Due at 5, 10 and 15 minutes; the stop path writes the file | CLK, TH |
| T49-18 | H1, F8 | I | `Invoke-FastTick` with the fake reader, 3 ticks | Each tick appends cpu, mem (percent of total, pinned), gpu, rx and tx to the rings; the save itself runs in the slow sampler (`Invoke-SlowTick` calls `Save-History`; the fast tick never does) | FCR, TH |
| T49-19 | D3 | I | GET `/history` from the test server with full rings | 200, JSON with `version`, `newestMs`, `stepMs` and every registered line at 900 entries; `Content-Type: application/json; charset=utf-8`; `Cache-Control: no-store`; under 150 KB | TH |
| T49-20 | D3, B10 | I | GET `/history` 50 times | p95 under 50 ms (the reader takes a copy under the lock and serializes the copy) | TH |
| T49-21 | W3, W5, SEC2 | I X | `POST /history`; GET with a bad `Host` | 405; 421 | TH |
| T49-22 | D6, DEP1 | I | `/stats` shape after #49 | Still contains every v0.6.0 path (T47-17 re-run; it's in every PR's suite) | FX stats |
| T49-23 | H4, H6 | K | Test build runs 2 minutes; `-Stop`; wait 30 s; start again | `history.json` exists after the stop; after the restart `/history` holds the earlier readings, then about 30 s of `null`, then new readings | NTB, TH |
| T49-24 | H7 | K | Overwrite the test build's `history.json` with damaged data while it's stopped; start | `history.json.bad` exists; the copy serves; one error-log line | NTB |
| T49-25 | H2, SEC3 | I X | Fast and slow ticks with canary process and player names in the fixtures; save | `Assert-NoCanary` over `state\` finds nothing; `history.json` holds only the format fields, line names and numbers (checked with a regex over the file) | FPS, TH |
| T49-26 | D3 | J | `fillFromHistory(json)` | Fills the page's buffers; `null`s stay as gaps; on a reconnect (a failed poll, then a good one) the page asks for `/history` again (`shouldRefetchHistory`) | tests\js |
| T49-27 | G1 | J | `rangeFromStorage` with nothing stored, `'60'`, `'900'`, `'abc'`, and storage that throws | `'live'`, `'live'`, `'15m'`, `'live'`, `'live'`; the old `'60'` and `'900'` carry over (#101 changed the values; `'1h'`, `'6h'` and `'24h'` read back as themselves, T101-01); choosing a range writes it to storage | tests\js |
| T49-28 | G1, H6 | J | `visibleSlice(buffer, range)` and `toSegments(values)` | 60 s shows the last 60 values; 15 min shows 900; missing values split the line into segments (a gap, not a drop to zero) | tests\js |
| T49-29 | B1-B7, B10 | P | Test build, 60 s, with `/history` requested every 2 s by a second thread | Within budgets; `/stats` p95 still 30 ms while `/history` is requested; disk writes about 29 MB a day scaled | NTB, MS |
| T49-30 | B8, H4, H6, H7, G1 | A | `docs\uat\49-history.md` | Two browsers on the server (or two PCs with an elevated test copy, OQ3) refresh: the graphs start full. Restart: history comes back with a gap. Damage the state file: it's renamed `.bad`. The 15-minute button, remembered per browser | UC |

### 6.4 #50 Events, logs, Maintenance and the Flagged list

**Ids, the queue and the store**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-01 | E3 | U | `New-EventId` on a fake clock: two events in the same millisecond; ten in a row with the clock frozen; the clock stepped back 1 hour; a restart seeded with the last id from today's log that's ahead of the clock | Strictly increasing every time: the id is the larger of now in ms and last id + 1; after the step back, ids keep counting from the last one | CLK |
| T50-02 | E2 | U | `New-SrrEvent` with each severity, a bad severity, missing key | Fields id, time, type, severity (`info`, `warn`, `flag`), key, data, `maintenance`; a bad severity or a missing key throws | CLK |
| T50-03 | E4 | U | Same key at 0, 5, 9:59 and 10:00 minutes; two keys interleaved | Kept at 0 and 10:00 (pinned: measured from the last kept one), the others suppressed (not stored, not logged); keys independent | CLK |
| T50-04 | E5, E10 | U | 205 events through `Invoke-QueueDrain`; hold a reference to the published array, then drain one more | 200 kept, the oldest 5 gone; the held array is unchanged (a new array is published each drain, never changed in place) | CLK |
| T50-05 | E9, E10 | I | Three runspaces add 300 events each to the shared queue while the main runspace drains and serializes the published array with `ConvertTo-Json` in a loop | No "collection was modified" or other exception; 900 events logged (capacity raised for the test), ids unique and increasing in file order; each daily file has one writer (no interleaved partial lines) | TH |
| T50-06 | E9 | S | Module and script ASTs | Only `Invoke-QueueDrain` (and the writers it calls) opens log files for writing; samplers and `Web.psm1` call `Add-SrrQueueItem` only | TH (AST) |

**Detection: the starting set of events**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-07 | E7a, E8 | U | Valheim activity 1 player, then 2 with names (canaries); then 1 | `player-join` and `player-leave`, info, banner yes, logged no; names in the in-memory data only | FX activity |
| T50-08 | E7a | U | Plex items: none; one new key; the same key paused and resumed; first observation already with a stream | One `plex-stream` info event for the new key; nothing for pause / resume; nothing on the first observation (no replay) | FX activity |
| T50-09 | E7b | U | Processes rows: Valheim online to offline to online; the same for Plex | warn events for offline and back, banner yes, logged yes | FX activity |
| T50-10 | E7b | U | Valheim query answering, then error, then answering; Plex "didn't answer" | warn "status query stopped answering" logged; recovery logged as "back" (pinned) | FX activity |
| T50-11 | E7c | U | `restartPending` false to true, true to true | One info event, banner no, logged yes; nothing for true to true | - |
| T50-12 | E7d | U | Drive health Healthy to Warning; Unknown to Unknown; a new drive appearing; the data drive going missing | flag event, banner, logged for the change and for the data drive missing; nothing for Unknown to Unknown or a new drive (pinned) | FX drives |
| T50-13 | E7e | U | Fallback result from #48; the daily share check finding a new share | flag events "data folder fell back" and "share appeared on the data folder", banner and logged | FSL |
| T50-14 | E7f, E7g | U | History save failure result; a sampler error; a worker stopped | warn "history save failed" with banner; warn sampler error and "background worker stopped" with no banner (status line), all logged | - |
| T50-15 | E7h | U | Maintenance on and off; started; stopped with each reason | info, no banner, logged, with the reason | - |
| T50-16 | E7 | U | Data-driven: the spec's table (event, severity, banner, logged) copied into the test | Every event type the module defines appears in the table and matches it; no type is missing from the module | - |
| T50-17 | E1 | I | Test server with fake samplers moving through the activity fixtures and no client connected | Events appear in today's `events-*.jsonl` without any request | FX activity, TH |

**Event log, index, cleanup and cap**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-18 | L1 | U | Write events either side of local midnight (fake clock), including across a daylight-saving change | Files `events-YYYY-MM-DD.jsonl` by local date; one JSON object per line; UTF-8 without a BOM; `Read-JsonLines` reads every line back | CLK, TH |
| T50-19 | E8, SEC3 | U X | Join, leave and stream events whose in-memory data holds canary player, user, device and title names | Logged lines hold counts only; `Assert-NoCanary` over `logs\` finds nothing | FX activity, TH |
| T50-20 | D4, D7 | U | `Initialize-EventIndex` from `events-good.jsonl` plus `events-bad-lines.jsonl` over three days; then new events written | Index holds every good logged event; bad and cut-off lines skipped and counted in one log line; new events are appended to the index as they're written | FX events |
| T50-21 | D7 | U | `Get-IndexedEvents -Days 31` with the file reader mocked | Answered from memory; the file reader is called 0 times per request | Mock |
| T50-22 | L2, C7 | U X | `Remove-OldLogs` over the `names.txt` set with `LogRetentionDays 31` (fake clock) | Deletes only regular files directly in the active `logs\` whose names match `^(events|srrvrr)-\d{4}-\d{2}-\d{2}\.(jsonl|log)$` and whose name date is older than retention; keeps look-alikes, other files, subfolders, and a junction and a symbolic link with matching old names (their targets untouched); age from the name, not the file time (a matching file with a new modified time and an old name is deleted) | CLK, FX logs, TH (junction) |
| T50-23 | L2 | U X | `LogRetentionDays 7` with files for the last 10 days; then the 7-day floor with retention 7 at its edge | The newest 7 days of files are never deleted; boundary pinned (the file dated exactly retention days ago is deleted; OQ5) | CLK |
| T50-24 | L2 | U X | Clock earlier than the newest file's date; clock more than `LogRetentionDays` past the newest file's date | Cleanup skipped in both cases with one error-log line; nothing deleted | CLK |
| T50-25 | L2 | U | `Test-CleanupDue` right after startup, 23 h later, 24 h later; a read-only old file | Due, not due, due; the read-only file is logged and skipped, cleanup goes on | CLK |
| T50-26 | C6, L1 | U X | Event log with `-CapBytes 2048`: info and warn events past the cap, then a flag event | One "daily size cap reached" line; info and warn dropped from the file (still in memory and on `/stats`); the flag event still written | CLK |

**Maintenance**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-27 | M2 | U | Turn on at t with `MaintenanceHours 2`; read the state at t + 1:59:59 and t + 2:00:00 | `untilMs` = t + 2 h; on, then off; turning off by expiry logs "maintenance off (expired)" | CLK |
| T50-28 | M3 | U | Events raised while on | Logged and published with `"maintenance": true`; detection unchanged | CLK |
| T50-29 | M5 | U | Save and load `maintenance.json`: on with a future end; `expired.json`; `damaged.json`; `unknown-version.json`; a 4 KB + 1 byte file | On restored with the same `untilMs`; off; off with an error line (pinned: renamed `.bad`, OQ8); off; off without reading past 4 KB | FX maintenance, CLK |
| T50-30 | M11, P9 | U X | `far-future.json` with `untilMs` a year ahead, `MaintenanceMaxHours 8` | Held to now + 8 h | FX maintenance, CLK |
| T50-31 | M9 | U | `POST /maintenance` bodies `{"on":true}`, `{"on":false}`, `{"on":"yes"}`, `{"on":1}`, `{}`, `{"on":true,"hours":24}`, not JSON, empty | First two accepted; the type mismatches, missing field and bad JSON get 400; extra fields ignored (duration always `MaintenanceHours`) | - |
| T50-32 | M6 | U | A change from remote address A with `X-Forwarded-For: B` | Logged with A only (the header is ignored); data has on/off and `untilMs` | - |
| T50-33 | M10 | U X | Changes from one address at 0, 5, 10 s; from a second address at 5 s; 61 changes from one address in a day (10 s apart, fake clock); the day rolls over | 0 s ok, 5 s 429, 10 s ok; the second address ok at 5 s; the 61st gets 429; refused ones are counted in one log line, not logged one by one; the next day is allowed again | CLK |
| T50-34 | D5, M1 | I | Valid POST from client 1; GET `/stats` from client 2 | 200 with `{on, untilMs}`; client 2 sees `maintenance.on` and the same `untilMs` | TH |
| T50-35 | M8 | I | POST with a correct `Origin` from `127.0.0.1` with no other identity | Accepted (any device that can open the page may tick it, by design); logged with its address | TH |

**The request guard and the web limits**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-36 | M7, W6, SEC2 | U X | `Test-MaintenanceRequest` table, `Host` allowed in every case: (a) no `X-SRRVRR`; (b) `X-SRRVRR: 0`, `2`, `yes`; (c) `Content-Type` missing or `text/plain`; (d) `Origin` with an allowed host and port; (e) another host; (f) an allowed host on another port; (g) `https://` with an allowed host; (h) `Origin: null`; (i) no `Origin` but a matching `Referer`; (j) neither; (k) upper-case host; (l) `[::1]`; (m) `application/json; charset=utf-8` | Only (d), (k), (l) and (m) accepted; every other case 403 (no `Referer` fallback: a request with no `Origin` is refused) | - |
| T50-37 | W5, M7 | I X | DNS rebinding: `POST /maintenance` with `Host: evil.example:<port>`, `Origin: http://evil.example:<port>` and the header | 421 before the guard runs; state unchanged | TH |
| T50-38 | W3, SEC2 | I X | `GET`, `PUT`, `DELETE`, `OPTIONS` on `/maintenance`; `POST` on `/stats`, `/history`, `/events`, `/` | 405; no `Access-Control-*` header; Maintenance state and every store unchanged (compared before and after) | TH |
| T50-39 | D1 | I | GET `/stats` with no `since`, with 30 events in memory | `events: []` and `lastEventId` = the newest id; `maintenance` `{on, untilMs}`; every v0.6.0 path plus `tickMs` | TH, FX stats |
| T50-40 | D2 | I | GET `/stats?since=<id>` with 120 events in memory: a recent id (10 newer); an old id (100 newer); the newest id; an unknown id; a future id; `since=abc`; `since=` | 10 events oldest first, no `eventsTruncated`; 50 events (the oldest 50 after the id, pinned), `eventsTruncated: true`; empty; newest 50; newest 50; `abc` and empty treated as unknown (newest 50, pinned) | TH |
| T50-41 | D4 | I | GET `/events?days=n` for 1, 31 (`LogRetentionDays` 31), 32, 0, -1, 1.5, `abc`, missing; with `LogRetentionDays 60`, `days=60` | 200 for 1 and 31 (newest first; 1 returns today's only); 400 for the rest including missing (pinned: missing is 400, OQ9); 200 for 60 when retention is 60 | TH, FX events |
| T50-42 | D4 | I X | Index with 5,000 events over 31 days | `/events?days=31` returns the newest 1,000, newest first | TH |
| T50-43 | B10, B3 | I | `/events?days=31` with 5,000 indexed events, 50 times; `/stats` p95 measured from a second thread meanwhile | `/events` p95 under 50 ms; `/stats` p95 under 30 ms (informational on CI, budget on the owner's machine) | TH |
| T50-44 | D4, SEC3 | I | `/events` after the canary run of T50-19 | No canary word in the response | TH |

**The page**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-45 | E6 | J | First `/stats` response (`events: []`, `lastEventId: 500`) | `since` becomes 500; no banner; the next request is `/stats?since=500` | tests\js |
| T50-46 | E6, N1 | J | Following responses with events 501 to 503 (one banner type, one status-line-only type, one flag), then the same events again, then `eventsTruncated: true` | Banners for the banner types only, once each; `since` moves to the newest id seen; duplicates ignored; a truncated response still advances `since` (pinned: shows a "more events" note) | tests\js |
| T50-47 | M3, M4 | J | `maintenance: {on: true, untilMs}` with new events | No banner, no ding; text "Maintenance until HH:MM" in the browser's own time zone (tested under two time zones by passing the formatter's zone) | tests\js |
| T50-48 | N1 | J | Valheim and Plex event data for the scenarios the old `watchValheim` / `watchPlex` handled (joins with names, n players, leaves, new stream transcoding on the GPU, direct play) | Banner titles and lines equal the v0.6.0 page's output for the same scenarios (golden values captured from the old functions) | tests\js |
| T50-49 | N2 | J | Sound toggle on, off, storage that throws | Same storage key as v0.6.0; per browser; a storage error leaves sound off without breaking the page | tests\js |
| T50-50 | FL1 | J | `/events` responses: 20 events; none; a 400 | Listed newest first with severity and time; "nothing flagged in the last 31 days"; a plain error line | tests\js |
| T50-51 | N1 | S | `web\app.js` text | No page-side comparison of activity left (`lastValheim`, `plexKeys` and their comparisons are gone) | - |

**Smoke, performance and UAT**

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T50-52 | M1, M5 | K | Test build: POST Maintenance on (correct `Host`, `Origin`, header and content type); restart the copy | Still on after the restart, same `untilMs` | NTB, TH |
| T50-53 | E7h, C4 | K | Start and `-Stop` a test build | Today's events log has "started" and "stopped" (reason: requested); the crash log's last line is "stopped: requested (exit 0)" | NTB |
| T50-54 | B1-B7, B10 | P | Test build, 60 s, 200 events in memory, `/events` and `/history` requested by a second thread | Within budgets; `/stats` size grows only by the events it carries (at most 50) | NTB, MS |
| T50-55 | B8, M1-M6, FL1, N1, N2 | A | `docs\uat\50-events.md` | Tick Maintenance in one browser: the other shows it, no banners or dings, events logged with `"maintenance": true`, the log has the address. Valheim / Plex banners come from the server (open a page after an event: no replay). The Flagged list shows the last 31 days. Sound toggle per browser | UC |
| T50-56 | B2 | P | 60-minute soak of the release candidate and of the previous release, same machine, same way (`Measure-SRRVRR.ps1 -SoakMinutes 60`) | Private bytes after 60 minutes within 25 MB of the previous release's; recorded in `tools\budgets.psd1` for the next release | NTB, MS |
| T50-57 | L1, E3 | U | Review Focus 3: a fake clock across a spring-forward and a fall-back change (Central time) | Events in the missing and the repeated hour land in that local date's file; ids strictly increasing throughout | CLK |
| T50-58 | B3, B7 | P | Review Focus 4: 10 clients polling `/stats` every 0.5 s for 60 s | `/stats` p95 within 30 ms; tick median within budget | NTB, MS |
| T50-59 | M5 | U | Review Focus 5: `maintenance.json` with `untilMs` in the past at start | Maintenance off; one "Maintenance ended" (maintenance-off, expired) record with the original end time; the next join is bannered | FX maintenance, CLK |

### 6.5 #51 README: running SRRVRR at boot

README tests are drift tests: they compare what the README says with what the code and the archive actually do,
so the text can't quietly go stale.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T51-01 | X1-X4, DEP3 | S | The exit code table in the README's "running at boot" section, parsed; `Get-SrrExitCode`'s map | Same codes and the same "start it again?" answers; the restart advice says crash codes only, up to 3 times in 10 minutes | - |
| T51-02 | DEP2, DEP3 | S | README's update steps; `git archive HEAD` file list | Says to replace the code folders; every runtime folder and top-level file the archive holds is named (and nothing it doesn't) | - |
| T51-03 | DEP3, S8 | S | README | Describes `-Stop` / `Stop SRRVRR.bat` as the stop for launchers, the 10-second wait, and the `state\stop-requested` marker with its 60-second rule | - |
| T51-04 | DEP3, SEC4 | S | README | Says a hash-checking launcher must cover `modules\`, `web\` and the temperature library's DLLs as well as `SRRVRR.ps1`; that the launcher's release must be installed first; that the files load because of `-ExecutionPolicy Bypass` (the downloaded mark) | - |
| T51-05 | P5, P8 | S | README | Permissions text: elevated SRRVRR restricts writing `state\` and `logs\` to SYSTEM and Administrators; owners keep read | - |
| T51-06 | ST6 | S | README's settings section and `Get-SrrDefaultSettings` | Each new setting named with the same default and range as the code | - |
| T51-07 | Q4 | S X | `tools\Test-NoPrivateInfo.ps1` over `README.md`, `CHANGELOG.md`, `docs\` | Clean: no addresses, share names, drive paths or deny-list words | - |
| T51-08 | Q4 | S | Relative links and anchors in `README.md` and `docs\*.md` | Every link resolves to a file in the repo and every `#anchor` to a heading | - |
| T51-09 | Q4, Q5 | S | `CHANGELOG.md` | `[Unreleased]` has an entry for each of #47 to #51 before the release PR; the release PR moves them under `0.7.0` and the README version matches | - |
| T51-10 | B8, DEP3 | A | `docs\uat\51-readme.md` | The owner follows the README's boot steps on a test build with the boot launcher's test setup: start at boot, a crash restarts it, `-Stop` stops it without a restart, a settings error doesn't loop | UC |

### 6.6 #66 Clock changes and midnight (v0.8.0)

Spec: `docs/specs/2026-11-06-srrvrr-v0.8.0-design.md`, section 4. Every case uses fixed `DateTimeOffset` values
with the offsets of a zone that changes its clock (one hour forward in spring, one back in fall), and a fixed
`TimeZoneInfo` where a function takes one. File: `tests\Clock.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T66-01 | CK1 | U | A daily log written at 00:30, 01:59 and 03:00 local on the spring 23-hour day, and at 23:59 the day before | Two files, the day before's and the change day's; each line in its own day's file | CLK |
| T66-02 | CK1 | U | Lines written through the fall day's repeated hour (01:30 at the summer offset, then 01:10 at the winter offset) | All in the change day's one file, in the order written | CLK |
| T66-03 | CK1 | U | Lines at 23:59:59.999 and 00:00:00.000 local | Two files, one line each | CLK |
| T66-04 | CK3 | U | 40 dated event and crash log files spanning a spring and a fall change; cleanup with `RetentionDays` 31 | Exactly the 31 newest dates kept, by the dates in the names | CLK |
| T66-05 | CK2 | U | Indexed events either side of local midnight two days back, the clock having changed yesterday; `Get-IndexedEvents -Days 2` | The window starts at local midnight of yesterday at yesterday's offset: an event 30 minutes after that midnight is in, one 30 minutes before is out (fails on v0.7.0's code) | CLK |
| T66-06 | CK1 | U | `PathFor` on the 25-hour day, every 15 minutes | One file name for the whole day | CLK |
| T66-07 | CK4 | U | History samples once a second through the fall repeated hour, the store's 15-minute age cut, a save and a load | Timestamps strictly increasing in UTC milliseconds; nothing dropped or kept by local time | CLK |
| T66-08 | CK2 | U | The event index loaded from files with `Days` 2 the day after a change | Loads yesterday's and today's files, no more and no fewer | CLK, FX |

### 6.7 #62 The version (v0.8.0)

Spec section 1. Files: `tests\Settings.Tests.ps1` (or `Control.Tests.ps1`), `tests\Web.Tests.ps1`,
`tests\Tools.Tests.ps1`, `tests\js\app.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T62-01 | V1 | U | A folder with `VERSION` = `v0.8.0` (with and without a trailing newline) | `Get-SrrVersion` returns `v0.8.0`, no note | TH |
| T62-02 | V1 | U | A folder with no `VERSION` | `dev`, no note | TH |
| T62-03 | V1 | U X | `VERSION` with two lines; 65 characters; a control character; empty; non-ASCII | `unknown`, with a note naming the problem | TH |
| T62-04 | V2 | I | `GET /stats` from the router with `version` in the state | A `version` string field; every v0.7.0 field still there (the `v0.6.0-shape` fixture check) | FX |
| T62-05 | V3 | I | `New-TestBuild.ps1 -Ref feature/x` | The test copy has `VERSION` = `test-feature/x+<7 hex>`; a ref with spaces or quotes has them replaced by `-` | NTB |
| T62-06 | V4 | J | `showVersion` with `v0.8.0`, `v0.8.0-uat+abc1234`, `test-x+abc1234`, `dev`, `unknown` | The text as given; only `v0.8.0` without the amber class | - |
| T62-07 | V4, B8 | A | `docs\uat\v0.8.0-combined.md` | The owner sees the test build's version in amber and checks the installed copy has a `VERSION` file | UC |

### 6.8 #63 Alert times, 12-hour format, 60-second clear (v0.8.0)

Spec section 2. Files: `tests\js\events.test.js`, `tests\Static.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T63-01 | AT2 | J | `fmtTime` for 19:42, 00:00, 12:00 and 09:05 in a fixed zone | `7:42 PM`, `12:00 AM`, `12:00 PM`, `9:05 AM` | - |
| T63-02 | AT2 | J | `fmtTime` with a date | `Nov 6, 7:42 PM` | - |
| T63-03 | AT2 | J | `maintenanceText` for an end time in `UTC` and in `Asia/Tokyo` | `Maintenance until 3:30 PM`, `Maintenance until 12:30 AM` | - |
| T63-04 | AT1 | J | An event with `time`; a page-made banner | The banner's last line is the event's time; a page-made banner's is the time it appeared | - |
| T63-05 | AT3 | J | `bannerTicker` with a fake clock: shown at once, checked at 59 s, then hidden and checked at 60 s; and with the default seconds | Not closed at 59 s; closed at 60 s by the clock though the page is hidden (changed by #162: the clock, not visible seconds); the default is 60, not 1 | - |
| T63-06 | AT2 | J | The Flagged list with three events | Each row's time in the 12-hour format with its date, newest first | - |
| T63-07 | AT2 | S | `web\app.js` | No `en-GB` and no `h23`; one `Intl.DateTimeFormat` call site, in `fmtTime` | - |
| T63-08 | AT1, AT3, B8 | A | `docs\uat\v0.8.0-combined.md` | The owner reads banner times, watches a banner last a minute, and sees one wait in a background tab | UC |

### 6.9 #65 The drive-almost-full alert (v0.8.0)

Spec section 3. Files: `tests\Events.Tests.ps1`, `tests\Settings.Tests.ps1`, `tests\Docs.Tests.ps1`,
`tests\js\app.test.js`, `tests\js\events.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T65-01 | DF1 | U | `Get-DriveLevel` with used 84, 85, 94, 95 from `ok`; 83, 82.9 from `filling`; 93, 92.9 from `full` (warn 85, full 95) | `ok`, `filling`, `filling`, `full`; `filling`, `ok`; `full`, `filling` | - |
| T65-02 | DF2 | U | Two readings: a drive `ok` then `filling`, `filling` then `full`, `filling` then `ok` | `drive-filling`; `drive-full`; `drive-space-ok`; nothing for `full` to `filling` | - |
| T65-03 | DF2 | U | A first reading with one drive already `full` and one `ok` | One `drive-full` event, for that drive only | - |
| T65-04 | DF1 | U | A Missing drive in the readings | No level and no event for it | - |
| T65-05 | DF3, SEC3 | U X | The new events' data | Only `letter`, `usedPercent` (a whole number) and `freeGB`; no labels, folders or names | - |
| T65-06 | DF4 | U X | `DriveWarnPercent` / `DriveFullPercent` of 49, 100, 85.5, `'85'`, warn 95 with full 90 | A settings error with one plain message each; 85 and 95 by default | - |
| T65-07 | DF2 | U | The event type table | The three types with their severity, banner and logged values | - |
| T65-08 | DF5 | J | `renderDrives` with levels `ok`, `filling`, `full` and none | No class, `warn`, `crit`, no class; no 85 or 95 left in `renderDrives` | - |
| T65-09 | DF2 | J | `bannerFor` for the three types | A title with the letter and percent, a line with the free GB | - |
| T65-10 | DF4, ST6 | S | README's settings table, `SRRVRR.config.example.psd1`, `Get-SrrDefaultSettings` | Both settings with the same defaults and range | - |
| T65-11 | B1, B3, B5 | P | `tools\Measure-SRRVRR.ps1` on the test build | Within v0.7.0's budgets | MS |
| T65-12 | DF1, DF2, DF4, B8 | A | `docs\uat\v0.8.0-combined.md` | The owner sees an amber bar and one banner after lowering the threshold, none after raising it, and a refused start for `101` | UC |

### 6.10 #90 Roles and the host name (v0.10.0)

Files: `tests\Workstation.Tests.ps1` (region 90), `tests\Settings.Tests.ps1`, `tests\Smoke.Tests.ps1`, `tests\js\workstation.test.js`, `tests\Page.Tests.ps1`, `tests\Docs.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T90-01 | RL1 | U | `Get-RolePlan` with `Server`, `server`, `SERVER` | Role `server`; Processes, Tracer `$true`; Workstation `$false`; HistoryLines exactly cpu, mem, gpu, rx, tx | - |
| T90-02 | RL1, RL2 | U | `Get-RolePlan Workstation` | Role `workstation`; Processes, Tracer `$false`; Workstation `$true`; HistoryLines exactly cpu, mem, gpu, rx, tx, vram, vramShared | - |
| T90-03 | RL1 | U X | `Role` `Desktop`, `''`, `1`, `$null` | One settings error each naming `Server` and `Workstation`; `Get-SrrExitCode` gives 2; `Server` by default | - |
| T90-04 | RL3 | U | `Resolve-DisplayName` with ('', server, ANYPC), ('', workstation, DEV-PC), ('My PC', server, X), ('My PC', workstation, X) | `SRRVRR`, `DEV-PC`, `My PC`, `My PC` | - |
| T90-05 | RL3 | U X | `DisplayName` of 33 characters, `a<b`, a tab, a non-ASCII letter (built with `[char]0xE9`), `5`; and `DEV-PC`, `My PC 2`, `a_b.c` | Errors naming "1 to 32 characters"; the last three accepted | - |
| T90-06 | RL2, AD1 | U | `Format-RoleLines` for both plans | Server: exactly `Role: Server`; Workstation: exactly the two lines in Shared interfaces | - |
| T90-07 | RL2 | K | A Workstation test build (unelevated) | `/stats` `services` is empty and has no `activity`; the console and the log have no Valheim, Plex or "network tracking is on" lines, and have "Per-program network tracking: not used on a workstation" | NTB |
| T90-08 | RL4 | K | A test build with no `Role` | `/stats` key paths are `v0.8.0-shape.json`'s plus `hostName` and `role`; `hostName` `SRRVRR`, `role` `server` | NTB, FX |
| T90-09 | RL4 | K | A test build with `Role = 'Workstation'`, `DisplayName = 'TEST-PC'` | `hostName` `TEST-PC`, `role` `workstation`; `/history` lines exactly the line set for a Workstation build (T100-01); v0.10.0's cpu, mem, gpu, rx, tx, vram, vramShared are a subset | NTB |
| T90-10 | RL2 | U X | A Workstation settings table with every server-only setting valid; then with `ValheimPort` 0 | Loads; then the usual `ValheimPort` error (validated, then ignored) | - |
| T90-11 | RL5 | J | `cardsFor('server')`, `cardsFor('workstation')`, `cardsFor(undefined)` | `{proc:true, vram:false, ai:false, top:false}`; `{proc:false, vram:true, ai:true, top:true}`; the server's | - |
| T90-12 | RL3 | J | `hostTitle({hostName:'DEV-PC'})`, `hostTitle({})` | `DEV-PC`; `SRRVRR` | - |
| T90-13 | RL5 | S | `web\index.html` | `h1#host` with text SRRVRR; `<title>SRRVRR</title>`; `vramCard`, `aiCard`, `topCard`, `gpuBadge`, `memD` present and `hidden`; `vramCard` between the GPU and Network tiles; `aiCard`, `topCard` before `procCard` | - |
| T90-14 | RL1, RL3, AD1 | S | README settings table, `SRRVRR.config.example.psd1`, `Get-SrrDefaultSettings` | `Role` and `DisplayName` with the same default and values in all three; the README has "Running on a workstation" with `Role = 'Workstation'` and answering No | - |
| T90-15 | B1, B3, B5, B6 | P | `Measure-SRRVRR.ps1` on a test build with no `Role` | Within v0.8.0's budgets; the tick median within 10% or 5 ms of v0.8.0's | MS |
| T90-16 | WB1 | P | `Measure-SRRVRR.ps1 -Budgets tools\budgets.workstation.psd1` on a Workstation test build on the dev PC | The numbers recorded as the workstation baseline; CPU under 1% | MS |
| T90-17 | B8, RL5 | A | `docs\uat\v0.10.0-workstation.md` parts A (the dev PC) and B (the server) | The spec's story 1 row | - |

### 6.11 #91 Video memory and GPU detail (v0.10.0)

Files: `tests\Counters.Tests.ps1`, `tests\Workstation.Tests.ps1` (region 91), `tests\Events.Tests.ps1`, `tests\Smoke.Tests.ps1`, `tests\js\workstation.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T91-01 | VG1 | U | `Invoke-FastTick`, Workstation context, two snapshots with `GPU Adapter Memory` for the chosen LUID and another; the same with no `GPU Adapter Memory`; a Server context | `gpuShared` from the chosen LUID only; `vram` and `vramShared` appended in GiB, two decimals; with no category `gpuShared` 0 and `gpuSpill` `$false`; the Server context sets neither key and appends neither line | FCR |
| T91-02 | VG2 | U | `Update-SpillWatch`, total 24 GiB, readings every 1,000 ms at exactly 95% and exactly 1 GiB shared; then at 94.99%; then shared 1 GiB minus 1 | `$false` until the reading at 10,000 ms, then `$true`; never with either just below | - |
| T91-03 | VG2 | U | Spilling; dedicated 89.99% for 29,000 ms then 96%; for 30,000 ms; shared 0.5 GiB minus 1 for 30,000 ms; exactly 0.5 GiB for 60,000 ms | Still spilling; `$false` at 30,000 ms; `$false`; still spilling | - |
| T91-04 | VG2 | U | The start condition true for 9 s, false once, true for 9 s; total 0 and `$null`; `NowMs` going 5,000 ms backwards mid-hold | Never starts; always `$false` and the watch reset; the hold restarts, no exception, no flip | - |
| T91-05 | VG3 | U | `Get-SmiArguments` with each prefix | Exactly the two arguments in Shared interfaces, with that prefix | - |
| T91-06 | VG3 | U | `ConvertFrom-SmiDetail` on `NVIDIA GeForce RTX 4090, 33.65, 312.40, 450.00, 2610, 3105, 48, P2, Active, Not Active, Not Active, Not Active, Not Active` | gpuTemp 34, gpuPower 312, gpuPowerLimit 450, gpuClock 2610, gpuClockMax 3105, gpuFan 48, gpuPState `P2`, gpuLimits `@('power')` | FX |
| T91-07 | VG3 | U | Each reason alone `Active`; all five; none | thermal reasons `thermal`, hw_slowdown `slowed`, power brake `power`; all: `power`, `thermal`, `slowed` in that order, once each; none: empty | FX |
| T91-08 | VG3 | U X | `[N/A]` fan and power limit; empty fields; `Not Supported`; a line with 9 fields; two cards with the named one second; two cards, no match; an error text line from a driver update | Those fields `$null`; the named card used; `$null` result for no match and for the error line; no exception | FX |
| T91-09 | VG3 | U | `Select-SmiPrefix`: event exit 0; event exit 2 with `Field "clocks_event_reasons.sw_power_cap" is not a valid field to query.` and throttle exit 0; both fail that way; event exit 9 with other text | `clocks_event_reasons`; `clocks_throttle_reasons`; `none`; `none` | - |
| T91-10 | AL1 | U | `Get-EventTypes` | `vram-spill` warn, banner, logged; `vram-spill-ended` info, no banner, logged | - |
| T91-11 | AL1 | U | `Get-WorkstationEvents`: gpuSpill false to true (dedicated 23.1 GiB, shared 2.04 GiB); true to false; Old `$null`; unchanged; missing on either side | One `vram-spill`, Data dedicatedGb 23.1 and sharedGb 2.0, Key `vram-spill`; one `vram-spill-ended`; nothing for the other three | - |
| T91-12 | VG4 | J | `vramTile` with 17.8 of 24 GiB and 0.1 GiB shared; spilling; `gpuMemTotal` 0 and missing | value `17.8 / 24 GB`, sub `shared 0.1 GB`, spill false; spill true with the badge text `Spilling into RAM`; value `n/a` | - |
| T91-13 | VG4 | J | `gpuDetailText` with every field; without the limit; without a usable max (#175); all missing; `gpuBadge` with `['power']`, `['power','thermal']`, `['slowed']`, `[]` | `312 of 450 W`, dot, `2,610 / 3,105 MHz` (`2,610 MHz` with no max), dot, `fan 48%`; `312 W` first; `''`; `Power limit`, `Hot`, `Slowed`, `''` | - |
| T91-14 | AL3 | J | `bannerFor` for `vram-spill` and `vram-spill-ended` | Title `Video memory full: spilling into RAM` with line `Work on the GPU will be slow`; `Video memory no longer spilling` | - |
| T91-15 | VG1 | J | `fillFromHistory` with the two lines; `pushReading` with and without `gpuShared` | Both lines filled; GiB values pushed; `null` for both when `gpuShared` is missing | - |
| T91-16 | VG1, VG3, AD1 | K | A Workstation test build | `/stats` has `gpuMemTotal`, `gpuShared`, `gpuSpill`; with nvidia-smi present, the detail fields and the log line `nvidia-smi detail fields:`; the `Video memory:` line when there is a GPU | NTB |
| T91-17 | WB1 | P | `Measure-SRRVRR.ps1 -Budgets tools\budgets.workstation.psd1` | Within the workstation budgets; the tick median within tolerance of #90's | MS |
| T91-18 | B8, VG4 | A | `docs\uat\v0.10.0-workstation.md` part A | The spec's story 2 row | - |
| T91-19 | VG1 | U | `Get-SmiMemoryArguments`; `ConvertFrom-SmiMemoryTotal` on `NVIDIA GeForce RTX 4090, 24564`, two cards with the named one second, one card under another name, no match, `[N/A]`, `0`, an error line, no lines | Exactly `--query-gpu=name,memory.total` and `--format=csv,noheader,nounits`; 25,757,220,864 bytes; the named card; the only line; `$null` for the rest (SRRVRR then keeps Windows' DedicatedVideoMemory) | FX |

### 6.12 #92 Memory detail and top programs (v0.10.0)

Files: `tests\Workstation.Tests.ps1` (region 92), `tests\Static.Tests.ps1`, `tests\Smoke.Tests.ps1`, `tests\js\workstation.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T92-01 | MM1 | U | `Get-MemoryDetail` on the two `memory.json` snapshots; Previous `$null` | memCommit and memCommitLimit from the current raw values; memPageIn the `Pages Input/sec` rate times 4096, whole bytes; with no Previous memPageIn `$null` and the commit values set | FX |
| T92-02 | MM2 | U | `ConvertFrom-WslConfig` on `memory=48GB`; `memory = 48000MB`; `Memory=48gb`; `memory=1.5GB`; `memory=48GB # note`; `# memory=8GB`; `memory` only under `[experimental]`; `memory=lots`, `memory=-1GB`, `memory=`; `$null` | 48 GiB, 48000 MiB, 48 GiB, 1.5 GiB, 48 GiB, all `config`; the rest `TotalRam / 2`, `default` | FX |
| T92-03 | MM2 | U X | `Get-WslReading` with a process of WorkingSet64 31e9; `$null`; a process whose WorkingSet64 throws | running, mem 31e9, cap and capSource; running `$false`, mem `$null`; running `$true`, mem `$null`, no exception | - |
| T92-04 | TP1 | U | `Get-TopPrograms` on `process.json` and `gpu-process-memory.json`: `browser#1` to `#3`, `my#app` and `my#app#1`, `gameapp`, `vmmemWSL`, `_Total`, `Idle`, video memory on two LUIDs | browser count 3 with summed RAM and video memory; `my#app` count 2; no `_Total` or `Idle`; `vmmemWSL` named `WSL VM`; only the chosen LUID counted; the top 5 by each merged, at most 8, sorted by video memory then RAM | FX |
| T92-05 | TP1 | U X | Two snapshots 5 s apart, 24 cores: a program with 10 s of CPU; an instance whose `ID Process` changed; an instance only in Current; Previous `$null` | cpu 8.3; cpu `$null`; cpu `$null`; every cpu `$null`; no exception | FX |
| T92-06 | TP1 | U | Fewer than 5 programs; no `GPU Process Memory` category; a pid in GPU memory with no process | All of them; rows by RAM only with video memory 0; that pid ignored | FX |
| T92-07 | MM1, MM2, TP1 | U | `Invoke-WorkstationTick` with fake readers at 0, 5,000, 60,000 and 65,000 ms; then with the `Counters` reader throwing | All fields set; the `WslConfig` reader called at 0 and 60,000 ms only; then `workstationError` starts with `memory:` and `wsl` is still set; a later clean pass clears it | - |
| T92-08 | MM1, TP1 | S | `modules\Workstation.psm1` region 92 | No `Get-Process`, `Get-CimInstance`, `PerformanceCounterCategory`, `Get-Content`, `[IO.File]` or `[DateTime]`/`[DateTimeOffset]` now-calls | - |
| T92-09 | MM1 | J | `memDetailText` with 31 of 96 GiB and 0 B/s; 90% committed; memPageIn `null` | `Committed 31 of 96 GB`, dot, `paging 0 MB/s`, warn false; warn true; `Committed 31 of 96 GB` | - |
| T92-10 | TP1, SB1 | J X | `topRowsHtml` with three rows, one named `<img src=x onerror=alert(1)>`, one with count 3; `renderTopCard({innerHTML:'', hidden:true}, s)` with and without `s.top` | Rows in order with `(3)`, the name escaped, the overlap line; `hidden` false with the HTML set; `hidden` true | - |
| T92-11 | MM2 | J | `wslText` with 31.2 of 48 GiB; at 90%; running false; mem `null`; capSource default | `WSL VM 31.2 of 48 GB`; warn true; `WSL VM: not running`; `WSL VM: running`; title says default, half of RAM | - |
| T92-12 | MM1, MM2, TP1, AD1 | K | A Workstation test build; a Server test build | `/stats` has memCommit, memCommitLimit, memPageIn, `wsl`, a non-empty `top`, and the log has a `WSL VM: memory cap` line; the Server has none of them | NTB |
| T92-13 | WB1 | P | As T91-17 | As T91-17 | MS |
| T92-14 | B8, TP1 | A | `docs\uat\v0.10.0-workstation.md` part A | The spec's story 3 row | - |

### 6.13 #93 The AI server card (v0.10.0)

Files: `tests\Settings.Tests.ps1`, `tests\Workstation.Tests.ps1` (region 93, and its Integration block for T93-03), `tests\Static.Tests.ps1`, `tests\Events.Tests.ps1`, `tests\Smoke.Tests.ps1`, `tests\js\workstation.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T93-01 | AS5 | U X | `ComfyUi` with 5 entries; a name `''`, 21 characters, duplicated; a port 1023, 65536, `'8188'`, equal to `Port`, duplicated; an entry that isn't a hashtable; an extra key | One error each, naming the entry's position; two valid entries accepted; `@()` by default | - |
| T93-02 | AS5, AD1 | K | A Server test build with one `ComfyUi` entry | The line `ComfyUi is used only on a workstation; ignored.`; no `ai` in `/stats` | NTB |
| T93-03 | AS1 | I X | `Read-LocalHttp` against the fake: answer; a closed port; slow (3 s); a 262,145-byte body; a 262,144-byte body; status 500; a 302 | Ok with Status 200 and the body; Ok false in under 500 ms; Ok false in under 2,500 ms; Ok false `reply too large`; Ok; Ok false; Ok false, not followed. The fake saw `GET /system_stats HTTP/1.1` with Host `127.0.0.1:<port>` and no body | FCU |
| T93-04 | AS1 | U X | `Read-LocalHttp -Path '/queue'` and `-Port 80` | A parameter validation error each; no request made | - |
| T93-05 | AS1 | S | `modules\Workstation.psm1` and `SRRVRR.ps1` | No `wsl.exe` or `wsl ` command; no `/queue`, `/history`, `/ws`, `/view`, `/interrupt`, `/upload`; in the module, `Read-LocalHttp` is the only use of `HttpWebRequest`, `WebClient`, `Invoke-WebRequest`, `Invoke-RestMethod`, `TcpClient`, with the literal `http://127.0.0.1:`, `'GET'` and `Proxy = $null` | - |
| T93-06 | AS2 | U X | `ConvertFrom-ComfyStats` on `system_stats.json`; with no devices; with no `system`; non-JSON; numbers as strings | Exactly the keys version, vramTotal, vramFree, holds, torchFree, with no value containing `CANARY`; `$null` for the other four | FX |
| T93-07 | AS2 | U X | `ConvertFrom-ComfyQueue` on `{"exec_info":{"queue_remaining":2}}`, `0`, `-1`, `"2"`, missing, junk | 2, 0, then `$null` for the rest | FX |
| T93-08 | AS3 | U | `Update-AiWatch`, one case per transition: off to starting; starting to idle; idle to working; 1 and 2 misses held; the 3rd miss with the VM up; not-answering to idle; any state after answering with the VM up, then the VM down; answered with bad stats; VM `$null` before and after answering once; the VM down all along (ComfyUI on Windows), answered, then 3 misses | starting; idle; working, workingSec 0; the last row; not-answering; idle; off at once (even working); unknown; off, then not-answering; held twice, then not-answering | - |
| T93-09 | AS3 | U | Answered, then the VM down, then up again with no answer | off, then starting (not not-answering) | - |
| T93-10 | AS4 | U | Queue 5 at 0 s, 3 at 30 s, 0 at 70 s; a held miss at 40 s; working with a 59 s run; `NowMs` 10,000 ms backwards while working | One lastDone at 70 s with lastDoneSec 70, WorkingSinceMs kept across the miss; no lastDone for 59 s; workingSec 0, never negative | - |
| T93-11 | AL1, AL2 | U | `Get-WorkstationEvents`: working to not-answering; idle to not-answering; a new lastDoneTs with 840 s; the same lastDoneTs again; Old `$null`; two entries | One `ai-stopped-answering` with Key `ai-stopped-answering|Main`; none; one `ai-job-done` with Data name `Main`, seconds 840, Key `ai-job-done|Main|<ts>`; none; none; each entry on its own | - |
| T93-12 | AL1 | U | `Get-EventTypes` | `ai-job-done` info, banner, not logged; `ai-stopped-answering` warn, banner, logged | - |
| T93-13 | AS1, AS3 | U | `Invoke-WorkstationTick` with a counting fake `Http` reader: both Ok; `/system_stats` failing | Calls per entry `/system_stats` then `/prompt`; only `/system_stats` when it failed; at most 2 per entry per tick; `$State.ai` a new array each tick | - |
| T93-14 | AS1, AS2, AS3 | K X | A Workstation test build with `ComfyUi` on the fake; the fake's queue set to 1, then 0; the fake stopped | idle; working; idle; not-answering within 20 s (no VM on the runner, so the miss rule); no `CANARY` in `/stats`, the logs or any file under `DataPath` | NTB, FCU |
| T93-15 | AS6, SB1 | J X | `aiRowsHtml` for each state; working with queue 2 and 1; holds 15.2 GiB; a lastDone; a name and version with `<script>`; `renderAiCard` with no `ai`, empty, two rows | Each state's label; `2 queued, for 6 min`, `1 queued`; `holds 15.2 GB`; `last done 7:42 PM, 14 min` (through `fmtTime`); each row's `title` with the card as ComfyUI sees it (`vramTotal`, `vramFree`) and its version; escaped; hidden, hidden, shown with the WSL row | - |
| T93-16 | AL3 | J | `bannerFor` for `ai-job-done` (840 s) and `ai-stopped-answering` | `AI job finished`, `Main, took 14 min`; `AI server stopped answering during a job`, `Main` | - |
| T93-17 | AD1 | K | A Workstation test build with one entry on the fake and one on a closed port | The two startup lines, `answering (ComfyUI <version>)` and `not answering (off or starting)` | NTB, FCU |
| T93-18 | WB1 | P | `Measure-SRRVRR.ps1 -Budgets tools\budgets.workstation.psd1` with the fake off, idle and slow | Within the workstation budgets; the slow sampler's worst pass for each, recorded | MS, FCU |
| T93-19 | B8, AS6 | A | `docs\uat\v0.10.0-workstation.md` part A | The spec's story 4 row | - |

### 6.14 #100 The 24-hour store and `/history` ranges (v0.11.0)

Files: `tests\DayHistory.Tests.ps1`, `tests\Counters.Tests.ps1`, `tests\Web.Tests.ps1`, `tests\Static.Tests.ps1`, `tests\Smoke.Tests.ps1`, `tests\Tools.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T100-01 | DH1 | U | `Get-HistoryLineSet` for: Server with Plex, Valheim, a GPU and nvidia-smi; Server with no services and no nvidia-smi; Workstation with prefix `clocks_event_reasons`; Workstation with prefix `none`; Workstation with no GPU | Exactly: `cpu, mem, gpu, gpuTemp, rx, tx, plexStreams, plexTranscodes, valheimPlayers`; `cpu, mem, gpu, rx, tx`; `cpu, mem, gpu, gpuTemp, rx, tx, vram, vramShared, gpuPower`; the same without `gpuPower`; `cpu, mem, gpu, rx, tx, vram, vramShared` | - |
| T100-02 | DH1, DH2 | U | `Get-HistoryReadings` with a full state; with `activity.Plex = @{ error = ... }`, Valheim missing, `gpuTemp` `$null`; with `streams = 0`; with `TotalRam` 0; with a string in `cpu` | The values, with mem rounded to 1 decimal; NaN for the error, missing and `$null` readings; 0 for the real 0; NaN for mem; NaN for the string | - |
| T100-03 | DH1 | U | `Offer` readings at t0 to t0+9 s, with cpu 5, 9, 3 and NaN; then one at t0+10 s | One stored sample at `T` = t0 with cpu 9; a column that was NaN all window is NaN; `Pending` holds one sample; `Copy()` before t0+10 s holds nothing | CLK |
| T100-04 | DH3 | U X | Offers at t0+0 to 25 s, then at t0+5 s (the clock stepped back), then onward to t0+40 s; then a jump to t0+120 s | The window open at the step is dropped; no sample has a `T` at or before one already stored; `Pending` `T`s are strictly increasing; the jump leaves NaN slots, not copies | CLK |
| T100-05 | DH3 | U | A store of 5 slots; 7 finished windows | `Copy()` holds the last 5, oldest first; `NewestT` is the 7th's `T`; the default `New-DayStore` has 8,640 slots of 10,000 ms | - |
| T100-06 | DH3 | U | `Merge` into a store with live samples: an older missing slot; a slot holding a live sample; a `T` older than the ring; a `T` after `NewestT`; a `T` after now; a `T` not on a step; into an empty store | Written; kept live (returns false); ignored for each of the next four; written, with `NewestT` set | - |
| T100-07 | DH3 | I | Two runspaces: one offers 100,000 readings, the other loops `Copy()` and `RangeJson` | No exception; every copy is in time order | TH |
| T100-08 | DH6 | U | A full store; `RangeJson` for 24 h, 6 h, 1 h and a 9-minute window; a bucket with samples 3, 9 and NaN; an empty bucket | `bucketMs` 100000, 30000, 10000 and 10000; at most 900 points per line (24 h: at most 865); `fromMs % bucketMs` is 0; `toMs` is the end of the last bucket; 9; `null` | - |
| T100-09 | DH6 | U | `RangeJson` for a window before the store, one after it, and `to == from`; with `Loading` true; under `de-DE`; a value of -0.04 | Empty arrays with every column present, `bucketMs` 10000; `"loading":true`; `.` as the decimal point; `0`, not `-0` | - |
| T100-10 | DH6, B10 | U | A full store of 12 lines; `RangeJson` for 24 h, 20 times | The body is at most 100 KB; the median time is printed (informational on CI) | - |
| T100-11 | DH4 | U | `Get-DayFileName` for 2026-11-01 05:30 UTC and 06:30 UTC (US clocks fall back at 06:00 UTC); 2026-11-29 23:59:59.999 UTC | `2026-11-01T05.csv`, `2026-11-01T06.csv`, `2026-11-29T23.csv`; no local time is used | - |
| T100-12 | DH4 | U | `Write-DaySamples`: into an empty folder; samples across an hour boundary; into an existing file whose header lacks `gpuTemp` and has `fanRpm`; under `de-DE` | Header, then rows, with NaN as an empty field; two files; rows in that file's columns (`fanRpm` empty, `gpuTemp` not written); `.` decimals; UTF-8 with no BOM and `\n` endings | TH |
| T100-13 | DH4 | U X | `Write-DaySamples` into a read-only folder; into a missing folder; to a `$Folder` changed between calls (a switch to the fallback folder) | `Ok = $false` with a message, never a throw; the folder is created; the second call writes to the new folder | TH |
| T100-14 | DH3, DH4 | U X | `SrrDayCsv.Parse` over `mixed\` and `bad-header\` | The extra column is ignored; `gpuTemp` is NaN; the damaged row counts once in `BadRows`; an empty last line is skipped without counting; the out-of-order and future rows are skipped; `bad-header` gives `BadHeader` | FX |
| T100-15 | DH5 | U | `Import-DayHistory` over `good\` plus a generated 2 MB + 1 byte file and `bad-header\`, into a store holding one live sample | Merged oldest first; the live sample kept; the big file in `Skipped` and never opened (the test holds it open with `FileShare.None`, and no error is reported for it); the bad one renamed `.bad`; `Loading` false afterwards, also when a file throws | FX, TH |
| T100-16 | DH4 | U | `Remove-OldDayFiles` at a fixed `NowMs`, with hours that ended 25 h 30 min, 24 h 30 min and 23 h 30 min before it, `notes.txt`, a subfolder, an old `.bad`, and 12 MB of generated hours | The first hour and `notes.txt` deleted; the other two kept; the subfolder kept; the old `.bad` deleted by age; the oldest hours deleted until the folder is at most 10 MB | FX, TH |
| T100-17 | DH7 | I | GET `/history` with no query from the test server, with a Server line set that includes the new lines | 200; `version` 1; `stepMs` 1000; every line at 900 values; the v0.10.0 lines and the new ones | TH |
| T100-18 | DH6 | I | GET `/history?range=1h`, `6h` and `24h` | 200; `application/json; charset=utf-8`; `Cache-Control: no-store`; `version` 2 with `stepMs`, `fromMs`, `toMs`, `bucketMs`, `loading` and `lines` | TH |
| T100-19 | DH6 | I X | `range=2h`, `range=`, `range=1h&range=24h`, `range=1h&from=1`, only `from`, only `to`, `from=abc`, `from=-5`, `from=1e309`, 16 digits, `to < from`; then `to == from` | 400 with a plain message for each, never 500; 200 with empty arrays | TH |
| T100-20 | DH6, B3, B10 | I | 50 GETs of `range=24h` on a full store, with `/stats` requested between them | p95 under 50 ms for `range=24h` and under 30 ms for `/stats` | TH |
| T100-21 | DH1, DH7, DH8 | I | `Invoke-FastTick` with the fake reader and a Server state whose activity holds canary player, title and process names, 12 ticks across a 10-second mark; then `Write-DaySamples` and `Save-History` into `TestDrive:\state` | The 15-minute store gets every line on each tick; the 24-hour store gets one sample with each line's maximum; `Pending` holds one; `Assert-NoCanary` over `state\` finds nothing | FCR, FPS, TH |
| T100-22 | DH8 | S | `DayHistory.psm1`, `Counters.psm1` | `$script:AllHistoryLines` is exactly the 12 names; `Get-HistoryLineSet` returns only those names for every combination of its inputs; `Get-HistoryReadings` handles each of them; no `*-Csv` cmdlet is used; the only path DayHistory writes is under its `$Folder`; ASCII | - |
| T100-23 | DH4, DH5 | K | A test build; wait up to 20 s after it serves; restart it; then request `/stats` 20 times while it loads a generated 24-hour folder | `state\history24\<hour>.csv` exists within 20 s of serving, with a header and rows; after the restart, `/history?range=1h` holds the earlier samples, a gap, then new ones; `loading` goes from true to false; `/stats` p95 is under 30 ms while loading | NTB |
| T100-24 | DH7 | K | `/history` with no query from a Server test build and from a Workstation test build | Every v0.10.0 line, plus exactly the build's new lines (T90-09 as changed in Task 4) | NTB |
| T100-25 | B3, B10 | U | `Measure-SRRVRR.ps1` against a fake server; budgets with `HistoryRangeMsMax` and `HistoryRangeKBMax` | It prints the `range=24h` p95 and size; it fails with a line naming the budget when either is over | TH |
| T100-26 | DH4 | K | A test build runs 30 s, then `-Stop` | The last finished samples are in the file (the stop saver drained `Pending`); `stopped: requested` | NTB |
| T100-27 | B8, DH4, DH5 | A | `docs\uat\v0.11.0-history.md`, the store steps | The night is in the files; the restart gap is about a minute | - |

### 6.15 #101 The page, ranges, zoom and the hover readout (v0.11.0)

Files: `tests\js\ranges.test.js`, `tests\js\history.test.js`, `tests\Page.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T101-01 | DG1 | J | `rangeFromStorage` with nothing, `'60'`, `'900'`, `'1h'`, `'6h'`, `'24h'`, `'abc'`, and storage that throws; then `saveRange(s, '6h')` | `live`, `live`, `15m`, `1h`, `6h`, `24h`, `live`, `live`; `'6h'` written | tests\js |
| T101-02 | DG1 | J | `historyUrl('live')`, `('15m')`, `('1h')`, `('24h', {from: 1000, to: 2000})` | `/history`, `/history`, `/history?range=1h`, `/history?from=1000&to=2000` | tests\js |
| T101-03 | DG2 | J | `zoomWindow` over a 24 h view of 900 px: a drag from 100 to 400 px; from 400 to 100 px; 3 px; 0.5 px; and on a 1 h view of 900 px a 10 px drag from 890 to 900 px | The same `{from, to}` for both, whole ms; `null`; `null`; `{from: toMs - 60000, to: toMs}` (widened to 60,000 ms inside the view; lead ruling 37) | tests\js |
| T101-04 | DG2 | J | `pointAt` at x 0, the middle, and width; `readoutText` for a Server point with all lines; with a `null` CPU; for a Workstation point | 0, the middle index, `count - 1`; the exact text in line order; `CPU n/a`; `GB` and `W` parts, and no counts | tests\js |
| T101-05 | DG3 | J | `mergeLive` with a live reading inside the newest bucket (higher, then lower); one at `view.toMs`; one with `gpuTemp` `null` | The bucket becomes the higher value and stays there; a new bucket is appended and the oldest dropped, with `toMs` moved by `bucketMs`; `null` doesn't lower the bucket | tests\js |
| T101-06 | DG3 | J | `needsRangeRefetch` before `toMs`; after `toMs` but 5 s since the last fetch; after both | `false`, `false`, `true` | tests\js |
| T101-07 | DG1 | S | `web\index.html` | `#range` has exactly five buttons, `data-r` `live`, `15m`, `1h`, `6h`, `24h`, in that order; `#zoomBack` and `#rangeNote` exist and are `hidden` | - |
| T101-08 | B8, DG1, DG2 | A | The UAT's page steps | Ranges, zoom, Back and hover work as the spec says; the choice is remembered | - |

### 6.16 #102 What happened, markers, the summary line and the new lines (v0.11.0)

Files: `tests\js\ranges.test.js`, `tests\Page.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T102-01 | DW1 | J | `markersFor` with events before, inside and at the end of the range, and severities `flag`, `warn`, `info` and `odd` | Only the ones inside, with `fromMs <= time < toMs`, oldest first; `sev` `flag`, `warn`, `info`, `info`; `title` from `bannerFor` | tests\js |
| T102-02 | DW2 | J | `alertCount` with 2 warn, 1 flag and 3 info in range; with 1,000 events whose oldest is after `fromMs` | `{n: 3, atLeast: false}`; `atLeast: true` | tests\js |
| T102-03 | DW2 | J | `summaryText` for a 24 h view built in the test, `timeZone` `'UTC'` | Exactly the spec's line: `Last 24 h: 2 alerts · restarted at 3:02 AM · CPU peak 93% at 2:14 AM · GPU 71 °C at 2:15 AM · Plex 3 streams at 9:40 PM · Valheim 4 players at 8:05 PM` | tests\js |
| T102-04 | DW2, DH2 | J | `summaryText` with no events; 1 warn; 2 `started`; no `gpuTemp` line; Plex peak 0; Plex all `null`; peak 1 stream and 1 player; a zoom view | `No alerts`; `1 alert`; `restarted 2 times`; no GPU part; no Plex part (either case); `1 stream`, `1 player`; a label of `2:00 AM to 3:00 AM` | tests\js |
| T102-05 | DW3 | J | `powerPercent(225, 450)`, `(500, 450)`, `(100, 0)`, `(null, 450)`, `(100, null)` | 50, 100, `null`, `null`, `null` | tests\js |
| T102-06 | DW3 | J | `activityShown` with `plexStreams`, with `valheimPlayers`, with neither | `true`, `true`, `false` | tests\js |
| T102-07 | DW1 | J | `eventsDue` when opened; when a new event arrives 5 s after the last fetch; when one arrives 12 s after | `true`, `false`, `true` | tests\js |
| T102-08 | DW3 | S | `web\index.html` | `#actCard` exists, is `hidden`, holds `canvas#actC`, and sits after the Network tile and before `#aiCard`; `#summary` exists and is `hidden` | - |
| T102-09 | DW1 | J | `markersFor` and the summary with an event whose data holds `<img src=x onerror=alert(1)>` | It shows as text: the tooltip and summary strings come through `esc` | tests\js |
| T102-10 | B8, DW1 to DW3 | A | The UAT's overnight steps | The summary and markers match what happened overnight; the Activity graph and GPU lines show | - |

### 6.17 #103 Release v0.11.0

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T103-01 | DR1, DH7 | K | `tests\Smoke.Tests.ps1` with the `Rollback` tag: v0.11.0, then v0.10.0 (`feature/93-ai-server` or the tag), then `v0.8.0`, then v0.11.0, on one `-DataPath` | Each starts and serves; v0.10.0 and v0.8.0 each show their 15 minutes from `history.json`; `history24\`'s file hashes are unchanged by them; v0.11.0 shows its earlier samples plus a gap | NTB |
| T103-02 | B1, B2, B3, B7 | P | Measure and a 10-minute soak on ALEXANDRIA, beside an unelevated v0.10.0 test copy | Within the budgets; memory within 25 MB of v0.10.0 | MS |
| T103-03 | B8 | A | The combined UAT, signed off | The owner's OK in the release PR | - |

### 6.18 #107 Test copies keep to ports 8190-8199 (v0.11.0 follow-up)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T107-01 | PT1 | U | `Test-SrrCopyPort` for a test copy with 8190 to 8199, then 8091, 8099, 8189, 8200 and 80; for a live copy with 8090, 8091, 8099 and 9000; `Get-SrrCopyKind` for a folder with and without `TESTBUILD.txt` | 8190 to 8199 pass; the others are a settings error (exit 2) naming "8190 to 8199" and the port; a live copy is never limited; `TESTBUILD.txt` makes it a test copy | - |
| T107-02 | PT2 | U | `Assert-SrrPortFree` with the port in the listener list, not in it, an empty list, and a real `TcpListener`'s port | A refusal (exit 3) "port N is already in use by another program" with the stop reason `refused: ...`; no error otherwise | - |
| T107-03 | PT1, PT2 | S | `SRRVRR.ps1` source | Both checks come after the settings and before the data folder is resolved, so a refused copy opens nothing | - |
| T107-04 | PT1 | K | Test builds with `Port` 8091, 8099, 8189 and 8200 in the config | Each exits 2 with one plain `SRRVRR stopped:` line naming the range and the port; the last log line is `stopped: settings error (exit 2)` | NTB |
| T107-05 | PT2 | K | A test build whose port another program (an `HttpListener`) holds | Exit 3; one plain line "port N is already in use by another program"; the last log line is `stopped: refused: port N is already in use by another program (exit 3)` | NTB |
| T107-06 | PT2 | K | Two test builds on one port, the first running | The second exits 3 with that line; the first still answers `/stats` | NTB |
| T107-07 | PT3 | S | README's `Port` row and exit-code table | The row names 8190 to 8199 (test) and 8090 to 8099 (production); the table's exit 3 names a taken port; the range matches the check's message | - |
| T107-08 | PT1 | I | `New-TestBuild.ps1` with `-Port` 8091, 8099 and 8200, and with no `-Port`; `Get-FreeTestPort` | The first three exit 1 naming 8190 to 8199 and write nothing; the default is 8199; the helper gives ports from 8190 to 8199, never the same one twice in a row, skipping a taken one | - |

### 6.19 Valheim joins and leaves in Discord (after v0.11.0)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T110-01 | VP1 | U | `ConvertFrom-ValheimLogLine` for a connection, a character name and a leave line, then an unrelated and an empty line | Kind connect, name and leave with the Steam ID and name; the others give nothing | - |
| T110-02 | VP1 | U | A connection, then a character name, then the socket closing | One join with the name and Steam ID when the name arrives, one leave with the same name | - |
| T110-03 | VP1 | U | A death line, then the character name line again after a join (a respawn) | A `death` event; no join and no leave | - |
| T110-04 | VP1 | U | A connection that closes without a character name | Nothing announced | - |
| T110-05 | VP1 | U | Two connections, each followed by a name; then `Forget` | Each name goes to the newest unnamed connection; after `Forget` a leave announces nothing | - |
| T110-06 | VP2 | U | `New-LogTail` on a file with old lines, then lines appended with a half line | The first poll gives nothing; later polls give whole new lines only, the half line when it is finished | - |
| T110-07 | VP2 | U | The file emptied and rewritten shorter | Read from the start; `WasReset` is set | - |
| T110-08 | VP2 | U | `New-LogTail` on a missing file | No lines, no error | - |
| T110-09 | VP3 | U | `New-DiscordPayload` for a join with a name holding `@everyone`, back-ticks and an asterisk | The title has the cleaned name; the description has the Steam ID and the time; `allowed_mentions.parse` is empty; the timestamp is ISO UTC | - |
| T110-10 | VP3 | U | `New-DiscordPayload` for a leave with a 100-character name | Says left; the name is cut to 40 characters | - |
| T110-11 | VP4 | U | `Test-SrrSettings` with `DiscordWebhookUrl` empty, a discord.com webhook address, and another host | The first two pass; the last is refused naming `DiscordWebhookUrl` | - |
| T110-12 | VP3 | S | `modules\ValheimPlayers.psm1` source | No AI-server reader or 127.0.0.1 address; the only addresses in the code are the Steam profile link and the logo's public address (the avatar Discord shows, #133) | - |
| T110-13 | VP5 | U | `Get-NoticeRoute` for Valheim, Plex, drive, start and info events | Valheim events to the Valheim channel; other warnings, flags, start and stop to the general one; other info to none | - |
| T110-14 | VP5 | U | `Get-NoticeRoute` with Maintenance on | No route | - |
| T110-15 | VP5 | U | `New-NoticePayload` with `@everyone` and back-ticks in the data | Title names the machine; no mentions parsed; back-ticks removed | - |
| T110-16 | VP5 | U | `Test-SrrSettings` with `DiscordNoticeWebhookUrl` valid and on another host | Valid passes; the other is refused naming the setting | - |

### 6.20 Valheim Start and Stop buttons (after v0.12.0)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T111-01 | VC4 | U | `valheimMessage` in `web\app.js` for 202, 401, 409, 429, 404, 403, another status and 0 | Each gives its own plain sentence; the unreachable one says SRRVRR could not be reached | - |
| T111-02 | VC1 | U | A good start request with the token | 202; `Start-ServerApps.ps1` is launched with `-App Valheim` and `-NoPause`, and nothing else | - |
| T111-03 | VC1 | U | A good stop request | 202; `Stop-ServerApps.ps1` is launched | - |
| T111-04 | VC2 | U | No token set | 404; nothing runs | - |
| T111-05 | VC2 | U | A wrong token, and no token header | 401; nothing runs; the first is recorded as refused | - |
| T111-06 | VC2 | U | No `X-SRRVRR` header, a wrong content type, a foreign `Origin`, no `Origin` | 403 each; nothing runs | - |
| T111-07 | VC1 | U | Bodies that are empty, not JSON, `{}`, another action, an extra key, a number, a list | 400 each; nothing runs | - |
| T111-08 | VC3 | U | A request while the last run is going; two requests from one address in the rate-limit window | 409; then 202 and 429 | - |
| T111-09 | VC3 | U | The script missing; the launch throwing | 500 each, and the token is not in the message | - |
| T111-10 | VC2 | U | `Test-TokenEqual` with equal, longer, shorter and empty text | True only for equal text | - |
| T111-11 | VC1 | U | `POST /valheim` with the buttons off, `GET /valheim`, and with them on | 404, 405, then the handler's answer | - |
| T111-12 | VC1 | U | `/stats` with the buttons on and off | `valheimControl` is true when on and absent when off | - |

### 6.22 Movable tiles and the layout editor (v1.0.0)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T113-01 | MT1 | U | `normalizeLayout` with nothing saved | The default: 12 tiles in order (11 before the Game card in v1.4.0), default sizes, none hidden | - |
| T113-02 | MT1 | U | Corrupt JSON, a list, `null`, a number, a newer version, a huge string | The default each time; never a throw | - |
| T113-03 | MT1 | U | A layout with an unknown id, a repeated id, a bad size, a non-boolean hidden, and tiles missing | Repaired: unknown and repeated dropped, defaults for bad values, each missing tile straight after the nearest tile before it in the default order (#154; it was appended) | - |
| T113-04 | MT2 | U | `shiftTile` by -1 at the start, +2, +5 at the end, -100, an unknown id | Moves by places, stops at the ends, input never changed | - |
| T113-05 | MT2 | U | `moveTileBefore` to the front, to the end, with unknown ids, onto itself | The tile lands there; unknown or same ids change nothing | - |
| T113-06 | MT2 | U | `setTileSize` and `setTileHidden` with good, bad and unknown values | One tile changes; bad values change nothing | - |
| T113-07 | MT3 | U | `saveLayout` then `loadLayout`; a storage that throws; no storage | Round trip; the default and `false` when storage throws; never a throw | - |
| T113-08 | MT4 | S | `web\index.html` and the tile list in `web\app.js` | One `data-tile` per tile on a card, in the same order, with `wide` matching the default size | - |
| T113-09 | MT4 | S | `web\index.html` | The Edit, Done and Reset buttons and the tray are outside `<main>` | - |
| T113-10 | MT2 | U | `trayItems` with some tiles hidden by the user and one hidden by the page | Lists only the user's hidden tiles the page would show, in layout order | - |
| T113-11 | MT5 | M | On a PC and on a phone: Edit layout, drag a tile, use the arrows, switch a size, hide and show a tile, Done, reload, Reset | Each works; the layout survives the reload; Reset restores today's page | - |
| T113-12 | MT5 | M | In edit mode on a Workstation or with AI and Top programs shown: wait a few readings; after an upgrade that adds a tile | The edit bars stay on the AI and Top programs tiles; a new tile appears at its default place | - |
| T113-13 | MT4 | S | The layout code in `web\app.js` | It never sets a tile's own `hidden`, only `data-user-hidden` | - |

### 6.21 AllowedHostNames and remote access (after v0.12.0)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T112-01 | RA1 | U | `Test-HostAllowed` with a listed name with no port, in another case, with a port, with a trailing dot, as a sub-domain and an unlisted name | Allowed only for the listed name with no port, in any case | - |
| T112-02 | RA1 | U | The same Host checks with no listed names, and the machine's own `name:port` | Unchanged: the unlisted name is refused, the machine's own name with its port is allowed | - |
| T112-03 | RA2 | U | `Test-MaintenanceRequest` with `https://` and `http://` origins of a listed name, and a port, another host, a look-alike and a path | Only the listed name with no port passes; with no listed names it is refused | - |
| T112-04 | RA1 | U | `Get-HostIdentity` with and without `-ProxyNames` | The names are carried; none by default | - |
| T112-05 | RA3 | U | `Test-SrrSettings` with `AllowedHostNames` empty, two names, bad entries, a string and nine names | The first two pass; the rest are refused naming `AllowedHostNames` | - |

### 6.23 The SRRVRR mark, favicon, manifest and shortcuts (v1.0.0)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T114-01 | IC1 | S | The five PNGs in `web\img` | Each exists and is square at 32, 180, 192, 512 and 512 (maskable) | - |
| T114-02 | IC1 | S | `web\favicon.ico` and `SRRVRR.ico` | Valid icon headers holding 3 and 7 images | - |
| T114-03 | IC1 | S | `tools\icon\srrvrr-master.png` | Is a 1024 by 1024 PNG with a transparent corner and an opaque centre; no SVG is left in `web\img` | - |
| T114-04 | IC2 | S | The page head | Names the icons, the manifest and a theme colour; each file exists and is a served name | - |
| T114-05 | IC2 | U | `GET /favicon.ico` with a good and a foreign Host; `/anything.ico` | 200 `image/x-icon`; 421; 404 | - |
| T114-06 | IC3 | U | `New-WebManifest` with a plain, long, multi-word, odd and empty name | The name, a short name of at most 12 characters cut at a word, valid JSON, three icons, the default name | - |
| T114-07 | IC3 | U | `GET /manifest.webmanifest` | 200 `application/manifest+json`, `max-age=86400` (v1.6.0 D3), the page's name; 421 for a foreign Host | - |
| T114-08 | IC4 | U | `Create-Shortcuts.ps1 -Desktop -WhatIf` | Lists the 3 shortcuts (SRRVRR, Stop SRRVRR, SRRVRR Control); writes none | - |
| T114-09 | IC5 | M | iPhone Add to Home Screen; Android Install over the Tailscale HTTPS address; the Desktop shortcut | The mark and the page's name show; the installed app opens without browser chrome | - |
| T114-10 | IC5 | M | `tools\New-Icons.ps1` run twice | The same files each time (compare hashes) | - |

### 6.24 Graph ID: values beside the hover line (after v1.0.0)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T124-01 | GI1 | U | `graphValues` for each graph on a Server point and a Workstation point | Each graph lists only its own lines, in drawing order, written as the top readout writes them; no power line on a Server, no counts on a Workstation | - |
| T124-02 | GI1 | U | `graphValues` with a null, a NaN, a zero, an absent line, an unknown graph and an index outside the data | A missing value is left out, a zero is kept, nothing left is an empty list; never a throw | - |
| T124-03 | GI2 | U | `boxLeft` with room on the right, exactly enough, one pixel short, and a canvas too narrow | Beside the line on its right; flipped to its left when it would run off; never left of the canvas | - |
| T124-04 | GI2 | M | Hover each graph in Live, 15m, 1h, 6h and 24h, near the right edge, and with the mouse away | A values-only box beside the hover line on every graph; flipped at the right edge; no box off the graphs; the top line unchanged | - |
| T124-05 | GI1 | M | Hover a Server page and a Workstation page | Each graph's box lists only its own lines in their colours, and matches the top line | - |

### 6.25 The Discord sender (v1.1.1)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T131-01 | VP5 | U | `Send-DiscordWebhook` called under strict mode, before any earlier send, to an address that refuses the connection | Returns a task (never throws about an unset variable); `Get-DiscordTaskProblem` then says Discord could not be reached | - |

### 6.26 Side by side: the server and the dev PC on one page (v1.2.0)

Design: `docs\specs\2026-12-13-srrvrr-side-by-side-design.md`. T128-01 to T128-08 are Pester; T128-20 to T128-28 are
`node --test` (CI); T128-30 to T128-36 are the UAT in `docs\uat\128-side-by-side.md`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T128-01 | PA1 | U | `Test-SrrSettings` with `PeerUrl` empty, `https://dev.tail1234.ts.net`, `http://localhost:8192`, `http://[::1]:8192`; then with a path, a query, `ftp://`, no host, a trailing slash, a user name (`https://a@b`), 201 characters, a list | The first four pass; each of the rest is refused naming `PeerUrl` | - |
| T128-02 | PA2 | U | `Test-SrrSettings` with `PeerOrigins` empty, two good origins, a string instead of a list, nine origins, `*`, an origin with a path, with a trailing slash, `null` | The first two pass; the rest are refused naming `PeerOrigins` | - |
| T128-03 | PA3 | U | `Get-CorsHeaders` with a listed origin; its host in upper case; another port; `http` for a listed `https`; a look-alike (`https://dev.tail1234.ts.net.evil.example`); no Origin; `null`; an empty list | `Access-Control-Allow-Origin` (the request's origin, as sent) and `Vary: Origin` only for the first two; nothing for the rest | - |
| T128-04 | PA3, PA5 | U | `Invoke-SrrRoute` GET `/stats`, `/history`, `/events?days=1` with a listed Origin; the same with an unlisted Origin; GET `/`, `/app.js`, `/manifest.webmanifest` and POST `/maintenance` with a listed Origin | The three data routes carry the two headers; nothing else carries any `Access-Control-` header; the bodies and status codes are unchanged | - |
| T128-05 | PA4 | U | `OPTIONS /stats` from a listed Origin with `Access-Control-Request-Method: GET`; with `POST`; from an unlisted Origin; `OPTIONS /maintenance`; `OPTIONS /` | 204 with `Allow-Origin`, `Allow-Methods: GET`, `Max-Age: 600` for the first; 405 with no CORS header for the rest | - |
| T128-06 | PA5, PA6 | U | GET `/stats` with a listed Origin and a foreign Host; POST `/valheim` with a listed Origin | 421 with no CORS header; the Valheim answer is unchanged and has no CORS header | - |
| T128-07 | PA7 | U | GET `/stats` with `PeerUrl` set, and empty | `peerUrl` equals the setting; absent when empty; every other field as before (the v0.6.0 shape test still passes) | - |
| T128-08 | PA8 | S | `SRRVRR.config.example.psd1` and the README settings table | Both settings appear with their defaults; the README has a Side by side section | - |
| T128-20 | CC1 | U | Every JS test from v1.1.0 (`tests\js`) after the conversion; the render functions given a hostile `/stats` (markup in its text and numbers) | All pass; any that named a DOM id is updated, none removed or weakened; no markup from the data reaches the page, and normal values draw as before | - |
| T128-21 | CC2, CC4 | U | The view URL helper with base `''` and `https://dev.tail1234.ts.net` for `/stats`, `/stats?since=5`, `/history?range=1h`, `/events?days=2` | `''` gives today's paths; the base gives the full address, never a doubled slash | - |
| T128-22 | CC2, CC3 | U | Two view states; readings pushed into one; its events cursor advanced; its range data set | The other view's buffers, cursor and range data are unchanged | - |
| T128-23 | SB2 | U | The page time view changed (range, zoom, Back) with two views | Both views' fetch decisions (`rangeFetchDue`) use the same range and zoom | - |
| T128-24 | SB4 | U | The column helpers: widths 375, 899, 900, 1400; with and without a peer; a remembered choice of `peer`, `local`, junk and none | Two columns from 900 with a peer; otherwise one; the shown column is the remembered one, `local` for junk or none | - |
| T128-25 | SB5 | U | `bannerFor` for a peer event with the peer's name, and for a local event | The peer's banner title starts with its name; the local one is unchanged | - |
| T128-26 | SB6 | U | The peer Maintenance text with Maintenance off, on until a time, and a missing field | Empty; "Maintenance on until ..." in the page's time; empty. On with no end time: "Maintenance on" | - |
| T128-27 | SB7 | U | The peer-down text with a peer address and this page's origin; the "answered but couldn't be drawn" text with a name; the poll delay after a success, one failure and many; whether the peer column is stale after none, one and many failed reads | Names both addresses; the draw text names the peer and has no "Can't read" advice; the delay is the normal pace after a success and 5 s while failing; stale from the first failed read (column dimmed) until the next good one | - |
| T128-28 | SB8 | U | The shown tile size for `half` and `wide`, in one column and in two | As saved in one column; `wide` in two | - |
| T128-30 | CC1 | M | A v1.1.0 test copy and a branch test copy (no `PeerUrl`) open side by side in Live, 15m, 1h, 6h, 24h; hover, zoom, Back; Edit layout (move, resize, hide, Reset); Maintenance on and off; sound; a banner | They look and behave the same | NTB |
| T128-31 | SB1 | M | Two branch test copies on 8191 and 8192, each with the other as `PeerUrl` and in `PeerOrigins`, different `DisplayName`s | Each page shows its own machine first and the other second, each column with its name, status, uptime and version | NTB |
| T128-32 | SB2, SB3 | M | On that page: every range; drag-zoom in the peer column; Back; hover each graph in both columns | Both columns change together; the hover line and value boxes show on every graph of both columns; each readout shows its own machine | NTB |
| T128-33 | SB4, SB8 | M | The same page at 375 px and at 1400 px; switch columns, reload; Edit layout: move and hide a tile | One column with the switch at 375, remembered after reload; two at 1400; every tile full width in two columns; the layout change shows in both | NTB |
| T128-34 | SB5, SB6 | M | Raise an event on the peer copy (stop and start a watched process, or Maintenance); turn the peer's Maintenance on from its own page | The banner (and ding when sound is on) appears with the peer's name; the peer column says Maintenance is on and has no control; Valheim buttons only in the local column | NTB |
| T128-35 | SB7 | M | Stop the peer copy, wait 30 s, start it again; then a peer whose `PeerOrigins` lacks this page's origin | The peer column says it can't be read, naming both addresses; the local column keeps updating; the peer column recovers by itself; the second case shows the same message | NTB |
| T128-36 | PA8 | M | The owner, after install: Tailscale and `tailscale serve` on the server and the dev PC; the settings from the README; the phone on the tailnet | The server's https page shows both machines, on the phone and on the PC | - |

### 6.27 Alerting (#133)

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T133-01 | AL1 | U | `Get-EventTypes` and `New-TypedEvent` for the ended, started and stopped types | service-back, query-back, drive-space-ok and vram-spill-ended are ok; stopped is warn; started and the Valheim start and stop stay info | - |
| T133-02 | AL1 | U | `Get-NoticeRoute` for ok events from Plex, Valheim, a drive and video memory, and for stopped | Each goes where its problem went: Valheim ones to the Valheim channel, the rest to the general one | - |
| T133-03 | AL2 | U | `New-NoticePayload` for ok, flag and warn, and `New-DiscordPayload` | ok is green, flag and warn keep their colours; every payload carries the logo's public address as `avatar_url` | - |
| T133-04 | AL2 | U | `New-NoticePayload` for a sampler-error of each reading and an odd one, and for worker-stopped | The notice names the reading and its cause in words | - |
| T133-05 | AL3 | U | `BANNER_SECONDS` and `bannerTicker` with a fake clock | 900 seconds by the clock (changed by #162): not closed at 899.999 s, closed at 900 s | - |
| T133-06 | AL1 | U | `flaggedHtml` with an ok and a warn event | A green OK row and a Warning row | - |
| T133-07 | AL3 | M | Leave a banner on screen | It closes by itself after 15 minutes, and its close button still works | - |
| T133-08 | AL2 | M | Cause a reading to fail (on a PC without the temperature driver) and a problem to end | The Discord notice names the reading and the cause; the end of a problem is a green OK in the right channel, with the SRRVRR logo as the avatar | - |
| T133-09 | AL4 | U | `Resolve-ValheimOffline` for Valheim offline with no stop request, one 9 min 59 s and one 10 min 1 s old, one from the future, and for Plex, a back event and an event with no data | Error unless the Stop button ran in the last 10 minutes; anything else unchanged | - |
| T133-10 | AL4 | U | `Get-ShutdownVerdict` before and after the boot time, with and without an unexpected-shutdown log | killed, power-loss or restart | - |
| T133-11 | AL4 | U | The running marker: write, read, remove, a bad file, a bad folder (one under a file, and one on a drive letter the machine is checked not to have) | Round trip; never a throw | - |
| T133-12 | AL4 | U | `Get-EventTypes` for crashed, unclean-shutdown and valheim-offline-unexpected | Error (flag), bannered, logged | - |
| T133-13 | AL4 | U | `bannerFor` for the three new types | Titles that say what happened, with the reason and exit code | - |
| T133-14 | AL4 | M | Stop SRRVRR with its Stop shortcut; then end its process from Task Manager and start it again; then stop Valheim with the page's button and again from the game's console | The shortcut: a warning. The killed process: an Error on the next start, naming it. The button: a warning. The console: an Error, in the Valheim channel | - |

### 6.28 #140 The Game card (v1.4.0)

Files: `tests\GameCard.Tests.ps1`, `tests\GameArt.Tests.ps1`, `tests\js\game.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T140-01 | GC6, AO2 | U | `Get-EventTypes` | The three rows exactly as in the plan's Event types table | - |
| T140-02 | GC1 | S | `modules\Workstation.psm1` | Regions 140 to 143 exist and export every function the plan names | - |
| T140-03 | GC1 | U | `ConvertFrom-SteamLibraryFolders` on the fixture; on `''`; on junk | `C:\Program Files (x86)\Steam` and `D:\Steam Library`; empty; empty | FX |
| T140-04 | GC1 | U | `ConvertFrom-SteamAppManifest` on the three manifests; on junk | AppId, Name, InstallDir of each; `$null` | FX |
| T140-05 | GC1 | U | `Resolve-SteamGameFolder` for 892970 with the manifest only in the second library; for an app with no manifest | `D:\Steam Library\steamapps\common\Valheim\`; `$null` | FX |
| T140-06 | GC1 | U | `Select-GameProcesses` with Valheim's folder and processes in `...\Valheim\`, `...\VALHEIM\`, `...\Valheim dedicated server\`, a `$null` path | The first two only | - |
| T140-07 | GC2 | U | `Update-GameSessions` over passes: launcher and game start, launcher exits, game exits | One session from the launcher's start; same `StartedTs` after the launcher exits; gone when the game exits | - |
| T140-08 | GC1, GC2 | U | Marked running with no process; Wallpaper Engine's process running but not marked; two apps marked and running | No session; no session; two sessions | - |
| T140-09 | GC3 | U | `Get-GameSlowNumbers` on two recorded snapshots (made-up pids) | cpu, cores, mem, vram summed over the game's pids only, cpu to one decimal | FX |
| T140-10 | GC3 | U | `Get-GameGpuPercent` with two pids on two engines | Per engine summed over the pids, then the busiest | - |
| T140-11 | GC3 | U | `Invoke-GameFastTick` with one `Link.Games` row and the FPS stub | `$State.games` has the row's fields plus `gpu`, `seenTs` (ms since 1970 of the row's last fast-tick publish, used for game-stop minutes) and the stub's FPS fields, no `pids`; `Link.Gpu5` grew by one | - |
| T140-12 | GC6 | U | `Get-GameEvents` for start, no change, stop after 72 min | `game-start` keyed by `startedTs`; nothing; `game-stop` with `minutes = 72`; no `name` or `appId` in any Data | - |
| T140-13 | GC1 | U | `Get-SteamStartupLine` with a path and with `$null` | The two lines exactly | - |
| T140-14 | GC4 | U | `renderGameCard` with `stats-games.json` | One row: icon URL `/game-art?app=892970`, the name, "playing ...", the use line | FX |
| T140-15 | GC4 | U | `gamePlayingText` at 30 s, 59 min, 72 min, 25 h | `under 1 min`, `59 min`, `1 h 12 min`, `25 h 0 min` | - |
| T140-16 | GC4 | U | A name holding `<b>` | Escaped | - |
| T140-17 | GC4, SB1 | U | `/stats` with no `games`; with `games: []` | Card hidden, no throw | - |
| T140-18 | GC4, SB1 | U | `gameArtUrl('http://peer:8099/', 892970)`; an `img` `error` | `http://peer:8099/game-art?app=892970`; the gamepad SVG replaces it | - |
| T140-19 | GC5 | U | `Find-SteamIcon` with the newer layout (hashed folders and a 40-hex `.jpg`) and the older flat one; no match | That file's path each time; `$null` | - |
| T140-20 | GC5 | U | `Get-GameArtResult` with `app` = `892970` (seen), `abc`, `12345678901`, `..\x`, a number not seen, a seen app with a 70,000-byte file, a seen app with no icon | 200 `image/jpeg` with `Cache-Control: max-age=86400`; 404 for each of the rest | - |
| T140-21 | GC5 | S | `modules\Web.psm1` | The route builds its path only from the Steam path, `appcache\librarycache`, the matched digits and the matched file name | - |
| T140-22 | GC5 | U | `Invoke-SrrRoute` GET `/game-art?app=892970` without `GameArt` in the context (the Server) | 404 | - |
| T140-23 | GC1 to AO3 | S | The five new Pester files (GameCard, GameArt, GameFps, GameHeldBack, GameAi) and the new JS files | No `-Skip` left on an Appendix A id | - |
| T140-24 | GW1 | MS | The test build with no game and with Valheim | Within `budgets.workstation.psd1`; the slow sampler's worst pass and CPU with a game in the PR | NTB |

### 6.29 #141 FPS from RivaTuner (v1.4.0)

Files: `tests\GameFps.Tests.ps1`, `tests\js\gamefps.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T141-01 | GF1 | U | `Read-RtssHeader` on `New-RtssBytes` v2.21 | Version `0x00020015`, entry size 12416, array offset 2396256, size 256 | - |
| T141-02 | GF1 | U | Signature `0xDEAD`; signature 0; version `0x00020004`; per-process offset 9336 | `$null` each | - |
| T141-03 | GF1 | U | `Read-RtssSlot` with three slots (two pids with no frames, the game with frames) | The game's slot, its API `D3D11` | - |
| T141-04 | GF2 | U | `Update-GameFps` on a slot with 82 frames over 1,000 ms, frame time 12,070 us, 3440 x 1440 | `ok`, fps 82.0, frameMs 12.07, resX 3440, resY 1440 | - |
| T141-05 | GF2 | U | `Update-FpsWindow` fed 1,000 frames, 980 at 12 ms and 20 at 50 ms (2%); then 1,000 with only 5 at 50 ms | low1 = 20.0; then 83.3 (the 99th percentile is a 12 ms frame) | - |
| T141-06 | GF2 | U | Under 10 s of frames; entries older than 60 s | `$null`; the old ones dropped | - |
| T141-07 | GF2 | U | Ring position wrapping from 1,020 to 4; more than 1,024 new frames; a new pid | The 8 new entries; the whole ring; the window reset | - |
| T141-08 | GF3 | U | `Update-GameFps` with `Reader` giving `$null`; with no slot for the pids | `off`; `waiting`; every other field `$null` | - |
| T141-09 | GF1, GF3 | U | A reader whose bytes turn `0xDEAD`, then valid again | `off`, then `ok` again with no restart | - |
| T141-10 | GF1 | S | `modules\Workstation.psm1` region 141 | `OpenExisting` with `MemoryMappedFileRights]::Read` and a `MemoryMappedFileAccess]::Read` view; no `ReadWrite`, `Write`, `CreateNew`, `CreateOrOpen` or `.Write(` | - |
| T141-11 | GF2 | U | `gameFpsText` for `ok` with and without `low1` and resolution | The exact texts in Task 7 | - |
| T141-12 | GF3 | U | `gameFpsText` for `off` and `waiting` | The two texts, `dim` true | - |

### 6.30 #142 What's holding the game back (v1.4.0)

Files: `tests\GameHeldBack.Tests.ps1`, `tests\js\heldback.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T142-01 | HB1 | U | `Get-BusiestThreadPercent`: three threads gaining 4,600, 1,000 and 50 ms over 5,000 ms; a thread only in Current | 92.0; the new thread counted from 0 | - |
| T142-02 | HB1 | U | `Select-HeldBack` for: spill; limits `thermal`; limits `slowed`; limits `power` at GPU 60; GPU 96; thread 92 and GPU 85; thread 92 and GPU 91; nothing | `vram`, `throttled`, `throttled`, `gpu`, `gpu`, `cpu`, `''`, `''` | - |
| T142-03 | HB1 | U | Spill and GPU 99 and thread 95 together | `vram` (the order) | - |
| T142-04 | HB2 | U | `Update-HeldBack` with `cpu, cpu` | `''` then `cpu` | - |
| T142-05 | HB2 | U | Shown `cpu`, then `'', cpu, '', ''`; shown `cpu`, then `gpu, gpu` | `cpu, cpu, cpu, ''`; `cpu, gpu` | - |
| T142-06 | HB1 | U | `Get-GameHeldBack` with a `ThreadReader` stub over two passes | First pass busiest 0, second the computed figure | - |
| T142-07 | HB1 | U | `heldBackText` for the five values | The exact texts in Task 9 | - |

### 6.31 #143 The AI card on demand (v1.4.0)

Files: `tests\GameAi.Tests.ps1`, `tests\js\aiondemand.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T143-01 | AO2 | U | A game and `Main` holding 15.2 GB for 0, 9,999, 10,000 ms | Nothing, nothing, one `game-ai-vram` with `entries = @(@{ name = 'Main'; holdsGb = 15.2 })` | - |
| T143-02 | AO2 | U | Then 60 s more of the same; the game ends and a new one starts with the same holds | Nothing more; one more for the new session | - |
| T143-03 | AO2 | U | The game first, the AI server answering 30 s later | One event 10 s after the holds pass 1 GiB | - |
| T143-04 | AO2 | U | Holds 0.9 GiB; no game; `NowMs` going back | Nothing; nothing; the hold restarts | - |
| T143-05 | AO3 | U | `Get-NoticeRoute` for `game-start`, `game-stop`, `game-ai-vram` (warn) and `vram-spill` | `$null`, `$null`, `$null`, `general` | - |
| T143-06 | AO1 | U | `aiCardShown` with all `off`; one `starting`; one `not-answering`; `[]`; missing | false, true, true, false, false | - |
| T143-07 | AO1 | U | `renderAiCard` with all `off` | Hidden | - |
| T143-08 | AO1 | U | `memLine` with all `off` and the WSL VM amber | The WSL text on the Memory line, as with no AI server | - |

### 6.32 #150 The Game card's graphs (v1.5.0)

Files: `tests\GameGraphs.Tests.ps1`, `tests\js\gamegraphs.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T150-01 | GS1 | U | 61 calls of `Update-GameTrend` with `cpu` = 1, 2, ..., 61 | A ring of length 60 in all five arrays; `cpu[0]` is 2, `cpu[59]` is 61 | - |
| T150-02 | GS1 | U | `fpsState` `ok`, `waiting`, `off`; `fps` 82.04, `cpu` 4.55, `gpu` 97.25, `mem` and `vram` 1234.6; `cpu` `$null` | `fps` 82.0, `$null`, `$null`; one decimal for fps, cpu, gpu; whole bytes (`[long]` 1235) for mem and vram; a null entry | - |
| T150-03 | GS1 | U | A game seen 5 ticks, then the same `appId` with a new `startedTs`; then `-Games @()` | A ring of length 1 for the new key and the old key gone; `$Trend.Count` 0 | - |
| T150-04 | GS1 | U | `Invoke-GameFastTick` with `-Trend @{}`, twice; with `Update-GameTrend` throwing; with `-Trend` left out | Five arrays of length 1, then 2; the row (name, `gpu`, `seenTs`) still published with no `trend`; no `trend` key (v1.4.0) | - |
| T150-05 | GS2 | U | A State with a worst-case trend (fps 999.9, cpu and gpu 100, mem and vram 99999999999, 60 entries) through `Invoke-SrrRoute` GET `/stats` | `games[0].trend.fps` is an array of 60 numbers, not a string; `trend` is at most 3072 bytes in UTF-8 | - |
| T150-06 | GS1 | U | A State with a trend-carrying game given to the history sample, the day-store sample and `Get-GameEvents` | No `trend` and no `fps":[` in any output | - |
| T150-07 | GS2 | S | `SRRVRR.ps1` and `modules\Counters.psm1` | `$gameArgs` has a `Trend` key; the call to `Invoke-GameFastTick` passes `-Trend`; region 150 holds `Update-GameTrend` | - |
| T150-08 | GS3 | U | `gameSpark` of 60 values on `cpu`; the value 150 | A 96 by 32 svg (since v1.6.0); a line from `M0,30` to `96,2` for 0 to 100, a fill from `M0,32`, the dot at 96,2 and the hidden marker; 150 drawn as 100 | - |
| T150-09 | GS3 | U | `gameSpark` of 3 values; of 1 value; of all null; of a string | First x is `57*96/59` to one decimal, last x is 96; no `<path>`, no dot, still `width="96"` and the marker | - |
| T150-10 | GS3 | U | `gameSpark` of `[5, 6, null, 7, 8]` | Exactly 2 `M` in the line and 2 closed shapes in the fill | - |
| T150-11 | GS3 | U | The scales: `fps` `[60, 90]`; `cpu` `[3.2, 9.4]`; `cpu` zeros; `gpu` `[100, 100]`; steady `mem`; `vram` `[10e9, 10.1e9]`. `gameTipAt` for the newest, the oldest, a gap and no readings | y 30 then 2; 24.7 and 7.3 (a 10-point span); 30; 2; 16; a small move about 16. `<b>CPU</b> 9% now` with low 3% and high 9%, marker x 96; `3% 1 s ago`; `no reading`; `null` | - |
| T150-12 | GS3 | U | `gameTrendOf` with `'x'`, `[]`, `{fps: 'abc'}`, mixed junk entries, 500 numbers, `{cpu: ['<b>']}`, all-equal negatives, a 1e308 range; a row with `cpu` `'<b>'`, `cores` `'x'`, `gpu` `{}` | No throw; odd entries become `null`; the last 60 of the 500; `renderGameCard` never outputs `<b>` or `NaN`; the flat cases at y 16 | - |
| T150-13 | GS3 | U | `stats-games.json` with and without `trend`; `fpsState` off and waiting with and without fps readings | Without `trend`, v1.4.0's body HTML (no `<svg`, no tiles); with it, 4 tiles (cpu, mem, gpu, vram) with label, value and graph, no FPS graph, then the FPS line `82 FPS (60 s high 80, low 80) ...`; off or waiting keep the high and low only while there are readings | FX |
| T150-14 | GS3 | U | Two renders of one row with `trend` lengths 1 then 2, on the DOM double; `gameMorph` on a node tree | The same `img` object; 4 graphs; `gameMorph` keeps every element and changes text, attributes and path data in place, and drops the marker's `on` class | FX |
| T150-15 | GS4 | MS | The test build with Valheim and RivaTuner | Within `budgets.workstation.psd1`; tick median and /stats p95 in the PR | NTB |

### 6.33 #154 A new tile at its default place (v1.5.1)

Files: `tests\js\layout.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T154-01 | MT1 | U | A layout saved before v1.4.0 (no `game`), with a changed size and a hidden tile; the same with Network moved to the end; a layout of only `flagged`; a layout of `top` then `cpu` | `game` straight after `net` and the owner's sizes, order and hidden flags kept; `game` after `net` at the end; every missing tile before `flagged` in default order; `procs`, `storage`, `flagged` after `top` and the rest after `cpu` | - |

### 6.34 #157 Game graphs fill their tiles (v1.6.0)

Files: `tests\js\gamegraphs.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T157-01 | WG2 | U | `gameW` of 240, 47.4, 2000.4, 0, -5, NaN, Infinity, `'300'`, `undefined`; `gameSpark` of 60 values on `cpu` at width 240 and at width 0 | 240, 96, 2000, 96 for the rest; `width="240"`, `viewBox="0 0 240 32"`, the last point and the dot at x 240, y between 2 and 30; width 0 draws `width="96"` | - |
| T157-02 | WG2 | U | `gameTipAt` for the newest and the oldest reading at width 240 and with no width; `gameTilesHtml` with widths `{cpu: 300, mem: 0}` | x 240 and 0; x 96 without a width; the cpu graph `width="300"`, the mem graph `width="96"`, gpu and vram 96 | - |
| T157-03 | WG2 | U | `renderGameCard` on the DOM double whose tiles report an inner width of 250, then the same row again; a double reporting 0; one reporting 251 after a draw at 250; the resize watcher with the card on show, then hidden from outside | The graphs redrawn once at 250 and not again; 0 leaves 96; 251 does not redraw (under 2 px); the watcher redraws a shown card at its new width and leaves a hidden one hidden | FX |
| T157-04 | WG1 | M | The test build in the browser at 1440, 1000 and 375 pixels wide, a running game, Size wide and narrow, a window resize | The 4 tiles fill the row edge to edge (2 x 2 at 375), each graph as wide as its tile's inside within 2 px, redrawn after a resize, the hover marker under the pointer | NTB |

### 6.35 #158 The SRRVRR mark on SRRVRR's window (v1.6.0)

Files: `tests\WindowIcon.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T158-01 | WI1 | U | `Set-SrrWindowIcon` with a missing icon path; with a file that is not an icon | `no icon file`; `failed: ...`; neither throws and no `SendMessage` call | - |
| T158-02 | WI1 | U | Fake natives: `GetConsoleWindow` 0; a window that is not visible; a visible window; `SendMessage` throwing | `no window`; `hosted` with no `SendMessage`; `set` with two `SendMessage` calls, `0x80` with `1` then `0x80` with `0`, non-zero icon handles; `failed: ...` | - |
| T158-03 | WI1 | U | `Set-SrrWindowIcon` twice on the fake visible window | `set` both times; the icons from the first call are kept in module scope (no leak of new handles each call beyond the latest pair) | - |
| T158-04 | WI1 | I | A real minimized console window running a child script that imports the module and calls it on `SRRVRR.ico` | `set` and a non-zero `WM_GETICON` big icon; skipped when the result is `no window` or `hosted` | - |
| T158-05 | WI2 | S | `SRRVRR.ps1` | One call to `Set-SrrWindowIcon`, inside a `try`, after the log module import and before `Set-Step 'Reading settings'`; its result logged; the `Steps` count still 8 | - |
| T158-06 | WI1 | M | The test build started with `Start SRRVRR.bat` on the dev PC (classic console) and, at UAT, on the server | The taskbar shows the SRRVRR mark for SRRVRR's window; `Window icon: set` in the log | NTB |

### 6.36 #159 Bookmarks keep the SRRVRR mark (v1.6.0)

Files: `tests\Icons.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T159-01 | BI1 | U | `Invoke-SrrRoute` GET `/img/srrvrr-32.png`, `/img/plex.svg`, `/favicon.ico`, `/manifest.webmanifest` | 200 with `Cache-Control: max-age=86400` and `X-Content-Type-Options: nosniff` | - |
| T159-02 | BI1 | U | GET `/`, `/app.js`, `/style.css`, `/stats`, `/history`, `/events`, `/img/nope.png`, a POST to `/stats` | `Cache-Control: no-store` on every one (as v1.5.1); `/img/nope.png` is 404 (v1.5.1 gave 500); a missing fixed page file stays 500 (T47-37) | - |
| T159-03 | BI2 | S | `web\index.html` | The PNG icon link first, then `<link rel="icon" href="/favicon.ico" sizes="16x16 32x32 48x48">`; `web\favicon.ico` holds those three sizes | - |
| T159-04 | BI1 | M | The test build opened in a throwaway Firefox profile, then the profile's `favicons.sqlite` | The page's icon is stored for the page's address (it was not with v1.5.1) | NTB |

### 6.37 #160 SRRVRR Control (v1.6.0)

Files: `tests\SrrvrrControl.Tests.ps1`, `tests\Icons.Tests.ps1` (T114-08).

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T160-01 | SC3 | U | `Compare-SrrVersion` on v1.5.1/v1.6.0, v1.10.0/v1.9.9, v2.0.0/v2.0.0, `x`/v1.0.0; `Get-SrrInstalledVersion` on `v1.5.1`, the `$Format:...$` placeholder, an empty file, no file | -1, 1, 0, `$null`; `v1.5.1`, `$null`, `$null`, `$null` | - |
| T160-02 | SC3 | U | `Get-SrrLatestRelease` with a fake invoke returning `tag_name` v1.6.0; `v1.6`; no `tag_name`; throwing | `@{ Tag = 'v1.6.0'; ZipUrl = '.../archive/refs/tags/v1.6.0.zip' }`; a plain error for the other three | - |
| T160-03 | SC4 | U | `Expand-SrrRelease` on a fixture zip (`SRRVRR-1.9.0\` top folder); a zip without `SRRVRR.ps1`; a zip whose `VERSION` is v1.8.0 for tag v1.9.0; a zip with a `..\evil.txt` entry | The top folder's path; three refusals; nothing written outside the destination | - |
| T160-04 | SC4 | U | `Install-SrrRelease` over a folder with `SRRVRR.config.psd1`, `state\`, `logs\`, `lib\`, `backup\` (4 old backups), an extra file and an old `SRRVRR.ps1`; then a source whose copy is corrupted after copying (fake hash) | Kept items byte-identical (SHA-256); the old `SRRVRR.ps1` in the new backup; new files present and hash-equal; the extra file kept; 3 backups left; the corrupted case throws naming the file and the backup | - |
| T160-05 | SC2 | U | `Get-SrrControlStatus` with: no answer and no process; an answer and a process from the folder; an answer but no process from the folder; a Server role settings file; the address the status reads | `stopped`; `running` with the version, role and port in the text; `other` naming the port; role `Server`; `http://localhost:<port>/stats` (an unelevated SRRVRR refuses 127.0.0.1) | - |
| T160-06 | SC1, SC3 | U | `Invoke-SrrControlStart` on Workstation with a newer release, the same release, a failing check; on Server with a newer release; already running; another copy on the port; a launch that never answers (timeout 1 s) | Install then launch; launch only; a logged failure then launch; the release check never called on Server; `already running` with no launch; `other copy` with no launch; `timed out` | - |
| T160-07 | SC1, SC5 | U | `Invoke-SrrControlStop` with a running copy that goes away, one that never does (timeout 1 s), none; `Invoke-SrrControlRestart` | `stopped`, `timed out`, `not running`; restart calls stop then start with `-NoUpdate` | - |
| T160-08 | SC1 to SC5 | M | A test copy on port 8091 with a Workstation settings file, SRRVRR Control opened against it: Start (with an update from a local release zip), Restart, Stop, and Start while another copy answers on 8091 | Each button's log and status as specified; the update installed and hash-checked; settings, history and logs untouched; no second copy started | NTB |
| T160-09 | SC6 | S | `SRRVRR Control.ps1`, `README.md`, `Create-Shortcuts.ps1 -Desktop -WhatIf` | The script parses and imports only `modules\`; after Start or Restart it clears the "Update available" note and checks again; the README has "SRRVRR Control" and "Recovery" sections naming `Create-Shortcuts.ps1` and the settings-file backup; 3 shortcuts listed, "SRRVRR Control" among them | - |

### 6.38 #162 Banners close by the clock, and Clear all (v1.6.0)

Files: `tests\js\events.test.js` (T63-05 and T133-05 change with it).

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T162-01 | BN1 | U | `bannerTicker` with a fake clock and visibility: shown at once, then hidden for 20 minutes; arrived hidden, hidden 10 minutes, then shown; hidden for good | Closes at 15:00 after first shown even though hidden after (not at 14:59); waits while hidden, then closes 15:00 after it was shown; closes at 60:00 after arrival (not at 59:59) | - |
| T162-02 | BN1 | U | `bannerTicker` called irregularly (gaps of 1 s, 70 s, 0 s) as a throttled timer would | The close follows the clock, not the number of calls; `BANNER_SECONDS` 900 and `BANNER_MAX_SECONDS` 3600 | - |
| T162-03 | BN2 | U | `clearAllVisible(n)` for 0, 1, 2, 4; `clearBanners` over a fake list of 3 banners with close functions, then over 0 | false, false, true, true; every close called once; no error on an empty list | - |
| T162-04 | BN1 | U | 5 banners in a row on the DOM double (the limit is 4) | The pushed-out banner's timer is cleared (no timer left running for a removed banner) | - |
| T162-05 | BN1, BN2 | M | The test build in the browser: 3 banners raised, Clear all pressed; one banner with the tab in the background then back; the clock checked against the page | Clear all removes all 3 and itself; the button only with 2 or more; a banner closes 15 minutes after first shown | NTB |

### 6.39 #171 A stopped game stays 75 seconds (v1.6.0)

Files: `tests\js\gamegraphs.test.js` (T140-14 in `tests\js\game.test.js` changes with it).

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T171-01 | GL1 | U | `gameStoppedRow` of a row with 5 readings at 3.5 s, 0.999 s, 200 s and -5 s after it was seen, and of a row with no trend; `gameStoppedText`; `gameFpsText` of `fpsState` 'stopped'; `gameBodyHtml` of a stopped row | Numbers 0, FPS null, no badge; 3 zeros added (nulls on FPS), none under 1 s or for a clock behind, 60 zeros at most; no trend stays none; the reading passed in unchanged; "stopped after 1 h 12 min", "stopped after under 1 min", "stopped"; "Stopped" dim; "Stopped (60 s high 80, low 80)" | FX |
| T171-02 | GL1 | U | `renderGameCard` on the DOM double: a game, then none at 1 s, 74.999 s, 75 s, 76 s; the same app again with a new start; two games with one stopping; the same reading twice; another host; an older reading | Shown until 75 s, then hidden for good; the new start replaces the stopped row; the running game first; a redraw changes nothing; another host or an older reading shows no stopped row | FX |
| T171-03 | GL1 | M | The test build in the browser with a game started and closed | The row stays 1 min 15 s with "stopped after", the graphs falling to 0, then the card goes | NTB |

### 6.40 #173 A click in SRRVRR's window does not freeze it (v1.6.0)

Files: `tests\ConsoleMode.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T173-01 | CS1 | U | Fake console modes 0x1F7, 0x47 and 0x1B7 | `off` with the mode set to 0x1B7; `off` with 0x87; `already off` with no `SetConsoleMode` call | - |
| T173-02 | CS1 | U | Input handle 0 and -1; `GetConsoleMode` failing; `SetConsoleMode` returning false and throwing; the real calls in the test process | `no console` (no `SetConsoleMode`); `no console`; `failed: ...` twice; one of the four results; nothing throws | - |
| T173-03 | CS1 | I | A real minimized console window running a child script that imports the module and calls it | `off` or `already off`, and the window's input mode has 0x40 clear and 0x80 set; skipped on `no console` | - |
| T173-04 | CS2 | S | `SRRVRR.ps1` | One call to `Disable-SrrQuickEdit`, inside a `try`, after the log module import and before `Set-Step 'Reading settings'`; its result logged; the `Steps` count still 8 | - |
| T173-05 | CS1 | M | The test build started from SRRVRR Control on the dev PC; a click and a drag in SRRVRR's window | No selection, the title has no "Select", the page keeps updating; `Click-to-select: off` in the log | NTB |

### 6.41 #175 The GPU tile names the card on a Workstation (v1.6.0)

Files: `tests\js\workstation.test.js` (T91-13 changes with it).

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T175-01 | GN1 | J | `gpuLines` of a Workstation reading with an RTX 4090, power, clock, max and fan | Name `NVIDIA GeForce RTX 4090`; second line `45 of 450 W`, dot, `705 / 3,105 MHz`, dot, `fan 30%`; hover the full line with engine and memory | - |
| T175-02 | GN1 | J | `gpuLines` of a Server reading; a Workstation reading drawn without Workstation cards; a Workstation with no `nvidia-smi` fields; no GPU; `nvidia-smi` readings with no Windows GPU counters, with and without a name | One line as before #175 and no second line in the first four; `No GPU counters on this machine`; with readings and no counters, the name (or the no-counters text) then the readings, the no-counters text on hover | - |
| T175-03 | GN1 | J | `gpuLabel` missing, null, empty, blanks, a number, an object, an array; a PreferredGpu note; a name with spaces round it | The engine and memory line as the name; the note kept (`..., showing NVIDIA GeForce RTX 4090`); the name trimmed | - |
| T175-04 | GN1 | S | `web\index.html`, `web\style.css`, `web\app.js` | Two text lines in the GPU tile: `gpuS`, then one line holding the hidden `gpuD` and the hidden `gpuKey`; the line gone when both are hidden; after readings, the key pushed right behind a 1 px border-colour rule; app.js writes `gpuD` | - |
| T175-05 | GN1 | J | A view's `render` of a Workstation reading, then one without `nvidia-smi` fields; of a Server reading | `gpuS` the name with the full line as hover, `gpuD` the readings and shown; then one line, no hover, `gpuD` empty and hidden; the Server one line, `gpuD` hidden | - |
| T175-06 | GN1 | M | The test build in the browser on the dev PC, at desktop and phone widths | The GPU tile reads the card's name, then the readings with the clock as now / max and the graph key at the right behind a rule, the tile as tall as the CPU tile, nothing cut off; the hover shows the full line | NTB |

### 6.42 #176 The GPU clock coloured against the stock top clock (v1.6.0)

Files: `tests\GpuStock.Tests.ps1`, `tests\js\workstation.test.js`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T176-01 | GC1 | U | `Resolve-GpuStockClock` with no file; again with a higher max; with the max unknown; a second card with quotes and a backslash in its name | `new` 3105 saved; `saved` 3105 kept; `saved`; both cards kept by exact name | - |
| T176-02 | GC1 | U | Max null, 0, -5, text, NaN with nothing saved; no name; damaged files (not JSON, version 2, no cards, a text clock, a zero clock, an array, 3000000000 beside another card, 1e300, 100001); a file over 16 KB; a folder that can't be written | `none` and no file; `none`; each renamed `.bad` and learned again with an error; `too big`; the max used with `couldn't save`; never throws | - |
| T176-03 | GC2 | S | `SRRVRR.ps1` | One `Resolve-GpuStockClock` call in the Workstation nvidia-smi probe, on `state` under the data folder; the module imported; `$state.gpuClockStock` set; the startup line logged | - |
| T176-04 | GC1 | J | `gpuClockLevel` at 2700 to 4000 MHz against 3105; unusable stock and clock values | `''` below 3043, `top` 3043 to 3105, `over` 3106 to 3260, `fire` from 3261; `''` for each unusable value | - |
| T176-05 | GC1 | J | `gpuDetailText` at 3000, 3200 and 3300 MHz | Unchanged text, then the fire emoji after the clock at 3300 only; app.js stays ASCII | - |
| T176-06 | GC1 | J | `gpuDetailHtml` at each level; with no stock top; with hostile power and fan values | The clock in a `clk` span, `warn` or `bad`, the stock top and the level on hover; no span without a stock top; no markup from the hostile values | - |
| T176-07 | GC1 | S, J | `web\style.css`, render, `gpuLines` | Yellow is `--warn`, red `--bad`; render writes the markup through `showKey`; `gpuLines` gives the markup and the plain text | - |
| T176-08 | GC1 | M | The test build on the dev PC: the log, `state\gpu-stock.json`, the GPU tile at idle and in a game, the clock's hover | `GPU stock top clock: 3105 MHz (first seen now)`, then `remembered` after a restart; the clock uncoloured below 98%; the hover names the stock top | NTB |

### 6.43 #177 The Video memory tile shows how busy the memory is (v1.6.0)

Files: `tests\Workstation.Tests.ps1`, `tests\fixtures\workstation\smi-lines.txt`, `tests\js\workstation.test.js` (T91-05, T91-06 and T91-08 change with it: the query ends with `utilization.memory`, nine detail keys).

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T177-01 | VB1 | U | `ConvertFrom-SmiDetail` on 14-field lines ending 37, 0, `[N/A]`, 140; a 13-field line; a 9-field line; the same reading with and without the figure | `gpuMemBusy` 37 and 0 as int, else null; every other key unchanged | - |
| T177-02 | VB1 | J | `vramTile` with busy 10, 0, 100, none; no shared figure; no size known; null, NaN, -1, 101, text, markup, an object, Infinity; 37.6 | `shared 0.1 GB`, dot, `bandwidth 10%` (and 0%, 100%); as before with none; `bandwidth 10%` alone; left out when not a 0 to 100 number; 38% | - |
| T177-03 | VB1 | M | The test build on the dev PC, idle and in a game | The Video memory tile reads `shared ... GB · bandwidth N%`, the percent rising in a game | NTB |

### 6.45 #181 Session reports

Files: `tests\PlayerTrafficTool.Tests.ps1`, `tests\ValheimPlayers.Tests.ps1`,
`tests\Sessions.Tests.ps1`, `tests\Static.Tests.ps1`.

| Id | Req | Lvl | Inputs | Expected | Asset |
|---|---|---|---|---|---|
| T181-01 | SR1 | U | The recorder's `New-LineMasker` with connection, character, leave, timeout and disconnect lines, some repeating an ID, a name, a number or an address | Each becomes "player N", "name N", "number N", "address N", the same value always the same N; a death line keeps its `0:0` | - |
| T181-02 | SR1 | UX | A line about a world and a password; an empty line | Nothing is written | - |
| T181-03 | SR1 | U | `Get-GapBucket` at 249, 250, 999.9, 1000, 2000, 5000, 5001 ms; packets from two ports of one address with a 3 s silence; Valheim packets over IPv6 and on other ports | The five buckets at their edges; counts, one silence with its start, sent packets never ending it; one line saying where the other packets went | - |
| T181-04 | SR2 | U | A player online dies and respawns while another loads in; a death line with only a newcomer there | The death is the first player's; the newcomer joins and leaves under their own name; a death line never names anybody | - |
| T181-05 | SR3 | U | `Down` with one player online, then again | One leave with `Down` and `JoinedMs`; then nothing | - |
| T181-06 | SR2 | U | Two players with the same character name; a death; one leaves | Each keeps their own Steam ID; the death counts for neither | - |
| T181-07 | SR2 | U | A timeout line, a save line (also with a decimal comma), a line's own time, a bad date, the log's path | Read as such; no time for a line without a real one | - |
| T181-08 | SR3 | U | `New-DownPayload` for two players and for one, a name with `@everyone` and asterisks, `-Rated` | The title counts them; each name cleaned, with the session's length; red; no mentions parsed; `: BAD` only with `-Rated` | - |
| T181-09 | SR3 | U | `Test-HostStopped` with Maintenance on; a stop 10 minutes old, a millisecond older, none, one from the future | Only the first two | - |
| T181-10 | SR2 | U | `New-LogTail -FromStart` on a 1 MB file; on a file that appears later; a letter split over two reads | 262144 bytes a poll, then `CaughtUp`, then new lines; the later file read whole; the letter whole | - |
| T181-11 | SR3 | U | `Format-SessionLength` at 45 s, 59 s, 40 min, 1 h, 1 h 2 min, 25 h, 30 days, a negative | Plain units, rounded down, never negative | - |
| T181-12 | SR4 | U | `Get-SessionRating` for a one-hour session: clean, lost, down, stopped by the host (also with a return), 20 s and 30 s without a reply, a return 5 minutes after a quit, 3 deaths, no traffic measured, no replies; and sessions with many reasons at once | Good, Bad, Bad, Good, Good, Good, Bad, Rough, Good, NoProblems, NoProblems; the reasons of the winning rating only, in the order of the spec's D3 table | - |
| T181-13 | SR4 | U | 18 and 19 of 360 replies at 251 ms; all at 250 ms; 2 of 10 at 251 ms | Good, Rough, Good, Good | - |
| T181-14 | SR4 | U | Freezes of 2 s twice, 2 s three times, 10 s once, 30 s twice | Good, Rough, Rough, Bad | - |
| T181-15 | SR4 | U | 29.999 s and 30 s of freezes in 10 minutes; 10 s in 2 minutes | Rough, Bad, Bad | - |
| T181-16 | SR4 | U | Sessions of 299.999 s and 300 s; 299.999 s with a lost connection | TooShort, Good, Bad | - |
| T181-17 | SR4 | U | A timeout line after, before and long before a leave; one line and two lines for two leavers | Lost, lost, a quit; neither lost, both lost; nothing is reported before 2 s | - |
| T181-18 | SR4 | U | A return 40 s, 5 min 0.001 s and 1 s after leaving | One update, none, and part of the first report | - |
| T181-19 | SR4 | U | A leave an hour before its join; a clock that steps back while a leave settles | Length 0 and too short; reported at once; no run without a reply | - |
| T181-20 | SR4 | U | The server going down 60 s and 60.001 s after a leave; with three online or just leaving; stopped by the host with one connection lost before | One update, none; one item for all three; a report each, the lost one still lost; a second `Down` or a return adds nothing | - |
| T181-21 | SR4 | S | `modules\Sessions.psm1` | No game's name in it | - |
| T181-22 | SR5 | U | `Get-ReportText` for a good session of 1 h 2 min; the same with a 3.24 s save | The design's text word for word; the save pause added | - |
| T181-23 | SR5 | U | A lost connection with a return, 6 freezes, a 180 ms reply and 3 deaths; freezes on each side, mixed, unknown, one, none | The design's text word for word; whose side is said in each case | - |
| T181-24 | SR5 | U | A session with no replies and no traffic measured | "not measured" for both, and never GOOD | - |
| T181-25 | SR5 | U | A stop by the host; a session measured from partway; one of 90 s; a quick return | Their own line each; only the deaths for the short one; ROUGH | - |
| T181-26 | SR6 | U | `New-ReportOutbox`: an update before Discord has answered; three updates in a row; 7 players leaving at once | The right message edited once its id is known; one edit at a time and the last text wins; finished tasks handed on once; at most 2 posts under way, none lost | - |
| T181-27 | SR6 | U | A post that failed, then an update; an update for a session never posted; a message 6 min and 6 min 0.001 s old | No edit and no throw; still held, then forgotten | - |
| T181-28 | SR5 | U | `PlayerReports` default, `$false` and `'yes'` | `$true`; accepted; refused naming the setting | - |
| T181-29 | SR6 | U | Discord's answers with an id, a path as the id, no id, an error code, no JSON, a failed task; each rating's payload; a post, a post with `-Wait` and an edit against a real local listener | The id only for a good one; the colours, lines, profile link and no pings; `POST`, `POST ...?wait=true`, `PATCH .../messages/<id>` | - |
| T181-30 | SR6 | S | `SRRVRR.ps1` and `modules\Sessions.psm1` | Only the notice sender and the player block talk to Discord; names are cleaned before the sessions see them; no address, network or file call in the module | - |
| T181-38 | SR8 | MS | A test copy on the server with two players online (`docs\uat\181-session-reports.md`, step 9) | Within `budgets.psd1`; the table in the PR | NTB |
| T181-39 | SR8 | A | After the UAT, the test copy's `logs` and `state` searched for each player's name (step 10) | Nothing found | NTB |
| T181-40 | SR1 | E | The recorder for 14 s beside a plain PowerShell script that echoes on a UDP port, followed with the test-only `-ProcessId`; 40 packets with a 1.5 s silence, and a growing log | Exit code 0; one address with 40 packets in and 40 out and the silence; only the new log line, masked; no Steam ID and no address in the file | - |
| T181-41 | SR2 | U | `New-PlayerWatch` on a log from before SRRVRR started, with one player still on; a line written since the start; that player leaving | Old lines are not live; the line since the start is; the leave has the right name | - |
| T181-42 | SR3 | U | Valheim offline with two players on, one of whom just joined; then its restart; offline with nobody on, stopped by the host | One `down` after the last lines, with join times; nothing for the restart; a `down` with no players and `HostStopped` | - |
| T181-43 | SR3 | U | The log starting over without Valheim ever being seen offline | One `down` before the new run's join, and only one | - |
| T181-44 | SR3 | U | SRRVRR starting with Valheim not running and an old log; starting before it knows whether Valheim runs | The old players are forgotten without a message; nobody is forgotten while it isn't known | - |
| T181-45 | SR4 | U | Replies and missed answers with a second player joining partway | Each session has the replies of its own time and the longest run between missed answers | - |
| T181-46 | SR4 | U | Events from before SRRVRR started (`Live` false): two joins, a death, a leave, a timeout; then live joins and leaves | The player still on is measured from the start with their join time and death; the old leave is never reported and no quick return | - |
| T181-47 | SR4 | U | Two saves and three deaths, one of nobody online, a player joining between the saves | Deaths to their own player; each session its own longest save | - |
| T181-48 | SR5 | U | The player block of `SRRVRR.ps1` itself against a real log file and a fake Discord: a leave and a return; the same reading twice, a missed one, a query that is off; Valheim down, and stopped by the host; `PlayerReports` off | One report with the cleaned name, then an edit of that message; each reading counted once; one rated message, or a report each; the plain messages | - |
| T181-49 | SR2 | U | Two connections waiting for a name, never seen before; the same two after a crash; the messages for an unsure match | Both marked unsure, no Steam ID or profile, and the report says so; the right pairs from before, not unsure | - |
| T181-50 | SR2 | U | A player reconnecting before the old socket closes, with the new character after and before that close | One leave and one join; the old socket's close is not a second leave | - |
| T181-51 | SR3 | U | The player block with a log of a Valheim that isn't running, then a start and a crash; a crash 20 s after a player came back | Nobody from the old run in any message; the first visit's report unchanged | - |
| T181-52 | SR1 | U | The recorder's `Get-RecordedProcess` with no process ID and with one, `Get-Process` faked | Without one, the first process named `valheim_server`; with one, that process, not looked for by name | - |
| T181-53 | SR3 | U | The page's Valheim Stop and then Start through `SRRVRR.ps1`'s own request handler, then Valheim going offline with two players on | One "went down" message, not a report for each as stopped by the host | - |

## 7. Traceability

Every requirement in the spec (as revised 2026-10-29), by section, with its tests. `Traceability.Tests.ps1`
(T47-33) parses this table: every id in the last column must exist, and every test id in section 6 must appear here
at least once. "UAT only" marks requirements with no automated test, with the reason.

| Req | Spec section | Requirement (short) | Tests |
|---|---|---|---|
| B1 | Budgets | SRRVRR's own CPU at most 1% of the machine over 60 s | T47-28, T48-69, T49-29, T50-54, T65-11, T90-15, T103-02 |
| B2 | Budgets | Private bytes after 60 min within 25 MB of the previous release | T50-56 (soak before the release; the per-PR runs record the 60 s figure), T103-02 |
| B3 | Budgets | `/stats` p95 30 ms, also while `/history` and `/events` are requested | T47-28, T49-07, T49-29, T50-43, T50-54, T50-58, T65-11, T90-15, T100-20, T100-25, T103-02 |
| B4 | Budgets | Page load 150 ms | T47-28 |
| B5 | Budgets | Startup to serving 20 s | T47-28, T48-51, T65-11, T90-15 |
| B6 | Budgets | Tick median within 10% (or 5 ms) of PR 1's | T47-16, T47-28, T48-69, T49-29, T50-54, T90-15 |
| B7 | Budgets | Disk writes up to 100 MB a day | T48-69, T49-29, T50-54, T103-02 |
| B8 | Budgets | UAT about 15 minutes per PR | UAT only (a duration, timed by the owner): T47-35, T48-70, T49-30, T50-55, T51-10, T90-17, T91-18, T92-14, T93-19, T100-27, T101-08, T102-10, T103-03 |
| B9 | Budgets | `tickMs` in `/stats`; `tools\Measure-SRRVRR.ps1`, read-only | T47-16, T47-26, T47-27 |
| B10 | Budgets | `/history` and `/events` 50 ms each | T49-20, T50-43, T100-10, T100-20, T100-25 |
| B11 | Budgets | Slow new work after serving; share list via CIM | T48-10, T48-51 (plus a `Static.Tests.ps1` check that no module calls `Get-SmbShare`, part of T50-06's AST pass) |
| F1 | 1 | The files and modules in the spec's table | T47-01, T47-07, T47-09, T47-11 to T47-15, T47-19, T47-31 |
| F2 | 1 | Same entry path and command line | T47-04, T47-30 |
| F3 | 1 | Page read from disk on every request | T47-20, T47-21 |
| F4 | 1 | `.ps1` / `.psm1` pure ASCII; `web\` may be UTF-8 | T47-02, T47-03 |
| F5 | 1 | Modules by full path at the top of each runspace; never by name; no `PSModulePath` | T47-08, T47-10 |
| F6 | 1 | `export-ignore` for tests, .github, docs, tools, .gitattributes, .gitignore | T47-05 |
| F7 | 1 | `.gitignore` adds `state/`, `logs/` | T47-06 |
| F8 | 1 | Work over about 50 ms in the slow sampler | T47-14, T49-18 (and review) |
| F9 | 1 | Downloaded files load because of `-ExecutionPolicy Bypass`; release notes say so | T47-40, T51-04 |
| F10 | 1, 7 | `tools\Invoke-Checks.ps1`, one script locally and in CI | T47-25 |
| W1 | 1, 8 | Fixed static path table, `img` name pattern, fixed types, `nosniff` | T47-20, T47-22 |
| W2 | 1 | Anything else 404 | T47-23 |
| W3 | 1 | GET only (plus `POST /maintenance`), else 405; no `Access-Control-*` header | T47-36, T49-21, T50-38 |
| W4 | 1 | Missing or unreadable `web\` file: 500 and an error-log line | T47-37 |
| W5 | 8 | `Host` must be the server's own name or address on the port, else 421 | T47-38, T47-39, T49-21, T50-37 |
| W6 | 8 | `POST /maintenance` needs `X-SRRVRR: 1`, JSON content type and an allowed `Origin`; no `Origin` refused | T50-36 |
| H1 | 2 | One reading a second, 900 per line, `double[]` rings with a lock, hand-built JSON | T49-01, T49-02, T49-03, T49-06, T49-16, T49-18 |
| H2 | 2 | Numbers only, never names | T49-04, T49-25 |
| H3 | 2 | Later features register lines by name | T49-05 |
| H4 | 2 | Saved every 5 min and on a clean stop, tmp then swap | T49-08, T49-09, T49-17, T49-23 |
| H5 | 2 | Format version, newest time, step in the file | T49-08, T49-14 |
| H6 | 2 | Used at start if the newest reading is under 15 min old; missing seconds are `null` | T49-11, T49-12, T49-23, T49-28 |
| H7 | 2 | Over 2 MB, damaged or unknown version: renamed `.bad`, history empty, never a crash | T49-13, T49-14, T49-15, T49-24 |
| H8 | 2 | A failed save: status line and error log, never fatal | T49-10 |
| D1 | 2 | `/stats` adds `tickMs`, `maintenance {on, untilMs}`, `lastEventId`, `events: []` | T47-16, T47-17, T50-39 |
| D2 | 2 | `?since=`: up to 50 newer, oldest first, `eventsTruncated`; unknown or future id gives the newest 50 | T50-40 |
| D3 | 2 | `/history`: every line's last 15 minutes | T49-19, T49-26 |
| D4 | 2 | `/events?days=n`: n from 1 to `LogRetentionDays`, else 400; newest 1,000, newest first | T50-20, T50-41, T50-42 |
| D5 | 2 | `POST /maintenance` returns the new state | T50-34 |
| D6 | 2 | `/stats` keeps every v0.6.0 field | T47-17, T47-18, T48-73, T49-22 |
| D7 | 2 | `/events` from an in-memory index, never files per request | T50-20, T50-21 |
| G1 | 2 | Graph buttons 60 s (default) and 15 min, remembered per browser | T49-27, T49-28 |
| P1 | 3 | `DataPath` default is SRRVRR's own folder; `state\`, `logs\` created inside it | T48-11 |
| P2 | 3 | Fallback when missing, read-only, or a later write fails; flag; stays until restart | T48-12, T48-13, T48-14, T48-72, T50-13 |
| P3 | 3 | Refuse (exit 3) for a share equal, above or below; junctions; whole names; special shares only ignored; network paths and mapped drives; unreadable list | T48-01 to T48-10 |
| P4 | 3 | Drives card watches the data drive (removable, mount points, under 1 GB, missing, fallback) | T48-65, T48-66 , T48-71 |
| P5 | 3 | Owner keeps read access; permissions explained | T48-18, T51-05 |
| P6 | 3 | `DataPath` itself is never created | T48-12 |
| P7 | 3 | `state\srrvrr.lock`: a second copy refuses (exit 3) | T48-15, T48-16, T48-17 |
| P8 | 3 | Elevated: only SYSTEM and Administrators can write, inheritance off, else exit 3; unelevated skips | T48-18, T48-19, T48-20 |
| P9 | 3 | Read caps: `history.json` 2 MB, `maintenance.json` 4 KB; Maintenance end held to the maximum | T49-15, T50-29, T50-30 |
| P10 | 3 | Share check at start on both folders and daily; a new share raises a flag | T48-10, T50-13 |
| E1 | 4 | Events decided on the server, without a page open | T50-17 |
| E2 | 4 | Event fields and severities | T50-02 |
| E3 | 4 | Ids: larger of now (ms) and last + 1 | T50-01 |
| E4 | 4 | Repeats of a key within 10 min suppressed | T50-03 |
| E5 | 4 | Last 200 in memory | T50-04 |
| E6 | 4 | Banners only for new events; no replay | T50-45, T50-46 |
| E7 | 4 | The starting set (table): severity, banner, logged | T50-16; a: T50-07, T50-08; b: T50-09, T50-10; c: T50-11; d: T50-12; e: T50-13; f, g: T50-14; h: T50-15, T50-53 |
| E8 | 4 | Names, users, devices and titles in memory only; logs get counts | T50-07, T50-19 |
| E9 | 4 | One writer: a shared queue drained by the main loop | T48-64, T50-05, T50-06 |
| E10 | 4 | The published event array is never changed in place | T50-04, T50-05 |
| L1 | 4 | `events-YYYY-MM-DD.jsonl` by local date, one object per line | T50-18, T50-26, T50-57 |
| L2 | 4 | Cleanup: after start and daily; regular files only, exact pattern, name date, 7-day floor, skipped on a bad clock | T50-22, T50-23, T50-24, T50-25 |
| C1 | 4 | Crash log content: steps, settings problems, sampler errors, worker failures | T48-21, T48-32, T48-64 |
| C2 | 4 | The `trap` writes type, message, line and stack | T48-55, T48-56, T48-59 |
| C3 | 4 | Tracer keeps last error, type, count, alive flag; the fast sampler logs changes | T48-29, T48-30, T48-31 |
| C4 | 4 | Last line says why it stopped, with the code | T48-28, T48-52, T48-56, T48-58, T50-53 |
| C5 | 4 | Same error at most once a minute, with a count | T48-60 |
| C6 | 4 | 20 MB daily cap on both logs; flags and the stopped line still written | T48-61, T50-26 |
| C7 | 4 | Crash log retention matches the event log | T50-22 |
| C8 | 4 | Worker watcher: a failed or ended worker is logged and SRRVRR exits with a crash code | T48-62, T48-63 |
| N1 | 4 | Valheim and Plex banners from server events | T50-46, T50-48, T50-51 |
| N2 | 4 | Sound stays per browser | T50-49 |
| M1 | 4 | Maintenance kept on the server, for every browser | T50-34, T50-52 |
| M2 | 4 | Lasts `MaintenanceHours`, switches itself off | T50-27 |
| M3 | 4 | While on: no banners or dings; events logged with `"maintenance": true` | T50-28, T50-47 |
| M4 | 4 | "Maintenance until HH:MM" from `untilMs`, in the browser's time | T50-47 |
| M5 | 4 | Saved to `state\maintenance.json`, survives a restart | T50-29, T50-52, T50-59 |
| M6 | 4 | Each change logged with the requesting address | T50-32 |
| M7 | 4, 8 | The request guard; no preflight permission | T50-36, T50-37 |
| M8 | 4 | Any device that can open the page may tick it (accepted risk) | T50-35 (behavior); the risk itself is the owner's call, not testable |
| M9 | 4 | Body `{"on": true}` or `{"on": false}` | T50-31 |
| M10 | 4 | Rate limit: 1 per address per 10 s, 60 a day, else 429, counted not logged | T50-33 |
| M11 | 3, 4 | End time read from the file held to `MaintenanceMaxHours` from now | T50-30 |
| FL1 | 4 | Flagged list: logged events of the last 31 days, newest first | T50-50, T50-55 |
| S1 | 5 | Named event per folder: `SRRVRR-stop-` + 16 hex of SHA-256 of the normalized path | T48-37, T48-41, T48-53 |
| S2 | 5 | Elevated: `Global\`, only SYSTEM and Administrators | T48-33, T48-34 |
| S3 | 5 | Unelevated: `Local\`, only the current user | T48-33, T48-41 |
| S4 | 5 | On the signal: save, log "stopped: requested", close, exit 0 | T48-43, T48-52 |
| S5 | 5 | `-Stop` / `Stop SRRVRR.bat` signal, wait about 10 s, then force | T48-38, T48-40, T48-52 |
| S6 | 5 | A taken name (wrong owner or permissions) refuses with exit 3 | T48-35, T48-36 |
| S7 | 5 | Stopper tries `Global\` then `Local\`, signal rights only; relaunches elevated on access denied | T48-38 |
| S8 | 5 | Stopper writes `state\stop-requested` first | T48-38, T48-52, T51-03 |
| S9 | 5 | Stop checked between startup steps | T48-42, T48-54 |
| S10 | 5 | Ctrl+C: clean path, "stopped: Ctrl+C", exit 0 | T48-57 |
| S11 | 5 | Forced stop matches only a process whose `-File` resolves to this folder's script | T48-39, T48-40 |
| S12 | 5 | `-Stop` stops only its own folder's copy | T48-39, T48-53 |
| S13 | 5 | Closing the console window is a hard stop; the README says so | T48-68 (text only; the loss itself isn't worth automating) |
| X1 | 5 | Exit 0: clean stop or Ctrl+C | T48-27, T48-52, T48-57 |
| X2 | 5 | Exit 2: settings error | T48-25, T48-27 |
| X3 | 5 | Exit 3: share, permissions, lock, taken stop name | T48-09, T48-15, T48-17, T48-19, T48-36 |
| X4 | 5 | Anything else: crash | T48-55, T48-56, T48-58 |
| X5 | 5 | Codes from two small C# exception classes, mapped by the `trap` | T47-32, T48-27 |
| T1 | 5 | Test builds in their own folder; `-Stop` by folder | T48-39, T48-49, T48-50, T48-51, T48-53 |
| T2 | 5 | Per-copy rule names | T48-45, T48-47 |
| T3 | 5 | Unelevated copy creates no rule | T48-46, T48-51 |
| T4 | 5 | Per-copy rule groups; a copy deletes only its own group | T48-44, T48-45, T48-47 |
| T5 | 5 | Only the live copy removes the old "System Monitor" rules | T48-45, T48-48 |
| T6 | 5 | Unelevated copy listens on `localhost` only | T48-46, T48-51 |
| T7 | 5 | A test build sets its own `DataPath` or leaves it empty | T48-17, T48-50 |
| ST1 | 6 | `DataPath`: full local path with a drive letter, not a network path; missing isn't a settings error | T48-07, T48-24 |
| ST2 | 6 | `LogRetentionDays` whole number 7 to 366 | T48-22 |
| ST3 | 6 | `MaintenanceHours` 0.25 to the maximum | T48-23 |
| ST4 | 6 | `MaintenanceMaxHours` 1 to 24 | T48-23 |
| ST5 | 6 | Invalid: one plain message, exit 2 | T48-25 |
| ST6 | 6 | In the example config with comments | T48-26, T51-06 |
| ST7 | 6 | No settings retired; existing validation unchanged | T47-29, T48-26 |
| Q1 | 7 | The listed Pester 5 tests exist | T47-33 (this table's check), and every row above |
| Q2 | 7 | CI: `shell: powershell`, pinned Pester and PSScriptAnalyzer with `-RequiredVersion`, `Add-Type` compiled, advisory until three green PRs | T47-03, T47-24, T47-25, T47-32 (the three-in-a-row switch is the owner's branch-protection change: UAT only) |
| Q3 | 7 | Locally: the same script plus the measuring tool on the test build | T47-27, T47-28 (the habit itself: UAT only) |
| Q4 | 7 | CHANGELOG and README in each PR | T47-34, T51-07, T51-08, T51-09 |
| Q5 | 7 | Release order: the launcher's release before v0.7.0 runs at boot | T51-04 (text); the ordering is the owner's: UAT only (T51-10) |
| Q6 | 7 | Rollback: an older SRRVRR ignores a newer file | T49-14, T50-29 |
| SEC1 | 8 | Firewall local network only, named and grouped per copy | T48-44, T48-48 |
| SEC2 | 8 | Only `POST /maintenance` changes anything | T47-36, T47-38, T50-36, T50-38 |
| SEC3 | 8 | Logs hold no names; logs writable only by SYSTEM and Administrators | T48-18, T49-25, T50-19, T50-44 |
| SEC4 | 8 | Code loads only from SRRVRR's own folder; launchers hash `modules\`, `web\` and the DLLs | T47-08, T47-10, T47-22, T51-04 |
| SEC5 | 8 | The stop signal can't be taken over | T48-33, T48-34, T48-35, T48-36 |
| SEC6 | 8 | Data never on a share; one copy per data folder | T48-01 to T48-09, T48-15 to T48-17 |
| DEP1 | Deps | `/stats` readers: every field stays; `Host` must be the server's own | T47-17, T47-18, T47-39, T49-22 |
| DEP2 | Deps | README update steps ("replace the code folders") and `-Stop` text | T48-68, T51-02 |
| DEP3 | Deps | Launcher contract: hashes, unlisted files, restart on crash codes only (3 in 10 min), the marker, the stop signal, 31-day log | T48-67, T51-01 to T51-04, T51-10 (the 31-day launcher log is the launcher's own: not testable here) |
| DEP4 | Deps | Windows PowerShell 5.1, C# 5, `HttpListener`, CIM, named events | T47-32, every K test (run in `powershell.exe` 5.1), CI's `shell: powershell` (T47-25) |
| CK1 | 0.8 s4 | Daily files roll at local midnight, also on 23- and 25-hour days | T66-01, T66-02, T66-03, T66-06 |
| CK2 | 0.8 s4 | `/events?days=n` and the index start at local midnight with that day's own offset | T66-05, T66-08 |
| CK3 | 0.8 s4 | Retention ages files by the date in their names across clock changes | T66-04 |
| CK4 | 0.8 s4 | History timestamps are UTC milliseconds and stay in order across clock changes | T66-07 |
| V1 | 0.8 s1 | The version from `VERSION`: one valid line, else `dev` (no file) or `unknown` with a note | T62-01, T62-02, T62-03 |
| V2 | 0.8 s1 | `/stats` has `version`; nothing else changes | T62-04 |
| V3 | 0.8 s1 | Test builds write `VERSION` = `test-<ref>+<commit>` | T62-05 |
| V4 | 0.8 s1 | The header shows the version; anything but a release in amber | T62-06, T62-07 |
| AT1 | 0.8 s2 | Each banner shows when its event happened | T63-04, T63-08 |
| AT2 | 0.8 s2 | One 12-hour time format: banners, the Flagged list, Maintenance | T63-01, T63-02, T63-03, T63-06, T63-07 |
| AT3 | 0.8 s2 | Banners close after 60 visible seconds | T63-05, T63-08 |
| DF1 | 0.8 s3 | Drive levels at the two thresholds, 2 points of margin going down, Missing drives skipped | T65-01, T65-04, T65-12 |
| DF2 | 0.8 s3 | `drive-filling`, `drive-full`, `drive-space-ok`, and the first reading counts as from `ok` | T65-02, T65-03, T65-07, T65-09, T65-12 |
| DF3 | 0.8 s3 | Counts, not names, in the drive events | T65-05 |
| DF4 | 0.8 s3 | `DriveWarnPercent` and `DriveFullPercent`: 50 to 99, warn below full, documented | T65-06, T65-10, T65-12 |
| DF5 | 0.8 s3 | The Storage bar colors from the server's level | T65-08 |
| RL1 | 0.10 s2, s10 | The `Role` setting: `'Server'` (default) or `'Workstation'`, any case; else exit 2 | T90-01, T90-02, T90-03, T90-14 |
| RL2 | 0.10 s2 | The Workstation runs no server-only readers (Processes, the tracer); their settings validated, then ignored, with a line | T90-02, T90-06, T90-07, T90-10 |
| RL3 | 0.10 Q4, s10 | `DisplayName`: `''` = SRRVRR on the Server, the computer's name on the Workstation; else 1 to 32 characters | T90-04, T90-05, T90-12, T90-14 |
| RL4 | 0.10 s2, s11 | `/stats` has `hostName` and `role`; the Server's `/stats` is v0.8.0's plus those two only | T90-08, T90-09 |
| RL5 | 0.10 s1 | The page picks its cards by role; the Server's page is unchanged | T90-11, T90-13, T90-17 |
| VG1 | 0.10 s3 | Shared video memory every second, and the two video memory history lines | T91-01, T91-15, T91-16, T91-19 |
| VG2 | 0.10 s3 | The spill rule: 95% and 1 GB for 10 s to start, below 90% or 0.5 GB for 30 s to end | T91-02, T91-03, T91-04 |
| VG3 | 0.10 s3 | Power, clocks, fan and throttle reasons from the one nvidia-smi call; the field prefix chosen once; `[N/A]` left out | T91-05, T91-06, T91-07, T91-08, T91-09, T91-16 |
| VG4 | 0.10 s1, s3 | The Video memory tile, the GPU line and its badge | T91-12, T91-13, T91-18 |
| MM1 | 0.10 s4 | Committed of the commit limit (amber at 90%) and paging from disk | T92-01, T92-07, T92-08, T92-09, T92-12 |
| MM2 | 0.10 s4 | The WSL VM's memory against its cap from `.wslconfig` (or half of RAM), read every 60 s | T92-02, T92-03, T92-07, T92-11, T92-12 |
| TP1 | 0.10 s5 | Top programs: the top 5 by video memory and by RAM, grouped by name, at most 8 rows, every 5 s | T92-04, T92-05, T92-06, T92-07, T92-08, T92-10, T92-12, T92-14 |
| AS1 | 0.10 s6 | The AI server boundary: two GETs on `127.0.0.1`, 2 s timeout, 256 KB cap, no relay, no WSL | T93-03, T93-04, T93-05, T93-13, T93-14 |
| AS2 | 0.10 s6 | Only the kept fields leave the reader; nothing else from the replies | T93-06, T93-07, T93-14 |
| AS3 | 0.10 s6 | The states: off, starting, idle, working, not answering, unknown; the one-miss hold; the VM rule | T93-08, T93-09, T93-13, T93-14 |
| AS4 | 0.10 s6 | Job timing: "for N min", and last done after at least 60 s of work | T93-10 |
| AS5 | 0.10 s10 | The `ComfyUi` setting: up to 4 entries, names and ports checked; ignored with a line on the Server | T93-01, T93-02 |
| AS6 | 0.10 s1, s6 | The AI server card and its WSL VM row | T93-15, T93-19 |
| AL1 | 0.10 s7 | The four new event types: severity, banner, logged | T91-10, T91-11, T93-11, T93-12 |
| AL2 | 0.10 s7 | `ai-job-done` once per batch | T93-11 |
| AL3 | 0.10 s7 | The new banner texts | T91-14, T93-16 |
| SB1 | 0.10 s8 | New cards render from one host's `/stats` passed in, into the element given | T92-10, T93-15 |
| WB1 | 0.10 s13 | The Workstation budgets against #90's workstation baseline | T90-16, T91-17, T92-13, T93-18 |
| AD1 | 0.10 s12 | The new startup log lines | T90-06, T90-14, T91-16, T92-12, T93-02, T93-17 |
| DH1 | 0.11 s1 | The lines, and the 10-second maximum | T100-01, T100-02, T100-03, T100-21 |
| DH2 | 0.11 s1 | A failed source is a gap, never 0 | T100-02, T102-04 |
| DH3 | 0.11 s2 | The store, the merge and the clock | T100-04, T100-05, T100-06, T100-07, T100-14 |
| DH4 | 0.11 s2 | The hourly files and their bounds | T100-11, T100-12, T100-13, T100-14, T100-16, T100-23, T100-26, T100-27 |
| DH5 | 0.11 s2 | Loading after serving | T100-15, T100-23, T100-27 |
| DH6 | 0.11 s3 | `/history` ranges | T100-08, T100-09, T100-10, T100-18, T100-19, T100-20 |
| DH7 | 0.11 s1, s5 | The 15-minute store gains the lines, and rollback stays safe | T100-17, T100-21, T100-24, T103-01 |
| DH8 | 0.11 s1, s2 | No names on disk | T100-21, T100-22 |
| DG1 | 0.11 s4 | The range buttons | T101-01, T101-02, T101-07, T101-08 |
| DG2 | 0.11 s4 | Zoom and the hover readout | T101-03, T101-04, T101-08 |
| DG3 | 0.11 s4 | Live updates in a range | T101-05, T101-06 |
| DW1 | 0.11 s4 | The markers | T102-01, T102-07, T102-09, T102-10 |
| DW2 | 0.11 s4 | The summary line | T102-02, T102-03, T102-04 |
| DW3 | 0.11 s1, s4 | The new lines and the Activity graph | T102-05, T102-06, T102-08, T102-10 |
| DR1 | 0.11 s5 | The rollback | T103-01 |
| PT1 | 0.11 (#107) | A test copy uses only ports 8190 to 8199 | T107-01, T107-03, T107-04, T107-08 |
| PT2 | 0.11 (#107) | A taken port is a refusal: exit 3 and a plain line | T107-02, T107-03, T107-05, T107-06 |
| PT3 | 0.11 (#107) | The port ranges are documented | T107-07 |
| VP1 | Valheim players (post-0.11) | A join and a leave are found in Valheim's console log, with the character name and Steam ID | T110-01, T110-02, T110-03, T110-04, T110-05 |
| VP2 | Valheim players (post-0.11) | The log is followed from its end, whole lines only, and survives a restart of Valheim | T110-06, T110-07, T110-08 |
| VP3 | Valheim players (post-0.11) | The Discord message shows name, Steam ID and time, and cannot ping anyone | T110-09, T110-10, T110-12 |
| VP4 | Valheim players (post-0.11) | `DiscordWebhookUrl` is validated and empty means off | T110-11 |
| VC1 | Valheim buttons (post-0.12) | `POST /valheim` starts or stops only Valheim, through the server apps' scripts | T111-02, T111-03, T111-07, T111-11, T111-12 |
| VC2 | Valheim buttons (post-0.12) | A token, the Maintenance guard and a 404 when off protect it | T111-04, T111-05, T111-06, T111-10 |
| VC3 | Valheim buttons (post-0.12) | One run at a time, a rate limit, and plain failures | T111-08, T111-09 |
| VC4 | Valheim buttons (post-0.12) | The page's buttons say plainly what happened | T111-01 |
| VP5 | General Discord notices (post-0.12) | Warnings and flags go to the general channel, Valheim ones to the Valheim channel, none during Maintenance | T110-13 to T110-16, T131-01 |
| RA1 | Remote access (post-0.12) | A reverse proxy's name, listed in `AllowedHostNames`, passes the Host check on its own, and nothing else changes | T112-01, T112-02, T112-04 |
| RA2 | Remote access (post-0.12) | The same name passes the Origin check over https, for the POST routes | T112-03 |
| RA3 | Remote access (post-0.12) | `AllowedHostNames` is validated, up to 8 plain DNS names | T112-05 |
| MT1 | Movable tiles (v1.0.0) | A saved layout is repaired, never trusted; a bad one gives today's page; a tile a later version adds lands at its default place | T113-01, T113-02, T113-03, T154-01 |
| MT2 | Movable tiles (v1.0.0) | Tiles can be moved, resized (half or wide) and hidden, and the tray lists the hidden ones | T113-04, T113-05, T113-06, T113-10 |
| MT3 | Movable tiles (v1.0.0) | The layout is kept per browser and survives blocked storage | T113-07 |
| MT4 | Movable tiles (v1.0.0) | Every tile has an id; the way back can't be hidden; the readings' own hide is separate | T113-08, T113-09, T113-13 |
| MT5 | Movable tiles (v1.0.0) | The editor works on a phone and a PC and survives the AI and Top programs tiles being redrawn | T113-11, T113-12 |
| IC1 | The mark (v1.0.0) | One original mark, drawn from a script, in every size the page, phone and Windows need | T114-01 to T114-03, T114-10 |
| IC2 | The mark (v1.0.0) | The tab shows the mark and `/favicon.ico` is served, nothing else widened | T114-04, T114-05 |
| IC3 | The mark (v1.0.0) | A phone can add SRRVRR to its home screen with the page's name | T114-06, T114-07, T114-09 |
| IC4 | The mark (v1.0.0) | A Desktop and Start-menu shortcut with the icon, written only on request | T114-08, T114-09 |
| GI1 | Graph ID (after v1.0.0) | The box lists each graph's own values, written as the top readout writes them, leaving out missing ones | T124-01, T124-02, T124-05 |
| GI2 | Graph ID (after v1.0.0) | The box sits beside the hover line on every graph and stays on the canvas | T124-03, T124-04 |
| CC1 | Side by side (v1.2.0) | With no peer the page is exactly v1.1.0's | T128-20, T128-30 |
| CC2 | Side by side (v1.2.0) | Every card, graph and buffer belongs to one machine's view | T128-21, T128-22 |
| CC3 | Side by side (v1.2.0) | Two views share only the time view, the layout and sound | T128-22 |
| CC4 | Side by side (v1.2.0) | A view's requests go to its own base URL | T128-21 |
| SB1 | Side by side (v1.2.0) | Two columns, this machine first, each with its own header | T128-31 |
| SB2 | Side by side (v1.2.0) | Range, zoom and Back apply to both columns | T128-23, T128-32 |
| SB3 | Side by side (v1.2.0) | The hover shows the same moment on every graph of both columns | T128-32 |
| SB4 | Side by side (v1.2.0) | One column at a time below 900 px, with a remembered switch | T128-24, T128-33 |
| SB5 | Side by side (v1.2.0) | Banners and sound from both machines, the peer's named | T128-25, T128-34 |
| SB6 | Side by side (v1.2.0) | Maintenance and Valheim controls only in the serving copy's column | T128-26, T128-34 |
| SB7 | Side by side (v1.2.0) | An unreadable peer is named, retried every 5 s, and never disturbs the local column | T128-27, T128-35 |
| SB8 | Side by side (v1.2.0) | One layout for both columns; full-width tiles in two columns | T128-28, T128-33 |
| PA1 | Side by side (v1.2.0) | `PeerUrl` is empty or one checked address | T128-01 |
| PA2 | Side by side (v1.2.0) | `PeerOrigins` is up to 8 checked origins | T128-02 |
| PA3 | Side by side (v1.2.0) | Listed origins may read `/stats`, `/history`, `/events` | T128-03, T128-04 |
| PA4 | Side by side (v1.2.0) | The preflight for those routes is answered for listed origins only | T128-05 |
| PA5 | Side by side (v1.2.0) | No CORS header on POST routes, page files or the manifest | T128-04, T128-06 |
| PA6 | Side by side (v1.2.0) | The Host check runs first, unchanged | T128-06 |
| PA7 | Side by side (v1.2.0) | `/stats` carries `peerUrl` when set | T128-07 |
| PA8 | Side by side (v1.2.0) | The README and example config explain side by side over Tailscale https | T128-08, T128-36 |
| AL1 | Alerting (#133) | A problem that ended is a green OK, SRRVRR stopping is a warning, and ended problems go to the channel of the problem | T133-01, T133-02, T133-06 |
| AL2 | Alerting (#133) | Discord notices carry the logo and name the cause of a failed reading | T133-03, T133-04, T133-08 |
| AL4 | Alerting (#133) | SRRVRR or Valheim ending without anyone asking is an Error; asked for, a warning | T133-09 to T133-14 |
| AL3 | Alerting (#133) | A banner on the page closes after 15 minutes | T133-05, T133-07 |
| GC1 | Game card (v1.4.0), 2 | A game is spotted by Steam's own running mark, and its folder and processes are found from Steam's library files | T140-02 to T140-06, T140-08, T140-13, T140-23 |
| GC2 | Game card (v1.4.0), 2 | A session runs from the game's earliest process start until Steam's mark clears or no process is left; a launcher exiting does not end it | T140-07, T140-08 |
| GC3 | Game card (v1.4.0), 3 | The game's CPU, cores, RAM, GPU and video memory are summed over its own processes by process id | T140-09 to T140-11 |
| GC4 | Game card (v1.4.0), 1, 9 | The Game card shows one row per running game, escapes the name, and is hidden without games (also from an older peer) | T140-14 to T140-18 |
| GC5 | Game card (v1.4.0), 8 | `/game-art` serves only a validated app's own icon (40-hex .jpg, at most 64 KB) from Steam's picture cache, and nothing else | T140-19 to T140-22 |
| GC6 | Game card (v1.4.0), 7 | `game-start` and `game-stop` are logged info events with no game name or Steam app number | T140-01, T140-12 |
| GF1 | FPS (v1.4.0), 4 | RivaTuner's shared memory is opened read-only and trusted only when its header adds up | T141-01 to T141-03, T141-09, T141-10 |
| GF2 | FPS (v1.4.0), 4 | FPS, frame time, resolution and the 60-second 1% low are worked out from the slot and its frame-time ring | T141-04 to T141-07, T141-11 |
| GF3 | FPS (v1.4.0), 4 | The FPS state is `ok`, `off` (RivaTuner not running, and it recovers without a restart) or `waiting` | T141-08, T141-09, T141-12 |
| HB1 | Held back (v1.4.0), 5 | One badge: video memory, then throttled, GPU, CPU, from the game's busiest thread and the GPU readings | T142-01 to T142-03, T142-06, T142-07 |
| HB2 | Held back (v1.4.0), 5 | A badge shows after two passes in a row and clears after two passes without it | T142-04, T142-05 |
| AO1 | AI card on demand (v1.4.0), 6 | The AI card shows only while an entry is not Off, and the WSL VM line moves to the Memory hover when it is hidden | T143-06 to T143-08 |
| AO2 | AI card on demand (v1.4.0), 7 | `game-ai-vram` fires once per game session when the AI server holds 1 GiB for 10 s while a game runs | T140-01, T143-01 to T143-04 |
| AO3 | AI card on demand (v1.4.0), 7 | `game-start`, `game-stop` and `game-ai-vram` never go to Discord | T143-05 |
| GW1 | Game card (v1.4.0), 14 | The budgets hold with no game and with a game running | T140-24 |
| GS1 | Game graphs (v1.5.0), D1 | The fast sampler keeps a 60-sample ring for each running game, with its own key, rounding and fps rule, and it is never saved | T150-01 to T150-04, T150-06 |
| GS2 | Game graphs (v1.5.0), D2 | Each game in `/stats` carries `trend` (five equal-length arrays of numbers or null) and it survives the JSON depth | T150-05, T150-07 |
| GS3 | Game graphs (v1.5.0), D3 | The page draws a tile and graph for each number and the FPS high and low as text (scales, gaps, hover box, hostile peer data) | T150-08 to T150-14 |
| GS4 | Game graphs (v1.5.0), D4 | The budgets hold with the graphs and a game running | T150-15 |
| WG1 | Game graphs width (v1.6.0), D1 | The tiles share the card's width, 2 x 2 under 520 px, and redraw on a width change | T157-04 |
| WG2 | Game graphs width (v1.6.0), D1 | Each graph is drawn at its tile's measured width (48 to 2000, else 96) and 32 px tall, redrawn only on a 2 px change | T157-01 to T157-03 |
| WI1 | Window icon (v1.6.0), D2 | SRRVRR sets its visible console window's icon to the mark, leaves a hosted or missing window alone, and never throws | T158-01 to T158-04, T158-06 |
| WI2 | Window icon (v1.6.0), D2 | One call at startup before the first step, logged, with no new step | T158-05 |
| BI1 | Bookmark icons (v1.6.0), D3 | Icons and the manifest are cacheable for a day; the page, its code and the live data stay no-store | T159-01, T159-02, T159-04 |
| BI2 | Bookmark icons (v1.6.0), D3 | The page lists the 16, 32 and 48 pixel favicon.ico | T159-03 |
| SC1 | SRRVRR Control (v1.6.0), D4 | Start, Restart and Stop act on the copy in their own folder and report each step | T160-06 to T160-08 |
| SC2 | SRRVRR Control (v1.6.0), D4 | The status names this folder's copy, a stopped copy, or another copy on the port | T160-05, T160-08 |
| SC3 | SRRVRR Control (v1.6.0), D4 | On the Workstation role Start installs a newer GitHub release first; never on the Server role | T160-01, T160-02, T160-06, T160-08 |
| SC4 | SRRVRR Control (v1.6.0), D4 | An install keeps the settings, history, logs and sensor files, backs up what it replaces, keeps 3 backups and checks every file's SHA-256 | T160-03, T160-04, T160-08 |
| SC5 | SRRVRR Control (v1.6.0), D4 | Stop uses SRRVRR's own clean stop and waits for the copy to end | T160-07, T160-08 |
| SC6 | SRRVRR Control (v1.6.0), D4 | It ships with a shortcut and the README's SRRVRR Control and Recovery sections | T160-09 |
| BN1 | Banners (v1.6.0), D5 | A banner closes 15 minutes by the clock after it was first shown, or 60 minutes after it arrived; a pushed-out banner stops its timer | T162-01, T162-02, T162-04, T162-05 |
| BN2 | Banners (v1.6.0), D5 | A Clear all button while 2 or more banners show | T162-03, T162-05 |
| GL1 | Stopped game (v1.6.0), D6 | A stopped game stays 75 s of the host's clock with its numbers at 0 and its graphs winding down, then goes; a restart, another host or an older reading drops it | T171-01 to T171-03 |
| CS1 | Click-to-select (v1.6.0), D7 | SRRVRR turns QuickEdit off on its console input, keeping the other mode bits, and never throws | T173-01 to T173-03, T173-05 |
| CS2 | Click-to-select (v1.6.0), D7 | One call at startup before the first step, logged, with no new step | T173-04 |
| GN1 | GPU name (v1.6.0), D8 | A Workstation's GPU tile with readings shows the card's name, then the readings with the clock as now / max; otherwise one line as before | T91-13, T175-01 to T175-06 |
| GC1 | GPU clock colours (v1.6.0), D9 | The stock top clock is learned once per card and kept; the clock is yellow from 98% of it, red above it, with a fire emoji from 105%, the stock top on hover; nothing without it | T176-01, T176-02, T176-04 to T176-08 |
| GC2 | GPU clock colours (v1.6.0), D9 | Startup learns it in the Workstation nvidia-smi probe, logs it and publishes `gpuClockStock` | T176-03 |
| VB1 | Memory busy (v1.6.0), D10 | The Workstation's nvidia-smi call reads the memory busy percent and the Video memory tile shows it after the shared memory | T91-05, T177-01 to T177-03 |
| SR1 | Session reports, D6 | A read-only recorder for one evening on the server, with players, names and addresses as numbers | T181-01 to T181-03, T181-40, T181-52 |
| SR2 | Session reports, D5 | Every player is announced under their own name: after a death, with a shared name, and after SRRVRR restarts | T181-04, T181-06, T181-07, T181-10, T181-41, T181-49, T181-50 |
| SR3 | Session reports, D5 | Valheim going down with players online is one message, and a stop the host asked for is not a fault | T181-05, T181-08, T181-09, T181-11, T181-42 to T181-44, T181-51, T181-53 |
| SR4 | Session reports, D3 | Each session is rated by one table of limits, says why, and changes only when something new is known | T181-12 to T181-21, T181-45 to T181-47 |
| SR5 | Session reports, D4 | The report says the rating, why, and what was not measured, in the design's words, and can be turned off | T181-22 to T181-25, T181-28, T181-48 |
| SR6 | Session reports, D4 | One message for each session, edited when something changes; a failed send edits nothing; nobody can be pinged | T181-26, T181-27, T181-29, T181-30 |
| SR8 | Session reports, D2, D5 | The budgets hold with players online, and no player's name reaches a file | T181-38, T181-39 |

**Coverage of this table:** 266 requirement rows (135 for v0.7.0, 16 for v0.8.0, 24 for v0.10.0, 18 for v0.11.0, 4 for the Discord notices, 4 for the Valheim buttons, 3 for remote access, 5 for movable tiles, 4 for the icons, 2 for Graph ID, 4 for alerting, 15 for the Game card, 4 for the game graphs, 21 for v1.6.0, 7 for session reports); every one has at least one test id. Automated tests exist for
all but B8, M8 (the accepted risk), S13 (the loss on a closed window), the three-in-a-row switch in Q2, the habit
in Q3, the release ordering in Q5, and the launcher's own log in DEP3: those are UAT or owner decisions, as noted.

## 8. Test data, environments and running the tests

### 8.1 Test data

- **All test data is generated or committed fixtures** (section 4.2): made-up names, titles and addresses only
  (documentation ranges and private examples), arbitrary drive letters, no paths, share names or account names from
  the owner's machines. `Test-NoPrivateInfo.ps1` runs over `tests\` too.
- **Canary words** for the privacy tests are fixed strings that can't occur by chance (for example
  `ZZCANARY-PLAYER-7Q`), listed once in `TestHelpers.psm1`.
- **Time:** unit tests use the fake clock at a fixed start (a date with no daylight-saving change in the next 31
  days); the daylight-saving tests set a start just before a change in a named time zone, passed in, not taken from
  the machine.
- **Large data** (oversize files, 5,000 events, 31 days of logs) is generated at test time into temp folders, not
  committed.
- **The v0.6.0 baseline** comes from the repo itself (`git show v0.6.0:SRRVRR.ps1` and a test build of the tag),
  so no capture from the live server is needed. If the tag name differs, `Parity.Tests.ps1` reads it from one
  variable at the top.

### 8.2 Environments

| Environment | Who | Elevated | What runs there | Never |
|---|---|---|---|---|
| The dev PC (a client PC) | Builder | No | Static, Unit, Integration, JS (if Node is installed), Smoke on random free ports, Perf on a test build on port 8091 | Elevated tests, firewall changes, anything under the live install, the live stop event |
| The server, test build | Owner | No (an elevated test copy only for the UAT steps that need it, by the owner) | UAT and the budget measurements (`Measure-SRRVRR.ps1`) on port 8091, from its own folder, with its own config and data folder | Touching the live copy's folder, config, data folder, firewall rules or stop event |
| GitHub-hosted Windows runner | CI | Yes (throwaway machine) | Everything automated, including `Elevated`; Perf informational | Reaching any of the owner's machines; secrets (none are needed) |

### 8.3 Running locally

The owner installs the pinned versions once, for their own account, side by side with the built-in Pester 3.4
(which stays, since Windows uses it):

```powershell
Install-Module Pester -RequiredVersion <x> -Scope CurrentUser -SkipPublisherCheck -Force
Install-Module PSScriptAnalyzer -RequiredVersion <y> -Scope CurrentUser -Force
```

Then, from the repo root, in Windows PowerShell 5.1:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1                # static, unit, integration
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1 -Smoke         # plus smoke on test builds
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1 -Coverage      # plus out\coverage.xml
powershell -NoProfile -ExecutionPolicy Bypass -File tools\New-TestBuild.ps1 -Ref <branch> -Destination <test folder> -Port 8091
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Measure-SRRVRR.ps1 -BaseUrl http://localhost:8091 -Folder <test folder>
```

`Invoke-Checks.ps1` starts with `Import-Module Pester -RequiredVersion <x>` (the same pinned version as CI); if
it's missing it says how to install it and exits 2, so Pester 3.4 is never used by mistake. To run one file while
writing tests: `Import-Module Pester -RequiredVersion <x>; Invoke-Pester tests\History.Tests.ps1 -Output Detailed`.

Keep test folders short (for example a folder directly under the temp folder) because paths over 260 characters
fail on these machines; `New-TestBuild.ps1` and `Test-PathLength.ps1` check it.

### 8.4 Runtime budget

| Run | Target | Notes |
|---|---|---|
| Static | 10 s | Includes compiling the `Add-Type` blocks in one child process |
| Unit | 30 s | About 140 tests; no sleeps; fake clock |
| Integration | 60 s | Real listener, files, runspaces; `Wait-Until` with short timeouts |
| **Default local run (the three above)** | **under 2 minutes** | What the builder runs before every push |
| Smoke | about 3 minutes | Each copy needs up to 20 s to start; copies started in parallel where tests don't depend on each other |
| Elevated (CI) | 30 s | |
| Perf quick / soak | 2 min / 60 min | The soak only before a release (T50-56) |

`Invoke-Checks.ps1` prints each level's time; a level over its target by more than 50% is reported in the summary
so slow tests get noticed and fixed.

### 8.5 Flake policy

- **No timing by sleeping.** Unit tests use the fake clock; integration and smoke tests wait with `Wait-Until`
  and a timeout, and assert on state, not on elapsed time. Budget thresholds live only in Perf.
- **Isolation:** every test that writes uses its own temp folder and its own free port; every started process is
  tracked and killed in `AfterAll` (only processes whose command line points into that test's folder).
- **No retries in Unit or Integration.** Smoke and Perf may retry once, and a retried pass is reported as "flaky"
  in the summary.
- **A flaky test** (failed then passed on the same commit) gets an issue the same day and the `Flaky` tag, which
  keeps it running but non-blocking; it's fixed or deleted before the next release. A quarantined test still
  counts in coverage only if it passes.
- **Elevated tests** clean up what they created (rules, shares, events) even on failure, in `AfterAll`; the
  runner is thrown away anyway.

## 9. Risks and open questions

### 9.1 Risks

| Risk | Effect | Mitigation in this plan |
|---|---|---|
| Logic stays in `SRRVRR.ps1` or in runspace scriptblocks | Coverage can't reach it; the 100% target becomes meaningless | Rules in section 3; the function allow list in `Static.Tests.ps1`; review against the gap table |
| Ctrl+C on Windows PowerShell 5.1 with `-File` may end the script before a clean path can run (a `CancelKeyPress` handler can't run PowerShell code on its own thread) | S10 (exit 0, "stopped: Ctrl+C") may need `[Console]::TreatControlCAsInput` and reading keys in the request loop | T48-57 is a smoke test on a real console, early in #48; if it fails, the design changes before the rest is built |
| A full SRRVRR start may behave differently on the CI runner (no GPU, different counters, no Plex or Valheim, ETW on a VM) | Smoke and Elevated tests fail for reasons unrelated to the change | A spike in #47: start a test build on the runner and record what differs; tests that need hardware read capability flags from `/stats` and skip with a reason |
| Elevated tests are only as good as the runner | The firewall, share, ACL and ETW paths are never run on the server before UAT | UAT steps in `docs\uat\48-running-safely.md` cover them on the owner's machine with a test copy |
| Shared CI hardware | Perf numbers are noisy | Perf is informational on CI; budgets are judged on the owner's machine |
| Pester's coverage counts only the test runspace | Code called only from runspaces looks uncovered | All module functions are called directly by unit tests; integration tests prove the runspace wiring |
| `Host` allowlist (421) breaks a `/stats` reader that uses another name (an alias, a different DNS name) | A monitoring check on another machine stops working | DEP1 in the README (#51); T47-39; the owner checks their own readers during UAT 47 |
| Permissions fix on the live data folder removes write access the owner relied on | Manual cleanup or editing of logs needs an elevated prompt | Documented (T51-05); UAT 48 confirms the owner can still read |
| Long paths | Test folders under deep temp paths fail | Short temp roots; `Test-PathLength.ps1`; `New-TestBuild.ps1` refuses long destinations |
| Local Node not installed | JS tests run only in CI | Accepted; `Invoke-Checks.ps1` says "skipped: node not found" so it's visible |

### 9.2 Open questions for the owner

| Id | Question | Plan's proposal (what the tests pin until answered) |
|---|---|---|
| OQ1 | The spec's file table lists five modules. Extracting the rest of the logic needs `Settings.psm1`, `Control.psm1` and `Platform.psm1` too, and the two C# exception classes need one home both `SRRVRR.ps1` and the tests can compile. OK to add them to the spec's table? | Add the three modules; put the exception classes in `Settings.psm1` (compiled on import, guarded so a second import doesn't recompile) |
| OQ2 | How does a copy know it's a test copy (for its firewall names and group)? The spec says "by its folder" for `-Stop`, but not how the copy itself decides | `New-TestBuild.ps1` writes a marker file (`TESTBUILD.txt`) and a copy with that file is a test copy; the boot launcher never sees it because it only runs the live folder |
| OQ3 | UAT says "refresh the page on two PCs", but an unelevated test copy listens on `localhost` only | Two browsers on the server for routine UAT; an elevated test copy (with its own test rules) only for the UAT steps that need another PC |
| OQ4 | `Host` allowlist details: a full DNS name with a trailing dot, IPv6 zone ids, an address the machine gains after start (DHCP change) | Trailing dot refused; zone ids stripped before comparing; the list is rebuilt once a minute in the slow sampler |
| OQ5 | Cleanup boundary: is a file dated exactly `LogRetentionDays` days ago kept or deleted? | Deleted (today counts as day 1) |
| OQ6 | Crash-log line format | `yyyy-MM-ddTHH:mm:ss.fff+hh:mm LEVEL source: message`, one line per entry, newlines escaped |
| OQ7 | `history.json` whose newest reading is in the future (clock stepped back) | Ignored like a stale file, not renamed |
| OQ8 | A damaged or oversize `maintenance.json`: renamed `.bad` like history? | Yes, renamed `maintenance.json.bad`, Maintenance off, one error line |
| OQ9 | `/events` with no `days`, and the page's own request when `LogRetentionDays` is under 31 (the page asks `days=31`, which would get 400) | Missing `days` is 400; `/stats` (or the page) uses `min(31, LogRetentionDays)`, so the Flagged list keeps working when retention is shorter. Needs one line in the spec |
| OQ10 | A test build pointed at the live data folder: the live copy (elevated) has made the folder unwritable for others, so the test copy might see "read-only" and fall back instead of refusing | Check the lock first: opening `state\srrvrr.lock` gives a sharing violation while the live copy holds it, which is a refusal (exit 3) even when the folder is also read-only. T48-17 gets a second case with the folder read-only |
| OQ11 | `?since=` when more than 50 events are newer: the 50 just after the id (the page catches up over a few polls) or the newest 50? And is an id that has aged out of the 200 in memory "unknown"? | The 50 just after the id, with `eventsTruncated: true`; an id older than everything in memory is unknown (newest 50) |
| OQ12 | Maintenance rate limit counters: kept in memory only (reset on restart), and does "60 a day" reset at local midnight? | In memory; resets at local midnight |
| OQ13 | Which exact Pester 5 and PSScriptAnalyzer versions to pin | The newest stable 5.x and 1.x at the time #47 is built, written once at the top of `Invoke-Checks.ps1` and in the workflow |
| OQ14 | Branch protection: will the owner turn the checks into required status checks after three green PRs in a row? | Yes; `out\summary.md` reports the streak so the moment is clear |

**Smaller pinned values** (no question needed unless the owner disagrees): `tickMs` is `null` before the first
tick; memory is stored in history as a percentage of total RAM; history numbers keep 3 decimals; a stale
`history.json` is left as it is (not renamed); suppression windows are measured from the last kept event; the
query-recovered case logs a "back" event; a new drive appearing raises no event; a refused Maintenance change is
counted in one log line per minute.
