# launcher\test\installer_test.ps1 - the per-user setup (packaging\installer\stonehearth_expanded.iss, docs\launcher_design.md
# section 35): compile it, install it silently into a scratch folder, check the files, the HKCU Apps & features entry and the
# Start menu entry, uninstall it silently, and check that nothing is left. No game, no game folder: the setup never touches
# one (the real install test on the clean copy is a game test).
#   powershell -File launcher\test\installer_test.ps1 -Work <scratch dir> [-Iscc <ISCC.exe>] [-Stage <a staged release folder>]
# Without -Stage a stand-in release folder is made from launcher\build_release (a release build of this tree).
# On the player's profile it only ever touches what this AppId owns, and only when it was not there before:
#   - it stops if an Apps & features entry of this AppId exists (a real install: never replaced or removed here);
#   - no desktop shortcut (the task is off), and the desktop's "Stonehearth Expanded.lnk" is checked unchanged;
#   - the Start menu folder "Stonehearth Expanded" only if there is none (else /NOICONS);
#   - everything it made is removed again (the uninstaller, then a check; a fallback clean-up in finally).
# The package test (coordinator 2026-11-27): -SetupExe <the release's -setup.exe> -Stage <that release's folder, e.g. the
# zip unpacked> -ExpectName "Stonehearth Expanded Beta 3": nothing is compiled; the real setup is installed, its files
# checked byte for byte against the release folder, then uninstalled. -Source <a scratch stock copy>: the installed
# launcher is also started once on a scratch game made from it (--game; SHEXP_PROTECT from launcher\dev_local.ini;
# refused while Discord runs: the window would show the player's card) and closed again.
# The update (Beta 4): add -OldSetupExe <the earlier release's -setup.exe> -OldStage <its release folder>: that setup goes
# in first, the new one over it; the checks after the install then also prove nothing of the earlier release is left.
param([Parameter(Mandatory)] [string] $Work,
      [string] $Iscc = 'C:\Dev\tools\InnoSetup\ISCC.exe',
      [string] $Stage = '',
      [string] $SetupExe = '',
      [string] $ExpectName = '',
      [string] $Source = '',
      # the update (coordinator 2026-11-28, Beta 4): -OldSetupExe <the earlier release's -setup.exe> -OldStage <its release
      # folder>: that setup is installed first, then -SetupExe over it (same AppId, same folder); the folder must then
      # hold exactly the new release folder (nothing of the earlier one left), the entry the new version
      [string] $OldSetupExe = '',
      [string] $OldStage = '')
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Iss = "$Repo\packaging\installer\stonehearth_expanded.iss"
$Work = [IO.Path]::GetFullPath($Work)
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Work)
$script:n = 0; $script:fail = 0
function Check([bool] $ok, [string] $what) { $script:n++; if ($ok) { "PASS  $what" } else { "FAIL  $what"; $script:fail++ } }
function Sha([string] $f) { if (-not (Test-Path -LiteralPath $f)) { return "(missing $f)" }; (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function TreeHashes([string] $root) { @(Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($root.Length + 1) + "`t" + (Sha $_.FullName) }) }
function LnkTarget([string] $lnk) { try { (New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath } catch { $null } }

$appId = [regex]::Match([IO.File]::ReadAllText($Iss), 'AppId=\{\{([0-9A-Fa-f-]{36})\}').Groups[1].Value
if (-not $appId) { throw "no AppId in $Iss" }
$UKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{$appId}_is1"
$MKey = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{$appId}_is1"
if (Test-Path -LiteralPath $UKey) { throw "an Apps & features entry of Stonehearth Expanded's AppId exists ($UKey): a real install; this test never replaces or removes it" }
$Group = Join-Path ([Environment]::GetFolderPath('Programs')) 'Stonehearth Expanded'
$groupBefore = Test-Path -LiteralPath $Group
$DeskLnk = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Stonehearth Expanded.lnk'
$deskBefore = Sha $DeskLnk
$App = "$Work\app"; $Out = "$Work\out"
foreach ($d in $App, $Out) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
[void][IO.Directory]::CreateDirectory($Out)
if ($SetupExe) {
    $SetupExe = [IO.Path]::GetFullPath($SetupExe)
    if (-not (Test-Path -LiteralPath $SetupExe -PathType Leaf)) { throw "-SetupExe: no such file: $SetupExe" }
    if (-not $Stage -or -not (Test-Path -LiteralPath "$Stage\payload\payload.json")) { throw '-SetupExe needs -Stage <the release folder it was made from>' }
    if ($OldSetupExe) {
        $OldSetupExe = [IO.Path]::GetFullPath($OldSetupExe)
        if (-not (Test-Path -LiteralPath $OldSetupExe -PathType Leaf)) { throw "-OldSetupExe: no such file: $OldSetupExe" }
        if (-not $OldStage -or -not (Test-Path -LiteralPath "$OldStage\payload\payload.json")) { throw '-OldSetupExe needs -OldStage <the release folder it was made from>' }
    }
} elseif (-not (Test-Path -LiteralPath $Iscc)) { throw "ISCC.exe not found: $Iscc" }
$PayloadTool = @("$Repo\launcher\build_release\shexp_payload.exe", "$Repo\launcher\build\shexp_payload.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

try {
    "== the release folder"
    $ver = if ($SetupExe) { ([IO.File]::ReadAllText("$Stage\payload\payload.json") | ConvertFrom-Json).Version } else { '1.0.0-test1' }
    if (-not $Stage) {
        $Stage = "$Work\stage\StonehearthExpanded-$ver"
        if (Test-Path -LiteralPath "$Work\stage") { Remove-Item -LiteralPath "$Work\stage" -Recurse -Force }
        $rel = "$Repo\launcher\build_release"
        $lv = (& "$rel\StonehearthExpanded.exe" --version 2>&1 | Out-String).Trim()
        if ($lv -notmatch ' release$') { throw "launcher\build_release\StonehearthExpanded.exe is not a release build ('$lv'): run launcher\build.cmd release" }
        [void][IO.Directory]::CreateDirectory("$Stage\payload\sub")
        foreach ($f in 'StonehearthExpanded.exe', 'StonehearthExpanded.exe.config') { Copy-Item -LiteralPath "$rel\$f" -Destination "$Stage\$f" }
        Copy-Item -LiteralPath "$Repo\packaging\README_beta.txt" -Destination "$Stage\README.txt"
        Copy-Item -LiteralPath "$Repo\packaging\README_ru.txt" -Destination "$Stage\README_ru.txt"
        Copy-Item -LiteralPath "$Repo\LICENSE" -Destination "$Stage\LICENSE.txt"
        Copy-Item -LiteralPath "$Repo\packaging\THIRD_PARTY_NOTICES.txt" -Destination "$Stage\THIRD_PARTY_NOTICES.txt"
        Copy-Item -LiteralPath "$Repo\packaging\CREDITS.txt" -Destination "$Stage\CREDITS.txt"
        Set-Content -LiteralPath "$Stage\payload\payload.json" ('{ "Version": "' + $ver + '" }')   # (a stand-in: the launcher is not run on it)
        Set-Content -LiteralPath "$Stage\payload\sub\a file with spaces.txt" 'nested'
    }
    $stageFiles = TreeHashes $Stage
    Check ($stageFiles.Count -ge 7) "release folder: $($stageFiles.Count) files ($Stage)"

    $shownName = 'Test Beta 1'   # the display name (make_release: Product.DisplayName, "Beta 3"); AppVersion stays $ver
    $wantName = if ($ExpectName) { $ExpectName } else { "Stonehearth Expanded $shownName" }
    if ($SetupExe) {
        "== the release's setup: $SetupExe ($((Get-Item -LiteralPath $SetupExe).Length) bytes, sha256 $(Sha $SetupExe))"
        $setup = "$Out\$(Split-Path $SetupExe -Leaf)"; Copy-Item -LiteralPath $SetupExe -Destination $setup   # (alone in a folder for the injection check)
    } else {
    "== compile"
    $setupName = 'shexp_setup_test'
    $o = (& $Iscc '/Q' "/DStage=$Stage" "/DAppVersion=$ver" "/DDisplayName=$shownName" '/DNumVersion=1.0.0.0' "/DOutDir=$Out" "/DOutName=$setupName" $Iss 2>&1 | Out-String).Trim()
    $setup = "$Out\$setupName.exe"
    Check ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $setup)) "ISCC compiles the .iss (exit $LASTEXITCODE$(if ($o) { ': ' + ($o -split "`n" | Select-Object -Last 2) -join ' ' }))"
    }
    $vi = (Get-Item -LiteralPath $setup).VersionInfo
    $numFile = "$($vi.FileMajorPart).$($vi.FileMinorPart).$($vi.FileBuildPart).$($vi.FilePrivatePart)"   # (the strings hold the text version)
    # the file version: x.y.z.0 of the release's version, as make_release passes it (the compiled test setup: 1.0.0.0;
    # 1.1.1: was 1.0.0.0 for both, which only the 1.0.0 betas met)
    $wantNum = if ($SetupExe) { ([regex]::Match($ver, '^\d+\.\d+\.\d+')).Value + '.0' } else { '1.0.0.0' }
    Check ($vi.ProductVersion.Trim() -eq $ver -and $numFile -eq $wantNum) "the setup's version resource ($($vi.ProductVersion.Trim()), file version $numFile, want $wantNum)"
    $o = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\check_no_injection.ps1" -Dir $Out 2>&1 | Out-String).Trim()
    Check ($LASTEXITCODE -eq 0) "check_no_injection on the setup ($(($o -split "`n")[-1]))"
    $o = (& $PayloadTool --scan-personal $setup 2>&1 | Out-String).Trim()
    Check ($LASTEXITCODE -eq 0) "personal scan of the setup ($o)"

    $instArgs = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER', "/DIR=`"$App`"", '/MERGETASKS="!desktopicon"', "/LOG=`"$Work\install.log`"")
    if ($groupBefore) { $instArgs += '/NOICONS' }   # a Start menu folder of that name is there already: left alone
    if ($OldSetupExe) {
        "== the earlier release's setup first: $OldSetupExe ($((Get-Item -LiteralPath $OldSetupExe).Length) bytes, sha256 $(Sha $OldSetupExe))"
        $oldVersion = ([IO.File]::ReadAllText("$OldStage\payload\payload.json") | ConvertFrom-Json).Version
        $p = Start-Process -FilePath $OldSetupExe -ArgumentList (@($instArgs | Where-Object { $_ -notmatch '^/LOG=' }) + "/LOG=`"$Work\install_old.log`"") -PassThru -Wait
        $oldApp = @(TreeHashes $App | Where-Object { $_ -notmatch '^unins000\.(exe|dat)\t' })
        Check ($p.ExitCode -eq 0 -and -not (Compare-Object (TreeHashes $OldStage) $oldApp)) "the earlier setup ($oldVersion) installs its release folder (exit $($p.ExitCode), $($oldApp.Count) files)"
        $k0 = Get-ItemProperty -LiteralPath $UKey -ErrorAction SilentlyContinue
        Check ($null -ne $k0 -and $k0.DisplayVersion -eq $oldVersion -and "$($k0.'Inno Setup: App Path')".TrimEnd('\') -eq $App) "its Apps & features entry: $($k0.DisplayName) $($k0.DisplayVersion), app path $($k0.'Inno Setup: App Path') (what the next setup's UsePreviousAppDir reads)"
        $oldOnly = @(Compare-Object @($oldApp | ForEach-Object { $_.Split("`t")[0] }) @($stageFiles | ForEach-Object { $_.Split("`t")[0] }) | Where-Object SideIndicator -eq '<=' | ForEach-Object InputObject)
        "  files of $oldVersion that $ver no longer ships: $($oldOnly.Count)$(if ($oldOnly.Count) { ' (' + (($oldOnly | Select-Object -First 4) -join ', ') + ')' })"
        "== the new setup over it (the update)"
    }
    "== silent install (per user, into $App)"
    $p = Start-Process -FilePath $setup -ArgumentList $instArgs -PassThru -Wait
    Check ($p.ExitCode -eq 0) "the setup exits 0 ($($p.ExitCode))"
    $appFiles = @(TreeHashes $App | Where-Object { $_ -notmatch '^unins000\.(exe|dat)\t' })
    $appDiff = @(Compare-Object $stageFiles $appFiles)
    Check ($appDiff.Count -eq 0) "the installed folder holds exactly the release folder, byte for byte ($($appFiles.Count) files)$(if ($appDiff.Count) { ': ' + (@($appDiff | Select-Object -First 6 | ForEach-Object { $_.InputObject.Split("`t")[0] + $(if ($_.SideIndicator -eq '=>') { ' (in the installed folder)' } else { ' (in the release folder)' }) }) -join ', ') })"
    Check ((Test-Path -LiteralPath "$App\unins000.exe") -and (Test-Path -LiteralPath "$App\unins000.dat")) 'the uninstaller is next to the launcher'
    $o = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\check_no_injection.ps1" -Dir $App 2>&1 | Out-String).Trim()
    Check ($LASTEXITCODE -eq 0) "check_no_injection on the installed folder, the uninstaller included ($(($o -split "`n")[-1]))"
    $k = Get-ItemProperty -LiteralPath $UKey -ErrorAction SilentlyContinue
    Check ($null -ne $k -and $k.DisplayName -eq $wantName -and $k.DisplayVersion -eq $ver -and $k.Publisher -eq 'Stonehearth Expanded' -and
           $k.InstallLocation.TrimEnd('\') -eq $App -and $k.UninstallString -match 'unins000\.exe' -and $k.DisplayIcon -match 'StonehearthExpanded\.exe') `
          "the Apps & features entry is under HKCU (${UKey}: $($k.DisplayName) $($k.DisplayVersion), $($k.InstallLocation))"
    Check (-not (Test-Path -LiteralPath $MKey)) 'nothing under HKLM'
    if (-not $groupBefore) {
        $gl = "$Group\Stonehearth Expanded.lnk"
        Check ((Test-Path -LiteralPath $gl) -and (LnkTarget $gl) -eq "$App\StonehearthExpanded.exe") "the Start menu entry starts the setup's launcher ($(LnkTarget $gl))"
    } else { "SKIP  the Start menu entry (a folder 'Stonehearth Expanded' was there before: /NOICONS)" }
    Check ((Sha $DeskLnk) -eq $deskBefore) 'the desktop shortcut task off: the desktop is as it was'
    Check (-not (Get-Process StonehearthExpanded -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$App\*" })) 'a silent setup starts no launcher (postinstall, skipifsilent)'
    $iv = (& "$App\StonehearthExpanded.exe" --version 2>&1 | Out-String).Trim()
    Check ($iv -match ' release$') "the installed launcher runs ($iv)"
    # the launcher knows a setup folder (AppContext_.SetupFolder: its shortcut then counts as ours), in a child PowerShell
    $sfProbe = "$Work\setupfolder_probe.ps1"
    Set-Content -LiteralPath $sfProbe -Encoding utf8 -Value @'
param([string] $exe, [string] $a, [string] $b)
$t = [Reflection.Assembly]::LoadFile($exe).GetType('ShExp.AppContext_', $true)
"setup folder: " + $t.GetMethod('SetupFolder').Invoke($null, [object[]]@([string]$a)) + " / " + $t.GetMethod('SetupFolder').Invoke($null, [object[]]@([string]$b))
'@
    # (the package test asks the installed release launcher itself)
    $probeExe = if ($SetupExe) { "$App\StonehearthExpanded.exe" } else { "$Repo\launcher\build_release\StonehearthExpanded.exe" }
    $so = (& powershell -NoProfile -ExecutionPolicy Bypass -File $sfProbe -exe $probeExe -a $App -b $Stage 2>&1 | Out-String).Trim()
    Check ($so -eq 'setup folder: True / False') "the launcher tells the setup's folder from a release folder ($so)"
    if ($Source) {
        "== the installed launcher starts (a scratch game, Discord closed)"
        if (@(Get-Process -Name Discord*, *discord* -ErrorAction SilentlyContinue).Count -or @([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'discord-ipc' }).Count) {
            "SKIP  the start check: Discord is running (its card would show the player's status)"
        } else {
            $SG = "$Work\game"; if (Test-Path -LiteralPath $SG) { Remove-Item -LiteralPath $SG -Recurse -Force }
            foreach ($f in 'x64\Stonehearth.exe', 'x64\stonehearthd.dll', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'x64\steam_api64.dll', 'mods\stonehearth.smod', 'mods\radiant.smod', 'steam_appid.txt', 'Stonehearth.exe') {
                [void][IO.Directory]::CreateDirectory((Split-Path "$SG\$f")); Copy-Item -LiteralPath "$Source\$f" -Destination "$SG\$f"
            }
            $psi = New-Object Diagnostics.ProcessStartInfo "$App\StonehearthExpanded.exe"
            $psi.Arguments = "--game `"$SG`""; $psi.UseShellExecute = $false; $psi.WorkingDirectory = $App
            $psi.EnvironmentVariables['SHEXP_PROTECT'] = ($DevProtect -join ';')   # a release launcher: the live library refused
            $lp = [Diagnostics.Process]::Start($psi)
            $until = (Get-Date).AddSeconds(20); while ((Get-Date) -lt $until -and -not $lp.HasExited -and $lp.MainWindowHandle -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 250; $lp.Refresh() }
            $opened = -not $lp.HasExited -and $lp.MainWindowHandle -ne [IntPtr]::Zero
            Start-Sleep 3
            $shown = (Get-Content -LiteralPath "$SG\stonehearth_expanded\launcher.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match 'window shows: Main' } | Select-Object -Last 1)
            if (-not $lp.HasExited) { [void]$lp.CloseMainWindow(); if (-not $lp.WaitForExit(15000)) { $lp.Kill(); "  (the window did not close in 15 s: killed)" } }
            Check ($opened -and $shown -match 'Not installed in this game yet') "the setup's launcher opens its window on a game ($(if ($shown) { $shown.Substring([Math]::Max(0, $shown.IndexOf('window shows'))) } else { 'no window shows line' }))"
            Check ($lp.HasExited) 'and closes again'
            Remove-Item -LiteralPath $SG -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    "== silent uninstall"
    $script:uninstallStart = Get-Date
    $p = Start-Process -FilePath "$App\unins000.exe" -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$Work\uninstall.log`"") -PassThru -Wait
    # the uninstaller runs a copy of itself from TEMP and returns at once: wait for it to finish
    $until = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $until -and ((Test-Path -LiteralPath $UKey) -or (Test-Path -LiteralPath "$App\unins000.exe"))) { Start-Sleep -Milliseconds 500 }
    Start-Sleep 2
    Check ($p.ExitCode -eq 0) "the uninstaller exits 0 ($($p.ExitCode))"
    Check (-not (Test-Path -LiteralPath $App)) "the program folder is gone$(if (Test-Path -LiteralPath $App) { ' (left: ' + ((Get-ChildItem -LiteralPath $App -Recurse -Force | ForEach-Object Name) -join ', ') + ')' })"
    Check (-not (Test-Path -LiteralPath $UKey)) 'the Apps & features entry is gone'
    if (-not $groupBefore) { Check (-not (Test-Path -LiteralPath $Group)) 'the Start menu folder is gone' }
    Check ((Sha $DeskLnk) -eq $deskBefore) 'the desktop is as it was'
    Check (Test-Path -LiteralPath $Stage) 'the release folder it was built from is untouched'
} catch { Check $false "run: $($_.Exception.Message)" }
finally {
    # fallback clean-up of what THIS run made (only this AppId's entry, only a Start menu folder that was not there before)
    if (Test-Path -LiteralPath $UKey) { Remove-Item -LiteralPath $UKey -Recurse -Force; "cleanup: removed $UKey" }
    if (-not $groupBefore -and (Test-Path -LiteralPath $Group)) {
        $gl = "$Group\Stonehearth Expanded.lnk"
        if (Test-Path -LiteralPath $gl) { Remove-Item -LiteralPath $gl -Force }
        if (-not (Get-ChildItem -LiteralPath $Group -Force)) { Remove-Item -LiteralPath $Group -Force; "cleanup: removed the Start menu folder" }
    }
    if (Test-Path -LiteralPath $App) { Remove-Item -LiteralPath $App -Recurse -Force -ErrorAction SilentlyContinue; "cleanup: removed $App" }
    # Inno's uninstaller runs from TEMP\is-<random>-uninstall.tmp and can leave that folder (its copy and a done marker):
    # the one this run's uninstall made goes too
    if ($script:uninstallStart) {
        $tmpDirs = @(Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'is-*-uninstall.tmp' -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -ge $script:uninstallStart.AddSeconds(-2) })
        foreach ($d in $tmpDirs) {
            if (@(Get-ChildItem -LiteralPath $d.FullName -Force | Where-Object { $_.Name -notin '_unins.tmp', '_unins-done.tmp' }).Count -eq 0) {
                Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue; "cleanup: removed Inno's uninstall folder $($d.Name) in TEMP"
            }
        }
    }
}
""
"$($script:n - $script:fail) of $($script:n) passed"
if ($script:fail) { exit 1 }
