-- Offline test for stonehearth_expanded_ace event_menu_music (PATCH 25, client side; user request 2026-11-20, rule redone
-- 2026-11-21: the menu follows the events the installed Workshop ACE and its add-ons switch on, ACE's own first).
-- Data: a Lua copy (event_menu_music_data.ps1) of the stock game-master index, Workshop ACE 0.9.6.21b's own index, the
-- three events' start files, the real "[ACE Mod] Candledark" add-on mixintos (Workshop 3101043217) and ACE's music data.
-- A stand-in for radiant.resources.load_json merges them the way the engine does: the stock index + ACE's index (ACE's
-- manifest mixinto) + each add-on mixinto aimed at the same file; ACE's own index gets no add-on mixinto.
-- The real stock client sound_service.lua makes the track choice in case J.
--  A. off (0): nothing recommended
--  B. Workshop ACE alone: Firstbloom (ACE's own) -> the egg-hunt song; Candledark / Frostfeast are "inactive" (tier 99)
--  C. Workshop ACE + the Candledark add-on (both on): Firstbloom still wins (ACE's own first); the add-on's mixintos
--     really list Candledark, drop it from "inactive" and lower its start tier to 2
--  D. ACE's own Firstbloom switched off + the add-on: Candledark's night tracks (4), volume 53, "by an add-on"
--  E. Frostfeast: an add-on that lists it but keeps ACE's tier 99 -> stays off (noted in the log); one that also lowers
--     the tier -> its day tracks (8), volume 38
--  F. ACE itself switching on Candledark (tier 2) next to Firstbloom: both ACE's own, the EVENTS order (Candledark)
--     decides; ACE listing it with tier 99 -> Firstbloom
--  G. nothing switched on: the title track stays
--  H. preview 'firstbloom' with nothing on: the song, logged as a preview; unknown preview / no sound service: not
--     applied
--  I. index not readable: not applied; ACE's own index not readable: every switched-on event counts as an add-on's
--     (logged), the EVENTS order decides
--  J. the stock sound service picks ours over the game's title track on the title screen (real _choose_best_track), and
--     the title track again without ours
-- Usage: luarun.exe <lua dll> event_menu_music_test.lua <stonehearth_expanded_ace_client.lua> <ace_event_data.lua> <stock sound_service.lua>
local L = dofile((arg[0]:match('^(.*[\\/])') or '') .. 'music_test_lib.lua')
local MOD_SRC, SOUND_SRC = L.read(arg[1]), L.read(arg[3])
local DATA = assert(loadstring(L.read(arg[2])))()
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local MERGED, ACE_OWN, SOUND = 'stonehearth:data:gm_index', 'stonehearth_ace:data:gm_index', 'stonehearth:data:sound_constants'
local START = 'stonehearth_ace/data/gm/campaigns/%s/arcs/trigger/encounters/wait_for_requirements_met.json'
local SONG = 'stonehearth_ace:music:lvlmusic_festival_02'
local function copy(t) if type(t) ~= 'table' then return t end local c = {} for k, v in pairs(t) do c[k] = copy(v) end return c end

-- the engine stand-in. opts: addon (the real add-on's mixintos), extra = { {target, data} } more mixintos,
-- ace = function(index) edits ACE's own index, fail = { [uri] = true } loads that raise
local W
local function engine(opts)
   local ace = copy(DATA.ace_gm_index)
   if opts.ace then opts.ace(ace) end
   local mix = {}
   local function add(target, data) mix[target] = mix[target] or {}; table.insert(mix[target], data) end
   add(MERGED, ace)                                    -- ACE's manifest: "stonehearth:data:gm_index": "stonehearth_ace:data:gm_index"
   if opts.addon then for _, m in ipairs(DATA.addon.mixintos) do add(m.target, m.data) end end
   for _, m in ipairs(opts.extra or {}) do add(m.target, m.data) end
   local start_by_uri = {}
   for campaign, data in pairs(DATA.start) do start_by_uri[string.format(START, campaign)] = data end
   return function(uri, cache, report_missing)
      if opts.fail and opts.fail[uri] then error('cannot load ' .. uri) end
      if opts.missing and opts.missing[uri] then
         W.missing_reported = W.missing_reported or (report_missing ~= false)
         return nil
      end
      local base
      if uri == MERGED then base = copy(DATA.stock_gm_index)
      elseif uri == ACE_OWN then base = copy(ace)        -- add-ons aim at the stock index, not at ACE's file
      elseif start_by_uri[uri] then base = copy(start_by_uri[uri])
      elseif uri == SOUND then return { music = DATA.music }
      else error('unexpected load_json ' .. tostring(uri)) end
      if uri ~= ACE_OWN then
         for _, m in ipairs(mix[uri] or {}) do L.mixin(base, copy(m)) end
      end
      return base
   end
end

local function world(mode, opts, no_sound)
   W = { log = {}, rec = {}, listen = {} }
   W.load = engine(opts or {})
   _G.stonehearth_expanded_ace_client = nil
   _G.stonehearth = no_sound and {} or { sound = { recommend_music = function(self, requestor, screen, channel, info)
      W.rec[#W.rec + 1] = { requestor = requestor, screen = screen, channel = channel, info = info } end } }
   _G.radiant = {
      log = { write_ = function(_, _, m) W.log[#W.log + 1] = m end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth.stonehearth_expanded_event_menu_music' then return mode end return d end },
      resources = { load_json = function(...) return W.load(...) end },
      events = { listen = function(obj, ev, a, b) if obj == radiant then W.listen[#W.listen + 1] = { ev = ev, fn = function() (b or a)(a) end } end end },
   }
   assert(loadstring(MOD_SRC, '@stonehearth_expanded_ace/stonehearth_expanded_ace_client.lua'))()
   for _, l in ipairs(W.listen) do if l.ev == 'stonehearth_ace:client:required_loaded' then l.fn() end end
end
local function has(s) return L.has(W.log, s) end
local function expect(c, m) L.expect(c, m, W and W.log) end
local function one_rec(label)
   expect(#W.rec == 1, label .. ': one recommendation (' .. #W.rec .. ')')
   local r = W.rec[1]
   expect(r.requestor == 'stonehearth_expanded_event_menu_music' and r.screen == 'title_screen' and r.channel == 'music', label .. ': title screen music channel')
   expect(r.info.loop == true and r.info.priority == 10, label .. ': loops, priority 10')
   return r.info
end
local function no_firstbloom(index) index.inactive = index.inactive or {}; index.inactive.firstbloom = index.campaigns.firstbloom; index.campaigns.firstbloom = nil end
local function tier_of(load, campaign) return load(string.format(START, campaign)).wait_for_requirements_met_info.requirements.city_tier.value end
local function frostfeast_addon(tier)
   local m = { { target = MERGED, data = { campaigns = { frostfeast_ace = { frostfeast = '/stonehearth_ace/data/gm/campaigns/frostfeast_ace/frostfeast_ace_campaign.json' } },
                                           inactive = { mixintypes = { frostfeast_ace = 'remove' } } } } }
   if tier then
      m[2] = { target = string.format(START, 'frostfeast_ace'), data = { wait_for_requirements_met_info = { requirements = { city_tier = { value = tier } } } } }
   end
   return m
end

-- the data as shipped (the premises of the rule)
expect(DATA.ace_mixes_into_stock_index and DATA.ace_index_alias, "data: ACE mixes its own index (data/gm/gm_index.json) into the stock one")
expect(DATA.ace_gm_index.campaigns.firstbloom and DATA.ace_gm_index.inactive.candledark_ace and DATA.ace_gm_index.inactive.frostfeast_ace,
   'data: Workshop ACE lists Firstbloom on, Candledark and Frostfeast inactive')
expect(DATA.start.candledark_ace.wait_for_requirements_met_info.requirements.city_tier.value == 99 and
       DATA.start.frostfeast_ace.wait_for_requirements_met_info.requirements.city_tier.value == 99 and
       DATA.start.firstbloom.wait_for_requirements_met_info.requirements.city_tier.value == 2, 'data: start tiers 99 / 99 / 2')
local targets = {}
for _, m in ipairs(DATA.addon.mixintos) do targets[m.target] = true end
expect(DATA.addon.name == '[ACE Mod] Candledark' and targets[MERGED] and targets[string.format(START, 'candledark_ace')],
   'data: the add-on mixes into the stock index and into the Candledark start file the patch reads')
print('data ok (Workshop ACE 0.9.6.21b + "[ACE Mod] Candledark")')

-- A
world(0, {})
expect(#W.rec == 0 and has('event_menu_music: NOT applied (off'), 'A: off')
print('A ok (off: nothing recommended)')
-- B
world(1, {})
local i = one_rec('B')
expect(#i.track == 1 and i.track[1] == SONG and i.volume == 50, 'B: festival_02, title volume')
expect(has('firstbloom (switched on by ACE) -> title screen plays ' .. SONG), 'B: log')
print('B ok (Workshop ACE alone: Firstbloom, the egg-hunt song)')
-- C
local load = engine({ addon = true })
local merged = load(MERGED)
expect(merged.campaigns.candledark_ace and not (merged.inactive or {}).candledark_ace and tier_of(load, 'candledark_ace') == 2,
   'C: the add-on lists Candledark, drops it from inactive, start tier 2')
world(1, { addon = true })
i = one_rec('C')
expect(i.track[1] == SONG and has('firstbloom (switched on by ACE)'), "C: ACE's own Firstbloom before the add-on's Candledark")
print("C ok (ACE + Candledark add-on: Firstbloom, ACE's own first)")
-- D
world(1, { addon = true, ace = no_firstbloom })
i = one_rec('D')
expect(#i.track == 4 and i.track[1]:find('candledark_night_1', 1, true) and i.volume == 53, 'D: candledark night tracks, volume 53')
expect(has('candledark (switched on by an add-on)'), 'D: log')
print('D ok (Firstbloom off + add-on: Candledark, 4 night tracks, volume 53)')
-- E
world(1, { ace = no_firstbloom, extra = frostfeast_addon(nil) })
expect(#W.rec == 0 and has('no ACE season event is switched on') and has('frostfeast is listed but kept off (town tier 99)'), 'E: tier 99 keeps it off')
world(1, { ace = no_firstbloom, extra = frostfeast_addon(2) })
i = one_rec('E')
expect(#i.track == 8 and i.track[1]:find('frostfeast_day_1', 1, true) and i.volume == 38, 'E: frostfeast day tracks, volume 38')
expect(has('frostfeast (switched on by an add-on)'), 'E: log')
print('E ok (Frostfeast: listed at tier 99 = off; listed at tier 2 = 8 day tracks, volume 38)')
-- F
local function ace_candledark(index) index.campaigns.candledark_ace = index.inactive.candledark_ace; index.inactive.candledark_ace = nil end
world(1, { ace = ace_candledark, extra = { { target = string.format(START, 'candledark_ace'), data = { wait_for_requirements_met_info = { requirements = { city_tier = { value = 2 } } } } } } })
i = one_rec('F')
expect(i.track[1]:find('candledark_night_1', 1, true) and has('candledark (switched on by ACE)'), 'F: both ACE own, EVENTS order')
world(1, { ace = ace_candledark })
i = one_rec('F2')
expect(i.track[1] == SONG and has('candledark is listed but kept off (town tier 99)'), 'F: ACE listing at tier 99 = off')
print('F ok (two of ACE own: EVENTS order; ACE listing at tier 99: off)')
-- G
world(1, { ace = no_firstbloom })
expect(#W.rec == 0 and has('no ACE season event is switched on, the title track stays'), 'G: nothing on')
print('G ok (nothing switched on: the title track stays)')
-- H
world('firstbloom', { ace = no_firstbloom })
i = one_rec('H')
expect(i.track[1] == SONG and has('firstbloom (preview)'), 'H: preview')
-- the switch rule of all our mods (pre-beta review 2026-11-22): a word that is neither on / off nor an event name is the
-- default (1), with one log line
world('easter', {})
expect(has('setting mods.stonehearth.stonehearth_expanded_event_menu_music = easter is not a switch value') and not has('unknown event to preview')
       and has('firstbloom (switched on by ACE)'), 'H: unknown preview = the default (1: the event ACE switched on), one log line')
world(' FrostFeast ', { ace = no_firstbloom })
expect(not has('is not a switch value'), 'H: " FrostFeast " is the event name')
world(1, {}, true)
expect(#W.rec == 0 and has('client sound service not found'), 'H: no sound service')
print('H ok (preview firstbloom; unknown preview = the default with a log line; no sound service: not applied)')
-- I
world(1, { fail = { [MERGED] = true } })
expect(#W.rec == 0 and has('NOT applied (game-master index not readable)'), 'I: index not readable')
world(1, { addon = true, fail = { [ACE_OWN] = true } })
i = one_rec('I')
expect(i.track[1]:find('candledark_night_1', 1, true) and has('candledark (switched on by an add-on)') and has("ACE's own index not readable"), 'I: own index unreadable')
world(1, { addon = true, missing = { [string.format(START, 'candledark_ace')] = true, [string.format(START, 'firstbloom')] = true } })
i = one_rec('I3')
expect(i.track[1] == SONG and not W.missing_reported, 'I: a missing start file counts as on, read without an error report')
print("I ok (index unreadable: not applied; ACE's own index unreadable: all count as add-on's, logged; missing start file: on, no error report)")
-- J: the real stock choice between requestors
_G.class = function() local c = {}; c.__index = c; return c end
_G._radiant = { math = { get_default_rng = function() return {} end } }
local real_require = require
_G.require = function(p) if p == 'stonehearth.lib.algorithms.weighted_set' then return function() return { add = function() end } end end return real_require(p) end
local Sound = assert(loadstring(SOUND_SRC, '@stonehearth/services/client/sound/sound_service.lua'))()
_G.require = real_require
local nolog = { spam = function() end, detail = function() end, debug = function() end }
local self = setmetatable({ _log = nolog }, { __index = Sound })
world(1, { addon = true })
local ours = W.rec[1].info
local title = DATA.music.title
expect(Sound._choose_best_track(self, { default = title, stonehearth_expanded_event_menu_music = ours }) == ours, 'J: ours wins over the title track')
expect(Sound._choose_best_track(self, { default = title }) == title, 'J: title track alone')
print('J ok (stock _choose_best_track: ours over the title track; title again without ours)')

-- K: the Settings page's live switch (1.1 item 1, Sound tab "Restore default main menu music"): set_menu_music on the
-- real stock recommend_music + _choose_best_track, and the client call handler
local screens = { title_screen = { music = { default = title } } }
local snd = setmetatable({ _log = nolog, _screens = screens,
                           _constants = { all_screens = { title_screen = true, game_screen = true }, all_channels = { music = true, ambient = true } } },
                         { __index = Sound })
local function best() return Sound._choose_best_track(snd, screens.title_screen.music) end
world(1, {})                    -- Workshop ACE alone (Firstbloom on); its start recommendation went to the recorder
_G.stonehearth.sound = snd
local C = stonehearth_expanded_ace_client
expect(C.set_menu_music(1) == 'on' and best().track[1] == SONG and best().priority == 10, 'K: 1 recommends the event song (real recommend_music), it wins')
expect(C.set_menu_music(0) == 'off' and best() == title and screens.title_screen.music.stonehearth_expanded_event_menu_music == nil,
       'K: 0 takes ours back, the title track wins')
expect(has('off from the Settings page'), 'K: 0 logged')
expect(C.set_menu_music(true) == 'on' and best().track[1] == SONG, 'K: true = 1')
expect(C.set_menu_music(false) == 'off' and best() == title, 'K: false = 0')
expect(tostring(C.set_menu_music('candledark')):find('^not applied: 0 or 1 expected') and best() == title, 'K: other values: not applied, nothing changed')
world(1, { ace = no_firstbloom })   -- nothing switched on
_G.stonehearth.sound = snd
expect(stonehearth_expanded_ace_client.set_menu_music(1) == 'on' and best() == title and has('no ACE season event is switched on'), 'K: 1 with no event on: the title track stays')
world(1, {}, true)
expect(stonehearth_expanded_ace_client.set_menu_music(0) == 'not applied: client sound service not found', 'K: no sound service: not applied')
local handler_src = L.read((arg[1]:match('^(.*[\\/])') or '') .. 'call_handlers/menu_music_call_handler.lua')
world(1, {})
_G.stonehearth.sound = snd
local H = assert(loadstring(handler_src, '@stonehearth_expanded_ace/call_handlers/menu_music_call_handler.lua'))()
local res = H.set_menu_music(setmetatable({}, H), {}, {}, 0)
local title_first = type(title.track) == 'table' and title.track[1] or title.track
expect(type(res) == 'table' and res.result == 'off' and best() == title and res.title_track == title_first, 'K: the client call answers { result = "off", title_track = the title track }')
res = H.set_menu_music(setmetatable({}, H), {}, {}, 1)
expect(res.result == 'on' and best().track[1] == SONG and res.title_track == SONG, 'K: the client call with 1: the event song again (title_track says so)')
_G.stonehearth_expanded_ace_client = nil
res = H.set_menu_music(setmetatable({}, H), {}, {}, 0)
expect(res.result == 'not applied: stonehearth_expanded_ace_client is not loaded', 'K: the call without the client file: not applied')
print('K ok (Settings page switch: 0 = title track, 1 = event song, live on the stock sound service; the client call)')
print('PASS')
