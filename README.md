# SRRVRR

![SRRVRR dashboard: CPU, memory, GPU and network graphs, a Processes table with Valheim and Plex activity, and a Storage card with drive health and read/write speed](docs/screenshot.png)

*A live SRRVRR dashboard. Private share names are blurred.*

A tiny live CPU / memory / GPU / network dashboard for Windows, in the spirit of
Task Manager's Performance tab. Run it on one machine and watch it from any
browser on your network.

A PowerShell script and its modules. Nothing to install.

Current version: **1.6.0**. See the [changelog](CHANGELOG.md) for what changed in each version.

## Contents

- [What it shows](#what-it-shows)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Settings](#settings)
  - [Data folder and logs](#data-folder-and-logs)
  - [Upgrading from an older version](#upgrading-from-an-older-version)
  - [CPU and memory temperatures](#cpu-and-memory-temperatures)
  - [Command-line override](#command-line-override)
  - [Firewall rules](#firewall-rules)
- [Security warning: public IP addresses](#security-warning-public-ip-addresses)
  - [Disclaimer and limitation of liability](#disclaimer-and-limitation-of-liability)
- [Remote access with Tailscale](#remote-access-with-tailscale)
- [Side by side](#side-by-side)
- [Arranging the page](#arranging-the-page)
- [Icons and adding SRRVRR to a phone](#icons-and-adding-srrvrr-to-a-phone)
- [Processes table](#processes-table)
- [Alerts](#alerts)
- [Administrator vs. not](#administrator-vs-not)
- [Running SRRVRR at boot](#running-srrvrr-at-boot)
- [Running on a workstation](#running-on-a-workstation)
  - [The AI server card](#the-ai-server-card)
  - [Games](#games)
- [SRRVRR Control](#srrvrr-control)
- [Recovery](#recovery)
- [Troubleshooting](#troubleshooting)
- [How it works](#how-it-works)
- [Checks and tests](#checks-and-tests)
- [License](#license)

## What it shows

Updated every second, each with a graph: Live (the last 60 seconds), 15m, 1h, 6h or 24h, chosen with the buttons at the
top (each browser remembers its choice; see below). SRRVRR keeps those 15 minutes itself, so
a page you open, or one that comes back after losing its connection, starts with full graphs. A
second with no reading (SRRVRR stopped, or the page lost touch) shows as a gap in the line.

| Card    | Details |
|---------|---------|
| CPU     | Overall utilization (the same number Task Manager shows), and the processor's name (e.g. "Intel Core i7-13700K"). The tile shows the maker's logo (Intel or AMD) |
| Memory  | % used and GB used / total, and the memory's maker and type (e.g. "G.Skill DDR5"; "Mixed" when sticks come from different makers). The tile shows the maker's logo for Samsung, SK hynix, Micron (and its Crucial brand), Kingston, Corsair, G.Skill and ADATA. Hover for each stick's slot, part number, size and the speed it runs at now |
| GPU     | Busiest engine (e.g. 3D, video decode) of one chosen GPU, plus its dedicated memory in use. The tile shows the card maker's logo (NVIDIA, AMD or Intel) |
| Network | Receive and send rates across all adapters |

Below the graphs, a **Processes** table shows CPU, memory, GPU and network up/down for
specific programs (a Valheim dedicated server and Plex), or "Offline" when they aren't running.

A **Storage** card lists every local drive (1 GB or larger) with a usage bar, used/total space and
the health Windows reports for the disk it's on (Healthy / Warning / Unhealthy, from the drive's
own SMART self-monitoring). Bars turn amber at 85% full and red at 95%. Drives are re-checked
every 30 seconds on a separate background thread, so the once-a-second graphs never stall. The
last column shows each drive's live read and write speed in fixed-width cells, in bytes per second
scaled from B/s to GB/s, updated every second from Windows' per-drive disk counters. Each value is
colored by how close it is to the drive's maximum speed: amber at 70%, red at 90%. Windows doesn't
report a drive's maximum, so SRRVRR uses the typical ceiling for its connection and media type
(NVMe SSD ~3,500 MB/s, SATA SSD ~550 MB/s, hard drive ~200 MB/s, USB ~400 MB/s, otherwise
~500 MB/s), raised to the fastest speed actually seen on that drive if it ever goes faster.

The header shows how long the server has been up (e.g. "Up 3 days, 4 hours") and an amber
**Restart pending** badge when Windows has installed updates that are waiting for a restart
(checked every 60 seconds via the registry markers Windows Update and the servicing stack set).

For NVIDIA cards, the GPU tile also shows the card's temperature next to its usage, from
`nvidia-smi` (installed with NVIDIA's driver), updated every 5 seconds. It turns amber at 80 °C
and red at 90 °C. AMD and Intel have no built-in equivalent, so their cards show no temperature.

The CPU and Memory tiles show a temperature the same way, updated every 5 seconds, once
[temperature sensors are set up](#cpu-and-memory-temperatures):

- **CPU:** the package temperature, the overall reading the processor reports for itself (AMD
  calls it Tctl). An average across cores could hide one hot core. Amber at 80 °C, red at 90 °C;
  most current desktop processors throttle at 95–105 °C. Hover for each core.
- **Memory:** the hottest stick, read from each stick's own sensor, since one overheating stick is
  what causes errors. Amber at 70 °C, red at 80 °C; memory is specified to 85 °C. Hover for each
  stick. DDR5 sticks have a sensor; most DDR4 sticks don't, and then the tile shows a gray
  **No sensor** (hover names the sticks).

When temperatures can't be read (not set up, not running as administrator, or the sensors don't
answer), the tiles show an amber **Temp n/a**; hover for the reason.

**On a [workstation](#running-on-a-workstation):** a **Video memory** tile sits beside the GPU tile. It shows the
card's dedicated memory in use of its total (e.g. "17.8 / 24 GB"), the shared (system) memory the card is using,
on an NVIDIA card how busy the memory is ("bandwidth 10%": the share of time it was being read or written), and a
graph of the first two. When the dedicated memory has been 95% full for 10 seconds and 1 GB or more of shared memory
is in use, the tile shows **Spilling into RAM** in amber: Windows has run out of video memory and is borrowing
system memory, which makes work on the GPU slow. It clears when the dedicated memory has stayed below 90% (or
shared memory below 0.5 GB) for 30 seconds. On an NVIDIA card the GPU tile names the card on its first line
(e.g. "NVIDIA GeForce RTX 4090"; hover for its engine and memory in use) and shows on a second line its power (of
the card's limit), its clock (of its maximum) and the fan, e.g. "312 of 450 W · 2,610 / 3,105 MHz · fan 48%", and an
amber badge says why the card is being held back: **Hot**, **Power limit** or **Slowed**. These come from `nvidia-smi` every 5 seconds; a part the
driver doesn't report is left out. The clock is coloured against the card's stock top clock: the top clock
the driver reported the first time SRRVRR saw the card (cards don't report a factory clock), kept in
`state\gpu-stock.json` by card name so a later overclock can't move it. Yellow means the clock is at 98% of it or
more, red above it (only possible overclocked), and a fire emoji 5% or more above it; hover the clock to see the stock
top. If the card was already overclocked the first time SRRVRR saw it, put it back to stock, delete
`state\gpu-stock.json` and restart SRRVRR. A PC with no GPU counters shows "n/a" for video memory.

The page follows your system's light/dark theme and works on phones.

## Requirements

- Windows 10/11 or Windows Server with Windows PowerShell 5.1 (built in), in any display language
- Any modern browser to view the page

**Language support.** Windows translates performance-counter names into its display language,
which breaks tools that look counters up by name with `Get-Counter`. SRRVRR doesn't use it: it
reads counters through .NET, which resolves the English names on every language edition of
Windows, and its other checks (drive health, firewall, registry) don't depend on the language.
The page and console text are in English. It has been tested on English Windows only; if
something doesn't show up on another language, please open an issue.

## Quick start

1. Copy these files and folders to the machine you want to watch, all in one folder:
   - `SRRVRR.ps1`, and the `modules` and `web` folders next to it
   - `Start SRRVRR.bat`
   - `SRRVRR.config.example.psd1`
   - `Install Temperature Sensors.bat` and `Install-TemperatureSensors.ps1` (optional, for CPU
     and memory temperatures)
   - `Stop SRRVRR.bat` (optional, to stop it cleanly)
   - `VERSION` (optional, so the page shows the release's version)
2. Copy `SRRVRR.config.example.psd1` to `SRRVRR.config.psd1` and edit it
   (see [Settings](#settings)). Without it, the defaults below are used.
3. Optional: double-click `Install Temperature Sensors.bat` once (see
   [CPU and memory temperatures](#cpu-and-memory-temperatures)).
4. Double-click `Start SRRVRR.bat` and click **Yes** on the administrator prompt. Say **No** to
   run it without administrator (see [Administrator vs. not](#administrator-vs-not)).
5. Open the address the window shows, e.g. `http://<that-machine>:8099` or
   `http://<its-IP>:8099`, from any browser on your network.

Leave the window open while you want monitoring. To stop it, press Ctrl+C in the window, or
double-click **`Stop SRRVRR.bat`**, which stops the SRRVRR in its own folder (a test copy in another
folder isn't touched): it signals SRRVRR to save and close, ends it if it hasn't closed after 10 seconds,
closes its window, and says what happened. When SRRVRR was started as administrator, it asks for
administrator too, since only administrator can signal it then. It runs `SRRVRR.ps1 -Stop`, which you
can also run yourself. Closing the window is a hard stop: it skips the save, so up to 5 minutes of
history and the last log line can be lost.

Clicking in SRRVRR's window does nothing: SRRVRR turns off the console's click-to-select, because an open
selection makes Windows pause SRRVRR and the page stops updating. To copy text from the window, use the window
menu (click the icon at the top left, then Edit > Mark), and press Esc when done: SRRVRR is paused until then.

### CPU and memory temperatures

Windows has no built-in way to read the processor's or memory's temperature, so SRRVRR uses two
free components, which `Install-TemperatureSensors.ps1` downloads and sets up:

- **[LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor)'s sensor
  library** (MPL-2.0), copied to `lib\LibreHardwareMonitor` next to `SRRVRR.ps1`. Only the
  library and the files it needs are kept, not the app.
- **The [PawnIO](https://github.com/namazso/PawnIO.Setup) driver**, signed by its author, which the library uses to
  read the sensors. It replaces the old WinRing0 driver that antivirus software flags.

Close SRRVRR, double-click **`Install Temperature Sensors.bat`**, and click **Yes** on the
administrator prompt. The window stays open at the end so you can read what happened. It runs
`Install-TemperatureSensors.ps1`, which you can also run yourself from an administrator
PowerShell window. Both downloads are pinned to one version and checked against a known
SHA-256 hash, and the PawnIO installer's signature is checked too; anything that doesn't match is
refused. At the end it reads the temperatures once, so you can see they work. Then start SRRVRR
again. Running it again is safe: it replaces the library and installs PawnIO only when it's
missing or older. To remove it all: delete the `lib` folder, and uninstall PawnIO from
**Settings > Apps**.

## Settings

All settings live in `SRRVRR.config.psd1`, next to `SRRVRR.ps1`. Restart the
monitor after changing it.

That file is listed in `.gitignore`, so it is never committed to the repository and pulling or
copying a new version of the code never overwrites it.

When updating, replace the code folders and files and nothing else. Stop SRRVRR first, delete the old
`modules` and `web` folders and copy in the new ones whole (so no old file is left behind), then
replace `SRRVRR.ps1`, `Start SRRVRR.bat`, `Stop SRRVRR.bat`, `SRRVRR Control.ps1`, `SRRVRR.ico`, `Create-Shortcuts.ps1`, `SRRVRR.config.example.psd1`,
`Install Temperature Sensors.bat`, `Install-TemperatureSensors.ps1`, `README.md`, `CHANGELOG.md`,
`SECURITY.md`, `VERSION` and `LICENSE`. Never replace your `SRRVRR.config.psd1`, or the `state`, `logs` and
`lib` folders: they hold your settings, your data and the temperature sensor library.

| Setting | Default | Values |
|---------|---------|--------|
| `Port` | `8099` | Port the dashboard is served on. The monitor always listens on this machine's own addresses (its name, its network IP and `localhost`). Ports 8090 to 8099 are for production copies; a test copy built by `tools\New-TestBuild.ps1` must use 8190 to 8199 (default 8199, the shadow of 8099) and stops with a settings error on any other port. A port something already listens on is refused at start (see below). |
| `FirewallScope` | `'LocalSubnet'` | The firewall rule is always set up, since other PCs can't reach the page without it. This chooses who it lets in: `'LocalSubnet'` = devices on the same local network. `'Allowlist'` = only `FirewallAddresses`. `'Blocklist'` = the local network, except `FirewallAddresses`. |
| `FirewallAddresses` | `@()` | Addresses for `Allowlist`/`Blocklist`: single IPs, ranges or subnets, e.g. `@('192.168.1.20', '192.168.1.100-192.168.1.120', '10.0.0.0/24')`. Private addresses only: `192.168.x.x`, `10.x.x.x`, `172.16-31.x.x`, `169.254.x.x`, `127.x.x.x`, IPv6 `fe80::/10` and `fc00::/7`; anything else stops the monitor with a message (but see `AllowPublicAddresses`). |
| `AllowPublicAddresses` | `$false` | **Security risk, at your own risk.** `$true` lets an `Allowlist` also contain specific public (internet) IPs, single addresses only. Read [Security warning: public IP addresses](#security-warning-public-ip-addresses) first. |
| `PreferredGpu` | `''` | The graphics card to show, by its exact name as Windows reports it (dxdiag > Display > Name, or Device Manager > Display adapters), e.g. `'NVIDIA T600'`. Not case-sensitive. `''`, or a name that isn't found, = the GPU with the most video memory. At startup the console shows the card in use and its size (e.g. `NVIDIA T600 · 4 GB`), and lists every GPU's name if `PreferredGpu` isn't found, so you can copy one. |
| `Processes` | all `$true` | One switch per built-in table row, e.g. `@{ Valheim = $true; Plex = $false }`. `$false` hides that row; the table disappears when every row is hidden. |
| `ValheimPort` | `2456` | The Valheim server's game port. Its player count is read from the status query on the next port up. |
| `DataPath` | `''` | Where SRRVRR keeps its `state` and `logs` folders. `''` = SRRVRR's own folder; or a full local folder path with a drive letter, e.g. `'D:\SRRVRR'`. See [Data folder and logs](#data-folder-and-logs). |
| `LogRetentionDays` | `31` | How many days of logs to keep, 7 to 366. |
| `MaintenanceHours` | `2` | How long the Maintenance checkbox stays on, in hours (0.25 up to `MaintenanceMaxHours`). |
| `MaintenanceMaxHours` | `8` | The longest Maintenance can stay on, in hours (1 to 24). |
| `DriveWarnPercent` | `85` | The percent of a drive that is used when its Storage bar turns amber and a "filling" banner shows, 50 to 99 (below `DriveFullPercent`). |
| `DriveFullPercent` | `95` | The percent used when the bar turns red and the drive is flagged as almost full, 50 to 99. A drive has to fall 2 points below a threshold before its level goes back down. |
| `Role` | `'Server'` | What this copy is for: `'Server'` (a home server, as before) or `'Workstation'` (a PC; see [Running on a workstation](#running-on-a-workstation)). Not case-sensitive. |
| `DisplayName` | `''` | The name in the page header and the browser tab. `''` = SRRVRR on a Server, or the computer's name on a Workstation; otherwise 1 to 32 characters: letters, digits, spaces, `-`, `_` and `.`. |
| `ComfyUi` | `@()` | The ComfyUI servers the AI server card watches (Workstation only; a Server ignores it, with a line at startup). Up to 4 entries like `@{ Name = 'Main'; Port = 8188 }`: a name of 1 to 20 characters (letters, digits, spaces, `-`, `_` and `.`) and a port from 1024 to 65535, each different, and not SRRVRR's own `Port`. The host is always this PC (127.0.0.1). See [The AI server card](#the-ai-server-card). |
| `DiscordWebhookUrl` | `''` | Server only. `''` = off. A Discord webhook address (channel settings, Integrations, Webhooks): SRRVRR then watches Valheim's console log (`<ServerAppsFolder>\Logs\Valheim-console.log`) and posts the character name, Steam ID (linked to the Steam profile) and the time when a player joins or leaves. Valheim's log has no Steam names, so the name is the one the player chose in game. Names can't ping anyone. Keep the address secret: anyone who has it can post to that channel. A failed post is logged (at most once a minute) and never stops SRRVRR. |
| `DiscordNoticeWebhookUrl` | `''` | `''` = off. A second Discord webhook address for this machine's general notices, on a server or a workstation: warnings and flags (a service offline, a drive filling, SRRVRR started or stopped). Anything about Valheim goes to `DiscordWebhookUrl` instead. Nothing is sent while Maintenance is on. Keep the address in your own `SRRVRR.config.psd1` (never committed). |
| `ServerAppsFolder` | `'C:\ServerApps'` | Server only. The server apps folder: its `Logs` folder holds Valheim's console log. |
| `ValheimControlToken` | `''` | Server only. `''` = no buttons. Otherwise a secret of 24 to 128 characters (letters, digits, `-`, `_`): the page then shows **Valheim Start** and **Stop** buttons in the header. The first press asks for the token once, and the browser remembers it. A button runs the server apps' `Start-ServerApps.ps1` or `Stop-ServerApps.ps1` with `-App Valheim`, so SRRVRR and Plex are never touched and the page stays up. SRRVRR must run as administrator or SYSTEM; otherwise the buttons stay off, with a line at startup. One run at a time, one request per address every 20 seconds. The token crosses your network in plain HTTP, like the rest of the page, so use a token you use nowhere else. Each request, and each wrong token, is logged with the address that sent it. |
| `AllowedHostNames` | `@()` | Up to 8 full DNS names, like `@('alexandria.tail1234.ts.net')`, that a reverse proxy in front of SRRVRR puts in the `Host` and `Origin` headers (for example `tailscale serve`, which answers on https port 443 and forwards to this port). A listed name is accepted with no port, in any case, over `http` or `https`; every other name still has to be this machine's own, with SRRVRR's `Port`. No scheme, port, path, address or trailing dot. See [Remote access with Tailscale](#remote-access-with-tailscale). |
| `PeerUrl` | `''` | `''` = the page shows only this machine. Otherwise the other machine's address, like `https://dev.tail1234.ts.net` or `http://localhost:8192`: no path, no query, no trailing slash, at most 200 characters. The page then shows that machine beside this one (side by side), reading it from your browser. |
| `PeerOrigins` | `@()` | Up to 8 origins, like `@('https://alexandria.tail1234.ts.net')`, of pages that may read this machine's `/stats`, `/history` and `/events` from a browser (CORS). Scheme and port must match exactly (the host's case does not matter); no path, no trailing slash, no `*`. Empty = no other page may. Nothing else is ever opened: not the page files, the manifest or any button. |

Example:

```powershell
@{
    Port              = 8099
    FirewallScope     = 'LocalSubnet'
    FirewallAddresses = @()
    PreferredGpu      = 'NVIDIA T600'
    Processes         = @{ Valheim = $true; Plex = $true }
}
```

`SRRVRR.config.example.psd1` has the same settings with comments explaining each one.
Unknown settings are ignored with a warning; an invalid setting stops the monitor with one message
saying what's allowed (exit code 2).

### Data folder and logs

SRRVRR keeps its data in two folders under `DataPath` (by default its own folder): `state` and `logs`.
It creates those two, never `DataPath` itself.

- **The log**, `logs\srrvrr-YYYY-MM-DD.log`, one file per day: every startup step, settings problems,
  errors from the background readers (each written when it appears or changes, and at most once a
  minute), crashes with their details, and a last line saying why SRRVRR stopped, e.g.
  `stopped: requested (exit 0)`. Each day's file stops growing at 20 MB.
- **The event log**, `logs\events-YYYY-MM-DD.jsonl`, one JSON object per line: warnings and flags (a
  service offline or back, a status query that stopped answering, drive health, the data folder),
  Windows waiting to restart, Maintenance on and off with the address that asked, and every start and
  stop with its reason. Player names, Plex users and devices, and titles never reach it, only counts.
  Each day's file stops growing at 20 MB, except for flags.
- **Old logs** (both kinds) are removed once they're older than `LogRetentionDays`, after the start and
  once a day. Only files directly in `logs` with those exact names are touched; the newest 7 days are
  always kept, and nothing is removed if the clock looks wrong.
- **Maintenance**, `state\maintenance.json`, so a restart in the middle of maintenance doesn't set off
  alerts.
- **The graph history**, `state\history.json`: the last 15 minutes of CPU, memory, GPU and network
  readings (numbers only, about 50 KB), saved every 5 minutes and when SRRVRR stops cleanly. At the
  start it's used if its newest reading is under 15 minutes old. A damaged file, one over 2 MB or one
  from a newer version is renamed `history.json.bad` and history starts empty; nothing else breaks.
- **The 24-hour history**, `state\history24\`: one file a UTC hour, `YYYY-MM-DDTHH.csv`, of readings (numbers
  only, no names) for the 24-hour graph. About 0.4 MB a day on a Server (measured: about 45 bytes a row, 8,640 rows a day). Files that ended more than 25 hours ago are deleted, and
  the folder stays under 10 MB. Older versions ignore the folder. See [24-hour history](#24-hour-history).
- **If `DataPath` is missing or can't be written**, at start or later, SRRVRR uses its own folder until
  the next restart and logs a flag saying so. The Storage card keeps watching the drive that holds
  `DataPath`, even a USB drive, and shows it as Missing when it's gone.
- **It refuses to start** (exit code 3) if the data folder is shared on the network, is on a network
  drive, or is already used by another copy of SRRVRR. That includes a folder on a drive you share as
  a whole (a share of `E:\` covers everything on E:), and a drive root with a shared folder below it.
  Windows' own hidden drive shares (`C$` and the like) don't count. Pick a folder no share covers.
- **It refuses to start** (exit code 3) if its `Port` is already in use by another program (including another
  copy of SRRVRR): it stops at once with "port 8199 is already in use by another program" and never takes a
  different port. A test copy (a folder with `TESTBUILD.txt`) also stops, with a settings error (exit code 2), if
  its `Port` isn't from 8190 to 8199, so one started by hand can't take a production port (8090 to 8099).
- **When run as administrator**, it makes sure only SYSTEM and Administrators can change `state` and
  `logs`; everyone who could read them before still can.

Exit codes, for anything that starts SRRVRR: 0 a clean stop, 2 a settings error, 3 a refusal to start,
anything else a crash.

### Upgrading from an older version

**Renamed from System Monitor to SRRVRR.** The files are now `SRRVRR.ps1`, `Start SRRVRR.bat` and
`SRRVRR.config.example.psd1`, and the firewall rules are named "SRRVRR". On first start the old
"System Monitor" firewall rules are removed automatically, and an existing
`SystemMonitor.config.psd1` is still read (with a note to rename it to `SRRVRR.config.psd1`).

`ListenAddress`, `OpenFirewall` and `GpuFallback` are no longer used: the monitor always listens
on this machine's own addresses, always sets up the firewall rule, and falls back to the GPU with
the most video memory. An old config still works; the monitor just notes that those settings can
be deleted. `PreferredGpu` now needs the card's full name (e.g. `'NVIDIA T600'` rather than
`'T600'`); if it doesn't match, the startup message lists the names to choose from.

### Command-line override

```powershell
.\SRRVRR.ps1 [-Port <number>]
```

`-Port` overrides the config file for that run.

### Firewall rules

The rules are rebuilt on every start to match the current settings:

- `LocalSubnet`, `Allowlist`: one Allow rule, "SRRVRR".
- `Blocklist`: an Allow rule for the local network plus a Block rule, "SRRVRR (blocked)",
  for `FirewallAddresses` (Windows applies Block rules first).

The page has no password, so it is deliberately limited to local networks: every scope only
admits local-network addresses, unless you opt in to `AllowPublicAddresses` (below). To remove
the rules:

```powershell
Remove-NetFirewallRule -DisplayName 'SRRVRR', 'SRRVRR (blocked)'
```

## Security warning: public IP addresses

> **USE AT YOUR OWN RISK.** Setting `AllowPublicAddresses = $true` and listing public IPs in an
> `Allowlist` exposes this monitor to the internet. Do this only if you understand and accept
> the risks below.

SRRVRR was built for trusted home and office networks. It was **not** designed or
security-tested for the internet. If you allow public IP addresses:

- **No password.** Anyone who connects from an allowed IP sees the page. There is no login.
- **No encryption.** The page is served over plain HTTP. Anything between you and the server
  (public Wi-Fi, your mobile carrier, ISPs along the way) can read it.
- **IP addresses are a weak lock.** Many people can share one public IP (mobile carriers,
  hotels, offices, carrier-grade NAT), and home IPs change: the address you allowed today may
  belong to a stranger tomorrow.
- **It reveals information.** Your computer's name, which programs are running (e.g. your game
  or media server), and patterns of activity, such as when you're streaming, playing, or away.
- **More attack surface.** Opening a port means internet scanners will find it. Any flaw in this
  script, PowerShell, or Windows' web server component (`HttpListener`/`http.sys`) becomes
  reachable from the internet.
- **You must also forward the port on your router.** That is a change you make outside this
  tool, and it is your responsibility to undo it.

Safeguards in this tool: public addresses are refused unless you opt in, only in an
`Allowlist`, only as **single** IPs (no ranges, subnets or "any"), and every start prints a
warning listing the public IPs that are let in.

Found a security problem? Please report it privately, as described in the
[security policy](SECURITY.md), rather than in a public issue.

**Safer alternative:** use a VPN to reach your home network instead of opening a port, or your
router's built-in VPN. The page then stays on your local network.

### Disclaimer and limitation of liability

This software is provided **"as is"**, without warranty of any kind, express or implied,
including but not limited to the warranties of merchantability, fitness for a particular purpose
and non-infringement. In no event shall the authors or copyright holders be liable for any
claim, damages or other liability, whether in an action of contract, tort or otherwise, arising
from, out of or in connection with the software or the use or other dealings in the software,
including, without limitation, any exposure of your systems or information resulting from
enabling `AllowPublicAddresses`, opening firewall ports, or forwarding ports on your router.
**By enabling `AllowPublicAddresses`, you accept full responsibility for the consequences.**

## Remote access with Tailscale

To see the page from your phone away from home, don't open a port on your router or use `AllowPublicAddresses`: SRRVRR has
no login and isn't security-tested for the internet. Put it on a private network instead. [Tailscale](https://tailscale.com)
(a WireGuard-based VPN with an app for Windows and phones) fits well:

- **Nothing is exposed.** Only devices signed in to your tailnet can reach the server. Sign-in uses your identity provider
  (turn on MFA there), each device is approved, and a Tailscale access rule can limit this server's page to your phone and PC.
- **Everything is encrypted** between devices, so the plain-HTTP page and the Valheim token are not readable on the wire.
- **A real `https://` address** comes from `tailscale serve`, which puts a certificate on the server's tailnet name and
  forwards to SRRVRR on this machine only (`127.0.0.1`).

Setup, once:

1. Install Tailscale on the server, your PC and your phone, and sign in to the same tailnet. In the Tailscale admin console
   turn on MagicDNS and HTTPS Certificates.
2. On the server, in an administrator PowerShell (use your own `Port`; 8099 is the default):

   ```powershell
   tailscale serve --bg 8099
   tailscale serve status
   ```

   `status` shows the address, like `https://alexandria.tail1234.ts.net`.
3. Add that name, with no `https://` and no port, to `SRRVRR.config.psd1` and restart SRRVRR:

   ```powershell
   AllowedHostNames = @('alexandria.tail1234.ts.net')
   ```

4. Open the address on your phone with Tailscale connected.

Without step 3 SRRVRR refuses the page (421): the proxy sends its own name in the `Host` header, which SRRVRR only accepts
when you list it. The Maintenance and Valheim buttons use the same list for their `Origin` check. The firewall rule can stay
at `LocalSubnet`: the proxy reaches SRRVRR over the loopback address. Keep `ValheimControlToken` set: the tailnet decides who
can reach the page, and the token is a second lock on the Valheim buttons.

## Side by side

One page can show two SRRVRR machines, like your server and your dev PC, each in its own column. This machine is first;
the other is the peer. Your browser reads the peer directly, so SRRVRR makes no new outbound connection.

Setup, on each machine (do the [Tailscale setup](#remote-access-with-tailscale) first, on both):

1. Run `tailscale serve --bg <port>` on both machines, and put each machine's own tailnet name in its `AllowedHostNames`.
2. Set `PeerUrl` to the other machine's `https://` address, like `https://dev.tail1234.ts.net` (no path, no trailing slash).
3. Set `PeerOrigins` to the page addresses that may read this machine: the other machine's `https://` address. If you
   also open the other machine's page as `http://localhost:<its port>`, add that origin too (a page reads the machine
   it is not served by, so its origin goes in the other machine's list). Restart SRRVRR.

```powershell
PeerUrl     = 'https://dev.tail1234.ts.net'
PeerOrigins = @('https://dev.tail1234.ts.net', 'http://localhost:8099')   # 8099 = the other machine's port
```

`tailscale serve` forwards to the copy on loopback, so the peer needs no firewall rule. Opening the page as
`http://localhost:<port>` needs that origin in the peer's `PeerOrigins`. A `http://localhost:<port>` entry in
`PeerOrigins` lets any page served at that address, in any browser that can reach this machine, read its stats.

What you see:

- From 900 px wide, two columns, this machine first, each with a header: name, status, uptime and version. Below 900 px
  one column, with a switch naming both machines (each browser remembers it).
- Range, zoom, Back and the hover line are shared by both columns. Banners (and the ding) from the peer start with its name.
- One layout for both columns; in two columns every tile is full width (so the **Size** button is hidden there).
  **Edit layout** works in this machine's column; with one column shown, it switches to this machine's.
- Maintenance and the Valheim buttons are only in the column of the machine whose page you opened; the peer column only says
  "Maintenance on until ..." when it is on.
- If the peer can't be read, its column says "Can't read" with the peer's address and this page's origin, and which
  `PeerOrigins` must list it, and tries again every 5 seconds. This machine's column keeps updating. A peer older than
  1.2.0 shows the same message.

With `PeerUrl` empty (the default) the page shows only this machine, exactly as before.

## Arranging the page

Click **Edit layout** in the header to move, resize and hide the tiles. Each tile gets a bar with a handle (`::`) you can
drag by (mouse, pen or touch), **up and down** arrows (also for the keyboard), a **Size** button (half width or full width;
on a phone, where there is one column, only the order matters) and **Hide**. Hidden tiles are listed under the page with a
**Show** button. **Done** leaves edit mode; **Reset** puts every tile back where it started. Escape while dragging puts the
tile back.

The layout is kept in your browser, so your phone and your PC each have their own, and it survives reloads and upgrades: a
tile added by a later version appears at its default place, straight after the tile it follows on a fresh page (or
first, if none of the tiles before it is in your layout). Nothing is sent to SRRVRR. A tile that SRRVRR hides by itself
(no GPU, no Plex, a workstation without Processes) stays hidden whatever you chose. If the browser blocks site data, the
page says so and the layout lasts until you close it.

## Icons and adding SRRVRR to a phone

SRRVRR has one mark, used in the browser tab, on a phone's home screen and on the Windows shortcut. The art is the
final logo, `tools\icon\srrvrr-master.png` (the mark on a transparent background). To change it, replace that file and run `tools\New-Icons.ps1`.

- **iPhone:** open the page in Safari, Share, **Add to Home Screen**. The name is the one at the top of the page
  (`DisplayName`), so a server, a workstation and a test copy are told apart.
- **Android:** open the page in Chrome and choose **Install app** or **Add to Home screen**. Install needs HTTPS, which the
  [Tailscale setup](#remote-access-with-tailscale) gives; over plain http only the bookmark and its icon work.
- **Windows:** run `Create-Shortcuts.ps1` in the SRRVRR folder. It asks first, then makes **SRRVRR**, **Stop SRRVRR** and
  **SRRVRR Control** shortcuts with the icon on the Desktop and in the Start menu; use `-Desktop` or `-StartMenu` to pick one, and `-WhatIf`
  to see what it would do. It writes nothing else and can be run again. **SRRVRR** opens [SRRVRR Control](#srrvrr-control)
  and presses Start, so a Workstation gets the newest release first; run it again to update an older SRRVRR shortcut.

## Processes table

Each row adds up every process matching that program, including helpers (for Plex: Plex
Transcoder and friends). Numbers are calculated the way Task Manager does: CPU is a share of all
cores, memory is private working set as a share of total RAM, and GPU is the busiest engine on
the chosen GPU. Per-process network comes from Windows' kernel network events (the same source
Resource Monitor uses) and needs the monitor to run as administrator; otherwise it shows "n/a".

The built-in rows are Valheim (`valheim_server.exe`) and Plex (`Plex Media Server.exe`); hide
either with the `Processes` setting.

Under each running process, a quiet detail line says what it's doing:

- **Plex:** active streams and how many are transcoding (re-encoding on the fly, which is what
  loads the GPU) versus direct play, e.g. "2 streams · 1 transcoding". Hover for who is watching
  what, on which device, and how it's played. Read every 10 seconds from Plex's local API (`/status/sessions`). The Plex token is read
  from Plex's own settings in the registry of the account Plex runs under; it is never stored in
  the config, printed, or sent to the page. If Plex isn't running yet (for example, it starts
  after SRRVRR at boot), SRRVRR looks again every minute until it finds the token.
- **Valheim:** players online, how fast the server answers its status query, and its CPU use in
  whole cores, e.g. "3 players · responding in 4 ms · using 0.9 cores". Hover for player names and
  how long each has been on. Read every 10 seconds with Valve's A2S server query (UDP, on
  `ValheimPort` + 1). Valheim answers that query from its main game loop, so a reply over 250 ms
  turns amber; and since its simulation is mostly one main thread, cores near 1.0 while players
  report lag point at that thread. Per-player ping is not part of the query. The server must run
  with `-public 1`: servers started with `-public 0` or in crossplay mode don't answer the query,
  which shows quietly as "status query off"; a server that stops
  answering after it had been shows in amber.

## Alerts

When something happens on the server, a banner slides down from the top of the page. It closes
by itself after 60 seconds on screen (alerts that arrive while the tab is in the background wait
until you come back), or click × to close it. The last line of each banner is the time it
happened, e.g. "7:42 PM". Times everywhere on the page (banners, the Flagged list, Maintenance)
use one 12-hour format in the browser's own time zone.

- **Valheim:** a player joined or left, e.g. "Ivar joined Valheim · 2 players online". Names
  appear when the server reports them; otherwise "A player joined". Checked every 10 seconds,
  with the player count.

Plex streams don't raise alerts (short episodes made them constant). The Plex row in Processes
still shows the stream count, and its hover lists who's watching what, on which device, and how.

There are banners too when Valheim or Plex goes offline or comes back, when one stops answering
its status query, when a drive's health changes or the data drive goes missing, when SRRVRR falls
back to its own folder or finds the data folder shared, and when it can't save the graph history.

A Workstation also raises **Video memory full: spilling into RAM** (a warning, with a banner) when the spill
described under [What it shows](#what-it-shows) starts, and logs **Video memory no longer spilling** when it ends.

**Sound:** click **Sound off** in the header to turn on a soft ding with each alert (you hear a
sample). Browsers only play sound after you've clicked or tapped the page, so after a reload the
button says "Sound on: tap to allow" until you click or tap anywhere on the page. The choice is remembered in each
browser.

Alerts are decided on the server, so they're caught with no page open, every open page shows the
same ones, and what happened before a page opened never pops up. Browsers check less often in
background tabs, so an alert there can be up to a minute late; if more than 50 arrive while a tab
sleeps, it says so once instead of showing them all.

**Maintenance:** tick **Maintenance** in the header before working on the server. For the next
`MaintenanceHours` (2 by default) no page shows banners or dings; the header says "Maintenance until
3:30 PM" in each browser's own time, in every browser at once, and it survives a restart. Events are
still logged, marked as during maintenance. Untick it to end it early. Any device that can open the
page can tick it; each change is logged with its address, and one address can change it at most once
every 10 seconds and 60 times a day.

**Flagged:** the Flagged card lists the logged events of the last 31 days (or `LogRetentionDays`, if
fewer), newest first.

## Administrator vs. not

- **As administrator:** the page is reachable from other devices on your network, the firewall
  rule is managed, and per-process network and CPU/memory temperatures work.
- **Not as administrator:** it still runs, but only `http://localhost:<port>` on that machine
  works, per-process network shows "n/a", and the CPU and memory temperatures show "Temp n/a".

## Running SRRVRR at boot

For anyone who starts SRRVRR from a boot launcher or a scheduled task, this is what SRRVRR promises.

**How to start it.** The entry script is always `SRRVRR.ps1`, in the folder you installed it to; it loads
`modules` and `web` from that same folder only. Start it as administrator with
`powershell -NoProfile -ExecutionPolicy Bypass -File "<folder>\SRRVRR.ps1"`, which is what
`Start SRRVRR.bat` does. Files from a downloaded zip carry Windows' downloaded mark; they still load
because of `-ExecutionPolicy Bypass`, so don't start it any other way.

**Check every file before it loads.** If your launcher checks SRRVRR's files against a list of hashes
before starting it, the list must cover `SRRVRR.ps1` and every file under `modules\` and `web\`, plus the
temperature sensor library's `.dll` files under `lib\` if you installed it. Install the launcher release
that knows a new SRRVRR version's files before you install that version, or the check will refuse it
(or, worse, let unchecked files load).

**Exit codes.** What a launcher should do when SRRVRR exits:

| Exit code | Meaning | Start it again? |
|---|---|---|
| `0` | A clean stop (requested, or Ctrl+C) | No |
| `2` | A settings error (the log says which) | No: it would fail again the same way |
| `3` | Refused to start: the data folder is shared or on a network drive, its permissions can't be set, another copy is using it, or the port is already in use by another program | No |
| Anything else | A crash | Yes, up to 3 times in 10 minutes; then stop trying and log it |

**Stopping it.** Run `SRRVRR.ps1 -Stop` (what `Stop SRRVRR.bat` does) from SRRVRR's own folder. It stops
only the copy in that folder: it signals it, and SRRVRR saves its history and Maintenance and exits with
code 0. If it hasn't exited after 10 seconds, the stopper ends it, which leaves a crash-looking exit code.
So before signalling, the stopper writes `state\stop-requested` in SRRVRR's own folder: a launcher should
treat any exit within 60 seconds of that file's time as a requested stop, not restart it, and delete the
file. Closing SRRVRR's console window is a hard stop with no saving.

**Where its data goes.** `state` and `logs` go under `DataPath` (see
[Data folder and logs](#data-folder-and-logs)); `state\stop-requested` always stays in SRRVRR's own
folder, where a launcher can find it. Updating means replacing the code only (see [Settings](#settings)).

## Running on a workstation

A second SRRVRR can run on a PC, such as a gaming or AI PC, next to the one on your server. Set
`Role = 'Workstation'` and that copy changes what it runs and shows:

- **Off:** the Processes table and per-program network tracking, which are about the services a server runs.
  `Processes` and `ValheimPort` are still checked but ignored, and the console says so.
- **Unchanged:** the CPU, Memory, GPU and Network tiles, Storage, alerts, Maintenance, the event log and the
  graph history.
- **New:** the header and the browser tab show the PC's name (`DisplayName`, or the computer's name), so you can
  tell the two pages apart. A **Video memory** tile and the GPU's power, clock and fan are shown too (see
  [What it shows](#what-it-shows)), and an **AI server** card when `ComfyUi` is set (see [The AI server card](#the-ai-server-card)).
- **Memory detail:** under the Memory tile, how much memory Windows has promised to programs (committed) against
  its limit, and how fast Windows is reading pages back in from the paging file. It turns amber at 90% committed.
- **Top programs:** a card listing up to 8 programs: the 5 using the most video memory and the 5 using the most RAM
  (some are in both lists). Each shows its video memory on the graphics card the GPU tile uses, its RAM
  (the working set that belongs to it alone, as Task Manager counts it) and its CPU (percent of the whole PC).
  Several processes of one program are one row, with their number in brackets. CPU shows a dash for a program that
  only just started. Programs can share video memory, so the rows may add up to more than the card holds.
- **The WSL VM:** `vmmemWSL` is the memory Windows gives to WSL 2. SRRVRR shows it as "WSL VM" in the list, and
  reads its cap from `memory=` under `[wsl2]` in `%USERPROFILE%\.wslconfig` (re-read every minute), or half of RAM
  when that isn't set. The console prints the cap at startup. It is the last row of the AI server card while that card
  shows, and on the Memory tile's detail line hover while the card is hidden (no `ComfyUi` entry, or every entry Off).

A copy with no `Role` is a Server and behaves exactly as before.

**Install and run it.**

1. Copy the release files into a folder of your own, for example `C:\Apps\SRRVRR`, as in [Quick start](#quick-start).
2. Copy `SRRVRR.config.example.psd1` to `SRRVRR.config.psd1` in that folder and edit the copy:

   ```powershell
   @{
       Role        = 'Workstation'
       DisplayName = 'My PC'        # optional; the computer's name is used when this is empty
       ComfyUi     = @(@{ Name = 'Main'; Port = 8188 })   # optional; the AI server card, see below
   }
   ```

3. Start it with `Start SRRVRR.bat`. When Windows asks about administrator rights, answer **No**: nothing a
   workstation shows needs them. Without administrator the page opens only on that PC, at
   `http://localhost:<port>` (a different `Port` from the server's if the two share a network name), and the CPU
   and memory temperatures show "Temp n/a". No firewall rule is created.
4. Update it as on the server (see [Settings](#settings)). Stop it with `Stop SRRVRR.bat`.

### The AI server card

If you run [ComfyUI](https://github.com/comfyanonymous/ComfyUI) on the same PC (for example inside WSL), list it in
`ComfyUi` and a Workstation shows an **AI server** card: one row per entry, with its state, and a row for the WSL
virtual machine's memory against its cap.

**When the card shows (v1.4.0).** It is hidden while every entry is Off, and when `ComfyUi` has no entry. It shows while
at least one entry is Starting, Idle, Working, Not answering or Unknown reply (and then every entry has its row, Off
ones included). While it is hidden, the WSL VM line moves to the hover of the Memory tile's detail line, so ComfyUI
being switched off no longer leaves a card of "Off" on the page.

| State | Means |
|---|---|
| Off | A row of a visible card (another entry is not Off). No answer, and no WSL virtual machine running. A ComfyUI on Windows itself that stops shows Off after 3 missed checks. |
| Starting | No answer yet since the virtual machine started. |
| Idle | Answers, nothing queued. Shows how much video memory it holds. |
| Working | Something is queued: "2 queued, for 6 min", and what it holds. |
| Not answering | It answered before, then missed 3 checks in a row (15 seconds), while the WSL virtual machine is up. |
| Unknown reply | It answers, but not with what SRRVRR expects (a ComfyUI update may have changed it). |

A finished batch shows as "last done 7:42 PM, 14 min" (kept in memory only; a restart forgets it). Two alerts: **AI job
finished** (a banner, once per batch of at least 60 seconds of work) and **AI server stopped answering during a job**
(amber, logged). Stopping the AI server on purpose during a job raises the second one if the virtual machine stays up
for 15 seconds afterwards; that is accepted.

**What SRRVRR reads, and nothing else.** Every 5 seconds, for each entry, exactly two requests, both `GET`, both to
`127.0.0.1` only (the setting holds a port, never a host):

- `/system_stats`: SRRVRR keeps the ComfyUI version and, for the first graphics card, its total and free video memory
  and how much PyTorch holds. Everything else in the reply (command line, paths, library versions) is thrown away
  where it is read.
- `/prompt`: SRRVRR keeps only the number of queued jobs.

Each request waits at most 2 seconds, replies over 256 KB are refused, no proxy is used and redirects are not followed.
SRRVRR never asks for the queue contents, the history, images or previews, never connects to ComfyUI's websocket, never
sends anything else to it, never passes a request from the page on to it, and never runs `wsl.exe` (which would start
the virtual machine and its memory). Prompts, model names and file names never reach SRRVRR, its page, its logs or its
history. It cannot start, stop or change the AI server.

A refused connection (the AI server off) takes Windows about 2 seconds to give up. So each pass first asks Windows which
ports anything is listening on (127.0.0.1, any IPv4 address or any IPv6 address; one look per pass), and an entry whose port is not listed
gets one short connect to 127.0.0.1 (300 ms, nothing sent), because a server inside WSL2 with mirrored networking may not appear
in that list. If that connect fails the entry counts as not answering without any request being made. This runs in the 5-second background check, never in the
one-second loop.

One case to know: a ComfyUI that runs on Windows itself, with no WSL virtual machine, has no virtual machine going away to
show Off at once. After it has answered, and then stops, it shows Off after 3 missed checks (15 seconds). If it stopped
during a job, that still raises **AI server stopped answering during a job**. An entry in the Unknown reply state is logged
once (its name only) when it enters that state.

### Games

A Workstation shows a **Game** card while Steam has a game running, and nothing while it has not (the page looks as it
does without the card). It needs no setting and no administrator rights.

**What it shows.** One row for each running game (normally one): the game's Steam icon, its name, how long it has
been running ("playing 1 h 12 min"), and:

- **FPS, 1% low, the time a frame takes and the resolution**, such as "82 FPS, 1% low 68, 12.1 ms a frame, 3440 x 1440".
  These come from RivaTuner (below). Without it the line says "FPS: RivaTuner isn't running" in gray, and "FPS: waiting
  for RivaTuner" while RivaTuner runs but has no frames for this game yet.
- **What the game uses:** CPU as a share of the whole PC with the cores it uses in brackets (1.0 is one core flat out),
  RAM, GPU and video memory, worked out for the game's own processes the way the Top programs card does it.
- **A badge, "Held back by"**, when something is limiting the game (see below).

When a game closes, its row stays for 1 minute 15 seconds so its graphs can be read as they wind down: the name line
says how long it ran ("stopped after 1 h 12 min"), the FPS line says "Stopped" with the last 60 seconds' high and low,
the numbers read 0 and each graph adds a 0 every second. Then the row goes (and the card, if no other game runs). The
same game started again in that time replaces it at once.
- **On hover:** the game's processes (name and count), the graphics API RivaTuner reports for it, and its Steam app number.

**The 60-second graphs.** Under the game's name, a tile for each of CPU, RAM, GPU and video memory shows its label, its
value in bold and a graph of its last 60 seconds. SRRVRR keeps the readings, so a page refresh keeps the graphs. CPU, RAM
and video memory step every 5 seconds (that is how often they are worked out), while GPU moves every second. A graph
starts again when the game restarts or SRRVRR restarts, and fills from the right while it is new. Each graph follows its
own data, with a minimum range (10 points for CPU and GPU, 0.5 GB for RAM and video memory) so a steady number is a
steady line; CPU and GPU stay within 0 to 100%. Hover a tile for a box with the reading under the pointer, how long
ago it was and the low and high of the last 60 s, such as "GPU 48% 24 s ago / Last 60 s: low 36%, high 53%".

FPS has no graph. The FPS line under the tiles gives the current reading, then the high and low of the last 60 seconds:
"135 FPS (60 s high 137, low 88) · 1% low 55 · 7.4 ms a frame". While RivaTuner is off or waiting, its message keeps
the high and low while the last minute has readings.

**How a game is found.** Every 5 seconds SRRVRR reads Steam's own "running" mark in your Windows registry
(`HKCU\Software\Valve\Steam`, each app's `Running` value), finds the game's folder from Steam's library files
(`libraryfolders.vdf` and the app's `appmanifest`), and counts every process that runs from that folder (so a launcher
and the game are one game). A game starts when Steam marks it running and one of its processes is found, and it ends when
either stops, so the card can lag a game by up to 5 seconds. The time played counts from the earliest start of the
game's processes, so it survives a restart of SRRVRR. SRRVRR only reads: it changes nothing in Steam or in any game.

**Limits.**

- A game not started by Steam is not seen.
- A Steam tool or server started from Steam's library (Wallpaper Engine started from the library, the Valheim dedicated
  server, a VR dashboard) shows as a game. A game that has to be ignored is not supported yet.
- For a VR game, RivaTuner measures the desktop mirror, not the headset.

**FPS needs RivaTuner Statistics Server (RTSS).** Install it yourself and set it to **Start with Windows**. SRRVRR reads
its shared memory (`RTSSSharedMemoryV2`) read-only, and never writes to it or changes any RivaTuner setting. The 1% low is
worked out by SRRVRR from RivaTuner's list of recent frame times over the last 60 seconds, and shows once 10 seconds of
frames are in. If RivaTuner is started later, or restarted, the FPS comes back by itself.

**FPS can take up to about 16 seconds to appear** after a game starts (and after RivaTuner restarts). RivaTuner keeps
256 slots, one for each program it draws on, and SRRVRR does not know which is the game's. It scans 16 slots a second
until it finds the slot whose process is one of the game's, so the line says "FPS: waiting for RivaTuner" meanwhile
(8 seconds on average). Once found, that slot is read first on every pass.

**The badge.** One badge, the first of these that holds, judged every 5 seconds over the last 5 seconds. It shows after it
holds for two passes in a row (10 seconds) and clears after two passes without it, so it does not flicker:

1. **Video memory:** video memory is spilling into RAM (the same rule as the Video memory tile).
2. **GPU throttled:** the card is slowed by heat or a hardware slowdown.
3. **GPU:** the GPU is at 95% or more, or at its power limit. A card at its power limit is the card being the limit,
   which is normal, so this is "GPU", not "GPU throttled".
4. **CPU:** the game's busiest thread uses 90% or more of one core while the GPU is under 90%. It is the busiest thread, not
   the busiest core, because Windows moves a busy thread between cores.

No badge means none of these holds, which includes a game held at a frame cap or V-Sync.

**The icon** is Steam's own 32 x 32 icon for the game, read from Steam's picture cache on this PC
(`<Steam>\appcache\librarycache\<app number>\`) and served by SRRVRR at `/game-art?app=<app number>`, only for an app
SRRVRR has seen running since it started. Nothing is downloaded from the internet and no art is part of SRRVRR; the art
belongs to each game's publisher. When there is no icon, the card shows a plain gamepad
([Lucide](https://lucide.dev), ISC license).

**Alerts and history.** `game-start` and `game-stop` are logged as information events (so the graphs mark them) and carry
no game name; `game-ai-vram` is an amber banner when the
AI server holds 1 GB or more of video memory for 10 seconds while a game runs, once for each game. None of the three
goes to Discord. Game names and Steam app numbers appear only on the live page: never in history, the log, the Flagged
list or Discord.

**Where it sits in your layout.** The Game card is the first wide card, after Network. If you have already arranged the
page ([Arranging the page](#arranging-the-page)), it goes straight after Network in your layout too, or after the nearest tile before it that your layout has (from
v1.5.1; before that it was added at the end); use Edit layout to move or hide it.

**In `/stats` (Workstation only):** `games` is an array, empty when no game runs. Each game is

| Field | Meaning |
|---|---|
| `appId`, `name`, `startedTs` | Steam's app number and name for the game; when it started, in milliseconds since 1970 |
| `cpu`, `cores` | CPU as a percent of the whole PC, and cores used (one decimal) |
| `mem`, `vram` | RAM (private working set) and video memory, in bytes |
| `gpu` | GPU percent (one decimal) |
| `seenTs` | When this row was last published by the one-second loop, in milliseconds since 1970 (used for the length of a game in the `game-stop` event, in minutes) |
| `fpsState` | `ok`, `off` (RivaTuner is not running) or `waiting` (no frames for this game yet) |
| `fps`, `low1`, `frameMs`, `resX`, `resY`, `api` | The FPS (one decimal), the 1% low (one decimal), the frame time in ms (two decimals), the resolution and the graphics API; `null` unless `fpsState` is `ok` |
| `trend` | The last 60 seconds of five numbers, oldest first, as `{ fps, cpu, gpu, mem, vram }`: five arrays of the same length (1 to 60) whose last entry is this second's reading. An entry is a number or `null` (no reading); `fps` is `null` unless `fpsState` is `ok`. `fps`, `cpu` and `gpu` have one decimal; `mem` and `vram` are whole bytes. Missing from a host older than v1.5.0 |
| `heldBack` | `''`, `vram`, `throttled`, `gpu` or `cpu` |
| `procs` | The game's processes: `{ name, count }` |

The route `GET /game-art?app=<n>` returns the game's icon as `image/jpeg` (cached by the browser for a day) or a 404. A
Server's `/stats` is unchanged.

Also on a Workstation, `gamesOk` is `true` when the games were read, so an empty `games` means that no game runs. It is
`false` until the first game reading after start, after a reading that failed, and while Steam marks a game as running
that SRRVRR can't see yet (still launching, or its folder can't be found): a game may be running then.

## SRRVRR Control

`SRRVRR Control.ps1` (the **SRRVRR Control** shortcut from `Create-Shortcuts.ps1`) is a small window that starts,
restarts and stops the SRRVRR in its own folder, so you don't have to find the right batch file. The **SRRVRR** shortcut
opens the same window and presses Start at once (`-Start`). It asks for
administrator once when it opens (SRRVRR runs as administrator, and only an administrator can stop it); say No and it
closes. For tests, `-NoElevate` skips that.

- **Status line:** "Running v1.6.0 (Workstation) on port 8099", "Stopped (v1.6.0 installed)", or "Another SRRVRR copy
  answers on port 8099" (something answers there that is not this folder's SRRVRR). The status refreshes every 3 seconds.
- **Version line:** under the status, whether the installed version is the newest release on GitHub: "v1.6.0 is the
  newest release", "v1.6.1 is out (installed v1.6.0)", or "Couldn't check GitHub for a newer release". It is checked when
  the window opens, after Start or Restart, and every 30 minutes, on both roles. A folder with no release version (a
  checkout or a test copy) shows no line.
- **Start:** says so and does nothing when this folder's copy is already running, and refuses to start a second copy
  when another one already answers on the port. On a **Workstation** it then looks at GitHub's newest release; when
  that is newer than the folder's `VERSION` it downloads the release's source zip, checks it holds `SRRVRR.ps1` and a
  `VERSION` equal to the tag, and installs it. A failed check or download is logged and Start goes on with the version
  you have. Then it runs `Start SRRVRR.bat` (SRRVRR's own window opens) and waits up to 2 minutes for it to answer.
  The **Server** role never checks for or installs a release here: server-autostart owns that version.
- **Updates by itself (Workstation):** while the window is open and this folder's copy is running, a newer release is
  installed without a click: Control restarts SRRVRR and installs it by itself, but only when no game is running. It
  waits until it is sure: the copy has answered for at least 2 minutes, and the last 3 status reads (about 9 seconds)
  all showed no game with `/stats` `gamesOk` true. Anything else counts as "a game may be running" (including a copy too
  old to report `gamesOk`: press Restart for that one). After the download it looks once more, and if a game has started
  meanwhile it doesn't stop SRRVRR and tries again later. A game stays on the Game card for 75 seconds after it stops.
  With a game running the version line reads "v1.6.1 is out: it installs when your game has closed". A stopped copy is
  never started this way. With the window closed nothing is installed until the next Start or Restart. Control itself
  changes only when you close it and open it again.
- **When an update by itself doesn't go through:** the release is downloaded and checked before SRRVRR is stopped, so a
  failed check or download does not stop it. If the release does not end up installed and started, the version line
  reads "v1.6.1 couldn't be installed automatically: press Restart to try again", and that release is not tried by
  itself again while the window stays open. A newer release is tried once. Start and Restart can always try. After a
  Start or Restart that did not install the newest release, the window waits for its next 30-minute check before trying
  by itself.
- **Install:** every file of the release is copied over the folder except `SRRVRR.config.psd1`,
  `SystemMonitor.config.psd1`, `state\`, `logs\`, `lib\` and `backup\`, which are never written. Files it replaces are
  first copied to `backup\<old version>-<date and time>\` (the 3 newest backups are kept), and every copied file's
  SHA-256 hash must equal the release's; a mismatch or a file that can't be written stops the install and the log names
  the file and the backup. Control then puts the replaced files back from that backup (checked by SHA-256), logs it, and
  starts SRRVRR with the version you had. Files that only your folder has are left alone (also any new file the failed
  install had already added).
- **Stop:** runs `SRRVRR.ps1 -Stop` (SRRVRR saves and closes, and is ended after 10 seconds if it doesn't), shows its
  output, and waits up to 30 seconds for the process to go.
- **Restart:** on a Workstation, first downloads and checks a newer release (SRRVRR keeps running meanwhile), then Stop,
  install and Start. If the release can't be had, the log says why and SRRVRR restarts with the version you have.

The window never freezes (the work runs in the background), shows each step with its time, and closing it does not
stop SRRVRR. It controls only the copy in its own folder and never touches the settings file, the history or the logs.

## Recovery

If a PC is lost, getting SRRVRR back is a download and a few clicks:

1. Download the newest release zip from the GitHub releases page and unzip it to the folder you want.
2. Put your backed-up `SRRVRR.config.psd1` in that folder. The settings file is private and is never in the
   repository, so **keep a copy of it somewhere safe**; without it SRRVRR starts with the defaults (the Server role).
3. Run `Create-Shortcuts.ps1` in that folder (see [Icons and adding SRRVRR to a phone](#icons-and-adding-srrvrr-to-a-phone)).
4. Open **SRRVRR Control** and press **Start** (or use the **SRRVRR** shortcut, which does both).

If an update failed and the log says the folder may be half updated, copy the files from the newest folder under
`backup\` over the SRRVRR folder, or start again from step 1.

Browser bookmarks: Firefox private windows never store page icons, whatever SRRVRR sends. After an update, open each
SRRVRR bookmark once in a normal (not private) window; the bookmark then keeps the SRRVRR mark, in private windows too.

## Troubleshooting

- **Another PC gets "Bad Request - Invalid Hostname" (HTTP 400):** SRRVRR is running without
  administrator (its window says "Loading without Admin Privs..."), so Windows only lets it
  answer on that machine. Close it and start it again, clicking **Yes** on the prompt.
- **Page won't load from another PC:** make sure it was started as administrator, and check the
  firewall rule: `Get-NetFirewallRule -DisplayName 'SRRVRR'`.
- **"The process cannot access the file because it is being used by another process":**
  something else is using the port. Pick another `Port`.
- **GPU tile says "... not found, showing ...":** `PreferredGpu` doesn't exactly match any card's
  name. The startup message lists the names Windows reports; copy one into the config.
- **GPU shows N/A:** the machine has no GPU performance counters (e.g. no GPU or a basic display driver).
- **CPU or memory shows "Temp n/a":** hover it for the reason. "Not set up" or "the PawnIO driver
  is missing": run `Install Temperature Sensors.bat`. "Needs administrator": start SRRVRR as
  administrator. A gray "No sensor" on the Memory tile means the sticks have no
  temperature sensor (most DDR4); nothing is wrong.
- **Script won't run (execution policy):** use the `.bat` launcher, or run
  `powershell -ExecutionPolicy Bypass -File .\SRRVRR.ps1`.

## How it works

A background loop reads Windows performance counters once per second
(`Processor Information`, `Memory`, `Network Interface`, `GPU Engine`, `GPU Adapter Memory`,
`Process`) and keeps the latest values in memory. A small built-in web server (`HttpListener`)
serves the dashboard page at `/` and the latest readings as JSON at `/stats`, which the page polls.
`/stats` also reports `tickMs`, the time each reading takes, so SRRVRR's own cost stays visible, and `version`,
which the page shows in its header. The version is the one line in the `VERSION` file in SRRVRR's folder, read
once at startup (`dev` when there is no file, `unknown` with a note in the startup log when the file isn't one
line of 1 to 64 printable ASCII characters). A release carries `VERSION` holding its tag (such as `v0.8.0`): the file in the repository holds a placeholder that
`git archive` (so GitHub's release zip) replaces with the tag, and a checkout, which still has the placeholder, shows `dev`;
anything else shows in amber on the page.
`/stats?since=<id>` adds the events after that id (at most 50), `/events?days=n` returns the logged
events of the last n days, newest first, and `POST /maintenance` (with an `X-SRRVRR: 1` header, a JSON
body and this page's own origin) turns Maintenance on or off.

`/history` returns the graph history. With no query it is the last 15 minutes, as before: `version` 1, one reading a
second (`stepMs` 1000), 900 values for each line. `/history?range=1h`, `6h` or `24h`, or
`/history?from=<ms>&to=<ms>` (milliseconds since 1970, UTC), returns `version` 2 from the 24-hour history: at most 900
points for each line, and each point is the peak of its bucket, so a short spike isn't averaged away. `bucketMs` is the
bucket's length, the smallest multiple of 10,000 ms that fits the range, on a grid counted from 1970. A bucket with no
reading is `null`. `loading` is `true` while the files from before the start are still being read, so a page can say
that the older part is still coming. `range` can't be combined with `from` or `to`. A bad `range`, `from` or
`to` value is a 400; other keys are ignored.

### 24-hour history

SRRVRR keeps the last 24 hours of its graph lines. Every 10 seconds, on whole 10-second marks, it stores one sample per
line holding the highest reading in that window, so a spike is kept. The samples are saved as hourly files in
`state\history24\`; files that ended more than 25 hours ago are deleted, and the folder stays under 10 MB (a file over
2 MB is never read). The files hold numbers only, never a name, a title or an address. After a restart the files are
read again (without delaying the start), so the history survives it; the time SRRVRR was stopped is a gap, not zeros.
A version older than 0.11.0 ignores the folder.

The buttons beside the header (Live, 15m, 1h, 6h, 24h) choose how much the graphs show, and the choice is remembered in
that browser. Live is the last minute and 15m the last 15 minutes, as before; 1h, 6h and 24h come from the history
above, and the newest point keeps growing with the live readings. On 1h, 6h and 24h, drag across any graph to zoom to
that part (a drag under 5 px does nothing, and the smallest window is a minute); a Back button then returns to the
range, and so does any range button. Moving the mouse over a graph shows a line under the header with the time and
the values at that moment for every graph (`n/a` where a reading is missing); it works in Live and 15m too.

A summary line above the graphs says what happened in the range that is showing. It starts with the range ("Live:",
"Last 15 min:", "Last 1 h:", "Last 6 h:", "Last 24 h:", or the two times of a zoom) and gives how many alerts, when
SRRVRR restarted ("restarted at 3:02 AM", or "restarted 2 times" when there were more), and the peaks of CPU, GPU
temperature, Plex streams and Valheim players with the time of each (for example "Last 24 h: 2 alerts · restarted at
3:02 AM · CPU peak 93% at 2:14 AM · GPU 71 °C at 2:15 AM"). Before the list of alerts has loaded it says "alerts
unknown" rather than "No alerts", and when the list was cut short by a flood of alerts it says "alerts: at least 1000 ·
restarts unknown". Every graph also shows the alerts in its range as small markers: amber for a
warning, red for a flag and gray for information (Maintenance on and off, a restart); hover a marker for its text
(markers a few pixels apart are one, and its text lists them all). The GPU graph gains a dashed temperature line and,
on a Workstation, a dotted power line (as a percentage of the card's power limit), named in a note under the GPU tile (on a Workstation, at the right of the power, clock and fan line).
When Plex or Valheim is watched, an Activity graph shows Plex streams, Plex transcodes and Valheim players as step
lines, with a key naming each.

The code is `SRRVRR.ps1` plus modules in `modules\` (the counter math, settings, and the web server's
request handling), always loaded from SRRVRR's own folder, never by name. The page is plain files in
`web\` (`index.html`, `app.js`, `style.css`, and the logos in `img\`), read from disk on every request, so
a change to the page shows with a browser refresh. The web server answers only requests addressed to
this machine's own names and addresses, serves only those page files, and answers anything else with
an error.
The GPU is picked through Windows' DirectX adapter list in the registry (the same names dxdiag
shows), which uses the same adapter IDs as the GPU counters and also gives the card's vendor ID
for the logo: NVIDIA (`10DE`), AMD (`1002`/`1022`) or Intel (`8086`); anything else gets a
plain GPU icon.

The processor's name and maker come from Windows (`Win32_Processor`), with the trademark marks and
clock speed left out. Each memory stick's maker, type and speed come from `Win32_PhysicalMemory`.
Windows reports the maker as a name ("G Skill Intl"), as a raw JEDEC ID code (e.g. `04CD`), or
not at all, so SRRVRR recognizes all three, falling back to the part number's prefix (e.g.
`F5-` for G.Skill). Both are read once at startup.

Logos and icons ship with SRRVRR (in `web\`), so the page needs no internet access: Valheim emblem
(valheimgame.com), Plex chevron (Plex Media Server), NVIDIA eye mark (nvidia.com), AMD arrow
(amd.com), Intel wordmark (Intel's 2020 logo), memory makers' logos (Samsung, Kingston and
Corsair from [Simple Icons](https://simpleicons.org), CC0; SK hynix, Micron and ADATA from
Wikimedia Commons, public domain; G.Skill from gskill.com), shown in one color to match the
theme, and CPU/RAM/network/GPU/bell/gamepad icons from
[Lucide](https://lucide.dev) (ISC license). The alert ding is generated by the browser (a fading
880 Hz tone through the Web Audio API), so there's no sound file either.

## Checks and tests

For anyone changing SRRVRR. `tools\Invoke-Checks.ps1` runs every check, the same way on your machine and
on GitHub: a parse of every script (and a compile of the C# inside it, as Windows PowerShell 5.1 does),
an ASCII check, a scan for private details, PSScriptAnalyzer, and the Pester tests in `tests\`. It needs
Pester 6.2.0 and PSScriptAnalyzer 1.25.0 for your account:

```powershell
Install-Module Pester -RequiredVersion 6.2.0 -Scope CurrentUser -Force -SkipPublisherCheck
Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser -Force
.\tools\Invoke-Checks.ps1          # add -Smoke to also start real test copies
```

To try a branch without touching a running SRRVRR, build a test copy in its own folder and start it there
(it listens on port 8199, and a test copy may use only ports 8190 to 8199): `.\tools\New-TestBuild.ps1 -Ref <branch> -Destination <folder>`. A test copy
writes its own `VERSION`, `test-<ref>+<first 7 of the commit>`, so its page shows that in amber. Then
`.\tools\Measure-SRRVRR.ps1 -Folder <folder>` measures its CPU, memory and response times against the
budgets in `tools\budgets.psd1`. None of `tests\`, `tools\` or `docs\` is part of a release.

## License

Copyright 2026 nscarritt. Licensed under the
[PolyForm Noncommercial License 1.0.0](LICENSE)
([official text](https://polyformproject.org/licenses/noncommercial/1.0.0)).

In short (the license text is what counts):

- **Noncommercial use only.** Personal use, hobby projects, research and use by charities,
  schools and public bodies are allowed. Commercial use is not.
- You may share it and changes you make, for noncommercial purposes, keeping the license and the
  `Required Notice` line with it.
- No warranty and no liability; see also the
  [Disclaimer and limitation of liability](#disclaimer-and-limitation-of-liability) above.

Versions 0.1.0 to 0.3.0 were released under the MIT License; copies obtained under those
releases keep their MIT terms. This license applies from the next version on.

Valheim, Plex, NVIDIA, AMD, Intel, Samsung, SK hynix, Micron, Kingston, Corsair, G.Skill and
ADATA logos are trademarks of their respective owners and are
used only to identify those products; they are not covered by this license. The CPU, memory,
network, GPU, storage, bell and gamepad icons are from [Lucide](https://lucide.dev) (ISC license).
`Install-TemperatureSensors.ps1` downloads LibreHardwareMonitor's library (MPL-2.0) and the
PawnIO driver from their own GitHub releases; neither is part of this repository.
