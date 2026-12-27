# Settings: defaults, SRRVRR.config.psd1, and validation. Invalid settings throw one plain message; everything
# worth telling the user comes back as Notes (@{ Level = 'Note' | 'Warning'; Text }) for SRRVRR.ps1 to print.
# Also the exit codes: a settings error exits 2, a refusal to start 3, anything else 1 (spec section 5).

# The two exceptions that set the exit code, compiled once even when the module is imported again.
if (-not ('SrrSettingsException' -as [type])) {
    Add-Type -TypeDefinition @'
public class SrrSettingsException : System.Exception { public SrrSettingsException(string message) : base(message) { } }
public class SrrRefusalException : System.Exception { public SrrRefusalException(string message) : base(message) { } }
'@
}

function New-SettingsError([string]$Message) { New-Object SrrSettingsException $Message }

# Test copies (the folder has TESTBUILD.txt, see Get-SrrCopyKind) keep to ports 8190 to 8199, so one started by hand
# never takes a production port (8090 to 8099) or knocks over the copy that runs there (#107).
function Test-SrrCopyPort {
    param([Parameter(Mandatory)][string]$Kind, [Parameter(Mandatory)][int]$Port)
    if ($Kind -eq 'test' -and ($Port -lt 8190 -or $Port -gt 8199)) {
        throw (New-SettingsError "This is a test copy, so its Port must be from 8190 to 8199 (it is $Port). 8090 to 8099 are for the production copy.")
    }
}

# A port something already listens on (Listening: every port with a listener, on any address) is a refusal to start
# (exit 3): the copy stops with this message instead of failing later or picking another port.
function Assert-SrrPortFree {
    param([Parameter(Mandatory)][int]$Port, [AllowEmptyCollection()][int[]]$Listening = @())
    if ($Listening -contains $Port) { throw (New-Object SrrRefusalException "port $Port is already in use by another program") }
}

# Defaults, replaced by anything set in SRRVRR.config.psd1.
function Get-SrrDefaultSettings {
    @{
        Port                 = 8099
        FirewallScope        = 'LocalSubnet'
        FirewallAddresses    = @()
        AllowPublicAddresses = $false
        PreferredGpu         = ''
        Processes            = @{}
        ValheimPort          = 2456
        DataPath             = ''
        LogRetentionDays     = 31
        MaintenanceHours     = 2
        MaintenanceMaxHours  = 8
        DriveWarnPercent     = 85
        DriveFullPercent     = 95
        Role                 = 'Server'
        DisplayName          = ''
        ComfyUi              = @()
        ValheimControlToken  = ''
        ServerAppsFolder     = 'C:\ServerApps'
        DiscordWebhookUrl    = ''
        PlayerReports        = $true
        AllowedHostNames     = @()
        PeerUrl              = ''
        PeerOrigins          = @()
        DiscordNoticeWebhookUrl = ''
    }
}

# Settings from older versions, now handled automatically.
function Get-SrrRetiredSettings {
    @{
        ListenAddress = 'the monitor always listens on this machine''s own addresses'
        OpenFirewall  = 'the firewall rule is always set up, since other PCs need it'
        GpuFallback   = 'without a PreferredGpu, the GPU with the most video memory is used'
    }
}

# The page is meant for local networks, so firewall addresses must be private:
# 10.x, 172.16-31.x, 192.168.x, 169.254.x, 127.x, or IPv6 fe80::/10 and fc00::/7.
function Test-PrivateAddress([string]$Entry) {
    function Test-Ip([string]$text, [int]$prefix) {
        $ip = $null
        if (-not [System.Net.IPAddress]::TryParse($text, [ref]$ip)) { return $false }
        $b = $ip.GetAddressBytes()
        if ($b.Length -eq 4) {
            # The whole subnet must fit inside one private block.
            $blocks = @(@(10, 0, 8), @(172, 16, 12), @(192, 168, 16), @(169, 254, 16), @(127, 0, 8))
            foreach ($blk in $blocks) {
                $inBlock = if ($blk[2] -eq 8) { $b[0] -eq $blk[0] } elseif ($blk[2] -eq 12) { $b[0] -eq $blk[0] -and ($b[1] -band 0xF0) -eq $blk[1] } else { $b[0] -eq $blk[0] -and $b[1] -eq $blk[1] }
                if ($inBlock -and $prefix -ge $blk[2]) { return $true }
            }
            return $false
        }
        if ($b[0] -eq 0xFE -and ($b[1] -band 0xC0) -eq 0x80) { return $prefix -ge 10 }   # fe80::/10 link-local
        if (($b[0] -band 0xFE) -eq 0xFC) { return $prefix -ge 7 }                          # fc00::/7 unique local
        return $false
    }
    if ($Entry -match '^(.+)/(\d+)$') { return Test-Ip $matches[1] ([int]$matches[2]) }
    if ($Entry -match '^(.+)-(.+)$') { return (Test-Ip $matches[1] 128) -and (Test-Ip $matches[2] 128) }
    Test-Ip $Entry 128
}

