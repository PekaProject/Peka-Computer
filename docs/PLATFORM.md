# Peka без VoxelCore

## Работа из терминала

Из корня проекта с [настроенным d2cc](D2CC.md#сборка) и LuaJIT 2.1 можно загрузить PekOS в обычном терминале.

```sh
task standalone:play
```

Введите `ver` и `dir`, затем `shutdown`. Можно передать команды сразу при запуске.

```sh
task standalone:play -- "ver" "dir"
```

[Консольная версия](../platforms/standalone/peka.lua) проходит тот же BIOS, что и мод. При загрузке PekOS она удерживает Shift, чтобы пропустить `autoexec.bat` и остаться в консоли. Изменения на диске видны до выхода. Файл образа остаётся целым.

Своё ядро можно проверить отдельно. В [этом примере](KERNEL.md) дочерняя программа запрашивает доступ к последовательному порту и отправляет букву `K`.

```sh
task computer:kernel:build
task standalone:play -- --disk build/kernel.img
task voxelcore:package -- --boot build/kernel.img --boot-label "Kernel SDK"
```

Последняя команда собирает [мод со своим ядром](KERNEL.md#мод-со-своим-диском). Для неё не нужны исходники PekOS.

При явном указании образа Shift по умолчанию отпущен. Для загрузки в обход автозапуска добавьте `--shift`.

## Свои порты без ПК

Если вам нужно выполнять программы в своей игре, начните с [D2 Runtime](../core/README.md). [Пример на LuaJIT](../examples/d2/quickstart.lua) показывает, как передать число в программу и получить его квадрат. Для запуска достаточно LuaJIT.

```sh
luajit examples/d2/quickstart.lua
```

В [следующем примере](../examples/d2/host.lua) порт 256 отдаёт показания датчика, а порт 257 принимает мощность. Программа вычитает показания из 100. Один и тот же файл запускается дважды с разными входными данными.

```sh
task d2:cc -- examples/d2/guest.c -o build/guest.d2
luajit examples/d2/host.lua build/guest.d2
```

```text
D2  23 -> 77
D2  91 -> 9
```

У [версии на Lua](../examples/d2/guest.lua) тот же интерфейс. В образ входят интерпретатор, скрипт и [функции доступа к портам](../examples/d2/bindings.c).

```sh
task d2:lua -- examples/d2/guest.lua --bindings examples/d2/bindings.c -o build/script.d2
luajit examples/d2/host.lua build/script.d2
```

Номера портов в этом примере выбраны произвольно. Вы сами определяете, какие вызовы обслуживать и сколько памяти и команд выделять каждому экземпляру. Подробности в [руководстве по D2 SDK](../core/compiler/README.md).

## Компьютер в другом движке

Для загрузки программы с диска понадобится [Peka Computer](../computer/README.md). В свой движок нужно подключить часы, накопители и ввод-вывод. Один [модуль платы M1](../computer/machine/platform.lua) работает в [консоли](../platforms/standalone/peka.lua), [VoxelCore](../platforms/voxelcore/peka/modules/platform.lua) и [Minecraft](../platforms/minecraft/src/main/resources/peka/start.lua).

Для одной машины вызовите `platform.boot(parts, devices)`. Для нескольких используйте `platform.connect`. В цикле игры передавайте бюджет команд через `pc:run`. С диска можно загрузить [PekOS](../system/README.md) или [своё ядро](KERNEL.md).

Адаптер памяти может реализовать `memory.words(owner)`. Для [порта 45](FIXED.md) он возвращает представление знаковых 32-битных слов little-endian и начальный индекс. Слова и байты должны видеть записи друг друга сразу. Standalone использует индекс 0, VoxelCore с `I32view` - 1. Если представления нет или порядок байтов другой, верните `nil` либо опустите функцию. Невыровненные обращения всегда идут по байтам.

## Команды разработки

Запускайте Task из корня репозитория. `task` показывает быстрый старт, `task --list` выводит все команды, а `task help:d2` выбирает один раздел. В имени команды сначала укажите компонент, затем действие.

| Раздел | Пример | Что произойдёт |
| --- | --- | --- |
| D2 | `task d2:build` | Сборка d2cc. Для программы с SDK платы и ОС используйте `d2:compile`, для базового SDK - `d2:cc` |
| Компьютер | `task computer:bios:build` | Сборка прошивки |
| PekOS | `task pekos:build` | Сборка установочного диска |
| Dev | `task dev:build` | Подготовка дискет DEV и SRC без запуска игры |
| Консоль | `task standalone:play` | Загрузка PekOS |
| VoxelCore | `task voxelcore:build` | Сборка мода |
| VoxelCore | `task voxelcore:dev` | Постоянный мир с DEV и SRC |
| [Minecraft](MINECRAFT.md) | `task minecraft:dev` | Клиент с отдельным постоянным профилем |
| Minecraft | `task minecraft:build` | Сборка JAR для NeoForge |
| Minecraft | `task minecraft:test` | Проверка D2 из JAR без запуска игры |
| Выпуск | `task help:release` | Команды для [подготовки выпуска](RELEASES.md) |

Для общей настройки `task doctor` ищет CMake, Clang и LuaJIT, а `task setup` дополнительно собирает d2cc. Команда `task build` собирает PekOS, Dev и мод. Для проверки импортов и тестов LuaJIT выполните `task test`. Команда `task clean` удаляет сборку компилятора и собранные паки в `build/`. Она сохраняет образы дисков, профили и архивы в `dist/`.

### Миры VoxelCore

Оба режима используют профиль `.local/profiles/play/`. Команда `task voxelcore:play` работает с миром PekaDev, а `task voxelcore:dev` - с PekaDevelopment. При запуске `task voxelcore:dev` обновляются мод и образы DEV и SRC. Дискеты подключаются через [Disk API](DISK_API.md) только в мире разработки. Расстановка ПК и выдача дискет происходят только при создании мира. При следующем открытии сохраняются инвентарь, блоки и состояние машин. Для выхода из Dev с сохранением нажмите F8.

Для сброса закройте игру и выполните `task voxelcore:reset -- dev` или `task voxelcore:reset -- play`. Команда переносит только выбранный мир в `.local/profiles/play/backups/` и выводит путь. Новый мир появится при следующем запуске. Если от предыдущего запуска осталась папка без `world.json`, перед созданием мира она тоже переносится в резервную папку.

Для одноразовой проверки используйте `task voxelcore:test`. Команды `task voxelcore:demo -- --firmware build/custom.d2` и `task voxelcore:demo -- --boot build/kernel.img` запускают отдельные сеансы с собственной программой или загрузочным образом.

## Сборка и проверка

| Команда | Результат |
| --- | --- |
| `task platform:test:deps` | Проверка импортов Python и Lua без сборки |
| `task d2:package` | Два ZIP с Runtime и исходниками SDK. LLVM не требуется |
| `task d2:sdk` | Локальная установка d2cc и базового SDK в `build/d2-sdk/` |
| `task computer:package` | Компьютер, BIOS, пример ядра и консольный хост |
| `task pekos:package` | Установочный диск и HDD |
| `task platform:package` | Все четыре комплекта в `dist/` |
| `task platform:test` | Проверка распакованных комплектов в изолированных каталогах |
| `task platform:test -- --clean` | Собирает компилятор из распакованного SDK и мод с собственным ядром без исходников PekOS |

[Как устроена Peka](ARCHITECTURE.md)

[Подготовка выпуска](RELEASES.md)
