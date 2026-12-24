# modules\GpuStock.psm1 (#176): the card's stock top clock, remembered the first time SRRVRR sees the card.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    Import-Module (Join-Path (Get-RepoRoot) 'modules\GpuStock.psm1') -Force
    $script:Card = 'NVIDIA GeForce RTX 4090'
    function Get-StockFile([string]$Dir) { Join-Path $Dir 'gpu-stock.json' }
}

Describe 'T176-01 the first sight is saved, later ones keep it' {
    BeforeEach { $script:dir = New-TestDataPath }
    AfterEach { Remove-TestDataPath $script:dir }
    It 'T176-01 no file: the max now is saved and returned as new' {
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3105
        $r.Mhz | Should -Be 3105
        $r.Source | Should -Be 'new'
        $r.Error | Should -BeNullOrEmpty
        $doc = Get-Content -LiteralPath (Get-StockFile $dir) -Raw | ConvertFrom-Json
        $doc.version | Should -Be 1
        $doc.cards.$Card | Should -Be 3105
    }
    It 'T176-01 a later, higher max (an overclock) does not move it: the saved one is returned' {
        $null = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3105
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3300
        $r.Mhz | Should -Be 3105
        $r.Source | Should -Be 'saved'
        (Get-Content -LiteralPath (Get-StockFile $dir) -Raw | ConvertFrom-Json).cards.$Card | Should -Be 3105
    }
    It 'T176-01 a saved card is returned even when the max now is unknown' {
        $null = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3105
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz $null
        $r.Mhz | Should -Be 3105
        $r.Source | Should -Be 'saved'
    }
    It 'T176-01 a second card is added beside the first, each kept by its exact name' {
        $null = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3105
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName 'NVIDIA T600 "Quote" \ Back' -MaxMhz 1725
        $r.Mhz | Should -Be 1725
        $r.Source | Should -Be 'new'
        $doc = Get-Content -LiteralPath (Get-StockFile $dir) -Raw | ConvertFrom-Json
        $doc.cards.$Card | Should -Be 3105
        $doc.cards.'NVIDIA T600 "Quote" \ Back' | Should -Be 1725
    }
}

Describe 'T176-02 nothing to go on, and bad files, never throw' {
    BeforeEach { $script:dir = New-TestDataPath }
    AfterEach { Remove-TestDataPath $script:dir }
    It 'T176-02 a max of <Max> with nothing saved is "none" and writes nothing' -TestCases @(@{ Max = $null }, @{ Max = 0 }, @{ Max = -5 }, @{ Max = 'abc' }, @{ Max = [double]::NaN }) {
        param($Max)
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz $Max
        $r.Mhz | Should -BeNullOrEmpty
        $r.Source | Should -Be 'none'
        Test-Path -LiteralPath (Get-StockFile $dir) | Should -BeFalse
    }
    It 'T176-02 no card name is "none"' {
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName '' -MaxMhz 3105
        $r.Source | Should -Be 'none'
        Test-Path -LiteralPath (Get-StockFile $dir) | Should -BeFalse
    }
    It 'T176-02 a damaged file (<Name>) is renamed .bad, the max now saved fresh, with an error to log' -TestCases @(
        @{ Name = 'not JSON'; Text = 'this is not json' },
        @{ Name = 'wrong version'; Text = '{"version":2,"cards":{}}' },
        @{ Name = 'no cards'; Text = '{"version":1}' },
        @{ Name = 'a text clock'; Text = '{"version":1,"cards":{"NVIDIA GeForce RTX 4090":"3105"}}' },
        @{ Name = 'a zero clock'; Text = '{"version":1,"cards":{"NVIDIA GeForce RTX 4090":0}}' },
        @{ Name = 'an array'; Text = '[1,2,3]' },
        @{ Name = 'a clock too big for a whole number, beside another card'; Text = '{"version":1,"cards":{"Old card":3000000000,"NVIDIA T600":1725}}' },
        @{ Name = 'a clock of 1e300'; Text = '{"version":1,"cards":{"NVIDIA T600":1e300}}' },
        @{ Name = 'a clock over 100000 MHz'; Text = '{"version":1,"cards":{"NVIDIA T600":100001}}' }) {
        param($Name, $Text)
        [IO.File]::WriteAllText((Get-StockFile $dir), $Text)
        { $script:r = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3105 } | Should -Not -Throw
        $r.Mhz | Should -Be 3105
        $r.Source | Should -Be 'new'
        $r.Error | Should -Match 'gpu-stock\.json'
        Test-Path -LiteralPath ((Get-StockFile $dir) + '.bad') | Should -BeTrue
        (Get-Content -LiteralPath (Get-StockFile $dir) -Raw | ConvertFrom-Json).cards.$Card | Should -Be 3105
    }
    It 'T176-02 a file over 16 KB is renamed .bad' {
        [IO.File]::WriteAllText((Get-StockFile $dir), ('{"version":1,"cards":{"x":1}}' + (' ' * 17000)))
        $r = Resolve-GpuStockClock -StatePath $dir -GpuName $Card -MaxMhz 3105
        $r.Source | Should -Be 'new'
        $r.Error | Should -Match 'too big'
        Test-Path -LiteralPath ((Get-StockFile $dir) + '.bad') | Should -BeTrue
    }
    It 'T176-02 a folder that cannot be written: the max now is still used, with an error to log' {
        $missing = Join-Path $dir 'no\such\folder'
        { $script:r = Resolve-GpuStockClock -StatePath $missing -GpuName $Card -MaxMhz 3105 } | Should -Not -Throw
        $r.Mhz | Should -Be 3105
        $r.Source | Should -Be 'new'
        $r.Error | Should -Match "couldn't save"
    }
}

Describe 'T176-03 SRRVRR.ps1 learns the stock top at startup and publishes it' {
    It 'T176-03 one Resolve-GpuStockClock call, after the nvidia-smi probe, Workstation only, logged, and gpuClockStock in the state' {
        $path = Join-Path (Get-RepoRoot) 'SRRVRR.ps1'
        $text = [IO.File]::ReadAllText($path)
        $ast = Get-ScriptAst $path
        $cmd = [Management.Automation.Language.CommandAst]
        $calls = @($ast.FindAll({ param($n) $n -is $cmd -and $n.GetCommandName() -eq 'Resolve-GpuStockClock' }, $true))
        $calls.Count | Should -Be 1
        $probe = $text.IndexOf("Write-Status `"nvidia-smi detail fields: `$smiPrefix`"")
        $probe | Should -BeGreaterThan 0
        $calls[0].Extent.StartOffset | Should -BeLessThan $probe -Because 'inside the Workstation nvidia-smi block, before its status line'
        $calls[0].Extent.Text | Should -Match "-StatePath \(Join-Path \`$data\.Path 'state'\)"
        $text | Should -Match "Import-Module -Name \(Join-Path \`$PSScriptRoot 'modules\\GpuStock\.psm1'\)"
        $text | Should -Match '\$state\.gpuClockStock = \$gpuClockStock'
        $text | Should -Match "Write-Status \(`"GPU stock top clock: "
    }
}
