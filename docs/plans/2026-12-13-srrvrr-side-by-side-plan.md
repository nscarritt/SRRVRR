# Side by Side Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One page shows the server and the dev PC side by side, read over https with CORS for listed origins, after the
older cards are converted to draw one machine into one column.

**Architecture:** The server adds two settings (`PeerUrl`, `PeerOrigins`), CORS headers on three GET routes and a
preflight answer. The page is restructured so a "machine view" owns one machine's buffers, cursors and DOM; the page
keeps the header controls, one shared time view, the layout and sound. Side by side then makes a second view for the
peer.

**Tech Stack:** Windows PowerShell 5.1 modules and Pester (local and CI); plain JavaScript in `web\` with `node --test` in
`tests\js` (Node is not installed locally: JS tests run only in CI, on the draft PR); the built-in browser for UAT on test
copies (ports 8190-8199).

**Spec:** `docs\specs\2026-12-13-srrvrr-side-by-side-design.md` (approved 2026-12-13). Test ids: core test plan section
6.25 (T128-01 to T128-36), traced in section 7 (CC1-CC4, SB1-SB8, PA1-PA8).

## Global Constraints
- ASCII only in every file (`tools\Test-Ascii.ps1`); no third-party code; no new outbound connection from SRRVRR.
- Every Pester `It` and JS test name starts with a T-id defined in test plan section 6 and traced in section 7.
- With `PeerUrl` empty the page is exactly v1.1.0's (CC1): no new request, no visible change.
- CORS only for GET `/stats`, `/history`, `/events` and their preflight, only for an exactly listed origin; never `*`,
  never credentials, never on a POST, the page files or the manifest. The Host check runs first, unchanged.
- `/stats` fields are only added (`peerUrl`), never changed (1.0 API freeze; the v0.6.0 shape test must pass).
- Commit with `git -c user.name=nscarritt -c user.email=42614071+nscarritt@users.noreply.github.com commit ...`, message
  ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Stage files by path; never `git add -A`.
- Before each commit: `powershell -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1` (say plainly that the JS
  check is skipped locally).
- Never touch `SRRVRR.config.psd1`, the live install (`C:\ServerApps\SRRVRR`) or ports 8090-8099.

## Review Focus
- A peer that hangs (no answer) rather than refusing: the peer's fetch must time out (8 s, `AbortController`) so its
  column reports it and the local column never waits on it (Task 3, T128-27 plus T128-35).
- An Origin that differs only by case of the host, a trailing slash or a default port (`:443`): only the case
  difference is accepted (Task 1, T128-03).
- The peer's events arrive with ids from its own store: the peer's `since` cursor must never be mixed with the local one
  (Task 2, T128-22).
- The peer runs an older SRRVRR (before v1.2.0) with no CORS: the column shows the same "can't read" message, never an
  error or a blank page (Task 3, T128-35).
- Drag-zoom started in the peer column: the zoom window comes from that column's range view but applies to both
  (Task 3, T128-32).

---

### Task 1: Peer access on the server (PA1-PA8)

**Agent:** sonnet, in its own git worktree (runs alongside Task 2).

**Files:**
- Modify: `modules\Settings.psm1` (defaults `PeerUrl = ''`, `PeerOrigins = @()`; checks in `Test-SrrSettings`),
  `modules\Web.psm1` (`Get-CorsHeaders`, CORS in `Invoke-SrrRoute`, the OPTIONS branch), `SRRVRR.ps1` (put
  `PeerOrigins` and `PeerUrl` into the web context hashtable; add `peerUrl` to the `/stats` doc in `Invoke-SrrRoute`
  when `Context.PeerUrl` is set), `SRRVRR.config.example.psd1` (both settings, commented, with a one-line meaning each),
  `README.md` (two rows in the settings table only; the Side by side section is Task 4).
- Test: `tests\Settings.Tests.ps1` (T128-01, T128-02), `tests\Web.Tests.ps1` (T128-03 to T128-07),
  `tests\Docs.Tests.ps1` (T128-08: the example config and the README table name both settings).

**Interfaces:**
- Produces: `Get-CorsHeaders([string]$Origin, [string]$Method, [string]$Path, [string[]]$PeerOrigins) -> [hashtable]`:
  `@{ 'Access-Control-Allow-Origin' = $Origin; Vary = 'Origin' }` when `$Method -ceq 'GET'`, `$Path` is `/stats`,
  `/history` or `/events`, and `$Origin` matches an entry (scheme, port and the rest exact; host case ignored); else
  `@{}`. Context keys `PeerOrigins` (string[]) and `PeerUrl` (string). `/stats` field `peerUrl` (string, absent when
  off).
- The preflight: `OPTIONS` on those three paths with a listed Origin and `Access-Control-Request-Method` exactly `GET`
  gives 204, empty body, headers `Access-Control-Allow-Origin`, `Vary: Origin`, `Access-Control-Allow-Methods: GET`,
  `Access-Control-Max-Age: 600`, plus the usual `X-Content-Type-Options` and `Cache-Control`. Every other `OPTIONS` stays
  405 with no CORS header. CORS headers are merged into the result's existing headers, never replacing them.

- [ ] **Step 1:** Write the failing Pester tests T128-01 to T128-08 with the inputs and expectations in test plan 6.25.
- [ ] **Step 2:** Run `Invoke-Pester` on the three files (as `Invoke-Checks.ps1` does). Expected: the new tests FAIL.
- [ ] **Step 3:** Implement the settings checks. `PeerUrl`: `''` or matching `^https?://(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+)(:\d{1,5})?$`,
  at most 200 characters. `PeerOrigins`: an array (a string is refused) of 0 to 8 entries, each matching the same
  pattern. Messages name the setting and give an example, as `AllowedHostNames` does.
