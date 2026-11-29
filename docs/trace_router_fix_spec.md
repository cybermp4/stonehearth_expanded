# Trace-router leak fix: implementation spec (fix A + census)

Background: `docs\re_misc_growth.md` section 1. `TraceObjectRouter::RemoveTrace` erases its URI entry but never settles
the trace's `ReactorDeferred`. The HttpReactor pending map keeps a strong ref to that deferred, so it and its last JSON
string stay alive until the process exits.

Build: stonehearthd.dll 1.1.0.949 x64, TimeDateStamp 0x5C33BC76, SizeOfImage 0x03B31000 (verified in the file).
RVA = VA - 0x180000000.

Sources:
- Bytes were read from `C:\Dev\Stonehearth\x64\stonehearthd.dll` through the section table (read only). They match Ghidra.
- Instructions come from Ghidra headless, read-only (`PrintPrologue.java`, `InstrContext.java`).
- Layouts come from the decompile.

Address notation: values that start with `0x18` and have 9 hex digits are VAs (Ghidra names). All other values are RVAs.

Markers: **[V]** = verified in disassembly or bytes; **[D]** = read from the decompile; **[I]** = inferred.

## 0. Hook sites

| RVA | name | first 16 bytes | stolen | stolen instructions |
|---|---|---|---|---|
| 0x11194D0 | `TraceObjectRouter::RemoveTrace` (vtbl slot 2) | `4C 89 44 24 18 55 56 57 41 54 41 55 41 56 41 57` | **5** | `mov [rsp+18h],r8` |
| 0x1119250 | `TraceObjectRouter::InstallTrace` (vtbl slot 1, only for fix B) | `48 8B C4 55 57 41 54 41 56 41 57 48 8D 68 A1 48` | **5** | `mov rax,rsp` (3), `push rbp`, `push rdi` |
| 0x022B690 | `Client::ProcessJobQueue` ("process job queue", the "browser queue" step of the client frame) | `48 89 4C 24 08 53 56 57 41 54 41 56 41 57 48 81` | **5** | `mov [rsp+8],rcx` |
| 0x1107D90 | `HttpReactor::InstallTraces` (optional: capture the HttpReactor in rcx) | `48 8B C4 4C 89 48 20 4C 89 40 18 48 89 50 10 48` | **7** | `mov rax,rsp` (3), `mov [rax+20h],r9` (4) |

None of the stolen instructions is RIP-relative [V]. `mov rax,rsp` at 0x1119250 and 0x1107D90 is fine when the trampoline
is called normally: rax then points at the trampoline's return address, as it would at the real entry.

Functions to **call** (do not hook them):
- 0x022DCA0 `Deferred<string,string>::Reject`, first bytes `4C 8B DC 49 89 4B 08 53 56 57 41 54 41 55 41 56`.

Functions to **avoid calling**:
- 0x0232C70 `Deferred::Resolve(std::string)` takes its argument **by value**: the callee frees and clears it [D].
- 0x02338E0 `ReactorDeferred::Resolve(msg)` (`{ "success": "true", "msg": ... }`) has an unclear argument count.

TraceObjectRouter vtable [V]:
- RVA 0x1CBA700. Slot 0 → 0x110C430, the default `Call` (returns a null shared_ptr).
- Slot 1 → thunk 0x37803 → 0x1119250.
- Slot 2 → thunk 0x4999 → 0x11194D0.
- Slot 3 = 0.
- Patching slot 2 (runtime value = module base + RVA) is an alternative to the inline hook.
- The client **and** the server routers share this vtable.

## 1. Signatures

### RemoveTrace 0x11194D0 [V]
`shared_ptr<ReactorDeferred>* RemoveTrace(TraceObjectRouter* this /*rcx*/, shared_ptr<ReactorDeferred>* out /*rdx*/, const RemoveRequest* req /*r8*/)`

- The prologue keeps `RBX=rcx` (router), `R13=rdx` (out), `RSI=r8` (req), `R12=r8+0x18` (uri) and `R14=rcx+0x10` (map).
- r9 is not used. Passing it through with `gen4_t` is harmless.
- Returns `rax = out`. `out` receives a new, already-resolved "remove trace" deferred, or `{0,0}` when this router has no
  entry for the URI.
- Return the trampoline's rax unchanged and never touch `*out`.

RemoveRequest (built by the `radiant:remove_trace` handler 0x1801F24C0) [D]:

| offset | field |
|---|---|
| +0x00 | shared_ptr session (ptr, ctrl) |
| +0x10 | int32 call_id (`mov r8d,[rsi+10h]` [V]); 0 when JS sent null or undefined |
| +0x18 | std::string uri (32 bytes) [V] |

