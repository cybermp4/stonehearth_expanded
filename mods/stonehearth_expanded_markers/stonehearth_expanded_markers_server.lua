-- Stonehearth Expanded world markers: which icon the marker bubble over an entity shows (visual only; no decision changes).
-- Stock code only (ACE's copy of the building check is handled by stonehearth_expanded_ace, PATCH 26, through
-- stonehearth_expanded_markers.wrap below). Baked into stonehearth.smod as stonehearth/stonehearth_expanded/markers_server.lua (patches\smod_add.txt,
-- loaded by the patched stonehearth_server.lua); this file in mods\stonehearth_expanded_markers stays the single source, and a
-- deployed dev copy next to the baked one does nothing. Settings (user_settings.json, optional):
-- mods.stonehearth_expanded_markers.needs_materials = false switches it off.
--
--   needs_materials  (user request 2026-11-21: "This should be the Icon used when a building needs materials and the
--                    Exclamation mark currently used should be used for anything else") Stock shows one marker, the
--                    red "!" (stonehearth:effects:attention_effect, materials/attention_overlay/alert.png), for every
--                    problem: a building whose materials are not in the inventory (building2 building_monitor.lua
--                    _update_material_status:144-164), a building that ran out of a material it is waiting for
--                    (town.lua _check_inventory_has_building_material:1323-1390), a storage without a filter
--                    (storage_component.lua) and, with its own copy of the effect plus a sound, an unreachable
--                    building (building_monitor.lua, building_attention_effect). The two material cases now show the
--                    base game's red hammer sign (ui/game/widgets/red_alert/images/red_alert.png, drawn into the same
--                    67 px bubble by tools\make_needs_materials_icon.ps1): effect
--                    /stonehearth/data/effects/attention_effect/needs_materials_effect.json (the stock one with the
--                    other icon; both files made from the player's own stonehearth.smod when it is baked, smod_add.txt
--                    gen:). How: while one of those two
--                    functions runs, radiant.effects.run_effect starts the hammer effect where the function asks for
--                    stonehearth:effects:attention_effect; nothing else in them changes, and every other caller (storage,
--                    unreachable) keeps the "!". The effect file is checked once at load; if it is missing (a dev copy
--                    without the baked files) this stands down and the "!" stays.

