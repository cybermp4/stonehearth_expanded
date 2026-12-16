-- Offline test for stonehearth_expanded_bugfix_client.lua roof_entry_release (the other mod (0.99.2) comparison the twin), on the real
-- building_vision_service.lua loaded under its real name: our baked copy (patches\smod, the one the game runs) and stock
-- 1.1.0.949's. BuildingVisionService:renderer_changed calls _roof_renderer_changed for a roof widget, which stores a new
-- VisibilityEntry (one visibility override handle of the render entity) in self.roofs[id] without destroying the entry
-- already there; renderer_destroyed destroys only the newest. Three renderer changes of one roof widget and its
-- destruction: switch off = the service as it is (two handles left alive), default = none left, two released; the
-- entry in place after each change is the newest (the same as the service's). ACE / the other mod installed: applies (neither
-- touches this file); a changed file: NOT applied. With the other mod (best-of; stand-ins of our own in chunks named like the other mod's
-- files): the other mod's fix (v343_roof_visibility.lua) in _roof_renderer_changed or renderer_destroyed -> NOT applied;
-- the other mod's xray_fallback pass-through (an opt-in the other mod feature) in the slot before ours or put over ours after it -> ours
-- applies and the leak is fixed in both orders (night run 5: the other mod's client first, ours stood down for it); a function
-- from another file of the other mod -> NOT applied.
-- Usage: luarun.exe <lua dll> stock_other0992_client_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_client.lua>
--        <baked building_vision_service.lua> [mutation]
--   mutation keep_old: the old entry is not destroyed; xray_any: ours stands down for the xray pass-through too; v343_any:
--   The other mod's fix not told apart from another function of the other mod (each must FAIL)
local K, MOD_PATH, BAKED_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local VISION_FILE = 'services/client/building_vision/building_vision_service.lua'
local SRC = { stock = read(K .. '/' .. VISION_FILE), baked = read(BAKED_PATH) }
local MOD_SRC = read(MOD_PATH)
if MUTATION == 'keep_old' then
   local from = '         pcall(old.destroy, old)'
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply')
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. '         local _ = old' .. MOD_SRC:sub(e + 1)
elseif MUTATION == 'xray_any' or MUTATION == 'v343_any' then
   local from = MUTATION == 'xray_any' and "local over_xray = PAIRS.holds(prev, 'xray_fallback.lua')"
         or "if PAIRS.holds(prev, 'v343_roof_visibility.lua') or PAIRS.holds(BVS.renderer_destroyed, 'v343_roof_visibility.lua') then"
   local to = MUTATION == 'xray_any' and 'local over_xray = false' or 'if false then'
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply')
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
elseif MUTATION then error('unknown mutation ' .. tostring(MUTATION)) end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) else print('ok: ' .. m) end end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local LOGGER = setmetatable({}, { __index = function() return function(self) return self end end })

