# hook\test\shell_path_test.ps1 - offline test of the Mods menu "Open folder" path repair (ShellRepairedPathFrom in
# hook\src\ui_remote.h, between "(repair begin" and "(repair end)"): the engine's path arrives with its first characters
# garbled (RC3 home test 2026-12-06). Builds that part alone with a small main() in a temp folder and runs it against a
# made-up game tree there.   powershell -File hook\test\shell_path_test.ps1
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path "$PSScriptRoot\..\..").Path
$srcText = [IO.File]::ReadAllText("$repoRoot\hook\src\ui_remote.h")
$beginAt = $srcText.IndexOf('// (repair begin'); $endAt = $srcText.IndexOf('// (repair end)')
if ($beginAt -lt 0 -or $endAt -lt $beginAt) { 'FAIL: repair markers not found in ui_remote.h'; exit 1 }
$block = $srcText.Substring($beginAt, $endAt - $beginAt)
$tmpRoot = Join-Path $env:TEMP ('shexp_shell_path_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$gameDir = "$tmpRoot\Gaming\steamapps\common\Stonehearth"
foreach ($d in "$gameDir\x64", "$gameDir\mods\cy_pet_expansion", "$tmpRoot\Gaming\steamapps\workshop\content\253250\3730494182") { [void](New-Item -ItemType Directory -Force -Path $d) }
$testCpp = @'
#include <windows.h>
#include <string>
#include <cstdio>
'@ + "`n" + $block + "`n" + @'
static int fails = 0, passes = 0;
static void Expect(const wchar_t* what, const std::wstring& got, const std::wstring& want) {
  if (got == want) { ++passes; wprintf(L"PASS  %ls\n", what); } else { ++fails; wprintf(L"FAIL  %ls: got '%ls', want '%ls'\n", what, got.c_str(), want.c_str()); }
}
int wmain(int argc, wchar_t** argv) {
  const std::wstring root = argv[1], game = root + L"\\Gaming\\steamapps\\common\\Stonehearth", exe = game + L"\\x64\\Stonehearth.exe";
  // the RC3 log's shape: the drive letter and "Gam" replaced, the rest intact
  const std::wstring garbled = std::wstring(L"\x048A:\\g\x4A3F\x8442ing\\steamapps\\common\\Stonehearth\\mods");
  Expect(L"garbled mods folder -> the game's mods folder", ShellRepairedPathFrom(exe, garbled.c_str()), game + L"\\mods");
  Expect(L"garbled mod folder -> that mod's folder", ShellRepairedPathFrom(exe, (garbled + L"\\cy_pet_expansion").c_str()), game + L"\\mods\\cy_pet_expansion");
  const std::wstring ws = std::wstring(L"\x04AC:\\g\xFFDAing\\steamapps\\workshop\\content\\253250\\3730494182");
  Expect(L"garbled Workshop item folder -> that folder", ShellRepairedPathFrom(exe, ws.c_str()), root + L"\\Gaming\\steamapps\\workshop\\content\\253250\\3730494182");
  Expect(L"forward slashes", ShellRepairedPathFrom(exe, L"\x0500:/g\x9B2Eing/steamapps/common/Stonehearth/mods/cy_pet_expansion"), game + L"\\mods\\cy_pet_expansion");
  Expect(L"a folder that does not exist -> nothing", ShellRepairedPathFrom(exe, L"\x04F7:\\g\x1234ing\\steamapps\\common\\Stonehearth\\mods\\no_such_mod"), L"");
  Expect(L"no backslash at all -> nothing", ShellRepairedPathFrom(exe, L"garbage"), L"");
  wprintf(L"RESULT: %d passed, %d failed\n", passes, fails);
  return fails ? 1 : 0;
}
'@
[IO.File]::WriteAllText("$tmpRoot\t.cpp", $testCpp, (New-Object Text.UTF8Encoding($true)))
$vcvars = 'C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat'
$ErrorActionPreference = 'Continue'
$buildOut = cmd /c "`"$vcvars`" >nul && cd /d `"$tmpRoot`" && cl /nologo /std:c++17 /EHsc /W4 /utf-8 t.cpp /Fe:t.exe" 2>&1
if (-not (Test-Path "$tmpRoot\t.exe")) { $buildOut; 'FAIL: test build'; Remove-Item -Recurse -Force $tmpRoot; exit 1 }
& "$tmpRoot\t.exe" $tmpRoot
$code = $LASTEXITCODE
Remove-Item -Recurse -Force $tmpRoot
exit $code
