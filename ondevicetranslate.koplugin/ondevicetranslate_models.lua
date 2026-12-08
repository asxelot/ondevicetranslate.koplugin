--[[--
Installed models: `<models_dir>/<src>-<tgt>/` holding model*.bin, vocab*.spm
and lex*.bin (manifest.json optional, so hand-copied models work too).
--]]
local lfs = require("libs/libkoreader-lfs")

local Models = {}

local PAIR_PATTERN = "^%l%l%l?%-%l%l%l?$"

local function isPair(name)
    return type(name) == "string" and name:match(PAIR_PATTERN) ~= nil
end

local function scanPair(dir, pair)
    local found = { pair = pair, dir = dir, bytes = 0 }
    for name in lfs.dir(dir) do
        local attr = lfs.attributes(dir .. "/" .. name)
        if attr and attr.mode == "file" then
            if name:match("^model.*%.bin$") then found.model, found.model_bytes = name, attr.size
            elseif name:match("^vocab.*%.spm$") then found.vocab = name
            elseif name:match("^lex.*%.bin$") then found.shortlist = name
            end
            if name ~= "manifest.json" then found.bytes = found.bytes + attr.size end
        end
    end
    if found.model and found.vocab and found.shortlist then
        return found
    end
end

--- Returns `{ ["en-uk"] = {pair, dir, model, vocab, shortlist, bytes, model_bytes} }`.
function Models.scan(models_dir)
    local result = {}
    if lfs.attributes(models_dir, "mode") ~= "directory" then
        return result
    end
    for name in lfs.dir(models_dir) do
        local path = models_dir .. "/" .. name
        if isPair(name) and lfs.attributes(path, "mode") == "directory" then
            result[name] = scanPair(path, name)
        end
    end
    return result
end

--- Removes a directory tree (no symlink following needed: we only create plain files).
function Models.removeTree(path)
    local mode = lfs.attributes(path, "mode")
    if not mode then return nil, "not found: " .. path end
    if mode == "directory" then
        for name in lfs.dir(path) do
            if name ~= "." and name ~= ".." then
                local ok, err = Models.removeTree(path .. "/" .. name)
                if not ok then return nil, err end
            end
        end
        local ok, err = lfs.rmdir(path)
        if not ok then return nil, err end
        return true
    end
    local ok, err = os.remove(path)
    if not ok then return nil, err end
    return true
end

function Models.delete(models_dir, pair)
    if not isPair(pair) then return nil, "not a language pair: " .. tostring(pair) end
    return Models.removeTree(models_dir .. "/" .. pair)
end

--- Removes `<pair>.partial` directories left by a cancelled or killed download.
function Models.removePartials(models_dir)
    if lfs.attributes(models_dir, "mode") ~= "directory" then return end
    local found = {}
    for name in lfs.dir(models_dir) do
        if name:match("^%l%l%l?%-%l%l%l?%.partial$") then table.insert(found, name) end
    end
    for _i, name in ipairs(found) do Models.removeTree(models_dir .. "/" .. name) end
end

function Models.partialDir(models_dir, pair)
    return models_dir .. "/" .. pair .. ".partial"
end

return Models
