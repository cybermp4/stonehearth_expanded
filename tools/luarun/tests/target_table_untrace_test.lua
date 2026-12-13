-- Offline test for stonehearth_expanded_bugfix target_table_untrace (on by default; exact; Beta 4 heap census, run
-- 20261128_073657: target_table.lua:129 pre_destroy listeners 379 -> 2,110 -> 8,190 in 60 min, all registry-held).
-- Loads the REAL stock target_table.lua and the REAL stonehearth_expanded_bugfix_server.lua with a fake event system.
--  A. off (switch false): the stock leak reproduced - after destroy() every target's pre_destroy listener is still live,
--     after clear() too
--  B. on by default: destroy() and clear() take every listener of the table down; everything else as stock: values,
--     get_top, a target added again after clear gets a listener again, a target's pre_destroy removes its entry and its
--     listener, unpublish on destroy, the clear event
--  C. stock's own remove_entry is unchanged (still untraces), a moved stock function or the other mod -> not applied
--  D. ACE's class library (destroy kept as __user_destroy, the class's destroy a wrapper): read and replaced there too
-- Usage: luarun.exe <lua dll> target_table_untrace_test.lua <stock target_table.lua> <stonehearth_expanded_bugfix_server.lua>
local TT_PATH, MOD_PATH = arg[1], arg[2]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local TT_SRC, MOD_SRC = read(TT_PATH), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local W = { log = {}, listeners = {}, queue = {}, unpublished = {}, cfg = {} }
local function class() local c = {}; c.__index = c; return c end
local nolog = {}
for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error' }) do nolog[k] = function() return nolog end end
nolog.set_prefix = function() return nolog end
nolog.set_entity = function() return nolog end
local NEXT_ID = 100
local function entity(name)
   NEXT_ID = NEXT_ID + 1
   local e = { id = NEXT_ID, name = name, valid = true }
   function e:get_id() return self.id end
   function e:is_valid() return self.valid end
   return e
