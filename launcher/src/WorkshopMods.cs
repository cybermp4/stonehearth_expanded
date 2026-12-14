// WorkshopMods.cs - Settings -> Mods (user 2026-12-06; docs\launcher_design.md section 39; the contract with the game's
// side: workshop_mods_contract.md in the shared notes): the ACE switch and the 4 Workshop mods the user picked.
//  - ACE: shown installed / not installed and on / off (Manager.Ace). Its switch writes mods.<source>.stonehearth_ace.enabled
//    into <game>\user_settings.json for every installed copy (the key the game's own Mods screen writes; only the
//    launcher has this switch, there is no in-game row for ACE). ACE not installed: On asks the game to subscribe to it
//    instead (Workshop item 1577375188, about 453 MB).
//  - one checkbox per mod: checked = subscribed (the item's folder in one of the game's Workshop content folders,
//    Manager.WorkshopDirs, holds the mod's .smod or folder) or a "subscribe" request; an "unsubscribe" request shows it
//    unchecked. The launcher has no Steam API: a change is a REQUEST, stonehearth_expanded_options.workshop_requests =
//    { "<id>": "subscribe" | "unsubscribe" } in user_settings.json. The game carries it out at its next start (subscribe
//    and the mod's own switch on, or unsubscribe) and clears the key; the mod is used after one more restart. Unticking
//    a mod whose request is still pending only takes the request back. Each mod's On / Off is the game's (Settings ->
//    Gameplay), not the launcher's.
//  - the first-start defaults, once (launcher.ini workshop_defaults_offered): "subscribe" for Improved Follow Camera,
//    and for the 3 ACE-only mods when ACE is installed and on, each only when it is not subscribed or asked for yet.
//    Never an "unsubscribe" by default, and a mod the player unsubscribes later is never asked for again.
//    1.1.1: Hearthling Names and the Expanded Workshop item join the table and the defaults, offered once also to installs
//    whose first start was before them (launcher.ini workshop_offered).
//  - the 3 ACE-only mods (NeedsAce) while ACE is off: their checkboxes greyed out ("needs ACE"), and at each PLAY
//    without ACE their copies are switched off in user_settings.json (the engine loads them anyway, and Combat
//    Expansion then stops the game's UI); once ACE runs, only the ones the launcher switched off go back on
//    (AceOnlyGuard; launcher.ini ace_mods_turned_off).
//  - user_settings.json is written only while the game is not running (it writes the file back from memory). A change
//    made meanwhile waits in launcher.ini (workshop_pending, ace_switch_pending) and the page shows it at once. Written
//    at the click, when the window opens, and at the latest by PrepareStart("expanded"): PLAY, and Steam's Play through
//    the launch option. Not as administrator (security review M2: the player's own files, like Steam's settings).
//    The edit itself: UserSettings.cs (a copy first, only these keys, checked twice, put back on any difference).
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

