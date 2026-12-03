// FakeDiscord.cs - plays the Discord app's side of the local pipe for the launcher's offline tests (offline_test.ps1,
// gui_test.ps1; loaded with Add-Type). It listens on \\.\pipe\<name> (never a real discord-ipc-N name), answers the
// handshake with READY and every SET_ACTIVITY with a reply carrying its nonce, and records what arrived.
// Mode: "ok" (as Discord), "silent" (never answers the handshake), "refuse" (closes the handshake with code 4000, as
// for an unknown app id), "error" (answers SET_ACTIVITY with an ERROR reply).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

public class ShexpFakeDiscord {
    readonly List<string> events = new List<string>();
    readonly string name;
    readonly Thread[] threads;
    readonly int clients;
    int serial;
    volatile bool stop;
    public volatile string Mode = "ok";

    public ShexpFakeDiscord(string pipeName) : this(pipeName, 1) { }
    // clients > 1: that many pipe instances at once (the real Discord serves the launcher and the game together: the
    // clean-install test); every event then starts with its connection's number: "[c1] connect", "[c2] set {...}"
    public ShexpFakeDiscord(string pipeName, int clients) {
        name = pipeName; this.clients = Math.Max(1, clients);
        threads = new Thread[this.clients];
        for (int i = 0; i < this.clients; i++) { threads[i] = new Thread(Loop) { IsBackground = true, Name = "fake-discord-" + i }; threads[i].Start(); }
    }
    void Add(string e) { lock (events) events.Add(DateTime.Now.ToString("HH:mm:ss.fff") + " " + e); }
    public string[] Events() { lock (events) return events.ToArray(); }
    public int Count() { lock (events) return events.Count; }
    public void Stop() {
        stop = true;
        for (int i = 0; i < clients; i++) try { using (var c = new NamedPipeClientStream(".", name)) c.Connect(300); } catch { }   // wakes WaitForConnection
        foreach (var t in threads) t.Join(2000);
    }

    static byte[] ReadN(Stream s, int n) {
        var b = new byte[n]; int got = 0;
        while (got < n) { int r = s.Read(b, got, n - got); if (r <= 0) return null; got += r; }
        return b;
    }
    static void Send(Stream s, uint op, string json) {
        byte[] b = Encoding.UTF8.GetBytes(json);
        var f = new byte[8 + b.Length];
        BitConverter.GetBytes(op).CopyTo(f, 0); BitConverter.GetBytes((uint)b.Length).CopyTo(f, 4); b.CopyTo(f, 8);
        s.Write(f, 0, f.Length); s.Flush();
    }

    void Loop() {
        while (!stop) {
            try {
                using (var s = new NamedPipeServerStream(name, PipeDirection.InOut, clients, PipeTransmissionMode.Byte)) {
                    s.WaitForConnection();
                    if (stop) return;
                    string tag = clients > 1 ? "[c" + Interlocked.Increment(ref serial) + "] " : "";
                    Action<string> Ev = x => Add(tag + x);
                    Ev("connect");
                    try {
                        for (;;) {
                            var h = ReadN(s, 8); if (h == null) break;
                            uint op = BitConverter.ToUInt32(h, 0), len = BitConverter.ToUInt32(h, 4);
                            if (len > 65536) { Ev("BAD frame length " + len); break; }
                            string body = "";
                            if (len > 0) { var bb = ReadN(s, (int)len); if (bb == null) break; body = Encoding.UTF8.GetString(bb); }
                            if (op == 0) {
                                Ev("handshake " + body);
                                if (Mode == "silent") continue;
                                if (Mode == "refuse") { Send(s, 2, "{\"code\":4000,\"message\":\"Invalid Client ID\"}"); Ev("refused"); break; }
                                Send(s, 1, "{\"cmd\":\"DISPATCH\",\"data\":{\"v\":1,\"config\":{\"cdn_host\":\"cdn.discordapp.com\"},\"user\":{\"id\":\"0\",\"username\":\"fake\"}},\"evt\":\"READY\",\"nonce\":null}");
                            } else if (op == 1) {
                                string nonce = Regex.Match(body, "\"nonce\":\"([^\"]*)\"").Groups[1].Value;
                                Ev((body.Contains("\"activity\":") ? "set " : "clear ") + body);
                                if (Mode == "error") Send(s, 1, "{\"cmd\":\"SET_ACTIVITY\",\"data\":{\"code\":4000,\"message\":\"test error\"},\"evt\":\"ERROR\",\"nonce\":\"" + nonce + "\"}");
                                else Send(s, 1, "{\"cmd\":\"SET_ACTIVITY\",\"data\":{},\"evt\":null,\"nonce\":\"" + nonce + "\"}");
                            } else if (op == 3) Send(s, 4, body);
                            else if (op == 2) { Ev("client close"); break; }
                            else Ev("op " + op + " " + body);
                        }
                    } catch (Exception e) { Ev("io " + e.GetType().Name); }
                    Ev("disconnect");
                }
            } catch (Exception e) { if (!stop) { Add("server " + e.Message); Thread.Sleep(100); } }
        }
    }
}
