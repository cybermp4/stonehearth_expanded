-- Offline test for stonehearth_expanded_ace food_quality_first (PATCH 75, docs\food_choice.md 6): among foods that rate the
-- same, the best-made one (item quality) first. Loads the REAL stock eating_lib.lua and mixes in the REAL workshop ACE
-- 0.9.6.21b ace_eating_lib.lua (as ACE's monkey patching does), then applies stonehearth_expanded_ace. Fake catalog
-- (food types: quality 1-6 x meal-time / weather tags x materials), items with and without item quality 1-4. There is no
-- in-game setting (the user dropped it: the build ships the change on); a client_state that fails if asked checks that no
-- player setting is read.
--  A. on by default: for every meal time x weather x preference x intolerance, over every pair of items: a food ACE rates
--     higher still rates higher (as the search compares them, capped at 1); foods ACE rates the same (below 1) are now in
--     item-quality order; ratings of 1 or more, normal quality and items without a quality are unchanged; the lift is
--     exactly 0.0001 x (quality - 1); different ACE ratings are at least 0.0167 apart (the margin the tie-break relies on)
--  B. the search's rule (keep the first of equal ratings, take a strictly better one): the masterwork stew wins in both
--     finding orders (ACE: the first found)
--  C. no player setting is read (client_state is never asked); a storage rating call (4 arguments, ACE's storage
--     rating builder) passes through; a call without an entity gets the tie-break too
--  D. mods.stonehearth.stonehearth_expanded_food_quality_first = 0: not applied, ACE's function untouched; a moved ACE function: not
--     applied
--  A2. every combination of the six meal-time / weather tags (64) x quality 1-6 x item quality (so every food of the
--     appendix table of docs\food_choice.md), every meal time x weather x preference x intolerance: the lift is exact,
--     a rating below 1 stays below 1, and different ACE ratings are further apart than the largest lift (so the order of
--     different foods cannot change)
--  S. stonehearth_expanded_bugfix's stock twin on the REAL stock eating_lib (no ACE): the same order / tie / 1.0 checks for stock's
--     rater (quality 1-6, preference match or not); stands down with ACE loaded, with the switch false, and
--     for a moved stock function (the other mod: applied)
-- Usage: luarun.exe <lua dll> food_quality_first_test.lua <stock eating_lib.lua> <ACE ace_eating_lib.lua>
--        <stonehearth_expanded_ace_server.lua> <stonehearth_expanded_bugfix_server.lua>
local STOCK_PATH, ACE_PATH, MOD_PATH, BF_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, ACE_SRC, MOD_SRC, BF_SRC = read(STOCK_PATH), read(ACE_PATH), read(MOD_PATH), read(BF_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, catalog = {}, setting = {}, now = 1000 }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
_G.class = class
_G._radiant = { om = { Entity = {} } }
local EL                                        -- the eating lib module (stock + ACE mixin)
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d)
               if k == 'mods.stonehearth.stonehearth_expanded_food_quality_first' and W.switch ~= nil then return W.switch end
               if k == 'mods.stonehearth_expanded_bugfix.food_quality_first' and W.bf_switch ~= nil then return W.bf_switch end
               return d end },
   events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end } end,
              listen_once = function() return { destroy = function() end } end },
   on_game_loop_once = function() return { destroy = function() end } end,
   get_realtime = function() return W.now end,
   math = { round = function(x) return math.floor(x + 0.5) end },
   resources = { load_json = function() return nil end },
   entities = { is_material = function(e, m) return m ~= nil and m ~= '' and e.materials[m] == true end,
                -- stock get_quality (eating_lib.lua 3-22): the item's food_container data, then the food uri's food data
                get_entity_data = function(e, c)
                   if type(e) == 'string' then return c == 'stonehearth:food' and W.food_data[e] or nil end
                   return c == 'stonehearth:food_container' and e.food_uri and { food = e.food_uri } or nil end,
                get_player_id = function(e) return e.player end,
                exists = function(e) return e ~= nil end, exists_in_world = function(e) return e ~= nil end,
                get_world_grid_location = function() return { x = 0, y = 0, z = 0 } end },
}
local QUAL = { UNPALATABLE = 0, MINIMUM_VIABLE = 1, RAW_BLAND = 1, RAW_AVERAGE = 2, RAW_TASTY = 3, COOKED_BLAND = 4, COOKED_AVERAGE = 5,
               COOKED_TASTY = 6, INTOLERABLE = -1, LOVELY = 7, MAXIMUM = 7 }                     -- stock + ACE constants.json
