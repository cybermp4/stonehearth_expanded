# packaging/ - what ships besides the code

| File | What it is |
|---|---|
| `features.player.ini` | the hook switches players get (installed as `x64\stonehearth_expanded\features.ini`). `shexp_payload.exe --check-features` compares it with `hook/features.ini` and refuses developer-only switches |
| `THIRD_PARTY_NOTICES.txt` | licences of everything we ship; made by `tools/make_notices.ps1` |
| `CREDITS.txt` | credits, copied into the release zip |
| `README_beta.txt` | the player README in the release zip |
| `README_ru.txt` | its Russian translation (README_ru.txt in the release zip; same placeholders). Update it when README_beta.txt changes, or mark it as behind |
| `installer/stonehearth_expanded.iss` | the setup program (Inno Setup) |
| `workshop/` | the Steam Workshop item: a small mod that shows a "Get Stonehearth Expanded" button on the title screen when Expanded is not installed |

Every key in `hook/features.ini` must also be in `features.player.ini`: add both in the same change.
