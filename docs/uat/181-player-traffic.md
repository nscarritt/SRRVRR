# The evening with the recorder (session reports, #181)

One evening on the server, with you and one other player: about 45 minutes of your attention, the rest is normal play.
It decides whether the reports can say anything about a player's connection (spec D6). It is one script, it only reads,
and the live SRRVRR and Valheim keep running. Nothing is installed. It runs on the server (Server role), and the script
comes from the `feature/181-player-reports` branch; it needs no test build of SRRVRR.

You need: the server, two players on their own PCs (one of them on a network cable), and a clock.

## Setup
1. On the server, open PowerShell **as administrator** and get the script:

   ```powershell
   cd $env:TEMP
   Invoke-WebRequest -UseBasicParsing https://raw.githubusercontent.com/nscarritt/SRRVRR/feature/181-player-reports/tools/Measure-PlayerTraffic.ps1 -OutFile Measure-PlayerTraffic.ps1
   ```
2. Start it **before** anyone joins, so it can match each player from the start. Change the two values if yours differ:
   the port is the one in Valheim's start command, and the log is `Logs\Valheim-console.log` in your server apps folder.

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\Measure-PlayerTraffic.ps1 -Port 2456 -LogFile C:\ServerApps\Logs\Valheim-console.log
   ```
3. It says "Recording until ...". After a minute open `player-traffic.txt` in that folder. It must say
   `Valheim: running. Its log: read.` If it doesn't, fix that first: the evening is worth nothing without it.

## Steps
Write down the time (hours and minutes) of each step. The file has times too, and that is how the two are matched.

| # | Do | What it settles |
|---|---|---|
| 1 | Both players join, one a few minutes after the other | Each player has an address of their own on the game port |
| 2 | Play normally for 10 minutes, both online | Packets arrive steadily, so a silence means something |
| 3 | One player goes through a portal to a far place, twice | Whether loading looks like a freeze. If it does, the 2 second limit moves |
| 4 | One player dies and respawns | The character line keeps its number through a death |
| 5 | One player logs out from the menu, waits a minute and rejoins | What a clean quit looks like |
| 6 | One player closes the game with Alt+F4, or ends it in Task Manager, and rejoins | Whether that looks different from a clean quit |
| 7 | The player on a cable pulls it for 60 seconds, then puts it back and rejoins if needed | A silence in the traffic, and the wording of the log's timeout line |
| 8 | Play on as long as you like. Stop the script with Ctrl+C | - |

## Results
Read `player-traffic.txt` before you share it. Steam IDs, names and addresses are numbers in it ("player 1", "name 1",
"address 1"). If you do see a real name, replace it. Then send the file with this list:

```
Recorder evening on <date>. Joined <time>, <time>. Portal <time>. Death <time>. Logged out <time>. Alt+F4 <time>.
Cable out <time>, in <time>. Anything that felt like lag, and when: <...>
```

## Clean up
Delete `Measure-PlayerTraffic.ps1` and `player-traffic.txt` from the folder.
