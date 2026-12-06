-- Keeps the translation template in step with the code, and every .po complete and safe.
describe("translations", function()
    local L10n
    local DIR = "/w/ondevicetranslate.koplugin"
    local LOCALES = {
        "be", "bn", "ca", "cs", "da", "el", "fa", "fi", "he", "hi", "hr", "hu", "id", "ja", "kn", "ko_KR",
        "lt_LT", "lv", "ms", "nb_NO", "nn", "ro", "ru", "sk", "sl", "sr", "sv", "tr", "uk", "vi", "zh_CN", "zh_TW",
    }
    local function read(path) local f = assert(io.open(path, "rb")) local s = f:read("*a") f:close() return s end
    local function keys(t) local k = {} for key in pairs(t) do k[#k + 1] = key end table.sort(k) return k end
    local function placeholders(s)
        local found = {}
        for n in s:gmatch("%%(%d)") do found[#found + 1] = n end
        table.sort(found)
        return table.concat(found, ",")
    end

    -- msgids written in the source as _("...") or _([[...]])
    local function sourceStrings()
        local found = {}
        for name in require("lfs").dir(DIR) do
            if name:match("%.lua$") then
                local src = read(DIR .. "/" .. name)
                for lit in src:gmatch('[^%w_]_%(%s*"(.-[^\\])"%s*%)') do
                    found[(lit:gsub("\\(.)", { n = "\n", t = "\t", ['"'] = '"', ["\\"] = "\\" }))] = true
                end
                for lit in src:gmatch("[^%w_]_%(%s*%[%[(.-)%]%]%s*%)") do found[lit] = true end
            end
        end
        return found
    end

    local template
    setup(function()
        L10n = require("ondevicetranslate_gettext")
        template = L10n.parsePo(read(DIR .. "/l10n/ondevicetranslate.pot"), { keep_empty = true })
    end)

    it("template matches the strings in the code (run tools/update-pot.sh)", function()
        assert.are.same(keys(sourceStrings()), keys(template))
    end)

    for _i, locale in ipairs(LOCALES) do
        describe(locale, function()
            local po
            setup(function()
                local f = io.open(DIR .. "/l10n/" .. locale .. ".po", "rb")
                po = f and L10n.parsePo(f:read("*a"), { keep_empty = true }) or {}
                if f then f:close() end
            end)
            it("translates every string in the template", function()
                local missing = {}
                for msgid in pairs(template) do
                    if not po[msgid] or po[msgid] == "" then missing[#missing + 1] = msgid end
                end
                table.sort(missing)
                assert.are.same({}, missing)
            end)
            it("has no strings that are gone from the template", function()
                local stale = {}
                for msgid in pairs(po) do if template[msgid] == nil then stale[#stale + 1] = msgid end end
                table.sort(stale)
                assert.are.same({}, stale)
            end)
            it("keeps the %1…%9 placeholders", function()
                local bad = {}
                for msgid, msgstr in pairs(po) do
                    if msgstr ~= "" and placeholders(msgid) ~= placeholders(msgstr) then
                        bad[#bad + 1] = msgid .. " => " .. msgstr
                    end
                end
                assert.are.same({}, bad)
            end)
        end)
    end
end)
