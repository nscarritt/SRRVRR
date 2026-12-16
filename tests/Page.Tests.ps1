# The page moved out of SRRVRR.ps1 into web\ (spec section 1) with nothing else changed.
BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    $script:Root = Get-RepoRoot
    $script:Web = Join-Path $Root 'web'
    $script:ExportBlock = '(?s)\n// For tests under Node.*$'

    # The tiles (#128): their markup is in <template id="tiles">, cloned into each machine view, and the elements in them
    # are named by data-k (looked up within the view), never by id. These are Get-OpenTag, Get-PageCards and
    # Get-CardIndex for that markup.
    function Get-TileTag([string]$Html, [string]$Name) { [regex]::Match($Html, '<(\w+)\b[^>]*\bdata-k="' + [regex]::Escape($Name) + '"[^>]*>').Value }
    function Get-TileCards([string]$Html) {
        $tiles = [regex]::Match($Html, '(?s)<template id="tiles">(.*)</template>').Groups[1].Value
        ,@([regex]::Split($tiles, '(?=<section\b)') | Where-Object { $_ -match '^<section\b' })
    }
    function Get-TileIndex($Cards, [string]$Name) {
        for ($i = 0; $i -lt $Cards.Count; $i++) { if ($Cards[$i] -match ('\bdata-k="' + [regex]::Escape($Name) + '"')) { return $i } }
        -1
    }

    # The page as it was before the move: the $html here-string in SRRVRR.ps1 at the last commit before #47
    # (#46, the 'No sensor' change, which v0.6.0 doesn't have). A fixed commit, so the test still works after the merge.
    function Get-OldPage {
        $source = (& git -C $Root show '0b5a25ba68be9db8dc27548af0d3a5d97d2a5735:SRRVRR.ps1') -join "`n"
        $ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$null, [ref]$null)
        $assign = $ast.Find({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$html' }, $true)
        # The one deliberate change since: #48 UAT shows a missing temperature in gray, not amber.
        ($assign.Right.Expression.Value -replace "`r`n", "`n").Replace(": error ? ' warn' : none ? ' none' : '');", ": error || none ? ' none' : '');")
    }
    # The moved files put back together: the CSS and script inlined, and each /img/ URL turned back into its data URI.
    function Get-NewPage {
        # The text files as of the #48 merge (5961666), the last page before #49 changed it on purpose; images as they are.
        $read = { param($name) ((& git -C $Root show "5961666:web/$name") -join "`n") + "`n" }
        $css = [regex]::Replace((& $read 'style.css'), 'url\(/img/([a-z0-9-]+)\.(svg|png)\)', {
            param($m)
            $type = if ($m.Groups[2].Value -eq 'svg') { 'image/svg+xml' } else { 'image/png' }
            $bytes = [IO.File]::ReadAllBytes((Join-Path $Web "img\$($m.Groups[1].Value).$($m.Groups[2].Value)"))
            "url(data:$type;base64,$([Convert]::ToBase64String($bytes)))"
        })
        $js = (& $read 'app.js') -replace $ExportBlock, "`n"
        $html = & $read 'index.html'
        $html = $html.Replace('<link rel="stylesheet" href="/style.css">' + "`n", "<style>`n$css</style>`n")
        $html.Replace('<script src="/app.js"></script>' + "`n", "<script>`n$js</script>`n").TrimEnd("`n")
    }
}

