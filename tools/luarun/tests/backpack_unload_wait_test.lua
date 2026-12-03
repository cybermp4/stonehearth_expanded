-- Offline test for stonehearth_expanded_ace backpack_unload_wait (PATCH 35, opt-in, gameplay; AOC list V-838, catalogue
-- C5). Builds the real ACE 0.9.6.21b ai/actions/fill_storage_from_backpack_action.lua with the real stock 1.1.0.949
-- services/server/ai/compound_action_factory.lua (the loop parameters are the table stock loop_action.lua reads at every
-- start_thinking, :153), then:
--  A. on by default (5,000 ms); at 0: the loop keeps ACE's 2000 ms
--  B. on (1): 5,000 ms; a number of seconds (15): 15,000 ms; the loop's name and steps unchanged, its break condition
--     answers as ACE's (wrapped to count, first-run line); restock errand failures counted and passed on, counter line
--  C. a loop that is not ACE's (other timeout or name, or ACE's file shifted): not applied, untouched
-- Usage: luarun.exe <lua dll> backpack_unload_wait_test.lua <ACE fill_storage_from_backpack_action.lua>
--        <stock compound_action_factory.lua> <stonehearth_expanded_ace_server.lua>
local ACE_PATH, CAF_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ACE_SRC, CAF_SRC, MOD_SRC = read(ACE_PATH), read(CAF_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {} }
   _G.stonehearth_expanded_ace = nil
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' } }
   local placeholder = setmetatable({}, { __index = function(t, k) return t end })
   _G.stonehearth = { ai = { NIL = 'NIL', UP = placeholder, ARGS = placeholder, ENTITY = placeholder, CURRENT = placeholder,
                             create_activity = function(_, name, args) return { name = name, args = args } end } }
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      mods = { load_script = function(p)
         if p == 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua' then return W.factory end
         error('unexpected load_script ' .. tostring(p))
      end, require = function(p)
         if p == 'stonehearth.services.server.inventory.restock_director' then return W.RD end
         return nil
      end },
      get_realtime = function() return 0 end,
   }
   local CAF = assert(loadstring(CAF_SRC, '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return CAF(cls) end
   W.factory = assert(loadstring(opts.ace_src or ACE_SRC, '@stonehearth_ace/ai/actions/fill_storage_from_backpack_action.lua'))()
   for _, a in ipairs(W.factory._activity_sequence) do
      if a.name == 'stonehearth:loop' then W.params = a.args.looper:get_args(); W.steps = #a.args.looper:get_activity_sequence() end
   end
   W.cond = W.params.break_condition
   W.marked = ''
   W.RD = { mark_errand_failed = function(self, id) W.marked = (W.marked == '' and '' or (W.marked .. ',')) .. tostring(id) end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- A
world()
expect(has('backpack_unload_wait: applied'), 'A: applied by default')
expect(W.params.break_timeout == 5000, 'A: default -> 5 s')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 0 } })
expect(W.params.break_timeout == 2000 and W.params.name == 'empty backpack', 'A: 0 -> ACE\'s loop: 2000 ms')
expect(has('backpack_unload_wait: NOT applied (off'), 'A: 0 -> off')

-- B
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 } })
expect(has('backpack_unload_wait: applied'), 'B: applied')
expect(W.params.break_timeout == 5000, 'B: 5 s by default')
expect(W.params.name == 'empty backpack' and W.steps >= 3, 'B: the rest of the loop unchanged')
-- the break condition is ACE's, wrapped only to count and log once: same answers
local ai_full = { CURRENT = { storage = { items = { a = 1 } } } }
local ai_empty = { CURRENT = { storage = { items = {} } } }
expect(W.params.break_condition(ai_full) == W.cond(ai_full) and W.params.break_condition(ai_empty) == W.cond(ai_empty),
      'B: the break condition answers as ACE\'s')
expect(has('backpack_unload_wait: patched code is running'), 'B: first-run line')
-- restock errand failures are counted and passed on
local rd = setmetatable({}, { __index = W.RD })
rd:mark_errand_failed(7)
rd:mark_errand_failed(8)
expect(W.marked == '7,8' and stonehearth_expanded_ace._backpack_unload_wait.errand_failures == 2, 'B: failures passed on and counted')
expect(has('restock errands failed (timed out) meanwhile'), 'B: counter line')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 15 } })
expect(W.params.break_timeout == 15000, 'B: 15 s')

-- C
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 }, ace_src = ACE_SRC:gsub('break_timeout = 2000', 'break_timeout = 3000') })
expect(has('backpack_unload_wait: NOT applied (the backpack unload loop is not the ACE 0.9.6.21b one'), 'C: changed timeout -> not applied')
expect(W.params.break_timeout == 3000, 'C: untouched')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 }, ace_src = ACE_SRC:gsub("name = 'empty backpack'", "name = 'other'") })
expect(has('backpack_unload_wait: NOT applied'), 'C: other loop -> not applied')
world({ config = { ['mods.stonehearth.stonehearth_expanded_backpack_unload_wait'] = 1 }, ace_src = '\n' .. ACE_SRC })
expect(has('backpack_unload_wait: NOT applied (the backpack unload loop is not the ACE 0.9.6.21b one'), 'C: shifted source -> not applied')
expect(W.params.break_timeout == 2000 and W.params.break_condition == W.cond, 'C: shifted source: untouched')

print('PASS')
