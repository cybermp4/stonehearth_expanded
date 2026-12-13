-- Offline test for stonehearth_expanded_aifix task_wait_wake (catalogue E1 + E2; written from the stock files only, no other mod code).
-- Loads the REAL stock task_action.lua and task.lua under their real file names and runs fixed scenarios in three
-- worlds: stock (no mod), wake (task_wait_wake on its own copy of _start_stop_thinking) and index (task_listen_index
-- carrying task_wait_wake). Engine emulation as in task_listen_index_test: listeners keyed by id, snapshot at dispatch,
-- trigger_async queued until update(), on_game_loop_once = once on radiant:gameloop. A unit follows the engine's order:
-- start_thinking, (ready), start, then stop_thinking right after start.
-- Usage: luarun.exe <lua dll> task_wait_wake_test.lua <stock task_action.lua> <stock task.lua> <stonehearth_expanded_aifix_server.lua>
--        [mutation]
--   mutation = noclear  the turned-away action keeps its ready output: must FAIL
--   mutation = nokeep   the listeners are dropped at a turn-away as in stock: must FAIL
--   mutation = nowait   an action turned away before it thought gets no listeners: must FAIL
local TA_PATH, TASK_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
assert(TA_PATH and TASK_PATH and MOD_PATH, 'usage: see header')

local function read(p)
   local f = assert(io.open(p, 'rb'))
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end
local TA_SRC, TASK_SRC, MOD_SRC = read(TA_PATH), read(TASK_PATH), read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'noclear' then
   mutate('               self._ai:clear_think_output()\n               self:update_debug_info()\n               wake.n.withdrawn',
          '               self:update_debug_info()\n               wake.n.withdrawn')
elseif MUTATION == 'nokeep' then
   mutate('         if wake and self._should_think then', '         if false then')
elseif MUTATION == 'nowait' then
   mutate('            if not has_all(self) then\n               drop_all(self)\n               listen_all(self)',
          '            if false then\n               drop_all(self)\n               listen_all(self)')
elseif MUTATION ~= nil then
   error('unknown mutation ' .. MUTATION)
end

