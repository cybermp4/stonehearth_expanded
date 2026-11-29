# Translating Stonehearth Expanded's own texts

User decision 2026-11-22: add translation support now, English only for the beta. Our in-game texts (the Settings
page's Interface and Stonehearth Expanded blocks and memory bars, the graphics options, the interface warnings, the
"needs its launcher" pop-ups, the Discord status texts) can be translated; the game's own texts already follow the
game's language. The launcher (a separate Windows program) is not covered yet.

## Where the texts live
| what | where |
|---|---|
| the English (the source) | in the code, as `T('key', 'English', values)` (app.js: `stonehearthExpandedText`, through a local `T`) |
| the English file translators copy | `patches\smod_new\stonehearth\locales\stonehearth_expanded_en.json`, made from the code by `tools\make_expanded_locale.ps1` |
| in the game | baked into `stonehearth.smod` as `stonehearth/locales/stonehearth_expanded_en.json` (patches\smod_add.txt), next to the game's own `en.json`; the launcher ships it like our other baked files |
| a translation | `stonehearth_expanded_<language>.json` in the same folder, e.g. `stonehearth_expanded_de-DE.json` (none yet) |

The files are nested like the game's own locale files (`settings.ui_host.label` is `settings` / `ui_host` / `label`).
`__name__` in a text is a placeholder the code fills in (a number, a version, another text); a translation keeps them.

## How the game picks the language
The language is the game's own (Settings, i18n's `lng()`); the base game is English only, other languages come from
translation mods or ACE (German, Simplified Chinese). `app.js` `_expandedTextReady`, once i18n is up:
- English (`en`, `en-US`, ...): nothing is loaded; the English is in the code.
- Otherwise `/stonehearth/locales/stonehearth_expanded_<language>.json` (e.g. `de-DE`), then the base language
  (`de`). No file, or a broken one: our texts stay English. A text missing from a file is shown in English.
- Our baked scripts (`stonehearth_expanded_settings.js`, `launcher_check.js`, `stonehearth_expanded_presence.js`) are loaded only after that
  (they set up some texts when they run), so they always see the right language. app.js's own texts are looked up
  when they are shown.
- The Steam Workshop copy of the pop-up runs without our app.js: it shows English.
- A translation mod could also supply our file for its language (an override of that path), so the community can
  translate without us shipping the file.

## Adding a language (later)
1. Copy `stonehearth_expanded_en.json` to `stonehearth_expanded_<code>.json`, the code the game uses for that language
   (the translation mod's or ACE's, e.g. `de-DE`, `zh-CN`), and translate the texts; keep the keys and the `__name__`
   placeholders.
2. Add it to `patches\smod_add.txt` next to the English line.
3. `tools\make_expanded_locale.ps1 -Check` lists, per translation, the texts it lacks (shown in English), keys the code
   no longer has, and texts whose placeholders differ from the English.

## Rules for our code
- Every player-visible text: `T('area.thing', 'English text', { name: value })`. Key and English are plain string
  literals (joining literals with `+` is fine); the tool refuses anything else, and the same key with two different
  English texts. Log lines and console lines stay English and are not translated.
- Whole sentences with placeholders, not sentences glued from pieces; counts get a `_one` and an `_other` key.
- Text that goes into HTML is escaped after translating (`esc(T(...))`), so a translation cannot break the page.
- After changing texts: `tools\make_expanded_locale.ps1` (writes the file), and `-Check` before sending a branch.
- Files with their own fallback (`launcher_check.js`, `stonehearth_expanded_presence.js`, `stonehearth_expanded_settings.js`) work without app.js:
  `T` then fills the placeholders into the English.

## Tests
- `tools\make_expanded_locale.ps1 -Check`: the English file matches the code.
- `tools\presence_js_test.ps1` and launcher\test\offline_test.ps1's pop-up script test: the English is unchanged.
- Standalone harness, `tools\uihost_startup_race_test.ps1 -Mode texts`: a test language made from the baked English
  file, every text as "[!...!]"; every Settings entry and interface warning must show it. `-Mode texts_en`: app.js
  loads the baked English file itself and nothing changes.
- `tools\make_expanded_locale.ps1 -Pseudo qps -Out <folder>` writes such a test language as a file (for a baked test
  copy; never shipped).

Results 2026-11-22 (branch ui-i18n, standalone harness, Modern engine, scratch bake of this branch). Correction
2026-11-23: these harness runs had no ACE (the dev copy's mods folder has none; the game loads ACE from the Workshop).
Rerun with the Workshop ACE (C:\Dev\ace_workshop_0.9.6.21b, now the runner's default) on branch title-corner-beta1:
`texts` PASS (25 texts looked at, 0 not translatable).
| test | result |
|---|---|
| `texts` | PASS: 158 texts from the baked English file; all 25 texts looked at (every Settings entry and interface warning) showed the test language, 0 not translatable |
| `texts_en` | PASS: "our texts in en (158 texts)" loaded by app.js, warning text identical to the English |
| `calls`, `crafter` (regression) | UI started after 15.3 s as before; crafter PASS |
| normal start | `waitForGameLoad` 0.34-0.44 s (as before: our baked scripts wait for the language file only when one is loaded) |
| offline | make_expanded_locale -Check current; presence_js_test 52 / 56 PASS; pop-up script test 4 / 4 cases PASS |
In game 2026-11-22 20:48-20:54 (`tools\i18n_game_test.ps1`, main 98dc3c9 build, dev copy rebaked 20:47, ACE, main
menu, no save), Modern (status um0r0g-0w1) and Classic / Chrome 54 (u-0r0g-0w1) alike: lookup and loader there, nothing
loaded for English; Settings window texts all present (graphics rows 12 / 12, Interface block 8 / 8, memory-bar header
8 / 8, System tab 4 / 4, no placeholders); test language en through radiant:reload_browser loaded the baked file (158 /
158 texts), warning text unchanged; test language xx (no file): nothing loaded, title screen up. (The run printed one
FAIL, "engine as asked", from a bracket bug in the script's own condition - the status shows the right engine; fixed.)
Not checked in game: a real translation file (none exists yet) and the Discord card (off under SHEXP_NO_USER_SETTINGS).
