--[[--
What the language picker shows: per language, whether its models are installed
or how much is left to download, and the list split into pages.
--]]
local Catalog = require("ondevicetranslate_catalog")
local LangPair = require("ondevicetranslate_langpair")

local Picker = {}

--[[--
Model state for translating `src` -> `tgt`: `{state="installed"}`,
`{state="download", bytes=<model bytes still missing>}`, `{state="unavailable"}`
or `{state="same"}`.
--]]
function Picker.status(src, tgt, installed, catalog)
    local r = LangPair.resolve(src, tgt, installed, Catalog.available(catalog))
    if r.kind == "direct" then return { state = "installed" } end
    if r.kind == "same" then return { state = "same" } end
    if r.kind == "missing" then
        local bytes = 0
        for _, pair in ipairs(r.missing) do
            local e = catalog.pairs[pair]
            bytes = bytes + (e and e.size or 0)
        end
        return { state = "download", bytes = bytes }
    end
    return { state = "unavailable" }
end

--[[--
Status of `code` when adding it to the target list, which serves every book:
`{state="listed"}` when `list` already has it, `{state="installed"}` when an
installed model translates into it, else nil (choosable, size unknown).
--]]
function Picker.listStatus(code, installed, list)
    for _i, v in ipairs(list) do
        if v == code then return { state = "listed" } end
    end
    for pair in pairs(installed) do
        if pair:match("%-(%l+)$") == code then return { state = "installed" } end
    end
end

--- Button text: "Ukrainian ✓", "Spanish · 38 MB" or just the name; `mb(bytes)` formats sizes.
function Picker.label(name, status, mb)
    if status and status.state == "installed" then return name .. " ✓" end
    if status and status.state == "download" then return name .. " · " .. mb(status.bytes) end
    return name
end

--[[--
Picker entries `{code=, status=, enabled=}` for `codes` (already in display
order): installed languages first, then the others, then those that cannot be
chosen (no model, the language on the other side, or already in the target
list), which are disabled.
`status_of(code)` returns a Picker.status table or nil when unknown.
--]]
function Picker.arrange(codes, status_of)
    local groups = { {}, {}, {} }
    for _, code in ipairs(codes) do
        local status = status_of(code)
        local state = status and status.state
        local group = state == "installed" and 1
            or (state == "unavailable" or state == "same" or state == "listed") and 3 or 2
        table.insert(groups[group], { code = code, status = status, enabled = group ~= 3 })
    end
    local list = {}
    for _, group in ipairs(groups) do
        for _, e in ipairs(group) do table.insert(list, e) end
    end
    return list
end

--- `items` split into pages of `per_page`; always at least one page.
function Picker.paginate(items, per_page)
    local pages = { {} }
    for _, item in ipairs(items) do
        if #pages[#pages] == per_page then table.insert(pages, {}) end
        table.insert(pages[#pages], item)
    end
    return pages
end

--- The number of the page holding `item` (compared with `key(x)` when given), else 1.
function Picker.pageOf(pages, item, key)
    key = key or function(x) return x end
    for n, page in ipairs(pages) do
        for _, x in ipairs(page) do
            if key(x) == item then return n end
        end
    end
    return 1
end

--[[--
Language rows per page: what fits in `screen_h` after `reserved_h` (title and
margins) with rows of `row_h`, less `fixed_rows` (the "auto" and page rows);
between 3 and `max_rows`.
--]]
function Picker.rowsThatFit(screen_h, reserved_h, row_h, fixed_rows, max_rows)
    if not row_h or row_h <= 0 then return 3 end
    local rows = math.floor((screen_h - reserved_h) / row_h) - fixed_rows
    return math.max(3, math.min(max_rows, rows))
end

return Picker
