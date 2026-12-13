-- p2_small_bakes_test.lua - offline test of three small bakes of RC 3 round 3, package P2, each patched stock file loaded
-- whole (stock and patched side by side) with the real baked.lua:
--   astar_log_args (exact cost, no switch): components/pathfinder/astar_search.lua :2, :40, :62, :69, :89, with the logger
--     of our shipped radiant log.lua (patches\smod\radiant\modules\log.lua: Log.format, create_logger);
--   swimming_state_forget (save size, no switch): services/server/swimming/swimming_service.lua :5, :69, :78;
--   teleport_retarget (bug fix, switch mods.stonehearth.stonehearth_expanded_teleport_retarget):
--     components/teleportation/teleportation_component.lua :3, :82, :86.
--  A. each file: stock's line count, only those lines differ, the patched functions at stock's lines;
--  B. astar_log_args: random add / remove / solved / exhausted scripts on a fake engine pathfinder at the log levels
--     off, info and spam: the same log lines, engine calls, results and errors as stock (also a nil callback, a nil
--     destination, a false callback); with info off no tostring of the destination or the callback is made;
--     swimming_state_forget: random scripts of movers that enter, walk in and out of water, leave the world alive or
--     destroyed and come back, things without free will (items) picked up and put down again: the same buff state as
--     stock on every entity (buffs component made or not, swimming buff count), the same row for every mover in the
--     world, no row for anything that left (stock keeps them); the only other difference: a thing without free will
--     that leaves alive again gets stock's remove_buff call again (a no-op: its buffs component was made the first time);
--     teleport_retarget: single orders: every call, injection, saved value and mark as stock; a second order while one
--     waits: one injected teleport, it lands on the newest spot (where stock's first run lands too), nothing left behind
--     and no script error (stock leaves the first injection, whose next run fails);
--  C. teleport_retarget switched off / helper missing (require throws, require gives nil): stock exactly;
--     astar_log_args and swimming_state_forget have no switch: with the helper missing the files load and the fixes run;
--  D. ACE 0.9.6.23 mixed in as ACE does (ace_swimming_service.lua replaces _destroy_entity_trace and _set_swimming,
--     ace_teleportation_component.lua wraps set_teleported): swimming is stock's exactly (the fix is not in the slot:
--     ACE's twin lives in stonehearth_expanded_ace), teleport_retarget still holds; the pins of our mods on these files
--     (span checks) are baked_lines_test's;
--  E. the slot check: astar_log_args takes remove_destination back from the twin file listed in own(),
--     swimming_state_forget takes _destroy_entity_trace back from its listed twin without ACE and leaves it in a
--     game with ACE; a file not listed is left; no-switch lines say so;
--  F. mutations (each must FAIL): nilguard | swap | dropremove | noforget | forgetfirst | never | always
-- Usage: luarun.exe <lua dll> p2_small_bakes_test.lua <stock stonehearth folder> <patched stonehearth folder>
--        <baked.lua> <shipped radiant log.lua> [<ACE folder> | -] [mutation]
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'baked_p2_lib.lua')
local STOCK, PATCHED, BAKED_PATH, LOG_PATH, ACE, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
if ACE == '-' then ACE = nil end
local BAKED_SRC, LOG_SRC = L.read(BAKED_PATH), L.read(LOG_PATH)
local F_ASTAR, F_SWIM, F_TELE = 'components/pathfinder/astar_search.lua', 'services/server/swimming/swimming_service.lua',
                                'components/teleportation/teleportation_component.lua'
local SRC = { stock = {}, patched = {} }
for _, f in ipairs({ F_ASTAR, F_SWIM, F_TELE }) do SRC.stock[f] = L.read(STOCK .. '/' .. f); SRC.patched[f] = L.read(PATCHED .. '/' .. f) end
local P0 = { [F_ASTAR] = SRC.patched[F_ASTAR], [F_SWIM] = SRC.patched[F_SWIM], [F_TELE] = SRC.patched[F_TELE] }
local function mut(f, from, to) SRC.patched[f] = L.mutate(SRC.patched[f], from, to) end
if MUTATION == 'nilguard' then
   mut(F_ASTAR, '"adding %s to search (solved_cb:%s)", dst, solved_cb == nil and \'nil\' or solved_cb)', '"adding %s to search (solved_cb:%s)", dst, solved_cb)')
