# Leftover animals: despawn for hunt spawns, released pets and freed trap critters

Status: design + on by default implementation (`mods\stonehearth_expanded_bugfix` guard `animal_despawn`, off by default until the user's
play test). Branch `animal-despawn`. Reference: the user's own mod `hunting_for_all_v2` (steam_uploads, read-only copy in
scratch), whose despawn part is one line: every animal a game-master mission creates for npc player `animals` gets the
stock buff `stonehearth:buffs:despawn:after_day`. Its archer part is not used. No AOC code (AOC's V-502 "Northern
Alliance animals leave" is listed in `aoc_vanilla_bugs.md` section 3 as an AOC trade-off; this is the user's own design,
built from the stock files and the user's mod; the guard stands down when AOC is installed).

Not touched: animals that spawn naturally in the world (world generation / landmarks / biome spawns). They are never
tagged; the only animals that can get a tag are the three cases below.

## 1. What stock already has (the despawn chain)

| piece | file | what it does |
|---|---|---|
| `stonehearth:buffs:despawn:after_day` | `data/buffs/despawn/despawn_after_day_buff.json` | neutral, invisible, `persistent: true`, `duration: 24h`; script `add_buff_on_expire` |
| `add_buff_on_expire` | `data/buffs/scripts/add_buff_on_expire.lua` | when the buff ends because its time ran out (`is_duration_expired`, not when removed), adds `buff_added_on_expire` = `stonehearth:buffs:despawn` |
| `stonehearth:buffs:despawn` | `data/buffs/despawn/despawn_buff.json` | invisible debuff, no duration, injects the AI action `stonehearth:actions:trapping:despawn` |
| despawn action | `ai/actions/trapping/despawn_action.lua` | does `stonehearth:idle:bored` at priority 1 (all other bored actions are 0): the first time the animal is idle it runs `stonehearth:destroy_entity` where it stands |

Save behaviour (checked in `components/buffs/buff.lua` and ACE's `ace_buff.lua` / `ace_buffs_component.lua`): both buffs
are saved with the entity; only buffs with `persistent: false` are dropped at load, and neither despawn buff says so.
The 24 h timer resumes from the saved `expire_time`; the injected despawn action is re-created at load. ACE keeps the
expiry flag (`_removed_due_to_expiration`), so the chain works under ACE too.

Users of the chain today: released pets (`pet_component.lua:121`), animals freed from a pasture
(`shepherded_animal_component.lua:83`), animals made for a pasture until claimed (`create_animal_for_pasture.lua:98`),
trapping critters (plain `despawn` at once, `trapping_grounds_component.lua:580`), ACE's Bluebell sheep, and the user's
`cy_expedition` (plain `despawn` on citizens returning from an expedition; must keep working).

## 2. The three cases

### Case 1: hunt animals (Northern Alliance hunting campaign and its add-ons)

- **Source.** NA `data/gm/campaigns/hunting` (arc `migratory_animals`, NA kingdom only): a generator every 24-30 h,
  3 in 4 times one of 11 encounters (`*_hunt` = mission role `spawn_enemies`, `hungry_*_raid` = `raid_crops`), each
  spawning 1-10 animals 120-180 blocks out, as an npc party of player `animals` (ACE adds a combat leash of 50 at the
  spawn point and its own `duck_hunt` / `hungry_woodchuck_raid` to the same campaign). After 7 days a `wait` encounter
  destroys the tree; `CreateMission:destroy` -> mission `destroy`, and stock `mission.lua` says "Party stays in the
  world on destroy". Members get `raid_timeout_minutes` attributes, but only thieves and wolf riders carry the
  `raid_timeout_observer` that reads them. Crop raiders that reach a field smash one item and `depart_visible_area`
  (walk out, puff, destroyed); `spawn_enemies` hunt animals get no orders at all, so **every hunt animal that is not
  hunted stays for good.** The same pattern (npc `animals`, members made by `create_citizens`) is used by the Workshop
  `hunter` mod's hunts (The Hunter, 2232330782, in the benchmark saves: `script` encounters running its
  `wild_game_spawn_script.lua`) and by the user's `hunting_for_all_v2` (ASC / RC kingdoms).
- **Tag (at spawn).** `game_master_lib.create_citizens` (stock `lib/game_master/game_master_lib.lua:235-364`, the one
  call every mission uses to make its members) is wrapped: when `ctx.npc_player_id == 'animals'`, each member that has
  neither despawn buff gets `stonehearth:buffs:despawn:after_day` - the user's mod's rule. **Not tagged: the citizens
  of a `create_camp` encounter** (G1, the user 2026-11-26; the type is read from `ctx.encounter`'s saved info,
  `encounter.lua:153-155`). Recheck 2026-11-26 over stock, ACE 0.9.6.21b and all 54 Workshop mods on this machine
  (`npc_player_id` with any spacing; the first grep missed tab-indented JSON): 2 `create_mission` and 9 `script`
  encounters make `animals` members (hunts), and one `create_camp`: **care_cats** (Workshop 2976091472, Felines town
  progression) `spawn_lost_pit`. Its `little_rabbit` marks the lost pit; the next letter
  (`dialog_retrieve_dragon_treasure`) zooms to it, and care_cats removes it itself after 72 h
  (`wait_to_despawn_little_rabbit`, `destroy_little_rabbit`). With the tag it could go after about 24 h, and a destroyed
  zoom target takes an unopened letter off the board (`bulletin.lua:119-126`), so the quest line (dragon treasure, then
  the Amberstone pedestal) stalled with a 1-day window instead of 3. Camp citizens are in no party, so the old-save pass
  (section 4) never touched them. With `hunting_for_all_v2` installed both tag: that mod wraps outside
  ours (it applies after ACE) and adds a second stack; harmless, because `radiant.entities.remove_buff` removes all
  stacks unless told otherwise (`entities.lua:814-821`), which is how taming and pasturing call it.
- **Despawn.** 24 game hours after spawning, at the animal's next idle moment (the stock chain, with the guard in
  section 3). A hunt lasts for the 2 h bulletin plus whatever the hunters need; 24 h is the user's choice in their mod.