namespace ShExp {

public static class WorkshopMods {
    public class Mod {
        public string Name, Id; public bool NeedsAce;
        // 1.1.1: added after installs had their first start; its default "subscribe" is offered once to those installs
        // too (launcher.ini workshop_offered), not only at a first start
        public bool OfferToUpdates;
        // 1.1.1, the Stonehearth Expanded Workshop item (user 2026-12-13: "dont actually include a stonehearth expanded
        // option just auto subscribe it under the hood"): no Mods row, no CLI on / off; every BeforeStart asks the game to
        // subscribe to it while it is not subscribed and no request waits (KeepHidden)
        public bool Hidden;
        public string Shown {
            get {
                switch (Name) {
                    case "cy_hearthling_names": return L.T("mods.name_names", "Hearthling Names");
                    case "stonehearth_expanded": return "Stonehearth Expanded (Workshop item)";   // (log lines only: no row)
                    case "stonehearth_ace": return L.T("mods.name_ace", "ACE (Stonehearth ACE)");
                    case "cy_build_expansion": return L.T("mods.name_build", "Building Expansion");
                    case "cy_weapon_expansion": return L.T("mods.name_combat", "Combat Expansion");
                    case "cy_pet_expansion": return L.T("mods.name_pet", "Pet Expansion");
                    default: return L.T("mods.name_followcam", "Improved Follow Camera");
                }
            }
        }
    }
    // the table (the same in the launcher, the game's script and the in-game Settings rows)
    public static readonly Mod Ace = new Mod { Name = "stonehearth_ace", Id = "1577375188" };
    public static readonly Mod[] Mods = {
        new Mod { Name = "cy_build_expansion", Id = "3766836432", NeedsAce = true },
        new Mod { Name = "cy_weapon_expansion", Id = "3735200123", NeedsAce = true },
        new Mod { Name = "cy_pet_expansion", Id = "3730494182", NeedsAce = true },
        new Mod { Name = "cy_followcam", Id = "3698635161" },
        // 1.1.1 (user 2026-12-13): subscribed by default, also for installs updating from 1.1. Hearthling Names steps aside
        // while Expanded's own Left Alt names run (the full move is 1.2, roadmap H.0b); the Expanded Workshop item steps
        // aside once Expanded is installed (it only tells Workshop players about the release)
        new Mod { Name = "cy_hearthling_names", Id = "3852296632", OfferToUpdates = true },
        new Mod { Name = "stonehearth_expanded", Id = "3847844415", OfferToUpdates = true, Hidden = true } };
    public static Mod Find(string nameOrId) {
        return new[] { Ace }.Concat(Mods).FirstOrDefault(x => string.Equals(x.Name, nameOrId, StringComparison.OrdinalIgnoreCase) || x.Id == nameOrId);
    }
    public const string Subscribe = "subscribe", Unsubscribe = "unsubscribe", Clear = "clear";
    public static readonly string[] RequestsPath = { "stonehearth_expanded_options", "workshop_requests" };

    // subscribed: the item's folder in one of the game's Workshop content folders holds the mod (<name>.smod or
    // <name>\manifest.json), as the game finds it
    public static bool Subscribed(string game, Mod mod) {
        foreach (var ws in Manager.WorkshopDirs(game)) {
            try {
                string d = Path.Combine(ws, mod.Id);
                if (File.Exists(Path.Combine(d, mod.Name + ".smod")) || File.Exists(Path.Combine(d, mod.Name, "manifest.json"))) return true;
            } catch { }
        }
        return false;
    }
    // user_settings.json's requests now, in file order (string values only); note: why the file could not be read
    public static List<KeyValuePair<string, string>> FileRequests(string game, out string note) {
        note = null; var r = new List<KeyValuePair<string, string>>();
        string us = UserSettings.PathOf(game);
        try {
            if (!File.Exists(us)) return r;
            var j = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(File.ReadAllText(us, Encoding.UTF8)) as Dictionary<string, object>;
            object o, w;
            var opts = j != null && j.TryGetValue(RequestsPath[0], out o) ? o as Dictionary<string, object> : null;
            var reqs = opts != null && opts.TryGetValue(RequestsPath[1], out w) ? w as Dictionary<string, object> : null;
            if (reqs != null) foreach (var kv in reqs) if (kv.Value is string) r.Add(new KeyValuePair<string, string>(kv.Key, (string)kv.Value));
        } catch (Exception e) { note = e.Message; }
        return r;
    }

    // ---- the launcher's own queue (launcher.ini workshop_pending: "<id>:<action>,..."; the last action per id counts)
    public static List<KeyValuePair<string, string>> Queue(Settings s) {
        var r = new List<KeyValuePair<string, string>>();
        foreach (var part in (s.WorkshopPending ?? "").Split(',')) {
            int c = part.IndexOf(':'); if (c <= 0) continue;
            string id = part.Substring(0, c).Trim(), act = part.Substring(c + 1).Trim().ToLowerInvariant();
            if (Find(id) == null || (act != Subscribe && act != Unsubscribe && act != Clear)) { Log.W("mods: launcher.ini workshop_pending: '" + part.Trim() + "' ignored"); continue; }
            r.RemoveAll(x => x.Key == id); r.Add(new KeyValuePair<string, string>(id, act));
        }
        return r;
    }
    static void Enqueue(Settings s, string id, string action) {
        var q = Queue(s); q.RemoveAll(x => x.Key == id); q.Add(new KeyValuePair<string, string>(id, action));
        s.WorkshopPending = string.Join(",", q.Select(x => x.Key + ":" + x.Value));
    }

