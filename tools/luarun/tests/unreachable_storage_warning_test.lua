-- Offline test for stonehearth_expanded_bugfix unreachable_storage_warning (on by default, a warning only; AOC list C13 / V-844;
-- user decision 2026-11-26: the warning only in the storage's own window). Loads the REAL stonehearth_expanded_bugfix_server.lua and
-- calls the fix directly; fake topology (are_connected per storage), population, inventory, storage components (their
-- _sv and mark_changed), clocks. The window reads the storage component's field shexp_unreachable.
--  A. switched on (cases A-I set it; the Beta 3 default is off, J). Paused -> no checks at all. A reachable storage -> no field; a stockpile zone -> not looked at; one
--     nobody can reach -> no field after
--     one check (the topology lags), the field after the second; one hanging from a wall -> no field (ACE's rule)
--  B. a reachable storage becomes unreachable -> the field after two checks; more checks: no more mark_changed
--  C. reachable again -> the field removed
--  D. 200 citizens, nobody connected: at most 16 topology calls per step, the scan goes on next step, the verdict comes
--     after every citizen was asked (twice: two checks); the citizen that answered "connected" is asked first next time
--  E. picked up (out of the world), out of the inventory list: the field removed; destroyed: dropped without errors
--  F. a load: a storage saved with the field and still unreachable keeps it (no off / on flicker); reachable -> removed
--  G. nobody in the world (everyone away): no calls, no verdict, nothing changes
--  H. switch off: not applied, the fields of earlier sessions removed at the first game loop; AOC: not applied
--  I. no bulletin, no effect, no sound: the fix never calls them
--  J. the Beta 3 default (switch unset) is OFF: no timer, no engine call (also not in the first-game-loop cleanup)
-- Usage: luarun.exe <lua dll> unreachable_storage_warning_test.lua <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutations (each must FAIL): no_confirm (the field after one check), no_clear (reachable again keeps it), no_budget
--   (no call limit per step), ignore_saved (a field from the save is not taken over), default_on (the Beta 3 default on)
local MOD_PATH, MUT = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function mutate(src, from, to)
   local a, b = src:find(from, 1, true)
   assert(a, 'mutation anchor not found: ' .. from)
   return src:sub(1, a - 1) .. to .. src:sub(b + 1)
end
if MUT == 'no_confirm' then
   MOD_SRC = mutate(MOD_SRC, 'CONFIRM = 2', 'CONFIRM = 1')
elseif MUT == 'no_clear' then
   MOD_SRC = mutate(MOD_SRC, "               s.scan, s.last_ok, s.bad = nil, c, 0\n               if s.warned then clear(s) end",
                             "               s.scan, s.last_ok, s.bad = nil, c, 0")
   MOD_SRC = mutate(MOD_SRC, "            s.bad = 0\n            if s.warned then clear(s) end",
                             "            s.bad = 0")
elseif MUT == 'no_budget' then
   MOD_SRC = mutate(MOD_SRC, "         if budget <= 0 then\n            return false, budget\n         end", '')
elseif MUT == 'ignore_saved' then
   MOD_SRC = mutate(MOD_SRC, 'bad = saved and USW.CONFIRM or 0, warned = saved', 'bad = 0, warned = false')
elseif MUT == 'default_on' then
   MOD_SRC = mutate(MOD_SRC, "config('unreachable_storage_warning', false)", "config('unreachable_storage_warning', true)")
elseif MUT then
   error('unknown mutation ' .. MUT)
end

local W
local fails, checks = 0, 0
local function ok(cond, msg)
   checks = checks + 1
   if not cond then fails = fails + 1; print('FAIL: ' .. msg) end
end

local NEXT_ID = 1000
local function entity(name, at)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true, at = at, comps = {} }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_component(n) return self.comps[n] end
   return setmetatable(e, { __tostring = function(s) return s.name end })
end
local function storage(name, at, saved)
   local e = entity(name, at)
   local sc = { _sv = { is_public = true }, marks = 0 }
   if saved then sc._sv.shexp_unreachable = true end
   sc.__saved_variables = { mark_changed = function() sc.marks = sc.marks + 1 end }
   e.comps['stonehearth:storage'] = sc
   return e
end
local function field(e) return e.comps['stonehearth:storage']._sv.shexp_unreachable end
local function marks(e) return e.comps['stonehearth:storage'].marks end
local function citizen_map(list)
   return { each = function()
      local i = 0
      return function() i = i + 1; local c = list[i]; if c then return c.id, c end end
   end }
end

local function reset()
   W = { log = {}, cfg = { ['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = true }, rt = 1000, speed = 1, calls = 0, reach = {}, storages = {}, citizens = {}, loop_once = {},
         forbidden = 0 }
end
reset()

local function setup_globals()
   _G.class = function() local c = {}; c.__index = c; return c end
   _G._radiant = { sim = { topology = { are_connected = function(e, c)
         W.calls = W.calls + 1
         local r = W.reach[e.id]
         if type(r) == 'table' then return r[c.id] == true end
         return r == true
      end } } }
   local function forbidden() W.forbidden = W.forbidden + 1; return setmetatable({}, { __index = function() return function(s) return s end end }) end
   _G.radiant = {
      log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
              write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
      util = { get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
      events = { listen = function() return { destroy = function() end } end, listen_once = function() return { destroy = function() end } end,
                 trigger = function() end, trigger_async = function() end },
      mods = { require = function() error('not here') end },
      get_realtime = function() return W.rt end,
      set_realtime_interval = function(name, ms, fn) W.interval = { name = name, ms = ms, fn = fn }; return { destroy = function() end } end,
      set_realtime_timer = function() return { destroy = function() end } end,
      on_game_loop_once = function(name, fn) W.loop_once[#W.loop_once + 1] = fn; return { destroy = function() end } end,
      effects = { run_effect = forbidden },
      audio = { play_sound = forbidden },
      entities = {
         get_world_grid_location = function(e) return e.at end,
         get_player_color = function() return 7 end,
         get_display_name = function() return 'x' end,
         get_custom_name = function() return nil end,
      },
      terrain = { is_supported = function(loc) return not loc.hanging end },
   }
   _G.stonehearth = {
      population = { get_non_npc_populations = function()
            return { player_1 = { get_citizens = function() return citizen_map(W.citizens) end } }
         end },
      inventory = { get_inventory = function(_, pid)
            if pid ~= 'player_1' then return nil end
            return { get_all_public_storage = function() return W.storages end }
         end },
      game_speed = { get_game_speed = function() return W.speed end },
      bulletin_board = { post_bulletin = forbidden, remove_bulletin = forbidden },
   }
end

local function load_mod()
   setup_globals()
   _G.stonehearth_expanded_bugfix = nil
   local chunk = assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))
   chunk()
   return stonehearth_expanded_bugfix
end
local function step(mod) mod._usw.step() end
local function citizens(n)
   local list = {}
   for i = 1, n do list[i] = entity('hearthling' .. i, { x = i, y = 1, z = 1 }) end
   return list
end
local function log_has(pat)
   for _, l in ipairs(W.log) do if l:find(pat, 1, true) then return true end end
   return false
end

-- A ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(5)
local s_ok = storage('small_crate', { x = 1, y = 1, z = 1 })
local s_bad = storage('barrel', { x = 2, y = 1, z = 1 })
local s_wall = storage('wall_shelf', { x = 3, y = 4, z = 1, hanging = true })
local s_pile = storage('stockpile', { x = 8, y = 1, z = 1 })
s_pile.comps['stonehearth:stockpile'] = {}
W.storages = { [s_ok.id] = s_ok, [s_bad.id] = s_bad, [s_wall.id] = s_wall, [s_pile.id] = s_pile }
W.reach = { [s_ok.id] = true, [s_bad.id] = false, [s_wall.id] = false, [s_pile.id] = false }
local mod = load_mod()
local why = mod._fixes.unreachable_storage_warning()
ok(why == nil, 'A: applied (got ' .. tostring(why) .. ')')
ok(log_has('unreachable_storage_warning: on'), 'A: "on" log line')
ok(W.interval and W.interval.ms == 2000, 'A: a 2 s real-time interval')
W.speed = 0
step(mod)
ok(W.calls == 0, 'A: paused -> no topology calls (got ' .. W.calls .. ')')
W.speed = 1
step(mod)
ok(field(s_bad) == nil, 'A: one check -> no field yet')
step(mod)
ok(field(s_bad) == true and marks(s_bad) == 1, 'A: second check -> the field, one mark_changed (marks ' .. marks(s_bad) .. ')')
ok(field(s_ok) == nil and field(s_wall) == nil and marks(s_ok) == 0 and marks(s_wall) == 0,
   'A: no field and no mark_changed on the reachable one or the wall-hung one')
ok(field(s_pile) == nil and marks(s_pile) == 0, 'A: a stockpile zone is not looked at')

-- B ---------------------------------------------------------------------------------------------------------------------
W.reach[s_ok.id] = false
step(mod)
ok(field(s_ok) == nil, 'B: one check -> nothing yet')
step(mod)
ok(field(s_ok) == true, 'B: second check -> the field')
for _ = 1, 5 do step(mod) end
ok(marks(s_ok) == 1 and marks(s_bad) == 1, 'B: more checks -> no more mark_changed (marks ' .. marks(s_ok) .. ', ' .. marks(s_bad) .. ')')

-- C ---------------------------------------------------------------------------------------------------------------------
W.reach[s_ok.id] = true
step(mod)
ok(field(s_ok) == nil and marks(s_ok) == 2, 'C: reachable again -> the field removed')
W.reach[s_bad.id] = true
step(mod)
ok(field(s_bad) == nil, 'C: the load-time one reachable -> removed')

-- D ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(200)
local s_d = storage('barrel', { x = 2, y = 1, z = 1 })
W.storages = { [s_d.id] = s_d }
W.reach = { [s_d.id] = false }
mod = load_mod()
mod._fixes.unreachable_storage_warning()
local per_step = 0
for _ = 1, 40 do
   local before = W.calls
   step(mod)
   per_step = math.max(per_step, W.calls - before)
   if field(s_d) then break end
end
ok(per_step <= 16, 'D: at most 16 topology calls per step (got ' .. per_step .. ')')
ok(field(s_d) == true and W.calls == 400, 'D: the verdict after every citizen was asked in two checks (calls ' .. W.calls .. ')')
W.reach[s_d.id] = { [W.citizens[150].id] = true }
for _ = 1, 25 do step(mod); if field(s_d) == nil then break end end
ok(field(s_d) == nil, 'D: one citizen can reach it -> removed')
local c0 = W.calls
step(mod)
ok(W.calls - c0 == 1, 'D: the citizen that answered is asked first (1 call; got ' .. (W.calls - c0) .. ')')

-- E ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(3)
local e1 = storage('a', { x = 1, y = 1, z = 1 })
local e2 = storage('b', { x = 2, y = 1, z = 1 })
local e3 = storage('c', { x = 3, y = 1, z = 1 })
W.storages = { [e1.id] = e1, [e2.id] = e2, [e3.id] = e3 }
W.reach = { [e1.id] = false, [e2.id] = false, [e3.id] = false }
mod = load_mod()
mod._fixes.unreachable_storage_warning()
step(mod); step(mod)
ok(field(e1) and field(e2) and field(e3), 'E: three storages with the field')
e1.at = nil                   -- picked up
W.storages[e2.id] = nil       -- out of the inventory
e3.valid = false              -- destroyed
step(mod)
ok(field(e1) == nil and field(e2) == nil, 'E: picked up / out of the list -> the field removed')
ok(mod._usw.state.errors == 0, 'E: a destroyed storage gives no error')

-- F ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(3)
local f1 = storage('barrel', { x = 2, y = 1, z = 1 }, true)   -- saved with the field
W.storages = { [f1.id] = f1 }
W.reach = { [f1.id] = false }
mod = load_mod()
mod._fixes.unreachable_storage_warning()
for _ = 1, 3 do step(mod) end
ok(field(f1) == true and marks(f1) == 0, 'F: saved with the field, still unreachable -> kept, no flicker (marks ' .. marks(f1) .. ')')
W.reach[f1.id] = true
step(mod)
ok(field(f1) == nil, 'F: reachable -> removed')
reset()
W.citizens = citizens(3)
local f2 = storage('chest', { x = 4, y = 1, z = 1 }, true)    -- saved with the field, reachable now (a wall was removed)
W.storages = { [f2.id] = f2 }
W.reach = { [f2.id] = true }
mod = load_mod()
mod._fixes.unreachable_storage_warning()
step(mod)
ok(field(f2) == nil, 'F: saved with the field but reachable at the first check -> removed at once')

-- G ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(3)
for _, c in ipairs(W.citizens) do c.at = nil end
local g1 = storage('barrel', { x = 2, y = 1, z = 1 })
W.storages = { [g1.id] = g1 }
W.reach = { [g1.id] = false }
mod = load_mod()
mod._fixes.unreachable_storage_warning()
for _ = 1, 4 do step(mod) end
ok(field(g1) == nil and W.calls == 0, 'G: nobody in the world -> no calls, no field')

-- H ---------------------------------------------------------------------------------------------------------------------
reset()
W.citizens = citizens(2)
local h1 = storage('barrel', { x = 2, y = 1, z = 1 }, true)
local h2 = storage('crate', { x = 3, y = 1, z = 1 })
W.storages = { [h1.id] = h1, [h2.id] = h2 }
mod = load_mod()
W.cfg['mods.stonehearth_expanded_bugfix.unreachable_storage_warning'] = false
why = mod._fixes.unreachable_storage_warning()
ok(type(why) == 'string' and why:find('off', 1, true), 'H: off -> not applied (got ' .. tostring(why) .. ')')
ok(W.interval == nil, 'H: off -> no timer')
ok(field(h1) == true, 'H: the saved field stays until the first game loop')
for _, fn in ipairs(W.loop_once) do fn() end
ok(field(h1) == nil and marks(h2) == 0, 'H: at the first game loop the saved field is removed (and nothing else touched)')
ok(log_has('the warning removed from 1 storage'), 'H: a log line says so')
reset()
mod = load_mod()
_G.aoc = {}
why = mod._fixes.unreachable_storage_warning()
_G.aoc = nil
ok(why == 'AOC is installed', 'H: AOC -> not applied (got ' .. tostring(why) .. ')')

-- J ---------------------------------------------------------------------------------------------------------------------
-- the Beta 3 default (switch unset): off - no timer, no engine call, also not in the first-game-loop cleanup
reset()
W.cfg = {}
W.citizens = citizens(4)
local j1 = storage('barrel', { x = 2, y = 1, z = 1 }, true)
local j2 = storage('crate', { x = 3, y = 1, z = 1 })
W.storages = { [j1.id] = j1, [j2.id] = j2 }
W.reach = { [j1.id] = false, [j2.id] = false }
mod = load_mod()
why = mod._fixes.unreachable_storage_warning()
ok(type(why) == 'string' and why:find('off by default', 1, true), 'J: unset -> off by default (got ' .. tostring(why) .. ')')
ok(W.interval == nil and mod._usw.step == nil, 'J: unset -> no timer, no step')
for _, fn in ipairs(W.loop_once) do fn() end
ok(W.calls == 0, 'J: unset -> no engine call (got ' .. W.calls .. ')')
ok(field(j1) == nil and field(j2) == nil and marks(j2) == 0, 'J: unset -> an old field removed at the first game loop, nothing else touched')

-- I ---------------------------------------------------------------------------------------------------------------------
ok(W.forbidden == 0, 'I: no bulletin, effect or sound was used (calls ' .. W.forbidden .. ')')

if fails > 0 then
   for _, l in ipairs(W.log) do if l:find('unreachable_storage', 1, true) then print('  log: ' .. l) end end
end
print(string.format('%s: %d checks, %d failed%s', fails == 0 and 'PASS' or 'FAIL', checks, fails, MUT and (' (mutation ' .. MUT .. ')') or ''))
if fails > 0 then os.exit(1) end
