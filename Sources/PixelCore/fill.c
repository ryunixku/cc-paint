//  Flood fill that behaves the way people expect: it stops at small gaps if asked to,
//  and it does not leave a pale ring next to soft-edged lines.

#include "internal.h"

typedef struct { int32_t x, y; } Pt;
typedef struct { Pt *items; size_t count, cap; bool failed; } Stack;

static void push(Stack *s, int32_t x, int32_t y) {
    if (s->count == s->cap) {
        size_t cap = s->cap ? s->cap * 2 : 4096;
        Pt *n = realloc(s->items, cap * sizeof(Pt));
        if (!n) { s->failed = true; return; }
        s->items = n; s->cap = cap;
    }
    s->items[s->count++] = (Pt){x, y};
}

static inline void grow(PCRect *r, int32_t x0, int32_t y, int32_t x1) {
    if (r->x1 <= r->x0) { *r = (PCRect){x0, y, x1, y + 1}; return; }
    if (x0 < r->x0) r->x0 = x0;
    if (x1 > r->x1) r->x1 = x1;
    if (y < r->y0) r->y0 = y;
    if (y + 1 > r->y1) r->y1 = y + 1;
}

/// Span fill over a byte map: spreads through cells equal to `from`, writing `to`.
/// Returns the number of cells changed.
static int64_t span_fill(uint8_t *map, int32_t w, int32_t h, int32_t sx, int32_t sy, uint8_t from, uint8_t to,
                         PCRect *bounds, Stack *st) {
    if (map[(size_t)sy * w + sx] != from) return 0;
    int64_t n = 0;
    st->count = 0;
    push(st, sx, sy);
    while (st->count) {
        Pt p = st->items[--st->count];
        uint8_t *row = map + (size_t)p.y * w;
        if (row[p.x] != from) continue;
        int32_t l = p.x, r = p.x + 1;
        while (l > 0 && row[l - 1] == from) l--;
        while (r < w && row[r] == from) r++;
        memset(row + l, to, (size_t)(r - l));
        n += r - l;
        if (bounds) grow(bounds, l, p.y, r);
        for (int k = -1; k <= 1; k += 2) {
            const int32_t ny = p.y + k;
            if (ny < 0 || ny >= h) continue;
            const uint8_t *nr = map + (size_t)ny * w;
            for (int32_t x = l; x < r; x++) {
                if (nr[x] == from) {
                    push(st, x, ny);
                    while (x < r && nr[x] == from) x++;
                }
            }
        }
    }
    return n;
}

enum { WALL = 0, OPEN = 1, CORE = 2, INSIDE = 255 };

/// Steps from every open cell to the nearest wall, counting diagonals as one step.
/// The edge of the picture does not count as a wall.
static uint8_t *wall_distance(const uint8_t *map, int32_t w, int32_t h) {
    uint8_t *d = malloc((size_t)w * h);
    if (!d) return NULL;
    for (int32_t y = 0; y < h; y++) {
        const uint8_t *m = map + (size_t)y * w;
        uint8_t *r = d + (size_t)y * w, *up = y ? r - w : NULL;
        for (int32_t x = 0; x < w; x++) {
            if (m[x] == WALL) { r[x] = 0; continue; }
            int32_t v = 254;
            if (x) v = pc_mini(v, r[x - 1]);
            if (up) {
                v = pc_mini(v, up[x]);
                if (x) v = pc_mini(v, up[x - 1]);
                if (x + 1 < w) v = pc_mini(v, up[x + 1]);
            }
            r[x] = (uint8_t)(v + 1);
        }
    }
    for (int32_t y = h - 1; y >= 0; y--) {
        uint8_t *r = d + (size_t)y * w, *dn = y + 1 < h ? r + w : NULL;
        for (int32_t x = w - 1; x >= 0; x--) {
            int32_t v = r[x];
            if (!v) continue;
            if (x + 1 < w) v = pc_mini(v, r[x + 1] + 1);
            if (dn) {
                v = pc_mini(v, dn[x] + 1);
                if (x) v = pc_mini(v, dn[x - 1] + 1);
                if (x + 1 < w) v = pc_mini(v, dn[x + 1] + 1);
            }
            r[x] = (uint8_t)v;
        }
    }
    return d;
}

