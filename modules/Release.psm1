# SRRVRR releases: reading the installed version, asking GitHub for the newest release, unpacking a release zip safely
# and installing it over a folder (SRRVRR Control, docs\specs\2026-12-17-srrvrr-v1.6.0-design.md, decision D4).
# Nothing here starts, stops or reads a running SRRVRR. Time comes from a -Clock scriptblock; network calls go through
# replaceable -Invoke scriptblocks, so tests never touch the network.

$script:VersionPattern = '^v(\d+)\.(\d+)\.(\d+)$'
$script:RepoPattern = '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
# Never written by an install: the owner's settings and the data SRRVRR keeps (D4).
$script:KeptFiles = @('SRRVRR.config.psd1', 'SystemMonitor.config.psd1')
$script:KeptFolders = @('state', 'logs', 'lib', 'backup')
$script:BackupsKept = 3

# 'v1.5.1' from the folder's VERSION file, or $null when it is missing, unreadable or not vX.Y.Z (a git checkout
# holds the unreplaced $Format:...$ placeholder).
function Get-SrrInstalledVersion {
    param([Parameter(Mandatory)][string]$Folder)
    $path = Join-Path $Folder 'VERSION'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { $text = [IO.File]::ReadAllText($path) } catch { return $null }
    $text = $text.Trim()
    if ($text -match $script:VersionPattern) { $text } else { $null }
}

# -1, 0 or 1 comparing two vX.Y.Z versions by number (v1.10.0 is newer than v1.9.9); $null if either isn't one.
function Compare-SrrVersion {
    param([string]$A, [string]$B)
    $ma = [regex]::Match([string]$A, $script:VersionPattern)
    $mb = [regex]::Match([string]$B, $script:VersionPattern)
    if (-not $ma.Success -or -not $mb.Success) { return $null }
    for ($i = 1; $i -le 3; $i++) {
        $x = [decimal]$ma.Groups[$i].Value; $y = [decimal]$mb.Groups[$i].Value
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    0
}

# The newest release on GitHub: @{ Tag; ZipUrl }. Invoke (uri -> the parsed JSON) is replaceable. Throws a plain
# message when the answer can't be had or the tag isn't vX.Y.Z.
function Get-SrrLatestRelease {
    param([string]$Repo = 'nscarritt/SRRVRR', [scriptblock]$Invoke)
    if ($Repo -notmatch $script:RepoPattern) { throw "Not a GitHub repository name: $Repo" }
    if (-not $Invoke) {
        $Invoke = {
            param($uri)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = 'SilentlyContinue'
            Invoke-RestMethod -Uri $uri -TimeoutSec 15 -UserAgent 'SRRVRR-Control' -Headers @{ Accept = 'application/vnd.github+json' }
        }
    }
    try { $answer = & $Invoke "https://api.github.com/repos/$Repo/releases/latest" }
    catch { throw "Couldn't ask GitHub for the newest release: $($_.Exception.Message)" }
    $tag = if ($null -ne $answer) { [string]$answer.tag_name } else { '' }
    if ($tag -notmatch $script:VersionPattern) { throw "GitHub's newest release has no usable version (got '$tag')." }
    @{ Tag = $tag; ZipUrl = "https://github.com/$Repo/archive/refs/tags/$tag.zip" }
}

# Downloads a release zip to Path. Only a github.com tag archive is accepted. Invoke (url, path) is replaceable.
function Save-SrrRelease {
    param([Parameter(Mandatory)][string]$ZipUrl, [Parameter(Mandatory)][string]$Path, [scriptblock]$Invoke)
    if ($ZipUrl -notmatch '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/archive/refs/tags/v\d+\.\d+\.\d+\.zip$') { throw "Not a GitHub release archive address: $ZipUrl" }
    if (-not $Invoke) {
        $Invoke = {
            param($url, $out)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing -TimeoutSec 120 -UserAgent 'SRRVRR-Control'
        }
    }
    try { & $Invoke $ZipUrl $Path } catch { throw "Couldn't download the release: $($_.Exception.Message)" }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "The download left no file at $Path." }
}

