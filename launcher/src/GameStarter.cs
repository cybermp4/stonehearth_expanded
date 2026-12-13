// GameStarter.cs - start the game and follow it to the title menu (docs\launcher_design.md section 5). Since beta 3 (A2,
// docs\distribution_architecture.md section 4.2) the launcher starts x64\<exe> itself with a plain CreateProcess and
// injects nothing: our x64\lua-5.1.5.dll loads the hook inside the game (A1). The checks the old starter made (the exe's
// SHA-256, the engine build, the folder guard) are made here first. The hook writes its progress into a 4 KB
// shared-memory block named by a random token that we pass in the environment (SHEXP_STATUS) and signals an event after
// each change. We wait on {that event, the game process}; the game is never killed.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.MemoryMappedFiles;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

namespace ShExp {

// Layout v1 (hook\src\launcher_status.h has the same):
//   0 u32 magic 'SHEX' (0x58454853)   4 u32 layout (1)   8 u32 stage   12 u32 reason   16 u64 qpc frequency
//  24 u64 qpc per stage [8]          88 char hook version [16]          104 wchar message [200]          (504 bytes)
public static class Stage {
    public const uint None = 0, HookLoaded = 1, Refused = 2, Installed = 3, UiConnected = 4, MenuReady = 5, GameReady = 6;
    public static string Text(uint s) {
        switch (s) {
            case HookLoaded: return "Stonehearth Expanded loaded";
            case Refused: return "Stonehearth Expanded is switched off for this start";
            case Installed: return "Loading the game…";
            case UiConnected: return "Loading mods…";
            case MenuReady: case GameReady: return "Ready";
            default: return "Starting the game…";
        }
    }
}

public sealed class StatusChannel : IDisposable {
    public const uint Magic = 0x58454853, Layout = 1;
    public readonly string Token;
    readonly MemoryMappedFile _mm;
    readonly MemoryMappedViewAccessor _acc;
    public readonly EventWaitHandle Changed;

    public StatusChannel() {
        var b = new byte[16]; using (var r = RandomNumberGenerator.Create()) r.GetBytes(b);
        Token = Hash.Hex(b);
        _mm = MemoryMappedFile.CreateNew(@"Local\StonehearthExpanded." + Token + ".status", 4096);
        _acc = _mm.CreateViewAccessor(0, 4096);
        _acc.Write(0, Magic); _acc.Write(4, Layout);
        Changed = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\StonehearthExpanded." + Token + ".changed");
    }
    public uint StageNow { get { return _acc.ReadUInt32(8); } }
    public uint Reason { get { return _acc.ReadUInt32(12); } }
    public double StageSeconds(uint stage, uint from = Stage.HookLoaded) {
        ulong f = _acc.ReadUInt64(16), a = _acc.ReadUInt64(24 + 8 * from), b = _acc.ReadUInt64(24 + 8 * stage);
        return f == 0 || a == 0 || b == 0 ? -1 : (double)(b - a) / f;
    }
    public string HookVersion {
        get { var b = new byte[16]; _acc.ReadArray(88, b, 0, 16); int n = Array.IndexOf(b, (byte)0); return Encoding.ASCII.GetString(b, 0, n < 0 ? 16 : n); }
    }
    public string Message {
        get { var c = new char[200]; _acc.ReadArray(104, c, 0, 200); int n = Array.IndexOf(c, '\0'); return new string(c, 0, n < 0 ? 200 : n); }
    }
    public void Dispose() { _acc.Dispose(); _mm.Dispose(); Changed.Dispose(); }
}

// Guard: the game folder is refused (protected, network, unresolvable) - CLI exit 3
public enum StartOutcome { Running, Ready, Failed, Exited, Slow, Guard }

public class StartEvent {
    public StartOutcome Outcome; public string Text; public uint Stage;
    public bool GameStarting;   // "Starting the game…": the game process is being started (the window steps aside; never read from Text, which is translated)
    public override string ToString() { return Outcome + ": " + Text; }
}

public class GameStarter {
    public Action<StartEvent> On = _ => { };
    public int Pid;
    public string Game;
    public string Exe = "Stonehearth.exe";   // the exe in <game>\x64 to start (PLAY: the lower-memory copy, Product.ExeCopyName)
    public List<string> ExeHashes = new List<string>();   // the exe must have one of these SHA-256s
    public List<string> GameArgs = new List<string>();
    public Dictionary<string, string> Env = new Dictionary<string, string>();   // extra environment for the game
    // the hook comes with this start (Expanded files: our Lua DLL loads it) and is followed to the menu; false = the
    // stock files (Play without Expanded, Smart App Control enforcing): started and left alone
    public bool ExpectHook = true;
    // Play without Expanded (issue 9): an exe Windows is set to run as administrator is started through Windows' prompt,
    // as Steam's Play would (only without the hook; PLAY says where the setting is instead)
    public bool ElevateIfAsked;
    public static string ElevatedStartedText(string exe) {
        return L.F("start.elevated_started", "The game is starting (unmodded) as administrator: Windows asked because this program is set to \"Run this program as an administrator\" (its Properties → Compatibility): {0}", exe);
    }
    // the supported engine build: x64\stonehearthd.dll 1.1.0.949 (PE TimeDateStamp, SizeOfImage)
    public const uint EngineStamp = 0x5C33BC76, EngineImage = 0x3B31000;
    public bool StartSteam = true;
    public bool AutoClose = true;
    // timeouts (seconds); tests may shorten them
    public int HookStartTimeout = 15, MenuAfterUiTimeout = 60, SlowNotice = 600;

