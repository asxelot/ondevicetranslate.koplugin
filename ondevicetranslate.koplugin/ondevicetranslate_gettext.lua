--[[--
Translations for this plugin's own strings.

KOReader's catalog only covers KOReader itself, so the plugin ships
`l10n/<locale>.po` files. A string is looked up in the plugin catalog for
KOReader's current UI language first, then in KOReader's catalog (for common
words like "Close"), and is shown in English otherwise.

    local _ = require("ondevicetranslate_gettext")
--]]
local L10n = {}

local function unescape(s)
    return (s:gsub("\\(.)", function(c)
        if c == "n" then return "\n" end
        if c == "t" then return "\t" end
        return c -- \" and \\
    end))
end

--[[--
Parses .po text into `{ [msgid] = msgstr }`, skipping the header, fuzzy and
untranslated entries (`opts.keep_empty` keeps untranslated ones, for templates).
--]]
function L10n.parsePo(text, opts)
    local keep_empty = opts and opts.keep_empty
    local t = {}
    local msgid, msgstr, field, fuzzy
    local function flush()
        if msgid and msgid ~= "" and msgstr and (msgstr ~= "" or keep_empty) and not fuzzy then
            t[msgid] = msgstr
        end
        msgid, msgstr, field, fuzzy = nil, nil, nil, false
    end
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", "")
        local key, value = line:match('^(msg%a+)%s+"(.*)"%s*$')
        if key == "msgid" then
            local was_fuzzy = fuzzy
            flush()
            fuzzy = was_fuzzy
            msgid, field = unescape(value), "msgid"
        elseif key == "msgstr" then
            msgstr, field = unescape(value), "msgstr"
        elseif key then
            field = nil -- msgctxt, msgid_plural, ...: not used by this plugin
        elseif line:match('^%s*"') then
            local cont = unescape(line:match('^%s*"(.*)"%s*$') or "")
            if field == "msgid" then msgid = msgid .. cont
            elseif field == "msgstr" then msgstr = msgstr .. cont end
        elseif line:match("^#,.*fuzzy") then
            flush()
            fuzzy = true
        elseif line:match("^%s*$") then
            flush()
        end
    end
    flush()
    return t
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

--- Catalog for KOReader locale `lang` ("uk", "zh_CN", "uk_UA.UTF-8") from `dir`; {} if none.
function L10n.load(dir, lang)
    if type(lang) ~= "string" then return {} end
    lang = lang:match("^[^.:@]+") or ""
    if lang == "" or lang == "C" or lang:match("^en") then return {} end
    local candidates = { lang }
    local base = lang:match("^(%a+)_")
    if base then table.insert(candidates, base) end
    for _i, name in ipairs(candidates) do
        local data = readFile(dir .. "/" .. name .. ".po")
        if data then return L10n.parsePo(data) end
    end
    return {}
end

--- A gettext-like function backed by `dir` and the KOReader gettext module `koreader`.
function L10n.new(dir, koreader)
    local lang, catalog = {}, nil -- a table never equals current_lang, so the first call loads
    return function(msgid)
        if catalog == nil or koreader.current_lang ~= lang then
            lang = koreader.current_lang
            catalog = L10n.load(dir, lang)
        end
        return catalog[msgid] or koreader(msgid)
    end
end

local function pluginDir()
    local source = debug.getinfo(1, "S").source
    return source:match("^@(.*)/[^/]*$") or "."
end

local translate = L10n.new(pluginDir() .. "/l10n", require("gettext"))

return setmetatable(L10n, { __call = function(_self, msgid) return translate(msgid) end })