# One specific address, written out in full: no ranges, subnets or "any" addresses.
function Test-SingleAddress([string]$Entry) {
    $ip = $null
    if ($Entry -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -and $Entry -notmatch ':') { return $false }
    if (-not [System.Net.IPAddress]::TryParse($Entry, [ref]$ip)) { return $false }
    -not ($ip.Equals([System.Net.IPAddress]::Any) -or $ip.Equals([System.Net.IPAddress]::IPv6Any) -or $ip.Equals([System.Net.IPAddress]::Broadcast))
}

# Checks a complete settings table. Returns @{ Settings; Notes } or throws one plain message.
function Test-SrrSettings([hashtable]$Settings) {
    $notes = New-Object System.Collections.Generic.List[hashtable]
    if ($Settings.ValheimPort -isnot [int] -or $Settings.ValheimPort -lt 1 -or $Settings.ValheimPort -gt 65534) {
        throw (New-SettingsError "ValheimPort must be the Valheim server's game port, a number from 1 to 65534 (default 2456).")
    }
    $scopes = 'LocalSubnet', 'Allowlist', 'Blocklist'
    if ($Settings.FirewallScope -notin $scopes) { throw (New-SettingsError "FirewallScope must be one of: $($scopes -join ', ')") }
    if ($Settings.FirewallScope -in 'Allowlist', 'Blocklist' -and -not $Settings.FirewallAddresses) {
        throw (New-SettingsError "FirewallScope '$($Settings.FirewallScope)' needs at least one address in FirewallAddresses.")
    }
    # The one exception to private addresses: with AllowPublicAddresses, an Allowlist may also name single
    # public IPs, at the user's own risk (see the README's security warning).
    $public = @($Settings.FirewallAddresses | Where-Object { -not (Test-PrivateAddress $_) })
    if ($Settings.FirewallScope -ne 'LocalSubnet' -and $public) {
        if ($Settings.FirewallScope -ne 'Allowlist' -or -not $Settings.AllowPublicAddresses) {
            $hint = if ($Settings.FirewallScope -eq 'Allowlist') { ' To let specific public IPs in AT YOUR OWN RISK, set AllowPublicAddresses = $true (read the README security warning first).' } else { '' }
            throw (New-SettingsError "FirewallAddresses must be private (local network) addresses. Not allowed: $($public -join ', ').$hint")
        }
        $wide = @($public | Where-Object { -not (Test-SingleAddress $_) })
        if ($wide) { throw (New-SettingsError "Public addresses must be single IPs, not ranges, subnets or 'any' addresses. Not allowed: $($wide -join ', ')") }
        $notes.Add(@{ Level = 'Warning'; Text = ("SECURITY: AllowPublicAddresses is on. The firewall will let these INTERNET addresses open the page, " +
            "which has no password and no encryption: $($public -join ', '). You accept this risk; see the README security warning.") })
    }
    Test-NewSettings $Settings
    @{ Settings = $Settings; Notes = $notes }
}

function Test-Number($Value) { $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] }

