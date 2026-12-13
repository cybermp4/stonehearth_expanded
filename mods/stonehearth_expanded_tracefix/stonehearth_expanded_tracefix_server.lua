-- Stonehearth Expanded trace fixes (dev): cheaper Lua position-trace plumbing, same decisions as the stock code (works with and
-- without ACE). The game's files are not touched. A fix replaces a stock function only if it is exactly the stock
-- 1.1.0.949 one (source file + line span) and stands down where another mod fixes the same bug (with ACE; D.0
-- 2026-12-11: that mod installs its fix only in games with ACE, so without ACE ours runs with it too). Every fix logs
-- "applied" (or why not) at load, and once when its patched code first runs.
-- Settings (user_settings.json, all optional):
--   mods.stonehearth_expanded_tracefix.grid_trace = false  switch it off (Lua GC timing class, allowed by the user 2026-11-18;
--                                            default on since 2026-11-18, user OK)
-- Shipping: baked into stonehearth.smod as stonehearth/stonehearth_expanded/tracefix_server.lua (loaded by the patched
-- stonehearth_server.lua; tools\smod_patch.ps1 + patches\smod_add.txt). This dev mod is the same file; if both are
-- present, the first one loaded (the baked one) wins and the other does nothing. Since 2026-12-11 (1.1 B.2) the same
-- file also runs on the CLIENT (patched stonehearth_client.lua; the dev mod's client_init_script): client renderers and
-- services use trace_grid_location too (two thirds of the Lua time in the client's per-batch trace flush, flush_probe
-- run 20261211_070053). Each Lua state has its own copy and its own log lines.
-- Design, measurements and the exactness argument: docs\server_phases.md section 2.2 (Stonehearth Expanded repo)
--
--   grid_trace   radiant.entities.trace_grid_location (swimming, appeal, ACE stuck check, ACE find-target, chase, ...)
--                hands the engine a vararg wrapper (filtered_trace.lua:7) that runs on EVERY transform change of the
--                entity (walking = every game loop), builds a table per call and keeps the engine from dropping the
--                Transform argument (hook switch lua_noarg only drops it for functions without parameters). Same
--                object, same filter, same callback, fewer allocations.

if rawget(_G, 'stonehearth_expanded_tracefix') ~= nil then
   radiant.log.write_('stonehearth_expanded_tracefix', 0, 'stonehearth_expanded_tracefix: already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_tracefix
end

stonehearth_expanded_tracefix = {}
local OTHER_MOD = 'aoc'             -- the name the other mod uses: its global, its mod-list entry, its patch folder

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped: a
   -- percentage or an error text in msg must not throw inside the caller
   radiant.log.write_('stonehearth_expanded_tracefix', 0, (('stonehearth_expanded_tracefix: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Switches: the one rule of all our mods (pre-beta review 2026-11-22): off = false / 0 / "0" / "false" / "off" (gives
-- false), on = true / 1 / "1" / "true" / "on" (gives true), unset = the default. A valued setting passes `valid`, a test
-- that lets it give other values too (a number, a numeric string as its number, or a lower-case word such as "log").
-- Anything else is the default, with one log line. number_config is for settings that are a number, not a switch.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function not_a_value(full_key, raw, default, want)
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not %s; its default (%s) is used', full_key, tostring(raw), want, tostring(default)))
   end
   return default
end
local function config(key, default, valid)
   local full_key = 'mods.stonehearth_expanded_tracefix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then
         v = false
      elseif SWITCH_ON[s] then
         v = true
      else
         v = tonumber(s) or s
      end
   end
   if v == false or v == 0 then
      return false
   elseif v == true or v == 1 then
      return true
   elseif valid and valid(v) then
      return v
   end
   return not_a_value(full_key, raw, default,
         'a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on")')
end
local function number_config(key, default)
   local full_key = 'mods.stonehearth_expanded_tracefix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   if raw == false then
      return 0
   end
   return tonumber(raw) or not_a_value(full_key, raw, default, 'a number')
end
stonehearth_expanded_tracefix._config_rule = { config = config, number_config = number_config }   -- (offline test)

-- nil when fn is the stock function at file:first-last; otherwise what differs (for the log)
local function span_mismatch(name, fn, file, first, last)
   if type(fn) ~= 'function' then
      return name .. ' is a ' .. type(fn) .. ', not a function'
   end
   if not debug or not debug.getinfo then
      return 'debug.getinfo is not available'
   end
   local info = debug.getinfo(fn, 'S')
   if info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last then
      return nil
   end
   return string.format('%s: source %s, lines %s-%s; expected %s %d-%d', name, tostring(info and info.source),
      tostring(info and info.linedefined), tostring(info and info.lastlinedefined), file, first, last)
end

-- The class the stock trace_grid_location uses (its file-level local FilteredTrace). The game's Lua sandbox has no
-- debug.getupvalue (radiant/lib/check_sandbox.lua asserts it is nil), so the class is taken from an object the stock
-- function builds: one call on plain Lua stand-ins (no engine object is involved), which also confirms the stock call
-- sequence. Returns the class, or nil and what differed.
local PROBE_REASON = 'stonehearth_expanded_tracefix probe'
local function probe_class(ok, obj, calls, expected, impl)
   if not ok then
      return nil, 'probe call failed: ' .. tostring(obj)
   end
   local seq = table.concat(calls, ',')
   if seq ~= expected then
      return nil, 'probe calls ' .. seq .. ' (expected ' .. expected .. ')'
   end
   if type(obj) ~= 'table' or rawget(obj, '_trace_impl') ~= impl then
      return nil, 'the probe object is not a FilteredTrace (no _trace_impl)'
   end
   local cls = getmetatable(obj)
   if type(cls) ~= 'table' or rawget(cls, '__index') ~= cls then
      return nil, 'the probe object has no radiant.class metatable'
   end
   return cls
end
local PROBE_CALLS = 'add_component:mob,get_world_grid_location,trace_transform:' .. PROBE_REASON .. ',on_changed:function'
local function stock_filtered_trace_class(stock)
   local calls = {}
   local impl = {}
   function impl.on_changed(t, fn) calls[#calls + 1] = 'on_changed:' .. type(fn); return t end
   local mob = {}
   function mob.get_world_grid_location(m) calls[#calls + 1] = 'get_world_grid_location'; return nil end
   function mob.trace_transform(m, reason) calls[#calls + 1] = 'trace_transform:' .. tostring(reason); return impl end
   local entity = {}
   function entity.add_component(e, name) calls[#calls + 1] = 'add_component:' .. tostring(name); return mob end
   local ok, obj = pcall(stock, entity, PROBE_REASON)
   return probe_class(ok, obj, calls, PROBE_CALLS, impl)
end
-- The CLIENT's radiant.entities is radiant/modules/client_entities.lua (radiant/client.lua:38), whose stock
-- trace_grid_location (lines 140-156) calls client_entities.get_world_grid_location(entity) (is_entity check, root
-- entity = Point3(0, 0, 0), get_component('mob'), mob:get_world_grid_location()) once at creation and in every filter
-- call, BEFORE add_component. The probe stands in for that function for the one call (restored right after; client
-- Lua is single-threaded and this runs at load), which also proves that the stock function looks it up in this same
-- table (its file-level local client_entities is radiant.entities).
local PROBE_CALLS_CLIENT = 'get_world_grid_location:entity,add_component:mob,trace_transform:' .. PROBE_REASON .. ',on_changed:function'
local function stock_filtered_trace_class_client(stock, entities)
   local real = rawget(entities, 'get_world_grid_location')
   if type(real) ~= 'function' then
      return nil, 'radiant.entities.get_world_grid_location is a ' .. type(real) .. ', not a function'
   end
   local calls = {}
   local impl = {}
   function impl.on_changed(t, fn) calls[#calls + 1] = 'on_changed:' .. type(fn); return t end
   local mob = {}
   function mob.trace_transform(m, reason) calls[#calls + 1] = 'trace_transform:' .. tostring(reason); return impl end
   local entity = {}
   function entity.add_component(e, name) calls[#calls + 1] = 'add_component:' .. tostring(name); return mob end
   entities.get_world_grid_location = function(e)
      calls[#calls + 1] = 'get_world_grid_location:' .. (e == entity and 'entity' or tostring(e))
      return nil
   end
   local ok, obj = pcall(stock, entity, PROBE_REASON)
   entities.get_world_grid_location = real
   return probe_class(ok, obj, calls, PROBE_CALLS_CLIENT, impl)
end

-- FIX grid_trace ---------------------------------------------------------------------------------------------------------
-- Stock (radiant/modules/entities.lua:1315-1332 + filtered_trace.lua + commons.lua RADIANT_CLASS_MT.__call):
--    mob = entity:add_component('mob'); last_location = mob:get_world_grid_location()
--    filter_fn = function() current = mob:get_world_grid_location()
--                           if current == last_location then return nil else last_location = current; return current end end
--    trace_impl = mob:trace_transform(reason)
--    obj = setmetatable({}, FilteredTrace); obj.__classname = FilteredTrace.__classname; obj._trace_impl = trace_impl
--    trace_impl:on_changed(function(...)                       -- engine calls this with the Transform
--          if obj._changed_cb then
--             local results = { filter_fn(...) }               -- filter_fn ignores its arguments
--             if results[1] then obj._changed_cb(unpack(results)) end   -- = obj._changed_cb(current), one argument
--          end end)
-- Replacement: the same engine calls in the same order (add_component, get_world_grid_location, trace_transform,
-- on_changed), the same object (FilteredTrace instance: on_changed / on_destroyed / push_object_state / destroy are the
-- stock methods), and a wrapper with no parameters and no table that makes the same filter decision:
--    - nothing at all while no callback is set (last_location is not updated then, as in stock);
--    - the same comparison `current == last_location` (nil vs Point3 is false without __eq; Point3 vs Point3 = __eq);
--    - last_location updated exactly when stock updates it (also when the new location is nil);
--    - the callback called exactly when stock calls it (new location not nil), with that one argument.
-- One engine trace per subscriber as before, so the engine's notification order is unchanged. Differences: fewer Lua
-- allocations (Lua GC steps / finalizers run at other moments), and an error inside a callback shows this file's
-- wrapper instead of filtered_trace.lua in its traceback.
local ENT_FILE = 'modules/entities.lua'
local CENT_FILE = 'modules/client_entities.lua'
local FT_FILE = 'modules/filtered_trace.lua'

local function fix_grid_trace()
   if rawget(_G, OTHER_MOD) ~= nil and stonehearth_expanded_tracefix._ace_present() then
      return 'another mod is installed with ACE (it fixes this bug in games with ACE)'
   end
   if not config('grid_trace', true) then
      return 'off (mods.stonehearth_expanded_tracefix.grid_trace = false)'
   end
   local entities = radiant.entities
   local stock = entities and entities.trace_grid_location
   local why = span_mismatch('trace_grid_location', stock, ENT_FILE, 1315, 1332)
   local client = false
   if why and span_mismatch('trace_grid_location', stock, CENT_FILE, 140, 156) == nil then
      client, why = true, nil                              -- the client's radiant.entities (client_entities.lua)
   end
   if why then
      return 'radiant.entities.trace_grid_location is not the stock one (' .. why .. ')'
   end
   local FilteredTrace, err
   if client then
      FilteredTrace, err = stock_filtered_trace_class_client(stock, entities)
   else
      FilteredTrace, err = stock_filtered_trace_class(stock)
   end
   if not FilteredTrace then
      return 'FilteredTrace not found (' .. err .. ')'
   end
   why = span_mismatch('__init', rawget(FilteredTrace, '__init'), FT_FILE, 4, 16)
         or span_mismatch('on_changed', rawget(FilteredTrace, 'on_changed'), FT_FILE, 18, 21)
         or span_mismatch('on_destroyed', rawget(FilteredTrace, 'on_destroyed'), FT_FILE, 23, 26)
         or span_mismatch('push_object_state', rawget(FilteredTrace, 'push_object_state'), FT_FILE, 28, 31)
         or span_mismatch('destroy', rawget(FilteredTrace, 'destroy'), FT_FILE, 33, 38)
   if why then
      return 'FilteredTrace is not the stock one (' .. why .. ')'
   end

   local ran = false
   local trace_grid_location
   if client then
      -- client_entities.lua:140-156: the same filter on client_entities.get_world_grid_location(entity), looked up in
      -- the module table on every call as stock does (the probe showed that table is radiant.entities)
      trace_grid_location = function(entity, reason)
         local last_location = entities.get_world_grid_location(entity)
         local trace_impl = entity:add_component('mob'):trace_transform(reason)
         local self = setmetatable({}, FilteredTrace)
         self.__classname = FilteredTrace.__classname
         self._trace_impl = trace_impl
         trace_impl:on_changed(function()
               if self._changed_cb then
                  local current_location = entities.get_world_grid_location(entity)
                  if current_location == last_location then
                     return
                  end
                  last_location = current_location
                  if current_location then
                     self._changed_cb(current_location)
                  end
               end
            end)
         if not ran then
            ran = true
            log('grid_trace: patched code is running (client)')
         end
         return self
      end
   else
   trace_grid_location = function(entity, reason)
      local mob = entity:add_component('mob')
      local last_location = mob:get_world_grid_location()
      local trace_impl = mob:trace_transform(reason)
      local self = setmetatable({}, FilteredTrace)
      self.__classname = FilteredTrace.__classname
      self._trace_impl = trace_impl
      trace_impl:on_changed(function()
            if self._changed_cb then
               local current_location = mob:get_world_grid_location()
               if current_location == last_location then
                  return
               end
               last_location = current_location
               if current_location then
                  self._changed_cb(current_location)
               end
            end
         end)
      if not ran then
         ran = true
         log('grid_trace: patched code is running')
      end
      return self
   end
   end
   entities.trace_grid_location = trace_grid_location
   stonehearth_expanded_tracefix._stock_trace_grid_location = stock
   stonehearth_expanded_tracefix._grid_trace_location = trace_grid_location
   return nil
end

-- WHEN to apply. Traces made before the replacement keep the stock wrapper for their whole life. The stonehearth
-- services (swimming: one grid trace per entity with free will, pushed for every entity already in the world) are
-- created in stonehearth's radiant:init handler (stonehearth_server.lua:82), which runs BEFORE radiant:required_loaded
-- (in game the required_loaded apply found stonehearth.swimming already there). Baked, this file is required at the end
-- of stonehearth_server.lua's top-level code: radiant.entities is set (radiant/server.lua:42) and the radiant:init
-- handlers have not run yet. So it applies right at load; the log line says whether the services already existed then.
-- The other mod: its script (which defines its global) runs after stonehearth's, so at load time only the engine's mod
-- list can tell (its mod name or manifest namespace). Its twin of this fix installs only in games with ACE (D.0
-- 2026-12-11), so ours stands down only for it + ACE: both listed, or the list unreadable -> decide at
-- radiant:required_loaded as before. Backstop: if its global exists by then in a game with ACE although it was not
-- listed, the stock function is put back (traces made before keep the grid_trace wrapper, whose decisions are the stock
-- ones). Without ACE ours runs with it too.
local function listed(want)                                -- want in the mod list (name or manifest namespace); nil: unknown
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if not ok or type(mods) ~= 'table' then
      return nil                                           -- unknown
   end
   for _, name in ipairs(mods) do
      if name == want then
         return true
      end
      local ok2, manifest = pcall(function() return radiant.resources.load_manifest(name) end)
      if ok2 and type(manifest) == 'table' and type(manifest.info) == 'table' and manifest.info.namespace == want then
         return true
      end
   end
   return false
end
function stonehearth_expanded_tracefix._ace_present()     -- ACE loaded (its global) or in the mod list
   return rawget(_G, 'stonehearth_ace') ~= nil or listed('stonehearth_ace') == true
end

local function services_exist()
   -- server: the swimming service; client: the subterranean view service (both create grid traces when they start)
   return type(stonehearth) == 'table' and (rawget(stonehearth, 'swimming') ~= nil or rawget(stonehearth, 'subterranean_view') ~= nil)
end
local LATE = ' (late: traces created before this keep the stock wrapper)'

local applied_at_load, late_at_load = false, false
local load_other = listed(OTHER_MOD)
local load_ace = load_other and listed('stonehearth_ace')    -- (only read when the other mod is listed)
if load_other == false or (load_other == true and load_ace == false) then
   late_at_load = services_exist()
   applied_at_load = fix_grid_trace() == nil              -- a refusal is logged by the radiant:required_loaded retry
end

function stonehearth_expanded_tracefix._apply()
   if applied_at_load then
      if rawget(_G, OTHER_MOD) ~= nil and stonehearth_expanded_tracefix._ace_present() then
         local entities = radiant.entities
         if entities.trace_grid_location == stonehearth_expanded_tracefix._grid_trace_location then
            entities.trace_grid_location = stonehearth_expanded_tracefix._stock_trace_grid_location
         end
         log('grid_trace: another mod is installed with ACE (not in the mod list at load): stock function restored; traces made before keep the grid_trace wrapper (same decisions)')
      else
         log('grid_trace: applied at load' .. (late_at_load and LATE or ' (before the stonehearth services)')
             .. (rawget(_G, OTHER_MOD) ~= nil and ' (another mod is installed without ACE: its fix installs only with ACE, ours runs)' or ''))
      end
      return
   end
   local why = fix_grid_trace()
   log('grid_trace: ' .. (why or 'applied') .. (not why and services_exist() and LATE or '')
       .. (load_other == nil and ' [mod list not readable at load]' or ''))
end

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_tracefix, stonehearth_expanded_tracefix._apply)
