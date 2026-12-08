# Movable tiles and a basic layout editor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The page's tiles can be reordered, switched between half and wide, and hidden, per browser, with an Edit layout button.

**Architecture:** Pure layout functions in `web/app.js` (normalize, move, resize, hide, load, save) with Node tests; thin DOM glue that reorders the existing tile nodes and sets `data-size` / `data-user-hidden`; an edit mode that adds a control bar to each tile. No server code.

**Tech Stack:** Plain JavaScript and CSS in `web/`; Node's `node --test` for `tests/js`; Pester for the markup check.

**Spec:** `docs/specs/2026-12-08-srrvrr-movable-tiles-design.md` (approved 2026-12-08).

## Global Constraints
- ASCII only in every file (`tools\Test-Ascii.ps1`). No third-party code, no new network request, no new setting, no timer while not editing.
- Layout key `srrvrr.layout`, JSON `{"v":1,"tiles":[{"id":"cpu","size":"half","hidden":false}, ...]}`; sizes `half` and `wide`; per browser only.
- The code's own `hidden` attribute is never changed by the editor; the user flag is `data-user-hidden` and wins only toward hiding.
- Tile ids, in default order and size: `cpu` half, `mem` half, `gpu` half, `vram` half, `net` half, `activity` wide, `ai` wide, `top` wide, `procs` wide, `storage` wide, `flagged` wide.
- Every `It` and JS test starts with a test id defined in `docs/plans/2026-10-29-srrvrr-core-test-plan.md` section 6 and traced in section 7 (this plan uses T113-01 to T113-12, requirements MT1 to MT5).
- With the editor never opened, the page is today's page.

## Review Focus
- Saved layout is corrupt JSON, an array, `null`, a huge string or has `v` 2: the default layout, no throw (T113-02).
- A release adds a tile the saved layout lacks: it appears at its default size after the listed tiles (T113-03).
- Storage blocked or full: the layout still applies for the session; no throw (T113-07).
- `ai` and `top` tiles are rewritten by `innerHTML` each reading: the edit bar must survive that (T113-11 by design; checked in the manual UAT).
- The only way back (Edit, Done, Reset, header) can't be hidden or moved: they are outside `<main>` (T113-09).

---

### Task 1: Pure layout functions

**Files:**
- Modify: `web/app.js` (new block after the Maintenance block; add to `module.exports`)
- Test: `tests/js/layout.test.js` (load `app.js` the same way `tests/js/events.test.js` does)

**Interfaces:**
- Produces (all pure, no DOM):
  - `LAYOUT_TILES`: array of `{id, size}` in the default order above.
  - `normalizeLayout(raw: any): {v:1, tiles:[{id, size, hidden}]}`: `raw` is a parsed value or a string; unknown ids dropped, duplicates dropped, bad size -> the tile's default, non-boolean hidden -> false, missing tiles appended in default order with default size and `hidden:false`, anything unusable -> the default layout.
  - `shiftTile(layout, id, delta: number)`: new layout with the tile moved by `delta` places, clamped to the ends.
  - `moveTileBefore(layout, id, beforeId: string|null)`: moves `id` to just before `beforeId` (`null` = the end).
  - `setTileSize(layout, id, size)`, `setTileHidden(layout, id, hidden)`: new layouts; unknown id or bad value returns the layout unchanged.
  - `loadLayout(storage): layout` and `saveLayout(storage, layout): boolean` using key `srrvrr.layout`; `saveLayout` returns false when storage throws; `loadLayout` returns the default when it throws or holds nothing.
- Every function returns a new object; none mutates its argument.

- [ ] **Step 1: Write the failing tests** in `tests/js/layout.test.js`: T113-01 `normalizeLayout(undefined)` equals the default (11 tiles, default sizes, none hidden); T113-02 for each of `'{bad'`, `'[]'`, `'null'`, `{v:2,tiles:[]}`, `'x'.repeat(100000)` returns the default; T113-03 a layout of only `[{id:'procs',size:'half',hidden:true}]` gives `procs` first (half, hidden) then the other ten in default order; unknown id `'zzz'` and a duplicate `cpu` are dropped; a size of `'tall'` becomes the default; T113-04 `shiftTile(l,'cpu',-1)` is unchanged, `shiftTile(l,'cpu',2)` puts it third, `shiftTile(l,'flagged',5)` is unchanged, the input is not mutated; T113-05 `moveTileBefore(l,'flagged','cpu')` puts flagged first, `(l,'cpu',null)` puts cpu last, an unknown id is unchanged; T113-06 `setTileSize`/`setTileHidden` change one tile, reject `'tall'` and non-boolean; T113-07 `loadLayout`/`saveLayout` round-trip through a fake storage, and with a storage whose `getItem`/`setItem` throw: `loadLayout` returns the default and `saveLayout` returns false.
- [ ] **Step 2: Run** `node --test tests/js/layout.test.js` (CI has Node; locally use the pure functions under `powershell` is not possible, so run it in CI). Expected: FAIL, functions not defined.
- [ ] **Step 3: Implement** the functions above in `web/app.js` and add them to `module.exports`.
- [ ] **Step 4: Run** the same tests. Expected: PASS (in CI).
- [ ] **Step 5: Commit** `tests/js/layout.test.js web/app.js`.

### Task 2: Tile ids, the size attribute, and applying a layout

**Files:**
- Modify: `web/index.html` (add `data-tile` to the 11 `<section class="card">` tags), `web/style.css`, `web/app.js` (DOM glue), `tests/Page.Tests.ps1`