local W
-- opts: kind ('baked' | 'stock'), config, other mod, ace, moved; standin / standin_destroyed (a file of the other mod name: a pass-through
-- of our own in the slot before ours loads), after (a file of the other mod name: put over the slot after ours applied)
local function world(opts)
   opts = opts or {}
   W = { log = {}, config = opts.config or {}, listeners = {}, live = 0 }
   _G.stonehearth_expanded_bugfix_client, _G.aoc, _G.stonehearth_ace = nil, opts.other_mod and {} or nil, opts.ace and {} or nil
   _G.class = class
   _G.require = function(p) if p == 'lib.collections.avl_tree' then return function() return {} end end return {} end
   _G._radiant = {
      dm = { TraceCategories = {} }, csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end },
      client = { get_binding_system = function() return {} end },
      math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
   }
   _G.stonehearth = { constants = { building = { block_kinds = { BLOCK = 0, ROOF = 1, WALL_N = 2 } } }, building = { TEMP_BID_START = 1000000 } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return LOGGER end,
              write_ = function(cat, _, text) if cat == 'stonehearth_expanded_bugfix' then W.log[#W.log + 1] = text end end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, fn = b and function(...) return b(a, ...) end or a } end },
      entities = {},
   }
   W.BVS = assert(loadstring((opts.moved and '\n' or '') .. SRC[opts.kind or 'baked'], '@stonehearth/' .. VISION_FILE))()
   local function standin(file, inner)                               -- a pass-through (ours) defined in a chunk named like a file of the other mod
      local make = assert(loadstring('local inner = ...\nreturn function(...) return inner(...) end', '@aoc/patches/' .. file))
      return make(inner)
   end
   if opts.standin then W.BVS._roof_renderer_changed = standin(opts.standin, W.BVS._roof_renderer_changed) end
   if opts.wrap then W.BVS._roof_renderer_changed = opts.wrap(W.BVS._roof_renderer_changed) end
   if opts.standin_destroyed then W.BVS.renderer_destroyed = standin(opts.standin_destroyed, W.BVS.renderer_destroyed) end
   radiant.mods = { require = function(p) if p == 'stonehearth.services.client.building_vision.building_vision_service' then return W.BVS end return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, l in ipairs(W.listeners) do if l.obj == radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
   if opts.after then W.BVS._roof_renderer_changed = standin(opts.after, W.BVS._roof_renderer_changed) end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- one roof widget: three renderer changes, then its renderer is destroyed
local function run(opts)
   world(opts)
   local svc = setmetatable({ roofs = {}, total_lookup = {}, _mode = 'normal', building_level_visibility_handles = {},
                              structure_visibility_handles = {}, terrain_cuts = {}, _bid_level_backmap = {} }, W.BVS)
   svc._stonehearth_expanded_roof_release = opts.baked_on            -- (initialize sets it in the game)
   svc._update_bid_level = function() end                           -- (the level / terrain-cut bookkeeping: not under test)
   svc._update_terrain_cut = function() end
   local roof = { get_id = function() return 77 end, get_uri = function() return 'stonehearth:build2:entities:roof_widget' end,
                  get = function() return { get_data = function() return { get_bid = function() return 5 end } end } end }
   local newest_ok = true
   for i = 1, 3 do
      local handle = { alive = true, set_visible = function() end }
      function handle:destroy() if self.alive then self.alive = false; W.live = W.live - 1 end end
      local render_entity = { get_visibility_override_handle = function() W.live = W.live + 1; return handle end }
      svc:renderer_changed(render_entity, roof, {})
      newest_ok = newest_ok and svc.roofs[77] ~= nil and svc.roofs[77]._visibility_handle == handle
   end
   local live_before = W.live
   svc:renderer_destroyed(5, 77)
   local c = rawget(stonehearth_expanded_bugfix_client, '_roof_entry_release')
   return { live_before = live_before, live = W.live, newest_ok = newest_ok, released = c and c.released or 0, gone = svc.roofs[77] == nil }
end
for _, kind in ipairs({ 'baked', 'stock' }) do
   local S, F = run({ kind = kind, config = { ['mods.stonehearth_expanded_bugfix.roof_entry_release'] = false } }), run({ kind = kind })
   expect(S.live_before == 3 and S.live == 2 and S.newest_ok and S.gone, kind .. ': off: two old handles stay alive after the widget is gone (' .. S.live .. ')')
   expect(F.live_before == 1 and F.live == 0 and F.newest_ok and F.gone and F.released == 2,
          kind .. ': default: one handle at a time, none left, two released (' .. F.live .. ', released ' .. F.released .. ')')
   expect(has('roof_entry_release: on') and has('roof_entry_release: applied') and has('roof_entry_release: patched code is running'), kind .. ': default: applied, logged')
end
world({ config = { ['mods.stonehearth_expanded_bugfix.roof_entry_release'] = 'off' } })
expect(has('roof_entry_release: NOT applied (off (mods.stonehearth_expanded_bugfix.roof_entry_release = false; default true)'), 'off when set "off"')
world({ moved = true })
expect(has('roof_entry_release: NOT applied (BuildingVisionService:_roof_renderer_changed is not the stock one or our baked one'), 'stands down on moved code')
world({ other_mod = true, standin = 'v343_roof_visibility.lua' })
expect(has('roof_entry_release: NOT applied (another mod\'s fix of this bug holds'), 'stands down when the other mod\'s fix holds the slot')
world({ other_mod = true, standin_destroyed = 'v343_roof_visibility.lua' })
expect(has('roof_entry_release: NOT applied (another mod\'s fix of this bug holds'), 'stands down when the other mod\'s fix holds renderer_destroyed')
world({ other_mod = true, standin = 'v1999_other.lua' })
expect(has('roof_entry_release: NOT applied (another function of the other mod holds'), 'stands down when a function from another file of the other mod holds the slot')
for _, kind in ipairs({ 'baked', 'stock' }) do
   local X1 = run({ kind = kind, other_mod = true, standin = 'xray_fallback.lua' })              -- The other mod's client first
   expect(has('roof_entry_release: applied') and has('over another mod\'s xray_fallback pass-through') and X1.live == 0 and X1.released == 2 and X1.newest_ok,
          kind .. ': the other mod\'s xray_fallback in the slot first: ours goes over it, the leak fixed (' .. X1.live .. ', released ' .. X1.released .. ')')
   local X2 = run({ kind = kind, other_mod = true, after = 'xray_fallback.lua' })                -- ours first, the other mod's pass-through over it
   expect(has('roof_entry_release: applied') and X2.live == 0 and X2.released == 2 and X2.newest_ok,
          kind .. ': ours first, the other mod\'s xray_fallback over it: the leak fixed (' .. X2.live .. ', released ' .. X2.released .. ')')
end
world({ other_mod = true, standin = 'xray_fallback.lua', moved = true })
expect(has('roof_entry_release: NOT applied (another mod\'s xray_fallback holds BuildingVisionService:_roof_renderer_changed and renderer_destroyed is not'),
       'over the other mod\'s xray_fallback: stands down on a moved file under it')
-- the same fix inside the baked file (1.1.3): runs under any wrapper that calls the service's function, such as the user's
-- Building Expansion (cy_building_vision_client.lua), where the mod's half above stands down
assert(SRC.baked:find("self._stonehearth_expanded_roof_release = stonehearth_expanded_switch('mods.stonehearth_expanded_bugfix.roof_entry_release', true)", 1, true),
       'the baked file reads its switch in initialize')
local function pass_through(inner)
   return assert(loadstring('local inner = ...\nreturn function(...) return inner(...) end', '@cy_build_expansion/scripts/cy_building_vision_client.lua'))(inner)
end
for _, on in ipairs({ true, false }) do
   local B = run({ kind = 'baked', wrap = pass_through, baked_on = on })
   expect(has('roof_entry_release: NOT applied') and B.released == 0 and B.newest_ok and B.gone and B.live == (on and 0 or 2),
          'baked half under Building Expansion\'s wrapper, switch ' .. tostring(on) .. ': ' .. B.live .. ' old handles left')
end
local D = run({ kind = 'baked', baked_on = true })
expect(D.live == 0 and D.released == 2 and D.newest_ok, 'both halves on: the mod\'s half releases first, the baked one finds nothing left to do')

local A = run({ other_mod = true, ace = true })
expect(has('roof_entry_release: applied') and A.live == 0, 'applies with ACE and the other mod installed (neither touches this file)')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
