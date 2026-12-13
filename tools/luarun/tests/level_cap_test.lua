-- Offline test for level_cap_on_big_xp (user bug report 2026-11-22, docs\level_cap_bug.md): stonehearth_expanded_bugfix's stock part on
-- the real stock job_component.lua + base_job.lua, and stonehearth_expanded_ace PATCH 73 on the real Workshop ACE 0.9.6.21b
-- ace_job_component.lua (mixed into the stock component, as ACE does) + ACE's jobs/base_job.lua (ACE overrides the stock
-- file). Each file is loaded under its real name, so the span checks see the real code. The XP equation and numbers are the
-- benchmark save's care_cats knight: "curr_level * 50 + 300", job level 5 of 6 at total level 20.
--   big gain      one add_exp worth 3 levels at level 5: base code -> level 8 (the bug, as in the save); fixed -> level 6,
--                 total level 21, less than one level of XP left, max level; 2 level-ups counted as not done; one log line
--   below the cap a gain worth 2 levels at level 2 -> level 4 in both, same XP left, nothing counted
--   exact cap     a gain that just reaches level 6 -> level 6 in both, nothing counted
--   at max        a gain at level 6 changes nothing in both
--   switch off    behaves like the base code (level 8)
--   error         a level-up that raises: the error comes through and the component keeps no level_up field
--   stand-down    the stock part does not apply under ACE, PATCH 73 does not apply on stock code
--   the other mod           (other0992-fixes) the stock part applies with the other mod installed (the other mod has no level-cap fix); PATCH 73 with a
--                 stand-in for the other mod's fix level_up wrapper (a counting wrapper of ours under the other mod's chunk name) put in
--                 the slot before our apply and after it: both run (the wrapper once per real level-up), the cap holds;
--                 any other function in level_up still stands PATCH 73 down
-- ACE runs twice: classes from a plain class() and from ACE's own class library (in game ACE builds every class with it).
-- Usage: luarun.exe <lua dll> level_cap_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = nocap   the level-up guard never skips (both mods): must FAIL
--   mutation = norepair  PATCH 74 never repairs: must FAIL;  atcap  PATCH 74 also touches units exactly at the cap: must FAIL
--   mutation = other73    PATCH 73 refuses the other mod's wrapper (the old pin): must FAIL
--   mutation = capture  PATCH 73 calls the level_up it saw at apply time, not the live one: must FAIL
local K, A, BF_PATH, EA_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC, EA_SRC = read(BF_PATH), read(EA_PATH)
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
if MUTATION == 'nocap' then
   BF_SRC = mutate(BF_SRC, 'if me == self and not self:can_level_up() then', 'if false then')
   EA_SRC = mutate(EA_SRC, 'if me == self and not self:can_level_up() then', 'if false then')
elseif MUTATION == 'norepair' then
   EA_SRC = mutate(EA_SRC, 'if cap and lv > cap then', 'if false then')
elseif MUTATION == 'atcap' then
   EA_SRC = mutate(EA_SRC, 'if cap and lv > cap then', 'if cap and lv >= cap then')
elseif MUTATION == 'other73' then
   EA_SRC = mutate(EA_SRC, "local other_level_up = type(JC) == 'table' and twin_holds(JC.level_up, 'v1375_leveltitles.lua')", 'local other_level_up = false')
