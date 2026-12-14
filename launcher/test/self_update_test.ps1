# self_update_test.ps1 - Launcher 1.2's self-update (SelfUpdate.cs; UPDATE downloads the release, checks it against
# GitHub's own SHA-256 "digest", unpacks it into stonehearth_expanded\updates\<ver> and hands over), offline: a stand-in
# for GitHub's release list and download host on 127.0.0.1 (dev builds take http on the loopback address only while
# SHEXP_TEST_UPDATE_URL is set), driven through --cli self-update --no-start (the window's DoUpdateNow without the
# window and without the hand-over's start: the command it would run is printed and checked).
# Run by offline_test.ps1 on its installed fixture game; puts back what it changes (the updates folder goes).
#   powershell -File self_update_test.ps1 -Game <installed fixture game> -Work <scratch> -Exe <dev launcher>
# Output: PASS / FAIL lines, then "RESULT: <n> passed, <m> failed" (exit 1 on any failure).
param([Parameter(Mandatory)] [string] $Game, [Parameter(Mandatory)] [string] $Work, [Parameter(Mandatory)] [string] $Exe)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$script:pass = 0; $script:fail = 0
function Check([bool] $ok, [string] $what) { if ($ok) { $script:pass++; "PASS  $what" } else { $script:fail++; "FAIL  $what" } }
$Sh = Join-Path $Game 'stonehearth_expanded'
$Upd = Join-Path $Sh 'updates'
if (-not (Test-Path -LiteralPath (Join-Path $Sh 'install.json'))) { throw "not an installed fixture game: $Game" }
if (Test-Path -LiteralPath $Upd) { throw "the fixture already has an updates folder: $Upd" }
if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force }
[void][IO.Directory]::CreateDirectory($Work)

