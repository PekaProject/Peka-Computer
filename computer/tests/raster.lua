-- Use only port 36 and guest RAM. All assets are local to the test.
return function(lab)
    local function pack(...)
        local words={}
        for i=1,select("#",...) do
            local x=select(i,...)
            words[i]=string.char(x%256,math.floor(x/256)%256,math.floor(x/65536)%256,math.floor(x/16777216)%256)
        end
        return table.concat(words)
    end
    local vm,H=lab.vm,lab.hibernate
    local image=vm.prepare(vm.encode({{types="ii",params=0,result="i",
        code={{"sys",2,36,1},{"jmp",1}}}},{ram=524288}))
    local function new(card)
        local pool=lab.pool.new(image)
        local pc=pool:acquire("3d")
        pc.box={inv=17,parts={unpack(lab.hardware.factory)}}
        pc.box.parts[5]=card
        pc.hardware=lab.hardware.configure(pc.box.parts)
        pc.bus=lab.bus.new(pc,pc.hardware)
        return pc,pool
    end
    local pc,pool=new(false)
    local function start(addr)
        local frame=pc.cpu.stack[1]
        if frame.pc==2 then pc:run(1) end
        frame.r[1]=addr or 0
        local state,used=pc:run(1)
        assert(state=="budget" and used==1)
    end
    local function command(addr)
        start(addr)
        local cost=0
        while pc.videoCost or pc.rasterJob do
            local state,used=pc:run(257)
            assert(state=="budget" and used>0 and used<=257 and cost<307200)
            cost=cost+used
        end
        assert(pc.cpu.stack[1].pc==2)
        return pc.cpu.stack[1].r[2],cost
    end
    assert(command(-1)==-1 and command()==-1 and not pc.rasterScratch)
    pool:clear()
    pc,pool=new("d2_video")
    local cpu=pc.cpu
    assert(command(-1)==32767 and pc.bus.devices[3].caps==511)
    assert(command(cpu.size-95)==-2 and command(-2)==-2 and command()==-2)
    do
        local dst,z,src,inv,pal,lut=4096,44096,84096,94096,114096,120000
        local function setup(w,h)
            cpu:write(0,pack(96,1,1024,w,h,dst,z,src,0,0,256,0)..("\0"):rep(48))
            cpu:write(256,pack(inv,pal,lut))
        end
        setup(5,1)
        local one,two=0x3f800000,0x40000000
        cpu:write(dst,pack(1,2,3,4,5))
        cpu:write(z,pack(two,one,one,two,two))
        cpu:write(src,string.char(255,1,2,3,4))
        cpu:write(inv,pack(32767+65536,2,65535))
        cpu:write(pal+1020,pack(42))
        cpu:write(pal+8,pack(77))
        cpu:write(lut+4,pack(two,one))
        cpu:write(lut+32767*4,pack(one))
        local code,cost=command()
        assert(code==0 and cost==5)
        assert(cpu:read(dst,20)==pack(42,2,77,4,5) and cpu:read(z,20)==pack(one,one,one,two,two))
        for _,bad in ipairs({{20,z},{20,1},{24,cpu.size-19},{28,z},{32,1},{40,dst},{44,1},
            {256,cpu.size-9},{260,z-1023},{264,cpu.size-131071},{264,dst}}) do
            setup(5,1)
            cpu:write(dst,pack(123))
            cpu:write(bad[1],pack(bad[2]))
            assert(command()==-2 and cpu:read(dst,4)==pack(123))
        end
        setup(100,100)
        cpu:write(inv+19998,string.char(1,0))
        cpu:write(src+9999,string.char(255))
        cpu:write(z+39996,pack(two))
        code,cost=command()
        assert(code==0 and cost==10000 and cpu:read(dst+39996,4)==pack(42))
        setup(4,1)
        cpu:write(8,pack(16384))
        cpu:write(dst,pack(0xff0000ff):rep(4))
        cpu:write(z,pack(two,two,two,one))
        cpu:write(src,string.char(0,1,2,2))
        cpu:write(pal,pack(0,0x80ff0000,0xff00ff00))
        cpu:write(inv,pack(2+2*65536,2+65536))
        assert(command()==0)
        assert(cpu:read(dst,16)==pack(0xff0000ff,0xff80007f,0xff00ff00,0xff0000ff))
        assert(cpu:read(z,16)==pack(two,one,one,one))
        cpu:write(260,pack(z))
        assert(command()==-2)
        setup(320,210)
        assert(command()==-2)
    end
    do
        -- In I4, the low nibble is the left pixel.
        local dst,src,pal,tiles,attrs=8192,16384,25000,26000,32000
        local zero=("\0"):rep(8192)
        cpu:write(dst,zero)
        cpu:write(src,zero)
        cpu:write(pal,string.char(16,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15))
        local function i4(op,w,h,u,v,du,dv,flags,side)
            side=side or 8
            cpu:write(0,pack(112,1,512,op,dst,src,pal,side,0,0,w,h,u or 0,v or 0,
                du or 0,dv or 0,flags or 0,0,0,side,side,tiles,4096,128,0,attrs,0,65535))
        end
        i4(1,0,0)
        cpu:write(src,string.char(0x21,0x30))
        local result,cost=command()
        assert(result==0 and cost==32 and cpu:read(dst,4)==string.char(1,2,16,3))
        for _,bad in ipairs({{0,96},{16,src},{20,cpu.size-31},{24,dst},{28,9},{28,258}}) do
            i4(1,0,0)
            cpu:write(bad[1],pack(bad[2]))
            assert(command()==-2)
        end
        cpu:write(cpu.size-96,pack(112,1,512))
        assert(command(cpu.size-96)==-2)
        -- Mirroring, clipping and color keying.
        i4(2,4,1,0,0,4,1,1)
        cpu:write(dst,"\255\255")
        cpu:write(68,pack(1,0,3,1))
        assert(command()==0 and cpu:read(dst,2)==string.char(0xff,0xf2))
        cpu:write(76,pack(9))
        assert(command()==-2)
        i4(4,4,2,5,6,0,0,0xa000)
        assert(command()==0 and cpu:read(dst,2)=="VV" and cpu:read(dst+4,2)=="UU")
        i4(7,3,0,1,2)
        assert(command()==0 and cpu:read(dst,2)=="\17\17")
        cpu:write(40,pack(4096))
        assert(command()==-2)
        i4(8,3,3,7,7,1,0)
        assert(command()==0 and cpu:read(dst+4,1)=="w")
        cpu:write(56,pack(8))
        assert(command()==-2)
        i4(6,2,1,1,0)
        cpu:write(src,pack(0,0,2,0x04030201))
        assert(command()==0 and cpu:read(dst,1)=="\18")
        cpu:write(48,pack(129))
        assert(command()==-2)
        cpu:write(src,zero)
        cpu:write(src+4,"B")
        cpu:write(tiles,"\1")
        for _,op in ipairs({3,5}) do
            cpu:write(dst,zero)
            i4(op,1,op==3 and 0 or 1,0,0,1,0,0,128)
            assert(command()==0 and cpu:read(dst,1)=="B")
            for _,bad in ipairs({{84,cpu.size-4095},{92,0},{96,4096},{64,17*256}}) do
                local old=cpu:read(bad[1],4)
                cpu:write(bad[1],pack(bad[2]))
                assert(command()==-2 and cpu:read(dst,1)=="B")
                cpu:write(bad[1],old)
            end
        end
        lab.record("Растр I4","все восемь режимов, прозрачность, обрезка и границы")
    end
    local one,half,quarter,two=0x3f800000,0x3f000000,0x3e800000,0x40000000
    local color,depth,tex,list=128,160,256,512
    local function setup(op,count,tw,th)
        cpu:write(0,pack(96,1,op,4,4,color,depth,tex,tw or 2,th or 2,list,count)..("\0"):rep(48))
    end
    local bg=("."):rep(16)
    do
        local src,matrix,offsets=8192,1024,2048
        local neg=0xbf800000
        local function vertex(x,y,z) return pack(x,y,z or one,0x100,0,0) end
        local quad=vertex(neg,one)..vertex(neg,neg)..vertex(one,neg)..vertex(one,one)
        local function reset(n)
            setup(2048,n)
            cpu:write(list,pack(src,matrix,offsets,1,1,one,one,half))
            cpu:write(matrix,pack(one,0,0,0,0,one,0,0,0,0,one,0,0,0,0,one))
            cpu:write(src,quad:rep(n))
            cpu:write(offsets,pack(0,1))
            cpu:write(color,bg)
            cpu:write(depth,("\0"):rep(32))
            cpu:write(tex,"abcd")
        end
        reset(64)
        local code,cost=command()
        assert(code==64 and cost==64*(96+24+28))
        assert(cpu:read(color,16)==("c"):rep(16) and cpu:read(depth,2)=="\0\64")
        reset(2)
        cpu:write(src+96+8,pack(neg))
        assert(command()==1 and cpu:read(color,16)==("c"):rep(16))
        reset(1)
        cpu:write(src+8,pack(neg))
        assert(command()==0 and cpu:read(color,16)==bg)
        -- Subpixel T-junction: a long edge from (1.75,0) to (2.75,4)
        -- meets two short edges at (2.25,2). Check both submission paths.
        local function pt(x,y) return pack(x,y,one,0,0,0) end
        local x0,x1,x2=0xbe000000,0x3e000000,0x3ec00000
        local left=vertex(neg,one)..vertex(neg,neg)..vertex(x2,neg)..vertex(x0,one)
        local upper=pt(x0,one)..pt(x1,0)..pt(one,0)..pt(one,one)
        local lower=pt(x1,0)..pt(x2,neg)..pt(one,neg)..pt(one,0)
        local expected=("ccaa"):rep(3).."ccca"
        reset(3)
        cpu:write(8,pack(8192+2048))
        cpu:write(src,left..upper..lower)
        assert(command()==3 and cpu:read(color,16)==expected)
        reset(1)
        cpu:write(8,pack(8192+2048))
        cpu:write(src,left)
        assert(command()==1)
        local function pixel(x,y) return pack(x,y,0,0,half) end
        local four=0x40800000
        local a,b,c=pixel(0x3fe00000,0),pixel(0x40100000,two),pixel(0x40300000,four)
        local d,e,g=pixel(four,0),pixel(four,two),pixel(four,four)
        setup(8192+2,4)
        cpu:write(list,a..b..d..b..e..d..b..c..e..c..g..e)
        assert(command()==0 and cpu:read(color,16)==expected)
        for _,bad in ipairs({0x7fc00000,0x7f800000,0x45800800}) do
            cpu:write(color,bg)
            cpu:write(depth,("\0"):rep(32))
            cpu:write(list+220,pack(bad))
            assert(command()==-2 and cpu:read(color,16)==bg and cpu:read(depth,32)==("\0"):rep(32))
        end
        for _,op in ipairs({8192,8192+32,8192+4096,8192+2+256}) do
            setup(op,1)
            assert(command()==-2)
        end
        -- A top edge through pixel centres can fill a row even at 1/8 pixel height.
        setup(8192+2,103)
        cpu:write(12,pack(640,1,16384,0))
        local thin=pixel(0,half)..pixel(0x44200000,half)..pixel(0,0x3f200000)
        cpu:write(list,thin:rep(103))
        cpu:write(16384,("."):rep(640))
        assert(command()==-2 and cpu:read(16384,640)==("."):rep(640))
        cpu:write(44,pack(1))
        code,cost=command()
        assert(code==0 and cost==652 and cpu:read(16384,640)==("a"):rep(640))
        reset(1)
        cpu:write(8,pack(8192+2048))
        cpu:write(list+16,pack(2))
        assert(command()==-2)
        -- Clip the two left corners against Z=0, then a single corner.
        -- Invalid data later in the packet must still cancel all writes.
        reset(2)
        cpu:write(8,pack(8192+2048))
        cpu:write(src,vertex(neg,one,neg)..vertex(neg,neg,neg)..vertex(one,neg)..vertex(one,one))
        cpu:write(src+96,pack(0x7fc00000))
        assert(command()==-2 and cpu:read(color,16)==bg)
        cpu:write(44,pack(1))
        assert(command()==1 and cpu:read(color,16)==("..cc"):rep(4))
        cpu:write(color,bg)
        cpu:write(src+24,vertex(neg,neg))
        assert(command()==1 and cpu:read(color,16)==".ccccccccccccccc")
        -- A close quad's two bounding estimates exceed the batch limit,
        -- but together the triangles cover precisely one 320x200 target.
        reset(2)
        cpu:write(8,pack(8192+2048,320,200,16384,85000))
        cpu:write(85000,("\0"):rep(128000))
        cpu:write(matrix,pack(two))
        cpu:write(matrix+20,pack(two))
        local count,spent=command()
        assert(count==1 and spent==64000+2*96+24 and cpu:read(16384,64000)==("c"):rep(64000))
        lab.record("D2 Graphics","субпиксельный стык, ближняя плоскость и бюджет крупной грани")
        -- Near-plane crossings outside one side plane must not split
        -- the batch. Touching a side or straddling opposite sides must.
        local minusTwo=0xc0000000
        for _,side in ipairs({{two,0},{minusTwo,0},{0,two},{0,minusTwo}}) do
            reset(2)
            local x,y=side[1],side[2]
            cpu:write(src,vertex(x,y,neg)..vertex(x,y):rep(3))
            local consumed,charged=command()
            assert(consumed==2 and charged==268 and cpu:read(color,16)==("c"):rep(16))
            reset(1)
            cpu:write(src,vertex(x,y,neg)..vertex(x,y):rep(2)..vertex(one,one))
            assert(command()==0 and cpu:read(color,16)==bg)
        end
        reset(1)
        cpu:write(src,vertex(two,0,neg)..vertex(two,one)..vertex(minusTwo,one)..vertex(minusTwo,0))
        assert(command()==0 and cpu:read(color,16)==bg)
        -- W changes sign across the quad. Dividing first would put the
        -- vertex behind the eye on the wrong side of the viewport.
        reset(1)
        cpu:write(matrix+44,pack(one))
        cpu:write(matrix+60,pack(0))
        cpu:write(src,vertex(0,0,neg)..vertex(two,one)..vertex(two,neg)..vertex(two,0))
        assert(command()==1 and cpu:read(color,16)==bg)
        reset(1)
        cpu:write(matrix,pack(neg))
        assert(command()==1 and cpu:read(color,16)==bg)
        cpu:write(list+16,pack(0))
        assert(command()==1 and cpu:read(color,16)==("c"):rep(16))
        for _,bad in ipairs({{20,95},{24,95},{44,65},{40,cpu.size-31},{list,color},{list+4,depth},{list+8,cpu.size-1023},
            {list+12,4},{list+16,8},{list+28,0},{matrix,0x7f800000},{src+96+16,0x7fc00000}}) do
            reset(2)
            cpu:write(bad[1],pack(bad[2]))
            assert(command()==-2 and cpu:read(color,16)==bg and cpu:read(depth,32)==("\0"):rep(32))
        end
        reset(1)
        cpu:write(list+8,pack(0,0,3))
        cpu:write(24,pack(0))
        cpu:write(tex,string.char(255,128,64,255))
        cpu:write(src+12,pack(0xff804020))
        cpu:write(src+48+12,pack(0xff804020))
        local rgba=string.char(31,32,32,255)
        assert(command()==1 and cpu:read(color,64)==rgba:rep(16))
        cpu:write(list+16,pack(7))
        cpu:write(tex,string.char(255,255,255,127))
        assert(command()==1 and cpu:read(color,64)==rgba:rep(16))
        for _,bad in ipairs({{20,32},{20,cpu.size-63},{28,cpu.size-15},{28,color+63},{24,depth},{list+8,offsets}}) do
            local old=cpu:read(bad[1],4)
            cpu:write(bad[1],pack(bad[2]))
            assert(command()==-2)
            cpu:write(bad[1],old)
        end
        -- Depth-only, flat source-over, textured alpha test and invalid aliasing.
        reset(1)
        cpu:write(8,pack(4096,4,4,0,320,0,0,0))
        cpu:write(list+8,pack(0,0,8))
        cpu:write(320,pack(two):rep(16))
        assert(command()==1 and cpu:read(320,64)==pack(one):rep(16))
        -- A water surface crosses Z=0 halfway across the screen. Match
        -- coverage in the depth prepass and the textured colour pass.
        cpu:write(src,vertex(neg,one,neg)..vertex(neg,neg,neg)..vertex(one,neg)..vertex(one,one))
        cpu:write(320,pack(two):rep(16))
        assert(command()==1)
        cpu:write(20,pack(color,320,tex,2,2))
        cpu:write(list+16,pack(0))
        cpu:write(tex,("\255"):rep(16))
        cpu:write(color,pack(0):rep(16))
        assert(command()==1)
        for i=0,15 do
            assert((cpu:read(320+4*i,4)~=pack(two))==(i%4>=2))
            assert((cpu:read(color+4*i,4)~=pack(0))==(i%4>=2))
        end
        cpu:write(28,pack(0,0,0))
        cpu:write(320,pack(one):rep(16))
        cpu:write(20,pack(color))
        cpu:write(color,pack(0):rep(16))
        cpu:write(list+16,pack(18))
        local function flat(x,y) return pack(x,y,one,0x80000080) end
        cpu:write(src,flat(neg,one)..flat(neg,neg)..flat(one,neg)..flat(one,one))
        assert(command()==1 and cpu:read(color+4,4)==pack(0xff000040))
        assert(cpu:read(320,64)==pack(one):rep(16))
        -- Both windings of a narrow, partly off-screen diagonal. Each
        -- covered pixel lies on an edge, including the first and last.
        for _,rev in ipairs({false,true}) do
            local a,b,c,d=flat(minusTwo,two),flat(minusTwo,one),flat(one,minusTwo),flat(one,neg)
            cpu:write(src,rev and a..d..c..b or a..b..c..d)
            cpu:write(color,pack(0):rep(16))
            assert(command()==1)
            for y=0,3 do
                for x=0,3 do
                    local covered=y>=x and y<=x+2
                    assert((cpu:read(color+4*(y*4+x),4)~=pack(0))==covered)
                end
            end
        end
        cpu:write(src,flat(neg,one)..flat(neg,neg)..flat(one,neg)..flat(one,one))
        cpu:write(color,pack(0):rep(16))
        assert(command()==1)
        cpu:write(320,pack(half):rep(16))
        assert(command()==1 and cpu:read(color+4,4)==pack(0xff000040))
        cpu:write(28,pack(tex,2,2))
        cpu:write(src,quad)
        cpu:write(src+12,pack(0xff804020))
        cpu:write(src+60,pack(0xff804020))
        cpu:write(320,pack(two):rep(16))
        cpu:write(list+16,pack(12))
        cpu:write(tex,string.char(255,128,64,127))
        assert(command()==1 and cpu:read(320,64)==pack(two):rep(16))
        cpu:write(tex,string.char(255,128,64,255))
        assert(command()==1 and cpu:read(color,64)==rgba:rep(16))
        for _,bad in ipairs({{20,0},{20,32},{24,32},{24,color+63},{24,0},{24,cpu.size-63},{28,320},{list+16,32},
            {list+16,2},{list+4,320},{list,320},{32,2049},{36,0}}) do
            local old=cpu:read(bad[1],4)
            cpu:write(bad[1],pack(bad[2]))
            assert(command()==-2 and cpu:read(color,64)==rgba:rep(16))
            cpu:write(bad[1],old)
        end
        -- The two bounding boxes need 128000 samples but their inclusive
        -- scanlines fit in one command. A second face must remain pending.
        reset(2)
        cpu:write(8,pack(4096,320,200,0,16384,0,0,0))
        cpu:write(list+8,pack(0,0,8))
        cpu:write(16384,pack(two):rep(64000))
        assert(command()==1 and cpu:read(16384,4)==pack(one))
        -- The bounds of even one triangle can exceed the budget on a larger target.
        cpu:write(16,pack(240))
        cpu:write(44,pack(1))
        cpu:write(list+16,pack(10))
        cpu:write(src,flat(neg,one)..flat(neg,half)..flat(one,neg)..flat(one,0xbf000000))
        cpu:write(16384,pack(two):rep(76800))
        assert(command()==1 and cpu:read(16384,8)==pack(one,two))
        lab.record("D2 Graphics","проекция четырёхугольников, частичный пакет, цвет и глубина RGBA")
    end
    cpu:write(color,bg)
    cpu:write(tex,"abcd")
    setup(4,1)
    cpu:write(24,pack(0))
    cpu:write(list,pack(0,0,4,4))
    local code,cost=command()
    assert(code==0 and cost==20 and cpu:read(color,16)=="aabbaabbccddccdd")
    cpu:write(list,pack(-1,-1,2,2))
    assert(command()==0 and cpu:read(color,4)=="dabb")
    cpu:write(28,pack(color))
    assert(command()==-2)
    cpu:write(28,pack(tex))
    cpu:write(44,pack(2))
    cpu:write(list,pack(0,0,4,4,0,0,0,1))
    assert(command()==-2 and cpu:read(color,4)=="dabb")
    setup(1,0,4,1)
    cpu:write(48,pack(0,quarter,0,0,0,0,quarter,0,0))
    cpu:write(list,pack(0,0,4,list+16,0,1,4,0))
    assert(command()==0 and cpu:read(color,8)=="abcdabcd" and cpu:read(depth,16)==("\0\32"):rep(8))
    cpu:write(20,pack(0))
    cpu:write(72,pack(half))
    assert(command()==0 and cpu:read(depth,16)==("\0\64"):rep(8))
    cpu:write(20,pack(color))
    cpu:write(72,pack(0x7fc00000))
    assert(command()==-2)
    cpu:write(72,pack(quarter))
    cpu:write(color,bg)
    cpu:write(list+28,pack(list))
    assert(command()==-2 and cpu:read(color,16)==bg)
    for _,bad in ipairs({pack(-1,0,1,0),pack(0,4,1,0),pack(0,0,5,0),pack(0,0,1,cpu.size-15)}) do
        cpu:write(list+16,bad)
        assert(command()==-2 and cpu:read(color,16)==bg)
    end
    -- Eight-pixel boundaries and a short tail in both directions.
    local strip="abcdefghijklmnopq"
    cpu:write(tex,strip)
    for _,back in ipairs({false,true}) do
        local expected=back and strip:reverse() or strip
        cpu:write(0,pack(96,1,1,17,1,color,0,tex,17,1,list,0,
            0,back and 0xbe800000 or quarter,0,0,0,0,quarter,0,0,back and 16*65536 or 0,0,0))
        for _,n in ipairs({1,7,8,9,15,16,17}) do
            cpu:write(color,("."):rep(18))
            cpu:write(list,pack(0,0,n,0))
            local rc,work=command()
            assert(rc==0 and work==8+n and cpu:read(color,n+1)==expected:sub(1,n)..".")
        end
    end
    cpu:write(tex,"abcd")
    setup(2,2)
    cpu:write(depth,("\0"):rep(32))
    local function quad(z)
        local a,b,c,d=pack(0,0,0,0,z),pack(4,0,two,0,z),pack(4,4,two,two,z),pack(0,4,0,two,z)
        return a..b..c..a..d..c
    end
    cpu:write(list,quad(half))
    assert(command()==0 and cpu:read(color,16)=="aabbaabbccddccdd")
    cpu:write(tex,"ABCD")
    cpu:write(list,quad(quarter))
    assert(command()==0 and cpu:read(color,16)=="aabbaabbccddccdd")
    cpu:write(list,quad(one))
    cpu:write(list+116,pack(0x7f800000))
    assert(command()==-2 and cpu:read(color,16)=="aabbaabbccddccdd")
    cpu:write(list,quad(one))
    assert(command()==0 and cpu:read(color,16)=="AABBAABBCCDDCCDD")
    -- Opaque scanlines use signed depth, accept ties and saturate 1.0.
    assert(cpu:read(depth,32)==("\255\127"):rep(16))
    cpu:write(depth,"\255\255\0\64\1\64")
    cpu:write(list,quad(half))
    cpu:write(tex,"abcd")
    assert(command()==0 and cpu:read(color,4)=="aaBB")
    assert(cpu:read(depth,8)=="\0\64\0\64\1\64\255\127")
    cpu:write(tex,"ABCD")
    -- Opposite directions, full overlap and perspective skew.
    cpu:write(44,pack(1))
    cpu:write(depth,("\0"):rep(32))
    cpu:write(list,pack(0,0,0,0,quarter,4,0,two,0,one,0,4,0,two,quarter))
    assert(command()==0 and cpu:read(color,2)=="AB")
    setup(32,1)
    cpu:write(depth,("\0"):rep(32))
    cpu:write(92,pack(16384))
    cpu:write(16384+256+65,"k")
    local tri=pack(0,0,0,0,256,0x40000000,4,0,0,0,256,0x40000000,0,4,0,0,256,0x40000000)
    cpu:write(list,tri)
    assert(command()==0 and cpu:read(color,4)=="kkkk")
    cpu:write(92,pack(cpu.size-16383))
    assert(command()==-2)
    do
        -- Half-opacity red over blue rounds to RGB (128, 0, 127).
        local params,palette,lookup,mask=800,1024,32768,2048
        local function settings(op,alpha)
            setup(256+op,op==2 and 2 or 1)
            cpu:write(84,pack(params))
            cpu:write(params,pack(palette,lookup,mask,alpha))
        end
        cpu:write(palette+3*65,"\255\0\0")
        cpu:write(palette+3*46,"\0\0\255")
        cpu:write(lookup+16*1024+15,"p")
        cpu:write(lookup+8*1024+23,"q")
        cpu:write(tex,"AAAA")
        cpu:write(mask,"\0\128\255\128")
        cpu:write(list,quad(half))
        cpu:write(color,bg)
        cpu:write(depth,("\0"):rep(32))
        settings(2,255)
        assert(command()==0 and cpu:read(color,16)=="..pp..ppAAppAApp")
        assert(cpu:read(depth,32)==("\0"):rep(16)..("\0\64\0\64\0\0\0\0"):rep(2))
        cpu:write(list,quad(quarter))
        cpu:write(color,bg)
        cpu:write(mask,("\128"):rep(4))
        assert(command()==0 and cpu:read(color,16)=="pppppppp..pp..pp")
        settings(4,128)
        cpu:write(24,pack(0))
        cpu:write(list,pack(0,0,4,4))
        cpu:write(color,bg)
        assert(command()==0 and cpu:read(color,16)==("q"):rep(16))
        settings(32,128)
        cpu:write(92,pack(16384))
        cpu:write(palette+3*107,"\255\0\0")
        cpu:write(params+8,pack(0))
        cpu:write(color,bg)
        cpu:write(list,tri)
        assert(command()==0 and cpu:read(color,4)=="pppp")
        cpu:write(color,bg)
        for _,bad in ipairs({pack(palette,lookup,color,128),pack(palette,cpu.size-32767,0,128),
                            pack(depth,lookup,0,128),pack(palette,lookup,mask,256)}) do
            cpu:write(params,bad)
            assert(command()==-2 and cpu:read(color,16)==bg)
        end
        cpu:write(84,pack(cpu.size-15))
        assert(command()==-2)
    end
    lab.record("D2 Graphics","масштаб, отрезки, два режима треугольников, альфа, Z и проверки адресов")

    local points,normals,dst=800,952,1100
    local minus=0xbf800000
    setup(64,2)
    cpu:write(list,pack(points,1,dst,32,normals,1,one,0,0,0,0,one,0,0,0,0,one,0,
        two,two,0,0,one,minus,300))
    cpu:write(normals,pack(0,0,one))
    cpu:write(points,"\2\2\2\0\4\0\2\0")
    cpu:write(dst+8,"uv_value")
    assert(command()==0 and cpu:read(dst,24)==pack(3,3).."uv_value"..pack(299,0x40000000))
    assert(cpu:read(dst+32,8)==pack(4,2))
    cpu:write(points,"\0\0\2\0\4\0\2\1")
    assert(command()==-2 and cpu:read(dst,8)==pack(3,3))
    cpu:write(list+4,pack(2,dst,32,0,0))
    cpu:write(points,pack(minus,minus,two,two,0,0x7fc00000))
    assert(command()==-2 and cpu:read(dst,8)==pack(3,3))
    cpu:write(points+20,pack(two))
    assert(command()==0 and cpu:read(dst,24)==pack(1,1).."uv_value"..pack(300,0x40000000))
    cpu:write(list+8,pack(cpu.size-55))
    assert(command()==-2)
    local lut=16384
    for i=0,8 do cpu:write(lut+256*i,string.char(48+i):rep(256)) end
    setup(128,2)
    cpu:write(24,pack(0))
    cpu:write(84,pack(-2,2,lut))
    cpu:write(list,pack(0,512,1024,512,1024,1536,1024,1536,2048))
    assert(command()==0 and cpu:read(color,16)=="1234234534564567")
    cpu:write(list+32,pack(16384))
    assert(command()==-2 and cpu:read(color,16)=="1234234534564567")
    cpu:write(12,pack(128,128,48000,0,1024,16,16,list,16))
    cpu:write(84,pack(-16,16))
    cpu:write(list,pack(256):rep(81))
    cpu:write(1024,("x"):rep(256))
    local result,work=command()
    assert(result==0 and work==16384+81 and cpu:read(48000,16384)==("1"):rep(16384))
    lab.record("Модели и свет","матрица, нормали, сохранение UV, сетка света и запись частями")

    -- A square at z=1 projected onto the center of the screen.
    local vertices,pairs,faces,edges,out,indices,plane=800,920,960,1024,1200,1280,1312
    local neg=0xbf800000
    cpu:write(vertices,pack(neg,one,one,one,one,one,one,neg,one,neg,neg,one))
    cpu:write(pairs,pack(65536,131073,196610,3))
    cpu:write(indices,pack(0,1,2,3))
    cpu:write(plane,pack(0,0,one,one))
    cpu:write(faces,pack(indices,4,0,plane))
    setup(16,0)
    cpu:write(list,pack(vertices,4,pairs,4,4,faces,1,edges,8,out,0,0,4,4,
        0,0,0,one,0,0,0,one,0,0,0,one,two,two,one,one,half)..("\0"):rep(64))
    assert(command()==2 and cpu:read(out,4)==pack(one))
    assert(cpu:read(edges,40)==pack(2097151,0,1,2,131072,4194303,0,1,2,2))
    cpu:write(indices,pack(-2147483648))
    assert(command()==-2)
    cpu:write(indices,pack(0))
    cpu:write(list+32,pack(1))
    assert(command()==-2)
    setup(8,0)
    local layers,spans=1536,1664
    cpu:write(list,pack(edges,2,layers,3,spans,10,0,0,4,4))
    cpu:write(layers,("\0"):rep(72))
    assert(command()==8)
    assert(cpu:read(layers+68,4)==pack(spans+5*16))
    assert(cpu:read(spans+5*16,16)==pack(1,2,2,spans+2*16))
    cpu:write(list+20,pack(7))
    cpu:write(spans,"test")
    assert(command()==-2 and cpu:read(spans,4)=="test")
    cpu:write(list+20,pack(10))
    cpu:write(edges+16,pack(65536))
    assert(command()==-2)
    lab.record("Проекция","индексированная грань, порядок отрезков и отказ до первой записи")

    -- Reorder 600 edges on one scanline. The sort must yield without exposing partial spans.
    setup(8,0)
    local crossing={}
    for i=1,600 do crossing[i]=pack(i,-2*i,0,1,0) end
    cpu:write(2048,table.concat(crossing))
    cpu:write(list,pack(2048,600,layers,3,spans,10,0,0,4,2))
    start()
    assert(pc.rasterJob and pc.videoCost<=8192 and cpu.status=="wait")
    local peer=pool:acquire("peer")
    pool:setBackground("3d",true)
    pool:setBackground("peer",true)
    pool:tick(function() return 0 end,1,65536)
    assert(pc.rasterJob and peer.cpu.steps>0 and not peer.rasterScratch)
    pool:setBackground("3d",false)
    pool:remove("peer")
    local parts=0
    while pc.rasterJob or pc.videoCost do
        local state,used=pc:run(32768)
        assert(state=="budget" and used>0 and used<=8192 and parts<50)
        parts=parts+1
    end
    assert(cpu.stack[1].r[2]==-2 and cpu:read(spans,4)=="test")
    lab.record("Очередь 3D","второй ПК выполняется во время сортировки, число частей",parts)

    -- Suspend between chunks of one instruction. Charge the remaining work exactly once.
    setup(32,33)
    cpu:write(92,pack(16384))
    cpu:write(list,tri:rep(33))
    start()
    assert(pc.rasterJob and cpu.status=="wait")
    local data=H.save(pc,pool)
    assert(not pc.rasterJob and pc.videoCost and cpu.status=="budget")
    local other,destination=new("d2_video")
    H.restore(data,other,destination,vm.loader)
    assert(pc.videoCost==other.videoCost and other.cpu:read(color,16)==cpu:read(color,16))
    while other.videoCost do assert(other:run(3)=="budget") end
    assert(other.cpu.stack[1].pc==2 and other.cpu.stack[1].r[2]==0 and not other.rasterJob)
    assert(other:run(2)=="budget" and other.rasterJob)
    lab.hardware.replace(other,5)
    assert(not other.rasterJob and not other.rasterScratch and not other.hardware.raster)
    assert(other.cpu.status=="budget" and other.cpu.stack[1].r[2]==-1)
    destination:clear()
    pool:clear()
    lab.record("Запрос 3D","снимок, остаток бюджета и снятие карты в середине команды")
end