    // ---- what the page shows
    public class ModView {
        public Mod Mod; public bool Subscribed; public string Request; public bool Waiting;   // Request: subscribe / unsubscribe / null; Waiting: in launcher.ini, not written yet
        public bool Greyed;     // an ACE-only mod while the ACE switch is off: its checkbox greyed out (no change)
        public bool AceComing;  // an ACE-only mod while ACE is ticked but not installed yet
        public bool Checked { get { return Request == Subscribe || (Subscribed && Request != Unsubscribe); } }
        public string Plain {
            get {
                return Request == Unsubscribe ? L.T("mods.state_unsub", "Unsubscribed at the next start")
                     : Request == Subscribe && !Subscribed ? L.T("mods.state_sub", "Subscribed at the next start")
                     : Subscribed ? L.T("mods.state_subscribed", "Subscribed") : L.T("mods.state_not", "Not subscribed");
            }
        }
        public string State {
            get {
                return Greyed ? L.F("mods.state_needs_ace", "{0}. Needs ACE: off while ACE is off.", Plain)
                     : AceComing ? L.F("mods.state_no_ace", "{0}. Runs once ACE is installed.", Plain) : Plain;
            }
        }
    }
    public class AceView {
        public Manager.AceInfo Info; public string Switch = "", Request; public bool Waiting, RequestWaiting;   // Switch: "on" / "off" waiting in launcher.ini; Waiting: it or the request
        public bool AtPlay;   // not installed: the first-start default "subscribe", written only by the next PLAY (launcher.ini ace_subscribe_at_play)
        public bool On { get { return Info.Installed ? (Switch == "on" || (Switch != "off" && Info.Enabled)) : Request == Subscribe; } }
        // a Workshop copy: unsubscribing means something (a copy in mods\ is the player's own)
        public bool FromWorkshop { get { return Info.Sources.Contains("steam_workshop"); } }
        public string State {
            get {
                if (Info.Installed) return On ? L.T("mods.ace_on", "Installed and on")
                                       : Request == Unsubscribe ? L.T("mods.ace_off_unsub", "Off. Unsubscribed at the next start.")
                                       : L.T("mods.ace_off", "Installed, switched off");
                return AtPlay ? L.T("mods.ace_at_play", "Not installed. The next PLAY subscribes to it (453 MB).")
                     : Request == Subscribe ? L.T("mods.ace_sub", "Not installed. Subscribed at the next start (453 MB).")
                     : L.T("mods.ace_missing", "Not installed. Tick it to subscribe (453 MB).");
            }
        }
    }
    public class View { public AceView Ace; public List<ModView> Mods = new List<ModView>(); public string FileNote; public bool Waiting; }
    public static View Read(Manager m) {
        var v = new View(); string note;
        var file = FileRequests(m.Game, out note); v.FileNote = note;
        var q = Queue(m.S);
        Func<string, Tuple<string, bool>> req = id => {
            var qe = q.FirstOrDefault(x => x.Key == id);
            if (qe.Key != null) return Tuple.Create(qe.Value == Clear ? null : qe.Value, true);
            var fe = file.LastOrDefault(x => x.Key == id);
            return Tuple.Create(fe.Value == Subscribe || fe.Value == Unsubscribe ? fe.Value : null, false);
        };
        var ar = req(Ace.Id);
        v.Ace = new AceView { Info = m.Ace(), Switch = (m.S.AceSwitchPending ?? "").Trim(), Request = ar.Item1, RequestWaiting = ar.Item2 };
        if (!v.Ace.Info.Installed && m.S.AceSubscribeAtPlay && v.Ace.Request == null && !ar.Item2) { v.Ace.Request = Subscribe; v.Ace.RequestWaiting = true; v.Ace.AtPlay = true; }
        v.Ace.Waiting = v.Ace.RequestWaiting || v.Ace.Switch.Length > 0;
        foreach (var mod in Mods) {
            var r = req(mod.Id);
            v.Mods.Add(new ModView { Mod = mod, Subscribed = Subscribed(m.Game, mod), Request = r.Item1, Waiting = r.Item2,
                                     Greyed = mod.NeedsAce && !v.Ace.On, AceComing = mod.NeedsAce && v.Ace.On && !v.Ace.Info.Installed });
        }
        v.Waiting = v.Ace.Waiting || v.Mods.Any(x => x.Waiting);
        return v;
    }

