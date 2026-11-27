-- Offline test for the dev check probe mods\stonehearth_expanded_devfixprobe (tools\devfix_game_test.ps1), so the game slot is not spent
-- on a probe mistake. An ACE game as on the dev copy: the REAL stock bulletin.lua, donation_dialog_encounter.lua and
-- jungle_day_buff.lua, the REAL Workshop ACE ace_bulletin.lua / ace_donation_dialog_encounter.lua (mixed in as ACE does),
-- the REAL stonehearth_expanded_bugfix (jungle_day_restore, gift_letter_expiry) and stonehearth_expanded_ace (PATCH 39), and the probe's
-- own two files. Buffs: a first add runs the script's on_buff_added, a load runs it again with _is_restore (stock buff.lua
-- 52 / 93-110 / 303-311). A save / load drops every Lua listener and rebuilds the encounter from its saved _sv.
--  1 setup: the Jungle Day goes on the hearth (multiplier 1 -> 1/3), a real gift letter is posted with a 4 h expiry whose
--    ctx.arc is the probe's arc, the game is paused as a player request; the log lines the check script parses
--  2 check after a load: multiplier still 1/3, one letter pending, PATCH 39's line; the letter expires -> exactly one
--    "gift letter next step" line from the probe arc
--  3 with both switches off (the check script's -Baseline): the load divides again (1/9) and no next step
-- Usage: luarun.exe <lua dll> devfixprobe_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> <mods\stonehearth_expanded_devfixprobe dir>
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, PROBE_DIR = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local F = {
   bulletin = 'stonehearth/services/server/bulletin_board/bulletin.lua',
   dde = 'stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua',
   jungle = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua',
}
local SRC = { bulletin = read(ROOT .. '/' .. F.bulletin), dde = read(ROOT .. '/' .. F.dde), jungle = read(ROOT .. '/' .. F.jungle),
              ace_bulletin = read(ACE_ROOT .. '/monkey_patches/ace_bulletin.lua'),
              ace_dde = read(ACE_ROOT .. '/monkey_patches/ace_donation_dialog_encounter.lua'),
              probe = read(PROBE_DIR .. '/stonehearth_expanded_devfixprobe_server.lua'), arc = read(PROBE_DIR .. '/probe_arc.lua'),
              bugfix = read(BUGFIX_PATH), acemod = read(ACEMOD_PATH) }
assert(read(PROBE_DIR .. '/manifest.json'):find('"probe_arc": "file(probe_arc.lua)"', 1, true), 'probe manifest registers probe_arc')
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local JUNGLE = 'stonehearth:buffs:deity_town_bonus:jungle_day'

local W
local function noop() end
local SV = { mark_changed = noop }
local function class()
   local c = {}; c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local function listen(obj, ev, inst, fn, once)
   local l = { obj = obj, ev = ev, inst = inst, fn = fn or inst, once = once, alive = true }
   if obj == radiant then W.rl[#W.rl + 1] = { ev = ev, run = function() if fn then fn(inst) else inst() end end }
   else W.listeners[#W.listeners + 1] = l end
   return { destroy = function() l.alive = false end }
end
local function flush()
   for _ = 1, 10 do
      local q, g = W.async, W.loop
      W.async, W.loop = {}, {}
      if #q == 0 and #g == 0 then return end
      for _, e in ipairs(q) do
         for _, l in ipairs(W.listeners) do
            if l.alive and l.obj == e.obj and l.ev == e.ev then if l.once then l.alive = false end l.fn(l.inst, e.args) end
         end
      end
      for _, fn in ipairs(g) do fn() end
   end
end
local function fire(name, ev) for _, l in ipairs(W.rl) do if l.ev == ev then l.run() end end end

local function world(fixes)
   W = { log = {}, rl = {}, listeners = {}, async = {}, loop = {}, timers = {}, board = {}, next_id = 1, speed = nil,
         cfg = { ['mods.stonehearth_expanded_bugfix.jungle_day_restore'] = fixes, ['mods.stonehearth_expanded_bugfix.gift_letter_expiry'] = fixes } }
   W.weather = { _sv = { uri = 'stonehearth:weather:sunny', plant_growth_time_multiplier = 1 } }
   W.hearth = { id = 42, buffs = {} }
   _G.class, _G.Bulletin, _G.aoc = class, nil, nil
   _G.stonehearth_ace = {}
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace, _G.stonehearth_expanded_devfixprobe = nil, nil, nil
   _G._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end }, csg = { Point3 = {} } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
      resources = { get_mod_list = function() return { 'radiant', 'stonehearth', 'stonehearth_ace' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(o, e, i, f) return listen(o, e, i, f, false) end,
                 listen_once = function(o, e, i, f) return listen(o, e, i, f, true) end,
                 trigger_async = function(o, e, a) W.async[#W.async + 1] = { obj = o, ev = e, args = a } end, trigger = noop },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn end,
      bind = function(o, n) return function(...) return o[n](o, ...) end end,
      is_almost_controller = function() return true end,
      gamestate = { now = function() return 0 end },
      create_controller = function(name)
         local cls = name == 'stonehearth_expanded_devfixprobe:probe_arc' and W.Arc or name == 'stonehearth:game_master:encounters:donation_dialog' and W.DDE
         assert(cls, 'unexpected controller ' .. tostring(name))
         local o = setmetatable({ _sv = {}, __saved_variables = SV }, cls)
         if o.initialize then o:initialize() end
         if o.activate then o:activate() end
         return o
      end,
      entities = {
         has_buff = function(e, uri) return (e.buffs[uri] or 0) > 0 end,
         add_buff = function(e, uri)                 -- stock: a first add creates the buff, which runs its script
            e.buffs[uri] = (e.buffs[uri] or 0) + 1
            if uri == JUNGLE and e.buffs[uri] == 1 then W.J():on_buff_added(e, { _is_restore = nil }) end
         end,
      },
      mods = {},
   }
   _G.stonehearth = {
      player = { get_non_npc_players = function() return { player_1 = {} } end },
      town = { get_town = function() return { get_hearth = function() return W.hearth end, get_landing_location = noop } end },
      weather = { get_current_weather = function() return W.weather end },
      game_speed = { set_game_speed = function(_, s, user) W.speed = { s, user } return true end },
      calendar = { set_persistent_timer = function(_, name, dur, cb)
         local t = { name = name, dur = dur, cb = cb, alive = true }; function t:destroy() self.alive = false end
         W.timers[#W.timers + 1] = t; return t end, get_time_and_date = noop },
      bulletin_board = {
         post_bulletin = function() local b = setmetatable({ _sv = {}, __saved_variables = SV }, W.Bulletin)
            b:initialize(); b:create(W.next_id); W.board[W.next_id] = b; W.next_id = W.next_id + 1; return b end,
         remove_bulletin = function(_, b) local id = type(b) == 'number' and b or b:get_id()
            if not W.board[id] then return end; W.board[id]:destroy(); W.board[id] = nil end,
         update_datastore_alerts = noop, update = noop,
         get_datastore = function() return { get_data = function() return { bulletins = W.board, alerts = {} } end } end,
      },
      catalog = { get_catalog_data = noop },
   }
   local GML = { compile_bulletin_nodes = function(nodes) for _, n in pairs(nodes) do assert(type(n.bulletin.title) == 'string' and type(n.bulletin.message) == 'string' and type(n.bulletin.dialog_title) == 'string', 'bulletin texts must be strings (game_master_lib.lua:26-35)') end end }
   _G.require = function(name)
      if name == 'lib.game_master.game_master_lib' or name == 'stonehearth.lib.game_master.game_master_lib' then return GML end
      if name == 'stonehearth.lib.loot_table.loot_table' then return function() return { roll_loot = function() return {} end } end end
      if name == 'stonehearth.services.server.bulletin_board.bulletin' then return W.Bulletin end
      if name == 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter' then return W.DDE end
      error('not stubbed: require ' .. name)
   end
   W.Bulletin = assert(loadstring(SRC.bulletin, '@' .. F.bulletin))()
   W.DDE = assert(loadstring(SRC.dde, '@' .. F.dde))()
   W.J = assert(loadstring(SRC.jungle, '@' .. F.jungle))()
   W.Arc = assert(loadstring(SRC.arc, '@stonehearth_expanded_devfixprobe/probe_arc.lua'))()
   radiant.mods.require = function(p)
      if p == 'stonehearth.services.server.bulletin_board.bulletin' then return W.Bulletin end
      if p == 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter' then return W.DDE end
      return nil
   end
   radiant.mods.load_script = function(p) if p == F.jungle then return W.J end error('not stubbed load_script ' .. tostring(p)) end
   assert(loadstring(SRC.bugfix, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for k, v in pairs(assert(loadstring(SRC.ace_bulletin, '@stonehearth_ace/monkey_patches/ace_bulletin.lua'))()) do if type(v) == 'function' then W.Bulletin[k] = v end end
   for k, v in pairs(assert(loadstring(SRC.ace_dde, '@stonehearth_ace/monkey_patches/ace_donation_dialog_encounter.lua'))()) do if type(v) == 'function' then W.DDE[k] = v end end
   fire(nil, 'radiant:required_loaded')
   W.rl = {}
   assert(loadstring(SRC.acemod, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   fire(nil, 'stonehearth_ace:server:required_loaded')
end
local function probe(phase)                      -- a launch: the probe mod loads, then radiant:game_loaded
   W.cfg['mods.stonehearth_expanded_devfixprobe.phase'] = phase
   _G.stonehearth_expanded_devfixprobe = nil
   W.rl = {}
   assert(loadstring(SRC.probe, '@stonehearth_expanded_devfixprobe/stonehearth_expanded_devfixprobe_server.lua'))()
   fire(nil, 'radiant:game_loaded')
end
local function save_load()
   for _, l in ipairs(W.listeners) do l.alive = false end
   W.listeners, W.async, W.loop = {}, {}, {}
   for id, b in pairs(W.board) do                -- the encounter and the arc come back from their saved _sv
      local inst = b._sv.callback_instance
      if inst and inst._sv and inst._sv.ctx then
         local e2 = setmetatable({ _sv = inst._sv, __saved_variables = SV }, W.DDE)
         local arc = inst._sv.ctx.arc
         inst._sv.ctx.arc = setmetatable({ _sv = arc._sv, __saved_variables = SV }, W.Arc)
         b._sv.callback_instance = e2
         e2:activate()
      end
   end
   if (W.hearth.buffs[JUNGLE] or 0) > 0 then W.J():on_buff_added(W.hearth, { _is_restore = true }) end   -- Buff:restore path
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function expire() for _, t in ipairs(W.timers) do if t.alive and t.name == 'Bulletin remove bulletin' then t.cb() end end flush() end

-- 1 + 2 with the fixes on
world(true)
probe('setup')
expect(has('stonehearth_expanded_devfixprobe: phase setup (player player_1)'), '1: phase line')
expect(has('jungle setup: hearth') and has('had_buff=false weather=stonehearth:weather:sunny multiplier 1 -> 0.33333333333333'), '1: jungle setup line, multiplier 1 -> 1/3')
expect(has('gift setup: letter posted (bulletin 1, expires in 4h)'), '1: gift letter posted')
expect(W.timers[1] and W.timers[1].dur == '4h', '1: the letter has the 4 h expiry')
expect(has('setup done; game paused (ok)') and W.speed and W.speed[1] == 0 and W.speed[2] == true, '1: paused as a player request')
save_load()
probe('check')
expect(has('jungle check: hearth') and has('has_buff=true weather=stonehearth:weather:sunny multiplier 0.33333333333333'), '2: multiplier kept after the load')
expect(has('jungle_day_restore: Jungle Day restored on load'), '2: jungle_day_restore line')
expect(has('gift check: probe letters still pending after the load: 1'), '2: one letter pending')
expect(has('gift_letter_expiry: a pending gift letter was loaded; its expiry listener is back (1 times)'), '2: PATCH 39 line')
expire()
expect(count('stonehearth_expanded_devfixprobe: gift letter next step (trigger_next_encounter call 1)') == 1 and count('gift letter next step') == 1, '2: exactly one next step')
print('fixes on ok')
-- 3 baseline
world(false)
probe('setup')
save_load()
probe('check')
expect(has('multiplier 0.11111111111111'), '3: baseline: the load divided again (1/9)')
expire()
expect(count('gift letter next step') == 0, '3: baseline: no next step after the load')
print('baseline ok')
print('PASS')
