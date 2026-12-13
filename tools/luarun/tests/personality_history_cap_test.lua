-- Offline test for personality_history_cap (base-game fix, on by default, a save-content change approved by the user
-- 2026-12-12; RC 3): the patched stock Personality component (patches\smod\stonehearth\components\personality\
-- personality_component.lua :5, :8, :38, :40, :164, :172) with our helper baked.lua. Stock _init_day (:162-171) puts the
-- finished day at the top of _sv._log every day a citizen gets a journal entry and nothing ever takes one out; nothing
-- reads _sv._log. The fix keeps the newest 10 days in _sv._log (after the insert in _init_day) and cuts a longer list from
-- a save once, in restore().
--  A. the file: the same line count as stock, only lines 5, 8, 38, 40, 164, 172 differ, every function head and end at
--     stock's line, restore at 38-39 and _init_day at 162-171 (debug.getinfo of the loaded chunk);
--  B. stock's and the patched component (each loaded as the game file, in a model of the game's sandbox: strict globals,
--     no debug.getupvalue) fed the same journal entries over 150 game days (days with none, days with up to 17 entries,
--     several citizens, 4 seeds): every day the patched _sv._log is stock's newest 10 (index 1 = the newest, entry for
--     entry), never longer than 10; todays_log and the rest of _sv the same as stock's; stock's list grows past 100;
--     the ran line; with ACE 0.9.6.23 (its class library and its _add_log_entry wrapper, mixed in as ACE does) the same;
--  C. the switch: false / 0 / "0" / "off" / "false" = stock (the full list, day for day); the helper missing (require
--     throws, or returns nil as the game's require does) = stock;
--     the slot lines (on / off) at the first game loop for restore and _init_day;
--  D. the load (radiant/lib/persistence.lua restore_data_store and the engine's order: initialize, saved data,
--     fixup_post_load, restore, activate): a save with 120 days shrinks to its newest 10 with mark_changed and the ran
--     line; a version-0 save (the TODAYS_LOG migration :18-27) shrinks after the migration, the same as stock's newest 10;
--     a save with 10 days or fewer and the switch off are left as they are (no mark_changed from restore); a missing
--     _log does not throw; after the load the days go on as stock's newest 10;
--  E. no pinned mod fix on this file (no mod in mods\ names it); the slot check with another function in the slot: left
--     and logged;
--  F. mutations (each must FAIL): offbyone (11 kept), wrongend (the newest cut), todays (todays_log's entries cut
--     instead of _log), noload (no trim in restore), nooff (the cap runs with the switch off), nilguard (the require
--     line without its nil guard).
-- Usage: luarun.exe <lua dll> personality_history_cap_test.lua <stock personality_component.lua>
--        <patched personality_component.lua> <baked.lua> [<ACE stonehearth_ace dir> | ""] [mutation]
local STOCK_PATH, PATCHED_PATH, BAKED_PATH, ACE_DIR, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
if ACE_DIR == '' then ACE_DIR = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, PATCHED_SRC, BAKED_SRC = read(STOCK_PATH), read(PATCHED_PATH), read(BAKED_PATH)
local ACE_SRC = ACE_DIR and read(ACE_DIR .. '/monkey_patches/ace_personality_component.lua')
local ACE_CLASSLIB_SRC = ACE_DIR and read(ACE_DIR .. '/radiant/lib/unclasslib.lua')
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local INSERT_CAP = "1, self._sv.todays_log) if stonehearth_expanded_baked_ok and stonehearth_expanded_baked.on('personality_history_cap') and stonehearth_expanded_cap_history(self._sv._log)"
if MUTATION == 'offbyone' then
   PATCHED_SRC = mutate(PATCHED_SRC, 'while #days > 10 do', 'while #days > 11 do')
elseif MUTATION == 'wrongend' then
   PATCHED_SRC = mutate(PATCHED_SRC, 'table.remove(days)', 'table.remove(days, 1)')
elseif MUTATION == 'todays' then
   PATCHED_SRC = mutate(PATCHED_SRC, INSERT_CAP, INSERT_CAP:gsub('cap_history%(self%._sv%._log%)', 'cap_history(self._sv.todays_log.entries)'))
elseif MUTATION == 'noload' then
   PATCHED_SRC = mutate(PATCHED_SRC, 'function Personality:restore() if stonehearth_expanded_baked_ok', 'function Personality:restore() if false and stonehearth_expanded_baked_ok')
elseif MUTATION == 'nooff' then
   PATCHED_SRC = mutate(PATCHED_SRC, INSERT_CAP, INSERT_CAP:gsub("stonehearth_expanded_baked%.on%('personality_history_cap'%)", 'true'))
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
local GAME_FILE = '@stonehearth/components/personality/personality_component.lua'
local SETTING = 'mods.stonehearth.stonehearth_expanded_personality_history_cap'

-- A: the file ---------------------------------------------------------------------------------------------------------------
do
   expect(#S_LINES == #P_LINES, 'A: same line count (' .. #S_LINES .. ' / ' .. #P_LINES .. ')')
   local differ = {}
   for i = 1, math.max(#S_LINES, #P_LINES) do
      if S_LINES[i] ~= P_LINES[i] then differ[#differ + 1] = i end
   end
   expect(table.concat(differ, ',') == '5,8,38,40,164,172', 'A: only lines 5, 8, 38, 40, 164, 172 differ (' .. table.concat(differ, ',') .. ')')
   for _, i in ipairs({ 5, 8, 40, 172 }) do expect(S_LINES[i] == '', 'A: stock line ' .. i .. ' is blank') end
   local moved = 0
   for i, l in ipairs(S_LINES) do
      if l:match('^function ') or l:match('^local function ') or l:match('^end') then
         if P_LINES[i] ~= l and not (i == 38 and P_LINES[i]:sub(1, #l) == l) then moved = moved + 1 end
      end
   end
   expect(moved == 0, 'A: every function head and end at stock\'s line (' .. moved .. ' moved)')
end

-- deep text of a value (keys sorted), to compare tables entry for entry
local function dump(t)
   if type(t) ~= 'table' then return type(t) == 'string' and string.format('%q', t) or tostring(t) end
   local keys = {}
   for k in pairs(t) do keys[#keys + 1] = k end
   table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
   local parts = {}
   for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(t[k]) end
   return '{' .. table.concat(parts, ',') .. '}'
end
local function deep_copy(t)
   if type(t) ~= 'table' then return t end
   local c = {}
   for k, v in pairs(t) do c[k] = deep_copy(v) end
   return c
end

-- the world: the game's sandbox and the parts of radiant / stonehearth the component uses ---------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local W
local function simple_class() local c = {}; c.__index = c; return c end
local ACE_CLASS
if ACE_DIR then
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(ACE_CLASSLIB_SRC, '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end

-- opts: cfg (the setting's value), no_helper (require of baked.lua fails), ace (ACE's class library + its mixin),
-- unnamed (the file loaded without a chunk name)
local function new_world(opts)
   opts = opts or {}
   W = { log = {}, loop = {}, rl = {}, marks = 0, date = { day = 1, month = 0, year = 1000 }, ran = 0 }
   local cfg = {}
   if opts.cfg ~= nil then cfg[SETTING] = opts.cfg end
   W.radiant = {
      log = { write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },   -- as the game's: fmt is a format
      util = { get_global_config = function(k, d) local v = cfg[k]; if v == nil then return d end return v end,
               merge_into_table = function(into, from) for k, v in pairs(from) do into[k] = v end return into end },   -- radiant/lib/util.lua:279-284
      entities = { get_display_name = function(e) return e.name end, get_custom_name = function(e) return e.custom end,
                   get_custom_data = function(e) return e.data end },
      shallow_copy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end return c end,   -- util.lua:685-691
      mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end,   -- util.lua:475-481
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
      events = { listen = function(sender, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.rl[#W.rl + 1] = function() if b then b(a) else a() end end end
                    return { destroy = function() end }
                 end },
   }
   W.stonehearth = {
      calendar = {
         get_date_data = function() return { day = W.date.day, month = W.date.month, year = W.date.year, hour = 8 } end,
         are_dates_equal = function(_, a, b) return a.day == b.day and a.month == b.month and a.year == b.year end,
         set_alarm = function() return { destroy = function() end } end,
      },
   }
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                                             -- drops the chunk name
   env.radiant, env.stonehearth = W.radiant, W.stonehearth
   env._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end } }
   env.class = opts.ace and ACE_CLASS or simple_class
   env._G = env
   W.env = setmetatable(env, {
      __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
      __newindex = function(_, k) error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end })
   W.B = setfenv(assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua')), W.env)()
   local real_ran = W.B.ran
   W.B.ran = function(name, what) W.ran = W.ran + 1; return real_ran(name, what) end
   W.classes = {}
   rawset(env, 'require', function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if opts.no_helper == 'nil' then return nil end                 -- the game's require (radiant/lib/env.lua:45-74)
         if opts.no_helper then error("module '" .. p .. "' not found") end
         return W.B
      end
      if p == 'stonehearth.components.personality.personality_component' then return W.current end   -- ACE's monkey patch
      error('require ' .. tostring(p))
   end)
   function W.load(src, stock)
      local chunk = opts.unnamed and assert(loadstring(src)) or assert(loadstring(src, GAME_FILE))
      local cls = setfenv(chunk, W.env)()
      if opts.ace then                                  -- stonehearth_ace_server.lua monkey_patching(): radiant.mixin
         W.current = cls
         local mix = setfenv(assert(loadstring(ACE_SRC, '@stonehearth_ace/monkey_patches/ace_personality_component.lua')), W.env)()
         W.radiant.mixin(cls, mix)
      end
      return cls
   end
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   function W.line(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   return W
end

local function saved_variables() return { mark_changed = function() W.marks = W.marks + 1 end } end
-- a new component (radiant.create_controller: the data store, initialize, activate)
local function new_comp(cls, entity)
   local c = setmetatable({}, cls)
   c._sv = { version = cls.get_version() }                 -- radiant/lib/persistence.lua initialize_data_store
   c.__saved_variables = saved_variables()
   c._entity = entity
   c:initialize()
   c:activate(entity)
   return c
end
-- a loaded component: initialize, the saved data (persistence.lua restore_data_store, sv tables off), fixup_post_load,
-- restore, activate (the engine's order, docs\load_time.md: restore on datastores after the data, then activate)
local function load_comp(cls, saved, entity)
   local c = setmetatable({}, cls)
   c._sv = { version = cls.get_version() }
   c.__saved_variables = saved_variables()
   c._entity = entity
   c:initialize()
   local saved_data = deep_copy(saved)
   for k, v in pairs(saved_data) do
      if k ~= 'version' then c._sv[k] = v end
   end
   saved_data.version = saved.version or 0
   if c.fixup_post_load and c._sv.version ~= saved_data.version then c:fixup_post_load(saved_data) end
   local marks = W.marks
   c:restore()
   c._restore_marks = W.marks - marks
   c:activate(entity)
   return c
end

local function lcg(seed)
   local s = seed
   return function(n) s = (s * 69069 + 1) % 4294967296; return 1 + math.floor(s / 65536) % n end   -- exact in doubles
end
local function next_day()
   local d = W.date
   d.day = d.day + 1
   if d.day > 28 then d.day, d.month = 1, d.month + 1 end
   if d.month > 11 then d.month, d.year = 0, d.year + 1 end
end
-- one game day for a set of component pairs: the same entries into each stock / patched pair, then midnight
local function play_day(pairs_, rnd)
   for _, pair in ipairs(pairs_) do
      local n = rnd(18) - 1
      if rnd(4) == 1 then n = 0 end
      for i = 1, n do
         local title, text = 'title_' .. W.date.day .. '_' .. i, 'text_' .. rnd(1000)
         local subs = { target = 'thing_' .. rnd(9) }
         local score = (rnd(3) == 1) and { score_mod = rnd(5) - 3 } or nil
         for _, c in ipairs(pair) do c:_add_log_entry(title, text, deep_copy(subs), score) end
      end
   end
   for _, pair in ipairs(pairs_) do for _, c in ipairs(pair) do c:_on_midnight() end end
   next_day()
end
-- _sv without _log
local function rest_of(sv) local c = {}; for k, v in pairs(sv) do if k ~= '_log' then c[k] = v end end return dump(c) end
-- the patched list is stock's newest `cap` days, entry for entry
local function newest_of(stock_log, patched_log, cap)
   if #patched_log ~= math.min(cap, #stock_log) then return false end
   for i = 1, #patched_log do
      if dump(patched_log[i]) ~= dump(stock_log[i]) then return false end
   end
   return true
end

-- B: stock vs patched over many days ------------------------------------------------------------------------------------------
local function run_b(tag, opts)
   for seed = 1, 4 do
      new_world(opts)
      local S, P = W.load(STOCK_SRC, true), W.load(PATCHED_SRC)
      local pairs_ = {}
      for k = 1, 3 do
         local ent = { name = 'citizen_' .. k, custom = (k == 2) and 'Ada' or nil, data = { k = k } }
         pairs_[k] = { new_comp(S, ent), new_comp(P, ent) }
      end
      local rnd = lcg(seed)
      local bad_days, max_len, max_stock, todays_ok, rest_ok, max_entries = 0, 0, 0, true, true, 0
      for _ = 1, 150 do
         play_day(pairs_, rnd)
         for _, pair in ipairs(pairs_) do
            local s, p = pair[1]._sv, pair[2]._sv
            if not newest_of(s._log, p._log, 10) then bad_days = bad_days + 1 end
            max_len, max_stock = math.max(max_len, #p._log), math.max(max_stock, #s._log)
            if dump(s.todays_log) ~= dump(p.todays_log) then todays_ok = false end
            if rest_of(s) ~= rest_of(p) then rest_ok = false end
            max_entries = math.max(max_entries, s.todays_log.entries and #s.todays_log.entries or 0)
         end
      end
      expect(bad_days == 0, tag .. ' seed ' .. seed .. ': every day the patched _log is stock\'s newest 10, entry for entry (' .. bad_days .. ' citizen-days differ)')
      expect(max_len == 10, tag .. ' seed ' .. seed .. ': the patched _log never longer than 10, and it reaches 10 (' .. max_len .. ')')
      expect(max_stock > 100, tag .. ' seed ' .. seed .. ': stock\'s _log grows past 100 (' .. max_stock .. ')')
      expect(todays_ok and max_entries > 10, tag .. ' seed ' .. seed .. ': todays_log the same as stock\'s every day, days with more than 10 entries included (' .. max_entries .. ')')
      expect(rest_ok, tag .. ' seed ' .. seed .. ': the rest of _sv the same as stock\'s')
      expect(W.line("baked: personality_history_cap: the oldest day of a citizen's day history was cut (the newest 10 are kept) (the first time)") ~= nil
             and W.ran > 100, tag .. ' seed ' .. seed .. ': the ran line (' .. W.ran .. ' cuts)')
      if opts and opts.ace then
         local e = pairs_[1][2]._sv._log[1] and pairs_[1][2]._sv._log[1].entries[1]
         expect(e and e.person_custom_data and e.person_custom_data.k == 1, tag .. ': ACE\'s _add_log_entry wrapper ran (person_custom_data)')
      end
   end
end
run_b('B', nil)
run_b('B unnamed chunk', { unnamed = true })
if ACE_DIR then run_b('B ACE', { ace = true }) else print('(no ACE dir: B ACE skipped)') end

-- C: the switch, the helper missing, the slot lines ---------------------------------------------------------------------------
local function run_c(tag, opts, want_off_line)
   new_world(opts)
   local S = W.load(STOCK_SRC, true)
   local loaded, P = pcall(W.load, PATCHED_SRC)
   expect(loaded, tag .. ": the patched file loads (" .. tostring(not loaded and P or "") .. ")")
   if not loaded then return end
   local ent = { name = 'citizen' }
   local pair = { new_comp(S, ent), new_comp(P, ent) }
   local rnd = lcg(21)
   local same = true
   for _ = 1, 80 do
      play_day({ pair }, rnd)
      if dump(pair[1]._sv) ~= dump(pair[2]._sv) then same = false end
   end
   expect(same and #pair[2]._sv._log > 40, tag .. ': stock\'s behaviour, the full list day for day (' .. #pair[2]._sv._log .. ' days)')
   expect(W.ran == 0, tag .. ': nothing cut, no ran line')
   W.game_loop()
   if want_off_line then
      expect(W.count('baked: personality_history_cap: off (' .. SETTING .. ' = ') == 2
             and W.line("stock's code runs; restore, stonehearth/components/personality/personality_component.lua:38-39: in its slot") ~= nil
             and W.line("stock's code runs; _init_day, stonehearth/components/personality/personality_component.lua:162-171: in its slot") ~= nil,
             tag .. ': the two off slot lines')
   end
end
for _, v in ipairs({ false, 0, '0', 'off', 'false' }) do run_c('C switch ' .. tostring(v), { cfg = v }, true) end
run_c('C helper missing (require throws)', { no_helper = true }, false)
run_c('C helper missing (the game\'s require returns nil)', { no_helper = 'nil' }, false)
do
   new_world({ no_helper = 'nil' })
   local loaded, P = pcall(W.load, PATCHED_SRC)
   local ok = false
   local c = loaded and setmetatable({ _sv = { _log = {} }, __saved_variables = saved_variables() }, P)
   if c then
      for i = 1, 30 do c._sv._log[i] = { n = i } end
      ok = pcall(c.restore, c)
   end
   expect(loaded and ok and #c._sv._log == 30 and #W.loop == 0, 'C helper nil: the file loads, restore is stock\'s, no slot check ('
          .. tostring(not loaded and P or 'loaded') .. ')')
end
do
   new_world()
   local P = W.load(PATCHED_SRC)
   expect(#W.loop == 1, 'C: one slot check waits for the first game loop')
   W.game_loop()
   expect(W.line('baked: personality_history_cap: on (restore, stonehearth/components/personality/personality_component.lua:38-39: in its slot)') ~= nil
          and W.line('baked: personality_history_cap: on (_init_day, stonehearth/components/personality/personality_component.lua:162-171: in its slot)') ~= nil,
          'C: the two on slot lines')
   local ri, ii = debug.getinfo(P.restore, 'S'), debug.getinfo(P._init_day, 'S')
   expect(ri.linedefined == 38 and ri.lastlinedefined == 39 and ii.linedefined == 162 and ii.lastlinedefined == 171,
          'A: restore at 38-39 and _init_day at 162-171 in the patched chunk')
   new_world({ cfg = 'maybe' })
   W.load(PATCHED_SRC)
   W.game_loop()
   expect(W.line('is not a switch value') ~= nil and W.count('baked: personality_history_cap: on (') == 2, 'C: an unknown value: on, one warning line')
end

-- D: the load -------------------------------------------------------------------------------------------------------------------
-- a stock save after `days` days (and the stock component that made it)
local function stock_save(days, seed)
   local S = W.load(STOCK_SRC, true)
   local ent = { name = 'citizen' }
   local s = new_comp(S, ent)
   local rnd = lcg(seed)
   for _ = 1, days do play_day({ { s } }, rnd) end
   return deep_copy(s._sv), ent
end
do
   new_world()
   local saved, ent = stock_save(170, 5)
   expect(#saved._log > 100, 'D: a stock save with a long history (' .. #saved._log .. ' days)')
   local S, P = W.load(STOCK_SRC, true), W.load(PATCHED_SRC)
   local s, p = load_comp(S, saved, ent), load_comp(P, saved, ent)
   expect(#s._sv._log == #saved._log, 'D: stock loads the whole list')
   expect(newest_of(saved._log, p._sv._log, 10) and #p._sv._log == 10, 'D: the patched load keeps the newest 10 of the save')
   expect(dump(p._sv.todays_log) == dump(saved.todays_log) and rest_of(p._sv) == rest_of(s._sv), 'D: todays_log and the rest of _sv as loaded')
   expect(p._restore_marks == 1 and s._restore_marks == 0, 'D: restore marks the change once (stock: never)')
   expect(W.line('baked: personality_history_cap: a saved day history longer than 10 days was cut to the newest 10 on load (the first time)') ~= nil,
          'D: the load ran line')
   -- the days go on: the patched list stays stock's newest 10
   local rnd, ok = lcg(77), true
   for _ = 1, 40 do
      play_day({ { s, p } }, rnd)
      if not newest_of(s._sv._log, p._sv._log, 10) or dump(s._sv.todays_log) ~= dump(p._sv.todays_log) then ok = false end
   end
   expect(ok and #s._sv._log > 120, 'D: after the load the days go on as stock\'s newest 10')
   -- a second load of the trimmed save: nothing to cut, no mark
   local again = load_comp(P, deep_copy(p._sv), ent)
   expect(again._restore_marks == 0 and #again._sv._log == 10, 'D: a save with 10 days: left, no mark_changed')
end
do
   -- a version-0 save: _sv.log with today at [1] (the TODAYS_LOG migration :18-27 moves it)
   new_world()
   local hist, ent = stock_save(90, 9)
   local old = { version = 0, substitutions = hist.substitutions, todays_events = {}, personality = hist.personality,
                 log = { deep_copy(hist.todays_log) } }
   for _, d in ipairs(hist._log) do old.log[#old.log + 1] = deep_copy(d) end
   local S, P = W.load(STOCK_SRC, true), W.load(PATCHED_SRC)
   local s, p = load_comp(S, old, ent), load_comp(P, old, ent)
   expect(#s._sv._log == #hist._log and dump(s._sv.todays_log) == dump(hist.todays_log) and s._sv.log == nil, 'D old: stock\'s migration (' .. #s._sv._log .. ' days)')
   expect(newest_of(s._sv._log, p._sv._log, 10) and #p._sv._log == 10 and dump(p._sv.todays_log) == dump(s._sv.todays_log) and p._sv.log == nil,
          'D old: the patched load migrates, then keeps the newest 10')
end
do
   new_world({ cfg = 'off' })
   local saved, ent = stock_save(120, 6)
   local P = W.load(PATCHED_SRC)
   local p = load_comp(P, saved, ent)
   expect(#p._sv._log == #saved._log and #saved._log > 60 and p._restore_marks == 0 and W.ran == 0, 'D switch off: the save loads as it is')
   new_world()
   local short, ent2 = stock_save(9, 6)
   P = W.load(PATCHED_SRC)
   p = load_comp(P, short, ent2)
   expect(#p._sv._log == #short._log and #short._log <= 10 and p._restore_marks == 0 and W.ran == 0, 'D: a short history: left (' .. #short._log .. ' days)')
   local c = setmetatable({ _sv = {}, __saved_variables = saved_variables() }, P)
   local ok = pcall(c.restore, c)
   expect(ok, 'D: restore with no _log does not throw')
end

-- E: no pin, another holder ---------------------------------------------------------------------------------------------------
do
   new_world()
   local P = W.load(PATCHED_SRC)
   local other = setfenv(assert(loadstring('return function(self, day) end', '@some_mod/personality_patch.lua')), W.env)()
   P._init_day = other
   W.game_loop()
   expect(P._init_day == other and W.line('baked: personality_history_cap: NOT in its slot: _init_day is held by some_mod/personality_patch.lua:1-1') ~= nil,
          'E: another mod\'s function in the slot: left, logged')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