    void Say(StartOutcome o, string t, uint stage = 0, bool starting = false) { Log.W("start: " + o + " " + t); On(new StartEvent { Outcome = o, Text = t, Stage = stage, GameStarting = starting }); }
    static string StartingText { get { return L.T("start.starting", "Starting the game…"); } }

    bool EnsureSteam() {
        if (Steam.Running()) return true;
        // Wine / Proton (Platform.cs): the Linux Steam client runs outside Wine, so its process cannot be seen from here and
        // starting it from inside Wine cannot be followed: the game starts and Steam's own API decides (as Steam's Play)
        if (Platform.IsWine) { Log.W("start: Wine / Proton: Steam's process is outside Wine, not checked or started"); return true; }
        if (!StartSteam) { Say(StartOutcome.Failed, L.T("start.steam_not_running", "Steam is not running. Start Steam and log in, then press Play again.")); return false; }
        if (Elevation.Elevated()) { Say(StartOutcome.Failed, Elevation.Text); return false; }   // Steam would run as administrator (M2)
        Say(StartOutcome.Running, L.T("start.starting_steam", "Starting Steam…"));
        try { Steam.Start(); } catch (Exception e) { Say(StartOutcome.Failed, L.F("start.steam_start_failed", "Could not start Steam: {0}", e.Message)); return false; }
        for (int i = 0; i < 180 && !Steam.Running(); i++) Thread.Sleep(500);
        if (!Steam.Running()) { Say(StartOutcome.Failed, L.T("start.steam_slow", "Steam did not finish starting within 90 s. Log in to Steam, then press Play again.")); return false; }
        Thread.Sleep(2000);   // let Steam settle after login
        return true;
    }

