# SRRVRR Control (#160, test plan 6.37): modules\Release.psm1 and modules\ControlApp.psm1, with fakes only. No network,
# no real SRRVRR, no elevation.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Settings.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Control.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Release.psm1') -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\ControlApp.psm1') -Force
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:Clock = { [DateTimeOffset]::new(2026, 12, 17, 9, 30, 15, [TimeSpan]::Zero) }

    function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    function Write-Text([string]$Path, [string]$Text) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
        [IO.File]::WriteAllText($Path, $Text)
    }
    # A release zip like GitHub's: one top folder SRRVRR-<n>\ holding SRRVRR.ps1, VERSION and modules\X.psm1.
    function New-FixtureZip([string]$Zip, [string]$Tag = 'v1.9.0', [switch]$NoScript, [string]$Version = $Tag, [string[]]$ExtraEntries = @()) {
        if (Test-Path -LiteralPath $Zip) { Remove-Item -LiteralPath $Zip -Force }
        $z = [IO.Compression.ZipFile]::Open($Zip, 'Create')
        try {
            $top = 'SRRVRR-' + $Tag.TrimStart('v') + '/'
            $entries = [ordered]@{ ($top + 'VERSION') = "$Version`n"; ($top + 'modules/X.psm1') = '# new module' }
            if (-not $NoScript) { $entries[$top + 'SRRVRR.ps1'] = '# new script' }
            foreach ($x in $ExtraEntries) { $entries[$x] = 'evil' }
            foreach ($k in $entries.Keys) {
                $e = $z.CreateEntry($k)
                $w = New-Object IO.StreamWriter ($e.Open())
                $w.Write($entries[$k]); $w.Dispose()
            }
        } finally { $z.Dispose() }
    }
    # A folder with a settings file (Workstation or Server on a test port) and an installed version.
    function New-Install([string]$Role = 'Workstation', [string]$Version = 'v1.5.1') {
        $f = New-TestDataPath
        Write-Text (Join-Path $f 'SRRVRR.config.psd1') "@{ Role = '$Role'; Port = 8191 }"
        Write-Text (Join-Path $f 'VERSION') $Version
        Write-Text (Join-Path $f 'SRRVRR.ps1') '# old script'
        $f
    }
    $script:NoProcesses = { @() }
    $script:NoAnswer = { param($port) $null }
    $script:Answer = { param($port) [pscustomobject]@{ version = 'v1.5.1'; role = 'workstation' } }
    $script:Mine = { @([pscustomobject]@{ ProcessId = 4242; CommandLine = 'powershell.exe -File SRRVRR.ps1' }) }
}

Describe 'T160-01 versions' {
    It 'T160-01 Compare-SrrVersion compares numbers, not text, and gives $null for anything else' {
        Compare-SrrVersion 'v1.5.1' 'v1.6.0' | Should -Be -1
        Compare-SrrVersion 'v1.10.0' 'v1.9.9' | Should -Be 1
        Compare-SrrVersion 'v2.0.0' 'v2.0.0' | Should -Be 0
        Compare-SrrVersion 'x' 'v1.0.0' | Should -BeNullOrEmpty
        Compare-SrrVersion 'v1.0.0' 'v1.0' | Should -BeNullOrEmpty
        Compare-SrrVersion '' 'v1.0.0' | Should -BeNullOrEmpty
    }
    It 'T160-01 Get-SrrInstalledVersion reads vX.Y.Z and gives $null for the placeholder, an empty file and no file' {
        $f = New-TestDataPath
        try {
            Get-SrrInstalledVersion -Folder $f | Should -BeNullOrEmpty
            Write-Text (Join-Path $f 'VERSION') "v1.5.1`r`n"
            Get-SrrInstalledVersion -Folder $f | Should -Be 'v1.5.1'
            Write-Text (Join-Path $f 'VERSION') '$Format:%(describe:tags)$'
            Get-SrrInstalledVersion -Folder $f | Should -BeNullOrEmpty
            Write-Text (Join-Path $f 'VERSION') ''
            Get-SrrInstalledVersion -Folder $f | Should -BeNullOrEmpty
            Write-Text (Join-Path $f 'VERSION') 'test-feature/x+abc1234'
            Get-SrrInstalledVersion -Folder $f | Should -BeNullOrEmpty
        } finally { Remove-TestDataPath $f }
    }
}

Describe 'T160-02 the newest release' {
    It 'T160-02 Get-SrrLatestRelease builds the tag and the archive address from tag_name' {
        $seen = New-Object System.Collections.Generic.List[string]
        $inv = { param($u) $seen.Add($u); [pscustomobject]@{ tag_name = 'v1.6.0' } }.GetNewClosure()
        $r = Get-SrrLatestRelease -Invoke $inv
        $r.Tag | Should -Be 'v1.6.0'
        $r.ZipUrl | Should -Be 'https://github.com/nscarritt/SRRVRR/archive/refs/tags/v1.6.0.zip'
        $seen[0] | Should -Be 'https://api.github.com/repos/nscarritt/SRRVRR/releases/latest'
    }
    It 'T160-02 Get-SrrLatestRelease gives a plain error for a tag that is not vX.Y.Z, no tag_name, or a failure' {
        { Get-SrrLatestRelease -Invoke { [pscustomobject]@{ tag_name = 'v1.6' } } } | Should -Throw '*no usable version*'
        { Get-SrrLatestRelease -Invoke { [pscustomobject]@{ name = 'x' } } } | Should -Throw '*no usable version*'
        { Get-SrrLatestRelease -Invoke { $null } } | Should -Throw '*no usable version*'
        { Get-SrrLatestRelease -Invoke { throw 'The remote name could not be resolved' } } | Should -Throw "*Couldn't ask GitHub*could not be resolved*"
        { Get-SrrLatestRelease -Repo 'a/b/../c' -Invoke { [pscustomobject]@{ tag_name = 'v1.0.0' } } } | Should -Throw '*Not a GitHub repository*'
    }
    It 'T160-02 Save-SrrRelease accepts only a github.com tag archive and says plainly when the download fails' {
        $t = New-TestDataPath
        try {
            $zip = Join-Path $t 'r.zip'
            $url = 'https://github.com/nscarritt/SRRVRR/archive/refs/tags/v1.6.0.zip'
            { Save-SrrRelease -ZipUrl 'https://evil.example/archive/refs/tags/v1.0.0.zip' -Path $zip -Invoke { throw 'must not run' } } | Should -Throw '*Not a GitHub release archive*'
            { Save-SrrRelease -ZipUrl $url -Path $zip -Invoke { throw 'boom' } } | Should -Throw "*Couldn't download*boom*"
            { Save-SrrRelease -ZipUrl $url -Path $zip -Invoke { } } | Should -Throw '*left no file*'
            Save-SrrRelease -ZipUrl $url -Path $zip -Invoke { param($u, $p) [IO.File]::WriteAllText($p, 'x') }
            Test-Path -LiteralPath $zip | Should -BeTrue
        } finally { Remove-TestDataPath $t }
    }
}

Describe 'T160-03 unpacking a release' {
    BeforeEach { $script:T = New-TestDataPath }
    AfterEach { Remove-TestDataPath $script:T }
    It 'T160-03 returns the top folder that holds SRRVRR.ps1' {
        $zip = Join-Path $T 'r.zip'; New-FixtureZip $zip
        $root = Expand-SrrRelease -ZipPath $zip -Destination (Join-Path $T 'out') -Tag 'v1.9.0'
        $root | Should -Be (Join-Path (Join-Path $T 'out') 'SRRVRR-1.9.0')
        Test-Path -LiteralPath (Join-Path $root 'modules\X.psm1') | Should -BeTrue
    }
    It 'T160-03 refuses a zip without SRRVRR.ps1' {
        $zip = Join-Path $T 'r.zip'; New-FixtureZip $zip -NoScript
        { Expand-SrrRelease -ZipPath $zip -Destination (Join-Path $T 'out') -Tag 'v1.9.0' } | Should -Throw '*no SRRVRR.ps1*'
    }
    It 'T160-03 refuses a zip whose VERSION is not the tag' {
        $zip = Join-Path $T 'r.zip'; New-FixtureZip $zip -Tag 'v1.9.0' -Version 'v1.8.0'
        { Expand-SrrRelease -ZipPath $zip -Destination (Join-Path $T 'out') -Tag 'v1.9.0' } | Should -Throw "*VERSION is 'v1.8.0', not v1.9.0*"
    }
    It 'T160-03 refuses an entry outside the destination (..\ or a drive) and writes nothing at all' {
        foreach ($evil in '..\evil.txt', '../evil.txt', 'SRRVRR-1.9.0/../../evil.txt', 'C:/evil.txt', '/evil.txt') {
            $zip = Join-Path $T 'r.zip'; New-FixtureZip $zip -ExtraEntries @($evil)
            $dest = Join-Path $T 'out'
            { Expand-SrrRelease -ZipPath $zip -Destination $dest -Tag 'v1.9.0' } | Should -Throw '*outside the install folder*' -Because $evil
            @(Get-ChildItem -LiteralPath $dest -Recurse -Force).Count | Should -Be 0 -Because "$evil is refused before anything is written"
            Test-Path -LiteralPath (Join-Path $T 'evil.txt') | Should -BeFalse
            Test-Path -LiteralPath 'C:\evil.txt' | Should -BeFalse
        }
    }
}

