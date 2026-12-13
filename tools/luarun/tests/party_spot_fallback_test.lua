-- Offline test for stonehearth_expanded_bugfix party_spot_fallback (on by default, GAMEPLAY: party move orders; Public
-- release 1.0 item 18 follow-up, user yes 2026-12-04). Runs the REAL texts at their own lines (so the span guards are the
-- game's): stock 1.1.0.949 combat_server_commands_service.lua:61-71, 171-210, 222-250, 351-367, 487-505, 513-556,
-- 564-648, 653-666, 679-684, 707-756 with combat_commands_lib.lua, and party_component.lua:93-95, 157-171, 200-251; for
-- the ACE game ACE 0.9.6.22c's ace_combat_server_commands_service.lua mixed in (before or after the bugfix applies, as
-- the hash order of required_loaded may have it). Each stock text also runs as an untouched reference copy (a second
-- load) with its own service, and the two must agree wherever stock's spot is kept. The engine side is mocked: the
-- topology (are_connected(unit, proxy) = the proxy's adjacent region clipped to cells the unit can stand on, then the
-- colour test; the point form skips the clip), entity creation / placement / destruction, the direct path end point,
-- the member's AI (task groups record the order tasks).
--  A. on by default: applied + its on line; get_desired_member_location and _issue_move_event wrapped
--  B. every formation spot connected: every member's order task, task record and saved order = the reference's; one
--     proxy per check (destination and adjacent region = the one-cell origin region, placed at the spot with add_child
--     under the root entity, asked as are_connected(unit, proxy)) and every proxy destroyed
--  C. a member's spot not connected (no colour match; or not standable for it while its cell has a subspace): its order
--     goes to the party's own spot (task args, task record, saved order), the others keep stock's; logged; stock's
--     check_command_complete then completes it there (order cleared, the party marker counts it)
--  D. neither spot connected: stock's spot, counted 'neither', logged
--  E. the patrol lead (its spot is the party's spot): no check, no proxy
--  F. untouched: party attack-move and hold orders (no topology question asked), a formation walk's spot, a party move
--     handed on without a fresh spot (another mod's direct call; a stale tie), another member's spot, an individual order
--  G. a member who joins while the party's move order stands (apply_party_commands_to_entity): checked the same way
--  H. ACE game, ACE mixed in before / after: as C; ACE's job gate (setting off, job off) still gives no order
--  I. off / a changed get_desired_member_location / a changed _issue_move_event / no topology: NOT applied with its
--     line, nothing wrapped, a C case keeps stock's spot
--  J. a topology error: stock's spot, counted and logged, the proxy destroyed
--  K. the report line
-- Usage: luarun.exe <lua dll> party_spot_fallback_test.lua <stock stonehearth dir> <ACE dir> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): no_fallback, always_fallback, no_party_check, any_order, point_form, default_off, no_tie,
--   keeps_proxy, ignores_span, no_origin, stale_tie, no_root
local K, A, BF_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC = read(BF_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local MUT = {
   no_fallback = { "      return _radiant.csg.Point3(party_spot.x, party_spot.y, party_spot.z)", "      return spot" },
   always_fallback = { "      if psf_connected(entity, proxy, spot) then\n         return 'kept'", "      if false then\n         return 'kept'" },
   no_party_check = { "      elseif psf_connected(entity, proxy, party_spot) then", "      elseif true then" },
   any_order = { "      if command_type == PSF.PARTY and move_type == PSF.MOVE and party ~= nil", "      if command_type == PSF.PARTY and party ~= nil" },
   point_form = { "   return _radiant.sim.topology.are_connected(entity, proxy) and true or false", "   return _radiant.sim.topology.are_connected(entity, p) and true or false" },
   default_off = { "config('party_spot_fallback', true)", "config('party_spot_fallback', false)" },
   no_tie = { "            and rawequal(target, spot) and rawequal(entity, member) then", "            then" },
   keeps_proxy = { "      pcall(radiant.entities.destroy_entity, proxy)", "      local _ = proxy" },
   ignores_span = { "   if not same_span(PC.get_desired_member_location, PSF.PARTY_FILE, 200, 205) then", "   if false then" },
   no_origin = { "            destination_region = PSF.origin, adjacent_region = PSF.origin })", "            })" },
   stale_tie = { "      PSF.member, PSF.party_spot, PSF.spot = nil, nil, nil\n", "" },
   no_root = { "   radiant.entities.add_child(radiant._root_entity, proxy, p)", "   radiant.entities.move_to(proxy, p)" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   BF_SRC, n = BF_SRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: x y z, + ==, tostring, zero; a new object from every operation, as luabind's)
local PM = {}
local P3
PM.__index = { distance_to = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end }
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({ zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end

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

local MOVE, ATTACK_MOVE, HOLD = 'stonehearth:move_party_unit_to_location', 'stonehearth:party_unit_attack_location', 'stonehearth:party_unit_hold_location'
local W
local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, now = 1000, next_id = 0, created = {}, asked = {}, point_asked = 0,
         reach = {}, standable = {}, subspace = {}, setting = true, job_on = true, topo_error = nil }
   local root = { root = true, is_entity = true }
   function root:get_id() return 1 end
   function root:is_valid() return true end
   W.root = root
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true, comps = {}, is_entity = true }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_uri() return 'test:' .. kind end
      function e:get_component(n) return self.comps[n] end
      function e:add_component(n) self.comps[n] = self.comps[n] or {}; return self.comps[n] end
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      return e
   end
   -- a member: the AI's task groups make order tasks (recorded on the task), ACE's work order (job on / off)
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
      om = { Entity = {} },
      sim = {
         alloc_region3 = function()
            local r = { points = {} }
            function r:modify(fn) fn({ add_point = function(_, p) r.points[#r.points + 1] = p end }) end
            W.region = r
            return r
         end,
         topology = {
            -- entity form: the proxy's adjacent region (its destination's, in world space; none: the four cells around
            -- it) clipped to cells the unit can stand on, then connected per cell; point form: the cell itself, no clip
            are_connected = function(a, b)
               if W.topo_error then error(W.topo_error) end
               local function conn(p) local r = W.reach[a.id]; local v = r and r[key(p)]; if v == nil then return true end return v end
               if getmetatable(b) == PM then
                  W.point_asked = W.point_asked + 1
                  return W.subspace[key(b)] ~= false and conn(b)
               end
               W.asked[#W.asked + 1] = { unit = a, proxy = b, at = b.loc and P3(b.loc.x, b.loc.y, b.loc.z), parent = b.parent }
               local cells = {}
               local d = b.dest
               if d and d.adj and #d.adj.points == 1 and d.adj.points[1] == Point3.zero then
                  cells[1] = b.loc
               elseif b.loc then
                  for _, o in ipairs({ P3(1, 0, 0), P3(-1, 0, 0), P3(0, 0, 1), P3(0, 0, -1) }) do cells[#cells + 1] = b.loc + o end
               end
               for _, c in ipairs(cells) do
                  if W.standable[key(c)] ~= false and conn(c) then return true end
               end
               return false
            end,
            are_strictly_connected = function() return true end,
            on_topology_processed = function() return { destroy = function() end } end,
         },
      },
   }
   local logger = {}
   for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do logger[n] = function() return logger end end
   local validator = { expect_argument_types = function() end, expect = { table = { types = function() end } }, optional = function(t) return t end }
   _G.radiant = {
      class = class,
      _root_entity = root,
      validator = validator,
      mixin = function() end,
      log = { create_logger = function() return logger end, write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(k, d)
                  local short = k:gsub('^mods%.stonehearth_expanded_bugfix%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end,
               is_a = function(v, cls) if cls == Point3 then return getmetatable(v) == PM end return type(v) == 'table' and v.is_entity == true end,
               is_string = function(v) return type(v) == 'string' end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end,
                 trigger_async = function(o, ev) W.events = (W.events or 0) + 1 end, trigger = function() end },
      get_realtime = function() return W.now end,
      set_realtime_timer = function() return { destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
      on_game_loop_once = function() end,
      gamestate = { set_timer = function() return { destroy = function() end } end, now = function() return 0 end },
      resources = { load_json = function() return nil end },
      terrain = { get_direct_path_end_point = function(from, to, entity, flag)
                     local c = W.cut and W.cut[key(to)]
                     if c then return P3(c.x, c.y, c.z) end
                     return P3(to.x, to.y, to.z)              -- (a new object, as the engine's)
                  end },
      entities = {
         create_entity = function(uri, options)
            local e = W.entity('proxy', nil)
            e.uri, e.options = uri, options
            if options and options.destination_region then e.dest = { region = options.destination_region, adj = options.destination_region } end
            if options and options.adjacent_region then e.dest = e.dest or {}; e.dest.adj = options.adjacent_region end
            W.created[#W.created + 1] = e
            return e
         end,
         destroy_entity = function(e) e.valid = false; e.destroyed = (e.destroyed or 0) + 1 end,
         add_child = function(parent, child, location) child.parent = parent; if location then child.loc = P3(location.x, location.y, location.z) end end,
         move_to = function(e, location) e.loc = P3(location.x, location.y, location.z) end,
         get_world_grid_location = function(e) return e.loc end,
         distance_between = function(a, b)
            local pa = getmetatable(a) == PM and a or a.loc
            local pb = getmetatable(b) == PM and b or b.loc
            return pa:distance_to(pb)
         end,
         get_player_id = function() return 'player_1' end,
         is_entity = function(e) return type(e) == 'table' and e.is_entity == true end,
      },
      mods = { load_script = function(p) error('not stubbed ' .. p) end, require = function(name) return W.modules[name] end },
   }
   _G.stonehearth = {
      constants = { patrolling = { SPACING = 3 } },
      combat = { set_primary_target = function() end },
      client_state = { get_client_gameplay_setting = function() return W.setting end },
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end },
   }
   _G.__T = {}
   __T.CombatCommands = assert(loadstring(read(K .. '/lib/combat_commands/combat_commands_lib.lua'), '@stonehearth/lib/combat_commands/combat_commands_lib.lua'))()
   local cscs_header = "local CombatServerCommandsService = {}; CombatServerCommandsService.__index = CombatServerCommandsService; local Point3 = _radiant.csg.Point3; local Entity = _radiant.om.Entity; local CombatCommands = __T.CombatCommands; local validator = radiant.validator; local INDIVIDUAL, PARTY = 'individual', 'party'; local log = radiant.log.create_logger('combat_server_commands')"
   local cscs_path, cscs_chunk = K .. '/services/server/combat_server_commands/combat_server_commands_service.lua', 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
   local CSCS_SPANS = { { 61, 71 }, { 171, 210 }, { 222, 250 }, { 351, 367 }, { 487, 505 }, { 513, 556 }, { 564, 648 }, { 653, 666 }, { 679, 684 }, { 707, 756 } }
   local function cscs(bump)
      local C = at_lines(cscs_path, cscs_chunk, cscs_header, CSCS_SPANS, 'CombatServerCommandsService', bump)
      -- the banner (stock _place_marker / _remove_marker make ghost entities and effects): the party marker only
      function C:_place_marker(entity, location_info, command, command_type, banner_info)
         if command_type == 'party' and not self._sv.party_markers[entity:get_id()] then
            local ghost = W.entity('banner', P3(location_info.location.x, location_info.location.y, location_info.location.z))
            self._sv.party_markers[entity:get_id()] = { ghost = ghost, event_type = command, complete_count = 0 }
         end
      end
      function C:_remove_marker(entity_id, info, command_type)
         if command_type ~= 'individual' and info and info.party then self._sv.party_markers[info.party:get_id()] = nil end
      end
      return C
   end
   local party_header = "local PartyComponent = {}; PartyComponent.__index = PartyComponent; local Point3 = _radiant.csg.Point3"
   local pc_path, pc_chunk = K .. '/components/party/party_component.lua', 'stonehearth/components/party/party_component.lua'
   local PC_SPANS = { { 93, 95 }, { 157, 171 }, { 200, 251 } }
   W.CSCS = cscs(opts.changed_move and 351 or nil)
   W.CSCS_REF = cscs()
   W.PC = at_lines(pc_path, pc_chunk, party_header, PC_SPANS, 'PartyComponent', opts.changed_spot and 200 or nil)
   W.PC_REF = at_lines(pc_path, pc_chunk, party_header, PC_SPANS, 'PartyComponent')
   W.orig = { spot = W.PC.get_desired_member_location, move = W.CSCS._issue_move_event, party_cmd = W.CSCS._issue_individual_party_command }
   if opts.no_topology then _radiant.sim.topology.are_connected = nil end
   local function mix_ace()
      __T.CSCS = W.CSCS
      local Ace = load_file(A .. '/monkey_patches/ace_combat_server_commands_service.lua', 'stonehearth_ace/monkey_patches/ace_combat_server_commands_service.lua',
                            'local CombatServerCommandsService = __T.CSCS')
      for k, v in pairs(Ace) do if type(v) == 'function' and k:sub(1, 2) ~= '__' then W.CSCS[k] = v end end
      W.ace_mixed = true
   end
   local function service(C) return setmetatable({ _tasks_by_entity = {}, _sv = { individual_commands = {}, party_commands = {}, party_markers = {}, individual_markers = {}, targeted_entities = {} },
                                                   __saved_variables = { mark_changed = function() end }, _enable_new_combat_orders = true }, C) end
   W.svc, W.svc_ref = service(W.CSCS), service(W.CSCS_REF)
   W.modules = { ['stonehearth.services.server.combat_server_commands.combat_server_commands_service'] = W.CSCS,
                 ['stonehearth.components.party.party_component'] = W.PC }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace == 'first' then mix_ace() end
   W.bf_required_loaded()
   if opts.ace == 'after' then mix_ace() end
   _G.aoc = nil
   W.PSF = stonehearth_expanded_bugfix._party_spot_fallback
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count_lines(s) local c = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then c = c + 1 end end return c end

-- a party of n members (patched and reference components share one _sv, as one party), members around (0, 10, 0)
local function make_party(n)
   local P = { members = {}, party = W.entity('party', nil), party_ref = W.entity('party', nil) }
   local sv = { members = {}, party_size = 0 }
   P.pc = setmetatable({ _sv = sv, _entity = P.party }, W.PC)
   P.pc_ref = setmetatable({ _sv = sv, _entity = P.party_ref }, W.PC_REF)
   P.party.comps['stonehearth:party'] = P.pc
   P.party_ref.comps['stonehearth:party'] = P.pc_ref
   function P.add(m) sv.members[m:get_id()] = { entity = m }; sv.party_size = sv.party_size + 1; P.members[#P.members + 1] = m; m.party = P.party end
   for i = 1, n do P.add(W.member(P3(i * 2, 10, 0))) end
   return P
end
local LOC = { location = P3(100, 10, 100), rotation = 0 }
local BANNER = { banner = 'stonehearth:party_command_marker' }
-- the party move order through stock's call handler, on both services
local function order(P, event)
   event = event or MOVE
   local handler = event == MOVE and 'move_party_to_target_location' or event == ATTACK_MOVE and 'party_attack_target_location' or 'party_hold_target_location'
   W.svc[handler](W.svc, {}, {}, P.party, LOC, BANNER)
   W.svc_ref[handler](W.svc_ref, {}, {}, P.party_ref, LOC, BANNER)
end
local function task_spot(svc, m) local r = svc._tasks_by_entity[m:get_id()]; return r and r.task and r.task.args and r.task.args.location end
local function record_spot(svc, m) local r = svc._tasks_by_entity[m:get_id()]; return r and r.data and r.data.target end
local function saved_spot(svc, m) local c = svc._sv.party_commands[m:get_id()]; return c and c.target end
local function same_as_ref(m)
   local a, b = task_spot(W.svc, m), task_spot(W.svc_ref, m)
   return a ~= nil and b ~= nil and a == b and record_spot(W.svc, m) == b and saved_spot(W.svc, m) == b
end
local function at_party_spot(m)
   local a = task_spot(W.svc, m)
   return a ~= nil and a == LOC.location and record_spot(W.svc, m) == LOC.location and saved_spot(W.svc, m) == LOC.location
end
local function no_live_proxies()
   for _, p in ipairs(W.created) do if p.valid or p.destroyed ~= 1 then return false end end
   return true
end

-- A ------------------------------------------------------------------------------------------------------------------
world()
expect(has('party_spot_fallback: applied'), 'A: applied')
expect(has('party_spot_fallback: on (a party member whose formation spot for a move order is not connected to it goes to the party\'s own spot when that one is)'), 'A: the on line')
expect(W.PC.get_desired_member_location ~= W.orig.spot and W.PC.get_desired_member_location == W.PSF.fns.spot, 'A: get_desired_member_location wrapped')
expect(W.CSCS._issue_move_event ~= W.orig.move and W.CSCS._issue_move_event == W.PSF.fns.move, 'A: _issue_move_event wrapped')
expect(W.CSCS._issue_individual_party_command == W.orig.party_cmd, 'A: _issue_individual_party_command left as it is')
expect(W.region and #W.region.points == 1 and W.region.points[1] == Point3.zero, 'A: the one-cell origin region')

-- B ------------------------------------------------------------------------------------------------------------------
local P = make_party(4)
order(P)
for i, m in ipairs(P.members) do
   expect(same_as_ref(m), 'B: member ' .. i .. ' keeps stock\'s spot (' .. tostring(task_spot(W.svc, m)) .. ' vs ' .. tostring(task_spot(W.svc_ref, m)) .. ')')
   local r = W.svc._tasks_by_entity[m:get_id()]
   expect(r and r.task.name == 'stonehearth:goto_location_ignoring_threats' and r.task.args.reason == 'combat command' and r.task.started, 'B: member ' .. i .. ': the stock order task')
end
expect(W.PSF.n.checked == 4 and W.PSF.n.kept == 4 and W.PSF.n.fallback == 0, 'B: 4 checked, 4 kept (' .. W.PSF.n.checked .. ', ' .. W.PSF.n.kept .. ')')
expect(#W.created == 4 and #W.asked == 4 and W.point_asked == 0, 'B: one proxy and one entity-form question per member (' .. #W.created .. ', ' .. #W.asked .. ', point ' .. W.point_asked .. ')')
local okp = true
for i, q in ipairs(W.asked) do
   local p = q.proxy
   local want = task_spot(W.svc, q.unit)
   if not (q.unit.kind == 'member' and p.uri == 'stonehearth:object:transient' and p.dest and p.dest.region == W.region and p.dest.adj == W.region
           and q.parent == W.root and q.at == want) then okp = false end
end
expect(okp, 'B: each proxy = the order\'s (transient, destination + adjacent = the origin cell, under the root at the spot), asked for its member')
expect(no_live_proxies(), 'B: every proxy destroyed once')
expect(not has('its order goes there') and not has('neither its formation spot'), 'B: nothing logged per member')

-- C ------------------------------------------------------------------------------------------------------------------
world()
P = make_party(4)
local m2, m3 = P.members[2], P.members[3]
local s2 = P.pc_ref:get_desired_member_location(LOC.location, m2)
local s3 = P.pc_ref:get_desired_member_location(LOC.location, m3)
W.reach[m2.id] = { [key(s2)] = false }                     -- m2: its spot's colour differs from its own
W.standable[key(s3)] = false                               -- m3: its spot has a subspace but is no place it can stand
order(P)
expect(at_party_spot(m2), 'C: m2 goes to the party\'s spot (' .. tostring(task_spot(W.svc, m2)) .. ', stock ' .. tostring(s2) .. ')')
expect(at_party_spot(m3), 'C: m3 (not standable for it) goes to the party\'s spot (' .. tostring(task_spot(W.svc, m3)) .. ')')
expect(same_as_ref(P.members[1]) and same_as_ref(P.members[4]), 'C: the others keep stock\'s spot')
expect(task_spot(W.svc_ref, m2) == s2 and task_spot(W.svc_ref, m3) == s3, 'C: (the reference keeps stock\'s spots)')
expect(rawequal(task_spot(W.svc, m2), saved_spot(W.svc, m2)) and not rawequal(task_spot(W.svc, m2), task_spot(W.svc, m3)), 'C: each member its own spot object')
expect(W.PSF.n.fallback == 2 and W.PSF.n.kept == 2 and W.PSF.n.checked == 4, 'C: counted 2 fallbacks, 2 kept')
expect(has('party_spot_fallback: member' .. m2.id .. ': its formation spot ' .. tostring(s2) .. ' is not connected to it (topology), the party\'s own spot (100,10,100) is: its order goes there (1 times)'), 'C: the fallback logged')
expect(no_live_proxies(), 'C: every proxy destroyed once')
-- stock's arrival check at the party's spot: the order ends there, the party marker counts it
m2.loc = P3(100, 10, 100.5)
W.svc:check_command_complete(m2, MOVE)
expect(W.svc._sv.party_commands[m2.id] == nil and W.svc._tasks_by_entity[m2.id] == nil, 'C: stock completes m2\'s order at the party\'s spot')
expect(W.svc._sv.party_markers[P.party:get_id()] and W.svc._sv.party_markers[P.party:get_id()].complete_count == 1, 'C: the party marker counts it')

-- D ------------------------------------------------------------------------------------------------------------------
world()
P = make_party(3)
local m1 = P.members[1]
local s1 = P.pc_ref:get_desired_member_location(LOC.location, m1)
W.reach[m1.id] = { [key(s1)] = false, [key(LOC.location)] = false }
order(P)
expect(same_as_ref(m1), 'D: neither connected: stock\'s spot')
expect(W.PSF.n.neither == 1 and W.PSF.n.fallback == 0 and W.PSF.n.kept == 2, 'D: counted neither')
expect(has('party_spot_fallback: member' .. m1.id .. ' at (2,10,0): neither its formation spot ' .. tostring(s1) .. ' nor the party\'s spot (100,10,100) is connected to it (topology): stock\'s spot, the order waits as stock (1 times)'), 'D: logged')
expect(#W.asked == 4 and no_live_proxies(), 'D: both spots asked for m1, proxies destroyed')

-- E ------------------------------------------------------------------------------------------------------------------
world()
P = make_party(3)
P.pc._patrol_lead = P.members[2]; P.pc_ref._patrol_lead = P.members[2]
W.reach[P.members[2].id] = { [key(LOC.location)] = false }
order(P)
expect(same_as_ref(P.members[2]) and task_spot(W.svc, P.members[2]) == LOC.location, 'E: the patrol lead keeps the party\'s spot')
expect(W.PSF.n.same == 1 and W.PSF.n.checked == 2 and #W.created == 2, 'E: no check, no proxy for it (same ' .. W.PSF.n.same .. ', proxies ' .. #W.created .. ')')

-- F ------------------------------------------------------------------------------------------------------------------
for _, ev in ipairs({ ATTACK_MOVE, HOLD }) do
   world()
   P = make_party(3)
   for _, m in ipairs(P.members) do W.reach[m.id] = { [key(P.pc_ref:get_desired_member_location(LOC.location, m))] = false } end
   order(P, ev)
   local all = true
   for _, m in ipairs(P.members) do if not same_as_ref(m) then all = false end end
   expect(all, 'F: ' .. ev .. ': stock\'s spots')
   expect(#W.asked == 0 and #W.created == 0 and W.PSF.n.checked == 0, 'F: ' .. ev .. ': no topology question, no proxy')
end
world()
P = make_party(3)
local ma, mb = P.members[1], P.members[2]
local walk = P.pc:get_desired_member_location(LOC.location, ma)          -- a formation walk asks for a spot
W.reach[ma.id] = { [key(walk)] = false }
expect(#W.asked == 0 and W.PSF.n.checked == 0, 'F: a formation walk\'s spot: no question')
W.svc:_issue_move_event(mb, walk, MOVE, 'party', P.party)                 -- another member handed that spot object
expect(task_spot(W.svc, mb) == walk and W.PSF.n.checked == 0, 'F: another member\'s spot: untouched')
local s = P.pc:get_desired_member_location(LOC.location, ma)
W.svc:_issue_move_event(P.members[3], P3(5, 10, 5), 'stonehearth:move_unit_to_location', 'individual', nil)
W.svc._tasks_by_entity[ma.id] = nil
W.svc:_issue_move_event(ma, s, MOVE, 'party', P.party)                    -- the same spot object handed on later
expect(task_spot(W.svc, ma) == s and W.PSF.n.checked == 0, 'F: a party move handed on without a fresh spot (stale tie): untouched')
W.svc._tasks_by_entity[ma.id] = nil
W.svc:_issue_move_event(ma, P3(7, 10, 7), MOVE, 'party', P.party)         -- another mod's direct call, its own spot
expect(task_spot(W.svc, ma) == P3(7, 10, 7) and W.PSF.n.checked == 0, 'F: another mod\'s direct party move: untouched')
local mi = W.member(P3(1, 10, 1))
local si = P.pc:get_desired_member_location(LOC.location, mi)
W.reach[mi.id] = { [key(si)] = false }
W.svc:_issue_move_event(mi, si, 'stonehearth:move_unit_to_location', 'individual', nil)
expect(task_spot(W.svc, mi) == si and W.PSF.n.checked == 0, 'F: an individual move order: untouched')

-- G ------------------------------------------------------------------------------------------------------------------
world()
P = make_party(3)
order(P)
local newbie = W.member(P3(-4, 10, -4))
P.add(newbie)
local sn = P.pc_ref:get_desired_member_location(LOC.location, newbie)
W.reach[newbie.id] = { [key(sn)] = false }
W.svc:apply_party_commands_to_entity(P.party, newbie)
W.svc_ref:apply_party_commands_to_entity(P.party_ref, newbie)
expect(at_party_spot(newbie), 'G: a member who joins: the party\'s spot (' .. tostring(task_spot(W.svc, newbie)) .. ')')
expect(task_spot(W.svc_ref, newbie) == sn, 'G: (the reference: stock\'s spot ' .. tostring(sn) .. ')')
expect(W.PSF.n.fallback == 1, 'G: counted')

-- H ------------------------------------------------------------------------------------------------------------------
for _, when in ipairs({ 'first', 'after' }) do
   world({ ace = when })
   expect(W.ace_mixed and W.CSCS._issue_individual_party_command ~= W.orig.party_cmd, 'H ' .. when .. ': ACE\'s _issue_individual_party_command mixed in')
   expect(has('party_spot_fallback: applied'), 'H ' .. when .. ': applied')
   P = make_party(4)
   local h2 = P.pc_ref:get_desired_member_location(LOC.location, P.members[2])
   W.reach[P.members[2].id] = { [key(h2)] = false }
   W.svc:move_party_to_target_location({}, {}, P.party, LOC, BANNER)
   expect(at_party_spot(P.members[2]), 'H ' .. when .. ': the fallback through ACE\'s party command')
   expect(task_spot(W.svc, P.members[1]) == P.pc_ref:get_desired_member_location(LOC.location, P.members[1]), 'H ' .. when .. ': the others keep stock\'s spot')
   W.setting, W.job_on = false, false
   local P2 = make_party(2)
   W.svc:move_party_to_target_location({}, {}, P2.party, LOC, BANNER)
   expect(task_spot(W.svc, P2.members[1]) == nil and task_spot(W.svc, P2.members[2]) == nil, 'H ' .. when .. ': ACE\'s job gate still gives no order')
end

-- I ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'off', opts = { cfg = { party_spot_fallback = false } }, line = 'party_spot_fallback: NOT applied (off (mods.stonehearth_expanded_bugfix.party_spot_fallback = false; default true))' },
                        { what = 'changed spot', opts = { changed_spot = true }, line = 'party_spot_fallback: NOT applied (PartyComponent:get_desired_member_location is not the stock one (stonehearth/components/party/party_component.lua:200-205))' },
                        { what = 'changed move', opts = { changed_move = true }, line = 'party_spot_fallback: NOT applied (CombatServerCommandsService:_issue_move_event is not the stock one (stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua:351-367))' },
                        { what = 'no topology', opts = { no_topology = true }, line = 'party_spot_fallback: NOT applied (_radiant.sim.topology.are_connected not found)' } }) do
   world(case.opts)
   expect(has(case.line), 'I ' .. case.what .. ': the NOT applied line')
   expect(W.PC.get_desired_member_location == W.orig.spot and W.CSCS._issue_move_event == W.orig.move, 'I ' .. case.what .. ': nothing wrapped')
   if not case.opts.no_topology then
      P = make_party(3)
      local x2 = P.pc_ref:get_desired_member_location(LOC.location, P.members[2])
      W.reach[P.members[2].id] = { [key(x2)] = false }
      order(P)
      expect(task_spot(W.svc, P.members[2]) == x2 and #W.created == 0, 'I ' .. case.what .. ': stock\'s spot')
   end
end
world({ other_mod = true })
expect(has('party_spot_fallback: applied'), 'I the other mod: applied (the other mod has no fix of this bug)')

-- J ------------------------------------------------------------------------------------------------------------------
world()
P = make_party(3)
W.topo_error = 'topology exploded'
order(P)
local allj = true
for _, m in ipairs(P.members) do if not same_as_ref(m) then allj = false end end
expect(allj, 'J: a topology error: stock\'s spots')
expect(W.PSF.n.errors == 3 and #W.created == 3 and no_live_proxies(), 'J: counted, proxies destroyed (' .. W.PSF.n.errors .. ')')
expect(count_lines('party_spot_fallback: the check failed (') == 3 and has('topology exploded'), 'J: logged')

-- K ------------------------------------------------------------------------------------------------------------------
world()
P = make_party(4)
W.reach[P.members[1].id] = { [key(P.pc_ref:get_desired_member_location(LOC.location, P.members[1]))] = false }
order(P)
-- (the first member checked writes the first report at once: which one it is follows the party's member order)
expect(has('party_spot_fallback: 1 party move spots checked: ') and count_lines(' party move spots checked: ') == 1, 'K: the first report at once, one per minute')
W.now = W.now + 61
local PK = make_party(2)
order(PK)
expect(has('party_spot_fallback: 5 party move spots checked: 4 connected (stock\'s spot), 1 not connected -> the party\'s own spot, 0 neither connected (stock\'s spot, the order waits as stock), 0 check errors; 0 were the party\'s spot itself')
       and count_lines(' party move spots checked: ') == 2, 'K: the next report a minute later')

if failures == 0 then print('PASS party_spot_fallback_test' .. (MUTATION and (' (mutation ' .. MUTATION .. ' NOT caught)') or '')) else print(failures .. ' FAILED') end
