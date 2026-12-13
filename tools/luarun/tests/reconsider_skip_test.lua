-- Offline test for reconsider_skip (base-game performance, exact, on by default; RC 3, the user 2026-12-12): the patched
-- stock AiService:_call_reconsider_callbacks (patches\smod\stonehearth\services\server\ai\ai_service.lua :129, :131,
-- :133, :164) and its helper (patches\smod_new\stonehearth\stonehearth_expanded\reconsider_skip.lua).
--  A. the file: the same line count as stock, only lines 129 / 131 / 133 / 164 differ (and 26 / 532 / 547: the
--     reconsider_stockpile bake of RC 3 round 3), every function at stock's lines (the other mod's
--     and our own version guards on the other AiService functions keep matching), _call_reconsider_callbacks at 130-163;
--  B. stock's and the patched function (each at its own lines, in a chunk named like the game file) on two services fed
--     the same random script (reconsiders, callbacks that register / unregister / reconsider again, per-entity callbacks,
--     invalid entities, empty and full rounds): per round the same callback calls and the same engine calls with
--     entities; the patched one never calls the engine with an empty table, stock does on every empty round;
--  C. switch 0 / "off": the patched one makes stock's calls, empty rounds included; an unknown value: on, one log line;
--  D. the log: the first round says on / off; the 10-minute line with the counts;
--  E. stonehearth_expanded_aifix reconsider_skip_aoc (the REAL aifix file): with the other mod, its empty-round wrapper (a chunk named
--     like lua_optimizations.lua) over the patched function is replaced by the patched one at the first game
--     loop; nothing over it: kept, said; another wrapper: left; no other mod, switch off, the stock function (no helper): not applied.
-- Usage: luarun.exe <lua dll> reconsider_skip_test.lua <stock ai_service.lua> <patched ai_service.lua> <reconsider_skip.lua>
--        <stonehearth_expanded_aifix_server.lua> [mutation]   mutation = always | noswap | nocheck | notake (each must FAIL)
local STOCK_PATH, PATCHED_PATH, HELPER_PATH, AIFIX_PATH, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
local function read(p) local f = assert(io.open(p, 'rb'), 'cannot open ' .. tostring(p)); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local STOCK_SRC, PATCHED_SRC, HELPER_SRC, AIFIX_SRC = read(STOCK_PATH), read(PATCHED_PATH), read(HELPER_PATH), read(AIFIX_PATH)
local function mutate(src, from, to)
   local s, e = src:find(from, 1, true)
   assert(s and not src:find(from, e + 1, true), 'mutation did not apply (or not unique): ' .. from)
   return src:sub(1, s - 1) .. to .. src:sub(e + 1)
end
if MUTATION == 'always' then
   HELPER_SRC = mutate(HELPER_SRC, '   return empty\n', '   return true\n')
elseif MUTATION == 'noswap' then
   PATCHED_SRC = mutate(PATCHED_SRC, 'then return end self._reconsidered_entities = {}', 'then return end')
elseif MUTATION == 'nocheck' then
   PATCHED_SRC = mutate(PATCHED_SRC, 'stonehearth_expanded_rs.skip(reconsidered) then return end',
                        'stonehearth_expanded_rs.skip({}) then return end')
