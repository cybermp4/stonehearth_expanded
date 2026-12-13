-- sight_union_reuse_test.lua - offline test of sight_union_reuse (RC 3 round 3, package P2; exact cost, switch
-- mods.stonehearth.stonehearth_expanded_sight_union_reuse): the patched stock TerrainService
-- (patches\smod\stonehearth\services\server\terrain\terrain_service.lua :18, :336, :339, :390-391, :415, :420) with the
-- real baked.lua; optionally with ACE's ace_terrain_service.lua mixed in as ACE does.
--  A. the file: stock's line count, only those lines differ, _calculate_visible_region_for_players at 337-349 and
--     _calculate_entity_visible_region at 390-419 as in stock;
--  B. stock and patched, each in its own world, fed the same random script (citizens of two players walk a little or
--     far, stand still, lose their location, join, leave, swap places; the sight radius multiplier changes; the
--     terrain grows; a third player arrives): after every call the same region, rect for rect; a reuse only when the
--     radius and the ordered cell list equal the last build's; reuses happened;
--  C. switch off / the helper missing (require throws, require gives nil): stock's region operations exactly;
--     another mod's _calculate_entity_visible_region: stands down; _calculate_visible_region (:313) unchanged;
--  D. no pins on this file; the hook's ln_probe timer (a C function) around _calculate_entity_visible_region: still
--     reuses, in step;
--  E. the slot check: the twin file listed in own() over either function is replaced by ours at the first game loop;
--     a file not listed is left; switch off: the twin is left;
--  F. mutations (each must FAIL): unordered | noradius | nostore | nopos
-- Usage: luarun.exe <lua dll> sight_union_reuse_test.lua <stock terrain_service.lua> <patched terrain_service.lua>
--        <baked.lua> [<ACE ace_terrain_service.lua> | -] [mutation]
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'baked_p2_lib.lua')
local STOCK_PATH, PATCHED_PATH, BAKED_PATH, ACE_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
if ACE_PATH == '-' then ACE_PATH = nil end
local STOCK_SRC, PATCHED_SRC, BAKED_SRC = L.read(STOCK_PATH), L.read(PATCHED_PATH), L.read(BAKED_PATH)
local ACE_SRC = ACE_PATH and L.read(ACE_PATH)
local P0 = PATCHED_SRC
local KEYLINE = 'key[2 * n], key[2 * n + 1] = p2 and p2.x or false, p2 and p2.y or false'
if MUTATION == 'unordered' then      -- an order-free key: the sums of the cells
   PATCHED_SRC = L.mutate(PATCHED_SRC, KEYLINE, 'key[2], key[3] = (key[2] or 0) + (p2 and p2.x or 0), (key[3] or 0) + (p2 and p2.y or 0)')
elseif MUTATION == 'noradius' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'local key, ents, cells, n = { self._sight_radius }, {}, {}, 0', 'local key, ents, cells, n = { 0 }, {}, {}, 0')
elseif MUTATION == 'nostore' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'self._stonehearth_expanded_sight_key, self._stonehearth_expanded_sight_union = key, visible_region',
                          'self._stonehearth_expanded_sight_union = visible_region')
elseif MUTATION == 'nopos' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, KEYLINE, 'key[2 * n], key[2 * n + 1] = 0, 0')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
L.sandbox()
local expect = L.expect
local FILE = 'stonehearth/services/server/terrain/terrain_service.lua'

-- A --------------------------------------------------------------------------------------------------------------------------
L.shape('sight_union_reuse', STOCK_SRC, P0, '18,336,339,390,391,415,420', { { 337, 349 }, { 390, 419 } })

-- the worlds -----------------------------------------------------------------------------------------------------------------
local function new_scene()
   return { players = { 'player_1', 'player_2' }, citizens = { player_1 = {}, player_2 = {} }, loc = {}, next_id = 1,
            terrain = { -200, -160, 200, 180 } }
end

