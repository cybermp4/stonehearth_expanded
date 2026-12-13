-- Offline test for stonehearth_expanded_ace PATCH 190 mining_tostring_cut (exact; OFF until its in-game verify run;
-- docs\lua_update_item26_round2.md section 7). Loads the REAL radiant/modules/log.lua (fake _host), the REAL stock
-- radiant.util.table_tostring (radiant/lib/util.lua:288-395, at its own lines), the REAL Workshop ACE 0.9.6.22 files
-- ace_mining_service.lua, ace_loot_table.lua, ace_mining_zone_component.lua, ace_dig_adjacent_action.lua (their functions
-- put into fake stock classes as ACE's mixin does) and the REAL stonehearth_expanded_ace_server.lua. A fake world digs
-- blocks: _mine_block -> mine_point (landmark or not, strength bonus) -> the mining service's roll_loot -> loot tables
-- (each_of / some_of entries, items, spawns, nested bags, a bag that holds itself: ACE's log:error line).
--  A. off by default / 0 / a bad value; on with 1 and 2; the other mod; one ACE file moved (that function left as ACE's, the
--     others patched); all moved; table_tostring not stock's at the load: stand-downs
--  B. for five log-level settings (all lines off; only the DEBUG line; all on; loot table on / mining off; mining on /
--     loot table off), every other category at the other level, 40 seeds x 25 digs each: ACE's functions and the
--     patched ones make the same calls (as a multiset: ACE's own pairs order over fresh tables differs run to run),
--     return the same loot / spawns, write the same log lines (category, level, text) and raise the same errors;
--     table_tostring runs only for written lines (0 times with all lines off; ACE: 2 per roll at least)
--  C. table_tostring replaced after the load: every line runs as ACE's (same calls, same count)
--  D. verify (2): the skipped pretty-prints are made (same count as ACE), 0 raised; loot whose pretty-print raises
--     (never in game: a userdata with a raising __tostring in a spawn's options): on (1) the dig goes on (outside the
--     argument), verify raises ACE's error; a level that changes after the load is counted
--  E. the once-a-minute line
--  F. the copies in the mod file are ACE's lines, line for line: only the header and the five guarded log lines differ,
--     and each guarded line holds ACE's line unchanged plus the same table_tostring arguments
-- Usage: luarun.exe <lua dll> mining_tostring_cut_test.lua <log.lua> <radiant lib/util.lua> <ACE dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
local LOG_PATH, UTIL_PATH, ACE_DIR, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local LOG_SRC, UTIL_SRC, MOD_SRC = read(LOG_PATH), read(UTIL_PATH), read(MOD_PATH)
local ACE_FILES = { ms = 'ace_mining_service.lua', lt = 'ace_loot_table.lua', mz = 'ace_mining_zone_component.lua',
                    da = 'ace_dig_adjacent_action.lua' }
local ACE_SRC = {}
for k, f in pairs(ACE_FILES) do ACE_SRC[k] = read(ACE_DIR .. '/monkey_patches/' .. f) end

-- mutations (each must FAIL the test)
local function mutate(src, from, to)
   local i, j = src:find(from, 1, true)
   assert(i, 'mutation anchor not found: ' .. from)
   return src:sub(1, i - 1) .. to .. src:sub(j + 1)
end
if MUTATION == 'write_inverted' then
   MOD_SRC = mutate(MOD_SRC, 'if MTC_WRITE[site] or radiant.util', 'if not MTC_WRITE[site] or radiant.util')
elseif MUTATION == 'no_tts_check' then
   MOD_SRC = mutate(MOD_SRC, 'if MTC_WRITE[site] or radiant.util.table_tostring ~= mtc_tts_stock then', 'if MTC_WRITE[site] then')
elseif MUTATION == 'wrong_loot_category' then
   MOD_SRC = mutate(MOD_SRC, "local MTC_CATEGORY = { 'stonehearth_ace.mining', 'stonehearth_ace.loot_table'",
         "local MTC_CATEGORY = { 'stonehearth_ace.mining', 'stonehearth_ace.mining'")
elseif MUTATION == 'logger_sub' then
   MOD_SRC = mutate(MOD_SRC, "mtc_ace_logger('loot_table')", "mtc_ace_logger('mining')")
elseif MUTATION == 'verify_no_reraise' then
   MOD_SRC = mutate(MOD_SRC, '            error(err, 0)\n', '')
elseif MUTATION == 'debug_as_detail' then
   MOD_SRC = mutate(MOD_SRC, "'DETAIL', 'DETAIL', 'DETAIL', 'DETAIL', 'DEBUG' }", "'DETAIL', 'DETAIL', 'DETAIL', 'DETAIL', 'DETAIL' }")
elseif MUTATION == 'copy_changed' then
   MOD_SRC = mutate(MOD_SRC, 'uris_interim[uri] = (uris_interim[uri] or 0) + uri.num_rolls', 'uris_interim[uri] = (uris_interim[uri] or 0) + 1')
elseif MUTATION == 'bonus_twice' then
   MOD_SRC = mutate(MOD_SRC, 'detail[quality] = (detail[quality] or 0) + quantity', 'detail[quality] = (detail[quality] or 0) + 2 * quantity')
elseif MUTATION ~= nil then
   error('unknown mutation ' .. MUTATION)
end

local getinfo = debug.getinfo
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
-- the game's loadstring drops the chunk name (see path_points_reuse_test); the real files get their names here
local LOADSTRING = loadstring
_G.loadstring = function(s)
   if type(s) == 'string' and s:sub(1, 1) == '\27' then return nil, 'Loading lua byte code not supported.' end
   return LOADSTRING(s)
end

local W = { level = 3, cat_levels = {}, lines = {}, trace = {}, modlog = {}, cfg = {}, now = 0, tts = { n = 0 } }
local function T(s) W.trace[#W.trace + 1] = s end
local fails = 0
local function expect(c, m) if not c then fails = fails + 1; error('FAILED: ' .. m, 2) end end
local function has(s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return true end end return false end

_G.__get_current_module_name = function(depth)   -- radiant/lib/env.lua's, line for line
   local info = getinfo(depth, 'S')
   if not info.source or info.source:sub(1, 1) ~= '@' then return nil end
   return info.source:match('@([^/\\]*)')
end
_G._host = { get_log_level = function(_, cat) local l = W.cat_levels[cat]; if l ~= nil then return l end return W.level end,
             log = function(_, cat, level, text) W.lines[#W.lines + 1] = cat .. '|' .. level .. '|' .. text end }

-- the stock table_tostring at its own lines, and a counting "stock" with the same span (the patch checks the span)
local function util_lines(first, last)
   local lines = {}
   for l in (UTIL_SRC .. '\n'):gmatch('(.-)\n') do lines[#lines + 1] = l end
   return table.concat(lines, '\n', first, last)
end
local TTS_BODY = util_lines(288, 395)
assert(TTS_BODY:find('^function util%.table_tostring%(tbl, space, not_clever, max_depth%)'), 'util.lua:288 is not table_tostring')
assert(TTS_BODY:find('\nend$'), 'util.lua:395 does not end table_tostring')
local REAL_TTS = assert(LOADSTRING(string.rep('\n', 287) .. 'local util = {}; ' .. TTS_BODY .. '\nreturn util', '@radiant/lib/util.lua'))().table_tostring
local function counting_tts(start_line)
   start_line = start_line or 288
   local src = string.rep('\n', start_line - 1) .. 'local REAL, C = ...; local util = {}; function util.table_tostring(tbl, space, not_clever, max_depth) C.n = C.n + 1; return REAL(tbl, space, not_clever, max_depth)'
         .. string.rep('\n', 395 - 288) .. 'end; return util'
   return assert(LOADSTRING(src, '@radiant/lib/util.lua'))(REAL_TTS, W.tts).table_tostring
end
assert(getinfo(REAL_TTS, 'S').linedefined == 288 and getinfo(REAL_TTS, 'S').lastlinedefined == 395, 'real tts span')

-- fake engine ------------------------------------------------------------------------------------------------------
local P3 = {}
P3.__index = P3
local function pt(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3) end
P3.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
P3.__add = function(a, b) return pt(a.x + b.x, a.y + b.y, a.z + b.z) end
P3.__sub = function(a, b) return pt(a.x - b.x, a.y - b.y, a.z - b.z) end
P3.__tostring = function(p) return string.format('(%d,%d,%d)', p.x, p.y, p.z) end
local Point3 = setmetatable({ unit_y = pt(0, 1, 0) }, { __call = function(_, x, y, z) return pt(x, y, z) end })
local function key(p) return p == nil and 'nil' or tostring(p) end
local function Cube3(p)
   T('Cube3 ' .. key(p))
   return { p = p, extruded = function(self, axis, a, b) T('extruded ' .. axis .. ' ' .. a .. ' ' .. b); return { ext = self.p } end }
end
local function Region3(c) T('Region3'); return { cube = c } end

-- canonical text of a value (sorted keys; entities by name; table addresses never)
local function canon(v, seen)
   local t = type(v)
   if t == 'number' then return string.format('%.17g', v) end
   if t == 'string' then return string.format('%q', v) end
   if t ~= 'table' then return t == 'nil' and 'nil' or (t == 'boolean' and tostring(v) or t) end
   if getmetatable(v) == P3 then return tostring(v) end
   if rawget(v, 'name') ~= nil and type(rawget(v, 'name')) == 'string' and rawget(v, 'is_entity') then return '<' .. v.name .. '>' end
   seen = seen or {}
   if seen[v] then return '<cycle>' end
   seen[v] = true
   local keys = {}
   for k in pairs(v) do keys[#keys + 1] = k end
   table.sort(keys, function(a, b) return canon(a) < canon(b) end)
   local out = {}
   for _, k in ipairs(keys) do out[#out + 1] = canon(k) .. '=' .. canon(v[k], seen) end
   seen[v] = nil
   return '{' .. table.concat(out, ',') .. '}'
end
local function lcg(seed)
   local s = seed % 2147483646 + 1
   return function(k) s = (s * 16807) % 2147483647; return s % k + 1 end
end
local function hash(str) local h = 7 for i = 1, #str do h = (h * 31 + str:byte(i)) % 1000003 end return h end

-- stock classes the ACE functions live in (radiant.mods.require and ACE's require give these same tables)
local MS, LT, MZ, DA = {}, {}, {}, {}
local LT_MT = { __index = LT }
setmetatable(LT, { __call = function(_, json, quality_override, filter_script, filter_args)
   T('LootTable ' .. json.name .. ' q' .. tostring(quality_override))
   W.made[json.name] = (W.made[json.name] or 0) + 1
   local made = W.made[json.name]
   local entries = {}
   for ei, e in ipairs(json.entries) do
      local entry = { num_rolls = e.num_rolls, roll_type = e.roll_type }
      local list = {}
      for ii, it in ipairs(e.items) do
         local n = 0
         local qkey = hash(json.name .. ':' .. made .. ':' .. ei .. ':' .. ii)
         list[ii] = { item_uri = it.uri, item_type = it.type, num_rolls = it.num_rolls, options = it.options,
                      quality_fn = function() n = n + 1; return (qkey + n) % 3 + 1 + (quality_override or 0) end }
      end
      if e.roll_type == 'each_of' then
         entry.items = {}
         for ii, it in ipairs(list) do entry.items['item_' .. ii] = it end
      else   -- some_of: a WeightedSet with its own random stream
         local r = lcg(hash(json.name .. ':' .. made .. ':' .. ei))
         entry.items = { choose_random = function() local k = r(#list + 1); return list[k] end }
      end
      entries[ei] = entry
   end
   return setmetatable({ _entries = entries, _filter_script = filter_script, _filter_args = filter_args }, LT_MT)
end })
-- At most 2 rolled items per roll_loot call: ACE keys uris_interim by fresh tables, and with 3+ keys Lua 5.1 orders
-- them by address (hashpointer mod 3), so ACE's own text and spawn order would differ from run to run; with 1-2 keys
-- (node size 1 or 2: one main position) the order is the insertion order.
local JSON = {
   stone = { name = 'stone', entries = {
      { num_rolls = 1, roll_type = 'each_of', items = { { uri = 'stonehearth:resources:stone:hunk_of_stone', type = 'item', num_rolls = 1 } } },
      { num_rolls = 1, roll_type = 'some_of', items = { { uri = 'stonehearth:resources:coal:lump_of_coal', type = 'item', num_rolls = 2 },
                                                         { uri = 'loot:bag:gems', type = 'bag', num_rolls = 1 },
                                                         { uri = 'stonehearth:critters:rabbit', type = 'spawn', num_rolls = 1, options = { hostile = false, count = 2 } } } } } },
   ore = { name = 'ore', entries = {
      { num_rolls = 1, roll_type = 'each_of', items = { { uri = 'stonehearth:resources:copper:ore', type = 'item', num_rolls = 3 },
                                                         { uri = '', type = 'item', num_rolls = 1 },
                                                         { uri = 'loot:bag:loop', type = 'bag', num_rolls = 1 } } } } },
   ['loot:bag:gems'] = { name = 'loot:bag:gems', entries = {
      { num_rolls = 2, roll_type = 'some_of', items = { { uri = 'stonehearth:gems:ruby', type = 'item', num_rolls = 1 },
                                                         { uri = 'stonehearth:gems:sapphire', type = 'item', num_rolls = 2 } } } } },
   ['loot:bag:loop'] = { name = 'loot:bag:loop', entries = {
      { num_rolls = 1, roll_type = 'each_of', items = { { uri = 'stonehearth:resources:silver:ore', type = 'item', num_rolls = 1 },
                                                         { uri = 'loot:bag:loop', type = 'bag', num_rolls = 1 } } } } },
}
local function deep_copy(v)
   if type(v) ~= 'table' then return v end   -- (D's userdata is kept as it is)
   local o = {}
   for k, x in pairs(v) do o[k] = deep_copy(x) end
   return o
end
function MS:_init_loot_tables()
   T('init loot tables')
   self._loot_tables = { stone = LT(JSON.stone), ore = LT(JSON.ore) }
end
function MS:mine_point(p) T('service mine_point ' .. key(p)) end
function MZ:get_unsupported()
   return { subtract_point = function(_, p) T('unsupported -' .. key(p)) end, add_point = function(_, p) T('unsupported +' .. key(p)) end }
end
function MZ:get_ladders_region()
   if not W.case.ladders then return nil end
   return { contains = function(_, p) T('ladders contains ' .. key(p)); return W.case.ladder_has end }
end
function MZ:_update_destination() T('update destination') end
function MZ:_get_working_region() return { empty = function() T('working empty?'); return W.case.unmined_empty end } end
function MZ:should_have_ladders() return W.case.want_ladders end
function MZ:should_build_ladder_at(b) T('build ladder at? ' .. key(b)); return W.case.build_ladder end
function MZ:create_ladder_handle(b, n) T('ladder handle ' .. key(b) .. ' ' .. key(n)) end
function DA:_release_blocks(zone) T('release ' .. zone.name) end
function DA:_get_quality_chances() return { 0.25, 0.5 } end

-- ACE's files, loaded under their engine names, their functions put into the stock classes (radiant.mixin)
local STUB = {}
local function ace_require(p)
   if p == 'stonehearth.services.server.mining.mining_service' then return MS end
   if p == 'stonehearth.lib.loot_table.loot_table' then return LT end
   if p == 'stonehearth.components.mining_zone.mining_zone_component' then return MZ end
   if p == 'stonehearth.lib.landmark.landmark_lib' then return W.landmark_lib end
   if p == 'stonehearth.lib.build_util' then return W.build_util end
   STUB[p] = STUB[p] or {}
   return STUB[p]
end
local ACE = {}
local FIELD = { ms = 'roll_loot', lt = 'roll_loot', mz = 'mine_point', da = '_mine_block' }
local CLS = { ms = MS, lt = LT, mz = MZ, da = DA }

local function world(opts)
   opts = opts or {}
   W.cfg, W.modlog, W.lines, W.trace = opts.cfg or {}, {}, {}, {}
   W.level, W.cat_levels = opts.level or 3, opts.cat_levels or {}
   W.tts.n = 0
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_ace = nil
   _G.class = function() return {} end
   W.landmark_lib = { get_loot_from_region = function(inter, types)
      T('landmark loot ' .. tostring(inter))
      return W.case.landmark_loot and deep_copy(W.case.landmark_loot) or nil end }
   W.build_util = { rotation_to_normal = function(r) T('rotation_to_normal ' .. r); return pt(0, 0, 1) end }
   _G._radiant = { om = { Entity = {} }, csg = { Point3 = Point3, Cube3 = Cube3, Region3 = Region3 },
                   math = { get_default_rng = function() return {} end } }
   local Log = assert(LOADSTRING(LOG_SRC, '@radiant/modules/log.lua'))()
   _G.radiant = {
      log = setmetatable({ write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end }, { __index = Log }),
      util = { table_tostring = opts.tts or counting_tts(),
               get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
      events = { listen = function(obj, ev, a, b)
                    if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() if b then b(a) else a() end end end
                    return { destroy = function() end } end,
                 trigger = function(e, ev, args) T('trigger ' .. ev .. ' ' .. key(args.location)) end },
      entities = {
         get_world_grid_location = function(e)
            if e == W.worker then return W.case.after and W.case.moved and pt(9, 9, 9) or W.case.worker_loc end
            return W.case.zone_loc end,
         turn_to_face = function(e, b) T('turn ' .. key(b)) end,
         get_work_player_id = function() return 'player_1' end,
         output_items = function(loot, loc, a, b, o) T('output ' .. canon(loot) .. ' at ' .. key(loc) .. ' ' .. a .. ' ' .. b .. ' ' .. canon(o)) end,
         destroy_entity = function(e) T('destroy ' .. e.name) end,
         get_facing = function() return 87 end,
      },
      math = { quantize = function(v, q) return math.floor(v / q + 0.5) * q end },
      terrain = {
         find_landmark_intersections = function(r) T('landmark?'); return W.case.landmark and { 1 } or {} end,
         remove_region_from_landmark = function(r, i) T('remove landmark ' .. i); return 'intersection' end,
         _landmarks = { { 'landmark', { types = 1 } } },
         get_block_kind_at = function(p) T('kind at ' .. key(p)); return W.case.kind end,
         contains = function(p) T('terrain contains ' .. key(p)); return W.case.terrain_has end,
         intersect_cube = function(c) return { empty = function() T('below empty?'); return W.case.below_empty end } end,
      },
      resources = { load_json = function(uri, cache) T('load_json ' .. uri); return JSON[uri] end },
      deep_copy = function(v) T('deep_copy'); return deep_copy(v) end,
      get_realtime = function() return W.now end,
      class = function() return {} end,
      mods = { require = function(p)
                  if p == 'stonehearth.services.server.mining.mining_service' then return MS end
                  if p == 'stonehearth.lib.loot_table.loot_table' then return LT end
                  if p == 'stonehearth.components.mining_zone.mining_zone_component' then return MZ end
                  if p == 'stonehearth.ai.actions.mining.dig_adjacent_action' then return DA end
                  if p == 'stonehearth.lib.landmark.landmark_lib' then return W.landmark_lib end
                  if p == 'stonehearth.lib.build_util' then return W.build_util end
                  return nil end,
               load_script = function(p) error('not stubbed ' .. tostring(p)) end },
   }
   _G.stonehearth = {
      town = { get_town = function(_, pid)
         if not W.case.town then return nil end
         return { get_town_bonus = function(_, name)
            if not W.case.bonus then return nil end
            return { should_double_roll_mining_loot = function() return W.case.double end } end } end },
   }
   -- ACE's files (fresh loggers each world: the level cache is per log.lua load)
   local real_require = require
   _G.require = ace_require
   for k, f in pairs(ACE_FILES) do
      local src = (opts.moved and opts.moved[k]) and ('\n' .. ACE_SRC[k]) or ACE_SRC[k]
      local Ace = assert(LOADSTRING(src, '@stonehearth_ace/monkey_patches/' .. f))()
      ACE[k] = Ace[FIELD[k]]
      CLS[k][FIELD[k]] = ACE[k]
   end
   _G.require = real_require
   -- the mod
   assert(LOADSTRING(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   if opts.before_apply then opts.before_apply() end
   W.required_loaded()
   W.MTC = stonehearth_expanded_ace._mining_tostring_cut
   W.ours = {}
   for k in pairs(FIELD) do W.ours[k] = CLS[k][FIELD[k]] end
end

-- one dig: a fresh world state from the case's seed, with ACE's functions or the patched ones
local function use(which) for k in pairs(FIELD) do CLS[k][FIELD[k]] = which[k] end end
local function make_case(seed)
   local r = lcg(seed)
   local c = { seed = seed }
   c.kind = ({ 'stone', 'ore', 'dirt', 'stone' })[r(4)]
   c.landmark = r(5) == 1
   if c.landmark then c.landmark_loot = (r(4) ~= 1) and { ['stonehearth:resources:gold:ore'] = { [r(3)] = r(4) } } or nil end
   c.town, c.bonus, c.double = r(4) ~= 1, r(3) ~= 1, r(2) == 1
   c.worker_loc, c.zone_loc = pt(r(9), 10, r(9)), pt(0, 0, 0)
   c.block = c.worker_loc + pt(1, r(3) - 2, 0)
   c.valid_before, c.valid_after, c.moved = r(12) ~= 1, r(12) ~= 1, r(12) == 1
   c.zone_has, c.terrain_has, c.below_empty = r(3) ~= 1, r(3) ~= 1, r(2) == 1
   c.ladders, c.ladder_has = r(2) == 1, r(2) == 1
   c.dest_empty, c.unmined_empty = r(4) == 1, r(2) == 1
   c.want_ladders, c.build_ladder = r(2) == 1, r(2) == 1
   return c
end
local function dig(which, c)
   W.case, W.trace, W.lines, W.made = c, {}, {}, {}
   c.after = false
   use(which)
   W.worker = { name = 'worker', is_entity = true }
   local zone_entity = { name = 'zone', is_entity = true }
   local zone_comp = setmetatable({ _entity = zone_entity, _max_reach_up = 3,
      _sv = { region = { get = function() return { contains = function(_, p) T('zone contains ' .. key(p)); return c.zone_has end } end } },
      _destination_component = { get_region = function() return { get = function() return { empty = function() return c.dest_empty end } end } end } },
      { __index = MZ })
   function zone_entity:is_valid() if c.after then return c.valid_after end return c.valid_before end
   function zone_entity:get_component(n) if n == 'stonehearth:mining_zone' then return zone_comp end end
   function zone_entity:get_player_id() return 'player_1' end
   stonehearth.mining = setmetatable({}, { __index = MS })   -- the service instance sees the class (as in game)
   local ai = { execute = function(_, name, args) T('execute ' .. name .. ' ' .. args.effect); c.after = true end }
   local da = setmetatable({}, { __index = DA })
   local before = W.tts.n
   local ok, res = pcall(DA._mine_block, da, ai, W.worker, zone_entity, c.block)
   local lines = {}
   for i, l in ipairs(W.lines) do lines[i] = l:gsub('table: [%w]+', 'table: ADDR') end
   table.sort(lines)
   local trace = {}
   for i, t in ipairs(W.trace) do trace[i] = t end
   table.sort(trace)
   -- an error raised inside a copy names the mod's file and line instead of ACE's (the text after it is the same)
   local err = not ok and tostring(res):gsub('table: [%w]+', 'table: ADDR'):gsub('^[^:]*%.lua:%d+: ', '<at>: ') or nil
   return { res = ok and canon(res) or ('error: ' .. err), trace = table.concat(trace, '\n'), lines = table.concat(lines, '\n'),
            tts = W.tts.n - before, nlines = #W.lines }
end

-- A ----------------------------------------------------------------------------------------------------------------
local ON = { ['mods.stonehearth.stonehearth_expanded_mining_tostring_cut'] = 1 }
local VERIFY = { ['mods.stonehearth.stonehearth_expanded_mining_tostring_cut'] = 2 }
local function patched_count() local n = 0 for k in pairs(FIELD) do if W.ours[k] ~= ACE[k] then n = n + 1 end end return n end
world()
expect(has('mining_tostring_cut: NOT applied (off'), 'A: off by default')
expect(patched_count() == 0, 'A: default: ACE\'s functions')
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_mining_tostring_cut'] = 0 } })
expect(has('mining_tostring_cut: NOT applied (off') and patched_count() == 0, 'A: 0 -> off')
world({ cfg = { ['mods.stonehearth.stonehearth_expanded_mining_tostring_cut'] = 'abc' } })
expect(has('mining_tostring_cut: NOT applied (off') and patched_count() == 0, 'A: a bad value -> the default (off)')
world({ cfg = ON })
expect(has('mining_tostring_cut: applied') and has('mining_tostring_cut: on (roll_loot (ace_mining_service.lua), roll_loot (ace_loot_table.lua), mine_point (ace_mining_zone_component.lua), _mine_block (ace_dig_adjacent_action.lua)'),
       'A: 1 -> applied to all four: ' .. table.concat(W.modlog, ' / '))
expect(patched_count() == 4 and W.MTC.mode == 1, 'A: 1 -> four patched')
world({ cfg = VERIFY })
expect(has('mining_tostring_cut: applied') and has('VERIFY: skipped pretty-prints made anyway') and W.MTC.mode == 2, 'A: 2 -> verify')
world({ cfg = ON, other_mod = true })
expect(has('mining_tostring_cut: NOT applied (another mod is installed)') and patched_count() == 0, 'A: the other mod')
world({ cfg = ON, moved = { lt = true } })
expect(has('mining_tostring_cut: applied') and has('left as they are: roll_loot (stonehearth_ace/monkey_patches/ace_loot_table.lua:232-358)'),
       'A: loot table moved -> left: ' .. table.concat(W.modlog, ' / '))
expect(patched_count() == 3 and W.ours.lt == ACE.lt, 'A: three patched, the loot table ACE\'s')
world({ cfg = ON, moved = { ms = true, lt = true, mz = true, da = true } })
expect(has('mining_tostring_cut: NOT applied (none of the four functions is ACE 0.9.6.22\'s') and patched_count() == 0, 'A: all moved')
world({ cfg = ON, tts = counting_tts(289) })
expect(has("mining_tostring_cut: NOT applied (radiant.util.table_tostring is not stock's") and patched_count() == 0, 'A: table_tostring not stock\'s')
world({ cfg = ON, before_apply = function() stonehearth.mining = setmetatable({ roll_loot = function() end }, { __index = MS }) end })
expect(has('the mining service instance does not see the class function'), 'A: an instance with its own roll_loot is reported')

-- B ----------------------------------------------------------------------------------------------------------------
local LEVELS = {
   { name = 'all lines off', mining = 3, loot = 3, written = 0 },
   { name = 'DEBUG only (mined block)', mining = 7, loot = 3 },
   { name = 'all on', mining = 8, loot = 9 },
   { name = 'loot table on, mining off', mining = 1, loot = 8 },
   { name = 'mining on, loot table off', mining = 9, loot = 7 },
}
local total_digs, total_ace_tts, total_our_tts, total_lines = 0, 0, 0, 0
local function compare(label, a, b)
   expect(a.res == b.res, label .. ': result\n ACE:  ' .. a.res .. '\n ours: ' .. b.res)
   expect(a.trace == b.trace, label .. ': calls\n ACE:\n' .. a.trace .. '\n ours:\n' .. b.trace)
   expect(a.lines == b.lines, label .. ': log lines\n ACE:\n' .. a.lines .. '\n ours:\n' .. b.lines)
end
for li, L in ipairs(LEVELS) do
   -- every other category gets the other level (a wrong category in the patch shows)
   local other = (L.mining >= 7 or L.loot >= 8) and 1 or 9
   world({ cfg = ON, level = other, cat_levels = { ['stonehearth_ace.mining'] = L.mining, ['stonehearth_ace.loot_table'] = L.loot } })
   expect(patched_count() == 4, 'B: patched (' .. L.name .. ')')
   local ace_tts, our_tts, lines = 0, 0, 0
   for seed = 1, 40 do
      for d = 1, 25 do
         local c = make_case(seed * 1000 + d + li * 100000)
         local a = dig(ACE, c)
         local b = dig(W.ours, c)
         compare(string.format('B %s seed %d dig %d', L.name, seed, d), a, b)
         ace_tts, our_tts, lines = ace_tts + a.tts, our_tts + b.tts, lines + b.nlines
         total_digs = total_digs + 1
      end
   end
   use(W.ours)
   if L.mining < 7 and L.loot < 8 then
      expect(our_tts == 0 and ace_tts > 1000, string.format('B %s: no pretty-print made (ours %d, ACE %d)', L.name, our_tts, ace_tts))
   elseif L.mining >= 8 and L.loot >= 8 then
      expect(our_tts == ace_tts, string.format('B %s: every pretty-print made (ours %d, ACE %d)', L.name, our_tts, ace_tts))
   else
      expect(our_tts > 0 and our_tts < ace_tts, string.format('B %s: only the written lines\' pretty-prints (ours %d, ACE %d)', L.name, our_tts, ace_tts))
   end
   expect(W.MTC.skipped > 0 or (L.mining >= 8 and L.loot >= 8), 'B: skips counted')
   total_ace_tts, total_our_tts, total_lines = total_ace_tts + ace_tts, total_our_tts + our_tts, total_lines + lines
end
expect(total_lines > 1000, 'B: log lines written in the "on" settings (' .. total_lines .. ')')

-- C: table_tostring replaced after the load -> every line as ACE's ----------------------------------------------
world({ cfg = ON })
local wrapped_calls = 0
local stock_tts = radiant.util.table_tostring
radiant.util.table_tostring = function(...) wrapped_calls = wrapped_calls + 1; return stock_tts(...) end
for d = 1, 200 do
   local c = make_case(777000 + d)
   local before = wrapped_calls
   local a = dig(ACE, c)
   local ace_n = wrapped_calls - before
   before = wrapped_calls
   local b = dig(W.ours, c)
   compare('C dig ' .. d, a, b)
   expect(wrapped_calls - before == ace_n, 'C: the replaced table_tostring is called as ACE calls it')
end
use(W.ours)
expect(W.MTC.skipped == 0 and W.MTC.written > 0, 'C: nothing skipped')

-- D: verify ------------------------------------------------------------------------------------------------------
world({ cfg = VERIFY })
local ace_n, our_n = 0, 0
for d = 1, 300 do
   local c = make_case(888000 + d)
   local a = dig(ACE, c)
   local b = dig(W.ours, c)
   compare('D dig ' .. d, a, b)
   ace_n, our_n = ace_n + a.tts, our_n + b.tts
end
use(W.ours)
expect(ace_n == our_n and W.MTC.evaluated == our_n and W.MTC.raised == 0 and W.MTC.level_changed == 0,
       string.format('D: verify makes every pretty-print (ACE %d, ours %d, evaluated %d, raised %d)', ace_n, our_n, W.MTC.evaluated, W.MTC.raised))
-- loot whose pretty-print raises (never in game): a spawn whose options hold a value with a raising __tostring
local RAISER = newproxy(true)
getmetatable(RAISER).__tostring = function() error('tostring raised') end
local raise_json = { name = 'raise', entries = { { num_rolls = 1, roll_type = 'each_of', items = {
   { uri = 'stonehearth:critters:bat', type = 'spawn', num_rolls = 1, options = { odd = RAISER } } } } } }
local function raising_case() local c = make_case(4242); c.kind, c.landmark, c.valid_before, c.valid_after, c.moved = 'raise', false, true, true, false; return c end
local old_init = MS._init_loot_tables
MS._init_loot_tables = function(self) self._loot_tables = { raise = LT(raise_json) } end
local a = dig(ACE, raising_case())
local b = dig(W.ours, raising_case())
expect(a.res:find('tostring raised', 1, true), 'D: ACE raises on such loot: ' .. a.res)
expect(b.res == a.res, 'D: verify raises ACE\'s error\n ACE:  ' .. a.res .. '\n ours: ' .. b.res)
use(W.ours)
expect(W.MTC.raised == 1 and has('mining_tostring_cut: VERIFY: a skipped pretty-print (line 2) raised'), 'D: the raise is counted and logged')
world({ cfg = ON })
local b1 = dig(W.ours, raising_case())
expect(not b1.res:find('error', 1, true), 'D: on (1) skips it and the dig goes on (outside the argument): ' .. b1.res)
MS._init_loot_tables = old_init
-- a level that changes after the load (is_enabled answering otherwise) is counted in verify
world({ cfg = VERIFY })
local Log = getmetatable(radiant.log).__index
local old_is_enabled = Log.is_enabled
Log.is_enabled = function() return true end
dig(W.ours, make_case(99))
Log.is_enabled = old_is_enabled
use(W.ours)
expect(W.MTC.level_changed > 0 and has('mining_tostring_cut: VERIFY: the level of stonehearth_ace.'), 'D: a level change is counted')

-- E: the once-a-minute line --------------------------------------------------------------------------------------
world({ cfg = ON })
W.now = 0
dig(W.ours, make_case(5))
W.now = 120
dig(W.ours, make_case(6))
use(W.ours)
expect(has('mining_tostring_cut: patched code is running'), 'E: running line')
expect(has('mining_tostring_cut: ') and has('loot pretty-prints skipped (service roll'), 'E: the counter line: ' .. table.concat(W.modlog, ' / '))

-- F: the copies are ACE's lines ----------------------------------------------------------------------------------
local function split(s) local t = {} for l in (s .. '\n'):gmatch('(.-)\n') do t[#t + 1] = l end return t end
local function strip(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end
local MOD_LINES = split(MOD_SRC)
local guarded_total = 0
for k, f in pairs(ACE_FILES) do
   local first, last
   local b, e
   for i, l in ipairs(MOD_LINES) do
      local kk, ff, a1, a2 = l:match('^%s*%-%- %[mining_tostring_cut copy (%a+) = ([%w_%.]+):(%d+)%-(%d+)%]$')
      if kk == k then b, first, last = i, tonumber(a1), tonumber(a2); expect(ff == f, 'F: ' .. k .. ' marker file') end
      if l:match('^%s*%-%- %[end copy ' .. k .. '%]$') then e = i end
   end
   expect(b and e and e > b, 'F: markers for ' .. k)
   local ace_lines = split(ACE_SRC[k])
   local copy = {}
   for i = b + 1, e - 1 do copy[#copy + 1] = MOD_LINES[i] end
   expect(#copy == last - first + 1, string.format('F: %s: %d lines, ACE %d', k, #copy, last - first + 1))
   -- the header: same parameters, self first
   local ace_params = ace_lines[first]:match('^function [%w_]+:[%w_]+%((.-)%)$')
   local our_params = copy[1]:match('^%s*local function ace_' .. k .. '_[%w_]+%((.-)%)$')
   expect(ace_params and our_params == 'self, ' .. ace_params, 'F: ' .. k .. ' header: ' .. copy[1])
   for i = 2, #copy do
      local ace = strip(ace_lines[first + i - 1])
      local ours = strip(copy[i])
      if ours ~= ace then
         local site, body, rest = ours:match('^if mtc_ace_line%((%d)%) then (.-) else mtc_skipped%(%d, (.-)%) end$')
         expect(site and body == ace, string.format('F: %s line %d differs from ACE (%s:%d):\n ACE:  %s\n ours: %s', k, i, f, first + i - 1, ace, ours))
         local args = {}
         for x in ace:gmatch('radiant%.util%.table_tostring%(([%w_]+)%)') do args[#args + 1] = x end
         expect(rest == table.concat(args, ', ') and ours:find('mtc_skipped%(' .. site .. ','), 'F: ' .. k .. ' line ' .. i .. ': skipped arguments')
         expect(ace:find('^log:detail%(') or ace:find('^log:debug%('), 'F: only log lines are guarded')
         guarded_total = guarded_total + 1
      end
   end
end
expect(guarded_total == 5, 'F: five guarded lines (' .. guarded_total .. ')')
-- every table_tostring call in ACE's four functions is in a guarded line
local ace_calls = 0
for k in pairs(ACE_FILES) do
   local ace_lines = split(ACE_SRC[k])
   for _, l in ipairs(ace_lines) do if l:find('table_tostring', 1, true) and not l:find('^%s*%-%-') then ace_calls = ace_calls + 1 end end
end
expect(ace_calls == 5, 'F: ACE\'s files call table_tostring on 5 lines (' .. ace_calls .. ')')

print(string.format('PASS (%d digs compared in B over 5 log settings; table_tostring calls ACE %d, ours %d; %d log lines matched)',
      total_digs, total_ace_tts, total_our_tts, total_lines))
