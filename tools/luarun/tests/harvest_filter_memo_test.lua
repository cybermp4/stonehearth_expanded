-- Offline test for stonehearth_expanded_ace harvest_filter_memo (PATCH 18, opt-in, timing). Loads the REAL workshop ACE 0.9.6.21b
-- ai/actions/harvest_field_action.lua (ACE's override of the stock file) twice, ACE and patched.
--  A. on by default; with the switch at 0: not applied
--  B. on: the patched filter gives ACE's answer for 3,000 random items (owner match / other owner / no owner, harvestable
--     layer / other uri, field with harvest on / off / no field / no layer component); every think of one owner gets
--     the same function (ACE: a new one per think), another owner a different one
--  C. a moved ACE function: not applied
-- Usage: luarun.exe <lua dll> harvest_filter_memo_test.lua <ACE harvest_field_action.lua> <stonehearth_expanded_ace_server.lua>
local HF_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local HF_SRC, MOD_SRC = read(HF_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, filters = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local PH = setmetatable({}, { __index = function(t) return t end, __call = function(t) return t end })
_G.class = class
_G._radiant = { om = { Entity = {} } }
_G.stonehearth = { farming = { rate_field = function() return 1 end },
   ai = { BACK = function() return PH end, CALL = function() return PH end, ENTITY = PH, ARGS = PH, PREV = PH,
          filter_from_key = function(_, ns, key, fn) local k = ns .. '|' .. key; if not W.filters[k] then W.filters[k] = fn end return W.filters[k] end,
          create_compound_action = function(_, cls) local o = { _base_action = cls }; function o:execute() return self end; return o end },
   personality = {} }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_harvest_filter_memo' and W.on ~= nil then return W.on end return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end },
   on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = function() end } end,
   entities = { get_harvest_range = function() return 1 end },
}
local function load_hf(src) return assert(loadstring(src or HF_SRC, '@stonehearth_ace/ai/actions/harvest_field_action.lua'))()._base_action end
local function apply(cls, on, other_mod, before)
   W.log, W.on, W.loop = {}, on, {}
   _G.stonehearth_expanded_ace = nil
   _G.aoc = other_mod
   if before then before() end
   radiant.mods = { load_script = function(p) if p:find('harvest_field', 1, true) then return { _base_action = cls } end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function think(cls, owner)
   local out
   local ai = { set_think_output = function(_, o) out = o end }
   local e = { get_player_id = function() return owner end }
   setmetatable({}, { __index = cls }).start_thinking(setmetatable({}, { __index = cls }), ai, e, {})
   return out and out.filter_fn
end

local Ace = load_hf()
-- A
local Def = load_hf()
local def_fn = Def.start_thinking
apply(Def, nil)
expect(has('harvest_filter_memo: applied'), 'A: applied by default')
expect(Def.start_thinking ~= def_fn, 'A: default -> patched')
local Off = load_hf()
local off_fn = Off.start_thinking
apply(Off, 0)
expect(has('harvest_filter_memo: NOT applied (off (mods.stonehearth.stonehearth_expanded_harvest_filter_memo = 0') or has('harvest_filter_memo: NOT applied (off'), 'A: 0 -> off')
expect(Off.start_thinking == off_fn, 'A: untouched')
print('A ok')

-- B
local P = load_hf()
apply(P, 1)
expect(has('harvest_filter_memo: applied'), 'B: applied')
local seed = 99
local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n + 1 end
local OWNERS = { 'player_1', 'player_2', '' }
local function item()
   local field
   local fstate = rnd(4)
   if fstate == 1 then field = { is_harvest_enabled = function() return true end }
   elseif fstate == 2 then field = { is_harvest_enabled = function() return false end } end
   local layer = rnd(5) > 1 and { get_farmer_field = function() return field end } or nil
   local uri = rnd(3) > 1 and 'stonehearth:farmer:field_layer:harvestable' or 'stonehearth:farmer:field_layer:tillable'
   local pid = OWNERS[rnd(2)]
   return { get_player_id = function() return pid end, get_uri = function() return uri end,
            get_component = function(_, n) if n == 'stonehearth:farmer_field_layer' then return layer end end }
end
local n = 0
for _, owner in ipairs(OWNERS) do
   local fa, fp = think(Ace, owner), think(P, owner)
   for i = 1, 1000 do
      local it = item()
      expect(fa(it) == fp(it), string.format('B: owner %q item %d: ACE %s, patched %s', owner, i, tostring(fa(it)), tostring(fp(it))))
      n = n + 1
   end
end
expect(think(P, 'player_1') == think(P, 'player_1'), 'B: one filter per owner')
expect(think(P, 'player_1') ~= think(P, 'player_2'), 'B: another owner, another filter')
expect(think(Ace, 'player_1') ~= think(Ace, 'player_1'), 'B: ACE makes a new filter per think')
expect(has('harvest_filter_memo: patched code is running'), 'B: running line')
print(string.format('B ok (%d items: same answers as ACE; one filter per owner)', n))

-- C
local Moved = load_hf('\n' .. HF_SRC)
local moved_fn = Moved.start_thinking
apply(Moved, 1)
expect(has('harvest_filter_memo: NOT applied (HarvestField is not the ACE 0.9.6.21b one') and Moved.start_thinking == moved_fn, 'C: moved')
print('C ok')

-- D. with the other mod (D.0, 2026-12-11): ours goes in at the first game loop and takes start_thinking from the other mod's fix (a stand-in of
-- our own: a function counting its calls in a chunk named like the other mod's patch file; nothing of the other mod's code)
local function y1_like(file)
   return assert(loadstring('local W = ...; return function(self, ai, entity, args) W.y1 = W.y1 + 1; ai:set_think_output({ filter_fn = W }) end',
                            '@aoc/patches/' .. (file or 'v220_wins.lua')))(W)
