# Session reports: how a player's time on the server went (design)

Status: **approved by the owner on 2026-12-27** in conversation. Plan: `docs/plans/2026-12-27-srrvrr-session-reports-plan.md`.
Target: the first minor release after v1.6.0. It adds one setting and changes one Discord message; the web API is untouched. Builds on the Discord notices for Valheim
players (v1.1.0) and the alerting rules of #133; anything not said here stays as it is.

## Intent

In the owner's words: "I want to have srrvrr send a report on player experience, best possible, when they log out of a
game that is hosted on server, today being valheim (but to design with the end in mind, other games could be hosted),
with information that would show if they had a good or bad experience." Messages go through Discord. And: "I'd like to
avoid mods as much".

What it is taken to be for (a reading, not the owner's words): the host learns that somebody had a bad time without
having to ask, and learns whether the server or the player's own connection caused it.

- **Goals:** one message per session that says good, rough or bad, and why; a fair split between "the server" and
  "their side"; a shape a second game can use without rewriting the rating or the Discord part.
- **Non-goals:** a game mod, on the server or on players' PCs; judging whether someone had fun; a new card on the page.
- **Anti-goals:** a confident rating built on missing data; blaming a player's connection for a server fault; saving
  who played when.

## What the owner sees

The report replaces today's "left" message, in the same channel. Joins are unchanged.

```
Ivar left Valheim: GOOD (1 h 2 min)
No problems seen. Server reply 5 ms. Deaths: 0
```

```
Ragnar left Valheim: BAD (2 h 14 min)
Why: lost connection, came back 40 s later
Connection: froze 6 times, longest 9 s, only on Ragnar's side
Server: reply 4 ms typical, 180 ms slowest
Deaths: 3
```

```
Valheim went down with 2 players online: BAD
Ragnar (2 h 14 min), Ivar (40 min)
```

A part that could not be measured says "not measured". It is never left out silently and never counts as good.

## Approaches

1. **Valheim's log, SRRVRR's own readings and Windows' network events (recommended).** The per-program network tracker
   already receives one Windows event for every packet Valheim sends or receives, and uses only the program and the
   size. By Microsoft's documentation the same event carries the other end's address, and Valheim's dedicated servers
   have connected directly to players since patch 0.147.3, so each player's traffic can be told apart with no mod and no
   new Windows session. Neither has been seen on a live server yet (D6). It shows freezes, not ping in milliseconds.
2. **The log and SRRVRR's own readings only.** Less to build, but one player's bad connection is invisible until it
   drops completely. This is what remains if the check in D6 fails.
3. **A server-side mod.** The only source of true ping and packet loss for each player. Ruled out by the owner.
4. **Steam's web API.** Profile names and playtime. It has nothing about how a session went.

## Decisions

All are calls made in this design unless marked **(owner)**.

### D1. Where each fact comes from

| Fact | Source | Notes |
|---|---|---|
| Join, leave, session length | Valheim's console log | As today, with the fixes in D5 |
| Deaths | The log's character line ending `0:0` | Shown, never rated: dying is normal Valheim |
| Lost connection | The log's timeout line for that player | Wording to be confirmed on the server (D6) |
| Longest world-save pause | The log's save line, which gives milliseconds | Shown from 2 s up, never rated |
| Server reply time | The status query every 10 s, already read | Answered from the game's main loop. Needs `-public 1` |
| Freezes | Windows' network events for the Valheim process, on `ValheimPort` | D2 |

### D2. Freezes, and whose side they were on

- **A freeze** is 2 s or more with no packet from a player who is in the world. It is timed by each event's own
  timestamp, because Windows delivers events in one-second batches.
- **Whose side:**
  - Others online kept sending, and the server was answering normally: the player's side.
  - Half or more of the others were silent in the same seconds, or the server's reply was slow or missing: the server's
    side.
  - Nobody else was online and the server looked fine: "can't tell whose side".
- **Matching an address to a player:** the new address first seen in the 10 s before the log's connection line. If two
  could match, neither is measured. A wrong match is worse than none.
- **Addresses are private.** A player's address stays in memory until the session ends. It never reaches Discord, a
  log, `/stats` or a file.

### D3. The rating

The worst matching row wins, and the report's "Why" names it.

| Rating | When |
|---|---|
| **Bad** | Lost connection; the server went down unexpectedly; the server gave no reply for 30 s in a row; freezes add up to 60 s or 5% of the session, whichever is less, and at least 10 s |
| **Rough** | Replies over 250 ms in more than 5% of the session's readings (at least 3 readings); 3 or more freezes; freezes adding up to 10 s; or came back within 5 minutes of what looked like a normal quit |
| **Good** | None of these, and both the server and the connection were measured |
| **No problems seen** | None of these, but something was not measured |
| **Too short to rate** | Under 5 minutes with no problem |

- A quick return after a normal quit is only Rough because it may be harmless, such as switching characters.
- 250 ms is the page's existing amber limit for Valheim's reply. The other numbers are starting points. They live in one
  table in the code, to be tuned after two weeks of real sessions.
- **A stop the host asked for is not held against the session:** the page's Stop button within 10 minutes (the #133
  rule) with no Start since, or Maintenance on. The report adds "the host stopped the server", and earlier problems still count.

