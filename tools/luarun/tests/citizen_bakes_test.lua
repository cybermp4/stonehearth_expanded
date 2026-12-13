-- citizen_bakes_test.lua - offline test of the citizen fixes baked into stock files (RC 3 round 3, package P8):
--   harvest_full_basket   ai/actions/harvest_crop_adjacent.lua _can_carry_more (a harvest that fills the basket exactly)
--   trap_perk             components/trapping/bait_trap_component.lua arm (the catch perk on a trap that is still armed)
--   trap_data_guard       the same file, try_trap (a critter without bait trap data; no switch)
--   buff_unstack          components/buffs/buffs_component.lua remove_buff (one reference at a time)
--   score_per_citizen     components/score/score_component.lua _add_or_update_score_data (each entity its own scores)
--   score_removal_update  services/server/score/player_score_data.lua remove_entity_from_score (town average / median)
--   happiness_dirty       components/happiness/happiness_component.lua (a "thoughts changed" flag per citizen)
--   buff_restore_once     data/buffs/scripts/periodic_health_modification.lua, data/buffs/tentacle_snared/
--                         tentacle_snared_debuff.lua on_buff_added (no first pulse / alert again for a loaded buff)
--   deity_day_restore     data/buffs/deity_town_bonus/{health,hero,muse,peasant,racing,wisdom}_day/*_day_buff.lua
--   prime_traits_reroll   services/server/population/population_faction.lua (embark rerolls keep first traits unique)
-- Loaded as the game loads them: each file (or its functions at their own lines) in a chunk named like the game file,
-- in a model of the game's sandbox (strict globals, debug with getinfo / traceback / getlocal only, a loadstring that
-- drops the chunk name), with the real helper patches\smod_new\stonehearth\stonehearth_expanded\baked.lua.
--  A. every file: stock's line count, only the expected lines differ, every function head / end at stock's line, the
--     changed lines carry our marker and no other mod's name or fix numbers (the twin file names in own() aside);
--  B. stock and the patched code on the same inputs: the same results where stock was right, the fixed result where
--     it was not (each case below);
--  C. each switch off: stock's results; a fix without a switch reads no setting;
--  D. the pins on these files: the pinned functions keep stock's lines (the spans themselves: baked_lines_test);
--  E. the slot check: a function from the twin file named in own() over ours is taken back at the first game loop;
--     with ACE where ACE replaces or wraps the function: left; buff_unstack / score_removal_update name no twin: left;
--  F. mutations (each must FAIL): shared_dirty | no_copy | no_store | restore_pulses | day_restore | prime_reset |
--     perk_skip | trap_guard | harvest_ge | score_wrong_args | tentacle_repost
--  G. the helper missing (the game's require gives nil, or raises): every file loads and registers nothing
-- Usage: luarun.exe <lua dll> citizen_bakes_test.lua <stock stonehearth dir> <patched dir> <baked.lua> <ACE dir or ""> [mutation]
--   (<patched dir> = patches\smod, <baked.lua> = patches\smod_new\stonehearth\stonehearth_expanded\baked.lua; with an ACE dir the ACE parts run too: ACE's _assign_citizen_traits, its buff wrapper)
local STOCK_DIR, PATCHED_DIR, BAKED_FILE, ACE_DIR, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
if ACE_DIR == '' then ACE_DIR = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end

local DAYS = { 'health', 'hero', 'muse', 'peasant', 'racing', 'wisdom' }
local FILES = {
   harvest = 'ai/actions/harvest_crop_adjacent.lua',
   trap = 'components/trapping/bait_trap_component.lua',
   buffs = 'components/buffs/buffs_component.lua',
   score = 'components/score/score_component.lua',
   pscore = 'services/server/score/player_score_data.lua',
   happiness = 'components/happiness/happiness_component.lua',
   phm = 'data/buffs/scripts/periodic_health_modification.lua',
   tentacle = 'data/buffs/tentacle_snared/tentacle_snared_debuff.lua',
   pop = 'services/server/population/population_faction.lua',
}
for _, d in ipairs(DAYS) do FILES[d] = 'data/buffs/deity_town_bonus/' .. d .. '_day/' .. d .. '_day_buff.lua' end
local CHANGED = {
   harvest = '3,174,176,179,181', trap = '6,87,91,168,180,189', buffs = '3,90,103', score = '7,51,100', pscore = '9,75,76,80',
   happiness = '28,33,393,426,680,682,879,915,923,927,952', phm = '4,17,21', tentacle = '8,27,42',
   pop = '5,7,9,22,349,355,360,634,664,997,998,1002',
   health = '2,4,10', racing = '2,4,10', wisdom = '2,4,10', hero = '2,4,12', muse = '2,4,12', peasant = '2,4,12',
}
local S, P = {}, {}
for k, rel in pairs(FILES) do S[k] = read(STOCK_DIR .. '/' .. rel); P[k] = read(PATCHED_DIR .. '/stonehearth/' .. rel) end
local BAKED_SRC = read(BAKED_FILE)

local function mutate(key, from, to)
   local src = P[key]
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   P[key] = src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local MUTATIONS = {
   shared_dirty = { 'happiness', 'local function stonehearth_expanded_dirty(self) local t = self._stonehearth_expanded_dirty',
                    'local stonehearth_expanded_one = {} local function stonehearth_expanded_dirty(self) local t = stonehearth_expanded_one' },
   no_copy = { 'score', 'score_data = radiant.deep_copy(score_data)', 'score_data = score_data' },
   no_store = { 'buffs', 'then self._sv.ref_counts[uri] = ref_count self.__saved_variables', 'then local _ = ref_count self.__saved_variables' },
   restore_pulses = { 'phm', 'pulse_immediately and buff._is_restore and', 'pulse_immediately and false and' },
   day_restore = { 'health', 'if buff._is_restore and', 'if false and' },
   prime_reset = { 'pop', 'self._prime_traits = stonehearth_expanded_other_primes(self, citizen)', 'self._prime_traits = {}' },
   perk_skip = { 'trap', 'if self._sv.is_armed and self._sv.increased_trap_chance == 0', 'if false and self._sv.is_armed' },
   trap_guard = { 'trap', 'if not data or data.catch_chance == nil then', 'if false then' },
   harvest_ge = { 'harvest', 'self._spawn_count > stacks_component:get_max_stacks()) or (not', 'self._spawn_count >= stacks_component:get_max_stacks()) or (not' },
   score_wrong_args = { 'pscore', "self:_update_median(self._sv.player_id, category, 'aggregate_median')", 'self:_update_median(category)' },
   tentacle_repost = { 'tentacle', 'if buff._is_restore and', 'if false and' },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   mutate(m[1], m[2], m[3])
end

local OTHER = ('aoc'):upper()                                    -- the other mod's name (no changed line may carry it)
local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- A: the files ------------------------------------------------------------------------------------------------------------
do
   local keys = {}
   for k in pairs(FILES) do keys[#keys + 1] = k end
   table.sort(keys)
   for _, k in ipairs(keys) do
      local sl, pl = lines_of(S[k]), lines_of(P[k])
      expect(#sl == #pl, 'A: ' .. k .. ': same line count (' .. #sl .. ' / ' .. #pl .. ')')
      local differ, moved, foreign = {}, 0, {}
      for i = 1, math.max(#sl, #pl) do
         if sl[i] ~= pl[i] then
            differ[#differ + 1] = i
            local l = (pl[i] or ''):gsub("'v%d+_[%w_]+%.lua'", '')
            if not l:find('stonehearth_expanded', 1, true) or l:find(OTHER, 1, true) or l:find('V%-%d') then foreign[#foreign + 1] = i end
         end
      end
      for i, l in ipairs(sl) do
         if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and pl[i] ~= l then moved = moved + 1 end
      end
      expect(table.concat(differ, ',') == CHANGED[k] or MUTATION ~= nil, 'A: ' .. k .. ': only lines ' .. CHANGED[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
      expect(moved == 0, 'A: ' .. k .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
      expect(#foreign == 0, 'A: ' .. k .. ': changed lines carry our marker, no other mod\'s name or fix number (' .. table.concat(foreign, ',') .. ')')
   end
end

-- the game's sandbox and a world ------------------------------------------------------------------------------------------
local DECLARED = { 'string', 'table', 'math', 'coroutine', 'pairs', 'ipairs', 'next', 'type', 'tostring', 'tonumber', 'select',
                   'unpack', 'pcall', 'xpcall', 'error', 'assert', 'rawget', 'rawset', 'rawequal', 'setmetatable',
                   'getmetatable', 'print' }
local function game_env(vals, allow)
   local env = {}
   for _, k in ipairs(DECLARED) do env[k] = _G[k] end
   env.debug = { getinfo = debug.getinfo, traceback = debug.traceback, getlocal = debug.getlocal }   -- (check_sandbox.lua)
   env.loadstring = function(s) return loadstring(s) end                 -- the game's loadstring drops the chunk name
   for k, v in pairs(vals) do env[k] = v end
   env._G = env
   return setmetatable(env, {
      __index = function(_, k) error("variable '" .. tostring(k) .. "' is not declared", 2) end,
      __newindex = function(t, k, v) if allow and allow[k] then rawset(t, k, v) else error("assign to undeclared variable '" .. tostring(k) .. "'", 2) end end })
end
local function deep_copy(t)                                               -- radiant/lib/util.lua:693-705
   local copy = {}
   for k, v in pairs(t) do if type(v) == 'table' then v = deep_copy(v) end copy[k] = v end
   return copy
end
local KEY = 'mods.stonehearth.stonehearth_expanded_'
local function class_stub() return {} end
local function new_world(cfg, ace)
   local W = { log = {}, cfg = cfg or {}, loop = {}, reads = {}, events = {} }
   W.radiant = {
      log = { write_ = function(_, _, fmt, ...) W.log[#W.log + 1] = string.format(fmt, ...) end },
      util = { get_global_config = function(k, d) W.reads[k] = (W.reads[k] or 0) + 1; local v = W.cfg[k]; if v == nil then return d end return v end,
               table_indexof = function(t, x) for i, v in ipairs(t) do if v == x then return i end end return -1 end },
      on_game_loop_once = function(_, cb) W.loop[#W.loop + 1] = cb end,
      events = { listen = function() return { destroy = function() end } end,
                 trigger_async = function(_, ev, data) W.events[#W.events + 1] = { ev, data } end },
      deep_copy = deep_copy,
      class = class_stub,
   }
   local benv = game_env({ radiant = W.radiant, require = function(p) error('require ' .. tostring(p)) end })
   if ace then rawset(benv, 'stonehearth_ace', {}) end
   W.B = setfenv(assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua')), benv)()
   W.req = function(p) if p == 'stonehearth.stonehearth_expanded.baked' then return W.B end error('require ' .. tostring(p)) end
   function W.game_loop() local l = W.loop; W.loop = {}; for _, cb in ipairs(l) do cb({}) end end
   function W.count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
   -- slot lines that took a function back from a twin file (named by its file name)
   function W.took(file) local n = 0; for _, l in ipairs(W.log) do if l:find(': took it back from ', 1, true) and l:find(file, 1, true) then n = n + 1 end end return n end
   function W.line(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
   return W
end
-- loads a whole file in the sandbox (W.req is looked up at each require, so a test may wrap it before loading)
local function load_file(W, src, rel, vals, allow)
   local v = { radiant = W.radiant, require = function(p) return W.req(p) end, class = class_stub }
   for k, x in pairs(vals or {}) do v[k] = x end
   local fn = assert(loadstring(src, '@stonehearth/' .. rel))
   return setfenv(fn, game_env(v, allow))()
end
-- only the given line ranges of a file, every line at its own number (the rest blank)
local function load_ranges(W, src, rel, ranges, vals)
   local lines, out = lines_of(src), {}
   for i = 1, #lines do out[i] = '' end
   for _, r in ipairs(ranges) do for i = r[1], r[2] do out[i] = lines[i] end end
   local v = { radiant = W.radiant, require = function(p) return W.req(p) end, class = class_stub }
   for k, x in pairs(vals or {}) do v[k] = x end
   local fn = assert(loadstring(table.concat(out, '\n'), '@stonehearth/' .. rel))
   return setfenv(fn, game_env(v))()
end
local function new(cls, fields) local o = fields or {}; return setmetatable(o, { __index = cls }) end
local function saved() return { mark_changed = function() end } end
-- a function from the twin file over a slot (a chunk named like the game names that mod's patch files)
local function twin_fn(file) return assert(loadstring('return function(...) return "twin" end', '@mods/aoc/patches/' .. file))() end
local OFF = function(name) return { [KEY .. name] = false } end

-- harvest_full_basket ------------------------------------------------------------------------------------------------------
do
   local R = { _radiant = { csg = { Point3 = {} }, om = { Entity = {} } } }
   local function table_of(src, cfg)
      local W = new_world(cfg)
      local H = load_file(W, src, FILES.harvest, R)
      local out = {}
      for max = 1, 6 do for stacks = 0, max do for spawn = 1, 3 do
         local sc = { get_stacks = function() return stacks end, get_max_stacks = function() return max end }
         local carrying = { get_component = function(_, n) return n == 'stonehearth:stacks' and sc or nil end }
         out[#out + 1] = { stacks, spawn, max, H._can_carry_more(new(H, { _spawn_count = spawn }), {}, carrying) }
      end end end
      local none = H._can_carry_more(new(H, { _spawn_count = 1 }), {}, { get_component = function() return nil end })
      W.game_loop()
      return out, none, W, H
   end
   local st, st_none = table_of(S.harvest)
   local on, on_none, Won, H = table_of(P.harvest)
   local off, off_none, Woff = table_of(P.harvest, OFF('harvest_full_basket'))
   local ok_st, ok_on, ok_off = true, true, true
   for i, r in ipairs(st) do
      local s, n, m = r[1], r[2], r[3]
      if r[4] ~= (s + n < m) then ok_st = false end
      if on[i][4] ~= (s + n <= m) then ok_on = false end
      if off[i][4] ~= r[4] then ok_off = false end
   end
   expect(ok_st, 'harvest B: stock takes a harvest only while it stays below the max (the premise)')
   expect(ok_on, 'harvest B: patched takes every harvest that fits, the one that fills the basket exactly too')
   expect(ok_off, 'harvest C: switch off = stock')
   expect(st_none == false and on_none == false and off_none == false, 'harvest B: no stacks component: false in all')
   expect(Won.count('baked: harvest_full_basket: a basket took the harvest that fills it to its max (the first time)') == 1, 'harvest: ran line')
   expect(Won.count('baked: harvest_full_basket: on (_can_carry_more, stonehearth/ai/actions/harvest_crop_adjacent.lua:172-180: in its slot)') == 1, 'harvest: slot line on')
   expect(Woff.count('baked: harvest_full_basket: off (' .. KEY .. 'harvest_full_basket = false') == 1 and Woff.count('a basket took') == 0, 'harvest C: off line, no ran line')
   local info = debug.getinfo(H._harvest_one_time, 'S')
   expect(info.linedefined == 65 and info.lastlinedefined == 124, 'harvest D: _harvest_one_time at 65-124 (bugfix pin)')
   local W = new_world()
   local H2 = load_file(W, P.harvest, FILES.harvest, R)
   local ours = H2._can_carry_more
   H2._can_carry_more = twin_fn('v1053_harvestfit.lua')
   W.game_loop()
   expect(rawget(H2, '_can_carry_more') == ours and W.count('baked: harvest_full_basket: on (_can_carry_more, ') == 1
          and W.took('v1053_harvestfit.lua') == 1, 'harvest E: the twin taken back')
end

-- trap_perk / trap_data_guard -----------------------------------------------------------------------------------------------
do
   local function trap_world(src, cfg, rolls)
      local W = new_world(cfg)
      local idx = 0
      local rng = { get_real = function() idx = idx + 1; return rolls and rolls[idx] or 0.5 end }
      W.radiant.entities = { get_json = function() return { range = 16 } end,
                             get_entity_data = function(target) return target.data end }
      W.radiant.effects = { run_effect = function() end }
      local T = load_file(W, src, FILES.trap, { _radiant = { csg = { Point3 = { zero = {} } }, math = { get_default_rng = function() return rng end } } })
      local function new_trap()
         local t = new(T, { _sv = {}, __saved_variables = saved(), _entity = { add_component = function() return { set_model_variant = function() end } end } })
         t:initialize()
         t.trigger = function(self, e) self._sv.is_armed = false; self._sv.trapped_entity = e end   -- (the trap's effects)
         return t
      end
      return W, T, new_trap
   end
   local function trapper(perk)
      return { is_valid = function() return true end,
               get_component = function(_, n) if n == 'stonehearth:job' then return { curr_job_has_perk = function(_, p) return perk and p == 'trapper_critter_enhancement' end } end end }
   end
   local function arm_cases(src, cfg)
      local W, T, new_trap = trap_world(src, cfg)
      local out = {}
      local t = new_trap(); t:arm(trapper(true)); out[1] = t._sv.increased_trap_chance             -- a new trap, perk
      t = new_trap(); t:arm(trapper(false)); out[2] = t._sv.increased_trap_chance                  -- a new trap, no perk
      t = new_trap(); t._sv.is_armed = false; t:arm(trapper(true)); out[3] = t._sv.increased_trap_chance   -- re-armed, perk
      t = new_trap(); t._sv.increased_trap_chance = 0.25; t:arm(trapper(false)); out[4] = t._sv.increased_trap_chance
      t = new_trap(); t:arm({ is_valid = function() return true end, get_component = function() return nil end }); out[5] = t._sv.increased_trap_chance
      W.game_loop()
      return out, W
   end
   local st = arm_cases(S.trap)
   local on, Won = arm_cases(P.trap)
   local off, Woff = arm_cases(P.trap, OFF('trap_perk'))
   expect(st[1] == 0 and st[3] == 0.25, 'trap_perk B: stock: a new trap never gets the perk, a re-armed one does (the premise)')
   expect(on[1] == 0.25 and on[2] == 0 and on[3] == 0.25 and on[4] == 0.25 and on[5] == 0, 'trap_perk B: patched: the perk on a new trap too, the rest as stock')
   expect(st[2] == on[2] and st[3] == on[3] and st[4] == on[4] and st[5] == on[5], 'trap_perk B: the other cases equal stock')
   expect(off[1] == st[1] and off[2] == st[2] and off[3] == st[3] and off[4] == st[4] and off[5] == st[5], 'trap_perk C: switch off = stock')
   expect(Won.count('baked: trap_perk: a trap set by a trapper with the catch perk got its +0.25 catch chance (the first time)') == 1, 'trap_perk: ran line')
   expect(Won.count('baked: trap_perk: on (arm, stonehearth/components/trapping/bait_trap_component.lua:72-90: in its slot)') == 1, 'trap_perk: slot line')
   expect(Woff.count('baked: trap_perk: off (') == 1, 'trap_perk C: off line')
   local function try_cases(src, cfg)
      local W, T, new_trap = trap_world(src, cfg, { 0.3, 0.9, 0.9, 0.05, 0.9, 0.9, 0.9, 0.1, 0.9 })
      local res = {}
      local targets = {
         { data = { catch_chance = 0.5, trigger_trap_on_failure_chance = 0.2 } },   -- 0.3 < 0.5: caught
         { data = { catch_chance = 0.5, trigger_trap_on_failure_chance = 0.2 } },   -- 0.9: not caught, 0.9: not triggered
         { data = nil },                                                            -- no bait trap data
         { data = { trigger_trap_on_failure_chance = 0.2 } },                       -- no catch chance
         { data = { catch_chance = 0.5 } },                                         -- caught
         { data = { catch_chance = 0.5 } },                                         -- not caught, no failure chance
      }
      for i, target in ipairs(targets) do
         local t = new_trap()
         local ok, r = pcall(t.try_trap, t, target)
         res[i] = ok and tostring(r) or 'error'
      end
      W.game_loop()
      return res, W
   end
   local ts = try_cases(S.trap)
   local tp, Wt = try_cases(P.trap)
   local to, Wto = try_cases(P.trap, OFF('trap_data_guard'))
   expect(ts[1] == 'true' and ts[2] == 'false' and ts[3] == 'error' and ts[4] == 'error' and ts[6] == 'error', 'trap_data_guard B: stock errors without the data (the premise: ' .. table.concat(ts, ' ') .. ')')
   expect(tp[1] == ts[1] and tp[2] == ts[2] and tp[3] == 'false' and tp[4] == 'false' and tp[6] == 'false', 'trap_data_guard B: patched: no catch without the data, the rest as stock (' .. table.concat(tp, ' ') .. ')')
   expect(to[3] == 'false' and Wto.reads[KEY .. 'trap_data_guard'] == nil, 'trap_data_guard C: no switch: no setting read, the guard runs')
   expect(Wt.count('baked: trap_data_guard: a critter without bait trap data') == 1, 'trap_data_guard: ran line')
   expect(Wt.count('baked: trap_data_guard: on (no switch; try_trap, stonehearth/components/trapping/bait_trap_component.lua:165-188: in its slot)') == 1, 'trap_data_guard: slot line')
   local _, T = trap_world(P.trap)
   local info = debug.getinfo(T.release, 'S')
   expect(info.linedefined == 125 and info.lastlinedefined == 145, 'trap D: release at 125-145 (bugfix pin)')
   local W, T2 = trap_world(P.trap)
   local ours = T2.arm
   T2.arm = twin_fn('v1054_trapperk.lua')
   W.game_loop()
   expect(rawget(T2, 'arm') == ours and W.took('v1054_trapperk.lua') == 1, 'trap_perk E: the twin taken back')
end

-- buff_unstack -------------------------------------------------------------------------------------------------------------
do
   local function buffs_world(src, cfg, ace)
      local W = new_world(cfg, ace)
      W.radiant.resources = { load_json = function() return {} end }
      W.radiant.create_controller = function(_, entity, uri)
         return { uri = uri, destroyed = false, destroy = function(self) self.destroyed = true end, on_repeat_add = function() return false end }
      end
      local req = W.req
      W.req = function(p) if p == 'components.buffs.buff' or p == 'components.attributes.attribute_modifier' then return {} end return req(p) end
      local BC = load_file(W, src, FILES.buffs, nil, { Buff = true, AttributeModifier = true })
      W.req = req
      local function comp() local c = new(BC, { _sv = {}, __saved_variables = saved(), _entity = {} }); c:initialize(); return c end
      return W, BC, comp
   end
   local function script(src, cfg)
      local W, BC, comp = buffs_world(src, cfg)
      local c, out = comp(), {}
      local u = 'stonehearth:buffs:x'
      local b = c:add_buff(u); c:add_buff(u)
      c:remove_buff(u); out[#out + 1] = tostring(c:has_buff(u)) .. tostring(b.destroyed)
      c:remove_buff(u); out[#out + 1] = tostring(c:has_buff(u)) .. tostring(b.destroyed)
      local c2 = comp(); local b2 = c2:add_buff(u); c2:remove_buff(u); out[#out + 1] = tostring(c2:has_buff(u)) .. tostring(b2.destroyed)
      local c3 = comp(); local b3 = c3:add_buff(u); c3:add_buff(u); c3:add_buff(u); c3:remove_buff(u, true)
      out[#out + 1] = tostring(c3:has_buff(u)) .. tostring(b3.destroyed)
      local c4 = comp(); c4:remove_buff(u); out[#out + 1] = tostring(c4:has_buff(u))
      W.game_loop()
      return table.concat(out, ' '), W
   end
   local st = script(S.buffs)
   local on, Won = script(P.buffs)
   local off, Woff = script(P.buffs, OFF('buff_unstack'))
   expect(st == 'truefalse truefalse falsetrue falsetrue nil', 'buff_unstack B: stock: a buff added twice never goes one reference at a time (the premise; ' .. st .. ')')
   expect(on == 'truefalse falsetrue falsetrue falsetrue nil', 'buff_unstack B: patched: added twice, removed twice: gone (' .. on .. ')')
   expect(off == st, 'buff_unstack C: switch off = stock')
   expect(Won.count('baked: buff_unstack: one reference of a buff added more than once was removed (the first time)') == 1, 'buff_unstack: ran line')
   expect(Won.count('baked: buff_unstack: on (remove_buff, stonehearth/components/buffs/buffs_component.lua:83-102: in its slot)') == 1, 'buff_unstack: slot line')
   expect(Woff.count('baked: buff_unstack: off (') == 1, 'buff_unstack C: off line')
   local W, BC = buffs_world(P.buffs)
   for f, span in pairs({ add_buff = { 40, 76 }, remove_buff = { 83, 102 }, destroy = { 34, 38 }, restore = { 23, 32 }, has_buff = { 78, 81 } }) do
      local i = debug.getinfo(BC[f], 'S')
      expect(i.linedefined == span[1] and i.lastlinedefined == span[2], 'buff_unstack D: ' .. f .. ' at ' .. span[1] .. '-' .. span[2] .. ' (aifix pet_friend_scan pins)')
   end
   local ours = BC.remove_buff
   BC.remove_buff = twin_fn('invisible_wins.lua')
   W.game_loop()
   expect(rawget(BC, 'remove_buff') ~= ours and W.count('baked: buff_unstack: NOT in its slot: remove_buff is held by mods/aoc/patches/invisible_wins.lua') == 1, 'buff_unstack E: a mixed file (not listed) is left')
   local Wa, BCa = buffs_world(P.buffs, nil, true)
   BCa.remove_buff = assert(loadstring('return function() end', '@stonehearth_ace/monkey_patches/ace_buffs_component.lua'))()
   Wa.game_loop()
   expect(Wa.count('baked: buff_unstack: NOT in its slot: remove_buff is held by stonehearth_ace/monkey_patches/ace_buffs_component.lua') == 1, 'buff_unstack E: ACE\'s function is left')
end

-- score_per_citizen -----------------------------------------------------------------------------------------------------
do
   local JSON_SRC = { raw_food = { starting_score = 50, weight = 1, contributes_to = 'food', max = 100, min = 1 },
                      nutrition = { starting_score = 50, weight = 4, contributes_to = 'food', max = 100, min = 1 },
                      food = { starting_score = 50, weight = 1, max = 100, min = 1 }, safety = { starting_score = 40, weight = 1, max = 100, min = 1 } }   -- (base_human.json:307-)
   local function score_world(src, cfg)
      local W = new_world(cfg)
      W.json = deep_copy(JSON_SRC)                                  -- one table for every entity of the uri (load_json's cache)
      W.radiant.entities = { get_json = function() return W.json end }
      W.calls = {}
      local SH = { constants = { score = { DEFAULT_VALUE = 50, DEFAULT_MAX = 100, DEFAULT_MIN = 0 } },
                   score = { change_score = function(_, e, key, reason, v) W.calls[#W.calls + 1] = e.id .. key .. reason .. v end },
                   personality = { log_journal_entry = function() end } }
      local SC = load_file(W, src, FILES.score, { stonehearth = SH })
      local function comp(id) local c = new(SC, { _sv = {}, __saved_variables = saved(), _entity = { id = id } }); c:initialize(); return c end
      return W, SC, comp
   end
   local function script(src, cfg)
      local W, SC, comp = score_world(src, cfg)
      local a, b = comp('a'), comp('b')
      a:activate(); b:activate()
      a:change_score('nutrition', 30); b:change_score('raw_food', -20)
      local out = { a:get_score('nutrition'), b:get_score('nutrition'), a:get_score('raw_food'), b:get_score('raw_food') }
      -- a load: each entity's saved scores (its own tables), then activate with the shared JSON again
      local c, d = comp('c'), comp('d')
      local function saved_sv(nut)                              -- what a save holds: each entity's own tables
         return { scores = { raw_food = { score = 50, starting_score = 50, weight = 1, contributes_to = 'food', max = 100, min = 1 },
                             nutrition = { score = nut, starting_score = 50, weight = 4, contributes_to = 'food', max = 100, min = 1 },
                             food = { score = (50 + 4 * nut) / 5, starting_score = 50, weight = 1, max = 100, min = 1 },
                             safety = { score = 40, starting_score = 40, weight = 1, max = 100, min = 1 } },
                  _contributes_to = { food = { 'raw_food', 'nutrition' } } }
      end
      c._sv, d._sv = saved_sv(90), saved_sv(10)
      c:activate(); d:activate()
      out[#out + 1] = c:get_score('nutrition'); out[#out + 1] = d:get_score('nutrition')
      out[#out + 1] = tostring(W.json.nutrition.score)
      W.game_loop()
      return table.concat(out, ' '), W
   end
   local st = script(S.score)
   local on, Won = script(P.score)
   local off, Woff = script(P.score, OFF('score_per_citizen'))
   expect(st == '80 80 30 30 10 10 10', 'score_per_citizen B: stock: every entity of a uri shares one score per key, after a load the last loaded (the premise; ' .. st .. ')')
   expect(on == '80 50 50 30 90 10 nil', 'score_per_citizen B: patched: each entity its own scores, the JSON untouched (' .. on .. ')')
   expect(off == st, 'score_per_citizen C: switch off = stock')
   expect(Won.count('baked: score_per_citizen: on (_add_or_update_score_data, stonehearth/components/score/score_component.lua:50-99: in its slot)') == 1, 'score_per_citizen: slot line')
   expect(Woff.count('baked: score_per_citizen: off (') == 1, 'score_per_citizen C: off line')
   local W, SC = score_world(P.score)
   local ours = SC._add_or_update_score_data
   SC._add_or_update_score_data = twin_fn('v110_wins.lua')
   W.game_loop()
   expect(rawget(SC, '_add_or_update_score_data') == ours and W.took('v110_wins.lua') == 1, 'score_per_citizen E: the twin taken back')
end

-- score_removal_update ----------------------------------------------------------------------------------------------------
do
   local function smap()
      local m = { t = {} }
      function m:add(k, v) self.t[k] = v end
      function m:get(k) return self.t[k] end
      function m:contains(k) return self.t[k] ~= nil end
      return m
   end
   local function ent(id) return { id = id, player = 'player_1', get_id = function() return id end, is_valid = function() return true end } end
   local function pscore_world(src, cfg)
      local W = new_world(cfg)
      local citizens = {}
      local pop = {}
      function pop:get_citizen_count() local n = 0; for _ in pairs(citizens) do n = n + 1 end return n end
      function pop:is_citizen(e) return citizens[e:get_id()] ~= nil end
      function pop:get_citizens() return { each = function() return pairs(citizens) end } end
      local SH = { population = { get_population = function(_, p) if p == 'player_1' or (type(p) == 'table' and p.player == 'player_1') then return pop end return nil end } }
      W.radiant.set_realtime_timer = function() return { destroy = function() end } end
      W.radiant.verify = function() end
      local PSD = load_file(W, src, FILES.pscore, { stonehearth = SH, _radiant = { sim = { alloc_string_map = smap } } })
      local d = new(PSD, { _sv = {}, __saved_variables = saved() })
      d:initialize(); d:create('player_1')
      return W, d, citizens, PSD
   end
   -- three citizens: a nutrition score (aggregate_average), a happiness score (aggregate_median), net worth; one leaves
   local function script(src, cfg, still_listed)
      local W, d, citizens = pscore_world(src, cfg)
      local es = {}
      for i, v in ipairs({ { 60, 10 }, { 30, 40 }, { 90, 70 } }) do
         local e = ent(i); es[i] = e; citizens[i] = e
         d:change_score(e, 'nutrition', 'aggregate_average', v[1])
         d:change_score(e, 'happiness', 'aggregate_median', v[2])
         d:change_score(e, 'net_worth', 'inventory', v[1])
      end
      if not still_listed then citizens[3] = nil end
      d:remove_entity_from_score(es[3])
      citizens[3] = nil
      local now = { d._sv.average:get('nutrition'), d._sv.median:get('happiness'), d._sv.total_scores:get('nutrition'), tostring(d._sv.average:get('net_worth')) }
      -- what stock itself computes at the next change of a remaining citizen (the same value: no delta)
      d:change_score(es[1], 'nutrition', 'aggregate_average', 60)
      d:change_score(es[1], 'happiness', 'aggregate_median', 10)
      local after = { d._sv.average:get('nutrition'), d._sv.median:get('happiness') }
      W.game_loop()
      return now, after, W
   end
   for _, listed in ipairs({ true, false }) do
      local tag = listed and ' (the citizen list still has it)' or ' (the citizen list dropped it first)'
      local sn, sa = script(S.pscore, nil, listed)
      local pn, pa, Wp = script(P.pscore, nil, listed)
      local on_ = script(P.pscore, OFF('score_removal_update'), listed)
      expect(sn[1] ~= sa[1] and sn[2] ~= sa[2], 'score_removal_update B: stock keeps the left citizen in the average and median until the next change (the premise)' .. tag)
      expect(pn[1] == sa[1] and pn[2] == sa[2] and pn[3] == sn[3] and pa[1] == sa[1] and pa[2] == sa[2], 'score_removal_update B: patched: at once the average and median stock computes at the next change' .. tag)
      expect(pn[4] == 'nil', 'score_removal_update B: a category without aggregate reasons gets no average (as stock\'s change_score)' .. tag)
      expect(on_[1] == sn[1] and on_[2] == sn[2] and on_[3] == sn[3], 'score_removal_update C: switch off = stock' .. tag)
      expect(Wp.count('baked: score_removal_update: a removed entity left the town average / median of its scores (the first time)') == 1, 'score_removal_update: ran line' .. tag)
   end
   local W, d = pscore_world(P.pscore)
   d:remove_entity_from_score(ent(77))                                    -- never contributed: nothing
   W.game_loop()
   expect(W.count('baked: score_removal_update: on (remove_entity_from_score, stonehearth/services/server/score/player_score_data.lua:60-79: in its slot)') == 1, 'score_removal_update: slot line')
   local W2, _, _, PSD2 = pscore_world(P.pscore)
   PSD2.remove_entity_from_score = twin_fn('invisible_wins.lua')
   W2.game_loop()
   expect(W2.count('baked: score_removal_update: NOT in its slot: remove_entity_from_score is held by mods/aoc/patches/invisible_wins.lua') == 1, 'score_removal_update E: a mixed file (not listed) is left')
end

-- happiness_dirty --------------------------------------------------------------------------------------------------------
do
   local CONST = { happiness = { min_happiness = -1000, max_happiness = 1000 } }
   local function hap_world(src, cfg)
      local W = new_world(cfg)
      W.now = 0
      W.radiant.resources = { load_json = function() return {} end }
      W.radiant.math = { bound = function(v, lo, hi) return math.min(math.max(v, lo), hi) end }
      local req = W.req
      W.req = function(p) if p == 'constants' then return CONST end return req(p) end
      local SH = { calendar = { get_elapsed_time = function() return W.now end } }
      local HC = load_file(W, src, FILES.happiness, { stonehearth = SH })
      W.req = req
      return W, HC
   end
   -- a citizen: the real _calculate_target_happiness / _set_category_changed / remove_thought; the category data from
   -- `shared` (stock's module-level _thought_categories :30: one table per category for every citizen)
   local function citizen(HC, shared)
      local c = new(HC, { _sv = { _thought_map = { d = {}, t = {} } }, _happiness_cache = {}, _baseline_happiness = 0,
                          _log = { info = function() end }, truth = { d = 0, t = 0 }, computed = 0, __saved_variables = saved() })
      c.get_category_data = function(_, name) return shared[name] end
      c._compile_normal_thoughts = function(self, name) self.computed = self.computed + 1; return self.truth[name] end
      c._compile_time_average_thoughts = function(self, name) self.computed = self.computed + 1; return self.truth[name] end
      c._prune_thought_summary = function() end
      c._parse_thought_key = function(_, key) return key:match('^([^:]+):?(.*)$') end
      c._get_thought_events_for = function() return {} end
      c._each_thought = function() end
      return c
   end
   local function cats() return { d = { time_average = false, thoughts_changed = false }, t = { time_average = true, averaging_duration = 10, thoughts_changed = false } } end
   local function lcg(seed) local s = seed; return function(n) s = (s * 1103515245 + 12345) % 2147483648; return 1 + math.floor(s / 65536) % n end end   -- (the high bits: the low ones of this generator repeat every few calls)
   -- a random script on 4 citizens: thought changes (add: _set_category_changed; remove: remove_thought), quick and full
   -- updates; the result of each update. The reference: stock with its own category tables per citizen (no sharing).
   local function run(src, cfg, isolated, seed)
      local W, HC = hap_world(src, cfg)
      local rnd = lcg(seed)
      local shared = cats()
      local cs = {}
      for i = 1, 4 do cs[i] = citizen(HC, isolated and cats() or shared) end
      local out = {}
      for i = 1, 4 do out[#out + 1] = cs[i]:_calculate_target_happiness(0, true) end
      for _ = 1, 400 do
         local c = cs[rnd(4)]
         local r = rnd(5)
         local cat = rnd(2) == 1 and 'd' or 't'
         if r == 1 then c.truth[cat] = rnd(100); c:_set_category_changed(cat, true)
         elseif r == 2 then c.truth[cat] = rnd(100); c:remove_thought(cat .. ':x')
         elseif r == 3 then out[#out + 1] = c:_calculate_target_happiness(0, true)
         else out[#out + 1] = c:_calculate_target_happiness(0, false) end
      end
      W.game_loop()
      return out, W
   end
   local diff_stock, diff_patched, diff_off = 0, 0, 0
   local Wrun
   for seed = 1, 6 do
      local ref = run(S.happiness, nil, true, seed)
      local st = run(S.happiness, nil, false, seed)
      local pa, Wp = run(P.happiness, nil, false, seed)
      local of = run(P.happiness, OFF('happiness_dirty'), false, seed)
      Wrun = Wrun or Wp
      for i = 1, #ref do
         if st[i] ~= ref[i] then diff_stock = diff_stock + 1 end
         if pa[i] ~= ref[i] then diff_patched = diff_patched + 1 end
         if of[i] ~= st[i] then diff_off = diff_off + 1 end
      end
   end
   expect(diff_stock > 0, 'happiness_dirty B: stock: one citizen\'s update clears the flag for all, others keep a stale value (the premise; ' .. diff_stock .. ' differ)')
   expect(diff_patched == 0, 'happiness_dirty B: patched = stock with no other citizen (each citizen its own flag; ' .. diff_patched .. ' differ)')
   expect(diff_off == 0, 'happiness_dirty C: switch off = stock (' .. diff_off .. ' differ)')
   expect(Wrun.count('baked: happiness_dirty: on (remove_thought, stonehearth/components/happiness/happiness_component.lua:384-425: in its slot)') == 1
          and Wrun.count('baked: happiness_dirty: on (_set_category_changed, stonehearth/components/happiness/happiness_component.lua:678-681: in its slot)') == 1
          and Wrun.count('baked: happiness_dirty: on (_calculate_target_happiness, stonehearth/components/happiness/happiness_component.lua:875-951: in its slot)') == 1, 'happiness_dirty: slot lines')
   expect(Wrun.count('baked: happiness_dirty: a citizen recalculated a changed thought category by its own flag (the first time)') == 1, 'happiness_dirty: ran line')
   local _, HCp = hap_world(P.happiness)
   local shared = cats()
   local a, b = citizen(HCp, shared), citizen(HCp, shared)
   a:_calculate_target_happiness(0, false); b:_calculate_target_happiness(0, false)
   a.truth.d = 7; a:remove_thought('d:x'); a:_set_category_changed('t', true)
   local untouched = not shared.d.thoughts_changed and not shared.t.thoughts_changed
   local bc = b.computed
   b:_calculate_target_happiness(0, false)
   expect(untouched and b.computed == bc, 'happiness_dirty B: patched: a citizen\'s change marks only its own categories (the shared data untouched, the others do not recompute)')
   expect(a:_calculate_target_happiness(0, false) == 7, 'happiness_dirty B: patched: the changed citizen recomputes')
   local Wt, HCt = hap_world(P.happiness)
   local ours = HCt._calculate_target_happiness
   HCt._calculate_target_happiness = twin_fn('v090_wins.lua')
   Wt.game_loop()
   expect(rawget(HCt, '_calculate_target_happiness') == ours and Wt.took('v090_wins.lua') == 1, 'happiness_dirty E: the twin taken back')
end

-- buff_restore_once ------------------------------------------------------------------------------------------------------
local ACE_PHM_SRC = ACE_DIR and read(ACE_DIR .. '/monkey_patches/ace_periodic_health_modification.lua')
do
   local function phm_world(src, cfg, ace)
      local W = new_world(cfg, ace)
      W.health, W.intervals = {}, {}
      W.radiant.entities = { modify_health = function(e, v) W.health[#W.health + 1] = v end }
      W.SH = { calendar = { set_interval = function(_, reason, d, fn) W.intervals[#W.intervals + 1] = fn; return { destroy = function() end } end } }
      local PHM = load_file(W, src, FILES.phm, { stonehearth = W.SH })
      return W, PHM
   end
   local function entity()
      local res = { get_max_value = function() return 100 end, get_value = function() return 80 end, get_percentage = function() return 1 end }
      return { is_valid = function() return true end, get_component = function(_, n) return n == 'stonehearth:expendable_resources' and res or nil end }
   end
   local function buff(restore, immediate)
      return { _is_restore = restore or nil, get_uri = function() return 'stonehearth:buffs:weather:hit_by_titanstorm' end,
               get_json = function() return { script_info = { health_change = -0.5, is_percentage = true, pulse = '15m', pulse_immediately = immediate } } end }
   end
   local function case(src, cfg, restore, immediate)
      local W, PHM = phm_world(src, cfg)
      local s = new(PHM, {})
      s:on_buff_added(entity(), buff(restore, immediate))
      local first = #W.health
      W.intervals[1]()
      W.game_loop()
      return first .. '/' .. #W.health .. '/' .. #W.intervals, W
   end
   expect(case(S.phm, nil, false, true) == '1/2/1' and case(S.phm, nil, true, true) == '1/2/1', 'buff_restore_once B: stock pulses at once when added and again at every load (the premise)')
   local add_on = case(P.phm, nil, false, true)
   local rest_on, Wr = case(P.phm, nil, true, true)
   expect(add_on == '1/2/1', 'buff_restore_once B: patched: the first pulse when the buff is added, the interval as stock')
   expect(rest_on == '0/1/1', 'buff_restore_once B: patched: a loaded buff does not pulse at once; its interval still pulses (' .. rest_on .. ')')
   expect(case(P.phm, nil, true, false) == case(S.phm, nil, true, false), 'buff_restore_once B: no immediate pulse in the JSON: as stock')
   expect(case(P.phm, OFF('buff_restore_once'), true, true) == '1/2/1', 'buff_restore_once C: switch off = stock')
   expect(Wr.count('baked: buff_restore_once: a loaded buff skipped its first pulse (it ran when the buff was added) (the first time)') == 1, 'buff_restore_once: ran line')
   expect(Wr.count('baked: buff_restore_once: on (on_buff_added, stonehearth/data/buffs/scripts/periodic_health_modification.lua:5-20: in its slot)') == 1, 'buff_restore_once: slot line')
   local W, PHM = phm_world(P.phm)
   local ours = PHM.on_buff_added
   PHM.on_buff_added = twin_fn('v094_buffrestore.lua')
   W.game_loop()
   expect(rawget(PHM, 'on_buff_added') == ours and W.took('v094_buffrestore.lua') == 1, 'buff_restore_once E: the twin taken back (no ACE)')
   if ACE_PHM_SRC then
      -- ACE mixes in a wrapper (ace_periodic_health_modification.lua:6-11) that calls this function: ours runs inside it
      local Wa, PHMa = phm_world(P.phm, nil, true)
      local req = Wa.req
      Wa.req = function(p) if p == 'stonehearth.data.buffs.scripts.periodic_health_modification' then return PHMa end return req(p) end
      local ACEC = setfenv(assert(loadstring(ACE_PHM_SRC, '@stonehearth_ace/monkey_patches/ace_periodic_health_modification.lua')),
                           game_env({ radiant = Wa.radiant, require = Wa.req, class = class_stub, stonehearth = Wa.SH }))()
      for k, v in pairs(ACEC) do PHMa[k] = v end
      local s = new(PHMa, {})
      s:on_buff_added(entity(), buff(true, true))
      Wa.game_loop()
      expect(#Wa.health == 0 and #Wa.intervals == 1 and s._incapacitations == 0, 'buff_restore_once ACE: under ACE\'s wrapper a loaded buff does not pulse at once, ACE\'s fields set')
      expect(Wa.count('baked: buff_restore_once: NOT in its slot: on_buff_added is held by stonehearth_ace/monkey_patches/ace_periodic_health_modification.lua:7-11') == 1, 'buff_restore_once ACE: ACE\'s wrapper is left in the slot')
   end
   -- tentacle snare: the alert is not posted again for a loaded buff
   local function tentacle(src, cfg, restore)
      local W = new_world(cfg)
      W.posts, W.intervals = 0, 0
      W.radiant.entities = { get_display_name = function() return 'n' end, get_custom_name = function() return 'c' end, get_player_id = function() return 'player_1' end }
      local post = {}
      for _, m in ipairs({ 'set_type', 'set_data', 'add_i18n_data', 'set_sticky' }) do post[m] = function(self) return self end end
      local SH = { calendar = { set_interval = function() W.intervals = W.intervals + 1; return {} end },
                   bulletin_board = { post_bulletin = function() W.posts = W.posts + 1; return post end } }
      local TS = load_file(W, src, FILES.tentacle, { stonehearth = SH, _radiant = { math = { get_default_rng = function() return {} end }, csg = {} } })
      local s = new(TS, {})
      s:on_buff_added({}, { _is_restore = restore or nil, get_uri = function() return 'u' end, get_json = function() return { script_info = { damage = -1, damage_tick = '2m' } } end })
      W.game_loop()
      return W.posts .. '/' .. W.intervals, W
   end
   expect(tentacle(S.tentacle, nil, true) == '1/1', 'buff_restore_once B: stock posts the alert again for a loaded snare (the premise)')
   local t_add = tentacle(P.tentacle, nil, false)
   local t_rest, Wt = tentacle(P.tentacle, nil, true)
   expect(t_add == '1/1' and t_rest == '0/1', 'buff_restore_once B: patched: the alert once when added, its damage timer at every load (' .. t_rest .. ')')
   expect(tentacle(P.tentacle, OFF('buff_restore_once'), true) == '1/1', 'buff_restore_once C: tentacle: switch off = stock')
   expect(Wt.count('baked: buff_restore_once: a loaded tentacle snare did not post its alert again (the first time)') == 1
          and Wt.count('baked: buff_restore_once: on (on_buff_added, stonehearth/data/buffs/tentacle_snared/tentacle_snared_debuff.lua:11-41: in its slot)') == 1, 'buff_restore_once: tentacle ran and slot lines')
end

-- deity_day_restore -------------------------------------------------------------------------------------------------------
do
   local function day(d, src, cfg, restore)
      local W = new_world(cfg)
      W.adds = {}
      W.radiant.entities = { get_player_id = function() return 'player_1' end, add_buff = function(c, uri) W.adds[#W.adds + 1] = c.name .. '=' .. uri end }
      local function cit(name, roles, job)
         return { name = name, get_component = function(_, n) if n == 'stonehearth:job' then return { get_roles = function() return roles end, get_job_uri = function() return job end } end end }
      end
      local list = { cit('worker', {}, 'stonehearth:jobs:worker'), cit('knight', { combat = true }, 'stonehearth:jobs:knight'), cit('potter', { crafter = true }, 'stonehearth:jobs:potter') }
      local pop = { get_citizens = function() return { each = function() local i = 0; return function() i = i + 1; if list[i] then return i, list[i] end end end } end }
      local SH = { population = { get_population = function() return pop end }, player = { get_default_base_job = function() return 'stonehearth:jobs:worker' end } }
      local cls = load_file(W, src, FILES[d], { stonehearth = SH })
      new(cls, {}):on_buff_added({}, { _is_restore = restore or nil })
      W.game_loop()
      return table.concat(W.adds, ','), W
   end
   for _, d in ipairs(DAYS) do
      local s_add, s_rest = day(d, S[d], nil, false), day(d, S[d], nil, true)
      local p_add = day(d, P[d], nil, false)
      local p_rest, W = day(d, P[d], nil, true)
      local o_rest = day(d, P[d], OFF('deity_day_restore'), true)
      expect(s_add ~= '' and s_rest == s_add, 'deity_day_restore B: ' .. d .. ': stock hands the citizen buffs out again at every load (the premise)')
      expect(p_add == s_add and p_rest == '', 'deity_day_restore B: ' .. d .. ': patched: when the town buff is added as stock, nothing at a load')
      expect(o_rest == s_rest, 'deity_day_restore C: ' .. d .. ': switch off = stock')
      local lines = (d == 'hero' or d == 'muse' or d == 'peasant') and '3-11' or '3-9'
      expect(W.count('baked: deity_day_restore: on (on_buff_added, stonehearth/data/buffs/deity_town_bonus/' .. d .. '_day/' .. d .. '_day_buff.lua:' .. lines .. ': in its slot)') == 1
             and W.count('baked: deity_day_restore: a loaded town day bonus did not hand out its citizen bonus again (the first time)') == 1, 'deity_day_restore: ' .. d .. ': slot and ran lines')
   end
end

-- prime_traits_reroll ----------------------------------------------------------------------------------------------------
local ACE_POP_SRC = ACE_DIR and read(ACE_DIR .. '/monkey_patches/ace_population_faction.lua')
do
   local POP_RANGES = { { 1, 9 }, { 22, 22 }, { 275, 339 }, { 341, 360 }, { 633, 664 }, { 985, 1002 }, { 1031, 1102 }, { 1415, 1415 } }
   local function lcg(seed) local s = seed; return function(n) s = (s * 1103515245 + 12345) % 2147483648; return 1 + math.floor(s / 65536) % n end end   -- (the high bits: the low ones of this generator repeat every few calls)
   local function sorted_keys(t) local k = {}; for x in pairs(t) do k[#k + 1] = x end table.sort(k); return k end
   local function tc_stub()
      local tc = { traits = {}, order = {} }
      function tc:clear_all_traits() self.traits, self.order = {}, {} end
      function tc:add_trait(uri) self.traits[uri] = true; self.order[#self.order + 1] = uri end
      function tc:get_traits() return self.traits end
      function tc:apply_base_traits() end
      function tc:get_trait_stats() return 2, 0.33 end
      return tc
   end
   local function new_citizen(id)                            -- a userdata, as the game's entities
      local u = newproxy(true)
      local comps = { ['stonehearth:traits'] = tc_stub(), ['stonehearth:customization'] = { generate_custom_appearance = function() end } }
      getmetatable(u).__index = { get_id = function() return id end, is_valid = function() return true end,
                                  get_component = function(_, n) return comps[n] end }
      return u
   end
   -- the population: stock's (or the patched) trait functions at their own lines; ACE's _assign_citizen_traits if asked
   local function pop_world(src, cfg, seed, ntraits, ace)
      local W = new_world(cfg, ace)
      local rnd = lcg(seed)
      local rng = { get_int = function(_, a, b) return a + rnd(b - a + 1) - 1 end }
      local grng = { get_int = function(_, a, b) return a + rnd(b - a + 1) - 1 end }
      W.radiant.size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end
      W.radiant.get_random_map_key = function(t, r) local k = sorted_keys(t); return k[r:get_int(1, #k)] end
      local req = W.req
      W.req = function(p)
         if p == 'lib.math.integer_gaussian_random' then return function() return grng end end
         if p == 'constants' then return { population = {} } end
         return req(p)
      end
      local PF = load_ranges(W, src, FILES.pop, POP_RANGES, { _radiant = { math = { get_default_rng = function() return rng end } }, stonehearth = {} })
      if ace then
         -- ACE's file, lines 390-449 only (its _assign_citizen_traits), in a chunk named like ACE's file
         local lines, out = lines_of(ACE_POP_SRC), {}
         for i = 1, 449 do out[i] = '' end
         out[1] = 'local AcePopulationFaction, gaussian_rng = ...'
         for i = 390, 449 do out[i] = lines[i] end
         out[450] = 'return AcePopulationFaction'
         local A = setfenv(assert(loadstring(table.concat(out, '\n'), '@stonehearth_ace/monkey_patches/ace_population_faction.lua')), game_env({ radiant = W.radiant }))({}, grng)
         PF._assign_citizen_traits = A._assign_citizen_traits                 -- ACE mixes it into the class
      end
      local flat = { diet = { ['stonehearth:traits:carnivore'] = {}, ['stonehearth:traits:herbivore'] = {} } }
      for i = 1, ntraits do flat['stonehearth:traits:t' .. string.format('%02d', i)] = {} end
      local p = new(PF, { _sv = { _generated_citizens = {} }, _prime_traits = {}, _traits = { groups = { diet = true }, traits = {} },
                          _flat_trait_index = flat, _log = { info = function() end } })
      for _, f in ipairs({ 'get_role_data', '_allocate_attribute_points', '_assign_citizen_item_preferences', 'set_citizen_name', '_set_personality' }) do
         p[f] = function() return {} end
      end
      p.get_gender = function() return 'male' end
      p._get_flat_traits = function(self) return self._flat_trait_index end
      return W, PF, p
   end
   -- the embark screen: a roster per gender (game_creation_service.lua:358-374), rerolls (:405-431) and gender changes
   -- (:433-461); the test keeps every shown citizen's first trait itself and checks the rerolled one against the others
   local function embark(src, cfg, seed, ntraits, ace, steps)
      local W, PF, p = pop_world(src, cfg, seed, ntraits, ace)
      local rnd = lcg(seed + 1000)
      local first = {}                                         -- entity id -> first trait (the test's own record)
      local ents, n = {}, 0
      for _, g in ipairs({ 'male', 'female' }) do
         p._prime_traits = {}                                   -- generate_roster :673
         ents[g] = {}
         for i = 1, 7 do
            n = n + 1
            local e = new_citizen(n)
            p:_set_citizen_initial_state(e, g, {}, { gender = g, embarking = true })
            first[n] = e:get_component('stonehearth:traits').order[1]
            ents[g][i] = e
         end
      end
      for i = 1, 7 do p._sv._generated_citizens[i] = { male = ents.male[i], female = ents.female[i], current_gender = rnd(2) == 1 and 'male' or 'female' } end
      local function shown(i) local entry = p._sv._generated_citizens[i]; return entry[entry.current_gender] end
      local dups, seq, record_bad = 0, {}, 0
      for _ = 1, steps do
         local i = rnd(7)
         local entry = p._sv._generated_citizens[i]
         if rnd(4) == 1 then                                       -- a gender change: the traits go along (copy_citizen_stats)
            local from = shown(i)
            entry.current_gender = entry.current_gender == 'male' and 'female' or 'male'
            p:copy_citizen_stats(from, shown(i))
            first[shown(i):get_id()] = first[from:get_id()]
         else                                                     -- a reroll, sometimes with a random gender
            if rnd(2) == 1 then entry.current_gender = rnd(2) == 1 and 'male' or 'female' end
            local e = shown(i)
            p:regenerate_stats(e, { embarking = true })
            local tc = e:get_component('stonehearth:traits')
            first[e:get_id()] = tc.order[1]
            seq[#seq + 1] = table.concat(tc.order, '+')
            for j = 1, 7 do if j ~= i and first[shown(j):get_id()] == tc.order[1] then dups = dups + 1 end end
         end
      end
      local recs = p._stonehearth_expanded_primes
      if recs then
         for j = 1, 7 do
            local e = shown(j)
            local r = recs[e:get_id()]
            if not r or r[1] ~= first[e:get_id()] then record_bad = record_bad + 1 end
         end
      end
      W.game_loop()
      return dups, table.concat(seq, ','), record_bad, W
   end
   local st_dups, off_same, pa_dups, bad = 0, true, 0, 0
   local W1
   for seed = 1, 5 do
      local sd, sseq = embark(S.pop, nil, seed, 10, false, 60)
      local pd, _, rb, W = embark(P.pop, nil, seed, 10, false, 60)
      local _, oseq = embark(P.pop, OFF('prime_traits_reroll'), seed, 10, false, 60)
      st_dups, pa_dups, bad = st_dups + sd, pa_dups + pd, bad + rb
      if oseq ~= sseq then off_same = false end
      W1 = W1 or W
   end
   expect(st_dups > 0, 'prime_traits_reroll B: stock: a reroll can hand out another shown citizen\'s first trait (the premise; ' .. st_dups .. ')')
   expect(pa_dups == 0, 'prime_traits_reroll B: patched: a rerolled citizen\'s first trait is none of the other shown citizens\' (' .. pa_dups .. ')')
   expect(bad == 0, 'prime_traits_reroll B: each shown citizen\'s noted first trait is its real one, gender changes included (' .. bad .. ' wrong)')
   expect(off_same, 'prime_traits_reroll C: switch off = stock (the same rolls)')
   expect(W1.count('baked: prime_traits_reroll: on (regenerate_stats, stonehearth/services/server/population/population_faction.lua:341-359: in its slot)') == 1
          and W1.count('baked: prime_traits_reroll: on (copy_citizen_stats, stonehearth/services/server/population/population_faction.lua:633-663: in its slot)') == 1
          and W1.count('baked: prime_traits_reroll: on (_set_citizen_initial_state, stonehearth/services/server/population/population_faction.lua:985-1001: in its slot)') == 1, 'prime_traits_reroll: slot lines')
   expect(W1.count('baked: prime_traits_reroll: a rerolled embark citizen got a first trait none of the other shown citizens has (the first time)') == 1, 'prime_traits_reroll: ran line')
   -- few traits: the list runs out (stock :1063-1067 starts a new one); the noted first traits stay right, no error
   local okx, d2, _, rb2 = pcall(embark, P.pop, nil, 7, 3, false, 40)
   expect(okx and rb2 == 0, 'prime_traits_reroll B: few traits (the list runs out): no error, the noted first traits right (' .. tostring(rb2 or d2) .. ')')
   local W, PF = pop_world(P.pop, nil, 1, 10, false)
   local ours = PF.regenerate_stats
   PF.regenerate_stats = twin_fn('v1230_primetraits.lua')
   W.game_loop()
   expect(rawget(PF, 'regenerate_stats') == ours and W.took('v1230_primetraits.lua') == 1, 'prime_traits_reroll E: the twin taken back')
   for f, span in pairs({ _update_threat_level = { 963, 983 }, _create_combat_listener = { 1328, 1336 }, _on_combat_started = { 756, 772 }, _get_threat_level = { 774, 787 } }) do
      local Wf = new_world()
      local PFf = load_ranges(Wf, P.pop, FILES.pop, { { 6, 6 }, { span[1], span[2] }, { 1415, 1415 } }, {})
      local i = debug.getinfo(PFf[f], 'S')
      expect(i.linedefined == span[1] and i.lastlinedefined == span[2], 'prime_traits_reroll D: ' .. f .. ' at ' .. span[1] .. '-' .. span[2] .. ' (bugfix pins)')
   end
   if ACE_POP_SRC then
      local ad, _, arb = embark(P.pop, nil, 3, 10, true, 60)
      local sd = 0
      for seed = 1, 5 do sd = sd + embark(S.pop, nil, seed, 10, true, 60) end
      expect(ad == 0 and arb == 0, 'prime_traits_reroll ACE: with ACE\'s _assign_citizen_traits: no repeated first trait, the noted ones right (' .. ad .. ', ' .. arb .. ')')
      expect(sd > 0, 'prime_traits_reroll ACE: stock code with ACE\'s _assign_citizen_traits repeats first traits (the premise)')
      local okA, _, _, arb2 = pcall(embark, P.pop, nil, 9, 3, true, 40)
      expect(okA and arb2 == 0, 'prime_traits_reroll ACE: few traits (ACE starts a new list, :428): no error, the noted first traits right')
   end
end

-- G: the helper missing. The game's require gives nil for a module it cannot find (radiant/lib/env.lua:45-74), so
-- pcall(require, ...) is true, nil there; a require that raises gives false. Every patched file must load either way and
-- register nothing (its file-level code with any other value a stand-in); with the require line's type check taken out,
-- a file that registers at load fails on nil (the premise of that check).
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
   local keys = {}
   for k in pairs(FILES) do keys[#keys + 1] = k end
   table.sort(keys)
   for _, k in ipairs(keys) do
      for _, how in ipairs({ 'nil', 'raises', 'nil, no type check' }) do
         local src = P[k]
         if how == 'nil, no type check' then
            local a, b = src:find(CHECK, 1, true)
            src = a and (src:sub(1, a - 1) .. src:sub(b + 1)) or src
         end
         local W = new_world()
         local u = universal()
         local env = setmetatable({ radiant = u, stonehearth = u, _radiant = u, class = function() return {} end,
                                    require = function(p)
                                       if p == 'stonehearth.stonehearth_expanded.baked' then
                                          if how == 'raises' then error('module not found: ' .. p) end
                                          return nil
                                       end
                                       return u
                                    end }, { __index = function(_, n) return rawget(_G, n) or u end })
         env._G = env
         local ok, err = pcall(setfenv(assert(loadstring(src, '@stonehearth/' .. FILES[k])), env))
         local registers = src:find('stonehearth_expanded_baked.own(', 1, true) ~= nil
         if how == 'nil, no type check' then
            expect(not registers or not ok, 'G: ' .. k .. ': without the type check a nil module fails at load (the premise)')
         else
            expect(ok, 'G: ' .. k .. ': loads with the helper missing (require ' .. how .. ')' .. (ok and '' or (': ' .. tostring(err))))
            expect(#W.loop == 0 and #W.log == 0, 'G: ' .. k .. ': nothing registered or logged with the helper missing')
         end
      end
   end
end

print(string.format('%d passed, %d failed', checks - fails, fails))
print(fails == 0 and 'PASS' or 'FAILED')
