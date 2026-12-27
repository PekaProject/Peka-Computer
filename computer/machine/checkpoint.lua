-- Локальная точка восстановления исполнителя прямой загрузки.
-- D2H6 отвечает за VM и устройства, дополнение за ввод и точный ход микшера.
-- Этот формат остаётся внутри службы, из сети он не загружается.
local archive = require("machine.archive")
local binary = require("machine.binary")
local hibernate = require("machine.hibernate")
local M = {}

function M.prepare(pc)
    pc.resourceSums = {}
    for id in pairs(pc.resources) do hibernate.resourceSum(pc, id) end
end

function M.transient(pc, w)
    w:u(pc.keys)
    w:u(pc.focusOutput or 2)
    local keys = pc.keyboardState
    for i = 0, 3 do
        local group = keys[i]
        w:u(group.mask)
        w:u(#group)
        for _, mask in ipairs(group) do w:u(mask) end
    end
    w:u(keys.count)
    for i = 0, keys.count - 1 do w:u(keys.events[(keys.head + i) % 64]) end
    local points, text = pc.mouseQueue or {}, pc.textQueue
    w:u(#points)
    for _, e in ipairs(points) do
        w:u(e.x + 32768)
        w:u(e.y + 32768)
        w:u(e.buttons)
        w:u(e.wheel + 32768)
    end
    w:u(text and text.last - text.first or 0)
    if text then
        for i = text.first + 1, text.last do w:u(text[i]) end
    end
    if pc.sound then pc.sound.output.save(w, pc.sound) end
end

local function apply(pc, r)
    pc.keys = r:u(7)
    local focus = r:u(2)
    if focus ~= 2 then pc.focusOutput = focus end
    local keys = pc.keyboardState
    for i = 0, 3 do
        local group = keys[i]
        group.mask = r:u(2147483647)
        for j = 1, r:u(32) do group[j] = r:u(2147483647) end
    end
    keys.count = r:u(64)
    for i = 0, keys.count - 1 do keys.events[i] = r:u(380) end
    local n = r:u(32)
    if n > 0 then pc.mouseQueue = {} end
    for i = 1, n do
        pc.mouseQueue[i] = {
            x = r:u(65535) - 32768, y = r:u(65535) - 32768, buttons = r:u(), wheel = r:u(65535) - 32768
        }
    end
    n = r:u(1024)
    if n > 0 then pc.textQueue = { first = 0, last = n } end
    for i = 1, n do pc.textQueue[i] = r:u(0x11001f) end
    if pc.sound then pc.sound.output.restore(r, pc.sound) end
end

function M.save(t)
    local pc = t.pc
    -- Снимок не должен сам завершать растеризацию или продвигать FM.
    if pc.rasterJob or pc.shareJob or pc.pending or pc.sound and pc.sound.song then return end
    local w = archive.writer()
    w:raw("D2T1")
    w:u(t.seq)
    w:u(t.signature)
    M.transient(pc, w)
    local state = w:finish()
    local snapshot = hibernate.save(pc, { image = pc.cpu.image })
    return binary.word(#state) .. state .. snapshot
end

function M.restore(t, platform, data)
    assert(t.seq == 0 and #data > 4)
    local n = binary.long(data, 1)
    assert(n <= 131072 and n < #data - 4)
    local r = archive.reader(data:sub(5, 4 + n))
    assert(r:raw(4) == "D2T1")
    local pc = t.pc
    local pool = platform.pool.new(pc.cpu.image, pc.hardware.ram, 1)
    pool.bytes = pc.cpu.size
    hibernate.restore(data:sub(5 + n), pc, pool, platform.vm.loader)
    t.seq, t.signature = r:u(), r:u()
    -- Виртуальные часы всегда отсчитывают время от первого шага.
    pc.elapsed, pc.since = 0, 0
    apply(pc, r)
    r:finish()
    for head = 0, pc.hardware.outputs - 1 do
        local _, seq = pc:output(head)
        t.frames[head] = seq
    end
    return t
end

return M