    // ---- the player's changes (each then goes through Flush)
    // a mod's checkbox: want = ticked. Returns the request now waiting (subscribe / unsubscribe / clear), NeedsAceText
    // (an ACE-only mod while ACE is switched off: greyed out, no change), or null: no change
    public const string NeedsAceText = "none (needs ACE: greyed out while ACE is off)";
    public static string SetChecked(Manager m, Mod mod, bool want) {
        var v = Read(m).Mods.First(x => x.Mod == mod);
        if (v.Checked == want) return null;
        if (v.Greyed) { Log.W("mods: " + mod.Name + ": no change while ACE is off (needs ACE)"); return NeedsAceText; }
        string req = want ? (v.Subscribed ? null : Subscribe) : (v.Subscribed ? Unsubscribe : null);
        Enqueue(m.S, mod.Id, req ?? Clear); m.S.Save();
        Log.W("mods: " + mod.Name + " " + (want ? "ticked" : "unticked") + " (" + (v.Subscribed ? "subscribed" : "not subscribed") + "): " + (req ?? "the pending request taken back"));
        return req ?? Clear;
    }
    // the ACE switch: installed = its switch for every copy (On also takes back a pending "unsubscribe"); not installed = a
    // "subscribe" request (On) or none (Off). Switching off never unsubscribes by itself: the window then asks (user
    // 2026-12-06: "a pop up that says unsubscribe? ... with yes or no so it can stay disabled but not have to
    // resubscribe"); Yes = UnsubscribeAce, No or closing the question = switched off only
    public static void SetAce(Manager m, bool on) {
        var a = Read(m).Ace;
        if (a.On == on) return;
        if (a.Info.Installed) {
            m.S.AceSwitchPending = on ? "on" : "off";
            if ((on && a.Request == Unsubscribe) || (!on && a.Request == Subscribe)) Enqueue(m.S, Ace.Id, Clear);
        } else {
            Enqueue(m.S, Ace.Id, on ? Subscribe : Clear);
            if (!on) m.S.AceSubscribeAtPlay = false;
        }
        m.S.Save();
        Log.W("mods: ACE switched " + (on ? "on" : "off") + (a.Info.Installed ? " (" + string.Join(", ", a.Info.Sources) + ")" : on ? " (not installed: a subscribe request)" : " (not installed: the request taken back)"));
    }
    // the question's Yes: ACE stays switched off AND gets an "unsubscribe" request (Steam removes it after the game's next
    // start; switching it on later downloads it again). Only for a Workshop copy that is switched off; false = nothing to do
    public static bool UnsubscribeAce(Manager m) {
        var a = Read(m).Ace;
        if (!a.Info.Installed || !a.FromWorkshop || a.On || a.Request == Unsubscribe) {
            Log.W("mods: ACE unsubscribe: nothing to do (" + (!a.Info.Installed ? "not installed" : !a.FromWorkshop ? "not a Workshop item here" : a.On ? "switched on" : "asked for already") + ")");
            return false;
        }
        Enqueue(m.S, Ace.Id, Unsubscribe); m.S.Save();
        Log.W("mods: ACE switched off and unsubscribed at the game's next start (the player's Yes)");
        return true;
    }

