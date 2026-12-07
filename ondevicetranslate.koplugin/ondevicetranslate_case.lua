--[[--
Prepares the letter case of text for the translation model.

The small models translate words in capitals badly: "CHAPTER NINE" comes back as
nonsense, while "Chapter Nine" translates well. So runs of two or more words in
capitals are written in title case before translating. A word in capitals on its
own is usually an acronym (FBI, NATO), which the models know, so it stays; only a
selection that is nothing but one longer word in capitals (GUARD) is changed.
--]]
local Data = require("ondevicetranslate_collate_data")

local Case = {}

local LONE_WORD_MIN = 5 -- letters a lone word in capitals needs before it is changed

local is_lower = {}
for _, lower in pairs(Data.lower) do is_lower[lower] = true end

local function isUpper(cp) local l = Data.lower[cp] return l ~= nil and l ~= cp end

local APOSTROPHES = { [0x27] = true, [0x2019] = true }

-- Characters of a UTF-8 string as {cp=, s=, e=} with byte positions; a stray byte is its own character.
local function chars(text)
    local out = {}
    local i, n = 1, #text
    while i <= n do
        local c = text:byte(i)
        local len = c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 1
        local cp = len == 1 and c or c % (2 ^ (7 - len))
        local ok = len > 1 and i + len - 1 <= n
        for k = 1, len - 1 do
            local b = ok and text:byte(i + k)
            if not b or b < 0x80 or b > 0xBF then ok = false break end
            cp = cp * 64 + b % 64
        end
        if len > 1 and not ok then cp, len = c, 1 end
        table.insert(out, { cp = cp, s = i, e = i + len - 1 })
        i = i + len
    end
    return out
end

local function encode(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
        0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local function isCased(cp) return isUpper(cp) or is_lower[cp] end

--[[--
Returns `text` with runs of words in capitals written in title case, for the model.
Text without such runs comes back unchanged.
--]]
function Case.forModel(text)
    local cs = chars(text)
    -- words: runs of cased letters, joined by an apostrophe between two letters
    local words = {}
    local i = 1
    while i <= #cs do
        if isCased(cs[i].cp) then
            local w = { first = i, letters = 0, upper = 0, lower = 0 }
            local j = i
            while j <= #cs do
                local cp = cs[j].cp
                if isCased(cp) then
                    w.letters = w.letters + 1
                    if isUpper(cp) then w.upper = w.upper + 1 else w.lower = w.lower + 1 end
                elseif not (APOSTROPHES[cp] and cs[j + 1] and isCased(cs[j + 1].cp)) then
                    break
                end
                j = j + 1
            end
            w.last = j - 1
            w.caps = w.upper > 0 and w.lower == 0
            table.insert(words, w)
            i = j
        else
            i = i + 1
        end
    end

    local change = {}
    local k = 1
    while k <= #words do
        if words[k].caps then
            local m = k
            while words[m + 1] and words[m + 1].caps do m = m + 1 end
            if m > k or (#words == 1 and words[k].letters >= LONE_WORD_MIN) then
                for x = k, m do change[x] = true end
            end
            k = m + 1
        else
            k = k + 1
        end
    end
    if not next(change) then return text end

    local lower_at = {}
    for x in pairs(change) do
        for c = words[x].first + 1, words[x].last do lower_at[c] = true end
    end
    local out = {}
    for c, ch in ipairs(cs) do
        if lower_at[c] and isUpper(ch.cp) then
            table.insert(out, encode(Data.lower[ch.cp]))
        else
            table.insert(out, text:sub(ch.s, ch.e))
        end
    end
    return table.concat(out)
end

return Case
