# panic_report_test.ps1 - builds panic_report_test.cpp and checks the lua panic report on a COPY of our Lua DLL
# (hook\lua51\src\ldo.c radiant_set_panic_report + hook\src\lua_panic_report.h). Each case is its own process (the panic
# path really exits). -OldDll <a Lua DLL without the export> (e.g. the committed one before the change, or the game's
# original): the report must say OFF and the panic must stay as before.
# Exit 0 = every check passed.
param([string] $Dll = '', [string] $OldDll = '')
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = Split-Path (Split-Path (Split-Path $here -Parent) -Parent) -Parent
if (-not $Dll) { $Dll = Join-Path $repo 'hook\lua51\build\lua-5.1.5.dll' }
$tmp = Join-Path $env:TEMP "panic_report_test_$PID"
New-Item -ItemType Directory -Force $tmp | Out-Null
$script:fails = 0
function Check([bool]$ok, [string]$what) { if ($ok) { "ok   $what" } else { $script:fails++; "FAIL $what" } }
try {
    $vcvars = 'C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat'
    $src = Join-Path $here 'panic_report_test.cpp'
    $exe = Join-Path $tmp 'panic_report_test.exe'
    $buildOut = cmd /c "call `"$vcvars`" >nul 2>nul && cl /nologo /std:c++17 /EHsc /O2 /W4 `"$src`" /Fe:`"$exe`" /Fo:`"$tmp\\`" 2>&1"
    if (-not (Test-Path $exe)) { $buildOut; throw 'build failed' }
    $warn = @($buildOut | Where-Object { $_ -match 'warning C' })
    Check ($warn.Count -eq 0) "build: no warnings ($($warn.Count))" ; $warn
    $dllCopy = Join-Path $tmp 'lua_new.dll'; Copy-Item $Dll $dllCopy
    function Invoke-Case([string]$dllPath, [string]$case) {
        $out = & $exe $dllPath $case 2>&1 | ForEach-Object { "$_" }
        return @{ Out = @($out); Code = $LASTEXITCODE; Text = ($out -join "`n") }
    }
    function Assert-Has($r, [string]$case, [string[]]$want) { foreach ($w in $want) { Check ($r.Text.Contains($w)) "${case}: has '$w'" } }
    function Assert-Order($r, [string]$case, [string[]]$seq) {
        $pos = -1; $ok = $true
        foreach ($w in $seq) { $p = $r.Text.IndexOf($w, $pos + 1); if ($p -lt 0 -or $p -le $pos) { $ok = $false; break }; $pos = $p }
        Check $ok "${case}: in order: $($seq -join ' -> ')"
    }

    $r = Invoke-Case $dllCopy 'table'
    Check ($r.Code -eq 1) "table: exit code 1 (the DLL's exit after the panic function) - got $($r.Code)"
    Assert-Has $r 'table' @('INSTALL: ON', 'lua panic: a Lua error outside any protected call ends the game (code 2, runtime error)',
        'the error object: table ', 'lua panic:   .message = string "boom"',
        'lua panic:   #0 [C]:-1 (C global error)', 'lua panic:   #1 mods/test/panic_table.lua:2 (Lua upvalue inner)',
        'lua panic:   #2 mods/test/panic_table.lua:5 (Lua local outer)', 'lua panic:   #3 mods/test/panic_table.lua:7 (main)',
        'lua panic: 4 stack level(s); the engine', 'PANIC (engine stand-in): top')
    Assert-Order $r 'table' @('lua panic: a Lua error', '#0 [C]', '#3 mods/test', 'PANIC (engine stand-in)')
    Check ($r.Text -match 'PANIC \(engine stand-in\): top \d+, type table') 'table: the panic function still sees the table on top (the report left the stack as it was)'
    Check (-not $r.Text.Contains('NOT REACHED')) 'table: the process ended in the panic path'
    $r.Out | Where-Object { $_ -match 'lua panic' } | ForEach-Object { "       $_" }

    $r = Invoke-Case $dllCopy 'string'
    Check ($r.Code -eq 1) "string: exit code 1 - got $($r.Code)"
    Assert-Has $r 'string' @('the error object: string "mods/test/panic_string.lua:2: plain text"',
        'lua panic:   #1 mods/test/panic_string.lua:2 (Lua global named_fn)', 'PANIC (engine stand-in): top ')
    Check ($r.Text -match 'PANIC \(engine stand-in\): top \d+, type string') 'string: the panic function sees the string on top'
    Check (-not $r.Text.Contains('.message')) 'string: no table fields for a string'

    $r = Invoke-Case $dllCopy 'number'
    Check ($r.Code -eq 1) "number: exit code 1 - got $($r.Code)"
    Assert-Has $r 'number' @('the error object: number 42', 'lua panic:   #0 [C]:-1 (C global c_raise_num)')
    Check ($r.Text -match 'PANIC \(engine stand-in\): top \d+, type number') 'number: the panic function sees the number on top'

    $r = Invoke-Case $dllCopy 'cfunc'
    Check ($r.Code -eq 1) "cfunc: exit code 1 - got $($r.Code)"
    Assert-Has $r 'cfunc' @('the error object: string "raised in C"', 'lua panic:   #0 [C]:-1 (C global c_raise)',
        'lua panic:   #1 mods/test/panic_cfunc.lua:2 (Lua local caller)', 'PANIC (engine stand-in)')

    $r = Invoke-Case $dllCopy 'protected'
    Check ($r.Code -eq 0) "protected: exit code 0 - got $($r.Code)"
    Check ($r.Text.Contains('PROTECTED OK (lua_pcall status 2)')) 'protected: both errors were caught'
    Check (-not $r.Text.Contains('lua panic:') -and -not $r.Text.Contains('PANIC')) 'protected: no report, no panic'

    $r = Invoke-Case $dllCopy 'noreg'
    Check ($r.Code -eq 1) "noreg: exit code 1 - got $($r.Code)"
    Check (-not $r.Text.Contains('lua panic:')) 'noreg (nothing registered): no report'
    Check ($r.Text.Contains('PANIC (engine stand-in): top')) 'noreg: the panic function runs as before'

    if ($OldDll) {
        $oldCopy = Join-Path $tmp 'lua_old.dll'; Copy-Item $OldDll $oldCopy
        $r = Invoke-Case $oldCopy 'table'
        Check ($r.Text.Contains('INSTALL: OFF (the lua dll has no radiant_set_panic_report')) 'old DLL: the report says OFF'
        Check (-not $r.Text.Contains('lua panic:')) 'old DLL: no report'
        Check ($r.Code -eq 1 -and $r.Text.Contains('PANIC (engine stand-in): top')) "old DLL: the panic path as before (exit $($r.Code))"
    }
} catch {
    $script:fails++; "FAIL the test stopped: $($_.Exception.Message)"
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:fails) { "FAILED ($($script:fails))"; exit 1 }
'PASS'
exit 0
