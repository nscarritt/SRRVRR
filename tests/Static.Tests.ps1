# Static checks of the design-for-testability rules (test plan section 3.2, rules marked S).
BeforeDiscovery {
    $root = Split-Path -Parent $PSScriptRoot
    $script:ModuleFiles = @(Get-ChildItem -Path (Join-Path $root 'modules') -Filter '*.psm1' -ErrorAction SilentlyContinue |
        ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
}

BeforeAll {
    Import-Module "$PSScriptRoot\TestHelpers.psm1" -Force
    function Get-CommandNames($ast) {
        @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
    }
    function Get-Imports($ast) {
        @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Import-Module' }, $true))
    }
    $script:EntryPath = Join-Path (Get-RepoRoot) 'SRRVRR.ps1'
}

Describe 'T47-09 module rules' -ForEach $ModuleFiles -AllowNullOrEmptyForEach {
    BeforeAll {
        $script:Ast = Get-ScriptAst $Path
        $script:Text = [IO.File]::ReadAllText($Path)
    }
    It 'T47-09 <Name> never reads the clock directly' {
        Get-CommandNames $Ast | Should -Not -Contain 'Get-Date'
        $Text | Should -Not -Match '\[(DateTime|DateTimeOffset)\]::(Utc)?Now'
    }
    It 'T47-09 <Name> has no Write-Host, Read-Host, exit, $global: or [Console]' {
        $names = Get-CommandNames $Ast
        $names | Should -Not -Contain 'Write-Host'
        $names | Should -Not -Contain 'Read-Host'
        @($Ast.FindAll({ param($n) $n -is [Management.Automation.Language.ExitStatementAst] }, $true)).Count | Should -Be 0
        $Text | Should -Not -Match '\$global:'
        $Text | Should -Not -Match '\[Console\]'
    }
    It 'T47-08 <Name> imports only sibling modules by full path' {
        foreach ($i in Get-Imports $Ast) { $i.Extent.Text | Should -Match '\$PSScriptRoot' }
        $Text | Should -Not -Match '#Requires\s+-Modules'
        $Text | Should -Not -Match 'PSModulePath'
    }
}

Describe 'T47-08 and T47-07 entry script rules' {
    It 'T47-08 SRRVRR.ps1 imports modules by full path and never touches PSModulePath' {
        $text = [IO.File]::ReadAllText($EntryPath)
        $text | Should -Not -Match 'PSModulePath'
        $text | Should -Not -Match '#Requires\s+-Modules'
        # A literal path under modules\, or a module-path variable the script builds from $PSScriptRoot\modules.
        foreach ($i in Get-Imports (Get-ScriptAst $EntryPath)) { $i.Extent.Text | Should -Match 'modules|\$\w*[Mm]odule\w*Path' }
    }
    It 'T47-07 the Steps count matches the Set-Step calls and the last step is Reticulating Splines' {
        $ast = Get-ScriptAst $EntryPath
        $calls = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Set-Step' }, $true))
        $steps = [regex]::Match([IO.File]::ReadAllText($EntryPath), 'Steps\s*=\s*(\d+)').Groups[1].Value
        $calls.Count | Should -Be ([int]$steps)
        $calls[-1].CommandElements[1].Value | Should -Be 'Reticulating Splines...'
    }
}

#region 92
Describe 'T92-08 region 92 of Workstation.psm1 reads nothing itself' {
    It 'T92-08 region 92 defines its functions and calls no process, CIM, counter, file or clock functions (all come through $Readers)' {
        $path = Join-Path (Get-RepoRoot) 'modules\Workstation.psm1'
        $tokens = $null; $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        $lines = [IO.File]::ReadAllLines($path)
        $open = @(0..($lines.Count - 1) | Where-Object { $lines[$_] -match '^\s*#region 92\b' })
        $close = @(0..($lines.Count - 1) | Where-Object { $lines[$_] -match '^\s*#endregion 92\b' })
        $open.Count | Should -Be 1 -Because 'one #region 92 line'
        $close.Count | Should -Be 1 -Because 'one #endregion 92 line'
        $from = $open[0] + 2; $to = $close[0]   # the region's own lines, 1-based
        $inRegion = { param($n) $n.Extent.StartLineNumber -ge $from -and $n.Extent.EndLineNumber -le $to }
        # The check means something only on the region's real code.
        $defined = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true) |
            Where-Object { & $inRegion $_ } | ForEach-Object { $_.Name })
        foreach ($f in 'Get-MemoryDetail', 'ConvertFrom-WslConfig', 'Get-WslReading', 'Get-TopPrograms', 'New-WorkstationContext', 'Invoke-WorkstationTick') {
            $defined | Should -Contain $f -Because 'region 92 defines it'
        }
        # Commands, by name and common alias.
        $commands = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) |
            Where-Object { & $inRegion $_ } | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        foreach ($c in 'Get-Process', 'gps', 'ps', 'Get-CimInstance', 'gcim', 'Get-WmiObject', 'gwmi', 'Get-Content', 'gc', 'cat', 'type') {
            $commands | Should -Not -Contain $c -Because 'region 92 gets its readings through $Readers'
        }
        # Types and clock calls, in the region's code with its comments blanked out.
        $chars = [IO.File]::ReadAllText($path).ToCharArray()
        foreach ($t in $tokens) {
            if ($t.Kind -ne 'Comment') { continue }
            for ($i = $t.Extent.StartOffset; $i -lt $t.Extent.EndOffset; $i++) { if ($chars[$i] -ne "`n" -and $chars[$i] -ne "`r") { $chars[$i] = ' ' } }
        }
        $code = ((New-Object string (, $chars)) -split "`n")[($from - 1)..($to - 1)] -join "`n"
        $code | Should -Not -Match 'PerformanceCounterCategory'
        $code | Should -Not -Match '\[\s*(System\.)?IO\.File\s*\]'
        $code | Should -Not -Match '\[\s*(System\.)?DateTime(Offset)?\s*\]\s*::\s*(UtcNow|Now|Today)\b'
    }
}
#endregion 92
#region 93 The AI server boundary (#93, test plan 6.13; spec Q9 and section 6; plan Global Constraints)
Describe 'T93-05 the AI server boundary in the code' {
    BeforeAll {
        # A script's text with its comments blanked out (offsets kept), and its syntax tree from the same parse.
        function Get-CodeView([string]$Path) {
            $text = [IO.File]::ReadAllText($Path)
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
            $chars = $text.ToCharArray()
            foreach ($t in $tokens) {
                if ($t.Kind -ne 'Comment') { continue }
                for ($i = $t.Extent.StartOffset; $i -lt $t.Extent.EndOffset; $i++) { if ($chars[$i] -ne "`n") { $chars[$i] = ' ' } }
            }
            @{ Code = (-join $chars); Ast = $ast }
        }
        function Remove-Extent([string]$Code, $Extent) {
            $chars = $Code.ToCharArray()
            for ($i = $Extent.StartOffset; $i -lt $Extent.EndOffset; $i++) { if ($chars[$i] -ne "`n") { $chars[$i] = ' ' } }
            -join $chars
        }
        # Every way of starting wsl, or a Linux distro that runs inside it, outside comments: a wsl, bash, distro
        # launcher (ubuntu*.exe, debian.exe, kali.exe, opensuse*.exe and the like) or wslapi command, a string naming
        # one with .exe or .dll, a bare launcher name as an argument (Start-Process wsl), a 'wsl ...' or 'bash -...'
        # command line, a path to one ('\wsl', \wsl$, '\ubuntu.exe'), or the wslapi calls (WslLaunch*).
        # 'WSL VM', vmmemWSL, .wslconfig and [wsl2] are fine, and so is a member or key named wsl ($State.wsl,
        # $State['wsl'], @{ wsl = ... }): reading the WSL VM's numbers starts nothing.
        $script:Launchers = 'wsl|wslg|wslapi|bash|ubuntu\d*|debian|kali(-linux)?|opensuse[\w.-]*|sles[\w.-]*|oraclelinux[\w.-]*|archlinux|fedora\w*|alpine|pengwin'
        function Get-TextView([string]$Text) {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
            @{ Code = $Text; Ast = $ast }
        }
        function Find-WslUse($View) {
            $found = New-Object System.Collections.Generic.List[string]
            foreach ($c in $View.Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                $name = $c.GetCommandName()
                if ($name -and $name -match "(?i)(^|[\/])($Launchers)(\.exe|\.dll)?$") { $found.Add("line $($c.Extent.StartLineNumber): command $name") }
            }
            $strings = $View.Ast.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -or $n -is [Management.Automation.Language.ExpandableStringExpressionAst] }, $true)
            foreach ($s in $strings) {
                $v = [string]$s.Value
                $p = $s.Parent
                $isMember = $p -is [Management.Automation.Language.MemberExpressionAst] -and [object]::ReferenceEquals($p.Member, $s)
                $isKey = ($p -is [Management.Automation.Language.HashtableAst] -and @($p.KeyValuePairs | Where-Object { [object]::ReferenceEquals($_.Item1, $s) }).Count -gt 0) -or
                    ($p -is [Management.Automation.Language.IndexExpressionAst] -and [object]::ReferenceEquals($p.Index, $s))
                if (($v -match "(?i)^($Launchers)(\.exe|\.dll)?$" -and -not $isMember -and -not $isKey) -or
                    $v -match "(?i)\b($Launchers)\.(exe|dll)\b" -or $v -match '(?i)WslLaunch|wslapi' -or
                    $v -match "(?i)(^|[\s\\/""'])($Launchers)\s+-" -or $v -cmatch '(^|[\s"''&;|(])wsl\s' -or
                    $v -match "(?i)\\($Launchers)(\.exe)?(\s|$|""|')" -or $v -match '(?i)\\wsl') {
                    $found.Add("line $($s.Extent.StartLineNumber): '$v'")
                }
            }
            $found.ToArray()   # unrolled: nothing when there is no wsl
        }
        function Get-StringValues($View) {
            @($View.Ast.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -or $n -is [Management.Automation.Language.ExpandableStringExpressionAst] }, $true) | ForEach-Object { [string]$_.Value })
        }
        # ComfyUI's other endpoints, with or without its /api prefix: prompts, history, images, uploads, unloading models.
        $script:ForbiddenPaths = '(?i)/(queue|history|ws|view|interrupt|upload|free)\b'
        $script:NetworkApis = '(?i)WebRequest|WebClient|HttpClient|RestMethod|TcpClient|TcpListener|UdpClient|Net\.Sockets|\bSockets?\b|BitsTransfer|DownloadString|DownloadFile|ServicePoint'
        $script:WsModule = Get-CodeView (Join-Path (Get-RepoRoot) 'modules\Workstation.psm1')
        $script:WsEntry = Get-CodeView (Join-Path (Get-RepoRoot) 'SRRVRR.ps1')
        $script:Reader = $WsModule.Ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Read-LocalHttp' }, $true)
    }
    It 'T93-05 Find-WslUse catches every way of starting wsl or a Linux distro in sample lines' {
        $bad = @(
            'wsl.exe -l', 'wsl -d Ubuntu', 'Start-Process wsl', "Start-Process 'wsl.exe'", '& "C:\Windows\System32\wsl.exe" --status',
            '$x = ''wsl --shutdown''', 'cmd /c "wsl -e ls"', 'bash -c "ls"', 'bash.exe -c ls', "Start-Process bash", '& C:\Windows\System32\bash.exe',
            'ubuntu.exe run ls', 'ubuntu2204.exe', 'ubuntu2404.exe run ls', 'debian.exe', 'kali.exe', 'opensuse-leap-15.exe', 'opensuse42.exe',
            'Start-Process "C:\Apps\x\WindowsApps\Ubuntu.exe"', 'cmd /c "bash -lc ls"',
            '[DllImport("wslapi.dll")] $x', "Add-Type 'WslLaunch'", '$h = WslLaunchInteractive', "Add-Type -Path 'wslapi'",
            '$p = ''\wsl$\Ubuntu\home'''
        )
        foreach ($line in $bad) { @(Find-WslUse (Get-TextView $line)).Count | Should -BeGreaterThan 0 -Because "[$line] starts wsl or a distro" }
    }
    It 'T93-05 Find-WslUse passes the allowed uses in sample lines (vmmemWSL, .wslconfig, the wsl key, WSL VM text)' {
        $ok = @(
            '$n = ''vmmemWSL''', '$p = ''C:\Apps\x\.wslconfig''', '$s = $State.wsl', '$s = $State[''wsl'']', '$h = @{ wsl = 1 }', '$h = @{ ''wsl'' = 1 }',
            '$t = ''WSL VM''', '$t = "WSL VM: $x"', '# wsl.exe -l is a comment', '$c = ''[wsl2]''', '$s = $State.bash',
            '$t = ''Debian is a distro''', '$t = ''the bash shell'''
        )
        foreach ($line in $ok) { @(Find-WslUse (Get-TextView $line)).Count | Should -Be 0 -Because "[$line] starts nothing" }
    }
    It 'T93-05 Read-LocalHttp is a GET to the literal http://127.0.0.1:, with no proxy, no redirects, no keep-alive and no body' {
        $Reader | Should -Not -BeNullOrEmpty -Because 'modules\Workstation.psm1 defines Read-LocalHttp'
        $fn = $WsModule.Code.Substring($Reader.Extent.StartOffset, $Reader.Extent.EndOffset - $Reader.Extent.StartOffset)
        $fn | Should -Match 'HttpWebRequest'
        $fn | Should -Match '[''"]http://127\.0\.0\.1:[''"]'
        $fn | Should -CMatch '[''"]GET[''"]'
        $fn | Should -Match '(?i)\.Method\s*=\s*[''"]GET[''"]'
        $fn | Should -Match '(?i)\.Proxy\s*=\s*\$null'
        $fn | Should -Match '(?i)\.AllowAutoRedirect\s*=\s*\$false'
        $fn | Should -Match '(?i)\.KeepAlive\s*=\s*\$false'
        $fn | Should -Not -Match '(?i)GetRequestStream|\.Host\s*=|\.ContentLength\s*=|\.Credentials\s*=|UseDefaultCredentials|CookieContainer'
    }
    It 'T93-05 in the module only Read-LocalHttp does network I/O; every URL is http://127.0.0.1:; GET only; no wsl; no other ComfyUI path' {
        $Reader | Should -Not -BeNullOrEmpty -Because 'modules\Workstation.psm1 defines Read-LocalHttp'
        $Listen = $WsModule.Ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LocalListenPorts' }, $true)
        $Listen | Should -Not -BeNullOrEmpty -Because 'the listener lookup is the one other place that touches the network stack, and it only lists listeners'
        $listenFn = $WsModule.Code.Substring($Listen.Extent.StartOffset, $Listen.Extent.EndOffset - $Listen.Extent.StartOffset)
        $listenFn | Should -Match 'GetActiveTcpListeners'
        $listenFn | Should -Not -Match '(?i)Connect|Send|Receive|Accept|Begin|Start|Open|Create|WebRequest|WebClient|HttpClient'
        $Conn = $WsModule.Ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-LocalPort' }, $true)
        $Conn | Should -Not -BeNullOrEmpty -Because 'the bounded connect is the one other network call, for ports the listener table does not show'
        $connFn = $WsModule.Code.Substring($Conn.Extent.StartOffset, $Conn.Extent.EndOffset - $Conn.Extent.StartOffset)
        $connFn | Should -Match 'BeginConnect\(\s*.127\.0\.0\.1.,'
        $connFn | Should -Not -Match '(?i)GetStream|\.Write|\.Send|Client\.Client|UdpClient|WebRequest|WebClient|HttpClient|localhost|0\.0\.0\.0|\[::1\]'
        $connFn | Should -Match '(?i)ValidateRange\(1024, 65535\)'
        (Remove-Extent (Remove-Extent (Remove-Extent $WsModule.Code $Reader.Extent) ($Listen.Extent)) $Conn.Extent) | Should -Not -Match $NetworkApis
        foreach ($m in [regex]::Matches($WsModule.Code, '(?i)\b[a-z][a-z0-9+.-]*://[^\s''"]*')) { $m.Value | Should -Match '^http://127\.0\.0\.1:' }
        $WsModule.Code | Should -Not -Match '(?i)\blocalhost\b|\[::1\]|0\.0\.0\.0'
        $WsModule.Code | Should -Not -Match '(?i)[''"](POST|PUT|DELETE|PATCH|HEAD|OPTIONS|CONNECT|TRACE)[''"]'
        Find-WslUse $WsModule | Should -BeNullOrEmpty
        $WsModule.Code | Should -Not -Match $ForbiddenPaths
        # ComfyUI's paths are lower case; the upper-case switches are taskkill's (/T /F /PID, Invoke-SmiProbe's timeout).
        @(Get-StringValues $WsModule | Where-Object { $_ -cmatch '^/[a-z_]' } | Sort-Object -Unique) | Should -Be @('/prompt', '/system_stats')
        @(Get-StringValues $WsModule | Where-Object { $_ -cmatch '^/[A-Z]' } | Sort-Object -Unique) | Should -Be @('/F', '/PID', '/T')
    }
    It 'T93-05 SRRVRR.ps1 reaches the AI server only through Read-LocalHttp, runs no wsl, and no other module reaches it (no relay)' {
        @($WsEntry.Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Read-LocalHttp' }, $true)).Count |
            Should -BeGreaterThan 0 -Because 'the startup probe and the Http reader call Read-LocalHttp'
        Find-WslUse $WsEntry | Should -BeNullOrEmpty
        $WsEntry.Code | Should -Not -Match $ForbiddenPaths
        $WsEntry.Code | Should -Not -Match '(?i)HttpWebRequest|WebClient|HttpClient|TcpClient'
        # The web cmdlets SRRVRR.ps1 already uses are for Plex only.
        $web = @($WsEntry.Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in 'Invoke-WebRequest', 'Invoke-RestMethod', 'iwr', 'irm', 'curl', 'wget' }, $true))
        foreach ($c in $web) { $c.Extent.Text | Should -Match '\$plexUrl' -Because "line $($c.Extent.StartLineNumber) is a web request" }
        foreach ($f in Get-ChildItem (Join-Path (Get-RepoRoot) 'modules') -Filter '*.psm1') {
            Find-WslUse (Get-CodeView $f.FullName) | Should -BeNullOrEmpty -Because "$($f.Name) starts no wsl, bash or distro"
        }
        # ValheimPlayers.psm1 posts joins and leaves to a Discord webhook; Release.psm1 and ControlApp.psm1 (SRRVRR Control) ask GitHub for releases and read this copy's own /stats on 127.0.0.1 (never the AI server).
        foreach ($f in Get-ChildItem (Join-Path (Get-RepoRoot) 'modules') -Filter '*.psm1' | Where-Object { $_.Name -notin 'Workstation.psm1', 'ValheimPlayers.psm1', 'Release.psm1', 'ControlApp.psm1' }) {
            (Get-CodeView $f.FullName).Code | Should -Not -Match "(?i)Read-LocalHttp|Invoke-WorkstationTick|$($NetworkApis.Substring(4))" -Because "$($f.Name) never reaches the AI server"
        }
    }
}
#endregion 93
#region 100 The 24-hour history: one list of lines, numbers only, files only under the history folder (#100, test plan 6.14)
Describe 'T100-22 the history lines and the 24-hour files in the code' {
    BeforeAll {
        $script:DayPath = Join-Path (Get-RepoRoot) 'modules\DayHistory.psm1'
        $script:CountersPath = Join-Path (Get-RepoRoot) 'modules\Counters.psm1'
        Import-Module $DayPath -Force
        Import-Module $CountersPath -Force
        $script:Twelve = @('cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes', 'valheimPlayers', 'vram', 'vramShared', 'gpuPower')

        # The names of the variables an AST uses, without a scope prefix.
        function Get-VarNames($Ast) {
            if ($null -eq $Ast) { return }
            @($Ast.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true) |
                ForEach-Object { $_.VariablePath.UserPath -replace '^(script|local|private|global):', '' })
        }
        # The variable an assignment (or a method call such as .Add) changes: $x, [type]$x, $x.y and $x[k] all change $x.
        function Get-TargetName($Ast) {
            $a = $Ast
            while ($true) {
                if ($a -is [Management.Automation.Language.AttributedExpressionAst]) { $a = $a.Child }   # [type]$x, as ConvertExpressionAst
                elseif ($a -is [Management.Automation.Language.MemberExpressionAst]) { $a = $a.Expression }
                elseif ($a -is [Management.Automation.Language.IndexExpressionAst]) { $a = $a.Target }
                else { break }
            }
            if ($a -is [Management.Automation.Language.VariableExpressionAst]) { $a.VariablePath.UserPath -replace '^(script|local|private|global):', '' }
        }
        # Every file-system write in a script that may not land under its function's $Folder, as "line N: what".
        #
        # The check is about where a path comes from, not what it is at run time: inside each function, $Folder (a
        # parameter of that name) counts as "from the folder", and so does every variable assigned from an expression
        # that uses one (.Add on a list, and a foreach over such a list, count too), until nothing new is added.
        # A write must then take its path (its target object, for an instance method) from such a variable or from an
        # expression that uses one. Writes are: [IO.File] and [IO.Directory] calls other than the read-only ones;
        # .Delete, .MoveTo, .CopyTo, .Create, .CreateText, .AppendText, .OpenWrite and .Replace on any object; the
        # cmdlets that create, change, move or remove items; New-Object or ::new of a StreamWriter, BinaryWriter or a
        # FileStream not opened for Read; and a redirection to anything but $null. Code outside a function has no
        # $Folder, so any write there counts. It is lenient on purpose about what else a variable holds (an expression
        # using $Folder and something else passes): the aim is that no write path comes from anywhere but $Folder.
        function Find-WriteOutsideFolder($Ast) {
            $found = New-Object System.Collections.Generic.List[string]
            $sets = @{}
            foreach ($f in @($Ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true))) {
                $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                $params = @($f.Parameters) + @(if ($f.Body.ParamBlock) { $f.Body.ParamBlock.Parameters })
                if (@($params | Where-Object { $_ -and $_.Name.VariablePath.UserPath -eq 'Folder' }).Count) { [void]$set.Add('Folder') }
                $assigns = @($f.Body.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] }, $true))
                $loops = @($f.Body.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] }, $true))
                $adds = @($f.Body.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and -not $n.Static -and
                    $n.Member.Extent.Text -in 'Add', 'AddRange', 'Enqueue', 'Push', 'Insert' }, $true))
                do {
                    $before = $set.Count
                    foreach ($a in $assigns) { $t = Get-TargetName $a.Left; if ($t -and @(Get-VarNames $a.Right | Where-Object { $set.Contains($_) }).Count) { [void]$set.Add($t) } }
                    foreach ($l in $loops) { if (@(Get-VarNames $l.Condition | Where-Object { $set.Contains($_) }).Count) { [void]$set.Add($l.Variable.VariablePath.UserPath) } }
                    foreach ($m in $adds) {
                        $t = Get-TargetName $m.Expression
                        $argVars = @(foreach ($x in @($m.Arguments)) { Get-VarNames $x })
                        if ($t -and @($argVars | Where-Object { $set.Contains($_) }).Count) { [void]$set.Add($t) }
                    }
                } while ($set.Count -ne $before)
                $sets[$f.Extent.StartOffset] = $set
            }
            # True when every one of Exprs uses a variable from the folder of the function around Node.
            $fromFolder = {
                param($Node, [object[]]$Exprs)
                $p = $Node.Parent
                while ($p -and $p -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $p = $p.Parent }
                if (-not $p) { return $false }
                $set = $sets[$p.Extent.StartOffset]
                if (-not @($Exprs).Count) { return $false }
                foreach ($e in $Exprs) { if (-not @(Get-VarNames $e | Where-Object { $set.Contains($_) }).Count) { return $false } }
                $true
            }
            $readOnly = 'Exists', 'ReadAllText', 'ReadAllLines', 'ReadAllBytes', 'ReadLines', 'OpenRead', 'OpenText', 'GetAttributes',
                'GetCreationTime', 'GetCreationTimeUtc', 'GetLastAccessTime', 'GetLastAccessTimeUtc', 'GetLastWriteTime', 'GetLastWriteTimeUtc',
                'GetFiles', 'GetDirectories', 'GetFileSystemEntries', 'EnumerateFiles', 'EnumerateDirectories', 'EnumerateFileSystemEntries',
                'GetCurrentDirectory', 'GetParent', 'GetDirectoryRoot', 'GetLogicalDrives'
            $writers = '(?i)^(System\.)?IO\.(StreamWriter|BinaryWriter|FileStream)$'
            $readAccess = 'FileAccess\]::Read\b(?!Write)'
            foreach ($m in @($Ast.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true))) {
                $name = $m.Member.Extent.Text.Trim("'", '"')
                $where = "line $($m.Extent.StartLineNumber): $($m.Extent.Text)"
                if ($m.Static -and $m.Expression -is [Management.Automation.Language.TypeExpressionAst]) {
                    $type = $m.Expression.TypeName.FullName
                    if ($type -match '(?i)^(System\.)?IO\.(File|Directory)$' -and $readOnly -notcontains $name) {
                        $paths = @($m.Arguments | Select-Object -First $(if ($name -in 'Move', 'Copy', 'Replace') { 2 } else { 1 }))
                        if (-not (& $fromFolder $m $paths)) { $found.Add($where) }
                    } elseif ($type -match $writers -and $name -eq 'new' -and $m.Extent.Text -notmatch $readAccess) {
                        if (-not (& $fromFolder $m @($m.Arguments | Select-Object -First 1))) { $found.Add($where) }
                    }
                } elseif (-not $m.Static -and $name -in 'Delete', 'MoveTo', 'CopyTo', 'Create', 'CreateText', 'AppendText', 'OpenWrite', 'Replace') {
                    if (-not (& $fromFolder $m @($m.Expression))) { $found.Add($where) }
                }
            }
            $writeCommands = 'Set-Content', 'Add-Content', 'Clear-Content', 'Out-File', 'Tee-Object', 'New-Item', 'Remove-Item', 'Move-Item',
                'Copy-Item', 'Rename-Item', 'Set-Item', 'Export-Clixml', 'Export-Csv', 'sc', 'ac', 'clc', 'ni', 'ri', 'rm', 'rmdir', 'del',
                'erase', 'rd', 'mi', 'move', 'mv', 'cpi', 'copy', 'cp', 'rni', 'ren', 'si', 'md', 'mkdir', 'epcsv', 'tee'
            foreach ($c in @($Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))) {
                $name = $c.GetCommandName()
                $where = "line $($c.Extent.StartLineNumber): $($c.Extent.Text)"
                $rest = @($c.CommandElements | Select-Object -Skip 1)
                if ($name -and $writeCommands -contains $name) {
                    $vars = @(foreach ($x in $rest) { Get-VarNames $x })
                    if (-not $vars.Count -or -not (& $fromFolder $c @($rest | Where-Object { @(Get-VarNames $_).Count } | Select-Object -First 1))) { $found.Add($where) }
                }
                if ($name -eq 'New-Object' -and $c.Extent.Text -match '(?i)\bNew-Object\s+(-TypeName\s+)?(System\.)?IO\.(StreamWriter|BinaryWriter|FileStream)\b' -and $c.Extent.Text -notmatch $readAccess) {
                    $ctorArgs = @($rest | Where-Object { $_ -isnot [Management.Automation.Language.CommandParameterAst] -and $_.Extent.Text -notmatch '(?i)^(System\.)?IO\.' })
                    if (-not (& $fromFolder $c @($ctorArgs | Select-Object -First 1))) { $found.Add($where) }
                }
            }
            foreach ($r in @($Ast.FindAll({ param($n) $n -is [Management.Automation.Language.FileRedirectionAst] }, $true))) {
                if ($r.Location.Extent.Text -eq '$null') { continue }
                if (-not (& $fromFolder $r @($r.Location))) { $found.Add("line $($r.Extent.StartLineNumber): $($r.Extent.Text)") }
            }
            $found.ToArray()   # unrolled: nothing when every write is under $Folder
        }
        function Get-Ast([string]$Text) { [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$null) }
    }
    It 'T100-22 $script:AllHistoryLines is exactly the 12 names, and no other script lists them all' {
        & (Get-Module DayHistory) { $script:AllHistoryLines } | Should -BeExactly $Twelve
        $files = @(Get-ChildItem (Join-Path (Get-RepoRoot) 'modules') -Filter '*.psm1') + @(Get-Item (Join-Path (Get-RepoRoot) 'SRRVRR.ps1'))
        $lists = foreach ($f in $files) {
            foreach ($a in (Get-ScriptAst $f.FullName).FindAll({ param($n) $n -is [Management.Automation.Language.ArrayLiteralAst] }, $true)) {
                $values = @($a.Elements | Where-Object { $_ -is [Management.Automation.Language.StringConstantExpressionAst] } | ForEach-Object { $_.Value })
                if (@($Twelve | Where-Object { $values -ccontains $_ }).Count -eq $Twelve.Count) { "$($f.Name):$($a.Extent.StartLineNumber)" }
            }
        }
        @($lists).Count | Should -Be 1 -Because "the 12 names are listed once ($(@($lists) -join ', '))"
        @($lists)[0] | Should -Match '^DayHistory\.psm1:'
    }
    It 'T100-22 Get-HistoryLineSet returns only those names, once each, in their order, for every combination of its inputs' {
        $subsets = @(@(), @('Plex'), @('Valheim'), @('Plex', 'Valheim'), @('Valheim', 'Plex'))
        $n = 0
        foreach ($ws in $true, $false) { foreach ($svc in $subsets) { foreach ($gpu in $true, $false) { foreach ($smi in $true, $false) { foreach ($prefix in 'none', 'clocks_event_reasons') {
            $why = "Workstation $ws, Services [$($svc -join ',')], Gpu $gpu, Smi $smi, SmiPrefix $prefix"
            $set = @(Get-HistoryLineSet -Plan @{ Workstation = $ws } -Services $svc -Gpu $gpu -Smi $smi -SmiPrefix $prefix)
            @($set | Where-Object { $Twelve -cnotcontains $_ }) | Should -BeNullOrEmpty -Because $why
            @($set | Select-Object -Unique).Count | Should -Be $set.Count -Because "$why (no name twice)"
            $set | Should -BeExactly @($Twelve | Where-Object { $set -ccontains $_ }) -Because "$why (in the order of the 12)"
            foreach ($always in 'cpu', 'mem', 'gpu', 'rx', 'tx') { $set | Should -Contain $always -Because $why }
            $n++
        } } } } }
        $n | Should -Be 80
    }
    It 'T100-22 Get-HistoryReadings handles each of the 12 names: a number from a full state' {
        $state = @{ cpu = 12.5; memUsed = 3337; gpu = 40; gpuTemp = 65; rx = 1500.5; tx = 200; gpuPower = 180.25
                    gpuMem = 2.5 * 1GB; gpuShared = 0.5 * 1GB
                    activity = @{ Plex = @{ streams = 3; transcoding = 1; items = @() }; Valheim = @{ players = 4; maxPlayers = 10; names = @() } } }
        foreach ($name in $Twelve) {
            $r = @(Get-HistoryReadings -State $state -TotalRam 10000 -Lines @($name))
            $r.Count | Should -Be 1 -Because $name
            $r[0] | Should -BeOfType [double]
            [double]::IsNaN($r[0]) | Should -BeFalse -Because "$name has a reading in a full state"
        }
    }
    It 'T100-22 no *-Csv cmdlet is used in DayHistory.psm1 or Counters.psm1' {
        foreach ($p in $DayPath, $CountersPath) {
            $names = @((Get-ScriptAst $p).FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
            @($names | Where-Object { $_ -match '(?i)-Csv$|^(epcsv|ipcsv)$' }) | Should -BeNullOrEmpty -Because (Split-Path -Leaf $p)
        }
    }
    It 'T100-22 the write check finds writes that don''t come from $Folder in sample code, and passes ones that do' {
        $bad = @(
            'function F { param([string]$Folder) [IO.File]::WriteAllText(''C:\x.txt'', ''a'') }'
            'function F { param([string]$Folder) $p = Join-Path $env:TEMP ''x''; [IO.File]::AppendAllText($p, ''a'') }'
            'function F { param([string]$Folder) [System.IO.File]::Delete($env:TEMP + ''\x'') }'
            'function F { param([string]$Folder) [IO.File]::Move([IO.Path]::Combine($Folder, ''a''), ''C:\b'') }'
            'function F { param([string]$Path) [IO.File]::Delete($Path) }'
            'function F { param([string]$Folder) [IO.Directory]::CreateDirectory(''C:\elsewhere'') }'
            'function F { param([string]$Folder) Set-Content -LiteralPath "$env:TEMP\x" -Value 1 }'
            'function F { param([string]$Folder) ''x'' | Out-File C:\out.txt }'
            'function F { param([string]$Folder) ''x'' > C:\out.txt }'
            'function F { param([string]$Folder) $w = New-Object IO.StreamWriter ''C:\x''; $w.Dispose() }'
            'function F { param([string]$Folder) $s = New-Object IO.FileStream -ArgumentList ''C:\x'', ([IO.FileMode]::Create) }'
            'function F { param([string]$Folder) (New-Object IO.FileInfo ''C:\x'').Delete() }'
            '[IO.File]::WriteAllText([IO.Path]::Combine($Folder, ''x''), ''a'')'
        )
        foreach ($code in $bad) { @(Find-WriteOutsideFolder (Get-Ast $code)).Count | Should -BeGreaterThan 0 -Because "[$code] writes outside `$Folder" }
        $good = @(
            'function F { param([string]$Folder) $p = [IO.Path]::Combine($Folder, ''a.csv''); [IO.File]::AppendAllText($p, ''x'') }'
            'function F { param([string]$Folder) [void][IO.Directory]::CreateDirectory($Folder); $b = $Folder + ''\a.bad''; [IO.File]::Move([IO.Path]::Combine($Folder, ''a''), $b) }'
            'function F { param([string]$Folder) foreach ($fi in (New-Object IO.DirectoryInfo -ArgumentList $Folder).GetFiles()) { $fi.Delete() } }'
            'function F { param([string]$Folder) $k = New-Object System.Collections.Generic.List[object]; foreach ($fi in [IO.Directory]::GetFiles($Folder)) { $k.Add(@{ I = $fi }) }; foreach ($x in $k) { [IO.File]::Delete($x.I) } }'
            'function F { param([string]$Path) [IO.File]::ReadAllText($Path); $s = New-Object IO.FileStream -ArgumentList $Path, ([IO.FileMode]::Open), ([IO.FileAccess]::Read); [IO.File]::Exists(''C:\x'') }'
        )
        foreach ($code in $good) { @(Find-WriteOutsideFolder (Get-Ast $code)) | Should -BeNullOrEmpty -Because "[$code] writes only under `$Folder" }
    }
    It 'T100-22 DayHistory.psm1 writes only under its $Folder, and its C# touches no files' {
        $ast = Get-ScriptAst $DayPath
        Find-WriteOutsideFolder $ast | Should -BeNullOrEmpty
        # The check means something only on the module's real writes: it finds them.
        $writes = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and
            $n.Expression -is [Management.Automation.Language.TypeExpressionAst] -and $n.Expression.TypeName.FullName -match '^(System\.)?IO\.(File|Directory)$' -and
            $n.Member.Extent.Text -in 'AppendAllText', 'Move', 'Delete', 'CreateDirectory' }, $true))
        $writes.Count | Should -BeGreaterOrEqual 4
        $csharp = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-Type' }, $true) |
            ForEach-Object { $_.CommandElements } | Where-Object { $_ -is [Management.Automation.Language.StringConstantExpressionAst] -and $_.Value.Length -gt 200 } | ForEach-Object { $_.Value })
        $csharp.Count | Should -BeGreaterThan 0 -Because 'DayHistory.psm1 compiles the store and the CSV lines'
        foreach ($code in $csharp) { $code | Should -Not -Match '\bSystem\.IO\b|\bFile\s*\.|\bDirectory\s*\.|FileStream|StreamWriter|FileInfo|DirectoryInfo|\bPath\s*\.' }
    }
    It 'T100-22 DayHistory.psm1 and Counters.psm1 are ASCII' {
        foreach ($p in $DayPath, $CountersPath) {
            $bytes = [IO.File]::ReadAllBytes($p)
            $at = [Array]::FindIndex($bytes, [Predicate[byte]] { param($b) $b -gt 127 })
            $at | Should -Be -1 -Because "$(Split-Path -Leaf $p) is ASCII (first other byte at offset $at)"
        }
    }
}
#endregion 100

