<#
.SYNOPSIS
    解析 DCS(HotInk)log4net 日志文件,输出合并时间线、静默区间、分组统计或消息去重排行。

.DESCRIPTION
    只读取**调用方明确给出的日志文件**,不做任何路径探测:不遍历磁盘、不猜运行目录、不找 log 文件夹。
    -Path 可以给一个文件、多个文件、一个目录(取目录下 *.log / *.log.N),或用通配符。

    支持 DCS 的两种日志布局:
      * 单行    : "yyyy-MM-dd HH:mm:ss,fff <thread> <logger> <message>"
      * 多行块  : "=====" / "[日志级别]" / "[记录时间]" / "[线程]" / "[类名]" / "[描述]" / "[详情]"

    级别优先取多行块内的 [日志级别];单行文件按文件名推断(Debug/Info/Warn/Error/Fatal),
    文件名不含级别时统一记为 -DefaultLevel 指定的值。

    Modes
      timeline  按时间合并输出的时间线(默认)
      gaps      相邻记录间隔超过 -GapMinutes 的静默区间,用于证明流程停摆
      stats     按小时 / 关键字分组计数
      distinct  消息去重排行(配 -Normalize 把数字归一化),用于识别每 tick 刷屏的循环日志

    Keyword groups
      -Match 直接给子串。-MatchFile 给一个 UTF-8 文件,"#group: name" 开始一个分组,
      其后每个非空行是一个关键字,大小写不敏感的子串匹配;以 "##" 开头的行是注释。

.EXAMPLE
    .\Scan-DcsLog.ps1 -Path 'D:\logs\2026-07-13\Debug.log' -Mode distinct -Normalize

.EXAMPLE
    .\Scan-DcsLog.ps1 -Path 'D:\logs\2026-07-13\*.log' -Match 'QR12345678' -IncludeDetail

.EXAMPLE
    .\Scan-DcsLog.ps1 -Path 'D:\logs\2026-07-13' -MatchFile .\assets\keyword-groups.txt -Mode gaps -GapMinutes 3

.EXAMPLE
    .\Scan-DcsLog.ps1 -Path 'D:\logs\Debug.log' -From '2026-07-13 14:30' -To '2026-07-13 15:10' -OutFile timeline.txt
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Path,

    [string[]]$Match = @(),

    [string]$MatchFile,

    [string]$From,

    [string]$To,

    [string[]]$Exclude = @(),

    [string]$Mode = 'timeline',

    [int]$GapMinutes = 5,

    [int]$Max = 20000,

    [string]$DefaultLevel = 'LOG',

    [string]$Timezone = '',

    [int]$OutputLines = 600,

    [int]$ContextLines = 0,


    [switch]$IncludeDetail,

    [switch]$Normalize,

    [string]$OutFile
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$timeFormat = 'yyyy-MM-dd HH:mm:ss,fff'

# Fast record class: creating 200k+ pscustomobjects is slow; a compiled class is much cheaper.
# Falls back to pscustomobject when Add-Type is unavailable.
$script:FastRecord = $null
try {
    if (-not ('DcsScan.Record' -as [type])) {
        Add-Type -TypeDefinition @'
namespace DcsScan {
    public class Record {
        public System.DateTime Time;
        public string Level;
        public string Thread;
        public string Logger;
        public string Message;
        public string Detail;
        public string File;
        public int Line;
    }
}
'@
    }
    $script:FastRecord = [DcsScan.Record]
} catch { $script:FastRecord = $null }

