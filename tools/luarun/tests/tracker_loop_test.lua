-- Offline test for stonehearth_expanded_aifix tracker_loop (exact; docs\timer_split_item26.md, 1.1 small-wins item 1).
-- Loads the REAL radiant time_tracker_controller.lua and timer_controller.lua (radiant.smod 1.1.0.949), radiant.xpcall and
-- radiant.default_xpcall_handler from the real commons.lua (lines 51-69 at their own line numbers, so the span checks see
-- stock), stonehearth_expanded_aifix_server.lua and stonehearth_expanded_bugfix_server.lua (clock_repair).
-- The engine's NonPersistentTimer is modelled the way luabind 0.9.1 makes it (third_party\re_src\luabind-0.9.1, checked
-- against the decompile): instances are userdata (newproxy) sharing one instance metatable whose __index looks the key
-- up in the instance's environment table - the class's method table, or a table of the instance's own after a field was
-- set on that instance - and then in that table's metatable; the class object is a userdata whose __index reads only the
-- class's default table (plain .def methods are not in it: "no static 'is_active' in class 'NonPersistentTimer'"), whose
-- __newindex writes both tables, and whose __call makes an instance. fire works as NonPersistentTimer::fire 0x1608340.
--  A  random worlds, stock vs patched, the whole trace equal: three trackers (gamestate 50, calendar 1.5, realtime 0.05,
--     the realtime one driven by increment_now), persistent (TimerController) and non-persistent timers mixed; callbacks
--     that create, destroy, reset, re-time and directly fire timers, raise errors of every kind (string, object with
--     __tostring, nil, runtime error, radiant_policy_rethrow), run set_now / increment_now of another tracker (nested, up
--     to 3 deep) or of their own tracker (stock's assert), strip a controller's methods (destroyed controller), switch
--     _timer_stats, replace radiant.xpcall (a wrapper, or one that keeps the function and calls it next frame) and the
--     default handler. Per world at random: NonPersistentTimer methods replaced on the class between frames by
--     call-recording wrappers, timer_stats, always_clear_timers, verify, clock_repair loaded (both required_loaded
--     orders), ln_probe's wrappers (set_timer / TimerController.fire at load, set_now / increment_now late), radiant.xpcall
--     wrapped before load, a 32-bit clock wrap, a controller whose __index raises, and mixed buckets: other kinds of
--     timer put straight into the buckets as a save restores them (a DataStore without its controller: no is_active,
--     the in-game failure of 2026-12-03; another luabind class with timer methods of its own; a userdata that is no
--     luabind object, every lookup on it traced). Traced: every fire (timer, tracker, now), every reported error, every
--     error thrown out of set_now and the state it leaves behind, the recorded method calls, and every 10 frames each
--     tracker's _sv (buckets in order, _now, _last_bucket_processed, _buckets_per_interval to 17 digits, _next_timers,
--     _timer_stats) and every timer's engine state. Error positions inside set_now name the file (stock's or ours), so
--     "<file>:<line>:" of those two files is normalised; everything else must be equal byte for byte.
--  B  coexistence with clock_repair in both required_loaded orders: both applied, increment_now is clock_repair's,
--     set_now is ours (installed at the first game loop); ln_probe's late set_now wrapper before the first game loop
--     makes tracker_loop stand down (stock)
--  C  self-check: a per-instance fire on the first fast-path timer -> stood down, stock-equal; verify = true catches a
--     per-instance method on a later timer and an instance of a class derived from NonPersistentTimer (stock lookups
--     for them, counted), stock-equal
--  E  one bucket holding NonPersistentTimers, a TimerController, a naked DataStore, another luabind class and a foreign
--     userdata: stock-equal and no error; plus a NonPersistentTimer without its C++ object / a table whose is_active is
--     NonPersistentTimer's function: the same luabind error out of set_now as stock, the same state left behind
--  D  switches: on by default, on / off values, the other mod without ACE (applied), moved stock span, no NonPersistentTimer; the class-lookup log line
--  L  documented limits (not stock-equal, by design): a per-instance method or a derived class without verify; a class
--     method replaced from inside a callback (is_active: only that timer's requeue check misses it; fire: from that
--     tracker's next set_now)
--  M  mutations of the port: each must make A-E fail
-- Usage: luarun.exe <lua dll> tracker_loop_test.lua <time_tracker_controller.lua> <timer_controller.lua> <commons.lua>
--        <stonehearth_expanded_aifix_server.lua> <stonehearth_expanded_bugfix_server.lua> [seeds] [mutation | - | none]
--   seeds: A's worlds (default 200; the mutation runs use 40). mutation: run only that one (it must FAIL); "none" skips M.
local TT_PATH, TC_PATH, CM_PATH, AI_PATH, BF_PATH = arg[1], arg[2], arg[3], arg[4], arg[5]
local SEEDS = tonumber(arg[6] or '') or 200
local ONE_MUT = (arg[7] ~= nil and arg[7] ~= '-' and arg[7] ~= '') and arg[7] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local TT_SRC, TC_SRC, CM_SRC, AI_SRC0, BF_SRC = read(TT_PATH), read(TC_PATH), read(CM_PATH), read(AI_PATH), read(BF_PATH)
local AI_SRC = AI_SRC0
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox
local FRAMES = 150

-- radiant.default_xpcall_handler (51-62) + radiant.xpcall (64-69) at their real line numbers
local CM_CHUNK
do
   local lines = {}
   for l in (CM_SRC .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   assert(lines[51] == 'function radiant.default_xpcall_handler(error_message)' and lines[64] == 'function radiant.xpcall(fn, error_handler)'
         and lines[69] == 'end', 'commons.lua is not the stock 1.1.0.949 file')
   local body = {}
   for i = 1, 50 do body[i] = '' end
   for i = 51, 69 do body[i] = lines[i] end
   CM_CHUNK = table.concat(body, '\n')
end

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end
local function norm(m)
   m = tostring(m)
   m = m:gsub('radiant/controllers/time_tracker_controller%.lua:%d+:', 'SETNOW:')
   m = m:gsub('stonehearth_expanded_aifix_server%.lua:%d+:', 'SETNOW:')
   return m
end
local function has(W, s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return true end end return false end
local function count_lines(W, s) local n = 0; for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then n = n + 1 end end return n end

-- ---- the luabind model of _radiant.sim.NonPersistentTimer ---------------------------------------------------------------
local function make_npt(W, o)
   local m_table, default_table = {}, {}
   local st = setmetatable({}, { __mode = 'k' })        -- instance -> the C++ object's fields
   local env = setmetatable({}, { __mode = 'k' })       -- instance -> its luabind environment table
   W.npt_state, W.m_table, W.npt_env = st, m_table, env
   local BASE = newproxy(true)
   local IMT = getmetatable(BASE)                       -- the one instance metatable of every C++ class
   IMT.__luabind_class = true
   IMT.__index = function(obj, key)                     -- get_instance_value (object_rep.cpp:148; 0x10DA2C0)
      local e = env[obj]
      local v = rawget(e, key)
      if v == nil then
         local mt = getmetatable(e)
         if mt ~= nil then v = rawget(mt, key) end
      end
      return v
   end
   IMT.__newindex = function(obj, key, value)           -- set_instance_value: the instance gets a table of its own
      local e = env[obj]
      if getmetatable(e) == nil then
         local own = setmetatable({}, e)
         env[obj] = own
         e = own
      end
      rawset(e, key, value)
   end
   IMT.__tostring = function() return 'NonPersistentTimer' end
   local function self_of(obj)                          -- luabind's argument match (no position in its message)
      local s = st[obj]
      if s == nil then error('No matching overload found, candidates:\n(NonPersistentTimer const&)', 0) end
      return s
   end
   function m_table.is_active(obj) return self_of(obj).fn ~= nil end
   function m_table.get_expire_time(obj) return self_of(obj).expire end
   function m_table.get_duration(obj) return self_of(obj).duration end
   function m_table.set_duration(obj, d) self_of(obj).duration = d end
   function m_table.get_reason(obj) self_of(obj); return "C++ NonPersistentTimer don't store reasons for perf." end
   function m_table.reset(obj, now) local s = self_of(obj); s.expire = now + s.duration end
   function m_table.destroy(obj) self_of(obj).fn = nil end
   function m_table.fire(obj, now)                      -- NonPersistentTimer::fire 0x1608340
      local s = self_of(obj)
      if type(now) ~= 'number' then error('No matching overload found, candidates:\nvoid fire(NonPersistentTimer&,double)', 0) end
      if s.fn ~= nil then
         local fn = s.fn
         if s.repeating then s.expire = now + s.duration else s.fn = nil end
         fn()
      end
   end
   local CLS = newproxy(true)
   local CMT = getmetatable(CLS)
   CMT.__index = function(_, key)                       -- class_rep::static_class_gettable (0x10E4BE0)
      local v = default_table[key]
      if v ~= nil then return v end
      error(string.format("no static '%s' in class '%s'", tostring(key), 'NonPersistentTimer'), 0)
   end
   CMT.__newindex = function(_, key, value)             -- class_rep::lua_settable_dispatcher
      rawset(m_table, key, value)
      rawset(default_table, key, value)
   end
   CMT.__call = function(_, fn, start, duration, repeating)
      local obj = newproxy(BASE)
      st[obj] = { fn = fn, expire = start + duration, duration = duration, repeating = repeating }
      env[obj] = m_table
      return obj
   end
   if o.class_methods then for k, v in pairs(m_table) do default_table[k] = v end end
   W.npt_orig = { is_active = m_table.is_active, get_expire_time = m_table.get_expire_time, fire = m_table.fire }
   -- other luabind objects (the same instance metatable, their own class tables)
   local ds_table = {}                                  -- a DataStore left without its Lua controller: no is_active
   function ds_table.get_controller() return nil end
   local ot_state = setmetatable({}, { __mode = 'k' })
   local function ot_self(obj)
      local s = ot_state[obj]
      if s == nil then error('No matching overload found, candidates:\n(OtherTimer const&)', 0) end
      return s
   end
   local ot_table = {}                                  -- another class with timer methods of its own
   function ot_table.is_active(obj) return ot_self(obj).fn ~= nil end
   function ot_table.get_expire_time(obj) return ot_self(obj).expire end
   function ot_table.get_reason(obj) ot_self(obj); return 'OtherTimer' end
   function ot_table.fire(obj, now) local s = ot_self(obj); local fn = s.fn; s.fn = nil; if fn then fn(now) end end
   local derived = {}                                   -- a class derived from NonPersistentTimer (none in the game):
   for k, v in pairs(m_table) do derived[k] = v end     -- luabind copies the base's methods into its table
   derived.fire = function(obj, now) W.T('DF ' .. tostring(W.label[obj])); return m_table.fire(obj, now) end
   function W.lb_new(kind, s)
      local obj = newproxy(BASE)
      if kind == 'ds' then env[obj] = ds_table
      elseif kind == 'ot' then env[obj] = ot_table; ot_state[obj] = s
      elseif kind == 'dead' then env[obj] = m_table    -- a NonPersistentTimer userdata without its C++ object
      elseif kind == 'derived' then env[obj] = derived; st[obj] = s
      else error('lb_new: ' .. tostring(kind)) end
      return obj
   end
   return CLS
end

local function make_fx(W, id, expire)                  -- a userdata that is no luabind object, with timer methods
   local u = newproxy(true)
   local s = { active = true, expire = expire }
   local methods = {
      is_active = function() return s.active end,
      get_expire_time = function() return s.expire end,
      get_reason = function() return 'fx' end,
      fire = function(_, now) W.T(string.format('FXF %s %.17g', id, now)); s.active = false end,
   }
   getmetatable(u).__index = function(_, k) W.T('FX ' .. id .. ' ' .. tostring(k)); return methods[k] end   -- every lookup traced
   return u
end

-- ---- one world ------------------------------------------------------------------------------------------------------------
local TRACKERS = { 'gs', 'cal', 'rt' }
local DUR = { gs = { 0, 25, 50, 50, 100, 150, 200, 75, 333, 1000 }, cal = { 0, 0.75, 1.5, 3, 4.5, 6, 10, 2.25 },
              rt = { 0, 0.05, 0.1, 0.25, 0.5, 1, 0.3 } }
local MAX_TIMERS = 400

local function new_world(o, patched)
   local W = { o = o, patched = patched, trace = {}, modlog = {}, label = setmetatable({}, { __mode = 'k' }), live = {},
               next_id = 0, listeners = {}, loop_once = {}, clock = 1000, deferred = {}, depth = 0, frame = 0,
               pf = 0, pc = 0, pl = 0, xmode = 'stock', hmode = 'stock', ov = {} }
   local function T(s) W.trace[#W.trace + 1] = s end
   W.T = T
   _G.aoc = o.other_mod and {} or nil
   _G.stonehearth_expanded_aifix = nil
   _G.stonehearth_expanded_bugfix = nil
   _G.class = function()
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local obj = setmetatable({}, cls); if obj.__init then obj:__init(...) end; return obj end })
   end
   local NPT = make_npt(W, o)
   W.NPT = NPT
   _G._radiant = o.no_npt and { sim = {}, client = {} } or { sim = { NonPersistentTimer = NPT } }   -- (TT line 1 falls back to _radiant.client)
   _G._host = { report_error = function(_, m) T('R ' .. norm(m)) end }
   local cfg = {}
   for k, v in pairs(o.cfg or {}) do cfg[k] = v end
   if not o.default_switch and cfg['mods.stonehearth_expanded_aifix.tracker_loop'] == nil then
      cfg['mods.stonehearth_expanded_aifix.tracker_loop'] = true      -- (on by default; D checks the default)
   end
   _G.radiant = {
      log = { write_ = function(_, _, m) W.modlog[#W.modlog + 1] = m end,
              create_logger = function() return { error = function(_, fmt, ...) T('LOGERR ' .. string.format(fmt, ...)) end } end },
      util = { get_global_config = function(k, d) local v = cfg[k]; if v == nil then return d end; return v end },
      events = {
         listen = function(_, ev, a, b) local l = W.listeners[ev] or {}; W.listeners[ev] = l; l[#l + 1] = { a = a, b = b } end,
         listen_once = function(_, ev, a, b) local l = W.listeners[ev] or {}; W.listeners[ev] = l; l[#l + 1] = { a = a, b = b } end,
      },
      on_game_loop_once = function(reason, cb) W.loop_once[#W.loop_once + 1] = { reason = reason, cb = cb } end,
      on_game_loop = function() end,
      get_realtime = function() return W.clock end,
      set_decoda_break_on_error = function() end,
      inc2d = function(t, k1, k2) local r = t[k1]; if not r then r = {}; t[k1] = r end; r[k2] = (r[k2] or 0) + 1 end,
      set_realtime_interval = function() end,
      invoke = function() error('no bindings in this test') end,
      check_binding_load = function() return true end,
      class = function() local c = {}; c.__index = c; return c end,
      create_controller = function(name, ...)
         assert(name == 'radiant:controllers:timer')
         local c = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, W.TC)
         c:create(...)
         return c
      end,
   }
   radiant.mods = { require = function(p) if p == 'radiant.controllers.time_tracker_controller' then return W.TT end return nil end }
   assert(loadstring(CM_CHUNK, '@radiant/modules/commons.lua'))()
   W.stock_rx, W.stock_h = radiant.xpcall, radiant.default_xpcall_handler
   W.TT = assert(loadstring(o.moved and ('-- moved\n' .. TT_SRC) or TT_SRC, '@radiant/controllers/time_tracker_controller.lua'))()
   W.TC = assert(loadstring(TC_SRC, '@radiant/controllers/timer_controller.lua'))()
   if o.stats then W.TC.get_reason = function() return 'TimerController' end end   -- (stock's has none: with stats on it throws)
   W.stock_set_now, W.stock_inc = W.TT.set_now, W.TT.increment_now
   if o.probe then                                      -- ln_probe (hook/src/lua_native.h) at load: set_timer + TimerController.fire
      local ost, ofire = W.TT.set_timer, W.TC.fire
      W.TT.set_timer = function(self, reason, duration, fn, repeating, persistent)
         if not persistent and type(fn) == 'function' then
            local f = fn
            fn = function(...) W.pf = W.pf + 1; return f(...) end
         end
         return ost(self, reason, duration, fn, repeating, persistent)
      end
      W.TC.fire = function(self, ...) W.pc = W.pc + 1; return ofire(self, ...) end
   end
   if o.rx_at_load then                                 -- somebody's radiant.xpcall wrapper before our mods load
      local rx = radiant.xpcall
      radiant.xpcall = function(fn, h) T('RXL'); return rx(fn, h) end
      W.stock_rx = radiant.xpcall
   end
   for _, name in ipairs(TRACKERS) do
      local tr = setmetatable({ _sv = {} }, W.TT)
      tr:initialize()
      tr:create(name, name == 'gs' and 50 or name == 'cal' and 1.5 or 0.05)
      W[name] = tr
   end
   W.now = { gs = 0, cal = 0 }
   -- the mods, then radiant:required_loaded in registration order
   local mods = {}
   if patched then mods[#mods + 1] = 'ai' end
   if o.bugfix == 'aifix_first' then mods[#mods + 1] = 'bf' elseif o.bugfix == 'bugfix_first' then table.insert(mods, 1, 'bf') end
   for _, m in ipairs(mods) do
      if m == 'ai' then assert(loadstring(AI_SRC, '@stonehearth_expanded_aifix_server.lua'))()
      else assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))() end
   end
   for _, l in ipairs(W.listeners['radiant:required_loaded'] or {}) do
      if l.b then l.b(l.a) else l.a() end
   end
   return W
end

local function first_game_loop(W)
   local list = W.loop_once
   W.loop_once = {}
   for _, e in ipairs(list) do
      local ok, err = pcall(e.cb)
      if not ok then W.modlog[#W.modlog + 1] = 'game loop callback error (' .. tostring(e.reason) .. '): ' .. tostring(err) end
   end
end

local function late_wrap(W)                             -- ln_probe's late probes: set_now + increment_now
   local s, inc = W.TT.set_now, W.TT.increment_now
   W.TT.set_now = function(self, now) W.pl = W.pl + 1; return s(self, now) end
   W.TT.increment_now = function(self, d) W.pl = W.pl + 1; return inc(self, d) end
end

local function lab(W, x) local l = W.label[x]; if l then return tostring(l) end; return '?' .. type(x) end

local function make_timer(W, persistent, tn, d, rep)
   local r = W.r
   tn = tn or TRACKERS[r(3)]
   if persistent == nil then persistent = r(10) <= 4 end
   d = d or DUR[tn][r(#DUR[tn])]
   if rep == nil then rep = r(3) == 1 end
   W.next_id = W.next_id + 1
   local id = W.next_id
   local timer = W[tn]:set_timer('t' .. id, d, function(...) W.on_fire(W, id, tn, ...) end, rep, persistent)
   W.label[timer] = id
   W.live[id] = { timer = timer, tn = tn, persistent = persistent, rep = rep }
   W.T(string.format('MK %d %s %s %s %s', id, tn, tostring(d), tostring(rep), tostring(persistent)))
   return timer, id
end

-- a timer of another kind put straight into a bucket (as a save restores it): 'ds' a DataStore without its controller
-- (no is_active: stock skips it), 'ot' another luabind class with its own timer methods, 'fx' a userdata that is no
-- luabind object (its lookups traced), 'dead' a NonPersistentTimer without its C++ object, 'alias' a table whose
-- is_active is NonPersistentTimer's function (both raise in stock), 'derived' a class derived from NonPersistentTimer
local function inject(W, kind, tn, index, expire_at)
   local sv = W[tn]._sv
   if sv._next_timers ~= nil then return nil end        -- (a tracker stuck after an error)
   W.nx = (W.nx or 0) + 1
   local id = 'x' .. W.nx
   local d = DUR[tn][W.r(#DUR[tn])]
   local expire = expire_at or sv._now + d
   local obj
   if kind == 'ds' then obj = W.lb_new('ds')
   elseif kind == 'ot' then obj = W.lb_new('ot', { fn = function(now) W.T(string.format('OTF %s %.17g', id, now)) end, expire = expire })
   elseif kind == 'fx' then obj = make_fx(W, id, expire)
   elseif kind == 'dead' then obj = W.lb_new('dead')
   elseif kind == 'alias' then obj = { is_active = W.npt_orig.is_active }
   elseif kind == 'derived' then
      obj = W.lb_new('derived', { fn = function() W.T('DFN ' .. id) end, expire = expire, duration = d, repeating = false })
   end
   W.label[obj] = id
   local i = index or math.max(math.floor(expire / sv._bucket_size), sv._last_bucket_processed)
   local b = sv._buckets[i]
   if not b then b = {}; sv._buckets[i] = b end
   b[#b + 1] = obj
   W.T(string.format('X %s %s %s %.17g', id, kind, tn, i))
   return obj
end

local function pick(W) if W.next_id == 0 then return nil end return W.live[W.r(W.next_id)] end

local function set_xmode(W, mode)
   W.xmode = mode
   if mode == 'stock' then radiant.xpcall = W.stock_rx
   elseif mode == 'wrap' then radiant.xpcall = function(fn, h) W.T('CX'); return W.stock_rx(fn, h) end
   else radiant.xpcall = function(fn) W.T('CD'); W.deferred[#W.deferred + 1] = fn; return true end end
end
local function set_hmode(W, mode)
   W.hmode = mode
   if mode == 'stock' then radiant.default_xpcall_handler = W.stock_h
   else radiant.default_xpcall_handler = function(m) W.T('CH ' .. norm(m)); return m end end
end

local function nested(W, f)                             -- a nested call whose error reaches the callback's xpcall unchanged
   W.depth = W.depth + 1
   local ok, err = pcall(f)
   W.depth = W.depth - 1
   if not ok then error(err, 0) end
end

local function on_fire(W, id, tn)
   local r, o = W.r, W.o
   W.T(string.format('F %d %s %.17g', id, tn, W[tn]._sv._now))
   if r(100) <= 30 and W.next_id < MAX_TIMERS then
      for _ = 1, r(2) do make_timer(W) end
   end
   if r(100) <= 10 then local t = pick(W); if t and getmetatable(t.timer) ~= nil then t.timer:destroy() end end
   if r(100) <= 8 then local t = pick(W); if t and getmetatable(t.timer) ~= nil then t.timer:reset(W[t.tn]._sv._now) end end
   if r(100) <= 5 then
      local t = pick(W)
      if t and t.rep and getmetatable(t.timer) ~= nil then t.timer:set_duration(DUR[t.tn][r(#DUR[t.tn])]) end
   end
   if r(100) <= 3 and W.depth < 3 then            -- fire another timer directly
      local t = pick(W)
      if t then nested(W, function() t.timer:fire(W[t.tn]._sv._now) end) end
   end
   if r(100) <= 2 then local t = pick(W); if t then W.T('ITT ' .. tostring(W[tn]:is_tracking_timer(t.timer))) end end
   if r(100) <= 8 and W.depth < 3 then            -- set_now / increment_now of a tracker (its own: stock's assert)
      local tn2 = TRACKERS[r(3)]
      if tn2 == 'rt' then
         local d = 0.05 * r(3)
         nested(W, function() W.rt:increment_now(d) end)
      else
         local step = tn2 == 'gs' and 25 * (r(3) - 1) or 0.75 * (r(3) - 1)
         W.now[tn2] = W.now[tn2] + step
         local now2 = W.now[tn2]
         nested(W, function() W[tn2]:set_now(now2) end)
      end
   end
   if not o.always_clear and r(100) <= 2 then     -- a destroyed controller: no methods left
      local t = pick(W); if t and t.persistent then setmetatable(t.timer, nil) end
   end
   if o.stats and r(100) <= 3 then
      local tr = W[TRACKERS[r(3)]]
      if tr._timer_stats then tr._timer_stats = nil else tr:start_collecting_stats(1000) end
   end
   if o.xpcall_games then
      if r(100) <= 3 then set_xmode(W, ({ 'stock', 'wrap', 'defer' })[r(3)]) end
      if r(100) <= 3 then set_hmode(W, r(2) == 1 and 'stock' or 'custom') end
   end
   if r(100) <= 6 then
      local k = r(5)
      if k == 1 then error('boom ' .. id)
      elseif k == 2 then error('quiet radiant_policy_rethrow ' .. id)
      elseif k == 3 then error(setmetatable({}, { __tostring = function() return 'error object ' .. id end }))
      elseif k == 4 then error(nil)
      else local x = nil; local _ = x.field
      end
   end
end

local dump
local function top(W, name, f)
   local ok, err = pcall(f)
   if not ok then
      W.T('THROW ' .. W.frame .. ' ' .. name .. ' ' .. norm(err))
      dump(W, 'throw')                                 -- the state an error out of set_now leaves behind
   end
end

function dump(W, tag)
   local T = W.T
   for _, tn in ipairs(TRACKERS) do
      local sv = W[tn]._sv
      local keys = {}
      for k in pairs(sv._buckets) do keys[#keys + 1] = k end
      table.sort(keys)
      local parts = {}
      for _, k in ipairs(keys) do
         local b = sv._buckets[k]
         local ids = {}
         for j = 1, #b do ids[j] = lab(W, b[j]) end
         parts[#parts + 1] = string.format('%.17g', k) .. '=' .. table.concat(ids, ',')
      end
      local stats = '-'
      if W[tn]._timer_stats then
         local s = {}
         for reason, c in pairs(W[tn]._timer_stats) do s[#s + 1] = reason .. ':' .. tostring(c.fire_count) .. '/' .. tostring(c.misfire_count) end
         table.sort(s)
         stats = table.concat(s, ';')
      end
      T(string.format('D %s %s now=%.17g last=%.17g bpi=%.17g next=%s stats=%s %s', tag, tn, sv._now, sv._last_bucket_processed,
            sv._buckets_per_interval, sv._next_timers and tostring(#sv._next_timers) or 'nil', stats, table.concat(parts, ' ')))
   end
   local parts = {}
   for id = 1, W.next_id do
      local t = W.live[id]
      if t.persistent then
         local sv = rawget(t.timer, '_sv')
         parts[#parts + 1] = string.format('%d:%s:%.17g:%s', id, tostring(rawget(sv, '_fn') ~= nil), rawget(sv, '_expire_time') or -1,
               tostring(rawget(sv, '_duration')))
      else
         local s = W.npt_state[t.timer]
         parts[#parts + 1] = string.format('%d:%s:%.17g:%s', id, tostring(s.fn ~= nil), s.expire, tostring(s.duration))
      end
   end
   T('E ' .. tag .. ' ' .. table.concat(parts, ' '))
end

local function between_frames(W)
   local r, o = W.r, W.o
   for _, fn in ipairs(W.deferred) do              -- radiant.xpcall that kept its function
      local ok, err = pcall(fn)
      W.T('DR ' .. tostring(ok) .. ' ' .. norm(err))
   end
   W.deferred = {}
   if W.next_id < MAX_TIMERS then for _ = 1, r(4) - 1 do make_timer(W) end end
   if o.override then                              -- NonPersistentTimer methods replaced on the class (between set_nows)
      for _, name in ipairs({ 'is_active', 'get_expire_time', 'fire' }) do
         if r(5) == 1 then
            if W.ov[name] then
               W.NPT[name] = W.npt_orig[name]
               W.ov[name] = nil
            else
               local orig, tag = W.npt_orig[name], name:sub(1, 2)
               local f = function(obj, ...) W.T(tag .. ' ' .. lab(W, obj)); return orig(obj, ...) end
               W.NPT[name] = f
               W.ov[name] = f
            end
         end
      end
   end
   if o.angry and W.frame == 40 then               -- a destroyed controller whose __index raises (lifetime tracking)
      for id = 1, W.next_id do
         local t = W.live[id]
         if t.persistent and getmetatable(t.timer) ~= nil then
            setmetatable(t.timer, { __index = function(_, k) error('destroyed controller used: ' .. tostring(k), 0) end })
            break
         end
      end
   end
   if o.mixed and r(5) == 1 then                   -- other kinds of timer in the buckets (A)
      local kinds = o.always_clear and { 'ot', 'fx' } or { 'ds', 'ot', 'fx' }   -- (always_clear calls is_active on all)
      inject(W, kinds[r(#kinds)], TRACKERS[r(3)])
   end
   if o.derived_at and W.frame == o.derived_at then   -- an instance of a class derived from NonPersistentTimer (C3 / L3)
      for _, tn in ipairs({ 'cal', 'rt', 'gs' }) do
         if W[tn]._sv._next_timers == nil then inject(W, 'derived', tn); break end
      end
   end
   if o.inst_at and W.frame == o.inst_at then      -- a field set on one NonPersistentTimer instance (C2 / L1)
      local tn = 'cal'                             -- a repeating timer on a tracker that still runs (an error out of
      for _, name in ipairs({ 'cal', 'rt', 'gs' }) do -- set_now leaves _next_timers set: that tracker asserts from then on)
         if W[name]._sv._next_timers == nil then tn = name; break end
      end
      local timer, id = make_timer(W, false, tn, DUR[tn][3], true)
      local orig = W.npt_orig.fire
      timer.fire = function(obj, now) W.T('IF ' .. lab(W, obj)); return orig(obj, now) end
      W.T('INST ' .. id)
   end
end

local function frame_step(W, frame)
   local r, o = W.r, W.o
   W.frame, W.clock, W.depth = frame, W.clock + 1, 0
   between_frames(W)
   if o.probe and frame == o.late_at then late_wrap(W) end
   local sp = ({ 0, 1, 1, 2, 4 })[r(5)]
   local gstep = 50 * sp + (r(10) == 1 and r(49) or 0)
   top(W, 'gs', function() W.now.gs = W.now.gs + gstep; W.gs:set_now(W.now.gs) end)
   if frame == 1 then first_game_loop(W) end
   local cstep = 1.5 * sp + (r(8) == 1 and 0.25 or 0)
   top(W, 'cal', function() W.now.cal = W.now.cal + cstep; W.cal:set_now(W.now.cal) end)
   local d = 0.05 + (r(21) - 11) / 1000
   if r(60) == 1 then d = -0.3 end
   if o.wrap and frame == 70 then d = -4294967.246 end
   top(W, 'rt', function() W.rt:increment_now(d) end)
   if frame % 10 == 0 then dump(W, tostring(frame)) end
end

local function run_world(seed, o, patched)
   local W = new_world(o, patched)
   W.on_fire = on_fire
   W.r = make_rng(seed)
   if o.first_inst then                            -- C: a per-instance fire on the first userdata timer met after install
      local timer, id = make_timer(W, false, 'cal', 0, true)
      timer.fire = function(obj, now) W.T('IF ' .. lab(W, obj)); return W.npt_orig.fire(obj, now) end
   end
   for _ = 1, 25 + W.r(20) do make_timer(W) end
   if o.mixed_bucket then                          -- E: one calendar bucket holding every kind, met at the first set_now
      make_timer(W, false, 'cal', 3, false)        -- (bucket floor(3 / 1.5) = 2)
      make_timer(W, true, 'cal', 3, false)
      for _, kind in ipairs({ 'ds', 'ot', 'fx' }) do inject(W, kind, 'cal', 2, 3) end
      make_timer(W, false, 'cal', 3, true)
      if o.mixed_bucket ~= 'none' then inject(W, o.mixed_bucket, 'cal', 2, 3) end
      make_timer(W, false, 'cal', 3, false)
   end
   if o.probe and o.late_at == 0 then late_wrap(W) end
   for frame = 1, FRAMES do frame_step(W, frame) end
   W.T('PROBE ' .. W.pf .. ' ' .. W.pc .. ' ' .. W.pl)
   dump(W, 'end')
   return W
end

local function compare(a, b, what)
   local n = math.max(#a, #b)
   for i = 1, n do
      if a[i] ~= b[i] then
         local ctx = {}
         for j = math.max(1, i - 3), math.min(n, i + 1) do
            ctx[#ctx + 1] = string.format('  [%d] stock:   %s\n  [%d] patched: %s', j, tostring(a[j]):sub(1, 300), j, tostring(b[j]):sub(1, 300))
         end
         error('FAILED: ' .. what .. ': traces differ at line ' .. i .. ' of ' .. #a .. '/' .. #b .. '\n' .. table.concat(ctx, '\n'), 0)
      end
   end
end
local function expect(c, m, W) if not c then error('FAILED: ' .. m .. (W and ('\n  mod log: ' .. table.concat(W.modlog, ' / ')) or ''), 0) end end

local function opts_for(seed)
   local r = make_rng(seed * 7919 + 13)
   local o = {
      override = r(10) <= 4, probe = r(10) <= 2, stats = r(10) <= 2, always_clear = r(10) == 1, verify = r(10) <= 2,
      rx_at_load = r(10) == 1, angry = r(15) == 1, xpcall_games = r(10) <= 5, wrap = r(10) <= 3,
   }
   o.late_at = r(2) == 1 and 20 or 60
   o.mixed = r(10) <= 6
   local b = r(3)
   o.bugfix = b == 2 and 'aifix_first' or b == 3 and 'bugfix_first' or nil
   o.cfg = { ['mods.stonehearth.always_clear_timers'] = o.always_clear, ['mods.stonehearth_expanded_aifix.verify'] = o.verify }
   return o
end

-- the patched world's own checks
local function check_patched(Wp, o, what)
   local AI = 'stonehearth_expanded_aifix: tracker_loop: '
   expect(has(Wp, AI .. 'applied'), what .. ': applied', Wp)
   expect(has(Wp, AI .. "NonPersistentTimer.is_active on the class raises: no static 'is_active' in class 'NonPersistentTimer'"),
         what .. ': class lookup logged', Wp)
   if o.bugfix then
      expect(has(Wp, 'stonehearth_expanded_bugfix: clock_repair: applied'), what .. ': clock_repair applied next to tracker_loop', Wp)
      expect(Wp.TT.increment_now ~= Wp.stock_inc, what .. ': increment_now is clock_repair\'s', Wp)
   end
   local S = stonehearth_expanded_aifix._tracker_loop
   local c = S.counts()
   if o.probe and o.late_at == 0 then
      expect(has(Wp, AI .. 'NOT installed (TimeTracker.set_now was replaced after load)') and not S.installed and c.set_now == 0,
            what .. ': stands down when set_now was wrapped before the first game loop', Wp)
      return c
   end
   expect(has(Wp, AI .. 'installed at the first game loop') and S.installed, what .. ': installed', Wp)
   if not o.probe then                            -- (ln_probe wraps set_now late)
      expect(Wp.TT.set_now == stonehearth_expanded_aifix._tracker_loop_set_now, what .. ': set_now is ours', Wp)
   end
   if o.first_inst then
      expect(has(Wp, AI .. "stood down (a real NonPersistentTimer's is_active / get_expire_time / fire are not the probe's)")
            and c.state == 'off' and c.stock_calls > 0, what .. ': self-check stood down', Wp)
      return c
   end
   expect(has(Wp, AI .. 'patched code is running (self-check passed') and c.state == 'on' and c.fast > 0 and c.fast_fired > 0,
         what .. ': running on the fast path', Wp)
   expect(count_lines(Wp, AI .. 'running; ') >= 2, what .. ': minute lines', Wp)
   if o.verify and not o.inst_at and not o.derived_at then expect(c.mismatches == 0, what .. ': no verify mismatch', Wp) end
   return c
end

-- ---- the suite (A-D); returns counts ----------------------------------------------------------------------------------------
local function suite(nseeds, quiet)
   local totals = { fires = 0, fast = 0, slow = 0, fast_fired = 0, reports = 0, throws = 0, nested = 0, worlds = 0,
                    x_ds = 0, x_ot = 0, x_fx = 0, other_fires = 0, mixed = 0 }
   -- A
   for seed = 1, nseeds do
      local o = opts_for(seed)
      local Ws = run_world(seed, o, false)
      local Wp = run_world(seed, o, true)
      compare(Ws.trace, Wp.trace, 'A seed ' .. seed)
      local c = check_patched(Wp, o, 'A seed ' .. seed)
      totals.worlds = totals.worlds + 1
      totals.fast, totals.slow, totals.fast_fired = totals.fast + c.fast, totals.slow + c.slow, totals.fast_fired + c.fast_fired
      for _, l in ipairs(Ws.trace) do
         local k = l:sub(1, 2)
         if k == 'F ' then totals.fires = totals.fires + 1 elseif k == 'R ' then totals.reports = totals.reports + 1
         elseif k == 'X ' then local kind = l:match('^X %S+ (%S+)'); totals['x_' .. kind] = totals['x_' .. kind] + 1
         elseif l:sub(1, 4) == 'OTF ' or l:sub(1, 4) == 'FXF ' then totals.other_fires = totals.other_fires + 1
         elseif l:sub(1, 6) == 'THROW ' then totals.throws = totals.throws + 1 end
      end
      if o.mixed then totals.mixed = totals.mixed + 1 end
   end
   if not quiet then
      print(string.format('A ok: %d random worlds x %d frames, stock = patched: %d timer fires, %d reported errors, %d errors out of set_now; patched: %d timers by the fast path (%d fired), %d by stock\'s lookups',
            totals.worlds, FRAMES, totals.fires, totals.reports, totals.throws, totals.fast, totals.fast_fired, totals.slow))
      print(string.format('  mixed buckets in %d worlds: %d naked DataStores, %d other luabind timers, %d foreign userdata timers put in; %d of those fired',
            totals.mixed, totals.x_ds, totals.x_ot, totals.x_fx, totals.other_fires))
   end
   -- B: clock_repair in both orders (+ a clock wrap), ln_probe's late wrapper before the first game loop
   for i, order in ipairs({ 'aifix_first', 'bugfix_first' }) do
      local o = { bugfix = order, wrap = true, override = true, xpcall_games = true, cfg = {} }
      local Ws, Wp = run_world(900 + i, o, false), run_world(900 + i, o, true)
      compare(Ws.trace, Wp.trace, 'B ' .. order)
      check_patched(Wp, o, 'B ' .. order)
      expect(has(Wp, 'stonehearth_expanded_bugfix: clock_repair: real time stepped back'), 'B: the wrap was held by clock_repair', Wp)
   end
   do
      local o = { probe = true, late_at = 0, cfg = {} }
      local Ws, Wp = run_world(911, o, false), run_world(911, o, true)
      compare(Ws.trace, Wp.trace, 'B probe early')
      check_patched(Wp, o, 'B probe early')
   end
   if not quiet then print('B ok: clock_repair + tracker_loop in both required_loaded orders (wrap held, traces equal); an early set_now wrapper -> not installed') end
   -- C: self-check / verify
   do
      local o = { first_inst = true, override = true, cfg = {} }
      local Ws, Wp = run_world(921, o, false), run_world(921, o, true)
      compare(Ws.trace, Wp.trace, 'C first instance')
      check_patched(Wp, o, 'C first instance')
      local o2 = { inst_at = 30, verify = true, cfg = { ['mods.stonehearth_expanded_aifix.verify'] = true } }
      Ws, Wp = run_world(922, o2, false), run_world(922, o2, true)
      compare(Ws.trace, Wp.trace, 'C verify')
      local c = check_patched(Wp, o2, 'C verify')
      expect(c.mismatches > 0 and has(Wp, 'tracker_loop: VERIFY mismatch'), 'C: verify counted the instance', Wp)
      local fired = false
      for _, l in ipairs(Wp.trace) do if l:sub(1, 3) == 'IF ' then fired = true end end
      expect(fired, 'C: the per-instance fire ran')
      local o3 = { derived_at = 30, verify = true, cfg = { ['mods.stonehearth_expanded_aifix.verify'] = true } }
      Ws, Wp = run_world(923, o3, false), run_world(923, o3, true)
      compare(Ws.trace, Wp.trace, 'C verify derived')
      c = check_patched(Wp, o3, 'C verify derived')
      expect(c.mismatches > 0 and table.concat(Wp.trace, '\n'):find('\nDF x', 1, true), 'C: verify counted the derived-class instance', Wp)
   end
   if not quiet then print('C ok: a per-instance fire on the first timer -> stood down (stock-equal); verify catches a later one and a derived-class instance (stock-equal)') end
   -- E: one bucket with every kind of timer (the in-game failure: a userdata that is no NonPersistentTimer)
   for _, extra in ipairs({ 'none', 'dead', 'alias' }) do
      local o = { mixed_bucket = extra, cfg = {} }
      local Ws, Wp = run_world(931, o, false), run_world(931, o, true)
      compare(Ws.trace, Wp.trace, 'E ' .. extra)
      local c = check_patched(Wp, o, 'E ' .. extra)
      local t = '\n' .. table.concat(Wp.trace, '\n')
      expect(t:find('\nOTF x', 1, true) and t:find('\nFXF x', 1, true) and c.fast > 0 and c.slow > 0,
            'E ' .. extra .. ': the other kinds fired through stock\'s lookups next to the fast path', Wp)
      local throw = t:find('\nTHROW %d+ cal No matching overload found')
      if extra == 'none' then
         expect(not t:find('\nTHROW %d+ cal No matching'), 'E none: no luabind error out of set_now (the in-game failure): '
               .. tostring(t:match('\n(THROW[^\n]*)')), Wp)
      else
         expect(throw and t:find('\nD throw cal ', 1, true), 'E ' .. extra .. ': luabind\'s error out of set_now, as in stock (state dumped)', Wp)
      end
   end
   if not quiet then print('E ok: one bucket with NonPersistentTimers, a TimerController, a naked DataStore, another luabind class and a foreign userdata -> stock-equal, no error; a dead NonPersistentTimer / a table with its is_active -> the same luabind error and state as stock') end
   -- D: switches and guards
   local OFF_MSG = 'tracker_loop: NOT applied (off (mods.stonehearth_expanded_aifix.tracker_loop = false))'
   for _, off in ipairs({ false, 0, '0', 'false', 'off' }) do
      local W = new_world({ cfg = { ['mods.stonehearth_expanded_aifix.tracker_loop'] = off } }, true)
      first_game_loop(W)
      expect(has(W, OFF_MSG) and W.TT.set_now == W.stock_set_now, 'D: off with ' .. tostring(off), W)
   end
   local W = new_world({ default_switch = true }, true); first_game_loop(W)
   expect(has(W, 'tracker_loop: installed at the first game loop') and W.TT.set_now ~= W.stock_set_now, 'D: on by default', W)
   for _, on in ipairs({ true, 1, '1', 'true', 'on' }) do
      W = new_world({ cfg = { ['mods.stonehearth_expanded_aifix.tracker_loop'] = on } }, true); first_game_loop(W)
      expect(has(W, 'tracker_loop: installed at the first game loop') and W.TT.set_now ~= W.stock_set_now, 'D: on with ' .. tostring(on), W)
   end
   W = new_world({ other_mod = true }, true); first_game_loop(W)
   expect(has(W, 'tracker_loop: installed at the first game loop') and W.TT.set_now ~= W.stock_set_now, 'D: the other mod without ACE: applied (the other mod installs its fix in ACE games only)', W)
   W = new_world({ moved = true }, true); first_game_loop(W)
   expect(has(W, 'tracker_loop: NOT applied (TimeTracker.set_now is not the stock one') and W.TT.set_now == W.stock_set_now, 'D: moved', W)
   W = new_world({ no_npt = true }, true); first_game_loop(W)
   expect(has(W, 'tracker_loop: NOT applied (_radiant.sim.NonPersistentTimer not found)') and W.TT.set_now == W.stock_set_now, 'D: no NPT', W)
   W = new_world({ class_methods = true }, true); first_game_loop(W)
   expect(has(W, "tracker_loop: NonPersistentTimer.is_active on the class is the instances' function") and has(W, 'tracker_loop: applied'),
         'D: class lookup that works', W)
   W = new_world({}, true)
   expect(has(W, 'tracker_loop: applied') and W.TT.set_now == W.stock_set_now, 'D: not installed before the first game loop', W)
   first_game_loop(W)
   expect(W.TT.set_now ~= W.stock_set_now, 'D: installed at the first game loop', W)
   if not quiet then print('D ok: on by default, on / off values, the other mod / moved span / no NonPersistentTimer stand down; installed only at the first game loop') end
   return totals
end

-- ---- L: documented limits (by design not stock-equal) -------------------------------------------------------------------------
local function limits()
   -- L1: a field set on one instance, verify off: the fast path uses the class's fire for it
   local o = { inst_at = 30, cfg = {} }
   local Ws, Wp = run_world(922, o, false), run_world(922, o, true)
   local same = pcall(compare, Ws.trace, Wp.trace, 'L1')
   expect(not same, 'L1: a per-instance method without verify should differ (the documented assumption)')
   -- L2: a class method replaced from inside a callback. is_active: the next timers' own lookups see it at once (they
   -- take stock's lines), only the timer whose callback replaced it is re-checked with the old one; fire: from that
   -- tracker's next set_now
   for _, name in ipairs({ 'is_active', 'fire' }) do
      for patched = 0, 1 do
         local W = new_world({ cfg = {} }, patched == 1)
         W.r = make_rng(5)
         W.on_fire = function(W2, id)
            W2.T('F ' .. id)
            if id == 1 then
               local orig, tag = W2.npt_orig[name], name == 'is_active' and 'ia' or 'fi'
               W2.NPT[name] = function(obj, ...) W2.T(tag .. ' ' .. lab(W2, obj)); return orig(obj, ...) end
            end
         end
         make_timer(W, false, 'gs', 0, false); make_timer(W, false, 'gs', 0, true)
         first_game_loop(W)
         W.gs:set_now(50)
         W.gs:set_now(100)
         local t = table.concat(W.trace, ' | ')
         local want = name == 'is_active' and (patched == 0 and 'F 1 | ia 1 | ia 2 | F 2 | ia 2 | ia 2 | F 2 | ia 2' or 'F 1 | ia 2 | F 2 | ia 2 | ia 2 | F 2 | ia 2')
               or (patched == 0 and 'F 1 | fi 2 | F 2 | fi 2 | F 2' or 'F 1 | F 2 | fi 2 | F 2')
         expect(t:find(want, 1, true) and (patched == 0 or not t:find('ia 1', 1, true)), 'L2 ' .. name .. (patched == 1 and ' patched' or ' stock') .. ': ' .. t)
      end
   end
   -- L3: a class derived from NonPersistentTimer (luabind copies is_active into it; the decompile has none), verify off
   o = { derived_at = 30, cfg = {} }
   Ws, Wp = run_world(923, o, false), run_world(923, o, true)
   same = pcall(compare, Ws.trace, Wp.trace, 'L3')
   expect(not same, 'L3: a derived class with its own fire without verify should differ (the documented proof)')
   print('L ok (documented limits, by design): a field set on one NonPersistentTimer instance or a derived class needs verify; is_active replaced inside a callback is missed only by that timer\'s requeue check, fire from the next set_now')
end

-- ---- M: mutations ----------------------------------------------------------------------------------------------------------------
local function replace_once(s, old, new)
   local a, b = s:find(old, 1, true)
   assert(a, 'mutation anchor not found: ' .. old:sub(1, 80))
   assert(not s:find(old, b + 1, true), 'mutation anchor not unique: ' .. old:sub(1, 80))
   return s:sub(1, a - 1) .. new .. s:sub(b + 1)
end
local FAST_REQ = "                     if ia(timer) then\n                        table.insert(self._sv._next_timers, timer)"
local MUTATIONS = {
   { 'skip_second_is_active', { FAST_REQ, "                     if should_fire == false or ia(timer) then\n                        table.insert(self._sv._next_timers, timer)" } },
   { 'no_first_is_active', { "                  if ia(timer) then\n                     local should_fire = get(timer) <= now",
                             "                  if true then\n                     local should_fire = get(timer) <= now" } },
   { 'lt_instead_of_le', { 'local should_fire = get(timer) <= now', 'local should_fire = get(timer) < now' } },
   { 'requeue_in_front', { FAST_REQ, "                     if ia(timer) then\n                        table.insert(self._sv._next_timers, 1, timer)" } },
   { 'upvalues_once_per_call', { '                           c_fn, c_timer, c_now = fire, timer, now\n', '                           c_timer = timer\n' },
                               { '         ia = nil\n      end\n', '         ia = nil\n      end\n      c_fn, c_now = fire, now\n' } },
   { 'drop_stats_fast', { "                     if self._timer_stats then\n                        radiant.inc2d(self._timer_stats, timer:get_reason(), should_fire and 'fire_count' or 'misfire_count')\n                     end\n\n                     if should_fire then\n                        n_fast_fired",
                          "                     if should_fire then\n                        n_fast_fired" } },
   { 'ignore_always_clear', { '      if always_clear then', '      if false then' } },
   { 'buckets_per_interval', { '(current_bucket - i + 1) * 0.1', '(current_bucket - i) * 0.1' } },
   { 'pcall_without_handler', { 'xpcall(fire_method, handler)', 'pcall(fire_method)' } },
   { 'methods_fetched_once', { 'local ia, get, fire = probe.is_active, probe.get_expire_time, probe.fire', 'local ia, get, fire = p_ia, p_get, p_fire' } },
   -- the per-timer check (the in-game failure of 2026-12-03 and its relatives)
   { 'per_timer_check_removed', { 'if ia ~= nil and is_active == ia then', "if ia ~= nil and type(timer) == 'userdata' then" } },
   { 'per_timer_check_any_function', { 'if ia ~= nil and is_active == ia then', "if ia ~= nil and type(is_active) == 'function' then" } },
   { 'per_timer_check_any_luabind_object', { 'if ia ~= nil and is_active == ia then',
                                             "if ia ~= nil and type(timer) == 'userdata' and getmetatable(timer) == getmetatable(probe) then" } },
   { 'first_lookup_twice', { 'if is_active and timer:is_active() then', 'if timer.is_active and timer:is_active() then' } },
   { 'fast_path_for_tables', { 'if ia ~= nil and is_active == ia then', "if ia ~= nil and (is_active == ia or type(timer) == 'table') then" } },
   { 'ignore_custom_xpcall', { '                        if radiant.xpcall == stock_rx then\n                           local handler = radiant.default_xpcall_handler\n                           c_fn',
                               '                        if true then\n                           local handler = radiant.default_xpcall_handler\n                           c_fn' } },
   { 'no_self_check', { "      if ok and same then\n         state = 'on'", "      if true then\n         state = 'on'" } },   -- (keeps the log line)
   { 'no_verify', { '                  if fast and verify then', '                  if false then' } },
   { 'install_at_load', { "radiant.on_game_loop_once('stonehearth_expanded_aifix tracker_loop', function()",
                          "(function(_, f) f() end)('stonehearth_expanded_aifix tracker_loop', function()" } },
   { 'handler_read_at_load', { '   local floor = math.floor\n', '   local floor = math.floor\n   local h0 = radiant.default_xpcall_handler\n' },
                             { '                           local handler = radiant.default_xpcall_handler\n                           c_fn',
                               '                           local handler = h0\n                           c_fn' } },
   { 'shared_closure_for_custom_xpcall', { "                        else\n                           radiant.xpcall(function() timer:fire(now) end)\n                        end\n                     end\n\n                     if ia(timer) then",
                                           "                        else\n                           c_fn, c_timer, c_now = fire, timer, now\n                           radiant.xpcall(fire_method)\n                        end\n                     end\n\n                     if ia(timer) then" } },
   { 'stock_path_without_is_active_guard', { 'if is_active and timer:is_active() then', 'if timer:is_active() then' } },
}
local function mutated(m)
   local s = AI_SRC0
   for k = 2, #m do s = replace_once(s, m[k][1], m[k][2]) end
   assert(loadstring(s), 'mutation ' .. m[1] .. ' does not compile')
   return s
end

-- ---- run ----------------------------------------------------------------------------------------------------------------------------
if ONE_MUT and ONE_MUT ~= 'none' then
   for _, m in ipairs(MUTATIONS) do
      if m[1] == ONE_MUT then AI_SRC = mutated(m) end
   end
   assert(AI_SRC ~= AI_SRC0, 'unknown mutation ' .. ONE_MUT)
   print('mutation ' .. ONE_MUT .. ' (this run must FAIL)')
   suite(SEEDS)
   print('PASS (mutation ' .. ONE_MUT .. ' NOT caught)')
   return
end
suite(SEEDS)
limits()
if ONE_MUT ~= 'none' then
   local caught = 0
   for _, m in ipairs(MUTATIONS) do
      AI_SRC = mutated(m)
      local ok, err = pcall(suite, 40, true)
      AI_SRC = AI_SRC0
      if ok then error('FAILED: mutation ' .. m[1] .. ' was not caught', 0) end
      caught = caught + 1
      print(string.format('M: %-34s caught: %s', m[1], (tostring(err):gsub('\n.*', ''))))
   end
   print(string.format('M ok: all %d mutations caught', caught))
end
print('PASS')
