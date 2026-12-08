# App icon, favicon and launch icons: stories for v1.0.0

Status: **draft stories, not yet approved.** Written 2026-12-08 at the owner's request ("stories for the launch icon and
favicon, required for v1"). The calls in [Decisions](#decisions) are made here with a reason, so the owner can overturn
them; [Open questions](#open-questions) lists the few that only the owner can answer. Nothing is built.

## Contents
- [Intent](#intent)
- [What there is today](#what-there-is-today)
- [Decisions](#decisions)
- [Stories](#stories)
- [Order and size](#order-and-size)
- [Open questions](#open-questions)

## Intent
SRRVRR should look like a finished app wherever the owner meets it: the browser tab, the bookmark list, the phone's home
screen (the owner watches the server from a phone, including away from home over Tailscale), and the Windows desktop (the
shortcut that starts it). Today it has none of these: the tab shows the browser's blank-page icon, a phone bookmark is a
grey square, and the `.bat` files have the plain script icon. For v1.0.0 it needs one recognisable mark, used everywhere.

Goals: one original mark that reads at 16 px and at 512 px; a favicon in every place a browser looks for one; a phone
home-screen icon and app name that work on iPhone and Android; a Windows icon for the launcher shortcut; art that is
reproducible from a script in the repo, so it can be changed later without a designer.

Non-goals: a splash screen, offline mode, push notifications, or a service worker (the page is only useful with live
readings); an installer; per-theme artwork beyond light and dark; changing the page's own tile logos.

Anti-goals: using someone else's logo or a lookalike (the README credits every third-party mark; this one is original, so it
adds none); adding a request that can leak the machine's name to a third party; letting the new routes widen what the
listener serves beyond named files.

## What there is today
- `web/index.html` has no `<link rel="icon">`, no `theme-color` and no manifest. Browsers ask for `/favicon.ico`, which is a
  404 today (SRRVRR serves only `/`, `/app.js`, `/style.css` and `/img/<name>.svg|png`; `Get-StaticRoute` in
  `modules\Web.psm1`).
- `web/img/` holds only third-party tile logos (CPU and memory makers, Plex, Valheim). There is no SRRVRR mark.
- The page title is `SRRVRR`, and the header shows the machine's `DisplayName` (the computer's name on a workstation).
- `Start SRRVRR.bat` and `Stop SRRVRR.bat` are the launchers a person double-clicks; neither has an icon of its own.
- The server-autostart project (separate repo) has its own status window and tray icon; it should end up using the same mark
  (a follow-up there, not a story here).
- Tests that matter: `tests\Page.Tests.ps1` (T47-19: images named by the CSS exist and have allowed names),
  `tests\Web.Tests.ps1` (the static routes), `tools\Test-Ascii.ps1` (text files only), `tools\Test-NoPrivateInfo.ps1`.
- Releases are built with `git archive`, which ships `web/` and the root files and leaves out `docs/`, `tests/` and `tools/`.

## Decisions
| # | Call | Why |
|---|---|---|
| D1 | One original mark: a rounded square in the page's accent colour holding a simple server-and-pulse glyph (two stacked server bars with a small live-graph line). The master is an SVG; every other size is drawn from the same shapes by a script. | Reads at small sizes, says "server monitor", and is ours to ship under the project's licence with no new credits. |
| D2 | Art is produced by `tools\New-Icons.ps1`, which draws the mark with .NET drawing classes and writes every PNG and the `.ico`. The generated files are committed. | Reproducible and reviewable; no designer or graphics tool is needed to change a colour or size later. |
| D3 | Favicons: an SVG icon with a `prefers-color-scheme` rule (light and dark), a 32 px PNG, an `apple-touch-icon` of 180 px, and `/favicon.ico` (16, 32 and 48 px) for browsers that probe for it. | Covers modern browsers, Safari and iOS, and the automatic `/favicon.ico` request. |
| D4 | Phone launch icons come from a web app manifest (`/manifest.webmanifest`) with 192 px and 512 px PNG icons plus a maskable 512 px one, `display: standalone`, `start_url: /`, and the page's colours. No service worker. | "Add to Home Screen" and Android's install need the manifest and icons; the page cannot work offline, so a service worker only adds risk. |
| D5 | The manifest is built by the server so its name matches the copy: `name` and `short_name` come from `DisplayName` (the same value as the header), so a phone with the server, a workstation and a test copy shows three distinguishable icons. | The owner runs more than one SRRVRR; identical home-screen names would be useless. |
| D6 | Only the named files are added to the static table: `/favicon.ico`, `/manifest.webmanifest` and PNG/SVG under `/img/` (already allowed). Nothing else is served; the Host and Origin checks apply as for every page. | Keeps the "only named files are ever served" rule and the DNS-rebinding guard. |
| D7 | The Windows launcher icon is `SRRVRR.ico` in the repo root, plus `Create-Shortcuts.ps1` (or a section in the README) that makes a Desktop and Start-menu shortcut to `Start SRRVRR.bat` with that icon. Nothing is installed or registered. | A `.bat` file cannot carry an icon, so a shortcut is the way; the script is optional and writes only the shortcuts the person asks for. |
| D8 | Android installability needs HTTPS. That comes from the Tailscale setup (`tailscale serve`, `AllowedHostNames`); over plain HTTP the icon and name still work for a bookmark and for iOS "Add to Home Screen". | Honest about the browsers' rules, and it ties into the remote-access work instead of duplicating it. |

## Stories
Each story is small enough for one pull request. Acceptance is what a reviewer can check.

### IC1. The SRRVRR mark and the icon generator
- **Deliver:** `web/img/srrvrr.svg` (the master, light and dark via `prefers-color-scheme`), `tools\New-Icons.ps1`, and the
  generated `web/img/srrvrr-32.png`, `srrvrr-180.png`, `srrvrr-192.png`, `srrvrr-512.png`, `srrvrr-512-maskable.png`
  (the glyph kept inside the central 80% so launchers can crop it), and `web/favicon.ico` (16, 32, 48).
- **Acceptance:** running the script twice gives identical files; every PNG is square at its stated size; the glyph is
  legible at 16 px (checked by eye and by the script writing a contact sheet to `out\`); the SVG contains no external
  references or text; the script has no network access; file names match `[a-z0-9-]+` so the existing image rule accepts
  them; `tools\Test-NoPrivateInfo.ps1` and the ASCII check pass.
- **Tests:** a Pester test that each file exists with the right dimensions (read from the PNG header), that the `.ico`
  holds three images, and that the SVG parses and has no `href` or `url(`.

### IC2. Favicon in the page
- **Deliver:** in `web/index.html` `<head>`: the SVG icon (with a PNG fallback), the 180 px `apple-touch-icon`,
  `<meta name="theme-color">` for light and dark, and the `/favicon.ico` route.
- **Acceptance:** the tab shows the mark in a light and a dark browser theme; `GET /favicon.ico` returns 200 with
  `image/x-icon` for a good Host and 421 for a foreign one; the browser's automatic probe no longer logs a 404; no other
  path became reachable (a request for `/anything.ico` is still 404).
- **Tests:** `Web.Tests.ps1` cases for the route, its content type and the Host check; `Page.Tests.ps1` that the head names
  every icon file and each exists.

### IC3. Web app manifest and the phone home-screen icon
- **Deliver:** `GET /manifest.webmanifest` (`application/manifest+json`), built from `DisplayName` (D5) with `start_url`
  `/`, `display` `standalone`, the page's background and theme colours, and the 192, 512 and maskable icons; a
  `<link rel="manifest">` in the page.
- **Acceptance:** the manifest is valid JSON with `name`, `short_name` (at most 12 characters, cut at a word boundary),
  `icons`, `start_url`, `display`; two copies with different `DisplayName` give different names; the route obeys the Host
  check and is served with `Cache-Control: no-store`; on an iPhone, "Add to Home Screen" shows the mark and the name;
  on Android over the Tailscale HTTPS address, the browser offers Install and the installed app opens without browser chrome.
- **Tests:** unit tests for the manifest builder (name, short name, icon list, escaping of odd characters in a name);
  `Web.Tests.ps1` for the route; the iPhone and Android checks go in the UAT list (D8).

### IC4. Windows launcher icon and shortcuts
- **Deliver:** `SRRVRR.ico` in the repo root (16 to 256 px, from the same generator), and `Create-Shortcuts.ps1` that, only
  when asked, creates a Desktop and/or Start-menu shortcut named "SRRVRR" to `Start SRRVRR.bat` (and "Stop SRRVRR" to
  `Stop SRRVRR.bat`) using the icon.
- **Acceptance:** the shortcut shows the mark in the Desktop and the taskbar; the script asks before writing, writes
  nothing else, can be run twice without making duplicates, and works from a mapped drive path and from a path with spaces;
  the `.ico` is included in the release zip (it is a root file) and listed in the server-autostart manifest at the next
  release.
- **Tests:** a Pester test that `SRRVRR.ico` has the expected sizes, and that `Create-Shortcuts.ps1` in a `-WhatIf` mode
  reports the shortcuts it would make without touching the disk.

### IC5. Documentation, credits and release notes
- **Deliver:** README section "Icons and adding SRRVRR to a phone" (iPhone, Android, Windows shortcut, and the HTTPS note
  from D8), a line in the credits that the mark is original and released under the project's licence, a CHANGELOG entry, and
  the test-plan rows for IC1 to IC4.
- **Acceptance:** the README steps work as written on a phone and a PC (UAT); `tests\Docs.Tests.ps1` and the traceability
  test pass.

### IC6. Follow-up in the server-autostart repo (tracked here, built there)
- **Deliver:** the server status window and tray icon use `SRRVRR.ico`, and the release builder includes the new files in
  `manifest.sha256`.
- **Acceptance:** the tray icon matches the page's mark; the boot-time hash check still passes with the new files.
- Not part of this repo's release; it ships in the next server-autostart release after v1.0.0.

## Order and size
IC1 first (everything uses its files), then IC2 and IC3 and IC4 in any order (they are independent of each other), then IC5.
IC1 is the largest (a day of design and the generator); IC2 and IC4 are small; IC3 is medium; IC5 is small. IC1 to IC5 are
required for v1.0.0; IC6 follows.

## Open questions
Each has a recommended answer already used above; the owner overturns it by saying so.
1. **Does "launch icon" mean the phone home-screen icon, the Windows shortcut icon, or both?** Recommended: both (IC3 and IC4);
   if only one is wanted, drop the other story.
2. **The mark:** the glyph in D1 (server bars with a pulse line, in the page's accent colour), or something else (a letter
   "S", a different glyph, a specific colour)? Recommended: D1, because the generator makes any change cheap later.
3. **Name on the phone:** `DisplayName` (D5), or always "SRRVRR"? Recommended: `DisplayName`, so several servers can be told apart.
