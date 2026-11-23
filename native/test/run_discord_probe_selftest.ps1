# Offline self-test of the T0 probe against discord_fake_server (no Discord, no network, no game).
# Build first: native\test\build_discord_probe.cmd. The app id below is FAKE test data; it only goes to the fake pipe.
$ErrorActionPreference = 'Stop'
$bin  = Join-Path $PSScriptRoot '..\build\discord'
$probe = Join-Path $bin 'discord_ipc_probe.exe'
$fake  = Join-Path $bin 'discord_fake_server.exe'
$pipe  = '\\.\pipe\shexp-fake-discord'
$fakeApp = '123456789012345678'
$failed = 0

function Invoke-Case([string]$name, [string[]]$fakeArgs, [string[]]$probeArgs, [int]$probeWant) {
    $srv = Start-Process -FilePath $fake -ArgumentList (@('--pipe', $pipe) + $fakeArgs) -NoNewWindow -PassThru `
           -RedirectStandardOutput "$env:TEMP\shexp_fake_$name.txt"
    $null = $srv.Handle                       # keep the handle so ExitCode is readable after the exit (PS 5.1)
    Start-Sleep -Milliseconds 400
    $out = & $probe --app $fakeApp --pipe $pipe @probeArgs
    $pcode = $LASTEXITCODE
    if (-not $srv.WaitForExit(15000)) { $srv.Kill(); $scode = 99 } else { $scode = $srv.ExitCode }
    $ok = ($pcode -eq $probeWant) -and ($scode -eq 0)
    "{0,-22} probe exit {1} (want {2}), fake exit {3} -> {4}" -f $name, $pcode, $probeWant, $scode, $(if ($ok) { 'PASS' } else { 'FAIL' })
    if (-not $ok) {
        $script:failed++
        '--- probe ---'; $out
        '--- fake ---'; Get-Content "$env:TEMP\shexp_fake_$name.txt"
    }
}

Invoke-Case 'host_accept'  @('--role', 'host', '--expect-secret-len', '57')  @('--seconds', '6', '--update-after', '2') 0
Invoke-Case 'host_decline' @('--role', 'host', '--reject-close')             @('--seconds', '6', '--update-after', '2', '--decline') 0
Invoke-Case 'host_secret200' @('--role', 'host', '--expect-secret-len', '200') @('--seconds', '6', '--update-after', '2', '--secret-len', '200') 0
# DP8 (2026-11-22): the host accepts with Discord's own "Invite to Join"; the probe must neither subscribe nor answer
# (--discord-accepts), or subscribe and still never answer (--no-answer).
Invoke-Case 'host_discord_accepts' @('--role', 'host', '--expect-secret-len', '57', '--expect-no-subscribe', '--expect-no-answer') @('--seconds', '6', '--update-after', '2', '--discord-accepts') 0
Invoke-Case 'host_no_answer' @('--role', 'host', '--expect-secret-len', '57', '--expect-no-answer') @('--seconds', '6', '--update-after', '2', '--no-answer') 0
Invoke-Case 'joiner'       @('--role', 'joiner')                             @('--role', 'joiner', '--seconds', '8') 0
Invoke-Case 'refused_4006' @('--role', 'host', '--close-code', '4006')       @('--seconds', '5') 1
if ($failed) { "SELFTEST FAIL ($failed)"; exit 1 } else { 'SELFTEST PASS'; exit 0 }
