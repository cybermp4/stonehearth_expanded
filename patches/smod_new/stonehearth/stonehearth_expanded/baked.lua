-- [stonehearth_expanded] baked.lua: the shared helper of our base-game fixes baked into stock files (RC 3, round 3,
-- package P0). Written from the stock files, ACE and our own code only; nothing of the other mod's code is used (the other mod's patch files
-- are only named, by the file names in our notes).
--
-- A baked fix edits a stock function in our patched copy of stonehearth.smod (patches\smod, shipped as .shdiff) and keeps
-- every line number: lines change in place, new code goes on lines that are blank or a comment in stock, or in a helper
-- like this one. So every version guard on that file (ACE's, the other mod's and ours: same file, same first and last line) keeps
-- finding the functions around the fix. tools\luarun\tests\baked_lines_test.lua checks the line count, the function
-- spans and every pin in mods\ for each such file; tools\luarun\tests\baked_test.lua tests this file.
--
-- In a patched stock file:
--   once per file, at file level above the patched functions, on a line that is blank or a comment in stock:
--      local stonehearth_expanded_baked_ok, stonehearth_expanded_baked = pcall(require, 'stonehearth.stonehearth_expanded.baked')   -- [stonehearth_expanded]
--   in the patched function, on stock's lines changed in place (stock's code runs when the helper is missing or the
--   switch is off):
--      if stonehearth_expanded_baked_ok and stonehearth_expanded_baked.on('<name>') then <the fix> else <stock> end
--      if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.ran('<name>', '<what it did>') end
--   after the function's last line, on a line that is blank or a comment in stock:
--      if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.own('<name>', <Class>, '<field>', <Class>.<field>, { '<twin file>' }) end
--
-- API (one module table per game Lua state: the server and the client each have their own):
--   on(name)          the fix's switch mods.stonehearth.stonehearth_expanded_<name> (user_settings.json): true = run the fix.
--                     The one rule of all our switches: off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" /
--                     "true" / "on" (any case, spaces around ignored), unset = on (the default); anything else is the
--                     default, with one warning line naming the setting. Read once per name and Lua state (a change
--                     counts from the next load); after that one table lookup, cheap enough for a hot function.
--   ran(name, what)   the fix did something: a log line the first time, then every 100th time (with the count). `what`
--                     is a short constant text, used only for the line (never stored, so it may not grow a table).
--   own(name, cls, field, fn, twin_files [, opts])
--                     registers a patched function: fn is cls[field], the function just defined. twin_files lists
--                     the other mod's patch files (names only, e.g. { 'v180_wins.lua' }; nil or {} = none) that hold the other mod's fix of the
--                     SAME bug in this function and nothing else (pure twins). A file of the other mod that carries fixes of other
--                     bugs in the same function (mixed) is not listed: it is logged, never replaced. opts (optional):
--                       switch = false      the fix has no switch (an error guard): its line says so, no setting is read
--                       ace_replaces = true ACE replaces this function in its games: with ACE loaded the slot is never
--                                           taken back (a function of the other mod there may stand over ACE's; ACE's twin of the fix
--                                           lives in stonehearth_expanded_ace)
--
-- The slot check: at the first game loop after a registration, and again at the first game loop after every later
-- radiant:required_loaded (a second load of a Lua state runs every mod's install again), each registered slot is looked
-- at once (rawget(cls, field)). Server: the first radiant:gameloop (radiant/server.lua radiant.update). Client: the same
-- event, which the client fires once per frame from the first frame with the world in it (radiant/client.lua
-- radiant.update; stock subterranean_view_service.lua:48 waits for the client's world the same way). The other mod installs on
-- radiant:required_loaded (or on ACE's event inside it), so by then the other mod is in place in either load order.
--   ours in the slot                -> "<name>: on (<field>, <file>:<first>-<last>: in its slot)" (no switch: "<name>: on
--                                      (no switch; <field>, ...)"); switch off: "<name>: off (<setting> = <value>:
--                                      stock's code runs; <field>, ...: in its slot)"
--   a function from one of this     -> ours goes back in the slot (one fix per bug, ours: our notes D.0):
--   slot's twin files                 "<name>: on (<field>, ...: took it back from the other mod's twin <file>; ...)";
--                                      switch off: left, "<name>: off (...; <field> is held by the other mod's twin ...: left as
--                                      it is, the other mod's fix runs)"; ace_replaces in a game with ACE: left, "<name>: NOT in
--                                      its slot: <field> is held by the other mod's twin ... in a game with ACE, ...)"
--   anything else (another mod,     -> "<name>: NOT in its slot: <field> is held by <file>:<first>-<last> (ours: ...);
--   ACE, a mixed file of the other mod, nil) left as it is (switch: on | switch: off, <setting> = <value> | switch: none)"
-- Only the path of the file a function was defined in is read (debug.getinfo 'S', which the game's sandbox keeps); a
-- function made by loadstring has no path in the game (its source is its text) and counts as "anything else".
-- Every log line of this file starts with "stonehearth_expanded: baked: "; rc_verify finds each fix's slot line as
-- "baked: <name>: on (", "baked: <name>: off (" or "baked: <name>: NOT in its slot".
local M = {}
local OTHER_MOD = 'aoc'             -- the name the other mod uses: its global, its mod-list entry, its patch folder

local PREFIX = 'stonehearth_expanded: baked: '
local LOG_EVERY = 100

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped: a
   -- percentage or an error text in msg must not throw inside the caller
   radiant.log.write_('stonehearth', 0, ((PREFIX .. tostring(msg)):gsub('%%', '%%%%')))
end

-- on(name) ---------------------------------------------------------------------------------------------------------------
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switches = {}            -- name -> true / false (read once per Lua state)
local raw_values = {}          -- name -> the setting as it was read (for the off line)

local function setting_of(name)
   return 'mods.stonehearth.stonehearth_expanded_' .. tostring(name)
end

local function read_switch(name)
   local key = setting_of(name)
   local ok, raw = pcall(radiant.util.get_global_config, key, nil)
   if not ok or raw == nil then
      return true, nil
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then
         v = false
      elseif SWITCH_ON[s] then
         v = true
      end
   end
   if v == false or v == 0 then
      return false, raw
   elseif v == true or v == 1 then
      return true, raw
   end
   log(string.format('setting %s = %s is not a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / '
         .. '"1" / "true" / "on"); its default (on) is used', key, tostring(raw)))
   return true, raw
end

function M.on(name)
   local v = switches[name]
   if v == nil then
      local raw
      v, raw = read_switch(name)
      switches[name], raw_values[name] = v, raw
   end
   return v
end

-- ran(name, what) --------------------------------------------------------------------------------------------------------
local counts = {}              -- name -> times

function M.ran(name, what)
   local n = (counts[name] or 0) + 1
   counts[name] = n
   if n == 1 or n % LOG_EVERY == 0 then
      log(tostring(name) .. ': ' .. tostring(what) .. (n == 1 and ' (the first time)' or (' (' .. n .. ' times)')))
   end
end

-- own(name, cls, field, fn, twin_files, opts) and the slot check ----------------------------------------------------
local entries = {}             -- registered slots, in registration order
local pending = false          -- a slot check is waiting for the next game loop

local function info_of(fn)
   if type(fn) ~= 'function' then
      return nil
   end
   local dbg = rawget(_G, 'debug')
   local getinfo = type(dbg) == 'table' and dbg.getinfo
   return type(getinfo) == 'function' and getinfo(fn, 'S') or nil
end

-- "<file>:<first>-<last>" of a function (the file it was defined in), or what the slot holds instead
local function where(fn)
   if type(fn) ~= 'function' then
      return 'a ' .. type(fn)
   end
   local info = info_of(fn)
   if not info then
      return 'a function (no source)'
   end
   local src = tostring(info.source):gsub('\\', '/'):gsub('^@', ''):gsub('[\r\n]+', ' ')
   if #src > 120 then
      src = '...' .. src:sub(-117)
   end
   return string.format('%s:%s-%s', src, tostring(info.linedefined), tostring(info.lastlinedefined))
end

-- The other mod's twin file (of `files`) fn was defined in, or nil
local function twin_file(fn, files)
   local info = info_of(fn)
   local src = info and type(info.source) == 'string' and info.source:gsub('\\', '/')
   if not src then
      return nil
   end
   for _, file in ipairs(files) do
      if src:find(OTHER_MOD .. '/patches/' .. file, 1, true) then
         return file
      end
   end
   return nil
end

local function check_one(e)
   local now = rawget(e.cls, e.field)
   local has_switch = e.opts.switch ~= false
   local on = not has_switch or M.on(e.name)
   local ours = (has_switch and '' or 'no switch; ') .. e.field .. ', ' .. where(e.fn)
   local state = not has_switch and 'switch: none' or on and 'switch: on'
         or ('switch: off, ' .. setting_of(e.name) .. ' = ' .. tostring(raw_values[e.name]))
   if now == e.fn then
      if on then
         log(e.name .. ': on (' .. ours .. ': in its slot)')
      else
         log(e.name .. ': off (' .. setting_of(e.name) .. ' = ' .. tostring(raw_values[e.name]) .. ': stock\'s code runs; '
               .. ours .. ': in its slot)')
      end
      return
   end
   local twin = type(now) == 'function' and twin_file(now, e.twins) or nil
   local ace = e.opts.ace_replaces and rawget(_G, 'stonehearth_ace') ~= nil
   if twin and on and not ace then
      e.cls[e.field] = e.fn
      log(e.name .. ': on (' .. ours .. ': took it back from the other mod\'s twin ' .. twin
            .. '; one fix per bug, ours)')
   elseif twin and not on then
      log(e.name .. ': off (' .. setting_of(e.name) .. ' = ' .. tostring(raw_values[e.name]) .. '; ' .. e.field
            .. ' is held by the other mod\'s twin ' .. twin .. ': left as it is, the other mod\'s fix runs)')
   elseif twin then
      log(e.name .. ': NOT in its slot: ' .. e.field .. ' is held by the other mod\'s twin ' .. twin .. ' in a game with ACE, '
            .. 'which replaces this function (ours: ' .. where(e.fn) .. '); left as it is (' .. state .. ')')
   else
      log(e.name .. ': NOT in its slot: ' .. e.field .. ' is held by ' .. where(now) .. ' (ours: ' .. where(e.fn)
            .. '); left as it is (' .. state .. ')')
   end
end

local function check()
   pending = false
   for _, e in ipairs(entries) do
      if e.due then
         e.due = false
         local ok, err = pcall(check_one, e)
         if not ok then
            log(tostring(e.name) .. ': slot check error (nothing changed): ' .. tostring(err))
         end
      end
   end
end

local function schedule()
   if pending then
      return
   end
   local ok, err = pcall(radiant.on_game_loop_once, 'stonehearth_expanded baked slot check', check)
   if ok then
      pending = true
   else
      log('no slot check: radiant.on_game_loop_once failed (' .. tostring(err) .. ')')
   end
end

function M.own(name, cls, field, fn, twin_files, opts)
   if type(cls) ~= 'table' or type(fn) ~= 'function' then
      log(tostring(name) .. ': own(): ' .. tostring(field) .. ' has no class table or no function; not registered')
      return
   end
   local e
   for _, x in ipairs(entries) do
      if x.cls == cls and x.field == field then
         e = x                                      -- registered again (the file ran again): the newest function
         break
      end
   end
   if not e then
      e = {}
      entries[#entries + 1] = e
   end
   e.name, e.cls, e.field, e.fn = tostring(name), cls, field, fn
   e.twins = type(twin_files) == 'table' and twin_files or {}
   e.opts = type(opts) == 'table' and opts or {}
   e.due = true
   schedule()
end

-- a later load of this Lua state (every mod installs again): every slot is checked again at the next game loop
if type(radiant.events) == 'table' and type(radiant.events.listen) == 'function' then
   pcall(radiant.events.listen, radiant, 'radiant:required_loaded', function()
      for _, e in ipairs(entries) do
         e.due = true
      end
      schedule()
   end)
end

return M
