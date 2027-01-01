# SRRVRR settings
#
# Copy this file to SRRVRR.config.psd1 (in the same folder as SRRVRR.ps1) and
# edit the copy. SRRVRR.config.psd1 is not part of the code, so updating
# SRRVRR never overwrites your settings. Restart SRRVRR after changing anything.
@{
    # --- Web page -------------------------------------------------------------

    # Port the dashboard is served on: http://<this-machine>:<Port>
    # The monitor always listens on this machine's own addresses; the console
    # shows both its name and its network IP when it starts.
    Port = 8099

    # --- Windows Firewall -----------------------------------------------------

    # Other PCs can only open the page through the firewall, so on every start
    # the monitor sets up an inbound rule named "SRRVRR" for Port
    # (needs administrator). This chooses who that rule lets in. The page is
    # meant for local networks only (see AllowPublicAddresses below for the
    # one, at-your-own-risk exception).
    #   'LocalSubnet' devices on the same local network (default)
    #   'Allowlist'   only the addresses in FirewallAddresses
    #   'Blocklist'   the local network, except the addresses in FirewallAddresses
    FirewallScope = 'LocalSubnet'

    # Addresses for Allowlist / Blocklist: single IPs, ranges or subnets, e.g.
    #   FirewallAddresses = @('192.168.1.20', '192.168.1.100-192.168.1.120', '10.0.0.0/24')
    # Only private addresses are accepted: 192.168.x.x, 10.x.x.x, 172.16-31.x.x,
    # 169.254.x.x, 127.x.x.x, and IPv6 fe80::/10 and fc00::/7.
    FirewallAddresses = @()

    # !!! SECURITY RISK - AT YOUR OWN RISK !!!
    # $true lets an Allowlist also contain specific PUBLIC (internet) IPs,
    # one single address each (no ranges or subnets). Anyone using an allowed
    # IP can see this page, which has NO password and NO encryption, once your
    # router forwards Port to this machine. Read "Security warning: public IP
    # addresses" in the README before turning this on. The authors accept no
    # liability for any consequences of enabling it.
    AllowPublicAddresses = $false

    # --- GPU ------------------------------------------------------------------

    # The graphics card to show, by its exact name as Windows reports it: the
    # "Name" under Display in dxdiag, or Device Manager > Display adapters,
    # e.g. 'NVIDIA T600' or 'AMD Radeon RX 7800 XT'. The console shows the
    # card in use when it starts, and lists every GPU's name if this one isn't
    # found. Leave it '' (or if the name isn't found) to use the GPU with the most
    # video memory. The GPU tile shows that card maker's logo (NVIDIA, AMD or
    # Intel).
    PreferredGpu = ''

    # --- Processes table ------------------------------------------------------

    # Built-in rows under the graphs. Set one to $false to hide it.
    # The table disappears when every row is hidden.
    Processes = @{
        Valheim = $true
        Plex    = $true
    }

    # The Valheim server's game port (the one players connect to). The player
    # count comes from the server's status query on the next port up.
    ValheimPort = 2456

    # --- Data: saved history, Maintenance and the logs ------------------------

    # The folder that holds SRRVRR's state\ and logs\ folders. Leave it '' to use
    # SRRVRR's own folder, or give a full local path with a drive letter, e.g.
    # 'D:\SRRVRR', to keep them on another drive. SRRVRR creates state\ and logs\
    # inside it but never the folder itself. If the folder is missing or can't be
    # written, SRRVRR uses its own folder instead and shows a flag. It refuses to
    # start if the folder is shared on the network.
    DataPath = ''

    # How many days of logs to keep (7 to 366). Old files are removed once the event log arrives.
    LogRetentionDays = 31

    # How long the Maintenance checkbox stays on before it switches itself off,
    # in hours (0.25 up to MaintenanceMaxHours).
    MaintenanceHours = 2

    # The longest Maintenance can stay on, in hours (1 to 24).
    MaintenanceMaxHours = 8

    # --- Drive space ----------------------------------------------------------

    # The percent of a drive that is used when the Storage bar turns amber and
    # SRRVRR shows a "filling" banner (50 to 99, below DriveFullPercent).
    DriveWarnPercent = 85

    # The percent used when the bar turns red and SRRVRR flags the drive as almost
    # full (50 to 99).
    DriveFullPercent = 95

    # --- Role and name ----------------------------------------------------------

    # What this copy of SRRVRR is for:
    #   'Server'      a home server: the Processes table and per-program network (default)
    #   'Workstation' a PC: no Processes table or per-program network; video memory,
    #                 top programs and an AI server card instead
    # See "Running on a workstation" in the README.
    Role = 'Server'

    # The name shown in the page header and the browser tab. '' = SRRVRR on a
    # Server, or this computer's name on a Workstation. Otherwise 1 to 32 characters:
    # letters, digits, spaces, -, _ and .
    DisplayName = ''

    # --- AI server (Workstation only) -------------------------------------------

    # ComfyUI servers on this PC for the AI server card: up to 4 entries, each with a
    # Name (1 to 20 characters: letters, digits, spaces, -, _ and .) and a Port (1024 to
    # 65535; each different, and not SRRVRR's own Port). The host is always this PC
    # (127.0.0.1). A Server ignores this. Example:
    #   ComfyUi = @(@{ Name = 'Main'; Port = 8188 })
    ComfyUi = @()

    # --- Valheim Start and Stop buttons (Server only) ---------------------------

    # '' = no buttons. Otherwise a secret of 24 to 128 characters (letters, digits, - and _)
    # that the page asks for once per browser before it starts or stops Valheim. The page
    # runs Start-ServerApps.ps1 or Stop-ServerApps.ps1 with -App Valheim, so SRRVRR
    # must run as administrator or SYSTEM. SRRVRR and Plex are never touched.
    # Make one with:  -join ((48..57 + 65..90 + 97..122) | Get-Random -Count 32 | % { [char]$_ })
    ValheimControlToken = ''

    # --- Discord: who joins and leaves Valheim (Server only) --------------------

    # '' = off. Otherwise a Discord webhook address (channel settings > Integrations >
    # Webhooks > Copy Webhook URL). SRRVRR watches Valheim's console log
    # (<ServerAppsFolder>\Logs\Valheim-console.log) and posts the player's character
    # name, Steam ID and the time when someone joins or leaves. Treat the address as a
    # secret: anyone who has it can post to that channel. Valheim's log does not hold
    # Steam names, so the character name stands in; the Steam ID links to the profile.
    DiscordWebhookUrl = ''

    # $true = when a player leaves Valheim, the message says how their session went: BAD,
    # ROUGH or no problems seen, and why (lost connection, the server slow or down).
    # $false = the plain "left" message. Only used with DiscordWebhookUrl.
    PlayerReports = $true

    # '' = off. Otherwise a second webhook address for this machine's general notices:
    # warnings and flags (a service offline, a drive filling, SRRVRR started or stopped).
    # Anything about Valheim goes to DiscordWebhookUrl instead. Works on a server or a
    # workstation. Keep it in your own SRRVRR.config.psd1, which is never committed.
    DiscordNoticeWebhookUrl = ''

    # --- Remote access (a reverse proxy such as `tailscale serve` in front) ----

    # Full DNS names (up to 8) that a proxy puts in the Host header, with no port, e.g.
    # @('alexandria.tail1234.ts.net'). No http://, no port, no path. See "Remote access
    # with Tailscale" in the README. Empty = only this machine's own names and addresses.
    AllowedHostNames = @()

    # --- Side by side (the other machine on this page) ----

    # The other machine's address, like 'https://dev.tail1234.ts.net' or 'http://localhost:8192'
    # (no path, no trailing slash). Empty = the page shows only this machine.
    PeerUrl = ''
    # Origins (up to 8, like @('https://alexandria.tail1234.ts.net')) of pages allowed to read this
    # machine's /stats, /history and /events from a browser. Empty = no other page may.
    PeerOrigins = @()

    # The folder with Start-ServerApps.ps1 and Stop-ServerApps.ps1 (and the Logs folder).
    ServerAppsFolder = 'C:\ServerApps'
}
