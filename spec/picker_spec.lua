describe("Picker", function()
    local Picker
    setup(function() Picker = require("ondevicetranslate_picker") end)

    local catalog = { pairs = {
        ["en-uk"] = { pair = "en-uk", size = 17 },
        ["uk-en"] = { pair = "uk-en", size = 16 },
        ["es-en"] = { pair = "es-en", size = 30 },
        ["en-es"] = { pair = "en-es", size = 31 },
    } }

    describe("status", function()
        it("is installed when every model on the way is installed", function()
            local installed = { ["en-uk"] = {} }
            assert.are.same({ state = "installed" }, Picker.status("en", "uk", installed, catalog))
        end)
        it("counts the models still to download", function()
            assert.are.same({ state = "download", bytes = 17 }, Picker.status("en", "uk", {}, catalog))
        end)
        it("treats a pair with no direct model as unavailable, even when English bridges it", function()
            local installed = { ["en-uk"] = {} }
            assert.are.same({ state = "unavailable" }, Picker.status("es", "uk", installed, catalog))
            assert.are.same({ state = "unavailable" }, Picker.status("es", "uk", {}, catalog))
        end)
        it("knows when there is no model, or nothing to translate", function()
            assert.are.same({ state = "unavailable" }, Picker.status("en", "xx", {}, catalog))
            assert.are.same({ state = "unavailable" }, Picker.status(nil, "uk", {}, catalog))
            assert.are.same({ state = "same" }, Picker.status("uk", "uk", {}, catalog))
        end)
    end)

    describe("label", function()
        local mb = function(bytes) return bytes .. " MB" end
        it("marks installed languages and shows what the others download", function()
            assert.are.equal("Українська ✓", Picker.label("Українська", { state = "installed" }, mb))
            assert.are.equal("Іспанська · 30 MB", Picker.label("Іспанська", { state = "download", bytes = 30 }, mb))
            assert.are.equal("Клінгонська", Picker.label("Клінгонська", { state = "unavailable" }, mb))
            assert.are.equal("Англійська", Picker.label("Англійська", nil, mb))
        end)
    end)

    describe("paginate", function()
        it("splits items into pages", function()
            assert.are.same({ { 1, 2, 3 }, { 4, 5, 6 }, { 7 } }, Picker.paginate({ 1, 2, 3, 4, 5, 6, 7 }, 3))
        end)
        it("returns one empty page for no items", function()
            assert.are.same({ {} }, Picker.paginate({}, 3))
        end)
    end)

    describe("pageOf", function()
        it("finds the page holding an item, else the first", function()
            local pages = { { "a", "b" }, { "c", "d" } }
            assert.are.equal(2, Picker.pageOf(pages, "d"))
            assert.are.equal(1, Picker.pageOf(pages, "x"))
            assert.are.equal(1, Picker.pageOf(pages, nil))
        end)
        it("can compare by a field of the items", function()
            local pages = { { { code = "en" } }, { { code = "uk" } } }
            assert.are.equal(2, Picker.pageOf(pages, "uk", function(e) return e.code end))
        end)
    end)
end)

describe("Picker.rowsThatFit", function()
    local Picker = require("ondevicetranslate_picker")
    it("fits as many language rows as the screen holds, besides the fixed rows", function()
        -- 700 px screen, 120 px for title and margins, 57 px rows, 2 fixed rows -> 10 - 2 = 8
        assert.are.equal(8, Picker.rowsThatFit(700, 120, 57, 2, 9))
    end)
    it("never goes above the maximum", function()
        assert.are.equal(9, Picker.rowsThatFit(1448, 120, 57, 2, 9))
    end)
    it("keeps at least three rows on a tiny screen", function()
        assert.are.equal(3, Picker.rowsThatFit(200, 120, 57, 2, 9))
        assert.are.equal(3, Picker.rowsThatFit(700, 120, 0, 2, 9))
    end)
end)

describe("Picker.arrange", function()
    local Picker = require("ondevicetranslate_picker")
    local function codes(list) local out = {} for i, e in ipairs(list) do out[i] = e.code end return out end
    local states = {
        de = { state = "download", bytes = 30 }, en = { state = "same" }, es = { state = "download", bytes = 30 },
        ja = { state = "unavailable" }, ru = { state = "installed" }, uk = { state = "installed" },
    }
    local sorted = { "de", "en", "es", "ja", "ru", "uk" } -- already in the UI language's order

    it("puts installed languages first, then the rest, then those it cannot translate", function()
        local list = Picker.arrange(sorted, function(code) return states[code] end)
        assert.are.same({ "ru", "uk", "de", "es", "en", "ja" }, codes(list))
    end)
    it("disables languages it cannot translate into, and the same language", function()
        local list = Picker.arrange(sorted, function(code) return states[code] end)
        local enabled = {}
        for _i, e in ipairs(list) do enabled[e.code] = e.enabled end
        assert.are.same({ ru = true, uk = true, de = true, es = true, en = false, ja = false }, enabled)
        assert.are.same({ state = "installed" }, list[1].status)
    end)
    it("keeps the order and enables everything when nothing is known", function()
        local list = Picker.arrange(sorted, function() return nil end)
        assert.are.same(sorted, codes(list))
        for _i, e in ipairs(list) do assert.is_true(e.enabled) end
    end)
end)

describe("Picker.listStatus", function()
    local Picker = require("ondevicetranslate_picker")
    local installed = { ["en-uk"] = {}, ["ru-en"] = {} }
    it("marks languages some installed model translates into, whatever the book", function()
        assert.are.same({ state = "installed" }, Picker.listStatus("uk", installed, { "de" }))
        assert.are.same({ state = "installed" }, Picker.listStatus("en", installed, {}))
    end)
    it("leaves other languages choosable, with no size since the source is not known", function()
        assert.is_nil(Picker.listStatus("es", installed, {}))
    end)
    it("greys out languages already in the list", function()
        assert.are.same({ state = "listed" }, Picker.listStatus("uk", installed, { "uk", "en" }))
    end)
end)

describe("Picker.arrange with listed languages", function()
    local Picker = require("ondevicetranslate_picker")
    it("puts languages already in the list last, disabled", function()
        local list = Picker.arrange({ "de", "uk" }, function(code)
            return code == "uk" and { state = "listed" } or nil
        end)
        assert.are.same({ "de", "uk" }, { list[1].code, list[2].code })
        assert.is_false(list[2].enabled)
    end)
end)
