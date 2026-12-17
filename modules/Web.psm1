# Request handling as plain functions. The listener loop in SRRVRR.ps1 turns each request into a hashtable
# (ConvertTo-SrrRequest), calls Invoke-SrrRoute, and writes the result back (Send-SrrResponse); nothing else here
# touches HttpListener objects.
#
# Context (a hashtable): State (the shared state), WebRoot (the web\ folder), Identity (@{ Names; Addresses } of this
# machine), BootTime ([DateTimeOffset]), Clock (scriptblock returning [DateTimeOffset]), LogError (scriptblock taking
# one message).

# The only files ever served, by URL path. File paths are never built from more of the URL than a checked name.
# Cache: 'no-store' for the page and its code (a cached app.js would mix versions after an update); 'max-age=86400' for
# the mark (bookmarks store the page icon only when it is cacheable, v1.6.0 D3).
$script:StaticTable = @{
    '/'          = @{ File = 'index.html'; ContentType = 'text/html; charset=utf-8'; Cache = 'no-store' }
    '/app.js'    = @{ File = 'app.js'; ContentType = 'application/javascript'; Cache = 'no-store' }
    '/style.css' = @{ File = 'style.css'; ContentType = 'text/css'; Cache = 'no-store' }
    '/favicon.ico' = @{ File = 'favicon.ico'; ContentType = 'image/x-icon'; Cache = 'max-age=86400' }
}
$script:ImageTypes = @{ svg = 'image/svg+xml'; png = 'image/png' }

function Get-StaticRoute([string]$UrlPath) {
    if ($script:StaticTable.ContainsKey($UrlPath)) { return $script:StaticTable[$UrlPath] }
    if ($UrlPath -cmatch '^/img/([a-z0-9-]+)\.(svg|png)$' -and $UrlPath.Length -le 128) {
        return @{ File = "img\$($matches[1]).$($matches[2])"; ContentType = $script:ImageTypes[$matches[2]]; Cache = 'max-age=86400' }
    }
    $null
}

