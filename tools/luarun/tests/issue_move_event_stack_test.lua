-- Offline test: stonehearth_expanded_bugfix party_spot_fallback (item 18 follow-up) and stonehearth_expanded_ace PATCH 38
-- follow_attack_order (play-test note 29) both wrap CombatServerCommandsService:_issue_move_event (review fix
-- 2026-12-04). Until then each wanted stock's function in the slot, so the one that applied second stood down (the game
-- log of an ACE save: "follow_attack_order: NOT applied (CombatServerCommandsService is not the stock one ...)"). Now the
-- first records stock's function and its wrapper on the class (_stonehearth_expanded_issue_move_event = { stock, ours }),
-- the second checks the recorded stock function and accepts our recorded wrapper in the slot, and each calls what was
-- in the slot.
-- Runs the REAL texts at their own lines (so the span guards are the game's): stock 1.1.0.949
-- combat_server_commands_service.lua:61-71, 171-210, 222-250, 351-367, 487-505, 513-561, 564-648, 653-666, 679-684,
-- 707-756 with combat_commands_lib.lua, party_component.lua:93-95, 157-171, 200-251; ACE's
-- ace_combat_server_commands_service.lua mixed in and ACE's find_target_observer.lua (run with ACE 0.9.6.22c); and the two
-- mods' server files, both loaded, then their required_loaded handlers in either order: the bugfix's on
-- radiant:required_loaded, stonehearth_expanded_ace's on stonehearth_ace:server:required_loaded, which ACE fires from its
-- own radiant:required_loaded handler after its monkey patching (listener hash order puts that before or after the
-- bugfix's). Engine side mocked as in party_spot_fallback_test (topology, proxies, the members' AI) and
-- follow_attack_order_test (sight sensor, aggro table, combat state, game timers).
--  A. bugfix first, then ACE: both "applied", neither "NOT applied"; the slot is PATCH 38's wrapper over
--     party_spot_fallback's over stock's; the record names stock's function and both wrappers. Both behave, on the one
--     class: a party move order whose member's formation spot is not connected to it sends that member to the party's
--     own spot (order task, saved order), the others keep stock's spots; an individual attack order on a far goblin is
--     taken by the archer's find-target observer at once (PATCH 38's re-check after the order); stock's body ran once
--  B. ACE first, then bugfix: the same; the slot is party_spot_fallback's wrapper over PATCH 38's
--  C. each alone: a stock game (bugfix only, no ACE); an ACE game without stonehearth_expanded_ace; both mods with
--     party_spot_fallback off (PATCH 38 alone) and with PATCH 38 off (party_spot_fallback alone), each in both orders
--  D. stand-downs: a changed stock _issue_move_event (both NOT applied, nothing wrapped, no record); something else
--     replaced the slot after the first of ours (the second stands down with its line, the slot left as it is), both
--     orders; a record of another shape (both stand down)
-- Usage: luarun.exe <lua dll> issue_move_event_stack_test.lua <stock stonehearth dir> <ACE dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): bf_slot_check, ace_slot_check, bf_no_record, ace_no_record, bf_calls_stock,
--   ace_calls_stock, bf_any_slot, ace_any_slot
local K, A, BF_PATH, ACEFIX_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = { bf = read(BF_PATH), ace = read(ACEFIX_PATH) }
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   bf_slot_check = { 'bf', "   if not same_span(shared and shared.stock or prev_move, COMBAT_ORDERS_FILE, 351, 367) then",
                     "   if not same_span(prev_move, COMBAT_ORDERS_FILE, 351, 367) then" },
   ace_slot_check = { 'ace', "   if not same_span(shared and shared.stock or live_issue, CSCS_FILE, 351, 367)",
                      "   if not same_span(live_issue, CSCS_FILE, 351, 367)" },
   bf_no_record = { 'bf', "   CSC[PSF.ISSUE_MOVE_SHARED] = shared\n", "" },
   ace_no_record = { 'ace', "   CSCS[ISSUE_MOVE_SHARED] = shared\n", "" },
   bf_calls_stock = { 'bf', "local stock_spot, stock_move = PC.get_desired_member_location, prev_move",
                      "local stock_spot, stock_move = PC.get_desired_member_location, shared and shared.stock or prev_move" },
   ace_calls_stock = { 'ace', "      orig_issue(self, entity, target, move_type, command_type, party, ...)",
                       "      ((rawget(CSCS, ISSUE_MOVE_SHARED) or {}).stock or orig_issue)(self, entity, target, move_type, command_type, party, ...)" },
   bf_any_slot = { 'bf', "   if shared and prev_move ~= shared.stock and shared.ours[prev_move] == nil then", "   if false then" },
   ace_any_slot = { 'ace', "   if shared and live_issue ~= shared.stock and shared.ours[live_issue] == nil then", "   if false then" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   SRC[m[1]], n = SRC[m[1]]:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: x y z, + - ==, tostring, zero, a copy from a point; a new object from every operation, as luabind's)
local PM = {}
local P3
PM.__index = { distance_to = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end,
               distance_to_squared = function(a, b) return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 end }
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y or 0, z = z or 0 }, PM) end
local Point3 = setmetatable({ zero = P3(0, 0, 0) }, { __call = function(_, x, y, z)
   if type(x) == 'table' then return P3(x.x, x.y, x.z) end
   return P3(x, y, z) end })
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
local Entity = {}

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
local function load_file(path, chunkname, line1)
   local src = lines_of(path)
   if line1 then src[1] = line1 end
   return assert(loadstring(table.concat(src, '\n'), '@' .. chunkname))()