# The settings added in v0.7.0 (spec section 6).
function Test-NewSettings([hashtable]$Settings) {
    $d = $Settings.DataPath
    # A full local path with a drive letter. Whether it exists isn't checked here: a missing or read-only folder
    # falls back to SRRVRR's own folder at start (spec section 3), so a drive that's unplugged never stops SRRVRR.
    if ($d -isnot [string] -or ($d -ne '' -and $d -notmatch '^[A-Za-z]:\\')) {
        throw (New-SettingsError "DataPath must be empty (SRRVRR's own folder) or a full local folder path with a drive letter, like 'D:\SRRVRR'; not a relative or network path.")
    }
    $days = $Settings.LogRetentionDays
    if (-not ($days -is [int] -or $days -is [long]) -or $days -lt 7 -or $days -gt 366) {
        throw (New-SettingsError 'LogRetentionDays must be a whole number of days from 7 to 366 (default 31).')
    }
    $max = $Settings.MaintenanceMaxHours
    if (-not (Test-Number $max) -or $max -lt 1 -or $max -gt 24) {
        throw (New-SettingsError 'MaintenanceMaxHours must be a number of hours from 1 to 24 (default 8).')
    }
    $hours = $Settings.MaintenanceHours
    if (-not (Test-Number $hours) -or $hours -lt 0.25 -or $hours -gt $max) {
        throw (New-SettingsError "MaintenanceHours must be a number of hours from 0.25 up to MaintenanceMaxHours ($max) (default 2).")
    }
    foreach ($name in 'DriveWarnPercent', 'DriveFullPercent') {
        $v = $Settings[$name]
        $default = if ($name -eq 'DriveWarnPercent') { 85 } else { 95 }
        $what = if ($name -eq 'DriveWarnPercent') { 'warns that a drive is filling up' } else { 'flags a drive as almost full' }
        if (-not ($v -is [int] -or $v -is [long]) -or $v -lt 50 -or $v -gt 99) {
            throw (New-SettingsError "$name must be a whole number from 50 to 99, the percent of a drive that is used when SRRVRR $what (default $default).")
        }
    }
    if ($Settings.DriveWarnPercent -ge $Settings.DriveFullPercent) {
        throw (New-SettingsError "DriveWarnPercent ($($Settings.DriveWarnPercent)) must be lower than DriveFullPercent ($($Settings.DriveFullPercent)).")
    }
    Test-WorkstationSettings $Settings
}

# The settings added in v0.10.0 (workstation spec): Role and DisplayName.
function Test-WorkstationSettings([hashtable]$Settings) {
    $roles = 'Server', 'Workstation'
    if ($Settings.Role -isnot [string] -or $Settings.Role -notin $roles) {
        throw (New-SettingsError "Role must be one of: $($roles -join ', ') (default Server).")
    }
    $name = $Settings.DisplayName
    if ($name -isnot [string] -or ($name -ne '' -and ($name -cnotmatch '^[A-Za-z0-9 ._-]{1,32}\z' -or $name.Trim() -eq ''))) {
        throw (New-SettingsError 'DisplayName must be empty (SRRVRR, or the computer name on a Workstation) or 1 to 32 characters: letters, digits, spaces, -, _ and ., not only spaces.')
    }
    Test-ComfyUiSetting $Settings
    Test-ValheimControlSetting $Settings
}

