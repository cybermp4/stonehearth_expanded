-- [stonehearth_expanded] reconsider_skip (base-game performance, exact; on by default). Written from the stock files and
-- the engine (stonehearthd.dll) only; the problem is on the other mod's list too, nothing of the other mod's code is used.
--
-- Stock AiService:_call_reconsider_callbacks (stonehearth/services/server/ai/ai_service.lua:130-163) runs on every game
-- loop (_on_game_loop, :101-103). It takes the table of the entities reconsidered since the last loop (:132-133), copies
-- every registered reconsider callback into a new array (:137-140; hundreds in a town), calls them per entity
-- (:142-160) and hands the table to the engine (_radiant.sim.reconsider_entities, :162; stonehearthd 0x77D950). The
-- engine walks every spatial-cache filler (370-1,143 in our saves): for each one it takes and drops a strong reference
-- (0x79A060) and builds a luabind iterator over the table, and calls 0xB33BC0(filler job, entity id) once per entity.
-- When nothing was reconsidered all of that has no effect: the copy is thrown away unread, the per-entity loop does not
-- run, and the engine's loop finds no key (no 0xB33BC0 call; the reference and the iterator's registry refs are
-- released before it returns). The patched function (ai_service.lua:129, :131, :133, every line number kept) asks
-- skip() first and returns before that work when the table is empty; it also keeps the empty table instead of swapping
-- in a new empty one (stock reads and fills it only through self: :132-133, :504-505). A round with entities runs
-- stock's code unchanged.
--
-- Switch (user_settings.json): "mods" : { "stonehearth" : { "stonehearth_expanded_reconsider_skip" : 0 } } = stock.
-- Log: one line at the first round (on / off), then every 10 minutes the rounds seen and the empty rounds skipped.
-- With the other mod: its own fix of this checks for stock's body of this function and steps aside for the patched one;
-- its separate empty-round wrapper goes on top of any function, so stonehearth_expanded_aifix (fix reconsider_skip_aoc)
-- puts the patched function back at the first game loop: one fix per problem, ours (our notes D.0). It knows
-- the patched function by M.patched, which the patched file sets right after defining it (ai_service.lua:164).
local M = { rounds = 0, skipped = 0, on = nil, patched = nil }

local REPORT_EVERY_S = 600
local next_report

local function log(msg)
   radiant.log.write_('stonehearth', 0, (('stonehearth_expanded: reconsider_skip: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

local function now_s()
   local ok, t = pcall(radiant.get_realtime)
   return ok and type(t) == 'number' and t or nil
end

-- the switch rule of all our settings: off = false / 0 / "0" / "false" / "off", on = true / 1 / "1" / "true" / "on",
-- unset = on (the default); anything else is the default, with one log line
local function read_switch()
   local key = 'mods.stonehearth.stonehearth_expanded_reconsider_skip'
   local ok, v = pcall(radiant.util.get_global_config, key, nil)
   if not ok or v == nil then
      return true
   end
   local s = type(v) == 'string' and v:lower():match('^%s*(.-)%s*$') or v
   if s == false or s == 0 or s == '0' or s == 'false' or s == 'off' then
      return false
   elseif s == true or s == 1 or s == '1' or s == 'true' or s == 'on' then
      return true
   end
   log('setting ' .. key .. ' = ' .. tostring(v) .. ' is not a switch value (off: false / 0 / "0" / "false" / "off"; '
         .. 'on: true / 1 / "1" / "true" / "on"); its default (on) is used')
   return true
end

-- true: the round has nothing to do, the caller returns at once (and keeps its empty table)
function M.skip(reconsidered)
   local on = M.on
   if on == nil then
      on = read_switch()
      M.on = on
      log(on and 'on (a game loop with nothing reconsidered skips the reconsider round; exact)'
              or 'off (mods.stonehearth.stonehearth_expanded_reconsider_skip = 0; stock rounds)')
   end
   if not on then
      return false
   end
   M.rounds = M.rounds + 1
   local empty = next(reconsidered) == nil
   if empty then
      M.skipped = M.skipped + 1
   end
   if M.rounds % 256 == 0 then
      local t = now_s()
      if t then
         if next_report == nil then
            next_report = t + REPORT_EVERY_S
         elseif t >= next_report then
            next_report = t + REPORT_EVERY_S
            log(string.format('%d of %d rounds had nothing reconsidered and were skipped (%.0f %%)',
                  M.skipped, M.rounds, 100 * M.skipped / M.rounds))
         end
      end
   end
   return empty
end

return M