    // ---- the first-start defaults (once; a later choice of the player, here or in the game's Mods screen, sticks)
    //  - ACE on (user 2026-12-06: "yes it should auto have ace enabled"): installed but switched off -> its switch on;
    //    not installed -> shown ticked, and the next PLAY (PrepareStart, never the window's opening) asks the game to
    //    subscribe to it (launcher.ini ace_subscribe_at_play). The base game does not subscribe to ACE by itself (its
    //    mod_sync.html only subscribes to the HOST's mods when joining a multiplayer game).
    //  - "subscribe" for Improved Follow Camera, and for the 3 ACE-only mods when ACE is installed (and on by now), each
    //    only when not subscribed and not asked for yet; never an "unsubscribe".
    //  - 1.1.1: launcher.ini workshop_offered records every mod whose default was offered. A mod added later
    //    (OfferToUpdates) and not in that record is offered once more on an install whose first start was before it,
    //    under the same rules (not subscribed, nothing asked for yet); a player who unsubscribes it later is not asked again.
    static HashSet<string> Offered(Settings s) {
        return new HashSet<string>((s.WorkshopOffered ?? "").Split(',').Select(x => x.Trim()).Where(x => x.Length > 0));
    }
    public static List<string> OfferDefaults(Manager m) {
        if (m.S.WorkshopDefaultsOffered) return OfferLater(m);
        var r = new List<string>();
        var v = Read(m); string aceWhat;
        if (v.Ace.Info.Installed && !v.Ace.On) { m.S.AceSwitchPending = "on"; aceWhat = "installed and switched off: switched on"; }
        else if (!v.Ace.Info.Installed && v.Ace.Request == null) { m.S.AceSubscribeAtPlay = true; aceWhat = "not installed: subscribe at the next PLAY"; }
        else aceWhat = v.Ace.Info.Installed ? "installed and on" : "not installed, asked for already";
        bool aceOn = v.Ace.Info.Installed;   // (on now)
        foreach (var mv in v.Mods) {
            if (mv.Mod.NeedsAce && !aceOn) continue;
            if (mv.Subscribed || mv.Request != null) continue;   // (never over a request, never an unsubscribe)
            Enqueue(m.S, mv.Mod.Id, Subscribe); r.Add(mv.Mod.Name);
        }
        m.S.WorkshopDefaultsOffered = true;
        m.S.WorkshopOffered = string.Join(",", Mods.Select(x => x.Id));   // (all of them: a later start offers none again)
        m.S.Save();
        Log.W("mods: the first-start defaults: ACE " + aceWhat + "; " + (r.Count > 0 ? "subscribe " + string.Join(", ", r) : "no mod to ask for (subscribed or asked for already)") +
              (aceOn ? "" : " (the ACE-only mods not asked for: ACE is not installed)"));
        return r;
    }
    // the first start was before these mods were in the table: their default once, then recorded (never an unsubscribe,
    // never over a request; an ACE-only one waits until ACE is installed, unrecorded)
    static List<string> OfferLater(Manager m) {
        var r = new List<string>();
        var offered = Offered(m.S);
        var late = Mods.Where(x => x.OfferToUpdates && !offered.Contains(x.Id)).ToList();
        if (late.Count == 0) return r;
        var v = Read(m); var seen = new List<string>();
        foreach (var mv in v.Mods.Where(x => late.Contains(x.Mod))) {
            if (mv.Mod.NeedsAce && !v.Ace.Info.Installed) continue;
            offered.Add(mv.Mod.Id);
            if (mv.Subscribed || mv.Request != null) { seen.Add(mv.Mod.Name); continue; }
            Enqueue(m.S, mv.Mod.Id, Subscribe); r.Add(mv.Mod.Name);
        }
        m.S.WorkshopOffered = string.Join(",", Mods.Select(x => x.Id).Where(offered.Contains));
        m.S.Save();
        Log.W("mods: defaults for mods added since the first start: " + (r.Count > 0 ? "subscribe " + string.Join(", ", r) : "none to ask for") +
              (seen.Count > 0 ? " (subscribed or asked for already: " + string.Join(", ", seen) + ")" : ""));
        return r;
    }

