# Changelog

All notable changes to SRRVRR are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html). While the version is `0.x`, the
project is still settling: new minor versions may include breaking changes, which are always
called out under **Changed** or **Removed** with upgrade notes.

## [Unreleased]

### Added
- **Player reports in Discord.** When a player leaves Valheim, the message says how their session went: BAD, ROUGH or NO PROBLEMS SEEN, and why (a lost connection, Valheim going down, slow or missing replies, coming straight back), with the server's typical and slowest reply, the longest save pause and the deaths. It is read from Valheim's log and SRRVRR's own readings, with no mod. The same message is edited if the player comes back within 5 minutes, or if Valheim goes down within a minute of them leaving. Each player's own connection is not measured yet, and the report says so. Turn it off with `PlayerReports = $false`. New file: `modules\Sessions.psm1`. (#181)

### Changed
- **The "left" message in Discord is now the report above** by default, about 2 seconds after the player leaves. Joins are unchanged. (#181)

### Fixed
- **A crash after Stop and then Start counts as a crash.** For 10 minutes after the page's Valheim Stop, Valheim going down was taken as asked for, even when Start had been pressed since. Start now ends that. (#181)
- **Discord names the right player after a death.** When a player died while somebody else was loading in, the newcomer was announced under the dead player's name, and later left under it too. (#181)
- **A message when Valheim goes down with players online.** After a crash or a restart, the players who had been online were dropped without a word. One message now lists them and how long each had played. When you stop Valheim with the page's button or during Maintenance, each gets the usual "left" message instead. (#181)
- **SRRVRR restarting no longer loses track of who is online.** It reads Valheim's log again, without announcing anything old, so a player who joined before the restart still gets a "left" message. (#181)
- **A player's name can't be a link.** A name such as `[text](address)` showed as a clickable link in the Discord messages. Brackets and `://` are now removed, as back-ticks and asterisks were. (#181)
- **Two players joining at the same moment** could be announced with each other's Steam ID. SRRVRR now uses the pairs it has already seen, and says when it isn't sure. (#181)
- **A player who reconnects before Valheim has dropped their old connection** was lost from the notices. They now leave once and join again. (#181)

## [1.6.0] - 2026-12-29

### Added
- **The SRRVRR mark on SRRVRR's window.** The console window SRRVRR runs in shows the SRRVRR mark on the taskbar and title bar instead of the console icon. A window hosted by Windows Terminal keeps the terminal's icon. (#158)
- **SRRVRR Control.** A small window (`SRRVRR Control.ps1`, with a desktop shortcut) shows whether SRRVRR is running and has Start, Restart and Stop buttons, with progress and a log while each runs out of sight. On a Workstation, Start first installs the newest release from GitHub: the settings, history and logs are kept, the replaced files are backed up under `backup\` (the last 3 kept) and every copied file is checked by SHA-256. The README gains a Recovery section. (#160)

### Changed
- **Game graphs fill their tiles.** The Game card's four tiles share the card's width equally (2 by 2 on a phone), and each 60-second graph is as wide as its tile and taller, redrawn when the window is resized. (#157)
- **A stopped game stays on the Game card for 1 min 15 s.** Its row stays after the game closes, its numbers at 0 and its graphs winding down, with "stopped after" and how long it ran; then it goes. Starting the game again replaces it at once. (#171)
- **The GPU tile names the card on a Workstation.** The card's name (e.g. NVIDIA GeForce RTX 4090) is the tile's first line again, with power, clock and fan on a second line, and the clock reads as now / max, e.g. `45 of 450 W · 705 / 3,105 MHz · fan 30%`. The graph's key (dashed °C, dotted power) moves to the right end of that line, behind a thin rule, so the tile keeps two lines of text. The Server's GPU tile is unchanged. (#175)
- **The GPU clock is coloured against the card's stock top clock.** Cards don't report a factory clock, so the top clock the driver reports the first time SRRVRR sees a card is kept as its stock top (`state\gpu-stock.json`, by card name; a later overclock can't move it). The clock turns yellow at 98% of it or more, red above it, and gets a fire emoji at 5% or more above it; hover the clock for the stock top. Delete the file to learn it again. Workstation only. (#176)
- **The Video memory tile shows how busy the memory is.** After the shared memory, e.g. `shared 0.1 GB · bandwidth 10%`: the share of time the video memory was being read or written, from the same `nvidia-smi` call every 5 seconds. NVIDIA cards only. (#177)

### Fixed
- **Bookmarks keep the SRRVRR mark.** The page's icons (`/img/*`, `/favicon.ico`) and the app manifest may now be kept by the browser for a day (`max-age=86400`), so bookmarks and tabs show the SRRVRR mark instead of a globe; everything else is still never cached. Open the page once in a normal (not private) window to pick it up. (#159)
- **Alert banners close by themselves again.** A banner closes 15 minutes after it was first on screen, by the clock, also when the window is minimized or behind a full-screen game (before, a hidden page never counted the time, so banners stayed). None stays more than 60 minutes. A **Clear all** button shows with 2 or more banners. (#162)
- **Tests check the machine first.** T133-11 no longer assumes there is no `Z:` drive: it finds a drive letter the PC does not have (and also checks a folder under a file); T47-39, which needs administrator, says it was skipped instead of failing when run without it. Nothing in SRRVRR changes. (#168)
- **A click in SRRVRR's window no longer freezes it.** In a classic console window, a click started a text selection, and Windows paused SRRVRR until it was cleared, so the page stopped updating. SRRVRR now turns click-to-select off for its own window at startup; to copy text from it, use the window menu (Edit > Mark), which still pauses SRRVRR until you finish. The log says `Click-to-select: off`. (#173)

## [1.5.1] - 2026-12-16

### Fixed
- **A new tile lands at its usual place in a saved layout.** With a layout arranged in Edit layout, a tile a later version adds (such as the Game card) went to the very end of the page, below Storage and Flagged, and looked missing. It now goes straight after the tile it follows on a fresh page, so the Game card is after Network. Your own order, sizes and hidden tiles are kept. (#154)

## [1.5.0] - 2026-12-16

### Added
- **60-second graphs on the Game card.** A tile for each of CPU, RAM, GPU and video memory shows its value and a graph of its last 60 seconds, scaled to its own data, with a hover box giving the reading under the pointer and the low and high. The FPS line gains the high and low of the last 60 seconds. SRRVRR keeps the readings, so a page refresh keeps them. `/stats` `games[]` gains `trend`. (#150)

## [1.4.0] - 2026-12-16

### Added
- **The Game card (Workstation).** While Steam has a game running, a card shows its icon, name, time played and its own CPU, RAM, GPU and video memory. `/stats` gains `games[]` and a new route `/game-art?app=<n>` serves the icon from Steam's picture cache. Game start and end are logged events (`game-start`, `game-stop`) with no game name, and never go to Discord. (#140)
- **FPS from RivaTuner.** With RivaTuner Statistics Server running, the Game card shows FPS, the 1% low, the frame time and the resolution, read from RivaTuner's shared memory read-only; without it the card says so, and FPS returns by itself when RivaTuner starts. (#141)
- **What's holding the game back.** A badge on the Game card: video memory, GPU throttled, GPU or CPU, from the game's busiest thread and the GPU readings; it shows after 10 seconds and clears after 10 seconds without it. (#142)
- **An alert for the AI server during a game.** A new amber `game-ai-vram` alert (once for each game, never to Discord) says when the AI server holds 1 GB or more of video memory while a game runs. (#143)

### Changed
- **The AI server card shows only while an entry is not Off.** It used to show whenever `ComfyUi` was set; now it is hidden while every entry is Off, and the WSL VM line moves to the Memory tile's hover meanwhile. (#143)

## [1.3.0] - 2026-12-15

### Added
- **A green OK for a problem that ended.** Plex or Valheim back, a drive with space again and video memory no longer spilling are now OK (green, on the Flagged list and in Discord), not warnings or info. These notices now go to Discord too, to the channel the problem went to. The API's `severity` has a new value, `ok`. (#133)
- **The SRRVRR logo as the Discord avatar,** and a failed reading's notice now names the reading and the cause. (#133)

### Changed
- **SRRVRR stopping is a warning** when it was closed on purpose (it was info), and an **Error** when it was not: a crash or refusal to start now raises `crashed`, and a run that was killed or lost power is reported at the next start (a marker file in the data folder's `state` folder; a planned Windows restart is only a warning). (#133)
- **Valheim going offline is an Error** unless the page's Stop button was used in the last 10 minutes (then a warning). It goes to the Valheim channel. A stop from the game's console or the autostart scripts counts as unexpected unless Maintenance is on. (#133)
- **The red `flag` severity is shown as "Error"** on the page and in Discord (the API value is unchanged). Discord notices carry the severity as a footer. (#133)
- **Banners stay 15 minutes** on the page before they close by themselves (it was 60 seconds). (#133)

## [1.2.0] - 2026-12-15

### Added
- **Side by side.** With `PeerUrl` set to another SRRVRR machine's address, one page shows both machines in two columns (one column with a switch on a narrow screen), sharing the time range, zoom and hover; `PeerOrigins` lists the page origins that may read this machine's `/stats`, `/history` and `/events` (CORS, GET only). With `PeerUrl` empty nothing changes. (#128)

## [1.1.1] - 2026-12-15

### Added
- **The final SRRVRR logo.** The blue and navy S replaces the placeholder in the browser tab, the phone home screen, the installed-app icon and the Windows shortcut. Each icon is the logo on a white rounded tile, so it reads on a dark taskbar or tab. The SVG favicon is gone (the PNG and `.ico` files carry it). To change it, replace `tools\icon\srrvrr-master.png` and run `tools\New-Icons.ps1`. (#121)

### Fixed
- **Discord notices never sent.** The Discord sender read a variable that was never set, which strict mode refuses, so the first send always failed (the page logged "couldn't send the Discord notice"). It now sets the variable when the module loads. (#131)

## [1.1.0] - 2026-12-12

### Added
- **Graph ID.** Hovering a graph now also shows each line's value in a small box beside the hover line, on every graph, in the line's colour. The line at the top still shows every value with the time. (#124)

## [1.0.0] - 2026-12-08

First 1.0 release: the web API (routes and fields) is now frozen, so fields and routes may be added but never renamed,
removed or changed in type.

### Added
- **The SRRVRR icon (placeholder art).** One mark for the browser tab, the phone home screen and Windows: `/favicon.ico`,
  an SVG and PNG icons and an `apple-touch-icon` in the page, `/manifest.webmanifest` (named after the page's DisplayName, so
  several copies can be told apart), and `SRRVRR.ico` with `Create-Shortcuts.ps1` for Desktop and Start-menu shortcuts. The
  art is drawn by `tools\New-Icons.ps1` and is a placeholder: replacing it with the final icon is tracked in #121. README:
  Icons and adding SRRVRR to a phone.
- **Valheim Start and Stop buttons.** With `ValheimControlToken` set, the header shows **Valheim Start** and **Stop**. They
  run the server apps' `Start-ServerApps.ps1` / `Stop-ServerApps.ps1` with `-App Valheim` (never SRRVRR or Plex, so the page
  stays up), from any browser on your network or your phone. The browser asks for the token once and remembers it; Stop asks
  to confirm. Messages say what happened (started, wrong token, still running, too many requests). `/stats` gains
  `valheimControl` when the buttons are on. README: the `ValheimControlToken` row.
- **Remote access with Tailscale.** New setting `AllowedHostNames` (up to 8 full DNS names): a name a reverse proxy puts in the
  `Host` and `Origin` headers, accepted with no port over http or https, so `tailscale serve` can put an https address on the page
  while SRRVRR stays on loopback. Every other name is checked as before. README: a Remote access with Tailscale section and the
  `AllowedHostNames` row.
- **Movable tiles.** **Edit layout** in the header lets you drag the tiles into any order, switch each between half and full
  width, and hide the ones you don't use, with a **Show** list for the hidden ones and **Done** and **Reset**. Up and down
  arrows do the same from the keyboard or a small phone. Each browser keeps its own layout (a phone and a PC can differ), a
  corrupt or older layout falls back to the original page, and a tile added by a later version appears at its default place.
  Tiles SRRVRR hides by itself stay hidden. No new setting and no new request. README: Arranging the page.

## [0.12.0] - 2026-12-05

### Added
- **Discord notices for Valheim players.** With `DiscordWebhookUrl` set (Server only; off by default), SRRVRR follows
  Valheim's console log (`<ServerAppsFolder>\Logs\Valheim-console.log`) and posts the player's character name, Steam ID
  (linked to the Steam profile) and the time when someone joins or leaves. Valheim's log has no Steam names, so the name is
  the one chosen in game. Names cannot ping anyone, and a failed post is logged without the address and never stops SRRVRR.
  New settings `DiscordWebhookUrl` and `ServerAppsFolder` (default `C:\ServerApps`). This is the first outbound connection
  SRRVRR makes: the test that kept network code out of every module but the Workstation one now allows this module too.
- **General Discord notices.** With `DiscordNoticeWebhookUrl` set (a server or a workstation; off by default), warnings
  and flags (a service offline, a drive filling, SRRVRR started or stopped) go to a second webhook, and nothing is sent
  while Maintenance is on. Anything about Valheim goes to `DiscordWebhookUrl` instead.
- **Valheim control backend.** `POST /valheim` with `{"action":"start"}` or `{"action":"stop"}` runs the server apps'
  `Start-ServerApps.ps1` or `Stop-ServerApps.ps1` with `-App Valheim` (never SRRVRR or Plex), behind `ValheimControlToken`
  (24 to 128 characters; off when empty) and the same header and origin checks as Maintenance. SRRVRR must run as
  administrator or SYSTEM. The page buttons are not built yet. New events `valheim-start`, `valheim-stop` and
  `valheim-control-refused`.

## [0.11.2] - 2026-12-03

### Fixed
- A copy installed from GitHub's release zip showed no version (`dev`, or `unknown` once a test copy's `VERSION` was removed): the zip had no `VERSION` file. The repository now has one holding a placeholder (`export-subst` in `.gitattributes`) that GitHub fills in with the release tag, so the page shows `v0.11.2` and so on. A checkout shows `dev`.

## [0.11.1] - 2026-12-03

### Changed
- (#107) **Test copies keep to ports 8190-8199, and a taken port is refused.** A copy built by `tools\New-TestBuild.ps1`
  (its folder has `TESTBUILD.txt`) now stops with a settings error (exit 2) if its `Port` is not from 8190 to 8199, so one
  started by hand can't take a production port (8090-8099); the build tool's default is 8199 and it refuses other ports.
  Any copy whose `Port` already has a listener now stops at once with "port N is already in use by another program" and
  exit 3 (a refusal), where it used to fail later with exit 1. The production copy, with no `TESTBUILD.txt`, is unchanged.
  README: the `Port` setting and the exit-code table.

## [0.11.0] - 2026-12-03

### Added
- (#102) **What happened.** A summary line above the graphs ("Last 24 h: 2 alerts · restarted at 3:02 AM · CPU peak 93% at
  2:14 AM · ..."; "alerts unknown" until the alert list loads), alert markers on every graph (amber warn, red flag,
  gray info, with their text on hover), a dashed GPU temperature line and, on a Workstation, a dotted GPU power line (%
  of the power limit) on the GPU graph, and an Activity graph on the Server (Plex streams, Plex transcodes and Valheim
  players as step lines) when Plex or Valheim is watched. Page only; `/stats` and the config are unchanged. README:
  "24-hour history".
- (#101) **The page: ranges, zoom and the hover readout.** Range buttons (Live, 15m, 1h, 6h, 24h) choose how much every
  graph shows, and each browser remembers its choice. Drag across a graph on 1h, 6h or 24h to zoom to that part (the
  smallest window is a minute); Back or any range button returns. Moving the mouse over a graph shows the time and the
  values of every graph at that moment, with `n/a` where a reading is missing; it works in Live and 15m too. Page only;
  `/stats` and the config are unchanged. README: "24-hour history".
- (#100) **The 24-hour history, in the server.** SRRVRR keeps one sample every 10 seconds of each graph line, the highest
  reading in that window, for 24 hours: 8,640 samples a line in memory, and hourly files in `state\history24\`
  (numbers only; files over 25 hours old are deleted, the folder stays under 10 MB; older versions ignore it). After a
  restart the files are read back, and the time it was stopped is a gap. `/history?range=1h|6h|24h` and
  `/history?from=<ms>&to=<ms>` return at most 900 points a line, each the peak of its bucket, with `loading`; `/history`
  with no query is unchanged. `tools\Measure-SRRVRR.ps1` now times `/history?range=24h` (budget 50 ms p95 and 100 KB).
  README: "24-hour history".

## [0.10.0] - 2026-12-02

There is no 0.9.0: the transfer monitor planned for it was shelved before release.

### Added
- (#90) **Roles and the host name.** A `Role` setting (`'Server'` by default, or `'Workstation'`) and a `DisplayName`.
  The header and the browser tab show the host name, and `/stats` gains `hostName` and `role`. A Workstation runs no
  Processes rows and no per-program network tracking, and its graph history gains `vram` and `vramShared` lines (filled
  by later changes). The page picks its cards by role. The Server is unchanged. README: "Running on a workstation".
- (#91) **Video memory and GPU detail** (Workstation). A Video memory tile with its own graph: dedicated memory in use
  of the card's total (nvidia-smi's on NVIDIA, as Task Manager shows it; Windows' own figure is a little short), shared memory beside it, and **Spilling into RAM** when the card has been 95% full with 1 GB or
  more of shared memory in use for 10 seconds (it clears after 30 seconds below 90%, or below 0.5 GB shared). The GPU
  line gains power, clock and fan, and a Hot, Power limit or Slowed badge, from `nvidia-smi`. Two new alerts,
  `vram-spill` (banner) and `vram-spill-ended` (logged). `/stats` gains `gpuMemTotal`, `gpuShared`, `gpuSpill` and the GPU detail
  fields on a Workstation only. The Server is unchanged.
- (#92) **Memory detail and top programs (Workstation).** A line under the Memory tile with committed memory against
  its limit and paging in (amber at 90% committed), and a Top programs card: the 5 programs using the most video
  memory and the 5 using the most RAM, at most 8 rows, with their CPU. The WSL VM (`vmmemWSL`) is one of the
  programs, against the cap from `.wslconfig` (or half of RAM). `/stats` gains `memCommit`, `memCommitLimit`,
  `memPageIn`, `wsl`, `top` and `workstationError` (a short label; the full message goes to the log), all Workstation only; the Server is unchanged.
- (#93) **The AI server card.** On a Workstation, a `ComfyUi` setting (up to 4 entries of a name and a port on this PC)
  adds an AI server card: each ComfyUI's state (Off, Starting, Idle, Working, Not answering), the queue and how long
  it has worked, what it holds in video memory, the last batch, and the WSL virtual machine's memory. Two new alerts, "AI
  job finished" and "AI server stopped answering during a job". SRRVRR only ever sends two `GET` requests to
  127.0.0.1 and keeps a handful of numbers from the replies, and skips a port that nothing listens on (after one 300 ms connect check) instead of waiting for Windows to
  refuse the connection. README: "The AI server card".
- **Design for SRRVRR on a workstation** ([docs/specs/2026-11-26-srrvrr-workstation-design.md](docs/specs/2026-11-26-srrvrr-workstation-design.md)):
  a `Role` setting so a second copy can run on a PC, with video memory (and spilling into system RAM), GPU and memory
  detail, a Top programs card and an AI server card in place of the server's Processes and Transfers cards, designed so
  the two can later sit side by side. With its implementation plan and test cases
  ([docs/plans/2026-11-26-srrvrr-v0.10.0-implementation-plan.md](docs/plans/2026-11-26-srrvrr-v0.10.0-implementation-plan.md)).
  Design only; nothing changes yet.

### Fixed
- `state\history.json` could now and then fail to save when another program,
  such as a scanner or indexer, held the file for a few milliseconds while SRRVRR swapped in the new copy. The swap
  now retries up to 4 times, 25 ms apart; a file that stays locked still reports a failed save as before.
- The slow sampler's drive pass could stall for about 21 s, every few minutes, on a PC with disconnected mapped network drives: it asked WMI for every logical disk, and WMI waited on each unreachable share. Nothing else in the slow sampler (GPU temperature, the Workstation's readings) ran meanwhile. It now asks only for removable and fixed drives (DriveType=2 OR DriveType=3), plus the drive of each data folder whatever its type (a RAM disk, say), so slow WMI calls on network, CD and other drives are avoided and the Storage card shows the same drives as before.
- (#81) CPU and GPU percentages were rounded to a whole number by the 100% cap: Windows PowerShell picks the integer
  overload of `[math]::Min(100, ...)`, so 79.9 became 80. The caps now use `100.0`; tests check that 79.9 stays 79.9
  and that no module writes the cap the old way.

## [0.8.0] - 2026-11-11

Alerts and drives: the page and `/stats` show which version is running, every alert says when it happened in
one 12-hour format, banners stay a minute, a drive that is filling or almost full raises an alert, and the event
log's day window is right across clock changes. **Upgrading:** replace the code folders and files (see the
README's Settings) and install a boot launcher release that writes `VERSION` and knows the new files first. The two
new settings are optional; an older version warns about and ignores them.

### Added

- Tests for clock changes and midnight (`tests\Clock.Tests.ps1`): dated log files, log retention, the /events
  window and history across the spring and fall changes (#66).

- **The version on the page and in `/stats` (#62).** SRRVRR reads the one line in its `VERSION` file at
  startup and shows it in the page header and as `version` in `/stats`. Anything that isn't a release tag
  shows in amber; no file means `dev`, and a file that isn't one printable ASCII line of 1 to 64 characters
  means `unknown`, with the problem in the startup log. Test copies from `tools\New-TestBuild.ps1` write
  `VERSION` as `test-<ref>+<commit>`.

- **A warning when a drive is nearly full (#65).** The Storage bar turns amber at 85% used and red at 95%, and
  SRRVRR raises a banner and a log entry when a drive becomes "filling" or "almost full", and a quiet entry when
  it has space again. A drive has to fall 2 points below a threshold before its level drops, so one hovering
  there doesn't flap. The thresholds are the new settings `DriveWarnPercent` (85) and `DriveFullPercent` (95),
  each a whole number from 50 to 99 with the first below the second. The server decides the level (`level` on each
  drive in `/stats`); the page only colors by it. New events: `drive-filling`, `drive-full`,
  `drive-space-ok`, with only the drive letter, used percent and free GB.

### Changed

- **Alert times, one 12-hour format, and banners that stay a minute (#63).** Every banner now ends with the time
  it happened, every time on the page (banners, the Flagged list, "Maintenance until 3:30 PM") uses one
  12-hour format in the browser's own time zone, and a banner closes after 60 seconds on screen instead of 15
  (seconds in a background tab still don't count).

### Fixed

- **The /events window across a clock change.** `/events?days=N` now starts at local midnight of the first day with
  that day's own offset, so it is no longer an hour off when the clock changed in between (#66).

## [0.7.0] - 2026-11-05

The core: SRRVRR becomes modules with tests, keeps 15 minutes of graph history, decides alerts on the server
with a 31-day event log and a crash log, adds Maintenance and a Flagged list, and stops cleanly with exit
codes a boot launcher can act on. **Upgrading:** replace the code folders and files (see the README's
Settings), and install a boot launcher release that knows the new `modules` and `web` files first.

### Added

- **Alerts decided on the server, an event log, Maintenance and a Flagged list.** SRRVRR now spots
  Valheim players joining and leaving, Valheim or Plex going offline or not answering, drive
  health changes, a missing data drive, Windows waiting to restart and its own problems by itself,
  with no page open, and every page shows the same banners. Warnings and flags go to
  `logs\events-YYYY-MM-DD.jsonl` (counts only, never names). Logs older than `LogRetentionDays` are
  removed (the newest 7 days always stay). A **Maintenance** checkbox silences banners and dings in
  every browser for `MaintenanceHours`, survives a restart, and logs who changed it; the **Flagged**
  card lists the last 31 days. New: `/stats?since=`, `/events?days=n`, `POST /maintenance`.
  ([#50](https://github.com/nscarritt/SRRVRR/issues/50))

- **15 minutes of graph history.** SRRVRR keeps the last 15 minutes of CPU, memory, GPU and network
  readings, so a page you open starts with full graphs, and a **60 s / 15 min** button (remembered per
  browser) shows either range. Missing seconds show as gaps. The history is saved to
  `state\history.json` every 5 minutes and on a clean stop, and comes back after a restart.
  New: `GET /history`. ([#49](https://github.com/nscarritt/SRRVRR/issues/49))

- **A crash and error log**, `logs\srrvrr-YYYY-MM-DD.log`: every startup step, settings problems,
  errors from the background readers, crashes with their details, and a last line saying why SRRVRR
  stopped and its exit code. 20 MB a day at most.
  ([#48](https://github.com/nscarritt/SRRVRR/issues/48))
- **`DataPath`:** keep the `state` and `logs` folders on another local drive. If it's missing or
  can't be written, SRRVRR uses its own folder until the next restart and logs a flag; the Storage
  card watches that drive, even a USB one, and shows it as Missing when it's gone. SRRVRR refuses to
  start if the data folder is shared on the network, on a network drive, or used by another copy.
  ([#48](https://github.com/nscarritt/SRRVRR/issues/48))
- **Exit codes** for whatever starts SRRVRR: 0 a clean stop, 2 a settings error, 3 a refusal to
  start, anything else a crash. SRRVRR also stops with a crash code if one of its background readers
  dies, so a launcher can start it again. ([#48](https://github.com/nscarritt/SRRVRR/issues/48))
- New settings `LogRetentionDays`, `MaintenanceHours` and `MaintenanceMaxHours` (Maintenance itself
  arrives in a later release). ([#48](https://github.com/nscarritt/SRRVRR/issues/48))

- **Design for the v0.7.0 core** ([docs/specs/2026-10-28-srrvrr-core-design.md](docs/specs/2026-10-28-srrvrr-core-design.md)):
  modules with tests, the page in its own files, 15 minutes of history kept on the server, server-side alerts, an
  event log and a crash log, Maintenance and a Flagged list, with its test plan
  ([docs/plans/2026-10-29-srrvrr-core-test-plan.md](docs/plans/2026-10-29-srrvrr-core-test-plan.md)) and implementation plan
  ([docs/plans/2026-10-29-srrvrr-core-implementation-plan.md](docs/plans/2026-10-29-srrvrr-core-implementation-plan.md)). Design only; nothing changes yet.
- **Checks and tests:** `tools\Invoke-Checks.ps1` runs a parse and C# compile check, an ASCII check, a
  private-details scan, PSScriptAnalyzer and the Pester tests, locally and on every pull request
  (GitHub Actions, in Windows PowerShell 5.1). `tools\New-TestBuild.ps1` builds a test copy of any
  branch in its own folder, and `tools\Measure-SRRVRR.ps1` checks it against the performance budgets.
  ([#47](https://github.com/nscarritt/SRRVRR/issues/47))
- **`tickMs` in `/stats`:** how long each one-second reading takes, so SRRVRR's own cost stays
  visible. ([#47](https://github.com/nscarritt/SRRVRR/issues/47))

### Changed

- **The README says what SRRVRR promises a boot launcher** ("Running SRRVRR at boot"): how to start it,
  that a hash-checking launcher must cover every file under `modules\` and `web\` (and must be updated
  first), the exit codes and when to restart, the stop signal and `state\stop-requested`, and where the
  data goes. **Upgrading:** replace the code folders and files listed under Settings, never your config,
  `state`, `logs` or `lib`. ([#51](https://github.com/nscarritt/SRRVRR/issues/51))
- **Fixed:** the page now and then got an error instead of the numbers ("Collection was modified"):
  `/stats` now copies the readings under their lock.
- **Stopping is clean.** `Stop SRRVRR.bat` (`SRRVRR.ps1 -Stop`) now stops only the SRRVRR in its own
  folder, by signalling it to save and close, and ends it only if it hasn't closed after 10 seconds.
  Ctrl+C is a clean stop too. Closing the window is still a hard stop. A settings error now exits
  with code 2, not 1. **Upgrading:** to stop a test copy, use the `Stop SRRVRR.bat` in its folder.
  ([#48](https://github.com/nscarritt/SRRVRR/issues/48))
- **Test copies keep to themselves.** A copy built by `tools\New-TestBuild.ps1` uses its own firewall
  rules ("SRRVRR (test)") and its own network trace, so even run as administrator it never changes the
  live copy's. ([#48](https://github.com/nscarritt/SRRVRR/issues/48))
- **The code is split into modules and the page into its own files.** `SRRVRR.ps1` loads
  `modules\` (counters, settings, the web server's request handling) from its own folder, and serves
  the page from `web\` (`index.html`, `app.js`, `style.css`, logos in `img\`), read on every request,
  so a page change shows with a refresh. The page looks and works exactly as before. **Upgrading:**
  copy the `modules` and `web` folders along with `SRRVRR.ps1`; see [Settings](README.md#settings).
  ([#47](https://github.com/nscarritt/SRRVRR/issues/47))
- **The web server answers only what it serves.** A request addressed to anything but this machine's
  own names or addresses gets "421 Misdirected Request" (this blocks a website from reaching SRRVRR
  through a DNS trick), any method but GET gets 405, and an unknown path gets 404 instead of the page.
  ([#47](https://github.com/nscarritt/SRRVRR/issues/47))

- **Memory sticks without a temperature sensor now say so.** The Memory tile shows a gray "No
  sensor" (hover names the sticks) instead of leaving the temperature blank, which looked broken.
  Most DDR4 has no sensor; DDR5 does.

### Removed

- **Plex stream alerts.** A banner for every new stream was too much with short episodes. The
  Plex row in Processes still shows streams, with details on hover. Valheim alerts are unchanged.

## [0.6.0] - 2026-10-28

Hardware identity and temperatures: the CPU and Memory tiles name the parts, show the maker's
logo and the temperature, and SRRVRR is easier to start, stop and set up.

### Added

- **`Stop SRRVRR.bat`** (and `SRRVRR.ps1 -Stop`): stops whichever SRRVRR is running, the live
  or the test version, closes its window, and says what it stopped. It asks for administrator
  only when SRRVRR was started as administrator.
  ([#39](https://github.com/nscarritt/SRRVRR/pull/39))
- **Processor and memory names:** the CPU tile names the processor ("Intel Core i7-13700K") and
  shows the Intel or AMD logo; the Memory tile names the maker and type ("G.Skill DDR5", or
  "Mixed") and shows the maker's logo for the seven biggest memory makers: Samsung, SK hynix,
  Micron (and Crucial), Kingston, Corsair, G.Skill and ADATA. Hover the memory line for each
  stick's slot, part number, size and current speed.
  ([#37](https://github.com/nscarritt/SRRVRR/pull/37))
- **CPU and memory temperatures** on their tiles, every 5 seconds, styled like the GPU's: the CPU
  package temperature (amber at 80 °C, red at 90 °C) and the hottest memory stick (amber at
  70 °C, red at 80 °C), each core or stick on hover. Read through LibreHardwareMonitor's sensor
  library and the PawnIO driver, which the new `Install-TemperatureSensors.ps1` downloads
  (pinned versions, SHA-256 and signature checked) and sets up. When they can't be read, the
  tile shows an amber "Temp n/a" with the reason on hover.
  ([#38](https://github.com/nscarritt/SRRVRR/pull/38))
- **`Install Temperature Sensors.bat`:** double-click to set up the temperatures. It asks for
  administrator and its window stays open at the end. The "Temp n/a" hint now names it.
  ([#44](https://github.com/nscarritt/SRRVRR/pull/44))

### Changed

- **`Start SRRVRR.bat` asks for administrator on its own**, so a plain double-click starts the
  version other PCs can open. Saying No still starts it without administrator, as before.
  Before, a double-click quietly started the local-only version, and other PCs got "Bad
  Request - Invalid Hostname". ([#43](https://github.com/nscarritt/SRRVRR/pull/43))

### Fixed

- **The temperature setup no longer flashes a window and vanishes.** Right-click > **Run with
  PowerShell** on `Install-TemperatureSensors.ps1` could close at once and install nothing; use
  the new `.bat` instead. The script's own first window now waits for the administrator window
  and stays open when something went wrong: a declined prompt, or an administrator window that
  couldn't start the setup. Started from a mapped drive, it gives the administrator window the
  network path, since administrator windows don't see mapped drives.
  ([#44](https://github.com/nscarritt/SRRVRR/pull/44))

## [0.5.0] - 2026-10-27

Alerts: know when someone joins Valheim or starts a Plex stream, with an optional soft ding.

### Added

- **Alerts:** a banner slides down from the top of the page when a Valheim player joins or
  leaves ("Ivar joined Valheim · 2 players online"), and closes by itself or with ×. A
  **Sound** button in the header turns on a soft ding with each alert, remembered per browser.
  ([#33](https://github.com/nscarritt/SRRVRR/pull/33))
- **Plex stream alerts:** a banner when a stream starts, with the title, who, the device and app,
  and how it plays (direct play, direct stream, or transcoding from one quality to another on
  the GPU or CPU), plus its bitrate. The Plex hover now also names the device.
  ([#34](https://github.com/nscarritt/SRRVRR/pull/34))
- README opens with a screenshot of a live dashboard (private share names blurred), and has a
  table of contents linking every section. ([#27](https://github.com/nscarritt/SRRVRR/pull/27),
  [#31](https://github.com/nscarritt/SRRVRR/pull/31))
- **Security policy** (`SECURITY.md`): how to report a vulnerability privately through GitHub,
  what counts as one, and the known by-design limitations. Linked from the README security
  warning. ([#28](https://github.com/nscarritt/SRRVRR/pull/28))

### Changed

- **Drive read/write column**: fixed-width cells that don't shift as numbers change, units that
  scale from B/s to GB/s, and colors by load: amber at 70% and red at 90% of the drive's typical
  maximum for its type (NVMe, SATA SSD, hard drive, USB), raised to the fastest speed seen.
  ([#29](https://github.com/nscarritt/SRRVRR/pull/29))

### Fixed

- **Plex details appear even when Plex starts after SRRVRR.** The Plex token used to be looked up
  once, at startup; if Plex wasn't running yet under its own Windows account, stream details stayed
  unavailable until SRRVRR was restarted. SRRVRR now looks again every minute until it finds it.
  ([#32](https://github.com/nscarritt/SRRVRR/pull/32))

## [0.4.1] - 2026-10-23

Storage polish and friendlier guidance.

### Added

- **Live read/write speed per drive** on the Storage card ("R 12 MB/s · W 3 MB/s"), updated every
  second. ([#23](https://github.com/nscarritt/SRRVRR/pull/23))

### Changed

- Storage card usage bars are about half as wide, to make room and reduce visual weight.
  ([#23](https://github.com/nscarritt/SRRVRR/pull/23))
- When a Valheim server never answers the status query, the message now names the fix: start it
  with `-public 1` (crossplay servers never answer). ([#24](https://github.com/nscarritt/SRRVRR/pull/24))
- **No longer limited to English Windows** in the README: counters are read through .NET, which
  resolves English counter names on any display language. Tested on English Windows only.
  ([#25](https://github.com/nscarritt/SRRVRR/pull/25))

## [0.4.0] - 2026-10-23

What the servers are doing: Plex streams and Valheim players, without adding visual noise.

### Added

- **Plex activity** in a quiet line under the Plex row: active streams and how many are
  transcoding vs direct play ("2 streams · 1 transcoding"), with who is watching what on hover.
  Read every 10 seconds from Plex's local API using the token from Plex's own settings (never
  stored, printed or sent to the page). ([#20](https://github.com/nscarritt/SRRVRR/pull/20))
- **Valheim activity** in a quiet line under the Valheim row: players online, status-query reply
  time (amber over 250 ms) and CPU in whole cores, with player names on hover. Read every
  10 seconds via Valve's A2S query on the new `ValheimPort` setting (default 2456) + 1. A server
  that stops answering shows in amber; one that never answers shows quietly. Requires the server
  to run with `-public 1`: servers started with `-public 0` (or in crossplay mode) don't answer
  the query. ([#21](https://github.com/nscarritt/SRRVRR/pull/21))

### Changed

- **License changed from MIT to the
  [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)**:
  noncommercial use only. Versions 0.1.0 to 0.3.0 remain available under MIT.
  ([#18](https://github.com/nscarritt/SRRVRR/pull/18))

### Fixed

- `/stats` now declares UTF-8, so non-English names display correctly in every client.
  ([#21](https://github.com/nscarritt/SRRVRR/pull/21))

### Upgrading from 0.3.0

- Optional new setting `ValheimPort` (default 2456). For the Valheim player count, start the
  server with `-public 1`.

## [0.3.0] - 2026-10-22

Server health at a glance: storage, uptime and restarts, and GPU temperature.

### Added

- **Storage card**: every local drive with a usage bar (amber at 85% full, red at 95%),
  used/total space and the disk's health as Windows reports it (SMART-based for physical disks).
  Checked every 30 seconds by a new second background sampler, so slow checks never stall the
  once-a-second graphs. ([#14](https://github.com/nscarritt/SRRVRR/pull/14))
- **Uptime and pending restart** in the header: "Up 3 days, 4 hours", plus a "Restart pending"
  badge when Windows Update or the servicing stack is waiting on a restart (checked every
  60 seconds). ([#15](https://github.com/nscarritt/SRRVRR/pull/15))
- **GPU temperature** on the GPU tile for NVIDIA cards, from `nvidia-smi`, every 5 seconds;
  amber at 80 °C, red at 90 °C. ([#16](https://github.com/nscarritt/SRRVRR/pull/16))

### Changed

- Startup step 5 is now "Starting the background samplers" and lists what each sampler checks
  and how often. ([#14](https://github.com/nscarritt/SRRVRR/pull/14))

## [0.2.0] - 2026-10-22

The first full day of features: per-program stats, a settings file, a friendlier console, and
the rename from System Monitor to SRRVRR.

### Added

- **Processes table** under the graphs showing CPU, memory, GPU and network up/down for the
  Valheim dedicated server and Plex (including Plex Transcoder and other helpers), or "Offline"
  when not running. Per-program network comes from Windows' kernel network events and needs
  administrator. ([#1](https://github.com/nscarritt/SRRVRR/pull/1))
- **Valheim and Plex logos** next to their names in the Processes table.
  ([#3](https://github.com/nscarritt/SRRVRR/pull/3))
- **Tile icons** for CPU, Memory, GPU and Network, with larger tile titles. The GPU tile shows
  the card maker's logo (NVIDIA, AMD or Intel, or a plain GPU icon), picked from the card's
  vendor ID. ([#4](https://github.com/nscarritt/SRRVRR/pull/4),
  [#10](https://github.com/nscarritt/SRRVRR/pull/10))
- **Settings file** `SRRVRR.config.psd1` (with a commented `SRRVRR.config.example.psd1`): `Port`,
  `FirewallScope` (`LocalSubnet`, `Allowlist`, `Blocklist`), `FirewallAddresses`,
  `AllowPublicAddresses`, `PreferredGpu` and `Processes` on/off switches. The file is never
  committed and never overwritten by updates. ([#6](https://github.com/nscarritt/SRRVRR/pull/6),
  [#10](https://github.com/nscarritt/SRRVRR/pull/10))
- **`AllowPublicAddresses`** (off by default, at your own risk): lets an `Allowlist` include
  single public IPs, with a startup warning, a README security section and a liability
  disclaimer. ([#6](https://github.com/nscarritt/SRRVRR/pull/6))
- **MIT license.** ([#7](https://github.com/nscarritt/SRRVRR/pull/7))
- **Console status:** "Loading..." (or "Loading without Admin Privs...") the moment the launcher
  starts, numbered startup steps with what each one found, a spinner while each step works,
  PowerShell's own progress messages printed as plain lines, and a "Running..." spinner once the
  page is up. Step 8 reticulates splines. ([#8](https://github.com/nscarritt/SRRVRR/pull/8),
  [#9](https://github.com/nscarritt/SRRVRR/pull/9),
  [#11](https://github.com/nscarritt/SRRVRR/pull/11))
- The startup line shows both the machine's name and its network IP address.
  ([#10](https://github.com/nscarritt/SRRVRR/pull/10))

### Changed

- **Renamed from System Monitor to SRRVRR**: the repository, files (`SRRVRR.ps1`,
  `Start SRRVRR.bat`, `SRRVRR.config.psd1`), console messages and firewall rule names. The page
  title and header always read "SRRVRR". ([#12](https://github.com/nscarritt/SRRVRR/pull/12))
- **GPU tile counts one card**: `PreferredGpu` by its exact name as Windows reports it (e.g.
  `'NVIDIA T600'`), otherwise the GPU with the most video memory, so built-in graphics no longer
  skew the numbers. The console shows the card and its size, e.g. "NVIDIA T600 · 4 GB".
  ([#5](https://github.com/nscarritt/SRRVRR/pull/5),
  [#10](https://github.com/nscarritt/SRRVRR/pull/10))
- **Firewall rule is always set up** and rebuilt on every start to match the settings.
  ([#6](https://github.com/nscarritt/SRRVRR/pull/6),
  [#10](https://github.com/nscarritt/SRRVRR/pull/10))
- Processes table columns have fixed widths, so the table no longer jumps as numbers change.
  ([#2](https://github.com/nscarritt/SRRVRR/pull/2))
- Errors that stop the app show one plain line ("SRRVRR stopped: ...") instead of PowerShell's
  error block. ([#9](https://github.com/nscarritt/SRRVRR/pull/9))

### Removed

- **Breaking:** the `ListenAddress`, `OpenFirewall` and `GpuFallback` settings and the
  `-OpenFirewall` switch. The app always listens on the machine's own addresses, always sets up
  the firewall rule, and falls back to the GPU with the most video memory. Old configs still
  load and print a note that these settings can be deleted.
  ([#10](https://github.com/nscarritt/SRRVRR/pull/10))

### Fixed

- Without administrator, a failed firewall update was followed by a false "port open" message;
  it now says the rule couldn't be updated. ([#6](https://github.com/nscarritt/SRRVRR/pull/6))

### Security

- The page is limited to the local network: firewall addresses must be private unless
  `AllowPublicAddresses` is turned on, and even then only single public IPs in an `Allowlist`
  are accepted. ([#6](https://github.com/nscarritt/SRRVRR/pull/6))

### Upgrading from 0.1.0

- Rename `SystemMonitor.config.psd1` to `SRRVRR.config.psd1` (the old name is still read, with a
  note).
- `PreferredGpu` needs the card's full name, e.g. `'NVIDIA T600'` rather than `'T600'`.
- The old "System Monitor" firewall rules are removed automatically on first start.

## [0.1.0] - 2026-10-20

First version, as "System Monitor".

### Added

- Live dashboard in the browser with CPU, Memory, GPU and Network tiles, each with a 60-second
  graph, updated every second. Light and dark themes; works on phones.
- One PowerShell script with a built-in web server on port 8099, plus a `.bat` launcher.
- `-OpenFirewall` switch to add a Windows Firewall rule limited to the local network.
- README with setup and troubleshooting.

[Unreleased]: https://github.com/nscarritt/SRRVRR/compare/v1.6.0...HEAD
[1.6.0]: https://github.com/nscarritt/SRRVRR/compare/v1.5.1...v1.6.0
[1.5.1]: https://github.com/nscarritt/SRRVRR/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/nscarritt/SRRVRR/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/nscarritt/SRRVRR/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/nscarritt/SRRVRR/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/nscarritt/SRRVRR/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/nscarritt/SRRVRR/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/nscarritt/SRRVRR/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/nscarritt/SRRVRR/compare/v0.12.0...v1.0.0
[0.12.0]: https://github.com/nscarritt/SRRVRR/compare/v0.11.2...v0.12.0
[0.11.2]: https://github.com/nscarritt/SRRVRR/compare/v0.11.1...v0.11.2
[0.11.1]: https://github.com/nscarritt/SRRVRR/compare/v0.11.0...v0.11.1
[0.11.0]: https://github.com/nscarritt/SRRVRR/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/nscarritt/SRRVRR/compare/v0.8.0...v0.10.0
[0.8.0]: https://github.com/nscarritt/SRRVRR/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/nscarritt/SRRVRR/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/nscarritt/SRRVRR/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/nscarritt/SRRVRR/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/nscarritt/SRRVRR/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/nscarritt/SRRVRR/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/nscarritt/SRRVRR/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/nscarritt/SRRVRR/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/nscarritt/SRRVRR/releases/tag/v0.1.0
