-- Offline cost of SubjectMatterComponent:add_subject (the REAL stock subject_matter_component.lua) for the
-- appeal_seen_items estimate (docs\ai_churn.md section 10): Lua time per call (new subject / active refresh / inactive
-- drift), Lua heap per subject entry, and a JSON size per entry as a stand-in for the engine's encode size.
-- Fakes: calendar time, rng (get_int / get_real), constants (stock values from stonehearth/data/constants.json).
-- Usage: luarun.exe <lua dll> subject_cost_bench.lua <stock subject_matter_component.lua> [hearthlings] [uris]
local SM_PATH = arg[1]
local H, U = tonumber(arg[2] or '') or 200, tonumber(arg[3] or '') or 150
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end

local now, draws = 0, 0
local rng = { get_int = function(_, a, b) draws = draws + 1; return a + (draws * 7919) % (b - a + 1) end,
              get_real = function(_, a, b) draws = draws + 1; return a + (b - a) * (((draws * 7919) % 1000) / 1000) end }
local C = { sentiment = { POSITIVE = 'positive', NEUTRAL = 'neutral', NEGATIVE = 'negative', MAX = 1, MIN = -1,
                          NEUTRAL_THRESHOLD = 0, POSITIVE_THRESHOLD = 1, ACTIVE_LIFETIME = '1d', CHANGE_STEP_AMOUNT = 1,
                          STAY_SAME_CHANCE = 0.5 },
            emotes = { positive = { 'happy', 'cheering', 'dancing', 'affirmative' }, neutral = { 'interest', 'boredom' },
                       negative = { 'angry', 'impatient', 'negative', 'sad' } } }
local env = setmetatable({}, { __index = _G })
env.radiant = { class = function() local c = {}; c.__index = c; c.__class = c; return c end }
env._radiant = { math = { get_default_rng = function() return rng end } }
env.stonehearth = { calendar = { get_elapsed_time = function() return now end } }
env.require = function(n) assert(n == 'constants', n); return C end
local SM = setfenv(assert(loadstring(read(SM_PATH), '@stonehearth/components/subject_matter/subject_matter_component.lua')), env)()

local marks = 0
local function new_comp()
   local o = setmetatable({}, SM)
   o._sv = {}
   o.__saved_variables = { mark_changed = function() marks = marks + 1 end }
   o:initialize()
   o:create()
   o._active_lifetime_seconds = 24 * 3600   -- what activate sets from ACTIVE_LIFETIME '1d'
   return o
end

local uris = {}
for k = 1, U do uris[k] = string.format('stonehearth:furniture:appeal_item_%03d', k) end   -- the engine holds these already
local comps = {}
for h = 1, H do comps[h] = new_comp() end

local function timed(label, fn)
   collectgarbage('collect')
   local m0 = collectgarbage('count')
   local d0 = draws
   local t0 = os.clock()
   fn()
   local dt = os.clock() - t0
   local m1 = collectgarbage('count')
   collectgarbage('collect')
   local m2 = collectgarbage('count')
   local n = H * U
   print(string.format('%-34s %8d calls  %6.2f us/call  %5.2f rng draws/call  heap %+8.1f KB kept (%.0f B/call)',
         label, n, dt * 1e6 / n, (draws - d0) / n, m2 - m0, (m2 - m0) * 1024 / n))
end

timed('new subject (first sight)', function()
   for h = 1, H do local o = comps[h]; for k = 1, U do o:add_subject(uris[k]) end end
end)
now = now + 600
timed('active subject (seen again)', function()
   for h = 1, H do local o = comps[h]; for k = 1, U do o:add_subject(uris[k]) end end
end)
now = now + 3 * 24 * 3600
timed('inactive subject (drift)', function()
   for h = 1, H do local o = comps[h]; for k = 1, U do o:add_subject(uris[k]) end end
end)

-- a JSON size per entry (stand-in for the engine's encode of the subject_matter datastore)
local function json(v)
   local t = type(v)
   if t == 'table' then
      local ks = {}
      for k in pairs(v) do ks[#ks + 1] = k end
      table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
      local out = {}
      for _, k in ipairs(ks) do out[#out + 1] = string.format('%q', tostring(k)) .. ':' .. json(v[k]) end
      return '{' .. table.concat(out, ',') .. '}'
   elseif t == 'string' then return string.format('%q', v)
   elseif t == 'number' then return string.format('%.17g', v) end
   return tostring(v)
end
local s = json(comps[1]._sv)
print(string.format('JSON of one subject_matter _sv with %d entries: %d bytes (%.0f B per entry); example entry %s',
      U, #s, #s / U, json(comps[1]._sv.table[uris[1]])))