    // ---- the ACE-only mods while ACE does not run (no-ACE test 2026-12-06, noace_mods.md in the shared notes: the engine
    // loads a mod whose dependency is off. Combat Expansion then stops the whole game UI ("stonehearth_ace is not
    // defined": no taskbar, no menus, so the player cannot even reach Settings), Pet Expansion raises Lua errors, the
    // newest Building Expansion's patches never run). At each PLAY (Flush atPlay), after the ACE switch:
    //  - ACE not installed + on: every installed copy of a NeedsAce mod that is on gets mods.<source>.<name>.enabled =
    //    false, and launcher.ini ace_mods_turned_off records which ("<source>:<name>");
    //  - ACE installed + on: only those recorded go back on (a copy the player switched off stays off), the record is
    //    cleared.
    // The list is the table's NeedsAce flag (one mod can flip later).
    // a mod's installed copies, as the game's source keys (the same places as Manager.Ace)
    public static List<string> InstalledSources(string game, Mod mod) {
        var r = new List<string>(); string local = Path.Combine(game, "mods");
        try {
            if (File.Exists(Path.Combine(local, mod.Name, "manifest.json"))) r.Add("directory");
            if (File.Exists(Path.Combine(local, mod.Name + ".smod"))) r.Add("zip");
        } catch { }
        if (Subscribed(game, mod)) r.Add("steam_workshop");
        return r;
    }
    public static List<string> TurnedOff(Settings s) {
        return (s.AceModsTurnedOff ?? "").Split(',').Select(x => x.Trim()).Where(x => x.Length > 0).Distinct().ToList();
    }
    // user_settings.json's mods.<source>.<name>.enabled: true / false, or null = no entry (the game counts that as on)
    static Dictionary<string, object> UsMods(Manager m) {
        string us = UserSettings.PathOf(m.Game);
        if (!File.Exists(us)) return null;
        try {
            var j = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(File.ReadAllText(us, Encoding.UTF8)) as Dictionary<string, object>;
            object o; return j != null && j.TryGetValue("mods", out o) ? o as Dictionary<string, object> : null;
        } catch (Exception e) { throw new StopException(L.F("us.not_json", "{0} could not be read as the game's settings ({1}). Nothing was changed.", us, e.Message)); }
    }
    static bool? EnabledIn(Dictionary<string, object> mods, string src, string name) {
        object l, e, v;
        var list = mods != null && mods.TryGetValue(src, out l) ? l as Dictionary<string, object> : null;
        var entry = list != null && list.TryGetValue(name, out e) ? e as Dictionary<string, object> : null;
        return entry != null && entry.TryGetValue("enabled", out v) && v is bool ? (bool?)(bool)v : null;
    }
    // the changes for this PLAY (into `changes` / `what`); returns the record to keep once they are written
    static List<string> AceOnlyGuard(Manager m, bool aceRuns, List<UserSettings.Change> changes, List<string> what) {
        var rec = TurnedOff(m.S); var mods = UsMods(m);
        if (!aceRuns) {
            foreach (var mod in Mods.Where(x => x.NeedsAce))
                foreach (var src in InstalledSources(m.Game, mod)) {
                    if (EnabledIn(mods, src, mod.Name) == false) continue;   // off already (the player's own, or ours from before)
                    changes.Add(new UserSettings.Change { Path = new[] { "mods", src, mod.Name, "enabled" }, Value = false });
                    what.Add(mod.Name + " " + src + " off (needs ACE)");
                    string key = src + ":" + mod.Name; if (!rec.Contains(key)) rec.Add(key);
                }
            return rec;
        }
        foreach (var key in rec) {
            int c = key.IndexOf(':'); var mod = c > 0 ? Find(key.Substring(c + 1)) : null;
            if (mod == null || !mod.NeedsAce || mod == Ace) { Log.W("mods: launcher.ini ace_mods_turned_off: '" + key + "' ignored"); continue; }
            string src = key.Substring(0, c);
            if (EnabledIn(mods, src, mod.Name) != false) continue;   // on already (or its entry gone)
            changes.Add(new UserSettings.Change { Path = new[] { "mods", src, mod.Name, "enabled" }, Value = true });
            what.Add(mod.Name + " " + src + " on again (ACE runs)");
        }
        return new List<string>();
    }

