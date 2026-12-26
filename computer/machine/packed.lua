-- Индексные поверхности I4. Все адреса относятся к памяти текущего процесса.
local mem=require("machine.raster_memory")
local word,range,overlap=mem.word,mem.range,mem.overlap
local floor,min,max=math.floor,math.min,math.max
local band,shl,shr,bxor=bit.band,bit.lshift,bit.rshift,bit.bxor
local Packed={}

local function write(m,dst,x,ink)
    if band(ink,16)~=0 then return end
    local p=dst+shr(x,1)
    if band(x,1)==0 then m[p]=band(m[p],240)+band(ink,15)
    else m[p]=band(m[p],15)+shl(band(ink,15),4) end
end

local function inset(y,h,r)
    local dy=r-min(y,h-1-y)
    if dy<=0 then return 0 end
    return r-floor(math.sqrt(r*r-dy*dy))
end

local function span(m,row,l,r,a,b,bits)
    for i=l,r-1 do
        write(m,row,i,band(bits,shr(8,band(i,3)))==0 and a or b)
    end
end

local function rect(m,dst,side,x,y,w,h,a,b,radius,outline,pattern,l,t,r,bot)
    if l<0 or t<0 or r>side or bot>side or w<1 or h<1 or w>65536 or h>65536
        or radius<0 or 2*radius>min(w,h) or outline<0 or outline>1 then return -2,0 end
    l,t,r,bot=max(l,x),max(t,y),min(r,x+w),min(bot,y+h)
    if l>=r or t>=bot then return 0,1 end
    for j=t,bot-1 do
        local row=dst+j*(side/2)
        local bits=shr(pattern,12-band(j,3)*4)
        local d=inset(j-y,h,radius)
        local left,right=max(l,x+d),min(r,x+w-d)
        if outline==0 or j==y or j==y+h-1 or w<3 then
            span(m,row,left,right,a,b,bits)
        else
            local edge=1+inset(j-y-1,h-2,max(0,radius-1))
            span(m,row,left,min(r,x+edge),a,b,bits)
            span(m,row,max(l,x+w-edge),right,a,b,bits)
        end
    end
    return 0,16+(r-l)*(bot-t)
end

-- center задаёт целую опорную точку. При чётной ширине гость выбирает,
-- в какую сторону округлить полпикселя до вычитания камеры.
local function ellipse(m,dst,side,x,y,w,h,a,b,center,outline,pattern,l,t,r,bot)
    if w<1 or h<1 or w>65536 or h>65536 or outline<0 or outline>1 then return -2,0 end
    local cx,cy=x+(w-1)*0.5,y+(h-1)*0.5
    if math.abs(center-cx)>0.5 then return -2,0 end
    local rx,ry=w*0.5,h*0.5
    local adjust=band(w+1,1)
    local cost=16
    for j=max(y,t),min(y+h,bot)-1 do
        local dy=(j-cy)/ry
        local d=floor(rx*math.sqrt(1-dy*dy)+adjust*0.5)
        local left=center-d+adjust
        local right=2*cx-left
        local lo,hi=max(left,l),min(right+1,r)
        local bits=shr(pattern,12-band(j,3)*4)
        local row=dst+j*(side/2)
        if outline==0 or j==y or j==y+h-1 then
            span(m,row,lo,hi,a,b,bits)
        else
            local edge=(math.abs(j-cy)+1)/ry
            for i=lo,hi-1 do
                local dx=(i-cx)/rx
                if i==left or i==right or dx*dx+edge*edge>1 then
                    write(m,row,i,band(bits,shr(8,band(i,3)))==0 and a or b)
                end
            end
        end
        cost=cost+4+max(0,hi-lo)
    end
    return 0,cost
end

local function blit(m,src,dst,pal,side,x,y,w,h,u,v,du,dv,flags,l,t,r,b)
    if w<1 or h<1 or w>65536 or h>65536 or du<1 or dv<1 or du>65536 or dv>65536
        or l<0 or t<0 or r>side or b>side or flags<0 or flags>3 then return -2,0 end
    l,t,r,b=max(l,x),max(t,y),min(r,x+w),min(b,y+h)
    if l>=r or t>=b then return 0,1 end
    local pitch=side/2
    local flip=band(flags,1)~=0
    for j=t,b-1 do
        local dy=floor((j-y)*dv/h)
        local sy=v+(flags>=2 and dv-1-dy or dy)
        local row=src+sy*pitch
        local out=dst+j*pitch
        for i=l,r-1 do
            local dx=floor((i-x)*du/w)
            local sx=u+(flip and du-1-dx or dx)
            local c=0
            if sx>=0 and sx<side and sy>=0 and sy<side then
                c=band(shr(m[row+shr(sx,1)],band(sx,1)*4),15)
            end
            write(m,out,i,m[pal+c])
        end
    end
    return 0,16+(b-t)*(r-l)