end

local constants = { patrolling = { SPACING = 3 },
                    combat = { NOT_WITHIN_LEASH_PENALTY_MULTIPLIER = 10, FOCUS_FIRE_MAX_MULTIPLIER = 2.0, MIN_MENACE_FOR_COMBAT = 0.01,
                               CHANGE_TARGET_THRESHOLD_PLAYER = 2.0, CHANGE_TARGET_THRESHOLD_NPC = 1.2 } }
local real_require = require
local function with_requires(map, fn)
   _G.require = function(p) local v = map[p]; if v ~= nil then return v end return real_require(p) end
   local ok, r = pcall(fn)
   _G.require = real_require
   assert(ok, r)
   return r
end

local MOVE = 'stonehearth:move_party_unit_to_location'
local SHARED = '_stonehearth_expanded_issue_move_event'
local W
-- opts: order 'bugfix_first' (default) | 'ace_first'; ace = false (a stock game: no ACE, no stonehearth_expanded_ace);
-- acefix = false (an ACE game without stonehearth_expanded_ace); cfg (global config, full keys); changed_move;
-- between (run after the first apply, before the second); before (run before both)
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = {}, now = 1000, t = 100000, timers = {}, next_id = 0, created = {}, reach = {}, standable = {},
         listeners = {}, entities = {}, stance = 'aggressive', setting = true, job_on = true, issued = 0 }
   -- PATCH 23 / 68 wrap the same observer: off, as in follow_attack_order_test (this test is about the order slot)
   W.cfg['mods.stonehearth.stonehearth_expanded_stale_target_drop_ace'] = 0
   W.cfg['mods.stonehearth.stonehearth_expanded_swimming_target_skip'] = 0
   for k, v in pairs(opts.cfg or {}) do W.cfg[k] = v end
   local root = { root = true, is_entity = true }
   function root:get_id() return 1 end
   function root:is_valid() return true end
   W.root = root
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, at = loc, valid = true, comps = {}, is_entity = true }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_uri() return 'test:' .. kind end
      function e:get_component(n) return self.comps[n] end
      function e:add_component(n) self.comps[n] = self.comps[n] or {}; return self.comps[n] end
      e.comps.mob = { get_world_grid_location = function() return e.loc end }
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      W.entities[e.id] = e
      return e
   end
   -- a party member: the AI's task groups make order tasks (recorded on the task), ACE's work order (job on / off)
   function W.member(loc)
      local e = W.entity('member', loc)
      e.comps['stonehearth:ai'] = {
         has_task_group = function() return true end,
         get_task_group = function(_, group)
            return { create_task = function(_, name, args)
               local t = { entity = e, group = group, name = name, args = args }
               function t:once() return self end
               function t:notify_completed(fn) self.done = fn; return self end
               function t:start() self.started = true; return self end
               function t:destroy() self.destroyed = true end
               return t
            end }
         end }
      e.comps['stonehearth:work_order'] = { is_work_order_enabled = function() return W.job_on end }
      e.comps['stonehearth:party_member'] = { get_party = function() return e.party end, set_party = function(_, p) e.party = p end }
      return e
   end
   _G.class = class
   _G._radiant = {
      csg = { Point3 = Point3 },
      om = { Entity = Entity },
      sim = {
         alloc_region3 = function()
            local r = { points = {} }
            function r:modify(fn) fn({ add_point = function(_, p) r.points[#r.points + 1] = p end }) end
            return r
         end,
         topology = {
            -- entity form (party_spot_fallback's): the proxy's one cell, standable for the unit, then its colour
            are_connected = function(a, b)
               local function conn(p) local r = W.reach[a.id]; local v = r and r[key(p)]; if v == nil then return true end return v end
               if getmetatable(b) == PM then return conn(b) end
               return b.loc ~= nil and W.standable[key(b.loc)] ~= false and conn(b.loc)
            end,
            are_strictly_connected = function() return true end,
            on_topology_processed = function() return { destroy = function() end } end,
         },
      },
   }
   local logger = {}
   for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity', 'set_prefix' }) do logger[n] = function() return logger end end
   local validator = { expect_argument_types = function() end, expect = { table = { types = function() end } }, optional = function(t) return t end }
   _G.radiant = {
      class = class,
      _root_entity = root,
      validator = validator,
      mixin = function() end,
      log = { create_logger = function() return logger end,
              write_ = function(_, _, f, ...) local ok, s = pcall(string.format, f, ...); W.log[#W.log + 1] = ok and s or tostring(f) end,
              write = function() end },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end,
               is_a = function(v, cls) if cls == Point3 then return getmetatable(v) == PM end return type(v) == 'table' and v.is_entity == true end,
               is_string = function(v) return type(v) == 'string' end },
      events = { listen = function(o, ev, a, b)
                    local L = W.listeners[ev] or {}
                    W.listeners[ev] = L
                    L[#L + 1] = { a = a, b = b }
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      get_realtime = function() return W.now end,
      set_realtime_timer = function() return { destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
      on_game_loop_once = function() end,
      gamestate = { now = function() return W.t end,
                    set_timer = function(_, ms, fn)
                       local tm = { at = W.t + ms, fn = fn, alive = true }
                       function tm:destroy() self.alive = false end
                       W.timers[#W.timers + 1] = tm
                       return tm
                    end },
      resources = { load_json = function() return nil end },
      terrain = { get_direct_path_end_point = function(from, to) return P3(to.x, to.y, to.z) end },
      entities = {
         create_entity = function(uri, options)
            local e = W.entity('proxy', nil)
            e.uri, e.options = uri, options
            W.created[#W.created + 1] = e
            return e
         end,
         destroy_entity = function(e) e.valid = false end,
         add_child = function(parent, child, location) child.parent = parent; if location then child.loc = P3(location.x, location.y, location.z) end end,
         move_to = function(e, location) e.loc = P3(location.x, location.y, location.z) end,
         get_world_grid_location = function(e) return e.loc end,
         get_world_location = function(e) return e.at end,
         distance_between = function(a, b)
            local pa = getmetatable(a) == PM and a or a.loc
            local pb = getmetatable(b) == PM and b or b.loc
            return pa:distance_to(pb)
         end,
         get_player_id = function() return 'player_1' end,
         is_entity = function(e) return type(e) == 'table' and e.is_entity == true end,
         get_sight_sensor = function(e) return e.sensor end,
         get_entity = function(id) return W.entities[id] end,
         has_property = function() return false end,
         exists_in_world = function(e) return e.valid and not e.off_world end,
         trace_grid_location = function(e) local tr = {}; function tr:on_changed(fn) e.moved = fn; return self end; function tr:destroy() end; return tr end,
      },
      mods = { load_script = function(uri)
                  if uri == 'stonehearth:observers:find_target' or uri == 'stonehearth/ai/observers/find_target_observer.lua' then return W.FTO end
                  if uri == 'stonehearth/ai/actions/combat/attack_ranged_action.lua' then return W.AR end
                  error('not stubbed ' .. tostring(uri)) end,
               require = function(name) return W.modules[name] end },
      assert = function(c, f, ...) if not c then error(string.format(f or 'assert', ...), 2) end end,
   }
   _G.stonehearth = {
      constants = constants,
      combat = { set_primary_target = function(_, e, t) if e.combat_state then e.combat_state.primary = t end end,
                 get_stance = function() return W.stance end, get_assaulting = function() return false end },
      player = { is_npc = function() return false end, are_entities_hostile = function() return true end },
      client_state = { get_client_gameplay_setting = function() return W.setting end },
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end },
   }
   _G.__T = {}
   __T.CombatCommands = assert(loadstring(read(K .. '/lib/combat_commands/combat_commands_lib.lua'), '@stonehearth/lib/combat_commands/combat_commands_lib.lua'))()
   local cscs_header = "local CombatServerCommandsService = {}; CombatServerCommandsService.__index = CombatServerCommandsService; local Point3 = _radiant.csg.Point3; local Entity = _radiant.om.Entity; local CombatCommands = __T.CombatCommands; local validator = radiant.validator; local INDIVIDUAL, PARTY = 'individual', 'party'; local log = radiant.log.create_logger('combat_server_commands')"
   local CSCS_SPANS = { { 61, 71 }, { 171, 210 }, { 222, 250 }, { 351, 367 }, { 487, 505 }, { 513, 561 }, { 564, 648 }, { 653, 666 }, { 679, 684 }, { 707, 756 } }
   W.CSCS = at_lines(K .. '/services/server/combat_server_commands/combat_server_commands_service.lua',
                     'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua', cscs_header, CSCS_SPANS,
                     'CombatServerCommandsService', opts.changed_move and 351 or nil)
   -- the banner (stock _place_marker / _remove_marker make ghost entities and effects): the party marker only
   function W.CSCS:_place_marker(entity, location_info, command, command_type)
      if command_type == 'party' and not self._sv.party_markers[entity:get_id()] then
         self._sv.party_markers[entity:get_id()] = { ghost = W.entity('banner', P3(location_info.location.x, location_info.location.y, location_info.location.z)), event_type = command, complete_count = 0 }
      end
   end
   function W.CSCS:_remove_marker(entity_id, info, command_type)
      if command_type ~= 'individual' and info and info.party then self._sv.party_markers[info.party:get_id()] = nil end
   end
   local party_header = "local PartyComponent = {}; PartyComponent.__index = PartyComponent; local Point3 = _radiant.csg.Point3"
   local pc_path, pc_chunk = K .. '/components/party/party_component.lua', 'stonehearth/components/party/party_component.lua'
   local PC_SPANS = { { 93, 95 }, { 157, 171 }, { 200, 251 } }
   W.PC = at_lines(pc_path, pc_chunk, party_header, PC_SPANS, 'PartyComponent')
   W.PC_REF = at_lines(pc_path, pc_chunk, party_header, PC_SPANS, 'PartyComponent')
   W.orig = { move = W.CSCS._issue_move_event, spot = W.PC.get_desired_member_location }
   W.FTO = with_requires({ ['stonehearth.constants'] = constants }, function()
      return assert(loadstring(read(A .. '/ai/observers/find_target_observer.lua'), '@stonehearth_ace/ai/observers/find_target_observer.lua'))()
   end)
   W.AR = { _shoot = function() return 'shot' end }
   W.modules = { ['stonehearth.services.server.combat_server_commands.combat_server_commands_service'] = W.CSCS,
                 ['stonehearth.components.party.party_component'] = W.PC }
   local function mix_ace()
      __T.CSCS = W.CSCS
      local Ace = load_file(A .. '/monkey_patches/ace_combat_server_commands_service.lua', 'stonehearth_ace/monkey_patches/ace_combat_server_commands_service.lua',
                            'local CombatServerCommandsService = __T.CSCS')
      for k, v in pairs(Ace) do if type(v) == 'function' and k:sub(1, 2) ~= '__' then W.CSCS[k] = v end end
      W.ace_mixed = true
   end
   local function fire(ev) for _, l in ipairs(W.listeners[ev] or {}) do if l.b then l.b(l.a) else l.a() end end end
   _G.aoc = nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   -- every mod's server script loads first, then required_loaded
   assert(loadstring(SRC.bf, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace ~= false and opts.acefix ~= false then
      assert(loadstring(SRC.ace, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   end
   if opts.before then opts.before() end
   local between = opts.between or function() end
   if opts.ace == false then
      fire('radiant:required_loaded')
   elseif (opts.order or 'bugfix_first') == 'bugfix_first' then
      fire('radiant:required_loaded')
      between()
      mix_ace()
      fire('stonehearth_ace:server:required_loaded')
   else
      mix_ace()
      fire('stonehearth_ace:server:required_loaded')
      between()
      fire('radiant:required_loaded')
   end
   W.PSF = stonehearth_expanded_bugfix._party_spot_fallback
   local function service() return setmetatable({ _tasks_by_entity = {}, _sv = { individual_commands = {}, party_commands = {}, party_markers = {}, individual_markers = {}, targeted_entities = {} },
                                                  __saved_variables = { mark_changed = function() end }, _enable_new_combat_orders = true }, W.CSCS) end
   W.svc = service()
   -- the attack orders' service: task creation counted, not run (stock's body calls it once per order)
   W.svc_f = service()
   W.svc_f._issue_command_to_unit = function() W.issued = W.issued + 1 end
   stonehearth.combat_server_commands = W.svc_f
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count_ours(rec) local c = 0; for _ in pairs(rec and rec.ours or {}) do c = c + 1 end return c end

-- party_spot_fallback's behaviour: a party of 4; member 2's formation spot is not connected to it -> the party's spot
local LOC = { location = P3(100, 10, 100), rotation = 0 }
local BANNER = { banner = 'stonehearth:party_command_marker' }
local function party_check(tag)
   local party = W.entity('party', nil)
   local sv = { members = {}, party_size = 0 }
   local pc = setmetatable({ _sv = sv, _entity = party }, W.PC)
   local pc_ref = setmetatable({ _sv = sv, _entity = party }, W.PC_REF)
   party.comps['stonehearth:party'] = pc
   local members = {}
   for i = 1, 4 do
      local m = W.member(P3(i * 2, 10, 0))
      sv.members[m:get_id()] = { entity = m }; sv.party_size = sv.party_size + 1; members[i] = m; m.party = party
   end
   local spots = {}
   for i, m in ipairs(members) do spots[i] = pc_ref:get_desired_member_location(LOC.location, m) end
   W.reach[members[2].id] = { [key(spots[2])] = false }
   W.svc:move_party_to_target_location({}, {}, party, LOC, BANNER)
   local function task_spot(m) local r = W.svc._tasks_by_entity[m:get_id()]; return r and r.task and r.task.args and r.task.args.location end
   local function saved_spot(m) local c = W.svc._sv.party_commands[m:get_id()]; return c and c.target end
   expect(task_spot(members[2]) == LOC.location and saved_spot(members[2]) == LOC.location,
          tag .. ': party_spot_fallback works: member 2 (spot not connected) goes to the party\'s spot (' .. tostring(task_spot(members[2])) .. ', stock ' .. tostring(spots[2]) .. ')')
   local others = true
   for _, i in ipairs({ 1, 3, 4 }) do if not (task_spot(members[i]) == spots[i] and saved_spot(members[i]) == spots[i]) then others = false end end
   expect(others, tag .. ': the other members keep stock\'s spots')
end
-- a party move order without the fix: member 2 keeps stock's (unconnected) spot
local function party_stock_check(tag)
   local party = W.entity('party', nil)
   local sv = { members = {}, party_size = 0 }
   party.comps['stonehearth:party'] = setmetatable({ _sv = sv, _entity = party }, W.PC)
   local pc_ref = setmetatable({ _sv = sv, _entity = party }, W.PC_REF)
   local m = W.member(P3(4, 10, 0)); local m1 = W.member(P3(2, 10, 0))
   for _, x in ipairs({ m1, m }) do sv.members[x:get_id()] = { entity = x }; sv.party_size = sv.party_size + 1; x.party = party end
   local s = pc_ref:get_desired_member_location(LOC.location, m)
   W.reach[m.id] = { [key(s)] = false }
   W.svc:move_party_to_target_location({}, {}, party, LOC, BANNER)
   local c = W.svc._sv.party_commands[m:get_id()]
   expect(c and c.target == s, tag .. ': no party_spot_fallback: the member keeps stock\'s spot (' .. tostring(c and c.target) .. ')')
end

-- follow_attack_order's behaviour: an archer sees a near goblin (its own target by score) and a far one; an individual
-- attack order on the far one is taken by its observer at once (the re-check after the order)
local function archer()
   local unit = W.entity('archer', P3(0, 0, 0))
   unit.sight = {}
   local traces = {}
   unit.sensor = { contains_contents = function(_, id) return unit.sight[id] == true end,
                   trace_contents = function() local tr = {}; function tr:on_added(fn) traces.added = fn; return self end
                                                function tr:on_removed(fn) traces.removed = fn; return self end
                                                function tr:destroy() end; return tr end }
   local entries = {}
   local aggro = { get_entries = function() return entries end,
                   get_value = function(_, t) local e = entries[t:get_id()]; return e and e.value end,
                   contains = function(_, t) return t ~= nil and entries[t:get_id()] ~= nil end }
   unit.combat_state = { get_primary_target = function(self) return self.primary end, get_leash_data = function() return nil end }
   unit.tasks = {}
   unit.comps['stonehearth:target_tables'] = { get_target_table = function() return aggro end }
   unit.comps['stonehearth:combat_state'] = unit.combat_state
   unit.comps['stonehearth:ai'] = { get_task_group = function()
      return { create_task = function(_, name, args)
         local task = { args = args, destroyed = false }
         function task:once() return self end
         function task:notify_completed() return self end
         function task:start() unit.tasks[#unit.tasks + 1] = self; return self end
         function task:get_args() return self.args end
         function task:destroy() self.destroyed = true end
         return task end } end }
   local obs = setmetatable({ _sv = {} }, W.FTO)
   obs:initialize(); obs:create(unit); obs:activate(); obs:post_activate()
   local w = { unit = unit, obs = obs }
   function w.see(t)
      if not entries[t:get_id()] then
         entries[t:get_id()] = { entity = t, value = t.menace }
         obs:_on_target_table_changed({ 'modify', t:get_id(), t })
      end
      unit.sight[t:get_id()] = true
      traces.added(t:get_id(), t)
   end
   function w.primary() return unit.combat_state.primary end
   function w.task() local tk = unit.tasks[#unit.tasks]; return tk and not tk.destroyed and tk.args.target or nil end
   w.near = W.entity('near goblin', P3(8, 0, 0)); w.near.menace = 5
   w.far = W.entity('far goblin', P3(21, 0, 0)); w.far.menace = 5
   w.see(w.near); w.see(w.far)
   return w
end
local function follow_check(tag, on)
   local w = archer()
   expect(w.primary() == w.near and w.task() == w.near, tag .. ': setup: the archer\'s own target is the near goblin')
   local before = W.issued
   W.svc_f:_issue_move_event(w.unit, w.far, 'stonehearth:unit_attack_entity', 'individual', nil)
   expect(W.issued == before + 1, tag .. ': stock\'s _issue_move_event body ran once (' .. (W.issued - before) .. ')')
   local c = W.svc_f._sv.individual_commands[w.unit:get_id()]
   expect(c and c.target == w.far and c.command_type == 'stonehearth:unit_attack_entity', tag .. ': stock saved the attack order')
   if on then
      expect(w.primary() == w.far and w.task() == w.far, tag .. ': follow_attack_order works: the ordered far goblin is taken at once (primary ' .. tostring(w.primary()) .. ')')
   else
      expect(w.primary() == w.near, tag .. ': no follow_attack_order: the near goblin stays the target')
   end
end

local BF_ON, ACE_ON = 'party_spot_fallback: applied', 'follow_attack_order: applied'
local BF_NOT, ACE_NOT = 'party_spot_fallback: NOT applied', 'follow_attack_order: NOT applied'

-- A, B ---------------------------------------------------------------------------------------------------------------
for _, order in ipairs({ 'bugfix_first', 'ace_first' }) do
   local tag = order == 'bugfix_first' and 'A (bugfix first)' or 'B (ACE first)'
   world({ order = order })
   expect(W.ace_mixed, tag .. ': ACE mixed in')
   expect(has(BF_ON) and not has(BF_NOT), tag .. ': party_spot_fallback applied (' .. tostring(has('party_spot_fallback: NOT')) .. ')')
   expect(has(ACE_ON) and not has(ACE_NOT), tag .. ': follow_attack_order applied (' .. tostring(has('follow_attack_order: NOT')) .. ')')
   local rec = rawget(W.CSCS, SHARED)
   expect(type(rec) == 'table' and rec.stock == W.orig.move and count_ours(rec) == 2, tag .. ': the record: stock\'s function and our 2 wrappers (' .. count_ours(rec) .. ')')
   local slot = W.CSCS._issue_move_event
   expect(slot ~= W.orig.move and rec and rec.ours[slot] == (order == 'bugfix_first' and 'follow_attack_order' or 'party_spot_fallback'),
          tag .. ': the slot holds the second wrapper (' .. tostring(rec and rec.ours[slot]) .. ')')
   expect(W.PSF.on == true and W.PC.get_desired_member_location == W.PSF.fns.spot, tag .. ': party_spot_fallback\'s spot wrapper in place')
   party_check(tag)
   follow_check(tag, true)
   -- the attack order of a party (no individual command) through both wrappers: followed too
   local w = archer()
   local party = W.entity('party', nil)
   W.svc_f:_issue_move_event(w.unit, w.far, 'stonehearth:party_unit_attack_entity', 'party', party)
   expect(w.primary() == w.far, tag .. ': a party attack order is followed at once')
end

-- C --------------------------------------------------------------------------------------------------------------------
world({ ace = false })
expect(not W.ace_mixed and has(BF_ON) and not has(BF_NOT) and not has('follow_attack_order'), 'C stock game: party_spot_fallback applied, no PATCH 38')
expect(count_ours(rawget(W.CSCS, SHARED)) == 1 and W.CSCS._issue_move_event == W.PSF.fns.move, 'C stock game: one wrapper, recorded')
party_check('C stock game')
world({ acefix = false })
expect(W.ace_mixed and has(BF_ON) and not has(BF_NOT) and not has('follow_attack_order'), 'C ACE game without stonehearth_expanded_ace: party_spot_fallback applied')
party_check('C ACE game without stonehearth_expanded_ace')
follow_check('C ACE game without stonehearth_expanded_ace', false)
for _, order in ipairs({ 'bugfix_first', 'ace_first' }) do
   world({ order = order, cfg = { ['mods.stonehearth_expanded_bugfix.party_spot_fallback'] = false } })
   expect(has(ACE_ON) and not has(ACE_NOT) and has('party_spot_fallback: NOT applied (off'), 'C party_spot_fallback off, ' .. order .. ': follow_attack_order applied')
   expect(count_ours(rawget(W.CSCS, SHARED)) == 1 and rawget(W.CSCS, SHARED).stock == W.orig.move, 'C party_spot_fallback off, ' .. order .. ': one wrapper, recorded')
   follow_check('C party_spot_fallback off, ' .. order, true)
   party_stock_check('C party_spot_fallback off, ' .. order)
   world({ order = order, cfg = { ['mods.stonehearth.stonehearth_expanded_follow_attack_order'] = 0 } })
   expect(has(BF_ON) and not has(BF_NOT) and has('follow_attack_order: NOT applied (off'), 'C follow_attack_order off, ' .. order .. ': party_spot_fallback applied')
   expect(W.CSCS._issue_move_event == W.PSF.fns.move and count_ours(rawget(W.CSCS, SHARED)) == 1, 'C follow_attack_order off, ' .. order .. ': one wrapper, recorded')
   party_check('C follow_attack_order off, ' .. order)
   follow_check('C follow_attack_order off, ' .. order, false)
end

-- D --------------------------------------------------------------------------------------------------------------------
world({ changed_move = true })
expect(has('party_spot_fallback: NOT applied (CombatServerCommandsService:_issue_move_event is not the stock one (stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua:351-367))'),
       'D changed stock: party_spot_fallback NOT applied')
expect(has('follow_attack_order: NOT applied (CombatServerCommandsService is not the stock one (stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua:351-367, 559-561))'),
       'D changed stock: follow_attack_order NOT applied')
expect(W.CSCS._issue_move_event == W.orig.move and rawget(W.CSCS, SHARED) == nil, 'D changed stock: nothing wrapped, no record')
for _, order in ipairs({ 'bugfix_first', 'ace_first' }) do
   local foreign
   world({ order = order, between = function()
      local prev = W.CSCS._issue_move_event
      foreign = function(self, ...) return prev(self, ...) end
      W.CSCS._issue_move_event = foreign
   end })
   if order == 'bugfix_first' then
      expect(has(BF_ON) and has('follow_attack_order: NOT applied (CombatServerCommandsService:_issue_move_event was replaced over the stock one by something other than stonehearth_expanded_bugfix party_spot_fallback)'),
             'D another replacement after party_spot_fallback: follow_attack_order stands down with its line')
   else
      expect(has(ACE_ON) and has('party_spot_fallback: NOT applied (CombatServerCommandsService:_issue_move_event was replaced over the stock one by something other than stonehearth_expanded_ace PATCH 38)'),
             'D another replacement after follow_attack_order: party_spot_fallback stands down with its line')
   end
   expect(W.CSCS._issue_move_event == foreign and count_ours(rawget(W.CSCS, SHARED)) == 1, 'D another replacement, ' .. order .. ': the slot left as it is')
end
world({ before = function() W.CSCS[SHARED] = function() end end })
expect(has('party_spot_fallback: NOT applied (CombatServerCommandsService.' .. SHARED .. ' is not our record ({ stock, ours }))')
       and has('follow_attack_order: NOT applied (CombatServerCommandsService.' .. SHARED .. ' is not our record ({ stock, ours }))')
       and W.CSCS._issue_move_event == W.orig.move, 'D a record of another shape: both stand down, nothing wrapped')

if failures == 0 then print('PASS issue_move_event_stack_test' .. (MUTATION and (' (mutation ' .. MUTATION .. ' NOT caught)') or '')) else print(failures .. ' FAILED') end
