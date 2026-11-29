# Distribution and launch architecture (coordinator, 2026-11-26; beta 3 L1)

The goal: Stonehearth Expanded installs and starts like a normal game add-on, with Defender, SmartScreen and Smart App
Control left as they are. Nothing in this plan turns off, excludes, bypasses or changes a Windows protection, and the
player is never told to.

Builds on docs\distribution_plan.md (section 4: loading options a-e; section 6: signing) and docs\launcher_design.md
(sections 3, 4, 10, 22, 23). Those plans recommended option b (our Lua DLL loads the hook) but shipped option a
(the injector) for v1. The detection below is the reason to switch now.

## 1. The exact Defender detection

Defender's own records on the user's PC (read-only `Get-MpThreat`, `Get-MpThreatDetection` and the
Defender/Operational log, events 1116/1117):

| When | File | Process | Type / source |
|---|---|---|---|
| 2026-11-21 07:31 | `C:\Dev\StonehearthPerf-luajit\native\build\stonehearth_expanded_inject.exe` (the dev injector) | svchost | Concrete, Real-Time Protection |
| 2026-11-23 17:25 | `<game>\stonehearth_expanded\shexp_start.exe` (the beta 2 starter) | Unknown | FastPath, System |
| 2026-11-23 17:34 | `...\OneDrive\Desktop\StonehearthExpanded-1.0.0-beta2\shexp_start.exe` | StonehearthExpanded.exe | FastPath, Real-Time Protection |

All three detections have the same name: **`Behavior:Win32/DefenseEvasion.A!ml`**.
- Severity: Severe. Category: Suspicious Behavior. Action: Quarantine. Engine 1.1.26100.4.

What it means:
- `Behavior:` is a behaviour-monitoring detection: Defender saw what the process *did* at run time. It is not a file signature.
- `!ml` means a machine-learning model made the call. "FastPath" is the cloud-delivered quick rule built from that model.
- The behaviour is our injection sequence: `OpenProcess`/`CreateProcess` → `VirtualAllocEx` → `WriteProcessMemory` →
  `CreateRemoteThread(LoadLibraryW)`, in `launcher\starter\shexp_start.cpp:332-338` and `native\injector\stonehearth_expanded_inject.cpp:59-63`.
  This is the textbook DLL-injection pattern (MITRE CAR-2013-10-002). "Defense evasion" is the MITRE tactic it is filed under.

What Defender never flagged:
- the hook DLL;
- our Lua DLL, the OpenSSL DLLs and ShUiHost;
- the launcher itself;
- the edited smods.

So signing alone would not reliably fix this: a signed program doing the same remote-thread injection can still trip the
behaviour model. The fix is to stop injecting.

Both of the user's beta 2 symptoms are this one detection:
- "Defender deletes files": shexp_start.exe was quarantined.
- "Defender blocks Steam's Play button": the Steam launch option starts the launcher, the launcher starts shexp_start, and shexp_start is quarantined.

## 2. Does Stonehearth have a native extension interface?

No. The engine has no plugin folder, no plugin API and no documented native mod interface
(docs\phase1_engine_architecture.md section 4).
- Mods are Lua / JS / JSON (smods and folders).
- Lua C modules are compiled out of the shipped Lua DLL: it carries the loadlib.c "dynamic libraries not enabled" message. The engine also replaces `package.loaders`.

The only native load points are the DLLs the engine itself loads:
- **Static imports of `x64\stonehearthd.dll`:** `lua-5.1.5.dll` (80 functions), `VERSION.dll` and `WINMM.dll`. There are no delay-loads, and all three load before any engine code runs.
- GLFW's run-time `LoadLibraryA` of `dinput8.dll` (later than the imports).
- The other game-folder DLLs: tbb, sfml, openal, libcef, OpenSSL.

We already replace `x64\lua-5.1.5.dll` with our own build: `launcher\src\Known.cs:26`, Kind.Replace, hash-checked against stock and backed up. That makes it the cleanest load point there is. It is a file we ship anyway, under its own name, so it is not a new sideloading name. It loads first, so there is no race.

## 3. How established native extensions do it

