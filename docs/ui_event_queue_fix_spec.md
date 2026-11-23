# UI event queue bound: spec (HttpReactor events, `radiant:get_events`)

Finding (run `20261116_205635`): after the CEF renderer died (OOM, 21:24:56) the game process grew by about 1.6 GB in 4 min.
The allocations are queued `radiant_call_progress` events for the UI session, which no longer polls.

Build: stonehearthd.dll 1.1.0.949 x64, TimeDateStamp 0x5C33BC76. RVA = VA - 0x180000000.
Hook bytes were read read-only from `C:\Dev\Stonehearth\x64\stonehearthd.dll` through the section table, and they match Ghidra.

Markers: **[V]** = verified in disassembly or bytes; **[D]** = from the decompile; **[I]** = inferred.

## 1. The queue

### Push path [D]
1. A dm trace fires.
2. `TraceObjectRouter::PushObjectState` 0x181117EF0.
3. `ReactorDeferred::Notify` 0x180226B90 / 0x1802262E0. This calls every progress callback of the trace deferred, one per
   subscriber and call_id.
4. The string→JSON adapter 0x1801FAA90 parses the JSON text into a new libjson node. libjson parses lazily, so the node
   keeps the raw text.
5. The trace progress lambda (install_traces lambda 6515) → **0x1811032D0**. It takes two refs on the node, then calls
   **`HttpReactor::QueueCallEvent` 0x181104220** with `("radiant_call_progress", &node)`.
6. 0x181104220 builds `{ "call_id": N, "data": <node> }`.
   - Renaming the node to "data" (`JSONNode::set_name` 0x1802678E0 → `makeUnique` 0x1801B58F0 → clone 0x18153C800 /
     0x1815350D0) **deep-copies the node, including the full JSON text**. The refcount is ≥ 2 here, so this happens for
     every event.
   - This is the live heap in the finding.
7. Then **`HttpReactor::QueueEvent` 0x181108EA0**.

The second builder, **0x181104AE0**, has the same shape. It is used by the callbacks of ordinary deferred calls (done
0x181103370, progress, fail; created by `HttpReactor::Dispatch` 0x181105280). Its call_ids are deferred ids, a different
number space from the trace call_ids (`DAT_182400fe8`).

Other direct `QueueEvent` users: `Client` selection change, `"radiant_selection_changed"`, session `*(Client+0x180)`
(lambda 0679 at 0x1802376B0).

### Signatures (x64)

| function | signature | notes |
|---|---|---|
| `QueueCallEvent` 0x181104220 (also 0x181104AE0) | `void (Capture* rcx, const char* type rdx, JSONNode* payload r8)` | see Capture below. It **consumes** `*payload` and releases it at the end via 0x1801B3030 [D]. The caller (0x1811032D0) does not touch its slot afterwards, so a hook may take that ref and return without calling the original |
| `QueueEvent` 0x181108EA0 | `void (HttpReactor* rcx, u64 session rdx, const std::string* type r8, JSONNode* data r9)` | builds `{ "type": type, "data": data }` and appends it to the session's array; consumes `*r9` [D] |
| `GetEvents` 0x1811068F0 | `shared_ptr<ReactorDeferred>* (HttpReactor* rcx, out rdx, u64 session r8, r9 = name/request)` | called from Dispatch 0x181105280 for `fn=radiant:get_events` |
| `RemoveSession` 0x181108E40 | `void (HttpReactor* rcx, u64 session rdx)` | erases the session's map entry; called from 0x180219610 when a browser or billboard session goes away |

`Capture` (24 bytes) [D, matches the capture built in 0x181107D90]:

| offset | field |
|---|---|
| +0x00 | HttpReactor* |
| +0x08 | int32 call_id |
| +0x10 | u64 session |

### Container [V/D]
- `HttpReactor+0x08` is an MSVC `unordered_map<u64 session, JSONNode>` (FNV-1a over the 8 key bytes; find 0x110B9A0,
  insert 0x1103850).

  | offset | field |
  |---|---|
  | +0x10 | list head |
  | +0x18 | size |
  | +0x20 | buckets |
  | +0x38 | mask |

  | node offset | field |
  |---|---|
  | +0x10 | key |
  | +0x18 | `JSONNode` = `internalJSONNode*`: a JSON_ARRAY of events |

