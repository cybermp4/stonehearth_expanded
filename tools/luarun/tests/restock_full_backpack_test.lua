-- Offline test for stonehearth_expanded_ace restock_full_backpack (PATCH 16, opt-in; catalogue C4). Loads the REAL workshop ACE
-- 0.9.6.21b ai/actions/pickup_item_into_backpack_action.lua (ACE's override of the stock file) twice, ACE and patched.
--  A. fix on by default; fix off (0): nothing installed (ACE's function stays), so for every backpack state (none / room /
--     full) x is_restocking (true / false / absent) the same think output as ACE
--  B. fix on: full + restocking -> think output (the chain empties the backpack before this step runs); every other case
--     as ACE (a full backpack outside the restock chain still blocks)
--  C. a moved ACE function: not applied
--  D. another mod loaded first (the twin stand-in): ours goes over it, answers full + restocking itself; another mod: not applied
-- Usage: luarun.exe <lua dll> restock_full_backpack_test.lua <ACE pickup_item_into_backpack_action.lua> <stonehearth_expanded_ace_server.lua>
local PIB_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PIB_SRC, MOD_SRC = read(PIB_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
_G.class = class
_G._radiant = { om = { Entity = {} } }
local PH = setmetatable({}, { __index = function(t) return t end })
_G.stonehearth = { ai = { NIL = { NIL = 'nil' }, ARGS = PH,
   create_compound_action = function(_, cls) local o = { _base_action = cls }; function o:execute() return self end; return o end } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_restock_full_backpack' and W.fix ~= nil then return W.fix end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end },
}
local function load_pib(src) return assert(loadstring(src or PIB_SRC, '@stonehearth_ace/ai/actions/pickup_item_into_backpack_action.lua'))()._base_action end
local function apply(cls, fix)
   W.log, W.fix = {}, fix
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(p) if p:find('pickup_item_into_backpack', 1, true) then return { _base_action = cls } end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function hauler(state)
   local e = {}
   function e:get_component(n)
      if n ~= 'stonehearth:storage' or state == 'none' then return nil end
      return { is_full = function() return state == 'full' end }
   end
   return e
end
local function think(cls, state, restocking)
   local out = 0
   local ai = { set_think_output = function() out = out + 1 end }
   local args = { item = {} }
   if restocking ~= 'absent' then args.is_restocking = restocking end
   setmetatable({}, { __index = cls }).start_thinking(setmetatable({}, { __index = cls }), ai, hauler(state), args)
   return out
end

local Ace = load_pib()
-- A
local Def = load_pib()
apply(Def, nil)
expect(has('restock_full_backpack: applied') and has('restock_full_backpack: fix on'), 'A: fix on by default')
local Off = load_pib()
local off_fn = Off.start_thinking
apply(Off, 0)
expect(has('restock_full_backpack: NOT applied (off (mods.stonehearth.stonehearth_expanded_restock_full_backpack = 0; default 1))') and Off.start_thinking == off_fn,
      'A: off with 0: nothing installed (no wrapper for others to see)')
for _, state in ipairs({ 'none', 'room', 'full' }) do
   for _, r in ipairs({ true, false, 'absent' }) do
      expect(think(Ace, state, r) == think(Off, state, r), string.format('A: %s / %s: same as ACE', state, tostring(r)))
   end
end
expect(not has('planned a restock errand'), 'A: off: nothing counted (not installed)')
print('A ok (fix off: not installed, every case as ACE)')

-- B
local On = load_pib()
apply(On, 1)
expect(has('restock_full_backpack: fix on'), 'B: fix on line')
for _, state in ipairs({ 'none', 'room', 'full' }) do
   for _, r in ipairs({ true, false, 'absent' }) do
      local want = think(Ace, state, r)
      if state == 'full' and r == true then want = 1 end
      expect(think(On, state, r) == want, string.format('B: %s / %s', state, tostring(r)))
   end
end
expect(think(Ace, 'full', true) == 0, 'B: ACE blocks a full backpack in the restock chain')
print('B ok (fix on: full + restocking plans on; everything else as ACE)')

-- C
local Moved = load_pib('\n' .. PIB_SRC)
local moved_fn = Moved.start_thinking
apply(Moved, 1)
expect(has('restock_full_backpack: NOT applied (PickupItemIntoBackpack is not the ACE 0.9.6.21b one') and Moved.start_thinking == moved_fn, 'C: moved')
print('C ok')

-- D (2026-12-12): another mod loaded first: its fix holds start_thinking (stand-in: our own counting pass-through in a chunk named
-- like the other mod's file): ours goes over it and answers full + restocking itself (the twin not asked); every other case goes
-- through the twin to ACE's; another mod in the slot: not applied
local OtherMod = load_pib()
local v824_calls = 0
OtherMod.start_thinking = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end', '@aoc/patches/v824_bpthink.lua'))(
      OtherMod.start_thinking, function() v824_calls = v824_calls + 1 end)
apply(OtherMod, 1)
expect(has('restock_full_backpack: applied') and has('; another mod loaded first: ours answers that case over its fix of the same bug)'), 'D: applied over the twin')
expect(think(OtherMod, 'full', true) == 1 and v824_calls == 0, 'D: full + restocking: ours answers, the twin not asked (' .. v824_calls .. ')')
expect(think(OtherMod, 'room', true) == think(Ace, 'room', true) and think(OtherMod, 'full', false) == think(Ace, 'full', false) and v824_calls == 2,
       'D: other cases through the twin to ACE\'s (' .. v824_calls .. ')')
local Other = load_pib()
Other.start_thinking = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/pib.lua'))(Other.start_thinking)
local other_fn = Other.start_thinking
apply(Other, 1)
expect(has('restock_full_backpack: NOT applied (PickupItemIntoBackpack is not the ACE 0.9.6.21b one') and Other.start_thinking == other_fn, 'D: another mod: not applied')
print('D ok (over the other mod\'s fix)')
print('PASS')
