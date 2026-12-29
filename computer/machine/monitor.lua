-- The host owns the run loop. A monitor only shortens grants on this machine.
local D=require("vm.debugger")
local Profile=require("vm.profiler")
local tasks=require("machine.tasks")
local Monitor={}
Monitor.__index=Monitor

local ports={
    "serial","present","buttons","clock_ms","keyboard","resource_size","resource_read",
    "palette","present8","sleep_ms","sound_load","sound_play","sound_active","sound_stop",
    "sound_update","sound_pan","track_play","track_volume","track_control","audio_caps","fm_play",
    "device_enum","device_request","boot","boot_device","present_frame","bios_settings","input_mode",
    "mouse","text","rtc","task","call","graphics","pcm_stream","raster","net","font","machine_power",
    "capture","crypto","shared","machine_info","usb","fixed"
}

local function weak()
    return setmetatable({},{__mode="k"})
end

local function active(pc)
    if not pc.current then return 0 end
    for id,t in pairs(pc.system.slots) do
        if t==pc.current then return id end
    end
end

local function lookup(pc,pid)
    if pid==0 then return pc.system and pc.system.cpu or pc.cpu end
    local task=pc.system and pc.system.slots[pid]
    if task then return task.cpu,task end
end

function Monitor.new(pc,clock,symbols)
    return setmetatable({pc=pc,clock=clock,symbols=symbols or function() end,
        points=weak(),cost=0,steps=0,service=pc.service,io=0},Monitor)
end

function Monitor:cpu(pid)
    pid=pid or active(self.pc)
    local cpu,t=lookup(self.pc,pid)
    assert(cpu,"No such process")
    return cpu,pid,t
end

local function identity(self,cpu,pid)
    local label,map,digest=self.symbols(cpu.image)
    local role=pid~=0 and "task" or (self.pc.bios and "bios" or self.pc.system and "kernel" or "program")
    return {pid=pid,role=role,name=label or role,sha256=digest},map
end

