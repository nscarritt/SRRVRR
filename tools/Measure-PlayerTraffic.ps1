# Records what Windows and Valheim's log show about each player's connection, for one evening on the server
# (docs\specs\2026-12-27-srrvrr-session-reports-design.md, D6; the steps are in docs\uat\181-player-traffic.md).
# Read-only: it listens to Windows' network events in a trace session of its own (never SRRVRR's) and follows the log. It
# writes one text file with counts, silences and the log lines that matter, with every Steam ID, name and address
# replaced by a number. Self-contained, so this one file can be copied to the server.
# Needs administrator. Stop it with Ctrl+C; the file is written then, and once a minute before that.
# -ProcessId is for the tests only: follow that process instead of looking for valheim_server by name.
param(
    [string]$LogFile = 'C:\ServerApps\Logs\Valheim-console.log',
    [int]$Port = 2456,
    [double]$Hours = 4,
    [string]$OutFile = '.\player-traffic.txt',
    [int]$ProcessId = 0,
    [switch]$LoadOnly
)

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

public class SrrProbePeer {
    public int Number;
    public uint Address;
    public long FirstMs, LastMs, In, Out;
    public long[] Buckets = new long[5];
    public List<long[]> Silences = new List<long[]>();   // [start ms, length ms], 1 s or more, the first 500
}

public static class SrrTrafficProbe {
    const string SessionName = "SRRVRRTrafficProbe";
    static readonly Guid KernelNetwork = new Guid("7DD42A49-5329-4832-8DFD-43D979153A88");
    static readonly string[] Names = { "<250", "250-1000", "1000-2000", "2000-5000", ">5000" };
    delegate void EventRecordCallback(IntPtr record);
    static EventRecordCallback callback;   // must stay referenced while the trace runs
    static readonly object gate = new object();
    static readonly Dictionary<ulong, SrrProbePeer> peers = new Dictionary<ulong, SrrProbePeer>();
    static readonly Dictionary<int, long> others = new Dictionary<int, long>();
    static long ipv6;
    public static volatile int Pid;
    public static volatile int GamePort;
    public static string Error = "";
    public static string LastError = "";
    public static string SentFields = "none seen", ReceivedFields = "none seen";   // which end held the game port

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int StartTraceW(out ulong handle, string name, IntPtr properties);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int ControlTraceW(ulong handle, string name, IntPtr properties, uint code);
    [DllImport("advapi32.dll")]
    static extern int EnableTraceEx2(ulong handle, ref Guid provider, uint controlCode, byte level,
        ulong matchAny, ulong matchAll, uint timeout, IntPtr parameters);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern ulong OpenTraceW(IntPtr logfile);
    [DllImport("advapi32.dll")]
    static extern int ProcessTrace(ulong[] handles, uint count, IntPtr start, IntPtr end);

    public static int Bucket(double ms) { return ms < 250 ? 0 : ms < 1000 ? 1 : ms < 2000 ? 2 : ms <= 5000 ? 3 : 4; }
    public static string BucketName(double ms) { return Names[Bucket(ms)]; }