_G.stonehearth = {
   ai = { NIL = { NIL = 'nil' }, can_acquire_ai_lease = function() return true end },
   catalog = { get_catalog_data = function(_, uri) return W.catalog[uri] end },
   constants = { food_qualities = QUAL,
                 food = { MEALTIME_START = 14, MEALTIME_BREAKFAST_START = 7, MEALTIME_DINNER_START = 20, PREFERRED_FOOD_BONUS = 1.1 },
                 weather = { weather_types = { COLD = 'cold', HOT = 'hot' } } },
   client_state = { get_client_gameplay_setting = function() W.setting_asked = true; error('a player setting was read') end },
}
_G.stonehearth_ace = {}
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local function load_el(ace_src)
   local Stock = assert(loadstring(STOCK_SRC, '@stonehearth/ai/lib/eating_lib.lua'))()
   local real_require = require
   _G.require = function(p) if p == 'stonehearth.ai.lib.eating_lib' then return Stock end return real_require(p) end
   local Ace = assert(loadstring(ace_src or ACE_SRC, '@stonehearth_ace/monkey_patches/ace_eating_lib.lua'))()
   _G.require = real_require
   for k, v in pairs(Ace) do if type(v) == 'function' then Stock[k] = v end end
   return Stock
end
local function apply(el, switch)
   W.log, W.switch = {}, switch
   EL = el
   _G.stonehearth_expanded_ace = nil
   radiant.mods = { require = function(p) if p == 'stonehearth.ai.lib.eating_lib' then return EL end return nil end,
                    load_script = function(p) error('not stubbed ' .. p) end }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   W.required_loaded()
end

-- food types: quality 1-6 x tag sets; materials: 'fruit' on odd qualities, 'meat' on the cooked ones with lunch tags
local TAGSETS = { {}, { breakfast_time = true }, { lunch_time = true }, { dinner_time = true }, { breakfast_time = true, dinner_time = true },
                  { lunch_time = true, dinner_time = true }, { warming = true }, { refreshing = true }, { dinner_time = true, warming = true },
                  { lunch_time = true, warming = true }, { breakfast_time = true, refreshing = true } }
