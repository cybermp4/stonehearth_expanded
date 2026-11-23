# "UI never loads after loading a save": root cause (2026-11-16)

**Symptom.** After loading a save, the world shows as an empty void, the main-menu music keeps playing, and the in-game UI never appears. The DOM stops at about 543–868 nodes instead of about 10k. A UI reload doesn't help. It is intermittent (4 of about 28 benchmark auto-loads) and happens with and without our hook features. The user reports it as a common bug in normal play.

## How the UI talks to the game [CONFIRMED]
- `radiant.call` / `call_obj` is a jQuery `$.ajax` POST to `/r/call/?fn=…` (`radiant.smod` `radiant/js/radiant/object.js` `_docall`, 60 s timeout).
- **Engine side:** `CefResourceHandler` → `rpc::HttpDeferred`. The response completes only when the game resolves the deferred (see `cef_usage_map.md`).
- **Server calls** reply `{"type":"radiant_call_deferred","call_id":N}`. The result arrives later in the long-poll `/r/call/?fn=radiant:get_events` (`_start_poll`) as `radiant_call_done` / `radiant_call_fail` events.
- **Silent failure modes in the poll loop:**
  - A batch that fails to parse is logged as `poll failed` and dropped.
  - A batch delivered as a string is dropped without a word (the developers' own TODO: "data is sometimes empty or the string '[]'").
- **UI startup has no error handling.**
  - `App.waitForGameLoad()` (stonehearth `ui/root/js/app.js` `_loadGameServices`) waits for 8 replies (population, jobs, catalog, bulletin board, presence, two data traces, `stonehearth.job get_all_job_data`).
  - The game screen then waits for `place_camp_if_needed_command` (ACE `ui/root/js/root_view.js`).
  - **Any one failed or lost reply leaves the UI stuck forever.**

## What we observed in stuck sessions [CONFIRMED live via DevTools]
- **Run 0812:** 7 of 8 replies arrived. `get_all_job_data` never did.
- **Run 103236:**
  - All 8 arrived, then the UI stalled at 868 nodes.
  - Client-handled calls worked (`get_config` in 2 ms).
  - `is_host_player_command` returned **broken JSON `{"is_host":,"id":"player_1"}`**, and later returned correctly.
  - Server-call results (`get_default_speed`, `get_game_speed_service`) never arrived; the direct `get_events` polls were empty.
  - The server loop was healthy (20 iterations/s, idle).
- **Run 105xxx (AB_door_r2):** `get_all_job_data` → **`{"error":"bad allocation"}`** (`std::bad_alloc` during Lua→JSON conversion), reproducible within the session.
- **Crash 10:39:29 (dump `baseline\runtime\crash_ab_door_1039`):**
  - Access violation in `memcpy`, called from `FUN_180C51500+0x749`, the Lua→JSON converter's object loop: `set_name(last_child(object), key)` (`FUN_1802678E0`) writing into a garbage node.
  - The first crash of the whole project (built-in profiler) was also inside this converter.

## Root cause [CONFIRMED by decompile; the race itself is inferred from the symptoms]
- **Shared constant nodes.** The Lua value → `JSONNode` lambda (`std::_Func_impl<lambda_662f07df…, JSONNode, luabind::object const&>` at `0x180C69920`) returns **shared function-static libjson nodes** for common values. The `internalJSONNode*` slots are:

  | RVA | Contents |
  |---|---|
  | `0x3960648` | `"userdata"` |
  | `0x3960658` | `"function"` |
  | `0x3960668` | **`true`** |
  | `0x3960678` | **`false`** |
  | `0x3960688`, `0x3960698` | null / other constants |
  | `0x39606A8` | empty array |
  | `0x39606B8` | empty object |

- **Unsafe counting.** Every use bumps the refcount at `internal+0x60` with a plain, non-atomic `+= 1`, e.g. `*(DAT_183960688 + 0x60) += 1` in `FUN_180C51500`. `JSONNode` release `FUN_1801B3030` decrements (`FUN_1801B3140`) and deletes the node at 0.
- **Both threads use it.** The converter runs on both the **client thread** (UI/trace JSON) and the **server thread** (call results). Concurrent conversions lose increments and decrements, so a shared node such as `true` is **freed while still referenced**. After that, every conversion that touches it reads freed or reused memory: empty booleans, `bad allocation` from garbage sizes, crashes, broken event batches. The UI then loses startup results and waits forever.
- **Why it clusters after loading:** both threads convert large volumes of JSON at the same time (game state, UI traces, startup calls).

## Fix (engine level, `json_fix=1`, on by default) [IMPLEMENTED, verification pending]
1. **Pin** the refcount of all 8 shared nodes at 2^40, so lost updates can never reach 0. This runs every server frame and every 64th `JSONNode` release on any thread, so the load phase is covered. It is semantically safe: libjson treats nodes with refcount > 1 as shared and copies them before modifying (copy-on-write).
2. **Never release them:** a hook on `FUN_1801B3030` skips the decrement and the delete when the node is one of the 8.
3. **Evidence counters** in `summary.txt`: `json_repins` (more than about 8 initial pins means a racing thread overwrote a pin, i.e. the race happened) and `json_static_releases_skipped`.

## Verification (2026-11-16 11:04–11:31) [MEASURED]

| | Loads | UI stuck | Crashed |
|---|---|---|---|
| Benchmark loads today without the fix | 24 | 4 (17%) | 2 |
| With `json_fix=1` (`jsonfix_load_1..8`, same save, same auto-load path) | 8 | **0** | **0** |

- All 8 shared nodes were pinned about 5 s after startup, each from refcount 1. `json_repins` = 8 per run (initial pins only).
- At the old rate, 8 clean loads happen by chance about 22% of the time, so this is promising but not yet proof. About 20 more clean loads would bring that under 1%.
- **Direct proof still to do:** a watch mode for `json_fix=0` that logs the shared nodes' refcounts and catches one reaching 0, or going negative, in a stuck session.

## Still open
- The converter's object loop dereferences `lua_tolstring(key)` without a NULL check: a crash on non-string, non-number keys. It is a separate latent bug; a fix would be a NULL-safe key in the hook.
- **Belt-and-braces UI fix:** startup calls could retry on fail/timeout (JS). Not needed if the engine fix holds.
- **Verification:** repeated auto-loads with `json_fix=1`, counting stuck UIs (baseline about 14%).