### Case 2: released pets

- **Source.** `PetComponent:release_pet` (stock `components/pet/pet_component.lua:93-125`; ACE wraps it and calls it):
  the Release command (`call_handlers/unit_control/pet_call_handler.lua`), the owner's death or removal
  (`pet_owner_component.lua` `release_all_pets`, `PetComponent:destroy`).
- **Tag.** Stock already adds `despawn:after_day` here (line 121), so released pets are tagged at release time in stock
  and need no new tag.
- **Holes fixed.**
  1. A pet that still carries the plain `despawn` buff vanishes. `convert_to_pet` and `claim_animal_for_pasture` remove
     only `despawn:after_day` (one stack). A released pet that is re-tamed or claimed for a pasture after its 24 h, and a
     trap critter that was trapped after a save/load (case 3, hole 2) and then tamed, keep the plain buff and are
     destroyed at their next idle - from the player's home or pasture. The benchmark 100 save holds such a critter
     (`snared` + `despawn` in one buff list). Fix: `convert_to_pet` (stock `pet_component.lua:60-91`) also removes every
     stack of both despawn buffs, and the despawn guard (section 3) never despawns an owned or pastured animal.
  2. Released pets otherwise despawn as stock intends; the in-game census (section 6) checks that none pile up.

### Case 3: trap critters that run free

- **Source.** `TrappingGroundsComponent:_create_critter` (stock `trapping_grounds_component.lua:576-584`; ACE keeps it)
  makes a critter of player `critters` (the only place that player id is set) with the plain `despawn` buff, and a
  `try_steal_bait` task. Stock outcomes: trapped -> listener removes `despawn` (line 549), then the trapper kills or
  tames it; stole the bait and got away -> task done -> destroyed next game loop; idle -> despawned.
