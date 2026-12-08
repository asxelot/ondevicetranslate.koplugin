describe("Models", function()
    local Models, lfs
    local root
    local function write(path, bytes)
        local f = assert(io.open(path, "wb")) f:write(string.rep("x", bytes)) f:close()
    end
    local function mkpair(name, files)
        local dir = root .. "/" .. name
        assert(lfs.mkdir(dir))
        for fname, bytes in pairs(files) do write(dir .. "/" .. fname, bytes) end
        return dir
    end
    local complete = {
        ["model.enuk.intgemm.alphas.bin"] = 10,
        ["vocab.enuk.spm"] = 20,
        ["lex.50.50.enuk.s2t.bin"] = 30,
    }

    setup(function()
        Models = require("ondevicetranslate_models")
        lfs = require("libs/libkoreader-lfs")
    end)
    before_each(function()
        root = os.tmpname()
        os.remove(root)
        assert(lfs.mkdir(root))
    end)
    after_each(function() os.execute("rm -rf '" .. root .. "'") end)

    it("finds a complete pair with basenames, total size and model size", function()
        mkpair("en-uk", complete)
        local m = Models.scan(root)["en-uk"]
        assert.are.same({
            pair = "en-uk", dir = root .. "/en-uk", model = "model.enuk.intgemm.alphas.bin",
            vocab = "vocab.enuk.spm", shortlist = "lex.50.50.enuk.s2t.bin", bytes = 60, model_bytes = 10,
        }, m)
    end)
    it("skips .partial directories", function()
        mkpair("en-uk.partial", complete)
        assert.is_nil(Models.scan(root)["en-uk.partial"])
        assert.is_nil(next(Models.scan(root)))
    end)
    it("skips incomplete directories", function()
        mkpair("uk-en", { ["model.uken.intgemm.alphas.bin"] = 1, ["vocab.uken.spm"] = 1 })
        assert.is_nil(Models.scan(root)["uk-en"])
    end)
    it("ignores directories that are not language pairs", function()
        mkpair("notes", complete)
        assert.is_nil(next(Models.scan(root)))
    end)
    it("accepts manual copies without a manifest", function()
        mkpair("ru-en", { ["model.ruen.intgemm.alphas.bin"] = 1, ["vocab.ruen.spm"] = 1, ["lex.50.50.ruen.s2t.bin"] = 1 })
        assert.is_table(Models.scan(root)["ru-en"])
    end)
    it("returns an empty set for a missing directory", function()
        assert.are.same({}, Models.scan(root .. "/nope"))
    end)
    it("deletes a pair", function()
        mkpair("en-uk", complete)
        assert.is_true(Models.delete(root, "en-uk"))
        assert.is_nil(lfs.attributes(root .. "/en-uk"))
        local ok, err = Models.delete(root, "en-uk")
        assert.is_nil(ok)
        assert.is_string(err)
    end)
    it("refuses to delete something that is not a pair", function()
        local ok = Models.delete(root, "../etc")
        assert.is_nil(ok)
    end)
    it("removes leftover partial directories and nothing else", function()
        mkpair("en-uk", complete)
        mkpair("uk-en.partial", { junk = 5 })
        mkpair("ru-en.partial", {})
        mkpair("notes.partial", { keep = 1 })
        Models.removePartials(root)
        assert.is_nil(lfs.attributes(root .. "/uk-en.partial"))
        assert.is_nil(lfs.attributes(root .. "/ru-en.partial"))
        assert.is_table(lfs.attributes(root .. "/en-uk"))
        assert.is_table(lfs.attributes(root .. "/notes.partial"))
        Models.removePartials(root .. "/nope")
    end)
    it("names the partial directory", function()
        assert.are.equal(root .. "/en-uk.partial", Models.partialDir(root, "en-uk"))
    end)
end)