elseif MUTATION == 'swap' then
   mut(F_ASTAR, '"adding %s to search (solved_cb:%s)", dst, solved_cb == nil and \'nil\' or solved_cb)', '"adding %s to search (solved_cb:%s)", solved_cb == nil and \'nil\' or solved_cb, dst)')
elseif MUTATION == 'dropremove' then
   mut(F_ASTAR, '"removing entity %d from search (solved_cb:%s)", id, solved_cb == nil and \'nil\' or solved_cb)', '"removing entity %d from search (solved_cb:%s)", id)')
elseif MUTATION == 'noforget' then
   mut(F_SWIM, '   self._sv.swimming_state[id] = nil   --', '   --')
elseif MUTATION == 'forgetfirst' then   -- the row dropped before the last _set_swimming: it makes a new row and an extra remove_buff
   mut(F_SWIM, '   if entity and entity:is_valid() then\n      self:_set_swimming(entity, false)\n   end\n   self._sv.swimming_state[id] = nil',
                '   self._sv.swimming_state[id] = nil if entity and entity:is_valid() then\n      self:_set_swimming(entity, false)\n   end\n  ')
elseif MUTATION == 'never' then
   mut(F_TELE, 'if self._injected_ai and stonehearth_expanded_baked_ok', 'if false and stonehearth_expanded_baked_ok')
elseif MUTATION == 'always' then
   mut(F_TELE, 'if self._injected_ai and stonehearth_expanded_baked_ok', 'if stonehearth_expanded_baked_ok')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
L.sandbox()
local expect = L.expect

-- A --------------------------------------------------------------------------------------------------------------------------
L.shape('astar_log_args', SRC.stock[F_ASTAR], P0[F_ASTAR], '2,40,62,69,89', { { 39, 61 }, { 68, 88 } })
L.shape('swimming_state_forget', SRC.stock[F_SWIM], P0[F_SWIM], '5,69,78', { { 64, 77 } })
L.shape('teleport_retarget', SRC.stock[F_TELE], P0[F_TELE], '3,82,86', { { 74, 85 }, { 87, 92 }, { 39, 56 } })

local function quiet_logger() return setmetatable({}, { __index = function() return function(self) return self end end }) end

-- a world for one file: baked.lua, the radiant parts the file uses, optional ACE presence
local function world(opts, extra)
   opts = opts or {}
   local W = L.world(BAKED_SRC, extra)
   W.no_helper = opts.no_helper
   if opts.cfg then for k, v in pairs(opts.cfg) do W.cfg[k] = v end end
   if opts.ace then rawset(getfenv(W.B.own), 'stonehearth_ace', {}) end   -- baked.lua looks for ACE as a global
   return W
end

