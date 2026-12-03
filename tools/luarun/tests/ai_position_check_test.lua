-- Offline test for stonehearth_expanded_aifix ai_position_check. Loads the two stock functions (ai_component.lua:691-715, real line
-- numbers so the fix's span guard sees the stock code) into a stand-in AIComponent, then plays the same random sequence
-- of movement steps (small steps, teleports, missing locations) and AI loop starts (stale := false) / other stale
-- sources (carrying, backpack) on stock and fixed: the stale flag and captured location must be identical after every
-- call; counts the mob component lookups each version makes.
-- Usage: luarun.exe <lua dll> ai_position_check_test.lua <stock ai_component.lua> <stonehearth_expanded_aifix_server.lua> [seeds] [steps]
local AIC_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, STEPS = tonumber(arg[3] or '300'), tonumber(arg[4] or '2000')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local lines = {}
for l in (read(AIC_PATH):gsub('\r', '') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
local body = {}
for i = 1, 690 do body[i] = '' end
for i = 691, 715 do body[i] = lines[i] end
local CHUNK = 'local MAX_ROAM_DISTANCE = 64; local AIComponent = ...' .. table.concat(body, '\n')
local MSRC = read(MOD_PATH)

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end
local function P(x, y, z)
   return setmetatable({ x = x, y = y, z = z }, { __index = { distance_to = function(a, b)
      return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end } })
end

local function world(patched)
   local W = { lookups = 0, log = {} }
   local AIC = {}
   AIC.__index = AIC
   assert(loadstring(CHUNK, '@stonehearth/components/ai/ai_component.lua'))(AIC)
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_aifix.ai_position_check' then return true end; return d end },
      events = { listen = function(o, ev, a, b) W.required_loaded = function() b(a) end end },
      mods = { require = function(name)
         if name == 'stonehearth.components.ai.ai_component' then return AIC end
         return nil                               -- ipf_lease_index stands down (not under test)
      end },
   }
   if patched then
      _G.stonehearth_expanded_aifix = nil
      assert(loadstring(MSRC, '@stonehearth_expanded_aifix_server.lua'))()
      W.required_loaded()
      local ok = false
      for _, l in ipairs(W.log) do if l:find('ai_position_check: applied', 1, true) then ok = true end end
      assert(ok, 'ai_position_check not applied: ' .. table.concat(W.log, ' / '))
   end
   W.pos = P(0, 0, 0)
   local mob = { get_world_location = function() return W.pos end }
   local entity = { get_component = function(_, n) W.lookups = W.lookups + 1; assert(n == 'mob'); return mob end }
   W.ai = setmetatable({ _entity = entity }, AIC)
   return W
end

local calls = 0
local look = { 0, 0 }
for seed = 1, SEEDS do
   local W = { world(false), world(true) }
   local rnd = { make_rng(seed), make_rng(seed) }
   for step = 1, STEPS do
      local trace = {}
      for k = 1, 2 do
         local w, r = W[k], rnd[k]
         local op = r(20)
         if op == 1 then w.ai:set_entity_state_is_stale(false)          -- AI loop start
         elseif op == 2 then w.ai:set_entity_state_is_stale(true)       -- carrying / backpack / teleport action
         else
            if op == 3 then w.pos = P(r(200) - 100, r(20), r(200) - 100)  -- teleport
            elseif op == 4 then w.pos = nil                               -- not in the world
            else
               local p = w.pos or P(0, 0, 0)
               w.pos = P(p.x + r(3) - 2, p.y + r(3) - 2, p.z + r(3) - 2)  -- a step
            end
            w.ai:_on_position_changed()
         end
         local c = w.ai._last_captured_location
         trace[k] = tostring(w.ai._entity_state_is_stale) .. ' ' .. (c and (c.x .. ',' .. c.y .. ',' .. c.z) or 'nil')
      end
      assert(trace[1] == trace[2], string.format('seed %d step %d: stock %s, fixed %s', seed, step, trace[1], trace[2]))
      calls = calls + 1
   end
   look[1] = look[1] + W[1].lookups
   look[2] = look[2] + W[2].lookups
end
print(string.format('%d seeds x %d steps (%d calls): stale flag + captured location identical after every call', SEEDS, STEPS, calls))
print(string.format('mob component lookups: stock %d, fixed %d', look[1], look[2]))
print('PASS')
