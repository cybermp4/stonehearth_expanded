-- Offline test for stonehearth_expanded_aifix think_output_probe v2 (diagnostic, logging only). The game's `ai` object is a luabind
-- object (radiant::lua::ai::LuaAIContext / AIContext); here an `ai` is an object whose metatable answers member lookups
-- through __index (a function, as luabind's, or a method table). A stand-in TaskAction module sits at the stock
-- file's span (task_action.lua:168-177) so the probe's version check passes. Checks:
--  A. off by default: not applied, TaskAction untouched
--  B. a TaskAction that is not the stock one: not applied
--  C. refusals, each logged once, nothing changed for that object: a protected metatable (__metatable), a metatable
--     shared with the entity, a metatable without __index
--  D. applied (__index function): the first start_thinking patches the metatable; calls go through with the same
--     arguments and results; a native error reaches the caller unchanged; other members untouched; exact counts in the
--     5-min report (sets, same output, same tick, after a clear, clears, units, callers by file:line)
--  E. a second object type (__index table) is patched too, and then the hook removes itself
-- Usage: luarun.exe <lua dll> think_output_probe_test.lua <stonehearth_expanded_aifix_server.lua>
local MOD_PATH = arg[1]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, now = 1000, game = 5000, calls = {} }
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function new_class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end }) end
_G.radiant = {
   class = new_class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_aifix.think_output_probe' and W.mode ~= nil then return W.mode end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                 return { destroy = function() end } end },
   get_realtime = function() return W.now end,
   gamestate = { now = function() return W.game end },
   set_realtime_interval = function() return { destroy = function() end } end,
}
_G.stonehearth = {}

-- a stand-in for stock task_action.lua: start_thinking at lines 168-177 (the probe checks the span)
local function task_action_module(first_line)
   local src = string.rep('\n', first_line - 1) .. [[function TaskAction_start_thinking(self, ai, entity)
   self.thought = (self.thought or 0) + 1
   self.last_ai = ai
   return 'started'
end
]]
   src = 'local TaskAction = {}\n' .. src:sub(2):gsub('function TaskAction_start_thinking', 'function TaskAction.start_thinking')
   -- pad so the function body spans exactly 10 lines (168-177)
   src = src:gsub("return 'started'\nend", "return 'started'\n\n\n\n\n\nend")
   src = src .. 'return TaskAction\n'
   return assert(loadstring(src, '@stonehearth/services/server/tasks/task_action.lua'))()
