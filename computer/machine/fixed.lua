-- Ускоритель регистровых операций с числами 16.16 на M1 (порт 45).
-- Вход - данные процесса. Не запускаем Lua-код гостя и не вызываем функции
-- по его адресам. Неподдержанная команда остаётся интерпретатору с прежним PC.
local bounded=require("vm.verify").bounded
local mem=require("machine.raster_memory")
local packed=require("machine.packed")
local range=mem.range
local band,bor,bxor,shl,shr,sar,int=bit.band,bit.bor,bit.bxor,bit.lshift,bit.rshift,bit.arshift,bit.tobit
local floor,ceil,abs,min=math.floor,math.ceil,math.abs,math.min
local FX={}

-- Короткий цикл даёт LuaJIT отдельную трассу чтения. При разворачивании
-- четыре обращения к байтам попадают в каждую ветку диспетчера.
local function word(m,p)
    if m.words and band(p,3)==0 then return m.words[shr(p,2)+m.first] end
    local v=0
    for i=p+3,p,-1 do v=bor(shl(v,8),m.b[i]) end
    return v
end

local function put(m,p,v)
    if m.words and band(p,3)==0 then
        m.words[shr(p,2)+m.first]=int(v)
    else mem.put(m.b,p,v) end
end

local function copy(m,dst,src)
    local v,t=word(m,src),word(m,src+4)
    put(m,dst,v)
    put(m,dst+4,t)
end

local function number(m,dst,v)
    put(m,dst,v)
    put(m,dst+4,3)
end

-- Произведение двух 32-битных чисел целиком не помещается в double.
-- Отделяем целую часть, оба слагаемых остаются точными.
local function mul(a,b)
    return int(sar(a,16)*b+floor(band(a,65535)*b/65536))
end

local function div(a,b)
    if b==65536 then return a end
    if b~=0 then
        local v=a*65536/b
        if v>-2147483648 and v<2147483648 then return v<0 and ceil(v) or floor(v) end
    end
    return bxor(a,b)>=0 and 2147483647 or -2147483647
end

local function arithmetic(op,a,b)
    if op==13 then return a+b
    elseif op==14 then return a-b
    elseif op==15 then return mul(a,b)
    elseif op==16 then return div(a,b)
    elseif op==17 then return b==0 and 0 or a%(b==-2147483648 and 2147483647 or abs(b))
    elseif op==18 then
        -- Целые степени округляются после каждого шага. Длинные серии
        -- и дробный показатель остаются в программной реализации.
        if b==131072 then return mul(a,a) end
        if band(b,65535)~=0 or abs(b)>8*65536 then return end
        local v=65536
        if b>=0 then
            for i=1,sar(b,16) do v=mul(v,a) end
        else
            for i=1,-sar(b,16) do v=div(v,a) end
        end
        return v
    elseif op==19 then return band(div(a,b),-65536)
    elseif op==20 then return band(a,b)
    elseif op==21 then return bor(a,b)
    elseif op==22 then return bxor(a,b) end
    local n=sar(b,16)
    if op==26 then return bit.rol(a,n) end
    if op==27 then return bit.ror(a,n) end
    if op==24 and n>=0 then return sar(a,min(n,31)) end
    if n<=-32 or n>=32 then return 0 end
    if op==23 then return n>=0 and shl(a,n) or shr(a,-n) end
    return n>=0 and shr(a,n) or shl(a,-n)
end

local function up(m,size,cl,i)
    if not range(cl,20+i*4,size) then return end
    local uv=word(m,cl+16+i*4)
    if range(uv,12,size) then
        local v=word(m,uv+8)
        if range(v,8,size) then return v end
    end
end

-- Вернуть адрес ячейки, 0 при отсутствии ключа или nil, если нужен гость.
-- Ограничение обхода действует и на циклические списки в повреждённой памяти.
local function find(m,size,obj,v,tag)
    if not range(obj,28,size) then return end
    local log=m.b[obj+7]
    if log>24 then return end
    local mask=shl(1,log)-1
    local idx
    if tag==3 then
        local i=sar(v,16)
        if band(v,65535)==0 and i>0 and i<=word(m,obj+8) then
            local arr=word(m,obj+12)
            if range(arr,8*i,size) then return arr+8*i-8,obj end
            return
        end
        local hash=mul(v,-1640531527)
        idx=hash==-2147483648 and 0 or abs(hash)%bor(mask,1)
    elseif tag==68 and range(v,12,size) then idx=band(word(m,v+8),mask)
    elseif tag==1 then idx=band(v,mask)
    elseif tag==69 and range(v,36,size) then
        -- Порядковый номер таблицы сохраняет порядок обхода при ином
        -- размещении стека и объектов в памяти.
        idx=shr(word(m,v+32),0)%bor(mask,1)
    elseif tag==70 or tag==22 or tag==102 then idx=shr(v,0)%bor(mask,1)
    else return end
    local nodes=word(m,obj+16)
    if not range(nodes,20*(idx+1),size) then return end
    local node=nodes+idx*20
    for i=1,8 do
        if not range(node,20,size) then return end
        if word(m,node+12)==tag and word(m,node+8)==v then return node,obj end
        node=word(m,node+16)
        if node==0 then return 0 end
    end
end

-- Запись белого объекта в чёрный требует барьера сборщика мусора.
-- В таком случае не меняем значение и отдаём операцию интерпретатору.
local function barrier(m,size,obj,src)
    if word(m,src+4)<64 or band(m.b[obj+5],4)==0 then return false end
    local ref=word(m,src)
    return not range(ref,6,size) or band(m.b[ref+5],3)~=0
end