local function make(src, scene, opts)
   opts = opts or {}
   local C = L.csg('unit')
   local W = L.world(BAKED_SRC, {
      log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_config = function(k, d) return d end },
      validator = {},
      terrain = { get_terrain_component = function() return {
         is_empty = function() return false end,
         get_bounds = function() local t = scene.terrain; return { project_onto_xz_plane = function()
            return C.Rect2(C.Point2(t[1], t[2]), C.Point2(t[3], t[4])) end } end } end },
      entities = { get_world_grid_location = function(e) local l = scene.loc[e.id]; return l and C.Point3(l[1], l[2], l[3]) end },
   })
   W.C = C
   if opts.cfg then for k, v in pairs(opts.cfg) do W.cfg[k] = v end end
   W.no_helper = opts.no_helper
   local csg = { Point2 = C.Point2, Point2f = C.Point2, Rect2 = C.Rect2, Region2 = C.Region2, Point3 = C.Point3, Cube3 = {} }
   local stonehearth = { population = { get_non_npc_populations = function()
      local t = {}
      for _, pid in ipairs(scene.players) do
         local list = scene.citizens[pid]
         t[pid] = { get_citizens = function() return { each = function()
            local i = 0
            return function() i = i + 1; local e = list[i]; if e then return e.id, e end end
         end } end }
      end
      return t
   end } }
   local TS = L.load(W, src, FILE, { class = L.class, stonehearth = stonehearth, _radiant = { csg = csg } },
                     { ['services.server.world_generation.timer'] = {}, ['lib.csg.csg_lib'] = {} })
   if ACE_SRC then   -- ACE mixes its functions into the class (stonehearth_ace_server.lua monkey_patching)
      local Ace = L.load(W, ACE_SRC, 'stonehearth_ace/monkey_patches/ace_terrain_service.lua',
                         { class = L.class, stonehearth = stonehearth, _radiant = { csg = csg } },
                         { ['stonehearth.lib.csg.csg_lib'] = {}, ['stonehearth.ai.lib.raycast_lib'] = {} })
      for k, v in pairs(Ace) do if type(v) == 'function' and k ~= '__index' then TS[k] = v end end
   end
   if opts.before then opts.before(TS, W) end
   W.TS = TS
   W.svc = L.new(TS, { _sight_radius = 64, _terrain_component = W.radiant.terrain.get_terrain_component(), _sv = {} })
   return W
end

