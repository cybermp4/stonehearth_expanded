-- baked_test.lua - offline test of patches\smod_new\stonehearth\stonehearth_expanded\baked.lua (RC 3 round 3, package P0),
-- the shared helper of the base-game fixes baked into stock files. Loaded as the game loads it, in a model of the game's
-- sandbox: strict globals (reading or writing an undeclared global throws), debug with getinfo / traceback / getlocal
-- only, a loadstring that drops the chunk name.
--  A. on(name): the one switch rule (switch_rule_test.lua's value table): unset = on, the off words = off, the on words
--     = on, anything else = on with ONE warning line naming the setting; read once per name; a config error = on;
--  B. ran(name, what): a line the first time, then every 100th (with the count), per name; a '%' in the text is safe;
--  C. own() and the slot check, through a fixture stock file written the way baked.lua's header says: at the first game
--     loop ours in the slot gives one on line (an off line with the switch off, "no switch" with opts.switch = false); a
--     function from a listed the other mod twin file (a chunk named like .../aoc/patches/<file>, also with backslashes) is
--     replaced by ours, said; a file of the other mod not listed (mixed, or another slot's twin), another mod's function and an
--     empty slot are left, said; with our switch off the other mod's twin is left; ace_replaces with ACE loaded: left, without
--     ACE: taken back; each slot once per load; a registration after the first game loop is checked at the next one; a
--     second radiant:required_loaded checks every slot again; a fix without a switch reads no setting and takes its slot
--     back from its the other mod twin too; ran() from the fixture; the fixture runs stock's code with the switch off and when the
--     helper cannot be loaded; a bad own() call and a missing game loop hook are logged, not thrown.
-- Usage: luarun.exe <lua dll> baked_test.lua <baked.lua> [mutation]
--   mutation = inverted (the switch rule inverted) | notake (the take-back disabled) | takeall (any holder taken back)
--              | everycall (ran logs every call); each must FAIL
local BAKED_PATH, MUTATION = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BAKED_SRC = read(BAKED_PATH)
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
if MUTATION == 'inverted' then
   BAKED_SRC = mutate(BAKED_SRC, '      return false, raw\n   elseif v == true or v == 1 then\n      return true, raw\n',
                                 '      return true, raw\n   elseif v == true or v == 1 then\n      return false, raw\n')
elseif MUTATION == 'notake' then
   BAKED_SRC = mutate(BAKED_SRC, '      e.cls[e.field] = e.fn\n', '      local _ = e.fn\n')
elseif MUTATION == 'takeall' then
   BAKED_SRC = mutate(BAKED_SRC, "local twin = type(now) == 'function' and twin_file(now, e.twins) or nil",
                                 "local twin = type(now) == 'function' and (twin_file(now, e.twins) or 'any') or nil")
elseif MUTATION == 'everycall' then
   BAKED_SRC = mutate(BAKED_SRC, 'if n == 1 or n % LOG_EVERY == 0 then', 'if true then')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- the game's sandbox ---------------------------------------------------------------------------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local function game_env(R, req)
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                 -- the game's loadstring drops the chunk name
   env.radiant = R
   env.require = req
   env._G = env
   return setmetatable(env, {
      __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
      __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
end

-- a world: the radiant parts baked.lua uses, its module, and the game loop / required_loaded drivers
local KEY = 'mods.stonehearth.stonehearth_expanded_'
local function new_world()
   local W = { log = {}, cfg = {}, loop = {}, rl = {}, reads = {}, cfg_error = false }
   W.radiant = {
      log = { write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },   -- as the game's: fmt is a format
      util = { get_global_config = function(k, d)
                  W.reads[k] = (W.reads[k] or 0) + 1
                  if W.cfg_error then error('config not ready') end
                  local v = W.cfg[k]; if v == nil then return d end return v
               end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
      events = { listen = function(sender, ev, a, b)
                    assert(sender == W.radiant, 'listen on radiant')
                    if ev == 'radiant:required_loaded' then W.rl[#W.rl + 1] = function() if b then b(a) else a() end end end
                    return { destroy = function() end }
                 end },
   }
   W.env = game_env(W.radiant, function(p) error('require ' .. tostring(p)) end)
   W.B = setfenv(assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua')), W.env)()
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.required_loaded() for _, f in ipairs(W.rl) do f() end end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   function W.line(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   function W.global(k, v) rawset(W.env, k, v) end
   return W
end

-- A: on(name) ----------------------------------------------------------------------------------------------------------------
local OFF_VALUES = { false, 0, '0', 'false', 'off', ' OFF ', 'False', '\t0 ' }
local ON_VALUES = { true, 1, '1', 'true', 'on', ' On ', 'TRUE', ' 1' }
local JUNK_VALUES = { 'yes', 'no', '', 'enable', 2, '2', 0.5, -1, {} }
do
   local W = new_world()
   expect(W.B.on('fx') == true and #W.log == 0, 'A: unset = on, no line')
   for _, v in ipairs(OFF_VALUES) do
      W = new_world(); W.cfg[KEY .. 'fx'] = v
      expect(W.B.on('fx') == false and #W.log == 0, 'A: ' .. string.format('%q', tostring(v)) .. ' = off, no line')
   end
   for _, v in ipairs(ON_VALUES) do
      W = new_world(); W.cfg[KEY .. 'fx'] = v
      expect(W.B.on('fx') == true and #W.log == 0, 'A: ' .. string.format('%q', tostring(v)) .. ' = on, no line')
   end
   for _, v in ipairs(JUNK_VALUES) do
      W = new_world(); W.cfg[KEY .. 'fx'] = v
      local first = W.B.on('fx')
      local second = W.B.on('fx')
      expect(first == true and second == true, 'A: ' .. string.format('%q', tostring(v)) .. ' = the default (on)')
      expect(#W.log == 1 and W.count('stonehearth_expanded: baked: setting ' .. KEY .. 'fx = ') == 1
             and W.count('is not a switch value') == 1 and W.count('its default (on) is used') == 1,
             'A: ' .. string.format('%q', tostring(v)) .. ': one warning line naming the setting (' .. #W.log .. ' lines)')
   end
   W = new_world(); W.cfg[KEY .. 'fx'] = 0
   expect(W.B.on('fx') == false, 'A: read once: off')
   W.cfg[KEY .. 'fx'] = 1
   expect(W.B.on('fx') == false and W.reads[KEY .. 'fx'] == 1, 'A: read once per name (a later change counts from the next load)')
   W = new_world(); W.cfg[KEY .. 'fx_a'] = 'off'
   expect(W.B.on('fx_a') == false and W.B.on('fx_b') == true, 'A: each name its own setting')
   W = new_world(); W.cfg_error = true
   expect(W.B.on('fx') == true and #W.log == 0, 'A: a config error = the default (on)')
end

-- B: ran(name, what) ---------------------------------------------------------------------------------------------------------
do
   local W = new_world()
   for _ = 1, 250 do W.B.ran('fx', 'did 50% of it') end
   expect(W.count('stonehearth_expanded: baked: fx: did 50% of it') == 3, 'B: 250 calls give 3 lines (' .. W.count('baked: fx:') .. ')')
   expect(W.line('fx: did 50% of it (the first time)') ~= nil and W.line('fx: did 50% of it (100 times)') ~= nil
          and W.line('fx: did 50% of it (200 times)') ~= nil, 'B: the first time, then the 100th and 200th, with the count')
   W.B.ran('fy', 'other')
   expect(W.count('baked: fy: other (the first time)') == 1 and W.count('baked: fx:') == 3, 'B: per name')
end

-- C: own() and the slot check --------------------------------------------------------------------------------------------
-- a stock service file patched the way baked.lua's header says (the require on a blank line, own() after each function)
local FIXTURE = [[
local FixtureService = {}

local stonehearth_expanded_baked_ok, stonehearth_expanded_baked = pcall(require, 'stonehearth.stonehearth_expanded.baked')   -- [stonehearth_expanded]
function FixtureService:feed(worker)
   if stonehearth_expanded_baked_ok and stonehearth_expanded_baked.on('fx_feed') then return 'fixed:' .. worker end
   return 'stock:' .. worker
end
if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.own('fx_feed', FixtureService, 'feed', FixtureService.feed, { 'v900_twin.lua' }) end
function FixtureService:guard(x)
   if x == nil then if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.ran('fx_guard', 'a nil x was skipped') end return nil end
   return x + 1
end
if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.own('fx_guard', FixtureService, 'guard', FixtureService.guard, nil, { switch = false }) end
function FixtureService:mixed()
   return 'ours'
end
if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.own('fx_mixed', FixtureService, 'mixed', FixtureService.mixed, { 'v901_twin.lua' }) end
function FixtureService:acey()
   return 'ours'
end
if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.own('fx_ace', FixtureService, 'acey', FixtureService.acey, { 'v902_twin.lua' }, { ace_replaces = true }) end
return FixtureService
]]
local FIXTURE_FILE = 'stonehearth/services/server/fixture/fixture_service.lua'
local function load_fixture(W, src, file, no_helper)
   local env = game_env(W.radiant, function(p)
      if no_helper then error('module ' .. tostring(p) .. ' not found') end
      assert(p == 'stonehearth.stonehearth_expanded.baked', 'require ' .. tostring(p))
      return W.B
   end)
   return setfenv(assert(loadstring(src or FIXTURE, '@' .. (file or FIXTURE_FILE))), env)()
end
-- a function defined in another mod's file (a chunk named like it, as the game names a loaded file's functions)
local function foreign(path, inner)
   return assert(loadstring('local inner = ...; return function(self, ...) return "other:" .. tostring(inner and inner(self, ...)) end',
                            '@' .. path))(inner)
end
local function other_mod(file, inner) return foreign('mods/aoc/patches/' .. file, inner) end

do   -- C1: nothing over ours
   local W = new_world()
   local F = load_fixture(W)
   local feed, guard = F.feed, F.guard
   W.required_loaded()
   expect(#W.log == 0 and #W.loop == 1, 'C1: nothing logged before the first game loop, one check waiting')
   W.game_loop()
   expect(W.count('baked: fx_feed: on (feed, ' .. FIXTURE_FILE .. ':4-7: in its slot)') == 1, 'C1: one on line for fx_feed (' .. tostring(W.line('fx_feed')) .. ')')
   expect(W.count('baked: fx_guard: on (no switch; guard, ' .. FIXTURE_FILE .. ':9-12: in its slot)') == 1, 'C1: fx_guard: on, no switch (' .. tostring(W.line('fx_guard')) .. ')')
   expect(W.count('baked: fx_mixed: on (') == 1 and W.count('baked: fx_ace: on (') == 1 and #W.log == 4, 'C1: one line per slot (' .. #W.log .. ')')
   expect(F.feed == feed and F.guard == guard, 'C1: slots unchanged')
   W.game_loop()
   expect(#W.log == 4 and #W.loop == 0, 'C1: each slot once per load')
   expect(F:feed('w') == 'fixed:w' and F:guard(1) == 2, 'C1: the fixture runs the fix')
   expect(F:guard(nil) == nil and W.count('baked: fx_guard: a nil x was skipped (the first time)') == 1, 'C1: ran() from the fixture')
end
do   -- C2: the other mod's twin over ours (the other mod installs on required_loaded, before the first game loop), with / and \ paths
   for _, style in ipairs({ 'slash', 'backslash' }) do
      local W = new_world()
      local F = load_fixture(W)
      local ours = F.feed
      W.global('aoc', {})
      W.required_loaded()
      local twin = style == 'slash' and other_mod('v900_twin.lua', ours)
                   or foreign('C:\\Program Files (x86)\\Steam\\steamapps\\workshop\\content\\571740\\0\\aoc\\patches\\v900_twin.lua', ours)
      F.feed = twin
      expect(F:feed('w') == 'other:fixed:w', 'C2 ' .. style .. ': the other mod\'s twin holds the slot before the check')
      W.game_loop()
      expect(F.feed == ours and F:feed('w') == 'fixed:w', 'C2 ' .. style .. ': ours back in the slot')
      expect(W.count('baked: fx_feed: on (feed, ' .. FIXTURE_FILE .. ':4-7: took it back from the other mod\'s twin v900_twin.lua; one fix per bug, ours)') == 1,
             'C2 ' .. style .. ': said (' .. tostring(W.line('fx_feed')) .. ')')
   end
end
do   -- C3: a file of the other mod not listed (mixed), another slot's twin, another mod's function, an empty slot: left
   local W = new_world()
   local F = load_fixture(W)
   W.required_loaded()
   local mixed = other_mod('v548_wins.lua', F.mixed)
   local other_twin = other_mod('v900_twin.lua', F.acey)                       -- fx_feed's twin file in fx_ace's slot
   local other = foreign('mods/othermod/other_patch.lua', F.guard)
   F.mixed, F.acey, F.guard, F.feed = mixed, other_twin, other, nil
   W.game_loop()
   expect(F.mixed == mixed and W.count('baked: fx_mixed: NOT in its slot: mixed is held by mods/aoc/patches/v548_wins.lua:1-1 (ours: '
          .. FIXTURE_FILE .. ':14-16); left as it is (switch: on)') == 1, 'C3: a file of the other mod not listed: left, said (' .. tostring(W.line('fx_mixed')) .. ')')
   expect(F.acey == other_twin and W.count('baked: fx_ace: NOT in its slot: acey is held by mods/aoc/patches/v900_twin.lua:1-1') == 1,
          'C3: another slot\'s twin file: left, said')
   expect(F.guard == other and W.count('baked: fx_guard: NOT in its slot: guard is held by mods/othermod/other_patch.lua:1-1') == 1
          and W.count('left as it is (switch: none)') == 1, 'C3: another mod\'s function: left, said (' .. tostring(W.line('fx_guard')) .. ')')
   expect(F.feed == nil and W.count('baked: fx_feed: NOT in its slot: feed is held by a nil') == 1, 'C3: an empty slot: left, said')
end
do   -- C4: our switch off: ours in the slot runs stock's code; the other mod's twin is left (the other mod's fix runs)
   local W = new_world()
   W.cfg[KEY .. 'fx_feed'] = 0
   local F = load_fixture(W)
   W.required_loaded()
   W.game_loop()
   expect(F:feed('w') == 'stock:w' and W.count('baked: fx_feed: off (' .. KEY .. 'fx_feed = 0: stock\'s code runs; feed, ') == 1,
          'C4: off: stock\'s code, said (' .. tostring(W.line('fx_feed')) .. ')')
   W = new_world()
   W.cfg[KEY .. 'fx_feed'] = 'off'
   F = load_fixture(W)
   W.required_loaded()
   local twin = other_mod('v900_twin.lua', F.feed)
   F.feed = twin
   W.game_loop()
   expect(F.feed == twin and W.count('baked: fx_feed: off (' .. KEY .. 'fx_feed = off; feed is held by the other mod\'s twin v900_twin.lua') == 1,
          'C4: off: the other mod\'s twin left, said (' .. tostring(W.line('fx_feed')) .. ')')
end
do   -- C5: ace_replaces: with ACE loaded the other mod's twin is left, without ACE it is taken back
   local W = new_world()
   W.global('stonehearth_ace', {})
   local F = load_fixture(W)
   W.required_loaded()
   local twin = other_mod('v902_twin.lua', F.acey)
   F.acey = twin
   W.game_loop()
   expect(F.acey == twin and W.count('baked: fx_ace: NOT in its slot: acey is held by the other mod\'s twin v902_twin.lua in a game with ACE') == 1,
          'C5: ACE loaded: left, said (' .. tostring(W.line('fx_ace')) .. ')')
   W = new_world()
   F = load_fixture(W)
   W.required_loaded()
   local ours = F.acey
   F.acey = other_mod('v902_twin.lua', ours)
   W.game_loop()
   expect(F.acey == ours and W.count('baked: fx_ace: on (acey, ') == 1, 'C5: no ACE: taken back')
end
do   -- C6: a fix without a switch reads no setting
   local W = new_world()
   W.cfg[KEY .. 'fx_guard'] = 0
   local F = load_fixture(W)
   W.required_loaded()
   W.game_loop()
   expect(W.count('baked: fx_guard: on (no switch;') == 1 and (W.reads[KEY .. 'fx_guard'] or 0) == 0 and F:guard(1) == 2,
          'C6: no switch: no setting read, on')
end
do   -- C7: a file loaded after the first game loop: checked at the next one; C8: a second load checks every slot again
   local W = new_world()
   local F = load_fixture(W)
   W.required_loaded()
   W.game_loop()
   local n = #W.log
   local G = load_fixture(W, FIXTURE, 'stonehearth/services/server/fixture/late_service.lua')
   local ours = G.feed
   G.feed = other_mod('v900_twin.lua', ours)
   expect(#W.log == n and #W.loop == 1, 'C7: a late registration waits for the next game loop')
   W.game_loop()
   expect(G.feed == ours and W.count('took it back from the other mod\'s twin v900_twin.lua') == 1
          and W.count('baked: fx_feed: on (feed, stonehearth/services/server/fixture/late_service.lua:4-7: took it back') == 1
          and #W.log == n + 4, 'C7: late file: its slots checked, the first file\'s not again (' .. (#W.log - n) .. ' lines)')
   -- second load: the other mod installs again over both files' slots
   local ours_f = F.feed
   F.feed = other_mod('v900_twin.lua', ours_f)
   G.feed = other_mod('v900_twin.lua', ours)
   W.required_loaded()
   W.game_loop()
   expect(F.feed == ours_f and G.feed == ours and W.count('took it back from the other mod\'s twin v900_twin.lua') == 3
          and #W.log == n + 12, 'C8: a second required_loaded: every slot checked again (' .. (#W.log - n) .. ' lines)')
end
do   -- C9: the helper cannot be loaded: the fixture runs stock's code, no error
   local W = new_world()
   local ok, F = pcall(load_fixture, W, FIXTURE, nil, true)
   expect(ok and F:feed('w') == 'stock:w' and F:guard(nil) == nil and F:guard(1) == 2 and #W.loop == 0 and #W.log == 0,
          'C9: no helper: stock\'s code, nothing registered (' .. tostring(ok and '' or F) .. ')')
end
do   -- C10: the sandbox model holds (an undeclared global throws), and the module made no global
   local W = new_world()
   expect(not pcall(function() return W.env.aoc end) and not pcall(function() return W.env.os end), 'C10: strict globals in the model')
   local F = load_fixture(W)
   W.required_loaded()
   W.game_loop()
   local made = {}
   for k in pairs(W.env) do
      local known = false
      for _, d in ipairs(DECLARED) do if d == k then known = true end end
      if not known and k ~= 'debug' and k ~= 'loadstring' and k ~= 'radiant' and k ~= 'require' and k ~= '_G' then made[#made + 1] = k end
   end
   expect(#made == 0 and F ~= nil, 'C10: no global made (' .. table.concat(made, ', ') .. ')')
end
do   -- C11: own() with no class or no function: not registered, said; no game loop hook: said, no error
   local W = new_world()
   W.B.own('fx_bad', nil, 'f', function() end, {})
   W.B.own('fx_bad2', {}, 'f', nil, {})
   expect(#W.loop == 0 and W.count('baked: fx_bad: own(): f has no class table or no function; not registered') == 1
          and W.count('baked: fx_bad2: own()') == 1, 'C11: bad own(): not registered, said')
   W.radiant.on_game_loop_once = nil
   local ok = pcall(W.B.own, 'fx_x', { f = print }, 'f', print, {})
   expect(ok and W.count('baked: no slot check: radiant.on_game_loop_once failed') == 1, 'C11: no game loop hook: said, no error')
end

do   -- C12: a fix without a switch whose the other mod twin holds the slot: taken back (its setting is never read)
   local W = new_world()
   W.cfg[KEY .. 'fx_plain'] = 0
   local cls = {}
   local fn = assert(loadstring('return function() return 1 end', '@stonehearth/fixture/plain.lua'))()
   cls.f = fn
   W.B.own('fx_plain', cls, 'f', fn, { 'v903_twin.lua' }, { switch = false })
   cls.f = other_mod('v903_twin.lua', fn)
   W.game_loop()
   expect(cls.f == fn and (W.reads[KEY .. 'fx_plain'] or 0) == 0 and W.count('baked: fx_plain: on (no switch; f, stonehearth/fixture/plain.lua:1-1: '
          .. 'took it back from the other mod\'s twin v903_twin.lua; one fix per bug, ours)') == 1,
          'C12: no switch, the other mod\'s twin: taken back, said (' .. tostring(W.line('fx_plain')) .. ')')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
