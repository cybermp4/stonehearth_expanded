-- Offline test for the (2d) stock behaviour fixes of the AOC 0.99.1 comparison in stonehearth_expanded_bugfix_server.lua
-- (docs\aoc_0991_changes.md; the user's decisions 2026-12-04, each "behaviour, needs a play test"), on the real stock
-- 1.1.0.949 files loaded under their real names (so the span checks see stock code), radiant's real modules/entities.lua
-- (is_material, get_item_quality, apply_item_quality_bonus) and stock's real lib/entity_forms/entity_forms_lib.lua.
-- Entities are userdata (as the engine's): a field like entity.uri is nil, as in the game. The ACE runs load the stock
-- class()-files with ACE's own class library and ACE's real ace_new_fixture_node.lua restore.
--  A ingredient_pack_match  ingredient_list.lua check_off_ingredient driven by the real
--                           collect_ingredients_orchestrator.lua _check_off_crafter_pack_ingredients: stock crosses off the
--                           first rows whatever the pack holds; fixed: the rows the items are (uri, root uri, material),
--                           nothing for a destroyed or unneeded item; 4000 random lists x packs checked against an
--                           independent rule (every crossed row has its own item that is it; no unused item fits a row
--                           left); the AI's row path (tables) stays stock's
--  B fixture_ghost_cancel   new_fixture_node.lua with an event bus (sync triggers, async + game-loop queues) and ghosts
--                           whose destroy sends radiant:entity:pre_destroy: placement, cancel, pause / unpause in one tick,
--                           the node's destroy, stock's restore and ACE's restore after a load; node_complete exactly once
--  C sales_shelf_root_quality player_market_stall_component.lua sell_next_items: a packed masterwork chair, a plain item,
--                           a root of lower quality; ACE stands down
--  Z defaults, switches off, changed spans, AOC (global; for fixture_ghost_cancel also by the mod list at load), ACE
-- Usage: luarun.exe <lua dll> stock_aoc0991_behaviour_test.lua <stock stonehearth dir> <radiant dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> [mutation]   (mutations: see MUTATIONS below; each must FAIL)
local K, RAD, ACE, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILES = {
   { 'forms', 'lib/entity_forms/entity_forms_lib.lua', 'stonehearth.lib.entity_forms.entity_forms_lib' },
   { 'ingredients', 'components/workshop/ingredient_list.lua', 'stonehearth.components.workshop.ingredient_list' },
   { 'collect', 'services/server/town/orchestrators/collect_ingredients_orchestrator.lua', 'stonehearth.services.server.town.orchestrators.collect_ingredients_orchestrator' },
   { 'fixture_node', 'components/building2/plan/nodes/new_fixture_node.lua', 'stonehearth.components.building2.plan.nodes.new_fixture_node' },
   { 'stall', 'components/player_market_stall/player_market_stall_component.lua', 'stonehearth.components.player_market_stall.player_market_stall_component' },
}
local SRC = {}
for _, f in ipairs(FILES) do SRC[f[1]] = read(K .. '/' .. f[2]) end
local ENTITIES_SRC = read(RAD .. '/modules/entities.lua')
local ACE_CLASSLIB_SRC = read(ACE .. '/radiant/lib/unclasslib.lua')
local ACE_FIXTURE_SRC = read(ACE .. '/monkey_patches/ace_new_fixture_node.lua')
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation is not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   pack_stock_path = { "if type(new_ingredient) ~= 'table' then", 'if false then' },
   pack_no_root = { '(row.uri == uri or row.uri == root_uri)', '(row.uri == uri)' },
   pack_dead_item = { 'if not item:is_valid() then\n         return nil\n      end\n      local uri = item:get_uri()', 'local uri = item:get_uri()' },
   pack_material_first = { "for i, row in ipairs(rows) do\n         if row.uri ~= nil and", "for i, row in ipairs({}) do\n         if row.uri ~= nil and" },
   ghost_no_watch = { "radiant.events.listen_once(ghost, 'radiant:entity:pre_destroy', function()", "radiant.events.listen_once(ghost, 'radiant:entity:never', function()" },
   ghost_no_listener_check = { 'listeners[ghost_id] ~= placement or', 'false or' },
   ghost_no_complete = { 'if node:empty() then                   -- as _on_item_placed', 'if false then                   -- as _on_item_placed' },
   ghost_sync = { "radiant.on_game_loop_once('stonehearth_expanded fixture_ghost_cancel', function()", "(function(_, f) f() end)('x', function()" },
   shelf_stock_quality = { 'local quality = quality_of(entity)', 'local quality = radiant.entities.get_item_quality(entity)' },
   shelf_root_always = { "type(quality) == 'number' and root_quality > quality then", "type(quality) == 'number' then" },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function guard(fn) return function(...) local ok, e = pcall(fn, ...); if not ok then expect(false, "error: " .. tostring(e)) end end end

local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
local function radiant_class()   -- radiant.class (radiant/modules/commons.lua): no inheritance, __init on call
   local c = {}
   c.__index = c
   c.__class = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then o:__init(...) end
      return o
   end })
