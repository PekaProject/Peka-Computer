-- Validate the entire accepted prefix before changing either render target.
local Float=require("vm.float")
local mem=require("machine.raster_memory")
local triangles=require("machine.triangles")
local band=bit.band
local pixels=65536
local word,range,overlap=mem.word,mem.range,mem.overlap
local f,value=Float.round,Float.value
local abs,min,max,ceil,floor=math.abs,math.min,math.max,math.ceil,math.floor
local function trunc(x) return x<0 and ceil(x) or floor(x) end

-- Retain binary64 precision through clipping and division. Rounding each
-- product to binary32 can put a corner on the wrong side of a long edge.
local function dot(t,i,x,y,z)
    if t.subpixel then return t[i]*x+t[i+4]*y+t[i+8]*z+t[i+12] end
    return f(f(f(f(t[i]*x)+f(t[i+4]*y))+f(t[i+8]*z))+t[i+12])
end

local function viewport(t,v)
    if t.subpixel then
        local inv=1/v.w
        v.x=t.halfW*(1+v.cx*inv)-.5
        v.y=t.halfH*(1-v.cy*inv)-.5
        v.z=min(1,inv*t.near)
        return
    end
    local inv=f(1/v.w)
    v.x=trunc(f(t.halfW*f(1+f(v.cx*inv))))
    v.y=trunc(f(t.halfH*f(1-f(v.cy*inv))))
    if t.rgba then
        v.depth=f(v.clip*inv)
        v.z,v.u,v.v=inv,f(f(v.rawU*inv)*t.su),f(f(v.rawV*inv)*t.sv)
    else
        v.z=min(1,f(inv*t.near))
    end
end

local function project(t,m,p,v)
    local x,y,z=value(word(m,p)),value(word(m,p+4)),value(word(m,p+8))
    local u,uv=0,0
    if not t.flat then u,uv=value(word(m,p+16)),value(word(m,p+20)) end
    if not (abs(x)<=1e8 and abs(y)<=1e8 and abs(z)<=1e8 and abs(u)<=1e8 and abs(uv)<=1e8) then
        return -1
    end
    v.cx,v.cy=dot(t,1,x,y,z),dot(t,2,x,y,z)
    v.clip,v.w=dot(t,3,x,y,z),dot(t,4,x,y,z)
    if t.rgba then
        v.rawU,v.rawV=u,uv
        v.r,v.g,v.b,v.a=m[p+12],m[p+13],m[p+14],m[p+15]
    else
        local offset=0
        if t.offsets~=0 then offset=word(m,t.offsets+4*m[p+12+t.channel]) end
        if t.subpixel then v.u,v.v=u*t.su,uv*t.sv+offset
        else v.u,v.v=f(u*t.su),f(f(uv*t.sv)+offset) end
        if not (abs(v.u)<=1e8 and abs(v.v)<=1e8) then return -1 end
    end
    if v.clip<0 or v.w<1e-8 then return 0 end
    viewport(t,v)
    return 1
end

-- A corner behind the eye can change sides after division by W.
local function outside(t,first)
    local l,r,top,bottom=true,true,true,true
    for j=first,first+3 do
        local v=t.vertices[j]
        local w,a,b=v.w,v.cx,v.cy
        local eps=0.0001*(1+abs(w)+abs(a)+abs(b))
        l=l and a+w< -eps
        r=r and a-w>eps
        top=top and b-w>eps
        bottom=bottom and b+w< -eps
        if not (l or r or top or bottom) then return false end
    end
    return true
end

local function cost(t,a,b,c)
    local twice=(a.x-c.x)*(b.y-c.y)-(a.y-c.y)*(b.x-c.x)
    if twice==0 or (t.cull and twice<0) then return 0 end
    local x,y=max(a.x,b.x,c.x),max(a.y,b.y,c.y)
    local left,top=min(a.x,b.x,c.x),min(a.y,b.y,c.y)
    if x<0 or y<0 or left>=t.w or top>=t.h then return 0 end
    local limit=(t.subpixel or t.surface) and 1048576 or 4096
    if x>limit or y>limit or left< -limit or top< -limit or min(a.z,b.z,c.z)<1e-8 then return math.huge end
    if t.rgba then
        return (min(t.w-1,x)-max(0,left)+1)*(min(t.h-1,y)-max(0,top)+1)
    end
    return min(t.w*t.h,triangles.cost(x-left,y-top,abs(twice),t.subpixel))
end