end
local function listen(obj, ev, a, b)
   local l = { obj = obj, ev = ev, self_ = b and a or nil, fn = b or a, dead = false }
   function l:destroy() self.dead = true end
   W.listeners[#W.listeners + 1] = l
   return l
end
local function emit(obj, ev, args)
   for _, l in ipairs(W.listeners) do
      if not l.dead and l.obj == obj and l.ev == ev then if l.self_ then l.fn(l.self_, args) else l.fn(args) end end
   end
end
local function live(ev) local n = 0 for _, l in ipairs(W.listeners) do if not l.dead and (not ev or l.ev == ev) then n = n + 1 end end return n end
_G.class = class
_G.radiant = {
   class = class,
   log = { create_logger = function() return nolog end, write_ = function(_, _, f, ...) W.log[#W.log + 1] = string.format(f, ...) end },
   util = { get_config = function(_, d) return d end,
            get_global_config = function(k, d) if W.cfg[k] ~= nil then return W.cfg[k] end return d end },
   events = { listen = function(obj, ev, a, b)
                 if obj == radiant and (ev == 'radiant:required_loaded' or ev == 'stonehearth_ace:server:required_loaded') then W.required_loaded = function() b(a) end end
                 return listen(obj, ev, a, b) end,
              listen_once = function() return { destroy = function() end } end,
              trigger_async = function(obj, ev, args) W.queue[#W.queue + 1] = { obj, ev, args } end,
              trigger = function(obj, ev, args) emit(obj, ev, args) end,
              unpublish = function(obj) W.unpublished[#W.unpublished + 1] = obj end },
   set_realtime_interval = function() return { destroy = function() end } end,
   get_realtime = function() return 0 end,
}
_G.stonehearth = { constants = {} }
local TT_NAME = '@stonehearth/components/target_tables/target_table.lua'
local function load_tt(src)
   local TT = assert(loadstring(src or TT_SRC, TT_NAME))()
   assert(type(TT) == 'table' and TT.set_value, 'stock TargetTable')
   return TT
end
local function apply(TT, cfg, other_mod)
   W.log, W.cfg = {}, cfg or {}
   _G.aoc = other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   radiant.mods = { load_script = function(p) if p == 'stonehearth/components/target_tables/target_table.lua' then return TT end error('not stubbed ' .. tostring(p)) end,
                    require = function() return nil end }
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end
local function new_table(TT, name)
   local t = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() end } }, TT)
   t:initialize(); t:create(name); t:activate()
   return t
end
local function fresh() W.listeners, W.queue, W.unpublished = {}, {}, {} end

-- A. off: stock leak
do
   local TT = load_tt()
   apply(TT, { ['mods.stonehearth_expanded_bugfix.target_table_untrace'] = false })
   expect(has('target_table_untrace: NOT applied (off (mods.stonehearth_expanded_bugfix.target_table_untrace = false; default true))'), 'A: off')
   fresh()
   local t, a, b, c = new_table(TT, 'aggro'), entity('a'), entity('b'), entity('c')
   t:set_value(a, 3); t:set_value(b, 5); t:modify_value(c, 2)
   expect(live('radiant:entity:pre_destroy') == 3, 'A: one listener per target')
   t:destroy()
   expect(live('radiant:entity:pre_destroy') == 3 and #W.unpublished == 1, 'A: stock destroy keeps all 3 listeners (the leak)')
   fresh()
   local t2 = new_table(TT, 'aggro')
   t2:set_value(a, 1); t2:set_value(b, 1)
   t2:clear()
   expect(live('radiant:entity:pre_destroy') == 2 and next(t2:get_entries()) == nil, 'A: stock clear keeps the listeners of the dropped entries')
end
print('A ok')

-- B. on by default
do
   local TT = load_tt()
   apply(TT)
   expect(has('target_table_untrace: applied'), 'B: applied by default')
   fresh()
   local t, a, b, c = new_table(TT, 'aggro'), entity('a'), entity('b'), entity('c')
   t:set_value(a, 3); t:set_value(b, 5); t:modify_value(c, 2); t:modify_value(c, 4)
   local top, score = t:get_top()
   expect(top == c and score == 6 and t:get_value(a) == 3, 'B: values and get_top as stock')
   expect(live('radiant:entity:pre_destroy') == 3, 'B: one listener per target (as stock)')
   emit(b, 'radiant:entity:pre_destroy')
   expect(t:get_value(b) == nil and live('radiant:entity:pre_destroy') == 2, 'B: a target destroyed: its entry and listener go (stock)')
   t:destroy()
   expect(live('radiant:entity:pre_destroy') == 0 and #W.unpublished == 1 and W.unpublished[1] == t, 'B: destroy takes the listeners down and unpublishes')
   expect(has('target_table_untrace: patched code is running: 2 target listeners taken down with their table'), 'B: log line')
   fresh()
   local t2 = new_table(TT, 'aggro')
   t2:set_value(a, 1); t2:set_value(b, 1)
   W.queue = {}
   t2:clear()
   expect(live('radiant:entity:pre_destroy') == 0 and next(t2:get_entries()) == nil, 'B: clear takes the listeners down with the entries')
   expect(#W.queue == 1 and W.queue[1][2] == 'stonehearth:target_table_changed' and W.queue[1][3][1] == 'clear', 'B: the clear event as stock')
   t2:clear()
   expect(#W.queue == 1, 'B: clearing an empty table sends nothing (stock)')
   t2:set_value(a, 7)
   expect(live('radiant:entity:pre_destroy') == 1 and t2:get_value(a) == 7, 'B: a target added again gets a listener again')
   emit(a, 'radiant:entity:pre_destroy')
   expect(t2:get_value(a) == nil and live('radiant:entity:pre_destroy') == 0, 'B: and its destroy still removes the entry')
   t2:remove_entry(12345)
   expect(live() == 0, 'B: remove_entry of an unknown id does nothing (stock)')
end
print('B ok')

-- C. moved stock function, the other mod
do
   local moved = TT_SRC:gsub('function TargetTable:clear%(%)', '\nfunction TargetTable:clear()', 1)
   local TT = load_tt(moved)
   local stock_clear = TT.clear
   apply(TT)
   expect(has('target_table_untrace: NOT applied (TargetTable is not the stock one') and TT.clear == stock_clear, 'C: a moved stock function -> not applied')
   local TT2 = load_tt()
   local d2 = TT2.destroy
   apply(TT2, nil, true)
   expect(has('target_table_untrace: NOT applied (another mod is installed)') and TT2.destroy == d2, 'C: the other mod -> not applied')
end
print('C ok')

-- D. ACE's class library: the class's own destroy at __user_destroy, destroy itself a common wrapper
do
   local TT = load_tt()
   local user_destroy = TT.destroy
   rawset(TT, '__user_destroy', user_destroy)
   TT.destroy = function(self) return TT.__user_destroy(self) end      -- (ACE's class_mt:destroy calls __user_destroy)
   apply(TT)
   expect(has('target_table_untrace: applied'), 'D: applied with ACE\'s class library')
   fresh()
   local t, a = new_table(TT, 'aggro'), entity('a')
   t:set_value(a, 1)
   t:destroy()
   expect(live('radiant:entity:pre_destroy') == 0 and #W.unpublished == 1, 'D: destroy untraces and runs the class\'s own destroy once')
end
print('D ok')
print('PASS')
