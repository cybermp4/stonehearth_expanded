-- Offline test for best-of-2 in stonehearth_expanded_aifix (our notes; the rule of 2026-12-05: a bug both
-- mods fix -> ours runs and the other mod's twin is off, in either load order; the other mod's fixes of other bugs keep running). Loads the
-- REAL aifix server file (as the baked stonehearth/stonehearth_expanded/aifix_server.lua) and the REAL stock pet_lib.lua,
-- buffs_component.lua, subject_matter_component.lua, find_path_to_reachable_entity.lua and ipf_search.lua on a fake world.
-- The other mod is modelled by install stand-ins of our own (one-line functions in chunks named like the other mod's patch files, nothing of
-- the other mod's code): each checks its slot as the other mod's install does (the stock span, our notes) and installs or skips.
-- Both load orders: "ours first" (our radiant:required_loaded handler before the other mod's install) and "the other mod first".
--  P pet_friend_scan (take): ours runs in both orders; the other mod first, ours takes the slot from the twin (only from that file,
--    only with pet_lib.lua's other two functions stock's); ours first, the twin's check skips; the buffs class at the first
--    call accepts the other mod's add_buff (the twin) / remove_buff (i1, z29, z45) and calls them, not another file of the other mod or an the other mod
--    restore; switch 0 -> the other mod's fix stays
--  T path_tostring_cut (later): decided at the first game loop in both orders; the twin in the slot -> ours stands down
--    naming its file, the twin stays; the twin off -> ours; another file of the other mod -> not stock; switch 0 -> no deferral
--  S subject_no_stream (later): the twin installs in both orders; ours then replaces only add_subject, clear_subjects,
--    clear_overrides, unset_sentiment_transform_fn, set_sentiment_transform_fn stays the twin's (and still marks);
--    off -> all five; another file of the other mod in activate -> stands down; switch 0
--  I ipf_lease_index (take since D.0 2026-12-12): ours runs with the other mod in both orders, BfsSearch half included; ours first,
--    's check skips; the other mod first, ours takes _start_pathfinder / _stop_pathfinder / BfsSearch:_add_ai_lease_listener
--    from the twin / z28 (over the stock functions captured at file load) and keeps calling the twin shadow in
--    _on_leased_solution_ready; another file of the other mod in the slot: ours stays out; switch 0: the twin stays
--  K the kept rows (task_wait_wake, task_listen_index, recipe_listen_one; tracker_loop with ACE) stand down
-- Usage: luarun.exe <lua dll> other_best_of2_ai_test.lua <aifix_server.lua> <stock pet_lib.lua> <stock buffs_component.lua>
--        <stock subject_matter_component.lua> <stock find_path_to_reachable_entity.lua> <stock ipf_search.lua> [mutation]
--   mutation (each must FAIL): later_now | apply_later | pet_take | pet_sibling | pf_writers | ptc_stand | sm_set |
--              sm_accept | ipf_take | ipf_bfs | ipf_capture | ipf_switch
local AI_PATH, PET_PATH, BUFFS_PATH, SM_PATH, FP_PATH, IPF_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = read(AI_PATH)
local PET_SRC, BUFFS_SRC, SM_SRC, FP_SRC, IPF_SRC = read(PET_PATH), read(BUFFS_PATH), read(SM_PATH), read(FP_PATH), read(IPF_PATH)
local MUTATIONS = {
   later_now = { "   radiant.on_game_loop_once('stonehearth_expanded_aifix ' .. name .. ' (after the other mod)', function()", "   (function(f) f() end)(function()" },
   apply_later = { 'elseif err == PAIRS.LATER then', 'elseif false then' },
   pet_take = { "took = PAIRS.file('pet_friend_scan', stock)", 'took = nil' },
   pet_sibling = { "if not took or not same_span(pet_lib.get_talk_to_friend_weight, PF_PET_LIB_FILE, 56, 63)", 'if not took' },
   pf_writers = { "remove_buff = { 'invisible_wins.lua', 'v410_wins.lua', 'v530_wins.lua' }", 'remove_buff = {}' },
   ptc_stand = { "local held = after_other and okl and type(FPTRE) == 'table' and PAIRS.file('path_tostring_cut', FPTRE.start_thinking)", 'local held = false' },
   sm_set = { 'if not v1379.set_sentiment_transform_fn then', 'if true then' },
   sm_accept = { "if after_other and SM_V1379[name] and PAIRS.file('subject_no_stream', fn) then", 'if false then' },
   ipf_take = { "local file = rawget(_G, OTHER_MOD) ~= nil and was_stock and PAIRS.file('ipf_lease_index', fn)", 'local file = false' },
   ipf_bfs = { "if not same_span(fnb, BFS_FILE, 246, 261) and not file then", 'if true then' },
   ipf_capture = { 'start = same_span(I._start_pathfinder, IPF_FILE, 109, 157),', 'start = false,' },
   ipf_switch = { "   if not config('ipf_lease_index', true) then\n      return 'switched off", "   if false then\n      return 'switched off" },
}
if MUTATION then
   local m = assert(MUTATIONS[MUTATION], 'unknown mutation ' .. tostring(MUTATION))
   local s, e = SRC:find(m[1], 1, true)
   assert(s and not SRC:find(m[1], e + 1, true), 'mutation did not apply (or not unique): ' .. m[1])
   SRC = SRC:sub(1, s - 1) .. m[2] .. SRC:sub(e + 1)
end
local getinfo = debug.getinfo
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, checks = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function noop() end
local function same_span(fn, file, a, b)
   if type(fn) ~= 'function' then return false end
   local i = getinfo(fn, 'S')
   return i.source:find(file, 1, true) ~= nil and i.linedefined == a and i.lastlinedefined == b
end
local function src_of(fn) return type(fn) == 'function' and getinfo(fn, 'S').source or tostring(fn) end
local OURS = '@stonehearth/stonehearth_expanded/aifix_server.lua'
local function ours(fn) return src_of(fn) == OURS end

-- stand-ins: a function at a given span of a file; the other mod's functions (record their calls; pass-through when given old)
local W
local function span(file, first, last)
   return assert(loadstring(string.rep('\n', first - 1) .. 'return function(...)' .. string.rep('\n', last - first) .. ' end', '@' .. file))()
end
local function twin_fn(file, tag, old)
   return assert(loadstring('local W, tag, old = ...; return function(...) W.rec[tag] = (W.rec[tag] or 0) + 1; if old then return old(...) end return {}, 0 end',
         '@aoc/patches/' .. file))(W, tag or file, old)
end

local function auto()
   return setmetatable({}, { __index = function(t, k) local v = auto(); rawset(t, k, v); return v end, __call = function() return auto() end })
end
local function key_of(p) return (tostring(p):gsub('%.lua$', ''):gsub('/', '.')) end
local function module(p)
   local k = key_of(p)
   local m = W.mods[k]
   if m == nil then                      -- any other class: functions from the game's file (other fixes stand down)
      local game = assert(loadstring('return function() end', '@' .. k:gsub('%.', '/') .. '.lua'))()
      m = setmetatable({}, { __index = function(_, f)
         if f == '_base_action' or f == '__user_destroy' or f == '_activity_sequence' then return nil end
         return game
      end })
      W.mods[k] = m
   end
   return m
end
local LOGGER_MT = { __index = function() return function(self) return self end end }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end

local function world(opts)
   W = { log = {}, mods = {}, cfg = opts.cfg or {}, loop = {}, listeners = {}, rec = {}, skipped = {} }
   _G.stonehearth_expanded_aifix = nil
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.class = class
   local R = auto()
   R.log = { write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end,
             create_logger = function(sub) return setmetatable({ _category = 'stonehearth.' .. tostring(sub) }, LOGGER_MT) end }
   R.util = { get_global_config = function(k, d) local v = W.cfg[k]; if v == nil then return d end return v end,
              get_config = function(k, d) return d end, is_number = function(v) return type(v) == 'number' end }
   R.events = { listen = function(obj, ev, a, b) W.listeners[ev] = { a = a, b = b }; return { destroy = noop } end, trigger = noop, trigger_async = noop }
   R.events.listen_once = R.events.listen
   R.on_game_loop_once = function(why, fn) W.loop[#W.loop + 1] = { why = why, fn = fn }; return { destroy = noop } end
   R.mods = { require = module, load_script = module }
   R.resources = { get_mod_list = function() return { 'stonehearth', 'radiant' } end, load_manifest = function() return {} end, load_json = function() return nil end }
   R.class = class
   R.mixin = function(a) return a end
   R.is_server = true
   R.get_realtime = function() return 0 end
   R.empty = function(t) return next(t) == nil end
   R.xpcall = function(f, ...) local ok, e = pcall(f, ...); if not ok then W.xerr = e end end
   R.entities = { is_entity_suspended = span('radiant/modules/entities.lua', 93, 95), has_buff = span('radiant/modules/entities.lua', 824, 831) }
   _G.radiant = R
   _G._radiant = auto()
   local S = auto()
   rawset(S, 'ai', { RESERVATION_LEASE_NAME = 'ai_reservation' })
   _G.stonehearth = S
end
local function fire(ev, ...)
   local l = W.listeners[ev]
   if l then if l.b then l.b(l.a, ...) else l.a(...) end end
end
local function load_real(src, chunk)
   local env = setmetatable({ require = function() return {} end }, { __index = _G })
   return setfenv(assert(loadstring(src, '@' .. chunk)), env)()
end
local function line(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function dump() return table.concat(W.log, ' / ') end

-- one boot: our file loads, then radiant:required_loaded with the other mod's install before or after ours, then the first game loop
local function boot(opts)
   world(opts)
   opts.setup()
   assert(loadstring(SRC, OURS))()
   local function other_install() if opts.other_mod then for _, f in ipairs(opts.twin_parts or {}) do f() end end end
   if opts.order == 'other_first' then other_install() end
   fire('radiant:required_loaded')
   if opts.order ~= 'other_first' then other_install() end
   W.loops = #W.loop
   for _, l in ipairs(W.loop) do l.fn() end
end
local ORDERS = { 'ours_first', 'other_first' }

-- P: pet_friend_scan ------------------------------------------------------------------------------------------------------
local PET_FILE, BUFFS_FILE = 'stonehearth/ai/lib/pet_lib.lua', 'stonehearth/components/buffs/buffs_component.lua'
local ACE_BUFFS = 'stonehearth_ace/monkey_patches/ace_buffs_component.lua'
local function pet_setup(o)
   return function()
      local P = load_real(PET_SRC, PET_FILE)
      W.mods['stonehearth.ai.lib.pet_lib'] = P
      local BC = load_real(BUFFS_SRC, BUFFS_FILE)
      if o.ace then             -- ACE 0.9.6.21b's writers (spans as the fix lists them; ACE's class library: __user_destroy)
         BC.add_buff, BC.remove_buff, BC.restore = span(ACE_BUFFS, 226, 412), span(ACE_BUFFS, 414, 513), span(ACE_BUFFS, 18, 22)
         BC.__user_destroy, BC.destroy = span(ACE_BUFFS, 72, 75), span('stonehearth_ace/radiant/lib/unclasslib.lua', 83, 89)
      end
      W.mods['stonehearth.components.buffs.buffs_component'] = BC
      if o.moved then P[o.moved] = span(PET_FILE, 100, 110) end
   end
end
local function v1254()          -- (ACE games): replaces the stock get_friends_nearby, checked by its span
   local P = W.mods['stonehearth.ai.lib.pet_lib']
   if same_span(P.get_friends_nearby, PET_FILE, 4, 54) then P.get_friends_nearby = twin_fn('v1254_petfriends.lua', 'V1254'); W.other_pet = P.get_friends_nearby
   else W.skipped.V1254 = true end
end
local function buffs_other(add_file, remove_file, restore_file)
   return function()
      local BC = W.mods['stonehearth.components.buffs.buffs_component']
      if add_file then BC.add_buff = twin_fn(add_file, 'add ' .. add_file) end
      if remove_file then BC.remove_buff = twin_fn(remove_file, 'remove ' .. remove_file) end
      if restore_file then BC.restore = twin_fn(restore_file, 'restore ' .. restore_file) end
   end
end
local PET_CFG = 'mods.stonehearth_expanded_aifix.pet_friend_scan'
local function pet_call(busy)
   local pet = { add_component = function() return { get_world_location = function() return nil end } end, get_id = function() return 1 end }
   return W.mods['stonehearth.ai.lib.pet_lib'].get_friends_nearby(pet, 10, busy)
end
do
   for _, order in ipairs(ORDERS) do
      -- an ACE game with the other mod: the twins's add_buff, z29's remove_buff
      boot({ other_mod = true, ace = true, order = order, setup = pet_setup({ ace = true }),
             twin_parts = { v1254, buffs_other('v240_buffs.lua', 'v410_wins.lua') } })
      local P = W.mods['stonehearth.ai.lib.pet_lib']
      expect(line('pet_friend_scan: applied') and ours(P.get_friends_nearby), 'P ' .. order .. ': ours holds get_friends_nearby: ' .. dump())
      if order == 'ours_first' then
         expect(W.skipped.V1254 and W.other_pet == nil, 'P ours_first: the twin\'s span check skips its install')
         expect(not line('ours took'), 'P ours_first: nothing taken')
      else
         expect(line("pet_friend_scan: the other mod loaded first: ours took pet_lib.get_friends_nearby from its fix of this bug (v1254_petfriends.lua)"),
                'P other_first: ours took the slot from the twin: ' .. dump())
      end
      local n0 = W.rec.V1254 or 0
      pet_call(false)
      expect((W.rec.V1254 or 0) == n0, 'P ' .. order .. ': a call does not reach the twin')
      expect(line("pet_friend_scan: patched code is running (buffs class wrapped: add_buff, remove_buff, __user_destroy, restore; over the other mod's add_buff v240_buffs.lua, remove_buff v410_wins.lua (other bugs))"),
             'P ' .. order .. ': the buffs class is wrapped over the other mod\'s fixes: ' .. dump())
      local BC = W.mods['stonehearth.components.buffs.buffs_component']
      expect(ours(BC.add_buff) and ours(BC.remove_buff), 'P ' .. order .. ': ours wraps add_buff / remove_buff')
      BC.remove_buff({}, 'some:buff'); BC.add_buff({}, 'stonehearth:buffs:hidden:suspended')
      expect(W.rec['remove v410_wins.lua'] == 1 and W.rec['add v240_buffs.lua'] == 1, 'P ' .. order .. ': the other mod\'s fixes still run (called through ours)')
      if order == 'other_first' then
         pet_call(true)                -- check_if_busy (no caller passes it): the function ours took
         expect((W.rec.V1254 or 0) == n0 + 1, 'P other_first: check_if_busy goes to the function ours took')
      end
      -- without ACE (the twin is not in the other mod's VANILLA list): ours; i1 / z45 remove_buff accepted
      for _, rf in ipairs({ 'invisible_wins.lua', 'v530_wins.lua' }) do
         boot({ other_mod = true, order = order, setup = pet_setup({}), twin_parts = { buffs_other(nil, rf) } })
         pet_call(false)
         expect(line('pet_friend_scan: applied') and line("over the other mod's remove_buff " .. rf), 'P ' .. order .. ', no ACE: ours, over the other mod\'s ' .. rf .. ': ' .. dump())
      end
      -- another file of the other mod in remove_buff, or the other mod's function in restore: stands down at the first call (the slot's function then)
      for _, c in ipairs({ { nil, 'v9999_other.lua' }, { nil, nil, 'v410_wins.lua' } }) do
         boot({ other_mod = true, ace = true, order = order, setup = pet_setup({ ace = true }), twin_parts = { v1254, buffs_other(c[1], c[2], c[3]) } })
         pet_call(false)
         expect(line("pet_friend_scan: stood down (BuffsComponent add_buff / remove_buff / destroy / restore are not stock's"),
                'P ' .. order .. ': ' .. tostring(c[2] or c[3]) .. ' in the buffs class: stood down: ' .. dump())
      end
      -- switch 0: ours not applied, the other mod's fix stays (installs in both orders)
      boot({ other_mod = true, ace = true, order = order, cfg = { [PET_CFG] = 0 }, setup = pet_setup({ ace = true }), twin_parts = { v1254 } })
      P = W.mods['stonehearth.ai.lib.pet_lib']
      expect(line('pet_friend_scan: NOT applied (off') and P.get_friends_nearby == W.other_pet and W.other_pet ~= nil, 'P ' .. order .. ': switch 0 -> the other mod\'s fix stays: ' .. dump())
   end
   -- The other mod first, but pet_lib.lua's other functions are not stock's, or another file of the other mod holds the slot: ours stands down
   for _, moved in ipairs({ 'get_talk_to_friend_weight', 'is_owner' }) do
      boot({ other_mod = true, ace = true, order = 'other_first', setup = pet_setup({ ace = true, moved = moved }), twin_parts = { v1254 } })
      local P = W.mods['stonehearth.ai.lib.pet_lib']
      expect(line("pet_friend_scan: NOT applied (pet_lib.get_friends_nearby is not the stock one (another mod's fix of this bug holds it, but pet_lib.lua is not the stock file))")
             and P.get_friends_nearby == W.other_pet, 'P other_first, ' .. moved .. ' moved: ours stands down, the twin stays: ' .. dump())
   end
   boot({ other_mod = true, ace = true, order = 'other_first', setup = pet_setup({ ace = true }),
          twin_parts = { function() W.mods['stonehearth.ai.lib.pet_lib'].get_friends_nearby = twin_fn('v9999_other.lua') end } })
   expect(line('pet_friend_scan: NOT applied (pet_lib.get_friends_nearby is not the stock one)'), 'P: another file of the other mod in the slot: not taken: ' .. dump())
   -- no other mod: as before
   boot({ setup = pet_setup({}) })
   pet_call(false)
   expect(line('pet_friend_scan: applied') and line('pet_friend_scan: patched code is running (buffs class wrapped: add_buff, remove_buff, destroy, restore)'), 'P no other mod: applied: ' .. dump())
end

-- T: path_tostring_cut ----------------------------------------------------------------------------------------------------
local FP_FILE = 'stonehearth/ai/actions/find_path_to_reachable_entity.lua'
local function fp_setup() W.mods[key_of(FP_FILE)] = load_real(FP_SRC, FP_FILE) end
local function v784()           -- 's replica (with its fix part), checked by the stock span
   local F = W.mods[key_of(FP_FILE)]
   if same_span(F.start_thinking, FP_FILE, 20, 85) then F.start_thinking = twin_fn('v784_reachbackoff.lua', 'V784'); W.other_fp = F.start_thinking
   else W.skipped.V784 = true end
end
local PTC_CFG = 'mods.stonehearth_expanded_aifix.path_tostring_cut'
do
   for _, order in ipairs(ORDERS) do
      boot({ other_mod = true, order = order, setup = fp_setup, twin_parts = { v784 } })
      local F = W.mods[key_of(FP_FILE)]
      expect(line("path_tostring_cut: another mod is installed: decided at the first game loop, after its install"), 'T ' .. order .. ': decided at the first game loop: ' .. dump())
      expect(not W.skipped.V784 and F.start_thinking == W.other_fp and W.other_fp ~= nil, 'T ' .. order .. ': the twin installed (its other fixes kept)')
      expect(line("path_tostring_cut: NOT applied at the first game loop (another mod's fix holds FindPathToReachableEntity:start_thinking (v784_reachbackoff.lua): it makes the same cut and stays"),
             'T ' .. order .. ': ours stands down naming the twin\'s file: ' .. dump())
      boot({ other_mod = true, order = order, setup = fp_setup, twin_parts = {} })       -- off (its switch) or skipped
      expect(line('path_tostring_cut: applied at the first game loop') and ours(W.mods[key_of(FP_FILE)].start_thinking), 'T ' .. order .. ': the twin off -> ours: ' .. dump())
      boot({ other_mod = true, order = order, setup = fp_setup, twin_parts = { function() W.mods[key_of(FP_FILE)].start_thinking = twin_fn('v9999_other.lua') end } })
      expect(line('path_tostring_cut: NOT applied at the first game loop (FindPathToReachableEntity is not the stock one'), 'T ' .. order .. ': another file of the other mod: not stock: ' .. dump())
      boot({ other_mod = true, order = order, cfg = { [PTC_CFG] = 0 }, setup = fp_setup, twin_parts = { v784 } })
      expect(line('path_tostring_cut: NOT applied (off') and not line('path_tostring_cut: another mod is installed') and W.mods[key_of(FP_FILE)].start_thinking == W.other_fp,
             'T ' .. order .. ': switch 0: not deferred, the twin stays: ' .. dump())
   end
   boot({ setup = fp_setup })
   expect(line('path_tostring_cut: applied') and ours(W.mods[key_of(FP_FILE)].start_thinking), 'T no other mod: applied at required_loaded: ' .. dump())
end

-- S: subject_no_stream ----------------------------------------------------------------------------------------------------
local SM_FILE = 'stonehearth/components/subject_matter/subject_matter_component.lua'
local SM_KEY = 'stonehearth.components.subject_matter.subject_matter_component'
local SM_OURS = { 'add_subject', 'clear_subjects', 'clear_overrides', 'unset_sentiment_transform_fn' }
local SM_V1379 = { 'activate', '_start_new_subject', 'set_sentiment_transform_fn' }
local function sm_setup()
   local C = load_real(SM_SRC, SM_FILE)
   W.mods[SM_KEY] = C
   W.sm_stock = {}
   for k, v in pairs(C) do W.sm_stock[k] = v end
end
local function v1379(file)      -- (both lists): pins stock bodies (add_subject, clear_subjects, ...), wraps three
   return function()
      local C = W.mods[SM_KEY]
      for _, n in ipairs({ 'add_subject', 'clear_subjects', 'activate', '_start_new_subject', 'set_sentiment_transform_fn' }) do
         if src_of(C[n]) ~= '@' .. SM_FILE then W.skipped.V1379 = true; return end
      end
      rawset(C, '_aoc_v1379', true)
      for _, n in ipairs(SM_V1379) do C[n] = twin_fn(file or 'v1379_subjects.lua', 'V1379 ' .. n, C[n]) end
      W.other_sm = {}
      for _, n in ipairs(SM_V1379) do W.other_sm[n] = C[n] end
   end
end
local SM_CFG = 'mods.stonehearth_expanded_aifix.subject_no_stream'
do
   for _, order in ipairs(ORDERS) do
      boot({ other_mod = true, order = order, setup = sm_setup, twin_parts = { v1379() } })
      local C = W.mods[SM_KEY]
      expect(line("subject_no_stream: another mod is installed: decided at the first game loop, after its install"), 'S ' .. order .. ': decided at the first game loop: ' .. dump())
      expect(not W.skipped.V1379 and W.other_sm ~= nil, 'S ' .. order .. ': the twin installed (another bug kept)')
      expect(line('subject_no_stream: applied at the first game loop') and line("subject_no_stream: over the other mod's fix (another bug"), 'S ' .. order .. ': ours applied over the twin: ' .. dump())
      for _, n in ipairs(SM_OURS) do expect(ours(C[n]), 'S ' .. order .. ': ours replaced ' .. n) end
      for _, n in ipairs(SM_V1379) do expect(W.other_sm and C[n] == W.other_sm[n], 'S ' .. order .. ': ' .. n .. ' stays the twin\'s') end
      -- unset (ours) writes without a mark; set (the twin's over stock's) still marks
      local marks = 0
      local inst = setmetatable({ _sv = { table = {}, sentiment_transform_fn = 1 }, __saved_variables = { mark_changed = function() marks = marks + 1 end } }, C)
      inst:unset_sentiment_transform_fn()
      expect(inst._sv.sentiment_transform_fn == nil and marks == 0, 'S ' .. order .. ': unset_sentiment_transform_fn (ours): written, no mark')
      inst:set_sentiment_transform_fn(noop)
      expect(inst._sv.sentiment_transform_fn == noop and marks == 1 and W.rec['V1379 set_sentiment_transform_fn'] == 1, 'S ' .. order .. ': set_sentiment_transform_fn (the twin over stock): marks')
      -- off -> all five
      boot({ other_mod = true, order = order, setup = sm_setup, twin_parts = {} })
      C = W.mods[SM_KEY]
      expect(line('subject_no_stream: applied at the first game loop') and not line("over the other mod's fix (another bug") and ours(C.set_sentiment_transform_fn) and ours(C.add_subject),
             'S ' .. order .. ': the twin off -> all five: ' .. dump())
      -- another file of the other mod wraps the three: stands down
      boot({ other_mod = true, order = order, setup = sm_setup, twin_parts = { v1379('v9999_other.lua') } })
      expect(line('subject_no_stream: NOT applied at the first game loop (SubjectMatterComponent:') and not ours(W.mods[SM_KEY].add_subject), 'S ' .. order .. ': another file of the other mod: stands down: ' .. dump())
      boot({ other_mod = true, order = order, cfg = { [SM_CFG] = 0 }, setup = sm_setup, twin_parts = { v1379() } })
      expect(line('subject_no_stream: NOT applied (off') and not line('subject_no_stream: another mod is installed') and W.other_sm ~= nil and not ours(W.mods[SM_KEY].add_subject),
             'S ' .. order .. ': switch 0: not deferred, the twin stays: ' .. dump())
   end
   boot({ setup = sm_setup })
   expect(line('subject_no_stream: applied') and ours(W.mods[SM_KEY].set_sentiment_transform_fn), 'S no other mod: applied at required_loaded: ' .. dump())
end

-- I: ipf_lease_index ------------------------------------------------------------------------------------------------------
local IPF_FILE = 'stonehearth/components/pathfinder/ipf_search.lua'
local IPF_KEY, BFS_KEY = 'stonehearth.components.pathfinder.ipf_search', 'stonehearth.components.pathfinder.bfs_search'
local function ipf_setup(o)
   return function()
      local I = load_real(IPF_SRC, IPF_FILE)
      W.mods[IPF_KEY] = I
      W.mods[BFS_KEY] = { _add_ai_lease_listener = span('stonehearth/components/pathfinder/bfs_search.lua', 246, 261) }
      if o and o.moved then I[o.moved] = span(IPF_FILE, 300, 301) end
   end
end
local function v211(start_file)  -- (both lists): IpfSearch:_start_pathfinder pass-through + BfsSearch half; z28 (v410_wins)
   return function()             -- wraps _stop_pathfinder; the twin shadow sits in _on_leased_solution_ready
      local I, B = W.mods[IPF_KEY], W.mods[BFS_KEY]
      if not same_span(I._start_pathfinder, IPF_FILE, 109, 157) or not same_span(I._stop_pathfinder, IPF_FILE, 162, 172) then W.skipped.V211 = true; return end
      I._start_pathfinder = twin_fn(start_file or 'v211_leases.lua', 'V211 start', I._start_pathfinder)
      B._add_ai_lease_listener = twin_fn('v211_leases.lua', 'V211 bfs')
      I._stop_pathfinder = twin_fn('v410_wins.lua', 'z28 stop', I._stop_pathfinder)
      I._on_leased_solution_ready = twin_fn('v073_broker_shadow.lua', 'shadow ready')     -- (a recorder here)
      W.other_ipf = { bfs = B._add_ai_lease_listener, ready = I._on_leased_solution_ready }
   end
end
local IPF_CFG = 'mods.stonehearth_expanded_aifix.ipf_lease_index'
do   -- D.0 2026-12-12: ours covers the twin's BFS half and the twin and runs with the other mod in both orders
   local TOOK = "ipf_lease_index: the other mod loaded first: ours took IpfSearch:_start_pathfinder (v211_leases.lua), "
         .. "IpfSearch:_stop_pathfinder (v410_wins.lua), BfsSearch:_add_ai_lease_listener (v211_leases.lua) "
         .. "from its fix of this bug"
   for _, order in ipairs(ORDERS) do
      boot({ other_mod = true, order = order, setup = ipf_setup(), twin_parts = { v211() } })
      local I, B = W.mods[IPF_KEY], W.mods[BFS_KEY]
      expect(line('ipf_lease_index: applied') and ours(I._start_pathfinder) and ours(I._stop_pathfinder) and ours(B._add_ai_lease_listener)
             and line('ipf_lease_index: BfsSearch half on'), 'I ' .. order .. ': ours in all three slots: ' .. dump())
      if order == 'other_first' then
         expect(not W.skipped.V211 and line(TOOK) and I._on_leased_solution_ready == W.other_ipf.ready,
                'I other_first: ours took the slots from the twin / z28, the twin shadow stays in _on_leased_solution_ready: ' .. dump())
      else
         expect(W.skipped.V211 and not line('the other mod loaded first'),'I ours_first: the twin\'s check skips: ' .. dump())
      end
      expect(not line('ipf_lease_index: NOT applied') and not line('ipf_lease_index: WARNING'), 'I ' .. order .. ': no stand-down, no check: ' .. dump())
      -- another file of the other mod in _start_pathfinder (not of this bug): the other mod first, ours stays out of the whole fix
      boot({ other_mod = true, order = order, setup = ipf_setup(), twin_parts = { v211('v9999_other.lua') } })
      if order == 'other_first' then
         expect(line('ipf_lease_index: NOT applied (IpfSearch is not the stock one') and not ours(W.mods[IPF_KEY]._start_pathfinder),
                'I other_first: another file of the other mod in the slot: ours stays out: ' .. dump())
      else
         expect(line('ipf_lease_index: applied') and ours(W.mods[IPF_KEY]._start_pathfinder), 'I ours_first, another file of the other mod: ours applied first: ' .. dump())
      end
      boot({ other_mod = true, order = order, cfg = { [IPF_CFG] = 0 }, setup = ipf_setup(), twin_parts = { v211() } })
      expect(line('ipf_lease_index: NOT applied (switched off') and not W.skipped.V211 and not ours(W.mods[IPF_KEY]._start_pathfinder)
             and not ours(W.mods[BFS_KEY]._add_ai_lease_listener), 'I ' .. order .. ': switch 0: off, the twin stays: ' .. dump())
   end
   boot({ setup = ipf_setup() })
   local I, B = W.mods[IPF_KEY], W.mods[BFS_KEY]
   expect(line('ipf_lease_index: applied') and ours(I._start_pathfinder) and ours(I._stop_pathfinder) and ours(B._add_ai_lease_listener)
          and not line('ipf_lease_index: the other mod'),'I no other mod: applied at required_loaded, BfsSearch half too: ' .. dump())
   -- the BfsSearch half makes no listener (and verify mode makes it as stock)
   local made = 0
   radiant.events.listen = function() made = made + 1; return { destroy = noop } end
   local fake = setmetatable({ _lease_listeners = {}, _log = setmetatable({}, LOGGER_MT) }, { __index = B })
   B._add_ai_lease_listener(fake, { dst = { get_id = function() return 7 end } })
   expect(made == 0 and next(fake._lease_listeners) == nil, 'I: the BfsSearch half makes no listener')
   boot({ cfg = { ['mods.stonehearth_expanded_aifix.verify'] = true }, setup = ipf_setup() })
   B = W.mods[BFS_KEY]
   made = 0
   radiant.events.listen = function() made = made + 1; return { destroy = noop } end
   fake = setmetatable({ _lease_listeners = {}, _log = setmetatable({}, LOGGER_MT) }, { __index = B })
   B._add_ai_lease_listener(fake, { dst = { get_id = function() return 7 end } })
   expect(made == 1 and fake._lease_listeners[7] ~= nil and line('ipf_lease_index: BfsSearch half in verify mode'), 'I verify: the BfsSearch listener is made as stock: ' .. dump())
end

-- K: the kept rows still stand down with the other mod -----------------------------------------------------------------------------------
do
   boot({ other_mod = true, setup = noop })
   for _, n in ipairs({ 'task_wait_wake', 'task_listen_index', 'recipe_listen_one' }) do
      expect(line(n .. ': NOT applied (another mod is installed)'), 'K: ' .. n .. ' stands down with the other mod: ' .. dump())
   end
   expect(not line('ipf_lease_index: NOT applied (another mod is installed)'), 'K: ipf_lease_index no longer stands down for the other mod')
   expect(not line('tracker_loop: NOT applied (another mod is installed)'), 'K: tracker_loop without ACE: no stand-down for the other mod')
   boot({ other_mod = true, ace = true, setup = noop })
   expect(line('tracker_loop: NOT applied (another mod is installed)'), 'K: tracker_loop with ACE stands down with the other mod')
end

if fails > 0 then print(string.format('FAILED %d of %d checks', fails, checks)); os.exit(1) end
print(string.format('PASS (%d checks: pet_friend_scan take, path_tostring_cut / subject_no_stream at the first game loop, both orders, switches 0; ipf_lease_index take + BfsSearch half; the kept rows)', checks))
