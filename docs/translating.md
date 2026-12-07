# Translating Stonehearth Expanded's in-game texts

For translators. Everything Stonehearth Expanded adds to the game's interface (the Settings entries and their hover
texts, the memory bars, the "Expanded graphics" options, the title-screen corner and its pop-ups, the interface
warnings, the speed-limit tooltip and notice, the storage window's "Nobody can reach this storage", the Discord status
texts) is in ONE English file. The game's own texts are not in it: they come from the game or from your translation mod
as usual. The launcher is a separate Windows program with its own text files: see "The launcher" at the end.
Background and the rules for programmers: `docs\translation.md`.

## The file
- English (the source, made from the code; never edit it by hand):
  `patches\smod_new\stonehearth\locales\stonehearth_expanded_en.json`
- A translation: `stonehearth_expanded_<code>.json` in the same folder, e.g. `stonehearth_expanded_de-DE.json`.
  Copy the English file, translate the values (right of the `:`), keep every key (left of the `:`) as it is. Save as
  UTF-8. A text you leave out is shown in English.
- To ship it in the game package, add one line to `patches\smod_add.txt`, next to the English line:
  `stonehearth/locales/stonehearth_expanded_<code>.json <= patches/smod_new/stonehearth/locales/stonehearth_expanded_<code>.json`
- Or ship it in your own translation mod instead (no change on our side): in the mod's `manifest.json`,
  `"overrides": { "stonehearth/locales/stonehearth_expanded_<code>.json": "file(<your file>)" }`, the same way a
  translation mod adds `stonehearth/locales/<code>.json`.

## Which language code
The game's own language setting decides (Settings; i18n's language). The base game knows only English; other languages
come from a translation mod (or ACE: `de-DE`, `zh-CN`), which names its code in `supported_languages.json`. Use that
code. The game looks for the full code first (`de-DE`), then the base language (`de`), so `stonehearth_expanded_de.json`
also serves `de-DE`, `de-AT`, ... English needs no file.

How it is loaded: these texts are not an i18n namespace of their own. The patched `stonehearth/ui/root/js/app.js`
(`_expandedTextReady`) fetches `/stonehearth/locales/stonehearth_expanded_<code>.json` once i18n knows the language,
before our scripts run, and every text is looked up by its key (`settings.ui_host.label` is `settings` / `ui_host` /
`label` in the file). A missing or broken file leaves all our texts in English; nothing else in the game changes.

## Rules for the texts
- `__name__` is a placeholder the game fills in (a number, a version, a reason). Keep each one exactly as written
  (same spelling, two underscores on each side); you may move it within the sentence. `__speed__x` reads "2x" / "4x".
- Plain text only: no HTML (it is shown as typed). Quotes inside a value are written `\"` (JSON).
- Counts: keys ending in `_one` are used for exactly 1, `_other` for every other number. A language with more plural
  forms (Russian, Polish, Czech, ...) should word the `_other` text so it fits any number, e.g. "Label: __n__"
  (`"hearthlings_other": "Поселенцев: __n__"`) instead of a noun that has to agree with the number. The same goes for
  texts with a number and no `_one` / `_other` pair (`__limit__ hearthlings`, `__n__ hearthlings`: in English always
  plural).
- Product and place names stay as they are: Stonehearth, Stonehearth Expanded, ACE, Discord, Ko-fi, Steam, GitHub,
  Nexus Mods, Chrome, Chromium, Windows, hook.log, ShUiHost.exe.
- Some texts name the game's own settings tabs and buttons (e.g. "Settings > Graphics > Interface engine"): use the
  words your translation of the game uses there.

## Checking a translation
`powershell -ExecutionPolicy Bypass -File tools\make_expanded_locale.ps1 -Check` (from the repository folder) checks
the English file against the code and then lists, for every `stonehearth_expanded_<code>.json`:
- `missing  <key>: <English>`: not translated yet (shown in English). New texts we add later show up here: add them
  to your file under the same key (nested like the English file) and run the check again. A warning only.
- `unused  <key>`: the code no longer has this text; remove it. A warning only.
- `PLACEHOLDERS  <key>`: the `__name__` placeholders differ from the English: a number would be missing, or the
  player would see `__name__`. Fix it. The check fails (exit code 1).