elseif MUTATION == 'notake' then
   AIFIX_SRC = mutate(AIFIX_SRC, '         AS._call_reconsider_callbacks = ours\n', '         local _ = ours\n')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil   -- the game's sandbox

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; if t[#t] == '' then t[#t] = nil end; return t end
local S_LINES, P_LINES = lines_of(STOCK_SRC), lines_of(PATCHED_SRC)

-- A: the file -------------------------------------------------------------------------------------------------------------
do
   expect(#S_LINES == #P_LINES, 'A: same line count (' .. #S_LINES .. ' / ' .. #P_LINES .. ')')
   local differ = {}
   for i = 1, math.max(#S_LINES, #P_LINES) do
      if S_LINES[i] ~= P_LINES[i] then differ[#differ + 1] = i end
   end
   expect(table.concat(differ, ',') == '26,129,131,133,164,532,547' or MUTATION, 'A: only lines 26, 129, 131, 133, 164, 532, 547 differ (' .. table.concat(differ, ',') .. ')')
   local moved = 0
   for i, l in ipairs(S_LINES) do
      if l:match('^function ') or l:match('^local function ') or l:match('^end') then
         if P_LINES[i] ~= l then moved = moved + 1 end
      end
   end
   expect(moved == 0, 'A: every function head and end at stock\'s line (' .. moved .. ' moved)')
   expect(S_LINES[130] == 'function AiService:_call_reconsider_callbacks()' and P_LINES[130] == S_LINES[130]
          and S_LINES[163] == 'end' and P_LINES[163] == 'end', 'A: _call_reconsider_callbacks at 130-163 in both')
end

-- the world ---------------------------------------------------------------------------------------------------------------
local W = { log = {}, config = nil, now = 1000 }
_G.radiant = {
   log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_reconsider_skip' and W.config ~= nil then return W.config end return d end },
   get_realtime = function() return W.now end,
}
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return l end end return nil end

local function new_helper()
   return assert(loadstring(HELPER_SRC, '@stonehearth/stonehearth_expanded/reconsider_skip.lua'))()
end

-- a chunk with lines from..to of a file at their own line numbers; line 1 binds the names the function needs
local function load_fn(lines, from, to, helper)
   local out = { 'local AiService, require, _radiant, radiant = ...' }
   for i = 2, to do out[i] = (i >= from) and lines[i] or '' end
   local AiService = {}
   local env_radiant = { xpcall = function(fn) local ok, err = pcall(fn); if not ok then W.errors = (W.errors or 0) + 1 end end }
   local sim_calls = {}
   local _radiant = { sim = { reconsider_entities = function(t) sim_calls[#sim_calls + 1] = t end } }
   local function req(p) assert(p == 'stonehearth.stonehearth_expanded.reconsider_skip', 'require ' .. tostring(p)); return helper end
   assert(loadstring(table.concat(out, '\n'), '@stonehearth/services/server/ai/ai_service.lua'))(AiService, req, _radiant, env_radiant)
   return AiService, sim_calls
end

-- B: stock vs patched on the same random script -----------------------------------------------------------------------------
local function lcg(seed)
   local s = seed
   return function(n) s = (s * 1103515245 + 12345) % 2147483648; return 1 + (s % n) end
end

-- runs the script on one service; returns per round: the sorted callback events and the engine calls (sorted ids)
local function run(AiService, sim_calls, seed, rounds)
   local rnd = lcg(seed)
   local svc = setmetatable({ _reconsidered_entities = {}, _reconsider_callbacks = {}, _single_entity_reconsider_callbacks = {} },
                            { __index = AiService })
   local entities = {}
   for id = 1, 30 do entities[id] = { id = id, valid = true, is_valid = function(self) return self.valid end } end
   local events
   local function reconsider(id, why)                                    -- stock reconsider_entity :504-509
      if not svc._reconsidered_entities[id] then svc._reconsidered_entities[id] = { entity = entities[id], reason = why } end
   end
   local next_cb = 0
   local function add_cb()
      next_cb = next_cb + 1
      local k = next_cb
      svc._reconsider_callbacks[k] = { callback = function(msg)
         events[#events + 1] = 'cb' .. k .. ':' .. msg.entity.id
         local r = rnd(40)
         if r == 1 then if next_cb < 40 then add_cb() end                  -- registers during the round (it copied the list)
         elseif r == 2 then svc._reconsider_callbacks[rnd(next_cb)] = nil   -- unregisters one
         elseif r == 3 then reconsider(rnd(30), 'again')                    -- lands in the next round's table
         elseif r == 4 then error('callback error') end                     -- caught by radiant.xpcall
      end, reason = 'r' .. k }
   end
   for _ = 1, 5 do add_cb() end
   local out = {}
   for round = 1, rounds do
      events = {}
      local kind = rnd(10)
      if kind <= 5 then                                                     -- half of the rounds: nothing reconsidered
      else
         for _ = 1, rnd(6) do reconsider(rnd(30), 'move') end
         if rnd(4) == 1 then entities[rnd(30)].valid = not entities[rnd(30)].valid end
         if rnd(3) == 1 then
            local id = rnd(30)
            local set = svc._single_entity_reconsider_callbacks[id] or {}
            svc._single_entity_reconsider_callbacks[id] = set
            set[function() events[#events + 1] = 'single:' .. id end] = true
         end
      end
      if rnd(15) == 1 and next_cb < 40 then add_cb() end
      local before = #sim_calls
      svc:_call_reconsider_callbacks()
      table.sort(events)
      local sims = {}
      for i = before + 1, #sim_calls do
         local ids = {}
         for id in pairs(sim_calls[i]) do ids[#ids + 1] = id end
         table.sort(ids)
         sims[#sims + 1] = '[' .. table.concat(ids, ',') .. ']'
      end
      out[round] = { events = table.concat(events, ' '), sims = sims }
   end
   return out
end

local function compare(tag, stock, patched, want_empty_calls)
   local diff, empty_stock, empty_patched, full = 0, 0, 0, 0
   for r = 1, #stock do
      local s, p = stock[r], patched[r]
      if s.events ~= p.events then diff = diff + 1 end
      local s_full, p_full = {}, {}
      for _, c in ipairs(s.sims) do if c == '[]' then empty_stock = empty_stock + 1 else s_full[#s_full + 1] = c end end
      for _, c in ipairs(p.sims) do if c == '[]' then empty_patched = empty_patched + 1 else p_full[#p_full + 1] = c end end
      if table.concat(s_full, ';') ~= table.concat(p_full, ';') then diff = diff + 1 end
      full = full + #s_full
   end
   expect(diff == 0, tag .. ': the same callback calls and engine calls with entities every round (' .. diff .. ' rounds differ)')
   expect(full > 50, tag .. ': rounds with entities were run (' .. full .. ')')
   expect(empty_stock > 50, tag .. ': stock called the engine with an empty table (' .. empty_stock .. ')')
   expect(empty_patched == (want_empty_calls and empty_stock or 0), tag .. ': the patched one\'s empty engine calls ('
          .. empty_patched .. ', want ' .. (want_empty_calls and empty_stock or 0) .. ')')
end

do
   local stock_cls, stock_sim = load_fn(S_LINES, 130, 163, nil)
   local info = debug.getinfo(stock_cls._call_reconsider_callbacks, 'S')
   expect(info.linedefined == 130 and info.lastlinedefined == 163, 'B: stock function at 130-163')
   for seed = 1, 4 do
      W.log, W.config = {}, nil
      stock_cls, stock_sim = load_fn(S_LINES, 130, 163, nil)
      local helper = new_helper()
      local patched_cls, patched_sim = load_fn(P_LINES, 129, 163, helper)
      local pi = debug.getinfo(patched_cls._call_reconsider_callbacks, 'S')
      expect(pi.linedefined == 130 and pi.lastlinedefined == 163, 'B: patched function at 130-163')
      compare('B seed ' .. seed, run(stock_cls, stock_sim, seed, 600), run(patched_cls, patched_sim, seed, 600), false)
      expect(helper.rounds == 600 and helper.skipped > 50 and helper.skipped < 600, 'B seed ' .. seed .. ': counts (' .. helper.rounds .. ' rounds, ' .. helper.skipped .. ' skipped)')
   end
end

-- C: the switch ------------------------------------------------------------------------------------------------------------
for _, v in ipairs({ 0, '0', 'off', false, 'false' }) do
   W.log, W.config = {}, v
   local stock_cls, stock_sim = load_fn(S_LINES, 130, 163, nil)
   local helper = new_helper()
   local patched_cls, patched_sim = load_fn(P_LINES, 129, 163, helper)
   compare('C switch ' .. tostring(v), run(stock_cls, stock_sim, 7, 300), run(patched_cls, patched_sim, 7, 300), true)
   expect(has('reconsider_skip: off (mods.stonehearth.stonehearth_expanded_reconsider_skip = 0') ~= nil and helper.skipped == 0,
          'C switch ' .. tostring(v) .. ': off, said in the log')
end
do
   W.log, W.config = {}, 'maybe'
   local helper = new_helper()
   local cls, sim = load_fn(P_LINES, 129, 163, helper)
   run(cls, sim, 9, 50)
   expect(has('is not a switch value') ~= nil and has('reconsider_skip: on (') ~= nil and helper.skipped > 0, 'C: an unknown value: on, one log line')
end

-- D: the log ----------------------------------------------------------------------------------------------------------------
do
   W.log, W.config, W.now = {}, nil, 1000
   local helper = new_helper()
   local cls, sim = load_fn(P_LINES, 129, 163, helper)
   run(cls, sim, 11, 300)
   expect(has('reconsider_skip: on (a game loop with nothing reconsidered skips the reconsider round; exact)') ~= nil, 'D: the first round says on')
   expect(not has('rounds had nothing reconsidered'), 'D: no count line before 10 minutes')
   W.now = 1000 + 601
   run(cls, sim, 12, 600)
   expect(has('rounds had nothing reconsidered and were skipped') ~= nil, 'D: the 10-minute count line')
end

-- E: stonehearth_expanded_aifix reconsider_skip_aoc ------------------------------------------------------------------------
-- loads the REAL aifix file in its own environment over a service class from the patched (or stock) file; opts.other_mod = a
-- function to put in the slot before the first game loop (a stand-in for the other mod's install), opts.config = aifix settings
local function aifix_env(opts)
   local helper = new_helper()                                          -- (also with the stock file: it must not be taken for ours)
   local cls = load_fn(opts.stock and S_LINES or P_LINES, opts.stock and 130 or 129, 164, helper)
   local ours = cls._call_reconsider_callbacks
   local E = { log = {}, loop = {} }
   local env = setmetatable({}, { __index = _G })
   env._G = env
   env.radiant = {
      log = { write_ = function(_, _, m) E.log[#E.log + 1] = m end },
      util = { get_global_config = function(k, d) local v = (opts.config or {})[k]; if v == nil then return d end return v end,
               get_config = function(_, d) return d end },
      events = { listen = function(obj, ev, a, b) if ev == 'radiant:required_loaded' then E.required_loaded = function() b(a) end end
                                                   return { destroy = function() end } end },
      mods = { require = function(p)
                  if p == 'stonehearth.services.server.ai.ai_service' then return cls end
                  if p == 'stonehearth.stonehearth_expanded.reconsider_skip' then return helper end
                  return nil
               end, load_script = function() return nil end },
      on_game_loop_once = function(name, fn) E.loop[#E.loop + 1] = { name = name, fn = fn } end,
   }
   env.stonehearth = {}
   setfenv(assert(loadstring(AIFIX_SRC, '@stonehearth_expanded_aifix/stonehearth_expanded_aifix_server.lua')), env)()
   env.aoc = opts.with_other and {} or nil
   E.required_loaded()
   if opts.other_mod then cls._call_reconsider_callbacks = opts.other_mod(ours) end                -- The other mod installs after ours applied
   for _, l in ipairs(E.loop) do l.fn() end
   E.has = function(s) for _, l in ipairs(E.log) do if l:find(s, 1, true) then return l end end return nil end
   return cls, ours, E, env.stonehearth_expanded_aifix
end
local function other_wrapper(file)                                                         -- a wrapper defined in a chunk named like file
   return function(inner)
      return assert(loadstring('local inner = ...; return function(self, ...) return inner(self, ...) end', '@' .. file))(inner)
   end
end
do
   local cls, ours, E, mod = aifix_env({ with_other = true, other_mod = other_wrapper('mods/aoc/patches/lua_optimizations.lua') })
   expect(E.has('reconsider_skip_aoc: applied') ~= nil, 'E: applied with the other mod')
   expect(cls._call_reconsider_callbacks == ours and mod._reconsider_took == true
          and E.has('reconsider_skip_aoc: took AiService:_call_reconsider_callbacks back from another mod') ~= nil,
          'E: the other mod\'s wrapper over the patched function: the patched one back in the slot, said')
end
do
   local cls, ours, E = aifix_env({ with_other = true })
   expect(cls._call_reconsider_callbacks == ours and E.has('reconsider_skip_aoc: the patched AiService:_call_reconsider_callbacks is in its slot') ~= nil,
          'E: the other mod without a wrapper over it: kept, said')
end
do
   local other
   local cls, ours, E = aifix_env({ with_other = true, other_mod = function(inner) other = other_wrapper('mods/somemod/wrap.lua')(inner); return other end })
   expect(cls._call_reconsider_callbacks == other and E.has('is held by mods/somemod/wrap.lua') ~= nil, 'E: another mod\'s wrapper: left as it is, said')
end
do
   local wrap
   local cls, ours, E = aifix_env({ other_mod = function(inner) wrap = other_wrapper('mods/aoc/patches/lua_optimizations.lua')(inner); return wrap end })
   expect(cls._call_reconsider_callbacks == wrap and #E.loop == 0 and E.has('reconsider_skip_aoc: NOT applied (the other mod is not installed') ~= nil,
          'E: no other mod: not applied, nothing at the first game loop')
end
do
   local wrap
   local cls, ours, E = aifix_env({ with_other = true, config = { ['mods.stonehearth_expanded_aifix.reconsider_skip_aoc'] = 'off' },
                                    other_mod = function(inner) wrap = other_wrapper('mods/aoc/patches/lua_optimizations.lua')(inner); return wrap end })
   expect(cls._call_reconsider_callbacks == wrap and E.has('reconsider_skip_aoc: NOT applied (switched off') ~= nil, 'E: switched off: the other mod\'s wrapper left')
end
do
   local wrap
   local cls, ours, E = aifix_env({ stock = true, with_other = true,
                                    other_mod = function(inner) wrap = other_wrapper('mods/aoc/patches/lua_optimizations.lua')(inner); return wrap end })
   expect(cls._call_reconsider_callbacks == wrap and E.has('reconsider_skip_aoc: NOT applied (the patched AiService:_call_reconsider_callbacks') ~= nil,
          'E: stock file (no helper): not applied, the other mod\'s wrapper left')
end

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
