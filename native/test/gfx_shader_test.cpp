// gfx_shader_test.cpp - offline check of the Stonehearth Expanded graphics shaders (patches\smod_new\...\shaders\stonehearth_expanded\*.shader)
// without the game: compiles + links every [[VS]]/[[FS]] pair the way Horde3D does (text sections, #include resolved
// against the patch folder first, then an extracted copy of the stock data/horde folder), times each pass on the GPU
// with GL_TIME_ELAPSED queries at the game's resolution, and (optional) runs the upscaler on a real screenshot.
//
//   gfx_shader_test.exe <patchHordeDir> <stockHordeDir> [W H] [--image in.bmp outPrefix scalePct]
//
// Build: cl /nologo /std:c++17 /EHsc /O2 gfx_shader_test.cpp opengl32.lib user32.lib gdi32.lib
#include <windows.h>
#include <GL/gl.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cmath>
#include <string>
#include <vector>
#include <fstream>
#include <sstream>

#define GL_FRAGMENT_SHADER 0x8B30
#define GL_VERTEX_SHADER 0x8B31
#define GL_COMPILE_STATUS 0x8B81
#define GL_LINK_STATUS 0x8B82
#define GL_INFO_LOG_LENGTH 0x8B84
#define GL_FRAMEBUFFER 0x8D40
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_TIME_ELAPSED 0x88BF
#define GL_QUERY_RESULT 0x8866
#define GL_TEXTURE0 0x84C0
#define GL_RGBA32F 0x8814
#define GL_ARRAY_BUFFER 0x8892
#define GL_STATIC_DRAW 0x88E4
#define GL_CLAMP_TO_EDGE 0x812F
typedef char GLchar; typedef ptrdiff_t GLsizeiptr; typedef uint64_t GLuint64;

#define GLF(ret, name, args) typedef ret (APIENTRY *PFN_##name) args; static PFN_##name name;
GLF(GLuint, glCreateShader, (GLenum)) GLF(void, glShaderSource, (GLuint, GLsizei, const GLchar* const*, const GLint*))
GLF(void, glCompileShader, (GLuint)) GLF(void, glGetShaderiv, (GLuint, GLenum, GLint*))
GLF(void, glGetShaderInfoLog, (GLuint, GLsizei, GLsizei*, GLchar*)) GLF(GLuint, glCreateProgram, (void))
GLF(void, glAttachShader, (GLuint, GLuint)) GLF(void, glLinkProgram, (GLuint)) GLF(void, glGetProgramiv, (GLuint, GLenum, GLint*))
GLF(void, glGetProgramInfoLog, (GLuint, GLsizei, GLsizei*, GLchar*)) GLF(void, glUseProgram, (GLuint))
GLF(GLint, glGetUniformLocation, (GLuint, const GLchar*)) GLF(void, glUniform1i, (GLint, GLint))
GLF(void, glUniform4f, (GLint, GLfloat, GLfloat, GLfloat, GLfloat)) GLF(void, glUniformMatrix4fv, (GLint, GLsizei, GLboolean, const GLfloat*))
GLF(void, glGenFramebuffers, (GLsizei, GLuint*)) GLF(void, glBindFramebuffer, (GLenum, GLuint))
GLF(void, glFramebufferTexture2D, (GLenum, GLenum, GLenum, GLuint, GLint)) GLF(GLenum, glCheckFramebufferStatus, (GLenum))
GLF(void, glGenQueries, (GLsizei, GLuint*)) GLF(void, glBeginQuery, (GLenum, GLuint)) GLF(void, glEndQuery, (GLenum))
GLF(void, glGetQueryObjectui64v, (GLuint, GLenum, GLuint64*)) GLF(void, glActiveTexture, (GLenum))
GLF(void, glBindAttribLocation, (GLuint, GLuint, const GLchar*)) GLF(void, glVertexAttribPointer, (GLuint, GLint, GLenum, GLboolean, GLsizei, const void*))
GLF(void, glEnableVertexAttribArray, (GLuint)) GLF(void, glGenBuffers, (GLsizei, GLuint*)) GLF(void, glBindBuffer, (GLenum, GLuint))
GLF(void, glBufferData, (GLenum, GLsizeiptr, const void*, GLenum))
GLF(void, glUniform1f, (GLint, GLfloat)) GLF(void, glUniform2f, (GLint, GLfloat, GLfloat)) GLF(void, glUniform3f, (GLint, GLfloat, GLfloat, GLfloat))
GLF(void, glDeleteBuffers, (GLsizei, const GLuint*)) GLF(void, glDeleteProgram, (GLuint))

static void* gp(const char* n) { void* p = (void*)wglGetProcAddress(n); if (!p) { printf("missing GL function %s\n", n); exit(2); } return p; }
static void loadGl() {
#define L(n) n = (PFN_##n)gp(#n);
    L(glCreateShader) L(glShaderSource) L(glCompileShader) L(glGetShaderiv) L(glGetShaderInfoLog) L(glCreateProgram)
    L(glAttachShader) L(glLinkProgram) L(glGetProgramiv) L(glGetProgramInfoLog) L(glUseProgram) L(glGetUniformLocation)
    L(glUniform1i) L(glUniform4f) L(glUniformMatrix4fv) L(glGenFramebuffers) L(glBindFramebuffer) L(glFramebufferTexture2D)
    L(glCheckFramebufferStatus) L(glGenQueries) L(glBeginQuery) L(glEndQuery) L(glGetQueryObjectui64v) L(glActiveTexture)
    L(glBindAttribLocation) L(glVertexAttribPointer) L(glEnableVertexAttribArray) L(glGenBuffers) L(glBindBuffer) L(glBufferData)
    L(glUniform1f) L(glUniform2f) L(glUniform3f) L(glDeleteBuffers) L(glDeleteProgram)
#undef L
}

