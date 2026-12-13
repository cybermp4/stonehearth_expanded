-- Offline test for stonehearth_expanded_ace merchant_without_stalls (PATCH 215, on by default; the other mod's fix; the user's
-- yes 2026-12-12 by the rule "yes if that is what ACE meant").
-- ACE's real PlayerMercantile (services/server/mercantile/player_mercantile_controller.lua) is loaded three times: as ACE
-- ships it, "as ACE meant" (the same file with its tier-1 list line, :456, built for a town without stalls too: the
-- stall-less case ACE's :435-439 and :482 already handle) and as ACE ships it with the mod applied. On random towns
-- (merchant catalogs, stall sets, city tiers, weather, cooldowns, kingdoms, trade preferences) with the same seeded
-- random numbers:
--  A. ours = "as meant": the same merchant list, the same random draws, the same limited_by_stalls;
--  B. ACE as shipped never sends a merchant to a town without stalls; with stalls all three agree;
--  C. a town with exclusive stalls only (no tier stall), no exclusive merchant allowed: no merchant, as ACE;
--  D. an error in ACE's tier-1 list: ACE's empty list, counted, no error;
--  E. switch 0: off, ACE's function in its slot; another mod's function in the slot: stands down;
--  F. The other mod first (a pass-through in a chunk named like the other mod's v1284_merch.lua over ACE's): ours takes the slot over ACE's
--     function as it was when the mod file loaded, the stand-in is never called; the other mod first over another mod's function:
--     The other mod's kept; the other mod installed, ours first: applied, nothing taken;
--  G. the published counters and the log lines.
-- Usage: luarun.exe <lua dll> merchant_without_stalls_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = stalls | shuffle | tier | take | atload (each must FAIL)
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local PM_FILE = 'stonehearth_ace/services/server/mercantile/player_mercantile_controller.lua'
local PM_MOD = 'stonehearth_ace.services.server.mercantile.player_mercantile_controller'
local PM_SRC = read(A .. '/services/server/mercantile/player_mercantile_controller.lua')
local WS_SRC = read(K .. '/lib/algorithms/weighted_set.lua')
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   stalls = { '            and type(sv) == \'table\' and type(sv.num_stalls) == \'number\' and not (sv.num_stalls > 0) then',
              '            and type(sv) == \'table\' then' },
   shuffle = { '      table.insert(list, rng:get_int(1, #list + 1), merchant)', '      table.insert(list, merchant)' },
   tier = { '      local merchants = self:_get_available_category_merchants(cur_weather_uri, 1, city_tier)',
            '      local merchants = self:_get_available_category_merchants(cur_weather_uri, 3, city_tier)' },
   take = { '         ace, took = at_load, true', '         ace, took = now, true' },
   atload = { "      if rawget(_G, OTHER_MOD) ~= nil and twin_holds(now, 'v1284_merch.lua') and type(at_load) == 'function' then",
              "      if rawget(_G, OTHER_MOD) ~= nil and twin_holds(now, 'v1284_merch.lua') then" },
}
if MUTATION then
   assert(MUTATIONS[MUTATION], 'unknown mutation ' .. MUTATION)
   mutate(MUTATIONS[MUTATION][1], MUTATIONS[MUTATION][2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

-- "as ACE meant": ACE's own line with the stall-less case in it (the same line count, so the same spans)
local LINE_456 = '(tier_stalls[1] or 0) > 0 and self:_get_available_category_merchants(cur_weather_uri, 1, city_tier),'
local MEANT_SRC
do
   local s, e = PM_SRC:find(LINE_456, 1, true)
   assert(s and not PM_SRC:find(LINE_456, e + 1, true), 'ACE\'s tier-1 list line not found once')
   MEANT_SRC = PM_SRC:sub(1, s - 1) .. '((tier_stalls[1] or 0) > 0 or not has_stalls) and self:_get_available_category_merchants(cur_weather_uri, 1, city_tier),' .. PM_SRC:sub(e + 1)
end

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

local W = { log = {} }
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local RNG = { seed = 1, draws = 0 }
function RNG:next() self.seed = (self.seed * 16807) % 2147483647; self.draws = self.draws + 1; return self.seed end   -- exact in doubles
function RNG:get_int(a, b) return a + self:next() % (b - a + 1) end
function RNG:get_real(a, b) return a + (self:next() / 2147483647) * (b - a) end
local CONST = { mercantile = { category_preferences = { DISABLED = 0, ENABLED = 1, ENCOURAGED = 2 }, ENCOURAGED_MULTIPLIER = 3,
                               MAX_STALL_TIER = 3, MIN_CITY_TIER = 1, DEFAULT_BAD_WEATHER = { ['stonehearth:weather:thunderstorm'] = true } } }
local WeightedSet
_G.class = class
_G.require = function(p)
   if p == 'stonehearth.lib.algorithms.weighted_set' then return WeightedSet end
   if p == 'stonehearth.constants' then return CONST end
   error('require not stubbed: ' .. tostring(p))
end
_G._radiant = { om = { Entity = {} }, csg = { Point3 = setmetatable({}, { __call = function() return {} end }) },
                math = { get_default_rng = function() return RNG end } }
WeightedSet = assert(loadstring(WS_SRC, '@stonehearth/lib/algorithms/weighted_set.lua'))()
_G.stonehearth = {
   population = { get_population = function(_, pid) return { get_city_tier = function() return W.city_tier end } end },
   weather = { get_current_weather = function() return W.weather and { get_uri = function() return W.weather end } or nil end },
}
_G.stonehearth_ace = { mercantile = {
   get_category_merchants = function() if W.category_error then error('category list failed') end return W.categories end,
   get_category_min_city_tier = function(_, cat) return W.cat_min[cat] or 1 end,
   get_exclusive_merchants = function() return W.exclusives end,
} }
local function load_pm(src) return assert(loadstring(src, '@' .. PM_FILE))() end
local PM_OURS                                                          -- the class the mod sees
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_merchant_without_stalls' and W.on ~= nil then return W.on end return d end,
            is_number = function(v) return type(v) == 'number' end, is_string = function(v) return type(v) == 'string' end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end }
              end },
   get_realtime = function() return W.clock end,
   mods = { require = function(p) if p == PM_MOD and PM_OURS then return PM_OURS end return nil end,
            load_script = function(p) error('not stubbed ' .. tostring(p)) end },
}
-- one case: a fresh PlayerMercantile for the mod; before(PM) runs before the mod file loads, between(PM) after it loads
-- and before its apply (the other mod's install). Returns the class, the apply's log lines.
local function apply(o)
   o = o or {}
   W.log, W.on, W.clock = {}, o.on, 0
   _G.stonehearth_expanded_ace = nil
   _G.aoc = o.other_mod and {} or nil
   PM_OURS = (not o.no_pm) and load_pm(PM_SRC) or nil
   if o.before then o.before(PM_OURS) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   if o.between then o.between(PM_OURS) end
   W.required_loaded()
   return PM_OURS
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function fn_in(chunk, inner) return assert(loadstring('local f = ...; return function(...) if f then return f(...) end end', '@' .. chunk))(inner) end
local function src_of(fn) local i = type(fn) == 'function' and debug.getinfo(fn, 'S'); return i and i.source or tostring(fn) end
local function status() return stonehearth_expanded_ace and stonehearth_expanded_ace._fixes and nil end

-- the merchants and the town ------------------------------------------------------------------------------------------
local KINGDOMS = { 'stonehearth:kingdoms:ascendancy', 'stonehearth:kingdoms:rayya_children', 'stonehearth:kingdoms:northern_alliance' }
local WEATHERS = { false, 'stonehearth:weather:sunny', 'stonehearth:weather:rain', 'stonehearth:weather:thunderstorm' }
local function world_for(seed)
   local g = seed * 7919 + 17
   local function rnd(n) g = (g * 16807) % 2147483647; return g % n + 1 end
   local cats, cat_min, keys = {}, {}, {}
   for c = 1, 3 + rnd(5) do
      local cat = 'category_' .. c
      cat_min[cat] = rnd(2)
      cats[cat] = {}
      for m = 1, 2 + rnd(7) do
         local key = cat .. '_merchant_' .. m
         local d = { key = key, min_city_tier = rnd(3), min_stall_tier = rnd(3), weight = rnd(10) }
         if rnd(6) == 1 then d.forbidden_weather = { ['stonehearth:weather:rain'] = true } end
         if rnd(8) == 1 then d.only_kingdom = { [KINGDOMS[rnd(3)]] = true } end
         if rnd(9) == 1 then d.ignore_default_weather = true end
         cats[cat][key] = d
         keys[#keys + 1] = key
      end
   end
   local ex = {}
   for e = 1, rnd(4) - 1 do
      local key = 'exclusive_' .. e
      ex[key] = { key = key, required_stall = 'test:stall_' .. rnd(3), min_city_tier = rnd(2), weight = rnd(5) }
      keys[#keys + 1] = key
   end
   local sv = { player_id = 'player_' .. seed, tier_stalls = { [1] = 0, [2] = 0, [3] = 0 }, exclusive_stalls = {}, num_stalls = 0,
                category_preferences = {}, exclusive_preferences = {}, cooldowns = {} }
   if rnd(2) == 1 then                                                  -- half the towns have stalls
      for tier = 1, 3 do sv.tier_stalls[tier] = rnd(3) - 1; sv.num_stalls = sv.num_stalls + sv.tier_stalls[tier] end
      for s = 1, 3 do local n = rnd(3) - 1; if n > 0 then sv.exclusive_stalls['test:stall_' .. s] = n; sv.num_stalls = sv.num_stalls + n end end
   end
   for cat in pairs(cats) do local p = rnd(5); sv.category_preferences[cat] = (p == 1) and 0 or (p == 2) and 2 or 1 end
   for _, key in ipairs(keys) do if rnd(5) == 1 then sv.cooldowns[key] = rnd(3) end end
   return { categories = cats, cat_min = cat_min, exclusives = ex, sv = sv, city_tier = rnd(3), weather = WEATHERS[rnd(4)] or nil,
            kingdom = KINGDOMS[rnd(3)], num = rnd(5) }
end
local function copy(t) if type(t) ~= 'table' then return t end local c = {}; for k, v in pairs(t) do c[k] = copy(v) end return c end
local function select_with(PM, w, rng_seed)
   W.categories, W.cat_min, W.exclusives, W.city_tier, W.weather = w.categories, w.cat_min, w.exclusives, w.city_tier, w.weather
   RNG.seed, RNG.draws = rng_seed, 0
   local self = setmetatable({ _sv = copy(w.sv), _kingdom_uri = w.kingdom }, { __index = PM })
   local list = PM._get_merchants_to_spawn(self, w.num)
   return table.concat(list, ',') .. ' #' .. RNG.draws .. ' limited=' .. tostring(self._sv.limited_by_stalls), #list
end

-- A / B: random towns ----------------------------------------------------------------------------------------------------
do
   local PM = apply({})
   local PM_ACE, PM_MEANT = load_pm(PM_SRC), load_pm(MEANT_SRC)
   expect(has('merchant_without_stalls: on (a town without market stalls gets its one merchant, who waits by the fire)') and not has('ours took PlayerMercantile'),
          'A: applied, its line')
   expect(src_of(PM._get_merchants_to_spawn):find('stonehearth_expanded_ace', 1, true) ~= nil, 'A: the slot holds ours')
   local same, diff, first_diff = 0, 0, ''
   local stall_less, stall_less_got, ace_stall_less_got, with_stalls, with_stalls_same = 0, 0, 0, 0, 0
   for seed = 1, 400 do
      local w = world_for(seed)
      local meant, nm = select_with(PM_MEANT, w, seed + 1000)
      local ours, no = select_with(PM, w, seed + 1000)
      local ace, na = select_with(PM_ACE, w, seed + 1000)
      if meant == ours then same = same + 1 else diff = diff + 1; if first_diff == '' then first_diff = 'seed ' .. seed .. ': ' .. meant .. ' VS ' .. ours end end
      if w.sv.num_stalls == 0 then
         stall_less = stall_less + 1
         if no > 0 then stall_less_got = stall_less_got + 1 end
         if na > 0 then ace_stall_less_got = ace_stall_less_got + 1 end
      else
         with_stalls = with_stalls + 1
         if ace == ours and ace == meant then with_stalls_same = with_stalls_same + 1 end
      end
   end
   expect(diff == 0 and same == 400, string.format('A: ours = ACE as meant on 400 towns: the same merchants, draws and limited_by_stalls (%d same, %d differ) %s', same, diff, first_diff))
   expect(stall_less > 100 and stall_less_got > stall_less / 2 and ace_stall_less_got == 0,
          string.format('B: towns without stalls: ACE as shipped sends none (%d), ours one in %d of %d (none when no tier-1 merchant may come)', ace_stall_less_got, stall_less_got, stall_less))
   expect(with_stalls > 100 and with_stalls_same == with_stalls, string.format('B: towns with stalls: ACE, as meant and ours agree (%d of %d)', with_stalls_same, with_stalls))
   local n = stonehearth_expanded_ace._merchant_without_stalls
   expect(n and n.added == stall_less_got and n.added + n.none == stall_less and n.failed == 0,
          string.format('G: counters: %d added, %d none, %d failed', n and n.added or -1, n and n.none or -1, n and n.failed or -1))
   expect(has('merchant_without_stalls: patched code is running') and has('merchant_without_stalls: ') and has('merchants for towns without stalls'), 'G: first-run and report lines')
   -- C: exclusive stalls only, no exclusive merchant allowed: no merchant (has_stalls), as ACE
   local w = world_for(7)
   w.sv.tier_stalls, w.sv.exclusive_stalls, w.sv.num_stalls = { [1] = 0, [2] = 0, [3] = 0 }, { ['test:stall_1'] = 1 }, 1
   w.exclusives = { exclusive_1 = { key = 'exclusive_1', required_stall = 'test:stall_1', min_city_tier = 1, weight = 1 } }
   w.sv.cooldowns.exclusive_1 = 2
   local a, na = select_with(PM_ACE, w, 5)
   local b, nb = select_with(PM, w, 5)
   expect(na == 0 and nb == 0 and a == b, 'C: exclusive stalls only, the exclusive merchant on cooldown: no merchant, as ACE (' .. b .. ')')
   -- D: an error in ACE's tier-1 list for a town without stalls: ACE's empty list, counted
   w = world_for(8)
   w.sv.tier_stalls, w.sv.exclusive_stalls, w.sv.num_stalls = { [1] = 0, [2] = 0, [3] = 0 }, {}, 0
   W.category_error = true
   local okd, d, nd = pcall(select_with, PM, w, 5)
   W.category_error = nil
   expect(okd and nd == 0 and n.failed == 1 and tostring(n.last):find('category list failed', 1, true) ~= nil,
          'D: an error in the tier-1 list: no merchant, no error, counted (' .. tostring(d) .. ' / ' .. tostring(n.last) .. ')')
end

-- E: switch 0 / another mod's function / no class ------------------------------------------------------------------------
do
   local ace_fn
   local PM = apply({ on = 0, before = function(P) ace_fn = P._get_merchants_to_spawn end })
   expect(PM._get_merchants_to_spawn == ace_fn and has('merchant_without_stalls: NOT applied (off (mods.stonehearth.stonehearth_expanded_merchant_without_stalls = 0; default 1))')
          or PM._get_merchants_to_spawn == ace_fn and has('stonehearth_expanded_merchant_without_stalls = 0; default 1'),
          'E: switch 0: off, ACE\'s function in the slot (' .. table.concat(W.log, ' / '):sub(1, 300) .. ')')
   local other
   PM = apply({ before = function(P) other = fn_in('other_mod/mercantile.lua', P._get_merchants_to_spawn); P._get_merchants_to_spawn = other end })
   expect(PM._get_merchants_to_spawn == other and has('PlayerMercantile:_get_merchants_to_spawn is not the ACE 0.9.6.21b-0.9.6.23 one'),
          'E: another mod\'s function in the slot: stands down')
   PM = apply({ no_pm = true })
   expect(has('no PlayerMercantile class'), 'E: no class: stands down')
end

-- F: the other mod ---------------------------------------------------------------------------------------------------------------
do
   local calls = 0
   local stand_in
   local PM = apply({ other_mod = true, between = function(P)                  -- The other mod's install after our file loaded
      local inner = P._get_merchants_to_spawn
      stand_in = fn_in('aoc/patches/v1284_merch.lua', function(...) calls = calls + 1; return inner(...) end)
      P._get_merchants_to_spawn = stand_in
   end })
   expect(PM._get_merchants_to_spawn ~= stand_in and src_of(PM._get_merchants_to_spawn):find('stonehearth_expanded_ace', 1, true) ~= nil
          and has('another mod loaded first: ours took PlayerMercantile:_get_merchants_to_spawn from its fix of the same bug (v1284_merch.lua)'),
          'F: the other mod first: ours takes the twin\'s slot, said in the log')
   local PM_MEANT = load_pm(MEANT_SRC)
   local same = 0
   for seed = 1, 60 do
      local w = world_for(seed)
      if select_with(PM_MEANT, w, seed) == select_with(PM, w, seed) then same = same + 1 end
   end
   expect(same == 60 and calls == 0, string.format('F: the other mod first: ours = as meant on 60 towns (%d), the stand-in never called (%d)', same, calls))
   -- The other mod first over another mod's function (ACE's was not there when our file loaded): the other mod's kept
   PM = apply({ other_mod = true, before = function(P) P._get_merchants_to_spawn = fn_in('other_mod/mercantile.lua', P._get_merchants_to_spawn) end,
                between = function(P) stand_in = fn_in('aoc/patches/v1284_merch.lua', P._get_merchants_to_spawn); P._get_merchants_to_spawn = stand_in end })
   expect(PM._get_merchants_to_spawn == stand_in and has('another mod\'s fix holds it and ACE\'s was not there when this file loaded: the other mod\'s fix of this bug is the one used'),
          'F: the other mod first over another mod\'s function: the other mod\'s fix kept, said in the log')
   -- The other mod installed, ours first: applied, nothing taken
   PM = apply({ other_mod = true })
   expect(src_of(PM._get_merchants_to_spawn):find('stonehearth_expanded_ace', 1, true) ~= nil and has('merchant_without_stalls: on (') and not has('another mod loaded first'),
          'F: the other mod installed, ours first: applied, nothing taken')
end

-- the fix is in the mod's lists
expect(MOD_SRC:find("'training_target_in_reach', 'merchant_without_stalls',", 1, true) ~= nil
       and MOD_SRC:find('   merchant_without_stalls = LATE_FIXES.merchant_without_stalls,', 1, true) ~= nil, 'merchant_without_stalls in ORDER and APPLY')

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
