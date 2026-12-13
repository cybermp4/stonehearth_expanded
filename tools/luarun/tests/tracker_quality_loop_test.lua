-- Offline test for stonehearth_expanded_bugfix tracker_quality_loop (forum_dev_notes.md 2b #19: inventory tracker "invalid key to 'next'"
-- after an item's quality changes). Loads the REAL stock 1.1.0.949 files:
--   stonehearth/services/server/inventory/inventory_tracker.lua (whole file; _on_item_quality_added = 163-197)
--   stonehearth/services/server/inventory/basic_inventory_tracker_controller.lua (the controller the basic tracker uses)
-- on a small model (a string map, entities with a quality, the async quality event), then loads stonehearth_expanded_bugfix.
--  A. applied at load by default; off with false; a moved function -> stands down (the other mod in the mod list: applied)
--  B. 4000 random trackers (1-12 items of one uri, qualities 1-4), each item's quality changed at random, one event per
--     change: stock raises "invalid key to 'next'" in some of them and leaves the tracker half done; fixed never raises
--     and its tracker always equals one rebuilt from scratch (count, items, every quality entry's count and items); where
--     stock did not raise, stock == fixed
--  C. the event for an item destroyed before it arrives: skipped (stock: whatever the engine does with a dead entity)
-- Usage: luarun.exe <lua dll> tracker_quality_loop_test.lua <stock inventory_tracker.lua>
--        <stock basic_inventory_tracker_controller.lua> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation 'nobreak': the fix without its break must FAIL
local IT_PATH, BASIC_PATH, MOD_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local IT_SRC, BASIC_SRC, MOD_SRC = read(IT_PATH), read(BASIC_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'nobreak' then
   MOD_SRC = MOD_SRC:gsub('\n%s*break%s*%-%- %(2%)[^\n]*', '', 1)   -- the whole line, comment included
end

local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL ' .. m) end end
local W

-- the model -----------------------------------------------------------------------------------------------------------------
local Ent = {}
Ent.__index = Ent
function Ent:get_id() return self._id end
function Ent:get_uri() return self._uri end
function Ent:is_valid() return not self._dead end
local next_id = 0
local function item(uri, quality)
   next_id = next_id + 1
   return setmetatable({ _id = next_id, _uri = uri, _quality = quality }, Ent)
end
local function string_map()
   local m = { _d = {} }
   function m:contains(k) return self._d[k] ~= nil end
   function m:get(k) return self._d[k] end
   function m:add(k, v) self._d[k] = v end
   function m:remove(k) self._d[k] = nil end
   return m
end

local function world(opts)
   opts = opts or {}
   W = { log = {}, listen = {}, config = opts.config or {}, mods = opts.mods }
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = nil
   local function class() local c = {}; c.__index = c; return c end
   _G.class = class
   local entity_forms = {
      get_forms = function(e) return e, nil end,
      get_root_entity = function(e) return e end,
   }
   local loaded = {}
   _G.require = function(p)
      if p == 'stonehearth.lib.entity_forms.entity_forms_lib' then return entity_forms end
      if p == 'stonehearth.services.server.inventory.inventory_tracker' then return loaded.IT end
      error('unexpected require ' .. tostring(p))
   end
   _G._radiant = { sim = { alloc_string_map = string_map } }
   local nolog = setmetatable({}, { __index = function() return function() end end })
   _G.stonehearth = {}
   _G.radiant = {
      class = class,
      log = { create_logger = function() return nolog end, write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = W.config[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end, is_a = function() return false end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end
                    return { destroy = function() end } end,
                 trigger_async = function() end, trigger = function() end },
      entities = { get_item_quality = function(e) return e._quality end },
      resources = { get_mod_list = function() return W.mods or { 'radiant', 'stonehearth' } end,
                    load_manifest = function(n) return { info = { namespace = n } } end },
      verify = function() end,
      mods = { require = function(p)
         if p == 'stonehearth.services.server.inventory.inventory_tracker' then return loaded.IT end
         if p == 'stonehearth.lib.entity_forms.entity_forms_lib' then return entity_forms end
         return nil
      end, load_script = function(p) error('not stubbed: ' .. tostring(p)) end },
   }
   loaded.IT = assert(loadstring(opts.it_src or IT_SRC, '@stonehearth/services/server/inventory/inventory_tracker.lua'))()
   W.IT = loaded.IT
   W.stock_fn = W.IT._on_item_quality_added
   W.Basic = assert(loadstring(BASIC_SRC, '@stonehearth/services/server/inventory/basic_inventory_tracker_controller.lua'))()
   local ok, err = pcall(function()
      assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      for _, l in ipairs(W.listen) do if l.ev == 'radiant:required_loaded' then l.fn() end end
   end)
   if not ok then print('(mod load: ' .. tostring(err) .. ')') end
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end

-- a tracker as the inventory makes one: the class with _sv / __saved_variables, create(controller)
local function tracker()
   local t = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, W.IT)
   t:initialize()
   t:create(setmetatable({}, W.Basic))
   return t
end
-- the tracker's data for `uri` as a string (count, items, quality entries)
local function dump(t, uri)
   local d = t._sv.tracking_data:get(uri)
   if not d then return 'none' end
   local ids = {}
   for id in pairs(d.items) do ids[#ids + 1] = id end
   table.sort(ids)
   local q = {}
   for k, entry in pairs(d.item_qualities) do
      local qi = {}
      for id in pairs(entry.items) do qi[#qi + 1] = id end
      table.sort(qi)
      q[#q + 1] = k .. '=' .. entry.count .. '[' .. table.concat(qi, ',') .. ']'
   end
   table.sort(q)
   return d.count .. ' {' .. table.concat(ids, ',') .. '} ' .. table.concat(q, ' ')
end

-- A ------------------------------------------------------------------------------------------------------------------------
world()
expect(has('tracker_quality_loop: applied at load') and W.IT._on_item_quality_added ~= W.stock_fn, 'A: applied at load by default')
world({ config = { ['mods.stonehearth_expanded_bugfix.tracker_quality_loop'] = false } })
expect(has('tracker_quality_loop: NOT applied (off (mods.stonehearth_expanded_bugfix.tracker_quality_loop = false; default true))')
       and W.IT._on_item_quality_added == W.stock_fn, 'A: off when set false')
world({ mods = { 'radiant', 'stonehearth', 'aoc' } })
expect(has('tracker_quality_loop: applied at load') and W.IT._on_item_quality_added ~= W.stock_fn, 'A: the other mod in the mod list: applied (the other mod has no fix of this bug)')
world({ it_src = '\n' .. IT_SRC })
expect(has('tracker_quality_loop: NOT applied (InventoryTracker:_on_item_quality_added is not the stock one')
       and W.IT._on_item_quality_added == W.stock_fn, 'A: moved -> stands down')
print('A ok (applied at load; off; the other mod; moved)')

-- B ------------------------------------------------------------------------------------------------------------------------
local URI = 'test:thing'
local function run_case(seed, fixed)
   world(fixed and {} or { config = { ['mods.stonehearth_expanded_bugfix.tracker_quality_loop'] = false } })
   math.randomseed(seed)
   next_id = 0
   local t = tracker()
   local items = {}
   for i = 1, math.random(1, 12) do
      local it = item(URI, math.random(1, 4))
      items[#items + 1] = it
      t:add_item(it)
   end
   local errors, ok_events = 0, 0
   local err_text
   for step = 1, math.random(1, 10) do
      local it = items[math.random(#items)]
      local q = math.random(1, 4)
      if q ~= it._quality then
         it._quality = q                                    -- the quality component changed; then the async event
         local ok, err = pcall(t._on_item_quality_added, t, { entity = it, item_quality = q, uri = URI })
         if ok then ok_events = ok_events + 1 else errors = errors + 1; err_text = err_text or tostring(err) end
      end
   end
   -- the tracker rebuilt from scratch with the final qualities
   local fresh = tracker()
   for _, it in ipairs(items) do fresh:add_item(it) end
   return dump(t, URI), dump(fresh, URI), errors, err_text
end
local stock_err_cases, stock_ok_cases, invalid_key = 0, 0, 0
for seed = 1, 4000 do
   local s_dump, s_fresh, s_err, s_text = run_case(seed, false)
   local f_dump, f_fresh, f_err, f_text = run_case(seed, true)
   expect(f_err == 0, 'B ' .. seed .. ': fixed raised ' .. tostring(f_text))
   expect(f_dump == f_fresh, 'B ' .. seed .. ': fixed tracker differs from a fresh one\n  fixed ' .. f_dump .. '\n  fresh ' .. f_fresh)
   if s_err > 0 then
      stock_err_cases = stock_err_cases + 1
      if s_text and s_text:find("invalid key to 'next'", 1, true) then invalid_key = invalid_key + 1 end
   else
      stock_ok_cases = stock_ok_cases + 1
      expect(s_dump == f_dump, 'B ' .. seed .. ': stock had no error but differs from fixed\n  stock ' .. s_dump .. '\n  fixed ' .. f_dump)
   end
end
expect(invalid_key > 0, 'B: stock raised "invalid key to \'next\'" in some cases (the bug reproduces)')
print(string.format('B ok (4000 random trackers: stock raised in %d (%d "invalid key to \'next\'"), identical to fixed in the other %d; fixed: no error, always equal to a fresh tracker)',
      stock_err_cases, invalid_key, stock_ok_cases))

-- C ------------------------------------------------------------------------------------------------------------------------
world()
local t = tracker()
local it = item(URI, 1)
t:add_item(it)
local before = dump(t, URI)
it._dead = true
it._quality = 3
local ok = pcall(t._on_item_quality_added, t, { entity = it, item_quality = 3, uri = URI })
expect(ok and dump(t, URI) == before and stonehearth_expanded_bugfix._tracker_quality_loop.gone == 1, 'C: a destroyed item\'s event is skipped')
print('C ok (destroyed before the event: skipped)')

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
