-- Offline test for stonehearth_expanded_aifix reconsider_probe (diagnostic, logging only; shared note filter_cache_cb_plan.md).
--  A. off by default: nothing wrapped
--  B. on: wrapped at the first game loop after game_loaded (on the service instance); the original runs first with the
--     same arguments and its return values pass through; a tick with >= 200 reconsiders logs one wave line with the top
--     reasons (digits folded); the minute line counts reasons and entity kinds and carries the game clock
--  C. a counting error (an entity whose get_component raises) is caught: the caller sees the original's result
-- Usage: luarun.exe <lua dll> reconsider_probe_test.lua <stonehearth_expanded_aifix_server.lua>
local MOD_PATH = arg[1]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = {}
local function expect(c, m) if not c then fails[#fails + 1] = m; print('FAIL ' .. m) end end
local W = {}
local function ent(id, comps, raises)
   local e = { id = id, comps = comps or {} }
   function e:is_valid() return true end
   function e:get_component(n) if raises then error('get_component failed (test)') end return self.comps[n] end
   return e
end
local function setup(cfg)
   W.log, W.gl, W.lo, W.calls, W.now, W.real = {}, {}, {}, {}, 1000, 0
   local svc = {}
   function svc:reconsider_entity(entity, reason, parent) W.calls[#W.calls + 1] = { entity, reason, parent }; return 'r1', 'r2' end
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, d) local v = cfg[k:gsub('^mods%.stonehearth_expanded_aifix%.', '')]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end,
                 listen_once = function(obj, ev, fn) if ev == 'radiant:game_loaded' then W.gl[#W.gl + 1] = fn end end },
      on_game_loop_once = function(_, fn) W.lo[#W.lo + 1] = fn end,
      get_realtime = function() return W.real end,
      gamestate = { now = function() return W.now end },
      mods = { require = function(n) error('not stubbed ' .. n) end, load_script = function(p) error('not stubbed ' .. p) end },
   }
   _G.stonehearth = { ai = svc, calendar = { get_time_and_date = function() return { day = 3, hour = 6, minute = 5 } end } }
   _G.stonehearth_expanded_aifix = nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua'))()
   W.required_loaded()
   return svc
end
function W.game_loaded() local l = W.gl; W.gl = {}; for _, fn in ipairs(l) do pcall(fn) end end
function W.loop_once() local l = W.lo; W.lo = {}; for _, fn in ipairs(l) do pcall(fn) end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end

-- A
do
   local svc = setup({})
   local stock = svc.reconsider_entity
   expect(has('reconsider_probe: NOT applied (off (diagnostic, opt-in: mods.stonehearth_expanded_aifix.reconsider_probe = true))'), 'A: off by default')
   W.game_loaded(); W.loop_once()
   expect(svc.reconsider_entity == stock, 'A: nothing wrapped')
end
print('A ok')

-- B
do
   local svc = setup({ reconsider_probe = true })
   expect(has('reconsider_probe: applied'), 'B: applied, waits for game_loaded')
   local stock = svc.reconsider_entity
   W.game_loaded()
   expect(svc.reconsider_entity == stock, 'B: not wrapped before the first game loop')
   W.loop_once()
   expect(svc.reconsider_entity ~= stock and has('reconsider_probe: counting stonehearth.ai:reconsider_entity (day 3 06:05)'), 'B: wrapped on the instance')
   local item = ent(7, { ['stonehearth:item'] = {} })
   local a, b = stonehearth.ai:reconsider_entity(item, 'added to storage 1234', true)
   expect(a == 'r1' and b == 'r2' and #W.calls == 1 and W.calls[1][1] == item and W.calls[1][2] == 'added to storage 1234' and W.calls[1][3] == true, 'B: original called with the same arguments, results passed')
   for i = 1, 249 do stonehearth.ai:reconsider_entity(ent(100 + i, { ['stonehearth:job'] = {} }), 'buff ' .. i .. ' changed') end
   expect(#W.calls == 250, 'B: every call reaches the original')
   W.now = 1050                                                   -- next tick closes the wave
   W.real = 61
   stonehearth.ai:reconsider_entity(ent(999, { ['stonehearth:storage'] = {} }), 'storage changed')
   local wave = has('reconsider_probe: wave of 250 reconsiders in one game tick (day 3 06:05)')
   expect(wave and wave:find('buff # changed 249', 1, true) and wave:find('added to storage # 1', 1, true), 'B: wave line with folded reasons: ' .. tostring(wave))
   local m = has('reconsider_probe minute 1 (day 3 06:05): 251 reconsiders')
   expect(m and m:find('citizen 249', 1, true) and m:find('item 1', 1, true) and m:find('storage 1', 1, true) and m:find('1 waves of >= 200', 1, true), 'B: minute line: ' .. tostring(m))
end
print('B ok')

-- C
do
   setup({ reconsider_probe = true })
   W.game_loaded(); W.loop_once()
   local ok, a = pcall(stonehearth.ai.reconsider_entity, stonehearth.ai, ent(5, {}, true), 'x')
   expect(ok and a == 'r1' and #W.calls == 1 and has('reconsider_probe: probe error (game unaffected)'), 'C: counting error caught, result passed')
end
print('C ok')

if #fails == 0 then print('PASS') else print('FAILED ' .. #fails) end
