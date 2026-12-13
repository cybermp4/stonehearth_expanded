-- Offline test for stonehearth_expanded_bugfix rescue_firepit_filter (on by default, GAMEPLAY compatibility; 2026-12-10,
-- docs\roadmap_1.1.md "Rescue without a free bed"). Loads the REAL stock return_carried_citizen_to_hearth_site_action.lua,
-- material_to_filter_fn_action.lua and services/server/ai/compound_action_factory.lua, and the REAL
-- stonehearth_expanded_bugfix_server.lua. A mod's replacement of material_to_filter_fn is a stand-in written here with the
-- behaviour seen in Swamp Goblins' file (its code is not copied): stock's check plus "no placed items".
--  A. stock's material_to_filter_fn in place (no mod replaces it): "not needed", the fire-pit step is stock's object
--     unchanged (3 steps, the action has no start_thinking)
--  B. replaced by a mod: the stand-in rejects every placed fire pit (the bug: the step finds none); with the fix the
--     step's first think output is a filter that gives stock's answer for every test item (placed / iconic fire pit,
--     another player's, not a fire pit, a fire pit with more material tags, owner ''), under its own key (one filter
--     per player, the mod's cached filter untouched), stock's description; steps 2 and 3 are stock's own objects
--  C. switched off: not applied; a hearth-site step that is not stock's shape: not applied
-- Usage: luarun.exe <lua dll> rescue_firepit_filter_test.lua <stock return_carried_citizen_to_hearth_site_action.lua>
--        <stock material_to_filter_fn_action.lua> <stock compound_action_factory.lua> <stonehearth_expanded_bugfix_server.lua>
local HEARTH_PATH, FILTER_PATH, FACTORY_PATH, MOD_PATH = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local HEARTH_SRC, FILTER_SRC, FACTORY_SRC, MOD_SRC = read(HEARTH_PATH), read(FILTER_PATH), read(FACTORY_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local HEARTH_FILE = 'stonehearth/ai/actions/rescue/return_carried_citizen_to_hearth_site_action.lua'
local FILTER_FILE = 'stonehearth/ai/actions/material_to_filter_fn_action.lua'
local MOD_FILTER_FILE = 'some_mod/ai/actions/fixed_material_to_filter_fn_action.lua'

local W
local function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...)
         local o = setmetatable({}, cls)
         if cls.__init then cls.__init(o, ...) end
         return o
      end })
end
-- ai.ARGS.citizen:get_player_id(), ai.PREV.filter_fn ...: a placeholder records its path
local function placeholder(path)
   return setmetatable({ _path = path }, {
      __index = function(t, k) return placeholder(rawget(t, '_path') .. '.' .. tostring(k)) end,
      __call = function(t) return placeholder(rawget(t, '_path') .. '()') end })
end

-- the stand-in for a mod's material_to_filter_fn: stock's check, and placed items rejected (only an iconic form or an
-- item without forms passes), under stock's key as the mod's file does
local function mod_filter_fn(material, owner)
   return function(item)
      if not radiant.entities.is_material(item, material) then return false end
      if owner ~= '' and radiant.entities.get_player_id(item) ~= owner then return false end
      if item.form == 'root' then return false end
      return true
   end
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, filters = {}, made = 0 }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = nil
   _G.class = class
   _G._radiant = { om = { Entity = 'Entity' },
                   res = { convert_to_canonical_path = function(p)
                      if p == FILTER_FILE and opts.replaced then return MOD_FILTER_FILE end
                      return p
                   end } }
   _G.radiant = {
      class = class,
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      entities = {
         is_material = function(item, material)
            for tag in material:gmatch('%S+') do if not (item.materials or {})[tag] then return false end end
            return true
         end,
         get_player_id = function(item) return item.player end,
      },
      mods = { require = function(p) return nil end,
               load_script = function(p)
                  if p == HEARTH_FILE then return W.H end
                  error('not stubbed: ' .. tostring(p))
               end },
   }
   _G.stonehearth = { ai = {
      ARGS = placeholder('ARGS'), PREV = placeholder('PREV'), BACK = function(n) return placeholder('BACK(' .. n .. ')') end,
      create_activity = function(_, name, args) return { name = name, args = args or {} } end,
      filter_from_key = function(_, ns, key, fn)
         local k = ns .. '|' .. key
         if not W.filters[k] then W.filters[k] = fn; W.made = W.made + 1 end
         return W.filters[k]
      end,
   } }
   local Factory = assert(loadstring(FACTORY_SRC, '@stonehearth/services/server/ai/compound_action_factory.lua'))()
   stonehearth.ai.create_compound_action = function(_, cls) return Factory(cls) end
   W.H = assert(loadstring(opts.hearth_src or HEARTH_SRC, '@' .. HEARTH_FILE))()
   W.stock_seq = {}
   for i, a in ipairs(W.H._activity_sequence) do W.stock_seq[i] = a end
   if opts.replaced then      -- the mod's filter is made first (e.g. a pickup step thought before the rescue)
      stonehearth.ai:filter_from_key('stonehearth:material_to_filter_fn', 'material:firepit owner:player_1', mod_filter_fn('firepit', 'player_1'))
   end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- stock's filter for a player, from the real stock material_to_filter_fn action (its own cache key namespace)
local function stock_filter(owner)
   local saved = W.filters
   W.filters = {}
   local A = assert(loadstring(FILTER_SRC, '@' .. FILTER_FILE))()
   local out
   A.start_thinking(setmetatable({}, A), { set_debug_progress = function() end, set_think_output = function(_, o) out = o end },
                    nil, { material = 'firepit', owner = owner })
   W.filters = saved
   return out.filter_fn, out.description
