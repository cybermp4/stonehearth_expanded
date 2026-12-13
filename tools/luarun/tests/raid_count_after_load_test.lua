-- Offline test for stonehearth_expanded_bugfix raid_count_after_load (forum_dev_notes.md 2b #17, t/38189: raid sizes that grow with each run
-- of an encounter freeze after a load). Loads the REAL files:
--   stock stonehearth/services/server/game_master/controllers/node_context.lua (contexts: children get the parent's
--   fields by reference)
--   stock stonehearth/lib/game_master/game_master_lib.lua (create_citizens 235-364 with its local _create_or_load_citizens:
--   scale_with_run reads ctx.arc_encounters[ctx.encounter_name])
--   ACE stonehearth_ace/monkey_patches/ace_game_master_lib.lua (its create_citizens wrapper, 9-50)
-- An arc context counts the runs (as arc.lua:399-405 does); a "save + load" gives every context its own copy of its fields
-- (as the engine stores each context on its own).
--  A. applied by default; off with false; a moved create_citizens -> stands down (the other mod: applied); ACE's wrapper accepted
--  B. no load: 6 runs, stock == fixed, the raid grows with the count (2, 4, 6, ...)
--  C. load after run 3, then 4 more runs: stock stays at 3 runs' size (the bug); fixed follows the live count; a context
--     made from the stale one after the load is relinked too; the arc's table itself is never replaced
--  D. a plain table as ctx (ACE calls create_citizens with { player_id = ... }) and no ctx: no change, no error
--  E. the same with ACE's wrapper in front (either order)
-- Usage: luarun.exe <lua dll> raid_count_after_load_test.lua <stock node_context.lua> <stock game_master_lib.lua>
--        <ACE ace_game_master_lib.lua> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation 'norelink': the fix's relink removed - must FAIL
local NC_PATH, GML_PATH, ACE_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local NC_SRC, GML_SRC, ACE_SRC, MOD_SRC = read(NC_PATH), read(GML_PATH), read(ACE_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'norelink' then
   local hits
   MOD_SRC, hits = MOD_SRC:gsub('\n%s*sv%.arc_encounters = live\n', '\n', 1)
   assert(hits == 1, 'mutation norelink did not apply')
end

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL ' .. m) end end
local W

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, made = 0 }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   local function class() local c = {}; c.__index = c; return c end
   _G.class = class
   local nolog = setmetatable({}, { __index = function() return function() end end })
   _G._radiant = {
      math = { get_default_rng = function() return { get_int = function(_, a, b) return b end } end },
      om = { Entity = {} }, csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end },
   }
   local loaded = {}
   _G.require = function(p)
      if p == 'lib.i18n.i18n' then return function() return { format_string = function(_, s) return s end } end end
      if p == 'stonehearth.lib.game_master.game_master_lib' then return loaded.GML end
      if p == 'stonehearth.constants' then return { game_master = { quests = {} } } end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = { game_creation = { get_game_mode_json = function() return nil end },
                      combat = { set_leash = function() end } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end, table_tostring = tostring, merge_into_table = function() end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = { set_entity_name = function() end },
      terrain = { place_entity = function() end, find_placement_point = function(p) return p end },
      resources = { load_json = function() return nil end, get_mod_list = function() return { 'radiant', 'stonehearth' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      assert = function(c, ...) if not c then error('assert', 2) end end,
      math = { round = function(x) return math.floor(x + 0.5) end },
      shallow_copy = function(t) local r = {} for k, v in pairs(t) do r[k] = v end return r end,
      mods = { require = function(p)
         if p == 'stonehearth.lib.game_master.game_master_lib' then return loaded.GML end
         return nil
      end, load_script = function(p) error('not stubbed: ' .. tostring(p)) end },
   }
   W.NC = assert(loadstring(NC_SRC, '@stonehearth/services/server/game_master/controllers/node_context.lua'))()
   loaded.GML = assert(loadstring(opts.gml_src or GML_SRC, '@stonehearth/lib/game_master/game_master_lib.lua'))()
   W.GML = loaded.GML
   W.stock_fn = W.GML.create_citizens
   if opts.ace_first then
      local ACE = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_game_master_lib.lua'))()
      W.GML.create_citizens = ACE.create_citizens                  -- as ACE's monkey patching merges it in
   end
   local ok, err = pcall(function()
      assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      W.pre = W.GML.create_citizens         -- after the file load (animal_despawn wraps it there), before required_loaded
      for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   end)
   if not ok then print('(mod load: ' .. tostring(err) .. ')') end
   if opts.ace_after then
      local ACE = assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_game_master_lib.lua'))()
      W.GML.create_citizens = ACE.create_citizens                  -- ACE wraps whatever is there now (ours)
   end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- contexts as the game makes them (the real NodeContext; a controller = a table with _sv / __saved_variables)
local function new_ctx(node, parent)
   local c = W.NC()                                                -- node_context.lua returns its factory
   rawset(c, '_sv', {})
   rawset(c, '__saved_variables', { mark_changed = function() W.marks = (W.marks or 0) + 1 end })
   c:create(node, parent)
   return c
end
local function setup()
   local arc = { _sv = {} }
   local arc_ctx = new_ctx('arc_node', nil)
   arc_ctx.arc = arc
   arc_ctx.arc_encounters = {}
   arc._sv.ctx = arc_ctx
   local enc_ctx = new_ctx('raid_node', arc_ctx)
   enc_ctx.encounter_name = 'raid'
   return arc, arc_ctx, enc_ctx
end
local function run_once(arc_ctx)                                   -- as Arc:_start_encounter counts a run
   arc_ctx.arc_encounters.raid = (arc_ctx.arc_encounters.raid or 0) + 1
end
local INFO = { from_population = { role = 'raider', min = 2, max = 2, scale_with_run = {} } }
local function raid_size(ctx)
   local population = { create_new_citizen = function() W.made = W.made + 1; return { add_component = function() return {} end } end }
   W.made = 0
   W.GML.create_citizens(population, INFO, { x = 0, y = 0, z = 0 }, ctx)
   return W.made
end
-- a save + load: every context keeps its own copy of its fields' tables
local function save_and_load(...)
   for _, c in ipairs({ ... }) do
      local sv = rawget(c, '_sv')
      local copy = {}
      for k, v in pairs(sv.arc_encounters) do copy[k] = v end
      sv.arc_encounters = copy
   end
end

-- A ------------------------------------------------------------------------------------------------------------------------
world()
expect(has('raid_count_after_load: applied') and W.GML.create_citizens ~= W.stock_fn, 'A: applied by default')
world({ config = { ['mods.stonehearth_expanded_bugfix.raid_count_after_load'] = false } })
expect(has('raid_count_after_load: NOT applied (off (mods.stonehearth_expanded_bugfix.raid_count_after_load = false; default true))')
       and W.GML.create_citizens == W.pre, 'A: off when set false')
world({ other_mod = {} })
expect(has('raid_count_after_load: applied') and W.GML.create_citizens ~= W.pre, 'A: the other mod: applied (the other mod has no fix of this bug)')
world({ gml_src = '\n' .. GML_SRC })
expect(has('raid_count_after_load: NOT applied (game_master_lib.create_citizens is not the stock one') and W.GML.create_citizens == W.pre, 'A: moved -> stands down')
world({ ace_first = true })
expect(has('raid_count_after_load: applied'), 'A: ACE\'s wrapper accepted')
print('A ok (default on; off; the other mod; moved; ACE wrapper)')

-- B / C ----------------------------------------------------------------------------------------------------------------------
local function scenario(opts)
   world(opts)
   local arc, arc_ctx, enc_ctx = setup()
   local sizes = {}
   for i = 1, 3 do run_once(arc_ctx); sizes[#sizes + 1] = raid_size(enc_ctx) end
   local live_table = rawget(arc_ctx, '_sv').arc_encounters
   save_and_load(arc_ctx, enc_ctx)
   local after_load_table = rawget(arc_ctx, '_sv').arc_encounters
   for i = 1, 4 do run_once(arc_ctx); sizes[#sizes + 1] = raid_size(enc_ctx) end
   local child = new_ctx('raid2_node', enc_ctx)                     -- made from the (stale) encounter ctx after the load
   run_once(arc_ctx)
   sizes[#sizes + 1] = raid_size(child)
   return table.concat(sizes, ','), rawget(arc_ctx, '_sv').arc_encounters == after_load_table
end
local stock_sizes = scenario({ config = { ['mods.stonehearth_expanded_bugfix.raid_count_after_load'] = false } })
local fixed_sizes, arc_kept = scenario({})
expect(stock_sizes == '2,4,6,6,6,6,6,6', 'C stock: after the load the raid stays at 3 runs\' size (the bug): ' .. stock_sizes)
expect(fixed_sizes == '2,4,6,8,10,12,14,16', 'C fixed: follows the live count: ' .. fixed_sizes)
expect(arc_kept, 'C: the arc\'s own table is never replaced')
expect(has("raid_count_after_load: an encounter context held the counts as of the last load; linked to its arc's live counts again (raid: 3 -> 4) (1 times)"), 'C: log line')
-- B: no load at all
local function no_load(opts)
   world(opts)
   local arc, arc_ctx, enc_ctx = setup()
   local sizes = {}
   for i = 1, 6 do run_once(arc_ctx); sizes[#sizes + 1] = raid_size(enc_ctx) end
   return table.concat(sizes, ','), stonehearth_expanded_bugfix and stonehearth_expanded_bugfix._raid_count_after_load and stonehearth_expanded_bugfix._raid_count_after_load.relinked
end
local s_b = no_load({ config = { ['mods.stonehearth_expanded_bugfix.raid_count_after_load'] = false } })
local f_b, relinked = no_load({})
expect(s_b == f_b and f_b == '2,4,6,8,10,12' and relinked == 0, 'B: no load: identical to stock, nothing relinked (' .. s_b .. ' / ' .. f_b .. ')')
print('B ok (no load: identical, 2,4,6,8,10,12)')
print('C ok (load after run 3: stock ' .. stock_sizes .. ', fixed ' .. fixed_sizes .. ')')

-- D ------------------------------------------------------------------------------------------------------------------------
world()
local okd = pcall(function()
   local population = { create_new_citizen = function() return { add_component = function() return {} end } end }
   W.GML.create_citizens(population, { from_population = { role = 'x', min = 1, max = 1 } }, { x = 0, y = 0, z = 0 }, { player_id = 'player_1' })
   W.GML.create_citizens(population, { from_population = { role = 'x', min = 1, max = 1 } }, { x = 0, y = 0, z = 0 }, nil)
end)
expect(okd and stonehearth_expanded_bugfix._raid_count_after_load.relinked == 0, 'D: plain-table / nil ctx: no change, no error')
print('D ok (plain ctx and nil ctx)')

-- E ------------------------------------------------------------------------------------------------------------------------
for _, o in ipairs({ { ace_first = true }, { ace_after = true } }) do
   local sz = scenario(o)
   expect(sz == '2,4,6,8,10,12,14,16', 'E ' .. (o.ace_first and 'ACE first' or 'ACE after') .. ': fixed sizes ' .. sz)
end
print('E ok (ACE wrapper before or after ours)')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
