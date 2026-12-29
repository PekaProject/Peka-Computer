# Peka Computer

Для встраивания в свой хост возьмите архив из каталога dist после выполнения команды task package. Внутри лежат прошивка, ядро с примером приложения, VM и устройства M1. Чтобы запустить этот диск в консоли, передайте build/kernel.img программе [Standalone](https://github.com/PekaProject/Standalone).

Включите пути `core/?.lua` и `computer/?.lua` в `package.path`. В `computer/host/peka.lua` есть рабочий пример. Создайте окружение один раз через `require("machine.platform").new(host)`. Передайте адаптер `memory` и строку `version` из `computer/VERSION`. Для запуска с BIOS нужна функция `firmware()`, которая возвращает содержимое `build/programs/bios.d2`.

Функция `font()` для чтения `computer/fonts/unifont.bitmap` и адаптер `crypto` необязательны. Гость проверяет их наличие через `d2_machine_caps()`. Порт 43 выдаёт версию компьютера и без них.

Для одной машины вызовите `local pc,pool=platform.boot(parts,devices)`. Возвращаемый `pool` владеет ресурсами, при завершении вызовите `pool:clear()`. Слоты платы перечислены в `computer/machine/hardware.lua`. Хост передаёт часы в секундах, RTC, диски и опциональные устройства. `platform.sectors.memory(bytes,sectors)` открывает диск с неизменной основой и изменёнными страницами в памяти. Для сохранения между запусками передайте собственное хранилище в `platform.sectors.open`.

Для двух портов USB задайте `devices.usb={}` до запуска. Подключить устройство можно и позже через `pc.bus:plug(1,spec)`, извлечь через `pc.bus:plug(1,nil)`. В `spec` укажите `protocol`, `version` и функцию `open(emit,active)`. Она возвращает объект с методом `request(op,data,capacity)` и необязательным `close()`. Вызов `emit(bytes)` ставит событие в очередь, `active()` проверяет, открыт ли ещё этот сеанс. Ядро работает с сообщениями до 4096 байт через порт 44 и `computer/sdk/include/d2_usb.h`.

`pc:run(бюджет)` возвращает состояние, стоимость и данные события. При `sleep` третий результат задаёт паузу в секундах. На `frame` хост может показать текущий видеовыход. Для клавиатуры используйте `pc:keyboard(маска, группа)`. Номера четырёх групп начинаются с нуля, порядок битов задан константами `D2_SCAN_*` в `computer/sdk/d2.h`. Текст передавайте отдельно через `pc:input(строка)`. Пример обработки событий находится в [Standalone](https://github.com/PekaProject/Standalone/blob/main/platforms/standalone/console.lua).

Для сборки собственного ядра через независимый D2 SDK добавьте к d2cc `-nostdlib -I computer/sdk -I computer/sdk/include`. Протокол загрузки задаёт `computer/sdk/include/d2_boot.h`. Файлы лицензий шрифта и таблиц ширины символов находятся в `computer/licenses/`.
