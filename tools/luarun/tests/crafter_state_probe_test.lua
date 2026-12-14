-- crafter_state_probe_test.lua - offline check of tools\crafter_state_probe.lua (issue #19, second report): on a stub town
-- with three crafters - a live loop waiting for an order, a live loop collecting ingredients, and a crafter whose loop
-- thread ended (handle kept, no live thread) - sample() names each phase and LOOP GONE, the order list shows stuck and
-- reserved orders, and the thread-exit logger names the crafter and still runs the stock handler.
-- Usage: luarun.exe <lua dll> crafter_state_probe_test.lua tools/crafter_state_probe.lua
local probe_path = (arg and arg[1]) or 'tools/crafter_state_probe.lua'
local fails = 0
local function check(ok, what) if not ok then fails = fails + 1; print('FAIL ' .. what) else print('ok   ' .. what) end end

local clock = 0
local function entity(id, name, job)
   local e = { id = id, comps = {} }
   function e:get_id() return self.id end
   function e:get_component(c) return self.comps[c] end
   function e:get_uri() return 'stonehearth:' .. name end
   e.name, e.job = name, job
   e.comps['stonehearth:job'] = { get_job_uri = function() return 'stonehearth:jobs:' .. job end, get_current_job_level = function() return 2 end }
   e.comps['stonehearth:work_order'] = { is_work_order_enabled = function() return true end }
   e.comps['stonehearth:ai'] = { _run_stack = { get_size = function() return 2 end,
      get = function(_, i) return { get_activity = function() return i == 0 and 'stonehearth:top' or 'stonehearth:haul' end } end } }
   return e
end
local cook, smith, weaver = entity(11, 'Cook', 'cook'), entity(12, 'Smith', 'blacksmith'), entity(13, 'Weaver', 'weaver')
local oven = { _sv = { id = 5, condition = { type = 'make', amount = 1, remaining = 1 }, enabled = true, curr_crafter_id = 11 } }
function oven:get_recipe() return { recipe_name = 'oven', ingredients = { { material = 'stone resource', count = 3 }, { uri = 'stonehearth:furniture:table', count = 1 } } } end
function oven:get_id() return 5 end
function oven:get_crafting_status() return true end
local pick = { _sv = { id = 6, condition = { type = 'make', amount = 2, remaining = 2 }, enabled = true } }
function pick:get_recipe() return { recipe_name = 'iron pickaxe' } end
function pick:get_id() return 6 end
local lists = {
   cook = { _sv = { orders = { oven }, secondary_orders = {} }, _stuck_orders = {} },
   blacksmith = { _sv = { orders = { pick }, secondary_orders = {} }, _stuck_orders = { [6] = true } },
   weaver = { _sv = { orders = {}, secondary_orders = {} }, _stuck_orders = {} },
}
local function crafter_comp(curr_order)
   local cc = { _sv = { curr_order = curr_order }, _orchestrator = { destroy = function() end } }
   function cc:get_first_item_data() return nil end
   return cc
end
cook.comps['stonehearth:crafter'] = crafter_comp(oven)
smith.comps['stonehearth:crafter'] = crafter_comp(nil)
weaver.comps['stonehearth:crafter'] = crafter_comp(nil)
rawset(cook.comps['stonehearth:crafter'], '_missing_ingredient_timer', {})

local stock_exit_calls = 0
local Town = {}
Town.__index = Town
function Town:_handle_orchestrator_thread_exit(thread_id)
   stock_exit_calls = stock_exit_calls + 1
   self._thread_orchestrators[thread_id] = nil
end
local town = setmetatable({ _thread_orchestrators = {
   [101] = { { _crafter = smith, _waiting_for_order = true } },
   [102] = { { _crafter = cook }, { _task = { _activity = 'stonehearth:collect_ingredient', _state = 'started' } } },
   -- (the weaver's thread 103 already ended: no entry, the crafter still has its handle)
} }, Town)

local listeners = {}
radiant = {
   entities = { get_custom_name = function(e) return e.name end,
      get_world_grid_location = function(e) return e.loc end,
      get_component_data = function(uri, c) if uri == 'stonehearth:furniture:table' then return { iconic_form = 'stonehearth:furniture:table:iconic' } end end },
   events = { listen = function(e, name, fn) listeners[#listeners + 1] = { e = e, name = name, fn = fn }; return { destroy = function() end } end },
}
stonehearth = {
   calendar = { get_elapsed_time = function() return clock end },
   town = { get_town = function() return town end },
   population = { get_population = function() return { get_citizens = function()
      return { each = function() local l, i = { cook, smith, weaver }, 0; return function() i = i + 1; if l[i] then return i, l[i] end end end }
   end } end },
   job = { get_job_info = function(_, _, uri) local j = uri:match(':([%w_]+)$'); return { get_order_list = function() return lists[j] end } end },
}
-- ingredients(): two stones on the ground (one leased by the smith), one in a stockpile; the iconic table form; no other uri
local function item(id, uri, loc) return { id = id, uri = uri, loc = loc, is_valid = function() return true end, get_id = function(s) return s.id end, get_uri = function(s) return s.uri end } end
local stone1, stone2, stone3 = item(201, 'stonehearth:resources:stone:hunk_of_stone', { x = 5, y = 10, z = 7 }),
      item(202, 'stonehearth:resources:stone:hunk_of_stone', { x = 6, y = 10, z = 7 }), item(203, 'stonehearth:resources:stone:hunk_of_stone', nil)
local pile = item(300, 'stonehearth:stockpile', { x = 40, y = 30, z = 2 })
cook.loc = { x = 1, y = 10, z = 1 }
local data = { ['stonehearth:resources:stone:hunk_of_stone'] = { count = 3, items = { [201] = stone1, [202] = stone2, [203] = stone3 } } }
stonehearth.inventory = { get_inventory = function() return {
   get_item_tracker = function(_, name) if name == 'stonehearth:usable_item_tracker' then return { get_tracking_data = function() return {
      contains = function(_, k) return data[k] ~= nil end, get = function(_, k) return data[k] end } end } end end,
   container_for = function(_, it) if it == stone3 then return pile end end } end }
stonehearth.catalog = { get_material_object = function(_, m) return { get_id = function() return m == 'stone resource' and 7 or 8 end } end,
   get_materials_to_matching_uris = function() return { [7] = { ['stonehearth:resources:stone:hunk_of_stone'] = true } } end }
stonehearth.ai = { get_ai_lease_owner = function(_, it) if it == stone2 then return smith end end }

local chunk = assert(loadfile(probe_path))
check(chunk() == 'OK crafter state probe loaded', 'probe loads')
local M = rawget(_G, '__stonehearth_expanded_cs')
local r = M.setup()
check(r:find('OK 3 crafters watched, thread exits logged', 1, true) ~= nil, 'setup: 3 crafters, exit hook (' .. r .. ')')
clock = 120
local s = M.sample()
print(s)
check(s:find('3 crafters, 1 loops gone', 1, true) ~= nil, 'sample: 3 crafters, 1 loop gone')
check(s:find('Smith#12 blacksmith L2: loop waiting for an order [thread 101]', 1, true) ~= nil, 'smith: waiting for an order')
check(s:find('Cook#11 cook L2: loop collecting ingredients (collect_ingredient) [thread 102]; order oven (crafting)', 1, true) ~= nil, 'cook: collecting, order oven')
check(s:find('clock on', 1, true) ~= nil, 'cook: clock on')
check(s:find('Weaver#13 weaver L2: LOOP GONE (handle, no live thread)', 1, true) ~= nil, 'weaver: LOOP GONE')
check(s:find('cook: 1 orders: oven 1/1 by #11', 1, true) ~= nil, 'cook order list: oven reserved by the cook')
check(s:find('blacksmith: 1 orders: iron pickaxe 2/2 STUCK', 1, true) ~= nil, 'blacksmith order list: stuck pickaxe')
-- a loop thread ends: logged with the crafter, the stock handler still runs
town:_handle_orchestrator_thread_exit(101)
check(stock_exit_calls == 1, 'stock exit handler ran')
local ev = M.events_text(1)
check(ev:find('ORCHESTRATOR THREAD 101 ENDED: Smith#12 blacksmith (stack 1)', 1, true) ~= nil, 'exit logged: ' .. ev)
check(M.sample():find('2 loops gone', 1, true) ~= nil, 'after the exit: 2 loops gone')
-- the ingredient events are logged
for _, l in ipairs(listeners) do
   if l.e == cook and l.name == 'stonehearth:entity:abort_looking_for_ingredients' then l.fn({}) end
end
check(M.events_text(2):find('Cook#11 cook abort_looking_for_ingredients', 1, true) ~= nil, 'clock firing logged')
-- ingredients(): the cook's oven needs 3 stone (3 usable, in 2 places: 2 on the ground, one leased by the smith; 1 in a
-- stockpile) and a table (none)
local ing = M.ingredients()
print(ing)
check(ing:find('Cook#11 cook @1,10,1: oven', 1, true) ~= nil, 'ingredients: the cook, his place, his order')
check(ing:find('needs 3 stone resource: 3 usable', 1, true) ~= nil, 'ingredients: 3 usable stones counted')
check(ing:find('needs 3 stone resource: 3 usable in 2 places: 2 ground y=10 x 5..6 z 7..7, 1 leased [resources:stone:hunk_of_stone]; 1 stockpile#300 @40,30,2 [resources:stone:hunk_of_stone]', 1, true) ~= nil,
      'ingredients: grouped by place - 2 on the ground at y=10 (their box, 1 leased), 1 in a stockpile (its place)')
check(ing:find('needs 1 stonehearth:furniture:table: 0 usable', 1, true) ~= nil, 'ingredients: no table (its iconic form looked up)')
check(select(2, ing:gsub('\n   needs', '')) == 2, 'ingredients: only the cook has an order with a recipe')
-- reach: from the cook, the stockpile is reachable, the ground place is not (the stub pathfinder answers later, as A* does)
local pending = {}
cook.comps['stonehearth:pathfinder'] = { find_path_to_entity = function(_, from, it, solved, exhausted)
   pending[#pending + 1] = function() if it == stone3 then solved({ get_distance = function() return 42 end }) else exhausted() end end
   return { destroy = function() end } end }
radiant.entities.get_world_location = function(e) return e.loc end
local rs = M.reach_start('cook')
check(rs == 'OK 2 searches from Cook#11 cook @1,10,1', 'reach: 2 places searched from the cook (' .. rs .. ')')
check(M.reach_text():find('2 still searching', 1, true) ~= nil, 'reach: nothing back yet')
for _, f in ipairs(pending) do f() end
local rt = M.reach_text()
print(rt)
check(rt:find('0 still searching', 1, true) ~= nil, 'reach: all back')
check(rt:find('ground y=10: NOT reachable (search exhausted)', 1, true) ~= nil, 'reach: the ground place is not reachable')
check(rt:find('stockpile#300: reachable (path 42)', 1, true) ~= nil, 'reach: the stockpile is, with its path length')
check(M.reach_start('weaver') == 'FAIL no crafter with an order to walk from', 'reach: a job with no order: no walker')
print(fails == 0 and 'PASS crafter_state_probe_test' or ('FAILED crafter_state_probe_test: ' .. fails))
if fails > 0 then error('crafter_state_probe_test failed') end
