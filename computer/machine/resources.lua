-- The host owns immutable byte strings. The guest sees IDs and lengths.
local bounded=require("vm.verify").bounded
local R={}
local function word(s,i)
    local a,b,c,d=s:byte(i,i+3)
    return a+256*b+65536*c+16777216*d
end

function R.request(cpu,resources,address)
    if not bounded(address,0,cpu.size-16) then return nil end
    return R.decode(cpu,resources,cpu:read(address,16))
end

-- The destination can overwrite the request itself. Keep the original 16 bytes across suspend.
function R.decode(cpu,resources,descriptor)
    local data=resources[word(descriptor,1)]
    local offset,dst,count=word(descriptor,5),word(descriptor,9),word(descriptor,13)
    if not data or count>65536 or offset>#data-count or dst>cpu.size-count then return nil end
    return {data=data,offset=offset,dst=dst,count=count,done=0,descriptor=descriptor}
end

-- SYS pays for the first 64 bytes. Charge the rest to the machine.
function R.transfer(cpu,r,credit)
    local n=math.min(r.count-r.done,credit*64)
    if n>0 then
        local first=r.offset+r.done+1
        cpu:write(r.dst+r.done,r.data:sub(first,first+n-1))
        r.done=r.done+n
    end
    if r.done==r.count then cpu:resume(r.count) end
    return math.ceil(n/64),r.done==r.count
end

return R