local function store(m,size,t,key,src)
    if not t or word(m,t+4)~=69 then return end
    local obj=word(m,t)
    local v,tag=word(m,key),word(m,key+4)
    local dst=find(m,size,obj,v,tag)
    if not dst or barrier(m,size,obj,src) then return end
    if dst==0 then
        -- Конструктор записи с коротким именем и пустой основной ячейкой.
        -- При размере 1 возможен общий пустой узел, оставляем его гостю.
        local log=m.b[obj+7]
        if tag~=68 or log==0 or word(m,obj+24)~=0 or barrier(m,size,obj,key) then return end
        local slot=band(word(m,v+8),shl(1,log)-1)
        dst=word(m,obj+16)+20*slot
        if not range(dst,20,size) or word(m,dst+4)~=0 or word(m,dst+12)~=0
            or word(m,dst+16)~=0 then return end
        copy(m,dst+8,key)
    elseif word(m,dst+4)==0 and word(m,obj+24)~=0 then return end
    copy(m,dst,src)
    m.b[obj+6]=0
    return true
end

local function index(m,size,t,key,tm)
    if not t or word(m,t+4)~=69 then return end
    local obj=word(m,t)
    local v,tag=word(m,key),word(m,key+4)
    for depth=1,6 do
        local src=find(m,size,obj,v,tag)
        if not src or (src~=0 and word(m,src+4)~=0) then return src end
        local mt=word(m,obj+24)
        if mt==0 then return 0 end
        -- Разрешён только переход по табличному __index. Методы исполняет гость.
        local meta=find(m,size,mt,tm,68)
        if not meta then return end
        if meta==0 or word(m,meta+4)==0 then return 0 end
        if word(m,meta+4)~=69 then return end
        obj=word(m,meta)
    end
end

local function length(m,size,src)
    local obj=word(m,src)
    if word(m,src+4)==68 or word(m,src+4)==84 then
        if range(obj,16,size) then return word(m,obj+12) end
        return
    end
    if word(m,src+4)~=69 or not range(obj,28,size) or word(m,obj+24)~=0 then return end
    local a,n=word(m,obj+12),word(m,obj+8)
    if n==0 then
        local first=find(m,size,obj,65536,3)
        if first and (first==0 or word(m,first+4)==0) then return 0 end
    end
    if n<1 or n>32766 or not range(a,n*8,size) then return end
    if word(m,a+n*8-4)~=0 then
        local after=find(m,size,obj,(n+1)*65536,3)
        if after and (after==0 or word(m,after+4)==0) then return n end
        return
    end
    local i=0
    while n>i+1 do
        local mid=floor((n+i)/2)
        if word(m,a+mid*8-4)==0 then n=mid else i=mid end
    end
    return i
end

local function tonumber16(m,size,src)
    local v=word(m,src)
    if word(m,src+4)==3 then return v end
    if word(m,src+4)==68 and range(v,17,size) and word(m,v+12)==1 then
        local c=m.b[v+16]-48
        if c>=0 and c<=9 then return c*65536 end
    end
end

local function rk(base,k,i)
    if i>=256 then return k+(i-256)*8 end
    return base+i*8
end

local function truth(m,p)
    local t=word(m,p+4)
    return t~=0 and (t~=1 or word(m,p)~=0)
end

local function test(m,op,a,b,c,base,k,ra)
    if op>=40 then return truth(m,op==40 and ra or base+b*8)==(c~=0) end
    local x,y=rk(base,k,b),rk(base,k,c)
    local tx,ty=word(m,x+4),word(m,y+4)
    local l,r=word(m,x),word(m,y)
    local ok
    if op==37 then
        if tx~=ty then
            if band(tx,15)==band(ty,15) then return end
            ok=false
        elseif tx==0 then ok=true
        elseif tx==3 or tx==1 or tx==68 or tx==22 or tx==70 or tx==102 or l==r then ok=l==r
        elseif tx==69 and range(l,28,m.size) and range(r,28,m.size) and
            (word(m,l+24)==0 or word(m,r+24)==0) then ok=false
        else return end
    elseif tx==3 and ty==3 then
        ok=l<r or (op==39 and l==r)
    else return end
    return ok==(a~=0)
end

-- Переходим только в уже выделенный кадр, без varargs, роста стека
-- или работы сборщика мусора. Нулевой last запрещает вход в новый кадр.
local function call(m,size,ci,ra,b,c,last)
    if b==0 or c==0 or c>17 or word(m,ra+4)~=70 or last==0 then return end
    local cl=word(m,ra)
    if not range(cl,16,size) then return end
    local pt=word(m,cl+12)
    if not range(pt,80,size) or m.b[pt+77]~=0 then return end
    local ne=word(m,ci+12)
    if not range(ne,32,size) then return end
    local slots=m.b[pt+78]
    if ra+(b+slots)*8>=last or b+16<=m.b[pt+76] then return end
    for i=b,m.b[pt+76] do put(m,ra+i*8+4,0) end
    put(m,ne,ra)
    put(m,ne+4,ra+8+slots*8)
    m.b[ne+16],m.b[ne+17],m.b[ne+18]=c-1,0,5
    put(m,ne+24,ra+8)
    put(m,ne+28,word(m,pt+12))
    return ne
end

-- Возврат через границу внешнего вызова и закрытие захватов оставляем гостю.
local function ret(m,size,ci,ra,b,pt)
    if b==0 or band(m.b[ci+18],4)==0 or word(m,pt+56)~=0 or m.b[ci+17]~=0 then return end
    local count=m.b[ci+16]
    local dst=word(m,ci)
    local parent=word(m,ci+8)
    if count>16 or not range(dst,count*8,size) or not range(parent,32,size) then return end
    for i=0,count-1 do
        if i<b-1 then copy(m,dst+i*8,ra+i*8) else put(m,dst+i*8+4,0) end
    end
    return parent
end

