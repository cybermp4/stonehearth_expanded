// Stonehearth Expanded: the hearthling name labels of the names hotkey (Public release 1.0 item 7), drawn with the bubble
// font fonts/shexp_name_bubble.xml / .png (made at install from the game's own Grobold font and thought bubble:
// launcher\src\GenFont.cs). The hook (hook\src\name_bubble.h) gives this material to the labels names_client.lua marks;
// every other text label keeps the game's own material.
// - The atlas is made at twice the engine's text scale (1/32 world unit per pixel) for sharp letters: drawn at half size.
// - A label never gets smaller on screen than kMinPx pixels high (far zoom), as the game's thought bubbles do, and never
//   bigger than kMaxPx (close zoom: in game 2026-12-04 a camera 11 blocks away drew them 140 px high, over the town).
// - Billboard: the glyph quads are offsets in view space from the label's origin (like the game's own text labels).
// Written for this project; no third-party code. GLSL 1.30 (in / out): runs with the stock renderer and with ACE's.
[[FX]]

sampler2D albedoMap = sampler_state
{
	Filter = Trilinear;
};

[[VS]]
#version 130
uniform mat4 projMat;
uniform mat4 viewMat;
uniform mat4 worldMat;
uniform vec2 viewPortSize;
in vec3 vertPos;
in vec2 texCoords0;
out vec2 texCoords;

const float kScale = 0.5;       // atlas pixels -> engine text pixels
const float kBodyH = 2.375;     // the bubble's height in view units at full scale: 76 px / 32
const float kMinPx = 20.0;      // the bubble is never drawn less than this many pixels high
const float kMaxPx = 32.0;      // ... nor more

void main() {
   texCoords = texCoords0;
   vec4 origin = viewMat * worldMat * vec4(0.0, 0.0, 0.0, 1.0);
   float s = kScale;
   float w = (projMat * origin).w;
   if (viewPortSize.y > 1.0 && projMat[1][1] > 0.0 && w > 0.001) {
      float px = max(kBodyH * kScale * projMat[1][1] / w * viewPortSize.y * 0.5, 0.001);
      s *= clamp(px, kMinPx, kMaxPx) / px;
   }
   gl_Position = projMat * (vec4(vertPos.xy * s, vertPos.z, 1.0) + vec4(origin.xyz, 0.0));
}

[[FS_AMBIENT]]
#version 130
uniform sampler2D albedoMap;
in vec2 texCoords;
out vec4 fragColor;

void main() {
   fragColor = texture(albedoMap, texCoords);
}
