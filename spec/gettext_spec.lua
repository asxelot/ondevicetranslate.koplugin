describe("plugin gettext", function()
    local L10n, dir, saved_gettext
    local function write(path, s) local f = assert(io.open(path, "wb")) f:write(s) f:close() end

    local PO = [[
# Ukrainian translation
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"

#: main.lua:10
msgid "Translate offline"
msgstr "Перекласти офлайн"

msgid ""
"Free memory is low.\n"
"Translate anyway?"
msgstr ""
"Мало вільної пам'яті.\n"
"Все одно перекласти?"

msgid "Quote \"this\" and a back\\slash"
msgstr "Лапки \"це\" і зворотна\\риска"

#, fuzzy
msgid "Fuzzy entry"
msgstr "Неточний переклад"

msgid "Not translated yet"
msgstr ""
]]

    setup(function() L10n = require("ondevicetranslate_gettext") end)
    before_each(function()
        dir = os.tmpname() os.remove(dir) assert(require("lfs").mkdir(dir))
        saved_gettext = package.loaded.gettext
    end)
    after_each(function()
        os.execute("rm -rf '" .. dir .. "'")
        package.loaded.gettext = saved_gettext
    end)

    describe("parsePo", function()
        local t
        before_each(function() t = L10n.parsePo(PO) end)
        it("reads single-line entries", function()
            assert.are.equal("Перекласти офлайн", t["Translate offline"])
        end)
        it("joins continuation lines and unescapes newlines", function()
            assert.are.equal("Мало вільної пам'яті.\nВсе одно перекласти?", t["Free memory is low.\nTranslate anyway?"])
        end)
        it("unescapes quotes and backslashes", function()
            assert.are.equal("Лапки \"це\" і зворотна\\риска", t["Quote \"this\" and a back\\slash"])
        end)
        it("keeps untranslated entries when asked (for templates)", function()
            local all = L10n.parsePo(PO, { keep_empty = true })
            assert.are.equal("", all["Not translated yet"])
            assert.is_nil(all[""])
        end)
        it("skips the header, fuzzy and empty translations", function()
            assert.is_nil(t[""])
            assert.is_nil(t["Fuzzy entry"])
            assert.is_nil(t["Not translated yet"])
        end)
    end)

    describe("load", function()
        it("finds the exact locale, then the language without region", function()
            write(dir .. "/uk.po", 'msgid "A"\nmsgstr "А-uk"\n')
            write(dir .. "/zh_CN.po", 'msgid "A"\nmsgstr "甲"\n')
            assert.are.equal("А-uk", L10n.load(dir, "uk")["A"])
            assert.are.equal("甲", L10n.load(dir, "zh_CN")["A"])
            assert.are.equal("А-uk", L10n.load(dir, "uk_UA")["A"])
            assert.are.equal("А-uk", L10n.load(dir, "uk.UTF-8")["A"])
        end)
        it("does not fall back from one region to another", function()
            write(dir .. "/zh_CN.po", 'msgid "A"\nmsgstr "甲"\n')
            assert.are.same({}, L10n.load(dir, "zh_TW"))
        end)
        it("is empty for C, English or a missing file", function()
            write(dir .. "/uk.po", 'msgid "A"\nmsgstr "А"\n')
            assert.are.same({}, L10n.load(dir, "C"))
            assert.are.same({}, L10n.load(dir, nil))
            assert.are.same({}, L10n.load(dir, "en_GB"))
            assert.are.same({}, L10n.load(dir, "xx"))
        end)
    end)

    describe("translator", function()
        it("prefers the plugin translation, then KOReader's, then the English text", function()
            write(dir .. "/uk.po", 'msgid "Translate offline"\nmsgstr "Перекласти офлайн"\n')
            local koreader = setmetatable({ current_lang = "uk" }, {
                __call = function(_, s) return s == "Close" and "Закрити" or s end,
            })
            local _ = L10n.new(dir, koreader)
            assert.are.equal("Перекласти офлайн", _("Translate offline"))
            assert.are.equal("Закрити", _("Close"))
            assert.are.equal("Something else", _("Something else"))
        end)
        it("falls back to KOReader when it reports no current language", function()
            local koreader = setmetatable({}, { __call = function(_, s) return "ko:" .. s end })
            local _ = L10n.new(dir, koreader)
            assert.are.equal("ko:Close", _("Close"))
        end)
        it("follows a language change", function()
            write(dir .. "/uk.po", 'msgid "A"\nmsgstr "А-uk"\n')
            write(dir .. "/ru.po", 'msgid "A"\nmsgstr "А-ru"\n')
            local koreader = setmetatable({ current_lang = "uk" }, { __call = function(_, s) return s end })
            local _ = L10n.new(dir, koreader)
            assert.are.equal("А-uk", _("A"))
            koreader.current_lang = "ru"
            assert.are.equal("А-ru", _("A"))
        end)
    end)
end)
