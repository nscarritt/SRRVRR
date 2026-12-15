# The /game-art route (#140, test plan 6.28, Task 5 fills these in). Every It starts with its test id.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
}

Describe 'T140-19 to T140-22 the game icon route' {
    It 'T140-19 Find-SteamIcon with the newer layout (hashed folders and a 40-hex jpg), the older flat one, and no match' -Skip {}
    It 'T140-20 Get-GameArtResult for a seen app, letters, 11 digits, a path, an unseen app, a 70,000-byte file and no icon' -Skip {}
    It 'T140-21 Web.psm1 builds the route''s path only from the Steam path, appcache\librarycache, the matched digits and the matched file name' -Skip {}
    It 'T140-22 Invoke-SrrRoute GET /game-art without GameArt in the context (the Server) is a 404' -Skip {}
}
