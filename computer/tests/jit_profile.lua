-- Only tune LuaJIT in an isolated test process.
jit.opt.start("sizemcode=8192","maxmcode=8192","maxtrace=8000")
