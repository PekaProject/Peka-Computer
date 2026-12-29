<h1 align="center">Peka Computer</h1>

<p align="center">English · <a href="README.ru.md">Русский</a></p>

The M1 motherboard connects a [D2 processor](https://github.com/PekaProject/D2) to memory, storage, graphics, sound and a network. Its BIOS can boot any disk that follows the [D2B1 boot protocol](docs/KERNEL.md).

## Booting your first kernel

```sh
task test:kernel
```

This builds the BIOS and a [small kernel](computer/examples/kernel). The kernel loads a second program from disk and gives it access to the serial port. [The test](computer/tests/kernel.lua) expects that program to write `K`.

You'll need Git, Python 3.10+, [Task](https://taskfile.dev/), LuaJIT 2.1 and the [D2 toolchain](https://github.com/PekaProject/D2/blob/main/docs/D2CC.md). Task fetches the D2 revision in [peka.lock](peka.lock).

[Embedding the M1](computer/README.md) · [BIOS](docs/BIOS.md) · [Devices](docs/DEVICES.md) · [ABI](docs/ABI.md) · [License](LICENSE)
