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

// Layout v1 (native\hook\launcher_status.h has the same):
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
    // the supported engine build: x64\stonehearthd.dll 1.1.0.949 (PE TimeDateStamp, SizeOfImage)
    public const uint EngineStamp = 0x5C33BC76, EngineImage = 0x3B31000;
    public bool StartSteam = true;
    public bool AutoClose = true;
    // timeouts (seconds); tests may shorten them
    public int HookStartTimeout = 15, MenuAfterUiTimeout = 60, SlowNotice = 600;

    void Say(StartOutcome o, string t, uint stage = 0) { Log.W("start: " + o + " " + t); On(new StartEvent { Outcome = o, Text = t, Stage = stage }); }

    bool EnsureSteam() {
        if (Steam.Running()) return true;
        if (!StartSteam) { Say(StartOutcome.Failed, "Steam is not running. Start Steam and log in, then press Play again."); return false; }
        if (Elevation.Elevated()) { Say(StartOutcome.Failed, Elevation.Text); return false; }   // Steam would run as administrator (M2)
        Say(StartOutcome.Running, "Starting Steam…");
        try { Steam.Start(); } catch (Exception e) { Say(StartOutcome.Failed, "Could not start Steam: " + e.Message); return false; }
        for (int i = 0; i < 180 && !Steam.Running(); i++) Thread.Sleep(500);
        if (!Steam.Running()) { Say(StartOutcome.Failed, "Steam did not finish starting within 90 s. Log in to Steam, then press Play again."); return false; }
        Thread.Sleep(2000);   // let Steam settle after login
        return true;
    }

    // what the old starter checked before anything started, now here (CLI start-check runs it alone): (0, null) = all
    // fine, else the starter's old exit code (3 the folder guard, 2 a file missing, 10 not a supported version) and why
    public (int Code, string Text) CheckStart() {
        string exe = Path.Combine(Game, "x64", Exe);
        // the folder guard (protected folders, network paths, a folder that cannot be resolved): as for every write
        if (Fs.Protected(Game) || Fs.Protected(exe))
            return (3, "GUARD: refusing to start a game in a protected folder, a network path or a path that cannot be resolved: " + Game);
        string eng = Path.Combine(Game, "x64", "stonehearthd.dll");
        foreach (var f in new[] { exe, eng })
            if (!File.Exists(f)) return (2, "A file is missing (" + f + "). Run Repair; if it keeps happening, your antivirus may be removing it.");
        string have;
        try { have = Hash.Sha256File(exe); } catch (Exception e) { return (2, "Could not read " + exe + " (" + e.Message + ")."); }
        if (!ExeHashes.Any(h => Hash.Eq(h.Trim(), have)))
            return (10, "The game files are not a supported version (x64\\" + Exe + " is not a known version, sha256 " + have + "). Run Repair, or Steam's Verify integrity.");
        uint stamp, image;
        if (!PeHeader(eng, out stamp, out image))
            return (10, "Could not read the engine build of " + eng + ". Run Repair, or Steam's Verify integrity.");
        if (stamp != EngineStamp || image != EngineImage)
            return (10, "The game files are not a supported version (stonehearthd.dll stamp " + stamp.ToString("X8") + ", image " + image.ToString("X") + "; supported: 1.1.0.949 x64). Run Repair, or Steam's Verify integrity.");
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
    // can be followed and its exit code read)
    public sealed class GameProcess : IDisposable {
        public readonly int Id; public IntPtr Handle { get; private set; }
        internal GameProcess(int id, IntPtr h) { Id = id; Handle = h; }
        public bool HasExited { get { return WaitForSingleObject(Handle, 0) == 0; } }
        public int ExitCode { get { uint c; return GetExitCodeProcess(Handle, out c) ? unchecked((int)c) : -1; } }
        public void Dispose() { if (Handle != IntPtr.Zero) { CloseHandle(Handle); Handle = IntPtr.Zero; } }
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
    // is not one of `hashes`; throws Win32Exception when Windows refuses the start.
    public static GameProcess StartVerified(string exe, IEnumerable<string> hashes, string args, string dir, IDictionary<string, string> env, out string why) {
        FileStream held;
        try { held = new FileStream(exe, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.SequentialScan); }
        catch (Exception e) { why = "Could not read x64\\" + Path.GetFileName(exe) + " (" + e.Message + "). Another program may be changing it (a Steam update?): try again in a minute, or run Repair."; return null; }
        using (held) {
            string have = Hash.Sha256Stream(held);
            if (!hashes.Any(h => Hash.Eq(h.Trim(), have))) {
                why = "The game files are not a supported version (x64\\" + Path.GetFileName(exe) + " changed after the start check, sha256 " + have + "). Run Repair, or Steam's Verify integrity.";
                return null;
            }
            why = null;
            return StartNoInherit(exe, args, dir, env);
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
            Say(StartOutcome.Running, "Starting the game… (TEST: SHEXP_TEST_NO_GAME=fail)");
            Say(StartOutcome.Exited, "TEST: the game closed during start-up (exit code 1).");
            return StartOutcome.Exited;
        }
        if (Environment.GetEnvironmentVariable("SHEXP_TEST_NO_GAME") == "1") {
            Say(StartOutcome.Running, "Starting the game… (TEST: SHEXP_TEST_NO_GAME, nothing is started)");
            Say(StartOutcome.Ready, "TEST: the game would start now (" + (ExpectHook ? "Expanded" : "vanilla") + ") with x64\\" + Exe + "." +
                (Env.ContainsKey("SHEXP_DISCORD_START") ? " SHEXP_DISCORD_START=" + Env["SHEXP_DISCORD_START"] : ""));
            return StartOutcome.Ready;
        }
#endif
        if (!EnsureSteam()) return StartOutcome.Failed;
        using (var ch = new StatusChannel()) {
            Say(StartOutcome.Running, "Starting the game…");
            // a plain CreateProcess (A2): the game root as working folder, as Steam starts it; nothing is injected and no
            // handle is inherited
            var set = new Dictionary<string, string>(Env) { ["SHEXP_STATUS"] = ch.Token };
            var env = EnvironmentWith(set, new[] { "SHEXP_FEATURES" });   // player start: the hook reads the files next to itself
            // as Steam sets them, so SteamAPI_Init works without Steam's Play button (kept when Steam started us)
            foreach (var k in new[] { "SteamAppId", "SteamGameId" })
                if (!env.ContainsKey(k) || string.IsNullOrEmpty(env[k])) env[k] = "253250";
            GameProcess game; string notStarted;
            // (hashed again from the held file: the bytes checked are the bytes started, S3)
            try { game = StartVerified(exe, ExeHashes, string.Join(" ", GameArgs.Select(Q)), Game, env, out notStarted); }
            catch (Exception e) { Say(StartOutcome.Failed, "Could not start x64\\" + Exe + " (" + e.Message + "). Windows Security or your antivirus may be blocking it: look in its protection history, or run Repair."); return StartOutcome.Failed; }
            if (game == null) { Say(StartOutcome.Failed, notStarted); return StartOutcome.Failed; }
            using (game) {
                Pid = game.Id;
                Log.W("start: x64\\" + Exe + " started (pid " + Pid + ", no handles inherited, hashed from the held file)" + (ExpectHook ? "; our Lua DLL loads the hook" : "; stock files, no hook"));
                if (!ExpectHook) { Say(StartOutcome.Ready, "The game is starting (unmodded)."); return StartOutcome.Ready; }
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
        Say(StartOutcome.Running, "Starting the game…");
        while (true) {
            int w = WaitHandle.WaitAny(new WaitHandle[] { ch.Changed, procWait }, 1000);
            uint st = ch.StageNow;
            if (st != last) {
                last = st;
                string ver = ch.HookVersion;
                switch (st) {
                    case Stage.HookLoaded: Say(StartOutcome.Running, "Stonehearth Expanded " + ver + " loaded", st); break;
                    case Stage.Refused:
                        Say(StartOutcome.Failed, "Stonehearth Expanded switched itself off: " + (ch.Message.Length > 0 ? ch.Message : "unsupported game build") +
                            ". The game keeps running without it.", st);
                        return StartOutcome.Failed;
                    case Stage.Installed:
                        Say(StartOutcome.Running, ch.Reason > 0 ? "Loading the game… (" + ch.Reason + " fixes were skipped; see the log)" : "Loading the game…", st); break;
                    case Stage.UiConnected: uiAt = DateTime.UtcNow; Say(StartOutcome.Running, "Loading mods…", st); break;
                    case Stage.MenuReady: case Stage.GameReady:
                        double s = ch.StageSeconds(st);
                        Say(StartOutcome.Ready, "Ready" + (s > 0 ? " (" + s.ToString("0") + " s)" : ""), st);
                        return StartOutcome.Ready;
                }
            }
            if (w == 1 || game.HasExited) {
                int ec = 0; try { ec = game.ExitCode; } catch { }
                Say(StartOutcome.Exited, "The game closed during start-up (exit code " + ec + (unchecked((uint)ec) >= 0xC0000000u ? ", 0x" + unchecked((uint)ec).ToString("X8") : "") + ").");
                return StartOutcome.Exited;
            }
            double el = (DateTime.UtcNow - started).TotalSeconds;
            if (last == Stage.None && el > HookStartTimeout) {
                // (our Lua DLL loads the hook: Smart App Control or an antivirus blocking stonehearth_expanded.dll, or the stock Lua
                // DLL back after Steam's Verify, leave the game without it)
                Say(StartOutcome.Failed, "Stonehearth Expanded did not start inside the game. The game keeps running without it. Smart App Control or your antivirus may be blocking stonehearth_expanded.dll, or Steam's Verify put the stock files back (Settings → Repair). A bug report would help.");
                return StartOutcome.Failed;
            }
            if (uiAt.HasValue && (DateTime.UtcNow - uiAt.Value).TotalSeconds > MenuAfterUiTimeout) {
                Log.W("start: the interface is up but the title screen never sent 'ready' (a mod may replace it); closing anyway");
                Say(StartOutcome.Ready, "Ready (the interface is up)", Stage.UiConnected);
                return StartOutcome.Ready;
            }
            if (!slowSaid && el > SlowNotice) {
                slowSaid = true;
                Say(StartOutcome.Slow, "Still loading, or the menu signal did not arrive. The launcher can be closed; the game keeps running.");
            }
        }
    }
}

}