- **It is one queue per session.** The session key is the raw per-browser handle from the request (`*(req+0x48)` in
  0x180212400). The main UI uses `*(Client+0x180)`.
- Event element: `{ "type": "radiant_call_progress" | "radiant_call_done" | "radiant_call_fail" | "radiant_selection_changed" | ..., "data": { "call_id": N, "data": <payload> } }`.
- libjson facts [V]:
  - A `JSONNode` is just an 8-byte `internalJSONNode*`.
  - The refcount is a u64 at `internal+0x60`. It is non-atomic.
  - Release = 0x1801B3030(JSONNode*). json_fix already hooks it.

### Drain [D]
- `GetEvents` looks up the session.
- If the session is missing or its array is empty (0x18025C7E0), it **immediately** resolves the call with a new empty
  array: there is no long-poll hold.
- Otherwise it resolves with the queued array (0x180233540) and replaces the session's array with a new empty one
  (0x1801A85D0).
- `object.js` `_start_poll` re-polls in `.always()`, so a live UI drains at about one poll per client frame.

### Threading [D]
- Everything runs on the **client thread**:
  - HTTP requests run inside `Client::ProcessJobQueue` 0x18022B690;
  - traces fire in the client frame ("fire traces");
  - selection changes happen on the client thread.
- QueueEvent, GetEvents and RemoveSession take **no locks**.
- `ProcessJobQueue` holds the queue mutex `Client+0x1b0` only while popping a job, not while running it.

## 2. Design A: coalesce trace progress (recommended)

Only latest-state matters for traces, so apply this to **0x181104220 only** (trace callbacks). Do not touch 0x181104AE0:
ordinary calls may stream meaningful progress.

The design avoids editing libjson arrays in place. The hook keeps at most **one undelivered progress event in the queue
plus one held "latest" payload** per (session, call_id).

```
struct Key { u64 session; u32 call_id; };      // trace call_ids are unique per HttpReactor
struct St  { bool queued; u64 pending; /* internalJSONNode*, owned ref, 0 = none */ Capture cap; };
std::unordered_map<Key, St> g_ev;             // client thread only, no lock
```

### `QueueCallEvent` detour (0x181104220, stolen 7)
- If `rdx` == "radiant_call_progress":
  - When `!st.queued`: call the trampoline (the event is appended), then set `st.queued = true` and `st.cap = *rcx`.
  - When already queued: take the payload (`p = *r8; *r8 = 0;`). If `st.pending` exists, release it
    (`0x1801B3030(&st.pending)`). Then `st.pending = p` and return **without** calling the original.
- If the type is done or fail:
  - If `st.pending`: first call the trampoline with `(&st.cap, "radiant_call_progress", &st.pending)`. This consumes the
    ref; then clear pending.
  - Call the trampoline for the done/fail event, then erase `st`.
  - This keeps the order progress → done/fail for that call_id.
- Any other type: pass through.

### `GetEvents` detour (0x11068F0, stolen 7)
- **pre:** for every `st` of session `r8` that has `pending`, call the trampoline with
  `(&st.cap, "radiant_call_progress", &st.pending)`. It is appended **after** the older queued progress for that call_id,
  so the UI applies old then new and ends on the latest state. Then call the original, which drains everything.
- **post:** for every `st` of that session, set `queued = false`; erase entries that have neither queued nor pending.

### `RemoveSession` detour (0x1108E40, stolen 5)
- Release every pending ref for that session and erase its entries.
- Remember the session in a small "dead" set. From then on, `QueueCallEvent` (both builders) and `QueueEvent` for that
  session just release the payload and return.
- Without this, callbacks would re-create a never-drained queue for a closed billboard. QueueEvent creates missing
  session entries [D].

### Bound and verification
- Bound: per traced call_id at most 2 copies of its JSON (one queued, one pending). With ~3k traces at a few KB each, that
  is tens of MB instead of unbounded.
- Verify with counters: `ev_coalesced`, `ev_flushed_pending`, `ev_dead_session_drops`, live `g_ev.size()`, and pending
  bytes (optional).