# ValheimControlToken: '' (the Valheim Start and Stop buttons are off) or 24 to 128 letters, digits, - and _.
# ServerAppsFolder: the full folder with Start-ServerApps.ps1 and Stop-ServerApps.ps1 (default C:\ServerApps).
function Test-ValheimControlSetting([hashtable]$Settings) {
    $t = $Settings.ValheimControlToken
    if ($t -isnot [string] -or ($t -ne '' -and $t -cnotmatch '^[A-Za-z0-9_-]{24,128}\z')) {
        throw (New-SettingsError 'ValheimControlToken must be empty (the Valheim Start and Stop buttons are off) or 24 to 128 characters: letters, digits, - and _.')
    }
    foreach ($name in 'DiscordWebhookUrl', 'DiscordNoticeWebhookUrl') {
        $w = $Settings[$name]
        if ($w -isnot [string] -or ($w -ne '' -and $w -cnotmatch '^https://(discord|discordapp)\.com/api/webhooks/\d{15,25}/[A-Za-z0-9_-]{20,120}\z')) {
            throw (New-SettingsError "$name must be empty (no Discord messages) or a Discord webhook address like https://discord.com/api/webhooks/<number>/<token>.")
        }
    }
    if ($Settings.PlayerReports -isnot [bool]) {
        throw (New-SettingsError 'PlayerReports must be $true (a rated report when a player leaves Valheim) or $false (the plain "left" message).')
    }
    $names = $Settings.AllowedHostNames
    if ($names -isnot [array] -or $names.Count -gt 8) {
        throw (New-SettingsError 'AllowedHostNames must be a list of up to 8 names, like @(''alexandria.tail1234.ts.net'') (default: none).')
    }
    foreach ($n in $names) {
        if ($n -isnot [string] -or $n -cnotmatch '^(?=.{1,253}$)([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\z') {
            throw (New-SettingsError "AllowedHostNames has a bad entry: each must be a full DNS name such as alexandria.tail1234.ts.net, with no http://, no port, no path and no trailing dot.")
        }
    }
    $peerPattern = '^https?://(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+)(:\d{1,5})?\z'
    $peer = $Settings.PeerUrl
    if ($peer -isnot [string] -or ($peer -ne '' -and ($peer.Length -gt 200 -or $peer -cnotmatch $peerPattern))) {
        throw (New-SettingsError 'PeerUrl must be empty (no second machine on the page) or the other machine''s address, like https://dev.tail1234.ts.net or http://localhost:8192, with no path, no trailing slash and at most 200 characters.')
    }
    $origins = $Settings.PeerOrigins
    if ($origins -isnot [array] -or $origins.Count -gt 8) {
        throw (New-SettingsError 'PeerOrigins must be a list of up to 8 origins, like @(''https://alexandria.tail1234.ts.net'') (default: none).')
    }
    foreach ($o in $origins) {
        if ($o -isnot [string] -or $o.Length -gt 200 -or $o -cnotmatch $peerPattern) {
            throw (New-SettingsError 'PeerOrigins has a bad entry: each must be an origin like https://alexandria.tail1234.ts.net, with the scheme, no path and no trailing slash.')
        }
    }
    $f = $Settings.ServerAppsFolder
    if ($f -isnot [string] -or $f -cnotmatch '^[A-Za-z]:\\') {
        throw (New-SettingsError "ServerAppsFolder must be a full local folder path with a drive letter, like 'C:\ServerApps'.")
    }
}

# ComfyUi (v0.10.0, the AI server card): up to 4 entries, each exactly @{ Name = '...'; Port = <1024-65535> }. The
# host is always 127.0.0.1, so there is no key for it. Errors name the entry by its position, from 1.
function Test-ComfyUiSetting([hashtable]$Settings) {
    $list = $Settings.ComfyUi
    if ($list -isnot [array]) {
        throw (New-SettingsError 'ComfyUi must be a list of entries, each @{ Name = ''Main''; Port = 8188 } (default: none).')
    }
    if ($list.Count -gt 4) {
        throw (New-SettingsError "ComfyUi can have at most 4 entries; it has $($list.Count).")
    }
    $names = @{}; $ports = @{}
    for ($i = 0; $i -lt $list.Count; $i++) {
        $n = $i + 1
        $e = $list[$i]
        if ($e -isnot [hashtable] -or $e.Count -ne 2 -or -not $e.ContainsKey('Name') -or -not $e.ContainsKey('Port')) {
            throw (New-SettingsError "ComfyUi entry $n must be a table with exactly the keys Name and Port, like @{ Name = 'Main'; Port = 8188 }.")
        }
        if ($e.Name -isnot [string] -or $e.Name -cnotmatch '^[A-Za-z0-9 ._-]{1,20}\z' -or $e.Name.Trim() -eq '') {
            throw (New-SettingsError "ComfyUi entry $n has a bad Name: it must be 1 to 20 characters: letters, digits, spaces, -, _ and ., not only spaces.")
        }
        if ($names.ContainsKey($e.Name.ToLowerInvariant())) { throw (New-SettingsError "ComfyUi entry $n repeats the Name '$($e.Name)'; each Name must be different.") }
        $names[$e.Name.ToLowerInvariant()] = $true
        if ($e.Port -isnot [int] -or $e.Port -lt 1024 -or $e.Port -gt 65535) {
            throw (New-SettingsError "ComfyUi entry $n has a bad Port: it must be a whole number from 1024 to 65535.")
        }
        if ($e.Port -eq $Settings.Port) { throw (New-SettingsError "ComfyUi entry $n uses port $($e.Port), which is SRRVRR's own Port.") }
        if ($ports.ContainsKey($e.Port)) { throw (New-SettingsError "ComfyUi entry $n repeats the Port $($e.Port); each Port must be different.") }
        $ports[$e.Port] = $true
    }
}
# The exit code for whatever stopped SRRVRR: 2 for a settings error, 3 for a refusal to start, 1 for anything else.
# Looks through the exceptions PowerShell wraps around the real one.
function Get-SrrExitCode([Exception]$Exception) {
    $e = $Exception
    while ($e) {
        if ($e -is [SrrSettingsException]) { return 2 }
        if ($e -is [SrrRefusalException]) { return 3 }
        $e = $e.InnerException
    }
    1
}

