// DiscordPresence.cs - the launcher's own Discord card (user request 2026-11-22: "The launcher should be a part of the
// rich presence too"). The same plain local pipe and app id as the hook (docs\discord_presence.md; the hook's
// hook\src\discord_core.h is the reference implementation):
//   \\.\pipe\discord-ipc-0..9, frames = op (uint32 LE) + length (uint32 LE) + UTF-8 JSON; op 0 handshake
//   {"v":1,"client_id":...} -> READY; op 1 SET_ACTIVITY {pid, activity} (no activity = clear); op 3 ping -> op 4 pong;
//   op 2 close (refused: presence off for this run).
// Cards: "In the launcher" while the window is open; "Starting the game" after PLAY (the hook sends the same card about
// 3 s after the game starts, then its own menu card); cleared when the game is ready, on Play without Expanded and on close.
// Never blocks the window or PLAY: one background thread; the window only posts the wanted card (latest wins). All
// pipe I/O has short timeouts. Discord not running = nothing happens (a new try every 15 s while a card is wanted).
// Switches, as the hook's: features.ini / features.user.ini discord=0 (no Discord code runs) and discord_app_id=;
// SHEXP_NO_USER_SETTINGS=1 (benchmarks) = off. The player's Discord status setting has no Off (user decision
// 2026-11-22) and the launcher never shows a town name, so it does not read that setting.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace ShExp {

public static class Presence {
    public const string DefaultAppId = "1573878851996483634";     // "Stonehearth Expanded" (public; as kAppId in discord_core.h)
    const string LargeImage = "logo", LargeText = "Stonehearth Expanded";
    // the one project link, as kModPageLabel / kModPageUrl in discord_core.h (GitHub now, Nexus Mods once it is public)
    const string ButtonLabel = "Get Stonehearth Expanded", ButtonUrl = Product.GitHubUrl;   // the hook's card has the same URL
    public const string LauncherText = "In the launcher", StartingText = "Starting the game";
    public const int ConnectTimeoutMs = 40, ReadyTimeoutMs = 3000, ReplyTimeoutMs = 2000, IoTimeoutMs = 1000, RetryMs = 15000;

    static readonly object Gate = new object();
    static readonly AutoResetEvent Wake = new AutoResetEvent(false);
    static Thread worker;
    static string wantDetails;            // null = no card
    static long wantStart;
    static int wantVer, doneVer = -1;
    static volatile bool stopping, authFailed;
    static string appId = DefaultAppId, pipePrefix = "discord-ipc-";
    public static bool Enabled { get; private set; }
    public static string Off { get; private set; }      // why presence is off (null = on)
    // counters (tests, bug reports)
    public static int Connects, Sets, Clears, Errors, Refused, ConnectTries;
    public static string LastSent = "";

    public static long Now() { return DateTimeOffset.UtcNow.ToUnixTimeSeconds(); }
    static readonly Stopwatch Clock = Stopwatch.StartNew();
    static long Ms { get { return Clock.ElapsedMilliseconds; } }   // never wraps (Environment.TickCount turns negative after 24.9 days of uptime)

    // once, when the window opens (game = the game folder or null)
    public static void Init(string game) {
        if (Enabled || Off != null) return;
        if (Environment.GetEnvironmentVariable("SHEXP_NO_USER_SETTINGS") == "1") { Off = "SHEXP_NO_USER_SETTINGS=1"; return; }
        if (game != null) {
            foreach (var f in new[] { "features.ini", "features.user.ini" }) {     // the user file is read after (it wins)
                string p = Path.Combine(game, "x64", "stonehearth_expanded", f);
                try {
                    if (!File.Exists(p)) continue;
                    foreach (var raw in File.ReadAllLines(p)) {
                        string l = raw.Trim(); if (l.Length == 0 || l[0] == '#' || l[0] == ';') continue;
                        int eq = l.IndexOf('='); if (eq < 0) continue;
                        string k = l.Substring(0, eq).Trim().ToLowerInvariant(), v = l.Substring(eq + 1).Trim();
                        int hash = v.IndexOf('#'); if (hash >= 0) v = v.Substring(0, hash).Trim();
                        if (k == "discord") Off = v == "0" ? "discord=0 in " + f : null;
                        if (k == "discord_app_id" && Regex.IsMatch(v, "^[0-9]{5,25}$")) appId = v;
                    }
                } catch (Exception e) { Log.W("discord: could not read " + p + ": " + e.Message); }
            }
            if (Off != null) { Log.W("discord: off (" + Off + ")"); return; }
        }
        // Wine / Proton with wine_safe on (default; Platform.cs): no Discord connection, as the hook's (linux_safe.md)
        if (Platform.IsWine && Platform.WineSafe(game)) { Off = "wine_safe (Wine / Proton)"; Log.W("discord: off (" + Off + ")"); return; }
#if !SHEXP_RELEASE
        // dev builds only: SHEXP_TEST_DISCORD_PIPE=<prefix> talks to a fake Discord on \\.\pipe\<prefix>0..9 (offline tests)
        string tp = Environment.GetEnvironmentVariable("SHEXP_TEST_DISCORD_PIPE");
        if (!string.IsNullOrEmpty(tp)) pipePrefix = tp;
#endif
        Enabled = true;
        worker = new Thread(Run) { IsBackground = true, Name = "discord", Priority = ThreadPriority.BelowNormal };
        worker.Start();
    }

