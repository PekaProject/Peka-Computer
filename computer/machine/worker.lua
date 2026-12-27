-- Граница между хостом и отдельным процессом Peka Computer.
-- В локальном канале есть полные кадры. Наружу уходят только сообщения
-- выбранного транспорта, у которого нет доступа к пути или памяти процесса.
local binary = require("machine.binary")
local video = require("machine.video")
local palette = require("machine.palette")
local events = require("machine.events")
local pointer = require("machine.pointer")
local word, half = binary.word, binary.half
local M = { limit = 6 * 1024 * 1024 }

function M.request(seq, input, prepare)
    assert(#input <= events.limit)
    return word(seq) .. string.char(prepare or 0) .. input
end

function M.encode(r)
    local cursor = r.cursor or ""
    local data = {
        "F", word(r.seq), word(r.signature), string.char(r.flags), half(r.mode),
        half(r.rate), half(#r.pcm), half(#r.serial), word(#cursor), r.pcm, r.serial, cursor
    }
    for head = 0, 1 do
        local out = r[head]
        data[#data + 1] = word(out and out.seq or 0)
        if out then
            data[#data + 1] = half(out.w) .. half(out.h) .. half(out.colors or 0)
            data[#data + 1] = out.indexed or out.frame
        end
    end
    return table.concat(data)
end

local function decode(data, memory)
    local i = 1
    local function take(n)
        local pos = i
        i = i + n
        assert(i <= #data + 1)
        return data:sub(pos, i - 1)
    end
    local function short() return binary.short(take(2), 1) end
    local function long() return binary.long(take(4), 1) end
    assert(#data <= M.limit and take(1) == "F")
    local r = { seq = long(), signature = long(), flags = take(1):byte(), mode = short(), rate = short() }
    local audio, serial, cursor = short(), short(), long()
    assert(r.flags <= 7 and pointer.mode({ inputMode = 0 }, r.mode) == 0)
    assert(audio <= 8820 and audio % 4 == 0 and (audio == 0 or r.rate >= 4000 and r.rate <= 22050))
    assert(serial <= 1024 and cursor <= 65540)
    r.pcm, r.serial = take(audio), take(serial)
    if cursor > 0 then
        r.cursor = take(cursor)
        local w, h, x, y = r.cursor:byte(1, 4)
        assert(w <= 128 and h <= 128 and x < w and y < h and cursor == 4 + w * h * 4)
    end
    for head = 0, 1 do
        local seq = long()
        if seq ~= 0 then
            local w, h, count = short(), short(), short()
            assert(video.valid(w, h) and count <= 256)
            local frame
            if count > 0 then
                frame = assert(palette.expand(take(4 * count + w * h), count, w * h, memory))
            else
                frame = take(w * h * 4)
            end
            r[head] = { seq = seq, w = w, h = h, frame = frame }
        end
    end
    -- Коды 0 и 1 обозначают полный кадр, 2 и 3 - дельту тех же выходов.
    while i <= #data do
        local head, len = take(1):byte(), long()
        local out, field = r[head % 2], head < 2 and "encoded" or "delta"
        assert(head < 4 and out and not out[field] and len > 7 and len <= 2700000)
        out[field] = take(len)
        assert(binary.short(out[field], 1) == out.w and binary.short(out[field], 3) == out.h)
    end
    return r
end

function M.decode(data, memory)
    if data == "H" then return nil, "halt" end
    if data == "R" then return nil, "restart" end
    local ok, r = pcall(decode, data, memory)
    if ok then return r end
    return nil, "Повреждён ответ исполнителя"
end

return M
