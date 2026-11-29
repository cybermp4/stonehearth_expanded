-- Offline smoke test for mods\stonehearth_expanded_hcprobe (logging only): loads the probe (and hcprobe_combat.lua if given) against
-- fake game classes, drives every hunger hook through plausible sequences, fires the 60 s / 300 s timers and checks:
-- wrappers pass every return value through (incl. nils and 4 values), no probe errors are logged, the load / hmin /
-- food / hist lines appear with the expected classes and counters.
-- Usage: luarun.exe <lua dll> hcprobe_test.lua <stonehearth_expanded_hcprobe_server.lua> [hcprobe_combat.lua]
local MOD_PATH, COMBAT_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local COMBAT_SRC = COMBAT_PATH and read(COMBAT_PATH) or nil
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { now = 1000, gnow = 50000, log = {}, listen = {}, loop = {}, intervals = {} }
local function L(m) W.log[#W.log + 1] = m end
local function class() local c = {}; c.__index = c; return c end

-- fake entities
local NEXT = 100
local function entity(opts)
   NEXT = NEXT + 1
   local e = { id = NEXT, valid = true, comps = {}, uri = opts and opts.uri or 'test:hearthling', player = 'player_1',
               loc = opts and opts.loc or { x = 0, y = 0, z = 0 }, cal = opts and opts.cal or 1000, status = 'stonehearth:ai.actions.status_text.idle',
               acts = {} }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_uri() return self.uri end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   return e
end
local function citizen(cal, state)
   local e = entity({ cal = cal })
   e.state = state
   e.comps['stonehearth:consumption'] = { get_hunger_state = function() return e.state end }
   e.comps['stonehearth:ai'] = { get_status_text_key = function() return e.status end, get_active_activities = function() return e.acts end }
   e.comps['stonehearth:job'] = { get_job_uri = function() return 'stonehearth:jobs:carpenter' end }
   return e
end
local function food(stacks)
   local f = entity({ uri = 'stonehearth:food:berries:berry_basket' })
   f.edible = true
   f.comps['stonehearth:stacks'] = { get_stacks = function() return f.stacks end }
   f.stacks = stacks
   return f
end

-- fake classes (the ones the probe wraps)
local ALERT = 'i18n(stonehearth:ui.game.entities.starving_notification)'
local PF = class()                       -- population faction (stock show_notification_for_citizen logic)
function PF:show_notification_for_citizen(citizen, title, options)
   local id = citizen:get_id()
   if not self._sv.bulletins[id] then self._sv.bulletins[id] = {}
   elseif self._sv.bulletins[id][title] then if options.ignore_on_repeat_add then return end end
   self._sv.bulletins[id][title] = { posted = true }
end
local POP = setmetatable({ _sv = { bulletins = {} } }, PF)
local SC = class()                       -- starvation (stock: the alert is asked for on the false -> true transition)
function SC:_adjust_status()
   local starving = self._entity.state == 5
   if starving and not self._is_malnourished then
      self._is_malnourished = true
      POP:show_notification_for_citizen(self._entity, ALERT, { type = 'alert', ignore_on_repeat_add = true })
   elseif not starving then
      self._is_malnourished = false
   end
end
local CC = class()                       -- consumption
function CC:consume_calories(food_entity) self._entity.cal = self._entity.cal + 500; return 'ok', nil, 3, nil end
local Eat = class()
function Eat:_mark_ready() self._ready = true end
function Eat:_mark_unready(reconsidering) if not self._started then self._ready = false end end
function Eat:start(ai, entity) self._started = true end
function Eat:stop() end
function Eat:stop_thinking() end
local FB = class()
function FB:start_thinking(ai, entity, args) self._ready = false; self._exhausted = false; self._items_examined = 0 end
function FB:_set_result(item, rating, args, entity) self._result = item; self._ready = true end
function FB:start() end
function FB:stop_thinking() end
local PFC = class()
function PFC:find_path_to_entity(location, item, solved_cb, exhausted_cb, managed) W.last_pf = { solved = solved_cb, exhausted = exhausted_cb }; return 'pf' end
local FPRE = class()
function FPRE:start_thinking(ai, entity, args) PFC.find_path_to_entity(nil, nil, args.destination, function() end, function() end) end
local GES = class()
function GES:start_thinking() end
local FPE = class()
function FPE:_start_pathfinder() self._pf = PFC.find_path_to_entity(nil, self._location, self._destination, function() end, function() end) end
function FPE:_on_position_changed()            -- as stock: restart (move the start) past 2 cells
   local c, l = self._entity.loc, self._location
   if c and l and math.sqrt((c.x - l.x) ^ 2 + (c.y - l.y) ^ 2 + (c.z - l.z) ^ 2) > 2 then self._location = { x = c.x, y = c.y, z = c.z } end
end
local FETS = class()
function FETS:start_thinking() end
local GFA = class()
function GFA:run(ai, entity, args) if args and args.abort then error("aborted (test)") end end
local FPA = class()                      -- follow_path_action (H12)
function FPA:run(ai, entity) end
local EI = class()                       -- eat_item (H12)
function EI:run(ai, entity) end
local ET = class()                       -- radiant EffectTracks (E1)
function ET:__init(mgr, entity, path, name) self._effect_path = path; self._name = name; if not W.no_effect then self._effect = { path = path } end end
function ET:_cleanup() end
local FAO = class()
function FAO:_set_failure(kind) self._failures = self._failures or {}; self._failures[kind] = true end
function FAO:_reset_timer() end
local classes = {
   ['stonehearth.components.starvation.starvation_component'] = SC,
   ['stonehearth.components.consumption.consumption_component'] = CC,
   ['stonehearth:actions:eat'] = { _base_action = Eat },
   ['stonehearth:actions:find_best_reachable_entity_by_type'] = FB,
   ['stonehearth:actions:find_path_to_reachable_entity'] = FPRE,
   ['stonehearth:actions:goto_entity_in_storage'] = { _base_action = GES },
   ['stonehearth:actions:find_path_to_entity'] = FPE,
   ['stonehearth.components.pathfinder.pathfinder_component'] = PFC,
   ['stonehearth.ai.actions.find_entity_type_in_storage_action'] = FETS,
   ['stonehearth/ai/actions/get_food_from_container_adjacent.lua'] = GFA,
   ['stonehearth.ai.observers.food_available_observer'] = FAO,
   ['stonehearth:actions:follow_path_action'] = FPA,
   ['stonehearth:actions:eat_item'] = EI,
   ['radiant.modules.effects.effect_tracks'] = ET,
   ['stonehearth.services.server.population.population_faction'] = PF,
   ['stonehearth.ai.lib.eating_lib'] = { is_edible = function(item) return item.edible == true end },
}

-- world: citizens and food
local cz = { citizen(100, 5), citizen(300, 4), citizen(800, 3), citizen(2000, 2), citizen(2500, 1) }
local storage = entity({ uri = 'test:crate' })
storage.comps['stonehearth:storage'] = { eval_best_passing_item = function(_, filter, fn) for _, f in ipairs(W.foods) do if fn(f.id, f) then return end end end }
W.foods = { food(6), food(1), food(4) }
W.leased = W.foods[2]
W.foods[3].loc = nil                     -- carried
local items = {}
for _, f in ipairs(W.foods) do items[f.id] = f end
local junk = entity({ uri = 'test:food:raw_meat' }); items[junk.id] = junk

_G.radiant = {
   log = { write_ = function(_, _, m) L(m) end },
   get_realtime = function() return W.now end,
   mods = { require = function(p) local c = classes[p]; if c == nil then error('no module ' .. p) end return c end,
            load_script = function(p) local c = classes[p]; if c == nil then error('no script ' .. p) end return c end },
   events = { listen = function(obj, ev, fn) W.listen[#W.listen + 1] = { ev = ev, fn = fn } end },
   on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn end,
   set_realtime_interval = function(name, ms, fn) W.intervals[ms] = fn; return { destroy = function() end } end,
   entities = {
      get_resource = function(e, r) return e.cal end,
      get_world_location = function(e) return e.loc end,
      get_world_grid_location = function(e) local l = e.loc; return l and { x = l.x, y = l.y, z = l.z, distance_to = function(a, b) return math.abs(a.x - b.x) + math.abs(a.z - b.z) end } end,
      get_entity_data = function(e, k) if k == 'stonehearth:food_container' and e.edible then return { stacks_per_serving = 2 } end end,
      exists = function(e) return e ~= nil and e:is_valid() end,
      get_player_id = function(e) return e.player end,
      get_carrying = function(e) return e.carrying end,
   },
}
_G.stonehearth = {
   calendar = { get_elapsed_time = function() return W.gnow end },
   constants = { hunger_levels = { HUNGRY = 3, STARVING = 5 } },
   population = { get_non_npc_populations = function()
      return { player_1 = { get_citizens = function() return { each = function() local i = 0; return function() i = i + 1; if cz[i] then return cz[i]:get_id(), cz[i] end end end } end } }
   end },
   inventory = { get_inventory = function() return {
      get_all_items = function() return items end,
      public_container_for = function(_, item) return item == W.foods[1] and storage or nil end,
      container_for = function(_, item) return (item == W.foods[1] or item == W.foods[2]) and storage or nil end,
   } end },
   ai = { get_ai_lease_owner = function(_, item) return item == W.foods[2] and cz[3] or nil end,
          can_acquire_ai_lease = function(_, item) return item ~= W.leased end },
}

-- load the probe. Module loading as in the game: the engine loader (_host:require) maps a full dotted path to a file and
-- returns nil for an unknown one; radiant.mods.require calls it directly; the global require (radiant/lib/env.lua) first
-- tries '<calling mod>.' .. name, the calling mod read from its CALLER's source - so through pcall (a C caller) it only
-- tries the bare name and 'radiant.lib.' .. name. The 2026-11-19 hcprobe2 runs lost the combat part to exactly that.
local HOST = {}
local function host_require(p)
   if HOST[p] == nil and p == 'stonehearth_expanded_hcprobe.hcprobe_combat' and COMBAT_SRC then
      HOST[p] = assert(loadstring(COMBAT_SRC, '@stonehearth_expanded_hcprobe/hcprobe_combat.lua'))()
   end
   if HOST[p] ~= nil then return HOST[p] end
   return classes[p]
end
radiant.mods.require = function(p)
   if p:find('^stonehearth_expanded_hcprobe%.') then return host_require(p) end
   local c = classes[p]; if c == nil then error('no module ' .. p) end return c
end
local real_require = require
_G.require = function(s)
   local info = debug.getinfo(2, 'S')
   local modname = info and info.source and info.source:match('^@([^/\\]*)')
   return (modname and host_require(modname .. '.' .. s)) or host_require(s) or host_require('radiant.lib.' .. s)
end
local probe = assert(loadstring(MOD_SRC, '@stonehearth_expanded_hcprobe/stonehearth_expanded_hcprobe_server.lua'))()
_G.require = real_require
local function fire(ev) for _, l in ipairs(W.listen) do if l.ev == ev then l.fn() end end end
local function loops() local fns = W.loop; W.loop = {}; for _, fn in ipairs(fns) do fn() end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log:\n' .. table.concat(W.log, '\n'), 2) end end

fire('radiant:required_loaded')
fire('stonehearth_ace:server:required_loaded')
loops()
expect(has('hcprobe: installed (hunger: all hooks'), 'installed with all hunger hooks')
-- the starvation alert at load
for _, c in ipairs(cz) do local sc = setmetatable({ _entity = c, _is_malnourished = false }, SC); c.sc = sc end
fire('radiant:game_loaded')
for _, c in ipairs(cz) do c.sc:_adjust_status() end
POP:show_notification_for_citizen(cz[1], ALERT, { ignore_on_repeat_add = true })   -- repeat: suppressed
loops()
expect(has('hcprobe: starve_on ' .. cz[1].id .. ' calories=100 during_load=true'), 'starve_on during load')
expect(has('hcprobe: load citizens=5 states 1/1/1/1/1 (sated/neutral/hungry/famished/starving) starve_on_during_load=1 alerts_posted_during_load=1 alerts_suppressed_during_load=1'), 'load line with alert counts')
expect(has('hcprobe: food load player=player_1 citizens=5 edible_items=3 servings=6 (public 3, ground 0, other storage 1, carried 2; leased 1, other owner 0)'), 'food census: ' .. tostring(has('food load')))
expect(has('nonedible_foodlike test:food:raw_meat=1'), 'non-edible food-like listed')

-- pass-through of every return value
local cc = setmetatable({ _entity = cz[5] }, CC)
local r = { cc:consume_calories(W.foods[1]) }
expect(select('#', cc:consume_calories(W.foods[1])) == 4 and r[1] == 'ok' and r[2] == nil and r[3] == 3, 'all return values passed through')

-- hearthling 3 (hungry): eat ready, ground search found the same item twice, path exhausted twice on it
local h = cz[3]
local eat = setmetatable({ _entity = h, _ready = false, _started = false }, Eat)
eat:_mark_ready()
local fb = setmetatable({}, FB)
fb:start_thinking(nil, h, { description = 'food container filter' })
W.now = W.now + 3
fb:_set_result(W.foods[1], 0.6, {}, h)
fb:stop_thinking()
local fb2 = setmetatable({}, FB)
fb2:start_thinking(nil, h, { description = 'food container filter' })
fb2:_set_result(W.foods[1], 0.6, {}, h)
local fp = setmetatable({}, FPRE)
fp:start_thinking(nil, h, { destination = W.foods[1] })
W.last_pf.exhausted()
fp:start_thinking(nil, h, { destination = W.foods[1] })
W.last_pf.exhausted()
-- hearthling 2 (famished): in combat while eat is ready
cz[2].acts = { ['stonehearth:combat'] = true }
local eat2 = setmetatable({ _entity = cz[2], _ready = false, _started = false }, Eat)
eat2:_mark_ready()
-- hearthling 1 (starving): storage path restarting while it works
local g = setmetatable({}, GES)
g:start_thinking(nil, cz[1], { entity = W.foods[1] })
local fpe = setmetatable({ _entity = cz[1], _destination = storage, _location = { x = 0, y = 0, z = 0 } }, FPE)
for i = 1, 4 do
   fpe:_start_pathfinder()
   cz[1].loc = { x = 3 * i, y = 0, z = 0 }
   fpe:_on_position_changed()
   fpe._location = { x = 3 * i, y = 0, z = 0 }
end
-- storage with everything leased, a serve race, an unfindable check
local fets = setmetatable({}, FETS)
W.foods_saved = W.foods
W.foods = { W.foods_saved[2] }
fets:start_thinking(nil, cz[4], { description = 'find path to food container', storage = storage, filter_fn = function() return true end })
W.foods = W.foods_saved
local gfa = setmetatable({}, GFA)
gfa:run(nil, cz[5], { container = W.foods[2] })
local fao = setmetatable({ _entity = cz[5] }, FAO)
fao:_set_failure(1); fao:_set_failure(2)
W.now = W.now + 10
W.intervals[60000]()
local line = has('hcprobe: hmin ')
expect(line, 'hmin line')
expect(line:find('OUTRANKED=1', 1, true) and line:find('PATH_LOOP=1', 1, true) and line:find('STORAGE_PATH_CHURN=1', 1, true), 'classes: ' .. line)
expect(line:find('rechose_ground=1', 1, true) and line:find('path_exhausted_repeat_ground=1', 1, true) and line:find('store_path_restart_eat=4', 1, true)
       and line:find('storage_all_leased=1', 1, true) and line:find('serve_empty=1', 1, true) and line:find('unfindable_both=1', 1, true), 'counters: ' .. line)
expect(has('hcprobe: hist h_find_ground n=2'), 'hist line')

-- H12: eat runs. A: cz[4] goes for food 1 from storage, the serve is aborted, the container is empty at the stop, then it
-- sleeps. B: its next run takes the same food and eats (walk, serve, walk with the serving, eat_item, calories).
-- C: cz[5] walks to food 2, which another hearthling holds the lease on at the stop, then eats again.
local ok_filter = { filter_fn = function() return true end }
local hA, hC = cz[4], cz[5]
local fpa, ei = setmetatable({}, FPA), setmetatable({}, EI)
local eA = setmetatable({ _entity = hA }, Eat)
eA:start(nil, hA)
local fbA = setmetatable({}, FB)
fbA:start_thinking(nil, hA, { description = 'find path to food container' })
fbA._result = W.foods[1]
fbA:start(nil, hA, ok_filter)
fpa:run(nil, hA)
local gA = setmetatable({}, GFA)
expect(not pcall(gA.run, gA, nil, hA, { container = W.foods[1], abort = true }), 'H12: the fake serve aborts')
W.foods[1].stacks = 0
hA.acts = { ['stonehearth:sleep'] = true }
eA:stop(nil, hA)
loops()
hA.acts = {}
W.foods[1].stacks = 6
W.now = W.now + 5
local eB = setmetatable({ _entity = hA }, Eat)
eB:start(nil, hA)
fbA:start(nil, hA, ok_filter)
fpa:run(nil, hA)
gA:run(nil, hA, { container = W.foods[1] })
hA.carrying = W.foods[3]
fpa:run(nil, hA)
ei:run(nil, hA)
setmetatable({ _entity = hA }, CC):consume_calories(W.foods[3])
eB:stop(nil, hA)
hA.carrying = nil
W.now = W.now + 2
local eC = setmetatable({ _entity = hC }, Eat)
eC:start(nil, hC)
local fbC = setmetatable({}, FB)
fbC:start_thinking(nil, hC, { description = 'food container filter' })
fbC._result = W.foods[2]
fbC:start(nil, hC, ok_filter)
fpa:run(nil, hC)
hC.acts = { ['stonehearth:eat'] = true }
eC:stop(nil, hC)
loops()
hC.acts = {}
W.now = W.now + 10
local from = #W.log
W.intervals[60000]()
local erl
for i = from + 1, #W.log do if W.log[i]:find('hcprobe: hmin ', 1, true) then erl = W.log[i] end end
expect(erl, 'H12: hmin line')
for _, k in ipairs({ 'er_failed=2', 'er_ate=1', 'er_stage_serve=1', 'er_stage_walk_food=1', 'er_food_empty=1',
                     'er_food_leased_other=1', 'er_next_need=1', 'er_next_need_sleep=1', 'er_next_eat_again=1',
                     'er_x_serve_empty_need=1', 'er_x_walk_food_leased_other_eat_again=1', 'er_then_same_food=1' }) do
   expect(erl:find(' ' .. k, 1, true), 'H12 counter ' .. k .. ': ' .. erl)
end
local function has_after(s) for i = from + 1, #W.log do if W.log[i]:find(s, 1, true) then return true end end return false end
expect(has_after('hcprobe: hist h_er_failed n=2') and has_after('hcprobe: hist h_er_ate n=1'), 'H12 hist lines')
print('H12 ok: ' .. (erl:match('(er_.*)') or ''):gsub(' [^e][^ ]*', ''))
-- E1: three effects started (two of one path), one cleaned up; one without an om::Effect (not counted)
local e1 = setmetatable({}, ET); e1:__init(nil, nil, '/test/effects/fire.json', 'fire')
local e2 = setmetatable({}, ET); e2:__init(nil, nil, '/test/effects/fire.json', 'fire')
local e3 = setmetatable({}, ET); e3:__init(nil, nil, '/test/effects/hammer.json', 'hammer')
e3:_cleanup(); e3:_cleanup()
W.no_effect = true; local e4 = setmetatable({}, ET); e4:__init(nil, nil, '/test/effects/none.json', 'none'); W.no_effect = nil
W.intervals[300000]()
local el = has('hcprobe: effects live 2 (started 3, cleaned up 1 since install; 1 paths with live ones) top: effects/fire.json live=2 started=2')
expect(el, 'E1: effect census line')
expect(has('food periodic'), 'periodic census')
for _, l in ipairs(W.log) do expect(not l:find('probe error', 1, true), 'no probe errors: ' .. l) end
if COMBAT_SRC then
   expect(has('combat: ') and not has('combat part not loaded'), 'combat part loaded')
   W.intervals[10000]()
   W.intervals[60000]()
   for _, l in ipairs(W.log) do expect(not l:find('probe error', 1, true) and not l:find('FAILED', 1, true), 'no combat errors: ' .. l) end
end
if os.getenv('HC_DUMP') then for _, l in ipairs(W.log) do print(l) end else print(line) end
print('PASS')
