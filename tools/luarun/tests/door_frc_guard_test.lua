-- Offline test for the door_frc coupling (user rule 2026-11-19: with stonehearth_expanded_ace disabled no ACE change may be active).
-- stonehearth_expanded_aifix door_frc_guard wraps the REAL stock AiService:create_filter_result_cache (ai_service.lua:645-702, loaded at
-- its own line numbers); the engine hook (door_frc=1) is emulated by its text match: it patches a cache whose
-- description contains "door movement_guard_shape frc" (stonehearth_expanded.cpp hk_frc_set_fn, strstr).
--  1. no ACE: door caches reach the hook untouched (door_frc active, as before)
--  2. ACE loaded, stonehearth_expanded_ace not loaded: every door cache (ACE's player filter and always-false filter) is renamed,
--     the hook would not touch it (vanilla flags); other caches untouched
--  3. ACE + stonehearth_expanded_ace with shepherd_door_refresh applied (flag set): untouched (door_frc active)
--  3b. ACE + an older stonehearth_expanded_ace that applies the refresh but sets no flag: recognised by set_following's source
--  4. ACE + stonehearth_expanded_ace loaded but shepherd_door_refresh refused (ACE file changed): renamed
--  5. guard switched off (mods.stonehearth_expanded_aifix.door_frc_guard = false): untouched; guard on a non-stock function: not applied
--  6. the stock function still behaves as stock: one cache per filter_fn, shared, count kept, destructor returned
-- Usage: luarun.exe <lua dll> door_frc_guard_test.lua <stock ai_service.lua> <stonehearth_expanded_aifix_server.lua> <stonehearth_expanded_ace_server.lua>
local AIS_PATH, AIFIX_PATH, ACEFIX_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local AIS_LINES = {}
for line in (read(AIS_PATH) .. '\n'):gmatch('(.-)\n') do AIS_LINES[#AIS_LINES + 1] = line end
local AIFIX_SRC, ACEFIX_SRC = read(AIFIX_PATH), read(ACEFIX_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local HOOK_TAG = 'door movement_guard_shape frc'

-- the stock function at its own lines (645-702) in a chunk named like the stock file
local function stock_ai_service(span_shift)
   local src = { 'local AiService = {}; local FILTER_RESULT_CACHES = {}; local FilterResultCache = _G.__FRC; local log = { detail = function() end }' }
   for i = 2, 644 + (span_shift or 0) do src[#src + 1] = '' end
   for i = 645, 702 do src[#src + 1] = AIS_LINES[i] end
   src[#src + 1] = 'return AiService'
   return assert(loadstring(table.concat(src, '\n'), '@stonehearth/services/server/ai/ai_service.lua'))()
end
-- ACE's set_following at its own lines (5-17), for stonehearth_expanded_ace's span check
local function ace_shepherd(span_ok)
   local src = { 'local C = {}' }
   for i = 2, span_ok and 4 or 5 do src[#src + 1] = '' end
   src[#src + 1] = 'function C:set_following(should_follow, shepherd)'
   for i = 1, 11 do src[#src + 1] = '   local _ = ' .. i end
   src[#src + 1] = 'end'
   src[#src + 1] = 'return C'
   return assert(loadstring(table.concat(src, '\n'), '@stonehearth_ace/monkey_patches/ace_shepherded_animal_component.lua'))()
end

local W
local function world(opts)
   W = { log = {}, listen = {}, seen = {} }
   _G.__FRC = setmetatable({ INVALIDATE_ON_MOVE = 1, INVALIDATE_ON_PLAYER_ID_CHANGED = 2 }, { __call = function(_, flags)
      local c = { flags = flags }
      function c:set_filter_fn(desc, fn)
         self.desc = desc
         W.seen[#W.seen + 1] = { desc = desc, hook = desc:find(HOOK_TAG, 1, true) ~= nil }
      end
      function c:clear_cache_entry() end
      return c
   end })
   _G.stonehearth_expanded_aifix, _G.stonehearth_expanded_ace, _G.aoc = nil, nil, nil
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, d)
         if k == 'mods.stonehearth_expanded_aifix.door_frc_guard' and opts.guard_off then return false end
         return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end, trigger_async = function() end },
      lib = { Destructor = function(fn) return { fn = fn } end },
   }
   _G.stonehearth = { ai = { on_reconsider_entity = function() return { destroy = function() end } end } }
   W.AiService = stock_ai_service(opts.moved and 1 or 0)
   W.stock_fn = W.AiService.create_filter_result_cache
   local shep = opts.acefix and ace_shepherd(opts.shepherd_ok ~= false) or nil
   radiant.mods = { require = function(p)
      if p == 'stonehearth.services.server.ai.ai_service' then return W.AiService end
      if p == 'stonehearth.components.shepherd_pasture.shepherded_animal_component' then return shep end
      return nil
   end, load_script = function() error('not stubbed') end }
   assert(loadstring(AIFIX_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua'))()
   if opts.acefix then assert(loadstring(ACEFIX_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))() end
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.fn() end end
   if opts.old_acefix and rawget(_G, 'stonehearth_expanded_ace') then stonehearth_expanded_ace.door_refresh_active = nil end   -- copy before the flag
   -- doors create their caches later, when they activate
   local svc = setmetatable({}, { __index = W.AiService })
   W.d1 = svc:create_filter_result_cache(function() return true end, 'player_1 door movement_guard_shape frc')
   W.d2 = svc:create_filter_result_cache(function() return false end, ' always false door movement_guard_shape frc')
   local other_fn = function() return true end
   W.o1 = svc:create_filter_result_cache(other_fn, 'stockpile filter')
   W.o2 = svc:create_filter_result_cache(other_fn, 'stockpile filter again')
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function hooked() local n = 0 for _, s in ipairs(W.seen) do if s.desc:find('door', 1, true) and s.hook then n = n + 1 end end return n end
local function others_untouched() return W.seen[3] and W.seen[3].desc == 'stockpile filter' and #W.seen == 3 end

-- 1
world({})
expect(has('door_frc_guard: applied'), '1: applied')
expect(W.AiService.create_filter_result_cache ~= W.stock_fn, '1: wrapped')
expect(hooked() == 2 and others_untouched(), '1: no ACE: both door caches reach the hook untouched')
expect(has('door filter caches left to the engine'), '1: says door_frc active')
print('1 ok')
-- 2
world({ ace = true })
expect(hooked() == 0 and others_untouched(), '2: ACE without acefix: no door cache reaches the hook')
expect(W.seen[1].desc == 'player_1 door movement_guard_shape (vanilla flags: ACE without stonehearth_expanded_ace door refresh) frc', '2: renamed: ' .. W.seen[1].desc)
expect(has('door filter caches keep stock flags'), '2: says why')
print('2 ok')
-- 3
world({ ace = true, acefix = true })
expect(has('stonehearth_expanded_ace: shepherd_door_refresh: applied') and stonehearth_expanded_ace.door_refresh_active == true, '3: acefix refresh applied, flag set')
expect(hooked() == 2 and others_untouched(), '3: ACE + acefix: door caches reach the hook')
print('3 ok')
-- 3b: an older stonehearth_expanded_ace (applies the refresh, sets no flag): recognised by set_following's source
world({ ace = true, acefix = true, old_acefix = true })
expect(stonehearth_expanded_ace.door_refresh_active == nil and hooked() == 2 and others_untouched(), '3b: old acefix recognised by source: door caches reach the hook')
print('3b ok')
-- 4
world({ ace = true, acefix = true, shepherd_ok = false })
expect(has('shepherd_door_refresh: NOT applied') and stonehearth_expanded_ace.door_refresh_active == nil, '4: refresh refused, no flag')
expect(hooked() == 0 and others_untouched(), '4: refused refresh: door caches vanilla')
print('4 ok')
-- 5
world({ ace = true, guard_off = true })
expect(has('door_frc_guard: NOT applied (off'), '5: off')
expect(W.AiService.create_filter_result_cache == W.stock_fn and hooked() == 2, '5: off: untouched')
world({ ace = true, moved = true })
expect(has('door_frc_guard: NOT applied (AiService.create_filter_result_cache is not the stock one'), '5: moved function not wrapped')
print('5 ok')
-- 6
world({ ace = true })
expect(W.o1.cache == W.o2.cache and W.o1.cache.desc == 'stockpile filter', '6: one shared cache per filter_fn (first description kept)')
expect(W.d1.cache.flags == 3 and type(W.o1.fn) == 'function', '6: stock flags and destructor')
print('6 ok')
print('PASS')
