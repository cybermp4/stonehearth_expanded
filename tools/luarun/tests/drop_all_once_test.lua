-- Offline test for stonehearth_expanded_ace drop_all_once (PATCH 30, opt-in; catalogue C12).
-- Loads the real ACE 0.9.6.21b monkey_patches/ace_storage_component.lua (workshop 1577375188), mixes it into a fake stock
-- StorageComponent whose other methods are stubs, so ACE's own drop_all, remove_item and _on_contents_changed run, then:
--  A. on by default; with the switch at 0: not applied, ACE's drop_all untouched
--  B. switched on, a storage marked to be restocked (the nesting case), n = 1..32 items: ACE outputs n(n+1)/2 placements
--     in n calls; patched: exactly n placements in one call, every item once, the same item set as ACE's last
--     (outermost) call, the same return value, the storage left empty, every item removed from the tracker once
--  C. not marked to be restocked (no nesting), 300 random storages: patched and ACE give the same calls in the same
--     order (removals, outputs, reconsiders) and the same return value
--  D. an error inside ACE's drop_all: the same message is raised and the next drop_all of that storage works
--  E. a moved ACE function (line shift): not applied
-- Usage: luarun.exe <lua dll> drop_all_once_test.lua <ACE ace_storage_component.lua> <stonehearth_expanded_ace_server.lua>
local ACE_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, MOD_SRC = read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACE_NAME = '@stonehearth_ace/monkey_patches/ace_storage_component.lua'