Describe 'T47-19 the page is unchanged by the move' {
    It 'T47-19 index.html, style.css, app.js and the images put back together equal the old page exactly' {
        $old = Get-OldPage
        $new = Get-NewPage
        $old.Length | Should -BeGreaterThan 10000
        if ($new -ne $old) {
            $i = 0; while ($i -lt [Math]::Min($old.Length, $new.Length) -and $old[$i] -eq $new[$i]) { $i++ }
            $at = [Math]::Max(0, $i - 40)
            "first difference at character ${i}: old '$($old.Substring($at, [Math]::Min(80, $old.Length - $at)))' new '$($new.Substring($at, [Math]::Min(80, $new.Length - $at)))'" | Should -BeNullOrEmpty
        }
    }
    It 'T47-19 SRRVRR.ps1 no longer holds the page, and the page declares UTF-8' {
        [IO.File]::ReadAllText((Join-Path $Root 'SRRVRR.ps1')) | Should -Not -Match '\$html\s*='
        [IO.File]::ReadAllText((Join-Path $Web 'index.html')) | Should -Match '<meta charset="utf-8">'
    }
    It 'T47-19 every image the CSS names exists and has an allowed name' {
        $css = [IO.File]::ReadAllText((Join-Path $Web 'style.css'))
        $names = @([regex]::Matches($css, 'url\(/img/([^)]+)\)') | ForEach-Object { $_.Groups[1].Value })
        $names.Count | Should -BeGreaterThan 0
        foreach ($n in $names) {
            $n | Should -Match '^[a-z0-9-]+\.(svg|png)$'
            Test-Path (Join-Path $Web "img\$n") | Should -BeTrue -Because $n
        }
        $css | Should -Not -Match 'url\(data:'
    }
}

Describe 'T50-51 banners come from server events' {
    It 'T50-51 app.js has no page-side comparison of activity left' {
        $js = [IO.File]::ReadAllText((Join-Path $Web 'app.js'))
        foreach ($name in 'lastValheim', 'plexKeys', 'watchValheim', 'watchPlex') {
            $js | Should -Not -Match $name -Because "$name compared one /stats reading with the next"
        }
        $js | Should -Match 'function bannerFor\('
    }
}

Describe 'T63-07 one time formatter' {
    It 'T63-07 app.js has no en-GB, no h23, and one Intl.DateTimeFormat call site (in fmtTime)' {
        $js = [IO.File]::ReadAllText((Join-Path $Web 'app.js'))
        $js | Should -Not -Match 'en-GB'
        $js | Should -Not -Match 'h23'
        ([regex]::Matches($js, [regex]::Escape('Intl.DateTimeFormat('))).Count | Should -Be 1
        $start = $js.IndexOf('function fmtTime(')
        $start | Should -BeGreaterThan -1
        $js.IndexOf('Intl.DateTimeFormat(') | Should -BeGreaterThan $start
        $js.IndexOf('Intl.DateTimeFormat(') | Should -BeLessThan ($start + 600)
    }
}