-- B: astar_log_args --------------------------------------------------------------------------------------------------------------
-- one radiant log module (our shipped log.lua) per world, at a fixed level for the pathfinder's category
local function log_module(level, lines)
   local host = { get_log_level = function(_, cat) return cat:find('astar_path_finder', 1, true) and level or 0 end,
                  log = function(_, cat, lvl, text) lines[#lines + 1] = cat .. ' ' .. lvl .. ' ' .. text end,
                  get_config = function() return nil end }
   local env = L.env({}, { _host = host, __get_current_module_name = function() return 'stonehearth' end })
   local Log = setfenv(assert(loadstring(LOG_SRC, '@radiant/modules/log.lua')), env)()
   rawget(env, 'radiant').log = Log
   return Log
end

local function astar_world(src, level, opts)
   local T = { lines = {}, engine = {}, tostrings = 0, ent_tostrings = 0 }
   local Log = log_module(level, T.lines)
   local next_did = 0
   local function engine_pf(entity, description)
      local pf = { id = #T.engine + 1 }
      local function rec(s) T.engine[#T.engine + 1] = s end
      rec('create ' .. description)
      function pf:set_source(p) rec('source ' .. tostring(p)); return self end
      function pf:set_solved_cb(cb) self.solved = cb; return self end
      function pf:set_search_exhausted_cb(cb) self.exhausted = cb; return self end
      function pf:set_is_managed(m) rec('managed ' .. tostring(m)); return self end
      function pf:add_destination(d) next_did = next_did + 1; rec('add ' .. d:get_id() .. ' -> ' .. next_did); return next_did end
      function pf:remove_destination(did) rec('remove ' .. tostring(did)) end
      function pf:start() rec('start') end
      function pf:destroy() rec('destroy'); self.dead = true end
      function pf:get_id() return 40 + self.id end
      function pf:get_name() return 'pf' .. self.id end
      function pf:get_progress() return 'p' end
      T.last_pf = pf
      return pf
   end
   local function rclass()   -- radiant.class(): calling the class makes an instance and runs __init
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end return o end })
   end
   local W = world(opts, { class = rclass, log = { create_logger = function(name) return Log.create_logger(name) end },
                           size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end })
   local tostring_ = tostring
   local AS = L.load(W, src, 'stonehearth/' .. F_ASTAR,
                     { _radiant = { sim = { create_astar_path_finder = engine_pf } },
                       tostring = function(v) T.tostrings = T.tostrings + 1; return tostring_(v) end })
   T.W, T.AS = W, AS
   return T
end

local ENT = {}
ENT.__index = ENT
ENT.__tostring = function(e) e.T.ent_tostrings = e.T.ent_tostrings + 1; return 'Entity(' .. e.id .. ')' end
function ENT:get_id() return self.id end
local function ent(T, id) return setmetatable({ id = id, T = T }, ENT) end

-- runs one script in a stock and a patched world; returns the two records
local function astar_script(seed, level, opts, edge)
   local out = {}
   -- the callbacks are shared by both worlds: they are table keys (solved_cbs, exhausted_cbs), so the same objects give the
   -- same pairs order in both, and the same text in the log lines
   -- the collector is stopped while the two worlds run: stock's pairs over the callbacks (:126-129, :146-153) follows
   -- the node layout of those tables, which a collection changes (a removed key turns into a dead key and a later insert
   -- of it may take another node); the patched file allocates fewer strings, so the collector runs at other moments.
   -- A different collector timing is allowed (same logic); the test compares the logic.
   collectgarbage('collect'); collectgarbage('stop')
   local CUR
   local cbs = {}
   for i = 1, 6 do cbs[i] = function() CUR.engine[#CUR.engine + 1] = 'cb' .. i end end
   for _, side in ipairs({ 'stock', 'patched' }) do
      local rnd = L.lcg(seed)
      local T = astar_world(SRC[side][F_ASTAR], level, side == 'patched' and opts or nil)
      CUR = T
      local searches, ents = {}, {}
      for i = 1, 3 do searches[i] = T.AS(ent(T, 900 + i), 'loc' .. i, function() T.engine[#T.engine + 1] = 'gone ' .. i end, i == 2) end
      for i = 1, 8 do ents[i] = ent(T, i) end
      local results = {}
      local function call(fn, ...)
         local ok, a = pcall(fn, ...)
         results[#results + 1] = tostring(ok) .. ' ' .. tostring(a)
      end
      local adds = 0
      for step = 1, 300 do
         local s = searches[rnd(3)]
         local r = rnd(10)
         if r <= 5 then
            local cb = cbs[rnd(6)]
            if edge and rnd(25) == 1 then cb = ({ nil, false })[rnd(2)] end
            local d = ents[rnd(8)]
            if edge and rnd(40) == 1 then d = nil end
            adds = adds + 1
            call(s.add_destination, s, d, cb, rnd(2) == 1 and cbs[rnd(6)] or nil)
         elseif r <= 8 then
            local cb = cbs[rnd(6)]
            if edge and rnd(25) == 1 then cb = nil end
            call(s.remove_destination, s, rnd(9), cb, rnd(2) == 1 and cbs[rnd(6)] or nil)
         elseif r == 9 and s._pathfinder and next(s._destinations) then
            local id = next(s._destinations)
            call(s._on_solved, s, { get_destination = function() return ents[id] or ent(T, id) end })
         elseif s._pathfinder then
            call(s._on_exhausted, s)
         end
      end
      out[side] = { lines = table.concat(T.lines, '\n'), engine = table.concat(T.engine, '\n'), results = table.concat(results, '\n'),
                    tostrings = T.tostrings, ent_tostrings = T.ent_tostrings, adds = adds, W = T.W, nlines = #T.lines }
   end
   collectgarbage('restart')
   return out.stock, out.patched
end

for _, level in ipairs({ 0, 5, 9 }) do
   for _, seed in ipairs({ 7, 77, 777 }) do
      for _, edge in ipairs({ false, true }) do
         local s, p = astar_script(seed, level, nil, edge)
         local tag = 'B astar_log_args (level ' .. level .. ', seed ' .. seed .. (edge and ', nil / false values' or '') .. ')'
         expect(s.lines == p.lines and (level == 0 or s.nlines > 0), tag .. ': the same log lines (' .. s.nlines .. ' / ' .. p.nlines .. ')')
         if s.lines ~= p.lines then
            local a, b = L.lines(s.lines), L.lines(p.lines)
            for i = 1, math.max(#a, #b) do if a[i] ~= b[i] then print('  line ' .. i .. ':\n    ' .. tostring(a[i]) .. '\n    ' .. tostring(b[i])) break end end
         end
         expect(s.engine == p.engine, tag .. ': the same engine calls')
         expect(s.results == p.results, tag .. ': the same results and errors')
         if level == 0 then
            expect(p.tostrings < s.tostrings and p.ent_tostrings < s.ent_tostrings,
                   tag .. ': fewer tostring calls (' .. s.tostrings .. ' / ' .. p.tostrings .. '; entity ' .. s.ent_tostrings .. ' / ' .. p.ent_tostrings .. ')')
         end
      end
   end
end
do   -- the nil callback case on its own, at info: stock writes the line and then fails at :55; so does the patched file
   local s, p = astar_script(5, 5, nil, true)
   expect(s.results:find('table index is nil', 1, true) ~= nil and s.results == p.results and s.lines:find('(solved_cb:nil)', 1, true) ~= nil
          and s.lines == p.lines, 'B astar_log_args: a nil callback at info: the same line, then the same error at :55')
end
for _, opts in ipairs({ { no_helper = true }, { no_helper = 'nil' } }) do
   local s, p = astar_script(31, 5, opts, true)
   expect(s.lines == p.lines and s.engine == p.engine and s.results == p.results,
          'C astar_log_args: helper missing (' .. tostring(opts.no_helper) .. '): stock\'s lines, calls and results')
end

-- B: swimming_state_forget -------------------------------------------------------------------------------------------------------
local P3 = {}; P3.__index = P3
local Point3 = setmetatable({}, { __call = function(_, x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3) end })
P3.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
Point3.zero = Point3(0, 0, 0)
local C3 = {}; C3.__index = C3
local function Cube3(p) return setmetatable({ min = Point3(p.x, p.y, p.z), max = Point3(p.x + 1, p.y + 1, p.z + 1) }, C3) end
function C3:translated(l) return setmetatable({ min = Point3(self.min.x + l.x, self.min.y + l.y, self.min.z + l.z),
                                                max = Point3(self.max.x + l.x, self.max.y + l.y, self.max.z + l.z) }, C3) end
local MOB = { NONE = 0, TINY = 1, HUMANOID = 2 }

local function swim_world(src, opts)
   local T = { calls = 0, state = {}, scene = { ents = {}, traces = {} }, marks = 0 }
   local function st(e) local x = T.state[e.id]; if not x then x = { comp = false, n = 0 }; T.state[e.id] = x end return x end
   function T.buff_state()      -- every entity's buffs component (made or not) and swimming buff count, by id
      local ids = {}; for id in pairs(T.state) do ids[#ids + 1] = id end; table.sort(ids)
      local t = {}; for _, id in ipairs(ids) do local x = T.state[id]; t[#t + 1] = id .. '=' .. tostring(x.comp) .. '/' .. x.n end
      return table.concat(t, ' ')
   end
   local sc = T.scene
   local water = { get_component = function(_, c) if c == 'stonehearth:water' then return { get_water_level = function() return 10 end } end end }
   local ent_mt = { __index = {
      get_id = function(e) return e.id end,
      is_valid = function(e) return e.valid end,
      add_component = function(e, c) return { get_mob_collision_type = function() return e.mob end } end } }
   T.new_ent = function(id, free_will, mob, category) return setmetatable({ id = id, valid = true, free_will = free_will, mob = mob, category = category, loc = Point3(5, 0, 0) }, ent_mt) end
   local W = world(opts, {
      log = { create_logger = quiet_logger },
      entities = {
         has_free_will = function(e) return e.free_will end,
         get_entity = function(id) return sc.ents[id] end,
         get_world_grid_location = function(e) return e.loc end,
         add_buff = function(e, b) T.calls = T.calls + 1; local x = st(e); x.comp = true; if b == 'stonehearth:buffs:swimming' then x.n = x.n + 1 end end,
         remove_buff = function(e, b) T.calls = T.calls + 1; local x = st(e); x.comp = true; if b == 'stonehearth:buffs:swimming' then x.n = 0 end end,   -- entities.lua:814-822: add_component, then all stacks
         has_buff = function() return false end,
         get_category = function(e) return e.category end,
         trace_grid_location = function(e)
            local tr = {}
            function tr:on_changed(fn) self.fn = fn; return self end
            function tr:push_object_state() self.fn(e.loc); return self end
            function tr:destroy() self.dead = true; if sc.traces[e.id] == self then sc.traces[e.id] = nil end end
            sc.traces[e.id] = tr
            return tr
         end },
      terrain = { get_entities_in_cube = function(cube) if cube.min.x < 0 then return { [999] = water } end return {} end },
      _root_entity = { add_component = function() return { trace_children = function()
         local tc = {}
         function tc:on_added(fn) sc.on_added = fn; return self end
         function tc:on_removed(fn) sc.on_removed = fn; return self end
         function tc:push_object_state() return self end
         return tc
      end } end },
   })
   local csg = { Point3 = Point3, Cube3 = Cube3, Region3 = {} }
   local SS = L.load(W, src, 'stonehearth/' .. F_SWIM, { class = L.class, _radiant = { csg = csg, om = { Mob = MOB } } })
   if opts and opts.ace_src then   -- ACE's monkey patch, mixed in as ACE does (radiant.mixin)
      local Ace = L.load(W, opts.ace_src, 'stonehearth_ace/monkey_patches/ace_swimming_service.lua', { class = L.class },
                         { ['stonehearth.services.server.swimming.swimming_service'] = SS })
      for k, v in pairs(Ace) do if type(v) == 'function' and k ~= '__index' then SS[k] = v end end
   end
   local sv = {}
   T.svc = L.new(SS, { __saved_variables = { get_data = function() return sv end, mark_changed = function() T.marks = T.marks + 1 end } })
   T.svc:initialize()
   T.sv, T.W, T.SS = sv, W, SS
   return T
end

local function swim_script(seed, opts_s, opts_p, steps)
   local rnd = L.lcg(seed)
   local S, P = swim_world(SRC.stock[F_SWIM], opts_s), swim_world(SRC.patched[F_SWIM], opts_p)
   local bad_rows, bad_buffs, leaked_p, next_id = 0, 0, 0, 1
   local present, known = {}, {}
   local function both(f) f(S); f(P) end
   for step = 1, steps do
      local r = rnd(100)
      if r <= 20 then                                       -- a new mover (or a thing without free will) enters
         local id = next_id; next_id = next_id + 1
         local fw, mob = rnd(5) ~= 1, rnd(3) - 1
         local cat = rnd(4) == 1 and 'aquatic' or 'person'
         both(function(T) local e = T.new_ent(id, fw, mob, cat); T.scene.ents[id] = e; T.scene.on_added(id, e) end)
         present[id], known[id] = true, true
      elseif r <= 70 then                                   -- a mover walks (into or out of the water at x < 0)
         local ids = {}; for id in pairs(present) do ids[#ids + 1] = id end; table.sort(ids)
         if #ids > 0 then
            local id = ids[rnd(#ids)]
            local x = rnd(20) - 10
            both(function(T) local e = T.scene.ents[id]; e.loc = Point3(x, 0, 0); local tr = T.scene.traces[id]; if tr then tr.fn(e.loc) end end)
         end
      elseif r <= 82 then                                   -- it leaves the world alive (picked up, moved into a container)
         local ids = {}; for id in pairs(present) do ids[#ids + 1] = id end; table.sort(ids)
         if #ids > 0 then local id = ids[rnd(#ids)]; both(function(T) T.scene.on_removed(id) end); present[id] = nil end
      elseif r <= 90 then                                   -- it dies: destroyed, then removed
         local ids = {}; for id in pairs(present) do ids[#ids + 1] = id end; table.sort(ids)
         if #ids > 0 then
            local id = ids[rnd(#ids)]
            both(function(T) T.scene.ents[id].valid = false; T.scene.ents[id] = nil; T.scene.on_removed(id) end)
            present[id], known[id] = nil, nil
         end
      else                                                  -- one that left alive comes back
         local ids = {}; for id in pairs(known) do if not present[id] then ids[#ids + 1] = id end end; table.sort(ids)
         if #ids > 0 then local id = ids[rnd(#ids)]; both(function(T) T.scene.on_added(id, T.scene.ents[id]) end); present[id] = true end
      end
      for id in pairs(present) do   -- a mover's row (its trace reads it); a thing without free will has no trace
         if S.scene.ents[id].free_will and S.sv.swimming_state[id] ~= P.sv.swimming_state[id] then bad_rows = bad_rows + 1 end
      end
      if S.buff_state() ~= P.buff_state() then bad_buffs = bad_buffs + 1 end
   end
   for id in pairs(P.sv.swimming_state) do if not present[id] then leaked_p = leaked_p + 1 end end
   local leaked_s = 0
   for id in pairs(S.sv.swimming_state) do if not present[id] then leaked_s = leaked_s + 1 end end
   return bad_rows, bad_buffs, leaked_s, leaked_p, S, P
end

for _, seed in ipairs({ 3, 33, 333, 3333 }) do
   local br, bb, ls, lp, S, P = swim_script(seed, nil, nil, 600)
   local tag = 'B swimming_state_forget (seed ' .. seed .. ')'
   expect(br == 0, tag .. ': the same row as stock for every mover (free will) in the world (' .. br .. ' differ)')
   expect(bb == 0, tag .. ': the same buff state as stock on every entity (' .. bb .. ' steps differ)')
   print(string.format('  %s: buff calls %d stock, %d patched (no-op remove_buff calls on things that leave alive again)', tag, S.calls, P.calls))
   expect(lp == 0 and ls > 0, tag .. ': no row for a mover that left (stock keeps ' .. ls .. ', patched ' .. lp .. ')')
   expect(S.marks == P.marks, tag .. ': the same marks')
end
for _, opts in ipairs({ { no_helper = true }, { no_helper = 'nil' } }) do
   local br, bb, ls, lp = swim_script(8, nil, opts, 400)
   expect(br == 0 and bb == 0 and lp == 0 and ls > 0, 'C swimming_state_forget (no switch): helper missing (' .. tostring(opts.no_helper) .. '): the file loads, the fix still runs (rows left ' .. ls .. ' / ' .. lp .. ')')
end

-- B: teleport_retarget ---------------------------------------------------------------------------------------------------------
local function tele_world(src, opts)
   opts = opts or {}
   local T = { live = {}, injected = 0, errors = 0, landed = {}, marks = 0, day = 0, alarms = {}, stats = 0 }
   local W = world(opts, { log = { create_logger = quiet_logger },
                           entities = { get_entity_data = function() return 2 end },
                           mods = { require = function() return T.TC end } })
   local stonehearth = {
      calendar = { get_elapsed_days = function() return T.day end,
                   set_alarm = function(_, _, fn) local a = { fn = fn }; T.alarms[#T.alarms + 1] = a; function a:destroy() self.dead = true end; return a end },
      ai = { inject_ai = function(_, entity, ai)
         T.injected = T.injected + 1
         local h = { n = T.injected, action = ai.actions[1] }
         function h:destroy() for i, x in ipairs(T.live) do if x == self then table.remove(T.live, i) end end end
         T.live[#T.live + 1] = h
         return h
      end } }
   T.TC = L.load(W, src, 'stonehearth/' .. F_TELE, { class = L.class, stonehearth = stonehearth, _radiant = { csg = { Point3 = Point3 } } })
   if opts.ace_src then
      local Ace = L.load(W, opts.ace_src, 'stonehearth_ace/monkey_patches/ace_teleportation_component.lua', { class = L.class })
      for k, v in pairs(Ace) do if type(v) == 'function' and k ~= '__index' then T.TC[k] = v end end
   end
   local entity = { get_component = function(_, c) if c == 'stonehearth_ace:statistics' then return { increment_stat = function() T.stats = T.stats + 1 end } end end }
   T.c = L.new(T.TC, { _sv = {}, _entity = entity, __saved_variables = { mark_changed = function() T.marks = T.marks + 1 end } })
   T.c:initialize(); T.c:create(); T.c:activate()
   T.W = W
   return T
end

-- the injected teleport action (teleport_action.lua:17-46) run by the AI: the oldest live injection runs
local function run_teleport(T)
   local h = T.live[1]
   if not h then return false end
   local ok = pcall(function()
      local dest = T.c:get_destination()
      if dest == nil then error('place_entity with no location') end     -- radiant.terrain.place_entity(entity, nil)
      T.landed[#T.landed + 1] = tostring(dest)
      T.c:set_teleported()
   end)
   if not ok then T.errors = T.errors + 1; h:destroy() end                  -- a failing action: the AI drops that frame
   return true
end

local function sv_of(T) local s = T.c._sv; return tostring(s.enabled) .. tostring(s.idling) .. tostring(s.on_cooldown) .. tostring(s._last_day_used) end

local function tele_script(seed, doubles, opts_s, opts_p)
   local rnd = L.lcg(seed)
   local S, P = tele_world(SRC.stock[F_TELE], opts_s), tele_world(SRC.patched[F_TELE], opts_p)
   local r = { sv_bad = 0, max_live_p = 0, wrong_spot = 0, last_order = nil, runs = 0, errors_s_first = nil }
   local function both(f) f(S); f(P) end
   for step = 1, 400 do
      local x = rnd(100)
      if x <= 25 and (doubles or #P.live == 0) then
         local loc = Point3(rnd(50), 1, rnd(50))
         r.last_order = tostring(loc)
         both(function(T) T.c:set_teleporting(Point3(loc.x, loc.y, loc.z)) end)
      elseif x <= 60 then
         local np = #P.landed
         both(function(T) run_teleport(T) end)
         if #P.landed > np then r.runs = r.runs + 1; if P.landed[#P.landed] ~= r.last_order then r.wrong_spot = r.wrong_spot + 1 end end
      elseif x <= 80 then
         local idle = rnd(2) == 1
         both(function(T) T.c:set_idle(idle) end)
      else
         both(function(T)
            T.day = T.day + 1
            local a = T.alarms; T.alarms = {}
            for _, al in ipairs(a) do if not al.dead then al.fn() end end
         end)
      end
      if #P.live > r.max_live_p then r.max_live_p = #P.live end
      if S.errors == 0 and sv_of(S) ~= sv_of(P) then r.sv_bad = r.sv_bad + 1 end
   end
   return r, S, P
end

for _, seed in ipairs({ 2, 22, 222 }) do
   local r, S, P = tele_script(seed, false)
   local tag = 'B teleport_retarget, single orders (seed ' .. seed .. ')'
   expect(r.sv_bad == 0 and S.marks == P.marks and S.injected == P.injected and table.concat(S.landed, ' ') == table.concat(P.landed, ' ')
          and S.errors == 0 and P.errors == 0 and r.runs > 0, tag .. ': stock\'s injections, landings, saved values and marks (' .. S.injected .. ' / ' .. P.injected .. ')')
end
for _, seed in ipairs({ 4, 44, 444 }) do
   local r, S, P = tele_script(seed, true)
   local tag = 'B teleport_retarget, second orders (seed ' .. seed .. ')'
   expect(r.max_live_p <= 1 and P.errors == 0 and r.wrong_spot == 0 and r.runs > 0,
          tag .. ': one injection at most, each run lands on the newest spot, no error (live ' .. r.max_live_p .. ', errors ' .. P.errors .. ', wrong ' .. r.wrong_spot .. ')')
   expect(S.errors > 0 or #S.live > 0, tag .. ': stock leaves an injection behind (errors ' .. S.errors .. ', live ' .. #S.live .. ')')
   expect(r.sv_bad == 0, tag .. ': the saved values as stock\'s until stock\'s first failing run')
   if seed == 4 then expect(P.W.has('baked: teleport_retarget: a second teleport order while one was waiting') ~= nil, tag .. ': said (ran)') end
end
for _, c in ipairs({ { 'switch off (0)', { cfg = { ['mods.stonehearth.stonehearth_expanded_teleport_retarget'] = 0 } } },
                     { 'switch off ("false")', { cfg = { ['mods.stonehearth.stonehearth_expanded_teleport_retarget'] = 'false' } } },
                     { 'helper missing (require throws)', { no_helper = true } },
                     { 'helper missing (require gives nil)', { no_helper = 'nil' } } }) do
   local r, S, P = tele_script(4, true, nil, c[2])
   expect(S.injected == P.injected and S.errors == P.errors and #S.live == #P.live and table.concat(S.landed, ' ') == table.concat(P.landed, ' '),
          'C teleport_retarget: ' .. c[1] .. ': stock exactly (' .. S.injected .. ' / ' .. P.injected .. ' injections)')
end

-- D: ACE mixed in -------------------------------------------------------------------------------------------------------------
if ACE then
   local ace_swim = L.read(ACE .. '/monkey_patches/ace_swimming_service.lua')
   local ace_tele = L.read(ACE .. '/monkey_patches/ace_teleportation_component.lua')
   local br, bb, ls, lp, S, P = swim_script(12, { ace_src = ace_swim }, { ace_src = ace_swim, ace = true }, 500)
   expect(br == 0 and bb == 0 and ls == lp, 'D ACE: swimming as stock with ACE exactly (rows left ' .. ls .. ' / ' .. lp .. ')')
   P.W.game_loop()
   expect(P.W.has('baked: swimming_state_forget: NOT in its slot: _destroy_entity_trace is held by stonehearth_ace/monkey_patches/ace_swimming_service.lua') ~= nil,
          'D ACE: the swimming slot line names ACE\'s function')
   local r, S2, P2 = tele_script(44, true, { ace_src = ace_tele }, { ace_src = ace_tele, ace = true })
   expect(r.max_live_p <= 1 and P2.errors == 0 and r.wrong_spot == 0 and P2.stats == #P2.landed and P2.stats > 0,
          'D ACE: teleport_retarget holds under ACE\'s set_teleported (stats ' .. P2.stats .. ', landed ' .. #P2.landed .. ')')
   P2.W.game_loop()
   expect(P2.W.has('baked: teleport_retarget: on (set_teleporting') ~= nil, 'D ACE: teleport_retarget in its slot')
end

-- E: the slot check -----------------------------------------------------------------------------------------------------------------
do
   local T = astar_world(SRC.patched[F_ASTAR], 0)
   local ours = T.AS.remove_destination
   T.AS.remove_destination = L.twin_fn('v326_logargs.lua')
   T.W.game_loop()
   expect(T.AS.remove_destination == ours and T.W.has('baked: astar_log_args: on (no switch; remove_destination') ~= nil
          and T.W.has('took it back from') ~= nil and T.W.has('baked: astar_log_args: on (no switch; add_destination') ~= nil,
          'E astar_log_args: the twin over remove_destination taken back; add_destination in its slot; no-switch lines')
end
do
   local T = astar_world(SRC.patched[F_ASTAR], 0)
   local other = L.twin_fn('v326_logargs.lua')
   T.AS.add_destination = other                                    -- add_destination lists no twin: left
   T.W.game_loop()
   expect(T.AS.add_destination == other and T.W.has('baked: astar_log_args: NOT in its slot: add_destination') ~= nil, 'E astar_log_args: no twin listed for add_destination: left')
end
do
   local T = swim_world(SRC.patched[F_SWIM])
   local ours = T.SS._destroy_entity_trace
   T.SS._destroy_entity_trace = L.twin_fn('v150_wins.lua')
   T.W.game_loop()
   expect(T.SS._destroy_entity_trace == ours and T.W.has('baked: swimming_state_forget: on (no switch; _destroy_entity_trace') ~= nil
          and T.W.has('took it back from') ~= nil, 'E swimming_state_forget: the twin taken back (no ACE)')
end
do
   local T = swim_world(SRC.patched[F_SWIM], { ace = true })
   local twin = L.twin_fn('v150_wins.lua')
   T.SS._destroy_entity_trace = twin
   T.W.game_loop()
   expect(T.SS._destroy_entity_trace == twin and T.W.has('baked: swimming_state_forget: NOT in its slot') ~= nil and T.W.has('in a game with ACE') ~= nil,
          'E swimming_state_forget: in a game with ACE the twin is left')
end
do
   local T = tele_world(SRC.patched[F_TELE])
   local other = L.twin_fn('other_fix.lua')
   T.TC.set_teleporting = other
   T.W.game_loop()
   expect(T.TC.set_teleporting == other and T.W.has('baked: teleport_retarget: NOT in its slot') ~= nil, 'E teleport_retarget: a file not listed is left')
end
do
   local T = tele_world(SRC.patched[F_TELE], { cfg = { ['mods.stonehearth.stonehearth_expanded_teleport_retarget'] = 'off' } })
   T.W.game_loop()
   expect(T.W.has('baked: teleport_retarget: off (') ~= nil, 'E teleport_retarget: switch off: off line')
end

print('ACE: ' .. (ACE and 'mixed in' or 'not loaded'))
L.finish(MUTATION)
