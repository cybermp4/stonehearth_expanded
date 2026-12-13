-- Offline test for stonehearth_expanded_aifix subject_no_stream (exact, on by default; docs\net_stream.md cut 2). Loads the REAL stock
-- subject_matter_component.lua twice, each copy in its own environment:
--  - world S = stock;
--  - world F = with the REAL stonehearth_expanded_aifix_server.lua loaded as the baked stonehearth/stonehearth_expanded/aifix_server.lua, switch at
--    its default.
-- It then drives both with the same random operations on fake hearthlings.
--  A. on by default: applied, exactly the five marking writers replaced; off with the switch; stand-downs (the other mod, a moved
--     file, an extra function, no class).
--  B. random differential, checked after every operation:
--     - the server _sv (deep, functions by name), the return values, every side effect (async events, listeners),
--       the random draws and the error messages (without the file:line prefix: replaced lines name the mod's file)
--       are the same;
--     - F never marks the datastore, S marks;
--     - F's write counter equals S's marks.
--     Ops: create (with / without a table override), activate, add_subject (overrides, optionals permanent /
--     unvarying, nil subject = error), add / remove override, clear_subjects, clear_overrides, reset, set / unset the
--     sentiment transform, the event handlers (darkness, interaction, citizen killed, pet added), readers
--     (get_actives, get_random_active, get_subject, get_override), time passing, destroy, then late writes (the
--     engine's mark_changed on a destroyed datastore is a no-op).
-- Usage: luarun.exe <lua dll> subject_no_stream_test.lua <stock subject_matter_component.lua> <stonehearth_expanded_aifix_server.lua>
--        [seeds] [ops] [mutation]
--   mutation: keep_mark | drop_timestamp | drop_transform_loop | no_clear (the test must FAIL with any of them)
local SM_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS, OPS = tonumber(arg[3] or '') or 100, tonumber(arg[4] or '') or 2000
local MUT = (arg[5] ~= nil and arg[5] ~= '-' and arg[5] ~= '') and arg[5] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SM_SRC, MOD_SRC = read(SM_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function mutate(pat, rep)
   local s, n = MOD_SRC:gsub(pat, rep)
   assert(n == 1, 'mutation anchor not found: ' .. pat)
   MOD_SRC = s
end
if MUT == 'keep_mark' then mutate('      self%._sv%.table = {}\n      wrote%(%)', '      self._sv.table = {}\n      self.__saved_variables:mark_changed()\n      wrote()')
elseif MUT == 'drop_timestamp' then mutate('      result%.timestamp = timestamp\n\n      self%._sv%.table%[subject%] = result\n      wrote%(%)', '\n      self._sv.table[subject] = result\n      wrote()')
elseif MUT == 'drop_transform_loop' then mutate('      for subject, entry in pairs%(self%._sv%.table%) do\n         entry = self:_update_existing_entry%(entry, entry%.sentiment%)\n      end\n\n      wrote%(%)', '      wrote()')
elseif MUT == 'no_clear' then mutate('      self%._sv%.table = {}\n      wrote%(%)', '      wrote()')
elseif MUT then error('unknown mutation ' .. MUT) end

local function rng_new(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   local r = {}
   function r.next() s = (s * 16807) % 2147483647; return s end
   function r.int(a, b) return a + r.next() % (b - a + 1) end
   function r.real(a, b) return a + (b - a) * (r.next() % 100000) / 100000 end
   return r
end

local function make_constants()
   return { sentiment = { POSITIVE = 'positive', NEUTRAL = 'neutral', NEGATIVE = 'negative', MAX = 1, MIN = -1,
                          NEUTRAL_THRESHOLD = 0, POSITIVE_THRESHOLD = 1, ACTIVE_LIFETIME = '1d', CHANGE_STEP_AMOUNT = 1,
                          STAY_SAME_CHANCE = 0.5 },
            emotes = { positive = { 'happy', 'cheering', 'dancing', 'affirmative' }, neutral = { 'interest', 'boredom' },
                       negative = { 'angry', 'impatient', 'negative', 'sad' } } }
end

local function new_world(seed, fixed, opts)
   opts = opts or {}
   local W = { trace = {}, modlog = {}, time = 0, inst = {}, marks = 0, draws = 0 }
   local function T(s) W.trace[#W.trace + 1] = s end
   W.T = T
   local wr = rng_new(seed * 7 + 3)
   local env = setmetatable({}, { __index = _G })
   env._G = env
   local C = make_constants()
   local function class() local c = {}; c.__index = c; c.__class = c
      return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
   local SM
   local cfg = opts.cfg or {}
   env.radiant = {
      class = class,
      util = { get_config = function(k, d) return d end,
               get_global_config = function(k, d) if cfg[k] ~= nil then return cfg[k] end return d end },
      log = { write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end },
      events = {
         listen = function(obj, ev, a, b)
            if ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end; return { destroy = function() end } end
            T('listen ' .. tostring(ev))
            return { destroy = function() T('unlisten ' .. tostring(ev)) end }
         end,
         trigger_async = function(obj, ev, args)
            local o = args and args.override
            T('trigger ' .. ev .. ' ' .. (o and (tostring(o.subject) .. '/' .. tostring(o.sentiment) .. '/' .. tostring(o.permanent) .. '/' .. tostring(o.unvarying)) or ''))
         end },
      entities = { get_player_id = function(e) return e.player_id end, exists = function(e) return e ~= nil and not e.gone end },
      mods = { require = function(name)
         if name == 'stonehearth.components.subject_matter.subject_matter_component' then
            if opts.no_class then return nil end
            return SM
         end
         return nil end,
               load_script = function(p) error('not stubbed ' .. p) end },
      on_game_loop_once = function(why, fn) if tostring(why):find('subject_no_stream', 1, true) then W.loop = fn end; return { destroy = function() end } end,
   }
   env.stonehearth = {
      calendar = { get_elapsed_time = function() return W.time end, parse_duration = function(_, s) return 100 end },
      population = { get_population = function(_, pid) if pid then return { pid = pid } end return nil end },
   }
   env._radiant = { math = { get_default_rng = function() return {
      get_int = function(_, a, b) W.draws = W.draws + 1; return wr.int(a, b) end,
      get_real = function(_, a, b) W.draws = W.draws + 1; return wr.real(a, b) end } end } }
   env.require = function(name)
      if name == 'constants' then return C end
      error('unexpected require ' .. name)
   end
   local src = opts.src or SM_SRC
   SM = setfenv(assert(loadstring(src, '@stonehearth/components/subject_matter/subject_matter_component.lua')), env)()
   if opts.extra_fn then SM.shout = function() end end
   W.SM = SM
   W.stock_fns = {}
   for k, v in pairs(SM) do W.stock_fns[k] = v end
   if fixed then
      env.aoc = opts.other_mod and {} or nil
      env.stonehearth_expanded_aifix = nil
      setfenv(assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/aifix_server.lua')), env)()
      W.required_loaded()
      env.aoc = nil
      if W.loop then W.loop() end           -- with the other mod: decided at the first game loop (best-of-2)
      W.mod = env.stonehearth_expanded_aifix
   end
   -- the transform functions an op can set (the same index in both worlds)
   W.fns = { function(s) return -s end, function(s) if s > 0 then return 1 elseif s < 0 then return -1 end return s end }
   return W
end

local function has(W, s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m, W) if not c then error('FAILED: ' .. m .. (W and ('\n  log: ' .. table.concat(W.modlog, ' / ')) or ''), 2) end end

local function enc(v, W)
   local t = type(v)
   if t == 'number' then
      if v ~= v then return 'nan' end
      return string.format('%.17g', v)
   elseif t == 'function' then
      for i, f in ipairs(W.fns) do if f == v then return 'fn' .. i end end
      return 'fn?'
   elseif t == 'table' then
      local ks = {}
      for k in pairs(v) do ks[#ks + 1] = k end
      table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
      local out = {}
      for _, k in ipairs(ks) do out[#out + 1] = tostring(k) .. '=' .. enc(v[k], W) end
      return '{' .. table.concat(out, ',') .. '}'
   end
   return t .. ':' .. tostring(v)
end

-- A: default on, switch off, stand-downs
local REPLACED = { add_subject = true, clear_subjects = true, clear_overrides = true, set_sentiment_transform_fn = true,
                   unset_sentiment_transform_fn = true }
do
   local F = new_world(1, true)
   expect(has(F, 'subject_no_stream: applied'), 'A: on by default', F)
   local n = 0
   for k, v in pairs(F.SM) do
      n = n + 1
      if type(v) == 'function' then
         local src = debug.getinfo(v, 'S').source
         if REPLACED[k] then expect(src == '@stonehearth/stonehearth_expanded/aifix_server.lua', 'A: ' .. k .. ' replaced', F)
         else expect(v == F.stock_fns[k], 'A: ' .. k .. ' untouched', F) end
      end
   end
   expect(n == 36, 'A: 34 functions + __index + __class (' .. n .. ')')
   for _, off in ipairs({ false, 0, '0', 'false', 'off' }) do
      F = new_world(1, true, { cfg = { ['mods.stonehearth_expanded_aifix.subject_no_stream'] = off } })
      expect(has(F, 'subject_no_stream: NOT applied (off (mods.stonehearth_expanded_aifix.subject_no_stream = false))'), 'A: off with ' .. tostring(off), F)
      for k, v in pairs(F.SM) do expect(v == F.stock_fns[k], 'A: off: ' .. k .. ' untouched', F) end
   end
   -- best-of-2: with the other mod decided at the first game loop; the other mod's fix not in the class -> all five (the twin cases:
   -- other_best_of2_ai_test)
   F = new_world(1, true, { other_mod = true })
   expect(has(F, 'subject_no_stream: another mod is installed: decided at the first game loop') and has(F, 'subject_no_stream: applied at the first game loop'), 'A: the other mod', F)
   for k, v in pairs(F.SM) do
      if type(v) == 'function' and REPLACED[k] then expect(debug.getinfo(v, 'S').source == '@stonehearth/stonehearth_expanded/aifix_server.lua', 'A: the other mod: ' .. k .. ' replaced', F) end
   end
   F = new_world(1, true, { src = '\n' .. SM_SRC })
   expect(has(F, 'subject_no_stream: NOT applied (SubjectMatterComponent:') and has(F, 'is not the stock one'), 'A: moved file', F)
   F = new_world(1, true, { extra_fn = true })
   expect(has(F, 'subject_no_stream: NOT applied (SubjectMatterComponent has a function the stock class does not have (shout))'), 'A: extra function', F)
   F = new_world(1, true, { no_class = true })
   expect(has(F, 'subject_no_stream: NOT applied (SubjectMatterComponent not found)'), 'A: no class', F)
end
print('A ok')

-- B: random differential
local SUBJECTS = { 'u:chair', 'u:table', 'stonehearth:subjects:darkness', 'stonehearth:subjects:death', 'u:wolf', 'u:rug' }
local failures, total_ops, total_errors, total_marks, total_writes = 0, 0, 0, 0, 0
local function fail(seed, msg)
   failures = failures + 1
   if failures <= 5 then print('seed ' .. seed .. ': ' .. msg) end
end
local function strip(e) return (tostring(e):gsub('^[^:]*:%d+: ', '')) end

local function run_seed(seed)
   local S = new_world(seed, false)
   local F = new_world(seed, true)
   if not has(F, 'subject_no_stream: applied') then fail(seed, 'not applied: ' .. table.concat(F.modlog, ' / ')); return end
   local R = rng_new(seed)
   local function create(W, i, override)
      local e = { name = 'h' .. i, player_id = (i % 3 == 0) and nil or 'p1' }
      function e:trace_player_id(name) local tr = {}; function tr:on_changed(fn) return self end; function tr:destroy() W.T('untrace ' .. e.name) end; return tr end
      local o = W.SM()
      o._entity = e
      o._sv = {}
      local ds = { dead = false }
      function ds:mark_changed() if not self.dead then W.marks = W.marks + 1 end end   -- 0x1686460: a no-op once destroyed
      o.__saved_variables = ds
      o:initialize()
      o:create(override)
      o:activate()   -- as the engine does right after create (activate sets _active_lifetime_seconds)
      W.inst[i] = o
   end
   local function call(W, fn)
      local res = { pcall(fn, W) }
      if not res[1] then return 'ERR ' .. strip(res[2]) end
      local parts = {}
      for k = 2, #res do parts[#parts + 1] = enc(res[k], W) end
      return 'ok ' .. table.concat(parts, ',')
   end
   for i = 1, 4 do call(S, function(W) create(W, i) end); call(F, function(W) create(W, i) end) end
   for step = 1, OPS do
      total_ops = total_ops + 1
      local op = R.int(1, 100)
      local i = R.int(1, 4)
      local a, b, c = R.int(1, #SUBJECTS + 1), R.int(1, 6), R.int(1, 9)
      local fnix = R.int(1, 2)
      local adv = R.int(0, 60)
      local what, fn
      if op <= 40 then
         what = 'add_subject'
         fn = function(W)
            local o = W.inst[i]
            local subject = SUBJECTS[a]   -- a = #SUBJECTS + 1: nil (stock errors: table index is nil)
            local override = (b <= 2) and ((b == 1) and 1 or -1) or nil
            local optionals = (c <= 3) and { permanent = c == 1, unvarying = c ~= 3 } or ((c == 4) and {} or nil)
            return o:add_subject(subject, override, optionals)
         end
      elseif op <= 50 then
         what = 'override'
         fn = function(W)
            local o = W.inst[i]
            local ov = { subject = SUBJECTS[math.min(a, #SUBJECTS)], sentiment = (b % 3) - 1, permanent = c <= 4, unvarying = c % 2 == 0 }
            if b <= 4 then o:add_override(ov) else o:remove_override(ov) end
            return o:get_override(ov.subject)
         end
      elseif op <= 54 then what = 'clear_subjects'; fn = function(W) W.inst[i]:clear_subjects() end
      elseif op <= 57 then what = 'clear_overrides'; fn = function(W) W.inst[i]:clear_overrides() end
      elseif op <= 59 then what = 'reset'; fn = function(W) W.inst[i]:reset() end
      elseif op <= 64 then what = 'set_transform'; fn = function(W) W.inst[i]:set_sentiment_transform_fn(W.fns[fnix]) end
      elseif op <= 67 then what = 'unset_transform'; fn = function(W) W.inst[i]:unset_sentiment_transform_fn() end
      elseif op <= 75 then
         what = 'handlers'
         fn = function(W)
            local o = W.inst[i]
            if b == 1 then o:_on_darkness({}) elseif b == 2 then o:_on_interaction({ uri = SUBJECTS[math.min(a, #SUBJECTS)] })
            elseif b == 3 then o:_on_interaction({}) elseif b == 4 then o:_on_citizen_killed()
            else o:_on_pet_added({ pet = (c <= 6) and { get_uri = function() return 'u:wolf' end, gone = c == 6 } or nil }) end
         end
      elseif op <= 85 then
         what = 'readers'
         fn = function(W)
            local o = W.inst[i]
            if b <= 2 then return o:get_actives() elseif b <= 4 then return o:get_random_active()
            elseif b == 5 then return o:get_subject(SUBJECTS[math.min(a, #SUBJECTS)]) else return o:get_override(SUBJECTS[math.min(a, #SUBJECTS)]) end
         end
      elseif op <= 92 then what = 'time'; fn = function(W) W.time = W.time + adv * 3 end
      elseif op <= 93 then
         what = 'activate'   -- a second activate (a load path): more listeners, same data
         fn = function(W) local o = W.inst[i]; o:activate() end
      elseif op <= 95 then
         what = 'destroy'
         fn = function(W) local o = W.inst[i]; o:destroy(); o.__saved_variables.dead = true end
      else
         what = 'create'
         fn = function(W) create(W, i, (b <= 2) and { [SUBJECTS[1]] = { sentiment = 1, timestamp = 0, emote = 'happy', subject = SUBJECTS[1] } } or nil) end
      end
      local r1, r2 = call(S, fn), call(F, fn)
      if r1:sub(1, 3) == 'ERR' then
         total_errors = total_errors + 1
         local key = what .. ': ' .. r1:sub(5, 60)
         ERRS[key] = (ERRS[key] or 0) + 1
      end
      if r1 ~= r2 then fail(seed, string.format('step %d %s: S %s / F %s', step, what, r1, r2)); return end
      if #S.trace ~= #F.trace then fail(seed, string.format('step %d %s: side effects %d vs %d', step, what, #S.trace, #F.trace)); return end
      for k = 1, #S.trace do if S.trace[k] ~= F.trace[k] then fail(seed, string.format('step %d %s: %s vs %s', step, what, S.trace[k], F.trace[k])); return end end
      S.trace, F.trace = {}, {}
      if S.draws ~= F.draws then fail(seed, string.format('step %d %s: random draws %d vs %d', step, what, S.draws, F.draws)); return end
      for k = 1, 4 do
         local x, y = S.inst[k], F.inst[k]
         if enc(x._sv, S) ~= enc(y._sv, F) then fail(seed, string.format('step %d %s: _sv of h%d\n  S %s\n  F %s', step, what, k, enc(x._sv, S), enc(y._sv, F))); return end
         if enc(x._subject_overrides, S) ~= enc(y._subject_overrides, F) then fail(seed, string.format('step %d %s: overrides of h%d', step, what, k)); return end
      end
      if F.marks ~= 0 then fail(seed, string.format('step %d %s: F marked the datastore (%d)', step, what, F.marks)); return end
   end
   total_marks = total_marks + S.marks
   local st = F.mod._subject_no_stream
   total_writes = total_writes + st.writes
   -- every stock mark of a live datastore is one write in F (F also counts writes after a destroy, where stock's mark
   -- was a no-op): writes >= marks
   if st.writes < S.marks then fail(seed, string.format('writes %d < stock marks %d', st.writes, S.marks)) end
end
ERRS = {}   -- (global) error kinds passed through
for seed = 1, SEEDS do run_seed(seed) end
do
   local kinds = {}
   for k, n in pairs(ERRS) do kinds[#kinds + 1] = { k, n } end
   table.sort(kinds, function(x, y) return x[2] > y[2] end)
   for j = 1, math.min(6, #kinds) do print(string.format('  errors: %6d  %s', kinds[j][2], kinds[j][1])) end
end
print(string.format('%s: %d seeds x %d ops, %d errors passed through, %d stock marks, %d unmarked writes, %d failures%s',
      failures == 0 and 'PASS' or 'FAIL', SEEDS, OPS, total_errors, total_marks, total_writes, failures,
      MUT and (' (mutation ' .. MUT .. ')') or ''))
if failures > 0 or total_marks == 0 then os.exit(1) end
