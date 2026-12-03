# The 24-hour history (docs/specs/2026-11-29-srrvrr-v0.11.0-history-design.md, plan
# docs/plans/2026-11-29-srrvrr-v0.11.0-implementation-plan.md): the line set, and later the 24-hour store and its
# hourly files. No clock calls here; callers pass times in. File I/O only inside state\history24\.
# Every function is exported (no Export-ModuleMember).
Set-StrictMode -Version 2

# The history lines, in column order. The only place they are listed in PowerShell (T100-22).
$script:AllHistoryLines = [string[]]@('cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes',
                                      'valheimPlayers', 'vram', 'vramShared', 'gpuPower')

# Which lines this machine records (T100-01). Returns [string[]] in the order of $script:AllHistoryLines.
function Get-HistoryLineSet {
    param([hashtable]$Plan, [string[]]$Services = @(), [bool]$Gpu, [bool]$Smi, [string]$SmiPrefix = 'none')
    $workstation = [bool]$Plan.Workstation
    $svc = @($Services)
    $keep = foreach ($name in $script:AllHistoryLines) {
        $on = switch ($name) {
            'gpuTemp'        { $Gpu -and $Smi }
            'plexStreams'    { (-not $workstation) -and ($svc -contains 'Plex') }
            'plexTranscodes' { (-not $workstation) -and ($svc -contains 'Plex') }
            'valheimPlayers' { (-not $workstation) -and ($svc -contains 'Valheim') }
            'vram'           { $workstation }
            'vramShared'     { $workstation }
            'gpuPower'       { $workstation -and $Gpu -and $Smi -and ($SmiPrefix -ne 'none') }
            default          { $true }
        }
        if ($on) { $name }
    }
    [string[]]@($keep)
}