- **Holes fixed.**
  1. **Freed from a trap with no tag (the leftovers).** `BaitTrapComponent:release` (stock
     `components/trapping/bait_trap_component.lua:125-145`) puts the caught critter back in the world. It is called when
     the trapping zone is removed or changes owner (`_destroy_traps`), when the trap itself is killed (`kill_event`), and
     when a trap with a catch is re-armed. The critter lost its `despawn` buff when it was caught, so from then on it
     roams as player `critters` for good. Fix (tag at release): after stock's release, a freed critter that is still
     player `critters` (a tamed one belongs to the player by then: `_tame_target` converts it before releasing) and
     has no despawn buff gets the plain `stonehearth:buffs:despawn` - the stock tag for trapping critters - so it
     despawns at its first idle moment, like one that got away with the bait.
  2. **Save/load loses the tracking.** Stock never fills `_sv.critters` (the BUG comment at line 502), so after a load
     the trapped-listener is gone: a critter caught later keeps `despawn` (handled by case 2 fix 1 and the guard: it is
     not despawned while in the trap, and the buff goes when it is tamed). An un-caught critter keeps its saved
     `despawn` buff and despawns at its first idle, as stock intends; nothing more is needed.

## 3. When an animal despawns (the guard)

The stock despawn action (`despawn_action.lua:14-16`, `start_thinking`) gets a check before `set_think_output`. For an
**animal** (an entity of player `animals` / `critters`, or with a pet component, or wearing a pasture tag) it does not
offer to despawn while:
- it is a pet (`stonehearth:pet` with `is_pet()`);
- it wears a pasture tag (`stonehearth:pasture_equipment:tag`: in a pasture or trailing a shepherd);
- it is not directly in the world (parent is not the root entity: in a trap, carried, mounted);
- it has a combat target (`stonehearth.combat:get_primary_target`);
- a town task is requested on it (G2, the user 2026-11-26: stock `TaskTrackerComponent:has_any_task`,
  `task_tracker_component.lua:128-130`). That is how a hunt mark works: ACE's `stonehearth_ace:hunt` and The Hunter's
  `hunter:hunt_animal` (its box hunt, and the auto-mark for animals spawned near a hunting camp) both go through
  `request_task`. So a marked animal stays until it is hunted or the mark is cancelled. Without this the mark was
  simply lost (the task tracker's destroy cancels the town task, so nothing was left behind).
Then the other bored actions run as usual and the check repeats at the next idle moment. Non-animals (the user's
`cy_expedition` returning citizens, anything else that uses the buff) run stock unchanged. "In combat" and "fleeing"
need no check: the action only runs when the animal is idle. Deliberately **not** "owned by a player": pasture animals
keep the player's id when freed (`shepherd_pasture_component.lua:250` sets it, `free_animal` never resets it) and so do
animals made for a pasture until a shepherd claims them (`create_animal_for_pasture.lua:106`); stock gives both
`despawn:after_day` on purpose, and they must still go.

Not done, and why:
- **Out of the player's view.** The server has no camera. Stock's only notion is the explored region
  (`depart_visible_area`: walk beyond it, puff, destroy, with an in-place fallback after 1 day); late in a game the
  explored region covers most of the map, so the walk often fails or takes a day, and the fallback is the same
  in-place despawn. The user's mod uses the in-place despawn; so do we.
- **Never while a hunter is walking at it.** Who targets an idle animal is not cheap to know; an animal gets at least
  24 h (hunts) before it can go, and a hunter whose target disappears simply drops the task (stock behaviour for
  released pets today). A marked animal is held (G2 above); an unmarked one a hunter picked on its own is not.

Hunter and pet mods (check 2026-11-26, beta 2 question D5): The Hunter's daily hunts are tagged as designed; its
`cleanup_*` encounters are only 4-day timers on a hunt counter and its weekly hunts are dispatch quests, so neither
depends on the animals. `cy_hunter_changes` adds the same `despawn:after_day` to those animals (a second stack,
harmless) and to a released dog companion. The dog companion is a pet while owned (held); `cy_pet_expansion` and
`mammoths_friends` animals are not mission or party members, so they are untouched. The trapping mods (cm,
serene_league, swamp_goblins) only add trapping-ground data for stock traps.

## 4. Saves

- Everything we add is a stock buff on the entity, saved and restored by stock code. No datastore, no saved data of
  ours; removing the fix leaves only stock buffs, which stock handles the same way (minus the guard).
- **Existing leftovers in old saves are cleaned up too, on by default since 2026-11-22** (the user approved it; before
  that they were left alone by the rule never to auto-delete save content without asking; `= false` turns it off). With `animal_despawn` on, the load logs a count of untagged hunt animals (members of `animals` npc parties).
  `mods.stonehearth_expanded_bugfix.animal_despawn_old_saves` (on by default since 2026-11-22, user; `= false` reports only) tags them at load with `despawn:after_day` (they go
  24 h later, by the same path), and tags free trap critters (player `critters`, in the world, not owned) with the
  plain `despawn`. The save file changes only when the player saves; the previous save stays as it was. Caveat
  written down: saves from before the `animals` player id existed used `critters` for wild animals
  (`lib/player/relations.lua:19`); in such a save the trap-critter cleanup would also tag wild animals, which is one
  more reason it is opt-in.

## 5. Switches (`user_settings.json`, `mods.stonehearth_expanded_bugfix.*`)

| key | default | effect |
|---|---|---|
| `animal_despawn` | `false` | master switch (GAMEPLAY, on by default since 2026-11-22 (was opt-in until the user's play test)) |
| `animal_despawn_hunt` | `true` | case 1 tag (only with the master switch) |
| `animal_despawn_trap` | `true` | case 3 tag at release |
| `animal_despawn_pet` | `true` | case 2 fix 1 (`convert_to_pet` clears both despawn buffs) |
| `animal_despawn_guard` | `true` | section 3 check |
| `animal_despawn_old_saves` | `false` | tag the leftovers already in a save, at load |

Each part replaces a stock function only if it is exactly the stock 1.1.0.949 one (file + line span) and is applied
when the fix file loads (before ACE's monkey patching at `radiant:required_loaded`; radiant's listeners run in hash
order, so applying at `required_loaded` could see ACE's wrappers and stand down at random). ACE's own versions of
`create_citizens`, `convert_to_pet` and `release_pet` then wrap ours and call through; ACE replaces none of the four
functions. So nothing ACE-specific is needed and `stonehearth_expanded_ace` gets no change for this.

## 6. Cost and build-up (measured / estimated)

Estimate for an NA game in a temperate biome: the generator fires 0.89 times a day, 3 in 4 pick an encounter; 9 of
the 11 pass the biome check; the five hunt encounters that leave everything they spawn average 2.1 animals. So about
**0.6 hunt animals a day stay** if nobody hunts them, plus crop raiders that never reach a field: ~60 after 100 game
days, ~120 after 200. Each is a full AI entity (sight sensor, avoid-threat and combat-panic observers, wander paths)
in an npc party. Trap critters: up to one per armed trap each time a trapping zone is removed or changes owner.

Measured (in-game census, 2026-11-21, section 7): the long Northern Alliance save `1790780797310` (year 1005) held
**17 leftover hunt animals** next to 62 wild animals and 2 pets, so far fewer than the estimate (hunters take most, and
validate caps each hunt type at 2 open). The two benchmark saves (Serene League kingdom) hold none, because they have
no `animals` hunt parties. In the hour those 17 despawned, the server Lua heap fell 11 MB (703.0 -> 691.8 MB; garbage
collection moves it +-5 MB from hour to hour), so very roughly 0.3-0.7 MB per animal, plus each one's AI.
The world entity count fell by 19. Small next to the town; the point is that they never stop piling up.

## 7. Tests

Offline `tools\luarun\tests\animal_despawn_test.lua`, PASS on both Lua DLLs (`lua-5.1.5.original.dll`, ours). It loads
the real stock `game_master_lib.lua`, `bait_trap_component.lua`, `pet_component.lua`, `despawn_action.lua` and
`add_buff_on_expire.lua`, once stock and once patched; engine stand-ins keep a buff count per entity, expire
`despawn:after_day` after 24 game hours through the real on-expire script, and offer the injected action at an idle
moment the way `idle:bored` does.
- A hunt: 200 NA rabbit hunts - every member tagged once, otherwise the same calls as stock (placement, leash); alive at
  23 h, plain despawn at 24 h, held while it has a combat target, gone at the next idle; stock: still there after
  1,000 h; goblin npc / no ctx untouched; an animal stock already buffed (game-mode `add_buffs`) keeps one stack.
  G1: a `create_camp` encounter's `animals` citizen (care_cats' rabbit) is not tagged and is still there after 100 h,
  while `create_mission` and `script` hunts are tagged and gone.
- B trap: caught (stock trigger + the stock listener's strip) and freed: stock roams for good, patched gone at the next
  idle; tamed then released: no tag, stays; caught after a load: held in the trap, and once tamed stock's new pet
  vanishes while ours keeps it.
- C released pet: stock's 24 h path, same in both; re-tamed after the 24 h: stock vanishes, ours stays.
- D guard: pasture-tagged held (stock: vanishes); freed pasture animal and never-claimed pasture spawn (player-owned)
  still go after 24 h; cy_expedition's citizen (non-animal) despawns as stock even with a target; carried held.
  G2: an animal with a hunt mark (the real stock `task_tracker_component.lua` `has_any_task`) is held (stock: gone),
  and goes at the next idle once the mark is cleared.
- Mutations `no_camp_skip` and `no_task_hold` (third argument) each fail it.
- E old saves: report only when `animal_despawn_old_saves = false` (3 untagged of 4); on (the default since 2026-11-22) tags the 3 and the free critter, never the 5 wild
  animals, the trapped critter or the pet; census counts before and after.
- F one part off; AOC in the mod list; AOC's global showing up only at `required_loaded` turns every part into a plain
  pass-through to stock (the functions are not put back: ACE may have wrapped ours by then, and putting stock's back
  would drop ACE's wrapper); each moved stock function stops only its own part.
The other `stonehearth_expanded_bugfix` tests (clock_repair, cooldown_stall, death_effect_unplaced, missing_effect,
ai_destroyed_task_group, stale_target_drop) still pass with the new file.

In game (`tools\animal_despawn_game_test.ps1`, main's bake abc9713 with ACE; `animal_despawn = true`,
`animal_despawn_old_saves = true`, `animal_despawn_census = 1`, 1x):
- Run `20261121_060005`, NA save `1790780797310` (year 1005), 15 min = 27 game hours. All four parts applied at load
  (the stock spans match in the game and ACE wraps after us; the line shows twice because the server Lua starts twice
  on a load). Old-save line: 17 hunt animals tagged, 0 free critters (the one free critter already had stock's tag).
  Census: hunt 17 (17 tagged) for 24 game hours, then 0 at the 25th; the tagged critter there at load despawned in
  the first minute (`stonehearth:bitsy_ant`, player critters); 18 despawns in all; wild 62 -> 62, pets 2 -> 2; 0
  holds; 0 script errors from the patched files. One check marked FAIL, and it was the check that was wrong: it wanted
  no tagged critter at the end, but the trapping zone had spawned a new one (stock tags those at spawn). The check now
  counts the despawns of the ones there at load.
- Run `20261121_055443`, 100 save: all four parts applied, old-save line 0 / 0 (no leftovers in that save); the run
  stopped at the UI check (the script tried only DevTools port 1339; it now tries 1338, then 1339, like
  speed_cap_game_test.ps1).
- Census caveat: critters inside a trap are children of the trap, which the world query does not return, so "in traps"
  reads 0 (the NA save has 3-4 caught critters that still carry the plain despawn buff, i.e. caught after a load: the
  `pet` part covers them when they are tamed). Player-owned pasture animals have no line of their own (in the 100 save
  that is the 11 not listed).
- Not seen in game (offline only): a hunt spawn during a run (none fired in 27 game hours), a trap release, the guard
  holding an animal.
