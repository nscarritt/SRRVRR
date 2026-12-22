# The deploy pipeline: every machine on the right version and settings

Status: written on the owner's go-ahead to build overnight, 2026-12-21. Project 2 of 2 (#138). Needs project 1
(`2026-12-21-srrvrr-standalone-install-design.md`) first.

## Why

The owner wants the latest release on both machines at the same time, without hand work, and with no drift between what
the machines should run and what they do run. A bad release must undo itself and say why in words a person can read.

## Owner's decisions (2026-12-21)

- Each machine pulls. Nothing pushes to a machine.
- New releases are tested automatically. A bad one is reverted automatically, with a readable explanation.
- An update never interrupts a game: the workstation waits until the game closes.
- No drift. Configuration is code.
- Built for running by itself, but starting manual.
- Releases are signed. Strong security patterns throughout.
- Status is visible and quiet: never a window that takes focus or interrupts a game.

## Goals

- **P1.** One signed file says which version and settings each machine should have. Changing it is how anything is deployed.
- **P2.** A machine that differs from it says so, and corrects itself when it is allowed to.
- **P3.** A release that fails its tests never stays live, on either machine.
- **P4.** Every deployment ends in one plain explanation: what happened, why, what it cost and what to do.
- **P5.** Going from manual to automatic is one setting for each machine.

## Non-goals

- Deploying Valheim, Plex, Windows updates or drivers. More than a handful of machines. A web console.

## What would make this a failure

- A machine runs code or settings the owner didn't sign.
- Someone with only the owner's GitHub account can get code onto a machine.
- A secret is in a repository, a log, the page, a Discord message or a command line.
- An update closes, slows or covers a game.
- A machine is left with no working SRRVRR because an update failed.

## Decisions

### P-D1 The desired state

A small **private** repository holds one file for each machine and one shared version:

```powershell
# fleet.psd1
@{ Serial = 12; Version = 'v1.7.0'; Previous = 'v1.6.0'; Machines = @('server', 'workstation') }
# machines\server.psd1: the settings file for that machine, with secrets by name
@{ Role = 'Server'; DiscordNoticeWebhookUrl = 'secret:DiscordNotices' }
```

- One `Version` for all machines, so they are meant to match by design.
- It is private because this repo is public and settings name hosts and addresses.
- `Deploy-SRRVRR.ps1 -Version v1.7.0`, run by the owner, checks the settings with SRRVRR's own rules, raises `Serial`, signs
  and commits. That is the approval. Going back is the same command with an older version.
- Each machine reads it with its own read-only credential, for that repository only.

### P-D2 Trust

| Threat | Answer |
|---|---|
| The GitHub account or a release is taken over | Releases and the desired state carry a signature made with a key that is never on GitHub. No valid signature, no install. |
| A file is changed on the way or in the zip | The signature covers a manifest with every file's SHA-256. A changed, missing or extra file is refused. |
| An old, vulnerable version is replayed | `Serial` only goes up; a machine remembers the highest it has seen and refuses a lower one. |
| The signing key is stolen or lost | Two public keys are pinned on each machine: the one in use and a spare kept offline. The spare can sign a replacement. |
| The updater is tampered with | Its code and pinned keys are in the folder only administrators can change (server). On a workstation, automatic updates as administrator need the same locked folder. |
| Secrets leak | Settings name a secret; the value is kept on the machine, encrypted by Windows (DPAPI), readable only by the account that runs SRRVRR. Never logged. |

- RSA 3072 with SHA-256 and PSS padding, from what Windows PowerShell 5.1 already has. No homemade cryptography.
- The private key is encrypted with a passphrase, on the owner's PC with an offline copy. The owner creates it; it is never
  made, seen or stored by an assistant or a workflow.
- Every refusal is an Error event with its reason.

### P-D3 An update, step by step

1. **Check** every 5 minutes, spread by a random minute. Nothing to do: nothing shown.
2. **Fetch and verify** the release and the desired state (P-D2), in a staging folder. Nothing live changes.
3. **Trial.** The new version runs as a test copy on a port from 8190 to 8199, with this machine's settings but its own
   data folder and with Discord, the Valheim buttons and updating turned off. It gets the checks in P-D4.
4. **Wait** for approval when `Updates = 'Manual'`, and on a workstation until no game is running.
5. **Switch.** Back up, stop cleanly, install, start.
6. **Test the live copy** for 2 minutes.
7. **Keep it,** or put the backup back, start it, and check that it answers.