#region 90 Roles and the host name (#90)
Describe 'T90-13 the page''s markup for the roles' {
    BeforeAll {
        $script:Html = [IO.File]::ReadAllText((Join-Path $Web 'index.html'))
        $script:Cards = Get-TileCards $Html
    }
    It 'T90-13 the header is h1#host with the text SRRVRR, and the tab title is SRRVRR' {
        $Html | Should -Match '<h1\b[^>]*\bid="host"[^>]*>SRRVRR</h1>'
        $Html | Should -Match '<title>SRRVRR</title>'
    }
    It 'T90-13 <id> is a <tag> and hidden' -ForEach @(
        @{ id = 'vramCard'; tag = 'section'; class = 'card' }
        @{ id = 'aiCard'; tag = 'section'; class = 'card wide' }
        @{ id = 'topCard'; tag = 'section'; class = 'card wide' }
        @{ id = 'gpuBadge'; tag = 'span'; class = $null }
        @{ id = 'memD'; tag = 'div'; class = 'sub' }
        @{ id = 'procCard'; tag = 'section'; class = 'card wide' }
    ) {
        $open = Get-TileTag $Html $id
        $open | Should -Not -BeNullOrEmpty -Because "index.html's tiles have an element named (data-k) $id"
        $open | Should -Match "^<$tag\b"
        $open | Should -Match '\shidden(?=[\s/>=])' -Because "$id starts hidden"
        if ($class) { $open | Should -Match ('\bclass="' + [regex]::Escape($class) + '"') }
    }
    It 'T90-13 style.css makes [hidden] win over any display rule, so a hidden card or badge never shows' {
        $css = [IO.File]::ReadAllText((Join-Path $Web 'style.css'))
        $css | Should -Match '(?m)^\[hidden\]\s*\{\s*display\s*:\s*none\s*!important\s*;?\s*\}'
    }
    It 'T90-13 vramCard is the tile between the GPU and Network tiles' {
        $gpu = Get-TileIndex $Cards 'gpuV'; $vram = Get-TileIndex $Cards 'vramCard'; $net = Get-TileIndex $Cards 'netV'
        $gpu | Should -BeGreaterThan -1
        $vram | Should -Be ($gpu + 1) -Because 'the Video memory tile comes right after the GPU tile'
        $net | Should -Be ($vram + 1) -Because 'the Network tile comes right after the Video memory tile'
    }
    It 'T90-13 aiCard, then topCard, come after the Network tile and before procCard' {
        $net = Get-TileIndex $Cards 'netV'; $ai = Get-TileIndex $Cards 'aiCard'; $top = Get-TileIndex $Cards 'topCard'; $proc = Get-TileIndex $Cards 'procCard'
        $net | Should -BeGreaterThan -1
        $ai | Should -BeGreaterThan $net -Because 'the AI server card comes after the Network tile'
        $top | Should -Be ($ai + 1) -Because 'the Top programs card comes right after the AI server card'
        $proc | Should -Be ($top + 1) -Because 'the Processes card comes right after the Top programs card'
    }
    It 'T90-13 gpuBadge is in the GPU tile''s top row, memD under memS, and vramCard holds vramV, vramBadge, vramS and the canvas vramC' {
        $gpuCard = $Cards[(Get-TileIndex $Cards 'gpuV')]
        $gpuCard.IndexOf('data-k="gpuBadge"') | Should -BeGreaterThan $gpuCard.IndexOf('class="top"') -Because 'gpuBadge is in the GPU tile'
        $gpuCard.IndexOf('data-k="gpuBadge"') | Should -BeLessThan $gpuCard.IndexOf('data-k="gpuS"') -Because 'gpuBadge is in the top row, above the sub line'
        $memCard = $Cards[(Get-TileIndex $Cards 'memV')]
        $memCard.IndexOf('data-k="memD"') | Should -BeGreaterThan $memCard.IndexOf('data-k="memS"') -Because 'memD is in the Memory tile, under memS'
        $memCard.IndexOf('data-k="memD"') | Should -BeLessThan $memCard.IndexOf('data-k="memC"') -Because 'memD is above the graph'
        Get-TileIndex $Cards 'vramCard' | Should -BeGreaterThan -1 -Because 'index.html has the Video memory tile'
        $vramCard = $Cards[(Get-TileIndex $Cards 'vramCard')]
        foreach ($id in 'vramV', 'vramBadge', 'vramS') { $vramCard | Should -Match ('\bdata-k="' + $id + '"') -Because "the Video memory tile holds $id" }
        $vramCard | Should -Match '<canvas\b[^>]*\bdata-k="vramC"' -Because 'the Video memory tile has its graph'
    }
}
#endregion 90

