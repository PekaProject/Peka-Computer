# Peka Computer

Плата M1 соединяет [процессор D2](https://github.com/PekaProject/D2) с памятью, видео, звуком, накопителями и сетью. Прошивка загружает ядро с диска. В комплекте есть небольшое ядро, которое запускает программу и разрешает ей записать символ в последовательный порт.

## Первый запуск

Нужны Git, Python 3.10+, Task, CMake 3.20+, C++17, LLVM и Clang 21, LuaJIT 2.1.

```sh
task test:kernel
```

Команда скачает версию D2 из [peka.lock](peka.lock), соберёт BIOS и пример в [computer/examples/kernel](computer/examples/kernel) и проверит результат. Для запуска с собственным диском есть [Standalone](https://github.com/PekaProject/Standalone).

[Подключение к хосту](computer/README.md) · [BIOS](docs/BIOS.md) · [Устройства](docs/DEVICES.md) · [ABI](docs/ABI.md)
