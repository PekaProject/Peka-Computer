-- Both modes include top and left edges and share the signed depth buffer.
local Float=require("vm.float")
local mem=require("machine.raster_memory")
local word,range,overlap=mem.word,mem.range,mem.overlap
local f=Float.round
local floor,ceil,min,max,abs=math.floor,math.ceil,math.min,math.max,math.abs
local band,shl,shr,sar=bit.band,bit.lshift,bit.rshift,bit.arshift
local function trunc(x) return x<0 and ceil(x) or floor(x) end

local Triangles={}
local blend=mem.blend
local function writeZ(m,base,i,z)
    local p=base+2*i
    m[p],m[p+1]=band(z,255),band(shr(z,8),255)
end

local function test(m,base,i,z,defer)
    if base==0 then return true end
    local p=base+2*i
    if z<sar(shl(m[p+1],24)+shl(m[p],16),16) then return false end
    if not defer then writeZ(m,base,i,z) end
    return true
end

local function grad(a,b,c,ax,ay,bx,by,k,light)
    local u,v=f(a-c),f(b-c)
    local dx=f(f(f(v*ay)-f(u*by))*k)
    local dy=f(f(f(u*bx)-f(v*ax))*k)
    if light then return ceil(dx),ceil(dy) end
    return trunc(dx),trunc(dy)
end

local function fixed(q,a,b,c,k,ax,ay,bx,by)
    local g=q.grad
    k=f(1/k)
    g.ux,g.uy=grad(a.u,b.u,c.u,ax,ay,bx,by,k,false)
    g.vx,g.vy=grad(a.v,b.v,c.v,ax,ay,bx,by,k,false)
    g.lx,g.ly=grad(a.l,b.l,c.l,ax,ay,bx,by,k,true)
    g.zx,g.zy=grad(a.z,b.z,c.z,ax,ay,bx,by,k,false)
end

local function affine(q,m,start,stop,y,x,x2,second)
    local g=q.grad
    local dx,dy=x-start.x,y-start.y
    local u,v=start.u,start.v
    if second then u,v=band(u,-65536),band(v,-65536) end
    u,v=u+dy*g.uy+dx*g.ux,v+dy*g.vy+dx*g.vx
    local l=start.l+dy*g.ly+dx*(g.lx-(stop.x<start.x and 1 or 0))
    local z=start.z+dy*g.zy+dx*g.zx
    local row=y*q.w
    for i=row+x,row+x2-1 do
        if test(m,q.depth,i,sar(z,16),q.blend) and q.color~=0 then
            local offset=max(0,min(q.tw*q.th-1,sar(v,16)*q.tw+sar(u,16)))
            local pixel=m[q.tex+offset]
            if q.shades~=0 then pixel=m[q.shades+pixel+band(l,16128)] end
            if not q.blend then m[q.color+i]=pixel
            elseif blend(q,m,i,offset,pixel) and q.depth~=0 then writeZ(m,q.depth,i,sar(z,16)) end
        end
        u,v,l,z=u+g.ux,v+g.vx,l+g.lx,z+g.zx
    end
end

local function perspective(q,m,a,b,c,k,y,x,x2)
    local py=y-c.y
    local h0,h1=(b.x-c.x)*py,(a.x-c.x)*py
    local v0,v1=b.y-c.y,a.y-c.y
    local row=y*q.w
    local tw,umax,vmax=q.tw,q.tw-1,q.th-1
    local cx,az,bz,cz=c.x,a.z,b.z,c.z
    local au,bu,cu,av,bv,cv=a.u,b.u,c.u,a.v,b.v,c.v
    for px=x,x2-1 do
        local dx=px-cx
        local w0,w1=(h0-v0*dx)/k,(v1*dx-h1)/k
        local z0,z1,z2=w0*az,w1*bz,(1-w0-w1)*cz
        local z=z0+z1+z2
        local i=row+px
        local iz=min(32767,floor(z*32768))
        if z>0 and test(m,q.depth,i,iz,q.blend) and q.color~=0 then
            local u=floor((au*z0+bu*z1+cu*z2)/z)
            local v=floor((av*z0+bv*z1+cv*z2)/z)
            local offset=max(0,min(vmax,v))*tw+max(0,min(umax,u))
            local pixel=m[q.tex+offset]
            if not q.blend then m[q.color+i]=pixel
            elseif blend(q,m,i,offset,pixel) and q.depth~=0 then writeZ(m,q.depth,i,iz) end
        end
    end
