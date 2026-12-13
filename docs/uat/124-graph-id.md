# UAT: #124 Graph ID (values beside the hover line)

About 10 minutes. You test; nothing merges until you say so. Run it once on a PC (the Workstation page) and once
on the server (the Server page, with the Activity graph).

## Setup
1. Build a test copy of the PR's branch in its own folder, outside the live install:
   `.\tools\New-TestBuild.ps1 -Ref feature/124-graph-id -Destination <test folder> -Port 8091`
2. Start it with `<test folder>\Start SRRVRR.bat`. Say **No** to the administrator prompt unless a step needs
   another PC. It listens on port 8091; the live copy keeps running on its own port.
3. Open `http://localhost:8091/` and let it run for at least 5 minutes, so the graphs have something to show.

## Steps
| # | Do | Expect |
|---|---|---|
| 1 | Move the mouse across the CPU graph | A small box follows the hover line, beside it, holding just the value (no labels), in the line's colour. The line at the top of the page still shows every value with the time |
| 2 | Hold the mouse still on one point and compare the box on each graph with the top line | Same numbers on every graph: CPU %, memory %, GPU load and temperature, network down and up, and on the server the Activity graph (Plex streams, Valheim players) |
| 3 | Move to the right edge of a graph | The box flips to the left of the line instead of running off the graph |
| 4 | Move the mouse off the graphs | Every box disappears, and the top line returns to what it showed before |
| 5 | Click 1h and 24h, then hover | Boxes show for a point that has history; where the top line says n/a (not enough history yet) no box shows. No console errors |
| 6 | Drag across a graph to zoom, then use Back | Boxes still follow the line while zoomed and after Back; the zoom selection still draws |
| 7 | On the Workstation page, hover the Video memory graph | The box shows used and shared video memory, matching the top line |
| 8 | Read the boxes against the graph colours | Each value is the colour of its own line, and stays readable on the dark and light page |

## Results
Paste into the PR:

```
Story #124 UAT on <date>: steps 1-8 pass / step <x> failed: <what happened>
```

## Clean up
Stop the test copy with `<test folder>\Stop SRRVRR.bat` and delete the folder.
