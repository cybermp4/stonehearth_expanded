-- reveal_skip_test.lua - offline test of reveal_skip (RC 3 round 3, package P2; exact cost, switch
-- mods.stonehearth.stonehearth_expanded_reveal_skip): the patched stock StaticScenarioService
-- (patches\smod\stonehearth\services\server\static_scenario\static_scenario_service.lua :9, :119, :121, :126, :128, :136,
-- :143, :154, :165, :167, :244) with the real baked.lua and the real stock biome.lua.
--  A. the file: stock's line count, only those lines differ, reveal_region at 83-127 and _reveal_around_entities at
--     144-166 as in stock;
--  B. stock and patched, each in its own world, fed the same random script (citizens of two players walk, jump, leave
--     and come back, join and leave; world-generation reveals with and without a filter; the revealed cells cleared
--     now and then; a new session now and then: the saved region loaded as a new object and another optimization
--     threshold from the settings), with Rect2(point) as a unit and as an empty rect, three seeds each: after every 1 s poll the same
--     scenarios activated in the same order, the same revealed region (cell for cell, rect for rect), the same optimize
--     calls and rect count; a poll that changed anything marked the service; rounds were skipped;
--  C. the switch off / the helper missing: stock's marks exactly; an optimization threshold of 1 or below, another
--     mod's reveal_region or a changed biome: the fix stands down (stock's marks exactly); a failing check stands it
--     down for the session, logged once;
--  D. no pins on this file; the hook's ln_probe timer (a C function) around _reveal_around_entities: still skips;
--  E. the slot check: the twin file listed in own() over either function is replaced by ours at the first game loop;
--     a file not listed is left; switch off: the twin is left;
--  F. mutations (each must FAIL): always | offbyone | noshrink | nothreshold | nomark | nooptflag | noafter
-- Usage: luarun.exe <lua dll> reveal_skip_test.lua <stock static_scenario_service.lua> <patched static_scenario_service.lua>
--        <stock biome.lua> <baked.lua> [mutation]
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'baked_p2_lib.lua')
local STOCK_PATH, PATCHED_PATH, BIOME_PATH, BAKED_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local STOCK_SRC, PATCHED_SRC, BIOME_SRC, BAKED_SRC = L.read(STOCK_PATH), L.read(PATCHED_PATH), L.read(BIOME_PATH), L.read(BAKED_PATH)
local P0 = PATCHED_SRC
if MUTATION == 'always' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'if all then return true end return keys end', 'return true end')
elseif MUTATION == 'offbyone' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'ceil(bx1 / fs), ceil(by1 / fs)', 'floor(bx1 / fs), ceil(by1 / fs)')
elseif MUTATION == 'noshrink' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, ' or area < R.area or R.count > 4096 then', ' or R.count > 4096 then')
elseif MUTATION == 'nothreshold' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, "if type(threshold) ~= 'number' or not (threshold > 1) then return nil end ", '')
elseif MUTATION == 'nomark' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'if unrevealed_region:empty() and not stonehearth_expanded_optimized and', 'if not stonehearth_expanded_optimized and')
elseif MUTATION == 'nooptflag' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'if unrevealed_region:empty() and not stonehearth_expanded_optimized and', 'if unrevealed_region:empty() and')
elseif MUTATION == 'noafter' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, "if type(stonehearth_expanded_keys) == 'table' then stonehearth_expanded_reveal.after(self, stonehearth_expanded_keys) end", '')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
L.sandbox()
local expect = L.expect
local FILE = 'stonehearth/services/server/static_scenario/static_scenario_service.lua'

-- A --------------------------------------------------------------------------------------------------------------------------
L.shape('reveal_skip', STOCK_SRC, P0, '9,119,121,126,128,136,143,154,165,167,244', { { 83, 127 }, { 144, 166 } })

-- the worlds -----------------------------------------------------------------------------------------------------------------
local TERRAIN = { -256, -192, 256, 224 }                       -- the terrain's xz bounds
-- one scene drives both worlds: citizens (shared ids) with their location in plain numbers
local function new_scene() return { players = { 'player_1', 'player_2' }, citizens = { player_1 = {}, player_2 = {} }, loc = {}, next_id = 1 } end

