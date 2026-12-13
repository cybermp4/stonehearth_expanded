-- Offline test for stonehearth_expanded_bugfix client_has_buff (client side; on by default since 2026-11-22, gameplay; dev-comment bug #4). Loads the REAL
-- radiant/modules/client_entities.lua (the client's radiant.entities), the REAL stock client
-- combat_commands_service.lua (a soldier's "Move" order) and the REAL stonehearth_expanded_bugfix_client.lua. Fake entities carry a
-- buffs component whose data has ref_counts as the game has it since REF_COUNT_TABLE: a plain { uri = count } table.
--  A. switched off: not applied (and applied by default); stock has_buff is false for an incapacitated hearthling, so the Move order's entity
--     filter ignores the downed hearthling (the click goes to the ground: no rescue)
--  B. on: has_buff true for a buff with count > 0; false for count 0 (left by remove_buff), a missing buff, no buffs
--     component, nil ref_counts; the old datastore form keeps stock's answer; the Move filter now accepts the own downed
--     hearthling and still ignores a downed hearthling of another player and a healthy one; log line
--  C. stand-downs: a moved client_entities.lua -> not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> client_has_buff_test.lua <client_entities.lua> <stock combat_commands_service.lua>
--        <stonehearth_expanded_bugfix_client.lua>
local CE_PATH, CCS_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local CE_SRC, CCS_SRC, MOD_SRC = read(CE_PATH), read(CCS_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {} }
local nolog = setmetatable({}, { __index = function() return function() return nolog end end })
local function class() local c = {}; c.__index = c; return c end
local IGNORE = { 'FILTER_IGNORE' }
_G.class = class
_G._radiant = { csg = { Point3 = {}, Region3 = {} }, om = { Entity = {} }, call_obj = function() return { always = function() end } end }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end, write = function() end },
   util = { get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                 return { destroy = function() end } end },
}
-- the selection service: records the entity filter the Move order installs
_G.stonehearth = { selection = { FILTER_IGNORE = IGNORE } }
function stonehearth.selection:select_entity_or_location()
   local s = {}
   for _, k in ipairs({ 'use_ghost_entity_cursor', 'set_location_cursor', 'set_location_filter_fn', 'done', 'fail', 'set_entity_cursor', 'set_invalid_entity_filter_fn' }) do
      s[k] = function(self) return self end
   end
   function s:set_entity_filter_fn(fn) W.entity_filter = fn; return self end
   function s:go() end
   function s:get_cursor_entity() return { add_component = function() return { set_force_hud_view = function(x) return x end, set_range = function(x) return x end } end } end
   return s
end
function stonehearth.selection:select_location() return self:select_entity_or_location() end

local real_require = require
local function load_entities(src)
   _G.require = function(p) if p == 'modules.filtered_trace' then return {} end return real_require(p) end
   local E = assert(loadstring(src or CE_SRC, '@radiant/modules/client_entities.lua'))()
   _G.require = real_require
   E.get_player_id = function(e) return e.player end                -- not under test
   E.set_player_id = function() end
   radiant.entities = E
   return E
end
local function load_ccs()
   _G.require = function(p) if p == 'lib.player.relations' then return {} end return real_require(p) end
   local C = assert(loadstring(CCS_SRC, '@stonehearth/services/client/combat_commands/combat_commands_service.lua'))()
   _G.require = real_require
   return C
end
local function apply(cfg, other_mod)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_bugfix_client = nil
   radiant.mods = { require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local INCAP = 'stonehearth:buffs:incapacitated'
local function hearthling(player, ref_counts, no_buffs)
   local e = { player = player, comps = {} }
   function e:get_component(n) return self.comps[n] end
   if not no_buffs then
      e.comps['stonehearth:buffs'] = { get_data = function() return { ref_counts = ref_counts } end }
   end
   return e
end
local function move_filter(soldier)                                  -- the real _do_move_or_rescue, its entity filter
   local CCS = load_ccs()
   local svc = setmetatable({}, CCS)
   W.entity_filter = nil
   svc:_do_move_or_rescue({ resolve = function() end, reject = function() end }, soldier)
   return W.entity_filter
end

local soldier = hearthling('player_1', {})
local downed = hearthling('player_1', { [INCAP] = 1, ['stonehearth:buffs:hidden:needs_medical_attention'] = 1 })
local downed_other = hearthling('player_2', { [INCAP] = 1 })
local healthy = hearthling('player_1', { ['stonehearth:buffs:well_rested'] = 1 })
local recovered = hearthling('player_1', { [INCAP] = 0 })            -- remove_buff leaves a 0 count behind

-- A: off
do
   local E = load_entities()
   local hb = E.has_buff
   apply({ ['mods.stonehearth_expanded_bugfix.client_has_buff'] = false })
   expect(has('client_has_buff: NOT applied (off (mods.stonehearth_expanded_bugfix.client_has_buff = false; default true))') and E.has_buff == hb, 'A: switch off: not applied')
   expect(E.has_buff(downed, INCAP) == false, 'A: stock client has_buff is false for an incapacitated hearthling (the bug)')
   local f = move_filter(soldier)
   expect(type(f) == 'function' and f({ entity = downed }) == IGNORE, 'A: the Move order ignores the downed hearthling (no rescue)')
   local Ed = load_entities()
   local hd = Ed.has_buff
   apply({})
   expect(has('client_has_buff: applied') and Ed.has_buff ~= hd, 'A: applied by default')
end
print('A ok')

-- B: on
do
   local E = load_entities()
   apply({ ['mods.stonehearth_expanded_bugfix.client_has_buff'] = true })
   expect(has('client_has_buff: applied'), 'B: applied')
   expect(E.has_buff(downed, INCAP) == true, 'B: incapacitated (count 1) -> true')
   expect(E.has_buff(recovered, INCAP) == false, 'B: count 0 (removed) -> false, as the server')
   expect(E.has_buff(healthy, INCAP) == false, 'B: a buff not there -> false')
   expect(E.has_buff(hearthling('player_1', nil, true), INCAP) == false, 'B: no buffs component -> false')
   expect(E.has_buff(hearthling('player_1', nil), INCAP) == false, 'B: nil ref_counts -> false')
   local old = { get_data = function() return { ref_counts = { [INCAP] = 2 } } end }
   expect(E.has_buff(hearthling('player_1', old), INCAP) == true and E.has_buff(hearthling('player_1', old), 'x') == false, "B: the old datastore form keeps stock's answer")
   expect(has('client_has_buff: a client has_buff found a buff stock reported missing (stonehearth:buffs:incapacitated; 1 times)'), 'B: logged')
   local f = move_filter(soldier)
   expect(f({ entity = downed }) == true, 'B: the Move order now offers the own downed hearthling (rescue)')
   expect(f({ entity = downed_other }) == IGNORE, "B: another player's downed hearthling is still ignored")
   expect(f({ entity = healthy }) == IGNORE, 'B: a healthy hearthling is still ignored')
end
print('B ok')

-- C: stand-downs
do
   local Em = load_entities('\n' .. CE_SRC)
   local hm = Em.has_buff
   apply({ ['mods.stonehearth_expanded_bugfix.client_has_buff'] = true })
   expect(has('client_has_buff: NOT applied (radiant.entities.has_buff (client) is not the stock one') and Em.has_buff == hm, 'C: moved -> not applied')
   local Ea = load_entities()
   local ha = Ea.has_buff
   apply({ ['mods.stonehearth_expanded_bugfix.client_has_buff'] = true }, true)
   expect(has('client_has_buff: applied') and Ea.has_buff ~= ha, 'C: the other mod -> applied (the other mod has no fix of this bug)')
end
print('C ok')
print('PASS')
