# Graph ID Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hovering a graph shows a values-only box beside the synced hover line on every graph.

**Architecture:** Two pure functions in `web/app.js` (`graphValues` picks and formats a graph's values at a point; `boxLeft` places the box) with Node tests; thin canvas glue in `drawOverlay` that draws the box from values `drawGraphs` passes in. No server code.

**Tech Stack:** Plain JavaScript in `web/`; Node `node --test` for `tests/js` (Node is not installed locally: they run in CI); Pester for traceability.

**Spec:** `docs/specs/2026-12-09-srrvrr-graph-id-design.md` (approved 2026-12-09).

## Global Constraints
- ASCII only in every file (`tools\Test-Ascii.ps1`); the degree sign is `String.fromCharCode(176)`, as in `readoutText`.
- No new request, setting or timer; no server code; the top readout (`readoutText`, `showReadout`) behaves exactly as today.
- Values are formatted exactly as `readoutText` formats them: percent `Math.round(v) + '%'`, temperature `Math.round(v) + ' ' + degree + 'C'`, network `bits(v)`, power `Math.round(v) + ' W'`, video memory `v.toFixed(1) + ' GB'`, counts as integers.
- Every JS test starts with a test id defined in `docs/plans/2026-10-29-srrvrr-core-test-plan.md` section 6 and traced in section 7 (this plan uses T124-01 to T124-05, requirements GI1 and GI2).
- Commit with `-c user.name=nscarritt -c user.email=42614071+nscarritt@users.noreply.github.com`.

## Review Focus
- A line with no value at the hovered point, or a graph with no data at all: left out of the box; no box if nothing is left; no throw (T124-02).
- Hover at the far right or far left edge, and a graph narrower than the box: the box stays inside the canvas (T124-03).
- A Workstation (video memory, power) and a Server (Plex, Valheim) each get only the lines their graphs draw (T124-01).
- Mouse away from the graphs, or a graph hidden (`vramC`, `actC`): no box, no error (T124-04 by design; manual check).
- A zero value (`0%`, `0` players) is shown, not treated as missing (T124-02).

---

### Task 1: Pure functions

**Files:**
- Modify: `web/app.js` (after `readoutText`, line ~118; add both to `module.exports`)
- Test: `tests/js/graphid.test.js` (load `app.js` exactly as `tests/js/ranges.test.js` lines 1-39 do, including its `fn` helper)

**Interfaces:**
- Produces:
  - `GRAPH_LINES`: object mapping each graph id to its line names in drawing order: `cpuC: ['cpu']`, `memC: ['mem']`, `gpuC: ['gpu','gpuTemp','gpuPower']`, `netC: ['rx','tx']`, `vramC: ['vram','vramShared']`, `actC: ['plexStreams','plexTranscodes','valheimPlayers']`.
  - `graphValues(id: string, lines: {[name]: number[]}, i: number): {line: string, text: string}[]` - for each of the graph's lines that is present in `lines` and has a value at index `i` (not null, undefined or NaN; zero counts), its text per Global Constraints; an unknown graph id gives `[]`.
  - `boxLeft(x: number, boxW: number, canvasW: number, gap: number): number` - `x + gap` if the box fits to the right of the line within `canvasW`, else `x - gap - boxW`, never less than 0.

- [ ] **Step 1: Write the failing tests** in `tests/js/graphid.test.js`:
  - `T124-01 graphValues: each graph lists only its own lines, formatted as the top readout` - a Server point and a Workstation point (built as `readoutText`'s tests build them) give: `cpuC` `['93%']`; `gpuC` `['12%', '71 \u00b0C']` on a Server and also `'312 W'` on a Workstation; `netC` the `app.bits` text of rx then tx; `vramC` `['17.8 GB', '1.2 GB']`; `actC` `['3','1','4']`; the entries' `line` names match.
  - `T124-02 graphValues: a missing value is left out, a zero is kept, nothing left is an empty list` - `cpu: [10, null, 50]` at 1 gives `[]`; `gpuTemp: [60, null, 62]` at 1 leaves `gpu` only; `plexStreams: [0]` at 0 gives `'0'`; an absent line, an unknown graph id and an index past the end each give `[]` without a throw.
  - `T124-03 boxLeft: right of the line, flipped near the right edge, clamped at the left` - `boxLeft(100, 40, 900, 8) === 108`; `boxLeft(880, 40, 900, 8) === 832`; `boxLeft(10, 40, 30, 8) === 0`.
- [ ] **Step 2: Run** `node --test tests/js/graphid.test.js` (CI only; say plainly that Node is missing locally). Expected: FAIL, `graphValues` is not exported.
- [ ] **Step 3: Implement** `GRAPH_LINES`, `graphValues` and `boxLeft` as specified; reuse `missing`, `bits` and the formatting `readoutText` uses (extract a small shared formatter only if it avoids repeating the format rules; `readoutText`'s output must not change).
- [ ] **Step 4: Run** `node --test tests/js` (CI). Expected: PASS, including the existing `T101-04` readout tests.
- [ ] **Step 5: Commit** `web/app.js tests/js/graphid.test.js` as "Graph ID: pure functions for the hover box".

### Task 2: Draw the box

**Files:**
- Modify: `web/app.js` - `drawOverlay` (line ~892), `drawGraphs` (line ~963), `showReadout` (line ~920)
- Test: manual (canvas drawing; T124-04, T124-05)

**Interfaces:**
- Consumes: `graphValues`, `boxLeft` from Task 1.
- Produces: `drawOverlay(id, o)` accepts `o.values: {text: string, color: string}[]` (empty or missing: no box).

- [ ] **Step 1: Extract** the end-aligned line copy in `showReadout` into `alignedLines(sh): {[name]: number[]}` (same logic, same skipping of lines with no data) and make `showReadout` use it; behaviour unchanged.
- [ ] **Step 2: In `drawGraphs`**, build `aligned = alignedLines(sh)` once; for each graph in the existing overlay loop pass `values`: `graphValues(id, aligned, hp.i)` mapped to `{text, color}` using the colour each line is drawn with (`cpu --cpu`, `mem --mem`, `gpu --gpu`, `gpuTemp --warn`, `gpuPower --muted`, `rx --rx`, `tx --tx`, `vram --gpu`, `vramShared` `css(sharedLineVar(vramSpill))`, `plexStreams --rx`, `plexTranscodes --tx`, `valheimPlayers --gpu`); `[]` when `hp` is null.
- [ ] **Step 3: In `drawOverlay`**, after the hover line, when `o.values` is non-empty draw the box: 11px `system-ui,sans-serif` (as `draw`), 4px padding, one row per value in its colour, fill `css('--card')`, 1px `css('--border')` stroke, top at y = 4, left from `boxLeft(x, boxW, w, 8)` where `x` is the hover line's x and `boxW` comes from `measureText`.
- [ ] **Step 4: Verify in a browser** (the built-in browser on a test copy on ports 8190-8199, per the README): in each range (Live, 15m, 1h, 6h, 24h) the box shows on all graphs while hovering; flips at the right edge; no box with the mouse away; the top line unchanged; each graph lists only its own lines. Report what was seen.
- [ ] **Step 5: Commit** "Graph ID: the hover box on every graph".

### Task 3: Traceability and changelog

**Files:**
- Modify: `docs/plans/2026-10-29-srrvrr-core-test-plan.md` (new `### 6.24 Graph ID: values beside the hover line (after v1.0.0)` after 6.23, and rows `GI1`, `GI2` in section 7 after `IC4`); `CHANGELOG.md` (`## [Unreleased]`, **Added**); `README.md` (one sentence where the hover readout is described, only if it is described there)

**Interfaces:** Consumes the test ids used in Tasks 1 and 2.

- [ ] **Step 1: Add section 6.24** with rows in the section 6.22 format: T124-01 (GI1, U, graphValues lines and formats), T124-02 (GI1, U, missing left out, zero kept), T124-03 (GI2, U, boxLeft flips and clamps), T124-04 (GI2, M, hover on every graph in each range: box on all, flips at the edge, none off-graph, top line unchanged), T124-05 (GI1, M, a Workstation and a Server show only their own lines).
- [ ] **Step 2: Add traceability rows** `| GI1 | Graph ID (after v1.0.0) | The box lists each graph's own values, formatted as the top readout, leaving out missing ones | T124-01, T124-02, T124-05 |` and `| GI2 | Graph ID (after v1.0.0) | The box sits beside the hover line on every graph and stays on the canvas | T124-03, T124-04 |`.
- [ ] **Step 3: CHANGELOG** under `[Unreleased]` **Added**: "**Graph ID.** Hovering a graph now also shows each line's value in a small box beside the hover line, on every graph. The line at the top still shows them all with the time. (#124)".
- [ ] **Step 4: Run** `powershell -ExecutionPolicy Bypass -File tools\Invoke-Checks.ps1`; expect all checks pass (the JavaScript check cannot run locally without Node; say so).
- [ ] **Step 5: Commit** "Graph ID: test plan and changelog" and push the branch.

---

## Self-review
- Spec coverage (spec "Requirements"): R1 box on every graph (Task 2, T124-04); R2 own lines in order and colour (Tasks 1-2, T124-01, T124-05); R3 values formatted as the readout (Task 1, T124-01); R4 right of the line at the top and R5 flip and clamp (Tasks 1-2, T124-03, T124-04); R6 hover only (Task 2, T124-04); R7 top readout kept (Task 2 step 1, Global Constraints, T101-04); edge rule, missing left out and zero kept (Task 1, T124-02); pinning left out (spec non-goal).
- Names match across tasks: `graphValues`, `boxLeft`, `GRAPH_LINES`, `alignedLines`, `o.values`.
