-- Общий исполняемый тест, без сети ОС, игр и профиля сервера.
return function(lab)
    local function machine(name)
        return require((lab.game and "peka:machine/" or "machine.") .. name)
    end
    local timeline, replica = machine("timeline"), machine("replica")
    local worker, executor = machine("worker"), machine("executor")
    local events, binary = machine("events"), machine("binary")
    local spec = timeline.spec(lab.hardware.factory)
    local config = assert(timeline.hardware(spec))
    assert(config.outputs == 2 and config.ram == 16*1048576 and not config.lan and not config.hdd)
    assert(not timeline.hardware("") and not timeline.hardware(spec .. "x"))
    assert(not timeline.hardware("\255" .. spec:sub(2)) and not timeline.hardware(spec, 32*1048576))
    local palette = machine("palette")
    local white, black = "\255\255\255\255", "\0\0\0\255"
    local pixels = black .. white .. "\1\0\1"
    assert(palette.expand(pixels, 2, 3) == white .. black .. white)
    assert(not palette.expand(pixels .. "\2", 2, 4))

    local image = lab.vm.prepare(lab.vm.encode({{
        types = "ii", params = 0, result = "i", code = {
            { "iconst", 1, 0 }, { "sys", 2, 4, 1 }, { "store32", 2, 1, 0 },
            { "sys", 2, 5, 1 }, { "store32", 2, 1, 4 }, { "sys", 2, 2, 1 }, { "jmp", 1 }
        }
    }}, { ram = 262144 }))
    local profile = { identity = "fixture", ram = image.ram }

    -- На границе шага ещё звучат эффект и поток PCM, не прочитаны
    -- текст, движение и короткое нажатие. Всё это переживает перезапуск.
    local original = timeline.new(lab, image, { [1] = "data" }, spec)
    local board, word = original.pc, binary.word
    local cpu, card = board.cpu, board.sound
    cpu:write(512, word(1) .. word(8000) .. word(4096) .. word(4096))
    cpu:write(4096, string.rep("\254", 4096))
    assert(card:request(cpu, 11, 512) == 0)
    local voice = card:request(cpu, 12, bit.tobit(0x80ff0001))
    assert(voice > 0 and card:request(cpu, 16, voice + 16 * 65536) == 0)
    cpu:write(512, word(11025) .. word(8192) .. word(2048))
    cpu:write(8192, string.rep("\245\2\5\255", 2048))
    assert(card:request(cpu, 35, 512) == 2048)
    assert(original:step(""))
    board.textMode, board.inputMode, board.focusOutput = true, 4, 1
    board:input("Я")
    board:keyboard(5)
    board:keyboard(0)
    lab.pointer.push(board, -20, 12, 1, -3)
    local snapshot = assert(original:save())
    local restored = timeline.new(lab, image, { [1] = "data" }, spec, snapshot)
    assert(restored.pc.focusOutput == 1 and restored.pc.mouseQueue[1].wheel == -3)
    assert(restored.pc.textQueue[1] == 1071 and restored.pc.keyboardState.count == 4)
    assert(not pcall(timeline.new, lab, image, { [1] = "other" }, spec, snapshot))
    assert(not pcall(timeline.new, lab, image, { [1] = "data" }, spec, snapshot:sub(1, -2)))
    for i = 2, timeline.interval do
        local r, other = original:step(""), restored:step("")
        assert(r.signature == other.signature and r.pcm == other.pcm and r[0].frame == other[0].frame)
        if i < 4 then assert(#r.pcm > 0) end
    end

    local function channel()
        local link = { vm = timeline.new(lab, image, {}, spec), replies = { "B" } }
        function link:read()
            return table.remove(self.replies, 1)
        end
        function link:send(cmd)
            assert(not self.closed and binary.long(cmd, 1) == self.vm.seq + 1)
            local r = assert(self.vm:step(cmd:sub(6)))
            self.replies[#self.replies + 1] = worker.encode(r)
        end
        function link:close() self.closed = true end
        return link
    end

    local main, localVM = channel(), channel()
    local source = executor.new(main, profile, spec, 0)
    local pool = lab.pool.new(image, image.ram)
    local provider = { ram = image.ram, open = function() return source.pc end }
    local pc = assert(pool:acquire("external", provider))
    assert(pool.bytes == image.ram and not pc.cpu and not pool:acquire("other"))
    pool:setBackground("external", true)
    assert(pool:tick(function() return 0 end, 1, 1000) == 0)
    local pub = assert(replica.publisher(source, 0))
    local copy = replica.follower(localVM, 0)
    local function input(n, data) return assert(copy:input(n, data)) end
    local function check(n, sum) return assert(copy:check(n, sum)) end
    assert(not copy:input(2, "") and not copy:check(1, 4))
    assert(not copy:input(1, "\1") and not copy:input(1, binary.half(1) .. "X"))
    assert(not events.play(nil, string.rep("\0", events.limit + 1)))
    assert(not pub:ack(1, 0) and not events.apply(pc, 0, 0, 0, 0, 0, 1, ""))
    assert(not source:enqueue(string.rep("x", events.limit + 1)))

    local shown = 0
    local function publish(r)
        shown = shown + 1
        assert(r.seq == shown and r[0].frame == pc.frame)
        assert(binary.long(pc.frame, 1) == (r.seq - 1) * 50)
        assert(binary.long(pc.frame, 5) == r.seq % 4)
        assert(pub:ack(r.seq, r.seq / timeline.hz))
    end
    -- Порт вывода видит только первые 256000 байт. Отличие за экраном
    -- обязана выявить контрольная точка даже при полностью одинаковом RGBA.
    for i = 1, timeline.interval + 1 do
        if i == 7 then localVM.vm.pc.cpu:write(261000, "!") end
        local now = (i - 1) / timeline.hz
        assert(events.apply(pc, 0, i % 4, 0, 0, 0, 0, ""))
        pool:poll(now)
        assert(pub:step(now, input, check))
        local ok, err = copy:step(now, publish)
        if i <= timeline.interval then assert(ok and shown == i - 1)
        else assert(not ok and err == "mismatch" and shown == i - 2) end
    end
    assert(pub.live and pc.frames == timeline.interval)
    copy:close()
    assert(localVM.closed)
    pc.softPower = true
    assert(pc:pressPower() and pc:pressPower())
    assert(events.apply(pc, 0, 7, 0, 0, 0, 0, ""))
    pc:releaseKeys()
    assert(source.input == events.release)
    pool:poll(1.8)
    assert(source:record(source.seq).input == events.release .. events.power and not source.power)
    pool:setBackground("external", false)
    pool:poll(2)
    assert(source.done == source.seq)
    pool:clear()
    assert(main.closed and pool.bytes == 0 and pool.count == 0)

    -- Пустая очередь не останавливает мир, пропавший исполнитель
    -- освобождает квоту. Долгий повтор и устаревшие подтверждения запрещены.
    local dead = { read = function() end, close = function(self) self.closed = true end }
    local broken = executor.new(dead, profile, spec, 0)
    provider.open = function() return broken.pc end
    pool:acquire("broken", provider)
    local stopped
    pool:poll(11, function(id, _, state) stopped = id == "broken" and state == "host" end)
    assert(stopped and dead.closed and pool.bytes == 0)
    local lagging = assert(replica.publisher(source, 0))
    local function sent() return true end
    local done, seq = source.done, source.seq
    source.seq, source.done = 1, 1
    assert(lagging:step(.05, sent, sent) and lagging:ack(1, .1) and lagging.live)
    source.seq, source.done = 1 + replica.window, 1 + replica.window
    assert(lagging:step(.5, sent, sent) and lagging:ack(2, .5))
    source.seq, source.done = 3 + replica.window, 3 + replica.window
    assert(not lagging:step(.6, sent, sent))
    source.seq, source.done = seq, done
    source.log[1] = nil
    assert(not replica.publisher(source, 1) and not pub:ack(1, 3) and not pub:step(10, input, check))
    local slow = replica.follower(dead, 0)
    for i = 1, replica.window do assert(slow:input(i, "")) end
    assert(not slow:input(replica.window + 1, "") and not slow:step(11, publish))
    local encoded = worker.encode(assert(main.vm:step("")))
    assert(worker.decode(encoded) and not worker.decode(encoded:sub(1, -2)))
    assert(not worker.decode(encoded .. "x") and not worker.decode(string.rep("F", 42)))
    local r = assert(main.vm:step(""))
    local out = r[0]
    out.colors, out.indexed = 2, black .. white .. string.rep("\0\1", out.w * out.h / 2)
    assert(worker.decode(worker.encode(r), image.memory)[0].frame == string.rep(black .. white, out.w * out.h / 2))
    out.indexed = out.indexed:sub(1, -2) .. "\2"
    assert(not worker.decode(worker.encode(r), image.memory))
    lab.record("Копия ПК", shown, "сверено, расхождение в скрытой ОЗУ на шаге", timeline.interval)
end