| Project | How it gets into the game | Steam | Antivirus record |
|---|---|---|---|
| SKSE / F4SE / SFSE (Bethesda games) | A separate loader exe starts the game and patches it. Its log shows it finding and patching the import table, then loading the SKSE DLL. Players start the loader instead of the game. | Launch through the loader; if the game starts any other way, SKSE warns and does not work | Repeatedly quarantined or flagged: Avast "IDP.Generic", Defender deleting the loader. The readme answers "it is not a virus", and forums tell players to add exclusions, which we never do. |
| Ultimate ASI Loader, ReShade, DXVK, Special K | A **proxy DLL** in the game folder under a name the game already loads (dinput8, version, winmm, dxgi, d3d9 ...). It forwards the real calls and loads the plugins inside the process. | Steam's Play button unchanged; nothing to set | Occasional flags for the well-known proxy names (version.dll sideloading heuristics), but no cross-process behaviour, so no injection detections |
| Project Zomboid (ZombieBuddy and other Java mods) | The game runtime's **own** extension interface: a JVM agent (`-agentlib:` / `-javaagent:`), given in Steam's launch options before a `--` separator. Editing ProjectZomboid64.json works too, but game updates re-download that file. | `%command%`-style launch options; survives updates | Uses a documented runtime feature, so there is nothing to detect |

What we take from this:
- Where the runtime has an official interface, use it. Stonehearth has none.
- The next best is a DLL the game already loads, running inside the game process. This is the proxy-DLL family, and the one family with no injection detections.
- A separate loader that injects is the SKSE model, and it carries SKSE's antivirus history. That is exactly what hit us.

## 4. The recommended architecture

### 4.1 Loading: our Lua DLL starts the hook (distribution plan option b)