- [ ] **Step 4:** Implement `Get-CorsHeaders`, the merge in `Invoke-SrrRoute` (after the Host check), the OPTIONS
  branch (before the `GET`-only check) and `peerUrl` in `/stats`.
- [ ] **Step 5:** Run `tools\Invoke-Checks.ps1`. Expected: all pass (JS skipped locally).
- [ ] **Step 6:** Commit "Side by side: PeerUrl, PeerOrigins and CORS for listed origins (#128)".

### Task 2: Card conversion (CC1-CC4)

**Agent:** opus, in the main checkout (alongside Task 1).

**Files:**
- Modify: `web\app.js`, `web\index.html`, `web\style.css`; `tests\js\*.test.js` only where a test names a DOM id;
  `tests\Page.Tests.ps1` and `tests\Static.Tests.ps1` only where they name an id that moves.
- Create: `tests\js\views.test.js` (T128-21, T128-22).

**Interfaces:**
- Produces (exported in `module.exports`):
  - `viewUrl(base: string, path: string): string` - `base` with any trailing `/` removed, then `path`; `''` gives
    `path` unchanged.
  - `newViewState(): object` - a fresh state for one machine: its line buffers (one `N`-long array per name in
    `LINES`), `lastSecMs`, `lastTs`, `wasDown`, `eventSince`, `serverLines`, `rangeData`, `rangeBusy`, `rangeFetchMs`,
    and the per-graph marker cache.
  - `viewRangeState(time: {range, zoom}, vs: object): object` - the argument `rangeFetchDue` takes, built from the
    page's time view and one view's state (T128-23 uses it in Task 3).
- Produces (page code, not exported): `makeView({base: string, root: Element, hdr: Element, local: boolean})` returning
  `{state, start(), render(s), drawGraphs(), hover(fraction|null)}`; the page keeps `views` (an array), `time`
  (`{range, zoom, hoverFraction}`), `layout` and the sound flag. Inside a view, elements are found with
  `root.querySelector('[data-k="name"]')` (a small `q(name)` helper per view); header fields (host, uptime, version,
  restart, status) with `hdr.querySelector` the same way. The tiles' markup is a `<template id="tiles">` cloned into
  `root`. Tiles keep `data-tile`. Any id that CSS or a test needs at page level (header controls, `range`, `editBar`,
  `toasts`, `tray`, `markTip`) stays an id.
