-- Offline test for the 1.1 items 29 / 18 combat probes (diagnostic, logging only, OFF by default):
-- stonehearth_expanded_ace PATCH 111 (combat_probe_kite, combat_probe_party_skip) and stonehearth_expanded_bugfix
-- combat_order_probe / combat_order_probe_path / combat_order_probe_reach. Runs the REAL texts at their own lines (so the
-- span guards are the game's): ACE 0.9.6.22c combat_idle_kite_action.lua and ace_combat_server_commands_service.lua
-- (mixed in as ACE's monkey patching does), stock 1.1.0.949 combat_server_commands_service.lua:171-256, 351-367,
-- 718-735 with combat_commands_lib.lua, find_path_to_entity.lua, wait_until_reachable.lua, pathfinder_component.lua:8-12,
-- 16-43, 78-141 and compound_action_factory.lua, in a mock world. Each probed function also runs as an untouched
-- reference copy (a second load of the same text) on a twin world object, and the two must agree.
--  A. off by default (stock and ACE game): every piece "NOT applied (off", nothing wrapped (every function is the
--     original, no start / stop added to the kite, radiant.terrain untouched, no report timer); the other mod: not applied
--  B. on: every piece applied (ACE game: 5, stock game: the 3 bugfix ones; with path_backoff_per_target on (its
--     wrappers accepted) and off (stock's start / stop))
--  C. kite: each reason counts once in its case (friendly, no weapon, > 3 above, range <= 1, already at range-1, no
--     direct path, path longer than the range, blocked end point) and a chosen destination; the think output and the
--     results equal the reference's in every case; runs: arrived / stopped early / a stop without start not counted
--  D. party skip (ACE): job off + setting off: not given, counted, logged; the other cases given; party orders as the
--     reference
--  E. order bookkeeping: task made, party under individual, a dropped order (both sides, logged with the types), no
--     task group (logged), no data; task records as the reference
--  F. order path: solved after a restart (time bucket, restarts), exhausted, destination gone, stopped while
--     searching, stopped in the back-off wait; a search that is not an order's (no record, another spot) not counted
--     and its callbacks handed on as they are; think outputs / rejects as the reference
--  G. order spot reach: connected at once, waiting + ended unconnected, waiting + connected later; think outputs as
--     the reference
--  H. a changed function (each pinned span) stands down that piece only, with its "NOT applied (" line
--  I. the 5-min reports
-- Usage: luarun.exe <lua dll> combat_probe_test.lua <stock stonehearth dir> <ACE dir> <stonehearth_expanded_bugfix_server.lua>
--          <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): kite_no_blocked, kite_drops_result, kite_no_arrival, party_no_pass, order_existing_as_made,
--   path_no_restart, path_swallows_solved, path_ignores_span, bugfix_default_on, ace_default_on, reach_no_wait,
--   stop_no_reason, stop_switched_missed, stop_cd_cleanup, stop_shared_ignored, stop_no_step_always, attack_drops_result,
--   attack_window_wide, grid_no_round, grid_default_off, grid_same_block_rounds, grid_ignores_span, grid_drops_result,
--   grid_to_int
--  K. (2026-12-04) PATCH 114 kite_path_grid_ace, on by default: ACE's direct-path rule between whole blocks (an off-grid
--     archer gets ACE's own destination for the rounded locations; off / the other mod / on-grid / same block / no path / long
--     path / with the probe)
-- (C2, 2026-12-04: why a kite run stopped early - unit gone, target gone, no target, target switched, attack ready /
--  not ready from the saved cooldowns read-only, no step taken, game seconds per run; an attack begun within 2 s after an
--  early stop through the pass-through AttackRanged:run wrapper)
local K, A, BF_PATH, EA_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC, EA_SRC = read(BF_PATH), read(EA_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   kite_no_blocked = { 'ea', "      elseif reached_end then\n         note('blocked')", "      elseif false then\n         note('blocked')" },
   kite_drops_result = { 'ea', "      if not ok then cp_error(err) end\n      return ...\n   end\n   KITE._choose_destination", "      if not ok then cp_error(err) end\n      return nil\n   end\n   KITE._choose_destination" },
   kite_no_arrival = { 'ea', "loc:distance_to(dest) <= 1 then", "loc:distance_to(dest) < 0 then" },
   party_no_pass = { 'ea', "      passed = true\n      return stock_issue(...)", "      return stock_issue(...)" },
   order_existing_as_made = { 'bf', "      if pre.existing then\n         local old = pre.existing.data", "      if false then\n         local old = pre.existing.data" },
   path_no_restart = { 'bf', "      if st.starts > 1 then st.restarts = st.restarts + 1 end\n", "" },
   path_swallows_solved = { 'bf', "            return solved_cb(...)", "            return nil" },
   path_ignores_span = { 'bf', "         or not same_span(FPE._start_pathfinder, FPE_BACKOFF_FILE, 59, 114) then\n      return 'FindPathToEntity is not the stock one (", "         then\n      return 'FindPathToEntity is not the stock one (" },
   bugfix_default_on = { 'bf', "config('combat_order_probe', false) ~= true", "config('combat_order_probe', true) ~= true" },
   ace_default_on = { 'ea', "opted_in('stonehearth_expanded_combat_probe', 0)", "opted_in('stonehearth_expanded_combat_probe', 1)" },
   reach_no_wait = { 'bf', "      if self._guard == nil then                               -- stock :13-16: connected, think output at once", "      if true then" },
   stop_no_reason = { 'ea', "         both(early_reason(entity, rec.target, t))", "         both('unread')" },
   stop_switched_missed = { 'ea', "      elseif primary ~= target then\n         return 'switched'", "      elseif false then\n         return 'switched'" },
   stop_cd_cleanup = { 'ea', "      local e = name ~= nil and cds[name] or nil\n", "      local e = name ~= nil and cds[name] or nil\n      if type(e) == 'number' and t >= e then cds[name] = nil end\n" },
   stop_shared_ignored = { 'ea', "               if not cd_on(cds, info.name, t) and not cd_on(cds, info.shared_cooldown_name, t) then", "               if not cd_on(cds, info.name, t) then" },
   stop_no_step_always = { 'ea', "         if loc and rec.from and loc == rec.from then", "         if loc then" },
   attack_drops_result = { 'ea', "         return ar_run(self, ai, entity, args, ...)", "         ar_run(self, ai, entity, args, ...)" },
   attack_window_wide = { 'ea', "            if radiant.gamestate.now() - at <= CP_ATTACK_AFTER_MS then", "            if radiant.gamestate.now() - at <= CP_ATTACK_AFTER_MS * 10 then" },
   grid_no_round = { 'ea', "            el, tl = ei, ti\n", "" },
   grid_default_off = { 'ea', "opted_in('stonehearth_expanded_kite_path_grid_ace', 1)", "opted_in('stonehearth_expanded_kite_path_grid_ace', 0)" },
   grid_same_block_rounds = { 'ea', "         if ei == ti then\n            KG.same_block", "         if false then\n            KG.same_block" },
   grid_ignores_span = { 'ea', "   if not (think_ok and choose_ok) then", "   if false then" },
   grid_drops_result = { 'ea', "      return choose(self, entity, target, el, tl, weapon_range, ...)", "      choose(self, entity, target, el, tl, weapon_range, ...)" },
   grid_to_int = { 'ea', "      local ei = el ~= nil and grid_of(entity) or nil\n      local ti = tl ~= nil and grid_of(target) or nil",
                   "      local ei = el ~= nil and el:to_int() or nil\n      local ti = tl ~= nil and tl:to_int() or nil" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   if m[1] == 'bf' then BF_SRC, n = BF_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%')))
   else EA_SRC, n = EA_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%'))) end
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: x y z, + - * ==, length_squared, normalize (in place), to_int, distance_to)
local PM = {}
local P3
PM.__index = {
   length_squared = function(p) return p.x * p.x + p.y * p.y + p.z * p.z end,
   normalize = function(p) local l = math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z); if l > 0 then p.x, p.y, p.z = p.x / l, p.y / l, p.z / l end return p end,
   -- the game's to_int cuts the fraction off (run 20261204_105802: 14.72 -> 14, 670.84 -> 670); get_world_grid_location
   -- below rounds to the nearest block (where the direct path finder's paths end: 26.74 -> 27)
   to_int = function(p) local function t(v) return v < 0 and math.ceil(v) or math.floor(v) end return P3(t(p.x), t(p.y), t(p.z)) end,
   distance_to = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
}
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return P3(a.x * b, a.y * b, a.z * b) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({}, { __call = function(_, x, y, z) return P3(x, y, z) end })

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end

local function lines_of(path) local t = {}; for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; return t end
-- the given spans of a file at their own line numbers; line 1 = header (the locals the spans use); bump: one extra
-- line after that line number (a changed function)
local function at_lines(path, chunkname, header, spans, ret, bump)
   local src = lines_of(path)
   local out = { header }
   local last = 0
   for _, s in ipairs(spans) do if s[2] > last then last = s[2] end end
   for i = 2, last do out[i] = '' end
   for _, s in ipairs(spans) do for i = s[1], s[2] do out[i] = src[i] end end
   if bump then table.insert(out, bump + 1, '   local _ = nil') end
   out[#out + 1] = 'return ' .. ret
   return assert(loadstring(table.concat(out, '\n'), '@' .. chunkname))()
end
-- a whole file; bump: one extra line after the first line that starts with this text (a changed function); line1: a
-- replacement for line 1; drop_blank: an empty line (its number in the file) taken out, so only the bumped function
-- moves its end and every later function keeps its lines
local function load_file(path, chunkname, bump, line1, drop_blank)
   local src = lines_of(path)
   if line1 then src[1] = line1 end
   if drop_blank then assert(src[drop_blank] == '', 'line ' .. drop_blank .. ' is not empty'); table.remove(src, drop_blank) end
   if bump then
      for i, l in ipairs(src) do
         if l:sub(1, #bump) == bump then table.insert(src, i + 1, '   local _ = nil'); break end
      end
   end
   return assert(loadstring(table.concat(src, '\n'), '@' .. chunkname))()
end

local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, now = 100, game_now = 0, next_id = 0, timers = {}, traces = {}, searches = {}, topo = {}, intervals = {},
         tasks_made = {}, friendly = false, direct_path = { len = 3 }, end_mode = 'free', connected = true, setting = true, dp_calls = {} }
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true, comps = {} }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_component(n) return self.comps[n] end
      function e:get_uri() return 'test:' .. kind end
      function e:add_component(n)
         if n == 'stonehearth:pathfinder' then
            if not self.pfc then self.pfc = self.pfc_class(); self.pfc._entity = self end
            return self.pfc
         end
         self.comps[n] = self.comps[n] or {}
         return self.comps[n]
      end
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      return e
   end
   function W.move(e, p)
      e.loc = p
      for _, t in ipairs(W.traces) do if t.entity == e and not t.dead then t.fn() end end
   end
   function W.fire_timers()
      local list = W.timers
      W.timers = {}
      for _, t in ipairs(list) do if not t.dead then t.fn() end end
   end
   _G.class = class
   _G._radiant = {
      csg = { Point3 = Point3 },
      om = { Entity = {} },
      math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end },
      sim = {
         Path = {},
         topology = { are_connected = function() return W.connected end, are_strictly_connected = function() return W.connected end,
                      on_topology_processed = function(_, fn) local g = { fn = fn }; W.topo[#W.topo + 1] = g; function g:destroy() self.dead = true end; return g end },
         create_direct_path_finder = function()
            local f = {}
            for _, n in ipairs({ 'set_allow_incomplete_path', 'set_reversible_path' }) do f[n] = function(s) return s end end
            function f:set_start_location(p) self.from = p; return self end
            function f:set_end_location(p) self.to = p; return self end
            function f:get_path()
               W.dp_calls[#W.dp_calls + 1] = { from = self.from, to = self.to }
               if not W.direct_path then return nil end
               -- dp_off_grid: the game's finder with incomplete paths off finds no path to or from a point off the
               -- whole-block grid (runs\_kite\20261204_103622: 1264 of 1264 such checks; K)
               local function off(p) return p ~= nil and (p.x ~= math.floor(p.x) or p.z ~= math.floor(p.z)) end
               if W.dp_off_grid and (off(self.from) or off(self.to)) then return nil end
               return { get_path_length = function() return W.direct_path.len end }
            end
            return f
         end,
      },
   }
   local logger = {}
   for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do logger[n] = function() return logger end end
   _G.radiant = {
      class = class,
      mixin = function() end,
      lib = { Destructor = {} },
      log = { create_logger = function() return logger end, write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(key, d)
                  local short = key:gsub('^mods%.stonehearth_expanded_bugfix%.', ''):gsub('^mods%.stonehearth%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end,
               is_a = function(v, cls) return cls == Point3 and getmetatable(v) == PM end,
               is_string = function(v) return type(v) == 'string' end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    if ev == 'stonehearth_ace:server:required_loaded' then W.ea_required_loaded = function() (b or a)(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger_async = function() end, trigger = function() end },
      get_realtime = function() return W.now end,
      set_realtime_timer = function(_, _, fn) local t = { fn = fn }; W.timers[#W.timers + 1] = t; function t:destroy() self.dead = true end; return t end,
      set_realtime_interval = function(name, ms, fn) W.intervals[#W.intervals + 1] = { name = name, fn = fn }; return { destroy = function() end } end,
      gamestate = { set_timer = function() return { destroy = function() end } end, set_interval = function() return { destroy = function() end } end, now = function() return W.game_now end },
      entities = {
         get_world_location = function(e) return e.loc end,
         get_world_grid_location = function(e) return e.loc and P3(math.floor(e.loc.x + 0.5), math.floor(e.loc.y + 0.5), math.floor(e.loc.z + 0.5)) end,
         trace_grid_location = function(e)
            return { on_changed = function(_, fn) local t = { entity = e, fn = fn }; W.traces[#W.traces + 1] = t; return { destroy = function() t.dead = true end } end }
         end,
         get_player_id = function() return 'player_1' end,
         exists_in_world = function(e) return e.loc ~= nil end,
      },
      terrain = { get_direct_path_end_point = function(from, to) if W.end_mode == 'blocked' then return from end return to end },
      effects = { run_effect = function() return { set_finished_cb = function() end, stop = function() end } end },
      mods = { load_script = function(p) local v = W.scripts[p]; if v == nil then error('not stubbed ' .. p) end return v end,
               require = function(p) return W.modules[p] end },
   }
   W.orig_end_point = radiant.terrain.get_direct_path_end_point
   _G.stonehearth = {
      constants = { building = { building_status = { NONE = 0, PLANNING = 1, BUILDING = 2, PAUSED = 3, FINISHED = 4 } },
                    sleep = { MIN_SLEEPINESS_TO_SLEEP_ON_GROUND = 30, MAX_SLEEPINESS = 100 },
                    construction = { NO_MATERIAL = 'none' }, effects = {}, effect_times = {} },
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end, reconsider_entity = function() end,
             PREV = setmetatable({}, { __index = function(_, k) return 'PREV.' .. k end }) },
      player = { are_entities_friendly = function() return W.friendly end, are_entities_hostile = function() return not W.friendly end },
      combat = { get_main_weapon = function(_, e) return e.weapon end, get_weapon_range = function(_, e, w) return w.range end },
      client_state = { get_client_gameplay_setting = function(_, pid, mod, key, d) return W.setting end },
      calendar = { parse_duration = function() return 1000 end, get_elapsed_time = function() return 0 end },
      catalog = { is_item = function() return true end },
   }
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   _G.__T = {}
   -- ACE's kite (the patched copy and the reference)
   local kite_path = A .. '/ai/actions/combat/combat_idle_kite_action.lua'
   local kite_chunk = 'stonehearth_ace/ai/actions/combat/combat_idle_kite_action.lua'
   W.kite_factory = load_file(kite_path, kite_chunk, opts.changed_kite and 'function CombatIdleKite:_choose_destination' or nil)
   W.KITE = W.kite_factory._base_action
   if opts.pre_kite then opts.pre_kite(W.KITE) end
   W.kite_orig = { start_thinking = W.KITE.start_thinking, _choose_destination = W.KITE._choose_destination }
   W.KITE_REF = load_file(kite_path, kite_chunk)._base_action
   -- stock combat orders (the patched copy and the reference), ACE's monkey patch mixed in for an ACE game
   __T.CombatCommands = assert(loadstring(read(K .. '/lib/combat_commands/combat_commands_lib.lua'), '@stonehearth/lib/combat_commands/combat_commands_lib.lua'))()
   local cscs_header = "local CombatServerCommandsService = {}; CombatServerCommandsService.__index = CombatServerCommandsService; local Point3 = _radiant.csg.Point3; local Entity = _radiant.om.Entity; local CombatCommands = __T.CombatCommands; local INDIVIDUAL, PARTY = 'individual', 'party'; local log = radiant.log.create_logger('combat_server_commands')"
   local cscs_path, cscs_chunk = K .. '/services/server/combat_server_commands/combat_server_commands_service.lua', 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
   local function cscs(bump)
      local C = at_lines(cscs_path, cscs_chunk, cscs_header, { { 171, 256 }, { 351, 367 }, { 718, 735 } }, 'CombatServerCommandsService', bump)
      C._abort_previous_command = function() end
      C._remove_marker = function() end
      if opts.ace then
         __T.CSCS = C
         local Ace = load_file(A .. '/monkey_patches/ace_combat_server_commands_service.lua', 'stonehearth_ace/monkey_patches/ace_combat_server_commands_service.lua',
                               opts.changed_ace_cscs and 'function AceCombatServerCommandsService:_issue_individual_party_command' or nil,
                               'local CombatServerCommandsService = __T.CSCS')
         for k, v in pairs(Ace) do if type(v) == 'function' and k:sub(1, 2) ~= '__' then C[k] = v end end
      end
      return C
   end
   W.CSCS = cscs(opts.changed_issue and 171 or nil)
   W.cscs_orig = { issue = W.CSCS._issue_command_to_unit, party = W.CSCS._issue_individual_party_command }
   W.CSCS_REF = cscs()
   local function service(C) return setmetatable({ _tasks_by_entity = {}, _sv = { individual_commands = {}, party_commands = {} },
                                                   __saved_variables = { mark_changed = function() end }, _enable_new_combat_orders = false }, C) end
   W.svc, W.svc_ref = service(W.CSCS), service(W.CSCS_REF)
   stonehearth.combat_server_commands = W.svc
   -- the path search: FindPathToEntity, PathFinderComponent (with a mock AStarSearch), WaitUntilReachable
   local AStar = class()
   function AStar:__init(entity) self.entity = entity end
   function AStar:add_destination(item, s, e) W.searches[#W.searches + 1] = { entity = self.entity, item = item, solved = s, exhausted = e } end
   function AStar:remove_destination(id, s, e) for _, r in ipairs(W.searches) do if r.solved == s and r.exhausted == e then r.removed = true end end end
   __T.AStarSearch = AStar
   local pfc_path, pfc_chunk = K .. '/components/pathfinder/pathfinder_component.lua', 'stonehearth/components/pathfinder/pathfinder_component.lua'
   W.PFC = at_lines(pfc_path, pfc_chunk, 'local AStarSearch = __T.AStarSearch', { { 8, 12 }, { 16, 43 }, { 78, 141 } }, 'PathFinderComponent', opts.changed_pfc and 127 or nil)
   W.pfc_orig = W.PFC.find_path_to_entity
   W.PFC_REF = at_lines(pfc_path, pfc_chunk, 'local AStarSearch = __T.AStarSearch', { { 8, 12 }, { 16, 43 }, { 78, 141 } }, 'PathFinderComponent')
   local fpe_path, fpe_chunk = K .. '/ai/actions/find_path_to_entity.lua', 'stonehearth/ai/actions/find_path_to_entity.lua'
   W.FPE = load_file(fpe_path, fpe_chunk, opts.changed_fpe and 'function FindPathToEntity:_start_pathfinder' or nil, nil, opts.changed_fpe and 115 or nil)
   W.fpe_orig = { start_thinking = W.FPE.start_thinking, stop_thinking = W.FPE.stop_thinking, _start_pathfinder = W.FPE._start_pathfinder }
   W.FPE_REF = load_file(fpe_path, fpe_chunk)
   local wur_path, wur_chunk = K .. '/ai/actions/wait_until_reachable.lua', 'stonehearth/ai/actions/wait_until_reachable.lua'
   W.WUR = load_file(wur_path, wur_chunk, opts.changed_wur and 'function WaitUntilReachable:start_thinking' or nil)
   W.wur_orig = { start_thinking = W.WUR.start_thinking, stop_thinking = W.WUR.stop_thinking }
   W.WUR_REF = load_file(wur_path, wur_chunk)
   -- stock AttackRanged (a stand-in: the probe only wraps its run pass-through; records its calls, returns 3 values)
   W.AR = class()
   W.ar_calls = {}
   function W.AR:run(ai, entity, args, ...) W.ar_calls[#W.ar_calls + 1] = { self = self, ai = ai, entity = entity, args = args, n = select('#', ...), extra = (...) }; return 'r1', nil, 'r3' end
   function W.AR:stop() end
   W.ar_orig_run = W.AR.run
   if opts.real_ar then                                         -- (J: the real stock file, so kite_finish's pins hold)
      W.AR = load_file(K .. '/ai/actions/combat/attack_ranged_action.lua', 'stonehearth/ai/actions/combat/attack_ranged_action.lua')
      W.ar_orig_run = W.AR.run
   end
   W.scripts = { ['stonehearth:actions:combat:idle:kite'] = W.kite_factory, ['stonehearth/ai/actions/combat/combat_idle_kite_action.lua'] = W.kite_factory,
                 ['stonehearth/ai/actions/find_path_to_entity.lua'] = W.FPE, ['stonehearth/ai/actions/wait_until_reachable.lua'] = W.WUR,
                 ['stonehearth/ai/actions/combat/attack_ranged_action.lua'] = (not opts.no_attack_ranged) and W.AR or nil }
   W.modules = { ['stonehearth.services.server.combat_server_commands.combat_server_commands_service'] = W.CSCS,
                 ['stonehearth.components.pathfinder.pathfinder_component'] = W.PFC }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace then
      assert(loadstring(EA_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   end
   if opts.ace_first then W.ea_required_loaded() end
   W.bf_required_loaded()
   if opts.ace and not opts.ace_first then W.ea_required_loaded() end
   _G.aoc = nil
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function nres(...) return select('#', ...), ... end
local ON = { stonehearth_expanded_combat_probe = 1, combat_order_probe = true }
local function on_cfg(extra) local t = {}; for k, v in pairs(ON) do t[k] = v end; for k, v in pairs(extra or {}) do t[k] = v end; return t end
local PIECES_ACE = { 'combat_probe_kite', 'combat_probe_party_skip' }
local PIECES_BF = { 'combat_order_probe', 'combat_order_probe_path', 'combat_order_probe_reach' }

-- A ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'ACE game', opts = { ace = true } }, { what = 'stock game', opts = {} } }) do
   world(case.opts)
   for _, p in ipairs(PIECES_BF) do expect(has(p .. ': NOT applied (off (diagnostic, opt-in: mods.stonehearth_expanded_bugfix.combat_order_probe = true'), 'A: ' .. case.what .. ': ' .. p .. ' off by default') end
   if case.opts.ace then
      for _, p in ipairs(PIECES_ACE) do expect(has(p .. ': NOT applied (off (diagnostic, opt-in: mods.stonehearth.stonehearth_expanded_combat_probe = 1)'), 'A: ACE game: ' .. p .. ' off by default') end
      local kg = stonehearth_expanded_ace._kite_path_grid
      expect(W.KITE.start_thinking == W.kite_orig.start_thinking and kg.fn ~= nil and W.KITE._choose_destination == kg.fn,
             'A: ACE game: the kite is not wrapped by the probe (only PATCH 114, on by default, wraps _choose_destination)')
      expect(rawget(W.KITE, 'start') == nil and rawget(W.KITE, 'stop') == nil, 'A: ACE game: no start / stop added to the kite')
      expect(W.AR.run == W.ar_orig_run, 'A: ACE game: AttackRanged:run not wrapped')
      expect(radiant.terrain.get_direct_path_end_point == W.orig_end_point, 'A: ACE game: radiant.terrain untouched')
      expect(W.CSCS._issue_individual_party_command == W.cscs_orig.party, 'A: ACE game: ACE\'s party command not wrapped')
   end
   expect(W.CSCS._issue_command_to_unit == W.cscs_orig.issue, 'A: ' .. case.what .. ': _issue_command_to_unit not wrapped')
   expect(W.FPE._start_pathfinder == W.fpe_orig._start_pathfinder, 'A: ' .. case.what .. ': _start_pathfinder not wrapped')
   local bo = stonehearth_expanded_bugfix._path_backoff_fns
   expect(bo and W.FPE.start_thinking == bo.start_thinking and W.FPE.stop_thinking == bo.stop_thinking, 'A: ' .. case.what .. ': FindPathToEntity start / stop are path_backoff_per_target\'s only')
   expect(W.PFC.find_path_to_entity == W.pfc_orig, 'A: ' .. case.what .. ': PathFinderComponent not wrapped')
   expect(W.WUR.start_thinking == W.wur_orig.start_thinking and W.WUR.stop_thinking == W.wur_orig.stop_thinking, 'A: ' .. case.what .. ': WaitUntilReachable not wrapped')
   local probe_timers = 0
   for _, t in ipairs(W.intervals) do if t.name:find('combat', 1, true) then probe_timers = probe_timers + 1 end end
   expect(probe_timers == 0, 'A: ' .. case.what .. ': no report timer')
end
world({ ace = true, other_mod = true, cfg = on_cfg() })
for _, p in ipairs(PIECES_BF) do expect(has(p .. ': NOT applied (another mod is installed)'), 'A: the other mod: ' .. p) end
for _, p in ipairs(PIECES_ACE) do expect(has(p .. ': NOT applied (another mod is installed)'), 'A: the other mod: ' .. p) end

-- B ------------------------------------------------------------------------------------------------------------------
world({ ace = true, cfg = on_cfg() })
for _, p in ipairs(PIECES_BF) do expect(has(p .. ': applied') and has(p .. ': on (diagnostic'), 'B: ACE game: ' .. p .. ' applied') end
for _, p in ipairs(PIECES_ACE) do expect(has(p .. ': applied') and has(p .. ': on (diagnostic'), 'B: ACE game: ' .. p .. ' applied') end
expect(#W.intervals >= 2, 'B: ACE game: the report timers')
world({ cfg = on_cfg() })
for _, p in ipairs(PIECES_BF) do expect(has(p .. ': applied'), 'B: stock game: ' .. p .. ' applied') end
world({ cfg = on_cfg({ path_backoff_per_target = false }) })
expect(has('path_backoff_per_target: NOT applied (off') and has('combat_order_probe_path: applied'), 'B: path_backoff_per_target off: the path probe pins stock\'s start / stop')
world({ ace = true, cfg = on_cfg({ combat_order_probe = 'on' }) })
expect(has('combat_order_probe: applied'), 'B: the switch takes "on"')

-- C: kite ------------------------------------------------------------------------------------------------------------
local function kite_case(setup)
   world({ ace = true, cfg = on_cfg() })
   local unit, target = W.entity('archer', P3(0, 0, 0)), W.entity('goblin', P3(4, 0, 0))
   unit.weapon = { range = 10, is_valid = function() return true end }
   local twin_u, twin_t = W.entity('archer', P3(0, 0, 0)), W.entity('goblin', P3(4, 0, 0))
   twin_u.weapon = unit.weapon
   setup(unit, target, twin_u, twin_t)
   local outs, ref_outs = {}, {}
   local ai = { set_think_output = function(_, o) outs[#outs + 1] = o end }
   local ai_ref = { set_think_output = function(_, o) ref_outs[#ref_outs + 1] = o end }
   local inst, ref = W.KITE(), W.KITE_REF()
   local n = nres(inst:start_thinking(ai, unit, { target = target }))
   local n_ref = nres(ref:start_thinking(ai_ref, twin_u, { target = twin_t }))
   return { inst = inst, unit = unit, outs = outs, ref_outs = ref_outs, n = n, n_ref = n_ref, k = stonehearth_expanded_ace._combat_probe.kite }
end
local REASONS = { 'chosen', 'friendly', 'no_weapon', 'above', 'no_range', 'in_range', 'no_path', 'blocked', 'other' }
local function same_out(a, b)
   if #a ~= #b then return false end
   for i = 1, #a do if not (a[i].location == b[i].location) then return false end end
   return true
end
for _, case in ipairs({
      { what = 'friendly target', want = 'friendly', setup = function() W.friendly = true end },
      { what = 'no weapon', want = 'no_weapon', setup = function(u, t, tu) u.weapon, tu.weapon = nil, nil end },
      { what = 'more than 3 above', want = 'above', setup = function(u, t, tu) u.loc, tu.loc = P3(0, 5, 0), P3(0, 5, 0) end },
      { what = 'weapon range 1', want = 'no_range', setup = function(u, t, tu) u.weapon = { range = 1, is_valid = function() return true end }; tu.weapon = u.weapon end },
      { what = 'already at range-1', want = 'in_range', setup = function(u, t, tu, tt) t.loc, tt.loc = P3(9, 0, 0), P3(9, 0, 0) end },
      { what = 'no direct path', want = 'no_path', setup = function() W.direct_path = nil end },
      { what = 'path longer than the range', want = 'no_path', setup = function() W.direct_path = { len = 30 } end },
      { what = 'blocked end point', want = 'blocked', setup = function() W.end_mode = 'blocked' end },
      { what = 'a destination', want = 'chosen', setup = function() end } }) do
   local r = kite_case(case.setup)
   local w = r.k.win
   expect(w.thinks == 1, 'C: ' .. case.what .. ': one think counted')
   for _, reason in ipairs(REASONS) do
      local want = reason == case.want and 1 or 0
      expect(w[reason] == want, 'C: ' .. case.what .. ': ' .. reason .. ' = ' .. tostring(w[reason]) .. ', want ' .. want)
   end
   expect(same_out(r.outs, r.ref_outs), 'C: ' .. case.what .. ': the think output equals ACE\'s (' .. #r.outs .. ' / ' .. #r.ref_outs .. ')')
   expect(r.n == r.n_ref, 'C: ' .. case.what .. ': the same number of results')
   expect((case.want == 'chosen') == (#r.outs == 1), 'C: ' .. case.what .. ': a think output only with a destination')
end
-- the destination itself: ACE's _choose_destination called directly, wrapped vs reference
do
   local r = kite_case(function() end)
   local unit, target = r.unit, W.entity('goblin', P3(4, 0, 0))
   local a = { nres(W.KITE._choose_destination(W.KITE(), unit, target, P3(0, 0, 0), P3(4, 0, 0), 10)) }
   local b = { nres(W.KITE_REF._choose_destination(W.KITE_REF(), unit, target, P3(0, 0, 0), P3(4, 0, 0), 10)) }
   expect(a[1] == b[1] and a[2] == b[2] and a[2] == P3(-5, 0, 0), '_choose_destination returns what ACE\'s returns (' .. tostring(a[2]) .. ' / ' .. tostring(b[2]) .. ')')
   W.direct_path = nil
   a = { nres(W.KITE._choose_destination(W.KITE(), unit, target, P3(0, 0, 0), P3(4, 0, 0), 10)) }
   b = { nres(W.KITE_REF._choose_destination(W.KITE_REF(), unit, target, P3(0, 0, 0), P3(4, 0, 0), 10)) }
   expect(a[1] == b[1] and a[2] == nil and b[2] == nil, 'C: _choose_destination returns nil as ACE\'s does')
end
-- runs
do
   local r = kite_case(function() end)
   local dest = r.outs[1] and r.outs[1].location or P3(-5, 0, 0)
   r.inst:start(nil, r.unit, {})
   W.move(r.unit, dest)
   r.inst:stop(nil, r.unit, {})
   r.inst:start(nil, r.unit, {})
   W.move(r.unit, P3(1, 0, 0))
   r.inst:stop(nil, r.unit, {})
   r.inst:stop(nil, r.unit, {})                               -- a stop without a start
   local w = r.k.win
   expect(w.runs == 2 and w.arrived == 1 and w.early == 1, 'C: runs: started 2, arrived 1, stopped early 1 (' .. w.runs .. ', ' .. w.arrived .. ', ' .. w.early .. ')')
   local f = W.kite_factory
   expect(f._base_action == W.KITE and type(W.KITE.start) == 'function' and type(W.KITE.stop) == 'function', 'C: the compound\'s base action has the counting start / stop')
   local n1 = nres(r.inst:start(nil, r.unit, {}))
   expect(n1 == 0, 'C: the added start returns nothing')
end

-- C2: why a kite run stopped early ---------------------------------------------------------------------------------
-- a run from (0,0,0) towards the chosen destination (-5,0,0), started at game time 1000 and stopped at 4000 at (1,0,0)
-- (moved, not arrived); setup(unit, target, combat state, opts) changes the world before the stop
local STOPS = { 'unit_gone', 'gone', 'no_target', 'switched', 'ready', 'not_ready', 'unread' }
local function stop_case(setup)
   local r = kite_case(function() end)
   local unit, target = r.unit, W.entity('goblin', P3(4, 0, 0))
   local cs = { _sv = { cooldowns = {} }, _combat_actions = { ['stonehearth:combat:ranged_attacks'] = { { name = 'shot' } } }, primary = target }
   function cs:get_primary_target() return self.primary end
   unit.comps['stonehearth:combat_state'] = cs
   W.game_now = 1000
   r.inst:start(nil, unit, { target = target })
   W.game_now = 4000
   local opts = {}
   setup(unit, target, cs, opts)
   if not opts.stay then W.move(unit, P3(1, 0, 0)) end
   r.inst:stop(nil, unit, { target = target })
   return r.k, cs, unit, target, r
end
for _, case in ipairs({
      { what = 'the unit died', want = 'unit_gone', setup = function(u) u.valid = false end },
      { what = 'the target is gone', want = 'gone', setup = function(u, t) t.valid = false end },
      { what = 'no primary target', want = 'no_target', setup = function(u, t, cs) cs.primary = nil end },
      { what = 'another primary target', want = 'switched', setup = function(u, t, cs) cs.primary = W.entity('goblin', P3(6, 0, 0)) end },
      { what = 'every cooldown over', want = 'ready', setup = function() end },
      { what = 'global recovery running', want = 'not_ready', setup = function(u, t, cs) cs._sv.cooldowns.global_attack_recovery = 4500 end },
      { what = 'global recovery ended at the stop', want = 'ready', setup = function(u, t, cs) cs._sv.cooldowns.global_attack_recovery = 4000 end },
      { what = 'the attack\'s own cooldown running', want = 'not_ready', setup = function(u, t, cs) cs._sv.cooldowns.shot = 5000 end },
      { what = 'the attack\'s shared cooldown running', want = 'not_ready', setup = function(u, t, cs)
           cs._combat_actions['stonehearth:combat:ranged_attacks'][1].shared_cooldown_name = 'bow'; cs._sv.cooldowns.bow = 5000 end },
      { what = 'one of two attacks off cooldown', want = 'ready', setup = function(u, t, cs)
           table.insert(cs._combat_actions['stonehearth:combat:ranged_attacks'], { name = 'volley' }); cs._sv.cooldowns.shot = 5000 end },
      { what = 'no ranged list: the melee list', want = 'not_ready', setup = function(u, t, cs)
           cs._combat_actions = { ['stonehearth:combat:ranged_attacks'] = {}, ['stonehearth:combat:melee_attacks'] = { { name = 'jab' } } }; cs._sv.cooldowns.jab = 4100 end },
      { what = 'no attack list compiled', want = 'ready', setup = function(u, t, cs) cs._combat_actions = {} end },
      { what = 'no saved cooldowns', want = 'unread', setup = function(u, t, cs) cs._sv = nil end },
      { what = 'no combat state', want = 'unread', setup = function(u) u.comps['stonehearth:combat_state'] = nil end } }) do
   local k = stop_case(case.setup)
   expect(k.win.runs == 1 and k.win.early == 1 and k.win.arrived == 0, 'C2: ' .. case.what .. ': one run, stopped early')
   for _, s in ipairs(STOPS) do
      local want = s == case.want and 1 or 0
      expect(k.win[s] == want and k.tot[s] == want, 'C2: ' .. case.what .. ': ' .. s .. ' = ' .. tostring(k.win[s]) .. ' / ' .. tostring(k.tot[s]) .. ', want ' .. want)
   end
   expect(k.win.early_ms == 3000, 'C2: ' .. case.what .. ': 3 game seconds counted for the early run (' .. tostring(k.win.early_ms) .. ')')
   expect(k.win.no_step == 0, 'C2: ' .. case.what .. ': moved, so no "no step taken"')
end
do   -- read-only: an expired cooldown counts as over and stays in the saved table (no clean-up), nothing added
   local k, cs = stop_case(function(u, t, c) c._sv.cooldowns.shot = 3999; c._sv.cooldowns.global_attack_recovery = 2000 end)
   expect(k.win.ready == 1, 'C2: expired cooldowns count as over')
   expect(cs._sv.cooldowns.shot == 3999 and cs._sv.cooldowns.global_attack_recovery == 2000, 'C2: the saved cooldowns are not cleaned up (read-only)')
   local n = 0; for _ in pairs(cs._sv.cooldowns) do n = n + 1 end
   expect(n == 2, 'C2: nothing added to the saved cooldowns (' .. n .. ')')
end
do   -- no step taken
   local k = stop_case(function(u, t, cs, o) o.stay = true end)
   expect(k.win.no_step == 1 and k.tot.no_step == 1 and k.win.ready == 1, 'C2: stopped where it started: no step taken')
end
do   -- arrived: no stop reason, its game seconds counted apart
   local r = kite_case(function() end)
   local target = W.entity('goblin', P3(4, 0, 0))
   W.game_now = 1000
   r.inst:start(nil, r.unit, { target = target })
   W.game_now = 3000
   W.move(r.unit, r.outs[1] and r.outs[1].location or P3(-5, 0, 0))
   r.inst:stop(nil, r.unit, { target = target })
   local w = r.k.win
   expect(w.arrived == 1 and w.early == 0 and w.arrived_ms == 2000 and w.early_ms == 0, 'C2: arrived: 2 game seconds, no early run')
   local any = 0; for _, s in ipairs(STOPS) do any = any + w[s] end
   expect(any == 0, 'C2: arrived: no stop reason counted')
   expect(next(r.k.early_at) == nil, 'C2: arrived: no early stop noted for the attack check')
end
do   -- an attack begun within 2 s after an early stop (AttackRanged:run, pass-through)
   local k, cs, unit, target, r = stop_case(function() end)       -- early stop at 4000
   expect(W.AR.run ~= W.ar_orig_run and k.attack_hooked, 'C2: AttackRanged:run wrapped while the probe is on')
   local inst, args = W.AR(), { target = target }
   W.game_now = 5500
   local res = { nres(W.AR.run(inst, 'AI', unit, args, 'extra')) }
   local call = W.ar_calls[#W.ar_calls]
   expect(res[1] == 3 and res[2] == 'r1' and res[3] == nil and res[4] == 'r3', 'C2: AttackRanged:run returns its own results (' .. tostring(res[1]) .. ')')
   expect(call and call.self == inst and call.ai == 'AI' and call.entity == unit and call.args == args and call.n == 1 and call.extra == 'extra',
          'C2: AttackRanged:run gets the same arguments')
   expect(k.win.attack_after == 1 and k.tot.attack_after == 1, 'C2: an attack 1.5 s after the early stop counted')
   W.AR.run(inst, 'AI', unit, args)
   expect(k.win.attack_after == 1, 'C2: the next attack is not counted again')
   -- too late: a second early stop at 4000, the attack at 6500 (2.5 s)
   local k2, _, unit2, target2 = stop_case(function() end)
   W.game_now = 6500
   W.AR.run(W.AR(), 'AI', unit2, { target = target2 })
   expect(k2.win.attack_after == 0, 'C2: an attack 2.5 s after the early stop not counted')
   -- another unit's attack: not counted
   local k3 = stop_case(function() end)
   W.game_now = 4500
   W.AR.run(W.AR(), 'AI', W.entity('archer', P3(9, 0, 0)), {})
   expect(k3.win.attack_after == 0, 'C2: another unit\'s attack not counted')
end
do   -- no AttackRanged: the rest of the probe still on, the report says n/a
   world({ ace = true, cfg = on_cfg(), no_attack_ranged = true })
   expect(has('combat_probe_kite: applied') and not stonehearth_expanded_ace._combat_probe.kite.attack_hooked, 'C2: without AttackRanged the kite probe still applies')
   W.now = W.now + 301
   for _, t in ipairs(W.intervals) do if t.name:find('combat', 1, true) then t.fn() end end
   expect(has('an attack begun within 2 s of an early stop n/a (AttackRanged:run not wrapped)'), 'C2: the report says n/a without AttackRanged')
end

-- D: party skip ----------------------------------------------------------------------------------------------------
local function party_case(job_on, setting)
   world({ ace = true, cfg = on_cfg() })
   W.setting = setting
   local function member(svc_groups)
      local m = W.entity('soldier', P3(0, 0, 0))
      m.job_on = job_on
      m.comps['stonehearth:work_order'] = { is_work_order_enabled = function(_, k) return m.job_on end }
      m.comps['stonehearth:ai'] = { has_task_group = function() return true end,
                                    get_task_group = function() return { create_task = function(_, name, args) W.tasks_made[#W.tasks_made + 1] = name
                                       local t = {}; function t:once() return t end; function t:notify_completed() return t end; function t:start() return t end; return t end } end }
      return m
   end
   local m, m2 = member(), member()
   local party = W.entity('party', nil)
   local pc = { get_desired_member_location = function(_, p, mem) return P3(p.x + 1, p.y, p.z) end }
   local info = { location = { x = 10, y = 0, z = 10 } }
   local n = nres(W.svc:_issue_individual_party_command(m, party, pc, info, 'stonehearth:move_party_unit_to_location'))
   local n_ref = nres(W.svc_ref:_issue_individual_party_command(m2, party, pc, info, 'stonehearth:move_party_unit_to_location'))
   return { p = stonehearth_expanded_ace._combat_probe.party, given = W.svc._sv.party_commands[m.id] ~= nil, given_ref = W.svc_ref._sv.party_commands[m2.id] ~= nil, n = n, n_ref = n_ref }
end
for _, case in ipairs({ { what = 'job off, setting off', job = false, setting = false, skipped = true },
                        { what = 'job on, setting off', job = true, setting = false, skipped = false },
                        { what = 'job off, setting on', job = false, setting = true, skipped = false } }) do
   local r = party_case(case.job, case.setting)
   expect(r.given == (not case.skipped) and r.given == r.given_ref, 'D: ' .. case.what .. ': the party order as ACE gives it')
   expect(r.n == r.n_ref, 'D: ' .. case.what .. ': the same number of results')
   expect(r.p.win.skipped == (case.skipped and 1 or 0) and r.p.win.issued == (case.skipped and 0 or 1), 'D: ' .. case.what .. ': counted ('
          .. r.p.win.issued .. ' given, ' .. r.p.win.skipped .. ' not)')
   expect((has('combat_probe: a party order was not given to') ~= nil) == case.skipped, 'D: ' .. case.what .. ': the log line')
end

-- E: order bookkeeping ---------------------------------------------------------------------------------------------
local function unit_with_ai(groups)
   local u = W.entity('soldier', P3(0, 0, 0))
   u.comps['stonehearth:ai'] = { has_task_group = function(_, g) return groups[g] == true end,
                                 get_task_group = function(_, g) return { create_task = function(_, name, args) W.tasks_made[#W.tasks_made + 1] = { unit = u, name = name }
                                    local t = {}; function t:once() return t end; function t:notify_completed() return t end; function t:start() return t end; return t end } end }
   return u
end
local CUC = { ['stonehearth:task_groups:solo:combat_unit_control'] = true }
local function order_case(what, existing, data_fn, want, groups)
   world({ cfg = on_cfg() })
   local u, u2 = unit_with_ai(groups or CUC), unit_with_ai(groups or CUC)
   if existing then
      W.svc._tasks_by_entity[u.id] = { data = existing, task = {} }
      W.svc_ref._tasks_by_entity[u2.id] = { data = existing, task = {} }
   end
   local d, d2 = data_fn(u), data_fn(u2)
   local n = nres(W.svc:_issue_command_to_unit(d))
   local made = #W.tasks_made
   local n_ref = nres(W.svc_ref:_issue_command_to_unit(d2))
   local made_ref = #W.tasks_made - made
   local c = stonehearth_expanded_bugfix._combat_order_probe.commands.win
   for _, k in ipairs({ 'created', 'under_individual', 'dropped', 'no_group', 'no_data' }) do
      local w = want[k] or 0
      expect(c[k] == w, 'E: ' .. what .. ': ' .. k .. ' = ' .. c[k] .. ', want ' .. w)
   end
   expect(made == made_ref and n == n_ref, 'E: ' .. what .. ': tasks made as stock (' .. made .. ' / ' .. made_ref .. ')')
   local rec, rec_ref = u and W.svc._tasks_by_entity[u.id], u2 and W.svc_ref._tasks_by_entity[u2.id]
   expect((rec == nil) == (rec_ref == nil) and (rec == nil or rec.data == d) == (rec_ref == nil or rec_ref.data == d2), 'E: ' .. what .. ': the task record as stock\'s')
   return c
end
local function move(u) return { entity = u, target = P3(10, 0, 10), command_type = 'stonehearth:move_unit_to_location' } end
local function party_move(u) return { entity = u, target = P3(10, 0, 10), command_type = 'stonehearth:move_party_unit_to_location', party = {} } end
order_case('a new order', nil, move, { created = 1 })
order_case('a party order under an individual one', { command_type = 'stonehearth:move_unit_to_location', target = P3(1, 0, 1) }, party_move, { under_individual = 1 })
local c = order_case('a party order over a party one', { command_type = 'stonehearth:party_unit_attack_location', target = P3(1, 0, 1), party = {} }, party_move, { dropped = 1 })
expect(c.pairs['stonehearth:party_unit_attack_location (party) -> stonehearth:move_party_unit_to_location (party)'] == 1, 'E: the dropped order\'s types are tallied')
expect(has('combat_order_probe: an order made no task: soldier') and has('the new order (stonehearth:move_party_unit_to_location (party)) was dropped (dropped #1)'), 'E: the dropped order is logged')
order_case('an individual order over an individual one', { command_type = 'stonehearth:unit_hold_location', target = P3(1, 0, 1) }, move, { dropped = 1 })
order_case('no task group', nil, move, { no_group = 1 }, {})
expect(has('combat_order_probe: an order made no task: soldier') and has('has no task group for it (stonehearth:move_unit_to_location (individual)) (no_task_group #1)'), 'E: no task group is logged')
order_case('no data', nil, function() return nil end, { no_data = 1 })
order_case('no target', nil, function(u) return { entity = u, command_type = 'stonehearth:move_unit_to_location' } end, { no_data = 1 })

-- F: order path ----------------------------------------------------------------------------------------------------
local PATH = setmetatable({ get_start_point = function() return P3(0, 0, 0) end }, { __tostring = function() return 'path' end })
-- one search on a FindPathToEntity class: `steps(ctx)` drives it; returns the think outputs / rejects
local function path_run(cls, pfc_cls, order, steps, opts)
   opts = opts or {}
   local u = W.entity('soldier', P3(0, 0, 0))
   u.pfc_class = pfc_cls
   local dest = W.entity('proxy', opts.dest_at or P3(10, 0, 10))
   if order then
      W.svc._tasks_by_entity[u.id] = { data = { entity = u, command_type = 'stonehearth:move_unit_to_location', target = opts.target or P3(10, 0, 10) } }
   end
   local rec = { outs = {}, rejects = 0 }
   local ai = { CURRENT = { location = P3(0, 0, 0), location_changed = false } }
   function ai:set_debug_progress() end
   function ai:set_think_output(o) rec.outs[#rec.outs + 1] = o end
   function ai:clear_think_output() rec.outs[#rec.outs + 1] = 'clear' end
   function ai:reject() rec.rejects = rec.rejects + 1 end
   local f = cls()
   local function my_searches() local t = {}; for _, s in ipairs(W.searches) do if s.entity == u and not s.removed then t[#t + 1] = s end end return t end
   steps({ f = f, ai = ai, u = u, dest = dest, args = { destination = dest }, searches = my_searches })
   return rec
end
local function same_rec(a, b)
   if a.rejects ~= b.rejects or #a.outs ~= #b.outs then return false end
   for i = 1, #a.outs do
      local x, y = a.outs[i], b.outs[i]
      if type(x) == 'table' and type(y) == 'table' then if x.path ~= y.path then return false end elseif x ~= y then return false end
   end
   return true
end
local SCRIPTS = {
   { what = 'solved after a restart', want = 'solved', restarts = 1, steps = function(x)
        x.f:start_thinking(x.ai, x.u, x.args)
        W.fire_timers()
        W.move(x.u, P3(3, 0, 0))                                -- more than 2 cells: stock restarts the search
        W.now = W.now + 2.5
        local s = x.searches()
        assert(#s == 1, 'one live search after the restart')
        s[1].solved(PATH)
        x.f:stop_thinking(x.ai, x.u, x.args)
     end },
   { what = 'exhausted', want = 'exhausted', restarts = 0, steps = function(x)
        x.f:start_thinking(x.ai, x.u, x.args)
        W.fire_timers()
        x.searches()[1].exhausted()
        x.f:stop_thinking(x.ai, x.u, x.args)
     end },
   { what = 'destination gone', want = 'gone', restarts = 0, steps = function(x)
        x.f:start_thinking(x.ai, x.u, x.args)
        x.dest.valid = false
        W.fire_timers()
        x.f:stop_thinking(x.ai, x.u, x.args)
     end },
   { what = 'stopped while searching', want = 'stopped', restarts = 0, steps = function(x)
        x.f:start_thinking(x.ai, x.u, x.args)
        W.fire_timers()
        x.f:stop_thinking(x.ai, x.u, x.args)
     end },
   { what = 'stopped in the back-off wait', want = 'stopped_waiting', restarts = 0, steps = function(x)
        x.f:start_thinking(x.ai, x.u, x.args)
        x.f:stop_thinking(x.ai, x.u, x.args)
     end },
}
local OUTCOMES = { 'solved', 'exhausted', 'gone', 'stopped', 'stopped_waiting' }
for _, sc in ipairs(SCRIPTS) do
   world({ cfg = on_cfg() })
   local rec = path_run(W.FPE, W.PFC, true, sc.steps)
   local ref = path_run(W.FPE_REF, W.PFC_REF, true, sc.steps)
   local w = stonehearth_expanded_bugfix._combat_order_probe.path.win
   expect(w.searches == 1, 'F: ' .. sc.what .. ': one order search (' .. w.searches .. ')')
   for _, o in ipairs(OUTCOMES) do
      local want = o == sc.want and 1 or 0
      expect(w[o] == want, 'F: ' .. sc.what .. ': ' .. o .. ' = ' .. w[o] .. ', want ' .. want)
   end
   expect(w.restarts == sc.restarts, 'F: ' .. sc.what .. ': restarts ' .. w.restarts .. ', want ' .. sc.restarts)
   expect(same_rec(rec, ref), 'F: ' .. sc.what .. ': think outputs / rejects as stock (' .. #rec.outs .. '/' .. rec.rejects .. ' vs ' .. #ref.outs .. '/' .. ref.rejects .. ')')
   if sc.want == 'solved' then
      expect(w.d[3] == 1 and math.abs(w.max_s - 2.5) < 1e-9, 'F: solved: in the <10 s bucket, 2.5 s')
      expect(#rec.outs == 1 and rec.outs[1].path == PATH, 'F: solved: the path is the think output')
      expect(has('order path: solved after 2.50 s, 1 restarts'), 'F: solved: the event line')
   end
end
-- with path_backoff_per_target off (stock's start / stop under the probe)
world({ cfg = on_cfg({ path_backoff_per_target = false }) })
do
   local rec = path_run(W.FPE, W.PFC, true, SCRIPTS[1].steps)
   local ref = path_run(W.FPE_REF, W.PFC_REF, true, SCRIPTS[1].steps)
   local w = stonehearth_expanded_bugfix._combat_order_probe.path.win
   expect(w.solved == 1 and w.restarts == 1 and same_rec(rec, ref), 'F: path_backoff_per_target off: solved, 1 restart, as stock')
end
-- not an order's search: no record / another spot; callbacks handed on as they are
world({ cfg = on_cfg() })
do
   local rec = path_run(W.FPE, W.PFC, false, SCRIPTS[1].steps)
   local rec2 = path_run(W.FPE, W.PFC, true, SCRIPTS[1].steps, { dest_at = P3(20, 0, 20) })
   local ref = path_run(W.FPE_REF, W.PFC_REF, false, SCRIPTS[1].steps)
   local w = stonehearth_expanded_bugfix._combat_order_probe.path.win
   expect(w.searches == 0 and w.solved == 0 and w.restarts == 0, 'F: searches that are not an order\'s path are not counted')
   expect(same_rec(rec, ref) and same_rec(rec2, ref), 'F: other searches: think outputs as stock')
   local u = W.entity('soldier', P3(0, 0, 0)); u.pfc_class = W.PFC
   local s, e = function() end, function() end
   local d = u:add_component('stonehearth:pathfinder'):find_path_to_entity(P3(0, 0, 0), W.entity('proxy', P3(1, 0, 1)), s, e)
   local last = W.searches[#W.searches]
   expect(last.solved == s and last.exhausted == e, 'F: outside an order search the callbacks reach the search unchanged')
   d:destroy()
   expect(last.removed == true, 'F: and the destructor removes them as stock')
end

-- G: order spot reach ----------------------------------------------------------------------------------------------
local function reach_run(cls, steps)
   local u, dest = W.entity('soldier', P3(0, 0, 0)), W.entity('proxy', P3(10, 0, 10))
   W.svc._tasks_by_entity[u.id] = { data = { entity = u, command_type = 'stonehearth:move_unit_to_location', target = P3(10, 0, 10) } }
   local rec = { outs = {}, rejects = 0 }
   local ai = { set_think_output = function(_, o) rec.outs[#rec.outs + 1] = o or {} end }
   local a = cls()
   W.topo = {}
   steps(a, ai, u, { entity = dest })
   return rec
end
for _, case in ipairs({
      { what = 'connected at once', want = { at_once = 1 }, steps = function(a, ai, u, args) W.connected = true; a:start_thinking(ai, u, args); a:stop_thinking(ai, u, args) end },
      { what = 'waiting, ended unconnected', want = { waiting = 1, stopped_unconnected = 1 }, log = 'still not connected',
        steps = function(a, ai, u, args) W.connected = false; a:start_thinking(ai, u, args); a:stop_thinking(ai, u, args) end },
      { what = 'waiting, connected later', want = { waiting = 1, connected_later = 1 },
        steps = function(a, ai, u, args) W.connected = false; a:start_thinking(ai, u, args); W.connected = true; W.topo[1].fn(); a:stop_thinking(ai, u, args) end } }) do
   world({ cfg = on_cfg() })
   local rec = reach_run(W.WUR, case.steps)
   local ref = reach_run(W.WUR_REF, case.steps)
   local w = stonehearth_expanded_bugfix._combat_order_probe.reach.win
   for _, k in ipairs({ 'at_once', 'waiting', 'connected_later', 'stopped_unconnected' }) do
      local want = case.want[k] or 0
      expect(w[k] == want, 'G: ' .. case.what .. ': ' .. k .. ' = ' .. w[k] .. ', want ' .. want)
   end
   expect(#rec.outs == #ref.outs, 'G: ' .. case.what .. ': think outputs as stock (' .. #rec.outs .. ' / ' .. #ref.outs .. ')')
   if case.want.waiting then expect(has('order spot is not connected to it (topology): the order waits'), 'G: ' .. case.what .. ': logged') end
   if case.log then expect(has(case.log), 'G: ' .. case.what .. ': the end is logged') end
end

-- H: a changed function stands down its piece only -------------------------------------------------------------------
for _, case in ipairs({
      { opts = { changed_kite = true }, off = 'combat_probe_kite: NOT applied (CombatIdleKite is not', still = { 'combat_probe_party_skip' } },
      { opts = { changed_ace_cscs = true }, off = 'combat_probe_party_skip: NOT applied (_issue_individual_party_command is not', still = { 'combat_probe_kite', 'combat_order_probe' } },
      { opts = { changed_issue = true }, off = 'combat_order_probe: NOT applied (CombatServerCommandsService:_issue_command_to_unit is not the stock one', still = { 'combat_order_probe_path', 'combat_order_probe_reach' } },
      { opts = { changed_fpe = true }, off = 'combat_order_probe_path: NOT applied (FindPathToEntity is not the stock one', still = { 'combat_order_probe', 'combat_order_probe_reach' } },
      { opts = { changed_pfc = true }, off = 'combat_order_probe_path: NOT applied (PathFinderComponent:find_path_to_entity is not the stock one', still = { 'combat_order_probe' } },
      { opts = { changed_wur = true }, off = 'combat_order_probe_reach: NOT applied (WaitUntilReachable is not the stock one', still = { 'combat_order_probe', 'combat_order_probe_path' } } }) do
   case.opts.ace = true
   case.opts.cfg = on_cfg()
   world(case.opts)
   expect(has(case.off), 'H: ' .. case.off)
   for _, p in ipairs(case.still) do expect(has(p .. ': applied'), 'H: (' .. case.off:match('^[%w_]+') .. ' changed) ' .. p .. ' still applied') end
end
world({ ace = true, cfg = on_cfg(), changed_kite = true })
expect(W.KITE.start_thinking == W.kite_orig.start_thinking and rawget(W.KITE, 'start') == nil and radiant.terrain.get_direct_path_end_point == W.orig_end_point,
       'H: a changed kite is not wrapped at all')
expect(has('kite_path_grid_ace: NOT applied (CombatIdleKite is not') and W.KITE._choose_destination == W.kite_orig._choose_destination,
       'H: a changed kite: PATCH 114 stands down too')
world({ ace = true, cfg = on_cfg(), changed_fpe = true })
expect(W.FPE._start_pathfinder == W.fpe_orig._start_pathfinder and W.PFC.find_path_to_entity == W.pfc_orig, 'H: a changed FindPathToEntity: nothing of the path piece wrapped')

-- I: the reports ---------------------------------------------------------------------------------------------------
do
   kite_case(function() end)                                 -- (a fresh ACE world, probes on, one kite destination)
   W.now = W.now + 301
   for _, t in ipairs(W.intervals) do if t.name:find('combat', 1, true) then t.fn() end end
   expect(has('combat_probe: kite, last 301 s: 1 thinks, destination chosen 1; no kite: friendly target 0'), 'I: the kite report')
   expect(has('combat_probe: kite stops, last 301 s: stopped early 0: unit gone 0, target gone 0, no target 0, target switched 0, '
              .. 'attack ready 0, attack not ready 0, cooldowns unreadable 0 (no step taken 0); an attack begun within 2 s of an '
              .. 'early stop 0; game seconds per run: stopped early 0.0, arrived 0.0'), 'I: the kite stops report')
   expect(has('combat_probe: party orders, last 301 s: given to 0 members, not given 0'), 'I: the party report')
   expect(has('combat_order_probe: orders, last 301 s: task made 0'), 'I: the orders report')
   expect(has('combat_order_probe: order paths, last 301 s: 0 searches'), 'I: the order path report')
   expect(has('combat_order_probe: order spots, last 301 s: connected at once 0'), 'I: the order spot report')
   expect(stonehearth_expanded_ace._combat_probe.kite.win.thinks == 0, 'I: the window starts again after a report')
   expect(stonehearth_expanded_ace._combat_probe.errors == 0 and stonehearth_expanded_bugfix._combat_order_probe.errors == 0, 'I: no probe errors')
end

-- J: with stonehearth_expanded_bugfix kite_finish (2026-12-04, opt-in gameplay option) on as well: both add the kite's
-- start / stop; whichever applies second accepts and calls the first's, in both orders (bugfix first, ACE first), so the
-- probe still counts the runs and kite_finish still holds (its own test: kite_finish_test.lua)
package.preload['services.server.combat.assault_context'] = function() return {} end
package.preload['services.server.combat.battery_context'] = function() return {} end
for _, order in ipairs({ 'bugfix first', 'ACE first' }) do
   world({ ace = true, cfg = on_cfg({ kite_finish = true }), real_ar = true, ace_first = order == 'ACE first' })
   expect(has('combat_probe_kite: applied') and has('kite_finish: applied'), 'J ' .. order .. ': both applied')
   expect(rawget(W.KITE, '_shexp_kite_probe') and rawget(W.KITE, '_shexp_kite_finish'), 'J ' .. order .. ': both marks on the kite')
   stonehearth.combat.set_timer = function() return { destroy = function() end } end
   local unit, target = W.entity('archer', P3(0, 0, 0)), W.entity('goblin', P3(4, 0, 0))
   local inst = W.KITE()
   inst:start(nil, unit, { target = target })
   local KF = stonehearth_expanded_bugfix._kite_finish
   expect(KF.state.holds[unit:get_id()] ~= nil, 'J ' .. order .. ': kite_finish holds at the start')
   W.move(unit, P3(1, 0, 0))
   inst:stop(nil, unit, { target = target })
   local k = stonehearth_expanded_ace._combat_probe.kite.win
   expect(k.runs == 1 and k.early == 1, 'J ' .. order .. ': the probe counted the run (' .. k.runs .. ', ' .. k.early .. ')')
   expect(KF.state.holds[unit:get_id()] == nil and KF.state.owed[unit:get_id()] == true, 'J ' .. order .. ': kite_finish released at the stop')
   expect(stonehearth_expanded_ace._combat_probe.errors == 0 and KF.errors == 0, 'J ' .. order .. ': no errors')
end

-- K: PATCH 114 kite_path_grid_ace (GAMEPLAY, an ACE bug, on by default; 2026-12-04): ACE's direct-path rule gets the
-- unit's and target's locations rounded to whole blocks. W.dp_off_grid models the game's finder: no path to or from a
-- point off the grid (runs\_kite\20261204_103622). An archer at (0.3, 0, 0.6), a goblin at (4.2, 0, 0.1), bow range 10.
local function grid_case(cfg, opts)
   opts = opts or {}
   world({ ace = true, cfg = cfg, other_mod = opts.other_mod, pre_kite = opts.pre_kite })
   W.dp_off_grid = true
   if opts.no_path then W.direct_path = nil end
   if opts.long_path then W.direct_path = { len = 30 } end
   local unit, target = W.entity('archer', opts.u or P3(0.3, 0, 0.6)), W.entity('goblin', opts.t or P3(4.2, 0, 0.1))
   unit.weapon = { range = 10, is_valid = function() return true end }
   local outs = {}
   local ai = { set_think_output = function(_, o) outs[#outs + 1] = o end }
   W.KITE():start_thinking(ai, unit, { target = target })
   return { outs = outs, calls = W.dp_calls, kg = stonehearth_expanded_ace._kite_path_grid, unit = unit, target = target }
end
do
   local r = grid_case({})
   expect(has('kite_path_grid_ace: applied') and has('kite_path_grid_ace: on ('), 'K: on by default in an ACE game')
   expect(#r.outs == 1, 'K: an off-grid archer near a goblin on open ground gets a kite destination (' .. #r.outs .. ')')
   local c = r.calls[1]
   expect(c and c.from == P3(4, 0, 0) and c.to == P3(0, 0, 1), 'K: the direct path finder ran between the nearest blocks (z 0.6 -> 1, not to_int\'s 0) ('
          .. tostring(c and c.from) .. ' -> ' .. tostring(c and c.to) .. ')')
   W.dp_calls = {}
   local ref = W.KITE_REF._choose_destination(W.KITE_REF(), r.unit, r.target, P3(0, 0, 1), P3(4, 0, 0), 10)
   expect(r.outs[1] and ref and r.outs[1].location == ref, 'K: the destination is ACE\'s own for the rounded locations ('
          .. tostring(r.outs[1] and r.outs[1].location) .. ' / ' .. tostring(ref) .. ')')
   expect(r.kg.checks == 1 and r.kg.off_grid == 1 and r.kg.same_block == 0, 'K: counted 1 check, off the grid')
   expect(has('kite_path_grid_ace: 1 kite checks so far between whole blocks (1 with the unit or target off the grid'), 'K: the minute line')
end
do
   local r = grid_case({ stonehearth_expanded_kite_path_grid_ace = 0 })
   expect(has('kite_path_grid_ace: NOT applied (off (mods.stonehearth.stonehearth_expanded_kite_path_grid_ace = 0'), 'K: off with the switch 0')
   expect(W.KITE._choose_destination == W.kite_orig._choose_destination and #r.outs == 0, 'K: off: ACE\'s own function, no kite (ACE\'s bug as before)')
   r = grid_case({}, { other_mod = true })
   expect(has('kite_path_grid_ace: applied'), 'K: the other mod: applied (the other mod has no fix of this bug)')
   -- 2026-12-12: another mod loaded first holds start_thinking with its fix (a stand-in: our own pass-through in a chunk named
   -- like the other mod's file, counting its calls): accepted, both run; another mod's start_thinking: not applied
   local v1538_calls = 0
   r = grid_case({}, { other_mod = true, pre_kite = function(K)
      K.start_thinking = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end',
            '@aoc/patches/v1538_kiteloc.lua'))(K.start_thinking, function() v1538_calls = v1538_calls + 1 end) end })
   expect(has('kite_path_grid_ace: applied') and has('; another mod\'s guard on start_thinking stays under it)'), 'K: the other mod first: applied over the twin')
   expect(#r.outs == 1 and v1538_calls == 1, 'K: the other mod first: the twin ran and the off-grid archer still gets a kite destination (' .. #r.outs .. ', ' .. v1538_calls .. ')')
   r = grid_case({}, { pre_kite = function(K)
      K.start_thinking = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/kite.lua'))(K.start_thinking) end })
   expect(has('kite_path_grid_ace: NOT applied (CombatIdleKite is not'), 'K: another mod\'s start_thinking: not applied')
end
do
   local r = grid_case({}, { u = P3(0, 0, 0), t = P3(4, 0, 0) })
   expect(#r.outs == 1 and r.outs[1].location == P3(-5, 0, 0) and r.kg.off_grid == 0 and r.kg.checks == 1, 'K: on-grid locations: ACE\'s result unchanged')
   r = grid_case({}, { u = P3(0.2, 0, 0.2), t = P3(0.4, 0, 0.1) })
   local c = r.calls[1]
   expect(r.kg.same_block == 1 and r.kg.checks == 0 and c and c.to == P3(0.2, 0, 0.2) and #r.outs == 0,
          'K: unit and target on the same block: ACE gets the world locations as before (' .. r.kg.same_block .. ', ' .. tostring(c and c.to) .. ')')
   r = grid_case({}, { no_path = true })
   expect(#r.outs == 0, 'K: no direct path (a wall, fence, moat): still no kite')
   r = grid_case({}, { long_path = true })
   expect(#r.outs == 0, 'K: a path longer than the weapon range: still no kite')
end
do
   local r = grid_case(on_cfg())
   expect(has('combat_probe_kite: applied') and has('kite_path_grid_ace: applied') and W.KITE._choose_destination == r.kg.fn, 'K: with the probe on: both applied, PATCH 114 outermost')
   local w = stonehearth_expanded_ace._combat_probe.kite.win
   expect(#r.outs == 1 and w.chosen == 1 and w.no_path == 0, 'K: with the probe on: the probe counts the destination ACE chose (' .. w.chosen .. ', ' .. w.no_path .. ')')
   expect(stonehearth_expanded_ace._combat_probe.errors == 0, 'K: no probe errors')
end

print(string.format('combat_probe_test: %s (%d failures)%s', failures == 0 and 'PASS' or 'FAIL', failures, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))
