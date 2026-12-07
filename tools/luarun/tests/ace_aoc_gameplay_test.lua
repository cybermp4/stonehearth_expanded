-- Offline test for stonehearth_expanded_ace PATCH 206-210, 212 and 213: our own fixes of ACE gameplay bugs that AOC
-- also fixes (docs\aoc_gameplay_fixes_ace.md; written from the ACE files only, no AOC code). The real Workshop ACE files
-- are loaded under their real names, so the span checks see the real code. Each case runs ACE's code (switch 0) and the
-- patched code (default) on the same mocks; a changed ACE file (every line one lower) must stand the fix down; stand-ins
-- for AOC's fixes of the same bugs (our own one-line wrappers, in chunks named like AOC's files) check the pairing.
--  206 level_titles_event     ACE's real level_up, StatisticsComponent and TitlesComponent._on_stat_changed: ACE gives no
--                             total-level title; fixed: one stat_changed per level-up, the titles of the level reached;
--                             AOC's V-1375 in the slot: ours takes it (the stand-in is not called)
--  207 consumable_ready_check ACE's real UseEquippedConsumable (ready, then run): healed in between / another item in the
--                             slot: ACE uses it, fixed not (no clear_think_output while running); still needed: used, in
--                             PATCH 46's order (ACE's with 46 off); AOC's V-1486 over ours: back at the first game loop;
--                             AOC's V-1486 + V-608 first: ours takes the slot; with 46 off: stands down; a newer ACE:
--                             refuses; AOC's V-608 alone: ours goes around it
--  208 errand_valid_window    ACE's real _is_errand_valid on a game-millisecond clock: ACE's 20 ms window never hits;
--                             fixed: 20 game seconds, an item stored / a filter changed / an item gone inside the window:
--                             as ACE; AOC's V-1104 in the slot: ours takes it
--  209 npc_entity_gear        ACE's real create_citizens with Thorulf's and Karuna's real entity files: ACE: unarmed;
--                             fixed: their gear; tuning / spawn equipment / not from a population / two candidates / a
--                             filled slot: left alone; AOC's V-665 in the slot: ours takes it
--  210 shop_alias_targets     ACE's real shop matcher via PATCH 2, canonical paths from the real stock and ACE manifests:
--                             every alias of the list is unregistered and every target registered; ACE / switch 0: no
--                             match; fixed: matched; an alias that resolves stays out; PATCH 2 off: not applied; AOC
--                             installed: stands down for AOC's V-648
--  212 host_only_settings     ACE's real get_client_gameplay_setting and settings call handler, the host-only list from
--                             ACE's real gameplay_settings.json: a guest reads the host's host-only values, an NPC
--                             faction ACE's default, other settings its own; a guest's limit_network_data change ignored
--  213 title_criteria_sender  ACE's real handler + TitlesComponent:_select_new_title, three kingdoms: ACE re-selects all;
--                             fixed: the sender's and the NPC's, not the other player's; a new title / no handler: ACE's
-- Also: the file compiles with >= 10 free main-chunk locals; the seven fixes are in LATE_FIXES, APPLY and ORDER.
-- Usage: luarun.exe <lua dll> ace_aoc_gameplay_test.lua <stock stonehearth dir> <ACE stonehearth_ace dir>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = levelsend | levelslot | swapcheck | recheck | aocloop | windowsec | insidecheck | onecand | slotfilled |
--              tuningskip | aliashook | aliasarm | aliastarget | hostread | guestlimit | npcdefault | sendernil |
--              npccheck  (each must FAIL)
local K, A, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s and not MOD_SRC:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
local MUTATIONS = {
   levelsend = { "         stats:_trigger_on_changed('totals', 'levels', total)\n", '' },
   levelslot = { "ace_level_up = okm and type(ACEJ) == 'table' and rawget(ACEJ, 'level_up') or nil", 'ace_level_up = ace_level_up' },
   swapcheck = { 'if readied ~= nil and (not readied:is_valid() or readied:get_id() ~= item:get_id()) then', 'if false then' },
   recheck = { '      if ok and not still then\n         return \'not_needed\'', '      if false then\n         return \'not_needed\'' },
   aocloop = { "if UEC.run ~= ours and aoc_holds(UEC.run, 'v1486_potioncheck.lua') then", 'if false then' },
   windowsec = { 'local window_ms = window_s * 1000', 'local window_ms = window_s' },
   insidecheck = { "         if main_item and main_item:is_valid() and storage and storage:is_valid()\n               and fast_call_filter_fn(ai_service, self._is_restockable_predicate, main_item)\n",
                   "         if main_item and main_item:is_valid() and storage and storage:is_valid()\n" },
   onecand = { 'uri = #entry == 1 and entry[1] or nil', 'uri = entry[1]' },
   slotfilled = { 'if equipment:get_item_in_slot(slot) then', 'if false then' },
   tuningskip = { 'info.from_population ~= nil and info.tuning == nil and info.equipment == nil', 'info.from_population ~= nil' },
   aliashook = { 'local alias_target = item_path == nil and stonehearth_expanded_ace._shop_alias_targets', 'local alias_target = nil' },
   aliasarm = { 'if oka and from == nil and okt and to ~= nil then', 'if true then' },
   aliastarget = { "['stonehearth:fox_jerky'] = 'stonehearth:red_fox_jerky',", "['stonehearth:fox_jerky'] = 'stonehearth:fox_jerky_red',"},
   hostread = { 'return ace_get(self, host, mod, field, default)', 'return ace_get(self, player_id, mod, field, default)' },
   guestlimit = { 'if host and not (session and session.player_id == host) then', 'if false then' },
   npcdefault = { 'if host and player_id ~= host and self:get_client_state(player_id) ~= nil then', 'if host and player_id ~= host then' },
   sendernil = { 'sender = session and session.player_id or nil', 'sender = nil' },
   npccheck = { 'if okn and npc == false then', 'if true then' },
}
if MUTATION then
   local m = MUTATIONS[MUTATION]
   if not m then error('unknown mutation ' .. tostring(MUTATION)) end
   mutate(m[1], m[2])
end
-- the fixes' functions also from LATE_FIXES (test-only line; the file is not changed)
do
   local hook = 'stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)\n'
   local s, e = MOD_SRC:find(hook, 1, true)
   assert(s, 'the _fixes line of the mod file was not found')
   MOD_SRC = MOD_SRC:sub(1, e) .. 'stonehearth_expanded_ace._late_test = LATE_FIXES\n' .. MOD_SRC:sub(e + 1)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails, passes = 0, 0