local function world(kind)
   local W = { modlog = {}, errors = {} }
   local next_id, by_sender, queue = 1, setmetatable({}, { __mode = 'k' }), {}
   local function listen(sender, event, a, b, once)
      local obj, fn = a, b
      if b == nil then obj, fn = nil, a end
      local evs = by_sender[sender] or {}
      by_sender[sender] = evs
      local ls = evs[event] or {}
      evs[event] = ls
      local L = { id = next_id, obj = obj, fn = fn, alive = true, once = once }
      next_id = next_id + 1
      ls[L.id] = L
      L.destroy = function(self)
         if self.alive then self.alive = false; ls[self.id] = nil end
      end
      return L
   end
   local function dispatch(sender, event, args, argn)
      local ls = by_sender[sender] and by_sender[sender][event]
      if not ls then return end
      local snap = {}
      for _, L in pairs(ls) do snap[#snap + 1] = L end
      table.sort(snap, function(x, y) return x.id < y.id end)
      for _, L in ipairs(snap) do
         if L.alive then
            if L.once then L:destroy() end
            local ok, r
            if L.obj ~= nil then ok, r = pcall(L.fn, L.obj, unpack(args, 1, argn)) else ok, r = pcall(L.fn, unpack(args, 1, argn)) end
            if not ok then W.errors[#W.errors + 1] = tostring(r) end
         end
      end
   end
   function W.engine_listeners(sender)            -- live engine listeners on a sender (all events)
      local n = 0
      for _, ls in pairs(by_sender[sender] or {}) do for _ in pairs(ls) do n = n + 1 end end
      return n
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
      UNLISTEN = {},
      listen = function(s, e, a, b) return listen(s, e, a, b, false) end,
      listen_once = function(s, e, a, b) return listen(s, e, a, b, true) end,
      trigger_async = function(s, e, ...) queue[#queue + 1] = { s, e, { ... }, select('#', ...) } end,
      trigger = function(s, e, ...) dispatch(s, e, { ... }, select('#', ...)) end,
   }
   radiant.on_game_loop_once = function(reason, cb) return radiant.events.listen_once(radiant, 'radiant:gameloop', cb) end
   radiant.log = { create_logger = logger, DETAIL = 7,
                   write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end }
   radiant.create_datastore = function() return { modify = function(self, f) f({}) end, destroy = function() end } end
   radiant.default_xpcall_handler = function(err) W.errors[#W.errors + 1] = tostring(err); return err end
   local CONF = { ['mods.stonehearth_expanded_aifix.task_wait_wake'] = kind ~= 'stock' or nil,
                  ['mods.stonehearth_expanded_aifix.task_listen_index'] = kind == 'index' or nil }
   radiant.util = { get_global_config = function(k, d) local v = CONF[k]; if v == nil then return d end return v end }
   radiant.get_realtime = function() return 0 end
   local ids = 0
   _G.radiant = radiant
   _G.stonehearth = {
      ai = { get_next_object_id = function() ids = ids + 1; return ids end, add_ai_graph_node = function() end,
             format_args = function() return '' end },
      tasks = { get_next_task_id = function() ids = ids + 1; return ids end },
   }
   local TaskAction = assert(loadstring(TA_SRC, '@stonehearth/services/server/tasks/task_action.lua'))()
   local Task = assert(loadstring(TASK_SRC, '@stonehearth/services/server/tasks/task.lua'))()
   radiant.mods = { require = function(name)
      if name == 'stonehearth.services.server.tasks.task_action' then return TaskAction end
   end }
   if kind ~= 'stock' then
      _G.stonehearth_expanded_aifix = nil
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_aifix_server.lua'))()
      dispatch(radiant, 'radiant:required_loaded', {}, 0)
      local want = kind == 'index' and "task_wait_wake: on (in task_listen_index's copy" or 'task_wait_wake: applied'
      local ok = false
      for _, l in ipairs(W.modlog) do if l:find(want, 1, true) then ok = true end end
      assert(ok, kind .. ': ' .. want .. ' not in log: ' .. table.concat(W.modlog, ' / '))
   end

   local group = { _workers = {}, get_name = function() return 'group' end }
   group.contains_worker = function(_, e) return e ~= nil and group._workers[e] == true end
   function W.task(times)
      local t = Task(group, 'stonehearth:test', {}, 0.5)
      if times then t:times(times) end
      t:start()
      return t
   end
   function W.action(task, name)
      local worker = { name = name }
      group._workers[worker] = true
      local a = { log = {}, count = {} }
      local function L(s) a.log[#a.log + 1] = s; a.count[s] = (a.count[s] or 0) + 1 end
      local frame = {}
      function frame:set_think_progress_cb(cb) self.think_cb = cb end
      function frame:set_utility_changed_cb(cb) end
      function frame:start_thinking() L('frame.start_thinking') end
      function frame:stop_thinking() L('frame.stop_thinking') end
      function frame:start() L('frame.start') end
      function frame:run() L('frame.run') end
      function frame:stop() L('frame.stop') end
      function frame:destroy() L('frame.destroy') end
      function frame:get_state() return 'x' end
      function frame:get_utility() return 0.5 end
      local ai = { CURRENT = {} }
      function ai:spawn() return frame end
      function ai:set_think_output() L('ai.set_think_output') end
      function ai:clear_think_output() L('ai.clear_think_output') end
      function ai:reject() L('ai.reject') end
      function ai:set_utility() end
      function ai:abort(m) L('ai.abort') end
      a.ta = TaskAction(task, worker, 'route', nil)
      a.ai, a.frame, a.worker = ai, frame, worker
      a.n = function(s) return a.count[s] or 0 end
      a.listening = function() return a.ta._work_available_listener ~= nil end
      -- the unit's calls, in the engine's order
      a.think = function() a.ta:start_thinking(ai, worker) end
      a.ready = function() frame.think_cb(frame, 'ready', nil) end
      a.take = function() a.ta:start(ai, worker); a.ta:stop_thinking(ai, worker) end   -- start, then stop_thinking
      a.unthink = function() a.ta:stop_thinking(ai, worker) end
      a.give_up = function() a.ta:stop(ai, worker) end
      a.finish = function() a.ta:run(); a.ta:stop(ai, worker) end
      return a
   end
   function W.update()
      local q = queue
      queue = {}
      for _, ev in ipairs(q) do dispatch(ev[1], ev[2], ev[3], ev[4]) end
   end
   function W.gameloop() dispatch(radiant, 'radiant:gameloop', {}, 0) end
   return W
end

local fails, checks = 0, 0
local function check(kind, what, cond)
   checks = checks + 1
   if not cond then
      fails = fails + 1
      print('FAIL [' .. kind .. '] ' .. what)
   end
end

for _, kind in ipairs({ 'stock', 'wake', 'index' }) do
   local fixed = kind ~= 'stock'

   -- 1. E1 + E2: a waiter that was thinking (and ready) when another worker took the only place
   do
      local W = world(kind)
      local t = W.task(1)
      local a1, a2 = W.action(t, 'w1'), W.action(t, 'w2')
      a1.think(); a2.think(); W.gameloop()
      check(kind, '1 both think', a1.ta._thinking and a2.ta._thinking)
      a2.ready()
      a1.take()                                     -- the only place is taken
      W.update()
      check(kind, '1 waiter stops thinking', a2.ta._thinking == false)
      if fixed then
         check(kind, '1 ready output taken back', a2.n('ai.clear_think_output') == 1 and a2.ta._ready == false)
         check(kind, '1 listeners kept while waiting', a2.listening())
      else
         check(kind, '1 stock leaves the ready output', a2.n('ai.clear_think_output') == 0 and a2.ta._ready == true)
         check(kind, '1 stock drops the listeners', not a2.listening())
      end
      a1.give_up()                                  -- the holder gives up: place free again
      W.update()
      if fixed then
         check(kind, '1 waiter woken', a2.ta._thinking == true and a2.n('frame.start_thinking') == 2)
      else
         check(kind, '1 stock: waiter not woken', a2.ta._thinking == false and a2.n('frame.start_thinking') == 1)
      end
      a2.ready(); a2.take()
      check(kind, '1 no abort when the waiter takes it after the wake', not fixed or a2.n('ai.abort') == 0)
      check(kind, '1 taken: no listeners on the runner', not a2.listening())
      check(kind, '1 no errors', #W.errors == 0)
   end

   -- 2. E2: an action turned away before it ever thought
   do
      local W = world(kind)
      local t = W.task(1)
      local a1, a3 = W.action(t, 'w1'), W.action(t, 'w3')
      a1.think(); W.gameloop(); a1.ready(); a1.take(); W.update()
      a3.think(); W.gameloop()
      check(kind, '2 turned away from the start', a3.ta._thinking ~= true and a3.n('frame.start_thinking') == 0)
      check(kind, '2 listening while waiting', a3.listening() == fixed)
      a1.give_up(); W.update()
      check(kind, '2 woken when the place frees', (a3.ta._thinking == true) == fixed)
      check(kind, '2 no errors', #W.errors == 0)
   end

   -- 3. a finished task wakes nobody; destroy drops the kept listeners
   do
      local W = world(kind)
      local t = W.task(1)
      local a1, a2 = W.action(t, 'w1'), W.action(t, 'w2')
      a1.think(); a2.think(); W.gameloop(); a1.ready(); a2.ready(); a1.take(); W.update()
      a1.finish(); W.update()
      check(kind, '3 task completed', t._state == 'destroyed')
      check(kind, '3 nobody woken by the completion', a2.n('frame.start_thinking') == 1 and a2.ta._thinking == false)
      a2.ta:destroy(); a1.ta:destroy()
      check(kind, '3 destroy drops the listeners', not a2.listening() and a2.ta._started_listener == nil)
      check(kind, '3 no engine listeners left on the task', W.engine_listeners(t) == 0)
      check(kind, '3 no errors', #W.errors == 0)
   end

   -- 4. the unit's stop_thinking ends the wait (no listener left, no later wake)
   do
      local W = world(kind)
      local t = W.task(1)
      local a1, a2 = W.action(t, 'w1'), W.action(t, 'w2')
      a1.think(); a2.think(); W.gameloop(); a2.ready(); a1.take(); W.update()
      a2.unthink()
      check(kind, '4 stop_thinking drops the kept listeners', not a2.listening() and a2.ta._stopped_listener == nil)
      a1.give_up(); W.update()
      check(kind, '4 no wake after the unit stopped wanting it', a2.ta._thinking == false and a2.n('frame.start_thinking') == 1)
      check(kind, '4 no engine listeners on the task', W.engine_listeners(t) == 0)
      a2.think(); W.gameloop()
      check(kind, '4 a new start_thinking thinks again', a2.ta._thinking == true and a2.n('frame.start_thinking') == 2)
      check(kind, '4 no errors', #W.errors == 0)
   end

   -- 5. times(2): one runner gives up, one keeps running; only the waiter is woken
   do
      local W = world(kind)
      local t = W.task(2)
      local a1, a2, a3 = W.action(t, 'w1'), W.action(t, 'w2'), W.action(t, 'w3')
      a1.think(); a2.think(); a3.think(); W.gameloop(); a1.ready(); a2.ready(); a3.ready()
      a1.take(); a2.take(); W.update()
      check(kind, '5 third worker turned away', a3.ta._thinking == false)
      a1.give_up(); W.update()
      check(kind, '5 waiter woken', (a3.ta._thinking == true) == fixed)
      check(kind, '5 the other runner untouched', a2.n('frame.stop') == 0 and a2.n('ai.clear_think_output') == 0)
      check(kind, '5 no errors', #W.errors == 0)
   end
end

print(string.format('%d checks in 3 worlds (stock, task_wait_wake, task_listen_index + task_wait_wake)', checks))
if fails > 0 then
   print(string.format('FAIL: %d checks%s', fails, MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
else
   print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
end