    // what the old starter checked before anything started, now here (CLI start-check runs it alone): (0, null) = all
    // fine, else the starter's old exit code (3 the folder guard, 2 a file missing, 10 not a supported version) and why
    public (int Code, string Text) CheckStart() {
        string exe = Path.Combine(Game, "x64", Exe);
        // the folder guard (protected folders, network paths, a folder that cannot be resolved): as for every write
        if (Fs.Protected(Game) || Fs.Protected(exe))
            return (3, L.F("start.guard", "GUARD: refusing to start a game in a protected folder, a network path or a path that cannot be resolved: {0}", Game));
        string eng = Path.Combine(Game, "x64", "stonehearthd.dll");
        foreach (var f in new[] { exe, eng })
            if (!File.Exists(f)) return (2, L.F("start.file_missing", "A file is missing ({0}). Run Repair; if it keeps happening, your antivirus may be removing it.", f));
        string have;
        try { have = Hash.Sha256File(exe); } catch (Exception e) { return (2, L.F("start.cannot_read", "Could not read {0} ({1}).", exe, e.Message)); }
        if (!ExeHashes.Any(h => Hash.Eq(h.Trim(), have)))
            return (10, L.F("start.exe_unknown", "The game files are not a supported version (x64\\{0} is not a known version, sha256 {1}). Run Repair, or Steam's Verify integrity.", Exe, have));
        uint stamp, image;
        if (!PeHeader(eng, out stamp, out image))
            return (10, L.F("start.engine_unreadable", "Could not read the engine build of {0}. Run Repair, or Steam's Verify integrity.", eng));
        if (stamp != EngineStamp || image != EngineImage)
            return (10, L.F("start.engine_unknown", "The game files are not a supported version (stonehearthd.dll stamp {0}, image {1}; supported: 1.1.0.949 x64). Run Repair, or Steam's Verify integrity.", stamp.ToString("X8"), image.ToString("X")));
        return (0, null);
    }
    // a PE file's TimeDateStamp and SizeOfImage (the same offsets in PE32 and PE32+)
    public static bool PeHeader(string path, out uint stamp, out uint image) {
        stamp = image = 0;
        try {
            var b = new byte[4096]; int n;
            using (var s = File.OpenRead(path)) n = s.Read(b, 0, b.Length);
            if (n < 0x40 || b[0] != 'M' || b[1] != 'Z') return false;
            int pe = BitConverter.ToInt32(b, 0x3C);
            if (pe < 0 || pe + 24 + 60 > n || BitConverter.ToUInt32(b, pe) != 0x4550) return false;
            stamp = BitConverter.ToUInt32(b, pe + 8);
            image = BitConverter.ToUInt32(b, pe + 24 + 56);
            return true;
        } catch { return false; }
    }

