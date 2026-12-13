# The "256k objects" load crash (Discord game-help, 2026-12-11)

## The report
A player's save crashed right after loading; a helper in the user's Discord loaded it too, got the same crash, and
explained it as: the save had 255,866 data-model objects, the game adds a few hundred right after the load, that pushes
an internal list over its ~256k limit, the list rebuilds in the middle of the load and the game crashes ("about 0.5 %
chance in a normal save", "larger saves are a bit higher risk"). Nobody posted a crash dump or log.

## What the engine really does (decompile r43, read only; full notes: shared notes `load_crash_256k.md`)
- The container is real: `dm::Store::objects_` at store+0x10C0, a sparsepp `sparse_hash_map<ObjectId, dm::Object*>`
  (server store and every client store). Insert 0x3EED00 -> resize check 0x42A440: it rebuilds when
  `deleted + live + 1 > threshold`, threshold = 0.5 x buckets (power of two). At 2^19 buckets that is 262,144 entries.
  Erased objects stay as deleted markers until the next rebuild, so they count too.
- But a rebuild is routine and safe as far as the code shows: every save over 131,072 objects already rebuilds this
  map inside `Store::Load` (0x408D60 / 0x40B640), our 1.43 M-object 200 save rebuilds it several times while loading,
  and no load step keeps a pointer or a loop into the map across an insert (`GameLoaded` / `ScriptHost::LoadGame`
  walk other maps; `PushStoreState` 0x40D830 / 0x4D10B0 and `GetObjects` 0x407580 copy the ids first;
  `RegisterObject` 0x40EF10 uses its slot before any callback; the client receiver only copies `Object*`s).
- A 255,866-object save has 6,278 entries of room, not "a few hundred". And a deterministic rebuild would crash the
  same save every time, not 0.5 % of loads.
- So the map rebuild is **not shown** to be the cause. No hook for it (a pre-grow after `Store::Load` is designed in
  the notes, option A, but it would fix a bug nobody has shown).

## A better fit: the shared libjson node race (fixed in Expanded since 11-16, `json_fix=1`)
Our own base-game benchmark run crashed the same way today (`runs\20261211_122956`, 100 save, every fix off,
`json_fix=0`): 0xC0000374 heap corruption **4 s after "Changed UI Screen after load"**, i.e. right after the save
loaded. The stack: ntdll's heap check <- `_free_base` <- libjson `jsonChildren::deleteAll` 0x154D970 /
`internalJSONNode::push_back` 0x153BBC0 <- a luabind callback (`Func_impl` 0x1121CA0) <- `deferred resolve`
0xD07290. That is the base-game bug found on 11-16 (docs\ui_stuck_bug.md): the Lua -> JSON converter hands out shared,
function-static libjson nodes (empty object / array, true, false, ...) whose reference count is changed without a lock
from more than one thread; a lost update frees a shared node while it is still in use -> heap corruption, at random,
most likely when a lot of Lua data is turned into JSON at once (right after a load the UI asks for everything; bigger
towns send more). Expanded pins those nodes (`json_fix`, on by default; the "UI stuck" fix), so Expanded players should
not hit it.

## What would settle it
The player's crash dump (`%LOCALAPPDATA%\CrashDumps\Stonehearth.exe.*.dmp`) or `stonehearth.log`: a stack in libjson
(0x153xxxx-0x154xxxx) = the race above; a stack in 0x42A440 / 0x3EED00 / 0x40EF10 / 0x429740 = the map after all. Also
whether the save loads with Stonehearth Expanded (json_fix on).
