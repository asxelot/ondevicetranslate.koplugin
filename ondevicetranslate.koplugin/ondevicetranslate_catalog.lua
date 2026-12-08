--[[--
Mozilla Firefox Translations model registry, reduced to one model per pair:
the tiny model, or the larger base-memory model where no tiny one exists.
With the larger-models option it is the other way round: base-memory first.
--]]
local json = require("json")

local Catalog = {
    URL = "https://storage.googleapis.com/moz-fx-translations-data--303e-prod-translations-data/db/models.json",
}

local function isReleased(status)
    return type(status) == "string" and status:sub(1, 7) == "Release"
end

-- Preferred architectures, best first: tiny is smallest and fastest; base-memory
-- translates better at about twice the time and memory. "base" is left out: it
-- runs out of memory on a 512 MB Kindle.
local ARCHITECTURES = { "tiny", "base-memory" }
local LARGER_ARCHITECTURES = { "base-memory", "tiny" }

local function usable(pair, m)
    local f = type(m) == "table" and m.files
    return f and f.model and f.vocab and f.lexicalShortlist
        and type(m.sourceLanguage) == "string" and type(m.targetLanguage) == "string"
        and pair == m.sourceLanguage .. "-" .. m.targetLanguage
        and pair:match("^%l%l%l?%-%l%l%l?$") ~= nil
end

local function pick(pair, models, archs)
    for _, arch in ipairs(archs) do
        for _, m in ipairs(type(models) == "table" and models or {}) do
            if m.architecture == arch and usable(pair, m) then return m end
        end
    end
end

--- Turns a decoded registry into `{generated=, pairs={["en-uk"]=entry}}`.
-- `opts.larger` prefers the base-memory model where a pair has both sizes.
function Catalog.parse(registry, opts)
    local archs = opts and opts.larger and LARGER_ARCHITECTURES or ARCHITECTURES
    local base = registry.baseUrl
    local catalog = { generated = registry.generated, pairs = {} }
    -- The key becomes a directory name, and downloads must stay on TLS.
    if type(base) ~= "string" or not base:match("^https://") then return catalog end
    for pair, models in pairs(registry.models or {}) do
        local m = pick(pair, models, archs)
        if m then
            local f = m.files
            catalog.pairs[pair] = {
                pair = pair,
                src = m.sourceLanguage,
                tgt = m.targetLanguage,
                arch = m.architecture,
                preview = not isReleased(m.releaseStatus),
                size = f.model.uncompressedSize,
                files = {
                    model = { url = base .. "/" .. f.model.path, sha256 = f.model.uncompressedHash,
                              size = f.model.uncompressedSize },
                    vocab = { url = base .. "/" .. f.vocab.path },
                    shortlist = { url = base .. "/" .. f.lexicalShortlist.path },
                },
            }
        end
    end
    -- Mozilla lists Norwegian as both "no" and "nb" (Bokmål): offer it once.
    for pair, e in pairs(catalog.pairs) do
        if e.src == "no" or e.tgt == "no" then
            local nb = (e.src == "no" and "nb" or e.src) .. "-" .. (e.tgt == "no" and "nb" or e.tgt)
            if catalog.pairs[nb] then catalog.pairs[pair] = nil end
        end
    end
    return catalog
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function decode(raw, opts)
    if not raw then return nil end
    local ok, registry = pcall(json.decode, raw)
    if not ok or type(registry) ~= "table" or type(registry.models) ~= "table" or not registry.baseUrl then
        return nil
    end
    local catalog = Catalog.parse(registry, opts)
    if next(catalog.pairs) == nil then return nil end
    return catalog
end

--- Returns catalog, source ("cache" or "snapshot"); `opts` as for Catalog.parse.
function Catalog.load(cache_path, snapshot_path, opts)
    local catalog = decode(readFile(cache_path), opts)
    if catalog then return catalog, "cache" end
    return decode(readFile(snapshot_path), opts), "snapshot"
end

--- Validates `raw` registry JSON and atomically writes it to `cache_path`.
function Catalog.store(cache_path, raw)
    if not decode(raw) then
        return nil, "invalid model list"
    end
    local tmp = cache_path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return nil, err end
    f:write(raw)
    f:close()
    local ok, rerr = os.rename(tmp, cache_path)
    if not ok then return nil, rerr end
    return true
end

function Catalog.available(catalog)
    local set = {}
    for pair in pairs(catalog.pairs) do set[pair] = true end
    return set
end

--[[--
Installed pairs (from Models.scan) whose model is not the one the catalog offers,
told apart by size, sorted. After switching model size these are the ones to
download again; pairs missing from the catalog are left alone.
--]]
function Catalog.toRedownload(catalog, installed)
    local list = {}
    for pair, m in pairs(installed) do
        local e = catalog.pairs[pair]
        if e and e.size and m.model_bytes ~= e.size then table.insert(list, pair) end
    end
    table.sort(list)
    return list
end

--- `{ {src=, entries={...sorted by tgt}}, ... }` sorted by src, using `less(code_a, code_b)`
-- (default: by code).
function Catalog.groupBySource(catalog, less)
    less = less or function(a, b) return a < b end
    local by_src = {}
    for _, e in pairs(catalog.pairs) do
        by_src[e.src] = by_src[e.src] or { src = e.src, entries = {} }
        table.insert(by_src[e.src].entries, e)
    end
    local groups = {}
    for _, g in pairs(by_src) do
        table.sort(g.entries, function(a, b) return less(a.tgt, b.tgt) end)
        table.insert(groups, g)
    end
    table.sort(groups, function(a, b) return less(a.src, b.src) end)
    return groups
end

return Catalog
