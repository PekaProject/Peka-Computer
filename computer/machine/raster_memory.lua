-- Check the entire array once before accessing process memory.
local band,bor,shl,shr=bit.band,bit.bor,bit.lshift,bit.rshift
local M={}

function M.word(m,p)
    return bor(m[p],shl(m[p+1],8),shl(m[p+2],16),shl(m[p+3],24))
end

function M.put(m,p,v)
    m[p],m[p+1],m[p+2],m[p+3]=band(v,255),band(shr(v,8),255),band(shr(v,16),255),shr(v,24)
end

-- Address zero disables the buffer.
function M.range(p,n,size) return p>0 and p<=size-n end
function M.overlap(a,n,b,k) return a<b+k and b<a+n end

-- Blend in RGB, then map back to the guest palette through a 5:5:5 lookup.
local floor=math.floor
local function component(m,s,d,a)
    return floor((m[s]*a+m[d]*(255-a)+127)/2040)
end

function M.blend(q,m,i,offset,pixel)
    local a=q.opacity
    if q.mask~=0 then a=floor((a*m[q.mask+offset]+127)/255) end
    if a==0 then return false end
    local dst=q.color+i
    if a==255 then m[dst]=pixel; return true end
    local s,d=q.palette+pixel*3,q.palette+m[dst]*3
    local key=component(m,s,d,a)*1024+component(m,s+1,d+1,a)*32+component(m,s+2,d+2,a)
    m[dst]=m[q.lookup+key]
    return false
end

return M
