-- baked_p1_tasks_test.lua - offline test of three base-game fixes baked into stock task files (RC 3 round 3, package P1;
-- written from the stock files, ACE and our own code only):
--   feeder_unfeed           services\server\tasks\task_feeder.lua :2, :49, :55, :57 - a worker that leaves a task group
--                           loses the task actions its feeders gave it (stock listened for 'worker_remove'; the group
--                           fires 'worker_removed', task_group.lua:124). Switch, default on.
--   remove_worker_disabled  services\server\tasks\task_group.lua :5, :116, :128 - remove_worker also clears the leaver's
--                           disabled mark. Switch, default on.
--   craft_task_group        services\server\town\orchestrators\craft_items_orchestrator.lua :6, :215, :217 - the
--                           orchestrator's destroy destroys the task group its run made (:20-21). No switch.
-- The REAL stock task.lua, task_feeder.lua, task_group.lua and craft_items_orchestrator.lua run (stock and patched, each in
-- its own world, chunks named like the game files) on a fake engine that models radiant's events (async triggers fired
-- in order at the next update, then the game loop: radiant/modules/events.lua _update), entities with an AI component
-- that records its custom actions (add_component makes a missing one, like the engine), and work order components.
--  A. each file: stock's line count, only the listed lines differ, every top-level function head / end at stock's line;
--  B. stock vs patched on the same scripts:
--     random scripts (add / remove workers, work order toggles, tasks created / started / destroyed, updates): patched
--     never has an action stock lacks; every difference is a task action stock left on a worker that left the group
--     (feeder_unfeed: on a non-member, or of a task that ended while the worker was out) or a dispatcher on a member
--     whose work order is off (remove_worker_disabled); the patched state is exact: dispatcher <=> member with the order
--     on, a live started task's action <=> member, disabled marks on members only;
--     feeder_unfeed by hand: a removed worker loses every fed task action; re-added it gets them once; removed and
--     re-added in one frame it keeps them (no remove, no second add); removed then destroyed: no error; the ran line;
--     remove_worker_disabled by hand: the mark goes with the worker; re-added with the order off it has no dispatcher;
--     craft_task_group: destroy destroys the group (the crafter's dispatcher out, the model destroyed); a crafter gone
--     or without an AI component: no error, the group left as stock; destroy twice: once; the helper missing: still;
--  C. switch 0 / "0" / "off" / false: stock's behaviour (the same actions as stock, random scripts too); the helper
--     missing: stock's, no line;
--  D. pins: baked_lines_test finds none on these three files. ACE: the REAL ace_craft_items_orchestrator.lua over the
--     patched file on ACE's REAL class library (destroy kept as __user_destroy): ACE's destroy runs ours, the group goes;
--  E. slot check at the first game loop: a function from a chunk named like a twin file listed in own() is replaced by
--     ours; a mixed file not listed and another mod's function are left; with the switch off the twin is left;
--     craft_task_group in a game with ACE: left (ACE wraps destroy);
--  F. mutations (each must FAIL): typo (the old event name in the fixed branch) | keepdisabled (the mark clear
--     removed) | nogroupdestroy (the group destroy call removed).
-- Usage: luarun.exe <lua dll> baked_p1_tasks_test.lua <stock stonehearth dir> <stock radiant dir> <patched dir (patches\smod)>
--        <baked.lua> <ace dir> [mutation]
local STOCK, RADIANT, PATCHED, BAKED_PATH, ACE, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
assert(STOCK and RADIANT and PATCHED and BAKED_PATH and ACE, 'usage: baked_p1_tasks_test.lua <stock> <radiant> <patched> <baked.lua> <ace> [mutation]')
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local F = {
   feeder = 'services/server/tasks/task_feeder.lua',
   group = 'services/server/tasks/task_group.lua',
   orch = 'services/server/town/orchestrators/craft_items_orchestrator.lua',
}
local S, P = {}, {}
for k, rel in pairs(F) do S[k] = read(STOCK .. '/' .. rel); P[k] = read(PATCHED .. '/stonehearth/' .. rel) end
local TASK_SRC = read(STOCK .. '/services/server/tasks/task.lua')
local BAKED_SRC = read(BAKED_PATH)
local CLASSLIB_SRC = read(RADIANT .. '/lib/unclasslib.lua')
local ACE_CLASSLIB_SRC = read(ACE .. '/radiant/lib/unclasslib.lua')
local ACE_ORCH_SRC = read(ACE .. '/monkey_patches/ace_craft_items_orchestrator.lua')
local P_CLEAN = {}
for k, v in pairs(P) do P_CLEAN[k] = v end
local function mutate(k, from, to)
   local s, e = P[k]:find(from, 1, true)
   assert(s and not P[k]:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   P[k] = P[k]:sub(1, s - 1) .. to .. P[k]:sub(e + 1)
end
if MUTATION == 'typo' then
   mutate('feeder', "'worker_removed', self, stonehearth_expanded_unfeed_removed", "'worker_remove', self, stonehearth_expanded_unfeed_removed")
elseif MUTATION == 'keepdisabled' then
   mutate('group', "then self._disabled_workers[worker:get_id()] = nil stonehearth_expanded_baked.ran", 'then stonehearth_expanded_baked.ran')
elseif MUTATION == 'nogroupdestroy' then
   mutate('orch', 'then self._task_group:destroy() if', 'then if')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end

-- A: the files -------------------------------------------------------------------------------------------------------------
local WANT_CHANGED = { feeder = '2,49,55,57', group = '5,116,128', orch = '6,215,217' }
for k in pairs(F) do
   local sl, pl = lines_of(S[k]), lines_of(P_CLEAN[k])
   expect(#sl == #pl, 'A ' .. k .. ': same line count (' .. #sl .. ' / ' .. #pl .. ')')
   local differ = {}
   for i = 1, math.max(#sl, #pl) do if sl[i] ~= pl[i] then differ[#differ + 1] = i end end
   expect(table.concat(differ, ',') == WANT_CHANGED[k], 'A ' .. k .. ': only lines ' .. WANT_CHANGED[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(sl) do
      if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and pl[i] ~= l then moved = moved + 1 end
   end
   expect(moved == 0, 'A ' .. k .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
   expect(loadstring(P_CLEAN[k], '@x') ~= nil, 'A ' .. k .. ': compiles')
end

-- the world ----------------------------------------------------------------------------------------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local LOGGER = {}
for _, m in ipairs({ 'debug', 'detail', 'spam', 'info', 'warning', 'error', 'write' }) do LOGGER[m] = function() end end
function LOGGER.set_prefix(self) return self end
function LOGGER.set_entity(self) return self end
function LOGGER.is_enabled() return false end
local RADIANT_CLASS_MT = { __call = function(self, ...)
   local obj = setmetatable({}, self)
   obj.__classname = self.__classname
   if obj.__init then obj:__init(...) end
   return obj
end }
local function radiant_class()
   local c = {}
   c.__index = c
   c.__class = c
   return setmetatable(c, RADIANT_CLASS_MT)
end
local function class_library(src, name)
   local env = setmetatable({}, { __index = _G })
   local chunk = assert(loadstring(src, name))
   setfenv(chunk, env)
   chunk()
   return assert(env.class, name .. ' defines no class()')
end

-- opts: patched (bool), config = { [setting] = value }, no_helper, ace (ACE's class library + the stonehearth_ace global),
--       before_loop = function(W) run before the first update
local function new_world(opts)
   opts = opts or {}
   local W = { log = {}, async = {}, gl = {}, listeners = {}, errors = {}, next_id = 1000, models = 0, models_dead = 0, labels = {} }
   local function listen(obj, ev, a, b)
      local fn = (b ~= nil) and function(...) return b(a, ...) end or a
      local L = { obj = obj, ev = ev, fn = fn, alive = true }
      W.listeners[#W.listeners + 1] = L
      return { destroy = function() L.alive = false end }
   end
   local function dispatch(obj, ev, ...)
      local snap = {}
      for _, L in ipairs(W.listeners) do if L.alive and L.obj == obj and L.ev == ev then snap[#snap + 1] = L end end
      for _, L in ipairs(snap) do
         if L.alive then
            local ok, err = pcall(L.fn, ...)
            if not ok then W.errors[#W.errors + 1] = tostring(err) end
         end
      end
   end
   W.radiant = {
      log = { create_logger = function() return LOGGER end, DETAIL = 7,
              write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },
      util = { get_global_config = function(k, d) local v = (opts.config or {})[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = listen,
                 trigger_async = function(obj, ev, ...) W.async[#W.async + 1] = { obj, ev, { ... }, select('#', ...) } end,
                 trigger = function(obj, ev, ...) dispatch(obj, ev, ...) end },
      on_game_loop_once = function(_, fn) local h = { fn = fn, alive = true }; W.gl[#W.gl + 1] = h; return { destroy = function() h.alive = false end } end,
      create_datastore = function()
         W.models = W.models + 1
         local d = { data = {} }
         function d.modify(self, f) assert(not self.dead, 'modify on a destroyed datastore'); f(self.data) end
         function d.destroy(self) assert(not self.dead, 'datastore destroyed twice'); self.dead = true; W.models_dead = W.models_dead + 1 end
         return d
      end,
      class = radiant_class,
      mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end,
   }
   W.stonehearth = { tasks = { get_next_task_id = function() W.next_id = W.next_id + 1; return W.next_id end }, constants = {} }
   W._radiant = { csg = { Point3 = {} } }
   W.class = opts.ace and class_library(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua')
         or class_library(CLASSLIB_SRC, '@radiant/lib/unclasslib.lua')
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                 -- the game's loadstring drops the chunk name
   env.radiant, env.stonehearth, env._radiant, env.class = W.radiant, W.stonehearth, W._radiant, W.class
   if opts.ace then env.stonehearth_ace = {} end
   env._G = env
   setmetatable(env, { __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
                       __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
   W.env = env
   local modules = {}
   local function load(src, name) return setfenv(assert(loadstring(src, '@' .. name)), env)() end
   W.load = load
   rawset(env, 'require', function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if opts.no_helper then error("module 'stonehearth.stonehearth_expanded.baked' not found") end
         W.baked = W.baked or load(BAKED_SRC, 'stonehearth/stonehearth_expanded/baked.lua')
         return W.baked
      end
      local m = modules[p]
      if m == nil then error('require ' .. tostring(p)) end
      return m
   end)
   modules['services.server.tasks.task_action'] = function() return {} end
   modules['services.server.tasks.task_group_action'] = function() return {} end
   modules['services.server.tasks.task'] = load(TASK_SRC, 'stonehearth/' .. 'services/server/tasks/task.lua')
   modules['services.server.town.orchestrators.collect_ingredients_orchestrator'] = {}
   modules['constants'] = {}
   modules['stonehearth.constants'] = {}
   local src = opts.patched and P or S
   W.TaskFeeder = load(src.feeder, 'stonehearth/' .. F.feeder)
   local feeder_init = W.TaskFeeder.__init                                -- (test labels: which task a task action is)
   W.TaskFeeder.__init = function(self, group, task, ...)
      feeder_init(self, group, task, ...)
      W.labels[self._task_action] = 'T' .. task:get_id()
   end
   modules['services.server.tasks.task_feeder'] = W.TaskFeeder
   W.TaskGroup = load(src.group, 'stonehearth/' .. F.group)
   W.Orch = load(src.orch, 'stonehearth/' .. F.orch)
   modules['stonehearth.services.server.town.orchestrators.craft_items_orchestrator'] = W.Orch
   function W.update()
      local q = W.async; W.async = {}
      for _, t in ipairs(q) do dispatch(t[1], t[2], unpack(t[3], 1, t[4])) end
      local g = W.gl; W.gl = {}
      for _, h in ipairs(g) do
         if h.alive then
            local ok, err = pcall(h.fn)
            if not ok then W.errors[#W.errors + 1] = tostring(err) end
         end
      end
   end
   function W.quiet() for _ = 1, 4 do W.update() end end
   function W.has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   -- an entity with an AI component that records custom actions (the action index is keyed by the action table) and a
   -- work order component
   function W.worker(id)
      local e = { id = id, valid = true, comps = {} }
      local function new_ai()
         local ai = { set = {}, raw = {} }
         function ai.add_custom_action(_, a) ai.set[a] = true; ai.raw[a] = (ai.raw[a] or 0) + 1 end
         function ai.remove_custom_action(_, a) ai.set[a] = nil; if (ai.raw[a] or 0) > 0 then ai.raw[a] = ai.raw[a] - 1 end end
         return ai
      end
      local ai = new_ai()
      local wo = { enabled = {} }
      function wo.is_work_order_enabled(_, tag) return wo.enabled[tag] ~= false end
      function wo.add_work_order_ref() end
      function wo.remove_work_order_ref() end
      e.comps['stonehearth:ai'], e.comps['stonehearth:work_order'] = ai, wo
      e.ai, e.wo = ai, wo
      function e.get_id(self) return self.id end
      function e.is_valid(self) return self.valid end
      function e.get_component(self, n) if not self.valid then return nil end return self.comps[n] end
      function e.add_component(self, n)
         assert(self.valid, 'add_component on a destroyed entity')
         if self.comps[n] == nil and n == 'stonehearth:ai' then self.comps[n] = new_ai() end
         return self.comps[n]
      end
      return e
   end
   function W.toggle(w, tag, on)
      w.wo.enabled[tag] = on
      W.radiant.events.trigger_async(w, 'stonehearth:work_order:status_changed', { work_order_name = tag })
   end
   -- what a worker has: 'D' (the group's dispatcher) and 'T<task id>' (task actions); raw = net add counts
   function W.actions(w, group)
      local t = {}
      for a in pairs(w.ai.set) do t[#t + 1] = (group and a == group._task_group_action) and 'D' or (W.labels[a] or '?') end
      table.sort(t)
      return t
   end
   if opts.before_loop then opts.before_loop(W) end
   return W
end

local GROUP_CLASS = { name = 'haul group', does = 'stonehearth:work', priority = 0 }
local SPECS = { { activity = 'stonehearth:perm', args = {}, utility = 1, is_permanent = true },
                { activity = 'stonehearth:job', utility = 0.5 } }
local function set_of(list) local s = {}; for _, x in ipairs(list) do s[x] = true end; return s end

-- B: the random scripts ------------------------------------------------------------------------------------------------------
local function lcg(seed)                       -- Park-Miller: exact in doubles, no low-bit cycles
   local s = seed * 7919 + 1
   return function(n) s = (s * 16807) % 2147483647; return 1 + (s % n) end
end
-- runs one script; returns per worker the actions, membership and order state, the live tasks, the disabled list
local function run_script(W, seed, steps)
   local rnd = lcg(seed)
   local G = W.TaskGroup(GROUP_CLASS, 'haul', SPECS)
   local workers = {}
   for i = 1, 6 do workers[i] = W.worker(100 + i) end
   local tasks = {}
   for _ = 1, steps do
      local r, w = rnd(100), workers[rnd(6)]
      if r <= 20 then G:add_worker(w)
      elseif r <= 36 then G:remove_worker(w)
      elseif r <= 52 then W.toggle(w, 'haul', rnd(2) == 1)
      elseif r <= 60 then local t = G:create_task('stonehearth:job', {}); t:start(); tasks[#tasks + 1] = t
      elseif r <= 65 then if #tasks > 0 then local i = rnd(#tasks); tasks[i]:destroy(); table.remove(tasks, i) end
      else W.update() end
   end
   W.quiet()
   local out = { workers = {}, live = {}, disabled = 0 }
   for _ in pairs(G:get_disabled_workers()) do out.disabled = out.disabled + 1 end
   for t in pairs(G._tasks) do if t:is_started() then out.live['T' .. t:get_id()] = true end end
   for i, w in ipairs(workers) do
      local raw = {}
      for a, n in pairs(w.ai.raw) do raw[(a == G._task_group_action) and 'D' or W.labels[a]] = n end
      out.workers[i] = { acts = W.actions(w, G), member = G:contains_worker(w), on = w.wo.enabled.haul ~= false, raw = raw,
                         disabled_mark = G:get_disabled_workers()[w:get_id()] == true }
   end
   out.members_disabled = 0
   for _, w in ipairs(workers) do if G:contains_worker(w) and G:get_disabled_workers()[w:get_id()] then out.members_disabled = out.members_disabled + 1 end end
   return out
end

local function compare(tag, so, po, want_same)
   local extra_p, other, unfeed_diffs, mark_diffs, exact_bad = 0, 0, 0, 0, 0
   for i = 1, #so.workers do
      local s, p = so.workers[i], po.workers[i]
      local ss, ps = set_of(s.acts), set_of(p.acts)
      for a in pairs(ps) do if not ss[a] then extra_p = extra_p + 1 end end
      for a in pairs(ss) do
         if not ps[a] then
            if a == 'D' and s.member and not s.on then mark_diffs = mark_diffs + 1
            elseif a ~= 'D' and (not s.member or not so.live[a]) then unfeed_diffs = unfeed_diffs + 1
            else other = other + 1 end
         end
      end
      for a, n in pairs(p.raw) do
         if n > (s.raw[a] or 0) then extra_p = extra_p + 1 end
         if want_same and n ~= (s.raw[a] or 0) then other = other + 1 end
      end
      -- the patched state is exact (live tasks): dispatcher <=> member with the order on; task action <=> member
      if not want_same then
         if (ps.D == true) ~= (p.member and p.on) then exact_bad = exact_bad + 1 end
         for t in pairs(po.live) do if (ps[t] == true) ~= p.member then exact_bad = exact_bad + 1 end end
      end
   end
   expect(extra_p == 0, tag .. ': patched never has an action stock lacks (' .. extra_p .. ')')
   if want_same then
      expect(other + unfeed_diffs + mark_diffs == 0, tag .. ': the same actions as stock (' .. (other + unfeed_diffs + mark_diffs) .. ' differ)')
   else
      expect(other == 0, tag .. ': every difference is feeder_unfeed (a task action left on a leaver) or remove_worker_disabled '
             .. '(a dispatcher on a disabled member) (' .. other .. ' other)')
      expect(exact_bad == 0, tag .. ': patched: dispatcher <=> member with the order on, live task action <=> member (' .. exact_bad .. ' off)')
      expect(po.disabled == po.members_disabled, tag .. ': patched: the disabled marks are members only (' .. po.disabled .. ' / ' .. po.members_disabled .. ')')
   end
   return unfeed_diffs, mark_diffs
end

do
   local tot_unfeed, tot_mark, stale_stock = 0, 0, 0
   for seed = 1, 30 do
      local Ws, Wp = new_world({}), new_world({ patched = true })
      local so, po = run_script(Ws, seed, 400), run_script(Wp, seed, 400)
      local a, b = compare('B seed ' .. seed, so, po, false)
      tot_unfeed, tot_mark = tot_unfeed + a, tot_mark + b
      if so.disabled > so.members_disabled then stale_stock = stale_stock + 1 end
      expect(#Ws.errors == 0 and #Wp.errors == 0, 'B seed ' .. seed .. ': no errors (' .. tostring(Ws.errors[1] or Wp.errors[1]) .. ')')
   end
   print(string.format('B: 30 scripts: %d task actions stock left on leavers, %d dispatchers on disabled members, %d scripts with stale marks',
                       tot_unfeed, tot_mark, stale_stock))
   expect(tot_unfeed > 20, 'B: the random scripts hit feeder_unfeed (' .. tot_unfeed .. ' task actions stock left on leavers)')
   expect(tot_mark > 0, 'B: the random scripts hit remove_worker_disabled (' .. tot_mark .. ' disabled members with a dispatcher in stock)')
   expect(stale_stock > 0, 'B: stock kept disabled marks of non-members (' .. stale_stock .. ' scripts)')
end

-- feeder_unfeed by hand ---------------------------------------------------------------------------------------------------------
local function unfeed_case(opts)
   local W = new_world(opts)
   local G = W.TaskGroup(GROUP_CLASS, nil, SPECS)
   local A = W.worker(7)
   G:add_worker(A)
   local t1 = G:create_task('stonehearth:job', {}):start()
   W.quiet()
   local r = { before = table.concat(W.actions(A, G), ' ') }
   G:remove_worker(A); W.quiet()
   r.after_remove = table.concat(W.actions(A, G), ' ')
   G:add_worker(A); W.quiet()
   r.readded = table.concat(W.actions(A, G), ' ')
   r.raw = A.ai.raw[G._tasks[t1]._task_action]
   G:remove_worker(A); G:add_worker(A); W.quiet()                       -- out and in within one frame
   r.same_frame = table.concat(W.actions(A, G), ' ')
   r.raw2 = A.ai.raw[G._tasks[t1]._task_action]
   local B = W.worker(8)
   G:add_worker(B); W.quiet()
   G:remove_worker(B); B.valid = false; W.quiet()                       -- removed, then destroyed before the event
   r.errors = #W.errors
   r.W = W
   return r
end
do
   local s, p = unfeed_case({}), unfeed_case({ patched = true })
   local want = 'D T1002 T1003'                                         -- (ids: the group 1001, the permanent task 1002, t1 1003)
   expect(s.before == want and p.before == want, 'feeder_unfeed: fed while a member (' .. p.before .. ')')
   expect(p.after_remove == '' and s.after_remove == 'T1002 T1003', 'feeder_unfeed: removed: patched has nothing left, stock keeps the task actions ('
          .. p.after_remove .. ' / ' .. s.after_remove .. ')')
   expect(p.readded == want and p.raw == 1 and s.raw == 2, 'feeder_unfeed: re-added: fed once (patched raw ' .. tostring(p.raw) .. ', stock ' .. tostring(s.raw) .. ')')
   expect(p.same_frame == want and p.raw2 == 1, 'feeder_unfeed: out and in within one frame: kept, no remove and no second add (raw ' .. tostring(p.raw2) .. ')')
   expect(p.errors == 0, 'feeder_unfeed: a worker destroyed before the event: no error')
   expect(p.W.has('feeder_unfeed: a worker left a task group: the task actions it was fed go out of its AI (the first time)') ~= nil, 'feeder_unfeed: the ran line')
   expect(p.W.has('baked: feeder_unfeed: on (_start_feeding, stonehearth/services/server/tasks/task_feeder.lua:50-56: in its slot)') ~= nil,
          'feeder_unfeed: the slot line (' .. tostring(p.W.has('feeder_unfeed: ')) .. ')')
   for _, v in ipairs({ 0, '0', 'off', false }) do
      local c = unfeed_case({ patched = true, config = { ['mods.stonehearth.stonehearth_expanded_feeder_unfeed'] = v } })
      expect(c.after_remove == s.after_remove and c.readded == s.readded and c.raw == s.raw, 'C feeder_unfeed switch ' .. tostring(v) .. ': stock\'s behaviour')
      expect(c.W.has('baked: feeder_unfeed: off (mods.stonehearth.stonehearth_expanded_feeder_unfeed = ') ~= nil, 'C feeder_unfeed switch ' .. tostring(v) .. ': the off line')
   end
   local c = unfeed_case({ patched = true, no_helper = true })
   expect(c.after_remove == s.after_remove and c.raw == s.raw and #c.W.log == 0, 'C feeder_unfeed: the helper missing: stock\'s behaviour, no line')
end

-- remove_worker_disabled by hand ------------------------------------------------------------------------------------------------
local function mark_case(opts)
   local W = new_world(opts)
   local G = W.TaskGroup(GROUP_CLASS, 'haul', SPECS)
   local A, B = W.worker(7), W.worker(8)
   G:add_worker(A); G:add_worker(B); W.quiet()
   local r = { on = table.concat(W.actions(A, G), ' ') }
   W.toggle(A, 'haul', false); W.quiet()
   r.off = table.concat(W.actions(A, G), ' ')
   G:remove_worker(A); W.quiet()
   r.marks = 0
   for _ in pairs(G:get_disabled_workers()) do r.marks = r.marks + 1 end
   G:add_worker(A); W.quiet()                                           -- back, the order still off
   r.back_off = table.concat(W.actions(A, G), ' ')
   W.toggle(A, 'haul', true); W.quiet()
   r.back_on = table.concat(W.actions(A, G), ' ')
   r.W = W
   return r
end
do
   local s, p = mark_case({}), mark_case({ patched = true })
   expect(p.on == 'D T1002' and p.off == 'T1002', 'remove_worker_disabled: the dispatcher follows the order (' .. p.on .. ' / ' .. p.off .. ')')
   expect(p.marks == 0 and s.marks == 1, 'remove_worker_disabled: the mark goes with the worker (patched ' .. p.marks .. ', stock ' .. s.marks .. ')')
   expect(p.back_off == 'T1002' and s.back_off == 'D T1002', 'remove_worker_disabled: back with the order off: no dispatcher (patched "'
          .. p.back_off .. '", stock "' .. s.back_off .. '")')
   expect(p.back_on == 'D T1002' and s.back_on == 'D T1002', 'remove_worker_disabled: the order on again: the dispatcher')
   expect(p.W.has('remove_worker_disabled: a worker left a task group with its work order off: its disabled mark goes too (the first time)') ~= nil,
          'remove_worker_disabled: the ran line')
   expect(p.W.has('baked: remove_worker_disabled: on (remove_worker, stonehearth/services/server/tasks/task_group.lua:111-127: in its slot)') ~= nil,
          'remove_worker_disabled: the slot line')
   for _, v in ipairs({ 0, 'off' }) do
      local c = mark_case({ patched = true, config = { ['mods.stonehearth.stonehearth_expanded_remove_worker_disabled'] = v } })
      expect(c.marks == s.marks and c.back_off == s.back_off, 'C remove_worker_disabled switch ' .. tostring(v) .. ': stock\'s behaviour')
   end
end

-- C: the random scripts with both switches off / the helper missing: the same actions as stock ---------------------------------
do
   local cfg = { ['mods.stonehearth.stonehearth_expanded_feeder_unfeed'] = 0, ['mods.stonehearth.stonehearth_expanded_remove_worker_disabled'] = 'off' }
   for seed = 31, 36 do
      local so, po = run_script(new_world({}), seed, 400), run_script(new_world({ patched = true, config = cfg }), seed, 400)
      compare('C seed ' .. seed .. ' (switches off)', so, po, true)
   end
   for seed = 37, 39 do
      local so, po = run_script(new_world({}), seed, 400), run_script(new_world({ patched = true, no_helper = true }), seed, 400)
      compare('C seed ' .. seed .. ' (no helper)', so, po, true)
   end
end

-- craft_task_group ------------------------------------------------------------------------------------------------------------
-- an orchestrator as its run leaves it (:20-21): its own task group with the crafter, a started craft task
local function orch_case(opts, how)
   local W = new_world(opts)
   local Orch = W.Orch
   if opts.ace then                                                     -- ACE's monkey patch, as ACE applies it (radiant.mixin)
      local Ace = W.load(ACE_ORCH_SRC, 'stonehearth_ace/monkey_patches/ace_craft_items_orchestrator.lua')
      W.radiant.mixin(Orch, Ace)
   end
   local crafter = W.worker(9)
   local o = Orch()
   o._crafter = crafter
   o._task_group = W.TaskGroup({ name = 'orchestrated crafting', does = 'stonehearth:crafting', priority = 0 }, nil,
                               { { activity = 'stonehearth:craft_item', utility = 0 } })
   o._task_group:add_worker(crafter)
   o._task = o._task_group:create_task('stonehearth:craft_item', {}):start()
   local group = o._task_group
   W.quiet()
   local r = { before = table.concat(W.actions(crafter, group), ' ') }
   if how == 'gone' then crafter.valid = false
   elseif how == 'noai' then crafter.comps['stonehearth:ai'] = nil end
   local ok, err = pcall(o.destroy, o)
   r.ok, r.err = ok, err
   if how == 'twice' then local ok2, err2 = pcall(o.destroy, o); r.ok, r.err = r.ok and ok2, r.err or err2 end
   W.quiet()
   r.after = table.concat(W.actions(crafter, group), ' ')
   r.group_dead = group._model == nil
   r.field_cleared = rawget(o, '_task_group') == nil
   r.models_dead = W.models_dead
   r.errors = #W.errors
   r.W = W
   return r
end
do
   local s, p = orch_case({}), orch_case({ patched = true })
   expect(p.before == 'D T1002' and s.before == 'D T1002', 'craft_task_group: the crafter has the group\'s dispatcher and the craft task (' .. p.before .. ')')
   expect(p.ok and p.after == '' and p.group_dead and p.field_cleared and p.errors == 0,
          'craft_task_group: destroy destroys the group: the dispatcher out, the model gone (' .. tostring(p.err) .. ', "' .. p.after .. '")')
   expect(s.ok and s.after == 'D' and not s.group_dead, 'craft_task_group: stock leaves the group and its dispatcher ("' .. s.after .. '")')
   expect(p.models_dead == s.models_dead + 1, 'craft_task_group: one more datastore destroyed than stock (the group model) ('
          .. p.models_dead .. ' / ' .. s.models_dead .. ')')
   expect(p.W.has("craft_task_group: a crafter's orchestrator ended: its task group is destroyed (the first time)") ~= nil, 'craft_task_group: the ran line')
   expect(p.W.has('baked: craft_task_group: on (no switch; destroy, stonehearth/services/server/town/orchestrators/craft_items_orchestrator.lua:183-216: in its slot)') ~= nil,
          'craft_task_group: the slot line (' .. tostring(p.W.has('craft_task_group')) .. ')')
   local g = orch_case({ patched = true }, 'gone')
   expect(g.ok and g.errors == 0 and not g.group_dead and g.field_cleared, 'craft_task_group: a crafter already gone: no error, the group left as stock (' .. tostring(g.err) .. ')')
   local n = orch_case({ patched = true }, 'noai')
   expect(n.ok and n.errors == 0 and not n.group_dead, 'craft_task_group: a crafter without an AI component: no error, the group left ('
          .. tostring(n.err or n.W.errors[1]) .. ')')
   local t = orch_case({ patched = true }, 'twice')
   expect(t.ok and t.group_dead and t.errors == 0, 'craft_task_group: destroy twice: the group destroyed once, no error (' .. tostring(t.err) .. ')')
   local x = orch_case({ patched = true, no_helper = true })
   expect(x.ok and x.group_dead and #x.W.log == 0, 'craft_task_group: no switch: the helper missing still destroys the group')
   -- D: ACE's real monkey patch over the patched file, on ACE's real class library
   local a = orch_case({ patched = true, ace = true })
   expect(a.ok and a.after == '' and a.group_dead and a.errors == 0, 'D craft_task_group ACE: ACE\'s destroy runs ours: the group goes ('
          .. tostring(a.err or a.W.errors[1]) .. ')')
   expect(a.W.has('baked: craft_task_group: NOT in its slot: __user_destroy is held by stonehearth_ace/monkey_patches/ace_craft_items_orchestrator.lua:8-17') ~= nil,
          'D craft_task_group ACE: the slot line names ACE\'s destroy (' .. tostring(a.W.has('craft_task_group')) .. ')')
   local as = orch_case({ ace = true })
   expect(as.ok and as.after == 'D' and not as.group_dead, 'D craft_task_group ACE: stock with ACE leaves the group')
end

-- E: the slot check -------------------------------------------------------------------------------------------------------------
local TWIN_DIR = 'mods/aoc/patches/'                                   -- (where baked.lua looks for a twin file)
local function wrap_from(W, file, inner)
   return setfenv(assert(loadstring('local inner = ...; return function(self, ...) return inner(self, ...) end', '@' .. file)), W.env)(inner)
end
local function slot_case(opts, cls_of, field, file)
   local holder
   opts.before_loop = function(W)
      local cls = cls_of(W)
      local f = field
      if f == 'destroy' and rawget(cls, '__user_destroy') then f = '__user_destroy' end
      holder = wrap_from(W, file, rawget(cls, f))
      cls[f] = holder
      W.slot = function() return rawget(cls, f) end
   end
   local W = new_world(opts)
   W.update()
   return W, holder
end
do
   local cases = {
      { 'feeder_unfeed', function(W) return W.TaskFeeder end, '_start_feeding', 'v180_wins.lua' },
      { 'remove_worker_disabled', function(W) return W.TaskGroup end, 'remove_worker', 'v310_wins.lua' },
      { 'craft_task_group', function(W) return W.Orch end, 'destroy', 'v330_wins.lua' },
   }
   for _, c in ipairs(cases) do
      local W, twin = slot_case({ patched = true }, c[2], c[3], TWIN_DIR .. c[4])
      expect(W.slot() ~= twin and W.has('baked: ' .. c[1] .. ': on (') and W.has('took it back from') and W.has('twin ' .. c[4] .. '; one fix per bug, ours)') ~= nil,
             'E ' .. c[1] .. ': the twin file ' .. c[4] .. ' in the slot: ours back, said (' .. tostring(W.has(c[1])) .. ')')
      W, twin = slot_case({ patched = true }, c[2], c[3], TWIN_DIR .. 'some_mixed_file.lua')
      expect(W.slot() == twin and W.has('baked: ' .. c[1] .. ': NOT in its slot') ~= nil, 'E ' .. c[1] .. ': a file not listed (mixed): left, said')
      W, twin = slot_case({ patched = true }, c[2], c[3], 'mods/othermod/wrap.lua')
      expect(W.slot() == twin and W.has('is held by mods/othermod/wrap.lua') ~= nil, 'E ' .. c[1] .. ': another mod\'s function: left, said')
   end
   local W, twin = slot_case({ patched = true, config = { ['mods.stonehearth.stonehearth_expanded_feeder_unfeed'] = 'off' } },
                             function(W) return W.TaskFeeder end, '_start_feeding', TWIN_DIR .. 'v180_wins.lua')
   expect(W.slot() == twin and W.has('baked: feeder_unfeed: off (') and W.has(': left as it is, ') ~= nil, 'E feeder_unfeed: switch off: the twin left, said')
   W, twin = slot_case({ patched = true, ace = true }, function(W) return W.Orch end, 'destroy', TWIN_DIR .. 'v330_wins.lua')
   expect(W.slot() == twin and W.has('in a game with ACE') ~= nil, 'E craft_task_group: a game with ACE: the twin left (ACE wraps destroy), said')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
