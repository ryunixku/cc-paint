//  Collecting strokes and laying them over the picture.

#include "internal.h"
#include <pthread.h>

static inline PCRect overlap(PCRect a, PCRect b) {
    PCRect r = {pc_maxi(a.x0, b.x0), pc_maxi(a.y0, b.y0), pc_mini(a.x1, b.x1), pc_mini(a.y1, b.y1)};
    if (r.x1 <= r.x0 || r.y1 <= r.y0) { PCRect e = {0, 0, 0, 0}; return e; }
    return r;
}

/// The pixels a mark really altered, so that nothing else has to be painted again.
typedef struct { int32_t x0, y0, x1, y1; } Span;
static inline Span span_none(void) { Span s = {INT32_MAX, INT32_MAX, -1, -1}; return s; }
static inline void span_add(Span *s, int32_t x, int32_t y) {
    if (x < s->x0) s->x0 = x;
    if (x > s->x1) s->x1 = x;
    if (y < s->y0) s->y0 = y;
    s->y1 = y;                                    // rows are visited from top to bottom
}
static inline PCRect span_rect(Span s) {
    PCRect r = {0, 0, 0, 0};
    if (s.x1 >= 0) { r.x0 = s.x0; r.y0 = s.y0; r.x1 = s.x1 + 1; r.y1 = s.y1 + 1; }
    return r;
}

static inline uint8_t *mask_row(const PCStroke *s, int32_t y) { return s->mask + (size_t)y * s->maskStride; }
static inline uint32_t *tint_row(const PCStroke *s, int32_t y) {
    return s->tint ? (uint32_t *)((uint8_t *)s->tint + (size_t)y * s->tintStride) : NULL;
}

/// Keeps the strongest coverage. Taking the maximum means a stroke never darkens where it
/// crosses itself, and the joints between segments stay invisible. Returns true when the pixel changed.
static inline bool deposit(uint8_t *m, uint32_t *t, float cov, uint32_t color) {
    int32_t c = (int32_t)(cov * 255.f + 0.5f);
    if (c <= 0) return false;
    if (c > 255) c = 255;
    int32_t old = *m;
    if (t) {
        int32_t now = c > old ? c : old;
        *t = old == 0 ? (color | 0xFF000000u) : pc_mix(*t, color, (uint32_t)(c * 255 / now));
    }
    if (c > old) *m = (uint8_t)c;
    return t != NULL || c > old;
}

static PCRect stroke_capsule(const PCStroke *s, PCRect tile, float x0, float y0, float r0, float x1, float y1, float r1,
                         float hardness, uint32_t color) {
    float rm = r0 > r1 ? r0 : r1;
    float pad = rm + 1.f;
    const PCRect b = overlap(tile, pc_bounds(fminf(x0, x1) - pad, fminf(y0, y1) - pad, fmaxf(x0, x1) + pad, fmaxf(y0, y1) + pad,
                                             s->width, s->height));
    if (b.x1 <= b.x0 || b.y1 <= b.y0) return b;

    const float dx = x1 - x0, dy = y1 - y0;
    const float len2 = dx * dx + dy * dy;
    const float inv = len2 > 1e-6f ? 1.f / len2 : 0.f;
    const float dr = r1 - r0;
    const bool crisp = hardness >= 0.995f;
    hardness = pc_clampf(hardness, 0.f, 1.f);
    Span span = span_none();

    for (int32_t y = b.y0; y < b.y1; y++) {
        uint8_t *m = mask_row(s, y);
        uint32_t *t = tint_row(s, y);
        const float py = (float)y + 0.5f - y0;
        for (int32_t x = b.x0; x < b.x1; x++) {
            if (m[x] == 255 && !t) continue;      // cannot get any stronger
            const float px = (float)x + 0.5f - x0;
            const float u = pc_clampf((px * dx + py * dy) * inv, 0.f, 1.f);
            const float ex = px - u * dx, ey = py - u * dy;
            const float d2 = ex * ex + ey * ey;
            const float r = r0 + dr * u;
            if (d2 >= (r + 0.5f) * (r + 0.5f)) continue;
            const float d = sqrtf(d2);
            float cov;
            if (crisp) {
                cov = pc_clampf(r + 0.5f - d, 0.f, 1.f);
                if (r < 0.5f) cov *= r * 2.f;         // hairlines fade instead of breaking up
            } else {
                const float inner = r * hardness;
                cov = 1.f - pc_smooth(inner, r + 0.5f, d);
            }
            if (deposit(m + x, t ? t + x : NULL, cov, color)) span_add(&span, x, y);
        }
    }
    return span_rect(span);
}