    public static void Show(string details, long startUnix) { Post(details, startUnix); }
    public static void Clear() { Post(null, 0); }
    static void Post(string details, long start) {
        if (!Enabled) return;
        lock (Gate) {
            if (details == wantDetails && start == wantStart) return;
            wantDetails = details; wantStart = start; wantVer++;
        }
        Wake.Set();
    }
    // has the worker handled the latest card (sent it, or given up on it)? for tests
    public static bool Idle { get { lock (Gate) return doneVer == wantVer; } }
    // on close: clear the card (Discord also drops it when the pipe closes) and stop; waits at most waitMs
    public static void Shutdown(int waitMs) {
        if (!Enabled || worker == null) return;
        Clear();
        stopping = true; Wake.Set();
        worker.Join(waitMs);
    }

    // ------------------------------------------------------------------ worker
    static NamedPipeClientStream pipe;
    static string sentCard;               // the activity JSON Discord has now ("" = none)
    static int nonce;

    static void Run() {
        long nextTry = 0;   // Ms when the next connect may be tried
        try {
            for (;;) {
                string details; long start; int ver;
                lock (Gate) { details = wantDetails; start = wantStart; ver = wantVer; }
                string card = details == null ? "" : ActivityJson(details, start);
                if (pipe == null && card != "" && !authFailed && !stopping && Ms - nextTry >= 0) {
                    if (!Connect()) nextTry = Ms + RetryMs;
                }
                if (pipe != null && card != sentCard) {
                    if (!SetActivity(card)) { Disconnect("write / reply failed"); nextTry = Ms + RetryMs; }
                }
                if (pipe != null) Drain();
                lock (Gate) { if (ver == wantVer) doneVer = ver; }
                if (stopping) { lock (Gate) if (ver == wantVer) break; continue; }
                Wake.WaitOne(pipe == null && card != "" && !authFailed ? Math.Max(50, (int)(nextTry - Ms)) : 1000);
            }
        } catch (Exception e) { Errors++; Log.W("discord: stopped after an error: " + e.Message); }
        finally { Disconnect("launcher closing"); lock (Gate) doneVer = wantVer; }
    }

    static bool Connect() {
        ConnectTries++;
        for (int i = 0; i < 10 && !stopping; i++) {
            NamedPipeClientStream p = null;
            try {
                p = new NamedPipeClientStream(".", pipePrefix + i, PipeDirection.InOut, PipeOptions.Asynchronous);
                p.Connect(ConnectTimeoutMs);
            } catch { p?.Dispose(); continue; }                 // no such pipe / busy
            pipe = p;
            try {
                Send(0, "{\"v\":1,\"client_id\":\"" + appId + "\"}");
                long end = Ms + ReadyTimeoutMs;
                for (;;) {
                    int left = (int)(end - Ms); if (left <= 0) { Disconnect("no READY from Discord"); break; }
                    var (op, j) = Read(left);
                    if (op == 2) {
                        Refused++; authFailed = true;
                        Log.W("discord: Discord refused the connection (" + Field(j, "code") + " " + Field(j, "message") + ") - no card this run");
                        Disconnect("refused"); return false;
                    }
                    if (op == 3) { Send(4, j); continue; }
                    if (op == 1 && Field(j, "evt") == "READY") { Connects++; sentCard = ""; Log.W("discord: connected (pipe " + i + ")"); return true; }
                }
            } catch (Exception e) { Disconnect("handshake: " + e.Message); }
        }
        return false;
    }