#region 101 Ranges, zoom and the hover readout (#101)
Describe 'T101-07 the range buttons, Back and the loading note' {
    BeforeAll {
        $script:Html = [IO.File]::ReadAllText((Join-Path $Web 'index.html'))
        # The inner HTML of the element with this id, up to its own closing tag (same-name tags inside are counted).
        function Get-Inner([string]$Id) {
            $open = [regex]::Match($Html, '<(\w+)\b[^>]*\bid="' + [regex]::Escape($Id) + '"[^>]*>')
            if (-not $open.Success) { return $null }
            $tag = $open.Groups[1].Value
            $start = $open.Index + $open.Length
            $depth = 1
            foreach ($m in [regex]::Matches($Html.Substring($start), '<(/?)' + $tag + '\b[^>]*>')) {
                if ($m.Groups[1].Value -eq '/') { $depth-- } else { $depth++ }
                if ($depth -eq 0) { return $Html.Substring($start, $m.Index) }
            }
            $null
        }
    }
    It 'T101-07 #range has exactly five buttons: data-r live, 15m, 1h, 6h, 24h in that order, with the text Live, 15m, 1h, 6h, 24h' {
        $inner = Get-Inner 'range'
        $inner | Should -Not -BeNullOrEmpty -Because 'index.html has the #range group'
        $buttons = @([regex]::Matches($inner, '(?s)<button\b([^>]*)>(.*?)</button>'))
        $buttons.Count | Should -Be 5
        ([regex]::Matches($inner, '<button\b')).Count | Should -Be 5 -Because 'no other button is inside #range'
        $r = @($buttons | ForEach-Object { [regex]::Match($_.Groups[1].Value, '\bdata-r="([^"]*)"').Groups[1].Value })
        ($r -join ',') | Should -BeExactly 'live,15m,1h,6h,24h'
        $text = @($buttons | ForEach-Object { ($_.Groups[2].Value -replace '<[^>]*>', '').Trim() })
        ($text -join ',') | Should -BeExactly 'Live,15m,1h,6h,24h'
        foreach ($b in $buttons) { $b.Groups[1].Value | Should -Match '\btype="button"' }
    }
    It 'T101-07 #zoomBack is a hidden button after #range' {
        $open = Get-OpenTag $Html 'zoomBack'
        $open | Should -Not -BeNullOrEmpty -Because 'index.html has the Back button'
        $open | Should -Match '^<button\b'
        $open | Should -Match '\btype="button"'
        $open | Should -Match '\shidden(?=[\s/>=])' -Because 'Back shows only while zoomed'
        $Html.IndexOf('id="zoomBack"') | Should -BeGreaterThan $Html.IndexOf('id="range"')
    }
    It 'T101-07 #rangeNote is a hidden div.sub that says Loading earlier history...' {
        $open = Get-OpenTag $Html 'rangeNote'
        $open | Should -Not -BeNullOrEmpty -Because 'index.html has the loading note'
        $open | Should -Match '^<div\b'
        $open | Should -Match '\bclass="sub"'
        $open | Should -Match '\shidden(?=[\s/>=])' -Because 'the note shows only while a range loads'
        Get-Inner 'rangeNote' | Should -Match '^\s*Loading earlier history(\.\.\.|&hellip;|\u2026)\s*$'
    }
}
#endregion 101

#region 102 What happened: the summary and the Activity graph (#102)
Describe 'T102-08 the Activity card and the summary line' {
    BeforeAll {
        $script:Html = [IO.File]::ReadAllText((Join-Path $Web 'index.html'))
        $script:Cards = Get-TileCards $Html
    }
    It 'T102-08 #actCard is a hidden section.card.wide labelled Activity that holds canvas#actC' {
        $open = Get-TileTag $Html 'actCard'
        $open | Should -Not -BeNullOrEmpty -Because 'index.html has the Activity card'
        $open | Should -Match '^<section\b'
        $open | Should -Match '\bclass="card wide"'
        $open | Should -Match '\shidden(?=[\s/>=])' -Because 'the Activity graph shows only when there is a Plex or Valheim line'
        $act = Get-TileIndex $Cards 'actCard'
        $act | Should -BeGreaterThan -1 -Because 'the Activity card is one of the tiles (<template id="tiles">)'
        $Cards[$act] | Should -Match '<canvas\b[^>]*\bdata-k="actC"' -Because 'the Activity card has its graph'
        $Cards[$act] | Should -Match '>\s*Activity\s*<' -Because 'the card is labelled Activity'
    }
    It 'T102-08 #actCard sits after the Network tile (and the Game card, v1.4.0) and before #aiCard' {
        $net = Get-TileIndex $Cards 'netV'; $game = Get-TileIndex $Cards 'gameCard'; $act = Get-TileIndex $Cards 'actCard'; $ai = Get-TileIndex $Cards 'aiCard'
        $net | Should -BeGreaterThan -1
        $game | Should -Be ($net + 1) -Because 'the Game card comes right after the Network tile'
        $act | Should -Be ($game + 1) -Because 'the Activity card comes right after the Game card'
        $ai | Should -Be ($act + 1) -Because 'the AI server card comes right after the Activity card'
    }
    It 'T102-08 the Activity card has a key line (#actS) and the GPU tile a note line (#gpuKey), both hidden until filled' {
        $act = Get-TileIndex $Cards 'actCard'; $gpu = Get-TileIndex $Cards 'gpuKey'
        $Cards[$act] | Should -Match '<div\b[^>]*\bclass="sub"[^>]*\bdata-k="actS"' -Because 'the Activity graph needs a key for its three lines'
        $gpu | Should -BeGreaterThan -1 -Because 'the GPU tile has the note'
        $Cards[$gpu] | Should -Match '\bdata-k="gpuV"' -Because 'the note is under the GPU tile, not another'
        (Get-TileTag $Html 'actS') | Should -Match '\shidden(?=[\s/>=])'
        (Get-TileTag $Html 'gpuKey') | Should -Match '\shidden(?=[\s/>=])'
    }
    It 'T102-08 #summary is a hidden div.summary' {
        $open = Get-OpenTag $Html 'summary'
        $open | Should -Not -BeNullOrEmpty -Because 'index.html has the summary line'
        $open | Should -Match '^<div\b'
        $open | Should -Match '\bclass="summary"'
        $open | Should -Match '\shidden(?=[\s/>=])' -Because 'the summary shows only once it has text'
    }
}
#endregion 102

