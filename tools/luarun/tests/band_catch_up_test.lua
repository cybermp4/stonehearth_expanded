-- Offline test for stonehearth_expanded_buildfix band_catch_up (GAMEPLAY, on by default since 2026-12-06; docs\build_stall_ladders.md, plan
-- item 31, cause B1). Loads the real stock chunk.lua (1.1.0.949) with stubs for its file-level requires and runs its
-- Chunk:_update_allowed_mask (stock, and the fix) on stand-in pieces made of single blocks:
--  A. on by default (applied); switched off (band_catch_up = false): not applied, Chunk._update_allowed_mask is still the
--     stock function;
--  B. on: on 20000 random pieces / bands, where the band stock moves to holds a block left (or stock does not move it),
--     the fix gives stock's band exactly; where it holds none, the fix's band starts at the lowest block left and holds
--     it; an unrestricted piece and an empty piece are left alone, as stock;
--  C. the stall: a piece built bottom-up, one block per structure update, with only its own updates (the last piece of
--     its structure). A window hole of 4 layers with band 3 (the blocks above it start two bands up), and a block
--     removed below the band: stock ends with blocks left and nobody allowed to build (0 workers, no work spot); the fix
--     finishes the piece. A piece without a gap ends the same with both, with the same bands on the way;
--  D. a chunk.lua whose _update_allowed_mask moved (one line added above it): not applied (and nothing recorded);
--  E. the record chunk_batch reads: on, Chunk._stonehearth_expanded_update_allowed_mask = { stock = stock's function,
--     ours = { [the fix] = 'band_catch_up' } }; off: no record; a record already there that is not ours (not a table,
--     another stock function, no ours table): not applied, the record left as it was. (Both switches on, in both orders,
--     with the real NewChunkNode / scaffolding files: chunk_batch_test I.)
-- Usage: luarun.exe <lua dll> band_catch_up_test.lua <stock chunk.lua> <stock chunk_permits.lua> <stonehearth_expanded_buildfix_server.lua> [mutation]
--   mutations (each must FAIL): default_off, no_catch, catch_always, catch_to_top, no_record, record_slot_as_stock
local CHUNK_PATH, CP_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local CHUNK_SRC, CP_SRC, MOD_SRC = read(CHUNK_PATH), read(CP_PATH), read(MOD_PATH)
local MUT = {
   default_off = { "config('band_catch_up', true)", "config('band_catch_up', false)" },
   no_catch = { "         if h > 0 and self._sv._remaining_l:intersect_cube(self._sv._allowed_mask):empty() then", "         if false then" },
   catch_always = { "         if h > 0 and self._sv._remaining_l:intersect_cube(self._sv._allowed_mask):empty() then", "         if h > 0 then" },
   catch_to_top = { "            local bottom = self._sv._remaining_l:get_bounds().min.y", "            local bottom = self._sv._remaining_l:get_bounds().max.y - 1" },
   no_record = { "   Chunk[ALLOWED_MASK_SHARED] = shared\n", "\n" },
   record_slot_as_stock = { "   shared = shared or { stock = stock_mask, ours = {} }", "   shared = shared or { stock = Chunk._update_allowed_mask, ours = {} }" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   MOD_SRC, n = MOD_SRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local CHUNK_NAME = '@stonehearth/components/building2/plan/chunk.lua'
local function expect(c, m) if not c then error('FAILED: ' .. m, 2) end end

-- Point3 / Cube3 / Region3 stand-ins (a region = a set of single blocks; cube max exclusive)
local P3MT = { __tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end }
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end
local CMT = {}
CMT.__index = CMT
CMT.__tostring = function(c) return tostring(c.min) .. '-' .. tostring(c.max) end
local function C3(a, b) return setmetatable({ min = P3(a.x, a.y, a.z), max = P3(b.x, b.y, b.z) }, CMT) end
function CMT:translated(o) return C3(P3(self.min.x + o.x, self.min.y + o.y, self.min.z + o.z), P3(self.max.x + o.x, self.max.y + o.y, self.max.z + o.z)) end
local function inside(c, b) return b.x >= c.min.x and b.x < c.max.x and b.y >= c.min.y and b.y < c.max.y and b.z >= c.min.z and b.z < c.max.z end
local RMT = {}
RMT.__index = RMT
local function R(blocks) return setmetatable({ blocks = blocks or {} }, RMT) end
function RMT:empty() return #self.blocks == 0 end
function RMT:get_area() return #self.blocks end
function RMT:intersect_cube(c) local o = {}; for _, b in ipairs(self.blocks) do if inside(c, b) then o[#o + 1] = b end end; return R(o) end
function RMT:get_bounds()
   local a, z
   for _, b in ipairs(self.blocks) do
      a = a and P3(math.min(a.x, b.x), math.min(a.y, b.y), math.min(a.z, b.z)) or P3(b.x, b.y, b.z)
      z = z and P3(math.max(z.x, b.x + 1), math.max(z.y, b.y + 1), math.max(z.z, b.z + 1)) or P3(b.x + 1, b.y + 1, b.z + 1)
   end
   return C3(a or P3(0, 0, 0), z or P3(0, 0, 0))
end
local function same_cube(a, b) return a.min.x == b.min.x and a.min.y == b.min.y and a.min.z == b.min.z and a.max.x == b.max.x and a.max.y == b.max.y and a.max.z == b.max.z end

local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end

local W
local function world(settings, chunk_src, before_apply)
   W = { log = {} }
   _G.stonehearth_expanded_buildfix = nil
   _G.aoc = nil
   _G.class = class
   _G._radiant = { csg = { Point3 = P3, Color4 = {}, Cube3 = C3, Region3 = {}, AdjacencyFlags = {} },
                   dm = { TraceCategories = {} }, math = { get_default_rng = function() return {} end } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d)
         local v = settings[k:gsub('^mods%.stonehearth_expanded_buildfix%.', '')]
         if v == nil then return d end
         return v
      end },
      events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                    return { destroy = function() end } end, listen_once = function() end, trigger_async = function() end },
      set_realtime_interval = function() return { destroy = function() end } end,
      set_realtime_timer = function() return { destroy = function() end } end,
      gamestate = { set_interval = function() return { destroy = function() end } end },
      create_datastore = function() local d = { data = {} } function d:get_data() return self.data end function d:mark_changed() end return d end,
   }
   _G.stonehearth = { _sv = {}, ai = { RESERVATION_LEASE_NAME = 'ai_reservation' },
                      calendar = { parse_duration = function() return 86400 end } }
   local CP = assert(loadstring(CP_SRC, '@stonehearth/components/building2/plan/chunk_permits.lua'))()
   local real_require = require
   _G.require = function(p)
      if p == 'components.building2.plan.chunk_permits' then return CP end
      if p == 'lib.worker.worker_permit_manager' then return {} end
      if p == 'lib.build_util' then return {} end
      if p == 'constants' then return { construction = { MAX_DEFAULT_MULTI_BLOCK_DISTANCE = 4 } } end
      return real_require(p)
   end
   local Chunk = assert(loadstring(chunk_src or CHUNK_SRC, CHUNK_NAME))()
   _G.require = real_require
   radiant.mods = { require = function(p)
      if p == 'stonehearth.components.building2.plan.chunk' then return Chunk end
      return nil
   end, load_script = function() error('not stubbed') end }
   W.stock = Chunk._update_allowed_mask
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_buildfix_server.lua'))()
   if before_apply then before_apply(Chunk) end
   W.required_loaded()
   W.Chunk = Chunk
   return W
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- a piece: blocks left, band [band_min, band_min + h) over x/z 0..8
local function piece(blocks, band_min, h, unrestricted)
   return { _sv = { _allow_unrestricted_building = unrestricted or false, _remaining_l = R(blocks), _build_height = h,
                    _allowed_mask = C3(P3(0, band_min, 0), P3(8, band_min + h, 8)) } }
