-- baked_p1_actions_test.lua - offline test of eight base-game fixes baked into stock AI action, job and service files
-- (RC 3 round 3, package P1; written from the stock files, ACE and our own code only):
--   loop_reject               ai\actions\loop_action.lua :9, :45, :74 - a loop step that rejects called the missing
--                             self:_loop_reject (an AI error); it now rejects through the loop's own ai and stops the
--                             loop's break timer. Switch, default on.
--   expendable_wait_resignal  ai\actions\wait_for_expendable_resource_{above,below}{,_percentage}.lua (:9/:10, :66/:65,
--                             :69/:68) - _clear_signal resets _signaled, so a wait signals again on the next crossing.
--                             Switch, default on.
--   proxy_pool_mode           ai\actions\create_entity_action.lua :26, :28, :35, :38, :69, :98, :113 - cached proxies
--                             are pooled by uri AND by the regions they were made with. Switch, default on.
--   patrol_route_player       ai\actions\get_patrol_route_action.lua :91-93, :112 - a patrol route event of another
--                             player starts no route search. No switch.
--   formation_no_location     ai\actions\walk_in_formation_action.lua :14, :25, :29, :34, :42 - a leader or member
--                             with no location: not ready (no error). No switch.
--   stance_retry_destroyed    components\job\job_component.lua :515, :519, :528 - the stance retry timer stops for a
--                             destroyed entity. No switch.
--   job_level_no_controller   services\server\job\job_info_controller.lua :353, :368, :379 - a member with no job
--                             controller counts at level 0 (no error). No switch.
--   reconsider_stockpile      services\server\ai\ai_service.lua :26, :532, :547 - the stockpile test reads
--                             'stonehearth:stockpile' (stock misspelt it), as the comment at :521-524 says. No switch.
-- Each REAL file (stock and patched, each in its own world, chunks named like the game files) runs on a fake engine.
--  A. each file: stock's line count, only the listed lines differ, every top-level function at stock's line;
--  B. stock vs patched on the same inputs (scripted and random): the intended change, and nothing else;
--  C. switch 0 / "off": stock's behaviour; the helper missing: stock's (switch items), still fixed (no-switch items);
--  D. ACE: the REAL ace_get_patrol_route_action.lua (its party_changed listener calls _check_for_patrol_route with no
--     event), ace_job_info_controller.lua (wraps _evaluate_highest_level) and ace_ai_service.lua (replaces
--     reconsider_entity) over the patched files on ACE's class library; ACE's job component only calls
--     reset_to_default_combat_stance; pins on these files: baked_lines_test;
--  E. slot check at the first game loop: a function from a chunk named like a twin file listed in own() is replaced by
--     ours; a file not listed and another mod's function are left;
--  F. mutations (each must FAIL): loopreject (stock's call back) | noreset (_signaled not reset, all four files) |
--     nomode (the pool key without the regions) | nogate (no player test) | noguard (no member location guard) |
--     noretrystop (no entity test) | nolevel0 (get_job_level on nil) | stoneheath (stock's misspelt name back).
-- Usage: luarun.exe <lua dll> baked_p1_actions_test.lua <stock stonehearth dir> <stock radiant dir> <patched dir (patches\smod)>
--        <baked.lua> <ace dir> [mutation]
local STOCK, RADIANT, PATCHED, BAKED_PATH, ACE, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
assert(STOCK and RADIANT and PATCHED and BAKED_PATH and ACE, 'usage: baked_p1_actions_test.lua <stock> <radiant> <patched> <baked.lua> <ace> [mutation]')
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local F = {
   loop = 'ai/actions/loop_action.lua',
   above = 'ai/actions/wait_for_expendable_resource_above.lua',
   below = 'ai/actions/wait_for_expendable_resource_below.lua',
   above_pct = 'ai/actions/wait_for_expendable_resource_above_percentage.lua',
   below_pct = 'ai/actions/wait_for_expendable_resource_below_percentage.lua',
   create = 'ai/actions/create_entity_action.lua',
   patrol = 'ai/actions/get_patrol_route_action.lua',
   formation = 'ai/actions/walk_in_formation_action.lua',
   job = 'components/job/job_component.lua',
   jobinfo = 'services/server/job/job_info_controller.lua',
   ais = 'services/server/ai/ai_service.lua',
}
local WANT_CHANGED = {
   loop = '9,45,74', above = '9,66,69', below = '9,66,69', above_pct = '10,66,69', below_pct = '10,65,68',
   create = '26,28,35,38,69,98,113', patrol = '91,92,93,112', formation = '14,25,29,34,42', job = '515,519,528',
   jobinfo = '353,368,379', ais = '26,129,131,133,164,532,547',               -- (ais 129-164: the reconsider_skip bake)
}
local S, P = {}, {}
for k, rel in pairs(F) do S[k] = read(STOCK .. '/' .. rel); P[k] = read(PATCHED .. '/stonehearth/' .. rel) end
local BAKED_SRC = read(BAKED_PATH)
local CLASSLIB_SRC = read(RADIANT .. '/lib/unclasslib.lua')
local ACE_CLASSLIB_SRC = read(ACE .. '/radiant/lib/unclasslib.lua')
local ACE_PATROL_SRC = read(ACE .. '/monkey_patches/ace_get_patrol_route_action.lua')
local ACE_JOBINFO_SRC = read(ACE .. '/monkey_patches/ace_job_info_controller.lua')
local ACE_AIS_SRC = read(ACE .. '/monkey_patches/ace_ai_service.lua')
local ACE_JOB_SRC = read(ACE .. '/monkey_patches/ace_job_component.lua')
local P_CLEAN = {}
for k, v in pairs(P) do P_CLEAN[k] = v end
local function mutate(k, from, to)
   local s, e = P[k]:find(from, 1, true)
   assert(s and not P[k]:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   P[k] = P[k]:sub(1, s - 1) .. to .. P[k]:sub(e + 1)
end
if MUTATION == 'loopreject' then
   mutate('loop', 'self:_destroy_think_timer() self._ai:reject(...) else', 'self:_loop_reject(...) else')
elseif MUTATION == 'noreset' then
   for _, k in ipairs({ 'above', 'below', 'above_pct', 'below_pct' }) do
      mutate(k, 'then self._signaled = false stonehearth_expanded_baked.ran', 'then stonehearth_expanded_baked.ran')
   end
elseif MUTATION == 'nomode' then
   mutate('create', "return '|' .. (options.destination_region and 'd' or '-') .. (options.adjacent_region and 'a' or '-') end", "return '' end")
elseif MUTATION == 'nogate' then
   mutate('patrol', "if type(e) == 'table' and e.player_id ~= nil and e.player_id ~= work_player_id then", 'if false then')
elseif MUTATION == 'noguard' then
   mutate('formation', 'if not member_location then if stonehearth_expanded_baked_ok', 'if false then if stonehearth_expanded_baked_ok')
elseif MUTATION == 'noretrystop' then
   mutate('job', 'if not (self._entity and self._entity:is_valid()) then', 'if false then')
elseif MUTATION == 'nolevel0' then
   mutate('jobinfo', 'local level = controller and controller:get_job_level() or 0', 'local level = controller:get_job_level()')
elseif MUTATION == 'stoneheath' then
   mutate('ais', "get_component('stonehearth:stockpile')   -- [stonehearth_expanded]", "get_component('stoneheath:stockpile')   -- [stonehearth_expanded]")
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end

-- A: the files -------------------------------------------------------------------------------------------------------------
for k in pairs(F) do
   local sl, pl = lines_of(S[k]), lines_of(P_CLEAN[k])
   expect(#sl == #pl, 'A ' .. k .. ': same line count (' .. #sl .. ' / ' .. #pl .. ')')
   local differ = {}
   for i = 1, math.max(#sl, #pl) do if sl[i] ~= pl[i] then differ[#differ + 1] = i end end
   expect(table.concat(differ, ',') == WANT_CHANGED[k], 'A ' .. k .. ': only lines ' .. WANT_CHANGED[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(sl) do
      local head = l:match('^function ([%w_:%.]+)') or l:match('^local function ([%w_]+)')
      if head and not ((pl[i] or ''):match('^function ([%w_:%.]+)') == head or (pl[i] or ''):match('^local function ([%w_]+)') == head) then moved = moved + 1 end
      if l:match('^end') and pl[i] ~= l then moved = moved + 1 end
   end
   expect(moved == 0, 'A ' .. k .. ': every top-level function head and end at stock\'s line (' .. moved .. ' moved)')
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
local PT = {}
PT.__index = PT
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, PT) end
PT.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PT.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end            -- (nil + p errors, as the engine's)
function PT.distance_to(a, b)
   assert(type(b) == 'table' and b.x, 'distance_to: bad argument (Point3 expected)')
   return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
end
function PT.length(a) return math.sqrt(a.x ^ 2 + a.y ^ 2 + a.z ^ 2) end

-- opts: patched, config = { [setting] = value }, no_helper, ace (ACE's class library + the stonehearth_ace global)
local function new_world(opts)
   opts = opts or {}
   local W = { log = {}, async = {}, gl = {}, listeners = {}, errors = {}, timers = {}, next_id = 0, files = {} }
   local function listen(obj, ev, a, b)
      local fn = (b ~= nil) and function(...) return b(a, ...) end or a
      local L = { obj = obj, ev = ev, fn = fn, alive = true }
      W.listeners[#W.listeners + 1] = L
      return { destroy = function() L.alive = false end }
   end
   local function dispatch(obj, ev, ...)
      local snap = {}
      for _, L in ipairs(W.listeners) do if L.alive and L.obj == obj and L.ev == ev then snap[#snap + 1] = L end end
      for _, L in ipairs(snap) do if L.alive then L.fn(...) end end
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
      set_realtime_timer = function(_, _, fn) local t = { fn = fn, alive = true }; W.timers[#W.timers + 1] = t; return { destroy = function() t.alive = false end } end,
      class = radiant_class,
      mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end,
      empty = function(t) return next(t) == nil end,
      entities = {},
      _root_entity = { root = true }, _root_entity_id = 1,
   }
   W.stonehearth = {}
   -- a file that returns a compound action (walk_in_formation_action.lua:111-117): its class is what the test needs
   W.stonehearth.ai = { PREV = {}, ARGS = {}, create_compound_action = function(_, cls)
      W.compound_of = cls
      local chain = { compound_chain = true }
      function chain.execute() return chain end
      return chain
   end }
   W._radiant = { csg = { Point3 = { zero = {} } }, sim = { Path = {}, FilterResultCache = {},
                           alloc_region3 = function() return { modify = function(r, fn) fn({ add_point = function() end }) end } end }, om = { Entity = {} },
                  ai = { CompoundAction = {}, LuaAIContext = function(t) return t end }, math = { get_default_rng = function() return {} end } }
   W.class = opts.ace and class_library(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua')
         or class_library(CLASSLIB_SRC, '@radiant/lib/unclasslib.lua')
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                 -- the game's loadstring drops the chunk name
   env.radiant, env.stonehearth, env._radiant, env.class = W.radiant, W.stonehearth, W._radiant, W.class
   env._radiant_ai_ALL_PLACEHOLDERS, env._radiant_ai_NIL_DEFAULT, env._radiant_ai_replace_placeholders = {}, {}, function() end
   if opts.ace then env.stonehearth_ace = {} end
   env._G = env
   W.modules = {
      ['constants'] = { patrolling = { MAX_PATROL_SPEED = 2 } },
      ['stonehearth.constants'] = { ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } },
      ['ai.actions.patrol_helpers'] = { get_next_path_point = function(leader) return leader.next_point end },
      ['services.server.ai.compound_action_factory'] = {}, ['services.server.tasks.task_group_spec'] = {},
      ['services.server.ai.ai_injector'] = {},
   }
   env.require = function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if opts.no_helper then error("module 'stonehearth.stonehearth_expanded.baked' not found") end
         W.baked = W.baked or W.load(BAKED_SRC, 'stonehearth/stonehearth_expanded/baked.lua')
         return W.baked
      end
      local m = W.modules[p]
      if m == nil then error("module '" .. tostring(p) .. "' not found") end
      return m
   end
   setmetatable(env, { __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
                       __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
   W.env = env
   function W.load(src, name) return setfenv(assert(loadstring(src, '@' .. name)), env)() end
   function W.file(k)
      if not W.files[k] then
         local r = W.load((opts.patched and P or S)[k], 'stonehearth/' .. F[k])
         W.files[k] = (type(r) == 'table' and r.compound_chain) and W.compound_of or r
      end
      return W.files[k]
   end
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
   function W.run_timers()                                               -- fires every live timer once
      local t = W.timers; W.timers = {}
      local fired = 0
      for _, x in ipairs(t) do if x.alive then fired = fired + 1; x.alive = false; x.fn() end end
      return fired
   end
   function W.live_timers() local n = 0; for _, x in ipairs(W.timers) do if x.alive then n = n + 1 end end return n end
   function W.has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   return W
end
local function lcg(seed)                       -- Park-Miller: exact in doubles, no low-bit cycles
   local s = seed * 7919 + 1
   return function(n) s = (s * 16807) % 2147483647; return 1 + (s % n) end
end
local function off_cfg(name, v) return { ['mods.stonehearth.stonehearth_expanded_' .. name] = (v == nil) and 0 or v } end

-- loop_reject ----------------------------------------------------------------------------------------------------------------
-- plan: per loop step 'out' (sets an output), 'last' (sets an output and the break condition), 'reject'
local function loop_case(opts, plan, then_again)
   local W = new_world(opts)
   local state = { brk = false }
   local ai = { rejects = {}, outputs = 0, CURRENT = {} }
   function ai.reject(_, why) ai.rejects[#ai.rejects + 1] = why end
   function ai.set_think_output() ai.outputs = ai.outputs + 1 end
   function ai.get_log() return LOGGER end
   local nodes = 0
   W.stonehearth.ai = {
      get_next_object_id = function() W.next_id = W.next_id + 1; return W.next_id end,
      add_ai_graph_node = function() end,
      get_previous_compound_action = function() return nil end,
      replace_placeholders = function(_, a) return a end,
      create_compound_action_node = function()
         nodes = nodes + 1
         local k = nodes
         return { start_thinking = function(_, action_ai)
                     local step = state.plan[k] or 'out'
                     if step == 'reject' then action_ai:reject('step ' .. k .. ' cannot run')
                     else
                        if step == 'last' then state.brk = true end
                        action_ai:set_think_output({ step = k })
                     end
                  end,
                  stop_thinking = function() end, destroy = function() end }
      end,
   }
   local Loop = W.file('loop')
   local entity = { id = 5 }
   local loop = Loop(entity, 'route', {})
   local looper = { get_args = function() return { name = 'test loop', break_timeout = 1000, break_condition = function() return state.brk end } end,
                    get_activity_sequence = function() return {} end }
   state.plan = plan
   local ok, err = pcall(loop.start_thinking, loop, ai, entity, { looper = looper })
   local r = { ok = ok, err = err and tostring(err), rejects = #ai.rejects, outputs = ai.outputs, timers = W.live_timers(), W = W }
   W.update()
   if then_again then                                                    -- the AI's stop_thinking, then a fresh think
      local ok2, err2 = pcall(loop.stop_thinking, loop, ai, entity, {})
      nodes = 0; state.brk = false; state.plan = then_again
      local ok3, err3 = pcall(loop.start_thinking, loop, ai, entity, { looper = looper })
      r.again_ok, r.again_err = ok2 and ok3, tostring(err2 or err3)
      r.again_outputs, r.again_rejects = ai.outputs, #ai.rejects
   end
   return r
end
do
   for _, plan in ipairs({ { 'reject' }, { 'out', 'reject' }, { 'out', 'out', 'out', 'reject' } }) do
      local tag = 'loop_reject ' .. table.concat(plan, '/')
      local s, p = loop_case({}, plan), loop_case({ patched = true }, plan)
      expect(not s.ok and s.err:find("attempt to call method '_loop_reject'", 1, true), tag .. ': stock: the missing method errors (' .. tostring(s.err) .. ')')
      expect(p.ok and p.rejects == 1 and p.outputs == 0, tag .. ': patched: one reject through the loop\'s ai, no output (' .. tostring(p.err) .. ')')
      expect(p.timers == 0, tag .. ': patched: no break timer left (' .. p.timers .. ' live; stock ' .. s.timers .. ')')
      expect(p.W.has('loop_reject: a step in a loop rejected: the loop rejects through its own ai (the first time)') ~= nil, tag .. ': the ran line')
      local c = loop_case({ patched = true, config = off_cfg('loop_reject') }, plan)
      expect(not c.ok and c.err == s.err, tag .. ': C switch off: stock\'s error (' .. tostring(c.err) .. ')')
      local h = loop_case({ patched = true, no_helper = true }, plan)
      expect(not h.ok and h.err == s.err, tag .. ': C the helper missing: stock\'s error')
   end
   -- a loop that ends normally: the same calls as stock; after a reject the loop thinks again normally
   local s, p = loop_case({}, { 'out', 'out', 'last' }), loop_case({ patched = true }, { 'out', 'out', 'last' })
   expect(s.ok and p.ok and s.outputs == 1 and p.outputs == 1 and s.timers == p.timers and p.rejects == 0, 'loop_reject: a normal loop: the same as stock')
   local a = loop_case({ patched = true }, { 'out', 'reject' }, { 'out', 'last' })
   expect(a.again_ok and a.again_outputs == 1 and a.again_rejects == 1, 'loop_reject: after a reject: stop_thinking and a new think work (' .. tostring(a.again_err) .. ')')
   expect(p.W.has('baked: loop_reject: on (__init, stonehearth/ai/actions/loop_action.lua:10-73: in its slot)') ~= nil, 'loop_reject: the slot line ('
          .. tostring(p.W.has('loop_reject')) .. ')')
end

-- expendable_wait_resignal ----------------------------------------------------------------------------------------------------
local WAITS = {
   above = function(v) return v >= 50 end, below = function(v) return v < 50 end,
   above_pct = function(v) return v / 100 >= 0.5 end, below_pct = function(v) return v / 100 < 0.5 end,
}
local CLASS_OF = { above = 'WaitForExpendableResourceAbove', below = 'WaitForExpendableResourceBelow',
                   above_pct = 'WaitForExpendableResourceAbovePercentage', below_pct = 'WaitForExpendableResourceBelowPercentage' }
local SPAN = { above = '62-68', below = '62-68', above_pct = '62-68', below_pct = '61-67' }
local function wait_case(opts, k, seq)
   local W = new_world(opts)
   local Wait = W.file(k)
   local ent = { value = seq[1] }
   local res = { get_value = function() return ent.value end, get_max_value = function() return 100 end }
   function ent.get_component(_, n) if n == 'stonehearth:expendable_resources' then return res end end
   W.radiant.entities.get_resource_percentage = function(e) return e.value / 100 end
   local ai = { output = false, sets = 0, clears = 0, bad_clears = 0, trace = {} }
   function ai.set_utility() end
   function ai.set_think_output() ai.output = true; ai.sets = ai.sets + 1; ai.trace[#ai.trace + 1] = 's' end
   function ai.clear_think_output() if not ai.output then ai.bad_clears = ai.bad_clears + 1 end ai.output = false; ai.clears = ai.clears + 1; ai.trace[#ai.trace + 1] = 'c' end
   local a = Wait()
   a:start_thinking(ai, ent, { resource_name = 'sleepiness', value = 50, percentage = 0.5 })
   local exact = ai.output == WAITS[k](ent.value)
   for i = 2, #seq do
      ent.value = seq[i]
      W.radiant.events.trigger(ent, 'stonehearth:expendable_resource_changed:sleepiness')
      ai.trace[#ai.trace + 1] = '|'
      if ai.output ~= WAITS[k](ent.value) then exact = false end
   end
   W.update()
   return { sets = ai.sets, clears = ai.clears, bad = ai.bad_clears, exact = exact, trace = table.concat(ai.trace), W = W }
end
do
   for k, on_side in pairs(WAITS) do
      local up, down = on_side(80) and 80 or 20, on_side(80) and 20 or 80
      local seq = { down, up, down, up }                                   -- threshold up, down, up while thinking
      local s, p = wait_case({}, k, seq), wait_case({ patched = true }, k, seq)
      expect(p.sets == 2 and p.clears == 1 and p.exact and p.bad == 0, 'expendable_wait_resignal ' .. k .. ': up, down, up: patched signals twice ('
             .. p.sets .. ' sets, ' .. p.clears .. ' clears)')
      expect(s.sets == 1 and not s.exact, 'expendable_wait_resignal ' .. k .. ': stock signals once (' .. s.sets .. ')')
      expect(p.W.has('expendable_wait_resignal: a wait cleared its think output: it can signal again (the first time)') ~= nil, 'expendable_wait_resignal ' .. k .. ': the ran line')
      expect(p.W.has('baked: expendable_wait_resignal: on (_clear_signal, stonehearth/' .. F[k] .. ':' .. SPAN[k] .. ': in its slot)') ~= nil,
             'expendable_wait_resignal ' .. k .. ': the slot line (' .. tostring(p.W.has('expendable_wait_resignal: on')) .. ')')
      -- random value walks: patched is exact at every step and never clears an output it does not have; stock is not exact
      local rnd, stock_off, p_bad, p_inexact, s_bad = lcg(17), 0, 0, 0, 0
      for _ = 1, 60 do
         local q = {}
         for i = 1, 30 do q[i] = rnd(101) - 1 end
         local ss, pp = wait_case({}, k, q), wait_case({ patched = true }, k, q)
         if not ss.exact then stock_off = stock_off + 1 end
         if not pp.exact then p_inexact = p_inexact + 1 end
         p_bad, s_bad = p_bad + pp.bad, s_bad + ss.bad
         local c = wait_case({ patched = true, config = off_cfg('expendable_wait_resignal', 'off') }, k, q)
         if c.trace ~= ss.trace then p_inexact = p_inexact + 1000 end
      end
      expect(p_inexact == 0 and p_bad == 0, 'expendable_wait_resignal ' .. k .. ': random walks: patched exact, no stray clears; switch off = stock\'s calls ('
             .. p_inexact .. ', ' .. p_bad .. ')')
      expect(stock_off > 30 and s_bad > 0, 'expendable_wait_resignal ' .. k .. ': random walks: stock misses signals (' .. stock_off .. ' of 60 walks, '
             .. s_bad .. ' clears without an output)')
      local h = wait_case({ patched = true, no_helper = true }, k, seq)
      expect(h.trace == s.trace, 'expendable_wait_resignal ' .. k .. ': C the helper missing: stock\'s calls')
   end
end

-- proxy_pool_mode --------------------------------------------------------------------------------------------------------------
local REGION = { region = true }
local function pool_world(opts)
   local W = new_world(opts)
   local made = 0
   W.radiant.entities.create_entity = function(uri, options)
      made = made + 1
      W.made = made
      local e = { id = 100 + made, uri = uri, valid = true, dest = options.destination_region, adj = options.adjacent_region }
      function e.get_uri(self) return self.uri end
      function e.get_id(self) return self.id end
      function e.is_valid(self) return self.valid end
      return e
   end
   W.radiant.entities.destroy_entity = function(e) e.valid = false end
   W.radiant.entities.turn_to = function() end
   W.radiant.entities.add_child = function() end
   W.radiant.entities.propagate_adjacent = function() end
   W.made = 0
   return W
end
local function pool_think(W, mode)
   local Create = W.file('create')
   local a = Create()
   local options = { debug_text = 'run' }
   if mode ~= 'uncached' then options.cached = true end
   if mode == 'exact' then options.destination_region = REGION; options.adjacent_region = REGION end
   local ai = {}
   function ai.set_think_output(_, o) ai.out = o end
   function ai.get_log() return LOGGER end
   a:start_thinking(ai, { id = 1 }, { uri = 'stonehearth:object:transient', options = options, location = {}, rotation = 0 })
   local e = ai.out.entity
   return a, e, (e.dest == options.destination_region and e.adj == options.adjacent_region)
end
-- a random script: up to four runs thinking at once; each ends unused (stop_thinking) or used (start, stop_thinking, stop)
local function pool_script(opts, seed)
   local W, rnd = pool_world(opts), lcg(seed)
   local active, handed, wrong = {}, {}, 0
   local modes = { 'adjacent', 'exact', 'uncached' }
   for _ = 1, 200 do
      if #active < 4 and (rnd(2) == 1 or #active == 0) then
         local a, e, right = pool_think(W, modes[rnd(3)])
         active[#active + 1] = a
         handed[#handed + 1] = e.id
         if not right then wrong = wrong + 1 end
      else
         local i = rnd(#active)
         local a = table.remove(active, i)
         if rnd(2) == 1 then a:stop_thinking() else a:start(); a:stop_thinking(); a:stop() end
      end
   end
   return { wrong = wrong, handed = table.concat(handed, ','), made = W.made, W = W }
end
do
   -- an adjacent run, then an exact run on the same uri: distinct proxies (stock hands the adjacent one out again)
   for _, opts in ipairs({ {}, { patched = true } }) do
      local W = pool_world(opts)
      local a1, e1, r1 = pool_think(W, 'adjacent')
      a1:stop_thinking()
      local a2, e2, r2 = pool_think(W, 'exact')
      if opts.patched then
         expect(r1 and r2 and e1 ~= e2, 'proxy_pool_mode: adjacent then exact: two proxies, each with its own regions')
         a2:stop_thinking()
         local _, e3, r3 = pool_think(W, 'adjacent')
         local _, e4, r4 = pool_think(W, 'exact')
         expect(e3 == e1 and e4 == e2 and r3 and r4, 'proxy_pool_mode: each pool hands its own proxy back out')
         W.update()
         expect(W.has('baked: proxy_pool_mode: on (start_thinking, stonehearth/ai/actions/create_entity_action.lua:29-68: in its slot)') ~= nil
                and W.has('baked: proxy_pool_mode: on (_destroy_proxy_entity, stonehearth/ai/actions/create_entity_action.lua:95-112: in its slot)') ~= nil,
                'proxy_pool_mode: the slot line (' .. tostring(W.has('proxy_pool_mode')) .. ')')
      else
         expect(e1 == e2 and not r2, 'proxy_pool_mode: stock hands the adjacent proxy to the exact run (no regions on it)')
      end
   end
   local tw, ts, made_p, made_s = 0, 0, 0, 0
   for seed = 1, 20 do
      local s, p = pool_script({}, seed), pool_script({ patched = true }, seed)
      tw, ts, made_p, made_s = tw + p.wrong, ts + s.wrong, made_p + p.made, made_s + s.made
      local c = pool_script({ patched = true, config = off_cfg('proxy_pool_mode', 'off') }, seed)
      expect(c.handed == s.handed and c.wrong == s.wrong, 'proxy_pool_mode seed ' .. seed .. ': C switch off: stock\'s proxies')
      local h = pool_script({ patched = true, no_helper = true }, seed)
      expect(h.handed == s.handed, 'proxy_pool_mode seed ' .. seed .. ': C the helper missing: stock\'s proxies')
   end
   print(string.format('proxy_pool_mode: 20 scripts: patched %d wrong-region proxies (%d made), stock %d (%d made)', tw, made_p, ts, made_s))
   expect(tw == 0 and ts > 20, 'proxy_pool_mode: random scripts: patched never hands out a proxy with other regions; stock does (' .. ts .. ')')
   expect(made_p <= made_s * 1.2, 'proxy_pool_mode: random scripts: the split pools make few extra proxies (' .. made_p .. ' / ' .. made_s .. ')')
end

-- patrol_route_player -----------------------------------------------------------------------------------------------------------
local function patrol_world(opts)
   local W = new_world(opts)
   W.searches = {}
   W.stonehearth.town_patrol = { get_patrollable_objects = function(_, e, player) W.searches[#W.searches + 1] = player; return {} end }
   W.radiant.entities.get_work_player_id = function(e) return e.player end
   local G = W.file('patrol')
   if opts.ace then
      W.modules['stonehearth.ai.actions.get_patrol_route_action'] = G
      W.radiant.mixin(G, W.load(ACE_PATROL_SRC, 'stonehearth_ace/monkey_patches/ace_get_patrol_route_action.lua'))
   end
   return W, G
end
-- events: 'own' / 'other' (a route event of that player), 'none' (a route event without a player id), 'party' (ACE's)
local function patrol_case(opts, events)
   local W, G = patrol_world(opts)
   local entity = { player = 'player_1' }
   local g = G()
   local ok, err = pcall(g.start_thinking, g, { CURRENT = { location = {} } }, entity, {})
   W.update()                                                           -- the delayed first search
   local per = {}
   for _, ev in ipairs(events) do
      local before = #W.searches
      if ev == 'party' then W.radiant.events.trigger_async(entity, 'stonehearth:party:party_changed')
      else W.radiant.events.trigger_async(W.stonehearth.town_patrol, 'stonehearth:patrol_route_available',
                                          { player_id = (ev == 'own' and 'player_1') or (ev == 'other' and 'player_2') or nil }) end
      W.update()
      per[#per + 1] = #W.searches - before
   end
   return { ok = ok and #W.errors == 0, err = tostring(err or W.errors[1]), per = table.concat(per, ','), total = #W.searches, W = W }
end
do
   local evs = { 'other', 'own', 'none', 'other', 'other', 'own' }
   local s, p = patrol_case({}, evs), patrol_case({ patched = true }, evs)
   expect(s.ok and p.ok, 'patrol_route_player: no errors (' .. p.err .. ')')
   expect(p.per == '0,1,1,0,0,1' and s.per == '1,1,1,1,1,1', 'patrol_route_player: another player\'s route events start no search (patched '
          .. p.per .. ', stock ' .. s.per .. ')')
   expect(p.W.has("patrol_route_player: another player's patrol route event: no route search (the first time)") ~= nil, 'patrol_route_player: the ran line')
   expect(p.W.has('baked: patrol_route_player: on (no switch; _check_for_patrol_route, stonehearth/ai/actions/get_patrol_route_action.lua:92-111: in its slot)') ~= nil,
          'patrol_route_player: the slot line (' .. tostring(p.W.has('patrol_route_player')) .. ')')
   -- one player (single player): the same searches as stock on any event order
   local rnd, same = lcg(5), true
   for _ = 1, 20 do
      local q = {}
      for i = 1, 8 do q[i] = (rnd(2) == 1) and 'own' or 'none' end
      if patrol_case({}, q).per ~= patrol_case({ patched = true }, q).per then same = false end
   end
   expect(same, 'patrol_route_player: own-player and player-less events: the same searches as stock')
   local h = patrol_case({ patched = true, no_helper = true }, evs)
   expect(h.per == p.per and #h.W.log == 0, 'patrol_route_player: C no switch: the helper missing still gates, no line')
   -- D: ACE's party_changed listener calls _check_for_patrol_route with no event: a search, as stock with ACE
   local sa, pa = patrol_case({ ace = true }, { 'party', 'other', 'party' }), patrol_case({ patched = true, ace = true }, { 'party', 'other', 'party' })
   expect(sa.ok and pa.ok and pa.per == '1,0,1' and sa.per == '1,1,1', 'D patrol_route_player ACE: party_changed searches, another player\'s route event not (patched '
          .. pa.per .. ', stock ' .. sa.per .. ', ' .. pa.err .. ')')
   expect(pa.W.has('baked: patrol_route_player: on (no switch; _check_for_patrol_route') ~= nil, 'D patrol_route_player ACE: in its slot (ACE does not replace it)')
end

-- formation_no_location -----------------------------------------------------------------------------------------------------------
-- how: 'ok' | 'far' (member far from the leader: no output in both) | 'no_waypoint' | 'no_member_loc' | 'no_leader_loc' | 'no_party'
local function formation_case(opts, how)
   local W = new_world(opts)
   local WF = W.file('formation')
   local party = {}
   function party.get_formation_offset() return P3(1, 0, 1) end
   function party.get_desired_member_location(self, wp, member) return wp + self:get_formation_offset(member) end
   local leader = { loc = P3(10, 0, 10), next_point = P3(12, 0, 10) }
   local member = { loc = (how == 'far') and P3(40, 0, 40) or P3(9, 0, 9) }
   if how == 'no_waypoint' then leader.next_point = nil; leader.loc = nil end
   if how == 'no_member_loc' then member.loc = nil end
   if how == 'no_leader_loc' then leader.loc = nil end
   W.radiant.entities.to_world_speed = function(x) return x end
   W.radiant.entities.get_party_component = function(e) if how ~= 'no_party' then return party end end
   W.radiant.entities.get_world_grid_location = function(e) return e.loc end
   local ai = {}
   function ai.set_think_output(_, o) ai.out = o end
   local a = WF()
   local ok, err = pcall(a.start_thinking, a, ai, member, { leader = leader })
   W.update()
   return { ok = ok, err = tostring(err), out = ai.out and ai.out.location, W = W }
end
do
   for _, how in ipairs({ 'ok', 'far', 'no_party' }) do
      local s, p = formation_case({}, how), formation_case({ patched = true }, how)
      expect(s.ok and p.ok and ((s.out == nil and p.out == nil) or (s.out and p.out and s.out == p.out)), 'formation_no_location ' .. how .. ': the same as stock')
   end
   expect(formation_case({ patched = true }, 'ok').out ~= nil, 'formation_no_location ok: an output (the test reaches set_think_output)')
   local lines = { no_waypoint = 'a party leader with no location: not ready', no_member_loc = 'a party member with no location: not ready',
                   no_leader_loc = 'a party leader with no location: not ready' }
   for _, how in ipairs({ 'no_waypoint', 'no_member_loc', 'no_leader_loc' }) do
      local s, p = formation_case({}, how), formation_case({ patched = true }, how)
      expect(not s.ok, 'formation_no_location ' .. how .. ': stock errors (' .. s.err .. ')')
      expect(p.ok and p.out == nil, 'formation_no_location ' .. how .. ': patched: no error, not ready (' .. p.err .. ')')
      expect(p.W.has('formation_no_location: ' .. lines[how] .. ' (the first time)') ~= nil, 'formation_no_location ' .. how .. ': the ran line')
      local h = formation_case({ patched = true, no_helper = true }, how)
      expect(h.ok and h.out == nil and #h.W.log == 0, 'formation_no_location ' .. how .. ': C no switch: the helper missing still guards')
   end
   expect(formation_case({ patched = true }, 'ok').W.has('baked: formation_no_location: on (no switch; start_thinking, stonehearth/ai/actions/walk_in_formation_action.lua:15-41: in its slot)') ~= nil,
          'formation_no_location: the slot line')
end

-- stance_retry_destroyed --------------------------------------------------------------------------------------------------------
-- how: 'loaded' | 'later' (the job JSON arrives after two retries) | 'destroyed' (the entity goes before the JSON) | 'cleared'
local function stance_case(opts, how)
   local W = new_world(opts)
   local JC = W.file('job')
   local stances = {}
   W.stonehearth.combat = { set_stance = function(_, e, s) assert(e.valid, 'set_stance on a destroyed entity'); stances[#stances + 1] = s end }
   local entity = { valid = true }
   function entity.is_valid(self) return self.valid end
   local jc = setmetatable({ _entity = entity, _default_stance = 'defensive', _job_json = (how == 'loaded') and {} or nil }, { __index = JC })
   local ok, err = pcall(jc.reset_to_default_combat_stance, jc)
   local fired = 0
   for i = 1, 50 do
      if how == 'later' and i == 3 then jc._job_json = {} end
      if how == 'destroyed' and i == 2 then entity.valid = false end
      if how == 'cleared' and i == 2 then entity.valid = false; jc._entity = nil end
      local okt, errt = pcall(W.run_timers)
      if not okt then ok, err = false, errt end
      if W.live_timers() == 0 then break end
      fired = fired + 1
   end
   local live = W.live_timers()
   W.update()
   return { ok = ok, err = tostring(err), stances = table.concat(stances, ','), live = live, W = W }
end
do
   for _, how in ipairs({ 'loaded', 'later' }) do
      local s, p = stance_case({}, how), stance_case({ patched = true }, how)
      expect(s.ok and p.ok and p.stances == 'defensive' and s.stances == p.stances and p.live == 0, 'stance_retry_destroyed ' .. how .. ': the same as stock ('
             .. p.stances .. ', ' .. p.err .. ')')
   end
   for _, how in ipairs({ 'destroyed', 'cleared' }) do
      local s, p = stance_case({}, how), stance_case({ patched = true }, how)
      expect(s.live == 1, 'stance_retry_destroyed ' .. how .. ': stock retries forever (a timer still live after 50 rounds)')
      expect(p.ok and p.live == 0 and p.stances == '', 'stance_retry_destroyed ' .. how .. ': patched: the retry stops, no stance set (' .. p.err .. ')')
      expect(p.W.has('stance_retry_destroyed: the entity is gone: its stance retry stops (the first time)') ~= nil, 'stance_retry_destroyed ' .. how .. ': the ran line')
      local h = stance_case({ patched = true, no_helper = true }, how)
      expect(h.ok and h.live == 0, 'stance_retry_destroyed ' .. how .. ': C no switch: the helper missing still stops')
   end
   expect(stance_case({ patched = true }, 'loaded').W.has('baked: stance_retry_destroyed: on (no switch; reset_to_default_combat_stance, stonehearth/components/job/job_component.lua:518-527: in its slot)') ~= nil,
          'stance_retry_destroyed: the slot line')
   expect(ACE_JOB_SRC:find('self:reset_to_default_combat_stance()', 1, true) ~= nil and not ACE_JOB_SRC:find('function [%w_]+:reset_to_default_combat_stance'),
          'D stance_retry_destroyed: ACE\'s job component calls it and does not replace it')
end

-- job_level_no_controller -----------------------------------------------------------------------------------------------------------
local function jobinfo_case(opts, levels)
   local W = new_world(opts)
   local JIC = W.file('jobinfo')
   local triggered = {}
   if opts.ace then
      W.modules['stonehearth.services.server.job.job_info_controller'] = JIC
      W.radiant.mixin(JIC, W.load(ACE_JOBINFO_SRC, 'stonehearth_ace/monkey_patches/ace_job_info_controller.lua'))
      W.stonehearth.job = { get_jobs_controller = function() return { jobs = true } end }
      W.radiant.events.trigger = function(_, ev, a) triggered[#triggered + 1] = ev .. '=' .. tostring(a.highest_level) end
   end
   local members = {}
   for i, lv in ipairs(levels) do
      local controller = (lv ~= 'none') and { get_job_level = function() return lv end } or nil
      local jc = { get_job_uri = function() return 'stonehearth:jobs:carpenter' end, get_curr_job_controller = function() return controller end }
      members[i] = { get_component = function(_, n) if n == 'stonehearth:job' then return jc end end }
   end
   local o = setmetatable({ _sv = { members = members, alias = 'stonehearth:jobs:carpenter', player_id = 'player_1', highest_level = 0 },
                            __saved_variables = { mark_changed = function() end } }, { __index = JIC })
   local ok, err = pcall(o._evaluate_highest_level, o)
   W.update()
   return { ok = ok, err = tostring(err), highest = o._sv.highest_level, num = o._sv.num_members, triggered = table.concat(triggered, ' '), W = W }
end
do
   local s, p = jobinfo_case({}, { 3, 5, 1 }), jobinfo_case({ patched = true }, { 3, 5, 1 })
   expect(s.ok and p.ok and s.highest == 5 and p.highest == 5 and p.num == 3, 'job_level_no_controller: all controllers: the same as stock')
   s, p = jobinfo_case({}, { 3, 'none', 5 }), jobinfo_case({ patched = true }, { 3, 'none', 5 })
   expect(not s.ok, 'job_level_no_controller: stock errors on a member with no controller (' .. s.err .. ')')
   expect(p.ok and p.highest == 5 and p.num == 3, 'job_level_no_controller: patched: that member counts at level 0 (' .. p.err .. ')')
   expect(p.W.has('job_level_no_controller: a member without a job controller counts at level 0 (the first time)') ~= nil, 'job_level_no_controller: the ran line')
   expect(p.W.has('baked: job_level_no_controller: on (no switch; _evaluate_highest_level, stonehearth/services/server/job/job_info_controller.lua:362-378: in its slot)') ~= nil,
          'job_level_no_controller: the slot line (' .. tostring(p.W.has('job_level_no_controller')) .. ')')
   local h = jobinfo_case({ patched = true, no_helper = true }, { 'none', 2 })
   expect(h.ok and h.highest == 2 and #h.W.log == 0, 'job_level_no_controller: C no switch: the helper missing still counts 0')
   local a = jobinfo_case({ patched = true, ace = true }, { 'none', 4 })
   expect(a.ok and a.highest == 4 and a.triggered == 'stonehearth_ace:job:highest_level_changed=4', 'D job_level_no_controller ACE: ACE\'s wrapper runs ours ('
          .. a.err .. ', ' .. a.triggered .. ')')
   expect(a.W.has('baked: job_level_no_controller: NOT in its slot: _evaluate_highest_level is held by stonehearth_ace/monkey_patches/ace_job_info_controller.lua:356-364') ~= nil,
          'D job_level_no_controller ACE: the slot line names ACE\'s wrapper (' .. tostring(a.W.has('job_level_no_controller')) .. ')')
   local as = jobinfo_case({ ace = true }, { 'none', 4 })
   expect(not as.ok, 'D job_level_no_controller ACE: stock under ACE\'s wrapper errors')
end

-- reconsider_stockpile ----------------------------------------------------------------------------------------------------------
-- where: 'stockpile' | 'chest' | 'none' (no container) | 'noplayer'; reconsider_parent with a parent
local function ais_case(opts, where, with_parent)
   local W = new_world(opts)
   local AIS = W.file('ais')
   if opts.ace then
      W.radiant.mixin(AIS, W.load(ACE_AIS_SRC, 'stonehearth_ace/monkey_patches/ace_ai_service.lua'))
   end
   local container = { id = 50 }
   function container.get_component(_, n)
      if n == 'stonehearth:stockpile' and where == 'stockpile' then return { stockpile = true } end
      if n == 'stonehearth:storage' and where == 'chest' then return { reconsider_entity_in_filter_caches = function() end } end
   end
   function container.get_id(self) return self.id end
   local item = { id = 7, valid = true }
   function item.is_valid(self) return self.valid end
   function item.get_id(self) return self.id end
   local parent = { id = 9 }
   function parent.get_id(self) return self.id end
   W.radiant.entities.get_player_id = function(e) if where ~= 'noplayer' then return 'player_1' end end
   W.radiant.entities.get_parent = function(e) return with_parent and parent or nil end
   local inventory = { container_for = function() if where ~= 'none' then return container end end, is_initialized = function() return true end }
   W.stonehearth.inventory = { get_inventory = function() return inventory end }
   local added = {}
   local svc = setmetatable({ _add_reconsidered_entity = function(_, e, reason) added[#added + 1] = e.id end }, { __index = AIS })
   local ok, err = pcall(svc.reconsider_entity, svc, item, 'test', with_parent)
   W.update()
   return { ok = ok, err = tostring(err), added = table.concat(added, ','), W = W }
end
do
   local want = { stockpile = { '7,50', '7' }, chest = { '7,50', '7,50' }, none = { '7', '7' }, noplayer = { '7', '7' } }
   for where, w in pairs(want) do
      for _, wp in ipairs({ false, true }) do
         local s, p = ais_case({}, where, wp), ais_case({ patched = true }, where, wp)
         local tail = wp and ',9' or ''
         expect(s.ok and p.ok and s.added == w[1] .. tail and p.added == w[2] .. tail, 'reconsider_stockpile ' .. where .. (wp and ' +parent' or '')
                .. ': stock ' .. s.added .. ', patched ' .. p.added .. ' (' .. p.err .. ')')
      end
   end
   local p = ais_case({ patched = true }, 'chest')
   expect(p.W.has('baked: reconsider_stockpile: on (no switch; reconsider_entity, stonehearth/services/server/ai/ai_service.lua:514-546: in its slot)') ~= nil,
          'reconsider_stockpile: the slot line (' .. tostring(p.W.has('reconsider_stockpile')) .. ')')
   local h = ais_case({ patched = true, no_helper = true }, 'stockpile')
   expect(h.ok and h.added == '7', 'reconsider_stockpile: C no switch: the helper missing still skips the stockpile')
   local a = ais_case({ patched = true, ace = true }, 'stockpile')
   expect(a.ok and a.added == '7' and a.W.has('baked: reconsider_stockpile: NOT in its slot: reconsider_entity is held by stonehearth_ace/monkey_patches/ace_ai_service.lua:5-44') ~= nil,
          'D reconsider_stockpile ACE: ACE\'s reconsider_entity runs (its own test reads the right name), said (' .. tostring(a.W.has('reconsider_stockpile')) .. ')')
end

-- E: the slot check ---------------------------------------------------------------------------------------------------------------
local TWIN_DIR = 'mods/aoc/patches/'                                   -- (where baked.lua looks for a twin file)
local function wrap_from(W, file, inner)
   return setfenv(assert(loadstring('local inner = ...; return function(self, ...) return inner(self, ...) end', '@' .. file)), W.env)(inner)
end
do
   local cases = {
      { 'loop_reject', 'loop', '__init', 'v1529_loopreject.lua' },
      { 'expendable_wait_resignal', 'above', '_clear_signal', 'v316_waiters.lua' },
      { 'expendable_wait_resignal', 'below_pct', '_clear_signal', 'v316_waiters.lua' },
      { 'proxy_pool_mode', 'create', 'start_thinking', 'v602_typed_pool.lua' },
      { 'proxy_pool_mode', 'create', '_destroy_proxy_entity', 'v602_typed_pool.lua' },
      { 'patrol_route_player', 'patrol', '_check_for_patrol_route', 'v129_routegate.lua' },
      { 'formation_no_location', 'formation', 'start_thinking', 'v1530_formation.lua' },
      { 'stance_retry_destroyed', 'job', 'reset_to_default_combat_stance', 'v1541_errguards3.lua' },
      { 'job_level_no_controller', 'jobinfo', '_evaluate_highest_level', nil, 'v1548_errguards.lua' },
      { 'reconsider_stockpile', 'ais', 'reconsider_entity', nil, 'lua_optimizations.lua' },
   }
   for _, c in ipairs(cases) do
      local name, k, field, twin, unlisted = c[1], c[2], c[3], c[4], c[5]
      if twin then
         local W = new_world({ patched = true })
         local cls = W.file(k)
         local held = wrap_from(W, TWIN_DIR .. twin, rawget(cls, field))
         cls[field] = held
         W.update()
         expect(rawget(cls, field) ~= held and W.has('took it back from') ~= nil and W.has('twin ' .. twin .. '; one fix per bug, ours)') ~= nil,
                'E ' .. name .. ' (' .. k .. '.' .. field .. '): the twin file ' .. twin .. ' in the slot: ours back, said')
      end
      local W = new_world({ patched = true })
      local cls = W.file(k)
      local held = wrap_from(W, TWIN_DIR .. (unlisted or 'some_mixed_file.lua'), rawget(cls, field))
      cls[field] = held
      W.update()
      expect(rawget(cls, field) == held and W.has('baked: ' .. name .. ': NOT in its slot: ' .. field) ~= nil,
             'E ' .. name .. ' (' .. k .. '.' .. field .. '): a file not listed: left, said')
      W = new_world({ patched = true })
      cls = W.file(k)
      held = wrap_from(W, 'mods/othermod/wrap.lua', rawget(cls, field))
      cls[field] = held
      W.update()
      expect(rawget(cls, field) == held and W.has('is held by mods/othermod/wrap.lua') ~= nil, 'E ' .. name .. ' (' .. k .. '.' .. field .. '): another mod\'s function: left, said')
   end
   local W = new_world({ patched = true, config = off_cfg('proxy_pool_mode', 'off') })
   local cls = W.file('create')
   local held = wrap_from(W, TWIN_DIR .. 'v602_typed_pool.lua', rawget(cls, 'start_thinking'))
   cls.start_thinking = held
   W.update()
   expect(rawget(cls, 'start_thinking') == held and W.has('baked: proxy_pool_mode: off (') and W.has(': left as it is, ') ~= nil, 'E proxy_pool_mode: switch off: the twin left, said')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
