-- Offline test for stonehearth_expanded_bugfix lent_worker_items (user report 2026-11-22: after a hearthling's "Working for" changes,
-- items it restocks / hauls end up owned by the other town). Runs the REAL stock functions, cut out of the real files at
-- their real line numbers (so the span guards see them as in the game):
--   stonehearth/ai/actions/put_carrying_in_backpack_action.lua (the whole file; run = 38-55)
--   radiant/modules/entities.lua pickup_item (944-984)
-- on a small model: towns A and B with inventories (adding an item sets its player id, as stock Inventory:_add_item_internal
-- does), a player without an inventory ('critters'), a hearthling with a carry block, a backpack (stock storage add_item:
-- the given owner's inventory, else the backpack's own town's) and a work player ("Working for").
--  A. the guard: applied by default; off with false; a moved function (either one) -> stands down (the other mod: applied), nothing replaced
--  B. the bug, stock vs fixed: (1) working for B with a home-town item in hand (after an old-town errand picked it up past the switch,
--     which itself drops the hands), the next pickup for the new town stows it under the new town; (2) switched back while carrying a work-town item; (3) a lent hearthling stows a
--     work-town item with no owner given (goes to its home town); (4) a lent hearthling's pickup without an owner
--  C. C1: 3000 random cases of a hearthling working for its own town (any item owner, unowned, a player without an
--     inventory; owner argument none / its town / ''): fixed == stock exactly. C2: 3000 lent cases: every difference is
--     one of the two fixed kinds
--  D. end to end: pickup for town A, "Working for" -> B, the next B pickup clears the hands into the backpack: the item
--     stays A's (stock: B's); and back
-- Usage: luarun.exe <lua dll> lent_worker_items_test.lua <stock put_carrying_in_backpack_action.lua>
--        <radiant modules/entities.lua> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation: 'nokeep' (the backpack no longer keeps the owner) / 'nowork' (no work-town default) - each must FAIL
local PCB_PATH, ENT_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PCB_SRC, ENT_SRC, MOD_SRC = read(PCB_PATH), read(ENT_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'nokeep' then
   MOD_SRC = MOD_SRC:gsub('            if stock_owner ~= item_owner then\n', '            if false then\n', 1)
elseif MUTATION == 'nowork' then
   MOD_SRC = MOD_SRC:gsub('            owner_player_id = work\n', '            owner_player_id = nil\n', 1)
end

-- the stock pickup_item, cut out at its real lines (944-984)
local function stock_pickup_src()
   local lines, i = {}, 0
   for l in (ENT_SRC .. '\n'):gmatch('([^\n]*)\n') do i = i + 1; lines[i] = l end
   assert(lines[944]:find('^function entities.pickup_item%('), 'entities.lua:944 is not pickup_item: ' .. tostring(lines[944]))
   assert(lines[984] == 'end', 'entities.lua:984 is not the end of pickup_item')
   local out = { 'local entities = ...' }
   for n = 2, 943 do out[n] = '' end
   for n = 944, 984 do out[n] = lines[n] end
   out[985] = 'return entities.pickup_item'
   return table.concat(out, '\n')
end
local PICKUP_SRC = stock_pickup_src()

local fails = 0
local W
local function expect(c, m) if not c then fails = fails + 1; print('FAIL ' .. m) end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- the model ---------------------------------------------------------------------------------------------------------------
local next_id = 0
local Ent = {}
Ent.__index = Ent
function Ent:get_id() return self._id end
function Ent:is_valid() return not self._dead end
function Ent:get_player_id() return self._player end
function Ent:set_player_id(p) self._player = p end
function Ent:get_uri() return self._uri or 'test:item' end
function Ent:get_component(n) return self._c[n] end
local function entity(player, uri)
   next_id = next_id + 1
   return setmetatable({ _id = next_id, _player = player, _uri = uri, _c = {} }, Ent)
end

local function make_inventory(player)
   local inv = { player = player, items = {}, containers = {} }
   function inv:add_item(item, storage)
      item._player = self.player                               -- as stock Inventory:_add_item_internal (set_player_id)
      self.items[item:get_id()] = item
      self.containers[item:get_id()] = storage
      return true
   end
   function inv:remove_item(id) self.items[id] = nil; self.containers[id] = nil end
   function inv:contains(item) return self.items[item:get_id()] ~= nil end
   return inv
end

local function carry_block(e)
   local cb = { carrying = nil }
   function cb:get_carrying() return self.carrying end
   function cb:set_carrying(it) self.carrying = it end
   e._c['stonehearth:carry_block'] = cb
   return cb
end
-- stock storage add_item's owner rule (storage_component.lua: the given owner's inventory, else the storage's own)
local function backpack(e, capacity)
   local s = { entity = e, items = {}, n = 0, capacity = capacity or 4 }
   function s:is_full() return self.n >= self.capacity end
   function s:add_item(item, force_add, owner_player_id)
      self.items[item:get_id()] = item
      self.n = self.n + 1
      local inv = W.inv[self.entity:get_player_id()]
      if owner_player_id and owner_player_id ~= '' then
         inv = W.inv[owner_player_id] or inv
      end
      if inv then inv:add_item(item, self.entity) end
      W.adds[#W.adds + 1] = tostring(owner_player_id)
      return true
   end
   e._c['stonehearth:storage'] = s
   return s
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, adds = {}, aborts = {}, config = opts.config or {} }
   W.config['mods.stonehearth_expanded_bugfix.animal_despawn'] = W.config['mods.stonehearth_expanded_bugfix.animal_despawn'] or false
   W.inv = { A = make_inventory('A'), B = make_inventory('B') }   -- 'critters' has none
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod
   _G.stonehearth_ace = nil
   local nolog = setmetatable({}, { __index = function() return function() end end })
   _G.stonehearth = {
      ai = { NIL = {} },
      inventory = { get_inventory = function(_, p) if type(p) ~= 'string' then p = p and p:get_player_id() end return W.inv[p] end },
      town = { get_town = function() return nil end },
   }
   local function class() local c = {}; c.__index = c; return c end
   _G.class = class
   local entities = {
      get_player_id = function(e) return e and e._player or '' end,
      set_player_id = function(e, p) if type(p) ~= 'string' then p = p:get_player_id() end e._player = p end,
      get_work_player_id = function(e) return e._work or e._player end,
      get_carrying = function(e) local cb = e._c['stonehearth:carry_block']; return cb and cb:get_carrying() end,
      remove_carrying = function(e)
         local cb = e._c['stonehearth:carry_block']
         local it = cb and cb:get_carrying()
         if it then cb:set_carrying(nil); if it:is_valid() then return it end end
      end,
   }
   _G.radiant = {
      class = class,
      check = { is_entity = function(e) assert(getmetatable(e) == Ent, 'not an entity') end },
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = entities,
      mods = { require = function() return nil end,
               load_script = function(p)
                  if p == 'stonehearth/ai/actions/put_carrying_in_backpack_action.lua' then return W.PCB end
                  error('not stubbed: ' .. tostring(p))
               end },
   }
   W.PCB = assert(loadstring(opts.pcb_src or PCB_SRC, '@stonehearth/ai/actions/put_carrying_in_backpack_action.lua'))()
   W.stock_run = W.PCB.run
   entities.pickup_item = assert(loadstring(opts.pickup_src or PICKUP_SRC, '@radiant/modules/entities.lua'))(entities)
   W.stock_pickup = entities.pickup_item
   local ok, err = pcall(function()
      assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   end)
   if not ok then print('(mod load: ' .. tostring(err) .. ')') end
end

-- one hearthling: home town `home`, working for `work`, with a backpack and hands
local function hearthling(home, work)
   local h = entity(home)
   h._work = work
   carry_block(h)
   backpack(h)
   return h
end
local function carry(h, item) h._c['stonehearth:carry_block'].carrying = item end
local AI = { abort = function(_, why) W.aborts[#W.aborts + 1] = why end }
local function stow(h, owner) W.PCB.run(W.PCB, AI, h, { owner_player_id = owner }) end
local function where(item)   -- 'A' / 'B' / '-' : which inventory holds it
   local r = {}
   for _, p in ipairs({ 'A', 'B' }) do if W.inv[p]:contains(item) then r[#r + 1] = p end end
   return #r > 0 and table.concat(r, '+') or '-'
end

-- A ------------------------------------------------------------------------------------------------------------------------
world()
expect(has('lent_worker_items: applied'), 'A: applied by default')
expect(W.PCB.run ~= W.stock_run and radiant.entities.pickup_item ~= W.stock_pickup, 'A: both replaced')
world({ config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
expect(has('lent_worker_items: NOT applied (off (mods.stonehearth_expanded_bugfix.lent_worker_items = false; default true))'), 'A: off when set false')
expect(W.PCB.run == W.stock_run and radiant.entities.pickup_item == W.stock_pickup, 'A: off -> both stock')
world({ config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = 'off' } })
expect(has('lent_worker_items: NOT applied (off'), 'A: "off" (the switch rule) is off')
world({ other_mod = {} })
expect(has('lent_worker_items: applied') and W.PCB.run ~= W.stock_run, 'A: the other mod: applied (the other mod has no fix of this bug)')
world({ pcb_src = '\n' .. PCB_SRC })
expect(has('lent_worker_items: NOT applied (PutCarryingInBackpack:run is not the stock one') and W.PCB.run == W.stock_run
       and radiant.entities.pickup_item == W.stock_pickup, 'A: moved put_carrying_in_backpack -> nothing replaced')
world({ pickup_src = PICKUP_SRC:gsub('^local entities = %.%.%.\n', 'local entities = ...\n\n', 1) })
expect(has('lent_worker_items: NOT applied (radiant.entities.pickup_item is not the stock one') and W.PCB.run == W.stock_run
       and radiant.entities.pickup_item == W.stock_pickup, 'A: moved pickup_item -> nothing replaced')
print('A ok (default on; off; the other mod; moved functions stand down)')

-- B: the four ways an item went to the wrong town, stock vs fixed -----------------------------------------------------------
local function case_switch_carried(fixed)          -- (1) home item in hand, "Working for" -> B, next B pickup clears the hands
   world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
   local h = hearthling('A', 'A')
   local x = entity('A'); W.inv.A:add_item(x)
   carry(h, x)
   h._work = 'B'   -- now working for B with a home-town item in hand (stock drops the hands at the switch itself, work_order_component.lua:178-180; this arises when the old errand picks one up before its async abort)
   stow(h, 'B')                                     -- clear_carrying_now { owner_player_id = work town } -> backpack
   return x._player, where(x)
end
local function case_switch_back(fixed)             -- (2) work-town item in hand, switched back to the home town
   world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
   local h = hearthling('A', 'B')
   local y = entity('B')                            -- picked up for B: stock took it out of B's inventory (carrier is A's)
   carry(h, y)
   h._work = 'A'
   stow(h, 'A')
   return y._player, where(y)
end
local function case_no_owner(fixed)                -- (3) lent hearthling stows a work-town item, no owner passed
   world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
   local h = hearthling('A', 'B')
   local z = entity('B')
   carry(h, z)
   stow(h, nil)                                     -- stonehearth.ai:pickup_item -> prepare_to_pickup_item without owner
   return z._player, where(z)
end
local function case_pickup_default(fixed)          -- (4) lent hearthling's pickup without an owner (e.g. teardown resource)
   world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
   local h = hearthling('A', 'B')
   local w = entity('B'); W.inv.B:add_item(w)
   local u = entity('')                             -- an unowned item too
   radiant.entities.pickup_item(h, w)
   local w_owner = w._player
   h._c['stonehearth:carry_block'].carrying = nil
   radiant.entities.pickup_item(h, u)
   return w_owner .. '/' .. u._player, where(w)
end
local p, i
-- (stock Inventory:add_item never takes an item out of another town's inventory: it is then listed in both)
p, i = case_switch_carried(false); expect(p == 'B' and i == 'A+B', 'B1 stock: the home item went to the new town, listed by both (' .. p .. ', ' .. i .. ')')
p, i = case_switch_carried(true);  expect(p == 'A' and i == 'A', 'B1 fixed: the home item stays A\'s (' .. p .. ', ' .. i .. ')')
expect(has('lent_worker_items: an item put into a backpack kept its owner A (stock: B) (1 times)'), 'B1: log line')
p, i = case_switch_back(false);    expect(p == 'A' and i == 'A', 'B2 stock: the work-town item went to the home town (' .. p .. ')')
p, i = case_switch_back(true);     expect(p == 'B' and i == 'B', 'B2 fixed: stays B\'s, back in B\'s inventory (' .. p .. ', ' .. i .. ')')
p, i = case_no_owner(false);       expect(p == 'A' and i == 'A', 'B3 stock: no owner -> the home town (' .. p .. ')')
p, i = case_no_owner(true);        expect(p == 'B' and i == 'B', 'B3 fixed: stays B\'s (' .. p .. ', ' .. i .. ')')
p, i = case_pickup_default(false); expect(p == 'A/A', 'B4 stock: pickups without an owner go to the home town (' .. p .. ')')
p, i = case_pickup_default(true);  expect(p == 'B/B', 'B4 fixed: to the town it works for (' .. p .. ')')
expect(has('lent_worker_items: a pickup without an owner by a hearthling working for B goes to that town (stock: its home town A) (1 times)'), 'B4: log line')
print('B ok (switch with an item in hand, switch back, no owner, pickup default: stock wrong, fixed right)')

-- C: no change where there is no bug -----------------------------------------------------------------------------------------
math.randomseed(4711)
local PLAYERS = { 'A', 'B' }
local OWNERS = { 'A', 'B', '', 'critters' }
local function pick(t) return t[math.random(#t)] end
local function owner_of(s) return (s:match('^([^:]*)')) end
-- one random pickup + stow, stock and fixed (same ids); arg = false means nil (no owner passed)
local function both(home, work, item_owner, arg, in_inv)
   if arg == false then arg = nil end
   local results = {}
   for _, fixed in ipairs({ false, true }) do
      world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
      next_id = 1000
      local h = hearthling(home, work)
      local it = entity(item_owner)
      if in_inv and W.inv[item_owner] then W.inv[item_owner]:add_item(it) end
      local ok = radiant.entities.pickup_item(h, it, nil, arg)
      local after_pickup = it._player .. ':' .. where(it)
      stow(h, arg)
      results[#results + 1] = { ok = ok, pick = after_pickup, final = it._player .. ':' .. where(it) }
   end
   return results[1], results[2], arg
end
-- C1: hearthlings working for their own town, with the owner arguments they get (none, their town, ''): identical
local c1 = 0
for k = 1, 3000 do
   local home = pick(PLAYERS)
   local s, f = both(home, home, pick(OWNERS), pick({ false, home, '' }), math.random(2) == 1)
   c1 = c1 + 1
   expect(s.ok == f.ok and s.pick == f.pick and s.final == f.final,
         'C1 ' .. k .. ': differs (' .. s.pick .. ' -> ' .. s.final .. ' vs ' .. f.pick .. ' -> ' .. f.final .. ')')
end
-- C2: lent hearthlings (home ~= work), owner argument none / the work town / '': any difference is one of the two fixed
-- kinds: a pickup without an owner of a foreign item goes to the work town; a stow keeps an owned item's town
local c2, d_pick, d_stow = 0, 0, 0
for k = 1, 3000 do
   local home = pick(PLAYERS)
   local work = home == 'A' and 'B' or 'A'
   local item_owner = pick(OWNERS)
   local s, f, arg = both(home, work, item_owner, pick({ false, work, '' }), math.random(2) == 1)
   c2 = c2 + 1
   if s.pick ~= f.pick then
      d_pick = d_pick + 1
      expect(arg == nil and item_owner ~= home and owner_of(s.pick) == home and owner_of(f.pick) == work,
            'C2 ' .. k .. ': pickup differs in another way (' .. s.pick .. ' vs ' .. f.pick .. ')')
   end
   local fo = owner_of(f.pick)
   if fo ~= '' and W.inv[fo] then
      if owner_of(f.final) ~= fo then expect(false, 'C2 ' .. k .. ': fixed changed an owned item\'s town at the stow (' .. f.pick .. ' -> ' .. f.final .. ')') end
      if owner_of(s.final) ~= owner_of(s.pick) then d_stow = d_stow + 1 end
   elseif s.pick == f.pick then
      expect(s.final == f.final, 'C2 ' .. k .. ': stow of an unowned item differs (' .. s.final .. ' vs ' .. f.final .. ')')
   end
end
expect(d_pick > 0 and d_stow > 0, 'C2: both kinds seen')
print(string.format('C ok (C1 %d own-town cases identical to stock; C2 %d lent cases: %d pickups to the work town, %d stows where stock changed the town)',
      c1, c2, d_pick, d_stow))
-- D: end to end -----------------------------------------------------------------------------------------------------------------
for _, fixed in ipairs({ false, true }) do
   world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.lent_worker_items'] = false } })
   local h = hearthling('A', 'A')
   local x = entity('A'); W.inv.A:add_item(x)
   radiant.entities.pickup_item(h, x, nil, 'A')    -- restocking for A
   h._work = 'B'                                    -- "Working for" -> B
   stow(h, 'B')                                     -- B's next pickup: prepare_to_pickup_item -> clear_carrying_now(B)
   local after_b = x._player
   -- the backpack is later emptied and the item restocked by whoever owns it; then the same back: B's item, switch to A
   local y = entity('B'); W.inv.B:add_item(y)
   h._c['stonehearth:carry_block'].carrying = nil
   radiant.entities.pickup_item(h, y, nil, 'B')    -- restocking for B
   h._work = 'A'
   stow(h, 'A')
   local after_a = y._player
   if fixed then
      expect(after_b == 'A' and after_a == 'B' and where(y) == 'B', 'D fixed: both items keep their towns (' .. after_b .. ', ' .. after_a .. ')')
   else
      expect(after_b == 'B' and after_a == 'A', 'D stock: both items change town (' .. after_b .. ', ' .. after_a .. ')')
   end
end
print('D ok (end to end: stock hands both items over, fixed keeps them)')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
