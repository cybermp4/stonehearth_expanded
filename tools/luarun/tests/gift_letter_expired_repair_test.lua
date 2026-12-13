-- Offline test for gift_letter_expired_repair (opt-in; decision 16, the follow-up of dev-comment #5): the stock part in
-- stonehearth_expanded_bugfix and the ACE part, stonehearth_expanded_ace PATCH 71, one key mods.stonehearth_expanded_bugfix.gift_letter_expired_repair
-- for both. Loads the REAL stock (stonehearth.smod 1.1.0.949) services/server/bulletin_board/bulletin.lua,
-- bulletin_board_service.lua and game_master/controllers/encounters/donation_dialog_encounter.lua and, for ACE games, the
-- REAL Workshop ACE 0.9.6.21b monkey_patches/ace_bulletin.lua, ace_donation_dialog_encounter.lua and its class library
-- radiant/lib/unclasslib.lua (every class() class built by it, as in game), and The Hunter's (Workshop 2232330782)
-- hunter_donation_dialog_encounter.lua (mixed in before or after the mod's apply, the same event in game).
-- A save / load is a new session: new classes from the same files, the mods applied again with that session's switches,
-- every saved controller (the board service, the bulletins, the encounters) kept with its _sv and given the new class
-- (its plain Lua fields gone: listeners, loggers), persistent timers kept (their bound method found by name on the
-- restored object), Lua listeners and the async / game-loop queues dropped; then restore / activate, then
-- radiant:game_loaded, then game loops. A letter "expires" when its bulletin's persistent timer fires.
-- Stock game:
--  G1 the bug: a letter expired unopened (no fix in that session) leaves its quest waiting; a load with the repair off: still
--  G2 the repair: the next load moves it on exactly once, on the game loop after game_loaded (not inside it); another load: 0
--  G3 a mix (repair + gift_letter_expiry): only the expired one moves on; a pending letter, an answered one, a letter without
--     an expiry still on the board and a removed player's expired letter are left alone; the pending one later moves on
--     once (gift_letter_expiry), no double
--  G4 an encounter destroyed between game_loaded and the game loop: no call
--  G5 a script error in one encounter's next step: logged, the other still moves on
--  G6 an encounter made after the load whose letter expires (gift_letter_expiry off): not looked at in that session; the
--     next load moves it on once
--  G7 on by default, off when set to false, a stock file moved: not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- ACE game (the stock part stands down):
--  A1 ACE's listener lost by a load, the letter expired, the quest waiting (PATCH 39 off); the repair moves it on once
--  A2 the same with PATCH 39 on in the repair session: its re-made listener on the dead letter is removed, exactly once
--  A3 a pending letter at the load (repair + PATCH 39): left alone; it expires later: exactly once
--  A4 The Hunter (before / after the apply): its start makes no listener, so the letter expired even without a load;
--     the repair moves it on once (PATCH 39 off and on)
--  A5 ACE's bulletin file shifted: the ACE part not applied; on by default (the ACE part); set to false: both parts off
--  A6 the other mod (the twins stand-ins) before or after our fixes: the repair applies and moves the quest on once
-- Usage: luarun.exe <lua dll> gift_letter_expired_repair_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua>
--        <The Hunter's hunter/monkey_patches/hunter_donation_dialog_encounter.lua> [mutation]
--   mutation = stock_no_repair   the stock part never runs the next step: must FAIL
--   mutation = no_board_check    the stock part does not check that the letter is off the board: must FAIL
--   mutation = no_recheck        the stock part does not check again on the game loop: must FAIL
--   mutation = no_defer          the stock part runs inside game_loaded: must FAIL
--   mutation = ace_no_repair     the ACE part never runs the next step: must FAIL
--   mutation = ace_no_unlisten   the ACE part leaves PATCH 39's dead listener: must FAIL
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, HUNTER_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
assert(HUNTER_PATH and HUNTER_PATH:find('hunter_donation_dialog_encounter.lua', 1, true), 'arg 5: The Hunter\'s hunter_donation_dialog_encounter.lua')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BULLETIN_FILE = 'stonehearth/services/server/bulletin_board/bulletin.lua'
local BOARD_FILE = 'stonehearth/services/server/bulletin_board/bulletin_board_service.lua'
local DDE_FILE = 'stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua'
local ACE_BULLETIN_FILE = 'stonehearth_ace/monkey_patches/ace_bulletin.lua'
local ACE_DDE_FILE = 'stonehearth_ace/monkey_patches/ace_donation_dialog_encounter.lua'
local HUNTER_DDE_FILE = 'hunter/monkey_patches/hunter_donation_dialog_encounter.lua'
local SRC = {
   bulletin = read(ROOT .. '/' .. BULLETIN_FILE), board = read(ROOT .. '/' .. BOARD_FILE), dde = read(ROOT .. '/' .. DDE_FILE),
   ace_bulletin = read(ACE_ROOT .. '/monkey_patches/ace_bulletin.lua'), ace_dde = read(ACE_ROOT .. '/monkey_patches/ace_donation_dialog_encounter.lua'),
   hunter_dde = read(HUNTER_PATH),
}
local BUGFIX_SRC, ACEMOD_SRC = read(BUGFIX_PATH), read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local function mutate(src, pat, rep, name)
   local out, n = src:gsub(pat, rep)
   assert(n == 1, name .. ' mutation did not apply (' .. n .. ')')
   return out
end
local REPAIR_CALL = "local ok, err = pcall%(s%.e%._destroy_bulletin, s%.e%)   %-%- stock's next step, once"
if MUTATION == 'stock_no_repair' then
   BUGFIX_SRC = mutate(BUGFIX_SRC, REPAIR_CALL, 'local ok, err = true, nil', MUTATION)
elseif MUTATION == 'no_board_check' then
   BUGFIX_SRC = mutate(BUGFIX_SRC, 'or board:get_bulletin%(bsv%.id%) ~= nil then', 'then', MUTATION)
elseif MUTATION == 'no_recheck' then
   BUGFIX_SRC = mutate(BUGFIX_SRC, 'if okx and b == s%.b then', 'if true then', MUTATION)
elseif MUTATION == 'no_defer' then
   BUGFIX_SRC = mutate(BUGFIX_SRC, "radiant%.on_game_loop_once%('stonehearth_expanded gift_letter_expired_repair', function%(%)",
                       "(function(_, f) f() end)('now', function()", MUTATION)
elseif MUTATION == 'ace_no_repair' then
   ACEMOD_SRC = mutate(ACEMOD_SRC, REPAIR_CALL, 'local ok, err = true, nil', MUTATION)
elseif MUTATION == 'ace_no_unlisten' then
   ACEMOD_SRC = mutate(ACEMOD_SRC, '                     if l then\n                        s%.e%._active_duration_listener = nil',
                       '                     if false then\n                        s.e._active_duration_listener = nil', MUTATION)
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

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
local function plain_class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end

local W                                                  -- the running session
local SAVE                                               -- what a save keeps: the controllers (with their _sv) and the timers
local function new_game() SAVE = { board = nil, bulletins = {}, encounters = {} } end

local function flush()                                   -- the end of a game loop: async events, then game-loop callbacks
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
local function fire_radiant(ev)
   local ls = W.radiant_listeners
   for i = 1, #ls do
      local l = ls[i]
      if l.ev == ev and not l.done then l.done = true; l.run() end
   end
end
local function strip(o)                                  -- a load keeps a controller's saved variables only
   for k in pairs(o) do
      if k ~= '_sv' and k ~= '__saved_variables' then o[k] = nil end
   end
end

local function session(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, listeners = {}, radiant_listeners = {}, async = {}, loop = {}, next = 0, next_by = {},
         fail = opts.fail or {} }
   if not opts.defaults then   -- both keys are on by default: a session that does not name one has it off, as this test was written
      for _, k in ipairs({ 'mods.stonehearth_expanded_bugfix.gift_letter_expired_repair', 'mods.stonehearth_expanded_bugfix.gift_letter_expiry' }) do
         if W.cfg[k] == nil then W.cfg[k] = false end
      end
   end
   _G.class = (opts.ace and opts.unclass ~= false) and ACE_CLASS or plain_class
   _G.Bulletin, _G.BulletinBoardService = nil, nil
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   _G._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end }, csg = { Point3 = {} } }
   _G.radiant = {
      class = plain_class,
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
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,   -- by name, as the engine's
      is_almost_controller = function() return true end,
      gamestate = { now = function() return 0 end },
      check = { is_string = function(v) assert(type(v) == 'string') end },
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      create_datastore = function()
         local data = {}
         return { get_data = function() return data end, mark_changed = noop, destroy = noop }
      end,
      create_controller = function(name, id)
         assert(name == 'stonehearth:bulletin', 'not stubbed: create_controller ' .. tostring(name))
         local b = setmetatable({ _sv = {}, __saved_variables = SV }, W.Bulletin)
         b:initialize()
         b:create(id)
         SAVE.bulletins[#SAVE.bulletins + 1] = b
         return b
      end,
      mods = {},
   }
   _G.stonehearth = {
      calendar = { set_persistent_timer = function(_, name, dur, cb)
         local t = { name = name, dur = dur, cb = cb, alive = true }
         function t:destroy() self.alive = false end
         return t
      end, get_time_and_date = noop },
      catalog = { get_catalog_data = noop },
      town = { get_town = function(_, pid) if pid == 'player_1' then return { get_landing_location = noop } end return nil end },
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
   W.BBS = assert(loadstring(SRC.board, '@' .. BOARD_FILE))()
   W.DDE = assert(loadstring(opts.dde_prefix and (opts.dde_prefix .. SRC.dde) or SRC.dde, '@' .. DDE_FILE))()
   radiant.mods.require = function(p)
      if p == 'stonehearth.services.server.bulletin_board.bulletin' then return W.Bulletin end
      if p == 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter' then return W.DDE end
      return nil
   end
   radiant.mods.load_script = function(p) error('not stubbed load_script ' .. tostring(p)) end
   local function ace_patch()                            -- as ACE's monkey_patching: radiant.mixin copies the functions
      local ace_bulletin = opts.ace_bulletin_prefix and (opts.ace_bulletin_prefix .. SRC.ace_bulletin) or SRC.ace_bulletin
      for k, v in pairs(assert(loadstring(ace_bulletin, '@' .. ACE_BULLETIN_FILE))()) do if type(v) == 'function' then W.Bulletin[k] = v end end
      W.ace_dde_patch = assert(loadstring(SRC.ace_dde, '@' .. ACE_DDE_FILE))()
      for k, v in pairs(W.ace_dde_patch) do if type(v) == 'function' then W.DDE[k] = v end end
   end
   local function hunter_patch()                         -- as The Hunter's hunter_server.lua (radiant.mixin)
      for k, v in pairs(assert(loadstring(SRC.hunter_dde, '@' .. HUNTER_DDE_FILE))()) do if type(v) == 'function' then W.DDE[k] = v end end
   end
   assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace then ace_patch() end
   fire_radiant('radiant:required_loaded')
   if opts.ace then
      assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      if opts.hunter == 'before' then hunter_patch() end
      if opts.other_first then opts.other_first(W) end          -- The other mod installed before our fixes (the game session)
      fire_radiant('stonehearth_ace:server:required_loaded')
      if opts.hunter == 'after' then hunter_patch() end
      if opts.other_after then opts.other_after(W) end          -- The other mod installed after our fixes (the title session)
   end
   _G.aoc = nil
   -- the bulletin board service: made new, or restored from the save
   local board = SAVE.board
   if board then
      strip(board)
      setmetatable(board, W.BBS)
      board:initialize()
      board:restore()
   else
      local data = {}
      board = setmetatable({ __saved_variables = { get_data = function() return data end, mark_changed = noop } }, W.BBS)
      board:initialize()
      SAVE.board = board
   end
   stonehearth.bulletin_board = board
   -- the load: every saved controller gets this session's class back, then restore / activate, then game_loaded
   for _, b in ipairs(SAVE.bulletins) do
      strip(b)
      setmetatable(b, W.Bulletin)
      b:restore()
   end
   for _, e in ipairs(SAVE.encounters) do
      strip(e)
      setmetatable(e, W.DDE)
   end
   for _, e in ipairs(SAVE.encounters) do e:activate() end
   fire_radiant('radiant:game_loaded')
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local ARC = { trigger_next_encounter = function(_, ctx)  -- the quest's next step (arc.lua:274-290)
   if W.fail[ctx.encounter_name] then error('next step of ' .. ctx.encounter_name .. ' failed', 0) end
   W.next = W.next + 1
   W.next_by[ctx.encounter_name] = (W.next_by[ctx.encounter_name] or 0) + 1
end }
local function letter(timeout)
   return { expiration_timeout = timeout, nodes = { simple_message = { bulletin = { title = 'gift', choices = { thanks = { result = 'accept' } } } } } }
end
local function new_encounter(name, timeout, player)     -- radiant.create_controller -> initialize / activate, then start
   local e = setmetatable({ _sv = {}, __saved_variables = SV }, W.DDE)
   e:initialize()
   e:activate()
   local ctx = { player_id = player or 'player_1', arc = ARC, encounter_name = name, get = noop }
   e:start(ctx, letter(timeout == nil and '6h' or (timeout or nil)))
   SAVE.encounters[#SAVE.encounters + 1] = e
   return e
end
local function expire(e)                                 -- the letter's persistent timer fires
   local t = e._sv.bulletin and e._sv.bulletin._sv.active_duration_timer
   assert(t and t.alive, 'no timer to fire')
   t.cb()
   flush()
end
local function on_board(e) local b = e._sv.bulletin return b ~= nil and stonehearth.bulletin_board:get_bulletin(b:get_id()) == b end
local function live_listeners() local n = 0 for _, l in ipairs(W.listeners) do if l.alive then n = n + 1 end end return n end

local REPAIR = 'mods.stonehearth_expanded_bugfix.gift_letter_expired_repair'
local EXPIRY = 'mods.stonehearth_expanded_bugfix.gift_letter_expiry'

-- G7 / A5: switches ------------------------------------------------------------------------------------------------------
new_game(); session({ defaults = true })
expect(has('gift_letter_expired_repair: applied'), 'G7: applied by default')
new_game(); session()
expect(has('gift_letter_expired_repair: NOT applied (off (mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = false; default true))'), 'G7: off when set to false')
new_game(); session({ cfg = { [REPAIR] = true }, other_mod = true })
expect(has('gift_letter_expired_repair: applied'), 'G7: the other mod: applied (the other mod has no fix of this bug)')
new_game(); session({ cfg = { [REPAIR] = true }, dde_prefix = '\n' })
expect(has('gift_letter_expired_repair: NOT applied (DonationDialogEncounter is not the stock one'), 'G7: stock file moved -> not applied')
new_game(); session({ ace = true, defaults = true })
expect(has('gift_letter_expired_repair: NOT applied (ACE is installed') and has('gift_letter_expired_repair: on (at load'), 'A5: applied by default (the ACE part; the stock part stands down)')
new_game(); session({ ace = true })
expect(count('gift_letter_expired_repair: NOT applied (off') == 2, 'A5: off when set to false (both parts)')
new_game(); session({ ace = true, cfg = { [REPAIR] = true }, ace_bulletin_prefix = '\n' })
expect(has('gift_letter_expired_repair: NOT applied (ACE is installed') and has('gift_letter_expired_repair: NOT applied (Bulletin is not ACE 0.9.6.21b\'s'),
       'A5: ACE\'s bulletin file shifted -> the ACE part not applied (the stock part stood down)')
print('switches ok')

-- stock game -------------------------------------------------------------------------------------------------------------
-- G1 / G2
new_game(); session()
local e = new_encounter('heirbloom')
expire(e)
expect(W.next == 0 and e._sv.bulletin ~= nil and not on_board(e), 'G1: the letter expired unopened, the quest waits (the bug)')
session()
flush(); flush()
expect(W.next == 0 and e._sv.bulletin ~= nil, 'G1: a load with the repair off: still waiting')
session({ cfg = { [REPAIR] = true } })
expect(has('gift_letter_expired_repair: applied') and W.next == 0, 'G2: nothing inside game_loaded (deferred to the game loop)')
flush()
expect(W.next == 1 and W.next_by.heirbloom == 1 and e._sv.bulletin == nil, 'G2: the next game loop: the quest moves on once (' .. W.next .. ')')
expect(has('gift_letter_expired_repair: 1 of 1 gift-letter encounters loaded waited on a letter that expired unopened; 1 ran their next quest step once'), 'G2: log')
flush(); flush()
expect(W.next == 1, 'G2: once only')
session({ cfg = { [REPAIR] = true } })
flush()
expect(W.next == 0 and has('gift_letter_expired_repair: 1 gift-letter encounters loaded; none waits on a letter that expired unopened'), 'G2: the next load: nothing more')
-- G3
new_game(); session({ cfg = { [EXPIRY] = false } })
local ex = new_encounter('expired'); expire(ex)
local pend = new_encounter('pending')
local ans = new_encounter('answered')
expect(ans:_on_dialog_tree_choice(nil, nil, 'thanks') == true and W.next_by.answered == 1, 'G3: answered before the save')
local nox = new_encounter('no_expiry', false)
local gone = new_encounter('gone_player', '6h', 'player_gone'); expire(gone)
expect(on_board(pend) and on_board(nox) and not on_board(ex) and not on_board(gone), 'G3: board state before the save')
session({ cfg = { [REPAIR] = true, [EXPIRY] = true } })
flush()
expect(W.next == 1 and W.next_by.expired == 1, 'G3: only the expired letter moves on (' .. W.next .. ')')
expect(on_board(pend) and on_board(nox) and pend._sv.bulletin ~= nil and nox._sv.bulletin ~= nil and gone._sv.bulletin ~= nil,
       'G3: pending, no-expiry and the removed player\'s letters left alone')
expect(has('gift_letter_expired_repair: 1 of 5 gift-letter encounters loaded'), 'G3: log counts 1 of 5')
expire(pend)
expect(W.next == 2 and W.next_by.pending == 1 and W.next_by.expired == 1, 'G3: the pending one expires later: once (gift_letter_expiry), no double')
-- G4
new_game(); session()
e = new_encounter('destroyed'); expire(e)
session({ cfg = { [REPAIR] = true } })
e:destroy()
flush()
expect(W.next == 0, 'G4: destroyed between game_loaded and the game loop: no call (' .. W.next .. ')')
-- G5
new_game(); session()
local bad = new_encounter('bad'); expire(bad)
local good = new_encounter('good'); expire(good)
session({ cfg = { [REPAIR] = true }, fail = { bad = true } })
flush()
expect(W.next_by.good == 1 and has('2 ran their next quest step once (1 raised a script error: next step of bad failed)'), 'G5: the error logged, the other moved on')
-- G6
new_game(); session({ cfg = { [REPAIR] = true } })
flush()
expect(has('gift_letter_expired_repair: 0 gift-letter encounters loaded; none waits'), 'G6: a new game: nothing loaded')
e = new_encounter('after_load'); expire(e)
flush()
expect(W.next == 0 and e._sv.bulletin ~= nil, 'G6: made after the load, expired (gift_letter_expiry off): not looked at this session')
session({ cfg = { [REPAIR] = true } })
flush()
expect(W.next == 1 and W.next_by.after_load == 1, 'G6: the next load moves it on once')
print('stock game ok')

-- ACE game ---------------------------------------------------------------------------------------------------------------
local function ace_stuck(opts)                           -- ACE: the letter pending at a load, then expired: the quest waits
   new_game(); session(opts)
   local x = new_encounter('ace_letter')
   expect(live_listeners() == 1 or opts.hunter, 'ACE\'s start listens')
   session(opts)                                         -- the load drops ACE's listener (PATCH 39 off)
   expire(x)
   expect(W.next == 0 and x._sv.bulletin ~= nil and not on_board(x), 'ACE: the expiry after a load is lost (the bug)')
   return x
end
-- A1
e = ace_stuck({ ace = true })
session({ ace = true, cfg = { [REPAIR] = true } })
expect(has('gift_letter_expired_repair: NOT applied (ACE is installed') and has('gift_letter_expired_repair: on (at load'), 'A1: stock part stood down, ACE part on')
flush()
expect(W.next == 1 and e._sv.bulletin == nil and has('1 ran their next quest step once (0 dead expiry listeners removed)'), 'A1: once (' .. W.next .. ')')
-- A2
e = ace_stuck({ ace = true })
session({ ace = true, cfg = { [REPAIR] = true, [EXPIRY] = true } })
expect(has('gift_letter_expired_repair: applied') and has('gift_letter_expiry: applied') and live_listeners() == 1,
       'A2: PATCH 39 re-made the listener on the dead letter at activate')
flush()
expect(W.next == 1 and live_listeners() == 0 and has('(1 dead expiry listeners removed)'), 'A2: once, the dead listener removed (' .. W.next .. ', ' .. live_listeners() .. ')')
-- A3
new_game(); session({ ace = true })
e = new_encounter('ace_pending')
session({ ace = true, cfg = { [REPAIR] = true, [EXPIRY] = true } })
flush()
expect(W.next == 0 and on_board(e) and has('none waits on a letter that expired unopened'), 'A3: a pending letter at the load is left alone')
expire(e)
expect(W.next == 1, 'A3: it expires later: exactly once (' .. W.next .. ')')
-- A4
for _, order in ipairs({ 'before', 'after' }) do
   for _, p39 in ipairs({ false, true }) do
      new_game(); session({ ace = true, hunter = order })
      e = new_encounter('hunter_letter')
      expect(live_listeners() == 0, 'A4: Hunter\'s start makes no listener')
      expire(e)
      expect(W.next == 0 and e._sv.bulletin ~= nil, 'A4: with The Hunter the letter expired without a load and the quest waits')
      session({ ace = true, hunter = order, cfg = { [REPAIR] = true, [EXPIRY] = p39 } })
      flush()
      expect(W.next == 1 and e._sv.bulletin == nil and live_listeners() == 0,
             'A4 (Hunter ' .. order .. ', PATCH 39 ' .. tostring(p39) .. '): the repair moves it on once (' .. W.next .. ')')
   end
end
-- A6 (2026-12-12): the other mod's fix on _destroy_bulletin and the expiry, the twin on start (stand-ins: our own pass-throughs in
-- chunks named like the other mod's files; the _destroy_bulletin one counts its calls), installed before our fixes (the game
-- session) or after them (the title session; the identity test reads _destroy_bulletin again at game_loaded): the
-- repair applies and moves the stuck quest on once, through the twin's _destroy_bulletin
local v518_calls = 0
local function twin_stand_ins(Ws)
   local mk = 'local f, note = ...; return function(...) if note then note() end; return f(...) end'
   Ws.DDE.start = assert(loadstring(mk, '@aoc/patches/v1225_c.lua'))(Ws.DDE.start, nil)
   Ws.DDE._destroy_bulletin = assert(loadstring(mk, '@aoc/patches/v518_donationexpiry.lua'))(Ws.DDE._destroy_bulletin, function() v518_calls = v518_calls + 1 end)
   Ws.Bulletin._on_remove_bulletin_timer = assert(loadstring(mk, '@aoc/patches/v518_donationexpiry.lua'))(Ws.Bulletin._on_remove_bulletin_timer, nil)
end
for _, when in ipairs({ 'other_first', 'other_after' }) do
   for _, p39 in ipairs({ false, true }) do
      e = ace_stuck({ ace = true })
      v518_calls = 0
      session({ ace = true, cfg = { [REPAIR] = true, [EXPIRY] = p39 }, [when] = twin_stand_ins })
      expect(has('gift_letter_expired_repair: applied'), 'A6 (' .. when .. ', PATCH 39 ' .. tostring(p39) .. '): applied')
      flush()
      expect(W.next == 1 and e._sv.bulletin == nil and v518_calls == 1 and live_listeners() == 0,
             'A6 (' .. when .. ', PATCH 39 ' .. tostring(p39) .. '): once, through the twin\'s _destroy_bulletin (' .. W.next .. ', ' .. v518_calls .. ')')
   end
end
print('ACE game ok')
print('PASS')
