--[[--
Sorts names (language names, mostly) in the alphabetical order of a UI language.

Lua compares bytes, which puts Ukrainian І/Є/Ґ, Czech Č, Swedish Å and the like
in the wrong place. Each character is lowercased; a language whose alphabet does
not follow code point order has a table of its letters below. A letter missing
from that table loses one accent at a time until it is found (Spanish "é" sorts
as "e", Czech "č" stays "č"); without a table, all accents go.
--]]
local Data = require("ondevicetranslate_collate_data")

local Collate = {}

-- Letters in alphabetical order, lowercase, for languages where code point
-- order is wrong. Languages missing here sort by code point after accents are
-- dropped, which is right for English, French, German, Italian, Russian,
-- Greek and many more.
local ALPHABETS = {
    be = "абвгґдеёжзійклмнопрстуўфхцчшыьэюя",
    cs = "abcčdefghijklmnopqrřsštuvwxyzž",
    da = "abcdefghijklmnopqrstuvwxyzæøå",
    es = "abcdefghijklmnñopqrstuvwxyz",
    et = "abcdefghijklmnopqrsšzžtuvwõäöüxy",
    fa = "آاأإبپتثجچحخدذرزژسشصضطظعغفقکكگلمنوهیيئ",
    fi = "abcdefghijklmnopqrstuvwxyzåäö",
    hr = "abcčćdđefghijklmnopqrsštuvwxyzž",
    hu = "abcdefghijklmnoöőpqrstuüűvwxyz",
    lt = "aąbcčdeęėfghiįyjklmnopqrsštuųūvwxzž",
    lv = "aābcčdeēfgģhiījkķlļmnņopqrsštuūvwxyzž",
    nb = "abcdefghijklmnopqrstuvwxyzæøå",
    nn = "abcdefghijklmnopqrstuvwxyzæøå",
    no = "abcdefghijklmnopqrstuvwxyzæøå",
    pl = "aąbcćdeęfghijklłmnńoópqrsśtuvwxyzźż",
    ro = "aăâbcdefghiîjklmnopqrsșştțţuvwxyz",
    sk = "aäbcčdďefghijklĺľmnňoôpqrŕsštťuvwxyzž",
    sl = "abcčćdđefghijklmnopqrsštuvwxyzž",
    sr = "абвгдђежзијклљмнњопрстћуфхцчџш",
    sv = "abcdefghijklmnopqrstuvwxyzåäö",
    tr = "abcçdefgğhıijklmnoöpqrsştuüvwxyz",
    uk = "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя",
    vi = "aăâbcdđeêfghijklmnoôơpqrstuưvwxyz",
}

-- Code points of a UTF-8 string; a stray byte counts as itself.
local function codepoints(s)
    local out = {}
    local i, n = 1, #s
    while i <= n do
        local c = s:byte(i)
        local len = c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 1
        local cp = len == 1 and c or c % (2 ^ (7 - len))
        local ok = len > 1 and i + len - 1 <= n
        for k = 1, len - 1 do
            local b = ok and s:byte(i + k)
            if not b or b < 0x80 or b > 0xBF then ok = false break end
            cp = cp * 64 + b % 64
        end
        if len > 1 and not ok then cp, len = c, 1 end
        table.insert(out, cp)
        i = i + len
    end
    return out
end

local rank_cache = {}
local function ranks(lang)
    if rank_cache[lang] then return rank_cache[lang] end
    local r = {}
    if ALPHABETS[lang] then
        for i, cp in ipairs(codepoints(ALPHABETS[lang])) do r[cp] = i end
    end
    rank_cache[lang] = r
    return r
end

-- Letters of the alphabet table rank above every code point.
local TABLE_BASE = 0x110000

local function weight(cp, r)
    cp = Data.lower[cp] or cp
    while not r[cp] and Data.decomp[cp] do cp = Data.decomp[cp] end
    if r[cp] then return TABLE_BASE + r[cp] end
    return cp
end

--- The language part of a locale: "uk_UA.UTF-8" -> "uk".
local function baseLang(lang)
    return type(lang) == "string" and lang:match("^(%a+)") or ""
end

--- Sort key of `s` for UI language `lang`: a list of numbers.
function Collate.key(s, lang)
    local r = ranks(baseLang(lang))
    local key = {}
    for i, cp in ipairs(codepoints(s)) do key[i] = weight(cp, r) end
    return key
end

local function less(ka, kb)
    for i = 1, math.min(#ka, #kb) do
        if ka[i] ~= kb[i] then return ka[i] < kb[i] end
    end
    return #ka < #kb
end

--[[--
Sorts `list` in place in the order of UI language `lang`. Items are sorted by
`name_of(item)` when given, else by themselves.
--]]
function Collate.sort(list, lang, name_of)
    name_of = name_of or function(x) return x end
    local keys, names = {}, {}
    for _, item in ipairs(list) do
        local name = tostring(name_of(item))
        names[item] = name
        keys[item] = Collate.key(name, lang)
    end
    table.sort(list, function(a, b)
        local ka, kb = keys[a], keys[b]
        if less(ka, kb) then return true end
        if less(kb, ka) then return false end
        return names[a] < names[b]
    end)
    return list
end

return Collate
