-- p4_bakes_lib.lua - shared parts of the offline tests of the RC 3 round 3 bakes of package P4 (workers, threats, social,
-- combat, animals): the arguments, reading and mutating files, the file-shape check (template A), a model of the game's
-- Lua sandbox, the real baked.lua in a game-like world, loading a stock or patched file under its game name, functions
-- from chunks named like another mod's patch files (template E) and the real stonehearth_expanded_bugfix_server.lua over
-- the baked files (template D). Loaded by the p4_*_test.lua files with dofile.
local L = {}
L.checks, L.fails = 0, 0

-- arguments: <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua> <stonehearth_expanded_bugfix_server.lua>
--            [<ACE stonehearth_ace dir>] [mutation]
function L.args(mutations)
   local a = { stock = arg[1], patched = arg[2], baked = arg[3], bugfix = arg[4] }
   local x, y = arg[5], arg[6]
   if x and mutations[x] then x, y = nil, x end
   if x == '' then x = nil end
   a.ace, a.mutation = x, y
   assert(a.stock and a.patched and a.baked and a.bugfix,
          'usage: <test>.lua <stock stonehearth dir> <patched dir> <baked.lua> <bugfix_server.lua> [<ace dir>] [mutation]')
   assert(a.mutation == nil or mutations[a.mutation], 'unknown mutation ' .. tostring(a.mutation))
   L.A = a
   return a
end

function L.expect(c, m)
   L.checks = L.checks + 1
   if not c then L.fails = L.fails + 1; print('FAIL: ' .. m) end
   return c
end

function L.read(p)
   local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p))
   local s = f:read('*a'); f:close()
   return (s:gsub('\r', ''))
end

function L.lines(s)
   local t = {}
   for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end
   if t[#t] == '' then t[#t] = nil end
   return t
end

-- a source edit of a mutation: must apply exactly once
function L.mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end

-- the stock and the patched source of a game file (rel: path under stonehearth\); L.SRC[rel] may hold a mutated one
L.SRC = {}
function L.stock(rel) return L.read(L.A.stock .. '/' .. rel) end
function L.patched(rel)
   if L.SRC[rel] == nil then L.SRC[rel] = L.read(L.A.patched .. '/stonehearth/' .. rel) end
   return L.SRC[rel]
end

-- the game's sandbox (check_sandbox.lua): no upvalue / hook / registry / setlocal access
function L.sandbox()
   debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
end

function L.lcg(seed)
   local s = seed
   return function(n) s = (s * 1103515245 + 12345) % 2147483648; return 1 + (math.floor(s / 65536) % n) end
end

-- A: the same line count, only the lines `want` (e.g. '2,29,36') differ, every function head / end at stock's line
-- (a head may gain a parameter), and each span { first, last } starts with a function head and ends with 'end' in both
function L.shape(rel, want, spans)
   local S, P = L.lines(L.stock(rel)), L.lines(L.read(L.A.patched .. '/stonehearth/' .. rel))
   local tag = rel:match('([^/]+)%.lua$')
   L.expect(#S == #P, tag .. ' A: same line count (' .. #S .. ' / ' .. #P .. ')')
   local differ = {}
   for i = 1, math.max(#S, #P) do if S[i] ~= P[i] then differ[#differ + 1] = i end end
   L.expect(table.concat(differ, ',') == want, tag .. ' A: only lines ' .. want .. ' differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(S) do
      if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and P[i] ~= l then
         local head = l:match('^(function [%w_.:]+)%(')
         if not (head and P[i] and P[i]:sub(1, #head + 1) == head .. '(') then moved = moved + 1 end
      end
   end
   L.expect(moved == 0, tag .. ' A: every function head and end at stock\'s line (' .. moved .. ' moved)')
   for _, sp in ipairs(spans or {}) do
      L.expect(S[sp[1]] and S[sp[1]]:match('function ') and P[sp[1]] and P[sp[1]]:match('function ') and S[sp[2]] == 'end'
               and P[sp[2]] == 'end', tag .. ' A: a function at ' .. sp[1] .. '-' .. sp[2] .. ' in both')
   end
   -- every changed line names our tag, the require line keeps its type check, the file stays ASCII
   for _, i in ipairs(differ) do
      if P[i] and not P[i]:find('stonehearth_expanded', 1, true) then
         L.expect(false, tag .. ' A: changed line ' .. i .. ' carries our name')
      end
      if P[i] and P[i]:find('[^\t\32-\126]') then L.expect(false, tag .. ' A: line ' .. i .. ' is ASCII') end
      if P[i] and P[i]:find('aoc', 1, true) and not P[i]:find('own(', 1, true) then
         L.expect(false, tag .. ' A: line ' .. i .. ' names the other mod only in an own() twin list')
      end
   end
   local req = 0
   for _, l in ipairs(P) do
      if l:find("pcall(require, 'stonehearth.stonehearth_expanded.baked'); stonehearth_expanded_baked_ok = "
                .. "stonehearth_expanded_baked_ok and type(stonehearth_expanded_baked) == 'table'", 1, true) then req = req + 1 end
   end
   L.expect(req == 1, tag .. ' A: one require line, with the table check (' .. req .. ')')
   return S, P
end

-- the declared globals of the game's Lua state
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }

-- an environment like the game's for one file: strict reads of undeclared globals; a global may be assigned only by a
-- file's main chunk; debug keeps getinfo / traceback / getlocal; loadstring drops the chunk name
function L.env(globals, req)
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }
   env.loadstring = function(s) return loadstring(s) end
   env.require = req
   for k, v in pairs(globals or {}) do env[k] = v end
   env._G = env
   return setmetatable(env, {
      __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
      __newindex = function(t, k, v)
         local info = debug.getinfo(2, 'S')
         if info and info.what ~= 'main' then error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end
         rawset(t, k, v)
      end })
end

local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'write' }) do nolog[k] = function() return nolog end end
nolog.set_entity = function() return nolog end
nolog.set_prefix = function() return nolog end
nolog.is_enabled = function() return false end
L.nolog = nolog

-- a plain class(): a table whose instances index it; calling it makes an instance (and runs __init)
function L.class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if rawget(cls, '__init') then cls.__init(o, ...) end
      return o
   end })
