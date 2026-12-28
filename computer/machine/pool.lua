-- ПК делят проверенный образ, но получают отдельные память, стек и устройства
local hardware=require("machine.hardware")
local Computer=require("machine.computer")
local Tasks=require("machine.tasks")
local limits=require("vm.isa").limits
local bounded=require("vm.verify").bounded
local Pool={}
Pool.__index=Pool
local function weakValues() return setmetatable({},{__mode="v"}) end

function Pool.new(image,ram_limit,count_limit,font,proof,version)
    ram_limit=ram_limit or limits.ram
    count_limit=count_limit or 64
    assert(bounded(ram_limit,1,2147483647) and bounded(count_limit,1,65536),"Неверные пределы парка ПК")
    return setmetatable({image=image,font=font,proof=proof,version=version,ram_limit=ram_limit,count_limit=count_limit,
        entries={},count=0,bytes=0,background={},cursor=1,priorityCount=0,priorityCursor=0,
        ready={},credits={},
        images=weakValues(),loading={auto=weakValues(),ref=weakValues()}},Pool)
end

-- Каждый запрос продвигает общий загрузчик на один шаг. Пока результат
-- не готов, его удерживают сами запросы, даже если первый ПК выключили.
function Pool:loadImage(request,loader,mode)
    local binary=request.binary
    local image=self.images[binary]
    if image and (not mode or mode==image.mode) then return image end
    -- Проверке без запуска достаточно ref. Готовый образ публикует
    -- вызывающая сторона после проверки сигнатуры точки входа.
    mode=mode or "ref"
    local pending=self.loading[mode]
    local job=request.job or pending[binary]
    if not job then
        job={step=loader(binary,mode)}
        pending[binary]=job
    end
    request.job=job
    if job.step then
        local ok,result=pcall(job.step)
        if ok and not result then return end
        pending[binary]=nil
        job.step,job.ok,job.result=nil,ok,result
    end
    if not job.ok then error(job.result,0) end
    return job.result
end

-- Меняем контекст только после проверки образа и успешного выделения новой памяти
function Pool:boot(pc,image,device)
    local bytes=self.bytes-pc.cpu.size+image.ram
    if image.ram>pc.hardware.ram then return -10 end
    if bytes>self.ram_limit then return -14 end
    local cpu=image:spawn()
    if pc.nic then pc.nic:release() pc.nic:associate() end
    pc.bus:handoff(device)
    self.bytes=bytes
    pc.cpu,pc.indexed,pc.frame=cpu,nil,nil
    Tasks.init(pc,pc.bios)
    pc.bios=nil
    pc.width,pc.height,pc.video8,pc.card=nil,nil,nil,nil
    pc.textMode,pc.guestPaste=nil,nil
    pc.inputMode,pc.mouseQueue=nil,nil
    pc.pointerSpeed=nil
    pc.serial,pc.bytesRead,pc.ioCost="",0,0
    -- После BIOS не повторяем Enter и не передаём очередь текста.
    -- Физически зажатые Shift, Ctrl и Alt остаются в текущей маске
    local keys=pc.keyboardState
    local left,right=bit.band(keys[0].mask,256+64+16777216),bit.band(keys[1].mask,896)
    pc:releaseKeys()
    keys[0].mask,keys[1].mask=left,right
    pc.elapsed,pc.since=0,pc.clock and pc.clock()
    return 0
end

