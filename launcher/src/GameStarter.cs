// GameStarter.cs - start the game through shexp_start.exe and follow it to the title menu (docs\launcher_design.md
// section 5). The hook writes its progress into a 4 KB shared-memory block named by a random token that we pass in the
// environment (SHEXP_STATUS) and signals an event after each change. We wait on {that event, the game process}; the
// game is never killed.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.MemoryMappedFiles;
using System.Linq;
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

// Guard: the starter refused the folder (its exit 3: protected, network, unresolvable) - passed on unchanged (CLI exit 3)
public enum StartOutcome { Running, Ready, Failed, Exited, Slow, Guard }

public class StartEvent {
    public StartOutcome Outcome; public string Text; public uint Stage;
    public override string ToString() { return Outcome + ": " + Text; }
}

public class GameStarter {
    public Action<StartEvent> On = _ => { };
    public int Pid;
    public string Game, StarterExe;
    public string Exe = "Stonehearth.exe";   // the exe in <game>\x64 to start (PLAY: the lower-memory copy, Product.ExeCopyName)
    public List<string> ExeHashes = new List<string>();
    public List<string> GameArgs = new List<string>();
    public Dictionary<string, string> Env = new Dictionary<string, string>();   // extra environment for the game
    public bool Inject = true;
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

    // returns the final outcome; blocks (run it on a worker thread from the UI)
    public StartOutcome Run() {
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
            Say(StartOutcome.Ready, "TEST: the game would start now (" + (Inject ? "Expanded" : "vanilla") + ") with x64\\" + Exe + "." +
                (Env.ContainsKey("SHEXP_DISCORD_START") ? " SHEXP_DISCORD_START=" + Env["SHEXP_DISCORD_START"] : ""));
            return StartOutcome.Ready;
        }
#endif
        if (!EnsureSteam()) return StartOutcome.Failed;
        using (var ch = new StatusChannel()) {
            Say(StartOutcome.Running, "Starting the game…");
            var psi = new ProcessStartInfo(StarterExe) {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,   // the starter writes UTF-8 (paths with any letters)
                Arguments = Args(), WorkingDirectory = Game
            };
            psi.EnvironmentVariables["SHEXP_STATUS"] = ch.Token;
            psi.EnvironmentVariables.Remove("SHPERF_FEATURES");   // player start: the hook reads the files next to itself
            foreach (var kv in Env) psi.EnvironmentVariables[kv.Key] = kv.Value;
            Process starter;
            try { starter = Process.Start(psi); }
            // Repair can only copy it back from the downloaded folder (review item 4), so the text says where to press it
            catch (Exception e) { Say(StartOutcome.Failed, "Could not run " + StarterExe + " (" + e.Message + "). Windows Security or your antivirus may have removed it: restore it from its protection history, or start the downloaded StonehearthExpanded.exe and press Settings → Repair there."); return StartOutcome.Failed; }
            var err = new StringBuilder();
            starter.ErrorDataReceived += (s, e) => { if (e.Data != null) lock (err) err.AppendLine(e.Data); };
            starter.BeginErrorReadLine();
            string line; Process game = null; long injectMs = -1;
            while ((line = starter.StandardOutput.ReadLine()) != null) {
                Log.W("starter: " + line);
                if (line.StartsWith("pid ")) { Pid = int.Parse(line.Substring(4)); try { game = Process.GetProcessById(Pid); } catch { } }
                else if (line.StartsWith("injected ")) injectMs = long.Parse(line.Substring(9));
            }
            starter.WaitForExit();
            int code = starter.ExitCode; string errText; lock (err) errText = err.ToString().Trim();
            if (code == 3) {
                Say(StartOutcome.Guard, "GUARD: the starter refused this game folder (" + errText.Replace("\r", " ").Replace("\n", " ") + ")");
                return StartOutcome.Guard;
            }
            if (code != 0) {
                Say(StartOutcome.Failed, StarterError(code, errText));
                return StartOutcome.Failed;
            }
            if (!Inject) { Say(StartOutcome.Ready, "The game is starting (unmodded)."); return StartOutcome.Ready; }
            if (game == null) { Say(StartOutcome.Failed, "The game process could not be followed."); return StartOutcome.Failed; }
            Log.W("hook injected " + injectMs + " ms after the start");
            return Follow(ch, game);
        }
    }

    string Args() {
        var a = new StringBuilder();
        a.Append("--game ").Append(Q(Game)).Append(" --exe-sha256 ").Append(string.Join(",", ExeHashes));
        if (!string.Equals(Exe, "Stonehearth.exe", StringComparison.OrdinalIgnoreCase)) a.Append(" --exe ").Append(Q(Exe));
        if (!Inject) a.Append(" --no-inject");
        if (GameArgs.Count > 0) { a.Append(" --"); foreach (var g in GameArgs) a.Append(' ').Append(Q(g)); }
        return a.ToString();
    }
    // CommandLineToArgvW quoting (same as the starter's quote_arg)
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

    static string StarterError(int code, string err) {
        string detail = err.Length > 0 ? " (" + err.Replace("\r", " ").Replace("\n", " ") + ")" : "";
        switch (code) {
            case 2: return "A file is missing" + detail + ". Run Repair; if it keeps happening, your antivirus may be removing it.";
            case 10: return "The game files are not a supported version" + detail + ". Run Repair, or Steam's Verify integrity.";
            case 7: return "Windows refused to load shperf_hook.dll into the game. Smart App Control or your antivirus may be blocking it. The game is running without Stonehearth Expanded this time.";
            case 5: case 6: case 9:
                return "The game is running, but without Stonehearth Expanded this time: the hook could not be loaded" + detail + ". Your antivirus may be blocking it. A bug report would help.";
            case 8: return "The game closed while starting" + detail + ".";
            default: return "Could not start the game with Stonehearth Expanded (code " + code + ")" + detail + ".";
        }
    }

    StartOutcome Follow(StatusChannel ch, Process game) {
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
                Say(StartOutcome.Failed, "Stonehearth Expanded did not start inside the game. The game keeps running without it. A bug report would help.");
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
