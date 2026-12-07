# Name labels in the conversation bubble (Public release 1.0 item 7)

User 2026-12-04: "could they use a modified version of the conversation bubble? Also make sure the font is Stonehearth
text." The names hotkey (Left Alt, `names_client.lua`) drew the engine's own text labels; this changes their look only.

## What the engine does (stonehearthd.dll 1.1.0.949, read-only RE)

- `RenderNode:add_text_node(text)` -> `TextNode` ctor 0x895E10 -> `h3dAddHudTextNode` 0x1230A80 (its error text says
  `h3dAddHudWorldspaceRectNode`, a copy-paste in the engine) `(parent, "textnodeN", text)`. That function adds
  **one fixed material and font** for every text label: `fonts/toast_text.material.json` (type 4) and
  `fonts/fontdinerdotcom_huggable_regular_20.xml` (type 15, "Fontdinerdotcom Huggable", a 512 x 256 atlas), then builds
  `HudTextNodeTpl` 0x122DF70 `(this, name, std::string* text, Resource** material, Resource** font)`.
- `ResourceManager::addResource` 0x123C3F0 loads a new resource at once (its loader callback), unless flag 0x100;
  `h3dAddResource(type, name, flags)` 0x12309D0 wraps it. Handle -> `Resource*`: 0x123F430 with the manager at 0x3965A78.
  `Resource` +0x58 = reference count (the text code adds / drops it by hand), +0x60 = loaded.
- `HudTextNode` (0x12FF130) lays the glyphs out once: the pen starts at minus half the summed advances; each glyph quad
  is at pen + offset x, its top at (font height - offset y), its size the glyph rect; 1/32 world unit per pixel; the
  glyph table is indexed by the (signed) char, so only bytes 0-127 work.
- The font file is read line by line (`FontResource` 0x12F6C70): `<Font texWidth="%f" texHeight="%f" size=.. family=..
  height="%d"` and ` <Char width="%d" offset="%d %d" rect="%d %d %d %d" code="%[^"]"` (one leading space); code = the
  first byte, or `&apos;` `&amp;` `&lt;` `&gt;` (no `&quot;`). Unlisted codes stay zero: no width, nothing drawn.
- The stock material's shader (`fonts/toast_text.shader`, ACE overrides it) draws the quads as view-space offsets from
  the label's origin (a billboard), no depth test (`blend_nodepthtest.state`), alpha x 0.75.

## The change

- **Font** (`launcher\src\GenFont.cs`, `gen:bubble_font` in `patches\smod_add.txt`): made at bake / install time from
  the player's own archive: Grobold (`ui/root/css/fonts/grobold/GROBOLD.ttf`, the UI's header font) rasterized by our
  own TrueType reader + exact-area rasterizer, and the thought / conversation bubble
  (`data/horde/materials/thoughts/thought_empty_512.png`) scaled so its border is 8 px. Every letter cell (codes 32-126
  except `"`) carries the bubble's middle (top border, fill, bottom border) behind the letter, rect width = advance, so
  the cells join without gaps; code 2 = left end, 3 = right end, 4 = the bubble's two dots (no advance, hanging below
  the origin, the big dot centred on the pen). Atlas 1024 x 512, 4 px of each cell's own edge around it (bilinear /
  mipmaps never reach a neighbour), at twice the engine's scale. Deterministic (same bytes on every PC; checked twice
  from the stock archive). Preview without the game: `tools\bubble_font_preview.ps1 -Out <folder>`.
- **Material / shader** (ours, `patches\smod_new\stonehearth\data\horde\fonts\shexp_name_bubble.*`): the same billboard
  and state as the stock text, drawn at half size, opaque, and between 20 and 32 px high on screen (the thought
  bubble's own minimum-size idea; the cap since the first in-game run, where a close camera drew them 140 px high),
  GLSL 1.30 like our other shaders (stock renderer and ACE's).
- Known: labels have no depth order among themselves (the stock text state, no depth test): in a crowd a nearer
  bubble can be drawn under a farther one. A depth-ordered state would also change what the scene's later passes see
  in the depth buffer; not done.
- **Hook** (`hook\src\name_bubble.h`, `name_bubble=1`): `HudTextNodeTpl` ctor detour; a text starting with byte 1 loses
  it and gets our material + font (counts balanced). Every other label is never touched. Our resources not loaded ->
  the stock font (the control bytes have no glyph there).
- **Lua** (`names_client.lua`): text = `\1\2` + name with `\4` where half the width lies (rough width classes) + `\3`;
  the label's origin 1.1 blocks above the collision box (the dots fill the gap). Without the hook: the plain label.

## Checks

- Offline: `names_client_test` (bubble text, split, quote, gap; mutants no_marker / no_balance / no_quote_map /
  plain_text caught); generator run twice on the stock archive (identical sha256); the engine-format parse in
  `bubble_font_preview.ps1`; hook + launcher builds; `make_smod_diffs -Check`; `--check-features`.
- In game: `tools\names_game_test.ps1` (hook.log `name_bubble: first marked label ... the bubble font`, summary rows
  `name_bubble_*`, screenshots near / far zoom).