Caller chain on the client thread:
- `Client::ProcessJobQueue` 0x22B690 runs the posted browser jobs.
- → 0x180212400 → `HttpReactor::Dispatch` 0x181105280 → `CoreReactor::Call` 0x1810FF660 → the remove_trace lambda
  0x1801F24C0.
- → `CoreReactor::RemoveTrace` 0x181100A10 calls slot 2 on every router in `core+0x10..+0x18` (a vector of
  shared_ptr<Router>, stride 0x10).

### InstallTrace 0x1119250 [V]
`shared_ptr<ReactorDeferred>* InstallTrace(TraceObjectRouter* this /*rcx*/, shared_ptr<ReactorDeferred>* out /*rdx*/, const InstallRequest* req /*r8*/)`

- The prologue keeps `R14=rcx`, `RSI=rdx`, `R15=r8`.
- It first calls `FindLiveTrace` 0x1118390 with rcx, rdx and r8 unchanged.
- If the entry for the URI exists and its object is alive, it copies the existing deferred to `*out` and returns
  (0x111929E-0x11192A9). It does **not** record the new call_id.
- Otherwise it creates the deferred and calls `AddEntry` 0x1118510, which pushes `req+0x10` into the entry's call_id vector.
- Returns `rax = out`. Null means this router does not handle the URI, and `CoreReactor::InstallTrace` 0x11001C0 tries
  the next router (the first non-null result wins).

InstallRequest (built in 0x1107D90) [D]:

| offset | field |
|---|---|
| +0x00 | shared_ptr session |
| +0x10 | int32 call_id (`DAT_182400fe8++`) [V] |
| +0x18 | shared_ptr (null here, purpose unknown) |
| +0x28 | std::string uri [V] |
| +0x48 | std::string (empty here) |

## 2. The router's URI map (router+0x10) [V]

The container is an **MSVC `std::unordered_map<std::string, Entry>` with `std::hash<std::string>`**:
- The hash is 64-bit FNV-1a over the bytes: basis 0xcbf29ce484222325, prime 0x100000001b3.
- The engine code is find 0x111ADC0, equal_range 0x111A760, erase 0x111A960 and operator[] 0x1117600.

Map header, relative to the router:

| offset | field |
|---|---|
| +0x10 | max_load_factor (float + pad) |
| +0x18 | list head = sentinel node* (end) |
| +0x20 | **size** (number of URIs) |
| +0x28 / +0x30 / +0x38 | bucket vector begin / end / cap. 16 bytes per bucket = {node* lo, node* hi}; an empty bucket has lo == hi == head |
| +0x40 | mask (bucket count - 1) |
| +0x48 | bucket count |

Node (0x78 bytes, allocated by 0x1119D50) [D, V for the vector]:

| offset | field |
|---|---|
| +0x00 | next |
| +0x08 | prev (doubly linked, circular through the sentinel) |
| +0x10 | key `std::string` (data/SSO buffer +0x10, size +0x20, capacity +0x28; data = cap > 15 ? `*(char**)(n+0x10)` : `(char*)(n+0x10)`) |
| +0x30 / +0x38 | weak_ptr<dm::Object> (ptr, ctrl) |
| +0x40 / +0x48 | **shared_ptr<ReactorDeferred> (ptr, ctrl)**; sanity: `ptr == ctrl + 0x10` (make_shared) |
| +0x50 / +0x58 | shared_ptr<dm::Trace> |
| +0x60 / +0x68 / +0x70 | **vector<int32> call_ids** (first, last, end); count = (last - first) / 4 [V] |

Erase (0x111A960) unlinks the node, decrements size, then destroys the value (0x1801EBB20) and frees the key and node.
dm::Trace's destructor (0x1804FDF70) only destroys its std::functions; it fires no callbacks.

**Safe lookup without engine calls.** Read memory only. Both forms run on the client thread, the only writer of this map.
- **A. Full list walk.** Simplest, O(size). The size is a few thousand at most, and remove_trace calls are rare:
  ```
  head = *(u64*)(router+0x18); n = *(u64*)head; cap = *(u64*)(router+0x20) + 1;
  while (n != head && cap--) { if (key_eq(n+0x10, uri)) return n; n = *(u64*)n; }   // not found -> 0
  ```
- **B. Bucket walk.** This is exactly what 0x111ADC0 does:
  ```
  h = fnv1a64(uri_data, uri_size); i = h & *(u64*)(router+0x40);
  B = *(u64*)(router+0x28); lo = *(u64*)(B + i*16); hi = *(u64*)(B + i*16 + 8); head = *(u64*)(router+0x18);
  if (lo == head) return 0;  stop = *(u64*)hi;   // hi->next
  for (n = lo; n != stop; n = *(u64*)n) if (key_eq(n+0x10, uri)) return n;  return 0;
  ```