- In this task the page makes exactly one view: `base ''`, `root` = `<main>`, `hdr` = the page header, `local: true`.

- [ ] **Step 1:** Write `tests\js\views.test.js`: T128-21 (`viewUrl('', '/stats') === '/stats'`;
  `viewUrl('https://dev.tail1234.ts.net', '/stats?since=5') === 'https://dev.tail1234.ts.net/stats?since=5'`; a base
  with a trailing slash gives one slash; `/history?range=1h` and `/events?days=2` likewise) and T128-22 (two
  `newViewState()`; pushing a reading, setting `eventSince` and `rangeData` on one leaves the other's arrays, cursor and
  range data as they were; the arrays are not shared objects). T128-20 needs no new test: it is every existing JS
  test still passing.
- [ ] **Step 2:** Move every per-machine global into the view state and every `$('id')` inside tiles to the view's `q`;
  move the tile markup into the template. Keep every pure function's signature; where one read a global, pass it in.
- [ ] **Step 3:** Run `tools\Invoke-Checks.ps1` (Pester page and static tests). Expected: pass.
- [ ] **Step 4:** Regression check in the built-in browser: build a test copy of this branch on 8191 and one of v1.1.0
  (`-Ref 809e96e`, not yet tagged) on 8192 with `tools\New-TestBuild.ps1`, start both, and compare Live, 15m, 1h, 6h, 24h,
  hover with the value boxes, drag-zoom and Back, Edit layout (move, resize, hide, Show, Reset), Maintenance on and off,
  sound, and the browser console (no errors). Expected: the same. Stop both copies (by their process ids) afterwards.
- [ ] **Step 5:** Commit "Side by side: each machine's cards draw into its own view (#128)".

### Task 3: Side by side on the page (SB1-SB8)

**Agent:** opus, after Tasks 1 and 2 are merged into the branch.

**Files:**
- Modify: `web\app.js`, `web\index.html`, `web\style.css`.
- Create: `tests\js\sidebyside.test.js` (T128-23 to T128-28).

**Interfaces:**
- Consumes: `makeView`, `viewUrl`, `newViewState`, `viewRangeState` (Task 2); `/stats.peerUrl` (Task 1).
- Produces (exported):
  - `columnLayout(width: number, hasPeer: boolean, remembered: string|null): {two: boolean, shown: 'local'|'peer'}` -
    `two` when `hasPeer` and `width >= 900`; `shown` is `remembered` when it is `'local'` or `'peer'` and there is a
    peer, else `'local'`.
  - `columnFromStorage(storage): string|null`, `saveColumn(storage, c: string): void` - key `srrvrr.column`, storage
    errors swallowed like `saveRange`.
  - `bannerFor(e, hostName?: string)` - unchanged when `hostName` is absent; with it, the banner title is
    `hostName + ': ' + title`.
  - `peerMaintText(m, timeZone): string` - `''` unless `m && m.on`; else `'Maintenance on until ' + fmtTime(m.untilMs,
    timeZone)`.
  - `peerDownText(peerUrl: string, pageOrigin: string): string` - exactly
    `"Can't read " + peerUrl + ". Check that SRRVRR is running there and that its PeerOrigins lists " + pageOrigin + "."`
  - `pollDelayMs(failures: number): number` - `500` when `failures` is 0, else `5000`.
  - `shownTileSize(size: string, two: boolean): string` - `'wide'` when `two`, else `size`.
