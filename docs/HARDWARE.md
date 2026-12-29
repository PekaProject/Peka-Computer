# M1 hardware

English · [Русский](ru/HARDWARE.md)

At power-on the [board](../computer/machine/hardware.lua) checks parts and RAM. The [computer](../computer/machine/computer.lua) receives a device table and an instruction limit. The board's slot order determines the order of `parts` in `platform.boot(parts, devices)`.

## Memory

A program declares the RAM it needs in the [D2IR header](https://github.com/PekaProject/D2/blob/main/docs/D2IR.md). Installing another module can let a larger image run. It does not resize a program's compiled heap.

One context can use up to 64 MiB. All processes together must fit in the installed memory. The host can set an additional RAM limit for the pool. Host stacks, code caches and devices are separate.

## Power and timing

Pausing keeps RAM and stops clocks and audio. A [D2H6 snapshot](ARCHITECTURE.md#d2h6-snapshots) frees memory while preserving a session.

The processor model sets the instruction count. A frame deadline limits time on the host. The [scheduler](ARCHITECTURE.md#sharing-the-processor) checks time between slices, so the last slice can finish after the deadline.

## Storage and boot

Each sector holds 512 bytes. HD32 has 65,536 sectors and HD128 has 262,144. Unwritten sectors on an empty drive read as zeros. The host must enforce a single writer.

The [BIOS](BIOS.md#d2b1-format) looks for a D2B1 record on the floppy and primary hard drive. It checks the full program before starting it.

## Device bus version 1

Both [SDK structures](../computer/sdk/include/d2_devices.h) contain eight little-endian 32-bit words. Pass the guest address to `sys`. The [bus](../computer/machine/bus.lua) checks all 32 bytes and requires `size=32` and `version=1`. Handles belong to a session and return with it after hibernation. They expose no host addresses or item IDs.

On port 22, `d2_device_at(index, &device)` takes `size`, `version`, `index`, `handle`, `kind`, `caps`, `value` and `generation`, in that order. Fill in the first three. Enumerate from zero until the first -1. Success returns 0. Device order depends on installed parts.

Removing a device shifts indices. A replaced disk, drive or card returns `D2_STALE` (-4) for its old handle. Enumerate again. Changing a floppy keeps the drive handle but changes `generation`, preventing a pending request from reaching the new disk. Removed video and sound ports return `D2_UNAVAILABLE` (-1).

| `kind` | Device | `caps` | `value` |
| ---: | --- | --- | --- |
| 1 | CPU | 0 | Percentage of the D2-100 budget |
| 2 | RAM | 0 | Installed bytes |
| 3 | Video | 1 RGBA, 2 INDEX8, 4 mode 640×400, 8 mode list, 16 text, 32 2D operations, 64 pointer, 128 two outputs, 256 3D acceleration | 64,000 base pixels |
| 4 | Sound | Port 20 mask | 0 |
| 5, 6 | HDD, FDD | 1 read, 2 write, 4 removable, 8 second HDD | Sector count, zero for an empty drive |
| 7 | Clock | 1 if RTC is available | 1,000 units per second |
| 8 | Keyboard | 1 deliver Esc, 2 text input | 1,024 queued characters |
| 9 | Serial | 0 | 1,024 log bytes |
| 10 | Resources | 0 | 0 |
| 11 | Mouse | 2 clicks, 4 relative motion | 3 buttons |
| 12 | [M1 network adapter](ABI.md#devices) | 7 | 32,700 bytes per local datagram |
| 13 | [Shared USB](#shared-usb) | 7 | Drive ID |
| 14 | [USB peripheral](../computer/README.md#usb) | Protocol version, zero for an empty port | Port number assigned by the host |

Port 23 takes `size`, `version`, `handle`, `op`, `generation`, `sector`, `count` and `buffer`. Copy the handle and generation from port 22. Inserting or ejecting media changes the generation. Before retrying a stale request, enumerate the devices again and check the medium.

| `op` | Call | Result |
| ---: | --- | --- |
| 1 | `d2_disk_read` | Sectors read |
| 2 | `d2_disk_write` | Sectors confirmed |
| 3 | `d2_disk_flush` | 0. Set `sector`, `count` and `buffer` to zero |

Negative values indicate unavailable device or operation (-1), invalid field or range (-2), empty drive (-3), stale handle or generation (-4), write protection (-5), data or adapter failure (-6), or no space (-7). Pool limits return `D2_WORLD_MEMORY` (-14) and `D2_WORLD_STORAGE` (-15) for guest RAM and media files respectively.

Transfer 1-32 sectors of 512 bytes, numbered from zero. The bus checks remaining disk and RAM space and charges eight work units per sector including the first `sys` unit. The CPU stays in `wait` if its budget runs out. The bus checks the generation again before calling the host. A transfer spans at most two physical pages and yields to the scheduler for a time check.

## Shared USB

Enable two ports with `usb={}` at boot or attach a folder immediately with `usb={[2]={folder=folder}}`. Use `bus:plug(2,{folder=folder})` to insert a drive on the right and `bus:plug(2,nil)` to remove it. Only that port changes handle and generation. Port 42 returns -116 for an old connection. The OS assigns the drive letter.

Port 42 accepts [d2_shared_request](../computer/sdk/include/d2_shared.h). `SCAN` returns the directory revision. `LIST` reads entries above `id`. Root is 0 and names cover one path component. `READ` reads up to 64 KiB at an offset. Start from an empty file with `REPLACE` and append blocks with `WRITE`. Publish the affected entries with `COMMIT` or discard pending changes with `CANCEL`.

A 68-byte `d2_shared_entry` contains an `id` from 1 to 2048, a `parent` directory and a `type` of `D2_SHARE_FILE` or `D2_SHARE_DIR`. IDs can have gaps. A parent can arrive in a later `LIST` batch.

## D2S1 storage

- The [controller](../computer/machine/sectors.lua) keeps one index byte per 16 KiB page. Zero denotes an empty page or a page of the original image. Values 1-3 select a copy. Reads and successful writes cache one page.
- Indices `h0` and `h1` start with `D2S1`, sector count and publication number as two u32 words, followed by the page table. Parity selects the index copy. This internal number does not change the drive generation.
- `pI_K` stores a one-based u32 page number and 16 KiB of data. Each file ends with the Adler-32 of the preceding bytes as a little-endian u32.
- Write to a free copy. When two indices reference different versions, a third holds the new write. The controller reads back pages before publishing and checking the new index. Only then can it free pages referenced by neither index.
- The controller retries failed index reads. An uncertain publication returns -6 on read, write and flush until reconnection. A disk with one surviving index or a generation gap opens read-only. Sessions with such a disk cannot hibernate or resume.
- Success means the write passed verification. There is no deferred write cache. A flush confirms earlier operations. Physical persistence depends on the host.

## Display and network

Ports 2 and 9 use 320×200. Use [port 26](ABI.md#video-and-input) for other resolutions. Mirroring leaves the buffer size unchanged. See [video modes](GRAPHICS.md) and the [M1 network adapter](ABI.md#devices).
