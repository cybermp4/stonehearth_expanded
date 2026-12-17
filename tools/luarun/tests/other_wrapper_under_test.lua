-- Offline test: the first-game-loop slot checks see the other mod's fix under a third mod's wrapper (issue #11; one user's
-- game, 2026-12-16: Prioritize wrapped FabricateChunk:_start_item_finder and CollectBuildingMaterial:start_thinking over the
-- other mod's fixes, and the check logged "neither mod fixes this bug"). Plain Lua 5.1: the three under() functions are cut
-- out of the mod files and run on stand-ins defined in chunks named like the files (our own one-line functions, not any
-- mod's code).
-- Usage: luarun.exe <lua dll> other_wrapper_under_test.lua <bugfix_server.lua> <aifix_server.lua> <stonehearth_expanded_ace_server.lua>
--        (or: lua5.1 / luajit other_wrapper_under_test.lua <the same three files>)
local BF_PATH, AI_PATH, ACE_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local failed = 0
local function expect(c, what) if c then print('ok   ' .. what) else failed = failed + 1; print('FAIL ' .. what) end end

local function cut(src, header)            -- the function from its header line to the first line that is exactly 'end'
   local s = src:find(header, 1, true)
   assert(s, 'not found: ' .. header)
   local e = src:find('\nend\n', s, true)
   return src:sub(s, e + 4)
end
local function holds_in(file)               -- as twin_holds / PAIRS.holds: fn defined in aoc/patches/<file>
   return function(fn, f)
      local info = type(fn) == 'function' and debug.getinfo(fn, 'S')
      return info ~= nil and info ~= false and (info.source:gsub('\\', '/')):find('aoc/patches/' .. f, 1, true) ~= nil
   end
end
local function chunk(name, code) return assert(loadstring(code, '@' .. name))() end

local function load_under(path, header, holder_name)
   local env = setmetatable({}, { __index = _G })
   env[holder_name] = holder_name == 'twin_holds' and holds_in() or nil
   env.twin_watch, env.PAIRS = {}, { holds = holds_in() }
   local fn = assert(loadstring(cut(read(path), header), '=' .. path))
   setfenv(fn, env)
   fn()
   return (env.twin_watch.under or env.PAIRS.under)
end

local unders = {
   ace = load_under(ACE_PATH, 'function twin_watch.under(fn, twin_file)', 'twin_holds'),
   bugfix = load_under(BF_PATH, 'function PAIRS.under(fn, file)', 'PAIRS'),
   aifix = load_under(AI_PATH, 'function PAIRS.under(fn, file)', 'PAIRS'),
}
for name, under in pairs(unders) do
   -- the other mod's fix, a third mod's wrapper over it (calls the function it replaced), and one more wrapper over that
   local twin = chunk('aoc/patches/v451_fix.lua', 'return function(self) return "twin" end')
   local make_wrap = assert(loadstring('local orig = ...; return function(self, ...) return orig(self, ...) end', '@prioritera/patches/server_patches.lua'))
   local w1 = make_wrap(twin)
   local w2 = make_wrap(w1)
   local stock = chunk('stonehearth/ai/actions/fabrication/fabricate_chunk_action.lua', 'return function(self) return "stock" end')
   local w_stock = make_wrap(stock)
   expect(under(w1, 'v451_fix.lua') == twin, name .. ': a third mod\'s wrapper over the twin: the twin is found under it')
   expect(under(w2, 'v451_fix.lua') == twin, name .. ': two wrappers over the twin: found')
   expect(under(w_stock, 'v451_fix.lua') == nil, name .. ': a wrapper over the game\'s own function: nothing found (the WARNING stays)')
   expect(under(stock, 'v451_fix.lua') == nil, name .. ': the game\'s function: nothing found')
   expect(under(w1, 'v203_material.lua') == nil, name .. ': another file of the other mod is not taken for the twin')
   expect(under(nil, 'v451_fix.lua') == nil and under(print, 'v451_fix.lua') == nil, name .. ': nil / a C function: nil, no error')
   -- deeper than 4 levels: not followed
   local deep = twin
   for _ = 1, 5 do deep = make_wrap(deep) end
   expect(under(deep, 'v451_fix.lua') == nil, name .. ': five wrappers deep: not followed (at most 4 levels)')
   -- a cycle of upvalues ends
   local a = chunk('x/a.lua', 'local t = {}; return function() return t.b end')
   expect(under(a, 'v451_fix.lua') == nil, name .. ': no function upvalues: nil')
   local loop = assert(loadstring('local self_ref; self_ref = function() return self_ref end; return self_ref', '@x/loop.lua'))()
   expect(under(loop, 'v451_fix.lua') == nil, name .. ': a function that refers to itself: ends, nil')
end
print(failed == 0 and 'PASSED' or (failed .. ' FAILED'))
os.exit(failed == 0 and 0 or 1)
