-- Offline test for stonehearth_expanded_bugfix_client path_redraw_skip (exact client work, on by default; docs\net_stream.md cut 4a).
-- Loads the REAL stock renderers/pathfinder/pathfinder_renderer.lua twice, each in its own environment:
--  - world S = stock;
--  - world F = with the REAL stonehearth_expanded_bugfix_client.lua loaded as the baked stonehearth/stonehearth_expanded/bugfix_client.lua.
-- It then drives both with the same random operations. Each seed runs with a plain class() and with ACE's own class
-- library (<ACE dir>/radiant/lib/unclasslib.lua, which an ACE game uses for every class() class).
-- A fake debug-shape node records its lines and what create_buffers last uploaded.
--  A. on by default (applied), off with the switch, stand-down on a moved file / the other mod / no class.
--  B. random differential: renderers for hearthlings and NPCs are created, get paths, step, lose their location,
--     change visibility and player colour, and are destroyed; "show hearthling paths" is toggled through
--     on_config_changed (as the settings call handler does); show_npc_paths is set per seed at load. After every
--     operation, for every renderer:
--     - the node's lines and its uploaded content equal stock's;
--     - F's node has created its buffers whenever stock's has;
--     - the errors are the same.
--     Coverage: skipped redraws.
-- Usage: luarun.exe <lua dll> path_redraw_skip_test.lua <stock pathfinder_renderer.lua> <stonehearth_expanded_bugfix_client.lua>
--        <ACE stonehearth_ace dir> [seeds] [ops] [mutation]
--   mutation: no_empty_check | no_config_refresh | skip_first (the test must FAIL with any of them)
local PR_PATH, CLIENT_PATH, ACE_DIR = arg[1], arg[2], arg[3]
local SEEDS, OPS = tonumber(arg[4] or '') or 60, tonumber(arg[5] or '') or 1500
local MUT = (arg[6] ~= nil and arg[6] ~= '-' and arg[6] ~= '') and arg[6] or nil
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PR_SRC, CLIENT_SRC = read(PR_PATH), read(CLIENT_PATH)
local function edit(from, to)
   local s, e = CLIENT_SRC:find(from, 1, true)
   assert(s and not CLIENT_SRC:find(from, e + 1, true), 'mutation anchor not found once: ' .. from)
   CLIENT_SRC = CLIENT_SRC:sub(1, s - 1) .. to .. CLIENT_SRC:sub(e + 1)
end
if MUT == 'no_empty_check' then edit('and self._stonehearth_expanded_path_empty and self._path_node then', 'and self._path_node then')
elseif MUT == 'no_config_refresh' then edit("      show_hearthling = get('mods.stonehearth.show_hearthling_paths')     -- stock :15", '')
elseif MUT == 'skip_first' then edit('and self._stonehearth_expanded_path_empty and self._path_node then', 'and self._stonehearth_expanded_path_empty ~= false and self._path_node then')
elseif MUT then error('unknown mutation ' .. MUT) end

-- ACE's class library, loaded once under its real name; the globals it sets are put back
local ACE_CLASS
do
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ACE_DIR .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   ACE_CLASS = assert(rawget(_G, 'class'), 'unclasslib did not set class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function rng_new(seed)
   local s = seed % 2147483647
   if s <= 0 then s = s + 2147483646 end
   local r = {}
   function r.next() s = (s * 16807) % 2147483647; return s end
   function r.int(a, b) return a + r.next() % (b - a + 1) end
   return r
end

local P3MT = {}
P3MT.__index = P3MT
local function P3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, P3MT) end
function P3MT:set(x, y, z) self.x, self.y, self.z = x, y, z end
function P3MT:get_xyz() return self.x, self.y, self.z end
local function pstr(p) return string.format('%g,%g,%g', p.x, p.y, p.z) end