-- Снимок параметров поверхности действует до конца одного запроса. Даже
-- при перекрытии буферов используются только уже проверенные адреса.
local function surface(m,size,p)
    if not range(p,32,size) then return false end
    local side,fb,cam=word(m,p),word(m,p+4),word(m,p+16)
    local pal,clip,pen,pattern=word(m,p+8),word(m,p+12),word(m,p+20),word(m,p+24)
    if side<8 or side>256 or band(side,1)~=0 or not range(fb,side*side/2,size)
        or not range(cam,4,size) or not range(pal,16,size) or not range(clip,4,size)
        or not range(pen,1,size) or not range(pattern,3,size) then return false end
    local camera=mem.word(m.b,cam)
    m.cx,m.cy=sar(shl(camera,16),16),sar(camera,16)
    m.left,m.top,m.right,m.bottom=m.b[clip],m.b[clip+1],m.b[clip+2],m.b[clip+3]
    m.side,m.fb,m.pal,m.pen=side,fb,pal,pen
    m.right,m.bottom=min(side,m.right),min(side,m.bottom)
    m.tiles=word(m,p+28)
    m.pattern=pattern
    m.mask=m.b[pattern]+256*m.b[pattern+1]
    m.transparent=m.b[pattern+2]~=0
    m.ready=true
    return true
end

local function pixel(m,size,p,op,ra,b,c)
    local read=op==30
    if (read and (b~=3 or c~=2)) or
        (not read and (b~=4 or c~=1 or word(m,ra+28)~=3)) or word(m,ra+20)~=3 then return end
    if not m.ready and not surface(m,size,p) then return end
    local x=sar(word(m,ra+8),16)-m.cx
    local y=sar(word(m,ra+16),16)-m.cy
    local pos=m.fb+y*(m.side/2)+shr(x,1)
    local shift=band(x,1)*4
    local vis=x>=0 and x<m.side and y>=0 and y<m.side
    local bytes=m.b
    if read then
        number(m,ra,vis and shl(band(shr(bytes[pos],shift),15),16) or 0)
        return true
    end
    local color=band(shr(word(m,ra+24),16),255)
    bytes[m.pen]=color
    if vis and x>=m.left and x<m.right and y>=m.top and y<m.bottom then
        if m.mask~=0 and band(m.mask,shr(32768,band(x,3)+band(y,3)*4))~=0 then
            if m.transparent then return true end
            color=shr(color,4)
        end
        local ink=band(bytes[m.pal+band(color,15)],15)
        bytes[pos]=bor(band(bytes[pos],shift==0 and 240 or 15),shl(ink,shift))
    end
    return true
end

-- Доступ к одному значению. Переход через конец 64 КиБ, запрос нескольких
-- результатов и изменение регистров устройства обрабатывает интерпретатор.
local function access(m,op,ra,b,c)
    if m.ram==0 then return end
    local offset=shr(word(m,ra+8),16)
    local pos=m.ram+offset
    if op<=34 then
        if b~=2 or c~=2 or offset>65532 then return end
        local v=mem.word(m.b,pos)
        number(m,ra,op==34 and v or shl(op==32 and band(v,255) or v,16))
    else
        if b~=3 or c~=1 or word(m,ra+20)~=3 then return end
        local width=shl(1,op-35)
        if offset>65536-width or (m.io~=0 and mem.overlap(pos,width,m.io,256)) then return end
        local v=word(m,ra+16)
        if width==4 then mem.put(m.b,pos,v)
        else
            m.b[pos]=band(shr(v,16),255)
            if width==2 then m.b[pos+1]=shr(v,24) end
        end
    end
    return true
end

-- Обход таблицы в порядке массива, затем хеш-узлов. Прерываемся
-- перед длинным поиском, не меняя ни результат, ни управляющий ключ.
local function traverse(m,size,t,key,dst,count)
    if word(m,t+4)~=69 or (count~=1 and count~=2) then return end
    local obj=word(m,t)
    if not range(obj,28,size) then return end
    local arr,n=word(m,obj+12),word(m,obj+8)
    local nodes,log=word(m,obj+16),m.b[obj+7]
    if n<0 or n>32767 or log>24 or (n>0 and not range(arr,8*n,size)) then return end
    local h=shl(1,log)
    if not range(nodes,20*h,size) then return end
    local pos=0
    if key and word(m,key+4)~=0 then
        local tag,v=word(m,key+4),word(m,key)
        if tag==3 and v>0 and band(v,65535)==0 and sar(v,16)<=n then pos=sar(v,16)
        else
            local node=find(m,size,obj,v,tag)
            if not node or node<nodes or node>=nodes+20*h or (node-nodes)%20~=0 then return end
            pos=n+1+(node-nodes)/20
        end
    end
    local last=min(n+h,pos+32)
    for i=pos,last-1 do
        local addr=i<n and arr+i*8 or nodes+(i-n)*20
        if word(m,addr+4)~=0 then
            if count==2 then copy(m,dst+8,addr) end
            if i<n then number(m,dst,(i+1)*65536) else copy(m,dst,addr+8) end
            return true
        end
    end
    if last==n+h then
        put(m,dst+4,0)
        if count==2 then put(m,dst+12,0) end
        return true
    end
end

-- Если элемент удалили, посещаем нового жильца его ячейки. При
-- длинных строках сравнение по содержимому выполняет интерпретатор.
local function nextValue(m,size,t,i,prev)
    if word(m,t+4)~=69 then return end
    local obj=word(m,t)
    if not range(obj,28,size) then return end
    local arr,n=word(m,obj+12),word(m,obj+8)
    if i<0 or i>n or n>32766 or (n>0 and not range(arr,n*8,size)) then return end
    if i>0 then
        local p=arr+i*8-8
        local tag=word(m,p+4)
        if tag==word(m,prev+4) and (tag==0 or word(m,p)==word(m,prev)) then i=i+1
        elseif tag==84 then return end
    else i=1 end
    if i<=n then return arr+i*8-8,i end
    local src=find(m,size,obj,i*65536,3)
    return src,i
end

