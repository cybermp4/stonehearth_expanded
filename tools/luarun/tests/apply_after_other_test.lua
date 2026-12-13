-- Offline test for stonehearth_expanded_ace's load order with the other mod (apply_after_aoc, roadmap 1.1 D.0, 2026-12-12).
-- Our apply and the other mod's install both listen to 'stonehearth_ace:server:required_loaded'; the engine's event manager calls
-- one event's listeners in no fixed order (in game: the other mod first in some boots, ours first in others). With the other mod loaded our
-- apply now runs when ACE's trigger call returns (radiant.events.trigger wrapped from file load until that one call).
-- A small event manager here fires one event's listeners in a chosen order; ACE is modelled as a function that looks up
-- radiant.events.trigger at call time (stonehearth_ace_server.lua:329-335); the other mod as a listener in a chunk named like
-- the other mod's server file (our own stand-in, no other mod code). Our apply's "<fix>: applied / NOT applied" lines mark when it ran.
--  A. The other mod loaded, the other mod first in the trigger: our apply runs after the other mod's listener (and after a third listener), once;
--     the "waits" and "applied once ... returned" lines; trigger put back after the one call
--  B. The other mod loaded, ours first: the same result
--  C. without the other mod: applies at once in our listener's place (before the later listeners), no load-order line
--  D. The other mod loaded, switch = 0: applies at once in our listener's place (before the other mod's), the "off" line
--  E. other events before ACE's pass through the wrapper with their arguments and results; the wrapper stays until
--     ACE's call; an error raised inside ACE's trigger still reaches ACE's caller, after our apply ran
-- Usage: luarun.exe <lua dll> apply_after_other_test.lua <stonehearth_expanded_ace_server.lua>
local MOD_PATH = arg[1]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = {}
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

-- the event manager: listeners per (object, event) in registration order; fire_order picks the order for ACE's event
local function new_events()
   local E = { lists = {} }
   function E.listen(obj, ev, a, b)
      local fn = b and function(...) return b(a, ...) end or a
      local key = tostring(obj) .. '|' .. ev
      E.lists[key] = E.lists[key] or {}
      local l = { fn = fn, alive = true, ev = ev }
      function l:destroy() self.alive = false end
      table.insert(E.lists[key], l)
      return l
   end
   function E.trigger(obj, ev, ...)
      local list = E.lists[tostring(obj) .. '|' .. ev] or {}
      local order = {}
      for i = 1, #list do order[i] = i end
      if ev == 'stonehearth_ace:server:required_loaded' and W.reverse then
         for i = 1, #list do order[i] = #list + 1 - i end
      end
      local results = {}
      for _, i in ipairs(order) do
         if list[i].alive then results[#results + 1] = list[i].fn(...) end
      end
      return unpack(results)
   end
   return E
end

local function fresh_world(opts)
   W.seq, W.log, W.reverse = {}, {}, opts.reverse
   _G.class = class
   _G._radiant = { csg = { Point3 = setmetatable({}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end }) } }
   _G.stonehearth = { constants = {} }
   if opts.services_up then stonehearth.inventory = {} end
   _G.aoc = opts.other_mod and {} or nil
   local events = new_events()
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m; W.seq[#W.seq + 1] = m end },
      util = { get_global_config = function(k, d)
                  if k == 'mods.stonehearth.stonehearth_expanded_apply_after_aoc' and opts.switch ~= nil then return opts.switch end
                  return d
               end,
               get_config = function(k, d) return d end },
      events = events,
      mods = { require = function() return nil end, load_script = function() error('not stubbed') end },
      on_game_loop_once = function() return { destroy = function() end } end,
      set_realtime_interval = function() return { destroy = function() end } end,
   }
   W.original_trigger = events.trigger
   return events
end

