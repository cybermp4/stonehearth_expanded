-- Offline test for stonehearth_expanded_aifix appeal_noop_mark (exact; on by default since 2026-11-22; docs\ai_churn.md). Loads the REAL stock
-- appeal_component.lua (all of it) twice, each copy in its own environment (world S = stock, world F = with the REAL
-- stonehearth_expanded_aifix_server.lua loaded as the baked stonehearth/stonehearth_expanded/aifix_server.lua and the switch on), and drives both
-- with the same random operations on fake hearthlings, items, calendar, town, catalog and jobs.
--  A. both switched off (= false): not applied, the class is untouched; default: both applied
--  B. stand-downs: a moved stock function, a function the stock class does not have, no class (the other mod installed, its fix of this bug not in the slot: applied; other_best_of_test)
--  C. random: every op on both worlds; after every op the server _sv (deep), every side effect (thoughts, subjects,
--     bubbles, debug shapes, timers, errors) and the op's result are the same; at every tick end the "client" copy of
--     every appeal datastore (a deep, key-sorted encode of _sv taken when the datastore was marked during the tick;
--     -0 and NaN encoded apart) is the same. Ops: moves (position trace, suspended), item changes, appeal value
--     changes (0, -0 via a negative bonus, NaN), the effective-appeal interval, cache clears, conversations, recipe
--     reveals, the seen command, set_item_preferences / generate_item_preferences, thought calls, readers, timers,
--     destroy (then late samples whose mark_changed throws), injected errors. Coverage check: skipped marks, and
--     same-value samples that must mark after every writer, -0 after +0, NaN.
-- Usage: luarun.exe <lua dll> appeal_noop_mark_test.lua <stock appeal_component.lua> <stonehearth_expanded_aifix_server.lua>
--        [seeds] [ops] [mutation]
--   mutation: no_untouched | no_zero_sign | no_pending | gap_generate | gap_set_prefs (the test must FAIL with any of
--   them; the gap_ ones drop a non-marking writer's wrapper effects - the marking writers are covered by their own mark,
--   so their flag clear is only a safety margin and dropping it changes nothing the client sees)
-- Every seed runs twice: C1 with the game's call pattern (set_item_preferences / generate_item_preferences only on an
-- instance that has not sampled yet - stock's and ACE's callers): the client copies must be EQUAL at every tick end and
-- no pending mark may fire; C2 with any call pattern: a client copy may be AHEAD of stock's (a pending mark sent a write
-- that stock sends at its next mark), never behind (F's copy equals S's or the current _sv), and pending marks fire.
--
-- Also appeal_seen_items (on by default since 2026-11-22, gameplay: the stock ipairs bug, docs\ai_churn.md sections 9 + 10), [variant]:
-- (each "alone" world sets the other switch off: both are on by default)
--   noop (default)  S = stock,     F = appeal_noop_mark on (the test above)
--   seen            S = REFERENCE, F = appeal_seen_items on: side effects, _sv, client copies and the mark count EQUAL
--   both            S = REFERENCE, F = both on: as noop (appeal_noop_mark stays exact with appeal_seen_items on)
-- REFERENCE = the stock file with the intended behaviour as a minimal text edit, written apart from the mod's code:
-- the reveal loop walks the map with pairs; the bubble item is picked in a second pass over the ids in ascending order
-- with stock's strict > (so the lowest id wins among equal ranks); the items not in the cache are noted before the
-- aggregate fills it and the subject loop (pairs) adds those.
--  D. directed (every variant): with appeal_seen_items on (alone and with appeal_noop_mark) a liked item in view is
--     revealed once, the bubble's item is set (love beats like, the lower id among equal ranks whatever the map order)
--     and the bubble shows it, add_subject runs once for each new item and again after a cache clear, the counters
--     match; stock (off) shows the bug: no reveal, no bubble item, no subject.
--   mutations: seen_ipairs | seen_no_new | seen_new_after (pairs alone: new items taken after the aggregate) |
--              seen_no_tiebreak | seen_noop_reject (appeal_noop_mark refuses appeal_seen_items' functions)
--
-- Also appeal_sample_radius (on by default since 2026-12-04, behaviour: the other mod (0.99.1) the twin, an item seen before counts
-- anywhere in the sample cube, a new one only inside the radius); the variants above run with it off:
--   radius          S = RADIUS REFERENCE, F = appeal_sample_radius alone: side effects, _sv, client copies, marks EQUAL
--   all             S = REFERENCE + RADIUS REFERENCE, F = the three on (the defaults): as noop
-- RADIUS REFERENCE = the stock file with stock's radius test (:499-505) also on a cached item (:495-496), a minimal text
-- edit written apart from the mod's code. B checks its stand-downs and that the two others accept its function; R
-- (directed): an item seen inside the radius, then in the cube's corner outside it, counts in stock and not with the
-- fix, as for a hearthling that never saw it; the counters match.
--   mutations: radius_cached_free (the cached item counts anywhere again) | radius_reject (appeal_class refuses the
--              radius function: the two others stand down)
-- Usage with a variant: ... <seeds> <ops> <mutation or -> <variant>
local AP_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, OPS = tonumber(arg[3] or '') or 200, tonumber(arg[4] or '') or 3000
local MUT = (arg[5] ~= nil and arg[5] ~= '-' and arg[5] ~= '') and arg[5] or nil
local VARIANT = arg[6] or 'noop'
assert(VARIANT == 'noop' or VARIANT == 'seen' or VARIANT == 'both' or VARIANT == 'radius' or VARIANT == 'all', 'unknown variant ' .. VARIANT)
local V_NOOP = VARIANT == 'noop' or VARIANT == 'both' or VARIANT == 'all'
local V_SEEN = VARIANT == 'seen' or VARIANT == 'both' or VARIANT == 'all'
local V_RAD = VARIANT == 'radius' or VARIANT == 'all'
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local AP_SRC, MOD_SRC = read(AP_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function mutate(pat, rep)
   local s, n = MOD_SRC:gsub(pat, rep)
   assert(n == 1, 'mutation anchor not found: ' .. pat)
   MOD_SRC = s
end
if MUT == 'no_untouched' then mutate('if untouched%[self%] and previous == aggregate_appeal', 'if previous == aggregate_appeal')
elseif MUT == 'no_zero_sign' then mutate('%(aggregate_appeal ~= 0 or 1 / previous == 1 / aggregate_appeal%)', 'true')
elseif MUT == 'no_pending' then mutate('if pending%[self%] then%s+%-%- %(c%)', 'if false then')
elseif MUT == 'gap_generate' then mutate("'activate', 'generate_item_preferences', 'set_item_preferences',", "'activate', 'set_item_preferences',")
elseif MUT == 'gap_set_prefs' then mutate("'generate_item_preferences', 'set_item_preferences',", "'generate_item_preferences',")
elseif MUT == 'seen_ipairs' then mutate('for id, item in pairs%(items%) do', 'for id, item in ipairs(items) do')
elseif MUT == 'seen_no_new' then mutate('if not recently_seen%[item_id%] then', 'if false then')
elseif MUT == 'seen_new_after' then
   mutate('items = self:_get_surrounding_items%(self%._last_location%)\n',
          'items = self:_get_surrounding_items(self._last_location)\n      aggregate_appeal = self:_get_aggregate_appeal_of_items(items)\n')
   mutate('\n      aggregate_appeal = self:_get_aggregate_appeal_of_items%(items%)\n   else', '\n   else')
elseif MUT == 'seen_no_tiebreak' then mutate(' or %(rank == highest_rank and highest_id ~= nil and id < highest_id%)', '')
elseif MUT == 'seen_noop_reject' then mutate('appeal_class%(appeal_seen_fns%)', 'appeal_class(nil)')
elseif MUT == 'radius_cached_free' then
   mutate('if target_point and distance_to_squared%(raycast_origin, target_point%) <= MAX_SQUARED_RADIUS then', 'if true then')
elseif MUT == 'radius_reject' then
   mutate('and not %(radius_fns ~= nil and radius_fns%[name%] ~= nil and radius_fns%[name%] == fn%)', '')
elseif MUT then error('unknown mutation ' .. MUT) end

-- the REFERENCE for appeal_seen_items (see the top): plain-text edits of the stock file, each anchor exactly once
local function plain_replace(src, old, new)
   local a, b = src:find(old, 1, true)
   assert(a, 'reference anchor not found: ' .. old)
   assert(not src:find(old, b + 1, true), 'reference anchor not unique: ' .. old)
   return src:sub(1, a - 1) .. new .. src:sub(b + 1)
end
-- Every edit keeps the line count (stock error texts carry line numbers, e.g. the assert at stock 391).
local REF_SRC = AP_SRC
REF_SRC = plain_replace(REF_SRC,   -- _check_and_reveal_preferences (stock 465-469): reveal pass, then the bubble pass by id
   '   for _, item in ipairs(items) do\n      local uri = item:get_uri()\n      local preference = self._sv.item_preferences[uri]\n' ..
   '      if preference then\n         self:_reveal_item_preference(uri)\n',
   '   for _, item in pairs(items) do local uri = item:get_uri(); local preference = self._sv.item_preferences[uri]; ' ..
   'if preference then self:_reveal_item_preference(uri) end end\n' ..
   '   local ref_ids = {}; for id in pairs(items) do ref_ids[#ref_ids + 1] = id end; table.sort(ref_ids)\n' ..
   '   for _, ref_id in ipairs(ref_ids) do local item = items[ref_id]\n      local uri = item:get_uri()\n' ..
   '      local preference = self._sv.item_preferences[uri]; if preference then\n')
REF_SRC = plain_replace(REF_SRC,   -- (coverage only) count ties between different uris of the highest rank so far
   '         if DISPLAY_RANKING_BY_PREFERENCE[preference] > DISPLAY_RANKING_BY_PREFERENCE[highest_preference_found] then\n',
   '         if DISPLAY_RANKING_BY_PREFERENCE[preference] == DISPLAY_RANKING_BY_PREFERENCE[highest_preference_found] and ' ..
   'highest_preference_found ~= PREFERENCES_DISLIKE and uri ~= self._thought_provoking_item_uri then REF_TIES = (REF_TIES or 0) + 1 end; ' ..
   'if DISPLAY_RANKING_BY_PREFERENCE[preference] > DISPLAY_RANKING_BY_PREFERENCE[highest_preference_found] then\n')
REF_SRC = plain_replace(REF_SRC,   -- _sample_environment (stock 295-296): note the new items before the aggregate
   '   local aggregate_appeal, items = self:get_local_appeal()\n   self:_check_and_reveal_preferences(items)\n',
   '   local items = self:_get_surrounding_items(self._last_location); local ref_new = {}; ' ..
   'for id in pairs(items) do if not self._recently_seen_entities[id] then ref_new[id] = true end end\n' ..
   '   local aggregate_appeal = self:_get_aggregate_appeal_of_items(items); self:_check_and_reveal_preferences(items)\n')
REF_SRC = plain_replace(REF_SRC,   -- the subject loop (stock 303-304): pairs, the noted items
   '      for _, item in ipairs(items) do\n         if not self._recently_seen_entities[item:get_id()] then\n',
   '      for _, item in pairs(items) do\n         if ref_new[item:get_id()] then\n')
do local _, a = AP_SRC:gsub('\n', ''); local _, b = REF_SRC:gsub('\n', ''); assert(a == b, 'the reference changed the line count') end
-- the RADIUS REFERENCE (appeal_sample_radius): _get_surrounding_items (stock 495-496) tests a cached item's distance too
local RADIUS_OLD = '      if recently_seen_entities[id] then\n         result[id] = item\n'
local RADIUS_NEW = "      if recently_seen_entities[id] then local ref_tp = item:get_component('mob'):get_world_location(); " ..
                   'if ref_tp and distance_to_squared(raycast_origin, ref_tp) <= MAX_SQUARED_RADIUS then\n         result[id] = item end\n'
local REF_RADIUS_SRC = plain_replace(AP_SRC, RADIUS_OLD, RADIUS_NEW)
local REF_ALL_SRC = plain_replace(REF_SRC, RADIUS_OLD, RADIUS_NEW)
do local _, a = AP_SRC:gsub('\n', ''); local _, b = REF_ALL_SRC:gsub('\n', ''); assert(a == b, 'the radius reference changed the line count') end

-- deterministic RNG (LCG), one per stream
local function rng_new(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   local r = {}
   function r.next() s = (s * 16807) % 2147483647; return s end
   function r.int(a, b) return a + r.next() % (b - a + 1) end
   return r
end

-- deep, key-sorted encode (the "client copy"): numbers bit-exact, -0 and NaN apart
local function enc(v)
   local t = type(v)
   if t == 'number' then
      if v ~= v then return 'nan' end
      if v == 0 and 1 / v < 0 then return '-0' end
      return string.format('%.17g', v)
   elseif t == 'table' then
      local ks = {}
      for k in pairs(v) do ks[#ks + 1] = k end
      table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
      local out = {}
      for _, k in ipairs(ks) do out[#out + 1] = tostring(k) .. '=' .. enc(v[k]) end
      return '{' .. table.concat(out, ',') .. '}'
   end
   return t .. ':' .. tostring(v)
end

-- Point3 / Cube3 fakes (the stock file uses +, distance_to, distance_to_squared, inflated, translated)
local P3MT = {}
P3MT.__index = P3MT
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end
P3MT.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
function P3MT.distance_to_squared(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z; return dx * dx + dy * dy + dz * dz end
function P3MT.distance_to(a, b) return math.sqrt(P3MT.distance_to_squared(a, b)) end
local PointCls = setmetatable({ zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local CUBEMT = {}
CUBEMT.__index = CUBEMT
local function cube(c, r) return setmetatable({ c = c, r = r }, CUBEMT) end
function CUBEMT:inflated(p) return cube(self.c, p.x) end
function CUBEMT:translated(p) return cube(self.c + p, self.r) end
local CubeCls = function(p) return cube(p, 0) end

local URIS = { 'u:chair', 'u:table', 'u:rug', 'u:statue', 'u:plant', 'u:banner', 'u:rock', 'u:crate' }
local NO_APPEAL = { ['u:rock'] = true, ['u:crate'] = true }
local function make_constants()
   return { raycast = { STANDING_RAYCAST_HEIGHT = 1 },
            appeal = { APPEAL_SAMPLE_RADIUS = 6, APPEAL_OF_DISLIKED_ITEMS = -2, APPEAL_BONUS_FOR_LOVED_ITEM = 0.5,
                       APPEAL_BONUS_FOR_N_LIKED_ITEMS = { [1] = 0.25, [2] = -3 },   -- [2]: 1 + bonus < 0 gives -0 for a 0 total
                       APPEAL_SAMPLE_DENOMINATOR = 4, MIN_DISTANCE_BETWEEN_APPEAL_SAMPLES = 3,
                       APPEAL_CACHE_CLEAR_INTERVAL = '1h', EFFECTIVE_APPEAL_UPDATE_INTERVAL = '10m',
                       APPEAL_ADJUSTMENT_PER_GAME_HOUR = 0.5, NUM_LOVES = 1, NUM_LIKES = 2, NUM_DISLIKES = 1,
                       NUM_LIKES_REVEALED_BY_DEFAULT = 1, THOUGHT_BUBBLE_DURATION = '1m', THOUGHT_BUBBLE_COOLDOWN = '2m',
                       LEVELS = { { max = -1, thought = 't:ugly', thought_dining = 'd:ugly', thought_crafting = 'c:ugly', thought_bedroom = 'b:ugly' },
                                  { max = 1, thought = 't:plain', thought_dining = 'd:plain', thought_crafting = 'c:plain', thought_bedroom = 'b:plain' },
                                  { max = math.huge, thought = 't:nice', thought_dining = 'd:nice', thought_crafting = 'c:nice', thought_bedroom = 'b:nice' } } },
            thought_bubble = { effects = { THOUGHT = 'e:thought', THOUGHT_LIKE = 'e:like', THOUGHT_LOVE = 'e:love' }, priorities = { APPEAL = 3 } } }
end

-- one world: its own environment, the real appeal_component.lua, fakes; fixed = load the real mod with the switch on
local function new_world(seed, fixed, opts)
   opts = opts or {}
   local W = { trace = {}, modlog = {}, time = 0, ents = {}, inst = {}, items = {}, values = {}, bonus = false,
               recipe_listeners = {}, timers = {}, intervals = {}, next_ids = 1000, debug = opts.debug or false,
               marks = 0, err = {} }
   local function T(s) W.trace[#W.trace + 1] = s end
   W.T = T
   local wr = rng_new(seed * 7 + 3)
   local env = setmetatable({}, { __index = _G })
   env._G = env
   local C = make_constants()
   local function class() local c = {}; c.__index = c; c.__class = c
      return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
   local function inject(k) if W.err[k] then W.err[k] = nil; error('injected ' .. k .. ' error', 0) end end
   local AppealComponent
   local cfg = opts.cfg or {}
   env.radiant = {
      class = class,
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
      shallow_copy = function(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end,
      util = { get_config = function(k, d) if k == 'debug_show_appeal' then return W.debug end return d end,
               get_global_config = function(k, d) if cfg[k] ~= nil then return cfg[k] end
                  if k == 'mods.stonehearth_expanded_aifix.recipe_listen_one' then return false end   -- (recipe_listen_one_test)
                  return d end },
      log = { write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end },
      events = { listen = function(obj, ev, a, b)
         if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end; return { destroy = function() end } end
         if ev == 'radiant:crafting:recipe_revealed' then W.recipe_listeners[#W.recipe_listeners + 1] = a; return { destroy = function() end } end
         if ev == 'stonehearth:conversation:start' then
            local l = { fn = b, s = a, live = true }
            function l:destroy() self.live = false end
            obj.conv_listener = l
            return l
         end
         error('unexpected listen ' .. tostring(ev)) end },
      terrain = { get_entities_in_cube = function(c)
         inject('cube')
         local out = {}
         for id, it in pairs(W.items) do
            local p = it.loc
            if p and math.abs(p.x - c.c.x) <= c.r and math.abs(p.y - c.c.y) <= c.r and math.abs(p.z - c.c.z) <= c.r then out[id] = it end
         end
         return out end },
      entities = {
         has_thought = function(e, th) return e.thought == th end,
         add_thought = function(e, th) inject('thought'); T('add_thought ' .. e.name .. ' ' .. th); e.thought = th end,
         is_entity_suspended = function(e) return e.suspended end,
         trace_grid_location = function(e, name)
            local tr = { live = true }
            function tr:on_changed(fn) self.fn = fn; return self end
            function tr:destroy() T('destroy trace ' .. e.name); self.live = false end
            e.pos_trace = tr
            return tr end,
         get_appeal_optimized = function(item, uri, pid, bonus)
            local v = W.values[uri]
            if v == nil then return nil end
            if bonus then v = v + 1 end
            return v end,
         get_net_worth = function(uri) return #uri end,
         get_world_grid_location = function(e) return e.loc end,
      },
      mods = { require = function(name)
         if name == 'stonehearth.components.appeal.appeal_component' then
            if opts.no_class then return nil end
            return AppealComponent
         end
         return nil end,
               load_script = function(p) error('not stubbed ' .. p) end },
   }
   env.stonehearth = {
      constants = C,
      calendar = {
         parse_duration = function(_, s) return ({ ['1h'] = 100, ['10m'] = 17, ['1m'] = 5, ['2m'] = 9 })[s] or 1 end,
         get_elapsed_time = function() return W.time end,
         get_time_durations = function() return { hour = 100 } end,
         set_interval = function(_, name, period, fn)
            local iv = { name = name, fn = fn, live = true }
            function iv:destroy() self.live = false end
            W.intervals[#W.intervals + 1] = iv
            return iv end,
         set_timer = function(_, name, dur, fn)
            T('set_timer ' .. name)
            local tm = { name = name, fn = fn, live = true }
            function tm:destroy() self.live = false end
            W.timers[#W.timers + 1] = tm
            return tm end },
      catalog = { get_likeable_items = function() return URIS end,
                  get_catalog_data = function(_, uri) if NO_APPEAL[uri] then return nil end return { appeal = 1 } end },
      town = { get_town = function(_, pid) return { get_town_bonus = function(_, b) return W.bonus and {} or nil end } end },
      job = { get_jobs_controller = function(_, pid) return { get_jobs = function()
         return { { foreach_available_recipes = function(_, cb) for _, u in ipairs(W.recipes or {}) do cb({ product_uri = u }) end end } } end } end },
      debug_shapes = { show_box = function(_, e, color, dur, o) T('show_box ' .. tostring(o and o.title)); return 7 end },
   }
   env._radiant = { csg = { Point3 = PointCls, Cube3 = CubeCls, Color4 = function() return {} end },
                    math = { get_default_rng = function() return { get_int = function(_, a, b) return wr.int(a, b) end } end } }
   env.require = function(name)
      if name == 'ai.lib.raycast_lib' then return {} end
      if name == 'constants' then return C end
      error('unexpected require ' .. name)
   end
   local src = opts.src or AP_SRC
   AppealComponent = setfenv(assert(loadstring(src, '@stonehearth/components/appeal/appeal_component.lua')), env)()
   if opts.extra_fn then AppealComponent.shout = function() end end
   if opts.foreign then   -- another mod's replacement of a stock function
      AppealComponent[opts.foreign] = assert(loadstring('return function(self) end', '@other_mod/appeal_patch.lua'))()
   end
   W.AppealComponent = AppealComponent
   if fixed then
      env.aoc = opts.other_mod and {} or nil
      env.stonehearth_expanded_aifix = nil
      setfenv(assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua')), env)()
      W.required_loaded()
      env.aoc = nil
      W.mod = env.stonehearth_expanded_aifix
   end
   W.env = env
   return W
end

local function has(W, s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m, W) if not c then error('FAILED: ' .. m .. (W and ('\n  log: ' .. table.concat(W.modlog, ' / ')) or ''), 2) end end

-- A: switched off; default on
do
   local W = new_world(1, false)
   local before = {}
   for k, v in pairs(W.AppealComponent) do before[k] = v end
   local D = new_world(1, true)
   expect(has(D, 'appeal_noop_mark: applied') and has(D, 'appeal_seen_items: applied'), 'A: both applied by default', D)
   expect(has(D, 'appeal_sample_radius: applied'), 'A: radius applied by default', D)
   local F = new_world(1, true, { cfg = { ['mods.stonehearth_expanded_aifix.appeal_noop_mark'] = false, ['mods.stonehearth_expanded_aifix.appeal_seen_items'] = false,
                                          ['mods.stonehearth_expanded_aifix.appeal_sample_radius'] = false } })
   expect(has(F, 'appeal_noop_mark: NOT applied (off (mods.stonehearth_expanded_aifix.appeal_noop_mark = false; default true))'), 'A: switched off', F)
   expect(has(F, 'appeal_seen_items: NOT applied (off (mods.stonehearth_expanded_aifix.appeal_seen_items = false; default true))'), 'A: seen switched off', F)
   expect(has(F, 'appeal_sample_radius: NOT applied (off (mods.stonehearth_expanded_aifix.appeal_sample_radius = false; default true))'), 'A: radius switched off', F)
   local n = 0
   for k, v in pairs(F.AppealComponent) do
      n = n + 1
      if type(v) == 'function' then
         local i = debug.getinfo(v, 'S')
         expect(i.source == '@stonehearth/components/appeal/appeal_component.lua', 'A: ' .. k .. ' untouched', F)
      end
   end
   expect(n == 23, 'A: 21 functions + __index + __class (' .. n .. ')')
end
print('A ok')

-- B: stand-downs
local RAD_OFF = false   -- appeal_sample_radius in the noop / seen / both worlds (all three are on by default)
local ON = { ['mods.stonehearth_expanded_aifix.appeal_noop_mark'] = true, ['mods.stonehearth_expanded_aifix.appeal_seen_items'] = false,
             ['mods.stonehearth_expanded_aifix.appeal_sample_radius'] = RAD_OFF }
local SEEN = { ['mods.stonehearth_expanded_aifix.appeal_seen_items'] = true, ['mods.stonehearth_expanded_aifix.appeal_noop_mark'] = false,
               ['mods.stonehearth_expanded_aifix.appeal_sample_radius'] = RAD_OFF }
local BOTH = { ['mods.stonehearth_expanded_aifix.appeal_seen_items'] = true, ['mods.stonehearth_expanded_aifix.appeal_noop_mark'] = true,
               ['mods.stonehearth_expanded_aifix.appeal_sample_radius'] = RAD_OFF }
local RADIUS = { ['mods.stonehearth_expanded_aifix.appeal_sample_radius'] = true, ['mods.stonehearth_expanded_aifix.appeal_seen_items'] = false,
                 ['mods.stonehearth_expanded_aifix.appeal_noop_mark'] = false }
local ALL = {}   -- the defaults: the three on
do
   local W = new_world(1, true, { cfg = ON, other_mod = true })
   expect(has(W, 'appeal_noop_mark: applied'), 'B: the other mod installed, its fix not in the slot: ours applies (other_best_of_test)', W)
   W = new_world(1, true, { cfg = ON, src = '\n' .. AP_SRC })
   expect(has(W, 'appeal_noop_mark: NOT applied (AppealComponent:') and has(W, 'is not the stock one'), 'B: moved file', W)
   W = new_world(1, true, { cfg = ON, extra_fn = true })
   expect(has(W, 'appeal_noop_mark: NOT applied (AppealComponent has a function the stock class does not have (shout))'), 'B: extra function', W)
   W = new_world(1, true, { cfg = ON, no_class = true })
   expect(has(W, 'appeal_noop_mark: NOT applied (AppealComponent not found)'), 'B: no class', W)
   W = new_world(1, true, { cfg = ON })
   expect(has(W, 'appeal_noop_mark: applied'), 'B: applied', W)
   W = new_world(1, true, { cfg = ON, foreign = '_check_and_reveal_preferences' })
   expect(has(W, 'appeal_noop_mark: NOT applied (AppealComponent:_check_and_reveal_preferences is not the stock one'), 'B: noop, foreign function', W)
   -- appeal_seen_items
   W = new_world(1, true, { cfg = SEEN, other_mod = true })
   expect(has(W, 'appeal_seen_items: applied'), 'B: seen, the other mod installed, its fix not in the slot: ours applies', W)
   W = new_world(1, true, { cfg = SEEN, src = '\n' .. AP_SRC })
   expect(has(W, 'appeal_seen_items: NOT applied (AppealComponent:') and has(W, 'is not the stock one'), 'B: seen, moved file', W)
   W = new_world(1, true, { cfg = SEEN, extra_fn = true })
   expect(has(W, 'appeal_seen_items: NOT applied (AppealComponent has a function the stock class does not have (shout))'), 'B: seen, extra function', W)
   W = new_world(1, true, { cfg = SEEN, no_class = true })
   expect(has(W, 'appeal_seen_items: NOT applied (AppealComponent not found)'), 'B: seen, no class', W)
   for _, name in ipairs({ '_check_and_reveal_preferences', '_sample_environment', 'get_local_appeal' }) do
      W = new_world(1, true, { cfg = BOTH, foreign = name })
      expect(has(W, 'appeal_seen_items: NOT applied (AppealComponent:' .. name .. ' is not the stock one'), 'B: seen, foreign ' .. name, W)
      expect(has(W, 'appeal_noop_mark: NOT applied (AppealComponent:' .. name .. ' is not the stock one'), 'B: both, foreign ' .. name, W)
   end
   W = new_world(1, true, { cfg = SEEN })
   expect(has(W, 'appeal_seen_items: applied') and has(W, 'appeal_noop_mark: NOT applied (off'), 'B: seen alone', W)
   W = new_world(1, true, { cfg = BOTH })
   expect(has(W, 'appeal_seen_items: applied') and has(W, 'appeal_noop_mark: applied'), 'B: both applied', W)
   local n = 0
   for k, v in pairs(W.AppealComponent) do n = n + 1 end
   expect(n == 23, 'B: both: no new keys (' .. n .. ')')
   for _, name in ipairs({ '_check_and_reveal_preferences', '_sample_environment' }) do
      expect(debug.getinfo(W.AppealComponent[name], 'S').source == '@stonehearth/stonehearth_expanded/aifix_server.lua', 'B: both: ' .. name .. ' replaced', W)
   end
   -- appeal_sample_radius
   W = new_world(1, true, { cfg = RADIUS, other_mod = true })
   expect(has(W, 'appeal_sample_radius: applied'), 'B: radius, the other mod installed, its fix not in the slot: ours applies', W)
   W = new_world(1, true, { cfg = RADIUS, src = '\n' .. AP_SRC })
   expect(has(W, 'appeal_sample_radius: NOT applied (AppealComponent:') and has(W, 'is not the stock one'), 'B: radius, moved file', W)
   W = new_world(1, true, { cfg = RADIUS, extra_fn = true })
   expect(has(W, 'appeal_sample_radius: NOT applied (AppealComponent has a function the stock class does not have (shout))'), 'B: radius, extra function', W)
   W = new_world(1, true, { cfg = RADIUS, no_class = true })
   expect(has(W, 'appeal_sample_radius: NOT applied (AppealComponent not found)'), 'B: radius, no class', W)
   W = new_world(1, true, { cfg = ALL, foreign = '_get_surrounding_items' })
   expect(has(W, 'appeal_sample_radius: NOT applied (AppealComponent:_get_surrounding_items is not the stock one'), 'B: radius, foreign function', W)
   expect(has(W, 'appeal_seen_items: NOT applied (AppealComponent:_get_surrounding_items is not the stock one') and
          has(W, 'appeal_noop_mark: NOT applied (AppealComponent:_get_surrounding_items is not the stock one'), 'B: all, another mod\'s _get_surrounding_items', W)
   W = new_world(1, true, { cfg = RADIUS })
   expect(has(W, 'appeal_sample_radius: applied') and has(W, 'appeal_seen_items: NOT applied (off') and has(W, 'appeal_noop_mark: NOT applied (off'), 'B: radius alone', W)
   W = new_world(1, true, { cfg = ALL })
   expect(has(W, 'appeal_sample_radius: applied') and has(W, 'appeal_seen_items: applied') and has(W, 'appeal_noop_mark: applied'), 'B: all three applied (the others accept the radius function)', W)
   n = 0
   for k, v in pairs(W.AppealComponent) do n = n + 1 end
   expect(n == 23, 'B: all: no new keys (' .. n .. ')')
   for _, name in ipairs({ '_get_surrounding_items', '_check_and_reveal_preferences', '_sample_environment' }) do
      expect(debug.getinfo(W.AppealComponent[name], 'S').source == '@stonehearth/stonehearth_expanded/aifix_server.lua', 'B: all: ' .. name .. ' replaced', W)
   end
end
print('B ok')

-- R: directed (appeal_sample_radius): an item seen inside the radius, then from where it is in the cube but not the radius
do
   local function r_world(cfg)
      local W = new_world(1, cfg ~= nil, { cfg = cfg })
      local e = { name = 'h1', suspended = false, loc = P3(0, 0, 0) }
      W.ents[1] = e
      e.get_component = function(_, n)
         if n == 'stonehearth:subject_matter' then return { add_subject = function() end, add_override = function() end } end
         return { get_conversation_manager = function() return nil end }
      end
      e.add_component = function() return { add_bubble = function() return { destroy = function() end } end } end
      e.get_player_id = function() return 'p1' end
      local o = W.AppealComponent()
      o._entity, o._sv = e, {}
      o.__saved_variables = { mark_changed = function() W.marks = W.marks + 1 end }
      o:initialize()
      o:activate()
      o:set_item_preferences({}, {})
      for _, u in ipairs(URIS) do W.values[u] = 1 end
      local it = { id = 7001, uri = 'u:banner', loc = P3(5, 1, 0) }   -- 5 from the raycast origin (0, 1, 0): inside the radius 6
      it.get_uri = function() return it.uri end
      it.get_id = function() return it.id end
      it.get_component = function(_, n) assert(n == 'mob'); return { get_world_location = function() return it.loc end } end
      W.items[it.id] = it
      W.o = o
      return W
   end
   local function sample_at(W, p) W.o._last_location = p; W.o:_sample_environment(); return W.o._sv.last_sample end
   for _, c in ipairs({ { nil, 'R stock' }, { RADIUS, 'R radius' }, { ALL, 'R all' } }) do
      local cfg, label = c[1], c[2]
      local W = r_world(cfg)
      local first = sample_at(W, P3(0, 0, 0))
      expect(first == 0.25, label .. ': the item inside the radius counts (' .. tostring(first) .. ')', W)
      -- from (0, 0, -5) the item is at (5, 0, 5): inside the cube (half side 6), sqrt(50) = 7.1 from it: outside the radius
      local second = sample_at(W, P3(0, 0, -5))
      expect(second == (cfg and 0 or 0.25), label .. ': the cached item in the cube\'s corner ' .. (cfg and 'no longer counts' or 'counts (the bug)') .. ' (' .. tostring(second) .. ')', W)
      local fresh = r_world(cfg)
      local never = sample_at(fresh, P3(0, 0, -5))
      expect(never == 0, label .. ': a hearthling that never saw it does not count it (' .. tostring(never) .. ')', fresh)
      if cfg then
         local st = W.mod._appeal_sample_radius
         expect(st and st.samples == 2 and st.left_out == 1, label .. ': counters ' .. (st and (st.samples .. ' / ' .. st.left_out) or 'nil'), W)
         expect(has(W, 'appeal_sample_radius: patched code is running'), label .. ': "patched code is running"', W)
         local third = sample_at(W, P3(0, 0, 0))   -- back in range: the cached item counts again
         expect(third == 0.25, label .. ': back inside the radius it counts again (' .. tostring(third) .. ')', W)
      end
   end
end
print('R ok')

-- D: directed (appeal_seen_items): one hearthling at the origin, items in view
local function d_world(cfg)
   local W = new_world(1, cfg ~= nil, { cfg = cfg })
   local e = { name = 'h1', suspended = false, loc = P3(0, 0, 0) }
   W.ents[1] = e
   local subj = { add_subject = function(_, u) W.T('add_subject ' .. u) end,
                  add_override = function(_, o) W.T('add_override ' .. o.subject .. ' ' .. tostring(o.sentiment)) end }
   e.get_component = function(_, n)
      if n == 'stonehearth:subject_matter' then return subj end
      return { get_conversation_manager = function() return nil end }
   end
   e.add_component = function()
      return { add_bubble = function(_, eff, _, _, uri) W.T('bubble ' .. eff .. ' ' .. tostring(uri)); return { destroy = function() end } end }
   end
   e.get_player_id = function() return 'p1' end
   local o = W.AppealComponent()
   o._entity = e
   o._sv = {}
   o.__saved_variables = { mark_changed = function() W.marks = W.marks + 1 end }
   o:initialize()
   o:activate()
   o:set_item_preferences({ ['u:chair'] = 'like', ['u:table'] = 'like', ['u:statue'] = 'love', ['u:plant'] = 'love',
                            ['u:rug'] = 'dislike' }, {})
   for _, u in ipairs(URIS) do W.values[u] = 1 end
   W.o = o
   W.trace = {}
   return W
end
local function d_item(W, id, uri, x, z)
   local it = { id = id, uri = uri, loc = P3(x or 1, 1, z or 1) }
   it.get_uri = function() return it.uri end
   it.get_id = function() return it.id end
   it.get_component = function() return { get_world_location = function() return it.loc end } end
   W.items[id] = it
end
local function d_run(W, fn) W.trace = {}; fn(); local t = W.trace; W.trace = {}; return t end
local function d_sample(W) return d_run(W, function() W.o:_sample_environment() end) end
local function d_interval(W, name) return d_run(W, function() for _, iv in ipairs(W.intervals) do if iv.live and iv.name == name then iv.fn() end end end) end
local function d_count(t, prefix) local n = 0; for _, l in ipairs(t) do if l:sub(1, #prefix) == prefix then n = n + 1 end end; return n end
local function d_check(cfg, label)
   local W = d_world(cfg)
   expect(has(W, 'appeal_seen_items: applied'), label .. ': applied', W)
   if cfg == BOTH then expect(has(W, 'appeal_noop_mark: applied'), label .. ': noop applied', W) end
   d_item(W, 5003, 'u:chair'); d_item(W, 5001, 'u:rug'); d_item(W, 5002, 'u:banner')
   d_item(W, 5009, 'u:statue', 20, 20)   -- out of view
   local t = d_sample(W)
   expect(d_count(t, 'add_override u:chair 1') == 1 and d_count(t, 'add_override u:rug -1') == 1 and d_count(t, 'add_override') == 2,
          label .. ': the liked chair and the disliked rug in view are revealed (' .. table.concat(t, ' | ') .. ')', W)
   expect(W.o._sv.item_discovered_flags['u:chair'] == true and W.o._sv.item_discovered_flags['u:rug'] == true
          and W.o._sv.item_discovered_flags['u:statue'] == nil and W.o._sv.item_discovery_unseen_flag == true, label .. ': flags', W)
   expect(W.o._thought_provoking_item_uri == 'u:chair', label .. ': the bubble item is the chair (' .. tostring(W.o._thought_provoking_item_uri) .. ')', W)
   for _, u in ipairs({ 'u:chair', 'u:rug', 'u:banner' }) do
      expect(d_count(t, 'add_subject ' .. u) == 1, label .. ': the new item ' .. u .. ' becomes a subject once', W)
   end
   expect(d_count(t, 'add_subject') == 3, label .. ': subjects only for the items in view', W)
   t = d_sample(W)   -- the same items again
   expect(d_count(t, 'add_override') == 0 and d_count(t, 'add_subject') == 0, label .. ': revealed once, no subject for an item already seen (' .. table.concat(t, ' | ') .. ')', W)
   expect(W.o._thought_provoking_item_uri == 'u:chair', label .. ': the bubble item stays', W)
   t = d_interval(W, 'effective appeal update')
   expect(d_count(t, 'bubble e:like u:chair') == 1, label .. ': the like bubble shows the chair (' .. table.concat(t, ' | ') .. ')', W)
   W.items[5009].loc = P3(2, 1, 2)   -- the statue (love) comes into view
   t = d_sample(W)
   expect(d_count(t, 'add_override u:statue 1') == 1 and d_count(t, 'add_override') == 1, label .. ': the loved statue is revealed', W)
   expect(d_count(t, 'add_subject u:statue') == 1 and d_count(t, 'add_subject') == 1, label .. ': only the new item becomes a subject', W)
   expect(W.o._thought_provoking_item_uri == 'u:statue', label .. ': love beats like', W)
   d_interval(W, 'clear appeal cache')
   t = d_sample(W)
   expect(d_count(t, 'add_subject') == 4 and d_count(t, 'add_override') == 0, label .. ': after a cache clear the items are new again (' .. table.concat(t, ' | ') .. ')', W)
   local st = W.mod._appeal_seen_items
   expect(st.samples == 4 and st.subjects_added == 8 and st.samples_with_new == 3 and st.revealed == 3 and st.liked_in_view == 4,
          string.format('%s: counters %d %d %d %d %d', label, st.samples, st.subjects_added, st.samples_with_new, st.revealed, st.liked_in_view), W)
   -- equal ranks: the lower id, whatever the order the items were added in
   local R = rng_new(99)
   for k = 1, 60 do
      local Wt = d_world(cfg)
      local a = R.int(100, 60000)
      local b = a + R.int(1, 60000)
      local ua, ub = 'u:statue', 'u:plant'
      if k % 3 == 0 then ua, ub = 'u:chair', 'u:table' end   -- two likes
      local list = { { a, ua }, { b, ub } }
      for f = 1, R.int(0, 6) do list[#list + 1] = { R.int(100, 120000), 'u:banner' } end
      if k % 2 == 0 then list[1], list[2] = list[2], list[1] end
      for _, p in ipairs(list) do if p[1] ~= a and p[1] ~= b or p[2] ~= 'u:banner' then d_item(Wt, p[1], p[2], R.int(-3, 3), R.int(-3, 3)) end end
      d_sample(Wt)
      expect(Wt.o._thought_provoking_item_uri == ua, string.format('%s: equal ranks %d (%s) / %d (%s): the lower id gives the bubble item, got %s',
             label, a, ua, b, ub, tostring(Wt.o._thought_provoking_item_uri)), Wt)
   end
end
if arg[7] == 'skipD' then print('D skipped') else   -- (skipD: to show that C alone catches a mutation too)
d_check(SEEN, 'D seen')
d_check(BOTH, 'D both')
do   -- stock (off): the bug
   local W = d_world(nil)
   d_item(W, 5003, 'u:chair'); d_item(W, 5001, 'u:rug'); d_item(W, 5004, 'u:statue')
   local t = d_sample(W)
   expect(d_count(t, 'add_override') == 0 and d_count(t, 'add_subject') == 0, 'D stock: no reveal, no subject', W)
   expect(W.o._thought_provoking_item_uri == nil and next(W.o._sv.item_discovered_flags) == nil, 'D stock: no bubble item, nothing revealed', W)
   t = d_interval(W, 'effective appeal update')
   expect(d_count(t, 'bubble') == 0, 'D stock: no bubble', W)
end
print('D ok')
end

-- C: random differential
local WRITERS = { 'initialize', 'destroy', 'activate', 'generate_item_preferences', 'set_item_preferences',
                  'mark_item_preferences_seen_command', '_reveal_item_preference', '_update_effective_appeal' }
local COV = { same_untouched = 0, zero_sign = 0, nan = 0 }
if V_NOOP then COV.skipped, COV.c2_ahead, COV.c2_pending_marks = 0, 0, 0 end
if V_SEEN then COV.seen_subjects_added, COV.seen_revealed, COV.seen_liked_in_view, COV.seen_ties = 0, 0, 0, 0 end
if V_RAD then COV.radius_left_out = 0 end
for _, w in ipairs(WRITERS) do COV['same_after_' .. w] = 0 end
local F_CFG = ({ noop = ON, seen = SEEN, both = BOTH, radius = RADIUS, all = ALL })[VARIANT]
local S_SRC = ({ seen = REF_SRC, both = REF_SRC, radius = REF_RADIUS_SRC, all = REF_ALL_SRC })[VARIANT]   -- (noop: stock)
local failures, total_ops, total_errors, total_samples, total_ticks = 0, 0, 0, 0, 0
HIST = {}   -- (global) the current seed's last ops (printed with the first failure)
local function fail(seed, msg)
   failures = failures + 1
   if failures == 1 then for k = math.max(1, #HIST - 30), #HIST do print('  ' .. HIST[k]) end end
   if failures <= 5 then print('seed ' .. seed .. ': ' .. msg) end
end

local function run_seed(seed, mode)
   local debug_on = seed % 5 == 0
   local S = new_world(seed, false, { debug = debug_on, src = S_SRC })
   local F = new_world(seed, true, { debug = debug_on, cfg = F_CFG })
   if (V_NOOP and not has(F, 'appeal_noop_mark: applied')) or (V_SEEN and not has(F, 'appeal_seen_items: applied')) or
      (V_RAD and not has(F, 'appeal_sample_radius: applied')) then
      fail(seed, 'not applied: ' .. table.concat(F.modlog, ' / ')); return
   end
   seed = seed .. ' C' .. mode
   VER, LAST = {}, {}   -- (globals) per slot: the version of its state, its last encode
   -- the stock world records which writers ran on an instance since its last sample, and counts samples (coverage only)
   local since = setmetatable({}, { __mode = 'k' })
   for _, w in ipairs(WRITERS) do
      local orig = S.AppealComponent[w]
      S.AppealComponent[w] = function(self, ...)
         if self then local s = since[self] or {}; s[w] = true; since[self] = s end
         return orig(self, ...)
      end
   end
   S.nsamples = 0
   local sampled = setmetatable({}, { __mode = 'k' })
   do
      local orig = S.AppealComponent._sample_environment
      S.AppealComponent._sample_environment = function(self, ...) S.nsamples = S.nsamples + 1; sampled[self] = true; return orig(self, ...) end
   end
   local function may_write(i) return mode == 2 or (S.inst[i] ~= nil and not sampled[S.inst[i]]) end
   local R = rng_new(tonumber((tostring(seed):match('^%d+'))))
   local function setup(Wd)
      Wd.client, Wd.cv = {}, {}   -- client copy and the version of the state it holds
      for i = 1, 6 do
         local e = { name = 'h' .. i, suspended = false, loc = P3(R and 0 or 0, 0, 0), comps = {} }
         Wd.ents[i] = e
      end
   end
   setup(S); setup(F)
   -- shared op stream: every random draw happens once and is applied to both worlds
   local function new_entity_comps(Wd, i)
      local e = Wd.ents[i]
      local subj = { add_subject = function(_, u) Wd.T('add_subject ' .. e.name .. ' ' .. u) end,
                     add_override = function(_, o) Wd.T('add_override ' .. e.name .. ' ' .. o.subject .. ' ' .. tostring(o.sentiment)) end }
      e.get_component = function(_, n)
         if n == 'stonehearth:subject_matter' then return e.no_subjects and nil or subj end
         if n == 'stonehearth:conversation' then return { get_conversation_manager = function() return e.conv end } end
         error('get_component ' .. n)
      end
      e.add_component = function(_, n)
         assert(n == 'stonehearth:thought_bubble')
         return { add_bubble = function(_, eff, pri, _, uri) Wd.T('bubble ' .. e.name .. ' ' .. eff .. ' ' .. tostring(uri))
            return { destroy = function() Wd.T('bubble_destroy ' .. e.name) end } end }
      end
      e.get_player_id = function() return 'p1' end
   end
   local function create(Wd, i, restore)
      local e = Wd.ents[i]
      new_entity_comps(Wd, i)
      local o = Wd.AppealComponent()
      o._entity = e
      o._sv = {}
      local ds = { dirty = false, dead = false }
      function ds:mark_changed() if self.dead then error('datastore destroyed', 0) end; Wd.marks = Wd.marks + 1; self.dirty = true end
      o.__saved_variables = ds
      o:initialize()
      if restore then for k, v in pairs(restore) do o._sv[k] = v end end
      o:activate()
      Wd.inst[i] = o
      Wd.client[i] = enc(o._sv)   -- the engine sends a new object whole
      Wd.cv[i] = -1               -- (the version after this op, filled in by compare)
      ds.dirty = false
   end
   local function call(Wd, fn)
      local ok, err = pcall(fn, Wd)
      return ok and 'ok' or ('ERR ' .. tostring(err))
   end
   local function both(fn) return call(S, fn), call(F, fn) end
   local function compare(what)
      if #S.trace ~= #F.trace then fail(seed, what .. ': side effects ' .. #S.trace .. ' vs ' .. #F.trace .. '\n  S ' .. table.concat(S.trace, ' | ') .. '\n  F ' .. table.concat(F.trace, ' | ')); return false end
      for k = 1, #S.trace do if S.trace[k] ~= F.trace[k] then fail(seed, what .. ': side effect ' .. S.trace[k] .. ' vs ' .. F.trace[k]); return false end end
      S.trace, F.trace = {}, {}
      for i = 1, 6 do
         local a, b = S.inst[i], F.inst[i]
         if (a == nil) ~= (b == nil) then fail(seed, what .. ': instance ' .. i .. ' exists in one world only'); return false end
         if a and enc(a._sv) ~= enc(b._sv) then fail(seed, what .. ': server _sv of h' .. i .. '\n  S ' .. enc(a._sv) .. '\n  F ' .. enc(b._sv)); return false end
         if a then   -- the slot's state version (both worlds hold the same state)
            local e = enc(a._sv)
            if e ~= LAST[i] then VER[i] = (VER[i] or 0) + 1; LAST[i] = e end
            if S.cv[i] == -1 then S.cv[i] = VER[i] end
            if F.cv[i] == -1 then F.cv[i] = VER[i] end
         end
      end
      return true
   end
   local function tick_end()
      total_ticks = total_ticks + 1
      for _, Wd in ipairs({ S, F }) do
         for i = 1, 6 do
            local o = Wd.inst[i]
            if o and o.__saved_variables.dead then Wd.client[i] = "gone"   -- a destroyed datastore is not sent again
            elseif o and o.__saved_variables.dirty then Wd.client[i] = enc(o._sv); Wd.cv[i] = VER[i]; o.__saved_variables.dirty = false end
         end
      end
      for i = 1, 6 do
         if S.client[i] ~= F.client[i] then
            -- C2: F may hold a NEWER state than S (a pending mark), never an older one
            if mode == 2 and V_NOOP and (F.cv[i] or 0) > (S.cv[i] or 0) then
               COV.c2_ahead = COV.c2_ahead + 1
            else
               fail(seed, 'tick ' .. total_ticks .. ': client copy of h' .. i .. (mode == 2 and ' is behind' or '') .. '\n  S ' .. tostring(S.client[i]) .. '\n  F ' .. tostring(F.client[i]))
               return false
            end
         end
      end
      return true
   end
   local function v_of(d) return ({ 0, 0, 1, 2, -1, 0.5, 3, 0 })[d] end
   -- initial items and values
   for _, Wd in ipairs({ S, F }) do
      for _, u in ipairs(URIS) do Wd.values[u] = 0 end
   end
   for i = 1, 6 do local ok1, ok2 = both(function(Wd) create(Wd, i) end); if ok1 ~= ok2 then fail(seed, 'create ' .. ok1 .. ' / ' .. ok2) end end
   compare('setup'); tick_end()

   local ok_seed = true
   HIST = {}
   for step = 1, OPS do
      total_ops = total_ops + 1
      local op = R.int(1, 100)
      local i = R.int(1, 6)
      local r1, r2, what
      local sample_info = nil
      if op <= 34 then                                                  -- move (the position trace)
         what = 'move'
         local small = R.int(1, 4) == 1
         local nx, nz = R.int(0, 24), R.int(0, 24)
         local susp = R.int(1, 12) == 1
         local So = S.inst[i]
         local pre, n0 = So and So._sv.last_sample, S.nsamples
         r1, r2 = both(function(Wd)
            local e = Wd.ents[i]
            e.suspended = susp
            local tr = e.pos_trace
            if not (tr and tr.live) then return end
            local base = e.loc
            local p = small and P3(base.x + 1, 0, base.z) or P3(nx, 0, nz)
            e.loc = p
            tr.fn(p)
         end)
         if So and S.nsamples > n0 then sample_info = { pre = pre, post = So._sv.last_sample, since = since[So] } end
      elseif op <= 44 then                                              -- items: add / move / remove, small ids sometimes
         what = 'items'
         local id = R.int(1, 3) == 1 and R.int(1, 4) or R.int(100, 140)
         local kind = R.int(1, 3)
         local uri = URIS[R.int(1, #URIS)]
         local x, z = R.int(0, 24), R.int(0, 24)
         local noloc = R.int(1, 10) == 1
         r1, r2 = both(function(Wd)
            if kind == 1 or not Wd.items[id] then
               local it = { id = id, uri = uri, loc = (not noloc) and P3(x, 1, z) or nil }
               it.get_uri = function() return it.uri end
               it.get_id = function() return it.id end
               it.get_component = function(_, n) assert(n == 'mob'); return { get_world_location = function() return it.loc end } end
               Wd.items[id] = it
            elseif kind == 2 then Wd.items[id].loc = P3(x, 1, z)
            else Wd.items[id] = nil end
         end)
      elseif op <= 50 then                                              -- appeal values: 0, -0 path, NaN, town bonus
         what = 'values'
         local uri = URIS[R.int(1, #URIS)]
         local d = R.int(1, 12)
         r1, r2 = both(function(Wd)
            if d <= 8 then Wd.values[uri] = v_of(d)
            elseif d == 9 then Wd.values[uri] = 0 / 0
            elseif d == 10 then Wd.bonus = not Wd.bonus
            else Wd.values[uri] = nil end
         end)
      elseif op <= 58 then                                              -- the effective appeal interval / cache clear
         what = 'interval'
         local adv = R.int(0, 12)
         local pick = R.int(1, 1000)
         r1, r2 = both(function(Wd)
            Wd.time = Wd.time + adv
            local live = {}
            for _, iv in ipairs(Wd.intervals) do if iv.live then live[#live + 1] = iv end end
            if #live > 0 then live[(pick % #live) + 1].fn() end
         end)
      elseif op <= 62 then                                              -- conversation start
         what = 'conversation'
         local uri = R.int(1, 4) == 1 and nil or URIS[R.int(1, #URIS)]
         r1, r2 = both(function(Wd)
            local e = Wd.ents[i]
            e.conv = uri and { get_subject_matter = function() return uri end } or nil
            local l = e.conv_listener
            if l and l.live then l.fn(l.s) end
         end)
      elseif op <= 65 then                                              -- recipe revealed (every instance's listener)
         what = 'recipe'
         local uri = URIS[R.int(1, #URIS)]
         r1, r2 = both(function(Wd) for _, fn in ipairs(Wd.recipe_listeners) do fn({ recipe_data = { product_uri = uri } }) end end)
      elseif op <= 68 then                                              -- the UI's seen command
         what = 'seen'
         r1, r2 = both(function(Wd) local o = Wd.inst[i]; if o then o:mark_item_preferences_seen_command({}, {}) end end)
      elseif op <= 71 then                                              -- set_item_preferences (game creation; no mark)
         what = 'set_prefs'
         local prefs, flags = {}, {}
         for _, u in ipairs(URIS) do
            local d = R.int(1, 5)
            if d == 1 then prefs[u] = 'love' elseif d == 2 then prefs[u] = 'like' elseif d == 3 then prefs[u] = 'dislike' end
            if prefs[u] and R.int(1, 2) == 1 then flags[u] = true end
         end
         local noflags = R.int(1, 4) == 1
         local allowed = may_write(i)
         r1, r2 = both(function(Wd)
            if not allowed then return end
            local o = Wd.inst[i]
            if o then
               local p, f = {}, {}
               for k, v in pairs(prefs) do p[k] = v end
               for k, v in pairs(flags) do f[k] = v end
               o:set_item_preferences(p, (not noflags) and f or nil)
            end
         end)
      elseif op <= 73 then                                              -- generate_item_preferences (no mark)
         what = 'generate'
         local recipes = R.int(1, 2) == 1 and { URIS[R.int(1, #URIS)] } or {}
         local allowed = may_write(i)
         r1, r2 = both(function(Wd) if not allowed then return end; Wd.recipes = recipes; local o = Wd.inst[i]; if o then o:generate_item_preferences() end end)
      elseif op <= 77 then                                              -- thought calls and readers
         what = 'thoughts'
         local k = R.int(1, 7)
         r1, r2 = both(function(Wd)
            local o = Wd.inst[i]
            if not o then return end
            if k == 1 then o:add_dining_appeal_thought() elseif k == 2 then o:add_crafting_appeal_thought()
            elseif k == 3 then o:add_bedroom_appeal_thought()
            elseif k == 4 then Wd.T('get ' .. enc(o:get_item_preferences()) .. enc(o:get_item_preference_discovered_flags()))
            elseif k == 5 then Wd.T('eff ' .. enc(o:get_current_effective_appeal()))
            elseif k == 6 then local a, items = o:get_local_appeal(); Wd.T('local ' .. enc(a))
            else Wd.T('pref ' .. tostring(o:get_item_preference(URIS[1]))) end
         end)
      elseif op <= 80 then                                              -- timers fire
         what = 'timers'
         local pick = R.int(1, 1000)
         r1, r2 = both(function(Wd)
            local live = {}
            for _, tm in ipairs(Wd.timers) do if tm.live then live[#live + 1] = tm end end
            if #live > 0 then local tm = live[(pick % #live) + 1]; tm.live = false; tm.fn() end
         end)
      elseif op <= 84 then                                              -- injected errors for the next call
         what = 'inject'
         local k = ({ 'cube', 'thought' })[R.int(1, 2)]
         r1, r2 = both(function(Wd) Wd.err[k] = true end)
      elseif op <= 86 then                                              -- subjects component gone / back
         what = 'subjects'
         r1, r2 = both(function(Wd) local e = Wd.ents[i]; e.no_subjects = not e.no_subjects end)
      elseif op <= 88 then                                              -- destroy, then sometimes a late sample
         what = 'destroy'
         local late = R.int(1, 2) == 1
         r1, r2 = both(function(Wd)
            local o = Wd.inst[i]
            if not o then return end
            o:destroy()
            o.__saved_variables.dead = true
            if late then o:_sample_environment() end
         end)
      elseif op <= 90 then                                              -- re-create (a new hearthling or a load)
         what = 'create'
         local restore = R.int(1, 2) == 1 and { last_sample = v_of(R.int(1, 8)) / 4, effective_appeal = 0.25,
                                                last_adjust_timestamp = 3, item_discovery_unseen_flag = R.int(1, 2) == 1 } or nil
         r1, r2 = both(function(Wd)
            local o = Wd.inst[i]
            if o and not o.__saved_variables.dead then o:destroy() end
            create(Wd, i, restore)
         end)
      elseif op <= 93 then                                              -- a direct sample (any caller)
         what = 'direct'
         local So = S.inst[i]
         local pre, n0 = So and So._sv.last_sample, S.nsamples
         r1, r2 = both(function(Wd) local o = Wd.inst[i]; if o and not o.__saved_variables.dead then o:_sample_environment() end end)
         if So and S.nsamples > n0 then sample_info = { pre = pre, post = So._sv.last_sample, since = since[So] } end
      else                                                              -- tick end
         what = 'tick'
         r1, r2 = 'ok', 'ok'
         HIST[#HIST + 1] = string.format('step %d tick', step)
         if not tick_end() then ok_seed = false end
      end
      if what ~= 'tick' then
         HIST[#HIST + 1] = string.format('step %d %s h%d -> S marks %d, F marks %d, F skipped %d, result %s', step, what, i,
                                         S.marks, F.marks, F.mod._appeal_noop_mark and F.mod._appeal_noop_mark.skipped or 0, r1)
      end
      if r1 ~= r2 then fail(seed, string.format('step %d %s: S %s / F %s', step, what, r1, r2)); ok_seed = false
      elseif r1 ~= 'ok' then total_errors = total_errors + 1 end
      if ok_seed and not compare('step ' .. step .. ' ' .. what) then ok_seed = false end
      if sample_info then
         local So = S.inst[i]
         if So then since[So] = nil end
         local a, b = sample_info.pre, sample_info.post
         if type(b) == 'number' then
            total_samples = total_samples + 1
            if b ~= b then COV.nan = COV.nan + 1
            elseif a == b and a == 0 and 1 / a ~= 1 / b then COV.zero_sign = COV.zero_sign + 1
            elseif a == b then
               if sample_info.since then
                  for w in pairs(sample_info.since) do COV['same_after_' .. w] = COV['same_after_' .. w] + 1 end
               else COV.same_untouched = COV.same_untouched + 1 end
            end
         end
      end
      if not ok_seed then break end
   end
   if ok_seed then tick_end() end
   local st = F.mod and F.mod._appeal_noop_mark
   if st then
      if st.skipped - st.pending_marks ~= S.marks - F.marks then
         fail(seed, 'skipped ' .. st.skipped .. ' - pending ' .. st.pending_marks .. ' but ' .. (S.marks - F.marks) .. ' fewer marks')
      end
      if mode == 1 and st.pending_marks ~= 0 then fail(seed, st.pending_marks .. ' pending marks with the game call pattern') end
      if mode == 2 then COV.c2_pending_marks = COV.c2_pending_marks + st.pending_marks end
      COV.skipped = COV.skipped + st.skipped
   elseif S.marks ~= F.marks then   -- appeal_seen_items alone: every mark is the reference's
      fail(seed, 'marks: reference ' .. S.marks .. ', appeal_seen_items ' .. F.marks)
   end
   local sst = F.mod and F.mod._appeal_seen_items
   if sst then
      COV.seen_subjects_added = COV.seen_subjects_added + sst.subjects_added
      COV.seen_revealed = COV.seen_revealed + sst.revealed
      COV.seen_liked_in_view = COV.seen_liked_in_view + sst.liked_in_view
      COV.seen_ties = COV.seen_ties + (rawget(S.env, 'REF_TIES') or 0)
   end
   local rst = F.mod and F.mod._appeal_sample_radius
   if rst and V_RAD then
      COV.radius_left_out = COV.radius_left_out + rst.left_out
   end
end
for seed = 1, SEEDS do
   run_seed(seed, 1)
   run_seed(seed, 2)
end

local cov_ok = true
local names = {}
for k in pairs(COV) do names[#names + 1] = k end
table.sort(names)
local cov = {}
for _, k in ipairs(names) do
   cov[#cov + 1] = k .. ' ' .. COV[k]
   -- destroy is not followed by a counted sample (its late sample throws before last_sample is read back)
   if COV[k] == 0 and k ~= 'same_after_destroy' then cov_ok = false; print('coverage: no case ' .. k) end
end
print('coverage: ' .. table.concat(cov, ', '))
if not cov_ok then failures = failures + 1 end
print(string.format('%s: %d seeds x %d ops, %d samples, %d ticks, %d errors passed through, %d marks skipped, %d failures (variant %s)%s',
      failures == 0 and 'PASS' or 'FAIL', SEEDS, OPS, total_samples, total_ticks, total_errors, COV.skipped or 0, failures,
      VARIANT, MUT and (' (mutation ' .. MUT .. ')') or ''))
if failures > 0 then os.exit(1) end
