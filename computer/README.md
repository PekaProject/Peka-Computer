# Embedding the M1

English · [Русский](https://github.com/PekaProject/Peka-Computer/blob/main/computer/README.ru.md)

See [Running an M1 in LuaJIT](https://github.com/PekaProject/Peka-Computer/blob/main/docs/PLATFORM.md) for a complete boot example. The `task package` archive in `dist/` includes the VM, M1 devices, firmware and a kernel with a small application.

## Host services

Add `core/?.lua` and `computer/?.lua` to `package.path`. Create one platform with `require("machine.platform").new(host)`. [peka.lua](https://github.com/PekaProject/Peka-Computer/blob/main/computer/host/peka.lua) shows the default LuaJIT setup.

| Host field | Purpose |
| --- | --- |
| `memory` | Memory adapter for D2 |
| `version` | Version string from `computer/VERSION` |
| `firmware()` | Read `build/programs/bios.d2` for a BIOS boot |
| `font()` | Optional reader for `computer/fonts/unifont.bitmap` |
| `crypto` | Optional verification adapter |
| `manual` | Optional host documentation, up to 16 KiB |

Guests can check the available services with `d2_machine_caps()`. Port 43 always reports the M1 version.

## Running a computer

Call `local pc, pool = platform.boot(parts, devices)`. Use the slot order in [hardware.lua](https://github.com/PekaProject/Peka-Computer/blob/main/computer/machine/hardware.lua). Supply a clock in seconds, an RTC, disks and any additional devices. Call `pool:clear()` when finished.

`platform.sectors.memory(bytes, sectors)` keeps the original bytes intact and stores changed pages in memory. For persistence, supply a store to `platform.sectors.open`.

`pc:run(budget)` returns the state, cost and event data. On `sleep` the third result is a delay in seconds. On `frame` the host can present the current output. Send physical keys with `pc:keyboard(mask, bank)`. The four banks start at zero and follow `D2_SCAN_*` in [d2.h](https://github.com/PekaProject/Peka-Computer/blob/main/computer/sdk/d2.h). Send text separately with `pc:input(string)`.

## USB

Pass `devices.usb = {}` at boot to expose two ports. Use `pc.bus:plug(1, spec)` to attach a device and `pc.bus:plug(1, nil)` to unplug it.

- Set `protocol`, `version` and `open(emit, active)` on `spec`.
- Return an object with `request(op, data, capacity)` and optionally `close()`.
- `emit(bytes)` queues an event. `active()` checks that the session is still open.

[Port 44](https://github.com/PekaProject/Peka-Computer/blob/main/docs/ABI.md#usb) carries kernel messages up to 4096 bytes. See [d2_usb.h](https://github.com/PekaProject/Peka-Computer/blob/main/computer/sdk/include/d2_usb.h).

To [build a kernel](https://github.com/PekaProject/Peka-Computer/blob/main/docs/KERNEL.md) with the D2 SDK, pass `-nostdlib -I computer/sdk -I computer/sdk/include` to d2cc. [d2_boot.h](https://github.com/PekaProject/Peka-Computer/blob/main/computer/sdk/include/d2_boot.h) defines the boot record.

[Architecture](https://github.com/PekaProject/Peka-Computer/blob/main/docs/ARCHITECTURE.md) · [Font and character width licenses](https://github.com/PekaProject/Peka-Computer/tree/main/computer/licenses)