-- Always intersect from the outside so shared edges get identical endpoints.
local function clip(t,first,p)
    if not p.cuts then p.cuts,p.visible={{},{}},{} end
    local n,cuts=0,0
    local a=t.vertices[first+3]
    for i=first,first+3 do
        local b=t.vertices[i]
        if (a.clip<0 and b.clip>0) or (a.clip>0 and b.clip<0) then
            local l,h=a,b
            if l.clip>0 then l,h=h,l end
            cuts=cuts+1
            if cuts>2 then return end
            local v=p.cuts[cuts]
            local u=-l.clip/(h.clip-l.clip)
            v.w=l.w+(h.w-l.w)*u
            if v.w<1e-8 then return end
            v.cx=l.cx+(h.cx-l.cx)*u
            v.cy=l.cy+(h.cy-l.cy)*u
            if t.surface then
                v.clip=0
                v.rawU=l.rawU+(h.rawU-l.rawU)*u
                v.rawV=l.rawV+(h.rawV-l.rawV)*u
                v.r,v.g,v.b,v.a=a.r,a.g,a.b,a.a
            else
                v.u=l.u+(h.u-l.u)*u
                v.v=l.v+(h.v-l.v)*u
            end
            viewport(t,v)
            n=n+1
            p[n]=v
        end
        if b.clip>=0 then
            if b.w<1e-8 then return end
            n=n+1
            p[n]=b
        end
        a=b
    end
    p.n=n
    return true
end

-- Refine the estimate for an isolated close face before falling back.
local function measure(q,m,draw,a,b,c,work)
    if work>0 and work<math.huge then return draw(q,m,a,b,c,true) end
    return work
end

local function edge(a,b,x,y)
    return (b.x-a.x)*(y-a.y)-(b.y-a.y)*(x-a.x)
end

local function interpolate(a,b,c,x,y,z)
    return f(f(f(a*x)+f(b*y))+f(c*z))
end

-- Integer endpoints make the edge values at pixel centres exact half-integers.
local function limit(a,b,y,sign,left,right)
    local step=(a.y-b.y)*sign
    local start=edge(a,b,.5,y+.5)*sign
    if step>0 then left=max(left,ceil(-start/step))
    elseif step<0 then right=min(right,floor(-start/step))
    elseif start<0 then return 1,0 end
    return left,right
end

local function shade(t,q,m,a,b,c,k,x,y)
    local i=f(edge(b,c,x+.5,y+.5)*k)
    local j=f(edge(c,a,x+.5,y+.5)*k)
    local h=f(edge(a,b,x+.5,y+.5)*k)
    local w=f(1/interpolate(a.z,b.z,c.z,i,j,h))
    local offset=4*(y*q.w+x)
    local z
    if t.surface then
        z=f(interpolate(a.depth,b.depth,c.depth,i,j,h)*w)
        if not (z>=0 and z<=value(word(m,q.depth+offset))) then return end
    end
    local r,g,blue,alpha=a.r,a.g,a.b,a.a
    if not t.flat and q.color~=0 then
        local u=trunc(f(interpolate(a.u,b.u,c.u,i,j,h)*w))%q.tw
        local v=trunc(f(interpolate(a.v,b.v,c.v,i,j,h)*w))%q.th
        local src=q.tex+4*(v*q.tw+u)
        r,g=floor(r*m[src]/256),floor(g*m[src+1]/256)
        blue,alpha=floor(blue*m[src+2]/256),floor(alpha*m[src+3]/256)
    end
    if t.alpha and alpha<128 then return end
    if t.write then mem.put(m,q.depth+offset,Float.bits(z)) end
    if q.color==0 then return end
    local dst=q.color+offset
    if t.mix then
        r=m[dst]+floor(alpha*(r-m[dst])/256)
        g=m[dst+1]+floor(alpha*(g-m[dst+1])/256)
        blue=m[dst+2]+floor(alpha*(blue-m[dst+2])/256)
    end
    m[dst],m[dst+1],m[dst+2],m[dst+3]=r,g,blue,255
end

local function surface(q,m,a,b,c,countOnly)
    local k=f(1/edge(a,b,c.x,c.y))
    local left,right=max(0,min(a.x,b.x,c.x)),min(q.w-1,max(a.x,b.x,c.x))
    local top,bottom=max(0,min(a.y,b.y,c.y)),min(q.h-1,max(a.y,b.y,c.y))
    local sign=k>0 and 1 or -1
    local n=0
    for y=top,bottom do
        local first,last=limit(a,b,y,sign,left,right)
        first,last=limit(b,c,y,sign,first,last)
        first,last=limit(c,a,y,sign,first,last)
        if countOnly then n=n+max(0,last-first+1)
        else
            for x=first,last do shade(q.quads,q,m,a,b,c,k,x,y) end
        end
    end
    return n
end

