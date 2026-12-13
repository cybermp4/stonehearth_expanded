-- p4_animals_test.lua - offline test of the RC 3 round 3 package P4 bakes for raiders, animals and healers
-- (patches\smod\stonehearth\..., each through patches\smod_new\stonehearth\stonehearth_expanded\baked.lua):
--   raid_timeout_gone (no switch)          ai/observers/raid_timeout_observer.lua _on_timer_expire
--   follow_revoke                          ai/actions/pasture_animal/select_shepherd_action.lua start_thinking / _on_follow_changed
--   revive_prefer                          ai/actions/health/heal_entity_action.lua rate_healable_entity (no slot: the rating
--                                          function is handed to the compound action when the file loads)
--   pet_destroy_no_town (no switch)        components/pet/pet_component.lua destroy (__user_destroy under ACE's class library)
--   shepherd_untracked_animal (no switch)  jobs/shepherd/shepherd.lua remove_trailing_animal
-- In a model of the game's sandbox, the stock and the patched files loaded whole under their game names:
--  A. the file shape; B. stock vs patched on the same inputs (equal except the intended change, which happens), the slot
--  and ran lines, the patched file without the helper (require raises / answers nil) acts as stock; C. the switches off:
--  stock's behaviour; the fixes without a switch read no setting;
--  D. the real stonehearth_expanded_bugfix_server.lua over the patched raid observer: raider_give_up still applies and its
--     wrapper is what the patched timer calls; with ACE: ACE's class library (the pet's destroy as __user_destroy) and
--     ACE's pet patch over the patched class (its destroy calls ours: no error for a creature without a town; the slot
--     line names ACE's wrapper), ACE's own heal action replaces the stock file (it has the fix's 0.9 itself);
--  E. twin-file functions in the slots are replaced by ours, other files' left; F. each mutation must FAIL.
-- Usage: luarun.exe <lua dll> p4_animals_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
--        <stonehearth_expanded_bugfix_server.lua> [<ACE stonehearth_ace dir>] [mutation]
--   mutation = no_valid_check | clear_always | no_clear | percent | town_index | count_down | destroy_field (with ACE)
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'p4_bakes_lib.lua')
local MUT = { no_valid_check = true, clear_always = true, no_clear = true, percent = true, town_index = true, count_down = true, destroy_field = true }
local A = L.args(MUT)
local expect = L.expect
local RAID = 'ai/observers/raid_timeout_observer.lua'
local SEL = 'ai/actions/pasture_animal/select_shepherd_action.lua'
local HEAL = 'ai/actions/health/heal_entity_action.lua'
local PET = 'components/pet/pet_component.lua'
local SHEP = 'jobs/shepherd/shepherd.lua'
local M = A.mutation
if M == 'no_valid_check' then
   L.SRC[RAID] = L.mutate(L.patched(RAID), 'if self._sv.entity and self._sv.entity:is_valid() then self:_create_depart_task()', 'if true then self:_create_depart_task()')
elseif M == 'clear_always' then
   L.SRC[SEL] = L.mutate(L.patched(SEL), 'elseif self._stonehearth_expanded_output and stonehearth_expanded_baked_ok', 'elseif stonehearth_expanded_baked_ok')
elseif M == 'no_clear' then
   L.SRC[SEL] = L.mutate(L.patched(SEL), 'self._stonehearth_expanded_output = false self._ai:clear_think_output()', 'self._stonehearth_expanded_output = false')
elseif M == 'percent' then
   L.SRC[HEAL] = L.mutate(L.patched(HEAL), 'MIN_GUTS_PERCENTAGE_TO_PREFER / 100 or', 'MIN_GUTS_PERCENTAGE_TO_PREFER or')
elseif M == 'town_index' then
   L.SRC[PET] = L.mutate(L.patched(PET), 'if stonehearth_expanded_town then stonehearth_expanded_town:remove_pet', 'if true then stonehearth_expanded_town:remove_pet')
elseif M == 'count_down' then
   L.SRC[SHEP] = L.mutate(L.patched(SHEP), "if self._sv.trailed_animals[animal_id] == nil then if", "if false then if")
elseif M == 'destroy_field' then
   L.SRC[PET] = L.mutate(L.patched(PET), "rawget(PetComponent, '__user_destroy') ~= nil and '__user_destroy' or 'destroy'", "'destroy'")
end
L.sandbox()