end
for _, first in ipairs({ false, true }) do
   local tag = first and 'D (the other mod first)' or 'D (ours first)'
   local C = load_hf()
   local ace_fn = C.start_thinking
   W.y1 = 0
   apply(C, nil, {}, first and function() C.start_thinking = y1_like() end)
   expect(has('harvest_filter_memo: on (another mod is installed: ours goes in at the first game loop') and (first or C.start_thinking == ace_fn), tag .. ': nothing at apply')
   if not first then C.start_thinking = y1_like() end                -- The other mod installs after our apply
   for _, fn in ipairs(W.loop) do fn() end
   expect(has('harvest_filter_memo: with another mod\'s fix present: applied at the first game loop, after that mod\'s install (ours took HarvestField:start_thinking from its fix of the same bug, v220_wins.lua)'),
          tag .. ': took the slot from y1')
   local f1, f2 = think(C, 'p1'), think(C, 'p1')
   expect(W.y1 == 0 and type(f1) == 'function' and f1 == f2 and W.filters['stonehearth_expanded_ace:harvest_field|p1'] == f1,
          tag .. ': ours answers (one filter per owner), y1 out of the chain')
end
local C3 = load_hf()
apply(C3, nil, {})
for _, fn in ipairs(W.loop) do fn() end
expect(has('harvest_filter_memo: with another mod\'s fix present: applied at the first game loop, after that mod\'s install') and not has('ours took'), 'D: y1 off: ours over ACE\'s')
local C4 = load_hf()
apply(C4, nil, {})
local other = y1_like('../../other_mod/x.lua')
C4.start_thinking = other
for _, fn in ipairs(W.loop) do fn() end
expect(has('harvest_filter_memo: with another mod\'s fix present: NOT applied at the first game loop') and C4.start_thinking == other, 'D: another mod in the slot: ours stays out')
_G.aoc = nil
print('D ok')
print('PASS')
