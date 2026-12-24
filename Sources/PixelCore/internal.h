#ifndef PIXELCORE_INTERNAL_H
#define PIXELCORE_INTERNAL_H

#include "PixelCore.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define PC_TEX_SIZE 512
#define PC_TEX_MASK (PC_TEX_SIZE - 1)

/// Tileable noise, each value uniformly distributed over 0...255.
const uint8_t *pc_texture(int32_t which);

static inline float pc_clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline int32_t pc_mini(int32_t a, int32_t b) { return a < b ? a : b; }
static inline int32_t pc_maxi(int32_t a, int32_t b) { return a > b ? a : b; }
static inline float pc_smooth(float e0, float e1, float x) {
    float t = pc_clampf((x - e0) / (e1 - e0), 0.f, 1.f);
    return t * t * (3.f - 2.f * t);
}

/// Bounding box of a float box, clipped to the buffer. Safe for NaN and huge values.
static inline PCRect pc_bounds(float x0, float y0, float x1, float y1, int32_t w, int32_t h) {
    PCRect r = {0, 0, 0, 0};
    if (!(x1 >= x0) || !(y1 >= y0)) return r;   // also rejects NaN
    if (x1 < 0 || y1 < 0 || x0 >= (float)w || y0 >= (float)h) return r;
    r.x0 = (int32_t)floorf(pc_clampf(x0, 0, (float)w));
    r.y0 = (int32_t)floorf(pc_clampf(y0, 0, (float)h));
    r.x1 = pc_mini(w, (int32_t)ceilf(pc_clampf(x1, 0, (float)w)) + 1);
    r.y1 = pc_mini(h, (int32_t)ceilf(pc_clampf(y1, 0, (float)h)) + 1);
    return r;
}

static inline PCRect pc_clip(PCRect r, int32_t w, int32_t h) {
    r.x0 = pc_maxi(r.x0, 0); r.y0 = pc_maxi(r.y0, 0);
    r.x1 = pc_mini(r.x1, w); r.y1 = pc_mini(r.y1, h);
    if (r.x1 <= r.x0 || r.y1 <= r.y0) { PCRect e = {0, 0, 0, 0}; return e; }
    return r;
}

/// dst + (src - dst) * a / 255, rounded, for two opaque pixels.
static inline uint32_t pc_mix(uint32_t dst, uint32_t src, uint32_t a) {
    if (a == 0) return dst;
    if (a >= 255) return src | 0xFF000000u;
    uint32_t ia = 255 - a;
    uint32_t rb = (src & 0x00FF00FFu) * a + (dst & 0x00FF00FFu) * ia + 0x00800080u;
    rb = ((rb + ((rb >> 8) & 0x00FF00FFu)) >> 8) & 0x00FF00FFu;
    uint32_t g = ((src >> 8) & 0xFFu) * a + ((dst >> 8) & 0xFFu) * ia + 0x80u;
    g = ((g + (g >> 8)) >> 8) & 0xFFu;
    return 0xFF000000u | rb | (g << 8);
}

static inline int32_t pc_absdiff(int32_t a, int32_t b) { return a > b ? a - b : b - a; }

/// Largest difference between two colours over red, green and blue.
static inline int32_t pc_distance(uint32_t a, uint32_t b) {
    int32_t dr = pc_absdiff((a >> 16) & 0xFF, (b >> 16) & 0xFF);
    int32_t dg = pc_absdiff((a >> 8) & 0xFF, (b >> 8) & 0xFF);
    int32_t db = pc_absdiff(a & 0xFF, b & 0xFF);
    int32_t m = dr > dg ? dr : dg;
    return m > db ? m : db;
}

#endif