end

-- Карта из байтов и атлас 16x16 тайлов 8x8. Маска банка меняет порядок страниц.
local function tile(m,map,bytes,stride,bank,col,row)
    local offset=row*stride+col
    if row>=0 and row<32768 and col>=0 and col<stride and offset<bytes then
        local k=bxor(offset,bank)
        if k>=0 and k<bytes then return m[map+k] end
    end
    return 0
end

Packed.tile=tile

local function texel(m,src,pal,n,x,y)
    local at=src+band(n,15)*4+shr(n,4)*512+band(y,7)*64+shr(band(x,7),1)
    return m[pal+band(shr(m[at],band(x,1)*4),15)]
end

local function grid(m,map,bytes,stride,bank,attrs,mask,show,src,dst,pal,x,y,w,h,u,v,l,t,r,b)
    if w<1 or h<1 or w>32768 or h>32768 then return -2,0 end
    local i0,i1=max(0,floor((l-x)/8)),min(w-1,floor((r-1-x)/8))
    local j0,j1=max(0,floor((t-y)/8)),min(h-1,floor((b-1-y)/8))
    local cost=16
    for j=j0,j1 do
        for i=i0,i1 do
            local n=tile(m,map,bytes,stride,bank,i+u,j+v)
            cost=cost+4
            if (n~=0 or show) and (mask==0 or band(m[attrs+n],mask)~=0) then
                local left,top=x+i*8,y+j*8
                for yy=max(top,t),min(top+8,b)-1 do
                    local row=dst+yy*64
                    for xx=max(left,l),min(left+8,r)-1 do
                        write(m,row,xx,texel(m,src,pal,n,xx-left,yy-top))
                    end
                end
                cost=cost+64
            end
        end
    end
    return 0,cost
end

-- Пропуск за границей только отключает запись. Шаг UV и ошибка Брезенхема
-- остаются теми же, что и при обходе всего отрезка.
local function line(m,p,src,dst,pal,side,x,y,x1,y1,u,v,du,dv,flags,l,t,r,b,textured,mask)
    local dx,dy=math.abs(x1-x),-math.abs(y1-y)
    local sx,sy,err=x1>x and 1 or -1,y1>y and 1 or -1,dx+dy
    local steps=max(dx,-dy)+1
    if steps>4096 then return -2,0 end
    local map,bytes,stride,bank,attrs,bits,show,mx,my,ox,oy
    if textured then
        map,bytes,stride,bank=word(m,p+84),word(m,p+88),word(m,p+92),word(m,p+96)
        attrs=word(m,p+100)
        local window=word(m,p+108)
        bits,show=shr(flags,8),band(flags,1)~=0
        mx,my=band(window,255),band(shr(window,8),255)
        ox,oy=band(shr(window,16),255),shr(window,24)
    end
    for i=1,steps do
        if x>=l and y>=t and x<r and y<b then
            local row=dst+y*(side/2)
            if textured then
                local a,c=shr(u,bits),shr(v,bits)
                local col=band(shr(a,3),mx)+ox
                local n=tile(m,map,bytes,stride,bank,col,band(shr(c,3),my)+oy)
                if (n~=0 or show) and (mask==0 or band(m[attrs+n],mask)~=0) then
                    write(m,row,x,texel(m,src,pal,n,a,c))
                end
            else
                local bitmask=shr(32768,band(x,3)+4*band(y,3))
                write(m,row,x,band(flags,bitmask)==0 and u or v)
            end
        end
        local z=2*err
        if z>=dy then err,x=err+dy,x+sx end
        if z<=dx then err,y=err+dx,y+sy end
        if textured then u,v=u+du,v+dv end
    end
    return 0,16+steps*(textured and 2 or 1)
end