### D4. Sending

- The report posts at logout, so it is never late. SRRVRR keeps the message's id and edits that message, instead of
  posting another, if the player comes back within 5 minutes, or if Valheim goes down within a minute of them leaving.
- Server down with players online is one message listing them all. The existing "offline" error is unchanged.
- Everything already true of the sender stays: nobody can be pinged, the address is never logged, a failed send is
  logged at most once a minute, and nothing blocks the page.
- **Setting:** `PlayerReports`, default `$true`. `$false` keeps today's plain "left" message. Like the notices, it does
  nothing without `DiscordWebhookUrl`.

### D5. Fixes this needs in today's notices

Both were reproduced by running the current tracker on 2026-12-27.

- **The wrong name.** If Ragnar dies while Ivar is loading in, Ivar is announced as Ragnar, no join is posted under
  Ivar's name, and "Ragnar left" is posted when Ivar leaves. The character line carries a number for the player's
  connection: a number already known is a respawn, `0:0` is a death, and only a new number names a waiting player.
- **Silence after a crash.** When Valheim restarts, the tracker forgets who was online without a word. Those sessions now
  close as "server went down".

**After an SRRVRR restart** the log is read from its start without announcing anything, which brings back who is online,
since when, and their deaths. The log is emptied only when Valheim starts, so it covers every open session. Readings from
before the restart are gone and the report says "measured from 8:15 PM"; the connection of anyone already online is "not
measured", because D2 can only match an address at the moment it appears. No player name is written to disk, which keeps
the existing rule: files hold counts, not names.

### D6. Check on the real server first

Nobody has yet looked at these events for a live Valheim player, so the first task is a small read-only recorder, run on
the server for one evening with two or more players. It writes counts and gaps, with players as "player 1" and
"player 2". It has to show:

1. each player has an address of their own on the game port;
2. packets arrive steadily in normal play, including through a portal and while loading (if a portal looks like a freeze,
   the 2 s limit moves);
3. a pulled network cable shows as a freeze and then as the log's timeout line;
4. a clean quit and a killed game look different in the log, or they don't, and the report stops claiming to know;
5. the character line's number stays the same through a death and respawn.

**Known so far** (the recorder's own test in CI, Windows Server 2022, 2026-12-27; a stand-in program, not Valheim): the
events arrive for a program that isn't SRRVRR's, and a 1.5 s silence shows as one. A received packet has the game port in
the first port field (`dport`), a sent one in the second (`sport`). The five points above still need the evening.

If 1 or 2 fails, the connection line is dropped and approach 2 ships. The rest of the design does not depend on it.

### D7. Room for another game

| Shared by every game | Supplied by each game |
|---|---|
| Sessions, freezes, whose side, the rating, the report's text, Discord | Its name, process and port; a reader that turns its log lines into connect, join, death, lost, leave and save; how to ask how fast it answers |

Only Valheim is built. A game that has no such log says "not measured" for those parts. Many Steam game servers answer
the same status query SRRVRR already sends, so reply time is likely to come free.

## Limits to know about

- **No ping in milliseconds.** A steady but slow connection can still rate Good.
- **Nothing from the player's own PC:** low FPS or a crash there looks like a quit or a lost connection.
- **Crossplay servers** are not covered: they relay players' traffic, and SRRVRR's join notices rely on Steam IDs.
- **SRRVRR needs administrator** for the network events, as the per-program network numbers do today.

## Not in this release

- **Pinging the player's home address.** Many routers don't answer, and it would be SRRVRR contacting players' homes.
- **A Discord poll on each report** ("How was it?"). It is the only way to learn about problems on a player's PC, but it
  is noise until the reports have proved useful.
- **Trends per player.** They need names on disk.
- **Reports for other games,** and anything on the page.

## Build order

On top of v1.6.0. The log's path comes from one function, so the standalone install's `ValheimLogFile` setting can take
it over later.

1. The recorder and the evening on the server (D6).
2. The two fixes and the quiet re-read after a restart (D5). Worth releasing even if nothing else is.
3. Sessions, rating and report from the log and the server's replies (D1, D3, D4).
4. Freezes and whose side (D2), if the check passed.

## Left to the builder

- The names and layout of the code, provided the shared part names no game.
- How packets are tallied, provided the 1-second loop stays inside `tools\budgets.psd1`.
- The exact wording of each "Why", provided it states a fact and a number.

## Testing

- **Log to report:** recorded log samples with made-up names and IDs go in, exact messages come out. They cover a clean
  quit, a timeout, a quick return, a death while someone loads in, a crash with players online, a host stop, and an
  SRRVRR restart partway through.
- **Rating:** each row of D3 at its limit and just under it.
- **Whose side:** one player silent, everyone silent, one player alone, a slow server.
- **Privacy:** no address in any message, log line, file or `/stats` reply, and no name in any file.
- **Discord:** an edit goes to the right message; a failed post followed by a return doesn't throw.
- **UAT on the server:** a clean quit, a pulled cable, a quick rejoin, the Stop button and a killed server, each checked
  against what Discord shows.
