# UAT: #128 Side by side (two machines on one page)

About 30 minutes. You test; nothing merges until you say so. Steps 2 to 8 use the two branch copies on 8191 and 8192 (A and B); step 1 also uses a v1.1.0 copy on 8193. Step 9 is
yours after install, on the real machines.

## Setup
1. Build two test copies of the PR's branch, each in its own folder, outside the live install:
   `.\tools\New-TestBuild.ps1 -Ref feature/128-side-by-side -Destination <test folder A> -Port 8191`
   `.\tools\New-TestBuild.ps1 -Ref feature/128-side-by-side -Destination <test folder B> -Port 8192`
2. In each folder's `SRRVRR.config.psd1` set a different `DisplayName`, the other copy as `PeerUrl`
   (`http://localhost:8192` in A, `http://localhost:8191` in B), and both pages' origins in `PeerOrigins`
   (`@('http://localhost:8191', 'http://localhost:8192')`). Leave `PeerUrl` empty in A for step 1; for step 2 put it
   back and restart A (`Stop SRRVRR.bat`, then `Start SRRVRR.bat`), because `PeerUrl` is read at startup.
   For step 1 also build v1.1.0 (not tagged yet): `.\tools\New-TestBuild.ps1 -Ref 809e96e -Destination <test folder C> -Port 8193`
3. Start each with `<test folder>\Start SRRVRR.bat`. Say **No** to the administrator prompt unless a step needs another PC.
   The live copy keeps running on its own port.
4. Open `http://localhost:8191/` and let it run for at least 5 minutes, so the graphs have something to show.

Known and accepted: the page's tiles now appear when `app.js` runs, so `main` is empty for a moment before.

## Steps
| # | Do | Expect |
|---|---|---|
| 1 | (T128-30) Open C (v1.1.0, `http://localhost:8193/`) and A (`http://localhost:8191/`, `PeerUrl` empty) side by side. Try Live, 15m, 1h, 6h and 24h; hover, drag-zoom, Back; Edit layout (move, resize, hide, Reset); Maintenance on and off; sound; a banner | They look and behave the same |
| 2 | (T128-31) Open `http://localhost:8191/` (A, with B as peer) | Its own machine first and the other second; each column has its name, status, uptime and version |
| 3 | (T128-32) On that page click every range; drag-zoom in the peer column; Back; hover each graph in both columns | Both columns change together; the hover line and value boxes show on every graph of both columns; each readout shows its own machine |
| 4 | (T128-33) Open the same page at 375 px wide and at 1400 px. At 375 use the switch, then reload; with the peer shown, click Edit layout. Edit layout: move and hide a tile | One column with the switch at 375, the choice remembered after reload; Edit layout from the peer's column switches to this machine's, with the handles; two columns at 1400, every tile full width and no Size button; the layout change shows in both |
| 5 | (T128-34) Raise an event on the peer copy (stop and start a watched process, or turn Maintenance on). Turn the peer's Maintenance on from its own page | The banner (and the ding when sound is on) appears with the peer's name; the peer column says Maintenance is on and has no control; the Valheim buttons are only in the local column |
| 6 | (T128-35) Stop the peer copy, wait 30 seconds, start it again | The peer column says it can't read the peer, naming both addresses; the local column keeps updating; the peer column recovers by itself |
| 7 | (T128-35) Remove the page's origin from the peer's `PeerOrigins`, restart the peer, reload the page | The peer column shows the same "can't read" message, never an error or a blank page |
| 8 | Put the origin back; check the browser console on the page | The peer column reads again; no console errors apart from the failed reads while the peer was down or refusing |
| 9 | (T128-36) After install, on the server and the dev PC: Tailscale and `tailscale serve --bg <port>`, the settings from the README, the phone on the tailnet | The server's https page shows both machines, on the phone and on the PC |

## Results
Paste into the PR:

```
Story #128 UAT on <date>: steps 1-9 pass / step <x> failed: <what happened>
```

## Clean up
Stop each test copy with `<test folder>\Stop SRRVRR.bat` and delete the folders.
