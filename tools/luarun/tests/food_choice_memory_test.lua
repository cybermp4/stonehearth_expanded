-- Offline test for stonehearth_expanded_ace food_choice_memory (PATCH 10, opt-in, gameplay above 1x; docs\hunger_combat.md 11).
-- Loads the REAL stock find_best_reachable_entity_by_type.lua and mixes in the REAL workshop ACE 0.9.6.21b
-- ace_find_best_reachable_entity_by_type.lua (as ACE's radiant.mixin does), twice: once as ACE, once patched by
-- stonehearth_expanded_ace with mods.stonehearth.stonehearth_expanded_food_choice_memory = 1. Fake item finder (the test feeds consider /
-- exhausted), AI interface (logs set_think_output / clear / set_utility), leases, game speed and real clock.
--  A. off by default; on at 1x and paused: 400 random searches (several thinks per hearthling, random items, ratings,
--     1.0 hits, exhaustion with and without results): the same AI calls as ACE, in the same order
--  B. on at 4x: a re-think offers the last choice at once (before the finder reports); the finder then finding the same
--     best changes nothing; a better item switches; nothing found withdraws the offer; a 1.0 hit on the offer is no flip;
--     the run starts with the offer (counted)
--  B2. the offer does not renew the memo: 80 s after the search, no offer although it was offered 40 s after it
--  C. no offer when: older than 60 s, item gone or out of the world, filter fails, leased by another, another filter,
--     a non-eat search, reserved by this plan
--  D. a moved ACE function: not applied
--  E. with PATCH 44 best_item_consistent on too (both on by default): both apply (44 on top of this patch's functions);
--     the re-think offer still comes at once at 4x; and 44's own fix still works: a better item found after the search
--     ran out stays the published one when the search runs out again (ACE re-publishes the old item at the new rating)
--  G. The other mod installed: the twin (stand-ins) before or after our load: this patch stays out, PATCH 44 over the twin; no the twin:
--     both apply at the first game loop
--  F. the rating changed since the memo (meal time / weather): the offer comes at today's rating; the search then picks
--     today's best (alone and with PATCH 44); a confirmed offer keeps today's rating; the storage branch too
--     (fails on the code before 2026-11-22, which offered the stored rating)
-- Usage: luarun.exe <lua dll> food_choice_memory_test.lua <stock find_best_reachable_entity_by_type.lua>
--        <ACE ace_find_best_reachable_entity_by_type.lua> <stonehearth_expanded_ace_server.lua>
local STOCK_PATH, ACE_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, calls = {}, loop = {}, now = 1000, speed = 1, leased = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
_G.class = class
_G._radiant = { om = { Entity = {} } }
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_food_choice_memory' and W.switch ~= nil then return W.switch end
               -- PATCH 44 best_item_consistent wraps the same functions: off in A-D (they compare PATCH 10 alone with ACE),
               -- on by default in E (both)
               if k == 'mods.stonehearth.stonehearth_expanded_best_item_consistent' then if W.bic == 'default' then return d end return W.bic or 0 end
               return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end },
   on_game_loop_once = function(_, fn) local t = { fn = fn, alive = true }; function t:destroy() self.alive = false end; W.loop[#W.loop + 1] = t; return t end,
   get_realtime = function() return W.now end,
   gamestate = { now = function() return W.now end },   -- (PATCH 44's restart, 1.1.1: game ms since the last publish)
   entities = { exists = function(e) return e ~= nil and e.valid end, exists_in_world = function(e) return e ~= nil and e.valid and e.in_world end,
                get_world_grid_location = function() return { x = 0, y = 0, z = 0 } end },
}
_G.stonehearth = { ai = { NIL = { NIL = 'nil' }, can_acquire_ai_lease = function(_, item) return not W.leased[item] end },
                   game_speed = { get_game_speed = function() return W.speed end } }
_G.stonehearth_ace = {}
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function load_fb(ace_src)
   local Stock = assert(loadstring(STOCK_SRC, '@stonehearth/ai/actions/find_best_reachable_entity_by_type.lua'))()
   local real_require = require
   _G.require = function(p) if p == 'stonehearth.ai.actions.find_best_reachable_entity_by_type' then return Stock end return real_require(p) end
   local Ace = assert(loadstring(ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_find_best_reachable_entity_by_type.lua'))()
   _G.require = real_require
   for k, v in pairs(Ace) do if type(v) == 'function' then Stock[k] = v end end
   return Stock
end
local function apply(cls, switch)
   W.log, W.switch = {}, switch
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { load_script = function(p) if p:find('find_best_reachable_entity_by_type', 1, true) then return cls end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end

local NEXT = 100
local function item(rating) NEXT = NEXT + 1; local it = { id = NEXT, valid = true, in_world = true, rating = rating, ok = true }; function it:get_id() return self.id end; function it:is_valid() return self.valid end; return it end
local function hearthling() NEXT = NEXT + 1; local e = { id = NEXT, finder = nil }
   function e:get_id() return self.id end
   function e:is_valid() return true end
   function e:add_component() return { find_reachable_entity_type = function(_, loc, filter, consider, opts)
      local f = { consider = consider, exhausted = opts.exhausted_cb, alive = true }
      function f:destroy() self.alive = false end
      e.finder = f
      return f
   end } end
   return e
end
local FILTER = function(it) return it.ok end
local RATING = function(it) return it.rating end
local function new_ai()
   local ai = { CURRENT = { location = {}, self_reserved = {} } }
   function ai:set_think_output(o) W.calls[#W.calls + 1] = 'set:' .. tostring(o.item and o.item.id) end
   function ai:clear_think_output() W.calls[#W.calls + 1] = 'clear' end
   function ai:set_utility(u) W.calls[#W.calls + 1] = string.format('util:%.3f', u) end
   function ai:set_debug_progress() end
   function ai:abort(m) W.calls[#W.calls + 1] = 'abort' end
   return ai
end
local function loops() local q = W.loop; W.loop = {}; for _, t in ipairs(q) do if t.alive then t.fn() end end end
-- one think: start_thinking, the delayed finder start, then feed(items) / exhaust as told; returns the action, ai, calls
local function think(cls, e, args, script)
   W.calls = {}
   local a = setmetatable({}, cls)
   local ai = new_ai()
   if script.reserve then ai.CURRENT.self_reserved[script.reserve.id] = true end
   a:start_thinking(ai, e, args)
   loops()
   local early = table.concat(W.calls, ',')
   for _, step in ipairs(script) do
      if step == 'exhaust' then e.finder.exhausted() else e.finder.consider(step) end
   end
   return a, ai, table.concat(W.calls, ','), early
end
local function args(desc, filter, rating) return { filter_fn = filter or FILTER, rating_fn = rating or RATING, description = desc or 'food container filter', max_items_to_examine = 200, ignore_leases = false } end

local Ace = load_fb()
local P = load_fb()
apply(P, 1)
expect(has('food_choice_memory: applied'), 'applied with the switch')

-- A
local Def = load_fb()
apply(Def, nil)
expect(has('food_choice_memory: applied'), 'A: applied by default')
local Off = load_fb()
apply(Off, 0)
expect(has('food_choice_memory: NOT applied (off (mods.stonehearth.stonehearth_expanded_food_choice_memory = 0; default 1))'), 'A: off with 0')
local seed = 777
local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n + 1 end
local cases = 0
for _, sp in ipairs({ 1, 0 }) do
   W.speed = sp
   for k = 1, 200 do
      local e1, e2 = hearthling(), hearthling()
      local pool = {}
      for i = 1, 6 do pool[i] = item(rnd(10) / 10) end
      for t = 1, 3 do                                              -- three thinks in a row (restarts)
         local script = {}
         for i = 1, rnd(6) do script[#script + 1] = pool[rnd(6)] end
         if rnd(3) > 1 then script[#script + 1] = 'exhaust'; if rnd(2) == 1 then script[#script + 1] = pool[rnd(6)] end end
         local _, _, c1 = think(Ace, e1, args(), script)
         local _, _, c2 = think(P, e2, args(), script)
         expect(c1 == c2, string.format('A: speed %d case %d think %d: ACE %s, patched %s', sp, k, t, c1, c2))
         cases = cases + 1
      end
   end
end
expect(not has('food_choice_memory: patched code is running'), 'A: no offer at 1x / paused')
print(string.format('A ok (%d thinks at 1x / paused: the same AI calls as ACE)', cases))

-- B
W.speed = 4
local e = hearthling()
local x, y, z = item(0.6), item(0.4), item(0.9)
local _, _, c1 = think(P, e, args(), { x, y, 'exhaust' })
expect(c1 == 'set:' .. x.id .. ',util:0.600', 'B: first think picks x: ' .. c1)
local a2, ai2, c2, early2 = think(P, e, args(), { x, y, 'exhaust' })
expect(early2 == 'set:' .. x.id .. ',util:0.600', 'B: the re-think offers x at once: ' .. early2)
expect(c2 == early2, 'B: the finder finding the same best changes nothing: ' .. c2)
expect(has('food_choice_memory: patched code is running'), 'B: running line')
a2:start(ai2, e, args())
local _, _, c3 = think(P, e, args(), { x, z, 'exhaust' })
expect(c3 == 'set:' .. x.id .. ',util:0.600,clear,set:' .. z.id .. ',util:0.900', 'B: a better item switches: ' .. c3)
local _, _, c4 = think(P, e, args(), { 'exhaust' })
expect(c4 == 'set:' .. z.id .. ',util:0.900,clear', 'B: nothing found withdraws the offer: ' .. c4)
local one = item(1.0)
think(P, e, args(), { one })
local _, _, c5 = think(P, e, args(), { one })
expect(c5 == 'set:' .. one.id .. ',util:1.000', 'B: a 1.0 hit on the offer is no flip: ' .. c5)
local st = think(P, e, args('find path to food container'), { y, 'exhaust' })
local _, _, c6, early6 = think(P, e, args('find path to food container'), { y, 'exhaust' })
expect(early6 == 'set:' .. y.id .. ',util:0.400' and c6 == early6, 'B: the storage branch too: ' .. c6)
print('B ok (offer at once; same best: no change; better: switch; nothing: withdrawn; 1.0: no flip; storage branch)')

-- B2: the offer does not renew the memo (pre-beta review #8): re-thinks whose search finds nothing yet keep offering the
-- remembered item only until 60 s after the search that found it, not 60 s after the last offer
local eb2 = hearthling()
local m2 = item(0.7)
local t0 = W.now
think(P, eb2, args(), { m2, 'exhaust' })                       -- a real result at t0
W.now = t0 + 40
local _, _, _, e40 = think(P, eb2, args(), {})                 -- offered at t0 + 40 (the search has not reported)
expect(e40 == 'set:' .. m2.id .. ',util:0.700', 'B2: offered 40 s after the search: ' .. e40)
W.now = t0 + 80
local _, _, _, e80 = think(P, eb2, args(), {})
expect(e80 == '', 'B2: no offer 80 s after the search, though it was offered 40 s ago: ' .. e80)
W.now = t0
print('B2 ok (the memo ages from the search that found it, not from its own offers)')

-- C
local function no_offer(name, prep, a_desc, filter, reserve)
   local h = hearthling()
   local it = item(0.5)
   think(P, h, args(a_desc, filter), { it, 'exhaust' })
   prep(it)
   local _, _, _, early = think(P, h, args(a_desc, filter), { reserve = reserve and it or nil })
   expect(early == '', 'C: ' .. name .. ': no offer (' .. early .. ')')
end
no_offer('older than 60 s', function() W.now = W.now + 61 end)
no_offer('item gone', function(it) it.valid = false end)
no_offer('out of the world', function(it) it.in_world = false end)
no_offer('filter fails', function(it) it.ok = false end)
no_offer('leased by another', function(it) W.leased[it] = true end)
no_offer('reserved by this plan', function() end, nil, nil, true)
no_offer('a non-eat search', function() end, 'haul stuff')
local h = hearthling()
local it = item(0.5)
think(P, h, args(nil, FILTER), { it, 'exhaust' })
local _, _, _, early = think(P, h, args(nil, function(i) return i.ok end), {})
expect(early == '', 'C: another filter: no offer')
print('C ok')

-- D
local Moved = load_fb('\n' .. ACE_SRC)
local moved_st = Moved.start_thinking
apply(Moved, 1)
expect(has('food_choice_memory: NOT applied (FindBestReachableEntityByType is not the ACE 0.9.6.21b one') and Moved.start_thinking == moved_st, 'D: moved')
print('D ok')

-- E: both on by default
W.bic = 'default'
local PB = load_fb()
apply(PB, nil)
expect(has('food_choice_memory: applied') and has('best_item_consistent: applied'), 'E: both applied by default')
local memo = stonehearth_expanded_ace._food_memo_fns
expect(memo and memo.start == PB.start and PB.start_thinking ~= memo.start_thinking and PB._set_result ~= memo._set_result,
      'E: best_item_consistent wraps this patch\'s start_thinking / _set_result, start stays this patch\'s')
W.speed = 4
local eb = hearthling()
local bx, by = item(0.6), item(0.4)
think(PB, eb, args(), { bx, by, 'exhaust' })
local _, _, cb2, earlyb2 = think(PB, eb, args(), { bx, by, 'exhaust' })
expect(earlyb2 == 'set:' .. bx.id .. ',util:0.600' and cb2 == earlyb2, 'E: the re-think offer at once, unchanged by the finder: ' .. cb2)
W.speed = 1
local ea, ep = hearthling(), hearthling()
local ox, oz = item(0.6), item(0.9)
local _, _, ca = think(Ace, ea, args(), { ox, 'exhaust', oz, 'exhaust' })
local ap, _, cp = think(PB, ep, args(), { ox, 'exhaust', oz, 'exhaust' })
expect(ca:sub(-#('set:' .. ox.id .. ',util:0.900')) == 'set:' .. ox.id .. ',util:0.900', 'E: ACE re-publishes the old item at the new rating: ' .. ca)
expect(ap._result == oz and cp:sub(-#('set:' .. oz.id .. ',util:0.900')) == 'set:' .. oz.id .. ',util:0.900', 'E: with both on, the better item stays published: ' .. cp)
expect(has('best_item_consistent: patched code is running'), 'E: best_item_consistent running')
W.bic = nil
print('E ok (both on by default: the offer at once, and the better item kept after the search runs out again)')

-- F (docs\food_choice.md): the rating changed between the memo and the re-think. ACE's eat action makes a new food rater
-- when the meal time or the weather changes and restarts the eat plan right then (eat_action.lua 66-91). The offer must
-- come at today's rating, so the search picks today's best (this patch alone, and with PATCH 44 on top, which makes the
-- offer's rating the bar the search has to beat), and an offer the search confirms keeps today's rating.
local BREAKFAST = function(it) return it.rating end
local LUNCH = function(it) return it.lunch end
for _, both in ipairs({ false, true }) do
   W.bic = both and 'default' or nil
   local PF = load_fb()
   apply(PF, nil)
   expect(has('food_choice_memory: applied') and (has('best_item_consistent: applied') == both), 'F: patches applied (44 ' .. tostring(both) .. ')')
   W.speed = 4
   local hf = hearthling()
   local fruit, stew = item(0.8), item(0.5)                    -- breakfast: fruit 0.8, stew 0.5; lunch: fruit 0, stew 0.5
   fruit.lunch, stew.lunch = 0.0, 0.5
   local _, _, c0 = think(PF, hf, args(nil, nil, BREAKFAST), { fruit, stew, 'exhaust' })
   expect(c0 == 'set:' .. fruit.id .. ',util:0.800', 'F: breakfast picks the fruit: ' .. c0)
   local _, _, c1, early1 = think(PF, hf, args(nil, nil, LUNCH), { fruit, stew, 'exhaust' })
   expect(early1 == 'set:' .. fruit.id .. ',util:0.000', 'F (44 ' .. tostring(both) .. '): offered at today\'s rating: ' .. early1)
   expect(c1 == early1 .. ',clear,set:' .. stew.id .. ',util:0.500', 'F (44 ' .. tostring(both) .. '): the search picks today\'s best: ' .. c1)
   local hg = hearthling()
   local f2, s2 = item(0.8), item(0.3)                         -- still the best at lunch, but rated lower: 0.6
   f2.lunch, s2.lunch = 0.6, 0.3
   think(PF, hg, args(nil, nil, BREAKFAST), { f2, s2, 'exhaust' })
   local _, _, c2 = think(PF, hg, args(nil, nil, LUNCH), { f2, s2, 'exhaust' })
   expect(c2 == 'set:' .. f2.id .. ',util:0.600', 'F (44 ' .. tostring(both) .. '): a confirmed offer keeps today\'s rating: ' .. c2)
   local hs = hearthling()                                     -- the storage branch rates its storage anew too
   local crate = item(0.9)
   crate.lunch = 0.2
   think(PF, hs, args('find path to food container', nil, BREAKFAST), { crate, 'exhaust' })
   local _, _, _, e3 = think(PF, hs, args('find path to food container', nil, LUNCH), {})
   expect(e3 == 'set:' .. crate.id .. ',util:0.200', 'F (44 ' .. tostring(both) .. '): the storage offer at today\'s rating: ' .. e3)
end
W.bic = nil
print('F ok (the remembered pick is offered at today\'s rating: a meal-time change lets the search pick today\'s best, with and without PATCH 44)')
-- G (2026-12-12): the other mod installed. Its fix (stand-ins: our own counting pass-throughs in a chunk named like the other mod's file)
-- holds start_thinking / _set_result, installed before our load or after it (ours waits for the first game loop, so
-- the other mod's install still finds ACE's functions): this patch stays out (the twin's fixes of other bugs kept), PATCH 44 goes over
-- and its fix works, the twin runs under it. Without the twin in the slots: both apply at the first game loop.
do
   W.bic = 'default'
   local mk = assert(loadstring('local f, note = ...; return function(...) note(); return f(...) end', '@aoc/patches/v599_handoff.lua'))
   for _, order in ipairs({ 'other_first', 'ours_first' }) do
      local PG = load_fb()
      local v599 = 0
      local function install_v599()
         PG.start_thinking = mk(PG.start_thinking, function() v599 = v599 + 1 end)
         PG._set_result = mk(PG._set_result, function() v599 = v599 + 1 end)
      end
      _G.aoc = {}
      if order == 'other_first' then install_v599() end
      apply(PG, nil)
      local deferred = has('food_choice_memory: on (another mod is installed') and has('best_item_consistent: on (another mod is installed')
      local ace_at_other = true
      if order == 'ours_first' then
         ace_at_other = debug.getinfo(PG.start_thinking, 'S').source == '@stonehearth_ace/monkey_patches/ace_find_best_reachable_entity_by_type.lua'
         install_v599()
      end
      loops()
      _G.aoc = nil
      expect(deferred and ace_at_other and has('food_choice_memory: with another mod\'s fix present: NOT applied at the first game loop (another mod\'s fix holds start_thinking / _set_result')
             and has('best_item_consistent: with another mod\'s fix present: applied at the first game loop, over another mod\'s handoff fix'),
             'G (' .. order .. '): food_choice_memory stays out, best_item_consistent over the twin')
      W.speed = 1
      local ep = hearthling()
      local ox, oz = item(0.6), item(0.9)
      local ap, _, cp = think(PG, ep, args(), { ox, 'exhaust', oz, 'exhaust' })
      expect(ap._result == oz and cp:sub(-#('set:' .. oz.id .. ',util:0.900')) == 'set:' .. oz.id .. ',util:0.900' and v599 > 0,
             'G (' .. order .. '): the better item stays published over the twin, which runs under ours (' .. cp .. ', ' .. v599 .. ')')
   end
   local PH = load_fb()
   _G.aoc = {}
   apply(PH, nil)
   loops()
   _G.aoc = nil
   expect(has('food_choice_memory: with another mod\'s fix present: applied at the first game loop (the slots are still ACE\'s)')
          and has('best_item_consistent: with another mod\'s fix present: applied at the first game loop') and not has('over another mod\'s handoff fix'), 'G2: the other mod without the twin: both apply at the first game loop')
   W.speed = 4
   local eg = hearthling()
   local gx, gy = item(0.6), item(0.4)
   think(PH, eg, args(), { gx, gy, 'exhaust' })
   local _, _, cg2, earlyg2 = think(PH, eg, args(), { gx, gy, 'exhaust' })
   expect(earlyg2 == 'set:' .. gx.id .. ',util:0.600' and cg2 == earlyg2, 'G2: the re-think offer at once: ' .. cg2)
   W.speed = 1
   W.bic = nil
   print('G ok (the other mod: the twin kept, PATCH 44 over it; without the twin both apply at the first game loop)')
end

print('PASS')