- Behaviour: on the first local `/stats` with `peerUrl`, the page adds `<div id="cols">` with two columns (each a header
  from a `<template id="colhead">` plus a tile root) and a second view (`base` = `peerUrl`, `local: false`); the local
  header fields move into the first column header; Maintenance and Valheim stay with the local column only. The peer
  view fetches with an 8 s `AbortController` timeout and polls with `pollDelayMs`. Hover sets `time.hoverFraction` and
  every view draws its overlay at that fraction; zoom from any column sets `time.zoom` for all. Below 900 px the switch
  (`<div id="colSwitch">`, two buttons named by each machine's `hostName`) shows one column; the hidden one still polls.
  Edit handles only in the local column; `applyLayout` orders tiles in every column.

- [ ] **Step 1:** Write `tests\js\sidebyside.test.js` with T128-23 to T128-28 as in test plan 6.25, using the exact values
  above (widths 375, 899, 900, 1400; the exact `peerDownText` string; `pollDelayMs(0) === 500`, `pollDelayMs(1) === 5000`,
  `pollDelayMs(9) === 5000`; `shownTileSize('half', true) === 'wide'`, `shownTileSize('half', false) === 'half'`).
- [ ] **Step 2:** Implement the pure functions, then the page behaviour.
- [ ] **Step 3:** Run `tools\Invoke-Checks.ps1`. Expected: pass.
- [ ] **Step 4:** Browser check: two test copies of this branch on 8191 and 8192, each with `PeerUrl` the other
  (`http://localhost:819x`), `PeerOrigins` the other's origin, different `DisplayName`s; check T128-31 to T128-35 at 1400 px
  and 375 px (`resize_window`), console clean; also the CC1 regression with `PeerUrl` empty. Stop both copies afterwards.
- [ ] **Step 5:** Commit "Side by side: the peer's column, shared time view and phone switch (#128)".

### Task 4: Docs and the UAT script (PA8)

**Agent:** sonnet, alongside Task 3 (touches only docs).

**Files:**
- Modify: `README.md` (a "Side by side" section after "Remote access with Tailscale", linked from the contents: Tailscale
  and `tailscale serve --bg <port>` on both machines; `AllowedHostNames` on each its own tailnet name; `PeerUrl` on each
  the other's `https://` address; `PeerOrigins` on each the other's `https://` address, plus `http://localhost:<port>` to
  open it locally; what the column says when it can't read the peer; that Maintenance and Valheim are only on their own
  machine's page), `CHANGELOG.md` (`## [Unreleased]`, **Added**: one entry for side by side naming both settings and
  #128).
- Create: `docs\uat\128-side-by-side.md` from `docs\uat\_template.md`, with T128-30 to T128-36 as numbered steps.

- [ ] **Step 1:** Write the three documents. **Step 2:** `tools\Invoke-Checks.ps1` passes (Docs tests, ASCII, links).
- [ ] **Step 3:** Commit "Side by side: README, changelog and UAT script (#128)".

### Task 5: Review, CI and UAT

- [ ] **Step 1:** Push the branch; open a draft PR (CI runs on pull requests); wait for the `checks` workflow; fix any
  JS failure (Node runs only there).
- [ ] **Step 2:** Whole-branch code review (opus): correctness against the spec and this plan, CC1 regressions, CORS
  security. Fix findings; re-run checks.
- [ ] **Step 3:** UAT agent (sonnet, built-in browser): run `docs\uat\128-side-by-side.md` T128-30 to T128-35 on test
  copies and report pass/fail with screenshots described. Fix and repeat until all pass. T128-36 is the owner's, after
  install.

---

## Self-review
- Spec coverage: CC1-CC4 Task 2 (T128-20 to T128-22, T128-30); SB1-SB8 Task 3 (T128-23 to T128-28, T128-31 to
  T128-35); PA1-PA7 Task 1 (T128-01 to T128-07); PA8 Tasks 1 and 4 (T128-08, T128-36).
- Names match across tasks: `viewUrl`, `newViewState`, `viewRangeState`, `makeView`, `Get-CorsHeaders`, `peerUrl`,
  `columnLayout`, `pollDelayMs`, `peerDownText`, `peerMaintText`, `shownTileSize`.
