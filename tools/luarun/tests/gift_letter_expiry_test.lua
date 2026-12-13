-- Offline test for gift_letter_expiry (opt-in; dev-comment #5): the stock part in stonehearth_expanded_bugfix and the ACE part,
-- stonehearth_expanded_ace PATCH 39, one key mods.stonehearth_expanded_bugfix.gift_letter_expiry for both. Loads the REAL stock
-- (stonehearth.smod 1.1.0.949) services/server/bulletin_board/bulletin.lua and
-- services/server/game_master/controllers/encounters/donation_dialog_encounter.lua and, for ACE games, the REAL Workshop
-- ACE 0.9.6.21b monkey_patches/ace_bulletin.lua and ace_donation_dialog_encounter.lua (patched in the way ACE's
-- monkey_patching does: every field copied over the stock class). A mini bulletin board does what the stock service does
-- (create, remove = destroy + forget; removing a removed bulletin is a no-op); persistent timers, async events and game
-- loops are queues. A save / load drops every Lua listener and queue and rebuilds the encounter object from its saved _sv
-- (the bulletin and its persistent timer stay, as the engine restores them), then activate() runs.
-- Stock game:
--  S1 the player accepts before the expiry: the next step once (stock and patched), the timer stopped
--  S2 the letter expires unopened: stock loses the next step (the bug); patched: the next step once, on the next game loop
--  S3 the same after a save / load: patched still moves on once
--  S4 another bulletin with an expiry (not a gift letter): untouched; S5 the encounter destroyed before the game loop: no call
-- ACE game:
--  A1 no load: ACE's own listener moves on once (with or without PATCH 39)
--  A2 a save / load while the letter is pending, PATCH 39 off: the step is lost (the bug)
--  A3 the same with PATCH 39 on: the listener is made again, the step happens exactly once; the stock part stood down
--  A4 PATCH 39 on, a new letter (activate before start): exactly once, no second listener
--  A5 PATCH 39 on, loaded, then accepted: exactly once, and ACE's destroy removes the re-made listener
--  A6 ACE's file shifted / not ACE's: PATCH 39 not applied
--  A7 the stock part with ACE installed, whether stonehearth_expanded_bugfix applies before or after ACE's patching: stands down
--  A8 a plain class (no ACE class library): PATCH 39 still applies (destroy where it is)
--  A9 an encounter destroyed with its letter pending: ACE's destroy reaches only the class library's wrapper
--     (ace_donation_dialog_encounter.lua:116), so stock's destroy never runs and the letter stays (the bug); PATCH 39 on:
--     the letter goes, stock's destroy body runs exactly once (also on a second destroy); a plain class: left alone
--  on by default, off when set to false (both parts), the other mod (stock part: applied, the other mod has no fix of this bug); the stock / PATCH 39 off worlds set it false
-- ACE games build the stock and ACE classes with ACE's REAL class library (<ACE dir>/radiant/lib/unclasslib.lua, loaded
-- under its real name), as in game: a class's own destroy is kept as __user_destroy and Class.destroy answers with the
-- library's wrapper (83-89, 284-295). The first in-game check (runs\_devfix\20261121_210644) found PATCH 39 standing
-- down because it read Class.destroy; this test missed that because its classes kept destroy in place.
-- ACE game with The Hunter (Workshop 2232330782; its REAL monkey_patches/hunter_donation_dialog_encounter.lua, mixed in
-- the way its hunter_server.lua does, at the same 'stonehearth_ace:server:required_loaded' as PATCH 39, so before or
-- after it; the devfix diag run found Hunter's start live in game):
--  H1 PATCH 39 off: Hunter's start makes no expiry listener, so the step is lost even without a load (ACE's fix undone)
--  H2 / H3 PATCH 39 on, Hunter mixed in before / after it: applied either way; a new letter with an expiry gets ACE's
--     listener after Hunter's start and moves on exactly once, no load
--  H4 the same after a save / load (the listener made again at activate): exactly once
--  H5 a letter without an expiry: no listener from the start part; H6 accepted before the expiry: once
-- the other mod (the twin start, the twin on _destroy_bulletin and the expiry; first or after ours): PATCH 39 applies and moves on once
-- Usage: luarun.exe <lua dll> gift_letter_expiry_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua>
--        <The Hunter's hunter/monkey_patches/hunter_donation_dialog_encounter.lua> [mutation]
--   mutation = stock_no_call       the stock part never calls the encounter: must FAIL
--   mutation = ace_no_relisten     PATCH 39 does not make the listener again: must FAIL
--   mutation = old_destroy_check   PATCH 39 reads Class.destroy again (the in-game miss): must FAIL
--   mutation = no_stock_destroy    PATCH 39 leaves ACE's _ace_old_destroy (the wrapper) alone: must FAIL
--   mutation = hunter_refused      PATCH 39 takes only ACE's start again (the diag run's miss): must FAIL
--   mutation = no_hunter_listen    nothing made after Hunter's start: must FAIL
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, HUNTER_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
assert(HUNTER_PATH and HUNTER_PATH:find('hunter_donation_dialog_encounter.lua', 1, true), 'arg 5: The Hunter\'s hunter_donation_dialog_encounter.lua')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BULLETIN_FILE = 'stonehearth/services/server/bulletin_board/bulletin.lua'
local DDE_FILE = 'stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua'
local ACE_BULLETIN_FILE = 'stonehearth_ace/monkey_patches/ace_bulletin.lua'
local ACE_DDE_FILE = 'stonehearth_ace/monkey_patches/ace_donation_dialog_encounter.lua'
local SRC = {
   bulletin = read(ROOT .. '/' .. BULLETIN_FILE), dde = read(ROOT .. '/' .. DDE_FILE),
   ace_bulletin = read(ACE_ROOT .. '/monkey_patches/ace_bulletin.lua'), ace_dde = read(ACE_ROOT .. '/monkey_patches/ace_donation_dialog_encounter.lua'),
   hunter_dde = read(HUNTER_PATH),
}
local HUNTER_DDE_FILE = 'hunter/monkey_patches/hunter_donation_dialog_encounter.lua'
local BUGFIX_SRC, ACEMOD_SRC = read(BUGFIX_PATH), read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'stock_no_call' then
   local n
   BUGFIX_SRC, n = BUGFIX_SRC:gsub('                  inst:_destroy_bulletin%(%)\n', '                  local _ = inst\n')
   assert(n == 1, 'stock_no_call mutation did not apply')