- `Updates` is `'Off'`, `'Manual'` (the default) or `'Auto'`. Manual does steps 1 to 3, then waits for **Install now** in
  SRRVRR Control on a server, or `Update SRRVRR.bat` on a workstation. The page can't approve anything: it has no login.
- On a server the runner does this. On a workstation `Start SRRVRR.bat` does, in the same window, and only while SRRVRR runs
  there; otherwise at the next start.
- A failed version is not tried again on that machine unless the owner deploys it again (a higher `Serial`).
- The updater never replaces itself half way: the old one finishes the job and the new one starts with the next check.
- Power lost in the middle: a journal file says which step was reached, and the next start finishes or undoes it.

### P-D4 The tests

| Check | Trial | Live |
|---|---|---|
| Starts, and `/stats` answers within 120 s with the expected version | yes | yes |
| Every page file loads | yes | yes |
| CPU, memory, network and drives have readings; GPU and temperatures if the old version had them | yes | yes |
| Readings change over 60 s, and no reading stops | yes | yes |
| No new errors in the log compared with the old version | yes | yes |
| Uses no more than its CPU and memory budget | yes | yes |
| History from before the update is still there | | yes |
| Settings equal the desired state | yes | yes |
| The Valheim and Plex rows are as they were, if they were running | | yes |

A check compares with what this machine had before, so a machine with no GPU doesn't fail for having none.

### P-D5 Both or neither

- The server is the meeting point, because it is the one that always runs and accepts connections. The workstation reads
  the server's result and sends its own, signed with a secret the two share (HMAC-SHA256, with a time and a one-time number,
  so it can't be forged or replayed). The message can only say "this version passed" or "failed"; it can't start anything.
- If either machine fails, both go back to `Previous`, and both explanations say which one failed.
- A machine that is off or in a game doesn't hold up the other. If it fails later, both go back then.

### P-D6 Drift

- With every check, a machine compares its code with the signed manifest and its settings with the desired state.
- `Manual`: it reports the difference by name ("DriveWarnPercent is 90 here and should be 85"), never a secret's value.
  `Auto`: it puts it right, after a backup, and reports that.
- The page and Control show **In step** or **Differs**, with the version.

### P-D7 Showing it

- **The page, both machines:** a thin strip above the header while something is going on, e.g. "Updating to v1.7.0: testing,
  8 of 12 checks passed", and for an hour after, the result. During the switch, open pages say "Updating, back shortly".
  No sound, and no banner.
- **SRRVRR Control:** the same steps in its step list.
- **Workstation:** one silent Windows notification at the end, held back until no game is running. No window is opened or
  brought forward.
- **Discord:** one message at the end.
- `/stats` gains `deploy`: state, version, step, checks passed and total, and the explanation.

### P-D8 The explanation

Written for each deployment to `logs\deploy-YYYY-MM-DD.log`, the Flagged list and Discord. Always the same four parts:

> **SRRVRR v1.7.0 was removed from SERVER. v1.6.0 is back and working.**
> *Why:* v1.7.0 started, but its graphics card readings stopped after 20 seconds. The other 11 checks passed.
> *What it cost:* the page was down for 45 seconds. No history was lost.
> *What to do:* nothing. This machine will wait for a newer release.

Every check has its own sentence for failing. A cause that isn't known is called unknown, with the log lines to look at.

## Testing

- **Unit:** signatures (valid, altered, wrong key, spare key), serials, manifests, the journal after a stop at each step,
  each check's pass and fail sentence, drift, HMAC messages (forged, old, replayed). Keys are made for the test run only.
- **On test copies:** a good release; one that won't start; one whose readings stop; one that loses history; one too heavy;
  unsigned; altered. Each must end live on the right version with the right explanation.
- **Owner UAT:** a real release in `Manual` on both; one with a game open; one made to fail on purpose.

## Order of work

1. Signing and verifying. 2. The desired state and secrets. 3. The checks and the explanations. 4. The update steps and the
journal, on test copies. 5. The server's side, with Control. 6. The workstation's side. 7. Both or neither. 8. Drift.
9. The strip and the notification. 10. README, UAT and release.

## What only the owner can do

Create the signing key and its offline copy; create the private repository and the two read-only credentials; enter the
secrets on each machine; run the first install on each; later, set `Updates = 'Auto'`.

## Calls made here, not by the owner

A private repository for the desired state; the server as the meeting point; a 5-minute check and a 2-minute live test;
manual approval on each machine, not the page; a failed version waits for a new deployment.
