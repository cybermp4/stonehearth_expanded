-- Offline test for stonehearth_expanded_bugfix ingredient_no_conversation (stock games; error path only; catalogue E16).
-- Loads the real stock 1.1.0.949 ai/actions/collect_ingredient.lua (its compound action factory, with a fake ai builder)
-- and stonehearth_expanded_bugfix, then:
--  A. crafters with a conversation component (talking or not, at the root or mounted): the same events and calls as
--     stock, in the same order
--  B. a crafter without one: stock raises; patched acts as "not talking" (at the root: both events +
--     clear_think_output; mounted: nothing), identical to stock with a component and no target; one log line
--  C. with ACE's override of the file loaded instead (ACE 0.9.6.21b ai/actions/collect_ingredient.lua): stands down by
--     itself (the stock span check fails), ACE's function untouched
--  D. off: not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> ingredient_no_conversation_stock_test.lua <stock collect_ingredient.lua>
--        <ACE collect_ingredient.lua> <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W
local function class() local c = {}; c.__index = c; return c end
local function rec(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end
local ROOT = { _name = 'root' }

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, calls = {}, config = opts.config or {}, parents = {} }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   local builder = setmetatable({}, { __index = function() return function(self) return self end end })
   _G.stonehearth = { ai = { NIL = 'NIL', ARGS = setmetatable({}, { __index = function(_, k) return 'ARG:' .. k end }),
                             ENTITY = { get_component = function() return 'crafter' end },
                             create_compound_action = function(_, cls) return setmetatable({ _base_action = cls }, { __index = builder }) end } }
   _G.require = function(p)
      if p == 'components.workshop.ingredient_list' or p == 'stonehearth.components.workshop.ingredient_list' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function(obj, ev) rec('trigger', obj._name, ev) end },
      entities = { get_root_entity = function() return ROOT end, get_parent = function(e) return W.parents[e] end },
      mods = { load_script = function(p)
         if p == 'stonehearth/ai/actions/collect_ingredient.lua' then return W.factory end
         error('unexpected load_script ' .. tostring(p))
      end, require = function() return nil end },
   }
   local name = opts.ace and '@stonehearth_ace/ai/actions/collect_ingredient.lua' or '@stonehearth/ai/actions/collect_ingredient.lua'
   W.factory = assert(loadstring(opts.ace and ACE_SRC or STOCK_SRC, name))()
   W.CI = W.factory._base_action
   W.orig = W.CI._stop_searching
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function crafter(conv)
   local e = { _name = 'crafter' }
   function e:get_component(n) if n == 'stonehearth:conversation' then return conv end end
   return e
end
local function stop(fn, c, at_root)
   W.calls = {}
   W.parents[c] = at_root and ROOT or { _name = 'bed' }
   local inst = setmetatable({ _entity = c, _ai = { clear_think_output = function() rec('clear_think_output') end } }, W.CI)
   local ok, err = pcall(fn, inst, 'wood')
   return ok, err, table.concat(W.calls, '|')
end

-- A
world()
expect(has('ingredient_no_conversation: applied'), 'A: applied')
for _, talking in ipairs({ false, true }) do
   for _, at_root in ipairs({ true, false }) do
      local c = crafter({ get_target = function() return talking and 'friend' or nil end })
      local ok1, _, c1 = stop(W.orig, c, at_root)
      local ok2, _, c2 = stop(W.CI._stop_searching, c, at_root)
      expect(ok1 and ok2 and c1 == c2, 'A: as stock\n stock: ' .. c1 .. '\n ours:  ' .. c2)
   end
end

-- B
local loner = crafter(nil)
expect(not stop(W.orig, loner, true), 'B: stock raises without a conversation component')
local ok, err, c = stop(W.CI._stop_searching, loner, true)
local _, _, c_quiet = stop(W.orig, crafter({ get_target = function() return nil end }), true)
expect(ok and c == c_quiet and c:find('clear_think_output', 1, true), 'B: at the root, as stock with no target: ' .. tostring(err) .. ' ' .. c)
ok, err, c = stop(W.CI._stop_searching, loner, false)
expect(ok and c == '', 'B: mounted: nothing')
expect(count('ingredient_no_conversation: crafter') == 1, 'B: one log line')

-- C
world({ ace = true })
expect(has('ingredient_no_conversation: NOT applied (CollectIngredient is not the stock one'), 'C: stands down with ACE\'s file')
expect(W.CI._stop_searching == W.orig, 'C: ACE\'s function untouched')

-- D
world({ config = { ['mods.stonehearth_expanded_bugfix.ingredient_no_conversation'] = false } })
expect(W.CI._stop_searching == W.orig and has('ingredient_no_conversation: NOT applied (off'), 'D: off')
world({ other_mod = {} })
expect(W.CI._stop_searching ~= W.orig and has('ingredient_no_conversation: applied'), 'D: the other mod: applied (the other mod has no fix of this bug)')

print('PASS')
