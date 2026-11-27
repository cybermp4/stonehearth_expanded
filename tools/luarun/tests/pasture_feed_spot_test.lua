-- Offline test for pasture_feed_spot (opt-in, error path; forum cross-check 2b #13): the stock part in stonehearth_expanded_bugfix and
-- the ACE part, stonehearth_expanded_ace PATCH 55 pasture_feed_spot_ace, one key mods.stonehearth_expanded_bugfix.pasture_feed_spot.
-- Loads the REAL stock (stonehearth.smod 1.1.0.949) ai/actions/feed_pasture_adjacent_action.lua and the REAL Workshop ACE
-- 0.9.6.21b copy that overrides it (stonehearth_ace/ai/actions/feed_pasture_adjacent_action.lua), runs their run() as
-- they are and as patched, and records every engine call. place_entity_at_exact_location throws on a nil location as the
-- engine binding does. The pasture's bounds are stock's load-time check (shepherd_pasture_component.lua:68-70): the
-- pasture inflated by 1 block, one block high; Cube3 contains is half-open, as the engine's.
--  1 a feed spot inside the bounds (2,000 random ones): patched = stock, call for call, no log line
--  2 a spot outside (the map edge; one block too high): stock drops the feed there (the bug); patched by the pasture
--    centre (find_placement_point(get_center_point(), 0, 2)), one log line for the 1st and every 100th
--  3 no location (the feed not in the world): stock throws; patched drops by the centre
--  4 the pasture itself not in the world: patched keeps stock's spot; the wrong feed: abort, as stock
--  5 on by default, off when set to false; in an ACE game the stock part stands down (the file is ACE's) and PATCH 55 applies; moved files
-- Usage: luarun.exe <lua dll> pasture_feed_spot_test.lua <extracted stonehearth.smod root> <Workshop ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = stock_no_check   the stock part never moves the spot: must FAIL
--   mutation = ace_no_check     PATCH 55 never moves the spot: must FAIL
local ROOT, ACE_ROOT, BUGFIX_PATH, ACEMOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_FILE = 'stonehearth/ai/actions/feed_pasture_adjacent_action.lua'
local ACE_FILE = 'stonehearth_ace/ai/actions/feed_pasture_adjacent_action.lua'
local SRC = { stock = read(ROOT .. '/' .. STOCK_FILE), ace = read(ACE_ROOT .. '/ai/actions/feed_pasture_adjacent_action.lua') }
local BUGFIX_SRC, ACEMOD_SRC = read(BUGFIX_PATH), read(ACEMOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local CHECK = 'if feed_location and world_bounds:contains%(feed_location%) then'
if MUTATION == 'stock_no_check' then
   local n
   BUGFIX_SRC, n = BUGFIX_SRC:gsub(CHECK, 'if true then')
   assert(n == 1, 'stock_no_check mutation did not apply')
elseif MUTATION == 'ace_no_check' then
   local n
   ACEMOD_SRC, n = ACEMOD_SRC:gsub(CHECK, 'if true then')
   assert(n == 1, 'ace_no_check mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local W
local function noop() end
local P = {}
P.__index = P
P.__tostring = function(p) return string.format('(%g,%g,%g)', p.x, p.y, p.z) end
P.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P.__add = function(a, b) return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }, P) end
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P) end
local C = {}
C.__index = C
local function Cube3(a, b) return setmetatable({ min = a, max = b }, C) end
function C:translated(o) return Cube3(self.min + o, self.max + o) end
function C:contains(p) return p.x >= self.min.x and p.x < self.max.x and p.y >= self.min.y and p.y < self.max.y and p.z >= self.min.z and p.z < self.max.z end
local function t(s) W.trace[#W.trace + 1] = s end
local FEED_URI = 'stonehearth:shepherd:feed'
local QUALITY = { copy_quality = function(a, b) t('copy_quality') end }

local function world(cfg, ace)
   W = { log = {}, cfg = cfg or {}, rl = {}, trace = {} }
   _G.class = function() local c = {}; c.__index = c; return c end
   _G._radiant = { om = { Entity = {} }, csg = { Point3 = Point3, Cube3 = Cube3 } }
   _G.stonehearth_ace = ace and {} or nil
   _G.radiant = {
      class = _G.class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = noop },
      util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end },
      resources = { get_mod_list = function() return ace and { 'radiant', 'stonehearth', 'stonehearth_ace' } or { 'radiant', 'stonehearth' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      events = { listen = function(o, e, a, b) if o == radiant then W.rl[#W.rl + 1] = { ev = e, run = function() if b then b(a) else a() end end } end return { destroy = noop } end,
                 trigger_async = function(_, ev) t('event ' .. ev) end },
      entities = {
         get_world_grid_location = function(e) return e.loc end,
         is_material = function(e, m) return m == 'animal_feed' and e.uri == FEED_URI end,   -- ACE's feed check (by material)
         create_entity = function(uri, opts) t('create ' .. uri); return { uri = uri } end,
         destroy_entity = function(e) t('destroy ' .. tostring(e.uri)) end,
      },
      terrain = {
         place_entity_at_exact_location = function(e, loc)
            if loc == nil then error('No matching overload found, candidates: place_entity_at_exact_location(Entity, Point3)') end
            t('place ' .. e.uri .. ' ' .. tostring(loc)); W.dropped = loc
         end,
         find_placement_point = function(p, a, b) t('placement ' .. tostring(p) .. ' ' .. a .. ' ' .. b); return Point3(p.x, p.y, p.z) end,
      },
   }
   _G.require = function(name)
      if name == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return QUALITY end
      error('not stubbed: require ' .. name)
   end
end
local function build(opts)
   opts = opts or {}
   world(opts.cfg, opts.ace)
   -- in an ACE game the stock path loads ACE's override
   local src, name = SRC.stock, STOCK_FILE
   if opts.ace then src, name = SRC.ace, ACE_FILE end
   W.F = assert(loadstring((opts.prefix or '') .. src, '@' .. name))()
   W.stock_run = W.F.run
   radiant.mods = {
      require = function(p) if p == 'stonehearth_ace.lib.item_quality.item_quality_lib' then return QUALITY end return nil end,
      load_script = function(p)
         if p == STOCK_FILE or p == 'stonehearth:actions:shepherd:feed_pasture_adjacent' then return W.F end
         error('not stubbed load_script ' .. tostring(p))
      end,
   }
   _G.aoc, _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil, nil
   assert(loadstring(BUGFIX_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.rl) do if l.ev == 'radiant:required_loaded' then l.run() end end
   if opts.ace then
      W.rl = {}
      assert(loadstring(ACEMOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
      for _, l in ipairs(W.rl) do if l.ev == 'stonehearth_ace:server:required_loaded' then l.run() end end
   end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

local ORIGIN = Point3(100, 10, 200)
local function pasture(origin)
   local comp = { get_animal_feed_uri = function() return FEED_URI end, get_animal_feed_material = function() return 'animal_feed' end,
                  get_feed = function() return nil end,
                  set_feed = function(_, f) t('set_feed ' .. f.uri) end, get_size = function() return { x = 10, z = 8 } end,
                  get_center_point = function() return Point3(105, 10, 204) end }
   return { loc = origin, get_component = function(_, n) assert(n == 'stonehearth:shepherd_pasture'); return comp end }
end
local function feed(loc, uri) return { loc = loc, uri = uri or FEED_URI, get_uri = function(self) return self.uri end, get_component = function() return nil end } end
local AI = { execute = function(_, what) t('execute ' .. what) end, abort = function(_, why) t('abort ' .. why); error('ABORT', 0) end,
             unprotect_argument = function() t('unprotect') end }
local function run(fn, f, p)
   W.trace, W.dropped = {}, nil
   local ok, err = pcall(fn, setmetatable({}, W.F), AI, { id = 7 }, { pasture = p or pasture(ORIGIN), feed = f })
   return ok, table.concat(W.trace, ' | '), err
end
local CENTRE = Point3(105, 10, 204)

for _, ace in ipairs({ false, true }) do
   local game = ace and 'ACE' or 'stock'
   build({ ace = ace })                                       -- on by default
   expect(W.F.run ~= W.stock_run, game .. ': applied by default')
   build({ ace = ace, cfg = { ['mods.stonehearth_expanded_bugfix.pasture_feed_spot'] = false } })   -- off: the run as it is
   local S = W.F.run
   expect(S == W.stock_run, game .. ': off when set to false')
   build({ ace = ace, cfg = { ['mods.stonehearth_expanded_bugfix.pasture_feed_spot'] = true } })
   local M = W.F.run
   expect(M ~= W.stock_run, game .. ': patched')
   if ace then
      expect(has('pasture_feed_spot: NOT applied (FeedPastureAdjacent is not the stock one') and has('pasture_feed_spot_ace: on'), 'ACE: the stock part stood down, PATCH 55 applied')
   else
      expect(has('pasture_feed_spot: applied'), 'stock: applied')
   end
   -- 1
   math.randomseed(949)
   for i = 1, 2000 do
      local spot = Point3(ORIGIN.x + math.random(-1, 10), ORIGIN.y, ORIGIN.z + math.random(-1, 8))
      local ok1, t1 = run(S, feed(spot))
      local ok2, t2 = run(M, feed(spot))
      expect(ok1 and ok2 and t1 == t2, game .. ' 1: inside = stock (' .. i .. ')\n  stock:   ' .. t1 .. '\n  patched: ' .. t2)
   end
   expect(count('dropped feed outside') == 0, game .. ' 1: no log line')
   -- 2
   for _, spot in ipairs({ Point3(0, 5, 0), Point3(103, 11, 203), Point3(111, 10, 203) }) do
      local ok1, t1 = run(S, feed(spot))
      expect(ok1 and W.dropped == spot, game .. ' 2: stock drops it outside, at ' .. tostring(spot))
      local ok2, t2 = run(M, feed(spot))
      expect(ok2 and W.dropped == CENTRE and t2:find('placement (105,10,204) 0 2', 1, true), game .. ' 2: patched by the centre: ' .. t2)
      expect((t1:gsub(' %b()', '')) == (t2:gsub(' | placement %b() 0 2', ''):gsub(' %b()', '')), game .. ' 2: otherwise the same calls')
   end
   expect(count('dropped feed outside') == 1 and has('(1 times)'), game .. ' 2: one log line')
   -- 3
   local ok3 = run(S, feed(nil))
   expect(not ok3, game .. ' 3: stock throws on a feed with no location')
   local ok4 = run(M, feed(nil))
   expect(ok4 and W.dropped == CENTRE, game .. ' 3: patched drops by the centre')
   -- 4
   local okp, tp = run(M, feed(Point3(0, 5, 0)), pasture(nil))
   expect(okp and W.dropped == Point3(0, 5, 0), game .. ' 4: pasture not in the world: stock\'s spot')
   local ok5, t5 = run(S, feed(Point3(101, 10, 201), 'stonehearth:wrong'))
   local ok6, t6 = run(M, feed(Point3(101, 10, 201), 'stonehearth:wrong'))
   expect(not ok5 and not ok6 and t5 == t6 and t5:find('abort not carrying the correct type of feed', 1, true), game .. ' 4: wrong feed: abort as stock')
end
print('stock + ACE ok')
-- 5: moved files
build({ cfg = { ['mods.stonehearth_expanded_bugfix.pasture_feed_spot'] = true }, prefix = '\n' })
expect(has('pasture_feed_spot: NOT applied (FeedPastureAdjacent is not the stock one') and W.F.run == W.stock_run, '5: moved stock file')
build({ ace = true, cfg = { ['mods.stonehearth_expanded_bugfix.pasture_feed_spot'] = true }, prefix = '\n' })
expect(has('pasture_feed_spot_ace: NOT applied (FeedPastureAdjacent is not ACE 0.9.6.21b') and W.F.run == W.stock_run, '5: moved ACE file')
print('5 ok')
print('PASS')