function Pool:acquire(id,firmware)
    assert(type(id)=="string" and #id>0,"Нужен идентификатор ПК")
    if self.entries[id] then return self.entries[id] end
    if self.count>=self.count_limit then return nil,"Лимит ПК" end
    firmware=firmware or self.image
    if self.bytes+firmware.ram>self.ram_limit then return nil,"Лимит ОЗУ мира" end
    local pc=Computer.new(firmware,nil,self.font,self.proof,self.version)
    pc.pool,pc.firmware=self,firmware
    self.entries[id]=pc
    self.count=self.count+1
    self.bytes=self.bytes+pc.cpu.size
    return pc
end

-- В очереди только машины, которым разрешена работа при закрытом экране
function Pool:setBackground(id,enabled)
    local pc=assert(self.entries[id],"Неизвестный ПК")
    if enabled and not pc.stalled then
        if not pc.queued then
            pc.queued=true
            pc.queueId=id
            if pc.priority then self.priorityCount=self.priorityCount+1 end
            pc.queueIndex=#self.background+1
            self.background[pc.queueIndex]=id
        end
    elseif pc.queued then
        pc.queued,pc.fastUntil,pc.queueId=nil,nil,nil
        pc.fastGrant,pc.fastUsed=nil,nil
        if pc.priority then self.priorityCount=self.priorityCount-1 end
        local i=pc.queueIndex
        pc.queueIndex=nil
        table.remove(self.background,i)
        for j=i,#self.background do self.entries[self.background[j]].queueIndex=j end
        if self.cursor>i then self.cursor=self.cursor-1 end
        if self.priorityCursor>=i then self.priorityCursor=self.priorityCursor-1 end
    end
end

-- Экран и приоритетный фон пользуются одинаковым квантом, скоростью CPU и пределом кадра
function Pool.runFrame(pc,credit,deadline,clock)
    local used=0
    while used<credit and clock()<deadline do
        local state,cost,value=pc:run(math.min(32768,credit-used))
        used=used+cost
        if state~="budget" then return used,state,value end
    end
    return used,"budget"
end

local function spend(self,pc,credit,clock,deadline,stopped,present,serving)
    pc.serving=serving
    local ok,cost,state,reason=pcall(Pool.runFrame,pc,credit,deadline,clock)
    pc.serving=nil
    if not ok or (state~="budget" and state~="sleep" and state~="frame") then
        local id=pc.queueId
        self:remove(id)
        if stopped then stopped(id,pc,ok and state or "host",ok and reason or cost) end
        return
    end
    pc.fastUsed=pc.fastUsed+cost
    if pc.nearScreen and present then present(pc) pc.refreshScreen=nil end
    if state=="budget" and cost<credit then return credit-cost end
end

function Pool:backgroundFrame(pc,clock,deadline,stopped,present,serving)
    local now=clock()
    if now>=deadline or (pc.wakeAt and pc:seconds()<pc.wakeAt) then return end
    if not pc.fastGrant then pc.fastGrant=hardware.budget(pc.hardware.speed,2000000) end
    local credit=pc.fastGrant(now,pc.fastUsed)
    pc.fastUntil,pc.fastUsed=now+.1,0
    if credit<=0 then return end
    if pc.sound and not pc.sound.suspended then pc.sound:update() end
    return spend(self,pc,credit,clock,deadline,stopped,present,serving)
end

-- До трети одного кадра на двух адресатов, включая клиента общего сервера.
-- Обход не продолжается дальше и не зависит от числа ПК в мире.
function Pool:networkFrame(pc,clock,deadline,stopped,present)
    local first=pc.nic:partner()
    if not first then return end
    local second=first.nic:partner() or pc.nic:partner(first)
    local now=clock()
    local finish=now+(deadline-now)/3
    self:backgroundFrame(first,clock,second and (now+finish)/2 or finish,stopped,present,true)
    if second then self:backgroundFrame(second,clock,finish,stopped,present,true) end
    return first,second
end

-- Список на один проход. Пока сосед работает, таймер может разбудить
-- ещё один ПК. Ему достанется место в следующем проходе
local function priorities(self,first,second,list,partners)
    local q=self.background
    local pos,count=self.priorityCursor,0
    for _=1,#q do
        pos=pos%#q+1
        local pc=self.entries[q[pos]]
        if (pc.priority or pc.viewed or (partners and partners[pc])) and pc~=first and pc~=second
            and not pc.stalled and (not pc.wakeAt or pc:seconds()>=pc.wakeAt) then
            count=count+1
            if list then list[count]=pc elseif count==4 then break end
        end
    end
    return count
end

-- Открытый ПК получает две доли времени после сети, но не меньше трети
function Pool:activeDeadline(now,deadline,first,second)
    local ready=priorities(self,first,second)
    return deadline-(deadline-now)*ready/(ready+2)
end

local function runGroup(self,count,clock,deadline,stopped,present,reserve,partners)
    if count==0 then return end
    local ready,credits=self.ready,self.credits
    local share=(deadline-clock())/count
    local leader,n=ready[1],0
    for i=1,count do
        local pc=ready[i]
        ready[i]=nil
        local now=clock()
        if now<deadline and pc.queued then
            self.priorityCursor=pc.queueIndex
            local finish=now+math.min(share,(deadline-now)/(count-i+1))
            local rest=self:backgroundFrame(pc,clock,finish,stopped,present,partners and partners[pc])
            if rest and not reserve then
                n=n+1
                ready[n],credits[n]=pc,rest
            end
            -- После полного круга меняем первого. Если время вышло
            -- посередине, очередь продолжится с первого пропущенного ПК
            if i==count and leader.queued then self.priorityCursor=leader.queueIndex end
        end
    end
    -- Остаток забирает открытый ПК или те, кто не успел завершить кадр.
    -- Для них продолжаем старый квант без повторной выдачи лимита команд
    for i=1,n do
        local pc=ready[i]
        ready[i]=nil
        local now=clock()
        if now<deadline and pc.queued then
            local finish=now+(deadline-now)/(n-i+1)
            spend(self,pc,credits[i],clock,finish,stopped,present,partners and partners[pc])
        end
    end
end

function Pool:priorityFrame(clock,deadline,stopped,present,first,second,reserve)
    if self.priorityCount==0 or clock()>=deadline then return end
    local count=priorities(self,first,second,self.ready)
    runGroup(self,count,clock,deadline,stopped,present,reserve)
end

-- Один сервер игры в LAN может одновременно обслуживать несколько экранов
function Pool:serverFrame(clock,deadline,stopped)
    if clock()>=deadline then return end
    local partners
    for _,id in ipairs(self.background) do
        local pc=self.entries[id]
        if (pc.viewed or pc.priority) and pc.nic then
            local other=pc.nic:partner()
            if other and not other.viewed and not other.priority then
                partners=partners or {}
                partners[other]=true
            end
        end
    end
    local count=priorities(self,nil,nil,self.ready,partners)
    runGroup(self,count,clock,deadline,stopped,nil,false,partners)
end

-- Сначала обслуживаем открытый экран. Если фон ушёл в ожидание, остаток
-- можно вернуть той же программе в пределах её исходного лимита команд.
function Pool:activeFrame(pc,credit,clock,deadline,stopped,present,first,second)
    local now=clock()
    if now>=deadline then return 0,"budget" end
    local untilActive=self:activeDeadline(now,deadline,first,second)
    local used,state,value=Pool.runFrame(pc,credit,untilActive,clock)
    local resume=state=="budget" and used<credit
    self:priorityFrame(clock,deadline,stopped,present,first,second,resume)
    if resume and clock()<deadline then
        local extra
        extra,state,value=Pool.runFrame(pc,credit-used,deadline,clock)
        used=used+extra
    end
    return used,state,value
end

-- Первый круг получает каждый готовый ПК. Остаток общего бюджета разрешаем
-- потратить у видимых экранов до следующего кадра, максимум восемь кругов
function Pool:tick(clock,seconds,limit,stopped,present,separatePriority)
    local queue=self.background
    if #queue==0 then return 0 end
    local start=clock()
    local deadline=start+seconds
    local total=0
    for round=1,8 do
        local more=false
        for i=1,#queue do
            if total>=limit or #queue==0 then return total end
            if self.cursor>#queue then self.cursor=1 end
            local id=queue[self.cursor]
            local pc=self.entries[id]
            local ready=not (separatePriority and (pc.priority or pc.viewed)) and (round==1 or pc.extra)
                and (not pc.fastUntil or start>=pc.fastUntil)
            if ready and pc.wakeAt then
                local elapsed=pc.clock==clock and pc.elapsed+start-pc.since or pc:seconds()
                ready=elapsed>=pc.wakeAt
            end
            local refresh=present and pc.refreshScreen
            if (ready or refresh) and clock()>=deadline then return total end
            self.cursor=self.cursor+1
            if ready then
                local speed=pc.hardware and pc.hardware.speed or 100
                local quota=math.min(limit-total,32768*speed/100)
                local ok,state,cost,reason=pcall(pc.run,pc,quota)
                total=total+(ok and cost or 0)
                if not ok or (state~="budget" and state~="sleep" and state~="frame") then
                    self:remove(id)
                    if stopped then stopped(id,pc,ok and state or "host",ok and reason or state) end
                else
                    pc.extra=pc.nearScreen and state=="budget"
                    more=more or pc.extra
                    if present and pc.nearScreen then
                        present(pc)
                        pc.refreshScreen=nil
                    end
                end
            else
                pc.extra=nil
                if refresh then
                    present(pc)
                    pc.refreshScreen=nil
                end
            end
        end
        if not more then break end
    end
    return total
end

-- Остановившийся ПК может остаться в корпусе. Возвращаем его квоту сразу
function Pool:release(pc)
    if pc.queued then self:setBackground(pc.queueId,false) end
    self.bytes=self.bytes-(pc.system and pc.system.bytes or pc.cpu.size)
    pc.pool=nil
end

function Pool:remove(id)
    local pc=self.entries[id]
    if not pc then return end
    if pc.pool then self:release(pc) end
    pc:disconnect()
    pc.bus=nil
    self.entries[id]=nil
    self.count=self.count-1
end

function Pool:clear()
    for id in pairs(self.entries) do self:remove(id) end
    self.checked,self.checkedBytes,self.checkedCount=nil,0,0
end

return Pool
