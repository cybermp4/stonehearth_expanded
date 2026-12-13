-- Offline test for the "Stonehearth Expanded <version> initialized" log line (user 2026-12-08, roadmap 1.1; the version
-- number in it: user 2026-12-11 "yes include the version number too"). Runs the Expanded tail of our REAL patched
-- stonehearth/stonehearth_server.lua and stonehearth_client.lua (from where they load our fix files to their
-- "return stonehearth") with stand-ins for require, radiant.log.write and radiant.resources.load_json; the version data
-- is our real patches\smod_new\stonehearth\stonehearth_expanded\version.json.
--  A. server, every fix file loads: one line "Stonehearth Expanded 1.1.0-... ("<name>") initialized (server: 5 of 5 fix
--     files loaded)", after the files, version.json read without an error report for a missing file
--  B. server, a fix file fails: its "not loaded" line, then "4 of 5"
--  C. version.json missing / load_json raising: "(version unknown)", still one line
--  D. no display name: no ("...") part; a name with % in it is written as it is
--  E. client: "(client: 2 of 2 fix files loaded)"; the client tracefix failing: "1 of 2"
-- Usage: luarun.exe <lua dll> expanded_init_line_test.lua <patched stonehearth_server.lua> <patched stonehearth_client.lua> <version.json>
local SERVER_PATH, CLIENT_PATH, VERSION_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function tail(src, first_line)
   local at = src:find(first_line, 1, true)
   assert(at, 'not found: ' .. first_line)
   return src:sub(at)
end
local SERVER_TAIL = tail(read(SERVER_PATH), 'local stonehearth_expanded_files = {')
local CLIENT_TAIL = tail(read(CLIENT_PATH), 'local stonehearth_expanded_ok, stonehearth_expanded_err = pcall(require')
local VSRC = read(VERSION_PATH)
local VERSION = { version = VSRC:match('"version"%s*:%s*"([^"]*)"'), display_name = VSRC:match('"display_name"%s*:%s*"([^"]*)"') }
assert(VERSION.version and VERSION.version:match('^%d+%.%d+%.%d+'), 'version.json has a version: ' .. tostring(VERSION.version))
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local W
local fails = 0
local function expect(c, m)
   if not c then
      fails = fails + 1
      print('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '))
   end
end
local function run(chunk_src, name, opts)
   W = { log = {}, required = {}, json_args = nil }
   opts = opts or {}
   _G.stonehearth = { marker = true }
   _G.radiant = {
      log = { write = function(category, level, format, ...)               -- as radiant/modules/log.lua Log.write_
                 local args = { ... }
                 for i, a in ipairs(args) do if type(a) ~= 'number' then args[i] = tostring(a) end end
                 W.log[#W.log + 1] = category .. ' ' .. level .. ' ' .. string.format(format, unpack(args))
              end },
      resources = { load_json = function(uri, cache, report)
                       W.json_args = { uri = uri, cache = cache, report = report }
                       if opts.json_raises then error('json: cannot read ' .. uri) end
                       if opts.json == false then return nil end
                       return opts.json or VERSION
                    end },
   }
   local real_require = require
   _G.require = function(p)
      W.required[#W.required + 1] = p
      if opts.fail and opts.fail[p] then error('cannot load ' .. p) end
      return true
   end
   local ok, ret = pcall(assert(loadstring(chunk_src, name)))
   _G.require = real_require
   expect(ok, name .. ' ran: ' .. tostring(ret))
   expect(ret == _G.stonehearth, name .. ' still returns stonehearth')
end
local function lines(pattern)
   local found = {}
   for i, l in ipairs(W.log) do if l:find(pattern, 1, true) then found[#found + 1] = i end end
   return found
end
local NAME = (VERSION.display_name and VERSION.display_name ~= '') and (' ("' .. VERSION.display_name .. '")') or ''
local HEAD = 'stonehearth 0 Stonehearth Expanded ' .. VERSION.version .. NAME .. ' initialized '

-- A
run(SERVER_TAIL, '@stonehearth/stonehearth_server.lua')
local l = lines('initialized')
expect(#l == 1 and W.log[l[1]] == HEAD .. '(server: 5 of 5 fix files loaded)', 'A: one server line with the version: ' .. tostring(W.log[l[1] or 0]))
expect(#W.required == 5 and l[1] == #W.log, 'A: written after the 5 fix files')
expect(W.json_args and W.json_args.uri == 'stonehearth/stonehearth_expanded/version.json' and W.json_args.report == false, 'A: version.json, no error report when missing')
print('A ok: ' .. W.log[#W.log])
-- B
run(SERVER_TAIL, '@stonehearth/stonehearth_server.lua', { fail = { ['stonehearth.stonehearth_expanded.bugfix_server'] = true } })
l = lines('initialized')
expect(#lines('stonehearth.stonehearth_expanded.bugfix_server not loaded') == 1 and #l == 1 and W.log[l[1]] == HEAD .. '(server: 4 of 5 fix files loaded)', 'B: 4 of 5')
print('B ok (a fix file failing: 4 of 5)')
-- C
run(SERVER_TAIL, '@stonehearth/stonehearth_server.lua', { json = false })
expect(#lines('initialized') == 1 and W.log[#W.log] == 'stonehearth 0 Stonehearth Expanded (version unknown) initialized (server: 5 of 5 fix files loaded)', 'C: no version.json')
run(SERVER_TAIL, '@stonehearth/stonehearth_server.lua', { json_raises = true })
expect(#lines('initialized') == 1 and W.log[#W.log]:find('(version unknown) initialized', 1, true), 'C: load_json raising')
print('C ok (version unknown: still one line)')
-- D
run(SERVER_TAIL, '@stonehearth/stonehearth_server.lua', { json = { version = '9.9.9' } })
expect(W.log[#W.log] == 'stonehearth 0 Stonehearth Expanded 9.9.9 initialized (server: 5 of 5 fix files loaded)', 'D: no display name')
run(SERVER_TAIL, '@stonehearth/stonehearth_server.lua', { json = { version = '9.9.9', display_name = '100% Test' } })
expect(W.log[#W.log] == 'stonehearth 0 Stonehearth Expanded 9.9.9 ("100% Test") initialized (server: 5 of 5 fix files loaded)', 'D: a % in the name')
print('D ok (no name; a % in the name)')
-- E
run(CLIENT_TAIL, '@stonehearth/stonehearth_client.lua')
l = lines('initialized')
expect(#l == 1 and W.log[l[1]] == HEAD .. '(client: 2 of 2 fix files loaded)' and #W.required == 2, 'E: client line')
print('E ok: ' .. W.log[#W.log])
run(CLIENT_TAIL, '@stonehearth/stonehearth_client.lua', { fail = { ['stonehearth.stonehearth_expanded.tracefix_server'] = true } })
expect(#lines('initialized') == 1 and W.log[#W.log] == HEAD .. '(client: 1 of 2 fix files loaded)', 'E: client tracefix failing: 1 of 2')
print('E ok (client: 1 of 2 when one fails)')

print(string.format('expanded_init_line_test: %s (%d failures)', fails == 0 and 'PASS' or 'FAIL', fails))
os.exit(fails == 0 and 0 or 1)
