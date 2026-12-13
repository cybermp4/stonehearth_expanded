-- path_stream_skip_test.lua - offline test of path_stream_skip (RC 3 round 3, package P2; exact cost while no one can
-- see paths, switch mods.stonehearth.stonehearth_expanded_path_stream_skip): the patched stock PathFinderComponent
-- (patches\smod\stonehearth\components\pathfinder\pathfinder_component.lua :7, :287, :304, :307) with the real baked.lua.
--  A. the file: stock's line count, only those lines differ, set_current_path at 293-306, __init at 80-86 and
--     find_path_to_entity at 127-141 (our mods' pins) as in stock;
--  B. stock and patched worlds fed the same random script of walkers setting and clearing paths, 50 ms ticks, the
--     realtime poll every 250 ms, while the two path settings, remote connections, the open game and the player count
--     change: the server-side _sv.current_path equals stock's after every call; a model of the stream (a datastore marked
--     during a tick is sent at its end) and of the client's path renderer (show_hearthling_paths read live,
--     show_npc_paths read once at load): from the first poll after paths can be seen (a setting on, or a remote player
--     possible) the client copies equal stock's at every tick end; marks were saved while no one could see paths;
--  C. switch off / helper missing (require throws, require gives nil): stock's marks exactly; a settings or engine
--     read that fails counts as "paths wanted" (stock's marks); the realtime poll cannot be made: stock's marks;
--  D. the hook's ln_probe timer (a C function) around set_current_path: still holds, in step;
--  E. the slot check: the twin file listed in own() over set_current_path is replaced by ours at the first game loop;
--     a file not listed is left; switch off: the twin is left;
--  F. mutations (each must FAIL): always | nomarkall | noremote | nosticky | noplayers
-- Usage: luarun.exe <lua dll> path_stream_skip_test.lua <stock pathfinder_component.lua> <patched pathfinder_component.lua>
--        <baked.lua> [mutation]
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'baked_p2_lib.lua')
local STOCK_PATH, PATCHED_PATH, BAKED_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4]
local STOCK_SRC, PATCHED_SRC, BAKED_SRC = L.read(STOCK_PATH), L.read(PATCHED_PATH), L.read(BAKED_PATH)
local P0 = PATCHED_SRC
if MUTATION == 'always' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'local skip = ok and not wanted ', 'local skip = true ')
elseif MUTATION == 'nomarkall' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'n = n + 1 pcall(P.mark, component)', 'n = n + 1')
elseif MUTATION == 'noremote' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'if sim.get_remote_connections_enabled() or sim.is_game_open_to_remote_players() then return true end ', '')
elseif MUTATION == 'nosticky' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'if stonehearth_expanded_paths.npc or get(', 'if get(')
elseif MUTATION == 'noplayers' then
   PATCHED_SRC = L.mutate(PATCHED_SRC, 'return players ~= 1 end', 'return false end')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
L.sandbox()
local expect = L.expect
local FILE = 'stonehearth/components/pathfinder/pathfinder_component.lua'
local HKEY, NKEY = 'mods.stonehearth.show_hearthling_paths', 'mods.stonehearth.show_npc_paths'

-- A --------------------------------------------------------------------------------------------------------------------------
L.shape('path_stream_skip', STOCK_SRC, P0, '7,287,304,307', { { 293, 306 }, { 80, 86 }, { 127, 141 } })

-- the worlds -----------------------------------------------------------------------------------------------------------------
-- the engine side both worlds share: settings, remote state, players
local function new_engine() return { cfg = {}, remote = false, open = false, players = 1, fail = false } end