static PCRect stroke_hair(const PCStroke *s, PCRect tile, float x0, float y0, float r0, float x1, float y1, float r1,
                      int32_t order, uint32_t color) {
    const float pad = (r0 > r1 ? r0 : r1) + 1.f;
    const PCRect b = overlap(tile, pc_bounds(fminf(x0, x1) - pad, fminf(y0, y1) - pad, fmaxf(x0, x1) + pad, fmaxf(y0, y1) + pad,
                                             s->width, s->height));
    if (b.x1 <= b.x0 || b.y1 <= b.y0 || !s->tint) return b;
    const float dx = x1 - x0, dy = y1 - y0, len2 = dx * dx + dy * dy, dr = r1 - r0;
    const float inv = len2 > 1e-6f ? 1.f / len2 : 0.f;
    const uint32_t mark = (uint32_t)(order & 0xFF) << 24, rgb = color & 0x00FFFFFFu;
    Span span = span_none();
    for (int32_t y = b.y0; y < b.y1; y++) {
        uint8_t *m = mask_row(s, y);
        uint32_t *t = tint_row(s, y);
        const float py = (float)y + 0.5f - y0;
        for (int32_t x = b.x0; x < b.x1; x++) {
            const float px = (float)x + 0.5f - x0;
            const float u = pc_clampf((px * dx + py * dy) * inv, 0.f, 1.f);
            const float ex = px - u * dx, ey = py - u * dy;
            const int32_t c = (int32_t)(pc_clampf(r0 + dr * u + 0.5f - sqrtf(ex * ex + ey * ey), 0.f, 1.f) * 255.f + 0.5f);
            if (c <= 0) continue;
            const uint32_t top = t[x] >> 24;          // the hair currently on top, kept in the unused alpha byte
            if (m[x] == 0) t[x] = mark | rgb;
            else if ((uint32_t)order >= top) {
                const uint32_t mixed = pc_mix(t[x], color, (uint32_t)c) & 0x00FFFFFFu;
                t[x] = (c > 127 ? mark : top << 24) | mixed;
            }
            if (c > m[x]) m[x] = (uint8_t)c;
            span_add(&span, x, y);
        }
    }
    return span_rect(span);
}

static PCRect stroke_nib(const PCStroke *s, PCRect tile, float x0, float y0, float x1, float y1, float radius, float ratio,
                     float angle, uint32_t color) {
    // In a space where the nib is a unit circle, the swept shape is a plain capsule.
    const float pad = radius + 1.5f;
    const PCRect b = overlap(tile, pc_bounds(fminf(x0, x1) - pad, fminf(y0, y1) - pad, fmaxf(x0, x1) + pad, fmaxf(y0, y1) + pad,
                                             s->width, s->height));
    if (b.x1 <= b.x0 || b.y1 <= b.y0) return b;

    const float ca = cosf(angle), sa = sinf(angle);
    const float rl = fmaxf(radius, 0.5f), rs = fmaxf(radius * ratio, 0.6f);
    const float il = 1.f / rl, is = 1.f / rs;
    const float dx = x1 - x0, dy = y1 - y0;
    const float qx = (dx * ca + dy * sa) * il, qy = (-dx * sa + dy * ca) * is;
    const float len2 = qx * qx + qy * qy;
    const float inv = len2 > 1e-9f ? 1.f / len2 : 0.f;
    Span span = span_none();

    for (int32_t y = b.y0; y < b.y1; y++) {
        uint8_t *m = mask_row(s, y);
        uint32_t *t = tint_row(s, y);
        const float py = (float)y + 0.5f - y0;
        for (int32_t x = b.x0; x < b.x1; x++) {
            if (m[x] == 255 && !t) continue;
            const float px = (float)x + 0.5f - x0;
            const float ax = (px * ca + py * sa) * il, ay = (-px * sa + py * ca) * is;
            const float u = pc_clampf((ax * qx + ay * qy) * inv, 0.f, 1.f);
            const float ex = ax - u * qx, ey = ay - u * qy;
            const float d = sqrtf(ex * ex + ey * ey);
            if (d < 1e-6f) { if (deposit(m + x, t ? t + x : NULL, 1.f, color)) span_add(&span, x, y); continue; }
            // How fast the distance grows per pixel, to get a one-pixel soft edge in every direction.
            const float gx = ex / d * il, gy = ey / d * is;
            const float cov = pc_clampf(0.5f - (d - 1.f) / sqrtf(gx * gx + gy * gy), 0.f, 1.f);
            if (cov > 0.f && deposit(m + x, t ? t + x : NULL, cov, color)) span_add(&span, x, y);
        }
    }
    return span_rect(span);
}

