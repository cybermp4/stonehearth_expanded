-- Offline test for stonehearth_expanded_aifix mob_reuse (exact; 1.1 item 26 round 2, docs\lua_update_item26_round2.md).
-- Runs stock's REAL radiant entities.lua get_world_location / get_world_grid_location / exists_in_world (their own text
-- at their own lines) next to the fixed ones, on a fake engine shaped like luabind: every engine object is a userdata,
-- all of them share ONE metatable (luabind 0.9's instance metatable) and find their class's members through it; every
-- push makes a new userdata (so one entity has many Entity objects); a component object holds a weak reference
-- (calling it after its component is freed raises); get_component on a destroyed entity answers nil.
--  A  off by default (until its in-game verify run) and with false, applied with true; the other mod; functions that are not stock's (e.g. ln_probe's wrappers): only the pet
--     scan part; no root entity yet: stock answers until it exists
--  B  random worlds: entities created, moved (nil / NaN / fractional locations), destroyed (their components freed),
--     re-pushed, given a mob later; asked through many Entity objects, and with values that are no valid Entity: another
--     class with the same method names (its answers change on every call), a userdata with another metatable whose
--     is_valid IS Entity's, a userdata without a metatable, a table entity, nil, a number, a string. Every answer (or
--     error text) equals stock's; fewer component lookups and engine objects; counters add up
--  C  the kept objects are weak: they do not keep an Entity object alive
--  D  outside the exactness argument (a mob component removed, freed or kept alive by the engine): without verify the
--     dependency shows; verify = true finds both cases and answers as stock
-- Usage: luarun.exe <lua dll> mob_reuse_test.lua <stock radiant/modules/entities.lua> <stonehearth_expanded_aifix_server.lua>
--        [seeds] [mutation]
--   mutations (each must FAIL): no_valid_check, no_meta_check, no_class_check, grid_reads_loc, verify_returns_got
local ENT_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS = tonumber(arg[3] or '') or 40
local MUTATION = (arg[4] ~= nil and arg[4] ~= '' and arg[4] ~= '-') and arg[4] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local ENT_SRC, MOD_SRC = read(ENT_PATH), read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   assert(not MOD_SRC:find(from, e + 1, true), 'mutation anchor not unique: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   no_valid_check = { "if mr_is_valid(entity) then                   -- a kept key is an Entity userdata (checked when it was kept)",
                      "if true then" },
   no_meta_check = { "and getmetatable(entity) == mr_meta\n", "\n" },
   no_class_check = { "and entity.is_valid == mr_is_valid and mr_is_valid(entity) == true", "and mr_is_valid(entity) == true" },
   grid_reads_loc = { "            return mob:get_world_grid_location()\n         end\n         cache[entity] = nil\n",
                      "            return mob:get_world_location()\n         end\n         cache[entity] = nil\n" },
   verify_returns_got = { "      return got\n   end\n   MR.mismatches = MR.mismatches + 1", "      return got\n   end\n   if okg then return got end\n   MR.mismatches = MR.mismatches + 1" },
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
   function r.real() return r.next() / 2147483647 end
   return r
end

