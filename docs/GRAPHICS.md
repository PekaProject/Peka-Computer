# M1 video outputs

English · [Русский](ru/GRAPHICS.md)

Onboard M1 graphics provides one output. D2 Graphics adds a second. A host can show one frame on multiple displays connected to the same output.

## Programming the card

[D2 Graphics](RASTER.md) adds port 36 for indexed textures and depth buffers in application memory. Check `d2_raster_caps()` before using it. Presentation works the same on both cards.

The [SDK](../computer/sdk/include/d2_video.h) sends a 48-byte `d2_video` to port 34. Its twelve little-endian 32-bit words are `size, version, op, output, x, y, w, h, src, a, b, c`. Set size to 48 and version to 1. Coordinates x and y are signed and start at the top left. Units are pixels except for monitor sizes in blocks.

`d2_mode_info` reports the output count in `a`. Outputs are 0 and 1. Onboard graphics returns -1 for output 1. Success returns 0, end of list -1, invalid parameters -2 and insufficient sprite memory -7. The focus query returns an output number.

| Op | SDK | Behavior |
| --- | --- | --- |
| 1 | `d2_text_screen` | Present 80×25 two-byte cells at 640×400. The low byte selects a glyph, the high byte holds two four-bit colors. Up to 256 glyphs of 8×16 pixels and 16 RGB colors. A negative coordinate hides the caret |
| 2 | `d2_video_mode` | Set a mode, clear video memory to black and hide the pointer |
| 3 | `d2_rect` | Fill a rectangle in RGBA, red in the low byte |
| 4 | `d2_copy_rect` | Copy within one output, allowing overlap |
| 5 | `d2_upload` | Upload RGBA with a byte stride. Zero means tightly packed rows |
| 6 | `d2_sprite` | Upload one of 32 shared sprites up to 128×128, 512 KiB total. Size 0×0 releases a slot |
| 7 | `d2_draw` | Clip a sprite to the screen and blend using alpha and global opacity 0-255 |
| 8 | `d2_cursor` | Set a sprite and hotspot. Slot -1 hides it. Preserve the underlying pixels |
| 9 | `d2_show` | Publish changed video memory. Calling again with no changes produces no frame |
| 10 | `d2_mode_info` | Query width, height, output count, mode count and sprite memory limit by zero-based mode index |
| 11 | `d2_output_frame` | Send a snapshot to one output as RGBA or INDEX8 with a palette, using port 26's layout |
| 12 | `d2_monitor_info` | Get the display rectangle in blocks by zero-based external display index |
| 13 | `d2_video_focus` | Return the output receiving clicks, or 0 without focus |
| 14 | `d2_unicode_screen` | Present a grid of 16-byte `d2_cell` entries, a local font and 16 RGB palette entries |
| 15 | `d2_pointer_sprite` | Set the shared mouse pointer and hotspot in the sprite. Slot -1 hides it |
| 16 | `d2_charset` | Map glyphs to Unicode, up to 256 entries per output |

[Modes](../computer/machine/video.lua) in enumeration order are 320×200, 320×240, 400×300, 512×384, 640×400, 640×480, 800×500, 960×600, 1024×640, 128×128 and 204×128.

Fill, copy and upload rectangles must fit entirely on screen. The card allocates memory on demand. A 1024×640 RGBA buffer uses 2,621,440 bytes per output plus a separate snapshot and any host texture. Switching applications resets video memory and sprites.

Presenting the primary output yields `frame`. Read the second with `pc:output(1)` without advancing the first output's counter. Port 34 charges by size and carries remaining cost into the next slice. Text mode redraws changed rows and rows containing the caret.

## Mouse pointer

Op 8 composites the sprite into the published frame for every display. Op 15 leaves the image untouched so the host can move the pointer while the guest sleeps. Upload it with `d2_sprite`, select `d2_pointer_sprite(slot, hot_x, hot_y)` and enable `d2_pointer_mode(11, 100)`.

## Text and font ROM

`d2_text_grid` takes columns and rows. The 8×16 cell grid must fit a supported mode exactly. For example, 40×15 gives 320×240. `d2_text_screen` and `d2_unicode_screen` choose 80×25. Supply 1-256 glyphs at 16 bytes each. For console output use `d2_charset` to send 32-bit Unicode values in glyph order without changing any pixels. See the [sample kernel](../computer/examples/kernel/main.c).

[Port 38](ABI.md) takes a `d2_glyph` address from [d2_video.h](../computer/sdk/include/d2_video.h). The first unsigned word is a Unicode scalar. The next 32 bytes hold 16 pairs of masks, high bit on the left. A narrow glyph occupies the left half. The return value is the cell width, 0 for combining marks or 1 or 2 for ordinary glyphs. An invalid scalar or buffer returns -2.

Op 14 reads four 32-bit fields per cell. `symbol` is a Unicode scalar or `D2_LOCAL | index` in the local 8×16 font. Set `D2_WIDE` in both cells of a wide character and `D2_TRAIL` in the right cell. `mark` is a combining mark or zero. `fg` and `bg` accept `0xRRGGBB` or `D2_INDEX | index`. Store `D2_BOLD`, `D2_DIM`, `D2_ITALIC`, `D2_UNDERLINE` and `D2_STRIKE` in `fg`.

## Testing

`task test -- --suites graphics` checks pixels, modes, pointers, blending, errors, isolated outputs and cost.