## 3. Design B: stall cap (safety net, add on top of A)
- In the `GetEvents` pre-hook, record `lastPoll[session] = GetTickCount64()`. In the builders, count events per session
  since the last drain.
- If a session has not polled for **N = 30 s** and has more than **M = 20,000** events since the last drain:
  - Drop **progress** events from 0x181104AE0 (release the payload, return).
  - Trace progress is still handled by A (held as pending, never dropped).
  - Keep done, fail and selection events. They are bounded by the calls the UI made, and a dead UI makes none.
- What the UI sees on resume:
  - With A, every trace gets its latest state in the first poll after resuming → full recovery.
  - With B alone (dropping trace progress), traces whose objects never change again would stay stale.
  - So coalescing is required for correctness and the cap is only a backstop.
- If the renderer process is dead for good, nothing resumes. The bound only prevents the engine OOM.
- **[HYP]** A recreated browser would use a new session key; the old key stays dead.

## 4. Risks and how to avoid them
1. **Same call_id: progress vs done/fail.** Never hold a pending progress past a done/fail. Flush the pending progress
   first, then pass the done/fail through, then forget the key. After done/fail the deferred state is ≥ 2, so no further
   progress can arrive for that call_id [V, Notify requires state < 2].
2. **Different call_ids: ordering.** A delays a newer state until the next drain and appends it after other call_ids'
   events. For traces this does not matter: each `Tracer` handles its own call_id and `trace.js` re-expands from the latest
   JSON. Never apply A to 0x181104AE0 or to non-progress types.
3. **Ref ownership.**
   - The builders consume `*r8`. When you skip the original you own that ref: keep it as `pending` or release it.
   - When you call the trampoline with `&st.pending`, the callee consumes it; set `st.pending = 0` afterwards.
   - Never release from another thread. All of this is client-thread code.
4. **The capture struct** is read by value only: reactor, call_id, session. A copy on the hook's side is safe.
5. **Re-entrancy.** The GetEvents pre-hook calls the builder → QueueEvent → may insert the session entry. It runs before
   the original GetEvents looks the session up, and nothing else iterates the session map.
6. **The json_fix release hook** (0x1801B3030) stays in front. The payloads are client-thread nodes, so there is no
   cross-thread refcount race.
7. **Non-trace streams** (0x181104AE0 progress) under B: an unpolled session loses intermediate notifications.
   Acceptable for a dead or stalled UI only, which is why the N/M thresholds are high.
8. **In-place payload replacement inside the queued array** (alternative "A1") would also keep the original queue
   position, but it needs libjson `internalJSONNode` / `jsonChildren` layouts (children pointer offset, array element
   access), which are not verified. A as specified needs none of them.

## Hook table

| RVA | name | first 16 bytes | stolen | stolen instructions |
|---|---|---|---|---|
| 0x1104220 | `HttpReactor::QueueCallEvent` (trace cbs) | `48 8B C4 4C 89 40 18 48 89 48 08 55 56 57 41 54` | **7** | `mov rax,rsp`; `mov [rax+18h],r8` |
| 0x1104AE0 | `HttpReactor::QueueCallEvent2` (ordinary call cbs; only for B and dead sessions) | `48 8B C4 4C 89 40 18 48 89 48 08 55 56 57 41 54` | **7** | same |
| 0x11068F0 | `HttpReactor::GetEvents` | `48 8B C4 4C 89 40 18 48 89 50 10 55 56 57 41 54` | **7** | `mov rax,rsp`; `mov [rax+18h],r8` |
| 0x1108E40 | `HttpReactor::RemoveSession` | `48 89 5C 24 18 48 89 54 24 10 57 48 83 EC 20 48` | **5** | `mov [rsp+18h],rbx` |
| 0x1108EA0 | `HttpReactor::QueueEvent` (optional: dead-session filter for selection events) | `48 8B C4 4C 89 48 20 48 89 50 10 55 56 57 41 54` | **7** | `mov rax,rsp`; `mov [rax+20h],r9` |

None of the stolen instructions is RIP-relative. `mov rax,rsp` is fine because the trampoline is entered by a normal call.
