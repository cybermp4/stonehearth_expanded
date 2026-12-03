# World markers: the hammer sign for "needs materials"

User request (2026-11-21, with a picture of the base game's red hammer sign, `red_alert.png`): "This should be the
Icon used when a building needs materials and the Exclamation mark currently used should be used for anything else".

## What the base game does
One marker, the red "!" in a bubble of the player's colour, for every problem
(`stonehearth:effects:attention_effect`, texture `data/horde/materials/attention_overlay/alert.png`, drawn by
`shaders/billboard.shader`: bubble `materials/thoughts/default_overlay.png` × player colour, icon on top, only inside
the bubble):

| Who | When | Effect |
|---|---|---|
| `components/building2/building_monitor.lua` `_update_material_status` (144-164) | a building's remaining materials are not in the inventory | attention_effect |
| `services/server/town/town.lua` `_check_inventory_has_building_material` (1323-1390) | a building ran out of a material it is waiting for | attention_effect |
| `components/storage/storage_component.lua` `_refresh_attention_effect` | a single-filter storage has no filter | attention_effect |
| `building_monitor.lua` `_on_building_progress_slow` | no hearthling can reach the building | building_attention_effect (same "!", plus a sound) |

ACE replaces `_update_material_status` with its own copy (`monkey_patches/ace_building_monitor.lua:3-27`: a material
already banked does not count as missing), still with the "!". The town check is stock in ACE games too.

## What we do
- The two material cases show the hammer sign; storage and unreachable keep the "!".
- New effect `/stonehearth/data/effects/attention_effect/needs_materials_effect.json` (the stock one with the other
  icon) and texture `materials/attention_overlay/needs_materials.png`: `red_alert.png` (125×105) scaled into the
  bubble's inside (x 13..52, y 5..49, where the "!" sits) by `tools\make_needs_materials_icon.ps1`, 67×67 like the
  stock icons. Both are made from the player's own original stonehearth.smod when `tools\smod_patch.ps1` bakes
  (`patches\smod_add.txt` `gen:` entries, 2026-11-21), so no Radiant file or pixel is in our package; both generators
  are byte-deterministic (own PNG decode / area scaling / stored-deflate PNG writer; byte-level JSON substitution) and
  check a baked archive with `-Smod <original> -Check <patched stonehearth.smod>` (icon sha256 bdf7108a…, effect
  14f7e37b… for the 1.1.0.949 stonehearth.smod).
- Stock part `mods\stonehearth_expanded_markers` (baked as `stonehearth/stonehearth_expanded/markers_server.lua`, loaded by the patched
  `stonehearth_server.lua`, applied at `radiant:required_loaded`): while one of the two stock checks runs,
  `radiant.effects.run_effect` starts the hammer effect where the check asks for attention_effect. Nothing else in
  the checks changes. Line-span guard (a moved function is left alone); the effect file is checked once (missing:
  stands down, "!" stays).
- ACE part: `stonehearth_expanded_ace` PATCH 26 `needs_materials_marker_ace` wraps ACE's copy the same way
  (`stonehearth_expanded_markers.wrap`); needs the baked stock part, stands down without it.
- Switch: `mods.stonehearth_expanded_markers.needs_materials = false` in user_settings.json (both parts). Visual only.

## Checks
- Offline: `tools\luarun\tests\needs_materials_marker_test.lua` (real stock and ACE functions at their real lines):
  stock building check and town check -> hammer, storage / unreachable -> "!", `run_effect` restored after every
  call and after an error; ACE copy -> hammer with its banked rule unchanged; effect file missing / switch off /
  moved function / no stock part -> unchanged; dev copy next to the baked one inert. Negative control (swap line
  removed): case A fails.
- Preview of the composed marker (6×, two player colours, next to the stock "!"): `make_needs_materials_icon.ps1 -Preview`.
- Not checked yet: in game (needs the rebaked stonehearth.smod; a building whose material is not in stock).