Describe 'T160-04 installing a release' {
    BeforeEach {
        $script:T = New-TestDataPath
        $script:Src = Join-Path $T 'src'
        Write-Text (Join-Path $Src 'SRRVRR.ps1') '# new script'
        Write-Text (Join-Path $Src 'VERSION') 'v1.9.0'
        Write-Text (Join-Path $Src 'modules\X.psm1') '# new module'
        Write-Text (Join-Path $Src 'SRRVRR.config.psd1') '@{ FromRelease = 1 }'   # would overwrite the owner's, if kept items were not skipped
        Write-Text (Join-Path $Src 'state\s.txt') 'from release'
        $script:Dst = Join-Path $T 'app'
        Write-Text (Join-Path $Dst 'SRRVRR.ps1') '# old script'
        Write-Text (Join-Path $Dst 'VERSION') 'v1.5.1'
        Write-Text (Join-Path $Dst 'extra.txt') 'mine'
        Write-Text (Join-Path $Dst 'SRRVRR.config.psd1') "@{ Role = 'Workstation' }"
        Write-Text (Join-Path $Dst 'state\history.bin') 'history'
        Write-Text (Join-Path $Dst 'logs\srrvrr.log') 'log'
        Write-Text (Join-Path $Dst 'lib\x.dll') 'lib'
        foreach ($n in 'v1.0.0-20260101-000000', 'v1.1.0-20260201-000000', 'v1.2.0-20260301-000000', 'v1.3.0-20260401-000000') {
            Write-Text (Join-Path $Dst "backup\$n\SRRVRR.ps1") $n
        }
        $script:Kept = 'SRRVRR.config.psd1', 'state\history.bin', 'logs\srrvrr.log', 'lib\x.dll', 'extra.txt'
        $script:Before = @{}; foreach ($k in $Kept) { $Before[$k] = Get-Hash (Join-Path $Dst $k) }
    }
    AfterEach { Remove-TestDataPath $script:T }
    It 'T160-04 never writes the kept items, backs the old files up, checks every hash and keeps 3 backups' {
        $r = Install-SrrRelease -Source $Src -Folder $Dst -Clock $Clock
        foreach ($k in $Kept) { Get-Hash (Join-Path $Dst $k) | Should -Be $Before[$k] -Because $k }
        Test-Path -LiteralPath (Join-Path $Dst 'state\s.txt') | Should -BeFalse
        $r.Backup | Should -Be (Join-Path $Dst 'backup\v1.5.1-20261217-093015')
        [IO.File]::ReadAllText((Join-Path $r.Backup 'SRRVRR.ps1')) | Should -Be '# old script'
        [IO.File]::ReadAllText((Join-Path $r.Backup 'VERSION')) | Should -Be 'v1.5.1'
        foreach ($rel in 'SRRVRR.ps1', 'VERSION', 'modules\X.psm1') { Get-Hash (Join-Path $Dst $rel) | Should -Be (Get-Hash (Join-Path $Src $rel)) -Because $rel }
        $r.Version | Should -Be 'v1.9.0'
        $r.Copied | Should -Be 3
        @(Get-ChildItem -LiteralPath (Join-Path $Dst 'backup') -Directory).Count | Should -Be 3
        Test-Path -LiteralPath (Join-Path $Dst 'backup\v1.0.0-20260101-000000') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $Dst 'backup\v1.1.0-20260201-000000') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $Dst 'backup\v1.3.0-20260401-000000') | Should -BeTrue
    }
    It 'T160-04 a copy that does not match throws naming the file and the backup, and leaves the old backups alone' {
        $dstRoot = $Dst
        $bad = { param($p) if ($p.StartsWith($dstRoot, [StringComparison]::OrdinalIgnoreCase) -and $p -like '*modules*X.psm1') { 'CORRUPT' } else { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash } }.GetNewClosure()
        $err = $null
        try { Install-SrrRelease -Source $Src -Folder $Dst -Clock $Clock -HashFile $bad } catch { $err = $_.Exception.Message }
        $err | Should -Match 'modules\\X\.psm1'
        $err | Should -Match ([regex]::Escape((Join-Path $Dst 'backup\v1.5.1-20261217-093015')))
        [IO.File]::ReadAllText((Join-Path $Dst 'backup\v1.5.1-20261217-093015\SRRVRR.ps1')) | Should -Be '# old script'
        foreach ($k in $Kept) { Get-Hash (Join-Path $Dst $k) | Should -Be $Before[$k] -Because $k }
        @(Get-ChildItem -LiteralPath (Join-Path $Dst 'backup') -Directory).Count | Should -Be 5
        # VERSION goes last, so a stopped install still says the old version and the next Start installs again
        [IO.File]::ReadAllText((Join-Path $Dst 'VERSION')) | Should -Be 'v1.5.1'
        [IO.File]::ReadAllText((Join-Path $Dst 'SRRVRR.ps1')) | Should -Be '# old script'
    }
    It 'T160-04 a release with no SRRVRR.ps1 installs nothing' {
        Remove-Item -LiteralPath (Join-Path $Src 'SRRVRR.ps1')
        { Install-SrrRelease -Source $Src -Folder $Dst -Clock $Clock } | Should -Throw '*no SRRVRR.ps1*'
        [IO.File]::ReadAllText((Join-Path $Dst 'SRRVRR.ps1')) | Should -Be '# old script'
    }
}

