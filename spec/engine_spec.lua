describe("Engine", function()
    local Engine, ffi, C
    local log
    local FAKE = "/w/spec/fixtures/fake-server.sh"

    local function now()
        local ts = ffi.new("struct timespec")
        C.clock_gettime(C.CLOCK_MONOTONIC, ts)
        return tonumber(ts.tv_sec) + tonumber(ts.tv_nsec) / 1e9
    end
    -- Minimal stand-in for UIManager's scheduleIn/unschedule.
    local function newScheduler()
        local s = { tasks = {} }
        function s.scheduleIn(sec, fn) table.insert(s.tasks, { at = now() + sec, fn = fn }) end
        function s.unschedule(fn)
            for i = #s.tasks, 1, -1 do if s.tasks[i].fn == fn then table.remove(s.tasks, i) end end
        end
        function s.run(cond, max_sec)
            local deadline = now() + (max_sec or 10)
            while now() < deadline do
                if cond and cond() then return true end
                local t = now()
                for i = #s.tasks, 1, -1 do
                    local task = s.tasks[i]
                    if task and task.at <= t then table.remove(s.tasks, i) task.fn() end
                end
                C.usleep(10000)
            end
            return cond and cond() or false
        end
        return s
    end
    local function spec(mode, key) return { key = key or mode, models = { { dir = "/w", model = mode, vocab = "v", shortlist = "l" } } } end

    local sched, engine
    local function make(opts)
        opts = opts or {}
        opts.binary = opts.binary or FAKE
        opts.log_path = log
        opts.scheduler = sched
        return Engine.new(opts)
    end
    -- Runs one translation to completion; returns ok, result, number of on_done calls.
    local function run(e, s, text, max_sec)
        local calls, ok, result = 0, nil, nil
        e:translate(s, text, function(o, r) calls = calls + 1 ok, result = o, r end)
        sched.run(function() return calls > 0 end, max_sec or 10)
        sched.run(nil, 0.2) -- give a duplicate callback the chance to show up
        return ok, result, calls
    end

    setup(function()
        ffi = require("ffi")
        require("ffi/posix_h")
        C = ffi.C
        Engine = require("ondevicetranslate_engine")
    end)
    before_each(function()
        log = os.tmpname()
        sched = newScheduler()
    end)
    after_each(function()
        if engine then engine:stop() engine = nil end
        os.remove(log)
    end)

    it("builds arguments, with a pivot", function()
        assert.are.same({ "--server", "--root", "/m/en-uk", "--model", "m.bin", "--vocabulary", "v.spm", "--shortlist", "l.bin" },
            Engine.buildArgs({ key = "k", models = { { dir = "/m/en-uk", model = "m.bin", vocab = "v.spm", shortlist = "l.bin" } } }))
        local args = Engine.buildArgs({ key = "k", models = {
            { dir = "/m/ru-en", model = "a", vocab = "b", shortlist = "c" },
            { dir = "/m/en-uk", model = "d", vocab = "e", shortlist = "f" } } })
        assert.are.same({ "--follow-root", "/m/en-uk", "--follow-model", "d", "--follow-vocabulary", "e",
            "--follow-shortlist", "f" }, { unpack(args, 10) })
    end)

    it("reports the key of the running engine", function()
        engine = make()
        assert.is_nil(engine:runningKey())
        run(engine, spec("ok", "en-uk"), "Hello")
        assert.are.equal("en-uk", engine:runningKey())
        engine:stop()
        assert.is_nil(engine:runningKey())
    end)

    it("reports the resident memory of the running engine", function()
        engine = make()
        assert.is_nil(engine:rss())
        run(engine, spec("ok", "en-uk"), "Hello")
        assert.is_true(engine:rss() > 0)
        engine:stop()
        assert.is_nil(engine:rss())
    end)

    it("falls back to Linux values for constants missing from old KOReader headers", function()
        assert.are.equal(42, Engine.const("OT_NOT_A_REAL_CONSTANT", 42))
        assert.are.equal(2048, Engine.const("O_NONBLOCK", 0))
    end)

    it("computes the request timeout from the text length", function()
        assert.are.equal(22, Engine.requestTimeout("x"))
        assert.are.equal(22, Engine.requestTimeout(string.rep("x", 100)))
        assert.are.equal(24, Engine.requestTimeout(string.rep("x", 101)))
    end)

    it("translates sequentially with one process", function()
        engine = make()
        local ok, r = run(engine, spec("ok"), "Hello")
        assert.is_true(ok)
        assert.are.equal("Hello", r)
        local pid = engine:pid()
        ok, r = run(engine, spec("ok"), "World")
        assert.is_true(ok)
        assert.are.equal("World", r)
        assert.are.equal(pid, engine:pid())
    end)

    it("restarts when the language pair changes", function()
        engine = make()
        run(engine, spec("ok", "a"), "x")
        local pid = engine:pid()
        run(engine, spec("ok", "b"), "x")
        assert.are_not.equal(pid, engine:pid())
    end)

    it("round-trips newlines and long text", function()
        engine = make()
        local ok, r = run(engine, spec("ok"), "line one\nline two \\n")
        assert.is_true(ok)
        assert.are.equal("line one\nline two \\n", r)
        local long = string.rep("abcdefghij", 500)
        ok, r = run(engine, spec("ok"), long)
        assert.is_true(ok)
        assert.are.equal(long, r)
    end)

    it("reports a load error from the engine", function()
        engine = make()
        local ok, r, calls = run(engine, spec("err"), "x")
        assert.is_false(ok)
        assert.matches("bad model", r)
        assert.are.equal(1, calls)
    end)

    it("reports a crash with the log tail and recovers", function()
        engine = make()
        local ok, r, calls = run(engine, spec("die"), "x")
        assert.is_false(ok)
        assert.matches("shortlist corrupt", r)
        assert.are.equal(1, calls)
        assert.is_false(engine:isRunning())
        ok, r = run(engine, spec("ok"), "back")
        assert.is_true(ok)
        assert.are.equal("back", r)
    end)

    it("restarts quietly when the engine died while idle", function()
        engine = make()
        local ok = run(engine, spec("ok"), "Hello")
        assert.is_true(ok)
        local old = engine:pid()
        C.kill(old, 9)
        C.usleep(200000)
        local ok2, r2 = run(engine, spec("ok"), "Again")
        assert.is_true(ok2)
        assert.are.equal("Again", r2)
        assert.are_not.equal(old, engine:pid())
    end)

    it("shows only the current engine run in an error, without [warn] lines", function()
        engine = make()
        run(engine, spec("die"), "x") -- leaves "fatal: shortlist corrupt" in the log
        local ok, r = run(engine, spec("warnerr"), "y")
        assert.is_false(ok)
        assert.matches("bad vocabulary", r)
        assert.is_nil(r:find("shortlist corrupt", 1, true))
        assert.is_nil(r:find("[warn]", 1, true))
    end)

    it("times out a hung request and kills the process", function()
        engine = make({ request_timeout = function() return 1 end })
        local ok, r, calls = run(engine, spec("hang"), "x", 5)
        assert.is_false(ok)
        assert.are.equal("timeout", r)
        assert.are.equal(1, calls)
        assert.is_false(engine:isRunning())
    end)

    it("times out a slow start", function()
        engine = make({ startup_timeout = 1 })
        local ok, r = run(engine, spec("slow"), "x", 5)
        assert.is_false(ok)
        assert.are.equal("timeout", r)
        assert.is_false(engine:isRunning())
    end)

    it("cancels exactly once", function()
        engine = make()
        local calls, result = 0, nil
        local handle = engine:translate(spec("hang"), "x", function(_, r) calls = calls + 1 result = r end)
        sched.run(nil, 0.5)
        handle:cancel()
        handle:cancel()
        sched.run(nil, 0.3)
        assert.are.equal(1, calls)
        assert.are.equal("cancelled", result)
        assert.is_false(engine:isRunning())
    end)

    it("rejects empty text without starting the engine", function()
        engine = make()
        local ok, r = run(engine, spec("ok"), "  \n ")
        assert.is_false(ok)
        assert.are.equal("empty", r)
        assert.is_nil(engine:pid())
    end)

    it("reports a missing binary", function()
        engine = make({ binary = "/w/spec/fixtures/does-not-exist" })
        local ok, r = run(engine, spec("ok"), "x")
        assert.is_false(ok)
        assert.matches("127", r)
    end)

    it("cancels the pending request on stop", function()
        engine = make()
        local calls, result = 0, nil
        engine:translate(spec("hang"), "x", function(_, r) calls = calls + 1 result = r end)
        sched.run(nil, 0.5)
        engine:stop()
        sched.run(nil, 0.3)
        assert.are.equal(1, calls)
        assert.are.equal("cancelled", result)
    end)

    it("stops after the idle timeout", function()
        engine = make({ idle_timeout = 1 })
        run(engine, spec("ok"), "x")
        assert.is_true(engine:isRunning())
        sched.run(function() return not engine:isRunning() end, 3)
        assert.is_false(engine:isRunning())
    end)

    it("supersedes a pending request with a new one", function()
        engine = make()
        local first
        engine:translate(spec("hang"), "x", function(_, r) first = r end)
        sched.run(nil, 0.3)
        local ok, r = run(engine, spec("ok"), "second")
        assert.are.equal("cancelled", first)
        assert.is_true(ok)
        assert.are.equal("second", r)
    end)

    it("translates with the real engine #real", function()
        local lfs = require("libs/libkoreader-lfs")
        if not lfs.attributes("/w/.models/en-uk") then pending("no /w/.models/en-uk") return end
        engine = make({ binary = "/w/ondevicetranslate.koplugin/bin/arm64/slimt-server" })
        local s = { key = "en-uk", models = { { dir = "/w/.models/en-uk", model = "model.enuk.intgemm.alphas.bin",
            vocab = "vocab.enuk.spm", shortlist = "lex.50.50.enuk.s2t.bin" } } }
        local ok, r = run(engine, s, "Hello world.", 30)
        assert.is_true(ok)
        assert.matches("[\208\209]", r) -- Cyrillic lead bytes
    end)
end)
