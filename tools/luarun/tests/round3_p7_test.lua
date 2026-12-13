-- round3_p7_test.lua - offline test of the RC 3 round 3 package P7 bakes: base-game fixes baked into our patched copies of
-- stock files (patches\smod\stonehearth\...), each through patches\smod_new\stonehearth\stonehearth_expanded\baked.lua:
--   net_worth_wait_continue    game_master/controllers/encounters/wait_for_net_worth_encounter.lua continue() (no switch)
--   camp_contact_late_players  game_master/controllers/encounters/create_camp_encounter.lua _create_combat_listeners
--   campaign_teardown          game_master/controllers/campaign.lua destroy_campaign (no switch)
--   tiered_chest_highest       game_master/controllers/camp_pieces/camp_piece_tiered_chest.lua create_piece
--   traveler_attraction_events traveler/traveler_service.lua add_attraction / remove_attraction
--   bulletin_target_listener   bulletin_board/bulletin.lua _listen_for_target_entity_destruction (no switch)
--   presence_town_name         components/presence/presence_component.lua activate
--   fog_spawn_dry              data/weather/foggy/foggy.lua _find_spawn_point_and_spawn_monsters
--   season_planner_day         seasons/seasons_service.lua get_season_for_day
--   worldgen_fewer_yields      world_generation/world_generation_service.lua _yield (+ 3 calls in _generate_tile_internal)
--   reembark_missing_uri       game_creation/game_creation_service.lua generate_citizens_for_reembark_command (no switch;
--                              ACE replaces it in its games)
-- Per fix, in a model of the game's sandbox (strict globals, debug with getinfo / traceback / getlocal only, a loadstring
-- that drops the chunk name; the stock and the patched functions are loaded at their own line numbers in chunks named like
-- the game file):
--  A. the file: the same line count as stock, only the listed lines differ, every stock function head / end at its line;
--  B. stock vs patched on the same inputs in a fake world: equal except the intended change, and the change happens; the
--     slot check says "on (" with stock's lines; without the helper (require fails) the patched file acts as stock;
--  C. the switch: false / 0 / "0" / "off" gives stock's behaviour and an "off (" line; a fix without a switch reads no
--     setting;
--  D. the pins on bulletin.lua (get_id 37-39, _stop_duration_timer 142-148, _on_remove_bulletin_timer 150-155) keep their
--     lines and text; with ACE: ACE's bulletin functions over the patched class (the real ACE file) and ACE's net-worth
--     functions over the patched encounter (the real ACE file);
--  E. a function from a chunk named like mods/aoc/patches/<twin file> put in the slot before the first game loop is
--     replaced by ours (ace_replaces with ACE loaded: left, said);
--  F. each mutation must FAIL.
-- Usage: luarun.exe <lua dll> round3_p7_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
--        [<ACE stonehearth_ace dir>] [mutation]
--   mutation = continue_restarts | no_late_listener | no_copy | first_match | no_event | no_destroy | listener_in_callback
--              | no_water_check | plus_one | yield_per_phase | no_filter | wrong_twin
local MUTATIONS = { continue_restarts = true, no_late_listener = true, no_copy = true, first_match = true, no_event = true,
                    no_destroy = true, listener_in_callback = true, no_water_check = true, plus_one = true,
                    yield_per_phase = true, no_filter = true, wrong_twin = true }
local STOCK_DIR, PATCHED_DIR, BAKED_PATH = arg[1], arg[2], arg[3]
local ACE_DIR, MUTATION = arg[4], arg[5]
if ACE_DIR and MUTATIONS[ACE_DIR] then ACE_DIR, MUTATION = nil, ACE_DIR end
if ACE_DIR == '' then ACE_DIR = nil end
assert(STOCK_DIR and PATCHED_DIR and BAKED_PATH, 'usage: round3_p7_test.lua <stock stonehearth dir> <patched dir> <baked.lua> [<ace dir>] [mutation]')
assert(MUTATION == nil or MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))

