# Valheim control: POST /valheim {"action": "start" | "stop"} runs the server apps' own Start-ServerApps.ps1 or
# Stop-ServerApps.ps1 with -App Valheim, so the Valheim server can be started and stopped from the page. SRRVRR itself
# and Plex are never touched. Off unless ValheimControlToken is set. The guard is the one POST /maintenance uses
# (X-SRRVRR header, JSON content type, same-origin) plus the token in an X-SRRVRR-Token header, a rate limit and one
# run at a time. Needs SRRVRR to run elevated (the scripts do). This module launches nothing itself: the caller gives
# it a -Launch scriptblock, which the tests replace.
Set-StrictMode -Version 2

function Get-ControlHeader($Headers, [string]$Name) {
    foreach ($k in @($Headers.Keys)) { if ([string]::Equals([string]$k, $Name, [StringComparison]::OrdinalIgnoreCase)) { return [string]$Headers[$k] } }
    $null
}

# Same answer in the same time wherever the two texts differ.
function Test-TokenEqual([string]$Given, [string]$Expected) {
    if (-not $Given -or -not $Expected) { return $false }
    $a = [Text.Encoding]::UTF8.GetBytes($Given); $b = [Text.Encoding]::UTF8.GetBytes($Expected)
    $diff = $a.Length -bxor $b.Length
    for ($i = 0; $i -lt $b.Length; $i++) { $diff = $diff -bor ([int]($(if ($i -lt $a.Length) { $a[$i] } else { 0 })) -bxor $b[$i]) }
    $diff -eq 0
}

# {"action":"start"} or {"action":"stop"}: nothing else. Returns @{ Ok; Action }.
function ConvertFrom-ControlBody([string]$Body) {
    try { $doc = $Body | ConvertFrom-Json -ErrorAction Stop } catch { return @{ Ok = $false } }
    if ($doc -isnot [pscustomobject]) { return @{ Ok = $false } }
    $names = @($doc.PSObject.Properties | ForEach-Object { $_.Name })
    if ($names.Count -ne 1 -or $names[0] -cne 'action' -or $doc.action -isnot [string] -or $doc.action -cnotin 'start', 'stop') { return @{ Ok = $false } }
    @{ Ok = $true; Action = $doc.action }
}

# The script for an action, in the server apps folder, and its arguments: only Valheim, never a pause at the end.
function Get-ControlCommand([string]$Folder, [string]$Action) {
    $name = if ($Action -eq 'start') { 'Start-ServerApps.ps1' } else { 'Stop-ServerApps.ps1' }
    @{ Script = (Join-Path $Folder $name); Arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Folder $name), '-App', 'Valheim', '-NoPause') }
}

# Everything for one request. Returns @{ Status; Body; Run } where Run is the record to log (or $null). -Busy is a
# scriptblock that says whether the last run is still going; -Launch starts a run and returns its process.
function Invoke-ValheimControl {
    param(
        $Headers, [string]$Body, [string]$Address, [string]$Token, [string]$Folder, [hashtable]$Identity, [int]$Port,
        [Parameter(Mandatory)]$Limiter, [Parameter(Mandatory)][scriptblock]$Busy, [Parameter(Mandatory)][scriptblock]$Launch
    )
    if (-not $Token) { return @{ Status = 404; Body = @{ error = 'not found' }; Run = $null } }
    $guard = Test-MaintenanceRequest -Headers $Headers -Identity $Identity -Port $Port
    if (-not $guard.Ok) { return @{ Status = $guard.Status; Body = @{ error = 'refused' }; Run = $null } }
    if (-not $Limiter.Allow($Address)) { return @{ Status = 429; Body = @{ error = 'too many requests; try again in a minute' }; Run = $null } }
    if (-not (Test-TokenEqual (Get-ControlHeader $Headers 'X-SRRVRR-Token') $Token)) {
        return @{ Status = 401; Body = @{ error = 'wrong token' }; Run = @{ action = 'refused'; address = $Address } }
    }
    $parsed = ConvertFrom-ControlBody $Body
    if (-not $parsed.Ok) { return @{ Status = 400; Body = @{ error = 'send {"action": "start"} or {"action": "stop"}' }; Run = $null } }
    if (& $Busy) { return @{ Status = 409; Body = @{ error = 'a start or stop is still running' }; Run = $null } }
    $command = Get-ControlCommand $Folder $parsed.Action
    if (-not (Test-Path -LiteralPath $command.Script -PathType Leaf)) {
        return @{ Status = 500; Body = @{ error = "$($command.Script) was not found" }; Run = $null }
    }
    try { & $Launch $command } catch {
        return @{ Status = 500; Body = @{ error = "could not run it: $($_.Exception.Message)" }; Run = $null }
    }
    @{ Status = 202; Body = @{ action = $parsed.Action; started = $true }; Run = @{ action = $parsed.Action; address = $Address } }
}

Export-ModuleMember -Function Test-TokenEqual, ConvertFrom-ControlBody, Get-ControlCommand, Invoke-ValheimControl
