# al_sources_mutants.ps1 - writes mut<N>\al_sources_core.h: the real header with one deliberate bug
# (build_al_sources_test.cmd builds the test against each and expects it to FAIL).
# Usage: al_sources_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\al_sources_core.h")
$m = @{
  # 1: the wrapper never answers with our folder: OpenAL keeps 256
  '1' = @(, @('    const bool ours = (csidl & 0xFF) == kCsidlAppData && g_st.folder[0] && path;', '    const bool ours = false && path;'));
  # 2: every folder request answered with ours (not only CSIDL_APPDATA)
  '2' = @(, @('    const bool ours = (csidl & 0xFF) == kCsidlAppData && g_st.folder[0] && path;', '    const bool ours = g_st.folder[0] && path;'));
  # 3: the user's own alsoft.ini is not copied (their settings lost)
  '3' = @(, @('    const std::string ini = build_ini(had ? user : std::string(), n);', '    const std::string ini = build_ini(std::string(), n);'));
  # 4: our lines before the user's: a sources line of theirs wins
  '4' = @(, @('    s += tail;', '    s = std::string(tail) + s;'));
  # 5: no newline before ours when the user's last line has none
  '5' = @(, @('    if (!s.empty() && s.back() != ''\n'') s += "\r\n";', '    (void)0;'));
  # 6: the CSIDL flag bits not masked off (CSIDL_APPDATA | CSIDL_FLAG_CREATE passes through)
  '6' = @(, @('    const bool ours = (csidl & 0xFF) == kCsidlAppData && g_st.folder[0] && path;', '    const bool ours = csidl == kCsidlAppData && g_st.folder[0] && path;'));
  # 7: a wrapper that never answered is not reported as too late
  '7' = @(, @('    if (redirected <= 0) {', '    if (redirected < 0) {'));
}[$N]
if (-not $m) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  if (-not $t.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($r[0], $r[1])
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\al_sources_core.h", $t)
