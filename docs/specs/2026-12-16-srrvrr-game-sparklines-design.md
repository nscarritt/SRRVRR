# The Game card's 60-second graphs: design

Status: short design, 2026-12-16. The owner settled the one open choice in chat the same day. Target release
**v1.5.0**, a minor release: it adds one field to `/stats` and renames or removes nothing. Story #150. Builds on the
Game card design (`docs/specs/2026-12-15-srrvrr-game-card-design.md`, v1.4.0); anything not said here is as that
design says.

## Intent

In the owner's words (2026-12-16): "small graphs on the relevant numbers, showing specifically which the game is
using. It shouldn't take up much [room], just a quick visual reference. The main trending/info is above in the overall
metrics." On the history: "let's have it kept by the srrvrr app, but still just the last 60 seconds. a refresh
wouldn't overwrite history this way".

- **Goal:** a glance at whether the game's own numbers are steady, climbing or spiking right now.
- **Non-goals:**
  - Long-range trending. The big graphs above and the 24-hour history do that.
  - Saving the 60 seconds to disk. An SRRVRR restart starts them again.
  - Hover values per point.
- **Anti-goals:**
  - The card growing taller.
  - The numbers' text changing.
  - A cost to the 1-second loop that anyone could notice.

## Approaches

1. **The page keeps the last 60 readings.** This needs no server change. It was rejected by the owner because a
   refresh, or another device, starts empty.
2. **SRRVRR keeps 60 seconds per game and sends them with each game in `/stats` (chosen).** It costs about 2 KB of
   JSON per running game each second, which is small beside `/stats` today.
3. **SRRVRR keeps them and serves them from a separate address the page asks for less often.** It was not chosen: it
   needs a second request, a second hardening review and a second test surface, to save 2 KB.

## Decisions

### D1. What is kept, and where

- **Where:** the fast sampler (1 s) keeps a ring for each running game, in its own memory next to the FPS windows
  (`$gameArgs`). It is never in the game link, because the slow sampler has no use for it.
- **The key:** app number plus `startedTs`. A game that closes and starts again begins a new ring.
- **Size:** each ring holds at most 60 samples, one a second, oldest first.
- **Each sample has five numbers:**
  - `fps`: from the FPS window, and only while `fpsState` is `'ok'`; otherwise null.
  - `cpu` and `gpu`: % of the machine, as the row has them.
  - `mem` and `vram`: in bytes, as the row has them.
- **The 5-second numbers:** CPU, RAM and video memory change only every 5 s, because the slow sampler works them out.
  Their lines step every 5 s; that is expected, not a fault. GPU and FPS change every second.
- **Removal:** a game whose row is gone loses its ring on the same tick.
- **Never saved:** nothing about the rings goes to the history file, the day store or the event log.

### D2. The contract

Each object in `games` gains a `trend` field:

`trend = { fps: [..], cpu: [..], gpu: [..], mem: [..], vram: [..] }`

- **The arrays:** they all have the same length, 1 to 60 entries, oldest first. The last entry is this tick's reading.
- **Values:** an entry is a number or null. Null means no reading that second; for `fps` that means RivaTuner was
  not 'ok'.
- **Rounding:**
  - `fps`, `cpu` and `gpu` are rounded to 1 decimal place.
  - `mem` and `vram` are whole bytes.
- **Older hosts:** a host from before v1.5.0 sends no `trend`.

### D3. The page

- **Where the lines go:** each number gets a sparkline (a tiny line graph with no axes) right after its text. The text
  is unchanged.
  - The use line: after "CPU 4% (0.9 cores)", "RAM 11.0 GB", "GPU 34%" and "Video memory 20.4 GB".
  - The FPS line: after "82 FPS". The rest of the FPS line stays as it is.
- **Size:** each sparkline is an inline SVG about 48 by 12 px, sitting on the text's baseline. The card is no taller.
  On a phone the line wraps as text already does.
- **Colours:** the same colours as the big graphs, so they work in light and dark.
  - CPU: `--cpu`.
  - RAM: `--mem`.
  - GPU and video memory: `--gpu`.
  - FPS: `--rx` (my call: the page has no FPS colour, and orange stands apart from the other three).
- **Scales:**
  - CPU and GPU: fixed at 0 to 100%.
  - FPS, RAM and video memory: the window's own lowest to highest value, so small changes show. When that span is under
    2% of the highest value, the line is drawn flat at mid-height; my call, so noise doesn't look like a trend.
- **Time:** time runs left to right. The newest sample is at the right edge, and 60 samples fill the width. A shorter
  history fills from the right, so the left side is empty for the first minute.
- **Gaps:** a null breaks the line. Fewer than two non-null samples draw no line, but the space is kept, so the text
  doesn't jump.
  - **FPS while RivaTuner is off or waiting** (owner, 2026-12-16): the FPS graph stays visible while the FPS text says
    RivaTuner isn't running. It shows a gap that grows from the right, where readings are missing, and the line
    resumes when RivaTuner is back.
- **Hover:** each sparkline's hover reads "Last 60 s: low 68, high 91", in the number's own unit.
- **Another machine's `/stats`:** in side by side it may hold anything, so the page guards it.
  - A `trend` that is not an object is ignored.
  - So is an array that is not an array.
  - Non-numbers become gaps.
  - Only the last 60 entries are used.
  - Arrays of different lengths are each drawn on their own.
  - An older host with no `trend` shows today's text with no sparklines.

### D4. Cost

- **Loop time:** the ring adds five numbers per game per tick to an in-memory queue. The fast tick's median must stay
  within the v1.4.0 budget.
- **`/stats` size:** at most about 2.5 KB more per game. The `/stats` p95 must stay within the v1.4.0 budget.
- **Measured in UAT:** `tools\Measure-SRRVRR.ps1` runs with a game running.

## Left to the builder

- The ring's data structure.
- How the SVG path is built.
- The CSS class names.
- Whether the sparkline helper lives beside the Game card code or with the graph helpers.

## Testing

- **Test IDs:** T150-xx, in the test plan's new section 6.32.
- **Pester tests:**
  - The 60 cap and order.
  - The `fps` null rule.
  - The new ring on a restart.
  - Removal when the game ends.
  - Rounding.
  - Nothing in the history or event files.
  - A JSON size bound.
- **JS tests:**
  - The path and its scales.
  - Gaps and short histories.
  - The flat line.
  - Hostile peer data.
  - An older host.
  - The text being unchanged.
- **UAT:** `docs/uat/v1.5.0-game-graphs.md`.
