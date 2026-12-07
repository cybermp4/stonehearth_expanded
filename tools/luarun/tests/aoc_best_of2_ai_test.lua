-- Offline test for aoc-best-of-2 in stonehearth_expanded_aifix (docs\aoc_best_of.md; the rule of 2026-12-05: a bug both
-- mods fix -> ours runs and AOC's twin is off, in either load order; AOC's fixes of other bugs keep running). Loads the
-- REAL aifix server file (as the baked stonehearth/stonehearth_expanded/aifix_server.lua) and the REAL stock pet_lib.lua,
-- buffs_component.lua, subject_matter_component.lua, find_path_to_reachable_entity.lua and ipf_search.lua on a fake world.
-- AOC is modelled by install stand-ins of our own (one-line functions in chunks named like AOC's patch files, nothing of
-- AOC's code): each checks its slot as AOC's install does (the stock span, docs\aoc_best_of.md) and installs or skips.
-- Both load orders: "ours first" (our radiant:required_loaded handler before AOC's install) and "AOC first".
--  P pet_friend_scan (take): ours runs in both orders; AOC first, ours takes the slot from V-1254 (only from that file,
--    only with pet_lib.lua's other two functions stock's); ours first, V-1254's check skips; the buffs class at the first
--    call accepts AOC's add_buff (V-240) / remove_buff (i1, z29, z45) and calls them, not another AOC file or an AOC
--    restore; switch 0 -> AOC's V-1254 stays
--  T path_tostring_cut (later): decided at the first game loop in both orders; V-784 in the slot -> ours stands down
--    naming its file, V-784 stays; V-784 off -> ours; another AOC file -> not stock; switch 0 -> no deferral
--  S subject_no_stream (later): V-1379 installs in both orders; ours then replaces only add_subject, clear_subjects,
--    clear_overrides, unset_sentiment_transform_fn, set_sentiment_transform_fn stays V-1379's (and still marks);
--    V-1379 off -> all five; another AOC file in activate -> stands down; switch 0
--  I ipf_lease_index (keep since aoc-best-of-3): with AOC ours stands down in both orders; V-211 / z28 / V-073 install;
--    the first-game-loop check names V-211 in IpfSearch:_start_pathfinder, else WARNING / another AOC patch; switch 0
--  K the kept rows (task_wait_wake, task_listen_index, recipe_listen_one, ipf_lease_index; tracker_loop with ACE) stand down
-- Usage: luarun.exe <lua dll> aoc_best_of2_ai_test.lua <aifix_server.lua> <stock pet_lib.lua> <stock buffs_component.lua>
--        <stock subject_matter_component.lua> <stock find_path_to_reachable_entity.lua> <stock ipf_search.lua> [mutation]
--   mutation (each must FAIL): later_now | apply_later | pet_take | pet_sibling | pf_writers | ptc_stand | sm_set |
--              sm_accept | ipf_keep | ipf_check | ipf_switch
local AI_PATH, PET_PATH, BUFFS_PATH, SM_PATH, FP_PATH, IPF_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = read(AI_PATH)
local PET_SRC, BUFFS_SRC, SM_SRC, FP_SRC, IPF_SRC = read(PET_PATH), read(BUFFS_PATH), read(SM_PATH), read(FP_PATH), read(IPF_PATH)
local MUTATIONS = {
   later_now = { "   radiant.on_game_loop_once('stonehearth_expanded_aifix ' .. name .. ' (after AOC)', function()", "   (function(f) f() end)(function()" },
   apply_later = { 'elseif err == AOCP.LATER then', 'elseif false then' },
   pet_take = { "took = AOCP.file('pet_friend_scan', stock)", 'took = nil' },
   pet_sibling = { "if not took or not same_span(pet_lib.get_talk_to_friend_weight, PF_PET_LIB_FILE, 56, 63)", 'if not took' },
   pf_writers = { "remove_buff = { 'invisible_wins.lua', 'v410_wins.lua', 'v530_wins.lua' }", 'remove_buff = {}' },
   ptc_stand = { "local held = after_aoc and okl and type(FPTRE) == 'table' and AOCP.file('path_tostring_cut', FPTRE.start_thinking)", 'local held = false' },
   sm_set = { 'if not v1379.set_sentiment_transform_fn then', 'if true then' },
   sm_accept = { "if after_aoc and SM_V1379[name] and AOCP.file('subject_no_stream', fn) then", 'if false then' },
   ipf_keep = { "   local aoc_early = AOCP.early('ipf_lease_index')", '   local aoc_early = nil' },
   ipf_check = { "radiant.on_game_loop_once('stonehearth_expanded_aifix aoc check', AOCP.check)", "radiant.on_game_loop_once('stonehearth_expanded_aifix aoc check', function() end)" },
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

-- stand-ins: a function at a given span of a file; AOC's functions (record their calls; pass-through when given old)
local W
local function span(file, first, last)
   return assert(loadstring(string.rep('\n', first - 1) .. 'return function(...)' .. string.rep('\n', last - first) .. ' end', '@' .. file))()
end
local function aoc_fn(file, tag, old)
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
   _G.aoc = opts.aoc and {} or nil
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

-- one boot: our file loads, then radiant:required_loaded with AOC's install before or after ours, then the first game loop
local function boot(opts)
   world(opts)
   opts.setup()
   assert(loadstring(SRC, OURS))()
   local function aoc_install() if opts.aoc then for _, f in ipairs(opts.aoc_parts or {}) do f() end end end
   if opts.order == 'aoc_first' then aoc_install() end
   fire('radiant:required_loaded')
   if opts.order ~= 'aoc_first' then aoc_install() end
   W.loops = #W.loop
   for _, l in ipairs(W.loop) do l.fn() end
end
local ORDERS = { 'ours_first', 'aoc_first' }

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
local function v1254()          -- V-1254 (ACE games): replaces the stock get_friends_nearby, checked by its span
   local P = W.mods['stonehearth.ai.lib.pet_lib']
   if same_span(P.get_friends_nearby, PET_FILE, 4, 54) then P.get_friends_nearby = aoc_fn('v1254_petfriends.lua', 'V1254'); W.aoc_pet = P.get_friends_nearby
   else W.skipped.V1254 = true end
end
local function buffs_aoc(add_file, remove_file, restore_file)
   return function()
      local BC = W.mods['stonehearth.components.buffs.buffs_component']
      if add_file then BC.add_buff = aoc_fn(add_file, 'add ' .. add_file) end
      if remove_file then BC.remove_buff = aoc_fn(remove_file, 'remove ' .. remove_file) end
      if restore_file then BC.restore = aoc_fn(restore_file, 'restore ' .. restore_file) end
   end
end
local PET_CFG = 'mods.stonehearth_expanded_aifix.pet_friend_scan'
local function pet_call(busy)
   local pet = { add_component = function() return { get_world_location = function() return nil end } end, get_id = function() return 1 end }
   return W.mods['stonehearth.ai.lib.pet_lib'].get_friends_nearby(pet, 10, busy)
end
do
   for _, order in ipairs(ORDERS) do
      -- an ACE game with AOC: V-1254, V-240's add_buff, z29's remove_buff
      boot({ aoc = true, ace = true, order = order, setup = pet_setup({ ace = true }),
             aoc_parts = { v1254, buffs_aoc('v240_buffs.lua', 'v410_wins.lua') } })
      local P = W.mods['stonehearth.ai.lib.pet_lib']
      expect(line('pet_friend_scan: applied') and ours(P.get_friends_nearby), 'P ' .. order .. ': ours holds get_friends_nearby: ' .. dump())
      if order == 'ours_first' then
         expect(W.skipped.V1254 and W.aoc_pet == nil, 'P ours_first: V-1254\'s span check skips its install')
         expect(not line('ours took'), 'P ours_first: nothing taken')
      else
         expect(line("pet_friend_scan: AOC loaded first: ours took pet_lib.get_friends_nearby from AOC's V-1254 (aoc/patches/v1254_petfriends.lua)"),
                'P aoc_first: ours took the slot from V-1254: ' .. dump())
      end
      local n0 = W.rec.V1254 or 0
      pet_call(false)
      expect((W.rec.V1254 or 0) == n0, 'P ' .. order .. ': a call does not reach V-1254')
      expect(line("pet_friend_scan: patched code is running (buffs class wrapped: add_buff, remove_buff, __user_destroy, restore; over AOC's add_buff v240_buffs.lua, remove_buff v410_wins.lua (other bugs))"),
             'P ' .. order .. ': the buffs class is wrapped over AOC\'s V-240 / z29: ' .. dump())
      local BC = W.mods['stonehearth.components.buffs.buffs_component']
      expect(ours(BC.add_buff) and ours(BC.remove_buff), 'P ' .. order .. ': ours wraps add_buff / remove_buff')
      BC.remove_buff({}, 'some:buff'); BC.add_buff({}, 'stonehearth:buffs:hidden:suspended')
      expect(W.rec['remove v410_wins.lua'] == 1 and W.rec['add v240_buffs.lua'] == 1, 'P ' .. order .. ': AOC\'s z29 / V-240 still run (called through ours)')
      if order == 'aoc_first' then
         pet_call(true)                -- check_if_busy (no caller passes it): the function ours took
         expect((W.rec.V1254 or 0) == n0 + 1, 'P aoc_first: check_if_busy goes to the function ours took')
      end
      -- without ACE (V-1254 is not in AOC's VANILLA list): ours; i1 / z45 remove_buff accepted
      for _, rf in ipairs({ 'invisible_wins.lua', 'v530_wins.lua' }) do
         boot({ aoc = true, order = order, setup = pet_setup({}), aoc_parts = { buffs_aoc(nil, rf) } })
         pet_call(false)
         expect(line('pet_friend_scan: applied') and line("over AOC's remove_buff " .. rf), 'P ' .. order .. ', no ACE: ours, over AOC\'s ' .. rf .. ': ' .. dump())
      end
      -- another AOC file in remove_buff, or AOC's function in restore: stands down at the first call (the slot's function then)
      for _, c in ipairs({ { nil, 'v9999_other.lua' }, { nil, nil, 'v410_wins.lua' } }) do
         boot({ aoc = true, ace = true, order = order, setup = pet_setup({ ace = true }), aoc_parts = { v1254, buffs_aoc(c[1], c[2], c[3]) } })
         pet_call(false)
         expect(line("pet_friend_scan: stood down (BuffsComponent add_buff / remove_buff / destroy / restore are not stock's"),
                'P ' .. order .. ': ' .. tostring(c[2] or c[3]) .. ' in the buffs class: stood down: ' .. dump())
      end
      -- switch 0: ours not applied, AOC's V-1254 stays (installs in both orders)
      boot({ aoc = true, ace = true, order = order, cfg = { [PET_CFG] = 0 }, setup = pet_setup({ ace = true }), aoc_parts = { v1254 } })
      P = W.mods['stonehearth.ai.lib.pet_lib']
      expect(line('pet_friend_scan: NOT applied (off') and P.get_friends_nearby == W.aoc_pet and W.aoc_pet ~= nil, 'P ' .. order .. ': switch 0 -> AOC\'s V-1254 stays: ' .. dump())
   end
   -- AOC first, but pet_lib.lua's other functions are not stock's, or another AOC file holds the slot: ours stands down
   for _, moved in ipairs({ 'get_talk_to_friend_weight', 'is_owner' }) do
      boot({ aoc = true, ace = true, order = 'aoc_first', setup = pet_setup({ ace = true, moved = moved }), aoc_parts = { v1254 } })
      local P = W.mods['stonehearth.ai.lib.pet_lib']
      expect(line("pet_friend_scan: NOT applied (pet_lib.get_friends_nearby is not the stock one (AOC's V-1254 holds it, but pet_lib.lua is not the stock file))")
             and P.get_friends_nearby == W.aoc_pet, 'P aoc_first, ' .. moved .. ' moved: ours stands down, V-1254 stays: ' .. dump())
   end
   boot({ aoc = true, ace = true, order = 'aoc_first', setup = pet_setup({ ace = true }),
          aoc_parts = { function() W.mods['stonehearth.ai.lib.pet_lib'].get_friends_nearby = aoc_fn('v9999_other.lua') end } })
   expect(line('pet_friend_scan: NOT applied (pet_lib.get_friends_nearby is not the stock one)'), 'P: another AOC file in the slot: not taken: ' .. dump())
   -- no AOC: as before
   boot({ setup = pet_setup({}) })
   pet_call(false)
   expect(line('pet_friend_scan: applied') and line('pet_friend_scan: patched code is running (buffs class wrapped: add_buff, remove_buff, destroy, restore)'), 'P no AOC: applied: ' .. dump())
end

-- T: path_tostring_cut ----------------------------------------------------------------------------------------------------
local FP_FILE = 'stonehearth/ai/actions/find_path_to_reachable_entity.lua'
local function fp_setup() W.mods[key_of(FP_FILE)] = load_real(FP_SRC, FP_FILE) end
local function v784()           -- V-784's replica (with its V-1141 part), checked by the stock span
   local F = W.mods[key_of(FP_FILE)]
   if same_span(F.start_thinking, FP_FILE, 20, 85) then F.start_thinking = aoc_fn('v784_reachbackoff.lua', 'V784'); W.aoc_fp = F.start_thinking
   else W.skipped.V784 = true end
end
local PTC_CFG = 'mods.stonehearth_expanded_aifix.path_tostring_cut'
do
   for _, order in ipairs(ORDERS) do
      boot({ aoc = true, order = order, setup = fp_setup, aoc_parts = { v784 } })
      local F = W.mods[key_of(FP_FILE)]
      expect(line("path_tostring_cut: AOC is installed: decided at the first game loop, after AOC's install"), 'T ' .. order .. ': decided at the first game loop: ' .. dump())
      expect(not W.skipped.V784 and F.start_thinking == W.aoc_fp and W.aoc_fp ~= nil, 'T ' .. order .. ': V-784 installed (its other fixes kept)')
      expect(line("path_tostring_cut: NOT applied at the first game loop (AOC's V-784 holds FindPathToReachableEntity:start_thinking (aoc/patches/v784_reachbackoff.lua): its V-1141 part makes the same cut and stays"),
             'T ' .. order .. ': ours stands down naming V-784\'s file: ' .. dump())
      boot({ aoc = true, order = order, setup = fp_setup, aoc_parts = {} })       -- V-784 off (its switch) or skipped
      expect(line('path_tostring_cut: applied at the first game loop') and ours(W.mods[key_of(FP_FILE)].start_thinking), 'T ' .. order .. ': V-784 off -> ours: ' .. dump())
      boot({ aoc = true, order = order, setup = fp_setup, aoc_parts = { function() W.mods[key_of(FP_FILE)].start_thinking = aoc_fn('v9999_other.lua') end } })
      expect(line('path_tostring_cut: NOT applied at the first game loop (FindPathToReachableEntity is not the stock one'), 'T ' .. order .. ': another AOC file: not stock: ' .. dump())
      boot({ aoc = true, order = order, cfg = { [PTC_CFG] = 0 }, setup = fp_setup, aoc_parts = { v784 } })
      expect(line('path_tostring_cut: NOT applied (off') and not line('path_tostring_cut: AOC is installed') and W.mods[key_of(FP_FILE)].start_thinking == W.aoc_fp,
             'T ' .. order .. ': switch 0: not deferred, V-784 stays: ' .. dump())
   end
   boot({ setup = fp_setup })
   expect(line('path_tostring_cut: applied') and ours(W.mods[key_of(FP_FILE)].start_thinking), 'T no AOC: applied at required_loaded: ' .. dump())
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
local function v1379(file)      -- V-1379 (both lists): pins stock bodies (add_subject, clear_subjects, ...), wraps three
   return function()
      local C = W.mods[SM_KEY]
      for _, n in ipairs({ 'add_subject', 'clear_subjects', 'activate', '_start_new_subject', 'set_sentiment_transform_fn' }) do
         if src_of(C[n]) ~= '@' .. SM_FILE then W.skipped.V1379 = true; return end
      end
      rawset(C, '_aoc_v1379', true)
      for _, n in ipairs(SM_V1379) do C[n] = aoc_fn(file or 'v1379_subjects.lua', 'V1379 ' .. n, C[n]) end
      W.aoc_sm = {}
      for _, n in ipairs(SM_V1379) do W.aoc_sm[n] = C[n] end
   end
end
local SM_CFG = 'mods.stonehearth_expanded_aifix.subject_no_stream'
do
   for _, order in ipairs(ORDERS) do
      boot({ aoc = true, order = order, setup = sm_setup, aoc_parts = { v1379() } })
      local C = W.mods[SM_KEY]
      expect(line("subject_no_stream: AOC is installed: decided at the first game loop, after AOC's install"), 'S ' .. order .. ': decided at the first game loop: ' .. dump())
      expect(not W.skipped.V1379 and W.aoc_sm ~= nil, 'S ' .. order .. ': V-1379 installed (another bug kept)')
      expect(line('subject_no_stream: applied at the first game loop') and line("subject_no_stream: over AOC's V-1379"), 'S ' .. order .. ': ours applied over V-1379: ' .. dump())
      for _, n in ipairs(SM_OURS) do expect(ours(C[n]), 'S ' .. order .. ': ours replaced ' .. n) end
      for _, n in ipairs(SM_V1379) do expect(W.aoc_sm and C[n] == W.aoc_sm[n], 'S ' .. order .. ': ' .. n .. ' stays V-1379\'s') end
      -- unset (ours) writes without a mark; set (V-1379's over stock's) still marks
      local marks = 0
      local inst = setmetatable({ _sv = { table = {}, sentiment_transform_fn = 1 }, __saved_variables = { mark_changed = function() marks = marks + 1 end } }, C)
      inst:unset_sentiment_transform_fn()
      expect(inst._sv.sentiment_transform_fn == nil and marks == 0, 'S ' .. order .. ': unset_sentiment_transform_fn (ours): written, no mark')
      inst:set_sentiment_transform_fn(noop)
      expect(inst._sv.sentiment_transform_fn == noop and marks == 1 and W.rec['V1379 set_sentiment_transform_fn'] == 1, 'S ' .. order .. ': set_sentiment_transform_fn (V-1379 over stock): marks')
      -- V-1379 off -> all five
      boot({ aoc = true, order = order, setup = sm_setup, aoc_parts = {} })
      C = W.mods[SM_KEY]
      expect(line('subject_no_stream: applied at the first game loop') and not line("over AOC's V-1379") and ours(C.set_sentiment_transform_fn) and ours(C.add_subject),
             'S ' .. order .. ': V-1379 off -> all five: ' .. dump())
      -- another AOC file wraps the three: stands down
      boot({ aoc = true, order = order, setup = sm_setup, aoc_parts = { v1379('v9999_other.lua') } })
      expect(line('subject_no_stream: NOT applied at the first game loop (SubjectMatterComponent:') and not ours(W.mods[SM_KEY].add_subject), 'S ' .. order .. ': another AOC file: stands down: ' .. dump())
      boot({ aoc = true, order = order, cfg = { [SM_CFG] = 0 }, setup = sm_setup, aoc_parts = { v1379() } })
      expect(line('subject_no_stream: NOT applied (off') and not line('subject_no_stream: AOC is installed') and W.aoc_sm ~= nil and not ours(W.mods[SM_KEY].add_subject),
             'S ' .. order .. ': switch 0: not deferred, V-1379 stays: ' .. dump())
   end
   boot({ setup = sm_setup })
   expect(line('subject_no_stream: applied') and ours(W.mods[SM_KEY].set_sentiment_transform_fn), 'S no AOC: applied at required_loaded: ' .. dump())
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
local function v211(start_file)  -- V-211 (both lists): IpfSearch:_start_pathfinder pass-through + BfsSearch half; z28 (v410_wins)
   return function()             -- wraps _stop_pathfinder; the V-073 shadow sits in _on_leased_solution_ready
      local I, B = W.mods[IPF_KEY], W.mods[BFS_KEY]
      if not same_span(I._start_pathfinder, IPF_FILE, 109, 157) or not same_span(I._stop_pathfinder, IPF_FILE, 162, 172) then W.skipped.V211 = true; return end
      I._start_pathfinder = aoc_fn(start_file or 'v211_leases.lua', 'V211 start', I._start_pathfinder)
      B._add_ai_lease_listener = aoc_fn('v211_leases.lua', 'V211 bfs')
      I._stop_pathfinder = aoc_fn('v410_wins.lua', 'z28 stop', I._stop_pathfinder)
      I._on_leased_solution_ready = aoc_fn('v073_broker_shadow.lua', 'shadow ready')     -- (a recorder here)
      W.aoc_ipf = { bfs = B._add_ai_lease_listener, ready = I._on_leased_solution_ready }
   end
end
local IPF_CFG = 'mods.stonehearth_expanded_aifix.ipf_lease_index'
do   -- aoc-best-of-3: AOC kept (V-211 removes the listeners outright and covers BfsSearch too); ours stands down in both orders
   local HOLDS = "ipf_lease_index: AOC's V-211 fix holds IpfSearch:_start_pathfinder (aoc/patches/v211_leases.lua)"
   for _, order in ipairs(ORDERS) do
      boot({ aoc = true, order = order, setup = ipf_setup(), aoc_parts = { v211() } })
      local I, B = W.mods[IPF_KEY], W.mods[BFS_KEY]
      expect(line('ipf_lease_index: NOT applied (AOC is installed)') and not line('ipf_lease_index: applied'), 'I ' .. order .. ': stands down for AOC: ' .. dump())
      expect(not W.skipped.V211 and W.aoc_ipf ~= nil and B._add_ai_lease_listener == W.aoc_ipf.bfs and I._on_leased_solution_ready == W.aoc_ipf.ready
             and not ours(I._start_pathfinder) and not ours(I._stop_pathfinder), 'I ' .. order .. ': V-211 (both halves), z28 and the V-073 shadow installed, ours in no slot')
      expect(line(HOLDS), 'I ' .. order .. ': the first-game-loop check names V-211: ' .. dump())
      -- V-211 off: ours still stands down (AOC installed); the check warns
      boot({ aoc = true, order = order, setup = ipf_setup(), aoc_parts = {} })
      expect(line('ipf_lease_index: NOT applied (AOC is installed)') and line("ipf_lease_index: WARNING: AOC's V-211 fix does not hold IpfSearch:_start_pathfinder"),
             'I ' .. order .. ': V-211 off: stands down, the check warns: ' .. dump())
      boot({ aoc = true, order = order, setup = ipf_setup(), aoc_parts = { v211('v9999_other.lua') } })
      expect(line('ipf_lease_index: IpfSearch:_start_pathfinder is held by another AOC patch (aoc/patches/v9999_other.lua'),
             'I ' .. order .. ': another AOC file: the check names it: ' .. dump())
      boot({ aoc = true, order = order, cfg = { [IPF_CFG] = 0 }, setup = ipf_setup(), aoc_parts = { v211() } })
      expect(line('ipf_lease_index: NOT applied (switched off') and not line('ipf_lease_index: AOC') and not W.skipped.V211 and not ours(W.mods[IPF_KEY]._start_pathfinder),
             'I ' .. order .. ': switch 0: off, nothing for the check, V-211 stays: ' .. dump())
   end
   boot({ setup = ipf_setup() })
   local I = W.mods[IPF_KEY]
   expect(line('ipf_lease_index: applied') and ours(I._start_pathfinder) and ours(I._stop_pathfinder) and not line('ipf_lease_index: AOC'),
          'I no AOC: applied at required_loaded: ' .. dump())
end

-- K: the kept rows still stand down with AOC -----------------------------------------------------------------------------------
do
   boot({ aoc = true, setup = noop })
   for _, n in ipairs({ 'task_wait_wake', 'task_listen_index', 'recipe_listen_one', 'ipf_lease_index' }) do
      expect(line(n .. ': NOT applied (AOC is installed)'), 'K: ' .. n .. ' stands down with AOC: ' .. dump())
   end
   expect(not line('tracker_loop: NOT applied (AOC is installed)'), 'K: tracker_loop without ACE: no stand-down for AOC')
   boot({ aoc = true, ace = true, setup = noop })
   expect(line('tracker_loop: NOT applied (AOC is installed)'), 'K: tracker_loop with ACE stands down with AOC')
end

if fails > 0 then print(string.format('FAILED %d of %d checks', fails, checks)); os.exit(1) end
print(string.format('PASS (%d checks: pet_friend_scan take, path_tostring_cut / subject_no_stream at the first game loop, both orders, switches 0; ipf_lease_index and the other kept rows)', checks))
