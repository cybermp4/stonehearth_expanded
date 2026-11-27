// Stonehearth Expanded enhanced ambient occlusion, step 2: 4x4 depth-aware blur of ssao.shader's output (exactly one period of its
// 4x4 rotation pattern) and the result applied to the light buffer as a MULTIPLY (states/voxel/mult.state):
// light *= 1 - strength * ao. The stock pass subtracts instead, which crushes already dark areas to black.
// Written for this project. Strength = shexpAo.z (the settings slider's step, set by the pipeline).
[[FX]]

float4 shexpAo = { 12.0, 0.9, 0.65, 0.0 };

sampler2D depthBuffer = sampler_state
{
  Address = Clamp;
  Filter = None;
};

sampler2D ssaoImage = sampler_state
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

uniform sampler2D depthBuffer;
uniform sampler2D ssaoImage;
uniform vec4 shexpAo;

in vec2 texCoords;
out vec4 fragColor;

void main()
{
  float kStrength = clamp(shexpAo.z, 0.0, 1.0);
  ivec2 size = textureSize(ssaoImage, 0);
  ivec2 mx = size - ivec2(1);
  ivec2 p = clamp(ivec2(texCoords * vec2(size)), ivec2(0), mx);
  float dc = texelFetch(depthBuffer, p, 0).r;
  if (dc <= 0.0) {
    fragColor = vec4(1.0);
    return;
  }
  float k = 1.0 / (0.02 * dc + 0.15);       // depth tolerance grows with distance
  float sum = 0.0, wsum = 0.0;
  for (int y = -2; y <= 1; y++) {
    for (int x = -2; x <= 1; x++) {
      ivec2 q = clamp(p + ivec2(x, y), ivec2(0), mx);
      float d = texelFetch(depthBuffer, q, 0).r;
      float dd = (d - dc) * k;
      float w = d > 0.0 ? 1.0 / (1.0 + dd * dd) : 0.0;
      sum += texelFetch(ssaoImage, q, 0).r * w;
      wsum += w;
    }
  }
  float ao = sum / max(wsum, 1e-4);
  fragColor = vec4(vec3(1.0 - kStrength * ao), 1.0 - kStrength * ao);
}
