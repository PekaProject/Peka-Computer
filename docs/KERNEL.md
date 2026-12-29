# Writing a kernel for the M1

English · [Русский](ru/KERNEL.md)

The BIOS boots a [D2IR](https://github.com/PekaProject/D2/blob/main/docs/D2IR.md) program from a disk containing a [D2B1 record](BIOS.md#d2b1-format) and the image itself.

## Running the example

The [sample kernel](../computer/examples/kernel/main.c) starts a child process and grants it access to the serial port. It displays text in a 40×15 grid with [its own font](../computer/examples/kernel/font.h) and uploads a pointer to the graphics card. Install [d2cc](https://github.com/PekaProject/D2/blob/main/docs/D2CC.md#building-the-compiler) and LuaJIT.

```sh
task test:kernel
```

The test reads `K` from the serial port and checks the screen for `D2B1 + IPC + SERIAL OK`. To boot `build/kernel.img` in your own application, try the [LuaJIT host](PLATFORM.md).

With input connected, press the physical W key to draw. Left-click to mark a pixel under the pointer and press Esc to return to text. Plugging in a device shows its [USB protocol](../computer/sdk/include/d2_usb.h).

## How the child process starts

1. A second D2B1 image follows the kernel's last sector. Its offsets are relative to its own record. Use `--child` with [task disk](../computer/tools/disk.py) to build one.
2. The kernel checks the [child image](../computer/examples/kernel/child.c) length and checksum. `d2_validate` verifies D2IR and reports the RAM requirement. `D2_CREATE` allocates 128 KiB without device permissions.
3. The child checks that it cannot access either the disk or the serial port, then requests serial access with its own system call 42.
4. The kernel grants access. The child sends `K` and returns 0. The kernel releases the process, prints the result and sleeps.

`task test:kernel` also verifies that the kernel rejects a corrupted copy.

For a program with one `int main(void)` entry point and no child, use the following commands.

```sh
task cc -- computer/examples/hello.c --ram 262144 -o build/guest.d2
task disk -- build/guest.d2 --medium data -o build/guest.img
```

To install an OS to a hard disk, include the installer on your boot image. The BIOS only loads the program.

## Kernel ports

- Poll [port 39](ABI.md) with `d2_sys(D2_MACHINE_POWER,D2_POWER_BUTTON)`. The first call enables short presses. Reading returns 1 for a pending press or 0 otherwise and clears the flag.
- After saving data, use `d2_sys(D2_MACHINE_POWER,D2_POWER_OFF)` or `d2_sys(D2_MACHINE_POWER,D2_RESTART)`. Success never returns. A long press cuts power independently of the kernel.
- [d2.h](../computer/sdk/d2.h) covers clocks, sleep, input, pixels and sound. [d2_video.h](../computer/sdk/include/d2_video.h) covers text mode, video memory and drawing.
- [d2_devices.h](../computer/sdk/include/d2_devices.h) enumerates devices from zero on port 22. Port 25 identifies the boot device. Use its current generation for transfers of 1-32 sectors on port 23. Only firmware can hand off through port 24.
- [d2_process.h](../computer/sdk/include/d2_process.h) defines isolated contexts. The first image loaded from disk controls them through port 32. Children send requests to the kernel on port 33. Your kernel assigns request numbers and meanings.

| `d2_control` operation | Fields and result |
| --- | --- |
| `D2_VALIDATE` | `id=0`, `rights=0`, image address and size. Returns the RAM requirement in bytes without running code |
| `D2_CREATE` | Free `id` in 1-16, image address and size, `rights` mask. On insufficient RAM, `value` reports required bytes and `bytes` reports available space. Copying and validation consume budget |
| `D2_RUN` | Address and size of `d2_mailbox`, quantum 1-262144 in `value`. Returns `D2_QUANTUM`, `D2_EXIT`, `D2_FAULT`, `D2_REQUEST` or `D2_SLEEPING`. Read `value` for exit code, fault code or remaining sleep in ms |
| `D2_REPLY` | Resume a pending request with a result in `value`. `address` and `bytes` specify kernel data within the receiver's limit |
| `D2_KILL` | Free a context even if it is waiting for a reply |
| `D2_AVAILABLE` | Remaining bytes after the pool quota |
| `D2_GRANT` | Replace permissions. Zero revokes all four groups |
| `D2_RESET_IO` | Reset selected devices for the whole machine. Ordinary permission changes do not require a reset |
| `D2_TASK_INFO` | Existing process `id`, kernel `address` and `bytes=12`. Writes memory size and the low and high words of the D2IR step counter. Request version 2 |

On `D2_FAULT`, `value` identifies the cause. Codes -201 through -207 mean memory bounds, division by zero, conversion, stack overflow, signature, context and `trap` respectively. Other causes use -200. I/O errors use -5.

Version 2 combines `D2_IO_VIDEO` (1), `D2_IO_INPUT` (2), `D2_IO_SOUND` (4) and `D2_IO_SERIAL` (8). Multiple contexts may hold a group. Video access includes the shared graphics card and [port 36](RASTER.md). The card reads command pointers from the caller's memory. The window system manages window boundaries. Time, sleep, kernel requests and [16.16 operations in private memory](FIXED.md) require no mask. Even `D2_IO_ALL` excludes raw bus access and control of other contexts.

`d2_request` copies eight header words and up to 32768 bytes between isolated address spaces. The received `address` points to the copy in the kernel mailbox. Check the length and contents and reply with `D2_REPLY` before running the context again. When all processes are waiting, call `d2_sleep_ms` to yield the CPU. A negative return from the control port itself indicates a bad request.
