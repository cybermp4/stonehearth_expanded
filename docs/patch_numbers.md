# PATCH numbers: claims

PATCH numbers are shared by the server, client and UI patch files of our mods (stonehearth_expanded_ace and the
others). Until 205 they were taken in order inside each branch (see the patch headers, e.g. the top of
`mods\stonehearth_expanded_ace\stonehearth_expanded_ace_server.lua`). Since 2026-12-05 several branches work at the
same time, so a branch claims its numbers here in its first commit. Take the next free number after the highest one in
this file and in the patch files; skip any number already listed.

| Numbers | Branch | Worktree | What |
|---|---|---|---|
| 1-205 | main and earlier branches | - | see the patch files; 5, 11, 14-17, 37, 40, 42, 54, 118, 119, 126, 150, 151 removed in 1.1.2 (docs\ace_0.9.6.23b_review.md); never reuse a number |
| 206-213 | aoc-gp-ace (2026-12-05) | C:\Dev\StonehearthPerf-aoc-gp-ace | ACE gameplay fixes of bugs AOC fixes (docs\aoc_gameplay_fixes_ace.md) |
| 299 | aoc-gp-stock (2026-12-05) | C:\Dev\StonehearthPerf-aoc-gp-stock | the ACE half of the stock gameplay fixes (docs\aoc_gameplay_fixes_stock.md); taken from the top of the free range (coordinator's rule for parallel branches); 214-298 stay free: the next claim in order is 214, not 300 |
| 214 | main (2026-12-11) | - | 1.1 roadmap items (section "main, 1.1 roadmap items" below) |
| 215-220 | main / hotfix-1.1.1 (2026-12-12..14) | C:\Dev\StonehearthPerf-111 (219, 220) | 215-218 ACE gameplay fixes (user yes 12-12), 219 mine_ladders_bottom_up, 220 citizens_job_title (section "hotfix 1.1.1" below) |

## aoc-gp-ace (206-213)

| PATCH | Switch (mods.stonehearth.stonehearth_expanded_...) | Bug |
|---|---|---|
| 206 | level_titles_event | V-1375 total-level titles never given (removed in 1.1.2: ACE 0.9.6.23b has it) |
| 207 | consumable_ready_check | V-1486 an equipped consumable used without the readied item / condition (removed in 1.1.2: ACE 0.9.6.23b has it) |
| 208 | errand_valid_window | V-1104 restock errand validation window in milliseconds |
| 209 | npc_entity_gear | V-665 Thorulf and Karuna without their gear |
| 210 | shop_alias_targets | V-648 ACE shop aliases that do not exist |
| 211 | planter_unlock_sort (UI) | V-794 herbalist planter list sorted before the unlock data |
| 212 | host_only_settings | V-121 a guest changes host-only settings (multiplayer) |
| 213 | title_criteria_sender | V-119 one player's OK re-selects every player's titles (multiplayer) |

## aoc-gp-stock (299)

| PATCH | Switch (mods.stonehearth.stonehearth_expanded_...) | Bug |
|---|---|---|
| 299 | dead_hive_extra_honey | V-531 a dead beehive's extra honey is never given (ACE data) |

## main, 1.1 roadmap items (214-)

| PATCH | Switch (mods.stonehearth.stonehearth_expanded_...) | Bug |
|---|---|---|
| 214 | training_target_in_reach | a cleric keeps "training" on a sheep that walked away (ACE's training loop checks the reach once; user report 2026-12-09) |

## hotfix 1.1.1 (219-220)

| PATCH | Switch (mods.stonehearth.stonehearth_expanded_...) | Bug |
|---|---|---|
| 219 | mine_ladders_bottom_up | ACE mining ladders taken down top-first strand the miner (GitHub #19) |
| 220 | citizens_job_title | the citizens window keeps the selected hearthling's old job title after a change of job (a base-game bug; the stock half is baked into citizens.js; a player report 2026-12-14) |