/// Fills from the seed without squeezing through openings narrower than about 2 * gap.
/// Returns 0 when the seed itself sits in a tight spot, so the caller can fall back to a plain fill.
static int64_t gap_fill(uint8_t *map, int32_t w, int32_t h, int32_t sx, int32_t sy, int32_t gap,
                        PCRect *bounds, Stack *st) {
    uint8_t *dist = wall_distance(map, w, h);
    if (!dist) return 0;
    if (dist[(size_t)sy * w + sx] <= gap) { free(dist); return 0; }

    const size_t total = (size_t)w * h;
    // 1. Roomy cells only: these cannot cross a narrow opening.
    for (size_t i = 0; i < total; i++) if (map[i] == OPEN && dist[i] > gap) map[i] = CORE;
    int64_t n = span_fill(map, w, h, sx, sy, CORE, INSIDE, bounds, st);

    // 2. Grow back to the walls, one ring at a time.
    Stack ring = {0};
    for (int32_t y = 0; y < h && !ring.failed; y++) {
        const uint8_t *m = map + (size_t)y * w;
        for (int32_t x = 0; x < w; x++) {
            if (m[x] != INSIDE) continue;
            if ((x && m[x - 1] == OPEN) || (x + 1 < w && m[x + 1] == OPEN) ||
                (y && m[x - w] == OPEN) || (y + 1 < h && m[x + w] == OPEN)) push(&ring, x, y);
        }
    }
    size_t head = 0;
    for (int32_t step = 0; step < gap && !ring.failed; step++) {
        const size_t end = ring.count;
        for (; head < end; head++) {
            const Pt p = ring.items[head];
            for (int32_t k = 0; k < 4; k++) {
                const int32_t x = p.x + (k == 0) - (k == 1), y = p.y + (k == 2) - (k == 3);
                if (x < 0 || y < 0 || x >= w || y >= h) continue;
                uint8_t *c = map + (size_t)y * w + x;
                if (*c != OPEN) continue;
                *c = INSIDE; n++;
                grow(bounds, x, y, x + 1);
                push(&ring, x, y);
            }
        }
    }

    // 3. What is still open next to the fill is either a tight corner, which belongs to this
    //    area, or a passage to somewhere else, which does not. A passage touches another roomy cell.
    enum { TRY = 3, REJECT = 4 };
    for (; head < ring.count && !ring.failed; head++) {
        const Pt p = ring.items[head];
        for (int32_t k = 0; k < 4; k++) {
            const int32_t x = p.x + (k == 0) - (k == 1), y = p.y + (k == 2) - (k == 3);
            if (x < 0 || y < 0 || x >= w || y >= h || map[(size_t)y * w + x] != OPEN) continue;
            PCRect box = {0, 0, 0, 0};
            span_fill(map, w, h, x, y, OPEN, TRY, &box, st);
            bool passage = false;
            for (int32_t yy = box.y0; yy < box.y1 && !passage; yy++) {
                const uint8_t *m = map + (size_t)yy * w;
                for (int32_t xx = box.x0; xx < box.x1; xx++) {
                    if (m[xx] != TRY) continue;
                    if ((xx && m[xx - 1] == CORE) || (xx + 1 < w && m[xx + 1] == CORE) ||
                        (yy && m[xx - w] == CORE) || (yy + 1 < h && m[xx + w] == CORE)) { passage = true; break; }
                }
            }
            n += span_fill(map, w, h, x, y, TRY, passage ? REJECT : INSIDE, passage ? NULL : bounds, st);
            if (passage) continue;
        }
    }
    free(ring.items);
    free(dist);
    return n;
}

int64_t pc_flood(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, int32_t seedX, int32_t seedY,
                 int32_t tolerance, int32_t gap, uint8_t *cov, PCRect *bounds) {
    PCRect box = {0, 0, 0, 0};
    if (bounds) *bounds = box;
    if (seedX < 0 || seedY < 0 || seedX >= w || seedY >= h) return 0;
    const uint32_t seed = *(const uint32_t *)((const uint8_t *)px + (size_t)seedY * strideBytes + (size_t)seedX * 4);

    for (int32_t y = 0; y < h; y++) {
        const uint32_t *p = (const uint32_t *)((const uint8_t *)px + (size_t)y * strideBytes);
        uint8_t *m = cov + (size_t)y * w;
        for (int32_t x = 0; x < w; x++) m[x] = pc_distance(p[x], seed) <= tolerance ? OPEN : WALL;
    }

    Stack st = {0};
    int64_t n = 0;
    if (gap > 0) n = gap_fill(cov, w, h, seedX, seedY, gap, &box, &st);
    if (n == 0) { box = (PCRect){0, 0, 0, 0}; n = span_fill(cov, w, h, seedX, seedY, OPEN, INSIDE, &box, &st); }
    free(st.items);

    const size_t total = (size_t)w * h;
    for (size_t i = 0; i < total; i++) if (cov[i] != INSIDE) cov[i] = 0;
    if (bounds) *bounds = box;
    return n;
}

/// The colour near (x, y) that differs most from `from`: the best guess for the line being filled up to.
static uint32_t farthest(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, int32_t x, int32_t y,
                         uint32_t from, int32_t *distance) {
    int32_t best = -1;
    uint32_t c = from;
    for (int32_t yy = pc_maxi(0, y - 2); yy <= pc_mini(h - 1, y + 2); yy++) {
        const uint32_t *p = (const uint32_t *)((const uint8_t *)px + (size_t)yy * strideBytes);
        for (int32_t xx = pc_maxi(0, x - 2); xx <= pc_mini(w - 1, x + 2); xx++) {
            const int32_t d = pc_distance(p[xx], from);
            if (d > best) { best = d; c = p[xx]; }
        }
    }
    *distance = best;
    return c;
}