local ITEMS = {}
for q = 1, 6 do
   for t, tags in ipairs(TAGSETS) do
      local uri = string.format('test:food:q%d_t%d', q, t)
      W.catalog[uri] = { food_satisfaction = 10, food_quality = q,
         food_attributes = { is_warming = tags.warming, is_refreshing = tags.refreshing, is_breakfast_time = tags.breakfast_time,
                             is_lunch_time = tags.lunch_time, is_dinner_time = tags.dinner_time, is_night_time = tags.night_time } }
      local mats = { food = true, fruit = (q % 2 == 1), meat = (q >= 4 and tags.lunch_time == true) }
      for _, iq in ipairs({ false, 1, 2, 3, 4 }) do
         local it = { uri = uri, materials = mats, iq = iq, name = uri .. '@' .. tostring(iq) }
         function it:get_uri() return self.uri end
         function it:get_component(c) if c == 'stonehearth:item_quality' and self.iq then local q2 = self.iq; return { get_quality = function() return q2 end } end return nil end
         ITEMS[#ITEMS + 1] = it
      end
   end
end
local HEARTHLING = { player = 'p1' }
local OTHER = { player = 'p2' }
local function cap(x) return math.min(1.0, x) end    -- as the search compares ratings (ace_find_best... 62)
local function iq(it) return (it.iq and it.iq > 1) and it.iq or 1 end

-- A
local Ace = load_el()
local ace_make = Ace.make_food_rater
local P = load_el()
apply(P, nil)
expect(has('food_quality_first: applied'), 'A: applied by default')
expect(P.make_food_rater ~= Ace.make_food_rater, 'A: the rater builder is wrapped')
local contexts, pairs_checked, ties, min_gap = 0, 0, 0, 1
for _, hour in ipairs({ 20, 14, 7 }) do
   for _, weather in ipairs({ 'normal', 'cold', 'hot' }) do
      for _, prefs in ipairs({ '', 'fruit' }) do
         for _, intol in ipairs({ '', 'meat' }) do
            contexts = contexts + 1
            local base_fn = ace_make(prefs, intol, hour, weather)
            local new_fn = P.make_food_rater(prefs, intol, hour, weather)
            local base, new = {}, {}
            local distinct = {}
            for i, it in ipairs(ITEMS) do
               base[i] = base_fn(it, HEARTHLING)
               new[i] = new_fn(it, HEARTHLING)
               local want = base[i]
               if base[i] < 1 and iq(it) > 1 then want = math.min(1, base[i] + 0.0001 * (iq(it) - 1)) end
               expect(new[i] == want, string.format('A: %s at %d/%s/%s/%s: %s, want %s', it.name, hour, weather, prefs, intol, tostring(new[i]), tostring(want)))
               if base[i] < 1 then distinct[base[i]] = true end
            end
            local vals = {}
            for v in pairs(distinct) do vals[#vals + 1] = v end
            table.sort(vals)
            for k = 2, #vals do min_gap = math.min(min_gap, vals[k] - vals[k - 1]) end
            for a = 1, #ITEMS do
               for b = a + 1, #ITEMS do
                  local ba, bb, na, nb = cap(base[a]), cap(base[b]), cap(new[a]), cap(new[b])
                  if ba > bb then expect(na > nb, 'A: order kept ' .. ITEMS[a].name .. ' > ' .. ITEMS[b].name)
                  elseif ba < bb then expect(na < nb, 'A: order kept ' .. ITEMS[a].name .. ' < ' .. ITEMS[b].name)
                  elseif ba >= 1 then expect(na == nb, 'A: both at 1 stay equal')
                  else
                     ties = ties + 1
                     local qa, qb = iq(ITEMS[a]), iq(ITEMS[b])
                     expect((qa > qb and na > nb) or (qa < qb and na < nb) or (qa == qb and na == nb),
                            'A: a tie goes by item quality ' .. ITEMS[a].name .. ' / ' .. ITEMS[b].name)
                  end
                  pairs_checked = pairs_checked + 1
               end
            end
         end
      end
   end
end
expect(min_gap > 0.016, 'A: different ACE ratings are at least 0.016 apart: ' .. min_gap)
expect(has('food_quality_first: patched code is running'), 'A: running line')
print(string.format('A ok (%d contexts, %d item pairs, %d ties now by item quality; smallest gap between ACE ratings %.4f > 0.0003)',
      contexts, pairs_checked, ties, min_gap))

-- B: the search keeps the first of equal ratings and takes a strictly better one
local function pick(fn, list, who)
   local best, best_r
   for _, it in ipairs(list) do
      local r = cap(fn(it, who))
      if not best or r > best_r then best, best_r = it, r end
   end
   return best
end
local stew_uri = 'test:food:q5_t4'             -- cooked 5, dinner_time
local normal, master, fine
for _, it in ipairs(ITEMS) do
   if it.uri == stew_uri and it.iq == 1 then normal = it end
   if it.uri == stew_uri and it.iq == 4 then master = it end
   if it.uri == stew_uri and it.iq == 2 then fine = it end
end
local lunch = P.make_food_rater('', '', 14, 'normal')
expect(pick(lunch, { normal, master }, HEARTHLING) == master and pick(lunch, { master, normal }, HEARTHLING) == master, 'B: masterwork first in both orders')
expect(pick(lunch, { normal, fine, master }, HEARTHLING) == master and pick(lunch, { fine, normal }, HEARTHLING) == fine, 'B: fine over normal')
local ace_lunch = ace_make('', '', 14, 'normal')
expect(pick(ace_lunch, { normal, master }, HEARTHLING) == normal, 'B: ACE takes the first found')
print('B ok (the masterwork stew wins in both orders; ACE takes the first found)')

-- C: no player setting; other call forms
expect(lunch(master, OTHER) > ace_lunch(master, OTHER), 'C: every player gets it')
expect(lunch(master, HEARTHLING, nil, { x = 1, y = 2, z = 3 }) == lunch(master, HEARTHLING), 'C: the storage rating call (4 arguments)')
expect(lunch(master, nil) > ace_lunch(master, nil), 'C: no entity: on')
expect(not W.setting_asked, 'C: no player setting was read')
print('C ok (no player setting read; storage rating call; no entity)')

-- D
local Off = load_el()
local off_fn = Off.make_food_rater
apply(Off, 0)
expect(has('food_quality_first: NOT applied (off (mods.stonehearth.stonehearth_expanded_food_quality_first = 0; default 1))') and Off.make_food_rater == off_fn, 'D: off with 0')
local Moved = load_el('\n' .. ACE_SRC)
local moved_fn = Moved.make_food_rater
apply(Moved, nil)
expect(has('food_quality_first: NOT applied (EatingLib.make_food_rater is not the ACE 0.9.6.21b one') and Moved.make_food_rater == moved_fn, 'D: moved')
print('D ok (switch 0: ACE untouched; moved ACE function: not applied)')

-- A2: every tag combination (so every food of the appendix table) x quality 1-6 x item quality
local TAGS = { 'breakfast_time', 'lunch_time', 'dinner_time', 'night_time', 'warming', 'refreshing' }
local ALL = {}
for q = 1, 6 do
   for mask = 0, 63 do
      local t = {}
      for b = 1, 6 do if math.floor(mask / 2 ^ (b - 1)) % 2 == 1 then t[TAGS[b]] = true end end
      local uri = string.format('test:all:q%d_m%d', q, mask)
      W.catalog[uri] = { food_satisfaction = 10, food_quality = q,
         food_attributes = { is_warming = t.warming, is_refreshing = t.refreshing, is_breakfast_time = t.breakfast_time,
                             is_lunch_time = t.lunch_time, is_dinner_time = t.dinner_time, is_night_time = t.night_time } }
      local mats = { food = true, fruit = (mask % 3 == 0), meat = (q >= 4 and mask % 5 == 0) }
      for _, iqv in ipairs({ false, 1, 2, 3, 4 }) do
         local it = { uri = uri, materials = mats, iq = iqv, name = uri .. '@' .. tostring(iqv) }
         function it:get_uri() return self.uri end
         function it:get_component(c) if c == 'stonehearth:item_quality' and self.iq then local q2 = self.iq; return { get_quality = function() return q2 end } end return nil end
         ALL[#ALL + 1] = it
      end
   end
end
local P2 = load_el()
apply(P2, nil)
local a2_items, a2_gap = 0, 1
for _, hour in ipairs({ 20, 14, 7 }) do
   for _, weather in ipairs({ 'normal', 'cold', 'hot' }) do
      for _, prefs in ipairs({ '', 'fruit' }) do
         for _, intol in ipairs({ '', 'meat' }) do
            local base_fn, new_fn = ace_make(prefs, intol, hour, weather), P2.make_food_rater(prefs, intol, hour, weather)
            local distinct, vals = {}, {}
            for _, it in ipairs(ALL) do
               local b, nw = base_fn(it, HEARTHLING), new_fn(it, HEARTHLING)
               local want = b
               if b < 1 and iq(it) > 1 then want = math.min(1, b + 0.0001 * (iq(it) - 1)) end
               expect(nw == want and (b >= 1 or nw < 1), 'A2: ' .. it.name .. ' at ' .. hour .. '/' .. weather .. '/' .. prefs .. '/' .. intol)
               if b < 1 then distinct[b] = true end
               a2_items = a2_items + 1
            end
            for v in pairs(distinct) do vals[#vals + 1] = v end
            table.sort(vals)
            for k = 2, #vals do a2_gap = math.min(a2_gap, vals[k] - vals[k - 1]) end
         end
      end
   end
end
expect(a2_gap > 0.0003 + 1e-9, 'A2: the smallest gap between different ACE ratings is above the largest lift: ' .. a2_gap)
print(string.format('A2 ok (%d foods x qualities rated in 36 contexts: lift exact, below 1 stays below 1, smallest gap %.4f > 0.0003)', a2_items, a2_gap))

-- S: stonehearth_expanded_bugfix's stock twin on the real stock eating_lib (no ACE)
local QUAL_STOCK = { UNPALATABLE = 0, MINIMUM_VIABLE = 1, RAW_BLAND = 1, RAW_AVERAGE = 2, RAW_TASTY = 3, COOKED_BLAND = 4,
                     COOKED_AVERAGE = 5, COOKED_TASTY = 6, MAXIMUM = 6 }        -- stock constants.json 417-427
stonehearth.constants.food_qualities = QUAL_STOCK
W.food_data = {}
local SITEMS = {}
for q = 1, 6 do
   for _, fruit in ipairs({ false, true }) do
      local food_uri = string.format('test:stock:q%d_%s_serving', q, tostring(fruit))
      W.food_data[food_uri] = { default = { satisfaction = 10 }, quality = q }
      for _, iqv in ipairs({ false, 1, 2, 3, 4 }) do
         local it = { food_uri = food_uri, materials = { food = true, fruit = fruit }, iq = iqv, name = food_uri .. '@' .. tostring(iqv) }
         function it:get_component(c) if c == 'stonehearth:item_quality' and self.iq then local q2 = self.iq; return { get_quality = function() return q2 end } end return nil end
         SITEMS[#SITEMS + 1] = it
      end
   end
end
local function load_stock(src)
   local S = assert(loadstring(src or STOCK_SRC, '@stonehearth/ai/lib/eating_lib.lua'))()
   return S
end
local function apply_bf(el, bf_switch, ace_loaded, other_mod)
   W.log, W.bf_switch = {}, bf_switch
   EL = el
   _G.stonehearth_expanded_bugfix, _G.aoc = nil, other_mod and {} or nil
   _G.stonehearth_ace = ace_loaded and {} or nil
   radiant.mods = { require = function(p) if p == 'stonehearth.ai.lib.eating_lib' then return EL end return nil end,
                    load_script = function(p) error('not stubbed ' .. p) end }
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   local ok, why = pcall(stonehearth_expanded_bugfix._fixes.food_quality_first)
   W.log[#W.log + 1] = 'BF food_quality_first: ' .. ((not ok and ('ERROR ' .. tostring(why))) or (why and ('NOT applied (' .. why .. ')')) or 'applied')
end
local Stock = load_stock()
local stock_make = Stock.make_food_rater
local SP = load_stock()
apply_bf(SP, nil, false, false)
expect(has('BF food_quality_first: applied') and SP.make_food_rater ~= stock_make, 'S: applied by default without ACE: ' .. table.concat(W.log, ' / '))
local s_pairs, s_ties, at_one = 0, 0, 0
for _, prefs in ipairs({ '', 'fruit' }) do
   local base_fn, new_fn = stock_make(prefs), SP.make_food_rater(prefs)
   local base, new = {}, {}
   for i, it in ipairs(SITEMS) do
      base[i], new[i] = base_fn(it, HEARTHLING), new_fn(it, HEARTHLING)
      local want = base[i]
      if base[i] < 1 and iq(it) > 1 then want = math.min(1, base[i] + 0.0001 * (iq(it) - 1)) end
      expect(new[i] == want, 'S: ' .. it.name .. ' prefs ' .. prefs .. ': ' .. tostring(new[i]) .. ' want ' .. tostring(want))
      if base[i] >= 1 then at_one = at_one + 1; expect(new[i] == base[i], 'S: 1.0 stays 1.0') end
   end
   for a = 1, #SITEMS do
      for b = a + 1, #SITEMS do
         local ba, bb, na, nb = cap(base[a]), cap(base[b]), cap(new[a]), cap(new[b])
         if ba > bb then expect(na > nb, 'S: order kept')
         elseif ba < bb then expect(na < nb, 'S: order kept')
         elseif ba >= 1 then expect(na == nb, 'S: both at 1')
         else
            s_ties = s_ties + 1
            local qa, qb = iq(SITEMS[a]), iq(SITEMS[b])
            expect((qa > qb and na > nb) or (qa < qb and na < nb) or (qa == qb and na == nb), 'S: a tie goes by item quality')
         end
         s_pairs = s_pairs + 1
      end
   end
end
expect(at_one > 0, 'S: some stock foods rate 1.0')
expect(has('food_quality_first: patched code is running'), 'S: running line')
local SA = load_stock()
local sa_fn = SA.make_food_rater
apply_bf(SA, nil, true, false)
expect(has('BF food_quality_first: NOT applied (ACE is loaded') and SA.make_food_rater == sa_fn, 'S: stands down with ACE loaded')
local SO = load_stock()
local so_fn = SO.make_food_rater
apply_bf(SO, false, false, false)
expect(has('BF food_quality_first: NOT applied (off (mods.stonehearth_expanded_bugfix.food_quality_first = false; default true))') and SO.make_food_rater == so_fn, 'S: off with false')
local SC = load_stock()
local sc_fn = SC.make_food_rater
apply_bf(SC, nil, false, true)
expect(has('BF food_quality_first: applied') and SC.make_food_rater ~= sc_fn, 'S: the other mod: applied (the other mod has no fix of this bug)')
local SM = load_stock('\n' .. STOCK_SRC)
local sm_fn = SM.make_food_rater
apply_bf(SM, nil, false, false)
expect(has('BF food_quality_first: NOT applied (EatingLib.make_food_rater is not the stock one') and SM.make_food_rater == sm_fn, 'S: moved')
_G.stonehearth_ace, _G.aoc = {}, nil
print(string.format('S ok (stock twin: %d item pairs, %d ties by item quality, 1.0 stays 1.0; stands down with ACE / switch false / the other mod / moved)', s_pairs, s_ties))
print('PASS')