# Why SRRVRR stopped, for its last log line: "settings error", "refused: <why>" or "crash: <exception type>".
function Get-SrrStopReason([Exception]$Exception) {
    $e = $Exception
    while ($e) {
        if ($e -is [SrrSettingsException]) { return 'settings error' }
        if ($e -is [SrrRefusalException]) { return "refused: $($e.Message)" }
        $e = $e.InnerException
    }
    "crash: $(if ($Exception) { $Exception.GetType().FullName } else { 'unknown' })"
}

function Format-StopLine([string]$Reason, [int]$Code) {
    "stopped: $Reason (exit $Code)"
}

# Reads SRRVRR.config.psd1 from Folder (or the pre-rename SystemMonitor.config.psd1 when it's the only one),
# applies -Port, and validates. Returns @{ Settings; Notes; Path } or throws.
function Import-SrrSettings {
    param([Parameter(Mandatory)][string]$Folder, [int]$Port)
    $settings = Get-SrrDefaultSettings
    $retired = Get-SrrRetiredSettings
    $notes = New-Object System.Collections.Generic.List[hashtable]
    $configPath = Join-Path $Folder 'SRRVRR.config.psd1'
    $legacy = Join-Path $Folder 'SystemMonitor.config.psd1'
    if (-not (Test-Path -LiteralPath $configPath) -and (Test-Path -LiteralPath $legacy)) {
        $configPath = $legacy
        $notes.Add(@{ Level = 'Note'; Text = 'Note: using the old settings file name SystemMonitor.config.psd1; rename it to SRRVRR.config.psd1.' })
    }
    if (Test-Path -LiteralPath $configPath) {
        try { $config = Import-PowerShellDataFile -LiteralPath $configPath -ErrorAction Stop }
        catch { throw (New-SettingsError "$([IO.Path]::GetFileName($configPath)) couldn't be read: $($_.Exception.Message)") }
        foreach ($k in $config.Keys) {
            if ($settings.ContainsKey($k)) { $settings[$k] = $config[$k] }
            elseif ($retired.ContainsKey($k)) { $notes.Add(@{ Level = 'Note'; Text = "Note: setting '$k' is no longer used ($($retired[$k])); you can delete it from the config." }) }
            else { $notes.Add(@{ Level = 'Warning'; Text = "Unknown setting '$k' in $configPath (ignored)." }) }
        }
        $notes.Add(@{ Level = 'Note'; Text = "Settings loaded from $configPath" })
    } else {
        $configPath = $null
        $notes.Add(@{ Level = 'Note'; Text = 'No SRRVRR.config.psd1 found, using default settings. Copy SRRVRR.config.example.psd1 to SRRVRR.config.psd1 to change them.' })
    }
    if ($PSBoundParameters.ContainsKey('Port')) { $settings.Port = $Port }
    $checked = Test-SrrSettings $settings
    foreach ($n in $checked.Notes) { $notes.Add($n) }
    @{ Settings = $settings; Notes = $notes; Path = $configPath }
}

Export-ModuleMember -Function Get-SrrDefaultSettings, Get-SrrRetiredSettings, Test-PrivateAddress, Test-SingleAddress,
    Test-SrrSettings, Import-SrrSettings, Get-SrrExitCode, Get-SrrStopReason, Format-StopLine, Test-SrrCopyPort, Assert-SrrPortFree
