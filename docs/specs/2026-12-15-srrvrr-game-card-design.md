# SRRVRR on the gaming PC: the Game card, FPS and the AI card on demand: design

Status: draft, 2026-12-15, builder check done the same day (its points are settled in G13 to G16), waiting for the
owner's approval. Target release **v1.4.0** (a minor release: everything
here adds to the web API frozen at 1.0, nothing is renamed or removed). Builds on the workstation design
(`docs/specs/2026-11-26-srrvrr-workstation-design.md`), history (`2026-11-29-srrvrr-v0.11.0-history-design.md`),
movable tiles (`2026-12-08-srrvrr-movable-tiles-design.md`) and side by side (`2026-12-13-srrvrr-side-by-side-design.md`);
anything not said here is as those say. Install-specific details (the PC's name, the AI server's ports, the install
folder) stay in the owner's private records, never in this repo.

## Contents
- [Goals](#goals)
- [Non-goals and anti-goals](#non-goals-and-anti-goals)
- [Approaches](#approaches)
- [Decisions](#decisions)
- [1. The page](#1-the-page)
- [2. Spotting a game](#2-spotting-a-game)
- [3. The game's numbers](#3-the-games-numbers)
- [4. FPS from RivaTuner](#4-fps-from-rivatuner)
- [5. What's holding the game back](#5-whats-holding-the-game-back)
- [6. The AI card on demand](#6-the-ai-card-on-demand)
- [7. Alerts and history markers](#7-alerts-and-history-markers)
- [8. Game icons](#8-game-icons)
- [9. Side by side and the phone](#9-side-by-side-and-the-phone)
- [10. Data sources and what they cost](#10-data-sources-and-what-they-cost)
- [11. Settings](#11-settings)
- [12. Contract changes](#12-contract-changes)
- [13. Admin](#13-admin)
- [14. Testing, budgets and rollout](#14-testing-budgets-and-rollout)
- [Dependencies](#dependencies)
- [Not in this release](#not-in-this-release)
- [Proposed stories](#proposed-stories)

## Goals

The workstation (the dev PC) is also the owner's main gaming PC; the usual games are Valheim and Red Dead Redemption 2.
In the owner's words (2026-12-15): "Now playing with game icons would be great, showing game used cpu, mem, gpu, gpu
mem"; "i am ok for rivatuner" (for FPS); "I like the game card and AI card to only run if the studio or game is
active" (the studio is the AI server, the ComfyUI UIs in the `ComfyUi` setting).

What it's for (the owner agreed with this reading): when a game runs badly, know why without switching to Task
Manager, and know the AI server isn't holding the graphics card. The page answers:
- **Is a game running, and how well?** Which game, for how long, its FPS and 1% low.
- **What is it using?** Its own CPU, RAM, GPU and video memory.
- **What's holding it back?** CPU, GPU, full video memory or a throttled GPU, or nothing.
- **Is the AI server in the way?** An alert when it holds video memory while a game runs.

Why it matters on this PC (measured 2026-12-15): Valheim with a 4K texture pack held 20.4 GB of the card's 24 GB, and
the card was at 22.6 GB in all (94%), just under the 95% spill line. With the AI server holding any memory at the same
time, the game spills into system RAM and slows down with no error anywhere.

## Non-goals and anti-goals

- **No in-game overlay** and no change to any game, Steam or RivaTuner setting. SRRVRR watches and reports.
- **Never write to RivaTuner's shared memory.** It accepts writes (on-screen text, capture requests); SRRVRR opens it
  read-only, so it can't touch a running game through it.
- **Game names stay on the live page.** History, the log, the Flagged list and Discord get no game names (the
  owner's rule for history: counts, not names).
- **No internet requests** for game art, and no game art in the repo.
- **No administrator** needed, as for the rest of the Workstation role (workstation design, Q11).
- **Anti-goal:** the page changing when no game and no AI server are running. With both off, the Workstation page
  looks as it does in v1.3.0 minus the AI card.

## Approaches

Three ways to build it were considered (2026-12-15); the owner chose the first.

1. **Inside SRRVRR's Workstation role, next to the AI server part (chosen).** One program, the existing readers,
   events, history, page and tests; the per-program CPU, RAM and GPU maths already exists.
2. **A separate game helper program** writing a file SRRVRR reads. Rejected: two things to install and keep running,
   and the workstation design settled on one SRRVRR.
3. **Frame times from Windows' own event tracing (ETW, what PresentMon reads)** instead of RivaTuner. Rejected: it
   needs administrator or adding the owner's account to the Performance Log Users group; the owner chose RivaTuner.

## Decisions

Calls made in this design, G1 to G16, each with what was rejected. The owner's own choices are marked **(owner)**.

| # | Question | Call |
|---|---|---|
| G1 | **How a game is spotted.** | **Steam's own "running" mark** in the registry (section 2). *Rejected:* "anything running from the Steam games folder" (Wallpaper Engine runs from that folder all day, measured, and would always show as a game); a list of game programs in a setting (more setup, and every new game needs an edit); the window in front (switching to the browser would hide the card). |
| G2 | **Where FPS comes from.** | **RivaTuner Statistics Server's shared memory, read-only (owner).** Section 4. |
| G3 | **The 1% low.** | **SRRVRR works it out** from RivaTuner's list of recent frame times, over the last 60 seconds. *Rejected:* RivaTuner's own 1% and 0.1% low fields: they stay empty unless RivaTuner's statistics recording is switched on (measured), and SRRVRR doesn't change RivaTuner's settings. |
| G4 | **Game icons (owner).** | **Steam's own icon for the game, from Steam's picture cache on this PC,** through a new page address (section 8). *Rejected:* putting the picture in `/stats` (it would be resent every second); the icon inside the game's program file (lower quality, and a game's program is often a launcher). |
| G5 | **The game's numbers (owner).** | **CPU, cores used, RAM, GPU and video memory of the game's own processes,** worked out the way the server's Processes rows already do (section 3). |
| G6 | **When the Game card shows (owner).** | **Only while Steam marks a game as running.** The FPS and thread readings run only then too. |
| G7 | **When the AI card shows (owner).** | **Only while the AI server is doing something:** hidden while every entry is Off (section 6). |
| G8 | **"Held back by".** | **One badge on the Game card,** from the readings SRRVRR already has plus the game's busiest thread (section 5). The busiest *thread*, not the busiest core: Windows moves a busy thread between cores, so a maxed-out main thread can show as two or three half-busy cores. |
| G9 | **The AI server holding the card during a game.** | **A warning banner, once per game session,** logged, not sent to Discord (section 7). |
| G10 | **Game start and stop on the history graphs.** | **Logged info events,** which the graphs already draw as markers, without the game's name. |
| G11 | **FPS on the history graphs.** | **Not in this release.** History keeps the highest value in each time slot, which hides FPS drops; graphing FPS well needs a lowest-value line (Not in this release). |
| G12 | **New settings.** | **None.** Steam is found from the registry, RivaTuner by its shared memory; with neither present the card simply never shows. |
| G13 | **A GPU at its power limit** (builder check). | **Counts as "GPU", not "GPU throttled".** An NVIDIA card at its power cap under full load is the card being the limit, which is normal, not a fault. "GPU throttled" is kept for the thermal and hardware-slowdown reasons. *Rejected:* every `gpuLimits` reason as throttled (a GPU-bound game would usually read as a fault). |
| G14 | **Where the Game card lands in a saved layout** (builder check). | **At the end, by the v1.0.0 rule, unchanged** (`normalizeLayout` in `web/app.js`, movable tiles decision D8, test T113-03). The owner moves it once with Edit layout; the README says so. In a page with no saved layout it is first among the wide cards. *Rejected:* inserting new tiles after their default neighbour (changes an approved rule and its test for every later tile, for a one-time drag). **Superseded in v1.5.1 (owner, 2026-12-16, #154):** the card landed at the end and looked missing, so a new tile now goes after its default neighbour. |
| G15 | **How often the game's CPU is read** (builder check). | **Every 5 seconds, from the reading Top programs already takes** (`Get-TopPrograms`: the `Process` category's `% Processor Time` per process id). The per-second loop reads no per-process CPU on the Workstation (it reads the process list only for the Processes card). *Rejected:* a new per-second process read for the game. |
| G16 | **Whether the WSL VM runs for anything else** (builder check: Starting and Not answering show the AI card). | **Only the studio uses it on the dev PC** (checked 2026-12-15: one WSL distro, the AI server's; no Docker Desktop), and the AI server's stop script stops its containers and terminates that distro, so the VM stops and every entry goes Off. Accepted: a shell opened in that distro without the AI server shows the card at Starting. |

## 1. The page

The Workstation page with a game running and the AI server idle (values are examples):

```
+- CPU --------+ +- Memory -----+ +- GPU --------+ +- Video memory -+ +- Network ----+
+- Game ------------------------------------------------------------------------------------+
| [icon] Valheim                  playing 1 h 12 min                  [Held back by: CPU]  |
|        82 FPS   1% low 68   12.1 ms a frame   3440 x 1440                                |
|        CPU 4% (0.9 cores)   RAM 11.0 GB   GPU 34%   Video memory 20.4 GB                 |
+-------------------------------------------------------------------------------------------+
+- AI server --------------------------------------------------------------------------------+
| Main      Idle   holds 15.2 GB                                                              |
| Second    Off                                                                               |
| WSL VM    31.2 of 48 GB                                                                     |
+-------------------------------------------------------------------------------------------+
+- Top programs -----+  +- Storage -----+  +- Flagged -----+   (as today)
```

- **The Game card** is a wide card, `data-tile="game"`, label "Game". Its default place is the first wide card, right
  after the tiles. In a layout the owner has already saved, it was added at the end, as the movable tiles design did
  for every new tile (G14); from v1.5.1 it goes straight after Network there too (#154). Edit layout can move or hide it like any card. It is hidden by SRRVRR whenever no game runs.
- **One row per running game** (normally one). The icon is 32 x 32 px, the size Steam keeps, with the rounded corners
  of the server's Processes row logos.
- **The FPS line:** "82 FPS", "1% low 68", the frame time, and the game's resolution. When RivaTuner isn't running:
  "FPS: RivaTuner isn't running" in gray. When it runs but has no frames for this game yet (loading, or RivaTuner set
  to ignore this game): "FPS: waiting for RivaTuner".
- **The use line:** CPU as a share of the whole machine with cores used in brackets (1.0 = one core flat out), RAM,
  GPU and video memory. Same units and rounding as the Top programs card.
- **The badge:** amber "Held back by: CPU", "GPU", "Video memory" or "GPU throttled"; nothing when nothing is.
- **Hover** on the row: the game's processes (name and count), RivaTuner's graphics API for it (D3D11, D3D12,
  Vulkan), and "Steam app 892970".
- **The Server role's page is unchanged.**

## 2. Spotting a game

Every 5 seconds, in the slow sampler (the Workstation part, `modules/Workstation.psm1`, a new region):

1. **Steam's mark.** Read `HKCU\Software\Valve\Steam`: `SteamPath`, and for each subkey of `Apps` the `Running` value
   (1 while Steam has that app running) and `Name`. Measured with Valheim launched from Steam: `RunningAppID` was
   892970 and `Apps\892970\Running` was 1; with nothing launched, every `Running` was 0, including Wallpaper Engine's
   (started with Windows, not by Steam). Use the `Apps\*\Running` values, so two running apps are both seen.
2. **The game's folder.** Steam's library folders come from `<SteamPath>\steamapps\libraryfolders.vdf` (`"path"`
   entries); the app's folder is `<library>\steamapps\common\<installdir>`, with `installdir` from that library's
   `appmanifest_<id>.acf`. Read both files when an app is first seen running, and keep the answer for that app until
   SRRVRR restarts.
3. **The game's processes.** Every process whose program path is inside that folder (compared case-insensitively,
   with a trailing `\` so `Valheim` doesn't match `Valheim dedicated server`). Measured: Valheim's process runs from
   `...\steamapps\common\Valheim\valheim.exe`; RDR2's folder holds `PlayRDR2.exe` (its launcher) and `RDR2.exe`, and
   both count as the game. A program path that can't be read (a process of another account) doesn't count.
4. **Started and ended.** A game starts when Steam marks it running and at least one of its processes is found. It
   ends when Steam's mark clears or none of its processes is left. The card can lag a game by up to 5 seconds either
   way.

**Time played** counts from the earliest start time of the game's processes, so it survives an SRRVRR restart.

**Limits, accepted and in the README:** a game not started by Steam isn't seen (both of the owner's usual games are
Steam games). A Steam tool or server started from Steam's library (Wallpaper Engine started from the library, the
Valheim dedicated server, a VR dashboard) shows as a game; an ignore list is in Not in this release. For a VR game,
RivaTuner measures the desktop mirror, not the headset.

## 3. The game's numbers

All from readings SRRVRR already takes on the Workstation, summed over the game's processes (section 2) by process id:

| Number | Source | How often |
|---|---|---|
| CPU (% of the machine) and cores used | The `Process` category's `% Processor Time` per process id, which Top programs already reads (`Get-TopPrograms`); cores used = the CPU share times the logical processors / 100, the server's `coresUsed` measure (G15) | Every 5 s |
| RAM | Private working set (`Working Set - Private`), the Top programs measure | Every 5 s |
| GPU % | `GPU Engine` utilization per process, already read every second for the GPU tile (`Get-GpuUsage`'s `ByProcess`): engines summed over the game's processes, then the busiest engine, as the server's Processes rows do | Every second |
| Video memory | `GPU Process Memory` `Dedicated Usage` per process on the chosen card, already read every 5 s for Top programs | Every 5 s |

The per-game maths runs only while a game is running. The Processes rows match by program name; the game matches by
process id (from section 2), so the builder adapts the existing functions rather than reusing them unchanged. The GPU
figure needs the game's process ids in the per-second loop, which runs in its own runspace: the builder chooses how
the slow sampler hands them across (the shared state, as other readings do) and reports what it costs.

## 4. FPS from RivaTuner

**What it reads.** RivaTuner Statistics Server (RTSS) publishes per-application frame data in a named shared memory
block, `RTSSSharedMemoryV2`, laid out as in RivaTuner's own SDK (`SDK\Include\RTSSSharedMemory.h` in its install
folder). Measured on the dev PC (RTSS 7.3.7, 2026-12-15) with a read-only check run **without administrator**:
signature `RTSS`, layout version 2.21, 256 app slots of 12,416 bytes; Valheim's slot showed 82 FPS, 12.1 ms a frame,
3440 x 1440, D3D11.

- **Open read-only:** `MemoryMappedFile.OpenExisting('RTSSSharedMemoryV2', MemoryMappedFileRights.Read)` and a
  read-only view. No other access, ever (a static test checks it).
- **Trust the header, not fixed offsets.** Check the signature (`0x52545353`; `0xDEAD` or anything else = no data)
  and a version of at least 2.5 (where the frame-time list starts). Find slots from the header's entry size, array
  offset and count. Field offsets inside a slot follow the SDK header with standard (8-byte) alignment, which the
  measured layout confirmed (the per-process counter array sat at 9,344 bytes into each slot, as standard alignment
  puts it). A header that doesn't add up is "no data", never a guess.
- **The game's slot** is the one whose process id is one of the game's processes with a non-zero frame count. RTSS
  also attaches to non-games (measured: Claude, qBittorrent, Steam's overlay, all with no frames); they're ignored.
- **FPS** = `1000 * dwFrames / (dwTime1 - dwTime0)`, RivaTuner's once-a-second figure. **Frame time** = `dwFrameTime`
  (microseconds). **Resolution** = `dwResolutionX` x `dwResolutionY`.
- **The 1% low (G3).** RTSS keeps the last 1,024 frame times in a ring (`dwStatFrameTimeBuf`, with its write position
  `dwStatFrameTimeBufPos`) whether or not its statistics recording is on (measured: full after a few seconds, with
  recording off). Each second SRRVRR copies the frame times written since its last read into its own list of the
  last 60 seconds, and the 1% low is `1,000,000 / (the 99th-percentile frame time)`. If more than 1,024 frames arrived
  since the last read (over 1,024 FPS), it takes the whole ring. Measured on the ring alone (about 12 s at 82 FPS):
  20, 25, then 68 FPS as the loading stutters rolled out; the 60-second list smooths that.
- **When it runs:** every second in the fast loop, only while a game is running. Reading one slot and the ring is a
  few kilobytes; the story measures it and moves it to the slow sampler if it costs more than a few milliseconds.
- **States:** `ok`; `off` (no shared memory: RivaTuner isn't running); `waiting` (RivaTuner runs but this game's slot
  has no frames yet). The 1% low shows once the list holds 10 seconds of frames.

**The owner's part:** RivaTuner installed (done 2026-12-15) and set to **Start with Windows**; the README says so.

## 5. What's holding the game back

One badge, the first of these that holds, evaluated every 5 seconds over the last 5 seconds. A badge shows after it
holds for two passes in a row (10 s) and clears after two passes without it, so it doesn't flicker:

1. **Video memory:** the existing spill rule is on (`gpuSpill`).
2. **GPU throttled:** the GPU limits list (`gpuLimits`) holds `'thermal'` or `'slowed'`.
3. **GPU:** the GPU (busiest engine, the GPU tile's figure) at 95% or more, or `gpuLimits` holds `'power'` (the card
   at its power limit is the card being the limit, G13).
4. **CPU:** the game's busiest thread used 90% or more of one core, and the GPU was under 90%.
5. Otherwise no badge, which includes a game held at a frame cap or V-Sync.

**The busiest thread** is the largest increase in CPU time among the game's processes' threads over the 5 seconds
(`Process.Threads`, `TotalProcessorTime`), in the slow sampler. Measured with Valheim (141 threads): 13 to 21 ms a
read, without administrator. While the game sat in the background: busiest thread 29% of a core, GPU 34%, so no badge.

## 6. The AI card on demand

- **Hidden while every entry is Off,** and while `ComfyUi` is empty (as today). Shown when any entry is Starting,
  Idle, Working, Not answering or Unknown, so a crashed AI server (Not answering) still shows.
- **While it's hidden, the WSL VM line** moves to the Memory tile's hover, as the workstation design already does
  when no AI server is configured.
- **The readers don't change.** They already make no request while nothing listens on an entry's port; the cheap
  "is anything listening" check every 5 seconds stays, or SRRVRR couldn't notice the AI server starting.
- **Why Starting and Not answering can show it** without the card staying up all day: on the dev PC only the AI
  server uses WSL, and its stop script terminates its distro, so the VM stops and the entries go Off (G16).
- This is a page change only: `/stats` still carries `ai` with every entry.

## 7. Alerts and history markers

New event types in `modules/Events.psm1` (`$script:EventTypes`). Data is counts, minutes, gigabytes and the owner's
own AI server entry names; never a game's name or Steam app number.

| Type | Severity | Banner | Logged | When | Text |
|---|---|---|---|---|---|
| `game-start` | info | no | yes | A game starts (section 2) | "Game started" (a marker on the graphs) |
| `game-stop` | info | no | yes | It ends | "Game ended", "after 72 min" |
| `game-ai-vram` | warn | yes | yes | A game is running and the AI server's entries hold 1 GB or more in all (`holds`) for 10 s; at most once per game session | "AI server is holding video memory", "Main 15.2 GB while a game runs" |

- **None of the three go to Discord** (an exception in the notice route, `Get-NoticeRoute`): they happen while the
  owner is at the PC.
- **Logged events are already markers** on the history graphs (`/events`), so start and stop show on every graph's
  timeline with no change to history.
- The existing `vram-spill` alert still fires during a game, and still goes to Discord as today.
- Maintenance and the repeat rules work as today.

## 8. Game icons

- **New route `GET /game-art?app=<n>`.** `n` is 1 to 10 digits and must be an app SRRVRR has seen running since it
  started; anything else is 404. No other part of the request reaches a file path.
- **The file:** in `<SteamPath>\appcache\librarycache\<n>\`, the `.jpg` at the folder's top level whose name is 40
  hex characters (Steam's 32 x 32 icon; measured for both games, in Steam's newer layout with other art in hashed
  subfolders and in its older flat layout). At most 64 KB. Served as `image/jpeg` with `Cache-Control: max-age=86400`.
- **No icon found** (a Steam layout change, or a game Steam has no art for): the card shows a plain gamepad icon
  (inline SVG, Lucide, ISC, credited in the README like the other icons).
- The page asks for the icon with an `<img>` whose address is the host's own (section 9). Steam's art belongs to the
  game's publisher and stays on the PC: the README says so; nothing is committed.

## 9. Side by side and the phone

- The Game card renders from one host's `/stats` passed in, like the workstation design's cards, so the PC's column
  in side by side draws it with the PC's data.
- The icon's address is built from the host's base address (`<host>/game-art?app=<n>`), so the server's page shows the
  PC's game icon. An `<img>` needs no CORS; the PC's host-name check applies as for `/stats`.
- The AI card rule (section 6) is per host, so in side by side each column hides its own AI card.

## 10. Data sources and what they cost

| Data | Source | Where | Measured on the dev PC (2026-12-15) |
|---|---|---|---|
| Steam's running mark, names | `HKCU\Software\Valve\Steam` | Slow sampler, 5 s | Registry read, under a millisecond |
| The game's folder | `libraryfolders.vdf`, `appmanifest_<id>.acf` | Once per app | Two small text files |
| The game's processes | Program paths of running processes | Slow sampler, 5 s, only while Steam marks an app running | To measure in story 1 |
| GPU % | Already read | Fast loop | No new read (the game's process ids are handed across, section 3) |
| CPU, RAM, video memory | Already read for Top programs | Slow sampler | No new read |
| FPS, frame times | RTSS shared memory, read-only | Fast loop, only while a game runs | To measure in story 2 (a few KB per read) |
| Busiest thread | `Process.Threads` CPU times | Slow sampler, only while a game runs | 13 to 21 ms, 141 threads (Valheim) |
| Icon | Steam's picture cache | On request, cached by the browser for a day | 1 to 2 KB per game |

Nothing slower than about 50 ms goes in the fast loop (`AGENTS.md`).

## 11. Settings

None (G12). With no Steam, or no game running, the Game card never shows; without RivaTuner the card shows its
numbers and "FPS: RivaTuner isn't running".

## 12. Contract changes

All additions (the 1.0 rule: add, never rename, remove or change a type).
- **`/stats`, Workstation only:** `games[]`, empty when none runs. Each: `{ appId, name, startedTs, cpu, cores, mem,
  gpu, vram, fpsState, fps, frameMs, low1, resX, resY, api, heldBack, procs[] }`, where `fpsState` is `'ok'`, `'off'`
  or `'waiting'`; `fps`, `frameMs`, `low1`, `resX`, `resY`, `api` are `null` unless `ok`; `heldBack` is `''`,
  `'vram'`, `'throttled'`, `'gpu'` or `'cpu'`; `procs[]` is `{ name, count }`. `name` is Steam's name for the app, on
  the live `/stats` only.
- **New route:** `GET /game-art?app=<n>` (section 8). Not in the CORS list: images don't need it.
- **Events:** `game-start`, `game-stop`, `game-ai-vram` (section 7). An older page shows an unknown type by its name.
- **The Server role's `/stats`** is unchanged; the existing shape test proves it.
- **`/history`:** unchanged.
- **The project map** (governance `PROJECTS.md`) records the new field and route.

## 13. Admin

- **The startup log gains:** `Games: Steam found, watching for a running game` or `Games: Steam not found, no Game
  card`, and `RivaTuner: shared memory found (layout 2.21)` or `RivaTuner: not running, no FPS until it starts`.
- **The daily log and the Flagged list** show `game-start`, `game-stop` and `game-ai-vram` in the existing format, with
  no game names.
- **README:** a "Games" section: what the Game card shows, that it needs games started from Steam, RivaTuner with
  Start with Windows for FPS, the badge rules, the limits in section 2, and where the icons come from.

## 14. Testing, budgets and rollout

**Tests** (ids added to the test plan, which the traceability test checks):
- **Pure functions, fully tested:** `libraryfolders.vdf` and `appmanifest` parsing (several libraries, quoted paths
  with escaped backslashes, junk); matching processes to a game's folder (case, the trailing `\`, `Valheim` versus
  `Valheim dedicated server`, unreadable paths); game start and end, including two games at once; the RTSS reader on
  recorded bytes (a fixture built to the SDK layout with made-up process names: a bad signature, `0xDEAD`, an old
  version, a header that doesn't add up, no frames, the ring wrapping, more than 1,024 frames between reads); the 1%
  low maths; the badge order and its two-pass hold; `game-ai-vram` once per session; the AI card's shown or hidden
  rule for every state; `/game-art` validation (letters, 11 digits, an app never seen running, a missing icon, a file
  over 64 KB).
- **Readers are injected** (the `Readers` pattern of `New-WorkstationContext`), so no test touches the registry,
  Steam's files, other processes or RTSS.
- **Static checks:** the RTSS reader opens the shared memory with read rights only (no `ReadWrite`, no `Write`); the
  art route builds its path from Steam's folder and the validated number only; no game name reaches an event's data.
- **The page:** the Game card in each state (no game, `ok`, `off`, `waiting`, each badge, two games, no icon) rendered
  from a host's `/stats` passed in, and the AI card's rule, in the existing JavaScript tests.

**UAT,** on a test build (`tools\New-TestBuild.ps1`) in its own folder on port 8091, unelevated, on the dev PC, about
15 minutes per story; the steps are under [Proposed stories](#proposed-stories).

**Budgets,** against the workstation baseline (`tools\budgets.workstation.psd1`): no change with no game running; with
a game running, CPU at most 1% of the machine on average, the fast tick's median within the existing tolerance, and
the slow sampler's worst pass reported.

**Release and rollout:** v1.4.0: the release PR, tag and GitHub release as usual; the server gets it through the boot
launcher (nothing changes there: the Server role is unchanged); the owner installs it on the dev PC by hand as for
earlier releases. **Rollback:** the previous release's files; nothing here changes stored data.

## Dependencies

- **RivaTuner Statistics Server** on the dev PC, running and set to Start with Windows (the owner's). Installed
  2026-12-15 (7.3.7).
- **Steam** on the dev PC, with games started from it.
- **Governance:** `PROJECTS.md` records `games[]` and `/game-art` (one small records story, as D17 was for v0.10.0).
- **The boot launcher (server-autostart):** carries the release to the server as usual; no new files.
- **Nothing else:** no ports, firewall rules, accounts or shares change.

## Not in this release

- **FPS on the history graphs** (G11). Two ways later: a lowest-value history line for FPS, or a "worst frame time"
  line, which the existing highest-value history already shows well (a spike is a stutter).
- **Games not started by Steam,** and an ignore list for Steam tools and servers started from Steam.
- **Ping, jitter and packet loss,** and the CPU clock and "held back" on the CPU tile (both parked by the owner,
  2026-12-15).
- **Game names in history, logs or Discord.**
- **Steam's other art** (the banner and cover).
- **Changing anything in RivaTuner,** or installing it.

## Proposed stories

One PR each, stacked in this order; each becomes an issue in the v1.4.0 milestone once the owner approves.

| # | Story | UAT (on the dev PC) |
|---|---|---|
| 1 | **Spotting a game and the Game card:** Steam's mark, the game's folder and processes, time played, the game's CPU, RAM, GPU and video memory, the card and its place in the layout, `/game-art` and the icon, `game-start` and `game-stop` | Launch Valheim: the card appears within 5 s with its icon; its numbers match Task Manager's Details tab within about 10%. Close it: the card goes, and the graphs show start and end markers. Wallpaper Engine running alone shows no card. RDR2: one row for its launcher and game. |
| 2 | **FPS from RivaTuner:** the read-only reader, FPS, frame time, resolution, the 1% low, the three states | With RivaTuner running, the card's FPS matches RivaTuner's own on-screen FPS. Stop RivaTuner: "isn't running". Start it again: FPS returns without restarting SRRVRR. |
| 3 | **What's holding it back:** the busiest thread and the badge | Play Valheim somewhere busy: the badge matches what the numbers say (expected: CPU). Cap the frame rate low: no badge. A GPU-heavy scene in RDR2 at the power limit reads "GPU", not "GPU throttled". |
| 4 | **The AI card on demand and the AI alert:** the card's rule, the WSL VM line's move, `game-ai-vram` and the Discord exception | AI server off: no AI card, WSL line on the Memory tile's hover. Start it: the card appears at Starting. With it holding memory, launch a game: one amber banner, nothing in Discord. |
| 5 | **Release v1.4.0,** the README's Games section and the records story | The owner's install on the dev PC shows the Game card during a game, and the server's page is unchanged. |
