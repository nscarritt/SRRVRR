# What is holding the game back (#142, test plan 6.30, Task 8 fills these in). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
}

Describe 'T142-01 to T142-06 the busiest thread and the badge' {
    It 'T142-01 Get-BusiestThreadPercent for three threads and for a thread only in the current reading' -Skip {}
    It 'T142-02 Select-HeldBack for each reason and for none' -Skip {}
    It 'T142-03 Select-HeldBack puts video memory first when everything holds' -Skip {}
    It 'T142-04 Update-HeldBack shows a candidate after two passes in a row' -Skip {}
    It 'T142-05 Update-HeldBack clears after two passes without the badge and switches after two of another' -Skip {}
    It 'T142-06 Get-GameHeldBack over two passes with a thread reader stub' -Skip {}
}
