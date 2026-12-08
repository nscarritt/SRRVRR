# Movable tiles and a basic layout editor: design (draft for v1.0.0)

Status: **draft, not approved.** Written 2026-12-08 while the owner was away, from one line of direction: "the last critical
v1.0.0 feature is movable tiles, at least for the web page, with a basic UI editor tool". Every row under
[Decisions](#decisions) is a call made in this draft, with a reason, so the owner can overturn it; the questions only the
owner can answer are in [Open questions](#open-questions). Nothing is built. Builds on the page as of v0.12.0; anything
not said here is as the earlier designs say.

## Contents
- [Goals](#goals)
- [Non-goals and anti-goals](#non-goals-and-anti-goals)
- [How the page is built today](#how-the-page-is-built-today)
- [Approaches](#approaches)
- [Decisions](#decisions)
- [The editor](#the-editor)
- [The layout data](#the-layout-data)
- [What has to change in the code](#what-has-to-change-in-the-code)
- [Testing, budgets and rollout](#testing-budgets-and-rollout)
- [Open questions](#open-questions)
- [Proposed stories](#proposed-stories)

## Goals
- The owner can put the page's tiles in the order they want, make a tile full-width or half-width, and hide the ones
  they don't use, on a PC and on a phone, without editing any file.
- It is a basic tool: a button in the header turns on an edit mode, the tiles can be moved, resized between two sizes and
  hidden, and Done or Reset ends it. A phone works as well as a mouse.
- A layout survives a reload and a new SRRVRR version, and a tile added by a later release shows up without breaking a
  saved layout.
- The page keeps its budgets (page load, no new requests while idle, `/stats` untouched) and keeps working with the
  layout feature unused: the default layout is exactly today's page.

## Non-goals and anti-goals
- **No free-form canvas.** No pixel positions, no resizing by dragging an edge, no overlapping, no more than two sizes.
  A tool like that is a different product and would never be finished.
- **No custom tiles** (the owner's own charts or numbers) and no per-tile settings. The tiles are the ones SRRVRR already
  has.
- **No accounts.** SRRVRR has no login; this design adds none.
- **Anti-goal:** a layout that can hide the only way back. The Edit button, the header and Reset can never be hidden or
  moved, and a layout that fails to load falls back to the default, never to a blank page.
- **Anti-goal:** the editor changing what the page does. Tiles the code hides on its own (no GPU, no Plex, a Workstation
  without Processes) stay hidden whatever the layout says.

## How the page is built today
- `web/index.html` has a `<main>` that is a CSS grid of two columns (one under 700 px). Each tile is a
  `<section class="card">`; `class="wide"` makes it span both columns.
- Tiles, in order: CPU, Memory, GPU, Video memory (Workstation), Network, Activity, AI server (Workstation), Top
  programs (Workstation), Processes, Storage, Flagged. The first four graph tiles have no id; the others have ids such as
  `vramCard`, `actCard`, `procCard`, `driveCard`, `flagCard`.
- `web/app.js` finds everything by id (`$('cpuC')`, `$('driveCard')`) and shows or hides tiles by toggling the `hidden`
  attribute on them from the readings (`$('vramCard').hidden = !wk.vram`). It keeps per-browser choices in
  `localStorage` (`srrvrr.range`, `srrvrr.sound`) through a wrapper that survives blocked storage.
- Graphs are `<canvas>` elements. Each draw reads the canvas's current `clientWidth` and `clientHeight`, and a draw happens on every reading (once a second); there is no resize listener, so a tile that changes size is correct on the next reading.

Consequence: moving a tile is moving its existing DOM node. The node keeps its id, its canvas and its listeners, so no
rendering code has to know where a tile sits.

## Approaches
**A. Order and size on the existing grid, with a small editor (chosen).** Keep the two-column grid. A layout is an ordered
list of tile ids with, for each, a size (half or wide) and a user-hidden flag. The editor moves, resizes and hides tiles;
the page reorders the existing nodes. Trade-offs: simple, robust on a phone, nothing to download, easy to test as plain
functions; but tiles can't sit in arbitrary spots (a half tile always shares a row with the next half tile).

**B. A free grid editor** (tiles at x, y, width and height cells, like a gridstack-style tool). Trade-offs: the most
flexible; but it needs a hand-written layout engine (collision, compaction, touch drag and resize), SRRVRR ships no
third-party code and the page must work without internet, and every graph would need to redraw at arbitrary sizes. Weeks of
work for a hobby dashboard; rejected.

**C. Order only, with move-up and move-down buttons and no dragging.** Trade-offs: the least code and fully keyboard
accessible; but moving a tile five places is tedious and it feels unfinished next to "movable tiles". Kept as part of A
(the arrows are the keyboard and accessibility path) rather than as the whole feature.

## Decisions
| # | Call | Why |
|---|---|---|
| D1 | Approach A | The page is already a grid of independent cards found by id; A reuses that and stays small enough to finish and test. |
| D2 | The layout is saved **per browser**, in `localStorage` under `srrvrr.layout`. No server endpoint in v1.0.0. | A phone and a PC want different layouts; it matches how range and sound are saved; and no new route means no new thing to protect (SRRVRR has no login). A shared default can come later (see Q1). |
| D3 | Two sizes only: **half** and **wide**. A tile's default size is today's (`wide` or not). On a phone (one column) size has no effect and order is all that matters. | Keeps the layout predictable and every graph at a size it is already drawn at. |
| D4 | Hiding is a **user** flag kept apart from the code's own `hidden`. A tile shows only when the code wants it **and** the user hasn't hidden it. Hidden tiles sit in a tray in edit mode with a Show button. | The readings keep deciding what exists; the owner decides what they want to see. Two flags can't fight. |
| D5 | Dragging uses **Pointer Events** on a handle in each tile's title row (works for mouse, pen and touch), with **Up and Down buttons** beside it for keyboard and for small phones. Dragging never starts from the tile body. | One code path for every device; the handle stops a scroll on a phone from moving a tile. |
| D6 | The editor is a **header button "Edit layout"**. In edit mode every tile shows its handle, arrows, a size toggle and a Hide button; the header shows Done and Reset. Reset asks to confirm, then removes `srrvrr.layout`. | Discoverable, no hidden gestures, one way out. |
| D7 | Tiles get stable ids in markup (`data-tile="cpu"`, `mem`, `gpu`, `vram`, `net`, `activity`, `ai`, `top`, `procs`, `storage`, `flagged`). Layouts store these ids, never positions in the DOM. | The first four tiles have no id today, and ids are the contract between a saved layout and a later release. |
| D8 | A saved layout is **repaired, never trusted**: unknown ids are dropped, tiles missing from it are appended in default order at their default size, bad values fall back to defaults, and anything unreadable becomes the default layout. | A new release adding a tile, or a hand-edited or corrupt value, must never produce a blank or broken page. |
| D9 | The layout logic is pure functions in `web/app.js` (`normalizeLayout`, `applyLayout`, `moveTile`, `resizeTile`, `hideTile`), tested under Node like the page's other pure functions; the DOM code is thin. | The repo already tests the page this way, and Node runs in CI. |
| D10 | Graph canvases are redrawn right after any layout change (call the same draw the readings use), rather than waiting for the next reading. | A tile that changes size must not show a stretched graph for up to a second. |
| D11 | No new network requests, no new server code, no new setting. | The page's budgets and the Host/Origin guards are untouched. |

## The editor
Header, normal mode: `[Edit layout]` joins the existing controls. Edit mode:

```
 SRRVRR   [Done] [Reset]                          Editing the layout: drag the handle or use the arrows
 +--------------------------+ +--------------------------+
 | ::  CPU      ^ v [wide] x| | ::  Memory   ^ v [wide] x|     :: handle   ^ v move   [wide]/[half]   x hide
 |  (graph)                 | |  (graph)                 |
 +--------------------------+ +--------------------------+
 +-----------------------------------------------------+
 | ::  Processes                      ^ v [half]      x|
 +-----------------------------------------------------+
 Hidden tiles:  [ Network  Show ]  [ Activity  Show ]
```

- Dragging shows a gap where the tile will land; releasing drops it there. Escape cancels a drag.
- In edit mode the page keeps updating; the Flagged list and alerts work as usual.
- Done saves (each change is already saved as it happens, so Done only leaves edit mode). Reset restores the default.
- The edit controls have text labels and `aria-label`s; the arrows are real buttons and work with the keyboard.

## The layout data
`localStorage["srrvrr.layout"]`, JSON, at most a few hundred bytes:

```json
{ "v": 1, "tiles": [ { "id": "cpu", "size": "half", "hidden": false },
                     { "id": "procs", "size": "wide", "hidden": true } ] }
```

- `v` is the format version. A version the page doesn't know is ignored (default layout), not guessed at.
- Order is the array order. Tiles not listed follow in default order (D8).
- Blocked or full storage: the editor still works for the session and says "Can't save the layout in this browser".

## What has to change in the code
- `web/index.html`: add `data-tile` to every tile (D7), a handle and control row to each tile's title row, the Edit,
  Done and Reset buttons, and the hidden-tiles tray.
- `web/style.css`: edit-mode styles, the drop gap, the user-hidden rule (`[data-user-hidden]{display:none}`, separate from
  the `hidden` attribute the readings use), and `main` keeping its two-column grid with `grid-column` driven by a
  `data-size` attribute instead of the fixed `.wide` class (the class stays as the default).
- `web/app.js`: the pure layout functions and their DOM glue; reorder by `main.insertBefore` on the existing nodes; redraw
  graphs after a change (D10); export the pure functions for the tests.
- Nothing in `SRRVRR.ps1`, the modules or the settings changes. No new route, so the Host and Origin checks, the token and
  the firewall are unaffected.
- Docs and tests: README section "Arranging the page", CHANGELOG, a new test-plan section with its requirement rows.

## Testing, budgets and rollout
- Node tests (run in CI): `normalizeLayout` on empty, valid, unknown ids, missing tiles, bad sizes, a wrong version and
  non-JSON; `applyLayout` order and sizes; `moveTile` at the first and last place; `resizeTile`; `hideTile` and show;
  the code's own `hidden` winning over the layout (D4); reset.
- Pester: the markup has a `data-tile` for every tile the code can show, ids unique, and every tile id in `app.js`'s
  default order exists in `index.html` (so a tile can't be added without a layout entry).
- Budgets: page load unchanged within 150 ms; no new request while idle; no timer while not editing.
- A manual check on a phone and a PC belongs in the UAT: drag, arrows, resize, hide, reload, Reset, and a new tile after an
  upgrade appearing at its default place.
- Ships as v1.0.0's last feature, behind no setting: with the editor never opened the page is today's page.

## Open questions
Each has a recommended answer already used above; the owner overturns it by saying so.
1. **Per browser or shared?** Recommended: per browser (D2). The alternative is a server-side default in `state\layout.json`
   that every device starts from, set with a token-guarded `POST /layout` like Maintenance. It is more work and a second
   write route. Do you want one layout for every device, or one per device?
2. **Two sizes enough?** Recommended: half and wide (D3). Is there a tile that needs a third size (for example a tall
   Processes list)?
3. **Edit mode on a phone:** the same header button (D6), or also a long-press on a tile? Recommended: the button only.
4. **Should Flagged, Processes and Storage be movable too?** Recommended: yes, every tile (nothing is pinned except the
   header).
5. **Export and import of a layout** (copy the JSON from one browser to another)? Recommended: not in v1.0.0; Q1's shared
   default would replace it.

## Proposed stories
1. **Tile ids and the layout functions** (`data-tile`, the pure functions, their Node tests; no visible change).
2. **Edit mode** (the header buttons, handles, arrows, size and hide, the tray, saving, Reset, the redraw).
3. **Docs and UAT** (README "Arranging the page", CHANGELOG, test-plan rows, the phone and PC checks).
