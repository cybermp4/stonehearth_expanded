-- baked_p2_lib.lua - shared parts of the offline tests of the RC 3 round 3 bakes of package P2 (server per-tick costs):
-- reading files, the file-shape check (template A), the game's Lua sandbox, baked.lua in a game-like world, a game-like
-- environment for a stock file, csg stand-ins and an LCG. Loaded by the tests with dofile (as music_test_lib.lua).
local L = {}
L.checks, L.fails = 0, 0

function L.expect(c, m)
   L.checks = L.checks + 1
   if not c then L.fails = L.fails + 1; print('FAIL: ' .. m) end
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

function L.mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end

-- the game's sandbox (check_sandbox.lua): no upvalue / hook / registry / setlocal access
function L.sandbox()
   debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
end

function L.lcg(seed)
   local s = seed
   return function(n) s = (s * 1103515245 + 12345) % 2147483648; return 1 + (s % n) end
end

-- A: the same line count, only `want` (e.g. '4,68,71,115') differ, every function head / end at stock's line, and the
-- given spans ({ first, last }) start with a function head and end with 'end' at the same lines in both
function L.shape(tag, stock_src, patched_src, want, spans)
   local S, P = L.lines(stock_src), L.lines(patched_src)
   L.expect(#S == #P, tag .. ' A: same line count (' .. #S .. ' / ' .. #P .. ')')
   local differ = {}
   for i = 1, math.max(#S, #P) do if S[i] ~= P[i] then differ[#differ + 1] = i end end
   L.expect(table.concat(differ, ',') == want, tag .. ' A: only lines ' .. want .. ' differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(S) do
      if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and P[i] ~= l then
         local head = l:match('^(function [%w_.:]+)%(')
         if not (head and P[i] and P[i]:sub(1, #head + 1) == head .. '(') then moved = moved + 1 end   -- a head may get a parameter
      end
   end
   L.expect(moved == 0, tag .. ' A: every function head and end at stock\'s line (' .. moved .. ' moved)')
   for _, sp in ipairs(spans or {}) do
      L.expect(S[sp[1]]:match('^function ') and P[sp[1]]:match('^function ') and S[sp[2]] == 'end' and P[sp[2]] == 'end',
               tag .. ' A: a function at ' .. sp[1] .. '-' .. sp[2] .. ' in both')
   end
   return S, P
end

-- the declared globals of the game's Lua state (as baked_test.lua's model)
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }

-- an environment like the game's for one file: strict reads of undeclared globals; a global may be assigned only by a
-- file's main chunk (strict.lua's rule); debug keeps getinfo / traceback / getlocal; loadstring drops the chunk name
function L.env(radiant_tbl, globals, req)
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }
   env.loadstring = function(s) return loadstring(s) end
   env.radiant = radiant_tbl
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

-- a world: the radiant parts baked.lua uses (plus `extra` for the file under test), the real baked.lua, and drivers for
-- the first game loop and radiant:required_loaded. W.cfg holds user settings (full keys).
function L.world(baked_src, extra)
   local W = { log = {}, cfg = {}, loop = {}, rl = {}, reads = {} }
   W.radiant = {
      log = { write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },
      util = { get_global_config = function(k, d)
                  W.reads[k] = (W.reads[k] or 0) + 1
                  local v = W.cfg[k]; if v == nil then return d end return v
               end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
      events = { listen = function(sender, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.rl[#W.rl + 1] = function() if b then b(a) else a() end end end
                    return { destroy = function() end }
                 end },
   }
   for k, v in pairs(extra or {}) do
      if type(v) == 'table' and type(W.radiant[k]) == 'table' then for k2, v2 in pairs(v) do W.radiant[k][k2] = v2 end
      else W.radiant[k] = v end
   end
   W.B = setfenv(assert(loadstring(baked_src, '@stonehearth/stonehearth_expanded/baked.lua')),
                 L.env(W.radiant, nil, function(p) error('require ' .. tostring(p)) end))()
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.required_loaded() for _, f in ipairs(W.rl) do f() end end
   function W.has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   return W
end

-- loads a whole stock or patched file as the game does (a chunk named like the game file); returns its result
function L.load(W, src, chunk, globals, requires)
   local req = function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if W.no_helper == 'nil' then return nil end              -- the game's require gives nil for a missing module (radiant/lib/env.lua:45-74)
         if W.no_helper then error('module not found: ' .. p) end
         return W.B
      end
      local r = requires and requires[p]
      if r == nil then error('require ' .. tostring(p)) end
      return r
   end
   return setfenv(assert(loadstring(src, '@' .. chunk)), L.env(W.radiant, globals, req))()
end

-- a function defined in a chunk under the other mod's patches folder, as baked.lua's twin check reads it (template E)
function L.twin_fn(file, body)
   return assert(loadstring('return function(self, ...) ' .. (body or 'return nil') .. ' end', '@mods/aoc/patches/' .. file))()
end

-- class() / radiant.class() as far as the tested files need: a table; instances via L.new
function L.class() local c = {}; c.__index = c; return c end
function L.new(cls, fields) return setmetatable(fields or {}, { __index = cls }) end

-- csg stand-ins. Rect2 is half-open [min, max). Rect2(p) with one point gives (p, p + 1) when point_rect == 'unit',
-- (p, p) when 'empty' (the tests run both: the fixes must not depend on it). Region2 keeps disjoint rects in insertion
-- order (add_cube splits a new rect around the ones it overlaps), so the layout depends on the order of operations like
-- the engine's; L.cells gives the set, L.layout the exact list.
function L.csg(point_rect)
   local C = { ops = 0 }
   local P2 = {}; P2.__index = P2
   local function Point2(x, y) return setmetatable({ x = x or 0, y = y or 0 }, P2) end
   P2.__eq = function(a, b) return a.x == b.x and a.y == b.y end
   P2.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ')' end
   P2.__add = function(a, b) return Point2(a.x + b.x, a.y + b.y) end
   P2.__sub = function(a, b) return Point2(a.x - b.x, a.y - b.y) end
   local P3 = {}; P3.__index = P3
   local function Point3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3) end
   P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
   P3.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
   function P3:project_onto_xz_plane() return Point2(self.x, self.z) end
   function P3:project_onto_quantized_xz_plane(step)
      local function q(v) return math.floor((v + step / 2) / step) * step end
      return Point2(q(self.x), q(self.z))
   end
   local R = {}; R.__index = R
   local function rect(x0, y0, x1, y1) return setmetatable({ min = Point2(x0, y0), max = Point2(x1, y1) }, R) end
   local function Rect2(a, b)
      if b == nil then
         if point_rect == 'unit' then return rect(a.x, a.y, a.x + 1, a.y + 1) end
         return rect(a.x, a.y, a.x, a.y)
      end
      return rect(a.x, a.y, b.x, b.y)
   end
   function R:inflated(p) return rect(self.min.x - p.x, self.min.y - p.y, self.max.x + p.x, self.max.y + p.y) end
   function R:translated(p) return rect(self.min.x + p.x, self.min.y + p.y, self.max.x + p.x, self.max.y + p.y) end
   function R:get_area()
      local dx, dy = self.max.x - self.min.x, self.max.y - self.min.y
      if dx <= 0 or dy <= 0 then return 0 end
      return dx * dy
   end
   local function empty(r) return r.max.x <= r.min.x or r.max.y <= r.min.y end
   local function isect(a, b)
      local r = rect(math.max(a.min.x, b.min.x), math.max(a.min.y, b.min.y), math.min(a.max.x, b.max.x), math.min(a.max.y, b.max.y))
      if empty(r) then return nil end
      return r
   end
   local function minus(a, b, out)                -- a - b as up to four rects, appended to out
      local i = isect(a, b)
      if not i then out[#out + 1] = a; return end
      if a.min.y < i.min.y then out[#out + 1] = rect(a.min.x, a.min.y, a.max.x, i.min.y) end
      if i.max.y < a.max.y then out[#out + 1] = rect(a.min.x, i.max.y, a.max.x, a.max.y) end
      if a.min.x < i.min.x then out[#out + 1] = rect(a.min.x, i.min.y, i.min.x, i.max.y) end
      if i.max.x < a.max.x then out[#out + 1] = rect(i.max.x, i.min.y, a.max.x, i.max.y) end
   end
   local G = {}; G.__index = G
   local function Region2(r)
      local g = setmetatable({ rects = {}, churn = 0 }, G)
      if r then g:add_cube(r) end
      return g
   end
   function G:add_cube(r)
      C.ops = C.ops + 1
      if empty(r) then return end
      local pieces = { r }
      for _, e in ipairs(self.rects) do
         local nxt = {}
         for _, p in ipairs(pieces) do minus(p, e, nxt) end
         pieces = nxt
      end
      for _, p in ipairs(pieces) do self.rects[#self.rects + 1] = p; self.churn = self.churn + 1 end
   end
   function G:add_region(o) for _, r in ipairs(o.rects) do self:add_cube(r) end end
   function G:add_unique_region(o) C.ops = C.ops + 1; for _, r in ipairs(o.rects) do self.rects[#self.rects + 1] = r; self.churn = self.churn + 1 end end
   function G:intersect_region(o)
      C.ops = C.ops + 1
      local g = Region2()
      for _, a in ipairs(self.rects) do for _, b in ipairs(o.rects) do local i = isect(a, b); if i then g.rects[#g.rects + 1] = i end end end
      return g
   end
   G.__sub = function(self, o)
      C.ops = C.ops + 1
      local g = Region2()
      for _, a in ipairs(self.rects) do
         local pieces = { a }
         for _, b in ipairs(o.rects) do local nxt = {}; for _, p in ipairs(pieces) do minus(p, b, nxt) end; pieces = nxt end
         for _, p in ipairs(pieces) do g.rects[#g.rects + 1] = p end
      end
      return g
   end
   function G:each_cube() local i = 0; return function() i = i + 1; return self.rects[i] end end
   function G:get_num_rects() return #self.rects end
   function G:get_area() local a = 0; for _, r in ipairs(self.rects) do a = a + r:get_area() end return a end
   function G:empty() return #self.rects == 0 end
   function G:clear() self.rects = {} end
   function G:get_bounds()
      local b
      for _, r in ipairs(self.rects) do
         if not b then b = rect(r.min.x, r.min.y, r.max.x, r.max.y)
         else b = rect(math.min(b.min.x, r.min.x), math.min(b.min.y, r.min.y), math.max(b.max.x, r.max.x), math.max(b.max.y, r.max.y)) end
      end
      return b or rect(0, 0, 0, 0)
   end
   function G:translated(p) local g = Region2(); for _, r in ipairs(self.rects) do g.rects[#g.rects + 1] = r:translated(p) end return g end
   function G:translate(p) for i, r in ipairs(self.rects) do self.rects[i] = r:translated(p) end end
   function G:copy_region(o) self.rects = {}; for _, r in ipairs(o.rects) do self.rects[#self.rects + 1] = r end end
   -- merge passes like an optimizer: deterministic, only when enough churn (as the engine's optimize, :n*0.2 < churn)
   function G:optimize_by_oct_tree(tag, n)
      C.optimize_calls = (C.optimize_calls or 0) + 1
      if #self.rects < 2 or not (math.floor(#self.rects * 0.2) < self.churn) then return false end
      local changed = true
      while changed do
         changed = false
         for i = 1, #self.rects do
            for j = i + 1, #self.rects do
               local a, b = self.rects[i], self.rects[j]
               if a.min.y == b.min.y and a.max.y == b.max.y and (a.max.x == b.min.x or b.max.x == a.min.x) then
                  self.rects[i] = rect(math.min(a.min.x, b.min.x), a.min.y, math.max(a.max.x, b.max.x), a.max.y)
                  table.remove(self.rects, j); changed = true; break
               end
            end
            if changed then break end
         end
      end
      self.churn = 0
      return true
   end
   C.Point2, C.Point3, C.Rect2, C.Region2 = Point2, Point3, Rect2, Region2
   function C.cells(g)
      local t = {}
      for _, r in ipairs(g.rects) do for x = r.min.x, r.max.x - 1 do for y = r.min.y, r.max.y - 1 do t[#t + 1] = x .. ',' .. y end end end
      table.sort(t)
      return table.concat(t, ' ')
   end
   function C.layout(g)
      local t = {}
      for _, r in ipairs(g.rects) do t[#t + 1] = r.min.x .. ',' .. r.min.y .. ',' .. r.max.x .. ',' .. r.max.y end
      return table.concat(t, ' ')
   end
   return C
end

function L.finish(mutation)
   print(string.format('%d passed, %d failed', L.checks - L.fails, L.fails))
   if L.fails > 0 then print('FAIL: ' .. L.fails .. (mutation and (' (mutation ' .. mutation .. ')') or '')) os.exit(1) end
   print('PASS' .. (mutation and (' (mutation ' .. mutation .. ')') or ''))
end

return L