local function new_world(fixed, ace, cfg, opts)
   opts = opts or {}
   local W = { log = {}, listeners = {}, renderers = {}, nodes = {}, visible = {}, colors = {}, required = {} }
   local env = setmetatable({}, { __index = _G })
   env._G = env
   env.class = ace and ACE_CLASS or function()
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end })
   end
   env._radiant = { csg = { Point3 = function(x, y, z) return P3(x, y, z) end, Region3 = function() return {} end,
                            Color4 = function(r, g, b, a) return string.format('c(%d,%d,%d,%d)', r, g, b, a) end },
                    call_obj = function() return { done = function(self) return self end } end }
   env.require = function(name)
      if name == 'lib.build_util' then return {} end
      error('unexpected require ' .. tostring(name))
   end
   env.RenderRootNode = { add_debug_shapes_node = function(_, name)
      local node = { lines = {}, uploaded = nil, creates = 0, name = name }
      function node:clear() self.lines = {} end
      function node:add_line(a, b, color) self.lines[#self.lines + 1] = pstr(a) .. '>' .. pstr(b) .. ' ' .. color end
      function node:create_buffers() self.uploaded = table.concat(self.lines, ';'); self.creates = self.creates + 1 end
      function node:destroy() self.destroyed = true end
      W.nodes[#W.nodes + 1] = node
      return node
   end }
   local function listen(obj, ev, a, b)
      if ev == 'radiant:required_loaded' then W.required[#W.required + 1] = function() (b or a)(a) end; return { destroy = function() end } end
      local l = { obj = obj, ev = ev, s = a, fn = b, live = true }
      W.listeners[#W.listeners + 1] = l
      return { destroy = function() l.live = false end }
   end
   env.radiant = {
      log = { write_ = function(_, _, m, ...) W.log[#W.log + 1] = select('#', ...) > 0 and string.format(m, ...) or m end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_config = function(k, d) local v = cfg['mods.stonehearth.' .. k]; if v == nil then return d end; return v end,
               get_global_config = function(k, d) local v = cfg[k]; if v == nil then return d end; return v end },
      events = { listen = listen },
      entities = {
         get_entity_data = function(e, key) assert(key == 'stonehearth:renderer'); return e.renderer_data end,
         get_player_id = function(e) return e.player_id end,
         get_world_location = function(e) return e.loc end,
         trace_grid_location = function(e, name)
            local tr = { live = true }
            function tr:on_changed(fn) self.fn = fn; return self end
            function tr:push_object_state() if self.fn then self.fn() end; return self end
            function tr:destroy() self.live = false end
            e.grid_traces = e.grid_traces or {}
            e.grid_traces[#e.grid_traces + 1] = tr
            return tr
         end },
      mods = { require = function(p)
         if p == 'stonehearth.renderers.pathfinder.pathfinder_renderer' and not opts.no_class then return W.PR end
         return nil end },
   }
   env.stonehearth = {
      subterranean_view = { is_visible = function(_, e) return W.visible[e] ~= false end },
      presence_client = { has_player = function(_, pid) return pid == 'p1' or pid == 'p2' end,
                          get_player_color = function(_, pid) return W.colors[pid] end },
   }
   local src = opts.src or PR_SRC
   W.PR = setfenv(assert(loadstring(src, '@stonehearth/renderers/pathfinder/pathfinder_renderer.lua')), env)()
   if fixed then
      env.aoc = opts.other_mod and {} or nil
      env.stonehearth_expanded_bugfix_client = nil
      setfenv(assert(loadstring(CLIENT_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua')), env)()
      for _, f in ipairs(W.required) do f() end
      env.aoc = nil
      W.mod = env.stonehearth_expanded_bugfix_client
   end
   W.env = env
   return W
end

local function has(W, s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m, W) if not c then error('FAILED: ' .. m .. (W and ('\n  log: ' .. table.concat(W.log, ' / ')) or ''), 2) end end

-- A
do
   local F = new_world(true, false, {})
   expect(has(F, 'path_redraw_skip: applied'), 'A: on by default', F)
   F = new_world(true, true, {})
   expect(has(F, 'path_redraw_skip: applied'), 'A: on by default (ACE class library)', F)
   for _, off in ipairs({ false, 0, '0', 'false', 'off' }) do
      F = new_world(true, false, { ['mods.stonehearth_expanded_bugfix.path_redraw_skip'] = off })
      expect(has(F, 'path_redraw_skip: NOT applied (off'), 'A: off with ' .. tostring(off), F)
   end
   F = new_world(true, false, {}, { src = '\n' .. PR_SRC })
   expect(has(F, 'path_redraw_skip: NOT applied (PathfinderRenderer is not the stock one'), 'A: moved file', F)
   F = new_world(true, false, {}, { other_mod = true })
   expect(has(F, 'path_redraw_skip: NOT applied (another mod is installed)'), 'A: the other mod', F)
   F = new_world(true, false, {}, { no_class = true })
   expect(has(F, 'path_redraw_skip: NOT applied (PathfinderRenderer not found)'), 'A: no class', F)
end
print('A ok')

-- B
local failures, total_ops, total_errors, skipped, stock_runs = 0, 0, 0, 0, 0
local function fail(tag, msg) failures = failures + 1; if failures <= 5 then print(tag .. ': ' .. msg) end end
local function strip(e) return (tostring(e):gsub('^[^:]*:%d+: ', '')) end

local function run_seed(seed, ace)
   local tag = 'seed ' .. seed .. (ace and ' ace' or ' plain')
   local npc = seed % 4 == 0
   local cfgS = { ['mods.stonehearth.show_hearthling_paths'] = seed % 3 == 0, ['mods.stonehearth.show_npc_paths'] = npc }
   local cfgF = { ['mods.stonehearth.show_hearthling_paths'] = cfgS['mods.stonehearth.show_hearthling_paths'], ['mods.stonehearth.show_npc_paths'] = npc }
   local S, F = new_world(false, ace, cfgS), new_world(true, ace, cfgF)
   if not has(F, 'path_redraw_skip: applied') then fail(tag, 'not applied: ' .. table.concat(F.log, ' / ')); return end
   local R = rng_new(seed * 31 + (ace and 7 or 0))
   local N = 5
   local function setup(W)
      W.ents, W.paths, W.ds = {}, {}, {}
      for k = 1, N do
         local e = { name = 'e' .. k, player_id = (k % 2 == 0) and 'p1' or 'p2', loc = P3(k, 0, k),
                     renderer_data = (k <= 3) and { can_visualize_paths = true } or nil }
         W.ents[k] = e
         local ds = { traces = {} }
         function ds:trace(name) local tr = { live = true }; function tr:on_changed(fn) self.fn = fn; return self end; function tr:destroy() self.live = false end; ds.traces[#ds.traces + 1] = tr; return tr end
         function ds:get_data() return { current_path = W.paths[k] } end
         W.ds[k] = ds
      end
   end
   setup(S); setup(F)
   local function call(W, fn) local ok, err = pcall(fn, W); return ok and 'ok' or ('ERR ' .. strip(err)) end
   for step = 1, OPS do
      total_ops = total_ops + 1
      local op, k = R.int(1, 100), R.int(1, N)
      local npts, x, z, flag, pid = R.int(0, 4), R.int(-9, 9), R.int(-9, 9), R.int(1, 2) == 1, R.int(1, 2) == 1 and 'p1' or 'p2'
      local what, fn
      if op <= 8 then
         what = 'create'
         fn = function(W)
            local old = W.renderers[k]
            if old and not old.gone then old.r:destroy(); old.gone = true end
            local r = W.PR()
            W.renderers[k] = { r = r }
            r:initialize({ get_entity = function() return W.ents[k] end }, W.ds[k])
         end
      elseif op <= 40 then
         what = 'path'
         fn = function(W)
            local pts = nil
            if npts > 0 then pts = {}; for p = 1, npts do pts[p] = P3(x + p, 1, z - p) end end
            W.paths[k] = pts
            for _, tr in ipairs(W.ds[k].traces) do if tr.live and tr.fn then tr.fn() end end
         end
      elseif op <= 65 then
         what = 'step'
         fn = function(W)
            W.ents[k].loc = P3(x, 0, z)
            for _, tr in ipairs(W.ents[k].grid_traces or {}) do if tr.live and tr.fn then tr.fn() end end
         end
      elseif op <= 70 then
         what = 'no_location'
         fn = function(W)
            W.ents[k].loc = nil
            for _, tr in ipairs(W.ents[k].grid_traces or {}) do if tr.live and tr.fn then tr.fn() end end
         end
      elseif op <= 78 then
         what = 'visibility'
         fn = function(W)
            W.visible[W.ents[k]] = flag
            for _, l in ipairs(W.listeners) do if l.live and l.ev == 'stonehearth:visible_volume_changed' then l.fn(l.s, {}) end end
         end
      elseif op <= 86 then
         what = 'config'
         fn = function(W)
            W.env.radiant.util.get_config = W.env.radiant.util.get_config   -- (same fake; the value changes below)
            local key = 'mods.stonehearth.show_hearthling_paths'
            local c = (W == S) and cfgS or cfgF
            c[key] = flag
            W.PR.on_config_changed()   -- settings_call_handler.lua:5
         end
      elseif op <= 92 then
         what = 'color'
         fn = function(W)
            W.colors[pid] = flag and { x = 10 * k, y = 20, z = 30 } or nil
            for _, l in ipairs(W.listeners) do if l.live and l.ev == 'stonehearth:presence_datastore_changed:player_color' then l.fn(l.s, { player_id = pid }) end end
         end
      else
         what = 'destroy'
         fn = function(W) local rr = W.renderers[k]; if rr and not rr.gone then rr.r:destroy(); rr.gone = true end end
      end
      local r1, r2 = call(S, fn), call(F, fn)
      if r1:sub(1, 3) == 'ERR' then total_errors = total_errors + 1 end
      if r1 ~= r2 then fail(tag, string.format('step %d %s: S %s / F %s', step, what, r1, r2)); return end
      if #S.nodes ~= #F.nodes then fail(tag, string.format('step %d %s: %d vs %d nodes', step, what, #S.nodes, #F.nodes)); return end
      for j = 1, #S.nodes do
         local a, b = S.nodes[j], F.nodes[j]
         local la, lb = table.concat(a.lines, ';'), table.concat(b.lines, ';')
         if la ~= lb then fail(tag, string.format('step %d %s: node %d lines\n  S %s\n  F %s', step, what, j, la, lb)); return end
         if a.uploaded ~= b.uploaded then fail(tag, string.format('step %d %s: node %d shows\n  S %s\n  F %s', step, what, j, tostring(a.uploaded), tostring(b.uploaded))); return end
         if (a.creates > 0) ~= (b.creates > 0) then fail(tag, string.format('step %d %s: node %d buffers made: S %d, F %d', step, what, j, a.creates, b.creates)); return end
         if (a.destroyed or false) ~= (b.destroyed or false) then fail(tag, string.format('step %d %s: node %d destroyed differs', step, what, j)); return end
      end
   end
   local st = F.mod._path_redraw_skip
   skipped = skipped + st.skipped
   stock_runs = stock_runs + st.stock
end
for seed = 1, SEEDS do run_seed(seed, false); run_seed(seed, true) end
if skipped == 0 then failures = failures + 1; print('coverage: no redraw was skipped') end
print(string.format('%s: %d seeds x %d ops x 2 class libraries, %d errors passed through, %d redraws skipped, %d stock redraws, %d failures%s',
      failures == 0 and 'PASS' or 'FAIL', SEEDS, OPS, total_errors, skipped, stock_runs, failures, MUT and (' (mutation ' .. MUT .. ')') or ''))
if failures > 0 then os.exit(1) end
