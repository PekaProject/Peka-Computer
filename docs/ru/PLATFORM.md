# Как запустить M1 в LuaJIT

[English](../PLATFORM.md) · Русский

Если программе достаточно нескольких портов, можно [встроить один D2](https://github.com/PekaProject/D2/blob/main/examples/d2/host.lua). Для запуска с прошивкой, дисками и экраном возьмите [готовый хост M1](../../computer/host/peka.lua).

## Свой диск

В корне репозитория выполните `task test:kernel`. Команда соберёт BIOS и образ `build/kernel.img`. Из той же папки запустите этот пример в LuaJIT 2.1.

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

В консоли появится `K`. [Ядро](KERNEL.md) запустило процесс и дало ему доступ к последовательному порту. Чтобы загрузить другой образ D2B1, замените дискету `floppy`.

В примере прошивка пропускает меню загрузки (`settings = 2`), часы идут при запросах сна, а цикл завершается после первого кадра ядра. Ограничение на число шагов нужно на случай ошибки в программе. В своём приложении передавайте время в секундах, обрабатывайте ввод и показывайте каждый кадр.

Команда `task package` соберёт VM, M1, BIOS и пример диска в архив в папке `dist/`. Из корня архива можно запустить тот же сценарий.

[Интерфейс хоста](../../computer/README.ru.md) · [Устройство M1](ARCHITECTURE.md) · [Формат диска](BIOS.md#формат-d2b1)
