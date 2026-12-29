-- Имена моделей принадлежат профилю ПК. Числовые индексы предметов остаются в адаптере
-- Общий предел для всех фоновых ПК за один тик мира
local H={backgroundSeconds=0.001,backgroundLimit=262144,activeSeconds=0.009}
local MiB=1024*1024

H.slots={
    {"board","Плата"}, {"cpu","Процессор"}, {"ram","Память A"}, {"ram","Память B"},
    {"video","Видео"}, {"audio","Звук"}, {"hdd","Жёсткий диск"}, {"bay","Отсек"}
}
H.bay=8
H.parts={
    d2_m1={"board","M1"},
    d2_cpu50={"cpu","D2-50",50}, d2_cpu100={"cpu","D2-100",100}, d2_cpu200={"cpu","D2-200",200},
    d2_ram8={"ram","8 МиБ",8}, d2_ram16={"ram","16 МиБ",16}, d2_ram32={"ram","32 МиБ",32},
    d2_video={"video","D2 Graphics",2,true},
    d2_pcm={"audio","D2 PCM"}, d2_fm={"audio","D2 Sound FM"},
    d2_hd32={"hdd","HD 32 МиБ",65536}, d2_hdd={"hdd","HD 128 МиБ",262144},
    d2_fdd={"bay","D2 FDD+",accepts="floppy"},
    d2_bay32={"bay","HD32",65536}, d2_bay128={"bay","HD128",262144}
}
H.media={
    d2_disk={kind="floppy",label="1 440 КиБ",sectors=2880},
    d2_data={kind="floppy",label="Диск 16 МиБ",sectors=32768},
    d2_data32={kind="floppy",label="Диск 32 МиБ",sectors=65536}
}
H.factory={"d2_m1","d2_cpu100","d2_ram16",false,"d2_video","d2_fm","d2_hdd","d2_fdd"}

function H.fits(index,part)
    return H.slots[index] and H.parts[part] and H.slots[index][1]==H.parts[part][1] or false
end

function H.accepts(parts,medium)
    local module,disk=H.parts[parts[H.bay]],H.media[medium]
    return module and disk and module.accepts==disk.kind or false
end

function H.floppy(part)
    local module=H.parts[part]
    return module and module.accepts=="floppy" or false
end

-- Один и тот же выбор ячейки для быстрой установки в окне и предмета в руке.
function H.target(parts,part)
    if H.media[part] then return H.bay end
    local first
    for i=1,#H.slots do
        if H.fits(i,part) then
            if not parts[i] then return i end
            first=first or i
        end
    end
    return first
end

-- Дисковые отсеки крепятся к корпусу независимо от платы
function H.change(parts,index,part)
    if not H.slots[index] or (part and not H.fits(index,part)) then return nil,"Деталь не подходит" end
    if index==1 and not part then
        for i=2,6 do
            if parts[i] then return nil,"Сначала снимите детали с платы" end
        end
    end
    if part and index>=2 and index<=6 and not parts[1] then return nil,"Сначала установите плату M1" end
    if index==H.bay and parts.medium then return nil,"Сначала извлеките дискету" end
    return true
end

function H.memory(parts,banks)
    local total=0
    for i=3,4 do
        if H.fits(i,parts[i]) and (not banks or bit.band(banks,i-2)~=0) then
            total=total+H.parts[parts[i]][3]
        end
    end
    return total*MiB
end

-- После сна учитываем только банки и видеовыходы, включённые до сохранения
function H.configure(parts,required,banks,outputs)
    for i,slot in ipairs(H.slots) do
        if parts[i] and not H.fits(i,parts[i]) then return nil,"Проверьте слот "..slot[2] end
    end
    if not parts[1] then return nil,"Установите материнскую плату" end
    if not parts[2] then return nil,"Установите процессор" end
    local fitted=(parts[3] and 1 or 0)+(parts[4] and 2 or 0)
    if banks and bit.band(fitted,banks)~=banks then return nil,"Изменились банки ОЗУ" end
    local ram=H.memory(parts,banks)
    if ram==0 then return nil,"Установите ОЗУ" end
    local video=H.parts[parts[5]]
    if outputs==2 and not video then return nil,"Нет дискретной видеокарты" end
    if outputs and outputs<2 then video=nil end
    if parts.medium and not H.accepts(parts,parts.medium) then return nil,"Носитель не подходит к приводу" end
    if ram<(required or 0) then return nil,"Для запуска нужно "..math.ceil(required/MiB).." МиБ ОЗУ" end
    local models={[0]=H.parts[parts[1]][2],H.parts[parts[2]][2],"RAM",video and video[2] or "M1 Video",
                  parts[6] and H.parts[parts[6]][2],parts[7] and "HD"..H.parts[parts[7]][3]/2048,
                  parts[H.bay] and H.parts[parts[H.bay]][2],"RTC","Keyboard","COM","ROM","Mouse","M1 LAN","Shared USB"}
    if outputs==0 then models[3]=nil end
    return {models=models,ram=ram,banks=banks or fitted,speed=H.parts[parts[2]][3],audio=parts[6] or false,
        outputs=outputs or (video and video[3] or 1),raster=video and video[4] or false,
        lan=true,hdd=parts[7] and H.parts[parts[7]][3],fdd=H.floppy(parts[H.bay]),
        secondary=parts[H.bay] and H.parts[parts[H.bay]][3],
        disk=parts.medium and H.media[parts.medium].sectors}
end

-- Событие приходит и при замене одной детали на другую той же модели
function H.replace(pc,index,part,device)
    local hw=pc.hardware
    if index==2 then
        pc:stall("cpu")
    elseif index==3 or index==4 then
        if bit.band(hw.banks,index-2)~=0 then pc:stall("ram") end
    elseif index==5 then
        if hw.outputs==2 then pc:disconnectVideo() end
    elseif pc.stalled then
        return
    elseif index==6 then
        if pc.sound then pc.sound:close() end
        pc.sound=device
        pc.bus:setSound(device,pc.cpu)
        hw.audio,hw.models[4]=part or false,part and H.parts[part][2]
    elseif index==7 then
        pc.bus:setHdd(device)
        hw.hdd=device and device.sectors
        hw.models[5]=hw.hdd and "HD"..hw.hdd/2048
    elseif index==H.bay then
        hw.fdd,hw.disk=H.floppy(part),nil
        hw.secondary=device and device.sectors
        pc.bus:setHdd(device,true)
        pc.bus:setDrive(hw.fdd)
        hw.models[6]=part and H.parts[part][2]
    end
end

function H.replaceMedium(pc,device)
    pc.bus:replace(device)
    pc.hardware.disk=device and device.sectors
end

-- Скорость D2-100 задаётся профилем при 60 обновлениях в секунду
-- После сна или задержки хоста не догоняем больше двух интервалов
function H.budget(speed,base)
    local perTick=base*speed/100
    local rate=perTick*60
    local last,credit
    return function(now,spent)
        if not last then last,credit=now,perTick end
        credit=math.min(perTick*2,credit-(spent or 0)+math.max(0,now-last)*rate)
        last=now
        return math.max(0,math.floor(credit+0.5))
    end
end

return H
