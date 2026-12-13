-- Offline test for stonehearth_expanded_ace PATCH 191, 192, 194, 195 and 196 (the ACE side of the other mod (0.99.2) comparison,
-- bug-only candidates; written from the stock / ACE files only), on the real Workshop ACE files loaded under their real
-- names so the span checks see the real code. Each case runs ACE's code (switch 0) and the patched code (default) on the
-- same mocks; a changed ACE file (every line one lower) must stand the fix down; a stand-in for the other mod's fix of the same bug
-- (our own counting wrapper, defined in a chunk named like the other mod's file) in the slot stands ours down, the other mod's global alone
-- does not. The calendar is a small model of stock's: plain timers / intervals are not kept by a save, persistent ones
-- are when their callback is a radiant.bind (a closure cannot be saved).
--  191 roots_release_after_load      ACE's RootsScript:start with ACE's Buff:_create_timer: no load: released at ACE's
--                                    time (45m for 100 HP, 25m for 2500 HP, 30m fixed); a load before the release: ACE
--                                    keeps the target rooted until the buff's own end (1h); fixed: 1 s after ACE's time;
--                                    a buff that ends earlier anyway is left as it is
--  192 skep_timer_saved              ACE's BeeSkepComponent (0.9.6.22+): a load 20000 s into a 6h period: ACE's next
--                                    pollination comes a full period after the load; fixed: at its saved time, no second
--                                    timer; winter pause / resume as ACE; ACE 0.9.6.21b (no skeps): not found
--  194 drop_off_bank_after_putdown   ACE's DropOffBuildingMaterial:run with ACE's real Building:try_bank_resource: a normal
--                                    drop-off banks once as ACE; an interrupted put-down: ACE banked with the item still
--                                    carried (counted twice later), fixed: nothing banked; material covered meanwhile:
--                                    fixed aborts after the put-down, item kept; PATCH 6's writer accepted, PATCH 99 after
--                                    this one applies and aborts before anything when the delivery point is gone
--  195 material_release_costs_changed ACE's register / unregister_material_to_be_banked: a booking given back: ACE sends
--                                    nothing, fixed sends costs_changed once; nothing booked: nothing sent; PATCH 6
--                                    accepted; the booking tables as ACE's
--  196 fabricate_filter_per_player   ACE's FabricateChunk:start_thinking with stock's first-wins filter_from_key: two
--                                    builders of player A; the first one's work player becomes B: ACE's cached A filter
--                                    then passes B's chunks and refuses A's; fixed: A's chunks only; PATCH 4 accepted
-- Also: the mod file compiles with >= 10 free main-chunk locals; the seven 0.99.2 fixes (191-197) are in LATE_FIXES,
-- APPLY and ORDER; 197 egg_hunt_spacing is on by default since 2026-12-05 and off with its switch at 0 (its cases:
-- ace_batch4_fixes_test, with PATCH 100's world).
-- Usage: luarun.exe <lua dll> ace_other0992_fixes_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = rootshold | skepclosure | skepplain | bankbefore | releasesilent | chunkfilter | other191 | over737 | take1419 | take1418 | over679 | clearfirst
--              (each removes one essential part of one fix): must FAIL
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function exists(p) local f = io.open(p, 'rb'); if f then f:close(); return true end return false end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   over737 = { "         local over = twin_holds(prev, 'v737_chunkfilter.lua')\n", "         local over = false\n" },
   rootshold = { '            hold_release(current_target, info.root_buff, timer)       -- [stonehearth_expanded]\n', '' },
   skepclosure = { "radiant.bind(self, '_update'))   -- [stonehearth_expanded]", "function() self:_update() end)   -- [stonehearth_expanded]" },
   skepplain = { "stonehearth.calendar:set_persistent_interval('bee skep update timer'", "stonehearth.calendar:set_interval('bee skep update timer'" },
   bankbefore = { 'if not item or not still_needed(building_comp, args.material) then', 'if not item or not building_comp:try_bank_resource(item, args.material) then' },
   releasesilent = { '      if booked then\n         ran()', '      if false then\n         ran()' },
   chunkfilter = { '            if not made[key] then\n', '            if false then\n' },
   other191 = { "   local took_v1419 = twin_holds(RS.start, 'v1419_rootsrelease.lua')\n", "   local took_v1419 = rawget(_G, OTHER_MOD) ~= nil\n" },
   over679 = { "   local over_v679 = twin_holds(unreg, 'v679_release_signal.lua')\n", "   local over_v679 = false\n" },
   clearfirst = { "      if over_v679 and held ~= nil then", "      if false then" },
   take1419 = { "   local took_v1419 = twin_holds(RS.start, 'v1419_rootsrelease.lua')\n", "   local took_v1419 = false\n" },
   take1418 = { "   local took_v1418 = twin_holds(BSC._create_timers, 'v1418_skeptimer.lua')\n", "   local took_v1418 = false\n" },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
-- the fixes' functions also from LATE_FIXES (test-only line; the file is not changed)
do
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\n' .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end   -- radiant.mixin
local function noop() end
local function datastore() return { mark_changed = noop } end

local P3 = {}
P3.__index = P3
local Point3
P3.__sub = function(a, b) return Point3(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__add = function(a, b) return Point3(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__tostring = function(a) return string.format('(%g,%g,%g)', a.x, a.y, a.z) end
Point3 = setmetatable({}, { __call = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end })
Point3.zero = Point3(0, 0, 0)
local function Cube3(a, b) return { min = a, max = b, inflated = function(self) return self end } end

local CONSTANTS = { bee_skeps = { UPDATE_PERIOD = '6h', RANGE = 36, MAX_POLLINATIONS_PER_UPDATE = 4, SCORE_PER_POLLINATION = 1,
                                  IMPROVEMENT_CHANCE = 0, SCORE_LOSS_PER_FAILED_UPDATE = 1, SCORE_FOR_QUALITY_UPGRADE = { 10, 20, 30 },
                                  MAX_SCORE = 40 },
                    building = { building_status = { PAUSED = 'paused', BUILDING = 'building' } } }
local W

-- the calendar: game seconds; durations '1h30m' (the random part after '+' taken as 0); a save keeps a timer only when it
-- is persistent and its callback a radiant.bind
local function calendar()
   local C = { now = 0, timers = {}, seq = 0 }
   local UNIT = { d = 86400, h = 3600, m = 60, s = 1 }
   function C.parse(d)
      if type(d) == 'number' then return d end
      local s = 0
      for num, unit in (d:match('^([^+]*)') or ''):gmatch('(%d+)([dhms])') do s = s + tonumber(num) * UNIT[unit] end
      return s
   end
   local function make(reason, d, fn, interval, persistent)
      local dur = C.parse(d)
      C.seq = C.seq + 1
      local t = { reason = reason, period = dur, expire = C.now + dur, fn = fn, interval = interval, persistent = persistent, alive = true, seq = C.seq }
      function t:get_expire_time() return self.expire end
      function t:destroy() self.alive = false end
      C.timers[#C.timers + 1] = t
      return t
   end
   C.cal = {
      get_elapsed_time = function() return C.now end,
      parse_duration = function(_, d) return C.parse(d) end,
      set_timer = function(_, r, d, fn) return make(r, d, fn, false, false) end,
      set_persistent_timer = function(_, r, d, fn) return make(r, d, fn, false, true) end,
      set_interval = function(_, r, d, fn) return make(r, d, fn, true, false) end,
      set_persistent_interval = function(_, r, d, fn) return make(r, d, fn, true, true) end,
      is_daytime = function() return false end,
   }
   function C.advance(to)                                             -- every timer due up to `to`, in time order
      while true do
         local best
         for _, t in ipairs(C.timers) do
            if t.alive and t.expire <= to and (not best or t.expire < best.expire or (t.expire == best.expire and t.seq < best.seq)) then best = t end
         end
         if not best then break end
         C.now = best.expire
         if best.interval then best.expire = best.expire + best.period else best.alive = false end
         best.fn()
      end
      C.now = to
   end
   function C.save_load()
      for _, t in ipairs(C.timers) do
         if t.alive and not (t.persistent and W.binds[t.fn]) then t.alive = false; t.lost = true end
      end
   end
   return C
end

local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   e._buffs = e._buffs or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   if not e.get_component then function e:get_component(n) return self._comps[n] end end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'A' end
   return e
end
local function world(config)
   W = { log = {}, modules = {}, config = config or {}, n = 0, listeners = {}, binds = setmetatable({}, { __mode = 'k' }), alias = {},
         events = {}, calls = {}, released = {}, buff_json = {}, filters = {} }
   W.C = calendar()
   _G.stonehearth_expanded_ace, _G.aoc, _G.stonehearth_ace = nil, nil, nil
   _G.class = class
   local rng = { get_int = function(_, a) return a end, get_real = function(_, a) return a end }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = Point3, Cube3 = Cube3, Region3 = function() return {} end, Color4 = {} },
                   math = { get_default_rng = function() return rng end } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS }
   local function host_require(name)
      local m = REQ[name]
      if m == nil then m = W.modules[name] end
      return m
   end
   local function listen(obj, ev, a, b)
      local l = { obj = obj, ev = ev, alive = true }
      if b then l.fn = function(...) return b(a, ...) end else l.fn = a end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.alive = false end }
   end
   _G.radiant = {
      class = class, mixin = mixin, is_server = true,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_number = function(v) return type(v) == 'number' end },
      get_realtime = function() return 0 end,
      bind = function(obj, name)
         local f = function(...) local o = W.alias[obj] or obj; return o[name](o, ...) end
         W.binds[f] = true
         return f
      end,
      events = { listen = listen, listen_once = listen,
                 trigger = function(obj, ev) W.events[#W.events + 1] = ev end,
                 trigger_async = function(obj, ev) W.events[#W.events + 1] = ev end },
      on_game_loop_once = function() return { destroy = noop } end,
      set_realtime_timer = function() return { destroy = noop } end,
      entities = {
         get_player_id = function(e) return e:get_player_id() end,
         get_work_player_id = function(e) return e._work or e:get_player_id() end,
         exists = function(e) return e ~= nil and e:is_valid() end,
         destroy_entity = function(e) W.calls[#W.calls + 1] = 'destroy ' .. e._name; e._valid = false end,
         get_json = function() return {} end,
         get_item_quality = function() return 1 end,
         get_carrying = function() return W.carrying end,
         turn_to_face = noop,
         get_world_grid_location = function(e) return e and e._loc end,
         get_attribute = function(e, k) return e._attrs and e._attrs[k] end,
         has_buff = function(e, uri) if W.has_buff then return W.has_buff(e, uri) end return e._buffs[uri] ~= nil end,
         add_buff = function(e, uri)
            if e._buffs[uri] then return e._buffs[uri] end
            local json = W.buff_json[uri] or {}
            local b = setmetatable({ _sv = { _entity = e, uri = uri, stacks = 1, max_stacks = 1 }, __saved_variables = datastore(), _json = json,
                                     _default_duration = json.duration and W.C.parse(json.duration) or nil }, { __index = W.Buff })
            b.destroy = function(self)
               if self._timer then self._timer:destroy(); self._timer = nil end
               e._buffs[uri] = nil
               W.released[e._name] = W.C.now
            end
            e._buffs[uri] = b
            if W.Buff then b:_create_timer() end
            return b
         end,
         remove_buff = function(e, uri) local b = e._buffs[uri]; if b then b:destroy() end end,
      },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   local any                                                         -- (the compound action's ai.PREV / ai.BACK(n) placeholders)
   any = setmetatable({}, { __index = function() return any end, __call = function() return any end })
   local AI = { ENTITY = 'ENTITY', PREV = any, ARGS = any, CURRENT = any, BACK = function() return any end }
   function AI:create_compound_action(cls) local f = { _base_action = cls }; function f:execute() return self end; return f end
   function AI:filter_from_key(ns, key, fn)                         -- stock ai_service.lua 548-565: the first function made for a key
      local t = W.filters[ns]
      if not t then t = {}; W.filters[ns] = t end
      if not t[key] then t[key] = fn end
      return t[key]
   end
   _G.stonehearth = {
      constants = CONSTANTS,
      ai = setmetatable({}, { __index = AI }),
      calendar = W.C.cal,
      seasons = {},
   }
   _G.require = function(s)                                           -- radiant/lib/env.lua:45-74
      local info = debug.getinfo(2, 'S')
      local modname = info and type(info.source) == 'string' and info.source:match('^@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if m == nil then m = host_require(s) end
      if m == nil then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
local function shifted(path) return '\n' .. read(path) end
-- a stand-in for a function of the other mod's (our own line, not the other mod's code), defined in a chunk named like the other mod's file: what the
-- slot checks read. It calls `inner` as a wrapper would.
local function twin_standin(file, inner)
   local make = assert(loadstring('local inner = ...\nreturn function(...) return inner(...) end', '@aoc/patches/' .. file))
   return make(inner or noop)
end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply_fixes(names)                                    -- load the mod once, run these fixes in order: their statuses
   local m = load_mod()
   local st = {}
   for i, name in ipairs(names) do
      local fn = m._late_test[name] or m._fixes[name]
      assert(type(fn) == 'function', 'no fix ' .. name)
      st[i] = fn()
   end
   return unpack(st, 1, #names)
end
local function apply_fix(name) return (apply_fixes({ name })) end
local function off(key) return { ['mods.stonehearth.stonehearth_expanded_' .. key] = 0 } end
local function is_off(status) return type(status) == 'string' and status:find('off', 1, true) == 1 end
local function stood_down(status) return type(status) == 'string' and status:find(' not the ', 1, true) ~= nil end
local function other_down(status, file) return type(status) == 'string' and status:find('another mod\'s fix of this bug holds ', 1, true) == 1 and status:find('(' .. file .. ')', 1, true) ~= nil end
local function count_events(ev) local c = 0; for _, e in ipairs(W.events) do if e == ev then c = c + 1 end end return c end

-- the file compiles: Lua 5.1 allows a function (the main chunk too) at most 200 local variables -----------------------------
do
   local fn, err = loadstring(MOD_SRC, '=mod')
   local free = 0
   if fn then
      local body = MOD_SRC:gsub('\nreturn stonehearth_expanded_ace%s*$', '\n')
      for k = 1, 200 do
         local extra = {}
         for i = 1, k do extra[i] = 'local __probe' .. i .. ' = ' .. i end
         if not loadstring(body .. '\n' .. table.concat(extra, '\n') .. '\n', '=probe') then break end
         free = k
      end
   end
   expect(fn ~= nil and free >= 10, 'the mod file compiles, its main chunk has ' .. (200 - free) .. ' locals (' .. free .. ' free): ' .. tostring(err))
end

-- 191 ---------------------------------------------------------------------------------------------------------------------
local ROOTS = 'stonehearth_ace/data/combat/summon_scripts/roots/roots.lua'
local BUFF = 'stonehearth_ace/monkey_patches/ace_buff.lua'
-- o: load_at (a save + load at that time), buff ('1h' default: the root buff's own duration), fixed (info.duration '30m'
-- instead of the max-health roll), roots_src / buff_src, other mod ('standin' | 'installed')
local function roots_case(config, o)
   o = o or {}
   world(config)
   local StockBuff = {}
   W.modules['stonehearth.components.buffs.buff'] = StockBuff
   mixin(StockBuff, load(A .. '/monkey_patches/ace_buff.lua', BUFF, o.buff_src))   -- (ACE mixes AceBuff in; _create_timer is written onto Buff)
   W.Buff = StockBuff
   local RS = load(A .. '/data/combat/summon_scripts/roots/roots.lua', ROOTS, o.roots_src)
   W.modules['stonehearth_ace:summon_scripts:roots'] = RS
   if o.other_mod == 'standin' then RS.start = twin_standin('v1419_rootsrelease.lua', RS.start) end
   if o.other_mod == 'other' then RS.start = assert(loadstring('local p = ...; return function(...) return p(...) end', '@other_mod/roots.lua'))(RS.start) end
   if o.other_mod == 'installed' then _G.aoc = {} end
   local status = apply_fix('roots_release_after_load')
   W.buff_json['test:root'] = { duration = o.buff or '1h' }
   local t1 = ent('t100', { _attrs = { max_health = 100 } })
   local t2 = ent('t2500', { _attrs = { max_health = 2500 } })
   for _, t in ipairs({ t1, t2 }) do
      local tt = t
      t._comps['stonehearth:buffs'] = { get_buffs = function() return tt._buffs end }
   end
   local inst = setmetatable({ get_closeby_targets = function() return { t1, t2 } end }, { __index = RS })
   W.C.now = 1000
   local info = { root_buff = 'test:root', max_health_based_duration = not o.fixed or nil, duration = '30m' }
   local ok, err = pcall(inst.start, inst, ent('ent_caster'), Point3(0, 0, 0), info)
   local rooted_at = {}
   for _, t in ipairs({ t1, t2 }) do rooted_at[#rooted_at + 1] = t._buffs['test:root'] ~= nil end
   if o.load_at then
      W.C.advance(o.load_at)
      W.C.save_load()
      for _, t in ipairs({ t1, t2 }) do                             -- the buff restored: its timer from the saved _sv.expire_time
         local b = t._buffs['test:root']
         if b then b._timer = nil; b:_create_timer() end
      end
   end
   W.C.advance(20000)
   return { status = status, ok = ok, err = tostring(err), rooted = rooted_at[1] and rooted_at[2], t1 = W.released.t100, t2 = W.released.t2500,
            left = (t1._buffs['test:root'] ~= nil) or (t2._buffs['test:root'] ~= nil), n = stonehearth_expanded_ace._roots_release_after_load,
            log = table.concat(W.log or {}, ' / ') }
end
do
   local ace, fix = roots_case(off('roots_release_after_load')), roots_case({})
   expect(is_off(ace.status) and fix.status == nil, '191: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.ok and fix.ok and ace.rooted and fix.rooted, '191: both targets rooted (' .. ace.err .. ' / ' .. fix.err .. ')')
   expect(ace.t1 == 3700 and ace.t2 == 2500 and fix.t1 == 3700 and fix.t2 == 2500,
          '191: no load: released at ACE\'s times in both, 45m / 25m after the summon (' .. tostring(fix.t1) .. ', ' .. tostring(fix.t2) .. ')')
   ace, fix = roots_case(off('roots_release_after_load'), { load_at = 2000 }), roots_case({}, { load_at = 2000 })
   expect(ace.t1 == 4600 and ace.t2 == 4600, '191 ACE: a load before the release keeps both rooted until the buff\'s own end, 1h (' .. tostring(ace.t1) .. ', ' .. tostring(ace.t2) .. ')')
   expect(fix.t1 == 3701 and fix.t2 == 2501 and fix.n and fix.n.held == 2 and not fix.left,
          '191 fixed: after the load released 1 s after ACE\'s times (' .. tostring(fix.t1) .. ', ' .. tostring(fix.t2) .. ')')
   local short = roots_case({}, { buff = '30m' })
   expect(short.t1 == 2800 and short.t2 == 2500 and short.n.held == 1,
          '191: a buff that ends first (30m) is left as it is, the other held (' .. tostring(short.t1) .. ', ' .. tostring(short.t2) .. ', held ' .. tostring(short.n.held) .. ')')
   local fixed_ace, fixed_fix = roots_case(off('roots_release_after_load'), { fixed = true, load_at = 2000 }), roots_case({}, { fixed = true, load_at = 2000 })
   expect(fixed_ace.t1 == 4600 and fixed_fix.t1 == 2801 and fixed_fix.t2 == 2801, '191: a fixed 30m root after a load: ACE 1h, fixed 30m + 1 s (' .. tostring(fixed_ace.t1) .. ' / ' .. tostring(fixed_fix.t1) .. ')')
   local nl = roots_case({}, { fixed = true })
   expect(nl.t1 == 2800 and nl.t2 == 2800, '191: a fixed 30m root without a load: ACE\'s time (' .. tostring(nl.t1) .. ')')
   local inst = roots_case({}, { other_mod = 'installed', load_at = 2000 })
   expect(inst.status == nil and inst.t1 == 3701 and not inst.log:find('v1419_rootsrelease.lua', 1, true), '191: the other mod installed, ACE\'s start in the slot: applies (' .. tostring(inst.status) .. ')')
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix): after a load the root ends
   -- at ours' time (ACE's under the stand-in would keep it the buff's full hour)
   local st = roots_case({}, { other_mod = 'standin', load_at = 2000 })
   expect(st.status == nil and st.t1 == 3701 and st.t2 == 2501 and not st.left
          and st.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1419_rootsrelease.lua) in the slot', 1, true) ~= nil,
          '191 with the other mod first: ours takes the slot from the twin (' .. tostring(st.status) .. ', ' .. tostring(st.t1) .. ', ' .. tostring(st.t2) .. ')')
   local stn = roots_case({}, { other_mod = 'standin' })
   expect(stn.status == nil and stn.t1 == 3700 and stn.t2 == 2500, '191 with the other mod first, no load: ACE\'s times')
   local sds = roots_case({}, { other_mod = 'standin', roots_src = shifted(A .. '/data/combat/summon_scripts/roots/roots.lua') })
   expect(stood_down(sds.status), '191 with the other mod first, a changed roots.lua (its get_closeby_targets marker): stands down: ' .. tostring(sds.status))
   local om = roots_case({}, { other_mod = 'other', load_at = 2000 })
   expect(stood_down(om.status) and om.t1 == 4600, '191: another mod\'s start in the slot: stands down: ' .. tostring(om.status))
   local sd = roots_case({}, { roots_src = shifted(A .. '/data/combat/summon_scripts/roots/roots.lua') })
   expect(stood_down(sd.status), '191: a changed roots.lua stands it down: ' .. tostring(sd.status))
   local sb = roots_case({}, { buff_src = shifted(A .. '/monkey_patches/ace_buff.lua') })
   expect(stood_down(sb.status), '191: a changed ace_buff.lua stands it down: ' .. tostring(sb.status))
end

-- 192 ---------------------------------------------------------------------------------------------------------------------
local SKEP = 'stonehearth_ace/components/bee_skep/bee_skep_component.lua'
local HAS_SKEP = exists(A .. '/components/bee_skep/bee_skep_component.lua')
local SKEP_BUFF = 'stonehearth_ace:buffs:bee_skep'
-- o: load_at, winter (pause at 30000, resume at 50000), src, other mod
local function skep_case(config, o)
   o = o or {}
   world(config)
   local BSC = load(A .. '/components/bee_skep/bee_skep_component.lua', SKEP, o.src)
   W.modules['stonehearth_ace.components.bee_skep.bee_skep_component'] = BSC
   if o.other_mod == 'standin' then BSC._create_timers = twin_standin('v1418_skeptimer.lua', BSC._create_timers) end
   if o.other_mod == 'other' then BSC._create_timers = assert(loadstring('local p = ...; return function(...) return p(...) end', '@other_mod/skep.lua'))(BSC._create_timers) end
   if o.other_mod == 'installed' then _G.aoc = {} end
   local status = apply_fix('skep_timer_saved')
   local season = true
   W.has_buff = function(e, uri) if uri == SKEP_BUFF then return season end return e._buffs[uri] ~= nil end
   local updates = {}
   local e = ent('skep')
   local function make(sv)
      local s = setmetatable({ _sv = sv, __saved_variables = datastore(), _entity = e }, { __index = BSC })
      s._update = function() updates[#updates + 1] = W.C.now end
      return s
   end
   local sv = {}
   local s = make(sv)
   s:initialize(); s:activate(); s:post_activate()
   local timers_before = #W.C.timers
   if o.load_at then
      W.C.advance(o.load_at)
      W.C.save_load()
      for k, v in pairs(sv) do if type(v) == 'table' and v.lost then sv[k] = nil end end   -- a timer the save does not keep
      local s2 = make(sv)
      W.alias[s] = s2
      s2:restore(); s2:activate(); s2:post_activate()
      s = s2
   end
   if o.winter then
      W.C.advance(30000); season = false; s:_seasonality_check()
      W.C.advance(50000); season = true; s:_seasonality_check()
      W.C.advance(80000)
   else
      W.C.advance(50000)
   end
   return { status = status, updates = table.concat(updates, ','), timers = #W.C.timers - timers_before, n = stonehearth_expanded_ace._skep_timer_saved,
            log = table.concat(W.log or {}, ' / ') }
end
if HAS_SKEP then
   local ace, fix = skep_case(off('skep_timer_saved')), skep_case({})
   expect(is_off(ace.status) and fix.status == nil, '192: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.updates == '21600,43200' and fix.updates == ace.updates, '192: no load: every 6h in both (' .. ace.updates .. ' / ' .. fix.updates .. ')')
   ace, fix = skep_case(off('skep_timer_saved'), { load_at = 20000 }), skep_case({}, { load_at = 20000 })
   expect(ace.updates == '41600', '192 ACE: a load 20000 s into the period: the next pollination a full 6h after the load (' .. ace.updates .. ')')
   expect(fix.updates == '21600,43200' and fix.n and fix.n.made == 1 and fix.timers == 0,
          '192 fixed: after the load at its saved times, no second timer (' .. fix.updates .. ', made ' .. tostring(fix.n and fix.n.made) .. ')')
   local aw, fw = skep_case(off('skep_timer_saved'), { winter = true }), skep_case({}, { winter = true })
   expect(aw.updates == '21600,71600' and fw.updates == aw.updates, '192: winter pause and resume as ACE (' .. aw.updates .. ' / ' .. fw.updates .. ')')
   local inst = skep_case({}, { other_mod = 'installed', load_at = 20000 })
   expect(inst.status == nil and inst.updates == '21600,43200', '192: the other mod installed, ACE\'s function in the slot: applies (' .. tostring(inst.status) .. ')')
   -- D.0 (2026-12-12): the other mod installs first; ours takes the slot from its fix (the same fix): after a load the saved
   -- interval goes on (ACE's under the stand-in would start a new 6h one)
   local st = skep_case({}, { other_mod = 'standin', load_at = 20000 })
   expect(st.status == nil and st.updates == '21600,43200' and st.timers == 0 and st.n.made == 1
          and st.log:find('; with another mod\'s fix present: ours replaced its fix of the same bug (v1418_skeptimer.lua) in the slot', 1, true) ~= nil,
          '192 with the other mod first: ours takes the slot from the twin (' .. tostring(st.status) .. ', ' .. st.updates .. ')')
   local sts = skep_case({}, { other_mod = 'standin', src = shifted(A .. '/components/bee_skep/bee_skep_component.lua') })
   expect(stood_down(sts.status), '192 with the other mod first, a changed ACE file (its _seasonality_check marker): stands down: ' .. tostring(sts.status))
   local om = skep_case({}, { other_mod = 'other', load_at = 20000 })
   expect(stood_down(om.status) and om.updates == '41600', '192: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
   local sd = skep_case({}, { src = shifted(A .. '/components/bee_skep/bee_skep_component.lua') })
   expect(stood_down(sd.status), '192: a changed ACE file stands it down: ' .. tostring(sd.status))
else
   world({})
   local status = apply_fix('skep_timer_saved')
   expect(type(status) == 'string' and status:find('not found', 1, true), '192: ACE 0.9.6.21b (no skeps): not found: ' .. tostring(status))
end

-- 194 / 195: ACE's real ace_building.lua mixed into a stock Building table ---------------------------------------------------
local DROP = 'stonehearth_ace/ai/actions/fabrication/drop_off_building_material.lua'
local BLDG = 'stonehearth_ace/monkey_patches/ace_building.lua'
local function building_world(config, o)
   world(config)
   local B = {}
   W.modules['stonehearth.components.building2.building'] = B
   local ACEB = load(A .. '/monkey_patches/ace_building.lua', BLDG, o.bldg_src)
   W.modules['stonehearth_ace.monkey_patches.ace_building'] = ACEB
   mixin(B, ACEB)
   W.B = B
   local DO = load(A .. '/ai/actions/fabrication/drop_off_building_material.lua', DROP, o.drop_src)
   W.modules['stonehearth_ace:actions:fabrication:drop_off_building_material'] = DO
   W.DO = DO
   if o.other_mod == 'installed' then _G.aoc = {} end
end
local function building(cost)
   local b = setmetatable({ _sv = { resource_cost = { wood = cost }, _banked_resources = {}, _remaining_resource_costs = {},
                                    building_status = 'building', _plan = {} },
                            _entity = ent('bldg'), __saved_variables = datastore(),
                            _registered_materials_to_be_banked = {}, _registered_materials_by_entity = {} }, { __index = W.B })
   b.get_resource_delivery_entity = function() return W.container end
   b.in_progress = function(self) return self._sv._plan ~= nil end   -- (stock building.lua:678-680, its plan half)
   return b
end
local function planks(stacks) return ent('planks', { _comps = { ['stonehearth:stacks'] = { get_stacks = function() return stacks end } } }) end
-- o: fixes (names applied in order), what ('normal' | 'interrupted' | 'covered' | 'not_needed' | 'no_item' | 'no_delivery'),
-- drop_src / bldg_src, other mod
local function drop_case(config, o)
   building_world(config, o)
   if o.other_mod == 'standin' then W.DO.run = twin_standin('v590_bankafter.lua', W.DO.run) end
   local st = { apply_fixes(o.fixes or { 'drop_off_bank_after_putdown' }) }
   local cost = 8
   if o.what == 'not_needed' then cost = nil end
   local b = building(cost)
   W.container = o.what ~= 'no_delivery' and ent('delivery', { _loc = Point3(3, 1, 3) }) or nil
   local item = o.what ~= 'no_item' and planks(4) or nil
   W.carrying = item
   local ai = { abort = function(_, msg) error({ abort = msg }, 0) end,
                execute = function(_, name)
                   W.calls[#W.calls + 1] = 'execute ' .. name
                   if o.what == 'interrupted' then error({ interrupted = true }, 0) end
                   if o.what == 'covered' then b._sv.resource_cost.wood = nil end   -- another hauler banked the rest meanwhile
                end }
   local args = { building = ent('building', { _comps = { ['stonehearth:build2:building'] = b } }), material = 'wood' }
   local ok, err = pcall(W.DO.run, W.DO, ai, ent('hauler'), args)
   local result = ok and 'ok' or (type(err) == 'table' and (err.abort and ('abort: ' .. err.abort) or 'interrupted') or ('error: ' .. tostring(err)))
   local banked = b._sv._banked_resources.wood
   return { st = st, status = st[#st], result = result, banked = banked and banked.count or 0, cost = b._sv.resource_cost.wood,
            kept = item ~= nil and item:is_valid() and W.carrying == item, calls = table.concat(W.calls, ','),
            n = stonehearth_expanded_ace._drop_off_bank_after_putdown }
end
do
   local OFF = off('drop_off_bank_after_putdown')
   local ace, fix = drop_case(OFF, { what = 'normal' }), drop_case({}, { what = 'normal' })
   expect(is_off(ace.status) and fix.status == nil, '194: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.result == 'ok' and fix.result == 'ok' and ace.banked == 4 and fix.banked == 4 and ace.cost == 4 and fix.cost == 4
          and not ace.kept and not fix.kept and fix.n.banked == 1,
          '194: a normal drop-off: banked once, the item used, in both (' .. ace.calls .. ' / ' .. fix.calls .. ')')
   ace, fix = drop_case(OFF, { what = 'interrupted' }), drop_case({}, { what = 'interrupted' })
   expect(ace.result == 'interrupted' and ace.banked == 4 and ace.cost == 4 and ace.kept,
          '194 ACE: an interrupted put-down: banked, the item still carried (delivered and banked again later): banked ' .. ace.banked)
   expect(fix.result == 'interrupted' and fix.banked == 0 and fix.cost == 8 and fix.kept,
          '194 fixed: an interrupted put-down banks nothing, the item still carried: banked ' .. fix.banked .. ', cost ' .. tostring(fix.cost))
   fix = drop_case({}, { what = 'covered' })
   expect(fix.result == 'abort: no carried resource or can no longer be banked' and fix.banked == 0 and fix.kept and fix.n.covered_meanwhile == 1,
          '194 fixed: material covered during the put-down: aborts as ACE\'s check does, nothing banked, the item kept (' .. fix.result .. ')')
   for _, what in ipairs({ 'not_needed', 'no_item' }) do
      ace, fix = drop_case(OFF, { what = what }), drop_case({}, { what = what })
      expect(ace.result == 'abort: no carried resource or can no longer be banked' and fix.result == ace.result and ace.calls == '' and fix.calls == ''
             and ace.banked == 0 and fix.banked == 0, '194 (' .. what .. '): both abort before the put-down (' .. fix.result .. ')')
   end
   -- with PATCH 6 (cost cache) first and PATCH 99 (delivery point gone) after, as ORDER has them
   local three = drop_case({}, { what = 'normal', fixes = { 'building_cost_cache', 'drop_off_bank_after_putdown', 'drop_off_delivery_gone' } })
   expect(three.st[1] == nil and three.st[2] == nil and three.st[3] == nil and three.banked == 4 and three.result == 'ok',
          '194 with PATCH 6 and 99: all three apply, a normal drop-off banks once (' .. tostring(three.st[1]) .. ' / ' .. tostring(three.st[2]) .. ' / ' .. tostring(three.st[3]) .. ')')
   local gone = drop_case({}, { what = 'no_delivery', fixes = { 'building_cost_cache', 'drop_off_bank_after_putdown', 'drop_off_delivery_gone' } })
   expect(gone.result == 'abort: building has no resource delivery entity' and gone.banked == 0 and gone.kept,
          '194 + 99: the delivery point gone: PATCH 99 aborts before anything (' .. gone.result .. ')')
   local inst = drop_case({}, { what = 'interrupted', other_mod = 'installed' })
   expect(inst.status == nil and inst.banked == 0, '194: the other mod installed, ACE\'s run in the slot: applies (' .. tostring(inst.status) .. ')')
   local st = drop_case({}, { what = 'normal', other_mod = 'standin' })
   expect(other_down(st.status, 'v590_bankafter.lua'), '194: the other mod\'s fix in the slot: stands down (' .. tostring(st.status) .. ')')
   local sd = drop_case({}, { what = 'normal', drop_src = shifted(A .. '/ai/actions/fabrication/drop_off_building_material.lua') })
   expect(stood_down(sd.status), '194: a changed drop-off file stands it down: ' .. tostring(sd.status))
   local sb = drop_case({}, { what = 'normal', bldg_src = shifted(A .. '/monkey_patches/ace_building.lua') })
   expect(stood_down(sb.status), '194: a changed ace_building.lua stands it down: ' .. tostring(sb.status))
end

-- o: fixes, bldg_src, other mod ('installed', 'standin': the other mod's fix in the slot, a stand-in that counts the bookings it still
-- finds; 'other': another mod's function there), paused, gone
local function release_case(config, o)
   o = o or {}
   building_world(config, o)
   local found = { calls = 0, booked = 0 }
   if o.other_mod == 'standin' or o.other_mod == 'other' then
      _G.aoc = {}                                                      -- (the other mod loaded)
      W.B.unregister_material_to_be_banked = assert(loadstring('local prev, found = ...; return function(self, id, mat, ...) found.calls = found.calls + 1; '
            .. 'local m = mat or self._registered_materials_by_entity[id]; local t = m and self._registered_materials_to_be_banked[m]; '
            .. 'if t and t[id] then found.booked = found.booked + 1 end; return prev(self, id, mat, ...) end',
            o.other_mod == 'standin' and '@aoc/patches/v679_release_signal.lua' or '@other_mod/building.lua'))(W.B.unregister_material_to_be_banked, found)
   end
   local st = { apply_fixes(o.fixes or { 'material_release_costs_changed' }) }
   local status_log = table.concat(W.log or {}, ' / ')
   local b = building(20)
   if o.paused then b._sv.building_status = 'paused' end
   local h1, h2, h3 = ent('hauler1'), ent('hauler2'), ent('hauler3')
   local ev = 'stonehearth:build2:costs_changed'
   local r = { st = st, status = st[#st] }
   b:register_material_to_be_banked(h1, 'wood', planks(4))
   b:register_material_to_be_banked(h2, 'wood', planks(2))
   r.registered = count_events(ev)
   W.events = {}
   if o.gone then b._entity._valid = false end
   b:unregister_material_to_be_banked(h1:get_id())                  -- by entity id: the material looked up
   r.release1 = count_events(ev)
   W.events = {}
   b:unregister_material_to_be_banked(h1:get_id())                  -- again: nothing booked any more
   b:unregister_material_to_be_banked(h3:get_id(), 'wood')          -- never booked
   r.nothing = count_events(ev)
   W.events = {}
   b:unregister_material_to_be_banked(h2:get_id(), 'wood')          -- with the material given
   r.release2 = count_events(ev)
   r.tables = tostring(next(b._registered_materials_to_be_banked.wood) == nil) .. '/' .. tostring(next(b._registered_materials_by_entity) == nil)
   r.n = stonehearth_expanded_ace._material_release_costs_changed
   r.found, r.log = found, status_log
   return r
end
do
   local ace, fix = release_case(off('material_release_costs_changed')), release_case({})
   expect(is_off(ace.status) and fix.status == nil, '195: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.registered == 2 and fix.registered == 2, '195: a booking sends costs_changed in both (ACE\'s register)')
   expect(ace.release1 == 0 and ace.release2 == 0, '195 ACE: a booking given back sends nothing (' .. ace.release1 .. ', ' .. ace.release2 .. ')')
   expect(fix.release1 == 1 and fix.release2 == 1 and fix.n.sent == 2, '195 fixed: each booking given back sends costs_changed once (' .. fix.release1 .. ', ' .. fix.release2 .. ')')
   expect(ace.nothing == 0 and fix.nothing == 0, '195: a call that gives nothing back sends nothing (' .. fix.nothing .. ')')
   expect(ace.tables == 'true/true' and fix.tables == ace.tables, '195: the booking tables end as ACE\'s (' .. fix.tables .. ')')
   local six = release_case({}, { fixes = { 'building_cost_cache', 'material_release_costs_changed' } })
   expect(six.st[1] == nil and six.st[2] == nil and six.release1 == 1 and six.release2 == 1,
          '195 with PATCH 6 first: both apply, the release still sends (' .. tostring(six.st[1]) .. ' / ' .. tostring(six.st[2]) .. ')')
   local inst = release_case({}, { other_mod = 'installed' })
   expect(inst.status == nil and inst.release1 == 1, '195: the other mod installed, ACE\'s function in the slot: applies (' .. tostring(inst.status) .. ')')
   local paused = release_case({}, { paused = true })
   expect(paused.release1 == 0 and paused.release2 == 0 and paused.n.sent == 0 and paused.n.quiet == 2 and paused.tables == 'true/true',
          '195: a paused building: the bookings are given back, nothing sent (the haulers re-check on building_resumed)')
   local gone = release_case({}, { gone = true })
   expect(gone.release1 == 0 and gone.n.quiet >= 1, '195: the building entity gone: nothing sent, no error')
   -- D.0 (2026-12-12): the other mod installs first; ours goes over its fix (the same fix): ours clears the booking first (ACE's
   -- two writes), so the twin under ours finds none, and ours sends
   local st = release_case({}, { other_mod = 'standin' })
   expect(st.status == nil and st.release1 == 1 and st.release2 == 1 and st.nothing == 0 and st.tables == 'true/true'
          and st.found.calls == 4 and st.found.booked == 0
          and st.log:find('; with another mod\'s fix present: ours goes over its fix of the same bug (v679_release_signal.lua), which then finds no booking', 1, true) ~= nil,
          '195 with the other mod first: ours over the twin sends once per booking, the twin finds none (' .. tostring(st.status) .. ', ' .. st.release1 .. '/' .. st.release2
          .. ', the twin ' .. st.found.calls .. ' calls, ' .. st.found.booked .. ' bookings found)')
   local st6 = release_case({}, { other_mod = 'standin', fixes = { 'building_cost_cache', 'material_release_costs_changed' } })
   expect(st6.st[1] == nil and st6.st[2] == nil and st6.release1 == 1 and st6.release2 == 1 and st6.found.booked == 0 and st6.tables == 'true/true',
          '195 with the other mod first under PATCH 6\'s writer: ours over both, the twin finds no booking (' .. tostring(st6.st[1]) .. ' / ' .. tostring(st6.st[2]) .. ')')
   local sts = release_case({}, { other_mod = 'standin', bldg_src = shifted(A .. '/monkey_patches/ace_building.lua') })
   expect(stood_down(sts.status), '195 with the other mod first, a changed ace_building.lua under the twin: stands down: ' .. tostring(sts.status))
   local om = release_case({}, { other_mod = 'other' })
   expect(stood_down(om.status) and om.release1 == 0, '195: another mod\'s function in the slot: stands down: ' .. tostring(om.status))
   local sd = release_case({}, { bldg_src = shifted(A .. '/monkey_patches/ace_building.lua') })
   expect(stood_down(sd.status), '195: a changed ace_building.lua stands it down: ' .. tostring(sd.status))
end

-- 196 ---------------------------------------------------------------------------------------------------------------------
local FAB = 'stonehearth_ace/ai/actions/fabrication/fabricate_chunk_action.lua'
-- o: fixes, src, other mod
local function filter_case(config, o)
   o = o or {}
   world(config)
   local FC = load(A .. '/ai/actions/fabrication/fabricate_chunk_action.lua', FAB, o.src)
   W.modules['stonehearth:actions:fabricate_chunk'] = FC
   W.modules['stonehearth/ai/actions/fabrication/fabricate_chunk_action.lua'] = FC
   local cls = FC._base_action
   if o.other_mod == 'standin' then cls.start_thinking = twin_standin('v737_chunkfilter.lua', cls.start_thinking) end
   if o.other_mod == 'installed' then _G.aoc = {} end
   local st = { apply_fixes(o.fixes or { 'fabricate_filter_per_player' }) }
   local status_log = table.concat(W.log or {}, ' / ')
   local ai = { CURRENT = { location = Point3(0, 0, 0) } }
   local b1, b2 = ent('builder1', { _work = 'A' }), ent('builder2', { _work = 'A' })
   local a1 = setmetatable({ _start_item_finder = noop }, { __index = cls })
   local a2 = setmetatable({ _start_item_finder = noop }, { __index = cls })
   local chunk_a = ent('chunk_a', { _uri = 'stonehearth:build2:entities:chunk', _player = 'A' })
   local chunk_b = ent('chunk_b', { _uri = 'stonehearth:build2:entities:chunk', _player = 'B' })
   local log_a = ent('log_a', { _player = 'A' })
   local function answers(f) return tostring(f(chunk_a)) .. ',' .. tostring(f(chunk_b)) .. ',' .. tostring(f(log_a)) end
   a1:start_thinking(ai, b1, {})
   a2:start_thinking(ai, b2, {})
   local r = { st = st, status = st[#st], before = answers(a2._filter_fn) }
   b1._work = 'B'                                                    -- the first builder lent to player B
   a1:start_thinking(ai, b1, {})
   a2:start_thinking(ai, b2, {})
   r.after = answers(a2._filter_fn)
   r.first_b = answers(a1._filter_fn)
   r.n = stonehearth_expanded_ace._fabricate_filter_per_player
   r.log = status_log
   return r
end
do
   local ace, fix = filter_case(off('fabricate_filter_per_player')), filter_case({})
   expect(is_off(ace.status) and fix.status == nil, '196: switch 0 off, on by default: ' .. tostring(ace.status) .. ' / ' .. tostring(fix.status))
   expect(ace.before == 'true,false,false' and fix.before == ace.before, '196: before any change: A\'s chunks only, in both (' .. ace.before .. ' / ' .. fix.before .. ')')
   expect(ace.after == 'false,true,false', '196 ACE: after the first builder\'s change, player A\'s builders look for B\'s chunks (' .. ace.after .. ')')
   expect(fix.after == 'true,false,false' and fix.n.made == 2, '196 fixed: A\'s builders still look for A\'s chunks (' .. fix.after .. ', made ' .. tostring(fix.n.made) .. ')')
   expect(ace.first_b == 'false,true,false' and fix.first_b == ace.first_b, '196: the lent builder looks for B\'s chunks in both (' .. fix.first_b .. ')')
   local four = filter_case({}, { fixes = { 'fabricate_chunk_once', 'fabricate_filter_per_player' } })
   expect(four.st[1] == nil and four.st[2] == nil and four.after == 'true,false,false',
          '196 with PATCH 4 first: both apply, A\'s builders keep A\'s chunks (' .. tostring(four.st[1]) .. ' / ' .. tostring(four.st[2]) .. ', ' .. four.after .. ')')
   local inst = filter_case({}, { other_mod = 'installed' })
   expect(inst.status == nil and inst.after == 'true,false,false', '196: the other mod installed, ACE\'s function in the slot: applies (' .. tostring(inst.status) .. ')')
   -- D.0 (2026-12-12): the other mod installs first; ours goes over its fix (the same fix): ours registers the key's filter first,
   -- and the first-wins cache hands it to the function under ours (here a pass-through to ACE's lines)
   local st = filter_case({}, { other_mod = 'standin' })
   expect(st.status == nil and st.before == 'true,false,false' and st.after == 'true,false,false' and st.first_b == 'false,true,false' and st.n.made == 2
          and st.log:find('; with another mod\'s fix present: ours goes over its fix of the same bug (v737_chunkfilter.lua), which then gets our filter', 1, true) ~= nil,
          '196 with the other mod first: ours goes over the twin, A\'s builders keep A\'s chunks (' .. tostring(st.status) .. ', ' .. st.after .. ')')
   local st4 = filter_case({}, { other_mod = 'standin', fixes = { 'fabricate_chunk_once', 'fabricate_filter_per_player' } })
   expect(st4.st[2] == nil and st4.after == 'true,false,false', '196 with the other mod first and PATCH 4: ours still goes over the twin (' .. tostring(st4.st[1]) .. ' / ' .. tostring(st4.st[2]) .. ')')
   local sd = filter_case({}, { src = shifted(A .. '/ai/actions/fabrication/fabricate_chunk_action.lua') })
   expect(stood_down(sd.status), '196: a changed ACE file stands it down: ' .. tostring(sd.status))
end

-- registration: the seven 0.99.2 fixes in LATE_FIXES, APPLY and ORDER; 197 on by default --------------------------------
do
   world({})
   local m = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})') or ''
   local names = { 'roots_release_after_load', 'skep_timer_saved', 'restock_extra_items_compact', 'drop_off_bank_after_putdown',
                   'material_release_costs_changed', 'fabricate_filter_per_player', 'egg_hunt_spacing' }
   local missing = {}
   for _, name in ipairs(names) do
      if type(m._late_test[name]) ~= 'function' or m._fixes[name] ~= m._late_test[name] or not order_block:find("'" .. name .. "'", 1, true) then
         missing[#missing + 1] = name
      end
   end
   expect(#missing == 0, 'all 7 in LATE_FIXES, APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
   local p194, p99 = order_block:find("'drop_off_bank_after_putdown'", 1, true), order_block:find("'drop_off_delivery_gone'", 1, true)
   expect(p194 and p99 and p194 < p99, '194 comes before PATCH 99 in ORDER (99 wraps its copy)')
   local status = m._late_test.egg_hunt_spacing()
   expect(not (type(status) == 'string' and status:find('off (', 1, true) == 1), '197 is on by default (no "off" line): ' .. tostring(status))
   world({ ['mods.stonehearth.stonehearth_expanded_egg_hunt_spacing'] = 0 })
   local m0 = load_mod()
   local off = m0._late_test.egg_hunt_spacing()
   expect(type(off) == 'string' and off:find('off (mods.stonehearth.stonehearth_expanded_egg_hunt_spacing = 0', 1, true) == 1,
          '197 is off with its switch at 0: ' .. tostring(off))
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