-- Список масок до 32 бит. Четыре байта цвета: фон и перо для каждого из двух состояний узора.
local function glyph(m,dst,side,w,h,pad,pattern,l,t,r,b,x,y,mask,inks)
    for j=max(y,t),min(y+h,b)-1 do
        local row=dst+j*(side/2)
        local bits=shr(pattern,12-band(j,3)*4)
        for i=max(x,l),min(x+w+pad,r)-1 do
            local shift=band(bits,shr(8,band(i,3)))==0 and 0 or 16
            if i<x+w and band(shr(mask,(h-j+y)*w-1-i+x),1)~=0 then shift=shift+8 end
            write(m,row,i,shr(inks,shift))
        end
    end
end
Packed.glyph=glyph

local function masks(m,size,src,dst,side,w,h,count,pad,pattern,l,t,r,b)
    if w<1 or h<1 or w>32 or h>32 or w*h>32 or pad<0 or pad>8 or count<1 or count>128
        or not range(src,count*16,size) or overlap(src,count*16,dst,side*side/2) then return -2,0 end
    for p=src,src+16*count-1,16 do
        local x,y,mask,inks=word(m,p),word(m,p+4),word(m,p+8),word(m,p+12)
        glyph(m,dst,side,w,h,pad,pattern,l,t,r,b,x,y,mask,inks)
    end
    return 0,16+(w+pad)*h*count
end

-- Оба порта работают с тем же представлением I4. Здесь уже проверены
-- размер и границы поверхности, палитра и границы самого дескриптора.
Packed.rect,Packed.ellipse,Packed.blit=rect,ellipse,blit

local function tiles(m,size,p,src,dst,pal,x,y,w,h,u,v,du,dv,flags,l,t,r,b,mask,isMap)
    local map,bytes,stride,bank=word(m,p+84),word(m,p+88),word(m,p+92),word(m,p+96)
    local attrs=word(m,p+100)
    if bytes<1 or not range(map,bytes,size) or stride<1 or stride>65536 or bank<0 or bank>=bytes
        or (mask~=0 and not range(attrs,256,size)) or band(flags,254)~=0 or shr(flags,8)>16 then return -2,0 end
    if isMap then
        return grid(m,map,bytes,stride,bank,attrs,mask,band(flags,1)~=0,src,dst,pal,x,y,w,h,u,v,l,t,r,b)
    end
    return line(m,p,src,dst,pal,128,x,y,w,h,u,v,du,dv,flags,l,t,r,b,true,mask)
end
Packed.tiles=tiles

function Packed.request(m,size,p)
    local op=word(m,p+12)
    local dst,src,pal,side=word(m,p+16),word(m,p+20),word(m,p+24),word(m,p+28)
    if side<8 or side>256 or band(side,1)~=0 then return -2,0 end
    local n=side*side/2
    local out=op==1 and 2*n or n
    if not range(dst,out,size) then return -2,0 end
    if op==1 or op==2 or op==3 or op==5 then
        if not range(src,n,size) or not range(pal,16,size)
            or overlap(dst,out,pal,16) then return -2,0 end
    end
    if op==1 then
        if overlap(dst,out,src,n) then return -2,0 end
        for i=0,n-1 do
            local v=m[src+i]
            m[dst+2*i],m[dst+2*i+1]=m[pal+band(v,15)],m[pal+shr(v,4)]
        end
        return 0,n
    end
    local x,y,w,h=word(m,p+32),word(m,p+36),word(m,p+40),word(m,p+44)
    local u,v,du,dv=word(m,p+48),word(m,p+52),word(m,p+56),word(m,p+60)
    local flags=word(m,p+64)
    local l,t,r,b=word(m,p+68),word(m,p+72),word(m,p+76),word(m,p+80)
    if l<0 or t<0 or r>side or b>side then return -2,0 end
    if op==2 then
        return blit(m,src,dst,pal,side,x,y,w,h,u,v,du,dv,flags,l,t,r,b)
    elseif op==4 then
        return rect(m,dst,side,x,y,w,h,u,v,du,dv,flags,l,t,r,b)
    elseif op==6 then
        return masks(m,size,src,dst,side,w,h,u,v,flags,l,t,r,b)
    elseif op==7 then
        return line(m,p,src,dst,pal,side,x,y,w,h,u,v,du,dv,flags,l,t,r,b,false)
    elseif op==8 then
        return ellipse(m,dst,side,x,y,w,h,u,v,du,dv,flags,l,t,r,b)
    elseif (op==3 or op==5) and side==128 then
        return tiles(m,size,p,src,dst,pal,x,y,w,h,u,v,du,dv,flags,l,t,r,b,word(m,p+104),op==5)
    end
    return -2,0
end

return Packed
