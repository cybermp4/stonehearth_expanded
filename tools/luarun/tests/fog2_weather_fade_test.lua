-- Offline test for fog2_weather_fade (base-game fix of a look, on by default, approved by the user 2026-12-12; RC 3): the
-- patched stock SkyRenderer (patches\smod\stonehearth\services\client\sky_renderer\sky_renderer_service.lua :4, :513,
-- :538) with our helper baked.lua. Stock _update_height_fog (:469-537) writes the new sky's second-layer target into
-- target_fog_values (:513) where target_fog2_values (:510, :515) is meant, so during a weather change heightFogParams2
-- fades toward 0 and the new sky's values come back in one step when the transition ends (:586-590).
--  A. the file: the same line count as stock, only lines 4, 513, 538 differ, every function head and end at stock's line,
--     _update_height_fog at 469-537 (debug.getinfo of the loaded chunk);
--  B. stock's and the patched file (each loaded as the game file, in a model of the game's sandbox: strict globals, no
--     debug.getupvalue), the real stock sky files (and ACE 0.9.6.23's with its class library), the service driven
--     through _update_time over weather transitions (2500 game seconds, as weather_render_service.lua:105) at several
--     times of day, one across midnight: stock's heightFogParams2 is (1 - t) * old sky, so it fades toward 0 and jumps at
--     the end; the patched one is (1 - t) * old sky + t * new sky every frame, ends on the new sky's value with no jump,
--     and moves monotonically from sunny to foggy and back; every other uniform (heightFogParams, heightFogColorMult, the
--     light) is the same as stock's every frame; a new sky without height_fog2: the same as stock; the ran line once
--     per transition;
--  C. the switch: false / 0 / "0" / "off" / "false" = stock (every uniform, every frame); the helper missing (require
--     throws, or returns nil as the game's require does, radiant/lib/env.lua:45-74) = stock; the slot lines on / off;
--  D. the pinned mod fix on this file: stonehearth_expanded_bugfix_client.lua sky_light_order (its same_span pin on
--     parse_sky_settings :142-175; the REAL file) applies over the patched file, and its fix still runs;
--  E. another function in the slot: left, logged;
--  F. mutations (each must FAIL): oldvar (the fix writes the old variable again), offrun (the switch-off branch runs the
--     fix), everyframe (ran every frame, not once per transition), nilguard (the require line without its nil guard).
-- Usage: luarun.exe <lua dll> fog2_weather_fade_test.lua <stock stonehearth dir> <patched sky_renderer_service.lua>
--        <baked.lua> <stonehearth_expanded_bugfix_client.lua> [<ACE stonehearth_ace dir> | ""] [mutation]
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local K, PATCHED_PATH, BAKED_PATH, BUGFIX_PATH, ACE_DIR, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
if ACE_DIR == '' then ACE_DIR = nil end
local SKY_FILE = 'services/client/sky_renderer/sky_renderer_service.lua'
local GAME_FILE = '@stonehearth/' .. SKY_FILE
local STOCK_SRC, PATCHED_SRC, BAKED_SRC, BUGFIX_SRC = L.read(K .. '/' .. SKY_FILE), L.read(PATCHED_PATH), L.read(BAKED_PATH), L.read(BUGFIX_PATH)
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
if MUTATION == 'oldvar' then
   PATCHED_SRC = mutate(PATCHED_SRC, "on('fog2_weather_fade') then target_fog2_values = self:_find_value(", "on('fog2_weather_fade') then target_fog_values = self:_find_value(")
elseif MUTATION == 'offrun' then
   PATCHED_SRC = mutate(PATCHED_SRC, ' end else target_fog_values = self:_find_value(seconds, height_fog2_params', ' end else target_fog2_values = self:_find_value(seconds, height_fog2_params')
elseif MUTATION == 'everyframe' then
   PATCHED_SRC = mutate(PATCHED_SRC, 'if not self._transition.stonehearth_expanded_fog2_ran then', 'if true then')
elseif MUTATION == 'nilguard' then
   PATCHED_SRC = mutate(PATCHED_SRC, "; stonehearth_expanded_baked_ok = stonehearth_expanded_baked_ok and type(stonehearth_expanded_baked) == 'table'", '')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local S_LINES, P_LINES = lines_of(STOCK_SRC), lines_of(PATCHED_SRC)
local SETTING = 'mods.stonehearth.stonehearth_expanded_fog2_weather_fade'

-- A: the file ---------------------------------------------------------------------------------------------------------------
do
   expect(#S_LINES == #P_LINES, 'A: same line count (' .. #S_LINES .. ' / ' .. #P_LINES .. ')')
   local differ = {}
   for i = 1, math.max(#S_LINES, #P_LINES) do
      if S_LINES[i] ~= P_LINES[i] then differ[#differ + 1] = i end
   end
   expect(table.concat(differ, ',') == '4,513,538', 'A: only lines 4, 513, 538 differ (' .. table.concat(differ, ',') .. ')')
   expect(S_LINES[4] == '' and S_LINES[538] == '', 'A: stock lines 4 and 538 are blank')
   expect(S_LINES[513] == '         target_fog_values = self:_find_value(seconds, height_fog2_params, self._target_height_fog2_vec)'
          and S_LINES[510] == '      local target_fog2_values = {x = 0, y = 0, z = 0, w = 0}'
          and S_LINES[515] == '      fog2_values = self:_vec_interpolate(fog2_values, target_fog2_values, t, self._height_fog2_vec)',
          'A: stock :513 writes target_fog_values, :510 / :515 use target_fog2_values (the bug as read)')
   local moved = 0
   for i, l in ipairs(S_LINES) do
      if l:match('^function ') or l:match('^local function ') or l:match('^end') then
         if P_LINES[i] ~= l then moved = moved + 1 end
      end
   end
   expect(moved == 0, 'A: every function head and end at stock\'s line (' .. moved .. ' moved)')
end

-- the sky files -------------------------------------------------------------------------------------------------------------
local SKY_PATHS = {
   default = K .. '/data/calendar/sky_settings.json',
   sunny = K .. '/data/weather/sunny/sunny_sky_settings.json', foggy = K .. '/data/weather/foggy/foggy_sky_settings.json',
   rain = K .. '/data/weather/rain/rain_sky_settings.json', snow = K .. '/data/weather/snow/snow_sky_settings.json',
   blizzard = K .. '/data/weather/blizzard/blizzard_sky_settings.json', cloudy = K .. '/data/weather/cloudy/cloudy_sky_settings.json',
   thunderstorm = K .. '/data/weather/thunderstorm/thunderstorm_sky_settings.json',
   sandstorm = K .. '/data/weather/sandstorm/sandstorm_sky_settings.json', windy = K .. '/data/weather/windy/windy_sky_settings.json',
   titanstorm = K .. '/data/weather/titanstorm/titanstorm_sky_settings.json', lucky = K .. '/data/weather/lucky/lucky_sky_settings.json',
}
local STOCK_SKIES = { 'sunny', 'foggy', 'rain', 'snow', 'blizzard', 'cloudy', 'thunderstorm', 'sandstorm', 'windy', 'titanstorm', 'lucky' }
local ACE_SKIES = {}
if ACE_DIR then
   for _, n in ipairs({ 'foggy_highlands', 'hailstorm', 'whiteout', 'sunny_hot', 'distant_storm', 'cloudy_cold' }) do
      SKY_PATHS['ace_' .. n] = ACE_DIR .. '/data/weather/' .. n .. '/' .. n .. '_sky_settings.json'
      ACE_SKIES[#ACE_SKIES + 1] = 'ace_' .. n
   end
end
local TEXT = {}
for name, p in pairs(SKY_PATHS) do TEXT[name] = L.read(p) end
local CALENDAR = L.read(K .. '/data/calendar/calendar_constants.json')
local function sky_json(name)
   if name == 'nofog2' then                                  -- foggy without a second layer
      local j = L.json(TEXT.foggy)
      j.params.height_fog2 = nil
      return j
   end
   return L.json(assert(TEXT[name], 'no sky ' .. tostring(name)))
end
for _, n in ipairs(STOCK_SKIES) do assert(L.json(TEXT[n]).params.height_fog2, n .. ' has height_fog2') end

-- the world -----------------------------------------------------------------------------------------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local function simple_class() local c = {}; c.__index = c; return c end
local ACE_CLASS
if ACE_DIR then
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(L.read(ACE_DIR .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end
local function zero() return { x = 0, y = 0, z = 0 } end
local W
-- opts: cfg (the setting's value), no_helper (true: require throws; 'nil': returns nil), ace (ACE's class library),
-- bugfix (load the real bugfix client over the file)
local function new_world(opts)
   opts = opts or {}
   W = { log = {}, bugfix_log = {}, loop = {}, listeners = {}, u = {}, ran = 0 }
   local cfg = {}
   if opts.cfg ~= nil then cfg[SETTING] = opts.cfg end
   local function write(cat, _, fmt, ...)
      local ok, text = pcall(string.format, fmt, ...)
      text = ok and text or fmt
      if cat == 'stonehearth_expanded_bugfix' then W.bugfix_log[#W.bugfix_log + 1] = text else W.log[#W.log + 1] = text end
   end
   W.radiant = {
      log = { write_ = write, create_logger = function() return setmetatable({}, { __index = function() return function(s) return s end end }) end },
      util = { get_global_config = function(k, d) local v = cfg[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b)
                    W.listeners[#W.listeners + 1] = { obj = obj, ev = ev, fn = b and function(...) return b(a, ...) end or a }
                    return { destroy = function() end }
                 end },
      resources = { load_json = function(path)
         if path == '/stonehearth/data/calendar/calendar_constants.json' then return L.json(CALENDAR) end
         if path == 'stonehearth:sky_settings:default' then return sky_json('default') end
         return sky_json(path)
      end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
   }
   W.radiant.mods = { require = function(p) if p == 'stonehearth.services.client.sky_renderer.sky_renderer_service' then return W.SR end return nil end }
   local light_mt = { __index = function(_, k)
      if k == 'get_position' or k == 'get_color' then return zero end
      return function() end
   end }
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                                             -- drops the chunk name
   env.radiant = W.radiant
   env.class = opts.ace and ACE_CLASS or simple_class
   env.RenderRootNode = { add_directional_light = function(_, name) return setmetatable({ name = name }, light_mt) end }
   env._radiant = {
      csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end },
      renderer = {
         set_global_uniform_vec4 = function(name, x, y, z, w) W.u[name] = { x, y, z, w } end,
         set_global_uniform = function(name, v) W.u[name] = { v } end,
         sky = { set_sky_texture = function() end, set_sky_parameter = function(name, a, b, c, d) W.u['sky.' .. name] = { a, b, c, d } end,
                 set_starfield_brightness = function(v) W.u.starfield = { v } end },
      },
      res = { watch_path = function() end },
   }
   env._G = env
   W.env = setmetatable(env, {
      __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
      __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
   W.B = setfenv(assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua')), W.env)()
   local real_ran = W.B.ran
   W.B.ran = function(name, what) W.ran = W.ran + 1; return real_ran(name, what) end
   rawset(env, 'require', function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if opts.no_helper == 'nil' then return nil end              -- the game's require (radiant/lib/env.lua:45-74)
         if opts.no_helper then error("module '" .. p .. "' not found") end
         return W.B
      end
      error('require ' .. tostring(p))
   end)
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.line(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   return W
end
local function load_sky_renderer(src)
   W.SR = setfenv(assert(loadstring(src, GAME_FILE)), W.env)()
   return W.SR
end
-- the service as the client makes it (initialize: the default sky), at `start` seconds
local function new_service(SR, start)
   local sv = {}
   local svc = setmetatable({ __saved_variables = { get_data = function() return sv end, mark_changed = function() end } }, SR)
   svc:initialize()
   svc:_update_time(start)
   return svc
end
local function snap() local c = {}; for k, v in pairs(W.u) do c[k] = { v[1], v[2], v[3], v[4] } end return c end
local function near(a, b) return math.abs(a - b) < 1e-9 end
local function same_vec(a, b) return a and b and a[1] == b[1] and a[2] == b[2] and a[3] == b[3] and a[4] == b[4] end

local STEP, INTERVAL = 25, 2500                  -- weather_render_service.lua:105 (and ACE's) transition_sky(..., 2500)
-- one weather change from sky a to sky b at `start`, frame by frame; returns the frames (uniforms, t, the second-layer
-- values of a and b at that time from the stock _find_value) and the service
local function run_change(SR, a, b, start)
   local svc = new_service(SR, start)
   svc:transition_sky(a, INTERVAL)                -- the first change from the default sky applies at once (:586)
   expect(svc._transition == false, 'setup: the first sky applied at once')
   local A, B = svc:load_sky_settings_json(a), svc:load_sky_settings_json(b)
   svc:transition_sky(b, INTERVAL)
   local frames = {}
   local day = svc.timing.day_length
   for k = 1, INTERVAL / STEP + 8 do
      local sec = (start + k * STEP) % day
      svc:_update_time(sec)
      local f = { u = snap(), t = svc._transition and svc._transition.t or false, sec = sec }
      local va = SR._find_value(svc, sec, A.params.height_fog2, { x = 0, y = 0, z = 0, w = 0 })
      f.a = { va.x, va.y, va.z }
      if B.params.height_fog2 then
         local vb = SR._find_value(svc, sec, B.params.height_fog2, { x = 0, y = 0, z = 0, w = 0 })
         f.b = { vb.x, vb.y, vb.z }
      else
         f.b = { 0, 0, 0 }
      end
      frames[#frames + 1] = f
   end
   return frames, svc
end
-- every uniform but the skip one the same in two frame lists
local function same_but(fs, fp, skip)
   if #fs ~= #fp then return false, 'frame count' end
   for i = 1, #fs do
      for name, v in pairs(fs[i].u) do
         if name ~= skip and not same_vec(v, fp[i].u[name]) then return false, name .. ' at frame ' .. i end
      end
      for name in pairs(fp[i].u) do if fs[i].u[name] == nil then return false, 'extra ' .. name end end
   end
   return true
end
-- the second layer of each frame against the formula; want = 'stock' ((1 - t) * a) or 'fixed' ((1 - t) * a + t * b)
local function fog2_follows(frames, want)
   local during, after = 0, 0
   for _, f in ipairs(frames) do
      local u = f.u.heightFogParams2
      for c = 1, 3 do
         local expected
         if f.t then
            expected = (want == 'stock') and (f.a[c] * (1 - f.t)) or (f.a[c] * (1 - f.t) + f.b[c] * f.t)
         else
            expected = f.b[c]                                    -- the transition ended: the new sky's own value
         end
         if not near(u[c], expected) then return false, string.format('frame t=%s c=%d: %.6f, want %.6f', tostring(f.t), c, u[c], expected) end
      end
      if f.t then during = during + 1 else after = after + 1 end
   end
   return during >= 90 and after >= 5, during .. ' frames during, ' .. after .. ' after'
end
local function biggest_step(frames)
   local m = 0
   for i = 2, #frames do
      for c = 1, 3 do m = math.max(m, math.abs(frames[i].u.heightFogParams2[c] - frames[i - 1].u.heightFogParams2[c])) end
   end
   return m
end

-- B: stock vs patched ---------------------------------------------------------------------------------------------------------
local STARTS = { 6 * 3600 + 1800, 12 * 3600, 19 * 3600 + 300, 23 * 3600 + 1200 }   -- 06:30, 12:00, 19:05, 23:20 (crosses midnight)
local function pairs_for(skies, seed)
   local out = { { 'sunny', 'foggy' }, { 'foggy', 'sunny' }, { 'default', 'rain' } }
   local s = seed
   for _ = 1, 10 do
      s = (s * 69069 + 1) % 4294967296
      local i = 1 + math.floor(s / 65536) % #skies
      s = (s * 69069 + 1) % 4294967296
      local j = 1 + math.floor(s / 65536) % #skies
      if i ~= j then out[#out + 1] = { skies[i], skies[j] } end
   end
   return out
end
local function run_b(tag, opts, skies)
   local diff_seen, n = 0, 0
   for si, start in ipairs(STARTS) do
      for _, pr in ipairs(pairs_for(skies, si)) do
         new_world(opts)
         local fs = run_change(load_sky_renderer(STOCK_SRC), pr[1], pr[2], start)
         new_world(opts)
         local SRp = load_sky_renderer(PATCHED_SRC)
         local fp = run_change(SRp, pr[1], pr[2], start)
         local name = tag .. ' ' .. pr[1] .. '->' .. pr[2] .. ' at ' .. start
         local ok, why = same_but(fs, fp, 'heightFogParams2')
         expect(ok, name .. ': every other uniform the same as stock\'s every frame (' .. tostring(why) .. ')')
         ok, why = fog2_follows(fs, 'stock')
         expect(ok, name .. ': stock\'s second layer is (1 - t) * old sky, then the new sky (' .. tostring(why) .. ')')
         ok, why = fog2_follows(fp, 'fixed')
         expect(ok, name .. ': the patched second layer is (1 - t) * old + t * new, then the new sky (' .. tostring(why) .. ')')
         expect(W.ran == 1 and W.line("baked: fog2_weather_fade: a weather change faded the second height fog layer toward the new sky's values (the first time)") ~= nil,
                name .. ': the ran line once for the change (' .. W.ran .. ')')
         n = n + 1
         -- the jump at the end: stock's last frame of the transition to the first after it
         local last_t
         for i, f in ipairs(fs) do if not f.t then last_t = i - 1 break end end
         local jump_s, jump_p = 0, 0
         for c = 1, 3 do
            jump_s = math.max(jump_s, math.abs(fs[last_t + 1].u.heightFogParams2[c] - fs[last_t].u.heightFogParams2[c]))
            jump_p = math.max(jump_p, math.abs(fp[last_t + 1].u.heightFogParams2[c] - fp[last_t].u.heightFogParams2[c]))
         end
         local bmax = math.max(math.abs(fs[last_t + 1].b[1]), math.abs(fs[last_t + 1].b[2]), math.abs(fs[last_t + 1].b[3]))
         if bmax > 0.2 then
            diff_seen = diff_seen + 1
            expect(jump_s > 0.9 * bmax and jump_p < 0.05 * math.max(bmax, 1),
                   string.format('%s: stock jumps at the end (%.3f), the patched one does not (%.4f)', name, jump_s, jump_p))
         end
         if pr[1] == 'sunny' and pr[2] == 'foggy' or pr[1] == 'foggy' and pr[2] == 'sunny' then
            local mono = true
            for c = 1, 3 do
               local dir = fp[#fp].u.heightFogParams2[c] - fp[1].u.heightFogParams2[c]
               for i = 2, #fp do
                  local d = fp[i].u.heightFogParams2[c] - fp[i - 1].u.heightFogParams2[c]
                  if d * dir < -1e-12 then mono = false end
               end
            end
            local tgt = fp[#fp].u.heightFogParams2
            expect(mono and near(tgt[1], fp[#fp].b[1]) and near(tgt[3], fp[#fp].b[3]) and biggest_step(fp) < 0.05,
                   name .. ': the patched second layer moves monotonically to the new sky\'s value, steps under 0.05 (' .. biggest_step(fp) .. ')')
            expect(biggest_step(fs) > 0.4, name .. ': stock has a jump (' .. biggest_step(fs) .. ')')
         end
      end
   end
   expect(diff_seen >= 10, tag .. ': changes where stock jumps were run (' .. diff_seen .. ' of ' .. n .. ')')
end
run_b('B', nil, STOCK_SKIES)
if ACE_DIR then
   local all = {}
   for _, n in ipairs(STOCK_SKIES) do all[#all + 1] = n end
   for _, n in ipairs(ACE_SKIES) do all[#all + 1] = n end
   run_b('B ACE', { ace = true }, all)
else
   print('(no ACE dir: B ACE skipped)')
end
do
   -- a new sky without a second layer: the same as stock, nothing ran
   new_world()
   local fs = run_change(load_sky_renderer(STOCK_SRC), 'sunny', 'nofog2', 12 * 3600)
   new_world()
   local fp = run_change(load_sky_renderer(PATCHED_SRC), 'sunny', 'nofog2', 12 * 3600)
   expect(same_but(fs, fp, nil) and W.ran == 0, 'B: a new sky without height_fog2: every uniform the same as stock\'s, no ran line')
end
do
   -- two changes in one service: the ran line once per change
   new_world()
   local SR = load_sky_renderer(PATCHED_SRC)
   local svc = new_service(SR, 36000)
   svc:transition_sky('sunny', INTERVAL)
   local sec = 36000
   for _, b in ipairs({ 'foggy', 'rain', 'snow' }) do
      svc:transition_sky(b, INTERVAL)
      for _ = 1, INTERVAL / STEP + 2 do sec = sec + STEP; svc:_update_time(sec) end
   end
   expect(W.ran == 3, 'B: three changes, three ran calls (' .. W.ran .. ')')
end

-- C: the switch, the helper missing, the slot lines -----------------------------------------------------------------------------
local function run_c(tag, opts)
   new_world(opts)
   local fs = run_change(load_sky_renderer(STOCK_SRC), 'sunny', 'foggy', 12 * 3600)
   new_world(opts)
   local loaded, SR = pcall(load_sky_renderer, PATCHED_SRC)
   expect(loaded, tag .. ': the patched file loads (' .. tostring(not loaded and SR or 'ok') .. ')')
   if not loaded then return end
   local fp = run_change(SR, 'sunny', 'foggy', 12 * 3600)
   local ok, why = same_but(fs, fp, nil)
   expect(ok and W.ran == 0, tag .. ': stock\'s behaviour, every uniform every frame (' .. tostring(why) .. ')')
   W.game_loop()
   return SR
end
for _, v in ipairs({ false, 0, '0', 'off', 'false' }) do
   run_c('C switch ' .. tostring(v), { cfg = v })
   expect(W.line('baked: fog2_weather_fade: off (' .. SETTING .. ' = ') ~= nil
          and W.line("stock's code runs; _update_height_fog, stonehearth/" .. SKY_FILE .. ':469-537: in its slot') ~= nil,
          'C switch ' .. tostring(v) .. ': the off slot line')
end
run_c('C helper missing (require throws)', { no_helper = true })
run_c('C helper missing (the game\'s require returns nil)', { no_helper = 'nil' })
expect(#W.log == 0, 'C helper nil: no slot check, no line')
do
   new_world()
   local SR = load_sky_renderer(PATCHED_SRC)
   local info = debug.getinfo(SR._update_height_fog, 'S')
   expect(info.linedefined == 469 and info.lastlinedefined == 537, 'A: _update_height_fog at 469-537 in the patched chunk')
   expect(#W.loop == 1, 'C: one slot check waits for the first frame')
   W.game_loop()
   expect(W.line('baked: fog2_weather_fade: on (_update_height_fog, stonehearth/' .. SKY_FILE .. ':469-537: in its slot)') ~= nil, 'C: the on slot line')
   new_world({ cfg = 'maybe' })
   load_sky_renderer(PATCHED_SRC)
   W.game_loop()
   expect(W.line('is not a switch value') ~= nil and W.line('baked: fog2_weather_fade: on (') ~= nil, 'C: an unknown value: on, one warning line')
end

-- D: stonehearth_expanded_bugfix_client sky_light_order over the patched file ------------------------------------------------
local function bugfix_over(src)
   new_world()
   local SR = load_sky_renderer(src)
   local svc = new_service(SR, 36000)
   local menv = setmetatable({}, { __index = function(_, k) local v = rawget(W.env, k); if v ~= nil then return v end return _G[k] end })
   menv._G = menv
   setfenv(assert(loadstring(BUGFIX_SRC, '@stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_client.lua')), menv)()
   for _, l in ipairs(W.listeners) do if l.obj == W.radiant and l.ev == 'radiant:required_loaded' then l.fn() end end
   local function has(s) for _, l in ipairs(W.bugfix_log) do if l:find(s, 1, true) then return true end end return false end
   return SR, svc, has, menv
end
do
   local SR, svc, has, menv = bugfix_over(PATCHED_SRC)
   expect(has('sky_light_order: on (') and has('sky_light_order: applied') and not has('sky_light_order: NOT applied'),'D: sky_light_order applies over the patched file (its pin on :142-175 holds)')
   expect(SR.parse_sky_settings == rawget(SR, '_stonehearth_expanded_sky_light_order'), 'D: its wrapper is in parse_sky_settings')
   local sky = svc:load_sky_settings_json('snow')
   local c = rawget(menv.stonehearth_expanded_bugfix_client, '_sky_light_order')
   expect(c and c.fixed == 1 and sky.celestials.sun[1][5][1] == svc.timing.sunrise_end, 'D: its fix still runs (snow\'s slipped point read as sunrise_end)')
   local _, _, has_s = bugfix_over(STOCK_SRC)
   expect(has_s('sky_light_order: on ('), 'D: the same on the stock file (the test\'s world is right)')
end

-- E: another function in the slot -----------------------------------------------------------------------------------------------
do
   new_world()
   local SR = load_sky_renderer(PATCHED_SRC)
   local other = setfenv(assert(loadstring('return function(self, seconds) end', '@some_mod/sky_patch.lua')), W.env)()
   SR._update_height_fog = other
   W.game_loop()
   expect(SR._update_height_fog == other and W.line('baked: fog2_weather_fade: NOT in its slot: _update_height_fog is held by some_mod/sky_patch.lua:1-1') ~= nil,
          'E: another mod\'s function in the slot: left, logged')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