static std::string g_patchDir, g_stockDir;
static bool readFile(const std::string& p, std::string& out) {
    std::ifstream f(p, std::ios::binary); if (!f) return false; std::stringstream ss; ss << f.rdbuf(); out = ss.str(); return true;
}
static std::string resolveIncludes(const std::string& src, int depth = 0) {
    std::string out; std::istringstream in(src); std::string line;
    while (std::getline(in, line)) {
        size_t p = line.find("#include");
        if (p != std::string::npos && depth < 8) {
            size_t a = line.find('"', p), b = line.find('"', a + 1);
            std::string rel = line.substr(a + 1, b - a - 1), body;
            if (!readFile(g_patchDir + "\\" + rel, body) && !readFile(g_stockDir + "\\" + rel, body)) { printf("  include not found: %s\n", rel.c_str()); exit(3); }
            out += resolveIncludes(body, depth + 1) + "\n";
        } else out += line + "\n";
    }
    return out;
}
static std::string section(const std::string& s, const char* tag) {
    size_t a = s.find(tag); if (a == std::string::npos) return "";
    a += strlen(tag); size_t b = s.find("[[", a); return s.substr(a, b == std::string::npos ? std::string::npos : b - a);
}
static GLuint compile(GLenum type, const std::string& src, const char* what) {
    GLuint sh = glCreateShader(type); const char* p = src.c_str(); glShaderSource(sh, 1, &p, nullptr); glCompileShader(sh);
    GLint ok = 0, len = 0; glGetShaderiv(sh, GL_COMPILE_STATUS, &ok); glGetShaderiv(sh, GL_INFO_LOG_LENGTH, &len);
    if (len > 1) { std::string log(len, 0); glGetShaderInfoLog(sh, len, nullptr, &log[0]); printf("  %s log:\n%s\n", what, log.c_str()); }
    if (!ok) { printf("  %s: COMPILE FAILED\n", what); exit(4); }
    return sh;
}
static GLuint loadShader(const char* rel) {
    std::string txt;
    if (!readFile(g_patchDir + "\\" + rel, txt) && !readFile(g_stockDir + "\\" + rel, txt)) { printf("shader not found: %s\n", rel); exit(3); }
    // Horde3D: the text of each section, with includes; a section that does not start with #version gets none
    std::string vs = resolveIncludes(section(txt, "[[VS]]")), fs = resolveIncludes(section(txt, "[[FS]]"));
    auto trimLead = [](std::string s) { size_t i = s.find_first_not_of(" \r\n\t"); return i == std::string::npos ? s : s.substr(i); };
    vs = trimLead(vs); fs = trimLead(fs);
    GLuint prog = glCreateProgram();
    glAttachShader(prog, compile(GL_VERTEX_SHADER, vs, "VS"));
    glAttachShader(prog, compile(GL_FRAGMENT_SHADER, fs, "FS"));
    glBindAttribLocation(prog, 0, "vertPos");
    glLinkProgram(prog);
    GLint ok = 0, len = 0; glGetProgramiv(prog, GL_LINK_STATUS, &ok); glGetProgramiv(prog, GL_INFO_LOG_LENGTH, &len);
    if (len > 1) { std::string log(len, 0); glGetProgramInfoLog(prog, len, nullptr, &log[0]); printf("  link log:\n%s\n", log.c_str()); }
    if (!ok) { printf("%s: LINK FAILED\n", rel); exit(5); }
    printf("%s: compiled + linked OK\n", rel);
    return prog;
}

struct Tex { GLuint id; int w, h; };
static Tex makeTex(int w, int h, GLenum ifmt, GLenum type, const void* data) {
    Tex t{0, w, h}; glGenTextures(1, &t.id); glBindTexture(GL_TEXTURE_2D, t.id);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, ifmt, w, h, 0, GL_RGBA, type, data);
    return t;
}
static GLuint g_fbo, g_vbo;
static void target(const Tex& t) {
    glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t.id, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) { printf("FBO incomplete\n"); exit(6); }
    glViewport(0, 0, t.w, t.h);
}
static void bindTex(GLuint prog, const char* name, int unit, const Tex& t) {
    glActiveTexture(GL_TEXTURE0 + unit); glBindTexture(GL_TEXTURE_2D, t.id);
    GLint loc = glGetUniformLocation(prog, name); if (loc >= 0) glUniform1i(loc, unit);
}
static void setCommon(GLuint prog, int w, int h) {
    float ortho[16] = { 2,0,0,0, 0,2,0,0, 0,0,-1,0, -1,-1,0,1 };   // (0..1) -> clip, like Horde's full-screen quad
    GLint l = glGetUniformLocation(prog, "projMat"); if (l >= 0) glUniformMatrix4fv(l, 1, GL_FALSE, ortho);
    l = glGetUniformLocation(prog, "frameBufSize"); if (l >= 0) glUniform4f(l, (float)w, (float)h, 1.0f / w, 1.0f / h);
}
static void quad() { glDrawArrays(GL_TRIANGLES, 0, 6); }
static double timePass(GLuint q, int reps, void (*fn)()) {
    fn(); glFinish();                                   // warm-up
    double best = 1e30;
    for (int r = 0; r < reps; r++) {
        glBeginQuery(GL_TIME_ELAPSED, q); fn(); glEndQuery(GL_TIME_ELAPSED);
        GLuint64 ns = 0; glGetQueryObjectui64v(q, GL_QUERY_RESULT, &ns);
        if (ns / 1e6 < best) best = ns / 1e6;
    }
    return best;
}