local function expect(c, m)
   if c then passes = passes + 1; print('PASS: ' .. (m:match('^[^\n]*'))) else fails = fails + 1; print('FAIL: ' .. m) end
end

-- a small JSON reader for the real data files (objects, arrays, strings, numbers, true / false / null)
local function json_decode(s)
   local pos = 1
   local function ws() pos = s:find('[^ \t\r\n]', pos) or #s + 1 end
   local function str()
      local out, i = {}, pos + 1
      while true do
         local c = s:sub(i, i)
         assert(c ~= '', 'json: open string')
         if c == '"' then pos = i + 1; return table.concat(out) end
         if c == '\\' then
            local nx = s:sub(i + 1, i + 1)
            if nx == 'u' then out[#out + 1] = '?'; i = i + 6
            else out[#out + 1] = ({ n = '\n', t = '\t', r = '\r', b = '\b', f = '\f' })[nx] or nx; i = i + 2 end
         else
            out[#out + 1] = c
            i = i + 1
         end
      end
   end
   local value
   value = function()
      ws()
      local c = s:sub(pos, pos)
      if c == '{' or c == '[' then
         local t, obj = {}, c == '{'
         pos = pos + 1
         ws()
         if s:sub(pos, pos) == (obj and '}' or ']') then pos = pos + 1; return t end
         while true do
            if obj then
               ws()
               local k = str()
               ws()
               assert(s:sub(pos, pos) == ':', 'json: : expected at ' .. pos)
               pos = pos + 1
               t[k] = value()
            else
               t[#t + 1] = value()
            end
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == (obj and '}' or ']') then return t end
            assert(d == ',', 'json: , expected at ' .. pos)
         end
      elseif c == '"' then
         return str()
      elseif s:find('^true', pos) then pos = pos + 4; return true
      elseif s:find('^false', pos) then pos = pos + 5; return false
      elseif s:find('^null', pos) then pos = pos + 4; return nil
      end
      local num = assert(s:match('^-?[%d%.eE+-]+', pos), 'json: value expected at ' .. pos)
      pos = pos + #num
      return tonumber(num)
   end
   return value()
end
local function deep_merge(into, from)
   for k, v in pairs(from) do
      if type(v) == 'table' and type(into[k]) == 'table' then deep_merge(into[k], v) else into[k] = v end
   end
   return into
end
-- stonehearth's constants with ACE's mixinto on top (as the game merges them)
local CONSTANTS = deep_merge(json_decode(read(K .. '/data/constants.json')).constants, json_decode(read(A .. '/data/constants.json')).constants or {})
local ACE_VERSION = json_decode(read(A .. '/version.json')).version

local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then cls.__init(o, ...) end; return o end })
end
local function nop_logger()
   return setmetatable({}, { __index = function(t, k)
      if k == 'set_entity' or k == 'set_prefix' then return function(self) return self end end
      if k == 'is_enabled' then return function() return false end end
      return function() end
   end })
end
local function mixin(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end   -- radiant.mixin
local function noop() end
local function datastore() return { mark_changed = noop } end
local W

local function ent(name, extra)
   local e = extra or {}
   e._name = name
   W.n = W.n + 1
   e._id = e._id or (1000 + W.n)
   if e._valid == nil then e._valid = true end
   e._comps = e._comps or {}
   function e:get_id() return self._id end
   function e:is_valid() return self._valid end
   function e:get_component(n) return self._comps[n] end
   function e:add_component(n)
      if not self._comps[n] and W.make_component then self._comps[n] = W.make_component(self, n) end
      return self._comps[n]
   end
   function e:get_uri() return self._uri or ('test:' .. self._name) end
   function e:get_player_id() return self._player or 'player_1' end
   return e
end
local function world(config)
   W = { log = {}, modules = {}, config = config or {}, n = 0, listeners = {}, events = {}, async = {}, loop = {}, aoc_calls = 0 }
   _G.stonehearth_expanded_ace, _G.aoc, _G.stonehearth_ace = nil, nil, nil
   _G.class = class
   local rng = { get_int = function(_, a) return a end, get_real = function(_, a) return a end }
   _G._radiant = { om = { Entity = 'Entity' }, csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end, Cube3 = {}, Region3 = function() return {} end, Color4 = {} },
                   math = { get_default_rng = function() return rng end },
                   sim = { topology = { are_connected = function() return true end }, get_host_player_id = function() return W.host or 'player_1' end } }
   local REQ = { ['stonehearth.constants'] = CONSTANTS }
   local function host_require(name)
      local m = REQ[name]
      if m == nil then m = W.modules[name] end
      return m
   end
   local function listen(obj, ev, a, b)
      local l = { obj = obj, ev = ev, alive = true }
      if b then l.fn = function(...) return b(a, ...) end else l.fn = a end
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.alive = false end }
   end
   _G.radiant = {
      class = class, mixin = mixin, is_server = true,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = nop_logger },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               is_number = function(v) return type(v) == 'number' end, merge_into_table = deep_merge },
      shallow_copy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end; return c end,
      get_realtime = function() return 0 end,
      bind = function(obj, name) return function(...) return obj[name](obj, ...) end end,
      events = { listen = listen, listen_once = listen,
                 trigger = function(obj, ev, ...)
                    W.events[#W.events + 1] = ev
                    for _, l in ipairs(W.listeners) do if l.alive and l.obj == obj and l.ev == ev then l.fn(...) end end
                 end,
                 trigger_async = function(obj, ev, args) W.async[#W.async + 1] = { obj = obj, ev = ev, args = args } end },
      on_game_loop_once = function(_, fn) W.loop[#W.loop + 1] = fn; return { destroy = noop } end,
      set_realtime_timer = function() return { destroy = noop } end,
      gamestate = { now = function() return W.ms or 0 end },
      terrain = { is_supported = function() return true end },
      resources = {
         load_json = function(p)
            if p == 'stonehearth_ace/version.json' then return { version = W.ace_version or ACE_VERSION } end
            if W.json and W.json[p] ~= nil then return W.json[p] end
            return nil
         end,
         convert_to_canonical_path = function(p) if W.convert then return W.convert(p) end return p end,
      },
      entities = {
         get_player_id = function(e) return e:get_player_id() end,
         exists = function(e) return e ~= nil and e:is_valid() end,
         exists_in_world = function(e) return e ~= nil and e:is_valid() end,
         get_world_location = function() return nil end,
         destroy_entity = function(e) e._valid = false end,
         get_item_quality = function() return 1 end,
         get_display_name = function(e) return e._name end,
         get_custom_name = function(e) return e._name end,
         get_custom_data = function() return {} end,
         add_thought = noop,
         set_property_value = noop,
         get_component_data = function(e, key)
            local uri = type(e) == 'string' and e or e:get_uri()
            local d = W.entity_data and W.entity_data[uri]
            return d and d[key]
         end,
      },
      mods = { require = host_require, load_script = function(p) return W.modules[p] end },
   }
   _G.stonehearth = { constants = CONSTANTS, ai = { fast_call_filter_fn = function(_, fn, e) return fn(e) end } }
   _G.require = function(s)                                           -- radiant/lib/env.lua:45-74
      local info = debug.getinfo(2, 'S')
      local modname = info and type(info.source) == 'string' and info.source:match('^@([^/\\]*)')
      local m = modname and host_require(modname .. '.' .. s)
      if m == nil then m = host_require(s) end
      if m == nil then m = host_require('radiant.lib.' .. s) end
      return m
   end
end
local function load(path, name, src) return assert(loadstring(src or read(path), '@' .. name))() end
local function shifted(path) return '\n' .. read(path) end
-- a stand-in for a function of AOC's (our own line, not AOC's code), defined in a chunk named like AOC's file: what the
-- slot checks read. It counts its calls and calls `inner` as a wrapper would.
local function aoc_standin(file, inner)
   local make = assert(loadstring('local inner, W = ...\nreturn function(...) W.aoc_calls = W.aoc_calls + 1; return inner(...) end', '@aoc/patches/' .. file))
   return make(inner or noop, W)
end
local function load_mod()
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_server.lua'))()
   return stonehearth_expanded_ace
end
local function apply_fixes(names)                                    -- load the mod once, run these fixes in order: their statuses
   local m = load_mod()
   local st = {}
   for i, name in ipairs(names) do
      local fn = m._late_test[name] or m._fixes[name]
      assert(type(fn) == 'function', 'no fix ' .. name)
      st[i] = fn()
   end
   return unpack(st, 1, #names)
end
local function apply_fix(name) return (apply_fixes({ name })) end
local function off(key, more)
   local c = { ['mods.stonehearth.stonehearth_expanded_' .. key] = 0 }
   for _, k in ipairs(more or {}) do c['mods.stonehearth.stonehearth_expanded_' .. k] = 0 end
   return c
end
local function is_off(status) return type(status) == 'string' and status:find('off', 1, true) == 1 end
local function stood_down(status) return type(status) == 'string' and status:find(' not the ', 1, true) ~= nil end
local function logs() return table.concat(W.log, ' / ') end
local function has_log(text) return logs():find(text, 1, true) ~= nil end

-- the file compiles: Lua 5.1 allows a function (the main chunk too) at most 200 local variables -----------------------------
do
   local fn, err = loadstring(MOD_SRC, '=mod')
   local free = 0
   if fn then
      local body = MOD_SRC:gsub('\nreturn stonehearth_expanded_ace%s*$', '\n')
      for k = 1, 200 do
         local extra = {}
         for i = 1, k do extra[i] = 'local __probe' .. i .. ' = ' .. i end
         if not loadstring(body .. '\n' .. table.concat(extra, '\n') .. '\n', '=probe') then break end
         free = k
      end
   end
   expect(fn ~= nil and free >= 10, 'the mod file compiles, its main chunk has ' .. (200 - free) .. ' locals (' .. free .. ' free): ' .. tostring(err))
end

-- 206 level_titles_event --------------------------------------------------------------------------------------------------
local JOB_206 = 'stonehearth_ace/monkey_patches/ace_job_component.lua'
local STATS_206 = 'stonehearth_ace/components/statistics/statistics_component.lua'
local TITLES = 'stonehearth_ace/components/titles/titles_component.lua'
local LEVEL_RANKS = { 6, 11, 16, 31, 61, 91 }                       -- data/titles/population_titles.json, totals / levels
local function level_case(config, o)
   o = o or {}
   world(config)
   local JC = { activate = noop, post_activate = noop, __user_destroy = noop, _on_job_json_changed = noop, demote = noop,
                _update_job_work_order = noop }
   W.modules['stonehearth.components.job.job_component'] = JC
   local ACEJ = load(A .. '/monkey_patches/ace_job_component.lua', JOB_206, o.job_src)
   W.modules['stonehearth_ace.monkey_patches.ace_job_component'] = ACEJ
   mixin(JC, ACEJ)
   if o.aoc then JC.level_up = aoc_standin('v1375_leveltitles.lua', JC.level_up) end
   local SC = load(A .. '/components/statistics/statistics_component.lua', STATS_206, o.stats_src)
   W.modules['stonehearth_ace.components.statistics.statistics_component'] = SC
   local TC = load(A .. '/components/titles/titles_component.lua', TITLES)
   local status = apply_fix('level_titles_event')
   local attrs = { total_level = o.level or 5 }
   local e = ent('hearthling')
   e._comps['stonehearth:attributes'] = { get_attribute = function(_, k) return attrs[k] end, set_attribute = function(_, k, v) attrs[k] = v end }
   local stats = setmetatable({ _sv = { _statistics = {} }, _entity = e }, { __index = SC })
   e._comps['stonehearth_ace:statistics'] = stats
   local job = setmetatable({ _entity = e, _sv = { job_uri = 'stonehearth:jobs:footman', curr_job_name = 'footman' },
                              _job_json = { display_name = 'Footman' }, __saved_variables = datastore(),
                              _default_level_announcement = 'level up' }, { __index = JC })
   job._call_job = function(_, m) if m == 'get_job_level' then return 2 end end
   job._apply_perk_for_level = function() return {} end
   job._set_custom_description, job._get_current_job_title = noop, noop
   job._add_race_perks = function() return {} end
   job.get_job_info = function() return nil end
   job.is_trainable = function() return true end
   job._calculate_xp_to_next_lv = function() return 100 end
   -- the titles: the population's rule for numbers (the highest rank whose value is reached), ACE's _on_stat_changed
   local given = {}
   stonehearth.population = { get_population = function() return { get_titles_for_statistic = function(_, _, args)
      if args.category == 'totals' and args.name == 'levels' and type(args.value) == 'number' then
         local r
         for i, need in ipairs(LEVEL_RANKS) do if args.value >= need then r = i end end
         if r then return { ['level_title'] = r } end
      end
   end } end }
   local titles = setmetatable({ _entity = e, _sv = { titles = {} } }, { __index = TC })
   titles.add_title = function(_, t, r) given[#given + 1] = t .. ' ' .. r end
   local sent = 0
   for _ = 1, (o.levels or 1) do
      job:level_up(true)
      local q = W.async
      W.async = {}
      for _, ev in ipairs(q) do
         if ev.obj == e and ev.ev == 'stonehearth_ace:stat_changed' then
            sent = sent + 1
            titles:_on_stat_changed(ev.args)
         end
      end
   end
   return { status = status, given = table.concat(given, ','), sent = sent, total = attrs.total_level,
            stat = stats:get_stat('totals', 'levels'), n = stonehearth_expanded_ace._level_titles_event }
end
do
   local s, f = level_case(off('level_titles_event')), level_case({})
   expect(is_off(s.status), '206: switch 0 turns it off: ' .. tostring(s.status))
   expect(s.stat == 6 and s.sent == 0 and s.given == '', '206 ACE: level 5 -> 6: the statistic is 6, no stat_changed, no title (' .. s.given .. ')')
   expect(f.status == nil and f.stat == 6 and f.sent == 1 and f.given == 'level_title 1' and f.n and f.n.sent == 1,
          '206 fixed: one stat_changed, the first total-level title (' .. f.given .. ', ' .. tostring(f.status) .. ')')
   local m = level_case({}, { level = 5, levels = 7 })
   expect(m.total == 12 and m.sent == 7 and m.given:match('level_title 2$'), '206 fixed: 5 -> 12: one event per level-up, the rank of 11 last (' .. m.given .. ')')
   local c1 = level_case({}, { stats_src = shifted(A .. '/components/statistics/statistics_component.lua') })
   expect(stood_down(c1.status) and c1.sent == 0, '206: a changed statistics_component.lua stands it down: ' .. tostring(c1.status))
   local c2 = level_case({}, { job_src = shifted(A .. '/monkey_patches/ace_job_component.lua') })
   expect(stood_down(c2.status), '206: a changed ace_job_component.lua stands it down: ' .. tostring(c2.status))
   local a = level_case({}, { aoc = true })
   expect(a.status == nil and a.given == 'level_title 1' and W.aoc_calls == 0 and has_log('ours took JobComponent:level_up'),
          '206: AOC\'s V-1375 in the slot: ours takes it (stand-in calls ' .. W.aoc_calls .. ', ' .. tostring(a.status) .. ')')
   local ac = level_case({}, { aoc = true, job_src = shifted(A .. '/monkey_patches/ace_job_component.lua') })
   expect(type(ac.status) == 'string' and ac.status:find('AOC\'s V-1375 holds', 1, true) == 1, '206: AOC in the slot, ACE changed: refused: ' .. tostring(ac.status))
end

-- 207 consumable_ready_check ----------------------------------------------------------------------------------------------
local UEC_207 = 'stonehearth_ace/ai/actions/use_equipped_consumable_action.lua'
local function consumable_case(config, o)
   o = o or {}
   world(config)
   W.ace_version = o.version
   local used, order = {}, {}
   W.modules['stonehearth.ai.lib.consumables_lib'] = {
      use_consumable = function(c) used[#used + 1] = c._name; order[#order + 1] = 'use'; return true end,
      get_consumable_data = function() return { use_effect = 'drink_effect' } end,
   }
   local UEC = load(A .. '/ai/actions/use_equipped_consumable_action.lua', UEC_207, o.src)
   W.modules['stonehearth_ace:actions:use_equipped_consumable'] = UEC
   if o.aoc_first then
      _G.aoc = {}
      local inner = UEC.run
      if o.aoc_first ~= 'v1486' then inner = aoc_standin('v608_potiononce.lua', inner) end
      if o.aoc_first ~= 'v608' then inner = aoc_standin('v1486_potioncheck.lua', inner) end
      UEC.run = inner
   elseif o.aoc_after then
      _G.aoc = {}
   end
   local s46, s207 = apply_fixes({ 'consumable_use_once', 'consumable_ready_check' })
   if o.aoc_after then                                              -- AOC's V-1486 goes over ours, then the first game loop
      UEC.run = aoc_standin('v1486_potioncheck.lua', UEC.run)
      for _, fn in ipairs(W.loop) do fn() end
   end
   W.aoc_calls = 0
   local slot = {}
   local hearthling = ent('hearthling', { _comps = { ['stonehearth:equipment'] = { get_item_in_slot = function(_, s) return slot[s] end } } })
   slot.consumable = ent('healing_potion')
   radiant.entities.destroy_entity = function(e)
      order[#order + 1] = 'destroy'
      e._valid = false
      if slot.consumable == e then slot.consumable = nil end
   end
   local need, cleared = true, 0
   local ai = { set_think_output = noop, clear_think_output = function() cleared = cleared + 1 end,
                execute = function() order[#order + 1] = 'effect' end }
   local action = UEC()
   action:start_thinking(ai, hearthling, {})
   action:_on_equipped_consumable_usable(function() return need end)   -- what the usable event hands over
   local ready = action._ready
   if o.healed then need = false end
   if o.swap then slot.consumable = ent('antidote') end
   local ok, err = pcall(UEC.run, action, ai, hearthling, {})
   return { s46 = s46, s207 = s207, ok = ok, err = err, ready_before = ready, ready_after = action._ready, cleared = cleared,
            used = table.concat(used, ','), order = table.concat(order, ' '), aoc = W.aoc_calls,
            n = stonehearth_expanded_ace._consumable_ready_check or {} }
end
do
   local s, f = consumable_case(off('consumable_ready_check'), { healed = true }), consumable_case({}, { healed = true })
   expect(is_off(s.s207) and s.s46 == nil, '207: switch 0 turns it off (PATCH 46 on): ' .. tostring(s.s207))
   expect(s.ready_before and s.used == 'healing_potion', '207 ACE: healed after the action readied: the potion is drunk anyway (' .. s.used .. ')')
   expect(f.s207 == nil and f.ok and f.used == '' and f.n.not_needed == 1 and f.ready_after == false and f.cleared == 0,
          '207 fixed: healed: not used, the action unready, no clear_think_output while running (' .. f.used .. ', ' .. tostring(f.err) .. ')')
   local s2, f2 = consumable_case(off('consumable_ready_check'), { swap = true }), consumable_case({}, { swap = true })
   expect(s2.used == 'antidote' and f2.used == '' and f2.n.swapped == 1, '207: another item swapped into the slot: ACE uses it, fixed not (' .. s2.used .. ' / ' .. f2.used .. ')')
   local f3, f4 = consumable_case({}), consumable_case(off('consumable_use_once'))
   expect(f3.used == 'healing_potion' and f3.order == 'use destroy effect' and f3.n.checked == 1, '207: still needed: used, in PATCH 46\'s order (' .. f3.order .. ')')
   expect(is_off(f4.s46) and f4.s207 == nil and f4.used == 'healing_potion' and f4.order == 'use effect destroy', '207 with PATCH 46 off: ACE\'s run and order (' .. f4.order .. ')')
   local f5 = consumable_case(off('consumable_use_once'), { healed = true })
   expect(f5.used == '' and f5.n.not_needed == 1, '207 with PATCH 46 off: healed: not used (around ACE\'s run)')
   local c = consumable_case({}, { src = shifted(A .. '/ai/actions/use_equipped_consumable_action.lua'), healed = true })
   expect(stood_down(c.s207) and c.used == 'healing_potion', '207: a changed use_equipped_consumable_action.lua stands it down: ' .. tostring(c.s207))
   -- AOC
   local a1 = consumable_case({}, { aoc_after = true, healed = true })
   expect(a1.s207 == nil and a1.used == '' and a1.aoc == 0 and has_log('ours is back in UseEquippedConsumable:run'),
          '207: AOC\'s V-1486 went over ours: ours is back at the first game loop (stand-in calls ' .. a1.aoc .. ')')
   local a2, a3 = consumable_case({}, { aoc_first = 'both', healed = true }), consumable_case({}, { aoc_first = 'both' })
   expect(type(a2.s46) == 'string' and a2.s207 == nil and a2.used == '' and a2.aoc == 0 and has_log('ours took UseEquippedConsumable:run'),
          '207: AOC\'s V-1486 + V-608 first: ours takes the slot, healed: not used (' .. tostring(a2.s46) .. ')')
   expect(a3.used == 'healing_potion' and a3.order == 'use destroy effect' and a3.aoc == 0, '207: AOC first, still needed: used in PATCH 46\'s order (' .. a3.order .. ')')
   local a4 = consumable_case(off('consumable_use_once'), { aoc_first = 'both', healed = true })
   expect(type(a4.s207) == 'string' and a4.s207:find('AOC is installed', 1, true) == 1 and a4.aoc > 0,
          '207: AOC first, PATCH 46 off: stands down for AOC (' .. tostring(a4.s207) .. ')')
   local a5 = consumable_case({}, { aoc_first = 'both', version = '0.9.6.23' })
   expect(type(a5.s207) == 'string' and a5.s207:find('is not 0.9.6.22c or older', 1, true), '207: AOC first on a newer ACE: refused: ' .. tostring(a5.s207))
   local a6 = consumable_case({}, { aoc_first = 'v608', healed = true })
   expect(a6.s207 == nil and a6.used == '' and a6.n.not_needed == 1, '207: AOC\'s V-608 alone in the slot: ours goes around it')
end

-- 208 errand_valid_window -------------------------------------------------------------------------------------------------
local RD_208 = 'stonehearth_ace/services/server/inventory/restock_director.lua'
local function errand_case(config, o)
   o = o or {}
   world(config)
   W.modules['stonehearth.components.material.material'] = function() return {} end
   W.modules['stonehearth.services.server.inventory.nearby_item_search'] = class()
   local RD = load(A .. '/services/server/inventory/restock_director.lua', RD_208, o.src)
   W.modules['stonehearth.services.server.inventory.restock_director'] = RD
   if o.aoc then RD._is_errand_valid = aoc_standin('v1104_validwindow.lua', RD._is_errand_valid) end
   local status = apply_fix('errand_valid_window')
   W.aoc_calls = 0
   local item = ent('log', { _restockable = true })
   local storage = ent('chest')
   local topo, reach = 0, true
   local d = setmetatable({ _errand_last_validated = {}, _storage_filters = { [storage:get_id()] = 'f1' },
                            _is_restockable_predicate = function(i) return i._restockable end }, { __index = RD })
   d._are_reachable = function() topo = topo + 1; return reach end
   local errand = { main_item = item, storage = storage, filter_key = 'f1', filter_fn = function(i) return i._valid end }
   local results = {}
   for t = 1, o.seconds or 30 do
      W.ms = t * 1000                                               -- radiant.gamestate.now: game milliseconds
      if o.at == t then o.change(item, d, storage, function(v) reach = v end) end
      results[t] = d:_is_errand_valid(7, errand)
   end
   return { status = status, topo = topo, r = results, aoc = W.aoc_calls, n = stonehearth_expanded_ace._errand_valid_window or {} }
end
do
   local s, f = errand_case(off('errand_valid_window'), { seconds = 100 }), errand_case({}, { seconds = 100 })
   expect(is_off(s.status), '208: switch 0 turns it off: ' .. tostring(s.status))
   expect(s.topo == 100, '208 ACE: 100 checks 1 game second apart: 100 topology queries (the 20 ms window never hits)')
   local all = true
   for t = 1, 100 do all = all and f.r[t] == true end
   expect(f.status == nil and all and f.topo == 5 and f.n.inside == 95, '208 fixed: 5 topology queries (one per 21 game seconds), all valid (' .. f.topo .. ')')
   local function changed(at, fn) return errand_case(off('errand_valid_window'), { at = at, change = fn }), errand_case({}, { at = at, change = fn }) end
   local s1, f1 = changed(5, function(item) item._restockable = false end)
   expect(s1.r[5] == false and f1.r[5] == false and f1.n.recheck_failed >= 1, '208: the item stored inside the window: not valid, as ACE')
   local s2, f2 = changed(5, function(_, d, storage) d._storage_filters[storage:get_id()] = 'f2' end)
   expect(s2.r[5] == false and f2.r[5] == false, '208: the storage\'s filter changed inside the window: not valid, as ACE')
   local s3, f3 = changed(5, function(item) item._valid = false end)
   expect(s3.r[5] == f3.r[5] and f3.n.recheck_failed >= 1, '208: the item gone inside the window: ACE\'s full check (' .. tostring(f3.r[5]) .. ')')
   local s4, f4 = changed(5, function(_, _, _, set_reach) set_reach(false) end)
   expect(s4.r[5] == false and f4.r[5] == true and f4.r[22] == false, '208: a wall: ACE sees it at once, fixed within 21 game seconds (as documented)')
   local c = errand_case({}, { src = shifted(A .. '/services/server/inventory/restock_director.lua') })
   expect(stood_down(c.status), '208: a changed restock_director.lua stands it down: ' .. tostring(c.status))
   local a = errand_case({}, { aoc = true, seconds = 100 })
   expect(a.status == nil and a.topo == 5 and a.aoc == 0 and has_log('ours took RestockDirector:_is_errand_valid'),
          '208: AOC\'s V-1104 in the slot: ours takes it (stand-in calls ' .. a.aoc .. ', ' .. tostring(a.status) .. ')')
   local ac = errand_case({}, { aoc = true, src = shifted(A .. '/services/server/inventory/restock_director.lua') })
   expect(type(ac.status) == 'string' and ac.status:find('AOC\'s V-1104 holds', 1, true) == 1, '208: AOC in the slot, ACE changed: refused: ' .. tostring(ac.status))
end

-- 209 npc_entity_gear -----------------------------------------------------------------------------------------------------
local GML_209 = 'stonehearth_ace/monkey_patches/ace_game_master_lib.lua'
local THORULF = json_decode(read(A .. '/entities/npc/bonecarving/male/thorulf.json'))
local KARUNA = json_decode(read(A .. '/entities/npc/mountain_folk/female/karuna.json'))
local PIECE_SLOT = { ['stonehearth_ace:weapons:na_bow'] = 'mainHand', ['stonehearth_ace:weapons:iron_axe'] = 'mainHand',
                     ['stonehearth_ace:armor:light_iron_shield'] = 'leftArm', ['test:sword_a'] = 'mainHand', ['test:sword_b'] = 'mainHand' }
local function gear_case(config, o)
   o = o or {}
   world(config)
   W.entity_data = {
      ['test:thorulf'] = THORULF.components, ['test:karuna'] = KARUNA.components,
      ['test:two_candidates'] = { equipment = { weapon = { 'test:sword_a', 'test:sword_b' } } },
   }
   for uri, slot in pairs(PIECE_SLOT) do W.entity_data[uri] = { ['stonehearth:equipment_piece'] = { slot = slot } } end
   W.json = { ['test:tuning'] = {} }
   W.make_component = function(e, n)
      if n ~= 'stonehearth:equipment' then return {} end
      local slots = e._prefill or {}
      return { slots = slots, get_item_in_slot = function(_, s) return slots[s] end,
               equip_item = function(_, uri) slots[PIECE_SLOT[uri]] = uri end }
   end
   stonehearth.combat = { set_leash = noop }
   local G = { create_citizens = function(population, info)          -- the stock function: the citizens of the spawn info
      local out = {}
      for _, uri in ipairs(o.uris or { 'test:thorulf' }) do out[#out + 1] = ent(uri, { _uri = uri, _prefill = o.prefill }) end
      return out
   end }
   W.modules['stonehearth.lib.game_master.game_master_lib'] = G
   local ACEG = load(A .. '/monkey_patches/ace_game_master_lib.lua', GML_209, o.src)
   W.modules['stonehearth_ace.monkey_patches.ace_game_master_lib'] = ACEG
   mixin(G, ACEG)
   if o.aoc then G.create_citizens = aoc_standin('v665_npcgear.lua', G.create_citizens) end
   local status = apply_fix('npc_entity_gear')
   W.aoc_calls = 0
   local info = o.info or { from_population = { role = 'bonecarving_thorulf' }, combat_leash_range = 30 }
   local citizens = G.create_citizens({}, info, nil, {})
   local gear = {}
   for _, c in ipairs(citizens) do
      local eq = c:get_component('stonehearth:equipment')
      local list = {}
      for s, uri in pairs(eq and eq.slots or {}) do list[#list + 1] = s .. '=' .. uri end
      table.sort(list)
      gear[#gear + 1] = table.concat(list, ' ')
   end
   return { status = status, gear = table.concat(gear, ' | '), aoc = W.aoc_calls, n = stonehearth_expanded_ace._npc_entity_gear or {} }
end
do
   expect(type(THORULF.components.equipment) == 'table' and type(KARUNA.components.equipment) == 'table',
          '209: Thorulf\'s and Karuna\'s entity files have the bare "equipment" entry')
   local s, f = gear_case(off('npc_entity_gear')), gear_case({})
   expect(is_off(s.status), '209: switch 0 turns it off: ' .. tostring(s.status))
   expect(s.gear == '', '209 ACE: Thorulf spawns unarmed (' .. s.gear .. ')')
   expect(f.status == nil and f.gear == 'mainHand=stonehearth_ace:weapons:na_bow' and f.n.geared == 1, '209 fixed: Thorulf gets his bow (' .. f.gear .. ')')
   local k = gear_case({}, { uris = { 'test:karuna' }, info = { from_population = { role = 'mountain_folk_karuna' } } })
   expect(k.gear == 'leftArm=stonehearth_ace:armor:light_iron_shield mainHand=stonehearth_ace:weapons:iron_axe' and k.n.pieces == 2,
          '209 fixed: Karuna gets her axe and shield (' .. k.gear .. ')')
   local t = gear_case({}, { info = { from_population = {}, tuning = 'test:tuning' } })
   local q = gear_case({}, { info = { from_population = {}, equipment = { weapon = 'x' } } })
   local p = gear_case({}, { info = { combat_leash_range = 30 } })
   expect(t.gear == '' and q.gear == '' and p.gear == '', '209: a tuning file / spawn-info equipment / not from a population: left to ACE')
   local two = gear_case({}, { uris = { 'test:two_candidates' } })
   expect(two.gear == '' and two.n.skipped == 1, '209: an entry with two candidates: no random draw added (' .. two.gear .. ')')
   local filled = gear_case({}, { prefill = { mainHand = 'test:job_weapon' } })
   expect(filled.gear == 'mainHand=test:job_weapon' and filled.n.slot_filled == 1, '209: a filled slot is left alone (' .. filled.gear .. ')')
   local c = gear_case({}, { src = shifted(A .. '/monkey_patches/ace_game_master_lib.lua') })
   expect(stood_down(c.status) and c.gear == '', '209: a changed ace_game_master_lib.lua stands it down: ' .. tostring(c.status))
   local a = gear_case({}, { aoc = true })
   expect(a.status == nil and a.gear == 'mainHand=stonehearth_ace:weapons:na_bow' and a.aoc == 0 and has_log('ours took game_master_lib.create_citizens'),
          '209: AOC\'s V-665 in the slot: ours takes it (stand-in calls ' .. a.aoc .. ')')
end

-- 210 shop_alias_targets --------------------------------------------------------------------------------------------------
local SHOP_210 = 'stonehearth_ace/monkey_patches/ace_shop.lua'
local MANIFEST = { stonehearth = json_decode(read(K .. '/manifest.json')).aliases, stonehearth_ace = json_decode(read(A .. '/manifest.json')).aliases }
local function manifest_path(alias)
   local ns, name = alias:match('^([^:]+):(.+)$')
   local file = ns and MANIFEST[ns] and MANIFEST[ns][name]
   return file and ('/' .. ns .. '/' .. tostring(file)) or nil
end
local function shop_case(config, o)
   o = o or {}
   world(config)
   if o.aoc then _G.aoc = {} end
   local extra = o.registered or {}
   W.convert = function(p) return extra[p] or manifest_path(p) end
   local Shop = {}
   W.modules['stonehearth.services.server.shop.shop'] = Shop
   W.modules['stonehearth.lib.entity_forms.entity_forms_lib'] = {}
   W.modules['stonehearth_ace.lib.item_quality.item_quality_lib'] = {}
   W.modules['stonehearth.services.server.population.population_faction'] = {}
   W.modules['stonehearth.lib.algorithms.weighted_set'] = class()
   mixin(Shop, load(A .. '/monkey_patches/ace_shop.lua', SHOP_210, o.shop_src))
   local s2, s210 = apply_fixes({ 'shop_stock_lookup', 'shop_alias_targets' })
   local shop = setmetatable({ _sv = { rarity = { common = true }, shopkeeper_level = 3 } }, { __index = Shop })
   local spec = { items = { 'stonehearth_ace:barrel_small', 'stonehearth:fox_jerky', 'stonehearth:boar_jerky' } }
   local function m(uri) return Shop._item_matches_inventory_spec(shop, spec, uri, { rarity = 'common' }, false) end
   return { s2 = s2, s210 = s210, barrel = m('stonehearth_ace:containers:barrel:small'), fox = m('stonehearth:red_fox_jerky'),
            boar = m('stonehearth:boar_jerky'), other = m('stonehearth:resources:wood:oak_log'),
            n = stonehearth_expanded_ace._shop_alias_targets_n or {} }
end
do
   -- the list, read from the mod file: every alias unregistered, every target registered (stock / this ACE's manifests)
   local block = MOD_SRC:match('local SHOP_ALIAS_TARGETS = (%b{})')
   local pairs_n, bad = 0, {}
   for alias, target in (block or ''):gmatch("%['([^']+)'%] = '([^']+)'") do
      pairs_n = pairs_n + 1
      if manifest_path(alias) ~= nil or manifest_path(target) == nil then bad[#bad + 1] = alias .. ' -> ' .. target end
   end
   expect(pairs_n == 16 and #bad == 0, '210: 16 pairs, each alias unregistered and each target registered in this ACE (' .. pairs_n .. '; bad: ' .. table.concat(bad, ', ') .. ')')
   local s, f = shop_case(off('shop_alias_targets')), shop_case({})
   expect(is_off(s.s210) and s.s2 == nil, '210: switch 0 turns it off (PATCH 2 on): ' .. tostring(s.s210))
   expect(not s.barrel and not s.fox and s.boar and not s.other, '210 off: the small barrel and the fox jerky never match; boar jerky does')
   expect(f.s210 == nil and f.barrel and f.fox and f.boar and not f.other and f.n.converted == 2,
          '210 fixed: the small barrel and the red fox jerky match; others as before (' .. tostring(f.n.converted) .. ')')
   -- PATCH 2 has no switch: it stands down on a changed ace_shop.lua (or for AOC); ACE's own matcher then
   local n2 = shop_case({}, { shop_src = shifted(A .. '/monkey_patches/ace_shop.lua') })
   expect(stood_down(n2.s2) and not n2.barrel and not n2.fox and n2.boar, '210: ACE\'s own matcher: no match either (' .. tostring(n2.s2) .. ')')
   expect(type(n2.s210) == 'string' and n2.s210:find('needs PATCH 2', 1, true), '210 needs PATCH 2: ' .. tostring(n2.s210))
   local reg = shop_case({}, { registered = { ['stonehearth:fox_jerky'] = '/stonehearth/test/fox_jerky.json' } })
   expect(reg.s210 == nil and reg.barrel and not reg.fox and has_log('left as they are: stonehearth:fox_jerky'),
          '210: an alias that resolves (a mod registers it) stays out of the list')
   local a = shop_case({}, { aoc = true })
   expect(type(a.s210) == 'string' and a.s210:find('AOC is installed', 1, true) == 1, '210 with AOC: stands down for AOC\'s V-648: ' .. tostring(a.s210))
end

-- 212 host_only_settings --------------------------------------------------------------------------------------------------
local CSS_212 = 'stonehearth_ace/monkey_patches/ace_client_state_service.lua'
local SCH_212 = 'stonehearth_ace/call_handlers/settings_call_handler.lua'
local SETTINGS = json_decode(read(A .. '/data/gameplay_settings/gameplay_settings.json'))
local function settings_case(config, o)
   o = o or {}
   world(config)
   W.host = o.host
   W.json = { ['stonehearth_ace:data:modded_settings'] = SETTINGS }
   local values = {
      player_1 = { stonehearth_ace = { limit_network_data = 'limited', title_selection_criteria = 'latest' } },
      player_2 = { stonehearth_ace = { limit_network_data = 'unlimited', title_selection_criteria = 'highest_renown' } },
   }
   local CSS = { get_client_state = function(_, pid)
      local v = values[pid]
      return v and { get_gameplay_setting = function(_, mod, field) return v[mod] and v[mod][field] end } or nil
   end }
   mixin(CSS, load(A .. '/monkey_patches/ace_client_state_service.lua', CSS_212, o.css_src))
   W.modules['stonehearth.services.server.client_state.client_state_service'] = CSS
   local SCH = load(A .. '/call_handlers/settings_call_handler.lua', SCH_212)
   if o.aoc then SCH.limit_network_data_setting_changed = aoc_standin('v121_hostauth.lua', SCH.limit_network_data_setting_changed) end
   W.modules['stonehearth_ace.call_handlers.settings_call_handler'] = SCH
   local set_to = {}
   stonehearth.presence = { set_limit_network_data = function(_, v) set_to[#set_to + 1] = v end }
   local status = apply_fix('host_only_settings')
   local svc = setmetatable({}, { __index = CSS })
   local function get(pid, field) return CSS.get_client_gameplay_setting(svc, pid, 'stonehearth_ace', field, 'default') end
   local h = setmetatable({}, { __index = SCH })
   SCH.limit_network_data_setting_changed(h, { player_id = 'player_2' }, nil, 'unlimited')
   SCH.limit_network_data_setting_changed(h, { player_id = 'player_1' }, nil, 'limited')
   return { status = status, guest_limit = get('player_2', 'limit_network_data'), host_limit = get('player_1', 'limit_network_data'),
            guest_title = get('player_2', 'title_selection_criteria'), npc_limit = get('goblins', 'limit_network_data'),
            set_to = table.concat(set_to, ','), n = stonehearth_expanded_ace._host_only_settings or {} }
end
do
   local host_only = {}
   for field, spec in pairs(SETTINGS.stonehearth_ace or {}) do if type(spec) == 'table' and spec.host_only == true then host_only[#host_only + 1] = field end end
   table.sort(host_only)
   expect(table.concat(host_only, ','):find('limit_network_data', 1, true) ~= nil, '212: ACE\'s settings file marks limit_network_data host-only (' .. table.concat(host_only, ',') .. ')')
   local s, f = settings_case(off('host_only_settings')), settings_case({})
   expect(is_off(s.status), '212: switch 0 turns it off: ' .. tostring(s.status))
   expect(s.guest_limit == 'unlimited' and s.set_to == 'unlimited,limited', '212 ACE: a guest\'s own limit_network_data counts, and it changes the host\'s setting')
   expect(f.status == nil and f.guest_limit == 'limited' and f.host_limit == 'limited' and f.set_to == 'limited' and f.n.refused == 1,
          '212 fixed: a guest reads the host\'s value, its change is ignored (' .. f.guest_limit .. ', ' .. f.set_to .. ')')
   expect(f.guest_title == 'highest_renown' and s.guest_title == 'highest_renown', '212: a setting that is not host-only stays the player\'s own')
   expect(f.npc_limit == 'default' and s.npc_limit == 'default', '212: an NPC faction (no settings) keeps ACE\'s default (' .. tostring(f.npc_limit) .. ')')
   expect(has_log(#host_only .. ' host-only settings'), '212: the host-only list comes from ACE\'s file (' .. #host_only .. ')')
   local c = settings_case({}, { css_src = shifted(A .. '/monkey_patches/ace_client_state_service.lua') })
   expect(stood_down(c.status) and c.guest_limit == 'unlimited', '212: a changed ace_client_state_service.lua stands it down: ' .. tostring(c.status))
   local a = settings_case({}, { aoc = true })
   expect(a.status == nil and a.guest_limit == 'limited' and a.set_to == 'limited', '212 with AOC\'s V-121 in the handler: both run, the same decisions')
end

-- 213 title_criteria_sender -----------------------------------------------------------------------------------------------
local function title_case(config, o)
   o = o or {}
   world(config)
   local SCH = load(A .. '/call_handlers/settings_call_handler.lua', SCH_212, o.sch_src)
   local TC = load(A .. '/components/titles/titles_component.lua', TITLES)
   if o.aoc then
      SCH.title_selection_criteria_changed = aoc_standin('v119_settings_apply.lua', SCH.title_selection_criteria_changed)
      TC._select_new_title = aoc_standin('v119_settings_apply.lua', TC._select_new_title)
   end
   W.modules['stonehearth_ace.call_handlers.settings_call_handler'] = SCH
   W.modules['stonehearth_ace.components.titles.titles_component'] = TC
   stonehearth.client_state = { get_client_gameplay_setting = function(_, pid, mod, field, default)
      if field == 'auto_select_new_titles' then return true end
      return 'latest'
   end }
   stonehearth.player = { is_player_npc = function(_, pid) return pid == 'goblins' end }
   local status = apply_fix('title_criteria_sender')
   local picked = {}
   W.make_component = function(e, n) return { select_title = function(_, t) picked[#picked + 1] = e._player .. ':' .. t end } end
   local comps = {}
   for _, pid in ipairs({ 'player_1', 'player_2', 'goblins' }) do               -- activated after the patch (as in a game)
      local c = setmetatable({ _entity = ent(pid, { _player = pid }), _sv = { titles = {}, latest_title = 'latest_' .. pid } }, { __index = TC })
      c:activate()
      comps[pid] = c
   end
   SCH.title_selection_criteria_changed(setmetatable({}, { __index = SCH }), { player_id = 'player_1' }, nil, 'latest')
   local via_handler = table.concat(picked, ',')
   picked = {}
   comps.player_2:_select_new_title(nil, 'new_title')                          -- a newly earned title
   comps.player_2:_select_new_title('latest')                                  -- not from the handler
   return { status = status, handler = via_handler, direct = table.concat(picked, ','), n = stonehearth_expanded_ace._title_criteria_sender or {} }
end
do
   local s, f = title_case(off('title_criteria_sender')), title_case({})
   expect(is_off(s.status), '213: switch 0 turns it off: ' .. tostring(s.status))
   expect(s.handler == 'player_1:latest_player_1,player_2:latest_player_2,goblins:latest_goblins', '213 ACE: one player\'s OK re-selects every kingdom\'s titles (' .. s.handler .. ')')
   expect(f.status == nil and f.handler == 'player_1:latest_player_1,goblins:latest_goblins' and f.n.kept == 1,
          '213 fixed: the sender\'s and the NPC\'s, not the other player\'s (' .. f.handler .. ')')
   expect(f.direct == 'player_2:latest_player_2,player_2:latest_player_2' and f.direct == s.direct, '213: a new title / a criterion not from the handler: ACE\'s (' .. f.direct .. ')')
   local c = title_case({}, { sch_src = shifted(A .. '/call_handlers/settings_call_handler.lua') })
   expect(stood_down(c.status), '213: a changed settings_call_handler.lua stands it down: ' .. tostring(c.status))
   local a = title_case({}, { aoc = true })
   expect(a.status == nil and a.handler == 'player_1:latest_player_1,goblins:latest_goblins', '213 with AOC\'s V-119 in both slots: both run, the same decisions (' .. a.handler .. ')')
end

-- registration ------------------------------------------------------------------------------------------------------------
do
   world({})
   local m = load_mod()
   local order_block = MOD_SRC:match('local ORDER = (%b{})')
   local missing = {}
   for _, name in ipairs({ 'level_titles_event', 'consumable_ready_check', 'errand_valid_window', 'npc_entity_gear',
                           'shop_alias_targets', 'host_only_settings', 'title_criteria_sender' }) do
      if not (m._late_test[name] and m._fixes[name] and order_block:find("'" .. name .. "'", 1, true)) then missing[#missing + 1] = name end
   end
   expect(#missing == 0, '206-210, 212, 213 in LATE_FIXES, APPLY and ORDER (missing: ' .. table.concat(missing, ', ') .. ')')
   local p46, p207 = order_block:find("'consumable_use_once'", 1, true), order_block:find("'consumable_ready_check'", 1, true)
   local p2, p210 = order_block:find("'shop_stock_lookup'", 1, true), order_block:find("'shop_alias_targets'", 1, true)
   expect(p46 and p207 and p46 < p207 and p2 and p210 and p2 < p210, '207 after PATCH 46 and 210 after PATCH 2 in ORDER')
end

print(string.format('%d passed, %d failed', passes, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
