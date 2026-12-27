-- Сервер выпускает упорядоченные записи до завершения кванта. Копия
-- считает его одновременно с сервером, но показывает только сверенный вывод.
local events = require("machine.events")
local worker = require("machine.worker")
local M = { window = 8 }
local Publisher, Follower = {}, {}
Publisher.__index, Follower.__index = Publisher, Follower

function M.publisher(source, now)
    if source.seq > 0 and not source:record(1) then return end
    return setmetatable({
        source = source, sent = 0, proven = 0, confirmed = 0, deadline = now + 8
    }, Publisher)
end

function Publisher:ack(seq, now)
    if seq <= self.confirmed or seq > self.proven then return end
    self.confirmed, self.deadline = seq, now + 2
    -- После входа продолжаем видео, пока исполнитель не догонит сервер.
    if self.source.done - seq <= 2 then self.live = true end
    return true
end

-- Функции отправки возвращают false при исчерпании бюджета транспорта.
function Publisher:step(now, input, check)
    -- Медленная копия может исправно отвечать и всё равно отставать
    -- всё больше. После перехода на неё ставим предел и в шагах.
    if self.live and self.source.done - self.confirmed > M.window then return end
    if now >= self.deadline and self.confirmed < self.source.seq then return end
    if self.confirmed == self.source.seq then self.deadline = now + (self.live and 2 or 8) end
    while self.sent < math.min(self.confirmed + M.window, self.source.seq) do
        local r = self.source:record(self.sent + 1)
        if not r then return end
        if not input(r.seq, r.input) then break end
        self.sent = r.seq
    end
    while self.proven < math.min(self.sent, self.source.done) do
        local r = self.source:record(self.proven + 1)
        if not r or not r.signature then return end
        if not check(r.seq, r.signature) then break end
        self.proven = r.seq
    end
    return true
end

function M.follower(link, now)
    return setmetatable({
        link = link, queued = 0, issued = 0, computed = 0, proven = 0, confirmed = 0,
        jobs = {}, deadline = now + 8
    }, Follower)
end

local function issue(self)
    while self.ready and self.issued < math.min(self.queued, self.confirmed + 2) do
        self.issued = self.issued + 1
        self.link:send(worker.request(self.issued, self.jobs[self.issued].input))
    end
end

function Follower:input(seq, bytes)
    if seq ~= self.queued + 1 or seq - self.confirmed > M.window or not events.play(nil, bytes) then return end
    self.queued, self.jobs[seq] = seq, { input = bytes }
    issue(self)
    return true
end

function Follower:check(seq, signature)
    if seq ~= self.proven + 1 or seq > self.queued then return end
    self.proven, self.jobs[seq].signature = seq, signature
    return true
end

function Follower:step(now, publish)
    if now >= self.deadline and (not self.ready or self.confirmed < self.queued) then return nil, "timeout" end
    for _ = 1, 2 do
        local data = self.link:read()
        if not data then break end
        if not self.ready then
            if data ~= "B" then return nil, "boot" end
            self.ready = true
        else
            local r = worker.decode(data, self.link.memory)
            if not r or r.seq ~= self.computed + 1 or r.seq > self.issued then return nil, "sequence" end
            self.computed, self.jobs[r.seq].result = r.seq, r
        end
    end
    while self.confirmed < math.min(self.proven, self.computed) do
        local seq = self.confirmed + 1
        local job = self.jobs[seq]
        if job.result.signature ~= job.signature then return nil, "mismatch" end
        self.jobs[seq], self.confirmed = nil, seq
        self.deadline = now + 2
        publish(job.result)
    end
    if self.ready and self.confirmed == self.queued then self.deadline = now + 2 end
    issue(self)
    return true
end

function Follower:close()
    self.jobs = {}
    self.link:close()
end

return M