if rawget(_G, 'stonehearth_expanded_markers') ~= nil then
   radiant.log.write_('stonehearth_expanded_markers', 0, 'stonehearth_expanded_markers: already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_markers
end

stonehearth_expanded_markers = {}
local OTHER_MOD = 'aoc'             -- the name the other mod uses: its global, its mod-list entry, its patch folder

local ATTENTION_EFFECT = 'stonehearth:effects:attention_effect'
local NEEDS_MATERIALS_EFFECT = '/stonehearth/data/effects/attention_effect/needs_materials_effect.json'

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped
   radiant.log.write_('stonehearth_expanded_markers', 0, (('stonehearth_expanded_markers: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Switches: the one rule of all our mods (pre-beta review 2026-11-22): off = false / 0 / "0" / "false" / "off" (gives
-- false), on = true / 1 / "1" / "true" / "on" (gives true), unset = the default. A valued setting passes `valid`, a test
-- that lets it give other values too (a number, a numeric string as its number, or a lower-case word such as "log").
-- Anything else is the default, with one log line. number_config is for settings that are a number, not a switch.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function not_a_value(full_key, raw, default, want)
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not %s; its default (%s) is used', full_key, tostring(raw), want, tostring(default)))
   end
   return default
end
local function config(key, default, valid)
   local full_key = 'mods.stonehearth_expanded_markers.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then
         v = false
      elseif SWITCH_ON[s] then
         v = true
      else
         v = tonumber(s) or s
      end
   end
   if v == false or v == 0 then
      return false
   elseif v == true or v == 1 then
      return true
   elseif valid and valid(v) then
      return v
   end
   return not_a_value(full_key, raw, default,
         'a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on")')
end
local function number_config(key, default)
   local full_key = 'mods.stonehearth_expanded_markers.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   if raw == false then
      return 0
   end
   return tonumber(raw) or not_a_value(full_key, raw, default, 'a number')
end
stonehearth_expanded_markers._config_rule = { config = config, number_config = number_config }   -- (offline test)

local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
end
-- true when fn was defined in the given patch file of another mod; only the path is read
local function twin_holds(fn, file)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string'
         and (info.source:gsub('\\', '/')):find(OTHER_MOD .. '/patches/' .. file, 1, true) ~= nil
end
stonehearth_expanded_markers._twin_holds = twin_holds                                  -- (offline test)

-- needs_materials ------------------------------------------------------------------------------------------------------
local wrappers = setmetatable({}, { __mode = 'k' })   -- functions made by wrap (so a second wrap returns the same one)
local usable = nil                                     -- the effect file exists (checked once)
local ran = false

local function effect_usable()
   if usable == nil then
      local ok, json = pcall(radiant.resources.load_json, NEEDS_MATERIALS_EFFECT, true, false)
      usable = ok and type(json) == 'table' and json.tracks ~= nil
   end
   return usable
end

-- fn with the "!" swapped for the hammer sign while it runs. Used for the stock functions here and by
-- stonehearth_expanded_ace for ACE's copy of _update_material_status. Returns nil when the effect file is missing.
function stonehearth_expanded_markers.wrap(fn)
   if type(fn) ~= 'function' or not effect_usable() then
      return nil
   end
   if wrappers[fn] then
      return fn
   end
   local function wrapped(...)
      local effects = radiant.effects
      local run_effect = effects.run_effect
      effects.run_effect = function(entity, effect_name, ...)
         if effect_name == ATTENTION_EFFECT then
            effect_name = NEEDS_MATERIALS_EFFECT
            if not ran then
               ran = true
               log('needs_materials: a building needs materials, showing the hammer sign')
            end
         end
         return run_effect(entity, effect_name, ...)
      end
      -- xpcall, so an error inside keeps its traceback in the log (pre-beta review #6: pcall + error(a, 0) lost it); the
      -- error itself is raised again unchanged once run_effect is back
      local args = { n = select('#', ...), ... }
      local res = { xpcall(function() return fn(unpack(args, 1, args.n)) end, function(e)
            log('needs_materials: error in the wrapped building code (raised again): ' .. debug.traceback(tostring(e), 2))
            return e
         end) }
      effects.run_effect = run_effect
      if not res[1] then
         error(res[2], 0)
      end
      return unpack(res, 2, table.maxn(res))
   end
   wrappers[wrapped] = true
   return wrapped
end

local MONITOR_FILE = 'stonehearth/components/building2/building_monitor.lua'
local TOWN_FILE = 'stonehearth/services/server/town/town.lua'

local function fix_needs_materials()
   if not config('needs_materials', true) then
      return 'off (mods.stonehearth_expanded_markers.needs_materials = false)'
   end
   if not effect_usable() then
      return 'effect file missing (' .. NEEDS_MATERIALS_EFFECT .. '), the "!" stays'
   end
   local done, skipped = {}, {}
   local okm, Monitor = pcall(radiant.mods.require, 'stonehearth.components.building2.building_monitor')
   if okm and type(Monitor) == 'table' and wrappers[Monitor._update_material_status] then
      -- ACE games: ACE's radiant:required_loaded handler runs before this one (game log 2026-11-21), so ACE's copy is
      -- already in place and wrapped by stonehearth_expanded_ace
      table.insert(done, 'building_monitor (already wrapped: ACE\'s copy, by stonehearth_expanded_ace)')
   elseif okm and type(Monitor) == 'table' and same_span(Monitor._update_material_status, MONITOR_FILE, 144, 164) then
      Monitor._update_material_status = stonehearth_expanded_markers.wrap(Monitor._update_material_status)
      table.insert(done, 'building_monitor')
   else
      table.insert(skipped, 'building_monitor (not the stock _update_material_status, building_monitor.lua:144-164)')
   end
   -- With another mod: it has no fix of this bug. Its fix of another bug (ACE games: no material check for the
   -- "no material" sentinel; v442_nomaterial.lua) wraps this function: for the sentinel it returns at once, otherwise it
   -- calls the function under it with the same arguments. When the other mod loaded first, ours goes over it (the
   -- sentinel makes no "!" either way; a real material still gets the hammer sign), and four sibling methods that
   -- neither ACE nor the other mod replace check town.lua. When ours loaded first, that fix's own check refused ours and
   -- it was lost. (2026-12-12, D.0) So with the other mod loaded in an ACE game this part waits for its install (below).
   local function town_part()                                    -- its done / skipped entry, and whether it is done
      local okt, Town = pcall(radiant.mods.require, 'stonehearth.services.server.town.town')
      local town_check = okt and type(Town) == 'table' and Town._check_inventory_has_building_material
      local over_v442 = false
      if okt and type(Town) == 'table' and twin_holds(town_check, 'v442_nomaterial.lua') then
         over_v442 = same_span(Town._update_build_mode_for_entity, TOWN_FILE, 1182, 1210)
               and same_span(Town._update_build_tasks, TOWN_FILE, 1213, 1217)
               and same_span(Town._start_new_build_tasks, TOWN_FILE, 1283, 1321)
               and same_span(Town.set_requested_build_task, TOWN_FILE, 1397, 1411)
      end
      if over_v442 or (okt and type(Town) == 'table' and same_span(town_check, TOWN_FILE, 1323, 1390)) then
         Town._check_inventory_has_building_material = stonehearth_expanded_markers.wrap(town_check)
         return over_v442 and 'town (over another mod\'s pass-through, v442_nomaterial.lua)' or 'town', true
      end
      return 'town (not the stock _check_inventory_has_building_material, town.lua:1323-1390)', false
   end
   -- This file applies at radiant:required_loaded, in no fixed order with ACE's listener of it, inside which the other
   -- mod installs (in game 12-12 05:51: the title-screen session after it, the game session before it). With the other
   -- mod loaded in an ACE game the Town part therefore runs right after stonehearth_expanded_ace's apply, which waits for
   -- its install in every boot (its apply_after_aoc); stonehearth_expanded_ace.queue_after_our_apply returns false once
   -- that apply has run (the other mod installed): then at once, as before.
   local sea = rawget(_G, 'stonehearth_expanded_ace')
   if rawget(_G, OTHER_MOD) ~= nil and rawget(_G, 'stonehearth_ace') ~= nil and type(sea) == 'table'
         and type(sea.queue_after_our_apply) == 'function'
         and sea.queue_after_our_apply(function()
               local entry, ok = town_part()
               log('needs_materials: ' .. (ok and 'hammer sign for ' or 'left as stock: ') .. entry
                     .. ' (another mod is loaded: this part waited for its install)')
            end) then
      table.insert(done, 'town (later: another mod is loaded, this part waits for its install)')
   else
      local entry, ok = town_part()
      table.insert(ok and done or skipped, entry)
   end
   if #done == 0 then
      return 'nothing to patch: ' .. table.concat(skipped, '; ')
   end
   log('needs_materials: hammer sign for ' .. table.concat(done, ', ') ..
       (#skipped > 0 and ('; left as stock: ' .. table.concat(skipped, '; ')) or ''))
end

-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'needs_materials' }
local APPLY = { needs_materials = fix_needs_materials }
stonehearth_expanded_markers._fixes = APPLY

function stonehearth_expanded_markers:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(APPLY[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      else
         log(name .. ': applied')
      end
   end
end

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_markers, stonehearth_expanded_markers._apply)

return stonehearth_expanded_markers
