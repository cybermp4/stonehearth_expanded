-- Offline test for stonehearth_expanded_aifix recipe_listen_one (exact but for the order among the hearthlings; on by
-- default; the other mod idea v1384, clean-room; our notes item 3). Runs the same random scenario on the REAL stock
-- appeal_component.lua (loaded under its own name) in two worlds: S = stock, F = the same file with the REAL
-- stonehearth_expanded_aifix_server.lua applied (as the baked file). Both use an emulation of the engine's EventManager
-- (as task_listen_index_test: listeners keyed by a global id, dispatched in a hash order of that id, snapshot at dispatch,
-- a listener destroyed meanwhile is skipped, each call protected and its error reported, UNLISTEN removes, listen_once).
-- Ops: hearthlings activated (random preferences), recipe_revealed triggers (any uri), hearthlings destroyed (their
-- closures stay subscribed, as in stock: a late call raises on the destroyed entity / datastore and is reported),
-- injected errors in a reveal, a reveal that triggers the event again (nested), a reveal that activates a new hearthling
-- during the dispatch (not called for that trigger), another listener of the event, game loops.
-- Compared after EVERY op, per hearthling: every read of its preferences (= every call of its closure, and its reveal),
-- every datastore mark, every subject override, in its own order; and the errors reported (as a multiset). The order
-- AMONG hearthlings within one trigger is not compared (stock: the engine's hash order); F's order is checked to be the
-- activation order. Counts: the closure calls equal stock's engine calls; F has ONE engine listener for the event.
-- Variants (both run): alone (appeal_noop_mark + appeal_seen_items off: activate is stock's) and defaults (both on:
-- activate is appeal_noop_mark's wrapper). Then verify = true (counting listeners agree), and the stand-downs.
-- Usage: luarun.exe <lua dll> recipe_listen_one_test.lua <stock appeal_component.lua> <stonehearth_expanded_aifix_server.lua>
--        [seeds] [ops] [mutation]
--   mutations (each must FAIL): no_snapshot, stop_on_error, no_nest_restore, unprotected
local AP_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, OPS = tonumber(arg[3] or '') or 40, tonumber(arg[4] or '') or 400
local MUTATION = (arg[5] ~= nil and arg[5] ~= '' and arg[5] ~= '-') and arg[5] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local AP_SRC, MOD_SRC = read(AP_PATH), read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation anchor not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   no_snapshot = { "      while d_i < d_last do\n         local i = d_i + 1", "      while d_i < n do\n         local i = d_i + 1" },
   stop_on_error = { "            S.errors = S.errors + 1\n", "            S.errors = S.errors + 1\n            break\n" },
   no_nest_restore = { "      d_args, d_argn, d_i, d_last = sa, sn, si, sl\n", "" },
   unprotected = { "if not xpcall(run_rest, radiant.default_xpcall_handler) then", "if not pcall(run_rest) then" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m) if c then passes = passes + 1 else fails = fails + 1; if fails <= 25 then print('FAIL: ' .. m) end end end
local function rng_new(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   local r = {}
   function r.next() s = (s * 16807) % 2147483647; return s end
   function r.int(a, b) return a + r.next() % (b - a + 1) end
   return r
end
local function norm(e) return (tostring(e):gsub('^[^:\n]*:%d+: ', '')) end

local RL_EVENT = 'radiant:crafting:recipe_revealed'
local URIS = { 'u:chair', 'u:table', 'u:rug', 'u:statue', 'u:plant', 'u:banner', 'u:rock', 'u:crate', 'u:nest', 'u:spawn' }
local PREFS = { 'love', 'like', 'dislike' }

-- Point3 / Cube3 (initialize uses Cube3(Point3.zero):inflated(Point3(r, r, r)))
local P3MT = {}
P3MT.__index = P3MT
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end
P3MT.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
function P3MT.distance_to(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
local PointCls = setmetatable({ zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })
local CUBEMT = {}
CUBEMT.__index = CUBEMT
function CUBEMT:inflated() return self end
local function make_constants()
   return { raycast = { STANDING_RAYCAST_HEIGHT = 1 },
            appeal = { APPEAL_SAMPLE_RADIUS = 6, APPEAL_OF_DISLIKED_ITEMS = -2, APPEAL_BONUS_FOR_LOVED_ITEM = 0.5,
                       APPEAL_BONUS_FOR_N_LIKED_ITEMS = { [1] = 0.25 }, APPEAL_SAMPLE_DENOMINATOR = 4,
                       MIN_DISTANCE_BETWEEN_APPEAL_SAMPLES = 3, APPEAL_CACHE_CLEAR_INTERVAL = '1h',
                       EFFECTIVE_APPEAL_UPDATE_INTERVAL = '10m', APPEAL_ADJUSTMENT_PER_GAME_HOUR = 0.5, NUM_LOVES = 1,
                       NUM_LIKES = 2, NUM_DISLIKES = 1, NUM_LIKES_REVEALED_BY_DEFAULT = 1, THOUGHT_BUBBLE_DURATION = '1m',
                       THOUGHT_BUBBLE_COOLDOWN = '2m', LEVELS = {} },
            thought_bubble = { effects = {}, priorities = { APPEAL = 3 } } }
end

-- one world ----------------------------------------------------------------------------------------------------------------
local function new_world(seed, fixed, cfg, opts)
   opts = opts or {}
   local W = { errors = {}, modlog = {}, elog = {}, ents = {}, comps = {}, order = {}, rl_engine_calls = 0, listeners = 0,
               trigger_trace = nil, inject = {} }
   local salt = seed * 7919 + (fixed and 104729 or 0)
   -- engine EventManager emulation
   local next_id = 1
   local by_sender = {}
   local UNLISTEN = { 'remove installed hook' }
   local function hkey(id) return ((id + salt) * 2654435761) % 4294967291 end
   local function listen(sender, event, a, b, once)
      local obj, fn = a, b
      if b == nil then obj, fn = nil, a end
      assert(type(fn) == 'function', 'listen: no function')
      local evs = by_sender[sender]
      if not evs then evs = {}; by_sender[sender] = evs end
      local ls = evs[event]
      if not ls then ls = {}; evs[event] = ls end
      local L = { id = next_id, obj = obj, fn = fn, alive = true, once = once }
      next_id = next_id + 1
      ls[L.id] = L
      L.destroy = function(self) if self.alive then self.alive = false; ls[self.id] = nil end end
      return L
   end
   local function dispatch(sender, event, args, argn)
      local evs = by_sender[sender]
      local ls = evs and evs[event]
      if not ls then return end
      local snap = {}
      for _, L in pairs(ls) do snap[#snap + 1] = L end
      table.sort(snap, function(x, y) return hkey(x.id) < hkey(y.id) end)
      for _, L in ipairs(snap) do
         if L.alive then
            if L.once then L:destroy() end
            if event == RL_EVENT then W.rl_engine_calls = W.rl_engine_calls + 1 end
            local ok, r
            if L.obj ~= nil then ok, r = pcall(L.fn, L.obj, unpack(args, 1, argn))
            else ok, r = pcall(L.fn, unpack(args, 1, argn)) end
            if not ok then
               W.errors[#W.errors + 1] = norm(r)
            elseif r == UNLISTEN then
               L:destroy()
            end
         end
      end
   end
   local function count_listeners(sender, event)
      local n = 0
      for _ in pairs((by_sender[sender] or {})[event] or {}) do n = n + 1 end
      return n
   end
   W.count_listeners = count_listeners

   local env = setmetatable({}, { __index = _G })
   env._G = env
   local C = make_constants()
   local function class() local c = {}; c.__index = c; c.__class = c
      return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
   local radiant
   radiant = {
      class = class,
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
      util = { get_config = function(_, d) return d end,
               get_global_config = function(k, d) if cfg[k] ~= nil then return cfg[k] end return d end },
      log = { write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end,
              create_logger = function() return setmetatable({}, { __index = function() return function(self) return self end end }) end },
      events = { UNLISTEN = UNLISTEN,
                 listen = function(s, e, a, b) W.listeners = W.listeners + 1; return listen(s, e, a, b, false) end,
                 listen_once = function(s, e, a, b) return listen(s, e, a, b, true) end,
                 trigger = function(s, e, ...) dispatch(s, e, { ... }, select('#', ...)) end },
      terrain = { get_entities_in_cube = function() return {} end },
      entities = { has_thought = function() return false end, add_thought = function() end,
                   is_entity_suspended = function() return false end,
                   trace_grid_location = function()
                      local tr = {}
                      function tr:on_changed() return self end
                      function tr:destroy() end
                      return tr
                   end },
      default_xpcall_handler = function(err) W.errors[#W.errors + 1] = norm(err); return err end,
      mods = { require = function(name)
                  if name == 'stonehearth.components.appeal.appeal_component' then return W.AppealComponent end
                  return nil
               end,
               load_script = function(p) error('not stubbed ' .. p) end },
   }
   radiant.on_game_loop = function(_, cb) return radiant.events.listen(radiant, 'radiant:gameloop', cb) end
   radiant.on_game_loop_once = function(_, cb) return radiant.events.listen_once(radiant, 'radiant:gameloop', cb) end
   if opts.lua_events then   -- events.lua with mods.radiant.use_cpp_events = false defines its Lua manager
      radiant.events._listen = function() end
      radiant.events.__init = function() end
   end
   env.radiant = radiant
   env.stonehearth = {
      constants = C,
      calendar = { parse_duration = function() return 10 end, get_elapsed_time = function() return 0 end,
                   set_interval = function() return { destroy = function() end } end },
   }
   env._radiant = { csg = { Point3 = PointCls, Cube3 = function() return setmetatable({}, CUBEMT) end, Color4 = function() return {} end },
                    math = { get_default_rng = function() return { get_int = function(_, a) return a end } end } }
   env.require = function(name)
      if name == 'ai.lib.raycast_lib' then return {} end
      if name == 'constants' then return C end
      error('unexpected require ' .. name)
   end
   W.AppealComponent = setfenv(assert(loadstring((opts.prefix or '') .. AP_SRC, '@stonehearth/components/appeal/appeal_component.lua')), env)()
   if opts.foreign then
      W.AppealComponent.activate = assert(loadstring('return function(self) end', '@other_mod/appeal_patch.lua'))()
   end
   if fixed then
      env.aoc = opts.other_mod and {} or nil
      setfenv(assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua')), env)()
      radiant.events.trigger(radiant, 'radiant:required_loaded')
      env.aoc = nil
      W.mod = env.stonehearth_expanded_aifix
   end
   W.radiant = radiant

   local function elog(id, s) local l = W.elog[id]; l[#l + 1] = s end
   -- a hearthling with its appeal component, activated
   function W.spawn(id, prefs)
      local e = { id = id, destroyed = false }
      W.elog[id] = {}
      local subj = {}
      function subj:add_override(o)
         elog(id, 'override ' .. o.subject .. ' ' .. tostring(o.sentiment) .. ' ' .. tostring(o.permanent) .. ' ' .. tostring(o.unvarying))
         if W.inject[id] then W.inject[id] = nil; error('injected error in h' .. id, 0) end
         if o.subject == 'u:nest' then radiant.events.trigger(radiant, RL_EVENT, { recipe_data = { product_uri = 'u:chair' } }) end
         if o.subject == 'u:spawn' and W.spawn_next then W.spawn_next() end
      end
      e.get_component = function(_, name)
         if e.destroyed then error('h' .. id .. ' is destroyed', 0) end
         if name == 'stonehearth:subject_matter' then return subj end
         return { get_conversation_manager = function() return nil end }
      end
      local o = W.AppealComponent()
      o._entity = e
      o._sv = {}
      o.__saved_variables = { mark_changed = function()
         if e.destroyed then error('datastore of h' .. id .. ' is destroyed', 0) end
         elog(id, 'mark')
      end }
      o:initialize()
      o:activate()
      local p = prefs
      o._sv.item_preferences = setmetatable({}, { __index = function(_, k)
         elog(id, 'read ' .. tostring(k))
         if W.trigger_trace then W.trigger_trace[#W.trigger_trace + 1] = id end
         return p[k]
      end })
      W.ents[id], W.comps[id] = e, o
      W.order[#W.order + 1] = id
   end
   function W.destroy(id) W.comps[id]:destroy(); W.ents[id].destroyed = true end
   return W
end

local function same_list(a, b)
   if #a ~= #b then return false end
   for i = 1, #a do if a[i] ~= b[i] then return false end end
   return true
end
local function sorted(t) local c = {}; for i, v in ipairs(t) do c[i] = v end; table.sort(c); return c end
local function has(W, s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return l end end return nil end

-- one scenario on S and F --------------------------------------------------------------------------------------------------
local TOT = { triggers = 0, nested = 0, spawned_in_dispatch = 0, errors = 0, late = 0, s_engine = 0, f_engine = 0, calls = 0 }
local function scenario(seed, fcfg, label)
   local S = new_world(seed, false, {})
   local F = new_world(seed, true, fcfg)
   expect(has(F, 'recipe_listen_one: applied'), label .. ': applied')
   local r = rng_new(seed)
   local next_id = 0
   local function prefs_for()
      local p = {}
      for _, u in ipairs(URIS) do if r.int(1, 3) == 1 then p[u] = PREFS[r.int(1, 3)] end end
      return p
   end
   local function spawn_both()
      next_id = next_id + 1
      local p = prefs_for()
      S.spawn(next_id, p)
      F.spawn(next_id, p)
   end
   -- a reveal of u:spawn activates a new hearthling in the middle of the dispatch (in each world, at its own moment;
   -- both get the same id and preferences, taken once per trigger)
   local pending_spawn = nil
   local function arm_spawn()
      next_id = next_id + 1
      local id, p = next_id, prefs_for()
      local done = {}
      for _, W in ipairs({ S, F }) do
         W.spawn_next = function()
            if not done[W] then done[W] = true; W.spawn(id, p); TOT.spawned_in_dispatch = TOT.spawned_in_dispatch + (W == F and 1 or 0) end
         end
      end
      pending_spawn = { id = id, p = p, done = done }
   end
   local other = { S = 0, F = 0 }
   for op = 1, OPS do
      local roll = r.int(1, 100)
      local errs_s, errs_f = #S.errors, #F.errors
      local lens = {}
      for id = 1, next_id do lens[id] = { S.elog[id] and #S.elog[id] or 0, F.elog[id] and #F.elog[id] or 0 } end
      local kind
      if roll <= 12 or next_id < 2 then
         kind = 'spawn'; spawn_both()
      elseif roll <= 80 then
         local uri = URIS[r.int(1, #URIS)]
         kind = 'trigger ' .. uri
         if uri == 'u:spawn' then arm_spawn() end
         if uri ~= 'u:nest' and r.int(1, 8) == 1 then   -- an injected error in one hearthling's next override (not with
                                                        -- a nested trigger: which override raises would follow the order)
            local id = r.int(1, next_id)
            S.inject[id], F.inject[id] = true, true
         end
         F.trigger_trace = {}
         local ev = { recipe_data = { product_uri = uri } }
         S.radiant.events.trigger(S.radiant, RL_EVENT, ev)
         F.radiant.events.trigger(F.radiant, RL_EVENT, { recipe_data = { product_uri = uri } })
         TOT.triggers = TOT.triggers + 1
         if uri == 'u:nest' then TOT.nested = TOT.nested + 1 end
         -- F calls the hearthlings in activation order (a nested trigger runs inside its caller's call)
         if uri ~= 'u:nest' then
            local pos, ok = {}, true
            for i, id in ipairs(F.order) do pos[id] = i end
            local last = 0
            for _, id in ipairs(F.trigger_trace) do
               if pos[id] < last then ok = false end
               last = pos[id]
            end
            expect(ok, label .. ' op ' .. op .. ': F calls in activation order')
         end
         F.trigger_trace = nil
         if pending_spawn then
            if not pending_spawn.done[S] then S.spawn(pending_spawn.id, pending_spawn.p) end   -- nobody revealed u:spawn
            if not pending_spawn.done[F] then F.spawn(pending_spawn.id, pending_spawn.p) end
            -- a hearthling activated during the dispatch was not called for it
            expect(#S.elog[pending_spawn.id] == 0 and #F.elog[pending_spawn.id] == 0, label .. ' op ' .. op .. ': not called in the trigger that made it')
            S.spawn_next, F.spawn_next, pending_spawn = nil, nil, nil
         end
         for id in pairs(S.inject) do S.inject[id] = nil end
         for id in pairs(F.inject) do F.inject[id] = nil end
      elseif roll <= 88 then
         local id = r.int(1, next_id)
         kind = 'destroy h' .. id
         if not S.ents[id].destroyed then S.destroy(id); F.destroy(id) end
      elseif roll <= 92 then
         kind = 'other listener'
         S.radiant.events.listen(S.radiant, RL_EVENT, function() other.S = other.S + 1 end)
         F.radiant.events.listen(F.radiant, RL_EVENT, function() other.F = other.F + 1 end)
      else
         kind = 'game loop'
         S.radiant.events.trigger(S.radiant, 'radiant:gameloop')
         F.radiant.events.trigger(F.radiant, 'radiant:gameloop')
      end
      -- compare this op's entries of every hearthling: in its own order; after a nested trigger as a multiset (whether
      -- a hearthling ran for the outer or the inner trigger first follows the order among the hearthlings)
      for id = 1, next_id do
         local a, b = S.elog[id], F.elog[id]
         expect(a ~= nil and b ~= nil, label .. ' op ' .. op .. ': h' .. id .. ' in both worlds')
         if a and b then
            local l0 = lens[id] or { 0, 0 }
            expect(l0[1] == l0[2], label .. ' op ' .. op .. ': h' .. id .. ' history length')
            local sa, sb = {}, {}
            for i = l0[1] + 1, #a do sa[#sa + 1] = a[i] end
            for i = l0[2] + 1, #b do sb[#sb + 1] = b[i] end
            if kind == 'trigger u:nest' then sa, sb = sorted(sa), sorted(sb) end
            expect(same_list(sa, sb), string.format('%s op %d (%s): h%d: stock %s / patched %s', label, op, kind, id,
                  table.concat(sa, ', '):sub(-240), table.concat(sb, ', '):sub(-240)))
         end
      end
      local se, fe = {}, {}
      for i = errs_s + 1, #S.errors do se[#se + 1] = S.errors[i] end
      for i = errs_f + 1, #F.errors do fe[#fe + 1] = F.errors[i] end
      expect(same_list(sorted(se), sorted(fe)), string.format('%s op %d (%s): errors: stock {%s} / patched {%s}', label, op, kind,
            table.concat(se, ' | '), table.concat(fe, ' | ')))
      TOT.errors = TOT.errors + #se
      expect(other.S == other.F, label .. ' op ' .. op .. ': the other listeners ran as often')
   end
   for id = 1, next_id do if S.ents[id] and S.ents[id].destroyed then TOT.late = TOT.late + 1 end end
   local st = F.mod._recipe_listen_one
   local nother = S.count_listeners(S.radiant, RL_EVENT) - next_id
   local counting = fcfg['mods.stonehearth_expanded_aifix.verify'] and next_id or 0   -- verify: a counting listener each
   expect(F.count_listeners(F.radiant, RL_EVENT) == 1 + nother + counting, label .. ': F: one engine listener for the hearthlings (' .. F.count_listeners(F.radiant, RL_EVENT) .. ')')
   expect(st.subscribed == next_id, label .. ': subscribed ' .. st.subscribed .. ' of ' .. next_id)
   expect(st.calls + other.F == S.rl_engine_calls, string.format('%s: closure calls %d + other %d = stock engine calls %d', label, st.calls, other.F, S.rl_engine_calls))
   expect(F.rl_engine_calls == st.dispatches + other.F + (counting > 0 and st.engine_calls or 0), label .. ': F engine calls = triggers + other listeners')
   TOT.s_engine = TOT.s_engine + S.rl_engine_calls
   TOT.f_engine = TOT.f_engine + F.rl_engine_calls
   TOT.calls = TOT.calls + st.calls
   -- the conversation listeners still go to the engine
   for id = 1, next_id do
      expect(S.count_listeners(S.ents[id], 'stonehearth:conversation:start') == F.count_listeners(F.ents[id], 'stonehearth:conversation:start'),
            label .. ': conversation listener of h' .. id)
   end
   return F
end

local ALONE = { ['mods.stonehearth_expanded_aifix.appeal_noop_mark'] = false, ['mods.stonehearth_expanded_aifix.appeal_seen_items'] = false }
for seed = 1, SEEDS do
   scenario(seed, ALONE, 'alone seed ' .. seed)
   local F = scenario(seed + 1000, {}, 'defaults seed ' .. seed)
   expect(has(F, 'appeal_noop_mark: applied'), 'defaults: appeal_noop_mark applied')
end
expect(TOT.nested > 20 and TOT.spawned_in_dispatch > 20 and TOT.errors > 50 and TOT.late > 20,
      string.format('coverage: %d nested, %d activated in a dispatch, %d errors, %d destroyed hearthlings', TOT.nested, TOT.spawned_in_dispatch, TOT.errors, TOT.late))
print(string.format('B ok: %d triggers, %d closure calls; engine calls: stock %d, patched %d; %d nested, %d activated in a dispatch, %d errors reported',
      TOT.triggers, TOT.calls, TOT.s_engine, TOT.f_engine, TOT.nested, TOT.spawned_in_dispatch, TOT.errors))

-- verify --------------------------------------------------------------------------------------------------------------------
do
   local V = scenario(4242, { ['mods.stonehearth_expanded_aifix.verify'] = true }, 'verify')
   V.radiant.events.trigger(V.radiant, 'radiant:gameloop')
   local st = V.mod._recipe_listen_one
   expect(st.engine_calls == st.calls and st.calls > 0 and st.mismatches == 0,
         string.format('verify: %d engine calls counted, %d closure calls, %d mismatches', st.engine_calls, st.calls, st.mismatches))
   expect(has(V, 'recipe_listen_one: first game loop:') and has(V, 'mismatches'), 'verify: the first game loop line')
end
print('verify ok')

-- stand-downs -----------------------------------------------------------------------------------------------------------------
do
   local W = new_world(1, true, { ['mods.stonehearth_expanded_aifix.recipe_listen_one'] = false })
   expect(has(W, 'recipe_listen_one: NOT applied (off (mods.stonehearth_expanded_aifix.recipe_listen_one = false))'), 'off')
   W.spawn(1, {}); W.spawn(2, {})
   expect(W.count_listeners(W.radiant, RL_EVENT) == 2, 'off: one engine listener per hearthling')
   W = new_world(1, true, {}, { other_mod = true })
   expect(has(W, 'recipe_listen_one: NOT applied (another mod is installed)'), 'the other mod')
   W = new_world(1, true, ALONE, { prefix = '\n' })
   expect(has(W, 'recipe_listen_one: NOT applied (AppealComponent:activate is not the stock one'), 'moved file')
   W = new_world(1, true, ALONE, { foreign = true })
   expect(has(W, 'recipe_listen_one: NOT applied (AppealComponent:activate is not the stock one'), 'foreign activate')
   W = new_world(1, true, {}, { lua_events = true })
   expect(has(W, 'recipe_listen_one: NOT applied (the Lua event manager is in use'), 'Lua events')
   -- activate raises: the real listen is back, the error goes on
   W = new_world(1, true, ALONE)
   local real = W.radiant.events.listen
   local AC = W.AppealComponent
   local ok, err = pcall(function()
      local o = AC()
      o._entity = { get_component = function() end }
      o._sv = nil
      o:activate()   -- (no _sv: stock's activate raises half-way)
   end)
   expect(not ok and W.radiant.events.listen == real, 'activate raising: error passed on, listen restored (' .. tostring(err) .. ')')
end
print('stand-downs ok')

if fails > 0 then
   print(string.format('FAILED (%d failures, %d checks passed)', fails, passes))
   os.exit(1)
end
print(string.format('PASS (0 failures, %d checks)', passes))
