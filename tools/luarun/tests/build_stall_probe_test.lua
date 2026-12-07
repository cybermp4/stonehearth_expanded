-- Offline test for stonehearth_expanded_buildfix build_stall_probe (LOGGING ONLY, off by default; docs\build_stall_ladders.md,
-- plan items 31 / 32): stand-ins for the building service, a building's plan (plan.lua:5-10, 88-90), a chunk stage
-- (new_chunk_node.lua:9-16: _chunks with chunk_entity), a chunk component (chunk.lua:47-62 _sv fields, _permits =
-- chunk_permits.lua:7-13, _material_counts, _dst), a mining stage (new_mining_node.lua:7-12: _mining_zones), the ladder
-- manager's builders (ladder_builder.lua _sv: base, category, ladder_handles, user_extension_handle,
-- user_requested_removal, _build_mode) and the terrain queries. Every stand-in the probe reads is behind a proxy that
-- throws on a write, so a probe that changed anything would log "could not read" (checked: none).
--  1. off by default: no timer, no probe;
--  2. on: one timer on the game state clock (stops while paused), every 60 s;
--  3. a chunk stage with one block left above its allowed band and no permit: first report after 5 unchanged checks,
--     with the chunk's numbers; again 30 checks later, not in between;
--  4. a stage that makes progress every check is never reported;
--  5. a paused plan is never reported;
--  6. a mining stage with one block left: reported with the zone's numbers;
--  7. a ladder in teardown at the same height: reported once per height (base, category, requests, removal, what is
--     under the base: air or building scaffolding); a finished ladder in build mode is not;
--  8. one census line every 30 checks;
--  9. a building whose components throw: one log line, the others are still reported.
-- Usage: luarun.exe <lua dll> build_stall_probe_test.lua <stonehearth_expanded_buildfix_server.lua> [mutation]
--   mutations (each must FAIL): default_on, rt, no_reset, ladder_every_check, no_repeat
local MOD, MUTATION = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local MSRC = read(MOD)
local MUT = {
   default_on = { "config('build_stall_probe', false)", "config('build_stall_probe', true)" },
   rt = { "radiant.gamestate.set_interval('stonehearth_expanded_buildfix build stall probe'", "radiant.set_realtime_interval('stonehearth_expanded_buildfix build stall probe'" },
   no_reset = { "      if not seen or seen.sig ~= sig then\n         seen_buildings[id] = { sig = sig, same = 0 }", "      if not seen then\n         seen_buildings[id] = { sig = sig, same = 0 }" },
   ladder_every_check = { "      if seen.same ~= PROBE_STALL_CHECKS then", "      if seen.same < PROBE_STALL_CHECKS then" },
   no_repeat = { "      if over < 0 or over % PROBE_REPEAT_CHECKS ~= 0 then", "      if over ~= 0 then" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   MSRC, n = MSRC:gsub(m[1]:gsub('%p', '%%%0'), (m[2]:gsub('%%', '%%%%')))
   assert(n == 1, 'mutation did not apply: ' .. MUTATION)
end

local function expect(c, m) if not c then error('FAILED: ' .. m, 2) end end

-- Point3 / Cube3 / Region3 stand-ins (max exclusive, as the engine's cubes)
local P3MT = {}
P3MT.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P3MT) end
local CMT = {}
CMT.__index = CMT
CMT.__tostring = function(c) return tostring(c.min) .. '-' .. tostring(c.max) end
local function C3(a, b) return setmetatable({ min = a, max = b }, CMT) end
function CMT:translated(o) return C3(P3(self.min.x + o.x, self.min.y + o.y, self.min.z + o.z), P3(self.max.x + o.x, self.max.y + o.y, self.max.z + o.z)) end
local function vol(c) return math.max(0, c.max.x - c.min.x) * math.max(0, c.max.y - c.min.y) * math.max(0, c.max.z - c.min.z) end
local RMT = {}
RMT.__index = RMT
local function R(cubes) return setmetatable({ cubes = cubes or {} }, RMT) end
function RMT:get_area() local n = 0; for _, c in ipairs(self.cubes) do n = n + vol(c) end; return n end
function RMT:empty() return self:get_area() == 0 end
function RMT:each_cube() local i = 0; return function() i = i + 1; return self.cubes[i] end end
function RMT:get_bounds()
   local a, b
   for _, c in ipairs(self.cubes) do
      a = a and P3(math.min(a.x, c.min.x), math.min(a.y, c.min.y), math.min(a.z, c.min.z)) or c.min
      b = b and P3(math.max(b.x, c.max.x), math.max(b.y, c.max.y), math.max(b.z, c.max.z)) or c.max
   end
   return C3(a or P3(0, 0, 0), b or P3(0, 0, 0))
end
function RMT:intersect_cube(m)
   local out = {}
   for _, c in ipairs(self.cubes) do
      local x = C3(P3(math.max(c.min.x, m.min.x), math.max(c.min.y, m.min.y), math.max(c.min.z, m.min.z)),
                   P3(math.min(c.max.x, m.max.x), math.min(c.max.y, m.max.y), math.min(c.max.z, m.max.z)))
      if vol(x) > 0 then out[#out + 1] = x end
   end
   return R(out)
end
local function block(x, y, z) return C3(P3(x, y, z), P3(x + 1, y + 1, z + 1)) end
local function boxed(r) return { get = function() return r end } end

-- read-only proxy: reads pass, any write throws
local writes = 0
local function ro(t)
   return setmetatable({}, { __index = t, __newindex = function(_, k) writes = writes + 1; error('the probe wrote ' .. tostring(k)) end })
end

local function entity(id, comps, extra)
   local e = { id = id, comps = comps or {}, valid = true, uri = extra and extra.uri or 'test:entity', loc = extra and extra.loc }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   function e:get_uri() return self.uri end
   function e:get_component(n) return self.comps[n] end
   function e:add_component(n) return self.comps[n] end
   return e
end
local function dst(region, reserved, adjacent)
   return { get_region = function() return boxed(region) end, get_reserved = function() return boxed(reserved or R()) end,
            get_adjacent = function() return boxed(adjacent or R()) end }
end

local function world(opts)
   opts = opts or {}
   local W = { log = {}, cfg = opts.cfg or {}, buildings = {}, builders = {}, under = {}, blocked = {}, standable = {} }
   W.order = {}
   _G.radiant = {
      log = { create_logger = function() local lg = {}; local f = function() return lg end; lg.info, lg.debug = f, f; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(key, d) local v = W.cfg[(key:gsub('^mods%.stonehearth_expanded_buildfix%.', ''))]; if v == nil then return d end return v end },
      events = { listen = function(o, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 listen_once = function() end },
      gamestate = { set_interval = function(reason, ms, fn)
         if reason:find('build stall probe', 1, true) then W.gs = { reason = reason, ms = ms, fn = fn } end
         return { destroy = function() end }
      end },
      set_realtime_interval = function(reason, ms, fn)
         if reason:find('build stall probe', 1, true) then W.rt = { ms = ms, fn = fn } end
         return { destroy = function() end }
      end,
      set_realtime_timer = function() return { destroy = function() end } end,
      entities = { get_world_grid_location = function(e) return e.loc or P3(0, 0, 0) end,
                   get_player_id = function() return 'player_1' end },
      terrain = {
         get_entities_at_point = function(p) return W.under[tostring(p)] or {} end,
         is_blocked = function(p) return W.blocked[tostring(p)] == true end,
         is_standable = function(p) return W.standable[tostring(p)] == true end,
      },
      mods = { require = function() return nil end, load_script = function() return nil end },
   }
   _G._radiant = { csg = { Point3 = P3 } }
   local map = { each = function()
      local i = 0
      return function() i = i + 1; local id = W.order[i]; if id then return id, W.buildings[id] end end
   end }
   _G.stonehearth = {
      building = { get_buildings = function() return map end },
      build = { _sv = { ladder_manager = { _sv = { ladder_builders = W.builders } } } },
      calendar = { parse_duration = function() return 86400 end, get_elapsed_time = function() return 0 end },
      constants = {},
   }
   _G.stonehearth_expanded_buildfix = nil
   assert(loadstring(MSRC, '@stonehearth_expanded_buildfix_server.lua'))()
   stonehearth_expanded_buildfix.__saved_variables = { get_data = function() return {} end, mark_changed = function() end }
   W.required_loaded()
   function W.tick(n) for _ = 1, n or 1 do W.gs.fn() end end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end; return n end
   function W.has(s) return W.count(s) > 0 end
   function W.line(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end end
   -- a building whose active plan stage is `node`
   function W.building(id, node, paused)
      local psv = { _nodes = { [3] = node }, _current_active_node_id = 3, _paused = paused or false }
      local plan = ro({ _sv = ro(psv), get_active_node = function() return node end })
      W.buildings[id] = entity(id, { ['stonehearth:build2:building'] = ro({ get_plan = function() return plan end }) })
      W.order[#W.order + 1] = id
      return psv
   end
   return W
end

-- a chunk entity: `remaining` (Region3), band y min .. min + h - 1
local function chunk(id, remaining, band_min, band_h, loc)
   local sv = { _mode = 0, _remaining_l = remaining, _allowed_mask = C3(P3(-100, band_min, -100), P3(100, band_min + band_h, 100)),
                _wait_for_updates = false, _waiting_for_update = false, _last_bottom = band_min, _paused = false,
                _allow_unrestricted_building = false }
   local cc = { _sv = ro(sv), _permits = ro({ _workers = {}, _max_workers = 0, _released_permits = {} }),
                _material_counts = { ['wood resource'] = 0 }, _dst = dst(R(), R(), R()) }
   return entity(id, { ['stonehearth:build2:chunk'] = ro(cc) }, { loc = loc }), sv
end

-- 1: off by default
do
   local W = world()
   expect(W.gs == nil and W.rt == nil, '1: off by default: no timer')
   expect(stonehearth_expanded_buildfix._stall_probe == nil, '1: off by default: no probe')
   expect(W.has('build_stall_probe: NOT applied (off (logging only'), '1: the off line')
   print('1. off by default: no timer, no probe')
end

-- 2 + 3: a chunk stage with one block above its band
do
   local W = world({ cfg = { build_stall_probe = true } })
   expect(W.gs and W.gs.ms == 60000 and W.rt == nil, '2: one timer on the game state clock, every 60 s')
   expect(W.has('build_stall_probe: on (logging only'), '2: the on line')
   local e = chunk(500, R({ block(2, 6, 3) }), 0, 3, P3(10, 20, 30))
   W.building(100, ro({ _chunks = { a = { chunk_entity = e } } }))
   W.tick(5)
   expect(W.count('no progress for') == 0, '3: no report before 5 unchanged checks')
   W.tick(1)
   expect(W.count('no progress for') == 1, '3: one report after 5 unchanged checks, got ' .. W.count('no progress for'))
   local head = W.line('no progress for')
   expect(head:find('building 100 (player_1) plan stage 3 (chunks): no progress for 5 checks; 1 item(s), 1 block(s) left', 1, true), '3: head line: ' .. head)
   local l = W.line('build_stall_probe:   chunk 500')
   expect(l and l:find('1 left (y 6..6), 0 in the allowed band y 0..2', 1, true), '3: band numbers: ' .. tostring(l))
   expect(l:find('wait false/false last_bottom 0; paused false; permits 0 of 0 (0 released); dst 0 reserved 0 adjacent 0', 1, true), '3: flags / permits: ' .. l)
   expect(l:find('needs wood resource x0; boxes (12,26,33)-(13,27,34)', 1, true), '3: materials / boxes in world coordinates: ' .. l)
   W.tick(29)
   expect(W.count('no progress for') == 1, '3: no repeat within 30 checks')
   W.tick(1)
   expect(W.count('no progress for') == 2, '3: again 30 checks later')
   expect(W.has('no progress for 35 checks'), '3: the repeat counts the checks')
   expect(writes == 0 and not W.has('could not read'), '3: read only, no errors: ' .. table.concat(W.log, ' / '))
   -- 8: census line every 30 checks
   expect(W.count('build_stall_probe: 1 building(s), 1 with a running plan; 0 ladder builder(s)') == 1, '8: one census line after 36 checks')
   print('2-3. chunk stage stuck above its band: reported after 5 checks, again after 30; census every 30')
end

-- 4: progress every check; 5: paused
do
   local W = world({ cfg = { build_stall_probe = true } })
   local e, sv = chunk(501, R({ C3(P3(0, 0, 0), P3(10, 1, 1)) }), 0, 3)
   W.building(101, ro({ _chunks = { a = { chunk_entity = e } } }))
   local e2 = chunk(502, R({ block(0, 0, 0) }), 0, 3)
   W.building(102, ro({ _chunks = { a = { chunk_entity = e2 } } }), true)
   for i = 1, 9 do
      sv._remaining_l = R({ C3(P3(0, 0, 0), P3(10 - i, 1, 1)) })
      W.tick(1)
   end
   expect(W.count('no progress for') == 0, '4/5: progress each check, or paused: never reported')
   print('4-5. progress or a paused plan: no report')
end

-- 6: mining stage
do
   local W = world({ cfg = { build_stall_probe = true } })
   local zone = entity(7, {
      destination = dst(R({ block(1, 2, 3) }), R(), R({ block(1, 3, 4) })),
      ['stonehearth:mining_zone'] = ro({ _sv = ro({ region = boxed(R({ block(1, 2, 3), block(1, 1, 3), block(1, 0, 3) })), _ladder_handles = { {} } }) }),
   }, { loc = P3(100, 0, 0) })
   W.building(103, ro({ _mining_zones = { [7] = zone } }))
   W.tick(6)
   local l = W.line('build_stall_probe:   mining zone 7')
   expect(W.has('plan stage 3 (mining): no progress for 5 checks; 1 item(s), 1 block(s) left'), '6: head line')
   expect(l and l:find('1 to mine (zone 3); dst 1 reserved 0 adjacent 1; ladders 1; boxes (101,2,3)-(102,3,4)', 1, true), '6: zone line: ' .. tostring(l))
   print('6. mining stage with one block left: reported')
end

-- 7: ladders
do
   local W = world({ cfg = { build_stall_probe = true } })
   local function ladder_entity(height, desired)
      return entity(900, {
         vertical_pathing_region = { get_region = function() return boxed(R({ C3(P3(0, 0, 0), P3(1, height, 1)) })) end },
         ['stonehearth:ladder'] = { get_desired_height = function() return desired end },
      })
   end
   local stuck = { _build_mode = 'teardown', ladder = ladder_entity(3, 0), base = P3(5, 2, 5), category = 'common',
                   ladder_handles = {}, user_extension_handle = nil, user_requested_removal = '' }
   local done = { _build_mode = 'build', ladder = ladder_entity(4, 4), base = P3(9, 1, 9), category = 'building',
                  ladder_handles = { {} }, user_requested_removal = '' }
   local scaf = { _build_mode = 'teardown', ladder = ladder_entity(2, 0), base = P3(7, 3, 7), category = 'building',
                  ladder_handles = {}, user_requested_removal = 'player_1' }
   W.builders['5,2,5'] = ro({ _sv = ro(stuck) })
   W.builders['9,1,9'] = ro({ _sv = ro(done) })
   W.builders['7,3,7'] = ro({ _sv = ro(scaf) })
   W.under['(7,2,7)'] = { entity(1, {}, { uri = 'stonehearth:build2:entities:scaffolding' }) }
   W.standable['(7,3,7)'] = true
   W.tick(6)
   local l = W.line('ladder at base (5,2,5)')
   expect(l and l:find('(common; 0 request(s); removal asked by nobody): teardown, height 3 of 0, unchanged for 5 checks; base standable false; under the base: not blocked, no entities', 1, true), '7: ladder line: ' .. tostring(l))
   local l2 = W.line('ladder at base (7,3,7)')
   expect(l2 and l2:find('removal asked by player_1', 1, true) and l2:find('base standable true; under the base: not blocked, stonehearth:build2:entities:scaffolding', 1, true), '7: scaffolding under the base: ' .. tostring(l2))
   expect(not W.has('ladder at base (9,1,9)'), '7: a finished ladder in build mode is not reported')
   W.tick(20)
   expect(W.count('ladder at base (5,2,5)') == 1, '7: once per height, got ' .. W.count('ladder at base (5,2,5)'))
   stuck.ladder = ladder_entity(2, 0)                          -- one rung came down: a new height
   W.tick(6)
   expect(W.count('ladder at base (5,2,5)') == 2 and W.has('teardown, height 2 of 0'), '7: reported again at the new height')
   expect(writes == 0 and not W.has('could not read'), '7: read only, no errors')
   print('7. ladders left standing: reported once per height, with what is under the base')
end

-- 9: a building that throws
do
   local W = world({ cfg = { build_stall_probe = true } })
   W.buildings[104] = { get_component = function() error('boom') end }
   W.order[#W.order + 1] = 104
   local e = chunk(503, R({ block(0, 9, 0) }), 0, 3)
   W.building(105, ro({ _chunks = { a = { chunk_entity = e } } }))
   W.tick(12)
   expect(W.count('could not read a building (logged once)') == 1, '9: one error line')
   expect(W.has('building 105 (player_1)'), '9: the other building is still reported')
   expect(stonehearth_expanded_buildfix._stall_probe.errors == 12, '9: errors counted')
   print('9. a building that throws: one log line, the others still checked')
end
print('PASS')
