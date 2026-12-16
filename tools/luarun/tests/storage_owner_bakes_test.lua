-- Offline test for three base-game fixes baked into our patched stock files (RC 3, round 3, package P3), with the shared
-- helper patches\smod_new\stonehearth\stonehearth_expanded\baked.lua:
--   storage_replaced_tracker (no switch)  components/storage/storage_component.lua :61, :75, :77, :84
--   storage_owner_change (switch)         components/storage/storage_component.lua :688, :699, :705, :711 and
--                                         components/stockpile/stockpile_component.lua :380, :392
--   alternate_form_remove (no switch)     services/server/inventory/inventory.lua :1055, :1063, :1068
--   container_for (no switch)             services/server/inventory/inventory.lua :999 (part G)
--  A. each file: stock's line count, only the listed lines differ, every function head and end at stock's line;
--  B. stock's and the patched file, each loaded whole in a chunk named like the game file, on the same scripted inputs:
--     a load (restore, the controllers' activate, radiant:game_loaded); a storage and a stockpile moving A -> B -> A (stock
--     asserts on the way back and leaves the storage listed in the old inventory); an item added while its other form is
--     in the inventory (stock keeps both);
--  C. storage_owner_change off (0, "0", "off", false, "false"): stock's behaviour;
--  D. stonehearth_expanded_bugfix storage_count_repair (the REAL mod file) wraps the patched restore: both fixes run;
--     the switch-less helper is what the slot check reports, so the wrapper costs no "NOT in its slot" line;
--  E. the slot check: a twin file's function over a patched slot is taken back (switch on) or left (switch off); a
--     function from a chunk with no name (the game's loadstring drops chunk names) or another mod's file is left;
--  F. with ACE 0.9.6.23 (when its folder is given): ACE's Inventory:add_item and _on_parent_changed (which replace stock's in
--     ACE games) over the patched files: the owner change is still clean.
-- Usage: luarun.exe <lua dll> storage_owner_bakes_test.lua <stock stonehearth dir> <patched dir (patches\smod)> <baked.lua>
--        <stonehearth_expanded_bugfix_server.lua> [<ACE dir> | -] [mutation]
--   mutation (each must FAIL): tracker_kept (the replaced tracker not destroyed) | destroy_now (destroyed in restore,
--   before the load activates it) | remove_storage_left (the stockpile still calls remove_storage) | storage_listed (the
--   old inventory keeps the storage) | container_kept (the old container entry kept) | altform_entity (the entity passed
--   to remove_item again) | destroyed_item (container_for asks a destroyed item for its id)
local STOCK_DIR, PATCHED_DIR, BAKED_PATH, BUGFIX_PATH, ACE_DIR, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
assert(STOCK_DIR and PATCHED_DIR and BAKED_PATH and BUGFIX_PATH, 'usage: see the header')
if ACE_DIR == '-' then ACE_DIR = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SC_REL, SP_REL, INV_REL = 'stonehearth/components/storage/storage_component.lua', 'stonehearth/components/stockpile/stockpile_component.lua',
      'stonehearth/services/server/inventory/inventory.lua'
local SRC = {
   stock = { sc = read(STOCK_DIR .. '/components/storage/storage_component.lua'), sp = read(STOCK_DIR .. '/components/stockpile/stockpile_component.lua'),
             inv = read(STOCK_DIR .. '/services/server/inventory/inventory.lua') },
   patched = { sc = read(PATCHED_DIR .. '/' .. SC_REL), sp = read(PATCHED_DIR .. '/' .. SP_REL), inv = read(PATCHED_DIR .. '/' .. INV_REL) },
}
local BAKED_SRC, BUGFIX_SRC = read(BAKED_PATH), read(BUGFIX_PATH)
local function mutate(which, from, to)
   local src = SRC.patched[which]
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   SRC.patched[which] = src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local A_SRC = { sc = SRC.patched.sc, sp = SRC.patched.sp, inv = SRC.patched.inv }   -- part A reads the files as they are
if MUTATION == 'tracker_kept' then
   mutate('sc', 'e[2]:destroy() return true end)', 'return true end)')
elseif MUTATION == 'destroy_now' then
   mutate('sc', 'table.insert(stonehearth_expanded_replaced_trackers, { storage, tracker })', 'pcall(tracker.destroy, tracker)')
