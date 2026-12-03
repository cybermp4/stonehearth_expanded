# Run OpenSSL 1.0.2u's test programs directly (ms\test.bat can't find them here: no current-dir lookup).
param([Parameter(Mandatory)] [string] $OutDir)   # the build's out32dll
$o = $OutDir
Push-Location $o
$env:OPENSSL_CONF = '..\apps\openssl.cnf'
$res = @()
$simple = 'rsa_test', 'destest', 'ideatest', 'bftest', 'shatest', 'sha1test', 'sha256t', 'sha512t', 'md4test', 'md5test', 'rc2test',
          'rc4test', 'rmdtest', 'hmactest', 'casttest', 'wp_test', 'mdc2test', 'randtest', 'dhtest', 'dsatest', 'ecdhtest', 'ecdsatest',
          'ectest', 'exptest', 'constant_time_test', 'igetest', 'v3nametest', 'heartbeat_test', 'srptest', 'sslv2conftest',
          'enginetest', 'evp_extra_test'
foreach ($t in $simple) {
    if (-not (Test-Path ".\$t.exe")) { $res += "${t}: missing"; continue }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $null = & ".\$t.exe" 2>&1
    $res += ('{0}: exit {1} ({2:N1} s)' -f $t, $LASTEXITCODE, $sw.Elapsed.TotalSeconds)
}
$null = & .\clienthellotest.exe ..\apps\server.pem ..\apps\server.pem 2>&1; $res += "clienthellotest: exit $LASTEXITCODE"
$null = & .\evp_test.exe ..\test\evptests.txt 2>&1; $res += "evp_test evptests.txt: exit $LASTEXITCODE"
$null = & .\ssltest.exe -test_cipherlist 2>&1; $res += "ssltest -test_cipherlist: exit $LASTEXITCODE"
foreach ($v in '-tls1', '-tls1_1', '-tls1_2') {
    $null = & .\ssltest.exe $v -cert ..\apps\server.pem -CAfile ..\apps\server.pem 2>&1; $res += "ssltest ${v}: exit $LASTEXITCODE"
}
Pop-Location
Remove-Item Env:OPENSSL_CONF
$res
"failed: $(@($res | Where-Object { $_ -match 'exit [^0]|missing' }).Count) of $($res.Count)"
