-- Offline test for stonehearth_expanded_bugfix_client presence_beacon_wait (error path, on by default; beta 2 feedback M5: Engine Error
-- "presence_renderer.lua:280: attempt to index local 'render_entity' (a nil value)" when a third player embarked in an
-- existing multiplayer save).
-- Loads the REAL stock renderers/presence/presence_renderer.lua in its own environment per world (stock world S, fixed
-- world F = with the REAL stonehearth_expanded_bugfix_client.lua loaded as the baked stonehearth/stonehearth_expanded/bugfix_client.lua), each with a
-- plain class() and with ACE's own class library + ACE's real ace_presence_renderer.lua mixed in (what an ACE client
-- has). A fake client answers the two server calls (is_camp_placed_command, get_player_banners_command) when the test
-- flushes them, gives a banner a render entity only once the test "streams" it, and fires real-time timers on tick.
--  A. on by default (applied), off with the switch, stand-down on a moved file / no class (the other mod: applied)
--  B. banners of two other players, one not rendered yet: stock raises the user's error in the answer's callback; fixed:
--     no error, the rendered one's beacon at once, the other's after it is streamed and the timer fired, each once
--  C. the camp is placed while waiting: the timer is cancelled (none alive), stock's stop ends the started beacon, and no
--     beacon starts later
--  D. the renderer is destroyed while waiting: the timer fires and asks nothing; no beacon starts
--  E. a banner that never gets a render entity: 30 retries, then one log line and no timer
--  F. every banner rendered: the same calls and beacons as stock, no timer
--  G. the camp is placed while the first answer is on its way: no timer afterwards
-- Usage: luarun.exe <lua dll> presence_beacon_wait_test.lua <stock presence_renderer.lua> <stonehearth_expanded_bugfix_client.lua>
--        <ACE stonehearth_ace dir> [mutation]
--   mutation: no_guard | no_retry | no_cancel | no_destroy_check | no_cap (the test must FAIL with any of them)
local PR_PATH, CLIENT_PATH, ACE_DIR, MUT = arg[1], arg[2], arg[3], arg[4]
if MUT == '-' or MUT == '' then MUT = nil end
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local PR_SRC, CLIENT_SRC = read(PR_PATH), read(CLIENT_PATH)
local ACE_PR_SRC = read(ACE_DIR .. '/monkey_patches/ace_presence_renderer.lua')
local function edit(from, to)
   local s, e = CLIENT_SRC:find(from, 1, true)
   assert(s and not CLIENT_SRC:find(from, e + 1, true), 'mutation anchor not found once: ' .. from)
   CLIENT_SRC = CLIENT_SRC:sub(1, s - 1) .. to .. CLIENT_SRC:sub(e + 1)
end
if MUT == 'no_guard' then edit('if render_entity then                                  -- [stonehearth_expanded]', 'if true then --')
elseif MUT == 'no_retry' then edit('self._stonehearth_expanded_beacon_timer = radiant.set_realtime_timer(', 'self._stonehearth_expanded_beacon_timer = nil and radiant.set_realtime_timer(')
elseif MUT == 'no_cancel' then edit('      cancel(self)\n      return stock_stop(self, ...)', '      return stock_stop(self, ...)')
elseif MUT == 'no_destroy_check' then edit('if self._stonehearth_expanded_beacons_wanted and self._datastore_trace ~= nil then', 'if self._stonehearth_expanded_beacons_wanted then')
elseif MUT == 'no_cap' then edit('if tries > BEACON_TRIES then', 'if false then')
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

local fails = 0
local function expect(c, m, W) if not c then fails = fails + 1; print('FAIL: ' .. m .. (W and ('\n   log: ' .. table.concat(W.log, ' / ')) or '')) end end

