# How the M1 works

English · [Русский](ru/ARCHITECTURE.md)

When you power up a machine, the host describes the parts and supplies the firmware. The [BIOS](BIOS.md) is a D2 program. It reads a disk sector, checks the boot record and hands control to [your kernel](KERNEL.md).

## From a port to a device

[D2](https://github.com/PekaProject/D2) stops at `sys` with a port number and an argument. The host decides what they mean. Its [sensor example](https://github.com/PekaProject/D2/blob/main/examples/d2/host.lua) gets by with two ports.

The [M1](../computer/machine/platform.lua) implements a [device bus](HARDWARE.md), allocates RAM and shares the processor between contexts. The [host](PLATFORM.md) supplies a clock, input, disks and the services it supports. The board sees sectors. The guest decides how to read a filesystem and which program to load next.

The board sends physical keys and text separately. The guest chooses shortcuts, fonts and the pointer. The [display](GRAPHICS.md) can move a pointer without another frame. The [console](../computer/machine/console.lua) takes a mapping from local glyphs to Unicode. Port 43 reports the board version, capabilities and model names.

## Loading D2IR

The [loader](https://github.com/PekaProject/D2/tree/main/core/vm) verifies an image before execution. Machines in one pool loading identical bytes in the same mode take turns advancing one loader. Stopping the first machine leaves the others running. They share code and keep separate registers, stacks, memory and devices.

`D2_VALIDATE` checks the format, instructions and entry point without generating executable code. The [pool](../computer/machine/pool.lua) caches the required RAM for valid images using all image bytes as the key. It holds up to 128 entries and 4 MiB of images. Running a program still requires the executable image.

The interpreter executes one instruction at a time. The [generator](https://github.com/PekaProject/D2/blob/main/core/vm/generate.lua) translates verified blocks into Lua, maps registers to locals and forms loops. Both executors must agree on registers, memory, stack, stop reason and budget, even in the middle of a long copy.

For frequent device calls, `cpu:slice(grant, true)` separates the dispatch and block traces for one call. The host retains control of LuaJIT settings.

## Sharing the processor

A [kernel](KERNEL.md#kernel-ports) can grant groups of ports to 16 child contexts. All share one machine's RAM and CPU allowance. Ports 32 and 33 carry scheduling requests and replies. The kernel defines its own system calls.

The [scheduler](../computer/machine/scheduler.lua) accepts a monotonic clock in seconds and a quantum of 1-65536 work units. `submit(cpu, credit)` queues a runnable CPU once. `pump(deadline)` checks the clock between slices and returns work and slice counts. A CPU with remaining credit goes to the back of the queue on `budget`. After `out` the host handles the event and resubmits the CPU.

[Port 45](FIXED.md) processes bounded 16.16 operations in the caller's address space. [Port 36](RASTER.md) rasterizes surfaces on D2 Graphics. These are board devices, so both work with the standard D2 instruction set.

## Inspecting a machine

A host can wrap one machine with `require("machine.monitor").new(pc, clock, symbols)`. Pass a monotonic clock in seconds. The optional `symbols(image)` returns a display name, a verified D2 listing and the image digest. Call `monitor:run(grant)` in place of `pc:run(grant)`. Call `monitor:close()` before returning control to the scheduler.

Slot 0 is the program, BIOS or kernel. Slots 1 to 16 belong to tasks. Use `ps()` and `inspect(pid)` while stopped. Breakpoints and memory watches follow the CPU instance even if the kernel reuses the slot. On a child fault the fourth return value of `run` is the failed slot. Its RAM is still available until the kernel runs again.

`record(true)` keeps the last 64 port calls. `profile("sample")` estimates hot functions, while `profile("exact")` counts D2 units at block boundaries. `report()` separates host milliseconds from guest costs. Timing includes emulation and port handling, excludes idle time between grants and keeps the last 1,024 frame times. After 128 processes, further work counts towards `unattributed`.

## Networking and storage

The network adapter exposes available networks and the current connection. The OS chooses a network and stores its profiles. The host implements packet delivery and controls external access. [Port 41](DEVICES.md#signature-verification) provides verification operations. The guest selects the publisher and key.

[USB port 44](../computer/README.md#usb) carries device messages and events. [Shared USB](HARDWARE.md#shared-usb) uses port 42 for directories and files. A host maps files to IDs. A guest assigns drive letters. Reconnecting invalidates the old handles.

## D2H6 snapshots

A snapshot saves [VM state](https://github.com/PekaProject/D2/blob/main/core/vm/context.lua), clocks, contexts and [devices](../computer/machine/hibernate.lua), including glyphs, pointer and hotspot. Committed disk writes survive a memory restore.

The [archive](../computer/machine/archive.lua) holds at most 128 MiB. It writes little-endian u32 and double values and length-prefixed strings. The last four bytes hold a CRC32 of the preceding data.

RAM uses 4 KiB pages. Zero pages and repeated words have dedicated encodings. Pages with an empty middle 2 KiB can store just their edges. Identical full pages refer to the first copy in the same region. The reader starts with zeroed memory.

The board checks firmware, components and boot code before resuming. It verifies devices and disk generations again at handoff. Changing media or writing to a disk during validation prevents a restore. Network connections close and old socket IDs are retired.

The snapshot records active RAM slots and output count separately. A restored session cannot gain RAM installed while running or switch to onboard graphics after removing D2 Graphics.
