-- Offline test for stonehearth_expanded_ace PATCH 201 egg_hunt_after_load (ACE the twins). Real files under their
-- real names: ACE's unclasslib (the class library ACE games run: destroy kept as __user_destroy, instances' metatable
-- is the class) and ACE's EggHunt encounter (egg_hunt_encounter.lua: start, start_hunt, _resolve_interaction,
-- _end_hunt, destroy are ACE's own). Controllers are made and loaded as the engine does (commons.lua create_controller:
-- initialize, create, activate, post_activate; a load: initialize, the saved _sv, restore, activate, post_activate);
-- events are a small model of radiant.events (listen with instance + method or a function, trigger to every live
-- listener, destroy). A "save" keeps the hunt's _sv (the egg list as it is, holes included) and drops every listener.
-- The other mod's (0.99.3) twin is a stand-in written from its documented contract (its header in
-- v628_egghuntrebind.lua: refuses a class with lifecycle methods, marks restore, binds _aoc_v628_listener in
-- post_activate unless the hunt has a listener, wraps __user_destroy), defined under that file name so the fix's
-- twin_holds sees it; variant 'blind' binds without looking (a future the other mod).
-- Cases:
--   ACE alone        a fresh hunt counts collections; after a load nothing counts (the twin); a 14-egg list from ACE's
--                    start_hunt has holes (keys up to 19), and on it, even with a listener, collecting eggs 10, 6, 12 and
--                    revealing egg 11 overwrites egg 13 in the list: that egg then counts nothing (the twin; eggs named
--                    by start_hunt's amount, the list as the save keeps it)
--   fixed            after a load: one listener (ACE's slot self._listener), a collection counts once, a reveal swaps the
--                    form in and the revealed egg then counts; the sparse list made dense, the same steps keep egg 13,
--                    all 14 eggs count, the hunt ends with the full score; a list rebuilt in the hash part (border 1) is
--                    made dense too; a finished hunt gets none; a fresh hunt keeps start_hunt's one; destroy releases
--                    it; a second post_activate binds no second one
--   game_loaded      a hunt loaded before the fix applied (no restore / post_activate of ours) gets one at
--                    radiant:game_loaded; a hunt that has one gets none
--   the other mod first        ours wraps the other mod's restore / post_activate, binds first, the other mod's binds none: one listener, counts once;
--                    'blind' the other mod binds anyway: ours released, still one, counts once
--   ours first       the other mod's install refuses (lifecycle methods): one listener (ours), counts once
--   switch off / pin off: nothing added, ACE as it is; a changed ACE file (one line lower): stands down; an unknown
--                    restore on the class: stands down
-- Usage: luarun.exe <lua dll> egg_hunt_after_load_test.lua <ACE stonehearth_ace dir> <stonehearth_expanded_ace_server.lua>
--        [mutation]
--   mutation = nobind | nocompact | noguard | norelease | nosweep | offwrap | nopin | norestored | twice_had | twice_off
--              (each must FAIL; twice_*: the load summary counts a hunt in both passes again, best-of-3)
local A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   nobind = { "      self._listener = radiant.events.listen(stonehearth.game_master, 'firstbloom:egg_hunt', self, self._resolve_interaction)\n      ours[self] = self._listener\n",
              "      ours[self] = self._listener\n" },
   nocompact = { '      local top = compact(self)\n', '      local top = false\n' },
   noguard = { "      if has_listener(self) then\n         note(self, 'had_one')", "      if false then\n         note(self, 'had_one')" },
   twice_had = { "         note(self, 'had_one')", '         n.had_one = n.had_one + 1' },
   twice_off = { "         note(self, 'not_running')", '         n.not_running = n.not_running + 1' },
   norelease = { "      if mine ~= nil and rawget(self, '_aoc_v628_listener') ~= nil and self._listener == mine then\n", '      if false then\n' },
   nosweep = { '         guarded(h, \'at radiant:game_loaded\')\n', '' },
   offwrap = { "   if not opted_in('stonehearth_expanded_egg_hunt_after_load', 1) then\n", '   if false then\n' },
   nopin = { 'if not same_span(EH._end_hunt, EGG_ACE_FILE, 166, 188, 164, 186) then', 'if false then' },
   norestored = { '      if restored[self] then\n         restored[self] = nil\n         guarded(self, \'at the load\')\n', '      if true then\n         guarded(self, \'at the load\')\n' },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
do   -- the fixes' functions also from LATE_FIXES (test-only line; the file is not changed)
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\n' .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. m) else fails = fails + 1; print('FAIL: ' .. m) end
end
local function noop() end
local function ds() return { mark_changed = noop } end
local nolog = setmetatable({}, { __index = function() return function() end end })

local UCL_SRC = read(A .. '/radiant/lib/unclasslib.lua')
local EGG_FILE = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
local EGG_SRC = read(A .. '/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua')
local OTHER_V628 = [[
-- test stand-in for the other mod (0.99.3) the twin (its documented contract; not the other mod's code)
local V = {}
function V.install(C, variant)
   if rawget(C, 'restore') ~= nil or rawget(C, 'activate') ~= nil or rawget(C, 'post_activate') ~= nil then
      return 'SKIPPED err=EggHunt gained lifecycle methods'
   end
   local old_destroy = rawget(C, '__user_destroy')
   C.restore = function(self) self._aoc_v628_restoring = true end
   C.post_activate = function(self)
      if not self._aoc_v628_restoring then return end
      local sv = self._sv
      if sv.already_finished or type(sv.eggs) ~= 'table' or sv.score == nil then return end
      if variant ~= 'blind' and (self._listener ~= nil or self._aoc_v628_listener ~= nil) then return end
      self._aoc_v628_listener = radiant.events.listen(stonehearth.game_master, 'firstbloom:egg_hunt', function(o) self:_resolve_interaction(o) end)
      self._aoc_v628_restoring = nil
   end
   C.__user_destroy = function(self, ...)
      if self._aoc_v628_listener then self._aoc_v628_listener:destroy(); self._aoc_v628_listener = nil end
      return old_destroy(self, ...)
   end
   return 'INSTALLED'
end
return V
]]

-- the world ---------------------------------------------------------------------------------------------------------------
local W
local function listeners()   -- live listeners of 'firstbloom:egg_hunt' on the game master
   local c = 0
   for _, l in ipairs(W.listeners) do if l.alive and l.obj == W.gm and l.ev == 'firstbloom:egg_hunt' then c = c + 1 end end
   return c
end
local function egg(name)
   W.n = W.n + 1
   local e = { _id = W.n, _name = name, _valid = true }
   function e:is_valid() return self._valid end
   function e:get_id() return self._id end
   return e
end
local function setup(config)
   W = { n = 100, listeners = {}, loaded = {}, log = {}, config = config or {}, modules = {} }
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class, _G.typeof, _G.classof, _G.implements, _G.is_a, _G.shared = nil, nil, nil, nil, nil, nil
   assert(loadstring(UCL_SRC, '@radiant/lib/unclasslib.lua'))()
   _G.checks = noop
   W.gm = { name = 'game_master' }
   _G._radiant = { csg = { Point3 = function() return {} end, Cube3 = function() return {} end },
                   math = { get_default_rng = function() return { get_int = function(_, a) return a end } end } }
   _G.stonehearth = {
      game_master = W.gm,
      calendar = { set_persistent_timer = function() return { destroy = noop } end },
      bulletin_board = { post_bulletin = function() local b = {}; function b:set_callback_instance() return self end; b.set_type, b.set_sticky, b.set_data = b.set_callback_instance, b.set_callback_instance, b.set_callback_instance; b.destroy = noop; return b end },
   }
   _G.radiant = {
      is_server = true,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return nolog end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      get_realtime = function() return 0 end,
      bind = function(o, m) return { o = o, m = m } end,
      on_game_loop_once = function(_, fn) return { destroy = noop } end,
      events = {
         listen = function(obj, ev, a, b)
            local l = { obj = obj, ev = ev, inst = a, fn = b, alive = true }
            W.listeners[#W.listeners + 1] = l
            return { destroy = function() l.alive = false end }
         end,
         listen_once = function(obj, ev, fn) if ev == 'radiant:game_loaded' then W.loaded[#W.loaded + 1] = fn end; return { destroy = noop } end,
         trigger = function(obj, ev, args)
            local list = {}
            for _, l in ipairs(W.listeners) do if l.alive and l.obj == obj and l.ev == ev then list[#list + 1] = l end end
            for _, l in ipairs(list) do
               if l.alive then
                  if l.fn then l.fn(l.inst, args) else l.inst(args) end
               end
            end
         end,
         trigger_async = noop,
      },
      entities = { exists = function(e) return e ~= nil and e._valid end, destroy_entity = function(e) e._valid = false end },
      mods = { require = function(n) return W.modules[n] end },
   }
   _G.require = function(n)
      local m = W.modules[n]
      if m == nil then error('test require: no module ' .. tostring(n)) end
      return m
   end
   W.modules['stonehearth.lib.game_master.game_master_lib'] = {}
end
local EH_MOD = 'stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter'
local function load_eh(shift)
   local EH = assert(loadstring((shift and '\n' or '') .. EGG_SRC, '@' .. EGG_FILE))()
   W.modules[EH_MOD] = EH
   W.EH = EH
   return EH
end
local function other_mod(variant)
   local V = assert(loadstring(OTHER_V628, '@C:/Steam/workshop/3783969029/aoc/patches/v628_egghuntrebind.lua'))()
   return V.install(W.EH, variant)
end
local function apply()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   local fn = stonehearth_expanded_ace._late_test.egg_hunt_after_load
   assert(type(fn) == 'function', 'no fix egg_hunt_after_load')
   W.status = fn()
   W.N = stonehearth_expanded_ace._egg_hunt_after_load
   return W.status
end
local function logged(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count_logged(s) local c = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then c = c + 1 end end return c end

-- controllers as the engine makes and loads them
local function lifecycle(h, restore)
   if restore and h.restore then h:restore() end
   if h.activate then h:activate() end
   if h.post_activate then h:post_activate() end
end
local function new_hunt(amount)
   local h = W.EH()
   h._sv, h.__saved_variables = {}, ds()
   h:initialize()
   lifecycle(h, false)
   h._create_egg = function() return egg('egg') end                   -- (instance field: the placement is not under test)
   local ctx = { player_id = 'player_1', encounter = { stop_encounter_music = noop },
                 arc = { trigger_next_encounter = function() W.next_encounter = (W.next_encounter or 0) + 1 end } }
   h:start(ctx, { duration = '12h', eggs = { amount = amount, uri = 'egg' }, tiers = { 't1', 't2', 't3', 't4' } })
   return h
end
-- the egg list as a load may rebuild it: every key in the hash part (a table constructor with explicit keys), so its
-- border (#) is 1 when key 2 is a hole; ACE's table.remove / table.insert work on that border
local function hash_built(list)
   local keys, parts = {}, {}
   for k in pairs(list) do keys[#keys + 1] = k end
   table.sort(keys)
   for _, k in ipairs(keys) do parts[#parts + 1] = string.format('[%d] = L[%d]', k, k) end
   return assert(loadstring('local L = ...; return { ' .. table.concat(parts, ', ') .. ' }'))(list)
end
local function save(h, hashed)   -- the hunt's saved state; every listener of the old session is gone
   local sv = {}
   for k, v in pairs(h._sv) do sv[k] = v end
   local eggs = {}
   for k, v in pairs(h._sv.eggs or {}) do eggs[k] = v end
   if hashed then eggs = hash_built(eggs) end
   sv.eggs = h._sv.eggs and eggs or nil
   for _, l in ipairs(W.listeners) do l.alive = false end
   return sv
end
local function load_hunt(sv, skip_lifecycle)
   local h = W.EH()
   h._sv, h.__saved_variables = {}, ds()
   h:initialize()
   for k, v in pairs(sv) do h._sv[k] = v end
   h._create_egg = function() return egg('egg') end
   if not skip_lifecycle then lifecycle(h, true) end
   W.gm.hunts = W.gm.hunts or {}
   W.gm._sv = W.gm._sv or { masters = {} }
   W.gm._sv.masters[#W.gm._sv.masters + 1] = { _sv = { arc = { _sv = { script = h } } } }
   return h
end
local function game_loaded() for _, fn in ipairs(W.loaded) do fn() end end
local function listed(h) local c = 0; for _ in pairs(h._sv.eggs) do c = c + 1 end return c end
local function first_listed(h) local best; for k in pairs(h._sv.eggs) do if not best or k < best then best = k end end return h._sv.eggs[best] end
local function collect(e) radiant.events.trigger(W.gm, 'firstbloom:egg_hunt', { entity = e, citizen = nil }); e._valid = false end
local function reveal(e) local n = egg('revealed'); radiant.events.trigger(W.gm, 'firstbloom:egg_hunt', { entity = e, transformed_form = n }); e._valid = false; return n end
-- start_hunt's eggs by its count-down amount (14 is made first): E[a]
local function by_amount(h)
   local list = {}
   for _, e in pairs(h._sv.eggs) do list[#list + 1] = e end
   table.sort(list, function(a, b) return a._id < b._id end)
   local E = {}
   for i, e in ipairs(list) do E[#list + 1 - i] = e end
   return E
end
local function is_listed(h, e) for _, v in pairs(h._sv.eggs) do if v == e then return true end end return false end
-- 's steps on a 14-egg list: collect eggs 10, 6 and 12, reveal egg 11; then every other egg and the form
local function v630_steps(h, E)
   collect(E[10]); collect(E[6]); collect(E[12])
   local form = reveal(E[11])
   local kept13 = is_listed(h, E[13])
   for a = 1, 14 do if a ~= 10 and a ~= 6 and a ~= 12 and a ~= 11 then collect(E[a]) end end
   collect(form)
   return kept13
end
local function eggs_of(h) local out = {}; for k, v in pairs(h._sv.eggs) do out[#out + 1] = { k = k, e = v } end; table.sort(out, function(a, b) return a.k < b.k end); local r = {}; for i, x in ipairs(out) do r[i] = x.e end return r end

-- 1. ACE alone (the fix not applied): the two bugs --------------------------------------------------------------------------
setup()
load_eh()
do
   local h = new_hunt(5)                                              -- 5 eggs: ACE's list is dense (1..5)
   expect(listeners() == 1, 'ACE alone: a fresh hunt has one listener (start_hunt :64)')
   collect(first_listed(h))
   expect(h._sv.score == 1, 'ACE alone: a fresh hunt counts a collection (' .. h._sv.score .. ')')
   local sv = save(h)
   local h2 = load_hunt(sv)
   expect(listeners() == 0, 'ACE alone: after a load the hunt has no listener (the twin)')
   collect(first_listed(h2))
   expect(h2._sv.score == 1, 'ACE alone: after a load a collection does not count (the twin): score ' .. h2._sv.score)
end
do
   local h = new_hunt(14)
   local keys = {}
   for k in pairs(h._sv.eggs) do keys[#keys + 1] = k end
   table.sort(keys)
   expect(#keys == 14 and keys[#keys] > 14, 'ACE alone: start_hunt\'s 14-egg list has holes (the twin): keys up to ' .. tostring(keys[#keys]))
   local E = by_amount(h)
   local h2 = load_hunt(save(h))                                       -- the list as the save keeps it, holes included
   h2._listener = radiant.events.listen(stonehearth.game_master, 'firstbloom:egg_hunt', h2, h2._resolve_interaction)   -- (as start_hunt; the twin aside)
   local kept13 = v630_steps(h2, E)
   W.sparse_control = string.format('score %d of 14, egg 13 %s after the reveal, finished %s', h2._sv.score,
         kept13 and 'still listed' or 'no longer listed', tostring(h2._sv.already_finished))
   -- ACE's reveal (egg_hunt_encounter.lua:81-82) is a table.remove at egg 11's key, which moves the entries after it
   -- down one key (egg 13 lands on egg 11's key), then a table.insert at that same key; on this list # now answers 1,
   -- so the insert moves nothing up and writes the form over that key: egg 13 is no longer listed, and collecting it
   -- counts nothing
   expect(not kept13 and h2._sv.score == 13 and not h2._sv.already_finished,
         'ACE alone: on that list a reveal drops another egg, which then counts nothing (the twin): ' .. W.sparse_control)
   h2:destroy()
end

-- 2. fixed, no other mod ------------------------------------------------------------------------------------------------------------
setup()
local EH = load_eh()
expect(apply() == nil, 'default on: applied (' .. tostring(W.status) .. ')')
expect(rawget(EH, 'restore') ~= nil and rawget(EH, 'post_activate') ~= nil and rawget(EH, 'activate') == nil, 'restore and post_activate added to the class (no activate)')
expect(logged('egg_hunt_after_load: on (a Firstbloom egg hunt in progress gets its collection listener back'), 'logs "on (...)"')
do
   local h = new_hunt(5)
   expect(listeners() == 1, 'fixed: a fresh hunt keeps start_hunt\'s one listener (none of ours: not restored)')
   local cnt = stonehearth_expanded_ace._egg_hunt_after_load
   expect(cnt and cnt.not_running == 0 and cnt.had_one == 0 and cnt.bound == 0,
         'fixed: ours does not look at a fresh hunt (its post_activate is not after a load)')
   collect(first_listed(h))
   expect(h._sv.score == 1, 'fixed: a fresh hunt counts once (' .. h._sv.score .. ')')
   local h2 = load_hunt(save(h))
   expect(listeners() == 1 and h2._listener ~= nil, 'fixed: after a load exactly one listener, in ACE\'s slot self._listener')
   expect(logged('has its collection listener back (at the load)'), 'fixed: the load is logged')
   expect(logged('egg_hunt_after_load: patched code is running'), 'logs "patched code is running"')
   collect(first_listed(h2))
   expect(h2._sv.score == 2 and listed(h2) == 3, 'fixed: after a load a collection counts once (score ' .. h2._sv.score .. ', listed ' .. listed(h2) .. ')')
   local hidden = first_listed(h2)
   local form = reveal(hidden)
   local swapped = false
   for _, e in pairs(h2._sv.eggs) do if e == form then swapped = true end end
   expect(swapped and listed(h2) == 3, 'fixed: a reveal after a load puts the revealed egg into the list')
   collect(form)
   expect(h2._sv.score == 3, 'fixed: the revealed egg counts when collected (' .. h2._sv.score .. ')')
   h2:post_activate()
   expect(listeners() == 1, 'fixed: a second post_activate binds no second listener')
   game_loaded()
   expect(listeners() == 1, 'fixed: radiant:game_loaded binds none for a hunt that has one')
   expect(logged('1 Firstbloom egg hunt(s) in the loaded game (') and logged('): 1 listener(s) put back in all (0 at radiant:game_loaded), 0 had one, 0 not running'),
         'fixed: the load summary counts the hunt once (put back at the load; not "had one" again at radiant:game_loaded)')
   h2:destroy()
   expect(listeners() == 0, 'fixed: destroy (ACE\'s :241-244) releases the listener')
end
do   -- a 14-egg hunt saved with ACE's sparse list: dense after the load, all eggs count, full score
   setup()
   load_eh()
   local h = new_hunt(14)                                             -- (made before the fix applied: ACE's list)
   local E = by_amount(h)
   apply()
   local sv = save(h)
   local h2 = load_hunt(sv)
   local keys = {}
   for k in pairs(h2._sv.eggs) do keys[#keys + 1] = k end
   table.sort(keys)
   expect(#keys == 14 and keys[14] == 14, 'fixed: the loaded 14-egg list is dense (keys 1..' .. tostring(keys[#keys]) .. ')')
   expect(logged('list made dense: it had holes up to 19'), 'fixed: the compaction is logged')
   local order = {}
   for i = 1, 14 do order[i] = sv.eggs[keys[i]] end
   local same = true
   local skeys = {}
   for k in pairs(sv.eggs) do skeys[#skeys + 1] = k end
   table.sort(skeys)
   for i = 1, 14 do if h2._sv.eggs[i] ~= sv.eggs[skeys[i]] then same = false end end
   expect(same, 'fixed: the same eggs in their key order')
   local kept13 = v630_steps(h2, E)                                    -- the ACE-alone steps
   expect(kept13 and h2._sv.score == 14 and h2._sv.already_finished == true and W.next_encounter == 1,
         'fixed: the same steps keep egg 13, all 14 eggs count, the hunt ends with the full score (score ' .. h2._sv.score
         .. ', egg 13 kept ' .. tostring(kept13) .. ', finished ' .. tostring(h2._sv.already_finished) .. ')')
   local h4 = new_hunt(14)
   local h5 = load_hunt(save(h4, true))                                 -- a load that rebuilt the list in the hash part
   expect(#h5._sv.eggs == 14 and listed(h5) == 14, 'fixed: a list rebuilt in the hash part (border 1) is made dense too (#list ' .. #h5._sv.eggs .. ')')
end
do   -- a finished hunt, a hunt with gone eggs
   setup()
   load_eh()
   apply()
   local h = new_hunt(4)
   collect(first_listed(h))
   local sv = save(h)
   sv.already_finished = true
   load_hunt(sv)
   expect(listeners() == 0, 'fixed: a finished hunt gets no listener')
   local h3 = new_hunt(4)
   local sv3 = save(h3)
   sv3.eggs[1]._valid = false                                          -- collected while no listener ran (an earlier load)
   load_hunt(sv3)
   expect(listeners() == 1 and logged('1 of them gone already: collected while no listener ran, not counted'), 'fixed: gone eggs stay listed, logged')
   game_loaded()
   expect(logged('2 Firstbloom egg hunt(s) in the loaded game (') and logged('): 1 listener(s) put back in all (0 at radiant:game_loaded), 0 had one, 1 not running'),
         'fixed: the load summary counts each hunt once (the finished one "not running" once, the bound one not "had one")')
end

-- 3. radiant:game_loaded: a hunt loaded before the fix applied ---------------------------------------------------------------
setup()
load_eh()
do
   local h = new_hunt(5)
   local sv = save(h)
   local h2 = load_hunt(sv, true)                                      -- restored before ours applied: no lifecycle of ours
   apply()
   expect(listeners() == 0, 'game_loaded: before radiant:game_loaded the early-loaded hunt has none')
   game_loaded()
   expect(listeners() == 1 and h2._listener ~= nil, 'game_loaded: one listener put back at radiant:game_loaded')
   expect(logged('1 Firstbloom egg hunt(s) in the loaded game (') and logged('): 1 listener(s) put back in all (1 at radiant:game_loaded)'), 'game_loaded: logged')
   collect(first_listed(h2))
   expect(h2._sv.score == 1, 'game_loaded: the collection counts once (' .. h2._sv.score .. ')')
   game_loaded()
   expect(listeners() == 1, 'game_loaded: a second radiant:game_loaded binds none')
end

-- 4. The other mod first ------------------------------------------------------------------------------------------------------------------
for _, variant in ipairs({ 'contract', 'blind' }) do
   setup()
   load_eh()
   local h = new_hunt(5)
   local sv = save(h)
   expect(other_mod(variant) == 'INSTALLED', 'the other mod first (' .. variant .. '): the other mod\'s fix installed')
   expect(apply() == nil and logged('; another mod loaded first: ours binds before its fix of the same bug, which then binds none'), 'the other mod first (' .. variant .. '): ours applied over it (' .. tostring(W.status) .. ')')
   local h2 = load_hunt(sv)
   expect(listeners() == 1, 'the other mod first (' .. variant .. '): exactly one listener after the load (' .. listeners() .. ')')
   if variant == 'contract' then
      expect(h2._listener ~= nil and h2._aoc_v628_listener == nil, 'the other mod first: the listener is ours, the other mod\'s fix bound none')
   else
      expect(h2._listener == nil and h2._aoc_v628_listener ~= nil and logged('egg_hunt_after_load: another mod\'s fix bound a listener of its own; ours released'),
            'the other mod first (blind): the other mod bound one too, ours released')
   end
   collect(first_listed(h2))
   expect(h2._sv.score == 1, 'the other mod first (' .. variant .. '): a collection counts once (' .. h2._sv.score .. ')')
   game_loaded()
   expect(listeners() == 1, 'the other mod first (' .. variant .. '): radiant:game_loaded binds none')
   h2:destroy()
   expect(listeners() == 0, 'the other mod first (' .. variant .. '): destroy releases it (the other mod\'s wrapper, then ACE\'s)')
end

-- 5. ours first, then the other mod ----------------------------------------------------------------------------------------------------
setup()
load_eh()
do
   local h = new_hunt(5)
   local sv = save(h)
   apply()
   local r = other_mod('contract')
   expect(r ~= 'INSTALLED', 'ours first: the other mod\'s fix refuses the class (' .. tostring(r) .. ')')
   local h2 = load_hunt(sv)
   expect(listeners() == 1 and h2._listener ~= nil, 'ours first: exactly one listener (ours)')
   collect(first_listed(h2))
   expect(h2._sv.score == 1, 'ours first: a collection counts once (' .. h2._sv.score .. ')')
end

-- 6. switch off, pin, unknown lifecycle ---------------------------------------------------------------------------------------
setup({ ['mods.stonehearth.stonehearth_expanded_egg_hunt_after_load'] = 0 })
load_eh()
do
   local r = apply()
   expect(type(r) == 'string' and r:find('off (mods.stonehearth.stonehearth_expanded_egg_hunt_after_load = 0', 1, true) == 1
         and rawget(W.EH, 'restore') == nil and rawget(W.EH, 'post_activate') == nil, 'switch off: not applied, the class as ACE has it (' .. tostring(r) .. ')')
   local h = new_hunt(5)
   local h2 = load_hunt(save(h))
   game_loaded()
   expect(listeners() == 0, 'switch off: ACE\'s behaviour (no listener after a load)')
end
setup()
load_eh(true)
do
   local r = apply()
   expect(type(r) == 'string' and r:find('EggHunt:_end_hunt is not the ACE', 1, true) == 1 and rawget(W.EH, 'post_activate') == nil,
         'a changed ACE file (one line lower): stands down (' .. tostring(r) .. ')')
end
setup()
load_eh()
do
   W.EH.restore = function() end
   local r = apply()
   expect(type(r) == 'string' and r:find('that is not another mod\'s fix of this bug (the ACE class has none)', 1, true) ~= nil and rawget(W.EH, 'post_activate') == nil,
         'an unknown restore on the class: stands down (' .. tostring(r) .. ')')
end

-- wiring ----------------------------------------------------------------------------------------------------------------------
do
   expect((MOD_SRC:find("'egg_hunt_after_load' }", 1, true) ~= nil or MOD_SRC:find("'egg_hunt_after_load',", 1, true) ~= nil) and MOD_SRC:find('egg_hunt_after_load   = LATE_FIXES.egg_hunt_after_load,', 1, true) ~= nil,
         'in ORDER and APPLY')
   local okp, ps = pcall(read, 'tools/playtest.ps1')
   expect(okp and ps:find("stonehearth_expanded_egg_hunt_after_load = '1'", 1, true) ~= nil, 'tools\\playtest.ps1 turns egg_hunt_after_load on')
end

print(string.format('%d passed, %d failed', passes, fails))
if W.sparse_control then print('(ACE alone, 14 eggs with holes, all collected: ' .. W.sparse_control .. ')') end
if fails > 0 then print('FAILED') else print('PASS (0 failures)') end
