#ifndef PEKA_FIXED_H
#define PEKA_FIXED_H

#include "d2.h"

/* Optional M1 acceleration for 16.16 register operations. See docs/FIXED.md for the guest layout. */
enum {
    D2_FX_VERSION=1, D2_FX_LIMIT=512, D2_FX_BINDINGS=1024,
    D2_FX_MIN=1, D2_FX_MAX, D2_FX_MID, D2_FX_FLOOR, D2_FX_CEIL, D2_FX_ABS, D2_FX_SIGN,
    D2_FX_SQRT, D2_FX_SIN, D2_FX_COS, D2_FX_ATAN2,
    D2_FX_NEXT, D2_FX_PAIRS, D2_FX_VALUES, D2_FX_RANDOM, D2_FX_APPEND, D2_FX_EACH, D2_FX_INEXT,
    D2_FX_AND=20, D2_FX_OR, D2_FX_XOR, D2_FX_SHL, D2_FX_SHR, D2_FX_LSHR,
    D2_FX_ROL, D2_FX_ROR, D2_FX_NOT=29, D2_FX_GET, D2_FX_PUT,
    D2_FX_READ8, D2_FX_READ16, D2_FX_READ32, D2_FX_WRITE8, D2_FX_WRITE16, D2_FX_WRITE32,
    D2_FX_TILE_LINE=40, D2_FX_SPRITE, D2_FX_BLIT,
    D2_FX_RECT, D2_FX_RECT_FILL, D2_FX_OVAL, D2_FX_OVAL_FILL, D2_FX_CIRCLE, D2_FX_CIRCLE_FILL,
    D2_FX_REMAP, D2_FX_TEXT, D2_FX_PATTERN, D2_FX_TILE, D2_FX_ATTR,
    D2_FX_SAMPLE, D2_FX_STORE, D2_FX_CURSOR_TAG=18
};

/* Guest-defined encoding and glyphs. The high bit of each of the 256 masks defers to the
 * interpreter. */
typedef struct {
    unsigned width,height,advance,line,masks,cursor;
} d2_fx_font;

/* Square I4 surface with byte-sized clip bounds and an int16 camera. Addresses and function
 * IDs belong to the caller. */
typedef struct {
    unsigned side,pixels,palette,clip,camera,pen,pattern;
    unsigned tiles; /* d2_packed with atlas, UV and map parameters */
    unsigned font;  /* optional d2_fx_font */
} d2_fx_surface;

typedef struct {
    unsigned size,version,frame,limit,stack_end,memory,bindings,index_key,surface,io;
    unsigned sine,arctan,next_fn,random_state,open_top,more;
} d2_fx;

static inline int d2_fx_available(void) {
    return d2_sys(D2_FIXED,-1)==D2_FX_VERSION;
}

/* Returns the instruction count. Leave frame and PC at the first instruction that needs the
 * interpreter. */
static inline int d2_fx_run(d2_fx *q) {
    q->size=sizeof(*q);
    q->version=D2_FX_VERSION;
    return d2_sys(D2_FIXED,(int)(__UINTPTR_TYPE__)q);
}
#endif
