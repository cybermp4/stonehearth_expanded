-- Offline test for mods\stonehearth_expanded_pathprobe (A* search probe). Runs the REAL stock files
--   find_path_to_entity.lua, find_path_to_reachable_entity.lua, pathfinder_component.lua, astar_search.lua and radiant's
--   modules/destructor.lua
-- against a fake engine (A* pathfinder objects that record every call, real-time timers, grid-location traces,
-- pre_destroy listeners, an AI interface that records every call).
--  1. Observes only: the same scripted scenario and a random op sequence run in two fresh worlds, without and with the
--     probe; the full trace of engine-visible calls (A* create / set_source / add_destination / remove_destination /
--     start / destroy, every ai:* call, timers, errors) must be identical.
--  2. Counts: a scripted scenario with known answers (position restart, stop_thinking mid-search and before the start
--     delay, solved, exhausted, destination destroyed, other caller, a shared A* search, repeat within 5 s).
-- Usage: luarun.exe <lua dll> pathprobe_test.lua <stonehearth dir> <radiant dir> <stonehearth_expanded_pathprobe_server.lua> [ops] [seed]
--   <stonehearth dir> / <radiant dir>: extracted stonehearth.smod / radiant.smod roots (the folders that contain
--   stonehearth\ai\actions\... and radiant\modules\...)
local SH, RAD, PROBE = arg[1], arg[2], arg[3]
local OPS, SEED = tonumber(arg[4] or '20000'), tonumber(arg[5] or '7')
assert(SH and RAD and PROBE, 'usage: see header')

local function read(p)
   local f = assert(io.open(p, 'rb'), p)
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end
local SRC = {
   fpte = read(SH .. '/stonehearth/ai/actions/find_path_to_entity.lua'),
   fpre = read(SH .. '/stonehearth/ai/actions/find_path_to_reachable_entity.lua'),
   pfc = read(SH .. '/stonehearth/components/pathfinder/pathfinder_component.lua'),
   astar = read(SH .. '/stonehearth/components/pathfinder/astar_search.lua'),
   destructor = read(RAD .. '/radiant/modules/destructor.lua'),
   probe = read(PROBE),
}