local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local BAKED_SRC = read(BAKED_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- the files ------------------------------------------------------------------------------------------------------------------
local F = {}
local function file(key, rel, changed)
   local stock, patched = read(STOCK_DIR .. '/' .. rel), read(PATCHED_DIR .. '/stonehearth/' .. rel)
   F[key] = { rel = rel, changed = changed, stock_src = stock, patched_src = patched }
end
file('networth', 'services/server/game_master/controllers/encounters/wait_for_net_worth_encounter.lua', '4,56,63')
file('camp', 'services/server/game_master/controllers/encounters/create_camp_encounter.lua', '14,539,548')
file('campaign', 'services/server/game_master/controllers/campaign.lua', '132,139,155')
file('chest', 'services/server/game_master/controllers/camp_pieces/camp_piece_tiered_chest.lua', '4,22,26,27,28,31,56')
file('traveler', 'services/server/traveler/traveler_service.lua', '2,58,61,65,68')
file('bulletin', 'services/server/bulletin_board/bulletin.lua', '2,113,118')
file('presence', 'components/presence/presence_component.lua', '3,22,27,34,35,42')
file('foggy', 'data/weather/foggy/foggy.lua', '5,85,86,87,92')
file('seasons', 'services/server/seasons/seasons_service.lua', '60,66,76')
file('worldgen', 'services/server/world_generation/world_generation_service.lua', '348,352,359,484,485,486,488,490')
file('reembark', 'services/server/game_creation/game_creation_service.lua', '11,233,242,261,268,338')

-- F: mutations of the patched files (A still runs on the real files)
local M = {}
for k, f in pairs(F) do M[k] = f.patched_src end
if MUTATION == 'continue_restarts' then
   M.networth = mutate(M.networth, 'if stonehearth_expanded_baked_ok and self._sv.timer then', 'if false then')
elseif MUTATION == 'no_late_listener' then
   M.camp = mutate(M.camp, "radiant.events.listen(_radiant, 'radiant:player_kingdom_changed'", "radiant.events.listen(_radiant, 'radiant:nothing'")
elseif MUTATION == 'no_copy' then
   M.campaign = mutate(M.campaign, 'local child_nodes = {} for i, n in ipairs(arc._sv.child_nodes or {}) do child_nodes[i] = n end',
                       'local child_nodes = arc._sv.child_nodes or {}')
elseif MUTATION == 'first_match' then
   M.chest = mutate(M.chest, 'if not stonehearth_expanded_highest then break end', 'break')
elseif MUTATION == 'no_event' then
   M.traveler = mutate(M.traveler, "radiant.events.trigger(self, 'stonehearth:traveler:attraction_added'", "radiant.events.trigger(self, 'nothing'")
elseif MUTATION == 'no_destroy' then
   M.bulletin = mutate(M.bulletin, 'self:_destroy_death_listener() end local data', 'end local data')
elseif MUTATION == 'listener_in_callback' then
   M.presence = mutate(M.presence, 'if not stonehearth_expanded_at_activate then', 'if true then')
   M.presence = mutate(M.presence, 'if stonehearth_expanded_at_activate then self._town_name_listener', 'if false then self._town_name_listener')
elseif MUTATION == 'no_water_check' then
   M.foggy = mutate(M.foggy, "return e:get_component('stonehearth:water') ~= nil end)) ~= nil", "return e:get_component('stonehearth:water') ~= nil end)) ~= nil and false")
elseif MUTATION == 'plus_one' then
   M.seasons = mutate(M.seasons, "on('season_planner_day')) and 0 or 1)", "on('season_planner_day')) and 1 or 1)")
elseif MUTATION == 'yield_per_phase' then
   M.worldgen = mutate(M.worldgen, 'not (stonehearth_expanded_pure == true and', 'not (false and')
elseif MUTATION == 'no_filter' then
   M.reembark = mutate(M.reembark, 'if stonehearth_expanded_baked_ok then citizen_spec = stonehearth_expanded_clean', 'if false then citizen_spec = stonehearth_expanded_clean')
elseif MUTATION == 'wrong_twin' then
   M.campaign = mutate(M.campaign, "'v503_campaignteardown.lua'", "'v503_other.lua'")
end
for k, f in pairs(F) do f.S, f.P = lines_of(f.stock_src), lines_of(M[k]) end

-- A: the files ---------------------------------------------------------------------------------------------------------------
for key, f in pairs(F) do
   local S, P = lines_of(f.stock_src), lines_of(f.patched_src)
   expect(#S == #P, 'A ' .. key .. ': same line count (' .. #S .. ' / ' .. #P .. ')')
   local differ = {}
   for i = 1, math.max(#S, #P) do if S[i] ~= P[i] then differ[#differ + 1] = i end end
   expect(table.concat(differ, ',') == f.changed, 'A ' .. key .. ': only lines ' .. f.changed .. ' differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(S) do
      if l:match('^function ') or l:match('^local function ') or l:match('^end') then
         if P[i] ~= l and not (key == 'worldgen' and i == 485) then moved = moved + 1 end
      end
   end
   expect(moved == 0, 'A ' .. key .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
   local bad = 0
   for _, l in ipairs(P) do if l:find('[^\t\032-\126]') then bad = bad + 1 end end
   expect(bad == 0, 'A ' .. key .. ': ASCII only')
   local ids = 0
   for _, l in ipairs(P) do if l:find('[stonehearth_expanded]', 1, true) and (l:find('V%-%d') or l:lower():find('aoc', 1, true)) then ids = ids + 1 end end
   expect(ids == 0, 'A ' .. key .. ': no outside fix ids or the other mod prose in our lines (' .. ids .. ')')
end
expect(F.worldgen.S[485] == 'function WorldGenerationService:_yield()' and F.worldgen.P[485] == 'function WorldGenerationService:_yield(stonehearth_expanded_pure)',
       'A worldgen: _yield keeps its head line (one parameter added)')

-- the game's sandbox and the world ----------------------------------------------------------------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local function game_env(R)
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }
   env.loadstring = function(s) return loadstring(s) end
   env.radiant = R
   env._G = env
   return setmetatable(env, {
      __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
      __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
end
local NOLOG = setmetatable({}, { __index = function() return function() end end })
local function new_world(opts)
   opts = opts or {}
   local W = { log = {}, cfg = {}, loop = {}, reads = {}, triggers = {}, errors = {}, listeners = {} }
   local function listen(sender, ev, a, b)
      local l = { sender = sender, ev = ev, live = true }
      if b ~= nil then l.fn = function(...) return b(a, ...) end else l.fn = a end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.live = false end }
   end
   local function trigger(sender, ev, ...)
      W.triggers[#W.triggers + 1] = ev
      local copy = {}
      for _, l in ipairs(W.listeners) do if l.live and l.sender == sender and l.ev == ev then copy[#copy + 1] = l end end
      for _, l in ipairs(copy) do
         if l.live then local ok, err = pcall(l.fn, ...); if not ok then W.errors[#W.errors + 1] = tostring(err) end end
      end
   end
   function W.count(sender, ev)
      local n = 0
      for _, l in ipairs(W.listeners) do                            -- (baked.lua's own required_loaded listener not counted)
         if l.live and l.ev ~= 'radiant:required_loaded' and (sender == nil or l.sender == sender) and (ev == nil or l.ev == ev) then n = n + 1 end
      end
      return n
   end
   W.R = {
      log = { write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end,
              create_logger = function() return NOLOG end },
      util = { get_global_config = function(k, d) W.reads[k] = (W.reads[k] or 0) + 1; local v = W.cfg[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
      events = { listen = listen, trigger = trigger },
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
   }
   W.env = game_env(W.R)
   W.B = setfenv(assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua')), W.env)()
   W.require = function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' and not opts.no_helper then return W.B end
      error("module '" .. tostring(p) .. "' not found")
   end
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   function W.nlog(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   function W.global(k, v) rawset(W.env, k, v) end
   return W
end
local KEY = 'mods.stonehearth.stonehearth_expanded_'

-- a chunk with the kept line ranges of a file at their own line numbers; line 1 binds the names the code needs
local function load_part(W, f, which, keep, header, ...)
   local L = which == 'stock' and f.S or f.P
   local last = 0
   for _, r in ipairs(keep) do if r[2] > last then last = r[2] end end
   local out = {}
   for i = 1, last do out[i] = '' end
   for _, r in ipairs(keep) do assert(r[1] > 1); for i = r[1], r[2] do out[i] = L[i] end end
   out[1] = header
   local fn = assert(loadstring(table.concat(out, '\n'), '@stonehearth/' .. f.rel))
   setfenv(fn, W.env)
   return fn(...)
end
local function instance(cls, extra)
   local o = { _sv = {}, __saved_variables = { mark_changed = function() end } }
   for k, v in pairs(extra or {}) do o[k] = v end
   return setmetatable(o, { __index = cls })
end
local function lcg(seed)
   local s = seed
   return function(a, b) s = (s * 1103515245 + 12345) % 2147483648; return a + (s % (b - a + 1)) end
end
local function slot_line(W, name, first, last)
   return W.has('stonehearth_expanded: baked: ' .. name .. ': on (') ~= nil and W.has(':' .. first .. '-' .. last .. ': in its slot)') ~= nil
end
local function twin_fn(file) return assert(loadstring('return function(self, ...) return nil end', '@mods/aoc/patches/' .. file))() end
local function take_back(tag, make, cls, field, name, twin)
   local W = new_world()
   local C = make(W)
   local ours = C[field]
   C[field] = twin_fn(twin)
   W.game_loop()
   expect(C[field] == ours and W.has(name .. ': on (') and W.has('took it back from the other mod\'s twin ' .. twin),
          tag .. ': a function of the twin file in the slot is replaced by ours at the first game loop, said')
   local W2 = new_world()
   local C2 = make(W2)
   local other = assert(loadstring('return function() end', '@mods/othermod/wrap.lua'))()
   C2[field] = other
   W2.game_loop()
   expect(C2[field] == other and W2.has(name .. ': NOT in its slot') ~= nil, tag .. ': another mod\'s function: left, said')
end
local function equal_lists(a, b) if #a ~= #b then return false end for i = 1, #a do if a[i] ~= b[i] then return false end end return true end

-- 1. net_worth_wait_continue ---------------------------------------------------------------------------------------------
local function ace_mixin(W, cls, rel)
   if not ACE_DIR then return end
   local env = W.env
   rawset(env, 'class', function() return {} end)
   rawset(env, 'stonehearth', W.stonehearth)
   local ace = setfenv(assert(loadstring(read(ACE_DIR .. '/' .. rel), '@stonehearth_ace/' .. rel)), env)()
   for k, v in pairs(ace) do cls[k] = v end
end
local function networth_class(W, which, with_ace)
   W.timers = {}
   local function new_timer(kind, dur, fn) local t = { kind = kind, dur = dur, fn = fn, remaining = 7 }; t.destroy = function() t.dead = true end; W.timers[#W.timers + 1] = t; return t end
   W.stonehearth = {
      calendar = { set_persistent_timer = function(_, _, dur, fn) return new_timer('timer', dur, fn) end,
                   set_persistent_interval = function(_, _, iv, fn) return new_timer('interval', iv, fn) end,
                   get_remaining_time = function(_, t) return t.remaining end },
      score = { get_scores_for_player = function() return { get_score_data = function() return { total_scores = {
                   contains = function() return true end, get = function() return W.net_worth or 0 end } } end } end },
   }
   local cls = load_part(W, F.networth, which, which == 'stock' and { { 5, 121 } } or { { 4, 121 } },
      'local game_master_lib, rng, log, class, require, radiant, stonehearth = ...',
      {}, { get_int = function(_, a) return a end }, NOLOG, function() return {} end, W.require, W.R, W.stonehearth)
   if with_ace then ace_mixin(W, cls, 'monkey_patches/ace_wait_for_net_worth_encounter.lua') end
   return cls
end
local function live(W) local n = 0; for _, t in ipairs(W.timers) do if not t.dead then n = n + 1 end end return n end
local function fire_all(W) local l = {}; for _, t in ipairs(W.timers) do if not t.dead then l[#l + 1] = t end end
   for _, t in ipairs(l) do if not t.dead then if t.kind == 'timer' then t.dead = true end; t.fn() end end end
local function networth_run(W, cls)
   local out = {}
   W.net_worth, W.triggered = 0, 0
   local e = instance(cls)
   local ctx = { player_id = 'p1' }
   ctx.arc = { trigger_next_encounter = function() W.triggered = W.triggered + 1; e:stop() end }
   e:initialize()
   e:start(ctx, { threshold = 100, interval = '1h' })
   out[#out + 1] = 'start ' .. live(W)
   for _ = 1, 5 do                                                  -- loads: suspend (save) -> continue (load)
      e:suspend(); out[#out + 1] = 'suspend ' .. live(W) .. ' ' .. tostring(e._sv._remaining_time)
      e:continue(); out[#out + 1] = 'continue ' .. live(W) .. ' ' .. (e._sv.timer and e._sv.timer.kind or '-')
      fire_all(W); out[#out + 1] = 'fired ' .. live(W)
   end
   e:continue()                                                     -- a continue() without suspend()
   out[#out + 1] = 'unpaired ' .. live(W)
   W.net_worth = 500
   fire_all(W)                                                      -- two game hours
   fire_all(W)
   out[#out + 1] = 'triggered ' .. W.triggered
   return out
end
do
   local Ws, Wp = new_world(), new_world()
   local s, p = networth_run(Ws, networth_class(Ws, 'stock')), networth_run(Wp, networth_class(Wp, 'patched'))
   local paired_same = true
   for i = 1, 16 do if s[i] ~= p[i] then paired_same = false end end
   expect(paired_same, 'B networth: suspend -> continue keeps the rest of the timer and one live timer, as stock (' .. table.concat(p, '; ') .. ')')
   expect(s[17] == 'unpaired 2' and p[17] == 'unpaired 1', 'B networth: continue() without suspend(): stock leaves 2 live timers, ours keeps the one (' .. s[17] .. ' / ' .. p[17] .. ')')
   expect(s[18] == 'triggered 2' and p[18] == 'triggered 1', 'B networth: the net worth reached triggers once (' .. s[18] .. ' / ' .. p[18] .. ')')
   expect(Wp.has('baked: net_worth_wait_continue: continue() without suspend(): the running net-worth timer was kept (the first time)') ~= nil, 'B networth: ran line')
   Wp.game_loop()
   expect(Wp.has('baked: net_worth_wait_continue: on (no switch; continue, stonehearth/' .. F.networth.rel .. ':55-62: in its slot)') ~= nil, 'B networth: slot line with stock\'s lines 55-62')
   expect(Wp.reads[KEY .. 'net_worth_wait_continue'] == nil, 'C networth: no switch read')
   local Wn = new_world({ no_helper = true })
   expect(table.concat(networth_run(Wn, networth_class(Wn, 'patched')), ';') == table.concat(s, ';'), 'B networth: without the helper: stock')
   take_back('E networth', function(W) return networth_class(W, 'patched') end, nil, 'continue', 'net_worth_wait_continue', 'v1556_errguards2.lua')
end

-- 2. camp_contact_late_players ----------------------------------------------------------------------------------------------
local function camp_class(W, which)
   W.players, W.pops, W.npc, W.bulletins = {}, {}, {}, {}
   W.radiant_sender = {}
   W.stonehearth = {
      player = { get_non_npc_players = function() local t = {}; for k, v in pairs(W.players) do if not W.npc[k] then t[k] = v end end return t end,
                 is_player_npc = function(_, pid) return W.npc[pid] == true end },
      population = { get_population = function(_, pid) return W.pops[pid] end },
   }
   local gml = { create_zoom_bulletin = function(_, pid) W.bulletins[#W.bulletins + 1] = pid; return {} end }
   local CreateCamp = {}
   load_part(W, F.camp, which, which == 'stock' and { { 524, 566 } } or { { 14, 14 }, { 524, 566 } },
      'local CreateCamp, require, radiant, _radiant, stonehearth, game_master_lib, log = ...',
      CreateCamp, W.require, W.R, W.radiant_sender, W.stonehearth, gml, NOLOG)
   return CreateCamp
end
local function add_player(W, pid, npc)
   W.players[pid] = {}; W.pops[pid] = { id = pid }; W.npc[pid] = npc or nil
   if not npc then W.R.events.trigger(W.radiant_sender, 'radiant:player_kingdom_changed', { player_id = pid }) end   -- player_service.lua:73-74
end
local function camp_run(W, cls, script)
   local out = {}
   local citizen = { is_valid = function() return true end }
   local camp = instance(cls)
   camp._sv.citizens = { [5] = citizen }
   camp._sv.combat_bulletin_data = {}
   add_player(W, 'p1')
   camp:_create_combat_listeners({})
   for _, step in ipairs(script) do
      if step[1] == 'add' then add_player(W, step[2], step[3])
      elseif step[1] == 'fight' then W.R.events.trigger(W.pops[step[2]], 'stonehearth:population:engaged_in_combat', { entity_id = 5 })
      elseif step[1] == 'rearm' then camp:_create_combat_listeners({})
      elseif step[1] == 'stop' then if camp._combat_listeners then camp:_destroy_combat_listeners() end end
      local b = {}; for i, x in ipairs(W.bulletins) do b[i] = x end; table.sort(b)
      out[#out + 1] = step[1] .. (step[2] or '') .. ':' .. table.concat(b, ',') .. ':' .. W.count()
   end
   return out
end
do
   local scripts = {
      { { 'fight', 'p1' } },                                                   -- the first player: as stock
      { { 'add', 'p2' }, { 'fight', 'p2' } },                                  -- a player added later fights the camp
      { { 'add', 'p2' }, { 'add', 'p2' }, { 'fight', 'p1' }, { 'add', 'p3' }, { 'fight', 'p3' } },
      { { 'add', 'goblins', true }, { 'fight', 'goblins' } },                  -- an NPC player: no listener
      { { 'add', 'p2' }, { 'rearm' }, { 'stop' } },                           -- re-armed and stopped: no listener left
   }
   local res = {}
   for i, sc in ipairs(scripts) do
      local ws, wp = new_world(), new_world()
      local s, p = camp_run(ws, camp_class(ws, 'stock'), sc), camp_run(wp, camp_class(wp, 'patched'), sc)
      res[i] = { s = s, p = p, ws = ws, wp = wp }
   end
   expect(equal_lists(res[1].s, res[1].p), 'B camp: the first player fights: the same bulletins (' .. table.concat(res[1].p, ' ') .. ')')
   expect(res[2].s[2] == 'fightp2::1' and res[2].p[2] == 'fightp2:p1,p2:0', 'B camp: a player added later fights: stock no bulletin, ours one per player, listeners ended ('
          .. res[2].s[2] .. ' / ' .. res[2].p[2] .. ')')
   expect(res[3].p[3] == 'fightp1:p1,p2:0' and res[3].p[5] == 'fightp3:p1,p2:0', 'B camp: one listener per player; after the bulletins none is made (' .. table.concat(res[3].p, ' ') .. ')')
   expect(res[4].p[2] == 'fightgoblins::2' and #res[4].wp.errors == 0, 'B camp: an NPC player gets no listener (' .. res[4].p[2] .. ')')
   expect(res[5].p[3] == 'stop::0' and res[5].s[3] == 'stop::0', 'B camp: stopped: no listener left (' .. res[5].p[3] .. ')')
   expect(#res[2].wp.errors == 0 and res[2].wp.has('baked: camp_contact_late_players: a player added after the camp was armed is listened to as well (the first time)') ~= nil, 'B camp: ran line, no errors')
   res[2].wp.game_loop()
   expect(slot_line(res[2].wp, 'camp_contact_late_players', 531, 547), 'B camp: slot line with stock\'s lines 531-547')
   for _, v in ipairs({ false, 0, '0', 'off' }) do
      local wo = new_world(); wo.cfg[KEY .. 'camp_contact_late_players'] = v
      local o = camp_run(wo, camp_class(wo, 'patched'), scripts[2])
      wo.game_loop()
      expect(equal_lists(o, res[2].s) and wo.has('baked: camp_contact_late_players: off (') ~= nil, 'C camp: switch ' .. tostring(v) .. ': stock, off line')
   end
   local wn = new_world({ no_helper = true })
   expect(equal_lists(camp_run(wn, camp_class(wn, 'patched'), scripts[2]), res[2].s), 'B camp: without the helper: stock')
   take_back('E camp', function(W) return camp_class(W, 'patched') end, nil, '_create_combat_listeners', 'camp_contact_late_players', 'v1497_latecontact.lua')
end

-- 3. campaign_teardown --------------------------------------------------------------------------------------------------------
local function campaign_class(W, which)
   W.destroyed = {}
   local gml = { destroy_tree = function(name, root, ctx)                -- game_master_lib.lua:94-147: the node leaves its parent's list
      local node = ctx.node
      local list = ctx.parent_node._sv.child_nodes
      for i, n in ipairs(list) do if n == node then table.remove(list, i) break end end
      W.destroyed[#W.destroyed + 1] = name
   end }
   local Campaign = {}
   load_part(W, F.campaign, which, which == 'stock' and { { 133, 154 } } or { { 132, 155 } },
      'local Campaign, require, radiant, stonehearth, game_master_lib = ...', Campaign, W.require, W.R, {}, gml)
   return Campaign
end
local function campaign_run(W, cls, sizes)
   local c = instance(cls)
   c._sv._nodelists = {}
   local all = {}
   for a, k in ipairs(sizes) do
      local key = 'arc' .. a
      local arc = { _sv = { child_nodes = {}, ctx = {} } }
      for n = 1, k do
         local node = { _sv = { node_name = key .. '_n' .. n } }
         node._sv.ctx = { node = node, parent_node = arc }
         arc._sv.child_nodes[n] = node
         all[#all + 1] = key .. '_n' .. n
      end
      c._sv._nodelists[key] = true
      c._sv[key] = arc
   end
   local r = c:destroy_campaign()
   table.sort(W.destroyed); table.sort(all)
   local left = 0
   for a in ipairs(sizes) do if c._sv['arc' .. a] then left = left + 1 end end
   return table.concat(W.destroyed, ','), table.concat(all, ','), r, left
end
do
   for _, sizes in ipairs({ { 0 }, { 1 }, { 2 }, { 5, 1, 3 }, { 4, 4 } }) do
      local ws, wp = new_world(), new_world()
      local sd, all, sr, sl = campaign_run(ws, campaign_class(ws, 'stock'), sizes)
      local pd, _, pr, pl = campaign_run(wp, campaign_class(wp, 'patched'), sizes)
      local tag = 'B campaign {' .. table.concat(sizes, ',') .. '}'
      expect(pd == all and pr == sr and pl == 0 and sl == 0, tag .. ': every node destroyed (' .. pd .. ')')
      local many = false
      for _, k in ipairs(sizes) do if k > 1 then many = true end end
      expect((sd ~= all) == many, tag .. ': stock skipped nodes exactly when an arc held more than one (' .. sd .. ')')
      expect((wp.has('baked: campaign_teardown: an arc with several nodes was torn down whole') ~= nil) == many, tag .. ': ran line when it mattered')
      wp.game_loop()
      expect(wp.has('baked: campaign_teardown: on (no switch; destroy_campaign, stonehearth/' .. F.campaign.rel .. ':133-154: in its slot)') ~= nil, tag .. ': slot line 133-154')
      expect(wp.reads[KEY .. 'campaign_teardown'] == nil, tag .. ': no switch read')
   end
   take_back('E campaign', function(W) return campaign_class(W, 'patched') end, nil, 'destroy_campaign', 'campaign_teardown', 'v503_campaignteardown.lua')
end

-- 4. tiered_chest_highest -------------------------------------------------------------------------------------------------------
local P3mt = {}
P3mt.__index = P3mt
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3mt) end
P3mt.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
local function chest_class(W, which)
   W.stonehearth = { score = { get_scores_for_player = function() return { get_score_data = function() return { total_scores = {
      contains = function() return true end, get = function() return W.net_worth end } } end } end } }
   local gml = { create_entity = function(chest) W.created = chest; return { is_valid = function() return true end } end, register_entities = function() end }
   W.R.terrain = { find_closest_standable_point_to = function(p) return p, true end, place_entity = function() end }
   W.R.entities = { turn_to = function() end }
   local TieredChest = {}
   load_part(W, F.chest, which, which == 'stock' and { { 7, 55 } } or { { 4, 4 }, { 7, 56 } },
      'local TieredChest, require, radiant, stonehearth, game_master_lib, Point3, log = ...',
      TieredChest, W.require, W.R, W.stonehearth, gml, P3, NOLOG)
   return TieredChest
end
local function chest_pick(W, cls, chests, nw)
   W.net_worth, W.created = nw, nil
   local t = instance(cls)
   t:create_piece({ position = { x = 1, y = 2 } }, { npc_player_id = 'undead', player_id = 'p1', enemy_location = P3(0, 0, 0) }, { loot_chests = chests })
   return W.created and W.created.name
end
do
   local maps = {}
   maps[1] = { tier1_chest = { name = 'tier1_chest', net_worth_threshold = 0 }, tier2_chest = { name = 'tier2_chest', net_worth_threshold = 2000 },
               tier3_chest = { name = 'tier3_chest', net_worth_threshold = 8000 } }     -- zombie_chest.json:7-117
   local rnd = lcg(5)
   for m = 2, 40 do
      local t = {}
      for c = 1, rnd(2, 6) do local name = 'c' .. rnd(1, 99) .. '_' .. c; t[name] = { name = name, net_worth_threshold = ({ 0, 500, 2000, 2000, 8000, 12000 })[rnd(1, 6)] } end
      maps[m] = t
   end
   local differ, wrong_p, wrong_s = 0, 0, 0
   local ws, wp = new_world(), new_world()
   local cs, cp = chest_class(ws, 'stock'), chest_class(wp, 'patched')
   for _, chests in ipairs(maps) do
      for _, nw in ipairs({ 0, 499, 1500, 2000, 2500, 7999, 9000, 20000 }) do
         local first, best
         for name, c in pairs(chests) do
            if nw >= c.net_worth_threshold then
               first = first or name
               if not best or c.net_worth_threshold > chests[best].net_worth_threshold then best = name end
            end
         end
         local s, p = chest_pick(ws, cs, chests, nw), chest_pick(wp, cp, chests, nw)
         if s ~= first then wrong_s = wrong_s + 1 end
         if p ~= best then wrong_p = wrong_p + 1 end
         if s ~= p then differ = differ + 1 end
      end
   end
   expect(wrong_s == 0, 'B chest: the model of stock (the first match in pairs order) holds (' .. wrong_s .. ')')
   expect(wrong_p == 0, 'B chest: ours takes the highest threshold reached (' .. wrong_p .. ' wrong)')
   expect(differ > 0, 'B chest: some maps gave stock a lower tier (' .. differ .. ' cases)')
   expect(wp.has('baked: tiered_chest_highest: a higher tier than the first match in pairs order was chosen (the first time)') ~= nil, 'B chest: ran line')
   wp.game_loop()
   expect(slot_line(wp, 'tiered_chest_highest', 7, 55), 'B chest: slot line with stock\'s lines 7-55')
   for _, v in ipairs({ false, 0, '0', 'off' }) do
      local wo = new_world(); wo.cfg[KEY .. 'tiered_chest_highest'] = v
      local co = chest_class(wo, 'patched')
      local same = 0
      for _, chests in ipairs(maps) do for _, nw in ipairs({ 0, 2500, 9000 }) do if chest_pick(wo, co, chests, nw) == chest_pick(ws, cs, chests, nw) then same = same + 1 end end end
      wo.game_loop()
      expect(same == #maps * 3 and wo.has('baked: tiered_chest_highest: off (') ~= nil and not wo.has('a higher tier'), 'C chest: switch ' .. tostring(v) .. ': stock, off line')
   end
   local wn = new_world({ no_helper = true })
   local cn = chest_class(wn, 'patched')
   local same = 0
   for _, chests in ipairs(maps) do if chest_pick(wn, cn, chests, 9000) == chest_pick(ws, cs, chests, 9000) then same = same + 1 end end
   expect(same == #maps, 'B chest: without the helper: stock')
   take_back('E chest', function(W) return chest_class(W, 'patched') end, nil, 'create_piece', 'tiered_chest_highest', 'v548_lootier.lua')
end

-- 5. traveler_attraction_events -------------------------------------------------------------------------------------------------
local function traveler_class(W, which)
   W.towns = {}
   W.stonehearth = { town = { get_town = function(_, pid) return W.towns[pid] end } }
   local TravelerService = {}
   load_part(W, F.traveler, which, which == 'stock' and { { 55, 67 } } or { { 2, 2 }, { 55, 68 } },
      'local TravelerService, require, radiant, stonehearth, rng = ...', TravelerService, W.require, W.R, W.stonehearth, {})
   return TravelerService
end
local function new_town(W, pid)
   local town = { att = {} }                                                 -- town.lua:1758-1777
   function town:add_traveler_attraction(e) if self.att[e:get_id()] then return end self.att[e:get_id()] = e; W.notes[#W.notes + 1] = 'on_attraction_added' .. e:get_id() end
   function town:remove_traveler_attraction(e) self.att[e:get_id()] = nil end
   function town:has_traveler_attraction(e) return self.att[e:get_id()] ~= nil end
   W.towns[pid] = town
   return town
end
local function traveler_run(W, cls)
   W.notes = {}
   local svc = instance(cls)
   new_town(W, 'p1')
   local function ent(id, pid) return { get_id = function() return id end, get_player_id = function() return pid end } end
   local e1, e2, e3 = ent(1, 'p1'), ent(2, 'p1'), ent(3, 'nobody')
   -- a waiting traveler, as visit_attraction_action.lua:24-31 and :57-63 listen
   local visiting
   W.R.events.listen(svc, 'stonehearth:traveler:attraction_added', function(e) if not visiting and e.entity:get_player_id() == 'p1' then visiting = e.entity end end)
   W.R.events.listen(svc, 'stonehearth:traveler:attraction_removed', function(e) if e.entity == visiting then visiting = nil end end)
   local out = {}
   local function step(s) out[#out + 1] = s .. ':' .. (visiting and visiting:get_id() or '-') .. ':' .. table.concat(W.notes, ',') end
   svc:add_attraction(e1); step('add1')
   svc:add_attraction(e1); step('add1again')
   svc:add_attraction(e2); step('add2')
   svc:remove_attraction(e1); step('remove1')
   svc:remove_attraction(e1); step('remove1again')
   svc:add_attraction(e3); step('add3')
   svc:remove_attraction(e3); step('remove3')
   local ev = {}
   for _, t in ipairs(W.triggers) do ev[#ev + 1] = t end
   return out, table.concat(ev, ',')
end
do
   local ws, wp = new_world(), new_world()
   local so, se = traveler_run(ws, traveler_class(ws, 'stock'))
   local po, pe = traveler_run(wp, traveler_class(wp, 'patched'))
   expect(se == '', 'B traveler: stock fires no attraction event (' .. se .. ')')
   expect(pe == 'stonehearth:traveler:attraction_added,stonehearth:traveler:attraction_added,stonehearth:traveler:attraction_removed', 'B traveler: ours fires added per new attraction and removed per removed one, only on a real change (' .. pe .. ')')
   expect(po[1] == 'add1:1:on_attraction_added1' and so[1] == 'add1:-:on_attraction_added1', 'B traveler: a waiting traveler is sent to the new attraction (' .. po[1] .. ' / ' .. so[1] .. ')')
   expect(po[4]:match('^remove1:%-') and so[4]:match('^remove1:%-'), 'B traveler: the removed attraction stops being the target')
   local same_town = true
   for i = 1, #so do if so[i]:gsub('^[^:]*:[^:]*:', '') ~= po[i]:gsub('^[^:]*:[^:]*:', '') then same_town = false end end
   expect(same_town, 'B traveler: the town calls are stock\'s')
   expect(wp.has('baked: traveler_attraction_events: a new attraction was announced to the waiting travelers (the first time)') ~= nil
          and wp.nlog('baked: traveler_attraction_events: ') == 1, 'B traveler: one ran line (both events count under the one name)')
   wp.game_loop()
   expect(slot_line(wp, 'traveler_attraction_events', 55, 60) and slot_line(wp, 'traveler_attraction_events', 62, 67), 'B traveler: slot lines with stock\'s lines 55-60 and 62-67')
   for _, v in ipairs({ false, 0, '0', 'off' }) do
      local wo = new_world(); wo.cfg[KEY .. 'traveler_attraction_events'] = v
      local oo, oe = traveler_run(wo, traveler_class(wo, 'patched'))
      wo.game_loop()
      expect(oe == '' and equal_lists(oo, so) and wo.has('baked: traveler_attraction_events: off (') ~= nil, 'C traveler: switch ' .. tostring(v) .. ': stock, off line')
   end
   local wn = new_world({ no_helper = true })
   local no, ne = traveler_run(wn, traveler_class(wn, 'patched'))
   expect(ne == '' and equal_lists(no, so), 'B traveler: without the helper: stock')
   take_back('E traveler add', function(W) return traveler_class(W, 'patched') end, nil, 'add_attraction', 'traveler_attraction_events', 'v390_travelerevents.lua')
   take_back('E traveler remove', function(W) return traveler_class(W, 'patched') end, nil, 'remove_attraction', 'traveler_attraction_events', 'v390_travelerevents.lua')
end

-- 6. bulletin_target_listener ---------------------------------------------------------------------------------------------------
local function bulletin_class(W, which, with_ace)
   W.removed = {}
   W.stonehearth = { bulletin_board = { update = function() end, remove_bulletin = function(_, id) W.removed[#W.removed + 1] = id end,
                                        update_datastore_alerts = function() end },
                     calendar = { set_persistent_timer = function() return { destroy = function() end } end } }
   W.R.gamestate = { now = function() return 1 end }
   W.R.events.trigger_async = function() end
   local Bulletin = {}
   load_part(W, F.bulletin, which, which == 'stock' and { { 5, 156 } } or { { 2, 2 }, { 5, 156 } },
      'local Bulletin, require, radiant, stonehearth, log = ...', Bulletin, W.require, W.R, W.stonehearth, NOLOG)
   if with_ace and ACE_DIR then                                              -- ACE's bulletin over ours, as ACE mixes it in
      rawset(W.env, 'class', function() return {} end)
      rawset(W.env, 'stonehearth', W.stonehearth)
      rawset(W.env, 'require', function(p) assert(p == 'stonehearth.services.server.bulletin_board.bulletin', p); return Bulletin end)
      local ace = setfenv(assert(loadstring(read(ACE_DIR .. '/monkey_patches/ace_bulletin.lua'), '@stonehearth_ace/monkey_patches/ace_bulletin.lua')), W.env)()
      for k, v in pairs(ace) do Bulletin[k] = v end
   end
   return Bulletin
end
local function bulletin_run(W, cls)
   local out = {}
   local e1, e2 = { name = 'e1' }, { name = 'e2' }
   local function kill(e) W.R.events.trigger(e, 'radiant:entity:pre_destroy') end
   local function step(s) out[#out + 1] = s .. ':' .. table.concat(W.removed, ',') .. ':' .. W.count(nil, 'radiant:entity:pre_destroy') end
   local b = instance(cls); b:initialize(); b:create(1)
   b:set_data({ zoom_to_entity = e1 }); step('target1')
   b:set_data({ zoom_to_entity = e2 }); step('target2')
   kill(e1); step('kill1')
   kill(e2); step('kill2')
   local c = instance(cls); c:initialize(); c:create(2)
   c:set_data({ zoom_to_entity = e1 }); c:set_data({ title = 'no target' }); step('notarget')
   kill(e1); step('kill1b')
   local d = instance(cls); d:initialize(); d:create(3)
   d:set_data({ zoom_to_entity = e2 }); d:restore(); step('restore')
   d:destroy(); step('destroyed')
   if cls._on_remove_bulletin_timer then local t = instance(cls); t:initialize(); t:create(4); t:_on_remove_bulletin_timer(); step('timer') end
   return out
end
do
   local ws, wp = new_world(), new_world()
   local s, p = bulletin_run(ws, bulletin_class(ws, 'stock')), bulletin_run(wp, bulletin_class(wp, 'patched'))
   expect(s[3] == 'kill1:1:1' and p[3] == 'kill1::1', 'B bulletin: the earlier target\'s death no longer removes the bulletin (' .. s[3] .. ' / ' .. p[3] .. ')')
   expect(p[4] == 'kill2:1:0', 'B bulletin: the current target\'s death removes it (' .. p[4] .. ')')
   expect(s[6]:match('^kill1b:1,1,2:') and p[6] == 'kill1b:1:0', 'B bulletin: set_data without a target ends the old listener (' .. s[6] .. ' / ' .. p[6] .. ')')
   expect(p[7] == 'restore:1:1' and s[7]:match('^restore:') and p[8] == 'destroyed:1:0', 'B bulletin: restore keeps one listener, destroy ends it (' .. p[7] .. ', ' .. p[8] .. ')')
   expect(wp.has('baked: bulletin_target_listener: the listener on the earlier target was ended before listening again (the first time)') ~= nil, 'B bulletin: ran line')
   wp.game_loop()
   expect(wp.has('baked: bulletin_target_listener: on (no switch; _listen_for_target_entity_destruction, stonehearth/' .. F.bulletin.rel .. ':112-117: in its slot)') ~= nil, 'B bulletin: slot line 112-117')
   expect(wp.reads[KEY .. 'bulletin_target_listener'] == nil, 'C bulletin: no switch read')
   local wn = new_world({ no_helper = true })
   expect(equal_lists(bulletin_run(wn, bulletin_class(wn, 'patched')), s), 'B bulletin: without the helper: stock')
   -- D: the pinned functions keep their lines and text
   local S, P = F.bulletin.S, F.bulletin.P
   local same = true
   for _, r in ipairs({ { 37, 39 }, { 142, 148 }, { 150, 155 } }) do for i = r[1], r[2] do if S[i] ~= P[i] then same = false end end end
   expect(same and P[37] == 'function Bulletin:get_id()' and P[142] == 'function Bulletin:_stop_duration_timer()' and P[150] == 'function Bulletin:_on_remove_bulletin_timer()',
          'D bulletin: get_id 37-39, _stop_duration_timer 142-148, _on_remove_bulletin_timer 150-155 unchanged')
   local cls = bulletin_class(new_world(), 'patched')
   for name, r in pairs({ get_id = { 37, 39 }, _stop_duration_timer = { 142, 148 }, _on_remove_bulletin_timer = { 150, 155 } }) do
      local i = debug.getinfo(cls[name], 'S')
      expect(i.linedefined == r[1] and i.lastlinedefined == r[2], 'D bulletin: ' .. name .. ' at ' .. r[1] .. '-' .. r[2])
   end
   if ACE_DIR then
      local wa, wsa = new_world(), new_world()
      local pa, sa = bulletin_run(wa, bulletin_class(wa, 'patched', true)), bulletin_run(wsa, bulletin_class(wsa, 'stock', true))
      expect(pa[3] == 'kill1::1' and pa[4] == 'kill2:1:0' and pa[9] == 'timer:1,4:0' and sa[3] == 'kill1:1:1',
             'D bulletin ACE: ACE\'s functions over ours: the fix holds, ACE\'s timer removal runs (' .. table.concat(pa, ' ') .. ')')
   end
   take_back('E bulletin', function(W) return bulletin_class(W, 'patched') end, nil, '_listen_for_target_entity_destruction', 'bulletin_target_listener', 'v731_bulletintarget.lua')
end

-- 7. presence_town_name ---------------------------------------------------------------------------------------------------------
local function presence_class(W, which)
   W.pop_sender, W.town_sender = { pop = true }, { town = true }
   W.pops2 = {}
   W.stonehearth = {
      population = setmetatable({ get_all_populations = function() return W.pops2 end,
                                  get_population = function(_, pid) return W.pops2[pid] end }, { __index = W.pop_sender }),
      town = { get_town = function(_, pid) return { get_town_name = function() return 'Old' .. pid end, get_town_serial_number = function() return 1 end } end },
   }
   local _radiant = { sim = { get_steam_id = function() return '' end } }
   local PresenceComponent = {}
   load_part(W, F.presence, which, which == 'stock' and { { 6, 110 } } or { { 3, 3 }, { 6, 110 } },
      'local PresenceComponent, require, radiant, stonehearth, _radiant = ...', PresenceComponent, W.require, W.R, W.stonehearth, _radiant)
   return PresenceComponent
end
local function presence_run(W, cls)
   local out = {}
   W.pops2.p1 = { is_npc = function() return false end, is_camp_placed = function() return true end }
   local function rename(pid, name) W.R.events.trigger(W.stonehearth.town, 'stonehearth:town:name_changed', { player_id = pid, town_name = name, town_serial_number = 2 }) end
   local function camp(pid) W.R.events.trigger(W.stonehearth.population, 'stonehearth:population:camp_placed', { player_id = pid }) end
   local function step(s, p) out[#out + 1] = s .. ':' .. tostring(p:get_presence_data('p1', 'town_name')) .. ':' .. tostring(p:get_presence_data('p2', 'town_name'))
                                          .. ':' .. W.count(W.stonehearth.town, 'stonehearth:town:name_changed') end
   -- a new game: camps placed, then renamed
   local p = instance(cls); p:initialize(); p:activate(); step('activate', p)
   camp('p1'); step('camp1', p)
   rename('p1', 'Alpha'); step('rename1', p)
   camp('p2'); rename('p2', 'Beta'); step('camp2', p)
   p:destroy(); step('destroy', p)
   -- a loaded game: the component is made again, no camp is placed again
   local q = instance(cls); q:initialize(); q:activate(); step('load', q)
   rename('p1', 'Gamma'); step('rename_after_load', q)
   q:destroy(); step('destroy2', q)
   return out
end
do
   local ws, wp = new_world(), new_world()
   local s, p = presence_run(ws, presence_class(ws, 'stock')), presence_run(wp, presence_class(wp, 'patched'))
   expect(s[3] == 'rename1:Alpha:nil:1' and p[3] == 'rename1:Alpha:nil:1', 'B presence: a rename in a new game reaches the data, as stock (' .. s[3] .. ' / ' .. p[3] .. ')')
   expect(s[4] == 'camp2:Alpha:Beta:2' and p[4] == 'camp2:Alpha:Beta:1', 'B presence: a second camp: stock one more listener, ours one (' .. s[4] .. ' / ' .. p[4] .. ')')
   expect(s[5] == 'destroy:Alpha:Beta:1' and p[5] == 'destroy:Alpha:Beta:0', 'B presence: destroy: stock leaves one listener, ours none (' .. s[5] .. ' / ' .. p[5] .. ')')
   expect(s[7] == 'rename_after_load:OldP1:nil:1' or s[7] == 'rename_after_load:Oldp1:nil:1', 'B presence: stock: a rename after a load does not reach the data (' .. s[7] .. ')')
   expect(p[7] == 'rename_after_load:Gamma:nil:1' and p[8] == 'destroy2:Gamma:nil:0', 'B presence: ours: a rename after a load reaches the data, one listener, ended at destroy (' .. p[7] .. ', ' .. p[8] .. ')')
   expect(#wp.errors == 0 and wp.has('baked: presence_town_name: the town-name listener was made at activate (the first time)') ~= nil, 'B presence: ran line, no errors')
   wp.game_loop()
   expect(slot_line(wp, 'presence_town_name', 14, 41), 'B presence: slot line with stock\'s lines 14-41')
   local cls = presence_class(new_world(), 'patched')
   local ok_spans = true
   for _, l in ipairs({ 'activate', 'destroy', 'update_presence_for_player' }) do
      local i, j = debug.getinfo(cls[l], 'S'), debug.getinfo(presence_class(new_world(), 'stock')[l], 'S')
      if i.linedefined ~= j.linedefined or i.lastlinedefined ~= j.lastlinedefined then ok_spans = false end
   end
   expect(ok_spans, 'B presence: activate, destroy, update_presence_for_player at stock\'s lines')
   for _, v in ipairs({ false, 0, '0', 'off' }) do
      local wo = new_world(); wo.cfg[KEY .. 'presence_town_name'] = v
      local o = presence_run(wo, presence_class(wo, 'patched'))
      wo.game_loop()
      expect(equal_lists(o, s) and wo.has('baked: presence_town_name: off (') ~= nil, 'C presence: switch ' .. tostring(v) .. ': stock, off line')
   end
   local wn = new_world({ no_helper = true })
   expect(equal_lists(presence_run(wn, presence_class(wn, 'patched')), s), 'B presence: without the helper: stock')
   take_back('E presence', function(W) return presence_class(W, 'patched') end, nil, 'activate', 'presence_town_name', 'v1500_presencename.lua')
end

-- 8. fog_spawn_dry -------------------------------------------------------------------------------------------------------------
local LAKES = { { -200, -120, -200, -120 }, { 120, 200, -60, 40 }, { -60, 60, 130, 250 }, { -250, -150, 60, 180 }, { 150, 250, 150, 250 } }
local function wet(loc)                                   -- water in [x-10, x+10] x [y-2, y+2] x [z-10, z+10]; a lake's water is at y 9-10
   for _, l in ipairs(LAKES) do
      if loc.x + 10 >= l[1] and loc.x - 10 <= l[2] and loc.z + 10 >= l[3] and loc.z - 10 <= l[4] and loc.y - 2 <= 10 and loc.y + 2 >= 9 then return true end
   end
   return false
end
local function fog_class(W, which, lakes)
   local region = function(h) return { contains = function(_, p) return math.abs(p.x) <= h and math.abs(p.y) <= h end,
                                        get_bounds = function() return { min = { x = -h, y = -h }, max = { x = h, y = h } } end } end
   local territory = { inflated = function(_, p) return region(20 + p.x) end }
   W.stonehearth = { terrain = { get_total_territory = function() return { get_region = function() return territory end } end } }
   W.R.terrain = {
      get_point_on_terrain = function(p) return P3(p.x, 10, p.z) end,
      get_entities_in_cube = function(cube, filter)
         W.cube_queries = (W.cube_queries or 0) + 1
         local out = {}
         local function hit(x0, x1, y0, y1, z0, z1)
            return x0 < cube.max.x and x1 > cube.min.x and y0 < cube.max.y and y1 > cube.min.y and z0 < cube.max.z and z1 > cube.min.z
         end
         for i, l in ipairs(lakes and LAKES or {}) do
            local e = { get_component = function(_, n) if n == 'stonehearth:water' then return {} end return nil end }
            if hit(l[1], l[2] + 1, 9, 11, l[3], l[4] + 1) and filter(e) then out[i] = e end
         end
         local tree = { get_component = function() return nil end }               -- something else in the square: not water
         if filter(tree) then out[100] = tree end
         return out
      end,
   }
   local _radiant = { csg = { Cube3 = function(a, b) return { min = a, max = b } end, Point2 = function(x, y) return { x = x, y = y } end } }
   local FoggyWeather = {}
   load_part(W, F.foggy, which, which == 'stock' and { { 75, 91 } } or { { 5, 5 }, { 75, 92 } },
      'local FoggyWeather, require, radiant, _radiant, stonehearth, rng, Point2, Point3, game_master_lib, NUM_GROUPS, MAX_TRIES_PER_GROUP = ...',
      FoggyWeather, W.require, W.R, _radiant, W.stonehearth, W.rng, function(x, y) return { x = x, y = y } end, P3, {}, 15, 10)
   return FoggyWeather
end
local function fog_run(W, which, seed, lakes)
   local r = lcg(seed)
   W.rng = { get_int = function(_, a, b) return r(a, b) end }
   local cls = fog_class(W, which, lakes)
   local spawns = {}
   local f = instance(cls)
   f._spawn_monsters = function(_, loc) spawns[#spawns + 1] = loc; W.rng:get_int(1, 2) end   -- stock :94 draws the group
   f:_find_spawn_point_and_spawn_monsters()
   return spawns
end
local function key_of(list) local t = {}; for i, p in ipairs(list) do t[i] = p.x .. ',' .. p.y .. ',' .. p.z end return t end
do
   local wet_stock, prefix_ok, all_dry, full = 0, true, true, true
   for seed = 1, 30 do
      local ws, wp = new_world(), new_world()
      local s, p = fog_run(ws, 'stock', seed, true), fog_run(wp, 'patched', seed, true)
      local first_wet
      for i, loc in ipairs(s) do if wet(loc) then wet_stock = wet_stock + 1; first_wet = first_wet or i end end
      for _, loc in ipairs(p) do if wet(loc) then all_dry = false end end
      for i = 1, (first_wet or (#s + 1)) - 1 do if key_of(s)[i] ~= key_of(p)[i] then prefix_ok = false end end
      if #p ~= 15 then full = false end
      if seed == 1 then wp.game_loop(); expect(slot_line(wp, 'fog_spawn_dry', 75, 91), 'B fog: slot line with stock\'s lines 75-91') end
   end
   expect(wet_stock > 0, 'B fog: stock spawned groups at points with water around them (' .. wet_stock .. ')')
   expect(all_dry, 'B fog: ours never spawns at a point with water in the square')
   expect(prefix_ok, 'B fog: up to stock\'s first wet point, the same points (the same RNG draws)')
   expect(full, 'B fog: ours still spawns all 15 groups (more tries)')
   local same_dry = true
   for seed = 1, 10 do
      local ws, wp = new_world(), new_world()
      if not equal_lists(key_of(fog_run(ws, 'stock', seed, false)), key_of(fog_run(wp, 'patched', seed, false))) then same_dry = false end
   end
   expect(same_dry, 'B fog: no water anywhere: the same points as stock')
   for _, v in ipairs({ false, 0, '0', 'off' }) do
      local ws, wo = new_world(), new_world(); wo.cfg[KEY .. 'fog_spawn_dry'] = v
      local s, o = fog_run(ws, 'stock', 3, true), fog_run(wo, 'patched', 3, true)
      wo.game_loop()
      expect(equal_lists(key_of(s), key_of(o)) and not wo.cube_queries and wo.has('baked: fog_spawn_dry: off (') ~= nil, 'C fog: switch ' .. tostring(v) .. ': stock, no water query, off line')
   end
   local ws, wn = new_world(), new_world({ no_helper = true })
   expect(equal_lists(key_of(fog_run(ws, 'stock', 4, true)), key_of(fog_run(wn, 'patched', 4, true))), 'B fog: without the helper: stock')
   local wr = new_world(); fog_run(wr, 'patched', 2, true)
   expect(wr.has('baked: fog_spawn_dry: a fog spawn point with water around it was skipped (the first time)') ~= nil, 'B fog: ran line')
   take_back('E fog', function(W) W.rng = { get_int = function(_, a) return a end }; return fog_class(W, 'patched', true) end, nil, '_find_spawn_point_and_spawn_monsters', 'fog_spawn_dry', 'v327_fogspawn.lua')
end

-- 9. season_planner_day ----------------------------------------------------------------------------------------------------------
local DAYS_PER_YEAR = 7 * 12                                                   -- calendar_constants.json days_per_month * months_per_year
local function seasons_class(W, which)
   local SeasonsService = {}
   load_part(W, F.seasons, which, which == 'stock' and { { 61, 75 } } or { { 60, 76 } },
      'local SeasonsService, require, radiant, DAYS_PER_YEAR = ...', SeasonsService, W.require, W.R, DAYS_PER_YEAR)
   return SeasonsService
end
local BIOMES = { temperate = { 0, 21, 42, 63 }, desert = { 0, 14, 42, 70 }, arctic = { 0, 7, 28, 35 } }   -- data/biome/*.json start_day
local function live_season(starts, day)                                        -- seasons_service.lua:179-196: the zero-based day of the year
   local d = day % DAYS_PER_YEAR
   for i = #starts, 1, -1 do if d >= starts[i] then return i end end
end
local function seasons_run(W, cls, starts)
   local svc = instance(cls)
   svc._seasons = {}
   for i, s in ipairs(starts) do svc._seasons[i] = { idx = i, start_day = s } end
   local out = {}
   for day = 0, 3 * DAYS_PER_YEAR do out[#out + 1] = svc:get_season_for_day(1000 * DAYS_PER_YEAR + day).idx end
   return out
end
do
   for name, starts in pairs(BIOMES) do
      local ws, wp = new_world(), new_world()
      local s, p = seasons_run(ws, seasons_class(ws, 'stock'), starts), seasons_run(wp, seasons_class(wp, 'patched'), starts)
      local live_p, early_s = 0, 0
      for i, day in ipairs(s) do
         local want = live_season(starts, i - 1)
         if p[i] == want then live_p = live_p + 1 end
         if s[i] ~= want then early_s = early_s + 1 end
      end
      expect(live_p == #p, 'B seasons ' .. name .. ': ours gives the live season on every day (' .. live_p .. ' / ' .. #p .. ')')
      expect(early_s == 3 * (#starts - 1), 'B seasons ' .. name .. ': stock is one day early at every season start but the first (' .. early_s .. ' days)')
      wp.game_loop()
      expect(slot_line(wp, 'season_planner_day', 61, 75), 'B seasons ' .. name .. ': slot line with stock\'s lines 61-75')
   end
   local ws, wo = new_world(), new_world(); wo.cfg[KEY .. 'season_planner_day'] = '0'
   expect(equal_lists(seasons_run(ws, seasons_class(ws, 'stock'), BIOMES.temperate), seasons_run(wo, seasons_class(wo, 'patched'), BIOMES.temperate)), 'C seasons: switch "0": stock')
   wo.game_loop(); expect(wo.has('baked: season_planner_day: off (') ~= nil, 'C seasons: off line')
   local wn = new_world({ no_helper = true })
   expect(equal_lists(seasons_run(ws, seasons_class(ws, 'stock'), BIOMES.desert), seasons_run(wn, seasons_class(wn, 'patched'), BIOMES.desert)), 'B seasons: without the helper: stock')
   take_back('E seasons', function(W) return seasons_class(W, 'patched') end, nil, 'get_season_for_day', 'season_planner_day', 'v249_seasons.lua')
end

-- 10. worldgen_fewer_yields -------------------------------------------------------------------------------------------------------
local function worldgen_class(W, which)
   local WorldGenerationService = {}
   local Timer = { measure = function(fn) fn(); return 0 end }
   load_part(W, F.worldgen, which, which == 'stock' and { { 311, 377 }, { 485, 489 } } or { { 311, 377 }, { 484, 490 } },
      'local WorldGenerationService, require, radiant, stonehearth, log, Point3, Timer = ...', WorldGenerationService, W.require, W.R, {}, NOLOG, P3, Timer)
   return WorldGenerationService
end
local function worldgen_run(W, cls, async, tiles)
   W.trace = {}
   local function t(s) W.trace[#W.trace + 1] = s end
   local svc = instance(cls)
   svc._async = async
   local info = {}
   svc._blueprint = { get = function(_, i, j) local k = i .. ',' .. j; info[k] = info[k] or { micro_map = k }; return info[k] end }
   svc._biome_generation_data = { get_tile_size = function() return 256 end }
   svc.get_tile_origin = function(_, i, j) return i * 256, j * 256 end
   svc._get_tile_seed = function(_, i, j) return i * 100 + j end
   svc._rng = { set_seed = function(_, s) t('seed' .. s) end }
   svc._terrain_generator = { generate_tile = function(_, i, j, m) t('heights' .. i .. j); return { tile = m } end,
                              generate_underground_tile = function() return {} end }
   svc._render_heightmap_to_region = function() t('render'); return {} end
   svc._place_water_bodies = function() t('water'); return { translate = function() end } end
   svc._add_region_to_terrain = function() t('terrain') end
   svc._place_flora = function() t('flora') end
   svc._place_scenarios = function() t('scenarios') end
   local co = coroutine.create(function() for _, ij in ipairs(tiles) do svc:_generate_tile_internal(ij[1], ij[2]) end end)
   while true do
      local ok, err = coroutine.resume(co)
      assert(ok, err)
      if coroutine.status(co) == 'dead' then break end
      t('Y')
   end
   return W.trace
end
do
   local tiles = { { 1, 1 }, { 2, 1 }, { 1, 2 } }
   local ws, wp = new_world(), new_world()
   local s, p = worldgen_run(ws, worldgen_class(ws, 'stock'), true, tiles), worldgen_run(wp, worldgen_class(wp, 'patched'), true, tiles)
   local function no_y(list) local o = {}; for _, x in ipairs(list) do if x ~= 'Y' then o[#o + 1] = x end end return table.concat(o, ' ') end
   local function ys(list) local n = 0; for _, x in ipairs(list) do if x == 'Y' then n = n + 1 end end return n end
   expect(no_y(s) == no_y(p), 'B worldgen: the same phases in the same order with the same seeds')
   expect(ys(s) == 6 * #tiles and ys(p) == 3 * #tiles, 'B worldgen: yields ' .. ys(s) .. ' (stock) / ' .. ys(p) .. ' (ours), want ' .. 6 * #tiles .. ' / ' .. 3 * #tiles)
   local after_world = true                                         -- a yield right after every phase that changes the world, in both
   for _, list in ipairs({ s, p }) do
      for i, x in ipairs(list) do if (x == 'terrain' or x == 'flora' or x == 'scenarios') and list[i + 1] ~= 'Y' then after_world = false end end
   end
   expect(after_world, 'B worldgen: a yield after each world-changing phase (terrain, flora, scenarios), as stock')
   local ws2, wp2 = new_world(), new_world()
   local s2, p2 = worldgen_run(ws2, worldgen_class(ws2, 'stock'), false, tiles), worldgen_run(wp2, worldgen_class(wp2, 'patched'), false, tiles)
   expect(table.concat(s2, ' ') == table.concat(p2, ' ') and ys(p2) == 0, 'B worldgen: not async: no yields, as stock')
   expect(wp.has('baked: worldgen_fewer_yields: a world generation phase that only computes went on without a yield (the first time)') ~= nil, 'B worldgen: ran line')
   wp.game_loop()
   expect(slot_line(wp, 'worldgen_fewer_yields', 485, 489), 'B worldgen: slot line with stock\'s lines 485-489')
   local cls = worldgen_class(new_world(), 'patched')
   local gi = debug.getinfo(cls._generate_tile_internal, 'S')
   expect(gi.linedefined == 311 and gi.lastlinedefined == 377, 'B worldgen: _generate_tile_internal at 311-377')
   for _, v in ipairs({ false, 0, '0', 'off' }) do
      local wo = new_world(); wo.cfg[KEY .. 'worldgen_fewer_yields'] = v
      local o = worldgen_run(wo, worldgen_class(wo, 'patched'), true, tiles)
      wo.game_loop()
      expect(table.concat(o, ' ') == table.concat(s, ' ') and wo.has('baked: worldgen_fewer_yields: off (') ~= nil, 'C worldgen: switch ' .. tostring(v) .. ': stock, off line')
   end
   local wn = new_world({ no_helper = true })
   expect(table.concat(worldgen_run(wn, worldgen_class(wn, 'patched'), true, tiles), ' ') == table.concat(s, ' '), 'B worldgen: without the helper: stock')
   -- another mod's _yield in the slot gets the extra argument and ignores it: stock's yields
   local wm = new_world()
   local cm = worldgen_class(wm, 'patched')
   cm._yield = assert(loadstring('return function(self) if self._async then coroutine.yield() end end', '@mods/othermod/wg.lua'))()
   setfenv(cm._yield, wm.env)
   expect(table.concat(worldgen_run(wm, cm, true, tiles), ' ') == table.concat(s, ' '), 'B worldgen: another _yield in the slot: stock\'s yields')
   take_back('E worldgen', function(W) return worldgen_class(W, 'patched') end, nil, '_yield', 'worldgen_fewer_yields', 'v1234_genyield.lua')
end

-- 11. reembark_missing_uri ----------------------------------------------------------------------------------------------------------
local DEFINED = {}
for _, u in ipairs({ 'stonehearth:traits:brave', 'stonehearth:traits:clumsy', 'stonehearth:traits:glutton', 'stonehearth:jobs:footman',
                     'stonehearth:jobs:carpenter', 'stonehearth:jobs:archer', 'stonehearth:jobs:worker', 'stonehearth:weapons:sword',
                     'stonehearth:armor:leather', 'stonehearth:male_1', 'stonehearth:female_1' }) do DEFINED[u] = true end
local MISSING = { 'gone_mod:traits:lucky', 'gone_mod:traits:shy', 'gone_mod:jobs:bard', 'gone_mod:weapons:lute', 'gone_mod:armor:hat' }
local function reembark_class(W, which)
   W.calls = {}
   local function rec(...) local t = {}; for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end W.calls[#W.calls + 1] = table.concat(t, ' ') end
   local function component(name)
      return setmetatable({}, { __index = function(_, m) return function(_, a, b)
         if m == 'add_trait' and not DEFINED[a] then error("attempt to index field '_json' (a nil value)") end
         if m == 'promote_to' and not DEFINED[a] then error('no job description for ' .. tostring(a)) end
         if type(a) == 'table' then a = 'table' end
         if type(b) == 'table' then b = 'table' end
         rec(name .. ':' .. m, a, b)
      end end })
   end
   local function new_entity(uri)
      local e = { uri = uri, comps = {} }
      function e:add_component(n) self.comps[n] = self.comps[n] or component(n); return self.comps[n] end
      function e:get_component(n) return self:add_component(n) end
      function e:set_debug_text(t) rec('debug_text', t) end
      return e
   end
   W.generated = { {}, {} }
   W.stonehearth = {
      population = { get_population = function() return {
         create_new_citizen_from_role_data = function(_, role, role_data, gender) rec('create_citizen', gender, role_data[gender].uri[1]); return new_entity(role_data[gender].uri[1]) end,
         get_generated_citizens = function() return W.generated end } end },
      player = { get_default_base_job = function() return 'stonehearth:jobs:worker' end },
   }
   W.R.entities = {
      set_custom_name = function(_, n) rec('name', n) end,
      create_entity = function(uri) if not DEFINED[uri] then error("'gone_mod' has no alias named '" .. tostring(uri) .. "'") end rec('create_entity', uri); return new_entity(uri) end,
      destroy_entity = function() rec('destroy_entity') end,
   }
   W.R.resources = {
      convert_to_canonical_path = function(uri) W.lookups = (W.lookups or 0) + 1; if DEFINED[uri] then return '/x/' .. uri end return nil end,
      load_json = function(uri) if DEFINED[uri] then return {} end return nil end,
   }
   local validator = { expect_argument_types = function() end }
   local GameCreationService = {}
   load_part(W, F.reembark, which, which == 'stock' and { { 263, 337 } } or { { 11, 11 }, { 233, 233 }, { 242, 242 }, { 261, 338 } },
      'local GameCreationService, require, radiant, stonehearth, validator, NUM_STARTING_CITIZENS, log = ...',
      GameCreationService, W.require, W.R, W.stonehearth, validator, 7, NOLOG)
   return GameCreationService
end
local function reembark_run(W, cls, specs)
   local svc = instance(cls)
   svc._get_final_citizens = function() return 'final' end
   local resolved
   local ok, err = pcall(svc.generate_citizens_for_reembark_command, svc, { player_id = 'p1' }, { resolve = function(_, r) resolved = r end }, { citizens = specs })
   return ok, table.concat(W.calls, '\n'), resolved, err
end
local function random_spec(rnd, n, mix)
   local function pick(list) return list[rnd(1, #list)] end
   local function uri(kind) if mix and rnd(1, 4) == 1 then return pick(MISSING) end return pick(kind) end
   local spec = { name = 'citizen' .. n, model_variant = ({ 'male', 'female' })[rnd(1, 2)], attributes = { body = 1, spirit = 2, mind = 3 },
                  customization = { hair = 'h' .. n }, item_preferences = {}, item_preference_discovered_flags = {} }
   spec.uri = spec.model_variant == 'male' and 'stonehearth:male_1' or 'stonehearth:female_1'
   spec.traits = {}
   for i = 1, rnd(0, 3) do spec.traits[i] = uri({ 'stonehearth:traits:brave', 'stonehearth:traits:clumsy', 'stonehearth:traits:glutton' }) end
   spec.job_levels = {}
   for _ = 1, rnd(0, 2) do spec.job_levels[uri({ 'stonehearth:jobs:footman', 'stonehearth:jobs:carpenter', 'stonehearth:jobs:archer' })] = rnd(1, 3) end
   spec.current_job = uri({ 'stonehearth:jobs:footman', 'stonehearth:jobs:carpenter', 'stonehearth:jobs:worker' })
   spec.equipment = {}
   for i = 1, rnd(0, 2) do spec.equipment[i] = uri({ 'stonehearth:weapons:sword', 'stonehearth:armor:leather' }) end
   return spec
end
local function by_hand(spec)                                                 -- the spec without the undefined uris
   local out = {}
   for k, v in pairs(spec) do out[k] = v end
   local t = {}; for _, u in ipairs(spec.traits) do if DEFINED[u] then t[#t + 1] = u end end; out.traits = t
   local j = {}; for u, l in pairs(spec.job_levels) do if DEFINED[u] then j[u] = l end end
   local dropped = false; for u in pairs(spec.job_levels) do if not DEFINED[u] then dropped = true end end
   if dropped then out.job_levels = j end
   if not DEFINED[spec.current_job] then out.current_job = 'stonehearth:jobs:worker' end
   local e = {}; for _, u in ipairs(spec.equipment) do if DEFINED[u] then e[#e + 1] = u end end; out.equipment = e
   return out
end
local function copy_spec(spec) local o = {}; for k, v in pairs(spec) do if type(v) == 'table' then local c = {}; for a, b in pairs(v) do c[a] = b end; o[k] = c else o[k] = v end end return o end
local function same_spec(a, b)
   for k, v in pairs(a) do
      if type(v) == 'table' then for x, y in pairs(v) do if b[k][x] ~= y then return false end end for x in pairs(b[k]) do if v[x] == nil then return false end end
      elseif b[k] ~= v then return false end
   end
   return true
end
do
   local rnd = lcg(17)
   -- only defined uris: the same calls as stock, the very same spec tables
   local same, n = 0, 120
   for i = 1, n do
      local specs = { random_spec(rnd, i, false), random_spec(rnd, i + 1000, false) }
      local ws, wp = new_world(), new_world()
      local so, sc, sr = reembark_run(ws, reembark_class(ws, 'stock'), specs)
      local po, pc, pr = reembark_run(wp, reembark_class(wp, 'patched'), specs)
      if so and po and sc == pc and sr.num_reembarked == pr.num_reembarked and not wp.has('re-embark') then same = same + 1 end
   end
   expect(same == n, 'B reembark: only defined uris: the same calls and answer as stock (' .. same .. ' / ' .. n .. ')')
   -- undefined uris: stock raises, ours answers, the same calls as stock on the hand-cleaned specs
   local raised, answered, match, untouched, lines_ok = 0, 0, 0, 0, 0
   n = 0
   for i = 1, 200 do
      local specs = { random_spec(rnd, i, true), random_spec(rnd, i + 1000, true) }
      local missing = {}
      for _, sp in ipairs(specs) do
         for _, u in ipairs(sp.traits) do if not DEFINED[u] then missing[u] = true end end
         for u in pairs(sp.job_levels) do if not DEFINED[u] then missing[u] = true end end
         if not DEFINED[sp.current_job] then missing[sp.current_job] = true end
         for _, u in ipairs(sp.equipment) do if not DEFINED[u] then missing[u] = true end end
      end
      if next(missing) then
         n = n + 1
         local before = { copy_spec(specs[1]), copy_spec(specs[2]) }
         local ws, wp, wh = new_world(), new_world(), new_world()
         local so = reembark_run(ws, reembark_class(ws, 'stock'), specs)
         local po, pc, pr = reembark_run(wp, reembark_class(wp, 'patched'), specs)
         local ho, hc = reembark_run(wh, reembark_class(wh, 'stock'), { by_hand(specs[1]), by_hand(specs[2]) })
         if not so then raised = raised + 1 end
         if po and pr and pr.num_reembarked == 2 then answered = answered + 1 end
         if ho and pc == hc then match = match + 1 end
         if same_spec(before[1], specs[1]) and same_spec(before[2], specs[2]) then untouched = untouched + 1 end
         local want, got = 0, 0
         for u in pairs(missing) do want = want + 1; if wp.nlog('re-embark: ') > 0 and wp.has(' ' .. u .. ' of citizen ') then got = got + 1 end end
         local lines = wp.nlog('stonehearth_expanded: re-embark: ')
         if got == want and lines == want then lines_ok = lines_ok + 1 end
      end
   end
   expect(n > 50, 'B reembark: specs with undefined uris were run (' .. n .. ')')
   expect(raised == n, 'B reembark: stock raised on each (' .. raised .. ' / ' .. n .. ')')
   expect(answered == n, 'B reembark: ours answered each (' .. answered .. ' / ' .. n .. ')')
   expect(match == n, 'B reembark: ours made stock\'s calls on the specs without the undefined uris (' .. match .. ' / ' .. n .. ')')
   expect(untouched == n, 'B reembark: the caller\'s specs are unchanged (' .. untouched .. ' / ' .. n .. ')')
   expect(lines_ok == n, 'B reembark: one log line per undefined uri, not per citizen (' .. lines_ok .. ' / ' .. n .. ')')
   local wp = new_world()
   reembark_run(wp, reembark_class(wp, 'patched'), { { name = 'a', model_variant = 'male', uri = 'stonehearth:male_1', attributes = {}, traits = { 'gone_mod:traits:shy' },
      job_levels = {}, current_job = 'gone_mod:jobs:bard', customization = {}, equipment = {} } })
   expect(wp.has('baked: reembark_missing_uri: a re-embarked citizen was made without the uris no installed mod defines (the first time)') ~= nil
          and table.concat(wp.calls, ' | '):find('stonehearth:job:promote_to stonehearth:jobs:worker table', 1, true) ~= nil
          and table.concat(wp.calls, ' | '):find('gone_mod', 1, true) == nil,
          'B reembark: ran line; a missing current job becomes the base job')
   wp.game_loop()
   expect(wp.has('baked: reembark_missing_uri: on (no switch; generate_citizens_for_reembark_command, stonehearth/' .. F.reembark.rel .. ':263-337: in its slot)') ~= nil
          and wp.reads[KEY .. 'reembark_missing_uri'] == nil, 'B reembark: slot line 263-337, no switch read')
   local ws, wn = new_world(), new_world({ no_helper = true })
   local spec = random_spec(lcg(3), 1, false)
   local _, sc = reembark_run(ws, reembark_class(ws, 'stock'), { spec })
   local _, nc = reembark_run(wn, reembark_class(wn, 'patched'), { spec })
   expect(sc == nc, 'B reembark: without the helper: stock')
   take_back('E reembark', function(W) return reembark_class(W, 'patched') end, nil, 'generate_citizens_for_reembark_command', 'reembark_missing_uri', 'v1145_dashguards2.lua')
   -- ACE replaces this function in its games: with ACE loaded, a twin or ACE's own function in the slot is left
   local wa = new_world()
   wa.global('stonehearth_ace', {})
   local ca = reembark_class(wa, 'patched')
   local twin = twin_fn('v1145_dashguards2.lua')
   ca.generate_citizens_for_reembark_command = twin
   wa.game_loop()
   expect(ca.generate_citizens_for_reembark_command == twin and wa.has('reembark_missing_uri: NOT in its slot') ~= nil and wa.has('in a game with ACE') ~= nil,
          'E reembark: with ACE loaded: the twin is left, said')
   local wa2 = new_world()
   wa2.global('stonehearth_ace', {})
   local ca2 = reembark_class(wa2, 'patched')
   local acefn = assert(loadstring('return function() end', '@stonehearth_ace/monkey_patches/ace_game_creation_service.lua'))()
   ca2.generate_citizens_for_reembark_command = acefn
   wa2.game_loop()
   expect(ca2.generate_citizens_for_reembark_command == acefn and wa2.has('is held by stonehearth_ace/monkey_patches/ace_game_creation_service.lua') ~= nil,
          'E reembark: with ACE loaded: ACE\'s function is left, said')
end

-- D (ACE): ACE's net-worth functions over the patched encounter -----------------------------------------------------------------------
if ACE_DIR then
   local Ws, Wp = new_world(), new_world()
   local s, p = networth_run(Ws, networth_class(Ws, 'stock', true)), networth_run(Wp, networth_class(Wp, 'patched', true))
   local paired_same = true
   for i = 1, 16 do if s[i] ~= p[i] then paired_same = false end end
   expect(paired_same, 'D networth ACE: ACE\'s functions over ours: suspend -> continue as ACE over stock (' .. table.concat(p, '; ') .. ')')
   expect(s[17] == 'unpaired 2' and p[17] == 'unpaired 1' and s[18] == 'triggered 2' and p[18] == 'triggered 1',
          'D networth ACE: continue() without suspend(): ACE over stock 2 timers / 2 triggers, over ours 1 / 1 (' .. s[17] .. ', ' .. s[18] .. ' / ' .. p[17] .. ', ' .. p[18] .. ')')
else
   print('(no ACE dir: the ACE checks are skipped)')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
