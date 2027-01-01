# UAT: player reports in Discord (#181)

About 45 minutes on the server, with one other player, with a test build of `feature/181-player-reports` (on top of
v1.6.0). The test copy runs **on the server, with the Server role** (the default: its config needs no `Role` line); player
reports do nothing on a Workstation. You test; nothing merges until you say so. The automated tests
already cover the rating's limits, the wording, the edits and the failures, so these steps are only what needs a real
Valheim and a real Discord. Each player's own connection is not in this build: the reports say "Connection: not measured".

You need: the server, two players on their own PCs (one on a network cable), and a **private Discord channel** with its own
webhook. The live SRRVRR keeps posting to the usual channel.

## Setup
1. Stage a test build of the branch for the server, in its own folder, outside the live install:
   `.\tools\New-TestBuild.ps1 -Ref origin/feature/181-player-reports -Destination <test folder>`
   Note the commit it prints for the Results line.
2. Edit `<test folder>\SRRVRR.config.psd1`: it holds `Port = 8199`; add `DiscordWebhookUrl` with the private channel's
   address. Copy `ServerAppsFolder` from the live config if you set it
   there, and `ValheimControlToken`: step 7 needs it for the Stop button.
3. Start it **as administrator** with `<test folder>\Start SRRVRR.bat` (without that the Stop button is off). The console says "Discord notices for Valheim players are on".

## Steps
`<name>` is the character's name. Times and numbers will differ.
Join **one at a time**, waiting for each "joined" message. Two players loading in together can be mixed up: the message then
says "not sure" or "may be the other player's session", which is expected.

A report is edited, not posted again, if the player comes back within 5 minutes, or if Valheim goes down within a minute of
them leaving.

| # | Do | Expect in the private channel |
|---|---|---|
| 1 | Player A joins. Once A is announced, player B joins, and while B is loading in, player A dies | "`<A>` joined Valheim", then "`<B>` joined Valheim" under B's own name. No message about the death |
| 2 | At least 6 minutes after joining, player B logs out from the menu | About 2 seconds later: "`<B>` left Valheim: NO PROBLEMS SEEN (6 min)" with the lines `Connection: not measured`, `Server: reply 4 ms typical, 9 ms slowest`, `Deaths: 0`. The title opens B's Steam profile |
| 3 | Player B rejoins within a minute | A new "joined" message, and the message from step 2 **changes**: ROUGH, `Why: came back 45 s after leaving`. No second "left" message |
| 4 | Player B, on the cable, pulls it until the game drops, then rejoins within 5 minutes | "`<B>` left Valheim: BAD", `Why: lost connection`. After the rejoin the same message says `lost connection, came back 2 min later`. **If it doesn't say "lost connection"**, copy the last 20 lines of Valheim's console log from that time into the Results: the log's wording is the one thing not yet seen on your server |
| 5 | With both online, stop the test copy with its `Stop SRRVRR.bat`, start it again, then player B logs out | Nothing is posted at the start. B's report has the whole session's length and a last line `Measured from 8:15 PM` |
| 6 | With both online, end `valheim_server.exe` in Task Manager | One players message: "Valheim went down with 2 players online: BAD" with each name and time, and no "left" messages. The usual `valheim-offline-unexpected` notice comes too |
| 7 | Start Valheim. Player A joins; **once A is announced**, player B joins. Then use the **Stop** button on the test copy's page (`http://localhost:8199/`) | One report for each player. Within a few seconds of Valheim closing, each ends in `The host stopped the server.` (Discord may show it as edited). No "went down with players" message. The usual notices come too: `service-back` after the start, `valheim-stop` and `service-offline` after the stop |
| 8 | Set `PlayerReports = $false` in the test config, restart the test copy, one player joins and leaves | The plain "`<name>` left Valheim" with the Steam ID and time |
| 9 | T181-38: with two players online, `.\tools\Measure-SRRVRR.ps1 -Folder <test folder> -Budgets .\tools\budgets.psd1` | Every row "under". Paste the table into the PR |
| 10 | T181-39: `Get-ChildItem <test folder>\logs, <test folder>\state -Recurse -File \| Select-String -SimpleMatch '<A>', '<B>'` | Nothing found: no player's name is in any file |

## Results
Paste into the PR (no player names or Steam IDs, the PR is public):

```
#181 UAT on <date>, build <commit>: steps 1-10 pass / step <x> failed: <what happened>
```

## Clean up
Stop the test copy with `<test folder>\Stop SRRVRR.bat`, delete the folder, and delete the private channel's webhook.
