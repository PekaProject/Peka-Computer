local function main()
    local suites=assert(os.getenv("D2_SUITES"))
    local profile="stock"
    if os.getenv("D2_LARGE_JIT")=="yes" then
        require("computer.tests.jit_profile")
        profile="large"
    elseif suites=="bench" and os.getenv("D2_LARGE_JIT")~="no" then
        profile=require("computer.host.host").configureD2()
    end
    print("D2_ENV","Standalone",jit.version,jit.arch,profile)
    local lab=require("computer.host.peka")
    function lab.machine(name) return require("machine."..name) end
    lab.screen=require("machine.console")
    lab.hardware=require("machine.hardware")
    lab.bus=require("machine.bus")
    lab.hibernate=require("machine.hibernate")
    lab.pointer=require("machine.pointer")
    lab.sectors=require("machine.sectors")
    lab.sound=require("machine.sound")
    lab.memory=require("d2.memory")
    lab.reference=require("vm.reference")
    lab.time=os.clock
    function lab.load(name)
        local path="tests."..name
        for _,prefix in ipairs({"","computer.","core.","system."}) do
            if package.searchpath(prefix..path,package.path) then return require(prefix..path) end
        end
        error("Не найден сценарий "..name)
    end
    function lab.program(name)
        local path="build/programs/"..name
        local f=assert(io.open(path,"rb"))
        local data=f:read("*a")
        f:close()
        return data
    end
    function lab.read(name)
        local path=name=="boot.d2" and os.getenv("D2_FIRMWARE") or "build/"..name
        if name=="resource0.bin" then path=os.getenv("D2_RESOURCE_FILE") end
        if name=="compare.d2" then path=os.getenv("D2_COMPARE_FILE") end
        if name=="previous.img" then path=os.getenv("D2_UPGRADE_HDD") end
        local f=assert(io.open(path,"rb"))
        local data=f:read("*a")
        f:close()
        return data
    end
    function lab.write(name,data)
        local f=assert(io.open("build/"..name,"wb"))
        f:write(data)
        f:close()
    end
    lab.game=false
    lab.round=tonumber(os.getenv("D2_ROUND")) or 1
    function lab.record(...) print("D2_OK",...) end
    for suite in suites:gmatch("[%w_/]+") do lab.load(suite)(lab) end
end

local ok,failure=xpcall(main,debug.traceback)
if ok then print("D2_DONE") else print("D2_FAIL",failure) end