- `key_eq(a,b)`: `size(a) == size(b) && memcmp(data(a), data(b), size) == 0`. It uses the same MSVC string layout on
  both sides; the request's uri is at `req+0x18`.
- Put the walk in a plain function with `__try` (via `peek_u64_seh`). Keep the URI bytes in a stack buffer, or compare
  in place. No C++ objects with destructors.

## 3. ReactorDeferred fields and Reject [D unless marked]

`ReactorDeferred` (make_shared block: ctrl at -0x10, object at +0x00):

| offset | field |
|---|---|
| +0x00 | vtable |
| +0x08 | name std::string: `"[trace <call_id> <uri>]"` from 0x111C000 (data +0x08, size +0x18, cap +0x20) |
| +0x28 | int32 deferred id (`DAT_1823f3348++`); this is the HttpReactor pending-map key |
| +0x30 | **always** cbs (fired by Cleanup 0x180213AD0) |
| +0x48 | done cbs (fired by Resolve 0x180232C70) |
| +0x60 | progress cbs |
| +0x78 | **fail** cbs (fired by Reject) |
| +0x90 | std::string last progress or result (the leaked JSON) |
| +0xB0 | std::string error. The default is `{"error":"promise destroyed with no resolve or reject call"}` (valid JSON). It is a string, not a JSONNode |
| +0xD0 | uint32 **state**: 0 = waiting, 1 = notified (Notify sets 1), 2 = resolved, 3 = rejected |

Each callback vector is a `std::vector<std::function>` with 0x40-byte elements; the impl pointer is at element+0x38.
Reject, Resolve and Notify only act when `state <= 1` (`cmp dword [rcx+0D0h],1 ; ja` [V]).

**Reject 0x22DCA0**: `void Reject(Deferred* this /*rcx*/, const std::string* err /*rdx*/)` [V for the registers].
- If the state is 0 or 1: sets state = 3, copies `*err` into +0xB0 unless `err == this+0xB0`, then calls every fail cb
  with `err`. Finally Cleanup (0x180213AD0) fires the always cbs and destroys all four vectors.
- Otherwise it only logs "reject called in non-wait state!".
- It does **not** consume or free `*err`. The engine's own destructor calls it exactly as **`Reject(d, d+0xB0)`**; use
  that, it needs no string construction.
- Callbacks on an HTTP trace deferred: per subscriber, the fail cb queues `radiant_call_fail {call_id}` through
  `HttpReactor::QueueEvent` 0x1108EA0. JS ignores it, because `Tracer.removeTrace` already deleted
  `_pendingCalls[call_id]`. The always cb (lambda 98a8 → 0x1109F60) erases `HttpReactor+0x48[deferred id]`, which drops
  the leaking strong ref.
- **Lifetime hazard:** Cleanup is still iterating the always vector when that erase may drop the last strong ref.
  **The caller must hold its own strong ref across Reject.** The engine always does this.
- **Thread:** client thread only. The deferred's callbacks and the HttpReactor maps have no locks.
- **Inside RemoveTrace's caller context:**
  - Engine precedent: `ProtobufRouter::RemoveTrace` 0x110E520 settles its own trace deferred ("trace removed") inside the
    same `CoreReactor::RemoveTrace` loop. So firing deferred callbacks there is already engine behaviour.
  - Iterator check:
    - `HttpReactor::Dispatch` calls `CoreReactor::Call` before it touches +0x48 at all (operator[] comes afterwards and
      only for pending results).
    - The only bulk walker of such a map (0x110C9F0) runs on `Client+0x3a8`, a different reactor, and only on load or
      return to main menu.
    - `CoreReactor::RemoveTrace` iterates the router *vector*, which the callbacks never touch.
    - The router map entry is already erased when the original returns.
  - So no live iterator is invalidated. Deferring is still the more isolated choice (section 6).

## 4. shared_ptr control block (MSVC, `_Ref_count_base`) [V from engine code]
- Layout: +0x00 vtable, +0x08 `_Uses` (int32), +0x0C `_Weaks` (int32).
- vtbl[0] = `_Destroy` (destroys the object); vtbl[1] = `_Delete_this` (frees the block).
- Take a ref: `_InterlockedIncrement((long*)(ctrl+8))`. Only do this while the entry still holds one; it does during
  the pre-call.
- Release: `if (_InterlockedDecrement((long*)(ctrl+8)) == 0) { vt[0](ctrl); if (_InterlockedDecrement((long*)(ctrl+0xC)) == 0) vt[1](ctrl); }`,
  with `vt = *(void(***)(void*))ctrl`. This is exactly the engine's inlined pattern, for example in
  `TraceObjectRouter::vfunc_1`.