-- A ---------------------------------------------------------------------------------------------------------------------
L.shape(RAID, '2,57,59', { { 55, 58 }, { 60, 74 }, { 91, 96 } })
L.shape(SEL, '3,13,26,31,32,34', { { 12, 25 }, { 27, 33 }, { 35, 40 } })
L.shape(HEAL, '8,44,45', { { 34, 68 } })
L.shape(PET, '2,19,28', { { 18, 27 }, { 60, 91 } })
L.shape(SHEP, '5,66,81', { { 62, 80 }, { 35, 55 } })

local W
local function safe(fn, ...)
   local ok, r = pcall(fn, ...)
   return ok and r or ('ERROR ' .. tostring(r))
end
local function rec(s) W.calls[#W.calls + 1] = s end

-- raid_timeout_gone -------------------------------------------------------------------------------------------------------
local function raid_world(which, helper)
   W = L.world()
   W.helper = helper
   W.calls = {}
   W.RTO = L.load(W, which, RAID)
   W.modules['stonehearth.ai.observers.raid_timeout_observer'] = W.RTO
   return W
end
local function raider(valid)
   local e = { valid = valid }
   function e:is_valid() return self.valid end
   function e:add_component(n)
      if not self.valid then error('invalid entity') end
      local task = { start = function(t) rec('task started'); return t end }
      return { get_task_group = function() return { create_task = function(_, name) rec('task ' .. name); return task end } end }
   end
   return e
end
local function expire(which, entity, helper)
   raid_world(which, helper)
   local o = L.new(W.RTO, { _sv = { entity = entity, raid_timer = { destroy = function() rec('timer destroyed') end } },
                            __saved_variables = { mark_changed = function() end } })
   local ok, err = pcall(o._on_timer_expire, o)
   return (ok and '' or 'ERROR ') .. table.concat(W.calls, '|') .. ' departing ' .. tostring(o._sv.departing)
end
local function raider_case(which, kind, helper)
   local e = (kind == 'valid' and raider(true)) or (kind == 'gone' and raider(false)) or nil
   return expire(which, e, helper)
end
for _, kind in ipairs({ 'valid', 'gone', 'none' }) do
   local s, p = raider_case('stock', kind), raider_case('patched', kind)
   if kind == 'valid' then
      expect(s == p and s == 'timer destroyed|task stonehearth:depart_visible_area|task started departing true', 'raid B: a raider still here departs as stock: ' .. s .. ' / ' .. p)
   else
      expect(s:sub(1, 6) == 'ERROR ', 'raid B: stock raises for a raider ' .. kind .. ': ' .. s)
      expect(p == 'timer destroyed departing nil', 'raid B: patched: no depart task for a raider ' .. kind .. ': ' .. p)
   end
   for _, h in ipairs({ 'raise', 'nil' }) do
      if kind ~= 'valid' then
         expect(raider_case('patched', kind, h) == 'timer destroyed departing nil', 'raid B: helper ' .. h .. ': the guard needs no helper')
      end
   end
end
raider_case('patched', 'gone')
W.game_loop()
expect(W.has('baked: raid_timeout_gone: on (no switch; _on_timer_expire, stonehearth/' .. RAID .. ':55-58: in its slot)')
       and W.has('baked: raid_timeout_gone: a raid timer ran out after its raider was gone: no depart task (the first time)'), 'raid B: slot + ran lines: ' .. W.dump())
expect(W.reads['mods.stonehearth.stonehearth_expanded_raid_timeout_gone'] == nil, 'raid C: no switch read')
-- D: the bugfix's raider_give_up over the patched file
do
   raid_world('patched')
   W.st.calendar = { parse_duration = function() return 86400 end, set_timer = function() return { destroy = function() end } end }
   local ours = W.RTO._on_timer_expire
   L.bugfix(W)
   W.required_loaded()
   expect(W.has('raider_give_up: applied') and W.RTO._on_timer_expire == ours, 'raid D: raider_give_up applies over the patched file, ours stays: ' .. W.dump())
   local wrapped = 0
   local inner = W.RTO._create_depart_task
   W.RTO._create_depart_task = function(self) wrapped = wrapped + 1; return inner(self) end
   W.calls = {}
   local o = L.new(W.RTO, { _sv = { entity = raider(true) }, __saved_variables = { mark_changed = function() end } })
   o:_on_timer_expire()
   expect(wrapped == 1 and o._sv.departing == true, 'raid D: the patched timer calls the class\'s (wrapped) _create_depart_task')
end
raid_world('patched')
local oth_r = L.other_fn('mods/some_mod/raid.lua')
W.RTO._on_timer_expire = oth_r
W.game_loop()
expect(W.RTO._on_timer_expire == oth_r and W.has('baked: raid_timeout_gone: NOT in its slot: _on_timer_expire is held by mods/some_mod/raid.lua'), 'raid E: another mod left')

-- follow_revoke -----------------------------------------------------------------------------------------------------------
local function sel_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   W.calls, W.listeners = {}, {}
   W.globals._radiant = { om = { Entity = 'Entity' } }
   W.listen = function(obj, ev, a, b)
      local l = { ev = ev, self_ = b and a or nil, fn = b or a, alive = true }
      function l:destroy() rec('unlisten'); self.alive = false end
      W.listeners[#W.listeners + 1] = l
      return l
   end
   W.SEL = L.load(W, which, SEL)
   return W
end
local function follow_status(should, shepherd)
   for _, l in ipairs(W.listeners) do if l.alive then l.fn(l.self_, { should_follow = should, shepherd = shepherd }) end end
end
-- starts following or not; then the status changes in `steps` (true / false)
local function herd(which, start, steps, cfg, helper)
   sel_world(which, cfg, helper)
   local shepherded = { get_following = function() return start end, get_last_shepherd = function() return start and 'shep' or nil end }
   local animal = { get_component = function(_, n)
      return { has_item_type = function() return { get_component = function() return shepherded end } end }
   end }
   local ai = { set_think_output = function(_, o) rec('think_output ' .. tostring(o.shepherd)) end, clear_think_output = function() rec('clear') end }
   local inst = L.new(W.SEL, {})
   inst:start_thinking(ai, animal, {})
   for _, s in ipairs(steps) do follow_status(s, s and 'shep' or nil) end
   inst:stop_thinking(ai, animal, {})
   return table.concat(W.calls, '|')
end
local CASES = {
   { true, { false }, 'think_output shep|unlisten', 'think_output shep|clear|unlisten' },
   { true, { false, true, false }, 'think_output shep|think_output shep|unlisten', 'think_output shep|clear|think_output shep|clear|unlisten' },
   { false, { false, false }, 'unlisten', 'unlisten' },
   { false, { true, true }, 'think_output shep|think_output shep|unlisten', 'think_output shep|think_output shep|unlisten' },
   { true, { false, false }, 'think_output shep|unlisten', 'think_output shep|clear|unlisten' },
}
for i, c in ipairs(CASES) do
   local s, p = safe(herd, 'stock', c[1], c[2]), safe(herd, 'patched', c[1], c[2])
   expect(s == c[3], 'follow B: case ' .. i .. ': stock: ' .. s)
   expect(p == c[4], 'follow B: case ' .. i .. ': patched (a told-to-stay animal no longer has a think output to follow): ' .. p)
   for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(herd, 'patched', c[1], c[2], nil, h) == s, 'follow B: case ' .. i .. ': helper ' .. h .. ': as stock') end
   expect(safe(herd, 'patched', c[1], c[2], { ['mods.stonehearth.stonehearth_expanded_follow_revoke'] = false }) == s, 'follow C: case ' .. i .. ': off: as stock')
end
herd('patched', true, { false })
W.game_loop()
expect(W.has('baked: follow_revoke: on (start_thinking, stonehearth/' .. SEL .. ':12-25: in its slot)')
       and W.has('baked: follow_revoke: on (_on_follow_changed, stonehearth/' .. SEL .. ':27-33: in its slot)')
       and W.has('baked: follow_revoke: an animal told to stay no longer waits to follow its shepherd (the first time)'), 'follow B: slot + ran lines: ' .. W.dump())
sel_world('patched')
local ours_ofc = W.SEL._on_follow_changed
W.SEL._on_follow_changed = L.twin_fn('v981_followrevoke.lua')
W.game_loop()
expect(W.SEL._on_follow_changed == ours_ofc and W.has('baked: follow_revoke: on (_on_follow_changed, stonehearth/' .. SEL .. ':27-33: took it back from'), 'follow E: twin replaced')

-- revive_prefer -----------------------------------------------------------------------------------------------------------
local function heal_world(which, cfg, helper)
   W = L.world({ cfg = cfg })
   W.helper = helper
   local chain = { steps = {} }
   function chain:execute(name, args) self.steps[#self.steps + 1] = { name = name, args = args }; return self end
   W.st.ai = { PREV = {}, BACK = function() return {} end, filter_from_key = function(_, k, p, fn) return fn end,
               create_compound_action = function(_, base) chain.base = base; return chain end }
   W.radiant.entities.get_entity_data = function(t, k) return t.species end
   local c = L.load(W, which, HEAL)
   W.rate = c.steps[1].args.rating_fn
   return W
end
local function target(kind, guts, level)
   local t = { species = kind == 'hearthling' and { id = 'hearthling' } or { id = 'animal' } }
   function t:get_component(n)
      if n == 'pet' then return kind == 'pet' and {} or nil end
      if n == 'stonehearth:expendable_resources' then return { get_value = function() return guts end, get_max_value = function() return 100 end } end
      if n == 'stonehearth:job' then return { get_normalized_level_score = function() return level end } end
   end
   return t
end
local function score(which, kind, guts, level, cfg, helper)
   heal_world(which, cfg, helper)
   return string.format('%.3f', W.rate(target(kind, guts, level)))
end
local HCASES = { { 'hearthling', 95, 0.5 }, { 'hearthling', 90, 1 }, { 'hearthling', 89, 0.5 }, { 'hearthling', 10, 0 }, { 'pet', 100, 0 }, { 'animal', 100, 0 } }
for _, c in ipairs(HCASES) do
   local s, p = safe(score, 'stock', c[1], c[2], c[3]), safe(score, 'patched', c[1], c[2], c[3])
   local revive = c[1] == 'hearthling' and c[2] >= 90
   if revive then
      expect(s == string.format('%.3f', 0.2 + c[3] * 0.55), 'revive B: stock never prefers a hearthling about to be revived (' .. c[2] .. '%): ' .. s)
      expect(p == string.format('%.3f', 0.7 + c[3] * 0.3), 'revive B: patched prefers it (' .. c[2] .. '%): ' .. p)
   else
      expect(s == p, 'revive B: ' .. c[1] .. ' ' .. c[2] .. '%: as stock (' .. s .. ' / ' .. p .. ')')
   end
   for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(score, 'patched', c[1], c[2], c[3], nil, h) == s, 'revive B: helper ' .. h .. ': as stock') end
   expect(safe(score, 'patched', c[1], c[2], c[3], { ['mods.stonehearth.stonehearth_expanded_revive_prefer'] = 'off' }) == s, 'revive C: off: as stock')
end
score('patched', 'hearthling', 95, 0.5)
W.game_loop()
expect(W.has('baked: revive_prefer: a healer rated a hearthling about to be revived as preferred (the first time)') and not W.has('baked: revive_prefer: on ('),
       'revive B: the ran line; no slot line (no slot): ' .. W.dump())

-- pet_destroy_no_town -----------------------------------------------------------------------------------------------------
local function pet_world(which, helper, class_fn)
   W = L.world({ class = class_fn })
   W.helper = helper
   W.calls = {}
   W.globals._radiant = { math = { get_default_rng = function() return {} end } }
   W.st.town = { get_town = function() return W.town end }
   W.PET = L.load(W, which, PET)
   return W
end
local function pet_destroy(which, has_town, helper)
   pet_world(which, helper)
   W.town = has_town and { remove_pet = function() rec('remove_pet') end } or nil
   local owner = { is_valid = function() return true end }
   local p = L.new(W.PET, { _entity = {}, _sv = { owner = owner }, _town_alert_listener = { destroy = function() rec('alert listener destroyed') end } })
   p.release_pet = function() rec('released') end
   local ok, err = pcall(W.PET.destroy, p)
   return (ok and '' or 'ERROR ') .. table.concat(W.calls, '|')
end
local pt_s, pt_p = safe(pet_destroy, 'stock', true), safe(pet_destroy, 'patched', true)
expect(pt_s == pt_p and pt_s == 'remove_pet|released|alert listener destroyed', 'pet B: with a town: as stock: ' .. pt_s .. ' / ' .. pt_p)
local pn_s, pn_p = safe(pet_destroy, 'stock', false), safe(pet_destroy, 'patched', false)
expect(pn_s == 'ERROR ', 'pet B: stock raises for a creature without a town, the rest of destroy never runs: ' .. pn_s)
expect(pn_p == 'released|alert listener destroyed', 'pet B: patched: the rest of destroy runs: ' .. pn_p)
for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(pet_destroy, 'patched', false, h) == pn_p, 'pet B: helper ' .. h .. ': the guard needs no helper') end
pet_destroy('patched', false)
W.game_loop()
expect(W.has('baked: pet_destroy_no_town: on (no switch; destroy, stonehearth/' .. PET .. ':18-27: in its slot)')
       and W.has('baked: pet_destroy_no_town: a creature without a town was destroyed: no pet to remove (the first time)'), 'pet B: slot + ran lines: ' .. W.dump())