// --- scene for timing: a blocky voxel-like G-buffer (steps, boxes), perspective camera ---
static float g_proj[16], g_view[16];
static GLuint pEasu, pSsao, pAoBlur, pStockSsao, pStockBlur, pCopy;
static Tex tLow, tOut, tOut2, tG0, tG1, tAo, tLight;
static void runEasu() { target(tOut); glUseProgram(pEasu); setCommon(pEasu, tOut.w, tOut.h); bindTex(pEasu, "srcTex", 0, tLow); quad(); }
static void runCopy() { target(tOut); glUseProgram(pCopy); setCommon(pCopy, tOut.w, tOut.h); bindTex(pCopy, "buf0", 0, tLow); quad(); }
static void ssaoUniforms(GLuint p, int w, int h) {
    setCommon(p, w, h);
    GLint l = glGetUniformLocation(p, "camProjMat"); if (l >= 0) glUniformMatrix4fv(l, 1, GL_FALSE, g_proj);
    l = glGetUniformLocation(p, "camViewMat"); if (l >= 0) glUniformMatrix4fv(l, 1, GL_FALSE, g_view);
}
static float g_aoStep[4] = { 12.0f, 0.9f, 0.65f, 0.0f };   // shexpAo of the step being timed (gfx.h kAoSteps)
static void aoParams(GLuint p) { GLint l = glGetUniformLocation(p, "shexpAo"); if (l >= 0) glUniform4f(l, g_aoStep[0], g_aoStep[1], g_aoStep[2], g_aoStep[3]); }
static void runSsao() { target(tAo); glUseProgram(pSsao); ssaoUniforms(pSsao, tAo.w, tAo.h); aoParams(pSsao); bindTex(pSsao, "depthBuffer", 0, tG0); bindTex(pSsao, "normalBuffer", 1, tG1); quad(); }
static void runAoBlur() { target(tLight); glUseProgram(pAoBlur); setCommon(pAoBlur, tLight.w, tLight.h); aoParams(pAoBlur); bindTex(pAoBlur, "depthBuffer", 0, tG0); bindTex(pAoBlur, "ssaoImage", 1, tAo); quad(); }
static Tex tRand, tKernel;
static void runStockSsao() { target(tAo); glUseProgram(pStockSsao); ssaoUniforms(pStockSsao, tAo.w, tAo.h); bindTex(pStockSsao, "depthBuffer", 0, tG0);
                             bindTex(pStockSsao, "normalBuffer", 1, tG1); bindTex(pStockSsao, "randomVectorLookup", 2, tRand); bindTex(pStockSsao, "sampleVectorLookup", 3, tKernel); quad(); }
static void runStockBlur() { target(tLight); glUseProgram(pStockBlur); setCommon(pStockBlur, tLight.w, tLight.h); bindTex(pStockBlur, "depthBuffer", 0, tG0); bindTex(pStockBlur, "ssaoImage", 1, tAo); quad(); }

// fallback-renderer seam fill (shaders\stonehearth_expanded\seamfill): colour + depth of the fallback pipeline's 3D image
static GLuint pSeam;
static Tex tSeamCol, tSeamDep, tSeamOut;
static void runSeam() { target(tSeamOut); glUseProgram(pSeam); setCommon(pSeam, tSeamOut.w, tSeamOut.h); bindTex(pSeam, "srcTex", 0, tSeamCol);
                        bindTex(pSeam, "depthTex", 1, tSeamDep); quad(); }

static bool loadBmp(const char* path, std::vector<uint8_t>& rgba, int& w, int& h) {
    std::string d; if (!readFile(path, d) || d.size() < 54 || d[0] != 'B') return false;
    uint32_t off = *(uint32_t*)&d[10]; w = *(int32_t*)&d[18]; h = *(int32_t*)&d[22]; int bpp = *(uint16_t*)&d[28];
    bool flip = h > 0; h = abs(h); int bytes = bpp / 8; int stride = (w * bytes + 3) & ~3;
    rgba.assign((size_t)w * h * 4, 255);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        const uint8_t* s = (const uint8_t*)&d[off + (size_t)(flip ? y : h - 1 - y) * stride + x * bytes];   // GL rows: bottom first
        uint8_t* o = &rgba[((size_t)y * w + x) * 4]; o[0] = s[2]; o[1] = s[1]; o[2] = s[0];
    }
    return true;
}
static void saveBmp(const char* path, const Tex& t) {
    std::vector<uint8_t> px((size_t)t.w * t.h * 4);
    glBindTexture(GL_TEXTURE_2D, t.id); glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA, GL_UNSIGNED_BYTE, px.data());
    int stride = (t.w * 3 + 3) & ~3; uint32_t size = 54 + stride * t.h;
    std::vector<uint8_t> f(size, 0); f[0] = 'B'; f[1] = 'M'; *(uint32_t*)&f[2] = size; *(uint32_t*)&f[10] = 54; *(uint32_t*)&f[14] = 40;
    *(int32_t*)&f[18] = t.w; *(int32_t*)&f[22] = t.h; *(uint16_t*)&f[26] = 1; *(uint16_t*)&f[28] = 24;
    for (int y = 0; y < t.h; y++) for (int x = 0; x < t.w; x++) {
        uint8_t* o = &f[54 + (size_t)y * stride + x * 3]; const uint8_t* s = &px[((size_t)y * t.w + x) * 4]; o[0] = s[2]; o[1] = s[1]; o[2] = s[0];
    }
    FILE* fp = fopen(path, "wb"); fwrite(f.data(), 1, f.size(), fp); fclose(fp);
    printf("wrote %s (%dx%d)\n", path, t.w, t.h);
}