end
function L.new(cls, fields) return setmetatable(fields or {}, cls) end

-- a world: the radiant parts baked.lua and the bugfix file use, the real baked.lua, the stonehearth table (W.st), user
-- settings (W.cfg, full keys), drivers for radiant:required_loaded and the first game loop. W.globals go to every file.
function L.world(opts)
   opts = opts or {}
   local W = { log = {}, cfg = opts.cfg or {}, loop = {}, rl = {}, reads = {}, modules = {}, scripts = {} }
   W.st = { constants = {} }
   W.radiant = {
      class = L.class,
      log = { write_ = function(_, _, fmt, ...) local ok, s = pcall(string.format, fmt, ...); W.log[#W.log + 1] = ok and s or fmt end,
              create_logger = function() return nolog end },
      util = { get_global_config = function(k, d)
                  W.reads[k] = (W.reads[k] or 0) + 1
                  local v = W.cfg[k]; if v == nil then return d end return v
               end,
               get_config = function(_, d) return d end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb; return { destroy = function() end } end,
      get_realtime = function() return 0 end,
      set_realtime_interval = function() return { destroy = function() end } end,
      shallow_copy = function(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end,
      events = { listen = function(sender, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.rl[#W.rl + 1] = function() if b then b(a) else a() end end end
                    if W.listen then return W.listen(sender, ev, a, b) end
                    return { destroy = function() end }
                 end,
                 trigger_async = function() end, trigger = function() end },
      entities = {},
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.scripts[p] end },
   }
   W.globals = { radiant = W.radiant, stonehearth = W.st, class = opts.class or L.class, _radiant = {} }
   if not opts.no_baked then
      W.B = setfenv(assert(loadstring(L.read(L.A.baked), '@stonehearth/stonehearth_expanded/baked.lua')),
                    L.env(W.globals, function(p) error('require ' .. tostring(p)) end))()
   end
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.required_loaded() for _, f in ipairs(W.rl) do f() end end
   function W.has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   function W.dump() return table.concat(W.log, ' / ') end
   return W
end

-- loads a whole stock ('stock') or patched ('patched') game file as the game does: a chunk named like the game file, in
-- the sandbox model, its require answering the helper (W.helper = 'raise' | 'nil' makes it fail the game's two ways) and
-- `requires`; returns the file's result
function L.load(W, which, rel, requires, globals)
   local src = which == 'stock' and L.stock(rel) or L.patched(rel)
   local req = function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if W.helper == 'raise' or W.B == nil then error('module not found: ' .. p) end
         if W.helper == 'nil' then return nil end              -- the game's require (radiant/lib/env.lua) answers nil
         return W.B
      end
      local r = requires and requires[p]
      if r == nil then error('require ' .. tostring(p)) end
      return r
   end
   local g = {}
   for k, v in pairs(W.globals) do g[k] = v end
   for k, v in pairs(globals or {}) do g[k] = v end
   return setfenv(assert(loadstring(src, '@stonehearth/' .. rel)), L.env(g, req))()
end

-- a function from a chunk named like another mod's patch file (the slot check's twin files), or any other file
L.TWIN_DIR = 'mods/' .. 'aoc' .. '/patches/'
function L.twin_fn(file, inner, counter)
   return assert(loadstring('local inner, c = ...; return function(...) c.n = c.n + 1; if inner then return inner(...) end end',
                            '@' .. L.TWIN_DIR .. file))(inner, counter or { n = 0 })
end
function L.other_fn(path, inner, counter)
   return assert(loadstring('local inner, c = ...; return function(...) c.n = c.n + 1; if inner then return inner(...) end end',
                            '@' .. path))(inner, counter or { n = 0 })
end

-- the real stonehearth_expanded_bugfix_server.lua in the world (its globals are the plain _G's): W.modules /
-- W.scripts answer its radiant.mods.require / load_script; `other` = true marks the other mod installed
function L.bugfix(W, other)
   _G.radiant, _G.stonehearth, _G.class, _G._radiant = W.radiant, W.st, W.globals.class, W.globals._radiant
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = other and {} or nil
   _G.stonehearth_ace = W.ace_global
   local src = L.bugfix_src or L.read(L.A.bugfix)
   assert(loadstring(src, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
end

function L.finish()
   local m = L.A and L.A.mutation
   print(string.format('%d passed, %d failed', L.checks - L.fails, L.fails))
   if L.fails > 0 then print('FAIL: ' .. L.fails .. (m and (' (mutation ' .. m .. ')') or '')) os.exit(1) end
   print('PASS' .. (m and (' (mutation ' .. m .. ')') or ''))
end

return L
