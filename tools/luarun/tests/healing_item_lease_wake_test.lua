-- Offline test for stonehearth_expanded_ace PATCH 106 healing_item_lease_wake (catalogue E16; on by default).
-- Runs ACE's real ai/actions/health/find_healing_item_action.lua (0.9.6.21b or 0.9.6.22, the same file) under its real
-- name and the whole stonehearth_expanded_ace server file; the inventory tracker, healing_lib, leases and the game loop
-- are mocks.
--  A  every matching medicine reserved: ACE alone never chooses after the reservation ends; fixed: one game loop after
--     the release it chooses that medicine (not inside the release itself)
--  B  a release of another lease name: nothing
--  C  stopped before the release: nothing, no listener left
--  D  a free medicine from the start: chosen at once, as ACE, no listener
--  E  released but still not reservable (someone else took it): waits again; the next release chooses it
--  F  a new medicine added while waiting: ACE's own path chooses it, once
--  G  off with 0; a changed ACE file stands it down
--  H  another mod loaded first (the twin stand-ins): ours takes _check_healing_item, the other wrappers stay; another mod: not applied
-- Usage: luarun.exe <lua dll> healing_item_lease_wake_test.lua <ACE stonehearth_ace dir> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): nowake (no listener), noloop (re-checks inside the release), norecord (reserved matches
--   not recorded)
local A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local ACE_PATH = A .. '/ai/actions/health/find_healing_item_action.lua'
local ACE_NAME = 'stonehearth_ace/ai/actions/health/find_healing_item_action.lua'
local ACE_SRC = read(ACE_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   nowake = { "         listeners[i] = radiant.events.listen(item, 'stonehearth:lease_released_entity_provider', released)\n      end\n   end\n   FHI.start_thinking",
              "         local _ = released\n      end\n   end\n   FHI.start_thinking" },
   noloop = { "         self._stonehearth_expanded_heal_timer = radiant.on_game_loop_once('stonehearth_expanded_ace healing item lease wake', function()",
              "         self._stonehearth_expanded_heal_timer = (function(_, f) f(); return { destroy = function() end } end)('x', function()" },
   norecord = { '            if reserved and #reserved < HEAL_WAKE_ITEMS then\n               reserved[#reserved + 1] = item',
                '            if false then\n               reserved[#reserved + 1] = item' },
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
local W
local LEASE = 'ai_reservation'
local function ent(name) local e = { _name = name }; function e:is_valid() return true end; function e:get_id() return name end; return e end
local function listen(obj, ev, a, b)
   local fn = b and function(...) return b(a, ...) end or a
   local l = { obj = obj, ev = ev, fn = fn, alive = true }
   W.listeners[#W.listeners + 1] = l
   return { destroy = function() l.alive = false end }
end
local function fire(obj, ev, args)
   local list = {}
   for _, l in ipairs(W.listeners) do if l.alive and l.obj == obj and l.ev == ev then list[#list + 1] = l end end
   for _, l in ipairs(list) do l.fn(args) end
end
local function alive(ev) local n = 0; for _, l in ipairs(W.listeners) do if l.alive and l.ev == ev then n = n + 1 end end return n end
local function run_loops() local q = W.loops; W.loops = {}; for _, h in ipairs(q) do if h.alive then h.fn() end end end

local function world(config, ace_src, pre)
   W = { log = {}, listeners = {}, loops = {}, config = config or {}, leased = {}, items = {} }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' } }
   local healing_lib = {
      get_conditions_needing_cure = function() return {} end,
      get_filter_guts_health_missing = function() return 'guts', 10 end,
      filter_healing_item = function(item) return item._heals ~= false end,
      make_healing_rater = function() return function(item) return item._rating or 0.5 end end,
   }
   W.tracker = { data = {} }
   function W.tracker:get_tracking_data()
      local d = self.data
      return { each = function() local i = 0; return function() i = i + 1; local it = d[i]; if it then return it:get_id(), it end end end,
               contains = function(_, id) for _, it in ipairs(d) do if it:get_id() == id then return true end end return false end,
               get = function(_, id) for _, it in ipairs(d) do if it:get_id() == id then return it end end end }
   end
   _G.require = function(p)
      if p == 'stonehearth_ace.ai.lib.healing_lib' then return healing_lib end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = {
      constants = { ai = { RESERVATION_LEASE_NAME = LEASE } },
      ai = { can_acquire_ai_lease = function(_, item) return not W.leased[item] end },
      inventory = { get_inventory = function() return { add_item_tracker = function() return W.tracker end } end },
   }
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      entities = { get_player_id = function() return 'p1' end },
      events = { listen = function(obj, ev, a, b)
                    if obj == radiant then W.boot = W.boot or {}; W.boot[#W.boot + 1] = { ev = ev, fn = b and function() b(a) end or a } end
                    return listen(obj, ev, a, b)
                 end },
      on_game_loop_once = function(_, fn) local h = { fn = fn, alive = true }; W.loops[#W.loops + 1] = h; return { destroy = function() h.alive = false end } end,
      get_realtime = function() return 0 end,
      mods = { load_script = function(p)
                  if p == 'stonehearth_ace:actions:health:find_healing_item' or p == ACE_NAME then return W.FHI end
                  return nil
               end,
               require = function(p) if p == 'stonehearth_ace.ai.lib.healing_lib' then return healing_lib end return nil end },
   }
   W.FHI = assert(loadstring(ace_src or ACE_SRC, '@' .. ACE_NAME))()
   if pre then pre(W.FHI) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace_server.lua'))()
   local fixes = stonehearth_expanded_ace._fixes
   W.status = fixes.healing_item_lease_wake()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function action(items)
   W.tracker.data = items
   local outputs = {}
   local ai = { set_think_output = function(_, o) outputs[#outputs + 1] = o end }
   local job = { get_current_job_level = function() return 3 end }
   local healer = ent('healer'); healer.get_component = function(_, c) if c == 'stonehearth:job' then return job end end
   local a = setmetatable({}, { __index = W.FHI })
   a:start_thinking(ai, healer, { target = ent('patient') })
   return a, outputs, ai, healer
end
local function release(item, name) fire(item, 'stonehearth:lease_released_entity_provider', { lease_name = name or LEASE }) end

-- A ----------------------------------------------------------------------------------------------------------------------
for _, on in ipairs({ false, true }) do
   world(on and {} or { ['mods.stonehearth.stonehearth_expanded_healing_item_lease_wake'] = 0 })
   local tonic = ent('tonic'); W.leased[tonic] = true
   local a, out = action({ tonic })
   expect(#out == 0, 'A: nothing chosen while the only medicine is reserved')
   W.leased[tonic] = nil
   release(tonic)
   expect(#out == 0, 'A: nothing chosen inside the release itself')
   run_loops()
   if on then
      expect(#out == 1 and out[1].item == tonic, 'A: fixed: chosen one game loop after the release (' .. #out .. ')')
      local n = stonehearth_expanded_ace._healing_item_lease_wake
      expect(n.waits == 1 and n.woken == 1 and n.found == 1, 'A: counted (' .. n.waits .. '/' .. n.woken .. '/' .. n.found .. ')')
   else
      expect(#out == 0 and W.status:find('off', 1, true), 'A: ACE alone: never chosen after the release (off: ' .. tostring(W.status) .. ')')
   end
   a:stop_thinking()
end
-- B, C, D ----------------------------------------------------------------------------------------------------------------
world()
expect(W.status == nil and has('healing_item_lease_wake: on'), 'applied by default: ' .. tostring(W.status))
do
   local tonic = ent('tonic'); W.leased[tonic] = true
   local a, out = action({ tonic })
   W.leased[tonic] = nil
   release(tonic, 'some_other_lease')
   run_loops()
   expect(#out == 0, 'B: another lease name: nothing')
   a:stop_thinking()
   expect(alive('stonehearth:lease_released_entity_provider') == 0, 'C: stop_thinking drops the listeners')
   release(tonic); run_loops()
   expect(#out == 0, 'C: a release after stop: nothing')
   local free = ent('free_tonic')
   local a2, out2 = action({ free })
   expect(#out2 == 1 and out2[1].item == free and alive('stonehearth:lease_released_entity_provider') == 0, 'D: a free medicine at once, as ACE, no listener')
   a2:stop_thinking()
end
-- E ----------------------------------------------------------------------------------------------------------------------
do
   local tonic = ent('tonic'); W.leased[tonic] = true
   local a, out = action({ tonic })
   release(tonic)                                                      -- released, but taken again before the next loop
   run_loops()
   expect(#out == 0 and alive('stonehearth:lease_released_entity_provider') == 1, 'E: still reserved: waits again (' .. alive('stonehearth:lease_released_entity_provider') .. ')')
   W.leased[tonic] = nil
   release(tonic); run_loops()
   expect(#out == 1 and out[1].item == tonic, 'E: the next release chooses it')
   a:stop_thinking()
end
-- F ----------------------------------------------------------------------------------------------------------------------
do
   local tonic, bread = ent('tonic'), ent('poultice'); W.leased[tonic] = true
   local a, out = action({ tonic })
   W.tracker.data[#W.tracker.data + 1] = bread
   fire(W.tracker, 'stonehearth:inventory_tracker:item_added', { key = bread:get_id() })
   expect(#out == 1 and out[1].item == bread, 'F: a new medicine: ACE\'s own path chooses it')
   W.leased[tonic] = nil
   release(tonic); run_loops()
   expect(#out == 1, 'F: no second output after the release')
   a:stop_thinking()
end
-- G ----------------------------------------------------------------------------------------------------------------------
world(nil, '\n' .. ACE_SRC)
expect(type(W.status) == 'string' and W.status:find('not the ACE 0.9.6.21b / 0.9.6.22 one', 1, true), 'G: a changed ACE file stands it down: ' .. tostring(W.status))
-- H (2026-12-12): another mod loaded first: its fix wraps start_thinking, _check_healing_item and destroy (stand-ins: our own
-- pass-throughs in a chunk named like the other mod's file; the _check_healing_item one counts its calls): ours takes
-- _check_healing_item (never calls it), the other two stay; A's case works; another mod's start_thinking: not applied
local v974_checks = 0
world(nil, nil, function(F)
   local mk = assert(loadstring('local f, note = ...; return function(...) if note then note() end; return f(...) end', '@aoc/patches/v974_leasewake.lua'))
   F.start_thinking = mk(F.start_thinking, nil)
   F._check_healing_item = mk(F._check_healing_item, function() v974_checks = v974_checks + 1 end)
   F.destroy = mk(F.destroy, nil)
end)
expect(W.status == nil and has('; another mod loaded first: ours replaced its _check_healing_item, its other wrappers stay and find no watch)'), 'H: applied over the twin (' .. tostring(W.status) .. ')')
do
   local tonic = ent('tonic'); W.leased[tonic] = true
   local a, out = action({ tonic })
   W.leased[tonic] = nil
   release(tonic); run_loops()
   expect(#out == 1 and out[1].item == tonic and v974_checks == 0, 'H: chosen one game loop after the release; the twin\'s check never called (' .. #out .. ', ' .. v974_checks .. ')')
   a:stop_thinking()
end
world(nil, nil, function(F)
   F.start_thinking = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/heal.lua'))(F.start_thinking)
end)
expect(type(W.status) == 'string' and W.status:find('not the ACE 0.9.6.21b / 0.9.6.22 one', 1, true), 'H: another mod\'s start_thinking: not applied (' .. tostring(W.status) .. ')')

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
os.exit(fails == 0 and 0 or 1)