-- stock entities.lua: exists_in_world (87-89), get_world_location (367-370), get_world_grid_location (373-376)
local function entities_module()
   local lines = {}
   for l in (ENT_SRC .. '\n'):gmatch('(.-)\n') do lines[#lines + 1] = l end
   assert(lines[87]:find('^function entities.exists_in_world') and lines[367]:find('^function entities.get_world_location')
          and lines[373]:find('^function entities.get_world_grid_location'), 'entities.lua lines moved')
   local out = {}
   for i = 1, 376 do out[i] = '' end
   out[1] = 'local entities = ...'
   for _, r in ipairs({ { 87, 89 }, { 367, 370 }, { 373, 376 } }) do
      for i = r[1], r[2] do out[i] = lines[i] end
   end
   out[377] = 'return entities'
   local E = {}
   assert(loadstring(table.concat(out, '\n'), '@radiant/modules/entities.lua'))(E)
   return E
end

-- the fake engine (luabind-shaped) --------------------------------------------------------------------------------------
local W = { births = 0, lookups = 0 }
local PROTO = newproxy(true)
local LB = getmetatable(PROTO)                      -- the one instance metatable
local CLS = setmetatable({}, { __mode = 'k' })      -- object -> class (luabind: the object's class_rep)
local OBJ = setmetatable({}, { __mode = 'k' })      -- object -> the C++ object it refers to
LB.__index = function(u, k)
   local c = CLS[u]
   local v = c[k]
   if v ~= nil then return v end
   local p = c.__props
   if p and p[k] then return p[k](OBJ[u]) end
   return nil                                       -- luabind: an unknown member is nil
end
local function push(cls, o)
   W.births = W.births + 1
   local u = newproxy(PROTO)
   CLS[u], OBJ[u] = cls, o
   return u
end

local Point3 = { __props = { x = function(o) return o.x end, y = function(o) return o.y end, z = function(o) return o.z end } }
local function point(x, y, z) return push(Point3, { x = x, y = y, z = z }) end
local Mob = {}
local function mob_object(m)
   if m.freed then error('component reference expired', 0) end        -- the weak reference of a freed component
   return m
end
function Mob.get_world_location(u)
   local m = mob_object(OBJ[u])
   local l = m.loc
   return l and point(l[1], l[2], l[3]) or nil
end
function Mob.get_world_grid_location(u)
   local m = mob_object(OBJ[u])
   local l = m.loc
   return l and point(math.floor(l[1] + 0.5), math.floor(l[2] + 0.5), math.floor(l[3] + 0.5)) or nil
end
local Entity = {}
function Entity.is_valid(u) return OBJ[u].alive == true end
function Entity.get_id(u) return OBJ[u].id end
function Entity.get_component(u, name)
   W.lookups = W.lookups + 1
   local e = OBJ[u]
   if not e.alive then return nil end                                  -- radiant::om::Entity::get_component: nil
   local c = e.comps[name]
   return c and push(Mob, c) or nil                                    -- a new object per push
end
function Entity.add_component(u, name)
   local e = OBJ[u]
   if not e.alive then return nil end
   if not e.comps[name] then e.comps[name] = { loc = nil } end
   return push(Mob, e.comps[name])
end
-- another class with the same member names: its component object is a new one with every question (W.epoch), so a
-- kept one would answer an old location. Its object answers Entity.is_valid with true, as a valid entity would.
W.epoch = 0
local Other = {}
function Other.is_valid(u) return true end
function Other.get_component(u, name)
   return push(Mob, { loc = { OBJ[u].base + W.epoch, 0, 0 } })
end
-- a userdata with ANOTHER metatable whose is_valid is Entity's own function
local function foreign(base)
   local u = newproxy(true)
   getmetatable(u).__index = function(_, k)
      if k == 'is_valid' then return Entity.is_valid end
      if k == 'get_component' then return function() return push(Mob, { loc = { base + W.epoch, 1, 1 } }) end end
   end
   OBJ[u] = { alive = true }
   return u
end

local next_id = 0
local function new_entity(r, with_mob)
   next_id = next_id + 1
   local e = { id = next_id, alive = true, comps = {}, objs = {} }
   if with_mob then e.comps.mob = { loc = { r.int(-50, 50), r.int(0, 9), r.int(-50, 50) } } end
   return e
end
local function entity_object(e)                                      -- a push: a new Entity object
   local u = push(Entity, e)
   e.objs[#e.objs + 1] = u
   return u
end
local function destroy(e)
   e.alive = false
   for _, c in pairs(e.comps) do c.freed = true end                   -- the C++ components go with the entity
end

local ON = { mob_reuse = true }                                 -- off by default until its in-game verify run
local nolog = setmetatable({}, { __index = function() return function() end end })
local function new_env(cfg, opts)
   opts = opts or {}
   W.log = {}
   local E = entities_module()
   if opts.wrapped then
      local f, g = E.get_world_location, E.get_world_grid_location
      E.get_world_location = function(e) return f(e) end
      E.get_world_grid_location = function(e) return g(e) end
   end
   local root = { id = 1, alive = true, comps = { mob = { loc = { 0, 0, 0 } } }, objs = {} }
   _G.radiant = {
      entities = E,
      _root_entity = not opts.no_root and push(Entity, root) or nil,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d)
                  local v = cfg and cfg[k:gsub('^mods%.stonehearth_expanded_aifix%.', '')]
                  if v == nil then return d end
                  return v
               end },
      events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 trigger_async = function() end, trigger = function() end },
      mods = { require = function(name) error('not stubbed ' .. name) end, load_script = function(p) error('not stubbed ' .. p) end },
   }
   _G.stonehearth_expanded_aifix = nil
   _G.aoc = opts.other_mod and {} or nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
   return E, stonehearth_expanded_aifix, root
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