end
local function items()
   return {
      { name = 'placed fire pit', materials = { firepit = true }, player = 'player_1', form = 'root' },
      { name = 'iconic fire pit', materials = { firepit = true }, player = 'player_1', form = 'iconic' },
      { name = 'town hearth (more tags)', materials = { firepit = true, stone = true, hearth = true }, player = 'player_1', form = 'root' },
      { name = 'other player fire pit', materials = { firepit = true }, player = 'player_2', form = 'root' },
      { name = 'bed', materials = { bed = true }, player = 'player_1', form = 'root' },
      { name = 'no-form fire pit', materials = { firepit = true }, player = 'player_1' },
   }
end
local function citizen(pid) return { get_player_id = function() return pid end } end
local function think(base, pid)
   local out
   base.start_thinking(setmetatable({}, base), { set_think_output = function(_, o) out = o end }, nil, { citizen = citizen(pid) })
   return out
end

-- A. stock's filter in place
world()
expect(has('rescue_firepit_filter: NOT applied (not needed (stonehearth\'s own material_to_filter_fn))'), 'A: not needed')
expect(#W.H._activity_sequence == 3, 'A: 3 steps')
for i = 1, 3 do expect(W.H._activity_sequence[i] == W.stock_seq[i], 'A: step ' .. i .. ' is stock\'s object') end
expect(rawget(W.H._base_action, 'start_thinking') == nil, 'A: no start_thinking')
expect(W.H._activity_sequence[1].name == 'stonehearth:material_to_filter_fn', 'A: step 1 stock')

-- B. replaced by a mod
world({ replaced = true })
expect(has('rescue_firepit_filter: on (stonehearth\'s material_to_filter_fn is ' .. MOD_FILTER_FILE), 'B: on')
expect(has('rescue_firepit_filter: applied'), 'B: applied')
local modf = W.filters['stonehearth:material_to_filter_fn|material:firepit owner:player_1']
local placed = items()[1]
expect(modf(placed) == false, 'B: the stand-in rejects a placed fire pit (the bug)')
local seq = W.H._activity_sequence
expect(#seq == 2 and seq[1] == W.stock_seq[2] and seq[2] == W.stock_seq[3], 'B: steps 2 and 3 are stock\'s own objects')
expect(seq[1].name == 'stonehearth:goto_entity_type' and seq[1].args.stop_distance == 6
       and rawget(seq[1].args.filter_fn, '_path') == 'PREV.filter_fn', 'B: the goto step reads PREV.filter_fn, stop_distance 6')
local base = W.H._base_action
expect(type(rawget(base, 'start_thinking')) == 'function', 'B: start_thinking set')
local o1 = think(base, 'player_1')
local sf, sdesc = stock_filter('player_1')
expect(o1.description == sdesc, 'B: stock\'s description: ' .. tostring(o1.description) .. ' / ' .. tostring(sdesc))
local n = 0
for _, it in ipairs(items()) do
   expect(o1.filter_fn(it) == sf(it), 'B: same answer as stock for ' .. it.name .. ': ' .. tostring(o1.filter_fn(it)) .. ' / ' .. tostring(sf(it)))
   n = n + 1
end
expect(o1.filter_fn(placed) == true, 'B: a placed fire pit passes')
local o2 = think(base, 'player_1')
expect(o2.filter_fn == o1.filter_fn, 'B: one filter per player (cached under its own key)')
expect(W.filters['stonehearth_expanded:rescue_firepit_filter|material:firepit owner:player_1'] == o1.filter_fn, 'B: own key')
expect(W.filters['stonehearth:material_to_filter_fn|material:firepit owner:player_1'] == modf, 'B: the mod\'s filter untouched')
local o3 = think(base, 'player_2')
local sf2 = stock_filter('player_2')
expect(o3.filter_fn ~= o1.filter_fn, 'B: another player, another filter')
for _, it in ipairs(items()) do expect(o3.filter_fn(it) == sf2(it), 'B: player_2 same as stock for ' .. it.name) end
local o4 = think(base, '')
local sf3 = stock_filter('')
for _, it in ipairs(items()) do expect(o4.filter_fn(it) == sf3(it), 'B: owner \'\' same as stock for ' .. it.name) end
expect(stonehearth_expanded_bugfix._rescue_firepit_filter() == 4, 'B: 4 thinks counted')

-- C. off; not stock's shape
world({ replaced = true, config = { ['mods.stonehearth_expanded_bugfix.rescue_firepit_filter'] = false } })
expect(has('rescue_firepit_filter: NOT applied (off ('), 'C: off')
expect(#W.H._activity_sequence == 3 and rawget(W.H._base_action, 'start_thinking') == nil, 'C: off: unchanged')
local changed = HEARTH_SRC:gsub("stop_distance = 6\n         }%)\n", "stop_distance = 6\n         })\n   :execute('stonehearth:run_effect', { effect = 'x' })\n", 1)
assert(changed ~= HEARTH_SRC, 'C: test setup: the stock file text changed')
world({ replaced = true, hearth_src = changed })
expect(has('rescue_firepit_filter: NOT applied (not applied: the hearth-site rescue step is not the stock one'), 'C: other shape: not applied')
expect(#W.H._activity_sequence == 4 and rawget(W.H._base_action, 'start_thinking') == nil, 'C: other shape unchanged')

print(string.format('PASS (0 failures; %d items compared with stock\'s filter, 3 players)', n))
