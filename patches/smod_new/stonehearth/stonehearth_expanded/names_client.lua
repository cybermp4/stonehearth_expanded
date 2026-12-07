-- Stonehearth Expanded (1.1 item 7, user 2026-11-28 / 2026-12-04: "Toggle, if alt is free then yes"): your
-- hearthlings' names above their heads, switched on and off by a tap of Left Alt (the key handling is
-- stonehearth/ui/stonehearth_expanded/names_toggle.js, which calls stonehearth:stonehearth_expanded_toggle_names; that
-- function is ours, added to the patched stonehearth manifest with this file as its controller). Client only: nothing
-- on the server, nothing in saves, no network traffic; each player sees only their own town's names.
--
-- Drawing: the engine's own text labels (RenderNode:add_text_node, as the stock zone rulers and ACE's name overlay
-- use), one per citizen, attached to the hearthling's render node, so the engine moves them with the hearthling (no
-- Lua per frame). The label font has printable ASCII only: accented Latin letters are written without their accent
-- (Jörg -> Jorg), other letters as '?'. While names are shown, the list is checked once a second (a citizen joined,
-- left or died, or was renamed). Hiding destroys every label (RAM stays flat). Labels have no depth test (the stock
-- font material): they show through roofs and hills, as the rulers do.
-- Look (user 2026-12-04: "a modified version of the conversation bubble ... the font is Stonehearth text"): each label
-- text starts with byte 1; the hook (hook\src\name_bubble.h, name_bubble=1) then gives that label the bubble font
-- (launcher\src\GenFont.cs: Grobold drawn into the game's thought bubble) instead of the game's text font. Bytes 2 / 3
-- are the bubble's left / right ends, byte 4 its two dots (no width), put where half the name's width lies. Without
-- the hook the game's font has no glyph for bytes 1-4 (no width, nothing drawn): the plain label as before.
-- Off switch (user_settings.json, optional): mods.stonehearth_expanded_names.alt_toggle = false.
-- Baked into stonehearth.smod as stonehearth/stonehearth_expanded/names_client.lua (patches\smod_add.txt).

local Point3 = _radiant.csg.Point3

local LABEL_GAP = 1.1          -- blocks above the top of the hearthling's collision box (the bubble's dots fill most of it)
local DEFAULT_HEIGHT = 4       -- collision box height when it cannot be read
local REFRESH_MS = 1000

local names = rawget(_G, 'stonehearth_expanded_names')
if names == nil then
   names = {
      shown = false,
      labels = {},             -- entity id -> { node = TextNode, entity = Entity, text = string }
      token = 0,               -- bumped by every show / hide: a population answer for an older show is ignored
      counts = { shows = 0, hides = 0, made = 0, destroyed = 0, gone = 0, refreshes = 0, errors = 0, off = 0 },
   }
   rawset(_G, 'stonehearth_expanded_names', names)
end

