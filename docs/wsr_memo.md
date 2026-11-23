# wsr_memo: memo of an entity's region in world space (2026-11-22, branch `wsr-memo`)

The coordinator's task (user: "research and test please"): trade a little RAM for server speed, with an exact memo.
Source: `memory_levers.md` lever 1.
- `FUN_180696C70` rebuilds an entity's region in world space on every call: 1.45 % of the server thread incl in
  `survey_prof_200` (run 20261121_214051).
- It is the biggest allocator of 256 B - 1 KB blocks (`cpu_candidates.md` §2).

Status: built, offline test passed. In-game verify and timing runs pending.

## What the function does (decompile, engine 1.1.0.949)
`FUN_180696C70(Region* out, const Region* in, shared_ptr<Entity> entity)`. The entity is passed by value; the callee
releases it.
1. `Entity::GetMobCached` (0x6262C0) gets the mob. With no mob, `out = copy of in` (copy constructor 0x2EC220).
2. `FUN_180ACAC50(mob, xf, parentSp)` gives the world transform. It recurses up the parent chain:
   - parent = the weak_ptr at `mob+0x190`;
   - local position `mob+0x1F8` (3 doubles);
   - orientation quaternion `mob+0x210`;
   - each level is composed with its parent's (position rotated by the parent's quaternion, quaternions multiplied).

   The 0x50-byte result holds position (+0), quaternion (+0x18) and a third vector (+0x38) that 0x696C70 does not read.
3. The position is rounded to int (0x35FCC0). The quaternion's angle (0x364DB0) is rounded to a multiple of 90
   degrees.
4. If the model origin `mob+0x1C0` (3 doubles) is not zero, it is rotated by the quaternion and subtracted from the
   position, after the engine's -0.5 / 0 / -0.5 offset.
5. `out = in.rotated(angle).translated(pos)`, or only `translated` at angle 0.
   - `translated` (0x347820) copies the input's header (churn, tag) and cubes to a temporary, translates it in place
     (`translate` 0x347060 only adds the offset; it asserts on the read-only flag, touches no header field or global),
     copies it to `out` and sets `out`'s read-only flag to 0.
   - That is 2 allocations per call, 3 when rotated.

**So the answer is a pure function of three inputs:** the input region's header + cubes, the 0x38 bytes of position +
quaternion from 0xACAC50, and the 0x18 bytes of model origin. The constants (pi, the zero vector) do not change.

Region<double,3> layout:

| offset | field |
|---|---|
| +0 | churn (u32) |
| +4 | tag (u32) |
| +8 | `vector<Cube<double,3>>` (begin, end, cap; 0x38 bytes a cube) |
| +0x20 | not written by these paths |
| +0x28 | read-only flag |

**Callers:**
- `0x698B10` (twice), the "entity region in world" helper used e.g. by `SpatialCacheFiller::Work`;
- `str_movement_helpers_b2b420` (twice);
- `DestinationTracker` vfunc_5 (phys);
- a CollisionTracker lambda;
- two `std::function` lambdas (Region, Point);
- `unref_dfe650`;
- `0x64FF80`.

## The memo (`wsr_memo.h`, logic in `wsr_memo_core.h`)
- **Slots:** 16,384, direct-mapped by (entity pointer, input region pointer).
- **Hit:** the slot's entity and input pointer equal, and the input header + cubes, the world transform's 0x38 bytes and
  the model origin all byte-equal to the call that filled the slot.
  - The memo calls 0x6262C0 and 0xACAC50 itself to get the transform and origin. They are the engine's own functions,
    so the key is exactly what the original would compute.
  - On a hit it builds `out` with the engine's copy constructor 0x2EC220 (header, cubes, flag 0: what `translated`
    writes) and releases the entity shared_ptr as the original does.
- **No invalidation events are needed.** A moved, rotated or re-parented entity or ancestor, an edited region (even
  with an unchanged churn), a new origin, a removed mob, or an entity freed and its address reused: each shows up in
  the bytes compared on every call.
- **Miss:** the engine builds the answer, and the slot keeps copies of the input and answer (`operator=` 0xBA4D50) plus
  the key bytes.
- **Not memoized:**
  - empty input regions and inputs or answers over 64 cubes;
  - entities without a mob;
  - calls off the server thread or nested inside another hooked call.