elseif MUTATION == 'capture' then
   EA_SRC = mutate(EA_SRC, 'local ace_add_exp = JC.add_exp', 'local ace_add_exp, captured_level_up = JC.add_exp, JC.level_up')
   EA_SRC = mutate(EA_SRC, 'return JC.level_up(me, ...)', 'return captured_level_up(me, ...)')
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function plain_class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); return o end })
end
local function ace_class_lib()
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(A .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   local c = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
   return c
end
local ACE_CLASS = ace_class_lib()
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local CONSTANTS = { attribute_effects = { CURIOSITY_EXPERIENCE_MULTIPLER = 0 } }
local W

-- one world: 'stock' (stonehearth_expanded_bugfix on stock code) or 'ace' (PATCH 73 on ACE code); on = true / false (switch) / nil (default)
-- other mod = nil (no other mod), 'installed' (the other mod's global only), 'before' / 'after' (the twin stand-in put on level_up before /
-- after PATCH 73 applies), 'other' (a function from another mod there before PATCH 73 applies)
local function standin(inner, chunk)
   local make = assert(loadstring('local inner, W = ...\nreturn function(...) W.twin_calls = W.twin_calls + 1; return inner(...) end', chunk))
   return make(inner, W)
end
local function world(kind, on, cls, repair, other_mod)
   W = { log = {}, listen = {}, config = {}, modules = {}, bulletins = 0, thoughts = 0, twin_calls = 0 }
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace, _G.aoc = nil, nil, nil
   if other_mod then _G.aoc = {} end
   _G.stonehearth_ace = (kind == 'ace') and {} or nil                 -- ACE's server global (its init script sets it)
   _G.class = cls or plain_class
   _G._radiant = { math = { get_default_rng = function() return { get_int = function(_, a) return a end } end },
                   om = { Entity = 'Entity' }, csg = { Point3 = function() return {} end } }
   _G.radiant = {
      class = _G.class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      get_realtime = function() return 0 end,
      math = { round = function(x) return math.floor(x + 0.5) end },
      events = {
         listen = function(obj, ev, a, b)
            if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
            return { destroy = function() end }
         end,
         listen_once = function(obj, ev, fn)
            if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = fn, once = true } end
            return { destroy = function() end }
         end,
         trigger = function() end, trigger_async = function() end,
      },
      on_game_loop_once = function(_, fn) W.loops = W.loops or {}; W.loops[#W.loops + 1] = fn end,
      resources = { load_json = function(p) return W.json and W.json[p] end },
      entities = {
         get_player_id = function() return 'steam_1' end, get_display_name = function() return 'Cat' end,
         get_custom_name = function() return 'Cat' end, get_custom_data = function() return {} end,
         add_thought = function() W.thoughts = W.thoughts + 1 end, get_json = function() return {} end,
         exists = function(e) return e ~= nil end, get_entity_data = function() return nil end,
      },
      effects = { run_effect = function() end },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
   }
   local bulletin = setmetatable({}, { __index = function(t, k) return function(self) return self end end })
   _G.stonehearth = {
      constants = CONSTANTS,
      player = { is_npc = function() return false end },
      population = { get_population = function() return nil end },
      bulletin_board = { post_bulletin = function() W.bulletins = W.bulletins + 1; return bulletin end },
      ai = { NIL = {}, BACK = function() return {} end, CALL = function() return {} end, PREV = {}, ARGS = {}, ENTITY = {},
             create_compound_action = function(_, base) local f = { _base_action = base, _activity_sequence = {} }
                function f:execute() return self end
                return f end },
   }
   local load_chunk = function(path, name) return assert(loadstring(read(path), '@' .. name))() end
   local JC
   _G.require = function(name)
      if name == 'constants' or name == 'stonehearth.constants' then return CONSTANTS end
      if name == 'stonehearth.components.job.job_component' then return JC end
      error('unexpected require ' .. tostring(name))
   end
   JC = load_chunk(K .. '/components/job/job_component.lua', 'stonehearth/components/job/job_component.lua')
   local BaseJob
   if kind == 'ace' then
      local ACE = load_chunk(A .. '/monkey_patches/ace_job_component.lua', 'stonehearth_ace/monkey_patches/ace_job_component.lua')
      for k, v in pairs(ACE) do if type(v) == 'function' then JC[k] = v end end      -- as ACE's monkey patching does
      BaseJob = load_chunk(A .. '/jobs/base_job.lua', 'stonehearth_ace/jobs/base_job.lua')
   else
      BaseJob = load_chunk(K .. '/jobs/base_job.lua', 'stonehearth/jobs/base_job.lua')
   end
   -- the parts of level_up that are not under test (perks, titles, the job info controller, ACE's training toggle)
   JC._apply_perk_for_level = function() if W.raise then error('perk data broken') end return {} end
   JC._set_custom_description = function() end
   JC._get_current_job_title = function() return 'Knight' end
   JC._add_race_perks = function() return {} end
   JC.get_job_info = function() return nil end
   JC._remove_training_toggle = function() end
   W.JC, W.BaseJob = JC, BaseJob
   W.modules['stonehearth.components.job.job_component'] = JC
   if on ~= nil then
      W.config['mods.stonehearth_expanded_bugfix.level_cap_on_big_xp'] = on
      W.config['mods.stonehearth.stonehearth_expanded_level_cap_on_big_xp'] = on and 1 or 0
   end
   if repair ~= nil then
      W.config['mods.stonehearth.stonehearth_expanded_level_cap_repair'] = repair
   end
   if other_mod == 'before' then JC.level_up = standin(JC.level_up, '@aoc/patches/v1375_leveltitles.lua') end
   if other_mod == 'other' then JC.level_up = standin(JC.level_up, '@some_mod/job_titles.lua') end
   if kind == 'ace' then
      assert(loadstring(EA_SRC, '@stonehearth_expanded_ace_server.lua'))()
      for _, name in ipairs({ 'level_cap_on_big_xp', 'level_cap_repair' }) do
         local ok, why = pcall(stonehearth_expanded_ace._fixes[name])
         W.log[#W.log + 1] = 'EA ' .. name .. ': ' .. ((not ok and ('ERROR ' .. tostring(why))) or (why and ('NOT applied (' .. why .. ')')) or 'applied')
      end
   end
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   local ok, why = pcall(stonehearth_expanded_bugfix._fixes.level_cap_on_big_xp)
   W.log[#W.log + 1] = 'BF level_cap_on_big_xp: ' .. ((not ok and ('ERROR ' .. tostring(why))) or (why and ('NOT applied (' .. why .. ')')) or 'applied')
   if other_mod == 'after' then JC.level_up = standin(JC.level_up, '@aoc/patches/v1375_leveltitles.lua') end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local c = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then c = c + 1 end end return c end

-- a unit with one job: job level `lvl` (cap 6) at total level `total`, `exp` XP into the level
local function unit(lvl, total, exp, mult)
   local attrs = { total_level = total, xp_multiplier = mult or 1, curiosity = 0 }
   local entity = { _name = 'cat' }
   function entity:get_component(name)
      if name == 'stonehearth:attributes' then
         return { get_attribute = function(_, k) return attrs[k] end, set_attribute = function(_, k, v) attrs[k] = v end }
      end
      return nil
   end
   setmetatable(entity, { __tostring = function() return '(cat stonehearth_ace:knight)' end })
   local saved = { mark_changed = function() end }
   local ctrl = setmetatable({ _sv = { _entity = entity, last_gained_lv = lvl, is_max_level = lvl >= 6, no_levels = false,
                                      is_current_class = true }, __saved_variables = saved,
                               _max_level = 6, _max_training_level = 2, _xp_rewards = {}, _level_data = {}, _job_json = {} }, W.BaseJob)
   local comp = setmetatable({ _entity = entity, __saved_variables = saved,
                               _sv = { job_uri = 'stonehearth:jobs:knight', curr_job_level = lvl, total_level = total,
                                       current_level_exp = exp, curr_job_controller = ctrl, job_controllers = {} },
                               _job_json = { display_name = 'Knight' }, _xp_equation = 'curr_level * 50 + 300',
                               _default_level_announcement = 'level up' }, W.JC)
   comp._sv.xp_to_next_lv = comp:_calculate_xp_to_next_lv()
   return comp, attrs, ctrl
end
local function state(c) return string.format('level %s total %s exp %s/%s max %s', tostring(c._sv.curr_job_level), tostring(c._sv.total_level),
   tostring(c._sv.current_level_exp), tostring(c._sv.xp_to_next_lv), tostring(c._sv.curr_job_controller._sv.is_max_level)) end

local function cases(label, kind, cls)
   -- base code: switch off
   world(kind, false, cls)
   expect(has((kind == 'ace' and 'EA' or 'BF') .. ' level_cap_on_big_xp: NOT applied (off'), label .. ': switch off stands down')
   local c = unit(5, 20, 0, kind == 'ace' and 4 or 1)
   c:add_exp(kind == 'ace' and 1050 or 4200)                     -- ACE: x4 (the XP town bonus) = 4200 XP, like stock's 4200
   local base_big = state(c)
   expect(c._sv.curr_job_level == 8 and c._sv.total_level == 23 and c._sv.current_level_exp == 150,
      label .. ': the base code levels past the cap (want level 8 total 23 exp 150, got ' .. base_big .. ')')
   local b2 = unit(2, 17, 0); b2:add_exp(2500); local base_below = state(b2)
   local b3 = unit(5, 20, 0); b3:add_exp(1300); local base_exact = state(b3)

   -- fixed: default (no setting)
   world(kind, nil, cls)
   local tag = kind == 'ace' and 'EA' or 'BF'
   expect(has(tag .. ' level_cap_on_big_xp: applied'), label .. ': applied by default (' .. table.concat(W.log, ' | ') .. ')')
   local n = kind == 'ace' and stonehearth_expanded_ace._level_cap_on_big_xp or stonehearth_expanded_bugfix._level_cap_on_big_xp
   c = unit(5, 20, 0, kind == 'ace' and 4 or 1)
   local before_bulletins = W.bulletins
   c:add_exp(kind == 'ace' and 1050 or 4200)
   expect(c._sv.curr_job_level == 6 and c._sv.total_level == 21, label .. ': big gain stops at the cap (got ' .. state(c) .. ')')
   expect(c._sv.curr_job_controller._sv.last_gained_lv == 6 and c._sv.curr_job_controller._sv.is_max_level == true,
      label .. ': the job controller is at 6 and max level')
   expect(c._sv.current_level_exp == 200 and c._sv.current_level_exp < c._sv.xp_to_next_lv,
      label .. ': less than one level of XP is left (want 200 of 1350, got ' .. state(c) .. ')')
   expect(W.bulletins - before_bulletins == 1, label .. ': one level-up bulletin (got ' .. (W.bulletins - before_bulletins) .. ')')
   expect(n and n.capped == 1 and n.skipped == 2, label .. ': counted 1 capped gain, 2 level-ups not done')
   expect(count('stopped at level 6; 2 more level-ups not done') == 1, label .. ': one log line for the capped gain')
   expect(rawget(c, 'level_up') == nil, label .. ': no level_up field left on the component')
   c:add_exp(5000)
   expect(c._sv.curr_job_level == 6 and n.capped == 1, label .. ': at max level a gain changes nothing (' .. state(c) .. ')')
   local f2 = unit(2, 17, 0); f2:add_exp(2500)
   expect(state(f2) == base_below, label .. ': below the cap as the base code (' .. state(f2) .. ' vs ' .. base_below .. ')')
   local f3 = unit(5, 20, 0); f3:add_exp(1300)
   expect(state(f3) == base_exact, label .. ': exactly reaching the cap as the base code (' .. state(f3) .. ' vs ' .. base_exact .. ')')
   expect(n.capped == 1 and n.skipped == 2, label .. ': below / exact gains are not counted')
   -- error path
   local e = unit(5, 20, 0)
   W.raise = true
   local ok, err = pcall(e.add_exp, e, 4200)
   W.raise = nil
   expect(not ok and tostring(err):find('perk data broken', 1, true), label .. ': an error in level_up comes through (' .. tostring(err) .. ')')
   expect(rawget(e, 'level_up') == nil, label .. ': after an error no level_up field is left')
   e:add_exp(4200)
   expect(e._sv.curr_job_level <= 6, label .. ': after an error the guard still works (' .. state(e) .. ')')

   -- switch on explicitly
   world(kind, true, cls)
   expect(has(tag .. ' level_cap_on_big_xp: applied'), label .. ': applied with the switch on')
   -- stand-down of the other mod's part
   if kind == 'ace' then
      expect(has('BF level_cap_on_big_xp: NOT applied (ACE is loaded'), label .. ': the stock part stands down under ACE')
   else
      expect(not has('EA level_cap_on_big_xp'), label .. ': (no ACE mod loaded in the stock world)')
   end
   print(string.format('%s: base %s | fixed %s', label, base_big, state(c)))
end

cases('stock', 'stock')
cases('ace', 'ace')
cases('ace (ACE class library)', 'ace', ACE_CLASS)

-- PATCH 73 on stock code: stands down
world('stock', nil)
assert(loadstring(EA_SRC, '@stonehearth_expanded_ace_server.lua'))()
local ok, why = pcall(stonehearth_expanded_ace._fixes.level_cap_on_big_xp)
expect(ok and type(why) == 'string' and why:find('not the ACE 0.9.6.21b ones', 1, true), 'PATCH 73 stands down on stock code (' .. tostring(why) .. ')')

-- The other mod (other0992-fixes): the stock part applies with the other mod installed; PATCH 73 stacks with the other mod's wrapper in either order
world('stock', nil, nil, nil, 'installed')
expect(has('BF level_cap_on_big_xp: applied'), 'stock + the other mod: the stock part applies with the other mod installed (' .. table.concat(W.log, ' | ') .. ')')
do
   local c = unit(5, 20, 0); c:add_exp(4200)
   expect(c._sv.curr_job_level == 6 and c._sv.total_level == 21, 'stock + the other mod: the big gain stops at the cap (' .. state(c) .. ')')
end
for _, cls in ipairs({ { 'plain', nil }, { 'ACE class library', ACE_CLASS } }) do
   for _, order in ipairs({ 'before', 'after' }) do
      local label = 'ace + the other mod\'s twin ' .. order .. ' (' .. cls[1] .. ')'
      world('ace', nil, cls[2], nil, order)
      expect(has('EA level_cap_on_big_xp: applied'), label .. ': PATCH 73 applies (' .. table.concat(W.log, ' | ') .. ')')
      expect((order == 'before') == has('; around another mod\'s level_up wrapper'), label .. ': the on line names the other mod\'s wrapper only when it was there first')
      local info = debug.getinfo(W.JC.level_up, 'S')
      expect(info.source == '@aoc/patches/v1375_leveltitles.lua', label .. ': the other mod\'s wrapper stays in the level_up slot (' .. tostring(info.source) .. ')')
      local c = unit(5, 20, 0, 4)
      c:add_exp(1050)
      expect(c._sv.curr_job_level == 6 and c._sv.total_level == 21 and c._sv.current_level_exp == 200,
         label .. ': the big gain stops at the cap (' .. state(c) .. ')')
      expect(W.twin_calls == 1, label .. ': the other mod\'s wrapper ran once, for the one real level-up (got ' .. W.twin_calls .. ')')
      expect((stonehearth_expanded_ace._level_cap_on_big_xp or {}).skipped == 2, label .. ': 2 level-ups not done')
      local b = unit(2, 17, 0); b:add_exp(2500)
      expect(b._sv.curr_job_level == 4 and W.twin_calls == 3, label .. ': below the cap both level-ups go through the other mod\'s wrapper (' .. state(b) .. ', calls ' .. W.twin_calls .. ')')
      expect(rawget(c, 'level_up') == nil and rawget(b, 'level_up') == nil, label .. ': no level_up field left')
   end
end
world('ace', nil, nil, nil, 'other')
expect(has('EA level_cap_on_big_xp: NOT applied (JobComponent add_exp / level_up are not'), 'ace + another mod\'s level_up: PATCH 73 stands down')

-- PATCH 74 level_cap_repair (ACE only; off by default): once at load, units past their job's cap go back to it
-- a loaded unit: current job `cur` at level lv, other jobs { uri = level }, total level, XP into the level
local function loaded_unit(cur, lv, others, total, exp, opts)
   opts = opts or {}
   -- max_health derived from total_level as the care_cats feline data has it (90 + total_level x 10 + stamina, stamina 0
   -- here), recalculated at once by set_attribute (stock attributes_component.lua 305-330, 505-545)
   local attrs = { total_level = total, xp_multiplier = 1, curiosity = 0, max_health = 90 + total * 10 }
   local stats = { set = {} }
   function stats:set_stat(cat, name, v) self.set[cat .. '/' .. name] = v end
   local entity = { valid = true }
   function entity:is_valid() return self.valid end
   function entity:get_component(name)
      if name == 'stonehearth:attributes' then
         return { get_attribute = function(_, k) return attrs[k] end,
                  set_attribute = function(_, k, v) attrs[k] = v; if k == 'total_level' then attrs.max_health = 90 + v * 10 end end }
      elseif name == 'stonehearth_ace:statistics' then
         return stats
      end
   end
   setmetatable(entity, { __tostring = function() return '(' .. (opts.name or 'cat') .. ')' end })
   local marks = { n = 0 }
   local saved = { mark_changed = function() marks.n = marks.n + 1 end }
   local function ctrl(level, json_only)
      local c = setmetatable({ _sv = { _entity = entity, last_gained_lv = level, is_max_level = level >= 6, no_levels = false,
                                      json_path = 'care_cats:jobs:knight' }, __saved_variables = saved,
                               _max_training_level = 2, _xp_rewards = {}, _level_data = {}, _job_json = {} }, W.BaseJob)
      if not json_only then c._max_level = 6 end
      return c
   end
   local controllers = { [cur] = ctrl(lv) }
   for uri, l in pairs(others or {}) do controllers[uri] = ctrl(l, opts.json_only) end
   local comp = setmetatable({ _entity = entity, __saved_variables = saved,
                               _sv = { job_uri = cur, curr_job_level = lv, total_level = total, current_level_exp = exp,
                                       job_controllers = controllers },
                               _job_json = { display_name = 'Knight' }, _xp_equation = 'curr_level * 50 + 300' }, W.JC)
   comp._sv.xp_to_next_lv = comp:_calculate_xp_to_next_lv()
   W.JC.activate(comp)                                              -- as the load does (ACE's activate, noted by PATCH 74)
   marks.n = 0                                                      -- (ACE's activate marks the component changed itself)
   return comp, attrs, stats, marks
end
local function load_done()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:game_loaded' and not l.done then if l.once then l.done = true end; l.fn() end end
   local loops = W.loops or {}; W.loops = {}
   for _, fn in ipairs(loops) do fn() end
end
local function snap(c, attrs)
   local t = { c._sv.curr_job_level, c._sv.total_level, c._sv.current_level_exp, c._sv.xp_to_next_lv, attrs.total_level }
   for uri, ctrl in pairs(c._sv.job_controllers) do t[#t + 1] = uri .. '=' .. ctrl._sv.last_gained_lv .. '/' .. tostring(ctrl._sv.is_max_level) end
   table.sort(t, function(a, b) return tostring(a) < tostring(b) end)
   local s = {}
   for i, v in ipairs(t) do s[i] = tostring(v) end
   return table.concat(s, ' ')
end
local function repair_cases(label, cls)
   -- off (explicit 0, and by default): nothing changes
   for _, setting in ipairs({ 0, 'default' }) do
      world('ace', nil, cls, setting ~= 'default' and setting or nil)
      expect(has('EA level_cap_repair: NOT applied (off (opt-in'), label .. ': repair is off (' .. tostring(setting) .. ')')
      local k8, a8 = loaded_unit('stonehearth:jobs:knight', 8, nil, 23, 334)
      local before = snap(k8, a8)
      load_done()
      expect(snap(k8, a8) == before, label .. ': repair off leaves the level-8 knight as it is (' .. snap(k8, a8) .. ')')
      expect(not has('level_cap_repair: (cat)'), label .. ': repair off logs no unit')
   end
   -- on
   world('ace', nil, cls, 1)
   expect(has('EA level_cap_repair: applied'), label .. ': repair applied with the switch at 1 (' .. table.concat(W.log, ' | ') .. ')')
   local k8, a8, s8 = loaded_unit('stonehearth:jobs:knight', 8, { ['stonehearth:jobs:worker'] = 1, ['stonehearth:jobs:footman'] = 3 }, 23, 334, { name = 'knight8' })
   local k7, a7, s7 = loaded_unit('stonehearth:jobs:knight', 7, nil, 27, 828, { name = 'knight7' })
   local ar, aa, sa = loaded_unit('stonehearth:jobs:archer', 7, nil, 12, 546, { name = 'archer7' })
   local at6, a6, s6, m6 = loaded_unit('stonehearth:jobs:knight', 6, nil, 21, 100, { name = 'at6' })
   local b6 = snap(at6, a6)
   local nc, an, sn = loaded_unit('stonehearth:jobs:footman', 3, { ['stonehearth:jobs:knight'] = 8 }, 15, 40, { name = 'noncurrent', json_only = true })
   W.json = { ['care_cats:jobs:knight'] = { max_level = 6 } }   -- the non-current knight has no _max_level yet: read from its job file
   local hi, ah = loaded_unit('stonehearth:jobs:knight', 8, nil, 23, 1449, { name = 'highxp' })
   load_done()
   -- the save's three
   expect(k8._sv.curr_job_level == 6 and k8._sv.total_level == 21 and a8.total_level == 21 and k8._sv.xp_to_next_lv == 1350
      and k8._sv.current_level_exp == 334 and k8._sv.job_controllers['stonehearth:jobs:knight']._sv.last_gained_lv == 6
      and k8._sv.job_controllers['stonehearth:jobs:knight']._sv.is_max_level == true,
      label .. ': knight 8 -> 6, total 23 -> 21, XP 334 kept of 1350 (' .. snap(k8, a8) .. ')')
   expect(k8._sv.job_controllers['stonehearth:jobs:footman']._sv.last_gained_lv == 3 and k8._sv.job_controllers['stonehearth:jobs:worker']._sv.last_gained_lv == 1,
      label .. ': knight 8: its jobs below the cap are untouched')
   expect(s8.set['totals/levels'] == 21, label .. ': knight 8: ACE stat levels = 21')
   expect(k7._sv.curr_job_level == 6 and k7._sv.total_level == 26 and a7.total_level == 26 and k7._sv.xp_to_next_lv == 1600
      and k7._sv.current_level_exp == 828 and s7.set['totals/levels'] == 26, label .. ': knight 7 -> 6, total 27 -> 26, XP 828 of 1600 (' .. snap(k7, a7) .. ')')
   expect(ar._sv.curr_job_level == 6 and ar._sv.total_level == 11 and aa.total_level == 11 and ar._sv.xp_to_next_lv == 850
      and ar._sv.current_level_exp == 546 and sa.set['totals/levels'] == 11, label .. ': archer 7 -> 6, total 12 -> 11, XP 546 of 850 (' .. snap(ar, aa) .. ')')
   -- exactly at the cap: untouched (nothing written)
   expect(snap(at6, a6) == b6 and next(s6.set) == nil and m6.n == 0, label .. ': a unit at exactly 6 is not touched (' .. snap(at6, a6) .. ', marks ' .. m6.n .. ')')
   -- a non-current job past the cap
   expect(nc._sv.job_controllers['stonehearth:jobs:knight']._sv.last_gained_lv == 6 and nc._sv.curr_job_level == 3
      and nc._sv.job_controllers['stonehearth:jobs:footman']._sv.last_gained_lv == 3 and nc._sv.total_level == 13 and an.total_level == 13,
      label .. ': non-current knight 8 -> 6, current footman stays 3, total 15 -> 13 (' .. snap(nc, an) .. ')')
   -- XP above the new cost is clamped below it
   expect(hi._sv.current_level_exp == 1349 and hi._sv.xp_to_next_lv == 1350, label .. ': XP 1449 clamped to 1349 of 1350 (' .. snap(hi, ah) .. ')')
   expect(count('level_cap_repair: (') == 5, label .. ': one log line per repaired unit (5; got ' .. count('level_cap_repair: (') .. ')')
   -- the unit lines carry max HP before -> after (10 per total level removed, as the feline data computes it)
   local function unit_line(name)
      for _, l in ipairs(W.log) do if l:find('level_cap_repair: (' .. name .. ')', 1, true) then return l end end
      return ''
   end
   expect(unit_line('knight8'):find('total level 23 -> 21, XP 334 -> 334 / 1350, max HP 320 -> 300', 1, true) ~= nil,
          label .. ': knight 8 line with max HP 320 -> 300: ' .. unit_line('knight8'))
   expect(unit_line('knight7'):find('total level 27 -> 26, XP 828 -> 828 / 1600, max HP 360 -> 350', 1, true) ~= nil,
          label .. ': knight 7 line with max HP 360 -> 350: ' .. unit_line('knight7'))
   expect(unit_line('archer7'):find('total level 12 -> 11, XP 546 -> 546 / 850, max HP 210 -> 200', 1, true) ~= nil,
          label .. ': archer 7 line with max HP 210 -> 200: ' .. unit_line('archer7'))
   expect(a8.max_health == 300 and a7.max_health == 350 and aa.max_health == 200, label .. ': max HP follows the total level')
   expect(has('6 job components loaded; 5 units were past their job\'s max level and went back to it'), label .. ': the summary line')
   expect(stonehearth_expanded_ace._level_cap_repair == 5, label .. ': counted 5 repaired units')
   -- once: a unit made after the load is not looked at, and a second game_loaded does nothing more
   local late, al = loaded_unit('stonehearth:jobs:knight', 8, nil, 23, 334, { name = 'late' })
   load_done()
   expect(late._sv.curr_job_level == 8 and count('level_cap_repair: (') == 5, label .. ': a unit made after the load is not repaired')
   -- repaired units then gain no more levels (PATCH 73 and the cap)
   k8:add_exp(5000)
   expect(k8._sv.curr_job_level == 6, label .. ': a repaired unit stays at the cap')
end
repair_cases('repair', nil)
repair_cases('repair (ACE class library)', ACE_CLASS)

print(fails == 0 and 'PASS' or ('FAILED ' .. fails))