expect(W.reads['mods.stonehearth.stonehearth_expanded_pet_destroy_no_town'] == nil, 'pet C: no switch read')

-- shepherd_untracked_animal -----------------------------------------------------------------------------------------------
local function shep_world(which, helper)
   W = L.world()
   W.helper = helper
   W.calls = {}
   W.globals._radiant = { math = { get_default_rng = function() return {} end } }
   W.radiant.mixin = function(cls, mixin) for k, v in pairs(mixin) do if type(v) == 'function' then cls[k] = v end end end
   W.SHEP = L.load(W, which, SHEP, { ['jobs.base_job'] = { initialize = function() end } })
   return W
end
local function animal(id) return { get_id = function() return id end } end
-- ops: 'a<id>' add, 'r<id>' remove
local function flock(which, ops, helper)
   shep_world(which, helper)
   local s = L.new(W.SHEP, { _sv = {} })
   s.has_perk = function() return false end
   s._on_interacted_with_animal = function() end
   W.radiant.events.trigger = function() end
   local out = {}
   for op in ops:gmatch('%S+') do
      local kind, id = op:sub(1, 1), tonumber(op:sub(2))
      local ok, err = pcall(kind == 'a' and s.add_trailing_animal or s.remove_trailing_animal, s, kind == 'a' and animal(id) or id)
      local n = 0
      for _ in pairs(s._sv.trailed_animals or {}) do n = n + 1 end
      out[#out + 1] = op .. (ok and '' or ' ERROR') .. ' ' .. n .. '/' .. tostring(s._sv.num_trailed_animals)
   end
   return table.concat(out, ', ')
end
local f1s, f1p = safe(flock, 'stock', 'a1 r1 r1'), safe(flock, 'patched', 'a1 r1 r1')
expect(f1s == 'a1 1/1, r1 0/0, r1 ERROR 0/-1', 'shepherd B: stock: removing an animal twice counts below zero and raises: ' .. f1s)
expect(f1p == 'a1 1/1, r1 0/0, r1 0/0', 'shepherd B: patched: the second removal does nothing: ' .. f1p)
local f2s, f2p = safe(flock, 'stock', 'a1 a2 r3 r1 r2'), safe(flock, 'patched', 'a1 a2 r3 r1 r2')
expect(f2s == 'a1 1/1, a2 2/2, r3 2/1, r1 1/0, r2 ERROR 0/-1', 'shepherd B: stock: an unknown animal throws the count off: ' .. f2s)
expect(f2p == 'a1 1/1, a2 2/2, r3 2/2, r1 1/1, r2 0/0', 'shepherd B: patched: the count stays the number of animals: ' .. f2p)
expect(safe(flock, 'stock', 'r1') == safe(flock, 'patched', 'r1'), 'shepherd B: no list yet: as stock')
-- random add / remove sequences of distinct adds: patched count always equals the animals trailed, never an error
local rr = L.lcg(99)
for i = 1, 300 do
   local ops, have = {}, {}
   for j = 1, 12 do
      local id = rr(5)
      if have[id] or rr(2) == 1 then ops[#ops + 1] = 'r' .. id; have[id] = nil else ops[#ops + 1] = 'a' .. id; have[id] = true end
   end
   local p = safe(flock, 'patched', table.concat(ops, ' '))
   local ok = not p:find('ERROR', 1, true)
   for n, c in p:gmatch('(%-?%d+)/(%-?%d+)') do if n ~= c then ok = false end end
   expect(ok, 'shepherd B: random ' .. i .. ': ' .. p)
   local s = safe(flock, 'stock', table.concat(ops, ' '))
   if not s:find('ERROR', 1, true) then
      local same = true
      for n, c in s:gmatch('(%-?%d+)/(%-?%d+)') do if n ~= c then same = false end end
      if same then expect(s == p, 'shepherd B: random ' .. i .. ': no unknown removal: as stock') end
   end
end
for _, h in ipairs({ 'raise', 'nil' }) do expect(safe(flock, 'patched', 'a1 r1 r1', h) == f1p, 'shepherd B: helper ' .. h .. ': the guard needs no helper') end
flock('patched', 'a1 r1 r1')
W.game_loop()
expect(W.has('baked: shepherd_untracked_animal: on (no switch; remove_trailing_animal, stonehearth/' .. SHEP .. ':62-80: in its slot)')
       and W.has('baked: shepherd_untracked_animal: an animal the shepherd no longer trails was not counted down again (the first time)'), 'shepherd B: slot + ran lines: ' .. W.dump())

-- ACE ----------------------------------------------------------------------------------------------------------------------
if A.ace then
   -- ACE's class library: a class's destroy is kept as __user_destroy; ours registers that field
   local ucl = L.read(A.ace .. '/radiant/lib/unclasslib.lua')
   local saved_class = rawget(_G, 'class')
   assert(loadstring(ucl, '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   local ACE_CLASS = rawget(_G, 'class')
   _G.class = saved_class
   local function ace_pet(has_town)
      pet_world('patched', nil, ACE_CLASS)
      W.town = has_town and { remove_pet = function() rec('remove_pet') end } or nil
      local ours = rawget(W.PET, '__user_destroy')
      expect(type(ours) == 'function' and rawget(W.PET, 'destroy') == nil, 'ACE pet: the patched destroy is the class\'s __user_destroy')
      return ours
   end
   -- with ACE's class library only: the slot line names __user_destroy
   local ours = ace_pet(false)
   W.game_loop()
   expect(W.has('baked: pet_destroy_no_town: on (no switch; __user_destroy, stonehearth/' .. PET .. ':18-27: in its slot)'), 'ACE pet: slot line on __user_destroy: ' .. W.dump())
   -- ACE's pet patch mixed in (as ACE's server does with radiant.mixin): its destroy calls ours through _ace_old_destroy
   pet_world('patched', nil, ACE_CLASS)
   W.globals.class = ACE_CLASS
   local acesrc = L.read(A.ace .. '/monkey_patches/ace_pet_component.lua')
   local g = {}
   for k, v in pairs(W.globals) do g[k] = v end
   g.class = ACE_CLASS
   g._radiant = W.globals._radiant
   local AcePet = setfenv(assert(loadstring(acesrc, '@stonehearth_ace/monkey_patches/ace_pet_component.lua')),
                          L.env(g, function(p) if p == 'stonehearth.components.pet.pet_component' then return W.PET end error('require ' .. p) end))()
   for k, v in pairs(AcePet) do if type(v) == 'function' then W.PET[k] = v end end
   expect(rawget(W.PET, '__user_destroy') ~= ours and rawget(W.PET, '_ace_old_destroy') ~= nil, 'ACE pet: ACE\'s destroy holds the slot and keeps ours as _ace_old_destroy')
   W.calls = {}
   local p = W.PET()
   p._entity, p._sv = {}, {}
   p._town_alert_listener = { destroy = function() rec('alert listener destroyed') end }
   W.town = nil
   local ok, err = pcall(function() p:destroy() end)
   expect(ok and table.concat(W.calls, '|') == 'alert listener destroyed', 'ACE pet: a creature without a town: ACE\'s destroy and ours run, no error: ' .. tostring(err) .. ' ' .. table.concat(W.calls, '|'))
   W.game_loop()
   expect(W.has('baked: pet_destroy_no_town: NOT in its slot: __user_destroy is held by stonehearth_ace/monkey_patches/ace_pet_component.lua'),
          'ACE pet: the slot line names ACE\'s wrapper (which calls ours): ' .. W.dump())
   -- ACE replaces the stock heal action file; its own file has the fraction already
   local manifest = L.read(A.ace .. '/manifest.json')
   expect(manifest:find('"stonehearth/ai/actions/health/heal_entity_action.lua": "stonehearth_ace/ai/actions/health/heal_entity_action.lua"', 1, true) ~= nil,
          'ACE: replaces the heal action (revive_prefer acts only in games without ACE)')
   local aceheal = L.read(A.ace .. '/ai/actions/health/heal_entity_action.lua')
   expect(aceheal:find('MIN_GUTS_PERCENTAGE_TO_PREFER = 0.9', 1, true) ~= nil, 'ACE: its heal action compares with 0.9 itself')
   for _, f in ipairs({ RAID, SEL, PET, SHEP }) do expect(not manifest:find('"stonehearth/' .. f, 1, true), 'ACE: ' .. f .. ' not replaced') end
   local aceshep = L.read(A.ace .. '/monkey_patches/ace_shepherd.lua')
   expect(not aceshep:find('function AceShepherdClass:remove_trailing_animal', 1, true), 'ACE: its shepherd patch leaves remove_trailing_animal alone')
end
L.finish()
