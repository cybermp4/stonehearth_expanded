-- Offline functional test for mods\stonehearth_expanded_hcprobe\hcprobe_combat.lua (ranged-combat probe, logging only): fake archers,
-- hostiles and combat service; checks the R1 out-of-range abort prediction and the shot, an R6 stall, and the
-- SHOOTING / ELEVATION_BLOCKED / NO_TARGET_BUT_HOSTILE/SENSOR_MISS classes in the cmin line.
-- Usage: luarun.exe <lua dll> hcprobe_combat_test.lua <hcprobe_combat.lua>
local f = assert(io.open(arg[1], 'rb')); local src = f:read('*a'); f:close()
local mk = assert(loadstring(src, "@hcprobe_combat.lua"))().make
local NOW = 100
local GNOW = 50000
local logs, counts = {}, {}
local function P(x, y, z) return { x = x, y = y, z = z, to_int = function(s) return { x = s.x, y = s.y, z = s.z } end } end
-- entities
local function ent(id, loc, pid)
  local e = { id = id, loc = loc, pid = pid, comps = {} }
  function e:is_valid() return true end
  function e:get_id() return self.id end
  function e:get_player_id() return self.pid end
  function e:get_component(n) return self.comps[n] end
  function e:get_uri() return self.uri or 'x' end
  return e
