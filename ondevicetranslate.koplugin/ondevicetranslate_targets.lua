--[[--
Target languages in order of priority: a translation goes to the first one
that has a direct model from the book's language.
--]]
local LangPair = require("ondevicetranslate_langpair")

local Targets = {}

local function copy(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v end
    return out
end

--[[--
The target list: `saved` when it has entries, else the old single setting
`legacy` (or KOReader's translator target `translator_tgt`) followed by English.
--]]
function Targets.list(saved, legacy, translator_tgt)
    if type(saved) == "table" and #saved > 0 then return copy(saved) end
    local first = legacy or translator_tgt
    if first and first ~= "en" then return { first, "en" } end
    return { "en" }
end

--[[--
The language to translate `src` into: the first in `list` with a direct model,
installed or downloadable (a downloadable one is not skipped for a lower,
installed one). With none, the first that differs from `src`, so the error
message can name it.
--]]
function Targets.pick(src, list, installed, available)
    local fallback
    for _i, tgt in ipairs(list) do
        if tgt ~= src then
            fallback = fallback or tgt
            local kind = LangPair.resolve(src, tgt, installed, available).kind
            if kind == "direct" or kind == "missing" then return tgt end
        end
    end
    return fallback or list[1]
end

--- A copy of `list` with entry `i` moved by `delta` places, kept within the list.
function Targets.move(list, i, delta)
    local out = copy(list)
    local j = math.max(1, math.min(#out, i + delta))
    if j ~= i then table.insert(out, j, table.remove(out, i)) end
    return out
end

--- A copy of `list` without entry `i`; the last language is never removed.
function Targets.remove(list, i)
    local out = copy(list)
    if #out > 1 then table.remove(out, i) end
    return out
end

--- A copy of `list` with `code` added at the end, unless it is already there.
function Targets.add(list, code)
    local out = copy(list)
    for _i, v in ipairs(out) do
        if v == code then return out end
    end
    table.insert(out, code)
    return out
end

return Targets