Describe 'T110-12 the Discord module talks only to Discord' {
    It 'T110-12 ValheimPlayers.psm1 never reaches the AI server, and its only address is the setting' {
        $code = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\ValheimPlayers.psm1'))
        $code | Should -Not -Match '(?i)Read-LocalHttp|Invoke-WorkstationTick|127\.0\.0\.1|localhost'
        foreach ($m in [regex]::Matches($code, '(?i)\b[a-z][a-z0-9+.-]*://[^\s''"`]*')) { $m.Value | Should -Match '^https://(steamcommunity\.com/|raw\.githubusercontent\.com/nscarritt/SRRVRR/main/web/img/srrvrr-512\.png$)' }   # the Steam link, and the logo Discord shows as the avatar (#133); SRRVRR never fetches either
    }
}

Describe 'T181-30 where SRRVRR talks to Discord' {
    It 'T181-30 only the notice sender and the player block send or edit, and the sessions module has no address and no network call' {
        $ast = Get-ScriptAst $EntryPath
        $calls = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in 'Send-DiscordWebhook', 'Edit-DiscordWebhook' }, $true))
        $calls.Count | Should -BeGreaterThan 0
        foreach ($c in $calls) {
            $p = $c.Parent; while ($p -and $p -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $p = $p.Parent }
            $p.Name | Should -BeIn 'Send-EventNotice', 'Send-PlayerNotice', 'Start-PlayerWatch'
        }
        $code = [IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'modules\Sessions.psm1'))
        $code | Should -Not -Match '(?i)https?:|WebRequest|HttpClient|RestMethod|Sockets|IO\.File|Set-Content|Add-Content|Out-File'
    }
    It 'T181-30 every name is cleaned before the sessions see it' {
        $f = (Get-ScriptAst $EntryPath).Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-PlayerWatch' }, $true).Extent.Text
        $f.IndexOf('Get-SafePlayerName') | Should -BeGreaterThan 0
        $f.IndexOf('Get-SafePlayerName') | Should -BeLessThan $f.IndexOf('playerBook.Apply')
    }
}
