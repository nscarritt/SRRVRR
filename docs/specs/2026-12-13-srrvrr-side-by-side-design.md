# Side by side: the server and the dev PC on one page (design, v1.2.0)

Status: **approved by the owner on 2026-12-13** in conversation (issue #128): "Sounds good! Make the best decisions you
can and work overnight without my guidance." The owner approved the outline (a `PeerUrl` setting, two columns on a wide
screen, a switch on a phone, full twins, controls only on their own machine, alerts from both, one layout, the card
conversion first). Everything else is marked "(my call)" with a reason, and the owner reviews it in the morning.

## Intent
The owner watches two machines: the server (alexandria, role Server) and the dev PC (role Workstation). Today each has
its own page, so watching both means two tabs or two bookmarks, and on the phone it means switching apps. The owner
wants one place, mostly on the phone, that shows both. The Workstation design (2026-11-26, section 8) prepared for this:
every `/stats` names its machine (`hostName`, `role`), each copy stays in charge of its own data, and the newer cards
draw from data passed in. Since v1.0.0 the `/stats` shape is frozen (fields may be added, never changed), so one copy can
rely on the other's.

## Requirements
One testable sentence each. "Tests" are the ids in the core test plan, section 6.25; the ids in the first column are
the ones traced in section 7.

### Card conversion (CC): the page draws one machine into one column
| Id | Requirement | Tests |
|---|---|---|
| CC1 | With `PeerUrl` empty, the page looks and behaves exactly as v1.1.0 (same tiles, graphs, hover, zoom, ranges, layout editor, banners, Flagged, Maintenance, Valheim). | T128-20, T128-30 |
| CC2 | Every card, graph, readout, summary, Flagged list, event cursor and graph buffer belongs to one machine's view, made from a base URL and a column element. | T128-21, T128-22 |
| CC3 | Two machine views on one page share nothing that changes except the page's time view (range, zoom, hover position), the layout and the sound setting. | T128-21, T128-22 |
| CC4 | A machine view's requests all go to its own base URL (empty for the copy serving the page). | T128-21 |

### Side by side (SB): what the owner sees
| Id | Requirement | Tests |
|---|---|---|
| SB1 | With `PeerUrl` set, the page shows two columns: this copy's machine first, the peer second, each with its own header (name, status, uptime, version). | T128-31 |
| SB2 | Range, zoom and Back apply to both columns, so both always show the same stretch of time. | T128-23, T128-32 |
| SB3 | Hovering any graph in either column shows the hover line and the value box at the same point in time on every graph in both columns, and each column's readout line shows its own values. | T128-32 |
| SB4 | On a screen narrower than 900 CSS pixels, one column shows at a time, with a switch at the top naming both machines; the choice is remembered in that browser. | T128-24, T128-33 |
| SB5 | Banners, toasts and the sound come from both machines; a banner from the peer starts with the peer's name. | T128-25, T128-34 |
| SB6 | Maintenance and the Valheim buttons are controls only in the column of the copy serving the page; the peer column only says when the peer's Maintenance is on and until when. | T128-26, T128-34 |
| SB7 | When the peer can't be read, its column says so, naming the peer's address and this page's origin to add to the peer's `PeerOrigins`, retries at most every 5 seconds, and the local column carries on unchanged. | T128-27, T128-35 |
| SB8 | One layout (order and hidden tiles) applies to both columns; while two columns show, every tile is full width within its column. | T128-28, T128-33 |