    static IntPtr Zeroed(int size) {
        IntPtr p = Marshal.AllocHGlobal(size);
        for (int i = 0; i < size; i++) Marshal.WriteByte(p, i, 0);
        return p;
    }
    // EVENT_TRACE_PROPERTIES, as ProcessNetTrace in SRRVRR.ps1 sets it.
    static IntPtr NewProperties() {
        int size = 120 + 1024 * 2;
        IntPtr p = Zeroed(size);
        Marshal.WriteInt32(p, 0, size);
        Marshal.WriteInt32(p, 40, 1);
        Marshal.WriteInt32(p, 44, 0x00020000);
        Marshal.WriteInt32(p, 48, 64);
        Marshal.WriteInt32(p, 52, 16);
        Marshal.WriteInt32(p, 56, 128);
        Marshal.WriteInt32(p, 64, 0x100);
        Marshal.WriteInt32(p, 68, 1);
        Marshal.WriteInt32(p, 116, 120);
        return p;
    }
    public static void Stop() {
        IntPtr p = NewProperties();
        ControlTraceW(0, SessionName, p, 1);
        Marshal.FreeHGlobal(p);
    }
    public static bool Start() {
        if (IntPtr.Size != 8) { Error = "needs 64-bit PowerShell"; return false; }
        Stop();   // a session left behind by an earlier run of this tool
        ulong session;
        IntPtr props = NewProperties();
        int rc = StartTraceW(out session, SessionName, props);
        Marshal.FreeHGlobal(props);
        if (rc != 0) { Error = rc == 5 ? "needs administrator" : "StartTrace error " + rc; return false; }
        Guid provider = KernelNetwork;
        rc = EnableTraceEx2(session, ref provider, 1, 5, ulong.MaxValue, 0, 0, IntPtr.Zero);
        if (rc != 0) { Error = "EnableTrace error " + rc; Stop(); return false; }
        IntPtr log = Zeroed(448);
        Marshal.WriteIntPtr(log, 8, Marshal.StringToHGlobalUni(SessionName));
        Marshal.WriteInt32(log, 28, 0x100 | 0x10000000);
        callback = OnEvent;
        Marshal.WriteIntPtr(log, 424, Marshal.GetFunctionPointerForDelegate(callback));
        ulong trace = OpenTraceW(log);
        if (trace == ulong.MaxValue) { Error = "OpenTrace error " + Marshal.GetLastWin32Error(); Stop(); return false; }
        Thread t = new Thread(() => { ProcessTrace(new ulong[] { trace }, 1, IntPtr.Zero, IntPtr.Zero); });
        t.IsBackground = true;
        t.Start();
        return true;
    }
    static void OnEvent(IntPtr record) {
        try { Read(record); } catch (Exception e) { LastError = e.GetType().Name; }   // never into ETW
    }
    static int PortAt(IntPtr data, int offset) { return (Marshal.ReadByte(data, offset) << 8) | Marshal.ReadByte(data, offset + 1); }
    static void Read(IntPtr record) {
        int id = (ushort)Marshal.ReadInt16(record, 40);
        if (id != 42 && id != 43 && id != 58 && id != 59) return;  // UDP: 42 sent, 43 received; 58 and 59 over IPv6
        if ((ushort)Marshal.ReadInt16(record, 86) < 20) return;
        IntPtr data = Marshal.ReadIntPtr(record, 96);              // PID, size, daddr, saddr, dport, sport
        if (Pid == 0 || Marshal.ReadInt32(data, 0) != Pid) return;
        if (id > 43) { Elsewhere(id, 0); return; }
        int dport = PortAt(data, 16), sport = PortAt(data, 18);
        if (dport != GamePort && sport != GamePort) { Elsewhere(id, Math.Min(dport, sport)); return; }
        bool first = dport == GamePort;                            // the first address and port are this server's
        string fields = first ? "game port in the first port field (dport)" : "game port in the second port field (sport)";
        if (id == 42) SentFields = fields; else ReceivedFields = fields;
        uint address = (uint)Marshal.ReadInt32(data, first ? 12 : 8);
        int port = first ? sport : dport;
        long ms = (Marshal.ReadInt64(record, 16) - 116444736000000000L) / 10000L;
        Note(((ulong)address << 16) | (uint)port, address, ms, id == 43);
    }
    public static void Note(ulong key, uint address, long ms, bool received) {
        lock (gate) {
            SrrProbePeer p;
            if (!peers.TryGetValue(key, out p)) {
                if (peers.Count >= 2000) return;
                p = new SrrProbePeer(); p.Number = peers.Count + 1; p.Address = address; p.FirstMs = ms; p.LastMs = ms;
                peers[key] = p;
            }
            if (!received) { p.Out++; return; }
            if (p.In > 0) {
                long gap = ms - p.LastMs;
                p.Buckets[Bucket(gap)]++;
                if (gap >= 1000 && p.Silences.Count < 500) p.Silences.Add(new long[] { p.LastMs, gap });
            }
            p.In++;
            p.LastMs = ms;
        }
    }
    // Valheim's packets that are not IPv4 on the game port: if the players aren't where they are expected, the file says
    // where to look. The lower of the two ports is taken for the server's.
    public static void Elsewhere(int id, int port) {
        lock (gate) {
            if (id > 43) { ipv6++; return; }
            long n;
            if (!others.TryGetValue(port, out n) && others.Count >= 2000) return;
            others[port] = n + 1;
        }
    }
    public static string ElsewhereText() {
        lock (gate) {
            List<KeyValuePair<int, long>> list = new List<KeyValuePair<int, long>>(others);
            list.Sort((a, b) => b.Value.CompareTo(a.Value));
            long total = 0;
            string busiest = "";
            for (int i = 0; i < list.Count; i++) {
                total += list[i].Value;
                if (i < 5) busiest += (i > 0 ? ", " : "") + list[i].Key + " with " + list[i].Value;
            }
            return "Valheim packets not on the game port: " + ipv6 + " over IPv6, " + total + " over IPv4" +
                (busiest == "" ? "." : " (its busiest other ports: " + busiest + ").");
        }
    }
    public static SrrProbePeer[] Peers() {
        lock (gate) { SrrProbePeer[] a = new SrrProbePeer[peers.Count]; peers.Values.CopyTo(a, 0); return a; }
    }
}
'@

