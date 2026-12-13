-- Offline test for the client fix of the other mod batch 3 (on by default since 2026-11-22; the stock worlds set it off):
--  B4 the twin  stonehearth_expanded_bugfix_client party_outline_release on the real stock party_renderer.lua + party_editor_service.lua
--            (a counting stand-in for stonehearth.hilight: an outline is on while its request count is above 0):
--            a party removed while selected keeps its members' outlines in stock until the selection next changes, and
--            the editor still holds the removed renderer; with the switch on the outlines go at the removal, _selected is
--            cleared, the next selection change touches nothing, and a party that stays works as stock (select, deselect,
--            member joins / leaves). Also: on by default, off when set off, and the span check stands down on a changed file.
--            Everything runs twice: with a plain class() and with ACE's own class library (<ACE dir>/radiant/lib/
--            unclasslib.lua, which ACE puts in place of radiant's, so in an ACE game every class() class is built by it):
--            there a class's own destroy sits at __user_destroy and PartyRenderer.destroy answers with the library's
--            wrapper (83-89, 284-295).
-- Usage: luarun.exe <lua dll> client_batch3_fixes_test.lua <stock stonehearth dir> <stonehearth_expanded_bugfix_client.lua>
--        <ACE stonehearth_ace dir> [mutation]
--   mutation = keep     the release loop does nothing: must FAIL
--   mutation = select   _selected is not cleared: must FAIL
--   mutation = destroyspan   the guard reads PR.destroy again (ACE's class library's wrapper): must FAIL
local K, CLIENT_PATH, A, MUTATION = arg[1], arg[2], arg[3], arg[4]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function edit(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply: ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
local CLIENT_SRC = read(CLIENT_PATH)
if MUTATION == 'keep' then
   CLIENT_SRC = edit(CLIENT_SRC, '               request:destroy()\n               n.released', '               n.released')
elseif MUTATION == 'select' then
   CLIENT_SRC = edit(CLIENT_SRC, '         self._selected = nil                                          -- its party is gone', '         -- its party is gone')
elseif MUTATION == 'destroyspan' then
   CLIENT_SRC = edit(CLIENT_SRC, "rawget(PR, '__user_destroy') or PR.destroy", 'PR.destroy')
elseif MUTATION then error('unknown mutation') end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end
-- ACE's class library, loaded once from the Workshop file under its real name; the globals it sets are put back
local function ace_class_lib(ace_dir)
   local names = { 'class', 'typeof', 'classof', 'implements', 'is_a', 'shared' }
   local saved = {}
   for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
   assert(loadstring(read(ace_dir .. '/radiant/lib/unclasslib.lua'), '@stonehearth_ace/radiant/lib/unclasslib.lua'))()
   local c = rawget(_G, 'class')
   for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
   return c
end
local ACE_CLASS = ace_class_lib(assert(A, 'usage: <stock stonehearth dir> <stonehearth_expanded_bugfix_client.lua> <ACE stonehearth_ace dir> [mutation]'))

local W
local function entity(id) return { _id = id, get_id = function(self) return self._id end, is_valid = function() return true end, get_component = function() return nil end } end
local function world(on, renderer_src, ace_cls)
   W = { log = {}, listen = {}, outline = {}, negative = 0, selection_cb = nil, trace_destroyed = 0 }
   _G.stonehearth_expanded_bugfix_client, _G.aoc = nil, nil
   _G._radiant = { call_obj = function() return { done = function(self) return self end } end }
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end,
              create_logger = function() return setmetatable({}, { __index = function() return function(self) return self end end }) end },
      util = { get_global_config = function(k, d) if on ~= nil and k == 'mods.stonehearth_expanded_bugfix.party_outline_release' then return on end return d end },   -- on = nil: the default
      events = { listen = function(obj, ev, a, b)
         if obj == radiant and ev == 'radiant:required_loaded' then W.listen[#W.listen + 1] = function() (b or a)(a) end end
         if ev == 'stonehearth:selection_changed' then W.selection_cb = a end
         return { destroy = function() end } end },
      mods = { require = function(p) return W.modules[p] end },
   }
   _G.class = ace_cls and ACE_CLASS
              or function() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end }) end
   _G.stonehearth = {
      hilight = { hilight_entity = function(_, e)
         local id = e:get_id()
         W.outline[id] = (W.outline[id] or 0) + 1
         local done = false
         return { destroy = function() if done then return end; done = true; W.outline[id] = W.outline[id] - 1; if W.outline[id] < 0 then W.negative = W.negative + 1 end end }
      end },
      selection = { get_selected = function() return W.selected end },
   }
   local PR = assert(loadstring(renderer_src or read(K .. '/services/client/party_editor/party_renderer.lua'), '@stonehearth/services/client/party_editor/party_renderer.lua'))()
   _G.require = function(name) assert(name == 'services.client.party_editor.party_renderer', name); return PR end
   local PE = assert(loadstring(read(K .. '/services/client/party_editor/party_editor_service.lua'), '@stonehearth/services/client/party_editor/party_editor_service.lua'))()
   W.modules = { ['stonehearth.services.client.party_editor.party_renderer'] = PR,
                 ['stonehearth.services.client.party_editor.party_editor_service'] = PE }
   assert(loadstring(CLIENT_SRC, '@stonehearth/stonehearth_expanded/bugfix_client.lua'))()
   for _, f in ipairs(W.listen) do f() end
   -- a party entity whose component data the test changes; on_changed runs the renderer's update at once
   W.parties = {}
   local svc = PE()
   svc:initialize()
   W.svc = svc
   svc._unit_control = { get_data = function() return { parties = W.parties } end }
