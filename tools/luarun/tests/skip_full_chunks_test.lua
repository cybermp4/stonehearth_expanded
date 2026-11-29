-- Offline test for stonehearth_expanded_ace skip_full_chunks (PATCH 7; moved from stonehearth_expanded_buildfix 2026-11-19; docs\builders_idle.md;
-- written from stock / ACE files only).
--  0. switch off (default): PATCH 4 applied, PATCH 7 not, the class has no skip check
--  A. soundness with the REAL stock chunk_permits.lua: random permit states (cap, builders and their path costs,
--     stepped-off spots), random builder positions and chunk adjacent regions, random paths (straight to the nearest
--     spot, or via detours to any spot; length = sum of straight steps, as the engine's Path::get_path_length).
--     Whenever the check says "skip", the stock permit question must say "refused" for every such path.
--  B. found callbacks on the real ACE 0.9.6.21b FabricateChunk: stonehearth_expanded_ace's PATCH 4 without the check behaves as
--     stock ACE for a found chunk; with the check (switch on) a chunk with room gives exactly the same, and a skipped
--     chunk returns false with no side effects (no think output, no failsafe timer, chunk left unmarked so it is
--     offered again) and leaves PATCH 4's think-once flag unset; a skipped chunk is always one part A's rule refuses.
--  C. stonehearth_expanded_buildfix no longer has skip_full_chunks (stock-only mod)
-- Usage: luarun.exe <lua dll> skip_full_chunks_test.lua <stock chunk_permits.lua> <ACE fabricate_chunk_action.lua>
--        <stonehearth_expanded_ace_server.lua> <stonehearth_expanded_buildfix_server.lua> [cases]
local PERMITS_PATH, FAB_PATH, ACEFIX_PATH, BUILDFIX_PATH = arg[1], arg[2], arg[3], arg[4]
local CASES = tonumber(arg[5] or '200000')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PSRC, FSRC, ASRC, BSRC = read(PERMITS_PATH), read(FAB_PATH), read(ACEFIX_PATH), read(BUILDFIX_PATH)
local FAB_NAME = '@stonehearth_ace/ai/actions/fabrication/fabricate_chunk_action.lua'

local seed = 4242
local function rnd(n) seed = (seed * 16807) % 2147483647; return (seed % n) + 1 end

-- stubs --------------------------------------------------------------------------------------------------------------
local LOG, LISTEN = {}, {}
local SKIP_SWITCH = 0
local function log_has(s) for _, l in ipairs(LOG) do if l:find(s, 1, true) then return true end end return false end
_G._radiant = { om = { Entity = {} } }
_G.radiant = {
   class = function()
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
   end,
   log = { create_logger = function() local lg = {}; local f = function() return lg end; lg.info, lg.debug, lg.detail = f, f, f; return lg end,
           write_ = function(_, _, m) LOG[#LOG + 1] = m end },
   size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
   empty = function(t) return next(t) == nil end,
   shallow_copy = function(t) local r = {}; for k, v in pairs(t) do r[k] = v end; return r end,
   events = { listen = function(obj, ev, a, b) if obj == radiant then LISTEN[ev] = function() b(a) end end end,
              trigger_async = function() end, trigger_lease_released = function() end },
   util = { get_global_config = function(k, d)
      if k == 'mods.stonehearth.stonehearth_expanded_skip_full_chunks' then return SKIP_SWITCH end
      if k == 'mods.stonehearth_expanded_buildfix.permit_reap' or k == 'mods.stonehearth_expanded_buildfix.trapped_ladder' then return false end
      return d end },
   on_game_loop_once = function() end,
   entities = { local_to_world = function(region, entity) return region end },   -- regions below are already world
}
local TIMERS = 0
radiant.set_realtime_timer = function() TIMERS = TIMERS + 1; return { destroy = function() end } end
_G.stonehearth = { ai = { RESERVATION_LEASE_NAME = 'ai_reservation',
   filter_from_key = function(_, _, _, fn) return fn end,
   create_compound_action = function(_, cls) local o = { _base_action = cls }; function o:execute() return self end; return o end } }
local PH = setmetatable({}, { __index = function(t) return t end, __call = function(t) return t end })   -- ai.BACK(n).x:y()
stonehearth.ai.BACK = function() return PH end
stonehearth.ai.PREV, stonehearth.ai.ENTITY = PH, PH

local CP = assert(loadstring(PSRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
local FAB_STOCK = assert(loadstring(FSRC, FAB_NAME))()._base_action
local CURRENT_FAB
radiant.mods = { require = function(p) if tostring(p):find('chunk_permits', 1, true) then return CP end error('not stubbed: ' .. tostring(p)) end,
                 load_script = function(uri) if tostring(uri):find('fabricate_chunk', 1, true) then return CURRENT_FAB end error('not stubbed: ' .. tostring(uri)) end }

local function load_acefix(switch)
   SKIP_SWITCH = switch
   LOG = {}
   CURRENT_FAB = assert(loadstring(FSRC, FAB_NAME))()
   _G.stonehearth_expanded_ace = nil
   assert(loadstring(ASRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   LISTEN['stonehearth_ace:server:required_loaded']()
   assert(log_has('stonehearth_expanded_ace: fabricate_chunk_once: applied'), 'PATCH 4 not applied: ' .. table.concat(LOG, ' / '))
   return CURRENT_FAB._base_action
end

-- 0: switch off
local FAB_OFF = load_acefix(0)
assert(log_has('skip_full_chunks: NOT applied (off (opt-in: mods.stonehearth.stonehearth_expanded_skip_full_chunks = 1))'), '0: off by default')
assert(FAB_OFF._stonehearth_expanded_patched and FAB_OFF._stonehearth_expanded_skip_chunk == nil, '0: no check on the class')
print('0 ok')

-- switch on
local FAB_C = load_acefix(1)
assert(log_has('stonehearth_expanded_ace: skip_full_chunks: applied'), 'PATCH 7 not applied: ' .. table.concat(LOG, ' / '))
local HOOK = FAB_C._stonehearth_expanded_skip_chunk
assert(type(HOOK) == 'function' and HOOK == stonehearth_expanded_ace._skip_chunk, 'check not set on the class')
local has_room = stonehearth_expanded_ace._chunk_has_room

-- random world -------------------------------------------------------------------------------------------------------
local function P(x, y, z) return { x = x, y = y, z = z } end
local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end
local workers = {}
for i = 1, 12 do workers[i] = { get_id = function() return i end } end

local function random_chunk()
   local permits = CP({ get_id = function() return 9 end })
   permits._max_workers = rnd(6)
   local n = rnd(permits._max_workers + 2) - 1
   for i = 1, n do
      local id = rnd(12)
      permits._workers[id] = rnd(60) + (rnd(4) == 1 and rnd(100) / 100 or 0)
      if rnd(5) == 1 then permits._released_permits[id] = true end
   end
   local mn = P(rnd(81) - 41, rnd(21) - 11, rnd(81) - 41)
   local box = { min = mn, max = P(mn.x + rnd(12), mn.y + rnd(6), mn.z + rnd(12)) }   -- max exclusive
   local region = { empty = function() return false end, get_bounds = function() return box end }
   local cc = { can_acquire_work_permit = function(_, w, cost) return permits:can_acquire_permit(w, cost) end,
                get_owning_building = function() return 'building' end }
   local dst = { get_adjacent = function() return { get = function() return region end } end }
   local chunk = { box = box, permits = permits }
   chunk.get_id = function() return 1000 end
   chunk.get_component = function(_, name)
      if name == 'stonehearth:build2:chunk' then return cc end
      if name == 'destination' then return dst end
   end
   return chunk
end
local function random_spot(box)
   return P(box.min.x + rnd(box.max.x - box.min.x) - 1, box.min.y + rnd(box.max.y - box.min.y) - 1,
            box.min.z + rnd(box.max.z - box.min.z) - 1)
end
local function nearest_spot(box, p)
   local function c(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
   return P(c(p.x, box.min.x, box.max.x - 1), c(p.y, box.min.y, box.max.y - 1), c(p.z, box.min.z, box.max.z - 1))
end
local function path_length(from, to, detours)
   local len, cur = 0, from
   for i = 1, detours do
      local d = P(cur.x + rnd(9) - 5, cur.y + rnd(3) - 2, cur.z + rnd(9) - 5)
      len = len + dist(cur, d); cur = d
   end
   return len + dist(cur, to)
end

-- A: soundness -------------------------------------------------------------------------------------------------------
local stats = { full = 0 }
local skipped, full_denied_later, violations, checked_paths = 0, 0, 0, 0
for c = 1, CASES do
   local chunk = random_chunk()
   local w = workers[rnd(12)]
   local loc = P(rnd(121) - 61, rnd(21) - 11, rnd(121) - 61)
   local room = has_room(chunk, w, loc, stats)
   local lens = { path_length(loc, nearest_spot(chunk.box, loc), 0) }
   for i = 1, 3 do lens[#lens + 1] = path_length(loc, random_spot(chunk.box), rnd(4) - 1) end
   if not chunk.permits:can_acquire_permit(w, lens[1]) then full_denied_later = full_denied_later + 1 end
   if not room then
      skipped = skipped + 1
      for _, len in ipairs(lens) do
         checked_paths = checked_paths + 1
         if chunk.permits:can_acquire_permit(w, len) then
            violations = violations + 1
            if violations <= 3 then print(string.format('VIOLATION case %d: skipped but a path of %.2f would get the permit', c, len)) end
         end
      end
   end
end
print(string.format('A: %d cases: %d skipped (%d paths checked, %d would have got the permit); stock refuses the shortest path in %d cases, so %.0f %% of those are caught before the path search',
      CASES, skipped, checked_paths, violations, full_denied_later, 100 * skipped / math.max(1, full_denied_later)))

-- B: found callbacks ---------------------------------------------------------------------------------------------------
local function run_found(cls, chunk, w, loc)
   local self = setmetatable({ _found_chunks = {}, _location = loc, _filter_fn = 'filter', _work_player_id = 'p1' }, cls)
   local found_cb
   local entity = { get_id = w.get_id, add_component = function() return { find_reachable_entity_type = function(_, l, f, cb, opts)
      found_cb = cb; return { destroy = function() end } end } end }
   local out = {}
   local ai = { set_think_output = function(_, t) out[#out + 1] = t end, clear_think_output = function() end, reject = function() end }
   cls._start_item_finder(self, ai, entity, { owner_player_id = 'p1' })
   TIMERS = 0
   local r = found_cb(chunk)
   local o = out[1]
   local sig = string.format('%s|%s|%d|%s', tostring(r), o and (tostring(o.chunk == chunk) .. tostring(o.building) .. tostring(o.action == self)
      .. tostring(o.filter_fn) .. tostring(o.owner_player_id) .. tostring(o.description)) or 'none', TIMERS, tostring(self._found_chunks[1000]))
   return r, sig, self._stonehearth_expanded_think_output_set
end
local BC = math.floor(CASES / 4)
local c_same, c_skips, c_bad = 0, 0, 0
for c = 1, BC do
   local chunk = random_chunk()
   local w = workers[rnd(12)]
   local loc = P(rnd(121) - 61, rnd(21) - 11, rnd(121) - 61)
   local _, s_stock = run_found(FAB_STOCK, chunk, w, loc)
   FAB_C._stonehearth_expanded_skip_chunk = nil
   local _, s_ace, f_ace = run_found(FAB_C, chunk, w, loc)
   FAB_C._stonehearth_expanded_skip_chunk = HOOK
   local r_hook, s_hook, f_hook = run_found(FAB_C, chunk, w, loc)
   local ok = s_ace == s_stock and f_ace == true
   if ok and s_hook == s_ace then
      ok = f_hook == true
      c_same = c_same + 1
   elseif ok then
      ok = r_hook == false and s_hook == 'false|none|0|nil' and not f_hook
            and not chunk.permits:can_acquire_permit(w, path_length(loc, nearest_spot(chunk.box, loc), 0))
      c_skips = c_skips + 1
   end
   if not ok then
      c_bad = c_bad + 1
      if c_bad <= 3 then print('B DIFF: stock ' .. s_stock .. ' / acefix ' .. s_ace .. ' / acefix+check ' .. s_hook .. ' flag ' .. tostring(f_hook)) end
   end
end
local st = stonehearth_expanded_ace._skip_full_stats
print(string.format('B: %d found callbacks: %d taken as stock, %d skipped (no side effects, chunk unmarked, think-once flag unset), %d bad; counters: offered %d, full %d, skipped %d, errors %d',
      BC, c_same, c_skips, c_bad, st.offered, st.full, st.skipped, st.errors))

-- C: buildfix is stock-only now ---------------------------------------------------------------------------------------
LOG = {}
_G.stonehearth_expanded_buildfix = nil
assert(loadstring(BSRC, '@stonehearth_expanded_buildfix/stonehearth_expanded_buildfix_server.lua'))()
assert(stonehearth_expanded_buildfix._fixes.skip_full_chunks == nil, 'C: buildfix still has skip_full_chunks')
assert(not BSRC:find('_stonehearth_expanded_skip_chunk', 1, true) and not BSRC:find('fabricate_chunk_action', 1, true), 'C: buildfix still touches ACE fabricate')
print('C ok (stonehearth_expanded_buildfix has no skip_full_chunks)')

if violations > 0 or skipped == 0 or c_bad > 0 or c_skips == 0 or st.errors > 0 then error('FAILED') end
print('PASS')
