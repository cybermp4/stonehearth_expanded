-- radiant_bakes_test.lua - offline test of the fixes baked into stock radiant files (RC 3 round 3, package P8):
--   log_share          radiant/lib/env.lua __get_current_module_name (a file's module name kept per chunk source) and
--                      radiant/modules/log.lua create_logger (every logger shares its functions: no new closures per logger)
--   effect_anim_memo   radiant/modules/effects/effect_tracks.lua EffectTracks:__init (an animation's duration and
--                      reposition asked from the engine once per path; no switch, no slot: bugfix missing_effect wraps it)
--   ladder_no_location radiant/modules/entities.lua is_standing_on_ladder (an entity not in the world: false; no switch)
-- The files are loaded as the game loads them (env.lua and log.lua as radiant/server.lua does: env.lua into the global
-- table, log.lua after it, radiant.events later), in chunks named like the game files, with the real helper
-- patches\smod_new\stonehearth\stonehearth_expanded\baked.lua (its own sandbox: debug with getinfo / traceback / getlocal).
--  A. every file: stock's line count, only the expected lines differ, every function head / end at stock's line, the
--     changed lines carry our marker (or only add the closing ')' of a shared function) and no other mod's name or fix
--     numbers (the twin file names in own() aside);
--  B. stock and the patched code on the same inputs: the same results (module names, every log line written, effect
--     durations and repositions, ladder answers in the world) and the fixed result where stock failed (no location);
--  C. log_share off (each value of the switch rule, both readers): stock's behaviour; the fixes without a switch read
--     no setting;
--  D. bugfix missing_effect's pin on EffectTracks.__init keeps stock's lines (16-191);
--  E. the slot check: the twin file named in own() over ours is taken back at the first game loop;
--  F. mutations (each must FAIL): per_logger | level_share | env_key | nomemo | ladder_guard
--  G. the helper missing (the game's require gives nil, or raises): every file loads, works and registers nothing
-- Usage: luarun.exe <lua dll> radiant_bakes_test.lua <stock radiant dir> <patched dir> <baked.lua> [mutation]
--   (<stock radiant dir> = the radiant folder inside the stock radiant.smod; <patched dir> = patches\smod;
--    <baked.lua> = patches\smod_new\stonehearth\stonehearth_expanded\baked.lua)
local STOCK_DIR, PATCHED_DIR, BAKED_FILE, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end

local FILES = { env = 'lib/env.lua', log = 'modules/log.lua', fx = 'modules/effects/effect_tracks.lua', ent = 'modules/entities.lua' }
local CHANGED = {
   env = '20,35',
   log = '109,110,112,128,145,148,150,153,155,157,159,163,165,167,169,172,174,176,180',
   fx = '11,13,55,74,79',
   ent = '4,1421,1438',
}
local S, P = {}, {}
for k, rel in pairs(FILES) do S[k] = read(STOCK_DIR .. '/' .. rel); P[k] = read(PATCHED_DIR .. '/radiant/' .. rel) end
local BAKED_SRC = read(BAKED_FILE)

local MUTATIONS = {
   per_logger = { { 'log', 'if stonehearth_expanded_on then stonehearth_expanded_share[key] = fn end return fn end', 'if false then stonehearth_expanded_share[key] = fn end return fn end' } },
   level_share = { { 'log', 'stonehearth_expanded_share[level] or stonehearth_expanded_keep(level, function (self, format, ...)', "stonehearth_expanded_share.lvl or stonehearth_expanded_keep('lvl', function (self, format, ...)" } },
   env_key = { { 'env', 'stonehearth_expanded_on and stonehearth_expanded_names[info.source]', 'stonehearth_expanded_on and stonehearth_expanded_names[info.source:sub(1, 3)]' },
               { 'env', 'stonehearth_expanded_names[info.source] = modname', 'stonehearth_expanded_names[info.source:sub(1, 3)] = modname' } },
   nomemo = { { 'fx', 'stonehearth_expanded_anim[animation_path] = {', "stonehearth_expanded_anim[animation_path .. '?'] = {" } },
   ladder_guard = { { 'ent', 'if entity_location == nil then', 'if false then' } },
}
if MUTATION then
   for _, m in ipairs(assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))) do
      local src = P[m[1]]
      local s, e = src:find(m[2], 1, true)
      assert(s and not src:find(m[2], e + 1, true), 'mutation did not apply (or not unique): ' .. m[2])
      P[m[1]] = src:sub(1, s - 1) .. m[3] .. src:sub(e + 1)
   end