static PCRect stroke_dot(const PCStroke *s, PCRect tile, float x, float y, float radius, float strength, uint32_t color) {
    const float pad = radius + 1.f;
    const PCRect b = overlap(tile, pc_bounds(x - pad, y - pad, x + pad, y + pad, s->width, s->height));
    for (int32_t py = b.y0; py < b.y1; py++) {
        uint8_t *m = mask_row(s, py);
        uint32_t *t = tint_row(s, py);
        const float ey = (float)py + 0.5f - y;
        for (int32_t px = b.x0; px < b.x1; px++) {
            const float ex = (float)px + 0.5f - x;
            const float cov = pc_clampf(radius + 0.5f - sqrtf(ex * ex + ey * ey), 0.f, 1.f) * strength;
            if (cov <= 0.f) continue;
            const float old = (float)m[px] / 255.f;
            const float now = old + cov * (1.f - old);
            if (t) t[px] = m[px] == 0 ? (color | 0xFF000000u) : pc_mix(t[px], color, (uint32_t)(cov / now * 255.f));
            m[px] = (uint8_t)(now * 255.f + 0.5f);
        }
    }
    return b;
}

static PCRect stroke_sparkle(const PCStroke *s, PCRect tile, float x, float y, float radius, float angle, uint32_t color) {
    const float pad = radius + 1.f;
    const PCRect b = overlap(tile, pc_bounds(x - pad, y - pad, x + pad, y + pad, s->width, s->height));
    const float ca = cosf(angle), sa = sinf(angle);
    const float r = fmaxf(radius, 1.f);
    for (int32_t py = b.y0; py < b.y1; py++) {
        uint8_t *m = mask_row(s, py);
        uint32_t *t = tint_row(s, py);
        const float ey = (float)py + 0.5f - y;
        for (int32_t px = b.x0; px < b.x1; px++) {
            const float ex = (float)px + 0.5f - x;
            const float ax = fabsf(ex * ca + ey * sa) / r, ay = fabsf(-ex * sa + ey * ca) / r;
            // sqrt(|x|) + sqrt(|y|) = 1 traces a star with four curved arms.
            const float f = sqrtf(ax) + sqrtf(ay);
            const float core = 1.f - pc_smooth(0.f, 0.34f, sqrtf(ax * ax + ay * ay));
            const float cov = fmaxf(pc_clampf((1.f - f) * fmaxf(r * 0.45f, 1.6f), 0.f, 1.f), core);
            if (cov > 0.f) (void)deposit(m + px, t ? t + px : NULL, cov, color);
        }
    }
    return b;
}