# Which of the five sizes a silence belongs to.
function Get-GapBucket([double]$Ms) { [SrrTrafficProbe]::BucketName($Ms) }

# Replaces every Steam ID, character name, connection number and address in a log line with a number of its own, the same
# one each time. Mask gives $null for a line that isn't about players or saves, so nothing else from the log is written.
function New-LineMasker {
    $m = [pscustomobject]@{ Ids = @{}; Names = @{}; Numbers = @{}; Addresses = @{} }
    $m | Add-Member ScriptMethod NumberFor {
        param($Table, [string]$Value)
        if (-not $Table.ContainsKey($Value)) { $Table[$Value] = $Table.Count + 1 }
        $Table[$Value]
    }
    $m | Add-Member ScriptMethod Mask {
        param([string]$Line)
        if ($Line -notmatch '(?i)Got connection|Got character ZDOID|Got handshake|Closing socket|Disposing socket|timeout|disconnect|World saved') { return $null }
        if ($Line -match '^(.*Got character ZDOID from )(.+?) : (-?\d+):(-?\d+)\s*$') {
            $head = $matches[1]; $name = $matches[2]; $user = $matches[3]; $rest = $matches[4]
            $n = $this.NumberFor($this.Names, $name)
            if ($user -eq '0' -and $rest -eq '0') { return "${head}name $n : 0:0" }
            return "${head}name $n : number $($this.NumberFor($this.Numbers, $user)):$rest"
        }
        $out = $Line
        foreach ($x in @([regex]::Matches($out, '\b\d{17}\b') | ForEach-Object { $_.Value } | Select-Object -Unique)) { $out = $out.Replace($x, "player $($this.NumberFor($this.Ids, $x))") }
        foreach ($x in @([regex]::Matches($out, '\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b') | ForEach-Object { $_.Value } | Select-Object -Unique)) { $out = $out.Replace($x, "address $($this.NumberFor($this.Addresses, $x))") }
        foreach ($name in @($this.Names.Keys | Sort-Object Length -Descending)) { $out = [regex]::Replace($out, "(?<!\w)$([regex]::Escape($name))(?!\w)", "name $($this.Names[$name])") }
        foreach ($x in @($this.Numbers.Keys | Where-Object { $_.Length -ge 6 })) { $out = $out.Replace($x, "number $($this.Numbers[$x])") }
        $out
    }
    $m
}

# The process to follow: Valheim's server by its name; the tests give a process ID instead.
function Get-RecordedProcess([int]$Id) {
    if ($Id -gt 0) { Get-Process -Id $Id -ErrorAction SilentlyContinue }
    else { Get-Process -Name 'valheim_server' -ErrorAction SilentlyContinue | Select-Object -First 1 }
}

if ($LoadOnly) { return }