At process start our `x64\lua-5.1.5.dll` loads with the engine's imports. Its `DllMain(DLL_PROCESS_ATTACH)` does only `DisableThreadLibraryCalls` and `CreateThread`.
- Nothing else runs under the loader lock (Microsoft's DLL best practices).
- The thread loads the hook with `LoadLibraryExW` on the hook's full path, with `LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32`. There is no search-path lookup.

The thread loads only when all of these hold:
- the image is `<game>\x64\Stonehearth.exe` or our `Stonehearth_Expanded.exe` copy;
- the command line has no ` --type=` (Classic UI's CEF subprocesses use the same exe; ShUiHost is ours and loads no hook);
- the hook file exists;
- there is no kill switch: the environment variable `SHEXP_NO_HOOK=1` or the file `<game>\stonehearth_expanded\hook_off`. These are for support and bug triage only.

The hook keeps its own engine check: stonehearthd TimeDateStamp 0x5C33BC76, SizeOfImage 0x3B31000. On a mismatch it stays off and logs why.

Timing: this is earlier than the injector, which polls until the Lua DLL is mapped. So mh_early always makes the ~3 s mod-hash deadline. The guarded late path stays as a fallback.

Never a static import of the hook: the game must still start if the hook is missing.

### 4.2 Starting the game: plain CreateProcess, no injection anywhere

- The launcher's PLAY starts the exe (`Stonehearth.exe`, or the lower-memory copy) with an ordinary `CreateProcess`.
  - Working directory: the game root. Environment: `SteamAppId=253250`.
  - shexp_start.exe loses its injection code. Either it becomes a plain starter or it goes away, and the C# launcher starts the game itself.
  - The starter's hash checks move into the launcher, which already hash-checks every managed file.
- The release package contains **no** `VirtualAllocEx`, `WriteProcessMemory` or `CreateRemoteThread` code. That is one check of the PE imports per release: a test that fails if the import tables of the package's PE files contain those three.
- `native\injector\stonehearth_expanded_inject.exe` stays a dev tool for the bench and play-test scripts on the dev copy. It is never in the package.

### 4.3 Steam

- **Steam's Play button, no launch option:** the root exe relaunches x64, x64 loads our Lua DLL, and the Lua DLL loads the hook. That is full Expanded.
  - The overlay, play time, cloud saves and Workshop mods are unchanged: the game is Steam's own child process as always.
  - This removes the beta 2 known issue "Steam's Play runs without our engine fixes".
  - It also removes L10 ("Get Stonehearth Expanded" on Steam starts), because the hook is in.
- **Custom launch options with `%command%`:** still supported.
  - `"<game>\stonehearth_expanded\StonehearthExpanded.exe" %command% <player options>`: Steam's Play opens the launcher, and PLAY then starts the game with the player's options passed on. This is for players who want the launcher (lower-memory copy, settings) on every start.
  - The existing "Set it for me" code (launcher_design.md section 22) stays. It becomes optional and is no longer needed for the fixes to load.
  - Options without the launcher (`OPENSSL_ia32cap=... %command%`, `cmd /c ...`) keep working: the hook comes from the Lua DLL whatever starts the game.
- **Steam's Verify** puts the stock Lua DLL back, so Expanded is cleanly off.
  - The patched-smod pop-up says so, and the launcher's Repair puts our files back.
  - Steam's update path behaves the same.
- **force_32_bit=true:** no native fixes (x64 only), as today. The launcher says so.

### 4.4 ACE and the other mods

Nothing changes for mods:
- ACE is a Lua mod.
- `stonehearth_expanded_ace` stays its own mod, enabled only with ACE (launcher_design.md section 26).
- The hook's ACE guards are unchanged.
- Steam's Play now gives ACE players the hook too. Today it does not: some ACE fixes are guarded only by the hook (door_frc, ace_separation.md).

### 4.5 No administrator rights

Everything goes into the Steam library folder (writable by the user on a standard Steam install) and `%LOCALAPPDATA%`.
- Nothing goes under HKLM, no service, no driver, no scheduled task, no firewall rule, no IFEO or AppInit entry.
- The launcher's manifest stays `asInvoker`.
- If a library folder is not writable (a custom ACL), the launcher says so and stops. It does not elevate itself silently.

### 4.6 What stays as it is, and the risks left

- The lower-memory `Stonehearth_Expanded.exe` copy is an unsigned exe with a new hash (Radiant's, edited by UpdateResource).
  - Defender has not flagged it.
  - Smart App Control in enforcing mode blocks it, and the existing SAC fallback (launcher_design.md section 10) handles that.
  - It is the one remaining "a program edits another exe" pattern. If it is ever flagged, the fallback is to drop it; the heap gain is small.
- CEF's own files (libcef.dll and the rest, from the CEF builds) are third-party binaries that we neither build nor sign.
  - Check whether they are Authenticode-signed. If not, Smart App Control in enforcing mode may block Modern UI. Classic (Chrome 54) stays as the fallback.
- Behaviour models change. A release can still meet an ML false positive on brand-new unsigned files. Section 6 is how we handle that: submit, never exclude.

## 5. Signing (Authenticode)

What to sign:
- **Only our own binaries:** StonehearthExpanded.exe, shexp_start.exe (while it exists), stonehearth_expanded.dll, lua-5.1.5.dll, the OpenSSL libeay32/ssleay32 we compile, and ShUiHost.exe.
- **Never** Radiant's, Valve's or CEF's files, and never the edited exe copy (it is Radiant's binary).

Implemented in `tools\make_release.ps1`, step `sign`, run between build and payload:
- payload.json then records the *signed* hashes, so the launcher's file checks stay consistent.
- The OpenSSL DLLs are copied first and the copies are signed; the input folder is never changed.
- Each file is signed with `signtool sign /sha1 <thumbprint> /fd sha256 /tr <RFC 3161 URL> /td sha256`.
- Then each signature is checked: `Get-AuthenticodeSignature` must say Valid, show the expected signer thumbprint and carry a timestamp. Anything else stops the release.
- Usage: `-Steps export,build,sign,payload,stage,zip,verify -SignThumbprint <cert in Cert:\CurrentUser\My> -TimestampUrl <TSA>`.
  - signtool is found under the Windows Kits (10.0.26100 is installed here), or passed with `-SignTool`.
  - The certificate's private key can sit on a token or HSM (the CA/B rules since 2023): signtool only needs the certificate in the store.
- Not run end to end yet: there is no certificate. The step refuses to start without one.

Where the certificate comes from (distribution_plan.md section 6; the user wants SignPath):
- **SignPath Foundation** (free for open source, signpath.org/apply). Their terms need an OSI licence for the project, and our repo also carries patches to Radiant's Lua. Ask them up front whether a mod that patches a proprietary game qualifies. SignPath signs in their CI from a GitHub build, which fits the reproducible build below.
- Fallbacks: Certum Open Source code signing (from EUR 69); an OV certificate (about $150-300 a year, key on a token / cloud HSM, at most 460 days since March 2026); or Azure Artifact Signing (about $9.99 a month, individuals only in the US and Canada).
- Not EV: since 2024 it no longer skips SmartScreen's reputation build-up.

What signing buys:
- SmartScreen reputation that builds up per signer instead of per file;
- Smart App Control allowing signed DLLs;
- Defender's cloud models weighing a known signer.

It does **not** make injection acceptable (section 1).

## 6. Reproducible builds and SHA-256

Already in place:
- `SHA256SUMS.txt` inside the folder and outside the zip, in sha256sum's binary format;
- the `verify` step (unzip and compare everything);
- the C# builds use `/deterministic+` and `/pathmap`;
- the starter is built with `/Brepro`.

Added today:
- `/Brepro` for the hook (`native\build.cmd`, compiler and linker, mimalloc too) and for ShUiHost (`native\uihost\build_uihost.cmd`, CFLAGS and link).
  - No `__DATE__` / `__TIME__` in our sources (checked).
  - `/PDBALTPATH:%_PDB%` already keeps local paths out of the binaries.
- `make_release.ps1`:
  - the zip's entry times are the commit time (they were the build PC's file times);
  - README's `{DATE}` is the commit date (it was today's date);
  - file order is ordinal.
  - The self-test proves that the same folder gives the same zip bytes.