# ---- release files: zips made here (entry names exactly as given, so bad ones can be made too)
function New-Zip([string] $path, [hashtable] $entries) {
    $fs = [IO.File]::Create($path)
    $z = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
    foreach ($name in ($entries.Keys | Sort-Object)) {
        $e = $z.CreateEntry($name)
        if (-not $name.EndsWith('/')) { $s = $e.Open(); $b = [Text.Encoding]::UTF8.GetBytes([string]$entries[$name]); $s.Write($b, 0, $b.Length); $s.Dispose() }
    }
    $z.Dispose(); $fs.Dispose()
    return [IO.File]::ReadAllBytes($path)
}
function Sha([byte[]] $b) { $h = [Security.Cryptography.SHA256]::Create(); try { return (($h.ComputeHash($b) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $h.Dispose() } }
function Release([string] $v, [hashtable] $more = @{}) {
    $t = "StonehearthExpanded-$v/"
    $e = @{ "$t" = ''; "$($t)StonehearthExpanded.exe" = "fake launcher $v"; "$($t)payload/" = ''; "$($t)payload/payload.json" = "{ `"version`": `"$v`" }"; "$($t)payload/files/a/b.txt" = 'deep file' }
    foreach ($k in $more.Keys) { if ($null -eq $more[$k]) { $e.Remove($k) } else { $e[$k] = $more[$k] } }
    return $e
}
$files = @{}
$files['good'] = New-Zip "$Work\good.zip" (Release '8.0.1')
$files['again'] = New-Zip "$Work\again.zip" (Release '8.0.2')
$files['badhash'] = New-Zip "$Work\badhash.zip" (Release '8.0.3')
$files['escape'] = New-Zip "$Work\escape.zip" (Release '8.0.4' @{ 'StonehearthExpanded-8.0.4/../evil.txt' = 'escaped' })
$files['outside'] = New-Zip "$Work\outside.zip" (Release '8.0.5' @{ 'evil_top.txt' = 'outside the top folder' })
$files['nopayload'] = New-Zip "$Work\nopayload.zip" (Release '8.0.6' @{ 'StonehearthExpanded-8.0.6/payload/payload.json' = $null })
$files['trunc'] = New-Zip "$Work\trunc.zip" (Release '8.0.7')
$files['redir'] = New-Zip "$Work\redir.zip" (Release '8.0.8')
$files['setup'] = [Text.Encoding]::ASCII.GetBytes('fake setup exe 8.1.0')
$files['stream'] = New-Zip "$Work\stream.zip" (Release '8.0.9' @{ 'StonehearthExpanded-8.0.9/x.txt:hidden' = 'a stream name' })

# ---- the stand-in: /list/<case> = a release list; /dl/<file> = a release file (binary); /redir = 302 to /dl/redir
$listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0); $listener.Start()
$port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
$base = "http://127.0.0.1:$port"
function Asset([string] $name, [string] $url, [byte[]] $bytes, [string] $digest = '*') {
    if ($digest -eq '*') { $digest = 'sha256:' + (Sha $bytes) }
    $d = if ($null -eq $digest) { 'null' } else { '"' + $digest + '"' }
    return '{"name":"' + $name + '","browser_download_url":"' + $url + '","size":' + $bytes.Length + ',"digest":' + $d + '}'
}
function List([string] $v, [string[]] $assets) {
    return '[{"tag_name":"v' + $v + '","name":"Stonehearth Expanded ' + $v + '","html_url":"https://github.com/cybermp4/stonehearth_expanded/releases/tag/v' + $v + '","draft":false,"prerelease":false,"assets":[' + ($assets -join ',') + ']}]'
}
$z = 'StonehearthExpanded-{0}.zip'
$routes = [hashtable]::Synchronized(@{})
$routes['/list/good']      = @{ body = (List '8.0.1' @((Asset ($z -f '8.0.1') "$base/dl/good" $files['good']))) }
$routes['/list/again']     = @{ body = (List '8.0.2' @((Asset ($z -f '8.0.2') "$base/dl/again" $files['again']))) }
$routes['/list/badhash']   = @{ body = (List '8.0.3' @((Asset ($z -f '8.0.3') "$base/dl/badhash" $files['badhash'] ('sha256:' + (Sha $files['good']))))) }
$routes['/list/nodigest']  = @{ body = (List '8.0.3' @((Asset ($z -f '8.0.3') "$base/dl/badhash" $files['badhash'] $null))) }
$routes['/list/foreign']   = @{ body = (List '8.0.3' @((Asset ($z -f '8.0.3') 'https://example.com/cybermp4/stonehearth_expanded/releases/download/v8.0.3/x.zip' $files['badhash']))) }
$routes['/list/escape']    = @{ body = (List '8.0.4' @((Asset ($z -f '8.0.4') "$base/dl/escape" $files['escape']))) }
$routes['/list/outside']   = @{ body = (List '8.0.5' @((Asset ($z -f '8.0.5') "$base/dl/outside" $files['outside']))) }
$routes['/list/nopayload'] = @{ body = (List '8.0.6' @((Asset ($z -f '8.0.6') "$base/dl/nopayload" $files['nopayload']))) }
$routes['/list/trunc']     = @{ body = (List '8.0.7' @((Asset ($z -f '8.0.7') "$base/dl/trunc" $files['trunc']))) }
$routes['/list/redir']     = @{ body = (List '8.0.8' @((Asset ($z -f '8.0.8') "$base/redir" $files['redir']))) }
$routes['/list/stream']    = @{ body = (List '8.0.9' @((Asset ($z -f '8.0.9') "$base/dl/stream" $files['stream']))) }
$routes['/list/setup']     = @{ body = (List '8.1.0' @((Asset 'StonehearthExpanded-8.1.0-setup.exe' "$base/dl/setup" $files['setup']), (Asset ($z -f '8.1.0') "$base/dl/good" $files['good']))) }
$routes['/list/nozip']     = @{ body = (List '8.1.1' @((Asset 'StonehearthExpanded-8.1.1-setup.exe' "$base/dl/setup" $files['setup']))) }
$routes['/list/huge']      = @{ body = (List '8.1.2' @(('{"name":"' + ($z -f '8.1.2') + '","browser_download_url":"' + "$base/dl/good" + '","size":2147483648,"digest":"sha256:' + (Sha $files['good']) + '"}'))) }
$routes['/list/same']      = @{ body = '[{"tag_name":"v1.0.0","html_url":"","draft":false,"prerelease":false,"assets":[]}]' }
foreach ($k in 'good', 'again', 'badhash', 'escape', 'outside', 'nopayload', 'redir', 'setup', 'stream') { $routes["/dl/$k"] = @{ bytes = $files[$k] } }
$routes['/dl/trunc'] = @{ bytes = $files['trunc']; truncate = [Math]::Max(1, [int]([byte[]]$files['trunc']).Length / 2) }   # half the file (the zip is under 1 KB: a fixed 2000 cut nothing)
$routes['/redir'] = @{ code = 302; location = "$base/dl/redir" }
$seen = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
$rs = [powershell]::Create()
[void]$rs.AddScript({
    param($listener, $routes, $seen)
    while ($true) {
        try { $c = $listener.AcceptTcpClient() } catch { break }
        try {
            $s = $c.GetStream(); $s.ReadTimeout = 5000
            $buf = New-Object byte[] 8192; $got = New-Object Text.StringBuilder
            while ($got.ToString().IndexOf("`r`n`r`n") -lt 0) { $k = $s.Read($buf, 0, $buf.Length); if ($k -le 0) { break }; [void]$got.Append([Text.Encoding]::ASCII.GetString($buf, 0, $k)) }
            $path = ($got.ToString() -split "`r`n")[0] -replace '^GET (\S+) HTTP/1\.\d$', '$1'
            [void]$seen.Add($path)
            $r = $routes[$path]
            if (-not $r) { $r = @{ code = 404; body = '{}' } }
            $code = if ($r.code) { $r.code } else { 200 }
            if ($r.location) {
                $hdr = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $code Found`r`nLocation: $($r.location)`r`nContent-Length: 0`r`nConnection: close`r`n`r`n")
                $s.Write($hdr, 0, $hdr.Length)
            } else {
                $bytes = if ($r.bytes) { [byte[]]$r.bytes } else { [Text.Encoding]::UTF8.GetBytes([string]$r.body) }
                $type = if ($r.bytes) { 'application/octet-stream' } else { 'application/json; charset=utf-8' }
                $hdr = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $code X`r`nContent-Type: $type`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
                $s.Write($hdr, 0, $hdr.Length)
                $n = if ($r.truncate) { [Math]::Min([int]$r.truncate, $bytes.Length) } else { $bytes.Length }
                $s.Write($bytes, 0, $n)
            }
            $s.Flush()
        } catch { } finally { $c.Close() }
    }
}).AddArgument($listener).AddArgument($routes).AddArgument($seen)
$async = $rs.BeginInvoke()

# one --cli self-update run against /list/<case>; returns its output, $script:suExit
function Su([string] $case, [string[]] $more = @()) {
    $psi = New-Object Diagnostics.ProcessStartInfo $Exe
    $psi.Arguments = ((@('--cli', 'self-update', '--no-start') + $more + @('--game', $Game)) | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['SHEXP_TEST_UPDATE_URL'] = "$base/list/$case"
    $p = [Diagnostics.Process]::Start($psi)
    $t = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd(); $p.WaitForExit()
    $script:suExit = $p.ExitCode
    return $t.Trim()
}
function Line([string] $text, [string] $start) { $l = @($text -split "`r?`n" | Where-Object { $_.StartsWith($start) }); if ($l.Count) { $l[-1].Trim() } else { '' } }
function Hits([string] $path) { @($seen | Where-Object { $_ -eq $path }).Count }
# the game tree outside updates\ and the launcher's own logs, as path|size|sha (nothing there may change)
function Tree {
    @(Get-ChildItem -LiteralPath $Game -Recurse -File -Force | Where-Object {
        $_.FullName -notlike "$Upd\*" -and $_.Extension -ne '.log' -and $_.FullName -notlike "$Sh\logs\*" -and $_.Name -ne 'launcher.ini'
    } | ForEach-Object { $_.FullName.Substring($Game.Length) + '|' + $_.Length + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } | Sort-Object)
}
function Leftovers([string] $v) { @(if (Test-Path -LiteralPath "$Upd\$v") { Get-ChildItem -LiteralPath "$Upd\$v" -Force | Where-Object { $_.Name -like '*.partial' -or $_.Name -like '*.unpacking' } | ForEach-Object { $_.Name } }) }

try {
    $treeBefore = Tree
    "== a good release: downloaded, checked against GitHub's digest, unpacked, handed over"
    $o = Su 'good'
    $dir = "$Upd\8.0.1\StonehearthExpanded-8.0.1"
    Check ($suExit -eq 0 -and (Line $o 'ready: ') -eq "ready: launcher $dir\StonehearthExpanded.exe") "ready: the new launcher in updates\8.0.1 ($(Line $o 'ready: '))"
    Check ((Test-Path -LiteralPath "$dir\payload\files\a\b.txt") -and [IO.File]::ReadAllText("$dir\payload\files\a\b.txt") -eq 'deep file' -and [IO.File]::ReadAllText("$dir\StonehearthExpanded.exe") -eq 'fake launcher 8.0.1' -and [IO.File]::ReadAllText("$dir\payload\payload.json") -match '8\.0\.1') 'every file unpacked with its content (nested folders too)'
    Check ((Sha ([IO.File]::ReadAllBytes("$Upd\8.0.1\StonehearthExpanded-8.0.1.zip"))) -eq (Sha $files['good']) -and (Leftovers '8.0.1').Count -eq 0) 'the checked zip kept next to it, no .partial / .unpacking left'
    $want = '--game "' + $Game + '" --self-update 8.0.1 --after '
    Check ((Line $o 'would start: ').StartsWith("would start: $want") -and (Line $o 'would start: ') -match ' --after \d+$') "the hand-over: --game <game> --self-update 8.0.1 --after <pid> ($(Line $o 'would start: '))"
    Check ($o -match 'progress: Downloading 8\.0\.1: 100 %' -and $o -match 'progress: Checking the download' -and $o -match 'progress: Unpacking the update') 'progress: download %, the check, the unpacking'
    Check ((Compare-Object $treeBefore (Tree)) -eq $null) 'nothing in the game folder outside updates\ changed (every path, size and SHA-256)'

    "== the same release pressed twice: the checked download is used again, the folder made anew"
    $o = Su 'again'; $h1 = Hits '/dl/again'
    [IO.File]::WriteAllText("$Upd\8.0.2\StonehearthExpanded-8.0.2\stray.txt", 'left from before')
    $o = Su 'again'
    Check ($suExit -eq 0 -and (Hits '/dl/again') -eq $h1 -and $h1 -eq 1) "the second press downloads nothing ($h1 download(s) in all)"
    Check (-not (Test-Path -LiteralPath "$Upd\8.0.2\StonehearthExpanded-8.0.2\stray.txt") -and (Test-Path -LiteralPath "$Upd\8.0.2\StonehearthExpanded-8.0.2\StonehearthExpanded.exe")) 'the release folder is unpacked anew (a stray file from before is gone)'

    "== refused before any download"
    $n0 = $seen.Count
    $o = Su 'nodigest'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*GitHub gives no SHA-256 checksum for StonehearthExpanded-8\.0\.3\.zip' -and (Hits '/dl/badhash') -eq 0) "no GitHub digest: not installed, nothing downloaded ($(Line $o 'STOP'))"
    $o = Su 'foreign'
    Check ($suExit -eq 1 -and $o -match "STOP: .*not one of this project's release files") "a link outside this project's GitHub releases: refused ($(Line $o 'STOP'))"
    $o = Su 'nozip'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*the release has no StonehearthExpanded-8\.1\.1\.zip') "a zip install, the release without its zip: refused ($(Line $o 'STOP'))"
    $o = Su 'huge'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*larger than 1024 MB') "a release file over 1 GB: refused ($(Line $o 'STOP'))"
    $o = Su 'same'
    Check ($suExit -eq 1 -and $o -match 'STOP: no newer release') 'no newer release: nothing done'
    Check (@($seen | Select-Object -Skip $n0 | Where-Object { $_ -like '/dl/*' }).Count -eq 0 -and -not (Test-Path -LiteralPath "$Upd\8.1.1") -and -not (Test-Path -LiteralPath "$Upd\8.1.2")) 'none of these downloaded a file or made a version folder with a file in it'

    "== refused after the download: nothing kept, nothing unpacked"
    $o = Su 'badhash'
    Check ($suExit -eq 1 -and $o -match "STOP: .*does not match GitHub's checksum" -and -not (Test-Path -LiteralPath "$Upd\8.0.3\StonehearthExpanded-8.0.3.zip") -and -not (Test-Path -LiteralPath "$Upd\8.0.3\StonehearthExpanded-8.0.3") -and (Leftovers '8.0.3').Count -eq 0) "a file that does not match GitHub's digest: deleted, nothing unpacked ($(Line $o 'STOP'))"
    $o = Su 'trunc'
    Check ($suExit -eq 1 -and $o -match 'STOP: ' -and -not (Test-Path -LiteralPath "$Upd\8.0.7\StonehearthExpanded-8.0.7.zip") -and (Leftovers '8.0.7').Count -eq 0) "a download cut short: stopped, no file and no .partial left ($(Line $o 'STOP'))"
    $o = Su 'escape'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*a file outside its folder' -and -not (Test-Path -LiteralPath "$Upd\8.0.4\evil.txt") -and -not (Test-Path -LiteralPath "$Upd\evil.txt") -and -not (Test-Path -LiteralPath "$Upd\8.0.4\StonehearthExpanded-8.0.4") -and (Leftovers '8.0.4').Count -eq 0) "a zip entry climbing out (..): refused, nothing written ($(Line $o 'STOP'))"
    $o = Su 'outside'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*a file outside its folder' -and -not (Test-Path -LiteralPath "$Upd\8.0.5\evil_top.txt") -and -not (Test-Path -LiteralPath "$Upd\8.0.5\StonehearthExpanded-8.0.5") -and (Leftovers '8.0.5').Count -eq 0) "a zip entry outside the release's top folder: refused, nothing left ($(Line $o 'STOP'))"
    $o = Su 'stream'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*a file outside its folder' -and -not (Test-Path -LiteralPath "$Upd\8.0.9\StonehearthExpanded-8.0.9") -and (Leftovers '8.0.9').Count -eq 0) "a zip entry with a stream name (':'): refused, nothing left ($(Line $o 'STOP'))"
    $o = Su 'nopayload'
    Check ($suExit -eq 1 -and $o -match 'STOP: .*no launcher or payload' -and -not (Test-Path -LiteralPath "$Upd\8.0.6\StonehearthExpanded-8.0.6") -and (Leftovers '8.0.6').Count -eq 0) "a release zip without its payload: refused, the unpacked files removed ($(Line $o 'STOP'))"

    "== GitHub's redirect to its download host is followed"
    $o = Su 'redir'
    Check ($suExit -eq 0 -and (Hits '/redir') -eq 1 -and (Hits '/dl/redir') -eq 1 -and (Test-Path -LiteralPath "$Upd\8.0.8\StonehearthExpanded-8.0.8\StonehearthExpanded.exe")) "a 302 to the file: followed, the file checked and unpacked ($(Line $o 'ready: '))"

    "== a setup install: the setup is downloaded, checked and run silently"
    $o = Su 'setup' @('--setup')
    $setupFile = "$Upd\8.1.0\StonehearthExpanded-8.1.0-setup.exe"
    Check ($suExit -eq 0 -and (Line $o 'ready: ') -eq "ready: setup $setupFile" -and (Sha ([IO.File]::ReadAllBytes($setupFile))) -eq (Sha $files['setup'])) "ready: the checked setup ($(Line $o 'ready: '))"
    Check ((Line $o 'would start: ') -eq ('would start: /SILENT /SUPPRESSMSGBOXES /NORESTART /SELFUPDATE=1 "/GAME=' + $Game + '"') -and (Hits '/dl/good') -eq 1) "the hand-over: the setup, silent, with the game folder; the zip not downloaded ($(Line $o 'would start: '))"

    Check ((Compare-Object $treeBefore (Tree)) -eq $null) 'after every case: nothing in the game folder outside updates\ changed'
} finally {
    try { $listener.Stop() } catch { }
    try { $rs.Stop(); $rs.Dispose() } catch { }
    if (Test-Path -LiteralPath $Upd) { Remove-Item -LiteralPath $Upd -Recurse -Force }
}
"RESULT: $($script:pass) passed, $($script:fail) failed"
if ($script:fail -gt 0) { exit 1 }