end

local OTHER = ('aoc'):upper()                                    -- the other mod's name (no changed line may carry it)
local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- A: the files ------------------------------------------------------------------------------------------------------------
for _, k in ipairs({ 'env', 'log', 'fx', 'ent' }) do
   local sl, pl = lines_of(S[k]), lines_of(P[k])
   expect(#sl == #pl, 'A: ' .. k .. ': same line count (' .. #sl .. ' / ' .. #pl .. ')')
   local differ, moved, foreign = {}, 0, {}
   for i = 1, math.max(#sl, #pl) do
      if sl[i] ~= pl[i] then
         differ[#differ + 1] = i
         local l = (pl[i] or ''):gsub("'v%d+_[%w_]+%.lua'", '')
         local closer = (pl[i] or ''):gsub('%)', '', 1) == sl[i]
         if (not l:find('stonehearth_expanded', 1, true) and not closer) or l:find(OTHER, 1, true) or l:find('V%-%d') then foreign[#foreign + 1] = i end
      end
   end
   for i, l in ipairs(sl) do
      if (l:match('^function ') or l:match('^local function ') or l:match('^end') or l:match('^__get_current_module_name')) and pl[i] ~= l then moved = moved + 1 end
   end
   expect(table.concat(differ, ',') == CHANGED[k] or MUTATION ~= nil, 'A: ' .. k .. ': only lines ' .. CHANGED[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
   expect(moved == 0, 'A: ' .. k .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
   expect(#foreign == 0, 'A: ' .. k .. ': changed lines carry our marker, no other mod\'s name or fix number (' .. table.concat(foreign, ',') .. ')')
end

-- the worlds -----------------------------------------------------------------------------------------------------------------
-- s:match is counted from here on (installed before any file is loaded: a call site may keep the function it found first)
local MATCHES = 0
do
   local strings = getmetatable('').__index
   local real = strings.match
   strings.match = function(...) MATCHES = MATCHES + 1; return real(...) end
end
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local function base_env(vals)
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                 -- the game's loadstring drops the chunk name
   for k, v in pairs(vals or {}) do env[k] = v end
   env._G = env
   return env
end
local function strict(env)
   return setmetatable(env, { __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end })
end
local KEY = 'mods.stonehearth.stonehearth_expanded_'
local function new_world(cfg)
   local W = { log = {}, cfg = cfg or {}, loop = {}, reads = {} }
   W.radiant = {
      log = { write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },
      util = { get_global_config = function(k, d) W.reads[k] = (W.reads[k] or 0) + 1; local v = W.cfg[k]; if v == nil then return d end return v end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
      events = { listen = function() return { destroy = function() end } end },
      class = function() return {} end,
   }
   W.B = setfenv(assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua')),
                 strict(base_env({ radiant = W.radiant, require = function(p) error('require ' .. tostring(p)) end })))()
   W.req = function(p) if p == 'stonehearth.stonehearth_expanded.baked' then return W.B end error('require ' .. tostring(p)) end
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   -- slot lines that took a function back from a twin file (named by its file name)
   function W.took(file) local n = 0; for _, l in ipairs(W.log) do if l:find(': took it back from ', 1, true) and l:find(file, 1, true) then n = n + 1 end end return n end
   return W
end
local function twin_fn(file) return assert(loadstring('return function(...) return "twin" end', '@mods/aoc/patches/' .. file))() end

-- log_share: env.lua --------------------------------------------------------------------------------------------------------
-- the global table radiant/server.lua starts with: env.lua runs in it (its globals: __get_current_module_name, require)
local LEVELS = { ['stonehearth.a'] = 9, ['radiant.b'] = 3 }
local function env_world(env_src, cfg, cfg_error)
   local W = new_world(cfg)
   W.hostlog, W.reqs = {}, {}
   local host = {
      log = function(_, cat, level, text) W.hostlog[#W.hostlog + 1] = cat .. '|' .. level .. '|' .. text end,
      get_config = function(_, k) if cfg_error then error('no config here') end return W.cfg[k] end,
      get_log_level = function(_, cat) return LEVELS[cat] or 5 end,
      require = function(_, s)
         W.reqs[#W.reqs + 1] = s
         if s == 'stonehearth.stonehearth_expanded.baked' then return W.B end
         if s == 'radiant.lib.unclasslib' or s == 'radiant.lib.checks' then return true end
         return nil
      end,
   }
   local E = base_env({ _host = host, _radiant = { register_thread = function() end }, package = { loaded = {} },
                        string = setmetatable({}, { __index = string }), coroutine = setmetatable({}, { __index = coroutine }) })
   setfenv(assert(loadstring(env_src, '@radiant/lib/env.lua')), E)()
   return W, E
end
local SOURCES = { '@stonehearth/ai/a.lua', '@stonehearth_ace/monkey_patches/b.lua', '@radiant\\modules\\c.lua', '@./mods/d.lua', '@', '=stdin', 'plain text' }
local function names(env_src, cfg, cfg_error)
   local W, E = env_world(env_src, cfg, cfg_error)
   local callers = {}
   for i, s in ipairs(SOURCES) do callers[i] = setfenv(assert(loadstring('return function() local m = __get_current_module_name(2) return m end', s)), E)() end
   local n0, out = MATCHES, {}
   local ok, err = pcall(function() for _ = 1, 3 do for _, c in ipairs(callers) do out[#out + 1] = tostring(c()) end end end)
   local n = MATCHES - n0
   assert(ok, err)
   -- require from a module file: the module's own path first, then the full path, then radiant.lib (env.lua:45-74)
   local r = setfenv(assert(loadstring('return function(p) local m = require(p) return m end', '@stonehearth/x/req.lua')), E)()   -- (no tail call: the module's frame stays)
   r('foo.bar'); r('foo.bar')
   return table.concat(out, ',') .. ' / ' .. table.concat(W.reqs, ','), n
end
do
   local st, st_n = names(S.env)
   local pa, pa_n = names(P.env)
   expect(pa == st, 'log_share B: env.lua: the same module names and require paths as stock (' .. pa .. ')')
   expect(st_n == 15 and pa_n == 5, 'log_share B: env.lua: a file\'s module name is matched once per chunk source (stock ' .. st_n .. ' matches, ours ' .. pa_n .. ')')
   local rule = { { nil, true }, { true, true }, { 1, true }, { 'on', true }, { ' TRUE ', true }, { 'junk', true }, { 2, true },
                  { false, false }, { 0, false }, { '0', false }, { 'false', false }, { 'off', false }, { ' OFF ', false }, { 'False', false } }
   for _, r in ipairs(rule) do
      local o, n = names(P.env, { [KEY .. 'log_share'] = r[1] })
      expect(o == st and n == (r[2] and 5 or 15), 'log_share C: env.lua: setting ' .. tostring(r[1]) .. ' (' .. type(r[1]) .. '): ' .. (r[2] and 'on' or 'off = stock'))
   end
   local o, n = names(P.env, nil, true)
   expect(o == st and n == 5, 'log_share C: env.lua: a failing _host:get_config: the default (on)')
end

-- log_share: log.lua --------------------------------------------------------------------------------------------------------
local function log_world(env_src, log_src, cfg, cfg_error)
   local W, E = env_world(env_src, cfg, cfg_error)
   E.radiant = { is_server = true }                                       -- radiant/server.lua:4-7
   local Log = setfenv(assert(loadstring(log_src, '@radiant/modules/log.lua')), E)()
   E.radiant.log = Log                                                    -- :34 (events: :40, later)
   W.Log, W.E = Log, E
   function W.maker(mod) return setfenv(assert(loadstring('return function(sub) local lg = radiant.log.create_logger(sub) return lg end', '@' .. mod .. '/lib/maker.lua')), E)() end
   return W
end
local function log_script(W)
   local Log, out = W.Log, {}
   local sh, rad, ace = W.maker('stonehearth'), W.maker('radiant'), W.maker('stonehearth_ace')
   local L1, L2, L3 = sh('a'), rad('b'), ace('c')
   out[#out + 1] = L1._category .. ' ' .. L2._category .. ' ' .. L3._category
   L1:spam('s %d', 1); L1:detail('d'); L1:info('i %s', 'x'); L1:warning('w')
   L2:info('hidden'); L2:warning('w %s', 'y'); L2:error('e'); L2:always('a')
   L3:debug('hidden'); L3:info('i3'); L3:always('a3')
   L1:set_prefix('P'):set_entity('E1'); L1:info('pe %d', 2); L1:set_prefix(nil); L1:debug('e only')
   out[#out + 1] = table.concat({ tostring(L1:is_enabled(9)), tostring(L2:is_enabled(5)), tostring(L3:is_enabled(5)), L1:get_log_level(), L2:get_log_level() }, ' ')
   L3:set_log_level(1); L3:info('gone'); L3:error('kept'); out[#out + 1] = tostring(L3:get_log_level())
   Log.return_logger(L1)
   local L5 = sh('a')
   out[#out + 1] = tostring(L5 == L1) .. ' ' .. tostring(L5._prefix) .. ' ' .. tostring(L5._entity)
   L5:spam('again')
   -- as our ACE mod's loggers (stonehearth_expanded_ace_server.lua mtc_ace_logger, PATCH 53): another category and level
   L2._category = 'override.cat'; L2._log_level = 9; L2:set_log_level(9); L2:spam('o %s', 'z'); L2:info('o2')
   -- one logger's own function replaced: the others keep theirs
   L3.write = function(_, level) W.hostlog[#W.hostlog + 1] = 'custom|' .. level end
   L3:error('z'); L5:error('n'); L2:error('m')
   for _, l in ipairs(W.hostlog) do out[#out + 1] = l end
   return table.concat(out, '\n'), L1, L2, L3
end
local function distinct_functions(loggers)
   local seen, n = {}, 0
   for _, lg in ipairs(loggers) do for _, v in pairs(lg) do if type(v) == 'function' and not seen[v] then seen[v] = true; n = n + 1 end end end
   return n
end
local function many(W, count)
   local mk, ls = W.maker('stonehearth'), {}
   for i = 1, count do ls[i] = mk('n' .. i) end
   return distinct_functions(ls)
end
do
   local Ws = log_world(S.env, S.log)
   local st = log_script(Ws)
   local Wp = log_world(P.env, P.log)
   local pa, L1, L2, L3 = log_script(Wp)
   local Wo = log_world(P.env, P.log, { [KEY .. 'log_share'] = false })
   local of, O1, O2 = log_script(Wo)
   expect(pa == st, 'log_share B: log.lua: every logger writes the same lines, levels, prefixes, reuse and overrides as stock')
   expect(of == st, 'log_share C: log.lua: switch off = stock')
   expect(L1.write == L2.write and L1.set_prefix == L3.set_prefix and L1.is_enabled == L2.is_enabled and L1.set_log_level == L3.set_log_level,
          'log_share B: the loggers share their functions')
   expect(L1.info == L2.info and L1.error == L2.error and L1.info ~= L1.error and L3.info == L3.debug and L3.info ~= L1.info,
          'log_share B: one level function per level, one noop')
   expect(O1.write ~= O2.write and O1.info ~= O2.info, 'log_share C: switch off: each logger its own functions (as stock)')
   local st1, st40 = many(log_world(S.env, S.log), 1), many(log_world(S.env, S.log), 40)
   local p1, p40 = many(log_world(P.env, P.log), 1), many(log_world(P.env, P.log), 40)
   local o40 = many(log_world(P.env, P.log, { [KEY .. 'log_share'] = false }), 40)
   expect(st40 == 40 * st1 and o40 == st40, 'log_share C: stock (and off) make ' .. st1 .. ' functions per logger (' .. st40 .. ' / ' .. o40 .. ' for 40)')
   expect(p40 == p1 and p1 <= st1, 'log_share B: ours: 40 loggers hold the ' .. p1 .. ' functions of the first (' .. p40 .. ')')
   for _, r in ipairs({ { 'junk', true }, { '0', false }, { ' Off ', false }, { 1, true } }) do
      local W = log_world(P.env, P.log, { [KEY .. 'log_share'] = r[1] })
      local _, A, B = log_script(W)
      expect((A.write == B.write) == r[2], 'log_share C: log.lua: setting ' .. tostring(r[1]) .. ': ' .. (r[2] and 'on' or 'off'))
   end
   local We = log_world(P.env, P.log, nil, true)
   local _, A, B = log_script(We)
   expect(A.write == B.write, 'log_share C: log.lua: a failing _host:get_config: the default (on)')
   -- the registration with baked.lua: at the first create_logger once radiant.events is there (radiant/server.lua:40)
   local function has_req(W) local n = 0; for _, s in ipairs(W.reqs) do if s == 'stonehearth.stonehearth_expanded.baked' then n = n + 1 end end return n end
   expect(has_req(Wp) == 0, 'log_share: no registration before radiant.events is loaded')
   Wp.E.radiant.events = {}
   local mk = Wp.maker('stonehearth')
   local la = mk('later'); mk('later2')
   expect(has_req(Wp) == 1 and la._category == 'stonehearth.later', 'log_share: registered once after radiant.events, the module name still right (' .. la._category .. ')')
   Wp.game_loop()
   expect(Wp.count('baked: log_share: on (create_logger, radiant/modules/log.lua:124-185: in its slot)') == 1
          and Wp.count('baked: log_share: on (__get_current_module_name, radiant/lib/env.lua:23-43: in its slot)') == 1, 'log_share: slot lines')
   expect(Wp.count('baked: log_share: loggers are made with shared functions (the first time)') == 1, 'log_share: ran line')
   Wo.E.radiant.events = {}
   Wo.maker('stonehearth')('later')
   Wo.game_loop()
   expect(Wo.count('baked: log_share: off (' .. KEY .. 'log_share = false: stock\'s code runs; create_logger, radiant/modules/log.lua:124-185: in its slot)') == 1
          and Wo.count('loggers are made with shared functions') == 0, 'log_share C: off line, no ran line')
   -- E: the twin over both slots, taken back
   local Wt = log_world(P.env, P.log)
   Wt.E.radiant.events = {}
   Wt.maker('stonehearth')('x')
   local ours_cl, ours_gc = Wt.Log.create_logger, Wt.E.__get_current_module_name
   Wt.Log.create_logger = twin_fn('v127_share.lua')
   Wt.E.__get_current_module_name = twin_fn('v127_share.lua')
   Wt.game_loop()
   expect(rawget(Wt.Log, 'create_logger') == ours_cl and rawget(Wt.E, '__get_current_module_name') == ours_gc
          and Wt.took('v127_share.lua') == 2, 'log_share E: the twin taken back from both slots')
   local Ws2 = log_world(S.env, S.log)
   Ws2.E.radiant.events = {}
   Ws2.maker('stonehearth')('x')
   expect(has_req(Ws2) == 0 and #Ws2.loop == 0, 'log_share: stock registers nothing (the premise of the slot lines)')
end

-- effect_anim_memo -------------------------------------------------------------------------------------------------------
do
   local PM = {}
   local function P3(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
   PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
   local ANIMS = { ['root/a.json'] = { 1000, { 0, 0, 2 } }, ['root/b.json'] = { 533 }, ['root2/a.json'] = { 700, { 1, 0, 0 } } }
   local EFFECTS = {
      e1 = { tracks = { anim = { type = 'animation_effect', animation = 'a.json' }, snd = { type = 'sound_effect', duration = 300 } } },
      e2 = { tracks = { anim = { type = 'animation_effect', animation = 'b.json', start_frame = 3, speed = 2 } } },
      e3 = { tracks = { anim = { type = 'animation_effect', animation = 'missing.json' } } },
      e4 = { tracks = { anim = { type = 'animation_effect', animation = 'a.json', start_time = 100, speed = 0.5 } } },
   }
   local function fx_world(src, cfg)
      local W = new_world(cfg)
      W.loads, W.asked, W.timers, W.errors = {}, 0, {}, 0
      local function load_animation(path)
         W.loads[path] = (W.loads[path] or 0) + 1
         local a = ANIMS[path]
         if not a then return nil end
         return { get_duration = function() W.asked = W.asked + 1; return a[1] end,
                  get_reposition = function() W.asked = W.asked + 1; return a[2] and P3(a[2][1], a[2][2], a[2][3]) or nil end }
      end
      W.radiant.gamestate = { set_timer = function(name, d) W.timers[#W.timers + 1] = name .. '=' .. tostring(d); return {} end }
      W.radiant.log.create_logger = function() return { error = function() W.errors = W.errors + 1 end } end
      W.radiant.check = { is_table = function() end, is_string = function() end }
      W.radiant.assert = function(c) assert(c) end
      local env = strict(base_env({ radiant = W.radiant, require = W.req, stonehearth = { physics = { _blink = false } },
                                    _radiant = { csg = { Point3 = P3 }, res = { load_animation = load_animation } } }))
      getmetatable(env).__newindex = function(t, k, v) if k == '_get_duration' or k == '_get_start_time' then rawset(t, k, v) else error('assign to undeclared variable ' .. k, 2) end end
      W.ET = setfenv(assert(loadstring(src, '@radiant/modules/effects/effect_tracks.lua')), env)()
      return W
   end
   local function run(src, rounds)
      local W = fx_world(src)
      local out, reps = {}, {}
      local entity = { add_component = function() return { add_effect = function() return { add_param = function() end } end } end }
      for _ = 1, rounds do
         for _, root in ipairs({ 'root', 'root2' }) do
            local mgr = { _animation_root = root, get_effect_json = function(_, name) return EFFECTS[name] end }
            for _, name in ipairs({ 'e1', 'e2', 'e3', 'e4' }) do
               local t = setmetatable({}, { __index = W.ET })
               W.ET.__init(t, mgr, entity, 'path', name, 0)
               out[#out + 1] = W.timers[#W.timers] .. ':' .. tostring(t._reposition)
               reps[#reps + 1] = t._reposition
            end
         end
      end
      W.game_loop()
      return table.concat(out, ' '), W, reps
   end
   local st, Ws, rs = run(S.fx, 120)
   local pa, Wp, rp = run(P.fx, 120)
   expect(pa == st, 'effect_anim_memo B: every effect the same duration and reposition as stock')
   expect(Wp.errors == Ws.errors and Wp.errors == 360, 'effect_anim_memo B: a missing animation is logged every time, as stock (' .. Wp.errors .. ')')
   expect(Ws.loads['root/a.json'] == 240 and Wp.loads['root/a.json'] == 1 and Wp.loads['root/b.json'] == 1 and Wp.loads['root2/a.json'] == 1,
          'effect_anim_memo B: ours loads each animation once (stock ' .. tostring(Ws.loads['root/a.json']) .. ' times)')
   expect(Wp.loads['root/missing.json'] == 120 and Ws.loads['root/missing.json'] == 120 and Wp.loads['root2/b.json'] == 120, 'effect_anim_memo B: a missing animation is not kept: asked again every time')
   expect(Wp.asked == 2 * 3 and Ws.asked > 1000, 'effect_anim_memo B: duration and reposition asked once per animation (' .. Wp.asked .. ' / ' .. Ws.asked .. ')')
   expect(rawequal(rp[1], rp[9]) and not rawequal(rs[1], rs[9]), 'effect_anim_memo B: ours hands out one reposition point per animation (its reader only reads it)')
   expect(Wp.count('baked: effect_anim_memo: an effect took its animation duration and reposition from the memo (the first time)') == 1 and #Wp.log == 1,
          'effect_anim_memo: one ran line, no other line (no slot: ' .. #Wp.log .. ' lines)')
   expect(Wp.reads[KEY .. 'effect_anim_memo'] == nil, 'effect_anim_memo C: no switch: no setting read')
   local i = debug.getinfo(Wp.ET.__init, 'S')
   expect(i.linedefined == 16 and i.lastlinedefined == 191, 'effect_anim_memo D: EffectTracks.__init at 16-191 (bugfix missing_effect pin)')
end

-- ladder_no_location -----------------------------------------------------------------------------------------------------
do
   local PM = {}
   PM.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, PM) end
   local function pt(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
   local function ent_world(src, cfg)
      local W = new_world(cfg)
      local lines, out = lines_of(src), {}
      for n = 1, #lines do out[n] = '' end
      for _, r in ipairs({ { 4, 4 }, { 6, 6 }, { 13, 13 }, { 372, 376 }, { 1419, 1438 }, { #lines, #lines } }) do for n = r[1], r[2] do out[n] = lines[n] end end
      W.radiant.terrain = { get_entities_at_point = function(p) return W.at and W.at(p) or {} end }
      local env = strict(base_env({ radiant = W.radiant, require = W.req, _radiant = { csg = { Point3 = { unit_y = pt(0, 1, 0) } } },
                                    _physics = { is_blocked = function(_, e) return e.blocked end } }))
      W.entities = setfenv(assert(loadstring(table.concat(out, '\n'), '@radiant/modules/entities.lua')), env)()
      return W
   end
   local ladder = { get_component = function(_, n) return n == 'vertical_pathing_region' and {} or nil end }
   local post = { get_component = function() return nil end }
   local function cit(loc, blocked) return { blocked = blocked, get_component = function(_, n) if n == 'mob' and loc ~= false then return { get_world_grid_location = function() return loc end } end end } end
   local function cases(src)
      local W = ent_world(src)
      W.at = function(p) if p.y == 4 then return { [1] = post, [2] = ladder } end return { [3] = post } end
      local out = {}
      for _, c in ipairs({ cit(false), cit(nil), cit(pt(1, 5, 1), true), cit(pt(1, 5, 1)), cit(pt(1, 9, 1)) }) do
         local ok, a, b = pcall(W.entities.is_standing_on_ladder, c)
         out[#out + 1] = ok and (tostring(a) .. (b == ladder and '+ladder' or '')) or 'error'
      end
      W.game_loop()
      return out, W
   end
   local st = cases(S.ent)
   local pa, Wp = cases(P.ent)
   expect(st[1] == 'error' and st[2] == 'error', 'ladder_no_location B: stock: an entity not in the world is a script error (the premise)')
   expect(pa[1] == 'false' and pa[2] == 'false', 'ladder_no_location B: ours: not on a ladder (' .. pa[1] .. ' ' .. pa[2] .. ')')
   expect(pa[3] == st[3] and pa[4] == st[4] and pa[5] == st[5] and st[4] == 'true+ladder' and st[3] == 'false' and st[5] == 'false',
          'ladder_no_location B: in the world: as stock (blocked, on a ladder, not on one)')
   expect(Wp.count('baked: ladder_no_location: an entity that is not in the world was asked whether it stands on a ladder: no (the first time)') == 1, 'ladder_no_location: ran line')
   expect(Wp.count('baked: ladder_no_location: on (no switch; is_standing_on_ladder, radiant/modules/entities.lua:1419-1437: in its slot)') == 1, 'ladder_no_location: slot line')
   expect(Wp.reads[KEY .. 'ladder_no_location'] == nil, 'ladder_no_location C: no switch: no setting read')
   local W = ent_world(P.ent)
   local ours = W.entities.is_standing_on_ladder
   W.entities.is_standing_on_ladder = twin_fn('v1539_ladderloc.lua')
   W.game_loop()
   expect(rawget(W.entities, 'is_standing_on_ladder') == ours and W.took('v1539_ladderloc.lua') == 1, 'ladder_no_location E: the twin taken back')
end

-- G: the helper missing. The game's require gives nil for a module it cannot find (radiant/lib/env.lua:45-74), so
-- pcall(require, ...) is true, nil there; a require that raises gives false. Each file must load and work either way and
-- register nothing; with the require line's type check taken out, entities.lua (it registers at load) fails on nil.
do
   local function universal()
      local u
      local mt = { __call = function() return u end }
      mt.__index = function() return u end
      for _, m in ipairs({ '__add', '__sub', '__mul', '__div', '__mod', '__unm', '__concat' }) do mt[m] = function() return u end end
      u = setmetatable({}, mt)
      return u
   end
   local CHECK = "; stonehearth_expanded_baked_ok = stonehearth_expanded_baked_ok and type(stonehearth_expanded_baked) == 'table'"
   for _, k in ipairs({ 'ent', 'fx' }) do
      for _, how in ipairs({ 'nil', 'raises', 'nil, no type check' }) do
         local src = P[k]
         if how == 'nil, no type check' then
            local a, b = src:find(CHECK, 1, true)
            src = a and (src:sub(1, a - 1) .. src:sub(b + 1)) or src
         end
         local u = universal()
         local env = setmetatable({ radiant = u, stonehearth = u, _radiant = u,
                                    require = function(p)
                                       if p == 'stonehearth.stonehearth_expanded.baked' then
                                          if how == 'raises' then error('module not found: ' .. p) end
                                          return nil
                                       end
                                       return u
                                    end }, { __index = function(_, n) return rawget(_G, n) or u end })
         env._G = env
         local ok, err = pcall(setfenv(assert(loadstring(src, '@radiant/' .. FILES[k])), env))
         local registers = src:find('stonehearth_expanded_baked.own(', 1, true) ~= nil
         if how == 'nil, no type check' then
            expect(not registers or not ok, 'G: ' .. k .. ': without the type check a nil module fails at load (the premise)')
         else
            expect(ok, 'G: ' .. k .. ': loads with the helper missing (require ' .. how .. ')' .. (ok and '' or (': ' .. tostring(err))))
         end
      end
   end
   -- log.lua registers at its first create_logger after radiant.events: a missing helper registers nothing, sharing stays
   local Wn = log_world(P.env, P.log)
   Wn.B = nil
   Wn.E.radiant.events = {}
   local mk = Wn.maker('stonehearth')
   local ok, a = pcall(mk, 'a')
   local b = ok and mk('b')
   expect(ok and a.write == b.write and a._category == 'stonehearth.a', 'G: log.lua: with the helper missing loggers are made (shared) and nothing fails')
   expect(#Wn.loop == 0 and #Wn.log == 0, 'G: log.lua: nothing registered with the helper missing')
   -- a require that gives some other table (a test stand-in): the registration fails inside its pcalls, loggers are made
   local Wx = log_world(P.env, P.log)
   Wx.B = {}
   Wx.E.radiant.events = {}
   local mkx = Wx.maker('stonehearth')
   local okx, x1 = pcall(mkx, 'a')
   local okx2, x2 = pcall(mkx, 'b')
   expect(okx and okx2 and x1.write == x2.write and x2._category == 'stonehearth.b', 'G: log.lua: a helper without own(): loggers are made, nothing fails')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
print(fails == 0 and 'PASS' or 'FAILED')