# Native (compiled) record-level extractor used by -Mode extract.
# Splits the log into records exactly like the parser (timestamp line starts a single-line record,
# a '=====' line starts a block record) and copies whole records that contain any -Match term.
# This keeps multi-line stack traces intact while being ~10x faster than a PowerShell loop.
$script:FastFilter = $null
try {
    if (-not ('DcsScan.FastFilter' -as [type])) {
        Add-Type -TypeDefinition @'
namespace DcsScan {
    public class FilterStats {
        public int InLines;
        public int OutLines;
        public int Hits;
        public long InBytes;
        public long OutBytes;
    }

    public class FastFilter {
        private System.IO.StreamWriter writer;
        private string[] include;
        private string[] exclude;
        private int contextLines;
        private System.Collections.Generic.LinkedList<System.Collections.Generic.KeyValuePair<int, string[]>> history;
        private int lastWrittenSeq;
        private int seq;
        private System.Collections.Generic.List<string> current;
        private FilterStats stats;

        private static bool IsSeparator(string s) {
            if (s == null || s.Length < 20) { return false; }
            // log4net pads the separator with trailing spaces: "=====...=====     "
            int end = s.Length - 1;
            while (end >= 0 && (s[end] == ' ' || s[end] == '\t')) { end--; }
            if (end + 1 < 20) { return false; }
            for (int i = 0; i <= end; i++) { if (s[i] != '=') { return false; } }
            return true;
        }

        private static bool IsTimestamp(string s) {
            if (s == null || s.Length < 23) { return false; }
            if (s[4] != '-' || s[7] != '-' || s[10] != ' ' || s[13] != ':' || s[16] != ':' || s[19] != ',') { return false; }
            for (int i = 0; i < 23; i++) {
                if (i == 4 || i == 7 || i == 10 || i == 13 || i == 16 || i == 19) { continue; }
                if (!System.Char.IsDigit(s[i])) { return false; }
            }
            return true;
        }

        private static bool AnyTerm(string s, string[] terms) {
            if (terms == null || terms.Length == 0) { return false; }
            for (int i = 0; i < terms.Length; i++) {
                if (s.IndexOf(terms[i], System.StringComparison.OrdinalIgnoreCase) >= 0) { return true; }
            }
            return false;
        }

        public FilterStats Run(string[] files, string[] includeTerms, string[] excludeTerms, string outFile, int context) {
            include = includeTerms;
            exclude = excludeTerms;
            contextLines = context < 0 ? 0 : context;
            history = new System.Collections.Generic.LinkedList<System.Collections.Generic.KeyValuePair<int, string[]>>();
            lastWrittenSeq = -1;
            seq = -1;
            stats = new FilterStats();
            // Keep the BOM so the copy reads correctly from PS 5.1 Get-Content / notepad, like the original log.
            writer = new System.IO.StreamWriter(outFile, false, new System.Text.UTF8Encoding(true));
            try {
                for (int fi = 0; fi < files.Length; fi++) {
                    string file = files[fi];
                    stats.InBytes += new System.IO.FileInfo(file).Length;
                    current = null;
                    System.IO.StreamReader reader = new System.IO.StreamReader(file, System.Text.Encoding.UTF8, true);
                    try {
                        string line;
                        while ((line = reader.ReadLine()) != null) {
                            stats.InLines++;
                            bool sep = IsSeparator(line);
                            bool ts = (!sep) && IsTimestamp(line);
                            if (sep || ts) { Flush(); }
                            if (current == null) { current = new System.Collections.Generic.List<string>(); }
                            current.Add(line);
                        }
                    } finally { reader.Dispose(); }
                    Flush();
                    current = null;
                }
            } finally { writer.Dispose(); }
            stats.OutBytes = new System.IO.FileInfo(outFile).Length;
            return stats;
        }

        private void Flush() {
            if (current == null || current.Count == 0) { return; }
            seq++;
            bool hit;
            if (include == null || include.Length == 0) {
                hit = true;
            } else {
                hit = false;
                for (int i = 0; i < current.Count; i++) {
                    if (AnyTerm(current[i], include)) { hit = true; break; }
                }
            }
            if (hit && exclude != null && exclude.Length > 0) {
                for (int i = 0; i < current.Count; i++) {
                    if (AnyTerm(current[i], exclude)) { hit = false; break; }
                }
            }
            if (hit) {
                stats.Hits++;
                if (contextLines > 0) {
                    foreach (System.Collections.Generic.KeyValuePair<int, string[]> kv in history) {
                        if (kv.Key > lastWrittenSeq) { Emit(kv.Value); }
                    }
                }
                Emit(current.ToArray());
                lastWrittenSeq = seq;
            }
            if (contextLines > 0) {
                history.AddLast(new System.Collections.Generic.KeyValuePair<int, string[]>(seq, current.ToArray()));
                while (history.Count > contextLines) { history.RemoveFirst(); }
            }
            current = null;
        }

        private void Emit(string[] lines) {
            for (int i = 0; i < lines.Length; i++) {
                writer.WriteLine(lines[i]);
                stats.OutLines++;
            }
        }
    }
}
'@
    }
    $script:FastFilter = [DcsScan.FastFilter]
} catch { $script:FastFilter = $null }

# -Mode accepts a comma-separated combo, e.g. -Mode 'summary,distinct,gaps'.
$allowedModes = @('timeline', 'gaps', 'stats', 'distinct', 'summary', 'levels', 'extract')
$modes = @($Mode -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($modes.Count -eq 0) { throw "No mode given in -Mode '$Mode'" }
foreach ($m in $modes) {
    if ($allowedModes -notcontains $m) {
        throw ("Invalid -Mode '{0}'. Allowed: {1} (comma-separated combo allowed, e.g. 'summary,distinct')." -f $m, ($allowedModes -join '/'))
    }
}

# Allow "powershell -File script.ps1 -Match a,b" where the argument arrives as one string.
function Split-ListArgument {
    param([string[]]$Values)
    $result = New-Object 'System.Collections.Generic.List[string]'
    foreach ($v in $Values) {
        if ([string]::IsNullOrWhiteSpace($v)) { continue }
        foreach ($piece in $v.Split(',')) {
            $t = $piece.Trim()
            if ($t.Length -gt 0) { $result.Add($t) }
        }
    }
    return $result.ToArray()
}

$Match = Split-ListArgument $Match
$Exclude = Split-ListArgument $Exclude

# Resolve the log timezone from a user-supplied spec.
# Accepts: Windows TimeZoneInfo id, alias (PST/PDT/LA/losangeles/洛杉矶/CST/北京时间/UTC), or offset like -07:00.
# Returns $null when the spec is empty (no conversion).
function Get-LogTimeZone {
    param([string]$Spec)

    if ([string]::IsNullOrWhiteSpace($Spec)) { return $null }

    $s = $Spec.Trim()
    $alias = @{
        'pst'        = 'Pacific Standard Time'
        'pdt'        = 'Pacific Standard Time'
        'la'         = 'Pacific Standard Time'
        'losangeles' = 'Pacific Standard Time'
        'los angeles' = 'Pacific Standard Time'
        '洛杉矶'      = 'Pacific Standard Time'
        'cst'        = 'China Standard Time'
        '北京时间'    = 'China Standard Time'
        'utc'        = 'UTC'
    }

    $key = $s.ToLowerInvariant()
    if ($alias.ContainsKey($key)) {
        return [System.TimeZoneInfo]::FindSystemTimeZoneById($alias[$key])
    }

    try { return [System.TimeZoneInfo]::FindSystemTimeZoneById($s) } catch { }

    if ($s -match '^([+-])(\d{1,2})(:(\d{2}))?$') {
        $sign = if ($Matches[1] -eq '-') { -1 } else { 1 }
        $minutes = [int]$Matches[2] * 60 + $(if ($Matches[4]) { [int]$Matches[4] } else { 0 })
        return [System.TimeZoneInfo]::CreateCustomTimeZone('custom', [System.TimeSpan]::FromMinutes($sign * $minutes), 'custom', 'custom')
    }

    throw ("Cannot resolve -Timezone '{0}'. Use a Windows TimeZoneInfo id, an alias (PST/LA/UTC/CST/洛杉矶), or an offset like -07:00." -f $Spec)
}

function ConvertTo-TimeOrMin {
    param([string]$Text)
    $t = $Text.Trim()
    if ([string]::IsNullOrWhiteSpace($t)) { return [datetime]::MinValue }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, $timeFormat, $null, 'None', [ref]$parsed)) { return $parsed }
    if ([datetime]::TryParse($t, [ref]$parsed)) { return $parsed }
    return [datetime]::MinValue
}

