-- Offline test for mods\stonehearth_expanded_churnprobe (dev diagnostic, docs\ai_churn.md).
-- Two worlds play the same random sequence of engine-like calls on Lua action instances: A without the probe, B with
-- the probe loaded on top of the REAL stock AIComponent:_get_key_and_constructor_for_action (ai_component.lua 404-426,
-- real line numbers). Checked after every call:
--   pass-through: every method body sees the same arguments in the same order, the caller gets the same results (count
--   included, nil holes included) and the same errors;
--   compound factories / task feeder tables (instantiate_action) are left untouched;
--   a method inherited from a wrapped base class is counted once, under the instance's own class.
-- At the end the probe's 'act' report lines (triggered through its game-loop callback) must equal an independent
-- model computed from the call log: st / sp / sst / start / run counts, the exact real time of each kind (the method
-- bodies advance a fake microsecond clock by known amounts), wasted sessions, rethinks, wasted_us, wasted_gms.
-- Usage: luarun.exe <lua dll> churnprobe_test.lua <stock ai_component.lua> <stonehearth_expanded_churnprobe_server.lua> [seeds] [ops] [mutation]
--   mutation: drop_returns | no_rethink | double_count (the test must FAIL with any of them)
local AIC_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, OPS, MUT = tonumber(arg[3] or '200'), tonumber(arg[4] or '3000'), arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local lines = {}
for l in (read(AIC_PATH):gsub('\r', '') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
assert(lines[404]:find('function AIComponent:_get_key_and_constructor_for_action', 1, true), 'stock line 404 moved')
local body = {}
for i = 1, 403 do body[i] = '' end
for i = 404, 426 do body[i] = lines[i] end
local AIC_CHUNK = 'local AIComponent = ...' .. table.concat(body, '\n')
local MSRC = read(MOD_PATH)
if MUT == 'drop_returns' then
   MSRC = MSRC:gsub('if not ok then probe_error%(err%) end\n         return %.%.%.', 'if not ok then probe_error(err) end\n         return', 1)
elseif MUT == 'no_rethink' then
   MSRC = MSRC:gsub('if s%.last_wasted then st%.rethink = st%.rethink %+ 1 end', '', 1)
elseif MUT == 'double_count' then
   MSRC = MSRC:gsub('orig = WRAPFN%[orig%] or orig', '', 1)
end
assert(MUT == nil or MSRC ~= read(MOD_PATH), 'mutation did not apply')

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

-- one world: classes, instances, a call log; `probe` = load the mod
local function world(probe, seed)
   local W = { log = {}, clock = 0, game = 0, lines = {} }
   local function rec(...) local t = { ... }; t.n = select('#', ...); W.log[#W.log + 1] = t end
   local function class(base)
      local c = {}
      c.__index = c
      setmetatable(c, { __index = base, __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
      return c
   end
   -- method bodies: advance the fake clock by a cost that depends on the arguments (so the model can recompute it)
   local function body(cname, mname, cost)
      return function(self, a, b, c)
         rec(cname, mname, self.id, a, b, c)
         W.clock = W.clock + cost + (type(a) == 'number' and a or 0)
         if a == 13 then error('boom ' .. cname .. '.' .. mname) end
         if mname == 'stop_thinking' then return end
         if mname == 'start_thinking' then return a, nil, b end
         return self.id, a
      end
   end
   local Base = class()
   Base.name = 'base action'; Base.does = 'test:base'
   for _, m in ipairs({ 'start_thinking', 'stop_thinking', 'start', 'run', 'stop', 'destroy' }) do Base[m] = body('Base', m, 7) end
   local Derived = class(Base)                 -- inherits everything but start
   Derived.name = 'derived action'; Derived.does = 'test:base'
   Derived.start = body('Derived', 'start', 3)
   local Lean = class()                        -- no stop_thinking / destroy
   Lean.name = 'lean action'; Lean.does = 'test:lean'
   Lean.start_thinking = body('Lean', 'start_thinking', 11); Lean.start = body('Lean', 'start', 2); Lean.run = body('Lean', 'run', 1)
   local Compound = { does = 'test:compound', name = 'compound', instantiate_action = function() end, start_thinking = body('Compound', 'start_thinking', 5) }
   local TaskAction = class()
   for _, m in ipairs({ 'start_thinking', 'stop_thinking', '_start_stop_thinking', 'start', 'run', 'stop', 'destroy' }) do TaskAction[m] = body('TaskAction', m, 4) end
   local TaskGroupAction = class()
   for _, m in ipairs({ 'start_thinking', 'stop_thinking', 'start', 'run', 'stop', 'destroy' }) do TaskGroupAction[m] = body('TaskGroupAction', m, 6) end
   local SCRIPTS = { ['test/base.lua'] = Base, ['test/derived.lua'] = Derived, ['test/lean.lua'] = Lean }
   local AIC = {}
   AIC.__index = AIC
   local listeners, loops = {}, {}
   _G.radiant = {
      log = { write_ = function(_, _, m) W.lines[#W.lines + 1] = m end },
      mods = {
         require = function(name)
            if name == 'stonehearth.components.ai.ai_component' then return AIC end
            if name == 'stonehearth.services.server.tasks.task_action' then return TaskAction end
            if name == 'stonehearth.services.server.tasks.task_group_action' then return TaskGroupAction end
         end,
         load_script = function(uri) return SCRIPTS[uri] end,
      },
      events = { listen = function(_, ev, fn) listeners[ev] = fn end },
      on_game_loop = function(_, fn) loops[#loops + 1] = fn; return {} end,
      gamestate = { now = function() return W.game end },
   }
   _G._host = { get_realtime_us = function() return W.clock end }
   _G.stonehearth_expanded_churnprobe = nil
   assert(loadstring(AIC_CHUNK, '@stonehearth/components/ai/ai_component.lua'))(AIC)
   if probe then
      assert(loadstring(MSRC, '@stonehearth_expanded_churnprobe/stonehearth_expanded_churnprobe_server.lua'))()
      if listeners['radiant:required_loaded'] then listeners['radiant:required_loaded']() end
   end
   for _, fn in ipairs(loops) do fn() end      -- first game loop: the probe starts its 60 s report timer
   W.report = function()                       -- one game loop 61 s of real time later: the probe reports
      W.clock = W.clock + 61e6
      for _, fn in ipairs(loops) do fn() end
   end
   -- the engine side: register ctors through the stock function, make instances
   local aic = setmetatable({}, AIC)
   local ctors = {}
   for _, uri in ipairs({ 'test/base.lua', 'test/derived.lua', 'test/lean.lua' }) do
      local _, ctor = aic:_get_key_and_constructor_for_action(uri)
      ctors[#ctors + 1] = { ctor = ctor, key = ctor.name }
   end
   local _, comp = aic:_get_key_and_constructor_for_action(Compound)
   W.compound_untouched = comp.start_thinking == Compound.start_thinking
   W.ctors = ctors
   W.TaskAction, W.TaskGroupAction = TaskAction, TaskGroupAction
   W.inst = {}
   local nid = 0
   W.new = function(kind, r)
      nid = nid + 1
      local o
      if kind <= #ctors then o = ctors[kind].ctor(); o.id = nid; o._key = ctors[kind].key
      elseif kind == #ctors + 1 then o = TaskAction(); o.id = nid; o._activity = 'test:task' .. r(3); o._key = 'task:' .. o._activity
      else o = TaskGroupAction(); o.id = nid; o.name = 'group' .. r(2); o._key = 'group:' .. o.name end
      W.inst[#W.inst + 1] = o
      return o
   end
   return W
end

local METHODS = { 'start_thinking', 'stop_thinking', '_start_stop_thinking', 'start', 'run', 'stop', 'destroy' }
local function pack(...) return { n = select('#', ...), ... } end
local function same(a, b)
   if a.n ~= b.n then return false end
   for i = 1, a.n do if a[i] ~= b[i] then return false end end
   return true
end

-- independent model of the counters from world A's call log (methods the instance really has, as the engine calls them)
local function model(calls)
   local M, sess = {}, {}
   local function st(k)
      M[k] = M[k] or { st = 0, st_us = 0, sp = 0, sp_us = 0, sst = 0, sst_us = 0, start = 0, run = 0, wasted = 0, wasted_us = 0, rethink = 0, wasted_gms = 0 }
      return M[k]
   end
   for _, c in ipairs(calls) do
      local s = st(c.key)
      local q = sess[c.inst]
      if c.m == 'start_thinking' then
         s.st = s.st + 1; s.st_us = s.st_us + c.dt
         if q and q.open then
            if not q.started then s.wasted = s.wasted + 1; s.wasted_us = s.wasted_us + q.cost; s.wasted_gms = s.wasted_gms + ((q.tstop or c.game) - q.t0); q.lw = true else q.lw = false end
         end
         q = q or {}; sess[c.inst] = q
         if q.lw then s.rethink = s.rethink + 1 end
         q.open, q.started, q.cost, q.t0, q.tstop = true, false, c.dt, c.game, nil
      elseif c.m == 'stop_thinking' then
         s.sp = s.sp + 1; s.sp_us = s.sp_us + c.dt
         if q and q.open then q.cost = q.cost + c.dt; if not q.started then q.tstop = c.game end end
      elseif c.m == '_start_stop_thinking' then
         s.sst = s.sst + 1; s.sst_us = s.sst_us + c.dt
         if q and q.open then q.cost = q.cost + c.dt end
      elseif c.m == 'start' then
         s.start = s.start + 1; if q then q.started = true end
      elseif c.m == 'run' then
         s.run = s.run + 1
      elseif c.m == 'destroy' then
         if q and q.open then
            if not q.started then s.wasted = s.wasted + 1; s.wasted_us = s.wasted_us + q.cost; s.wasted_gms = s.wasted_gms + ((q.tstop or c.game) - q.t0) end
         end
         sess[c.inst] = nil
      end
   end
   return M
end

local failures, total_calls, total_errors = 0, 0, 0
local function fail(seed, msg) failures = failures + 1; if failures <= 10 then print('FAIL seed ' .. seed .. ': ' .. msg) end end
for seed = 1, SEEDS do
   local A = world(false, seed)
   local B = world(true, seed)
   if not B.compound_untouched then fail(seed, 'compound factory was wrapped') end
   local rA, rB = make_rng(seed), make_rng(seed)
   local calls = {}
   for op = 1, OPS do
      local kind = rA(5); rB(5)
      if #A.inst == 0 or rA(12) == 1 then
         rB(12)
         local r1, r2 = make_rng(seed * 7 + op), make_rng(seed * 7 + op)
         A.new(kind, r1); B.new(kind, r2)
      else
         rB(12)
         local idx = rA(#A.inst); rB(#B.inst)
         local m = METHODS[rA(#METHODS)]; rB(#METHODS)
         local a = rA(20); rB(20)
         local adv = rA(9) == 1 and rA(500) or 0      -- one draw, applied to both worlds
         A.game = A.game + adv; B.game = B.game + adv
         local oa, ob = A.inst[idx], B.inst[idx]
         if oa[m] ~= nil then
            local la, lb = #A.log, #B.log
            local t0 = A.clock
            local ra = pack(pcall(oa[m], oa, a, 'x' .. a, nil))
            local dt = A.clock - t0
            local rb = pack(pcall(ob[m], ob, a, 'x' .. a, nil))
            total_calls = total_calls + 1
            if not ra[1] then total_errors = total_errors + 1 end
            if not same(ra, rb) then fail(seed, string.format('op %d %s.%s: results differ (%d vs %d values)', op, oa._key, m, ra.n, rb.n)) end
            if #A.log - la ~= #B.log - lb then fail(seed, string.format('op %d %s.%s: %d vs %d body calls', op, oa._key, m, #A.log - la, #B.log - lb))
            else
               for i = 1, #A.log - la do
                  if not same(A.log[la + i], B.log[lb + i]) then fail(seed, string.format('op %d %s.%s: body saw different arguments', op, oa._key, m)) end
               end
            end
            -- the probe counts the call even when the body errors? No: an error propagates before the timed hook runs
            if m ~= "stop" and (ra[1] or m == "start" or m == "run" or m == "destroy") then
               calls[#calls + 1] = { key = oa._key, inst = oa, m = m, dt = dt, game = A.game }
            end
         end
      end
      if failures > 10 then break end
   end
   -- compare the probe's report with the model
   B.report()
   local got, gotself, tot = {}, {}, nil
   for _, l in ipairs(B.lines) do
      local f = { l:match('^churnprobe: act (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (.+)$') }
      if #f == 13 then
         got[f[13]] = { st = tonumber(f[1]), st_us = tonumber(f[2]), sp = tonumber(f[3]), sp_us = tonumber(f[4]), sst = tonumber(f[5]),
                        sst_us = tonumber(f[6]), start = tonumber(f[7]), run = tonumber(f[8]), wasted = tonumber(f[9]), wasted_us = tonumber(f[10]),
                        rethink = tonumber(f[11]), wasted_gms = tonumber(f[12]) }
      end
      local sf = { l:match('^churnprobe: self (%d+) (%d+) (.+)$') }
      if #sf == 3 then gotself[sf[3]] = { self_us = tonumber(sf[1]), wasted_self_us = tonumber(sf[2]) } end
      local tt = { l:match('^churnprobe: tot .* wasted_us (%d+) .* self_us (%d+) wasted_self_us (%d+)$') }
      if #tt == 3 then tot = { wasted_us = tonumber(tt[1]), self_us = tonumber(tt[2]), wasted_self_us = tonumber(tt[3]) } end
      if l:find('probe error', 1, true) then fail(seed, 'probe error: ' .. l) end
   end
   local want = model(calls)
   -- these method bodies never call another wrapped method, so exclusive time = inclusive time
   local sum_self, sum_wasted = 0, 0
   for k, w in pairs(want) do
      local g = got[k]
      if not g then fail(seed, 'no report line for ' .. k)
      else
         for f, v in pairs(w) do
            if g[f] ~= v then fail(seed, string.format('%s %s: probe %s, model %s', k, f, tostring(g[f]), tostring(v))) end
         end
         local s = gotself[k]
         if not s then fail(seed, 'no self line for ' .. k)
         else
            if s.self_us ~= w.st_us + w.sp_us + w.sst_us then fail(seed, string.format('%s self_us: probe %d, model %d', k, s.self_us, w.st_us + w.sp_us + w.sst_us)) end
            if s.wasted_self_us ~= w.wasted_us then fail(seed, string.format('%s wasted_self_us: probe %d, model %d', k, s.wasted_self_us, w.wasted_us)) end
         end
      end
      sum_self = sum_self + w.st_us + w.sp_us + w.sst_us; sum_wasted = sum_wasted + w.wasted_us
   end
   if not tot then fail(seed, 'no tot line with self_us')
   elseif tot.self_us ~= sum_self or tot.wasted_self_us ~= sum_wasted or tot.wasted_us ~= sum_wasted then
      fail(seed, string.format('tot: self_us %d / %d, wasted_self_us %d / %d', tot.self_us, sum_self, tot.wasted_self_us, sum_wasted))
   end
   for k in pairs(got) do if not want[k] then fail(seed, 'unexpected report line ' .. k) end end
   if failures > 10 then break end
end
print(string.format('%s: %d seeds x %d ops, %d method calls (%d errors passed through), %d failures%s', failures == 0 and 'PASS' or 'FAIL',
      SEEDS, OPS, total_calls, total_errors, failures, MUT and (' [mutation ' .. MUT .. ']') or ''))
os.exit(failures == 0 and 0 or 1)
