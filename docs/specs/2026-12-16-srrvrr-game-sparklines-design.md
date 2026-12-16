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

- **Revised after the first live look** (owner, 2026-12-16): the first build's 48 by 12 px sparklines after each number
  were hard to see, and their hover (the SVG's own tooltip) did not work in use. The owner picked style D of four
  mock-ups (tiles), with FPS as text and no FPS graph. What follows is that revision.
- **Where the graphs go:** under the name line, a row of tiles, one for each number the row has: CPU, RAM, GPU and
  video memory, in the use line's order. Each tile holds its label ("CPU"), its value in bold ("4%", with "0.9 cores"
  after the CPU value) and a 96 by 22 px graph. The tiles wrap on a narrow screen. The card grows by about 40 px.
- **FPS:** no graph. The FPS line goes under the tiles and gives the current reading, then the high and low of the last
  60 s, then the rest of the line as before: "135 FPS (60 s high 137, low 88) · 1% low 55 · 7.4 ms a frame · 3440 x
  1440". While RivaTuner is off or waiting, its message keeps the high and low while the last 60 s hold a reading:
  "FPS: RivaTuner isn't running (60 s high 137, low 88)". With no readings, the line is as in v1.4.0.
- **The graph:** a 1.75 px line, a soft fill under it and a dot on the newest reading.
- **Colours:** the same colours as the big graphs, so they work in light and dark.
  - CPU: `--cpu`.
  - RAM: `--mem`.
  - GPU and video memory: `--gpu`.
- **Scales:** each graph follows its own data, so its changes show: the lowest to highest value of the window, widened
  to a minimum span around their middle so a steady number is a steady line, not noise. The minimum span is 10 points
  for CPU and GPU, and 0.5 GB for RAM and video memory. CPU and GPU stay inside 0 to 100%, so an idle CPU sits at the
  bottom and a busy GPU at the top. A span too large to compute (hostile data) is drawn flat at mid-height.
- **Time:** time runs left to right. The newest sample is at the right edge, and 60 samples fill the width. A shorter
  history fills from the right, so the left side is empty for the first minute.
- **Gaps:** a null breaks the line and its fill. Fewer than two non-null samples draw no line, but the space is kept,
  so the tile doesn't jump.
- **Hover:** a box the page draws itself, as the big graphs do, shown anywhere on a tile. Over the graph it gives the
  reading under the pointer and how long ago it was, with a marker line on the graph; elsewhere on the tile, the newest
  reading. Its second line is the low and high of the last 60 s: "GPU 48% 24 s ago / Last 60 s: low 36%, high 53%".
  It follows the new readings each second while the pointer rests. The tiles keep the row's own tooltip (the game's
  programs) off them.
- **Updating in place:** each second the new tiles are copied onto the old ones node by node (text, attributes, path
  data), so the elements under the pointer stay.
- **Another machine's `/stats`:** in side by side it may hold anything, so the page guards it.
  - A `trend` that is not an object is ignored.
  - So is an array that is not an array.
  - Non-numbers become gaps.
  - Only the last 60 entries are used.
  - Arrays of different lengths are each drawn on their own.
  - An older host with no `trend` shows the v1.4.0 text with no tiles.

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
