# Leftover animals: despawn for hunt spawns, released pets and freed trap critters

Status: design + on by default implementation (`mods\stonehearth_expanded_bugfix` guard `animal_despawn`, off by default until the user's
play test). Branch `animal-despawn`. Reference: the user's own mod `hunting_for_all_v2` (steam_uploads, read-only copy in
scratch), whose despawn part is one line: every animal a game-master mission creates for npc player `animals` gets the
stock buff `stonehearth:buffs:despawn:after_day`. Its archer part is not used. No AOC code (AOC's V-502 "Northern
Alliance animals leave" is listed in `aoc_vanilla_bugs.md` section 3 as an AOC trade-off; this is the user's own design,
built from the stock files and the user's mod). With AOC (aoc-best-of-2 (b), user rule 2026-12-05: a bug both mods fix ->
ours runs, AOC's twin off at runtime) every part goes in too: AOC has no twin of the trap / pet / guard parts, of
non-mission hunts or of anything in games without ACE. Its V-502 (ACE games) is the twin of the hunt part for ACE's
missions: at the first game loop (after AOC's install in either load order) the two mission role classes
(`spawn_enemies_mission`, `raid_crops_mission`) get ACE's own `Mission:_create_party` back where V-502's function holds
them (only the path of the file a function was defined in is read). V-502's RaidTimeoutObserver half (with V-1002,
another bug) stays. Only while the hunt part is in and the switch is on at that moment (else V-502 stays); not without
ACE; a role slot holding anything other than V-502 or ACE's function is left. Log lines: `animal_despawn: with AOC: ours
took Mission:_create_party back from AOC's V-502 ...`, or `animal_despawn: AOC's V-502 left in place (<why>)`.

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

Hunter and pet mods (check 2026-11-26, beta 2 question D5; Hunter Tweaks redone 2026-12-05): The Hunter's daily hunts
are tagged as designed; its `cleanup_*` encounters are only 4-day timers on a hunt counter and its weekly hunts are
dispatch quests, so neither depends on the animals. The user's Hunter Tweaks (`cy_hunter_changes`, Workshop
3761607718) adds the same `despawn:after_day` to those animals after The Hunter's spawn, from the lists stock
`register_entities` keeps in the hunt's ctx. Read from its files on 2026-12-05: with both mods each animal got the buff
twice (ref count 2; the expiry removes every stack, so no harm, but not one tag), and its loop skips a kind that spawned
ONE animal (`register_entities`, `game_master_lib.lua:498-536`, stores a lone member as the entity itself, not a list):
a lone boar, caribou, duck, fox, racoon or squirrel (6 of The Hunter's 9 hunts can spawn one) got no tag from it. Now
(section 8) ours stands down for the animals Hunter Tweaks tags and tags only the ones it leaves. A released dog
companion gets `despawn:after_day` from the base game's `release_pet` (and once more from Hunter Tweaks); ours adds
nothing there. The dog companion is a pet while owned (held); `cy_pet_expansion` and `mammoths_friends` animals are not
mission or party members, so they are untouched. The trapping mods (cm, serene_league, swamp_goblins) only add
trapping-ground data for stock traps.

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
| `animal_despawn` | `true` (defaults.json) | master switch (GAMEPLAY, on by default since 2026-11-22 (was opt-in until the user's play test)); since 2026-12-04 also the Settings row, read live (below) |
| `animal_despawn_hunt` | `true` | case 1 tag (only with the master switch) |
| `animal_despawn_trap` | `true` | case 3 tag at release |
| `animal_despawn_pet` | `true` | case 2 fix 1 (`convert_to_pet` clears both despawn buffs); also with the master switch off (below) |
| `animal_despawn_guard` | `true` | section 3 check; also with the master switch off (below) |
| `animal_despawn_old_saves` | `true` (since 2026-11-22) | tag the leftovers already in a save, at load (`false`: report only) |

**Settings row (user 2026-12-04: "the hunter changes we did for animal respawn should be a toggle too").** Settings >
Gameplay > "Stonehearth Expanded" > **"Leftover animals leave"**, On / Off, default On
(`mods\stonehearth_expanded_settings\ui\stonehearth_expanded_settings.js`, entry `animal_despawn`). It saves under the
master switch's own key `mods.stonehearth_expanded_bugfix.animal_despawn`, so there is one setting, not two: a value
written into `user_settings.json` by hand before the row existed is what the row shows (read with the server's switch
rule: `false` / `0` / `"off"` ... is Off, a word that is no switch value is the default), and the row's choice replaces
it on OK. The package default is in ONE place, `mods\stonehearth_expanded_bugfix\defaults.json` (`animal_despawn: true`,
baked as `stonehearth/stonehearth_expanded/defaults.json`), read by the server at load and by the page; unreadable:
on. The part switches (`animal_despawn_<part>`, `_old_saves`, `_census`) stay `user_settings.json`-only expert
switches under it. Row texts since 2026-12-05 (user: the hunter option "should be ours cy_hunter_changes"): the
tooltip names The Hunter's hunt animals, On reads "Recommended. Leftover animals leave, as with the Hunter Tweaks mod.
...", and with Hunter Tweaks installed (the page reads the loaded mod list) the row notes "Hunter Tweaks is installed and
tags The Hunter's hunt animals itself. This setting covers the rest."

**Applies at once (no reload).** Since 2026-12-04 the four parts are put in at load whatever the master switch says,
and the tagging wrappers read the switch at each call (`AD.active()`: applied, switch on). Off: the hunt and
trap wrappers pass straight through to stock (no new tags) and the old-save clean-up is skipped. On again: new hunt
animals and freed critters are tagged again. The old-save clean-up runs at `radiant:game_loaded` only while the switch
is on, so a player who turns it on mid-game gets the old leftovers tagged at the next load. In multiplayer the host's
setting counts (server side). The load line reads `animal_despawn: applied at load (<parts>); switch on|off (...)`.

**The pet clean-up and the guard ignore the switch (review 2026-12-04).** They act whenever they are put in (`AD.on`:
applied; the AOC backstop of the first version is gone since aoc-best-of-2 (b)). Animals tagged while the switch was on keep their buff when it is
turned off; with the two protections off as well (the first version), such an animal was left to stock's chain with
none of the holds: a tagged critter caught after a load and then tamed vanished as a new pet, and a tagged hunt animal
marked for a hunt vanished under the mark. That is worse than either setting. Our tags are stock's own buffs, so
ours and stock's cannot be told apart; both protections only ever keep an animal (a hold, or a buff taken off a new
pet), never remove one, so they cover every tagged animal. Animals already tagged that nothing holds still leave by
stock's own chain.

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
- F one part off; AOC in the mod list or its global showing up only at `required_loaded`: every part in and acting
  (since aoc-best-of-2 (b); before, AOC stood the guard down); each moved stock function stops only its own part.
- V (aoc-best-of-2 (b)) the V-502 take at the first game loop, ACE + AOC: both role slots get ACE's function back (AOC
  in the mod list or its global only); no AOC: no first-loop callback; AOC without ACE, V-502 absent, the switch off
  then, the hunt part off, ACE's function moved, another function in one slot: left as it is. Mutations `v502_any`,
  `v502_unswitched`, `v502_no_ace` each fail it.
- L the Settings toggle (2026-12-04): the "stock" side of the tagging checks (A, B's release) is a copy loaded with the
  switch OFF (wrappers in, hunt / trap passing through), and 50 hunts on it make exactly the calls of a copy where
  nothing is put in (buffs included). Each copy reads its own settings (its own environment), so on and off copies run
  side by side. Off mid-game: no new hunt / trap tag, an animal tagged before still leaves by stock's chain (the pet
  clean-up and the holds stay: see the review paragraph below); on again: all back; off at load then on: works without a reload;
  the switch words (`"off"`, `"0"`, `0`, `" Off "` / `"on"`, `"1"`, `1`, `true`), a junk word = the default (logged
  once); unset = the REAL `defaults.json` (ON, named in the load line); a `defaults.json` saying false: off unless the
  player saved true; unreadable: on; no old-save clean-up at a load with the switch off. Mutations `no_live_read`,
  `off_at_load`, `default_ignored`, `old_save_ungated` each fail it (with `no_camp_skip`, `no_task_hold`: 6 of 6, both
  Lua DLLs). Settings page: `tools\settings_harness` row checks (`?ad=1 / 0 / off / x`, and `?gp=first / between /
  after / none` with the four Gameplay rows).
  Review 2026-12-04 (the pet clean-up and the guard ignore the switch): the stock side of B after a load, C and D is now
  R (nothing put in), and the switched-off copy S keeps those animals as the patched one does (held in the trap, the
  new pet keeps nothing, the re-tamed pet stays, the pasture animal and the hunt-marked one are held). L: turned off
  mid-game, the pet clean-up and the holds stay; tagged while on, then switched off: the critter freed with our tag is
  caught after a load, held in the trap, tamed and keeps nothing; a hunt animal tagged while on is held under a hunt mark
  after its 24 h and leaves by stock's chain once the mark goes. Mutations `pet_gated` and `guard_gated` (the old gate
  on the switch) each fail it; 8 of 8 (ours). The fa16c39 file fails it at the load line.
- H Hunter Tweaks (2026-12-05; a second run_list line with `{hunter}` and `{cy_hunter}`, run_tests.ps1 `-Hunter` /
  `-CyHunter`): the REAL The Hunter `wild_game_spawn_script.lua` runs its 9 hunts from its own encounter files, each
  with its smallest and its largest party, through the REAL stock `create_citizens` / `register_entities` (engine
  entities as userdata, as in the game), with the REAL `cy_wild_game_spawn.lua` applied before the first game loop.
  Both mods: one tag per animal, 6 lone animals tagged by ours, the lists by Hunter Tweaks (counts and the first log
  line checked), both gone after 24 h; a base-game hunt still tagged by ours. Ours switched off (live): Hunter Tweaks
  alone, the lone animals stay untagged (the gap ours fills); on again: one tag each. The Hunter without Hunter Tweaks:
  ours tags all, nothing taken; switched off: none. Hunter Tweaks listed but its function not in the slot: logged,
  ours as usual. A Workshop path with backslashes: recognised. The hunt part off: its function left in the slot. The
  Hunter's script missing: logged. A released dog companion (the REAL `dog_companion_component.lua` destroy, with and
  without `cy_dog_companion.lua`): the same tags with ours as without (1 from the base game, +1 from Hunter Tweaks).
  Mutations `cy_double`, `cy_no_leftover`, `cy_any_fn` each fail it.
  (A part T for the `hunter_tweaks` switch was removed with the switch, 2026-12-06: section 8.)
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

## 8. Hunter Tweaks (cy_hunter_changes): ours next to the user's mod (2026-12-05)

User 2026-12-05: "modify the hunter one too it should be ours cy_hunter_changes", and like combat_expansion: no conflict
with both installed. Hunter Tweaks ("[Sub-mod] Hunter Tweaks", Workshop 3761607718, needs The Hunter 2232330782) has
four parts. Ours, part by part (the rule of item 16: with the mod installed ours stands down for what it does, one log
line, the Settings row says so; without it ours does the work):

| Hunter Tweaks part | ours | with Hunter Tweaks installed |
|---|---|---|
| 1. `monkey_patches/cy_wild_game_spawn.lua`: The Hunter's hunt animals get `despawn:after_day` | `animal_despawn` hunt part (on by default, "Leftover animals leave") tags them already, lone animals included | ours stands down for the animals it tags and tags only the ones it leaves (below) |
| 2. `monkey_patches/cy_dog_companion.lua`: a released dog companion gets `despawn:after_day` | nothing to build: the base game's `release_pet` (`pet_component.lua:121`) tags it already when The Hunter releases the dog | ours never tags it (unchanged) |
| 3. mixintos `generate_daily_hunt.json` `16h+12h` -> `24h+12h`, `generate_weekly_hunt.json` `6d+3d` -> `9d+3d` | nothing (the `hunter_tweaks` switch and its Settings row were removed 2026-12-06, below) | the mod's own mixintos |
| 4. mixintos: hunting bow recipes for swamp_goblins' bonesmith and shaman | not built (below) | - |

**Part 1, the stand-down.** With `cy_hunter_changes` in the mod list (folder name or manifest namespace), at the first
game loop (its patch goes in at `radiant:required_loaded`, or at ACE's `stonehearth_ace:server:required_loaded`) ours
wraps The Hunter's `WildGameSpawn:_spawn_commence`, only when the function there was defined in
`cy_hunter_changes/monkey_patches/cy_wild_game_spawn.lua` (only the path of its file is read, backslashes allowed).
During that spawn the hunt part collects the members instead of tagging them; when the mod's own tags are on, a member
still without a despawn buff gets ours. Log: `animal_despawn: with Hunter Tweaks (cy_hunter_changes): it tags The
Hunter's hunt animals itself (...), so ours stands down there ...`, then per hunt (first and every 100th) `The Hunter's
hunt <name>: <n> animals tagged by Hunter Tweaks, <n> by ours (left untagged by it) ...`. The mod listed but its
function not in the slot: `... is not its function (<file:lines>): ours tags those hunt animals as usual`. The master
switch is read live as before (off: no collection, no tags of ours: Hunter Tweaks alone). Every other hunt (the base
game's, ACE's, hunting_for_all_v2's) is tagged by ours as before.

**Part 3, removed 2026-12-06.** A switch `hunter_tweaks` (Settings > Gameplay "Hunter Tweaks", off by default) gave
stock's `GeneratorEncounter` the mod's two delays when The Hunter was installed without Hunter Tweaks. The user
(2026-12-06, asked why Hunter Tweaks was part of Expanded when it is their own mod): "No I just meant the animal despawn
mechanic, yes remove it." So the row, the server wrapper, its `defaults.json` key, texts and tests (T in
animal_despawn_test) are gone; the hunt timing is the Hunter Tweaks mod's alone. Part 1 (the despawn coordination) stays.
A `mods.stonehearth_expanded_bugfix.hunter_tweaks` value already in a player's `user_settings.json` is read by nothing.

**Part 4, not built.** The two recipes are JSON added to swamp_goblins' recipe lists (Workshop 1620908839). A runtime
equivalent is not clean: the job recipe lists are built once at load (`JobInfoController:_build_craftable_recipe_list`,
which ACE replaces with its own, `ace_job_info_controller.lua:273`, and ACE checks the order list at `post_activate`),
the client's crafter UI and ACE's `crafter_info` read the same data, and we would have to ship the two recipe files.
So it could not be switched live, would need ACE and stock variants and a swamp_goblins play test. If wanted: a small
separate opt-in mod with the same two mixintos (that is exactly what Hunter Tweaks does; no runtime code).

**Not seen in game yet.** The stand-down log line with Hunter Tweaks installed (the chunk name of its file in the
game), a Hunter hunt spawning with both mods, the "Leftover animals leave" row's note. (2026-12-06: the stand-down
line and the row were seen in game, runs\_night2\tplhunter_*.)
