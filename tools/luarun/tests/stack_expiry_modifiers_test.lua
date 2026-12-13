-- Offline test for stonehearth_expanded_ace stack_expiry_modifiers (PATCH 218, on by default; the other mod's fix; the user's yes
-- 2026-12-12 by the rule "yes if that is what ACE meant").
-- ACE's real buff functions (monkey_patches/ace_buff.lua: _create_modifiers 186-191, _destroy_modifiers 193-197,
-- _destroy_last_stack_modifiers 199-206, remove_stack 208-218, Buff:_create_timer 221-256, _set_expiration_timer
-- 258-264) are loaded at their own line numbers in a chunk named like ACE's file and mixed into a Buff class the mod sees,
-- as ACE's monkey patching does. A stack is added as stock's Buff:_add_stack does (buff.lua:213-222: stacks + 1, one
-- modifier group); "as ACE meant" = one modifier group per stack, as ACE's own _restore_modifiers (:173-182) rebuilds at
-- a load. Timers fire by hand.
--  A. ACE as shipped: 5 stacks, 3 expire: 2 stacks, 4 groups (the bug);
--  B. ours: random buffs (remove_stacks_on_expire 1-6 or true, max stacks, cooldown buff) through random adds,
--     expiries and remove_stack calls: one group per stack after every step, every removed group's modifiers
--     destroyed, the same timers armed as ACE's (durations, count), the same stacks, the same full expiry (cooldown
--     buff, destroy); a buff without modifiers as before;
--  C. a buff with fewer groups than stacks (another mod's stacks): never below one group per stack left;
--  D. switch 0: off, ACE's function in its slot; another mod's function in the slot or a _create_timer not ACE's:
--     stands down; no class: stands down;
--  E. The other mod first (a pass-through in a chunk named like the other mod's v508_stackexpiry.lua over ACE's): ours takes the slot over
--     ACE's function as it was when the mod file loaded, the stand-in is never called; the stand-in in before the mod
--     file loaded (the other mod (0.99.7), game run 20261212_130727): ours takes ACE's function from ACE's module
--     (stonehearth_ace.monkey_patches.ace_buff) and the slot, the stand-in is never called; no module, or a module
--     function that is not ACE's: the other mod's kept, said in the log; the other mod installed, ours first: applied, nothing taken;
--  F. the published counters, the log lines, ORDER and APPLY.
-- Usage: luarun.exe <lua dll> stack_expiry_modifiers_test.lua <ACE stonehearth_ace dir> <stonehearth_expanded_ace_server.lua>
--        [mutation]   mutation = bound | nowrap | take | atload | module | check (each must FAIL)
local A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local BUFF_FILE = 'stonehearth_ace/monkey_patches/ace_buff.lua'
local BUFF_MOD = 'stonehearth.components.buffs.buff'
local B_LINES = {}
for l in (read(A .. '/monkey_patches/ace_buff.lua') .. '\n'):gmatch('([^\n]*)\n') do B_LINES[#B_LINES + 1] = l end
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   bound = { "while more > 0 and type(groups) == 'table' and #groups > after do", "while more > 0 and type(groups) == 'table' and #groups > 0 do" },
   nowrap = { '      return ace(self, duration, expire)', '      return ace(self, duration, destroy_fn)' },
   take = { "            ace = at_load", "            ace = now" },
   atload = { "         if type(at_load) == 'function' then", "         if true then" },
   module = { "            ace = okm and type(AceBuff) == 'table' and rawget(AceBuff, '_set_expiration_timer') or nil", "            ace = nil" },
   check = { "         took = ace_set_timer(ace)", "         took = type(ace) == 'function'" },
}
if MUTATION then
   assert(MUTATIONS[MUTATION], 'unknown mutation ' .. MUTATION)
   mutate(MUTATIONS[MUTATION][1], MUTATIONS[MUTATION][2])
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- ACE's functions at their own lines (line 1 binds the names the file's top binds; the rest is blank lines). The lines
-- are found by name, so any ACE 0.9.6.21b-0.9.6.23 layout loads (0.9.6.21b: 2 lines earlier).
local function line_of(text)
   local at
   for i, l in ipairs(B_LINES) do if l:find(text, 1, true) == 1 then assert(not at, 'twice: ' .. text); at = i end end
   return assert(at, 'not in ACE\'s ace_buff.lua: ' .. text)