static PCRect stroke_pixels(const PCStroke *s, PCRect tile, int32_t x0, int32_t y0, int32_t x1, int32_t y1, int32_t size, bool round) {
    size = pc_maxi(1, pc_mini(size, 512));
    const int32_t before = (size - 1) / 2;
    PCRect all = {pc_mini(x0, x1) - before, pc_mini(y0, y1) - before,
                  pc_maxi(x0, x1) - before + size, pc_maxi(y0, y1) - before + size};
    all = overlap(tile, pc_clip(all, s->width, s->height));
    if (all.x1 <= all.x0) return all;

    const float c = (float)size / 2.f, r2 = c * c + 0.25f;
    int32_t dx = pc_absdiff(x1, x0), dy = -pc_absdiff(y1, y0);
    const int32_t sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1;
    int32_t err = dx + dy;
    for (;;) {
        PCRect r = {x0 - before, y0 - before, x0 - before + size, y0 - before + size};
        const PCRect q = overlap(tile, r);
        for (int32_t y = q.y0; y < q.y1; y++) {
            uint8_t *m = mask_row(s, y);
            if (!round || size < 4) {
                memset(m + q.x0, 255, (size_t)(q.x1 - q.x0));
            } else {
                const float ey = (float)(y - r.y0) + 0.5f - c;
                for (int32_t x = q.x0; x < q.x1; x++) {
                    const float ex = (float)(x - r.x0) + 0.5f - c;
                    if (ex * ex + ey * ey <= r2) m[x] = 255;
                }
            }
        }
        if (x0 == x1 && y0 == y1) break;
        const int32_t e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
    return all;
}

// MARK: Marks and tiles

PCRect pc_box(float x0, float y0, float x1, float y1, int32_t w, int32_t h) { return pc_bounds(x0, y0, x1, y1, w, h); }

bool pc_mark_reaches(const PCMark *m, PCRect tile) {
    const PCRect o = overlap(m->box, tile);
    if (o.x1 <= o.x0) return false;
    if (m->kind > PCMarkNib) return true;
    // The box of a long slanting line is mostly empty. Compare distances: middle of the tile to the line.
    const float hw = (float)(tile.x1 - tile.x0) * 0.5f, hh = (float)(tile.y1 - tile.y0) * 0.5f;
    const float px = (float)tile.x0 + hw - m->x0, py = (float)tile.y0 + hh - m->y0;
    const float dx = m->x1 - m->x0, dy = m->y1 - m->y0, len2 = dx * dx + dy * dy;
    const float u = len2 > 1e-6f ? pc_clampf((px * dx + py * dy) / len2, 0.f, 1.f) : 0.f;
    const float ex = px - u * dx, ey = py - u * dy;
    const float reach = fmaxf(m->r0, m->r1) + 2.f + sqrtf(hw * hw + hh * hh);
    return ex * ex + ey * ey <= reach * reach;
}

PCRect pc_lay_marks(const PCStroke *s, PCRect tile, const PCMark *marks, int32_t count) {
    PCRect all = {0, 0, 0, 0};
    tile = pc_clip(tile, s->width, s->height);
    if (tile.x1 <= tile.x0) return all;
    for (int32_t i = 0; i < count; i++) {
        const PCMark *m = marks + i;
        if (!pc_mark_reaches(m, tile)) continue;
        const float x0 = m->x0, y0 = m->y0, x1 = m->x1, y1 = m->y1;
        PCRect r = {0, 0, 0, 0};
        switch (m->kind) {
            case PCMarkLine: r = stroke_capsule(s, tile, x0, y0, m->r0, x1, y1, m->r1, m->a, m->color); break;
            case PCMarkHair: r = stroke_hair(s, tile, x0, y0, m->r0, x1, y1, m->r1, m->number, m->color); break;
            case PCMarkNib: r = stroke_nib(s, tile, x0, y0, x1, y1, m->r0, m->a, m->b, m->color); break;
            case PCMarkDot: r = stroke_dot(s, tile, x0, y0, m->r0, m->a, m->color); break;
            case PCMarkSparkle: r = stroke_sparkle(s, tile, x0, y0, m->r0, m->a, m->color); break;
            case PCMarkPixels: r = stroke_pixels(s, tile, (int32_t)x0, (int32_t)y0, (int32_t)x1, (int32_t)y1, m->number, true); break;
        }
        if (r.x1 <= r.x0) continue;
        if (all.x1 <= all.x0) all = r;
        else { all.x0 = pc_mini(all.x0, r.x0); all.y0 = pc_mini(all.y0, r.y0); all.x1 = pc_maxi(all.x1, r.x1); all.y1 = pc_maxi(all.y1, r.y1); }
    }
    return all;
}

/// How much paint stays on paper of a given roughness: [pressure][tooth]
static uint8_t tooth_crayon[256][256], tooth_pencil[256][256];

static void make_teeth(void) {
    for (int k = 0; k < 2; k++) {
        // Above 1, the deepest dips in the paper stay bare even in the middle of a stroke.
        const float reach = k ? 1.16f : 1.08f, soft = k ? 0.70f : 0.42f;
        for (int p = 0; p < 256; p++) {
            for (int g = 0; g < 256; g++) {
                const float need = (float)g / 255.f * reach;
                const float a = p == 0 ? 0.f : pc_smooth(need - soft * 0.5f, need + soft * 0.5f, (float)p / 255.f);
                (k ? tooth_pencil : tooth_crayon)[p][g] = (uint8_t)(a * 255.f + 0.5f);
            }
        }
    }
}

void pc_composite(uint32_t *dst, const uint32_t *base, int32_t strideBytes, const PCStroke *s, PCRect area,
                  uint32_t color, float opacity, const PCStyle *style) {
    area = pc_clip(area, s->width, s->height);
    if (area.x1 <= area.x0) return;
    const uint8_t *tex = pc_texture(style->texture);

    // Whole-number tables keep the inner loop short.
    uint8_t alpha[256], white[256];
    bool anyWhite = false;
    for (int i = 0; i < 256; i++) {
        alpha[i] = (uint8_t)(pc_clampf(style->alpha[i] * opacity, 0.f, 1.f) * 255.f + 0.5f);
        white[i] = (uint8_t)(pc_clampf(style->white[i], 0.f, 1.f) * 255.f + 0.5f);
        anyWhite |= white[i] != 0;
    }
    // How much see-through ink covers what lies below, for each brightness of it. Nearly white ink always covers:
    // it could not be seen anywhere otherwise.
    uint8_t cover[256];
    const int32_t least = pc_mini(pc_mini((color >> 16) & 0xFF, (color >> 8) & 0xFF), color & 0xFF);
    const float pale = pc_smooth(200.f, 255.f, (float)least);
    for (int i = 0; i < 256; i++) cover[i] = (uint8_t)(pc_clampf(fmaxf(pale, style->lift * (1.f - pc_smooth(0.f, 128.f, (float)i))), 0.f, 1.f) * 255.f + 0.5f);
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, make_teeth);
    const uint8_t (*tooth)[256] = style->texture == PCTexturePencil ? tooth_pencil : tooth_crayon;

    for (int32_t y = area.y0; y < area.y1; y++) {
        uint32_t *d = (uint32_t *)((uint8_t *)dst + (size_t)y * strideBytes);
        const uint32_t *b = (const uint32_t *)((const uint8_t *)base + (size_t)y * strideBytes);
        const uint8_t *m = mask_row(s, y);
        const uint32_t *t = tint_row(s, y);
        const uint8_t *tr = tex ? tex + (size_t)(y & PC_TEX_MASK) * PC_TEX_SIZE : NULL;
        for (int32_t x = area.x0; x < area.x1; x++) {
            const uint8_t mv = m[x];
            if (mv == 0) { d[x] = b[x]; continue; }
            uint32_t a = alpha[mv];
            if (tr) {
                const uint8_t g = tr[x & PC_TEX_MASK];
                if (style->texture == PCTextureCloud) {
                    a = a * (150u + ((uint32_t)g * 150u >> 8)) >> 8;      // pigment pools a little
                    if (a > 255) a = 255;
                } else {
                    a = a * tooth[mv][g] / 255u;
                }
            }
            uint32_t c = t ? t[x] : color;
            if (anyWhite && white[mv]) c = pc_mix(c, 0xFFFFFFFFu, white[mv]);
            if (style->blend == PCBlendMultiply) {
                const uint32_t bp = b[x], ink = c;
                uint32_t r = ((bp >> 16) & 0xFF) * ((c >> 16) & 0xFF) / 255u;
                uint32_t g = ((bp >> 8) & 0xFF) * ((c >> 8) & 0xFF) / 255u;
                uint32_t bl = (bp & 0xFF) * (c & 0xFF) / 255u;
                c = pc_mix((r << 16) | (g << 8) | bl, ink, cover[(((bp >> 16) & 0xFF) * 77 + ((bp >> 8) & 0xFF) * 150 + (bp & 0xFF) * 29) >> 8]);
            }
            d[x] = pc_mix(b[x], c, a);
        }
    }
}

void pc_stroke_clear(PCStroke *s, PCRect area) {
    area = pc_clip(area, s->width, s->height);
    for (int32_t y = area.y0; y < area.y1; y++) memset(mask_row(s, y) + area.x0, 0, (size_t)(area.x1 - area.x0));
}
