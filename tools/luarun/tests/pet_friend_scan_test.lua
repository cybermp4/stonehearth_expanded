-- Offline test for stonehearth_expanded_aifix pet_friend_scan (exact; scaling study 2026-11-22). Runs the REAL stock
-- pet_lib.get_friends_nearby next to the fixed one in a fake town and compares every answer: the same friends, in the
-- same order, the same count (or the same error). The suspended check is the REAL radiant entities.lua code (its two
-- functions at their own lines) and the REAL BuffsComponent (stock alone with stock's class library, and stock + ACE
-- 0.9.6.21b's ace_buffs_component mixed in with ACE's class library, as in the game).
--  A. stand-downs: the other mod, the switch off, a moved pet_lib function, radiant.entities not stock's; at the first call: a
--     moved has_buff, unknown buff writers
--  B. stock class, a random town (citizens of three players, two friendly; moves, nil and NaN locations, suspended
--     buff on / off / stacked, other buffs, buffs component removed / added, citizens destroyed (left in the list) and
--     added, the pet moved, friendly players changed): every answer equal; fewer has_buff calls
--  C. the same with ACE mixed in (ACE's class library keeps destroy as __user_destroy), plus ACE's add_buff that counts
--     a buff whose controller destroyed itself, then the component removed
--  D. a writer that raises after a think inside it (busy: nothing remembered there)
--  E. another mod replaces add_buff after the fix wrapped it: the fix stands down, answers stay stock's
--  F. verify mode: a write past the writers (outside the exactness argument) is found and answered as stock; without
--     verify the same write shows the memory's dependency (one expected stale answer)
--  G. check_if_busy goes to stock; invalid citizens: the same error (engine raising) or the same skip
--  I. (1.1 item 26 round 2) the citizen loop's mob_reuse and pet_dist_sq (both off by default until their in-game
--     verify run; switched on here): B / C again with engine-shaped citizens (userdata
--     sharing one metatable, as luabind's objects do; mob objects kept per citizen object), with "ghost" citizens of
--     another class whose mob answers change (never kept), with pet_dist_sq off and with mob_reuse off; citizens placed
--     at exactly the range (the > test); verify finds a changed mob and a distance_to_squared that differs
-- Usage: luarun.exe <lua dll> pet_friend_scan_test.lua <stock pet_lib.lua> <stock radiant/modules/entities.lua>
--        <stock buffs_component.lua> <ACE monkey_patches/ace_buffs_component.lua> <stock radiant/lib/unclasslib.lua>
--        <ACE radiant/lib/unclasslib.lua> <stonehearth_expanded_aifix_server.lua> [mutation]
--   mutations (each must FAIL): pet_ge, pet_keep_any, pet_dist_self, pet_dist_verify_keep
local PET_PATH, ENT_PATH, BUFFS_PATH, ACE_BUFFS_PATH, UCL_PATH, ACE_UCL_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
local MUTATION = (arg[8] ~= nil and arg[8] ~= '' and arg[8] ~= '-') and arg[8] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PET_SRC, ENT_SRC, BUFFS_SRC, ACE_BUFFS_SRC = read(PET_PATH), read(ENT_PATH), read(BUFFS_PATH), read(ACE_BUFFS_PATH)
local UCL_SRC, ACE_UCL_SRC, MOD_SRC = read(UCL_PATH), read(ACE_UCL_PATH), read(MOD_PATH)
local MUTATIONS = {
   pet_ge = { "if not (distance_squared > range_squared) then", "if distance_squared < range_squared then" },
   pet_keep_any = { "if mob and MR.valid_entity(citizen) then", "if mob then" },
   pet_dist_self = { "distance_squared = distance_to_squared(pet_location, citizen_location)", "distance_squared = distance_to_squared(pet_location, pet_location)" },
   pet_dist_verify_keep = { "                           distance_squared = want\n", "" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   local s, e = MOD_SRC:find(m[1], 1, true)
   assert(s, 'mutation did not apply: ' .. m[1])
   assert(not MOD_SRC:find(m[1], e + 1, true), 'mutation anchor not unique: ' .. m[1])
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. m[2] .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local SUSP = 'stonehearth:buffs:hidden:suspended'

local fails = {}
local function expect(c, m) if not c then fails[#fails + 1] = m; print('FAIL ' .. m) end end

-- entities.lua: stock's is_entity_suspended (93-95) and has_buff (824-831), their own text at their own lines
local function entities_module()
   local lines = {}
   for l in (ENT_SRC .. '\n'):gmatch('(.-)\n') do lines[#lines + 1] = l end
   assert(lines[93]:find('^function entities.is_entity_suspended') and lines[824]:find('^function entities.has_buff'), 'entities.lua lines moved')
   local out = {}
   for i = 1, 831 do out[i] = '' end
   out[1] = 'local entities = ...'
   for i = 93, 95 do out[i] = lines[i] end
   for i = 824, 831 do out[i] = lines[i] end
   out[832] = 'return entities'
   local E = {}
   assert(loadstring(table.concat(out, '\n'), '@radiant/modules/entities.lua'))(E)
   return E
end

-- the fake engine -------------------------------------------------------------------------------------------------------
local W = {}
local P3 = {}
P3.__index = P3
local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
-- the engine's operations, in its order (stonehearthd.dll 0x1809b3df0 __sub, 0x1809a2dd0 length_squared, 0x1809a44c0
-- distance_to_squared: x*x + 0.0 + y*y + z*z)
P3.__sub = function(a, b) return P(a.x - b.x, a.y - b.y, a.z - b.z) end
function P3:length_squared() return self.x * self.x + 0.0 + self.y * self.y + self.z * self.z end
function P3:distance_to_squared(o)
   return (self.x - o.x) * (self.x - o.x) + 0.0 + (self.y - o.y) * (self.y - o.y) + (self.z - o.z) * (self.z - o.z)
end
local STOCK_DTS = P3.distance_to_squared

local ENT = {}
ENT.__index = ENT
-- engine-shaped entities (section I): userdata that all share one metatable (luabind 0.9's instance metatable) and find
-- their class's members through it; fields of the backing table are read and written through the object
local PROTO = newproxy(true)
local LB = getmetatable(PROTO)
local BACK = setmetatable({}, { __mode = 'k' })
local KIND = setmetatable({}, { __mode = 'k' })
LB.__index = function(u, k)
   local m = KIND[u][k]
   if m ~= nil then return m end
   return BACK[u][k]
end
LB.__newindex = function(u, k, v) BACK[u][k] = v end
LB.__tostring = function(u) return 'entity-object ' .. tostring(BACK[u].id) end
local function as_ud(e, kind)
   local u = newproxy(PROTO)
   BACK[u], KIND[u] = e, kind or ENT
   return u
end
-- a citizen of another class with the same member names: a new mob each time, its location by W.epoch (near / far)
local GHOST = {}
function GHOST:is_valid() return true end
function GHOST:get_id() return self.id end
function GHOST:get_component(name) return nil end
function GHOST:add_component(name)
   if name ~= 'mob' then return nil end
   local ep = W.epoch or 0
   return { get_world_location = function()
               local pl = W.pet_loc and W.pet_loc() or P(40, 1, 40)
               return P(pl.x + ((ep % 2 == 0) and 3 or 70), pl.y, pl.z)
            end }
end
function ENT:is_valid() return self.valid end
function ENT:get_id() return self.id end
function ENT:get_player_id() return self.player end
function ENT:get_component(name)
   if not self.valid and W.invalid_raises then error('entity ' .. self.id .. ' is not valid', 2) end
   if name == 'stonehearth:buffs' then W.buff_lookups = W.buff_lookups + 1 end
   return self.comps[name]
end
function ENT:add_component(name)
   if not self.valid and W.invalid_raises then error('entity ' .. self.id .. ' is not valid', 2) end
   if name == 'mob' then
      local e = self
      local gen = e.mob_gen                                             -- section I: a replaced mob's old object raises
      return { get_world_location = function()
                  if e.mob_gen ~= gen then error('component reference expired', 0) end
                  return e.loc
               end }
   end
   if name == 'stonehearth:buffs' and not self.comps[name] then W.add_buffs(self) end
   return self.comps[name]
end

local nolog = setmetatable({}, { __index = function() return function() end end })
local function setup(variant, cfg)
   W.log, W.buff_lookups, W.invalid_raises, W.on_load_json, W.create_raises, W.self_destroy = {}, 0, false, nil, false, nil
   _G.class, _G.typeof, _G.classof, _G.implements, _G.is_a, _G.shared = nil, nil, nil, nil, nil, nil
   assert(loadstring(variant == 'ace' and ACE_UCL_SRC or UCL_SRC, '@radiant/lib/unclasslib.lua'))()
   assert(type(class) == 'function', 'class library loaded')
   local E = entities_module()
   E.get_player_id = function(e) return e:get_player_id() end
   E.add_buff = function(e, uri, options) return e:add_component('stonehearth:buffs'):add_buff(uri, options) end
   E.has_property = function() return false end
   E.get_entity_data = function() return nil end
   local mods = {}
   W.epoch = 0
   _G.radiant = {
      _root_entity = as_ud(setmetatable({ id = 0, valid = true, comps = {} }, ENT)),
      entities = E,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d)
                  local v = cfg and cfg[k:gsub('^mods%.stonehearth_expanded_aifix%.', '')]
                  if v == nil then return d end
                  return v
               end },
      events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 trigger_async = function() end, trigger = function() end },
      resources = { load_json = function(uri)
                       if W.on_load_json then W.on_load_json(uri) end
                       return W.jsons and W.jsons[uri] or {}
                    end },
      create_controller = function(kind, entity, uri, json, options)
         local b = { uri = uri }
         function b:destroy() self.__destroyed = true end
         function b:on_repeat_add() return false end
         function b:remove_stack() end
         function b:get_rank() return nil end
         if W.create_raises then error('buff controller failed (test)', 0) end
         if W.self_destroy == uri then b.__destroyed = true end
         return b
      end,
      mods = { require = function(name)
                  local m = mods[name]
                  if m == nil then error('not stubbed ' .. name) end
                  return m
               end,
               load_script = function(p) error('not stubbed ' .. p) end },
   }
   function radiant.mixin(cls, mixin)                                       -- stock radiant/lib/util.lua:475-481
      for k, v in pairs(mixin) do
         if type(v) == 'function' then cls[k] = v end
      end
   end
   _G._radiant = { math = { get_default_rng = function() return { get_real = function() return 0.9 end, get_int = function(_, a) return a end } end } }
   _G.stonehearth = {
      constants = { health = { WOUND_TYPES = {} } },
      ai = { reconsider_entity = function() end },
      player = { get_friendly_players = function(_, pid) return W.friendly[pid] end,
                 are_player_ids_hostile = function() return false end },
      population = { get_population = function(_, pid) return W.pops[pid] end },
   }
   package.loaded['components.buffs.buff'] = {}
   package.loaded['components.attributes.attribute_modifier'] = {}
   local BC = assert(loadstring(BUFFS_SRC, '@stonehearth/components/buffs/buffs_component.lua'))()
   mods['stonehearth.components.buffs.buffs_component'] = BC
   if variant == 'ace' then
      local ACE = assert(loadstring(ACE_BUFFS_SRC, '@stonehearth_ace/monkey_patches/ace_buffs_component.lua'))()
      radiant.mixin(BC, ACE)
      assert(rawget(BC, '__user_destroy') ~= nil, 'ACE class library: destroy kept as __user_destroy')
   end
   W.BC, W.variant = BC, variant
   W.add_buffs = function(e)
      local c = BC()
      c._sv, c._entity, c.__saved_variables = {}, e, { mark_changed = function() end }
      c:initialize()
      if variant == 'ace' then c:create() end
      e.comps['stonehearth:buffs'] = c
      return c
   end
   local pet_lib = assert(loadstring(PET_SRC, '@stonehearth/ai/lib/pet_lib.lua'))()
   mods['stonehearth.ai.lib.pet_lib'] = pet_lib
   W.STOCK = assert(loadstring(PET_SRC, '@stonehearth/ai/lib/pet_lib.lua'))().get_friends_nearby   -- an untouched copy
   W.pet_lib = pet_lib
   return pet_lib
end
local function apply(cfg_other)
   _G.stonehearth_expanded_aifix = nil
   _G.aoc = cfg_other and {} or nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- the town
local function new_pop()
   local p = { order = {}, map = {} }
   local cit = { each = function()
                    local i = 0
                    return function()
                       i = i + 1
                       local id = p.order[i]
                       if id then return id, p.map[id] end
                    end
                 end }
   function p:get_citizens() return cit end
   function p:add(e) self.order[#self.order + 1] = e.id; self.map[e.id] = e end
   function p:remove(id)
      for i, v in ipairs(self.order) do if v == id then table.remove(self.order, i) break end end
      self.map[id] = nil
   end
   return p
end
local next_id = 100
-- an entity: a table (sections A-H), or an engine-shaped object when W.ud is set (section I)
local function mkent(t)
   local e = setmetatable(t, ENT)
   if W.ud then return as_ud(e) end
   return e
end
local function citizen(pop, player, loc, buffs)
   next_id = next_id + 1
   local e = mkent({ id = next_id, player = player, loc = loc, valid = true, comps = {} })
   if buffs ~= false then W.add_buffs(e) end
   pop:add(e)
   return e
end
local function ghost(pop, player)
   next_id = next_id + 1
   local g = as_ud({ id = next_id, player = player }, GHOST)
   pop:add(g)
   return g
end

local function same(r1, n1, r2, n2)
   if n1 ~= n2 or #r1 ~= #r2 then return false end
   for i = 1, #r1 do if not rawequal(r1[i], r2[i]) then return false end end
   return true
end
-- one comparison: the fix's answer against stock's; returns true when equal
local function compare(pet, range, busy)
   W.epoch = W.epoch + 1
   local b0 = W.buff_lookups
   local ok1, r1, n1 = pcall(W.pet_lib.get_friends_nearby, pet, range, busy)
   local b1 = W.buff_lookups
   local ok2, r2, n2 = pcall(W.STOCK, pet, range, busy)
   W.fix_lookups = (W.fix_lookups or 0) + (b1 - b0)
   W.stock_lookups = (W.stock_lookups or 0) + (W.buff_lookups - b1)
   if ok1 ~= ok2 then return false, 'one raised: ' .. tostring(ok1 and r2 or r1) end
   if not ok1 then return r1 == r2, 'errors ' .. tostring(r1) .. ' / ' .. tostring(r2) end
   return same(r1, n1, r2, n2), string.format('%d vs %d friends', n1, n2)
end

-- a random town run ------------------------------------------------------------------------------------------------------
local seed = 12345
local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return 1 + math.floor(seed / 2147483648 * n) end
local function random_run(variant, steps, label, opts)
   opts = opts or {}
   W.ud = opts.ud
   local pet_lib = setup(variant, opts.cfg or {})
   apply()
   expect(has('pet_friend_scan: applied'), label .. ': applied')
   W.pops = { player_1 = new_pop(), player_2 = new_pop(), player_3 = new_pop() }
   W.friendly = { player_1 = { player_1 = true, player_2 = true } }
   local all = {}
   for i = 1, 30 do all[#all + 1] = citizen(W.pops.player_1, 'player_1', P(rnd(80), rnd(4), rnd(80))) end
   for i = 1, 10 do all[#all + 1] = citizen(W.pops.player_2, 'player_2', P(rnd(80), rnd(4), rnd(80))) end
   for i = 1, 8 do all[#all + 1] = citizen(W.pops.player_3, 'player_3', P(rnd(80), rnd(4), rnd(80))) end
   if opts.ghosts then
      ghost(W.pops.player_1, 'player_1')
      ghost(W.pops.player_2, 'player_2')
   end
   local pet = mkent({ id = 1, player = 'player_1', loc = P(40, 1, 40), valid = true, comps = {} })
   W.pet_loc = function() return pet.loc end
   W.jsons = { [SUSP] = {}, ['stonehearth:buffs:other'] = { category = 'cat', axis = 'buff' } }
   local bad, calls, ops = 0, 0, {}
   local function pick() return all[rnd(#all)] end
   local MR0 = stonehearth_expanded_aifix._mob_reuse
   local h0 = MR0 and MR0.pet_hits or 0
   for step = 1, steps do
      local op = rnd(17)
      local e = pick()
      ops[op] = (ops[op] or 0) + 1
      if op == 16 or op == 17 then                                      -- exactly at the range: d == range * range
         local pl = pet.loc
         if pl and pl.x == pl.x then
            local d = ({ { 30, 0, 0 }, { 0, 30, 0 }, { 18, 0, 24 }, { -24, 0, -18 }, { 30, 0.000001, 0 } })[rnd(5)]
            e.loc = P(pl.x + d[1], pl.y + d[2], pl.z + d[3])
         end
      elseif op <= 3 then e.loc = P(rnd(80), rnd(4), rnd(80))
      elseif op == 4 then e.loc = (rnd(2) == 1) and nil or P(0 / 0, 1, 1)
      elseif op <= 7 then if e.valid then e:add_component('stonehearth:buffs'):add_buff(SUSP) end
      elseif op <= 9 then
         local c = e.valid and e.comps['stonehearth:buffs']
         if c then c:remove_buff(SUSP, rnd(2) == 1) end
      elseif op == 10 then if e.valid then e:add_component('stonehearth:buffs'):add_buff('stonehearth:buffs:other') end
      elseif op == 11 then
         local c = e.valid and e.comps['stonehearth:buffs']
         if c then c:destroy(); e.comps['stonehearth:buffs'] = nil end   -- the component removed
      elseif op == 12 then
         if e.valid and rnd(3) == 1 then
            local c = e.comps['stonehearth:buffs']
            if c then c:destroy() end
            e.valid = false                                             -- destroyed, still in the list for a while
         elseif not e.valid then
            W.pops[e.player]:remove(e.id)
         end
      elseif op == 13 then
         local pl = ({ 'player_1', 'player_2', 'player_3' })[rnd(3)]
         local n = citizen(W.pops[pl], pl, P(rnd(80), rnd(4), rnd(80)), rnd(4) ~= 1)
         all[#all + 1] = n
         if rnd(4) == 1 then n:add_component('stonehearth:buffs'):add_buff(SUSP) end
      elseif op == 14 then pet.loc = (rnd(10) == 1) and nil or P(rnd(80), rnd(4), rnd(80))
      elseif op == 15 then
         W.friendly.player_1 = (rnd(2) == 1) and { player_1 = true, player_2 = true } or { player_1 = true, player_2 = true, player_3 = true }
      end
      for k = 1, 1 + rnd(3) do                                        -- a few pets thinking between the changes
         calls = calls + 1
         local ok, why = compare(pet, 30)
         if not ok then
            bad = bad + 1
            if bad <= 3 then print(string.format('  %s step %d op %d: %s', label, step, op, why)) end
         end
      end
   end
   local S = stonehearth_expanded_aifix._pet_friend_scan
   expect(bad == 0, label .. ': every answer equal (' .. bad .. ' of ' .. calls .. ' differ)')
   expect(has('pet_friend_scan: patched code is running'), label .. ': running log')
   expect(S.remembered > 0 and S.asked > 0 and S.dropped > 0, label .. ': memory used and dropped')
   local MR = stonehearth_expanded_aifix._mob_reuse
   local hits = MR.pet_hits - h0
   if opts.ud and MR.cache then
      expect(hits > 1000 and MR.pet_kept > 0, label .. ': mob objects reused (' .. hits .. ' reused, ' .. MR.pet_kept .. ' kept)')
      if opts.ghosts then
         local ghosts_kept = 0
         for k in pairs(MR.cache) do if KIND[k] == GHOST then ghosts_kept = ghosts_kept + 1 end end
         expect(ghosts_kept == 0, label .. ': no ghost (another class) kept')
      end
   else
      expect(hits == 0, label .. ': no mob object reused (' .. hits .. ')')
   end
   print(string.format('%s: %d answers equal; has_buff component lookups fix %d vs stock %d (%.0f %% fewer); remembered %d, asked %d, dropped %d; mob objects reused %d',
         label, calls, W.fix_lookups, W.stock_lookups, 100 * (1 - W.fix_lookups / W.stock_lookups), S.remembered, S.asked, S.dropped, hits))
   W.fix_lookups, W.stock_lookups = 0, 0
   W.ud = nil
   return pet
end

-- A ----------------------------------------------------------------------------------------------------------------------
do
   setup('stock', {})
   local f = W.pet_lib.get_friends_nearby
   apply(true)
   -- best-of-2: ours runs with the other mod (ours first: the other mod's fix then skips; the other mod first: other_best_of2_ai_test)
   expect(has('pet_friend_scan: applied') and W.pet_lib.get_friends_nearby ~= f, 'A: the other mod installed, the stock function in the slot: applied')
   setup('stock', { pet_friend_scan = false })
   f = W.pet_lib.get_friends_nearby
   apply()
   expect(has('pet_friend_scan: NOT applied (off (mods.stonehearth_expanded_aifix.pet_friend_scan = false))') and W.pet_lib.get_friends_nearby == f, 'A: switch off')
   setup('stock', {})
   W.pet_lib.get_friends_nearby = assert(loadstring('\n' .. PET_SRC, '@stonehearth/ai/lib/pet_lib.lua'))().get_friends_nearby
   f = W.pet_lib.get_friends_nearby
   apply()
   expect(has('pet_friend_scan: NOT applied (pet_lib.get_friends_nearby is not the stock one)') and W.pet_lib.get_friends_nearby == f, 'A: moved')
   setup('stock', {})
   radiant.entities.has_buff = function() return false end
   apply()
   expect(has('pet_friend_scan: NOT applied (radiant.entities.is_entity_suspended / has_buff are not the stock ones)'), 'A: entities')
   -- at the first call
   for _, case in ipairs({ { 'has_buff', 'BuffsComponent.has_buff is not the stock one' },
                           { 'add_buff', 'are not stock\'s or ACE 0.9.6.21b\'s' } }) do
      setup('stock', {})
      apply()
      local fn = W.BC[case[1]]
      W.BC[case[1]] = function(...) return fn(...) end
      W.pops = { player_1 = new_pop() }
      W.friendly = { player_1 = { player_1 = true } }
      local c = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
      local pet = setmetatable({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} }, ENT)
      local ok = compare(pet, 30)
      c.comps['stonehearth:buffs']:add_buff(SUSP)
      local ok2 = compare(pet, 30)
      expect(ok and ok2 and has('pet_friend_scan: stood down (' .. (case[1] == 'has_buff' and case[2] or 'BuffsComponent add_buff')) and has(case[2])
            and stonehearth_expanded_aifix._pet_friend_scan.stock_calls == 2, 'A: ' .. case[1] .. ' changed: stood down at the first call, stock answers')
   end
end
print('A ok')

-- B / C ------------------------------------------------------------------------------------------------------------------
random_run('stock', 3000, 'B stock')
print('B ok')
local pet = random_run('ace', 3000, 'C ace')
do
   -- ACE's add_buff counts a buff whose controller destroyed itself (ref_counts 1, no buff object), then the component
   -- is removed: stock destroy's remove loop does not see it, the destroy wrapper drops the memory
   local e = citizen(W.pops.player_1, 'player_1', pet.loc and P(pet.loc.x, pet.loc.y, pet.loc.z) or P(40, 1, 40))
   pet.loc = pet.loc or P(40, 1, 40)
   W.self_destroy = SUSP
   e.comps['stonehearth:buffs']:add_buff(SUSP)
   W.self_destroy = nil
   expect(e.comps['stonehearth:buffs']._sv.ref_counts[SUSP] == 1 and e.comps['stonehearth:buffs']._sv.buffs[SUSP] == nil, 'C: counted, no buff object')
   local ok1 = compare(pet, 30)
   e.comps['stonehearth:buffs']:destroy()
   e.comps['stonehearth:buffs'] = nil
   local ok2, why = compare(pet, 30)
   expect(ok1 and ok2, 'C: self-destroyed buff, then the component removed: equal (' .. tostring(why) .. ')')
end
print('C ok')

-- D: a writer that raises after a think inside it --------------------------------------------------------------------------
do
   setup('stock', {})
   apply()
   W.pops = { player_1 = new_pop() }
   W.friendly = { player_1 = { player_1 = true } }
   local c = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
   local pet = setmetatable({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} }, ENT)
   expect(compare(pet, 30), 'D: before')
   -- stock add_buff: load_json (a think here, before the count changes), count + 1, then the controller raises
   W.on_load_json = function() W.pet_lib.get_friends_nearby(pet, 30) end
   W.create_raises = true
   local okr = pcall(c.comps['stonehearth:buffs'].add_buff, c.comps['stonehearth:buffs'], SUSP)
   W.on_load_json, W.create_raises = nil, false
   expect(not okr and c.comps['stonehearth:buffs']._sv.ref_counts[SUSP] == 1, 'D: add_buff raised after counting')
   local ok, why = compare(pet, 30)
   expect(ok, 'D: after the raise: equal (' .. tostring(why) .. ')')
   c.comps['stonehearth:buffs']._sv.ref_counts[SUSP] = 0
   expect(compare(pet, 30), 'D: later answers still asked (busy stayed set)')
end
print('D ok')

-- E: another mod replaces add_buff after the fix wrapped it -----------------------------------------------------------------
do
   setup('ace', {})
   apply()
   W.pops = { player_1 = new_pop() }
   W.friendly = { player_1 = { player_1 = true } }
   local c = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
   local pet = setmetatable({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} }, ENT)
   expect(compare(pet, 30) and compare(pet, 30), 'E: running')
   local wrapped = W.BC.add_buff
   local raw_ace_add = function(self, uri, options)                   -- a mod's own add_buff that writes the count itself
      self._sv.ref_counts[uri] = (self._sv.ref_counts[uri] or 0) + 1
      return nil
   end
   W.BC.add_buff = raw_ace_add
   c.comps['stonehearth:buffs']:add_buff(SUSP)
   local ok = compare(pet, 30)
   expect(ok and has('pet_friend_scan: stood down (the buffs class or radiant.entities changed after the fix wrapped it)'), 'E: stood down, stock answer')
   W.BC.add_buff = wrapped
   c.comps['stonehearth:buffs']:remove_buff(SUSP, true)
   expect(compare(pet, 30), 'E: stays stock')
end
print('E ok')

-- F: verify ---------------------------------------------------------------------------------------------------------------
do
   for _, v in ipairs({ true, false }) do
      setup('stock', { verify = v })
      apply()
      W.pops = { player_1 = new_pop() }
      W.friendly = { player_1 = { player_1 = true } }
      local c = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
      local pet = setmetatable({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} }, ENT)
      expect(compare(pet, 30) and compare(pet, 30), 'F: running')
      c.comps['stonehearth:buffs']._sv.ref_counts[SUSP] = 1             -- past the writers
      local ok = compare(pet, 30)
      if v then
         expect(ok and stonehearth_expanded_aifix._pet_friend_scan.mismatches == 1 and has('pet_friend_scan: VERIFY mismatch'), 'F: verify finds it and answers as stock')
      else
         expect(not ok, 'F: without verify the write past the writers is not seen (the argument needs every write in a writer)')
      end
   end
end
print('F ok')

-- G: check_if_busy, invalid citizens ---------------------------------------------------------------------------------------
do
   for _, raises in ipairs({ false, true }) do
      setup('ace', {})
      apply()
      W.pops = { player_1 = new_pop() }
      W.friendly = { player_1 = { player_1 = true } }
      local a = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
      local b = citizen(W.pops.player_1, 'player_1', P(2, 1, 1))
      local pet = setmetatable({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} }, ENT)
      expect(compare(pet, 30), 'G: running')
      local n0 = stonehearth_expanded_aifix._pet_friend_scan.stock_calls
      b.comps['stonehearth:conversation'] = { is_available = function() return false end }
      a.comps['stonehearth:conversation'] = { is_available = function() return true end }
      local okb = compare(pet, 30, true)
      expect(okb and stonehearth_expanded_aifix._pet_friend_scan.stock_calls == n0 + 1, 'G: check_if_busy: stock')
      W.invalid_raises = raises
      a.valid = false
      local ok, why = compare(pet, 30)
      expect(ok and (raises == (why:find('^errors') ~= nil)), 'G: an invalid citizen (engine ' .. (raises and 'raises' or 'answers nil') .. '): ' .. tostring(why))
   end
end
print('G ok')

-- H: the memory is per citizen object, not only per id (two entities never share an id in the game; this is the
--    defensive check that a remembered answer belongs to the object asked about)
do
   setup('stock', {})
   apply()
   W.pops = { player_1 = new_pop(), player_2 = new_pop() }
   W.friendly = { player_1 = { player_1 = true, player_2 = true } }
   local a = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
   local b = setmetatable({ id = a.id, player = 'player_2', loc = P(2, 1, 1), valid = true, comps = {} }, ENT)
   W.add_buffs(b)
   b.comps['stonehearth:buffs']:add_buff(SUSP)
   W.pops.player_2:add(b)
   local pet = setmetatable({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} }, ENT)
   local ok, why = compare(pet, 30)
   expect(ok, 'H: the same id, two objects: each its own answer (' .. tostring(why) .. ')')
end
print('H ok')

-- I: mob_reuse and pet_dist_sq in the citizen loop ---------------------------------------------------------------------------
random_run('stock', 3000, 'I stock, engine objects', { ud = true, ghosts = true, cfg = { mob_reuse = true, pet_dist_sq = true } })
random_run('ace', 3000, 'I ace, engine objects, pet_dist_sq off', { ud = true, ghosts = true, cfg = { mob_reuse = true, pet_dist_sq = false } })
random_run('stock', 1500, 'I stock, engine objects, mob_reuse off', { ud = true, ghosts = true, cfg = { pet_dist_sq = true } })
do
   -- outside the arguments: a citizen's mob replaced (its kept object raises), a distance_to_squared that differs
   for _, v in ipairs({ true, false }) do
      W.ud = true
      setup('stock', { verify = v, mob_reuse = true, pet_dist_sq = true })
      apply()
      W.pops = { player_1 = new_pop() }
      W.friendly = { player_1 = { player_1 = true } }
      local a = citizen(W.pops.player_1, 'player_1', P(1, 1, 1))
      local b = citizen(W.pops.player_1, 'player_1', P(5, 1, 1))
      local pet = mkent({ id = 1, player = 'player_1', loc = P(0, 1, 0), valid = true, comps = {} })
      expect(compare(pet, 30) and compare(pet, 30), 'I: running')
      local MR = stonehearth_expanded_aifix._mob_reuse
      expect(MR.pet_hits >= 2, 'I: kept objects used')
      a.mob_gen = 1                                                     -- the mob removed and a new one added
      local ok1 = compare(pet, 30)
      a.mob_gen = nil
      P3.distance_to_squared = function() return 1e18 end
      local ok2 = compare(pet, 30)
      P3.distance_to_squared = STOCK_DTS
      local S = stonehearth_expanded_aifix._pet_friend_scan
      if v then
         expect(ok1 and MR.mismatches == 1 and has('mob_reuse: VERIFY mismatch'), 'I: verify finds the replaced mob, stock answer')
         expect(ok2 and S.dist_mismatches == 2 and has('pet_friend_scan: VERIFY distance mismatch'), 'I: verify finds the distance, stock answer')
      else
         expect(not ok1 and not ok2, 'I: without verify both dependencies show')
      end
      W.ud = nil
   end
end
print('I ok')

if #fails == 0 then print('PASS') else print('FAILED ' .. #fails) end