- `make_release.ps1 -Steps repro -CompareTo <other pkg folder or its SHA256SUMS.txt>` lists every file that differs between two builds of the same commit, and fails if any does. Compare **unsigned** builds: a signature differs per signing.
- Beta 4: payload.json's `Built` is the commit time. Beta 3's repro check (a second build of eb774f0) matched 90 of 91
  files; the one difference was payload.json's Built, the build time.
  - `shexp_payload.exe --built <ISO 8601 time>` stores it as UTC in one fixed form (`yyyy-MM-ddTHH:mm:ssZ`). Without
    it, `SOURCE_DATE_EPOCH` is used if set, else now.
  - The payload step passes the commit time and then checks payload.json's Built against it.
  - offline_test checks it: two builds for one moment (written in two time zones) are byte-identical, file for file;
    SOURCE_DATE_EPOCH gives the same payload.json; a bad value is refused. make_release -SelfTest checks the UTC stamp
    and that the repro compare names a differing payload.json.

Not yet reproducible:
- **The Lua DLL:** `native\lua51\build_lua.cmd` has no `/Brepro` yet. Adding it changes a build input, so the export check then demands a rebuilt and re-tested DLL. Do it with the next Lua rebuild for beta 3.
- **OpenSSL:** built outside the repo (C:\Dev\Stonehearth\stonehearth_expanded_openssl). Record its build script and flags in the repo, then check it the same way.
- **The proof:** two builds of one commit on two folders, then `repro`. That needs the game slot (the build step's rule), so it goes on the beta 3 list.

## 7. Microsoft false-positive submission

Implemented: `make_release.ps1 -Steps wdsi` writes `<pkg>\wdsi\`:
- `StonehearthExpanded-<version>-binaries.zip`: our PE files from the stage, with fixed entry times;
- `submission.txt`: product, version, publisher, the commit, the detection name (`-Detection`, default the one above), what the files do, and every file's SHA-256 and signer.

Nothing is uploaded from here. The user submits at https://www.microsoft.com/wdsi/filesubmission:
- choose "Software developer" and "Incorrectly detected";
- give the detection name;
- wait for the final determination before announcing the release.

Microsoft has no allow-list programme for developers, so this repeats for every release with new hashes.

Submit only after the loader change. The current starter really does inject, so Microsoft may well uphold that detection.

## 8. Installer exe or zip?

**Recommendation: yes, a signed per-user installer for the public v1. Keep the zip for testers until signing exists.**

Why:
- One downloaded file carries the Mark of the Web, instead of a zip whose extracted files all inherit it.
  - That one file is signed and builds SmartScreen reputation.
  - The user's detection ran from `OneDrive\Desktop\...\` because a zip is extracted wherever the player happens to be, often a synced folder.
  - An installer puts the launcher in `%LOCALAPPDATA%\Programs\Stonehearth Expanded\` instead.
- A Start-menu entry, the desktop-shortcut question (L6), and an "Apps & features" uninstall entry under HKCU, all without admin.
- The installer only places the launcher and the payload. The launcher's existing INSTALL does the game-folder work (hash-checked, journaled, byte-for-byte uninstall), so none of that is rewritten.

Tool: **Inno Setup** (free, widely used for games, `PrivilegesRequired=lowest`, a SignTool hook signs both the setup and its uninstaller). It is a download, so it needs the user's OK first.
- Not MSIX: its package sandbox makes writing into the Steam library awkward, and it needs signing anyway.
- Not a self-written setup exe: more unsigned code with no reputation.

Caveat: unsigned Inno installers are themselves frequent ML false positives. So the installer ships **with** signing, not before.

## 9. Work list (owners)

| # | Work | Owner | Needs |
|---|---|---|---|
| A1 | Lua DLL starts the hook (section 4.1): DllMain thread, guards, kill switch; rebuild with `/Brepro`; Lua regression and a start-timing check (mh_early before the first mod hash) | native / Lua chat | game slot for the timing check |
| A2 | The launcher starts the game with plain CreateProcess; the starter's injection is removed and its checks move into the launcher; the release check fails on remote-thread imports | launcher chat (after its L2-L12) | A1 |
| A3 | Tests: Steam Play without options = full Expanded; `%command%` wrapper; other launch options; ACE on/off; Verify → pop-up → Repair; Play without Expanded = stock; Defender real-time ON with default settings, no exclusions (the clean_install_test PC) | coordinator + launcher chat | A1, A2 |
| A4 | Certificate: the SignPath application (ask about the Radiant-patch question); a fallback if refused | **user** | — |
| A5 | Signed release: `-Steps ...,sign,...`; then `wdsi` and the submission before announcing | coordinator, user submits | A4 |
| A6 | Reproducibility proof: two builds of one commit, `repro` step | coordinator | game slot |
| A7 | Inno Setup per-user installer (L6 shortcut question inside it) | launcher chat | user OK for the download; A4 |
| A8 | Check whether the CEF binaries are signed; the Smart App Control behaviour of Modern UI | CEF chat | — |

Sources:
- [Defender developer FAQ](https://learn.microsoft.com/defender-xdr/developer-faq)
- [WDSI file submission](https://www.microsoft.com/wdsi/filesubmission)
- [Submission guide](https://learn.microsoft.com/defender-xdr/submission-guide)
- [Ultimate ASI Loader](https://github.com/ThirteenAG/Ultimate-ASI-Loader)
- [Know your DLLs](https://cookieplmonster.github.io/2018/05/13/know-your-dlls/)
- [SKSE64 Avast IDP.Generic](https://forums.nexusmods.com/topic/11013953-idpgeneric-detected-by-avast-one-in-skse64_loaderexe)
- [SKSE loader IAT log, Step forum](https://forum.step-project.com/topic/13754-mo2-has-problems-with-malwarebytes-av-i-know-its-av-please-read-anyway/)
- [SKSE loader deleted](https://forums.nexusmods.com/topic/1181507-skse_loaderexe-disappeared/page/6)
- [ZombieBuddy](https://www.moddb.com/mods/zombiebuddy)
- [PZ startup parameters](https://pzwiki.net/wiki/Startup_Parameters)
- [MITRE CAR-2013-10-002](https://car.mitre.org/analytics/CAR-2013-10-002/)
- [DLL best practices](https://learn.microsoft.com/en-us/windows/win32/dlls/dynamic-link-library-best-practices)
- [Code signing options](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)
- [SignPath terms](https://signpath.org/terms)