local function setup(q,m,size,addr,surfaces)
    local n,p,area=q.count,q.list,q.w*q.h
    if n<1 or n>64 or not range(p,32,size) then return end
    local channel,flags=word(m,p+12),word(m,p+16)
    local rgba=surfaces or band(flags,2)~=0
    local flat=surfaces and band(flags,2)~=0
    if flags<0 or flags>(surfaces and 31 or 7) or rgba and q.subpixel
        or not rgba and band(flags,4)~=0 then return end
    local color=area*(rgba and 4 or 1)
    local depth=area*(surfaces and 4 or 2)
    if q.color==0 then
        if not surfaces or band(flags,28)~=8 then return end
    elseif not range(q.color,color,size) then return end
    if q.depth==0 then
        if surfaces then return end
    elseif rgba and not surfaces or not range(q.depth,depth,size)
        or q.color~=0 and overlap(q.color,color,q.depth,depth) then return end
    local function separate(a,len)
        return (q.color==0 or not overlap(a,len,q.color,color))
            and (q.depth==0 or not overlap(a,len,q.depth,depth))
    end
    local function input(a,len) return range(a,len,size) and separate(a,len) end
    if not separate(addr,96) or not separate(p,32) then return end
    if flat or q.color==0 then
        if q.tex~=0 or q.tw~=0 or q.th~=0 then return end
    elseif q.tw<1 or q.th<1 or q.tw>2048 or q.th>2048
        or not input(q.tex,q.tw*q.th*(rgba and 4 or 1)) then return end
    local src,matrix,offsets=word(m,p),word(m,p+4),word(m,p+8)
    local stride=flat and 16 or 24
    if not input(src,n*4*stride) or not input(matrix,64) or offsets~=0 and not input(offsets,1024)
        or channel<0 or channel>3 or (rgba and offsets~=0) then return end
    local t=q.quads
    if not t then t={vertices={},faces={}} q.quads=t end
    t.w,t.h,t.halfW,t.halfH=q.w,q.h,q.w/2,q.h/2
    t.channel,t.cull,t.offsets=channel,band(flags,1)~=0,offsets
    t.subpixel,t.surface=q.subpixel,surfaces
    t.rgba,t.alpha,t.flat=rgba,band(flags,4)~=0,flat
    t.write,t.mix=band(flags,8)~=0,band(flags,16)~=0
    t.su,t.sv,t.near=value(word(m,p+20)),value(word(m,p+24)),value(word(m,p+28))
    if not (abs(t.su)<=1e8 and abs(t.sv)<=1e8 and t.near>0 and t.near<=1e8) then return end
    for i=1,16 do
        t[i]=value(word(m,matrix+(i-1)*4))
        if not (abs(t[i])<=1e8) then return end
    end
    return t,src,stride
end

local function quads(q,m,size,addr,surfaces)
    local t,src,stride=setup(q,m,size,addr,surfaces)
    if not t then return -2,0 end
    local draw=t.rgba and surface or triangles.draw
    local verts,faces=t.vertices,t.faces
    local total,accepted,work=0,0,0
    for i=1,q.count do
        local first=(i-1)*4+1
        local count=0
        for j=first,first+3 do
            local v=verts[j]
            if not v then v={} verts[j]=v end
            local status=project(t,m,src,v)
            src,work=src+stride,work+24
            if status<0 then return -2,work end
            count=count+status
        end
        local face=faces[i]
        if not face then face={} faces[i]=face end
        face.n=0
        local a,b=0,0
        if count==4 then
            local v0,v1,v2,v3=verts[first],verts[first+1],verts[first+2],verts[first+3]
            a,b=cost(t,v0,v2,v1),cost(t,v2,v0,v3)
            if (t.subpixel or surfaces) and total==0 and a+b>pixels then
                a=measure(q,m,draw,v0,v2,v1,a)
                b=measure(q,m,draw,v2,v0,v3,b)
            end
        elseif count~=0 and not outside(t,first) then
            if not (t.subpixel or surfaces) or not clip(t,first,face) then break end
            for j=3,face.n do
                local budget=cost(t,face[1],face[j],face[j-1])
                if total==0 then budget=measure(q,m,draw,face[1],face[j],face[j-1],budget) end
                face.visible[j]=budget>0
                a=a+budget
            end
        end
        if total+a+b>pixels then break end
        face.first,face.second=a>0,b>0
        accepted,total=i,total+a+b
    end
    for i=1,accepted do
        if i>1 and i%16==1 then coroutine.yield(nil,work+(i-1)*24) end
        local face=faces[i]
        if face.n>0 then
            for j=3,face.n do
                if face.visible[j] then draw(q,m,face[1],face[j],face[j-1]) end
            end
        else
            local j=(i-1)*4+1
            if face.first then draw(q,m,verts[j],verts[j+2],verts[j+1]) end
            if face.second then draw(q,m,verts[j+2],verts[j],verts[j+3]) end
        end
    end
    return accepted,work+accepted*24+total
end

return quads
