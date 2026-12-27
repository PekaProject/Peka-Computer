-- На одной границе шага может быть несколько опросов ввода.
-- Порядок нажатий и отпусканий одинаков у исполнителя и у копии.
local binary = require("machine.binary")
local pointer = require("machine.pointer")
local word, long = binary.word, binary.long
local M = { limit = 8192, release = binary.half(0), power = binary.half(1) .. "P" }

local function signed(s, i)
    local n = binary.short(s, i)
    return n >= 32768 and n - 65536 or n
end

-- Сначала проверяем весь пакет, затем меняем состояние платы.
local function valid(flags, a, b, c, d, points, data)
    local chars = #data - points * 10
    if flags >= 32 or math.max(a, b, c) > 2147483647 or d > 2097151
        or points > 32 or chars < 0 or chars > 1600 or chars % 4 ~= 0 then return end
    for i = 1, points * 10, 10 do
        if bit.band(binary.long(data, i + 4), 0xfffcfff8) ~= 0 then return end
    end
    return true
end

local function apply(pc, flags, a, b, c, d, points, data)
    if flags >= 16 then pc:releaseKeys() end
    pc:buttons(flags % 8)
    pc:keyboard(a, 0)
    pc:keyboard(b, 1)
    pc:keyboard(c, 2)
    pc:keyboard(d, 3)
    local head = math.floor(flags / 8) % 2
    if head < pc.hardware.outputs then pc.focusOutput = head end
    for i = 1, points * 10, 10 do
        pointer.push(pc, signed(data, i), signed(data, i + 2), binary.long(data, i + 4), signed(data, i + 8))
    end
    for i = points * 10 + 1, #data, 4 do pc:input(binary.long(data, i)) end
    return true
end

function M.apply(pc, flags, a, b, c, d, points, data)
    if not valid(flags, a, b, c, d, points, data) then return end
    if pc.executor then
        local bytes = string.char(flags, points) .. word(a) .. word(b) .. word(c) .. word(d) .. data
        return pc.executor:enqueue(binary.half(#bytes) .. bytes)
    end
    return apply(pc, flags, a, b, c, d, points, data)
end

-- nil вместо ПК позволяет проверить запись целиком до передачи исполнителю.
function M.play(pc, bytes)
    if #bytes > M.limit then return end
    local i = 1
    while i <= #bytes do
        if i + 1 > #bytes then return end
        local n = binary.short(bytes, i)
        i = i + 2
        if i + n - 1 > #bytes then return end
        if n == 0 then
            if pc then pc:releaseKeys() end
        elseif n == 1 and bytes:sub(i, i) == "P" then
            if pc then pc:pressPower() end
        elseif n >= 18 then
            local flags, points = bytes:byte(i, i + 1)
            local a, b, c, d = long(bytes, i + 2), long(bytes, i + 6), long(bytes, i + 10), long(bytes, i + 14)
            local data = bytes:sub(i + 18, i + n - 1)
            if not valid(flags, a, b, c, d, points, data) then return end
            if pc then apply(pc, flags, a, b, c, d, points, data) end
        else
            return
        end
        i = i + n
    end
    return true
end

return M