-- B: the random script -------------------------------------------------------------------------------------------------------
-- returns: steps that differ, reuses, wrong reuses (a reuse whose ordered input differed), stock ops, patched ops
local function script(seed, opts, steps, extra)
   local rnd = L.lcg(seed)
   local scene = new_scene()
   local Ws, Wp = make(STOCK_SRC, scene, opts), make(PATCHED_SRC, scene, opts)
   if extra then extra(Ws, Wp) end
   local function add_citizen(pid, x, z)
      local e = { id = scene.next_id }; scene.next_id = scene.next_id + 1
      local list = scene.citizens[pid]; list[#list + 1] = e
      scene.loc[e.id] = { x, 5, z }
   end
   for i = 1, 8 do add_citizen('player_1', rnd(60) - 30, rnd(60) - 30) end
   for i = 1, 3 do add_citizen('player_2', 100 + rnd(30), -60 + rnd(30)) end
   local bad, reuses, wrong = 0, 0, 0
   local last_input
   for step = 1, steps do
      local r = rnd(100)
      if r <= 35 then                                                  -- nobody moves
      elseif r <= 65 then                                              -- small steps (often inside the 8-cell)
         for _, pid in ipairs(scene.players) do
            for _, e in ipairs(scene.citizens[pid]) do
               local l = scene.loc[e.id]
               if l and rnd(4) == 1 then l[1] = l[1] + rnd(5) - 3; l[3] = l[3] + rnd(5) - 3 end
            end
         end
      elseif r <= 72 then
         local pid = scene.players[rnd(#scene.players)]; local list = scene.citizens[pid]
         if #list > 0 then scene.loc[list[rnd(#list)].id] = { rnd(500) - 250, 5, rnd(500) - 250 } end
      elseif r <= 76 then
         local pid = scene.players[rnd(#scene.players)]; local list = scene.citizens[pid]
         if #list > 0 then local e = list[rnd(#list)]; if scene.loc[e.id] then scene.loc[e.id] = nil else scene.loc[e.id] = { rnd(100) - 50, 5, rnd(100) - 50 } end end
      elseif r <= 80 then
         local pid = scene.players[rnd(#scene.players)]
         if rnd(2) == 1 then add_citizen(pid, rnd(200) - 100, rnd(200) - 100)
         elseif #scene.citizens[pid] > 0 then table.remove(scene.citizens[pid], rnd(#scene.citizens[pid])) end
      elseif r <= 88 then                                              -- two citizens swap places (same cells, other order)
         local list = scene.citizens.player_1
         if #list >= 2 then
            local i, j = rnd(#list), rnd(#list)
            scene.loc[list[i].id], scene.loc[list[j].id] = scene.loc[list[j].id], scene.loc[list[i].id]
         end
      elseif r <= 92 then
         local m = ({ 0.5, 1, 1.5 })[rnd(3)]
         Ws.svc:set_sight_radius_multiplier(m); Wp.svc:set_sight_radius_multiplier(m)
      elseif r <= 94 then
         scene.terrain[3] = scene.terrain[3] + rnd(20)
      elseif r <= 95 and #scene.players < 3 then
         scene.players[3] = 'player_3'; scene.citizens.player_3 = {}; add_citizen('player_3', -100, 100)
      end
      -- the ordered input stock works from: radius, then each citizen's quantized cell
      local input = { tostring(Ws.svc._sight_radius) }
      local union_before = Wp.svc._stonehearth_expanded_sight_union
      local a = Ws.svc:_calculate_visible_region_for_players()
      local b = Wp.svc:_calculate_visible_region_for_players()
      for _, pid in ipairs(scene.players) do
         for _, e in ipairs(scene.citizens[pid]) do
            local l = scene.loc[e.id]
            local p = l and Ws.C.Point3(l[1], l[2], l[3]):project_onto_quantized_xz_plane(8)
            input[#input + 1] = p and (p.x .. ',' .. p.y) or '-'
         end
      end
      input = table.concat(input, ' ')
      if Ws.C.layout(a) ~= Wp.C.layout(b) then
         bad = bad + 1
         if bad <= 3 then print('  seed ' .. seed .. ' step ' .. step .. ': the regions differ') end
      end
      local reused = union_before ~= nil and Wp.svc._stonehearth_expanded_sight_union == union_before   -- the kept union was used again
      if reused then
         reuses = reuses + 1
         if input ~= last_input then wrong = wrong + 1 end
      end
      last_input = input
   end
   return bad, reuses, wrong, Ws.C.ops, Wp.C.ops, Ws, Wp
end

for _, seed in ipairs({ 3, 404, 5005, 60606 }) do
   local bad, reuses, wrong, os_, op = script(seed, {}, 500)
   expect(bad == 0, 'B (seed ' .. seed .. '): the same region as stock after every call (' .. bad .. ' differ)')
   expect(reuses > 0 and wrong == 0, 'B (seed ' .. seed .. '): reuses (' .. reuses .. '), each on an equal ordered input (' .. wrong .. ' not)')
   expect(op < os_, 'B (seed ' .. seed .. '): fewer region operations (' .. os_ .. ' stock, ' .. op .. ' patched)')
end
do
   local _, _, _, _, _, _, Wp = script(8, {}, 200)
   expect(Wp.has('stonehearth_expanded: baked: sight_union_reuse: the sight union was reused') ~= nil, 'B: the reuse says so (ran)')
end

-- C: stands down ----------------------------------------------------------------------------------------------------------------
local function stock_ops(tag, opts, extra)
   local bad, reuses, wrong, os_, op = script(21, opts, 250, extra)
   expect(bad == 0 and reuses == 0 and os_ == op, 'C: ' .. tag .. ': stock\'s region operations exactly (' .. os_ .. ' / ' .. op .. ', ' .. bad .. ' differ)')
end
stock_ops('switch off (0)', { cfg = { ['mods.stonehearth.stonehearth_expanded_sight_union_reuse'] = 0 } })
stock_ops('switch off ("false")', { cfg = { ['mods.stonehearth.stonehearth_expanded_sight_union_reuse'] = 'false' } })
stock_ops('helper missing (require throws)', { no_helper = true })
stock_ops('helper missing (require gives nil, as the game)', { no_helper = 'nil' })
stock_ops('another mod\'s _calculate_entity_visible_region', {}, function(Ws, Wp)
   for _, W in ipairs({ Ws, Wp }) do
      local inner = W.TS._calculate_entity_visible_region
      W.TS._calculate_entity_visible_region = function(self, e) return inner(self, e) end
   end
end)
do   -- _calculate_visible_region (:313, the per-player variant) calls the entity function with one argument: unchanged
   local scene = new_scene()
   scene.citizens.player_1 = { { id = 1 }, { id = 2 } }; scene.loc[1] = { 10, 5, 10 }; scene.loc[2] = { 90, 5, -30 }
   local Ws, Wp = make(STOCK_SRC, scene), make(PATCHED_SRC, scene)
   for _, W in ipairs({ Ws, Wp }) do
      local stonehearth = { player = { get_friendly_players = function() return { player_1 = true } end },
                            population = { get_population = function() return { get_citizens = function() return { each = function()
                               local i = 0; return function() i = i + 1; local e = scene.citizens.player_1[i]; if e then return e.id, e end end end } end } end } }
      W.svc._sv._fow_enabled = { player_1 = true }
      W.svc._enable_full_vision = false
      W.sh = stonehearth
   end
   -- the per-player variant reads the global stonehearth: run it in each world's file environment
   local a, b
   do local env = getfenv(Ws.TS._calculate_visible_region); local old = rawget(env, 'stonehearth'); rawset(env, 'stonehearth', Ws.sh); a = Ws.svc:_calculate_visible_region('player_1'); rawset(env, 'stonehearth', old) end
   do local env = getfenv(Wp.TS._calculate_visible_region); local old = rawget(env, 'stonehearth'); rawset(env, 'stonehearth', Wp.sh); b = Wp.svc:_calculate_visible_region('player_1'); rawset(env, 'stonehearth', old) end
   expect(Ws.C.layout(a) == Wp.C.layout(b) and #a.rects > 0, 'C: _calculate_visible_region (:313) gives stock\'s region')
end

-- D: the hook's ln_probe timer (a C function) around _calculate_entity_visible_region ------------------------------------------
do
   local function c_wrap(fn)
      return coroutine.wrap(function(...)
         local args = { ... }
         while true do args = { coroutine.yield(fn(unpack(args))) } end
      end)
   end
   local bad, reuses, wrong, os_, op = script(99, {}, 300, function(Ws, Wp)
      for _, W in ipairs({ Ws, Wp }) do W.TS._calculate_entity_visible_region = c_wrap(W.TS._calculate_entity_visible_region) end
   end)
   expect(bad == 0 and reuses > 0 and wrong == 0, 'D: under the ln_probe timer: in step, reuses (' .. reuses .. ')')
end

-- E: the slot check ---------------------------------------------------------------------------------------------------------------
do
   local W = make(PATCHED_SRC, new_scene())
   local ours_p, ours_e = W.TS._calculate_visible_region_for_players, W.TS._calculate_entity_visible_region
   W.TS._calculate_visible_region_for_players = L.twin_fn('v707_sightkey.lua')
   W.TS._calculate_entity_visible_region = L.twin_fn('v707_sightkey.lua')
   W.game_loop()
   expect(W.TS._calculate_visible_region_for_players == ours_p and W.TS._calculate_entity_visible_region == ours_e
          and W.count('took it back from') == 2, 'E: the listed twin over both: ours back, said twice')
end
do
   local W = make(PATCHED_SRC, new_scene())
   W.game_loop()
   expect(W.count('baked: sight_union_reuse: on (') == 2 and W.count('in its slot') == 2, 'E: nothing over it: two on lines')
end
do
   local W = make(PATCHED_SRC, new_scene())
   local other = L.twin_fn('other_fix.lua')
   W.TS._calculate_visible_region_for_players = other
   W.game_loop()
   expect(W.TS._calculate_visible_region_for_players == other and W.has('baked: sight_union_reuse: NOT in its slot') ~= nil, 'E: a file not listed is left, said')
end
do
   local W = make(PATCHED_SRC, new_scene(), { cfg = { ['mods.stonehearth.stonehearth_expanded_sight_union_reuse'] = 'off' } })
   local twin = L.twin_fn('v707_sightkey.lua')
   W.TS._calculate_visible_region_for_players = twin
   W.game_loop()
   expect(W.TS._calculate_visible_region_for_players == twin and W.has('baked: sight_union_reuse: off (') ~= nil, 'E: switch off: the twin left')
end

print('ACE: ' .. (ACE_SRC and 'ace_terrain_service.lua mixed in' or 'not loaded'))
L.finish(MUTATION)
