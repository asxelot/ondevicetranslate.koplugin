--[[--
Runs slimt-server as a background process and talks to it over two pipes.

One process serves one language direction (spec.key); changing it restarts
the process. Reading never blocks: a scheduler (UIManager in KOReader) calls
back every `poll_interval` seconds while a request is pending, so the UI
stays responsive and the request can be cancelled.
--]]
local bit = require("bit")
local ffi = require("ffi")
require("ffi/posix_h")
local Protocol = require("ondevicetranslate_protocol")
local logger = require("logger")
local _ = require("ondevicetranslate_gettext")

local C = ffi.C
local SIGKILL = 9

-- Older KOReader releases ship posix_h without some of these; declaring an
-- existing function again is an error, hence pcall.
for _i, decl in ipairs({
    "int execvp(const char *, char *const[]);",
    "pid_t waitpid(pid_t, int *, int);",
    "int kill(pid_t, int);",
    "int fcntl(int, int, ...);",
    "int usleep(unsigned int);",
}) do
    pcall(ffi.cdef, decl)
end

-- A dead engine must not take KOReader down with SIGPIPE on write.
-- (luasocket already ignores SIGPIPE in KOReader; this covers other hosts.)
pcall(ffi.cdef, "typedef void (*ot_sighandler_t)(int);")
if pcall(ffi.cdef, "ot_sighandler_t signal(int, ot_sighandler_t);") then
    pcall(function() C.signal(13, ffi.cast("ot_sighandler_t", 1)) end)
end

local Engine = {}
Engine.__index = Engine

--- A constant from KOReader's posix_h, or the Linux value if that header lacks it.
function Engine.const(name, linux_value)
    local ok, value = pcall(function() return C[name] end)
    if ok and value ~= nil then return tonumber(value) end
    return linux_value
end

local O_WRONLY = Engine.const("O_WRONLY", 1)
local O_CREAT = Engine.const("O_CREAT", 64)
local O_TRUNC = Engine.const("O_TRUNC", 512)
local O_NONBLOCK = Engine.const("O_NONBLOCK", 2048)
local F_GETFL = Engine.const("F_GETFL", 3)
local F_SETFL = Engine.const("F_SETFL", 4)
local WNOHANG = Engine.const("WNOHANG", 1)
local SIGTERM = Engine.const("SIGTERM", 15)
local CLOCK_MONOTONIC = Engine.const("CLOCK_MONOTONIC", 1)

local timespec = ffi.new("struct timespec")
local function monotonic()
    C.clock_gettime(CLOCK_MONOTONIC, timespec)
    return tonumber(timespec.tv_sec) + tonumber(timespec.tv_nsec) / 1e9
end

