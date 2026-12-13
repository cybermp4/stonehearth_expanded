// Stonehearth Expanded distance fog as one screen pass (hook\src\gfx.h, features.ini gfx_fog_screen). Written for this
// project. The game's Fog stage draws every distant opaque object a second time with voxel/fog.shader to blend the sky
// colour over it. Here one full-screen pass does the same per pixel: the view depth comes from the G-buffer (written
// by the attribute pass: -viewPos.z, 0 where nothing was drawn), the fog amount from the game's own calcFogFac
// (utilityLib/fog.glsl, so a mod that changes that file changes this pass too), the colour from the same SkyTemp
// sample, and the result is blended with the same state (states/voxel/blend.state). Pixels nearer than
// farPlane / sqrt 2 get fog 0 and are left untouched (discarded), as are the pixels where nothing was drawn.
[[FX]]

sampler2D depths = sampler_state
{
  Address = Clamp;
  Filter = None;
};

sampler2D skySampler = sampler_state
{
  Address = Clamp;
  Filter = Trilinear;
};

[[VS]]
#version 130
// own copy of the full-screen vertex shader: ACE replaces shaders/fsquad_vs.glsl with a GLSL 4.1-only version
uniform mat4 projMat;
in vec3 vertPos;

void main()
{
  gl_Position = projMat * vec4(vertPos, 1.0);
}

[[FS]]
#version 130
#include "shaders/utilityLib/fog.glsl"

uniform sampler2D depths;
uniform sampler2D skySampler;
uniform vec4 frameBufSize;
uniform float farPlane;

out vec4 fragColor;

void main()
{
  float d = texelFetch(depths, ivec2(gl_FragCoord.xy), 0).r;
  if (d <= 0.0 || farPlane <= 0.0) discard;
  float fogFac = calcFogFac(d, farPlane);
  if (fogFac <= 0.0) discard;
  vec3 fogColor = texture(skySampler, gl_FragCoord.xy * frameBufSize.zw).rgb;
  fragColor = vec4(fogColor, fogFac);
}
