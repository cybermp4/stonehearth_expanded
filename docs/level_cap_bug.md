# Combat units levelled past their job's cap (user bug report 2026-11-22)

User: "There's a bug related to leveling in my benchmark save. Some combat units of the disconnected player somehow managed
to level passed 6". Branch `level-cap` (worktree `C:\Dev\StonehearthPerf-lvlcap`). Fix: `level_cap_on_big_xp`, on by
default (stonehearth_expanded_bugfix stock part + stonehearth_expanded_ace PATCH 73). Repair of existing saves: not done, see section 6.

## 1. The units (offline census of copies of both benchmark saves)

`tools\save_job_census.lua` reads a copy of `server_state.bin` (read-only, never the original) and lists every job
component with its job controller, entity, player and unit type (format in the script header). Both saves (100 =
1794936544755, 200 = 1794936607895, written 2026-11-17 09:29 / 09:30) have the same three units past the cap, all of the
second player `steam_1` (client 76561198202312436, not connected):

| unit (entity, uri) | job (description) | job level | controller `last_gained_lv` / `is_max_level` | total level | XP | cap |
|---|---|---|---|---|---|---|
| 264540 `care_cats:dragonborn_female:pc` (pop. override dragonborn_felines) | knight (`care_cats:jobs:knight`) | **8** | 8 / true | 23 | 334 / 1450 | 6 |
| 6350737 `care_cats:dragonborn_female:pc` (dragonborn_felines) | knight (`care_cats:jobs:knight`) | **7** | 7 / true | 27 | 828 / 1650 | 6 |
| 45018418 `care_cats:rabbit_biped:female_1` (amberstone_felines) | archer (`care_cats:jobs:archer`) | **7** | 7 / true | 12 | 546 / 900 | 6 |

- Per player: player_1 107 (200 save: 207) units with a job, none above 6, **0 care_cats felines**; steam_1 47 units,
  **47 care_cats felines**, 23 of them at level >= 6, 3 above it.
- **Correction 2026-11-22 (in-game check run `runs\_level_cap\20261122_213054`):** the table counts CURRENT jobs only;
  the census read each unit's current job controller. Counting every job controller (the census's new last part, with
  the modded cap `cy_pet_expansion:jobs:pet_trainer=3`), the 100 save has **7 job controllers past their cap**. That is
  exactly the 7 the repair changed in game:
  - steam_1 (current jobs): knight 8, knight 7, archer 7 (the table above).
  - steam_1 (jobs the felines no longer have): 44364839 cleric 7, 2136703 footman 7, 65631976 `wizq:jobs:wizard` 7.
  - **player_1 (the user's own town):** 28890 `cm:male_1`, `cy_pet_expansion:jobs:pet_trainer` **4**. That mod's job
    file has `"max_level": 3` and level data for 1-3 only, so level 4 is past its own cap. The same add_exp loop
    (section 3) applies to modded jobs too.
  So with `level_cap_repair` on, one of the user's hearthlings loses a pet trainer level (total 44 -> 43, max HP
  968 -> 958). The repair is off by default.
- The cap is 6: `care_cats:jobs:knight` / `archer` only mix in `stonehearth/jobs/<job>/<job>_description.json`
  (`"max_level": 6`); ACE mixes into those files (manifest `mixintos`) without touching max_level.
- The save holds `care_cats:buffs:xp_town_bonus` 188 times (about 4 per steam_1 feline) and the town bonus
  `care_cats:town_bonus:xp`: steam_1 runs care_cats' XP town banner, `xp_multiplier` +3 (care_cats
  `data/buffs/xp_town_bonus/xp_buff.json`), i.e. **4x XP**.
- For these units `xp_to_next_lv` fits `total_level * 50 + 300` (knight: 23 -> 1450, archer: 12 -> 900).

## 2. Our code is ruled out

- The saves were written 2026-11-17 09:29 / 09:30; our server-side fix mods started that evening (stonehearth_expanded_acefix) and
  batch 1-3 on 2026-11-20/21. The only mod of ours in the saves' mod list is `stonehearth_expanded_uifix` (UI only). Benchmark runs load
  a copy and restore the save afterwards.
