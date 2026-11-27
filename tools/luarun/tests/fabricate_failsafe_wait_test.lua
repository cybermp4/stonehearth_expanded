-- Offline test for fabricate_failsafe_wait (stonehearth_expanded_ace PATCH 52; opt-in mods.stonehearth.stonehearth_expanded_fabricate_failsafe_wait
-- = 1, or the number of extra 5 s waits 2-11). Loads the REAL Workshop ACE 0.9.6.21b ai/actions/fabrication/
-- fabricate_chunk_action.lua (patched by our PATCH 4, which holds the failsafe) and the REAL stock (stonehearth.smod
-- 1.1.0.949) components/pathfinder/pathfinder_component.lua + astar_search.lua: the builder's path searches are real
-- AStarSearch objects made by the real PathFinderComponent:find_path_to_entity on a fake engine pathfinder.
--  A switch off: the failsafe rejects at 5 s even while a new search runs (ACE's behaviour, same calls in the same order)
--  B on, no search started since the chunk was found: rejects at 5 s
--  C on (= 1), a new search runs throughout: 3 more 5 s waits, then the reject (4 timers, all 5000 ms)
--  D on, only a search that was already running when the chunk was found: rejects at 5 s
--  E on, the new search ends (destroyed) during the first wait: rejects at the next fire (10 s)
--  F on (= 5): 5 waits; (= 40): capped at 11
--  G on: stop_thinking during a wait destroys the re-armed timer (ACE's stop_thinking sees the current one)
--  H install lines (off / on / needs PATCH 4) and the stock-file guard (a shifted astar_search.lua: not applied)
-- Usage: luarun.exe <lua dll> fabricate_failsafe_wait_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = no_bound     the wait count never goes down (unbounded waits): must FAIL (C)
--   mutation = old_counts   searches already running when the chunk was found count too: must FAIL (D)
local ROOT, ACE_ROOT, ACEMOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PFC_FILE, AS_FILE = 'stonehearth/components/pathfinder/pathfinder_component.lua', 'stonehearth/components/pathfinder/astar_search.lua'
local FAB_FILE = 'stonehearth_ace/ai/actions/fabrication/fabricate_chunk_action.lua'
local PFC_SRC, AS_SRC = read(ROOT .. '/' .. PFC_FILE), read(ROOT .. '/' .. AS_FILE)
local FAB_SRC = read(ACE_ROOT .. '/ai/actions/fabrication/fabricate_chunk_action.lua')
local ACEMOD_SRC = read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'no_bound' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub('fired%(left %- 1%)', 'fired(left)')
   assert(n == 1, 'no_bound mutation did not apply')
elseif MUTATION == 'old_counts' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub("if type%(s%) == 'table' and not seen%[s%] and s%._pathfinder ~= nil", "if type(s) == 'table' and s._pathfinder ~= nil")
   assert(n == 1, 'old_counts mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local W
local function noop() end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local NULL_LOG = setmetatable({}, { __index = function() return function(self) return self end end })
_G._radiant = {
   om = { Entity = {} },
   csg = { Cube3 = {}, Point3 = {}, Region3 = {} },
   sim = { create_astar_path_finder = function(entity, desc)     -- fake engine A*: records its calls
      local pf = { id = #W.pfs + 1, dsts = {}, destroyed = false }
      W.pfs[#W.pfs + 1] = pf
      function pf:set_source() return self end
      function pf:set_solved_cb() return self end
      function pf:set_search_exhausted_cb() return self end
      function pf:set_is_managed() return self end
      function pf:add_destination(dst) self.dsts[#self.dsts + 1] = dst; return #self.dsts end
      function pf:remove_destination(did) self.dsts[did] = false end
      function pf:start() end
      function pf:destroy() self.destroyed = true end
      function pf:get_id() return self.id end
      function pf:get_name() return 'pf' end
      return pf
   end },
}
local Destructor = class()
_G.radiant = {
   class = class,
   mixin = function(c, m) for k, v in pairs(m) do if c[k] == nil then c[k] = v end end end,
   lib = { Destructor = Destructor },
   log = { create_logger = function() return NULL_LOG end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
   empty = function(t) return next(t) == nil end,
   shallow_copy = function(t) local r = {}; for k, v in pairs(t) do r[k] = v end; return r end,
   events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[ev] = function() (b or a)(a) end end; return { destroy = noop } end,
              trigger_async = noop, trigger_lease_released = noop },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_fabricate_failsafe_wait' then return W.switch end; return d end },
   on_game_loop_once = noop,
   get_realtime = function() return W.now end,
   set_realtime_timer = function(name, ms, fn)
      local t = { name = name, ms = ms, fn = fn, destroyed = false }
      function t:destroy() self.destroyed = true end
      W.timers[#W.timers + 1] = t
      return t
   end,
   entities = { local_to_world = function(r) return r end, get_work_player_id = function() return 'p' end, get_player_id = function() return 'p' end },
}
_G.stonehearth = { game_speed = { get_game_speed = function() return 1 end },
   ai = { RESERVATION_LEASE_NAME = 'ai_reservation', filter_from_key = function(_, _, _, fn) return fn end,
          create_spatial_cache = noop, create_filter_result_cache = noop,
          create_compound_action = function(_, cls) local o = { _base_action = cls }; function o:execute() return self end; return o end } }
local PH = setmetatable({}, { __index = function(t) return t end, __call = function(t) return t end })
stonehearth.ai.BACK = function() return PH end
stonehearth.ai.PREV, stonehearth.ai.ENTITY = PH, PH

local function load_stock(as_src)
   local AS = assert(loadstring(as_src or AS_SRC, '@' .. AS_FILE))()
   local saved = _G.require
   _G.require = function(p)
      if p == 'components.pathfinder.astar_search' then return AS end
      return {}                                             -- bfs_search / ipf_search: not used here
   end
   local PFC = assert(loadstring(PFC_SRC, '@' .. PFC_FILE))()
   _G.require = saved
   return PFC, AS
end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- one builder: fabricate chunk action (real ACE + PATCH 4 / 52), its real pathfinder component, a fake item finder
local function world(switch, opts)
   opts = opts or {}
   W = { switch = switch, timers = {}, log = {}, listen = {}, pfs = {}, calls = {}, now = 0 }
   local PFC, AS = load_stock(opts.as_src)
   local FAB = assert(loadstring(FAB_SRC, '@' .. FAB_FILE))()
   radiant.mods = { require = function(p)
         if p == 'stonehearth.components.pathfinder.pathfinder_component' then return PFC end
         if p == 'stonehearth.components.pathfinder.astar_search' then return AS end
         error('not stubbed: ' .. tostring(p)) end,
      load_script = function(uri)
         if opts.no_fab then error('no fabricate chunk') end
         if tostring(uri):find('fabricate_chunk', 1, true) then return FAB end
         error('not stubbed: ' .. tostring(uri)) end }
   _G.stonehearth_expanded_ace = nil
   assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.listen['stonehearth_ace:server:required_loaded']()
   local cls = FAB._base_action
   local pfc = PFC()
   local entity = { valid = true }
   pfc._entity = entity
   function entity:get_id() return 1 end
   function entity:is_valid() return self.valid end
   function entity:get_component(n) if n == 'stonehearth:pathfinder' then return pfc end end
   local found_cb
   function entity:add_component(n)
      if n == 'stonehearth:pathfinder' then return pfc end
      return { find_reachable_entity_type = function(_, l, f, cb, o) found_cb = cb; return { destroy = noop } end }
   end
   local ai = { CURRENT = { location = 'L0' } }
   function ai:set_think_output() W.calls[#W.calls + 1] = 'set_think_output' end
   function ai:clear_think_output() W.calls[#W.calls + 1] = 'clear_think_output' end
   function ai:reject(why) W.calls[#W.calls + 1] = 'reject:' .. tostring(why) end
   local self = setmetatable({}, cls)
   local B = { cls = cls, self = self, ai = ai, entity = entity, pfc = pfc }
   function B.think() cls.start_thinking(self, ai, entity, {}) end
   function B.found()
      local cc = { get_owning_building = function() return 'b' end }
      found_cb({ get_id = function() return 7 end, get_component = function() return cc end })
   end
   function B.search(loc, id)                               -- a path search of this builder (real AStarSearch)
      return pfc:find_path_to_entity(loc, { get_id = function() return id end }, noop, noop, true)
   end
   function B.failsafes() local r = {}; for _, t in ipairs(W.timers) do if t.name == 'fabricate chunk failsafe' then r[#r + 1] = t end end; return r end
   function B.fire()                                        -- fire the newest live failsafe timer
      local f = B.failsafes(); local t = f[#f]
      expect(t and not t.destroyed and not t.fired, 'a live failsafe timer to fire')
      t.fired = true; W.now = W.now + t.ms / 1000
      t.fn()
   end
   function B.rejects() local n = 0; for _, c in ipairs(W.calls) do if c:find('^reject') then n = n + 1 end end; return n end
   return B
end

-- A: off - ACE's failsafe exactly, even with a running new search
do
   local B = world(0); B.think(); B.found(); B.search('L1', 11)
   B.fire()
   expect(B.rejects() == 1 and #B.failsafes() == 1, 'A: off rejects at the first fire')
   expect(W.calls[#W.calls - 1] == 'clear_think_output' and W.calls[#W.calls] == 'reject:fail safe timeout hit', 'A: clear then reject, as ACE')
   expect(B.self._stonehearth_expanded_think_output_set == false, 'A: think output flag cleared')
   expect(B.failsafes()[1].ms == 5000, 'A: 5000 ms')
   expect(has('fabricate_failsafe_wait: NOT applied (off'), 'A: off line')
end
-- B: on, no search since the chunk was found
do
   local B = world(1); B.think(); B.found()
   B.fire()
   expect(B.rejects() == 1 and #B.failsafes() == 1, 'B: no new search -> reject at 5 s')
   expect(has('fabricate_failsafe_wait: applied') and has('up to 3 more 5 s waits'), 'B: on lines')
end
-- C: on (= 1), the new search runs throughout -> 3 waits, then the reject
do
   local B = world(1); B.think(); B.found(); B.search('L1', 11)
   for i = 1, 4 do B.fire() end
   local f = B.failsafes()
   expect(#f == 4, 'C: 4 failsafe timers (got ' .. #f .. ')')
   for _, t in ipairs(f) do expect(t.ms == 5000, 'C: every wait 5000 ms') end
   expect(B.rejects() == 1, 'C: one reject, after the last wait (got ' .. B.rejects() .. ')')
   expect(W.now == 20, 'C: released after 20 s (got ' .. W.now .. ')')
   local FW = stonehearth_expanded_ace._failsafe_wait
   expect(FW.waits == 3 and FW.released == 1, 'C: counts waits 3 released 1 (got ' .. FW.waits .. ' / ' .. FW.released .. ')')
   expect(has('fabricate_failsafe_wait: 1 extra waits so far'), 'C: play-test line')
end
-- D: on, only a search that was running before the chunk was found
do
   local B = world(1); B.think(); B.search('L0', 10); B.found()
   B.fire()
   expect(B.rejects() == 1 and #B.failsafes() == 1, 'D: an older search does not hold the chunk')
end
-- E: on, the new search ends during the first wait
do
   local B = world(1); B.think(); B.found(); local h = B.search('L1', 11)
   B.fire()
   expect(B.rejects() == 0 and #B.failsafes() == 2, 'E: first fire waits')
   h:destroy()                                              -- solved / dropped: stock AStarDestructor -> _stop_pathfinder
   expect(next(B.pfc._astar_pathfinders) == nil, 'E: the real AStarSearch left the table')
   B.fire()
   expect(B.rejects() == 1 and W.now == 10, 'E: rejects at 10 s')
end
-- F: = 5 and = 40 (cap 11)
do
   local B = world(5); B.think(); B.found(); B.search('L1', 11)
   for i = 1, 6 do B.fire() end
   expect(#B.failsafes() == 6 and B.rejects() == 1 and W.now == 30, 'F: = 5 -> 5 waits, released at 30 s')
   B = world(40); B.think(); B.found(); B.search('L1', 11)
   for i = 1, 12 do B.fire() end
   expect(#B.failsafes() == 12 and B.rejects() == 1, 'F: = 40 capped at 11 waits')
end
-- G: stop_thinking during a wait destroys the current timer
do
   local B = world(1); B.think(); B.found(); B.search('L1', 11)
   B.fire()
   local f = B.failsafes()
   expect(B.self._failsafe_timer == f[2], 'G: the action holds the re-armed timer')
   B.cls.stop_thinking(B.self, B.ai, B.entity, {})
   expect(f[2].destroyed and B.self._failsafe_timer == nil, 'G: stop_thinking destroyed it')
   expect(B.rejects() == 0, 'G: no reject')
end
-- H: guards
do
   local B = world(1, { as_src = '\n' .. AS_SRC })        -- astar_search.lua shifted by a line
   expect(has('fabricate_failsafe_wait: NOT applied (AStarSearch is not the stock one'), 'H: shifted astar_search refused')
   B.think(); B.found(); B.search('L1', 11); B.fire()
   expect(B.rejects() == 1, 'H: refused -> ACE behaviour')
   world(1, { no_fab = true })
   expect(has('fabricate_failsafe_wait: NOT applied (needs fabricate_chunk_once'), 'H: needs PATCH 4')
end
print('fabricate_failsafe_wait offline test: PASS (A-H)' .. (MUTATION and (' with mutation ' .. MUTATION .. ' - SHOULD HAVE FAILED') or ''))
