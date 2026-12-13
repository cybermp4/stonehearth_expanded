-- Offline test for stonehearth_expanded_bugfix death_effect_unplaced (default on; written from the stock file only). Loads the REAL stock
-- run_death_effect_action.lua (stonehearth.smod 1.1.0.949) twice: once as stock, once patched by stonehearth_expanded_bugfix_server.lua.
-- Fake radiant entities / terrain / effects: place_entity with a nil location throws like the engine's get_standable_point
-- ("No matching overload found"); ai:abort unwinds (throws) like the engine's abort.
--  A. 1,000 deaths in the world at random locations: stock and patched make the same calls in the same order (create the
--     proxy, place it at the location, run stonehearth:effects:death, destroy the proxy when the effect finishes), no
--     aborts, no log lines
--  B. a death outside the world: stock throws the engine error after making a proxy that is never placed or destroyed (the
--     leak); patched makes no entity at all and aborts; one log line for the 1st and every 100th
--  C. the same unit back in the world: patched plays the death as stock
--  D. switched off (= false) / moved stock function: not applied, stock untouched (the other mod installed, its fix of this bug not in the slot: applied; other_best_of_test)
-- Usage: luarun.exe <lua dll> death_effect_unplaced_test.lua <stock run_death_effect_action.lua> <stonehearth_expanded_bugfix_server.lua>
local ACT_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACT_SRC, MOD_SRC = read(ACT_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local ACT_NAME = '@stonehearth/ai/actions/run_death_effect_action.lua'
local ENGINE_ERR = 'No matching overload found, candidates: Point3 get_standable_point(...)'

local W = { log = {}, trace = {}, next_id = 100, effects = {}, live = {} }
local function class() local c = {}; c.__index = c; return c end
local function t(s) W.trace[#W.trace + 1] = s end
local function loc_str(p) return p and string.format('(%d,%d,%d)', p.x, p.y, p.z) or 'nil' end
_G.radiant = {
   class = class,
   log = { create_logger = function() return {} end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_bugfix.death_effect_unplaced' and W.switch ~= nil then return W.switch end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end },
   entities = {
      create_entity = function(uri, opts)
         W.next_id = W.next_id + 1
         local e = { id = W.next_id, uri = uri }
         W.live[e.id] = e
         t('create ' .. uri .. ' ' .. tostring(opts and opts.debug_text))
         return e
      end,
      get_world_grid_location = function(e) return e.loc end,
      destroy_entity = function(e) W.live[e.id] = nil; t('destroy ' .. e.id) end,
   },
   terrain = { place_entity = function(e, location)
         if location == nil then error(ENGINE_ERR) end         -- the engine's overload check on a nil Point3
         e.loc = location
         t('place ' .. e.id .. ' ' .. loc_str(location))
      end },
   effects = { run_effect = function(e, name)
         t('effect ' .. e.id .. ' ' .. name)
         local eff = {}
         function eff:set_finished_cb(cb) self.cb = cb; t('finished_cb ' .. e.id) end
         W.effects[#W.effects + 1] = eff
         return eff
      end },
}
local ABORT = {}
local AI = { abort = function(_, reason) t('abort ' .. reason); error(ABORT, 0) end }
local function load_action(src) return assert(loadstring(src or ACT_SRC, ACT_NAME))() end
local function apply(cls, opts)
   opts = opts or {}
   W.log, W.switch = {}, opts.switch
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) if p:find('run_death_effect_action', 1, true) then return cls end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- one death: run the action, then finish every effect it started; returns the trace and the raised error (or nil)
local function die(cls, unit)
   W.trace, W.effects, W.next_id = {}, {}, 100
   local a = setmetatable({}, cls)
   local ok, err = pcall(a.run, a, AI, unit, {})
   for _, eff in ipairs(W.effects) do if eff.cb then eff.cb() end end
   return table.concat(W.trace, ' | '), (not ok) and err or nil
end

local Stock = load_action()
local stock_run = Stock.run
local Patched = load_action()
apply(Patched, {})
expect(has('death_effect_unplaced: applied'), 'applied by default')
expect(Patched.run ~= stock_run, 'patched')

-- A
math.randomseed(949)
for i = 1, 1000 do
   local unit = { id = 1, loc = { x = math.random(-500, 500), y = math.random(-20, 80), z = math.random(-500, 500) } }
   local ts, es = die(Stock, unit)
   local tp, ep = die(Patched, unit)
   expect(es == nil and ep == nil, 'A: no error in the world (' .. i .. ')')
   expect(ts == tp, 'A: same calls (' .. i .. ')\n  stock:   ' .. ts .. '\n  patched: ' .. tp)
   expect(ts:find('create stonehearth:object:transient running death effect', 1, true) and ts:find('effect 101 stonehearth:effects:death', 1, true)
          and ts:find('destroy 101', 1, true), 'A: the trace is the full stock death effect: ' .. ts)
end
expect(next(W.live) == nil, 'A: no proxy left')
expect(count('died outside the world') == 0, 'A: no log lines')
print('A ok')

-- B
W.live = {}
local outside = { id = 7, loc = nil }
local ts, es = die(Stock, outside)
expect(type(es) == 'string' and es:find('No matching overload found', 1, true), 'B: stock throws the engine error: ' .. tostring(es))
expect(ts == 'create stonehearth:object:transient running death effect', 'B: stock made the proxy and nothing else: ' .. ts)
expect(W.live[101] ~= nil, 'B: stock leaks the proxy')
W.live = {}
W.log = {}
local tp, ep = die(Patched, outside)
expect(ep == ABORT, 'B: patched aborts (no engine error): ' .. tostring(ep))
expect(tp == 'abort stonehearth_expanded_bugfix: dying entity is not in the world', 'B: patched makes no entity: ' .. tp)
expect(next(W.live) == nil, 'B: nothing leaked')
expect(count('death_effect_unplaced:') == 1 and has('died outside the world') and has('(1 times)'), 'B: one log line')
for _ = 2, 99 do die(Patched, outside) end
expect(count('death_effect_unplaced:') == 1, 'B: quiet until the 100th')
die(Patched, outside)
expect(count('death_effect_unplaced:') == 2 and has('(100 times)'), 'B: the 100th is logged')
print('B ok')

-- C
outside.loc = { x = 3, y = 10, z = -4 }
local tc, ec = die(Patched, outside)
local tcs = die(Stock, outside)
expect(ec == nil and tc == tcs, 'C: back in the world = stock: ' .. tc)
expect(next(W.live) == nil, 'C: proxy destroyed')
print('C ok')

-- D
local Off = load_action()
local off_run = Off.run
apply(Off, { switch = false })
expect(has('death_effect_unplaced: NOT applied (off (mods.stonehearth_expanded_bugfix.death_effect_unplaced = false))') and Off.run == off_run, 'D: off')
local A2 = load_action()
local a2_run = A2.run
apply(A2, { other_mod = true })
expect(has('death_effect_unplaced: applied') and A2.run ~= a2_run, 'D: the other mod installed, its fix not in the slot: ours applies (other_best_of_test)')
local Moved = load_action('\n' .. ACT_SRC)
local moved_run = Moved.run
apply(Moved, {})
expect(has('death_effect_unplaced: NOT applied (RunDeathEffect is not the stock one') and Moved.run == moved_run, 'D: moved -> not applied')
print('D ok')
print('PASS')