end
-- an `ai` type: methods reached through the metatable's __index (a function like luabind's, or a table)
local function ai_type(opts)
   opts = opts or {}
   local methods = {}
   methods.set_think_output = function(self, out)
      W.calls[#W.calls + 1] = 'set ' .. tostring(self.id) .. ' ' .. tostring(out and out.tag)
      if out and out.boom then error('CHECK failed: duplicate set_think_output', 0) end
      return 'set-result', self.id
   end
   methods.clear_think_output = function(self) W.calls[#W.calls + 1] = 'clear ' .. tostring(self.id); return 'clear-result' end
   methods.set_utility = function(self, u) W.calls[#W.calls + 1] = 'utility ' .. tostring(u) end
   methods.get_type_name = function() return opts.name or 'LuaAIContext' end
   local mt
   if opts.table_index then
      mt = { __index = methods }
   elseif opts.no_index then
      mt = {}
   else
      mt = { __index = function(_, k) return methods[k] end }
   end
   if opts.protected then mt.__metatable = 'protected' end
   return function(id) return setmetatable({ id = id }, mt) end, methods, mt
end
local function load_mod(mode, TA)
   W.log, W.mode = {}, mode
   _G.stonehearth_expanded_aifix = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.services.server.tasks.task_action' then return TA end return nil end,
                    load_script = function() error('not stubbed') end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local entity = { id = 'e1' }

-- A
do
   local TA = task_action_module(168)
   local st = TA.start_thinking
   load_mod(nil, TA)
   expect(has('think_output_probe: NOT applied (off (diagnostic, opt-in: mods.stonehearth_expanded_aifix.think_output_probe = true))') and TA.start_thinking == st, 'A: off by default')
end
print('A ok')

-- B
do
   local TA = task_action_module(169)
   local st = TA.start_thinking
   load_mod(true, TA)
   expect(has('think_output_probe: NOT applied (TaskAction.start_thinking is not the stock one') and TA.start_thinking == st, 'B: not the stock one')
end
print('B ok')

-- C
for _, case in ipairs({ { opts = { protected = true }, why = 'its metatable is not reachable (string)' },
                        { opts = {}, shared = true, why = 'it shares its metatable with entities' },
                        { opts = { no_index = true }, why = 'it has no set / clear_think_output' } }) do
   local TA = task_action_module(168)
   load_mod(true, TA)
   local new_ai, methods, mt = ai_type(case.opts)
   local ai = new_ai(1)
   local ent = case.shared and setmetatable({ id = 'e' }, mt) or entity
   expect(TA.start_thinking({}, ai, ent) == 'started', 'C: start_thinking result passed through')
   expect(has('think_output_probe: an ai object was not patched: ' .. case.why), 'C: refused: ' .. case.why)
   if not case.opts.no_index then
      expect(ai.set_think_output == methods.set_think_output, 'C: the object unchanged')
   end
   TA.start_thinking({}, ai, ent)
   expect(count('was not patched') == 1, 'C: logged once')
end
print('C ok')

-- D
local TA = task_action_module(168)
local stock_start = TA.start_thinking
load_mod(true, TA)
expect(has('think_output_probe: applied') and has('think_output_probe: on (v2'), 'D: applied')
local new_ai, methods = ai_type({ name = 'LuaAIContext' })
local u1, u2 = new_ai(1), new_ai(2)
local ta = {}
expect(TA.start_thinking(ta, u1, entity) == 'started' and ta.thought == 1 and ta.last_ai == u1, 'D: start_thinking passes through')
expect(has('think_output_probe: patched an ai object of type LuaAIContext (__index function)'), 'D: patched')
expect(u1.set_think_output ~= methods.set_think_output and u2.set_think_output == u1.set_think_output, 'D: every object of that type answers with the wrapper')
local ActA = assert(loadstring([[
local A = {}
function A.think(ai, out)
   local a, b = ai:set_think_output(out)
   return a, b
end
function A.clear(ai)
   local a = ai:clear_think_output()
   return a
end
return A]], '@stonehearth/ai/actions/fake_path_action.lua'))()
local ActB = assert(loadstring([[
local B = {}
function B.think(ai, out) local a, b = ai:set_think_output(out); return a, b end
return B]], '@stonehearth_ace/ai/actions/fake_find_action.lua'))()
local e1, e2 = { 'entity1' }, { 'entity2' }
W.calls = {}
local r1, r2 = ActA.think(u1, { tag = 'a', target = e1, list = { e1, e2 } })
expect(r1 == 'set-result' and r2 == 1 and W.calls[1] == 'set 1 a', 'D: arguments and results passed through')
ActA.think(u1, { tag = 'a', target = e1, list = { e1, e2 } })   -- same output, same tick
W.game = 5100
expect(ActA.clear(u1) == 'clear-result', 'D: clear passed through')
ActA.think(u1, { tag = 'a', target = e1, list = { e1, e2 } })   -- after a clear, same output
ActA.think(u1, { tag = 'a', target = e1, list = { e2 } })       -- different
ActB.think(u2, { tag = 'b', target = e2 })
local ok, err = pcall(ActB.think, u2, { tag = 'x', boom = true })
expect(not ok and err == 'CHECK failed: duplicate set_think_output', 'D: the native error unchanged: ' .. tostring(err))
u1:set_utility(0.5)
expect(W.calls[#W.calls] == 'utility 0.5', 'D: other members untouched')
expect(has('think_output_probe: patched code is running'), 'D: running line')
W.now = W.now + 301
W.log = {}
stonehearth_expanded_aifix._think_output_report()
local total = has('think_output_probe: last ')
expect(total and total:find('sets 5 (same output 2, of them same tick 1; after a clear 1, of them same output 1), clears 1', 1, true)
       and total:find('units 2, callers 3', 1, true), 'D: totals: ' .. tostring(total))
expect(has('think_output_probe:   actions/fake_path_action.lua:2: sets 4 (same 2, same tick 1, after clear 1 / same 1), clears 0'), 'D: caller A (set)')
expect(has('think_output_probe:   actions/fake_path_action.lua:6: sets 0'), 'D: caller A (clear)')
expect(has('think_output_probe:   actions/fake_find_action.lua:2: sets 1 (same 0'), 'D: caller B')
expect(TA.start_thinking ~= stock_start, 'D: the hook is still in place (one type patched)')
print('D ok')

-- E
local new_ai2, methods2 = ai_type({ name = 'AIContext', table_index = true })
local v1 = new_ai2(7)
W.log = {}
TA.start_thinking({}, v1, entity)
expect(has('think_output_probe: patched an ai object of type AIContext (__index table)'), 'E: second type patched')
expect(v1.set_think_output ~= nil and v1.set_think_output ~= methods2.clear_think_output, 'E: wrapper in the method table')
W.calls = {}
local a = ActA.think(v1, { tag = 'z' })
expect(a == 'set-result' and W.calls[1] == 'set 7 z', 'E: passes through')
expect(TA.start_thinking == stock_start, 'E: the hook removed itself after 2 patched types')
expect(not has('probe error'), 'no probe errors')
print('E ok')
print('PASS')
