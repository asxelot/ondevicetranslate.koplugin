describe("Collate", function()
    local Collate
    setup(function() Collate = require("ondevicetranslate_collate") end)

    local function sorted(list, lang)
        local copy = { unpack(list) }
        Collate.sort(copy, lang)
        return copy
    end

    it("sorts Ukrainian names in the Ukrainian alphabet", function()
        -- Plain byte order would put І, Є and Ґ before А or after Я.
        assert.are.same(
            { "Англійська", "Гаельська", "Ґуджараті", "Естонська", "Ісландська", "Іспанська", "Їдиш", "Японська" },
            sorted({ "Японська", "Ісландська", "Ґуджараті", "Англійська", "Їдиш", "Іспанська", "Естонська", "Гаельська" }, "uk"))
    end)

    it("uses the base language of a locale", function()
        assert.are.same({ "Англійська", "Ісландська" }, sorted({ "Ісландська", "Англійська" }, "uk_UA.UTF-8"))
    end)

    it("ignores case", function()
        assert.are.same({ "apple", "Banana", "cherry" }, sorted({ "cherry", "Banana", "apple" }, "en"))
    end)

    it("sorts accented letters with their base letter when the language has no own letter for them", function()
        assert.are.same({ "Árabe", "Búlgaro", "Coreano", "Éuscaro", "Francés" },
            sorted({ "Francés", "Éuscaro", "Coreano", "Búlgaro", "Árabe" }, "es"))
        assert.are.same({ "Écossais", "Estonien", "Finnois" }, sorted({ "Finnois", "Estonien", "Écossais" }, "fr"))
    end)

    it("keeps letters a language sorts separately in their own place", function()
        assert.are.same({ "Nórdico", "Nuevo", "Ñandú" }, sorted({ "Ñandú", "Nuevo", "Nórdico" }, "es"))
        assert.are.same({ "cizí", "čeština", "dánština" }, sorted({ "dánština", "čeština", "cizí" }, "cs"))
        assert.are.same({ "Zulu", "Åland", "Ängel", "Öst" }, sorted({ "Öst", "Ängel", "Zulu", "Åland" }, "sv"))
        assert.are.same({ "lotyšský", "łaciński" }, sorted({ "łaciński", "lotyšský" }, "pl"))
    end)

    it("sorts by code point without a table for the language", function()
        assert.are.same({ "Αγγλικά", "Ελληνικά", "Ισπανικά" }, sorted({ "Ισπανικά", "Ελληνικά", "Αγγλικά" }, "el"))
        assert.are.same({ "Άγγλος", "Βέλγος" }, sorted({ "Βέλγος", "Άγγλος" }, "el")) -- tonos ignored
        assert.are.same({ "a", "b" }, sorted({ "b", "a" }, nil))
    end)

    it("puts a shorter name before a longer one that starts with it", function()
        assert.are.same({ "Chinese", "Chinese (Simplified)" }, sorted({ "Chinese (Simplified)", "Chinese" }, "en"))
    end)

    it("orders equal keys stably by bytes", function()
        assert.are.same({ "Resume", "Résumé" }, sorted({ "Résumé", "Resume" }, "en"))
    end)

    it("sorts other values by a name function", function()
        local names = { uk = "Українська", en = "Англійська", is = "Ісландська" }
        local list = { "uk", "is", "en" }
        Collate.sort(list, "uk", function(code) return names[code] end)
        assert.are.same({ "en", "is", "uk" }, list)
    end)

    it("survives invalid UTF-8", function()
        assert.has_no.errors(function() sorted({ "\255\254", "a", "\200" }, "uk") end)
    end)
end)
