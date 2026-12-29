# Как встроить M1

[English](https://github.com/PekaProject/Peka-Computer/blob/main/computer/README.md) · Русский

[Пример на LuaJIT](https://github.com/PekaProject/Peka-Computer/blob/main/docs/ru/PLATFORM.md) загружает ядро с дискеты. По команде `task package` в `dist/` появится архив с VM, устройствами M1, прошивкой и примером ядра с приложением.

## Службы хоста

Включите пути `core/?.lua` и `computer/?.lua` в `package.path`. Создайте окружение один раз через `require("machine.platform").new(host)`. Для LuaJIT есть [готовое подключение](https://github.com/PekaProject/Peka-Computer/blob/main/computer/host/peka.lua).

| Поле хоста | Назначение |
| --- | --- |
| `memory` | Адаптер памяти для D2 |
| `version` | Строка из `computer/VERSION` |
| `firmware()` | Читает `build/programs/bios.d2` при запуске с BIOS |
| `font()` | Читает `computer/fonts/unifont.bitmap`, если хост предоставляет шрифт |
| `crypto` | Необязательный адаптер проверки подписей |
| `manual` | Дополнение к справке, до 16 КиБ |

Гость проверяет доступность служб через `d2_machine_caps()`. Порт 43 всегда сообщает версию M1.

## Запуск компьютера

Вызовите `local pc, pool = platform.boot(parts, devices)`. Порядок слотов указан в [hardware.lua](https://github.com/PekaProject/Peka-Computer/blob/main/computer/machine/hardware.lua). Передайте часы в секундах, RTC, диски и дополнительные устройства. При завершении вызовите `pool:clear()`.

`platform.sectors.memory(bytes, sectors)` оставляет исходные данные на месте и хранит изменённые страницы в памяти. Для сохранения между запусками передайте своё хранилище в `platform.sectors.open`.

`pc:run(budget)` возвращает состояние, стоимость и данные события. При `sleep` третий результат задаёт паузу в секундах. На `frame` хост может показать текущий видеовыход. Физические клавиши передавайте через `pc:keyboard(mask, bank)`. Номера четырёх групп начинаются с нуля, порядок битов задан константами `D2_SCAN_*` в [d2.h](https://github.com/PekaProject/Peka-Computer/blob/main/computer/sdk/d2.h). Текст передавайте отдельно через `pc:input(string)`.

## USB

Для двух портов задайте `devices.usb = {}` до запуска. Подключить устройство можно через `pc.bus:plug(1, spec)`, извлечь через `pc.bus:plug(1, nil)`.

- В `spec` укажите `protocol`, `version` и функцию `open(emit, active)`.
- Она возвращает объект с методом `request(op, data, capacity)` и необязательным `close()`.
- Вызов `emit(bytes)` ставит событие в очередь, `active()` проверяет, открыт ли сеанс.

Ядро работает с сообщениями до 4096 байт через [порт 44](https://github.com/PekaProject/Peka-Computer/blob/main/docs/ru/ABI.md#usb) и [d2_usb.h](https://github.com/PekaProject/Peka-Computer/blob/main/computer/sdk/include/d2_usb.h).

Для [сборки ядра](https://github.com/PekaProject/Peka-Computer/blob/main/docs/ru/KERNEL.md) через D2 SDK добавьте к d2cc `-nostdlib -I computer/sdk -I computer/sdk/include`. Загрузочная запись описана в [d2_boot.h](https://github.com/PekaProject/Peka-Computer/blob/main/computer/sdk/include/d2_boot.h).

[Устройство платы](https://github.com/PekaProject/Peka-Computer/blob/main/docs/ru/ARCHITECTURE.md) · [Лицензии шрифта и таблиц ширины символов](https://github.com/PekaProject/Peka-Computer/tree/main/computer/licenses)
