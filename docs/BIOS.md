# Booting from disk

English · [Русский](ru/BIOS.md)

Press **F10** while the M1 logo is visible. Press **1** for the primary HDD, **2** for the floppy or **Space** to pause automatic boot. If you miss the logo, restart with the key held down. Resuming a suspended session skips the BIOS.

A second HDD in the drive bay appears in the hardware list. Only the primary HDD can boot the machine.

## M1 settings

Press F2 at the logo or in the boot menu. Use the arrows to select a setting and Space to change it. Enter saves and Esc cancels.

By default the BIOS tries the floppy first and shows a menu if both disks can boot. Disable the menu to use the first bootable disk automatically. F10 still works. Boot order follows the board when it moves between cases.

## Copying a boot program

Boot the [diagnostic floppy](../computer/examples/diagnostics.c). The program stays in memory when the disk is removed. It copies a boot program together with its D2B1 record.

- HDD to blank floppy. Insert the floppy and press 2, then 3.
- Floppy to clean HDD. Insert the source disk and press 1, then 3.

Y confirms and N cancels. Diagnostics writes the program before sector 0. You can retry an interrupted write from the same image. It refuses to overwrite unrelated data.

## Building a disk

Compile the [C example](../computer/examples/island) and put it on a floppy.

```sh
task cc -- computer/examples/island/main.c computer/examples/island/draw.c computer/examples/island/sky.c -o build/island.d2
task disk -- build/island.d2 -o dist/island.img
```

Use `--medium hdd` for a hard disk. This program writes `Hello from D2IR!` to the serial port and exits.

```sh
task cc -- computer/examples/hello.c -o build/hello.d2
task disk -- build/hello.d2 --medium hdd -o dist/hello.img
```

## D2B1 format

Sectors are 512 bytes, numbered from zero. The [disk tool](../computer/tools/disk.py) writes only the occupied prefix and pads the final sector with zeros. Unwritten sectors read as zero. Its `floppy`, `data` and `hdd` profiles have 2880, 32768 and 262144 sectors respectively. [d2_boot.h](../computer/sdk/include/d2_boot.h) describes sector 0. All numbers are unsigned and little-endian.

| Offset | Bytes | Field |
| ---: | ---: | --- |
| 0 | 4 | ASCII `D2B1` |
| 4 | 4 | Version 1 |
| 8 | 4 | First program sector, at least 1. The tool uses 1 |
| 12 | 4 | Unpadded D2IR length, up to 4 MiB |
| 16 | 4 | Adler-32 of those bytes |
| 20 | 492 | Reserved, all zeros |

The tool checks the magic and capacity. A standard floppy has room for 1,474,048 program bytes. Firmware checks the header, version, reserved fields, program bounds and capacity. The checksum detects damaged data. The machine controls permissions separately.

## Handoff

1. Firmware enumerates devices on port 22 and reads sector 0 on port 23. Boot priority is independent of enumeration order.
2. Only firmware can call `D2_BOOT` on port 24. Its address points to eight u32 words in order, `32, 1, handle, generation, first, bytes, checksum, 0`. The [bus](../computer/machine/bus.lua) checks the request, handle, generation and sector range again.
3. The [controller](../computer/machine/boot.lua) holds the CPU in `wait` while reading up to 32 sectors per call at eight work units per sector. It checks the generation before each batch, during code validation and before replacing the context. The same bytes feed the checksum, validation and execution.
4. Machines can share verified code for identical programs. The cache holds weak references. New images use `vm.loader` in steps. The entry point takes no arguments. The [pool](../computer/machine/pool.lua) checks installed RAM and the shared quota after reclaiming BIOS memory.
5. On success the BIOS call never returns. The new CPU starts with a clean stack and initialized RAM. The program clock, keyboard queue and palette reset. Disks stay connected and devices get fresh handles. The next program cannot use port 24 even if it has the same bytes as the BIOS.
6. [`d2_boot_device()`](../computer/sdk/include/d2_devices.h) calls port 25 with zero. It returns the current source handle, -4 after removal of the boot floppy or -1 on direct launch and in firmware.

On failure the BIOS keeps control. In addition to [bus errors](HARDWARE.md), -8 means checksum mismatch, -9 invalid D2IR, -10 insufficient installed RAM and -14 exhausted pool RAM. The guest header parser distinguishes an unknown record (-11) from a blank sector (-12).

## Display, input and settings

Firmware draws on a 640×400 [INDEX8 buffer](../computer/firmware/screen.h). The 80×25 grid uses 8×16 glyphs from a [GNU Unifont 16.0.04 subset](../computer/firmware/font.h) under [SIL OFL 1.1](../computer/licenses/OFL-Unifont.txt).

Port 27 is firmware-only. Pass -1 to read settings. Valid writes are 0-3. Bit 0 tries the HDD first and bit 1 skips the menu. Both start clear. A failed save keeps the previous settings and leaves Setup open.

Applications can access ports 26, 28 and 29 through the [SDK](ABI.md). Firmware handles coordinates and polls input and floppy generation every 20 ms at the logo and every 35 ms in menus. It publishes only changed frames.
