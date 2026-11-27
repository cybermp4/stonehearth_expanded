-- ace_classlib_pins_test.lua - static check of our fixes' span pins against ACE's class library (beta 3, 2026-11-26).
-- In an ACE game every class() class is built by ACE's own unclasslib (ACE's manifest replaces radiant/lib/unclasslib.lua).
-- It renames a class's destroy / __init / __get / __set to __user_destroy / __user_init / __user_get / __user_set
-- (unclasslib.lua:83-89), so Class.destroy is ACE's common wrapper, not the class's own function. A pin
-- same_span(Class.destroy, FILE, a, b) on such a class can never match in an ACE game: the fix stands down there (this hid
-- daily_report_bulletin_pair up to beta 2). Classes made with radiant.class() are not affected.
-- For every same_span(<x>.<destroy|__init|__get|__set>, <file>, ...) in the given mod files the test reads the pinned
-- source file and how its class is made. A class() class must be handled: the fix reads rawget(<x>, '__user_<member>'),
-- stands down in ACE games before the pin, or is in KNOWN below with its reason. Otherwise: FAIL.
-- A pin whose file cannot be found (a bare file name) is listed, not judged.
-- Usage: luarun.exe <lua dll> ace_classlib_pins_test.lua <stock stonehearth dir> <radiant dir> <ACE stonehearth_ace dir>
--        <mod file> [<mod file> ...]
-- Must FAIL on main d957cc0's mods/stonehearth_expanded_bugfix/stonehearth_expanded_bugfix_server.lua (daily_report_bulletin_pair pinned R.destroy).
local K, RAD, ACE = arg[1], arg[2], arg[3]
local MODS = {}
for i = 4, #arg do MODS[#MODS + 1] = arg[i] end
assert(#MODS > 0, 'usage: <stock dir> <radiant dir> <ACE dir> <mod file> ...')
local function read(p) local f = io.open(p, 'rb'); if not f then return nil end; local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end

-- pins that need no ACE handling, with the reason (key: <mod file name>:<fix name>)
local KNOWN = {
   ['stonehearth_expanded_bugfix_server.lua:ai_destroyed_task_group'] = 'stands down with ACE by design: stonehearth_expanded_ace PATCH 21 is the ACE twin (checks __user_destroy)',
}
local RENAMED = { destroy = true, __init = true, __get = true, __set = true }

local function resolve(path)
   if path:sub(1, 12) == 'stonehearth/' then return K .. '/' .. path:sub(13) end
   if path:sub(1, 16) == 'stonehearth_ace/' then return ACE .. '/' .. path:sub(17) end
   if path:sub(1, 8) == 'radiant/' then return RAD .. '/' .. path:sub(9) end
   return nil
end
-- 'class()' (unclasslib, ACE's in an ACE game) or 'radiant.class()' or nil
local function class_kind(src)
   if src:find('radiant%.class%(') then return 'radiant.class()' end
   for line in src:gmatch('[^\n]+') do
      if line:find('[=%(,]%s*class%(') and not line:find('^%s*%-%-') then return 'class()' end
   end
   return nil
end

local fails, judged, unresolved, fine = 0, 0, {}, {}
for _, mod_path in ipairs(MODS) do
   local text = assert(read(mod_path), 'cannot read ' .. mod_path)
   local name = mod_path:match('([^/\\]+)$')
   local lines = {}
   for line in (text .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = line end
   -- the fix each line belongs to: the last "local function fix_<name>(" before it
   local fix_at, current = {}, nil
   for i, line in ipairs(lines) do
      local f = line:match('^%s*local function fix_([%w_]+)%(')
      if f then current = { name = f, first = i } end
      fix_at[i] = current
   end
   for i, line in ipairs(lines) do
      for obj, member, file_arg in line:gmatch('same_span%(%s*([%w_]+)%.([%w_]+)%s*,%s*([^,%)]+)') do
         if RENAMED[member] then
            local file = file_arg:match("^'([^']+)'$")
            if not file then
               file = text:match('local%s+' .. file_arg:gsub('%s', '') .. "%s*=%s*'([^']+)'")
            end
            local fix = fix_at[i]
            local tag = string.format('%s:%d %s %s.%s (%s)', name, i, fix and fix.name or '?', obj, member, tostring(file))
            local src = file and resolve(file) and read(resolve(file))
            if not src then
               unresolved[#unresolved + 1] = tag
            else
               judged = judged + 1
               local kind = class_kind(src)
               if kind == 'class()' then
                  local body = table.concat(lines, '\n', fix and fix.first or i, i)
                  local handled = body:find("rawget%(%s*" .. obj .. "%s*,%s*'__user_" .. member:gsub('^__', '') .. "'")
                        or body:find("rawget%(_G, 'stonehearth_ace'%)") or body:find("ACE is loaded") or body:find("ACE is installed")
                  local known = fix and KNOWN[name .. ':' .. fix.name]
                  if handled or known then
                     fine[#fine + 1] = tag .. ': class() - ' .. (known or 'handled')
                  else
                     fails = fails + 1
                     print('FAIL: ' .. tag .. ': the pinned class is a class() class; in an ACE game ' .. obj .. '.' .. member
                           .. ' is ACE\'s wrapper (read rawget(' .. obj .. ", '__user_" .. member:gsub('^__', '') .. "') first)")
                  end
               else
                  fine[#fine + 1] = tag .. ': ' .. tostring(kind)
               end
            end
         end
      end
   end
end
for _, l in ipairs(fine) do print('ok    ' .. l) end
for _, l in ipairs(unresolved) do print('n/a   ' .. l .. ': file not found (a bare name), not judged') end
if judged == 0 then fails = fails + 1; print('FAIL: no pin was judged (wrong arguments?)') end
if fails > 0 then print('FAIL: ' .. fails) else print('PASS (' .. judged .. ' pins judged, ' .. #unresolved .. ' not found)') end