int main(int argc, char** argv) {
    if (argc < 3) { printf("usage: gfx_shader_test <patchHordeDir> <stockHordeDir> [W H] [--image in.bmp outPrefix scalePct]\n"); return 1; }
    g_patchDir = argv[1]; g_stockDir = argv[2];
    int W = argc > 4 ? atoi(argv[3]) : 2560, H = argc > 4 ? atoi(argv[4]) : 1441;
    const char* img = nullptr; const char* outPrefix = nullptr; int imgScale = 75;
    for (int i = 3; i < argc; i++) if (!strcmp(argv[i], "--image") && i + 3 < argc) { img = argv[i + 1]; outPrefix = argv[i + 2]; imgScale = atoi(argv[i + 3]); }

    WNDCLASSA wc{}; wc.lpfnWndProc = DefWindowProcA; wc.hInstance = GetModuleHandle(nullptr); wc.lpszClassName = "gfxtest"; RegisterClassA(&wc);
    HWND hwnd = CreateWindowA("gfxtest", "gfxtest", WS_OVERLAPPEDWINDOW, 0, 0, 64, 64, nullptr, nullptr, wc.hInstance, nullptr);
    HDC dc = GetDC(hwnd);
    PIXELFORMATDESCRIPTOR pfd{ sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 32 };
    SetPixelFormat(dc, ChoosePixelFormat(dc, &pfd), &pfd);
    HGLRC rc = wglCreateContext(dc); wglMakeCurrent(dc, rc);
    printf("GL: %s | %s | %s\n", glGetString(GL_VENDOR), glGetString(GL_RENDERER), glGetString(GL_VERSION));
    loadGl();

    pEasu = loadShader("shaders\\stonehearth_expanded\\easu.shader");
    pSsao = loadShader("shaders\\stonehearth_expanded\\ssao.shader");
    pAoBlur = loadShader("shaders\\stonehearth_expanded\\ao_blur.shader");
    pSeam = loadShader("shaders\\stonehearth_expanded\\seamfill.shader");
    pStockSsao = loadShader("shaders\\ssao.shader");
    pStockBlur = loadShader("shaders\\blur\\blur_radial.shader");
    pCopy = loadShader("shaders\\fullscreen_quad.shader");

    float verts[] = { 0,0,0, 1,0,0, 1,1,0, 0,0,0, 1,1,0, 0,1,0 };
    glGenBuffers(1, &g_vbo); glBindBuffer(GL_ARRAY_BUFFER, g_vbo); glBufferData(GL_ARRAY_BUFFER, sizeof(verts), verts, GL_STATIC_DRAW);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, nullptr); glEnableVertexAttribArray(0);
    glGenFramebuffers(1, &g_fbo);
    glDisable(GL_DEPTH_TEST); glDisable(GL_BLEND); glDisable(GL_CULL_FACE);
    GLuint q; glGenQueries(1, &q);

    // timing inputs: noise-ish colour image at 75 %, and a voxel G-buffer at full size
    int lw = W * 3 / 4, lh = H * 3 / 4;
    std::vector<uint8_t> col((size_t)lw * lh * 4);
    for (int y = 0; y < lh; y++) for (int x = 0; x < lw; x++) { uint8_t* o = &col[((size_t)y * lw + x) * 4];
        o[0] = (uint8_t)((x / 7 + y / 5) * 37); o[1] = (uint8_t)(((x * y) >> 6) & 255); o[2] = (uint8_t)((x ^ y) & 255); o[3] = 255; }
    tLow = makeTex(lw, lh, GL_RGBA8, GL_UNSIGNED_BYTE, col.data());
    tOut = makeTex(W, H, GL_RGBA8, GL_UNSIGNED_BYTE, nullptr);
    tOut2 = makeTex(W, H, GL_RGBA8, GL_UNSIGNED_BYTE, nullptr);
    // perspective camera looking down at 45 deg onto a terraced voxel landscape (depth = view distance, normal = world)
    float fov = 0.6f, asp = (float)W / H, n = 1.0f, fz = 1000.0f, t = tanf(fov / 2);
    memset(g_proj, 0, sizeof(g_proj)); g_proj[0] = 1 / (asp * t); g_proj[5] = 1 / t; g_proj[10] = -(fz + n) / (fz - n); g_proj[11] = -1; g_proj[14] = -2 * fz * n / (fz - n);
    memset(g_view, 0, sizeof(g_view)); g_view[0] = g_view[5] = g_view[10] = g_view[15] = 1;   // world = view rotation for the test
    std::vector<float> g0((size_t)W * H * 4), g1((size_t)W * H * 4);
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        float u = (x + 0.5f) / W, v = (y + 0.5f) / H;
        float terrace = floorf((u * 9.0f + sinf(v * 7.0f)) ) * 1.0f + floorf(v * 6.0f) * 1.0f;
        float d = 40.0f + 30.0f * (1.0f - v) + terrace;
        float* o0 = &g0[((size_t)y * W + x) * 4]; o0[0] = d; o0[1] = 1.0f; o0[2] = 0; o0[3] = 0;
        float* o1 = &g1[((size_t)y * W + x) * 4]; bool step = fmodf(u * 9.0f + sinf(v * 7.0f), 1.0f) < 0.08f;
        o1[0] = step ? 1.0f : 0.0f; o1[1] = step ? 0.0f : 0.7f; o1[2] = step ? 0.0f : 0.7f; o1[3] = 1;
    }
    tG0 = makeTex(W, H, GL_RGBA32F, GL_FLOAT, g0.data());
    tG1 = makeTex(W, H, GL_RGBA32F, GL_FLOAT, g1.data());
    tAo = makeTex(W, H, GL_RGBA8, GL_UNSIGNED_BYTE, nullptr);
    tLight = makeTex(W, H, GL_RGBA32F, GL_FLOAT, nullptr);
    std::vector<float> rnd(16 * 4), ker(16 * 4);
    for (int i = 0; i < 16; i++) { float a = i * 2.39996f; rnd[i * 4] = cosf(a); rnd[i * 4 + 1] = sinf(a); ker[i * 4] = 0.1f * cosf(a); ker[i * 4 + 1] = 0.1f * sinf(a); ker[i * 4 + 2] = 0.05f + i * 0.03f; }
    tRand = makeTex(4, 4, GL_RGBA32F, GL_FLOAT, rnd.data());
    tKernel = makeTex(1, 16, GL_RGBA32F, GL_FLOAT, ker.data());

    const int reps = 30;
    printf("\nGPU time per pass at %dx%d (best of %d, ms):\n", W, H, reps);
    printf("  stock full-screen copy (75%% -> 100%%, nearest)    %.3f\n", timePass(q, reps, runCopy));
    printf("  SHEXP upscale (75%% -> 100%%)                      %.3f\n", timePass(q, reps, runEasu));
    printf("  stock SSAO (8 samples)                            %.3f\n", timePass(q, reps, runStockSsao));
    printf("  stock SSAO blur                                   %.3f\n", timePass(q, reps, runStockBlur));
    // enhanced AO steps (gfx.h kAoSteps): samples, radius, strength
    const float steps[3][3] = { { 8, 0.8f, 0.5f }, { 12, 0.9f, 0.65f }, { 16, 1.2f, 0.8f } };
    const char* names[3] = { "soft  ", "medium", "strong" };
    for (int s = 0; s < 3; s++) {
        g_aoStep[0] = steps[s][0]; g_aoStep[1] = steps[s][1]; g_aoStep[2] = steps[s][2];
        double a = timePass(q, reps, runSsao), b = timePass(q, reps, runAoBlur);
        printf("  SHEXP AO %s (%2.0f samples) + blur/apply         %.3f + %.3f = %.3f\n", names[s], steps[s][0], a, b, a + b);
    }

    // Seam fill check (fallback renderer, play-test note 9): a terrain-like image - view distance 20..50 blocks with
    // depth steps between 64x48-pixel "blocks", white sky in the top fifth - with one-pixel cracks that show the sky
    // (dotted horizontal and vertical runs of 1-3 pixels, a diagonal run, single pixels), and real details that must
    // stay exactly as they are: a two-pixel sky gap, long one-pixel gaps (sky behind, and farther terrain behind), a thin
    // pole across the horizon, a thin rail, and a fence of one-pixel posts with one-pixel gaps.
    // Every crack pixel must get a terrain colour; no other pixel may change at all.
    {
        const float nearP = 0.1f;
        std::vector<uint8_t> col((size_t)W * H * 4), out((size_t)W * H * 4);
        std::vector<float> dep((size_t)W * H * 4, 0.0f);
        std::vector<uint8_t> crack((size_t)W * H, 0);
        auto put = [&](int x, int y, bool sky) {
            size_t i = (size_t)y * W + x; uint8_t* c = &col[i * 4]; float* d = &dep[i * 4];
            if (sky) { c[0] = c[1] = c[2] = 255; c[3] = 255; d[0] = 1.0f; return; }
            float L = 20.0f + 30.0f * (y / (H * 0.8f)) + (float)((x / 64 + y / 48) % 3) * 1.5f;
            d[0] = 1.0f - nearP / L;
            c[0] = (uint8_t)(40 + (x / 64 % 5) * 20); c[1] = (uint8_t)(120 + (y / 48 % 4) * 15); c[2] = 50; c[3] = 255;
        };
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) put(x, y, y >= H * 4 / 5);   // GL rows: bottom first
        auto crackAt = [&](int x, int y) { if (x > 0 && y > 0 && x < W - 1 && y < H * 4 / 5 - 1) { put(x, y, true); crack[(size_t)y * W + x] = 1; } };
        auto dotted = [](int i) { return i % 7 < i / 7 % 3 + 1; };                         // runs of 1, 2, 3, then 4+ solid
        for (int x = 300; x < 700; x++) if (dotted(x)) crackAt(x, H / 3);                   // dotted horizontal seam
        for (int y = 200; y < 500; y++) if (dotted(y)) crackAt(1000, y);                    // dotted vertical seam
        for (int i = 0; i < 200; i++) crackAt(1500 + i, 300 + i);                           // diagonal run
        for (int y = 7; y < H * 3 / 4; y += 89) for (int x = 13; x < W; x += 97) crackAt(x, y);   // single pixels
        // real details (must not change):
        for (int y = 100; y < 400; y++) { put(1200, y, true); put(1201, y, true); }        // 2-pixel sky gap
        for (int y = 150; y < 400; y++) put(1300, y, true);                                 // long 1-pixel gap, sky behind
        for (int x = 1800; x < 2200; x++) put(x, 700, true);                                // long 1-pixel gap, horizontal
        auto at = [&](int x, int y, float L, uint8_t r, uint8_t g, uint8_t b) {
            size_t i = (size_t)y * W + x; dep[i * 4] = 1.0f - nearP / L; col[i * 4] = r; col[i * 4 + 1] = g; col[i * 4 + 2] = b; col[i * 4 + 3] = 255;
            crack[i] = 0; };   // a detail drawn over an earlier crack pixel replaces it
        for (int y = 150; y < 400; y++) at(1400, y, 20.0f + 30.0f * (y / (H * 0.8f)) + 12.0f, 90, 70, 60);   // long gap, farther terrain behind
        for (int y = 900; y < 1300; y++) at(1600, y, 10.0f, 110, 80, 40);                   // thin pole across the horizon
        for (int x = 2300; x < 2500; x++) at(x, 600, 9.0f, 120, 90, 50);                    // thin rail
        for (int y = 800; y < 860; y++) for (int x = 2300; x < 2340; x += 2) at(x, y, 8.0f, 130, 95, 55);   // fence: posts at x even, 1-px gaps
        // what the game showed (run 20261121_122650): dots at the block corners of a dark cliff face that show pale grass
        // only ~2 % behind it - a dark face x 1700..2099, y 950..1099, dots every 6 px on y = 1000
        auto Lt = [&](int x, int y) { return 20.0f + 30.0f * (y / (H * 0.8f)) + (float)((x / 64 + y / 48) % 3) * 1.5f; };
        for (int y = 950; y < 1100; y++) for (int x = 1700; x < 2100; x++) at(x, y, Lt(x, y), 70, 55, 45);
        for (int x = 1703; x < 2100; x += 6) { at(x, 1000, Lt(x, 1000) * 1.02f, 200, 230, 180); crack[(size_t)1000 * W + x] = 1; }
        // a steeply slanted face (view distance +1 block per pixel along x) with cracks showing terrain 3 blocks behind it
        for (int y = 1110; y < 1140; y++) for (int x = 1700; x < 2100; x++) at(x, y, 30.0f + (x - 1700) * 1.0f, 75, 60, 50);
        for (int x = 1705; x < 2100; x += 9) { at(x, 1125, 30.0f + (x - 1700) * 1.0f + 3.0f, 190, 220, 170); crack[(size_t)1125 * W + x] = 1; }
        // inside corners (a V in depth: the corner line is the farthest, ~0.5 % behind its neighbours) - must stay: two differently shaded faces, and two
        // faces of one colour
        for (int y = 950; y < 1100; y++) for (int x = 200; x < 500; x++) {
            int off = (x - 200) - (y - 950); float L = 40.0f - 0.2f * (float)(abs(off) < 150 ? abs(off) : 150);
            if (off <= 0) at(x, y, L, 150, 120, 90); else at(x, y, L, 180, 200, 150);
        }
        for (int y = 950; y < 1100; y++) for (int x = 600; x < 900; x++) {
            int off = (x - 600) - (y - 950); at(x, y, 40.0f - 0.2f * (float)(abs(off) < 150 ? abs(off) : 150), 120, 140, 90);
        }
        // LIT TWICE (in game 315 of 494 dots: the surrounding colour x ~2 in every channel, at the surface's own depth):
        // must stay - they lie on the face, and gfx_light_once fixes them at the source (each light adds once). A flat
        // face x 2150..2499, y 950..1099; dots every 7 px - x2 with green saturating (y 1020), exactly x2 (y 1050)
        for (int y = 950; y < 1100; y++) for (int x = 2150; x < 2500; x++) at(x, y, Lt(x, y), 90, 130, 60);
        for (int y = 1000; y < 1100; y++) for (int x = 2150; x < 2500; x++) if (y >= 1040 && y < 1060) at(x, y, Lt(x, y), 60, 80, 40);
        for (int x = 2153; x < 2500; x += 7) { at(x, 1020, Lt(x, 1020), 180, 255, 120); }
        for (int x = 2155; x < 2500; x += 7) { at(x, 1050, Lt(x, 1050), 120, 160, 80); }
        // ... and more same-depth 1-pixel details that must stay: a white eye on skin, a voxel x1.3 lighter in the same hue,
        // a blue gem on grey
        for (int y = 1075; y < 1095; y++) for (int x = 2150; x < 2500; x++) at(x, y, Lt(x, y), 200, 150, 110);
        for (int x = 2158; x < 2500; x += 11) at(x, 1080, Lt(x, 1080), 255, 255, 255);
        for (int x = 2161; x < 2500; x += 11) at(x, 1090, Lt(x, 1090), 117, 169, 78);   // x1.3 of the green face colour
        for (int x = 2161; x < 2500; x += 11) { at(x - 1, 1065, Lt(x - 1, 1065), 90, 130, 60); at(x + 1, 1065, Lt(x + 1, 1065), 90, 130, 60); }
        for (int x = 2161; x < 2500; x += 11) at(x, 1065, Lt(x, 1065), 117, 169, 78);   // the same, on the green face
        for (int y = 1095; y < 1100; y++) for (int x = 2150; x < 2500; x++) at(x, y, Lt(x, y), 110, 110, 110);
        for (int x = 2155; x < 2500; x += 13) at(x, 1097, Lt(x, 1097), 150, 190, 255);   // bright, but another hue
        // bright 1-pixel sparks ON / in front of a surface (a lantern glint): must stay
        for (int i = 0; i < 40; i++) { int x = 120 + i * 37, y = 650 + (i % 5) * 7; at(x, y, Lt(x, y) * 0.98f, 255, 240, 150); }
        tSeamCol = makeTex(W, H, GL_RGBA8, GL_UNSIGNED_BYTE, col.data());
        tSeamDep = makeTex(W, H, GL_RGBA32F, GL_FLOAT, dep.data());
        tSeamOut = makeTex(W, H, GL_RGBA8, GL_UNSIGNED_BYTE, nullptr);
        runSeam(); glFinish();
        glBindTexture(GL_TEXTURE_2D, tSeamOut.id); glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA, GL_UNSIGNED_BYTE, out.data());
        long cracks = 0, filled = 0, changed = 0;
        for (size_t i = 0; i < (size_t)W * H; i++) {
            const uint8_t* a = &col[i * 4]; const uint8_t* b = &out[i * 4];
            if (crack[i]) {                                   // the bright dot is gone: luma down by 30+ levels
                cracks++;
                int la = (a[0] * 299 + a[1] * 587 + a[2] * 114) / 1000, lb = (b[0] * 299 + b[1] * 587 + b[2] * 114) / 1000;
                if (lb < la - 30) filled++;
            }
            else if (memcmp(a, b, 4) != 0) {
                if (changed++ < 8) printf("    changed: (%d, %d) %d,%d,%d -> %d,%d,%d\n", (int)(i % W), (int)(i / W), a[0], a[1], a[2], b[0], b[1], b[2]);
            }
        }
        bool gapKept = true;
        for (int y = 100; y < 400; y++) for (int x = 1200; x <= 1201; x++) { const uint8_t* b = &out[((size_t)y * W + x) * 4]; if (b[0] != 255 || b[1] != 255 || b[2] != 255) gapKept = false; }
        double ms = timePass(q, reps, runSeam);
        bool ok = filled == cracks && changed == 0 && gapKept;
        printf("  SHEXP seam fill (fallback renderer)                %.3f\n", ms);
        printf("  seam fill check: %ld of %ld crack pixels filled; %ld other pixels changed (pole, rail, fence, long and 2-pixel gaps\n"
               "    included; must be 0), 2-pixel gap kept %s  %s\n", filled, cracks, changed, gapKept ? "yes" : "NO", ok ? "OK" : "FAIL");
        glDeleteTextures(1, &tSeamCol.id); glDeleteTextures(1, &tSeamDep.id); glDeleteTextures(1, &tSeamOut.id);
        if (!ok) { printf("SEAM FILL CHECK FAILED\n"); return 9; }
    }

    // gfx_light_once model (play-test note 9): the fallback pipeline's forward lighting as the engine does it -
    // a depth pre-pass (LOD 0), then per light (sun + moon) drawGeometry 0x12935D0 = a LOD 0 pass and then a LOD 1 pass
    // (0x1294070), each fragment = albedo x light x its LOD weight (as the voxel forward light shader does; the
    // two weights add up to 1 across the blend band), added (BlendMode Add, depth LessEqual, no depth write). T-junction
    // doubles = thin slivers of the same surface at the same depth, in both LOD meshes.
    //   STOCK     no stencil, slivers drawn          (the game today: doubled pixels)
    //   EXPECTED  no stencil, slivers not drawn      (what "each light adds once" must give)
    //   PER_LOD   stencil Equal 0 / Keep,Keep,Incr, cleared before every LOD pass of every light (the fix)
    //   PER_LIGHT the same, cleared only before every light (6287e04: the LOD 1 band goes dark - round 4)
    // Pass: PER_LOD == EXPECTED byte for byte; STOCK differs only on sliver pixels (brighter); PER_LIGHT shows the bug.
    {
        const int LW = 512, LH = 128;
        GLuint tCol = 0, tDs = 0;
        glGenTextures(1, &tCol); glBindTexture(GL_TEXTURE_2D, tCol);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, LW, LH, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        glGenTextures(1, &tDs); glBindTexture(GL_TEXTURE_2D, tDs);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D, 0, 0x88F0 /* GL_DEPTH24_STENCIL8 */, LW, LH, 0, 0x84F9 /* GL_DEPTH_STENCIL */, 0x84FA /* GL_UNSIGNED_INT_24_8 */, nullptr);
        glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tCol, 0);
        glFramebufferTexture2D(GL_FRAMEBUFFER, 0x821A /* GL_DEPTH_STENCIL_ATTACHMENT */, GL_TEXTURE_2D, tDs, 0);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) { printf("light once: FBO incomplete\n"); return 10; }
        GLint sbits = 0; glGetIntegerv(GL_STENCIL_BITS, &sbits);
        glViewport(0, 0, LW, LH);
        const char* vs = "#version 130\nin vec3 vertPos;\nvoid main() { gl_Position = vec4(vertPos, 1.0); }\n";
        const char* fs =
            "#version 130\nuniform vec3 albedo; uniform vec3 lightCol; uniform float lod; uniform vec2 band;\nout vec4 fragColor;\n"
            "void main() {\n"
            "  float g = clamp((gl_FragCoord.x - band.x) / (band.y - band.x), 0.0, 1.0);   // 0 near (left) .. 1 far (right)\n"
            "  float f = abs((1.0 - lod) - g);                                                 // LOD 0: 1 - g, LOD 1: g\n"
            "  fragColor = vec4(albedo * lightCol * f, 1.0);\n}\n";
        GLuint pl = glCreateProgram();
        glAttachShader(pl, compile(GL_VERTEX_SHADER, vs, "light once VS")); glAttachShader(pl, compile(GL_FRAGMENT_SHADER, fs, "light once FS"));
        glBindAttribLocation(pl, 0, "vertPos"); glLinkProgram(pl);
        GLint linked = 0; glGetProgramiv(pl, GL_LINK_STATUS, &linked); if (!linked) { printf("light once: link failed\n"); return 10; }
        GLuint vb = 0; glGenBuffers(1, &vb);
        struct R { int x0, y0, x1, y1; float z; int obj; bool sliver; int lod; };   // pixel rect [x0,x1) x [y0,y1)
        std::vector<R> rs;
        for (int lod = 0; lod < 2; lod++) {
            int off = lod ? 17 : 0;                                                 // LOD 1 has its doubles elsewhere
            for (int x = 9 + off; x < LW - 2; x += 37) rs.push_back({ x, 0, x + (x % 2 ? 1 : 2), 80, 0.5f, 0, true, lod });   // column doubles (before the face)
            rs.push_back({ 0, 0, LW, 80, 0.5f, 0, false, lod });                     // the ground face (spans both LOD slices)
            for (int y = 5 + off / 4; y < 78; y += 23) rs.push_back({ 0, y, LW, y + 1, 0.5f, 0, true, lod });   // row doubles (after the face)
            rs.push_back({ 200, 30, 300, 120, 0.2f, 1, false, lod });              // a house in front
            for (int x = 211 + off / 2; x < 300; x += 29) rs.push_back({ x, 30, x + 1, 120, 0.2f, 1, true, lod });
        }
        const float alb[2][3] = { { 0.35f, 0.55f, 0.25f }, { 0.60f, 0.30f, 0.20f } };
        const float lights[2][3] = { { 1.00f, 0.95f, 0.85f }, { 0.12f, 0.14f, 0.22f } };   // sun + moon, at once
        auto draw = [&](const R& r) {
            float x0 = 2.0f * r.x0 / LW - 1, x1 = 2.0f * r.x1 / LW - 1, y0 = 2.0f * r.y0 / LH - 1, y1 = 2.0f * r.y1 / LH - 1;
            float v[18] = { x0, y0, r.z, x1, y0, r.z, x1, y1, r.z, x0, y0, r.z, x1, y1, r.z, x0, y1, r.z };
            glBindBuffer(GL_ARRAY_BUFFER, vb); glBufferData(GL_ARRAY_BUFFER, sizeof(v), v, GL_STATIC_DRAW);
            glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, nullptr); glEnableVertexAttribArray(0);
            glUniform3f(glGetUniformLocation(pl, "albedo"), alb[r.obj][0], alb[r.obj][1], alb[r.obj][2]);
            glDrawArrays(GL_TRIANGLES, 0, 6);
        };
        enum { STOCK, EXPECTED, PER_LOD, PER_LIGHT };
        auto render = [&](int mode, std::vector<uint8_t>& out) {
            glUseProgram(pl);
            glUniform2f(glGetUniformLocation(pl, "band"), LW * 0.35f, LW * 0.65f);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE); glDepthMask(GL_TRUE); glStencilMask(0xFFFFFFFFu);
            glClearColor(0, 0, 0, 1); glClearDepth(1.0); glClearStencil(0); glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
            glDisable(GL_BLEND); glDisable(GL_STENCIL_TEST); glEnable(GL_DEPTH_TEST); glDepthFunc(GL_LEQUAL);
            glColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE);                     // depth pre-pass: LOD 0 geometry
            for (const R& r : rs) if (r.lod == 0) draw(r);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE); glDepthMask(GL_FALSE);
            glEnable(GL_BLEND); glBlendFunc(GL_ONE, GL_ONE);
            if (mode == PER_LOD || mode == PER_LIGHT) { glEnable(GL_STENCIL_TEST); glStencilFunc(GL_EQUAL, 0, 0xFFFFFFFFu); glStencilOp(GL_KEEP, GL_KEEP, GL_INCR); }
            for (int l = 0; l < 2; l++) {
                glUniform3f(glGetUniformLocation(pl, "lightCol"), lights[l][0], lights[l][1], lights[l][2]);
                if (mode == PER_LIGHT) glClear(GL_STENCIL_BUFFER_BIT);
                for (int lod = 0; lod < 2; lod++) {
                    if (mode == PER_LOD) glClear(GL_STENCIL_BUFFER_BIT);
                    glUniform1f(glGetUniformLocation(pl, "lod"), (float)lod);
                    for (const R& r : rs) if (r.lod == lod && !(mode == EXPECTED && r.sliver)) draw(r);
                }
            }
            glDisable(GL_STENCIL_TEST); glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDepthMask(GL_TRUE);
            out.resize((size_t)LW * LH * 4); glReadPixels(0, 0, LW, LH, GL_RGBA, GL_UNSIGNED_BYTE, out.data());
        };
        std::vector<uint8_t> stock, expect, perLod, perLight;
        render(STOCK, stock); render(EXPECTED, expect); render(PER_LOD, perLod); render(PER_LIGHT, perLight);
        // the pixels that slivers cover (any LOD) and that are visible (not behind the house)
        std::vector<char> sl((size_t)LW * LH, 0);
        for (const R& r : rs) if (r.sliver) for (int y = r.y0; y < r.y1; y++) for (int x = r.x0; x < r.x1; x++) {
            bool hidden = r.obj == 0 && x >= 200 && x < 300 && y >= 30;           // ground behind the house
            if (!hidden) sl[(size_t)y * LW + x] = 1;
        }
        long lodDiff = 0, stockOther = 0, stockDimmer = 0, stockDoubled = 0, lightDark = 0, slivPx = 0;
        for (size_t i = 0; i < sl.size(); i++) {
            const uint8_t *e = &expect[i * 4], *s = &stock[i * 4], *p = &perLod[i * 4], *q2 = &perLight[i * 4];
            if (memcmp(e, p, 3)) lodDiff++;
            int le = e[0] + e[1] + e[2], ls = s[0] + s[1] + s[2], lq = q2[0] + q2[1] + q2[2];
            if (sl[i]) { slivPx++; if (memcmp(e, s, 3)) stockDoubled++; if (ls < le) stockDimmer++; }
            else if (memcmp(e, s, 3)) stockOther++;
            if (lq + 24 < le) lightDark++;
        }
        bool ok = sbits >= 8 && lodDiff == 0 && stockOther == 0 && stockDimmer == 0 && stockDoubled > 100 && lightDark > LW * 20;
        printf("  light once model (%dx%d, %d stencil bits; sun + moon, LOD 0 + LOD 1 passes, LOD blend band 35-65 %% of the width):\n", LW, LH, sbits);
        printf("    stock: %ld of %ld visible doubled pixels brighter than expected, %ld other pixels differ (must be 0), %ld dimmer (must be 0)\n",
               stockDoubled, slivPx, stockOther, stockDimmer);
        printf("    stencil cleared before every LOD pass: %ld pixels differ from expected (must be 0)\n", lodDiff);
        printf("    stencil cleared only before every light (6287e04): %ld pixels much darker than expected (the round-4 bug; must be > 0)  %s\n",
               lightDark, ok ? "OK" : "FAIL");
        glDeleteBuffers(1, &vb); glDeleteProgram(pl);
        glFramebufferTexture2D(GL_FRAMEBUFFER, 0x821A, GL_TEXTURE_2D, 0, 0);
        glDeleteTextures(1, &tCol); glDeleteTextures(1, &tDs);
        glBindBuffer(GL_ARRAY_BUFFER, g_vbo); glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, nullptr);   // the full-screen quad again
        if (!ok) { printf("LIGHT ONCE CHECK FAILED\n"); return 10; }
    }

    if (img) {
        std::vector<uint8_t> src; int sw, sh;
        if (!loadBmp(img, src, sw, sh)) { printf("cannot read %s\n", img); return 7; }
        // the "game" renders at scalePct: make the low-res input with a box filter (closest to rendering at that size)
        int iw = sw * imgScale / 100, ih = sh * imgScale / 100;
        std::vector<uint8_t> low((size_t)iw * ih * 4);
        for (int y = 0; y < ih; y++) for (int x = 0; x < iw; x++) {
            int x0 = x * sw / iw, x1 = (x + 1) * sw / iw, y0 = y * sh / ih, y1 = (y + 1) * sh / ih; int acc[3] = {0, 0, 0}, cnt = 0;
            for (int yy = y0; yy < (y1 > y0 ? y1 : y0 + 1); yy++) for (int xx = x0; xx < (x1 > x0 ? x1 : x0 + 1); xx++) { const uint8_t* s = &src[((size_t)yy * sw + xx) * 4]; acc[0] += s[0]; acc[1] += s[1]; acc[2] += s[2]; cnt++; }
            uint8_t* o = &low[((size_t)y * iw + x) * 4]; o[0] = (uint8_t)(acc[0] / cnt); o[1] = (uint8_t)(acc[1] / cnt); o[2] = (uint8_t)(acc[2] / cnt); o[3] = 255;
        }
        tLow = makeTex(iw, ih, GL_RGBA8, GL_UNSIGNED_BYTE, low.data());
        tOut = makeTex(sw, sh, GL_RGBA8, GL_UNSIGNED_BYTE, nullptr);
        tOut2 = makeTex(sw, sh, GL_RGBA8, GL_UNSIGNED_BYTE, nullptr);
        std::string pre = outPrefix;
        // bilinear (what a plain stretch would give)
        glBindTexture(GL_TEXTURE_2D, tLow.id); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        runCopy(); glFinish(); saveBmp((pre + "_bilinear.bmp").c_str(), tOut);
        glBindTexture(GL_TEXTURE_2D, tLow.id); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST); glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        runEasu(); glFinish(); saveBmp((pre + "_upscale.bmp").c_str(), tOut);
    }
    printf("ALL OK\n");
    return 0;
}
