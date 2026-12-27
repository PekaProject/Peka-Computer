-- Представитель отдельной VM в парке компьютеров. Канал предоставляет
-- неблокирующие read/send и close. Его конкретный транспорт выбирает хост.
local timeline = require("machine.timeline")
local worker = require("machine.worker")
local events = require("machine.events")
local graphics = require("machine.graphics")
local pointer = require("machine.pointer")
local sound = require("machine.sound")
local Executor, Board = {}, { output = graphics.output }
Executor.__index, Board.__index = Executor, Board
Executor.history = 64

function Executor.new(link, profile, spec, now)
    local self = setmetatable({
        link = link, identity = profile.identity, ram = profile.ram, spec = spec,
        seq = 0, done = 0, deadline = now + 10, input = "", log = {}
    }, Executor)
    local config = assert(timeline.hardware(spec, self.ram))
    local pc = setmetatable({
        executor = self, frames = 0, serial = "", hardware = config, card = { sprites = {} }, inputMode = 0
    }, Board)
    if config.audio then
        local function pull()
            local pcm, rate = self.pcm, self.rate
            self.pcm = nil
            if pcm and #pcm > 0 then return pcm, rate end
        end
        pc.sound = sound.new({ remote = true, pull = pull })
    end
    self.pc = pc
    return self
end

function Board:disconnect()
    if self.sound then self.sound:close() end
    self.executor.link:close()
end

function Board:seconds()
    return self.executor.done / timeline.hz
end

function Board:startClock(clock)
    self.clock = clock
    if self.sound then self.sound:resume() end
end

function Board:suspend()
    self.clock = nil
    self:releaseKeys()
    if self.sound then self.sound:suspend() end
end

function Board:releaseKeys()
    -- Отпускание должно пройти даже при переполненной очереди.
    self.executor.input = events.release
end

function Board:pressPower()
    if not self.softPower then return false end
    -- Кнопка корпуса остаётся нажатой и при передаче клавиатуры.
    self.executor.power = true
    return true
end

function Executor:enqueue(bytes)
    if #self.input + #bytes + #events.power > events.limit then return end
    self.input = self.input .. bytes
    return true
end

function Executor:record(seq)
    local r = self.log[seq % self.history]
    if r and r.seq == seq then return r end
end

local function present(pc, r)
    pc.serial = r.serial
    pc.textMode, pc.guestPaste, pc.softPower = r.flags % 2 == 1, bit.band(r.flags, 2) ~= 0, r.flags >= 4
    pointer.mode(pc, r.mode)
    for head = 0, 1 do
        local out = r[head]
        if out then
            local view = head == 0 and pc or pc.card[head] or {}
            view.previous = out.delta and view.frame
            view.delta = out.delta
            view.frame, view.frames, view.width, view.height = out.frame, out.seq, out.w, out.h
            view.encoded = out.encoded
            if head == 1 then pc.card[1] = view end
        end
    end
    if r.cursor ~= pc.cursor then
        local card = pc.card
        card.pointer, card.sprites[1], pc.cursor = nil, nil, r.cursor
        if r.cursor then
            local w, h, x, y = r.cursor:byte(1, 4)
            card.pointer = { id = 1, x = x, y = y }
            card.sprites[1] = { w = w, h = h, ram = r.cursor:sub(5) }
        end
    end
end

function Executor:poll(now, running)
    self.pcm = nil
    -- Второе место в окне сглаживает разброс времени кадра. Зависший
    -- процесс не может накопить неограниченную очередь или задержать соседа.
    for _ = 1, 2 do
        local data = self.link:read()
        if not data then break end
        if not self.ready then
            assert(data == "B", "Не получено приветствие исполнителя")
            self.ready = true
        else
            local r, reason = worker.decode(data, self.link.memory)
            if not r then
                if reason == "restart" then self.pc.powerRequest = "restart" end
                if reason == "halt" or reason == "restart" then return "halt", 0 end
                error(reason)
            end
            assert(r.seq == self.done + 1 and r.seq <= self.seq, "Нарушена очередь ответов")
            self.done = r.seq
            self:record(r.seq).signature = r.signature
            if #r.pcm > 0 then
                self.pcm = (self.rate == r.rate and self.pcm or "") .. r.pcm
                self.rate = r.rate
            end
            present(self.pc, r)
        end
        self.deadline = now + 5
    end
    if not self.ready or self.done < self.seq then
        assert(now < self.deadline, "Исполнитель не отвечает")
    end
    if not self.ready or not running or self.seq - self.done >= 2 then return end
    if self.next and now + .005 < self.next then return end
    self.next = math.max(now - .015, self.next or now) + 1 / timeline.hz
    if self.done == self.seq then self.deadline = now + 5 end
    assert(self.seq < 4294967295, "Исчерпан номер шага")
    self.seq = self.seq + 1
    local input = self.power and self.input .. events.power or self.input
    self.link:send(worker.request(self.seq, input, self.prepare))
    self.log[self.seq % self.history] = { seq = self.seq, input = input }
    self.prepare, self.input, self.power = nil, "", nil
end

return Executor