local function make(src, scene, opts)
   opts = opts or {}
   local C = L.csg(opts.point_rect or 'unit')
   local W
   local logger = setmetatable({}, { __index = function(t, k)
      return function(_, fmt, ...) if k == 'error' then W.errors[#W.errors + 1] = string.format(fmt, ...) end end end })
   W = L.world(BAKED_SRC, {
      log = { create_logger = function() return logger end },
      util = { get_config = function(k, d) if k == 'region_optimization_threshold' and opts.threshold then return opts.threshold end return d end },
      terrain = { get_terrain_component = function() return {
         is_empty = function() return false end,
         get_bounds = function() return { project_onto_xz_plane = function()
            return C.Rect2(C.Point2(TERRAIN[1], TERRAIN[2]), C.Point2(TERRAIN[3], TERRAIN[4])) end } end } end },
      entities = { get_world_grid_location = function(e) local l = scene.loc[e.id]; return l and C.Point3(l[1], l[2], l[3]) end },
      set_realtime_interval = function(_, _, fn) W.poll = fn; return {} end,
      events = { listen_once = function() end },
      mods = { load_script = function(path) return setmetatable({ initialize = function(_, props) W.activated[#W.activated + 1] = props.name end },
                                                                { __call = function() end }) end },
   })
   W.C, W.errors, W.activated, W.marks = C, {}, {}, 0
   if opts.cfg then for k, v in pairs(opts.cfg) do W.cfg[k] = v end end
   W.no_helper = opts.no_helper
   local csg = { Point2 = C.Point2, Point3 = C.Point3, Rect2 = C.Rect2, Region2 = C.Region2 }
   local Biome = L.load(W, BIOME_SRC, 'stonehearth/services/server/world_generation/biome.lua', { class = L.class, _radiant = { csg = csg } },
                        { constants = {}, ['lib.math.non_uniform_quantizer'] = {} })
   local population = { get_population = function(_, pid)
      local list = scene.citizens[pid]
      if not list then return nil end
      return { get_citizens = function() return { each = function()
         local i = 0
         return function() i = i + 1; local e = list[i]; if e then return e.id, e end end
      end } end }
   end }
   local stonehearth = { terrain = { get_sight_radius = function() return 24 end },
                         player = { get_non_npc_players = function() local t = {}; for _, p in ipairs(scene.players) do t[p] = {} end return t end },
                         population = population }
   local SMS = setmetatable({}, { __call = function() return { _set_scenario_properties = function() end } end })
   local SSS = L.load(W, src, FILE, { class = L.class, stonehearth = stonehearth,
                                      _radiant = { csg = csg, math = { RandomNumberGenerator = function() return {} end } } },
                      { ['services.server.world_generation.biome'] = Biome,
                        ['services.server.static_scenario.scenario_modder_services'] = SMS,
                        ['services.server.world_generation.timer'] = { measure = function(fn) fn(); return 0 end } })
   if opts.before then opts.before(SSS, Biome, W) end
   local sv = {}
   local svc = L.new(SSS, { __saved_variables = { get_data = function() return sv end, mark_changed = function() W.marks = W.marks + 1 end } })
   svc:initialize()
   svc:create_new_game(7)
   local biome = L.new(Biome, { _feature_block_size = opts.fs or 16 })
   if opts.biome then opts.biome(biome) end
   svc:set_biome(biome)
   W.svc, W.sv, W.SSS = svc, sv, SSS
   return W
end

local function add_scenarios(W, rnd_list)
   for _, s in ipairs(rnd_list) do
      W.svc:add_scenario({ name = s.name, script = 'x' }, {}, s.x, s.y, s.w, s.l, false)
   end
end

local function dormant_keys(W)
   local t = {}
   for k, list in pairs(W.sv._dormant_scenarios) do local ids = {}; for id in pairs(list) do ids[#ids + 1] = id end; table.sort(ids); t[#t + 1] = k .. '=' .. table.concat(ids, '/') end
   table.sort(t)
   return table.concat(t, ' ')
end

local function random_scenarios(rnd, n, tag)
   local list = {}
   for i = 1, n do
      list[i] = { name = tag .. i, x = rnd(560) - 300, y = rnd(480) - 250, w = 8 + rnd(40), l = 8 + rnd(40) }
   end
   return list
end

local function state(W)
   return table.concat(W.activated, ','), W.C.layout(W.sv._revealed_region), W.sv._last_optimized_rect_count, W.C.optimize_calls or 0, dormant_keys(W)
end

-- B: the random script ---------------------------------------------------------------------------------------------------------
-- returns: steps, skipped marks, stock marks
local function script(seed, opts, steps, extra)
   local rnd = L.lcg(seed)
   local scene = new_scene()
   local Ws, Wp = make(STOCK_SRC, scene, opts), make(PATCHED_SRC, scene, opts)
   if extra then extra(Ws, Wp) end
   local sc = random_scenarios(rnd, 120, 's')
   add_scenarios(Ws, sc); add_scenarios(Wp, sc)
   local function add_citizen(pid, x, z)
      local e = { id = scene.next_id }; scene.next_id = scene.next_id + 1
      local list = scene.citizens[pid]; list[#list + 1] = e
      scene.loc[e.id] = { x, 5, z }
   end
   for i = 1, 6 do add_citizen('player_1', rnd(40) - 20, rnd(40) - 20) end
   for i = 1, 3 do add_citizen('player_2', 150 + rnd(30), -100 + rnd(30)) end
   local bad, changed_unmarked = 0, 0
   for step = 1, steps do
      local r = rnd(100)
      if r <= 70 then
         for _, pid in ipairs(scene.players) do
            for _, e in ipairs(scene.citizens[pid]) do
               local l = scene.loc[e.id]
               if l and rnd(3) == 1 then l[1] = l[1] + rnd(9) - 5; l[3] = l[3] + rnd(9) - 5 end
            end
         end
      elseif r <= 78 then
         local pid = scene.players[rnd(2)]; local list = scene.citizens[pid]
         if #list > 0 then scene.loc[list[rnd(#list)].id] = { rnd(700) - 350, 5, rnd(700) - 350 } end
      elseif r <= 82 then
         local pid = scene.players[rnd(2)]; local list = scene.citizens[pid]
         if #list > 0 then local e = list[rnd(#list)]; if scene.loc[e.id] then scene.loc[e.id] = nil else scene.loc[e.id] = { rnd(100) - 50, 5, rnd(100) - 50 } end end
      elseif r <= 86 then
         local pid = scene.players[rnd(2)]
         if rnd(2) == 1 then add_citizen(pid, rnd(200) - 100, rnd(200) - 100)
         elseif #scene.citizens[pid] > 0 then table.remove(scene.citizens[pid], rnd(#scene.citizens[pid])) end
      elseif r <= 89 then
         local x, y, w, l = rnd(500) - 250, rnd(400) - 200, rnd(60), rnd(60)
         local filter = rnd(2) == 1 and function() return false end or nil
         for _, W in ipairs({ Ws, Wp }) do
            local C = W.C
            W.svc:reveal_region(C.Region2(C.Rect2(C.Point2(x, y), C.Point2(x + w, y + l))), filter)
         end
      elseif r <= 90 and opts.clears ~= false then
         local more = random_scenarios(rnd, 10, 'c' .. step .. '_')
         for _, W in ipairs({ Ws, Wp }) do W.svc:clear_all_scenarios(); add_scenarios(W, more) end
      elseif r <= 92 and opts.sessions ~= false then   -- a new session: the region loads as a new object, the threshold (:14) may differ
         local thr = ({ 1.05, 1.2, 1.5 })[rnd(3)]
         for _, W in ipairs({ Ws, Wp }) do
            local copy = W.C.Region2(); copy:copy_region(W.sv._revealed_region)
            W.sv._revealed_region = copy
            W.svc._region_optimization_threshold = thr
         end
      end
      local ms, mp = Ws.marks, Wp.marks
      local before = { state(Ws) }
      Ws.poll(); Wp.poll()
      local a1, a2, a3, a4, a5 = state(Ws)
      local b1, b2, b3, b4, b5 = state(Wp)
      if a1 ~= b1 or a2 ~= b2 or a3 ~= b3 or a4 ~= b4 or a5 ~= b5 then
         bad = bad + 1
         if bad <= 3 then print(string.format('  seed %d step %d differs: activated %s / %s; region %s; count %s / %s; optimize %s / %s',
                                              seed, step, a1:sub(-40), b1:sub(-40), tostring(a2 == b2), tostring(a3), tostring(b3), tostring(a4), tostring(b4))) end
      end
      local changed = before[1] ~= a1 or before[2] ~= a2 or before[3] ~= a3 or before[5] ~= a5
      if changed and Wp.marks == mp then changed_unmarked = changed_unmarked + 1 end
   end
   return bad, changed_unmarked, Ws.marks, Wp.marks, Ws, Wp
end
-- region operations of a whole script (a skipped round makes none)
local function ops(W) return W.C.ops end

local total_skipped = 0
for _, pr in ipairs({ 'unit', 'empty' }) do
   for _, seed in ipairs({ 11, 202, 3003 }) do
      local bad, unmarked, ms, mp, Ws, Wp = script(seed, { point_rect = pr }, 400)
      expect(bad == 0, 'B (' .. pr .. ', seed ' .. seed .. '): stock and patched in step after every poll (' .. bad .. ' steps differ)')
      expect(unmarked == 0, 'B (' .. pr .. ', seed ' .. seed .. '): every poll that changed something marked the service (' .. unmarked .. ' did not)')
      expect(mp < ms, 'B (' .. pr .. ', seed ' .. seed .. '): marks saved (' .. ms .. ' stock, ' .. mp .. ' patched)')
      expect(#Wp.errors == 0, 'B (' .. pr .. ', seed ' .. seed .. '): no check failure logged')
      expect(ops(Wp) < ops(Ws), 'B (' .. pr .. ', seed ' .. seed .. '): rounds skipped: fewer region operations (' .. ops(Ws) .. ' / ' .. ops(Wp) .. ')')
      total_skipped = total_skipped + (ms - mp)
   end
end
do   -- a settled town: after a first reveal, rounds with everyone inside revealed cells are skipped
   local bad, unmarked, ms, mp, Ws, Wp = script(77, { point_rect = 'unit', clears = false }, 300)
   expect(bad == 0 and unmarked == 0 and mp < ms, 'B (no clears): in step, marks saved (' .. ms .. ' / ' .. mp .. ')')
   expect(Wp.has('stonehearth_expanded: baked: reveal_skip: a reveal round was skipped') ~= nil, 'B: the skip says so once (ran)')
end

-- C: stands down ----------------------------------------------------------------------------------------------------------------
local function same_marks(tag, opts, extra)
   local bad, unmarked, ms, mp = script(5, opts, 200, extra)
   expect(bad == 0 and ms == mp, 'C: ' .. tag .. ': stock\'s marks exactly (' .. ms .. ' / ' .. mp .. ', ' .. bad .. ' steps differ)')
end
same_marks('switch off (0)', { cfg = { ['mods.stonehearth.stonehearth_expanded_reveal_skip'] = 0 } })
same_marks('switch off ("off")', { cfg = { ['mods.stonehearth.stonehearth_expanded_reveal_skip'] = 'off' } })
same_marks('helper missing (require throws)', { no_helper = true })
same_marks('helper missing (require gives nil, as the game)', { no_helper = 'nil' })
same_marks('threshold 1', { threshold = 1 })
same_marks('threshold 0.5', { threshold = 0.5 })
-- the cases below stand the round skip down; the mark of a reveal with nothing new (:126) is still left out
local function no_round_skipped(tag, opts, extra, slack)
   local bad, unmarked, ms, mp, Ws, Wp = script(5, opts, 200, extra)
   expect(bad == 0 and unmarked == 0 and ops(Wp) - ops(Ws) == (slack or 0), 'C: ' .. tag .. ': no round skipped (region operations '
          .. ops(Ws) .. ' / ' .. ops(Wp) .. ', ' .. bad .. ' steps differ)')
   return Ws, Wp
end
no_round_skipped('another mod\'s reveal_region', {}, function(Ws, Wp)
   for _, W in ipairs({ Ws, Wp }) do
      local inner = W.SSS.reveal_region
      W.SSS.reveal_region = function(self, ...) return inner(self, ...) end
   end
end)
no_round_skipped('a changed biome function', { biome = function(b)
   local inner = b.rect_to_feature_space
   b.rect_to_feature_space = function(self, r) return inner(self, r) end
end })
do   -- a failing check: logged once, stock from then on (the one check made the terrain bounds region: one operation)
   local Ws, Wp = no_round_skipped('a failing check', {}, function(Ws, Wp)
      Wp.sv._revealed_region.get_area = function() error('no get_area here') end
   end, 1)
   expect(#Wp.errors == 1 and Wp.errors[1]:find('reveal_skip: the reveal check failed, stock code runs from now on', 1, true) ~= nil,
          'C: a failing check: one error line (' .. #Wp.errors .. ')')
end

-- D: the hook's ln_probe timer (a C function) around _reveal_around_entities -------------------------------------------------
do
   local function c_wrap(fn)   -- a reusable C function that calls fn with the same arguments (coroutine.wrap is a C closure)
      return coroutine.wrap(function(...)
         local args = { ... }
         while true do args = { coroutine.yield(fn(unpack(args))) } end
      end)
   end
   expect(debug.getinfo(c_wrap(function() end), 'S').what == 'C', 'D: the stand-in is a C function')
   local bad, unmarked, ms, mp = script(31, { clears = false }, 200, function(Ws, Wp)
      for _, W in ipairs({ Ws, Wp }) do W.SSS._reveal_around_entities = c_wrap(W.SSS._reveal_around_entities) end
   end)
   expect(bad == 0 and unmarked == 0 and mp < ms, 'D: under the ln_probe timer: in step, still skips (' .. ms .. ' / ' .. mp .. ')')
end

-- E: the slot check ---------------------------------------------------------------------------------------------------------------
local function slot_world(opts)
   local W = make(PATCHED_SRC, new_scene(), opts)
   return W
end
do
   local W = slot_world()
   local ours_r, ours_a = W.SSS.reveal_region, W.SSS._reveal_around_entities
   local twin_r, twin_a = L.twin_fn('v1252_revealskip.lua'), L.twin_fn('v1252_revealskip.lua')
   W.SSS.reveal_region, W.SSS._reveal_around_entities = twin_r, twin_a
   W.game_loop()
   expect(W.SSS.reveal_region == ours_r and W.SSS._reveal_around_entities == ours_a, 'E: the listed twin over both functions: ours back in the slots')
   expect(W.has('baked: reveal_skip: on (reveal_region') ~= nil and W.has('baked: reveal_skip: on (_reveal_around_entities') ~= nil
          and W.count('took it back from') == 2, 'E: two on lines, both took the slot back')
end
do
   local W = slot_world()
   W.game_loop()
   expect(W.count('baked: reveal_skip: on (') == 2 and W.count('in its slot') == 2, 'E: nothing over it: two on lines, in its slot')
end
do
   local W = slot_world()
   local mixed = L.twin_fn('other_fix.lua')
   W.SSS.reveal_region = mixed
   W.game_loop()
   expect(W.SSS.reveal_region == mixed and W.has('baked: reveal_skip: NOT in its slot') ~= nil, 'E: a file not listed is left, said')
end
do
   local W = slot_world({ cfg = { ['mods.stonehearth.stonehearth_expanded_reveal_skip'] = 'false' } })
   local twin = L.twin_fn('v1252_revealskip.lua')
   W.SSS._reveal_around_entities = twin
   W.game_loop()
   expect(W.SSS._reveal_around_entities == twin and W.has('baked: reveal_skip: off (') ~= nil, 'E: switch off: the twin left, off line')
end

print('rounds or marks saved over the B runs: ' .. total_skipped)
L.finish(MUTATION)
