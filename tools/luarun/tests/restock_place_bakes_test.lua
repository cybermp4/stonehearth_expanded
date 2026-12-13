-- Offline test for three base-game fixes baked into our patched stock files (RC 3, round 3, package P3), with the shared
-- helper patches\smod_new\stonehearth\stonehearth_expanded\baked.lua. Games with ACE load ACE's own copies of the first two
-- files, and ACE replaces the third's run, so these run in games without ACE (stonehearth_expanded_ace has the ACE twins):
--   errand_valid_window (switch)     services/server/inventory/restock_director.lua :25, :613, :618, :621, :635
--   place_type_idle_timer (no switch) ai/actions/place_item_type_on_structure_2.lua :2, :92, :142
--   place_turned_envelope (switch)   ai/actions/place_carrying_on_structure_adjacent_action.lua :10, :20, :54, :116
--  A. each file: stock's line count, only the listed lines differ, every function head and end at stock's line;
--  B. stock's and the patched file, each loaded whole in a chunk named like the game file, on the same scripted inputs:
--     the restock errand cases of stonehearth_expanded_ace PATCH 208's offline test (one check per game second for 100 s;
--     the item stored, the storage's filter changed, the item no longer passing, the item gone, a wall, all inside the
--     window); a worker thinking with no placement requested, then a request, and a list run through; a turned item
--     placed next to building envelopes (where it lies turned, where it would lie unturned, unturned, ghost elsewhere);
--  C. the switches off (0, "0", "off", false, "false"): stock's behaviour; no helper module: stock's behaviour;
--  E. the slot check: a twin file's function over the patched slot is taken back (no ACE), left in a game with ACE
--     (ACE replaces these); the envelope fix lists no twin (the other copy carries a second fix): never taken back.
-- Usage: luarun.exe <lua dll> restock_place_bakes_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua> [mutation]
--   mutation (each must FAIL): window_sec (the window in game milliseconds as stock) | no_recheck (inside the window
--   nothing is checked, as stock) | empty_inverted (the empty-list test inverted) | envelope_unturned (the item's shape never
--   turned) | no_location_check (turned even when the ghost is not at the location) |
--   helper_nil_unchecked (the require line without its type check)
local STOCK_DIR, PATCHED_DIR, BAKED_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
assert(STOCK_DIR and PATCHED_DIR and BAKED_PATH, 'usage: see the header')
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local REL = { rd = 'stonehearth/services/server/inventory/restock_director.lua', pit = 'stonehearth/ai/actions/place_item_type_on_structure_2.lua',
              pc = 'stonehearth/ai/actions/place_carrying_on_structure_adjacent_action.lua' }
local SRC = { stock = {}, patched = {} }
for k, rel in pairs(REL) do
   SRC.stock[k] = read(STOCK_DIR .. '/' .. rel:gsub('^stonehearth/', ''))
   SRC.patched[k] = read(PATCHED_DIR .. '/' .. rel)
end
local BAKED_SRC = read(BAKED_PATH)
local A_SRC = { rd = SRC.patched.rd, pit = SRC.patched.pit, pc = SRC.patched.pc }
local function mutate(which, from, to)
   local src = SRC.patched[which]
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   SRC.patched[which] = src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
if MUTATION == 'window_sec' then
   mutate('rd', '<= ERRAND_VALIDITY_CACHE_EXPIRY_SEC * 1000 and', '<= ERRAND_VALIDITY_CACHE_EXPIRY_SEC and')
elseif MUTATION == 'no_recheck' then
   mutate('rd', 'if main_item and main_item:is_valid() and storage and storage:is_valid() and fast_call_filter_fn', 'if true or fast_call_filter_fn')
elseif MUTATION == 'empty_inverted' then
   mutate('pit', 'if next(item_types) == nil then', 'if next(item_types) ~= nil then')
elseif MUTATION == 'envelope_unturned' then
   mutate('pc', "stonehearth_expanded_baked.on('place_turned_envelope') and", "false and")