# True when the name is one the owner listed in AllowedHostNames (case does not matter).
function Test-ProxyName([string]$Name, [hashtable]$Identity) {
    if (-not $Identity -or -not $Identity.ContainsKey('ProxyNames')) { return $false }
    foreach ($p in @($Identity['ProxyNames'])) { if ($p -and [string]::Equals($p, $Name, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    $false
}

# The Host header must name this machine (its names or addresses, or localhost) with the port SRRVRR listens on.
# That stops a website a LAN user visits from reaching SRRVRR through DNS rebinding.
function Test-HostAllowed {
    param([string]$HostHeader, [int]$Port, [hashtable]$Identity)
    if (-not $HostHeader) { return $false }
    if ($HostHeader -match '^\[(?<h>[^\]]+)\](:(?<p>\d+))?$' -or $HostHeader -match '^(?<h>[^:\[\]]+)(:(?<p>\d+))?$') {
        $name = $matches['h']
        $p = 0
        if ($matches['p']) { if (-not [int]::TryParse($matches['p'], [ref]$p)) { return $false } }
        elseif ($Port -eq 80) { $p = 80 }   # browsers leave out :80
    } else { return $false }
    # A name set in AllowedHostNames (a reverse proxy such as `tailscale serve` in front, on 443): no port, exactly that name.
    if (-not $matches['p'] -and (Test-ProxyName $name $Identity)) { return $true }
    if ($p -ne $Port -or $name.EndsWith('.')) { return $false }
    $name = ($name -replace '%.*$', '')   # IPv6 zone id
    $allowed = @('localhost', '127.0.0.1', '::1') + @($Identity.Names) + @($Identity.Addresses | ForEach-Object { $_ -replace '%.*$', '' })
    foreach ($a in $allowed) { if ($a -and [string]::Equals($a, $name, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    $false
}

# This machine's names and addresses, for the Host allowlist: the computer name, its .local (mDNS) name, its full
# DNS name and the name with the network's DNS suffix, any aliases, and every address of its network adapters.
function Get-HostIdentity {
    param([string[]]$ProxyNames = @())
    $names = New-Object System.Collections.Generic.List[string]
    $names.Add($env:COMPUTERNAME); $names.Add("$env:COMPUTERNAME.local")
    try { $entry = [Net.Dns]::GetHostEntry(''); $names.Add($entry.HostName); foreach ($a in $entry.Aliases) { $names.Add($a) } } catch { $null = $_ }
    try { $domain = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().DomainName; if ($domain) { $names.Add("$env:COMPUTERNAME.$domain") } } catch { $null = $_ }
    $addresses = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            foreach ($u in $nic.GetIPProperties().UnicastAddresses) { $addresses.Add(($u.Address.ToString() -replace '%.*$', '')) }
        }
    } catch { $null = $_ }
    @{ Names = @($names | Where-Object { $_ } | Select-Object -Unique); Addresses = @($addresses | Select-Object -Unique); ProxyNames = @($ProxyNames | Where-Object { $_ }) }
}

# The /stats document: a copy of the shared state, plus uptime.
function New-StatsSnapshot {
    param([hashtable]$State, [DateTimeOffset]$BootTime, [DateTimeOffset]$Now)
    $snapshot = @{}
    # Under the table's lock: the samplers write to it every second, and a write ends any walk of its keys.
    [Threading.Monitor]::Enter($State.SyncRoot)
    try { foreach ($k in @($State.Keys)) { $snapshot[$k] = $State[$k] } } finally { [Threading.Monitor]::Exit($State.SyncRoot) }
    $snapshot.uptime = [int]($Now - $BootTime).TotalSeconds
    $snapshot
}

# The events a page hasn't seen: those after the id Since, oldest first, at most Limit (the oldest Limit after it,
# Truncated). An id the store doesn't hold (older than the store, in the future, or not a number) gets the newest
# Limit. Returns @{ Events; Truncated }. Reads the published array once, so a drain can't change it underneath.
function Get-EventsSince {
    param([object]$Store, [long]$Since, [int]$Limit = 50, [switch]$Unknown)
    $all = $Store.Published
    $at = -1
    if (-not $Unknown) { for ($i = $all.Count - 1; $i -ge 0; $i--) { if ($all[$i].id -eq $Since) { $at = $i; break } } }
    if ($at -lt 0) {
        $skip = [Math]::Max(0, $all.Count - $Limit)
        return @{ Events = [object[]]@($all | Select-Object -Skip $skip); Truncated = $all.Count -gt $Limit }
    }
    $newer = $all.Count - $at - 1
    @{ Events = [object[]]@($all | Select-Object -Skip ($at + 1) -First $Limit); Truncated = $newer -gt $Limit }
}

# Adds the events, Maintenance and the log retention to the /stats document. A page's first request has no since
# and gets no events (no replay): it starts counting from lastEventId.
function Add-EventFields {
    param([hashtable]$Doc, [hashtable]$Query, [hashtable]$Context)
    $store = $Context['Events']
    if (-not $store) { return }
    $published = $store.Published
    $Doc.lastEventId = if ($published.Count) { $published[$published.Count - 1].id } else { $store.LastId }
    $Doc.events = @()
    if ($Query -and $Query.ContainsKey('since')) {
        $since = 0L
        $known = [long]::TryParse([string]$Query['since'], [ref]$since)
        $r = Get-EventsSince -Store $store -Since $since -Unknown:(-not $known)
        $Doc.events = $r.Events
        if ($r.Truncated) { $Doc.eventsTruncated = $true }
    }
    $m = $Context['Maintenance']
    $Doc.maintenance = @{ on = [bool]($m -and $m.IsOn()); untilMs = if ($m) { [long]$m.UntilMs } else { 0L } }
    if ($Context['LogRetentionDays']) { $Doc.logRetentionDays = [int]$Context['LogRetentionDays'] }
}

# /events?days=n: the logged events of the last n days, newest first, from memory (Context.ReadEvents). n must be a
# whole number from 1 to LogRetentionDays; anything else, including no n, is 400.
function Get-EventsResult {
    param([hashtable]$Query, [hashtable]$Context)
    $days = 0
    $text = if ($Query) { [string]$Query['days'] } else { '' }
    $max = [int]$Context['LogRetentionDays']
    if ($text -notmatch '^\d{1,4}$' -or -not [int]::TryParse($text, [ref]$days) -or $days -lt 1 -or $days -gt $max) {
        return New-Result 400 'text/plain; charset=utf-8' "days must be a whole number from 1 to $max"
    }
    $events = @(& $Context['ReadEvents'] $days | ForEach-Object { $_ })   # flat whether the list came back whole or unrolled
    New-Result 200 'application/json; charset=utf-8' (ConvertTo-Json -InputObject @{ events = $events } -Compress -Depth 6)
}

# /history: no range, from or to is today's 15-minute body; range=1h|6h|24h or from+to (whole ms) is the 24-hour store
# (modules\DayHistory.psm1), version 2. Anything else is 400 with a one-line reason, never 500.
function Get-HistoryResult {
    param([hashtable]$Query, [hashtable]$Context)
    $hasRange = $Query -and $Query.ContainsKey('range')
    $hasFrom = $Query -and $Query.ContainsKey('from')
    $hasTo = $Query -and $Query.ContainsKey('to')
    if (-not ($hasRange -or $hasFrom -or $hasTo)) {
        return New-Result 200 'application/json; charset=utf-8' ([SrrHistoryStore]::ToJson($Context.History.Copy()))
    }
    $day = $Context['Day']
    if (-not $day) { return New-Result 404 'text/plain; charset=utf-8' 'Not found' }
    $from = 0L; $to = 0L
    if ($hasRange) {
        if ($hasFrom -or $hasTo) { return New-Result 400 'text/plain; charset=utf-8' 'range can''t be used together with from or to' }
        $hours = switch -CaseSensitive ([string]$Query['range']) { '1h' { 1 } '6h' { 6 } '24h' { 24 } default { 0 } }
        if ($hours -eq 0) { return New-Result 400 'text/plain; charset=utf-8' 'range must be 1h, 6h or 24h' }
        $to = $day.NewestT + $day.StepMs
        $from = $to - [long]$hours * 3600000L
    } else {
        $ft = [string]$Query['from']; $tt = [string]$Query['to']
        if (-not ($hasFrom -and $hasTo) -or $ft -cnotmatch '^[0-9]{1,15}$' -or $tt -cnotmatch '^[0-9]{1,15}$' `
            -or -not [long]::TryParse($ft, [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$from) `
            -or -not [long]::TryParse($tt, [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$to) `
            -or $to -lt $from) {
            return New-Result 400 'text/plain; charset=utf-8' 'from and to must be whole numbers of milliseconds, with to not before from'
        }
    }
    New-Result 200 'application/json; charset=utf-8' ($day.RangeJson($from, $to, 900))
}
function Read-StaticFile([string]$Path) {
    , [IO.File]::ReadAllBytes($Path)   # the comma keeps the byte[] whole instead of unrolling it into the pipeline
}

function New-Result([int]$Status, [string]$ContentType, $Body, [hashtable]$Headers) {
    if ($null -eq $Headers) { $Headers = @{ 'X-Content-Type-Options' = 'nosniff'; 'Cache-Control' = 'no-store' } }
    @{ Status = $Status; ContentType = $ContentType; Body = $Body; Headers = $Headers }
}

# The web app manifest for "Add to Home Screen" and Android's Install. The name is the one the page shows, so a phone with
# a server, a workstation and a test copy shows three icons that can be told apart. short_name is at most 12 characters,
# cut at a word boundary. ConvertTo-Json does the escaping, so an odd name cannot break the document.
function New-WebManifest([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = 'SRRVRR' }
    $short = $Name
    if ($short.Length -gt 12) {
        $cut = $short.Substring(0, 12)
        $space = $cut.LastIndexOf(' ')
        $short = if ($space -ge 3) { $cut.Substring(0, $space) } else { $cut }
    }
    $doc = [ordered]@{
        name = $Name; short_name = $short; start_url = '/'; scope = '/'; display = 'standalone'
        background_color = '#121417'; theme_color = '#2f7de1'
        icons = @(
            [ordered]@{ src = '/img/srrvrr-192.png'; sizes = '192x192'; type = 'image/png'; purpose = 'any' },
            [ordered]@{ src = '/img/srrvrr-512.png'; sizes = '512x512'; type = 'image/png'; purpose = 'any' },
            [ordered]@{ src = '/img/srrvrr-512-maskable.png'; sizes = '512x512'; type = 'image/png'; purpose = 'maskable' }
        )
    }
    $doc | ConvertTo-Json -Compress -Depth 4
}

# CORS for the side by side page (#128): the two headers for GET /stats, /history and /events from an exactly listed
# origin; an empty hashtable for everything else. Scheme, port and the rest must match exactly; only the host's case is
# ignored. The Allow-Origin value is the request's Origin as sent, never *.
function Get-CorsHeaders {
    param([string]$Origin, [string]$Method, [string]$Path, [string[]]$PeerOrigins)
    if ($Method -cne 'GET' -or $Path -cnotin '/stats', '/history', '/events') { return @{} }
    if (-not $Origin -or $Origin -cnotmatch '^(?<s>https?)://(?<r>.+)$') { return @{} }
    $scheme = $matches['s']; $rest = $matches['r']
    foreach ($p in @($PeerOrigins)) {
        if ($p -and $p -cmatch '^(?<s>https?)://(?<r>.+)$' -and $matches['s'] -ceq $scheme -and [string]::Equals($matches['r'], $rest, [StringComparison]::OrdinalIgnoreCase)) {
            return @{ 'Access-Control-Allow-Origin' = $Origin; Vary = 'Origin' }
        }
    }
    @{}
}

# Merges CORS headers into a result's own headers (never replacing them).
function Add-CorsToResult([hashtable]$Result, [hashtable]$Cors) {
    foreach ($k in $Cors.Keys) { $Result.Headers[$k] = $Cors[$k] }
    $Result
}

# The game icon (#140): the top-level 40-hex .jpg in <SteamPath>\appcache\librarycache\<AppId>\ (Steam's 32 x 32 icon, in
# its newer layout with other art in hashed subfolders, and in its older flat one), as a full path, or $null. The folder
# comes from the Steam path and the number only, and the file name is one ListDir returned that matches the 40-hex rule
# exactly (the \z is the end of the name, so a trailing newline does not count). ListDir takes a folder and returns its names.
function Find-SteamIcon {
    param([string]$SteamPath, [long]$AppId, [scriptblock]$ListDir)
    if ([string]::IsNullOrWhiteSpace($SteamPath) -or $AppId -lt 1) { return $null }
    try {
        $dir = Join-Path (Join-Path $SteamPath 'appcache\librarycache') ([string]$AppId)
        $names = @(& $ListDir $dir | ForEach-Object { $_ } | Where-Object { $_ -is [string] -and $_ -cmatch '^[0-9a-f]{40}\.jpg\z' } | Sort-Object)
        if ($names.Count -eq 0) { return $null }
        Join-Path $dir $names[0]
    } catch { $null }
}

# GET /game-art?app=<n> (spec section 8): n is 1 to 10 digits and an app seen running since SRRVRR started; the file is
# the one Find-SteamIcon matches, at most 65,536 bytes and starting FF D8 FF (a JPEG). 200 image/jpeg for a day, anything else 404. No CORS header (an
# <img> needs none). Context.GameArt = @{ SteamPath; Seen; ListDir; ReadBytes }.
function Get-GameArtResult {
    param([hashtable]$Query, [hashtable]$Context)
    $notFound = { New-Result 404 'text/plain; charset=utf-8' 'Not found' }
    try {
        $art = $Context['GameArt']
        $app = if ($Query) { [string]$Query['app'] } else { '' }
        if (-not $art -or $app -cnotmatch '^[0-9]{1,10}\z' -or -not $art.Seen.ContainsKey($app)) { return (& $notFound) }
        $steam = [string](& $art.SteamPath)
        $file = Find-SteamIcon -SteamPath $steam -AppId ([long]$app) -ListDir $art.ListDir
        if (-not $file) { return (& $notFound) }
        $raw = & $art.ReadBytes $file
        if ($null -eq $raw) { return (& $notFound) }
        $bytes = [byte[]]@($raw)
        if ($bytes.Length -lt 3 -or $bytes.Length -gt 65536) { return (& $notFound) }
        # Only a real JPEG goes out: the first three bytes must be FF D8 FF.
        if ($bytes[0] -ne 0xFF -or $bytes[1] -ne 0xD8 -or $bytes[2] -ne 0xFF) { return (& $notFound) }
        New-Result 200 'image/jpeg' $bytes @{ 'X-Content-Type-Options' = 'nosniff'; 'Cache-Control' = 'max-age=86400' }
    } catch { & $notFound }
}

# Returns @{ Status; ContentType; Body ([string] or [byte[]]); Headers }.
function Invoke-SrrRoute {
    param(
        [string]$Method, [string]$Path, [hashtable]$Query, [hashtable]$Headers, [string]$Body,
        [string]$RemoteAddress, [int]$LocalPort, [hashtable]$Context
    )
    try {
        if (-not (Test-HostAllowed -HostHeader $Headers['Host'] -Port $LocalPort -Identity $Context.Identity)) {
            return New-Result 421 $null '' @{}
        }
        $cors = Get-CorsHeaders -Origin $Headers['Origin'] -Method $Method -Path $Path -PeerOrigins $Context['PeerOrigins']
        # The preflight for the three data routes: only from a listed origin asking for GET; any other OPTIONS is a 405 below.
        if ($Method -ceq 'OPTIONS' -and $Path -cin '/stats', '/history', '/events' -and $Headers['Access-Control-Request-Method'] -ceq 'GET') {
            $pre = Get-CorsHeaders -Origin $Headers['Origin'] -Method 'GET' -Path $Path -PeerOrigins $Context['PeerOrigins']
            if ($pre.Count) {
                $r = Add-CorsToResult (New-Result 204 $null '' $null) $pre
                $r.Headers['Access-Control-Allow-Methods'] = 'GET'
                $r.Headers['Access-Control-Max-Age'] = '600'
                return $r
            }
        }
        # Maintenance is the one thing that takes a POST, and it takes nothing else (Context.HandleMaintenance).
        if ($Path -eq '/maintenance') {
            if ($Method -ne 'POST') { return New-Result 405 'text/plain; charset=utf-8' 'Method not allowed' }
            if (-not $Context['HandleMaintenance']) { return New-Result 404 'text/plain; charset=utf-8' 'Not found' }
            $r = & $Context['HandleMaintenance'] $Headers $Body $RemoteAddress
            return New-Result $r.Status 'application/json; charset=utf-8' (ConvertTo-Json -InputObject $r.Body -Compress)
        }
        # The Valheim Start and Stop buttons: the other POST. Off (404) unless ValheimControlToken is set.
        if ($Path -eq '/valheim') {
            if ($Method -ne 'POST') { return New-Result 405 'text/plain; charset=utf-8' 'Method not allowed' }
            if (-not $Context['HandleValheim'] -or -not $Context['ValheimControl']) { return New-Result 404 'text/plain; charset=utf-8' 'Not found' }
            $r = & $Context['HandleValheim'] $Headers $Body $RemoteAddress
            return New-Result $r.Status 'application/json; charset=utf-8' (ConvertTo-Json -InputObject $r.Body -Compress)
        }
        if ($Method -ne 'GET') { return New-Result 405 'text/plain; charset=utf-8' 'Method not allowed' }
        if ($Path -eq '/manifest.webmanifest') {
            $mname = if ($Context.State -and $Context.State.ContainsKey('hostName')) { [string]$Context.State['hostName'] } else { 'SRRVRR' }
            return New-Result 200 'application/manifest+json; charset=utf-8' (New-WebManifest $mname) @{ 'X-Content-Type-Options' = 'nosniff'; 'Cache-Control' = 'max-age=86400' }
        }
        if ($Path -eq '/stats') {
            $doc = New-StatsSnapshot -State $Context.State -BootTime $Context.BootTime -Now (& $Context.Clock)
            Add-EventFields -Doc $doc -Query $Query -Context $Context
            if ($Context['ValheimControl']) { $doc.valheimControl = $true }
            if ($Context['PeerUrl']) { $doc.peerUrl = [string]$Context['PeerUrl'] }
            return Add-CorsToResult (New-Result 200 'application/json; charset=utf-8' ($doc | ConvertTo-Json -Compress -Depth 6)) $cors
        }
        if ($Path -eq '/events' -and $Context['ReadEvents']) { return Add-CorsToResult (Get-EventsResult -Query $Query -Context $Context) $cors }
        # 15 minutes of graph history: a copy taken under the store's lock, then written to JSON (modules\History.psm1).
        if ($Path -eq '/history' -and $Context.History) { return Add-CorsToResult (Get-HistoryResult -Query $Query -Context $Context) $cors }
        # The game icon (#140): only a Workstation's context has GameArt; on the Server this falls through to the 404 below.
        if ($Path -eq '/game-art' -and $Context['GameArt']) { return Get-GameArtResult -Query $Query -Context $Context }
        $route = Get-StaticRoute $Path
        if (-not $route) { return New-Result 404 'text/plain; charset=utf-8' 'Not found' }
        $file = Join-Path $Context.WebRoot $route.File
        # An /img/ name no file has (an old link, a probe: the name comes from the URL) is a plain 404. A fixed page file
        # that is missing (app.js, style.css) stays a 500 with an error-log line below: that is a broken install.
        if ($route.File.StartsWith('img\') -and -not (Test-Path -LiteralPath $file -PathType Leaf)) { return New-Result 404 'text/plain; charset=utf-8' 'Not found' }
        try { $bytes = Read-StaticFile $file }
        catch {
            Write-RouteError $Context "Couldn't read the page file web\$($route.File): $($_.Exception.Message)"
            return New-Result 500 'text/plain; charset=utf-8' "SRRVRR couldn't read web\$($route.File). See the error log."
        }
        New-Result 200 $route.ContentType $bytes @{ 'X-Content-Type-Options' = 'nosniff'; 'Cache-Control' = $route.Cache }
    } catch {
        Write-RouteError $Context "Error answering $Method ${Path}: $($_.Exception.Message)"
        New-Result 500 'text/plain; charset=utf-8' 'SRRVRR had an error answering this request. See the error log.'
    }
}

function Write-RouteError([hashtable]$Context, [string]$Message) {
    try { & $Context.LogError $Message } catch { $null = $_ }   # the log must never take the server down
}

# One request from start to finish: the listener loop in SRRVRR.ps1 and the tests' server both call this.
# Anything that still goes wrong drops just this connection.
function Invoke-SrrRequest($ListenerContext, [hashtable]$Context) {
    try {
        $request = ConvertTo-SrrRequest -ListenerContext $ListenerContext
        # POST /maintenance is the only request with a body. It's read only once the Host check has passed and the
        # X-SRRVRR header is there (the full guard runs after), and only within one short deadline: the listener has
        # one thread, so a body trickled in slowly must not hold up every other request.
        if ($request.Method -eq 'POST' -and ($request.Path -eq '/maintenance' -or $request.Path -eq '/valheim') -and
            (Test-HostAllowed -HostHeader $request.Headers['Host'] -Port $request.LocalPort -Identity $Context.Identity)) {
            if ($request.Headers['X-SRRVRR'] -cne '1') {
                Send-SrrResponse -ListenerContext $ListenerContext -Result (New-Result 403 'application/json; charset=utf-8' '{"error":"refused"}'); return
            }
            $read = Read-RequestBody -Request $ListenerContext.Request
            if ($read.Status -eq 408) { $ListenerContext.Response.Abort(); return }
            if (-not $read.Ok) { Send-SrrResponse -ListenerContext $ListenerContext -Result (New-Result $read.Status 'text/plain; charset=utf-8' $read.Error); return }
            $request.Body = $read.Body
        }
        Send-SrrResponse -ListenerContext $ListenerContext -Result (Invoke-SrrRoute @request -Context $Context)
    } catch {
        try { $ListenerContext.Response.Abort() } catch { $null = $_ }   # usually the browser went away mid-response
    }
}

# The parts of an HttpListener request the router needs, as plain values.
function ConvertTo-SrrRequest($ListenerContext) {
    $r = $ListenerContext.Request
    $headers = @{}
    foreach ($k in $r.Headers.AllKeys) { $headers[$k] = $r.Headers[$k] }
    $query = @{}
    foreach ($k in $r.QueryString.AllKeys) { if ($k) { $query[$k] = $r.QueryString[$k] } }
    # The body is never read here: the listener has one thread, and a slow or endless body would hold up every
    # other request. A route that needs a body (POST /maintenance, #50) reads it itself, after the Host check.
    @{
        Method = $r.HttpMethod; Path = $r.Url.AbsolutePath; Query = $query; Headers = $headers; Body = ''
        RemoteAddress = [string]$r.RemoteEndPoint.Address; LocalPort = $r.LocalEndPoint.Port
    }
}

# A request's body as text: at most MaxBytes, with a stated length, all of it within DeadlineMs. Returns @{ Ok; Body;
# Status; Error }: 411 with no length, 413 when too long, 408 when the deadline passed (the caller drops the
# connection).
function Read-RequestBody($Request, [int]$MaxBytes = 1024, [int]$DeadlineMs = 2000) {
    if (-not $Request.HasEntityBody) { return @{ Ok = $true; Body = '' } }
    $length = $Request.ContentLength64
    if ($length -lt 0) { return @{ Ok = $false; Status = 411; Error = 'A Content-Length is required' } }
    if ($length -gt $MaxBytes) { return @{ Ok = $false; Status = 413; Error = 'Request body too large' } }
    $buffer = New-Object byte[] $length
    $total = 0
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($total -lt $length) {
        $left = $DeadlineMs - [int]$clock.ElapsedMilliseconds
        $pending = $Request.InputStream.BeginRead($buffer, $total, $length - $total, $null, $null)
        if ($left -le 0 -or -not $pending.AsyncWaitHandle.WaitOne($left)) { return @{ Ok = $false; Status = 408; Error = 'Request body too slow' } }
        $n = $Request.InputStream.EndRead($pending)
        if ($n -le 0) { break }
        $total += $n
    }
    @{ Ok = $true; Body = [Text.Encoding]::UTF8.GetString($buffer, 0, $total) }
}

function Send-SrrResponse($ListenerContext, [hashtable]$Result) {
    $resp = $ListenerContext.Response
    $resp.StatusCode = $Result.Status
    if ($Result.ContentType) { $resp.ContentType = $Result.ContentType }
    foreach ($k in $Result.Headers.Keys) { $resp.Headers[$k] = $Result.Headers[$k] }
    $bytes = if ($Result.Body -is [byte[]]) { $Result.Body } else { [Text.Encoding]::UTF8.GetBytes([string]$Result.Body) }
    $resp.ContentLength64 = $bytes.Length
    # A HEAD response must not carry a body: HttpListener drops the connection if one is written.
    if ($bytes.Length -and $ListenerContext.Request.HttpMethod -ne 'HEAD') { $resp.OutputStream.Write($bytes, 0, $bytes.Length) }
    $resp.Close()
}

Export-ModuleMember -Function Get-CorsHeaders, Find-SteamIcon, Get-GameArtResult, New-WebManifest, Get-HistoryResult, Get-StaticRoute, Test-HostAllowed, Test-ProxyName, Get-HostIdentity, New-StatsSnapshot, Get-EventsSince, Read-StaticFile,
    Invoke-SrrRoute, Invoke-SrrRequest, ConvertTo-SrrRequest, Send-SrrResponse
