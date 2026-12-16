# FPS from RivaTuner (#141, test plan 6.29). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1') -Force

    # RivaTuner's shared memory as bytes (the measured layout): a header, then 256 slots of 12,416 bytes at 2,396,256.
    function New-RtssBytes {
        param(
            [int]$Version = 0x00020015, [object[]]$Slots = @(), [int]$Signature = 0x52545353, [int]$PerfOffset = 9344
        )
        $entry = 12416; $arrOff = 2396256; $count = 256
        $b = New-Object byte[] ($arrOff + $count * $entry)
        function Put([byte[]]$Dest, [int]$At, [uint32]$Value) { [Array]::Copy([BitConverter]::GetBytes($Value), 0, $Dest, $At, 4) }
        Put $b 0 ([uint32]($Signature -band 0xFFFFFFFF)); Put $b 4 ([uint32]$Version); Put $b 8 ([uint32]$entry)
        Put $b 12 ([uint32]$arrOff); Put $b 16 ([uint32]$count); Put $b 76 ([uint32]$PerfOffset)
        $i = 0
        foreach ($s in $Slots) {
            $o = $arrOff + $i * $entry
            Put $b $o ([uint32]$s.Pid)
            $nameBytes = [Text.Encoding]::ASCII.GetBytes([string]$s.Name)
            [Array]::Copy($nameBytes, 0, $b, $o + 4, [math]::Min($nameBytes.Length, 259))
            Put $b ($o + 264) ([uint32]$s.Api); Put $b ($o + 268) ([uint32]$s.Time0); Put $b ($o + 272) ([uint32]$s.Time1)
            Put $b ($o + 276) ([uint32]$s.Frames); Put $b ($o + 280) ([uint32]$s.FrameTimeUs)
            if ($s.Ring) { for ($k = 0; $k -lt [math]::Min(1024, $s.Ring.Length); $k++) { Put $b ($o + 924 + 4 * $k) ([uint32]$s.Ring[$k]) } }
            Put $b ($o + 5020) ([uint32]$s.RingPos)
            Put $b ($o + 9224) ([uint32]$s.ResX); Put $b ($o + 9228) ([uint32]$s.ResY)
            $i++
        }
        , $b
    }
    # A reader over a byte array held in a box, so a test can change the bytes between calls.
    function New-BoxReader([hashtable]$Box) {
        { param([long]$Offset, [int]$Count)
            $d = $Box.Bytes
            if ($null -eq $d -or $Offset -lt 0 -or $Offset + $Count -gt $d.Length) { return $null }
            $r = New-Object byte[] $Count
            [Array]::Copy($d, $Offset, $r, 0, $Count)
            , $r
        }.GetNewClosure()
    }
    function New-GameSlot([int]$ProcId = 4100, [uint32]$Frames = 82, [uint32]$Time1 = 11000) {
        @{ Pid = $ProcId; Name = 'game.exe'; Api = 7; Time0 = 10000; Time1 = $Time1; Frames = $Frames; FrameTimeUs = 12070
           Ring = [uint32[]]@(); RingPos = 0; ResX = 3440; ResY = 1440 }
    }
    # A slot as Read-RtssSlot gives it, for feeding Update-FpsWindow: the first $Filled ring entries set, RingPos after them.
    function New-WindowSlot([uint32[]]$Ring, [int]$RingPos, [int]$ProcId = 4100, [long]$Time1 = 1) {
        $full = New-Object 'uint32[]' 1024
        [Array]::Copy($Ring, $full, $Ring.Length)
        @{ Pid = $ProcId; Time1 = $Time1; Ring = $full; RingPos = $RingPos }
    }
    function New-FrameRing([int]$Fast, [int]$Slow, [uint32]$FastUs = 12000, [uint32]$SlowUs = 50000) {
        $r = New-Object 'System.Collections.Generic.List[uint32]'
        for ($i = 0; $i -lt $Fast; $i++) { $r.Add($FastUs) }
        for ($i = 0; $i -lt $Slow; $i++) { $r.Add($SlowUs) }
        , ([uint32[]]$r.ToArray())
    }
}

