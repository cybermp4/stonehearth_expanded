-- Offline test for stonehearth_expanded_bugfix campaign_subtype_late (error path only; catalogue H4).
-- Loads the real stock 1.1.0.949 game_master/controllers/game_master.lua (set_campaign_completed, remove_campaign) and
-- game_master/controllers/util/campaign_category_manager.lua, then:
--  A. a campaign the save's map knows: set_campaign_completed leaves the same state as stock (completion, running list,
--     child nodes), 300 random completions
--  B. a save made with an old index, loaded with a newer one that has an added campaign: stock's completion raises
--     "table index is nil" and leaves it running; patched marks it complete under its subtype and removes it, one log
--     line; its arcs are recorded under that subtype too (2026-12-12; stock: none); get_subtype and the saved map stay
--     as stock (map unchanged); arcs of known campaigns: same as stock
--  C. a name in neither index: stock raises; patched skips the completion with a log line, nothing changes
--  D. off / moved: not applied
--  E. The other mod installed (D.0 2026-12-12): ours applies and holds CampaignCategoryManager:activate with a stock copy (the other mod's
--     pins the stock one and steps aside), or takes it from the twin if the other mod went first (a stand-in: our own
--     pass-through in a chunk named like the other mod's file); another mod's activate: ours stays out
-- Usage: luarun.exe <lua dll> campaign_subtype_late_test.lua <stock game_master.lua> <stock campaign_category_manager.lua>
--        <stonehearth_expanded_bugfix_server.lua>
local GM_PATH, CCM_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local GM_SRC, CCM_SRC, MOD_SRC = read(GM_PATH), read(CCM_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local OLD_INDEX = { campaigns = { combat = { goblin_war = 'f1' }, trader = { trader_camp = 'f2' } } }
local NEW_INDEX = { campaigns = { combat = { goblin_war = 'f1' }, trader = { trader_camp = 'f2' },
                                  ace_events = { firstbloom = 'f3' } } }
local W
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, index = NEW_INDEX }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.class = class
   _G.require = function(p)
      if p == 'lib.game_master.game_master_lib' then return {} end
      if p == 'services.server.game_master.controllers.node' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.radiant = {
      mixin = function(a, b) for k, v in pairs(b) do if type(v) == 'function' then a[k] = v end end end,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               table_indexof = function(t, v) for i, x in ipairs(t) do if x == v then return i end end return 0 end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end },
      resources = { load_json = function(uri) assert(uri == 'stonehearth:data:gm_index'); return W.index end },
      mods = { require = function(p)
         if p == 'stonehearth.services.server.game_master.controllers.game_master' then return W.GM end
         if p == 'stonehearth.services.server.game_master.controllers.util.campaign_category_manager' then return W.CCM end
         return nil
      end, load_script = function() error('not stubbed') end },
   }
   W.GM = assert(loadstring(opts.gm_src or GM_SRC, '@stonehearth/services/server/game_master/controllers/game_master.lua'))()
   W.CCM = assert(loadstring(CCM_SRC, '@stonehearth/services/server/game_master/controllers/util/campaign_category_manager.lua'))()
   W.stock_complete = W.GM.set_campaign_completed
   W.stock_arc = W.CCM.set_arc_completed
   W.stock_activate = W.CCM.activate
   if opts.before then
      opts.before(W)
   end
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- a game master whose campaign manager was created with `create_index`, then loaded with the current (new) index
local function game_master(create_index)
   local m = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, W.CCM)
   m:initialize()
   W.index = create_index
   m:create('gm')
   W.index = NEW_INDEX
   m:activate()
   local gm = setmetatable({ _sv = { _campaign_mgr = m, child_nodes = {} }, _log = nolog }, W.GM)
   return gm, m
end
local function start(gm, m, subtype, name)
   local node = { name = name }
   m:add_running_campaign(subtype, node)
   m:add_campaign_nodelist(subtype, { destroy = function() end })
   table.insert(gm._sv.child_nodes, node)
   return node