    static bool SetActivity(string card) {
        try {
            string n = (++nonce).ToString();
            string j = "{\"cmd\":\"SET_ACTIVITY\",\"nonce\":\"" + n + "\",\"args\":{\"pid\":" + Process.GetCurrentProcess().Id +
                       (card != "" ? ",\"activity\":" + card : "") + "}}";
            Send(1, j);
            long end = Ms + ReplyTimeoutMs;
            for (;;) {
                int left = (int)(end - Ms); if (left <= 0) return false;
                var (op, r) = Read(left);
                if (op == 3) { Send(4, r); continue; }
                if (op == 2) { Log.W("discord: Discord closed the connection (" + Field(r, "message") + ")"); return false; }
                if (op == 1 && Field(r, "nonce") == n) {
                    if (Field(r, "evt") == "ERROR") { Errors++; Log.W("discord: Discord answered with an error (" + Field(r, "code") + " " + Field(r, "message") + ")"); if (Field(r, "code") == "4006") authFailed = true; }
                    else if (card == "") Clears++; else Sets++;
                    sentCard = card; LastSent = card;           // also after an error reply: not resent until it changes
                    return true;
                }
            }
        } catch { return false; }
    }

    static void Drain() {   // answer pings, drop stray events; never waits
        try {
            while (pipe != null && PeekAvail() >= 8) {
                var (op, j) = Read(IoTimeoutMs);
                if (op == 3) Send(4, j);
                if (op == 2) { Disconnect("closed by Discord"); return; }
            }
        } catch { Disconnect("pipe closed"); }
    }

    static void Disconnect(string why) {
        if (pipe == null) return;
        if (why == "launcher closing" && sentCard != "") { try { SetActivity(""); } catch { } }   // a card still up: clear it first
        try { pipe.Dispose(); } catch { }
        pipe = null; sentCard = "";
        if (why != "launcher closing") Log.W("discord: disconnected (" + why + ")");
    }

    // ---- frames
    static void Send(uint op, string json) {
        byte[] b = Encoding.UTF8.GetBytes(json);
        var f = new byte[8 + b.Length];
        BitConverter.GetBytes(op).CopyTo(f, 0); BitConverter.GetBytes((uint)b.Length).CopyTo(f, 4); b.CopyTo(f, 8);
        if (!pipe.WriteAsync(f, 0, f.Length).Wait(IoTimeoutMs)) throw new IOException("write timeout");
        pipe.Flush();
    }
    static (uint, string) Read(int timeoutMs) {
        var h = ReadExact(8, timeoutMs);
        uint op = BitConverter.ToUInt32(h, 0), len = BitConverter.ToUInt32(h, 4);
        if (len > 64 * 1024) throw new IOException("frame too large");
        return (op, len == 0 ? "" : Encoding.UTF8.GetString(ReadExact((int)len, IoTimeoutMs)));
    }
    static byte[] ReadExact(int n, int timeoutMs) {
        var b = new byte[n]; int got = 0; long end = Ms + timeoutMs;
        while (got < n) {
            int left = (int)Math.Max(1, end - Ms);
            var t = pipe.ReadAsync(b, got, n - got);
            if (!t.Wait(left)) throw new TimeoutException("read timeout");
            if (t.Result <= 0) throw new IOException("pipe closed");
            got += t.Result;
        }
        return b;
    }
    [System.Runtime.InteropServices.DllImport("kernel32", SetLastError = true)]
    static extern bool PeekNamedPipe(Microsoft.Win32.SafeHandles.SafePipeHandle h, IntPtr buf, uint size, IntPtr read, out uint avail, IntPtr left);
    static uint PeekAvail() { uint a; return PeekNamedPipe(pipe.SafePipeHandle, IntPtr.Zero, 0, IntPtr.Zero, out a, IntPtr.Zero) ? a : throw new IOException("peek failed"); }

    // ---- JSON (only our own fixed texts go in; Discord's replies are read with a minimal lookup, as discord_core.h does)
    public static string ActivityJson(string details, long start) {
        return "{\"details\":\"" + Esc(details) + "\",\"timestamps\":{\"start\":" + start + "}," +
               "\"assets\":{\"large_image\":\"" + LargeImage + "\",\"large_text\":\"" + Esc(LargeText) + "\"}," +
               "\"buttons\":[{\"label\":\"" + Esc(ButtonLabel) + "\",\"url\":\"" + Esc(ButtonUrl) + "\"}],\"instance\":false}";
    }
    static string Esc(string s) {
        var sb = new StringBuilder();
        foreach (char c in s) { if (c == '"' || c == '\\') sb.Append('\\').Append(c); else if (c < 0x20) sb.AppendFormat("\\u{0:x4}", (int)c); else sb.Append(c); }
        return sb.ToString();
    }
    static string Field(string json, string key) {
        var m = Regex.Match(json ?? "", "\"" + key + "\"\\s*:\\s*(\"((?:[^\"\\\\]|\\\\.)*)\"|(-?[0-9]+))");
        return !m.Success ? null : m.Groups[2].Success && m.Groups[1].Value.StartsWith("\"") ? m.Groups[2].Value : m.Groups[3].Value;
    }
}

}