--- Seconds allowed for one request: 20 s plus 2 s per started 100 bytes.
function Engine.requestTimeout(text)
    return 20 + 2 * math.ceil(#text / 100)
end

function Engine.buildArgs(spec)
    local m = spec.models[1]
    local args = { "--server", "--root", m.dir, "--model", m.model, "--vocabulary", m.vocab, "--shortlist", m.shortlist }
    local f = spec.models[2]
    if f then
        for _i, v in ipairs({ "--follow-root", f.dir, "--follow-model", f.model, "--follow-vocabulary", f.vocab,
                             "--follow-shortlist", f.shortlist }) do
            table.insert(args, v)
        end
    end
    return args
end

--- Last `n` non-empty lines of the engine log, leaving out the engine's [warn] notices.
function Engine.logTail(path, n)
    local f = path and io.open(path, "rb")
    if not f then return "" end
    local lines = {}
    for line in f:lines() do
        if line:match("%S") and not line:match("^%[warn%]") then
            table.insert(lines, line)
            if #lines > n then table.remove(lines, 1) end
        end
    end
    f:close()
    return table.concat(lines, "\n")
end

function Engine.new(opts)
    local self = setmetatable({
        binary = opts.binary,
        log_path = opts.log_path,
        scheduler = opts.scheduler,
        poll_interval = opts.poll_interval or 0.05,
        startup_timeout = opts.startup_timeout or 30,
        idle_timeout = opts.idle_timeout or 300,
        request_timeout = opts.request_timeout or Engine.requestTimeout,
        now = opts.now or monotonic,
        proc = nil,
        pending = nil,
    }, Engine)
    self._tick = function() self:_poll() end
    self._idle = function() self:stop() end
    return self
end

local function cstring(s)
    local buf = ffi.new("char[?]", #s + 1)
    ffi.copy(buf, s)
    return buf
end

function Engine:_spawn(spec)
    local args = Engine.buildArgs(spec)
    local to_child, from_child = ffi.new("int[2]"), ffi.new("int[2]")
    if C.pipe(to_child) ~= 0 then return nil, "pipe() failed" end
    if C.pipe(from_child) ~= 0 then
        C.close(to_child[0]) C.close(to_child[1])
        return nil, "pipe() failed"
    end
    -- Everything the child needs is prepared before fork().
    local keep = { cstring(self.binary) }
    local argv = ffi.new("char *[?]", #args + 2)
    argv[0] = keep[1]
    for i, a in ipairs(args) do
        keep[i + 1] = cstring(a)
        argv[i] = keep[i + 1]
    end
    argv[#args + 1] = nil
    local log_fd = -1
    if self.log_path then
        -- One log per run, so an error shows this run's messages only.
        log_fd = C.open(self.log_path, bit.bor(O_WRONLY, O_CREAT, O_TRUNC), ffi.cast("int", 420))
    end
    -- Resolve every C function the child calls before forking, so the child
    -- runs no symbol lookups; and never let a Lua error in the child unwind
    -- into a second copy of KOReader.
    local dup2, close, execvp, _exit = C.dup2, C.close, C.execvp, C._exit
    local rin, wout = to_child[0], from_child[1]

    local pid = C.fork()
    if pid == 0 then
        pcall(function()
            dup2(rin, 0)
            dup2(wout, 1)
            if log_fd >= 0 then dup2(log_fd, 2) end
            for fd = 3, 1023 do close(fd) end
            execvp(argv[0], argv)
        end)
        _exit(127)
        os.exit(127)
    end
    C.close(to_child[0])
    C.close(from_child[1])
    if log_fd >= 0 then C.close(log_fd) end
    if pid < 0 then
        C.close(to_child[1]) C.close(from_child[0])
        return nil, "fork() failed"
    end
    local flags = C.fcntl(from_child[0], F_GETFL)
    C.fcntl(from_child[0], F_SETFL, ffi.cast("int", bit.bor(flags, O_NONBLOCK)))
    logger.dbg("OnDeviceTranslate: started engine pid", pid, "for", spec.key)
    return {
        pid = pid, wfd = to_child[1], rfd = from_child[0], key = spec.key,
        buf = "", ready = false, started = self.now(),
    }
end

-- Reaps the child; returns its exit code (or "signal N"), killing it first if `force`.
local function reap(proc, force)
    if proc.exit_code ~= nil then return proc.exit_code end -- already reaped: never signal a reused pid
    local status = ffi.new("int[1]")
    local r = C.waitpid(proc.pid, status, WNOHANG)
    if r == 0 then
        if not force then return nil end
        C.kill(proc.pid, SIGKILL)
        r = C.waitpid(proc.pid, status, 0)
    end
    if r ~= proc.pid then return nil end
    local s = status[0]
    if bit.band(s, 0x7f) == 0 then
        proc.exit_code = bit.band(bit.rshift(s, 8), 0xff)
    else
        proc.exit_code = "signal " .. bit.band(s, 0x7f)
    end
    return proc.exit_code
end

function Engine:_closeProc(force)
    local proc = self.proc
    if not proc then return nil end
    self.proc = nil
    C.close(proc.wfd)
    C.close(proc.rfd)
    if force then C.kill(proc.pid, SIGTERM) end
    local code = reap(proc, false)
    if code == nil and force then
        -- Give it a moment to exit cleanly, then kill.
        for _i = 1, 10 do
            C.usleep(100000)
            code = reap(proc, false)
            if code ~= nil then break end
        end
    end
    if code == nil then code = reap(proc, true) end
    return code
end

function Engine:_finish(ok, result)
    local p = self.pending
    if not p then return end
    self.pending = nil
    self.scheduler.unschedule(self._tick)
    if self.proc then
        self.scheduler.unschedule(self._idle)
        self.scheduler.scheduleIn(self.idle_timeout, self._idle)
    end
    p.on_done(ok, result)
end

function Engine:_fail(reason, force)
    local code = self:_closeProc(force)
    local msg = reason
    if reason ~= "timeout" and reason ~= "cancelled" then
        local tail = Engine.logTail(self.log_path, 5)
        if code ~= nil then msg = msg .. " (exit code " .. tostring(code) .. ")" end
        if tail ~= "" then msg = msg .. "\n" .. tail end
    end
    self:_finish(false, msg)
end

function Engine:_send()
    local p, proc = self.pending, self.proc
    local line = Protocol.escape(p.text) .. "\n"
    local buf = ffi.cast("const char *", line)
    local written = 0
    while written < #line do
        local n = C.write(proc.wfd, buf + written, #line - written)
        if n <= 0 then return false end
        written = written + n
    end
    p.sent = true
    p.deadline = self.now() + self.request_timeout(p.text)
    return true
end

function Engine:_readLines()
    local proc = self.proc
    local chunk = ffi.new("char[4096]")
    local eof
    while true do
        local n = C.read(proc.rfd, chunk, 4096)
        if n > 0 then
            proc.buf = proc.buf .. ffi.string(chunk, n)
        else
            eof = (n == 0)
            break
        end
    end
    local lines = {}
    while true do
        local nl = proc.buf:find("\n", 1, true)
        if not nl then break end
        table.insert(lines, proc.buf:sub(1, nl - 1))
        proc.buf = proc.buf:sub(nl + 1)
    end
    return lines, eof
end

function Engine:_poll()
    if not self.pending or not self.proc then return end
    local lines, eof = self:_readLines()
    for _i, line in ipairs(lines) do
        local kind, payload = Protocol.parseLine(line)
        if kind == "READY" then
            self.proc.ready = true
            if not self:_send() then return self:_fail(_("The translation engine stopped.")) end
        elseif kind == "OK" and self.pending.sent then
            return self:_finish(true, payload)
        elseif kind == "ERR" then
            if self.proc.ready then
                return self:_finish(false, payload)
            end
            return self:_fail(payload)
        end
    end
    if eof then
        return self:_fail(_("The translation engine stopped."))
    end
    local now = self.now()
    if not self.proc.ready and now - self.proc.started > self.startup_timeout then
        return self:_fail("timeout", true)
    end
    if self.pending.sent and now > self.pending.deadline then
        return self:_fail("timeout", true)
    end
    self.scheduler.scheduleIn(self.poll_interval, self._tick)
end

--[[--
Translates `text` with the models in `spec`; calls `on_done(ok, text_or_error)`
exactly once. Returns a handle with `:cancel()`.
--]]
function Engine:translate(spec, text, on_done)
    local done = false
    local function once(ok, result)
        if done then return end
        done = true
        on_done(ok, result)
    end
    local handle = {}
    if not text or not text:match("%S") then
        once(false, "empty")
        function handle.cancel() end
        return handle
    end
    if self.pending then
        self:_fail("cancelled", true)
    end
    self.scheduler.unschedule(self._idle)
    if self.proc and self.proc.key ~= spec.key then
        self:_closeProc(true)
    end
    -- An idle engine can be killed by the system (low memory); start a new one quietly.
    if self.proc and reap(self.proc, false) ~= nil then
        logger.info("OnDeviceTranslate: engine exited while idle (", self.proc.exit_code, "), restarting")
        self:_closeProc(false)
    end
    local request = { text = text, on_done = once, sent = false }
    self.pending = request
    function handle.cancel()
        if self.pending == request then
            self:_fail("cancelled", true)
        end
    end
    if not self.proc then
        local proc, err = self:_spawn(spec)
        if not proc then
            self:_finish(false, err)
            return handle
        end
        self.proc = proc
    elseif self.proc.ready then
        if not self:_send() then
            self:_fail(_("The translation engine stopped."))
            return handle
        end
    end
    self.scheduler.scheduleIn(self.poll_interval, self._tick)
    return handle
end

--- Stops the engine; a pending request gets `on_done(false, "cancelled")`.
function Engine:stop()
    self.scheduler.unschedule(self._idle)
    if self.pending then
        return self:_fail("cancelled", true)
    end
    self:_closeProc(true)
end

function Engine:isRunning()
    return self.proc ~= nil
end

--- The spec key the running engine serves, or nil.
function Engine:runningKey()
    return self.proc and self.proc.key
end

--- Resident memory of the running engine in bytes, or nil.
function Engine:rss()
    if not self.proc then return nil end
    local f = io.open("/proc/" .. tonumber(self.proc.pid) .. "/status", "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    local kb = data:match("VmRSS:%s+(%d+)")
    return kb and tonumber(kb) * 1024
end

function Engine:pid()
    return self.proc and self.proc.pid
end

return Engine
