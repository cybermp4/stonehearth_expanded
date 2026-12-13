-- Offline test for stonehearth_expanded_buildfix unveil_when_clear and unveil_once (both on by default since 2026-11-22, GAMEPLAY; partly,
-- catalogue F4). Loads the real stock 1.1.0.949 components/building2/building_completion_job.lua (start, restore,
-- _start_run_to_root_activity, _start_unveil, _poof_next_supports, _finish_unveil, destroy run as they are) with a fake
-- town, building, AI task groups (their callbacks stop once the celebration AI is removed), terrain and a real-time
-- clock (ms steps), then:
--  A. both switched off (= false): not applied; default: both applied. Every stock run sets both off; each "alone" run
--     sets the other one off
--  B. 2,000 random finished buildings (0-4 citizens in the building's box, connected or not, reaching the root point at
--     random times or never; citizens on scaffolding / ladders getting off at random times or never; celebration or
--     not; 0-12 ladders, 0-15 scaffolding blocks), each run as stock and with:
--     B1 both switches: after the unveil starts, the same actions in the same order as stock (up to stock's second
--        unveil, where it has one); nobody in the box: the unveil starts after 1 s (stock: 30 s), unless someone stands on
--        a support; nobody on a support when stock would start: the same moment as stock; someone on one then: the first
--        check (1 s steps, or a citizen reaching the root point) with nobody on one, at most 30 s (+1 check) later; never
--        earlier than stock's moment (except the nobody case); supports down under someone only after the 30 s; one unveil
--     B2 unveil_when_clear alone: the same moment as B1; a later call still unveils again, as stock
--     B3 unveil_once alone: stock's moment and calls, stock's actions up to its second call, every later call left out
--  C. (unveil_when_clear alone, and both) destroyed while waiting: the wait stops, no unveil afterwards; saved while
--     waiting and loaded (timer handles come back as plain data, no live timers): destroy works, restore drops the dead
--     wait and finishes the unveil as stock, destroy after it works
--  D. The other mod / moved: not applied
-- Usage: luarun.exe <lua dll> unveil_when_clear_test.lua <stock building_completion_job.lua> <stonehearth_expanded_buildfix_server.lua>
local STOCK_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, MOD_SRC = read(STOCK_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local FILE = 'stonehearth/components/building2/building_completion_job.lua'

local W
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function act(s) if W.unveiled_at then W.acts[#W.acts + 1] = s end end

local PM = {}
PM.__index = PM
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
PM.__add = function(a, b) return P(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P(a.x - b.x, a.y - b.y, a.z - b.z) end
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
local function box(lo, hi)
   local b = { lo = lo, hi = hi }
   function b:inflated(d) return box(self.lo - d, self.hi + d) end
   function b:contains(p) return p.x >= self.lo.x and p.x <= self.hi.x and p.y >= self.lo.y and p.y <= self.hi.y and p.z >= self.lo.z and p.z <= self.hi.z end
   function b:get_centroid() return P((self.lo.x + self.hi.x) / 2, (self.lo.y + self.hi.y) / 2, (self.lo.z + self.hi.z) / 2) end
   function b:get_area() return 1 end
   return b
end

local function new_timer(ms, fn, every)
   local t = { due = W.ms + ms, fn = fn, every = every, alive = true, n = #W.timers + 1 }
   function t:destroy() self.alive = false end
   W.timers[#W.timers + 1] = t
   return t
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, ms = 0, timers = {}, acts = {}, loc = {}, cells = {}, next_id = 100,
         notify = {} }
   _G.stonehearth_expanded_buildfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G._radiant = { csg = { Point3 = setmetatable({ unit_y = P(0, 1, 0) }, { __call = function(_, x, y, z) return P(x, y, z) end }) },
                   math = { get_default_rng = function() return {} end },
                   sim = { topology = { are_connected = function(c) return c._connected end } } }
   _G.require = function(p)
      if p == 'lib.csg.csg_lib' then return {} end
      if p == 'constants' then return { construction = {} } end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = {
      town = { get_town = function() return W.town end },
      ai = { inject_ai = function(_, c) return { destroy = function() act('uninject ' .. c._id); W.uninjected[c._id] = true end } end },
   }
   _G.radiant = {
      class = function() return class() end,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(_, ev) act('event ' .. ev); W.finished_at = W.finished_at or W.ms end },
      set_realtime_timer = function(name, ms, fn) return new_timer(ms, fn, nil) end,
      set_realtime_interval = function(name, ms, fn) return new_timer(ms, fn, ms) end,
      get_realtime = function() return W.ms / 1000 end,
      empty = function(t) return next(t) == nil end,
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      effects = { run_effect = function(e, name) act('effect ' .. name .. ' ' .. tostring(e._id)) end },
      entities = {
         get_player_id = function() return 'player_1' end,
         get_world_grid_location = function(e) local p = W.loc[e]; return p and P(p.x, p.y, p.z) end,
         create_entity = function(uri) W.next_id = W.next_id + 1; return { _id = W.next_id, _uri = uri } end,
         destroy_entity = function(e) act('destroy ' .. tostring(e._id)); e._dead = true end,
         get_world_bounds = function(e) return box(e._pos, e._pos) end,
         teleport_items = function(list) act('teleport ' .. #list) end,
         get_category = function() return 'none' end,
      },
      terrain = {
         place_entity_at_exact_location = function(e, p) act('place ' .. e._id) end,
         get_entities_at_point = function(p) local e = W.cells[key(p)]; if e and not e._dead then return { [e._id] = e } end return {} end,
         get_entities_in_cube = function() return {} end,
      },
      mods = { require = function(p) assert(p == 'stonehearth.components.building2.building_completion_job'); return W.BCJ end },
   }
   W.BCJ = assert(loadstring(opts.src or STOCK_SRC, '@' .. FILE))()
   W.stock_unveil = W.BCJ._start_unveil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/buildfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a scenario (the same entities and times for both runs)
local function scenario(seed)
   local s = seed
   local function rnd(k) s = (s * 16807) % 2147483647; return s % k + 1 end
   local sc = { citizens = {}, ladders = rnd(13) - 1, scaffolding = rnd(16) - 1, nodes = rnd(16) + 4, hours = rnd(6) + 2 }
   for i = 1, rnd(5) - 1 + rnd(3) - 1 do
      local c = { id = i, inside = rnd(4) > 1, connected = rnd(5) > 1 }
      c.done_ms = (rnd(4) > 1) and rnd(450) * 100 or nil          -- reaches the root point at (ms), or never
      c.on_support = rnd(3) == 1 and c.inside
      c.off_ms = c.on_support and ((rnd(5) > 1) and rnd(800) * 100 or nil) or nil   -- gets off at (ms), or never
      c.ladder = rnd(2) == 1
      sc.citizens[i] = c
   end
   return sc
end

-- one run: build the world from the scenario, start the job, tick 100 ms up to 120 s
local function run(sc)
   W.ms, W.timers, W.acts, W.loc, W.cells, W.next_id, W.unveiled_at, W.finished_at = 0, {}, {}, {}, {}, 100, nil, nil
   W.up_at_unveil = false
   W.uninjected, W.collects, W.second_at, W.second_collect_at = {}, 0, nil, nil
   local citizens, list = {}, {}
   local BOX = box(P(0, 0, 0), P(9, 9, 9))
   for _, c in ipairs(sc.citizens) do
      local e = { _id = c.id, _connected = c.connected }
      function e:get_id() return self._id end
      local tg = { create_task = function(_, name, args)
         local t = {}
         function t:once() return self end
         function t:times() return self end
         function t:notify_completed(fn) W.notify[#W.notify + 1] = { ms = c.done_ms, fn = fn, cid = c.id }; return self end
         function t:start() act('task ' .. name .. ' ' .. c.id); return self end
         return t
      end }
      function e:get(n) if n == 'stonehearth:ai' then return { get_task_group = function() return tg end } end end
      local pos = c.inside and P(2 + c.id % 5, c.on_support and 5 or 0, 3) or P(30 + c.id, 0, 0)
      W.loc[e] = pos
      if c.on_support then
         local sup = { _id = 900 + c.id, get_uri = function() return c.ladder and 'stonehearth:build:prototypes:ladder' or 'stonehearth:build2:entities:scaffolding' end }
         W.cells[key(c.ladder and pos or pos - P(0, 1, 0))] = sup
         c._sup = sup
      end
      c._e = e
      list[#list + 1] = e
   end
   W.town = { get_citizens = function() return { each = function() local i = 0; return function() i = i + 1; if list[i] then return i, list[i] end end end } end,
              get_landing_location = function() return nil end }
   local reqs, scaff = {}, {}
   for i = 1, sc.ladders do
      local ladder = { _id = 200 + i, is_valid = function() return true end }
      W.loc[ladder] = P(i, 0, 0)
      local builder = { get_ladder = function() return ladder end, destroy = function() act('ladder_down ' .. (200 + i)) end }
      reqs[i] = { is_valid = function() return true end, get_builder = function() return builder end }
   end
   for i = 1, sc.scaffolding do scaff[i] = { _id = 300 + i, _pos = P(i, 1, 0), is_valid = function() return true end } end
   local bc = { get_bounds = function() return BOX end, has_structure = function() return true end,
                get_all_support_ladders = function() W.collects = W.collects + 1; if W.collects == 2 then W.second_collect_at = #W.acts end; if not W.unveiled_at then W.unveiled_at = W.ms; W.up_at_unveil = W.someone_up() end
                                                     local t = {} for i, r in ipairs(reqs) do t[i] = r end return t end,
                get_all_support_scaffolding = function() local t = {} for i, x in ipairs(scaff) do t[i] = x end return t end }
   local building = { _id = 1, is_valid = function() return true end, get = function() return bc end }
   W.someone_up = function()
      for _, c in ipairs(sc.citizens) do if c.on_support and not c._off then return true end end
      return false
   end
   W.notify = {}
   -- (the test notes where a second _start_unveil call begins: stock runs it, the guard leaves it out)
   local inner, calls = W.BCJ._start_unveil, 0
   W.BCJ._start_unveil = function(self, c)
      calls = calls + 1
      if calls == 2 then W.second_at = #W.acts end
      return inner(self, c)
   end
   local job = W.BCJ(building, P(0, 0, 0), sc.nodes, sc.hours * 3600)
   job:start()
   for _, c in ipairs(sc.citizens) do c._off = false end
   while W.ms < 120000 do
      W.ms = W.ms + 100
      for _, c in ipairs(sc.citizens) do
         if c.on_support and not c._off and c.off_ms and c.off_ms <= W.ms then
            c._off = true
            W.loc[c._e] = P(W.loc[c._e].x, 0, 3)                     -- climbed down
         end
      end
      for _, nf in ipairs(W.notify) do
         if nf.ms and nf.ms <= W.ms and not nf.fired and not W.uninjected[nf.cid] then nf.fired = true; nf.fn() end
      end
      for i = 1, #W.timers do
         local t = W.timers[i]
         if t.alive and t.due <= W.ms then
            if t.every then t.due = t.due + t.every else t.alive = false end
            t.fn()
         end
      end
   end
   W.BCJ._start_unveil = inner
   local acts = table.concat(W.acts, '|')
   local prefix = W.second_at and table.concat(W.acts, '|', 1, W.second_at) or nil
   -- (the same cut, found from the second support collection: a second unveil adds only its carouse tasks and the
   -- celebration effect before it collects)
   local prefix2
   if W.second_collect_at then
      local k = W.second_collect_at
      while k > 0 and (W.acts[k]:find('task stonehearth:celebrate:carouse', 1, true) or W.acts[k]:find('effect stonehearth:effects:building_celebration_effect', 1, true)) do k = k - 1 end
      prefix2 = table.concat(W.acts, '|', 1, k)
   end
   local first = acts:find('event stonehearth:build2:building_unveil', 1, true)
   return { unveiled = W.unveiled_at, finished = W.finished_at, acts = first and acts:sub(1, first + 39) or acts, up = W.up_at_unveil, job = job, collects = W.collects, prefix = prefix, prefix2 = prefix2, calls = calls }
end

-- A
local OFF = { ['mods.stonehearth_expanded_buildfix.unveil_when_clear'] = false, ['mods.stonehearth_expanded_buildfix.unveil_once'] = false }
world({ config = OFF })
expect(has('unveil_when_clear: NOT applied (off (mods.stonehearth_expanded_buildfix.unveil_when_clear = false; default true)')
      and has('unveil_once: NOT applied (off (mods.stonehearth_expanded_buildfix.unveil_once = false; default true)'), 'A: both switched off')
expect(W.BCJ._start_unveil == W.stock_unveil, 'A: untouched')
world()
expect(has('unveil_when_clear: applied') and has('unveil_once: applied') and W.BCJ._start_unveil ~= W.stock_unveil, 'A: both applied by default')

-- B: both on (B1), unveil_when_clear alone (B2), unveil_once alone (B3), each against stock
local BOTH = { ['mods.stonehearth_expanded_buildfix.unveil_when_clear'] = true, ['mods.stonehearth_expanded_buildfix.unveil_once'] = true }
local CLEAR = { ['mods.stonehearth_expanded_buildfix.unveil_when_clear'] = true, ['mods.stonehearth_expanded_buildfix.unveil_once'] = false }
local ONCE = { ['mods.stonehearth_expanded_buildfix.unveil_once'] = true, ['mods.stonehearth_expanded_buildfix.unveil_when_clear'] = false }
local t = { nobody = 0, same = 0, waited = 0, capped = 0, stock_under = 0, ours_under = 0, stock_double = 0, clear_double = 0, once_left_out = 0 }
local function copy(sc) local o = {} for k, v in pairs(sc) do o[k] = v end o.citizens = {} for i, c in ipairs(sc.citizens) do local d = {} for k, v in pairs(c) do d[k] = v end o.citizens[i] = d end return o end
local function same_first_unveil(a, b, what, seed)
   if a.collects > 1 then
      expect(b.acts:sub(1, #a.prefix) == a.prefix, what .. ' ' .. seed .. ": up to stock's second unveil, the same as stock")
   elseif a.acts ~= b.acts then
      local i = 1
      while a.acts:sub(i, i) == b.acts:sub(i, i) do i = i + 1 end
      expect(false, string.format('%s %d: the same unveil as stock (stock at %d ms, ours at %d ms); first difference:\n stock: ...%s\n ours:  ...%s',
            what, seed, a.unveiled, b.unveiled, a.acts:sub(math.max(1, i - 80), i + 160), b.acts:sub(math.max(1, i - 80), i + 160)))
   end
end
local n_once_total = 0
for seed = 1, 2000 do
   local sc = scenario(seed * 104729)
   world({ config = OFF })
   local a = run(copy(sc))
   world({ config = BOTH })
   local b = run(copy(sc))
   expect(a.unveiled and b.unveiled, 'B1 ' .. seed .. ': both unveil')
   same_first_unveil(a, b, 'B1', seed)
   local affected = 0
   for _, c in ipairs(sc.citizens) do if c.inside and c.connected then affected = affected + 1 end end
   -- stock's moment: all affected arrived, or 30 s
   local stock_ms = a.unveiled
   local decision = (affected == 0) and 1000 or stock_ms
   -- who is up at a given moment (the scenario's own times)
   local function up_at(ms)
      for _, c in ipairs(sc.citizens) do if c.on_support and not (c.off_ms and c.off_ms <= ms) then return true end end
      return false
   end
   if affected == 0 then expect(stock_ms == 30000, 'B1 ' .. seed .. ': stock waits 30 s for nobody (' .. stock_ms .. ')') end
   if not up_at(decision) then
      expect(b.unveiled == decision, string.format('B1 %d: nobody up at %d: starts then (%d)', seed, decision, b.unveiled))
      if affected == 0 then t.nobody = t.nobody + 1 else t.same = t.same + 1 end
   else
      expect(b.unveiled > decision and b.unveiled <= decision + 31000, string.format('B1 %d: waits after %d, at most 31 s (%d)', seed, decision, b.unveiled))
      if b.unveiled - decision >= 30000 then
         t.capped = t.capped + 1
      else
         t.waited = t.waited + 1
         expect(not up_at(b.unveiled), string.format('B1 %d: nobody up when it starts at %d', seed, b.unveiled))
         expect(up_at(b.unveiled - 1000) or b.unveiled - 1000 < decision or affected > 0, string.format('B1 %d: did not wait longer than a check (%d)', seed, b.unveiled))
      end
   end
   if a.collects > 1 then t.stock_double = t.stock_double + 1 end
   expect(b.collects == 1, 'B1 ' .. seed .. ': with unveil_once, one unveil (' .. b.collects .. ')')
   if a.up then t.stock_under = t.stock_under + 1 end
   if b.up then
      t.ours_under = t.ours_under + 1
      expect(b.unveiled - decision >= 30000, 'B1 ' .. seed .. ': supports taken down under someone only after the 30 s')
   end
   -- B2: unveil_when_clear alone: the same moment as B1; a later call unveils again, as stock
   world({ config = CLEAR })
   local c2 = run(copy(sc))
   expect(c2.unveiled == b.unveiled, string.format('B2 %d: the same moment as with unveil_once (%d / %d)', seed, c2.unveiled, b.unveiled))
   if c2.collects > 1 then
      expect(b.acts:sub(1, #c2.prefix2) == c2.prefix2, 'B2 ' .. seed .. ': up to its own second unveil, the same as with unveil_once')
   else
      expect(c2.acts == b.acts, 'B2 ' .. seed .. ': the same unveil as with unveil_once')
   end
   if c2.collects > 1 then t.clear_double = t.clear_double + 1 end
   expect(c2.calls >= 1 and (c2.collects == 1 or c2.calls > 1), 'B2 ' .. seed .. ': a second unveil only on a second call')
   -- B3: unveil_once alone: stock's moment, stock's actions up to its second call, which is left out
   world({ config = ONCE })
   local before = stonehearth_expanded_buildfix._unveil_once.repeats
   local d3 = run(copy(sc))
   expect(d3.unveiled == a.unveiled and d3.calls == a.calls, string.format('B3 %d: the moment and the calls as stock (%d / %d, %d / %d calls)',
         seed, d3.unveiled, a.unveiled, d3.calls, a.calls))
   same_first_unveil(a, d3, 'B3', seed)
   expect(d3.collects == 1 and stonehearth_expanded_buildfix._unveil_once.repeats - before == a.calls - 1,
         string.format('B3 %d: one unveil, each later call left out (%d collects, %d left out, stock %d calls)', seed, d3.collects,
               stonehearth_expanded_buildfix._unveil_once.repeats - before, a.calls))
   t.once_left_out = t.once_left_out + (a.calls - 1)
   if has('unveil_once: a finished building was asked to unveil again; left out') then t.once_line = true end
end
local n = stonehearth_expanded_buildfix._unveil_when_clear
expect(t.nobody > 100 and t.same > 100 and t.waited > 100 and t.capped > 20 and t.stock_double > 5 and t.stock_under > 200
      and t.clear_double > 0 and t.once_left_out >= t.stock_double,
      string.format('B: coverage (%d nobody around, %d same moment, %d waited, %d capped; stock took supports down under someone %d times, ours %d; stock unveiled twice %d, unveil_when_clear alone %d, unveil_once left out %d calls)',
            t.nobody, t.same, t.waited, t.capped, t.stock_under, t.ours_under, t.stock_double, t.clear_double, t.once_left_out))
expect(t.once_line, 'B: unveil_once line')

-- C: the wait ended by destroy; and a game saved during the wait, then loaded
local function waiting_job(config)
   world({ config = config })
   W.ms, W.timers, W.acts, W.loc, W.cells, W.next_id, W.unveiled_at, W.finished_at = 0, {}, {}, {}, {}, 100, nil, nil
   local e = { _id = 1, _connected = false, get = function() end }
   function e:get_id() return self._id end
   W.loc[e] = P(2, 5, 3)
   W.cells[key(P(2, 4, 3))] = { _id = 901, get_uri = function() return 'stonehearth:build2:entities:scaffolding' end }
   W.town = { get_citizens = function() return { each = function() local d = false; return function() if not d then d = true; return 1, e end end end } end,
              get_landing_location = function() return nil end }
   local bc = { get_bounds = function() return box(P(0, 0, 0), P(9, 9, 9)) end,
                get_all_support_ladders = function() W.unveiled_at = W.unveiled_at or W.ms; return {} end,
                get_all_support_scaffolding = function() return {} end }
   local job = W.BCJ({ _id = 1, is_valid = function() return true end, get = function() return bc end }, P(0, 0, 0), 5, 3600)
   job:start()
   local function tick(steps)
      for _ = 1, steps do
         W.ms = W.ms + 100
         for i = 1, #W.timers do local tm = W.timers[i]; if tm.alive and tm.due <= W.ms then if tm.every then tm.due = tm.due + tm.every else tm.alive = false end tm.fn() end end
      end
   end
   tick(50)
   expect(job._stonehearth_expanded_unveil_wait ~= nil and W.unveiled_at == nil, 'C: waiting at 5 s')
   return job, tick
end
local function save_and_load(job)
   -- what a load gives back: the job's fields, timer handles as plain data (no methods), no live timers
   for _, tm in ipairs(W.timers) do tm.alive = false end
   for _, k in ipairs({ '_stonehearth_expanded_unveil_wait', '_congregate_timeout', '_celebrate_timeout', '_poof_supports_timer' }) do
      if job[k] ~= nil then job[k] = {} end
   end
end
for _, config in ipairs({ CLEAR, BOTH }) do
   -- C1: destroyed while waiting
   local job, tick = waiting_job(config)
   job:destroy()
   expect(job._stonehearth_expanded_unveil_wait == nil, 'C1: destroy stops the wait')
   tick(600)
   expect(W.unveiled_at == nil, 'C1: no unveil after destroy')
   -- C2: saved while waiting, loaded, and the job destroyed (without and with restore first)
   job = waiting_job(config)
   save_and_load(job)
   local ok, err = pcall(function() job:destroy() end)
   expect(ok, 'C2: a loaded job that was waiting can be destroyed: ' .. tostring(err))
   job = waiting_job(config)
   save_and_load(job)
   ok, err = pcall(function() job:restore() end)
   expect(ok and job._stonehearth_expanded_unveil_wait == nil and W.finished_at ~= nil, 'C2: restore drops the dead wait and finishes as stock: ' .. tostring(err))
   ok, err = pcall(function() job:destroy() end)
   expect(ok, 'C2: and destroy after restore works: ' .. tostring(err))
end

-- D
world({ config = BOTH, other_mod = {} })
expect(W.BCJ._start_unveil == W.stock_unveil and has('unveil_when_clear: NOT applied (another mod is installed') and has('unveil_once: NOT applied (another mod is installed'), 'D: the other mod')
world({ config = BOTH, src = '\n' .. STOCK_SRC })
expect(W.BCJ._start_unveil == W.stock_unveil and has('unveil_when_clear: NOT applied (BuildingCompletionJob is not the stock one')
      and has('unveil_once: NOT applied (BuildingCompletionJob is not the stock one'), 'D: moved')

print(string.format('PASS (%d nobody around: 1 s instead of 30 s; %d same moment; %d waited for someone to get off; %d hit the 30 s cap; stock took supports down under someone in %d of 2000, ours in %d; stock unveiled twice in %d, unveil_when_clear alone in %d, unveil_once left out %d calls)',
      t.nobody, t.same, t.waited, t.capped, t.stock_under, t.ours_under, t.stock_double, t.clear_double, t.once_left_out))