Describe 'T160-05 status' {
    BeforeEach { $script:F = New-Install }
    AfterEach { Remove-TestDataPath $script:F }
    It 'T160-05 no answer and no process is stopped' {
        $s = Get-SrrControlStatus -Folder $F -Http $NoAnswer -Processes $NoProcesses
        $s.State | Should -Be 'stopped'
        $s.Text | Should -Be 'Stopped (v1.5.1 installed)'
    }
    It 'T160-05 an answer and a process of this folder is running, with version, role and port in the text' {
        $s = Get-SrrControlStatus -Folder $F -Http $Answer -Processes $Mine
        $s.State | Should -Be 'running'
        $s.Text | Should -Be 'Running v1.5.1 (Workstation) on port 8191'
        $s.Answering | Should -BeTrue
    }
    It 'T160-05 a process that does not answer yet is running, and the text says it is starting' {
        $s = Get-SrrControlStatus -Folder $F -Http $NoAnswer -Processes $Mine
        $s.State | Should -Be 'running'
        $s.Answering | Should -BeFalse
        $s.Text | Should -Match 'Starting'
    }
    It 'T160-05 an answer without a process of this folder is another copy, named by its port' {
        $s = Get-SrrControlStatus -Folder $F -Http $Answer -Processes $NoProcesses
        $s.State | Should -Be 'other'
        $s.Text | Should -Be 'Another SRRVRR copy answers on port 8191'
    }
    It 'T160-05 a Server settings file gives the role Server; a missing one gives the defaults' {
        $g = New-Install -Role 'Server'
        try { (Get-SrrControlStatus -Folder $g -Http $Answer -Processes $Mine).Role | Should -Be 'Server' } finally { Remove-TestDataPath $g }
        $h = New-TestDataPath
        try { $d = Get-SrrControlStatus -Folder $h -Http $NoAnswer -Processes $NoProcesses; $d.Role | Should -Be 'Server'; $d.Port | Should -Be 8099 } finally { Remove-TestDataPath $h }
    }
    It 'T160-05 a settings file that cannot be used is reported, not thrown' {
        Write-Text (Join-Path $F 'SRRVRR.config.psd1') '@{ Port = '
        $s = Get-SrrControlStatus -Folder $F -Http $Answer -Processes $Mine
        $s.Problem | Should -BeTrue
        $s.Text | Should -Match "settings file can't be used"
    }
    It 'T160-05 the status asks http://localhost:<port>/stats, which SRRVRR answers with and without administrator' {
        # Without administrator SRRVRR listens on http://localhost:<port>/ only, and Windows refuses a request for 127.0.0.1.
        $text = [regex]::Match([IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\ControlApp.psm1')), '(?s)function Read-SrrStats \{.*?\r?\n\}').Value
        $text | Should -Match ([regex]::Escape('Create(''http://localhost:'' + $Port + ''/stats'')'))
        $text | Should -Not -Match '127\.0\.0\.1'
    }
}

Describe 'T160-06 Start' {
    BeforeEach {
        $Log = New-Object System.Collections.Generic.List[string]
        $Calls = New-Object System.Collections.Generic.List[string]
        $Pct = New-Object System.Collections.Generic.List[int]
        # State the fakes share: launching makes the copy appear and answer.
        $Up = @{ Value = $false }
        $LogB = { param($l) $Log.Add($l) }.GetNewClosure()
        $PctB = { param($p) $Pct.Add($p) }.GetNewClosure()
        $LaunchB = { $Calls.Add('launch'); $Up.Value = $true }.GetNewClosure()
        $HttpB = { param($port) if ($Up.Value) { [pscustomobject]@{ version = 'v1.9.0' } } }.GetNewClosure()
        $ProcB = { if ($Up.Value) { @([pscustomobject]@{ ProcessId = 1; CommandLine = 'x' }) } else { @() } }.GetNewClosure()
        $Zip = Join-Path (New-TestDataPath) 'r.zip'
        New-FixtureZip $Zip -Tag 'v1.9.0'
        $Rel = @{
            Latest = { $Calls.Add('latest'); @{ Tag = 'v1.9.0'; ZipUrl = 'https://github.com/nscarritt/SRRVRR/archive/refs/tags/v1.9.0.zip' } }.GetNewClosure()
            Download = { param($url, $path) $Calls.Add('download'); Copy-Item -LiteralPath $Zip -Destination $path }.GetNewClosure()
        }
        $F = New-Install
        $Common = @{ Clock = $Clock; Log = $LogB; Progress = $PctB; Launch = $LaunchB; Http = $HttpB; Processes = $ProcB; TimeoutSec = 3 }
    }
    AfterEach { Remove-TestDataPath $F; Remove-TestDataPath (Split-Path -Parent $Zip) }
    It 'T160-06 a Workstation with a newer release installs it, then launches' {
        $r = Invoke-SrrControlStart -Folder $F -Release $Rel @Common
        $r | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,download,launch'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.9.0'
        Test-Path -LiteralPath (Join-Path $F 'modules\X.psm1') | Should -BeTrue
        [IO.File]::ReadAllText((Join-Path $F 'SRRVRR.config.psd1')) | Should -Match "Role = 'Workstation'"
        @(Get-ChildItem -LiteralPath (Join-Path $F 'backup') -Directory).Count | Should -Be 1
        ($Log -join "`n") | Should -Match 'newer release is out: v1.9.0'
        ($Log -join "`n") | Should -Match 'previous files are saved in'
        $Pct[-1] | Should -Be 100
    }
    It 'T160-06 the same release launches without installing' {
        $same = @{ Latest = { $Calls.Add('latest'); @{ Tag = 'v1.5.1'; ZipUrl = 'https://github.com/nscarritt/SRRVRR/archive/refs/tags/v1.5.1.zip' } }.GetNewClosure(); Download = { $Calls.Add('download') }.GetNewClosure() }
        Invoke-SrrControlStart -Folder $F -Release $same @Common | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,launch'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
    }
    It 'T160-06 a failing release check is logged and Start goes on with the installed version' {
        $broken = @{ Latest = { $Calls.Add('latest'); throw "Couldn't ask GitHub for the newest release: offline" }.GetNewClosure(); Download = { $Calls.Add('download') }.GetNewClosure() }
        Invoke-SrrControlStart -Folder $F -Release $broken @Common | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,launch'
        ($Log -join "`n") | Should -Match 'update was skipped: .*offline'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
    }
    It 'T160-06 a download that fails or a zip that is refused is logged and Start goes on' {
        $noDl = @{ Latest = $Rel.Latest; Download = { throw 'Couldn''t download the release: reset' } }
        Invoke-SrrControlStart -Folder $F -Release $noDl @Common | Should -Be 'started'
        ($Log -join "`n") | Should -Match 'update was skipped: .*reset'
        $Up.Value = $false; $Calls.Clear(); $Log.Clear()
        New-FixtureZip $Zip -Tag 'v1.9.0' -Version 'v1.8.0'
        Invoke-SrrControlStart -Folder $F -Release $Rel @Common | Should -Be 'started'
        ($Log -join "`n") | Should -Match 'update was skipped: .*VERSION'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
    }
    It 'T160-06 -NoUpdate never asks for the release' {
        Invoke-SrrControlStart -Folder $F -Release $Rel -NoUpdate @Common | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'launch'
    }
    It 'T160-06 a copy with no release version (a checkout) is not updated' {
        Remove-Item -LiteralPath (Join-Path $F 'VERSION')
        Invoke-SrrControlStart -Folder $F -Release $Rel @Common | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'launch'
        ($Log -join "`n") | Should -Match 'not updated'
    }
    It 'T160-06 the Server role never calls the release check, even with a newer release out' {
        $s = New-Install -Role 'Server'
        try {
            Invoke-SrrControlStart -Folder $s -Release $Rel @Common | Should -Be 'started'
            ($Calls -join ',') | Should -Be 'launch'
            Get-SrrInstalledVersion -Folder $s | Should -Be 'v1.5.1'
        } finally { Remove-TestDataPath $s }
    }
    It 'T160-06 a copy that is already running says so and does not launch' {
        $Up.Value = $true
        Invoke-SrrControlStart -Folder $F -Release $Rel @Common | Should -Be 'already running'
        $Calls.Count | Should -Be 0
        ($Log -join "`n") | Should -Match 'already running'
    }
    It 'T160-06 another copy on the port says so and neither updates nor launches' {
        $other = $Common.Clone(); $other.Processes = $NoProcesses; $other.Http = $Answer
        Invoke-SrrControlStart -Folder $F -Release $Rel @other | Should -Be 'other copy'
        $Calls.Count | Should -Be 0
        ($Log -join "`n") | Should -Match 'Another SRRVRR copy .* answers on port 8191'
        ($Log -join "`n") | Should -Match 'second copy was not started'
    }
    It 'T160-06 a launch that never answers times out' {
        $never = $Common.Clone(); $never.Launch = { $Calls.Add('launch') }.GetNewClosure(); $never.TimeoutSec = 1
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Invoke-SrrControlStart -Folder $F -NoUpdate @never | Should -Be 'timed out'
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 6
        ($Calls -join ',') | Should -Be 'launch'
    }
    It 'T160-06 an install that fails part way is logged with the backup path, and Start goes on' {
        # The folder's modules path is a file, so copying modules\X.psm1 fails after the backup was made.
        Write-Text (Join-Path $F 'modules') 'a file where a folder belongs'
        Invoke-SrrControlStart -Folder $F -Release $Rel @Common | Should -Be 'started'
        ($Log -join "`n") | Should -Match 'update failed: .*backup'
        ($Calls -join ',') | Should -Be 'latest,download,launch'
    }
    It 'T160-06 a launch that throws is a failure, not an exception' {
        $boom = $Common.Clone(); $boom.Launch = { throw 'no such file' }
        Invoke-SrrControlStart -Folder $F -NoUpdate @boom | Should -Be 'failed: no such file'
    }
    It 'T160-06 the update notice is the newer tag on a Workstation, and $null for the same release, a Server, a checkout or a failed check' {
        $newer = { @{ Tag = 'v1.9.0' } }; $same = { @{ Tag = 'v1.5.1' } }
        Get-SrrControlUpdate -Folder $F -Latest $newer | Should -Be 'v1.9.0'
        Get-SrrControlUpdate -Folder $F -Latest $same | Should -BeNullOrEmpty
        Get-SrrControlUpdate -Folder $F -Latest { throw 'offline' } | Should -BeNullOrEmpty
        $s = New-Install -Role 'Server'
        try { Get-SrrControlUpdate -Folder $s -Latest $newer | Should -BeNullOrEmpty } finally { Remove-TestDataPath $s }
        Remove-Item -LiteralPath (Join-Path $F 'VERSION')
        Get-SrrControlUpdate -Folder $F -Latest $newer | Should -BeNullOrEmpty
    }
    It 'T160-06 the temporary download folder is removed' {
        $temp = [IO.Path]::GetTempPath()
        $before = @(Get-ChildItem -LiteralPath $temp -Directory -Filter 'srrvrr-update-*' -ErrorAction SilentlyContinue).Count
        Invoke-SrrControlStart -Folder $F -Release $Rel @Common | Should -Be 'started'
        @(Get-ChildItem -LiteralPath $temp -Directory -Filter 'srrvrr-update-*' -ErrorAction SilentlyContinue).Count | Should -Be $before
    }
}

Describe 'T160-07 Stop and Restart' {
    BeforeEach {
        $Log = New-Object System.Collections.Generic.List[string]
        $Calls = New-Object System.Collections.Generic.List[string]
        $F = New-Install
        $Left = @{ Value = 2 }   # the process list answers "running" this many times, then empty
        $GoesAway = { if ($Left.Value -gt 0) { $Left.Value--; @([pscustomobject]@{ ProcessId = 1; CommandLine = 'x' }) } else { @() } }.GetNewClosure()
        $RunB = { $Calls.Add('stop'); @('Stopped SRRVRR: it saved and closed.', '') }.GetNewClosure()
        $LogB = { param($l) $Log.Add($l) }.GetNewClosure()
    }
    AfterEach { Remove-TestDataPath $F }
    It 'T160-07 a running copy that goes away is stopped, and the stop command''s lines are logged' {
        Invoke-SrrControlStop -Folder $F -Run $RunB -Processes $GoesAway -Log $LogB | Should -Be 'stopped'
        ($Calls -join ',') | Should -Be 'stop'
        $Log | Should -Contain 'Stopped SRRVRR: it saved and closed.'
    }
    It 'T160-07 a copy that never goes away times out' {
        $stays = { @([pscustomobject]@{ ProcessId = 1; CommandLine = 'x' }) }
        Invoke-SrrControlStop -Folder $F -Run $RunB -Processes $stays -TimeoutSec 1 -Log $LogB | Should -Be 'timed out'
    }
    It 'T160-07 nothing running is not running, and the stop command is not run' {
        Invoke-SrrControlStop -Folder $F -Run $RunB -Processes $NoProcesses -Log $LogB | Should -Be 'not running'
        $Calls.Count | Should -Be 0
    }
    It 'T160-07 a stop command that throws is a failure' {
        Invoke-SrrControlStop -Folder $F -Run { throw 'denied' } -Processes $Mine | Should -Be 'failed: denied'
    }
    It 'T160-07 Restart stops, then starts through the release check' {
        $up = @{ Value = $false }
        $proc = { if ($up.Value) { @([pscustomobject]@{ ProcessId = 2; CommandLine = 'x' }) } elseif ($Left.Value -gt 0) { $Left.Value--; @([pscustomobject]@{ ProcessId = 1; CommandLine = 'x' }) } else { @() } }.GetNewClosure()
        $launch = { $Calls.Add('launch'); $up.Value = $true }.GetNewClosure()
        $http = { param($p) if ($up.Value) { [pscustomobject]@{ version = 'v1.5.1' } } }.GetNewClosure()
        $rel = @{ Latest = { $Calls.Add('latest'); @{ Tag = 'v1.5.1'; ZipUrl = 'x' } }.GetNewClosure(); Download = { $Calls.Add('download') }.GetNewClosure() }
        $r = Invoke-SrrControlRestart -Folder $F -Clock $Clock -Run $RunB -Launch $launch -Http $http -Processes $proc -Release $rel -Log $LogB -StartTimeoutSec 3
        $r | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,stop,launch'
    }
    It 'T160-07 Restart returns Stop''s result when Stop times out, and does not start' {
        $stays = { @([pscustomobject]@{ ProcessId = 1; CommandLine = 'x' }) }
        $launch = { $Calls.Add('launch') }.GetNewClosure()
        Invoke-SrrControlRestart -Folder $F -Clock $Clock -Run $RunB -Launch $launch -Processes $stays -StopTimeoutSec 1 | Should -Be 'timed out'
        $Calls -notcontains 'launch' | Should -BeTrue
    }
    It 'T160-07 Restart of a copy that is not running just starts it' {
        $up = @{ Value = $false }
        $launch = { $Calls.Add('launch'); $up.Value = $true }.GetNewClosure()
        $proc = { if ($up.Value) { @([pscustomobject]@{ ProcessId = 2; CommandLine = 'x' }) } else { @() } }.GetNewClosure()
        $http = { param($p) if ($up.Value) { [pscustomobject]@{ version = 'v1.5.1' } } }.GetNewClosure()
        $rel = @{ Latest = { @{ Tag = 'v1.5.1'; ZipUrl = 'x' } } }
        Invoke-SrrControlRestart -Folder $F -Clock $Clock -Run $RunB -Launch $launch -Http $http -Processes $proc -Release $rel -StartTimeoutSec 3 | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'launch'
    }
}

Describe 'T160-09 the window script, the README and the shortcuts' {
    BeforeAll { $script:Script = Join-Path (Get-RepoRoot) 'SRRVRR Control.ps1' }
    It 'T160-09 SRRVRR Control.ps1 parses, is ASCII, and imports only modules\ControlApp.psm1 by full path' {
        $ast = Get-ScriptAst $Script
        $text = [IO.File]::ReadAllText($Script)
        foreach ($i in @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Import-Module' }, $true))) { $i.Extent.Text | Should -Match 'modules' }
        $text | Should -Match 'modules\\ControlApp\.psm1'
        @([IO.File]::ReadAllBytes($Script) | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        $text | Should -Not -Match 'PSModulePath'
        @([regex]::Matches($text, "(?i)Import-Module[^\r\n]*")) | ForEach-Object { $_.Value | Should -Not -Match '(?i)modules\\(?!ControlApp)' }
    }
    It 'T160-09 SRRVRR Control.ps1 does the work in a background runspace on a timer and has a -NoElevate switch' {
        $text = [IO.File]::ReadAllText($Script)
        $text | Should -Match 'RunspaceFactory'
        $text | Should -Match '\[switch\]\$NoElevate'
        $text | Should -Match 'Forms\.Timer'
        # After Start or Restart the release is checked again (it may just be installed).
        $done = [regex]::Match($text, "(?s)'done'\s*\{.*?\r?\n\s{16}\}").Value
        $done | Should -Match "Action -in 'start', 'restart'"
        $done | Should -Match ([regex]::Escape('$ui.UpdateWatch = $null'))
    }
    It 'T160-09 the README has SRRVRR Control and Recovery sections that name Create-Shortcuts.ps1 and the settings-file backup' {
        $readme = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'README.md'))
        $readme | Should -Match '(?m)^## SRRVRR Control\s*$'
        $readme | Should -Match '(?m)^## Recovery\s*$'
        $recovery = ($readme -split '(?m)^## Recovery\s*$')[1]; $recovery = ($recovery -split '(?m)^## ')[0]
        $recovery | Should -Match 'Create-Shortcuts\.ps1'
        $recovery | Should -Match 'SRRVRR\.config\.psd1'
        $recovery | Should -Match '(?i)private window'
        $readme | Should -Match '\(#srrvrr-control\)'
        $readme | Should -Match '\(#recovery\)'
    }
    It 'T160-09 Create-Shortcuts.ps1 -WhatIf lists 3 shortcuts, SRRVRR Control among them' {
        $out = & (Join-Path (Get-RepoRoot) 'Create-Shortcuts.ps1') -Desktop -WhatIf 6>&1 | Out-String
        $out | Should -Match 'SRRVRR Control\.lnk'
        @([regex]::Matches($out, '\.lnk\s+->')).Count | Should -Be 3
        $out | Should -Match 'nothing was written'
    }
}

Describe 'T183-01 the status' {
    AfterEach { Remove-TestDataPath $script:F }
    It 'T183-01 a stopped copy names the installed version, and plain Stopped when there is none' {
        $script:F = New-Install -Version 'v1.6.0'
        $s = Get-SrrControlStatus -Folder $F -Http $NoAnswer -Processes $NoProcesses
        $s.Text | Should -Be 'Stopped (v1.6.0 installed)'
        $s.Installed | Should -Be 'v1.6.0'
        Remove-Item -LiteralPath (Join-Path $F 'VERSION')
        $s = Get-SrrControlStatus -Folder $F -Http $NoAnswer -Processes $NoProcesses
        $s.Text | Should -Be 'Stopped'
        $s.Installed | Should -BeNullOrEmpty
    }
    It 'T183-01 the status counts the running games from /stats, and says no game only when the games were read' {
        $script:F = New-Install
        $stats = { param($more) $o = @{ version = 'v1.5.1'; ready = $true }; foreach ($k in $more.Keys) { $o[$k] = $more[$k] }; $doc = [pscustomobject]$o; { param($p) $doc }.GetNewClosure() }
        $game = [pscustomobject]@{ appId = 1 }
        $games = { param($more) (Get-SrrControlStatus -Folder $F -Http (& $stats $more) -Processes $Mine).Games }
        & $games @{ games = @($game, $game); gamesOk = $true } | Should -Be 2
        & $games @{ games = @($game); gamesOk = $false } | Should -Be 1 -Because 'a listed game is running whatever the flag says'
        & $games @{ games = @(); gamesOk = $true } | Should -Be 0
        & $games @{ gamesOk = $true } | Should -Be 0
        & $games @{ games = @(); gamesOk = $false } | Should -BeNullOrEmpty -Because 'a failed or not yet run game pass'
        & $games @{ games = @() } | Should -BeNullOrEmpty -Because 'a copy with no gamesOk cannot be trusted'
        & $games @{ games = @(); gamesOk = 'false' } | Should -BeNullOrEmpty
        & $games @{ ready = $false; gamesOk = $true } | Should -BeNullOrEmpty
        (Get-SrrControlStatus -Folder $F -Http $NoAnswer -Processes $Mine).Games | Should -BeNullOrEmpty
    }
}

Describe 'T183-02 the version line' {
    It 'T183-02 says newest, out, waiting for a game, could not check, or nothing' {
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest 'v1.6.0' -Checked $true -Action 'none' | Should -Be 'v1.6.0 is the newest release'
        Get-SrrControlVersionLine -Installed 'v1.6.1' -Newest 'v1.6.0' -Checked $true -Action 'none' | Should -Be 'v1.6.1 is the newest release'
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest 'v1.6.1' -Checked $true -Action 'none' | Should -Be 'v1.6.1 is out (installed v1.6.0)'
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest 'v1.6.1' -Checked $true -Action 'install' | Should -Be 'v1.6.1 is out (installed v1.6.0)'
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest 'v1.6.1' -Checked $true -Action 'wait for game' | Should -Be 'v1.6.1 is out: it installs when your game has closed'
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest $null -Checked $true -Action 'none' | Should -Be "Couldn't check GitHub for a newer release"
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest $null -Checked $false -Action 'none' | Should -Be ''
        Get-SrrControlVersionLine -Installed $null -Newest 'v1.6.1' -Checked $true -Action 'none' | Should -Be ''
    }
    It 'T183-02 says a release could not be installed automatically, until it is installed' {
        Get-SrrControlVersionLine -Installed 'v1.6.0' -Newest 'v1.6.1' -Checked $true -Action 'none' -Failed $true | Should -Be "v1.6.1 couldn't be installed automatically: press Restart to try again"
        Get-SrrControlVersionLine -Installed 'v1.6.1' -Newest 'v1.6.1' -Checked $true -Action 'none' -Failed $true | Should -Be 'v1.6.1 is the newest release'
    }
}

Describe 'T183-03 the release check' {
    AfterEach { Remove-TestDataPath $script:F }
    It 'T183-03 answers for both roles, with no tag when the check fails, and not at all without a release version' {
        $newer = { @{ Tag = 'v1.9.0' } }
        $script:F = New-Install
        (Get-SrrControlRelease -Folder $F -Latest $newer).Tag | Should -Be 'v1.9.0'
        $failed = Get-SrrControlRelease -Folder $F -Latest { throw 'offline' }
        $failed | Should -Not -BeNullOrEmpty
        $failed.Tag | Should -BeNullOrEmpty
        $s = New-Install -Role 'Server'
        try { (Get-SrrControlRelease -Folder $s -Latest $newer).Tag | Should -Be 'v1.9.0' } finally { Remove-TestDataPath $s }
        Remove-Item -LiteralPath (Join-Path $F 'VERSION')
        Get-SrrControlRelease -Folder $F -Latest { throw 'must not be asked' } | Should -BeNullOrEmpty
    }
}

Describe 'T183-04 Restart installs a newer release' {
    BeforeEach {
        $Calls = New-Object System.Collections.Generic.List[string]
        $Up = @{ Value = $true }
        $Zip = Join-Path (New-TestDataPath) 'r.zip'
        New-FixtureZip $Zip -Tag 'v1.9.0'
        $Rel = @{
            Latest = { $Calls.Add('latest'); @{ Tag = 'v1.9.0'; ZipUrl = 'https://github.com/nscarritt/SRRVRR/archive/refs/tags/v1.9.0.zip' } }.GetNewClosure()
            Download = { param($url, $path) $Calls.Add('download'); Copy-Item -LiteralPath $Zip -Destination $path }.GetNewClosure()
        }
        $Fakes = @{
            Clock = $Clock; Release = $Rel; StartTimeoutSec = 3
            Run = { $Calls.Add('stop'); $Up.Value = $false }.GetNewClosure()
            Launch = { $Calls.Add('launch'); $Up.Value = $true }.GetNewClosure()
            Http = { param($p) if ($Up.Value) { [pscustomobject]@{ version = 'v1.9.0'; ready = $true; gamesOk = $true; games = @() } } }.GetNewClosure()
            Processes = { if ($Up.Value) { @([pscustomobject]@{ ProcessId = 1; CommandLine = 'x' }) } else { @() } }.GetNewClosure()
        }
    }
    AfterEach { Remove-TestDataPath $script:F; Remove-TestDataPath (Split-Path -Parent $Zip) }
    It 'T183-17 an automatic restart looks for a game again after the download, and stops nothing if one started or the games are unknown' {
        $script:F = New-Install
        $log = New-Object System.Collections.Generic.List[string]
        $Fakes.Log = { param($l) $log.Add($l) }.GetNewClosure()
        $Downloaded = @{ Value = $false }
        $Fakes.Release = @{ Latest = $Rel.Latest; Download = { param($url, $path) $Calls.Add('download'); $Downloaded.Value = $true; Copy-Item -LiteralPath $Zip -Destination $path }.GetNewClosure() }
        foreach ($after in @(
                [pscustomobject]@{ version = 'v1.5.1'; ready = $true; gamesOk = $true; games = @(@{ name = 'Valheim' }) },
                [pscustomobject]@{ version = 'v1.5.1'; ready = $true; gamesOk = $false; games = @() })) {
            $Calls.Clear(); $log.Clear(); $Downloaded.Value = $false
            $Fakes.Http = { param($p) if ($Downloaded.Value) { $after } else { [pscustomobject]@{ version = 'v1.5.1'; ready = $true; gamesOk = $true; games = @() } } }.GetNewClosure()
            Invoke-SrrControlRestart -Folder $F -Automatic @Fakes | Should -Be 'waiting for game'
            ($Calls -join ',') | Should -Be 'latest,download'
            ($log -join "`n") | Should -Match 'was not stopped'
            Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
        }
        Test-SrrControlAutoFailed -Result 'waiting for game' -Installed 'v1.5.1' -Tag 'v1.9.0' | Should -BeFalse
        Test-SrrControlAutoFailed -Result 'not updated' -Installed 'v1.5.1' -Tag 'v1.9.0' | Should -BeTrue
        Test-SrrControlAutoFailed -Result 'started' -Installed 'v1.9.0' -Tag 'v1.9.0' | Should -BeFalse
    }
    It 'T183-04 a Workstation downloads and checks the newer release, then stops, installs it and starts' {
        $script:F = New-Install
        Invoke-SrrControlRestart -Folder $F @Fakes | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,download,stop,launch'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.9.0'
    }
    It 'T183-04 a Server restarts without looking for a release' {
        $script:F = New-Install -Role 'Server'
        Invoke-SrrControlRestart -Folder $F @Fakes | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'stop,launch'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
    }
    It 'T183-12 an automatic restart whose check or download fails, or that finds nothing newer, never stops SRRVRR' {
        $script:F = New-Install
        $log = New-Object System.Collections.Generic.List[string]
        $Fakes.Log = { param($l) $log.Add($l) }.GetNewClosure()
        $same = @{ Latest = { $Calls.Add('latest'); @{ Tag = 'v1.5.1'; ZipUrl = 'x' } }.GetNewClosure() }
        foreach ($c in @(
                @{ Release = @{ Latest = { $Calls.Add('latest'); throw 'offline' }.GetNewClosure() }; Expect = 'latest'; Why = 'offline' },
                @{ Release = @{ Latest = $Rel.Latest; Download = { $Calls.Add('download'); throw 'reset' }.GetNewClosure() }; Expect = 'latest,download'; Why = 'reset' },
                @{ Release = $same; Expect = 'latest'; Why = 'newest release' })) {
            $Calls.Clear(); $log.Clear(); $Fakes.Release = $c.Release
            Invoke-SrrControlRestart -Folder $F -Automatic @Fakes | Should -Be 'not updated' -Because $c.Why
            ($Calls -join ',') | Should -Be $c.Expect
            ($log -join "`n") | Should -Match $c.Why
            ($log -join "`n") | Should -Match 'was not stopped'
        }
    }
    It 'T183-12 an automatic restart installs and starts a running copy, and leaves a stopped one alone' {
        $script:F = New-Install
        $Up.Value = $false
        Invoke-SrrControlRestart -Folder $F -Automatic @Fakes | Should -Be 'not updated'
        $Calls.Count | Should -Be 0
        $Up.Value = $true
        Invoke-SrrControlRestart -Folder $F -Automatic @Fakes | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,download,stop,launch'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.9.0'
    }
    It 'T183-12 the button restarts with the installed version when the download fails, and logs why' {
        $script:F = New-Install
        $log = New-Object System.Collections.Generic.List[string]
        $Fakes.Log = { param($l) $log.Add($l) }.GetNewClosure()
        $Fakes.Release = @{ Latest = $Rel.Latest; Download = { $Calls.Add('download'); throw 'reset' }.GetNewClosure() }
        Invoke-SrrControlRestart -Folder $F @Fakes | Should -Be 'started'
        ($Calls -join ',') | Should -Be 'latest,download,stop,launch'
        ($log -join "`n") | Should -Match 'update was skipped: .*reset'
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
    }
    It 'T183-12 a Stop that fails after the download leaves no temporary folder and starts nothing' {
        $script:F = New-Install
        $temp = [IO.Path]::GetTempPath()
        $before = @(Get-ChildItem -LiteralPath $temp -Directory -Filter 'srrvrr-update-*').Count
        $Fakes.Run = { throw 'denied' }
        Invoke-SrrControlRestart -Folder $F @Fakes | Should -Be 'failed: denied'
        $Calls -notcontains 'launch' | Should -BeTrue
        @(Get-ChildItem -LiteralPath $temp -Directory -Filter 'srrvrr-update-*').Count | Should -Be $before
        Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1'
    }
    It 'T183-13 an install that fails part way puts the replaced files back and starts the old version' {
        foreach ($how in 'restart', 'automatic', 'start') {
            $script:F = New-Install
            $log = New-Object System.Collections.Generic.List[string]
            $a = $Fakes.Clone(); $a.Log = { param($l) $log.Add($l) }.GetNewClosure()
            $Calls.Clear(); $Up.Value = $how -ne 'start'
            # VERSION can be read but not written, so the copy fails after SRRVRR.ps1 was replaced.
            $held = [IO.File]::Open((Join-Path $F 'VERSION'), 'Open', 'Read', 'Read')
            try {
                $r = switch ($how) {
                    'restart' { Invoke-SrrControlRestart -Folder $F @a }
                    'automatic' { Invoke-SrrControlRestart -Folder $F -Automatic @a }
                    'start' { $a.Remove('Run'); $a.Remove('StartTimeoutSec'); Invoke-SrrControlStart -Folder $F -TimeoutSec 3 @a }
                }
            } finally { $held.Dispose() }
            $r | Should -Be 'started' -Because $how
            $Calls[-1] | Should -Be 'launch' -Because $how
            [IO.File]::ReadAllText((Join-Path $F 'SRRVRR.ps1')) | Should -Be '# old script' -Because $how
            Get-SrrInstalledVersion -Folder $F | Should -Be 'v1.5.1' -Because $how
            ($log -join "`n") | Should -Match 'update failed: ' -Because $how
            ($log -join "`n") | Should -Match 'previous files were put back .*SHA-256' -Because $how
            if ($how -ne 'start') { Remove-TestDataPath $F }
        }
    }
    It 'T183-13 when the files cannot be put back it says so, and still starts SRRVRR' {
        $script:F = New-Install
        $log = New-Object System.Collections.Generic.List[string]
        $Fakes.Log = { param($l) $log.Add($l) }.GetNewClosure()
        Write-Text (Join-Path $F 'modules') 'a file where a folder belongs'
        Mock -ModuleName ControlApp Restore-SrrRelease { throw "Couldn't put back SRRVRR.ps1" }
        Invoke-SrrControlRestart -Folder $F @Fakes | Should -Be 'started'
        ($log -join "`n") | Should -Match "Couldn't put back SRRVRR\.ps1"
        $Calls[-1] | Should -Be 'launch'
    }
}

Describe 'T183-15 whether an automatic restart installed the release' {
    It 'T183-15 needs both a started result and the tag, or newer, installed' {
        Test-SrrControlInstalled -Result 'started' -Installed 'v1.6.1' -Tag 'v1.6.1' | Should -BeTrue
        Test-SrrControlInstalled -Result 'started' -Installed 'v1.6.2' -Tag 'v1.6.1' | Should -BeTrue
        Test-SrrControlInstalled -Result 'started' -Installed 'v1.6.0' -Tag 'v1.6.1' | Should -BeFalse
        Test-SrrControlInstalled -Result 'timed out' -Installed 'v1.6.1' -Tag 'v1.6.1' | Should -BeFalse
        Test-SrrControlInstalled -Result 'not updated' -Installed 'v1.6.0' -Tag 'v1.6.1' | Should -BeFalse
        Test-SrrControlInstalled -Result 'started' -Installed $null -Tag 'v1.6.1' | Should -BeFalse
    }
}

Describe 'T183-14 putting the files back' {
    BeforeEach {
        $script:T = New-TestDataPath
        $script:Back = Join-Path $T 'backup'
        $script:Dst = Join-Path $T 'app'
        Write-Text (Join-Path $Back 'SRRVRR.ps1') '# old script'
        Write-Text (Join-Path $Back 'modules\X.psm1') '# old module'
        Write-Text (Join-Path $Dst 'SRRVRR.ps1') '# half new'
        Write-Text (Join-Path $Dst 'modules\X.psm1') '# new module'
    }
    AfterEach { Remove-TestDataPath $script:T }
    It 'T183-14 copies every backed-up file over the folder and checks its SHA-256' {
        Restore-SrrRelease -Backup $Back -Folder $Dst | Should -Be 2
        foreach ($rel in 'SRRVRR.ps1', 'modules\X.psm1') { Get-Hash (Join-Path $Dst $rel) | Should -Be (Get-Hash (Join-Path $Back $rel)) }
    }
    It 'T183-14 a file whose hash differs is named in the error, after the others were put back' {
        $dstRoot = $Dst
        $bad = { param($p) if ($p.StartsWith($dstRoot) -and $p -like '*X.psm1') { 'CORRUPT' } else { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash } }.GetNewClosure()
        { Restore-SrrRelease -Backup $Back -Folder $Dst -HashFile $bad } | Should -Throw '*modules\X.psm1*'
        [IO.File]::ReadAllText((Join-Path $Dst 'SRRVRR.ps1')) | Should -Be '# old script'
    }
    It 'T183-14 a file that already matches is not written, so a locked unchanged file is no failure' {
        Write-Text (Join-Path $Dst 'SRRVRR.ps1') '# old script'
        $held = [IO.File]::Open((Join-Path $Dst 'SRRVRR.ps1'), 'Open', 'Read', 'Read')
        try { Restore-SrrRelease -Backup $Back -Folder $Dst | Should -Be 2 } finally { $held.Dispose() }
    }
    It 'T183-14 an old backup that cannot be removed does not make a good install fail' {
        $src = Join-Path $T 'src'
        Write-Text (Join-Path $src 'SRRVRR.ps1') '# new script'
        Write-Text (Join-Path $src 'VERSION') 'v1.9.0'
        foreach ($n in 'v1.0.0-20260101-000000', 'v1.1.0-20260201-000000', 'v1.2.0-20260301-000000') { Write-Text (Join-Path $Dst "backup\$n\SRRVRR.ps1") $n }
        $held = [IO.File]::Open((Join-Path $Dst 'backup\v1.0.0-20260101-000000\SRRVRR.ps1'), 'Open', 'Read', 'Read')
        try { (Install-SrrRelease -Source $src -Folder $Dst -Clock $Clock).Version | Should -Be 'v1.9.0' } finally { $held.Dispose() }
    }
}

Describe 'T183-05 install by itself: the decision' {
    BeforeAll {
        $script:Ask = {
            param($Change)
            $a = @{ Role = 'Workstation'; State = 'running'; Installed = 'v1.6.0'; Newest = 'v1.6.1'; Games = 0; AnsweringSec = 120; QuietReads = 3 }
            foreach ($k in $Change.Keys) { $a[$k] = $Change[$k] }
            Get-SrrControlUpdateAction @a
        }
    }
    It 'T183-05 installs on a running Workstation with a newer release and no game' {
        & $Ask @{} | Should -Be 'install'
        & $Ask @{ Tried = 'v1.6.0' } | Should -Be 'install'
    }
    It 'T183-05 waits while a game is running' {
        & $Ask @{ Games = 1 } | Should -Be 'wait for game'
        & $Ask @{ Games = 3 } | Should -Be 'wait for game'
    }
    It 'T183-05 does nothing for a Server, a stopped or other copy, unknown games, no newer release or a tag already tried' {
        foreach ($c in @{ Role = 'Server' }, @{ Role = $null }, @{ State = 'stopped' }, @{ State = 'other' }, @{ Games = $null },
            @{ Installed = $null }, @{ Newest = $null }, @{ Newest = 'v1.6.0' }, @{ Newest = 'v1.5.0' }, @{ Newest = 'x' },
            @{ Tried = 'v1.6.1' }, @{ Tried = 'v1.6.1'; Games = 1 }, @{ Tried = @('v1.6.1', 'v1.7.0') },
            @{ AnsweringSec = 119 }, @{ AnsweringSec = 0 }, @{ QuietReads = 2 }, @{ QuietReads = 0 }) {
            & $Ask $c | Should -Be 'none' -Because (($c.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' ')
        }
        & $Ask @{ Games = 1; AnsweringSec = 0; QuietReads = 0 } | Should -Be 'wait for game' -Because 'a listed game needs no waiting to be believed'
        & $Ask @{ Tried = @('v1.6.0', $null) } | Should -Be 'install'
    }
    It 'T183-05 counts how long the copy has answered and how many reads in a row showed no game' {
        $quiet = @{ State = 'running'; Answering = $true; Games = 0 }
        $r = Update-SrrControlReadings -Previous $null -Status $quiet -Now 100
        $r.AnsweringSec | Should -Be 0; $r.QuietReads | Should -Be 1
        $r = Update-SrrControlReadings -Previous $r -Status $quiet -Now 103
        $r = Update-SrrControlReadings -Previous $r -Status $quiet -Now 221
        $r.AnsweringSec | Should -Be 121; $r.QuietReads | Should -Be 3
        foreach ($games in 1, $null) {
            $n = Update-SrrControlReadings -Previous $r -Status @{ State = 'running'; Answering = $true; Games = $games } -Now 224
            $n.QuietReads | Should -Be 0 -Because "games=$games"
            $n.AnsweringSec | Should -Be 124
        }
        foreach ($s in @{ State = 'running'; Answering = $false; Games = $null }, @{ State = 'stopped'; Answering = $false }, @{ State = 'other'; Answering = $true; Games = 0 }) {
            $n = Update-SrrControlReadings -Previous $r -Status $s -Now 224
            $n.AnsweringSec | Should -Be 0; $n.QuietReads | Should -Be 0
            (Update-SrrControlReadings -Previous $n -Status $quiet -Now 500).AnsweringSec | Should -Be 0 -Because 'the count starts again'
        }
    }
}

# The window itself, never shown: its background jobs are replaced by fakes that answer at once, OnShown is raised by
# hand and the message queue is pumped so the window's timer ticks.
Describe 'T183 the window' {
    BeforeAll {
        . (Join-Path (Get-RepoRoot) 'SRRVRR Control.ps1')
        Add-Type -AssemblyName System.Windows.Forms

        function Start-ControlJob([string]$Action, [string]$Folder, $Queue) {
            $w = $global:SrrFakeWindow
            $w.Actions.Add($Action)
            $isAction = $Action -in 'start', 'restart', 'autorestart', 'stop'
            if ($isAction -and $w.Installs) { $w.Installed = $w.Newest }
            $status = @{ State = $w.State; Role = $w.Role; Installed = $w.Installed; Games = $w.Games; Answering = ($w.State -ne 'stopped'); Text = 'fake' }
            $handle = [pscustomobject]@{ IsCompleted = $true }
            if ($Action -eq 'update' -and $w.HoldUpdate) { $w.Held = @{ Queue = $Queue; Handle = $handle }; $w.HoldUpdate = $false; $handle.IsCompleted = $false }
            elseif ($Action -eq 'update') { $Queue.Enqueue(@{ Kind = 'update'; Checked = $true; Tag = $w.Newest }) }
            else { $Queue.Enqueue(@{ Kind = 'status'; Status = $status }) }
            if ($isAction) { $Queue.Enqueue(@{ Kind = 'done'; Action = $Action; Result = $w.Result }) }
            $ps = [pscustomobject]@{}
            $ps | Add-Member -MemberType ScriptMethod -Name EndInvoke -Value { param($h) }
            [pscustomobject]@{ PS = $ps; Runspace = $null; Handle = $handle }
        }
        function Open-FakeWindow([switch]$RunStart) {
            # The window's clock: real seconds plus what a test adds.
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $form = New-ControlWindow -Folder $script:F -RunStart:$RunStart -Now { $watch.Elapsed.TotalSeconds + $global:SrrFakeWindow.Skip }.GetNewClosure()
            [void]$form.Handle
            $flags = [Reflection.BindingFlags]'Instance, NonPublic'
            [void][Windows.Forms.Form].GetMethod('OnShown', $flags).Invoke($form, @([EventArgs]::Empty))
            $form
        }
        # Pumps the timer for this long.
        function Step-Window([double]$Seconds) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            while ($sw.Elapsed.TotalSeconds -lt $Seconds) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
        }
        function Get-WindowText($Form, [type]$Type) { @($Form.Controls | Where-Object { $_ -is $Type } | ForEach-Object { $_.Text }) -join "`n" }
        function Measure-Restarts { @($global:SrrFakeWindow.Actions | Where-Object { $_ -eq 'autorestart' }).Count }
        # Lets the window see the copy, jumps past the 2 minutes, and gives it its reads.
        function Step-Settled([double]$Seconds = 8) { Step-Window 1; $global:SrrFakeWindow.Skip += 130; Step-Window $Seconds }
        function Push-Restart($Form) {
            $button = @($Form.Controls | Where-Object { $_ -is [Windows.Forms.FlowLayoutPanel] })[0].Controls | Where-Object { $_.Text -eq 'Restart' }
            [void][Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'Instance, NonPublic').Invoke($button, @([EventArgs]::Empty))
        }
    }
    BeforeEach {
        $script:F = New-Install -Version 'v1.6.0'
        $global:SrrFakeWindow = @{ Actions = (New-Object System.Collections.Generic.List[string]); State = 'running'; Role = 'Workstation'
            Installed = 'v1.6.0'; Games = 0; Newest = 'v1.6.1'; Result = 'started'; Skip = 0; Installs = $false; HoldUpdate = $false; Held = $null }
        $script:Form = $null
    }
    AfterEach {
        if ($script:Form) { $script:Form.Close(); $script:Form.Dispose() }
        Remove-TestDataPath $script:F
        Remove-Variable -Name SrrFakeWindow -Scope Global -ErrorAction SilentlyContinue
    }
    It 'T183-06 opened with -Start the window runs Start once, at once' {
        $global:SrrFakeWindow.State = 'stopped'
        $script:Form = Open-FakeWindow -RunStart
        $global:SrrFakeWindow.Actions[0] | Should -Be 'start'
        Step-Window 0.8
        @($global:SrrFakeWindow.Actions | Where-Object { $_ -eq 'start' }).Count | Should -Be 1
    }
    It 'T183-06 opened without -Start it presses nothing' {
        $global:SrrFakeWindow.State = 'stopped'
        $script:Form = Open-FakeWindow
        Step-Window 0.8
        @($global:SrrFakeWindow.Actions | Where-Object { $_ -in 'start', 'restart', 'stop' }).Count | Should -Be 0
    }
    It 'T183-06 the administrator relaunch passes -Start on' {
        $text = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'SRRVRR Control.ps1'))
        $text | Should -Match '\[switch\]\$Start\b'
        $relaunch = [regex]::Match($text, '(?s)# --- Administrator.*?Start-Process.*?\r?\n\s+\} catch').Value
        $relaunch | Should -Match "if \(\`$Start\) \{[^}]*' -Start'"
    }
    It 'T183-07 a newer release with no game is installed by an automatic restart, only after 2 minutes of answering' {
        $script:Form = Open-FakeWindow
        Step-Window 8
        Measure-Restarts | Should -Be 0 -Because 'the copy has not answered for 2 minutes yet'
        $global:SrrFakeWindow.Installs = $true
        $global:SrrFakeWindow.Skip += 130
        Step-Window 4
        Measure-Restarts | Should -Be 1
        Get-WindowText $script:Form ([Windows.Forms.TextBox]) | Should -Match ([regex]::Escape('v1.6.1 is out: installing it and restarting SRRVRR (no game is running).'))
        Get-WindowText $script:Form ([Windows.Forms.Label]) | Should -Match ([regex]::Escape('v1.6.1 is the newest release'))
    }
    It 'T183-07 while a game runs it says so and waits, then installs after 3 reads with no game' {
        $global:SrrFakeWindow.Games = 1
        $script:Form = Open-FakeWindow
        Step-Settled 4
        Measure-Restarts | Should -Be 0
        Get-WindowText $script:Form ([Windows.Forms.Label]) | Should -Match ([regex]::Escape('v1.6.1 is out: it installs when your game has closed'))
        $global:SrrFakeWindow.Games = 0
        Step-Window 4
        Measure-Restarts | Should -Be 0 -Because 'one or two reads are not enough'
        Step-Window 7
        Measure-Restarts | Should -Be 1
    }
    It 'T183-07 a stopped copy, another copy and a Server are left alone, and show the version' {
        foreach ($c in @{ State = 'stopped'; Role = 'Workstation' }, @{ State = 'other'; Role = 'Workstation' }, @{ State = 'running'; Role = 'Server' }) {
            $global:SrrFakeWindow.State = $c.State; $global:SrrFakeWindow.Role = $c.Role; $global:SrrFakeWindow.Actions.Clear()
            $script:Form = Open-FakeWindow
            Step-Settled
            Measure-Restarts | Should -Be 0 -Because "$($c.State) $($c.Role)"
            Get-WindowText $script:Form ([Windows.Forms.Label]) | Should -Match ([regex]::Escape('v1.6.1 is out (installed v1.6.0)'))
            $script:Form.Close(); $script:Form.Dispose(); $script:Form = $null
        }
    }
    It 'T183-07 a Start that did not install the release is not followed by an automatic restart' {
        $script:Form = Open-FakeWindow -RunStart
        Step-Settled
        Measure-Restarts | Should -Be 0
    }
    It 'T183-07 -Start on a copy that was already running still installs the newer release' {
        $global:SrrFakeWindow.Result = 'already running'
        $script:Form = Open-FakeWindow -RunStart
        Step-Settled
        Measure-Restarts | Should -Be 1
    }
    It 'T183-15 a release an automatic restart did not install is never tried again; a newer one is tried once; the button may always try' {
        foreach ($result in 'started', 'not updated') {
            $global:SrrFakeWindow.Result = $result; $global:SrrFakeWindow.Newest = 'v1.6.1'; $global:SrrFakeWindow.Actions.Clear()
            $script:Form = Open-FakeWindow
            Step-Settled
            Measure-Restarts | Should -Be 1 -Because $result
            foreach ($check in 1..3) { $global:SrrFakeWindow.Skip += 1800; Step-Settled }
            @($global:SrrFakeWindow.Actions | Where-Object { $_ -eq 'update' }).Count | Should -BeGreaterThan 3 -Because 'the 30-minute checks ran'
            Measure-Restarts | Should -Be 1 -Because $result
            Get-WindowText $script:Form ([Windows.Forms.Label]) | Should -Match ([regex]::Escape("v1.6.1 couldn't be installed automatically: press Restart to try again"))
            if ($result -eq 'started') {
                Push-Restart $script:Form; Step-Window 1
                @($global:SrrFakeWindow.Actions | Where-Object { $_ -eq 'restart' }).Count | Should -Be 1
                $global:SrrFakeWindow.Newest = 'v1.6.2'
                foreach ($check in 1..2) { $global:SrrFakeWindow.Skip += 1800; Step-Settled }
                Measure-Restarts | Should -Be 2
                Get-WindowText $script:Form ([Windows.Forms.Label]) | Should -Match ([regex]::Escape("v1.6.2 couldn't be installed automatically"))
            }
            $script:Form.Close(); $script:Form.Dispose(); $script:Form = $null
        }
    }
    It 'T183-16 a release check that was already running when an action started is ignored' {
        $global:SrrFakeWindow.HoldUpdate = $true
        $script:Form = Open-FakeWindow
        Step-Window 1
        Push-Restart $script:Form
        Step-Window 1
        # The old check answers now, with what GitHub said before the action.
        $held = $global:SrrFakeWindow.Held
        $held.Queue.Enqueue(@{ Kind = 'update'; Checked = $true; Tag = 'v1.6.0' })
        $held.Handle.IsCompleted = $true
        Step-Settled
        Measure-Restarts | Should -Be 0 -Because 'the release the button just did not install is still held'
        Get-WindowText $script:Form ([Windows.Forms.Label]) | Should -Match ([regex]::Escape('v1.6.1 is out (installed v1.6.0)'))
    }
}

