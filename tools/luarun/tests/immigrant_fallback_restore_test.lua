-- Offline test for immigrant_fallback_restore (opt-in, exact; forum cross-check 2b #12): the stock part in stonehearth_expanded_bugfix
-- and the ACE part, stonehearth_expanded_ace PATCH 54 wanderer_fallback_restore, one key
-- mods.stonehearth_expanded_bugfix.immigrant_fallback_restore. Loads the REAL stock (stonehearth.smod 1.1.0.949)
-- services/server/game_master/controllers/encounters/add_citizen_encounter.lua and the REAL Workshop ACE 0.9.6.21b
-- data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/add_lone_wanderer.lua. start() makes the searcher
-- (choose_location_outside_town) with a bound callback; a save / load rebuilds the encounter from its _sv (plain fields
-- such as _fallback_location are gone) and the resumed searcher calls the callback again. The engine's topology call and
-- place_entity throw on a nil location, as their bindings do.
--  S1/A1 no load: check_location / set_location / abort as stock (the same fallback spot, the same calls)
--  S2/A2 after a load, check_location: stock calls are_connected(location, nil) (throws); patched works the fallback out
--        again (the same spot start() found) and checks against it; log line
--  S3/A3 after a load, abort: stock places the citizen at nil (throws); patched at the fallback spot
--  S4/A4 on by default, off when set to false; moved stock / ACE functions: not applied
--  A6    another mod loaded first (the twin stand-ins): ours over it, the spot is worked out before the twin is reached
--  S5    (other0992-fixes) with the other mod installed the stock part still applies (the other mod's fix fixes only ACE's wanderer) and a
--        load-resumed stock search works
-- Usage: luarun.exe <lua dll> immigrant_fallback_restore_test.lua <extracted stonehearth.smod root> <Workshop ACE
--        stonehearth_ace dir> <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = stock_no_recompute   the stock part never works the spot out: must FAIL
--   mutation = ace_no_recompute     PATCH 54 never works the spot out: must FAIL
--   mutation = other_standdown        the stock part stands down for the other mod again (the old check): must FAIL
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_FILE = 'stonehearth/services/server/game_master/controllers/encounters/add_citizen_encounter.lua'
local ACE_FILE = 'stonehearth_ace/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/add_lone_wanderer.lua'
local SRC = { stock = read(ROOT .. '/' .. STOCK_FILE), ace = read(ACE_ROOT .. '/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/add_lone_wanderer.lua') }
local BUGFIX_SRC, ACEMOD_SRC = read(BUGFIX_PATH), read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'stock_no_recompute' then
   local n
   BUGFIX_SRC, n = BUGFIX_SRC:gsub('self%._fallback_location = self:_get_fallback_spawn_location%(%)   %-%- as start%(%) does %(:18%)', 'local _ = 0')
   assert(n == 1, 'stock_no_recompute mutation did not apply')
elseif MUTATION == 'ace_no_recompute' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub('self%._fallback_location = self:_get_fallback_spawn_location%(%)   %-%- as _find_spawn_location does %(:72%)', 'local _ = 0')
   assert(n == 1, 'ace_no_recompute mutation did not apply')
elseif MUTATION == 'other_standdown' then
   local n
   BUGFIX_SRC, n = BUGFIX_SRC:gsub('local function fix_immigrant_fallback_restore%(%)\n', 'local function fix_immigrant_fallback_restore()\n   if rawget(_G, PAIRS.OTHER_MOD) ~= nil then return \'another mod is installed\' end\n')
   assert(n == 1, 'other_standdown mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local W
local function noop() end
local SV = { mark_changed = noop }
local P = {}
P.__index = P
P.__tostring = function(p) return string.format('(%g,%g,%g)', p.x, p.y, p.z) end
P.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P) end
local function class() local c = {}; c.__index = c; return c end
local function citizen()
   local e = { placed = nil }
   local task = {}; function task:once() return self end; function task:start() W.trace[#W.trace + 1] = 'task'; return self end
   e.get_component = function(_, n) if n == 'stonehearth:ai' then return { get_task_group = function() return { create_task = function() return task end } end } end end
   e.add_component = function() return { promote_to = noop } end
   return e
end
local function world(cfg)
   W = { log = {}, cfg = cfg or {}, rl = {}, trace = {}, connected = {}, placed = {}, next = 0 }
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3, Cube3 = function(p) return { inflated = function() return {} end } end },
                   sim = { topology = {
                      are_connected = function(a, b, n) W.connected[#W.connected + 1] = b; if b == nil then error('No matching overload found, candidates: are_connected(Point3, Point3, int)') end return true end,
                      are_strictly_connected = function(a, b, n) W.connected[#W.connected + 1] = b; if b == nil then error('No matching overload found, candidates: are_strictly_connected(Point3, Point3, int)') end return true end } } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
      resources = { get_mod_list = function() return { 'radiant', 'stonehearth', 'stonehearth_ace' } end, load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(o, e, a, b) if o == radiant then W.rl[#W.rl + 1] = { ev = e, run = function() if b then b(a) else a() end end } end return { destroy = noop } end },
      bind = function(o, n) return function(...) return o[n](o, ...) end end,
      create_controller = function(name, mn, mx, cb, region, pid)
         assert(name == 'stonehearth:game_master:util:choose_location_outside_town')
         W.searcher = { cb = cb, destroy = noop }
         return W.searcher
      end,
      terrain = {
         get_terrain_component = function() return { get_bounds = function() return { max = { y = 80 } } end } end,
         get_point_on_terrain = function(p) return Point3(p.x, 20, p.z) end,
         find_placement_point = function(p, a, b) return Point3(p.x + 1, p.y, p.z), true end,
         get_entities_in_cube = function() return {} end,
         place_entity = function(e, loc) if loc == nil then error('No matching overload found, candidates: place_entity(Entity, Point3)') end W.placed[#W.placed + 1] = loc end,
      },
      entities = { create_entity = noop, equip_item = noop },
   }
   local pop = { create_new_citizen = function() return citizen() end, show_notification_for_citizen = noop }
   _G.stonehearth = {
      terrain = { get_territory = function() return { get_centroid = function() return { x = 10, y = -4 } end } end, get_sight_radius = function() return 32 end },
      town = { get_town = function() return { get_landing_location = function() return Point3(3, 15, 7) end } end },
      player = { are_player_ids_hostile = function() return false end, get_default_base_job = function() return 'worker' end },
      population = { get_population = function() return pop end },
   }
   local GML = { destroy_node = function() W.trace[#W.trace + 1] = 'destroy_node' end }
   _G.require = function(name)
      if name == 'stonehearth.lib.game_master.game_master_lib' then return GML end
      error('not stubbed: require ' .. name)
   end
end
local function build(opts)
   opts = opts or {}
   world(opts.cfg)
   W.E = assert(loadstring((opts.stock_prefix or '') .. SRC.stock, '@' .. STOCK_FILE))()
   W.A = assert(loadstring((opts.ace_prefix or '') .. SRC.ace, '@' .. ACE_FILE))()
   if opts.pre then opts.pre(W.A) end
   W.stock_cb, W.ace_cb = W.E._find_location_callback, W.A._find_location_callback
   radiant.mods = {
      require = function(p) if p == 'stonehearth.services.server.game_master.controllers.encounters.add_citizen_encounter' then return W.E end return nil end,
      load_script = function(p) if p == ACE_FILE then return W.A end error('not stubbed load_script ' .. tostring(p)) end,
   }
   _G.aoc, _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil, nil
   if opts.other_mod then _G.aoc = {} end
   assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.rl) do if l.ev == 'radiant:required_loaded' then l.run() end end
   W.rl = {}
   assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.rl) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.run() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local CTX = { player_id = 'player_1', arc = { trigger_next_encounter = function() W.next = W.next + 1 end }, encounter = {}, parent_node = {} }
local KINDS = {
   stock = { cls = function() return W.E end, start = function(e) e:start(CTX, {}) end, sv_ok = function(e) return e._sv.ctx ~= nil end },
   ace = { cls = function() return W.A end, start = function(e) e:start(CTX, { title = 'wanderer' }) end, sv_ok = function(e) return e._sv.player_id ~= nil end },
}
local function new(kind)
   local e = setmetatable({ _sv = {}, __saved_variables = SV }, KINDS[kind].cls())
   e:initialize()
   KINDS[kind].start(e)
   return e
end
local function load(kind, e)                            -- the plain fields are gone; the saved searcher keeps a bound callback
   local e2 = setmetatable({ _sv = e._sv, __saved_variables = SV }, KINDS[kind].cls())
   W.searcher.cb = radiant.bind(e2, '_find_location_callback')
   return e2
end
local SPOT = { stock = Point3(11, 20, -4), ace = Point3(4, 20, 7) }   -- the fallback spot each start() finds
local LOC = Point3(90, 20, 90)

for _, kind in ipairs({ 'stock', 'ace' }) do
   for _, on in ipairs({ false, true }) do
      build({ cfg = { ['mods.stonehearth_expanded_bugfix.immigrant_fallback_restore'] = on } })   -- on by default: the stock runs set it false
      local tag = kind .. (on and ' patched' or ' stock')
      if on then
         expect(has(kind == 'stock' and 'immigrant_fallback_restore: applied' or 'wanderer_fallback_restore: on'), tag .. ': applied')
      end
      -- 1: no load
      local e = new(kind)
      expect(e._fallback_location == SPOT[kind], tag .. ': start found the fallback spot')
      W.connected = {}
      expect(W.searcher.cb('check_location', LOC) == true and W.connected[1] == SPOT[kind], tag .. ' 1: check as stock')
      W.searcher.cb('abort')
      expect(W.placed[1] == SPOT[kind], tag .. ' 1: abort places at the fallback spot')
      -- 2: after a load, check_location
      local e2 = load(kind, new(kind))
      W.connected = {}
      local ok, r = pcall(W.searcher.cb, 'check_location', LOC)
      if on then
         expect(ok and r == true and W.connected[1] == SPOT[kind] and e2._fallback_location == SPOT[kind], tag .. ' 2: after a load the spot is worked out again: ' .. tostring(r))
         expect(count('fallback spawn spot was worked out again') == 1 and has('; 1 times)'), tag .. ' 2: one log line')
      else
         expect(not ok and tostring(r):find('No matching overload', 1, true) and W.connected[1] == nil, tag .. ' 2: stock checks against nil (the bug): ' .. tostring(r))
      end
      -- 3: after a load, abort
      W.placed = {}
      load(kind, new(kind))
      local ok3, r3 = pcall(W.searcher.cb, 'abort')
      if on then
         expect(ok3 and W.placed[1] == SPOT[kind], tag .. ' 3: abort after a load places at the fallback spot: ' .. tostring(r3))
      else
         expect(not ok3 and #W.placed == 0, tag .. ' 3: stock places at nil (the bug): ' .. tostring(r3))
      end
      -- set_location after a load needs no fallback
      W.placed = {}
      load(kind, new(kind))
      W.searcher.cb('set_location', LOC)
      expect(W.placed[1] == LOC, tag .. ': set_location after a load places at the found spot')
   end
end
print('S1-S3 / A1-A3 ok')
-- 4
build()
expect(W.E._find_location_callback ~= W.stock_cb and W.A._find_location_callback ~= W.ace_cb
       and has('immigrant_fallback_restore: applied') and has('wanderer_fallback_restore: on'), '4: applied by default (both parts)')
build({ cfg = { ['mods.stonehearth_expanded_bugfix.immigrant_fallback_restore'] = false } })
expect(W.E._find_location_callback == W.stock_cb and W.A._find_location_callback == W.ace_cb
       and count('NOT applied (off (mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = false; default true))') == 2, '4: off when set to false (both parts)')
build({ cfg = { ['mods.stonehearth_expanded_bugfix.immigrant_fallback_restore'] = true }, stock_prefix = '\n', ace_prefix = '\n' })
expect(has('immigrant_fallback_restore: NOT applied (AddCitizenEncounter is not the stock one') and has('wanderer_fallback_restore: NOT applied (AddLoneWanderer is not ACE 0.9.6.21b'), '4: moved files: not applied')
print('S4 / A4 ok')
-- 5: the other mod installed
build({ other_mod = true })
expect(has('immigrant_fallback_restore: applied') and W.E._find_location_callback ~= W.stock_cb, '5: the stock part applies with the other mod installed')
do
   load('stock', new('stock'))
   W.connected = {}
   local ok, r = pcall(W.searcher.cb, 'check_location', LOC)
   expect(ok and r == true and W.connected[1] == SPOT.stock, '5: with the other mod a load-resumed stock search checks against the fallback spot: ' .. tostring(r))
end
print('S5 ok')
-- A6 (2026-12-12): another mod loaded first holds both ACE functions with its fix (stand-ins: our own pass-throughs in a chunk
-- named like the other mod's file; the callback one notes when it is reached with no spot, which is where the twin would restore it)
-- -> ours goes over it and works the spot out first; another mod's callback: not applied
local reached_without_spot = 0
local function v1193_stand_in(A)
   local mk = assert(loadstring('local f, note = ...; return function(self, ...) if note then note(self) end; return f(self, ...) end',
         '@aoc/patches/v1193_wandererfallback.lua'))
   A._find_spawn_location = mk(A._find_spawn_location, nil)
   A._find_location_callback = mk(A._find_location_callback, function(self)
         if self._fallback_location == nil then reached_without_spot = reached_without_spot + 1 end end)
end
build({ pre = v1193_stand_in })
expect(has('wanderer_fallback_restore: on') and has('wanderer_fallback_restore: on (a lone wanderer search resumed after a load gets its fallback spawn spot back; another mod loaded first: its fix stays under ours and finds the spot set)'), 'A6: applied over the twin')
do
   local e = new('ace')
   expect(e._fallback_location == SPOT.ace, 'A6: start (through the twin stand-in) found the fallback spot')
   load('ace', new('ace'))
   W.connected = {}
   local ok, r = pcall(W.searcher.cb, 'check_location', LOC)
   expect(ok and r == true and W.connected[1] == SPOT.ace, 'A6: after a load the spot is worked out again: ' .. tostring(r))
   W.placed = {}
   load('ace', new('ace'))
   W.searcher.cb('abort')
   expect(W.placed[1] == SPOT.ace and reached_without_spot == 0, 'A6: abort at the spot; the twin never reached without one (' .. reached_without_spot .. ')')
end
build({ pre = function(A)
   A._find_location_callback = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/wanderer.lua'))(A._find_location_callback)
end })
expect(has('wanderer_fallback_restore: NOT applied (AddLoneWanderer is not ACE 0.9.6.21b'), 'A6: another mod: not applied')
print('A6 ok')
print('PASS')
