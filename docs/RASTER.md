# D2 Graphics

English · [Русский](ru/RASTER.md)

D2 Graphics adds a [second output](GRAPHICS.md) and a rasterizer on port 36. Results stay in program memory until the guest presents them. The rasterizer runs on the host CPU under LuaJIT.

The factory configuration includes the card. Onboard M1 graphics has no port 36. Check `D2_VIDEO_RASTER` before use.

## A C example

The [textured cube](../computer/examples/cube.c) draws 12 triangles per call. Build it with [d2cc](https://github.com/PekaProject/D2/blob/main/docs/D2CC.md) and run it with LuaJIT.

```sh
task cc -- computer/examples/cube.c -o build/cube.d2 --ram 524288
task run -- build/cube.d2
```

Include [d2_raster.h](../computer/sdk/include/d2_raster.h), check the relevant bit in `d2_raster_caps()` and zero unused fields. For 320×200, set a palette with `d2_palette`, draw the scene and call `d2_present8`. The application clears both color and depth.

```c
if (!(d2_raster_caps() & D2_R_TRIANGLES)) return 1;
d2_raster cmd = {
    .op = D2_R_TRIANGLES, .width = 320, .height = 200,
    .color = D2_ADDR(color), .depth = D2_ADDR(depth),
    .texture = D2_ADDR(texture), .tw = 32, .th = 32,
    .list = D2_ADDR(triangles), .count = 12
};
if (d2_raster_submit(&cmd) < 0) return 2;
return d2_present8(color);
```

## Port 36

The [bus descriptor](HARDWARE.md) contains `D2_VIDEO_RASTER` (256). `d2_sys(D2_RASTER,-1)` returns a separate operation mask, currently 32767. The card mask on the bus remains 511. A missing card or missing `D2_IO_VIDEO` permission returns -1, which `d2_raster_caps()` maps to 0.

[I4 surfaces](#i4-surfaces) have their own descriptor. Other calls take the address of a `d2_raster` with 24 little-endian 32-bit words. `d2_raster_submit` sets size 96 and version 1. Coordinates start at the top left. Submit one operation per command.

| Byte offset | Fields | Meaning |
| --- | --- | --- |
| 0-19 | `size, version, op, width, height` | Destination from 1×1 to 640×480 |
| 20-39 | `color, depth, texture, tw, th` | Buffer addresses and texture dimensions. Rows have no padding |
| 40-47 | `list, count` | Input address and element count or grid spacing |
| 48-83 | `u, v, inverse_z` | Three binary32 `d2_plane` values evaluated as `origin + dx*x + dy*y` |
| 84-95 | `adjust_u, adjust_v, shades` | Texture offsets and shade table address |

Buffers use positive addresses in the caller's RAM. Zero disables a buffer. In INDEX8 mode, color and texture use one palette index per pixel. Textures can reach 2048×2048. Indexed depth is a signed two-byte value. For triangles, larger values are nearer and the last pixel wins a tie. The shade table contains 64 rows of 256 indices.

Keep inputs, commands and results separate. Color and depth cannot overlap each other or the active texture. Invalid addresses, parameters or limits return -2 before the card writes results. Split large draws into batches. The limit is 65,536 pixels per draw and 640×480 for the raster target, independent of display resolution.

## Operations

| SDK bit and name | Input | Success |
| --- | --- | --- |
| 1 `D2_R_SPANS` | `d2_span` list, UV and inverse depth planes | 0, color or depth or both |
| 2 `D2_R_TRIANGLES` | `d2_triangle` array | 0, perspective texture with depth testing |
| 4 `D2_R_SCALE` | `d2_blit_rect` array | 0, scaled texture copies |
| 8 `D2_R_COVERAGE` | `d2_coverage` | Visible span count |
| 16 `D2_R_PROJECT` | `d2_project` | Projected edge count |
| 32 `D2_R_AFFINE` | `d2_affine` array | 0, affine texture with depth testing |
| 64 `D2_R_TRANSFORM` | `d2_transform` and vertex count | 0, screen coordinates, light and depth |
| 128 `D2_R_LIGHTMAP` | Light grid and texel spacing | 0, shaded texture |
| 1024 `D2_R_RESOLVE` | `d2_resolve`, indices and inverse depth | 0, color and binary32 depth |
| 2048 `D2_R_QUADS` | `d2_quads` and quad count | Number of quads consumed |
| 4096 `D2_R_SURFACE` | `d2_quads`, RGBA8 and binary32 depth | Number of quads consumed |
| 16384 `D2_R_COMPOSITE` | `d2_resolve`, RGBA8 palette | 0, blended color and binary32 depth |

### Projected quads

For `D2_R_QUADS` and `D2_R_SURFACE`, point `list` at a `d2_quads` and set `count` to 1-64. Four consecutive 24-byte vertices form triangles 0-2-1 and 2-0-3. Multiply (X,Y,Z,1) by the row-major 4×4 matrix, divide X and Y by W and truncate screen coordinates toward zero. Flag 1 culls negative signed screen areas. Input floats and scaled indexed UVs must have magnitude at most 10⁸, with `near_z` positive.

The result counts complete quads, including culled ones. Retry the remaining suffix. On zero, draw the first quad separately. A crossing of Z=0, W below 10⁻⁸, coordinates outside ±4096 or the pixel limit can stop a batch. SURFACE and subpixel QUADS clip convex faces at Z=0 before division, allow coordinates up to ±2²⁰ and can count exact spans for the first visible face. Cost is 24 per checked vertex and 24 per consumed quad plus triangle coverage. RGBA uses clipped bounding rectangles unless exact spans are counted.

- INDEX8 QUADS uses `min(1, near_z/W)` for inverse depth. Multiply UV by `scale_u, scale_v` to get texels. Optional `v_offsets` holds 256 signed 32-bit V offsets, indexed by byte `channel` (0-3) of `material`.
- `D2_QUAD_RGBA` draws an overlay with `depth=0`. Both RGBA modes require `v_offsets=0`. They sample a repeating RGBA8 texture at pixel centers, multiply by the first vertex color of each triangle and round down after division by 256. Flag 4 discards alpha below 128. Output alpha is 255.
- SURFACE tests binary32 depth. Interpolate Z/W and 1/W, then divide to recover Z. Accept 0 ≤ Z ≤ stored depth. Flag 8 writes depth. Flag 16 blends RGB as `dst + floor(alpha * (src - dst) / 256)`. Flag 2 selects flat color with 16-byte XYZ, RGBA vertices. Clear `texture, tw, th` for flat color or depth only. For depth only, also clear `color`, set flag 8 and clear flags 4 and 16.

### Subpixel coverage

Combine `D2_R_SUBPIXEL` (8192) only with INDEX8 QUADS or TRIANGLES. Use it on both sides of a shared edge. Both sample at (x+0.5, y+0.5) with the top-left rule. QUADS keeps binary64 intermediates through clipping and division. TRIANGLES takes `d2_subpixel_triangle` with binary32 X and Y within ±4096. UV and depth are unchanged.

### Resolve to RGBA and binary32

For `D2_R_RESOLVE` and `D2_R_COMPOSITE`, use an INDEX8 `texture`, RGBA8 `color` and binary32 `depth`. Clear `tw, th, count`. Point `list` at a `d2_resolve` with signed 16-bit inverse depths, a 256-entry RGBA8 palette and a 32,768-entry binary32 depth table. Each pixel costs one unit.

Positive inverse depth indexes the table. Write color and depth if the lookup value is at most the stored depth. COMPOSITE skips zero palette alpha A, otherwise blending RGB as `floor((A*src + (255-A)*dst + 127)/255)` with output alpha 255.

### Translucent textures

Check `D2_R_BLEND` (256) and call `d2_raster_blend(&cmd,&blend)` with `TRIANGLES`, `AFFINE` or `SCALE`. The SDK copies the command, sets the flag in `op` and passes the address of `d2_blend` in `adjust_u`.

The four words of `d2_blend` are in this order.

| Field | Contents |
| --- | --- |
| `palette` | Address of 256 RGB888 triples shared between texture and display |
| `lookup` | Address of 32768 palette indices keyed by RGB555, red in the high bits |
| `mask` | Address of an A8 plane with one byte per texel, or 0 for an opaque texture |
| `opacity` | Global opacity 0-255 |

Rebuild the reverse lookup only when the palette changes. AFFINE applies lighting first. The card multiplies mask by opacity, divides by 255 with rounding and blends RGB. Zero leaves color and depth intact. At 255 it writes the source index and depth. Intermediate values test depth without writing it. Draw opaque surfaces first, then translucent ones from back to front.

### Triangles and scaling

`TRIANGLES` and `AFFINE` take 1-128 triangles with three vertices each. Specify `color`, `depth` or both. By default, integer x and y range from -4096 to 4096. The card clips to the screen, includes the top and left edges and skips degenerate triangles. The area estimate includes rounding slack and can require a smaller batch.

- `d2_vertex` takes 20 bytes. UV values are in texels with absolute magnitude up to 10⁸, `inverse_z` from 10⁻⁸ to 1. All three are binary32. Interpolate `u/z`, `v/z` and `1/z`, then divide the first two by the third before sampling.
- `d2_fixed_vertex` takes 24 bytes. UV is 16.16, light 8.8 and inverse depth 1.31. Coordinates interpolate linearly. Light bits 8-13 select the `shades` row. Pass 0 for no table.
- `SCALE` copies the whole texture to each of 1-128 rectangles with nearest-neighbor sampling and clipping. Each axis has length 1-4096 and origin -4096 to 4096. Output is `color` only.

### Surfaces

For `SPANS` set `count=0` and `list` to the first `d2_span`. Its four words hold x, y, positive length and a next pointer or 0. Every span must fit the screen. The limit of 1024 entries includes repeated visits.

The planes hold `u/z`, `v/z` and `1/z`. Add 16.16 offsets `adjust_u` and `adjust_v` after division. Perspective division runs at the ends of segments up to eight pixels long. Coordinates interpolate between them. Either color or depth can be disabled. Unconditional depth writes suit presorted geometry.

`PROJECT` and `COVERAGE` both use `count=0` and point `list` at the operation parameters. Clipping includes `left` and `top` and excludes `right` and `bottom`.

1. For `d2_project` supply up to 65,536 binary32 xyz vertices and 131,072 pairs of vertex indices. The first four bytes of each pair contain two u16 indices. Stride is 4-128 bytes. A convex `d2_polygon` references 3-256 signed pair numbers. A negative number reverses direction. Reserve pair zero and count from one when all edges need to be reversible.
2. `plane` points to four binary32 values `nx, ny, nz, d` defining `n·p = d`. Four bits in `clip_mask` enable left, right, top and bottom clipping planes. Inside means `n·p >= d`. Set the origin, camera axes, center, scales of at least 0.001 and a `near_z` of at least 0.000001.
3. Allocate one `d2_projection` per face for 1-1022 faces. Each receives its inverse depth plane and closest value. `edges` receives up to `capacity` edges, at most 2048. Face layers start at 2. Face traversal and sorting have a 65,536-unit budget.
4. For `d2_coverage` prepare 2-1024 `d2_layer` entries. Layer 0 is skipped, 1 is background. Lower `priority` is closer. On equal priority, `compare_depth` compares inverse depth planes and uses the x slope for close values.
5. A `d2_edge` holds x and row step in 12.20, inclusive first and last rows and the closing and opening layers. Sort by first row and x or pass `PROJECT` output directly. Allow 1-8192 entries in `spans`. Each layer's `head` receives its first span address or 0 if hidden. Traversal and sorting cost at most 131,072 units.
6. Select a texture for each visible layer and send its `head` and planes to `SPANS`. Projection, coverage and shading also work independently.

### Vertices and lighting

`TRANSFORM` takes 1-2048 points. `D2_POINTS_XYZ` stores three binary32 values. `D2_POINTS_U8N` stores four bytes for x, y, z and a normal index. The 3×4 matrix is row-major. Divide transformed x and y by z and add `cx` and `cy`. The program must clip at the near plane and ensure `0 < 1/z < 1`.

U8N accepts up to 256 normals of three binary32 values each. Add to `ambient` the integer part of `diffuse` times the nonnegative part of the dot product with `direction`. Without normals, use `ambient`. Results go to `x, y, light, inverse_z` in a `d2_fixed_vertex` array of stride 24-128. UV and extra fields stay intact.

`LIGHTMAP` reads a grid of 32-bit values from 0 to 16383 at `list`. Spacing `b=count` is 2, 4, 8 or 16. The grid is `(width/b+1) × (height/b+1)`. Dimensions and offsets are multiples of the spacing. Offsets here are whole texels. The source repeats on both axes. Interpolate light vertically, then right to left with the step rounded down. `shades` is required and output is `color` only.

## Execution and tests

Long calls yield to other computers between batches. The caller receives a reply after the operation finishes. Both validation and drawing consume budget. [Hibernation](ARCHITECTURE.md#d2h6-snapshots) finishes the single active batch and saves its unpaid cost.

`task test -- --suites raster` checks commands, partial slices, two machines and snapshot restore.

## I4 surfaces

Check `D2_R_PACKED` (512) in `d2_raster_caps()`. The [SDK](../computer/sdk/include/d2_raster.h) function `d2_packed_submit` sets size 112, version 1 and opcode 512. Success returns 0 and bad arguments return -2. Addresses and sizes are in bytes. Use an even square side from 8 to 256 pixels. Rows are contiguous. The left pixel occupies the low nibble.

| Offset | Fields |
| --- | --- |
| 0-15 | `size, version, op, mode` |
| 16-31 | `dst, src, palette, side` |
| 32-47 | `x, y, w, h` |
| 48-63 | `u, v, du, dv` |
| 64 | `flags` |
| 68-83 | `clip.left, top, right, bottom` in destination coordinates with exclusive right and bottom edges |
| 84-111 | `tiles.map, bytes, stride, bank, attrs, mask, window` |

| `mode` | Operation |
| --- | --- |
| `D2_I4_EXPAND` | Expand all of `src` to a separate INDEX8 `dst` through the 16-byte `palette`, without clipping |
| `D2_I4_BLIT` | Scale source `u,v,du,dv` into `x,y,w,h`. Bits 0 and 1 of `flags` mirror X and Y |
| `D2_I4_TILES` | Textured segment from `x,y` through `w,h` inclusive. Start UV at `u,v` and advance `du,dv` per pixel. `flags >> 8` specifies 0-16 fractional bits |
| `D2_I4_RECT` | Rectangle with corner radius `du`. `dv=1` draws the outline and 0 fills |
| `D2_I4_MAP` | Draw `w × h` map cells from cell `u,v` at `x,y` |
| `D2_I4_MASK` | Up to 128 `d2_i4_mask` records at `src`. Count in `u`, right margin 0-8 in `v` and `w × h` mask up to 32 bits |
| `D2_I4_LINE` | Line from `x,y` through `w,h` inclusive. Both segment modes allow up to 4096 points |
| `D2_I4_ELLIPSE` | Ellipse in `x,y,w,h`. Integer center x rounded either way in `du` and fill mode as for rectangles in `dv` |

Bit 4 of a drawing index skips the write. For shapes and solid lines, `flags` holds a 4×4 pattern from bit 15 at the top left to bit 0. Zero selects `u` and one selects `v`. Mask pixels run in row order from bit `w*h-1`. The four `inks` bytes from low to high are background and pen for pattern zero, then background and pen for one.

`TILES` and `MAP` require a 128×128 surface. `src` contains 16×16 tiles of 8×8 pixels. The tile number address in the map is `(row*stride + col) XOR bank`. Tile zero is visible with flag bit 0. For a nonzero `mask` at least one of its bits must also be set in the tile's `attrs` byte. For segments the four `window` bytes hold X and Y masks and X and Y cell offsets. Clipping preserves the UV step.
