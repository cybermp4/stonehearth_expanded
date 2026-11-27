// Stonehearth Expanded render scale: edge-adaptive upscale of the anti-aliased low-resolution image to the output size.
// Written for this project from the published description of the technique (edge-aligned, Lanczos-like kernel
// over a 12-texel footprint, stretched along edges, de-ringed by the 2x2 neighbourhood) - no third-party code.
//
// Per output pixel:
//   1. find the 4x4 input neighbourhood around the sample position, without its 4 corners (12 texels);
//   2. luma gradients at the 4 centre texels give the edge normal (bilinear-weighted sum), how strong the edge is
//      compared with the local contrast, and how consistent the 4 gradients are (a straight edge vs a corner/noise);
//   3. each texel gets the weight w(s) = (1 - s/4)^2 * (1 - k*s) * exp(-s/2) of its squared distance s in an
//      edge-aligned frame that is stretched along the edge (up to 2x for clean edges). k = 1 is close to Lanczos-2,
//      smaller k (weak edges, flat areas) removes the negative lobe so noise is not sharpened into ringing;
//   4. the result is clamped to the min/max of the 4 centre texels (no halos).
[[FX]]

sampler2D srcTex = sampler_state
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

uniform sampler2D srcTex;
uniform vec4 frameBufSize;        // output (current render target) size: w, h, 1/w, 1/h

in vec2 texCoords;
out vec4 fragColor;

ivec2 g_max;

vec3 tap(ivec2 p) { return texelFetch(srcTex, clamp(p, ivec2(0), g_max), 0).rgb; }
float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void addTap(inout vec3 acc, inout float wsum, vec3 c, vec2 d, vec2 nrm, float stretch, float k)
{
  // edge frame: x across the edge (along the gradient), y along the edge (compressed -> wider kernel there)
  vec2 e = vec2(dot(d, nrm), dot(d, vec2(-nrm.y, nrm.x)) / stretch);
  float s = min(dot(e, e), 4.0);
  float b = 1.0 - 0.25 * s;
  float w = b * b * (1.0 - k * s) * exp(-0.5 * s);
  acc += c * w;
  wsum += w;
}

void main()
{
  ivec2 inSize = textureSize(srcTex, 0);
  g_max = inSize - ivec2(1);
  // sample position in input texel space (texel centres on integers)
  vec2 p = texCoords * vec2(inSize) - 0.5;
  vec2 fp = floor(p);
  vec2 f = p - fp;
  ivec2 o = ivec2(fp);

  //        b c            row -1
  //      e f g h          row  0
  //      i j k l          row  1
  //        n o            row  2
  vec3 b = tap(o + ivec2(0, -1)), c = tap(o + ivec2(1, -1));
  vec3 e = tap(o + ivec2(-1, 0)), F = tap(o), g = tap(o + ivec2(1, 0)), h = tap(o + ivec2(2, 0));
  vec3 i = tap(o + ivec2(-1, 1)), j = tap(o + ivec2(0, 1)), k = tap(o + ivec2(1, 1)), l = tap(o + ivec2(2, 1));
  vec3 n = tap(o + ivec2(0, 2)), oo = tap(o + ivec2(1, 2));

  float lb = luma(b), lc = luma(c), le = luma(e), lf = luma(F), lg = luma(g), lh = luma(h);
  float li = luma(i), lj = luma(j), lk = luma(k), ll = luma(l), ln = luma(n), lo = luma(oo);

  // central-difference gradients at the 4 centre texels f, g, j, k
  vec2 gf = vec2(lg - le, lj - lb);
  vec2 gg = vec2(lh - lf, lk - lc);
  vec2 gj = vec2(lk - li, ln - lf);
  vec2 gk = vec2(ll - lj, lo - lg);
  // bilinear weights of the 4 centre texels at the sample position
  float wf = (1.0 - f.x) * (1.0 - f.y), wg = f.x * (1.0 - f.y), wj = (1.0 - f.x) * f.y, wk = f.x * f.y;
  vec2 grad = gf * wf + gg * wg + gj * wj + gk * wk;
  float gsum = length(gf) * wf + length(gg) * wg + length(gj) * wj + length(gk) * wk;

  float lmin = min(min(lf, lg), min(lj, lk)), lmax = max(max(lf, lg), max(lj, lk));
  float lminW = min(lmin, min(min(lb, lc), min(min(le, lh), min(min(li, ll), min(ln, lo)))));
  float lmaxW = max(lmax, max(max(lb, lc), max(max(le, lh), max(max(li, ll), max(ln, lo)))));
  float contrast = lmaxW - lminW;

  float glen = length(grad);
  // edge strength relative to the local contrast, faded out in near-flat areas (noise, smooth gradients)
  float strength = clamp(glen / (contrast + 1e-4), 0.0, 1.0) * clamp(contrast * 8.0, 0.0, 1.0);
  // straight edge: the 4 gradients agree; corner / single-pixel detail / noise: they cancel out
  float consistency = clamp(glen / (gsum + 1e-5), 0.0, 1.0);
  float edge = strength * consistency;

  vec2 nrm = glen > 1e-5 ? grad / glen : vec2(1.0, 0.0);
  float stretch = 1.0 + edge;                 // 1 (isotropic) .. 2 (long clean edge)
  float kk = mix(0.35, 1.0, edge);            // negative lobe only where there is a real edge

  vec3 acc = vec3(0.0);
  float wsum = 0.0;
  // offsets from the sample position p to each texel centre
  addTap(acc, wsum, b, vec2(0.0, -1.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, c, vec2(1.0, -1.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, e, vec2(-1.0, 0.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, F, vec2(0.0, 0.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, g, vec2(1.0, 0.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, h, vec2(2.0, 0.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, i, vec2(-1.0, 1.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, j, vec2(0.0, 1.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, k, vec2(1.0, 1.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, l, vec2(2.0, 1.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, n, vec2(0.0, 2.0) - f, nrm, stretch, kk);
  addTap(acc, wsum, oo, vec2(1.0, 2.0) - f, nrm, stretch, kk);

  vec3 col = acc / max(wsum, 1e-4);
  // de-ring: stay inside the range of the 4 nearest input texels
  vec3 cmin = min(min(F, g), min(j, k)), cmax = max(max(F, g), max(j, k));
  col = clamp(col, cmin, cmax);
  // alpha: passed through from the nearest texel, like the stock full-screen copy does
  float a = texelFetch(srcTex, clamp(ivec2(floor(p + 0.5)), ivec2(0), g_max), 0).a;
  fragColor = vec4(col, a);
}