end
local function end_of(first) for i = first + 1, #B_LINES do if B_LINES[i]:find('^end') then return i end end error('no end after ' .. first) end
local FIRST = line_of('function AceBuff:_create_modifiers(modifiers)')
local LAST = end_of(line_of('function AceBuff:_set_expiration_timer(duration, destroy_fn)'))
assert(line_of('function AceBuff:remove_stack(allow_complete_removal)') > FIRST and line_of('function Buff:_create_timer()') < LAST, 'ACE\'s order')
local ACE_SRC
do
   local out = { 'local Buff, AceBuff, modifiers_lib = ...' }
   for i = 2, LAST do out[i] = (i >= FIRST and i <= LAST) and B_LINES[i] or '' end
   ACE_SRC = table.concat(out, '\n')
end

-- the world: modifiers, timers, the calendar
local W = { log = {} }
local LIVE = 0                                                          -- modifiers alive
local modifiers_lib = { add_attribute_modifiers = function(entity, modifiers)
   local group = {}
   for i = 1, #modifiers do
      LIVE = LIVE + 1
      local m = { alive = true }
      m.destroy = function() if m.alive then m.alive = false; LIVE = LIVE - 1 end end
      group[i] = m
   end
   return group
end }
local NOW = 0
local TIMERS = {}
_G.stonehearth = { calendar = {
   get_elapsed_time = function() return NOW end,
   set_timer = function(_, name, duration, fn)
      local t = { name = name, duration = duration, fn = fn, alive = true, at = NOW + duration }
      t.get_expire_time = function() return t.at end
      t.destroy = function() t.alive = false end
      TIMERS[#TIMERS + 1] = t
      return t
   end } }
local COOLDOWNS = 0
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local BUFF_OURS, ACEBUFF_OURS
_G.radiant = {
   log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_stack_expiry_modifiers' and W.on ~= nil then return W.on end return d end,
            is_number = function(v) return type(v) == 'number' end, is_string = function(v) return type(v) == 'string' end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and ev == 'stonehearth_ace:server:required_loaded' then W.required_loaded = function() (b or a)(a) end end
                 return { destroy = function() end }
              end },
   entities = { add_buff = function() COOLDOWNS = COOLDOWNS + 1 end },
   get_realtime = function() return 0 end,
   mods = { require = function(p)
               if p == BUFF_MOD and BUFF_OURS then return BUFF_OURS end
               if p == 'stonehearth_ace.monkey_patches.ace_buff' and ACEBUFF_OURS then return ACEBUFF_OURS end   -- ACE's module
               return nil
            end,
            load_script = function(p) error('not stubbed ' .. tostring(p)) end },
}
_G._radiant = { csg = { Point3 = setmetatable({}, { __call = function() return {} end }) } }
_G.class = function() local c = {}; c.__index = c; return c end

-- a Buff class with ACE's functions mixed in (ACE's monkey patching copies AceBuff's functions into Buff)
local function load_buff()
   local Buff, AceBuff = {}, {}
   assert(loadstring(ACE_SRC, '@' .. BUFF_FILE))(Buff, AceBuff, modifiers_lib)
   for k, v in pairs(AceBuff) do Buff[k] = v end
   function Buff:_add_stack()                                          -- stock buff.lua:213-222
      if self._sv.stacks < self._sv.max_stacks then
         self._sv.stacks = self._sv.stacks + 1
         if self._json.modifiers then self:_create_modifiers(self._json.modifiers) end
      end
   end
   function Buff:destroy()                                             -- the part of ACE's / stock destroy this test sees
      self:_destroy_modifiers()
      if self._timer then self._timer:destroy(); self._timer = nil end
      self.destroyed = true
   end
   return Buff, AceBuff
end
local function new_buff(Buff, json)
   local b = setmetatable({ _sv = { stacks = 1, max_stacks = json.max_stacks or 1, _entity = {} }, _json = json, _attribute_modifiers = {},
                            _default_duration = json.duration, _cooldown_buff = json.cooldown_buff,
                            __saved_variables = { mark_changed = function() end } }, { __index = Buff })
   if json.modifiers then b:_create_modifiers(json.modifiers) end
   b:_create_timer()
   return b
end
local function refresh(b)                                               -- ACE's stack_and_refresh: _destroy_timer, _create_timer
   if b._timer then b._timer:destroy(); b._timer = nil end
   b._sv.expire_time = nil
   b:_create_timer()
end
local function fire(b)                                                  -- the buff's live timer runs out
   local t = b._timer
   assert(t and t.alive, 'no live timer')
   NOW = t.at
   t.alive = false
   t.fn()
end