elseif MUTATION == 'remove_storage_left' then
   mutate('sp', 'then inventory:remove_stockpile(self._entity)', 'then inventory:remove_storage(self._entity)')
elseif MUTATION == 'storage_listed' then
   mutate('sc', 'then old_inventory:remove_storage(self._entity:get_id())', 'then local _ = self._entity:get_id()')
elseif MUTATION == 'container_kept' then
   mutate('sc', 'then old_inventory:update_item_container(id, nil) end', 'then end')
elseif MUTATION == 'destroyed_item' then
   mutate('inv', 'return item and item:is_valid() and self._container_for', 'return self._container_for')
elseif MUTATION == 'altform_entity' then
   mutate('inv', 'self:remove_item(iconic:get_id())', 'self:remove_item(iconic)')
   mutate('inv', 'self:remove_item(root:get_id())', 'self:remove_item(root)')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local noop = function() end

-- A: the files ----------------------------------------------------------------------------------------------------------------
do
   local want = { sc = '2,61,75,77,84,688,699,705,711', sp = '10,380,392', inv = '12,999,1055,1063,1068' }
   for _, k in ipairs({ 'sc', 'sp', 'inv' }) do
      local S, P = lines_of(SRC.stock[k]), lines_of(A_SRC[k])
      expect(#S == #P, 'A ' .. k .. ': same line count (' .. #S .. ' / ' .. #P .. ')')
      local differ = {}
      for i = 1, math.max(#S, #P) do if S[i] ~= P[i] then differ[#differ + 1] = i end end
      expect(table.concat(differ, ',') == want[k], 'A ' .. k .. ': only lines ' .. want[k] .. ' differ (' .. table.concat(differ, ',') .. ')')
      local moved = 0
      for i, l in ipairs(S) do
         if (l:match('^function ') or l:match('^local function ') or l:match('^end')) and P[i] ~= l then moved = moved + 1 end
      end
      expect(moved == 0, 'A ' .. k .. ': every function head and end at stock\'s line (' .. moved .. ' moved)')
      for i, l in ipairs(P) do
         if l ~= S[i] then
            expect(not l:lower():find('aoc', 1, true) and not l:find('V%-%d') and not l:find('[\128-\255]'),
                   'A ' .. k .. ':' .. i .. ': no other mod\'s name or fix number, ASCII only')
         end
      end
   end
end

-- the world -------------------------------------------------------------------------------------------------------------------
local W
local Ent = {}
Ent.__index = Ent
function Ent:get_id() return self.id end
function Ent:is_valid() return not self.dead end
function Ent:get_component(n) return self.comps and self.comps[n] end
function Ent:get_uri() return self.uri or 'item' end
function Ent:get_player_id() return self.player_id end
local function ent(id, f) f = f or {}; f.id = id; return setmetatable(f, Ent) end

local EF = {                                                          -- lib.entity_forms.entity_forms_lib
   get_forms = function(e) if e.forms then return e.forms[1], e.forms[2] end return nil end,
   get_in_world_form = function(e) return nil end,
}
local function class() local c = {}; c.__index = c; return c end

-- one game Lua state: fakes, the REAL baked.lua, then the given storage / stockpile / inventory files, whole, named as in game
local function world(which, opts)
   opts = opts or {}
   W = { log = {}, listen = {}, loop = {}, config = opts.config or {}, inv = {}, trackers = {}, quality = {}, listens_loaded = 0 }
   _G.stonehearth_ace = opts.ace and {} or nil
   _G.class = class
   _G.checks = noop
   _G._radiant = { dm = { TraceCategories = {} }, csg = { Cube3 = {}, Point2 = {}, Point3 = {}, Region3 = {} } }
   local nolog = setmetatable({}, { __index = function() return noop end })
   local constants = { storage = { DROP_ALL_TIMEOUT = '1h' }, backpack = { MAX_CAPACITY = 8 } }
   _G.require = function(p)
      if p == 'stonehearth.stonehearth_expanded.baked' then
         if opts.no_helper then error('module not found: ' .. p) end
         if opts.nil_helper then return nil end                       -- the game's require answers nil for a missing module
         return W.baked
      end
      if p == 'lib.entity_forms.entity_forms_lib' then return EF end
      if p == 'radiant.lib.sv_table' then return { lock_field = noop } end
      if p == 'constants' or p == 'stonehearth.constants' then return constants end
      if p == 'radiant.modules.filtered_trace' or p == 'components.material.material' or p == 'services.server.inventory.desires_tracker'
         or p == 'services.server.inventory.restock_director' then return {} end
      error('unexpected require ' .. tostring(p))
   end
   _G.stonehearth = {
      inventory = { get_inventory = function(_, pid) return W.inv[pid] end },
      ai = { reconsider_entity = noop },
      score = { remove_entity_from_all_scores = noop },
   }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end, tostring = tostring },
      events = {
         listen = function(obj, ev, a, b)
            local l = { obj = obj, ev = ev, fn = function(...) if b then return b(a, ...) end return a(...) end }
            W.listen[#W.listen + 1] = l
            return { destroy = function() l.dead = true end }
         end,
         listen_once = function(obj, ev, a, b)
            if ev == 'radiant:game_loaded' then W.listens_loaded = W.listens_loaded + 1 end
            local l = { obj = obj, ev = ev, once = true, fn = function(...) if b then return b(a, ...) end return a(...) end }
            W.listen[#W.listen + 1] = l
            return { destroy = function() l.dead = true end }
         end,
         trigger = noop, trigger_async = noop,
      },
      entities = {
         get_player_id = function(e) return e.player_id end,
         set_player_id = function(e, p) e.player_id = p end,
         get_world_grid_location = function(e) return e.loc end,
         get_parent = function() return nil end,
         exists = function(e) return e ~= nil and e:is_valid() end,
      },
      on_game_loop_once = function(name, fn) W.loop[#W.loop + 1] = fn end,
      is_destroyed_controller = function(c) return type(c) == 'table' and c.lifetime_destroyed == true end,
      -- the controllers a storage makes: an inventory tracker as stock's (inventory_tracker.lua:30-48): restore keeps
      -- nothing, activate listens on stonehearth for item_quality_added, destroy releases it and destroys its controller
      create_controller = function(name, inner)
         if name == 'stonehearth:inventory_tracker' then
            local t = { _sv = { controller = inner }, items = {}, destroys = 0 }
            function t:add_item(item) self.items[#self.items + 1] = item:get_id() end
            function t:activate() W.quality[self] = true end
            function t:destroy()
               self.destroys = self.destroys + 1
               if self.raise then error('tracker destroy error') end
               W.quality[self] = nil
               if self._sv.controller then self._sv.controller.destroyed = true; self._sv.controller = nil end
            end
            W.trackers[#W.trackers + 1] = t
            return t
         end
         return { kind = name }
      end,
      mods = { require = function(p)
         if p == 'stonehearth.components.storage.storage_component' then return W.SC end
         return nil
      end, load_script = function(p) error('not stubbed: ' .. tostring(p)) end },
      resources = { get_mod_list = function() return { 'radiant', 'stonehearth' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
   }
   W.baked = assert(loadstring(BAKED_SRC, '@stonehearth/stonehearth_expanded/baked.lua'))()
   local src = SRC[which]
   W.SC = assert(loadstring(src.sc, '@' .. SC_REL))()
   W.SP = assert(loadstring(src.sp, '@' .. SP_REL))()
   W.INV = assert(loadstring(src.inv, '@' .. INV_REL))()
   if opts.bugfix then
      local ok, err = pcall(function()
         assert(loadstring(BUGFIX_SRC, '@stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_server.lua'))()
         for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' and l.obj == radiant then l.fn() end end
      end)
      if not ok then print('(bugfix mod load: ' .. tostring(err) .. ')') end
   end
   return W
end
local function fire(ev)
   for _, l in ipairs(W.listen) do
      if l.ev == ev and not l.dead then
         if l.once then l.dead = true end
         l.fn({})
      end
   end
end
local function game_loop() local fns = W.loop; W.loop = {}; for _, fn in ipairs(fns) do fn() end end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(s) local n = 0; for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end

local function new_inventory(pid)
   local sv = { player_id = pid, _items = {}, _container_for = {}, _storage = { shared = {}, private = {} }, _stockpiles = {} }
   local inv = setmetatable({ _sv = sv, _container_for = sv._container_for, _trackers = {}, _item_count = 0, _storage_to_filter_fn = {},
                              __saved_variables = { mark_changed = noop } }, { __index = W.INV })
   inv._update_item_count = function(self, n) self._item_count = n end
   inv._update_score_for_item = noop
   inv._check_public_storage_space = noop
   inv.set_storage_filter = function() return function() return true end end
   W.inv[pid] = inv
   return inv
end
local function new_storage(id, pid, items)
   local e = ent(id, { player_id = pid, loc = { x = 1, y = 2, z = 3 }, comps = {} })
   local sv = { items = {}, num_items = 0, is_public = true }
   for _, it in ipairs(items or {}) do sv.items[it.id] = it; sv.num_items = sv.num_items + 1 end
   local sc = setmetatable({ _sv = sv, _entity = e, _player_id = pid, _inventory = W.inv[pid], __saved_variables = { mark_changed = noop } },
                           { __index = W.SC })
   sc._on_contents_changed = noop
   sc._update_cancellable = noop
   e.comps['stonehearth:storage'] = sc
   return sc, e
end
local function listed(inv, e) return inv._sv._storage.shared[e:get_id()] ~= nil or inv._sv._storage.private[e:get_id()] ~= nil end

-- B/D: storage_replaced_tracker -------------------------------------------------------------------------------------------
-- a load as ScriptHost::LoadGame runs it: every saved controller and component is restored first (the storage's saved
-- tracker comes back in _sv.item_tracker), then restore, then every controller's activate, then radiant:game_loaded
local function load_case(which, opts)
   opts = opts or {}
   world(which, opts)
   local olds, scs = {}, {}
   for i = 1, opts.storages or 2 do
      local old = radiant.create_controller('stonehearth:inventory_tracker', radiant.create_controller('stonehearth:basic_inventory_tracker'))
      local items = { ent(100 * i + 1), ent(100 * i + 2) }
      local sc = new_storage(10 + i, 'player_1', items)
      sc._sv.item_tracker = old
      if opts.no_tracker then sc._sv.item_tracker = nil end
      olds[i], scs[i] = old, sc
   end
   for _, sc in ipairs(scs) do sc:restore() end
   for _, t in ipairs(olds) do t:activate() end                    -- the load activates every restored controller
   for _, sc in ipairs(scs) do sc._sv.item_tracker:activate() end
   if opts.before_loaded then opts.before_loaded(olds, scs) end
   fire('radiant:game_loaded')
   game_loop()
   return olds, scs
end
do
   local olds, scs = load_case('stock')
   expect(W.quality[olds[1]] == true and W.quality[olds[2]] == true and olds[1].destroys == 0,
          'B stock: the replaced trackers stay alive (their item_quality_added listener) after the load')
   olds, scs = load_case('patched')
   expect(olds[1].destroys == 1 and olds[2].destroys == 1 and not W.quality[olds[1]] and not W.quality[olds[2]],
          'B: the replaced trackers destroyed after the load, their listeners released')
   expect(olds[1]._sv.controller == nil, 'B: the replaced tracker\'s inner controller destroyed with it')
   expect(scs[1]._sv.item_tracker ~= olds[1] and scs[1]._sv.item_tracker.destroys == 0 and W.quality[scs[1]._sv.item_tracker] == true
          and #scs[1]._sv.item_tracker.items == 2, 'B: the storage\'s new tracker kept, active, with its items')
   expect(W.listens_loaded == 1, 'B: one radiant:game_loaded listener for all storages (' .. W.listens_loaded .. ')')
   expect(has('baked: storage_replaced_tracker: destroyed the item tracker a load restored and restore() replaced') ~= nil
          and count('baked: storage_replaced_tracker: destroyed') == 1, 'B: the first destroy logged once')
   expect(has('baked: storage_replaced_tracker: on (no switch; _stonehearth_expanded_replaced_tracker, ' .. SC_REL .. ':75-75: in its slot)') ~= nil,
          'B: the slot line')
   -- a second load in the same Lua state: a new listener, the new batch destroyed
   local old2 = radiant.create_controller('stonehearth:inventory_tracker', {})
   local sc2 = new_storage(50, 'player_1', {})
   sc2._sv.item_tracker = old2
   sc2:restore(); old2:activate()
   fire('radiant:game_loaded')
   expect(old2.destroys == 1 and W.listens_loaded == 2 and olds[1].destroys == 1, 'B: a second load: its own batch, nothing destroyed twice')
end
do
   local olds = load_case('patched', { before_loaded = function(olds, scs) scs[1]._sv.item_tracker = olds[1] end })
   expect(olds[1].destroys == 0 and olds[2].destroys == 1, 'B: a tracker the storage uses again by radiant:game_loaded is kept')
   olds = load_case('patched', { before_loaded = function(olds) olds[1].lifetime_destroyed = true end })
   expect(olds[1].destroys == 0 and olds[2].destroys == 1, 'B: a tracker destroyed already is not destroyed again')
   local ok, olds_r = pcall(load_case, 'patched', { before_loaded = function(olds) olds[1].raise = true end })
   expect(ok and olds_r[1].destroys == 1 and olds_r[2].destroys == 1 and not W.quality[olds_r[2]],
          'B: an error in one destroy stays inside, the next tracker is still destroyed')
   load_case('patched', { no_tracker = true })
   expect(W.listens_loaded == 0, 'B: no saved tracker: nothing queued, no listener')
   load_case('patched', { no_helper = true })
   expect(W.listens_loaded == 0 and #W.log == 0, 'B: no helper module: stock\'s restore, nothing else')
   local okn = pcall(load_case, 'patched', { nil_helper = true })
   expect(okn and W.listens_loaded == 0 and #W.log == 0, 'B: require answers nil (the game\'s, for a missing module): the file loads, stock\'s restore')end
do
   -- D: the REAL stonehearth_expanded_bugfix wraps restore (storage_count_repair); both fixes run under it
   world('patched', { bugfix = true })
   local slot = rawget(W.SC, 'restore')
   local applied = has('storage_count_repair: applied at load') and debug.getinfo(slot, 'S').source:find('bugfix', 1, true) ~= nil
   local old = radiant.create_controller('stonehearth:inventory_tracker', {})
   local sc = new_storage(60, 'player_1', { ent(601) })
   sc._sv.num_items = 3                                                 -- the count the repair fixes
   sc._sv.item_tracker = old
   W.SC.restore(sc); old:activate()
   fire('radiant:game_loaded')
   game_loop()
   expect(applied, 'D: storage_count_repair applied over the patched restore (same span 76-83): its wrapper holds the slot')
   expect(sc._sv.num_items == 1 and old.destroys == 1, 'D: restore wrapped: the count repaired and the replaced tracker destroyed')
   expect(has('baked: storage_replaced_tracker: on (no switch;') ~= nil and not has('storage_replaced_tracker: NOT in its slot'),
          'D: the wrapper over restore costs no "NOT in its slot" line (the helper is registered)')
end

-- B/C/F: storage_owner_change ---------------------------------------------------------------------------------------------
local ACE_ADD_ITEM, ACE_OPC
if ACE_DIR then
   local function span(path, first, header, name)
      local L = lines_of(read(path))
      local last
      for i = first + 1, #L do if L[i] == 'end' then last = i; break end end
      local out = { header }
      for i = 2, last do out[i] = (i >= first) and L[i] or '' end
      return table.concat(out, '\n'), name
   end
   local inv_path = ACE_DIR .. '/monkey_patches/ace_inventory.lua'
   local sc_path = ACE_DIR .. '/monkey_patches/ace_storage_component.lua'
   ACE_ADD_ITEM = { span(inv_path, 136, 'local Inventory, entity_forms_lib, radiant = ...', '@stonehearth_ace/monkey_patches/ace_inventory.lua') }
   ACE_OPC = { span(sc_path, 301, 'local AceStorageComponent, radiant = ...', '@stonehearth_ace/monkey_patches/ace_storage_component.lua') }
   expect(ACE_ADD_ITEM[1]:find('function Inventory:add_item(item, storage, check_full, update_trackers)', 1, true) ~= nil
          and ACE_OPC[1]:find('function AceStorageComponent:_on_parent_changed()', 1, true) ~= nil, 'F: ACE 0.9.6.23\'s functions at 136 / 301')
end
local function put_ace()
   local inv_t = {}
   assert(loadstring(ACE_ADD_ITEM[1], ACE_ADD_ITEM[2]))(inv_t, EF, radiant)
   rawset(W.INV, 'add_item', inv_t.add_item)
   local sc_t = {}
   assert(loadstring(ACE_OPC[1], ACE_OPC[2]))(sc_t, radiant)
   rawset(W.SC, '_on_parent_changed', sc_t._on_parent_changed)
end

local function owner_case(which, opts)
   opts = opts or {}
   world(which, opts)
   if opts.ace then put_ace() end
   local A, B = new_inventory('A'), new_inventory('B')
   local items = { ent(1, { player_id = 'A' }), ent(2, { player_id = 'A' }) }
   local sc, e = new_storage(20, 'A', items)
   A:add_storage(e)
   for _, it in ipairs(items) do A:add_item(it, e) end
   local r = {}
   e.player_id = 'B'
   r.ok1, r.err1 = pcall(sc._update_player_id, sc)
   r.a_listed1, r.b_listed1 = listed(A, e), listed(B, e)
   r.a_cf1, r.b_cf1 = A._container_for[1], B._container_for[1]
   r.a_items1, r.b_items1 = A._sv._items[1] ~= nil, B._sv._items[1] ~= nil
   r.player1 = items[1].player_id
   e.player_id = 'A'
   r.ok2, r.err2 = pcall(sc._update_player_id, sc)
   r.a_listed2, r.b_listed2 = listed(A, e), listed(B, e)
   r.a_cf2, r.b_cf2 = A._container_for[1], B._container_for[2]
   r.a_items2, r.b_items2 = A._sv._items[1] ~= nil and A._sv._items[2] ~= nil, B._sv._items[1] ~= nil
   r.kept = sc._sv.items[1] == items[1] and sc._sv.items[2] == items[2]
   -- the stockpile of the same entity kind: StockpileComponent:_assign_to_player
   local sp_e = ent(30, { player_id = 'A' })
   local sp = setmetatable({ _sv = { player_id = 'A' }, _entity = sp_e, __saved_variables = { mark_changed = noop } }, { __index = W.SP })
   A:add_stockpile(sp_e)
   sp_e.player_id = 'B'
   r.sp_ok1 = pcall(sp._assign_to_player, sp)
   r.sp_a1, r.sp_b1 = A._sv._stockpiles[30] ~= nil, B._sv._stockpiles[30] ~= nil
   sp_e.player_id = 'A'
   r.sp_ok2, r.sp_err2 = pcall(sp._assign_to_player, sp)
   r.sp_a2, r.sp_b2 = A._sv._stockpiles[30] ~= nil, B._sv._stockpiles[30] ~= nil
   game_loop()
   return r
end
local function stock_like(r, tag)
   expect(r.ok1 and r.a_listed1 and r.b_listed1 and r.a_cf1 ~= nil and not r.a_items1 and r.b_items1 and r.player1 == 'B',
          tag .. ': A -> B: the items moved, the old inventory still lists the storage and keeps the container entries')
   expect(not r.ok2 and tostring(r.err2):find('assert', 1, true) ~= nil, tag .. ': B -> A: the assert in _add_item_internal (' .. tostring(r.err2) .. ')')
   expect(r.sp_ok1 and r.sp_a1 and r.sp_b1, tag .. ': stockpile A -> B: still in the old inventory\'s stockpile list')
   expect(not r.sp_ok2 and tostring(r.sp_err2):find('assert', 1, true) ~= nil, tag .. ': stockpile B -> A: the assert in add_stockpile')
end
local function fixed(r, tag)
   expect(r.ok1 and not r.a_listed1 and r.b_listed1 and r.a_cf1 == nil and r.b_cf1 ~= nil and not r.a_items1 and r.b_items1 and r.player1 == 'B',
          tag .. ': A -> B: the old inventory no longer lists the storage nor its items\' containers; the new one has both')
   expect(r.ok2 and r.a_listed2 and not r.b_listed2 and r.a_cf2 ~= nil and r.b_cf2 == nil and r.a_items2 and not r.b_items2,
          tag .. ': B -> A: no assert; A has the storage and its items again, B none of them (' .. tostring(r.err2) .. ')')
   expect(r.kept, tag .. ': the items stay in the storage')
   expect(r.sp_ok1 and not r.sp_a1 and r.sp_b1 and r.sp_ok2 and r.sp_a2 and not r.sp_b2,
          tag .. ': stockpile A -> B -> A: no assert, listed only by its owner (' .. tostring(r.sp_err2) .. ')')
end
do
   stock_like(owner_case('stock'), 'B stock')
   fixed(owner_case('patched'), 'B')
   expect(has('baked: storage_owner_change: a storage changed owner: it left the old inventory') ~= nil
          and count('baked: storage_owner_change: a ') == 1, 'B: the first run logged once (the storage\'s, of four)')
   expect(has('baked: storage_owner_change: on (_update_player_id, ' .. SC_REL .. ':687-710: in its slot)') ~= nil
          and has('baked: storage_owner_change: on (_assign_to_player, ' .. SP_REL .. ':368-391: in its slot)') ~= nil, 'B: both slot lines')
   for _, v in ipairs({ 0, '0', 'off', false, 'false' }) do
      local r = owner_case('patched', { config = { ['mods.stonehearth.stonehearth_expanded_storage_owner_change'] = v } })
      stock_like(r, 'C switch ' .. tostring(v))
      expect(has('baked: storage_owner_change: off (mods.stonehearth.stonehearth_expanded_storage_owner_change = ' .. tostring(v)) ~= nil,
             'C switch ' .. tostring(v) .. ': the off line')
   end
   stock_like(owner_case('patched', { no_helper = true }), 'C no helper')
   stock_like(owner_case('patched', { nil_helper = true }), 'C require answers nil')
   if ACE_DIR then
      stock_like(owner_case('stock', { ace = true }), 'F stock with ACE')
      fixed(owner_case('patched', { ace = true }), 'F with ACE')
   end
end

-- B: alternate_form_remove ------------------------------------------------------------------------------------------------
local function altform_case(which, opts)
   world(which, opts)
   local inv = new_inventory('A')
   local removed = {}
   local x = ent(70, { comps = { ['stonehearth:storage'] = { remove_item = function(_, id, pre) removed[#removed + 1] = id .. ':' .. tostring(pre) end } } })
   local r = {}
   -- the iconic in a crate, then its root placed in the world
   local root, iconic = ent(81, { player_id = 'A' }), ent(82, { player_id = 'A' })
   root.forms, iconic.forms = { root, iconic }, { root, iconic }
   inv:add_item(iconic, x)
   inv:add_item(root)
   r.c1 = (inv._sv._items[81] and 'r' or '') .. (inv._sv._items[82] and 'i' or '') .. ' n' .. inv._item_count
   r.cf1, r.removed1 = inv._container_for[82], table.concat(removed, ',')
   -- a root in the world, then its iconic picked up
   local root2, iconic2 = ent(91, { player_id = 'A' }), ent(92, { player_id = 'A' })
   root2.forms, iconic2.forms = { root2, iconic2 }, { root2, iconic2 }
   inv:add_item(root2)
   inv:add_item(iconic2)
   r.c2 = (inv._sv._items[91] and 'r' or '') .. (inv._sv._items[92] and 'i' or '') .. ' n' .. inv._item_count
   game_loop()
   return r
end
do
   local s, p = altform_case('stock'), altform_case('patched')
   expect(s.c1 == 'ri n2' and s.c2 == 'ri n4' and s.cf1 ~= nil, 'B stock: both forms stay in the inventory (' .. s.c1 .. ' / ' .. s.c2 .. ')')
   expect(p.c1 == 'r n1' and p.cf1 == nil and p.removed1 == '82:true', 'B: the root placed: its iconic leaves the inventory and its crate (' .. p.c1 .. ', ' .. p.removed1 .. ')')
   expect(p.c2 == 'i n2', 'B: the iconic picked up: its root leaves the inventory (' .. p.c2 .. ')')
   expect(has('baked: alternate_form_remove: the other form of an added item left the inventory') ~= nil
          and has('baked: alternate_form_remove: on (no switch; _remove_alternate_forms, ' .. INV_REL .. ':1046-1067: in its slot)') ~= nil, 'B: ran and slot lines')
   local okn, n = pcall(altform_case, 'patched', { nil_helper = true })
   expect(okn and n.c1 == 'r n1' and n.c2 == 'i n2' and #W.log == 0, 'B: require answers nil: the fix runs (no switch), no log')
end

-- E: the slot check ---------------------------------------------------------------------------------------------------------
local function twin(file, inner) return assert(loadstring('local inner = ...; return function(...) return inner(...) end', '@mods/aoc/patches/' .. file))(inner) end
do
   world('patched')
   local ours_sc, ours_sp, ours_inv = W.SC._update_player_id, W.SP._assign_to_player, W.INV._remove_alternate_forms
   W.SC._update_player_id = twin('v375_ownership.lua', ours_sc)
   W.SP._assign_to_player = twin('v375_ownership.lua', ours_sp)
   W.INV._remove_alternate_forms = twin('v498_altforms.lua', ours_inv)
   game_loop()
   expect(W.SC._update_player_id == ours_sc and W.SP._assign_to_player == ours_sp and W.INV._remove_alternate_forms == ours_inv,
          'E: the twin files\' functions over the patched slots: ours back in all three')
   expect(has('storage_owner_change: on (_update_player_id, ' .. SC_REL .. ':687-710: took it back from') ~= nil
          and has('alternate_form_remove: on (no switch; _remove_alternate_forms, ' .. INV_REL .. ':1046-1067: took it back from') ~= nil, 'E: said')
   world('patched', { config = { ['mods.stonehearth.stonehearth_expanded_storage_owner_change'] = 0 } })
   local t = twin('v375_ownership.lua', W.SC._update_player_id)
   W.SC._update_player_id = t
   game_loop()
   expect(W.SC._update_player_id == t and has('storage_owner_change: off (') ~= nil, 'E: switch off: the twin left in the slot')
   world('patched')
   local nameless = assert(loadstring('local inner = ...; return function(...) return inner(...) end'))(W.SC._update_player_id)
   W.SC._update_player_id = nameless
   local other = assert(loadstring('local inner = ...; return function(...) return inner(...) end', '@mods/othermod/wrap.lua'))(W.INV._remove_alternate_forms)
   W.INV._remove_alternate_forms = other
   local helper_other = assert(loadstring('return function() end', '@mods/othermod/x.lua'))()
   W.SC._stonehearth_expanded_replaced_tracker = helper_other
   game_loop()
   expect(W.SC._update_player_id == nameless and has('storage_owner_change: NOT in its slot') ~= nil, 'E: a function with no chunk name: left, said')
   expect(W.INV._remove_alternate_forms == other and has('alternate_form_remove: NOT in its slot: _remove_alternate_forms is held by mods/othermod/wrap.lua') ~= nil,
          'E: another mod\'s function: left, said')
   expect(W.SC._stonehearth_expanded_replaced_tracker == helper_other and has('storage_replaced_tracker: NOT in its slot') ~= nil, 'E: the helper slot: left, said')
end

-- G: container_for with a destroyed item (GitHub #21: PickupItemFromStorage:start_thinking asks for an item destroyed a moment before) --
for _, which in ipairs({ 'stock', 'patched' }) do
   world(which)
   local inv = new_inventory('p1')
   local box = ent(50, { comps = { ['stonehearth:storage'] = { is_public = function() return true end } } })
   local item, loose = ent(7), ent(8)
   inv._container_for[7] = box
   expect(inv:container_for(item) == box and inv:public_container_for(item) == box, 'G ' .. which .. ': an item in a storage: its storage')
   expect(inv:container_for(loose) == nil and inv:public_container_for(loose) == nil, 'G ' .. which .. ': an item in no storage: nil')
   item.dead = true
   item.get_id = function() error('get_id of a destroyed entity') end   -- as in the game
   local ok1, r1 = pcall(inv.container_for, inv, item)
   local ok2, r2 = pcall(inv.public_container_for, inv, item)
   local ok3, r3 = pcall(inv.container_for, inv, nil)
   if which == 'stock' then
      expect(not ok1 and not ok2 and not ok3, 'G stock: a destroyed or missing item raises an error')
   else
      expect(ok1 and r1 == nil and ok2 and r2 == nil and ok3 and r3 == nil, 'G patched: a destroyed or missing item: nil')
   end
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