local function make(src, E, opts)
   opts = opts or {}
   local W
   W = L.world(BAKED_SRC, {
      log = { create_logger = function() return setmetatable({}, { __index = function() return function(self) return self end end }) end },
      util = { get_config = function(k, d) return d end },
      class = L.class, mixin = function() end, lib = { Destructor = {} },
      set_realtime_interval = function(name, ms, fn)
         if opts.no_timer then error('no realtime timers here') end
         W.timers[#W.timers + 1] = { name = name, ms = ms, fn = fn }; return {}
      end,
   })
   W.timers, W.marked = {}, {}
   local get = W.radiant.util.get_global_config
   W.radiant.util.get_global_config = function(k, d)                    -- the switch from W.cfg, the game settings from E
      if k:find('stonehearth_expanded_', 1, true) then return get(k, d) end
      if E.fail then error('config not ready') end
      local v = E.cfg[k]; if v == nil then return d end return v
   end
   if opts.cfg then for k, v in pairs(opts.cfg) do W.cfg[k] = v end end
   W.no_helper = opts.no_helper
   local sim = { get_remote_connections_enabled = function() return E.remote end,
                 is_game_open_to_remote_players = function() return E.open end }
   if opts.no_sim then sim = {} end
   local stonehearth = { player = { get_non_npc_players = function() return {}, E.players end } }
   W.PFC = L.load(W, src, FILE, { stonehearth = stonehearth, _radiant = { sim = sim, csg = { Cube3 = {}, Point3 = {}, Region3 = {} } } },
                  { ['components.pathfinder.bfs_search'] = {}, ['components.pathfinder.ipf_search'] = {}, ['components.pathfinder.astar_search'] = {} })
   if opts.before then opts.before(W.PFC, W) end
   W.comps = {}
   for i = 1, opts.walkers or 12 do
      local c
      c = L.new(W.PFC, { _sv = {}, _entity = { id = i }, __saved_variables = { mark_changed = function() W.marked[c] = true; W.marks = W.marks + 1 end } })
      c:initialize(); c:activate()
      W.comps[i] = c
   end
   W.marks = 0
   W.client = {}                                                         -- the client's copy of each datastore
   function W.stream()                                                   -- tick end: marked datastores are sent
      for c in pairs(W.marked) do
         local p = c._sv.current_path
         W.client[c] = p and table.concat(p, ' ') or 'nil'
      end
      W.marked = {}
   end
   function W.poll() for _, t in ipairs(W.timers) do t.fn() end end
   return W
end

local function sv_path(c) local p = c._sv.current_path; return p and table.concat(p, ' ') or 'nil' end

-- B: the random script -------------------------------------------------------------------------------------------------------
-- returns: server mismatches, client mismatches (while seen), stock marks, patched marks
local function script(seed, opts, ticks, events)
   local rnd = L.lcg(seed)
   local E = new_engine()
   if opts.npc_at_load then E.cfg[NKEY] = true end
   local Ws, Wp = make(STOCK_SRC, E, opts), make(PATCHED_SRC, E, opts)
   local npc_at_load = E.cfg[NKEY]                                       -- the renderer reads it once (pathfinder_renderer.lua:9)
   local server_bad, client_bad, polled_since_seen = 0, 0, false
   for tick = 1, ticks do
      local r = rnd(1000)
      if type(events) == 'function' then events(tick, E)
      elseif events ~= false then
         if r <= 15 then E.cfg[HKEY] = not E.cfg[HKEY]
         elseif r <= 22 then E.cfg[NKEY] = not E.cfg[NKEY]
         elseif r <= 28 then E.remote = not E.remote
         elseif r <= 32 then E.open = not E.open
         elseif r <= 36 then E.players = ({ 1, 1, 2, 0 })[rnd(4)] end
      end
      local seen = (E.cfg[HKEY] or npc_at_load or E.remote or E.open or E.players ~= 1) and true or false
      if not seen then polled_since_seen = false end
      if tick % 5 == 0 then Ws.poll(); Wp.poll(); if seen then polled_since_seen = true end end   -- every 250 ms realtime
      for i = 1, #Ws.comps do                                            -- the walkers' steps
         local k = rnd(6)
         if k <= 3 then
            local n = rnd(8); local pts = {}
            for j = 1, n do pts[j] = 'p' .. rnd(50) end
            local a, b = rnd(n), rnd(n + 1) - 1
            Ws.comps[i]:set_current_path(pts, a, b); Wp.comps[i]:set_current_path(pts, a, b)
         elseif k == 4 then
            Ws.comps[i]:set_current_path(nil); Wp.comps[i]:set_current_path(nil)
         end
         if sv_path(Ws.comps[i]) ~= sv_path(Wp.comps[i]) then server_bad = server_bad + 1 end
      end
      Ws.stream(); Wp.stream()
      if seen and polled_since_seen then
         for i = 1, #Ws.comps do
            if Ws.client[Ws.comps[i]] ~= Wp.client[Wp.comps[i]] then client_bad = client_bad + 1 end
         end
      end
   end
   return server_bad, client_bad, Ws.marks, Wp.marks, Ws, Wp
end

for _, seed in ipairs({ 1, 22, 333, 4444 }) do
   local sb, cb, ms, mp = script(seed, {}, 3000)
   expect(sb == 0, 'B (seed ' .. seed .. '): the server path equals stock\'s after every call (' .. sb .. ' differ)')
   expect(cb == 0, 'B (seed ' .. seed .. '): the client copies equal stock\'s whenever paths can be seen (' .. cb .. ' differ)')
   expect(mp < ms, 'B (seed ' .. seed .. '): marks saved (' .. ms .. ' stock, ' .. mp .. ' patched)')
end
do   -- show_npc_paths on at load, turned off later: the renderer still draws (read once), so nothing is held
   local sb, cb, ms, mp = script(5, { npc_at_load = true }, 600, function(tick, E) if tick == 20 then E.cfg[NKEY] = false end end)
   expect(sb == 0 and cb == 0 and ms == mp, 'B: show_npc_paths on at load, off at tick 20: stock\'s marks and copies (' .. ms .. ' / ' .. mp .. ')')
end
do   -- more than one non-npc player (a second town), nothing else on: nothing held
   local sb, cb, ms, mp = script(15, {}, 600, function(tick, E) if tick == 1 then E.players = 2 end end)
   expect(sb == 0 and cb == 0 and ms == mp, 'B: two non-npc players: stock\'s marks and copies (' .. ms .. ' / ' .. mp .. ')')
end
do   -- a quiet single-player game: every mark is held, and the log says so once per walker at most
   local sb, cb, ms, mp, Ws, Wp = script(6, {}, 400, false)
   expect(sb == 0 and mp == 0 and ms > 0, 'B: no path display, no remote player: no mark (' .. ms .. ' / ' .. mp .. ')')
   expect(Wp.has('stonehearth_expanded: baked: path_stream_skip: a walker\'s path is kept on the server only') ~= nil
          and Wp.count('path_stream_skip: a walker') == 1, 'B: one ran line for the held walkers')
   expect(#Wp.timers == 1 and Wp.timers[1].ms == 250 and #Ws.timers == 0, 'B: one 250 ms realtime poll, patched only')
end
do   -- turning the display on: the next poll sends every held path once
   local E = new_engine()
   local Ws, Wp = make(STOCK_SRC, E), make(PATCHED_SRC, E)
   for i = 1, #Ws.comps do Ws.comps[i]:set_current_path({ 'a' .. i, 'b' }, 1, 2); Wp.comps[i]:set_current_path({ 'a' .. i, 'b' }, 1, 2) end
   Ws.stream(); Wp.stream()
   E.cfg[HKEY] = true
   local before = Wp.marks
   Wp.poll(); Wp.stream()
   local same = true
   for i = 1, #Ws.comps do if Ws.client[Ws.comps[i]] ~= Wp.client[Wp.comps[i]] then same = false end end
   expect(before == 0 and Wp.marks == #Wp.comps and same, 'B: display on: one mark per held walker at the next poll, copies as stock\'s')
   Wp.poll()
   expect(Wp.marks == #Wp.comps, 'B: marked once only')
   expect(Wp.has('path_stream_skip.sent: paths shown again or a remote player possible: the held paths were sent') ~= nil, 'B: said')
end

-- C: stands down ----------------------------------------------------------------------------------------------------------------
local function stock_marks(tag, opts)
   local sb, cb, ms, mp = script(77, opts, 1200)
   expect(sb == 0 and cb == 0 and ms == mp, 'C: ' .. tag .. ': stock\'s marks exactly (' .. ms .. ' / ' .. mp .. ')')
end
stock_marks('switch off (0)', { cfg = { ['mods.stonehearth.stonehearth_expanded_path_stream_skip'] = 0 } })
stock_marks('switch off ("off")', { cfg = { ['mods.stonehearth.stonehearth_expanded_path_stream_skip'] = 'off' } })
stock_marks('helper missing (require throws)', { no_helper = true })
stock_marks('helper missing (require gives nil, as the game)', { no_helper = 'nil' })
stock_marks('engine functions missing', { no_sim = true })
stock_marks('the realtime poll cannot be made', { no_timer = true })
do
   local E = new_engine(); E.fail = true
   local Ws, Wp = make(STOCK_SRC, E), make(PATCHED_SRC, E)
   for i = 1, #Ws.comps do Wp.comps[i]:set_current_path({ 'x' }, 1, 1) end
   expect(Wp.marks == #Wp.comps, 'C: a failing settings read: paths wanted, every call marks (' .. Wp.marks .. ')')
end

-- D: the hook's ln_probe timer (a C function) around set_current_path --------------------------------------------------------
do
   local function c_wrap(fn)
      return coroutine.wrap(function(...)
         local args = { ... }
         while true do args = { coroutine.yield(fn(unpack(args))) } end
      end)
   end
   local sb, cb, ms, mp = script(41, { before = function(PFC) PFC.set_current_path = c_wrap(PFC.set_current_path) end }, 1500)
   expect(sb == 0 and cb == 0 and mp < ms, 'D: under the ln_probe timer: in step, marks saved (' .. ms .. ' / ' .. mp .. ')')
end

-- E: the slot check ---------------------------------------------------------------------------------------------------------------
do
   local W = make(PATCHED_SRC, new_engine())
   local ours = W.PFC.set_current_path
   W.PFC.set_current_path = L.twin_fn('v191_fastpath.lua')
   W.game_loop()
   expect(W.PFC.set_current_path == ours and W.has('baked: path_stream_skip: on (set_current_path') ~= nil
          and W.has('took it back from') ~= nil, 'E: the listed twin: ours back in the slot, said')
end
do
   local W = make(PATCHED_SRC, new_engine())
   W.game_loop()
   expect(W.has('baked: path_stream_skip: on (set_current_path') ~= nil and W.has('in its slot') ~= nil, 'E: nothing over it: on, in its slot')
end
do
   local W = make(PATCHED_SRC, new_engine())
   local other = L.twin_fn('other_fix.lua')
   W.PFC.set_current_path = other
   W.game_loop()
   expect(W.PFC.set_current_path == other and W.has('baked: path_stream_skip: NOT in its slot') ~= nil, 'E: a file not listed is left, said')
end
do
   local W = make(PATCHED_SRC, new_engine(), { cfg = { ['mods.stonehearth.stonehearth_expanded_path_stream_skip'] = false } })
   local twin = L.twin_fn('v191_fastpath.lua')
   W.PFC.set_current_path = twin
   W.game_loop()
   expect(W.PFC.set_current_path == twin and W.has('baked: path_stream_skip: off (') ~= nil, 'E: switch off: the twin left')
end

L.finish(MUTATION)
