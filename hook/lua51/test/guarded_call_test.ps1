# guarded_call_test.ps1 - builds guarded_call_test.cpp and checks ai_call_guard (hook\src\ai_call_guard.h + the Lua DLL's
# radiant_guarded_call, src\ldo.c) on a COPY of our Lua DLL; also the engine's call site in stonehearthd.dll (read only).
# -OldDll <a Lua DLL without the export>: the guard must say why it is off. Exit 0 = every check passed.
param([string] $Dll = '', [string] $OldDll = '', [string] $Engine = 'C:\Dev\Stonehearth\x64\stonehearthd.dll')
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = Split-Path (Split-Path (Split-Path $here -Parent) -Parent) -Parent
if (-not $Dll) { $Dll = Join-Path $repo 'hook\lua51\build\lua-5.1.5.dll' }
$tmp = Join-Path $env:TEMP "guarded_call_test_$PID"
New-Item -ItemType Directory -Force $tmp | Out-Null
$script:fails = 0
function Check([bool]$ok, [string]$what) { if ($ok) { "ok   $what" } else { $script:fails++; "FAIL $what" } }
try {
    $vcvars = 'C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat'
    $src = Join-Path $here 'guarded_call_test.cpp'
    $exe = Join-Path $tmp 'guarded_call_test.exe'
    $buildOut = cmd /c "call `"$vcvars`" >nul 2>nul && cl /nologo /std:c++17 /EHs /O2 /W4 /wd4505 /D_CRT_SECURE_NO_WARNINGS `"$src`" /Fe:`"$exe`" /Fo:`"$tmp\\`" 2>&1"
    if (-not (Test-Path $exe)) { $buildOut; throw 'build failed' }
    $warn = @($buildOut | Where-Object { $_ -match 'warning C' })
    Check ($warn.Count -eq 0) "build: no warnings ($($warn.Count))"; $warn
    $copy = Join-Path $tmp 'lua_new.dll'; Copy-Item $Dll $copy
    $out = @(& $exe $copy 'checks' $Engine); $code = $LASTEXITCODE
    $out
    Check ($code -eq 0 -and @($out | Where-Object { $_ -match '^\d+ checks, 0 failed$' }).Count -eq 1) "all checks (exit $code)"
    $out = @(& $exe $copy 'plain'); $code = $LASTEXITCODE
    Check ($code -eq 1 -and ($out -join "`n").Contains('PANIC (engine stand-in)') -and -not ($out -join "`n").Contains('NOT REACHED')) "the same error through the plain lua_call ends the process (exit $code)"
    if ($OldDll) {
        $old = Join-Path $tmp 'lua_old.dll'; Copy-Item $OldDll $old
        $out = @(& $exe $old 'checks')
        Check (($out -join "`n").Contains('the lua dll has no radiant_guarded_call')) 'an older DLL: the guard says why it is off'
    }
} catch {
    $script:fails++; "FAIL the test stopped: $($_.Exception.Message)"
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:fails) { "FAILED ($($script:fails))"; exit 1 }
'PASS'
exit 0
