# make_launcher_lang.ps1 - the launcher's texts: launcher\lang\en.txt (the English, made from the code) and the check of
# every translation next to it (launcher\lang\<code>.txt, embedded in the exe by build.cmd). docs\translation.md
# ("The launcher") and launcher\src\Lang.cs: the code says L.T("key", "English"), L.F("key", "English {0}", ...) and
# L.N("key", "English one", "English other", n, ...); this collects every call from launcher\src\*.cs.
#   (no switch)       write launcher\lang\en.txt
#   -Check            exit 1 if en.txt is not what the code gives, or a translation is broken (a line that is not
#                     "key = text", {0} placeholders other than the English, a count without its plural forms' placeholders);
#                     lists per translation the texts it lacks (with the English: shown in English until added; a warning,
#                     exit 0) and keys the code no longer has (a warning). For branches in progress.
#   -Strict           -Check for a release (tools\make_release.ps1 runs it on the exported commit; user 2026-12-05: the
#                     launcher's translations are ours to keep complete): also exit 1 when any lang\*.txt lacks a text
#                     (missing or empty, every plural form of its lang.plural); unused keys stay a warning. The last line
#                     says "strict: release-ready" or "STRICT: not release-ready - <why>"
#   -Pseudo <code> -Out <folder>   a test language: every text as "[!...!]" (finds texts that are not translatable yet;
#                     never shipped)
# Errors (exit 2): a call whose key or English is not plain string literals, a key used with two different English
# texts, an English text that starts or ends with a space (language files cannot keep those: put the space in the code).
param([switch] $Check, [switch] $Strict, [string] $Pseudo = '', [string] $Out = '')
if ($Strict) { $Check = [switch]::Present }
$ErrorActionPreference = 'Stop'
$launcherRoot = (Resolve-Path "$PSScriptRoot\..").Path
$langDir = Join-Path $launcherRoot 'lang'
$enFile = Join-Path $langDir 'en.txt'
$sourceFiles = @(Get-ChildItem (Join-Path $launcherRoot 'src') -Filter *.cs | Sort-Object Name)

# ---- a C# string literal at $i ("..." or @"..."); returns @(text, index after it) or $null
function Read-CsLiteral([string] $s, [int] $i) {
    if ($i -ge $s.Length) { return $null }
    $verbatim = $false
    if ($s[$i] -eq '@' -and $i + 1 -lt $s.Length -and $s[$i + 1] -eq [char]34) { $verbatim = $true; $i++ }
    if ($s[$i] -ne [char]34) { return $null }
    $sb = New-Object System.Text.StringBuilder
    $i++
    while ($i -lt $s.Length) {
        $c = $s[$i]
        if ($verbatim) {
            if ($c -eq [char]34) {
                if ($i + 1 -lt $s.Length -and $s[$i + 1] -eq [char]34) { [void]$sb.Append([char]34); $i += 2; continue }
                return @($sb.ToString(), ($i + 1))
            }
            [void]$sb.Append($c); $i++; continue
        }
        if ($c -eq [char]34) { return @($sb.ToString(), ($i + 1)) }
        if ($c -eq [char]10) { return $null }
        if ($c -eq [char]92) {
            $i++
            $e = $s[$i]
            switch -CaseSensitive ($e) {
                'n' { [void]$sb.Append([char]10) }
                't' { [void]$sb.Append([char]9) }
                'r' { [void]$sb.Append([char]13) }
                '0' { [void]$sb.Append([char]0) }
                'u' { [void]$sb.Append([char][Convert]::ToInt32($s.Substring($i + 1, 4), 16)); $i += 4 }
                default { [void]$sb.Append($e) }
            }
            $i++
            continue
        }
        [void]$sb.Append($c); $i++
    }
    return $null
}
function Skip-Blank([string] $s, [int] $i) {
    while ($i -lt $s.Length) {
        if ([char]::IsWhiteSpace($s[$i])) { $i++; continue }
        if ($s[$i] -eq '/' -and $i + 1 -lt $s.Length -and $s[$i + 1] -eq '/') { while ($i -lt $s.Length -and $s[$i] -ne [char]10) { $i++ }; continue }
        break
    }
    return $i
}
# literals joined with +: @(text, index after) or $null
function Read-Joined([string] $s, [int] $i) {
    $text = ''
    while ($true) {
        $lit = Read-CsLiteral $s $i
        if (-not $lit) { return $null }
        $text += $lit[0]
        $i = Skip-Blank $s $lit[1]
        if ($s[$i] -eq '+') { $i = Skip-Blank $s ($i + 1); continue }
        return @($text, $i)
    }
}