local function enc(ok, v)
   if not ok then return 'error: ' .. tostring(v) end
   if v == nil then return 'nil' end
   if type(v) == 'boolean' then return tostring(v) end
   local o = OBJ[v]
   if CLS[v] ~= Point3 then return 'not a point: ' .. type(v) end
   local function n(x) if x ~= x then return 'nan' end return string.format('%.17g', x) end
   return n(o.x) .. ',' .. n(o.y) .. ',' .. n(o.z)
end
local Ref = entities_module()                                       -- stock, untouched
local FNS = { 'get_world_location', 'get_world_grid_location', 'exists_in_world' }
local function compare(E, fname, v)
   local ok1, r1 = pcall(E[fname], v)
   local ok2, r2 = pcall(Ref[fname], v)
   return enc(ok1, r1) == enc(ok2, r2), enc(ok1, r1) .. ' / ' .. enc(ok2, r2)
end

-- A ----------------------------------------------------------------------------------------------------------------------
do
   local E, MOD = new_env(ON)
   expect(has('mob_reuse: applied') and E.get_world_location ~= Ref.get_world_location, 'A: applied with mob_reuse = true')
   for _, cfg in ipairs({ {}, { mob_reuse = false } }) do
      E = new_env(cfg)
      expect(has('mob_reuse: NOT applied (off (on: mods.stonehearth_expanded_aifix.mob_reuse = true))')
             and stonehearth_expanded_aifix._mob_reuse.cache == nil, 'A: off (by default until its in-game verify run, and with false)')
   end
   E = new_env(ON, { other_mod = true })
   expect(has('mob_reuse: applied') and stonehearth_expanded_aifix._mob_reuse.cache ~= nil, 'A: the other mod: applied when on (the other mod has no fix of this; best-of)')
   local E2 = new_env(ON, { wrapped = true })
   expect(has('only the pet scan reuses mob objects') and has('mob_reuse: applied') and stonehearth_expanded_aifix._mob_reuse.cache ~= nil,
          'A: functions not stock\'s: only the pet scan part')
   -- no root entity yet: stock answers (counted), reuse once it exists
   local E3, M3, root = new_env(ON, { no_root = true })
   local r = rng_new(5)
   local e = new_entity(r, true)
   local u = entity_object(e)
   local ok = true
   for i = 1, 3 do ok = ok and compare(E3, 'get_world_location', u) end
   expect(ok and M3._mob_reuse.counts().stock_calls == 3 and M3._mob_reuse.counts().kept == 0, 'A: no root entity: stock')
   radiant._root_entity = push(Entity, { id = 1, alive = true, comps = {} })
   for i = 1, 3 do ok = ok and compare(E3, 'get_world_location', u) end
   local c = M3._mob_reuse.counts()
   expect(ok and c.kept == 1 and c.hits == 2 and has('mob_reuse: patched code is running'), 'A: root entity later: reused')
end
print('A ok')

