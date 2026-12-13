-- Offline test for stonehearth_expanded_bugfix storage_count_repair (forum_dev_notes.md 2b #24, t/38726: "the item is not in the storage
-- after loading, but the storage still counts 1"). Loads the REAL stock 1.1.0.949
-- stonehearth/components/storage/storage_component.lua (its restore, 76-83, runs as it is), then stonehearth_expanded_bugfix (which sets
-- the fix when it loads, as in the game, before any storage is restored).
--  A. applied at load by default; off with false; a moved restore -> stands down (the other mod in the mod list: applied)
--  B. 3000 random consistent storages (count == valid items): fixed == stock (count, items, what the tracker got), no log
--  C. a count higher than the items held (the forum case): stock keeps it; fixed recounts, one log line each
--  D. a dead entry still in the table: stock's restore raises (the tracker asserts on it); fixed drops it, recounts, no error
--  E. a wrapper captured after the fix (as ACE's restore calls stock's through) still gets the repair
-- Usage: luarun.exe <lua dll> storage_count_repair_test.lua <stock storage_component.lua> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation 'nocount': the fix without the recount - must FAIL
local STOCK_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'nocount' then
   MOD_SRC = MOD_SRC:gsub('\n            sv%.num_items = valid\n', '\n', 1)
end
local STOCK_NAME = '@stonehearth/components/storage/storage_component.lua'

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL ' .. m) end end
local W
local Ent = {}
Ent.__index = Ent
function Ent:is_valid() return not self._dead end
function Ent:get_id() return self._id end
local function ent(id, dead) return setmetatable({ _id = id, _dead = dead }, Ent) end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, mods = opts.mods, tracked = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = nil
   local function class() local c = {}; c.__index = c; return c end
   _G.class = class
   _G._radiant = { dm = { TraceCategories = {} } }
   _G.require = function(p)
      if p == 'lib.entity_forms.entity_forms_lib' then return { get_in_world_form = function(e) return e end } end
      if p == 'radiant.lib.sv_table' then return {} end
      if p == 'constants' then return { storage = { DROP_ALL_TIMEOUT = '1h' } } end
      error('unexpected require ' .. tostring(p))
   end
   local nolog = setmetatable({}, { __index = function() return function() end end })
   _G.stonehearth = {}
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = { get_player_id = function() return 'player_1' end },
      resources = { get_mod_list = function() return W.mods or { 'radiant', 'stonehearth' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      -- the stock tracker asserts on an invalid entity (inventory_tracker -> create_key_for_entity)
      create_controller = function(name)
         if name == 'stonehearth:inventory_tracker' then
            return { add_item = function(_, item) assert(item:is_valid(), 'entity is not valid.'); W.tracked[#W.tracked + 1] = item:get_id() end }
         end
         return {}
      end,
      mods = { require = function(p)
         if p == 'stonehearth.components.storage.storage_component' then return W.SC end
         return nil
      end, load_script = function(p) error('not stubbed: ' .. tostring(p)) end },
   }
   W.SC = assert(loadstring(opts.stock_src or STOCK_SRC, STOCK_NAME))()
   W.stock_restore = W.SC.restore
   local ok, err = pcall(function()
      assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   end)
   if not ok then print('(mod load: ' .. tostring(err) .. ')') end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end

local function storage(items, num)
   local s = setmetatable({ _sv = { items = items, num_items = num }, _entity = 'crate' }, W.SC)
   return s
end
local function state(s)
   local ids = {}
   for id in pairs(s._sv.items) do ids[#ids + 1] = id end
   table.sort(ids)
   table.sort(W.tracked)
   return s._sv.num_items .. ' [' .. table.concat(ids, ',') .. '] tracked ' .. table.concat(W.tracked, ',')
end

-- A ------------------------------------------------------------------------------------------------------------------------
world()
expect(has('storage_count_repair: applied at load') and W.SC.restore ~= W.stock_restore, 'A: applied at load by default')
world({ config = { ['mods.stonehearth_expanded_bugfix.storage_count_repair'] = false } })
expect(has('storage_count_repair: NOT applied (off (mods.stonehearth_expanded_bugfix.storage_count_repair = false; default true))')
       and W.SC.restore == W.stock_restore, 'A: off when set false')
world({ mods = { 'radiant', 'stonehearth', 'aoc' } })
expect(has('storage_count_repair: applied at load') and W.SC.restore ~= W.stock_restore, 'A: the other mod in the mod list: applied (the other mod has no fix of this bug)')
world({ stock_src = '\n' .. STOCK_SRC })
expect(has('storage_count_repair: NOT applied (StorageComponent:restore is not the stock one') and W.SC.restore == W.stock_restore, 'A: moved')
print('A ok (applied at load; off; the other mod; moved)')

-- B ------------------------------------------------------------------------------------------------------------------------
math.randomseed(77)
for k = 1, 3000 do
   local n = math.random(0, 12)
   local function make() local t = {} for i = 1, n do t[100 + i] = ent(100 + i) end return t end
   world({ config = { ['mods.stonehearth_expanded_bugfix.storage_count_repair'] = false } })
   local s1 = storage(make(), n); s1:restore(); local st1 = state(s1)
   world()
   local s2 = storage(make(), n); s2:restore(); local st2 = state(s2)
   expect(st1 == st2, 'B ' .. k .. ': consistent storage differs (' .. st1 .. ' vs ' .. st2 .. ')')
   expect(not has('storage_count_repair: crate counted'), 'B ' .. k .. ': no log line for a consistent storage')
end
print('B ok (3000 consistent storages: identical to stock, no log)')

-- C ------------------------------------------------------------------------------------------------------------------------
world({ config = { ['mods.stonehearth_expanded_bugfix.storage_count_repair'] = false } })
local sc = storage({ [7] = ent(7) }, 2); sc:restore()
expect(sc._sv.num_items == 2, 'C stock: keeps counting 2 for 1 item')
world()
sc = storage({}, 1); sc:restore()
expect(sc._sv.num_items == 0 and sc:is_empty(), 'C fixed: the empty storage that counted 1 is empty')
sc = storage({ [7] = ent(7) }, 2); sc:restore()
expect(sc._sv.num_items == 1 and not sc:is_empty(), 'C fixed: 2 -> 1')
expect(count('storage_count_repair: crate counted') == 2 and has('storage_count_repair: crate counted 1 items, holds 0 (0 dead entries dropped) (1 storages repaired)'),
       'C: one log line per repaired storage')
print('C ok (stock keeps the wrong count; fixed recounts)')

-- D ------------------------------------------------------------------------------------------------------------------------
world({ config = { ['mods.stonehearth_expanded_bugfix.storage_count_repair'] = false } })
local sd = storage({ [1] = ent(1), [2] = ent(2, true) }, 2)
local okd = pcall(sd.restore, sd)
expect(not okd, 'D stock: restore raises on a dead entry')
world()
sd = storage({ [1] = ent(1), [2] = ent(2, true) }, 2)
okd = pcall(sd.restore, sd)
expect(okd and sd._sv.num_items == 1 and sd._sv.items[2] == nil and state(sd) == '1 [1] tracked 1', 'D fixed: dead entry dropped, count 1, tracker has the live one')
print('D ok (dead entry: stock raises, fixed drops it)')

-- E ------------------------------------------------------------------------------------------------------------------------
world()
local fixed_restore = W.SC.restore
W.SC.restore = function(self, ...) return fixed_restore(self, ...) end     -- as ACE's restore calls stock's (now ours) through
local se = storage({}, 3); se:restore()
expect(se._sv.num_items == 0, 'E: a wrapper captured after the fix still repairs')
print('E ok (wrapped later: still repaired)')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