    // ---- the game process: CreateProcessW with handle inheritance OFF (bInheritHandles FALSE), as the old starter did.
    // .NET's Process.Start always passes TRUE, so the game got every inheritable handle of the launcher: with the launcher's
    // output in a pipe (a script reading `--cli play`, a support tool) it held that pipe open and the reader waited for the
    // game to exit (A3 run, 2026-11-26). The game gets no handle of ours at all, players' starts included (coordinator).
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct StartupInfo {
        public int cb; public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)] struct ProcessInformation { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessW(string app, StringBuilder cmdLine, IntPtr procAttr, IntPtr threadAttr, bool inheritHandles, uint flags, string env, string dir, ref StartupInfo si, out ProcessInformation pi);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetExitCodeProcess(IntPtr h, out uint code);
    const uint CreateUnicodeEnvironment = 0x400;

    // the started game: its process handle from CreateProcess (held from the start, so even a game that ends at once
    // can be followed and its exit code read); Elevated: started through Windows' administrator prompt (StartShell)
    public sealed class GameProcess : IDisposable {
        public readonly int Id; public IntPtr Handle { get; private set; }
        public readonly bool Elevated;
        Process _shell;   // StartShell's start: .NET's Process holds (and closes) the handle
        internal GameProcess(int id, IntPtr h, bool elevated = false) { Id = id; Handle = h; Elevated = elevated; }
        // (an elevated process's handle from Windows may carry few rights: the game is started either way, so a pid or
        // handle that cannot be read is left at 0 and never turns the start into an error)
        internal GameProcess(Process p) {
            _shell = p; Elevated = true;
            try { Id = p.Id; } catch { }
            try { Handle = p.Handle; } catch { }
        }
        public bool HasExited { get { return WaitForSingleObject(Handle, 0) == 0; } }
        public int ExitCode { get { uint c; return GetExitCodeProcess(Handle, out c) ? unchecked((int)c) : -1; } }
        public void Dispose() {
            if (_shell != null) { _shell.Dispose(); _shell = null; Handle = IntPtr.Zero; }
            else if (Handle != IntPtr.Zero) { CloseHandle(Handle); Handle = IntPtr.Zero; }
        }
    }

    // ---- "Run this program as an administrator" (GitHub issue 9, docs\issue9_launch_and_report_size.md): Windows'
    // compatibility setting on an exe (its Properties -> Compatibility; stored as "RUNASADMIN" under AppCompatFlags\Layers,
    // per user or for all users) makes CreateProcess refuse with ERROR_ELEVATION_REQUIRED (740). Only ShellExecute asks:
    // Windows shows its administrator prompt and starts the exe elevated. Steam's own Play starts a game that way, so the
    // prompt comes there too. Play without Expanded does the same (StartShell); PLAY never starts the game as
    // administrator and says where the setting is. The launcher never changes that setting: it is the player's.
    public const int ErrorElevationRequired = 740, ErrorCancelled = 1223;
    public static int Win32Code(Exception e) { var w = e as System.ComponentModel.Win32Exception; return w != null ? w.NativeErrorCode : 0; }
    // Windows' compatibility layers for this exe, for the log (read only): "this user '~ RUNASADMIN'", "all users '...'"
    public static string CompatLayers(string exe) {
        var r = new List<string>();
        foreach (var hive in new[] { Microsoft.Win32.RegistryHive.CurrentUser, Microsoft.Win32.RegistryHive.LocalMachine })
            try {
                using (var b = Microsoft.Win32.RegistryKey.OpenBaseKey(hive, Microsoft.Win32.RegistryView.Registry64))
                using (var k = b.OpenSubKey(@"Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers")) {
                    var v = k?.GetValue(exe) as string;
                    if (v != null) r.Add((hive == Microsoft.Win32.RegistryHive.CurrentUser ? "this user" : "all users") + " '" + v.Trim() + "'");
                }
            } catch { }
        return r.Count > 0 ? string.Join(", ", r) : "none found";
    }
    // a start Windows refused, in plain words (and the reason in the log); exe = the full path, shown = x64\<name>
    public static string StartError(Exception e, string exe, string shown) {
        int c = Win32Code(e);
        if (c == ErrorElevationRequired) {
            Log.W("start: Windows wants " + exe + " to run as administrator (compatibility setting: " + CompatLayers(exe) + "); not started as administrator");
            return L.F("start.runas_admin", "Windows is set to run this program as administrator: {0}\nStonehearth Expanded does not start the game as administrator. Right-click that file, Properties → Compatibility: untick \"Run this program as an administrator\" (also under \"Change settings for all users\"), then press PLAY again.", exe);
        }
        if (c == ErrorCancelled) {
            Log.W("start: Windows' administrator prompt for " + exe + " was answered No (compatibility setting: " + CompatLayers(exe) + ")");
            return L.F("start.uac_cancelled", "The game did not start: Windows' administrator prompt was answered No. This program is set to run as administrator: {0}\nTo stop the prompt, right-click that file, Properties → Compatibility, and untick \"Run this program as an administrator\".", exe);
        }
        return L.F("start.blocked", "Could not start x64\\{0} ({1}). Windows Security or your antivirus may be blocking it: look in its protection history, or run Repair.", shown, e.Message);
    }
    // the start through ShellExecute, the way Steam's Play and Explorer start a program: for an exe set to run as
    // administrator Windows shows its prompt and starts it elevated. Nothing of ours goes with it: an elevated program
    // gets its environment from Windows, not ours (steam_appid.txt in the game folder names the game for Steam), and no
    // handle. The working folder is passed. Throws Win32Exception (1223: the prompt was answered No).
    public static GameProcess StartShell(string exe, string args, string dir) {
#if !SHEXP_RELEASE
        // dev builds: with SHEXP_TEST_NO_GAME nothing is started; SHEXP_TEST_SHELL_RESULT = a Windows error code stands in
        // for the answer (1223: the prompt answered No), else a started game (pid 0)
        if (TestNoGame()) {
            Log.W("start: TEST: Windows would be asked to start " + exe + " (ShellExecute: its administrator prompt); nothing is started (SHEXP_TEST_NO_GAME)");
            int code; if (int.TryParse(Environment.GetEnvironmentVariable("SHEXP_TEST_SHELL_RESULT"), out code) && code != 0) throw new System.ComponentModel.Win32Exception(code);
            return new GameProcess(0, IntPtr.Zero, true);
        }
#endif
        var p = Process.Start(new ProcessStartInfo(exe, args ?? "") { UseShellExecute = true, WorkingDirectory = dir, ErrorDialog = false });
        if (p == null) throw new InvalidOperationException("Windows started no program for " + exe);
        return new GameProcess(p);
    }
#if !SHEXP_RELEASE
    // dev builds: SHEXP_TEST_NO_GAME set = no game is ever started (Run stops before the start; with SHEXP_TEST_START_ERROR
    // it goes on to the start's error handling, where CreateProcess and ShellExecute are stand-ins)
    static bool TestNoGame() { return Environment.GetEnvironmentVariable("SHEXP_TEST_NO_GAME") != null; }
#endif
    // 1.1 log limits (user 2026-12-08: the game's log for the last 2 launches): the game empties stonehearth.log when it
    // starts, before the hook loads, so the launcher keeps the previous one as stonehearth_prev.log just before it starts
    // the game (PLAY and Play without Expanded; a start without the launcher keeps only the game's own). An empty log (a
    // start that wrote nothing) does not replace the kept one; a held log (the game still running) stays where it is.
    // Never stops a start. The bug report sends it; Uninstall removes it (unless the logs are kept).
    public const string PrevLogName = "stonehearth_prev.log";
    public static void KeepPreviousLog(string game) {
        try {
            string log = Path.Combine(game, "stonehearth.log"), prev = Path.Combine(game, PrevLogName);
            var fi = new FileInfo(log);
            if (!fi.Exists || fi.Length == 0 || Fs.IsLink(log)) return;
            if (Fs.MoveOnce(log, prev)) Log.W("start: kept the previous game log as " + PrevLogName + " (" + (fi.Length + 1023) / 1024 + " KB)");
            else Log.W("start: the previous game log stays as it is (rename refused: " + Marshal.GetLastWin32Error() + ")");
        } catch (Exception e) { Log.W("start: the previous game log stays as it is (" + e.Message + ")"); }
    }
    // the launcher's environment with the changes; names compared without case, as Windows does
    public static Dictionary<string, string> EnvironmentWith(IDictionary<string, string> set, IEnumerable<string> remove = null) {
        var env = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (System.Collections.DictionaryEntry kv in Environment.GetEnvironmentVariables()) env[(string)kv.Key] = (string)kv.Value;
        if (remove != null) foreach (var k in remove) env.Remove(k);
        foreach (var kv in set) env[kv.Key] = kv.Value;
        return env;
    }
    // starts exe with these arguments (already quoted), working folder and full environment; no handle is inherited.
    // Throws Win32Exception when Windows refuses (a missing or blocked file).
    public static GameProcess StartNoInherit(string exe, string args, string dir, IDictionary<string, string> env) {
#if !SHEXP_RELEASE
        // dev builds (tests): SHEXP_TEST_START_ERROR = the Windows error CreateProcess stands in for (740: the exe is set to
        // run as administrator); with SHEXP_TEST_NO_GAME and no such error nothing is started either
        if (TestNoGame()) {
            int code; if (int.TryParse(Environment.GetEnvironmentVariable("SHEXP_TEST_START_ERROR"), out code) && code != 0) throw new System.ComponentModel.Win32Exception(code);
            throw new InvalidOperationException("TEST: SHEXP_TEST_NO_GAME is set: nothing is started");
        }
#endif
        var block = new StringBuilder();
        foreach (var k in env.Keys.OrderBy(x => x, StringComparer.OrdinalIgnoreCase)) block.Append(k).Append('=').Append(env[k]).Append('\0');
        block.Append('\0');
        var cmd = new StringBuilder(Q(exe) + (string.IsNullOrEmpty(args) ? "" : " " + args));
        // STARTF_USESTDHANDLES with no handles: not even our standard handles reach it (Windows passes them on to a console
        // child despite bInheritHandles FALSE; the probe with ping showed it). The game is a window program and has none
        // when Steam starts it either.
        var si = new StartupInfo { cb = Marshal.SizeOf(typeof(StartupInfo)), dwFlags = 0x100 };
        ProcessInformation pi;
        if (!CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, CreateUnicodeEnvironment, block.ToString(), dir, ref si, out pi))
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        CloseHandle(pi.hThread);
        return new GameProcess(pi.dwProcessId, pi.hProcess);
    }
    // the exe hashed from a stream held open with FileShare.Read until CreateProcess returns (beta 3 security re-check S3):
    // nothing can write, rename, replace or delete it in between, so the bytes checked are the bytes Windows starts.
    // CheckStart's hash comes before EnsureSteam, which may wait for Steam's start-up; the old starter hashed right before
    // CreateProcess. Windows opens the image for reading and execution, which that share mode allows (probe 2026-11-26).
    // Returns null and why when the file cannot be opened that way (another program has it open for writing) or its hash
    // is not one of `hashes`; throws Win32Exception when Windows refuses the start. elevate: an exe Windows wants to run as
    // administrator (740) is started through Windows' prompt (StartShell; Play without Expanded only), the file still held.
    public static GameProcess StartVerified(string exe, IEnumerable<string> hashes, string args, string dir, IDictionary<string, string> env, out string why, bool elevate = false) {
        FileStream held;
        try { held = new FileStream(exe, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.SequentialScan); }
        catch (Exception e) { why = L.F("start.exe_held", "Could not read x64\\{0} ({1}). Another program may be changing it (a Steam update?): try again in a minute, or run Repair.", Path.GetFileName(exe), e.Message); return null; }
        using (held) {
            string have = Hash.Sha256Stream(held);
            if (!hashes.Any(h => Hash.Eq(h.Trim(), have))) {
                why = L.F("start.exe_changed", "The game files are not a supported version (x64\\{0} changed after the start check, sha256 {1}). Run Repair, or Steam's Verify integrity.", Path.GetFileName(exe), have);
                return null;
            }
            why = null;
            try { return StartNoInherit(exe, args, dir, env); }
            catch (Exception e) when (elevate && Win32Code(e) == ErrorElevationRequired) {
                // (Windows' elevated start opens the image for reading and execution too, which the held share mode allows)
                Log.W("start: " + exe + " is set to run as administrator (compatibility setting: " + CompatLayers(exe) + "): asking Windows to start it (its administrator prompt, as Steam's Play does)");
                return StartShell(exe, args, dir);
            }
        }
    }