end
local function ace_class_library()
   local env = setmetatable({}, { __index = _G })
   local chunk = assert(loadstring(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua'))
   setfenv(chunk, env)
   chunk()
   return assert(env.class, 'ACE unclasslib defines no class()')
end
local function auto()
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })

-- the event bus: listeners by object identity, sync triggers, async events and game-loop callbacks queued
local W
local function bus_listen(obj, ev, inst, method, once)
   local l = { obj = obj, ev = ev, live = true }
   l.fn = function(...)
      if once then l.live = false end
      if method then return method(inst, ...) end
      return inst(...)
   end
   W.listeners[#W.listeners + 1] = l
   return { destroy = function() l.live = false end }
end
local function bus_trigger(obj, ev, ...)
   local snap = {}
   for _, l in ipairs(W.listeners) do if l.live and l.obj == obj and l.ev == ev then snap[#snap + 1] = l end end
   for _, l in ipairs(snap) do if l.live then l.fn(...) end end
end
local function game_loop()   -- one game loop: the callbacks and async events queued so far (and those they queue)
   for _ = 1, 10 do
      local loops, asyncs = W.loop, W.async
      if #loops == 0 and #asyncs == 0 then return end
      W.loop, W.async = {}, {}
      for _, cb in ipairs(loops) do cb() end
      for _, a in ipairs(asyncs) do bus_trigger(a[1], a[2], unpack(a, 3, a.n)) end
   end
end

-- entities: userdata, as the engine's (a Lua field like entity.uri is nil); a destroyed one raises on use
local STATE = setmetatable({}, { __mode = 'k' })
local function ent(opts)
   opts = opts or {}
   W.next_id = W.next_id + 1
   local st = { id = W.next_id, valid = true, comps = opts.comps or {}, uri = opts.uri or 'test:entity', player = opts.player or 'player_1' }
   local p = newproxy(true)
   local mt = getmetatable(p)
   local methods = {}
   local function live() if not st.valid then error('invalid entity ' .. st.id, 3) end end
   function methods:is_valid() return st.valid end
   function methods:get_id() return st.id end
   function methods:get_uri() live(); return st.uri end
   function methods:get_player_id() return st.player end
   function methods:get_component(n) live(); return st.comps[n] end
   function methods:add_component(n) live(); return st.comps[n] end
   function methods:get(n) live(); return st.comps[n] end
   mt.__index = methods
   mt.__tostring = function() return 'entity ' .. st.id end
   STATE[p] = st
   W.entities[st.id] = p
   return p
end
local function destroy(e)   -- as the engine: pre_destroy (sync) while the entity is still valid, then gone
   local st = STATE[e]
   if not st or not st.valid then return end
   bus_trigger(e, 'radiant:entity:pre_destroy', { entity_id = st.id })
   st.valid = false
   W.entities[st.id] = nil
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, modules = {}, entities = {}, next_id = 100, listeners = {}, loop = {}, async = {},
         gold = 0, completes = 0 }
   _G.stonehearth_expanded_bugfix, _G.aoc, _G.stonehearth_ace = nil, opts.aoc, opts.ace and {} or nil
   local cls = opts.ace and ace_class_library() or class
   _G.class = cls
   _G.__get_current_module_name = function() return 'stonehearth' end
   _G._radiant = {
      csg = { Point2 = function(x, y) return { x = x, y = y } end, Point3 = function(x, y, z) return { x = x, y = y, z = z } end,
              Cube3 = function() return {} end, Region3 = function() return {} end, Color4 = function() return {} end },
      om = { Entity = {} },
      dm = { TraceCategories = auto() },
      math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end },
      sim = { alloc_number_map = function() return {} end, alloc_region3 = function() return {} end },
   }
   _G.radiant = {
      class = function() return radiant_class() end,
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end,
              write = function() end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_a = function() return false end, table_tostring = function() return '{}' end },
      get_realtime = function() return 0 end,
      events = { listen = function(obj, ev, a, b) return bus_listen(obj, ev, a, b, false) end,
                 listen_once = function(obj, ev, a, b) return bus_listen(obj, ev, a, b, true) end,
                 trigger = bus_trigger,
                 trigger_async = function(obj, ev, ...) W.async[#W.async + 1] = { obj, ev, n = select('#', ...) + 2, ... } end },
      on_game_loop_once = function(reason, cb) W.loop[#W.loop + 1] = cb; return { destroy = function() end } end,
      on_game_loop = function() return { destroy = function() end } end,
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
      resources = { get_mod_list = function() local l = { 'stonehearth' }; if opts.ace then l[#l + 1] = 'stonehearth_ace' end
                                                if opts.aoc_listed then l[#l + 1] = 'aoc' end return l end,
                    load_manifest = function(name) return { info = { namespace = name } } end,
                    load_json = function() return auto() end },
      create_datastore = function() return { mark_changed = function() end } end,
      xpcall = function(f) pcall(f) end,
      gamestate = { now = function() return 0 end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
      shallow_copy = function(t) local c = {} for k, v in pairs(t or {}) do c[k] = v end return c end,
      math = { round = function(x) return math.floor(x + 0.5) end },
      assert = function(c, ...) if not c then error(string.format(...), 2) end return c end,
      effects = { run_effect = function() end },
      is_server = true,
   }
   radiant._root_entity = ent({ uri = 'root' })
   _G.require = function(name)
      for _, f in ipairs(FILES) do
         if name == f[3] or 'stonehearth.' .. name == f[3] then return W.modules[f[3]] end
      end
      return auto()
   end
   _G.stonehearth = {
      constants = { item_quality = { bonuses = { net_worth = { [1] = 0, [2] = 0.25, [3] = 0.5, [4] = 1 } } } },
      catalog = { is_material = function() return false end, get_catalog_data = function(_, uri) return { net_worth = 10 } end },
      inventory = { get_inventory = function() return { remove_item = function() end, add_gold = function(_, n) W.gold = W.gold + n end } end },
      ai = { reconsider_entity = function() end },
      town = { get_town = function() return W.town end },
      building = { get_data = function() return { get_world_shape = function() return 'shape' end } end },
   }
   W.town = { place_item_type = function(_, uri, quality, info)
      local g = ent({ uri = uri .. ':ghost' })
      W.ghosts[#W.ghosts + 1] = g
      return g
   end }
   W.ghosts = {}
   for _, f in ipairs(FILES) do
      local src = SRC[f[1]]
      if opts.shift and opts.shift[f[1]] then src = '\n\n\n\n\n\n\n' .. src end
      W.modules[f[3]] = assert(loadstring(src, '@stonehearth/' .. f[2]))()
      if f[1] == 'forms' then   -- radiant entities.lua requires it at its load
         radiant.entities = assert(loadstring(ENTITIES_SRC, '@radiant/modules/entities.lua'))()
      end
   end
   local E = radiant.entities                                        -- the real module; engine-side readers replaced
   E.get_player_id = function(e) return e:get_player_id() end
   E.get_entity = function(id) return W.entities[id] end
   E.exists = function(e) return e ~= nil and e:is_valid() end
   E.destroy_entity = destroy
   if opts.before_mod then opts.before_mod() end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   bus_trigger(radiant, 'radiant:required_loaded')
   if opts.ace then   -- ACE's monkey patch of the node: restore only (its patching runs at required_loaded too)
      local AceNode = assert(loadstring(ACE_FIXTURE_SRC, '@stonehearth_ace/monkey_patches/ace_new_fixture_node.lua'))()
      W.modules['stonehearth.components.building2.plan.nodes.new_fixture_node'].restore = AceNode.restore
   end
   W.loop, W.async = {}, {}
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function mod(key) for _, f in ipairs(FILES) do if f[1] == key then return W.modules[f[3]] end end end
local function loglines() return table.concat(W.log, ' / ') end

-- ---------------------------------------------------------------------------------------------------------------------
-- A ingredient_pack_match
local function tags_of(s) local t = {} for w in s:gmatch('%S+') do t[w] = true end return t end
local function item(uri, materials, root)
   local comps = {}
   if materials then
      local tags = tags_of(materials)
      comps['stonehearth:material'] = { is = function(_, m) for w in m:gmatch('%S+') do if not tags[w] then return false end end return true end }
   end
   if root then comps['stonehearth:iconic_form'] = { get_root_entity = function() return root end } end
   return ent({ uri = uri, comps = comps })
end
local function chair_iconic()
   local root = ent({ uri = 'u:chair', comps = { ['stonehearth:entity_forms'] = {} } })
   return item('u:chair_iconic', 'furniture wood', root)
end
local ROWS = { wood = { material = 'wood resource', count = 2 }, chair = { uri = 'u:chair', count = 1 }, stone = { material = 'stone resource', count = 1 } }
local function names(list)
   local out = {}
   for _, r in ipairs(list._remaining_ingredients) do
      for n, row in pairs(ROWS) do if row == r then out[#out + 1] = n end end
   end
   return table.concat(out, ',')
end
local function pack_run(items)   -- the real orchestrator's pack check-off on a fresh list of the three recipe rows
   local IL, CO = mod('ingredients'), mod('collect')
   local list = IL({ ROWS.wood, ROWS.chair, ROWS.stone })
   local pack = {}
   for _, it in ipairs(items) do pack[it:get_id()] = it end
   local crafter = ent({ comps = { ['stonehearth:crafter'] = { get_crafting_ingredients = function() return pack end } } })
   local o = setmetatable({ _crafter = crafter }, CO)
   o:_check_off_crafter_pack_ingredients(list)
   return names(list)
end
local function stone() return item('u:stone_block', 'stone resource') end
local function check_pack(label, fixed)
   -- the stone block and the packed chair are in the pack: stock crosses off the two wood rows (the first two)
   local got = pack_run({ stone(), chair_iconic() })
   expect(got == (fixed and 'wood,wood' or 'chair,stone'), label .. ': stone + packed chair in the pack -> ' .. got)
   -- one wood item: one wood row (stock: the first row, by chance right)
   got = pack_run({ item('u:log', 'wood resource') })
   expect(got == 'wood,chair,stone', label .. ': one log -> ' .. got)
   -- a destroyed item and an item no row needs
   local dead = stone(); destroy(dead)
   local okr, res = pcall(pack_run, { dead, item('u:apple', 'food') })
   expect(okr and res == (fixed and 'wood,wood,chair,stone' or 'chair,stone'), label .. ': a destroyed item and an apple -> ' .. tostring(res))
   -- the AI's own path: a row table checks off as stock (the first row equal by material or uri)
   local IL = mod('ingredients')
   local list = IL({ ROWS.wood, ROWS.chair, ROWS.stone })
   list:check_off_ingredient(ROWS.wood); list:check_off_ingredient(ROWS.wood)
   list:check_off_ingredient(ROWS.chair); list:check_off_ingredient(ROWS.stone)
   expect(list:completed(), label .. ': the AI path crosses off its rows')
end

check_pack = guard(check_pack)
world()
expect(has('ingredient_pack_match: applied'), 'A: applied by default (' .. loglines() .. ')')
check_pack('A fixed', true)
expect(has('ingredient_pack_match: patched code is running'), 'A: "patched code is running" logged')
world({ config = { ['mods.stonehearth_expanded_bugfix.ingredient_pack_match'] = false } })
check_pack('A stock (off)', false)
world({ ace = true })
expect(has('ingredient_pack_match: applied'), 'A ACE: applied (ACE replaces neither function) (' .. loglines() .. ')')
check_pack('A ACE fixed', true)

-- A random: an independent rule. Every row crossed off has its own pack item that is it; no unused live item is a row left.
local function is_row(it, row)
   if not it:is_valid() then return false end
   if row.uri then
      if it:get_uri() == row.uri then return true end
      local ic = it:get_component('stonehearth:iconic_form')
      if ic and ic:get_root_entity():get_uri() == row.uri then return true end
   end
   if row.material then
      local m = it:get_component('stonehearth:material')
      if m and m:is(row.material) then return true end
   end
   return false
end
local function lcg(seed) local s = seed; return function(a, b) s = (s * 16807) % 2147483647; return a + s % (b - a + 1) end end
local function random_cases(label, fixed)
   local IL = mod('ingredients')
   local DEFS = { { material = 'wood resource' }, { material = 'stone resource' }, { uri = 'u:chair' }, { uri = 'u:log' },
                  { material = 'fiber resource' }, { uri = 'u:chair', material = 'furniture' } }
   local bad, cases = 0, 0
   for seed = 1, 4000 do
      local R = lcg(seed)
      local rows = {}
      for _ = 1, R(1, 4) do local d = DEFS[R(1, #DEFS)]; rows[#rows + 1] = { uri = d.uri, material = d.material, count = R(1, 3) } end
      local list = IL(rows)
      local items = {}
      for _ = 1, R(0, 6) do
         local k = R(1, 6)
         local it
         if k == 1 then it = item('u:log', 'wood resource') elseif k == 2 then it = stone() elseif k == 3 then it = chair_iconic()
         elseif k == 4 then it = item('u:chair', 'furniture wood') elseif k == 5 then it = item('u:rope', 'fiber resource')
         else it = item('u:apple', 'food') end
         if R(1, 8) == 1 then destroy(it) end
         items[#items + 1] = it
      end
      local used = {}
      local ok = true
      for _, it in ipairs(items) do
         local before = {}
         for i, r in ipairs(list._remaining_ingredients) do before[i] = r end
         local okc = pcall(list.check_off_ingredient, list, it)
         if not okc then ok = false break end
         local after = list._remaining_ingredients
         if #after == #before - 1 then
            local gone
            for i = 1, #before do if before[i] ~= after[i] then gone = before[i] break end end
            if not is_row(it, gone) then ok = false end
            used[it] = true
         elseif #after ~= #before then ok = false end
      end
      if ok then
         for _, it in ipairs(items) do
            if not used[it] then
               for _, r in ipairs(list._remaining_ingredients) do if is_row(it, r) then ok = false end end
            end
         end
      end
      cases = cases + 1
      if not ok then bad = bad + 1 end
   end
   if fixed then
      expect(bad == 0, label .. ': ' .. bad .. ' of ' .. cases .. ' random lists x packs break the rule')
   else
      expect(bad > cases / 4, label .. ': stock breaks the rule in ' .. bad .. ' of ' .. cases .. ' (the bug)')
   end
   return bad, cases
end
world()
local bad_f, n_f = random_cases('A random fixed', true)
world({ config = { ['mods.stonehearth_expanded_bugfix.ingredient_pack_match'] = false } })
local bad_s = random_cases('A random stock', false)
print(string.format('A done: random %d cases, fixed %d break the rule, stock %d', n_f, bad_f, bad_s))

-- ---------------------------------------------------------------------------------------------------------------------
-- B fixture_ghost_cancel
local FIXTURE = 'stonehearth:build2:fixture'
local function fixture(uri)
   local c = { uri = uri }
   function c:get_uri() return self.uri end
   function c:get_quality() return 1 end
   function c:get_placement_info() return { owner_bid = -1 } end
   function c:get_bid() return 7 end
   function c:set_waiting_ghost_id(id) self.waiting = id end
   function c:get_waiting_ghost_id() return self.waiting end
   function c:set_entity_placed(e) self.placed = e end
   return ent({ uri = 'fixture:' .. uri, comps = { [FIXTURE] = c } })
end
local function new_node(n)
   local NFN = mod('fixture_node')
   local building = ent({ uri = 'building' })
   local node = NFN(building)
   local fx = {}
   for i = 1, n do fx[i] = fixture('u:f' .. i); node:add_fixture(i, fx[i]) end
   bus_listen(node, 'stonehearth:build2:plan:node_complete', function() W.completes = W.completes + 1 end, nil, false)
   return node, fx
end
local function ghost_of(f) return W.entities[f:get(FIXTURE):get_waiting_ghost_id()] end
local function place(f)   -- as place_carrying_on_structure_adjacent_action.lua:108-115
   local g = ghost_of(f)
   local placed = ent({ uri = f:get(FIXTURE):get_uri() })
   bus_trigger(g, 'stonehearth:item_placed_on_structure', { ghost_id = g:get_id(), placed_item = placed })
   destroy(g)
end
local function waiting(node) return radiant.size(node._fixtures) end
local function check_fixture(label, fixed, ace)
   -- 1. three fixtures: one placed, one cancelled, one placed: complete once (stock: never)
   W.completes = 0
   local node, fx = new_node(3)
   node:start()
   place(fx[1]); game_loop()
   expect(waiting(node) == 2 and W.completes == 0, label .. ': one placed, two wait')
   destroy(ghost_of(fx[2])); game_loop()
   expect(waiting(node) == (fixed and 1 or 2), label .. ': a cancelled ghost ' .. (fixed and 'is let go' or 'still waits (the bug)'))
   place(fx[3]); game_loop()
   expect(W.completes == (fixed and 1 or 0), label .. ': the step completes ' .. (fixed and 'once' or 'never') .. ' (' .. W.completes .. ')')
   expect(fx[1]:get(FIXTURE).placed ~= nil and fx[3]:get(FIXTURE).placed ~= nil and fx[2]:get(FIXTURE).placed == nil, label .. ': placed entities set')
   -- 2. all cancelled: complete once
   W.completes = 0
   node, fx = new_node(2)
   node:start()
   destroy(ghost_of(fx[1])); destroy(ghost_of(fx[2])); game_loop(); game_loop()
   expect(W.completes == (fixed and 1 or 0) and waiting(node) == (fixed and 0 or 2), label .. ': both cancelled -> complete ' .. W.completes)
   -- 3. pause (destroys the ghosts) and unpause in the same tick: nothing let go; then all placed: complete once
   W.completes = 0
   node, fx = new_node(3)
   node:start()
   node:set_paused(true)
   node:set_paused(false)
   game_loop()
   expect(waiting(node) == 3 and W.completes == 0, label .. ': pause + unpause keeps every fixture (' .. waiting(node) .. ')')
   for i = 1, 3 do place(fx[i]) end
   game_loop()
   expect(W.completes == 1 and waiting(node) == 0, label .. ': after the pause all placed: complete once (' .. W.completes .. ')')
   -- 4. pause over a game loop: kept; unpause; a cancel then lets go
   W.completes = 0
   node, fx = new_node(2)
   node:start()
   node:set_paused(true); game_loop()
   expect(waiting(node) == 2 and W.completes == 0, label .. ': a paused step keeps its fixtures')
   node:set_paused(false); game_loop()
   destroy(ghost_of(fx[1])); game_loop()
   place(fx[2]); game_loop()
   expect(W.completes == (fixed and 1 or 0), label .. ': after a pause a cancel is let go (' .. W.completes .. ')')
   -- 5. the node's own destroy: no completion, no error
   W.completes = 0
   node, fx = new_node(2)
   node:start()
   local okd, errd = pcall(function() node:destroy(); game_loop() end)
   expect(okd and W.completes == 0, label .. ': the node\'s destroy lets nothing complete (' .. tostring(errd) .. ')')
   -- 6. after a load: restore (stock's, or ACE's in ACE games) with live ghosts, then a cancel
   W.completes = 0
   node, fx = new_node(2)
   for i = 1, 2 do local g = ent({ uri = 'ghost' }); fx[i]:get(FIXTURE):set_waiting_ghost_id(g:get_id()) end
   if ace then node:restore(true, false) else node:restore(true) end
   game_loop()
   destroy(ghost_of(fx[1])); game_loop()
   place(fx[2]); game_loop()
   expect(W.completes == (fixed and 1 or 0), label .. ': after a load (' .. (ace and 'ACE' or 'stock') .. ' restore) a cancel is let go (' .. W.completes .. ')')
   -- 7. a placement's ghost destroy is not a cancel: placing all completes exactly once
   W.completes = 0
   node, fx = new_node(4)
   node:start()
   for i = 1, 4 do place(fx[i]) end
   game_loop(); game_loop()
   expect(W.completes == 1, label .. ': four placed: complete exactly once (' .. W.completes .. ')')
end
check_fixture = guard(check_fixture)
world()
expect(has('fixture_ghost_cancel: applied'), 'B: applied by default (' .. loglines() .. ')')
check_fixture('B fixed', true, false)
expect(has('fixture_ghost_cancel: patched code is running'), 'B: "patched code is running" logged')
world({ config = { ['mods.stonehearth_expanded_bugfix.fixture_ghost_cancel'] = false } })
check_fixture('B stock (off)', false, false)
world({ ace = true })
expect(has('fixture_ghost_cancel: applied'), 'B ACE: applied (ACE replaces only restore) (' .. loglines() .. ')')
check_fixture('B ACE fixed', true, true)
world({ ace = true, config = { ['mods.stonehearth_expanded_bugfix.fixture_ghost_cancel'] = false } })
check_fixture('B ACE stock (off)', false, true)
print('B done')

-- ---------------------------------------------------------------------------------------------------------------------
-- C sales_shelf_root_quality
local function shelf_sale(items)
   local PMS = mod('stall')
   local map = {}
   for _, it in ipairs(items) do map[it:get_id()] = it end
   local stall = ent({ comps = { ['stonehearth:storage'] = { get_items = function() return map end } } })
   local o = setmetatable({ _entity = stall }, PMS)
   W.gold = 0
   local ok = o:sell_next_items(10)
   return ok, W.gold
end
local function q(n) return { get_quality = function() return n end } end
local function check_shelf(label, fixed)
   local root = ent({ uri = 'u:chair', comps = { ['stonehearth:entity_forms'] = {}, ['stonehearth:item_quality'] = q(3) } })
   local packed = ent({ uri = 'u:chair_iconic', comps = { ['stonehearth:iconic_form'] = { get_root_entity = function() return root end } } })
   local ok, gold = shelf_sale({ packed })
   expect(ok and gold == (fixed and 15 or 10), label .. ': a packed masterwork chair sells for ' .. gold)
   ok, gold = shelf_sale({ ent({ uri = 'u:plain', comps = { ['stonehearth:item_quality'] = q(2) } }) })
   expect(ok and gold == 13, label .. ': a plain fine item sells for ' .. gold .. ' (as stock)')
   local low_root = ent({ uri = 'u:t', comps = { ['stonehearth:entity_forms'] = {}, ['stonehearth:item_quality'] = q(1) } })
   local own = ent({ uri = 'u:t_iconic', comps = { ['stonehearth:iconic_form'] = { get_root_entity = function() return low_root end },
                                                   ['stonehearth:item_quality'] = q(3) } })
   ok, gold = shelf_sale({ own })
   expect(ok and gold == 15, label .. ': never lower than the item\'s own quality (' .. gold .. ')')
   expect(shelf_sale({}) == false, label .. ': an empty shelf sells nothing')
end
check_shelf = guard(check_shelf)
world()
expect(has('sales_shelf_root_quality: applied'), 'C: applied by default (' .. loglines() .. ')')
check_shelf('C fixed', true)
expect(has('sales_shelf_root_quality: patched code is running'), 'C: "patched code is running" logged')
world({ config = { ['mods.stonehearth_expanded_bugfix.sales_shelf_root_quality'] = false } })
check_shelf('C stock (off)', false)
world({ ace = true })
expect(has('sales_shelf_root_quality: NOT applied (ACE is installed (ACE replaces PlayerMarketStall:sell_next_items; the ACE half is stonehearth_expanded_ace PATCH 158))'),
       'C ACE: stands down (' .. loglines() .. ')')
expect(debug.getinfo(mod('stall').sell_next_items, 'S').source == '@stonehearth/' .. FILES[5][2], 'C ACE: stock function untouched')
print('C done')

-- ---------------------------------------------------------------------------------------------------------------------
-- Z switches, spans, AOC
for _, name in ipairs({ 'ingredient_pack_match', 'fixture_ghost_cancel', 'sales_shelf_root_quality' }) do
   world({ config = { ['mods.stonehearth_expanded_bugfix.' .. name] = false } })
   expect(has(name .. ': NOT applied (off (mods.stonehearth_expanded_bugfix.' .. name .. ' = false; default true))'), 'Z: ' .. name .. ' off')
   world({ aoc = {} })
   -- aoc-best-of(-2): ours runs with AOC in every case (fixture_ghost_cancel applies at file load, before AOC can
   -- install, and AOC's V-1516 then skips as a whole; AOC's V-1342 / V-1349 are not in the slot here)
   expect(has(name .. ': applied') and not has(name .. ': NOT applied'), 'Z: ' .. name .. ' AOC: applied')
end
world({ aoc_listed = true })
expect(has('fixture_ghost_cancel: applied') and not has('fixture_ghost_cancel: NOT applied'), 'Z: fixture_ghost_cancel with AOC in the mod list at load: applied')
world({ shift = { ingredients = true } })
expect(has('ingredient_pack_match: NOT applied (IngredientList:check_off_ingredient is not the stock one (stonehearth/components/workshop/ingredient_list.lua:43-50; saw stonehearth/components/workshop/ingredient_list.lua:50-57))'),
       'Z: ingredient_list moved (' .. loglines() .. ')')
world({ shift = { fixture_node = true } })
expect(has('fixture_ghost_cancel: NOT applied (NewFixtureNode:_create_listener is not the stock one (stonehearth/components/building2/plan/nodes/new_fixture_node.lua:93-95'),
       'Z: new_fixture_node moved')
world({ before_mod = function() local NFN = mod('fixture_node'); NFN._on_item_placed = assert(loadstring('return function() end', '@other/x.lua'))() end })
expect(has('fixture_ghost_cancel: NOT applied (NewFixtureNode:_on_item_placed is not the stock one'), 'Z: _on_item_placed replaced')
world({ shift = { stall = true } })
expect(has('sales_shelf_root_quality: NOT applied (PlayerMarketStall:sell_next_items is not the stock one (stonehearth/components/player_market_stall/player_market_stall_component.lua:93-127'),
       'Z: market stall moved')
world()
local IL, NFN, PMS = mod('ingredients'), mod('fixture_node'), mod('stall')
for _, fn in ipairs({ IL.check_off_ingredient, NFN._create_listener, PMS.sell_next_items }) do
   expect(debug.getinfo(fn, 'S').source == '@stonehearth/stonehearth_expanded/bugfix_server.lua', 'Z: replaced by the mod')
end
for _, l in ipairs(W.log) do
   if l:find('NOT applied (error', 1, true) and (l:find('ingredient_pack_match', 1, true) or l:find('fixture_ghost_cancel', 1, true) or l:find('sales_shelf_root_quality', 1, true)) then
      expect(false, 'Z: error line ' .. l)
   end
end

print(string.format('%s: stock_aoc0991_behaviour_test, %d failures%s', fails == 0 and 'PASS' or 'FAIL', fails,
      MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
if fails > 0 then os.exit(1) end
