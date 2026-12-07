-- Offline test for stonehearth_expanded_ace PATCH 115 restock_rescan_ace (RS1, user 2026-12-04 "Rs1 looks good though";
-- on by default). Runs ACE's real ai/actions/execute_restock_errand_action.lua (the same text in 0.9.6.21b to 0.9.6.22c)
-- under its real name and the whole stonehearth_expanded_ace server file; the restock director, the events, the game
-- clock and its timers are mocks.
--  A  applied by default; the minute line
--  B  a hauler that finds no errand: one full scan; ACE's listener is replaced by this patch's (one listener, not two)
--  C  an event inside the 5 s window naming an errand the hauler can take: only that errand is checked and taken at
--     once (ACE would take a better-scored old errand that became takeable without an event); no timer left
--  D  an event inside the window naming an errand this hauler cannot take while an OLD errand became takeable: nothing at
--     once; the catch-up full scan at the end of the window (not before) takes the old errand
--  E  an event after the window: a full scan (ACE's behaviour)
--  F  stop_thinking inside the window: the catch-up timer and the listener are gone; nothing runs later
--  G  many events inside one window: one catch-up timer, one catch-up scan
--  H  off with 0, and the window setting 0: ACE's full scan on every event
--  I  a changed ACE file, or a start_thinking wrapper nobody recorded: not applied, ACE's listener untouched
--  J  PATCH 113's recorded gate wrapper of start_thinking (bugfix _backpack_to_storage.errand_think): accepted
-- Usage: luarun.exe <lua dll> restock_rescan_test.lua <ACE stonehearth_ace dir> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): no_single, no_catchup, early_catchup, keep_timer, keep_ace_listener, multi_timer,
--   default_off, ignores_shape
local A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local ACE_NAME = 'stonehearth_ace/ai/actions/execute_restock_errand_action.lua'
local ACE_SRC = read(A .. '/ai/actions/execute_restock_errand_action.lua')
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   no_single = { "if t - last >= RS.FULL_MS or errand_id == nil then", "if true then" },
   no_catchup = { "if rawget(self, '_stonehearth_expanded_rescan_timer') == nil then", "if false then" },
   early_catchup = { "math.max(1, last + RS.FULL_MS - t)", "1" },
   keep_timer = { "   ERR.stop_thinking = function(self, ai, entity, args)\n      drop_timer(self)\n",
                  "   ERR.stop_thinking = function(self, ai, entity, args)\n" },
   keep_ace_listener = { "      ace_listener:destroy()\n", "" },
   multi_timer = { "if rawget(self, '_stonehearth_expanded_rescan_timer') == nil then", "if true then" },
   default_off = { "opted_in('stonehearth_expanded_restock_rescan_ace', 1)", "opted_in('stonehearth_expanded_restock_rescan_ace', 0)" },
   ignores_shape = { "if not (think_ok and same_span(ERR._try_take_errand", "if false and (think_ok and same_span(ERR._try_take_errand" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; print('FAIL: ' .. m) end end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local EV = 'stonehearth:restock:errand_available'
local UNLISTEN = { 'UNLISTEN' }
local W
local function ent(name) local e = { _name = name }; function e:is_valid() return true end; function e:get_id() return name end; return e end
local function listen(obj, ev, a, b)
   local fn = b and function(...) return b(a, ...) end or a
   local l = { obj = obj, ev = ev, fn = fn, alive = true }
   W.listeners[#W.listeners + 1] = l
   return { destroy = function() l.alive = false end }
end
local function fire(obj, ev, ...)
   local list = {}
   for _, l in ipairs(W.listeners) do if l.alive and l.obj == obj and l.ev == ev then list[#list + 1] = l end end
   for _, l in ipairs(list) do if l.alive and l.fn(...) == UNLISTEN then l.alive = false end end
end
local function alive(ev) local n = 0; for _, l in ipairs(W.listeners) do if l.alive and l.ev == ev then n = n + 1 end end return n end
local function timers() local n = 0; for _, h in ipairs(W.timers) do if h.alive then n = n + 1 end end return n end
local function advance(ms)
   local stop = W.t + ms
   while true do
      local due
      for _, h in ipairs(W.timers) do if h.alive and h.at <= stop and (not due or h.at < due.at) then due = h end end
      if not due then break end
      due.alive = false
      W.t = due.at
      due.fn()
   end
   W.t = stop
end

local function director()
   local d = { errands = {}, calls = {} }
   function d:take_errand_to_consider(entity, maybe)
      self.calls[#self.calls + 1] = { entity = entity, maybe = maybe }
      local best, best_id
      local function consider(id, e)
         if e.ok[entity] and not (e.executor and e.executor ~= entity) then
            if not best or e.score > best.score then best, best_id = e, id end
         end
      end
      if maybe ~= nil then
         local e = self.errands[maybe]
         if not e then return nil end
         consider(maybe, e)
      else
         for id, e in pairs(self.errands) do consider(id, e) end
      end
      if best then best.executor = entity; return best_id, best, best.score end
      return nil
   end
   function d:give_up_on_errand(entity, id) local e = self.errands[id]; if e and e.executor == entity then e.executor = nil end end
   return d
end
local function errand(id, score, takers)
   local e = { main_item = ent('item' .. id), storage = ent('crate' .. id), extra_items = {}, storage_space_lease = { quantity = 2 },
               filter_fn = function() return true end, score = score, ok = {} }
   for _, h in ipairs(takers or {}) do e.ok[h] = true end
   W.dir.errands[id] = e
   return e
end

local function world(config, ace_src, bts)
   W = { log = {}, listeners = {}, timers = {}, config = config or {}, t = 0, rt = 0 }
   _G.stonehearth_expanded_ace, _G.stonehearth_expanded_bugfix, _G.aoc = nil, nil, nil
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' } }
   _G.require = function(p) error('unexpected require ' .. tostring(p)) end
   W.dir = director()
   local point = { distance_to_squared = function() return 0 end }
   W.inv = { get_restock_director = function(_, type_id) return type_id == 'RESTOCK' and W.dir or nil end,
             container_for = function() return nil end }
   local back = setmetatable({}, { __index = function() return 'back' end })
   _G.stonehearth = {
      constants = { inventory = { restock_director = { MAX_CONSIDER_DURATION_MS = 30000, MAX_EXTRA_ITEMS = 8 }, MAX_IGNORE_MAX_ITEMS_DISTANCE = 32 } },
      ai = { ENTITY = 'entity', BACK = function() return back end,
             create_compound_action = function(_, cls) local f = { _base_action = cls }; function f:execute() return self end; return f end },
      inventory = { get_inventory = function() return W.inv end },
      calendar = { set_timer = function() return { destroy = function() end } end },
   }
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, dflt) local v = W.config[k]; if v == nil then return dflt end return v end },
      entities = { exists_in_world = function() return true end, get_work_player_id = function() return 'p1' end,
                   get_world_grid_location = function() return point end, exists = function() return false end,
                   get_player_id = function() return 'p1' end },
      events = { UNLISTEN = UNLISTEN,
                 listen = function(obj, ev, a, b)
                    if obj == radiant then W.boot = W.boot or {}; W.boot[#W.boot + 1] = { ev = ev, fn = b and function() b(a) end or a } end
                    return listen(obj, ev, a, b)
                 end },
      gamestate = { now = function() return W.t end,
                    set_timer = function(_, ms, fn) local h = { at = W.t + ms, fn = fn, alive = true }; W.timers[#W.timers + 1] = h
                                   return { destroy = function() h.alive = false end } end },
      on_game_loop_once = function(_, fn) return { destroy = function() end } end,
      get_realtime = function() return W.rt end,
      mods = { load_script = function(p)
                  if p == 'stonehearth/ai/actions/execute_restock_errand_action.lua' then return W.factory end
                  return nil
               end,
               require = function() return nil end },
   }
   W.factory = assert(loadstring(ace_src or ACE_SRC, '@' .. ACE_NAME))()
   W.ERR = W.factory._base_action
   W.ace_think = W.ERR.start_thinking
   if bts then                                                   -- a gate wrapper of start_thinking, as PATCH 113 makes
      local inner = W.ERR.start_thinking
      W.ERR.start_thinking = function(self, ai, entity, args) W.gated = (W.gated or 0) + 1; return inner(self, ai, entity, args) end
      if bts == 'record' then
         _G.stonehearth_expanded_bugfix = { _backpack_to_storage = { errand_think = W.ERR.start_thinking } }
      end
   end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace_server.lua'))()
   W.status = stonehearth_expanded_ace._fixes.restock_rescan_ace()
   W.RS = stonehearth_expanded_ace._restock_rescan
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function wait(name)                                        -- a hauler that starts thinking with nothing to take
   local outputs = {}
   local ai = { set_think_output = function(_, o) outputs[#outputs + 1] = o end, set_utility = function() end,
                set_debug_progress = function() end, reject = function() end, abort = function() end, CURRENT = {} }
   local h = ent(name or 'hauler')
   local a = setmetatable({}, { __index = W.ERR })
   local args = { type_id = 'RESTOCK' }
   a:start_thinking(ai, h, args)
   return a, outputs, h, function() a:stop_thinking(ai, h, args) end
end
local function took(out) return #out == 1 and out[1].errand_id or nil end

-- A, B -------------------------------------------------------------------------------------------------------------------
world()
expect(W.status == nil and has('restock_rescan_ace: on ('), 'A: applied by default: ' .. tostring(W.status))
errand(1, 0.5, {})
local a, out, h, stop = wait()
expect(#W.dir.calls == 1 and W.dir.calls[1].maybe == nil and #out == 0, 'B: one full scan at the start, nothing taken')
expect(alive(EV) == 1, 'B: one listener (ACE\'s replaced): ' .. alive(EV))
-- C ----------------------------------------------------------------------------------------------------------------------
W.dir.errands[1].ok[h], W.dir.errands[1].score = true, 0.9        -- an OLD errand became takeable without an event
errand(2, 0.3, { h })                                               -- a new errand, takeable
advance(1000)
fire(W.dir, EV, 2)
expect(#W.dir.calls == 2 and W.dir.calls[2].maybe == 2, 'C: inside the window only the named errand is checked')
expect(took(out) == 2, 'C: the named errand is taken at once (' .. tostring(took(out)) .. ')')
expect(alive(EV) == 0 and timers() == 0, 'C: no listener, no timer left (' .. alive(EV) .. '/' .. timers() .. ')')
expect(has('restock_rescan_ace: 1 haulers waited; 1 errand events to them: 0 full re-scans (0 got an errand), 1 checks of the named errand only (1 got it)'),
       'A: the minute line')
stop()
-- D ----------------------------------------------------------------------------------------------------------------------
world()
errand(1, 0.5, {})
a, out, h, stop = wait()
advance(1000)
W.dir.errands[1].ok[h] = true                                       -- old errand takeable now, no event for it
errand(6, 0.4, {})                                                  -- the event names one this hauler cannot take
fire(W.dir, EV, 6)
expect(#out == 0 and W.dir.calls[2].maybe == 6 and timers() == 1, 'D: nothing at once, one catch-up timer (' .. timers() .. ')')
advance(3899)
expect(#out == 0 and #W.dir.calls == 2, 'D: nothing before the window ends')
advance(101)
expect(took(out) == 1 and #W.dir.calls == 3 and W.dir.calls[3].maybe == nil, 'D: the catch-up full scan at 5 s takes the old errand (' .. tostring(took(out)) .. ')')
expect(W.RS.catchup == 1 and W.RS.catchup_got == 1 and alive(EV) == 0, 'D: counted, listener gone')
stop()
-- E ----------------------------------------------------------------------------------------------------------------------
world()
errand(1, 0.5, {})
a, out, h, stop = wait()
advance(5000)
W.dir.errands[1].ok[h] = true
errand(7, 0.4, {})
fire(W.dir, EV, 7)
expect(W.dir.calls[2].maybe == nil and took(out) == 1 and timers() == 0, 'E: after the window a full scan, as ACE')
stop()
-- F ----------------------------------------------------------------------------------------------------------------------
world()
errand(1, 0.5, {})
a, out, h, stop = wait()
advance(1000)
errand(8, 0.4, {})
fire(W.dir, EV, 8)
expect(timers() == 1, 'F: a catch-up timer while waiting')
stop()
expect(timers() == 0 and alive(EV) == 0, 'F: stop_thinking drops the timer and the listener (' .. timers() .. '/' .. alive(EV) .. ')')
W.dir.errands[1].ok[h] = true
advance(10000)
expect(#W.dir.calls == 2 and #out == 0, 'F: nothing runs after the stop')
-- G ----------------------------------------------------------------------------------------------------------------------
world()
errand(1, 0.5, {})
a, out, h, stop = wait()
for i = 1, 10 do advance(100); errand(10 + i, 0.4, {}); fire(W.dir, EV, 10 + i) end
expect(W.RS.single == 10 and timers() == 1, 'G: 10 single checks, one timer (' .. W.RS.single .. '/' .. timers() .. ')')
advance(4000)
expect(W.RS.catchup == 1 and #W.dir.calls == 12 and timers() == 0, 'G: one catch-up scan (' .. W.RS.catchup .. ', calls ' .. #W.dir.calls .. ')')
stop()
-- H ----------------------------------------------------------------------------------------------------------------------
for _, cfg in ipairs({ { ['mods.stonehearth.stonehearth_expanded_restock_rescan_ace'] = 0 }, { ['mods.stonehearth.stonehearth_expanded_restock_rescan_ms'] = 0 } }) do
   world(cfg)
   local off = cfg['mods.stonehearth.stonehearth_expanded_restock_rescan_ace'] == 0
   expect((off and type(W.status) == 'string' and W.status:find('off', 1, true)) or (not off and W.status == nil), 'H: status ' .. tostring(W.status))
   errand(1, 0.5, {})
   a, out, h, stop = wait()
   W.dir.errands[1].ok[h], W.dir.errands[1].score = true, 0.9
   errand(2, 0.3, { h })
   advance(1000)
   fire(W.dir, EV, 2)
   expect(W.dir.calls[2].maybe == nil and took(out) == 1, 'H: ' .. (off and 'off' or 'window 0') .. ': a full scan on the event takes the best errand, as ACE (' .. tostring(took(out)) .. ')')
   stop()
end
-- I ----------------------------------------------------------------------------------------------------------------------
world(nil, '\n' .. ACE_SRC)
expect(type(W.status) == 'string' and W.status:find('is not ACE 0.9.6.21b-0.9.6.22c', 1, true), 'I: a changed ACE file stands it down: ' .. tostring(W.status))
errand(1, 0.5, {})
a, out, h, stop = wait()
W.dir.errands[1].ok[h] = true
advance(1000); errand(3, 0.4, {}); fire(W.dir, EV, 3)
expect(W.dir.calls[2].maybe == nil and took(out) == 1, 'I: ACE\'s own listener answers (full scan)')
stop()
world(nil, nil, 'foreign')
expect(type(W.status) == 'string' and W.status:find('gate wrapper', 1, true), 'I: an unrecorded start_thinking wrapper stands it down: ' .. tostring(W.status))
-- J ----------------------------------------------------------------------------------------------------------------------
world(nil, nil, 'record')
expect(W.status == nil, 'J: PATCH 113\'s recorded gate wrapper is accepted: ' .. tostring(W.status))
errand(1, 0.5, {})
a, out, h, stop = wait()
expect(W.gated == 1 and alive(EV) == 1, 'J: the gate wrapper still runs, one listener')
advance(500); W.dir.errands[1].ok[h] = true; errand(4, 0.4, {}); fire(W.dir, EV, 4)
advance(4500)
expect(took(out) == 1 and W.RS.catchup == 1, 'J: the catch-up scan through the wrapped action')
stop()

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
os.exit(fails == 0 and 0 or 1)