Describe 'T183-08 the shortcuts and the README' {
    It 'T183-08 the SRRVRR shortcut runs SRRVRR Control with -Start in a hidden console; the other two are unchanged' {
        $root = Get-RepoRoot
        $lines = @(& (Join-Path $root 'Create-Shortcuts.ps1') -Desktop -WhatIf 6>&1 | Out-String -Width 4096 -Stream | Where-Object { $_ -match '\.lnk\s+->' })
        $lines.Count | Should -Be 3
        $main = @($lines | Where-Object { $_ -match '\\SRRVRR\.lnk' })
        $main.Count | Should -Be 1
        $main[0] | Should -Match 'powershell\.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "[^"]*SRRVRR Control\.ps1" -Start\s*$'
        @($lines | Where-Object { $_ -match 'SRRVRR Control\.lnk' })[0] | Should -Not -Match '-Start'
        @($lines | Where-Object { $_ -match 'Stop SRRVRR\.lnk' })[0] | Should -Match 'Stop SRRVRR\.bat\s*$'
        [IO.File]::ReadAllText((Join-Path $root 'Create-Shortcuts.ps1')) | Should -Match ([regex]::Escape('$lnk.IconLocation = "$icon,0"'))
    }
    It 'T183-08 the README says Restart installs releases too and the window updates by itself' {
        $readme = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'README.md'))
        $section = (($readme -split '(?m)^## SRRVRR Control\s*$')[1] -split '(?m)^## ')[0]
        $section | Should -Match 'installs it by itself'
        $section | Should -Match 'no game is running'
        $section | Should -Match 'Stopped \(v\d+\.\d+\.\d+ installed\)'
        $section | Should -Not -Match 'without the release check'
    }
}
