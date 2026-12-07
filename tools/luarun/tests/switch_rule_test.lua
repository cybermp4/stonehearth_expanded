-- switch_rule_test.lua - offline check of the one switch rule of all our mods (pre-beta review 2026-11-22, items 2 / 3):
--   off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on" (any case, spaces around allowed),
--   unset = the default, anything else = the default with ONE log line per setting.
-- For each file it takes the reader out of the file's own text (so the test runs exactly the shipped code), runs the
-- same table of values through it, and checks that the file reads no setting past the reader (every
-- get_global_config of the file is inside the reader).
-- Usage: luarun.exe <lua-5.1.5.dll> switch_rule_test.lua <worktree root> [mutation]
--   mutation: 'loose' turns the ACE server reader's off words into on words, to show the test catches a wrong rule.
local ROOT, MUTATION = arg[1], arg[2]
assert(ROOT, 'usage: switch_rule_test.lua <worktree root> [mutation]')
local fails = 0
local function expect(c, what) if not c then fails = fails + 1; print('FAIL ' .. what) end end
local function read(rel)
   local f = assert(io.open(ROOT .. '/' .. rel, 'rb'), rel); local s = f:read('*a'); f:close()
   return (s:gsub('\r\n', '\n'))
end
local function plain_find(s, pat, init) return s:find(pat, init or 1, true) end

-- the text from `first` (a line start) to the end of the line holding `last`; also: the number of get_global_config
-- calls outside that block
local function cut(src, first, last, rel)
   local a = assert(plain_find(src, first), rel .. ': no ' .. first)
   local b = assert(plain_find(src, last, a), rel .. ': no ' .. last)
   local e = plain_find(src, '\n', b) or #src
   local block = src:sub(a, e)
   local rest = src:sub(1, a - 1) .. src:sub(e + 1)
   local outside = 0
   for line in rest:gmatch('[^\n]*') do
      if line:find('get_global_config', 1, true) and not line:match('^%s*%-%-') then outside = outside + 1 end
   end
   return block, outside
end