Describe 'T141-01 to T141-10 the read-only RivaTuner reader' {
    It 'T141-01 Read-RtssHeader on a v2.21 header' {
        $box = @{ Bytes = (New-RtssBytes) }
        $h = Read-RtssHeader -Read (New-BoxReader $box)
        $h.Version | Should -Be 0x00020015
        $h.EntrySize | Should -Be 12416
        $h.ArrOffset | Should -Be 2396256
        $h.ArrSize | Should -Be 256
    }
    It 'T141-02 Read-RtssHeader gives null for a dead signature, no signature, an old version and a per-process offset that is not 9344' {
        Read-RtssHeader -Read (New-BoxReader @{ Bytes = (New-RtssBytes -Signature 0xDEAD) }) | Should -BeNullOrEmpty
        Read-RtssHeader -Read (New-BoxReader @{ Bytes = (New-RtssBytes -Signature 0) }) | Should -BeNullOrEmpty
        Read-RtssHeader -Read (New-BoxReader @{ Bytes = (New-RtssBytes -Version 0x00020004) }) | Should -BeNullOrEmpty
        Read-RtssHeader -Read (New-BoxReader @{ Bytes = (New-RtssBytes -PerfOffset 9336) }) | Should -BeNullOrEmpty
        Read-RtssHeader -Read { param([long]$Offset, [int]$Count) $null } | Should -BeNullOrEmpty
    }
    It 'T141-03 Read-RtssSlot picks the game''s slot out of three' {
        $quiet1 = @{ Pid = 300; Name = 'a.exe'; Api = 7; Time0 = 0; Time1 = 0; Frames = 0; FrameTimeUs = 0; RingPos = 0; ResX = 0; ResY = 0 }
        $quiet2 = @{ Pid = 301; Name = 'b.exe'; Api = 7; Time0 = 5; Time1 = 5; Frames = 0; FrameTimeUs = 0; RingPos = 0; ResX = 0; ResY = 0 }
        $game = New-GameSlot
        $read = New-BoxReader @{ Bytes = (New-RtssBytes -Slots @($quiet1, $quiet2, $game)) }
        $header = Read-RtssHeader -Read $read
        $slot = Read-RtssSlot -Read $read -Header $header -Pids @(300, 301, 4100)
        $slot.Pid | Should -Be 4100
        $slot.Api | Should -Be 'D3D11'
        $slot.Frames | Should -Be 82
        $slot.ResX | Should -Be 3440
        Read-RtssSlot -Read $read -Header $header -Pids @(300, 301) | Should -BeNullOrEmpty
        # a hint finds it at once; a scan limited to the first two slots misses it, and one from slot 2 finds it
        (Read-RtssSlot -Read $read -Header $header -Pids @(4100) -Hint 2).Index | Should -Be 2
        Read-RtssSlot -Read $read -Header $header -Pids @(4100) -ScanFrom 0 -ScanCount 2 | Should -BeNullOrEmpty
        (Read-RtssSlot -Read $read -Header $header -Pids @(4100) -ScanFrom 2 -ScanCount 2).Pid | Should -Be 4100
    }
    It 'T141-04 Update-GameFps on a slot with 82 frames over 1,000 ms' {
        $read = New-BoxReader @{ Bytes = (New-RtssBytes -Slots @((New-GameSlot))) }
        $r = Update-GameFps -Fps @{} -AppId 892970 -Pids @(4100) -Reader $read -NowMs 1000
        $r.fpsState | Should -Be 'ok'
        $r.fps | Should -Be 82.0
        $r.frameMs | Should -Be 12.07
        $r.resX | Should -Be 3440
        $r.resY | Should -Be 1440
        $r.api | Should -Be 'D3D11'
        $r.low1 | Should -BeNullOrEmpty
    }
    It 'T141-05 Update-FpsWindow gives the 1% low for 2% slow frames and for 0.5% slow frames' {
        $w = New-FpsWindow
        Update-FpsWindow -Window $w -Slot (New-WindowSlot (New-FrameRing 980 20) 1000) -NowMs 1000 | Should -Be 20.0
        $w2 = New-FpsWindow
        Update-FpsWindow -Window $w2 -Slot (New-WindowSlot (New-FrameRing 995 5) 1000) -NowMs 1000 | Should -Be 83.3
        # The sorted 1% low is worked out at most every 2 s: a read 1 s later gives the cached figure, one 2 s later a fresh one.
        $w3 = New-FpsWindow
        Update-FpsWindow -Window $w3 -Slot (New-WindowSlot (New-FrameRing 980 20) 1000) -NowMs 1000 | Should -Be 20.0
        $more = New-FrameRing 1000 0
        Update-FpsWindow -Window $w3 -Slot (New-WindowSlot $more 1000 -Time1 2) -NowMs 2000 | Should -Be 20.0 -Because 'reused, 1 s after the last sort'
        $w3.LowMs | Should -Be 1000 -Because 'no new sort in between'
        Update-FpsWindow -Window $w3 -Slot (New-WindowSlot $more 1000 -Time1 2) -NowMs 3000 | Should -Be 20.0 -Because 'sorted again, the slow frames are still inside 60 s'
        $w3.LowMs | Should -Be 3000
        Update-FpsWindow -Window $w3 -Slot (New-WindowSlot $more 1000 -Time1 2) -NowMs 62000 | Should -BeNullOrEmpty -Because 'everything older than 60 s is dropped'
    }
    It 'T141-06 Update-FpsWindow gives null under 10 s of frames and drops entries older than 60 s' {
        $w = New-FpsWindow
        # 500 frames of 12 ms is 6 s: not enough yet
        Update-FpsWindow -Window $w -Slot (New-WindowSlot (New-FrameRing 500 0) 500) -NowMs 1000 | Should -BeNullOrEmpty
        # 500 more (12 s in all) at 5,000 ms: now shown
        $ring = New-FrameRing 1000 0
        Update-FpsWindow -Window $w -Slot (New-WindowSlot $ring 1000 -Time1 2) -NowMs 5000 | Should -Be 83.3
        $w.FrameUs.Count | Should -Be 1000
        $w.TotalUs | Should -Be 12000000 -Because 'the running sum follows the queue'
        # 70 s later with nothing new written (a paused game): the old entries are gone
        Update-FpsWindow -Window $w -Slot (New-WindowSlot $ring 1000 -Time1 2) -NowMs 75000 | Should -BeNullOrEmpty
        $w.FrameUs.Count | Should -Be 0
        $w.TotalUs | Should -Be 0
    }
    It 'T141-07 Update-FpsWindow with the ring wrapping, more than 1,024 new frames and a new process id' {
        # wrapping: position 1,020 -> 4 takes 8 entries
        $w = New-FpsWindow
        $w.RingPos = 1020; $w.Pid = 4100
        $ring = New-Object 'uint32[]' 1024
        for ($i = 0; $i -lt 1024; $i++) { $ring[$i] = 10000 }
        Update-FpsWindow -Window $w -Slot @{ Pid = 4100; Time1 = 2; Ring = $ring; RingPos = 4 } -NowMs 1000 | Out-Null
        $w.FrameUs.Count | Should -Be 8
        $w.ReadMs.Count | Should -Be 8
        $w.RingPos | Should -Be 4
        # more than the ring holds since the last read (the ring's 10 s is shorter than the 20 s gap): the whole ring
        $w2 = New-FpsWindow
        $w2.RingPos = 100; $w2.Pid = 4100; $w2.Time1 = 1; $w2.LastMs = 1000
        Update-FpsWindow -Window $w2 -Slot @{ Pid = 4100; Time1 = 2; Ring = $ring; RingPos = 100 } -NowMs 21000 | Out-Null
        $w2.FrameUs.Count | Should -Be 1024
        # a new process id resets the window and takes the whole ring
        $w3 = New-FpsWindow
        $w3.RingPos = 7; $w3.Pid = 999
        $w3.ReadMs.Enqueue(900); $w3.FrameUs.Enqueue(5); $w3.TotalUs = 5
        Update-FpsWindow -Window $w3 -Slot @{ Pid = 4100; Time1 = 2; Ring = $ring; RingPos = 7 } -NowMs 1000 | Out-Null
        $w3.FrameUs.Count | Should -Be 1024
        $w3.TotalUs | Should -Be (1024 * 10000) -Because 'the old entry is gone from the sum too'
        $w3.Pid | Should -Be 4100
    }
    It 'T141-08 Update-GameFps gives off with no reader data and waiting with no slot for the pids, when Time1 stops changing for 3 s, and when the window code throws' {
        $off = Update-GameFps -Fps @{} -AppId 1 -Pids @(4100) -Reader { param([long]$Offset, [int]$Count) $null } -NowMs 1000
        $off.fpsState | Should -Be 'off'
        $off.fps | Should -BeNullOrEmpty
        $read = New-BoxReader @{ Bytes = (New-RtssBytes -Slots @((New-GameSlot))) }
        $wait = Update-GameFps -Fps @{} -AppId 1 -Pids @(777) -Reader $read -NowMs 1000
        $wait.fpsState | Should -Be 'waiting'
        foreach ($k in 'fps', 'frameMs', 'low1', 'resX', 'resY', 'api') { $wait[$k] | Should -BeNullOrEmpty }
        # ---- the same id: a stale reading and a failing window
        $box2 = @{ Bytes = (New-RtssBytes -Slots @((New-GameSlot -Time1 11000))) }
        $read2 = New-BoxReader $box2
        $fps2 = @{}
        (Update-GameFps -Fps $fps2 -AppId 1 -Pids @(4100) -Reader $read2 -NowMs 1000).fpsState | Should -Be 'ok'
        (Update-GameFps -Fps $fps2 -AppId 1 -Pids @(4100) -Reader $read2 -NowMs 3999).fpsState | Should -Be 'ok' -Because 'under 3 s with the same Time1'
        $w2 = Update-GameFps -Fps $fps2 -AppId 1 -Pids @(4100) -Reader $read2 -NowMs 4000
        $w2.fpsState | Should -Be 'waiting'
        foreach ($k in 'fps', 'frameMs', 'low1', 'resX', 'resY', 'api') { $w2[$k] | Should -BeNullOrEmpty -Because $k }
        # The game moves again: ok at once.
        $box2.Bytes = New-RtssBytes -Slots @((New-GameSlot -Time1 12000))
        (Update-GameFps -Fps $fps2 -AppId 1 -Pids @(4100) -Reader $read2 -NowMs 4500).fpsState | Should -Be 'ok'
        # Update-FpsWindow throwing (a bad slot) gives waiting, not an exception, and the window is dropped.
        Mock -ModuleName Workstation Update-FpsWindow { throw 'bad ring' }
        $r2 = Update-GameFps -Fps $fps2 -AppId 1 -Pids @(4100) -Reader $read2 -NowMs 5000
        $r2.fpsState | Should -Be 'waiting'
        $fps2.ContainsKey(1) | Should -BeFalse
    }
    It 'T141-09 Update-GameFps goes off when the bytes turn 0xDEAD and ok again when they are valid, with no restart' {
        $box = @{ Bytes = (New-RtssBytes -Slots @((New-GameSlot))) }
        $read = New-BoxReader $box
        $fps = @{}
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader $read -NowMs 1000).fpsState | Should -Be 'ok'
        $box.Bytes = New-RtssBytes -Signature 0xDEAD -Slots @((New-GameSlot))
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader $read -NowMs 2000).fpsState | Should -Be 'off'
        $box.Bytes = New-RtssBytes -Slots @((New-GameSlot))
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader $read -NowMs 3000).fpsState | Should -Be 'ok'
        # A reader that throws is the same as RivaTuner being gone, and the app's window is dropped (no 1% low mixed across a restart).
        $fps.ContainsKey(1) | Should -BeTrue
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader { throw 'C:\\steamapps\\common\\SecretGame' } -NowMs 4000).fpsState | Should -Be 'off'
        $fps.ContainsKey(1) | Should -BeFalse -Because 'the header read gave nothing: the window starts again'
        # After a restart with the same pid, the old ring position and queued times are not used: low1 comes from the new ring alone.
        $slow = New-GameSlot; $slow.Ring = [uint32[]](New-FrameRing 980 20); $slow.RingPos = 1000
        $box.Bytes = New-RtssBytes -Slots @($slow)
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader $read -NowMs 5000).low1 | Should -Be 20.0
        $box.Bytes = New-RtssBytes -Signature 0xDEAD -Slots @($slow)
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader $read -NowMs 6000).fpsState | Should -Be 'off'
        $fast = New-GameSlot -Time1 12000; $fast.Ring = [uint32[]](New-FrameRing 1000 0); $fast.RingPos = 1000
        $box.Bytes = New-RtssBytes -Slots @($fast)
        (Update-GameFps -Fps $fps -AppId 1 -Pids @(4100) -Reader $read -NowMs 7000).low1 | Should -Be 83.3 -Because 'the slow frames from before the restart are gone'
    }
    It 'T141-10 Workstation.psm1 region 141 opens the mapping with read rights only, and the startup line closes its mapping and says what it found' {
        $text = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\Workstation.psm1'))
        $m = [regex]::Match($text, '(?s)#region 141.*?#endregion 141')
        $m.Success | Should -BeTrue
        $region = $m.Value
        $region | Should -Match 'OpenExisting\(\s*''RTSSSharedMemoryV2''\s*,\s*\[IO\.MemoryMappedFiles\.MemoryMappedFileRights\]::Read\s*\)'
        $region | Should -Match 'CreateViewAccessor\(0, 0, \[IO\.MemoryMappedFiles\.MemoryMappedFileAccess\]::Read\)'
        $region | Should -Not -Match 'ReadWrite|MemoryMappedFileRights\]::Write|MemoryMappedFileAccess\]::Write|CreateNew|CreateOrOpen|\.Write\('

        # ---- the same id: the startup line closes its mapping, and says what it found
        $calls = New-Object 'System.Collections.Generic.List[string]'
        $bytes = New-RtssBytes
        $reader = { param([long]$Offset, [int]$Count)
            $calls.Add("$Offset,$Count")
            if ($Count -eq 0) { return $null }
            $r = New-Object byte[] $Count; [Array]::Copy($bytes, $Offset, $r, 0, $Count); , $r
        }.GetNewClosure()
        Get-RtssStartupLine -Reader $reader | Should -Be 'RivaTuner: shared memory found (layout 2.21)'
        $calls[$calls.Count - 1] | Should -Be '0,0'
        Get-RtssStartupLine -Reader { param([long]$Offset, [int]$Count) $null } | Should -Be 'RivaTuner: not running, no FPS until it starts'
    }
}