Describe 'T113 arranging the page: the markup' {
    BeforeAll {
        $script:Html = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'web\index.html'))
        $script:Js = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'web\app.js'))
        $script:Tiles = [ordered]@{ cpu = $false; mem = $false; gpu = $false; vram = $false; net = $false; game = $true; activity = $true; ai = $true; top = $true; procs = $true; storage = $true; flagged = $true }
    }
    It 'T113-08 every tile has exactly one data-tile on a card section, its wide class matches its default size, and app.js lists the same tiles in the same order' {
        $found = [regex]::Matches($Html, '<section class="card( wide)?"[^>]*data-tile="([a-z]+)"')
        @($found | ForEach-Object { $_.Groups[2].Value }) | Should -Be @($Tiles.Keys)
        foreach ($m in $found) { [bool]$m.Groups[1].Success | Should -Be $Tiles[$m.Groups[2].Value] -Because $m.Groups[2].Value }
        ([regex]::Matches($Html, 'data-tile=')).Count | Should -Be $Tiles.Count
        $listed = [regex]::Matches(([regex]::Match($Js, '(?s)const LAYOUT_TILES = \[.*?\n\];')).Value, "id: '([a-z]+)', size: '(half|wide)'")
        @($listed | ForEach-Object { $_.Groups[1].Value }) | Should -Be @($Tiles.Keys)
        foreach ($m in $listed) { ($m.Groups[2].Value -eq 'wide') | Should -Be $Tiles[$m.Groups[1].Value] -Because $m.Groups[1].Value }
    }
    It 'T113-09 the Edit, Done and Reset buttons and the tray are outside main, so no layout can hide the way back' {
        $main = [regex]::Match($Html, '(?s)<main>.*?</main>').Value
        $tiles = [regex]::Match($Html, '(?s)<template id="tiles">.*?</template>').Value
        $tiles | Should -Not -BeNullOrEmpty -Because 'the tiles are a template cloned into <main> (#128)'
        foreach ($id in 'editBtn', 'editBar', 'editDone', 'editReset', 'tray') {
            $Html | Should -Match "id=""$id"""
            $main | Should -Not -Match "id=""$id"""
            $tiles | Should -Not -Match "id=""$id""" -Because 'the tiles cloned into <main> must not hold the way back'
        }
    }
    It 'T113-13 the editor never sets the page''s own hidden attribute on a tile, only data-user-hidden' {
        $block = [regex]::Match($Js, '(?s)// The DOM part: tiles are found.*?applyLayout\(\);\r?\n').Value
        $block | Should -Not -BeNullOrEmpty
        $block | Should -Not -Match '\b(el|bar|target|tileEl\([^)]*\))\.hidden\s*=' -Because 'a tile''s hidden attribute is the readings'' flag, never the editor''s'
    }
}