-- Для выражения, результат которого доступен программе, используем
-- обычное замыкание. При записи в него проверяем барьер сборщика мусора.
local function values(m,size,ids,fn,dst)
    if not range(fn,40,size) or m.b[fn+6]~=3 then return end
    local id=word(m,fn+12)
    if id<=0 or id>=1024 or m.b[ids+id]~=14 or word(m,fn+28)~=3 then return end
    local src,i=nextValue(m,size,fn+16,sar(word(m,fn+24),16),fn+32)
    if not src then return end
    if src==0 then
        put(m,fn+36,0)
        put(m,dst+4,0)
    else
        if barrier(m,size,fn,src) then return end
        copy(m,fn+32,src)
        copy(m,dst,src)
    end
    put(m,fn+24,i*65536)
    return true
end

-- Только закрытый цикл CALL; JMP; ...; TFORCALL; TFORLOOP. В его трёх
-- внутренних регистрах помещаются индекс, таблица и предыдущий элемент.
local function beginValues(m,size,pc,ra,a)
    local jump=word(m,pc+4)
    if a>253 or band(jump,16383)~=36 or word(m,ra+12)~=69 then return end
    local target=pc+8+(shr(jump,14)-131071)*4
    if target<pc+8 or not range(target,8,size) or word(m,target)~=47+a*64+16384
        or band(word(m,target+4),16383)~=48+(a+2)*64 then return end
    put(m,ra,0)
    put(m,ra+4,18)
    put(m,ra+20,0)
    return true
end

local function iterator(m,size,ids,ra,c)
    if ids==0 then return end
    local fn=word(m,ra)
    if word(m,ra+4)==22 and fn>0 and fn<1024 then
        local op=m.b[ids+fn]
        if op==12 then return traverse(m,size,ra+8,ra+16,ra+24,c) end
        if op~=18 or (c~=1 and c~=2) or word(m,ra+12)~=69 or word(m,ra+20)~=3 then return end
        local i=sar(word(m,ra+16),16)+1
        if i>32767 then return end
        local src=find(m,size,word(m,ra+8),shl(i,16),3)
        if not src then return end
        if src==0 or word(m,src+4)==0 then
            put(m,ra+28,0)
            if c==2 then put(m,ra+36,0) end
        else
            if c==2 then copy(m,ra+32,src) end
            number(m,ra+24,shl(i,16))
        end
        return true
    elseif c==1 and word(m,ra+4)==18 then
        local src,i=nextValue(m,size,ra+8,fn,ra+16)
        if not src then return end
        if src==0 then put(m,ra+28,0) else copy(m,ra+24,src) end
        put(m,ra,i)
        return true
    elseif c==1 and word(m,ra+4)==102 then
        return values(m,size,ids,fn,ra+24)
    end
end

-- Таблицы квантованных углов принадлежат гостю, как и палитра.
local function u16(m,p) return m.b[p]+m.b[p+1]*256 end

local function sine(m,size,x)
    if not range(m.sine,8194,size) then return end
    local i=shr(band(band(x,16384)==0 and x or bit.bnot(x),16383)+2,2)
    local r=16*i+u16(m,m.sine+2*i)
    return band(x,32768)==0 and -r or r
end

local function angle(m,size,x,y)
    if not range(m.atan,4098,size) then return end
    local r=16384
    if x~=0 then
        local q=floor(abs(y)*65536/abs(x))
        if q>65536 then r=r-u16(m,m.atan+2*floor(134217728/q))
        else r=u16(m,m.atan+2*shr(q,5)) end
    end
    if x<0 then r=32768-r end
    if y>0 then r=band(-r,65535) end
    return r
end

-- Та же растеризация, что и у отдельной команды порта 36. Учитываем
-- работу по пикселям и возвращаемся к планировщику после крупной операции.
local function rasterized(m,rc,cost)
    if rc==0 then
        m.work=m.work+cost
        return true
    end
end

local function textured(m,size,p,src,ra,b)
    if b<7 or b>10 or m.side~=128 then return end
    for i=1,b-1 do if word(m,ra+i*8+4)~=3 then return end end
    local x,y=sar(word(m,ra+8),16)-m.cx,sar(word(m,ra+16),16)-m.cy
    local x1,y1=sar(word(m,ra+24),16)-m.cx,sar(word(m,ra+32),16)-m.cy
    if y==y1 and (y<m.top or y>=m.bottom) then return true end
    local flags=word(m,p+64)
    local du=b>=8 and word(m,ra+56) or shl(1,shr(flags,8))
    local dv=b>=9 and word(m,ra+64) or 0
    local mask=b>=10 and sar(word(m,ra+72),16) or 0
    return rasterized(m,packed.tiles(m.b,size,p,src,m.fb,m.pal,x,y,x1,y1,
        word(m,ra+40),word(m,ra+48),du,dv,flags,m.left,m.top,m.right,m.bottom,mask,false))
end

local function blit(m,src,op,ra,b)
    local x,y,w,h,u,v,du,dv,flip
    if op==41 then
        if b<4 or b>8 or m.side~=128 then return end
        for i=1,min(5,b-1) do if word(m,ra+i*8+4)~=3 then return end end
        local n=band(shr(word(m,ra+8),16),255)
        u,v=band(n,15)*8,shr(n,4)*8
        w=b>=5 and sar(word(m,ra+32),13) or 8
        h=b>=6 and sar(word(m,ra+40),13) or 8
        if w<1 or h<1 or w>128 or h>128 then return true end
        x,y=sar(word(m,ra+16),16),sar(word(m,ra+24),16)
        du,dv,flip=w,h,6
    else
        if b<7 or b>11 then return end
        for i=1,min(8,b-1) do if word(m,ra+i*8+4)~=3 then return end end
        u,v=sar(word(m,ra+8),16),sar(word(m,ra+16),16)
        du,dv=sar(word(m,ra+24),16),sar(word(m,ra+32),16)
        x,y=sar(word(m,ra+40),16),sar(word(m,ra+48),16)
        w=b>=8 and sar(word(m,ra+56),16) or du
        h=b>=9 and sar(word(m,ra+64),16) or dv
        flip=9
    end
    local fx=b>flip and truth(m,ra+flip*8)
    local fy=b>flip+1 and truth(m,ra+flip*8+8)
    if w<0 then x,w,fx=x+w,-w,not fx end
    if h<0 then y,h,fy=y+h,-h,not fy end
    local flags=(fx and 1 or 0)+(fy and 2 or 0)
    return rasterized(m,packed.blit(m.b,src,m.fb,m.pal,m.side,x-m.cx,y-m.cy,w,h,u,v,du,dv,
        flags,m.left,m.top,m.right,m.bottom))
