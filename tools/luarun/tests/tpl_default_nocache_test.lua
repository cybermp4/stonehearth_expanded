-- Offline test for F3 tpl_default_nocache (docs\building_templates.md F3; on by default since 2026-12-05, docs\aoc_gameplay_fixes_data.md):
-- BuildingService:_collect_default_templates of our baked building_client_service.lua against the stock one, on fake
-- radiant.resources / _radiant.res: with the switch on (default) each built-in template is loaded without radiant's Lua
-- cache and dropped from the engine's JSON cache; off: stock's calls. The headers that reach the list are the same.
-- Usage: luarun.exe <lua dll> tpl_default_nocache_test.lua <stock stonehearth dir> <patched building_client_service.lua> [mutation]
--   mutation = default_off  the switch's default false again: must FAIL
--   mutation = keep_engine  no remove_from_json_cache: must FAIL
local K, BCS_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function replace_once(src, a, b)
   local s, e = src:find(a, 1, true)
   assert(s, 'mutation did not apply: ' .. a)
   return src:sub(1, s - 1) .. b .. src:sub(e + 1)
end
local OURS = read(BCS_PATH)
if MUTATION == 'default_off' then
   OURS = replace_once(OURS, "stonehearth_expanded_tpl_default_nocache', true)", "stonehearth_expanded_tpl_default_nocache', false)")
elseif MUTATION == 'keep_engine' then
   OURS = replace_once(OURS, '_radiant.res.remove_from_json_cache(template_path)', 'local _ = template_path')
elseif MUTATION then error('unknown mutation ' .. MUTATION) end
local fails = 0
local function expect(c, m) if not c then fails = fails + 1; print('FAIL: ' .. m) end end

-- the switch helper block (ours only) and the function, as one chunk
local function extract(src)
   local helper = ''
   local a = src:find('local _stonehearth_expanded_warned = {}', 1, true)
   if a then
      local f = assert(src:find('local function stonehearth_expanded_switch(key, default)', a, true))
      local e = assert(src:find('\nend\n', f, true))
      helper = src:sub(a, e + 4)
   end
   local s = assert(src:find('function BuildingService:_collect_default_templates()', 1, true), 'no _collect_default_templates')
   local e = assert(src:find('\nend\n', s, true))
   return helper .. src:sub(s, e + 4)
end

local TEMPLATES = {
   ['stonehearth:t1'] = { header = { version = 3, name = 'one' }, building = { big = true } },
   ['stonehearth:t2'] = { header = { version = 3, name = 'two' }, building = { big = true } },
   ['stonehearth:t3'] = { header = { name = 'no version' } },
}
local INDEX = { template_tabs = {
   houses = { required_kingdom = 'stonehearth:kingdoms:ascendancy',
              categories = { small = { display_name = 'Small', templates = { a = 'stonehearth:t1', b = { file = 'stonehearth:t2' }, c = 'stonehearth:t3' } } } },
} }

local function run(src, setting)
   local W = { loads = {}, removed = {}, log = {}, list = {} }
   _G.radiant = {
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_tpl_default_nocache' then return setting end return d end },
      resources = { load_json = function(p, cached)
         if p == 'stonehearth:building_templates:index' then return INDEX end
         W.loads[#W.loads + 1] = p .. ' ' .. tostring(cached)
         local t = TEMPLATES[p]
         return t and { header = { version = t.header.version, name = t.header.name }, building = t.building }
      end },
      log = { write_ = function(_, _, _, m) W.log[#W.log + 1] = m end },
      deep_copy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end; return c end,
      empty = function(t) return next(t) == nil end,
   }
   _G._radiant = { res = { remove_from_json_cache = function(p) W.removed[#W.removed + 1] = p end } }
   local BuildingService = {}
   assert(loadstring('local BuildingService = ...\n' .. src, '@building_client_service.lua'))(BuildingService)
   local svc = setmetatable({ _sv = { default_templates = { clear = function() end, add = function(_, k, cd) W.list[k] = cd end } },
                              __saved_variables = { mark_changed = function() end } }, { __index = BuildingService })
   svc:_collect_default_templates()
   table.sort(W.loads); table.sort(W.removed)
   local heads = {}
   for k, cd in pairs(W.list) do
      for _, h in ipairs(cd.template_headers) do heads[#heads + 1] = k .. ':' .. h.name .. ':' .. h.full_path .. ':' .. h.mod_name end
   end
   table.sort(heads)
   return { loads = table.concat(W.loads, ','), removed = table.concat(W.removed, ','), heads = table.concat(heads, ','), log = #W.log }
end

local stock = run(extract(read(K .. '/services/client/building/building_client_service.lua')), nil)
expect(stock.loads == 'stonehearth:t1 nil,stonehearth:t2 nil,stonehearth:t3 nil' and stock.removed == '',
       'stock: every template into both caches (' .. stock.loads .. ' / ' .. stock.removed .. ')')
expect(stock.heads:find('one', 1, true) and stock.heads:find('two', 1, true) and not stock.heads:find('no version', 1, true),
       'stock: the two versioned headers listed (' .. stock.heads .. ')')

local src = extract(OURS)
local NOCACHE_LOADS = 'stonehearth:t1 false,stonehearth:t2 false,stonehearth:t3 false'
local NOCACHE_REMOVED = 'stonehearth:t1,stonehearth:t2,stonehearth:t3'
local cases = {
   { 'unset (the default)', nil, true, 0 }, { 'true', true, true, 0 }, { '1', 1, true, 0 }, { '"on"', ' On ', true, 0 },
   { 'false', false, false, 0 }, { '0', 0, false, 0 }, { '"off"', 'off', false, 0 },
   { '"maybe" (not a switch value: the default, one log line)', 'maybe', true, 1 },
}
for _, c in ipairs(cases) do
   local r = run(src, c[2])
   if c[3] then
      expect(r.loads == NOCACHE_LOADS and r.removed == NOCACHE_REMOVED,
             c[1] .. ': on: no Lua cache, dropped from the engine cache (' .. r.loads .. ' / ' .. r.removed .. ')')
   else
      expect(r.loads == stock.loads and r.removed == '', c[1] .. ': off: stock calls (' .. r.loads .. ' / ' .. r.removed .. ')')
   end
   expect(r.heads == stock.heads, c[1] .. ': the same headers as stock (' .. r.heads .. ')')
   expect(r.log == c[4], c[1] .. ': ' .. c[4] .. ' log line(s), got ' .. r.log)
end

if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) else print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) end
