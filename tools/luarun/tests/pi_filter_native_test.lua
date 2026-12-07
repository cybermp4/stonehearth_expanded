-- Offline test for stonehearth_expanded_ace PATCH 76 pi_filter_native (exact; on by default; 2026-11-22) on the real files:
-- stock ai_service.lua (its real filter_from_key, at its real lines) and the Workshop ACE periodic_interaction_current_action.lua
-- (the same file in 0.9.6.21b, 0.9.6.22b and 0.9.6.22c), both loaded under their real names, plus the whole mod file.
--  A  applied on the real files by default; off with 0; stands down on a moved start_thinking
--  B  ACE's think output is the same with and without the patch for 40 hearthlings (same filter function per hearthling,
--     returned again on a second think; same owner, rating and abort answers); filter_from_key restored after every think
--  C  the listing: [0] = the hook's marker, each hearthling's filter -> 'stonehearth_ace:periodic_interaction', nothing else
--  D  the hook's premise, on 20,000 random entities: a listed filter answers false for every entity whose
--     get_component('stonehearth_ace:periodic_interaction') is nil (valid or not); it can answer true only with one
--  E  an error inside ACE's start_thinking passes through unchanged and filter_from_key is restored
--  F  a filter_from_key replaced by another mod (returns its own wrapper): nothing listed, the wrapper still returned
-- Usage: luarun.exe <lua dll> pi_filter_native_test.lua <stock ai_service.lua> <ACE periodic_interaction_current_action.lua>
--        <stonehearth_expanded_ace_server.lua> [mutation]
--   mutation = span     lists closures of other lines (38-41): must FAIL
--   mutation = restore  leaves the wrapper on the service: must FAIL
--   mutation = nospan   lists whatever filter_from_key returns (no check that it is ACE's closure): must FAIL
local AI_PATH, PI_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local MOD_SRC = read(MOD_PATH)
local function mutate(from, to)
   local s, e = MOD_SRC:find(from, 1, true)
   assert(s, 'mutation did not apply: ' .. from)
   MOD_SRC = MOD_SRC:sub(1, s - 1) .. to .. MOD_SRC:sub(e + 1)
end
if MUTATION == 'span' then mutate('same_span(fn, PI_CUR_FILE, 38, 40)', 'same_span(fn, PI_CUR_FILE, 38, 41)')
elseif MUTATION == 'restore' then mutate('      svc.filter_from_key = before                                 -- the service\'s own method again\n      if not ok then\n         error(err, 0)\n      end\n   end\n   log(\'pi_filter_native', '      if not ok then\n         error(err, 0)\n      end\n   end\n   log(\'pi_filter_native')
elseif MUTATION == 'nospan' then mutate('if same_span(fn, PI_CUR_FILE, 38, 40) then', 'if true then')
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; if fails <= 30 then print('FAIL: ' .. m) end end end
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then cls.__init(o, ...) end
      return o
   end })
end
local logger = setmetatable({}, { __index = function() return function() end end })

