-- Offline cost bench for stonehearth_expanded_aifix task_listen_index (not a pass/fail test). Uses the engine emulation and setup of
-- task_listen_index_test.lua (copied below) with the REAL stock task_action.lua / task.lua: one task, NW TaskActions all
-- thinking, then CYCLES think stop + start cycles of one TaskAction at a time. Prints, for the stock code (with the
-- emulated engine listeners) and for the fix, the Lua garbage per cycle (GC stopped, collectgarbage('count')) and the
-- time per cycle (os.clock). NW = 1 is the case where the task's only thinking worker stops and starts.
-- Usage: luarun.exe <lua dll> task_listen_index_bench.lua <stock task_action.lua> <stock task.lua> <stonehearth_expanded_aifix_server.lua>
--        [cycles=200000] [NW=50]
local TA_PATH, TASK_PATH, MOD_PATH, CYCLES, NW = arg[1], arg[2], arg[3], tonumber(arg[4] or '200000'), tonumber(arg[5] or '50')
local function read(p)
   local f = assert(io.open(p, 'rb'))
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end
local TA_SRC, TASK_SRC, MOD_SRC = read(TA_PATH), read(TASK_PATH), read(MOD_PATH)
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
   radiant.util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_aifix.task_listen_index' then return true end return d end }  -- opt-in since 2026-11-20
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
   if patched then
      _G.stonehearth_expanded_aifix = nil
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_aifix_server.lua'))()
      dispatch(radiant, 'radiant:required_loaded', {}, 0)
      local ok = false
      for _, l in ipairs(W.modlog) do if l:find('task_listen_index: applied', 1, true) then ok = true end end
      assert(ok, 'task_listen_index not applied: ' .. table.concat(W.modlog, ' / '))
   end
   local workers = {}
   for i = 1, NW do workers[i] = { _wid = i } end
   local group = { _workers = {}, get_name = function() return 'group' end }
   group.contains_worker = function(_, e) return e ~= nil and group._workers[e] == true end
   for i = 1, NW do group._workers[workers[i]] = true end
   local task = Task(group, 'stonehearth:test', {}, 0.5)
   task._is_task = true
   task:start()
   local acts = {}
   for i = 1, NW do
      local frame = {}
      function frame:set_think_progress_cb(cb) end
      function frame:set_utility_changed_cb(cb) end
      function frame:start_thinking() end
      function frame:stop_thinking() end
      function frame:get_state() return 'x' end
      function frame:destroy() end
      local ai = { CURRENT = {} }
      function ai:spawn() return frame end
      function ai:set_utility() end
      local ta = TaskAction(task, workers[i], 'route', nil)
      ta.does, ta.name, ta.args, ta.priority = 'stonehearth:test', 'x', {}, 0.5
      ta:_create_execution_frame(ai)
      acts[i] = { ta = ta, ai = ai, w = workers[i] }
      ta._should_think = true
      ta:_start_stop_thinking()          -- all NW think: the lists hold NW live entries
   end
   assert(acts[1].ta._thinking, 'not thinking (task state?)')
   local clock = os.clock
   collectgarbage("collect"); collectgarbage("stop"); local kb0 = collectgarbage("count")
   for c = 1, 20000 do local a = acts[(c % NW) + 1]; a.ta._should_think = false; a.ta:_start_stop_thinking(); a.ta._should_think = true; a.ta:_start_stop_thinking() end
   local bytes = (collectgarbage("count") - kb0) * 1024 / 20000
   collectgarbage("restart")
   print(string.format("  %s: %.0f bytes of Lua garbage per stop+start cycle", patched and "patched" or "stock-emulation", bytes))
   -- one cycle = one TaskAction stops thinking (3 listener destroys) and starts again (3 subscribes)
   local t0 = clock()
   for c = 1, CYCLES do
      local a = acts[(c % NW) + 1]
      a.ta._should_think = false
      a.ta:_start_stop_thinking()
      a.ta._should_think = true
      a.ta:_start_stop_thinking()
   end
   local dt = clock() - t0
   -- the same loop with only the stop / start bookkeeping of stock's code path minus listeners is not separable here;
   -- report the whole Lua cycle (stock task_action lines + the fix's subscribe / destroy)
   return dt / CYCLES * 1e6
end
for _, patched in ipairs({ false, true }) do
   local us = run_world(patched, 1)
   print(string.format('%s: %.3f us per stop+start cycle (%d workers on the task)', patched and 'patched (Lua lists)' or 'stock (Lua emulation of engine listeners)', us, NW))
end