end
local function copy(p)
   local b = {}
   for i, x in ipairs(p._sv._remaining_l.blocks) do b[i] = x end
   local q = piece(b, 0, p._sv._build_height, p._sv._allow_unrestricted_building)
   q._sv._allowed_mask = C3(p._sv._allowed_mask.min, p._sv._allowed_mask.max)
   return q
end

-- A: on by default; off only when switched off
world({})
expect(W.Chunk._update_allowed_mask ~= W.stock and has('band_catch_up: applied'), 'A: on by default the fix must be applied')
world({ band_catch_up = false })
expect(W.Chunk._update_allowed_mask == W.stock, 'A: switched off the stock function must stay')
expect(has('band_catch_up: NOT applied (off (mods.stonehearth_expanded_buildfix.band_catch_up = false; default true)'), 'A: the off line')
print('A. on by default; switched off: stock function kept')

-- B: random pieces, fix vs stock
world({ band_catch_up = true })
expect(W.Chunk._update_allowed_mask ~= W.stock and has('band_catch_up: applied'), 'B: applied')
local fix = W.Chunk._update_allowed_mask
math.randomseed(1205)
local same, caught = 0, 0
for i = 1, 20000 do
   local blocks = {}
   for _ = 1, math.random(0, 6) do blocks[#blocks + 1] = P3(math.random(0, 7), math.random(0, 14), math.random(0, 7)) end
   local h = math.random(1, 7)
   local p = piece(blocks, math.random(-3, 14), h, math.random() < 0.05)
   local s, f = copy(p), copy(p)
   W.stock(s); fix(f)
   local stock_band_holds = not s._sv._remaining_l:intersect_cube(s._sv._allowed_mask):empty()
   local moved = not same_cube(s._sv._allowed_mask, p._sv._allowed_mask)
   if p._sv._allow_unrestricted_building or #blocks == 0 or stock_band_holds or not moved then
      expect(same_cube(f._sv._allowed_mask, s._sv._allowed_mask), 'B: case ' .. i .. ': must be stock\'s band ' .. tostring(s._sv._allowed_mask) .. ', got ' .. tostring(f._sv._allowed_mask))
      same = same + 1
   else
      local bottom = p._sv._remaining_l:get_bounds().min.y
      expect(f._sv._allowed_mask.min.y == bottom and f._sv._allowed_mask.max.y == bottom + h, 'B: case ' .. i .. ': band must start at the lowest block left')
      expect(f._sv._allowed_mask.min.x == s._sv._allowed_mask.min.x and f._sv._allowed_mask.max.z == s._sv._allowed_mask.max.z, 'B: case ' .. i .. ': x / z as stock')
      expect(not f._sv._remaining_l:intersect_cube(f._sv._allowed_mask):empty(), 'B: case ' .. i .. ': the band must hold a block left')
      caught = caught + 1
   end
end
expect(caught > 1000 and same > 1000, 'B: both kinds of case must occur (' .. same .. ' / ' .. caught .. ')')
print(string.format('B. 20000 random pieces: %d as stock, %d caught up (band at the lowest block left)', same, caught))

-- C: build a piece with its own updates only
local function build(update, blocks, band_min, h)
   local p = piece(blocks, band_min, h)
   local bands = {}
   for _ = 1, 200 do
      if p._sv._remaining_l:empty() then return 0, bands end
      local work = p._sv._remaining_l:intersect_cube(p._sv._allowed_mask)
      if work:empty() then return #p._sv._remaining_l.blocks, bands end   -- 0 workers allowed, no work spot: stalled
      local low = work.blocks[1]
      for _, b in ipairs(work.blocks) do if b.y < low.y then low = b end end
      local rest = {}
      for _, b in ipairs(p._sv._remaining_l.blocks) do if b ~= low then rest[#rest + 1] = b end end
      p._sv._remaining_l = R(rest)                 -- the block was placed: the structure updates the piece
      update(p)
      bands[#bands + 1] = p._sv._allowed_mask.min.y
   end
   error('C: did not end')
end
local function column(ys) local b = {}; for _, y in ipairs(ys) do b[#b + 1] = P3(2, y, 2) end; return b end
-- a window hole y 2..5 in a 1-wide piece: wall y 0..1 below, y 6 above; band 3
local left_stock = build(W.stock, column({ 0, 1, 6 }), 0, 3)
local left_fix = build(fix, column({ 0, 1, 6 }), 0, 3)
expect(left_stock == 1, 'C: stock must stall with 1 block above the window, got ' .. left_stock)
expect(left_fix == 0, 'C: the fix must finish the piece, left ' .. left_fix)
-- a block below the band (built, then removed again): stock never comes back down
local left_stock2 = build(W.stock, column({ 1, 4, 5 }), 3, 3)
local left_fix2 = build(fix, column({ 1, 4, 5 }), 3, 3)
expect(left_stock2 == 1 and left_fix2 == 0, 'C: block below the band: stock ' .. left_stock2 .. ' left, fix ' .. left_fix2)
-- no gap: the same end and the same bands
local a_left, a_bands = build(W.stock, column({ 0, 1, 2, 3, 4, 5, 6, 7 }), 0, 3)
local b_left, b_bands = build(fix, column({ 0, 1, 2, 3, 4, 5, 6, 7 }), 0, 3)
expect(a_left == 0 and b_left == 0 and table.concat(a_bands, ',') == table.concat(b_bands, ','), 'C: no gap: same bands as stock')
expect(has('band_catch_up: a piece whose next band was empty builds on'), 'C: the log line')
print('C. window hole taller than the band / block below the band: stock stalls with 1 block left, the fix finishes; no gap: same bands')

-- D: span moved
world({ band_catch_up = true }, (CHUNK_SRC:gsub('\nfunction Chunk:_update_allowed_mask%(%)', '\n-- moved\nfunction Chunk:_update_allowed_mask()', 1)))
expect(W.Chunk._update_allowed_mask == W.stock and has('band_catch_up: NOT applied (Chunk is not the stock one'), 'D: a moved function must not be patched')
expect(rawget(W.Chunk, '_stonehearth_expanded_update_allowed_mask') == nil, 'D: not applied, but a record was made')
print('D. moved stock function: not applied, no record')

-- E: the record chunk_batch reads
local SHARED = '_stonehearth_expanded_update_allowed_mask'
world({ band_catch_up = true })
local rec = rawget(W.Chunk, SHARED)
expect(type(rec) == 'table' and type(rec.ours) == 'table', 'E: on: no record { stock, ours } on the class')
expect(rec.stock == W.stock, 'E: the record\'s stock function is not stock\'s')
expect(W.Chunk._update_allowed_mask ~= W.stock and rec.ours[W.Chunk._update_allowed_mask] == 'band_catch_up', 'E: the fix is not recorded as ours')
local nours = 0
for _ in pairs(rec.ours) do nours = nours + 1 end
expect(nours == 1, 'E: ' .. nours .. ' functions recorded as ours, want 1')
world({ band_catch_up = false })
expect(rawget(W.Chunk, SHARED) == nil, 'E: off: a record was made')
local foreign = function() end
for _, bad in ipairs({ { label = 'not a table', rec = 'x' }, { label = 'another stock function', rec = { stock = foreign, ours = {} } },
                       { label = 'no ours table', rec = { stock = 'stock' } } }) do
   world({ band_catch_up = true }, nil, function(Chunk)
         if type(bad.rec) == 'table' and bad.rec.stock == 'stock' then bad.rec.stock = Chunk._update_allowed_mask end
         Chunk[SHARED] = bad.rec
      end)
   expect(W.Chunk._update_allowed_mask == W.stock and rawget(W.Chunk, SHARED) == bad.rec, 'E: record ' .. bad.label .. ': patched, or the record changed')
   expect(has('band_catch_up: NOT applied (Chunk.' .. SHARED .. ' is not our record'), 'E: record ' .. bad.label .. ': no NOT applied line')
end
print('E. record on the class: { stock = stock\'s, ours = { [the fix] = band_catch_up } }; none when off; a record not ours: not applied')
print('PASS')