local W
local function world(setting, foreign_ffk)
   W = { log = {}, modules = {}, config = {} }
   if setting ~= nil then W.config['mods.stonehearth.stonehearth_expanded_pi_filter_native'] = setting end
   _G.stonehearth_expanded_ace, _G.aoc = nil, nil
   _G.class = class
   _G._radiant = { sim = { FilterResultCache = {} }, ai = { CompoundAction = {} } }
   _G._radiant_ai_ALL_PLACEHOLDERS, _G._radiant_ai_replace_placeholders = {}, function() end
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end, create_logger = function() return logger end },
      util = { get_config = function(_, d) return d end,
               get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      get_realtime = function() return 0 end,
      events = { listen = function() return { destroy = function() end } end },
      entities = { get_work_player_id = function(e) return e._player end },
      mods = { require = function(p) return W.modules[p] end, load_script = function(p) return W.modules[p] end },
   }
   _G.stonehearth = { debug = false, constants = {} }
   local REQ = { ['stonehearth.constants'] = { ai = { RESERVATION_LEASE_NAME = 'ai_reservation' } },
                 ['services.server.ai.compound_action_factory'] = {}, ['services.server.tasks.task_group_spec'] = {},
                 ['services.server.ai.ai_injector'] = {} }
   _G.require = function(name) local m = REQ[name]; if m == nil then error('unexpected require ' .. tostring(name)) end return m end
   W.AiService = assert(loadstring(read(AI_PATH), '@stonehearth/services/server/ai/ai_service.lua'))()
   local svc = W.AiService()
   rawset(svc, 'BACK', function() return {} end)
   rawset(svc, 'ENTITY', {})
   rawset(svc, 'create_compound_action', function(_, base)
      local f = { _base_action = base }
      function f:execute() return self end
      function f:set_think_output() return self end
      return f
   end)
   stonehearth.ai = svc
   W.svc = svc
   if foreign_ffk then                                              -- another mod's wrapper (F)
      local real = svc.filter_from_key
      W.wrapped = {}
      rawset(svc, 'filter_from_key', function(s, ns, key, fn)
         local r = real(s, ns, key, fn)
         local w = W.wrapped[r]
         if not w then w = function(item) return r(item) end; W.wrapped[r] = w end
         return w
      end)
   end
   W.PI = assert(loadstring(read(PI_PATH), '@stonehearth_ace/ai/actions/periodic_interaction/periodic_interaction_current_action.lua'))()
   W.modules['stonehearth_ace/ai/actions/periodic_interaction/periodic_interaction_current_action.lua'] = W.PI
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace_server.lua'))()
   local ok, why = pcall(stonehearth_expanded_ace._fixes.pi_filter_native)
   W.result = (not ok and ('ERROR ' .. tostring(why))) or (why and ('NOT applied (' .. why .. ')')) or 'applied'
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- one hearthling's think; returns the think output (nil when carrying)
local function hearthling(id, player, level, carrying)
   return { _id = id, _player = player,
            get_id = function(self) return self._id end,
            is_valid = function() return true end,
            get_component = function(self, n) if n == 'stonehearth:job' then return { get_current_job_level = function() return level end } end end,
            _carrying = carrying }
end
local function think(e)
   local out
   local ai = { CURRENT = { carrying = e._carrying }, set_think_output = function(_, t) out = t end }
   local action = setmetatable({}, { __index = W.PI._base_action })
   W.PI._base_action.start_thinking(action, ai, e, {})
   return out, action
end