end
local function party(id, members)
   local p = entity(id)
   local data = { id = id, members = {} }
   for _, m in ipairs(members) do data.members[m:get_id()] = { entity = m } end
   local cbs = {}
   p.get_component = function(_, name)
      if name ~= 'stonehearth:party' then return nil end
      return { get_data = function() return data end,
               trace_data = function() local t = {}
                  function t:on_changed(f) cbs[#cbs + 1] = f; return t end
                  function t:push_object_state() for _, f in ipairs(cbs) do f() end; return t end
                  function t:destroy() cbs = {}; W.trace_destroyed = W.trace_destroyed + 1 end   -- stock's destroy (20-26)
                  return t end }
   end
   p._data, p._changed = data, function() for _, f in ipairs(cbs) do f() end end
   return p
end
local function outlines() local t = {}; for id, c in pairs(W.outline) do if c > 0 then t[#t + 1] = id end end; table.sort(t); return table.concat(t, ',') end
local function select_entity(e) W.selected = e; W.selection_cb() end

-- the same scenario in each world; returns what was seen at each step
local function scenario()
   local r = {}
   local a, b, c = entity('a'), entity('b'), entity('c')
   local p1 = party('p1', { a, b })
   W.parties.p1 = p1
   W.svc:_update_parties()
   select_entity(p1)
   r.selected = outlines()
   -- a member joins and one leaves while selected (stock behaviour either way)
   p1._data.members.c = { entity = c }; p1._changed()
   p1._data.members.a = nil; p1._changed()
   r.changed = outlines()
   -- deselect and select again
   select_entity(entity('tree'))
   r.deselected = outlines()
   select_entity(p1)
   r.reselected = outlines()
   -- the party is removed while selected
   W.parties.p1 = nil
   W.svc:_update_parties()
   r.removed = outlines()
   r.selected_kept = W.svc._selected ~= nil
   r.trace_destroyed = W.trace_destroyed
   -- the next selection change
   select_entity(entity('rock'))
   r.next = outlines()
   -- a new party works
   local p2 = party('p2', { a })
   W.parties.p2 = p2
   W.svc:_update_parties()
   select_entity(p2)
   r.p2 = outlines()
   select_entity(nil)
   r.p2_off = outlines()
   r.negative = W.negative
   return r
end

world(false)
local s = scenario()
expect(table.concat(W.log, ' '):find('party_outline_release: NOT applied (off', 1, true), 'switch off: NOT applied (off: ' .. table.concat(W.log, ' / '))
expect(s.selected == 'a,b' and s.changed == 'b,c' and s.deselected == '' and s.reselected == 'b,c', 'stock: select / change / deselect')
expect(s.removed == 'b,c' and s.selected_kept, 'stock: the removed party keeps its outlines and stays selected (' .. s.removed .. ')')
expect(s.next == '' and s.p2 == 'a' and s.p2_off == '' and s.negative == 0, 'stock: the next selection change releases them')

world(nil)
expect(table.concat(W.log, ' '):find('party_outline_release: applied', 1, true), 'applied by default: ' .. table.concat(W.log, ' / '))

world(true)
expect(table.concat(W.log, ' '):find('party_outline_release: applied', 1, true), 'applied: ' .. table.concat(W.log, ' / '))
local o = scenario()
expect(o.selected == s.selected and o.changed == s.changed and o.deselected == s.deselected and o.reselected == s.reselected, 'on: a party that stays works as stock')
expect(o.removed == '', 'on: outlines gone at the removal (' .. o.removed .. ')')
expect(not o.selected_kept, 'on: the removed renderer is no longer selected')
expect(o.next == '' and o.p2 == 'a' and o.p2_off == '' and o.negative == 0, 'on: later selections as stock, no count below 0')
expect(stonehearth_expanded_bugfix_client._party_outline_release and stonehearth_expanded_bugfix_client._party_outline_release.released == 2, 'on: two outlines released')

expect(s.trace_destroyed == 1 and o.trace_destroyed == 1, 'stock\'s destroy runs once at the removal (off ' .. s.trace_destroyed .. ', on ' .. o.trace_destroyed .. ')')

-- the same with ACE's class library (as in an ACE game)
world(false, nil, true)
local PRc = W.modules['stonehearth.services.client.party_editor.party_renderer']
expect(rawget(PRc, 'destroy') == nil and debug.getinfo(PRc.destroy, 'S').source:find('unclasslib', 1, true) ~= nil
       and debug.getinfo(rawget(PRc, '__user_destroy'), 'S').linedefined == 20,
       'ACE class library: the emulation has stock\'s destroy at __user_destroy and the wrapper at destroy')
local sc = scenario()
expect(sc.selected == s.selected and sc.changed == s.changed and sc.deselected == s.deselected and sc.reselected == s.reselected
       and sc.removed == s.removed and sc.selected_kept and sc.next == s.next and sc.p2 == s.p2 and sc.p2_off == s.p2_off
       and sc.negative == 0 and sc.trace_destroyed == 1, 'ACE class library, off: as stock above (' .. sc.removed .. ')')
world(true, nil, true)
expect(table.concat(W.log, ' '):find('party_outline_release: applied', 1, true), 'ACE class library: applied: ' .. table.concat(W.log, ' / '))
local oc = scenario()
expect(oc.selected == o.selected and oc.changed == o.changed and oc.deselected == o.deselected and oc.reselected == o.reselected
       and oc.removed == '' and not oc.selected_kept and oc.next == o.next and oc.p2 == o.p2 and oc.p2_off == o.p2_off
       and oc.negative == 0 and oc.trace_destroyed == 1,
       'ACE class library, on: as on above, stock\'s destroy ran once (' .. oc.removed .. ', ' .. oc.trace_destroyed .. ')')
expect(stonehearth_expanded_bugfix_client._party_outline_release and stonehearth_expanded_bugfix_client._party_outline_release.released == 2, 'ACE class library, on: two outlines released')

-- a changed renderer file: stands down (plain class and ACE's class library)
local changed = read(K .. '/services/client/party_editor/party_renderer.lua'):gsub('function PartyRenderer:destroy%(%)\n', 'function PartyRenderer:destroy()\n\n', 1)
for _, ace_cls in ipairs({ false, true }) do
   world(true, changed, ace_cls)
   expect(table.concat(W.log, ' '):find('party_outline_release: NOT applied (PartyRenderer is not the stock one', 1, true),
          'changed file: stands down (ACE class library=' .. tostring(ace_cls) .. '): ' .. table.concat(W.log, ' / '))
end

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
