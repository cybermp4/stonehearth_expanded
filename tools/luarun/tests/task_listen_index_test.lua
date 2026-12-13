-- Offline equivalence test for stonehearth_expanded_aifix task_listen_index (written from the stock files only; no other mod code read).
-- Runs the same random scenario twice on the REAL stock task_action.lua and task.lua (loaded under their real file
-- names, so the fix's span guard sees the stock code), with an emulation of the engine's EventManager:
--   listeners keyed by a global listener id, dispatched in a hash order of that id (unspecified, as in the engine),
--   snapshot at dispatch, a listener destroyed meanwhile is skipped, each call protected, UNLISTEN removes,
--   trigger_async queued until update(), on_game_loop_once = listen_once on radiant:gameloop.
-- World A = stock (three engine listeners per thinking TaskAction), world B = the same files with stonehearth_expanded_aifix applied.
-- Scenario ops: tasks created / started / destroyed (times nil or 1-4), TaskActions created / start_thinking /
-- stop_thinking / start / run / stop / destroy, workers removed and re-added, the execution frame's think-progress and
-- utility callbacks (ready / unready / rejected / bogus), injected errors in start_thinking / stop_thinking, async
-- updates and game loops.
-- Compared after EVERY op: each action's own call log (frame + AI calls, in its own order), its flags (_thinking,
-- _ready, _should_think, which listener handles are set), every task's state / running / completed counts, and the
-- errors raised (op errors and errors reported from dispatched handlers, file:line stripped). The ORDER in which
-- different actions are called within one dispatch is NOT compared: stock uses the engine's hash order; it differs
-- between the worlds anyway because the fix creates fewer engine listeners (other listeners' ids shift).
-- Usage: luarun.exe <lua dll> task_listen_index_test.lua <stock task_action.lua> <stock task.lua> <stonehearth_expanded_aifix_server.lua>
--        [seeds] [steps] [mutation] [mode]
--   mode = wake         both worlds also switch task_wait_wake on: world A = stock + task_wait_wake (its own copy of the
--                       function), world B = task_listen_index carrying task_wait_wake; the two copies must agree
--                       (without wake, world B sets task_wait_wake off: it is on by default since 2026-11-22)
--   mutation = alive    break the fix (a destroyed handle stays in its list slot, so it is called again, and after pool
--                       reuse sits in two slots): the test must FAIL
--   mutation = nopool   handles are never reused (v1's allocation pattern): must still PASS
--   mutation = reverse  dispatch subscribers in reverse order: must still PASS (order among actions does not matter)
-- The end of the run prints the fix's handle counters (subscriptions, handles made) for the patched worlds.
local TA_PATH, TASK_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local SEEDS, STEPS = tonumber(arg[4] or '200'), tonumber(arg[5] or '2000')
local MUTATION = arg[6] ~= "" and arg[6] or nil
local MODE = arg[7]
local NW = 12                         -- workers in the task group (town tasks: one TaskAction per worker)
assert(TA_PATH and TASK_PATH and MOD_PATH, 'usage: see header')

local function read(p)
   local f = assert(io.open(p, 'rb'))
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end
local TA_SRC, TASK_SRC, MOD_SRC = read(TA_PATH), read(TASK_PATH), read(MOD_PATH)
if MUTATION == 'alive' then
   local n
   MOD_SRC, n = MOD_SRC:gsub('list%[slot%] = false\n', 'list[slot] = list[slot]\n')
   assert(n == 1, 'alive mutation did not apply')
elseif MUTATION == 'nopool' then
   local n
   MOD_SRC, n = MOD_SRC:gsub('if pool and npool < POOL_MAX then', 'if false then')
   assert(n == 1, 'nopool mutation did not apply')
elseif MUTATION == 'reverse' then
   local n
   MOD_SRC, n = MOD_SRC:gsub('for i = 1, n do\n         local e = list%[i%]', 'for i = n, 1, -1 do\n         local e = list[i]')
   assert(n == 1, 'reverse mutation did not apply')
end

local function make_rng(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   return function(n)
      s = (s * 16807) % 2147483647
      return (s % n) + 1
   end
end

local function norm(msg)
   msg = tostring(msg)
   return (msg:gsub('^[^\n]-:%d+: ', ''))
end

-- one world ---------------------------------------------------------------------------------------------------------
local function run_world(patched, seed)
   local W = { errors = {}, modlog = {}, listen_calls = 0, task_listen_calls = 0, cpcalls = 0, in_dispatch = 0,
               stops_in_dispatch = 0 }
   local salt = seed * 7919

   -- engine EventManager emulation
   local next_id = 1
   local by_sender = setmetatable({}, { __mode = 'k' })
   local queue = {}
   local UNLISTEN = { 'remove installed hook' }
   local function hkey(id) return ((id + salt) * 2654435761) % 4294967291 end
   local function listen(sender, event, a, b, once)
      local obj, fn = a, b
      if b == nil then obj, fn = nil, a end
      assert(type(fn) == 'function', 'listen: no function')
      W.listen_calls = W.listen_calls + 1
      if type(sender) == 'table' and sender._is_task then
         W.task_listen_calls = W.task_listen_calls + 1
      end
      local evs = by_sender[sender]
      if not evs then evs = {}; by_sender[sender] = evs end
      local ls = evs[event]
      if not ls then ls = {}; evs[event] = ls end
      local L = { id = next_id, obj = obj, fn = fn, alive = true, once = once }
      next_id = next_id + 1
      ls[L.id] = L
      L.destroy = function(self)
         if self.alive then
            self.alive = false
            ls[self.id] = nil
         end
      end
      return L
   end
   local function dispatch(sender, event, args, argn)
      local evs = by_sender[sender]
      local ls = evs and evs[event]
      if not ls then return end
      local snap = {}
      for _, L in pairs(ls) do snap[#snap + 1] = L end
      table.sort(snap, function(x, y) return hkey(x.id) < hkey(y.id) end)
      for _, L in ipairs(snap) do
         if L.alive then
            if L.once then L:destroy() end
            W.cpcalls = W.cpcalls + 1
            local ok, r
            if L.obj ~= nil then
               ok, r = pcall(L.fn, L.obj, unpack(args, 1, argn))
            else
               ok, r = pcall(L.fn, unpack(args, 1, argn))
            end
            if not ok then
               W.errors[#W.errors + 1] = 'dispatch: ' .. norm(r)
            elseif r == UNLISTEN then
               L:destroy()
            end
         end
      end
   end

   local function logger()
      local lg = {}
      local nop = function() end
      for _, k in ipairs({ 'debug', 'detail', 'spam', 'info', 'warning', 'error' }) do lg[k] = nop end
      lg.set_prefix = function(self) return self end
      lg.set_entity = function(self) return self end
      lg.is_enabled = function() return false end
      return lg
   end

   local radiant = {}
   radiant.class = function()
      local c = {}
      c.__index = c
      return setmetatable(c, { __call = function(cls, ...)
         local o = setmetatable({}, cls)
         if cls.__init then cls.__init(o, ...) end
         return o
      end })
   end
   radiant.events = {
      UNLISTEN = UNLISTEN,
      listen = function(s, e, a, b) return listen(s, e, a, b, false) end,
      listen_once = function(s, e, a, b) return listen(s, e, a, b, true) end,
      trigger_async = function(s, e, ...)
         queue[#queue + 1] = { s, e, { ... }, select('#', ...) }
      end,
      trigger = function(s, e, ...) dispatch(s, e, { ... }, select('#', ...)) end,
   }
   radiant.on_game_loop_once = function(reason, cb) return radiant.events.listen_once(radiant, 'radiant:gameloop', cb) end
   radiant.log = { create_logger = logger, DETAIL = 7,
                   write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end }  -- formats like radiant log.lua:28-38
   radiant.create_datastore = function()
      return { modify = function(self, f) f({}) end, destroy = function() end }
   end
   radiant.default_xpcall_handler = function(err)
      W.errors[#W.errors + 1] = 'dispatch: ' .. norm(err)
      return err
   end
   local CONF = { ['mods.stonehearth_expanded_aifix.task_listen_index'] = patched or nil,         -- opt-in since 2026-11-20
                  ['mods.stonehearth_expanded_aifix.task_wait_wake'] = (MODE == 'wake') }   -- set off explicitly otherwise: on by default since 2026-11-22
   radiant.util = { get_global_config = function(k, d) local v = CONF[k]; if v == nil then return d end return v end }
   radiant.get_realtime = function() return 0 end
   local ids = 0
   local stonehearth = {
      ai = { get_next_object_id = function() ids = ids + 1; return ids end,
             add_ai_graph_node = function() end, format_args = function() return '' end, CURRENT = {} },
      tasks = { get_next_task_id = function() ids = ids + 1; return ids end },
   }
   _G.radiant, _G.stonehearth = radiant, stonehearth

   local TaskAction = assert(loadstring(TA_SRC, '@stonehearth/services/server/tasks/task_action.lua'))()
   local Task = assert(loadstring(TASK_SRC, '@stonehearth/services/server/tasks/task.lua'))()
   radiant.mods = { require = function(name)
      if name == 'stonehearth.services.server.tasks.task_action' then return TaskAction end
      return nil
   end }
   if patched or MODE == 'wake' then
      _G.stonehearth_expanded_aifix = nil
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_aifix_server.lua'))()
      dispatch(radiant, 'radiant:required_loaded', {}, 0)
      local ok = false
      for _, l in ipairs(W.modlog) do if l:find('task_listen_index: applied', 1, true) then ok = true end end
      local want = patched and 'task_listen_index: applied' or 'task_wait_wake: applied'
      ok = false
      for _, l in ipairs(W.modlog) do if l:find(want, 1, true) then ok = true end end
      if MODE == 'wake' and patched then
         local inside = false
         for _, l in ipairs(W.modlog) do if l:find("in task_listen_index's copy", 1, true) then inside = true end end
         ok = ok and inside
      end
      assert(ok, want .. ' not found: ' .. table.concat(W.modlog, ' / '))
   end

   -- scenario state
   local rnd = make_rng(seed)
   local workers = {}
   for i = 1, NW do workers[i] = { _wid = i } end
   local group = { _workers = {}, get_name = function() return 'group' end }
   group.contains_worker = function(_, e) return e ~= nil and group._workers[e] == true end
   for i = 1, NW do group._workers[workers[i]] = true end
   local tasks, actions = {}, {}

   local function new_action(task, wi)
      local a = { log = {}, fail = {} }
      local function L(s) a.log[#a.log + 1] = s end
      local frame = { }
      function frame:set_think_progress_cb(cb) self.think_cb = cb; L('frame.set_think_progress_cb') end
      function frame:set_utility_changed_cb(cb) self.util_cb = cb; L('frame.set_utility_changed_cb') end
      function frame:start_thinking() L('frame.start_thinking')
         if a.fail.start then a.fail.start = nil; error('injected start_thinking failure') end end
      function frame:stop_thinking() L('frame.stop_thinking')
         if W.in_dispatch > 0 then W.stops_in_dispatch = W.stops_in_dispatch + 1 end
         if a.fail.stop then a.fail.stop = nil; error('injected stop_thinking failure') end end
      function frame:start() L('frame.start') end
      function frame:run() L('frame.run') end
      function frame:stop() L('frame.stop') end
      function frame:destroy() L('frame.destroy') end
      function frame:get_state() return 'x' end
      function frame:get_utility() L('frame.get_utility'); return 0.6 end
      local ai = { CURRENT = {} }
      function ai:spawn() L('ai.spawn'); return frame end
      function ai:set_think_output() L('ai.set_think_output') end
      function ai:clear_think_output() L('ai.clear_think_output') end
      function ai:reject(m) L('ai.reject ' .. tostring(m)) end
      function ai:set_utility(u) L('ai.set_utility ' .. tostring(u)) end
      function ai:abort(m) L('ai.abort ' .. tostring(m)) end
      local ta = TaskAction(task.obj, workers[wi], 'route', nil)
      ta.does = 'stonehearth:test'
      ta.name = task.obj:get_name()
      ta.args = {}
      ta.priority = task.priority
      a.ta, a.ai, a.frame, a.task, a.worker = ta, ai, frame, task, workers[wi]
      actions[#actions + 1] = a
   end

   local snaps = {}
   local function snapshot(step, opname, err)
      local parts = { opname, err and ('ERR ' .. norm(err)) or '' }
      for i, a in ipairs(actions) do
         local t = a.ta
         parts[#parts + 1] = string.format('a%d[%s%s%s %s%s%s %d]', i, tostring(t._thinking), tostring(t._ready),
               tostring(t._should_think), t._started_listener and 'S' or '-', t._stopped_listener and 'T' or '-',
               t._work_available_listener and 'W' or '-', #a.log)
      end
      for i, tk in ipairs(tasks) do
         local o = tk.obj
         local run = 0
         for _ in pairs(o._running_actions) do run = run + 1 end
         parts[#parts + 1] = string.format('t%d[%s %d %d]', i, tostring(o._state), run, o._complete_count)
      end
      local errs = {}
      for i, e in ipairs(W.errors) do errs[i] = e end
      table.sort(errs)
      parts[#parts + 1] = 'errors{' .. table.concat(errs, '|') .. '}'
      snaps[step] = table.concat(parts, ' ')
   end

   local function pick_action()
      if #actions == 0 then return nil end
      return actions[rnd(#actions)]
   end

   for step = 1, STEPS do
      local op = rnd(100)
      local name, ok, err = 'noop', true, nil
      local a = (op > 6) and pick_action() or nil
      local function try(f, ...) ok, err = pcall(f, ...) end
      if op <= 3 then
         if #tasks < 6 then
            name = 'new_task'
            local util = rnd(2) == 1 and { 0.2, 0.8 } or 0.5
            local times = rnd(3) == 1 and nil or rnd(4)
            local t = { priority = util }
            try(function()
               t.obj = Task(group, 'stonehearth:test', {}, util)
               t.obj._is_task = true
               if times then t.obj:times(times) end
            end)
            tasks[#tasks + 1] = t
         end
      elseif op <= 6 then
         if #tasks > 0 then
            local t = tasks[rnd(#tasks)]
            if t.obj._state == 'paused' then name = 'task_start'; try(function() t.obj:start() end)
            elseif rnd(10) == 1 then name = 'task_destroy'; try(function() t.obj:destroy() end) end
         end
      elseif op <= 10 then
         if #tasks > 0 and #actions < 80 then
            name = 'new_action'
            local t = tasks[rnd(#tasks)]
            try(new_action, t, rnd(NW))
         end
      elseif a == nil then
         name = 'noop'
      elseif op <= 22 then
         name = 'start_thinking'; try(function() a.ta:start_thinking(a.ai, a.worker) end)
      elseif op <= 30 then
         name = 'stop_thinking'; try(function() a.ta:stop_thinking(a.ai, a.worker) end)
      elseif op <= 36 then
         name = 'start'; try(function() a.ta:start(a.ai, a.worker) end)
      elseif op <= 39 then
         name = 'run'; try(function() a.ta:run() end)
      elseif op <= 45 then
         name = 'stop'; try(function() a.ta:stop(a.ai, a.worker) end)
      elseif op <= 46 then
         name = 'destroy'; try(function() a.ta:destroy() end)
      elseif op <= 49 then
         local w = workers[rnd(NW)]
         name = 'worker_toggle'
         group._workers[w] = not group._workers[w] or nil
      elseif op <= 57 then
         local cb = a.frame.think_cb
         if cb then
            local r = rnd(20)
            local state = r <= 9 and 'ready' or r <= 16 and 'unready' or r <= 19 and 'rejected' or 'bogus'
            name = 'think_cb ' .. state
            try(cb, a.frame, state, nil)
         end
      elseif op <= 59 then
         if a.frame.util_cb then name = 'utility_cb'; try(a.frame.util_cb) end
      elseif op <= 61 then
         name = 'arm_failure'
         if rnd(2) == 1 then a.fail.start = true else a.fail.stop = true end
      elseif op <= 84 then
         name = 'update'
         local q = queue
         queue = {}
         W.in_dispatch = W.in_dispatch + 1
         for _, ev in ipairs(q) do dispatch(ev[1], ev[2], ev[3], ev[4]) end
         W.in_dispatch = W.in_dispatch - 1
      else
         name = 'gameloop'
         dispatch(radiant, 'radiant:gameloop', {}, 0)
      end
      snapshot(step, name, (not ok) and err or nil)
   end
   local logs = {}
   for i, a in ipairs(actions) do logs[i] = table.concat(a.log, ',') end
   W.snaps, W.logs = snaps, logs
   return W
end

local fails, total_calls = 0, 0
local stats = { 0, 0, 0, 0, 0, 0, 0 }
for seed = 1, SEEDS do
   local A = run_world(false, seed)
   local B = run_world(true, seed)
   local bad
   for step = 1, STEPS do
      if A.snaps[step] ~= B.snaps[step] then
         bad = string.format('seed %d step %d:\n  stock %s\n  fixed %s', seed, step, A.snaps[step], B.snaps[step])
         break
      end
   end
   if not bad then
      for i = 1, math.max(#A.logs, #B.logs) do
         if A.logs[i] ~= B.logs[i] then
            bad = string.format('seed %d action %d log differs:\n  stock %s\n  fixed %s', seed, i, tostring(A.logs[i]),
                  tostring(B.logs[i]))
            break
         end
      end
   end
   if bad then
      fails = fails + 1
      if fails <= 3 then print('DIFF ' .. bad) end
   end
   for _, l in ipairs(A.logs) do total_calls = total_calls + select(2, l:gsub(',', ',')) + 1 end
   stats[1] = stats[1] + A.task_listen_calls
   stats[2] = stats[2] + B.task_listen_calls
   stats[3] = stats[3] + A.cpcalls
   stats[4] = stats[4] + B.cpcalls
   stats[5] = stats[5] + #A.errors
   stats[6] = stats[6] + #B.errors
   stats[7] = stats[7] + A.stops_in_dispatch
   local ts = rawget(_G, "stonehearth_expanded_aifix") and stonehearth_expanded_aifix._task_listen_stats
   if ts then stats[8] = (stats[8] or 0) + ts.subscribed; stats[9] = (stats[9] or 0) + (ts.made or ts.subscribed) end
end
print(string.format('%d seeds x %d ops, %d frame/AI calls compared per action, errors raised: stock %d, fixed %d',
      SEEDS, STEPS, total_calls, stats[5], stats[6]))
print(string.format('thinking stopped by a task event (stock): %d', stats[7]))
if stats[8] then
   print(string.format("fix handles: %d subscriptions, %d handles made (%.1f %% reused from the pool)", stats[8], stats[9],
         stats[8] > 0 and 100 * (stats[8] - stats[9]) / stats[8] or 0))
end
print(string.format('engine listeners created on tasks: stock %d, fixed %d; engine -> Lua dispatch calls: stock %d, fixed %d',
      stats[1], stats[2], stats[3], stats[4]))
if fails > 0 then
   print(string.format('FAIL: %d of %d seeds differ%s', fails, SEEDS, MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
else
   print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
end