end

local function shape(m,op,ra,b)
    local circle=op>=47
    local n=circle and 4 or 5
    if b<n or b>n+1 then return end
    for i=1,b-1 do if word(m,ra+i*8+4)~=3 then return end end
    local x,y=sar(word(m,ra+8),16),sar(word(m,ra+16),16)
    local right,bottom=sar(word(m,ra+24),16),sar(word(m,ra+32),16)
    local color=b>n and band(shr(word(m,ra+n*8),16),255) or m.b[m.pen]
    if circle then
        if right<0 then m.b[m.pen]=color return true end
        x,y,right,bottom=x-right,y-right,x+right,y+right
    else
        if x>right then x,right=right,x end
        if y>bottom then y,bottom=bottom,y end
    end
    local a=band(m.b[m.pal+band(color,15)],15)
    local alt=m.transparent and 16 or band(m.b[m.pal+shr(color,4)],15)
    local center=(x+right)/2
    center=(center<0 and ceil(center) or floor(center))-m.cx
    local fill=band(op,1)
    local draw=op<45 and packed.rect or packed.ellipse
    if not rasterized(m,draw(m.b,m.fb,m.side,x-m.cx,y-m.cy,right-x+1,bottom-y+1,a,alt,
        op<45 and 0 or center,fill,m.mask,m.left,m.top,m.right,m.bottom)) then return end
    m.b[m.pen]=color
    return true
end

local function draw(m,size,p,op,ra,b)
    if not m.ready and not surface(m,size,p) then return end
    if not range(m.tiles,112,size) then return end
    if op>=43 then return shape(m,op,ra,b) end
    local src=word(m,m.tiles+20)
    local bytes=m.side*m.side/2
    if not range(src,bytes,size) or mem.overlap(m.fb,bytes,m.pal,16) then return end
    if op==40 then return textured(m,size,m.tiles,src,ra,b) end
    return blit(m,src,op,ra,b)
end

-- xorshift32 с состоянием в памяти задачи. Меняем его только после
-- успешной проверки аргументов, чтобы повтор команды не сдвигал ряд.
local function random(m,size,ra,b,c)
    if b>2 or c<1 or c>2 or not range(m.random,4,size) then return end
    local x=word(m,m.random)
    x=bxor(x,shl(x,13))
    x=bxor(x,shr(x,17))
    x=bxor(x,shl(x,5))
    local unit=shr(x,16)
    if b==2 and word(m,ra+12)==69 then
        local n=length(m,size,ra+8)
        if not n or n<1 then return end
        local i=1+floor(unit*n/65536)
        local src=find(m,size,word(m,ra+8),i*65536,3)
        if not src or src==0 then return end
        if c==2 then copy(m,ra,src) end
    else
        local v=unit
        if b==2 and word(m,ra+12)~=0 then
            if word(m,ra+12)~=3 then return end
            v=unit*word(m,ra+8)/65536
        end
        if c==2 then number(m,ra,v<0 and ceil(v) or floor(v)) end
    end
    put(m,m.random,x)
    return true
end

-- Дописываем только в уже выделенный массив. Рост, сдвиг и запись
-- со сменой поколения объекта обрабатываются библиотекой гостя.
local function append(m,size,ra,b,c)
    if b~=3 or c<1 or c>2 or word(m,ra+12)~=69 then return end
    local obj=word(m,ra+8)
    if not range(obj,28,size) then return end
    local arr,n=word(m,obj+12),word(m,obj+8)
    if n<1 or n>32768 or not range(arr,8*n,size) or word(m,arr+8*n-4)~=0 then return end
    if barrier(m,size,obj,ra+16) then return end
    local i=0
    while n>i+1 do
        local mid=floor((n+i)/2)
        if word(m,arr+mid*8-4)==0 then n=mid else i=mid end
    end
    copy(m,arr+i*8,ra+16)
    if c==2 then copy(m,ra,ra+16) end
    return true
end

-- Маленькая карта цветов: сначала проверяем и копируем пары, только
-- затем меняем палитру. Учитываем реальный порядок массива и хеша.
local function palette(m,size,obj)
    if not range(obj,28,size) then return end
    local arr,n=word(m,obj+12),word(m,obj+8)
    local nodes,log=word(m,obj+16),m.b[obj+7]
    if n<0 or n>16 or log>4 or (n>0 and not range(arr,8*n,size)) then return end
    local h=shl(1,log)
    if not range(nodes,20*h,size) then return end
    local count=0
    local colors=m.colors
    for i=0,n+h-1 do
        local addr=i<n and arr+i*8 or nodes+(i-n)*20
        local t=word(m,addr+4)
        if t~=0 then
            if t~=3 or (i>=n and word(m,addr+12)~=3) then return end
            local key=i<n and i+1 or sar(word(m,addr+8),16)
            count=count+1
            colors[count]=band(key,15)*16+band(shr(word(m,addr),16),15)
        end
    end
    for i=1,count do
        local pair=colors[i]
        local addr=m.pal+shr(pair,4)
        m.b[addr]=band(m.b[addr],16)+band(pair,15)
    end
    return true
end