### Peer access over https (PA): how one page reads the other copy
| Id | Requirement | Tests |
|---|---|---|
| PA1 | New setting `PeerUrl`: empty (off) or one `http://` or `https://` address with a host and optional port, no path, at most 200 characters; anything else stops startup with a message naming `PeerUrl`. | T128-01 |
| PA2 | New setting `PeerOrigins`: up to 8 origins (`http://` or `https://`, host, optional port, no path); anything else stops startup with a message naming `PeerOrigins`. | T128-02 |
| PA3 | A GET of `/stats`, `/history` or `/events` whose `Origin` exactly matches a `PeerOrigins` entry (host case ignored) gets `Access-Control-Allow-Origin` set to that origin and `Vary: Origin`; any other request gets no CORS header. | T128-03, T128-04 |
| PA4 | An `OPTIONS` preflight for those three paths from a listed origin asking for GET gets 204 with `Access-Control-Allow-Methods: GET` and `Access-Control-Max-Age: 600`; every other `OPTIONS` is 405 as today. | T128-05 |
| PA5 | `POST /maintenance`, `POST /valheim`, the page files and the manifest never get a CORS header, whatever `PeerOrigins` says. | T128-04, T128-06 |
| PA6 | The Host check runs first and is unchanged: a request with a foreign Host is 421 with no CORS header. | T128-06 |
| PA7 | `/stats` gains `peerUrl` (the setting's value) only when `PeerUrl` is set. | T128-07 |
| PA8 | The README explains side by side over Tailscale https on both machines, step by step, and the example config shows both settings. | T128-08, T128-36 |

## Non-goals and anti-goals
- **No relay.** The browser reads the peer directly; SRRVRR makes no new outbound connection.
- **No control of the other machine.** Maintenance and Valheim Start/Stop stay same-origin only (their Origin check is
  unchanged), so the dev PC's page can't press the server's buttons.
- **Two machines, not more.** `PeerUrl` is one address. A list can come later if ever wanted.
- **No shared layout between machines or browsers,** no login, no Tailscale automation (the README says what to run).
- **Anti-goal:** the single-machine page changing in any way (CC1). Most owners' installs never set `PeerUrl`.
- **Anti-goal:** a slow or dead peer slowing, blanking or erroring the local column (SB7).
- **Anti-goal:** `Access-Control-Allow-Origin: *`, credentials, or any CORS header on a POST route.

## Approaches
1. **The browser reads the peer directly, allowed by CORS for listed origins (chosen).** Works with Tailscale's https
   addresses on both machines (no mixed content), adds no outbound connection to SRRVRR, and the server change is a
   few headers. Cost: the owner sets two settings on each machine, and a page opened by an address not listed on the peer
   can't read it (the column says which origin to add).
2. **One copy relays the other's data.** Works from any address, but SRRVRR's listener has one thread, so a slow peer
   would hold up every local request unless a new background poller is added, and it needs its own security review.
   Rejected.
3. **Show the peer's whole page in a frame.** No card conversion at all, but two headers, nested scrolling on the phone,
   no shared time view, and framing opens clickjacking of the Maintenance and Valheim buttons. Rejected; the owner also
   asked for the card conversion.

## Decisions
| Decision | Source |
|---|---|
| A `PeerUrl` setting; two columns wide; a switch on a phone; full twins; controls only on their own machine; alerts from both; one layout; card conversion first | owner (approved outline) |
| The browser reads the peer directly with CORS, not a relay or a frame | my call: no outbound connection, no new thread, no framing risk |
| Two settings: `PeerUrl` (whom this page shows) and `PeerOrigins` (which pages may read this copy) | my call: the page may be opened by its Tailscale name, by `localhost` or by a LAN name, and each is a different origin; one setting can't say both |
| One time view for the page: range, zoom, Back and the hover position are shared by both columns | my call: comparing the machines over the same minutes is the point, and it means one set of range buttons, not two (the outline said each column has its own; this is simpler and more useful) |
| The hover is shared by its position across the graph's width, not by matching timestamps | my call: both columns show the same window, so the same fraction is the same moment to within a second; no time search needed |
| In two columns every tile is full width within its column; half/wide applies only to one column | my call: a half tile in half the screen is too narrow to read |
| The edit handles show in the local column only; the layout applies to both | my call: one place to edit, no duplicate handles |
| The narrow-screen switch at 900 CSS pixels, remembered in `localStorage` key `srrvrr.column` | my call: two readable columns need about 900 px |
| A hidden column (phone) still polls, so its alerts still come; it just isn't drawn | my call: alerts from both was the owner's choice |
| The peer column polls `/stats` at the same pace as the local one, and while unreachable at most every 5 s | my call: same cost as a second open tab on the peer |
| `PeerOrigins` allows only GET `/stats`, `/history`, `/events` (and their preflight) | my call: the least the page needs |
| Version v1.2.0 (new settings and a field added; nothing removed) | my call, per the 1.0 API freeze |

## Constraints
ASCII only in every file. No third-party code. No new outbound connection from SRRVRR. The page's existing budgets hold
(`tools\budgets.psd1`): with `PeerUrl` empty nothing new is requested; with it set, the peer gets the requests one more
open page would make. Network APIs stay only where they are allowed today (T93-05). Every new `It` and JS test carries a
T128 id defined in the test plan.

## How the code changes (for the builders)
- **Server (PA):** `modules\Settings.psm1` (defaults, validation, `SRRVRR.config.example.psd1`), `modules\Web.psm1`
  (`Invoke-SrrRoute`: CORS on the three GET routes, the OPTIONS preflight; a pure `Get-CorsHeaders` that takes the
  request's Origin, the path, the method and the list), `SRRVRR.ps1` (pass `PeerOrigins` and `PeerUrl` into the web
  context; add `peerUrl` to `/stats`). `Send-SrrResponse` already copies headers.
- **Card conversion (CC):** today `web\app.js` finds elements by id (`$('cpuV')`) and keeps one set of buffers (`hist`,
  `rangeData`, `eventSince`, `lastSecMs`, ...). The tile markup in `web\index.html` moves into a `<template>`; ids inside
  tiles become `data-k` names looked up within the column; a machine view (`makeView(baseUrl, columnEl)` or a small
  class) owns that machine's buffers, cursors and render functions. The page-wide header, the time view, the layout and
  sound stay page-level. The pure functions and their tests stay as they are wherever possible; a test that names a DOM
  id is updated, never weakened.
- **Side by side (SB):** a `<div id="cols">` holds one column, or two when `/stats` of the serving copy has `peerUrl`.
  Each column has a small header (name, status, uptime, version, restart, and for the local column the Maintenance and
  Valheim controls). CSS grid: two columns at 900 px and wider; below it, the switch and one column.
- **Docs:** README "Side by side" section (Tailscale on both, `tailscale serve` on both, `AllowedHostNames` on each its
  own name, `PeerUrl` on each the other's https address, `PeerOrigins` on each the other's https address, plus
  `http://localhost:<port>` if the owner opens it locally), the settings table rows, CHANGELOG `[Unreleased]`.

## Left to the builders
Names of internal functions, exact CSS, the wording of the column status lines (plain, like today's), and how the
column header is laid out on a phone.