    // returns the final outcome; blocks (run it on a worker thread from the UI)
    public StartOutcome Run() {
        string exe = Path.Combine(Game, "x64", Exe);
        var (code, why) = CheckStart();
        if (code != 0) { var refused = code == 3 ? StartOutcome.Guard : StartOutcome.Failed; Say(refused, why); return refused; }
#if !SHEXP_RELEASE
        // dev builds only: SHEXP_TEST_NO_GAME=1 stops here, after every check of the start path, before Steam or the game
        // (gui_test.ps1 presses the real PLAY / Play without Expanded buttons on a scratch folder); reported as Ready, so the
        // window behaves as after a real start (auto-close)
        // SHEXP_TEST_NO_GAME=fail: the same, but the start fails (as "the game closed during start-up"): gui_test.ps1 checks
        // that PLAY and Play without Expanded work again afterwards (pre-beta review item 3)
        if (Environment.GetEnvironmentVariable("SHEXP_TEST_NO_GAME") == "fail") {
            Say(StartOutcome.Running, "Starting the game… (TEST: SHEXP_TEST_NO_GAME=fail)", 0, true);
            Say(StartOutcome.Exited, "TEST: the game closed during start-up (exit code 1).");
            return StartOutcome.Exited;
        }
        // SHEXP_TEST_NO_GAME=1 with SHEXP_TEST_START_ERROR (issue 9): on to the start, where CreateProcess fails with that
        // error and ShellExecute is a stand-in (StartNoInherit, StartShell): nothing is started, Steam is not checked
        bool testStartError = Environment.GetEnvironmentVariable("SHEXP_TEST_START_ERROR") != null;
        if (Environment.GetEnvironmentVariable("SHEXP_TEST_NO_GAME") == "1" && !testStartError) {
            Say(StartOutcome.Running, "Starting the game… (TEST: SHEXP_TEST_NO_GAME, nothing is started)", 0, true);
            Say(StartOutcome.Ready, "TEST: the game would start now (" + (ExpectHook ? "Expanded" : "vanilla") + ") with x64\\" + Exe + "." +
                (Env.ContainsKey("SHEXP_DISCORD_START") ? " SHEXP_DISCORD_START=" + Env["SHEXP_DISCORD_START"] : ""));
            return StartOutcome.Ready;
        }
        if (!TestNoGame())
#endif
        if (!EnsureSteam()) return StartOutcome.Failed;
        using (var ch = new StatusChannel()) {
            Say(StartOutcome.Running, StartingText, 0, true);
            // a plain CreateProcess (A2): the game root as working folder, as Steam starts it; nothing is injected and no
            // handle is inherited
            var set = new Dictionary<string, string>(Env) { ["SHEXP_STATUS"] = ch.Token };
            var env = EnvironmentWith(set, new[] { "SHEXP_FEATURES" });   // player start: the hook reads the files next to itself
            // as Steam sets them, so SteamAPI_Init works without Steam's Play button (kept when Steam started us)
            foreach (var k in new[] { "SteamAppId", "SteamGameId" })
                if (!env.ContainsKey(k) || string.IsNullOrEmpty(env[k])) env[k] = "253250";
            KeepPreviousLog(Game);   // stonehearth.log -> stonehearth_prev.log (1.1 log limits)
            GameProcess game; string notStarted;
            // (hashed again from the held file: the bytes checked are the bytes started, S3)
            // (an exe set to run as administrator: through Windows' prompt for the stock game alone, never with the hook)
            try { game = StartVerified(exe, ExeHashes, string.Join(" ", GameArgs.Select(Q)), Game, env, out notStarted, ElevateIfAsked && !ExpectHook); }
            catch (Exception e) { Say(StartOutcome.Failed, StartError(e, exe, Exe)); return StartOutcome.Failed; }
            if (game == null) { Say(StartOutcome.Failed, notStarted); return StartOutcome.Failed; }
            using (game) {
                Pid = game.Id;
                if (game.Elevated)
                    Log.W("start: x64\\" + Exe + " started through Windows' administrator prompt (pid " + Pid + ", hashed from the held file; its environment comes from Windows, " +
                          "not ours: steam_appid.txt names the game for Steam" + (Env.Count > 0 ? "; not passed: " + string.Join(", ", Env.Keys) : "") + "); stock files, no hook");
                else Log.W("start: x64\\" + Exe + " started (pid " + Pid + ", no handles inherited, hashed from the held file)" + (ExpectHook ? "; our Lua DLL loads the hook" : "; stock files, no hook"));
                if (!ExpectHook) {
                    Say(StartOutcome.Ready, game.Elevated ? ElevatedStartedText(exe) : L.T("start.unmodded", "The game is starting (unmodded)."));
                    return StartOutcome.Ready;
                }
                return Follow(ch, game);
            }
        }
    }

