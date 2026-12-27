-- Целочисленные поля с младшим байтом вперёд. Границы задаёт формат сообщения.
local M = {}
local char, floor = string.char, math.floor
local function half(n)
    return char(n % 256, floor(n / 256) % 256)
end
local function word(n)
    return half(n) .. half(floor(n / 65536))
end
M.half, M.word = half, word

function M.short(s, i)
    local a, b = s:byte(i, i + 1)
    return a + b * 256
end

function M.long(s, i)
    return M.short(s, i) + 65536 * M.short(s, i + 2)
end

return M
