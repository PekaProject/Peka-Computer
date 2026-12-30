#ifndef PEKA_RASTER_H
#define PEKA_RASTER_H

#include <d2_video.h>

/* Indexed color and the upper 16 bits of signed 1.31 depth. Address zero disables a buffer. */
enum {
    D2_R_SPANS = 1, D2_R_TRIANGLES = 2, D2_R_SCALE = 4, D2_R_COVERAGE = 8, D2_R_PROJECT = 16, D2_R_AFFINE = 32,
    D2_R_TRANSFORM = 64, D2_R_LIGHTMAP = 128, D2_R_BLEND = 256, D2_R_PACKED = 512,
    D2_R_RESOLVE = 1024, D2_R_QUADS = 2048, D2_R_SURFACE = 4096, D2_R_SUBPIXEL = 8192, D2_R_COMPOSITE = 16384,
    D2_POINTS_U8N = 1, D2_POINTS_XYZ = 2,
    D2_R_MAX_SPANS = 1024, D2_R_MAX_TRIANGLES = 128, D2_R_MAX_QUADS = 64, D2_R_MAX_PIXELS = 65536
};

typedef struct { int x,y,length; unsigned next; } d2_span;
typedef struct { int x,y; float u,v,inverse_z; } d2_vertex;
typedef struct { d2_vertex p[3]; } d2_triangle;
/* SUBPIXEL samples INDEX8 triangles and quads at pixel centers. */
typedef struct { float x,y,u,v,inverse_z; } d2_subpixel_vertex;
typedef struct { d2_subpixel_vertex p[3]; } d2_subpixel_triangle;
/* Affine triangles use 16.16 UVs, 8.8 lighting and 1.31 depth. */
typedef struct { int x,y,u,v,light,inverse_z; } d2_fixed_vertex;
typedef struct { d2_fixed_vertex p[3]; } d2_affine;
typedef struct { int x,y; unsigned width,height; } d2_blit_rect;
typedef struct { float origin,dx,dy; } d2_plane;

/* Sort active edges by first row and x. Both x and dx use 12.20. Skip ID 0, reserve 1 for the
 * background. Lower priority is closer. */
typedef struct { int x,dx,first,last; unsigned short close,open; } d2_edge;
typedef struct { int priority; unsigned compare_depth; d2_plane inverse_z; unsigned head; } d2_layer;
typedef struct {
    unsigned edges,edge_count,layers,layer_count,spans,capacity;
    unsigned left,top,right,bottom;
} d2_coverage;

/* XYZ vertices, u16 index pairs and signed i32 edges. A negative edge reverses traversal. A
 * point is inside when dot(normal, xyz) >= d. */
typedef struct { unsigned indices,count,clip_mask,plane; } d2_polygon;
typedef struct { d2_plane inverse_z; float nearest; } d2_projection;
typedef struct {
    unsigned vertices,vertex_count,pairs,pair_count,stride;
    unsigned polygons,count,edges,capacity,results;
    unsigned left,top,right,bottom;
    float origin[3],right_axis[3],up_axis[3],forward[3];
    float cx,cy,sx,sy,near_z;
    float clip[4][4];
} d2_project;

/* Input is four bytes (x, y, z, normal index) or three floats. Write x, y, light and inverse_z
 * to d2_fixed_vertex with the specified byte stride. */
typedef struct {
    unsigned points,format,output,stride,normals,normal_count;
    float matrix[3][4],cx,cy,direction[3],diffuse;
    int ambient;
} d2_transform;

typedef struct {
    unsigned size,version,op,width,height;
    unsigned color,depth,texture,tw,th;
    unsigned list,count;
    d2_plane u,v,inverse_z;
    int adjust_u,adjust_v; /* LIGHTMAP uses a texel offset and count as the grid step. */
    unsigned shades; /* D2_R_AFFINE and D2_R_LIGHTMAP take 64 rows of 256 indices, or zero. */
} d2_raster;

/* RESOLVE and COMPOSITE convert an indexed texture to RGBA8 and binary32 depth.
 * Positive signed 16-bit inverse depths index depth_lut. COMPOSITE uses palette alpha. */
typedef struct { unsigned inverse_z,palette,depth_lut; } d2_resolve;

/* QUADS and SURFACE return the number of complete quads consumed, including culled ones.
 * SURFACE requires binary32 depth. FLAT omits the UV pair from each vertex. */
enum { D2_QUAD_CULL=1, D2_QUAD_RGBA=2, D2_QUAD_ALPHA_TEST=4 };
enum {
    D2_SURFACE_CULL=1, D2_SURFACE_FLAT=2, D2_SURFACE_ALPHA_TEST=4,
    D2_SURFACE_WRITE_Z=8, D2_SURFACE_BLEND=16
};
typedef struct { float x,y,z; unsigned material; float u,v; } d2_quad_vertex;
typedef struct {
    unsigned vertices,matrix,v_offsets,channel,flags;
    float scale_u,scale_v,near_z;
} d2_quads;

/* Two indices per byte, left pixel in the low nibble. Palette size is 16 bytes. BLIT clips
 * both rectangles in destination space. TILES includes (x,y) through (w,h) and uses flags>>8
 * fractional UV bits. MAP starts at cell (u,v) with w and h in tiles. MASK reads u masks of w
 * by h bits at src, with right margin v. RECT uses u and v as indices (bit 4 skips the pixel),
 * flags as a 4x4 pattern, du as corner radius and dv for outline (1) or fill (0). */
enum {
    D2_I4_EXPAND=1, D2_I4_BLIT=2, D2_I4_TILES=3, D2_I4_RECT=4,
    D2_I4_MAP=5, D2_I4_MASK=6, D2_I4_LINE=7, D2_I4_ELLIPSE=8
};
typedef struct { int x,y; unsigned mask,inks; } d2_i4_mask;
typedef struct {
    unsigned size,version,op,mode;
    unsigned dst,src,palette,side;
    int x,y,w,h;
    int u,v,du,dv;
    unsigned flags;
    struct { int left,top,right,bottom; } clip;
    struct { unsigned map,bytes,stride,bank,attrs,mask,window; } tiles;
} d2_packed;

static inline int d2_packed_submit(d2_packed *cmd) {
    cmd->size=sizeof(*cmd);
    cmd->version=1;
    cmd->op=D2_R_PACKED;
    return d2_sys(D2_RASTER,D2_ADDR(cmd));
}

/* RGB888 palette with an RGB555 reverse lookup. The A8 mask is optional. */
typedef struct { unsigned palette,lookup,mask,opacity; } d2_blend;

static inline unsigned d2_raster_caps(void) {
    int caps=d2_sys(D2_RASTER,-1);
    return caps<0?0:(unsigned)caps;
}

static inline int d2_raster_submit(d2_raster *cmd) {
    cmd->size=sizeof(*cmd);
    cmd->version=1;
    return d2_sys(D2_RASTER,D2_ADDR(cmd));
}

/* Draw opaque geometry first, then translucent geometry back to front. */
static inline int d2_raster_blend(const d2_raster *cmd,const d2_blend *blend) {
    d2_raster copy=*cmd;
    copy.op|=D2_R_BLEND;
    copy.adjust_u=(int)D2_ADDR(blend);
    return d2_raster_submit(&copy);
}

#endif
