// Stonehearth Expanded enhanced ambient occlusion (replaces the stock SSAO pass when the setting is on). Written for this project.
// Same inputs and camera-space conventions as the stock shaders/ssao.shader: G-buffer 0 r = view depth (> 0),
// g = world scale of the drawn model; G-buffer 1 = world normal; positions from camera_transforms.glsl
// (the stock "negated view space", which camProjMat still projects correctly).
//
// Differences to the stock pass: 12 normal-oriented hemisphere samples instead of 8, spread on a golden-angle
// spiral with more samples close to the pixel (contact shadows in voxel corners), a radius of ~1 block, a smooth
// range falloff instead of a hard cut (no dark halos around things in front of far walls), and a 4x4 interleaved
// rotation pattern that the 4x4 depth-aware blur (ao_blur.shader) removes exactly. Output: occlusion 0..1 in .r.
// Quality step (the settings slider) from the pipeline: SetUniform shexpAo = (samples 4..16, radius in blocks,
// strength (used by ao_blur.shader), 0).
[[FX]]

float4 shexpAo = { 12.0, 0.9, 0.65, 0.0 };

sampler2D normalBuffer = sampler_state
{
  Address = Clamp;
  Filter = None;
};

sampler2D depthBuffer = sampler_state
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

#define MAX_SAMPLES 16

// same camera-space reconstruction as utilityLib/camera_transforms.glsl (own copy: no dependency on mod overrides)
vec3 toCameraSpace(mat4 cProjMat, vec2 uv, float depth)
{
  vec4 projInfo = vec4(-2.0 / cProjMat[0][0], -2.0 / cProjMat[1][1],
                       (1.0 - cProjMat[0][2]) / cProjMat[0][0], (1.0 + cProjMat[1][2]) / cProjMat[1][1]);
  return vec3((uv * projInfo.xy + projInfo.zw) * depth, depth);
}

uniform sampler2D normalBuffer;
uniform sampler2D depthBuffer;
uniform vec4 frameBufSize;
uniform mat4 camProjMat;
uniform mat4 camViewMat;
uniform vec4 shexpAo;

in vec2 texCoords;
out vec4 fragColor;

void main()
{
  vec4 attribs = texture(depthBuffer, texCoords);
  float depth = attribs.r;
  if (depth <= 0.0) {               // sky / nothing drawn
    fragColor = vec4(0.0);
    return;
  }
  vec3 origin = toCameraSpace(camProjMat, texCoords, depth);
  vec3 normal = normalize((camViewMat * vec4(-texture(normalBuffer, texCoords).xyz, 0.0)).xyz);

  // ~1 block for terrain and buildings, scaled down for small models like the stock pass (world scale in .g)
  float radius = clamp(shexpAo.y, 0.3, 2.0) * max(attribs.g, 0.05);
  int numSamples = int(clamp(shexpAo.x, 4.0, float(MAX_SAMPLES)));

  // 4x4 interleaved rotation (Bayer order), removed by the 4x4 blur
  ivec2 px = ivec2(gl_FragCoord.xy) & 3;
  int idx = px.x + px.y * 4;
  float bayer = float((idx & 1) * 8 + ((idx >> 1) & 1) * 2 + ((idx >> 2) & 1) * 4 + ((idx >> 3) & 1)) / 16.0;
  float rot = bayer * 6.2831853;

  // tangent frame around the normal
  vec3 up = abs(normal.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
  vec3 t = normalize(cross(up, normal));
  vec3 bt = cross(normal, t);

  float occlusion = 0.0;
  for (int i = 0; i < MAX_SAMPLES; i++) {
    if (i >= numSamples) break;
    float u = (float(i) + 0.5) / float(numSamples);
    float a = float(i) * 2.3999632 + rot;          // golden angle spiral
    float rd = sqrt(u);                            // cosine-weighted hemisphere
    vec3 dir = t * (cos(a) * rd) + bt * (sin(a) * rd) + normal * sqrt(1.0 - u);
    float len = mix(0.15, 1.0, u * u) * radius;    // more samples near the pixel
    vec3 sp = origin + dir * len;

    vec4 clip = camProjMat * vec4(sp, 1.0);
    vec2 uv = (clip.xy / clip.w) * 0.5 + 0.5;
    float sd = texture(depthBuffer, uv).r;
    if (sd <= 0.0) continue;                       // sky behind the sample: open
    // occluded if the stored surface is in front of the sample point (with a small bias against self-shadowing)
    float occ = sd < sp.z - 0.02 * radius ? 1.0 : 0.0;
    // smooth range check: geometry much closer to the camera than the pixel does not darken it
    float range = clamp(radius / max(abs(depth - sd), 1e-4), 0.0, 1.0);
    occlusion += occ * range * range;
  }
  occlusion /= float(numSamples);
  fragColor = vec4(occlusion, 0.0, 0.0, 0.0);
}