local function remap(m,size,p,ra,b,c)
    if b==2 and c==1 and word(m,ra+12)==69 then
        if not m.ready and not surface(m,size,p) then return end
        return palette(m,size,word(m,ra+8))
    end
    -- Один числовой аргумент сбрасывает целую палитру. Это делает плеер.
    if b~=3 or c<1 or c>2 or word(m,ra+12)~=3 or word(m,ra+20)~=3 then return end
    if not m.ready and not surface(m,size,p) then return end
    local addr=m.pal+band(shr(word(m,ra+8),16),15)
    local old=m.b[addr]
    m.b[addr]=band(old,16)+band(shr(word(m,ra+16),16),15)
    if c==2 then number(m,ra,band(old,15)*65536) end
    return true
end

-- Рисуем только простые строки по таблице глифов программы. До проверки
-- последнего символа не трогаем буфер, курсор или состояние пера.
local function text(m,size,p,ra,b,c)
    if b<2 or b>5 or c>2 or not range(p,36,size) then return end
    local tag=word(m,ra+12)
    if tag~=68 and tag~=84 then return end
    local str,font=word(m,ra+8),word(m,p+32)
    if font==0 or not range(str,16,size) or not range(font,24,size) then return end
    local n,w,h=word(m,str+12),word(m,font),word(m,font+4)
    local step,line=word(m,font+8),word(m,font+12)
    local masks,cursor=word(m,font+16),word(m,font+20)
    if n<0 or n>64 or not range(str,16+n,size) or w<1 or h<1 or w*h>31
        or step<1 or step>32 or line<1 or line>32 or not range(masks,1024,size)
        or not range(cursor,2,size) then return end
    local x,y=m.b[cursor],m.b[cursor+1]
    if b>=4 then
        if word(m,ra+20)~=3 or word(m,ra+28)~=3 then return end
        x,y=sar(word(m,ra+16),16),sar(word(m,ra+24),16)
    end
    if not m.ready and not surface(m,size,p) then return end
    -- Прокрутка при печати без координат остаётся у программы.
    if b<4 and y+line>m.side then return end
    local color=m.b[m.pen]
    if b==3 or b==5 then
        local arg=ra+(b-1)*8
        if word(m,arg+4)~=3 then return end
        color=band(shr(word(m,arg),16),255)
    end
    local run=m.glyphs
    for i=1,n do
        local glyph=word(m,masks+4*m.b[str+15+i])
        if glyph<0 then return end
        run[i]=glyph
    end
    local main=band(m.b[m.pal+band(color,15)],15)
    local alt=m.transparent and 16 or band(m.b[m.pal+shr(color,4)],15)
    local inks=bor(0x00100010,shl(main,8),shl(alt,24))
    for i=1,n do
        if run[i]~=0 then
            packed.glyph(m.b,m.fb,m.side,w,h,0,m.mask,m.left,m.top,m.right,m.bottom,
                x-m.cx+(i-1)*step,y-m.cy,run[i],inks)
        end
    end
    m.work=m.work+16+w*h*n
    m.b[m.pen],m.b[cursor],m.b[cursor+1]=color,band(x,255),band(y+line,255)
    if c~=1 then number(m,ra,shl(x+n*step,16)) end
    if c==0 then m.open=ra+8 end
    return true
end

local function pattern(m,size,p,ra,b,c)
    if b>2 or c>2 then return end
    local v=0
    if b==2 and word(m,ra+12)~=0 then
        if word(m,ra+12)~=3 then return end
        v=word(m,ra+8)
    end
    if not m.ready and not surface(m,size,p) then return end
    local last=shl(m.mask,16)+(m.transparent and 32768 or 0)
    local ptr=m.pattern
    m.mask,m.transparent=shr(v,16),band(v,32768)~=0
    m.b[ptr],m.b[ptr+1],m.b[ptr+2]=band(m.mask,255),shr(m.mask,8),m.transparent and 1 or 0
    if c~=1 then number(m,ra,last) end
    if c==0 then m.open=ra+8 end
    return true
end

-- Прямые обращения к карте и атласу используют ту же адресацию,
-- что и команды вывода. Запись в атлас не меняет цвет пера.
local function lookup(m,size,p,op,ra,b,c)
    if c>2 or b<2 or b>4 or word(m,ra+12)~=3 or (b>=3 and word(m,ra+20)~=3) then return end
    if not m.ready and not surface(m,size,p) then return end
    local t=m.tiles
    if not range(t,112,size) then return end
    local x=sar(word(m,ra+8),16)
    local y=sar(word(m,ra+16),16)
    local value
    if op==52 then
        if b~=3 then return end
        local map,n,stride,bank=word(m,t+84),word(m,t+88),word(m,t+92),word(m,t+96)
        if n<1 or not range(map,n,size) or stride<1 or stride>65536 or bank<0 or bank>=n then return end
        value=packed.tile(m.b,map,n,stride,bank,x,y)
    elseif op==53 then
        local attrs=word(m,t+100)
        if b>3 or not range(attrs,256,size) then return end
        value=m.b[attrs+band(x,255)]
        if b==3 then
            if c~=1 then
                put(m,ra,band(value,shl(1,band(y,7)))~=0 and 1 or 0)
                put(m,ra+4,1)
            end
            if c==0 then m.open=ra+8 end
            return true
        end
    else
        local src,side=word(m,t+20),m.side
        if not range(src,side*side/2,size) or b<3 then return end
        local visible=x>=0 and x<side and y>=0 and y<side
        local pos=src+y*side/2+shr(x,1)
        local shift=band(x,1)*4
        if op==55 then
            if c~=1 or (b==4 and word(m,ra+28)~=3) then return end
            if visible then
                local color=b==4 and shr(word(m,ra+24),16) or m.b[m.pen]
                m.b[pos]=bor(band(m.b[pos],shift==0 and 240 or 15),shl(band(color,15),shift))
            end
            return true
        end
        if b~=3 then return end
        value=visible and band(shr(m.b[pos],shift),15) or 0
    end
    if c~=1 then number(m,ra,shl(value,16)) end
    if c==0 then m.open=ra+8 end
    return true
