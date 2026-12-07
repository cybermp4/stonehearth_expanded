-- Offline test for the Workshop mod Hearthling Names (workshop\cy_hearthling_names\call_handlers\names_call_handler.lua,
-- the controller of cy_hearthling_names:toggle_names). A copy of names_client_test.lua (Stonehearth Expanded's own
-- names) with the mod's names, plain labels (no bubble text) at collision height + 2, and part X. Mock client: entities with unit_info and a collision
-- box, render entities whose node takes text nodes (a destroy on a node whose entity is gone is an error, as the engine's
-- node handle would be stale), an async get_population answer, the realtime interval and user_settings.
--  A. show: one population request; labels only after the answer, one per valid rendered citizen with a name, at
--     collision height + 2, attached to the hearthling's own node; the call handler returns shown = true
--  B. refresh (the 1 s interval): a new citizen gets a label; a citizen gone from the list loses it (destroyed); a dead
--     entity's label is only forgotten (never destroyed); a renamed one is replaced; a citizen not rendered yet gets one
--     once rendered
--  C. hide: every label destroyed, the interval stopped; a population answer that comes after the hide is ignored, and
--     one for an older show is ignored too
--  D. off switch (false / 0 / "off"): no request, nothing shown; switched off while shown: hidden
--  E. names: accents dropped (Latin-1), other non-ASCII letters '?', control characters left out, an i18n key never shown,
--     the display name when there is no custom name; citizens as a NumberMap (:each) or as a plain table
--  F. an error while updating is counted and logged (at most 3 lines), nothing thrown; a second load keeps the state
--  X. Stonehearth Expanded's names in the stonehearth manifest: no request, nothing shown, the answer says why, one log
--     line, the manifest read once; an unreadable manifest counts as "no Expanded"
-- Usage: luarun.exe <lua dll> ws_names_test.lua <names_call_handler.lua>
-- The mutations below run inside this test (each must fail); the result line says PASS only if all of them failed.
local SRC_PATH = arg[1]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. p); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local SRC = read(SRC_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local MUT = {
   no_token = { "if token ~= names.token or not names.shown then", "if not names.shown then" },
   destroy_dead = { "if is_valid(rec.entity) and _radiant.client.get_render_entity(rec.entity) ~= nil then", "if true then" },
   no_remove_missing = { "      if not seen[id] then\n         remove_label(id)", "      if false then\n         remove_label(id)" },
   no_rename = { "if rec and rec.text ~= text then", "if false then" },
   no_ascii = { "   if not s:find('[^\\32-\\126]') then", "   if true then" },
   switch_ignored = { "   if not switched_on() then\n", "   if false then\n" },
   no_timer_stop = { "      names.timer:destroy()\n", "" },
   no_gap = { "return y + LABEL_GAP", "return y" },
   expanded_ignored = { "   if expanded_runs() then\n", "   if false then\n" },
   expanded_wrong_key = { "functions[EXPANDED_FUNCTION] ~= nil", "functions.toggle_names ~= nil" },
   expanded_every_time = { "   if names.expanded == nil then\n", "   if true then\n" },
}

local function run(src, mutation)
   local failures = 0
   local function expect(c, what) if not c then failures = failures + 1; if not mutation then print('FAIL: ' .. what) end end end
   local function near(a, b) return type(a) == 'number' and math.abs(a - b) < 1e-9 end

   -- ---------------------------------------------------------------- mock client
   local logs, config, timers, requests = {}, {}, {}, {}
   local function Point3(x, y, z) return { x = x, y = y, z = z } end
   local function make_node(owner)
      local node = { texts = {} }
      function node:add_text_node(text)
         local t = { raw = text, text = (text:gsub('[\1-\4]', '')), owner = owner, destroyed = false }
         function t:set_position(p) self.pos = p end
         function t:destroy()
            if not self.owner.valid then error('destroy on a node whose entity is gone') end
            if self.destroyed then error('destroyed twice') end
            self.destroyed = true
         end
         table.insert(node.texts, t)
         return t
      end
      return node
   end
   local entities = {}
   local function Entity(id, name, opts)
      opts = opts or {}
      local e = { id = id, valid = true, rendered = opts.rendered ~= false, height = opts.height or 4,
                  data = { custom_name = name, display_name = opts.display_name } }
      e.node = make_node(e)
      function e:is_valid() return self.valid end
      function e:get_id() return self.id end
      function e:get_component(name)
         if name == 'stonehearth:unit_info' then
            return { get_data = function() return e.data end }
         elseif name == 'region_collision_shape' then
            if opts.no_shape then return nil end
            return { get_region = function() return { get = function() return { get_bounds = function()
               return { get_size = function() return { y = e.height } end } end } end } end }
         end
      end
      entities[id] = e
      return e
   end
   local function NumberMap(list)
      local m = { items = list }
      return setmetatable(m, { __index = { each = function(self)
         local i = 0
         return function() i = i + 1; local e = self.items[i]; if e then return e.id, e end end
      end } })
   end
   local pop_data = { citizens = nil }
   local pop_error = false
   local population = { get_data = function() if pop_error then error('boom') end return pop_data end }

   local G = setmetatable({}, { __index = _G })
   G._G = G
   G._radiant = {
      csg = { Point3 = Point3 },
      client = { get_render_entity = function(e)
         if type(e) == 'table' and e.valid and e.rendered then
            return { get_node = function() return e.node end }
         end
      end },
      call = function(fn)
         local req = { fn = fn }
         table.insert(requests, req)
         return { done = function(self, cb) req.cb = cb; return self end }
      end,
   }
   -- the stonehearth manifest the mod reads (the base game's: no Expanded function), how often it was read
   local manifest = { functions = { get_population = { controller = 'file(x)' } } }
   local manifest_reads, manifest_error = 0, false
   G.radiant = {
      log = { write_ = function(cat, lvl, msg) table.insert(logs, msg) end },
      util = { get_global_config = function(key, default) local v = config[key]; if v == nil then return default end return v end },
      set_realtime_interval = function(name, ms, fn)
         local t = { fn = fn, ms = ms, destroyed = false }
         function t:destroy() self.destroyed = true end
         table.insert(timers, t)
         return t
      end,
      resources = { load_manifest = function(name)
         manifest_reads = manifest_reads + 1
         if manifest_error then error('cannot read the manifest') end
         if name == 'stonehearth' then return manifest end
      end },
   }
   G.class = function() local c = {}; c.__index = c; return setmetatable(c, { __call = function(cls) return setmetatable({}, cls) end }) end
   -- strict globals, as the game: reading an undeclared global raises
   setmetatable(G, { __index = function(_, k)
      local v = rawget(_G, k)
      if v == nil then error("variable '" .. tostring(k) .. "' is not declared", 2) end
      return v
   end })

   local function load_module()
      local chunk = assert(loadstring(src))
      setfenv(chunk, G)
      return chunk()
   end
   local ok, Handler = pcall(load_module)
   if not ok then
      expect(false, 'the file loads: ' .. tostring(Handler))
      return failures
   end
   local names = rawget(G, 'cy_hearthling_names_state')
   expect(type(names) == 'table', 'the state table is a global')
   local handler = Handler()
   local function toggle() return handler:toggle_names({ player_id = 'player_1' }, {}) end
   local function answer(i, pop) local r = requests[i or #requests]; r.cb({ population = pop or population }) end
   local function tick() for _, t in ipairs(timers) do if not t.destroyed then t.fn() end end end
   local function live_labels(e) local n, last = 0, nil; for _, t in ipairs(e.node.texts) do if not t.destroyed then n = n + 1; last = t end end; return n, last end

   -- ---------------------------------------------------------------- A. show
   local a = Entity(1, 'Ada Stone')
   local b = Entity(2, 'Jörg Ærøskøbing', { height = 5 })
   local c = Entity(3, 'Not Rendered', { rendered = false })
   local d = Entity(4, '', { display_name = 'i18n(stonehearth:entities.humans.x)' })
   pop_data.citizens = NumberMap({ a, b, c, d })
   local r = toggle()
   expect(r and r.shown == true, 'A: the call handler returns shown = true')
   expect(#requests == 1 and requests[1].fn == 'stonehearth:get_population', 'A: one population request')
   expect(#a.node.texts == 0, 'A: no label before the answer')
   answer(1)
   local na, la = live_labels(a)
   expect(na == 1 and la.text == 'Ada Stone', 'A: Ada gets her label')
   expect(la and la.raw == 'Ada Stone', 'A: a plain label, the name as it is (' .. tostring(la and la.raw) .. ')')
   expect(la and la.pos and near(la.pos.y, 6) and la.pos.x == 0 and la.pos.z == 0, 'A: label at collision height + 2 (' .. tostring(la and la.pos and la.pos.y) .. ')')
   local nb, lb = live_labels(b)
   expect(nb == 1 and lb.text == 'Jorg AEroskobing' and near(lb.pos.y, 7), 'E: accents dropped (' .. tostring(lb and lb.text) .. ')')
   expect(#c.node.texts == 0, 'A: a citizen not rendered gets no label (yet)')
   expect(#d.node.texts == 0, 'E: an i18n key is never shown as a name')
   expect(names.label_count() == 2, 'A: 2 labels (' .. names.label_count() .. ')')
   expect(#timers == 1 and timers[1].ms == 1000, 'A: one 1 s interval')

   -- ---------------------------------------------------------------- B. refresh
   local e5 = Entity(5, 'New Arrival')
   c.rendered = true
   pop_data.citizens = NumberMap({ a, b, c, d, e5 })
   tick()
   expect(live_labels(e5) == 1, 'B: a new citizen gets a label')
   expect(live_labels(c) == 1, 'B: a citizen rendered later gets a label')
   a.data.custom_name = 'Ada Hammer'
   tick()
   local na2, la2 = live_labels(a)
   expect(na2 == 1 and la2.text == 'Ada Hammer' and a.node.texts[1].destroyed, 'B: a renamed citizen gets the new name, the old label destroyed')
   b.valid = false                                     -- died: entity (and its node) gone
   pop_data.citizens = NumberMap({ a, c, d, e5 })
   local ok_b = pcall(tick)
   expect(ok_b, 'B: a dead citizen\'s label is not destroyed on a gone node')
   expect(names.labels[2] == nil and names.counts.gone >= 1, 'B: the dead citizen\'s label is forgotten')
   pop_data.citizens = NumberMap({ a, c, d })          -- e5 left the town
   tick()
   expect(live_labels(e5) == 0 and names.labels[5] == nil, 'B: a citizen gone from the list loses the label')
   local made_before = names.counts.made
   tick(); tick()
   expect(names.counts.made == made_before, 'B: an unchanged list makes no new labels')

   -- ---------------------------------------------------------------- C. hide
   r = toggle()
   expect(r and r.shown == false, 'C: the second toggle hides')
   expect(live_labels(a) == 0 and live_labels(c) == 0 and names.label_count() == 0, 'C: every label destroyed')
   expect(timers[1].destroyed, 'C: the interval stopped')
   -- a late answer after the hide
   toggle()                                            -- show (request 2)
   toggle()                                            -- hide before its answer
   answer(2)
   expect(names.label_count() == 0 and live_labels(a) == 0, 'C: an answer after the hide shows nothing')
   -- show, hide, show: the first show's answer comes last
   toggle()                                            -- request 3
   toggle()
   toggle()                                            -- request 4
   answer(4)
   expect(live_labels(a) == 1, 'C: the current show draws')
   local stranger = Entity(9, 'From Another Save')
   answer(3, { get_data = function() return { citizens = NumberMap({ stranger }) } end })   -- e.g. the save before a load
   tick()
   expect(live_labels(a) == 1 and live_labels(stranger) == 0 and names.label_count() == 2, 'C: an older show\'s answer is ignored (' .. names.label_count() .. ')')
   toggle()                                            -- hide
   expect(names.label_count() == 0, 'C: hidden again')

   -- ---------------------------------------------------------------- D. off switch
   for _, off in ipairs({ false, 0, 'off', ' FALSE ' }) do
      config['mods.cy_hearthling_names.alt_toggle'] = off
      local n = #requests
      r = toggle()
      expect(r and r.shown == false and #requests == n, 'D: switched off (' .. tostring(off) .. '): nothing shown, no request')
   end
   config['mods.cy_hearthling_names.alt_toggle'] = nil
   toggle(); answer()
   expect(names.label_count() == 2, 'D: unset = on')
   config['mods.cy_hearthling_names.alt_toggle'] = false
   toggle()
   expect(names.shown == false and names.label_count() == 0, 'D: switched off while shown: hidden')
   config['mods.cy_hearthling_names.alt_toggle'] = true

   -- ---------------------------------------------------------------- E. names, plain table
   local asc = names._ascii
   expect(asc('A\1B\127C') == 'ABC', 'E: control characters left out (' .. asc('A\1B\127C') .. ')')
   expect(asc('Zoë 李 \240\159\152\128!') == 'Zoe ? ?!', 'E: other letters are one ? each (' .. asc('Zoë 李 \240\159\152\128!') .. ')')
   expect(asc('ßÿþ') == 'ssyth', 'E: Latin-1 small letters (' .. asc('ßÿþ') .. ')')
   expect(asc(nil) == '', 'E: no name, no text')
   local f = Entity(6, nil, { display_name = 'Wandering Fox', no_shape = true })
   pop_data.citizens = { [1] = a, [6] = f }
   toggle(); answer()
   local nf, lf = live_labels(f)
   expect(nf == 1 and lf.text == 'Wandering Fox' and near(lf.pos.y, 6), 'E: display name when no custom name; default height 4 + 2 (plain-table citizens)')
   expect(live_labels(a) == 1, 'E: plain-table citizens are read')

   -- ---------------------------------------------------------------- F. errors, second load
   pop_error = true
   local okf = pcall(function() tick(); tick(); tick(); tick() end)
   expect(okf, 'F: an error while updating is not thrown')
   local errlines = 0
   for _, l in ipairs(logs) do if l:find('could not update the name labels') then errlines = errlines + 1 end end
   expect(names.counts.errors == 4 and errlines == 3, 'F: errors counted (' .. names.counts.errors .. '), at most 3 log lines (' .. errlines .. ')')
   pop_error = false
   local ok2, Handler2 = pcall(load_module)
   expect(ok2 and rawget(G, 'cy_hearthling_names_state') == names and names.shown == true, 'F: a second load keeps the same state')
   toggle()
   expect(names.label_count() == 0, 'F: hidden after the reload')

   -- ---------------------------------------------------------------- X. Stonehearth Expanded installed
   expect(manifest_reads == 1, 'X: the manifest was read once for all the toggles above (' .. manifest_reads .. ')')
   local function fresh_state()
      rawset(G, 'cy_hearthling_names_state', nil)
      local okl, H = pcall(load_module)
      expect(okl, 'X: the file loads again: ' .. tostring(H))
      handler = okl and H() or handler
      return rawget(G, 'cy_hearthling_names_state')
   end
   manifest = { functions = { get_population = { controller = 'file(x)' },
                              stonehearth_expanded_toggle_names = { controller = 'file(stonehearth_expanded/names_client.lua)' } } }
   local nx = fresh_state()
   local reads0, nreq, nlog = manifest_reads, #requests, #logs
   local rx = toggle()
   expect(rx and rx.shown == false and type(rx.why) == 'string' and rx.why:find('Expanded', 1, true), 'X: with Expanded: not shown, the answer says why (' .. tostring(rx and rx.why) .. ')')
   toggle(); toggle()
   expect(#requests == nreq and nx.label_count() == 0 and not nx.shown, 'X: with Expanded: no population request, no labels')
   expect(manifest_reads == reads0 + 1, 'X: the manifest is read once (' .. (manifest_reads - reads0) .. ')')
   local xlines = 0
   for i = nlog + 1, #logs do if logs[i]:find('Stonehearth Expanded is installed', 1, true) then xlines = xlines + 1 end end
   expect(xlines == 1 and nx.counts.expanded == 3, 'X: one log line (' .. xlines .. '), 3 toggles counted (' .. nx.counts.expanded .. ')')
   -- an unreadable manifest: as without Expanded (the mod works)
   manifest_error = true
   local ny = fresh_state()
   nreq = #requests
   local ry = toggle()
   expect(ry and ry.shown == true and #requests == nreq + 1, 'X: an unreadable manifest counts as no Expanded')
   answer()
   expect(ny.label_count() >= 1, 'X: ... and the labels show')
   toggle()
   manifest_error = false
   return failures
end

local failures = run(SRC, nil)
local mut_bad = {}
for name, m in pairs(MUT) do
   local from, to = m[1], m[2]
   local s, e = SRC:find(from, 1, true)
   if not s then
      table.insert(mut_bad, name .. ' (anchor not found)')
   else
      local msrc = SRC:sub(1, s - 1) .. to .. SRC:sub(e + 1)
      local ok, f = pcall(run, msrc, name)
      if ok and f == 0 then table.insert(mut_bad, name .. ' (passed)') end
   end
end
table.sort(mut_bad)
for _, m in ipairs(mut_bad) do print('FAIL: mutation ' .. m .. ' - it must fail') end
local n_mut = 0
for _ in pairs(MUT) do n_mut = n_mut + 1 end
print(string.format('ws_names_test: %s (%d failures, %d of %d mutations caught)', (failures == 0 and #mut_bad == 0) and 'PASS' or 'FAIL',
   failures + #mut_bad, n_mut - #mut_bad, n_mut))