local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function rec(...) W.calls[#W.calls + 1] = table.concat({ ... }, ' ') end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, outputs = {}, config = opts.config or {}, fail_output = false, loop = {} }
   _G.aoc = opts.other_mod
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G.AceStorageComponent = nil
   local SC = {}                                                   -- stock StorageComponent: stubs only
   function SC:is_empty() return self._sv.num_items == 0 end
   function SC:is_full() return self._sv.num_items >= self._sv.capacity end
   function SC:is_undeployable() return self:is_empty() end
   function SC:_update_cancellable() end
   function SC:_consider_marking_changed() end
   function SC:reconsider_entity_in_filter_caches() end
   function SC:_auto_restock() rec('auto_restock') end
   W.SC = SC
   local entity_forms_lib = { get_in_world_form = function(e) return e end }
   _G.require = function(p)
      if p == 'stonehearth.lib.entity_forms.entity_forms_lib' then return entity_forms_lib end
      if p == 'stonehearth.components.storage.storage_component' then return SC end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = {
      town = { get_town = function() return W.town end },
      ai = { reconsider_entity = function(_, e, why) rec('reconsider', e._name, why) end },
      inventory = { get_inventory = function() return nil end },
      client_state = {},
      presence = { is_multiplayer = function() return false end },
   }
   _G.stonehearth_ace = { universal_storage = { storage_contents_changed = function() end } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(_, ev) end, trigger = function() end },
      entities = {
         get_player_id = function(e) return e._player or 'player_1' end,
         get_world_grid_location = function(e) return e._location end,
         output_spawned_items = function(items, location, a, b, options)
            if W.fail_output then error('output failed (test)') end
            local names = {}
            for i, it in ipairs(items) do names[i] = it._name end
            W.outputs[#W.outputs + 1] = names
            rec('output', table.concat(names, ','))
            return {}
         end,
      },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = function() end } end,
      mods = { require = function(p)
         if p == 'stonehearth.components.storage.storage_component' then return SC end
         return nil
      end, load_script = function() error('not stubbed') end },
   }
   local src = opts.ace_src or ACE_SRC
   local Ace = assert(loadstring(src, ACE_NAME))()
   for k, v in pairs(Ace) do if type(v) == 'function' then SC[k] = v end end   -- radiant.mixin
   W.ace_drop_all = SC.drop_all
   W.town = { remove_default_storage = function(_, id) rec('remove_default', tostring(id)) end,
              get_default_storage = function() return nil end, get_landing_location = function() return 'landing' end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   if opts.before_apply then opts.before_apply() end
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local next_id = 100
local function item(name)
   next_id = next_id + 1
   local it = { _id = next_id, _name = name, _valid = true }
   function it:get_id() return self._id end
   function it:is_valid() return self._valid end
   function it:get_uri() return 'test:item' end
   return it
end
-- a storage with n items; restock = its entity is marked to be restocked (a crate ordered moved)
local function storage(n, restock)
   next_id = next_id + 1
   local efc = { get_should_restock = function() return restock end }
   local e = { _name = 'crate', _id = next_id, _location = 'here' }
   function e:get_id() return self._id end
   function e:get_player_id() return 'player_1' end
   function e:get_component(c) if c == 'stonehearth:entity_forms' then return efc end return nil end
   local s = setmetatable({ _entity = e, _passed_items = {}, _filtered_items = {}, _inventory = nil, _storage_filter_cache = {},
                            __saved_variables = { mark_changed = function() end },
                            _sv = { items = {}, num_items = 0, capacity = 32, is_public = true,
                                    item_tracker = { remove_item = function(_, id) rec('tracker_remove', tostring(id)) end,
                                                     mark_changed = function() end } } },
                          { __index = W.SC })
   local list = {}
   for i = 1, n do
      local it = item('i' .. i)
      s._sv.items[it:get_id()] = it
      s._sv.num_items = s._sv.num_items + 1
      list[i] = it
   end
   return s, list
end
local function placements() local t = 0 for _, o in ipairs(W.outputs) do t = t + #o end return t end
local function sorted(names) local c = {} for i, v in ipairs(names) do c[i] = v end table.sort(c) return table.concat(c, ',') end
local function names_of(items) local c = {} for i, v in ipairs(items) do c[i] = v._name end return sorted(c) end

-- A: on by default; 0 -> off
world()
expect(has('drop_all_once: applied'), 'A: applied by default')
expect(W.SC.drop_all ~= W.ace_drop_all, 'A: default -> patched')
local OFF = { ['mods.stonehearth.stonehearth_expanded_drop_all_once'] = 0 }
world({ config = OFF })
expect(has('drop_all_once: NOT applied (off'), 'A: 0 -> off')
expect(W.SC.drop_all == W.ace_drop_all, 'A: 0 -> ACE drop_all untouched')

-- B: the nesting case
local ON = { ['mods.stonehearth.stonehearth_expanded_drop_all_once'] = 1 }
for n = 1, 32 do
   -- ACE
   world({ config = OFF })
   local s, list = storage(n, true)
   local r_ace = s:drop_all()
   local ace_placements, ace_calls = placements(), #W.outputs
   local ace_last = sorted(W.outputs[#W.outputs])
   expect(ace_placements == n * (n + 1) / 2, string.format('B: ACE n=%d gives n(n+1)/2 placements (%d)', n, ace_placements))
   expect(ace_calls == n, 'B: ACE one output per level')
   expect(s:is_empty(), 'B: ACE empties the storage')
   -- patched
   world({ config = ON })
   expect(has('drop_all_once: applied'), 'B: applied')
   expect(W.SC.drop_all ~= W.ace_drop_all, 'B: patched')
   local s2, list2 = storage(n, true)
   local r = s2:drop_all()
   expect(#W.outputs == 1, string.format('B: patched n=%d one output call (%d)', n, #W.outputs))
   expect(placements() == n, string.format('B: patched n=%d n placements (%d)', n, placements()))
   expect(sorted(W.outputs[1]) == names_of(list2), 'B: every item output once')
   expect(sorted(W.outputs[1]) == ace_last, 'B: same item set as ACE\'s outermost call')
   expect(#r == n and names_of(r) == names_of(list2) and #r_ace == n, 'B: same return value (all items)')
   expect(s2:is_empty() and s2._sv.num_items == 0, 'B: storage empty')
   local removes = 0
   for _, c in ipairs(W.calls) do if c:find('^tracker_remove') then removes = removes + 1 end end
   expect(removes == n, 'B: each item removed from the tracker once')
   expect(rawget(s2, '_stonehearth_expanded_in_drop_all') == nil, 'B: flag cleared')
   if n > 1 then
      expect(stonehearth_expanded_ace._drop_all_once.nested == n - 1, string.format('B: n=%d: %d nested calls skipped', n, n - 1))
   end
   expect(count('drop_all_once: a storage asked to drop all again') == (n > 1 and 1 or 0), 'B: one log line, not one per call')
   expect(count('drop_all_once: patched code is running') == 1, 'B: first-run line once')
end

-- C: no nesting: identical calls
local seed = 4242
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
for round = 1, 300 do
   local n = rnd(33) - 1
   local s_seed = seed
   world({ config = OFF })
   local s = storage(n, false)
   if rnd(4) == 1 then s._entity._location = nil end            -- fallback location / landing location paths
   local fb = rnd(2) == 1 and 'fallback' or nil
   local r1 = s:drop_all(fb)
   local calls_ace = table.concat(W.calls, '|')
   local ret_ace = names_of(r1)
   seed = s_seed
   world({ config = ON })
   local s2 = storage(n, false)
   if rnd(4) == 1 then s2._entity._location = nil end
   local fb2 = rnd(2) == 1 and 'fallback' or nil
   local r2 = s2:drop_all(fb2)
   local calls_p = table.concat(W.calls, '|')
   -- ids differ between the two worlds; strip them
   calls_ace = calls_ace:gsub('%d+', '#')
   calls_p = calls_p:gsub('%d+', '#')
   expect(calls_ace == calls_p, 'C: round ' .. round .. ': same calls as ACE\n ACE: ' .. calls_ace .. '\n ours: ' .. calls_p)
   expect(ret_ace == names_of(r2), 'C: same return value')
end

-- D: an error inside ACE's drop_all
world({ config = ON })
local s = storage(5, true)
W.fail_output = true
local ok, err = pcall(s.drop_all, s)
expect(not ok and tostring(err):find('output failed (test)', 1, true), 'D: the same error is raised: ' .. tostring(err))
expect(rawget(s, '_stonehearth_expanded_in_drop_all') == nil, 'D: flag cleared after the error')
W.fail_output = false
local s3 = storage(3, true)
local r3 = s3:drop_all()
expect(#r3 == 3 and placements() == 3, 'D: the next drop_all works')

-- E: a moved function
world({ config = ON, ace_src = '\n' .. ACE_SRC })
expect(has('drop_all_once: NOT applied (StorageComponent is not the ACE 0.9.6.21b one'), 'E: moved -> not applied')
expect(W.SC.drop_all == W.ace_drop_all, 'E: untouched')


-- F: with the other mod (D.0, 2026-12-11): ours goes in at the first game loop, outermost over the other mod's fix (a stand-in of our own:
-- a pass-through counting its calls, in a chunk named like the other mod's patch file; nothing of the other mod's code)
local function v1058_like(inner, file)
   return assert(loadstring('local inner, W = ...; return function(...) W.v1058 = W.v1058 + 1; return inner(...) end',
                            '@aoc/patches/' .. (file or 'v1058_draindepth.lua')))(inner, W)
end
local function other_case(o)
   world({ config = ON, other_mod = {}, before_apply = o.other_first and function() W.v1058 = 0; W.SC.drop_all = v1058_like(W.SC.drop_all, o.file) end })
   local at_apply = W.SC.drop_all
   if not o.other_first then
      W.v1058 = 0
      if o.file ~= false then W.SC.drop_all = v1058_like(W.SC.drop_all, o.file) end   -- The other mod installs after our apply
   end
   for _, fn in ipairs(W.loop) do fn() end
   return at_apply
end
for _, first in ipairs({ true, false }) do
   local tag = first and 'F (the other mod first)' or 'F (ours first)'
   local at_apply = other_case({ other_first = first })
   expect(has('drop_all_once: on (another mod is installed: ours goes in at the first game loop'), tag .. ': nothing at apply')
   expect(first or at_apply == W.ace_drop_all, tag .. ': ACE\'s drop_all left as it was at apply')
   expect(has('drop_all_once: with another mod\'s fix present: applied at the first game loop, after that mod\'s install (ours goes over that mod\'s drop_all, v1058_draindepth.lua)'),
          tag .. ': ours goes over the twin')
   W.outputs = {}
   local s = storage(8, true)
   local r = s:drop_all()
   expect(placements() == 8 and #r == 8 and W.v1058 == 1, tag .. ': 8 items placed once, the twin reached by the outer drain only (' .. placements() .. ' / ' .. W.v1058 .. ')')
end
other_case({ file = false })
expect(has('drop_all_once: with another mod\'s fix present: applied at the first game loop, after that mod\'s install') and not has('ours goes over that mod\'s drop_all'), 'F: the twin off: ours over ACE\'s')
W.outputs = {}
local sf = storage(6, true)
sf:drop_all()
expect(placements() == 6, 'F: the twin off: fixed')
other_case({ file = '../../other_mod/x.lua' })
expect(has('drop_all_once: with another mod\'s fix present: NOT applied at the first game loop'), 'F: another mod over drop_all: ours stays out')
world({ config = { ['mods.stonehearth.stonehearth_expanded_drop_all_once'] = 0 }, other_mod = {} })
expect(has('drop_all_once: NOT applied (off') and not has('drop_all_once: on (another mod is installed'), 'F: off with the other mod: nothing deferred')

-- G: the other mod's fix (another bug: restock requeue back-off) wraps remove_item. Seen in game 2026-12-11 (the other mod (0.99.7)): ours
-- stayed out. Now accepted with the other mod in both orders (a stand-in of our own: a pass-through counting its calls, in a chunk
-- named like the other mod's patch file; nothing of the other mod's code); another mod there, or the twin's file without the other mod: ours stays out
-- and the log names the slot.
local function v848_like(inner, file)
   return assert(loadstring('local inner, W = ...; return function(...) W.v848 = W.v848 + 1; return inner(...) end',
                            '@aoc/patches/' .. (file or 'v848_requeueback.lua')))(inner, W)
end
for _, first in ipairs({ true, false }) do
   local tag = first and 'G (the twin before our apply)' or 'G (the twin after our apply)'
   world({ config = ON, other_mod = {}, before_apply = first and function() W.v848 = 0; W.SC.remove_item = v848_like(W.SC.remove_item) end })
   if not first then W.v848 = 0; W.SC.remove_item = v848_like(W.SC.remove_item) end
   W.v1058 = 0; W.SC.drop_all = v1058_like(W.SC.drop_all)          -- too, as in game
   for _, fn in ipairs(W.loop) do fn() end
   expect(has('drop_all_once: with another mod\'s fix present: applied at the first game loop, after that mod\'s install (ours goes over that mod\'s drop_all, v1058_draindepth.lua)'),
          tag .. ': applied over the twin with the twin on remove_item')
   W.outputs = {}
   local s = storage(8, true)
   local r = s:drop_all()
   expect(placements() == 8 and #r == 8 and W.v1058 == 1 and W.v848 == 8 and s._sv.num_items == 0,
          tag .. ': 8 items placed once, the twin reached once, the twin on every removal (' .. placements() .. ' / ' .. W.v1058 .. ' / ' .. W.v848 .. ')')
end
world({ config = ON, other_mod = {} })
W.v848 = 0; W.SC.remove_item = v848_like(W.SC.remove_item, '../../other_mod/y.lua')
for _, fn in ipairs(W.loop) do fn() end
expect(has('drop_all_once: with another mod\'s fix present: NOT applied at the first game loop') and has('not ACE\'s: remove_item'), 'G: another mod over remove_item: ours stays out, slot named')
expect(W.SC.drop_all == W.ace_drop_all, 'G: another mod over remove_item: drop_all untouched')
world({ config = ON, before_apply = function() W.v848 = 0; W.SC.remove_item = v848_like(W.SC.remove_item) end })
expect(has('drop_all_once: NOT applied (StorageComponent is not') and has('not ACE\'s: remove_item'), 'G: the twin\'s file without the other mod: not accepted')

print('PASS')