end

-- SETLIST без изменения ёмкости и вызова барьера GC. Вся проверка
-- предшествует первой записи, чтобы гость мог повторить команду.
local function setlist(m,size,ra,b,c)
    if b<1 or b>50 or c==0 or word(m,ra+4)~=69 then return end
    local obj=word(m,ra)
    if not range(obj,28,size) then return end
    local arr,last=word(m,obj+12),(c-1)*50+b
    if last>word(m,obj+8) or not range(arr,8*last,size) then return end
    if band(m.b[obj+5],4)~=0 then
        for i=1,b do
            if barrier(m,size,obj,ra+i*8) then return end
        end
    end
    local dst=arr+(last-b-1)*8
    for i=b,1,-1 do copy(m,dst+i*8,ra+i*8) end
    return true
end

local function native(m,size,ids,surf,ra,b,c,pc,a)
    if b<1 or word(m,ra+4)~=22 or ids==0 then return end
    local f=word(m,ra)
    if f<0 or f>=1024 then return end
    local op=m.b[ids+f]
    if op==17 and b==2 and c==4 then return beginValues(m,size,pc,ra,a) end
    if op>=52 and op<=55 then return lookup(m,size,surf,op,ra,b,c) end
    if op==51 then return pattern(m,size,surf,ra,b,c) end
    if op==50 then return text(m,size,surf,ra,b,c) end
    if op==49 then return remap(m,size,surf,ra,b,c) end
    if c==0 and (op==15 or op==16 or op==30 or (op>=32 and op<=34)) then
        -- Вызов без фиксированного числа результатов. Эти варианты
        -- возвращают одно значение, остальные оставляем библиотеке.
        local ok
        if op==15 then ok=random(m,size,ra,b,2)
        elseif op==16 then ok=append(m,size,ra,b,2)
        elseif word(m,ra+12)==3 then
            if op==30 then ok=pixel(m,size,surf,op,ra,b,2)
            else ok=access(m,op,ra,b,2) end
        end
        if ok then m.open=ra+8 return true end
        return
    end
    if op==15 then return random(m,size,ra,b,c) end
    if op==16 then return append(m,size,ra,b,c) end
    if b<2 then return end
    if op>=40 and op<=48 and c==1 then return draw(m,size,surf,op,ra,b) end
    if b>4 then return end
    if op==12 and b<=3 then
        return traverse(m,size,ra+8,b==3 and ra+16 or nil,ra,c-1)
    elseif op==13 and b==2 and c==4 and word(m,ra+12)==69 then
        local obj=word(m,ra+8)
        local id=m.nextfn
        if id<=0 or id>=1024 or m.b[ids+id]~=12 or not range(obj,28,size) or word(m,obj+24)~=0 then return end
        put(m,ra,id)
        put(m,ra+20,0)
        return true
    end
    if word(m,ra+12)~=3 then return end
    if op==30 or op==31 then return pixel(m,size,surf,op,ra,b,c) end
    if op>=32 and op<=37 then return access(m,op,ra,b,c) end
    if op==0 or (c~=2 and c~=0) then return end
    local x=word(m,ra+8)
    local v
    if b==2 then
        if op==4 then v=band(x,-65536)
        elseif op==5 then v=-band(-x,-65536)
        elseif op==6 then v=x==-2147483648 and 2147483647 or abs(x)
        elseif op==7 then v=x>=0 and 65536 or -65536
        elseif op==8 then v=x>0 and floor(math.sqrt(x*65536)) or 0
        elseif op==9 or op==10 then v=sine(m,size,op==9 and x or x-16384)
        elseif op==29 then v=bit.bnot(x) end
    elseif word(m,ra+20)==3 then
        local y=word(m,ra+16)
        if b==4 and op==3 and word(m,ra+28)==3 then
            local z=word(m,ra+24)
            v=math.max(min(x,y),min(math.max(x,y),z))
        elseif b==3 then
            if op==1 then v=min(x,y)
            elseif op==2 then v=math.max(x,y)
            elseif op==11 then v=angle(m,size,x,y)
            elseif op>=20 and op<=27 then v=arithmetic(op,x,y) end
        end
    end
    if v then
        number(m,ra,v)
        if c==0 then m.open=ra+8 end
        return true
    end
end

