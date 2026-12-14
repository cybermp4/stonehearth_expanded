-- Offline test for stonehearth_expanded_bugfix backpack_to_storage and stonehearth_expanded_ace PATCH 113
-- backpack_to_storage_ace (1.1 item 19 option 4: the restock errand start, the idle drop, the workshop / patrol / ACE's
-- training starts take the hands and backpack into storage; what no storage takes stays in the backpack, user
-- 2026-12-03: no item on the ground on the way to a task), and task_start_backpack's full backpack (into storage first,
-- or over its capacity by one). Loads the REAL stock 1.1.0.949 drop_backpack_contents_on_ground_action.lua,
-- drop_carrying_when_idle_action.lua, drop_carrying_now_action.lua, execute_restock_errand_action.lua,
-- work_at_workshop_action.lua, work_at_workshop_type.lua and patrol_action.lua (through stock's compound_action_factory.lua;
-- an ACE game loads ACE's overrides and training, and mixes in ACE's idle monkey patch), with every fix of both mods
-- applied as the game applies them (combat_keep_backpack, idle_drop_grace / PATCH 110, task_start_backpack / PATCH 112 wrap
-- the same actions), in the three orders an ACE game can have. Runs: the real action code with an AI whose executes do
-- what the game's actions do (pickup from the backpack, the walk + putdown into a storage, the stock drop through the real
-- DropCarryingNow), the engine's stop after a run or an abort, game time for the watchdog.
--  A. marking: on by default; the errand's step 3 marked 'errand' and step 2 stow + stay (task_start_backpack on) or not
--     (off); the workshop (both), patrol starts marked; the rest of the step lists unchanged; the idle run wrapped over
--     idle_drop_grace's, the idle think gated over combat_keep_backpack's; the arguments declared; switch off / the other mod / a
--     changed drop run: nothing; a changed errand / patrol keeps the stock drop there; no caller left: not applied and the
--     drop action back to stock; ACE game in all three orders: ACE's errand, workshop, patrol, training and idle drop
--     marked by PATCH 113, the stock workshop-by-type by the bugfix; PATCH 113 off / the bugfix switch off
--  B. unloads: each item to the nearest storage that takes it, in walking order, leases released, counted; reservations;
--     kept in the backpack (nothing on the ground): storages full / no filter / unreachable / another town's item / a lent
--     worker's home-town item / not restockable / no town; an NPC: stock; leftovers: the idle drop waits for new items or
--     RETRY; a fight: the backpack stays packed, the hands go into it; a carried creature: forced on the ground, the rest
--     into storage; full on arrival: the next storage, else back into the backpack; no path (PATH_LIMIT) / stuck after
--     moving (STILL_LIMIT): given up, that storage skipped for FORGET; both limits pathfinder time (game time / speed:
--     at 4x a path found after 3 game hours is waited for, none is given up after 4, the storage then skipped for 8), the first give-up logged with its
--     step and probed (PROBES); trips walk first (the item stays in the backpack until the storage is reached); stopped
--     before the first step: counted, not held against the storage, the item still in the backpack; trips cut short at
--     the storage: CUTS of them skip the storage; the
--     citizen killed; a plan that fails (kept, logged once); the full-backpack rule (as few as frees one place, what no
--     storage takes first; not in a fight); the errand gate (hands, untried items, a full backpack, stale leftovers; not
--     without the idle unload; the hands / untried items at most GATE, a full backpack or hands that would fill it on;
--     an unload starts the wait afresh); a failing plan counts as tried (a full backpack frees one place); leftovers kept
--     for want of room tried again after RETRY_ROOM, the others after RETRY; a trip stopped on the way (preemption) only
--     interrupted, not held against the storage; the errand's step 2 (into the backpack) and step 3 (leftovers: goes
--     on; new items: unload, abort, given back); the workshop start; another caller: stock, counted; switch off: stock
--  D. task starts with a full backpack: into storage first and the task plans again; STAY: over its capacity; no storage:
--     over; full on arrival: over and plans again; already over: forced on the ground; room: the backpack; option 4 off:
--     the stock drop (forced); a trip cut short: its lease and watchdog end with DropCarryingNow's stop
--  C. ACE game: ACE's idle drop, errand and training start; the combat wrapper over the unload in a fight; ACE's universal
--     storage measured at its nearest access node; the high-quality list
--  E. the unload action (backpack_to_storage_top): given once per citizen through the idle drop's add_action (switches
--     read there); a top compound (priority, sunk-cost boost; goto_entity, pickup, drop with the think output); stock and
--     ACE games; think: the nearest storage for an item the AI state knows, no lease; nothing goes: settled, a timer
--     (leftovers not planned again); no path while thinking: given up, skipped, the next storage; start: leased, counted;
--     stopped / cut / full: the item back into the backpack; the idle drop then only stows the hands and keeps the
--     full-backpack rule; a full backpack the unload action does not empty within FULL_GATE of pathfinder time counted
--     at the idle drops (1x and 4x; a long gap counts FULL_GAP; not full ends the clock): one place freed, leftovers,
--     the errand gate opens (1.1); the idle gate; the probe (switch, PROBES); the stop probe (issue #16: kind, run
--     stack at the stop and 10 game s later, the minute line; no run stack; off with the switch)
-- Usage: luarun.exe <lua dll> backpack_storage_test.lua <stock stonehearth dir> <radiant dir> <ACE dir>
--          <stonehearth_expanded_bugfix_server.lua> <stonehearth_expanded_ace_server.lua> [mutation]
--   mutations (each must FAIL): see MUT
local K, R, A, BF_PATH, EA_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local BF_SRC, EA_SRC = read(BF_PATH), read(EA_PATH)
local MUT = {
   default_off = { 'bf', "BTS.on = function() return config('backpack_to_storage', true) == true end", "BTS.on = function() return config('backpack_to_storage', false) == true end" },
   no_reserve = { 'bf', "               if sc and sc:can_reserve_space() then\n", "               if sc and not sc:is_full() then\n" },
   no_connected = { 'bf', "                  if ctx.connected[sid] and not BTS.skipped(ctx.eid, sid, ctx.now) then\n", "                  if not BTS.skipped(ctx.eid, sid, ctx.now) then\n" },
   no_owner_check = { 'bf', "   if radiant.entities.get_player_id(item) ~= player_id then\n", "   if false then\n" },
   no_restock_check = { 'bf', "   if radiant.entities.is_material(root, 'no_restock') then\n", "   if false then\n" },
   no_fight_check = { 'bf', "   if okt and target ~= nil and target:is_valid() then return keep_all('fighting') end\n", "" },
   no_replan = { 'bf', "   if moved and site ~= 'idle' then\n", "   if false then\n" },
   no_release = { 'bf', "   if plan then\n      for _, t in ipairs(plan.trips) do BTS.unlease(t) end\n", "   if plan then\n" },
   no_skip = { 'bf', "         BTS.remember(entity, trip.storage, true)\n         BTS.release(self)\n", "         BTS.release(self)\n" },
   no_cut = { 'bf', "      BTS.remember(entity, trip.storage, false)\n", "" },
   no_path_limit = { 'bf', "      if not trip.moved and trip.waited >= BTS.dur('PATH_LIMIT') then\n", "      if false then\n" },
   no_speed = { 'bf', "   return ok and type(s) == 'number' and s > 1 and s or 1\n", "   return 1\n" },
   old_path_limit = { 'bf', "CHECK = '1m', PATH_LIMIT = '1h',", "CHECK = '1m', PATH_LIMIT = '15m'," },
   path_stop_cut = { 'bf', "      if trip.phase == 'drop' and arrived then\n", "      if (trip.phase == 'drop' or not walked) and (arrived or not walked) then\n" },
   stop_as_interrupted = { 'bf', "      elseif walked or trip.phase ~= 'walk' then\n", "      elseif true then\n" },
   no_path_first = { 'bf', "               ai:execute('stonehearth:goto_entity', { entity = trip.storage })\n", "" },
   back_untaken = { 'bf', "            if took and radiant.entities.get_carrying(entity) == item then\n", "            if radiant.entities.get_carrying(entity) == nil and backpack:contains_item(item:get_id()) then backpack:remove_item(item:get_id()); radiant.entities.drop_carrying_on_ground(entity, item) elseif took then\n" },
   no_first_log = { 'bf', "         BTS.first_failure(why, entity, trip)\n", "" },
   forget_game_time = { 'bf', "   e.till = now + BTS.dur('FORGET') * BTS.speed()\n", "   e.till = now + BTS.dur('FORGET')\n" },
   no_next_storage = { 'bf', "            if not BTS.lease(trip, eid, BTS.now()) then break end\n", "            if true then break end\n" },
   ground_kept = { 'bf', "      BTS.into_backpack(ai, entity)                          -- (the hands must be empty", "      ai:execute('stonehearth:drop_carrying_now')                          -- (the hands must be empty" },
   no_unblock = { 'bf', "   BTS.release(self)\n   BTS.unblock(ai, entity, plan)\n", "   BTS.release(self)\n" },
   unblock_all = { 'bf', "      if not bp:is_full() then break end\n", "" },
   no_settle = { 'bf', "   BTS.unblock(ai, entity, plan)\n   BTS.settle(entity, plan)\n", "   BTS.unblock(ai, entity, plan)\n" },
   no_idle_gate = { 'bf', "and not ai.CURRENT.carrying and BTS.on() and BTS.idle_waits(entity) then\n", "and not ai.CURRENT.carrying and BTS.on() and false then\n" },
   no_gate = { 'bf', "         local why = BTS.blocked(entity, ai.CURRENT.carrying)\n", "         local why = nil\n" },
   gate_without_idle = { 'bf', "   if not BTS.idle_ready then return nil end\n", "" },
   no_errand_skip = { 'bf', "   if site ~= 'idle' and not radiant.entities.get_carrying(entity) and BTS.settled(entity, true) then\n", "   if false then\n" },
   errand_walks = { 'bf', "BTS.STAY = { errand = 'backpack_to_storage_errand_stay', ", "BTS.STAY = { " },
   patrol_walks = { 'bf', ", patrol = 'backpack_to_storage_patrol_stay',", "," },
   workshop_walks = { 'bf', "workshop = 'backpack_to_storage_workshop_stay', ", "" },
   training_walks = { 'bf', ", training = 'backpack_to_storage_training_stay' }", " }" },
   stay_everywhere = { 'bf', "local key = BTS.STAY[site]; return key ~= nil and", "local key = BTS.STAY[site] or 'backpack_to_storage_errand_stay'; return key ~= nil and" },
   errand_stay_settles = { 'bf', "      if #plan.trips == 0 or stuck then\n         BTS.unblock(ai, entity, plan)\n         BTS.settle(entity, plan)\n      end\n      BTS.report()\n      return\n",
                           "      BTS.unblock(ai, entity, plan)\n      BTS.settle(entity, plan)\n      BTS.report()\n      return\n" },
   errand_stay_ignores_switch = { 'bf', "return key ~= nil and config(key, true) == true end", "return key ~= nil end" },
   no_idle_mark = { 'bf', "   return TSB.proxy(ai, BTS.DROP, { [BTS.ARG] = 'idle' })\n", "   return ai\n" },
   no_pins = { 'bf', "      if not same_span(cls[p[1]], file, p[2], p[3]) then\n", "      if false then\n" },
   farthest = { 'bf', "if a.d ~= b.d then return a.d < b.d end", "if a.d ~= b.d then return a.d > b.d end" },
   combat_rejects_bts = { 'bf', "   if (not same_span(DBC.run, BACKPACK_DROP_FILE, 7, 28) and not (bts_run ~= nil and DBC.run == bts_run))\n", "   if (not same_span(DBC.run, BACKPACK_DROP_FILE, 7, 28))\n" },
   combat_no_delegate = { 'bf', "         if bts_run ~= nil and stock_run == bts_run and type(args) == 'table' and args[bts.ARG] ~= nil and bts.on() then\n", "         if false then\n" },
   no_uninstall = { 'bf', "      if fresh then BTS.uninstall() end\n", "" },
   no_room = { 'bf', "                  stored, walked = bts.room(self, ai, entity)\n", "" },
   room_no_replan = { 'bf', "                  stored, walked = bts.room(self, ai, entity)\n", "                  stored = bts.room(self, ai, entity)\n" },
   room_walks = { 'bf', "\n             room = 'backpack_to_storage_room_stay', room_over =", "\n             room_over =" },
   room_stay_over = { 'bf', "      and bp:get_num_items() < bp:get_capacity() + TSB.OVER then", "      then" },
   room_stay_ignores_switch = { 'bf', "   if BTS.stay_on('room') and bp and", "   if bp and" },
   room_over_walks = { 'bf', ", room_over = 'backpack_to_storage_room_over_stay' }", " }" },
   room_over_ignores_switch = { 'bf', "   if BTS.stay_on('room') and BTS.stay_on('room_over') and bp and", "   if bp and" },
   room_over_not_counted = { 'bf', "      BTS.counts.room_over_stay = BTS.counts.room_over_stay + 1\n", "" },
   no_top_cool = { 'bf', "         if BTS.top_cool_on() then BTS.top_cool[entity:get_id()] = BTS.now() + BTS.dur('TOP_COOL') end\n", "" },
   top_cool_forever = { 'bf', "      if BTS.top_cool_on() and cool > BTS.now() then", "      if BTS.top_cool_on() then" },
   top_cool_ignores_switch = { 'bf', "      if BTS.top_cool_on() and cool > BTS.now() then", "      if cool > BTS.now() then" },
   no_dcn_stop = { 'bf', "         if type(bts) == 'table' and type(bts.release) == 'function' then bts.release(self, entity, true) end\n", "" },
   no_over = { 'bf', "         if not got and radiant.entities.get_carrying(entity) == carried then\n               got, why = TSB.stow_now(entity, true)", "         if not got and radiant.entities.get_carrying(entity) == carried then\n               got, why = TSB.stow_now(entity, false)" },
   gate_never_opens = { 'bf', "   if not hard and BTS.now() - BTS.wait_since(eid) >= BTS.dur('GATE') then\n", "   if false then\n" },
   gate_opens_hard = { 'bf', "   if not hard and BTS.now() - BTS.wait_since(eid)", "   if BTS.now() - BTS.wait_since(eid)" },
   no_would_fill = { 'bf', "(bp:is_full() or (carrying and bp:get_num_items() + 1 >= bp:get_capacity()))", "bp:is_full()" },
   no_wait_end = { 'bf', "   BTS.wait_end(eid)\n   local bp = entity:get_component('stonehearth:storage')\n   if plan.all == 'fighting'", "   local bp = entity:get_component('stonehearth:storage')\n   if plan.all == 'fighting'" },
   no_fail_settle = { 'bf', "         BTS.settle(entity, failed)\n", "" },
   no_fail_unblock = { 'bf', "         BTS.unblock(ai, entity, failed)\n", "" },
   no_room_retry = { 'bf', "      if BTS.room_reasons[plan.kept[id] or ''] then retry = 'RETRY_ROOM' end\n", "" },
   room_retry_all = { 'bf', "local ids, retry = {}, 'RETRY'", "local ids, retry = {}, 'RETRY_ROOM'" },
   cut_always = { 'bf', "      if trip.phase == 'drop' and arrived then\n", "      if true then\n" },
   cut_never_arrived = { 'bf', "local arrived = here and trip.at and BTS.dist(here, trip.at) <= BTS.NEAR", "local arrived = false" },
   no_place_hook = { 'ea', "   bts.hooks.place = BTS_ACE.place\n", "" },
   ace_ignores_switch = { 'ea', "   if not bts.on() then\n      return 'off (it follows", "   if false then\n      return 'off (it follows" },
   ace_no_grace_accept = { 'ea', " or (grace_run ~= nil and DCI.run == grace_run)) then", ") then" },
   ace_no_sites = { 'ea', "      note(s[6], bts.mark_site(s[1], s[2], s[3], s[4], s[5]))\n", "" },
   -- the unload action (E)
   no_top_hook = { 'bf', "   list[#list + 1] = { key = BTS.TOP_KEY, action = factory, on = function() return BTS.on() and BTS.top_on() end }\n", "" },
   top_default_off = { 'bf', "BTS.top_on = function() return config('backpack_to_storage_top', true) == true end", "BTS.top_on = function() return config('backpack_to_storage_top', false) == true end" },
   top_hook_ignores_switch = { 'bf', "            if not rawget(self, m.key) and m.on() then\n", "            if not rawget(self, m.key) then\n" },
   top_think_lease = { 'bf', "      BTS.unlease(t)\n      local known = items == nil\n", "      local known = items == nil\n" },
   top_no_think_limit = { 'bf', "      if trip.waited >= BTS.dur('PATH_LIMIT') then\n         c.top_no_path", "      if false then\n         c.top_no_path" },
   top_no_skip = { 'bf', "         BTS.remember(entity, trip.storage, true)\n         BTS.report()\n         st.trip = nil\n", "         BTS.report()\n         st.trip = nil\n" },
   top_no_back = { 'bf', "         local okb, got = pcall(TSB.stow_now, entity, true)\n", "         local okb, got = false, nil\n" },
   top_no_start_lease = { 'bf', "   trip.lease = lease\n   local c = BTS.counts\n   c.top = c.top + 1\n", "   lease.destroy(lease)\n   local c = BTS.counts\n   c.top = c.top + 1\n" },
   top_carried = { 'bf', "   if type(ai.CURRENT) == 'table' and ai.CURRENT.carrying then\n", "   if false then\n" },
   top_cur_check = { 'bf', "      if not trip and known and not t.carried then trip = t end\n", "      if not trip and not t.carried then trip = t end\n" },
   top_no_leftovers = { 'bf', "   if left and BTS.settled(entity, true) then\n", "   if false then\n" },
   top_no_settle = { 'bf', "      if #plan.trips == 0 then BTS.settle(entity, plan) end\n", "" },
   idle_top_walks = { 'bf', "   if site == 'idle' and BTS.top_for(entity) then\n", "   if false then\n" },
   idle_top_lease = { 'bf', "      -- the hands go into the backpack, and a backpack nothing more can leave keeps the full-backpack rule\n      for _, t in ipairs(plan.trips) do BTS.unlease(t) end\n", "" },
   idle_top_settles = { 'bf', "      if #plan.trips == 0 or stuck then\n         BTS.unblock(ai, entity, plan)\n", "      if true then\n         BTS.unblock(ai, entity, plan)\n" },
   idle_gate_top = { 'bf', "   return bp ~= nil and bp:get_type() == 'backpack' and not bp:is_full()\n", "   return false\n" },
   top_for_all = { 'bf', "      return type(aic) == 'table' and rawget(aic, BTS.TOP_KEY) == true\n", "      return true\n" },
   no_probe = { 'bf', "   if why ~= 'gave_up' then BTS.probe(why, entity, trip) end\n", "" },
   probe_ignores_switch = { 'bf', "   if c.probes >= BTS.PROBES or not BTS.probe_on() then return end\n", "   if c.probes >= BTS.PROBES then return end\n" },
   fp_no_tally = { 'bf', "         if why == 'no_path' and trip.phase == 'walk' then pcall(BTS.fp_tally, trip) end\n", "" },
   fp_no_seen = { 'bf', "      pcall(BTS.fp_seen, self, entity, args)\n", "" },
   fp_no_forget = { 'bf', "   BTS.fp_forget(trip)\n   if phase == 'walk'", "   if phase == 'walk'" },
   fp_ignores_switch = { 'bf', "   if phase == 'walk' and BTS.probe_on() then", "   if phase == 'walk' then" },
   no_full_gate = { 'bf', "      if #plan.trips == 0 or stuck then\n", "      if #plan.trips == 0 then\n" },
   full_gap_uncapped = { 'bf', "   local dt = math.min(now - f.last, BTS.dur('FULL_GAP'))\n", "   local dt = now - f.last\n" },
   full_clock_kept = { 'bf', "      if f then BTS.full[eid], BTS.fulls = nil, BTS.fulls - 1 end\n      return false\n", "      return false\n" },
}
if MUTATION then
   local m = assert(MUT[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local n
   if m[1] == 'bf' then BF_SRC, n = BF_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%')))
   else EA_SRC, n = EA_SRC:gsub(m[2]:gsub('%p', '%%%0'), (m[3]:gsub('%%', '%%%%'))) end
   assert(n == 1, 'mutation did not apply: ' .. MUTATION .. ' (' .. n .. ')')
end
local setfenv = setfenv                     -- (the harness's own: the task files load in a permissive environment)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local failures = 0
local function expect(c, what) if not c then failures = failures + 1; print('FAIL: ' .. what) end end

-- Point3 (radiant's: fields x y z, + - unary - and * number, to_closest_int, key_value)
local PM = {}
local P3
PM.__index = { key_value = function(p) return p.x .. ',' .. p.y .. ',' .. p.z end,
               to_closest_int = function(p) return P3(math.floor(p.x + 0.5), math.floor(p.y + 0.5), math.floor(p.z + 0.5)) end }
PM.__add = function(a, b) return P3(a.x + b.x, a.y + b.y, a.z + b.z) end
PM.__sub = function(a, b) return P3(a.x - b.x, a.y - b.y, a.z - b.z) end
PM.__unm = function(a) return P3(-a.x, -a.y, -a.z) end
PM.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return P3(a.x * b, a.y * b, a.z * b) end
PM.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
PM.__tostring = function(p) return '(' .. p.x .. ',' .. p.y .. ',' .. p.z .. ')' end
P3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, PM) end
local Point3 = setmetatable({ unit_z = P3(0, 0, 1), unit_y = P3(0, 1, 0), zero = P3(0, 0, 0) }, { __call = function(_, x, y, z) return P3(x, y, z) end })

local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end }) end

-- the task files' load-time code reads services this world does not model: anything missing is "any"
local any
local AM = {}
AM.__index = function() return any end
AM.__call = function() return any end
AM.__add = function() return any end; AM.__sub = AM.__add; AM.__mul = AM.__add; AM.__div = AM.__add; AM.__unm = AM.__add
AM.__concat = function() return 'any' end
any = setmetatable({}, AM)
local function perm(t)
   return setmetatable({}, { __index = function(_, k)
      local v = t[k]
      if v == nil then return any end
      if type(v) == 'table' and getmetatable(v) == nil then return perm(v) end
      return v
   end })
end
local function live(name, own)   -- _G[name] as the current world has it, permissive
   return setmetatable(own or {}, { __index = function(_, k)
      local v = _G[name][k]
      if v == nil then return any end
      if type(v) == 'table' and getmetatable(v) == nil then return perm(v) end
      return v
   end })
end
local TASK_ENV = setmetatable({
   require = function() return any end,
   stonehearth = live('stonehearth'),
   radiant = live('radiant', { log = { create_logger = function() return any end },
                               mods = { require = function() return any end, load_script = function() return any end } }),
   _radiant = live('_radiant'),
}, { __index = function(_, k) local v = _G[k]; if v == nil then return any end return v end })

-- ACE's manifest: the stock AI action paths it overrides -> its file under ai/actions/
local OVERRIDES = {}
if A and A ~= '' then
   for from, to in read(A .. '/manifest.json'):gmatch('"(stonehearth/ai/actions/[^"]+)"%s*:%s*"([^"]+)"') do
      local rel = to:match('^file%(ai/actions/(.+)%)$') or to:match('^stonehearth_ace/ai/actions/(.+)$')
      if rel then OVERRIDES[from] = rel end
   end
end
local ERRAND = 'stonehearth/ai/actions/execute_restock_errand_action.lua'
local WORKSHOP = 'stonehearth/ai/actions/work_at_workshop_action.lua'
local WORKSHOP_TYPE = 'stonehearth/ai/actions/work_at_workshop_type.lua'
local PATROL = 'stonehearth/ai/actions/patrol_action.lua'
local TRAIN = 'stonehearth_ace/ai/actions/training/train_action.lua'
expect(OVERRIDES[ERRAND] == 'execute_restock_errand_action.lua', 'ACE overrides the restock errand (' .. tostring(OVERRIDES[ERRAND]) .. ')')
expect(OVERRIDES[WORKSHOP] ~= nil and OVERRIDES[PATROL] ~= nil and OVERRIDES[WORKSHOP_TYPE] == nil, 'ACE overrides the workshop and patrol starts, not the workshop by type')
local DROP = 'stonehearth:drop_backpack_contents_on_ground'
local ABORT = setmetatable({}, { __tostring = function() return 'ABORT' end })
local MIN, HOUR = 60, 3600

local W
-- an action file as the game's load_script gives it: { chunk name, file } (nil: no such file)
local function where(path)
   if path:find('^stonehearth_ace/') then return path, A .. '/' .. path:sub(#'stonehearth_ace/' + 1) end
   if W.ace and OVERRIDES[path] then return 'stonehearth_ace/ai/actions/' .. OVERRIDES[path], A .. '/ai/actions/' .. OVERRIDES[path] end
   return path, K .. '/' .. path:sub(#'stonehearth/' + 1)
end
local function load_task(path)
   local name, file = where(path)
   local f = io.open(file, 'rb')
   if not f then error('not stubbed ' .. path) end
   f:close()
   local src = read(file)
   if W.edit[name] then src = W.edit[name](src) end
   local chunk = assert(loadstring(src, '@' .. name))
   setfenv(chunk, TASK_ENV)
   return chunk()
end
-- the compound's placeholders (ai.PREV.x, ai.BACK(n).x): named, any use of them (the stock files' ai.PREV.path:get_destination())
-- gives another one, tostring gives the name the tests read
local function placeholder(name)
   return setmetatable({}, { __index = function(_, k) return placeholder(name .. '.' .. k) end,
                             __call = function() return placeholder(name .. '()') end,
                             __tostring = function() return name end })
end
-- functions of a real file at their own lines (same_span pins them), the rest of the file left out
local function at_lines(path, chunkname, header, spans)
   local lines = {}
   for l in (read(path) .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   local out = { header }
   local last = 0
   for _, s in ipairs(spans) do if s[2] > last then last = s[2] end end
   for i = 2, last do out[i] = '' end
   for _, s in ipairs(spans) do for i = s[1], s[2] do out[i] = lines[i] end end
   out[#out + 1] = 'return ' .. header:match('^local (%w+)')
   return assert(loadstring(table.concat(out, '\n'), '@' .. chunkname))()
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, cfg = opts.cfg or {}, buildings = {}, executed = {}, next_id = 0, ace = opts.ace, edit = opts.edit or {},
         tasks = {}, inventories = {}, intervals = {}, timers = {}, now = 1000, give_ups = {}, considered = 0 }
   function W.standable(p) return p.y == 0 end
   function W.entity(kind, loc)
      W.next_id = W.next_id + 1
      local e = { id = W.next_id, kind = kind, loc = loc, valid = true, comps = {} }
      function e:get_id() return self.id end
      function e:is_valid() return self.valid end
      function e:get_component(n) return self.comps[n] end
      function e:get_uri() return self.uri or 'stonehearth:resources:wood:oak_log' end
      function e:get_player_id() if self.player == nil then return 'player_1' end return self.player end
      function e:add_component(n)
         if n == 'mob' then return { get_facing = function() return e.facing or 0 end, get_world_grid_location = function() return e.loc end } end
         self.comps[n] = self.comps[n] or {}
         return self.comps[n]
      end
      setmetatable(e, { __tostring = function() return kind .. e.id end })
      return e
   end
   function W.task(path)
      if not W.tasks[path] then W.tasks[path] = load_task(path) end
      return W.tasks[path]
   end
   _G._physics = { is_standable = function(_, e, p) return W.standable(p) end, get_standable_point = function(_, e, p) return p end }
   _G.class = class
   _G._radiant = { csg = { Point3 = Point3 },
                   sim = { topology = { are_connected = function(a, b) return not b.unreachable end, are_strictly_connected = function() return true end } },
                   om = { Entity = {} }, math = { get_default_rng = function() return { get_int = function(_, a) return a end, get_real = function(_, a) return a end } end } }
   local function place(e, p) e.loc = p end
   _G.radiant = {
      class = class,
      log = { create_logger = function() local lg = {}; local f = function() return lg end; for _, n in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'set_entity' }) do lg[n] = f end; return lg end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end, write = function() end },
      util = { get_global_config = function(key, d)
                  local short = key:gsub('^mods%.stonehearth_expanded_bugfix%.', ''):gsub('^mods%.stonehearth%.', '')
                  local v = W.cfg[short]; if v == nil then return d end return v end,
               is_number = function(v) return type(v) == 'number' end },
      events = { listen = function(o, ev, a, b)
                    if ev == 'radiant:required_loaded' then W.bf_required_loaded = function() b(a) end end
                    if ev == 'stonehearth_ace:server:required_loaded' then W.ea_required_loaded = function() (b or a)(a) end end
                    return { destroy = function() end } end,
                 listen_once = function() return { destroy = function() end } end, trigger_async = function() end, trigger = function() end },
      get_realtime = function() return 0 end,
      math = { round = function(v) return math.floor(v + 0.5) end,
               rotate_about_y_axis = function(v, deg)
                  local d = deg % 360
                  if d == 0 then return v elseif d == 90 then return P3(v.z, v.y, -v.x) elseif d == 180 then return P3(-v.x, v.y, -v.z) else return P3(-v.z, v.y, v.x) end
               end },
      entities = {
         get_world_grid_location = function(e) return e.loc end,
         get_carrying = function(e) return e.carrying end,
         is_carrying = function(e) return e.carrying ~= nil end,
         remove_carrying = function(e) local c = e.carrying; e.carrying = nil; return c end,
         drop_carrying_on_ground = function(e, p) local c = e.carrying; e.carrying = nil; if c then place(c, p) end end,
         turn_to_face = function() end,
         get_entity_data = function() return nil end,
         is_material = function(item, m) return item.material == m end,
         set_player_id = function() end,
         get_player_id = function(e) return e:get_player_id() end,
         get_work_player_id = function(e) return e.work_player or 'player_1' end,
         exists_in_world = function(e) return e.loc ~= nil end,
         exists = function(e) return e ~= nil and e.valid end,
         add_buff = function() end, has_buff = function() return false end,
      },
      terrain = { is_standable = function(e, p) if p == nil then p = e end return W.standable(p) end,
                  place_entity_at_exact_location = function(e, p) place(e, p) end,
                  place_entity = function(e, p) place(e, p) end,
                  find_placement_point = function(p) return P3(p.x + 1, p.y, p.z) end },
      gamestate = { set_timer = function() return { destroy = function() end } end, set_interval = function() return { destroy = function() end } end, now = function() return 0 end },
      set_realtime_timer = function() return { destroy = function() end } end,
      effects = { run_effect = function() return { set_finished_cb = function() end, stop = function() end } end },
      mods = { load_script = function(p)
                  local v = W.scripts[p]
                  if v ~= nil then return v end
                  if p:find('^stonehearth/ai/actions/') or p:find('^stonehearth_ace/ai/actions/') then return W.task(p) end
                  error('not stubbed ' .. p)
               end,
               require = function(p) return W.modules[p] end },
   }
   local function timer(list)
      return function(_, reason, d, fn)
         local t = { fn = fn, reason = reason, dead = false }
         t.destroy = function() t.dead = true end
         if list then list[#list + 1] = t end
         return t
      end
   end
   local UNITS = { m = MIN, h = HOUR, d = 24 * HOUR }
   _G.stonehearth = {
      constants = { building = { building_status = { NONE = 0, PLANNING = 1, BUILDING = 2, PAUSED = 3, FINISHED = 4 } },
                    sleep = { MIN_SLEEPINESS_TO_SLEEP_ON_GROUND = 30, MAX_SLEEPINESS = 100 },
                    construction = { NO_MATERIAL = 'none' }, effects = {}, effect_times = {},
                    inventory = { restock_director = { types = { RESTOCK = 'restock', INPUT_BIN = 'input_bin' }, MAX_CONSIDER_DURATION_MS = 30000 } } },
      building = { get_buildings = function() return { each = function() return function() end end } end },
      ai = { create_activity = function(_, name, args) return { name = name, args = args or {} } end,
             reconsider_entity = function() end, NIL = W,          -- (any unique value: the sentinel)
             PREV = placeholder('PREV'), BACK = function(n) return placeholder('BACK(' .. n .. ')') end },
      town = { get_town = function() return { get_landing_location = function() return P3(0, 0, 0) end } end },
      calendar = { parse_duration = function(_, s) local n, u = tostring(s):match('^(%d+)([mhd])$'); return n and tonumber(n) * UNITS[u] or error('duration ' .. tostring(s)) end,
                   get_elapsed_time = function() return W.now end,
                   debug_game_seconds_to_realtime = function(_, s) return s end,
                   set_interval = timer(W.intervals), set_timer = timer(W.timers) },
      combat = { get_primary_target = function(_, e) return e.target end },
      catalog = { is_item = function(_, uri) return uri ~= 'test:not_an_item' end },
      player = { is_npc = function(_, e) return e.npc == true end },
      inventory = { get_inventory = function(_, p) return W.inventories[p] end },
   }
   _G.stonehearth_ace = opts.ace and { universal_storage = { get_access_nodes_from_storage = function(_, s) return s.nodes end } } or nil
   local Factory = assert(loadstring(read(K .. '/services/server/ai/compound_action_factory.lua'), '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   -- the actions (stock files; ACE's idle monkey patch mixed in like radiant.mixin when ACE's monkey patches run)
   W.DCN = assert(loadstring(read(K .. '/ai/actions/drop_carrying_now_action.lua'), '@stonehearth/ai/actions/drop_carrying_now_action.lua'))()
   W.MDCN = assert(loadstring(read(K .. '/ai/actions/maybe_drop_carrying_now.lua'), '@stonehearth/ai/actions/maybe_drop_carrying_now.lua'))()
   local dbc_src = read(K .. '/ai/actions/drop_backpack_contents_on_ground_action.lua')
   if opts.changed_dbc then dbc_src = dbc_src:gsub('function DropBackpackContentsOnGround:run%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end
   W.DBC = assert(loadstring(dbc_src, '@stonehearth/ai/actions/drop_backpack_contents_on_ground_action.lua'))()
   W.DBC_run = W.DBC.run
   local dci_src = read(K .. '/ai/actions/drop_carrying_when_idle_action.lua')
   if opts.changed_dci then dci_src = dci_src:gsub('function DropCarryingWhenIdle:run%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end
   W.DCI = assert(loadstring(dci_src, '@stonehearth/ai/actions/drop_carrying_when_idle_action.lua'))()
   W.DCI_think = W.DCI.start_thinking
   if opts.ace then
      W.AceIdle = assert(loadstring(read(A .. '/monkey_patches/ace_drop_carrying_when_idle_action.lua'), '@stonehearth_ace/monkey_patches/ace_drop_carrying_when_idle_action.lua'))()
   end
   W.forms = { get_forms = function(e) if e.forms then return e.forms.root, e.forms.iconic end end,
               get_in_world_form = function(e) return e.forms and e.forms.in_world end }
   W.scripts = { ['stonehearth/ai/actions/drop_carrying_now_action.lua'] = W.DCN, ['stonehearth/ai/actions/maybe_drop_carrying_now.lua'] = W.MDCN }
   W.modules = { ['stonehearth.lib.entity_forms.entity_forms_lib'] = W.forms,
                 ['stonehearth.ai.actions.drop_backpack_contents_on_ground_action'] = W.DBC,
                 ['stonehearth.ai.actions.drop_carrying_when_idle_action'] = W.DCI }
   -- the AI component's add_action (244-253), where the unload action is given (LEAVE_SITE's hook)
   if not opts.no_aic then
      W.AIC = at_lines(K .. '/components/ai/ai_component.lua', 'stonehearth/components/ai/ai_component.lua', 'local AIComponent = {}', { { 244, 253 } })
      W.AIC.__index = W.AIC
      function W.AIC:_add_action_internal(uri) self.actions[#self.actions + 1] = uri end
      function W.AIC:add_custom_action(ctor) self.custom[#self.custom + 1] = ctor end
      W.modules['stonehearth.components.ai.ai_component'] = W.AIC
   end
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix, _G.stonehearth_expanded_ace = nil, nil
   assert(loadstring(BF_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   if opts.ace then
      assert(loadstring(EA_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   end
   local function monkey() if opts.ace then for k, v in pairs(W.AceIdle) do if type(v) == 'function' then W.DCI[k] = v end end end end
   if opts.ace_first then monkey(); W.ea_required_loaded(); W.bf_required_loaded()
   elseif opts.monkey_between then W.bf_required_loaded(); monkey(); W.ea_required_loaded()
   else monkey(); W.bf_required_loaded(); if opts.ace then W.ea_required_loaded() end end
   _G.aoc = nil
   return W
end
-- the log line from s on (the mod's own prefix left out)
local function has(s) for _, l in ipairs(W.log) do local at = l:find(s, 1, true); if at then return l:sub(at) end end return nil end
local function BTS() return stonehearth_expanded_bugfix._backpack_to_storage end
local function TSB() return stonehearth_expanded_bugfix._task_start_backpack end
local function diff(t, want)
   local bad = {}
   for k, v in pairs(t) do if v ~= (want[k] or 0) then bad[#bad + 1] = k .. '=' .. v end end
   table.sort(bad)
   return #bad == 0, table.concat(bad, ' ')
end
local function counts(want) return diff(BTS().counts, want) end
local function tcounts(want) return diff(TSB().counts, want) end
local function names(list) local t = {}; for _, x in ipairs(list) do t[#t + 1] = (x:gsub('^stonehearth:', '')) end return table.concat(t, ' > ') end
local function keys(t) local r = {}; for key, v in pairs(t or {}) do r[#r + 1] = tostring(key) .. '=' .. tostring(v) end table.sort(r) return table.concat(r, ',') end
local function steps(path) return W.task(path)._activity_sequence end
local STOW_STAY = 'stonehearth_expanded_stay=true,stonehearth_expanded_stow=true'

-- the world's things -------------------------------------------------------------------------------------------------
local WOOD = function(e) return e.material == 'wood' end
local STONE = function(e) return e.material == 'stone' end
local ANY = function() return true end
-- a storage: its component counts items and reservations as the game's does (can_reserve_space, reserve_space's lease)
local function storage(loc, o)
   o = o or {}
   local s = W.entity('storage', loc)
   s.unreachable, s.nodes, s.walk_to = o.unreachable, o.nodes, o.walk_to
   local sc = { items = {}, n = o.filled or 0, capacity = o.capacity or 8, reserved = 0, full_on_arrival = o.full_on_arrival,
                stall = o.stall, stuck = o.stuck, cut = o.cut, preempt = o.preempt, slow = o.slow, wait_stop = o.wait_stop }
   function sc:get_num_items() return self.n end
   function sc:is_full() return self.full_now or self.n >= self.capacity end
   function sc:can_reserve_space() return self.n + self.reserved < self.capacity end
   function sc:reserve_space(_, reason, k)
      if not self:can_reserve_space() then return nil end
      k = k or 1
      self.reserved = self.reserved + k
      local done = false
      return { destroy = function() if not done then done = true; self.reserved = self.reserved - k end end }
   end
   function sc:contains_item(id) return self.items[id] ~= nil end
   function sc:add_item(item) self.items[item:get_id()] = item; self.n = self.n + 1; item.loc = nil; return true end
   s.comps['stonehearth:storage'] = sc
   s.sc = sc
   return s
end
-- a town's RESTOCK restock director as the bugfix reads it (_storages_by_filter: filter key -> { filter_fn, storages })
local function town(player, entries)
   local by_filter = {}
   for i, e in ipairs(entries) do
      local list, hq = {}, {}
      for _, st in ipairs(e.storages) do list[st:get_id()] = st end
      for _, st in ipairs(e.hq or {}) do hq[st:get_id()] = st end
      by_filter['key' .. i] = { filter_fn = e.filter, storages = list, high_quality_storages = e.hq and hq or nil }
   end
   local director = { _storages_by_filter = by_filter,
                      take_errand_to_consider = function() W.considered = W.considered + 1; return nil end }
   W.inventories[player] = { get_restock_director = function(_, t) if t == 'restock' then return director end end }
   return director
end
local function item(material, o)
   o = o or {}
   local i = W.entity('item', nil)
   i.material, i.player, i.uri = material or 'wood', o.player, o.uri
   if o.creature then i.comps['stonehearth:ai'] = {} end
   return i
end
-- a citizen: its backpack is a storage component of type "backpack" (add_item refuses a full one unless forced, as
-- storage_component.lua's)
local function citizen(loc, carrying, items, o)
   o = o or {}
   local c = W.entity('citizen', loc)
   c.comps['stonehearth:ai'] = {}
   if o.top then c.comps['stonehearth:ai'][BTS().TOP_KEY] = true end   -- (given the unload action, as add_action does)
   c.carrying, c.npc, c.target, c.work_player = carrying, o.npc, o.target, o.work_player
   c.comps['stonehearth:carry_block'] = { set_carrying = function(_, i) c.carrying = i end, get_carrying = function() return c.carrying end }
   local bp = { type = 'backpack', items = {}, n = 0, capacity = o.capacity or 6 }
   function bp:get_type() return self.type end
   function bp:get_items() return self.items end
   function bp:is_empty() return self.n == 0 end
   function bp:get_num_items() return self.n end
   function bp:get_capacity() return self.capacity end
   function bp:is_full() return self.n >= self.capacity end
   function bp:contains_item(id) return self.items[id] ~= nil end
   function bp:add_item(i, force)
      if self.n >= self.capacity and not force then return false end
      self.items[i:get_id()] = i; self.n = self.n + 1; i.loc = nil; return true
   end
   function bp:remove_item(id) local i = self.items[id]; if i then self.items[id] = nil; self.n = self.n - 1 end return i end
   c.comps['stonehearth:storage'] = bp
   c.bp = bp
   for _, i in ipairs(items or {}) do bp:add_item(i, true) end
   return c
end

-- the AI: think (CURRENT, think outputs) and run (executes do what the game's actions do; abort ends the frame)
local function think_ai(carrying, full)
   W.think, W.progress = 0, nil
   return { CURRENT = { carrying = carrying, storage = { full = full or false, items = {}, add_item = function(s, i) s.items[#s.items + 1] = i end } },
            set_think_output = function() W.think = W.think + 1 end, set_utility = function() end,
            set_debug_progress = function(_, s) W.progress = s end }
end
local RUN = { CURRENT = {} }
function RUN.execute(_, name, args)
   W.executed[#W.executed + 1] = name
   local h = W.on[name]
   if h then return h(args) end
end
function RUN.abort(_, reason) W.aborted = reason; error(ABORT, 0) end
function RUN.set_think_output() end
function RUN.set_debug_progress() end
function RUN.set_status_text_key() end
-- a think that never finishes (a path that is never found): game time goes on a minute at a time and the watchdog's
-- checks run (the citizen stands still); its abort ends the frame
local function block()
   W.blocked_from = W.now
   for _ = 1, 600 do
      W.now = W.now + MIN
      for _, t in ipairs(W.intervals) do if not t.dead then t.fn() end end
      if W.aborted then error(ABORT, 0) end
   end
   W.aborted = 'blocked forever (no watchdog)'
   error(ABORT, 0)
end
local function intervals_run() for _, t in ipairs(W.intervals) do if not t.dead then t.fn() end end end
-- game time goes on a minute at a time while the citizen stands still (a path search); the watchdog's checks run
local function wait_game(secs)
   for _ = 1, secs / MIN do
      W.now = W.now + MIN
      intervals_run()
      if W.aborted then error(ABORT, 0) end
   end
end
-- a sub-frame of an action class: run, then its stop (also after an abort, as the engine stops every frame)
local function frame(cls, args)
   local inst = setmetatable({}, cls)
   local ok, err = pcall(inst.run, inst, RUN, W.who, args)
   if cls.stop then inst:stop(RUN, W.who, args) end
   if not ok then error(err, 0) end
end
local function handlers()
   W.on = {
      ['stonehearth:drop_carrying_now'] = function(args)               -- the real DropCarryingNow (task_start_backpack's wrappers)
         local d = setmetatable({}, W.DCN)
         d:start_thinking(think_ai(W.who.carrying, W.who.bp:is_full()), W.who, args or {})
         d:run(RUN, W.who, args or {})
      end,
      [DROP] = function(args) W.drop_args = args; frame(W.DBC, args) end,
      ['stonehearth:pickup_item_type_from_backpack'] = function(args)   -- (pickup_item_type_from_backpack_action.lua 28-76)
         local c, bp = W.who, W.who.bp
         assert(not c.carrying, 'pickup from the backpack with full hands')
         local ids = {}
         for id in pairs(bp.items) do ids[#ids + 1] = id end
         table.sort(ids)
         for _, id in ipairs(ids) do
            local i = bp.items[id]
            if not args.filter_fn or args.filter_fn(i) then bp:remove_item(id); c.carrying = i; return end
         end
         block()                                                           -- (nothing matches: the think never ends)
      end,
      ['stonehearth:goto_entity'] = function(args)                        -- run_to_entity: the path, then the walk
         local c, s = W.who, args.entity
         local sc = s.sc
         W.trips = (W.trips or 0) + 1
         W.walk_carrying, W.walk_reserved = c.carrying, sc.reserved
         if W.fp_think then W.fp_think(c, s) end                           -- (the walk probe's find_path_to_entity start)
         if sc.stall then block() end                                      -- (no path: never moves)
         if sc.wait_stop then                                              -- (the path still searched, then the engine stops the frame)
            wait_game(sc.wait_stop)
            W.aborted = 'preempted'
            error(ABORT, 0)
         end
         if sc.slow then                                                   -- (the path found late: the walk, seen by a check)
            wait_game(sc.slow)
            c.loc = s.walk_to or s.loc
            intervals_run()
         end
         if sc.stuck then                                                  -- (half way, then stuck)
            c.loc = P3(math.floor((c.loc.x + s.loc.x) / 2), 0, math.floor((c.loc.z + s.loc.z) / 2))
            intervals_run()
            block()
         end
         if sc.preempt then                                                -- (half way, then the engine stops the frame)
            c.loc = P3(math.floor((c.loc.x + s.loc.x) / 2), 0, math.floor((c.loc.z + s.loc.z) / 2))
            W.aborted = 'preempted'
            error(ABORT, 0)
         end
         c.loc = s.walk_to or s.loc
         if sc.full_on_arrival then sc.full_now = true end                 -- (another hauler filled it meanwhile)
      end,
      ['stonehearth:drop_carrying_in_storage'] = function(args)          -- goto_entity (there already), the adjacent drop (stock 37-69)
         local c, s = W.who, args.storage
         local sc = s.sc
         W.drops = (W.drops or 0) + 1
         if W.kill_on_drop then W.kill_on_drop() end
         c.loc = s.walk_to or s.loc
         if sc.cut then RUN:abort(tostring(c) .. ' is not adjacent to ' .. tostring(s)) end
         if sc:is_full() then return end                                   -- (full: returns, the item still in the hands)
         local i = c.carrying
         c.carrying = nil
         sc:add_item(i)
      end,
   }
end
-- one run of an action as the engine does it: run, then stop; 'done' or 'aborted'
local function engine_run(cls, args, c)
   W.who, W.executed, W.aborted, W.drop_args, W.trips = c, {}, nil, nil, 0
   handlers()
   local inst = setmetatable({}, cls)
   local ok, err = pcall(inst.run, inst, RUN, c, args)
   if cls.stop then inst:stop(RUN, c, args) end
   if ok then return 'done' end
   if err == ABORT then return 'aborted' end
   error(err, 0)
end
-- a task start's drop step (DropCarryingNow with these args) as the engine runs it: think, run, stop
local function task_start(c, args)
   W.who, W.executed, W.aborted, W.trips = c, {}, nil, 0
   handlers()
   local inst = setmetatable({}, W.DCN)
   local tai = think_ai(c.carrying, c.bp:is_full())
   inst:start_thinking(tai, c, args)
   local th = { carrying = tai.CURRENT.carrying, stored = #tai.CURRENT.storage.items, outs = W.think }
   local ok, err = pcall(inst.run, inst, RUN, c, args)
   if W.DCN.stop then inst:stop(RUN, c, args) end
   if not ok and err ~= ABORT then error(err, 0) end
   return ok and 'done' or 'aborted', th
end
-- the idle drop's think: its outputs (0: it does not offer itself)
local function idle_think(c)
   local tai = think_ai(c.carrying)
   W.DCI.start_thinking(setmetatable({}, W.DCI), tai, c, { hold_position = false })
   return W.think
end
-- the restock errand's think: its outputs, whether the director was asked for an errand, the debug progress
local function errand_think(c)
   local cls = W.task(ERRAND)._base_action
   W.considered = 0
   local tai = think_ai(c.carrying, c.bp:is_full())
   cls.start_thinking(setmetatable({}, cls), tai, c, { type_id = 'restock' })
   return W.think, W.considered, W.progress
end
-- the restock errand as the engine runs it: the compound thinks every step (step 2 here: DropCarryingNow), then start,
-- then the steps in order (2: the drop, 3: the backpack); an abort stops the errand (its stop: give_up_on_errand)
local function run_errand(c)
   W.who, W.executed, W.aborted, W.drop_args, W.give_ups, W.trips = c, {}, nil, nil, {}, 0
   handlers()
   local f = W.task(ERRAND)
   local seq, cls = f._activity_sequence, f._base_action
   local director = { try_start_errand = function() return true end,
                      give_up_on_errand = function(_, e, id) W.give_ups[#W.give_ups + 1] = id end }
   local inst = setmetatable({ _restock_director = director, _errand_id = 7 }, cls)
   local dcn = setmetatable({}, W.DCN)
   local tai = think_ai(c.carrying, c.bp:is_full())
   dcn:start_thinking(tai, c, seq[2].args)
   local th = { carrying = tai.CURRENT.carrying, stored = #tai.CURRENT.storage.items, outs = W.think }
   local ok, err = pcall(function()
      cls.start(inst, RUN, c, {})
      dcn:run(RUN, c, seq[2].args)
      th.after_drop_step = c.carrying
      W.on[DROP](seq[3].args)
   end)
   if not ok and err ~= ABORT then error(err, 0) end
   if W.DCN.stop then dcn:stop(RUN, c, seq[2].args) end
   if not ok then cls.stop(inst, RUN, c, {}) end
   return ok and 'done' or 'aborted', th
end
local function intervals_dead() for _, t in ipairs(W.intervals) do if not t.dead then return false end end return true end
local function in_bp(c, ...) for _, i in ipairs({ ... }) do if not c.bp.items[i:get_id()] or i.loc ~= nil then return false end end return true end
local BREATHS = 'idle:breathe > idle:breathe > drop_backpack_contents_on_ground'
-- the unload action's think as the top frame does it: CURRENT is the citizen as it stands (o.carrying: in the hands at
-- think time; o.lacks: items CURRENT's backpack does not have); returns the instance, its AI and its outputs
-- (out.v: the last think output, nil once cleared; out.n: outputs set; out.cleared)
local function top_think(c, o)
   o = o or {}
   W.who, W.executed, W.aborted, W.drop_args, W.trips = c, {}, nil, nil, 0
   handlers()
   local out = { n = 0, cleared = 0 }
   local items = {}
   for id, i in pairs(c.bp.items) do if not (o.lacks and o.lacks[i]) then items[id] = i end end
   local tai = { CURRENT = { carrying = o.carrying or c.carrying, storage = { items = items } } }
   function tai:set_think_output(t) out.n = out.n + 1; out.v = t end
   function tai:clear_think_output() out.cleared = out.cleared + 1; out.v = nil end
   function tai:set_debug_progress() end
   local inst = setmetatable({}, BTS().top_cls)
   inst:start_thinking(tai, c, {})
   return inst, tai, out
end
-- the unload action run as the engine runs a compound: start, stop_thinking, its three steps with the think output
-- (goto_entity, pickup_item_type_from_backpack, drop_carrying_in_storage), then stop (also after an abort)
local function top_run(c, inst, tai, out)
   W.who, W.executed, W.aborted, W.drop_args, W.trips = c, {}, nil, nil, 0
   handlers()
   local v = out.v
   local ok, err = pcall(function()
      inst:start(RUN, c, {})
      inst:stop_thinking(tai, c, {})
      RUN:execute('stonehearth:goto_entity', { entity = v.storage })
      RUN:execute('stonehearth:pickup_item_type_from_backpack', { filter_fn = v.filter_fn })
      RUN:execute('stonehearth:drop_carrying_in_storage', { storage = v.storage })
   end)
   inst:stop(RUN, c, {})
   if ok then return 'done' end
   if err == ABORT then return 'aborted' end
   error(err, 0)
end
-- the one-shot timers set so far fire (the ones they set wait for the next call)
local function timers_run()
   local now = {}
   for _, t in ipairs(W.timers) do if not t.dead then now[#now + 1] = t end end
   for _, t in ipairs(now) do if not t.dead then t.dead = true; t.fn() end end
end
local function timers_live() local n = 0; for _, t in ipairs(W.timers) do if not t.dead then n = n + 1 end end return n end

-- A ------------------------------------------------------------------------------------------------------------------
world()
expect(has('backpack_to_storage: applied'), 'A: on by default')
local line = has('backpack_to_storage: on (')
expect(line == 'backpack_to_storage: on (the restock errand start, the workshop start, the workshop start (by type), the patrol start, the idle drop: the hands and backpack go into storage first, what no storage takes stays in the backpack; the idle drop waits for new items; the unload action takes the backpack between tasks (its path planned before it runs; priority 0.09, sunk-cost boost 0.15))',
       'A: the on line (' .. tostring(line) .. ')')
expect(has('task_start_backpack: applied') and has('combat_keep_backpack: applied') and has('idle_drop_grace: applied') and has('wrong_material_backpack: applied'),
       'A: the other fixes of the same actions still apply')
local seq = steps(ERRAND)
expect(seq[3].name == DROP and keys(seq[3].args) == 'stonehearth_expanded_unload=errand', 'A: the errand\'s step 3 marked errand (' .. keys(seq[3].args) .. ')')
expect(seq[2].name == 'stonehearth:drop_carrying_now' and keys(seq[2].args) == STOW_STAY, 'A: the errand\'s step 2 marked stow + stay (' .. keys(seq[2].args) .. ')')
expect(keys(steps(WORKSHOP)[1].args) == 'stonehearth_expanded_unload=workshop' and keys(steps(WORKSHOP_TYPE)[1].args) == 'stonehearth_expanded_unload=workshop'
       and keys(steps(PATROL)[2].args) == 'stonehearth_expanded_unload=patrol', 'A: the workshop and patrol starts marked')
do
   local bad = {}
   for _, s in ipairs({ { ERRAND, { [2] = true, [3] = true } }, { WORKSHOP, { [1] = true } }, { WORKSHOP_TYPE, { [1] = true } }, { PATROL, { [2] = true } } }) do
      local fresh, now = load_task(s[1])._activity_sequence, steps(s[1])
      if #fresh ~= #now then bad[#bad + 1] = s[1] .. ' length' end
      for i, a in ipairs(now) do
         if a.name ~= fresh[i].name then bad[#bad + 1] = s[1] .. ' ' .. i .. ':' .. a.name end
         if not s[2][i] then
            local k1, k2 = {}, {}
            for key in pairs(a.args) do k1[#k1 + 1] = key end
            for key in pairs(fresh[i].args) do k2[#k2 + 1] = key end
            table.sort(k1); table.sort(k2)
            if table.concat(k1, ',') ~= table.concat(k2, ',') then bad[#bad + 1] = s[1] .. ' ' .. i .. ' args' end
         end
      end
   end
   expect(#bad == 0, 'A: the other steps unchanged (' .. table.concat(bad, '; ') .. ')')
end
expect(type(W.DBC.args.stonehearth_expanded_unload) == 'table' and W.DBC.args.stonehearth_expanded_unload.type == 'string'
       and W.DBC.args.stonehearth_expanded_unload.default == stonehearth.ai.NIL, 'A: the drop action declares its argument (string, NIL)')
expect(type(W.DCN.args.stonehearth_expanded_stay) == 'table' and W.DCN.args.stonehearth_expanded_stay.type == 'boolean', 'A: DropCarryingNow declares stay')
expect(BTS().idle_runs[W.DCI.run] == true and BTS().idle_ready == true, 'A: the idle drop\'s run wrapped')
expect(W.DCI.start_thinking == BTS().idle_think and W.DCI.start_thinking ~= stonehearth_expanded_bugfix._combat_keep_backpack_think,
       'A: the idle drop\'s think gated over combat_keep_backpack\'s')
expect(W.DBC.run ~= W.DBC_run and type(W.DBC.stop) == 'function', 'A: the drop action wrapped (run, stop)')
-- task_start_backpack off: step 2 stays stock
world({ cfg = { task_start_backpack = false } })
seq = steps(ERRAND)
expect(keys(seq[3].args) == 'stonehearth_expanded_unload=errand' and keys(seq[2].args) == '', 'A: task_start_backpack off: step 3 marked, step 2 stock (' .. keys(seq[2].args) .. ')')
-- switch off, the other mod, a changed drop run: nothing
for _, case in ipairs({ { what = 'switch off', opts = { cfg = { backpack_to_storage = false } }, line = 'backpack_to_storage: NOT applied (off (mods.stonehearth_expanded_bugfix.backpack_to_storage = false; default true))' },
                        { what = 'the other mod', opts = { other_mod = true }, line = 'backpack_to_storage: NOT applied (another mod is installed)' },
                        { what = 'a changed drop run', opts = { changed_dbc = true }, line = 'backpack_to_storage: NOT applied (DropBackpackContentsOnGround:run is neither the stock one' } }) do
   world(case.opts)
   expect(has(case.line), 'A: ' .. case.what .. ': ' .. case.line)
   expect(keys(steps(ERRAND)[3].args) == '' and keys(steps(WORKSHOP)[1].args) == '' and keys(steps(PATROL)[2].args) == '', 'A: ' .. case.what .. ': nothing marked')
   expect(not BTS().idle_runs[W.DCI.run] and W.DBC.stop == nil and W.DBC.args.stonehearth_expanded_unload == nil and not BTS().idle_ready,
          'A: ' .. case.what .. ': the idle drop and the drop action as they were')
end
-- a changed errand or patrol keeps the stock drop there; the others still marked
for _, case in ipairs({
      { what = 'a changed start_thinking', why = 'the restock errand start: start_thinking is not stonehearth/ai/actions/execute_restock_errand_action.lua:11-41', path = ERRAND, step = 3,
        edit = function(s) return s:gsub('function ExecuteRestockErrand:start_thinking%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end },
      { what = 'a changed stop', why = 'the restock errand start: stop is not stonehearth/ai/actions/execute_restock_errand_action.lua:126-137', path = ERRAND, step = 3,
        edit = function(s) return s:gsub('function ExecuteRestockErrand:stop%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end },
      { what = 'a renamed step', why = 'the restock errand start: its steps changed (step 6)', path = ERRAND, step = 3,
        edit = function(s) return s:gsub("'stonehearth:fill_storage_from_backpack'", "'stonehearth:fill_storage_from_backpack_x'", 1) end },
      { what = 'a changed patrol', why = 'the patrol start: start_thinking is not stonehearth/ai/actions/patrol_action.lua:9-22', path = PATROL, step = 2,
        edit = function(s) return s:gsub('function Patrol:start_thinking%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end } }) do
   world({ edit = { [case.path] = case.edit } })
   line = has('backpack_to_storage: on (')
   expect(line and line:find('stock drop kept for ' .. case.why, 1, true), 'A: ' .. case.what .. ': kept (' .. tostring(line) .. ')')
   expect(keys(steps(case.path)[case.step].args) == '', 'A: ' .. case.what .. ': that start unmarked')
   expect(BTS().idle_runs[W.DCI.run] == true and keys(steps(WORKSHOP)[1].args) == 'stonehearth_expanded_unload=workshop', 'A: ' .. case.what .. ': the others still marked')
end
-- no caller left: not applied, the drop action back to stock
do
   local changed = function(fn) return function(s) return s:gsub('function ' .. fn .. ':start_thinking%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end end
   world({ changed_dci = true, edit = { [ERRAND] = changed('ExecuteRestockErrand'), [WORKSHOP] = changed('WorkAtWorkshop'),
                                        [WORKSHOP_TYPE] = changed('WorkAtWorkshopType'), [PATROL] = changed('Patrol') } })
   expect(has('backpack_to_storage: NOT applied (no caller matched (the restock errand start: start_thinking is not'), 'A: no caller matched: not applied')
   expect(W.DBC.run == stonehearth_expanded_bugfix._combat_keep_backpack_run and W.DBC.stop == nil and W.DBC.args.stonehearth_expanded_unload == nil,
          'A: no caller matched: the drop action as before (combat_keep_backpack\'s wrapper of stock\'s, no stop, no argument)')
end
-- ACE game, the three orders
local ACE_LINE = 'backpack_to_storage_ace: on (ACE\'s restock errand start, ACE\'s workshop start, ACE\'s patrol start, ACE\'s training start, ACE\'s idle drop: the hands and backpack go into storage first, what no storage takes stays in the backpack)'
for _, case in ipairs({ { what = 'ACE game', opts = { ace = true } },
                        { what = 'ACE game (bugfix applied before ACE patched)', opts = { ace = true, monkey_between = true } },
                        { what = 'ACE game (ACE\'s apply first)', opts = { ace = true, ace_first = true } } }) do
   world(case.opts)
   line = has('backpack_to_storage_ace: on (')
   expect(line == ACE_LINE, 'A: ' .. case.what .. ': PATCH 113\'s line (' .. tostring(line) .. ')')
   line = has('backpack_to_storage: on (')
   expect(line and line:find('backpack_to_storage: on (the workshop start (by type)', 1, true) and line:find('are ACE\'s (stonehearth_expanded_ace PATCH 113)', 1, true),
          'A: ' .. case.what .. ': the bugfix\'s line (' .. tostring(line) .. ')')
   expect(has('backpack_to_storage: applied') and has('combat_keep_backpack: applied') and has('idle_drop_grace_ace: applied')
          and has('task_start_backpack_ace: applied'), 'A: ' .. case.what .. ': the other fixes still apply')
   seq = steps(ERRAND)
   expect(debug.getinfo(W.task(ERRAND)._base_action.start, 'S').source:find('stonehearth_ace/', 1, true) ~= nil, 'A: ' .. case.what .. ': the errand is ACE\'s')
   expect(keys(seq[3].args) == 'stonehearth_expanded_unload=errand' and keys(seq[2].args) == STOW_STAY, 'A: ' .. case.what .. ': ACE\'s errand marked')
   expect(keys(steps(WORKSHOP)[1].args) == 'stonehearth_expanded_unload=workshop' and keys(steps(PATROL)[4].args) == 'stonehearth_expanded_unload=patrol'
          and keys(steps(TRAIN)[3].args) == 'stonehearth_expanded_unload=training' and keys(steps(WORKSHOP_TYPE)[1].args) == 'stonehearth_expanded_unload=workshop',
          'A: ' .. case.what .. ': ACE\'s workshop, patrol, training and the stock workshop by type marked')
   expect(BTS().idle_runs[W.DCI.run] == true and BTS().idle_ready == true, 'A: ' .. case.what .. ': ACE\'s idle drop wrapped')
end
world({ ace = true, cfg = { stonehearth_expanded_backpack_to_storage_ace = 0 } })
expect(has('backpack_to_storage_ace: NOT applied (off (mods.stonehearth.stonehearth_expanded_backpack_to_storage_ace = 0; default 1))'), 'A: PATCH 113 off')
expect(keys(steps(ERRAND)[3].args) == '' and keys(steps(TRAIN)[3].args) == '' and not BTS().idle_runs[W.DCI.run] and not BTS().idle_ready,
       'A: PATCH 113 off: ACE\'s callers stay ACE\'s, no errand gate')
expect(has('backpack_to_storage: on (the workshop start (by type): the hands and backpack go into storage first, what no storage takes stays in the backpack; 4 are ACE\'s (stonehearth_expanded_ace PATCH 113)'),
       'A: PATCH 113 off: the bugfix\'s line names ACE\'s four')
world({ ace = true, cfg = { backpack_to_storage = false } })
expect(has('backpack_to_storage_ace: NOT applied (off (it follows mods.stonehearth_expanded_bugfix.backpack_to_storage, which is off))'), 'A: ACE game, bugfix switch off: PATCH 113 off')
expect(keys(steps(ERRAND)[3].args) == '' and keys(steps(TRAIN)[3].args) == '' and not BTS().idle_runs[W.DCI.run], 'A: ACE game, bugfix switch off: nothing marked')
world({ ace = true, edit = { ['stonehearth_ace/ai/actions/execute_restock_errand_action.lua'] = function(s) return s:gsub('function ExecuteRestockErrand:start_thinking%(ai, entity, args%)\n', '%0   local _ = nil\n', 1) end } })
line = has('backpack_to_storage_ace: on (')
expect(line and line:find('ACE\'s drop kept for ACE\'s restock errand start: start_thinking is not stonehearth_ace/ai/actions/execute_restock_errand_action.lua:47-77', 1, true),
       'A: ACE\'s errand changed: kept (' .. tostring(line) .. ')')
expect(keys(steps(ERRAND)[3].args) == '', 'A: ACE\'s errand changed: unmarked')

-- B ------------------------------------------------------------------------------------------------------------------
-- the idle drop: the carried item and the backpack each to the nearest storage that takes it, in walking order
world()
local near, far, rock = storage(P3(10, 0, 0)), storage(P3(20, 0, 0)), storage(P3(5, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } }, { filter = STONE, storages = { rock } } })
local held, w1, s1 = item('wood'), item('wood'), item('stone')
local c = citizen(P3(0, 0, 0), held, { w1, s1 })
local r = engine_run(W.DCI, {}, c)
expect(r == 'done', 'B: idle: done (' .. tostring(r) .. ')')
expect(W.drop_args and W.drop_args.stonehearth_expanded_unload == 'idle', 'B: idle: the drop call marked idle')
expect(near.sc.items[held:get_id()] and near.sc.items[w1:get_id()] and rock.sc.items[s1:get_id()], 'B: idle: each item in the nearest storage that takes it')
expect(c.carrying == nil and c.bp.n == 0 and held.loc == nil and w1.loc == nil and s1.loc == nil, 'B: idle: nothing in the hands, the backpack or on the ground')
expect(names(W.executed) == BREATHS .. ' > goto_entity > drop_carrying_in_storage > goto_entity > pickup_item_type_from_backpack > drop_carrying_in_storage > goto_entity > pickup_item_type_from_backpack > drop_carrying_in_storage',
       'B: idle: grace, the carried item, then the nearest next storage, no stock run (' .. names(W.executed) .. ')')
expect(near.sc.reserved == 0 and rock.sc.reserved == 0 and far.sc.reserved == 0, 'B: idle: every lease released')
expect(#W.intervals == 1 and intervals_dead(), 'B: idle: one watchdog, ended')
local ok, got = counts({ unloaded = 3, unloads = 1, idle = 1, walk = 15 }); expect(ok, 'B: idle: counted (' .. got .. ')')
expect(has('backpack_to_storage: items put into storage instead of on the ground: 3 (0 by the unload action; 1 unloads: 1 idle, 0 restock errand, 0 workshop, 0 patrol, 0 training, 0 task start with a full backpack; 0 tasks planned again; walk 5.0 blocks per item; the next storage 0 times)'),
       'B: idle: the minute line')
expect(BTS().left[c:get_id()] == nil and idle_think(c) == 0, 'B: idle: an empty backpack: nothing left, no idle offer')
-- reservations: a storage with room for one more takes one, the next goes to the next nearest
world()
near, far = storage(P3(10, 0, 0), { capacity = 3, filled = 2 }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
engine_run(W.DCI, {}, c)
expect(near.sc.items[held:get_id()] and far.sc.items[w1:get_id()], 'B: room for one: the second item to the next nearest storage')
expect(near.sc.reserved == 0 and far.sc.reserved == 0, 'B: room for one: leases released')
-- reservations fill the three nearest: the item goes to the next storage with room (only those count as candidates)
world()
do
   local taken = {}
   for i = 1, 3 do
      taken[i] = storage(P3(4 + i, 0, 0), { capacity = 1 })
      assert(taken[i].sc:reserve_space(nil, 'another hauler', 1))
   end
   far = storage(P3(30, 0, 0))
   town('player_1', { { filter = WOOD, storages = { taken[1], taken[2], taken[3], far } } })
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 })
   engine_run(W.DCI, {}, c)
   expect(far.sc.items[w1:get_id()], 'B: reserved full: the next storage with room')
end
-- kept: in the backpack (the hands emptied into it), nothing on the ground, counted by reason
for _, case in ipairs({
      { what = 'storages full', town = function() town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0), { capacity = 2, filled = 2 }) } } }) end, why = 'storages_full' },
      { what = 'no storage takes it', town = function() town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } }) end, why = 'no_storage' },
      { what = 'unreachable', town = function() town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0), { unreachable = true }) } } }) end, why = 'unreachable' },
      { what = 'another town\'s item', town = function() town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } }) end, why = 'other_owner', player = 'player_2' },
      { what = 'a lent worker\'s home-town item', town = function() town('player_2', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } }) end, why = 'other_owner', o = { work_player = 'player_2' } },
      { what = 'not restockable (no_restock)', town = function() town('player_1', { { filter = ANY, storages = { storage(P3(10, 0, 0)) } } }) end, why = 'not_restockable', material = 'no_restock' },
      { what = 'no town', town = function() end, why = 'no_storage' } }) do
   world()
   case.town()
   held, w1 = item(case.material or 'wood', { player = case.player }), item(case.material or 'wood', { player = case.player })
   c = citizen(P3(0, 0, 0), held, { w1 }, case.o)
   r = engine_run(W.DCI, {}, c)
   expect(r == 'done' and c.carrying == nil and in_bp(c, held, w1), 'B: ' .. case.what .. ': the hands into the backpack, both kept there (' .. tostring(held.loc) .. ', ' .. tostring(w1.loc) .. ')')
   expect(names(W.executed) == BREATHS, 'B: ' .. case.what .. ': no stock run, no walk (' .. names(W.executed) .. ')')
   expect(held:get_player_id() == (case.player or 'player_1'), 'B: ' .. case.what .. ': the owner unchanged')
   ok, got = counts({ unloads = 1, idle = 1, kept = 2, [case.why] = 2 }); expect(ok, 'B: ' .. case.what .. ': counted as ' .. case.why .. ' (' .. got .. ')')
   expect(BTS().left[c:get_id()] ~= nil, 'B: ' .. case.what .. ': remembered as leftovers')
end
do   -- an NPC: the stock drop
   world()
   town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 }, { npc = true })
   r = engine_run(W.DCI, {}, c)
   expect(r == 'done' and w1.loc == P3(0, 0, -1) and c.bp.n == 0, 'B: an NPC: on the ground as stock (' .. tostring(w1.loc) .. ')')
   expect(names(W.executed) == BREATHS .. ' > drop_carrying_now > wander_within_leash > pickup_item_type_from_backpack > drop_carrying_now > run_putdown_effect',
          'B: an NPC: the stock run (' .. names(W.executed) .. ')')
   ok, got = counts({ npc = 1 }); expect(ok, 'B: an NPC: counted (' .. got .. ')')
end
do   -- a lent worker: its work town's item goes into that town's storage, its home town's stays in the backpack
   world()
   local theirs = storage(P3(10, 0, 0))
   town('player_2', { { filter = WOOD, storages = { theirs } } })
   local mine, lent = item('wood'), item('wood', { player = 'player_2' })
   c = citizen(P3(0, 0, 0), nil, { mine, lent }, { work_player = 'player_2' })
   engine_run(W.DCI, {}, c)
   expect(theirs.sc.items[lent:get_id()] and in_bp(c, mine), 'B: a lent worker: the work town\'s item stored, the home town\'s kept in the backpack')
end
-- leftovers: the idle drop does not offer itself again for them, until a new item or RETRY
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
expect(idle_think(c) == 1, 'B: leftovers: an untried backpack: the idle drop offers itself')
engine_run(W.DCI, {}, c)
expect(idle_think(c) == 0, 'B: leftovers: only leftovers: no idle offer')
c.carrying = item('stone')
expect(idle_think(c) == 1, 'B: leftovers: something in the hands: the idle drop offers itself')
c.carrying = nil
local w2 = item('wood'); c.bp:add_item(w2)
expect(idle_think(c) == 1, 'B: leftovers: a new item: the idle drop offers itself')
c.bp:remove_item(w2:get_id())
expect(idle_think(c) == 0, 'B: leftovers: back to the leftovers: no offer')
W.now = W.now + 4 * HOUR + 1
expect(idle_think(c) == 1, 'B: leftovers: after RETRY: the idle drop offers itself again')
-- leftovers kept for want of room (storages full / out of reach / full on arrival): tried again after RETRY_ROOM
for _, case in ipairs({ { what = 'storages full', o = { capacity = 1, filled = 1 } }, { what = 'unreachable', o = { unreachable = true } },
                        { what = 'full on arrival', o = { full_on_arrival = true } } }) do
   world()
   near = storage(P3(10, 0, 0), case.o)
   town('player_1', { { filter = WOOD, storages = { near } } })
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 })
   engine_run(W.DCI, {}, c)
   expect(in_bp(c, w1) and idle_think(c) == 0, 'B: leftovers, ' .. case.what .. ': kept, no idle offer')
   W.now = W.now + HOUR + 1
   expect(idle_think(c) == 1, 'B: leftovers, ' .. case.what .. ': after RETRY_ROOM the idle drop offers itself again')
   near.sc.n, near.sc.full_now, near.sc.full_on_arrival, near.unreachable = 0, nil, nil, nil
   engine_run(W.DCI, {}, c)
   expect(near.sc.items[w1:get_id()] and c.bp.n == 0, 'B: leftovers, ' .. case.what .. ': stored once there is room')
end
-- ... but leftovers no storage takes wait for RETRY
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
engine_run(W.DCI, {}, c)
W.now = W.now + HOUR + 1
expect(idle_think(c) == 0, 'B: leftovers no storage takes: not tried again after RETRY_ROOM')
-- a fight: the backpack stays packed, the hands go into it, nothing walks to storage
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
local foe = W.entity('foe', P3(3, 0, 3))
c = citizen(P3(0, 0, 0), held, { w1 }, { target = foe })
engine_run(W.DBC, { stonehearth_expanded_unload = 'idle' }, c)
expect(in_bp(c, held, w1) and c.carrying == nil and near.sc.n == 0, 'B: a fight: the backpack stays packed, the hands into it, nothing into storage (' .. tostring(held.loc) .. ')')
ok, got = counts({ unloads = 1, idle = 1, kept = 2, fighting = 2 }); expect(ok, 'B: a fight: counted (' .. got .. ')')
expect(BTS().left[c:get_id()] == nil, 'B: a fight: not remembered as leftovers (the next unload plans them)')
-- a carried item no storage or backpack takes: forced on the ground (stock's drop), the backpack still goes into storage
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
local pet = item('wood', { creature = true })
w1, w2 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), pet, { w1, w2 })
engine_run(W.DCI, {}, c)
expect(pet.loc == P3(0, 0, -1) and near.sc.items[w1:get_id()] and near.sc.items[w2:get_id()], 'B: a carried creature: on the ground where stock drops it, the backpack into storage (' .. tostring(pet.loc) .. ')')
ok, got = counts({ unloaded = 2, unloads = 1, idle = 1, walk = 10, kept = 1, no_storage = 1, forced = 1, forced_item = 1 }); expect(ok, 'B: a carried creature: counted (' .. got .. ')')
-- full on arrival: the next storage that takes it
world()
near, far = storage(P3(10, 0, 0), { full_on_arrival = true }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
engine_run(W.DCI, {}, c)
expect(far.sc.items[held:get_id()] and far.sc.items[w1:get_id()] and near.sc.n == 0, 'B: full on arrival: the next storage')
expect(near.sc.reserved == 0 and far.sc.reserved == 0, 'B: full on arrival: leases released')
ok, got = counts({ unloaded = 2, unloads = 1, idle = 1, walk = 20, full_at_drop = 2, next_storage = 2 }); expect(ok, 'B: full on arrival, the next storage: counted (' .. got .. ')')
-- full on arrival, no other storage: back into the backpack, nothing on the ground
world()
near = storage(P3(10, 0, 0), { full_on_arrival = true })
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
engine_run(W.DCI, {}, c)
expect(in_bp(c, held, w1) and c.carrying == nil and near.sc.n == 0 and near.sc.reserved == 0, 'B: all full on arrival: both back in the backpack, leases released')
ok, got = counts({ unloads = 1, idle = 1, full_at_drop = 2, kept = 2 }); expect(ok, 'B: all full on arrival: counted (' .. got .. ')')
-- no path: the watchdog gives up after PATH_LIMIT without a move, skips that storage for FORGET
world()
near, far = storage(P3(10, 0, 0), { stall = true }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
r = engine_run(W.DCI, {}, c)
expect(r == 'aborted' and tostring(W.aborted):find('made no progress', 1, true), 'B: no path: aborted by the watchdog (' .. tostring(W.aborted) .. ')')
expect((W.blocked_from and W.now - W.blocked_from) == HOUR, 'B: no path: given up after PATH_LIMIT (' .. ((W.blocked_from and W.now - W.blocked_from) or -1) .. ' s)')
expect(near.sc.reserved == 0 and intervals_dead(), 'B: no path: lease released, watchdog ended')
expect(c.carrying == nil and in_bp(c, w1) and W.walk_carrying == nil, 'B: no path: the item still in the backpack (path first: never taken out)')
ok, got = counts({ unloads = 1, idle = 1, no_path = 1, probes = 1 }); expect(ok, 'B: no path: counted (' .. got .. ')')
line = has('backpack_to_storage: probe 1 of 8 (no_path): ')
expect(line and line:find(', its walk step, 3600 s of pathfinder time, ', 1, true) and line:find('; connected: true, strictly connected: true; A* searches of this citizen to it: 0 of 0', 1, true),
       'B: no path: the probe line (' .. tostring(line) .. ')')
r = engine_run(W.DCI, {}, c)
expect(r == 'done' and far.sc.items[w1:get_id()] and near.sc.n == 0, 'B: no path: the next unload skips that storage (' .. tostring(r) .. ')')
W.now = W.now + 2 * HOUR + 1
w2 = item('wood'); c.bp:add_item(w2); near.sc.stall = false; c.loc = P3(0, 0, 0)
engine_run(W.DCI, {}, c)
expect(near.sc.items[w2:get_id()], 'B: no path: the storage is tried again after FORGET')
-- stuck after moving: given up after STILL_LIMIT without a move
world()
near, far = storage(P3(10, 0, 0), { stuck = true }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
r = engine_run(W.DCI, {}, c)
expect(r == 'aborted' and (W.blocked_from and W.now - W.blocked_from) == 30 * MIN, 'B: stuck: given up after STILL_LIMIT (' .. ((W.blocked_from and W.now - W.blocked_from) or -1) .. ' s)')
ok, got = counts({ unloads = 1, idle = 1, gave_up = 1, walks = 1 }); expect(ok, 'B: stuck: counted (' .. got .. ')')
r = engine_run(W.DCI, {}, c)
expect(far.sc.items[w1:get_id()], 'B: stuck: the next unload skips that storage')
-- trips cut short (an abort inside the trip: the drop action's stop): CUTS of them within FORGET skip the storage
world()
near, far = storage(P3(10, 0, 0), { cut = true }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
r = engine_run(W.DCI, {}, c)
expect(r == 'aborted' and near.sc.reserved == 0 and intervals_dead(), 'B: cut short: aborted, lease released, watchdog ended')
c.loc = P3(0, 0, 0)
engine_run(W.DCI, {}, c)
expect(W.trips == 1 and near.sc.n == 0, 'B: cut short once: the storage tried again')
c.loc = P3(0, 0, 0)
r = engine_run(W.DCI, {}, c)
expect(r == 'done' and far.sc.items[w1:get_id()], 'B: cut short twice: the storage skipped')
ok, got = counts({ unloads = 3, idle = 3, cut = 2, unloaded = 1, walk = 20 }); expect(ok, 'B: cut short: counted (' .. got .. ')')
-- stopped on the way (a preemption: eating, a task) is not held against the storage; stopped before a step is
world()
near, far = storage(P3(10, 0, 0), { preempt = true }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
for _ = 1, 3 do
   c.loc = P3(0, 0, 0)
   r = engine_run(W.DCI, {}, c)
end
expect(r == 'aborted' and W.trips == 1 and near.sc.reserved == 0 and intervals_dead(), 'B: preempted on the way, three times: the storage still tried (' .. tostring(W.trips) .. ')')
ok, got = counts({ unloads = 3, idle = 3, interrupted = 3 }); expect(ok, 'B: preempted on the way: counted as interrupted, not cut (' .. got .. ')')
near.sc.preempt = false
c.loc = P3(0, 0, 0)
engine_run(W.DCI, {}, c)
expect(near.sc.items[w1:get_id()], 'B: preempted on the way: stored there later')
-- pathfinder time (the 2026-12-03 4x run: 762 no path, 0 stored): the limits are game time / game speed. At 4x a path
-- found after 3 game hours (45 minutes of pathfinder time) is waited for; one never found is given up after 4 game
-- hours; the first give-up is logged with its step and storage
world()
stonehearth.game_speed = { get_game_speed = function() return 4 end }
near, far = storage(P3(10, 0, 0), { slow = 3 * HOUR }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
r = engine_run(W.DCI, {}, c)
expect(r == 'done' and near.sc.items[w1:get_id()], 'B: 4x: a path found after 3 game hours is waited for (' .. tostring(r) .. ', ' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloads = 1, idle = 1, unloaded = 1, walk = 10, walks = 1 }); expect(ok, 'B: 4x: a slow path: counted, one walk started (' .. got .. ')')
expect(not has('first trip given up'), 'B: 4x: a slow path: nothing given up, nothing logged')
near.sc.slow, near.sc.stall = nil, true
w2 = item('wood'); c.bp:add_item(w2); c.loc = P3(0, 0, 0)
r = engine_run(W.DCI, {}, c)
expect(r == 'aborted' and (W.blocked_from and W.now - W.blocked_from) == 4 * HOUR,
       'B: 4x: no path: given up after 4 game hours (' .. ((W.blocked_from and W.now - W.blocked_from) or -1) .. ' s)')
line = has('backpack_to_storage: first trip given up (no_path): ')
expect(line and line:find(' in its walk step; waited 3600 s of pathfinder time (game time / speed 4; the limit 3600 s)', 1, true)
       and line:find('connected now: true, full: false; carrying the item: false', 1, true), 'B: 4x: the first no-path give-up logged with its step (' .. tostring(line) .. ')')
-- the skip is pathfinder time too: still skipped after 2 game hours at 4x, tried again after 8
W.now = W.now + 2 * HOUR + 1
near.sc.stall = false; c.loc = P3(0, 0, 0)
engine_run(W.DCI, {}, c)
expect(far.sc.items[w2:get_id()] and near.sc.n == 1, 'B: 4x: 2 game hours after the give-up the storage is still skipped')
W.now = W.now + 6 * HOUR
w3 = item('wood'); c.bp:add_item(w3); c.loc = P3(0, 0, 0)
engine_run(W.DCI, {}, c)
expect(near.sc.items[w3:get_id()], 'B: 4x: tried again 8 game hours after the give-up')
stonehearth.game_speed = nil
-- stopped before the first step (the path still searched; an idle citizen is preempted by any task): counted, the item
-- still in the backpack (path first), not held against the storage (the 12-03 run: summed-up waits made "no path" out of
-- preemptions, and their skips "none reachable" leftovers)
world()
near, far = storage(P3(10, 0, 0), { wait_stop = 25 * MIN }), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
for _ = 1, 5 do
   c.loc = P3(0, 0, 0)
   r = engine_run(W.DCI, {}, c)
end
expect(r == 'aborted' and W.trips == 1 and near.sc.reserved == 0 and intervals_dead(), 'B: stopped while the path is searched, five times: the storage still tried (' .. tostring(W.trips) .. ')')
expect(c.carrying == nil and in_bp(c, w1) and W.walk_carrying == nil, 'B: stopped while the path is searched: the item still in the backpack, the walk with empty hands')
ok, got = counts({ unloads = 5, idle = 5, path_stops = 5 }); expect(ok, 'B: stopped while the path is searched: counted, not a cut, no "no path" (' .. got .. ')')
expect(not has('first trip given up'), 'B: stopped while the path is searched: nothing given up')
near.sc.wait_stop = nil
c.loc = P3(0, 0, 0)
r = engine_run(W.DCI, {}, c)
expect(r == 'done' and near.sc.items[w1:get_id()], 'B: after 125 minutes of stops the storage is still used (' .. tostring(r) .. ')')
-- the citizen killed mid-unload: the watchdog frees the leases before anything else
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1, w2 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), nil, { w1, w2 })
W.kill_on_drop = function()
   c.valid = false
   intervals_run()
   W.killed_reserved = near.sc.reserved
   error(ABORT, 0)                                        -- (the AI is destroyed)
end
engine_run(W.DCI, {}, c)
W.kill_on_drop = nil
expect(W.killed_reserved == 0 and intervals_dead(), 'B: killed: leases freed by the watchdog (' .. tostring(W.killed_reserved) .. ')')
-- a plan that fails half way: its leases freed, everything kept (the hands into the backpack), one log line
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = function(e) if e.material == 'bad' then error('filter failed') end return true end, storages = { near } } })
held, w1, w2 = item('wood'), item('wood'), item('bad')
c = citizen(P3(0, 0, 0), held, { w1, w2 })
engine_run(W.DCI, {}, c)
expect(near.sc.reserved == 0 and near.sc.n == 0 and in_bp(c, held, w1, w2) and c.carrying == nil, 'B: a failing plan: leases freed, everything kept in the backpack')
expect(has('backpack_to_storage: an unload plan failed; the backpack was kept, the hands emptied into it ('), 'B: a failing plan: logged')
ok, got = counts({ failed = 1 }); expect(ok, 'B: a failing plan: counted (' .. got .. ')')
-- the full-backpack rule: a backpack the unload leaves full puts down as few as frees one place, what no storage takes first
world()
near = storage(P3(10, 0, 0), { capacity = 1, filled = 1 })
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood')
local i1, i2 = item('iron'), item('iron')
c = citizen(P3(0, 0, 0), nil, { w1, i1, i2 }, { capacity = 3 })
engine_run(W.DCI, {}, c)
expect(i1.loc == P3(0, 0, -1) and in_bp(c, w1, i2) and c.bp.n == 2, 'B: full backpack: one item no storage takes put down where stock drops it (' .. tostring(i1.loc) .. ', ' .. tostring(w1.loc) .. ')')
ok, got = counts({ unloads = 1, idle = 1, kept = 3, storages_full = 1, no_storage = 2, forced = 1, forced_full = 1 }); expect(ok, 'B: full backpack: counted (' .. got .. ')')
expect(idle_think(c) == 0, 'B: full backpack: the rest are leftovers')
world()
near = storage(P3(10, 0, 0), { capacity = 1, filled = 1 })
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood'); i1 = item('iron')
c = citizen(P3(0, 0, 0), nil, { w1, i1 }, { capacity = 2, target = W.entity('foe', P3(3, 0, 3)) })
engine_run(W.DBC, { stonehearth_expanded_unload = 'idle' }, c)
expect(in_bp(c, w1, i1), 'B: full backpack in a fight: nothing put down')
-- the errand gate: no errand while the hands, untried items or a full backpack wait for the idle unload
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = STONE, storages = { near } } })
c = citizen(P3(0, 0, 0), item('wood'), {})
local outs, asked, progress = errand_think(c)
expect(outs == 0 and asked == 0 and progress == 'waiting: the hands into storage first (backpack_to_storage)', 'B: errand gate: the hands (' .. tostring(progress) .. ')')
c = citizen(P3(0, 0, 0), nil, { item('wood') })
outs, asked, progress = errand_think(c)
expect(outs == 0 and asked == 0 and progress == 'waiting: the backpack into storage first (backpack_to_storage)', 'B: errand gate: an untried backpack (' .. tostring(progress) .. ')')
engine_run(W.DCI, {}, c)
outs, asked, progress = errand_think(c)
expect(asked == 1 and progress == 'waiting for an errand', 'B: errand gate: leftovers: the errand is considered (' .. tostring(progress) .. ')')
W.now = W.now + 4 * HOUR + 1
outs, asked = errand_think(c)
expect(asked == 0, 'B: errand gate: stale leftovers: waits for the idle unload')
c = citizen(P3(0, 0, 0), nil, { item('wood'), item('wood') }, { capacity = 2 })
BTS().left[c:get_id()] = { ids = {}, till = W.now + HOUR }
for id in pairs(c.bp.items) do BTS().left[c:get_id()].ids[id] = true end
outs, asked, progress = errand_think(c)
expect(asked == 0 and progress == 'waiting: a full backpack into storage first (backpack_to_storage)', 'B: errand gate: a full backpack (' .. tostring(progress) .. ')')
c = citizen(P3(0, 0, 0), item('wood'), {}, { npc = true })
outs, asked = errand_think(c)
expect(asked == 1, 'B: errand gate: an NPC is not held')
ok, got = counts({ unloads = 1, idle = 1, kept = 1, no_storage = 1, waits = 4 }); expect(ok, 'B: errand gate: counted (' .. got .. ')')
world({ changed_dci = true })
town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
outs, asked = errand_think(citizen(P3(0, 0, 0), item('wood'), {}))
expect(asked == 1, 'B: errand gate: no idle unload (a changed idle run): no gate')
-- the gate waits at most GATE for the hands or untried items (a busy worker; the errand's step 3 unloads then); a full
-- backpack, or hands that would fill it, wait on
for _, case in ipairs({ { what = 'the hands', held = true, items = 0 }, { what = 'an untried backpack', items = 1 },
                        { what = 'a full backpack', items = 2, hard = 'a full backpack' },
                        { what = 'hands that would fill the backpack', held = true, items = 1, hard = 'the hands and a backpack they would fill' } }) do
   world()
   town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
   local list = {}
   for k = 1, case.items do list[k] = item('wood') end
   c = citizen(P3(0, 0, 0), case.held and item('wood') or nil, list, { capacity = 2 })
   outs, asked, progress = errand_think(c)
   expect(asked == 0, 'B: errand gate, ' .. case.what .. ': waits (' .. tostring(progress) .. ')')
   W.now = W.now + 29 * MIN
   outs, asked = errand_think(c)
   expect(asked == 0, 'B: errand gate, ' .. case.what .. ': still waits before GATE')
   W.now = W.now + MIN
   outs, asked, progress = errand_think(c)
   if case.hard then
      expect(asked == 0 and progress == 'waiting: ' .. case.hard .. ' into storage first (backpack_to_storage)', 'B: errand gate, ' .. case.what .. ': waits on after GATE (' .. tostring(progress) .. ')')
   else
      expect(asked == 1, 'B: errand gate, ' .. case.what .. ': let through after GATE (' .. tostring(progress) .. ')')
      ok, got = counts({ waits = 2, gate_opened = 1 }); expect(ok, 'B: errand gate, ' .. case.what .. ': counted (' .. got .. ')')
   end
end
-- an unload ends the wait: new untried items later wait GATE afresh
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') })
errand_think(c)
W.now = W.now + 10 * MIN
engine_run(W.DCI, {}, c)
W.now = W.now + 15 * MIN
c.bp:add_item(item('wood'))
outs, asked = errand_think(c)
W.now = W.now + 10 * MIN
outs, asked = errand_think(c)
expect(asked == 0, 'B: errand gate: the wait starts again after an unload')
-- a failing plan counts as tried: the gate lets the errand through, the idle drop waits for new items
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = function(e) if e.material == 'bad' then error('filter failed') end return true end, storages = { near } } })
w1, w2 = item('wood'), item('bad')
c = citizen(P3(0, 0, 0), nil, { w1, w2 })
engine_run(W.DCI, {}, c)
outs, asked = errand_think(c)
expect(asked == 1 and idle_think(c) == 0, 'B: a failing plan: tried (the errand considered, no idle offer)')
-- ... and a full backpack still frees one place
world()
town('player_1', { { filter = function(e) if e.material == 'bad' then error('filter failed') end return true end, storages = { storage(P3(10, 0, 0)) } } })
w1, w2 = item('wood'), item('bad')
c = citizen(P3(0, 0, 0), nil, { w1, w2 }, { capacity = 2 })
engine_run(W.DCI, {}, c)
expect(c.bp.n == 1 and (w1.loc ~= nil or w2.loc ~= nil), 'B: a failing plan, full backpack: one item put down (' .. c.bp.n .. ')')
outs, asked = errand_think(c)
expect(asked == 1, 'B: a failing plan, full backpack: then the errand is considered')
-- the errand's step 2 (task_start_backpack's mark: into the backpack) and step 3 (backpack_to_storage_errand_stay, on by
-- default; issue #16: no walk, the errand goes on, the items stay for the unload action at idle)
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
local th
r, th = run_errand(c)
expect(th.carrying == nil and th.stored == 1 and th.outs == 1, 'B: errand: step 2 thinks the item into the backpack')
expect(th.after_drop_step == nil, 'B: errand: step 2 put it into the backpack')
expect(W.drop_args and W.drop_args.stonehearth_expanded_unload == 'errand', 'B: errand: step 3 marked errand')
expect(r == 'done' and #W.give_ups == 0 and W.trips == 0 and W.aborted == nil, 'B: errand: goes on, no walk (' .. tostring(W.aborted) .. ')')
expect(in_bp(c, held, w1) and not near.sc.items[held:get_id()] and not near.sc.items[w1:get_id()], 'B: errand: both stay in the backpack')
expect(names(W.executed):find('goto_entity', 1, true) == nil, 'B: errand: nothing executed walks (' .. names(W.executed) .. ')')
expect(near.sc.reserved == 0, 'B: errand: no storage space held')
ok, got = counts({ unloads = 1, errand = 1, errand_stay = 1 }); expect(ok, 'B: errand: counted (' .. got .. ')')
expect(tcounts({ stowed = 1 }), 'B: errand: step 2 counted by task_start_backpack')
expect(not BTS().settled(c, true), 'B: errand: the items stay untried')
local _, _, tout = top_think(c)
expect(tout.v ~= nil and tout.v.storage == near, 'B: errand: the unload action plans them at idle')
r = top_run(c, top_think(c))
expect(r == 'done' and (near.sc.items[held:get_id()] ~= nil or near.sc.items[w1:get_id()] ~= nil), 'B: errand: the unload action stores one (' .. tostring(r) .. ')')
-- the switch off: the walk at the errand start as before (into storage, the errand given back and planned again)
world({ cfg = { backpack_to_storage_errand_stay = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
r = run_errand(c)
expect(near.sc.items[held:get_id()] and near.sc.items[w1:get_id()] and held.loc == nil, 'B: errand, switch off: both into storage')
expect(r == 'aborted' and tostring(W.aborted):find('the errand plans again', 1, true) and W.give_ups[1] == 7, 'B: errand, switch off: aborted and given back (give_up_on_errand) (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloaded = 2, unloads = 1, errand = 1, replans = 1, walk = 10 }); expect(ok, 'B: errand, switch off: counted (' .. got .. ')')
-- an errand with leftovers only: step 3 goes on at once
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
engine_run(W.DCI, {}, c)
r = run_errand(c)
expect(r == 'done' and #W.give_ups == 0 and W.trips == 0 and in_bp(c, w1), 'B: errand with leftovers: goes on, nothing walked, the item stays (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloads = 1, idle = 1, kept = 1, no_storage = 1 }); expect(ok, 'B: errand with leftovers: not planned again (' .. got .. ')')
-- the workshop start (backpack_to_storage_workshop_stay, on by default; the errand + patrol stay launch: its walk hung
-- the same way): no walk, the craft goes on, the item for the unload action
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
r = engine_run(W.DBC, { stonehearth_expanded_unload = 'workshop' }, c)
expect(r == 'done' and W.aborted == nil and W.trips == 0 and in_bp(c, held, w1) and near.sc.n == 0 and near.sc.reserved == 0,
       'B: workshop: goes on, no walk, the hands into the backpack (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloads = 1, workshop = 1, workshop_stay = 1 }); expect(ok, 'B: workshop: counted (' .. got .. ')')
expect(not BTS().settled(c, true), 'B: workshop: the items stay untried')
-- the switch off: into storage, then the craft plans again
world({ cfg = { backpack_to_storage_workshop_stay = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
r = engine_run(W.DBC, { stonehearth_expanded_unload = 'workshop' }, c)
expect(r == 'aborted' and near.sc.items[w1:get_id()] and tostring(W.aborted):find('the workshop plans again', 1, true), 'B: workshop, switch off: into storage, plans again (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloaded = 1, unloads = 1, workshop = 1, replans = 1, walk = 10 }); expect(ok, 'B: workshop, switch off: counted (' .. got .. ')')
-- the patrol start (backpack_to_storage_patrol_stay, on by default; the errand-stay launch: its walk hung the same way):
-- no walk, the hands into the backpack, the patrol goes on; the items for the unload action
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
r = engine_run(W.DBC, { stonehearth_expanded_unload = 'patrol' }, c)
expect(r == 'done' and W.aborted == nil and W.trips == 0, 'B: patrol: goes on, no walk (' .. tostring(W.aborted) .. ')')
expect(in_bp(c, held, w1) and near.sc.n == 0 and near.sc.reserved == 0, 'B: patrol: the hands into the backpack, nothing stored, no space held')
ok, got = counts({ unloads = 1, patrol = 1, patrol_stay = 1 }); expect(ok, 'B: patrol: counted (' .. got .. ')')
expect(not BTS().settled(c, true), 'B: patrol: the items stay untried')
local _, _, pout = top_think(c)
expect(pout.v ~= nil and pout.v.storage == near, 'B: patrol: the unload action plans them at idle')
-- a full backpack and the hands: over its capacity by one (as the idle drop), nothing on the ground
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
local fill = {}
for i = 1, 6 do fill[i] = item('wood') end
c = citizen(P3(0, 0, 0), held, fill)
local full_before = c.bp:is_full()
r = engine_run(W.DBC, { stonehearth_expanded_unload = 'patrol' }, c)
expect(full_before and r == 'done' and W.trips == 0 and in_bp(c, held) and c.carrying == nil and held.loc == nil, 'B: patrol, full backpack: the hands go in, no walk (' .. tostring(full_before) .. ', ' .. tostring(held.loc) .. ')')
-- the switch off: the walk at the patrol start as before (into storage, the patrol planned again)
world({ cfg = { backpack_to_storage_patrol_stay = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
r = engine_run(W.DBC, { stonehearth_expanded_unload = 'patrol' }, c)
expect(r == 'aborted' and near.sc.items[w1:get_id()] and tostring(W.aborted):find('the patrol plans again', 1, true), 'B: patrol, switch off: into storage, plans again (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloaded = 1, unloads = 1, patrol = 1, replans = 1, walk = 10 }); expect(ok, 'B: patrol, switch off: counted (' .. got .. ')')
-- another caller (no mark): stock, counted
world()
town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 })
engine_run(W.DBC, {}, c)
expect(held.loc ~= nil and w1.loc ~= nil, 'B: another caller: on the ground as stock')
ok, got = counts({ stock_site = 2 }); expect(ok, 'B: another caller: counted (' .. got .. ')')
-- nothing carried: nothing counted
world()
c = citizen(P3(0, 0, 0), nil, {})
r = engine_run(W.DCI, {}, c)
ok, got = counts({}); expect(r == 'done' and ok, 'B: empty: nothing counted (' .. got .. ')')
-- switch off: stock
world({ cfg = { backpack_to_storage = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
engine_run(W.DCI, {}, c)
expect(w1.loc == P3(0, 0, -1) and near.sc.n == 0, 'B: switch off: on the ground as stock')

-- D ------------------------------------------------------------------------------------------------------------------
local STOW, STAY = { stonehearth_expanded_stow = true }, { stonehearth_expanded_stow = true, stonehearth_expanded_stay = true }
local function full_citizen(held, o)   -- a backpack full of what no storage takes (iron)
   o = o or {}
   return citizen(P3(0, 0, 0), held, { item('iron'), item('iron'), o.over and item('iron') or nil }, { capacity = 2 })
end
-- a task start that can wait, the full backpack's stay off (backpack_to_storage_room_stay = false): into storage
-- first, the task plans again
world({ cfg = { backpack_to_storage_room_stay = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held)
r, th = task_start(c, STOW)
expect(th.carrying == nil and th.stored == 0 and th.outs == 1, 'D: full backpack: thinks the hands empty, nothing into the think-time backpack')
expect(r == 'aborted' and near.sc.items[held:get_id()] and c.bp.n == 2 and tostring(W.aborted):find('the task plans again from here', 1, true), 'D: full backpack: into storage, the task plans again (' .. tostring(W.aborted) .. ')')
expect(near.sc.reserved == 0 and intervals_dead(), 'D: full backpack: lease released, watchdog ended')
expect(tcounts({ to_storage = 1 }), 'D: full backpack: counted by task_start_backpack')
ok, got = counts({ unloaded = 1, unloads = 1, room = 1, walk = 10 }); expect(ok, 'D: full backpack: counted by backpack_to_storage (' .. got .. ')')
expect(has('task_start_backpack: a carried item put into the backpack at a task start: 0 (0 of them over its capacity by one); taken into storage first (backpack full): 1; forced on the ground: 0'),
       'D: the minute line')
-- the default (backpack_to_storage_room_stay on): no walk at a task start that can wait either; over its capacity by
-- one, the task goes on, the unload action empties the backpack at idle
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held)
r = task_start(c, STOW)
expect(r == 'done' and in_bp(c, held) and c.bp.n == 3 and W.trips == 0 and #W.executed == 0 and near.sc.reserved == 0,
       'D: full backpack, stay: over its capacity, no walk, the task goes on (' .. tostring(W.aborted) .. ')')
expect(tcounts({ over = 1 }), 'D: full backpack, stay: counted by task_start_backpack')
ok, got = counts({ room_stay = 1 }); expect(ok, 'D: full backpack, stay: counted by backpack_to_storage (' .. got .. ')')
expect(has('task starts with a full backpack that put the carried item into it over its capacity by one instead of walking it to storage: 1'),
       'D: full backpack, stay: the minute line')
-- already over its capacity, the default (backpack_to_storage_room_over_stay on): no walk either (issue 16 reopened);
-- no room over the capacity, so the carried item goes on the ground where stock drops it
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held, { over = true })
r = task_start(c, STOW)
-- (the only action: the stock drop's own put-down effect; no goto_entity)
expect(r == 'done' and held.loc == P3(0, 0, -1) and c.bp.n == 3 and W.trips == 0 and names(W.executed) == 'run_putdown_effect' and near.sc.reserved == 0,
       'D: already over, stay: no walk, on the ground where stock drops it (' .. tostring(held.loc) .. ', ' .. names(W.executed) .. ', ' .. tostring(W.aborted) .. ')')
expect(tcounts({ forced = 1, forced_over = 1 }), 'D: already over, stay: counted as forced')
ok, got = counts({ room_over_stay = 1 }); expect(ok, 'D: already over, stay: counted by backpack_to_storage (' .. got .. ')')
expect(has('task starts with a backpack already over its capacity that put the carried item on the ground instead of walking it to storage: 1'),
       'D: already over, stay: the minute line')
-- already over its capacity, its switch off: the walk stays (as 1.1.0)
world({ cfg = { backpack_to_storage_room_over_stay = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held, { over = true })
r = task_start(c, STOW)
expect(r == 'aborted' and near.sc.items[held:get_id()] and c.bp.n == 3, 'D: already over, over stay off: walks it into storage (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloaded = 1, unloads = 1, room = 1, walk = 10 }); expect(ok, 'D: already over, over stay off: counted as a walk (' .. got .. ')')
-- already over its capacity, the room stay off: the walk stays too (the over stay needs both)
world({ cfg = { backpack_to_storage_room_stay = false } })
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held, { over = true })
r = task_start(c, STOW)
expect(r == 'aborted' and near.sc.items[held:get_id()] and c.bp.n == 3, 'D: already over, room stay off: walks it into storage (' .. tostring(W.aborted) .. ')')
-- a task start that cannot wait (STAY): over its capacity by one
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held)
r = task_start(c, STAY)
expect(r == 'done' and in_bp(c, held) and c.bp.n == 3 and W.trips == 0 and #W.executed == 0, 'D: STAY: over its capacity, no walk')
expect(tcounts({ over = 1 }), 'D: STAY: counted')
-- no storage takes it: over its capacity, the task goes on
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
held = item('wood')
c = full_citizen(held)
r = task_start(c, STOW)
expect(r == 'done' and in_bp(c, held) and c.bp.n == 3, 'D: no storage: over its capacity, the task goes on (' .. tostring(W.aborted) .. ')')
expect(tcounts({ over = 1 }), 'D: no storage: counted')
-- full on arrival: over its capacity, and the task plans again (it walked)
world({ cfg = { backpack_to_storage_room_stay = false } })
near = storage(P3(10, 0, 0), { full_on_arrival = true })
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held)
r = task_start(c, STOW)
expect(r == 'aborted' and in_bp(c, held) and c.bp.n == 3 and c.loc == P3(10, 0, 0), 'D: full on arrival: over its capacity, plans again (' .. tostring(W.aborted) .. ')')
ok, got = counts({ unloads = 1, room = 1, full_at_drop = 1, kept = 1 }); expect(ok, 'D: full on arrival: counted (' .. got .. ')')
-- already over its capacity: forced on the ground (stock's drop), counted
world()
held = item('wood')
c = full_citizen(held, { over = true })
r = task_start(c, STAY)
expect(r == 'done' and held.loc == P3(0, 0, -1) and c.bp.n == 3, 'D: already over: on the ground where stock drops it (' .. tostring(held.loc) .. ')')
expect(tcounts({ forced = 1, forced_over = 1 }), 'D: already over: counted as forced')
-- room in the backpack: into it
world()
held = item('wood')
c = citizen(P3(0, 0, 0), held, {})
r = task_start(c, STOW)
expect(r == 'done' and in_bp(c, held) and W.trips == 0, 'D: room: into the backpack')
expect(tcounts({ stowed = 1 }), 'D: room: counted')
-- option 4 off: the stock drop, as before option 4 (nothing would take the extra item out again)
world({ cfg = { backpack_to_storage = false } })
town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
held = item('wood')
c = full_citizen(held)
r = task_start(c, STOW)
expect(r == 'done' and held.loc == P3(0, 0, -1) and c.bp.n == 2 and W.trips == 0, 'D: option 4 off: the stock drop (' .. tostring(held.loc) .. ')')
ok = tcounts({ forced = 1, forced_over = 1 }); expect(ok, 'D: option 4 off: counted as forced')
-- a trip cut short: its lease and watchdog end with DropCarryingNow's stop
world({ cfg = { backpack_to_storage_room_stay = false } })
near = storage(P3(10, 0, 0), { cut = true })
town('player_1', { { filter = WOOD, storages = { near } } })
held = item('wood')
c = full_citizen(held)
r = task_start(c, STOW)
expect(r == 'aborted' and near.sc.reserved == 0 and intervals_dead(), 'D: cut short: lease released, watchdog ended by the stop')
ok, got = counts({ unloads = 1, room = 1, cut = 1 }); expect(ok, 'D: cut short: counted (' .. got .. ')')

-- C ------------------------------------------------------------------------------------------------------------------
for _, case in ipairs({ { what = 'ACE game', opts = { ace = true } }, { what = 'ACE game (ACE\'s apply first)', opts = { ace = true, ace_first = true } },
                        { what = 'ACE game (bugfix applied before ACE patched)', opts = { ace = true, monkey_between = true } } }) do
   world(case.opts)
   near = storage(P3(10, 0, 0))
   town('player_1', { { filter = WOOD, storages = { near } } })
   held, w1 = item('wood'), item('wood')
   c = citizen(P3(0, 0, 0), held, { w1 })
   r = engine_run(W.DCI, {}, c)
   expect(r == 'done' and near.sc.items[held:get_id()] and near.sc.items[w1:get_id()], 'C: ' .. case.what .. ': ACE\'s idle drop into storage')
   expect(names(W.executed):find('^idle:breathe > idle:breathe > drop_backpack_contents_on_ground > goto_entity > drop_carrying_in_storage') ~= nil,
          'C: ' .. case.what .. ': PATCH 110\'s breath and ACE\'s, then the unload (' .. names(W.executed) .. ')')
   held, w1 = item('wood'), item('wood')
   c = citizen(P3(0, 0, 0), held, { w1 })
   outs, asked = errand_think(c)
   expect(asked == 0, 'C: ' .. case.what .. ': ACE\'s errand waits for the idle unload')
   r = run_errand(c)
   expect(r == 'done' and in_bp(c, held, w1) and W.trips == 0 and #W.give_ups == 0, 'C: ' .. case.what .. ': ACE\'s errand: goes on, no walk, both stay in the backpack (' .. tostring(W.aborted) .. ')')
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 })
   r = engine_run(W.DBC, steps(TRAIN)[3].args, c)
   expect(r == 'done' and W.trips == 0 and in_bp(c, w1) and near.sc.items[w1:get_id()] == nil, 'C: ' .. case.what .. ': ACE\'s training start: goes on, no walk (' .. tostring(W.aborted) .. ')')
   r = engine_run(W.DBC, steps(PATROL)[4].args, c)
   expect(r == 'done' and W.trips == 0 and in_bp(c, w1), 'C: ' .. case.what .. ': ACE\'s patrol start: goes on, no walk (' .. tostring(W.aborted) .. ')')
   r = engine_run(W.DBC, steps(WORKSHOP)[1].args, c)
   expect(r == 'done' and W.trips == 0 and in_bp(c, w1), 'C: ' .. case.what .. ': ACE\'s workshop start: goes on, no walk (' .. tostring(W.aborted) .. ')')
   -- the training switch off: ACE's training start walks as before
   local cfg_was = W.cfg and W.cfg.backpack_to_storage_training_stay
   if W.cfg then W.cfg.backpack_to_storage_training_stay = false end
   r = engine_run(W.DBC, steps(TRAIN)[3].args, c)
   if W.cfg then W.cfg.backpack_to_storage_training_stay = cfg_was end
   expect(W.cfg == nil or (r == 'aborted' and near.sc.items[w1:get_id()] and tostring(W.aborted):find('the training plans again', 1, true)),
          'C: ' .. case.what .. ': ACE\'s training start, switch off: into storage (' .. tostring(W.aborted) .. ')')
end
-- a fight in the order where combat_keep_backpack wraps the unload: a marked caller is the unload's (the hands into the
-- backpack); an unmarked one combat_keep_backpack's (its stock first step)
world({ ace = true, ace_first = true })
expect(stonehearth_expanded_bugfix._combat_keep_backpack_run == W.DBC.run, 'C: ACE\'s apply first: combat_keep_backpack wraps the unload')
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 }, { target = W.entity('foe', P3(3, 0, 3)) })
engine_run(W.DBC, { stonehearth_expanded_unload = 'patrol' }, c)
expect(in_bp(c, held, w1) and near.sc.n == 0, 'C: a fight, marked caller: the hands into the backpack (' .. tostring(held.loc) .. ')')
held = item('wood'); c.carrying = held
engine_run(W.DBC, {}, c)
expect(held.loc == P3(0, 0, -1) and (stonehearth_expanded_bugfix._combat_keep_backpack or {}).drops_kept == 1, 'C: a fight, unmarked caller: combat_keep_backpack\'s drop (' .. tostring(held.loc) .. ')')
-- ACE's universal storage stands at the origin; its access node is what the citizen walks to
for _, case in ipairs({ { what = 'ACE game', ace = true, want = 'universal' }, { what = 'stock game', ace = false, want = 'crate' } }) do
   world({ ace = case.ace })
   local node = W.entity('access_node', P3(48, 0, 0))
   local universal = storage(P3(0, 0, 0), { nodes = { { entity = node, in_world = true } }, walk_to = P3(48, 0, 0) })
   local crate = storage(P3(40, 0, 0))
   town('player_1', { { filter = WOOD, storages = { universal, crate } } })
   w1 = item('wood')
   c = citizen(P3(50, 0, 0), nil, { w1 })
   engine_run(W.DCI, {}, c)
   local got_where = universal.sc.items[w1:get_id()] and 'universal' or (crate.sc.items[w1:get_id()] and 'crate' or 'none')
   expect(got_where == case.want, 'C: universal storage, ' .. case.what .. ': ' .. got_where .. ' (want ' .. case.want .. ')')
   if case.ace then ok, got = counts({ unloaded = 1, unloads = 1, idle = 1, walk = 2 }); expect(ok, 'C: universal storage: walk to the node (' .. got .. ')') end
end
-- ACE: the high-quality storage list is read too
world({ ace = true })
local hq = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = {}, hq = { hq } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 })
engine_run(W.DCI, {}, c)
expect(hq.sc.items[w1:get_id()], 'C: ACE\'s high-quality storage list')


-- E ------------------------------------------------------------------------------------------------------------------
-- the unload action: given once to every entity given the stock idle drop (add_action), a 'stonehearth:top' compound
world()
local function aic() local refs = {}; return setmetatable({ actions = {}, custom = {}, _log = radiant.log.create_logger(),
   _ref_counts = { add_ref = function(_, u) refs[u] = (refs[u] or 0) + 1; return refs[u] end } }, W.AIC) end
local x = aic()
x:add_action('stonehearth:actions:drop_carrying_when_idle'); x:add_action('stonehearth:actions:drop_carrying_when_idle')
local f = BTS().top_factory
expect(f ~= nil and #x.custom == 1 and x.custom[1] == f and rawget(x, BTS().TOP_KEY) == true and x.actions[1] == 'stonehearth:actions:drop_carrying_when_idle',
       'E: the unload action given once with the idle drop (' .. #x.custom .. ')')
local y = aic(); y:add_action('stonehearth:actions:drop_carrying_now')
expect(#y.custom == 0 and y.actions[1] == 'stonehearth:actions:drop_carrying_now', 'E: other actions: as stock')
expect(f and f.does == 'stonehearth:top' and f.priority == 0.09 and BTS().top_cls.sunk_cost_boost == 0.15 and BTS().top_cls.priority == 0.09,
       'E: a top action, priority 0.09, sunk-cost boost 0.15')
local fs = f and f._activity_sequence or {}
expect(#fs == 3 and fs[1].name == 'stonehearth:goto_entity' and tostring(fs[1].args.entity) == 'PREV.storage'
       and fs[2].name == 'stonehearth:pickup_item_type_from_backpack' and tostring(fs[2].args.filter_fn) == 'BACK(2).filter_fn' and fs[2].args.keep_item_player_id == true
       and fs[3].name == 'stonehearth:drop_carrying_in_storage' and tostring(fs[3].args.storage) == 'BACK(3).storage',
       'E: its steps: the path to the storage first, then out of the backpack, then into the storage')
W.cfg.backpack_to_storage = false
local z = aic(); z:add_action('stonehearth:actions:drop_carrying_when_idle')
expect(#z.custom == 0, 'E: the switch off when the citizen is made: not given')
W.cfg.backpack_to_storage = nil
world({ cfg = { backpack_to_storage_top = false } })
expect(has('no unload action (off (mods.stonehearth_expanded_bugfix.backpack_to_storage_top = false; default true)): the idle drop walks)'), 'E: its switch off: the on line')
x = aic(); x:add_action('stonehearth:actions:drop_carrying_when_idle')
expect(#x.custom == 0 and not BTS().top_active(), 'E: its switch off: not given, not active')
world({ no_aic = true })
expect(has('no unload action (AIComponent.add_action is not the stock one (stonehearth/components/ai/ai_component.lua:244-253)): the idle drop walks)'), 'E: no add_action hook: the on line')
for _, case in ipairs({ { what = 'ACE game', opts = { ace = true } }, { what = 'ACE game (ACE\'s apply first)', opts = { ace = true, ace_first = true } } }) do
   world(case.opts)
   expect(has('the unload action takes the backpack between tasks') and BTS().top_active(), 'E: ' .. case.what .. ': on')
   near = storage(P3(10, 0, 0))
   town('player_1', { { filter = WOOD, storages = { near } } })
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
   local inst, tai, out = top_think(c)
   r = top_run(c, inst, tai, out)
   expect(r == 'done' and near.sc.items[w1:get_id()], 'E: ' .. case.what .. ': stored by the unload action')
end
world({ ace = true, cfg = { stonehearth_expanded_backpack_to_storage_ace = 0 } })
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true })
town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
local _, _, out0 = top_think(c)
expect(out0.n == 0 and not BTS().top_active(), 'E: ACE game, PATCH 113 off (ACE\'s idle drop not wrapped): the unload action does nothing')
-- one backpack item per run, the nearest first, planned at think time; no lease while thinking, one while it runs
world()
near, rock = storage(P3(10, 0, 0)), storage(P3(5, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } }, { filter = STONE, storages = { rock } } })
w1, s1 = item('wood'), item('stone')
c = citizen(P3(0, 0, 0), nil, { w1, s1 }, { top = true })
local inst, tai, out = top_think(c)
expect(out.n == 1 and out.v.storage == rock and out.v.item == s1 and out.v.filter_fn(s1) and not out.v.filter_fn(w1), 'E: think: the nearest item and storage')
expect(rock.sc.reserved == 0 and near.sc.reserved == 0, 'E: think: no lease while thinking')
r = top_run(c, inst, tai, out)
expect(r == 'done' and rock.sc.items[s1:get_id()] and in_bp(c, w1) and c.carrying == nil, 'E: run: into the storage (' .. tostring(W.aborted) .. ')')
expect(W.walk_reserved == 1 and W.walk_carrying == nil and rock.sc.reserved == 0 and intervals_dead() and timers_live() == 0,
       'E: run: leased while it walks (empty hands), released after (' .. tostring(W.walk_reserved) .. ')')
expect(names(W.executed) == 'goto_entity > pickup_item_type_from_backpack > drop_carrying_in_storage', 'E: run: the steps (' .. names(W.executed) .. ')')
line = has('backpack_to_storage: items put into storage instead of on the ground: 1 (1 by the unload action; 0 unloads')
expect(line and line:find('unload action: 1 trips started (1 plans, 1 ready with a path search, 0 storages given up without a path while thinking, 0 items put back into the backpack at a stop)', 1, true),
       'E: the minute line (' .. tostring(line) .. ')')
inst, tai, out = top_think(c)
r = top_run(c, inst, tai, out)
expect(r == 'done' and near.sc.items[w1:get_id()] and c.bp.n == 0, 'E: the next think: the next item')
inst, tai, out = top_think(c)
expect(out.n == 0 and timers_live() == 0 and intervals_dead(), 'E: an empty backpack: no output, nothing waits')
ok, got = counts({ unloaded = 2, top_stored = 2, top = 2, top_thinks = 2, top_ready = 2, walk = 10 }); expect(ok, 'E: counted (' .. got .. ')')
-- the hands at think time, a fight, an NPC: no output
world()
town('player_1', { { filter = WOOD, storages = { storage(P3(10, 0, 0)) } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true })
inst, tai, out = top_think(c, { carrying = item('stone') })
expect(out.n == 0, 'E: the hands at think time: no output (the idle drop / a task\'s drop step first)')
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true, target = W.entity('foe', P3(3, 0, 3)) })
inst, tai, out = top_think(c)
expect(out.n == 0, 'E: a fight: no output')
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true, npc = true })
inst, tai, out = top_think(c)
expect(out.n == 0, 'E: an NPC: no output')
-- an item the think's CURRENT lacks is not planned (its pickup step could not think it); none: looked at again later
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1, w2 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), nil, { w1, w2 }, { top = true })
inst, tai, out = top_think(c, { lacks = { [w1] = true } })
expect(out.n == 1 and out.v.item == w2, 'E: an item CURRENT lacks: the next one planned')
inst, tai, out = top_think(c, { lacks = { [w1] = true, [w2] = true } })
expect(out.n == 0 and BTS().left[c:get_id()] == nil and timers_live() == 1, 'E: none in CURRENT: no output, not settled, looked at again later')
-- nothing goes: tried (leftovers, as an unload), not planned again within RETRY; storages full: again after RETRY_ROOM
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
inst, tai, out = top_think(c)
expect(out.n == 0 and BTS().left[c:get_id()] ~= nil and timers_live() == 1, 'E: nothing goes: no output, tried, looked at again later')
expect(idle_think(c) == 0, 'E: nothing goes: no idle offer either')
inst, tai, out = top_think(c)
ok, got = counts({ top_thinks = 1 }); expect(ok and out.n == 0, 'E: leftovers within RETRY: not planned again, refusals not counted (' .. got .. ')')
world()
near = storage(P3(10, 0, 0), { capacity = 1, filled = 1 })
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
inst, tai, out = top_think(c)
expect(out.n == 0, 'E: storages full: no output')
near.sc.n = 0
W.now = W.now + HOUR + 1
timers_run()
expect(out.n == 1 and out.v.storage == near, 'E: storages full: planned again when its timer fires (RETRY_ROOM)')
-- no path within PATH_LIMIT of thinking: that storage skipped for FORGET, the next planned; logged with the A* state
world()
near, far = storage(P3(10, 0, 0)), storage(P3(20, 0, 0))
town('player_1', { { filter = WOOD, storages = { near, far } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
c.comps['stonehearth:pathfinder'] = { _astar_pathfinders = {
   ['(0,0,0):false'] = { _destinations = { [near:get_id()] = {} }, get_progress = function() return 'yes. all destinations idle. #dst 1 open 0 closed 0 steps 0' end },
   ['(9,0,9):false'] = { _destinations = {}, get_progress = function() return 'other' end } } }
inst, tai, out = top_think(c)
expect(out.v and out.v.storage == near, 'E: no path: the nearest planned first')
wait_game(59 * MIN)
expect(out.cleared == 0 and out.v.storage == near, 'E: no path: waited for before PATH_LIMIT')
wait_game(MIN)
expect(out.cleared == 1 and out.n == 2 and out.v and out.v.storage == far, 'E: no path within PATH_LIMIT of thinking: that storage skipped, the next planned')
ok, got = counts({ top_thinks = 2, top_ready = 2, top_no_path = 1, probes = 1 }); expect(ok, 'E: no path: counted (' .. got .. ')')
line = has('backpack_to_storage: first trip given up (no_path while thinking (unload action)): ')
expect(line and line:find(' in its think step; waited 3600 s of pathfinder time', 1, true), 'E: no path: the first give-up logged (' .. tostring(line) .. ')')
line = has('backpack_to_storage: probe 1 of 8 (no_path while thinking (unload action)): ')
expect(line and line:find('A* searches of this citizen to it: 1 of 2 [from (0,0,0):false: yes. all destinations idle. #dst 1 open 0 closed 0 steps 0]', 1, true),
       'E: no path: the probe line with the A* search\'s own state (' .. tostring(line) .. ')')
inst:stop_thinking(tai, c, {})
expect(intervals_dead() and timers_live() == 0, 'E: stop_thinking ends its watchdog')
-- stopped on the way: the item still in the backpack; cut short at the storage / full there: put back into it
for _, case in ipairs({ { what = 'stopped on the way', o = { preempt = true }, r = 'aborted', want = { interrupted = 1 } },
                        { what = 'cut short at the storage', o = { cut = true }, r = 'aborted', want = { cut = 1, top_back = 1 } },
                        { what = 'full when it got there', o = { full_on_arrival = true }, r = 'done', want = { full_at_drop = 1, top_back = 1 } } }) do
   world()
   near = storage(P3(10, 0, 0), case.o)
   town('player_1', { { filter = WOOD, storages = { near } } })
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
   inst, tai, out = top_think(c)
   r = top_run(c, inst, tai, out)
   expect(r == case.r and in_bp(c, w1) and c.carrying == nil and near.sc.n == 0 and near.sc.reserved == 0 and intervals_dead(),
          'E: ' .. case.what .. ': the item in the backpack, lease and watchdog ended (' .. tostring(r) .. ', ' .. tostring(c.carrying) .. ')')
   local want = { top = 1, top_thinks = 1, top_ready = 1 }
   for k, v in pairs(case.want) do want[k] = v end
   ok, got = counts(want); expect(ok, 'E: ' .. case.what .. ': counted (' .. got .. ')')
end
-- the cool-down (issue #16 stutter, switch backpack_to_storage_top_cooldown): after a trip that did not store its item,
-- that citizen's next think plans nothing until TOP_COOL of game time has passed, then plans again; switch off: at once
for _, case in ipairs({ { what = 'cool-down' }, { what = 'cool-down off', cfg = { backpack_to_storage_top_cooldown = false } } }) do
   world(case.cfg and { cfg = case.cfg } or nil)
   near = storage(P3(10, 0, 0), { preempt = true })
   town('player_1', { { filter = WOOD, storages = { near } } })
   w1 = item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
   inst, tai, out = top_think(c)
   r = top_run(c, inst, tai, out)
   expect(r == 'aborted' and in_bp(c, w1), 'E: ' .. case.what .. ': the first trip cut (' .. tostring(r) .. ')')
   near.sc.preempt = false
   inst, tai, out = top_think(c)
   if case.cfg then
      expect(out.n == 1 and out.v and out.v.storage == near, 'E: cool-down off: planned again at once')
      ok, got = counts({ top = 1, top_thinks = 2, top_ready = 2, interrupted = 1 }); expect(ok, 'E: cool-down off: counted (' .. got .. ')')
   else
      expect(out.n == 0 and out.v == nil and timers_live() >= 1, 'E: cool-down: nothing planned right after the cut trip, a timer set (' .. out.n .. ', ' .. timers_live() .. ')')
      ok, got = counts({ top = 1, top_thinks = 1, top_ready = 1, interrupted = 1, top_cooled = 1 }); expect(ok, 'E: cool-down: counted (' .. got .. ')')
      wait_game(BTS().dur('TOP_COOL'))
      timers_run()
      expect(out.n == 1 and out.v and out.v.storage == near, 'E: cool-down: planned again after TOP_COOL')
      r = top_run(c, inst, tai, out)
      expect(r == 'done' and near.sc.items[w1:get_id()] ~= nil, 'E: cool-down: the next trip stores it (' .. tostring(r) .. ')')
      expect(BTS().describe():find('unload action: plans held back by the cool-down after a trip that did not store its item: 1, runs given up at the start because the storage filled up since the plan: 0', 1, true),
             'E: cool-down: the minute line')
   end
   inst:stop_thinking(tai, c, {})
   if not case.cfg then                                   -- (switched off mid-game while one waits: plans at once)
      c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true })
      near.sc.preempt = true
      inst, tai, out = top_think(c)
      r = top_run(c, inst, tai, out)
      near.sc.preempt = false
      W.cfg.backpack_to_storage_top_cooldown = false
      inst, tai, out = top_think(c)
      W.cfg.backpack_to_storage_top_cooldown = nil
      expect(out.n == 1 and out.v and out.v.storage == near, 'E: cool-down switched off mid-game: planned at once')
      inst:stop_thinking(tai, c, {})
   end
end
-- the stop probe (issue #16, logging only): an unload trip that ends without storing its item logs its kind, the AI's run
-- stack at the stop and 10 game seconds later (AIComponent._run_stack), tallied in a once-a-minute line
local function run_stack(c, list)
   c.comps['stonehearth:ai']._run_stack = { get_size = function() return #list end,
      get = function(_, i) return { get_activity = function() return list[i + 1] end } end }
end
world()
near = storage(P3(10, 0, 0), { preempt = true })
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true })
run_stack(c, { 'stonehearth:top', 'stonehearth:goto_entity', 'stonehearth:follow_path' })
inst, tai, out = top_think(c)
top_run(c, inst, tai, out)
run_stack(c, { 'stonehearth:top', 'stonehearth:eat' })
timers_run()
local line = has('backpack_to_storage: unload trip stopped 1 of 8 (interrupted on the way)')
expect(line and line:find('run stack at the stop: top > goto_entity > follow_path; 10 game s later: top > eat', 1, true),
       'E: stop probe: kind and run stacks logged (' .. tostring(line) .. ')')
line = has('backpack_to_storage_stops: ')
expect(line and line:find('1 unload trips ended without storing their item (1x interrupted on the way)', 1, true)
       and line:find('1x top > goto_entity > follow_path', 1, true) and line:find('10 game s later: 1x top > eat', 1, true),
       'E: stop probe: the minute line (' .. tostring(line) .. ')')
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true })   -- (no run stack: '?', nothing fails)
inst, tai, out = top_think(c)
top_run(c, inst, tai, out)
timers_run()
expect(has('backpack_to_storage: unload trip stopped 2 of 8 (interrupted on the way)') and has('? (no run stack)'), 'E: stop probe: no run stack')
world({ cfg = { backpack_to_storage_probe = false } })
near = storage(P3(10, 0, 0), { preempt = true })
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') }, { top = true })
inst, tai, out = top_think(c)
top_run(c, inst, tai, out)
timers_run()
expect(not has('unload trip stopped') and not has('backpack_to_storage_stops:') and timers_live() == 0, 'E: stop probe: off with its switch')
-- full since the think: the start aborts (no lease, no walk)
world()
near = storage(P3(10, 0, 0), { capacity = 1 })
town('player_1', { { filter = WOOD, storages = { near } } })
w1 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w1 }, { top = true })
inst, tai, out = top_think(c)
near.sc.n = 1
r = top_run(c, inst, tai, out)
expect(r == 'aborted' and in_bp(c, w1) and near.sc.reserved == 0 and W.trips == 0, 'E: full since the think: the start aborts, nothing walked')
ok, got = counts({ top_thinks = 1, top_ready = 1, top_lease_fail = 1 }); expect(ok, 'E: full since the think: counted (' .. got .. ')')
-- the idle drop with the unload action: the hands into the backpack, no walk; it offers itself for the hands and a full
-- backpack only; a full backpack nothing more can leave keeps the full-backpack rule
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
held, w1 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), held, { w1 }, { top = true })
expect(idle_think(c) == 1, 'E: idle drop: offers itself for the hands')
r = engine_run(W.DCI, {}, c)
expect(r == 'done' and in_bp(c, held, w1) and c.carrying == nil and W.trips == 0 and near.sc.n == 0 and near.sc.reserved == 0,
       'E: idle drop: the hands into the backpack, no walk')
expect(names(W.executed) == BREATHS, 'E: idle drop: no step of its own (' .. names(W.executed) .. ')')
expect(BTS().left[c:get_id()] == nil and idle_think(c) == 0, 'E: idle drop: not settled, no offer for a backpack that is not full')
inst, tai, out = top_think(c)
expect(out.n == 1 and out.v.storage == near and out.v.item == held, 'E: idle drop: then the unload action plans the items')
ok, got = counts({ unloads = 1, idle = 1, top_thinks = 1, top_ready = 1 }); expect(ok, 'E: idle drop: counted (' .. got .. ')')
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1, w2 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), nil, { w1, w2 }, { top = true, capacity = 2 })
expect(idle_think(c) == 1, 'E: a full backpack: the idle drop offers itself')
engine_run(W.DCI, {}, c)
expect(in_bp(c, w1, w2) and W.trips == 0, 'E: a full backpack the unload action can empty: nothing put down, no walk')
-- ... but does not (1.1, player report 2026-12-10: a hauler with a full backpack and a storage the topology connects but
-- no path reaches stood idle for good): FULL_GATE (4h) of pathfinder time counted at the idle drops, then the
-- full-backpack rule frees one place; leftovers (RETRY_ROOM); the errand gate opens. At 4x: 4 x the game time. A long
-- gap counts as FULL_GAP (10m); a backpack that is not full ends the clock.
for _, sp in ipairs({ 1, 4 }) do
   world()
   if sp > 1 then stonehearth.game_speed = { get_game_speed = function() return sp end } end
   near = storage(P3(10, 0, 0))
   town('player_1', { { filter = WOOD, storages = { near } } })
   w1, w2 = item('wood'), item('wood')
   c = citizen(P3(0, 0, 0), nil, { w1, w2 }, { top = true, capacity = 2 })
   local steps = 4 * HOUR * sp / (5 * MIN)
   engine_run(W.DCI, {}, c)                                   -- the clock starts
   for k = 1, steps - 1 do W.now = W.now + 5 * MIN; engine_run(W.DCI, {}, c) end
   expect(in_bp(c, w1, w2) and W.trips == 0, 'E: full, not emptied (' .. sp .. 'x): nothing put down before FULL_GATE')
   local _, asked0 = errand_think(c)
   W.now = W.now + 5 * MIN
   engine_run(W.DCI, {}, c)
   local left = BTS().left[c:get_id()]
   expect(c.bp.n == 1 and ((w1.loc ~= nil) ~= (w2.loc ~= nil)) and W.trips == 0,
          'E: full, not emptied (' .. sp .. 'x): one place freed at FULL_GATE (' .. c.bp.n .. ')')
   expect(left ~= nil and left.till == W.now + HOUR, 'E: full, not emptied (' .. sp .. 'x): leftovers, tried again after RETRY_ROOM')
   local _, asked1 = errand_think(c)
   expect(asked0 == 0 and asked1 == 1, 'E: full, not emptied (' .. sp .. 'x): the errand gate waits, then opens (' .. tostring(asked0) .. ', ' .. tostring(asked1) .. ')')
   ok, got = counts({ unloads = steps + 1, idle = steps + 1, forced = 1, forced_full = 1, forced_stuck = 1, waits = 1 })
   expect(ok, 'E: full, not emptied (' .. sp .. 'x): counted (' .. got .. ')')
   expect(BTS().full[c:get_id()] == nil, 'E: full, not emptied (' .. sp .. 'x): the clock ended')
   stonehearth.game_speed = nil
end
world()
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
w1, w2 = item('wood'), item('wood')
c = citizen(P3(0, 0, 0), nil, { w1, w2 }, { top = true, capacity = 2 })
engine_run(W.DCI, {}, c)
W.now = W.now + 24 * HOUR
engine_run(W.DCI, {}, c)
expect(in_bp(c, w1, w2) and math.abs(BTS().full[c:get_id()].waited - 10 * MIN) < 1e-6, 'E: full, a long gap: counted as FULL_GAP only')
for k = 1, 47 do W.now = W.now + 5 * MIN; engine_run(W.DCI, {}, c) end
expect(c.bp.n == 1, 'E: full, a long gap: freed after FULL_GATE of idle drops')
local w3 = item('wood')
c = citizen(P3(0, 0, 0), nil, { w3, item('wood') }, { top = true, capacity = 2 })
engine_run(W.DCI, {}, c)
for k = 1, 40 do W.now = W.now + 5 * MIN; engine_run(W.DCI, {}, c) end
c.bp:remove_item(w3:get_id())
engine_run(W.DCI, {}, c)
expect(BTS().full[c:get_id()] == nil, 'E: full, then not full: the clock ended')
c.bp:add_item(w3)
for k = 1, 10 do W.now = W.now + 5 * MIN; engine_run(W.DCI, {}, c) end
expect(c.bp.n == 2, 'E: full again: the clock starts over (nothing put down)')
world()
town('player_1', { { filter = STONE, storages = { storage(P3(10, 0, 0)) } } })
i1, i2 = item('iron'), item('iron')
c = citizen(P3(0, 0, 0), nil, { i1, i2 }, { top = true, capacity = 2 })
engine_run(W.DCI, {}, c)
expect(c.bp.n == 1 and (i1.loc ~= nil or i2.loc ~= nil) and idle_think(c) == 0, 'E: a full backpack nothing can leave: one place freed, then leftovers')
-- the probe follows its switch and logs PROBES give-ups at most
world({ cfg = { backpack_to_storage_probe = false } })
near = storage(P3(10, 0, 0), { stall = true })
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') })
engine_run(W.DCI, {}, c)
ok, got = counts({ unloads = 1, idle = 1, no_path = 1 }); expect(ok and not has('backpack_to_storage: probe '), 'E: the probe off: no probe line (' .. got .. ')')
world()
for k = 1, 9 do
   near = storage(P3(10, 0, 0), { stall = true })
   town('player_1', { { filter = WOOD, storages = { near } } })
   c = citizen(P3(0, 0, 0), nil, { item('wood') })
   engine_run(W.DCI, {}, c)
end
local probes = 0
for _, l in ipairs(W.log) do if l:find('backpack_to_storage: probe ', 1, true) then probes = probes + 1 end end
expect(probes == 8 and BTS().counts.no_path == 9, 'E: the probe: 8 lines for 9 give-ups (' .. probes .. ')')
-- the walk probe (issue #16 follow-up, logging only): the find_path_to_entity of a stalled walk, seen at its
-- start_thinking (wrapped at the first walk), in the probe line and a once-a-minute line; nothing left watched after it
local FPE_FILE = 'stonehearth/ai/actions/find_path_to_entity.lua'
local fpe_start = function(self) self._thinking = true; self._timer = {} end
world()
local FPE_FAKE = { start_thinking = fpe_start }
W.scripts[FPE_FILE] = FPE_FAKE
local fp_inst = { _search_exhausted_count = 650 }
W.fp_think = function(who, s) FPE_FAKE.start_thinking(fp_inst, {}, who, { destination = s }) end
near = storage(P3(10, 0, 0), { stall = true })
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') })
engine_run(W.DCI, {}, c)
line = has('backpack_to_storage: probe 1 of 8 (no_path): ')
expect(line and line:find('; find_path_to_entity: waiting on its backoff timer; 1 starts to this storage since the walk began', 1, true)
       and line:find('exhausted count 650 at the first, 650 at the last (stock waits 30000-30000 ms before it searches), 650 now', 1, true),
       'E: walk probe: the probe line (' .. tostring(line) .. ')')
line = has('backpack_to_storage_walks: ')
expect(line and line:find('1 walks to storage given up without a path; their find_path_to_entity at the give-up: 1x waiting on its backoff timer; '
       .. 'its exhausted count at the last start: 1x 600+ (the 30 s cap)', 1, true), 'E: walk probe: the minute line (' .. tostring(line) .. ')')
expect(next(BTS().walking) == nil and FPE_FAKE.start_thinking ~= fpe_start, 'E: walk probe: wrapped, nothing left watched after the give-up')
-- a walk whose find_path_to_entity never started for its storage (another destination only)
local other = storage(P3(30, 0, 0))
W.fp_think = function(who) FPE_FAKE.start_thinking({ _search_exhausted_count = 3 }, {}, who, { destination = other }) end
near = storage(P3(10, 0, 0), { stall = true })
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') })
engine_run(W.DCI, {}, c)
line = has('backpack_to_storage: probe 2 of 8 (no_path): ')
expect(line and line:find('; find_path_to_entity: never started for this storage', 1, true), 'E: walk probe: never started (' .. tostring(line) .. ')')
expect(BTS().fp_n.given_up == 2 and BTS().fp_n.states['never started for this storage'] == 1, 'E: walk probe: tallied')
-- a walk that arrives: not tallied, nothing left watched
W.fp_think = nil
near = storage(P3(10, 0, 0))
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') })
engine_run(W.DCI, {}, c)
expect(near.sc.n == 1 and BTS().fp_n.given_up == 2 and next(BTS().walking) == nil, 'E: walk probe: a stored item leaves nothing watched')
-- the probe off: find_path_to_entity not wrapped
world({ cfg = { backpack_to_storage_probe = false } })
FPE_FAKE = { start_thinking = fpe_start }
W.scripts[FPE_FILE] = FPE_FAKE
near = storage(P3(10, 0, 0), { stall = true })
town('player_1', { { filter = WOOD, storages = { near } } })
c = citizen(P3(0, 0, 0), nil, { item('wood') })
engine_run(W.DCI, {}, c)
expect(FPE_FAKE.start_thinking == fpe_start and not has('backpack_to_storage_walks: '), 'E: walk probe: off with its switch')

print(string.format('backpack_storage_test: %s (%d failures)%s', failures == 0 and 'PASS' or 'FAIL', failures, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))
