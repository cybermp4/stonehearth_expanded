-- Offline equivalence test for stonehearth_expanded_aifix ipf_lease_index.
-- Runs the same random scenario twice: (A) stock ipf_search.lua with one listener per search, dispatched like the
-- engine's EventManager (snapshot of the listener table at dispatch start, a listener destroyed meanwhile is skipped,
-- each call protected, registration order), and (B) the same file patched by stonehearth_expanded_aifix. Every observable call
-- (_on_leased_solution_ready, solved callbacks, errors) is logged; the two logs must be identical, except stock's
-- "ERR ASSERT" lines: an ignore-leases search's listener reaching _on_leased_solution_ready's assert (234) with nothing
-- done; the fix makes no listener for those searches (D.0 2026-12-12, the other mod's fix), so the patched log has none.
-- Two lease-name modes: 'ai_reservation' (the field set) and nil (the real game: stonehearth.ai.RESERVATION_LEASE_NAME is
-- never set, and ChunkPermits releases with lease_name nil, which the stock listener takes: nil == nil).
-- Usage: luarun.exe <lua dll> ipf_lease_index_test.lua <stock ipf_search.lua> <stonehearth_expanded_aifix_server.lua> [seeds] [steps]
--        [adversarial]   adversarial=1 lets solved callbacks run another query's solved callback synchronously (an
--                        engine behaviour the fix assumes never happens): the logs may then differ and verify must count it.
local IPF_PATH, MOD_PATH = arg[1], arg[2]
local SEEDS = tonumber(arg[3] or '200')
local STEPS = tonumber(arg[4] or '3000')
local ADVERSARIAL = arg[5] == '1'
assert(IPF_PATH and MOD_PATH, 'usage: ipf_lease_index_test.lua <ipf_search.lua> <stonehearth_expanded_aifix_server.lua> [seeds] [steps]')

local function read(path)
   local f = assert(io.open(path, 'rb'))
   local s = f:read('*a')
   f:close()
   return s
end
local IPF_SRC, MOD_SRC = read(IPF_PATH), read(MOD_PATH)