-- Диапазон регистров проверяем при смене кадра. A занимает 8 бит, B и C
-- по 9 бит. Максимальный индекс с учётом заполнения параметров равен 511.
-- Банк констант в RK имеет 256 слотов. LOADK проверяется отдельно.
local function run(m,size,q,ci,limit,last,ram,ids,tm,surface)
    local done=0
    while done<limit do
        if not range(ci,32,size) then break end
        local fn=word(m,ci)
        if not range(fn,8,size) then break end
        local cl=word(m,fn)
        if not range(cl,16,size) then break end
        local pt=word(m,cl+12)
        if not range(pt,80,size) then break end
        local k,base=word(m,pt+8),word(m,ci+24)
        if not range(base,4096,size) or k<0 or k>size-2048 then break end
        local pc=word(m,ci+28)
        local nextci
        repeat
            if not range(pc,8,size) then break end
            local inst=word(m,pc)
            local op,a,b,c=band(inst,63),band(shr(inst,6),255),shr(inst,23),band(shr(inst,14),511)
            local ra=base+a*8
            local nextpc=pc+4
            if m.open~=0 then
                if op~=42 or b~=0 or m.open<=ra then break end
                b=(m.open-ra)/8
            end
            if op==0 then copy(m,ra,base+b*8)
            elseif op==1 then
                local src=k+shr(inst,14)*8
                if not range(src,8,size) then break end
                copy(m,ra,src)
            elseif op==3 then
                put(m,ra,b); put(m,ra+4,1)
                if c~=0 then nextpc=pc+8 end
            elseif op==4 then
                if b>16 then break end
                for j=0,b do put(m,ra+j*8+4,0) end
            elseif op==5 then
                local src=up(m,size,cl,b)
                if not src then break end
                copy(m,ra,src)
            elseif op==6 or op==7 or op==12 then
                local t
                if op==6 then t=up(m,size,cl,b) else t=base+b*8 end
                local src=index(m,size,t,rk(base,k,c),tm)
                if not src then break end
                if op==12 then copy(m,ra+8,t) end
                if src==0 then put(m,ra+4,0) else copy(m,ra,src) end
            elseif op==8 or op==10 then
                local src=rk(base,k,c)
                local t=ra
                if op==8 then t=up(m,size,cl,a) end
                if not store(m,size,t,rk(base,k,b),src) then break end
            elseif op==9 then
                local dst=up(m,size,cl,b)
                if not dst or word(m,ra+4)>=64 then break end
                copy(m,dst,ra)
            elseif op>=13 and op<=27 then
                local x,y=rk(base,k,b),rk(base,k,c)
                local l,r=tonumber16(m,size,x),tonumber16(m,size,y)
                if not l or not r then break end
                local v=arithmetic(op,l,r)
                if not v then break end
                number(m,ra,v)
            elseif op==30 then
                put(m,ra,truth(m,base+b*8) and 0 or 1)
                put(m,ra+4,1)
            elseif op>=28 and op<=33 then
                local src=base+b*8
                if word(m,src+4)~=3 then break end
                local x=word(m,src)
                if op==28 then number(m,ra,-x)
                elseif op==29 then number(m,ra,bit.bnot(x))
                else
                    local addr=shr(x,16)
                    if ram==0 or addr>65532 then break end
                    local v=mem.word(m.b,ram+addr)
                    number(m,ra,op==33 and v or shl(op==31 and band(v,255) or v,16))
                end
            elseif op==34 then
                local len=length(m,size,base+b*8)
                if not len then break end
                number(m,ra,shl(len,16))
            elseif op==36 then
                if a~=0 then break end
                nextpc=nextpc+4*(shr(inst,14)-131071)
            elseif op>=37 and op<=41 then
                local condition=test(m,op,a,b,c,base,k,ra)
                if condition==nil then break end
                nextpc=pc+8
                if condition then
                    local jmp=word(m,pc+4)
                    if band(jmp,16383)~=36 then break end
                    nextpc=nextpc+4*(shr(jmp,14)-131071)
                    if op==41 then copy(m,ra,base+b*8) end
                end
            elseif op==42 then
                local top=m.open
                m.open=0
                if not native(m,size,ids,surface,ra,b,c,pc,a) then
                    nextci=call(m,size,ci,ra,b,c,last)
                    if not nextci then m.open=top break end
                end
            elseif op==44 then
                nextci=ret(m,size,ci,ra,b,pt)
                if not nextci then break end
            elseif op==49 then
                if not setlist(m,size,ra,b,c) then break end
            elseif op==47 then
                local loop=word(m,pc+4)
                if a>253 or band(loop,16383)~=(a+2)*64+48 or not iterator(m,size,ids,ra,c) then break end
                nextpc=pc+8
                if word(m,ra+28)~=0 then
                    copy(m,ra+16,ra+24)
                    nextpc=nextpc+4*(shr(loop,14)-131071)
                end
            elseif op==45 or op==46 then
                if word(m,ra+4)~=3 or word(m,ra+12)~=3 or word(m,ra+20)~=3 then break end
                local val,stop,step=word(m,ra),word(m,ra+8),word(m,ra+16)
                local jmp=nextpc+4*(shr(inst,14)-131071)
                if op==46 then
                    put(m,ra,val-step)
                    nextpc=jmp
                else
                    local idx=int(val+step)
                    if (step>0 and val<=idx and idx<=stop) or (step<=0 and idx<=val and stop<=idx) then
                        put(m,ra,idx)
                        number(m,ra+24,idx)
                        nextpc=jmp
                    end
                end
            else break end
            done,pc=done+1,nextpc
        until nextci or done>=limit or m.work>=4096
        put(m,ci+28,pc)
        if not nextci then break end
        ci=nextci
    end
    if done>0 then
        put(m,q+8,ci)
        put(m,q+56,m.open)
        put(m,q+60,(done==limit or m.work>=4096) and 1 or 0)
    end
    return done
end

function FX.request(pc,q)
    if q==-1 then return 1,0 end
    local cpu=pc.cpu
    local m,size=cpu.fixedMemory,cpu.size
    if not bounded(q,1,size-64) then return -2,0 end
    if not m then
        m={b=cpu.owner.bytes,colors={},glyphs={}}
        local view=cpu.image.memory.words
        if view then m.words,m.first=view(cpu.owner) end
    end
    if word(m,q)~=64 or word(m,q+4)~=1 then return -2,0 end
    local ci,limit,last,ram=word(m,q+8),word(m,q+12),word(m,q+16),word(m,q+20)
    local ids,tm,surface=word(m,q+24),word(m,q+28),word(m,q+32)
    if not range(ci,32,size) or limit<1 or limit>512 or last<0 or last>size
        or (ram~=0 and not range(ram,65536,size))
        or (ids~=0 and not range(ids,1024,size)) then return -2,0 end
    if not cpu.fixedMemory then cpu.fixedMemory=m end
    m.ram,m.io,m.ready=ram,word(m,q+36),false
    m.sine,m.atan,m.nextfn=word(m,q+40),word(m,q+44),word(m,q+48)
    m.random,m.size=word(m,q+52),size
    m.work,m.open=0,0
    local n=run(m,size,q,ci,limit,last,ram,ids,tm,surface)
    return n,16+n*8+m.work
end

return FX
