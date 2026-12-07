<#
.SYNOPSIS
    Writing-style linter: scan files or a text draft for banned words/phrases.
.DESCRIPTION
    Reads the banned-word list (../references/banned-words.txt, format: "word|suggestion" per line)
    and scans a target file, a directory, or a text string. Outputs "label:line: [hit] -> suggestion".
    Note: a single occurrence is usually fine; fix only repeated, skewed, or filler usage.
.PARAMETER Path
    Target file or directory to scan.
.PARAMETER Text
    Text draft to scan (chat replies, short drafts). Use either -Path or -Text, not both.
.PARAMETER WordsFile
    Optional custom word list path. Defaults to ../references/banned-words.txt next to this script.
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File check-writing.ps1 -Path ".\design-docs\example.md"
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File check-writing.ps1 -Path ".\src"
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File check-writing.ps1 -Text "词表原样落地，会淹没结果"
#>
param(
    [string]$Path,
    [string]$Text,
    [string]$WordsFile
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if (-not $Path -and -not $Text) {
    Write-Output "Specify -Path <file or directory> or -Text <text>."
    exit 1
}
if ($Path -and $Text) {
    Write-Output "Use either -Path or -Text, not both."
    exit 1
}

if (-not $WordsFile) {
    $WordsFile = Join-Path $PSScriptRoot '..\references\banned-words.txt'
}
if (-not (Test-Path $WordsFile)) {
    Write-Output "Words file not found: $WordsFile"
    exit 1
}

$words = @()
foreach ($line in [System.IO.File]::ReadAllLines($WordsFile, [System.Text.Encoding]::UTF8)) {
    $line = $line.Trim()
    if (-not $line -or $line.StartsWith('#')) { continue }
    $parts = $line -split '\|', 2
    $w = $parts[0].Trim()
    if (-not $w) { continue }
    $s = ''
    if ($parts.Count -gt 1) { $s = $parts[1].Trim() }
    $isCjk = $w -match '[\u4e00-\u9fff]'
    $words += [pscustomobject]@{ Word = $w; Suggest = $s; IsCjk = $isCjk }
}

function Get-Hits {
    param(
        [string[]]$Lines,
        [string]$Label,
        [ref]$Count
    )
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $text = $Lines[$i]
        foreach ($w in $script:words) {
            $hit = $false
            if ($w.IsCjk) {
                $hit = $text.Contains($w.Word)
            } else {
                $hit = [regex]::IsMatch($text, '(?i)\b' + [regex]::Escape($w.Word) + '\b')
            }
            if ($hit) {
                $Count.Value++
                Write-Output ("{0}:{1}: [{2}] -> {3}" -f $Label, ($i + 1), $w.Word, $w.Suggest)
            }
        }
    }
}

$total = 0

if ($Text) {
    $lines = $Text -split "\r?\n"
    Get-Hits -Lines $lines -Label '(text)' -Count ([ref]$total)
    Write-Output "----"
    Write-Output ("Scanned text lines: {0}, hits: {1}" -f $lines.Count, $total)
} else {
    $files = @()
    if (Test-Path $Path -PathType Container) {
        $files = Get-ChildItem -Path $Path -Recurse -File -Include *.md, *.txt, *.cs, *.py, *.json, *.xml, *.xaml |
            Where-Object { $_.FullName -notmatch '\\(bin|obj|node_modules|\.git|\.vs)\\' }
    } else {
        $files = @(Get-Item $Path)
    }

    foreach ($f in $files) {
        $lines = [System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::UTF8)
        Get-Hits -Lines $lines -Label $f.Name -Count ([ref]$total)
    }
    Write-Output "----"
    Write-Output ("Scanned files: {0}, hits: {1}" -f $files.Count, $total)
}

Write-Output "Note: hits=0 does NOT mean pass. Word lists cannot cover everything -"
Write-Output "      also review metaphors, colloquialisms, absolute claims and sentence"
Write-Output "      patterns manually (see references/sentences.md, section 3)."