- Nothing of ours writes XP or levels (git grep over `mods\` and `patches\smod` for add_exp, level_up, xp_to_next,
  curr_job_level, last_gained_lv, is_max_level, promote, xp_multiplier, distribute_exp, exp_reward, max_level):
  - stonehearth_expanded_ace PATCH 31 `reembark_missing_mod` only leaves unknown uris out of a re-embark spec (it does not
    change job_levels values);
  - stonehearth_expanded_bugfix `combat_music_threat` reads job roles;
  - the probes (stonehearth_expanded_hcprobe, stonehearth_expanded_musicprobe; off by default) read jobs;
  - the baked `radiant/js/radiant/object.js` only shows XP / max level.

## 3. The path that skips the cap

- Stock `JobComponent:add_exp` (`stonehearth/components/job/job_component.lua` 234-276): returns early if
  `not self:can_level_up()` (235), adds the XP, then
  `while current_level_exp >= xp_to_next_lv do current_level_exp = current_level_exp - xp_to_next_lv; self:level_up() end`
  (270-273) **without asking can_level_up again**.
- `BaseJob:level_up` (stock `stonehearth/jobs/base_job.lua` 102-109; ACE replaces the file, `stonehearth_ace/jobs/base_job.lua`
  142-149, same body) adds 1 to `last_gained_lv` and sets `is_max_level` once it reaches `max_level`, but never refuses.
  `JobComponent:level_up` (stock 426-502, ACE 162-249) adds 1 to total_level, posts the bulletin and recomputes
  xp_to_next_lv: also no cap check.
- ACE's `add_exp` (`stonehearth_ace/monkey_patches/ace_job_component.lua` 39-102) has the same loop (93-96). Its
  `prevent_level_up` / `only_through_level` options (training dummies, `max_training_level`) clamp the XP, but kill XP
  and the rest pass no options.
- So one `add_exp` call worth several levels crosses the cap: from level 5 at total 20 the knight needs 1300 + 1350 + 1400
  = 4050 XP (+334 left) to end at 8; the archer from <= 5 needs about 800 + 850 (+546 left). After that call
  `is_max_level` is true and every later add_exp returns at 235 / 45, which is why the units stay at 7 / 8 (no growth over
  time).
- Where such a gain comes from: ACE's `distribute_exp` (`ace_combat_service.lua` 405-437) gives every nearby combat unit
  that is **not yet max level** (`_get_nearby_non_max_level_combat_units` 445-458) a share of `calculate_exp_reward`
  (221-241: about max_health / 10 of the target, or its `exp_reward_override`), 30 % unsplit + 70 % split; add_exp then
  multiplies by `xp_multiplier` (x4 here) and curiosity. One strong enemy (a few thousand HP) is enough for a 5 -> 7 or
  5 -> 8 jump with the XP banner.
- Other XP sources go through the same add_exp: town protection / patrol (`stonehearth_ace/jobs/combat_job.lua`
  `_on_town_protection_completed`, one add_exp per period, small amounts), training (clamped by ACE), crafting.

### Why the disconnected player
Nothing in the job / XP code looks at whether the owner is connected (no UI wait: the level-up bulletin is posted and
the level-up happens at once). The link is the population: steam_1 is a care_cats feline kingdom with the XP town banner
(4x XP), and its units fight on their own; player_1 has no felines and no XP banner, so its units reach 6 in small steps.
Any player whose units get a big enough single gain is hit the same way.

### Other level_up callers without a cap check (not changed)
- ACE debugtools `promote_to` with a level (`ace_debugtools_commands.lua` 96-106): an explicit debug request.
- ACE re-embark (`ace_game_creation_service.lua` 395-402): `level - 1` level-ups per saved `job_levels` entry, so a unit
  re-embarked from a save with an over-cap level keeps it.
- Stock `post_activate` save upgrade LEVEL_0_REMOVED (`job_component.lua` 82-99): one level-up for level-0 controllers of
  old saves.

## 4. The fix: `level_cap_on_big_xp` (on by default)

- ACE games: stonehearth_expanded_ace PATCH 73, off with `mods.stonehearth.stonehearth_expanded_level_cap_on_big_xp = 0`. Span checks:
  ACE add_exp 39-102 and level_up 162-249 of `ace_job_component.lua` (as mixed into JobComponent).
- Stock games: stonehearth_expanded_bugfix `level_cap_on_big_xp`, off with `mods.stonehearth_expanded_bugfix.level_cap_on_big_xp = false`. Span checks:
  stock add_exp 234-276, level_up 426-502; stands down under ACE ("not the stock ones").
- What it does: for the length of one add_exp call the component gets its own `level_up` field (found before the class
  method), which calls the real level_up unless `self:can_level_up()` is false (job at max level, or `no_levels`). The
  loop still takes the XP off in steps of `xp_to_next_lv`, so the unit ends with less than one level of XP, as when the
  cap is reached normally (the UI shows "max level"). Below the cap nothing changes: the guard only skips level-ups the
  job itself reports it cannot take. The field is removed on every exit path; an error inside comes through unchanged.
- Log: `level_cap_on_big_xp: <entity> (<job uri>) stopped at level 6; N more level-ups not done` per capped gain, plus a
  once-a-minute count.
- Not changed: units already past the cap (section 6), the debugtools / re-embark / save-upgrade callers above.

## 5. Offline test

`tools\luarun\tests\level_cap_test.lua <stock dir> <ACE dir> <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [nocap]`
on the real stock job_component.lua + base_job.lua and the Workshop ACE ace_job_component.lua + jobs/base_job.lua (ACE
also with its own class library). The save's knight numbers: level 5 at total 20, one gain of 4200 XP (ACE: 1050 x 4).
- base code (switch off): level 8, total 23, 150 / 1450 - the save's state;
- fixed: level 6, total 21, 200 / 1350, max level, one bulletin, counted 1 gain / 2 level-ups not done, one log line;
- below the cap (level 2 -> 4) and exactly reaching the cap: same as the base code, nothing counted; at max: no change;
- an error inside level_up comes through, no field is left, the next call is still capped;
- the stock part stands down under ACE, PATCH 73 on stock code. Both Lua DLLs PASS; mutation `nocap` FAILs (24).

## 6. Repair of units already past the cap: `level_cap_repair` (ACE PATCH 74, OFF by default)

User YES 2026-11-22 (via the coordinator): built as its own opt-in switch, option A (XP kept). On with
`mods.stonehearth.stonehearth_expanded_level_cap_repair = 1`; ACE games only (stonehearth_expanded_ace). Span checks: ACE
`AceJobComponent:activate` (ace_job_component.lua 8-13, wrapped only to note the components a load restores) and stock
`_calculate_xp_to_next_lv` (job_component.lua 719-728). At `radiant:game_loaded`, on the next game loop, each noted
component of a valid entity is checked once; components made after the load are never looked at. Exact for units at or
below the cap: nothing is read-modified-written for them. A controller's cap is its `_max_level` (from its job
description), or the description's `max_level` read again; a cap of 0 / none (jobs without levels) is never applied.
Log, per repaired unit: `level_cap_repair: <entity>: <job uri> 8 -> 6 (current job)[, ...]; level 8 -> 6, total level
23 -> 21, XP 334 -> 334 / 1350, max HP 320 -> 300` (max HP read before and after the total_level change; set_attribute
recalculates the derived attributes at once, stock attributes_component.lua 305-330 + 505-545; added 2026-11-22 for the
in-game check), and once per load: `level_cap_repair: N job components loaded; K units were past their job's max level
and went back to it`. Nothing is written to disk; the change is in the save once the player saves.
Offline test (`level_cap_test.lua`, ACE world with plain classes and with ACE's class library): the save's three units
(knight 8 -> 6 total 21 XP 334 of 1350, knight 7 -> 6 total 26 XP 828 of 1600, archer 7 -> 6 total 11 XP 546 of 850; the
attribute and ACE's "levels" stat follow), a knight's lower jobs untouched, a unit at exactly 6 untouched (no write), a
non-current knight at 8 under a current footman at 3 (cap read from the job file; footman stays 3, total 15 -> 13), XP
above the new cost clamped (1449 -> 1349 of 1350), one log line per unit + the summary, a unit made after the load not
repaired, switch 0 / unset = nothing changes. Mutations `norepair` and `atcap` FAIL. In game:
`tools\level_cap_game_test.ps1` (a copy of the save under a new id, repair on). It expects the 100 save's 7 lines of
section 1's correction (it expected 3 until run 20261122_213054). Each line's max HP must drop by 10 to 20 per total
level removed: 10 in the race data (the care_cats felines' max_health is 90 + total_level x 10 + stamina), more with a
max-health multiplier (one unit dropped 12 for one level in that run). With `-RepairOff` (switch 0): the "off" line, no
unit line, no summary. The offline test checks the max HP part too (320 -> 300, 360 -> 350, 210 -> 200 with the feline
formula).

**In-game run 1 (2026-11-22 21:30, main 6dc97f5, copy of the 100 save, repair on):**
- 7 units went back to their cap, each with one line, total level and max HP as above.
- Summary: 161 job components loaded, 7 units.
- `level_cap_on_big_xp` applied; the base-game part stood down ("ACE is loaded").
- 2 min at 1x: 0 script error blocks, no error line of ours; the copy was deleted.
- The run reported FAILED (3) only because the script still expected 3 units and a flat 10 HP per level (both
  corrected above).
- The repair-off run did not start (the FAILED slot line); it runs at the next slot.

**In-game re-run (2026-11-23 03:51, main a27a7eb, corrected test): PASS, both.**
- Repair on (`runs\_level_cap\20261123_035123`):
  - the 7 units of section 7, each with its line;
  - max HP 10 per level for six of them and 12 for the glutton wizard;
  - summary "161 job components loaded; 7 units";
  - `level_cap_on_big_xp` applied, and the base-game part stood down ("ACE is loaded");
  - 2 min at 1x: 0 script error blocks, no error line of ours.
- Repair off (`runs\_level_cap\20261123_035437`): the "off" line, no unit repaired, no summary, 0 script errors.
- In both runs only the copy was loaded and deleted afterwards. user_settings.json was restored.

The design notes below are what it does:

What an over-cap unit has extra: its job level and controller `last_gained_lv` (7 / 8 instead of 6), `total_level` and the
`total_level` attribute (+1 / +2), so **+10 max HP per extra level** (`90 + total_level * 10 + stamina`), and the level
shown in the UI. No extra perks: the job data has no level 7 / 8 entries.
A repair would, once at load, for each job controller with `last_gained_lv > max_level` (current job or not):
1. set `last_gained_lv = max_level` (is_max_level stays true);
2. for the current job, set the component's `curr_job_level = max_level`;
3. lower `total_level` (component `_sv` and the attribute) by the excess and recompute `xp_to_next_lv`;
4. handle the XP into the level (`current_level_exp`) as chosen below;
5. log one line per unit (entity, job, old -> new level, total level, max HP).

**Keep the XP or not** (step 4). At max level this XP does nothing (no more level-ups; the character sheet shows
"max level", not the bar), so the choice only matters if the cap is ever raised (a mod update): then the kept XP would
level the unit at once.
- A (suggested): keep it, clamped below the new `xp_to_next_lv` (knight 8: 334 stays, the knight at 7: 828 stays, the
  archer: 546 stays; all are below the new 1350 / 1600 / 850). This is the state the fix leaves a unit in.
- B: set it to 0.
- Either way, the XP the extra levels cost is gone (it bought those levels: about 1350 + 1400 for the level-8 knight).

**What the unit loses** (benchmark saves: the 3 steam_1 units; knight 8 -> 6, knight 7 -> 6, archer 7 -> 6):
- job level shown and used by level checks: 8 / 7 / 7 -> 6 (no perks lost: the job data has nothing above 6);
- total level: 23 -> 21, 27 -> 26, 12 -> 11, so **max HP -20 / -10 / -10** (`90 + total_level * 10 + stamina`; the
  current HP is capped to the new maximum by the attribute system);
- side effect the other way: XP per level in any other job of that unit gets 50 cheaper per removed total level
  (`total_level * 50 + 300`), as for a unit that never went past 6;
- ACE's statistics stat "levels" (`stats_comp:set_stat('totals', 'levels', total_level)`) keeps the old total unless the
  repair sets it too (PATCH 74 does).

Built: option A only (B was not asked for), as its own switch, off by default and not part of `level_cap_on_big_xp`.
With the switch off the units stay as they are, which is harmless for play: they get no more XP; they keep their extra
10-20 HP and show 7 / 8. The job title is set again for the new level (the stock title code, in a pcall).

## 7. The 7 units of the in-game check: data, cause, max HP, scope (offline, 2026-11-22)

Coordinator's questions after run `runs\_level_cap\20261122_213054`. All from the mods' own files and copies of the save,
read-only.

**1. Are the extra 4 really past their job's cap, and how did they get there?**

| unit (player) | job | level / cap | the cap in the job's own data |
|---|---|---|---|
| 44364839 Sleek Forgefist (steam_1, feline) | `stonehearth:jobs:cleric` (`care_cats:jobs:cleric`) | 7 / 6 | care_cats only mixes into the stock job files (`"max_level": 6`) |
| 2136703 Riley Greenleaf (steam_1, feline) | `stonehearth:jobs:footman` (`care_cats:jobs:footman`) | 7 / 6 | same |
| 65631976 Silene Nelvin (steam_1, feline) | `wizq:jobs:wizard` | 7 / 6 | wizq `jobs/wizard/wizard_description.json` `"max_level": 6`; its ACE / NA support files do not change it |
| 28890 Cyber (player_1, the user's town) | `cy_pet_expansion:jobs:pet_trainer` | 4 / 3 | cy_pet_expansion `jobs/pet_trainer/pet_trainer_description.json` `"max_level": 3`, level_data 1-3 only |

- **No code raises a job's cap.** Searched ACE 0.9.6.21b, care_cats, wizq, cy_wizq_changes and cy_pet_expansion for
  `_max_level =`, `max_level =`, `is_max_level = false`, `last_gained_lv =`, `level_up(`, `add_exp(` in Lua.
  - ACE's BaseJob takes `_max_level` from the job file (jobs/base_job.lua 103) and only ever sets is_max_level when
    the cap is reached (107-109, 142-149).
  - care_cats and wizq have no such code.
  - cy_pet_expansion's pet trainer only calls `add_exp` with its job file's rewards (pet_trainer.lua 26-35).
  - So the cap is each job's own data, everywhere.
- **The 3 steam_1 extras: the same big-XP path.** They are the same player's care_cats felines as the first three,
  with the ×4 town XP banner (section 1). The cleric, footman and wizard were their jobs earlier, and the only
  normal-play path past a cap is add_exp's multi-level loop (section 3).
- **The pet trainer (player_1): NOT the big-XP path.**
  - Its rewards are 20 / 30 XP (befriend / train a pet; the trap rewards are 5), and its next level costs 5,510 XP
    (the run's log line). One gain cannot cross two levels.
  - ACE's reembark restore (ace_game_creation_service.lua 395-401) calls level_up without a cap check. But the only
    reembark spec on this PC (saved_objects\stonehearth\reembarkation\c8edd2b4-...) lists pet_trainer as an allowed
    job, with no saved level, and does not hold this hearthling.
  - What is left: the debug tools' level-up command (stock debugtools 96-106, no cap check), or an earlier version
    of cy_pet_expansion whose pet trainer went past level 3. Only the mod's author can say which.

**2. The wizard's max HP 607.2 -> 595.2 (-12 for one total level): a multiplier, not a repair error.**
- care_cats' feline max_health is `90 + total_level * 10 + stamina` (mixins/base_feline/base_feline.json 218-221).
- In all the loaded data (stock, ACE, care_cats, wizq), the only multiplier on a citizen's max_health is the stock
  **glutton** trait, `max_health multiply 1.2` (data/traits/glutton/glutton_trait.json). The hard-mode buff is for
  enemies. The save mentions the glutton trait 20 times.
- 607.2 = 506 x 1.2 and 595.2 = 496 x 1.2: one total level is 10 x 1.2 = 12 for this unit.
- The repair only lowers total_level; the game's own attribute code computes max HP from it, as for every other
  change of total_level. The test's flat "10 per level" was wrong.

**3. The summary-line FAIL: the test.** The code's summary was right ("161 job components loaded; 7 units were past
their job's max level and went back to it"). The test expected 3, the old census count (current jobs only).

**4. Scope (the repair stays off by default either way). Recommendation: keep it as built.**
- Keep repairing **every job past its own cap, current or not**:
  - a level past the cap in a job the unit no longer has still counts in total_level, so it still gives max HP and
    makes every later level cost more XP (`total_level * 50 + 300`);
  - such a level has no level data in its job file (no perk). Current-only would leave the bug's effect on
    3 of the 6 steam_1 units.
- Do **not** skip jobs from other mods:
  - the cap always comes from the job's own file;
  - skipping wizq would leave Silene's wizard 7, which comes from the same bug as the knights;
  - care_cats' jobs are keyed as `stonehearth:jobs:*` anyway, so a namespace rule would be arbitrary.
- The one unit that did not come from the bug is the user's pet trainer in the user's own mod. The repair follows
  the job data, so it needs no special case:
  - if level 4 is meant to exist, the mod's `max_level` 4, with level-4 data, makes the repair leave it alone
    automatically;
  - if 3 is right, the repair is right.
- That one is the user's call. Everything else stays as built.

Test expectations fixed accordingly: `tools\level_cap_game_test.ps1` expects the 100 save's 7, and a max HP drop of
10 x the unit's max-health multiplier per level, checked as 10 to 20 per level: 10 for six units, 12 for the glutton
wizard. Replayed on the run's own log lines, every check passes. `tools\save_job_census.lua` lists every job
controller past its cap.
