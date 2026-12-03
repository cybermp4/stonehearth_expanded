# hook/ - the native parts

Everything here is C / C++ and runs inside the game process or next to it. How the parts fit together:
[ARCHITECTURE.md](../ARCHITECTURE.md).

| Folder / file | What it is | Build |
|---|---|---|
| `src/` | `stonehearth_expanded.dll`, the hook: patches the engine (`stonehearthd.dll`, build 1.1.0.949) in memory | `build.cmd` |
| `lua51/` | `lua-5.1.5.dll`, our rebuild of the game's Lua DLL; it loads the hook (`lua51/src/lradiant_hookload.c`) | `lua51\build_lua.cmd` |
| `uihost/` | `ShUiHost.exe`, the Modern interface (CEF 156 / Chromium 156) | `uihost\build_uihost.cmd` |
| `test/` | offline tests of the hook's logic, one program per feature, no game needed | `test\build_*.cmd` |
| `injector/` | developer tool: starts the developer copy of the game (`C:\Dev\Stonehearth` only) with a fresh hook build | `build.cmd` |
| `features.ini` | the developer defaults of the hook's switches (players get `packaging/features.player.ini`) | - |

Build output goes to `build/` (not in git). Needs Visual Studio 2026 (C++ desktop workload) and, in `third_party\`
next to the repository, mimalloc 3.6.1 (hook) and the CEF 156 binary distribution (UI host).

## Reading `src/`

- `stonehearth_expanded.cpp` is the core: the engine build check, `features.ini` loading, logging, the detour installer
  and most pathfinding and memory fixes. Sections start with `// ---- <name> (<switch>)`; start-up is under `// Init`.
- Each larger feature has its own header, included by the core: `server_phases.h`, `ui_remote.h`, `load_fixes.h`,
  `discord.h`, ... The first comment of every header says what it does and which switch turns it on.
- `*_core.h` files have no engine dependency; `test/` builds them into small offline test programs.
- Engine addresses (`0x77B4B0`) and names (`Simulation::ProcessJobs`) come from our reverse-engineering of build
  1.1.0.949. Every patch site is checked byte for byte before it is changed; a site that does not match is skipped.