end
local archer = ent(1, P(0, 0, 0), 'player_1')
local archer2 = ent(2, P(100, 0, 0), 'player_1')
local gob = ent(10, P(20, 0, 0), 'goblins')
local high = ent(11, P(100, 30, 5), 'goblins')
local weapon = ent(50, P(0,0,0), 'player_1')
local sensor_has = {}
archer.comps.sensor_list = { get_sensor = function() return { is_valid = function() return true end, contains_contents = function(_, id) return sensor_has[id] end } end }
-- R10: two footmen (melee weapon, job role melee_combat): one fighting a cougar 2 blocks away, one holding a cougar 200
-- blocks away (a stale primary target)
local sword = ent(51, P(0,0,0), 'player_1'); sword.melee = true
local melee_job = { has_role = function(_, r) return r == 'melee_combat' end }
local fm1 = ent(3, P(0, 0, 10), 'player_1'); fm1.weapon = sword; fm1.comps['stonehearth:job'] = melee_job
local fm2 = ent(4, P(0, 0, 0), 'player_1'); fm2.weapon = sword; fm2.comps['stonehearth:job'] = melee_job
local cougar_near = ent(20, P(0, 0, 12), 'animals'); cougar_near.uri = 'stonehearth:monsters:forest:cougar'
local cougar_far = ent(21, P(200, 0, 0), 'animals'); cougar_far.uri = 'stonehearth:monsters:forest:cougar'
local primary = { [2] = high, [3] = cougar_near, [4] = cougar_far }
local stance = { [1] = 'aggressive', [2] = 'aggressive' }
local cooldown = {}
_G.radiant = {
  get_realtime = function() return NOW end,
  gamestate = { now = function() return GNOW end },
  entities = {
    get_entity_data = function(w, k) if w.melee then return {} end return { range = 30 } end,
    get_world_grid_location = function(e) return e.loc end,
    get_world_location = function(e) return e.loc end,
    is_standing_on_ladder = function() return false end,
    is_entity_suspended = function() return false end,
  },
}
local timers = {}
_G.stonehearth = {
  player = { is_npc = function(_, e) return e.pid ~= 'player_1' end, are_player_ids_hostile = function(_, a, b) return a ~= b end },
  population = { get_all_populations = function() return { goblins = { get_citizens = function() return { each = function() local t = { gob, high }; local i = 0; return function() i = i + 1; if t[i] then return i, t[i] end end end } end } } end },
  game_speed = { get_game_speed = function() return 1 end },
  combat = {
    get_main_weapon = function(_, e) return e.weapon or weapon end,
    get_weapon_range = function() return 30 end,
    in_range = function(_, a, t, w)
      if not t then return false end
      local dy = a.loc.y - t.loc.y; local R = 30
      if dy >= 0.5 * R then return false end
      local adj = R * math.sqrt(1 + 2 * dy / R)
      local d = math.sqrt((a.loc.x - t.loc.x)^2 + (a.loc.z - t.loc.z)^2)
      return d <= adj
    end,
    has_line_of_sight = function() return true end,
    get_primary_target = function(_, e) return primary[e.id] end,
    get_stance = function(_, e) return stance[e.id] end,
    has_leash = function() return false end,
    is_point_outside_leash = function() return false end,
    is_entity_outside_leash = function() return false end,
    get_combat_state = function(_, e) return { in_cooldown = function(_, n) return cooldown[e.id] end, get_cooldown_end_time = function() return GNOW + 300 end } end,
    set_timer = function(self, reason, dur, fn) timers[#timers + 1] = fn; return {} end,
  },
}
-- classes
local AttackRanged = { run = function() end, _shoot = function() end, start_thinking = function() end, _choose_attack_action = function() end }
local Wait = { start_thinking = function(self, ai, entity) stonehearth.combat:set_timer('WaitForGlobalAttackCooldown attack recover', 1, function() end) end }
-- R11: stock-like idle actions (run, no stop); args.boom simulates a preemption unwinding run
local Shuffle = { run = function(self, ai, entity, args)
   entity.loc = P(entity.loc.x + (args.step or 0), entity.loc.y, entity.loc.z)
   if args.boom then error('unwind (preempted)', 0) end
end }
local Ready = { run = function(self, ai, entity, args) if args.boom then error('unwind (preempted)', 0) end end }
local classes = { ['stonehearth:actions:combat:attack:ranged'] = AttackRanged, ['stonehearth:actions:combat:wait_for_global_attack_cooldown'] = Wait,
                  ['stonehearth:actions:combat:idle:shuffle'] = Shuffle, ['stonehearth:actions:combat:idle:ready'] = Ready }
local function pack(...) return { n = select('#', ...), ... } end
local HC = {
  log = function(m) logs[#logs + 1] = m end, rt = function() return NOW end, gt = function() return 0 end,
  get_cls = function(u) return classes[u] end, require = function() return nil end,
  wrap = function(cls, name, before, after)
    local orig = cls and cls[name]; if type(orig) ~= 'function' then return false end
    cls[name] = function(self, ...)
      if before then local ok, err = pcall(before, self, ...); if not ok then print('before err ' .. name .. ': ' .. tostring(err)) end end
      local a = pack(...); local r = pack(orig(self, ...))
      if after then local ok, err = pcall(after, self, a, r); if not ok then print('after err ' .. name .. ': ' .. tostring(err)) end end
      return unpack(r, 1, r.n)
    end
    return true
  end,
  mark = function(cls, tag) if cls['_m' .. tag] then return false end cls['_m' .. tag] = true return true end,
  count = function(k, n) counts[k] = (counts[k] or 0) + (n or 1) end,
  take_counts = function(p) local t = {} for k, v in pairs(counts) do t[#t + 1] = k:sub(#p + 1) .. '=' .. v end table.sort(t) counts = {} return table.concat(t, ' ') end,
  hist = function() end, status_of = function() return 'combat' end, activities = function() return 'combat', {} end,
  citizens = function() return { { player_id = 'player_1', entity = archer }, { player_id = 'player_1', entity = archer2 },
                                 { player_id = 'player_1', entity = fm1 }, { player_id = 'player_1', entity = fm2 } } end,
  examples = function(l, m) return table.concat(l, ' ') end,
}
local c = mk(HC)
print('install: ' .. c.install())
-- R1: a run while out of range, then a shot
AttackRanged.run({}, {}, archer, { target = high })
AttackRanged._shoot({}, archer, gob, {})
-- R6: wait for archer2, the timer fires while still in cooldown -> stall
Wait.start_thinking({}, {}, archer2, {})
cooldown[2] = true
timers[#timers]()
-- samples
c.sample()
NOW = NOW + 20
c.sample()
c.minute()
print(logs[#logs])
assert(logs[#logs]:find('SHOOTING=1', 1, true), 'archer1 shooting in first sample')
assert(logs[#logs]:find('ELEVATION_BLOCKED=2', 1, true), 'archer2 blocked by elevation in both samples')
assert(logs[#logs]:find('NO_TARGET_BUT_HOSTILE/SENSOR_MISS=1', 1, true), 'archer1 sees goblin not in its sensor in the second sample')
assert(logs[#logs]:find('stall=1', 1, true) and logs[#logs]:find('abort_out_of_range=1', 1, true) and logs[#logs]:find('shots=1', 1, true), 'counters')
print('FUNC OK')
-- R10: the cmelee line comes right before cmin
local melee_line = logs[#logs - 1]
print(melee_line)
assert(melee_line:find('cmelee units=2 samples=4 classes[ENGAGED=2 TARGET_FAR=2]', 1, true), 'cmelee classes')
assert(melee_line:find('4:TARGET_FAR h200/dy0 stonehearth:monsters:forest:cougar@animals#21{combat}', 1, true), 'the far target is named with its distance and the running action')
assert(melee_line:find('3:ENGAGED h2/dy0', 1, true), 'the engaged footman')
assert(not logs[#logs]:find('archers=4', 1, true) and logs[#logs]:find('archers=2', 1, true), 'footmen are not counted as archers')
print('MELEE OK')
-- R11: idle shuffle / ready outcomes
assert(type(Shuffle.stop) == 'function' and type(Ready.stop) == 'function', 'R11 gave both an (empty) stop')
local i1, i2, i3, i4, i5 = {}, {}, {}, {}, {}
Shuffle.run(i1, {}, archer, { step = 2 }); Shuffle.stop(i1, {}, archer, {})              -- ran to the end, then stop
assert(not pcall(Shuffle.run, i2, {}, archer, { step = 1, boom = true }), 'the unwind passes through the wrapper')
Shuffle.stop(i2, {}, archer, {})                                                        -- cut after 1 block
assert(not pcall(Shuffle.run, i3, {}, archer, { step = 0.2, boom = true }))
Shuffle.stop(i3, {}, archer, {})                                                        -- cut after 0.2 blocks
Shuffle.stop(i4, {}, archer, {})                                                        -- stop without a run: nothing
Ready.run(i5, {}, fm1, {}); Ready.stop(i5, {}, fm1, {})                                 -- melee, done
local i6 = {}
assert(not pcall(Ready.run, i6, {}, fm2, { boom = true })); Ready.stop(i6, {}, fm2, {})  -- melee, cut
Shuffle.run({}, {}, gob, { step = 1 })                                                  -- not a player unit: not counted
c.minute()
local cm = logs[#logs]
print(cm)
for _, want in ipairs({ 'idle_shuffle_run=3', 'idle_shuffle_done=1', 'idle_shuffle_cut=2', 'idle_shuffle_cut_m1=1',
                        'idle_shuffle_cut_m0=1', 'midle_ready_run=2', 'midle_ready_done=1', 'midle_ready_cut=1' }) do
  assert(cm:find(want, 1, true), 'R11 counter ' .. want)
end
assert(not cm:find('idle_shuffle_cut_m2', 1, true) and not cm:find('midle_shuffle', 1, true), 'R11 no stray counters')
print('IDLE OK')
