-- Offline test for stonehearth_expanded_tracefix grid_trace. Loads the stock radiant.class (commons.lua:7-43), FilteredTrace
-- (filtered_trace.lua) and radiant.entities.trace_grid_location (entities.lua:1315-1332) at their real line numbers (so
-- the fix's span guards see the stock code), then plays the same random sequence on a stock world and a patched world:
-- traces created / destroyed, callbacks set / replaced / cleared, entities stepping inside a block, into the next block,
-- teleporting, leaving and re-entering the world, push_object_state, engine fires with and without the Transform
-- argument (hook switch lua_noarg). After every operation both worlds must have made the same engine calls
-- (add_component / get_world_grid_location / trace_transform / on_changed) and the same callback calls with the same
-- arguments; the returned objects must have the same class and fields.
-- Usage: luarun.exe <lua dll> grid_trace_test.lua <commons.lua> <filtered_trace.lua> <entities.lua> <stonehearth_expanded_tracefix_server.lua> [seeds] [steps]
local COMMONS, FT, ENT, MOD = arg[1], arg[2], arg[3], arg[4]
local SEEDS, STEPS = tonumber(arg[5] or '300'), tonumber(arg[6] or '3000')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local function span(path, first, last, prefix)
   local lines = {}
   for l in (read(path):gsub('\r', '') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   local body = {}
   for i = 1, first - 1 do body[i] = '' end
   for i = first, last do body[i] = lines[i] end
   body[1] = (prefix or '') .. body[1]
   return table.concat(body, '\n')
end
-- commons.lua:7-43 defines RADIANT_CLASS_MT + radiant.class (needs a global `radiant`; mixin unused without arguments)
local COMMONS_SRC = span(COMMONS, 7, 43)
local FT_SRC = read(FT)
-- entities.lua: the file-level local FilteredTrace + the function at its real lines
local ENT_SRC = span(ENT, 1315, 1332, 'local FilteredTrace, entities = ...; ')
local MSRC = read(MOD)
-- The game's Lua sandbox (radiant/lib/check_sandbox.lua asserts these are nil in game): the mod must work without them
-- (2026-11-18: the first grid_trace looked FilteredTrace up with debug.getupvalue and stood down in game).
for _, k in ipairs({ 'debug', 'getfenv', 'gethook', 'getregistry', 'getmetatable', 'getupvalue', 'setfenv', 'sethook',
                     'setlocal', 'setmetatable', 'setupvalue' }) do
   debug[k] = nil
end

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

-- Point3 stand-in with luabind-like semantics: a new object per get, == through __eq (same metatable).
local P3MT = {}
P3MT.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end

local function world(patched)
   local W = { log = {}, n = 0 }
   local function L(s) W.n = W.n + 1; W.log[W.n] = s end
   _G.radiant = {
      log = { write_ = function(_, _, m) W.modlog = (W.modlog or '') .. m .. ' / ' end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_tracefix.grid_trace' then return true end; return d end },
      events = { listen = function(o, ev, a, b) W.required_loaded = function() b(a) end end },
      resources = { get_mod_list = function() return { 'stonehearth', 'stonehearth_ace' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      mixin = function() error('mixin not expected') end,
   }
   assert(loadstring(COMMONS_SRC, '@radiant/modules/commons.lua'))()
   local FilteredTrace = assert(loadstring(FT_SRC, '@radiant/modules/filtered_trace.lua'))()
   local entities = {}
   assert(loadstring(ENT_SRC, '@radiant/modules/entities.lua'))(FilteredTrace, entities)
   radiant.entities = entities
   W.FilteredTrace = FilteredTrace
   if patched then
      _G.stonehearth_expanded_tracefix = nil
      local stock = entities.trace_grid_location
      assert(loadstring(MSRC, '@stonehearth_expanded_tracefix_server.lua'))()
      assert(entities.trace_grid_location ~= stock, 'grid_trace not applied at load')
      W.required_loaded()
      assert(W.modlog and W.modlog:find('grid_trace: applied', 1, true), 'grid_trace not applied: ' .. tostring(W.modlog))
      assert(entities.trace_grid_location ~= stonehearth_expanded_tracefix._stock_trace_grid_location, 'not replaced')
   end
   -- entities: position (fractional) or nil (not in world); grid location = floor (any rule works: both versions ask)
   W.ents = {}
   for i = 1, 4 do
      local e = { id = i, pos = { x = 0.5, y = 0, z = 0.5 } }
      local mob = {}
      function mob.get_world_grid_location(m)
         L('ggl' .. i)
         if not e.pos then return nil end
         return P3(math.floor(e.pos.x), math.floor(e.pos.y), math.floor(e.pos.z))
      end
      function mob.trace_transform(m, reason)
         L('tt' .. i .. ':' .. tostring(reason))
         local impl = { e = e }
         e.impls = e.impls or {}
         e.impls[#e.impls + 1] = impl
         function impl.on_changed(t, fn) L('oc' .. i); t.fn = fn; return t end
         function impl.on_destroyed(t, fn) L('od' .. i); t.dfn = fn; return t end
         function impl.push_object_state(t) L('pos' .. i); if t.fn then t.fn({ transform = true }) end; return t end
         function impl.destroy(t) L('d' .. i); t.dead = true end
         return impl
      end
      function e.add_component(self, name) L('ac' .. i .. name); assert(name == 'mob'); return mob end
      W.ents[i] = e
   end
   W.traces = {}
   W.trace_fn = entities.trace_grid_location               -- each world keeps its own (the global radiant is reused)
   return W
end

local function fire_all(W, i, with_arg)
   local e = W.ents[i]
   for _, impl in ipairs(e.impls or {}) do
      if not impl.dead and impl.fn then
         if with_arg then impl.fn({ transform = true }) else impl.fn() end
      end
   end
end

local function shape(obj, FT)
   local keys = {}
   for k, v in pairs(obj) do keys[#keys + 1] = tostring(k) .. '=' .. type(v) end
   table.sort(keys)
   return tostring(getmetatable(obj) == FT) .. ':' .. table.concat(keys, ',')
end

local ops, fires, cbcalls = 0, 0, 0
for seed = 1, SEEDS do
   local W = { world(false), world(true) }
   local rnd = { make_rng(seed), make_rng(seed) }
   local with_arg = seed % 2 == 0                          -- even seeds: engine passes the Transform (lua_noarg off)
   for step = 1, STEPS do
      local out = {}
      for k = 1, 2 do
         local w, r = W[k], rnd[k]
         local mark = w.n
         local op = r(24)
         local i = r(4)
         local e = w.ents[i]
         local note = ''
         if op == 1 and #w.traces < 12 then                 -- new grid trace (with or without a callback)
            local t = w.trace_fn(e, 'test ' .. i)
            local rec = { t = t, i = i, id = #w.traces + 1 }
            w.traces[#w.traces + 1] = rec
            if r(4) > 1 then t:on_changed(function(loc, extra)
                  cbcalls = cbcalls + 1
                  w.n = w.n + 1; w.log[w.n] = 'cb' .. rec.id .. ':' .. (loc and (loc.x .. ',' .. loc.y .. ',' .. loc.z) or 'nil') .. ':' .. tostring(extra)
               end) end
            if r(3) == 1 then t:push_object_state() end
            note = shape(t, w.FilteredTrace)
         elseif op == 2 and #w.traces > 0 then              -- replace / clear a callback
            local rec = w.traces[r(#w.traces)]
            if r(3) == 1 then rec.t:on_changed(nil)
            else rec.t:on_changed(function(loc, extra)
                  cbcalls = cbcalls + 1
                  w.n = w.n + 1; w.log[w.n] = 'cb' .. rec.id .. 'b:' .. (loc and (loc.x .. ',' .. loc.y .. ',' .. loc.z) or 'nil') .. ':' .. tostring(extra)
               end) end
         elseif op == 3 and #w.traces > 0 then              -- destroy a trace
            local j = r(#w.traces)
            w.traces[j].t:destroy()
            table.remove(w.traces, j)
         elseif op == 4 then e.pos = nil                     -- left the world
         elseif op == 5 then e.pos = { x = r(40) - 20 + r(10) / 10, y = r(5), z = r(40) - 20 + r(10) / 10 }   -- teleport
         elseif op == 6 and #w.traces > 0 then w.traces[r(#w.traces)].t:push_object_state()
         else                                                 -- a walking step: 0.1-0.6 of a block
            local p = e.pos or { x = 0.5, y = 0, z = 0.5 }
            local d = r(6) / 10
            local ax = r(3)
            e.pos = { x = p.x + (ax == 1 and d or 0), y = p.y + (ax == 2 and (r(2) == 1 and 1 or 0) or 0), z = p.z + (ax == 3 and d or 0) }
         end
         if op >= 4 then fire_all(w, i, with_arg); fires = fires + 1 end
         out[k] = table.concat(w.log, '|', mark + 1, w.n) .. '#' .. note
      end
      assert(out[1] == out[2], string.format('seed %d step %d:\n stock   %s\n patched %s', seed, step, out[1], out[2]))
      ops = ops + 1
   end
end
print(string.format('%d seeds x %d steps (%d operations, %d entity moves fired, %d callback calls): identical engine calls, callbacks and objects',
   SEEDS, STEPS, ops, fires, cbcalls))

-- When the fix applies: at load (mod list readable, no AOC), at radiant:required_loaded (mod list unreadable), never
-- (AOC listed by name or namespace; switched off), or applied at load and put back (AOC appears without being listed).
local function apply_case(c)
   local log = ''
   local rl
   _G.aoc, _G.stonehearth, _G.stonehearth_expanded_tracefix = nil, nil, nil
   _G.radiant = {
      log = { write_ = function(_, _, m) log = log .. m .. ' / ' end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_tracefix.grid_trace' then return c.config end; return d end },
      events = { listen = function(o, ev, a, b) rl = function() b(a) end end },
      resources = c.mods and { get_mod_list = function() return c.mods end,
                               load_manifest = function(n) return { info = { namespace = (c.ns or {})[n] or n } } end } or nil,
   }
   assert(loadstring(COMMONS_SRC, '@radiant/modules/commons.lua'))()
   local FilteredTrace = assert(loadstring(FT_SRC, '@radiant/modules/filtered_trace.lua'))()
   local entities = {}
   assert(loadstring(ENT_SRC, '@radiant/modules/entities.lua'))(FilteredTrace, entities)
   radiant.entities = entities
   local stock = entities.trace_grid_location
   if c.services then _G.stonehearth = { swimming = {} } end
   assert(loadstring(MSRC, '@stonehearth_expanded_tracefix_server.lua'))()
   local at_load = entities.trace_grid_location ~= stock
   if c.aoc then _G.aoc = {} end
   rl()
   local final = entities.trace_grid_location ~= stock
   _G.aoc, _G.stonehearth = nil, nil
   return at_load, final, log
end
local cases = {
   { name = 'normal', mods = { 'stonehearth', 'stonehearth_ace' }, load = true, final = true, log = 'grid_trace: applied at load (before the stonehearth services)' },
   { name = 'mod list unreadable', mods = nil, load = false, final = true, log = 'grid_trace: applied [mod list not readable at load]' },
   { name = 'AOC listed by name', mods = { 'stonehearth', 'aoc' }, aoc = true, load = false, final = false, log = 'grid_trace: AOC is installed' },
   { name = 'AOC listed by namespace', mods = { 'stonehearth', 'x' }, ns = { x = 'aoc' }, aoc = true, load = false, final = false, log = 'grid_trace: AOC is installed' },
   { name = 'AOC not listed', mods = { 'stonehearth' }, aoc = true, load = true, final = false, log = 'stock function restored' },
   { name = 'services already there', mods = { 'stonehearth' }, services = true, load = true, final = true, log = 'applied at load (late:' },
   { name = 'switched off', mods = { 'stonehearth' }, config = false, load = false, final = false, log = 'grid_trace: off' },
}
for _, c in ipairs(cases) do
   if c.config == nil then c.config = true end
   local at_load, final, log = apply_case(c)
   assert(at_load == c.load and final == c.final and log:find(c.log, 1, true),
      string.format('apply case "%s": at load %s (want %s), after required_loaded %s (want %s), log: %s', c.name,
         tostring(at_load), tostring(c.load), tostring(final), tostring(c.final), log))
end
print(string.format('%d apply cases (at load / at required_loaded / AOC / switched off): as expected', #cases))
print('PASS')
