-- Keep the image and input identical. Measure setup and warm-up separately.
local function watch(mode)
    local reasons=require("jit.vmdef").traceerr
    local flushes,failures=0,0
    local function trace(event,_,fn,pc,code)
        if event=="flush" then flushes=flushes+1 end
        if event=="abort" and reasons[code]=="failed to allocate mcode memory" then failures=failures+1 end
    end
    jit.attach(trace,"trace")
    return function()
        jit.attach(trace)
        print("D2_JIT",mode,flushes,failures)
    end
end

return function(lab)
    local binary=lab.game and lab.firmware() or lab.read("boot.d2")
    local samples=tonumber(os.getenv("D2_SAMPLES")) or 40
    local trace=not lab.game and os.getenv("D2_TRACE_JIT")=="yes"
    local expected,steps,first
    local order=lab.round%2==1 and {"auto","ref"} or {"ref","auto"}
    for _,mode in ipairs(order) do
        collectgarbage("collect")
        local finish=trace and watch(mode)
        local begin=lab.time()
        local image=lab.vm.prepare(binary,mode)
        local load_ms=(lab.time()-begin)*1000
        local machine=lab.computer.new(image)
        local warmup,times={},{}
        local function frame()
            local start=lab.time()
            local before=machine.cpu.steps
            repeat
                assert(machine.cpu.steps-before<50000000,"Программа не вывела кадр")
                local state=machine:run(32768)
                if state=="frame" then break end
                assert(state=="budget")
            until false
            return (lab.time()-start)*1000
        end
        for i=1,10 do
            warmup[i]=frame()
            if i==1 then
                assert(not first or first==machine.frame,"Первый кадр не совпал")
                first=machine.frame
            end
        end
        for i=1,samples do times[i]=frame() end
        print("D2_TIMES",mode,load_ms,machine.cpu.steps,table.concat(warmup,"\t"),table.concat(times,"\t"))
        if finish then finish() end
        table.sort(times)
        local function percentile(p) return times[math.ceil(#times*p)] end
        if expected then
            assert(steps==machine.cpu.steps and expected==machine.frame)
        else
            expected,steps=machine.frame,machine.cpu.steps
        end
        lab.record(mode,samples,"кадров",string.format("загрузка %.2f мс   медиана %.3f мс   p95 %.3f мс",
            load_ms,(times[math.floor((#times+1)/2)]+times[math.ceil((#times+1)/2)])/2,percentile(0.95)))
    end
    lab.write("bench-frame.bin",expected)
end