local function log(msg)
   -- write_ uses its third argument as a string.format format, so '%' is escaped
   radiant.log.write_('stonehearth_expanded_names', 0, (('stonehearth_expanded_names: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Switches: the one rule of all our mods: off = false / 0 / "0" / "false" / "off", anything else (or unset) = on.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local function switched_on()
   local ok, raw = pcall(radiant.util.get_global_config, 'mods.stonehearth_expanded_names.alt_toggle', nil)
   if not ok or raw == nil or raw == true or raw == 1 then
      return true
   end
   if raw == false or raw == 0 then
      return false
   end
   return not (type(raw) == 'string' and SWITCH_OFF[raw:lower():match('^%s*(.-)%s*$')])
end

-- Latin-1 letters (U+00C0..U+00FF, UTF-8 C3 80..C3 BF) without their accents; everything else outside printable ASCII
-- becomes '?' (one per character).
local LATIN1 = { 'A', 'A', 'A', 'A', 'A', 'A', 'AE', 'C', 'E', 'E', 'E', 'E', 'I', 'I', 'I', 'I',
                 'D', 'N', 'O', 'O', 'O', 'O', 'O', 'x', 'O', 'U', 'U', 'U', 'U', 'Y', 'Th', 'ss',
                 'a', 'a', 'a', 'a', 'a', 'a', 'ae', 'c', 'e', 'e', 'e', 'e', 'i', 'i', 'i', 'i',
                 'd', 'n', 'o', 'o', 'o', 'o', 'o', '/', 'o', 'u', 'u', 'u', 'u', 'y', 'th', 'y' }
local function ascii(s)
   if type(s) ~= 'string' then
      return ''
   end
   if not s:find('[^\32-\126]') then
      return s
   end
   local out, i, n = {}, 1, #s
   while i <= n do
      local b = s:byte(i)
      if b >= 32 and b <= 126 then
         out[#out + 1] = string.char(b)
         i = i + 1
      elseif b < 128 then
         i = i + 1                                         -- control character: left out
      else
         local len = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
         local b2 = s:byte(i + 1)
         if b == 195 and len == 2 and b2 and b2 >= 128 and b2 <= 191 then
            out[#out + 1] = LATIN1[b2 - 127]
         else
            out[#out + 1] = '?'
         end
         i = i + len
      end
   end
   return table.concat(out)
end
names._ascii = ascii                                       -- (offline test)

-- The bubble label's text (see the header): marker, left end, the name with the dots where half its width lies, right
-- end. Widths: rough classes of the bubble font's letters (our own estimate; exact widths are not needed for the dots).
-- '"' has no glyph in the font's file format: written as '.
local NARROW, SMALL, WIDE = "il'.,:; ", 'Itjfr()-s', 'MmWw'
local function char_width(c)
   if NARROW:find(c, 1, true) then return 11 end
   if SMALL:find(c, 1, true) then return 17 end
   if WIDE:find(c, 1, true) then return 38 end
   return 27
end
local function bubble_text(name)
   name = name:gsub('"', "'")
   local widths, total = {}, 0
   for i = 1, #name do
      widths[i] = char_width(name:sub(i, i))
      total = total + widths[i]
   end
   local half, sum, mid = total / 2, 0, 0
   for i = 1, #name do
      if math.abs(sum + widths[i] - half) < math.abs(sum - half) then
         sum = sum + widths[i]
         mid = i
      else
         break
      end
   end
   return '\1\2' .. name:sub(1, mid) .. '\4' .. name:sub(mid + 1) .. '\3'
end
names._bubble_text = bubble_text                           -- (offline test)

local function is_valid(entity)
   if entity == nil or type(entity) == 'string' or type(entity) == 'number' then
      return false
   end
   local ok, valid = pcall(function() return entity:is_valid() end)
   return ok and valid == true
end

local function entity_name(entity)
   local unit_info = entity:get_component('stonehearth:unit_info')
   local data = unit_info and unit_info:get_data()
   if not data then
      return nil
   end
   local name = data.custom_name
   if type(name) ~= 'string' or name == '' then
      name = data.display_name
   end
   if type(name) ~= 'string' or name == '' or name:find('^i18n%(') then
      return nil                                           -- (a key, not a name)
   end
   return name
end

local function label_height(entity)
   local ok, y = pcall(function()
         local rcs = entity:get_component('region_collision_shape')
         return rcs:get_region():get():get_bounds():get_size().y
      end)
   if not ok or type(y) ~= 'number' or y <= 0 then
      y = DEFAULT_HEIGHT
   end
   return y + LABEL_GAP
end

-- A label is destroyed only while its hearthling is still rendered: when the entity (and with it its render node and
-- the label under it) is gone, the engine already removed the label, so it is only forgotten.
local function remove_label(id)
   local rec = names.labels[id]
   if not rec then
      return
   end
   names.labels[id] = nil
   if is_valid(rec.entity) and _radiant.client.get_render_entity(rec.entity) ~= nil then
      local ok = pcall(function() rec.node:destroy() end)
      names.counts.destroyed = names.counts.destroyed + (ok and 1 or 0)
   else
      names.counts.gone = names.counts.gone + 1
   end
end

local function each_citizen(citizens, fn)
   if citizens == nil then
      return
   end
   local ok, each = pcall(function() return citizens.each end)
   if ok and type(each) == 'function' then
      for id, entity in citizens:each() do
         fn(id, entity)
      end
   elseif type(citizens) == 'table' then
      for id, entity in pairs(citizens) do
         fn(id, entity)
      end
   end
end

local function refresh()
   if not names.shown or not names.population then
      return
   end
   names.counts.refreshes = names.counts.refreshes + 1
   local data = names.population:get_data()
   local seen = {}
   each_citizen(data and data.citizens, function(_, entity)
         if not is_valid(entity) then
            return
         end
         local id = entity:get_id()
         seen[id] = true
         local text = ascii(entity_name(entity))
         local rec = names.labels[id]
         if rec and rec.text ~= text then
            remove_label(id)                               -- renamed
            rec = nil
         end
         if not rec and text ~= '' then
            local render_entity = _radiant.client.get_render_entity(entity)
            if render_entity then
               local node = render_entity:get_node():add_text_node(bubble_text(text))
               node:set_position(Point3(0, label_height(entity), 0))
               names.labels[id] = { node = node, entity = entity, text = text }
               names.counts.made = names.counts.made + 1
            end
         end
      end)
   for id in pairs(names.labels) do
      if not seen[id] then
         remove_label(id)                                  -- left the town, died
      end
   end
end

local function safe_refresh()
   local ok, err = pcall(refresh)
   if not ok then
      names.counts.errors = names.counts.errors + 1
      if names.counts.errors <= 3 then
         log('could not update the name labels: ' .. tostring(err))
      end
   end
end

local function label_count()
   local n = 0
   for _ in pairs(names.labels) do
      n = n + 1
   end
   return n
end
names.label_count = label_count

function names.show()
   names.shown = true
   names.token = names.token + 1
   names.counts.shows = names.counts.shows + 1
   local token = names.token
   -- asked on every show (cheap, once per tap): a save loaded meanwhile has another population
   _radiant.call('stonehearth:get_population')
      :done(function(response)
            if token ~= names.token or not names.shown then
               return                                      -- hidden (or shown again) meanwhile
            end
            names.population = response and response.population
            safe_refresh()
            log(string.format('names shown (%d labels)', label_count()))
         end)
   if not names.timer then
      names.timer = radiant.set_realtime_interval('stonehearth_expanded names', REFRESH_MS, safe_refresh)
   end
end

function names.hide()
   names.shown = false
   names.token = names.token + 1
   names.counts.hides = names.counts.hides + 1
   if names.timer then
      names.timer:destroy()
      names.timer = nil
   end
   for id in pairs(names.labels) do
      remove_label(id)
   end
   names.labels = {}
   log('names hidden')
end

function names.toggle()
   if not switched_on() then
      names.counts.off = names.counts.off + 1
      if names.shown then
         names.hide()
      end
      return false, 'off (mods.stonehearth_expanded_names.alt_toggle = false)'
   end
   if names.shown then
      names.hide()
   else
      names.show()
   end
   return names.shown
end

local NamesCallHandler = class()

function NamesCallHandler:stonehearth_expanded_toggle_names(session, response)
   local shown, why = names.toggle()
   return { shown = shown, why = why }
end

return NamesCallHandler