-- deterministic RNG (both worlds draw the same sequence as long as they make the same calls)
local function make_rng(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   return function(n)
      s = (s * 16807) % 2147483647
      return (s % n) + 1
   end
end

local RES = 'ai_reservation'      -- (set per mode below)
local function errtag(err)
   local s = tostring(err)
   return s:match('INJECTED%d*') or (s:find('assertion failed', 1, true) and 'ASSERT') or 'other'
end

-- Stock code iterates tables keyed by functions / objects with pairs(), whose order depends on memory addresses; the
-- two worlds allocate differently, so both run with a pairs() that orders keys by a stable rank instead.
local raw_pairs = pairs
local cb_rank = setmetatable({}, { __mode = 'k' })
local function rank(k)
   local t = type(k)
   if t == 'number' then return 1, k end
   if t == 'string' then return 2, k end
   if t == 'function' then return 3, cb_rank[k] or 0 end
   if t == 'table' then return 4, rawget(k, '_uid') or 0 end
   return 5, 0
end
local function det_pairs(t)
   local ks = {}
   for k in raw_pairs(t) do ks[#ks + 1] = k end
   table.sort(ks, function(a, b)
      local ta, va = rank(a)
      local tb, vb = rank(b)
      if ta ~= tb then return ta < tb end
      if va ~= vb then return va < vb end
      return tostring(a) < tostring(b)
   end)
   local i = 0
   return function()
      i = i + 1
      local k = ks[i]
      if k == nil then return nil end
      return k, t[k]
   end, t, nil
end

local function run_world(patched, seed, verify)
   pairs = det_pairs
   local log = {}
   local function L(...)
      local t = { ... }
      for i = 1, select('#', ...) do t[i] = tostring(t[i]) end
      log[#log + 1] = table.concat(t, ' ')
   end
   local rnd = make_rng(seed)

   -- fake engine event manager (stock semantics)
   local next_listener_id = 0
   local listeners = {}            -- key sender..event -> array of entries in registration order
   local function key_of(sender, event) return tostring(sender) .. '|' .. event end
   local function listen(sender, event, a, b)
      local fn = a
      if b ~= nil then fn = function(...) return b(a, ...) end end
      next_listener_id = next_listener_id + 1
      local entry = { id = next_listener_id, fn = fn, alive = true }
      local k = key_of(sender, event)
      local list = listeners[k]
      if not list then list = {}; listeners[k] = list end
      list[#list + 1] = entry
      return { destroy = function() entry.alive = false end }
   end
   local function dispatch(sender, event, ...)
      local list = listeners[key_of(sender, event)]
      if not list then return end
      local snap = {}
      for i, e in ipairs(list) do snap[i] = e end
      for _, e in ipairs(snap) do
         if e.alive then
            local ok, err = pcall(e.fn, ...)
            if not ok then L('ERR', errtag(err)) end
         end
      end
      -- prune dead entries (order kept)
      local j = 0
      for i, e in ipairs(list) do if e.alive then j = j + 1; list[j] = e end end
      for i = j + 1, #list do list[i] = nil end
   end
   local async_queue = {}

   local mod_log = {}
   local config = { ['mods.stonehearth_expanded_aifix.verify'] = verify }

   -- globals
   _G.radiant = {
      class = function()
         local c = {}
         c.__index = c
         return setmetatable(c, { __call = function(cls, ...)
            local o = setmetatable({}, cls)
            if o.__init then o:__init(...) end
            return o
         end })
      end,
      log = {
         create_logger = function()
            local lg = {}
            local function noop() return lg end
            lg.info, lg.debug, lg.detail, lg.spam, lg.set_prefix, lg.set_entity, lg.warning = noop, noop, noop, noop, noop, noop, noop
            return lg
         end,
         write_ = function(_, _, msg) mod_log[#mod_log + 1] = msg end,
      },
      events = { listen = listen },
      entities = {
         get_root_entity = function() return 'root' end,
         is_visible_to_pathfinder = function(e) return e.visible end,
      },
      empty = function(t) return next(t) == nil end,
      shallow_copy = function(t) local r = {}; for k, v in pairs(t) do r[k] = v end; return r end,
      xpcall = function(fn)
         return xpcall(fn, function(err)
            L('ERR', errtag(err))
            return err
         end)
      end,
      util = { get_global_config = function(k, d) local v = config[k]; if v == nil then return d end; return v end },
   }
   local leases = {}
   _G.stonehearth = {
      ai = {
         RESERVATION_LEASE_NAME = RES,
         can_acquire_ai_lease = function(self, dst, entity, player) local h = leases[dst.id]; return h == nil or h == entity end,
      },
   }

   local IpfSearch = assert(loadstring(IPF_SRC, '@stonehearth/components/pathfinder/ipf_search.lua'))()
   radiant.mods = { require = function(name)
      if name ~= 'stonehearth.components.pathfinder.ipf_search' then
         return nil                               -- (bfs_search: the fix's BfsSearch half is tested elsewhere)
      end
      return IpfSearch
   end }
   if patched then
      _G.stonehearth_expanded_aifix = nil
      assert(loadstring(MOD_SRC, '@stonehearth_expanded_aifix_server.lua'))()
      dispatch(radiant, 'radiant:required_loaded')
      local applied = false
      for _, m in ipairs(mod_log) do if m:find('ipf_lease_index: applied', 1, true) then applied = true end end
      assert(applied, 'fix not applied: ' .. table.concat(mod_log, ' / '))
   end
   -- observe the per-search reaction
   local orig_ready = IpfSearch._on_leased_solution_ready
   IpfSearch._on_leased_solution_ready = function(self, dst_id)
      L(self._ignore_leases and 'READY_IGNORE' or 'READY', self._uid, dst_id)   -- (ignore-leases: the assert follows)
      return orig_ready(self, dst_id)
   end

   -- world objects
   local entities = {}
   for i = 1, 12 do entities[i] = { id = 1000 + i, valid = true, visible = true } end
   local function ent_obj(e)
      return { get_id = function() return e.id end, is_valid = function() return e.valid end, id = e.id, _e = e,
               visible = e.visible }
   end
   -- dst objects are views of entities (valid / visible read live)
   local dsts = {}
   for i, e in ipairs(entities) do
      local d = {}
      d.id = e.id
      d.get_id = function() return e.id end
      d.is_valid = function() return e.valid end
      setmetatable(d, { __index = function(_, k) if k == 'visible' then return e.visible end end })
      dsts[i] = d
   end
   local owners = { { id = 1 }, { id = 2 }, { id = 3 } }
   local next_query_id = 0
   local live_queries = {}
   local function make_pathfinder()
      return {
         get_start_location = function() return 'loc' end,
         add_query = function(pf, desc, key)
            if rnd(100) == 1 then error('INJECTED_add_query') end
            next_query_id = next_query_id + 1
            local q = { id = next_query_id, alive = true }
            function q:set_solved_cb(cb) self.solved = cb; return self end
            function q:set_search_exhausted_cb(cb) self.exhausted = cb; return self end
            function q:get_id() return self.id end
            function q:destroy() self.alive = false; live_queries[self] = nil end
            live_queries[q] = true
            return q
         end,
      }
   end

   local searches = {}             -- uid -> search (still referenced by its owner)
   local uids = {}
   local next_uid = 0
   local cb_meta = {}              -- solved_cb -> { uid, behaviour }
   local next_cb = 0

   local function pick(t)          -- pick a random value from a uid-keyed table, deterministic order
      local ks = {}
      for k in pairs(t) do ks[#ks + 1] = k end
      if #ks == 0 then return nil end
      table.sort(ks)
      local k = ks[rnd(#ks)]
      return t[k], k
   end
   local function sorted_queries()
      local qs = {}
      for q in pairs(live_queries) do qs[#qs + 1] = q end
      table.sort(qs, function(a, b) return a.id < b.id end)
      return qs
   end

   local make_cb
   make_cb = function()
      next_cb = next_cb + 1
      local my = next_cb
      local behaviour = rnd(12)
      local cb
      cb = function(path)
         local dst = path:get_destination()
         L('SOLVED_CB', my, dst:get_id())
         if behaviour == 1 then error('INJECTED_cb') end
         if behaviour == 2 then           -- remove itself from its search
            local m = cb_meta[cb]
            if m and m.search and m.search._solved_cbs[cb] then m.search:remove_solved_cb(cb) end
         elseif behaviour == 3 then       -- remove a random other cb somewhere
            local s = pick(searches)
            if s then
               local list = {}
               for c in pairs(s._solved_cbs) do list[#list + 1] = c end
               table.sort(list, function(a, b) return cb_meta[a].n < cb_meta[b].n end)
               if #list > 0 then s:remove_solved_cb(list[rnd(#list)]) end
            end
         elseif behaviour == 4 then       -- add a new cb to a random search (may restart a stopped one)
            local s = pick(searches)
            if s then
               local c = make_cb()
               cb_meta[c].search = s
               local ok = pcall(s.add_solved_cb, s, c)
               if not ok then L('ADDFAIL') end
            end
         elseif behaviour == 5 then       -- take a lease
            leases[dst:get_id()] = 'other_owner'
         elseif behaviour == 6 then       -- release a lease (async)
            async_queue[#async_queue + 1] = { lease_name = RES, entity_id = dsts[rnd(#dsts)].id }
         elseif behaviour == 7 and ADVERSARIAL then   -- engine never does this: another query solves synchronously
            local qs = sorted_queries()
            if #qs > 0 then
               local q = qs[rnd(#qs)]
               if q.solved then
                  local d = dsts[rnd(#dsts)]
                  q.solved({ get_destination = function() return d end })
               end
            end
         end
         if behaviour == 8 then return false end
         if behaviour == 9 then return nil end
         return true
      end
      cb_meta[cb] = { n = my }
      cb_rank[cb] = my
      return cb
   end

   for step = 1, STEPS do
      local op = rnd(20)
      if op <= 2 then                                   -- create a search
         next_uid = next_uid + 1
         local uid = next_uid
         local owner = owners[rnd(#owners)]
         local s
         s = IpfSearch(owner, make_pathfinder(), 'desc', 'key', rnd(4) == 1, 'player_1', function()
            searches[uid] = nil
            L('DESTROYED', uid)
         end, nil)
         s._uid = uid
         searches[uid] = s
         uids[s] = uid
      elseif op <= 6 then                               -- add a solved cb
         local s = pick(searches)
         if s then
            local c = make_cb()
            cb_meta[c].search = s
            local ok = pcall(s.add_solved_cb, s, c)
            if not ok then L('ADDFAIL') end
         end
      elseif op <= 8 then                               -- remove a solved cb
         local s = pick(searches)
         if s then
            local list = {}
            for c in pairs(s._solved_cbs) do list[#list + 1] = c end
            table.sort(list, function(a, b) return cb_meta[a].n < cb_meta[b].n end)
            if #list > 0 then s:remove_solved_cb(list[rnd(#list)]) end
         end
      elseif op <= 12 then                              -- the job phase finds a solution for a live query
         local qs = sorted_queries()
         if #qs > 0 then
            local q = qs[rnd(#qs)]
            local d = dsts[rnd(#dsts)]
            if q.solved then
               local ok, r = pcall(q.solved, { get_destination = function() return d end })
               L('SOLVED', q.id, d.id, ok and tostring(r) or 'error')
            end
         end
      elseif op <= 14 then                              -- leases change
         local d = dsts[rnd(#dsts)]
         if rnd(2) == 1 then leases[d.id] = 'owner' .. rnd(3) else leases[d.id] = nil end
      elseif op <= 17 then                              -- a lease is released somewhere (async trigger)
         local d = dsts[rnd(#dsts)]
         leases[d.id] = nil
         async_queue[#async_queue + 1] = { lease_name = (rnd(5) == 1) and 'other_lease' or RES, entity_id = d.id }
      elseif op == 18 then                              -- entity validity / visibility changes
         local e = entities[rnd(#entities)]
         if rnd(2) == 1 then e.valid = not e.valid else e.visible = not e.visible end
      else                                              -- event update: dispatch queued async triggers
         local q = async_queue
         async_queue = {}
         for _, ev in ipairs(q) do
            L('EVENT', ev.lease_name, ev.entity_id)
            dispatch(radiant, 'stonehearth:lease_released', ev)
         end
      end
   end
   local stats = patched and stonehearth_expanded_aifix._ipf_lease_stats or nil
   pairs = raw_pairs
   return log, stats, mod_log
end

local total_lines, total_ready, diffs = 0, 0, 0
local vtot = { v_events = 0, v_missing = 0, v_extra = 0, v_late = 0, calls = 0, events = 0 }
local asserts, patched_asserts = 0, 0
for _, mode in ipairs({ 'ai_reservation', 'nil' }) do
RES = (mode ~= 'nil') and mode or nil
for seed = 1, SEEDS do
   local a0 = run_world(false, seed, false)
   local b, st = run_world(true, seed, true)
   local a = {}
   for _, l in ipairs(a0) do
      if l == 'ERR ASSERT' then
         asserts = asserts + 1
      elseif not l:find('^READY_IGNORE ') then
         a[#a + 1] = l
      end
   end
   for _, l in ipairs(b) do
      if l == 'ERR ASSERT' or l:find('^READY_IGNORE ') then patched_asserts = patched_asserts + 1 end
   end
   for k in pairs(vtot) do vtot[k] = vtot[k] + (st[k] or 0) end
   local n = math.max(#a, #b)
   local first
   for i = 1, n do
      if a[i] ~= b[i] then first = i; break end
   end
   for _, l in ipairs(a) do if l:find('^READY') then total_ready = total_ready + 1 end end
   total_lines = total_lines + #a
   if first then
      diffs = diffs + 1
      if diffs <= 3 then
         print(string.format('%s seed %d: logs differ at line %d: stock=%s  fixed=%s', mode, seed, first, tostring(a[first]), tostring(b[first])))
      end
   end
end
end
print(string.format('%s: 2 lease-name modes x %d seeds x %d steps, %d log lines, %d READY calls, %d differing seeds; stock ignore-leases asserts %d (fixed: %d)',
   ADVERSARIAL and 'ADVERSARIAL' or 'equivalence', SEEDS, STEPS, total_lines, total_ready, diffs, asserts, patched_asserts))
print(string.format('verify counters (fixed world): events %d, calls %d, missing %d, extra %d, late %d',
   vtot.events, vtot.calls, vtot.v_missing, vtot.v_extra, vtot.v_late))
if not ADVERSARIAL and (diffs > 0 or vtot.v_missing + vtot.v_extra + vtot.v_late > 0 or patched_asserts > 0 or asserts == 0) then
   os.exit(1)
end
