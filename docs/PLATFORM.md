# Peka в своём приложении

Для выполнения готовой программы нужен [D2](https://github.com/PekaProject/D2). В этом режиме приложение отвечает за устройства. В [примере на LuaJIT](https://github.com/PekaProject/D2/blob/main/examples/d2/host.lua) хост принимает команды от двух независимых экземпляров одного образа.

Если нужны BIOS, диски и видео, подключите [Peka Computer](../computer/README.md). Плата M1 использует тот же D2. Реализация хоста для LuaJIT лежит в [computer/host](../computer/host/peka.lua).

## Свой диск

Выполните из корня Computer

```sh
task test:kernel
task package
```

Проверка загрузит [ядро](KERNEL.md) с диска и передаст управление программе через BIOS. Архив появится в dist. Внутри лежит образ build/kernel.img. Его можно открыть в [Standalone](https://github.com/PekaProject/Standalone) или установить в [VoxelCore](https://github.com/PekaProject/VoxelCore).

## Рабочий стол

[PekOS](https://github.com/PekaProject/PekOS) поставляется как диск. Для запуска хосту нужно предоставить накопитель, часы, экран и события ввода. Пример загрузки есть в [консольном клиенте](https://github.com/PekaProject/Standalone/blob/main/platforms/standalone/console.lua).
