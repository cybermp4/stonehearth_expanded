-- Offline test for the TaskAction transition ('flip') and appeal parts of mods\stonehearth_expanded_churnprobe (docs\ai_churn.md),
-- on the REAL stock files: task_action.lua (all of it), appeal_component.lua (all of it; _sample_environment and the
-- reveal path run for real) and ai_component.lua 404-426 (the registration hook that triggers the TaskAction wrap).
-- Two worlds play the same random sequence: A without the probe, B with it. Engine-like ops on TaskAction instances:
-- start_thinking, stop_thinking, game loops (the delayed _start_stop_thinking), task availability toggles + task
-- events, nested events / nested engine stops from inside the frame stubs, frame errors, start / run / stop / destroy.
-- Appeal ops: _sample_environment with controlled samples and items (reveals included, flags stored as false
-- included), other writers changing _sv between samples, errors.
-- Checked: every stub sees the same calls with the same arguments in both worlds, every op returns the same results and
-- the same errors; the probe's 'flip' lines equal a model built from world A's observed calls (_thinking before / after
-- each _start_stop_thinking, the engine stop_thinking nesting, errors) using the rules in the probe's header; its
-- 'appeal' line equals a model that compares the WHOLE _sv (deep) before / after each call; its 'self' lines and the
-- 'tot' self_us equal the exclusive time of the timed calls computed from world A's call nesting (frame stubs nest
-- task events and engine stops, so exclusive < inclusive is exercised).
-- The sandbox's missing debug functions are nil'ed first, as in the game.
-- Usage: luarun.exe <lua dll> churnprobe_flip_test.lua <ai_component.lua> <task_action.lua> <appeal_component.lua>
--        <stonehearth_expanded_churnprobe_server.lua> [seeds] [ops] [mutation]
--   mutation: flip_no_task | in_stop_never | self_no_child | appeal_any (the test must FAIL with any of them)
local AIC_PATH, TA_PATH, AP_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4]
local SEEDS, OPS, MUT = tonumber(arg[5] or '100'), tonumber(arg[6] or '2000'), arg[7]
for _, k in ipairs({ 'getupvalue', 'setupvalue', 'sethook', 'getregistry', 'getmetatable', 'setmetatable', 'getfenv',
                     'setfenv', 'setlocal', 'debug' }) do debug[k] = nil end
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local lines = {}
for l in (read(AIC_PATH):gsub('\r', '') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
assert(lines[404]:find('function AIComponent:_get_key_and_constructor_for_action', 1, true), 'stock line 404 moved')
local body = {}
for i = 1, 403 do body[i] = '' end
for i = 404, 426 do body[i] = lines[i] end
local AIC_CHUNK = 'local AIComponent = ...' .. table.concat(body, '\n')
local TA_SRC, AP_SRC = read(TA_PATH), read(AP_PATH)
assert(TA_SRC:find('function TaskAction:_start_stop_thinking()', 1, true), 'task_action.lua: _start_stop_thinking not found')
assert(AP_SRC:find('function AppealComponent:_sample_environment()', 1, true), 'appeal_component.lua: _sample_environment not found')
local MSRC = read(MOD_PATH)
if MUT == 'flip_no_task' then
   MSRC = MSRC:gsub('ts%.by_task = true', 'ts.by_task = false', 1)
elseif MUT == 'in_stop_never' then
   MSRC = MSRC:gsub('IN_STOP = self\n', 'IN_STOP = nil\n', 1)
elseif MUT == 'self_no_child' then
   MSRC = MSRC:gsub('if d > 1 then CHILD%[d %- 1%] = %(CHILD%[d %- 1%] or 0%) %+ dt end', '', 1)
elseif MUT == 'appeal_any' then
   MSRC = MSRC:gsub('if post%[2%] == pre%[2%] and', 'if true or post[2] == pre[2] and', 1)
end
assert(MUT == nil or MSRC ~= read(MOD_PATH), 'mutation did not apply')

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end
local function pack(...) return { n = select('#', ...), ... } end
local function same(a, b)
   if a.n ~= b.n then return false end
   for i = 1, a.n do if a[i] ~= b[i] then return false end end
   return true
end
-- deep, key-sorted serialization (the appeal model's "did _sv change")
local function ser(v, out)
   local t = type(v)
   if t ~= 'table' then out[#out + 1] = t .. ':' .. tostring(v); return end
   local keys = {}
   for k in pairs(v) do keys[#keys + 1] = k end
   table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
   out[#out + 1] = '{'
   for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. '='; ser(v[k], out) end
   out[#out + 1] = '}'
end
local function serialize(v) local o = {}; ser(v, o); return table.concat(o, ' ') end

local function world(probe, seed)
   local W = { log = {}, clock = 0, game = 0, lines = {}, queue = {}, loops = {}, inst = {}, tasks = {}, apl = {} }
   W.r = make_rng(seed * 31 + 7)
   local function rec(...) W.log[#W.log + 1] = pack(...) end
   local function class()
      local c = {}
      c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
   end
   local LST = {}
   local function listen(sender, ev, a, b)
      local obj, fn = a, b
      if b == nil then obj, fn = nil, a end
      local l = { sender = sender, ev = ev, obj = obj, fn = fn, alive = true }
      function l:destroy() l.alive = false end
      LST[#LST + 1] = l
      return l
   end
   local function fire(sender, ev)
      rec('fire', sender.id, ev)
      local snap = {}
      for _, l in ipairs(LST) do if l.sender == sender and l.ev == ev and l.alive then snap[#snap + 1] = l end end
      for _, l in ipairs(snap) do
         if l.alive then if l.obj ~= nil then l.fn(l.obj, { ev = ev }) else l.fn({ ev = ev }) end end
      end
   end
   W.fire = fire
   local logger = {}
   for _, m in ipairs({ 'debug', 'detail', 'info', 'spam', 'warning', 'error' }) do logger[m] = function() end end
   function logger:set_prefix() return self end
   function logger:set_entity() return self end
   local AIC = {}
   AIC.__index = AIC
   local TaskAction, AppealComponent
   local env = setmetatable({}, { __index = _G })   -- one environment per world (the real files read their globals per call)
   W.env = env
   env.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.lines[#W.lines + 1] = m end, create_logger = function() return logger end },
      mods = {
         require = function(name)
            if name == 'stonehearth.components.ai.ai_component' then return AIC end
            if name == 'stonehearth.services.server.tasks.task_action' then return TaskAction end
            if name == 'stonehearth.components.appeal.appeal_component' then return AppealComponent end
         end,
         load_script = function() return nil end,
      },
      events = { listen = listen, trigger_async = function() end },
      on_game_loop = function(_, fn) W.loops[#W.loops + 1] = fn; return {} end,
      on_game_loop_once = function(name, fn) rec('loop_once', name); W.queue[#W.queue + 1] = fn; return { destroy = function() end } end,
      gamestate = { now = function() return W.game end },
      util = { get_config = function(_, d) return d end },
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
      terrain = { get_entities_in_cube = function() return {} end },
      entities = { has_thought = function() return false end, add_thought = function() end, is_entity_suspended = function() return false end },
   }
   local next_id = 0
   env.stonehearth = { ai = { get_next_object_id = function() next_id = next_id + 1; return next_id end,
                             add_ai_graph_node = function() end, format_args = function() return '' end } }
   env._host = { get_realtime_us = function() return W.clock end }
   local P3 = setmetatable({}, { __call = function() return {} end })
   P3.zero = {}
   env._radiant = { csg = { Point3 = P3, Cube3 = function() return {} end, Color4 = function() return {} end },
                   math = { get_default_rng = function() return {} end } }
   local function load(src, name) return setfenv(assert(loadstring(src, name)), env) end
   env.require = function(name)
      if name == 'constants' then
         return { raycast = { STANDING_RAYCAST_HEIGHT = 2 },
                  appeal = { APPEAL_SAMPLE_RADIUS = 8, APPEAL_OF_DISLIKED_ITEMS = -2, APPEAL_BONUS_FOR_LOVED_ITEM = 0.5,
                             APPEAL_BONUS_FOR_N_LIKED_ITEMS = { 0.1, 0.2 }, APPEAL_SAMPLE_DENOMINATOR = 10,
                             MIN_DISTANCE_BETWEEN_APPEAL_SAMPLES = 3 } }
      end
      return {}
   end
   TaskAction = load(TA_SRC, '@stonehearth/services/server/tasks/task_action.lua')()
   AppealComponent = load(AP_SRC, '@stonehearth/components/appeal/appeal_component.lua')()
   env.require = nil
   W.TaskAction, W.AppealComponent = TaskAction, AppealComponent
   load(AIC_CHUNK, '@stonehearth/components/ai/ai_component.lua')(AIC)
   env.stonehearth_expanded_churnprobe = nil
   local rl
   if probe then
      local R = env.radiant
      R.events.listen = function(sender, ev, a, b)
         if sender == R and ev == 'radiant:required_loaded' then rl = a; return {} end
         return listen(sender, ev, a, b)
      end
      load(MSRC, '@stonehearth_expanded_churnprobe/stonehearth_expanded_churnprobe_server.lua')()
      R.events.listen = listen
      rl()                                     -- required_loaded: wraps AppealComponent, starts the report loop
   end
   -- a registration through the stock function (triggers the probe's TaskAction wrap, as the first AI component does)
   local Dummy = class(); Dummy.name = 'dummy'; Dummy.does = 'test:dummy'
   setmetatable({}, AIC):_get_key_and_constructor_for_action(Dummy)
   for _, fn in ipairs(W.loops) do fn() end    -- first game loop: the probe starts its 60 s report timer
   W.report = function() W.clock = W.clock + 61e6; for _, fn in ipairs(W.loops) do fn() end end

   -- task, ai and frame stubs
   for i = 1, 3 do
      local t = { id = 'T' .. i, can = true, activity = 'test:act' .. i }
      function t:get_activity() return self.activity end
      function t:get_args() return { arg = self.id } end
      function t:get_id() return self.id end
      function t:get_name() return 'task ' .. self.id end
      function t:get_annotation() return nil end
      function t:__action_can_start_thinking(a) rec('can', self.id, a._id); W.clock = W.clock + 3; return self.can end
      function t:__action_try_start(a) rec('try_start', self.id, a._id); return self.can end
      function t:__action_completed(a) rec('completed', self.id, a._id) end
      function t:__action_stopped(a) rec('stopped', self.id, a._id); if W.r(3) == 1 then fire(self, 'stopped') end end
      function t:__action_destroyed(a) rec('destroyed', self.id, a._id) end
      W.tasks[i] = t
   end
   local function make_frame(activity)
      local f = {}
      function f:set_think_progress_cb(cb) rec('set_cb', activity); self.cb = cb end
      function f:set_utility_changed_cb(cb) rec('set_ucb', activity); self.ucb = cb end
      function f:start_thinking(args, cur)
         rec('f_start_thinking', activity, args.arg, cur)
         W.clock = W.clock + 50 + W.r(20)
         local k = W.r(10)
         if k == 1 then error('frame start_thinking failed') end
         if k == 2 then fire(W.tasks[W.r(#W.tasks)], 'work_availability_changed') end
         if k == 3 and self.cb then self.cb(self, 'ready') end
      end
      function f:stop_thinking()
         rec('f_stop_thinking', activity)
         W.clock = W.clock + 20 + W.r(10)
         local k = W.r(8)
         if k == 1 and #W.inst > 0 then
            local o = W.inst[W.r(#W.inst)]
            o:stop_thinking(nil, nil)          -- a nested engine stop (a child frame's TaskAction)
         elseif k == 2 then
            fire(W.tasks[W.r(#W.tasks)], 'started')
         elseif k == 3 then
            error('frame stop_thinking failed')
         end
      end
      function f:start() rec('f_start', activity) end
      function f:run() rec('f_run', activity) end
      function f:stop() rec('f_stop', activity) end
      function f:destroy() rec('f_destroy', activity) end
      function f:get_state() return 'x' end
      function f:get_debug_info() return { get = function() return { children = {} } end } end
      function f:get_utility() return 0.5 end
      return f
   end
   W.ai = { CURRENT = 'CURRENT' }
   function W.ai:spawn(activity) rec('spawn', activity); return make_frame(activity) end
   function W.ai:set_think_output() rec('set_think_output') end
   function W.ai:clear_think_output() rec('clear_think_output') end
   function W.ai:reject(r) rec('reject', r) end
   function W.ai:abort(r) rec('abort', r) end
   function W.ai:set_utility(u) rec('set_utility', u) end
   W.new_task_action = function(ti)
      local o = TaskAction(W.tasks[ti], { id = 'E' }, 'route', nil)
      W.inst[#W.inst + 1] = o
      return o
   end
   -- appeal instances (initialize() is not run: it needs the terrain; the fields it sets are given here)
   local URIS = { 'u:a', 'u:b', 'u:c', 'u:d', 'u:e' }
   W.items = {}
   for i, u in ipairs(URIS) do
      local it = { id = i, uri = u }
      function it:get_uri() return self.uri end
      function it:get_id() return self.id end
      W.items[i] = it
   end
   W.new_appeal = function(n)
      local o = setmetatable({}, AppealComponent)
      o.id = 'A' .. n
      o._sv = { item_preferences = { ['u:a'] = 'like', ['u:b'] = 'love', ['u:c'] = 'dislike' },
                item_discovered_flags = { ['u:b'] = false }, item_discovery_unseen_flag = false,
                last_sample = 0, effective_appeal = 0, last_adjust_timestamp = 0 }
      o.__saved_variables = { mark_changed = function() rec('mark', o.id) end }
      local subjects = {}
      function subjects:add_subject(uri) rec('add_subject', o.id, uri) end
      function subjects:add_override(t) rec('add_override', o.id, t.subject, t.sentiment, t.permanent, t.unvarying) end
      o._entity = { get_component = function(_, name) rec('get_component', o.id, name); if W.r(4) > 1 then return subjects end end }
      o._recently_seen_entities = {}
      o.get_local_appeal = function(self)
         rec('get_local_appeal', self.id)
         W.clock = W.clock + 30
         if W.next_err then error('get_local_appeal failed') end
         return W.next_value, W.next_items
      end
      W.apl[#W.apl + 1] = o
      return o
   end
   return W
end

-- world A observation (test side, world A only): the model's input
local function observe(W)
   local trace = {}
   W.trace = trace
   local TA = W.TaskAction
   local o_sst, o_st, o_sp = TA._start_stop_thinking, TA.start_thinking, TA.stop_thinking
   local function key(self) return 'task:' .. tostring(rawget(self, '_activity') or self.name or '?') end
   TA._start_stop_thinking = function(self, ...)
      local before = rawget(self, '_thinking') == true
      local t0 = W.clock
      trace[#trace + 1] = { k = 'b', t = W.clock }
      local r = pack(pcall(o_sst, self, ...))
      trace[#trace + 1] = { k = 'e', t = W.clock, ok = r[1], key = key(self) }
      trace[#trace + 1] = { k = 'sst', inst = self, key = key(self), before = before, after = rawget(self, '_thinking') == true,
                            ok = r[1], dt = W.clock - t0 }
      if not r[1] then error(r[2], 0) end
      return unpack(r, 2, r.n)
   end
   TA.start_thinking = function(self, ...)
      trace[#trace + 1] = { k = 'b', t = W.clock }
      local r = pack(pcall(o_st, self, ...))
      trace[#trace + 1] = { k = 'e', t = W.clock, ok = r[1], key = key(self) }
      if r[1] then trace[#trace + 1] = { k = 'st', inst = self } end
      if not r[1] then error(r[2], 0) end
      return unpack(r, 2, r.n)
   end
   TA.stop_thinking = function(self, ...)
      trace[#trace + 1] = { k = 'sp_begin', inst = self }
      trace[#trace + 1] = { k = 'b', t = W.clock }
      local r = pack(pcall(o_sp, self, ...))
      trace[#trace + 1] = { k = 'e', t = W.clock, ok = r[1], key = key(self) }
      trace[#trace + 1] = { k = 'sp_end', inst = self, ok = r[1] }
      if not r[1] then error(r[2], 0) end
      return unpack(r, 2, r.n)
   end
   local AC = W.AppealComponent
   local o_se = AC._sample_environment
   AC._sample_environment = function(self, ...)
      local pre, pre_ls = serialize(self._sv), self._sv.last_sample
      local t0 = W.clock
      local r = pack(pcall(o_se, self, ...))
      if r[1] then
         trace[#trace + 1] = { k = 'appeal', same = self._sv.last_sample == pre_ls, noop = serialize(self._sv) == pre, dt = W.clock - t0 }
      end
      if not r[1] then error(r[2], 0) end
      return unpack(r, 2, r.n)
   end
end

local function model(trace)
   local F, by_task, in_stop, stack = {}, {}, nil, {}
   local AP = { calls = 0, same = 0, noop = 0, us = 0 }
   local function f(k)
      F[k] = F[k] or { st_eng = 0, st_eng_us = 0, st_task = 0, st_task_us = 0, sp_eng = 0, sp_eng_us = 0, sp_task = 0, sp_task_us = 0, noop = 0, noop_us = 0 }
      return F[k]
   end
   for _, e in ipairs(trace) do
      if e.k == 'tick' then in_stop = nil; stack = {}
      elseif e.k == 'st' then by_task[e.inst] = false
      elseif e.k == 'sp_begin' then stack[#stack + 1] = in_stop; in_stop = e.inst
      elseif e.k == 'sp_end' then
         if e.ok then in_stop = stack[#stack]; stack[#stack] = nil; by_task[e.inst] = false end
      elseif e.k == 'sst' and e.ok then
         local c = f(e.key)
         if e.before == e.after then c.noop = c.noop + 1; c.noop_us = c.noop_us + e.dt
         elseif e.after then
            if by_task[e.inst] then c.st_task = c.st_task + 1; c.st_task_us = c.st_task_us + e.dt
            else c.st_eng = c.st_eng + 1; c.st_eng_us = c.st_eng_us + e.dt end
            by_task[e.inst] = false
         elseif in_stop == e.inst then c.sp_eng = c.sp_eng + 1; c.sp_eng_us = c.sp_eng_us + e.dt; by_task[e.inst] = false
         else c.sp_task = c.sp_task + 1; c.sp_task_us = c.sp_task_us + e.dt; by_task[e.inst] = true end
      elseif e.k == 'appeal' then
         AP.calls = AP.calls + 1; AP.us = AP.us + e.dt
         if e.same then AP.same = AP.same + 1 end
         if e.noop then AP.noop = AP.noop + 1 end
      end
   end
   -- exclusive time of the timed calls (start_thinking, stop_thinking, _start_stop_thinking): a call stack; an errored
   -- call adds nothing (neither its own time nor to its caller's nested time)
   local SELF, cs, NEST = {}, {}, 0
   for _, e in ipairs(trace) do
      if e.k == 'b' then cs[#cs + 1] = { t0 = e.t, child = 0 }
      elseif e.k == 'e' then
         local top = cs[#cs]; cs[#cs] = nil
         if e.ok then
            local dt = e.t - top.t0
            SELF[e.key] = (SELF[e.key] or 0) + dt - top.child
            if #cs > 0 then cs[#cs].child = cs[#cs].child + dt; NEST = NEST + dt end
         end
      end
   end
   return F, AP, SELF, NEST
end

local failures, total_ops, total_errors, n_trans, n_task, n_appeal, n_noop_ap = 0, 0, 0, 0, 0, 0, 0
local COV = { st_eng = 0, st_task = 0, sp_eng = 0, sp_task = 0, noop = 0, ap_same = 0, ap_changed = 0, ap_noop = 0, ap_same_but_changed = 0, nested_time = 0 }
local function fail(seed, msg) failures = failures + 1; if failures <= 10 then print('FAIL seed ' .. seed .. ': ' .. msg) end end
for seed = 1, SEEDS do
   local A, B = world(false, seed), world(true, seed)
   observe(A)
   local rA, rB = make_rng(seed), make_rng(seed)
   local function draw(n) local x = rA(n); rB(n); return x end
   for op = 1, OPS do
      local kind = draw(100)
      local la, lb = #A.log, #B.log
      local fa, fb
      if kind <= 8 or #A.inst == 0 then
         local ti = draw(3)
         fa = function() return A.new_task_action(ti) end
         fb = function() return B.new_task_action(ti) end
      elseif kind <= 32 then
         local i = draw(#A.inst)
         fa = function() return A.inst[i]:start_thinking(A.ai, 'E') end
         fb = function() return B.inst[i]:start_thinking(B.ai, 'E') end
      elseif kind <= 52 then
         local i = draw(#A.inst)
         fa = function() return A.inst[i]:stop_thinking(A.ai, 'E') end
         fb = function() return B.inst[i]:stop_thinking(B.ai, 'E') end
      elseif kind <= 66 then
         local function tick(W, probe)
            local q = W.queue; W.queue = {}
            local errs = {}
            for _, fn in ipairs(q) do local ok, e = pcall(fn); if not ok then errs[#errs + 1] = e end end
            if probe then for _, fn in ipairs(W.loops) do fn() end else W.trace[#W.trace + 1] = { k = 'tick' } end
            return table.concat(errs, '|')
         end
         fa = function() return tick(A, false) end
         fb = function() return tick(B, true) end
      elseif kind <= 80 then
         local ti, toggle, ev = draw(3), draw(3) > 1, ({ 'started', 'stopped', 'work_availability_changed' })[draw(3)]
         fa = function() if toggle then A.tasks[ti].can = not A.tasks[ti].can end; A.fire(A.tasks[ti], ev) end
         fb = function() if toggle then B.tasks[ti].can = not B.tasks[ti].can end; B.fire(B.tasks[ti], ev) end
      elseif kind <= 86 then
         local i, m = draw(#A.inst), ({ 'start', 'run', 'stop', 'stop', 'destroy' })[draw(5)]
         fa = function() return A.inst[i][m](A.inst[i], A.ai, 'E') end
         fb = function() return B.inst[i][m](B.inst[i], B.ai, 'E') end
      else
         -- appeal: sample (values from a small set so repeats happen), other writers, errors
         if #A.apl == 0 or draw(20) == 1 then
            local n = #A.apl + 1
            fa = function() A.new_appeal(n) end
            fb = function() B.new_appeal(n) end
         else
            local i, what = draw(#A.apl), draw(10)
            if what <= 7 then
               local v = ({ 0, 0.5, 0.5, 1.25, -0.2 })[draw(5)]
               local items, k = {}, draw(4) - 1
               for j = 1, k do items[j] = draw(5) end
               local err = draw(15) == 1
               local function run(W)
                  W.next_value, W.next_err = v, err
                  W.next_items = {}
                  for j, x in ipairs(items) do W.next_items[j] = W.items[x] end
                  return W.apl[i]:_sample_environment()
               end
               fa = function() return run(A) end
               fb = function() return run(B) end
            elseif what <= 9 then
               local fld, val = ({ 'effective_appeal', 'last_adjust_timestamp', 'item_discovery_unseen_flag' })[draw(3)], draw(3)
               fa = function() A.apl[i]._sv[fld] = val end
               fb = function() B.apl[i]._sv[fld] = val end
            else
               local u = ({ 'u:a', 'u:b', 'u:c' })[draw(3)]
               fa = function() A.apl[i]._sv.item_discovered_flags[u] = false end
               fb = function() B.apl[i]._sv.item_discovered_flags[u] = false end
            end
         end
      end
      local ra, rb = pack(pcall(fa)), pack(pcall(fb))
      total_ops = total_ops + 1
      if not ra[1] then total_errors = total_errors + 1 end
      -- results: compare plain values (instances / tables differ between the worlds by identity: compare their type)
      local function norm(r) local o = { n = r.n }; for j = 1, r.n do o[j] = type(r[j]) == 'table' and 'table' or r[j] end; return o end
      if not same(norm(ra), norm(rb)) then fail(seed, string.format('op %d (kind %d): results differ: %s / %s', op, kind, tostring(ra[2]), tostring(rb[2]))) end
      if #A.log - la ~= #B.log - lb then fail(seed, string.format('op %d (kind %d): %d vs %d stub calls', op, kind, #A.log - la, #B.log - lb))
      else
         for j = 1, #A.log - la do
            if not same(A.log[la + j], B.log[lb + j]) then fail(seed, string.format('op %d (kind %d): stub call %d differs', op, kind, j)); break end
         end
      end
      if A.clock ~= B.clock then fail(seed, string.format('op %d: clocks differ', op)) end
      if failures > 10 then break end
   end
   B.report()
   local wantF, wantA, wantS, wantNest = model(A.trace)
   local got, gotA, gotS, gotTot = {}, nil, {}, nil
   for _, l in ipairs(B.lines) do
      local x = { l:match('^churnprobe: flip (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (.+)$') }
      if #x == 11 then
         got[x[11]] = { st_eng = tonumber(x[1]), st_eng_us = tonumber(x[2]), st_task = tonumber(x[3]), st_task_us = tonumber(x[4]),
                        sp_eng = tonumber(x[5]), sp_eng_us = tonumber(x[6]), sp_task = tonumber(x[7]), sp_task_us = tonumber(x[8]),
                        noop = tonumber(x[9]), noop_us = tonumber(x[10]) }
      end
      local a = { l:match('^churnprobe: appeal calls (%d+) same_sample (%d+) noop (%d+) us (%d+)(.*)$') }
      if #a == 5 then gotA = { calls = tonumber(a[1]), same = tonumber(a[2]), noop = tonumber(a[3]), us = tonumber(a[4]), rest = a[5] } end
      local sf = { l:match('^churnprobe: self (%d+) (%d+) (.+)$') }
      if #sf == 3 then gotS[sf[3]] = tonumber(sf[1]) end
      local tt = l:match('^churnprobe: tot .* self_us (%d+) wasted_self_us %d+$')
      if tt then gotTot = tonumber(tt) end
      if l:find('probe error', 1, true) then fail(seed, 'probe error: ' .. l) end
   end
   local sumS, incl = 0, 0
   for k, v in pairs(wantS) do
      sumS = sumS + v
      if gotS[k] ~= v then fail(seed, string.format('self %s: probe %s, model %d', k, tostring(gotS[k]), v)) end
   end
   for k in pairs(gotS) do if not wantS[k] then fail(seed, 'unexpected self line ' .. k) end end
   if gotTot ~= sumS then fail(seed, string.format('tot self_us: probe %s, model %d', tostring(gotTot), sumS)) end

   COV.nested_time = COV.nested_time + wantNest
   for k, w in pairs(wantF) do
      local g = got[k]
      if not g then fail(seed, 'no flip line for ' .. k)
      else
         for fld, v in pairs(w) do if g[fld] ~= v then fail(seed, string.format('flip %s %s: probe %s, model %s', k, fld, tostring(g[fld]), tostring(v))) end end
         n_trans = n_trans + w.st_eng + w.st_task + w.sp_eng + w.sp_task
         for _, c in ipairs({ "st_eng", "st_task", "sp_eng", "sp_task", "noop" }) do COV[c] = COV[c] + w[c] end
         n_task = n_task + w.st_task
      end
   end
   for k in pairs(got) do if not wantF[k] then fail(seed, 'unexpected flip line ' .. k) end end
   if not gotA then fail(seed, 'no appeal line')
   else
      if gotA.rest ~= '' then fail(seed, 'appeal not wrapped: ' .. gotA.rest) end
      for _, fld in ipairs({ 'calls', 'same', 'noop', 'us' }) do
         if gotA[fld] ~= wantA[fld] then fail(seed, string.format('appeal %s: probe %d, model %d', fld, gotA[fld], wantA[fld])) end
      end
      n_appeal = n_appeal + wantA.calls; n_noop_ap = n_noop_ap + wantA.noop
      COV.ap_same = COV.ap_same + wantA.same; COV.ap_changed = COV.ap_changed + wantA.calls - wantA.same; COV.ap_noop = COV.ap_noop + wantA.noop; COV.ap_same_but_changed = COV.ap_same_but_changed + wantA.same - wantA.noop
   end
   if failures > 10 then break end
end
for c, v in pairs(COV) do if v == 0 then failures = failures + 1; print('FAIL coverage: no ' .. c .. ' case was exercised') end end
print(string.format('%s: %d seeds x %d ops (%d errors passed through), %d task transitions (%d task re-thinks), %d appeal samples (%d no-op), %d failures%s',
      failures == 0 and 'PASS' or 'FAIL', SEEDS, OPS, total_errors, n_trans, n_task, n_appeal, n_noop_ap, failures,
      MUT and (' [mutation ' .. MUT .. ']') or ''))
os.exit(failures == 0 and 0 or 1)
