# build_openssl.ps1 - OpenSSL 1.0.2u x64 DLLs (libeay32.dll / ssleay32.dll) as drop-in replacements for the game's
# 1.0.2h (x64\). See docs\openssl_update.md.
#   -Src  extracted openssl-1.0.2u (from openssl.org, sha256 ecd0c6ffb493dd06707d38b14bb4d8c2288bb7033735606569d8f90f89669d16)
#   -Nasm folder with nasm.exe (NASM 2.16.03 win64)
# Uses Git for Windows' perl (MSYS). MSYS perl runs perlasm's output pipes through sh, which eats backslashes, so
# fwdslash.pm (PERL5OPT) turns backslashes in @ARGV / $0 into forward slashes. Static CRT (/MT): the DLLs need no VC runtime.
# OPENSSLDIR = C:/Program Files/Common Files/SSL (admin-only; the stock default /usr/local/ssl is user-creatable on Windows).
param([Parameter(Mandatory)] [string] $Src, [Parameter(Mandatory)] [string] $Nasm)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$msysShim = '/' + $here.Substring(0, 1).ToLower() + ($here.Substring(2) -replace '\\', '/')
$vc = 'C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat'
$cmd = @"
call "$vc" >nul || exit /b 1
set PATH=$Nasm;%PATH%;C:\Program Files\Git\usr\bin
set PERL5LIB=$msysShim
set PERL5OPT=-Mfwdslash
cd /d "$Src" || exit /b 1
perl Configure VC-WIN64A --prefix=C:/stonehearth_expanded_openssl_unused "--openssldir=C:/Program Files/Common Files/SSL" || exit /b 2
call ms\do_win64a.bat || exit /b 3
perl ms/uplink-x86_64.pl nasm > ms\uptable.asm || exit /b 4
nasm -f win64 -o ms\uptable.obj ms\uptable.asm || exit /b 5
powershell -NoProfile -Command "(Get-Content ms\ntdll.mak) -replace '/MD\b','/MT' | Set-Content ms\ntdll.mak -Encoding ascii" || exit /b 6
nmake -f ms\ntdll.mak || exit /b 7
echo OPENSSL BUILD OK
"@
$tmp = Join-Path $env:TEMP 'stonehearth_expanded_build_openssl.cmd'
[IO.File]::WriteAllText($tmp, $cmd, (New-Object Text.UTF8Encoding($false)))
& cmd /c "`"$tmp`" 2>&1"
if ($LASTEXITCODE) { throw "OpenSSL build failed ($LASTEXITCODE)" }
"DLLs: $Src\out32dll\libeay32.dll, ssleay32.dll - check with ssl_ordcheck.ps1 -NewDir <out32dll>, test with ssl_tests.ps1"
