# The AI alert during a game (#143, test plan 6.31, Task 10 fills these in). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
}

Describe 'T143-01 to T143-05 game-ai-vram and Discord' {
    It 'T143-01 Get-GameAiEvents fires after 10,000 ms of the AI server holding 15.2 GB during a game, not before' -Skip {}
    It 'T143-02 Get-GameAiEvents fires once per game session' -Skip {}
    It 'T143-03 Get-GameAiEvents fires 10 s after the AI server starts holding memory during a game' -Skip {}
    It 'T143-04 Get-GameAiEvents ignores 0.9 GiB and no game, and restarts the hold when the clock goes back' -Skip {}
    It 'T143-05 Get-NoticeRoute sends game-start, game-stop and game-ai-vram nowhere and vram-spill to general' -Skip {}
}
