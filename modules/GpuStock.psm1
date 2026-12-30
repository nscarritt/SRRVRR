# The GPU's stock top clock (v1.6.0, #176). Cards don't report their factory clock (nvidia-smi gives Max Customer
# Boost as N/A on GeForce cards), so the top clock nvidia-smi reports (clocks.max.sm) the first time SRRVRR sees a card
# is taken as its stock top and kept in state\gpu-stock.json, by card name, so a later overclock can't move it. The page
# colours the clock against it. Delete the file to learn it again. Nothing here throws.
Set-StrictMode -Version 2

# A number that is a usable clock: a whole or decimal number above 0 and at most 100000 MHz (not NaN, not text). The
# ceiling keeps every accepted value inside a whole number, so a wild figure counts as damage, never as a crash.
function Test-StockMhz($Value) {
    ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) -and
        -not [double]::IsNaN([double]$Value) -and -not [double]::IsInfinity([double]$Value) -and [double]$Value -gt 0 -and
        [double]$Value -le 100000
}

# Reads gpu-stock.json into a name -> MHz table. Returns @{ Cards; Error }: Cards $null when the file was damaged (it is
# then renamed .bad), an empty table when there is no file.
function Read-GpuStockFile([string]$Path, [long]$MaxBytes) {
    $cards = @{}
    if (-not [IO.File]::Exists($Path)) { return @{ Cards = $cards; Error = $null } }
    $problem = $null
    if ((New-Object IO.FileInfo $Path).Length -gt $MaxBytes) { $problem = "gpu-stock.json is too big (over $MaxBytes bytes)" }
    else {
        $doc = $null
        $text = [IO.File]::ReadAllText($Path)
        if ($text.TrimStart().StartsWith('{')) { try { $doc = $text | ConvertFrom-Json } catch { $doc = $null } }
        $ok = $doc -is [PSCustomObject] -and @($doc.PSObject.Properties.Name) -contains 'version' -and $doc.version -is [int] -and
              $doc.version -eq 1 -and @($doc.PSObject.Properties.Name) -contains 'cards' -and $doc.cards -is [PSCustomObject]
        if ($ok) {
            foreach ($p in $doc.cards.PSObject.Properties) {
                if (-not (Test-StockMhz $p.Value)) { $ok = $false; break }
                $cards[$p.Name] = [int][Math]::Round([double]$p.Value)
            }
        }
        if (-not $ok) { $problem = 'gpu-stock.json is damaged' }
    }
    if ($problem) {
        $bad = "$Path.bad"
        try { if ([IO.File]::Exists($bad)) { [IO.File]::Delete($bad) }; [IO.File]::Move($Path, $bad) } catch { $null = $_ }
        return @{ Cards = $null; Error = "$problem; renamed gpu-stock.json.bad, the stock top clock learned again" }
    }
    @{ Cards = $cards; Error = $null }
}

# Writes gpu-stock.json.tmp, then swaps it in: {"version":1,"cards":{"<name>":<MHz>}}. Returns an error text or $null.
function Save-GpuStockFile([string]$Path, [hashtable]$Cards) {
    $tmp = "$Path.tmp"
    try {
        $sorted = [ordered]@{}
        foreach ($k in @($Cards.Keys | Sort-Object)) { $sorted[$k] = $Cards[$k] }
        $json = ([ordered]@{ version = 1; cards = $sorted }) | ConvertTo-Json -Compress
        [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) } else { [IO.File]::Move($tmp, $Path) }
        $null
    } catch {
        try { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } } catch { $null = $_ }
        "couldn't save gpu-stock.json: $($_.Exception.Message)"
    }
}

# The stock top clock for GpuName. MaxMhz: the top clock nvidia-smi reports now ($null when unknown).
# Returns @{ Mhz = [int] or $null; Source = 'saved' | 'new' | 'none'; Error = text to log or $null }. Never throws.
function Resolve-GpuStockClock {
    param([string]$StatePath, [string]$GpuName, $MaxMhz, [long]$MaxBytes = 16KB)
    try {
        if (-not $GpuName) { return @{ Mhz = $null; Source = 'none'; Error = $null } }
        $path = [IO.Path]::Combine($StatePath, 'gpu-stock.json')
        $read = @{ Cards = @{}; Error = $null }
        try { $read = Read-GpuStockFile $path $MaxBytes } catch {
            # Anything unforeseen while reading: set the file aside as damaged, never write over the cards it holds.
            $why = $_.Exception.Message
            try { $bad = "$path.bad"; if ([IO.File]::Exists($bad)) { [IO.File]::Delete($bad) }; if ([IO.File]::Exists($path)) { [IO.File]::Move($path, $bad) } } catch { $null = $_ }
            $read = @{ Cards = @{}; Error = "couldn't read gpu-stock.json ($why); renamed gpu-stock.json.bad, the stock top clock learned again" }
        }
        $cards = if ($null -ne $read.Cards) { $read.Cards } else { @{} }
        if ($cards.ContainsKey($GpuName)) { return @{ Mhz = [int]$cards[$GpuName]; Source = 'saved'; Error = $read.Error } }
        if (-not (Test-StockMhz $MaxMhz)) { return @{ Mhz = $null; Source = 'none'; Error = $read.Error } }
        $mhz = [int][Math]::Round([double]$MaxMhz)
        $cards[$GpuName] = $mhz
        $saveError = Save-GpuStockFile $path $cards
        $errors = @($read.Error, $saveError) | Where-Object { $_ }
        @{ Mhz = $mhz; Source = 'new'; Error = $(if ($errors) { $errors -join '; ' } else { $null }) }
    } catch {
        @{ Mhz = $null; Source = 'none'; Error = "couldn't work out the GPU stock top clock: $($_.Exception.Message)" }
    }
}

Export-ModuleMember -Function Resolve-GpuStockClock