-- random entities for D
local function rng(seed) local s = seed; return function(n) s = (s * 1103515245 + 12345) % 2147483648; return math.floor(s / 65536) % n end end
local function random_item(r, users)
   local comp
   local k = r(10)
   if k < 6 then
      comp = nil                                                -- most entities have no periodic_interaction
   else
      local cu
      local u = r(4)
      if u == 0 then cu = nil
      elseif u == 1 then cu = users[r(#users) + 1]
      elseif u == 2 then cu = { get_id = function() return 999999 end, is_valid = function() return true end }
      else local h = users[r(#users) + 1]; cu = { get_id = function() return h:get_id() end, is_valid = function() return false end } end
      local usable = r(3) ~= 0
      comp = { is_usable = function() return usable end, get_current_user = function() return cu end }
   end
   local valid = r(8) ~= 0
   return { _comp = comp,
            is_valid = function() return valid end,
            get_component = function(_, n) if n == 'stonehearth_ace:periodic_interaction' then return comp end end }
end

-- A
world(nil)
expect(W.result == 'applied', 'A applied by default on the real files: ' .. W.result)
world(0)
expect(W.result:find('off', 1, true) ~= nil, 'A off with 0: ' .. W.result)
expect(rawget(stonehearth_expanded_ace, '_req_component') == nil, 'A off: no listing')
world(nil)
local moved = W.PI._base_action.start_thinking
W.PI._base_action.start_thinking = function(...) return moved(...) end
local ok2, why2 = pcall(stonehearth_expanded_ace._fixes.pi_filter_native)
expect(ok2 and type(why2) == 'string' and why2:find('not the ACE', 1, true), 'A stands down on a moved start_thinking: ' .. tostring(why2))

-- B, C
local function town(setting)
   world(setting)
   local users, outs = {}, {}
   for i = 1, 40 do
      local h = hearthling(1000 + i * 7, 'player_' .. (i % 3), 1 + i % 5, i % 9 == 0)
      users[i] = h
      local out = think(h)
      expect(rawget(W.svc, 'filter_from_key') == nil, 'B filter_from_key restored after a think (' .. tostring(setting) .. ')')
      local out2 = think(h)                                      -- a second think returns the same filter
      outs[i] = { out = out, out2 = out2 }
   end
   return users, outs, rawget(stonehearth_expanded_ace, '_req_component'), stonehearth_expanded_ace._pi_filter_native
end
local u0, o0 = town(0)
local u1, o1, list, counts = town(nil)
for i = 1, 40 do
   local a, b = o0[i].out, o1[i].out
   expect((a == nil) == (b == nil), 'B same think output presence for hearthling ' .. i)
   if a and b then
      expect(b.filter_fn == o1[i].out2.filter_fn, 'B the same filter function on the second think')
      expect(a.owner_player_id == b.owner_player_id, 'B same owner')
      local item = { get_component = function(_, n) if n == 'stonehearth_ace:periodic_interaction' then
         return { get_current_mode_job_level_requirement = function() return 2 end } end end }
      expect(a.rating_fn(item) == b.rating_fn(item), 'B same rating')
      expect(a.should_abort() == b.should_abort(), 'B same abort answer')
   end
end
expect(type(list) == 'table' and list[0] == 'stonehearth_expanded_req_component', 'C listing with the hook marker at [0]')
local listed = 0
for k, v in pairs(list or {}) do
   if k ~= 0 then
      listed = listed + 1
      expect(v == 'stonehearth_ace:periodic_interaction', 'C listed value is the component name: ' .. tostring(v))
      expect(type(k) == 'function', 'C keys are functions')
   end
end
local thinking = 0
for i = 1, 40 do if o1[i].out then thinking = thinking + 1 end end
expect(listed == 40, 'C every hearthling\'s filter listed (filter_from_key runs before the carrying test): ' .. listed)
expect(counts and counts.listed == 40 and counts.other == 0, 'C counts')
for i = 1, 40 do
   if o1[i].out then expect(list[o1[i].out.filter_fn] == 'stonehearth_ace:periodic_interaction', 'C the think output filter is the listed one') end
end
-- another namespace called from outside ACE's think is never listed
local other = W.svc:filter_from_key('stonehearth:some_other', 'k', function() return true end)
expect(list[other] == nil, 'C a filter made outside the think is not listed')

-- D: the hook's premise on the listed (real ACE) closures
local r = rng(12345)
local premise_bad, truths = 0, 0
local fns = {}
for k, v in pairs(list or {}) do if k ~= 0 then fns[#fns + 1] = k end end
for n = 1, 20000 do
   local item = random_item(r, u1)
   local fn = fns[r(#fns) + 1]
   local ans = fn(item)
   if item:get_component('stonehearth_ace:periodic_interaction') == nil and ans ~= false then premise_bad = premise_bad + 1 end
   if ans then truths = truths + 1 end
end
expect(premise_bad == 0, 'D a listed filter answered non-false for an entity without the component: ' .. premise_bad)
expect(truths > 0, 'D the sample has true answers too (entities with the component and this user): ' .. truths)

-- E: ACE's start_thinking raises (no job component): same error, service restored
world(nil)
local bad = hearthling(77, 'player_1', 1, false)
bad.get_component = function() return nil end
local okE, errE = pcall(think, bad)
world(0)
local okE0, errE0 = pcall(think, bad)
expect(not okE and not okE0, 'E both raise')
expect(tostring(errE):gsub('^.-:%d+: ', '') == tostring(errE0):gsub('^.-:%d+: ', ''), 'E same error: ' .. tostring(errE) .. ' / ' .. tostring(errE0))
world(nil)
pcall(think, bad)
expect(rawget(W.svc, 'filter_from_key') == nil, 'E filter_from_key restored after the error')

-- F: another mod's filter_from_key returns its own wrapper: not listed, the wrapper still reaches ACE
world(nil, true)
local h = hearthling(5000, 'player_1', 2, false)
local outF = think(h)
local listF = rawget(stonehearth_expanded_ace, '_req_component')
local nF = 0
for k, v in pairs(listF or {}) do if k ~= 0 and v then nF = nF + 1 end end
expect(nF == 0, 'F nothing listed when filter_from_key returns a wrapper: ' .. nF)
expect(outF and W.wrapped and next(W.wrapped) and outF.filter_fn == select(2, next(W.wrapped)), 'F the foreign wrapper is the think output')
expect(stonehearth_expanded_ace._pi_filter_native.other == 1 and has('not ACE\'s closure'), 'F counted and logged once')

print(string.format('pi_filter_native_test: %s (%d failures)%s', fails == 0 and 'PASS' or 'FAIL', fails, MUTATION and (' [mutation ' .. MUTATION .. ']') or ''))
os.exit(fails == 0 and 0 or 1)
