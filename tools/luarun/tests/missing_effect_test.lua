-- Offline test for stonehearth_expanded_bugfix missing_effect (our words; written from the stock files only).
-- Loads the REAL radiant effect_manager.lua + effect_tracks.lua (radiant.smod 1.1.0.949) twice: stock, and patched by
-- stonehearth_expanded_bugfix_server.lua. A fake file store stands in for the game's resources (ACE's load_json semantics: cached,
-- quiet when report_error_if_nonexistent = false, reports "invalid file path" otherwise).
--  A. existing effects only: random sequences (start effects with every track type - animation with / without its
--     animation file, sound, trigger, light, generic, looping -, args, stop, time passing): stock and patched give the
--     identical event log (effect-list adds / removes / params, timers and durations, trigger and finished callbacks)
--  B. missing effects: stock reports 2 errors and throws (the action aborts) and leaves its effect-list entry for good;
--     patched: no error, no effect-list entry, finished callback exactly 1000 ms later, manager's effect list emptied,
--     stop() before the end works; one log line per missing path; existing effects in the same run still stock
--  C. guard off / the other mod installed / moved stock function: not applied
-- Usage: luarun.exe <lua dll> missing_effect_test.lua <stock effect_manager.lua> <stock effect_tracks.lua> <stonehearth_expanded_bugfix_server.lua> [seeds] [steps]
local EM_PATH, ET_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local SEEDS, STEPS = tonumber(arg[4] or '200'), tonumber(arg[5] or '400')
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local EM_SRC, ET_SRC, MOD_SRC = read(EM_PATH), read(ET_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local function make_rng(seed)
   local s = seed % 2147483647; if s <= 0 then s = s + 2147483646 end
   return function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
end

-- the fake game data: effects (by name) and animations
local FX = {
   walk = { tracks = { a = { type = 'animation_effect', animation = 'walk.json' } } },
   fidget = { tracks = { a = { type = 'animation_effect', animation = 'fidget.json', start_frame = 3, speed = 2 },
                         s = { type = 'sound_effect', duration = 700, start_time = 100 } } },
   noanim = { tracks = { a = { type = 'animation_effect', animation = 'not_there.json' } } },
   chime = { tracks = { t = { type = 'trigger_effect', start_time = 300, info = { k = 1 } },
                        s = { type = 'sound_effect', end_time = 900 } } },
   glow = { tracks = { l = { type = 'light', loop = false, end_frame = 12 }, g = { type = 'cubemitter', duration = 400 } } },
   loop = { tracks = { s = { type = 'sound_effect', loop = true } } },
   aura = { tracks = { o = { type = 'activity_overlay_effect' } } },
   status = { tracks = { u = { type = 'unit_status_effect', duration = 1500 } } },
   empty = { tracks = {} },
}
local ANIMS = { ['/anim/walk.json'] = 830, ['/anim/fidget.json'] = 1250 }
local EXISTING = { 'walk', 'fidget', 'noanim', 'chime', 'glow', 'loop', 'aura', 'status', 'empty' }
local MISSING = { 'sit_on_ground', 'dance' }

local W
local function world(patched, opts)
   opts = opts or {}
   W = { now = 0, timers = {}, nt = 0, log = {}, ev = {}, cached = {}, errors = 0 }
   local function E(...) W.ev[#W.ev + 1] = table.concat({ ... }, ' ') end
   local files = { anim_table = { effects_root = '/fx', animation_root = '/anim' } }
   for name, json in pairs(FX) do files['/fx/' .. name .. '.json'] = json end
   _G.stonehearth_expanded_bugfix = nil
   _G.aoc = opts.other_mod and {} or nil
   local class = function()
      local c = {}; c.__index = c
      return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
   end
   _G._radiant = { csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end },
                   res = { load_animation = function(p)
                      local d = ANIMS[p]
                      if not d then return nil end
                      return { get_duration = function() return d end, get_reposition = function() return 'rep:' .. p end }
                   end } }
   _G.stonehearth = { physics = { _blink = false } }
   _G.radiant = {
      class = class,
      log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
              write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_bugfix.missing_effect' and opts.off then return false end return d end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.required_loaded = function() b(a) end end end },
      gamestate = { now = function() return W.now end,
                    set_timer = function(name, ms, fn)
                       W.nt = W.nt + 1
                       local t = { due = W.now + ms, fn = fn, alive = true, n = W.nt }
                       W.timers[#W.timers + 1] = t
                       E('timer', tostring(name), tostring(ms))
                       return { destroy = function() if t.alive then t.alive = false; E('timer_destroy', tostring(name)) end end }
                    end },
      resources = { load_json = function(uri, enable_caching, report)
         local json
         if enable_caching or enable_caching == nil then json = W.cached[uri] end
         if not json then
            json = files[uri]
            if json == nil and (report or report == nil) then
               W.errors = W.errors + 1; E('ERROR invalid file path', uri)
            end
            if enable_caching or enable_caching == nil then W.cached[uri] = json end
         end
         return json
      end },
      verify = function(c, msg) if not c then W.errors = W.errors + 1; E('ERROR verify', tostring(msg)) end return c end,
      assert = function(c, ...) if not c then error('assert: ' .. string.format(...)) end end,
      check = { is_table = function() end, is_string = function() end },
      entities = { get_animation_table = function() return 'anim_table' end, get_component_data = function() return nil end,
                   set_animation_table = function() end },
   }
   local ET = assert(loadstring(opts.moved and ('-- moved\n' .. ET_SRC) or ET_SRC, '@radiant/modules/effects/effect_tracks.lua'))()
   local real_require = require
   _G.require = function(p) if p == 'modules.effects.effect_tracks' then return ET end return real_require(p) end
   local EM = assert(loadstring(EM_SRC, '@radiant/modules/effects/effect_manager.lua'))()
   _G.require = real_require
   radiant.mods = { require = function(p) if p == 'radiant.modules.effects.effect_tracks' then return ET end return nil end }
   W.ET, W.EM, W.stock_init = ET, EM, ET.__init
   if patched then
      assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
      W.required_loaded()
   end
   function W.entity(id)
      local list = { valid = true }
      function list:add_effect(path, start) E('add_effect', id, path, tostring(start)); return { add_param = function(_, k, v) E('param', id, path, k, tostring(v)) end, path = path } end
      function list:remove_effect(e) E('remove_effect', id, e.path) end
      function list:is_valid() return self.valid end
      return { get_id = function() return id end, get_uri = function() return 'test:entity:' .. id end,
               add_component = function(_, name) if name == 'effect_list' then E('add_component', id); return list end return {} end,
               get_component = function() return nil end }
   end
   function W.advance(dt)
      local target = W.now + dt
      while true do
         local best
         for _, t in ipairs(W.timers) do
            if t.alive and t.due <= target and (not best or t.due < best.due or (t.due == best.due and t.n < best.n)) then best = t end
         end
         if not best then break end
         W.now = best.due; best.alive = false; best.fn()
      end
      W.now = target
   end
end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- one random sequence; returns the event log
local function run(patched, seed, steps, names)
   world(patched)
   local rnd = make_rng(seed)
   local ents, mgrs, running = {}, {}, {}
   for i = 1, 3 do ents[i] = W.entity(i); mgrs[i] = W.EM(ents[i]) end
   for _ = 1, steps do
      local op = rnd(10)
      if op <= 5 then
         local i = rnd(3)
         local name = names[rnd(#names)]
         local args = rnd(3) == 1 and { color = rnd(9) } or nil
         local ok, eff = pcall(function() return mgrs[i]:start_effect(name, rnd(3) == 1 and rnd(500) or nil, nil, args) end)
         if ok then
            eff:set_finished_cb(function() W.ev[#W.ev + 1] = 'finished ' .. i .. ' ' .. name end)
            eff:set_trigger_cb(function(info) W.ev[#W.ev + 1] = 'trigger ' .. i .. ' ' .. name .. ' ' .. tostring(info and info.k) end)
            running[#running + 1] = eff
         else
            W.ev[#W.ev + 1] = 'THROW ' .. name
         end
      elseif op <= 6 and #running > 0 then
         local k = rnd(#running)
         running[k]:stop()
         W.ev[#W.ev + 1] = 'stopped'
         table.remove(running, k)
      else
         W.advance(rnd(800))
      end
   end
   W.advance(100000)
   return W.ev, mgrs
end

-- A
local same = 0
for seed = 1, SEEDS do
   local a = table.concat(run(false, seed, STEPS, EXISTING), '\n')
   local b = table.concat(run(true, seed, STEPS, EXISTING), '\n')
   if a ~= b then
      local la, lb = {}, {}
      for l in (a .. '\n'):gmatch('(.-)\n') do la[#la + 1] = l end
      for l in (b .. '\n'):gmatch('(.-)\n') do lb[#lb + 1] = l end
      for i = 1, math.max(#la, #lb) do if la[i] ~= lb[i] then error(string.format('FAILED: A seed %d line %d: stock "%s" / patched "%s"', seed, i, tostring(la[i]), tostring(lb[i]))) end end
   end
   same = same + 1
end
expect(W.errors == 0, 'A: no errors for existing effects')
print(string.format('A ok: %d seeds x %d steps, existing effects: identical event logs', same, STEPS))

-- B
world(false)
do
   local e = W.entity(7); local m = W.EM(e)
   local ok = pcall(function() return m:start_effect('sit_on_ground') end)
   expect(not ok and W.errors == 2, 'B: stock throws after 2 reported errors (got errors ' .. W.errors .. ')')
   local left = false
   for _, l in ipairs(W.ev) do if l == 'add_effect 7 /fx/sit_on_ground.json 0' then left = true end end
   for _, l in ipairs(W.ev) do if l:find('remove_effect 7 /fx/sit_on_ground.json', 1, true) then left = false end end
   expect(left, 'B: stock leaves the effect-list entry')
end
world(true)
expect(#W.log >= 1 and W.log[1]:find('missing_effect: applied', 1, true), 'B: applied')
do
   local e = W.entity(7); local m = W.EM(e)
   local done = {}
   local eff = m:start_effect('sit_on_ground'):set_finished_cb(function() done[#done + 1] = W.now end)
   expect(W.errors == 0, 'B: no errors')
   for _, l in ipairs(W.ev) do expect(not l:find('add_effect 7 /fx/sit_on_ground', 1, true), 'B: no effect-list entry') end
   expect(next(m._effects) == eff, 'B: in the manager while running')
   W.advance(999); expect(#done == 0 and not eff:is_finished(), 'B: not before 1000 ms')
   W.advance(1); expect(#done == 1 and done[1] == 1000 and eff:is_finished(), 'B: finished at 1000 ms')
   expect(next(m._effects) == nil, 'B: removed from the manager')
   local eff2 = m:start_effect('sit_on_ground')
   eff2:stop()
   expect(next(m._effects) == nil, 'B: stop() works')
   W.advance(2000)
   local eff3 = m:start_effect('walk')                                -- existing effect in the same run: stock
   local added = false
   for _, l in ipairs(W.ev) do if l == 'add_effect 7 /fx/walk.json 3000' then added = true end end
   expect(added and W.errors == 0, 'B: existing effect still stock')
   m:start_effect('dance'); m:start_effect('dance'); m:start_effect('sit_on_ground')
   local lines, first = 0, nil                                        -- (other guards' "applied" lines come first)
   for _, l in ipairs(W.log) do if l:find('which does not exist', 1, true) then lines = lines + 1; first = first or l end end
   expect(lines == 2 and first:find('test:entity:7 asked for effect "sit_on_ground" (/fx/sit_on_ground.json)', 1, true), 'B: one line per missing path')
   expect(stonehearth_expanded_bugfix._missing_effect_runs == 5, 'B: 5 missing-effect runs')
end
local mixed_err = 0
for seed = 1, 50 do
   local names = { 'walk', 'chime', 'loop', 'sit_on_ground', 'dance', 'status' }
   run(true, seed + 900, STEPS, names)
   mixed_err = mixed_err + W.errors
   for _, l in ipairs(W.ev) do expect(not l:find('THROW', 1, true), 'B: no throw in mixed sequences') end
end
expect(mixed_err == 0, 'B: no errors in mixed sequences')
print('B ok: missing effects play a 1 s pause, no errors, no effect-list entry; existing ones stock')

-- C
world(true, { off = true }); expect(W.ET.__init == W.stock_init and W.log[1]:find('NOT applied (off', 1, true), 'C: off')
world(true, { other_mod = true }); expect(W.ET.__init == W.stock_init and W.log[1]:find('NOT applied (another mod is installed', 1, true), 'C: the other mod')
world(true, { moved = true }); expect(W.ET.__init == W.stock_init and W.log[1]:find('not the stock one', 1, true), 'C: moved')
print('C ok')
print('PASS')