# The 24-hour store: one sample per 10 seconds per line, the highest reading in each window (H6). One lock covers
# Offer, Merge, Copy and the copy RangeJson takes; JSON is written by hand with a StringBuilder, as in History.psm1.
if (-not ('SrrDayStore' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

public class SrrDaySample { public long T; public double[] Values; }

public class SrrDayCopy {
    public long NewestT;
    public int StepMs;
    public string[] Columns;
    public long[] T;           // oldest first; empty while the store is empty
    public double[][] Values;  // Values[column][i], parallel to T
}

public class SrrDayStore {
    private readonly object gate = new object();
    private readonly string[] columns;
    private readonly double[][] rings;     // rings[column][step mod Slots]
    private bool hasNewest;
    private long newestStep;               // the newest stored sample, as a count of steps since 1970
    private bool liveStored;               // true once Offer has stored a sample
    private long lastLiveT;                // the T of the last sample Offer stored
    private bool open;
    private long openW;
    private readonly double[] acc;
    public readonly int Slots;
    public readonly int StepMs;
    public volatile bool Loading;
    public readonly ConcurrentQueue<SrrDaySample> Pending = new ConcurrentQueue<SrrDaySample>();

    public SrrDayStore(string[] columns, int slots, int stepMs) {
        if (slots <= 0) throw new ArgumentException("slots must be greater than 0.");
        if (stepMs <= 0) throw new ArgumentException("stepMs must be greater than 0.");
        if (columns == null || columns.Length == 0) throw new ArgumentException("columns must not be empty.");
        HashSet<string> seen = new HashSet<string>();
        foreach (string name in columns) {
            if (name == null || !seen.Add(name)) throw new ArgumentException("columns must be unique names.");
        }
        this.columns = (string[])columns.Clone();
        Slots = slots; StepMs = stepMs;
        rings = new double[this.columns.Length][];
        for (int c = 0; c < rings.Length; c++) {
            rings[c] = new double[slots];
            for (int i = 0; i < slots; i++) rings[c][i] = double.NaN;
        }
        acc = new double[this.columns.Length];
        Loading = true;
    }

    public string[] Columns { get { return (string[])columns.Clone(); } }

    // The T of the newest stored sample, or 0 while the store holds none. A cheap read: no ring is copied.
    public long NewestT { get { lock (gate) { return hasNewest ? newestStep * StepMs : 0; } } }

    private int SlotOf(long step) { return (int)(((step % Slots) + Slots) % Slots); }

    // Moves the newest step forward to step, marking skipped steps missing. Caller holds the lock.
    private void AdvanceTo(long step) {
        if (!hasNewest) { hasNewest = true; newestStep = step; return; }
        if (step <= newestStep) return;
        long gap = step - newestStep;
        int clear = (int)Math.Min(gap, (long)Slots);
        for (int i = 1; i <= clear; i++) {
            int slot = SlotOf(newestStep + i);
            for (int c = 0; c < rings.Length; c++) rings[c][slot] = double.NaN;
        }
        newestStep = step;
    }

    private bool InRing(long step) { return step > newestStep - Slots && step <= newestStep; }

    private void ResetAcc() { for (int c = 0; c < acc.Length; c++) acc[c] = double.NaN; }

    // Stores the closed window as a live sample. Caller holds the lock.
    private void StoreLive(long t) {
        if (liveStored && t <= lastLiveT) return;
        long step = t / StepMs;
        AdvanceTo(step);
        double[] copy = new double[acc.Length];
        for (int c = 0; c < acc.Length; c++) copy[c] = acc[c];
        liveStored = true; lastLiveT = t;
        if (InRing(step)) {   // a window older than the ring still goes to the file; only the ring write is skipped
            int slot = SlotOf(step);
            for (int c = 0; c < acc.Length; c++) rings[c][slot] = copy[c];   // a live sample always wins
        }
        SrrDaySample s = new SrrDaySample(); s.T = t; s.Values = copy;
        Pending.Enqueue(s);
    }

    public void Offer(long timeMs, double[] readings) {
        if (readings == null || readings.Length != columns.Length) throw new ArgumentException("readings must have one value per column (" + columns.Length + ").");
        long w = timeMs - (timeMs % StepMs);
        lock (gate) {
            if (open && w > openW) { StoreLive(openW); open = false; }
            if (!open || w < openW) { open = true; openW = w; ResetAcc(); }
            for (int c = 0; c < acc.Length; c++) {
                double v = readings[c];
                if (double.IsNaN(v) || double.IsInfinity(v)) continue;
                if (double.IsNaN(acc[c]) || v > acc[c]) acc[c] = v;
            }
        }
    }

    public bool Merge(SrrDaySample s, long nowMs) {
        if (s == null || s.Values == null || s.Values.Length != columns.Length) return false;
        if (s.T % StepMs != 0 || s.T > nowMs) return false;
        long step = s.T / StepMs;
        lock (gate) {
            if (hasNewest) {
                if (step > newestStep) {
                    if (liveStored) return false;
                    AdvanceTo(step);
                } else if (!InRing(step)) return false;
            } else AdvanceTo(step);
            int slot = SlotOf(step);
            for (int c = 0; c < rings.Length; c++) if (!double.IsNaN(rings[c][slot])) return false;
            for (int c = 0; c < rings.Length; c++) {
                double v = s.Values[c];
                rings[c][slot] = double.IsInfinity(v) ? double.NaN : v;
            }
            return true;
        }
    }

    public SrrDayCopy Copy() {
        lock (gate) {
            SrrDayCopy r = new SrrDayCopy();
            r.StepMs = StepMs;
            r.Columns = (string[])columns.Clone();
            int n = hasNewest ? Slots : 0;
            r.NewestT = hasNewest ? newestStep * StepMs : 0;
            r.T = new long[n];
            r.Values = new double[columns.Length][];
            for (int c = 0; c < columns.Length; c++) r.Values[c] = new double[n];
            long oldest = newestStep - Slots + 1;
            for (int i = 0; i < n; i++) {
                long st = oldest + i;
                r.T[i] = st * StepMs;
                int slot = SlotOf(st);
                for (int c = 0; c < columns.Length; c++) r.Values[c][i] = rings[c][slot];
            }
            return r;
        }
    }

    private static long FloorDiv(long a, long b) { long q = a / b; if ((a % b != 0) && ((a < 0) != (b < 0))) q--; return q; }
    private static long CeilDiv(long a, long b) { return -FloorDiv(-a, b); }

    private static void AppendNumber(StringBuilder sb, double v) {
        if (double.IsNaN(v) || double.IsInfinity(v)) { sb.Append("null"); return; }
        double r = Math.Round(v, 1, MidpointRounding.AwayFromZero);
        if (r == 0) r = 0;   // no "-0"
        sb.Append(r.ToString("R", CultureInfo.InvariantCulture));
    }

    private string EmptyJson(long at) {
        StringBuilder sb = new StringBuilder(256);
        string a = at.ToString(CultureInfo.InvariantCulture);
        sb.Append("{\"version\":2,\"stepMs\":").Append(StepMs.ToString(CultureInfo.InvariantCulture));
        sb.Append(",\"fromMs\":").Append(a).Append(",\"toMs\":").Append(a).Append(",\"bucketMs\":").Append(StepMs.ToString(CultureInfo.InvariantCulture));
        sb.Append(",\"loading\":").Append(Loading ? "true" : "false").Append(",\"lines\":{");
        for (int col = 0; col < columns.Length; col++) {
            if (col > 0) sb.Append(',');
            sb.Append('"').Append(columns[col].Replace("\\", "\\\\").Replace("\"", "\\\"")).Append("\":[]");
        }
        return sb.Append("}}").ToString();
    }

    public string RangeJson(long fromMs, long toMs, int maxPoints) {
        SrrDayCopy c = Copy();
        if (c.T.Length == 0) return EmptyJson(0);   // the store holds no sample: the empty reply, never a window around 1970
        long end = c.NewestT == 0 ? 0 : c.NewestT + StepMs;
        long start = end - (long)Slots * StepMs;
        long from = Math.Max(fromMs, start), to = Math.Min(toMs, end);
        if (maxPoints < 1) maxPoints = 1;
        long b = StepMs, b0 = from, nb = 0;
        bool empty = to <= from;
        if (!empty) {
            long k = 1;
            while (true) {
                b = k * StepMs;
                nb = CeilDiv(to, b) - FloorDiv(from, b);
                if (nb <= maxPoints) break;
                k++;
            }
            b0 = FloorDiv(from, b) * b;
        }
        StringBuilder sb = new StringBuilder(256 + (int)Math.Min(nb, 1000000L) * c.Columns.Length * 8 + c.Columns.Length * 24);
        sb.Append("{\"version\":2,\"stepMs\":").Append(StepMs.ToString(CultureInfo.InvariantCulture));
        if (empty) sb.Append(",\"fromMs\":").Append(from.ToString(CultureInfo.InvariantCulture)).Append(",\"toMs\":").Append(from.ToString(CultureInfo.InvariantCulture)).Append(",\"bucketMs\":").Append(StepMs.ToString(CultureInfo.InvariantCulture));
        else sb.Append(",\"fromMs\":").Append(b0.ToString(CultureInfo.InvariantCulture)).Append(",\"toMs\":").Append((b0 + nb * b).ToString(CultureInfo.InvariantCulture)).Append(",\"bucketMs\":").Append(b.ToString(CultureInfo.InvariantCulture));
        sb.Append(",\"loading\":").Append(Loading ? "true" : "false").Append(",\"lines\":{");
        int i0 = 0, i1 = -1;   // sample indexes with T in [from, to)
        if (!empty && c.T.Length > 0) {
            i0 = (int)Math.Max(0, CeilDiv(from - start, StepMs));
            i1 = (int)Math.Min(c.T.Length - 1, CeilDiv(to - start, StepMs) - 1);
        }
        for (int col = 0; col < c.Columns.Length; col++) {
            if (col > 0) sb.Append(',');
            sb.Append('"').Append(c.Columns[col].Replace("\\", "\\\\").Replace("\"", "\\\"")).Append("\":[");
            if (!empty) {
                double[] peak = new double[nb];
                for (long j = 0; j < nb; j++) peak[j] = double.NaN;
                for (int i = i0; i <= i1; i++) {
                    double v = c.Values[col][i];
                    if (double.IsNaN(v)) continue;
                    long j = (c.T[i] - b0) / b;
                    if (double.IsNaN(peak[j]) || v > peak[j]) peak[j] = v;
                }
                for (long j = 0; j < nb; j++) { if (j > 0) sb.Append(','); AppendNumber(sb, peak[j]); }
            }
            sb.Append(']');
        }
        return sb.Append("}}").ToString();
    }
}

public class SrrDayParse {
    public List<SrrDaySample> Samples = new List<SrrDaySample>();
    public int BadRows;
    public bool BadHeader;
}

// The hourly CSV lines: a header "t,<columns>", then one row per sample.
public static class SrrDayCsv {
    private const long StepMs = 10000;

    public static string Header(string[] columns) { return "t," + string.Join(",", columns); }

    private static string Field(double v) {
        if (double.IsNaN(v) || double.IsInfinity(v)) return "";
        double r = Math.Round(v, 1, MidpointRounding.AwayFromZero);
        if (r == 0) r = 0;   // no "-0"
        return r.ToString("R", CultureInfo.InvariantCulture);
    }

    public static string Row(SrrDaySample s, string[] storeColumns, string[] fileColumns) {
        StringBuilder sb = new StringBuilder(64);
        sb.Append(s.T.ToString(CultureInfo.InvariantCulture));
        for (int f = 0; f < fileColumns.Length; f++) {
            sb.Append(',');
            int idx = Array.IndexOf(storeColumns, fileColumns[f]);
            if (idx >= 0 && idx < s.Values.Length) sb.Append(Field(s.Values[idx]));
        }
        return sb.ToString();
    }

    // One trailing carriage return is dropped, so a file whose line endings became CRLF parses the same.
    private static string Clean(string line) {
        if (line == null) return "";
        if (line.Length > 0 && line[line.Length - 1] == '\r') return line.Substring(0, line.Length - 1);
        return line;
    }

    public static SrrDayParse Parse(string[] lines, string[] storeColumns, long afterMs, long nowMs) {
        SrrDayParse res = new SrrDayParse();
        if (lines == null || lines.Length == 0) { res.BadHeader = true; return res; }
        string head = Clean(lines[0]);
        string[] names = head.Split(',');
        bool bad = !head.StartsWith("t,", StringComparison.Ordinal);
        if (!bad) {
            HashSet<string> seen = new HashSet<string>();
            foreach (string n in names) { if (!seen.Add(n)) { bad = true; break; } }
        }
        if (bad) { res.BadHeader = true; return res; }
        int[] map = new int[storeColumns.Length];
        for (int c = 0; c < map.Length; c++) {
            map[c] = -1;
            for (int i = 1; i < names.Length; i++) { if (names[i] == storeColumns[c]) { map[c] = i; break; } }
        }
        long prev = afterMs;
        for (int li = 1; li < lines.Length; li++) {
            string line = Clean(lines[li]);
            if (line.Length == 0) continue;
            string[] f = line.Split(',');
            if (f.Length != names.Length) { res.BadRows++; continue; }
            long t;
            if (!long.TryParse(f[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out t) || t < 0 || t % StepMs != 0) { res.BadRows++; continue; }
            if (t <= prev || t > nowMs) continue;
            double[] vals = new double[storeColumns.Length];
            for (int c = 0; c < vals.Length; c++) {
                vals[c] = double.NaN;
                if (map[c] < 0) continue;
                string fv = f[map[c]];
                double d;
                if (fv.Length > 0 && double.TryParse(fv, NumberStyles.Float, CultureInfo.InvariantCulture, out d) && !double.IsInfinity(d)) vals[c] = d;
            }
            SrrDaySample s = new SrrDaySample(); s.T = t; s.Values = vals;
            res.Samples.Add(s);
            prev = t;
        }
        return res;
    }
}
'@
}

# A store for the given lines (the columns): 8,640 slots of 10,000 ms by default. Loading is true until the
# startup merge ends.
function New-DayStore {
    param([Parameter(Mandatory)][string[]]$Lines, [int]$Slots = 8640, [int]$StepMs = 10000)
    $s = New-Object SrrDayStore -ArgumentList ([string[]]@($Lines)), $Slots, $StepMs
    , $s
}

# The file name of the UTC hour holding TimeMs: 2026-11-29T14.csv. Fixed format, invariant culture, UTC only.
function Get-DayFileName {
    param([long]$TimeMs)
    [DateTimeOffset]::FromUnixTimeMilliseconds($TimeMs).UtcDateTime.ToString("yyyy-MM-dd'T'HH", [Globalization.CultureInfo]::InvariantCulture) + '.csv'
}

# The first line of a file, or $null when it is empty.
function Read-DayHeaderLine {
    param([string]$Path)
    $fs = New-Object IO.FileStream -ArgumentList $Path, ([IO.FileMode]::Open), ([IO.FileAccess]::Read), ([IO.FileShare]::ReadWrite)
    try {
        $r = New-Object IO.StreamReader -ArgumentList $fs, (New-Object Text.UTF8Encoding $false)
        $r.ReadLine()
    } finally { $fs.Dispose() }
}

# The whole text of a file, opened so a writer appending to it at the same time is not locked out (and neither are we).
function Read-DayFileText {
    param([string]$Path)
    $fs = New-Object IO.FileStream -ArgumentList $Path, ([IO.FileMode]::Open), ([IO.FileAccess]::Read), ([IO.FileShare]::ReadWrite)
    try {
        $r = New-Object IO.StreamReader -ArgumentList $fs, (New-Object Text.UTF8Encoding $false)
        $r.ReadToEnd()
    } finally { $fs.Dispose() }
}

# True when the header line is one Parse accepts: it starts with "t," and repeats no name.
function Test-DayHeader {
    param([string]$Line)
    if ($null -eq $Line -or -not $Line.StartsWith('t,', [StringComparison]::Ordinal)) { return $false }
    $names = $Line.Split(',')
    (@($names | Select-Object -Unique)).Count -eq $names.Count
}

# True when the file is non-empty and its last byte is not "\n" (a crash mid-append).
function Test-DayCutTail {
    param([string]$Path)
    $fs = New-Object IO.FileStream -ArgumentList $Path, ([IO.FileMode]::Open), ([IO.FileAccess]::Read), ([IO.FileShare]::ReadWrite)
    try {
        if ($fs.Length -eq 0) { return $false }
        [void]$fs.Seek(-1, [IO.SeekOrigin]::End)
        $fs.ReadByte() -ne 10
    } finally { $fs.Dispose() }
}

# Drains up to Max samples from Store.Pending and appends them to the hourly files in Folder. Never throws.
# HeaderCache maps a file's full path to @{ Header; Columns } (its header line and the parsed columns) for the files
# this run has written; an entry counts only while that file exists. A file whose
# first line is not a valid header is renamed <name>.bad and started again; a file cut mid-row gets a "\n" first.
# Result: Ok, Written, Lost (drained here but not written) and Error.
function Write-DaySamples {
    param([string]$Folder, [SrrDayStore]$Store, [hashtable]$HeaderCache, [int]$Max = 360)
    $written = 0; $drainedCount = 0
    try {
        if ($null -eq $HeaderCache) { $HeaderCache = @{} }
        $drained = New-Object 'System.Collections.Generic.List[SrrDaySample]'
        $one = $null
        while ($drained.Count -lt $Max -and $Store.Pending.TryDequeue([ref]$one)) { $drained.Add($one); $drainedCount++ }   # counted as taken, so Lost is right even if a later step throws
        if ($drainedCount -eq 0) { return @{ Ok = $true; Written = 0; Lost = 0; Error = $null } }   # nothing to write: no folder is made
        [void][IO.Directory]::CreateDirectory($Folder)
        $groups = New-Object 'System.Collections.Generic.List[object]'
        $curName = $null; $cur = $null
        foreach ($x in $drained) {
            $name = Get-DayFileName -TimeMs $x.T
            if ($name -ne $curName) {
                $cur = New-Object 'System.Collections.Generic.List[SrrDaySample]'
                $groups.Add(@{ Name = $name; Samples = $cur })
                $curName = $name
            }
            $cur.Add($x)
        }
        $storeCols = $Store.Columns
        $enc = New-Object Text.UTF8Encoding $false
        foreach ($g in $groups) {
            $path = [IO.Path]::Combine($Folder, $g.Name)
            $header = $null
            $fileCols = $null
            $cut = $false
            if ([IO.File]::Exists($path)) {
                $hit = $HeaderCache[$path]
                if ($null -ne $hit) {
                    # This run wrote the file, and its last write ended with "\n": no tail check, no re-parse of the header.
                    $header = [string]$hit.Header; $fileCols = [string[]]$hit.Columns
                } else {
                    $header = Read-DayHeaderLine -Path $path   # $null for an empty file; '' for a first line that is empty
                    if ($null -ne $header -and -not (Test-DayHeader -Line $header)) {
                        $badPath = $path + '.bad'
                        if ([IO.File]::Exists($badPath)) { [IO.File]::Delete($badPath) }
                        [IO.File]::Move($path, $badPath)
                        $header = $null
                    }
                    if ([IO.File]::Exists($path)) { $cut = Test-DayCutTail -Path $path }
                }
            }
            $sb = New-Object Text.StringBuilder
            if ($cut) { [void]$sb.Append("`n") }
            if ([string]::IsNullOrEmpty($header)) {
                $header = [SrrDayCsv]::Header($storeCols)
                [void]$sb.Append($header).Append("`n")
                $fileCols = $null
            }
            if ($null -eq $fileCols) { $fileCols = [string[]]@($header.Split(',') | Select-Object -Skip 1) }
            foreach ($x in $g.Samples) { [void]$sb.Append([SrrDayCsv]::Row($x, $storeCols, $fileCols)).Append("`n") }
            try { [IO.File]::AppendAllText($path, $sb.ToString(), $enc) }
            catch { $HeaderCache.Remove($path); throw }   # a failed append may leave a cut tail: look at the file again next time
            $HeaderCache[$path] = @{ Header = $header; Columns = $fileCols }
            $written += $g.Samples.Count
        }
        @{ Ok = $true; Written = $written; Lost = 0; Error = '' }
    } catch {
        @{ Ok = $false; Written = $written; Lost = ($drainedCount - $written); Error = [string]$_.Exception.Message }
    }
}

# Deletes what no longer belongs in Folder (files only): names this version doesn't write, hours that ended more
# than MaxAgeHours before NowMs, hours that start more than MaxAgeHours after it, then (while the folder is over
# MaxBytes) the hours not yet started, farthest first, and the oldest hours.
function Remove-OldDayFiles {
    param([string]$Folder, [long]$NowMs, [int]$MaxAgeHours = 25, [long]$MaxBytes = 10MB)
    $deleted = New-Object 'System.Collections.Generic.List[string]'
    $errors = New-Object 'System.Collections.Generic.List[string]'
    try {
        if (-not [IO.Directory]::Exists($Folder)) { return @{ Deleted = [string[]]@(); Errors = [string[]]@() } }   # nothing written yet (a first start)
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
        $keep = New-Object 'System.Collections.Generic.List[object]'
        foreach ($fi in (New-Object IO.DirectoryInfo -ArgumentList $Folder).GetFiles()) {
            $hourStart = $null
            if ($fi.Name -match '^(\d{4}-\d{2}-\d{2}T\d{2})\.csv(\.bad)?$') {
                $dt = [DateTime]::MinValue
                if ([DateTime]::TryParseExact($Matches[1], "yyyy-MM-dd'T'HH", $inv, $styles, [ref]$dt)) {
                    $hourStart = ([DateTimeOffset]$dt).ToUnixTimeMilliseconds()
                }
            }
            $span = [long]$MaxAgeHours * 3600000
            # Not ours, ended more than MaxAgeHours ago, or starts more than MaxAgeHours ahead (a clock that was wrong).
            $drop = ($null -eq $hourStart) -or (($NowMs - ($hourStart + 3600000)) -gt $span) -or (($hourStart - $NowMs) -gt $span)
            if ($drop) {
                try { $fi.Delete(); $deleted.Add($fi.Name) } catch { $errors.Add("$($fi.Name): $($_.Exception.Message)") }
            } else {
                $keep.Add(@{ Info = $fi; Hour = $hourStart; Name = $fi.Name })
            }
        }
        $total = [long]0
        foreach ($k in $keep) { $total += $k.Info.Length }
        if ($total -gt $MaxBytes) {
            # Hours that have not started yet go first (the farthest ahead first), then the oldest real hours.
            $ordered = @($keep | Sort-Object -Property @{ Expression = { [int]($_.Hour -le $NowMs) } }, @{ Expression = { if ($_.Hour -le $NowMs) { $_.Hour } else { - $_.Hour } } }, @{ Expression = { $_.Name } })
            foreach ($k in $ordered) {
                if ($total -le $MaxBytes) { break }
                try { $len = $k.Info.Length; $k.Info.Delete(); $deleted.Add($k.Name); $total -= $len }
                catch { $errors.Add("$($k.Name): $($_.Exception.Message)") }
            }
        }
    } catch {
        $errors.Add([string]$_.Exception.Message)
    }
    @{ Deleted = [string[]]$deleted.ToArray(); Errors = [string[]]$errors.ToArray() }
}

# Reads the hourly files for the 25 hours before NowMs and the hour holding it, oldest first, into Store. A file
# over MaxFileBytes is skipped unopened. Files counts the files opened (bad-header ones included). A file with a
# bad header is renamed <name>.bad. Loading is always cleared.
function Import-DayHistory {
    param([string]$Folder, [SrrDayStore]$Store, [long]$NowMs, [long]$MaxFileBytes = 2MB)
    $merged = 0; $files = 0; $badRows = 0
    $skipped = New-Object 'System.Collections.Generic.List[string]'
    $bad = New-Object 'System.Collections.Generic.List[string]'
    $errs = New-Object 'System.Collections.Generic.List[string]'
    try {
        $cols = $Store.Columns
        $hourMs = [long]3600000
        $curStart = $NowMs - ($NowMs % $hourMs)
        $after = [long]0
        for ($k = -25; $k -le 0; $k++) {
            $name = Get-DayFileName -TimeMs ($curStart + $k * $hourMs)
            $path = [IO.Path]::Combine($Folder, $name)
            try {
                if (-not [IO.File]::Exists($path)) { continue }
                if ((New-Object IO.FileInfo -ArgumentList $path).Length -gt $MaxFileBytes) { $skipped.Add($name); continue }
                $lines = (Read-DayFileText -Path $path).Split("`n")
                $files++
                $p = [SrrDayCsv]::Parse($lines, $cols, $after, $NowMs)
                if ($p.BadHeader) {
                    $bad.Add($name)
                    $badPath = $path + '.bad'
                    if ([IO.File]::Exists($badPath)) { [IO.File]::Delete($badPath) }
                    [IO.File]::Move($path, $badPath)
                    continue
                }
                $badRows += $p.BadRows
                foreach ($s in $p.Samples) {
                    if ($Store.Merge($s, $NowMs)) { $merged++ }
                    $after = $s.T
                }
            } catch {
                $errs.Add("${name}: $($_.Exception.Message)")
            }
        }
    } catch {
        $errs.Add([string]$_.Exception.Message)
    } finally {
        $Store.Loading = $false
    }
    @{ Merged = $merged; Files = $files; Skipped = [string[]]$skipped.ToArray(); Bad = [string[]]$bad.ToArray(); BadRows = $badRows; Error = ($errs -join '; ') }
}