-- registration order: the other mod's server file and ours each register at their file load; the other mod's server script loads first
-- (dependency order is not what decides the call order: the event manager does; W.reverse flips it)
local OTHER_LISTENER = 'local W = ...; return function() W.seq[#W.seq + 1] = "the other mod installed" end'
local function boot(opts)
   local events = fresh_world(opts)
   if opts.other_mod then
      events.listen(radiant, 'stonehearth_ace:server:required_loaded', assert(loadstring(OTHER_LISTENER, '@aoc/other_server.lua'))(W))
   end
   _G.stonehearth_expanded_ace = nil
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   events.listen(radiant, 'stonehearth_ace:server:required_loaded', function() W.seq[#W.seq + 1] = 'third listener' end)
   if opts.before then opts.before(events) end
   -- ACE's _on_required_loaded: monkey patching, then the trigger, looked up at call time
   local ok, err = pcall(function() return radiant.events.trigger(radiant, 'stonehearth_ace:server:required_loaded') end)
   W.ace_ok, W.ace_err = ok, err
   return events
end

local function idx(pred)
   for i, l in ipairs(W.seq) do if pred(l) then return i end end
   return nil
end
local function first_apply() return idx(function(l) return not l:find('load order:', 1, true) and (l:find(': applied', 1, true) or l:find(': NOT applied', 1, true)) end) end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function has(s) return count(s) > 0 end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  seq: ' .. table.concat(W.seq, ' / '), 2) end end

-- the first fix in ORDER, to count how often the apply ran
boot({ other_mod = false })
local FIRST = W.seq[first_apply()]:match('stonehearth_expanded_ace: ([%w_]+):') or W.seq[first_apply()]:match('^([%w_]+):')
assert(FIRST, 'first fix name not found')

-- A / B
for _, rev in ipairs({ false, true }) do
   local tag = rev and 'B (ours first)' or 'A (the other mod first)'
   local events = boot({ other_mod = true, reverse = rev })
   local a, o, t = idx(function(l) return l == 'the other mod installed' end), first_apply(), idx(function(l) return l == 'third listener' end)
   expect(W.ace_ok, tag .. ': ACE\'s trigger call raised: ' .. tostring(W.ace_err))
   expect(a and o and t and o > a and o > t, tag .. ': apply after the other mod\'s install and every other listener')
   expect(count(FIRST .. ': ') == 1, tag .. ': applied once')
   expect(has('load order: another mod is loaded: this apply waits until ACE\'s stonehearth_ace:server:required_loaded call returns, so that mod installs first in every boot'), tag .. ': waits line')
   expect(has('load order: another mod is loaded: applied once ACE\'s stonehearth_ace:server:required_loaded call returned, after that mod\'s install'), tag .. ': applied line')
   expect(events.trigger == W.original_trigger, tag .. ': trigger put back')
   print(tag .. ' ok')
end

-- C
do
   boot({ other_mod = false })
   local o, t = first_apply(), idx(function(l) return l == 'third listener' end)
   expect(o and t and o < t, 'C: without the other mod: applied in our listener\'s place')
   expect(not has('load order:'), 'C: no load-order line')
   expect(count(FIRST .. ': ') == 1, 'C: applied once')
   expect(radiant.events.trigger == W.original_trigger, 'C: trigger put back')
   print('C ok (no other mod: at once)')
end

-- D
do
   boot({ other_mod = true, switch = 0, reverse = true })                -- reversed: third listener, ours, the other mod's
   local a, o, t = idx(function(l) return l == 'the other mod installed' end), first_apply(), idx(function(l) return l == 'third listener' end)
   expect(has('apply_after_aoc is off (mods.stonehearth.stonehearth_expanded_apply_after_aoc = 0)'), 'D: off line')
   expect(a and o and t and t < o and o < a, 'D: off: applied in our listener\'s place, before the other mod\'s')
   expect(count(FIRST .. ': ') == 1 and radiant.events.trigger == W.original_trigger, 'D: once, trigger put back')
   print('D ok (switch 0: at once)')
end

-- E: other events pass through (arguments and results); the wrapper stays until ACE's call; an error inside ACE's
-- trigger reaches ACE's caller after our apply ran
do
   local seen
   boot({ other_mod = true, before = function(events)
         events.listen(radiant, 'test:other', function(x, y) seen = { x, y }; return x + y end)
         local r = radiant.events.trigger(radiant, 'test:other', 2, 3)
         expect(r == 5 and seen and seen[1] == 2 and seen[2] == 3, 'E: other event passed through')
         expect(radiant.events.trigger ~= W.original_trigger, 'E: wrapper still in place before ACE\'s call')
         expect(first_apply() == nil, 'E: nothing applied before ACE\'s call')
      end })
   expect(first_apply() ~= nil and W.ace_ok, 'E: applied at ACE\'s call')
   boot({ other_mod = true, before = function(events)
         events.listen(radiant, 'stonehearth_ace:server:required_loaded', function() error('radiant_policy_rethrow: test') end)
      end })
   local a, o = idx(function(l) return l == 'the other mod installed' end), first_apply()
   expect(not W.ace_ok and tostring(W.ace_err):find('radiant_policy_rethrow: test', 1, true), 'E: the error reaches ACE\'s caller')
   expect(a and o and o > a and count(FIRST .. ': ') == 1, 'E: applied after the other mod\'s install before the error went on')
   expect(radiant.events.trigger == W.original_trigger, 'E: trigger put back')
   print('E ok (pass-through, error kept)')
end

print('PASS')