function Get-LevelFromFileName {
    param([string]$FileName)

    if ($FileName -match '^(?i)(fatal)') { return 'FATAL' }
    if ($FileName -match '^(?i)(error)') { return 'ERROR' }
    if ($FileName -match '^(?i)(warn)') { return 'WARN' }
    if ($FileName -match '^(?i)(info)') { return 'INFO' }
    if ($FileName -match '^(?i)(debug)') { return 'DEBUG' }
    return $null
}

# Resolve -Path into a concrete file list. Files only - never scans for a log directory.
function Resolve-LogFiles {
    param([string[]]$Paths)

    $resolved = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'

    foreach ($p in $Paths) {
        if ([string]::IsNullOrWhiteSpace($p)) { continue }

        # "powershell -File" 会把 "a.log,b.log" 当成单个参数传进来,这里拆开。
        $rawPath = $p.Trim()
        if ((Test-Path -LiteralPath $rawPath) -or $rawPath -match '[*?]' -or -not $rawPath.Contains(',')) {
            $candidates = @($rawPath)
        }
        else {
            $candidates = @($rawPath.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 })
        }

        foreach ($candidate in $candidates) {
            if ($candidate -match '[*?]') {
                $hits = @(Get-Item -Path $candidate -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })
                if ($hits.Count -eq 0) { throw "No file matched pattern: $candidate" }
                foreach ($h in $hits) { $resolved.Add($h) }
                continue
            }

            if (Test-Path -LiteralPath $candidate -PathType Container) {
                $hits = @(Get-ChildItem -LiteralPath $candidate -File |
                    Where-Object { $_.Name -match '\.log(\.\d+)?$' } |
                    Sort-Object Name)
                if ($hits.Count -eq 0) { throw "Directory contains no *.log / *.log.N file: $candidate" }
                foreach ($h in $hits) { $resolved.Add($h) }
                continue
            }

            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $resolved.Add((Get-Item -LiteralPath $candidate))
                continue
            }

            throw "Log file not found: $candidate"
        }
    }

    return $resolved.ToArray()
}