- `BROKEN`: the file is not valid JSON (a missing comma or quote); the game would show everything in English. Fix it.
  The check fails.

To see where each text appears in the game without a real translation:
`tools\make_expanded_locale.ps1 -Pseudo <code> -Out <folder>` writes a test file with every text as `[!...!]`
(never ship it). In game, with your language selected: Settings (Graphics tab: "Expanded graphics", the "Interface"
block, the memory bars and their hover lists; System tab: the "Stonehearth Expanded" block; Gameplay tab; Sound tab
with ACE), the title screen (the version line and its pop-ups), the speed buttons above the speed limit (tooltip and
the notice when the game slows down), a storage nobody can reach, and the Discord status card.

## Not in the file
- The Steam Workshop item's "Get Stonehearth Expanded" pop-up when Expanded is not installed (it runs without our
  patched app.js): English only.
- The Discord card's button "Get Stonehearth Expanded" and its first line while the game starts ("Starting the game"):
  written by the game's native part (`hook\src\discord_core.h`), English only.
- The render scale choices "90 %" ... "50 %" (numbers only). The units are in the file: FPS
  (`graphics.fps_limit.value`), MB / GB (`settings.unit.*`, `settings.bar.used_of_total_gb`).

## The launcher
The launcher (StonehearthExpanded.exe: install, PLAY, Settings, bug report, uninstall) has its own files, in English
and Russian so far. It picks its language from Windows' display language; the player can choose one in the launcher's
Settings -> Language (Automatic / English / Русский).
- English (made from the code; never edit it by hand): `launcher\lang\en.txt`.
- A translation: `launcher\lang\<code>.txt`, the two-letter code Windows uses for the language (`ru`, `de`, `pl`, ...).
  Copy `en.txt`, translate the text right of ` = `, keep every key left of it. Save as UTF-8. A key you leave out is
  shown in English.
- Set `lang.name` (the language's own name, shown in Settings) and `lang.plural` (the plural forms, see below). If the
  game's fonts lack your letters (they have no Cyrillic), name Windows fonts in `lang.font_control` (buttons, titles)
  and `lang.font_body` (other texts), as `ru.txt` does.
- `{0}`, `{1}` ... are placeholders (a number, a path, another text): keep each one, in any order. `\n` is a line break;
  a backslash is written `\\` (`x64\\Stonehearth.exe`).
- Counts: a key that ends in `.one` / `.other` in `en.txt` needs one line per plural form of your language, e.g.
  Russian `.one` (1, 21, 31 ...), `.few` (2-4, 22-24 ...), `.many` (5-20, 25-30 ..., 0). `lang.plural` lists the
  forms (`one few many` for Russian). A language whose rule is not in the launcher yet (anything but English-like,
  Russian, Ukrainian and Belarusian) needs a programmer to add it (`docs\translation.md`).
- Names stay as they are: Stonehearth, Stonehearth Expanded, Stonehearth ACE / ACE, AOC, Discord, Ko-fi, Steam,
  GitHub, Windows, file and folder names.
- Texts that name Windows or Steam menus and buttons ("Verify integrity of game files", Properties -> General ->
  Launch options, Smart App Control, Windows Security) should use the words Windows and Steam show in your language.
- Long texts: the launcher shrinks a text that would not fit its box, but keep buttons short (the English length or
  a little more).
- The launcher is built with every file in `launcher\lang` (launcher\build.cmd); the check:
  `powershell -ExecutionPolicy Bypass -File launcher\tools\make_launcher_lang.ps1 -Check` lists, per translation, the
  missing keys with their English (new texts added later show up here), keys no longer used, and fails on a broken
  line or placeholders that differ from the English. A release also needs every text translated: `-Strict` (run by
  the release script) fails on any missing, empty or blank text.
- To see your language without changing Windows: start the launcher with the environment variable `SHEXP_LANG=<code>`.
- The Russian files and the words we were unsure about: `docs\translation_ru.md`. The player README has a Russian copy,
  `packaging\README_ru.txt` (README_ru.txt in the download); it follows `packaging\README_beta.txt`.