-- run a block in its own environment: CFG = the settings, LOG = the log lines
local CFG, LOG = {}, {}
local function env()
   local e = setmetatable({}, { __index = _G })
   e.log = function(msg) LOG[#LOG + 1] = tostring(msg) end
   e.radiant = {
      util = { get_global_config = function(k, d) local v = CFG[k]; if v == nil then return d end return v end },
      log = { write_ = function(_, _, fmt, ...) LOG[#LOG + 1] = string.format(fmt, ...) end },
   }
   e.stonehearth_expanded_ace, e.stonehearth_expanded_ace_client = {}, {}
   for _, m in ipairs({ 'stonehearth_expanded_aifix', 'stonehearth_expanded_bugfix', 'stonehearth_expanded_bugfix_client', 'stonehearth_expanded_buildfix', 'stonehearth_expanded_markers', 'stonehearth_expanded_tracefix' }) do e[m] = {} end
   return e
end
local function load_block(block, tail, name)
   local chunk = assert(loadstring(block .. '\n' .. tail, '=' .. name))
   setfenv(chunk, env())
   return chunk
end

-- the value table: { setting, off / on / 'default' (junk: default + one log line) }
local OFF_VALUES = { false, 0, '0', 'false', 'off', ' OFF ', 'False', '\t0 ' }
local ON_VALUES = { true, 1, '1', 'true', 'on', ' On ', 'TRUE', ' 1' }
local JUNK_VALUES = { 'yes', 'no', '', 'enable', 2, '2', 0.5, -1, {} }

-- check one on/off reader. read(key, default) -> the value; off / on = what the reader gives for off / on
local function check_onoff(label, full_key, read, off, on, defaults)
   for _, d in ipairs(defaults) do
      CFG, LOG = {}, {}
      expect(read(d) == d, label .. ': unset = the default ' .. tostring(d))
      expect(#LOG == 0, label .. ': unset: no log line')
      for _, v in ipairs(OFF_VALUES) do
         CFG, LOG = { [full_key] = v }, {}
         expect(read(d) == off, label .. ': ' .. string.format('%q', tostring(v)) .. ' = off (default ' .. tostring(d) .. ')')
         expect(#LOG == 0, label .. ': ' .. tostring(v) .. ': no log line')
      end
      for _, v in ipairs(ON_VALUES) do
         CFG, LOG = { [full_key] = v }, {}
         expect(read(d) == on, label .. ': ' .. string.format('%q', tostring(v)) .. ' = on (default ' .. tostring(d) .. ')')
         expect(#LOG == 0, label .. ': ' .. tostring(v) .. ': no log line')
      end
   end
end
-- junk: the default, one log line naming the setting, and no second line for a second read
local function check_junk(label, full_key, read, d, fresh)
   for _, v in ipairs(JUNK_VALUES) do
      local r = fresh()
      CFG, LOG = { [full_key] = v }, {}
      expect(r(d) == d, label .. ': junk ' .. string.format('%q', tostring(v)) .. ' = the default ' .. tostring(d))
      expect(#LOG == 1 and LOG[1]:find('setting ' .. full_key .. ' = ', 1, true) and LOG[1]:find('is not a', 1, true),
            label .. ': junk ' .. tostring(v) .. ': one log line (' .. tostring(LOG[1]) .. ')')
      r(d)
      expect(#LOG == 1, label .. ': junk ' .. tostring(v) .. ': the line is written once')
   end
end

-- 1) stonehearth_expanded_ace server: switch() (0 / 1, valued numbers, words), flag() (false / true), opted_in --------------
do
   local rel = 'mods/stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'
   local src = read(rel)
   if MUTATION == 'loose' then
      src = src:gsub("local SWITCH_OFF = { %['0'%] = true, %['false'%] = true, %['off'%] = true }",
            "local SWITCH_OFF = { ['0'] = true, ['false'] = true }", 1)
   end
   local block, outside = cut(src, 'local SWITCH_OFF = ', 'stonehearth_expanded_ace._switch, stonehearth_expanded_ace._flag = switch, flag', rel)
   expect(outside == 0, rel .. ': every setting goes through switch / flag (' .. outside .. ' other get_global_config)')
   local tail = 'return switch, flag, upto, at_least, is_on'
   local function fresh() return select(1, load_block(block, tail, 'ace_server')()) end
   local switch, flag, upto, at_least, is_on = load_block(block, tail, 'ace_server')()
   local K = 'mods.stonehearth.stonehearth_expanded_x'
   check_onoff('ACE switch', K, function(d) return switch('stonehearth_expanded_x', d) end, 0, 1, { 0, 1 })
   check_junk('ACE switch', K, function(d) return fresh()('stonehearth_expanded_x', d) end, 1, function() local s = fresh(); return function(d) return s('stonehearth_expanded_x', d) end end)
   check_onoff('ACE flag', 'mods.stonehearth_expanded_bugfix.y', function(d) return flag('mods.stonehearth_expanded_bugfix.y', d) end, false, true, { false, true })
   check_junk('ACE flag', 'mods.stonehearth_expanded_bugfix.y', nil, true, function()
      local _, f = load_block(block, tail, 'ace_server')()
      return function(d) return f('mods.stonehearth_expanded_bugfix.y', d) end
   end)
   -- valued: a mode 0-2 takes 2 and "2", not 3; seconds take any number >= 0; words
   CFG, LOG = { [K] = 2 }, {}
   expect(switch('stonehearth_expanded_x', 1, nil, upto(0, 2)) == 2, 'ACE valued: 2 = mode 2')
   CFG = { [K] = ' 2 ' }
   expect(switch('stonehearth_expanded_x', 1, nil, upto(0, 2)) == 2, 'ACE valued: " 2 " = mode 2')
   expect(#LOG == 0, 'ACE valued: no log line for a valid value')
   local s2 = fresh()
   CFG, LOG = { [K] = 3 }, {}
   expect(s2('stonehearth_expanded_x', 1, nil, upto(0, 2)) == 1 and #LOG == 1, 'ACE valued: 3 = the default, one log line')
   CFG, LOG = { [K] = 25 }, {}
   expect(switch('stonehearth_expanded_x', 1, nil, at_least(0)) == 25 and #LOG == 0, 'ACE valued: 25 seconds')
   CFG, LOG = { [K] = 'Frostfeast' }, {}
   expect(switch('stonehearth_expanded_x', 1, { frostfeast = true }) == 'frostfeast' and #LOG == 0, 'ACE words: "Frostfeast" = the word')
   CFG, LOG = { [K] = 'off' }, {}
   expect(switch('stonehearth_expanded_x', 1, { frostfeast = true }) == 0, 'ACE words: "off" stays off')
   -- is_on and the default when nothing is passed (a switch(key) call with no default reads as off; water_merge_level passes 1 since 2026-12-05)
   CFG, LOG = {}, {}
   expect(switch('stonehearth_expanded_x') == 0, 'ACE switch: no default given = off')
   expect(is_on(1) and not is_on(0), 'ACE is_on')
   -- opted_in (PATCH 40 and the others) uses switch(): check its text is the one rule's
   expect(src:find('local function opted_in(key, default)', 1, true) and src:find('return tonumber(switch(key, default)) == 1', 1, true),
         rel .. ': opted_in reads switch()')
   print('1 ACE server ok')
end

-- 2) stonehearth_expanded_ace client: switch() with the event words and the hold seconds -----------------------------------
do
   local rel = 'mods/stonehearth_expanded_ace/stonehearth_expanded_ace_client.lua'
   local src = read(rel)
   local block, outside = cut(src, 'local SWITCH_OFF = ', 'stonehearth_expanded_ace_client._switch = switch', rel)
   expect(outside == 0, rel .. ': every setting goes through switch (' .. outside .. ' other get_global_config)')
   local function fresh() return load_block(block, 'return switch', 'ace_client')() end
   local switch = fresh()
   local K = 'mods.stonehearth.stonehearth_expanded_x'
   check_onoff('ACE client switch', K, function(d) return switch('stonehearth_expanded_x', d) end, 0, 1, { 0, 1 })
   check_junk('ACE client switch', K, nil, 1, function() local s = fresh(); return function(d) return s('stonehearth_expanded_x', d) end end)
   local words = { candledark = true, frostfeast = true, firstbloom = true }
   CFG, LOG = { [K] = 'CandleDark' }, {}
   expect(switch('stonehearth_expanded_x', 1, words) == 'candledark' and #LOG == 0, 'ACE client: event word')
   CFG, LOG = { [K] = 12 }, {}
   expect(switch('stonehearth_expanded_x', 1, nil, function(n) return n >= 0 end) == 12 and #LOG == 0, 'ACE client: 12 s hold')
   local s2 = fresh()
   CFG, LOG = { [K] = 12 }, {}
   expect(s2('stonehearth_expanded_x', 1, words) == 1 and #LOG == 1, 'ACE client: 12 is not a menu-music value: the default, one line')
   expect(src:find("switch('stonehearth_expanded_event_menu_music', 1, MENU_EVENT_WORDS)", 1, true), rel .. ': menu music reads switch() with the event words')
   expect(src:find("switch('stonehearth_expanded_combat_music_hold', 1, nil, function(n) return n >= 0 end)", 1, true), rel .. ': combat hold reads switch() with seconds')
   print('2 ACE client ok')
end

-- 3) stonehearth_expanded_* mods: config() (false / true, valued) and number_config() -----------------------------------------------------
for _, m in ipairs({ { 'stonehearth_expanded_aifix', 'mods/stonehearth_expanded_aifix/stonehearth_expanded_aifix_server.lua', 'stonehearth_expanded_aifix' },
                     { 'stonehearth_expanded_bugfix', 'mods/stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_server.lua', 'stonehearth_expanded_bugfix' },
                     { 'stonehearth_expanded_bugfix', 'mods/stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_client.lua', 'stonehearth_expanded_bugfix_client' },
                     { 'stonehearth_expanded_buildfix', 'mods/stonehearth_expanded_buildfix/stonehearth_expanded_buildfix_server.lua', 'stonehearth_expanded_buildfix' },
                     { 'stonehearth_expanded_markers', 'mods/stonehearth_expanded_markers/stonehearth_expanded_markers_server.lua', 'stonehearth_expanded_markers' },
                     { 'stonehearth_expanded_tracefix', 'mods/stonehearth_expanded_tracefix/stonehearth_expanded_tracefix_server.lua', 'stonehearth_expanded_tracefix' } }) do
   local mod, rel, tbl = m[1], m[2], m[3]
   local src = read(rel)
   local block, outside = cut(src, 'local SWITCH_OFF = ', tbl .. '._config_rule = { config = config, number_config = number_config }', rel)
   expect(outside == 0, rel .. ': every setting goes through config (' .. outside .. ' other get_global_config)')
   -- a game_config in the reader block reads the game's own settings: raw (stock's meaning), mods.stonehearth.* only
   if block:find('local function game_config', 1, true) then
      local gc = load_block(block, 'return game_config', tbl)()
      CFG['mods.stonehearth.k'] = '0'
      expect(gc('mods.stonehearth.k') == '0', rel .. ': game_config gives the raw value ("0" stays "0", as in stock)')
      CFG['mods.stonehearth.k'] = false
      expect(gc('mods.stonehearth.k') == false, rel .. ': game_config gives false as false')
      CFG['mods.stonehearth.k'] = nil
      expect(gc('mods.stonehearth.k') == nil, rel .. ': game_config gives nil when unset')
      expect(not pcall(gc, 'mods.' .. mod .. '.x'), rel .. ': game_config refuses our own settings (they go through config)')
   end
   local function fresh() return load_block(block, 'return config, number_config', tbl)() end
   local config, number_config = fresh()
   local K = 'mods.' .. mod .. '.x'
   check_onoff(tbl, K, function(d) return config('x', d) end, false, true, { false, true })
   check_junk(tbl, K, nil, true, function() local c = fresh(); return function(d) return c('x', d) end end)
   -- valued (as chase_repath / combat_music_threat / builder_cap read it)
   CFG, LOG = { [K] = '12' }, {}
   expect(config('x', true, function(v) return type(v) == 'number' and v >= 2 end) == 12 and #LOG == 0, tbl .. ': "12" = 12 (valued)')
   CFG, LOG = { [K] = 'Log' }, {}
   expect(config('x', true, function(v) return v == 'log' end) == 'log' and #LOG == 0, tbl .. ': "Log" = "log" (word)')
   CFG, LOG = { [K] = 1 }, {}
   expect(config('x', true, function(v) return type(v) == 'number' and v >= 2 end) == true, tbl .. ': 1 = on even for a valued setting')
   local c2 = fresh()
   CFG, LOG = { [K] = 1.5 }, {}
   expect(c2('x', true, function(v) return type(v) == 'number' and v >= 2 end) == true and #LOG == 1, tbl .. ': 1.5 < 2: the default, one line')
   -- number_config: numbers and numeric strings, false = 0, junk = the default with one line
   local _, n2 = fresh()
   CFG, LOG = {}, {}
   expect(number_config('x', 80) == 80, tbl .. ': number unset = the default')
   CFG = { [K] = ' 95 ' }
   expect(number_config('x', 80) == 95, tbl .. ': number " 95 " = 95')
   CFG = { [K] = false }
   expect(number_config('x', 80) == 0, tbl .. ': number false = 0')
   expect(#LOG == 0, tbl .. ': numbers: no log line')
   CFG = { [K] = 'lots' }
   expect(n2('x', 80) == 80 and #LOG == 1 and LOG[1]:find('is not a number', 1, true), tbl .. ': number junk = the default, one line')
end
print('3 stonehearth_expanded_* ok')

-- 4) the baked stock files: stonehearth_expanded_switch (building client + vision) and fast_mode (material) ---------------------------------
for _, rel in ipairs({ 'patches/smod/stonehearth/services/client/building/building_client_service.lua',
                       'patches/smod/stonehearth/services/client/building_vision/building_vision_service.lua' }) do
   local src = read(rel)
   local a = assert(plain_find(src, 'local _stonehearth_expanded_warned = {}'), rel)
   local f = assert(plain_find(src, 'local function stonehearth_expanded_switch(key, default)', a), rel)
   local e = assert(plain_find(src, '\nend\n', f), rel)
   local block = src:sub(a, e + 4)
   local rest = src:sub(1, a - 1) .. src:sub(e + 5)
   local outside = 0
   for line in rest:gmatch('[^\n]*') do
      if line:find('get_global_config', 1, true) and line:find('stonehearth_expanded_', 1, true) and not line:match('^%s*%-%-') then outside = outside + 1 end
   end
   expect(outside == 0, rel .. ': every stonehearth_expanded_ setting goes through stonehearth_expanded_switch (' .. outside .. ' other)')
   local function fresh() return load_block(block, 'return stonehearth_expanded_switch', rel:match('[^/]+$'))() end
   local sw = fresh()
   check_onoff(rel:match('[^/]+$'), 'mods.stonehearth.stonehearth_expanded_x', function(d) return sw('mods.stonehearth.stonehearth_expanded_x', d) end, false, true, { false, true })
   check_junk(rel:match('[^/]+$'), 'mods.stonehearth.stonehearth_expanded_x', nil, true, function() local s = fresh(); return function(d) return s('mods.stonehearth.stonehearth_expanded_x', d) end end)
end
do
   local rel = 'patches/smod/stonehearth/components/material/material.lua'
   local src = read(rel)
   local a = assert(plain_find(src, 'local _fast_mode\n'), rel)
   local e = assert(plain_find(src, '\nend\n', assert(plain_find(src, 'local function fast_mode()', a))), rel)
   local block = src:sub(a, e + 4)
   local K = 'mods.stonehearth.stonehearth_expanded_fast_material'
   local function mode_of(v)
      CFG, LOG = { [K] = v }, {}
      return load_block(block, 'return fast_mode()', 'material')()
   end
   local logs = function() local n = 0 for _, l in ipairs(LOG) do if l:find('is not a switch value', 1, true) then n = n + 1 end end return n end
   expect(mode_of(nil) == 1 and logs() == 0, 'material: unset = 1')
   for _, v in ipairs(OFF_VALUES) do expect(mode_of(v) == 0 and logs() == 0, 'material: ' .. tostring(v) .. ' = 0') end
   for _, v in ipairs(ON_VALUES) do expect(mode_of(v) == 1 and logs() == 0, 'material: ' .. tostring(v) .. ' = 1') end
   expect(mode_of(2) == 2 and mode_of(' 2') == 2 and logs() == 0, 'material: 2 / " 2" = verify')
   for _, v in ipairs({ 'yes', 3, '', 0.5 }) do expect(mode_of(v) == 1 and logs() == 1, 'material: junk ' .. tostring(v) .. ' = 1, one line') end
end
print('4 baked ok')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