-- B: random worlds -------------------------------------------------------------------------------------------------------
local totals = { calls = 0, lookups_fix = 0, lookups_stock = 0, births_fix = 0, births_stock = 0 }
for seed = 1, SEEDS do
   local r = rng_new(seed * 7919)
   local E, MOD = new_env(ON)
   local ents, values = {}, {}
   for i = 1, r.int(3, 25) do ents[#ents + 1] = new_entity(r, r.int(1, 6) > 1) end
   local others = {}
   for i = 1, 3 do others[i] = push(Other, { base = i * 100, alive = true }) end
   local foreigns = { foreign(1000), foreign(2000) }
   local plain = newproxy(false)
   local table_entity = { get_component = function() return push(Mob, { loc = { 5000 + W.epoch, 0, 0 } }) end, is_valid = Entity.is_valid, alive = true }
   local function pick_value()
      local k = r.int(1, 100)
      if k <= 80 and #ents > 0 then
         local e = ents[r.int(1, #ents)]
         if #e.objs == 0 or r.int(1, 6) == 1 then return entity_object(e) end   -- a fresh push now and then
         return e.objs[r.int(1, #e.objs)]
      elseif k <= 85 then return others[r.int(1, #others)]
      elseif k <= 89 then return foreigns[r.int(1, #foreigns)]
      elseif k <= 91 then return plain
      elseif k <= 94 then return table_entity
      elseif k <= 96 then return nil
      elseif k <= 98 then return 42
      else return 'entity' end
   end
   local bad = 0
   local steps = r.int(150, 600)
   for step = 1, steps do
      local op = r.int(1, 12)
      local e = #ents > 0 and ents[r.int(1, #ents)] or nil
      if op <= 4 and e and e.comps.mob then
         local k = r.int(1, 12)
         e.comps.mob.loc = (k == 1) and nil or (k == 2) and { 0 / 0, 1, 2 } or (k <= 5) and { r.real() * 99 - 50, r.real() * 9, r.real() * 99 - 50 }
                           or { r.int(-50, 50), r.int(0, 9), r.int(-50, 50) }
      elseif op == 5 and e then destroy(e)
      elseif op == 6 then ents[#ents + 1] = new_entity(r, r.int(1, 4) > 1)
      elseif op == 7 and e and e.alive and not e.comps.mob then e.comps.mob = { loc = { r.int(-9, 9), 0, r.int(-9, 9) } }   -- add_component('mob') later
      elseif op == 8 and e then e.objs = {}                                        -- its old objects dropped (collectable)
      end
      for k = 1, r.int(1, 6) do
         W.epoch = W.epoch + 1
         local v = pick_value()
         local fname = FNS[r.int(1, #FNS)]
         local l0, b0 = W.lookups, W.births
         local ok1, r1 = pcall(E[fname], v)
         local l1, b1 = W.lookups, W.births
         local ok2, r2 = pcall(Ref[fname], v)
         totals.lookups_fix = totals.lookups_fix + (l1 - l0)
         totals.lookups_stock = totals.lookups_stock + (W.lookups - l1)
         totals.births_fix = totals.births_fix + (b1 - b0)
         totals.births_stock = totals.births_stock + (W.births - b1)
         totals.calls = totals.calls + 1
         if enc(ok1, r1) ~= enc(ok2, r2) then
            bad = bad + 1
            if bad <= 3 then print(string.format('  seed %d step %d %s(%s): fix %s, stock %s', seed, step, fname, tostring(v), enc(ok1, r1), enc(ok2, r2))) end
         end
      end
      if step % 97 == 0 then collectgarbage() end
   end
   expect(bad == 0, string.format('B seed %d: every answer equal (%d differ)', seed, bad))
   local c = MOD._mob_reuse.counts()
   expect(c.calls == c.hits + c.kept + c.no_mob + c.stock_calls, string.format('B seed %d: counters add up (%d = %d + %d + %d + %d)',
          seed, c.calls, c.hits, c.kept, c.no_mob, c.stock_calls))
   expect(c.hits > 0 and c.kept > 0 and c.stock_calls > 0, string.format('B seed %d: coverage (hits %d, kept %d, stock %d, gone %d)', seed, c.hits, c.kept, c.stock_calls, c.gone))
   if seed == 1 then expect(c.gone > 0, 'B: a kept entity found destroyed') end
end
expect(totals.lookups_fix < totals.lookups_stock * 0.8, string.format('B: component lookups fix %d vs stock %d', totals.lookups_fix, totals.lookups_stock))
print(string.format('B ok: %d seeds, %d calls equal; component lookups fix %d vs stock %d, engine objects %d vs %d',
      SEEDS, totals.calls, totals.lookups_fix, totals.lookups_stock, totals.births_fix, totals.births_stock))

-- C: weak -----------------------------------------------------------------------------------------------------------------
do
   local E, MOD = new_env(ON)
   local r = rng_new(99)
   local gone_flags = setmetatable({}, { __mode = 'k' })
   for i = 1, 200 do
      local e = new_entity(r, true)
      local u = push(Entity, e)
      gone_flags[u] = true
      E.get_world_location(u)
   end
   local n0 = 0
   for _ in pairs(MOD._mob_reuse.cache) do n0 = n0 + 1 end
   collectgarbage(); collectgarbage()
   local n1, n2 = 0, 0
   for _ in pairs(MOD._mob_reuse.cache) do n1 = n1 + 1 end
   for _ in pairs(gone_flags) do n2 = n2 + 1 end
   expect(n0 >= 200 and n1 == 0 and n2 == 0, string.format('C: kept objects are weak (%d kept, %d after GC, %d Entity objects alive)', n0, n1, n2))
end
print('C ok')

-- D: outside the argument; verify ------------------------------------------------------------------------------------------
do
   for _, v in ipairs({ false, true }) do
      for _, freed in ipairs({ true, false }) do
         local E, MOD = new_env({ mob_reuse = true, verify = v })
         local r = rng_new(3)
         local e = new_entity(r, true)
         local u = entity_object(e)
         expect(compare(E, 'get_world_location', u) and compare(E, 'get_world_grid_location', u), 'D: before')
         -- the mob removed (nothing in stock, ACE or the Workshop does this) and a new one added
         e.comps.mob.freed = freed
         if not freed then e.comps.mob.loc = { 99, 9, 99 } end              -- a stale component kept alive elsewhere
         e.comps.mob = { loc = { 1, 2, 3 } }
         local ok1 = compare(E, 'get_world_location', u)
         local ok2 = compare(E, 'get_world_grid_location', u)
         if v then
            expect(ok1 and ok2 and MOD._mob_reuse.mismatches == 2 and has('mob_reuse: VERIFY mismatch'),
                   'D: verify finds it and answers as stock (' .. (freed and 'freed' or 'kept alive') .. ')')
         else
            expect(not ok1 and not ok2, 'D: without verify the dependency shows (' .. (freed and 'freed' or 'kept alive') .. ')')
         end
      end
   end
   -- verify with nothing outside the argument: 0 mismatches
   local E, MOD = new_env({ mob_reuse = true, verify = true })
   local r = rng_new(11)
   local ok = true
   local ents = {}
   for i = 1, 20 do ents[i] = new_entity(r, true); entity_object(ents[i]) end
   for i = 1, 500 do
      local e = ents[r.int(1, #ents)]
      if r.int(1, 3) == 1 then e.comps.mob.loc = { r.real() * 40, r.int(0, 3), r.real() * 40 } end
      if r.int(1, 50) == 1 then destroy(e) end
      ok = ok and compare(E, FNS[r.int(1, 3)], e.objs[1])
   end
   expect(ok and MOD._mob_reuse.mismatches == 0 and MOD._mob_reuse.counts().hits > 100, 'D: verify, nothing outside: 0 mismatches')
end
print('D ok')

if fails > 0 then
   print(string.format('FAILED (%d failures, %d checks passed)', fails, passes))
   os.exit(1)
end
print(string.format('PASS (0 failures, %d checks)', passes))