## 5. Census / runtime pointers
- **Client**: `rcx` of `Client::ProcessJobQueue` 0x22B690. It runs on the client thread whenever `Client+0x448 == 3`,
  and every HTTP job (install_traces, remove_trace, get_events) runs nested in it. Also record `GetCurrentThreadId()`
  there as the client thread id.
- **HttpReactor** = `*(u64*)(Client+0x398)` [D]. Cross-check it against `rcx` of 0x1107D90 if that is hooked.
- Pending map at HttpReactor+0x48 (same MSVC layout):

  | offset | field |
  |---|---|
  | +0x50 | list head |
  | **+0x58** | **size** |
  | +0x60 | buckets |
  | +0x78 | mask |

  Node: +0x10 uint32 key (the deferred id), +0x18 deferred ptr, +0x20 ctrl [D, from 0x1107D90 and 0x110DF00].
- **Client routers** = `*(u64*)(Client+0x3d8)` (store `Client+0x90`) and `*(u64*)(Client+0x3e8)` (store `Client+0x100`).
  They are created in 0x180223360 and may be recreated, so re-read them each time.
  - Sanity check: `*(u64*)router == base + 0x1CBA700`.
  - Size of each: `*(u64*)(router+0x20)`.
- **Server router** (exclude it) = `*(Simulation+0x1428)`, next to the server CoreReactor `*(Simulation+0x1418)`; it is
  created in 0x180773BE0. It runs on the server thread. Its deferreds are released correctly, because the server
  ProtobufReactor (0x111DA80) erases its own pending entry after RemoveTrace.
- **Census pass** (for example every 60 s, in the 0x22B690 post-call on the client thread):
  - Log the pending map size and both router sizes.
  - Walk the pending list and count deferreds whose name starts with `"[trace "` and whose state ≤ 1.
  - "Stranded" = such a deferred whose pointer is not at +0x40 of any entry in either client router. Build the set by
    walking both router lists.
  - Log 5 sample names. The name contains the URI, so you can see whether stranded entries are local-store objects.
  - Caveat: deferreds of traces forwarded to the server through a ProtobufRouter are alive but not in a TraceObjectRouter.
    They would be counted as stranded; the sample names tell you.

## 6. Risks and how to avoid them
1. **Server router shares the code.** Act only when `GetCurrentThreadId() == clientTid` **and** `router ==
   *(Client+0x3d8) || router == *(Client+0x3e8)`. Otherwise call straight through.
2. **Last ref dropped during Reject (use-after-free in Cleanup).** Always hold your own strong ref from the pre-call
   until after Reject returns.
3. **Shared deferred (reuse path, several call_ids on one entry).** The entry is erased only when its call_id vector
   becomes empty. An unregistered reuse subscriber (race (b) in re_misc_growth.md) then gets `radiant_call_fail`, where
   vanilla would have left it silently stale. It is acceptable; fix B (record reused call_ids in InstallTrace) removes
   the case. One deferred never belongs to two URIs: one entry has one deferred. A URI lives in only one router, but
   RemoveTrace is broadcast to all routers, so most calls are misses (pre-lookup finds nothing → do nothing).
4. **Already settled.** `PushObjectState` and `OnObjectDestroyed` may already have rejected the deferred. Check
   `state <= 1` right before Reject.
5. **Entry not erased** ("did not find callid", or other call_ids remain): do nothing and release your ref. Decide "erased"
   by a post-call lookup: the URI is not found, or the found node's +0x40 differs from the captured deferred.
6. **Re-entrancy.** Reject's callbacks only queue HTTP events and erase HttpReactor entries. A Lua subscriber's
   callbacks, if one exists, could reach CoreReactor. Neither touches the router map while the original is running,
   because we act post-call.
7. **Recommended: defer the Reject to the end of the current job batch.**
   - In the RemoveTrace detour, push `(d, ctrl)` with the ref held onto a client-thread-only vector.
   - In the **0x22B690 detour, after the trampoline returns**, drain it: `if state <= 1 → Reject(d, d+0xB0)`, then release.
   - This runs on the client thread, outside every HTTP job and outside the mutex at `Client+0x1b0`. Since remove_trace
     only arrives inside that function, the queue is drained in the same frame.
   - Items pushed from anywhere else wait for the next call.
   - Never release queued refs from DllMain or at exit.
8. Cost: two lookups per remove plus one census pass per minute. Use counters (`tr_fix_rejected`, `tr_fix_kept`,
   `tr_fix_already_settled`) for verification. The census should show the pending size tracking the router sizes after
   the fix.