function Read-DcsLogFile {
    param(
        [string]$Path,
        [string]$DefaultLevel,
        [int]$Limit,
        [string[]]$IncludeTerms = @(),
        [string[]]$ExcludeTerms = @()
    )

    # Cheap read-time prefilter: skip lines that cannot pass -Match/-Exclude.
    # Only applied to single-line records; block records are tested when closed.
    $hasInclude = $false; if ($IncludeTerms) { $hasInclude = @($IncludeTerms).Count -gt 0 }
    $hasExclude = $false; if ($ExcludeTerms) { $hasExclude = @($ExcludeTerms).Count -gt 0 }
    $includeLower = @(); if ($IncludeTerms) { $includeLower = @($IncludeTerms | ForEach-Object { $_.ToLowerInvariant() }) }
    $excludeLower = @(); if ($ExcludeTerms) { $excludeLower = @($ExcludeTerms | ForEach-Object { $_.ToLowerInvariant() }) }

    function Test-LineTerms {
        param([string]$Text, [string[]]$TermsLower)
        foreach ($t in $TermsLower) {
            if ($Text.ToLowerInvariant().Contains($t)) { return $true }
        }
        return $false
    }

    $fileName = [System.IO.Path]::GetFileName($Path)
    $rxSingle = [regex]'^(?:(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3}))\s+(\S+)\s+(\S+)\s+(.*)$'
    $dtStyles = [System.Globalization.DateTimeStyles]::None
    $useFast = $null -ne $script:FastRecord

    $records = New-Object 'System.Collections.Generic.List[object]'
    $current = $null
    $fieldIndex = 0
    $lineNo = 0

    foreach ($line in [System.IO.File]::ReadLines($Path, $utf8NoBom)) {
        $lineNo++
        if ($line.Length -eq 0) { continue }

        $c0 = $line[0]

        # ---- block boundary ----
        if ($c0 -eq '=' -and $line.Length -ge 20 -and $line -match '^={20,}\s*$') {
            if ($null -ne $current) {
                $blob = $current.Message
                if ($current.Detail.Length -gt 0) { $blob = $blob + "`n" + $current.Detail }
                $keep = $true
                if ($hasInclude -and -not (Test-LineTerms $blob $includeLower)) { $keep = $false }
                if ($keep -and $hasExclude -and (Test-LineTerms $current.Message $excludeLower)) { $keep = $false }
                if ($keep) { $records.Add($current) }
                $current = $null
                if ($records.Count -ge $Limit) { break }
            }
            if ($useFast) {
                $current = New-Object DcsScan.Record
                $current.Time = [datetime]::MinValue
                $current.Level = $DefaultLevel
                $current.File = $fileName
                $current.Line = $lineNo
            }
            else {
                $current = [pscustomobject]@{
                    Time    = [datetime]::MinValue
                    Level   = $DefaultLevel
                    Thread  = ''
                    Logger  = ''
                    Message = ''
                    Detail  = ''
                    File    = $fileName
                    Line    = $lineNo
                }
            }
            $fieldIndex = 0
            continue
        }

        # ---- inside a block record ----
        if ($null -ne $current) {
            if ($c0 -eq '[') {
                $close = $line.IndexOf(']')
                $value = if ($close -gt 0) { $line.Substring($close + 1).Trim() } else { $line.Trim() }
                $fieldIndex++
                switch ($fieldIndex) {
                    1 { $current.Level = $value.ToUpperInvariant() }
                    2 { $current.Time = ConvertTo-TimeOrMin $value }
                    3 { $current.Thread = $value }
                    4 { $current.Logger = $value }
                    5 { $current.Message = $value }
                    default { $current.Detail = ($current.Detail + "`n" + $value).Trim() }
                }
            }
            else {
                $current.Detail = ($current.Detail + "`n" + $line).Trim()
            }
            continue
        }

        # ---- single-line record (hot path) ----
        $m = $rxSingle.Match($line)
        if ($m.Success) {
            if ($hasInclude) {
                $hit = $false
                foreach ($term in $includeLower) {
                    if ($line.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $hit = $true; break }
                }
                if (-not $hit) { continue }
            }
            if ($hasExclude) {
                $excluded = $false
                foreach ($term in $excludeLower) {
                    if ($line.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $excluded = $true; break }
                }
                if ($excluded) { continue }
            }

            $t = [datetime]::MinValue
            $g1 = $m.Groups[1].Value
            if (-not [datetime]::TryParseExact($g1, 'yyyy-MM-dd HH:mm:ss,fff', $null, $dtStyles, [ref]$t)) {
                [datetime]::TryParse($g1, [ref]$t) | Out-Null
            }

            if ($useFast) {
                $rec = New-Object DcsScan.Record
                $rec.Time = $t
                $rec.Level = $DefaultLevel
                $rec.Thread = $m.Groups[2].Value
                $rec.Logger = $m.Groups[3].Value
                $rec.Message = $m.Groups[4].Value
                $rec.Detail = ''
                $rec.File = $fileName
                $rec.Line = $lineNo
            }
            else {
                $rec = [pscustomobject]@{
                    Time    = $t
                    Level   = $DefaultLevel
                    Thread  = $m.Groups[2].Value
                    Logger  = $m.Groups[3].Value
                    Message = $m.Groups[4].Value
                    Detail  = ''
                    File    = $fileName
                    Line    = $lineNo
                }
            }
            $records.Add($rec)
            if ($records.Count -ge $Limit) { break }
        }
    }

    if ($null -ne $current) {
        $blob = $current.Message
        if ($current.Detail.Length -gt 0) { $blob = $blob + "`n" + $current.Detail }
        $keep = $true
        if ($hasInclude -and -not (Test-LineTerms $blob $includeLower)) { $keep = $false }
        if ($keep -and $hasExclude -and (Test-LineTerms $current.Message $excludeLower)) { $keep = $false }
        if ($keep) { $records.Add($current) }
    }
    return $records
}

function Get-KeywordGroups {
    param([string[]]$InlineTerms, [string]$File)

    $groups = New-Object 'System.Collections.Generic.List[object]'
    $inline = New-Object 'System.Collections.Generic.List[string]'
    foreach ($t in $InlineTerms) { if (-not [string]::IsNullOrWhiteSpace($t)) { $inline.Add($t) } }
    if ($inline.Count -gt 0) {
        $groups.Add([pscustomobject]@{ Name = 'match'; Terms = $inline })
    }

    if ($File -and (Test-Path -LiteralPath $File)) {
        $name = 'default'
        $terms = New-Object 'System.Collections.Generic.List[string]'
        foreach ($raw in [System.IO.File]::ReadLines((Resolve-Path -LiteralPath $File).Path, $utf8NoBom)) {
            $line = $raw.Trim()
            if ($line.Length -eq 0) { continue }
            # "##" marks a comment line, keep "#" for group headers
            if ($line.StartsWith('##')) { continue }
            if ($line.StartsWith('#')) {
                if ($terms.Count -gt 0) {
                    $groups.Add([pscustomobject]@{ Name = $name; Terms = $terms })
                    $terms = New-Object 'System.Collections.Generic.List[string]'
                }
                $name = $line.Substring(1).Trim()
                if ($name.StartsWith('group:')) { $name = $name.Substring(6).Trim() }
                if ($name.Length -eq 0) { $name = 'default' }
                continue
            }
            $terms.Add($line)
        }
        if ($terms.Count -gt 0) {
            $groups.Add([pscustomobject]@{ Name = $name; Terms = $terms })
        }
    }

    return $groups
}