    // ---- into user_settings.json
    public class Written { public bool Wrote; public string Held; public List<string> What = new List<string>(); }
    public static string HeldRunningText { get { return L.T("mods.held_running", "The game is running. The changes are written once it is closed (at the next PLAY at the latest)."); } }
    public static string HeldElevatedText { get { return L.T("mods.held_elevated", "Running as administrator: the changes are written at the next normal start of the launcher."); } }
    // what waits in launcher.ini goes into the file now, unless the game runs (or the launcher runs as administrator);
    // atPlay (PrepareStart only): also ACE's first-start "subscribe" and the ACE-only mods' switches (AceOnlyGuard).
    // StopException (the file unchanged, the queue kept for the next try) when the edit is refused or fails.
    public static Written Flush(Manager m, bool atPlay = false) {
        var w = new Written();
        var q = Queue(m.S); string sw = (m.S.AceSwitchPending ?? "").Trim();
        bool aceAtPlay = atPlay && m.S.AceSubscribeAtPlay;
        if (q.Count == 0 && sw.Length == 0 && !atPlay) return w;
        if (m.GameRunning()) { w.Held = HeldRunningText; Log.W("mods: the game is running: the changes wait (" + m.S.WorkshopPending + (sw.Length > 0 ? "; ACE " + sw : "") + ")"); return w; }
        if (Elevation.Elevated()) { w.Held = HeldElevatedText; Log.W("mods: elevated: the changes wait for a normal start"); return w; }
        var changes = new List<UserSettings.Change>();
        Manager.AceInfo info = null;
        if (sw == "on" || sw == "off") {
            info = m.Ace();
            foreach (var src in info.Sources) { changes.Add(new UserSettings.Change { Path = new[] { "mods", src, "stonehearth_ace", "enabled" }, Value = sw == "on" }); w.What.Add("ACE " + src + " " + sw); }
            if (info.Sources.Count == 0) Log.W("mods: the ACE switch (" + sw + ") dropped: ACE is not installed any more");
        }
        if (aceAtPlay) {
            if ((info ?? m.Ace()).Installed) Log.W("mods: ACE's first-start subscribe dropped: ACE is installed now");
            else if (!q.Any(x => x.Key == Ace.Id)) q.Add(new KeyValuePair<string, string>(Ace.Id, Subscribe));
        }
        if (q.Count > 0) {
            string note; var file = FileRequests(m.Game, out note);
            if (note != null) throw new StopException(L.F("us.not_json", "{0} could not be read as the game's settings ({1}). Nothing was changed.", UserSettings.PathOf(m.Game), note));
            var merged = file.Select(x => new KeyValuePair<string, object>(x.Key, x.Value)).ToList();
            foreach (var e in q) {
                int at = merged.FindIndex(x => x.Key == e.Key);
                if (e.Value == Clear) { if (at >= 0) merged.RemoveAt(at); }
                else if (at >= 0) merged[at] = new KeyValuePair<string, object>(e.Key, e.Value);
                else merged.Add(new KeyValuePair<string, object>(e.Key, e.Value));
                w.What.Add(Find(e.Key).Name + " " + e.Value);
            }
            bool same = merged.Count == file.Count && merged.Select(x => x.Key + "=" + x.Value).SequenceEqual(file.Select(x => x.Key + "=" + x.Value));
            if (!same) changes.Add(new UserSettings.Change { Path = RequestsPath, Value = merged });
        }
        List<string> turnedOff = null;
        if (atPlay) {   // the ACE-only mods: off while ACE does not run (after the switch above), the launcher's own back on once it does
            info = info ?? m.Ace();
            bool aceRuns = info.Installed && (sw == "on" || (sw != "off" && info.Enabled));
            turnedOff = AceOnlyGuard(m, aceRuns, changes, w.What);
        }
        if (changes.Count > 0) w.Wrote = UserSettings.Apply(m.Game, m.Sh, changes);
        m.S.WorkshopPending = ""; m.S.AceSwitchPending = ""; if (aceAtPlay) m.S.AceSubscribeAtPlay = false;
        if (turnedOff != null) m.S.AceModsTurnedOff = string.Join(",", turnedOff);
        m.S.Save();
        Log.W("mods: " + (w.Wrote ? "written into user_settings.json: " : "nothing to write (already so): ") + string.Join(", ", w.What));
        return w;
    }
    // before an Expanded start (PrepareStart: atPlay) and when the window opens: the first-start defaults, then whatever
    // waits. Never stops a start: a refused write is returned as `notice` (the window shows it), the queue stays for the
    // next try
    // the Hidden mods (the Expanded Workshop item): subscribed whenever they are not and no request waits; never an
    // unsubscribe (a "subscribe" over a waiting unsubscribe: nothing in the launcher writes one for them)
    public static List<string> KeepHidden(Manager m) {
        var r = new List<string>();
        foreach (var mv in Read(m).Mods.Where(x => x.Mod.Hidden)) {
            if (mv.Subscribed || mv.Request == Subscribe) continue;
            Enqueue(m.S, mv.Mod.Id, Subscribe); r.Add(mv.Mod.Name);
        }
        if (r.Count > 0) { m.S.Save(); Log.W("mods: kept subscribed (no row): subscribe " + string.Join(", ", r)); }
        return r;
    }
    public static void BeforeStart(Manager m, out string notice, bool atPlay = false) {
        notice = null;
        try { OfferDefaults(m); KeepHidden(m); Flush(m, atPlay); }
        catch (GuardException) { throw; }
        catch (Exception e) {
            notice = L.F("mods.not_written", "Your Mods choices could not be written into the game's settings: {0}", e.Message);
            Log.W("mods: not written: " + e.Message);
        }
    }
}

}
