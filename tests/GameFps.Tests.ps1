# FPS from RivaTuner (#141, test plan 6.29, Task 6 fills these in and adds New-RtssBytes). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
}

Describe 'T141-01 to T141-10 the read-only RivaTuner reader' {
    It 'T141-01 Read-RtssHeader on a v2.21 header' -Skip {}
    It 'T141-02 Read-RtssHeader gives null for a dead signature, no signature, an old version and a per-process offset that is not 9344' -Skip {}
    It 'T141-03 Read-RtssSlot picks the game''s slot out of three' -Skip {}
    It 'T141-04 Update-GameFps on a slot with 82 frames over 1,000 ms' -Skip {}
    It 'T141-05 Update-FpsWindow gives the 1% low for 2% slow frames and for 0.5% slow frames' -Skip {}
    It 'T141-06 Update-FpsWindow gives null under 10 s of frames and drops entries older than 60 s' -Skip {}
    It 'T141-07 Update-FpsWindow with the ring wrapping, more than 1,024 new frames and a new process id' -Skip {}
    It 'T141-08 Update-GameFps gives off with no reader data and waiting with no slot for the pids' -Skip {}
    It 'T141-09 Update-GameFps goes off when the bytes turn 0xDEAD and ok again when they are valid, with no restart' -Skip {}
    It 'T141-10 Workstation.psm1 region 141 opens the mapping with read rights only' -Skip {}
}
