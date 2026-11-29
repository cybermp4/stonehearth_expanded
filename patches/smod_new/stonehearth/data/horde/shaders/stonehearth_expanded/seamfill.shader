// Stonehearth Expanded seam fill for the fallback ("low quality") renderer: one-pixel cracks between voxel faces (part of the
// "white dots", play-test note 9). Where a large greedy-meshed face meets smaller ones (a T-junction), the rasterizer
// does not split the pixels on that edge cleanly between the faces:
//  - a pixel covered by BOTH faces gets the forward light pass (additive) twice: exactly its colour x 2. In game (run
//    20261121_124448, 200 save) 315 of the 494 lone bright pixels. It lies ON the surface, so no depth test here can
//    tell it from the face; gfx_light_once (native/hook/gfx.h) fixes it at the source, exactly (each light adds once);
//  - a pixel covered by NEITHER shows what is behind it: the sky (drawn first in this pipeline) or farther terrain.
//    This shader fills those.
// The high-quality pipeline lights each pixel once in screen space (deferred) and runs SMAA, so it has ~20 such pixels.
// Per pixel (see holeAt): a bright outlier between two neighbours of one surface and one colour (along a row or a
// column) that is behind both of them gets their average colour, but only if the run of such pixels along the seam is
// at most 3. Every other pixel is passed through unchanged.
// Real 1-pixel details stay as they are: thin poles / rails / glints are in front of their surroundings, a real 1-pixel
// gap (between fence posts, two walls) is a long continuous line, an inside corner has two differently shaded
// neighbours, and an eye / gem / window light lies on its face (not behind it).
// Written for this project; no third-party code.
[[FX]]

sampler2D srcTex = sampler_state
{
  Address = Clamp;
  Filter = None;
};

sampler2D depthTex = sampler_state
{
  Address = Clamp;
  Filter = None;
};

[[VS]]
#version 130
// own copy of the full-screen vertex shader: ACE replaces shaders/fsquad_vs.glsl with a GLSL 4.1-only version
uniform mat4 projMat;
in vec3 vertPos;
out vec2 texCoords;

void main()
{
  texCoords = vertPos.xy;
  gl_Position = projMat * vec4(vertPos, 1.0);
}

[[FS]]
#version 130

uniform sampler2D srcTex;         // the fallback pipeline's 3D image (ShExpFwd colour)
uniform sampler2D depthTex;       // its depth buffer (ShExpFwd, bufIndex 32): window depth 0..1, 1 = nothing drawn

in vec2 texCoords;
out vec4 fragColor;

ivec2 g_max;

// proportional to the view distance for a perspective depth buffer with far >> near (near / (1 - d)); the cleared
// depth (sky, nothing drawn) becomes 1e7, farther than any surface. Only ratios of it are used, so near does not matter.
float dist(ivec2 p) { float d = texelFetch(depthTex, clamp(p, ivec2(0), g_max), 0).r; return 1.0 / max(1.0 - d, 1e-7); }
vec4 col(ivec2 p) { return texelFetch(srcTex, clamp(p, ivec2(0), g_max), 0); }

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

// q is a hole between its neighbours q - dir and q + dir if:
//  - the two neighbours are one surface (within 25 % in distance) and one colour (luma within 0.08 = 20 levels);
//  - q is a BRIGHT outlier (luma above theirs by more than 0.12 = 30 levels);
//  - q is BEHIND both neighbours by 0.3 %: no face covers it, and the sky or farther terrain shows through. (Behind
//    only their midpoint is not enough: the far side of an ordinary depth step, e.g. a raised voxel's edge, is that.)
// Real details stay: an eye, a gem, a window light or a lit-twice pixel lies on the face, glints and thin things are in
// front of it, and an inside corner has two differently shaded neighbours.
bool holeAt(ivec2 q, ivec2 dir)
{
  float c = dist(q), a = dist(q - dir), b = dist(q + dir);
  if (max(a, b) >= 1.25 * min(a, b) || c <= max(a, b) * 1.003) return false;  // two surfaces, or q not behind both
  float lc = luma(col(q).rgb), la = luma(col(q - dir).rgb), lb = luma(col(q + dir).rgb);
  return abs(la - lb) < 0.08 && lc > 0.5 * (la + lb) + 0.12;                    // a bright outlier on one colour
}
bool holeX(ivec2 q) { return holeAt(q, ivec2(1, 0)); }   // between left / right
bool holeY(ivec2 q) { return holeAt(q, ivec2(0, 1)); }   // between below / above

const int kMaxRun = 3;   // longest run of holes along the gap that is still filled (a seam "dot")

// length of the run of holes through p along `along` (each a hole across it), counted up to kMaxRun + 1
int run(ivec2 p, ivec2 along, bool acrossX)
{
  int n = 1;
  for (int s = -1; s <= 1; s += 2) {
    for (int k = 1; k <= kMaxRun; k++) {
      ivec2 q = p + along * (s * k);
      if (acrossX ? holeX(q) : holeY(q)) n++; else break;
    }
  }
  return n;
}

void main()
{
  ivec2 sz = textureSize(srcTex, 0);
  g_max = sz - 1;
  ivec2 p = clamp(ivec2(texCoords * vec2(sz)), ivec2(0), g_max);
  bool hx = holeX(p), hy = holeY(p);
  if (!hx && !hy) { fragColor = col(p); return; }
  hx = hx && run(p, ivec2(0, 1), true) <= kMaxRun;    // a hole between left / right; its gap runs vertically
  hy = hy && run(p, ivec2(1, 0), false) <= kMaxRun;   // a hole between below / above; its gap runs horizontally
  if (!hx && !hy) { fragColor = col(p); return; }
  vec4 s = vec4(0.0);
  float n = 0.0;
  if (hx) { s += col(p + ivec2(-1, 0)) + col(p + ivec2(1, 0)); n += 2.0; }
  if (hy) { s += col(p + ivec2(0, -1)) + col(p + ivec2(0, 1)); n += 2.0; }
  fragColor = s / n;
}
