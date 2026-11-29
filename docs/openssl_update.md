# OpenSSL 1.0.2h -> 1.0.2u (user request 2026-11-18: "Security concerns are important now that the game is no longer being updated")

## Why
- `stonehearthd.dll` imports 108 OpenSSL functions **by ordinal**: 63 from `LIBEAY32.dll` (EVP digests, BIO, X509, PEM,
  ERR, CRYPTO locking, RAND, DH/EC keys) and 45 from `SSLEAY32.dll` (SSL_CTX / SSL client **and** server methods for
  TLS 1.0-1.2, certificate verification, sessions). So the engine uses OpenSSL for mod hashing at load
  (`docs\load_time.md`: ~7 s per load, mostly skipped by `mod_hash_cache`) **and** for TLS connections, likely
  multiplayer and any online features. The shipped `x64\libeay32.dll` / `ssleay32.dll` are **1.0.2h (2016)**, with many
  public CVEs in exactly the TLS / ASN.1 code since.
- 1.0.2u (Dec 2019) is the last public 1.0.2 release. It keeps the 1.0.2 export ordinals (util/libeay.num is append-only),
  so it is a drop-in. 1.0.2 is end-of-life: a few later CVEs were fixed only in OpenSSL's paid 1.0.2 support, so this is
  a large improvement, not "fully current". OpenSSL 3.x has other DLL names and ordinals (would need a shim DLL).
- Performance: no measurable change expected (same algorithms and assembly; mod hashing is mostly cached).

## Build (tools\openssl\build_openssl.ps1)
- Source: `openssl-1.0.2u.tar.gz` from openssl.org, 5,355,412 bytes, sha256
  `ecd0c6ffb493dd06707d38b14bb4d8c2288bb7033735606569d8f90f89669d16` (matches openssl.org's published .sha256).
- NASM 2.16.03 win64 zip from nasm.us (513,543 bytes; nasm.us publishes no checksum for the win64 zip).
- Perl: Git for Windows' MSYS perl + `fwdslash.pm` (its perlasm pipes go through sh, which eats backslashes).
- VC-WIN64A, assembly on (SHA / AES / BN / GHASH / ECP_NISTZ256 asm), static CRT (/MT): the DLLs depend only on WS2_32,
  GDI32, ADVAPI32, USER32, KERNEL32.
- OPENSSLDIR `C:/Program Files/Common Files/SSL` (needs admin to write; the stock `/usr/local/ssl` maps to a folder any
  user can create on Windows, a known config-injection weakness, since the engine calls `OPENSSL_config`).

## Checks
- `tools\openssl\ssl_ordcheck.ps1`: all 108 imported ordinals name the same function in old and new DLLs (63 + 45);
  export counts 3,683 -> 3,699 (libeay32, additions only) and 321 -> 321 (ssleay32).
- `tools\openssl\ssl_tests.ps1`: OpenSSL's own tests, 36 of 36 pass (rsa, des, sha1/256/512, md5, hmac, dh, dsa, ecdh,
  ecdsa, ec, bn exp, constant time, evp_test vectors, heartbeat, srp, ssltest cipher list + TLS 1.0 + default SSLv23
  handshake -> TLSv1.2 ECDHE-RSA-AES256-GCM-SHA384). (`ssltest -tls1_1/-tls1_2` are not options in 1.0.2's ssltest.)
- In game (dev copy, run 20261118_231153, 100 save, `mod_hash_cache=2`): the engine re-hashed every mod with 1.0.2u and the
  hook compared each against the hash cached from 1.0.2h: **265 verified, 0 mismatches**; 19.15 t/s, 0 asserts, 0 script
  errors. Then buildprobe_200 / speed3_200 (another 30 min) ran on it too.
- Not tested: an actual TLS connection from the game (multiplayer); the TLS code paths are covered by OpenSSL's tests.

## Files
- Dev copy: `C:\Dev\Stonehearth\x64\{libeay32,ssleay32}.dll` = 1.0.2u since 2026-11-18 23:12; shipped 1.0.2h kept in
  `C:\Dev\Stonehearth\stonehearth_expanded_openssl\original_1.0.2h\`, the new ones also in `stonehearth_expanded_openssl\1.0.2u\`.
- sha256: libeay32 1.0.2u `44a0847887a83576701eb9fa42f96c2bc1013b395678934cadaf1e33ddcd250f`, ssleay32 1.0.2u
  `d1dfe81a7373cca8e6f253a4ddbbd455a72cd2112cd66b668628a8ae7069ea21`; shipped 1.0.2h libeay32
  `b7aa6b1e4981b6eafa452a2e351a322f3e44666860ac65d19741d7c47c1614e3`, ssleay32
  `f1f9d015bb57b407acf025bca242a774fd1bc587f8eb531f13e13feee83afcfa`.
- Packaging: replace the two x64 DLLs in the player's game (keep a backup for uninstall); the 32-bit root-folder copies
  (also 1.0.2h) belong to the 32-bit build our launcher does not start. The launcher keeps `OPENSSL_ia32cap=:~0x20000000`
  (Findersword's start-up fix) - harmless with 1.0.2u.

**2026-11-22 (coordinator):** both DLLs in `C:\Dev\Stonehearth\stonehearth_expanded_openssl\1.0.2u` (and the dev copy's x64 copies) had the build's full PDB path, including the Windows user name, rewritten to the bare file name (`libeay32.pdb` / `ssleay32.pdb`; scratchpad strip_pdbpath.ps1: only the CodeView string in the debug directory changes, no code). New SHA-256: libeay32 488107D004ED0DF3..., ssleay32 751DC3300671ADFE...; the DLL still loads and reports "OpenSSL 1.0.2u  20 Dec 2019". Future builds: link with /PDBALTPATH:%%_PDB%% (as native\build.cmd now does).
