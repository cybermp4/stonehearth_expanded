-- Offline test for stonehearth_expanded_bugfix drop_all_once (stock games; on by default since 2026-11-22, off = false; catalogue C12).
-- Loads the real stock 1.1.0.949 stonehearth/components/storage/storage_component.lua (its drop_all, remove_item and
-- _on_contents_changed run as they are; the rest of the component is not used), loads stonehearth_expanded_bugfix, then:
--  A. off by default; ACE loaded (its own drop_all has the ACE fix); moved stock function: not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
--  B. on, a storage marked to be restocked (the nesting case), n = 1..32: stock places n(n+1)/2 times and every item's
--     last placement comes from the outermost loop; patched: each item placed exactly once, by the outermost call, in
--     stock's list order; same return value; storage empty; each item removed from the tracker once
--  C. not marked to be restocked, 300 random storages: patched and stock make the same calls in the same order
--  D. an error inside drop_all: the same message is raised, the flag is cleared, the next drop_all works
-- Usage: luarun.exe <lua dll> drop_all_once_stock_test.lua <stock storage_component.lua> <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local STOCK_NAME = '@stonehearth/components/storage/storage_component.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) W.calls[#W.calls + 1] = table.concat({ ... }, ' ') end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, places = {}, config = opts.config or {}, fail_place = false, pt = 0 }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.stonehearth_ace = opts.ace_loaded
   _G.class = class
   _G._radiant = { dm = { TraceCategories = {} } }
   local entity_forms_lib = { get_in_world_form = function(e) return e end }
   _G.require = function(p)
      if p == 'lib.entity_forms.entity_forms_lib' then return entity_forms_lib end
      if p == 'radiant.lib.sv_table' then return {} end
      if p == 'constants' then return { storage = { DROP_ALL_TIMEOUT = '1h' } } end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = {
      town = { get_town = function() return { get_landing_location = function() return 'landing' end } end },
      ai = { reconsider_entity = function(_, e, why) rec('reconsider', e._name, why) end },
      inventory = { get_inventory = function() return nil end },
   }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = {
         get_player_id = function(e) return e._player or 'player_1' end,
         get_world_grid_location = function(e) return e._location end,
      },
      terrain = {
         find_placement_point = function(location, a, b) W.pt = W.pt + 1; return tostring(location) .. '#' .. W.pt end,
         place_entity = function(it, p)
            if W.fail_place then error('place failed (test)') end
            W.places[#W.places + 1] = it._name
            it._placed_at = p
            rec('place', it._name)
         end,
      },
      mods = { require = function(p)
         if p == 'stonehearth.components.storage.storage_component' then return W.SC end
         return nil
      end, load_script = function() error('not stubbed') end },
   }
   W.SC = assert(loadstring(opts.stock_src or STOCK_SRC, STOCK_NAME))()
   function W.SC:_update_cancellable() end                       -- not under test
   W.stock_drop_all = W.SC.drop_all
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local next_id = 100
local function storage(n, restock)
   next_id = next_id + 1
   local efc = { get_should_restock = function() return restock end }
   local e = { _name = 'crate', _id = next_id, _location = 'here' }
   function e:get_id() return self._id end
   function e:get_component(c) if c == 'stonehearth:entity_forms' then return efc end return nil end
   local s = setmetatable({ _entity = e, _passed_items = {}, _filtered_items = {}, _inventory = nil,
                            __saved_variables = { mark_changed = function() end },
                            _sv = { items = {}, num_items = 0, capacity = 32,
                                    item_tracker = { remove_item = function(_, id) rec('tracker_remove') end } } },
                          { __index = W.SC })
   local list = {}
   for i = 1, n do
      next_id = next_id + 1
      local it = { _id = next_id, _name = 'i' .. i }
      function it:get_id() return self._id end
      function it:is_valid() return true end
      s._sv.items[it._id] = it
      s._sv.num_items = s._sv.num_items + 1
      list[i] = it
   end
   return s, list
end
local function sorted(t) local c = {} for i, v in ipairs(t) do c[i] = v end table.sort(c) return table.concat(c, ',') end
local function names(items) local c = {} for i, v in ipairs(items) do c[i] = v._name end return c end

