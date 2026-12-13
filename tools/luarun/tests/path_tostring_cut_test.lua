-- Offline test for stonehearth_expanded_aifix path_tostring_cut (exact; on by default since 2026-11-22; docs\ai_cost.md section 3). Loads the
-- REAL radiant/modules/log.lua (the logger, with a fake _host), the REAL stock find_path_to_reachable_entity.lua and the
-- REAL stonehearth_expanded_aifix_server.lua (as the baked stonehearth/stonehearth_expanded/aifix_server.lua). Fake ai context, entities, pathfinder
-- and path (whose __tostring counts its calls).
--  A. switched off (= false): not applied; default: applied
--  B. on, for every scenario (solved, exhausted, destination destroyed before / while searching, solved after stop,
--     suspended, solved twice) and for log levels 0 / INFO / SPAM: the ai calls, the think output, the cleanup and every
--     log line are the same as stock's; Path / Point3 __tostring: stock 1 + 1 per solution at every level, fixed 0 below
--     SPAM and 1 + 1 at SPAM (the logger's own tostring, same text)
--  C. stand-downs: a moved stock file, the other mod, and the dev mod copy (logger category 'stonehearth_expanded_aifix.*' is not stock's)
-- Usage: luarun.exe <lua dll> path_tostring_cut_test.lua <log.lua> <stock find_path_to_reachable_entity.lua>
--        <stonehearth_expanded_aifix_server.lua>
local LOG_PATH, FP_PATH, MOD_PATH = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local LOG_SRC, FP_SRC, MOD_SRC = read(LOG_PATH), read(FP_PATH), read(MOD_PATH)
local getinfo = debug.getinfo
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { level = 0, lines = {}, trace = {}, tostrings = 0, modlog = {} }
-- radiant/lib/env.lua's __get_current_module_name (the mod folder of the calling file)
_G.__get_current_module_name = function(depth)
   local info = getinfo(depth, 'S')
   if not info.source or info.source:sub(1, 1) ~= '@' then return nil end
   return info.source:match('@([^/\\]*)')
end
_G._host = { get_log_level = function(_, cat) return W.level end,
             log = function(_, cat, level, text) W.lines[#W.lines + 1] = cat .. '|' .. level .. '|' .. text end }
local function class() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
_G.radiant = { class = class, util = { get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
               events = { listen = function(obj, ev, a, b) if obj == radiant and ev == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end
                                      return { destroy = function() end } end,
                          listen_once = function(obj, ev, s, fn) local l = { obj = obj, fn = fn, s = s }
                             function l:destroy() W.trace[#W.trace + 1] = 'destroy_listener'; self.dead = true end
                             obj.pre_destroy = l; return l end },
               entities = { exists = function(e) return e ~= nil and e.valid end },
               on_game_loop_once = function(why, fn) if tostring(why):find('path_tostring_cut', 1, true) then W.loop[#W.loop + 1] = fn end; return { destroy = function() end } end }
_G.stonehearth = {}
_G._radiant = { sim = { Path = {} }, om = { Entity = {} }, csg = { Point3 = {}, Color4 = {} } }
local function new_log()   -- the real logger module, fresh (its level cache is per module)
   local Log = assert(loadstring(LOG_SRC, '@radiant/modules/log.lua'))()
   local mlog = { write_ = function(_, _, f, ...) W.modlog[#W.modlog + 1] = string.format(f, ...) end }
   radiant.log = setmetatable(mlog, { __index = Log })
   return Log
end

-- fakes: path and point (counting __tostring), ai context, entity with a pathfinder
local PT = { __tostring = function(p) W.tostrings = W.tostrings + 1; return string.format('(%d,%d,%d)', p.x, p.y, p.z) end }
local PATH = { __tostring = function(p) W.tostrings = W.tostrings + 1; return '[Path ' .. p.n .. ' points to ' .. p.dest .. ']' end }
local function path(n) local p = setmetatable({ n = n, dest = 'chair' }, PATH)
   function p:get_start_point() return setmetatable({ x = n, y = 1, z = -n }, PT) end; return p end
local function T(s) W.trace[#W.trace + 1] = s end
local function make_ai()
   local ai = { CURRENT = { location = 'loc' } }
   function ai:unprotect_argument(d) T('unprotect ' .. tostring(d.name)) end
   function ai:protect_argument(d) T('protect ' .. tostring(d.name)) end
   function ai:set_think_output(o) T('think_output path ' .. (o and o.path and o.path.n or 'nil')) end
   function ai:reject(m) T('reject ' .. m) end
   return ai
end
local function make_entity()
   local e = { name = 'worker' }
   function e:add_component(n)
      assert(n == 'stonehearth:pathfinder')
      return { find_path_to_entity = function(_, loc, dest, ok_cb, ex_cb, flag)
         T('find_path_to_entity ' .. tostring(loc) .. ' ' .. tostring(dest.name) .. ' ' .. tostring(flag))
         W.cb = { ok = ok_cb, ex = ex_cb }
         return { destroy = function() T('destroy_pathfinder') end } end }
   end
   return e
end
local function dest() return setmetatable({ name = 'chair', valid = true }, { __tostring = function() return 'chair' end }) end

local function load_fp(src) return assert(loadstring(src or FP_SRC, '@stonehearth/ai/actions/find_path_to_reachable_entity.lua'))() end
local function apply(FP, cfg, other_mod, chunk)
   W.modlog, W.cfg, W.loop = {}, cfg or {}, {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_aifix = nil
   radiant.mods = { load_script = function(p) if p == 'stonehearth/ai/actions/find_path_to_reachable_entity.lua' then return FP end error('not stubbed ' .. p) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, chunk or '@stonehearth/stonehearth_expanded/aifix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.modlog) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.modlog, ' / '), 2) end end

-- one scenario on a class: returns the trace, the log lines and the __tostring count
local SCENARIOS = {
   solved = function(a, ai, e, d) a:start_thinking(ai, e, { destination = d }); W.cb.ok(path(7)) end,
   exhausted = function(a, ai, e, d) a:start_thinking(ai, e, { destination = d }); W.cb.ex() end,
   gone_before = function(a, ai, e, d) d.valid = false; a:start_thinking(ai, e, { destination = d }) end,
   gone_while = function(a, ai, e, d) a:start_thinking(ai, e, { destination = d }); d.valid = false; W.cb.ok(path(3)) end,
   destroyed_event = function(a, ai, e, d) a:start_thinking(ai, e, { destination = d }); d.pre_destroy.fn(d.pre_destroy.s) end,
   after_stop = function(a, ai, e, d) a:start_thinking(ai, e, { destination = d }); a:stop_thinking(ai, e, {}); W.cb.ok(path(5)) end,
   suspended = function(a, ai, e, d) ai.CURRENT.location = nil; a:start_thinking(ai, e, { destination = d }) end,
   solved_twice = function(a, ai, e, d) a:start_thinking(ai, e, { destination = d }); local cb = W.cb.ok; cb(path(9)); cb(path(10)) end,
}
local function run(FP, name)
   W.trace, W.lines, W.tostrings, W.cb = {}, {}, 0, nil
   local a = FP()
   local ok, err = pcall(SCENARIOS[name], a, make_ai(), make_entity(), dest())
   if not ok then T('ERROR ' .. tostring(err):gsub('^.-:%d+: ', '')) end
   return table.concat(W.trace, '; '), table.concat(W.lines, '\n'), W.tostrings
end

-- A: off / default
do
   new_log()
   local F0 = load_fp()
   local s0 = F0.start_thinking
   apply(F0, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = false })
   expect(has('path_tostring_cut: NOT applied (off (mods.stonehearth_expanded_aifix.path_tostring_cut = false; default true))') and F0.start_thinking == s0, 'A: switched off')
   new_log()
   local F1 = load_fp()
   local s1 = F1.start_thinking
   apply(F1, {})
   expect(has('path_tostring_cut: applied') and F1.start_thinking ~= s1, 'A: applied by default')
end
print('A ok')

-- B: every scenario at levels 0 / INFO / SPAM, stock vs fixed
local names = {}
for n in pairs(SCENARIOS) do names[#names + 1] = n end
table.sort(names)
for _, level in ipairs({ 0, 5, 9 }) do
   W.level = level
   new_log()
   local FS = load_fp()                         -- stock
   new_log()
   local FF = load_fp()                         -- fixed
   apply(FF, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = true })
   expect(has('path_tostring_cut: applied') and FF.start_thinking ~= FS.start_thinking, 'B: applied (level ' .. level .. ')')
   for _, n in ipairs(names) do
      local ts, ls, cs = run(FS, n)
      local tf, lf, cf = run(FF, n)
      expect(ts == tf, string.format('B level %d %s: same calls\n   stock %s\n   fixed %s', level, n, ts, tf))
      expect(ls == lf, string.format('B level %d %s: same log lines\n   stock %s\n   fixed %s', level, n, ls, lf))
      local sols = (n == 'solved' and 1) or (n == 'solved_twice' and 1) or 0   -- solutions accepted (the second is ignored)
      local stock_n = (n == 'solved' or n == 'solved_twice') and 2 or 0
      expect(cs == stock_n, string.format('B level %d %s: stock stringifies %d (expected %d)', level, n, cs, stock_n))
      expect(cf == (level >= 9 and stock_n or 0), string.format('B level %d %s: fixed stringifies %d', level, n, cf))
      if level >= 9 and sols > 0 then expect(ls:find('found solution: from (', 1, true), 'B: the spam line is there at SPAM: ' .. ls) end
   end
   print('B level ' .. level .. ' ok (' .. #names .. ' scenarios)')
end
expect(has('path_tostring_cut: patched code is running'), 'B: first-run line')

-- C: stand-downs
do
   W.level = 0
   new_log()
   local Fm = load_fp('\n' .. FP_SRC)
   local sm = Fm.start_thinking
   apply(Fm, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = true })
   expect(has('path_tostring_cut: NOT applied (FindPathToReachableEntity is not the stock one') and Fm.start_thinking == sm, 'C: moved -> not applied')
   new_log()
   local Fa = load_fp()
   local sa = Fa.start_thinking
   apply(Fa, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = true }, true)
   -- best-of-2: with the other mod the fix is decided at the first game loop (after the other mod's install, in either load order)
   expect(has('path_tostring_cut: another mod is installed: decided at the first game loop') and Fa.start_thinking == sa and #W.loop == 1, 'C: the other mod -> decided at the first game loop')
   W.loop[1]()
   expect(has('path_tostring_cut: applied at the first game loop') and Fa.start_thinking ~= sa, 'C: the other mod, its fix not in the slot -> ours at the first game loop')
   new_log()
   local Fv = load_fp()
   apply(Fv, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = true }, true)
   local v784 = assert(loadstring('return function() end', '@aoc/patches/v784_reachbackoff.lua'))()
   Fv.start_thinking = v784
   W.loop[1]()
   expect(has("path_tostring_cut: NOT applied at the first game loop (another mod's fix holds FindPathToReachableEntity:start_thinking (v784_reachbackoff.lua)")
          and Fv.start_thinking == v784, 'C: the other mod, its fix in the slot -> ours stands down, the twin stays')
   new_log()
   local Fo = load_fp()
   apply(Fo, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = true }, true)
   local other = assert(loadstring('return function() end', '@aoc/patches/v9999_other.lua'))()
   Fo.start_thinking = other
   W.loop[1]()
   expect(has('path_tostring_cut: NOT applied at the first game loop (FindPathToReachableEntity is not the stock one') and Fo.start_thinking == other,
          'C: the other mod, another file of the other mod in the slot -> not the stock one')
   new_log()
   local Fd = load_fp()
   local sd = Fd.start_thinking
   apply(Fd, { ['mods.stonehearth_expanded_aifix.path_tostring_cut'] = true }, false, '@stonehearth_expanded_aifix/stonehearth_expanded_aifix_server.lua')
   expect(has("path_tostring_cut: NOT applied (this copy is not the baked one (its logger category is 'stonehearth_expanded_aifix.find_path_to_reachable_entity'")
          and Fd.start_thinking == sd, 'C: dev mod copy -> not applied')
end
print('C ok')
print('PASS')
