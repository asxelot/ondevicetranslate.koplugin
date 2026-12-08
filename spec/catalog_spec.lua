describe("Catalog", function()
    local Catalog, json
    local fixture = "/w/spec/fixtures/registry.json"
    local snapshot = "/w/ondevicetranslate.koplugin/catalog-snapshot.json"
    local function read(path) local f = assert(io.open(path, "rb")) local s = f:read("*a") f:close() return s end
    local function write(path, s) local f = assert(io.open(path, "wb")) f:write(s) f:close() end

    setup(function()
        Catalog = require("ondevicetranslate_catalog")
        json = require("json")
    end)

    describe("parse", function()
        local catalog
        before_each(function() catalog = Catalog.parse(json.decode(read(fixture))) end)

        it("keeps the tiny en-uk model and marks it preview", function()
            local e = catalog.pairs["en-uk"]
            assert.are.equal("en", e.src)
            assert.are.equal("uk", e.tgt)
            assert.is_true(e.preview)
            assert.are.equal(17141051, e.size)
            assert.are.equal("https://storage.googleapis.com/moz-fx-translations-data--303e-prod-translations-data"
                .. "/models/en-uk/spring-2024_J4QWVDPJQdOGbUB0xfzj1Q/exported/model.enuk.intgemm.alphas.bin.gz",
                e.files.model.url)
            assert.are.equal("66d2bc90cf1079743afb8c71e95182007c884c8f8a511685c1d47edda4a3e8af", e.files.model.sha256)
            assert.matches("vocab%.enuk%.spm%.gz$", e.files.vocab.url)
            assert.matches("lex%.50%.50%.enuk%.s2t%.bin%.gz$", e.files.shortlist.url)
        end)
        it("treats Release and Release Desktop as released", function()
            assert.is_false(catalog.pairs["uk-en"].preview)
            assert.is_false(catalog.pairs["ru-en"].preview)
        end)
        it("prefers the tiny model when a pair has both", function()
            assert.are.equal("tiny", catalog.pairs["en-uk"].arch)
        end)
        it("prefers the larger base-memory model when asked, keeping pairs that have one size", function()
            local larger = Catalog.parse(json.decode(read(fixture)), { larger = true })
            assert.are.equal("base-memory", larger.pairs["en-uk"].arch)
            assert.are.equal(31561787, larger.pairs["en-uk"].size)
            assert.is_false(larger.pairs["en-uk"].preview)
            assert.are.equal("tiny", larger.pairs["uk-en"].arch)
            assert.are.equal("base-memory", larger.pairs["en-de"].arch)
        end)
        it("falls back to the base-memory model when a pair has no tiny one", function()
            local e = catalog.pairs["en-de"]
            assert.is_table(e)
            assert.are.equal("base-memory", e.arch)
            assert.is_false(e.preview)
            assert.matches("model%.ende%.intgemm%.alphas%.bin%.gz$", e.files.model.url)
        end)
        it("skips models with separate source and target vocabularies", function()
            local reg = json.decode(read(fixture))
            local f = reg.models["en-de"][1].files
            f.srcVocab, f.trgVocab, f.vocab = f.vocab, f.vocab, nil
            assert.is_nil(Catalog.parse(reg).pairs["en-de"])
        end)
        it("offers Norwegian once, as Bokmål, when both codes exist", function()
            local reg = json.decode(read(fixture))
            local function as(code, m)
                local c = json.decode(json.encode(m))
                c.sourceLanguage = code
                return { c }
            end
            reg.models["nb-en"] = as("nb", reg.models["ru-en"][1])
            reg.models["no-en"] = as("no", reg.models["ru-en"][1])
            reg.models["xx-en"] = as("xx", reg.models["ru-en"][1])
            local c = Catalog.parse(reg)
            assert.is_table(c.pairs["nb-en"])
            assert.is_nil(c.pairs["no-en"])
            reg.models["nb-en"] = nil
            assert.is_table(Catalog.parse(reg).pairs["no-en"]) -- kept when it is the only one
        end)
        it("skips other architectures", function()
            local reg = json.decode(read(fixture))
            reg.models["en-de"][1].architecture = "base"
            assert.is_nil(Catalog.parse(reg).pairs["en-de"])
        end)
        it("drops entries whose key is not the src-tgt pair", function()
            local reg = json.decode(read(fixture))
            reg.models["../../x"] = reg.models["en-uk"]
            reg.models["uk-ru"] = reg.models["en-uk"]
            local c = Catalog.parse(reg)
            assert.is_nil(c.pairs["../../x"])
            assert.is_nil(c.pairs["uk-ru"])
            assert.is_table(c.pairs["en-uk"])
        end)
        it("drops everything when the base URL is not https", function()
            local reg = json.decode(read(fixture))
            reg.baseUrl = "http://example.com"
            assert.is_nil(next(Catalog.parse(reg).pairs))
        end)
        it("parses the bundled snapshot into 111 pairs, Spanish included", function()
            local snap = Catalog.parse(json.decode(read(snapshot)))
            local n = 0
            for _ in pairs(snap.pairs) do n = n + 1 end
            assert.are.equal(111, n) -- no Norwegian duplicates; en-ja, en-ko, en-zh and zh_hant need two vocabularies
            assert.are.equal("base-memory", snap.pairs["es-en"].arch)
            assert.are.equal("tiny", snap.pairs["en-uk"].arch)
        end)
    end)

    describe("load/store", function()
        local cache
        before_each(function() cache = os.tmpname() os.remove(cache) end)
        after_each(function() os.remove(cache) end)

        it("falls back to the snapshot without a cache", function()
            local catalog, source = Catalog.load(cache, snapshot)
            assert.are.equal("snapshot", source)
            assert.is_table(catalog.pairs["en-uk"])
        end)
        it("falls back to the snapshot with a corrupt cache", function()
            write(cache, "{")
            local _, source = Catalog.load(cache, snapshot)
            assert.are.equal("snapshot", source)
        end)
        it("uses a valid cache", function()
            assert.is_true(Catalog.store(cache, read(fixture)))
            local catalog, source = Catalog.load(cache, snapshot)
            assert.are.equal("cache", source)
            assert.is_nil(catalog.pairs["en-ru"])
        end)
        it("passes the larger-model choice through", function()
            local catalog = Catalog.load(cache, snapshot, { larger = true })
            assert.are.equal("base-memory", catalog.pairs["en-uk"].arch)
            assert.is_true(Catalog.store(cache, read(fixture)))
            assert.are.equal("base-memory", Catalog.load(cache, snapshot, { larger = true }).pairs["en-uk"].arch)
        end)
        it("rejects invalid JSON and keeps the old cache", function()
            assert.is_true(Catalog.store(cache, read(fixture)))
            local ok, err = Catalog.store(cache, "not json")
            assert.is_nil(ok)
            assert.is_string(err)
            assert.are.equal(read(fixture), read(cache))
        end)
    end)

    describe("helpers", function()
        it("builds the available set and groups by source", function()
            local catalog = Catalog.parse(json.decode(read(fixture)))
            local available = Catalog.available(catalog)
            assert.is_true(available["en-uk"])
            assert.is_true(available["en-de"])
            assert.is_nil(available["en-ru"])
            local groups = Catalog.groupBySource(catalog)
            assert.are.same({ "en", "ru", "uk" }, { groups[1].src, groups[2].src, groups[3].src })
            assert.are.same({ "en-de", "en-uk" }, { groups[1].entries[1].pair, groups[1].entries[2].pair })
        end)
        it("lists installed pairs whose model differs from the catalog's, sorted", function()
            local catalog = Catalog.parse(json.decode(read(fixture)), { larger = true })
            local installed = {
                ["en-uk"] = { model_bytes = 17141051 }, -- tiny, catalog now offers base-memory
                ["uk-en"] = { model_bytes = 17141051 }, -- same model
                ["en-de"] = { model_bytes = 31561787 },
                ["ru-en"] = { model_bytes = 99 },
                ["xx-yy"] = { model_bytes = 1 }, -- copied by hand, not in the catalog
            }
            assert.are.same({ "en-uk", "ru-en" }, Catalog.toRedownload(catalog, installed))
            assert.are.same({}, Catalog.toRedownload(catalog, {}))
        end)
        it("groups in the order of a given language comparison", function()
            local catalog = Catalog.parse(json.decode(read(fixture)))
            local rank = { uk = 1, ru = 2, en = 3, de = 4 } -- e.g. names sorted in the UI language
            local groups = Catalog.groupBySource(catalog, function(a, b) return rank[a] < rank[b] end)
            assert.are.same({ "uk", "ru", "en" }, { groups[1].src, groups[2].src, groups[3].src })
            assert.are.same({ "en-uk", "en-de" }, { groups[3].entries[1].pair, groups[3].entries[2].pair })
        end)
    end)
end)
