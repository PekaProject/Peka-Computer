<h1 align="center">Peka Computer</h1>

<p align="center"><a href="README.md">English</a> · Русский</p>

Материнская плата M1 соединяет [процессор D2](https://github.com/PekaProject/D2/blob/main/README.ru.md) с памятью, накопителями, графикой, звуком и сетью. BIOS загружает ядро с любого диска, который соответствует [протоколу D2B1](docs/ru/KERNEL.md).

## Первое ядро

```sh
task test:kernel
```

Команда соберёт BIOS и [небольшое ядро](computer/examples/kernel). Ядро загрузит с диска вторую программу и даст ей доступ к последовательному порту. [Проверка](computer/tests/kernel.lua) ждёт от программы букву `K`.

Понадобятся Git, Python 3.10+, [Task](https://taskfile.dev/), LuaJIT 2.1 и [инструменты D2](https://github.com/PekaProject/D2/blob/main/docs/ru/D2CC.md). Task скачает версию D2 из [peka.lock](peka.lock).

[Как встроить M1](computer/README.ru.md) · [BIOS](docs/ru/BIOS.md) · [Устройства](docs/ru/DEVICES.md) · [ABI](docs/ru/ABI.md) · [Лицензия](LICENSE)
