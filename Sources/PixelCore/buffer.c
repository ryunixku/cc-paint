//  Helpers that look at or change a whole buffer.

#include "internal.h"

static inline uint32_t *row(uint32_t *px, int32_t strideBytes, int32_t y) {
    return (uint32_t *)((uint8_t *)px + (size_t)y * strideBytes);
}
static inline const uint32_t *crow(const uint32_t *px, int32_t strideBytes, int32_t y) {
    return (const uint32_t *)((const uint8_t *)px + (size_t)y * strideBytes);
}

static inline uint32_t premultiply(uint32_t c, uint32_t a) {
    uint32_t out = a << 24;
    for (int32_t sh = 0; sh <= 16; sh += 8) out |= ((((c >> sh) & 0xFF) * a + 127) / 255) << sh;
    return out;
}

void pc_paper_to_clear(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, uint32_t paper, int32_t tolerance) {
    if (w <= 0 || h <= 0) return;
    // `state` 1 marks paper; it has a frame of zeros, so that every pixel has neighbours.
    const size_t sw = (size_t)w + 2;
    uint8_t *state = calloc(sw * ((size_t)h + 2), 1);
    uint8_t *beside = malloc((size_t)w);
    uint32_t *copy = malloc((size_t)w * h * 4);
    if (!state || !beside || !copy) { free(state); free(beside); free(copy); return; }
    for (int32_t y = 0; y < h; y++) {
        const uint32_t *p = crow(px, strideBytes, y);
        uint8_t *s = state + ((size_t)y + 1) * sw + 1;
        memcpy(copy + (size_t)y * w, p, (size_t)w * 4);
        for (int32_t x = 0; x < w; x++) s[x] = ((p[x] >> 24) == 255) & (pc_distance(p[x], paper) <= tolerance);
    }
    for (int32_t y = 0; y < h; y++) {
        uint32_t *p = row(px, strideBytes, y);
        const uint32_t *own = copy + (size_t)y * w;
        const uint8_t *s = state + ((size_t)y + 1) * sw + 1, *above = s - sw, *below = s + sw;
        for (int32_t x = 0; x < w; x++)
            beside[x] = above[x - 1] | above[x] | above[x + 1] | s[x - 1] | s[x + 1] | below[x - 1] | below[x] | below[x + 1];
        for (int32_t x = 0; x < w; x++) {
            if (s[x]) { p[x] = 0; continue; }
            if (!beside[x] || (own[x] >> 24) != 255) continue;
            // Next to paper, a pixel is a blend of paper and ink: separate the two. The ink is the strongest colour nearby.
            int32_t far = 0;
            uint32_t ink = own[x];
            for (int32_t yy = pc_maxi(0, y - 2); yy <= pc_mini(h - 1, y + 2); yy++) {
                for (int32_t xx = pc_maxi(0, x - 2); xx <= pc_mini(w - 1, x + 2); xx++) {
                    const uint32_t c = copy[(size_t)yy * w + xx];
                    if ((c >> 24) != 255) continue;
                    const int32_t d = pc_distance(c, paper);
                    if (d > far) { far = d; ink = c; }
                }
            }
            if (far == 0) continue;
            const uint32_t a = (uint32_t)pc_mini(255, pc_distance(own[x], paper) * 255 / far);
            if (a < 250) p[x] = premultiply(ink, a);
        }
    }
    free(state); free(beside); free(copy);
}

bool pc_same_pixels(const uint32_t *a, const uint32_t *b, int32_t strideBytes, PCRect r) {
    const size_t n = (size_t)(r.x1 - r.x0) * 4;
    for (int32_t y = r.y0; y < r.y1; y++)
        if (memcmp(crow(a, strideBytes, y) + r.x0, crow(b, strideBytes, y) + r.x0, n) != 0) return false;
    return true;
}

void pc_flatten(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, uint32_t paper) {
    for (int32_t y = 0; y < h; y++) {
        uint32_t *p = row(px, strideBytes, y);
        for (int32_t x = 0; x < w; x++) {
            const uint32_t a = p[x] >> 24;
            if (a == 255) continue;
            uint32_t out = 0xFF000000u;
            for (int32_t sh = 0; sh <= 16; sh += 8) {
                const uint32_t v = ((p[x] >> sh) & 0xFF) + (((paper >> sh) & 0xFF) * (255 - a) + 127) / 255;
                out |= (v > 255 ? 255 : v) << sh;
            }
            p[x] = out;
        }
    }
}

bool pc_has_alpha(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h) {
    for (int32_t y = 0; y < h; y++) {
        const uint32_t *p = crow(px, strideBytes, y);
        uint32_t all = 0xFF000000u;
        for (int32_t x = 0; x < w; x++) all &= p[x];
        if ((all >> 24) != 255) return true;
    }
    return false;
}

void pc_pack_bgr24(const uint32_t *src, uint8_t *dst, int32_t count) {
    for (int32_t i = 0; i < count; i++) {
        const uint32_t c = src[i];
        dst[i * 3] = (uint8_t)c; dst[i * 3 + 1] = (uint8_t)(c >> 8); dst[i * 3 + 2] = (uint8_t)(c >> 16);
    }
}

void pc_make_solid(uint32_t *px, int32_t strideBytes, PCRect r) {
    for (int32_t y = r.y0; y < r.y1; y++) {
        uint32_t *p = row(px, strideBytes, y);
        for (int32_t x = r.x0; x < r.x1; x++) p[x] |= 0xFF000000u;
    }
}

void pc_invert(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h) {
    for (int32_t y = 0; y < h; y++) {
        uint32_t *p = row(px, strideBytes, y);
        for (int32_t x = 0; x < w; x++) p[x] ^= 0x00FFFFFFu;
    }
}

void pc_grayscale(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h) {
    for (int32_t y = 0; y < h; y++) {
        uint32_t *p = row(px, strideBytes, y);
        for (int32_t x = 0; x < w; x++) {
            const uint32_t c = p[x];
            const uint32_t v = (((c >> 16) & 0xFF) * 77 + ((c >> 8) & 0xFF) * 150 + (c & 0xFF) * 29 + 128) >> 8;
            p[x] = 0xFF000000u | (v << 16) | (v << 8) | v;
        }
    }
}

void pc_lay_over(uint32_t *dst, int32_t strideBytes, int32_t w, int32_t h, const uint32_t *src, int32_t sw, int32_t sh,
                 int64_t dx, int64_t dy) {
    const int64_t x0 = dx > 0 ? dx : 0, y0 = dy > 0 ? dy : 0;
    const int64_t x1 = dx + sw < w ? dx + sw : w, y1 = dy + sh < h ? dy + sh : h;
    for (int64_t y = y0; y < y1; y++) {
        uint32_t *d = (uint32_t *)((uint8_t *)dst + (size_t)y * (size_t)strideBytes);
        const uint32_t *s = src + (size_t)(y - dy) * (size_t)sw;
        for (int64_t x = x0; x < x1; x++) d[x] = pc_mix(d[x], s[x - dx], s[x - dx] >> 24);
    }
}