-- one world: opts.fixed (load our client file), opts.ace (ACE's class library + ACE's renderer patch), opts.cfg, opts.src,
-- opts.other_mod, opts.no_class
local function new_world(opts)
   local W = { log = {}, calls = {}, pending = {}, timers = {}, rendered = {}, effects = {}, errors = {}, required = {},
               banners = {}, camp_placed = false, next_effect = 0 }
   local env = setmetatable({}, { __index = _G })
   env._G = env
   env.class = opts.ace and ACE_CLASS or function()
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end })
   end
   local function promise(name, answer)
      local p = {}
      function p:done(fn) W.pending[#W.pending + 1] = { name = name, fn = fn, answer = answer }; return self end
      return p
   end
   env._radiant = {
      csg = {},
      call_obj = function(service, cmd)
         W.calls[#W.calls + 1] = service .. ' ' .. cmd
         if cmd == 'is_camp_placed_command' then return promise(cmd, function() return { camp_placed = W.camp_placed } end) end
         if cmd == 'get_player_banners_command' then
            return promise(cmd, function() local b = {}; for k, v in pairs(W.banners) do b[k] = v end; return { banners = b } end)
         end
         error('unexpected call ' .. tostring(cmd))
      end,
      client = {
         get_player_id = function() return 'player_1' end,
         get_render_entity = function(entity) return W.rendered[entity] end,
      },
   }
   env.require = function(name)
      if name == 'constants' or name == 'lib.csg.csg_lib' then return {} end
      if name == 'stonehearth.renderers.presence.presence_renderer' then return W.PR end   -- (ACE's patch)
      error('unexpected require ' .. tostring(name))
   end
   local function listen(obj, ev, a, b)
      if ev == 'radiant:required_loaded' then W.required[#W.required + 1] = function() (b or a)(a) end end
      return { destroy = function() end }
   end
   env.radiant = {
      log = { write_ = function(_, _, m, ...) W.log[#W.log + 1] = select('#', ...) > 0 and string.format(m, ...) or m end,
              create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end },
      util = { get_global_config = function(k, d) local v = (opts.cfg or {})[k]; if v == nil then return d end; return v end },
      events = { listen = listen },
      entities = { get_component_data = function() return { sphere = 'sphere', cursors = {} } end,
                   destroy_entity = function() end },
      mods = { require = function(p)
         if p == 'stonehearth.renderers.presence.presence_renderer' and not opts.no_class then return W.PR end
         return nil end },
      set_realtime_timer = function(reason, ms, fn)
         local t = { reason = reason, ms = ms, fn = fn, alive = true }
         function t:destroy() self.alive = false end
         W.timers[#W.timers + 1] = t
         return t
      end,
      mixin = function(into, from) for k, v in pairs(from) do if type(v) == 'function' then into[k] = v end end end,
   }
   env.stonehearth = {
      selection = { select_location = function() return {} end },
      presence_client = { initialize_presence_datastore = function() end },
      constants = { multiplayer = { connection_state = { DISCONNECTED = 'disconnected' } } },
   }
   W.PR = setfenv(assert(loadstring(opts.src or PR_SRC, '@stonehearth/renderers/presence/presence_renderer.lua')), env)()
   if opts.ace then
      env.radiant.mixin(W.PR, setfenv(assert(loadstring(ACE_PR_SRC, '@stonehearth_ace/monkey_patches/ace_presence_renderer.lua')), env)())
   end
   if opts.fixed then
      env.aoc = opts.other_mod and {} or nil
      env.stonehearth_expanded_bugfix_client = nil
      setfenv(assert(loadstring(CLIENT_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua')), env)()
      for _, f in ipairs(W.required) do f() end
      env.aoc = nil
      W.mod = env.stonehearth_expanded_bugfix_client
   end
   -- the client's answers, delivered the way the engine runs a done callback (an error is reported, the rest goes on)
   function W.flush()
      local list = W.pending
      W.pending = {}
      for _, p in ipairs(list) do
         local ok, err = pcall(p.fn, p.answer())
         if not ok then W.errors[#W.errors + 1] = tostring(err) end
      end
   end
   function W.tick()
      local list = {}
      for _, t in ipairs(W.timers) do list[#list + 1] = t end
      for _, t in ipairs(list) do
         if t.alive then t.alive = false; t.fn() end
      end
   end
   function W.live_timers() local c = 0; for _, t in ipairs(W.timers) do if t.alive then c = c + 1 end end; return c end
   function W.banner_calls() local c = 0; for _, s in ipairs(W.calls) do if s:find('get_player_banners_command', 1, true) then c = c + 1 end end; return c end
   function W.render_entity(name)                                       -- a banner's render entity on this client
      local re = { name = name }
      function re:start_client_only_effect(effect)
         W.next_effect = W.next_effect + 1
         W.effects[#W.effects + 1] = 'start ' .. name .. ' ' .. effect
         return W.next_effect
      end
      function re:stop_client_only_effect(id) W.effects[#W.effects + 1] = 'stop ' .. name .. ' ' .. tostring(id) end
      function re:is_valid() return true end
      return re
   end
   function W.new_renderer()
      local r = setmetatable({}, W.PR)
      local trace = {}
      function trace:on_changed(fn) self.fn = fn; return self end
      function trace:push_object_state() if self.fn then self.fn() end; return self end
      function trace:destroy() self.ended = true end
      local ds = { trace_data = function() return trace end, get_data = function() return { players = {} } end }
      local render_entity = { get_entity = function() return { id = 'presence' } end, get_node = function() return { id = 'node' } end }
      r:initialize(render_entity, ds)
      return r
   end
   return W
end

local function has(W, s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function count(list, s) local c = 0; for _, l in ipairs(list) do if l:find(s, 1, true) then c = c + 1 end end return c end

-- A ------------------------------------------------------------------------------------------------------------------------
for _, ace in ipairs({ false, true }) do
   local tag = ace and ' (ACE)' or ''
   local F = new_world({ fixed = true, ace = ace })
   expect(has(F, 'presence_beacon_wait: applied'), 'A: on by default' .. tag, F)
   for _, off in ipairs({ false, 0, '0', 'false', 'off' }) do
      F = new_world({ fixed = true, ace = ace, cfg = { ['mods.stonehearth_expanded_bugfix.presence_beacon_wait'] = off } })
      expect(has(F, 'presence_beacon_wait: NOT applied (off'), 'A: off with ' .. tostring(off) .. tag, F)
   end
   F = new_world({ fixed = true, ace = ace, src = '\n' .. PR_SRC })
   expect(has(F, 'presence_beacon_wait: NOT applied (PresenceRenderer is not the stock one'), 'A: moved file' .. tag, F)
   F = new_world({ fixed = true, ace = ace, other_mod = true })
   expect(has(F, 'presence_beacon_wait: applied'), 'A: the other mod: applied (the other mod has no fix of this bug)' .. tag, F)
   F = new_world({ fixed = true, ace = ace, no_class = true })
   expect(has(F, 'presence_beacon_wait: NOT applied (PresenceRenderer not found)'), 'A: no class' .. tag, F)
end

-- a world with the renderer of player_1 (no camp yet) and the banners of player_2 (rendered) and player_3 (not yet)
local function start(opts)
   local W = new_world(opts)
   W.banners = { player_1 = 'banner_1', player_2 = 'banner_2', player_3 = 'banner_3' }
   W.rendered.banner_1 = W.render_entity('banner_1')
   W.rendered.banner_2 = W.render_entity('banner_2')
   if opts.all then W.rendered.banner_3 = W.render_entity('banner_3') end
   W.r = W.new_renderer()
   W.flush()                                                           -- is_camp_placed: no -> the banners are asked for
   if not opts.hold then W.flush() end                                 -- the banners' answer
   return W
end

for _, ace in ipairs({ false, true }) do
   local tag = ace and ' (ACE)' or ''
   -- B
   local S = start({ ace = ace })
   expect(#S.errors == 1 and S.errors[1]:find("attempt to index local 'render_entity' (a nil value)", 1, true)
          and S.errors[1]:find('presence_renderer.lua:280', 1, true), 'B' .. tag .. ': stock raises the user\'s error: ' .. table.concat(S.errors, ' / '))
   local F = start({ fixed = true, ace = ace })
   expect(#F.errors == 0, 'B' .. tag .. ': fixed: no error: ' .. table.concat(F.errors, ' / '), F)
   expect(count(F.effects, 'start banner_2') == 1 and count(F.effects, 'banner_3') == 0, 'B' .. tag .. ': the rendered banner\'s beacon at once: ' .. table.concat(F.effects, '; '))
   expect(count(F.effects, 'banner_1') == 0, 'B' .. tag .. ': no beacon on the own banner')
   expect(F.live_timers() == 1 and F.timers[1].ms == 2000, 'B' .. tag .. ': one 2 s timer waits')
   F.tick(); F.flush()                                                 -- still not streamed: asked again, waits again
   expect(F.banner_calls() == 2 and F.live_timers() == 1 and count(F.effects, 'banner_3') == 0, 'B' .. tag .. ': asked again, still waiting')
   F.rendered.banner_3 = F.render_entity('banner_3')                   -- streamed
   F.tick(); F.flush()
   expect(count(F.effects, 'start banner_3') == 1 and count(F.effects, 'start banner_2') == 1, 'B' .. tag .. ': the late banner\'s beacon once, the other not again: ' .. table.concat(F.effects, '; '))
   expect(F.live_timers() == 0, 'B' .. tag .. ': no timer left')
   F.tick(); F.flush()
   expect(F.banner_calls() == 3, 'B' .. tag .. ': nothing asked after all beacons run')
   local n = F.mod and F.mod._presence_beacon_wait
   expect(n and n.late == 1 and n.waited == 2 and n.tries == 2, 'B' .. tag .. ': counts ' .. tostring(n and (n.late .. '/' .. n.waited .. '/' .. n.tries)))
   expect(has(F, 'presence_beacon_wait: patched code is running: 1 banner(s) not rendered on this client yet'), 'B' .. tag .. ': logged', F)
   -- C
   F = start({ fixed = true, ace = ace })
   F.r:_on_camp_placed_changed({ player_id = 'player_1', new_value = true })
   expect(F.live_timers() == 0, 'C' .. tag .. ': the camp placed: the timer is cancelled')
   expect(count(F.effects, 'stop banner_2') == 1, 'C' .. tag .. ': stock\'s stop ends the started beacon: ' .. table.concat(F.effects, '; '))
   F.rendered.banner_3 = F.render_entity('banner_3')
   F.tick(); F.flush()
   expect(count(F.effects, 'banner_3') == 0 and F.banner_calls() == 1, 'C' .. tag .. ': no beacon after the camp is placed')
   -- D
   F = start({ fixed = true, ace = ace })
   F.r:destroy()
   F.rendered.banner_3 = F.render_entity('banner_3')
   F.tick(); F.flush()
   expect(F.banner_calls() == 1 and count(F.effects, 'banner_3') == 0, 'D' .. tag .. ': the renderer is gone: nothing asked, no beacon')
   -- E
   F = start({ fixed = true, ace = ace })
   for _ = 1, 40 do F.tick(); F.flush() end
   expect(F.banner_calls() == 31, 'E' .. tag .. ': 30 retries after the first try (' .. F.banner_calls() .. ' calls)')
   expect(F.live_timers() == 0 and has(F, 'presence_beacon_wait: 1 banner(s) still had no render entity on this client after 30 tries'), 'E' .. tag .. ': then it stops, with one log line', F)
   expect(#F.errors == 0, 'E' .. tag .. ': no error')
   -- F
   S = start({ ace = ace, all = true })
   F = start({ fixed = true, ace = ace, all = true })
   table.sort(S.effects); table.sort(F.effects)
   expect(#S.errors == 0 and table.concat(S.calls, ';') == table.concat(F.calls, ';') and table.concat(S.effects, ';') == table.concat(F.effects, ';'),
          'F' .. tag .. ': every banner rendered: the same as stock\n   ' .. table.concat(S.effects, ';') .. '\n   ' .. table.concat(F.effects, ';'))
   expect(F.live_timers() == 0, 'F' .. tag .. ': no timer')
   -- G
   F = start({ fixed = true, ace = ace, hold = true })
   F.r:_on_camp_placed_changed({ player_id = 'player_1', new_value = true })
   F.flush()                                                           -- the first answer arrives after the camp was placed
   expect(F.live_timers() == 0, 'G' .. tag .. ': no timer after the camp was placed')
end

if fails > 0 then print('FAIL: ' .. fails .. (MUT and (' (mutation ' .. MUT .. ')') or '')) else print('PASS' .. (MUT and (' (mutation ' .. MUT .. ')') or '')) end