# Unpacks a release zip into Destination and returns the folder that holds SRRVRR.ps1. Refuses, before writing
# anything, a zip with an entry that would land outside Destination; afterwards, one with no SRRVRR.ps1 or whose
# VERSION is not Tag.
function Expand-SrrRelease {
    param([Parameter(Mandatory)][string]$ZipPath, [Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)][string]$Tag)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $dest = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
    $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $targets = @{}
        foreach ($e in $zip.Entries) {
            $name = [string]$e.FullName
            $bad = $name -match ':' -or $name -match '^[\\/]' -or (@($name -split '[\\/]') -contains '..')
            $full = $null
            if (-not $bad) { $full = [IO.Path]::GetFullPath((Join-Path $dest ($name -replace '/', '\'))) }
            if ($bad -or -not $full.StartsWith($dest + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "The release zip is refused: the entry '$name' would be written outside the install folder." }
            $targets[$name] = $full
        }
        foreach ($e in $zip.Entries) {
            if (-not $e.Name) { continue }   # a folder entry
            $target = $targets[[string]$e.FullName]
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target, $true)
        }
    } finally { $zip.Dispose() }

    $root = $null
    if (Test-Path -LiteralPath (Join-Path $dest 'SRRVRR.ps1') -PathType Leaf) { $root = $dest }
    else {
        foreach ($d in Get-ChildItem -LiteralPath $dest -Directory) {
            if (Test-Path -LiteralPath (Join-Path $d.FullName 'SRRVRR.ps1') -PathType Leaf) { $root = $d.FullName; break }
        }
    }
    if (-not $root) { throw 'The release zip is refused: it holds no SRRVRR.ps1.' }
    $versionFile = Join-Path $root 'VERSION'
    $found = if (Test-Path -LiteralPath $versionFile -PathType Leaf) { ([IO.File]::ReadAllText($versionFile)).Trim() } else { '(no VERSION file)' }
    if ($found -cne $Tag) { throw "The release zip is refused: its VERSION is '$found', not $Tag." }
    $root
}

function Test-KeptItem([string]$Relative) {
    $parts = $Relative -split '\\'
    if ($parts.Count -eq 1) { return ($script:KeptFiles -contains $parts[0]) -or ($script:KeptFolders -contains $parts[0]) }
    $script:KeptFolders -contains $parts[0]
}

# Copies every file of the unpacked release Source over Folder, except the kept items (never written). Files that
# already exist are first copied to backup\<old version>-<yyyyMMdd-HHmmss>\, and only the 3 newest backups stay.
# Every copied file's SHA-256 must equal its source's, or this throws naming the file and the backup; the exception's
# Data['Backup'] then holds the backup folder, for Restore-SrrRelease. HashFile (path -> hash text) and Clock are
# replaceable. Returns @{ Version; Copied; Backup }.
function Install-SrrRelease {
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][scriptblock]$Clock, [scriptblock]$HashFile)
    if (-not $HashFile) { $HashFile = { param($path) (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash } }
    $src = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    $dst = [IO.Path]::GetFullPath($Folder).TrimEnd('\')
    $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($src.Length + 1) } | Where-Object { -not (Test-KeptItem $_) })
    if ($files -notcontains 'SRRVRR.ps1') { throw 'The release holds no SRRVRR.ps1, so nothing was installed.' }
    # SRRVRR.ps1 and then VERSION go last: an install that stops part way leaves the old VERSION, so the next Start
    # still sees the folder as older than the release and installs it again.
    $files = @($files | Where-Object { $_ -notin 'SRRVRR.ps1', 'VERSION' }) + @('SRRVRR.ps1') + @($files | Where-Object { $_ -eq 'VERSION' })
    $old = Get-SrrInstalledVersion -Folder $dst
    if (-not $old) { $old = 'unknown' }
    $new = Get-SrrInstalledVersion -Folder $src

    $replaced = @($files | Where-Object { Test-Path -LiteralPath (Join-Path $dst $_) -PathType Leaf })
    $backup = $null
    if ($replaced.Count -gt 0) {
        $backup = Join-Path $dst ('backup\{0}-{1}' -f $old, (& $Clock).ToString('yyyyMMdd-HHmmss'))
        foreach ($rel in $replaced) {
            $to = Join-Path $backup $rel
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
            Copy-Item -LiteralPath (Join-Path $dst $rel) -Destination $to -Force
        }
    }
    $where = if ($backup) { "The previous files are in $backup." } else { 'Nothing needed a backup.' }
    $copied = 0
    try {
        foreach ($rel in $files) {
            $from = Join-Path $src $rel
            $to = Join-Path $dst $rel
            try {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
                Copy-Item -LiteralPath $from -Destination $to -Force
            } catch { throw "Couldn't copy $rel ($($_.Exception.Message)). $where" }
            if ((& $HashFile $from) -ne (& $HashFile $to)) { throw "The copy of $rel does not match the release (SHA-256 differs), so the install stopped. $where" }
            $copied++
        }
    } catch {
        $failure = New-Object InvalidOperationException ($_.Exception.Message)
        $failure.Data['Backup'] = $backup
        throw $failure
    }
    # Only now (everything checked) are the oldest backups removed.
    $stamped = @(Get-ChildItem -LiteralPath (Join-Path $dst 'backup') -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '-\d{8}-\d{6}$' })
    $byAge = @($stamped | Sort-Object -Property @{ Expression = { $_.Name.Substring($_.Name.Length - 15) }; Descending = $true })
    foreach ($d in ($byAge | Select-Object -Skip $script:BackupsKept)) {
        # A backup that can't be removed must not turn a good install into a failed one.
        try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop } catch { $null = $_ }
    }
    @{ Version = $new; Copied = $copied; Backup = $backup }
}

# Copies every file of the backup folder Install-SrrRelease made back over Folder (a file that already matches is
# left as it is) and checks each one's SHA-256 against the backup's. It tries every file, then throws naming the ones
# that could not be put back. Returns the number of files. Files the release added are not removed.
function Restore-SrrRelease {
    param([Parameter(Mandatory)][string]$Backup, [Parameter(Mandatory)][string]$Folder, [scriptblock]$HashFile)
    if (-not $HashFile) { $HashFile = { param($path) (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash } }
    $src = [IO.Path]::GetFullPath($Backup).TrimEnd('\')
    $dst = [IO.Path]::GetFullPath($Folder).TrimEnd('\')
    $failed = New-Object System.Collections.Generic.List[string]
    $count = 0
    foreach ($file in @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction Stop)) {
        $rel = $file.FullName.Substring($src.Length + 1)
        $to = Join-Path $dst $rel
        try {
            $want = & $HashFile $file.FullName
            if (-not (Test-Path -LiteralPath $to -PathType Leaf) -or (& $HashFile $to) -ne $want) {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
                Copy-Item -LiteralPath $file.FullName -Destination $to -Force -ErrorAction Stop
                if ((& $HashFile $to) -ne $want) { throw 'SHA-256 differs' }
            }
            $count++
        } catch { $failed.Add("$rel ($($_.Exception.Message))") }
    }
    if ($failed.Count) { throw "Couldn't put back $($failed -join ', ')." }
    $count
}

Export-ModuleMember -Function Get-SrrInstalledVersion, Compare-SrrVersion, Get-SrrLatestRelease, Save-SrrRelease, Expand-SrrRelease, Install-SrrRelease, Restore-SrrRelease
