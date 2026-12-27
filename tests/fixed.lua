-- Порт 45 получает только регистры и адреса задачи. Проверяем его через sys,
-- включая частичное исполнение, недоверенные дескрипторы и стоимость.
return function(lab)
    local function pack(...)
        local t={}
        for i=1,select("#",...) do
            local x=select(i,...)
            t[i]=string.char(x%256,math.floor(x/256)%256,math.floor(x/65536)%256,math.floor(x/16777216)%256)
        end
        return table.concat(t)
    end
    local vm=lab.vm
    local image=vm.prepare(vm.encode({{types="ii",params=0,result="i",
        code={{"sys",2,45,1},{"jmp",1}}}},{ram=131072}))
    local pool=lab.pool.new(image)
    local pc=pool:acquire("fixed")
    local cpu=pc.cpu
    local function command(addr)
        local f=cpu.stack[1]
        if f.pc==2 then pc:run(1) end
        f.r[1]=addr
        local state,used=pc:run(1)
        assert(state=="budget" and used==1 and f.pc==2)
        local cost=0
        while pc.videoCost do
            state,used=pc:run(257)
            assert(state=="budget" and used>0 and used<=257 and cost<131072)
            cost=cost+used
        end
        assert(f.pc==2)
        return f.r[2],cost
    end
    assert(command(-1)==1 and command(0)==-2 and command(-2)==-2 and command(cpu.size-63)==-2)
    local q,ci,fn,cl,pt,k,code,base,ids=128,256,320,384,512,1024,4096,8192,16384
    local function reset()
        cpu:write(q,pack(64,1,ci,512,0,0,ids,0,0,0,0,0,0,0,0,0))
        cpu:write(ci,pack(fn,0,0,0,0,0,base,code))
        cpu:write(fn,pack(cl,70))
        cpu:write(cl+12,pack(pt))
        cpu:write(pt+8,pack(k,code))
    end
    reset()
    for _,field in ipairs({{0,63},{4,2},{8,-1},{8,cpu.size-31},{12,0},{12,513},
            {16,cpu.size+1},{20,cpu.size-65535},{24,cpu.size-1023}}) do
        cpu:write(q+field[1],pack(field[2]))
        assert(command(q)==-2 and cpu:read(ci+28,4)==pack(code))
        reset()
    end
    local function abc(op,a,b,c) return op+a*64+b*8388608+c*16384 end
    -- Две константы, умножение 16.16, деление и выход до чужой команды.
    cpu:write(k,pack(-98304,3,81920,3))
    cpu:write(code,pack(1,1+64+16384,abc(15,2,0,1),abc(16,3,2,1),63))
    for _,offset in ipairs({0,1}) do
        cpu:write(ci+24,pack(base+offset,code))
        cpu:write(q+12,pack(3))
        local n,cost=command(q)
        assert(n==3 and cost==40 and cpu:read(ci+28,4)==pack(code+12))
        assert(command(q)==1 and cpu:read(ci+28,4)==pack(code+16))
        assert(cpu:read(base+offset+16,16)==pack(-122880,3,-98304,3))
        assert(command(q)==0 and cpu:read(ci+28,4)==pack(code+16))
    end
    reset()
    cpu:write(code,pack(36+131070*16384)) -- JMP -1
    local n,cost=command(q)
    assert(n==512 and cost==4112 and cpu:read(ci+28,4)==pack(code))
    for _,addr in ipairs({ci,ci+24,ci+28,fn,cl+12,pt+8}) do
        cpu:write(addr,pack(cpu.size-1))
        assert(command(q)==0)
        reset()
    end
    -- Циклическая цепочка хеша и испорченные ссылки на узел.
    local obj,node=20000,21000
    cpu:write(code,pack(abc(7,1,0,256),63))
    cpu:write(base,pack(obj,69,123,3))
    cpu:write(k,pack(65536,3))
    cpu:write(obj,pack(0,0,0,0,node,0,0,0,0))
    for _,link in ipairs({node,-1,cpu.size-19}) do
        cpu:write(node,pack(0,0,0,0,link))
        assert(command(q)==0 and cpu:read(base+8,8)==pack(123,3))
    end
    cpu:write(node,pack(456,3,65536,3,0))
    assert(command(q)==1 and cpu:read(base+8,8)==pack(456,3))
    -- Функцию определяет привязка. Неверный адрес состояния не сдвигает генератор.
    reset()
    cpu:write(code,pack(abc(42,0,1,2),63))
    cpu:write(base,pack(1,22))
    cpu:write(ids+1,string.char(15))
    cpu:write(q+52,pack(cpu.size-3))
    assert(command(q)==0 and cpu:read(base,8)==pack(1,22))
    cpu:write(q+52,pack(cpu.size-4))
    cpu:write(cpu.size-4,pack(1))
    assert(command(q)==1 and cpu:read(cpu.size-4,4)==pack(270369) and cpu:read(base,8)==pack(4,3))
    -- REMAP с одним числом оставляет палитру и PC интерпретатору.
    reset()
    local surface,palette=24000,24100
    cpu:write(q+32,pack(surface))
    cpu:write(surface,pack(8,24200,palette,24300,24304,24308,24309,0,0))
    cpu:write(palette,string.rep(string.char(7),16))
    cpu:write(ids+1,string.char(49))
    cpu:write(base,pack(1,22,0,3,5*65536,3))
    cpu:write(code,pack(abc(42,0,2,1),63))
    assert(command(q)==0 and cpu:read(ci+28,4)==pack(code) and cpu:read(palette,1)==string.char(7))
    cpu:write(code,pack(abc(42,0,3,1),63))
    assert(command(q)==1 and cpu:read(palette,1)==string.char(5))
    pool:clear()
    lab.record("Порт 45","числа 16.16, границы задачи, остановка, лимит и повтор")
end
