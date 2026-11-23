// Known.cs - the stock Stonehearth 1.1.0.949 files the launcher manages (hashes from repo baseline\manifest_sha256.csv,
// checked against the live Steam install read-only 2026-11-21: all equal).
using System;
using System.Collections.Generic;

namespace ShExp {

public enum Kind { Exe, Replace, Smod }

public class Managed {
    public string Rel;       // relative to the game folder
    public long StockSize;
    public string StockSha;
    public Kind Kind;
    public string Mod;       // smods: "stonehearth" / "radiant"
}

public static class Known {
    public const uint EngineStamp = 0x5C33BC76, EngineImage = 0x3B31000;
    public const string EngineRel = @"x64\stonehearthd.dll";
    public const long EngineSize = 41815552;
    public const string EngineSha = "60FFD62E9E151ED4256C229FF50BC808CE61CB68396BCA591E9452527AD039EA";

    public static readonly Managed[] Files = {
        new Managed { Rel = @"x64\Stonehearth.exe",   StockSize = 1260544,   Kind = Kind.Exe,     StockSha = "A898EABBD1C0130A494F6C852C44BCE825831336E44D944AB3C57856AFC56E91" },
        new Managed { Rel = @"x64\lua-5.1.5.dll",     StockSize = 435712,    Kind = Kind.Replace, StockSha = "B1B1B7BDACF2C1590AB2E6D2B13D67D83C182C79AEADD04FD45678610ABB823C" },
        new Managed { Rel = @"x64\libeay32.dll",      StockSize = 2084864,   Kind = Kind.Replace, StockSha = "B7AA6B1E4981B6EAFA452A2E351A322F3E44666860AC65D19741D7C47C1614E3" },
        new Managed { Rel = @"x64\ssleay32.dll",      StockSize = 350208,    Kind = Kind.Replace, StockSha = "F1F9D015BB57B407ACF025BCA242A774FD1BC587F8EB531F13E13FEEE83AFCFA" },
        new Managed { Rel = @"mods\stonehearth.smod", StockSize = 615393226, Kind = Kind.Smod, Mod = "stonehearth", StockSha = "38B4726B75564586EC4BA473EB934D0284D42DA103CF911AA2D0DF3FCDFEE63E" },
        new Managed { Rel = @"mods\radiant.smod",     StockSize = 252379,    Kind = Kind.Smod, Mod = "radiant",     StockSha = "629C445B38AFC6CE0FFDCD99993F2D24B5F7B33470747671DB6A0F07937D9300" },
    };
    public static Managed ByRel(string rel) { foreach (var m in Files) if (string.Equals(m.Rel, rel, StringComparison.OrdinalIgnoreCase)) return m; return null; }
}

}