void pc_flood_soften(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, uint32_t seedColor,
                     uint8_t *cov, PCRect *bounds, int32_t reach) {
    if (bounds->x1 <= bounds->x0) return;
    Stack add = {0};
    for (int32_t ring = 0; ring < reach; ring++) {
        const PCRect b = pc_clip((PCRect){bounds->x0 - 1, bounds->y0 - 1, bounds->x1 + 1, bounds->y1 + 1}, w, h);
        add.count = 0;
        for (int32_t y = b.y0; y < b.y1; y++) {
            const uint8_t *m = cov + (size_t)y * w;
            for (int32_t x = b.x0; x < b.x1; x++) {
                if (m[x]) continue;
                int32_t near = 0;
                if (x) near = pc_maxi(near, m[x - 1]);
                if (x + 1 < w) near = pc_maxi(near, m[x + 1]);
                if (y) near = pc_maxi(near, m[x - w]);
                if (y + 1 < h) near = pc_maxi(near, m[x + w]);
                if (near > 8) push(&add, x, y);
            }
        }
        if (add.failed || add.count == 0) break;
        // Two passes, so pixels added in this ring do not influence each other.
        size_t kept = 0;
        for (size_t i = 0; i < add.count; i++) {
            const Pt p = add.items[i];
            const uint32_t c = *(const uint32_t *)((const uint8_t *)px + (size_t)p.y * strideBytes + (size_t)p.x * 4);
            int32_t far = 0;
            farthest(px, strideBytes, w, h, p.x, p.y, seedColor, &far);
            const int32_t v = far > 0 ? 255 - pc_distance(c, seedColor) * 255 / far : 0;
            if (v > 8) { add.items[kept++] = p; cov[(size_t)p.y * w + p.x] = (uint8_t)pc_mini(v, 254); }
        }
        if (kept == 0) break;
        for (size_t i = 0; i < kept; i++) grow(bounds, add.items[i].x, add.items[i].y, add.items[i].x + 1);
    }
    free(add.items);
}

static inline int32_t channel(uint32_t c, int32_t shift) { return (int32_t)((c >> shift) & 0xFF); }

void pc_fill_apply(uint32_t *dst, const uint32_t *base, int32_t strideBytes, const uint8_t *cov, int32_t covStride,
                   PCRect area, uint32_t seedColor, uint32_t colorA, uint32_t colorB, int32_t kind,
                   float x0, float y0, float x1, float y1) {
    const float dx = x1 - x0, dy = y1 - y0;
    const float len2 = dx * dx + dy * dy;
    const float inv = len2 > 1e-6f ? 1.f / len2 : 0.f;
    const float invLen = len2 > 1e-6f ? 1.f / sqrtf(len2) : 0.f;
    uint32_t ramp[1025];
    for (int i = 0; i <= 1024; i++) {
        uint32_t c = 0xFF000000u;
        for (int32_t sh = 0; sh <= 16; sh += 8) {
            const float a = (float)channel(colorA, sh), b = (float)channel(colorB, sh);
            c |= (uint32_t)(a + (b - a) * (float)i / 1024.f + 0.5f) << sh;
        }
        ramp[i] = c;
    }
    for (int32_t y = area.y0; y < area.y1; y++) {
        uint32_t *d = (uint32_t *)((uint8_t *)dst + (size_t)y * strideBytes);
        const uint32_t *b = (const uint32_t *)((const uint8_t *)base + (size_t)y * strideBytes);
        const uint8_t *m = cov + (size_t)y * covStride;
        const float py = (float)y + 0.5f - y0;
        for (int32_t x = area.x0; x < area.x1; x++) {
            const int32_t a = m[x];
            if (!a) { d[x] = b[x]; continue; }
            uint32_t f = colorA | 0xFF000000u;
            if (kind != PCFillSolid) {
                const float px = (float)x + 0.5f - x0;
                const float u = kind == PCFillLinear ? (px * dx + py * dy) * inv : sqrtf(px * px + py * py) * invLen;
                f = ramp[(int32_t)(pc_clampf(u, 0.f, 1.f) * 1024.f)];
            }
            if (a == 255) { d[x] = f; continue; }
            // A soft-edge pixel is part old background, part line. Swap only the background share.
            uint32_t out = 0xFF000000u;
            for (int32_t sh = 0; sh <= 16; sh += 8) {
                const int32_t v = channel(b[x], sh) + (channel(f, sh) - channel(seedColor, sh)) * a / 255;
                out |= (uint32_t)pc_maxi(0, pc_mini(255, v)) << sh;
            }
            d[x] = out;
        }
    }
}