-- one world -----------------------------------------------------------------------------------------------------------
local function new_world(with_probe)
   local W = { trace = {}, log = {}, clock = 1000, timers = {}, tseq = 0, pfseq = 0, entities = {} }
   local function T(s) W.trace[#W.trace + 1] = s end
   W.T = T

   local RCMT = {}
   function RCMT:__call(...)
      local obj = setmetatable({}, self)
      if obj.__init then obj:__init(...) end
      return obj
   end
   local function class(...)
      local c = {}
      c.__index = c
      c.__class = c
      for _, m in ipairs({ ... }) do
         for k, v in pairs(m) do if type(v) == 'function' then c[k] = v end end
      end
      return setmetatable(c, RCMT)
   end
   local nolog = {}
   for _, k in ipairs({ 'spam', 'debug', 'detail', 'info', 'warning', 'error' }) do nolog[k] = function() end end
   nolog.set_prefix = function(self) return self end
   nolog.set_entity = function(self) return self end

   local function add_timer(ms, fn, repeat_ms)
      W.tseq = W.tseq + 1
      local t = { due = W.clock + ms / 1000, fn = fn, seq = W.tseq, rep = repeat_ms, alive = true }
      W.timers[#W.timers + 1] = t
      return { destroy = function() t.alive = false end }
   end

   local LISTEN, LOOP_ONCE = {}, {}
   _G.radiant = {
      class = class,
      mixin = function(c, m) for k, v in pairs(m) do if type(v) == 'function' then c[k] = v end end end,
      log = { create_logger = function() return nolog end,
              write_ = function(_, _, msg) W.log[#W.log + 1] = msg end },
      util = { get_config = function(_, d) return d end },
      get_realtime = function() return W.clock end,
      set_realtime_timer = function(name, ms, fn) T('timer ' .. name .. ' ' .. tostring(ms)); return add_timer(ms, fn) end,
      set_realtime_interval = function(name, ms, fn) return add_timer(ms, fn, ms) end,
      on_game_loop_once = function(_, fn) LOOP_ONCE[#LOOP_ONCE + 1] = fn end,
      size = function(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end,
      empty = function(t) return next(t) == nil end,
      events = {
         listen = function(obj, ev, a, b) if obj == radiant then LISTEN[ev] = function() (b or a)(a) end end
                     return { destroy = function() end } end,
         listen_once = function(obj, ev, self_, fn)
            obj._lis = obj._lis or {}
            local rec = { fn = fn, self_ = self_, alive = true }
            obj._lis[#obj._lis + 1] = rec
            return { destroy = function() rec.alive = false end }
         end,
      },
      entities = {
         get_world_grid_location = function(e) return e.alive and e.loc or nil end,
         exists = function(e) return e ~= nil and e.alive end,
         trace_grid_location = function(e, reason)
            local tr = { alive = true }
            function tr:on_changed(fn) self.fn = fn; return self end
            function tr:destroy() self.alive = false end
            e.traces[#e.traces + 1] = tr
            T('trace ' .. e.id)
            return tr
         end,
      },
   }
   radiant.lib = { Destructor = assert(loadstring(SRC.destructor, '@radiant/modules/destructor.lua'))() }

   local PMT = {}
   PMT.__index = PMT
   function PMT:distance_to(o) return math.sqrt((self.x - o.x) ^ 2 + (self.y - o.y) ^ 2 + (self.z - o.z) ^ 2) end
   PMT.__tostring = function(p) return string.format('(%d,%d,%d)', p.x, p.y, p.z) end
   local function P(x, y, z) return setmetatable({ x = x, y = y, z = z }, PMT) end
   W.P = P

   _G._radiant = {
      sim = { Path = {}, create_astar_path_finder = function(entity, desc)
         W.pfseq = W.pfseq + 1
         local pf = { id = W.pfseq, dsts = {}, nd = 0, ent = entity }
         local function t(s) T('pf' .. pf.id .. ' ' .. s) end
         t('create ' .. entity.id)
         function pf:set_source(l) t('source ' .. tostring(l)); self.src = l; return self end
         function pf:set_solved_cb(f) self.solved = f; return self end
         function pf:set_search_exhausted_cb(f) self.exh = f; return self end
         function pf:set_is_managed(m) t('managed ' .. tostring(m)); return self end
         function pf:add_destination(d) self.nd = self.nd + 1; self.dsts[self.nd] = d; t('add ' .. d.id .. ' -> ' .. self.nd); return self.nd end
         function pf:remove_destination(i) t('remove ' .. tostring(i)); self.dsts[i] = nil end
         function pf:start() t('start'); self.running = true end
         function pf:destroy() t('destroy'); self.running = false; self.dead = true end
         function pf:get_id() return self.id end
         function pf:get_name() return 'pf' .. self.id end
         function pf:get_progress() return '' end
         W.pfs = W.pfs or {}
         W.pfs[pf.id] = pf
         return pf
      end },
      om = { Entity = {} },
      csg = { Cube3 = {}, Point3 = {}, Region3 = {}, Color4 = {} },
      math = { get_default_rng = function() return { get_real = function(_, a, b) return a end } end },
   }

   -- modules (fresh per world)
   local loaded = {}
   loaded['components.pathfinder.bfs_search'] = class()
   loaded['components.pathfinder.ipf_search'] = class()
   loaded['components.pathfinder.astar_search'] = assert(loadstring(SRC.astar, '@stonehearth/components/pathfinder/astar_search.lua'))()
   local old_require = require
   _G.require = function(name) if loaded[name] then return loaded[name] end return old_require(name) end
   local PFC = assert(loadstring(SRC.pfc, '@stonehearth/components/pathfinder/pathfinder_component.lua'))()
   local FPTE = assert(loadstring(SRC.fpte, '@stonehearth/ai/actions/find_path_to_entity.lua'))()
   local FPRE = assert(loadstring(SRC.fpre, '@stonehearth/ai/actions/find_path_to_reachable_entity.lua'))()
   _G.require = old_require
   W.PFC, W.FPTE, W.FPRE = PFC, FPTE, FPRE
   radiant.mods = {
      require = function(p) assert(p == 'stonehearth.components.pathfinder.pathfinder_component', p); return PFC end,
      load_script = function(uri)
         if uri:find('reachable', 1, true) then return FPRE end
         if uri:find('find_path_to_entity', 1, true) then return FPTE end
         error('not stubbed ' .. uri)
      end,
   }

   -- entities
   function W.entity(id, uri, comps, loc)
      local e = { id = id, uri = uri or 'test:item', comps = comps or {}, alive = true, loc = loc, traces = {} }
      function e:get_id() return self.id end
      function e:is_valid() return self.alive end
      function e:get_uri() return self.uri end
      function e:get_component(n) return self.comps[n] end
      function e:add_component(n)
         if n == 'stonehearth:pathfinder' then
            if not self.pfc then
               self.pfc = PFC()
               self.pfc._entity = self
               self.pfc._sv = {}
            end
            return self.pfc
         end
         error('add_component ' .. n)
      end
      W.entities[id] = e
      return e
   end
   function W.ai(h, future)
      local ai = { CURRENT = { location = h.loc, location_changed = future or false, self_reserved = {} } }
      for _, k in ipairs({ 'set_debug_progress', 'clear_think_output', 'reject', 'protect_argument', 'unprotect_argument' }) do
         ai[k] = function(_, a) T('ai.' .. k .. ' ' .. h.id .. ' ' .. (type(a) == 'table' and (a.id and tostring(a.id) or '') or tostring(a))) end
      end
      ai.set_think_output = function(_, t) T('ai.set_think_output ' .. h.id .. ' ' .. tostring(t.path and t.path.pfid)) end
      return ai
   end
   function W.move(h, dx)
      h.loc = P(h.loc.x + dx, h.loc.y, h.loc.z)
      T('move ' .. h.id .. ' ' .. tostring(h.loc))
      local snap = {}
      for _, tr in ipairs(h.traces) do snap[#snap + 1] = tr end
      for _, tr in ipairs(snap) do if tr.alive and tr.fn then tr.fn() end end
   end
   function W.kill(e)
      T('kill ' .. e.id)
      local lis = e._lis or {}
      e._lis = {}
      for _, r in ipairs(lis) do if r.alive then r.fn(r.self_) end end
      e.alive = false
   end
   function W.advance(sec)
      W.clock = W.clock + sec
      while true do
         local best
         for _, t in ipairs(W.timers) do
            if t.alive and t.due <= W.clock and (not best or t.due < best.due or (t.due == best.due and t.seq < best.seq)) then best = t end
         end
         if not best then break end
         if best.rep then best.due = best.due + best.rep / 1000 else best.alive = false end
         best.fn()
      end
   end
   -- engine side of a search: the fake A* of an action's handle
   local function engine_pf(handle)
      local s = handle and rawget(handle, '_pathfinder')
      return s and rawget(s, '_pathfinder')
   end
   function W.solve(handle, dst)
      local pf = engine_pf(handle)
      if not pf or not pf.running then return false end
      T('solve pf' .. pf.id .. ' ' .. dst.id)
      local path = { pfid = pf.id, get_destination = function() return dst end, get_start_point = function() return pf.src end }
      setmetatable(path, { __tostring = function() return 'path' .. pf.id end })
      local done = pf.solved(path)
      T('solve -> ' .. tostring(done))
      return true
   end
   function W.exhaust(handle)
      local pf = engine_pf(handle)
      if not pf or not pf.running then return false end
      T('exhaust pf' .. pf.id)
      pf.exh()
      T('exhaust end')
      return true
   end

   if with_probe then
      assert(loadstring(SRC.probe, '@stonehearth_expanded_pathprobe_server.lua'))()
      LISTEN['radiant:required_loaded']()
      for _, fn in ipairs(LOOP_ONCE) do fn() end
      local ok = false
      for _, l in ipairs(W.log) do if l:find('installed (component=1 find_path_to_entity=1 find_path_to_reachable_entity=1)', 1, true) then ok = true end end
      assert(ok, 'probe not installed: ' .. table.concat(W.log, ' / '))
   end
   return W
end

-- an action instance driven like the AI does
local function start_fpte(W, h, dest, future)
   local a = W.FPTE()
   a._h = h
   local ai = W.ai(h, future)
   a._aiobj = ai
   W.T('fpte start_thinking ' .. h.id .. ' -> ' .. dest.id)
   a:start_thinking(ai, h, { destination = dest })
   return a
end
local function start_fpre(W, h, dest)
   local a = W.FPRE()
   local ai = W.ai(h)
   a._aiobj = ai
   W.T('fpre start_thinking ' .. h.id .. ' -> ' .. dest.id)
   a:start_thinking(ai, h, { destination = dest })
   return a
end
local function stop(W, a)
   W.T('stop_thinking')
   a:stop_thinking(a._aiobj, nil, {})
end

-- 2. scripted scenario with known counts ------------------------------------------------------------------------------
local function scripted(W)
   local P = W.P
   local AI = { get_status_text_key = function() return 'stonehearth:ai.actions.status_text.restock' end }
   local h1 = W.entity(1, 'test:hearthling', { ['stonehearth:ai'] = AI }, P(0, 0, 0))
   local h2 = W.entity(2, 'test:hearthling', { ['stonehearth:ai'] = AI }, P(50, 0, 0))
   local log_ = W.entity(101, 'test:log')
   local chest = W.entity(102, 'test:chest', { ['stonehearth:storage'] = {} })
   local chunk = W.entity(103, 'test:chunk', { ['stonehearth:build2:chunk'] = {} })
   local bed = W.entity(104, 'test:bed')
   -- (a) find_path_to_entity from where h1 stands: 1 cell (no restart), then 3 more (restart), then solved
   local a = start_fpte(W, h1, log_, false)
   W.advance(0)                                   -- start delay 0 ms -> search 1
   W.move(h1, 1)                                  -- distance 1: no restart
   W.move(h1, 2)                                  -- distance 3: cancel (position) + search 2
   W.advance(1)
   W.solve(a._pathfinder, log_)                   -- solved -> set_think_output, cleanup after solved
   -- (b) thinking ahead (future): stop_thinking mid-search after 2 s
   local b = start_fpte(W, h1, chest, true)
   W.advance(0)
   W.advance(2)
   stop(W, b)                                     -- cancel (stop_thinking), stopped
   -- (c) stop before the start delay ran out: no search
   local c = W.FPTE()
   c._search_exhausted_count = 4                  -- 200 ms delay
   local cai = W.ai(h1, true)
   c._aiobj = cai
   c:start_thinking(cai, h1, { destination = bed })
   stop(W, c)                                     -- stop_before_start
   -- (d) reachable: exhausted
   local d = start_fpre(W, h2, chunk)
   W.advance(0.5)
   W.exhaust(d._pathfinder)
   -- (e) reachable: stop_thinking mid-search
   local e = start_fpre(W, h2, chest)
   W.advance(0.5)
   stop(W, e)                                     -- cancel (stop_thinking)
   -- (f) reachable: destination destroyed while searching
   local f = start_fpre(W, h2, bed)
   W.advance(0.25)
   W.kill(bed)                                    -- cancel (dest_gone)
   -- (g) other caller + a shared A* search (same entity, location, managed flag): first cancel does not stop it
   local pfc = h2:add_component('stonehearth:pathfinder')
   local g1 = pfc:find_path_to_entity(h2.loc, log_, function() end, function() end)
   local g2 = pfc:find_path_to_entity(h2.loc, chunk, function() end, function() end)
   W.advance(1)
   g1:destroy()                                   -- cancel (other), not stopped (g2 still on the search)
   g2:destroy()                                   -- cancel (other), stopped
   -- (h) repeat within 5 s: h2 searches the chest again (cancelled in (e) 2.25 s ago)
   local hh = start_fpre(W, h2, chest)
   W.advance(0.1)
   W.solve(hh._pathfinder, chest)
end

local function expect(cond, msg)
   if not cond then error('FAILED: ' .. msg, 2) end
end

-- worlds run one after the other: the stubs are globals (radiant, _radiant), as in the game
local WA = new_world(false)
scripted(WA)
local WB = new_world(true)
scripted(WB)
expect(#WA.trace == #WB.trace, 'scripted: trace length ' .. #WA.trace .. ' vs ' .. #WB.trace)
for i = 1, #WA.trace do
   expect(WA.trace[i] == WB.trace[i], 'scripted: trace differs at ' .. i .. ': ' .. WA.trace[i] .. ' / ' .. tostring(WB.trace[i]))
end
local w = stonehearth_expanded_pathprobe._window()
local function n(k) return w[k] or 0 end
local got = string.format('starts %d now %d future %d restart %d fpre %d other %d solved %d exhausted %d pos %d stop %d gone %d other %d xpos %d xstop %d xother %d sbs %d pev %d prs %d rep %d',
   n('starts'), n('s_fpte_now'), n('s_fpte_future'), n('s_fpte_restart'), n('s_fpre'), n('s_other'), n('solved'), n('exhausted'),
   n('c_position'), n('c_stop_thinking'), n('c_dest_gone'), n('c_other'), n('x_position'), n('x_stop_thinking'), n('x_other'),
   n('stop_before_start'), n('pos_events'), n('pos_restarts'), n('repeat5'))
local want = 'starts 9 now 1 future 1 restart 1 fpre 4 other 2 solved 2 exhausted 1 pos 1 stop 2 gone 1 other 2 xpos 1 xstop 2 xother 1 sbs 1 pev 2 prs 1 rep 1'
print('scripted counts: ' .. got)
expect(got == want, 'scripted counts\n  got  ' .. got .. '\n  want ' .. want)
expect(math.abs((w.a_stop_thinking or 0) - 2.5) < 1e-6, 'stop_thinking cancelled seconds ' .. tostring(w.a_stop_thinking))
stonehearth_expanded_pathprobe._flush_window()
stonehearth_expanded_pathprobe._flush_minute()
local lines = 0
for _, l in ipairs(WB.log) do
   if l:find('pathprobe: win', 1, true) or l:find('pathprobe: top', 1, true) or l:find('pathprobe: other callers', 1, true) then
      lines = lines + 1
      print('  ' .. l)
   end
   expect(not l:find('probe error', 1, true), 'probe error logged: ' .. l)
end
expect(lines >= 3, 'probe output lines')

-- 1. random op sequence, both worlds, traces compared --------------------------------------------------------------------
local function fuzz(W, ops, seed)
   local s = seed
   local function rnd(k) s = (s * 16807) % 2147483647; return s % k + 1 end
   local P = W.P
   local AI = { get_status_text_key = function() return 'stonehearth:ai.actions.status_text.work' end }
   local hs, ds, acts = {}, {}, {}
   for i = 1, 4 do hs[i] = W.entity(10 + i, 'test:hearthling', { ['stonehearth:ai'] = AI }, P(i * 10, 0, 0)) end
   local function new_dest(i)
      local kinds = { {}, { ['stonehearth:storage'] = {} }, { ['stonehearth:build2:chunk'] = {} } }
      ds[i] = W.entity(200 + i + rnd(100000) * 10, 'test:d' .. i, kinds[rnd(3)])
   end
   for i = 1, 6 do new_dest(i) end
   for step = 1, ops do
      local op = rnd(10)
      local ok, err = pcall(function()
         if op <= 2 then                                          -- start an action
            local h, d = hs[rnd(4)], ds[rnd(6)]
            if h.alive then
               local a = rnd(2) == 1 and start_fpte(W, h, d, rnd(2) == 1) or start_fpre(W, h, d)
               if rnd(4) == 1 then a._search_exhausted_count = rnd(3) end
               acts[#acts + 1] = a
            end
         elseif op == 3 and #acts > 0 then                        -- stop one
            local i = rnd(#acts)
            stop(W, acts[i])
            table.remove(acts, i)
         elseif op == 4 then
            W.move(hs[rnd(4)], rnd(5) - 3)
         elseif op == 5 and #acts > 0 then
            local a = acts[rnd(#acts)]
            if a._pathfinder then W.solve(a._pathfinder, rawget(a._pathfinder, '_pathfinder') and a._destination or ds[1]) end
         elseif op == 6 and #acts > 0 then
            local a = acts[rnd(#acts)]
            if a._pathfinder then W.exhaust(a._pathfinder) end
         elseif op == 7 and rnd(5) == 1 then                      -- a destination dies and is replaced
            local i = rnd(6)
            W.kill(ds[i])
            new_dest(i)
         elseif op == 8 then                                      -- an other caller, kept or dropped
            local h, d = hs[rnd(4)], ds[rnd(6)]
            local hd = h:add_component('stonehearth:pathfinder'):find_path_to_entity(h.loc, d, function() end, function() end)
            if rnd(2) == 1 then hd:destroy() end
         else
            W.advance(rnd(4) * 0.05)
         end
      end)
      if not ok then W.T('error ' .. tostring(err):gsub('^[^:]*:%d+: ', '')) end
      if step % 997 == 0 and stonehearth_expanded_pathprobe and W == WB2 then
         stonehearth_expanded_pathprobe._flush_window()
         stonehearth_expanded_pathprobe._flush_minute()
      end
   end
end

-- astar_search.lua calls the solved / exhausted callbacks of one search in pairs() order over the callback FUNCTIONS
-- (_on_solved :127, _on_exhausted :147-154), i.e. by function address: unspecified, and different between any two runs
-- of the game anyway. The probe's wrapper functions have other addresses, so within one solve / exhaust event the
-- callbacks may run in another order; every one still runs. Those events are compared as sorted line sets.
local function normalize(trace)
   local out, seg = {}, nil
   for _, l in ipairs(trace) do
      if seg then
         seg[#seg + 1] = l
         if l:find('^solve %-> ') or l == 'exhaust end' or l:find('^error ') then
            table.sort(seg)
            for _, s in ipairs(seg) do out[#out + 1] = s end
            seg = nil
         end
      elseif l:find('^solve pf') or l:find('^exhaust pf') then
         seg = { l }
      else
         out[#out + 1] = l
      end
   end
   if seg then table.sort(seg); for _, s in ipairs(seg) do out[#out + 1] = s end end
   return out
end

WA2 = new_world(false)
fuzz(WA2, OPS, SEED)
WB2 = new_world(true)
fuzz(WB2, OPS, SEED)
local TA2, TB2 = normalize(WA2.trace), normalize(WB2.trace)
expect(#TA2 == #TB2, 'fuzz: trace length ' .. #TA2 .. ' vs ' .. #TB2)
local errs, reordered = 0, 0
for i = 1, #TA2 do
   expect(TA2[i] == TB2[i], 'fuzz: trace differs at ' .. i .. ': ' .. TA2[i] .. ' / ' .. tostring(TB2[i]))
   if TA2[i]:find('^error') then errs = errs + 1 end
   if WA2.trace[i] ~= WB2.trace[i] then reordered = reordered + 1 end
end
local perr = 0
local sum = { starts = 0, position = 0, stop_thinking = 0, dest_gone = 0, other = 0, solved = 0, exhausted = 0 }
for _, l in ipairs(WB2.log) do
   if l:find('probe error', 1, true) then perr = perr + 1; print(l) end
   if l:find('pathprobe: win', 1, true) then
      sum.starts = sum.starts + tonumber(l:match('win starts (%d+)'))
      sum.solved = sum.solved + tonumber(l:match('solved (%d+)'))
      sum.exhausted = sum.exhausted + tonumber(l:match('exhausted (%d+)'))
      for _, c in ipairs({ 'position', 'stop_thinking', 'dest_gone', 'other' }) do
         sum[c] = sum[c] + tonumber(l:match(c .. ' (%d+) %('))
      end
   end
end
expect(perr == 0, 'probe errors in fuzz')
print(string.format('fuzz probe totals: %d starts, %d solved, %d exhausted, cancelled position %d, stop_thinking %d, dest_gone %d, other %d',
      sum.starts, sum.solved, sum.exhausted, sum.position, sum.stop_thinking, sum.dest_gone, sum.other))
expect(sum.starts > 0 and sum.position > 0 and sum.stop_thinking > 0 and sum.dest_gone > 0 and sum.other > 0 and sum.solved > 0
       and sum.exhausted > 0, 'fuzz did not reach every probe path')
print(string.format('fuzz: %d ops, %d trace entries identical with and without the probe (%d op errors, same in both;'
      .. ' %d entries in another order within one solve / exhaust event)', OPS, #TA2, errs, reordered))
print('PASS')