end
local function state(gm, m)
   local parts = {}
   for _, st in ipairs({ 'combat', 'trader', 'ace_events' }) do
      parts[#parts + 1] = st .. ':' .. tostring(m._sv.running_campaigns[st] ~= nil) .. '/' .. tostring(m:is_campaign_completed(st))
         .. '/' .. tostring(m._sv.campaigns[st] ~= nil)
   end
   return table.concat(parts, ' ') .. ' nodes=' .. #gm._sv.child_nodes
end

-- A
world()
expect(has('campaign_subtype_late: applied'), 'A: applied')
local seed = 5
local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
local KNOWN = { { 'combat', 'goblin_war' }, { 'trader', 'trader_camp' } }
for i = 1, 300 do
   local k = KNOWN[rnd(2)]
   local gm1, m1 = game_master(OLD_INDEX); local n1 = start(gm1, m1, k[1], k[2])
   local gm2, m2 = game_master(OLD_INDEX); local n2 = start(gm2, m2, k[1], k[2])
   if rnd(2) == 1 then start(gm1, m1, 'trader', 'trader_camp'); start(gm2, m2, 'trader', 'trader_camp') end
   local arc = ({ 'trigger', 'challenge', 'climax' })[rnd(3)]
   W.stock_arc(m1, k[2], arc)
   m2:set_arc_completed(k[2], arc)
   expect(m1._sv.campaign_completion[k[1]].arcs[arc] == true and m2._sv.campaign_completion[k[1]].arcs[arc] == true, 'A: arc recorded as stock')
   W.stock_complete(gm1, k[2], n1)
   W.GM.set_campaign_completed(gm2, k[2], n2)
   expect(state(gm1, m1) == state(gm2, m2), 'A: same state as stock: ' .. state(gm1, m1) .. ' / ' .. state(gm2, m2))
end
expect(not has('campaign_subtype_late: campaign'), 'A: nothing logged')

-- B: old save, new index, the added campaign finishes
local gm, m = game_master(OLD_INDEX)
start(gm, m, 'combat', 'goblin_war')
local late = start(gm, m, 'ace_events', 'firstbloom')
local ok, err = pcall(W.stock_complete, gm, 'firstbloom', late)
expect(not ok and tostring(err):find('table index is nil', 1, true), 'B: stock raises: ' .. tostring(err))
expect(m._sv.running_campaigns.ace_events ~= nil, 'B: stock leaves it running')
gm, m = game_master(OLD_INDEX)
start(gm, m, 'combat', 'goblin_war')
late = start(gm, m, 'ace_events', 'firstbloom')
m:set_arc_completed('firstbloom', 'trigger')
W.GM.set_campaign_completed(gm, 'firstbloom', late)
expect(m:is_campaign_completed('ace_events') == true, 'B: marked complete under its subtype')
expect(m._sv.running_campaigns.ace_events == nil and #gm._sv.child_nodes == 1, 'B: removed')
expect(m._sv.running_campaigns.combat ~= nil, 'B: the other campaign untouched')
expect(m:get_subtype('firstbloom') == nil and m._sv.node_name_to_subtype_map.firstbloom == nil, 'B: get_subtype and the saved map stay stock')
expect(m._sv.campaign_completion.ace_events.arcs.trigger == true, 'B: its arc recorded under its subtype (stock: none)')
expect(count('campaign_subtype_late: arc trigger of campaign firstbloom (added after this save was made) recorded under subtype ace_events') == 1, 'B: arc logged')
do   -- stock records no arc for it
   local _, m0 = game_master(OLD_INDEX)
   W.stock_arc(m0, 'firstbloom', 'trigger')
   expect(m0._sv.campaign_completion.ace_events == nil, 'B: stock records no arc for it')
   m0:set_arc_completed('nowhere', 'trigger')
   expect(next(m0._sv.campaign_completion) == nil, 'B: a name in no index: no arc, as stock')
end
expect(count('campaign_subtype_late: campaign firstbloom (added after this save was made) finished') == 1, 'B: one log line')

-- C: a name nobody knows
gm, m = game_master(OLD_INDEX)
start(gm, m, 'combat', 'goblin_war')
local before = state(gm, m)
expect(not pcall(W.stock_complete, gm, 'nowhere', {}), 'C: stock raises')
gm, m = game_master(OLD_INDEX)
start(gm, m, 'combat', 'goblin_war')
W.GM.set_campaign_completed(gm, 'nowhere', {})
expect(state(gm, m) == before and has('campaign_subtype_late: campaign nowhere finished but no game-master index lists it'), 'C: skipped, logged')

-- D
world({ config = { ['mods.stonehearth_expanded_bugfix.campaign_subtype_late'] = false } })
expect(W.GM.set_campaign_completed == W.stock_complete and has('campaign_subtype_late: NOT applied (off'), 'D: off')
world({ gm_src = '\n' .. GM_SRC })
expect(W.GM.set_campaign_completed == W.stock_complete and has('campaign_subtype_late: NOT applied (the campaign functions are not the stock ones'), 'D: moved')

-- E: the other mod installed
local function stock_span(fn)
   local info = debug.getinfo(fn, 'S')
   return info.source:find('campaign_category_manager.lua', 1, true) ~= nil and info.linedefined == 12 and info.lastlinedefined == 14
end
world({ other_mod = {} })
expect(has('campaign_subtype_late: applied') and W.GM.set_campaign_completed ~= W.stock_complete, 'E: applied with the other mod')
expect(has('campaign_subtype_late: holds CampaignCategoryManager:activate with a stock copy, so the other mod\'s fix steps aside'), 'E: activate held, logged')
expect(not stock_span(W.CCM.activate), 'E: activate is not stock\'s span any more (the twin\'s pin refuses it)')
gm, m = game_master(OLD_INDEX)
expect(m:get_gm_index() == NEW_INDEX and m._sv.node_name_to_subtype_map.firstbloom == nil, 'E: our activate loads the index as stock, writes no map entry')
late = start(gm, m, 'ace_events', 'firstbloom')
W.GM.set_campaign_completed(gm, 'firstbloom', late)
expect(m:is_campaign_completed('ace_events') == true, 'E: ours fixes the late campaign')
local v950_called = 0
world({ other_mod = {}, before = function(w)
   w.CCM.activate = assert(loadstring('local f, c = ...; return function(self, ...) c(); return f(self, ...) end',
         '@aoc/patches/v950_campaignmap.lua'))(w.CCM.activate, function() v950_called = v950_called + 1 end)
end })
expect(has('campaign_subtype_late: took CampaignCategoryManager:activate from the other mod\'s fix'), 'E: the other mod first: activate taken from the twin')
gm, m = game_master(OLD_INDEX)
expect(v950_called == 0 and m:get_gm_index() == NEW_INDEX, 'E: the twin no longer runs; the index is loaded')
world({ other_mod = {}, before = function(w)
   w.CCM.activate = assert(loadstring('local f = ...; return function(self, ...) return f(self, ...) end', '@other_mod/ccm.lua'))(w.CCM.activate)
end })
expect(W.GM.set_campaign_completed == W.stock_complete and has('campaign_subtype_late: NOT applied (CampaignCategoryManager:activate is held by'), 'E: another mod\'s activate: ours stays out')
world()
expect(W.CCM.activate == W.stock_activate, 'E: without the other mod activate is left alone')

print('PASS')
