# M1 application binary interface

English · [Русский](ru/ABI.md)

The C target is `i386-unknown-none`. [d2cc](https://github.com/PekaProject/D2/blob/main/docs/D2CC.md) runs Clang with `-std=c11 -ffreestanding -fno-builtin`. Programs built for the same ABI run as [D2IR images](https://github.com/PekaProject/D2/blob/main/docs/D2IR.md). Intermediate object formats depend on the compiler.

| Header | Purpose |
| --- | --- |
| [d2_vm.h](https://github.com/PekaProject/D2/blob/main/core/sdk/d2_vm.h) | D2 ports and memory operations |
| [d2.h](../computer/sdk/d2.h) | M1 devices |

## Calls

The entry point is `int main(void)`. Its return value becomes the exit code. Guests can call their own functions, linked [libc](https://github.com/PekaProject/D2/blob/main/core/compiler/README.md) and [SDK functions](../computer/sdk/d2.h). There is no automatic access to host libraries.

| Value | Representation |
| --- | --- |
| Integer up to 32 bits | `i` register. Unused high bits are zero. Signed operations sign-extend first |
| Data pointer | `i` register with a byte offset from the start of RAM |
| Function pointer | `i` register with a one-based function index local to this image. Indices may change between builds |
| `float` | `d` register holding a binary32 value. Four little-endian bytes in memory |
| `double` | `d` register with IEEE 754 double precision under VM rules |
| `long long` and `unsigned long long` | Two `i` registers, low 32 bits first |
| `void` | Integer result ignored by the caller |

Arguments occupy consecutive registers starting at 1 in the callee. The compiler reuses an existing sequence or copies values into a call window. The VM checks register counts and types even on indirect calls. The file omits details such as the C type behind a pointer.

`ret` takes one operand. For an `i64` result the caller reserves eight frame bytes and passes their address as the first hidden argument. The function writes two words and returns that address. The caller immediately reads both words into registers. Later calls in this frame may reuse the buffer. Recursive calls have separate frames.

For `...` the final argument register is an extra `i`. It points to the variable arguments at the start of the caller's frame, after any `i64` result. Integers and pointers take four bytes, `double` and `long long` take eight aligned to four. An empty list passes 0. Standard C argument promotions apply. The Clang i386 profile supports `va_start`, `va_arg`, `va_copy` and `va_end`.

## Memory

By default d2cc requests 1 MiB. `--ram` sets bytes up to the VM limit of 64 MiB. Addresses and indices default to 32 bits. Values are little-endian. Code and data are separate.

| Range | Purpose |
| --- | --- |
| `0..4095` | ABI reserve. Bytes `4..7` hold the C stack pointer when needed |
| From `4096` | Globals, strings, tables and aligned arrays. Objects initialized entirely to zero come last |
| `65536..321535` | Default 320×200 RGBA screen when using `d2_present()` |
| Space before the stack | [Guest library](https://github.com/PekaProject/D2/blob/main/core/compiler/README.md) heap with 16-byte block alignment |
| Top of RAM | C stack for local objects, variable arguments, `i64` results and spills. Default reserve up to 64 KiB |

The compiler places objects with `llvm::DataLayout` before resolving initializers, including references to fields, arrays and functions. The VM clears RAM on startup. Trailing zero bytes therefore take no space in the image. Memory use can exceed file size.

In the [M1 SDK](../computer/sdk/d2.h), `d2_present()` calls `d2_sys_buffer(D2_PRESENT, D2_SCREEN, D2_WIDTH * D2_HEIGHT * 4)`. At link time d2cc reserves that device range and moves any intersecting global as a whole. Use a constant address of at least 4096 and a positive constant length that fits in RAM. The image contains a single `sys`. An ordinary `d2_sys(2, 65536)` passes the number without reserving memory. Allocate your own buffers for ports 9 and 26. The [BIOS](../computer/firmware/screen.h) uses a static 256,000-byte array for 640×400 INDEX8.

The C stack grows upward. Its start is the largest of the data end, reserved buffer end, 4096 and `ram - stack`, rounded up to 16 bytes. `--stack` sets the desired reserve, 65536 bytes by default. Frames are also multiples of 16. The compiler reads the last byte of a new frame before changing the stack pointer. An overrun raises `fault / memory`. A normal return restores the old pointer.

Dynamic `alloca` and variable-length arrays use the stack top. The compiler bounds the count before multiplying by element size and checks the new end before moving the pointer. Leaving a VLA scope restores the saved top. A `halt` or `trap` preserves the stack at the last instruction.

The VM call stack stores registers and program counters. It has its own depth limit and `fault / stack` error. The C stack lives in ordinary guest RAM. Objects within one guest share that memory.

## Devices

The port number in `int d2_sys(int port, int value)` must be a constant from 0 to 65535. The [machine](../computer/machine/computer.lua) handles these requests.

| Port | Wrapper | Argument | Result |
| --- | --- | --- | --- |
| 1 | `d2_putc` | Low byte of a character | 0. The log holds the last 1024 bytes |
| 2 | `d2_present` | Tightly packed 320×200 RGBA, top row first | 0 continue, 1 stop presenting, -2 invalid range |
| 3 | `d2_buttons` | 0 | Held keys. Left 1, right 2, space 4 |
| 4 | `d2_millis` | 0 | Active milliseconds modulo 2³¹, -1 without a clock |
| 5 | `d2_key_group`, `d2_key_down`, `d2_key_event` | 0-3 next bank mask, 4-7 current state, -1 event | Physical key mask or event code, -2 invalid bank |
| 6 | `D2_RESOURCE_SIZE` | Resource ID 0-65535 | Size in bytes or -1 if absent |
| 7 | `D2_RESOURCE_READ` | Read descriptor address | Requested byte count or -2 on failure |
| 8 | `d2_palette` | Address of 256 RGB byte triples | 0 or -2 out of bounds |
| 9 | `d2_present8` | Address of 320×200 byte indices in row order | Same as port 2, -2 without a palette |
| 10 | `d2_sleep_ms` | Delay of 0-60,000 ms | 0 on success, -2 invalid delay, -1 no clock |
| 11 | `D2_SOUND_LOAD` | PCM descriptor address or -1 to probe | 0 or -2 invalid descriptor |
| 12 | `D2_SOUND_PLAY` | Sound ID and parameters | Voice ID 1-65535, -1 refused, -2 unknown sound |
| 13 | `D2_SOUND_ACTIVE` | Voice ID | 1 playing, 0 finished |
| 14 | `D2_SOUND_STOP` | Voice ID | 0 |
| 15 | `D2_SOUND_UPDATE` | Voice ID and parameters | 0 |
| 16 | `d2_sound_pan` | Voice in bits 0-15, pan in 16-23. Left 0, center 128, right 255 | 0 or -2 for nonzero high bits |
| 17 | `d2_track_play` | Track ID 0-65535, bit 16 loops | 0, -1 denied or missing, -2 nonzero high bits |
| 18 | `D2_TRACK_VOLUME` | Music volume 0-255 | 0 or -2 invalid volume |
| 19 | `D2_TRACK_CONTROL` | 0 stop, 1 pause, 2 resume, 3 query | 0 on success, -2 invalid command. Status 0 stopped, 1 playing, 2 paused |
| 20 | `D2_AUDIO_CAPS` | 0 capabilities, -1 read volume, 256-356 set 0-100% | Percent on read, 0 on write. Flags 1 PCM effects, 2 pan, 4 tracks, 8 FM, 16 PCM stream, 32 PCM input |
| 21 | `D2_FM_PLAY` | Address of `d2_fm_score` | 0 started, -1 unavailable, -2 invalid data |
| 22 | `D2_DEVICE_ENUM` | Address of `d2_device` | 0 or -1 at the end |
| 23 | `D2_DEVICE_REQUEST` | Address of `d2_disk_request` | Sectors transferred, 0 on flush or a negative error |
| 24 | `D2_BOOT` | Address of a 32-byte BIOS request | Start a new context or return a negative error |
| 25 | `d2_boot_device` | 0 | Boot device handle, -1 if absent or -4 after a media change |
| 26 | `d2_present_frame` | Frame descriptor address | 0 displayed, 1 host requested stop, -2 invalid |
| 27 | `D2_BIOS_SETTINGS` | -1 read, 0-3 write | [Board flags](BIOS.md#display-input-and-settings) or 0 after writing. -1 outside BIOS, -2 invalid flags, -6 write failure |
| 28 | `d2_input_mode`, `d2_pointer_mode` | Flags and speed, -1 to read mode | Low flags on read, 0 on write, -2 invalid combination |
| 29 | `d2_mouse` | Address of `d2_mouse_event` | 1 event, 0 empty, -1 disabled, -2 invalid address |

### Additional ports

| Port | Wrapper | Argument | Result |
| --- | --- | --- | --- |
| 30 | `d2_text_mode`, `d2_getkey`, `d2_key_count`, `d2_take_char` | -2 enable, -5 enable paste, -1 disable, 0 read, -3 length, positive code to remove | Changing mode clears the queue and returns 0. Read returns a code or 0, -1 if disabled |
| 31 | `d2_epoch` | 0 low word, 1 high word | UTC seconds since 1970 or -1 without an RTC |
| 32 | `d2_control` | Address of `d2_task` | Control contexts from the BIOS-loaded program |
| 33 | `d2_request` | Address of `d2_call` or -1 to probe for a kernel | Kernel result. Probe returns 1 inside a process or -1 otherwise |
| 34 | `d2_graphics` | Address of `d2_video` | [Display commands and outputs](GRAPHICS.md#programming-the-card) |
| 35 | `d2_pcm_write`, `d2_pcm_close`, `d2_pcm_pending` | Three words for rate, address and stereo pairs, -1 close, -2 queue length | Pending pairs for -2. Otherwise accepted pairs, 0 full or closed, -1 missing, -2 invalid |
| 36 | `d2_raster_caps`, `d2_raster_submit` | -1 capabilities, address of `d2_raster` or `d2_packed` | [D2 Graphics](RASTER.md) mask or operation result, -1 inaccessible, -2 bad packet |
| 37 | `d2_nic` | Address of a version 1 `d2_call` | [Network](#network-adapter) result or negative error. Kernel or boot program only |
| 38 | `d2_font` | Address of a 36-byte `d2_glyph` | [M1 ROM](GRAPHICS.md#text-and-font-rom) writes 16 rows and returns width 0, 1 or 2, or -2 on failure |
| 39 | `D2_MACHINE_POWER` | 0 poll, 1 power off, 2 restart | Kernel or boot program. First poll enables graceful shutdown. Read 1 once per pending press or 0. Restart enters BIOS |
| 40 | `D2_CAPTURE` | -1 request access, -2 rate, -3 close, -4 channels, -5 lost. To read, pass the address of a buffer pointer and frame count | [PCM input](DEVICES.md#pcm-input). Rate 0 before approval. Reads return complete S16LE frames or a negative error |
| 41 | [D2_CRYPTO](DEVICES.md#signature-verification) | Request address | Hashing returns 0. Signature verification returns 1 or 0. Negative errors, -38 if absent |
| 42 | [D2_SHARED](HARDWARE.md#shared-usb) | Address of `d2_shared_request` | Shared USB listing, read and write |
| 43 | `d2_machine_version`, `d2_machine_caps`, `d2_describe`, `d2_manual_read` | -1 version, -2 capabilities, address of `d2_info` or `d2_manual_page` | `major * 1000000 + minor * 1000 + patch`, mask, 0 for a device description or manual byte count |
| 44 | [D2_USB](#usb) | Address of `d2_usb_request` in kernel memory | Reply or event bytes, or a negative error |
| 45 | [D2_FIXED](FIXED.md) | -1 version or address of `d2_fx` | Version 1, executed instruction count or a negative error |

Port 43 works without a font ROM or verification adapter. Check `D2_CAP_FONT` and `D2_CAP_CRYPTO`. In [d2_info](../computer/sdk/include/d2_devices.h) set size 64, version 1 and a handle from port 22, or 0 for the board. `machine`, `d2ir`, `kind`, `caps` and `value` take 32 bits each. The model name uses 32 bytes. Use `caps` for feature detection and the name for display.

`D2_CAP_MANUAL` (4) indicates host documentation. `d2_manual_page` contains three 32-bit words for size 76, version 1 and byte offset, followed by 64 bytes of data. `d2_manual_read(offset, &page)` returns bytes read, 0 at the end, -1 if absent and -2 for invalid bounds. The supplement is read-only and limited to 16 KiB per host.

`d2_take_char(3)` removes the first Ctrl+C and returns 1, or 0 if absent. Other characters keep their order. `d2_text_clipboard()` requests pasted text.

Port 30 queues 1024 Unicode or special key codes. Overflow drops new input. Newlines map to 13. Arrows, Home, End, Delete, Page Up, Page Down and F1-F10 start at `0x110000` in [d2.h](../computer/sdk/d2.h) order. Esc maps to 27 on request. Port 5 continues to deliver physical key masks.

### Processes

[Process requests](../computer/sdk/include/d2_process.h) contain eight little-endian 32-bit words. Port 32 accepts only `32, 2, op, id, address, bytes, value, rights`. A [kernel](KERNEL.md) manages contexts 1-16, grants and revokes devices and resets selected ports. To run a process, pass the address of a 32,800-byte mailbox and a budget of 1-262,144 in `value`. Results 0-4 mean slice end or frame, exit, fault, request and sleep. On exit or sleep, `value` returns the code or remaining milliseconds.

`D2_VALIDATE` (operation 9) checks the image at `address` with size `bytes`. It returns required RAM in bytes or a loader error without allocating a process slot or execution memory. If `D2_CREATE` fails for lack of RAM, `value` holds the requirement and `bytes` holds availability. `D2_NO_MEMORY` (-10) means insufficient RAM on this computer and `D2_WORLD_MEMORY` (-14) means the pool quota is exhausted. `D2_WORLD_STORAGE` (-15) reports a file quota when writing media.

Port 33 takes `1, op, fd, pos, flags, address, input, output`. Each range must fit the sender's RAM and stay within 32 KiB. The controller copies data to the kernel mailbox and replaces the address with the copy's address. The process waits for a reply bounded by `output`. Children cannot call disk ports 22-25. Without device permissions the [dispatcher](../computer/machine/tasks.lua) allows ports 4, 10, 31, 33, 38, 41, 43 and 45.

### USB

The [sample kernel](../computer/examples/kernel/main.c) enumerates devices on port 22 and reads the protocol name from `d2_info.model` on port 43. A USB peripheral has `kind=14` (`D2_DEV_USB`), `value` is the port number and `caps` holds the protocol version. Zero means the port is empty.

Pass the address of [d2_usb_request](../computer/sdk/include/d2_usb.h) to port 44. It has eight little-endian 32-bit words in order, `size=32, version=1, handle, generation, op, buffer, input, output`. The response replaces the request in the same buffer. Both the input length and the output capacity are in bytes, up to 4096 each. The call returns the response length or a negative error.

- `d2_usb_transfer` sends operations 1 through 65535. Operation 0 with no input reads the next event. Each device holds up to 16 events. A short buffer leaves the event queued.
- `d2_usb_next` sets `handle, generation, op, input` to zero and reads the 16-byte record `port, kind, handle, generation`. Removal has `kind=0`. [Shared USB](HARDWARE.md#shared-usb) has `kind=13`.

The bus keeps the last 16 changes. Enumerate again after a pause. Handles expire on disconnect, BIOS handoff and resume.

| Code | Meaning |
| ---: | --- |
| -4 | Stale connection |
| -5 | Device handler failed |
| -11 | No event or request limit reached for this tick |
| -19 | No device |
| -22 | Invalid arguments or buffer bounds |
| -38 | Unknown operation |
| -90 | Reply exceeds buffer capacity |

### Network adapter

The [adapter header](../computer/sdk/include/d2_nic.h) lists port 37 operations. A kernel supplies the socket owner. The request consists of eight little-endian 32-bit words.

`1, owner, fd, parameter, operation, address, input, output`

The buffer must fit in the caller's memory, stay within 32 KiB and avoid overlapping the packet. On return, `output` holds the byte count. Cost is 96 units plus request and response bytes. No adapter returns `-19`, an invalid handle `-9` and no data yet `-11`.

`D2N_WIFI_SCAN` (24) indexes from zero and returns 36 bytes. A u32 holds flags 1 (locked), 2 (selected) and 4 (active), followed by 32 name bytes. End of list returns `-2`. Bit 64 in `d2_net_info.flags` indicates active Wi-Fi.

| Restriction in `d2_net_info.flags` | Access |
| --- | --- |
| `D2_NET_LOCAL_ONLY` (128) | Local network |
| `D2_NET_CATALOG_ONLY` (256) | Local network and application catalog |
| `D2_NET_OFFICIAL_ONLY` (512) | Local network, catalog and system updates |

`D2_NET_NO_UPDATES` combines the first two modes and `D2_NET_RESTRICTED` all three. A clear mask guarantees neither connectivity nor permission.

`D2N_WIFI_AUTH` (25) takes a 1-31 byte network name, NUL separator and 0-32 byte password. Reserve 64 bytes for the connection identifier. `D2N_WIFI_ASSOCIATE` (28) selects a network by identifier and `D2N_WIFI_LEAVE` (26) deselects it. `D2N_WIFI_PROBE` (29) returns 1 for the selected network, 0 for another available one or -2 for an unknown one.

For operations 25, 26 and 28, pass `D2N_WIFI_REVISION` (27)'s result in `parameter`. A later change returns -116. Zero disables the check. The guest OS handles saved networks and automatic reconnection.

For `D2N_WAIT` the low 16 bits of `parameter` are the event mask and the high bits the timeout in milliseconds, 1-60,000. The adapter checks immediately. A zero result lets the kernel delay its reply until an event or timeout. Use `D2N_POLL` for a nonblocking check. The host authorizes external access.

### Video and input

Port 26 takes eight little-endian u32 words in order, `32, 1, width, height, format, pixels, palette, 0`. Use a [supported mode](GRAPHICS.md#programming-the-card) and tightly packed rows starting at the top left. `D2_RGBA8` (1) takes four bytes R, G, B, A per pixel and a zero palette address. `D2_INDEX8` (2) takes one byte per pixel and a 768-byte RGB palette.

The [card](../computer/machine/video.lua) checks all fields before publishing a snapshot. Failure preserves the previous resolution, frame and counter. Reuse guest buffers after success. Ports 2 and 9 always present 320×200. Port 26 leaves the port 8 palette alone.

Combine port 28 flags with bitwise OR. The default is 0. Keyboard input is independent of the mouse.

| Flag | Effect |
| --- | --- |
| `D2_INPUT_ESCAPE` (1) | Deliver Esc through `D2_KEY_ESCAPE`. The host retains its exit shortcut |
| `D2_INPUT_POINTER` (2) | Deliver clicks in current frame pixels from the top left |
| `D2_INPUT_RELATIVE` (4) | Allow user capture and report both axis deltas and button states |
| `D2_INPUT_MOTION` (8) | With flag 2, include absolute motion, scrolling, press and release |

In modes 10 and 11 bits 8-15 select speed from 25 to 200%. Zero keeps ordinary absolute motion. `d2_pointer_sprite(slot, hot_x, hot_y)` selects an uploaded sprite and its hotspot. Slot -1 hides the pointer. Changing shape preserves events.

Modes 2 and 4 are mutually exclusive. Flag 8 is valid only in modes 10 and 11. Only the host can capture or release the pointer.

Port 29 takes one [queued event](../computer/machine/pointer.lua). Its 16 bytes hold `x`, `y`, `buttons` and `wheel` as 32-bit fields. Positive axes run right and down. Button bits are 1 left, 2 right and 4 middle. Deltas and wheel are signed. At 32 events the queue drops the oldest. Relative motions with identical button state accumulate within -32768 to 32767.

Modes 10 and 11 retain the press position and the last position before release. Leaving the frame releases buttons. Wheel events stay separate. Changing the mode clears the queue. Releasing capture sends button releases to the guest.

The guest chooses shortcuts. Preserve the original character when entering text.

### Boot and audio

Version 1 of the [D2B1 record and BIOS protocol](BIOS.md#d2b1-format) keeps `int main(void)` as the entry point.

The [device bus](DEVICES.md) handles ports 22 and 23. See [d2_devices.h](../computer/sdk/include/d2_devices.h) for declarations and errors and [M1 hardware](HARDWARE.md) for version 1 requests.

Without a [sound card](../computer/machine/sound.lua), ports 11-21, 35 and 40 return -1. Port 11 takes four little-endian 32-bit words for sample ID 0-255, rate 4000-48000 Hz, size 1-65536 bytes and an address of unsigned mono PCM8 samples. Load each sound once within a total of 2 MiB per machine.

On ports 12 and 15 bits 0-15 hold the ID, 16-23 volume 0-255 and 24-31 pitch (128 unchanged, 64 units per octave). New voices start centered. Up to 32 can play at once. Inaudible background computers stop short effects.

One independent channel handles music. The [host](DEVICES.md) chooses IDs for existing streams. The guest chooses them for FM. Starting a track successfully replaces the previous one. Volume defaults to 255 and survives track changes. The card pauses playback when inaudible and respects a guest pause when a listener returns. Removing the machine releases all voices and stops music.

Port 35 accepts 1-4096 S16LE stereo pairs per call, left first, up to 0.25 seconds at 4000-48000 Hz. Retry only the rejected tail. Changing the rate replaces the stream. Sleep releases the output and discards queued samples. Continue with new samples after waking.

Port 21 reads seven little-endian u32 words. In `flags` the low 16 bits identify the track and bit 16 enables looping. The remaining fields are tick rate 1-1000 Hz, duration in ticks up to one hour, bank address, instrument count 1-256, event address and event count 1-32768. A loop must last at least 50 ms. Use ports 18 and 19 for playback control.

Each instrument uses the 36-byte [OP2 instrument layout](https://formats.kaitai.io/genmidi_op2/) without the bank header. Each eight-byte event begins with an absolute u32 tick followed by status, two seven-bit values and an instrument index for note-on. Ticks are nondecreasing, within the duration, with up to 128 events per tick. The low four status bits select channel 0-15.

| Code | Values |
| --- | --- |
| `0x80` | Note off. Ignore the second value |
| `0x90` | Note and velocity. Zero releases the note |
| `0xB0` | Controller and value. Controllers 1, 7, 10, 11, 64, 120, 121, 123, 126 and 127 |
| `0xE0` | Pitch bend ±2 semitones, low and high seven bits, center 8192 |

### Queues, timing and memory

Unknown ports return -1. `computer:run` ends on the first frame, budget exhaustion, 64 requests, a sleep request or kernel stop.

Port 7 takes four little-endian u32 words for resource ID, source offset, destination address and byte count 0-65536. A resource can hold 64 MiB. The [handler](../computer/machine/resources.lua) checks bounds before writing and keeps the fields for continuation. `sys` covers the first 64 bytes. Each further 64 bytes or part costs one unit. Pending work carries into the next call. `cpu.steps` counts only VM work. `pc.ioCost` tracks extra device cost.

Port 5 keeps 32 changes in each of four banks of 31 keys. `d2_keyboard()` reads bank 0. `d2_key_group(bank)` returns the next mask or the current state if the queue is empty. `d2_key_down(D2_SCAN_W)` checks state without consuming events. Scan codes start at 1. Bank is `(scan-1)/31` and bit is `(scan-1)%31`.

A separate 64-event queue returns the scan code on press and code plus 256 on release. [d2_key_event()](../computer/sdk/d2.h) converts releases to negative codes. Zero means empty. Overflow evicts the oldest event. Reassigning input drops pending transitions but keeps held keys visible. Port 3 is independent.

A positive sleep returns `"sleep", used, seconds_until_wake`. Repeated calls cost zero until wake. The active clock pauses during sleep and advances during scheduled background work. Port 31 remains independent. Use `(now - then_ms) & 0x7fffffffu` across counter wraparound.

Port 8 copies the palette. Port 9 looks up RGB by index and sets alpha to 255. Both fixed display paths keep a separate 256,000-byte RGBA snapshot.

`d2_move(dst, src, bytes)` allows overlap. `d2_fill(dst, byte, bytes)` fills with the low byte. Both instructions check bounds and consume VM budget.

## C and LLVM operations

- Direct and indirect calls, recursion, branches, loops, `switch` with up to 32-bit keys, `select` and parallel `phi` moves.
- Integer arithmetic, bit operations, shifts, comparisons and signed and unsigned division. `i64` uses word pairs, carries, multiplication through `mulhu` and a fast division path for small operands.
- Memory access, register operations and comparisons for `float` and `double`, conversions to and from integers up to 32 bits and passing doubles between functions.
- Structures, multidimensional arrays, aligned and packed fields, pointers, addressable locals, VLAs, `alloca`, global tables and strings.
- LLVM intrinsics for memory copy and fill, minimum and maximum, integer absolute value, some saturating operations, `bswap`, `bitreverse`, `fabs`, `sqrt` and `fmuladd` on supported types.

## Limits

Support depends on the LLVM instructions Clang emits. The [base library](https://github.com/PekaProject/D2/blob/main/core/compiler/README.md) is limited. Structures and arrays passed by value lack a general ABI. Clang may reduce some aggregates to scalars. Threads, atomics, exceptions, inline assembly and vectors are unsupported.

Conversions between `double` and `i64`, `volatile i64` and 64-bit LLVM intrinsics have incomplete support. `dconst` literals must be finite. Local alignment is at most 16 bytes.

[D2IR](https://github.com/PekaProject/D2/blob/main/docs/D2IR.md) allows 64 physical registers and 4096 instructions per function. When live values and call windows exceed that, d2cc spills to the stack in four-byte `i` or eight-byte `d` slots. Parameters, the frame address and temporaries for one instruction must still fit in 64 registers. The listing reports fixed frame size and spill count.

## Examples

```sh
task build
task cc -- computer/examples/hello.c -o build/hello.d2 --listing build/hello.txt --ir build/hello.ll
task run -- build/hello.d2
task cc -- -c computer/examples/title.c -o build/title.bc
task cc -- computer/examples/boot.c build/title.bc -o build/custom.d2
task run -- build/custom.d2
```

Try the [textured cube](RASTER.md#a-c-example) to exercise D2 Graphics.
