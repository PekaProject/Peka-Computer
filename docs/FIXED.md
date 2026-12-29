# Port 45. Fixed-point register operations

English · [Русский](ru/FIXED.md)

The M1 can run short stretches of register code in a task's RAM. This optional device uses a regular `sys` call and the standard [D2IR instruction set](https://github.com/PekaProject/D2/blob/main/docs/D2IR.md). Profile 1 matches the 32-bit z8lua layout. Other clients need the same layout or an adapter.

The [SDK header](../computer/sdk/include/d2_fixed.h) defines descriptors and operation numbers. The guest adapter checks offsets at build time. The [handler](../computer/machine/fixed.lua) checks addresses on every request.

## Execution

1. Call `d2_fx_available()`. Argument -1 on port 45 queries the version. Fall back to the program when unavailable.
2. Zero `d2_fx`. Set the current frame, a limit of 1-512 and the required tables. Reduce the limit before a debug trap or periodic interrupt handler.
3. `d2_fx_run(&request)` sets size 64 and version 1. Subtract the returned instruction count from your own budget. Update the current frame and stack top.
4. `more=1` means the batch hit its instruction or graphics limit. Submit another batch if there are no open results. Otherwise continue at the current PC in the interpreter. A zero return leaves the first instruction to software. Invalid headers, limits or primary ranges return -2.

All pointers refer to the calling task. The port accepts no source text, host addresses or callbacks. The interpreter retains object allocation, stack growth, table expansion, collisions, metamethods, garbage collection, variable arguments and returns from the outer frame.

A request costs 16 steps plus 8 per instruction and normal I4 work. The batch ends after an instruction brings graphics work to 4096 steps. Remaining cost carries between slices.

## Descriptor

Words are four bytes, little-endian. Offsets below are in bytes. Zero disables an optional buffer.

| Offset | Field | Contents |
| --- | --- | --- |
| 0, 4 | `size, version` | 64, 1 |
| 8 | `frame` | Current frame address, updated on calls and returns |
| 12 | `limit` | Instruction budget |
| 16 | `stack_end` | Upper bound of the allocated stack. Zero blocks entry into the next frame |
| 20 | `memory` | 65536-byte window for 16-bit addresses |
| 24 | `bindings` | 1024 bytes. A guest function index selects one SDK opcode byte. Zero leaves it to the guest |
| 28 | `index_key` | Interned `__index` name |
| 32 | `surface` | Address of `d2_fx_surface` |
| 36 | `io` | Start of 256 register bytes. The guest handles writes |
| 40, 44 | `sine, arctan` | Tables of 4097 and 2049 u16 values for quantized angles |
| 48 | `next_fn` | Table iterator function bound to `D2_FX_NEXT` |
| 52 | `random_state` | Address of the 32-bit xorshift32 state |
| 56, 60 | `open_top, more` | On success, the first free address after open results (zero for normal frame top) and a batch boundary flag |

Set bindings before user code runs. Matching uses function numbers. Copying a function reference keeps acceleration. Replacing the function in a table leaves the new one unbound.

## Data layout

Each value occupies eight bytes. The first word is a number, pointer or function index. The second is a tag. Numbers are signed 16.16. Tags are 0 for nil, 1 for boolean, 3 for number, 22 for a built-in function, 68 and 84 for short and long strings, 69 for a table, 70 and 102 for program and library closures.

Internal tag 18 holds an `EACH` index only in the control register of a verified `CALL, JMP, ..., TFORCALL, TFORLOOP` sequence. The guest must be able to resume the loop between instructions.

| Object | Fields |
| --- | --- |
| Frame | Function, top, previous and next at 0, 4, 8, 12. Result count i16 at 16, status at 18, register base and PC at 24 and 28 |
| Closure | Prototype at 12 and upvalue addresses from 16. Each upvalue has its value address at 8. Library closures store a function number at 12 and values from 16 |
| Prototype | Constants at 8, code at 12 and nested prototype count at 56. Bytes 76-78 hold parameter count, vararg flag and stack size |
| Table | Flags and log2 of node count at 6 and 7. Array length, array address and nodes at 8, 12 and 16. Metatable at 24, hash sequence number at 32 |
| Node | Value at 0, key at 8, next link at 16. Size 20 |
| String | Hash at 8, length at 12, bytes from 16 |

Each instruction is one word. From the low end, the opcode takes 6 bits, A takes 8 and C and B take 9 each. RK values 0-255 select registers and 256-511 select constants. Relative jumps use the high 18 bits with bias 131071, measured in instructions from the next position. The build checks opcode numbering against the z8lua profile.

Lookup stops after eight nodes or six levels of table `__index`. `next` examines up to 32 slots. At a limit the guest resumes at the same instruction. Writes target existing slots or an empty primary hash node for a short string. Operations requiring a GC barrier stay in the interpreter. Graphics requests remain subject to the batch budget.

## Surface

Nine words in `d2_fx_surface` describe side length, pixels, palette, clipping, camera, pen, pattern, the [I4 template](RASTER.md#i4-surfaces) and an optional `d2_fx_font`. Clipping is four bytes with exclusive right and bottom edges. The camera uses two i16 values, the pen one byte and the pattern a u16 and transparency byte. The template supplies atlas address, map settings, masks and UV precision. Camera and bounds stay fixed for a request. Update the template after remapping memory and before the next call.

The first two of six font words give mask width and height with a product of 1-31. Horizontal advance and line height are 1-32. The last two words point to 256 u32 masks and the X and Y cursor bytes. Bits run left to right in rows with the low bit at the bottom right. A negative mask denotes a control character. The guest handles the whole string if it contains one, exceeds 64 bytes or has no font address. The same applies if printing at the cursor would exceed the available height.

Only process memory changes. Use a video port to present the result. Run `task test -- --suites fixed,raster` to exercise the device.