-- A (on by default since 2026-11-22; the stock worlds below set it off explicitly)
local OFF = { ['mods.stonehearth_expanded_bugfix.drop_all_once'] = false }
world()
expect(has('drop_all_once: applied') and W.SC.drop_all ~= W.stock_drop_all, 'A: applied by default')
world({ config = OFF })
expect(has('drop_all_once: NOT applied (off (mods.stonehearth_expanded_bugfix.drop_all_once = false; default true)'), 'A: off when set false')
expect(W.SC.drop_all == W.stock_drop_all, 'A: untouched')
local ON = { ['mods.stonehearth_expanded_bugfix.drop_all_once'] = true }
world({ config = ON, other_mod = {} })
expect(has('drop_all_once: applied') and W.SC.drop_all ~= W.stock_drop_all, 'A: the other mod: applied (the other mod has no fix of this bug)')
world({ config = ON, ace_loaded = {} })
expect(has('drop_all_once: NOT applied (ACE is loaded') and W.SC.drop_all == W.stock_drop_all, 'A: stands down when ACE is loaded')
world({ config = ON, stock_src = '\n' .. STOCK_SRC })
expect(has('drop_all_once: NOT applied (StorageComponent is not the stock one'), 'A: moved')
expect(W.SC.drop_all == W.stock_drop_all, 'A: moved -> untouched')

-- B
for n = 1, 32 do
   world({ config = OFF })   -- stock
   local s, list = storage(n, true)
   local r0 = s:drop_all()
   expect(#W.places == n * (n + 1) / 2, string.format('B: stock n=%d places n(n+1)/2 times (%d)', n, #W.places))
   local tail = {}                                   -- the outermost loop places every item in list order, last
   for i = #W.places - n + 1, #W.places do tail[#tail + 1] = W.places[i] end
   local order0 = {}
   for _, it in ipairs(r0) do order0[#order0 + 1] = it._name end
   expect(table.concat(tail, ',') == table.concat(order0, ','), 'B: stock: the outermost loop places last, in list order')
   world({ config = ON })
   expect(has('drop_all_once: applied'), 'B: applied')
   local s2, list2 = storage(n, true)
   local r = s2:drop_all()
   expect(#W.places == n, string.format('B: patched n=%d places n times (%d)', n, #W.places))
   local order = {}
   for _, it in ipairs(r) do order[#order + 1] = it._name end
   expect(table.concat(W.places, ',') == table.concat(order, ','), 'B: patched places once each in list order')
   expect(sorted(W.places) == sorted(names(list2)) and #r == n, 'B: every item, same return value')
   expect(s2:is_empty(), 'B: empty')
   local removes = 0
   for _, c in ipairs(W.calls) do if c == 'tracker_remove' then removes = removes + 1 end end
   expect(removes == n, 'B: tracker removals once each')
   expect(rawget(s2, '_stonehearth_expanded_in_drop_all') == nil, 'B: flag cleared')
   expect(count('a storage asked to drop all again') == (n > 1 and 1 or 0), 'B: one log line')
end

-- C
local seed = 777
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
for round = 1, 300 do
   local n = rnd(33) - 1
   local saved, saved_id = seed, next_id
   world({ config = OFF })   -- stock
   local s = storage(n, false)
   if rnd(3) == 1 then s._entity._location = nil end
   local fb = rnd(2) == 1 and 'fb' or nil
   local r1 = s:drop_all(fb)
   local c1 = table.concat(W.calls, '|')
   seed, next_id = saved, saved_id
   world({ config = ON })
   local s2 = storage(n, false)
   if rnd(3) == 1 then s2._entity._location = nil end
   local fb2 = rnd(2) == 1 and 'fb' or nil
   local r2 = s2:drop_all(fb2)
   local c2 = table.concat(W.calls, '|')
   expect(c1 == c2, 'C: round ' .. round .. ' same calls\n stock: ' .. c1:sub(1, 300) .. '\n ours:  ' .. c2:sub(1, 300))
   expect(table.concat(names(r1), ',') == table.concat(names(r2), ','), 'C: same return value')
end

-- D
world({ config = ON })
local s = storage(4, true)
W.fail_place = true
local ok, err = pcall(s.drop_all, s)
expect(not ok and tostring(err):find('place failed (test)', 1, true), 'D: same error: ' .. tostring(err))
expect(rawget(s, '_stonehearth_expanded_in_drop_all') == nil, 'D: flag cleared')
W.fail_place = false
local s3 = storage(3, true)
expect(#s3:drop_all() == 3, 'D: next drop_all works')

print('PASS')