elseif MUTATION == 'ace_no_relisten' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub('self%._active_duration_listener = radiant%.events%.listen_once%(bulletin, GIFT_EVENT, self, self%._destroy_bulletin%)',
                                   'self._active_duration_listener = nil')
   assert(n == 1, 'ace_no_relisten mutation did not apply')
elseif MUTATION == 'old_destroy_check' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub("local ace_destroy = rawget%(DDE, '__user_destroy'%) or DDE%.destroy", 'local ace_destroy = DDE.destroy')
   assert(n == 1, 'old_destroy_check mutation did not apply')
elseif MUTATION == 'no_stock_destroy' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub('   if fix_old_destroy then\n      local removed = 0', '   if false then\n      local removed = 0')
   assert(n == 1, 'no_stock_destroy mutation did not apply')
elseif MUTATION == 'hunter_refused' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub("      elseif same_span%(f, HUNTER_DDE_FILE, 7, 127%) then\n", "      elseif false then\n")
   assert(n == 1, 'hunter_refused mutation did not apply')
elseif MUTATION == 'no_hunter_listen' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub("if type%(info%) == 'table' and info%.expiration_timeout and listen%(self%) then", "if false then")
   assert(n == 1, 'no_hunter_listen mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local W
-- ACE's class library, loaded once from the Workshop file under its real name; the globals it sets are put back
local ACE_CLASS
do
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ACE_ROOT .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end
local function noop() end
local SV = { mark_changed = noop }
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local function flush()                         -- the end of a game loop: async events, then game-loop callbacks
   for _ = 1, 10 do
      local q, g = W.async, W.loop
      W.async, W.loop = {}, {}
      if #q == 0 and #g == 0 then return end
      for _, e in ipairs(q) do
         for _, l in ipairs(W.listeners) do
            if l.alive and l.obj == e.obj and l.ev == e.ev then
               if l.once then l.alive = false end
               l.fn(l.inst, e.args)
            end
         end
      end
      for _, fn in ipairs(g) do fn() end
   end
end
local function listen(obj, ev, inst, fn, once)
   local l = { obj = obj, ev = ev, inst = inst, fn = fn or inst, once = once, alive = true }
   if obj == radiant then
      W.radiant_listeners[#W.radiant_listeners + 1] = { ev = ev, run = function() if fn then fn(inst) else inst() end end }
   else
      W.listeners[#W.listeners + 1] = l
   end
   return { destroy = function() l.alive = false end }
end

local function build(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, listeners = {}, radiant_listeners = {}, async = {}, loop = {}, timers = {}, next = 0,
         board = {}, next_id = 1, removes = 0 }
   -- an ACE game: every class() class (stock and ACE) is built by ACE's class library, as in game
   _G.class = (opts.ace and opts.unclass ~= false) and ACE_CLASS or class
   _G.Bulletin = nil
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   _G._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end }, csg = { Point3 = {} } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
      resources = { get_mod_list = function() return opts.ace and { 'radiant', 'stonehearth', 'stonehearth_ace' } or { 'radiant', 'stonehearth' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(obj, ev, inst, fn) return listen(obj, ev, inst, fn, false) end,
                 listen_once = function(obj, ev, inst, fn) return listen(obj, ev, inst, fn, true) end,
                 trigger_async = function(obj, ev, args) W.async[#W.async + 1] = { obj = obj, ev = ev, args = args } end,
                 trigger = noop },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn end,
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
      is_almost_controller = function() return true end,
      gamestate = { now = function() return 0 end },
      mods = {},
   }
   _G.stonehearth = {
      calendar = { set_persistent_timer = function(_, name, dur, cb)
         local t = { name = name, dur = dur, cb = cb, alive = true }
         function t:destroy() self.alive = false end
         W.timers[#W.timers + 1] = t
         return t
      end, get_time_and_date = noop },
      bulletin_board = {
         post_bulletin = function(_, player_id)
            local b = setmetatable({ _sv = {}, __saved_variables = SV }, W.Bulletin)
            b:initialize()
            b:create(W.next_id)
            W.board[W.next_id] = b
            W.next_id = W.next_id + 1
            return b
         end,
         remove_bulletin = function(_, b)                          -- as bulletin_board_service.lua:101-130
            local id = type(b) == 'number' and b or b:get_id()
            W.removes = W.removes + 1
            if not W.board[id] then return end                     -- already removed, nothing to do
            W.board[id]:destroy()
            W.board[id] = nil
         end,
         update_datastore_alerts = noop, update = noop,
      },
      catalog = { get_catalog_data = noop },
      town = { get_town = function() return { get_landing_location = noop } end },
   }
   local GML = { compile_bulletin_nodes = noop }
   _G.require = function(name)
      if name == 'lib.game_master.game_master_lib' or name == 'stonehearth.lib.game_master.game_master_lib' then return GML end
      if name == 'stonehearth.lib.loot_table.loot_table' then return function() return { roll_loot = function() return {} end } end end
      if name == 'stonehearth.services.server.bulletin_board.bulletin' then return W.Bulletin end
      if name == 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter' then return W.DDE end
      if name == 'stonehearth_ace.monkey_patches.ace_donation_dialog_encounter' then return W.ace_dde_patch end   -- Hunter's ACE check
      error('not stubbed: require ' .. name)
   end
   W.Bulletin = assert(loadstring(SRC.bulletin, '@' .. BULLETIN_FILE))()
   W.DDE = assert(loadstring(opts.dde_prefix and (opts.dde_prefix .. SRC.dde) or SRC.dde, '@' .. DDE_FILE))()
   radiant.mods.require = function(p)
      if p == 'stonehearth.services.server.bulletin_board.bulletin' then return W.Bulletin end
      if p == 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter' then return W.DDE end
      return nil
   end
   radiant.mods.load_script = function(p) error('not stubbed load_script ' .. tostring(p)) end
   W.stock_timer = W.Bulletin._on_remove_bulletin_timer
   local function ace_patch()
      -- as ACE's monkey_patching: radiant.mixin (radiant/lib/util.lua:475-481) copies the functions only
      for k, v in pairs(assert(loadstring(SRC.ace_bulletin, '@' .. ACE_BULLETIN_FILE))()) do if type(v) == 'function' then W.Bulletin[k] = v end end
      local ace_dde = opts.ace_dde_prefix and (opts.ace_dde_prefix .. SRC.ace_dde) or SRC.ace_dde
      W.ace_dde_patch = assert(loadstring(ace_dde, '@' .. ACE_DDE_FILE))()
      for k, v in pairs(W.ace_dde_patch) do if type(v) == 'function' then W.DDE[k] = v end end
      W.ace_timer = W.Bulletin._on_remove_bulletin_timer
   end
   local function hunter_patch()
      -- as The Hunter's hunter_server.lua monkey_patching (radiant.mixin), at 'stonehearth_ace:server:required_loaded'
      for k, v in pairs(assert(loadstring(SRC.hunter_dde, '@' .. HUNTER_DDE_FILE))()) do if type(v) == 'function' then W.DDE[k] = v end end
   end
   -- stonehearth_expanded_bugfix (baked): its radiant:required_loaded apply, before or after ACE's monkey patching (hash order in game)
   assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace and not opts.bugfix_first then ace_patch() end
   for _, l in ipairs(W.radiant_listeners) do if l.ev == 'radiant:required_loaded' then l.run() end end
   if opts.ace and opts.bugfix_first then ace_patch() end
   if opts.ace then
      W.radiant_listeners = {}
      assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      if opts.hunter == 'before' then hunter_patch() end           -- the same event, hash order in game
      if opts.other_first then opts.other_first(W) end                  -- The other mod installed before our fixes (the game session)
      for _, l in ipairs(W.radiant_listeners) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.run() end end
      if opts.hunter == 'after' then hunter_patch() end
      if opts.other_after then opts.other_after(W) end                  -- The other mod installed after our fixes (the title session)
   end
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local CTX = { player_id = 'player_1', arc = { trigger_next_encounter = function() W.next = W.next + 1 end }, get = noop }
local function letter(timeout)
   return { expiration_timeout = timeout, nodes = { simple_message = { bulletin = { title = 'gift', choices = { thanks = { result = 'accept' } } } } } }
end
local function new_encounter(info)                     -- radiant.create_controller -> initialize / activate, then start
   local e = setmetatable({ _sv = {}, __saved_variables = SV }, W.DDE)
   e:initialize()
   e:activate()
   e:start(CTX, info or letter('6h'))
   return e
end
local function save_load(e)                             -- Lua listeners and queues gone; the encounter rebuilt from its _sv
   for _, l in ipairs(W.listeners) do l.alive = false end
   W.listeners, W.async, W.loop = {}, {}, {}
   local e2 = setmetatable({ _sv = e._sv, __saved_variables = SV }, W.DDE)
   if e._sv.bulletin then e._sv.bulletin._sv.callback_instance = e2 end
   e2:activate()
   return e2
end
local function expire(e)                                -- the bulletin's persistent timer fires
   local b = e._sv.bulletin
   local fired = false
   for _, t in ipairs(W.timers) do
      if t.alive and t.name == 'Bulletin remove bulletin' then t.cb(); fired = true end
   end
   flush()
   return fired, b
end
local function live_listeners() local n = 0 for _, l in ipairs(W.listeners) do if l.alive then n = n + 1 end end return n end

local ON = { ['mods.stonehearth_expanded_bugfix.gift_letter_expiry'] = true }
local OFF = { ['mods.stonehearth_expanded_bugfix.gift_letter_expiry'] = false }     -- on by default: the stock / ACE worlds set it off

-- on by default, off when set to false, the other mod ------------------------------------------------------------------------------
build()
expect(has('gift_letter_expiry: applied') and W.Bulletin._on_remove_bulletin_timer ~= W.stock_timer, 'applied by default (stock part)')
build({ cfg = OFF })
expect(has('gift_letter_expiry: NOT applied (off (mods.stonehearth_expanded_bugfix.gift_letter_expiry = false; default true))') and W.Bulletin._on_remove_bulletin_timer == W.stock_timer, 'off when set to false (stock part)')
build({ cfg = ON, other_mod = true })
expect(has('gift_letter_expiry: applied') and W.Bulletin._on_remove_bulletin_timer ~= W.stock_timer, 'the other mod: applied (the other mod has no fix of this bug)')
build({ ace = true })
expect(has('gift_letter_expiry: NOT applied (ACE is installed') and has('gift_letter_expiry: on (a gift letter that expires unopened after a load still moves its quest on)'), 'applied by default (ACE part; the stock part stands down)')
build({ ace = true, cfg = OFF })
expect(has('gift_letter_expiry: NOT applied (off (mods.stonehearth_expanded_bugfix.gift_letter_expiry = false; default true))') and count('gift_letter_expiry: NOT applied (off') == 2, 'off when set to false (both parts)')
print('switches ok')

-- stock game --------------------------------------------------------------------------------------------------------------
for _, mode in ipairs({ 'stock', 'patched' }) do
   build({ cfg = mode == 'patched' and ON or OFF })
   if mode == 'patched' then expect(has('gift_letter_expiry: applied') and W.Bulletin._on_remove_bulletin_timer ~= W.stock_timer, 'patched') end
   -- S1
   local e = new_encounter()
   expect(e:_on_dialog_tree_choice(nil, nil, 'thanks') == true and W.next == 1 and e._sv.bulletin == nil, 'S1 ' .. mode .. ': accepted -> next step once')
   local fired = expire(e)
   expect(not fired and W.next == 1, 'S1 ' .. mode .. ': the timer was stopped with the bulletin')
   -- S2
   W.next = 0
   e = new_encounter()
   local _, b = expire(e)
   expect(W.board[b:get_id()] == nil, 'S2 ' .. mode .. ': the expired letter is removed')
   if mode == 'stock' then
      expect(W.next == 0 and e._sv.bulletin == b, 'S2 stock: the next step is lost and the node keeps waiting (the bug)')
   else
      expect(W.next == 1 and e._sv.bulletin == nil, 'S2 patched: the next step once (' .. W.next .. ')')
      expect(count('gift_letter_expiry: a gift letter expired unopened') == 1 and has('(1 times)'), 'S2: one log line')
   end
   -- S3
   W.next = 0
   e = new_encounter()
   e = save_load(e)
   expire(e)
   expect(W.next == (mode == 'stock' and 0 or 1), 'S3 ' .. mode .. ': after a save / load: ' .. W.next)
   -- S4
   W.next = 0
   local other = setmetatable({ _sv = {}, __saved_variables = SV }, class())
   function other:_destroy_bulletin() W.next = W.next + 100 end
   local ob = stonehearth.bulletin_board:post_bulletin('player_1'):set_callback_instance(other):set_active_duration('2h')
   other._sv.bulletin = ob
   expire({ _sv = { bulletin = ob } })
   expect(W.next == 0 and W.board[ob:get_id()] == nil, 'S4 ' .. mode .. ': another bulletin: removed, nothing called')
   -- S5
   W.next = 0
   e = new_encounter()
   for _, t in ipairs(W.timers) do if t.alive then t.cb() end end
   e:destroy()
   flush()
   expect(W.next == 0, 'S5 ' .. mode .. ': encounter destroyed before the game loop: no call')
end
print('stock game ok')

-- ACE game ----------------------------------------------------------------------------------------------------------------
-- A1
for _, cfg in ipairs({ OFF, ON }) do
   build({ ace = true, cfg = cfg })
   local e = new_encounter()
   expect(live_listeners() == 1, 'A1: ACE\'s start listens')
   expire(e)
   expect(W.next == 1 and e._sv.bulletin == nil, 'A1: no load: ACE moves on once (' .. W.next .. ')')
end
-- A2
build({ ace = true, cfg = OFF })
do
   local e = save_load(new_encounter())
   expire(e)
   expect(W.next == 0, 'A2: PATCH 39 off: after a load the step is lost (the bug): ' .. W.next)
end
-- A3
build({ ace = true, cfg = ON })
expect(has('gift_letter_expiry: NOT applied (ACE is installed') and W.Bulletin._on_remove_bulletin_timer == W.ace_timer, 'A3: the stock part stood down')
expect(has('gift_letter_expiry: on (a gift letter that expires unopened after a load still moves its quest on)') and has('gift_letter_expiry: applied'), 'A3: PATCH 39 applied')
do
   local e = save_load(new_encounter())
   expect(live_listeners() == 1 and has('its expiry listener is back (1 times)'), 'A3: the listener is made again on load')
   expire(e)
   expect(W.next == 1 and e._sv.bulletin == nil, 'A3: after a load the step happens exactly once: ' .. W.next)
end
-- A4
build({ ace = true, cfg = ON })
do
   local e = new_encounter()
   expect(live_listeners() == 1, 'A4: a new letter: one listener (ACE\'s), none from activate')
   expire(e)
   expect(W.next == 1, 'A4: exactly once: ' .. W.next)
end
-- A5
build({ ace = true, cfg = ON })
do
   local e = save_load(new_encounter())
   expect(e:_on_dialog_tree_choice(nil, nil, 'thanks') == true and W.next == 1, 'A5: accepted after a load: once')
   expire(e)
   expect(W.next == 1, 'A5: no expiry after the answer')
   e:destroy()
   expect(live_listeners() == 0, 'A5: ACE\'s destroy removes the re-made listener')
end
-- A6
build({ ace = true, cfg = ON, ace_dde_prefix = '\n' })
expect(has('gift_letter_expiry: NOT applied (DonationDialogEncounter is not ACE 0.9.6.21b\'s'), 'A6: ACE file shifted -> not applied')
-- A7
build({ ace = true, cfg = ON, bugfix_first = true })
expect(has('gift_letter_expiry: NOT applied (ACE is installed') and W.Bulletin._on_remove_bulletin_timer == W.ace_timer, 'A7: bugfix before ACE: stood down')
do
   local e = save_load(new_encounter())
   expire(e)
   expect(W.next == 1, 'A7: exactly once: ' .. W.next)
end
-- A8
build({ ace = true, cfg = ON, unclass = false })
expect(has('gift_letter_expiry: on (a gift letter that expires unopened after a load still moves its quest on)'), 'A8: plain class: PATCH 39 applied')
do
   local e = save_load(new_encounter())
   expire(e)
   expect(W.next == 1, 'A8: exactly once: ' .. W.next)
end
-- A9
local function destroy_pending(opts)
   build(opts)
   local e = new_encounter()
   local id = e._sv.bulletin:get_id()
   W.removes = 0
   e:destroy()
   local r = { gone = W.board[id] == nil, cleared = e._sv.bulletin == nil, removes = W.removes, live = live_listeners() }
   e:destroy()                                                       -- a second destroy changes nothing
   r.removes2 = W.removes
   return r
end
do
   local off = destroy_pending({ ace = true, cfg = OFF })
   expect(not off.gone and not off.cleared and off.removes == 0 and off.live == 0,
          'A9: PATCH 39 off: ACE\'s destroy ran (listener gone) but stock\'s never did, the letter stays (the bug)')
   local on = destroy_pending({ ace = true, cfg = ON })
   expect(has('ACE\'s destroy reaches stock\'s destroy again'), 'A9: the stock-destroy part is on')
   expect(on.gone and on.cleared and on.removes == 1 and on.removes2 == 1 and on.live == 0,
          'A9: PATCH 39 on: the letter goes with its encounter, stock\'s destroy ran exactly once (' .. on.removes .. ', ' .. on.removes2 .. ')')
   expect(has('removed the letter, as stock does (1 times)'), 'A9: one log line')
   local plain = destroy_pending({ ace = true, cfg = ON, unclass = false })
   expect(not has('ACE\'s destroy reaches stock\'s destroy again') and plain.gone and plain.cleared and plain.removes == 1,
          'A9: a plain class: ACE\'s own capture is stock\'s destroy, left alone, the letter goes once')
end
print('ACE game ok')

-- ACE game with The Hunter -------------------------------------------------------------------------------------------------
local function hunter_start_live()
   local i = debug.getinfo(W.DDE.start, 'S')
   return i.source:find('hunter_donation_dialog_encounter', 1, true) ~= nil
end
-- H1
for _, order in ipairs({ 'before', 'after' }) do
   build({ ace = true, cfg = OFF, hunter = order })
   expect(hunter_start_live(), 'H1: Hunter\'s start is the live one')
   local e = new_encounter()
   expect(live_listeners() == 0, 'H1: Hunter\'s start makes no expiry listener')
   expire(e)
   expect(W.next == 0, 'H1 (' .. order .. '): PATCH 39 off: the step is lost without a load (Hunter undoes ACE\'s fix): ' .. W.next)
end
-- H2 / H3
for _, order in ipairs({ 'before', 'after' }) do
   build({ ace = true, cfg = ON, hunter = order })
   expect(has('gift_letter_expiry: applied'), 'H2/H3 (' .. order .. '): PATCH 39 applied with Hunter mixed in ' .. order)
   local e = new_encounter()
   expect(live_listeners() == 1 and has('The Hunter\'s start is the live one')
          and has('got ACE\'s expiry listener after The Hunter\'s start (1 times)'), 'H2/H3 (' .. order .. '): one listener after Hunter\'s start')
   expire(e)
   expect(W.next == 1 and e._sv.bulletin == nil, 'H2/H3 (' .. order .. '): no load: exactly once: ' .. W.next)
end
-- H4
for _, order in ipairs({ 'before', 'after' }) do
   build({ ace = true, cfg = ON, hunter = order })
   local e = save_load(new_encounter())
   expect(live_listeners() == 1 and has('its expiry listener is back (1 times)'), 'H4 (' .. order .. '): the listener is made again on load')
   expire(e)
   expect(W.next == 1, 'H4 (' .. order .. '): after a load exactly once: ' .. W.next)
end
-- H5
build({ ace = true, cfg = ON, hunter = 'after' })
do
   new_encounter(letter(nil))
   expect(live_listeners() == 0 and not has('after The Hunter\'s start'), 'H5: a letter without an expiry: no listener from the start part')
end
-- H6
build({ ace = true, cfg = ON, hunter = 'before' })
do
   local e = new_encounter()
   expect(e:_on_dialog_tree_choice(nil, nil, 'thanks') == true and W.next == 1, 'H6: accepted: once')
   expire(e)
   expect(W.next == 1, 'H6: no expiry after the answer: ' .. W.next)
   e:destroy()
   expect(live_listeners() == 0, 'H6: ACE\'s destroy removes the listener made after Hunter\'s start')
end
print('Hunter ok')

-- The other mod (2026-12-12): the other mod's copy of the start (here over Hunter's), the twin on _destroy_bulletin and on
-- Bulletin:_on_remove_bulletin_timer (stand-ins: our own pass-throughs in chunks named like the other mod's files; the
-- _destroy_bulletin one counts its calls). The other mod first (the game session) and the other mod after ours (the title session):
-- PATCH 39 applies and does the work (a listener after the start, made again on load, the step exactly once); the step
-- goes through the twin's _destroy_bulletin; another mod's _destroy_bulletin: not applied
local v518_calls = 0
local function twin_stand_ins(Wd)
   local mk = 'local f, note = ...; return function(...) if note then note() end; return f(...) end'
   Wd.DDE.start = assert(loadstring(mk, '@aoc/patches/v1225_c.lua'))(Wd.DDE.start, nil)
   Wd.DDE._destroy_bulletin = assert(loadstring(mk, '@aoc/patches/v518_donationexpiry.lua'))(Wd.DDE._destroy_bulletin, function() v518_calls = v518_calls + 1 end)
   Wd.Bulletin._on_remove_bulletin_timer = assert(loadstring(mk, '@aoc/patches/v518_donationexpiry.lua'))(Wd.Bulletin._on_remove_bulletin_timer, nil)
end
for _, when in ipairs({ 'other_first', 'other_after' }) do
   build({ ace = true, cfg = ON, hunter = 'before', [when] = twin_stand_ins })
   v518_calls = 0
   expect(has('gift_letter_expiry: applied'), 'the other mod (' .. when .. '): PATCH 39 applied')
   local e = new_encounter()
   expect(live_listeners() == 1 and has('gift_letter_expiry: another mod\'s copy of the start is the live one (v1225_c.lua)'), 'the other mod (' .. when .. '): one listener after the twin\'s start')
   expire(e)
   expect(W.next == 1 and v518_calls == 1, 'the other mod (' .. when .. '): no load: exactly once, through the twin\'s _destroy_bulletin: ' .. W.next .. ' / ' .. v518_calls)
   local e2 = save_load(new_encounter())
   expect(live_listeners() == 1 and has('its expiry listener is back (1 times)'), 'the other mod (' .. when .. '): the listener is made again on load')
   expire(e2)
   expect(W.next == 2, 'the other mod (' .. when .. '): after a load exactly once: ' .. W.next)
end
build({ ace = true, cfg = ON, hunter = 'before', other_first = function(Wd)
   Wd.DDE._destroy_bulletin = assert(loadstring('local f = ...; return function(...) return f(...) end', '@other_mod/donation.lua'))(Wd.DDE._destroy_bulletin)
end })
expect(has('gift_letter_expiry: NOT applied (DonationDialogEncounter activate / _destroy_bulletin are not the stock ones'), 'the other mod: another mod\'s _destroy_bulletin: not applied')
print('the other mod ok')
print('PASS')
