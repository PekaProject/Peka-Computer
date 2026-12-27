-- Исполнение профиля прямой загрузки с общими для всех хостов часами.
-- Внешнего времени, сети, дисков, микрофона и каталогов хоста здесь нет.
local hardware = require("machine.hardware")
local events = require("machine.events")
local mixer = require("machine.mixer")
local archive = require("machine.archive")
local context = require("vm.context")
local pointer = require("machine.pointer")
local checkpoint = require("machine.checkpoint")

local M = { hz = 20, interval = 32 }
local Timeline = {}
Timeline.__index = Timeline

local parts = {
    { "d2_cpu50", "d2_cpu100", "d2_cpu200" },
    { "d2_ram8", "d2_ram16", "d2_ram32" },
    { "d2_ram8", "d2_ram16", "d2_ram32" },
    { "d2_video" }, { "d2_pcm", "d2_fm" }
}

function M.spec(slots)
    local codes = {}
    for i, choices in ipairs(parts) do
        local slot = slots[i + 1]
        local code = not slot and 0
        for j, name in ipairs(choices) do
            if name == slot then code = j end
        end
        codes[i] = assert(code, "Неизвестная деталь")
    end
    return string.char(unpack(codes))
end

function M.hardware(spec, required)
    if #spec ~= #parts then return end
    local slots = { "d2_m1" }
    for i, choices in ipairs(parts) do
        local n = spec:byte(i)
        if n > #choices then return end
        slots[i + 1] = choices[n] or false
    end
    local config = hardware.configure(slots, required)
    if not config then return end
    config.lan, config.models[12], config.models[13] = false, nil, nil
    return config, slots
end

function M.new(platform, image, resources, spec, snapshot)
    local config, slots = M.hardware(spec, image.ram)
    assert(config, "Недопустимая конфигурация платы")
    local t = setmetatable({ seq = 0, signature = 0, frames = {} }, Timeline)
    local function clock() return t.seq / M.hz end
    local function rtc() return math.floor(clock()) end
    local pc = platform.computer.new(image)
    for id, data in pairs(resources) do pc:attach(id, data) end
    checkpoint.prepare(pc)
    pc.box = { inv = 1, parts = slots }
    local audio = config.audio and mixer.device(config.audio == "d2_fm", clock)
    t.pc = platform.connect(pc, nil, config, { direct = true, clock = clock, rtc = rtc, sound = audio })
    -- Такой же предел D2-100, как при 60 квантах по 2 млн в секунду.
    t.credit = 120000000 / M.hz * config.speed / 100
    if snapshot then checkpoint.restore(t, platform, snapshot) end
    return t
end

Timeline.save = checkpoint.save

-- Контрольная точка включает каждый байт ОЗУ и живые регистры.
-- Не материализуем второй снимок в памяти и не отдаём его наблюдателям.
local function fingerprint(pc, w)
    function w:pages(size, read)
        self:u(size)
        for offset = 0, size - 1, 65536 do
            self:u(archive.sum(read(offset, math.min(65536, size - offset))))
        end
    end
    context.save(pc.cpu, w)
    checkpoint.transient(pc, w)
    w:d(pc.wakeAt or 0)
    w:u(pc.pending and pc.pending.done or 0)
    w:u(pc.videoCost or 0)
    if pc.sound then pc.sound:save(w) end
end

-- На каждом шаге сверяем ещё и наблюдаемый результат. Несовпавший
-- кадр или блок PCM не должен даже кратковременно попасть в HUD.
local function signature(t, input, result)
    local pc, w = t.pc, archive.writer()
    w:u(t.signature)
    w:u(t.seq)
    w:str(input)
    w:d(pc.cpu.steps)
    w:str(result.serial)
    w:u(result.flags)
    w:u(result.mode)
    w:u(result.rate)
    w:str(result.pcm)
    w:str(result.cursor or "")
    for head = 0, 1 do
        local out = result[head]
        w:bool(out)
        if out then
            w:u(out.seq)
            w:u(out.w)
            w:u(out.h)
            w:str(out.frame)
        end
    end
    if t.seq % M.interval == 0 then fingerprint(pc, w) end
    return archive.sum(table.concat(w.parts))
end

local function cursor(pc)
    local p = pc.card and pc.card.pointer
    local sprite = p and pc.card.sprites[p.id]
    if not sprite then return end
    return string.char(sprite.w, sprite.h, p.x, p.y) ..
        pc.cpu.image.memory.read(sprite.ram, 0, sprite.w * sprite.h * 4)
end

function Timeline:step(input)
    local pc = self.pc
    assert(events.play(pc, input), "Повреждена запись ввода")
    local left = self.credit
    while left > 0 do
        local state, spent, reason = pc:run(math.min(32768, left))
        if state == "frame" or state == "sleep" then break end
        if state ~= "budget" then return nil, state, reason end
        left = left - math.max(1, spent)
    end
    self.seq = self.seq + 1
    local pcm, rate
    if pc.sound then
        if pc.sound.song then pc.sound:update() end
        pcm, rate = pc.sound.output.pull(pc:seconds())
    end
    local result = {
        seq = self.seq, serial = pc.serial, pcm = pcm or "", rate = rate or 0,
        mode = pointer.settings(pc), cursor = cursor(pc),
        flags = (pc.textMode and 1 or 0) + (pc.guestPaste and 2 or 0) + (pc.softPower and 4 or 0)
    }
    for head = 0, pc.hardware.outputs - 1 do
        local frame, seq, w, h = pc:output(head)
        if frame and seq ~= self.frames[head] then
            result[head] = { frame = frame, seq = seq, w = w, h = h }
            self.frames[head] = seq
        end
    end
    self.signature = signature(self, input, result)
    result.signature = self.signature
    return result
end

return M