end

local function scan(a,b,y)
    return ceil(a.x+(b.x-a.x)*(y-a.y)/(b.y-a.y))
end

-- A fractional top edge can cover a whole extra row even on a very thin triangle.
function Triangles.cost(w,h,twice,subpixel)
    if subpixel then return min(ceil(w)*ceil(h),ceil(twice*.5+w)+ceil(h)) end
    return ceil((twice+w)*.5)+h
end

-- A first quad near the camera may fit only after counting its clipped spans.
function Triangles.draw(q,m,a,b,c,countOnly,isFixed)
    local covered=0
    local ax,ay,bx,by=a.x-c.x,a.y-c.y,b.x-c.x,b.y-c.y
    local k=ay*bx-ax*by
    if k==0 then return 0 end
    if isFixed then fixed(q,a,b,c,k,ax,ay,bx,by) end
    local t,s,e=a,b,c
    if t.y>s.y or t.y==s.y and t.x>s.x then t,s=s,t end
    if s.y>e.y or s.y==e.y and s.x>e.x then s,e=e,s end
    if t.y>s.y or t.y==s.y and t.x>s.x then t,s=s,t end
    local left=(s.x-t.x)*(e.y-t.y)<(e.x-t.x)*(s.y-t.y)
    for y=max(0,ceil(t.y)),min(q.h,ceil(e.y))-1 do
        local first,last=t,s
        if y>=s.y then first,last=s,e end
        local x,x2=scan(first,last,y),scan(t,e,y)
        if not left then x,x2,first,last=x2,x,t,e end
        x,x2=max(0,x),min(q.w,x2)
        if x<x2 then
            if countOnly then covered=covered+x2-x
            elseif isFixed then affine(q,m,first,last,y,x,x2,first==s)
            else perspective(q,m,a,b,c,k,y,x,x2) end
        end
    end
    return covered
end

-- Bounds and modes vary per triangle. Keep the scanline loops hot.
if jit and jit.off then jit.off(Triangles.draw) end

function Triangles.request(q,m,size,op)
    local isFixed=op==32
    local stride=isFixed and 24 or 20
    local n=q.count
    if n<1 or n>128 or not range(q.list,n*3*stride,size) then return -2,0 end
    local area=q.w*q.h
    if q.shades~=0 and (not range(q.shades,16384,size) or q.color==0 or
        overlap(q.shades,16384,q.color,area) or q.depth~=0 and overlap(q.shades,16384,q.depth,area*2)) then return -2,0 end
    if not q.vertices then q.vertices,q.grad={},{} end
    local vertices,cost=q.vertices,0
    for i=1,n*3 do
        local p=q.list+(i-1)*stride
        local v=vertices[i]
        if not v then v={} vertices[i]=v end
        v.x,v.y=word(m,p),word(m,p+4)
        if q.subpixel then
            local x,y=Float.value(v.x),Float.value(v.y)
            if not (abs(x)<=4096 and abs(y)<=4096) then return -2,i*4 end
            v.x,v.y=x-.5,y-.5
        elseif abs(v.x)>4096 or abs(v.y)>4096 then return -2,i*4 end
        if isFixed then
            v.u,v.v,v.l,v.z=word(m,p+8),word(m,p+12),word(m,p+16),word(m,p+20)
        else
            v.u,v.v,v.z=Float.value(word(m,p+8)),Float.value(word(m,p+12)),Float.value(word(m,p+16))
            if not (abs(v.u)<=1e8 and abs(v.v)<=1e8 and v.z>=1e-8 and v.z<=1) then return -2,i*4 end
        end
        if i%3==0 then
            local a,b=vertices[i-2],vertices[i-1]
            local h=max(v.y,a.y,b.y)-min(v.y,a.y,b.y)
            local w=max(v.x,a.x,b.x)-min(v.x,a.x,b.x)
            local twice=abs((a.x-v.x)*(b.y-v.y)-(a.y-v.y)*(b.x-v.x))
            cost=cost+min(area,Triangles.cost(w,h,twice,q.subpixel))
            if cost>65536 then return -2,i*4 end
        end
    end
    for i=1,n*3,3 do
        if i%96==1 and i>1 then coroutine.yield(nil,(i-1)*4) end
        Triangles.draw(q,m,vertices[i],vertices[i+1],vertices[i+2],false,isFixed)
    end
    return 0,cost+n*12
end
if jit and jit.off then jit.off(Triangles.request) end
return Triangles
