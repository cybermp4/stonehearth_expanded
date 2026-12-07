# The launcher's Russian translation: what a Russian speaker should check

Release item 13 (2026-12-04, branch russian-13). The Russian texts were written without a native speaker; this list
says where we were unsure, so a reviewer can start there. The game itself stays English (our in-game texts are in
their own English locale file, ready for a translation: `docs\translating.md`).

Files:
- `launcher\lang\ru.txt`: every launcher text (440 texts; 453 lines, because counts have three Russian forms).
- `packaging\README_ru.txt`: the player README (README_ru.txt in the download), a translation of
  `packaging\README_beta.txt` as of main 1c6ecde (2026-12-04; it already has main's "Leftover animals leave" and
  "Compact command buttons" entries, which this branch's README_beta.txt gets only at the merge). Names from the
  game's interface stay English there (the game shows them in English).

## What is left (the project paused 2026-12-04)
- A Russian speaker's review of `ru.txt` and `README_ru.txt` (the lists below).
- Not run yet (the user was playing another game when the branch was finished; the test puts the launcher window on
  top of the screen): `launcher\test\gui_test.ps1`, which now also clicks Settings -> Language through Automatic ->
  English -> Русский -> Automatic; and a look at the window in Russian (every page: does each text fit its box, do
  the Windows fonts look right). Run: `launcher\test\gui_test.ps1 -Work <scratch> -Source <stock copy>`, then open
  the installed test window with `SHEXP_LANG=ru` (pages: `--page settings|report|uninstall`, the main page, Saves).
- Run so far (2026-12-04, branch russian-13): offline_test 327 / 328, the same as before the change (the one failure,
  the Workshop folder vs make_workshop_item.ps1, is older); the built exe loads `ru.txt` (Code ru, 457 entries, the
  Windows fonts found), Russian plural forms right for 0, 1, 2, 5, 11, 21, 22, 25, a missing key falls back to
  English, `L.English()` gives English inside its scope.
- Texts added to the launcher later: `make_launcher_lang.ps1 -Check` lists them as missing in `ru.txt` (shown in
  English until translated); README_ru.txt follows README_beta.txt by hand. A release refuses a missing text
  (`-Strict`, run by `tools\make_release.ps1`; user 2026-12-05): translate it before the release.
- In game: no Russian file on purpose (user 2026-12-04). New English keys merged on main after this branch
  (`settings.animal_despawn.*`, `settings.compact_commands.*`, `mods_refresh.*`) are in the English
  file like every other text; `tools\make_expanded_locale.ps1 -Check` lists them as missing for any translation
  file someone adds.

To see the launcher in Russian on an English Windows: Settings -> Language -> Русский, or start it with the
environment variable `SHEXP_LANG=ru`. To change a word everywhere: search and replace in both files, then
`powershell -ExecutionPolicy Bypass -File launcher\tools\make_launcher_lang.ps1 -Check` (keys and placeholders must
stay as they are) and build (`launcher\build.cmd`).

## Terms chosen (check these first)
| English | used in Russian | why unsure / other choice |
|---|---|---|
| launcher | лаунчер | gamer word, common; «программа запуска» is more formal |
| PLAY / INSTALL / UPDATE (the big button) | ИГРАТЬ / УСТАНОВИТЬ / ОБНОВИТЬ | in sentences «Играть», «Установить», «Обновить» in quotes |
| Repair | Восстановить | «Исправить» or «Починить»? It puts our files back after Steam's file check or an antivirus |
| Uninstall... | Удалить… (page title «Удаление Stonehearth Expanded») | |
| Play without Expanded | Играть без Expanded | half English on purpose (button width); «Без Expanded» alone? |
| Set it for me (Steam's Play button) | Настроить за меня | literal; «Настроить автоматически»? |
| Steam's Play button | кнопка «Играть» в Steam | Steam's Russian button says «Играть»: check |
| Lower memory use | Экономия памяти | |
| Saves & backups... | Сохранения и копии… | «резервная копия» in sentences, «копия» where short |
| Bug report | Отчёт об ошибке | |
| hearthling / hearthlings | поселенец / поселенцы | what do Russian Stonehearth players say? (some use «хартлинг») |
| town | поселение | |
| crash dump | дамп сбоя | «дамп памяти»? |
| log | журнал | gamers often say «лог» |
| stock (the game's original files) | исходный | «оригинальный»? |
| hook (our DLL in the game) | хук | developer word; only in a few detail lines of the uninstall list |
| payload (the files INSTALL copies) | файлы мода (payload) | kept the English word in brackets because file and folder names say payload |
| Status: | Состояние: | «Статус:»? |
| Auto / On / Off | Авто / Вкл / Выкл | button width |
| Automatic (language) | Автоматически | |
| Language | Язык | |

## Names of Windows and Steam menus (must match what Windows / Steam show in Russian)
| English | used in Russian |
|---|---|
| Steam: Verify integrity of game files | «Проверить целостность игровых файлов» |
| Steam: Properties -> General -> Launch options | «Свойства» → «Общие» → «Параметры запуска» |
| Steam menu -> Exit | Steam → Выход |
| Steam Workshop | Мастерская (README); «Мастерская Steam» (the launcher's Mods page, `mods.intro`) |
| Smart App Control (Windows 11) | «Интеллектуальное управление приложениями» |
| Windows Security; protection history | «Безопасность Windows»; журнал защиты |
| Run as administrator | «Запуск от имени администратора» |
| SmartScreen: Windows protected your PC / More info / Run anyway | «Система Windows защитила ваш компьютер» / «Подробнее» / «Выполнить в любом случае» (README only) |
| Settings -> System -> Display -> Graphics; High performance | «Параметры» → «Система» → «Дисплей» → «Графика»; «Высокая производительность» (README only) |
| Documents (folder) | «Документы» (the path itself stays Documents\Stonehearth Expanded\Save backups) |

## Lines to read with care
- Counts (three forms: `.one` 1, 21 ...; `.few` 2-4, 22-24 ...; `.many` 0, 5-20 ...): `mgr.repaired`,
  `mgr.steam_restored`, `mgr.switched_expanded`, `mgr.switched_stock`, `mgr.un_backups`, `mgr.un_extra`,
  `mgr.un_old_hook`, `steam.acct_put_back_copies`, `ui.backed_up_what`, `ui.report_dumps_n`, `ui.report_errors`,
  `ui.report_files`, `ui.saves_count`.
- The long explanations, translated sentence by sentence: `app.elevated`, `app.self_removal_elevated`,
  `mgr.payload_missing`, `mgr.repair_missing`, `start.hook_missing`, `start.blocked`, `ui.lo_ask_text`,
  `ui.report_intro`, `ui.report_saved_next`, `ui.uninstall_intro`, the `steam.*` error texts and `backup.*` refusals.
- Short texts in small boxes (buttons, Settings rows): the launcher shrinks a text that does not fit, but a shorter
  word reads better. Look at Settings, the Saves page and the bug report page in Russian.
- Fonts: the game's fonts have no Cyrillic letters, so Russian uses Windows fonts (`lang.font_control` = Segoe UI
  Black for buttons and titles, `lang.font_body` = Segoe UI Semibold). Do they look right next to the English look?
- Added 2026-12-05 for Wine / Proton (Linux, Steam Deck; docs\launcher_design.md section 38), not read by a Russian
  speaker yet: `set.lowmem_wine` («недоступна под Wine / Proton»: after «Экономия памяти:»), `steam.lo_wine`,
  `ui.lo_wine` (a Settings row: short). «под Wine» is the usual gamer wording; «в Wine» would also do.
- Added 2026-12-06 for Settings -> Mods (docs\launcher_design.md section 39), not read by a Russian speaker yet:
  `ui.btn_mods` / `mods.title` («Моды»), the `mods.*` rows (subscribe / unsubscribe = «подписаться» / «отписаться»,
  Steam Workshop = «Мастерская Steam», tick = «галочка»; the 5 mod names stay English, as on the Workshop) and the
  `us.*` refusals of the user_settings.json edit. `mods.in_game` names the game's own Settings → Gameplay in
  English on purpose (the game shows it in English). The page is narrow: the state texts on the right have 2 lines.
  Also the ACE question (`mods.ace_unsub_*`: «Отписаться от ACE?», buttons `ui.btn_yes` / `ui.btn_no` = «Да» / «Нет»;
  the user: no "too" in the title), ACE's default (`mods.ace_at_play`) and the greyed-out ACE-only mods
  (`mods.state_needs_ace`: «Нужен ACE»). Texts short and plain, as the user asked on 12-05.

## Left in English on purpose
- The game and our in-game texts (English only for now).
- The launcher's log (launcher.log), command-line output, developer-only texts.
- The bug report's summary.txt and the GitHub issue text (for the maintainers); the issue's headings are shown as
  "English / Russian".
- The uninstall details list's `stock` / `DIFFERS` lines, file and folder names, "MB" in sizes, the save backup folder
  name "Save backups", and the Discord card (written by the game's native part).