function Format-Clock([long]$Ms) { [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToLocalTime().ToString('HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) }

function Write-Recording {
    $text = New-Object System.Collections.Generic.List[string]
    $text.Add("SRRVRR player traffic recording: $($started.ToString('yyyy-MM-dd HH:mm')) to $([DateTimeOffset]::Now.ToString('HH:mm')), port $Port")
    $text.Add("Received packets: $([SrrTrafficProbe]::ReceivedFields). Sent packets: $([SrrTrafficProbe]::SentFields).")
    $text.Add([SrrTrafficProbe]::ElsewhereText())
    $text.Add("Valheim: $(if ($seenValheim) { 'running' } else { 'never seen running' }). Its log: $(if ($seenLog) { 'read' } else { 'not found at the given path' }).")
    if ([SrrTrafficProbe]::LastError) { $text.Add("Last reading error: $([SrrTrafficProbe]::LastError)") }
    $all = @([SrrTrafficProbe]::Peers() | Sort-Object Number)
    $real = @($all | Where-Object { $_.In -ge 10 })
    $text.Add("Addresses that sent 10 packets or more: $($real.Count). Others: $($all.Count - $real.Count).")
    foreach ($p in $real) {
        $same = @($real | Where-Object { $_.Address -eq $p.Address -and $_.Number -lt $p.Number } | Select-Object -First 1)
        $text.Add('')
        $text.Add("Address $($p.Number)$(if ($same.Count) { " (same home as address $($same[0].Number))" }): $(Format-Clock $p.FirstMs) to $(Format-Clock $p.LastMs), $($p.In) packets in, $($p.Out) out")
        $text.Add("  time between packets, ms: <250: $($p.Buckets[0]), 250-1000: $($p.Buckets[1]), 1000-2000: $($p.Buckets[2]), 2000-5000: $($p.Buckets[3]), >5000: $($p.Buckets[4])")
        foreach ($s in $p.Silences) { $text.Add("  silent at $(Format-Clock $s[0]) for $([Math]::Round($s[1] / 1000, 1).ToString([Globalization.CultureInfo]::InvariantCulture)) s") }
    }
    $text.Add(''); $text.Add('Log:')
    foreach ($l in $logLines) { $text.Add("  $l") }
    [IO.File]::WriteAllLines($outPath, $text)
}

$started = [DateTimeOffset]::Now
$outPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
$logLines = New-Object System.Collections.Generic.List[string]
$masker = New-LineMasker
$seenValheim = $false; $seenLog = $false
[SrrTrafficProbe]::GamePort = $Port
if (-not [SrrTrafficProbe]::Start()) { Write-Host "Can't record: $([SrrTrafficProbe]::Error)." -ForegroundColor Yellow; exit 1 }
try {
    Write-Recording   # now, so a folder that can't be written to shows up before the evening and not after it
    Write-Host "Recording until $($started.AddHours($Hours).ToString('HH:mm')), or until you press Ctrl+C. Writing to $outPath"
    if (-not (Test-Path -LiteralPath $LogFile)) { Write-Host "Valheim's log isn't at $LogFile. Traffic is still recorded; use -LogFile for the log." -ForegroundColor Yellow }
    $offset = -1L; $partial = ''; $nextWrite = $started.AddMinutes(1); $nextPid = $started
    while ([DateTimeOffset]::Now -lt $started.AddHours($Hours)) {
        if ([DateTimeOffset]::Now -ge $nextPid) {
            $nextPid = [DateTimeOffset]::Now.AddSeconds(10)
            $v = @(Get-RecordedProcess $ProcessId)
            [SrrTrafficProbe]::Pid = $(if ($v.Count) { $v[0].Id } else { 0 })
            if ($v.Count) { $seenValheim = $true }
        }
        try {
            $fs = New-Object IO.FileStream($LogFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                $seenLog = $true
                if ($offset -lt 0) { $offset = $fs.Length }                            # only what happens from now on
                if ($fs.Length -lt $offset) { $offset = 0L; $partial = '' }            # Valheim restarted
                [void]$fs.Seek($offset, [IO.SeekOrigin]::Begin)
                $buffer = New-Object byte[] ([int][Math]::Min($fs.Length - $offset, 1048576))
                $n = $fs.Read($buffer, 0, $buffer.Length); $offset += $n
            } finally { $fs.Dispose() }
            $parts = ($partial + [Text.Encoding]::UTF8.GetString($buffer, 0, $n)) -split "`r?`n"
            $partial = $parts[-1]
            for ($i = 0; $i -lt $parts.Count - 1; $i++) { $masked = $masker.Mask($parts[$i]); if ($masked) { $logLines.Add($masked) } }
        } catch { $null = $_ }   # the log is missing or locked: tried again in a second
        if ([DateTimeOffset]::Now -ge $nextWrite) { $nextWrite = [DateTimeOffset]::Now.AddMinutes(1); Write-Recording }
        Start-Sleep -Seconds 1
    }
} finally {
    [SrrTrafficProbe]::Stop()
    Write-Recording
    Write-Host "Stopped. The recording is in $outPath" -ForegroundColor Green
}