function Test-RecordMatch {
    param($Record, $Groups)
    if ($null -eq $Groups -or $Groups.Count -eq 0) { return $true }
    foreach ($g in $Groups) {
        foreach ($term in $g.Terms) {
            if ($Record.Message.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
            if ($Record.Detail.Length -gt 0 -and $Record.Detail.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        }
    }
    return $false
}

function Test-RecordExcluded {
    param($Record, [string[]]$Terms)
    if ($null -eq $Terms -or $Terms.Count -eq 0) { return $false }
    foreach ($term in $Terms) {
        if ([string]::IsNullOrWhiteSpace($term)) { continue }
        if ($Record.Message.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

# ---------------- main ----------------

$groups = Get-KeywordGroups -InlineTerms $Match -File $MatchFile
$includeTerms = @()
foreach ($g in $groups) { foreach ($t in $g.Terms) { $includeTerms += $t } }
$excludeTerms = $Exclude
$fromTime = if ($From) { [datetime]::Parse($From) } else { [datetime]::MinValue }
$toTime = if ($To) { [datetime]::Parse($To) } else { [datetime]::MaxValue }

$files = @(Resolve-LogFiles -Paths $Path)
if ($files.Count -eq 0) { throw "No log file resolved from -Path" }

# ---------------- extract: shrink big logs to a keyword-scoped copy ----------------
# One native pass over the original file(s); whole records (incl. stack traces) that contain
# any -Match term are copied to -OutFile. Every later query then runs on the small file.
if ($modes -contains 'extract') {
    if (@($modes).Count -gt 1) { throw "extract cannot be combined with other modes" }
    if ($null -eq $script:FastFilter) { throw "extract needs Add-Type support (use Windows PowerShell 5.1+ or pwsh)" }

    $outPath = $OutFile
    if ([string]::IsNullOrWhiteSpace($outPath)) {
        $outPath = Join-Path (Get-Location).Path ('extract-{0}.log' -f (Get-Date).ToString('yyyyMMdd-HHmmss'))
    }
    $outPath = [System.IO.Path]::GetFullPath($outPath)
    $outDir = [System.IO.Path]::GetDirectoryName($outPath)
    if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }

    $filePaths = [string[]]@($files | ForEach-Object { $_.FullName })
    $ff = New-Object DcsScan.FastFilter
    $fx = $ff.Run($filePaths, [string[]]$includeTerms, [string[]]$excludeTerms, $outPath, $ContextLines)

    $inMb = [math]::Round($fx.InBytes / 1MB, 2)
    $outKb = [math]::Round($fx.OutBytes / 1KB, 1)
    $ratio = 0
    if ($fx.InBytes -gt 0) { $ratio = [math]::Round(100.0 * $fx.OutBytes / $fx.InBytes, 2) }

    Write-Output '# ===== extract ====='
    Write-Output ('# files={0} inLines={1} records={2} outLines={3} contextLines={4}' -f @($filePaths).Count, $fx.InLines, $fx.Hits, $fx.OutLines, $ContextLines)
    Write-Output ('# include: {0}' -f $(if (@($includeTerms).Count -gt 0) { @($includeTerms) -join ' | ' } else { '<all records>' }))
    Write-Output ('# size: {0} MB -> {1} KB ({2}% of original)' -f $inMb, $outKb, $ratio)
    Write-Output ('# outFile: {0}' -f $outPath)
    Write-Output ('# next: Scan-DcsLog.ps1 -Path ''{0}'' -Mode summary' -f $outPath)
    Write-Output ('# next: Scan-DcsLog.ps1 -Path ''{0}'' -Mode timeline' -f $outPath)
    exit 0
}

$all = New-Object 'System.Collections.Generic.List[object]'
$readFiles = New-Object 'System.Collections.Generic.List[string]'
$truncated = New-Object 'System.Collections.Generic.List[string]'

foreach ($file in $files) {
    $level = Get-LevelFromFileName -FileName $file.Name
    if ([string]::IsNullOrWhiteSpace($level)) { $level = $DefaultLevel }
    $readFiles.Add($file.FullName)
    $records = Read-DcsLogFile -Path $file.FullName -DefaultLevel $level -Limit $Max -IncludeTerms $includeTerms -ExcludeTerms $excludeTerms
    if ($records.Count -ge $Max) { $truncated.Add($file.Name) }
    foreach ($r in $records) { $all.Add($r) }
}

if ($all.Count -eq 0) {
    Write-Output '# no log records found in the given file(s)'
    exit 0
}

# Timezone: log4net timestamps are naive strings written in the producer's local time.
# When -Timezone is given, convert record times to the running machine's local time,
# and interpret -From/-To (which may omit seconds) in the log timezone too.
$tz = Get-LogTimeZone -Spec $Timezone
if ($null -ne $tz) {
    $minValue = [datetime]::MinValue
    foreach ($r in $all) {
        if ($r.Time -ne $minValue) {
            $r.Time = [System.TimeZoneInfo]::ConvertTimeToUtc($r.Time, $tz).ToLocalTime()
        }
    }
    if ($From) { $fromTime = [System.TimeZoneInfo]::ConvertTimeToUtc([datetime]::Parse($From), $tz).ToLocalTime() }
    if ($To) { $toTime = [System.TimeZoneInfo]::ConvertTimeToUtc([datetime]::Parse($To), $tz).ToLocalTime() }
}

# Filter with an explicit loop (Where-Object scriptblocks are far slower at 200k+ records).
$filteredList = New-Object 'System.Collections.Generic.List[object]'
$hasGroups = @($groups).Count -gt 0
$hasExcludeTerms = $false; if ($excludeTerms) { $hasExcludeTerms = @($excludeTerms).Count -gt 0 }
foreach ($r in $all) {
    if ($r.Time -lt $fromTime -or $r.Time -gt $toTime) { continue }
    if ($hasExcludeTerms -and (Test-RecordExcluded -Record $r -Terms $excludeTerms)) { continue }
    if ($hasGroups -and -not (Test-RecordMatch -Record $r -Groups $groups)) { continue }
    $filteredList.Add($r)
}
$filtered = @($filteredList.ToArray() | Sort-Object Time)

$out = New-Object 'System.Collections.Generic.List[string]'

# Format one timeline line; collapses repeats into a count suffix.
function Get-TimelineLine {
    param($Record, [int]$Repeat)

    $line = '{0} | {1,-5} | {2} | {3}' -f $Record.Time.ToString($timeFormat), $Record.Level, $Record.Thread, $Record.Message
    if ($Repeat -gt 0) {
        $line = $line + ('  [x{0}, last at {1}]' -f ($Repeat + 1), $Record.Time.ToString('HH:mm:ss'))
    }
    if ($IncludeDetail -or $Record.Level -eq 'ERROR' -or $Record.Level -eq 'FATAL') {
        if ($Record.Detail.Length -gt 0) {
            $first = ($Record.Detail -split "`n")[0]
            if ($first.Length -gt 160) { $first = $first.Substring(0, 160) }
            $line = $line + '  ||  ' + $first
        }
    }
    return $line
}

# Get or create a per-QRCode summary entry.
function Get-BoardEntry {
    param([System.Collections.IDictionary]$Table, [string]$Qr)

    if (-not $Table.ContainsKey($Qr)) {
        $Table[$Qr] = [pscustomobject]@{
            Qr = $Qr
            FormatOk = $false
            FormatFail = $false
            FormatPieces = 0
            PrintSent = $false
            PrintOk = $false
            PrintFail = $false
            Obsolete = $false
            SentPieces = 0
            DonePieces = 0
            First = [datetime]::MinValue
            Last = [datetime]::MinValue
        }
    }

    return $Table[$Qr]
}

foreach ($mode in $modes) {
    $out.Add('')
    $out.Add(('# ===== mode: {0} =====' -f $mode))

    switch ($mode) {

    'levels' {
        $out.Add('file | level | count')
        $lvCounts = @{}
        foreach ($r in $all) {
            $k = $r.File + '|' + $r.Level
            if ($lvCounts.ContainsKey($k)) { $lvCounts[$k]++ } else { $lvCounts[$k] = 1 }
        }
        foreach ($k in ($lvCounts.Keys | Sort-Object)) {
            $parts = $k -split '\|'
            $out.Add(('{0} | {1} | {2}' -f $parts[0], $parts[1], $lvCounts[$k]))
        }
    }
    'timeline' {
        # 连续相同消息折叠为一行并标注次数,避免轮询日志刷满输出。
        $pending = $null
        $repeat = 0
        foreach ($r in $filtered) {
            if ($null -ne $pending -and $r.Message -ceq $pending.Message) {
                $repeat++
                $pending = $r
                continue
            }
            if ($null -ne $pending) { $out.Add((Get-TimelineLine -Record $pending -Repeat $repeat)) }
            $pending = $r
            $repeat = 0
        }
        if ($null -ne $pending) { $out.Add((Get-TimelineLine -Record $pending -Repeat $repeat)) }
        if ($out.Count -eq 0) { $out.Add('# no record matched the filter') }
    }

    'gaps' {
        $buckets = @{}
        foreach ($r in $filtered) {
            $key = $r.File + '|' + $r.Level
            if (-not $buckets.ContainsKey($key)) {
                $buckets[$key] = New-Object 'System.Collections.Generic.List[object]'
            }
            $buckets[$key].Add($r)
        }
        if ($groups.Count -gt 0) {
            foreach ($g in $groups) {
                $key = 'group:' + $g.Name
                $buckets[$key] = New-Object 'System.Collections.Generic.List[object]'
                foreach ($r in $filtered) {
                    foreach ($term in $g.Terms) {
                        if ($r.Message.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                            $buckets[$key].Add($r)
                            break
                        }
                    }
                }
            }
        }

        foreach ($key in ($buckets.Keys | Sort-Object)) {
            $list = $buckets[$key] | Sort-Object Time
            if ($list.Count -lt 2) {
                $out.Add(('## {0} : {1} record(s), not enough for gap analysis' -f $key, $list.Count))
                continue
            }
            $out.Add(('## {0} : {1} record(s)' -f $key, $list.Count))
            for ($i = 1; $i -lt $list.Count; $i++) {
                $delta = ($list[$i].Time - $list[$i - 1].Time)
                if ($delta.TotalMinutes -ge $GapMinutes) {
                    $prev = $list[$i - 1]
                    $next = $list[$i]
                    $out.Add(('GAP {0,8:N1} min | {1} [{2}] {3}' -f $delta.TotalMinutes, $prev.Time.ToString('MM-dd HH:mm:ss'), $prev.Level, $prev.Message))
                    $out.Add(('              -> {0} [{1}] {2}' -f $next.Time.ToString('MM-dd HH:mm:ss'), $next.Level, $next.Message))
                }
            }
        }
    }

    'stats' {
        $counter = @{}
        foreach ($r in $filtered) {
            $hour = $r.Time.ToString('yyyy-MM-dd HH')
            $names = New-Object 'System.Collections.Generic.List[string]'
            if ($groups.Count -eq 0) { $names.Add('all') }
            else {
                foreach ($g in $groups) {
                    foreach ($term in $g.Terms) {
                        if ($r.Message.IndexOf($term, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                            $names.Add($g.Name)
                            break
                        }
                    }
                }
            }
            if ($names.Count -eq 0) { $names.Add('(other)') }
            foreach ($n in $names) {
                $k = $hour + '|' + $n
                if ($counter.ContainsKey($k)) { $counter[$k]++ } else { $counter[$k] = 1 }
            }
        }
        $out.Add('hour | group | count')
        foreach ($k in ($counter.Keys | Sort-Object)) {
            $out.Add(('{0} | {1}' -f $k.Replace('|', ' | '), $counter[$k]))
        }
    }

    'distinct' {
        $map = @{}
        foreach ($r in $filtered) {
            $k = $r.Message
            if ($Normalize) { $k = [regex]::Replace($k, '\d+', '#') }
            if ($k.Length -gt 140) { $k = $k.Substring(0, 140) }
            if (-not $map.ContainsKey($k)) {
                $map[$k] = [pscustomobject]@{ Count = 0; First = $r.Time; Last = $r.Time; Level = $r.Level; Sample = $r.Message }
            }
            $e = $map[$k]
            $e.Count = $e.Count + 1
            if ($r.Time -lt $e.First) { $e.First = $r.Time }
            if ($r.Time -gt $e.Last) { $e.Last = $r.Time }
        }
        $out.Add('count  | first -> last                        | level | message')
        $rankedKeys = @($map.Keys | Sort-Object { $map[$_].Count } -Descending)
        $shownDistinct = 0
        foreach ($k in $rankedKeys) {
            $shownDistinct++
            if ($shownDistinct -gt 50) {
                $out.Add(('# ... and {0} more distinct message(s); add -Match/-Exclude or -Normalize to narrow.' -f ($rankedKeys.Count - 50)))
                break
            }
            $e = $map[$k]
            $msg = $e.Sample
            if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) }
            $out.Add(('{0,6} | {1} -> {2} | {3,-5} | {4}' -f $e.Count, $e.First.ToString('MM-dd HH:mm:ss'), $e.Last.ToString('MM-dd HH:mm:ss'), $e.Level, $msg))
        }
    }

    'summary' {
        # 版号粒度的产线统计:排版(RIP/成功/失败)与打印(下发/完成/失败/废版)。
        # 口径依据源码文案:
        #   排版成功 = "排版成功QRCode:{qr},HotinkTaskID:{ids}"      (FormattingService.cs)
        #   打印下发 = "收到打印任务：{qr},HotIds:{ids}"             (PrintService.cs)
        #   打印完成 = "P8：打印完成！版号：{qr},HotIds:{ids}"        (PrintService.cs)
        #   打印失败 = P20.x / P2 / P3 / P12 系列
        #   张数     = HotIds 的个数(一张图 = 一张)
        $boards = @{}
        $ripStartCount = 0
        $nonFlowPrintOk = 0
        $unknownQr = '(未知版号)'

        foreach ($r in $filtered) {
            $m = $r.Message
            if ($m.Length -gt 400) { $m = $m.Substring(0, 400) }
            $cur = $null

            if ($m -match '排版成功QRCode[：:]([^,，]+),HotinkTaskID[：:](.+)$') {
                $cur = Get-BoardEntry $boards $Matches[1].Trim()
                $cur.FormatOk = $true
                $n = @($Matches[2] -split '[,，]' | Where-Object { $_.Trim().Length -gt 0 }).Count
                if ($n -gt $cur.FormatPieces) { $cur.FormatPieces = $n }
            }
            elseif ($m -match '排版失败|排版文件过小|排版算法计算超时') {
                $qr = ''
                if ($m -match '失败([^,，]+?)，执行NG') { $qr = $Matches[1].Trim() }
                elseif ($m -match 'QRCode[：:]([^,，]+)') { $qr = $Matches[1].Trim() }
                if ($qr.Length -eq 0) { $qr = $unknownQr }
                $cur = Get-BoardEntry $boards $qr
                $cur.FormatFail = $true
            }
            elseif ($m -match '收到打印任务[：:]([^,，]+),HotIds[：:](.+)$') {
                $cur = Get-BoardEntry $boards $Matches[1].Trim()
                $cur.PrintSent = $true
                $n = @($Matches[2] -split '[,，]' | Where-Object { $_.Trim().Length -gt 0 }).Count
                if ($n -gt $cur.SentPieces) { $cur.SentPieces = $n }
            }
            elseif ($m -match 'P8[：:]打印完成[！!]版号[：:]([^,，]+),HotIds[：:](.+)$') {
                $cur = Get-BoardEntry $boards $Matches[1].Trim()
                $cur.PrintOk = $true
                $n = @($Matches[2] -split '[,，]' | Where-Object { $_.Trim().Length -gt 0 }).Count
                if ($n -gt $cur.DonePieces) { $cur.DonePieces = $n }
            }
            elseif ($m -match 'P20\.\d[：:]打印过程中发生错误[！!]版号[：:]([^,，]+)') {
                $cur = Get-BoardEntry $boards $Matches[1].Trim()
                $cur.PrintFail = $true
            }
            elseif ($m -match 'P2[：:]添加打印任务失败|P3[：:]添加打印任务成功但是任务列表不存在|P12[：:]添加打印任务成功') {
                $qr = ''
                if ($m -match '版号[：:]([^,，]+)') { $qr = $Matches[1].Trim() }
                if ($qr.Length -eq 0) { $qr = $unknownQr }
                $cur = Get-BoardEntry $boards $qr
                $cur.PrintFail = $true
            }
            elseif ($m -match '打印手动废版，删除任务[：:]([^,，]+),') {
                $cur = Get-BoardEntry $boards $Matches[1].Trim()
                $cur.Obsolete = $true
            }
            elseif ($m -match '非流程任务打印完成') {
                $nonFlowPrintOk++
            }

            if ($m -match 'RIP开始$|拷贝文件准备RIP操作[：:]') { $ripStartCount++ }

            if ($null -ne $cur) {
                if ($cur.First -eq [datetime]::MinValue) { $cur.First = $r.Time }
                $cur.Last = $r.Time
            }
        }

        $b = @($boards.Values)
        $fmtOkBoards = @($b | Where-Object { $_.FormatOk }).Count
        $fmtFailBoards = @($b | Where-Object { $_.FormatFail }).Count
        $sentBoards = @($b | Where-Object { $_.PrintSent }).Count
        $okBoards = @($b | Where-Object { $_.PrintOk }).Count
        $failBoards = @($b | Where-Object { $_.PrintFail }).Count
        $obsBoards = @($b | Where-Object { $_.Obsolete }).Count
        $fmtOnlyBoards = @($b | Where-Object { $_.FormatOk -and -not $_.PrintSent }).Count
        $inProgress = @($b | Where-Object { $_.PrintSent -and -not $_.PrintOk -and -not $_.PrintFail -and -not $_.Obsolete }).Count
        $donePieces = 0
        foreach ($e in ($b | Where-Object { $_.PrintOk })) { $donePieces += $e.DonePieces }
        $sentPieces = 0
        foreach ($e in ($b | Where-Object { $_.PrintSent })) { $sentPieces += $e.SentPieces }

        $out.Add('# ===== production summary (mode=summary) =====')
        $out.Add('# metric | value')
        $out.Add(('排版成功版数 | {0}' -f $fmtOkBoards))
        $out.Add(('排版失败版数 | {0}' -f $fmtFailBoards))
        $out.Add(('RIP开始次数 | {0}  # 文件名与版号无稳定映射,仅计次' -f $ripStartCount))
        $out.Add(('排版成功但未下发打印 | {0}' -f $fmtOnlyBoards))
        $out.Add(('打印下发版数 | {0}' -f $sentBoards))
        $out.Add(('打印下发张数 | {0}' -f $sentPieces))
        $out.Add(('打印完成版数 | {0}' -f $okBoards))
        $out.Add(('打印完成张数 | {0}' -f $donePieces))
        $out.Add(('打印进行中版数 | {0}' -f $inProgress))
        $out.Add(('打印失败版数 | {0}' -f $failBoards))
        $out.Add(('打印手动废版版数 | {0}' -f $obsBoards))
        $out.Add(('非流程打印完成版数 | {0}  # 白版/换膜特殊版等' -f $nonFlowPrintOk))

        if ($b.Count -gt 0) {
            $out.Add('')
            $out.Add('# board | format | print | fmtPieces | sentPieces | donePieces | first | last')
            $rows = @($b | Sort-Object Last -Descending)
            $shown = 0
            foreach ($e in $rows) {
                $shown++
                if ($shown -gt 300) {
                    $out.Add(('# ... and {0} more board(s)' -f ($rows.Count - 300)))
                    break
                }
                $fmtState = if ($e.FormatOk) { '成功' } elseif ($e.FormatFail) { '失败' } else { '-' }
                $prnState = if ($e.PrintOk) { '完成' } elseif ($e.Obsolete) { '废版' } elseif ($e.PrintFail) { '失败' } elseif ($e.PrintSent) { '进行中' } elseif ($e.FormatOk) { '未下发' } else { '-' }
                $out.Add(('{0} | {1} | {2} | {3} | {4} | {5} | {6} | {7}' -f `
                    $e.Qr, $fmtState, $prnState, $e.FormatPieces, $e.SentPieces, $e.DonePieces, `
                    $e.First.ToString('MM-dd HH:mm:ss'), $e.Last.ToString('MM-dd HH:mm:ss')))
            }
        }
        else {
            $out.Add('# no board-level event found in the selected window')
        }
    }

    }  # end switch
}  # end foreach mode

if ($out.Count -gt $OutputLines) {
    $total = $out.Count
    $out.RemoveRange($OutputLines, $total - $OutputLines)
    $out.Add(('# OUTPUT TRUNCATED: showing {0} of {1} lines (-OutputLines {2}). Narrow with -From/-To/-Match/-Exclude, or use -OutFile and read it in slices.' -f $OutputLines, $total, $OutputLines))
}

$out.Add('')
$out.Add(('# input: {0} file(s) -> {1}' -f $files.Count, (($files | ForEach-Object { $_.Name }) -join ', ')))
if ($truncated.Count -gt 0) {
    $out.Add(('# WARNING: -Max {0} reached, following file(s) were NOT fully read: {1}' -f $Max, ($truncated -join ', ')))
    $out.Add('#          narrow the window with -From/-To or raise -Max, otherwise the conclusion may miss records.')
}
$out.Add(('# filters: files={0} match={1} exclude={2} mode={3} from={4} to={5}' -f ($readFiles.Count), $(if (@($groups).Count -gt 0) { (@($groups) | ForEach-Object { $_.Name + '(' + @($_.Terms).Count + ')' }) -join ';' } else { '<none>' }), $(if (@($Exclude).Count -gt 0) { (@($Exclude) -join ',') } else { '<none>' }), $Mode, $(if ($From) { $From } else { '<begin>' }), $(if ($To) { $To } else { '<end>' })))
if ($null -ne $tz) {
    $out.Add(('# timezone: log time interpreted as [{0}], converted to machine local time ({1}) for display and filtering' -f $tz.Id, (Get-TimeZone).Id))
}
else {
    $out.Add('# timezone: NOT specified, times are shown exactly as written in the log (raw)')
}
$out.Add(('# scanned: {0} file(s), {1} record(s) read, {2} record(s) matched' -f $readFiles.Count, $all.Count, $filtered.Count))

if ($OutFile) {
    $target = if ([System.IO.Path]::IsPathRooted($OutFile)) { $OutFile } else { Join-Path (Get-Location) $OutFile }
    [System.IO.File]::WriteAllLines($target, $out, (New-Object System.Text.UTF8Encoding($true)))
    Write-Output ('written {0} line(s) -> {1}' -f $out.Count, $target)
}
else {
    $out | ForEach-Object { Write-Output $_ }
}