local function apply(o)
   o = o or {}
   W.log, W.on = {}, o.on
   _G.stonehearth_expanded_ace = nil
   _G.aoc = o.other_mod and {} or nil
   BUFF_OURS, ACEBUFF_OURS = nil, nil
   if not o.no_class then BUFF_OURS, ACEBUFF_OURS = load_buff() end
   if o.module then o.module(ACEBUFF_OURS) end
   if o.no_module then ACEBUFF_OURS = nil end
   if o.before then o.before(BUFF_OURS) end
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   if o.between then o.between(BUFF_OURS) end
   W.required_loaded()
   return BUFF_OURS
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function fn_in(chunk, inner) return assert(loadstring('local f = ...; return function(...) if f then return f(...) end end', '@' .. chunk))(inner) end
local function src_of(fn) local i = type(fn) == 'function' and debug.getinfo(fn, 'S'); return i and i.source or tostring(fn) end
local MODS2 = { { attribute = 'speed', multiply = 0.9 }, { attribute = 'mind', add = -1 } }

-- A: ACE as shipped ----------------------------------------------------------------------------------------------------------
do
   LIVE = 0
   local Buff = load_buff()
   local b = new_buff(Buff, { max_stacks = 6, duration = 100, remove_stacks_on_expire = 3, modifiers = MODS2 })
   for _ = 1, 4 do b:_add_stack() end
   refresh(b)
   fire(b)
   expect(b._sv.stacks == 2 and #b._attribute_modifiers == 4 and LIVE == 8, string.format('A: ACE as shipped: 5 stacks, 3 expire: 2 stacks, %d groups (the bug)', #b._attribute_modifiers))
end

-- B: ours vs "as meant" on random buffs ----------------------------------------------------------------------------------
-- the same steps on two buffs: ACE's (as shipped) and ours; ours must keep one group per stack, everything else as ACE's
do
   local Ours = apply({})
   expect(has('stack_expiry_modifiers: on (a stacking buff that loses several stacks at its expiry loses their modifiers too)') and not has('another mod loaded first'),
          'B: applied, its line')
   expect(src_of(Ours._set_expiration_timer):find('stonehearth_expanded_ace', 1, true) ~= nil, 'B: the slot holds ours')
   local Ace = load_buff()
   local g = 12345
   local function rnd(n) g = (g * 16807) % 2147483647; return g % n + 1 end
   local bad_groups, bad_same, bad_live, steps, partials, fulls, first_bad = 0, 0, 0, 0, 0, 0, ''
   for case = 1, 300 do
      local rso = rnd(7); rso = (rso == 7) and true or rso
      local json = { max_stacks = rnd(10), duration = 10 * rnd(20), remove_stacks_on_expire = (rnd(5) > 1) and rso or nil,
                     modifiers = (rnd(6) > 1) and MODS2 or nil, cooldown_buff = (rnd(3) == 1) and 'test:cooldown' or nil }
      local per = json.modifiers and #json.modifiers or 0
      LIVE = 0; TIMERS = {}
      local a = new_buff(Ace, json)
      local live_a0 = LIVE
      LIVE = 0
      local o = new_buff(Ours, json)
      local la, lo = live_a0, LIVE                                       -- live modifiers per buff, tracked by hand
      local function live_of(b) local n = 0; for _, grp in ipairs(b._attribute_modifiers) do for _, m in ipairs(grp) do if m.alive then n = n + 1 end end end return n end
      for step = 1, 25 do
         if a.destroyed or o.destroyed then break end
         local r = rnd(10)
         if r <= 4 then for _ = 1, rnd(3) do a:_add_stack(); o:_add_stack() end; refresh(a); refresh(o)
         elseif r <= 9 then
            local before = o._sv.stacks
            local ta, to = a._timer, o._timer
            fire(a); fire(o)
            if o.destroyed then fulls = fulls + 1 elseif o._sv.stacks < before then partials = partials + 1 end
            -- the same timer re-armed (duration) or none
            local na, no = (not a.destroyed) and a._timer ~= ta and a._timer, (not o.destroyed) and o._timer ~= to and o._timer
            if (na and na.duration) ~= (no and no.duration) then bad_same = bad_same + 1; if first_bad == '' then first_bad = 'case ' .. case .. ' timer' end end
         else
            a:remove_stack(false); o:remove_stack(false)
         end
         steps = steps + 1
         if a._sv.stacks ~= o._sv.stacks or (a.destroyed or false) ~= (o.destroyed or false) or a._sv.expire_time ~= o._sv.expire_time then
            bad_same = bad_same + 1; if first_bad == '' then first_bad = string.format('case %d step %d: stacks %s/%s', case, step, a._sv.stacks, o._sv.stacks) end
         end
         if not o.destroyed then
            local want = json.modifiers and o._sv.stacks or 0
            if json.modifiers == nil and #o._attribute_modifiers ~= #a._attribute_modifiers then bad_groups = bad_groups + 1 end
            if json.modifiers and #o._attribute_modifiers ~= want then
               bad_groups = bad_groups + 1; if first_bad == '' then first_bad = string.format('case %d step %d: %d groups for %d stacks', case, step, #o._attribute_modifiers, want) end
            end
            if live_of(o) ~= #o._attribute_modifiers * per then bad_live = bad_live + 1 end
         end
      end
   end
   expect(bad_groups == 0, 'B: one modifier group per stack after every step (' .. bad_groups .. ' bad) ' .. first_bad)
   expect(bad_same == 0, 'B: stacks, destroy, expire times and timers the same as ACE\'s (' .. bad_same .. ' differ) ' .. first_bad)
   expect(bad_live == 0, 'B: every group still held is alive, every removed group\'s modifiers destroyed (' .. bad_live .. ')')
   expect(partials > 100 and fulls > 50 and steps > 800, string.format('B: the cases ran (%d partial expiries, %d full, %d steps)', partials, fulls, steps))
   local n = stonehearth_expanded_ace._stack_expiry_modifiers
   expect(n and n.expiries > 0 and n.groups >= n.expiries, 'B: counters (' .. tostring(n and n.expiries) .. ' / ' .. tostring(n and n.groups) .. ')')
   expect(has('stack_expiry_modifiers: patched code is running') and has('partial expiries removed'), 'B: the first-run and the per-minute lines')
   -- full expiry: the cooldown buff, destroy, all modifiers gone
   LIVE = 0; COOLDOWNS = 0
   local b = new_buff(Ours, { max_stacks = 5, duration = 50, remove_stacks_on_expire = 2, modifiers = MODS2, cooldown_buff = 'test:cd' })
   for _ = 1, 3 do b:_add_stack() end; refresh(b)
   fire(b)
   expect(b._sv.stacks == 2 and #b._attribute_modifiers == 2 and LIVE == 4, 'B: 4 stacks, 2 expire: 2 stacks, 2 groups, 4 modifiers')
   fire(b)
   expect(b.destroyed and b._sv.stacks == 0 and LIVE == 0 and COOLDOWNS == 1, 'B: the last 2 expire: destroyed, no modifier left, the cooldown buff added')
end

-- C: fewer groups than stacks -------------------------------------------------------------------------------------------------
do
   local Ours = apply({})
   LIVE = 0
   local b = new_buff(Ours, { max_stacks = 8, duration = 30, remove_stacks_on_expire = 3, modifiers = MODS2 })
   for _ = 1, 4 do b:_add_stack() end                                  -- 5 stacks, 5 groups
   refresh(b)
   b._attribute_modifiers[#b._attribute_modifiers]  = nil              -- another mod's two stacks without groups: 3 groups
   b._attribute_modifiers[#b._attribute_modifiers]  = nil
   fire(b)
   expect(b._sv.stacks == 2 and #b._attribute_modifiers == 2, 'C: 5 stacks / 3 groups, 3 expire: 2 groups kept for the 2 stacks left (' .. #b._attribute_modifiers .. ')')
end

-- D: switch 0 / another mod's function / not ACE's _create_timer / no class ---------------------------------------------------
do
   local ace_fn
   local Buff = apply({ on = 0, before = function(B) ace_fn = B._set_expiration_timer end })
   expect(Buff._set_expiration_timer == ace_fn and has('stonehearth_expanded_stack_expiry_modifiers = 0; default 1'), 'D: switch 0: off, ACE\'s function in the slot')
   local other
   Buff = apply({ before = function(B) other = fn_in('other_mod/buff.lua', B._set_expiration_timer); B._set_expiration_timer = other end })
   expect(Buff._set_expiration_timer == other and has('Buff:_set_expiration_timer is not the ACE 0.9.6.21b-0.9.6.23 one'), 'D: another mod\'s function in the slot: stands down')
   local ace_set
   Buff = apply({ before = function(B) ace_set = B._set_expiration_timer; B._create_timer = fn_in('other_mod/buff.lua', B._create_timer) end })
   expect(Buff._set_expiration_timer == ace_set and has('Buff:_create_timer is not the ACE 0.9.6.21b-0.9.6.23 one'), 'D: another mod\'s _create_timer: stands down')
   apply({ no_class = true })
   expect(has('no Buff class'), 'D: no class: stands down')
end

-- E: the other mod ---------------------------------------------------------------------------------------------------------------------
do
   local calls, stand_in = 0, nil
   local Buff = apply({ other_mod = true, between = function(B)                -- The other mod's install after our file loaded
      local inner = B._set_expiration_timer
      stand_in = fn_in('aoc/patches/v508_stackexpiry.lua', function(...) calls = calls + 1; return inner(...) end)
      B._set_expiration_timer = stand_in
   end })
   expect(Buff._set_expiration_timer ~= stand_in and src_of(Buff._set_expiration_timer):find('stonehearth_expanded_ace', 1, true) ~= nil
          and has('another mod loaded first: ours took Buff:_set_expiration_timer from its fix of the same bug (v508_stackexpiry.lua)'),
          'E: the other mod first: ours takes the twin\'s slot, said in the log')
   LIVE = 0
   local b = new_buff(Buff, { max_stacks = 6, duration = 100, remove_stacks_on_expire = 3, modifiers = MODS2 })
   for _ = 1, 4 do b:_add_stack() end
   refresh(b)
   fire(b)
   expect(calls == 0 and b._sv.stacks == 2 and #b._attribute_modifiers == 2, 'E: the other mod first: 2 stacks, 2 groups, the stand-in never called (' .. calls .. ')')
   -- in before the mod file loaded (the other mod (0.99.7) first, game run 20261212_130727): ACE's function from ACE's module
   -- (the other mod's fix installs only over ACE's own body, so that is the function under it)
   local function v508_first(B)
      local inner = B._set_expiration_timer
      stand_in = fn_in('aoc/patches/v508_stackexpiry.lua', function(...) calls = calls + 1; return inner(...) end)
      B._set_expiration_timer = stand_in
   end
   calls = 0
   Buff = apply({ other_mod = true, before = v508_first })
   expect(Buff._set_expiration_timer ~= stand_in and src_of(Buff._set_expiration_timer):find('stonehearth_expanded_ace', 1, true) ~= nil
          and has('another mod loaded first: ours took Buff:_set_expiration_timer from its fix of the same bug (v508_stackexpiry.lua)'),
          'E2: the twin in before our file: ours takes ACE\'s function from ACE\'s module and the slot, said in the log')
   LIVE = 0
   b = new_buff(Buff, { max_stacks = 6, duration = 100, remove_stacks_on_expire = 3, modifiers = MODS2 })
   for _ = 1, 4 do b:_add_stack() end
   refresh(b)
   fire(b)
   expect(calls == 0 and b._sv.stacks == 2 and #b._attribute_modifiers == 2 and LIVE == 2 * #MODS2,
          'E2: the twin in before our file: 2 stacks, 2 groups, the stand-in never called (' .. calls .. ', ' .. LIVE .. ' modifiers alive)')
   Buff = apply({ other_mod = true, before = v508_first, no_module = true })
   expect(Buff._set_expiration_timer == stand_in and has('another mod\'s fix holds it and ACE\'s own was found neither at this file\'s load nor in ACE\'s module: the other mod\'s fix of this bug is the one used'),
          'E3: the twin in before our file, no ACE module: the other mod\'s fix kept, said in the log')
   Buff = apply({ other_mod = true, before = v508_first,
                  module = function(M) M._set_expiration_timer = fn_in('other_mod/ace_buff.lua', M._set_expiration_timer) end })
   expect(Buff._set_expiration_timer == stand_in and has('another mod\'s fix holds it and ACE\'s own was found neither'),
          'E4: the twin in before our file, the module\'s function not ACE\'s: the other mod\'s fix kept')
   Buff = apply({ other_mod = true })
   expect(src_of(Buff._set_expiration_timer):find('stonehearth_expanded_ace', 1, true) ~= nil and has('stack_expiry_modifiers: on (') and not has('another mod loaded first'),
          'E: the other mod installed, ours first: applied, nothing taken')
end

-- F: the fix is in the mod's lists
expect(MOD_SRC:find("'field_season_listener', 'stack_expiry_modifiers' }", 1, true) ~= nil
       and MOD_SRC:find('   stack_expiry_modifiers = LATE_FIXES.stack_expiry_modifiers,', 1, true) ~= nil, 'F: stack_expiry_modifiers in ORDER and APPLY')

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