    // CommandLineToArgvW quoting
    public static string Q(string s) {
        if (s.Length > 0 && s.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return s;
        var r = new StringBuilder("\""); int bs = 0;
        foreach (char c in s) {
            if (c == '\\') { bs++; continue; }
            if (c == '"') { r.Append('\\', bs * 2 + 1).Append('"'); bs = 0; continue; }
            r.Append('\\', bs).Append(c); bs = 0;
        }
        return r.Append('\\', bs * 2).Append('"').ToString();
    }

    StartOutcome Follow(StatusChannel ch, GameProcess game) {
        var started = DateTime.UtcNow; DateTime? uiAt = null; uint last = 0; bool slowSaid = false;
        var procWait = new ManualResetEvent(false) { SafeWaitHandle = new Microsoft.Win32.SafeHandles.SafeWaitHandle(game.Handle, false) };
        Say(StartOutcome.Running, StartingText, 0, true);
        while (true) {
            int w = WaitHandle.WaitAny(new WaitHandle[] { ch.Changed, procWait }, 1000);
            uint st = ch.StageNow;
            if (st != last) {
                last = st;
                string ver = ch.HookVersion;
                switch (st) {
                    case Stage.HookLoaded: Say(StartOutcome.Running, L.F("start.hook_loaded", "Stonehearth Expanded {0} loaded", ver), st); break;
                    case Stage.Refused:
                        Say(StartOutcome.Failed, L.F("start.hook_refused", "Stonehearth Expanded switched itself off: {0}. The game keeps running without it.",
                            ch.Message.Length > 0 ? ch.Message : L.T("start.unsupported_build", "unsupported game build")), st);
                        return StartOutcome.Failed;
                    case Stage.Installed:
                        Say(StartOutcome.Running, ch.Reason > 0 ? L.F("start.loading_skipped", "Loading the game… ({0} fixes were skipped; see the log)", ch.Reason) : L.T("start.loading", "Loading the game…"), st); break;
                    case Stage.UiConnected: uiAt = DateTime.UtcNow; Say(StartOutcome.Running, L.T("start.loading_mods", "Loading mods…"), st); break;
                    case Stage.MenuReady: case Stage.GameReady:
                        double s = ch.StageSeconds(st);
                        Say(StartOutcome.Ready, s > 0 ? L.F("start.ready_after", "Ready ({0} s)", s.ToString("0")) : L.T("start.ready", "Ready"), st);
                        return StartOutcome.Ready;
                }
            }
            if (w == 1 || game.HasExited) {
                int ec = 0; try { ec = game.ExitCode; } catch { }
                Say(StartOutcome.Exited, L.F("start.game_closed", "The game closed during start-up (exit code {0}).", ec + (unchecked((uint)ec) >= 0xC0000000u ? ", 0x" + unchecked((uint)ec).ToString("X8") : "")));
                return StartOutcome.Exited;
            }
            double el = (DateTime.UtcNow - started).TotalSeconds;
            if (last == Stage.None && el > HookStartTimeout) {
                // (our Lua DLL loads the hook: Smart App Control or an antivirus blocking stonehearth_expanded.dll, or the stock Lua
                // DLL back after Steam's Verify, leave the game without it)
                Say(StartOutcome.Failed, L.T("start.hook_missing", "Stonehearth Expanded did not start inside the game, so the game runs without it. Smart App Control or your antivirus may be blocking stonehearth_expanded.dll, or Steam put the stock files back (use Settings → Repair). A bug report would help."));
                return StartOutcome.Failed;
            }
            if (uiAt.HasValue && (DateTime.UtcNow - uiAt.Value).TotalSeconds > MenuAfterUiTimeout) {
                Log.W("start: the interface is up but the title screen never sent 'ready' (a mod may replace it); closing anyway");
                Say(StartOutcome.Ready, L.T("start.ready_ui", "Ready (the interface is up)"), Stage.UiConnected);
                return StartOutcome.Ready;
            }
            if (!slowSaid && el > SlowNotice) {
                slowSaid = true;
                Say(StartOutcome.Slow, L.T("start.slow", "Still loading. You can close the launcher. The game keeps running."));
            }
        }
    }
}

}
