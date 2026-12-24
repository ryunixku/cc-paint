//  Paper and pigment textures, generated once and reused by every stroke.

#include "internal.h"
#include <pthread.h>

static uint8_t *g_tex[4];
static pthread_once_t g_once = PTHREAD_ONCE_INIT;

static uint32_t hash2(uint32_t x, uint32_t y, uint32_t seed) {
    uint32_t h = x * 374761393u + y * 668265263u + seed * 2246822519u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}

/// Smooth tileable noise. `cx`, `cy` are the cell sizes in pixels and must divide the texture size.
static void add_noise(float *dst, int cx, int cy, float weight, uint32_t seed) {
    const int nx = PC_TEX_SIZE / cx, ny = PC_TEX_SIZE / cy;
    for (int y = 0; y < PC_TEX_SIZE; y++) {
        int iy = y / cy;
        float fy = ((float)(y % cy) + 0.5f) / (float)cy;
        fy = fy * fy * (3.f - 2.f * fy);
        for (int x = 0; x < PC_TEX_SIZE; x++) {
            int ix = x / cx;
            float fx = ((float)(x % cx) + 0.5f) / (float)cx;
            fx = fx * fx * (3.f - 2.f * fx);
            float a = (float)(hash2(ix, iy, seed) & 0xFFFF);
            float b = (float)(hash2((ix + 1) % nx, iy, seed) & 0xFFFF);
            float c = (float)(hash2(ix, (iy + 1) % ny, seed) & 0xFFFF);
            float d = (float)(hash2((ix + 1) % nx, (iy + 1) % ny, seed) & 0xFFFF);
            float top = a + (b - a) * fx, bottom = c + (d - c) * fx;
            dst[y * PC_TEX_SIZE + x] += weight * (top + (bottom - top) * fy) / 65535.f;
        }
    }
}

/// Spreads the values evenly over 0...255 so a threshold of t covers exactly t of the paper.
static uint8_t *equalize(const float *src) {
    const int n = PC_TEX_SIZE * PC_TEX_SIZE;
    enum { BINS = 65536 };
    uint32_t *hist = calloc(BINS, sizeof(uint32_t));
    uint8_t *out = malloc(n);
    if (!hist || !out) { free(hist); free(out); return NULL; }
    float lo = src[0], hi = src[0];
    for (int i = 1; i < n; i++) { if (src[i] < lo) lo = src[i]; if (src[i] > hi) hi = src[i]; }
    float scale = hi > lo ? (float)(BINS - 1) / (hi - lo) : 0.f;
    for (int i = 0; i < n; i++) hist[(uint32_t)((src[i] - lo) * scale)]++;
    uint32_t sum = 0;
    for (int b = 0; b < BINS; b++) { uint32_t c = hist[b]; hist[b] = sum + c / 2; sum += c; }
    for (int i = 0; i < n; i++) out[i] = (uint8_t)((uint64_t)hist[(uint32_t)((src[i] - lo) * scale)] * 255 / n);
    free(hist);
    return out;
}

static void build(void) {
    const int n = PC_TEX_SIZE * PC_TEX_SIZE;
    float *f = malloc(n * sizeof(float));
    if (!f) return;

    // Crayon: chunky paper tooth.
    memset(f, 0, n * sizeof(float));
    add_noise(f, 2, 2, 0.50f, 11); add_noise(f, 1, 1, 0.26f, 12); add_noise(f, 4, 4, 0.30f, 13); add_noise(f, 16, 8, 0.14f, 14);
    g_tex[PCTextureCrayon] = equalize(f);

    // Pencil: finer tooth.
    memset(f, 0, n * sizeof(float));
    add_noise(f, 1, 1, 0.42f, 21); add_noise(f, 2, 2, 0.46f, 22); add_noise(f, 4, 4, 0.18f, 23);
    g_tex[PCTexturePencil] = equalize(f);

    // Watercolour: slow drifting pigment with a little paper in it.
    memset(f, 0, n * sizeof(float));
    add_noise(f, 128, 128, 0.40f, 31); add_noise(f, 64, 64, 0.30f, 32); add_noise(f, 32, 32, 0.18f, 33);
    add_noise(f, 16, 16, 0.10f, 34); add_noise(f, 4, 4, 0.05f, 35); add_noise(f, 2, 2, 0.05f, 36);
    g_tex[PCTextureCloud] = equalize(f);
    free(f);
}

const uint8_t *pc_texture(int32_t which) {
    pthread_once(&g_once, build);
    return (which >= 1 && which <= 3) ? g_tex[which] : NULL;
}