$texts = [ordered]@{}   # key -> English (plural forms as key.one / key.other)
$plural = @{}           # plural base key -> $true
$whereAt = @{}
$problems = New-Object System.Collections.Generic.List[string]
$callCount = 0
$callRe = [regex] '(?<![\w.])L\.(T|F|N)\('
foreach ($file in $sourceFiles) {
    $s = [IO.File]::ReadAllText($file.FullName)
    if ($file.Name -eq 'Lang.cs') { continue }   # the helper itself (its comments show the calls)
    foreach ($m in $callRe.Matches($s)) {
        $lineStart = $s.LastIndexOf([char]10, [Math]::Max(0, $m.Index - 1)) + 1
        if ($s.Substring($lineStart, $m.Index - $lineStart) -match '//') { continue }   # in a comment
        $at = "$($file.Name):$(($s.Substring(0, $m.Index) -split "`n").Count)"
        $kind = $m.Groups[1].Value
        $i = Skip-Blank $s ($m.Index + $m.Length)
        $k = Read-CsLiteral $s $i
        if (-not $k) { $problems.Add("${at}: the key is not a string literal"); continue }
        $key = $k[0]
        if ($key -notmatch '^[a-z0-9_]+(\.[a-z0-9_]+)+$') { $problems.Add("${at}: key '$key' (want lower-case words joined by dots, e.g. settings.auto_close)"); continue }
        $i = Skip-Blank $s $k[1]
        if ($s[$i] -ne ',') { $problems.Add("${at}: '$key' has no English text"); continue }
        $one = Read-Joined $s (Skip-Blank $s ($i + 1))
        if (-not $one) { $problems.Add("${at}: the English of '$key' is not plain string literals"); continue }
        $pairs = @()
        if ($kind -eq 'N') {
            $i = $one[1]
            if ($s[$i] -ne ',') { $problems.Add("${at}: '$key' (L.N) has no English plural"); continue }
            $other = Read-Joined $s (Skip-Blank $s ($i + 1))
            if (-not $other) { $problems.Add("${at}: the English plural of '$key' is not plain string literals"); continue }
            $pairs = @(@("$key.one", $one[0]), @("$key.other", $other[0]))
            $plural[$key] = $true
        } else {
            if ($s[$one[1]] -ne ',' -and $s[$one[1]] -ne ')') { $problems.Add("${at}: the English of '$key' is not plain string literals"); continue }
            $pairs = @(, @($key, $one[0]))
        }
        $callCount++
        foreach ($pr in $pairs) {
            $pk = $pr[0]; $pe = $pr[1]
            if ($pe -match '^\s|\s$') { $problems.Add("${at}: the English of '$pk' starts or ends with a space (put it in the code)") }
            if ($texts.Contains($pk)) {
                if ($texts[$pk] -cne $pe) { $problems.Add("${at}: '$pk' has another English text than at $($whereAt[$pk])") }
                continue
            }
            $texts[$pk] = $pe; $whereAt[$pk] = $at
        }
    }
}
foreach ($key in @($texts.Keys)) { if ($plural.ContainsKey($key)) { $problems.Add("$($whereAt[$key]): '$key' is also a count (L.N) elsewhere") } }
if ($problems.Count) { $problems | ForEach-Object { "ERROR $_" }; exit 2 }

function Escape-Text([string] $v) { return $v.Replace('\', '\\').Replace("`r", '').Replace("`n", '\n').Replace("`t", '\t') }
function Format-LangFile($map, [string] $header) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append($header)
    foreach ($key in @($map.Keys | Sort-Object -CaseSensitive)) { [void]$sb.Append($key + ' = ' + (Escape-Text $map[$key]) + "`n") }
    return $sb.ToString()
}
function Read-LangFile([string] $path) {   # @(map, list of bad lines)
    $map = @{}; $bad = New-Object System.Collections.Generic.List[string]
    $lineNo = 0
    foreach ($raw in [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8).Split("`n")) {
        $lineNo++
        $l = $raw.TrimEnd("`r")
        if ($l.Length -eq 0 -or $l.TrimStart().StartsWith('#')) { continue }
        $eq = $l.IndexOf('=')
        if ($eq -le 0) { $bad.Add("line ${lineNo}: not 'key = text'"); continue }
        $k = $l.Substring(0, $eq).Trim(); $v = $l.Substring($eq + 1)
        if ($v.StartsWith(' ')) { $v = $v.Substring(1) }
        if ($k -notmatch '^[a-z0-9_]+(\.[a-z0-9_]+)+$') { $bad.Add("line ${lineNo}: key '$k'"); continue }
        if ($map.ContainsKey($k)) { $bad.Add("line ${lineNo}: '$k' twice") }
        $sb = New-Object System.Text.StringBuilder
        for ($j = 0; $j -lt $v.Length; $j++) {
            if ($v[$j] -eq '\' -and $j + 1 -lt $v.Length) { $j++; $c = $v[$j]; if ($c -ceq 'n') { [void]$sb.Append("`n") } elseif ($c -ceq 't') { [void]$sb.Append("`t") } else { [void]$sb.Append($c) }; continue }
            [void]$sb.Append($v[$j])
        }
        $map[$k] = $sb.ToString()
    }
    return @($map, $bad)
}
function Get-Holes([string] $v) { return (@([regex]::Matches($v, '\{\d+\}') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ',') }

$header = "# Stonehearth Expanded launcher: the English texts. Made from the code by launcher\tools\make_launcher_lang.ps1 (do not edit).`n" +
          "# A translation: copy this file to <code>.txt (e.g. ru.txt), translate the text right of ' = ', keep the keys, the`n" +
          "# {0} {1} ... placeholders and the line breaks \n; set lang.name (the language's own name), lang.plural (its plural`n" +
          "# forms, e.g. one few many) and, if the game's fonts lack its letters, lang.font_control / lang.font_body.`n" +
          "# docs\translation.md, 'The launcher'.`n"
$enText = Format-LangFile $texts $header
$utf8 = New-Object System.Text.UTF8Encoding($false)
$summary = "$($texts.Count) texts from $callCount calls in $($sourceFiles.Count) files"

if ($Pseudo) {
    if (-not $Out) { throw '-Pseudo needs -Out <folder>' }
    $fake = @{ 'lang.name' = "[!$Pseudo!]"; 'lang.plural' = 'one other' }
    foreach ($key in $texts.Keys) { $fake[$key] = '[!' + $texts[$key] + '!]' }
    New-Item -ItemType Directory -Force $Out | Out-Null
    $pp = Join-Path $Out "$Pseudo.txt"
    [IO.File]::WriteAllText($pp, (Format-LangFile $fake "# test language (make_launcher_lang.ps1 -Pseudo): never shipped`n"), $utf8)
    "wrote test language $pp ($($texts.Count) texts)"
    exit 0
}

if (-not $Check) {
    New-Item -ItemType Directory -Force $langDir | Out-Null
    [IO.File]::WriteAllText($enFile, $enText, $utf8)
    "wrote launcher\lang\en.txt ($summary)"
    exit 0
}

$exitCode = 0
$notReady = New-Object System.Collections.Generic.List[string]   # -Strict: why this is not a release's set of texts
$complete = New-Object System.Collections.Generic.List[string]
$have = if (Test-Path -LiteralPath $enFile) { [IO.File]::ReadAllText($enFile, [Text.Encoding]::UTF8) } else { '' }
if ($have -cne $enText) { "OUT OF DATE: launcher\lang\en.txt ($summary) - run launcher\tools\make_launcher_lang.ps1"; $exitCode = 1; $notReady.Add('en.txt out of date') }
else { "launcher\lang\en.txt current ($summary)" }
$bases = @{}
foreach ($key in $texts.Keys) { if ($key -match '^(.+)\.(one|other)$' -and $plural.ContainsKey($Matches[1])) { $bases[$Matches[1]] = $true } }
foreach ($tf in @(Get-ChildItem -LiteralPath $langDir -Filter *.txt | Where-Object { $_.Name -ne 'en.txt' } | Sort-Object Name)) {
    $rd = Read-LangFile $tf.FullName; $tmap = $rd[0]; $bad = $rd[1]
    $forms = if ($tmap.ContainsKey('lang.plural')) { @($tmap['lang.plural'] -split '\s+' | Where-Object { $_ }) } else { @('one', 'other') }
    $want = [ordered]@{}   # the keys this language needs -> the English shown meanwhile
    foreach ($key in $texts.Keys) {
        if ($key -match '^(.+)\.(one|other)$' -and $bases.ContainsKey($Matches[1])) {
            if ($Matches[2] -eq 'other') { foreach ($f in $forms) { $want["$($Matches[1]).$f"] = $texts[$key] } }
            continue
        }
        $want[$key] = $texts[$key]
    }
    $missing = @($want.Keys | Where-Object { -not $tmap.ContainsKey($_) -or $tmap[$_].Length -eq 0 })
    $unused = @($tmap.Keys | Where-Object { -not $want.Contains($_) -and $_ -notlike 'lang.*' } | Sort-Object)
    $holes = @($want.Keys | Where-Object { $tmap.ContainsKey($_) -and $tmap[$_].Length -gt 0 -and (Get-Holes $tmap[$_]) -ne (Get-Holes $want[$_]) })
    $noName = -not $tmap.ContainsKey('lang.name')
    # -Strict only: a text of nothing but spaces (Lang.cs shows it as it is: a blank where the words belong)
    $blank = if ($Strict) { @($want.Keys | Where-Object { $tmap.ContainsKey($_) -and $tmap[$_].Length -gt 0 -and $tmap[$_].Trim().Length -eq 0 }) } else { @() }
    "  $($tf.Name): $($want.Count - $missing.Count) of $($want.Count) texts, $($missing.Count) missing (shown in English), $($unused.Count) unused, $($holes.Count) with other {n} placeholders than the English, $($bad.Count) bad lines"
    foreach ($b in $bad) { "    BROKEN  $b" }
    if ($noName) { "    BROKEN  no lang.name (the language's own name for the Settings choice)" }
    foreach ($key in $holes) { "    PLACEHOLDERS  ${key}: '$(Get-Holes $tmap[$key])' but the English has '$(Get-Holes $want[$key])'" }
    $missingTag = if ($Strict) { 'MISSING' } else { 'missing' }
    foreach ($key in $missing) { "    $missingTag  ${key}: $(Escape-Text $want[$key])" }
    foreach ($key in $blank) { "    BLANK  ${key}: only spaces (the English: $(Escape-Text $want[$key]))" }
    foreach ($key in $unused) { "    unused  $key" }
    if ($bad.Count -or $holes.Count -or $noName) { $exitCode = 1; $notReady.Add("$($tf.Name) broken") }
    if ($Strict -and ($missing.Count + $blank.Count)) {
        $exitCode = 1
        $notReady.Add("$($tf.Name) lacks $($missing.Count + $blank.Count) of $($want.Count) texts" + $(if ($blank.Count) { " ($($blank.Count) blank)" } else { '' }))
    }
    if (-not ($bad.Count -or $holes.Count -or $noName -or $missing.Count -or $blank.Count)) { $complete.Add("$($tf.Name) $($want.Count)/$($want.Count)") }
}
if ($Strict) {
    if ($notReady.Count) { "STRICT: not release-ready - $($notReady -join '; ') (a release ships every launcher text translated)" }
    else { "strict: release-ready - en.txt current, every translation complete ($(if ($complete.Count) { $complete -join ', ' } else { 'no translation files' }))" }
}
exit $exitCode
