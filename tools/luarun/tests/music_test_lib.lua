-- Shared helpers for the music offline tests (combat_music_threat, combat_music_hold, dynasty_gong, celebration_music):
-- a small JSON reader (for the game's own data files), radiant-style events and a controllable real-time clock.
-- Loaded with: local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local L = {}

function L.read(p)
   local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p))
   local s = f:read('*a')
   f:close()
   return (s:gsub('\r', ''))
end

-- JSON -> Lua (objects and arrays as tables, null as nil); enough for the game's data files
function L.json(s)
   local pos = 1
   local function ws() pos = s:find('[^ \t\r\n]', pos) or #s + 1 end
   local value
   local function str()
      local out, i = {}, pos + 1
      while true do
         local c = s:sub(i, i)
         if c == '"' then pos = i + 1; return table.concat(out) end
         if c == '\\' then
            local n = s:sub(i + 1, i + 1)
            local map = { n = '\n', t = '\t', r = '\r', b = '\b', f = '\f', ['/'] = '/', ['\\'] = '\\', ['"'] = '"' }
            if n == 'u' then out[#out + 1] = '?'; i = i + 6
            else out[#out + 1] = map[n] or n; i = i + 2 end
         elseif c == '' then error('unterminated string')
         else out[#out + 1] = c; i = i + 1 end
      end
   end
   value = function()
      ws()
      local c = s:sub(pos, pos)
      if c == '{' then
         pos = pos + 1
         local t = {}
         ws()
         if s:sub(pos, pos) == '}' then pos = pos + 1; return t end
         while true do
            ws()
            local k = str()
            ws(); assert(s:sub(pos, pos) == ':', 'expected : at ' .. pos); pos = pos + 1
            t[k] = value()
            ws()
            local d = s:sub(pos, pos); pos = pos + 1
            if d == '}' then return t end
            assert(d == ',', 'expected , or } at ' .. pos)
            ws()
            if s:sub(pos, pos) == '}' then pos = pos + 1; return t end   -- trailing comma
         end
      elseif c == '[' then
         pos = pos + 1
         local t = {}
         ws()
         if s:sub(pos, pos) == ']' then pos = pos + 1; return t end
         while true do
            t[#t + 1] = value()
            ws()
            local d = s:sub(pos, pos); pos = pos + 1
            if d == ']' then return t end
            assert(d == ',', 'expected , or ] at ' .. pos)
            ws()
            if s:sub(pos, pos) == ']' then pos = pos + 1; return t end
         end
      elseif c == '"' then
         return str()
      elseif s:sub(pos, pos + 3) == 'true' then pos = pos + 4; return true
      elseif s:sub(pos, pos + 4) == 'false' then pos = pos + 5; return false
      elseif s:sub(pos, pos + 3) == 'null' then pos = pos + 4; return nil
      else
         local num = s:match('^-?%d+%.?%d*[eE]?[-+]?%d*', pos)
         assert(num and #num > 0, 'bad JSON at ' .. pos .. ': ' .. s:sub(pos, pos + 20))
         pos = pos + #num
         return tonumber(num)
      end
   end
   local v = value()
   return v
end

-- radiant's mixinto for data files: objects are merged key by key, arrays are appended to (the game's default for
-- arrays), other values replaced; a "mixintypes" object at that level can say "override" (replace) or "remove" per key
local function is_array(t) return type(t) == 'table' and (#t > 0 or next(t) == nil) end
function L.mixin(base, mix)
   local types = type(mix.mixintypes) == 'table' and mix.mixintypes or {}
   for k, v in pairs(mix) do
      if k ~= 'mixintypes' then
         local how = types[k]
         if how == 'remove' then
            base[k] = nil
         elseif how ~= 'override' and type(v) == 'table' and type(base[k]) == 'table' and not is_array(v) and not is_array(base[k]) then
            L.mixin(base[k], v)
         elseif how ~= 'override' and is_array(v) and is_array(base[k]) and type(v) == 'table' then
            for _, item in ipairs(v) do base[k][#base[k] + 1] = item end
         else
            base[k] = v
         end
      end
   end
   for k, how in pairs(types) do   -- "remove" also takes out a key the mixin itself does not list (the usual form)
      if how == 'remove' and mix[k] == nil then
         base[k] = nil
      end
   end
   return base
end

-- radiant.events-like: listen(obj, event, self_or_fn, method) -> listener with destroy(); trigger (sync) and
-- trigger_async (queued until flush)
function L.events()
   local E = { lists = {}, queue = {}, UNLISTEN = {} }
   function E.listen(obj, event, a, b)
      local key = tostring(obj) .. '|' .. event
      local l = { fn = b and function(...) return b(a, ...) end or a, alive = true }
      function l:destroy() self.alive = false end
      E.lists[key] = E.lists[key] or {}
      table.insert(E.lists[key], l)
      return l
   end
   function E.trigger(obj, event, args)
      local list = E.lists[tostring(obj) .. '|' .. event]
      if not list then return end
      for _, l in ipairs({ unpack(list) }) do
         if l.alive and l.fn(args) == E.UNLISTEN then l.alive = false end
      end
   end
   function E.trigger_async(obj, event, args)
      E.queue[#E.queue + 1] = { obj, event, args }
   end
   function E.flush()
      while #E.queue > 0 do
         local q = table.remove(E.queue, 1)
         E.trigger(q[1], q[2], q[3])
      end
   end
   function E.count(obj, event)
      local n = 0
      for _, l in ipairs(E.lists[tostring(obj) .. '|' .. event] or {}) do if l.alive then n = n + 1 end end
      return n
   end
   return E
end

-- a real-time clock in ms with timers: set(delay_ms, fn) -> timer with destroy(); advance(ms) fires due timers in order
function L.clock()
   local C = { now = 0, timers = {} }
   function C.set(delay_ms, fn, interval)
      local t = { at = C.now + delay_ms, fn = fn, alive = true, interval = interval and delay_ms }
      function t:destroy() self.alive = false end
      C.timers[#C.timers + 1] = t
      return t
   end
   function C.advance(ms)
      local target = C.now + ms
      while true do
         local next_t
         for _, t in ipairs(C.timers) do
            if t.alive and t.at <= target and (not next_t or t.at < next_t.at) then next_t = t end
         end
         if not next_t then break end
         C.now = next_t.at
         if next_t.interval then next_t.at = next_t.at + next_t.interval else next_t.alive = false end
         next_t.fn()
      end
      C.now = target
   end
   function C.pending()
      local n = 0
      for _, t in ipairs(C.timers) do if t.alive then n = n + 1 end end
      return n
   end
   return C
end

-- a quiet logger like radiant.log.create_logger's
function L.nolog()
   local nolog = {}
   for _, k in ipairs({ 'info', 'debug', 'detail', 'spam', 'warning', 'error', 'always' }) do
      nolog[k] = function() return nolog end
   end
   return nolog
end

-- radiant-style class(): instances look methods up in the class table
function L.class()
   local c = {}
   c.__index = c
   setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); return o end })
   return c
end

function L.expect(cond, msg, logs)
   if not cond then
      error('FAILED: ' .. msg .. (logs and ('\n  log: ' .. table.concat(logs, '\n       ')) or ''), 2)
   end
end

function L.has(logs, s)
   for _, l in ipairs(logs) do
      if l:find(s, 1, true) then return true end
   end
   return false
end

return L
