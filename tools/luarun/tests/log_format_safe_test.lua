-- Offline test: every stonehearth_expanded mod's log() helper writes its message unchanged, whatever '%' it contains.
-- radiant.log.write_ (radiant/modules/log.lua:28-38) uses its third argument as a string.format format, so a log()
-- that passes the message there throws on a '%' (valid_100 / valid_200: aifix's "(%.2f %% reused)" subscription line
-- -> "bad argument #2 to 'format' (no value)" inside task_listen_index subscribe). Each mod's log() is taken from its
-- source as written ("local function log(msg) ... end") and run against a copy of the real write_.
-- Usage: luarun.exe <lua dll> log_format_safe_test.lua <mod_server.lua> [<mod_server.lua> ...]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local out
local function write_(category, level, format, ...)            -- radiant/modules/log.lua:28-38 (enabled path)
   local args = { ... }
   for i, a in ipairs(args) do
      if type(a) ~= 'number' then args[i] = tostring(a) end
   end
   out = string.format(format, unpack(args))
end
local MESSAGES = {
   'task_listen_index: 100000 subscriptions, 5022 handles made (66.40 % reused), 3 dispatches, 4 calls',
   'probe error: attempt to index a nil value; 100% done %d %s %',
   'plain message',
   '%%%',
}
local n = 0
for i = 1, #arg do
   local src = read(arg[i])
   local body = src:match('\nlocal function log%(msg%)\n(.-)\nend\n')
   assert(body, arg[i] .. ': no "local function log(msg)" found')
   local fn = assert(loadstring('return function(msg)\n' .. body .. '\nend', '@' .. arg[i]))()
   setfenv(fn, { radiant = { log = { write_ = write_ } }, tostring = tostring, string = string })
   local prefix = assert(body:match("'([%w_]+: )'"), arg[i] .. ': no message prefix')
   for _, m in ipairs(MESSAGES) do
      out = nil
      local ok, err = pcall(fn, m)
      assert(ok, arg[i] .. ': log() threw on "' .. m .. '": ' .. tostring(err))
      assert(out == prefix .. m, arg[i] .. ': wrote "' .. tostring(out) .. '" for "' .. m .. '"')
      n = n + 1
   end
   print('ok ' .. arg[i])
end
assert(n > 0, 'no mods given')
print('PASS')