**Interfaces:**
- Consumes: Task 1's `loadLayout`, `LAYOUT_TILES`.
- Produces: `applyLayout(layout)` (DOM): for each tile in order `main.appendChild(el)`, sets `el.dataset.size`, and sets or removes `data-user-hidden`; `currentLayout` (module variable) set at load from `loadLayout(store())`.

- [ ] **Step 1: Write the failing test** T113-08 in `tests/Page.Tests.ps1`: every id in the default order list (copied into the test) has exactly one `data-tile="<id>"` in `web/index.html`, each on a `<section class="card`; no other `data-tile`; each tile's `wide` class matches its default size. T113-09: `#editBtn`, `#editBar` and the tray are not inside `<main>`.
- [ ] **Step 2: Run** `Invoke-Pester tests\Page.Tests.ps1`. Expected: FAIL.
- [ ] **Step 3: Implement.** Markup: `data-tile` on each tile; header gets `<button type="button" id="editBtn">Edit layout</button>` after `#vMsg`, and `<div id="editBar" hidden>` with Done and Reset buttons (below the header, above `<main>`); `<div id="tray" hidden></div>` after `</main>`. CSS: `[data-size="half"]{grid-column:auto}` `[data-size="wide"]{grid-column:1/-1}` placed after `.wide`; `[data-user-hidden]{display:none!important}`. JS: `applyLayout` as above, called once at load.
- [ ] **Step 4: Run** Pester `Page.Tests.ps1` and the whole `tools\Invoke-Checks.ps1`. Expected: PASS.
- [ ] **Step 5: Commit.**

### Task 3: Edit mode

**Files:**
- Modify: `web/app.js`, `web/style.css`, `web/index.html` (labels only)
- Test: `tests/js/layout.test.js` (add T113-10), manual UAT list in Task 4

**Interfaces:**
- Consumes: Task 1 functions, Task 2's `applyLayout`, `currentLayout`.
- Produces: `enterEdit()`, `leaveEdit()`, `ensureTileBars()` (idempotent: adds a `.tilebar` as the first child of every `main > [data-tile]` that lacks one; called on entering edit mode and at the end of `render(s)` while editing, because `renderTopCard` and `renderAiCard` replace those tiles' contents).

- [ ] **Step 1: Write the failing test** T113-10: `trayItems(layout, present)` (pure, in `web/app.js`) returns the tiles the user hid, by id and label, in layout order; tiles the code hides are not listed. `present` is a function `id -> boolean`.
- [ ] **Step 2: Run** `node --test` (CI). Expected: FAIL.
- [ ] **Step 3: Implement** `trayItems`, then the editor. The bar: a handle (`::`, pointer drag), Up and Down buttons (`shiftTile` +-1), a size toggle (`setTileSize`), a Hide button (`setTileHidden`). Every change calls `saveLayout`, `applyLayout`, `drawGraphs()` (D10), and rebuilds the tray. Drag: `pointerdown` on the handle sets capture; `pointermove` finds the tile under the pointer with `document.elementFromPoint` and calls `moveTileBefore` when the pointer is in its upper half (before it) or lower half (after it); `pointerup` ends; Escape restores the layout from before the drag. `#editBtn` calls `enterEdit` (adds class `editing` to `<body>`, shows `#editBar`, `#tray`, bars); Done calls `leaveEdit`; Reset confirms, removes the key, applies the default. If `saveLayout` returns false, `#vMsg`-style notice "Can't save the layout in this browser". CSS: `.editing .tilebar{display:flex}`, outline and drop gap styles.
- [ ] **Step 4: Run** `tools\Invoke-Checks.ps1` locally; JS tests in CI. Expected: PASS.
- [ ] **Step 5: Commit.**

### Task 4: Docs and test plan

**Files:**
- Modify: `README.md` (section "Arranging the page" and Contents), `CHANGELOG.md` (`Unreleased`), `docs/plans/2026-10-29-srrvrr-core-test-plan.md` (section 6.22 with T113-01 to T113-10 and the manual rows T113-11, T113-12; section 7 rows MT1 to MT5; the Coverage count)

- [ ] **Step 1:** Add section 6.22 and rows. MT1 normalize and repair (T113-01 to T113-03), MT2 move and resize and hide (T113-04 to T113-06, T113-10), MT3 save and load, blocked storage (T113-07), MT4 markup and unhideable controls (T113-08, T113-09), MT5 the editor on a phone and a PC (T113-11 drag, arrows, size, hide, reload, Reset; T113-12 the `ai`/`top` bars survive a reading, and a new tile after an upgrade appears at its default place), both manual (UAT).
- [ ] **Step 2:** README section and CHANGELOG entry.
- [ ] **Step 3: Run** `tools\Invoke-Checks.ps1`. Expected: all pass.
- [ ] **Step 4: Commit, push, open the PR.**

## Self-review
- Spec coverage: D1 to D11 map to Tasks 1 to 3 (D2 saved per browser: Task 1 load/save; D3 sizes; D4 user-hidden flag: Task 2 CSS; D5 handle and arrows, D6 header button and Reset, D10 redraw: Task 3; D7 ids: Task 2; D8 repair: Task 1; D9 pure functions; D11 no server code). Docs and UAT: Task 4.
- Types: `layout` is `{v, tiles:[{id,size,hidden}]}` in every task; function names are the same in every task that uses them.