elseif MUTATION == 'no_location_check' then
   mutate('pc', 'at.x == loc.x and at.y == loc.y and at.z == loc.z', 'true')
elseif MUTATION == 'helper_nil_unchecked' then
   mutate('rd', " stonehearth_expanded_baked_ok = stonehearth_expanded_baked_ok and type(stonehearth_expanded_baked) == 'table'", '')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local noop = function() end

-- A: the files ----------------------------------------------------------------------------------------------------------------
do
   local want = { rd = '25,613,618,621,635', pit = '2,92,142', pc = '10,20,54,116' }
   for _, k in ipairs({ 'rd', 'pit', 'pc' }) do
      local S, P = lines_of(SRC.stock[k]), lines_of(A_SRC[k])
      expect(#S == #P, 'A ' .. k .. ': same line count (' .. #S .. ' / ' .. #P .. ')')
      local differ = {}
      for i = 1, math.max(#S, #P) do if S[i] ~= P[i] then differ[#differ + 1] = i end end
      expect(table.concat(differ, ',') == want[k], 'A ' .. k .. ': only lines ' .. want[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
      local moved = 0
      for i, l in ipairs(S) do
         if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and P[i] ~= l then moved = moved + 1 end
      end
      expect(moved == 0, 'A ' .. k .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
      for i, l in ipairs(P) do
         if l ~= S[i] then
            expect(not l:lower():find('aoc', 1, true) and not l:find('V%-%d') and not l:find('[\128-\255]'),
                   'A ' .. k .. ':' .. i .. ': no other mod\'s name or fix number, ASCII only')
         end
      end
   end
end

-- the world -------------------------------------------------------------------------------------------------------------------
local W
local Ent = {}
Ent.__index = Ent
function Ent:get_id() return self.id end
function Ent:is_valid() return not self.dead end
function Ent:get_component(n) return self.comps and self.comps[n] end
function Ent:get(n) return self.comps and self.comps[n] end
function Ent:get_uri() return self.uri or 'item' end
function Ent:get_player_id() return self.player_id end
function Ent:add_component(n)
   self.comps = self.comps or {}
   self.comps[n] = self.comps[n] or setmetatable({}, { __index = function(t, k) return function(s) return s end end })
   return self.comps[n]
end
local next_id = 1000
local function ent(f) f = f or {}; next_id = next_id + 1; f.id = f.id or next_id; return setmetatable(f, Ent) end
local Pm = {}
Pm.__index = Pm
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, Pm) end
Pm.__add = function(a, b) return P(a.x + b.x, a.y + b.y, a.z + b.z) end
Pm.__sub = function(a, b) return P(a.x - b.x, a.y - b.y, a.z - b.z) end
Pm.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
-- a region: a list of cells; translated moves it; the engine's local_to_world turns it by the entity's facing, then moves it
local Rm = {}
Rm.__index = Rm
local function R(cells) return setmetatable({ cells = cells }, Rm) end
function Rm:translated(p) local out = {}; for i, c in ipairs(self.cells) do out[i] = c + p end; return R(out) end
local function turn(c, deg)                                         -- quarter turns about y
   local q = math.floor(((deg or 0) % 360) / 90)
   local x, z = c.x, c.z
   for _ = 1, q do x, z = -z, x end
   return P(x, c.y, z)
end

local function class() local c = {}; c.__index = c; return c end

local function world(which, opts)
   opts = opts or {}
   W = { log = {}, listen = {}, loop = {}, config = opts.config or {}, now = 0, timers = {}, outputs = 0, envelopes = {} }
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.class = class
   _G._radiant = {
      om = { Entity = 'Entity' }, csg = { Point3 = {} },
      sim = { topology = { are_connected = function() return true end } },
      queue = {},
   }
   local constants = {
      inventory = { MAX_SIGNIFICANT_PATH_LENGTH = 64, MAX_COUNT_FOR_NOVEL_ITEMS = 1, MIN_COUNT_FOR_PLENTIFUL_ITEMS = 1,
                    restock_director = { ERRAND_VALIDITY_CACHE_EXPIRY_SEC = 20, ITEM_RATING_CACHE_RESET_INTERVAL_SEC = 60 } },
      ai = { RESERVATION_LEASE_NAME = 'lease' },
   }
   _G.require = function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if opts.no_helper then error('module not found: ' .. p) end
         if opts.nil_helper then return nil end                       -- the game's require answers nil for a missing module
         return W.baked
      end
      if p == 'lib.entity_forms.entity_forms_lib' then return {} end
      if p == 'stonehearth.constants' then return constants end
      if p == 'components.material.material' or p == 'services.server.inventory.nearby_item_search' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   local chain = {}
   function chain:execute() return self end
   W.town = { get_requested_placement_tasks = function() return W.tasks end, remove_town_tasks_on_item = noop }
   _G.stonehearth = {
      ai = { fast_call_filter_fn = function(_, fn, item) return fn(item) end,
             filter_from_key = function(_, _, key, fn) return fn end,
             create_compound_action = function(_, cls) W.PIT = cls; return chain end,
             reconsider_entity = noop,
             ENTITY = 'ENTITY', PREV = {}, BACK = function() return {} end },
      town = { get_town = function() return W.town end },
   }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end, is_a = function() return true end },
      gamestate = { now = function() return W.now end },
      events = {
         listen = function(obj, ev, a, b)
            local l = { obj = obj, ev = ev, fn = function(...) if b then return b(a, ...) end return a(...) end }
            W.listen[#W.listen + 1] = l
            return { destroy = function() l.dead = true end }
         end,
         trigger = noop, trigger_async = noop,
      },
      set_realtime_timer = function(name, ms, fn)
         local t = { name = name, ms = ms, fn = fn }
         function t:destroy() self.dead = true end
         W.timers[#W.timers + 1] = t
         return t
      end,
      entities = {
         exists = function(e) return e ~= nil and e:is_valid() end, exists_in_world = function() return false end,
         get_world_location = function(e) return e.loc end, get_world_grid_location = function(e) return e.loc end,
         get_work_player_id = function() return 'A' end, get_carrying = function(e) return e.carrying end,
         get_item_quality = function() return 1 end, destroy_entity = function(e) e.dead = true end,
         get_entity_data = function() return nil end, remove_carrying = function(e) e.carrying = nil end,
         add_child = function(parent, child) child.parent = parent end,
         local_to_world = function(region, e)
            if W.l2w_raises then error('local_to_world') end
            local out = {}
            for i, c in ipairs(region.cells) do out[i] = turn(c, e.facing) + e.loc end
            return R(out)
         end,
      },
      terrain = {
         is_supported = function() return true end,
         get_entities_in_region = function(region, filter)
            W.tested = region
            local out = {}
            for _, env in ipairs(W.envelopes) do
               for _, c in ipairs(region.cells) do
                  if c == env.loc and filter(env) then out[env.id] = env end
               end
            end
            return out
         end,
      },
      empty = function(t) return next(t) == nil end,
      effects = { run_effect = noop },
      verify = noop,
      _root_entity = 'root',
      on_game_loop_once = function(name, fn) W.loop[#W.loop + 1] = fn end,
   }
   W.baked = assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua'))()
   local src = SRC[which]
   W.RD = assert(loadstring(src.rd, '@' .. REL.rd))()
   assert(loadstring(src.pit, '@' .. REL.pit))()
   W.PC = assert(loadstring(src.pc, '@' .. REL.pc))()
   return W
end
local function game_loop() local fns = W.loop; W.loop = {}; for _, fn in ipairs(fns) do fn() end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local OFFS = { 0, '0', 'off', false, 'false' }

-- B/C: errand_valid_window --------------------------------------------------------------------------------------------------
local function errand_case(which, opts)
   opts = opts or {}
   world(which, opts)
   local item = ent({ _restockable = true, _valid = true })
   local storage = ent()
   local topo, reach = 0, true
   local d = setmetatable({ _errand_last_validated = {}, _storage_filters = { [storage:get_id()] = 'f1' },
                            _is_restockable_predicate = function(i) return i._restockable end }, { __index = W.RD })
   d._are_reachable = function() topo = topo + 1; return reach end
   local errand = { main_item = item, storage = storage, filter_key = 'f1', filter_fn = function(i) return i._valid end }
   local results = {}
   for t = 1, opts.seconds or 30 do
      W.now = t * 1000                                               -- radiant.gamestate.now: game milliseconds
      if opts.at == t then opts.change(item, d, storage, function(v) reach = v end) end
      results[t] = d:_is_errand_valid(7, errand)
   end
   game_loop()
   return { topo = topo, r = results }
end
local CHANGES = {
   stored = function(item) item._restockable = false end,
   filter = function(_, d, storage) d._storage_filters[storage:get_id()] = 'f2' end,
   no_pass = function(item) item._valid = false end,
   gone = function(item) item.dead = true end,
   wall = function(_, _, _, set_reach) set_reach(false) end,
}
local function same(a, b, n) for t = 1, n do if a.r[t] ~= b.r[t] then return false end end return a.topo == b.topo end
do
   local s, f = errand_case('stock', { seconds = 100 }), errand_case('patched', { seconds = 100 })
   expect(s.topo == 100, 'B stock: 100 checks 1 game second apart: 100 reachability queries (the 20 ms window never hits) (' .. s.topo .. ')')
   local all = true
   for t = 1, 100 do all = all and f.r[t] == true and s.r[t] == true end
   expect(all and f.topo == 5, 'B: 5 reachability queries (one per 21 game seconds), all valid as stock (' .. f.topo .. ')')
   expect(has('baked: errand_valid_window: an errand checked inside the window skipped the reachability query') ~= nil
          and has('baked: errand_valid_window: on (_is_errand_valid, ' .. REL.rd .. ':614-634: in its slot)') ~= nil, 'B: ran and slot lines')
   local s1, f1 = errand_case('stock', { at = 5, change = CHANGES.stored }), errand_case('patched', { at = 5, change = CHANGES.stored })
   expect(s1.r[5] == false and f1.r[5] == false, 'B: the item stored inside the window: not valid, as stock')
   local s2, f2 = errand_case('stock', { at = 5, change = CHANGES.filter }), errand_case('patched', { at = 5, change = CHANGES.filter })
   expect(s2.r[5] == false and f2.r[5] == false, 'B: the storage\'s filter changed inside the window: not valid, as stock')
   local s3, f3 = errand_case('stock', { at = 5, change = CHANGES.no_pass }), errand_case('patched', { at = 5, change = CHANGES.no_pass })
   expect(s3.r[5] == false and f3.r[5] == false, 'B: the item no longer passing the errand\'s filter: not valid, as stock')
   local s4, f4 = errand_case('stock', { at = 5, change = CHANGES.gone }), errand_case('patched', { at = 5, change = CHANGES.gone })
   expect(s4.r[5] == f4.r[5] and f4.topo == 27, 'B: the item gone inside the window: each check runs the full check and answers as stock (' .. tostring(f4.r[5]) .. ', ' .. f4.topo .. ' queries)')
   local s5, f5 = errand_case('stock', { at = 5, change = CHANGES.wall }), errand_case('patched', { at = 5, change = CHANGES.wall })
   expect(s5.r[5] == false and f5.r[5] == true and f5.r[21] == true and f5.r[22] == false,
          'B: a wall: stock sees it at once, ours within 21 game seconds (the documented trade)')
   for _, v in ipairs(OFFS) do
      local cfg = { ['mods.stonehearth.stonehearth_expanded_errand_valid_window'] = v }
      local ok = same(errand_case('stock', { seconds = 100 }), errand_case('patched', { seconds = 100, config = cfg }), 100)
      expect(has('baked: errand_valid_window: off (') ~= nil, 'C switch ' .. tostring(v) .. ': the off line')
      for _, ch in pairs(CHANGES) do
         ok = ok and same(errand_case('stock', { at = 5, change = ch }), errand_case('patched', { at = 5, change = ch, config = cfg }), 30)
      end
      expect(ok, 'C switch ' .. tostring(v) .. ': every case as stock (results and reachability queries)')
   end
   for _, how in ipairs({ 'no_helper', 'nil_helper' }) do
      local ok = same(errand_case('stock', { seconds = 100 }), errand_case('patched', { seconds = 100, [how] = true }), 100)
      for _, ch in pairs(CHANGES) do ok = ok and same(errand_case('stock', { at = 5, change = ch }), errand_case('patched', { at = 5, change = ch, [how] = true }), 30) end
      expect(ok, 'C ' .. how .. ' (no helper module / the game\'s require answering nil): every case as stock')
   end
end

-- B/C: place_type_idle_timer ------------------------------------------------------------------------------------------------
local function idle_case(which, opts)
   opts = opts or {}
   world(which, opts)
   W.tasks = {}
   local ai = { set_think_output = function() W.outputs = W.outputs + 1 end, set_utility = noop, clear_think_output = noop, reject = noop }
   local entity = ent()
   local a = setmetatable({}, { __index = W.PIT })
   a:start_thinking(ai, entity, {})
   local r = { timers0 = #W.timers }
   for _ = 1, 5 do                                                    -- 10 s with nothing requested
      local live = {}
      for _, t in ipairs(W.timers) do if not t.dead and not t.fired then live[#live + 1] = t end end
      for _, t in ipairs(live) do t.fired = true; t.fn() end
   end
   r.timers_idle = #W.timers
   W.tasks['u:any'] = { count = 1, iconic_uri = 'u', quality = -1 }   -- a request (town.lua:603-617), then its event
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth:town:place_item_types_changed' and not l.dead then l.fn() end end
   r.outputs = W.outputs
   local live_after = 0
   for _, t in ipairs(W.timers) do if not t.dead and not t.fired and t.name == 'place_item_type_2 restart' then live_after = live_after + 1 end end
   r.restart_live = live_after
   -- the list run through: the cursor wraps, stock's restart timer (unchanged)
   local before = #W.timers
   a:_try_next_entry(ai, entity)
   r.wrap_timer = (W.timers[#W.timers] and W.timers[#W.timers].name == 'place_item_type_2 restart' and #W.timers > before)
   a:stop_thinking(ai, entity, {})
   game_loop()
   return r
end
do
   local s, f = idle_case('stock'), idle_case('patched')
   expect(s.timers0 == 1 and s.timers_idle == 6, 'B stock: with nothing requested a restart timer every 2 s (' .. s.timers0 .. ', ' .. s.timers_idle .. ')')
   expect(f.timers0 == 0 and f.timers_idle == 0, 'B: with nothing requested no timer (' .. f.timers0 .. ', ' .. f.timers_idle .. ')')
   expect(s.outputs == 1 and f.outputs == 1 and f.restart_live == 0 and s.restart_live == 0, 'B: a request: the next entry tried at once, as stock')
   expect(s.wrap_timer and f.wrap_timer, 'B: a list run through: the restart timer as stock')
   expect(has('baked: place_type_idle_timer: no placement requested') ~= nil
          and has('baked: place_type_idle_timer: on (no switch; _try_next_entry, ' .. REL.pit .. ':84-141: in its slot)') ~= nil, 'B: ran and slot lines')
   for _, how in ipairs({ 'no_helper', 'nil_helper' }) do
      local n = idle_case('patched', { [how] = true })
      expect(n.timers0 == 0 and n.timers_idle == 0 and n.outputs == 1 and #W.log == 0, 'B ' .. how .. ': the fix still runs (one line, no switch), no log')
   end
end

-- B/C: place_turned_envelope --------------------------------------------------------------------------------------------------
local BAR = { P(0, 0, 0), P(1, 0, 0), P(2, 0, 0) }                  -- the item's collision region in its own frame
local function place_case(which, o)
   world(which, o)
   local L = P(10, 5, 10)
   local structure = ent({ loc = P(0, 5, 0) })
   local root = ent({ comps = { region_collision_shape = { get_region = function() return { get = function() return R(BAR) end } end } } })
   local carrying = ent({ uri = 'icon', comps = { ['stonehearth:iconic_form'] = { get_root_entity = function() return root end } } })
   local options = { iconic_uri = 'icon', location = L, rotation = o.rotation, structure = structure, ignore_envelope = o.ignore }
   local ghost = ent({ loc = o.ghost_at or L, facing = o.facing or o.rotation,
                       comps = { ['stonehearth:ghost_form'] = { get_placement_info = function() return options end, get_requested_quality = function() return nil end } } })
   local worker = ent({ carrying = carrying })
   for _, c in ipairs(o.env or {}) do W.envelopes[#W.envelopes + 1] = ent({ uri = 'stonehearth:build2:entities:envelope', loc = L + c }) end
   W.l2w_raises = o.raises
   local ai = { abort = function(_, msg) error({ abort = msg }) end, unprotect_argument = noop, execute = noop }
   local ok, err = pcall(W.PC.run, W.PC, ai, worker, { ghost = ghost })
   game_loop()
   if ok then return 'placed' end
   if type(err) == 'table' then return 'abort: ' .. err.abort end
   return 'error: ' .. tostring(err)
end
local ENV_TURNED, ENV_UNTURNED = { P(0, 0, 2) }, { P(2, 0, 0) }      -- turned 90: the bar lies along z
local CASES = {
   { name = 'turned 90, envelope where it lies turned', rotation = 90, env = ENV_TURNED, stock = 'placed', fixed = 'abort: tried placing an item in a building envelope' },
   { name = 'turned 90, envelope where it would lie unturned', rotation = 90, env = ENV_UNTURNED, stock = 'abort: tried placing an item in a building envelope', fixed = 'placed' },
   { name = 'unturned', rotation = 0, env = ENV_UNTURNED, stock = 'abort: tried placing an item in a building envelope', fixed = 'abort: tried placing an item in a building envelope' },
   { name = 'unturned, envelope off the item', rotation = 0, env = ENV_TURNED, stock = 'placed', fixed = 'placed' },
   { name = 'turned 360', rotation = 360, facing = 360, env = ENV_UNTURNED, stock = 'abort: tried placing an item in a building envelope', fixed = 'abort: tried placing an item in a building envelope' },
   { name = 'turned 90, ghost elsewhere', rotation = 90, ghost_at = P(3, 5, 3), env = ENV_UNTURNED, stock = 'abort: tried placing an item in a building envelope', fixed = 'abort: tried placing an item in a building envelope' },
   { name = 'turned 90, local_to_world raises', rotation = 90, raises = true, env = ENV_UNTURNED, stock = 'abort: tried placing an item in a building envelope', fixed = 'abort: tried placing an item in a building envelope' },
   { name = 'turned 270, envelope where it lies turned', rotation = 270, env = { P(0, 0, -2) }, stock = 'placed', fixed = 'abort: tried placing an item in a building envelope' },
   { name = 'turned 90, envelope ignored', rotation = 90, ignore = true, env = ENV_TURNED, stock = 'placed', fixed = 'placed' },
   { name = 'no rotation given', rotation = nil, env = ENV_UNTURNED, stock = 'abort: tried placing an item in a building envelope', fixed = 'abort: tried placing an item in a building envelope' },
}
do
   for _, c in ipairs(CASES) do
      local s, f = place_case('stock', c), place_case('patched', c)
      expect(s == c.stock and f == c.fixed, 'B envelope, ' .. c.name .. ': stock ' .. s .. ', fixed ' .. f)
      for _, v in ipairs(OFFS) do
         local cc = setmetatable({ config = { ['mods.stonehearth.stonehearth_expanded_place_turned_envelope'] = v } }, { __index = c })
         local off = place_case('patched', cc)
         expect(off == c.stock, 'C switch ' .. tostring(v) .. ', ' .. c.name .. ': as stock (' .. off .. ')')
      end
      for _, how in ipairs({ 'no_helper', 'nil_helper' }) do
         local nh = place_case('patched', setmetatable({ [how] = true }, { __index = c }))
         expect(nh == c.stock, 'C ' .. how .. ', ' .. c.name .. ': as stock (' .. nh .. ')')
      end
   end
   place_case('patched', CASES[1])
   expect(has('baked: place_turned_envelope: a turned item\'s envelope test used its shape as placed') ~= nil
          and has('baked: place_turned_envelope: on (run, ' .. REL.pc .. ':21-115: in its slot)') ~= nil, 'B: ran and slot lines')
end

-- E: the slot check ---------------------------------------------------------------------------------------------------------
local function twin(file, inner) return assert(loadstring('local inner = ...; return function(...) return inner(...) end', '@mods/aoc/patches/' .. file))(inner) end
do
   world('patched')
   local rd, pit, pc = W.RD._is_errand_valid, W.PIT._try_next_entry, W.PC.run
   W.RD._is_errand_valid = twin('v1104_validwindow.lua', rd)
   W.PIT._try_next_entry = twin('v450_fix.lua', pit)
   local pc_twin = twin('v936_envelopeturn.lua', pc)
   W.PC.run = pc_twin
   game_loop()
   expect(W.RD._is_errand_valid == rd and has('errand_valid_window: on (_is_errand_valid, ' .. REL.rd .. ':614-634: took it back from') ~= nil,
          'E: errand_valid_window: the twin over it: taken back, said')
   expect(W.PIT._try_next_entry == pit and has('place_type_idle_timer: on (no switch; _try_next_entry, ' .. REL.pit .. ':84-141: took it back from') ~= nil,
          'E: place_type_idle_timer: the twin over it: taken back, said')
   expect(W.PC.run == pc_twin and has('place_turned_envelope: NOT in its slot: run is held by mods/aoc/patches/v936_envelopeturn.lua') ~= nil,
          'E: place_turned_envelope: the other copy (no twin listed): left, said')
   world('patched', { ace = true })
   local t1 = twin('v1104_validwindow.lua', W.RD._is_errand_valid)
   W.RD._is_errand_valid = t1
   local t2 = twin('v450_fix.lua', W.PIT._try_next_entry)
   W.PIT._try_next_entry = t2
   game_loop()
   expect(W.RD._is_errand_valid == t1 and W.PIT._try_next_entry == t2 and count('in a game with ACE') == 2,
          'E: in a game with ACE (which replaces these): the twins left, said')
   world('patched', { config = { ['mods.stonehearth.stonehearth_expanded_errand_valid_window'] = 'off' } })
   local t3 = twin('v1104_validwindow.lua', W.RD._is_errand_valid)
   W.RD._is_errand_valid = t3
   game_loop()
   expect(W.RD._is_errand_valid == t3 and has('errand_valid_window: off (') ~= nil, 'E: errand_valid_window off: the twin left')
   world('patched')
   local nameless = assert(loadstring('local inner = ...; return function(...) return inner(...) end'))(W.RD._is_errand_valid)
   W.RD._is_errand_valid = nameless
   game_loop()
   expect(W.RD._is_errand_valid == nameless and has('errand_valid_window: NOT in its slot') ~= nil, 'E: a function with no chunk name: left, said')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