function Monitor:ps()
    local rows={}
    for pid=0,tasks.limit do
        local cpu,t=lookup(self.pc,pid)
        if cpu then
            local row=identity(self,cpu,pid)
            row.active,row.status=cpu==self.pc.cpu,cpu.status
            row.ram,row.steps,row.mode=cpu.size,cpu.steps,cpu.image.mode
            if t then
                row.rights,row.wake,row.call=t.rights,t.wake,t.call~=nil
            end
            rows[#rows+1]=row
        end
    end
    return rows
end

function Monitor:inspect(pid)
    local cpu,id=self:cpu(pid)
    local row,map=identity(self,cpu,id)
    local state=D.inspect(cpu,map)
    for k,v in pairs(row) do state[k]=v end
    state.active,state.mode=cpu==self.pc.cpu,cpu.image.mode
    return state
end

function Monitor:location(pid)
    local cpu,id=self:cpu(pid)
    local _,map=self.symbols(cpu.image)
    local top=cpu.stack[cpu.depth]
    local row=D.location(cpu,map,top.fid,top.pc)
    row.pid,row.depth,row.steps,row.progress=id,cpu.depth,cpu.steps,cpu.progress
    return row
end

function Monitor:breakpoint(pid,where)
    local cpu=self:cpu(pid)
    local _,map=self.symbols(cpu.image)
    local matches=D.resolve(cpu.image,map,where)
    local points=self.points[cpu] or {}
    for _,pos in ipairs(matches) do
        local row=points[pos.func] or {}
        row[pos.pc]=true
        points[pos.func]=row
    end
    self.points[cpu]=points
    return matches
end

function Monitor:watch(pid,address,size)
    local cpu,id=self:cpu(pid)
    assert(size>=1 and size<=64,"Watch 1 to 64 bytes")
    self.watched={cpu=cpu,pid=id,address=address,size=size,bytes=cpu:read(address,size)}
end

function Monitor:clear(pid)
    local cpu=self:cpu(pid)
    self.points[cpu]=nil
    if self.watched and self.watched.cpu==cpu then self.watched=nil end
    if self.skip==cpu then self.skip=nil end
end

function Monitor:step(pid,kind,count)
    local cpu,id=self:cpu(pid)
    assert(cpu.status~="fault" and cpu.status~="halt","Process stopped")
    local depth=cpu.depth
    if kind=="step" then depth=math.huge
    elseif kind=="finish" then depth=depth-1
    else assert(kind=="next","Unknown step mode") end
    self.target={cpu=cpu,pid=id,depth=depth,after=cpu.steps+(count or 1)}
end

local function record(self,pc,stop,remaining)
    local cpu,stats=pc.cpu,self.stats
    local port,arg=cpu.value,cpu.argument
    local pid=self.trace and active(pc)
    local before=stats and self.clock()
    local state,extra,delay=self.service(pc,stop,remaining)
    if stats then
        local ms=(self.clock()-before)*1000
        local row=stats.ports[port] or {port=port,name=ports[port],calls=0,ms=0}
        row.calls,row.ms=row.calls+1,row.ms+ms
        stats.ports[port],stats.service=row,stats.service+ms
    end
    if self.trace then
        self.cursor=self.cursor%64+1
        self.trace[self.cursor]={pid=pid,port=port,name=ports[port],argument=arg,event=state,steps=cpu.steps}
    end
    return state,extra,delay
end

local function hook(self)
    if not self.trace and not self.stats then
        if not self.installed then return end
        self.pc.service=self.original
        self.installed=nil
    elseif not self.installed then
        self.original=rawget(self.pc,"service")
        self.pc.service=function(...) return record(self,...) end
        self.installed=true
    end
end

function Monitor:record(enabled)
    self.trace,self.cursor=enabled and {} or nil,0
    hook(self)
end

function Monitor:devices()
    local pc,history=self.pc,{}
    if self.trace then
        for n=1,#self.trace do history[n]=self.trace[(self.cursor+n-1)%#self.trace+1] end
    end
    local pending=pc.pending
    local waiting=pc.rasterJob and "raster" or pc.shareJob and "shared" or pc.videoCost and "video"
    if pending then
        waiting=pending.task and "process" or pending.boot and "boot" or pending.handle and "disk" or "resource"
    end
    local video={}
    for i=0,1 do
        local frame,frames,w,h=pc:output(i)
        if frame then video[#video+1]={index=i,width=w,height=h,frames=frames} end
    end
    local bus={}
    if pc.bus then
        for _,d in ipairs(pc.bus.devices) do
            bus[#bus+1]={kind=d.kind,model=d.model or pc.bus.models[d.kind],
                caps=d.caps,value=d.value,handle=d.handle}
        end
    end
    return {cost=self.cost,steps=self.steps,ioCost=self.io,bytesRead=pc.bytesRead,waiting=waiting,
        frames=pc.frames,video=video,bus=bus,clock=pc:seconds(),wake=pc.wakeAt,
        inputMode=pc.inputMode,keys=pc.keyboardState.count,network=pc.nic~=nil,audio=pc.sound~=nil,
        ram=pc.hardware and pc.hardware.ram,allocated=pc.system and pc.system.bytes or pc.cpu.size,recent=history}
end

function Monitor:profile(mode)
    if mode=="off" then self.stats=nil
    else
        assert(mode=="sample" or mode=="exact","Expected sample, exact or off")
        self.stats={mode=mode,ports={},profiles={},byCpu=weak(),work=0,service=0,ms=0,other=0,
            frames=0,times={},start=0,steps=self.steps,cost=self.cost,io=self.io}
    end
    hook(self)
end

local function begin(self,cpu,grant)
    local s=self.stats
    local row=s.byCpu[cpu]
    if not row then
        -- Keep bounded summaries, never a departed guest's RAM.
        if #s.profiles>=128 then return grant end
        local map
        row,map=identity(self,cpu,active(self.pc))
        row.map=map
        row.profiler=Profile.new(s.mode=="exact")
        s.byCpu[cpu]=row
        s.profiles[#s.profiles+1]=row
    end
    return row.profiler:begin(cpu,grant),row.profiler
end

function Monitor:report(limit)
    local s=assert(self.stats,"Profiler is off")
    local frames,ports,rows={},{},{}
    for i,v in ipairs(s.times) do frames[i]=v end
    table.sort(frames)
    for _,v in pairs(s.ports) do ports[#ports+1]=v end
    table.sort(ports,function(a,b) return a.ms>b.ms or a.ms==b.ms and a.port<b.port end)
    for _,v in ipairs(s.profiles) do
        local report=v.profiler:report(v.map,limit)
        report.pid,report.name,report.role,report.sha256=v.pid,v.name,v.role,v.sha256
        rows[#rows+1]=report
    end
    table.sort(rows,function(a,b) return a.steps>b.steps end)
    return {mode=s.mode,ms=s.ms,serviceMs=s.service,deviceMs=s.ms-s.work,steps=self.steps-s.steps,
        cost=self.cost-s.cost,ioCost=self.io-s.io,unattributed=s.other,processes=rows,ports=ports,
        frames=s.frames,frameSamples=#frames,medianMs=frames[math.ceil(#frames/2)],p95Ms=frames[math.ceil(#frames*.95)]}
end

local function endSlice(s,prof,cpu,cost,elapsed,service)
    s.ms=s.ms+elapsed
    if cost>0 then
        local work=math.max(0,elapsed-(s.service-service))
        s.work=s.work+work
        if prof then prof:finish(cpu,work) else s.other=s.other+cost end
    end
end

function Monitor:run(grant,stop)
    local pc=self.pc
    local cpu=pc.cpu
    local points=self.points[cpu]
    local w,t=self.watched,self.target
    if points and (cpu.status=="budget" or cpu.status=="out") then
        local top=cpu.stack[cpu.depth]
        local row=points[top.fid]
        if cpu.progress==0 and self.skip~=cpu and row and row[top.pc] then
            self.skip=cpu
            return "break",0,nil,active(pc)
        end
        grant=D.grant(cpu,grant,points)
    elseif points and pc.pending and pc.pending.data then
        -- Resource reads can resume the CPU in the same grant.
        grant=math.min(grant,math.ceil((pc.pending.count-pc.pending.done)/64))
    end
    local watchedFunc,watchedPC
    if w and cpu==w.cpu then
        grant=1
        local frame=cpu.stack[cpu.depth]
        watchedFunc,watchedPC=frame.fid,frame.pc
    end
    if t and t.cpu==cpu then
        if cpu.steps<t.after then grant=math.min(grant,t.after-cpu.steps)
        else grant=D.grant(cpu,grant) end
    end
    local before,io=cpu.steps,pc.ioCost
    local s,prof,start,service=self.stats
    if s then
        grant,prof=begin(self,cpu,grant)
        start,service=self.clock(),s.service
    end
    local current=pc.current
    local state,used,value=pc:run(grant,stop)
    local cost=cpu.steps-before
    self.cost,self.steps=self.cost+used,self.steps+cost
    self.io=self.io+math.max(0,pc.ioCost-io)
    if s then
        endSlice(s,prof,cpu,cost,(self.clock()-start)*1000,service)
        if state=="frame" then
            s.times[s.frames%1024+1]=s.ms-s.start
            s.start,s.frames=s.ms,s.frames+1
        end
    end
    if self.skip==cpu and cost>0 then self.skip=nil end
    -- A failed child has already returned to the kernel. Stop before it frees the slot.
    if cpu.status=="fault" then
        if current then
            for id,task in pairs(pc.system.slots) do
                if task==current then return "fault",used,cpu.value,id end
            end
        end
        return "fault",used,cpu.value,0
    end
    if state=="halt" then return state,used,value,0 end
    if w then
        if lookup(pc,w.pid)~=w.cpu then self.watched=nil
        else
            local bytes=w.cpu:read(w.address,w.size)
            if bytes~=w.bytes then
                local previous=w.bytes
                w.bytes=bytes
                local change={address=w.address,before=previous,after=bytes}
                if watchedPC and cost>0 then
                    local _,map=self.symbols(cpu.image)
                    change.writer=D.location(cpu,map,watchedFunc,watchedPC)
                end
                return "watch",used,change,w.pid
            end
        end
    end
    if t then
        if lookup(pc,t.pid)~=t.cpu then self.target=nil return "exit",used,t.pid end
        if (cpu==t.cpu and cpu.steps>=t.after and cpu.depth<=t.depth) or t.cpu.status=="halt" then
            self.target=nil
            return "step",used,nil,t.pid
        end
    end
    return state,used,value
end

function Monitor:close()
    self.trace,self.stats,self.target,self.watched,self.skip=nil,nil,nil,nil,nil
    hook(self)
end

return Monitor