- **RAM:**
  - the slot array, 16384 x ~0.25 KB = ~4 MB;
  - the cube vectors the slots hold. A slot keeps the largest capacity it ever had, because engine-allocated vectors are
    never freed from the hook. That is capped at 64 MB: past it, misses are not stored.
- **Cost of a hit:** the chain walk (0x6262C0 + 0xACAC50) + compare + one copy. That saves the angle math, the origin
  rotation, the rotate, and one or two of the allocations. The chain walk and one allocation remain. A miss costs one
  extra chain walk.
- **`wsr_memo=2` (verify):** every would-be hit also runs the engine. The memo compares its slot with the engine's
  answer (header, cubes, flag 0) and keeps the engine's answer; a mismatch empties that slot.
- **hook.log, every minute:** calls per tick, hits, misses by reason, straight-to-engine counts, verify compared /
  mismatches, sampled µs per call (hit / miss / engine-only), slots used, cubes held, capacity MB. summary.txt carries
  `wsr_*` rows.

## Offline test (`native\test\wsr_memo_test.cpp`)
- **Setup:** a fake engine with the real Region layout, mobs with an origin at `+0x1C0`, parent chains, a world-transform
  fake, and a reference 0x696C70 that is, like the real one, a pure function of (region, transform, origin). The
  shared_ptr use counts are tracked.
- **Ops between calls:**
  - edit a region in place, with the churn bumped or not;
  - move or rotate an entity;
  - move a parent;
  - re-parent;
  - change the origin;
  - drop or add the mob;
  - free an entity and reuse its address;
  - give a region new content.
- **Result, 400,000 calls per mode, seeds 12345 and 777:**
  - mode 1: every result identical to the reference, ~46 % hits;
  - mode 2: ~187 k verified hits, 0 mismatches;
  - use counts balanced and the slot accounting consistent after every call.

## In-game plan (game slot via the coordinator, copies of saves only)
1. `wsr_verify_200`: `-Set "wsr_memo=2"`, 200 save, 1x, 15 min. Pass = hook.log "verify N compared, 0 mismatches"
   with N large, 0 asserts.
2. The same at 4x (`-Speed 4`).
3. Timing: `-Set "wsr_memo=1"` with `bench_run -Playtest` (segment-heap exe) vs main.
   - Read ms/tick (`tick_ms/t`, `server_busy_ms/t`), 4x ticks/s, RAM (`private_mb` at 5 / 10 / 15 min, plus the logged
     capacity), and hit / miss µs per call from hook.log.
   - The 0x696C70 incl row with `native_prof=2`, if a profile slot is free.

## Bug found in the first in-game verify (2026-11-22, fixed in the next commit)
**What happened:** `wsr_verify_200` and `wsr_verify4x_200` (runs 20261122_121922 / _121956) crashed ~5 s after the save
loaded:
- an access violation at stonehearthd+0x664486 (a component-callback lambda) in one;
- another at +0x639532 in the other.

Two unrelated crash sites mean memory corruption.

**Cause:**
- 0xACAC50's third parameter is a **weak_ptr** to the parent. 0x696C70 drops it with the weak count only (`+0xC`, then
  vtbl[1] at 0).
- The memo released it as a shared_ptr (use count `+8`), so every call took a strong reference from the parent entity.
  Entities were freed while still in use.
- The offline test did not see it: its fake transform returned no parent reference.

**Fix:**
- `WsrApi.wrelease` (weak release) for the parent.
- The test now gives every control block separate use and weak counts, and its fake transform returns the parent as a
  weak reference. After every call the sum of all uses and all weaks must be unchanged.
- With the old release (`wsr_memo_test.exe 200000 12345 oldbug`) the test fails at op 308: "uses 0 -> -1, weaks
  0 -> 1".
- With the fix: 400,000 calls x 2 modes x 2 seeds pass, ~46 % hits, 0 verify mismatches.

**Other references in the hit path**, checked against the decompile:
- the mob from 0x6262C0 is a shared_ptr (full release);
- the entity argument is a shared_ptr (full release, as 0x696C70's last block).

**Main and the beta were not affected:** wsr_memo defaults to 0 and `wsr_install` returns before hooking.
