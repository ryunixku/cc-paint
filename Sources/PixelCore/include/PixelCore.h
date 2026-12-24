//  PixelCore: the hot loops of the drawing engine.
//
//  Every colour buffer is 8-bit BGRA in memory, which reads as 0xAARRGGBB in a
//  native little-endian uint32_t. The canvas itself is always opaque.
//  Every function clips to the buffer it is given, so callers may pass any
//  coordinates without risking an out-of-bounds write.

#ifndef PIXELCORE_H
#define PIXELCORE_H

#include <stdbool.h>
#include <stdint.h>

/// Half-open integer rectangle: x0 <= x < x1, y0 <= y < y1.
typedef struct {
    int32_t x0, y0, x1, y1;
} PCRect;

/// Coverage collected while one stroke is being drawn.
typedef struct {
    uint8_t *mask;       ///< How strongly the stroke covers each pixel (0...255).
    uint32_t *tint;      ///< Optional colour per pixel, for multi-coloured brushes. May be NULL.
    int32_t width, height;
    int32_t maskStride;  ///< Bytes per mask row.
    int32_t tintStride;  ///< Bytes per tint row.
} PCStroke;

typedef enum { PCTextureNone = 0, PCTextureCrayon = 1, PCTexturePencil = 2, PCTextureCloud = 3 } PCTexture;
typedef enum { PCBlendNormal = 0, PCBlendMultiply = 1 } PCBlend;

/// Turns raw coverage into the look of a particular brush.
typedef struct {
    float alpha[256];    ///< Opacity for each coverage level.
    float white[256];    ///< How far the colour is pushed towards white (used by the glow brush).
    int32_t texture;     ///< PCTexture
    int32_t blend;       ///< PCBlend
    float lift;          ///< See-through ink only darkens, so it would vanish on dark surfaces. This much of it covers them instead (0...1).
} PCStyle;

// MARK: Strokes

typedef enum {
    PCMarkLine = 0,      ///< A round line from one point to the next. The radius may change along the way. `a` is the share of the radius that is fully covered (1 = crisp edge).
    PCMarkHair = 1,      ///< One hair of an oil brush. Hairs with a higher `number` (1...255) stay on top for the whole stroke, so neighbours keep clean edges. Needs a tint plane.
    PCMarkNib = 2,       ///< A line drawn with a flat nib held at angle `b`, like a calligraphy pen. `a` is the thickness of the nib.
    PCMarkDot = 3,       ///< A small dot of strength `a` that builds up where dots overlap (spray).
    PCMarkSparkle = 4,   ///< A four-pointed sparkle turned by `a`.
    PCMarkPixels = 5,    ///< Hard pixels with no smoothing, `number` wide, for pixel art.
} PCMarkKind;

/// One touch of the brush, waiting to be laid down.
typedef struct {
    PCRect box;          ///< Every pixel it can reach.
    float x0, y0, r0, x1, y1, r1;
    float a, b;
    int32_t kind;        ///< PCMarkKind
    int32_t number;
    uint32_t color;
} PCMark;

/// The whole pixels covered by a box, clipped to a picture of the given size. Safe for any numbers.
PCRect pc_box(float x0, float y0, float x1, float y1, int32_t w, int32_t h);
/// False when the mark surely leaves the tile alone.
bool pc_mark_reaches(const PCMark *mark, PCRect tile);
/// Adds marks to the part of the stroke inside `tile` and returns the pixels that changed.
/// Different tiles may be worked on at the same time.
PCRect pc_lay_marks(const PCStroke *s, PCRect tile, const PCMark *marks, int32_t count);

/// Paints the collected stroke over `base` and writes the result to `dst`.
void pc_composite(uint32_t *dst, const uint32_t *base, int32_t strideBytes, const PCStroke *s, PCRect area,
                  uint32_t color, float opacity, const PCStyle *style);
/// Forgets the collected coverage inside `area`.
void pc_stroke_clear(PCStroke *s, PCRect area);

// MARK: Fill

/// Finds the connected area around the seed whose colour is close to the seed's.
/// Writes 255 to `cov` for every pixel inside. Returns the number of pixels found.
/// When `gap` > 0, openings up to about 2 * gap pixels wide are treated as closed.
int64_t pc_flood(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, int32_t seedX, int32_t seedY,
                 int32_t tolerance, int32_t gap, uint8_t *cov, PCRect *bounds);
/// Extends a fill under the soft edge of the lines around it, so no pale halo is left behind.
void pc_flood_soften(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, uint32_t seedColor,
                     uint8_t *cov, PCRect *bounds, int32_t reach);

typedef enum { PCFillSolid = 0, PCFillLinear = 1, PCFillRadial = 2 } PCFillKind;
/// Colours the area described by `cov`. Gradients run from (x0,y0) to (x1,y1).
void pc_fill_apply(uint32_t *dst, const uint32_t *base, int32_t strideBytes, const uint8_t *cov, int32_t covStride,
                   PCRect area, uint32_t seedColor, uint32_t colorA, uint32_t colorB, int32_t kind,
                   float x0, float y0, float x1, float y1);

// MARK: Whole-buffer helpers

/// Makes paper-coloured pixels transparent, with clean soft edges. `px` is BGRA premultiplied.
void pc_paper_to_clear(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, uint32_t paper, int32_t tolerance);
/// True when both buffers hold the same pixels inside `area`.
bool pc_same_pixels(const uint32_t *a, const uint32_t *b, int32_t strideBytes, PCRect area);
/// Forces every pixel to be opaque by laying it over `paper`.
void pc_flatten(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h, uint32_t paper);
/// True when any pixel is not fully opaque.
bool pc_has_alpha(const uint32_t *px, int32_t strideBytes, int32_t w, int32_t h);
/// BGRA rows to packed BGR rows, as used by 24-bit Windows bitmaps.
void pc_pack_bgr24(const uint32_t *src, uint8_t *dst, int32_t count);
/// Lays a partly see-through picture (BGRA, colours not premultiplied) over a solid one, with its corner at (dx, dy).
void pc_lay_over(uint32_t *dst, int32_t strideBytes, int32_t w, int32_t h, const uint32_t *src, int32_t sw, int32_t sh,
                 int64_t dx, int64_t dy);
/// Marks every pixel in `r` as fully solid. `r` must lie inside the picture.
void pc_make_solid(uint32_t *px, int32_t strideBytes, PCRect r);
void pc_invert(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h);
void pc_grayscale(uint32_t *px, int32_t strideBytes, int32_t w, int32_t h);

#endif
