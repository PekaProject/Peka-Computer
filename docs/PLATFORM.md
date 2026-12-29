# Running an M1 in LuaJIT

English · [Русский](ru/PLATFORM.md)

A program that only needs a few ports can run on [D2 alone](https://github.com/PekaProject/D2/blob/main/examples/d2/host.lua). For an M1 with firmware, disks and a display, use the [Peka Computer host](../computer/host/peka.lua).

## Booting a disk

Run `task test:kernel` from the repository root. This builds the BIOS and `build/kernel.img`. With LuaJIT 2.1, run the following from the same directory.

```lua
local platform = dofile("computer/host/peka.lua")
local disk = assert(io.open("build/kernel.img", "rb"))
local floppy = platform.sectors.memory(disk:read("*a"), 32768, true)
disk:close()

local now = 0
local pc, pool = platform.boot(platform.hardware.factory, {
    clock = function() return now end,
    floppy = floppy,
    settings = 2,
})

for i = 1, 600 do
    local state, used, value = pc:run(32768)
    if state == "sleep" then
        now = now + value + 0.001
    elseif state == "frame" and not pc.bios then
        break
    elseif state == "fault" or state == "halt" then
        error(tostring(value))
    end
end

print(pc.serial)
pool:clear()
```

You should see `K`. The [kernel](KERNEL.md) has started a process and given it the serial port. Change `floppy` to boot a different D2B1 image.

This example skips the boot menu (`settings = 2`), advances a simulated clock on sleep and stops after the kernel's first frame. The loop bound keeps a broken image from hanging the host. A real application supplies a clock in seconds, forwards input and displays each frame.

Use `task package` to put the VM, M1, BIOS and sample disk in a single archive under `dist/`. The same script works from its root.

[Host interface](../computer/README.md) · [M1 architecture](ARCHITECTURE.md) · [Disk format](BIOS.md#d2b1-format)
