describe("Download", function()
    local Download, sha2, lfs, json
    local root, src
    local function read(path) local f = assert(io.open(path, "rb")) local s = f:read("*a") f:close() return s end
    local function write(path, s) local f = assert(io.open(path, "wb")) f:write(s) f:close() end
    local function gz(path, content) write(path .. ".plain", content)
        assert(os.execute("gzip -9nc '" .. path .. ".plain' > '" .. path .. "'") == 0) os.remove(path .. ".plain") end

    local model_content = string.rep("model-bytes ", 5000)
    local entry

    setup(function()
        Download = require("ondevicetranslate_download")
        sha2 = require("ffi/sha2")
        lfs = require("libs/libkoreader-lfs")
        json = require("json")
    end)

    before_each(function()
        root = os.tmpname() os.remove(root) assert(lfs.mkdir(root))
        src = os.tmpname() os.remove(src) assert(lfs.mkdir(src))
        gz(src .. "/model.enuk.intgemm.alphas.bin.gz", model_content)
        gz(src .. "/vocab.enuk.spm.gz", "vocab")
        gz(src .. "/lex.50.50.enuk.s2t.bin.gz", "lex")
        entry = {
            pair = "en-uk", src = "en", tgt = "uk", preview = true, size = #model_content,
            files = {
                model = { url = "https://x/a/model.enuk.intgemm.alphas.bin.gz", sha256 = sha2.sha256(model_content),
                          size = #model_content },
                vocab = { url = "https://x/a/vocab.enuk.spm.gz" },
                shortlist = { url = "https://x/a/lex.50.50.enuk.s2t.bin.gz" },
            },
        }
    end)
    after_each(function() os.execute("rm -rf '" .. root .. "' '" .. src .. "'") end)

    local function fakeFetch(fail_on)
        local calls = 0
        return function(url, dst)
            calls = calls + 1
            if fail_on and calls == fail_on then return nil, "network down" end
            write(dst, read(src .. "/" .. url:match("[^/]+$")))
            return true
        end, function() return calls end
    end
    local function opts(fetch, free)
        return { fetch = fetch, free_bytes = function() return free or 1e12 end, json_encode = json.encode }
    end

    describe("gunzip", function()
        it("inflates a gzip file", function()
            local out = root .. "/hello.txt"
            assert.is_true(Download.gunzip("/w/spec/fixtures/hello.txt.gz", out))
            assert.are.equal("hello offline\n", read(out))
        end)
        it("fails on a truncated stream", function()
            local cut = root .. "/cut.gz"
            write(cut, read("/w/spec/fixtures/hello.txt.gz"):sub(1, 10))
            local ok, err = Download.gunzip(cut, root .. "/out")
            assert.is_nil(ok)
            assert.is_string(err)
        end)
        it("fails when the output cannot be written", function()
            local ok, err = Download.gunzip("/w/spec/fixtures/hello.txt.gz", "/dev/full")
            assert.is_nil(ok)
            assert.is_string(err)
        end)
        it("inflates a multi-chunk file", function()
            local big = string.rep("0123456789abcdef", 20000)
            gz(root .. "/big.gz", big)
            assert.is_true(Download.gunzip(root .. "/big.gz", root .. "/big"))
            assert.are.equal(big, read(root .. "/big"))
        end)
    end)

    it("hashes a file", function()
        write(root .. "/f", "hello offline\n")
        assert.are.equal(sha2.sha256("hello offline\n"), Download.sha256File(root .. "/f"))
    end)

    describe("install", function()
        it("installs a verified pair atomically", function()
            local fetch = (fakeFetch())
            assert.is_true(Download.install(entry, root, opts(fetch)))
            local dir = root .. "/en-uk"
            assert.are.equal(model_content, read(dir .. "/model.enuk.intgemm.alphas.bin"))
            assert.are.equal("vocab", read(dir .. "/vocab.enuk.spm"))
            assert.are.equal("lex", read(dir .. "/lex.50.50.enuk.s2t.bin"))
            assert.are.equal("en-uk", json.decode(read(dir .. "/manifest.json")).pair)
            assert.is_nil(lfs.attributes(root .. "/en-uk.partial"))
            assert.is_nil(lfs.attributes(dir .. "/vocab.enuk.spm.gz"))
        end)
        it("rejects a checksum mismatch and cleans up", function()
            entry.files.model.sha256 = string.rep("0", 64)
            local ok, err = Download.install(entry, root, opts((fakeFetch())))
            assert.is_nil(ok)
            assert.matches("checksum", err)
            assert.is_nil(lfs.attributes(root .. "/en-uk"))
            assert.is_nil(lfs.attributes(root .. "/en-uk.partial"))
        end)
        it("cleans up when a fetch fails", function()
            local ok, err = Download.install(entry, root, opts((fakeFetch(2))))
            assert.is_nil(ok)
            assert.matches("network down", err)
            assert.is_nil(lfs.attributes(root .. "/en-uk"))
            assert.is_nil(lfs.attributes(root .. "/en-uk.partial"))
        end)
        it("refuses without enough free space before fetching", function()
            local fetch, calls = fakeFetch()
            local ok, err = Download.install(entry, root, opts(fetch, 1000))
            assert.is_nil(ok)
            assert.matches("space", err)
            assert.are.equal(0, calls())
        end)
        it("rejects an empty vocabulary and cleans up", function()
            gz(src .. "/vocab.enuk.spm.gz", "")
            local ok, err = Download.install(entry, root, opts((fakeFetch())))
            assert.is_nil(ok)
            assert.matches("vocab", err)
            assert.is_nil(lfs.attributes(root .. "/en-uk"))
            assert.is_nil(lfs.attributes(root .. "/en-uk.partial"))
        end)
        it("installs when free space is unknown", function()
            local o = opts((fakeFetch()))
            o.free_bytes = function() return nil end
            assert.is_true(Download.install(entry, root, o))
        end)
        it("replaces a stale partial directory", function()
            assert(lfs.mkdir(root .. "/en-uk.partial"))
            write(root .. "/en-uk.partial/junk", "x")
            assert.is_true(Download.install(entry, root, opts((fakeFetch()))))
            assert.is_nil(lfs.attributes(root .. "/en-uk/junk"))
        end)
        it("keeps an existing install when the update fails", function()
            assert.is_true(Download.install(entry, root, opts((fakeFetch()))))
            entry.files.model.sha256 = string.rep("0", 64)
            assert.is_nil(Download.install(entry, root, opts((fakeFetch()))))
            assert.are.equal(model_content, read(root .. "/en-uk/model.enuk.intgemm.alphas.bin"))
        end)
    end)

    describe("spaceToReplace", function()
        local MB = 1000000
        it("needs room for the first download while the old model is still there", function()
            -- 2.5 x the model while it downloads and unpacks, as Download.install asks for
            assert.are.equal(50 * MB, Download.spaceToReplace({ { size = 20 * MB, old_bytes = 30 * MB } }))
        end)
        it("adds up what each larger model keeps after replacing the old one", function()
            -- after the first: 30 MB x 1.25 replaces 20 MB, 17.5 MB more; the second then needs 75 MB on top
            assert.are.equal(92.5 * MB, Download.spaceToReplace({
                { size = 30 * MB, old_bytes = 20 * MB },
                { size = 30 * MB, old_bytes = 20 * MB },
            }))
        end)
        it("is nothing for an empty list", function()
            assert.are.equal(0, Download.spaceToReplace({}))
        end)
    end)

    describe("freeBytes", function()
        local saved
        before_each(function() saved = package.loaded["ffi/util"] end)
        after_each(function() package.loaded["ffi/util"] = saved end)
        it("uses the free value from KOReader releases whose df returns two values", function()
            package.loaded["ffi/util"] = { df = function() return 1000, 600 end }
            assert.are.equal(600, Download.freeBytes("/x"))
        end)
        it("prefers the available value when df returns three", function()
            package.loaded["ffi/util"] = { df = function() return 1000, 600, 500 end }
            assert.are.equal(500, Download.freeBytes("/x"))
        end)
        it("is nil when df is missing or fails", function()
            package.loaded["ffi/util"] = {}
            assert.is_nil(Download.freeBytes("/x"))
            package.loaded["ffi/util"] = { df = function() return nil, "statvfs is not available" end }
            assert.is_nil(Download.freeBytes("/x"))
        end)
    end)
end)
