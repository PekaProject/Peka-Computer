# Peka Computer

В архиве есть загрузочный диск с небольшим ядром и одной программой. Распакуйте архив и запустите пример в LuaJIT 2.1 с FFI.

```sh
luajit platforms/standalone/console.lua build/kernel.img
```

Ядро запускает дочерний процесс. Тот запрашивает доступ к последовательному порту и после разрешения пишет в него букву `K`. Строка `D2B1   +   IPC   +   SERIAL     OK` на экране означает, что обмен состоялся. Обе программы лежат в `examples/kernel/`.

## Свой диск

Вместо `build/kernel.img` передайте путь к загрузочному образу. Например, для диска из архива PekOS можно сразу выполнить две команды.

```sh
luajit platforms/standalone/console.lua hdd.img --shift "ver" "dir"
```

`--shift` пропускает автозапуск рабочего стола PekOS. Уберите `"ver" "dir"` для ручного ввода. Пока консоль ждёт ввода, виртуальное время стоит. Записи на диск остаются в памяти до выхода. Для графики, звука, захвата мыши и внешней сети нужен свой адаптер.

Отдельный файл D2IR можно запустить в обход BIOS командой `luajit platforms/standalone/run.lua program.d2`.

## Встроить в другой движок

Включите пути `core/?.lua` и `computer/?.lua` в `package.path`. В `platforms/standalone/peka.lua` есть рабочий пример. Создайте окружение один раз через `require("machine.platform").new(host)`. Передайте адаптер `memory` и строку `version` из `computer/VERSION`. Для запуска с BIOS нужна функция `firmware()`, которая возвращает содержимое `build/programs/bios.d2`.

Функция `font()` для чтения `computer/fonts/unifont.bitmap` и адаптер `crypto` необязательны. Гость проверяет их наличие через `d2_machine_caps()`. Порт 43 выдаёт версию компьютера и без них.

Для одной машины вызовите `local pc,pool=platform.boot(parts,devices)`. Возвращаемый `pool` владеет ресурсами, при завершении вызовите `pool:clear()`. Слоты платы перечислены в `computer/machine/hardware.lua`. Хост передаёт часы в секундах, RTC, диски и опциональные устройства. `platform.sectors.memory(bytes,sectors)` открывает диск с неизменной основой и изменёнными страницами в памяти. Для сохранения между запусками передайте собственное хранилище в `platform.sectors.open`.

Для двух портов USB задайте `devices.usb={}` до запуска. Подключить устройство можно и позже через `pc.bus:plug(1,spec)`, извлечь через `pc.bus:plug(1,nil)`. В `spec` укажите `protocol`, `version` и функцию `open(emit,active)`. Она возвращает объект с методом `request(op,data,capacity)` и необязательным `close()`. Вызов `emit(bytes)` ставит событие в очередь, `active()` проверяет, открыт ли ещё этот сеанс. Ядро работает с сообщениями до 4096 байт через порт 44 и `computer/sdk/include/d2_usb.h`.

`pc:run(бюджет)` возвращает состояние, стоимость и данные события. При `sleep` третий результат задаёт паузу в секундах. На `frame` хост может показать текущий видеовыход. Для клавиатуры используйте `pc:keyboard(маска, группа)`. Номера четырёх групп начинаются с нуля, порядок битов задан константами `D2_SCAN_*` в `computer/sdk/d2.h`. Текст передавайте отдельно через `pc:input(строка)`. Пример обработки событий находится в `platforms/standalone/console.lua`.

Для сборки собственного ядра через независимый D2 SDK добавьте к d2cc `-nostdlib -I computer/sdk -I computer/sdk/include`. Протокол загрузки задаёт `computer/sdk/include/d2_boot.h`. Файлы лицензий шрифта и таблиц ширины символов находятся в `computer/licenses/`.

## Повтор одной программы

Для хоста с фиксированным шагом есть `machine.timeline`. Ему достаточно готового D2IR и таблицы неизменяемых ресурсов с числовыми ключами. Этот пример запускается из корня комплекта с программой, которая выдаёт кадры или ожидает ввод.

```lua
local host = dofile("platforms/standalone/peka.lua")
local timeline = require("machine.timeline")
local file = assert(io.open("program.d2", "rb"))
local image = host.vm.prepare(file:read("*a"))
file:close()
local parts = timeline.spec(host.hardware.factory)
local run = timeline.new(host, image, {}, parts)
local first = assert(run:step(""))
print(first.seq, first.signature, #first.pcm)

local snapshot = run:save()
if snapshot then
    local copy = timeline.new(host, image, {}, parts, snapshot)
    assert(run:step("").signature == copy:step("").signature)
    copy.pc:disconnect()
end
run.pc:disconnect()
```

`step` принимает двоичную запись `machine.events`. Пустая строка сохраняет состояние нажатых клавиш. Шаг продвигает часы на 1/20 секунды. В результате есть номер шага, контрольная сумма, звук PCM с частотой `rate` и обновившиеся выходы с индексами 0 и 1. В поле `frame` лежит строка RGBA. При остановке возвращаются `nil`, причина и код. Снимок возможен между операциями с устройствами. Сохраните его вместе с идентификатором программы и ресурсов в доверенной памяти хоста.

## Исполнение в отдельных процессах

`python platforms/standalone/workers.py --image program.d2 --slots 3 -- my-host` запускает ваш хост с локальной службой для трёх ПК. Нужны Python 3.10+ и LuaJIT с FFI. Путь к исполняемому файлу LuaJIT можно задать в `LUAJIT`. Параметры `--resource ID FILE` и `--text ID TEXT` добавляют ресурсы. Каждый открытый ПК получает свой процесс. Вызов с `--at X Y Z` задаёт координаты для игрового сервера и включает восстановление после сбоя.

Хост читает `PEKA_EXECUTOR` в формате `порт:ключ:отпечаток:байты-ОЗУ`. Для каждого ПК он открывает соединение с `127.0.0.1`, отправляет ключ из 64 ASCII-символов и пять байт `timeline.spec(parts)`. Дальше перед каждой строкой в обе стороны идёт её длина в четырёх байтах little-endian. Первая строка ответа равна `B`. Длина ноль завершает сеанс.

Для `require("machine.executor").new(link, profile, spec, now)` адаптер канала реализует методы `link:send(bytes)`, `link:read()` и `link:close()`. Адаптер сам добавляет и снимает длину, а при неполном ответе возвращает `nil` без ожидания. В `profile` нужны `identity` и `ram`. Время хоста задаётся в секундах. Верните поле `executor.pc` из функции `provider.open()` и задайте `provider.ram`. Парк машин принимает такой профиль в `pool:acquire(id, provider)`. После `pool:setBackground(id, true)` вызывайте `pool:poll(now, stopped)` на каждом тике, в том числе в паузе для чтения последних ответов.

Для копии с тем же профилем используйте `machine.replica.publisher(executor, now)` на сервере и `machine.replica.follower(link, now)` на клиенте. Надёжный упорядоченный транспорт связывает функции отправки из `publisher:step(now, input, check)` с `follower:input` и `follower:check`. Они получают номер шага и запись ввода или контрольную сумму. В `follower:step(now, publish)` обработчик `publish` видит только сверенные результаты. Подтвердите их номера через `publisher:ack(seq, now)`. При ошибке закройте копию через `follower:close()` и используйте вывод сервера.
