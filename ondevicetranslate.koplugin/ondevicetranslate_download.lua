--[[--
Downloads one model pair, inflates the gzipped files and installs it atomically.
Meant to run inside a KOReader subprocess (Trapper:dismissableRunInSubprocess).
--]]
local ffi = require("ffi")
local Models = require("ondevicetranslate_models")
local lfs = require("libs/libkoreader-lfs")

local Download = {}

pcall(ffi.cdef, [[
typedef struct ot_z_stream {
    const unsigned char *next_in; unsigned int avail_in; unsigned long total_in;
    unsigned char *next_out; unsigned int avail_out; unsigned long total_out;
    const char *msg; void *state;
    void *zalloc; void *zfree; void *opaque;
    int data_type; unsigned long adler; unsigned long reserved;
} ot_z_stream;
]])
pcall(ffi.cdef, "int inflateInit2_(ot_z_stream *strm, int windowBits, const char *version, int stream_size);")
pcall(ffi.cdef, "int inflate(ot_z_stream *strm, int flush);")
pcall(ffi.cdef, "int inflateEnd(ot_z_stream *strm);")
pcall(ffi.cdef, "const char *zlibVersion(void);")

local zlib
local function getZlib()
    if zlib then return zlib end
    if ffi.loadlib then
        local ok, lib = pcall(ffi.loadlib, "z", 1)
        if ok then zlib = lib return zlib end
    end
    for _, name in ipairs({ "libz.so.1", "z", "libz.1.dylib" }) do
        local ok, lib = pcall(ffi.load, name)
        if ok then zlib = lib return zlib end
    end
    error("zlib not found")
end

local Z_OK, Z_STREAM_END, CHUNK = 0, 1, 65536
-- Room one download takes while it is fetched and unpacked, and what stays
-- installed afterwards, as multiples of the model's size.
local DOWNLOAD_ROOM, INSTALLED_SIZE = 2.5, 1.25

--- Inflates gzip `src_path` into `dst_path`. Returns true or nil, err.
function Download.gunzip(src_path, dst_path)
    local z = getZlib()
    local fin, err = io.open(src_path, "rb")
    if not fin then return nil, err end
    local fout
    fout, err = io.open(dst_path, "wb")
    if not fout then fin:close() return nil, err end

    local strm = ffi.new("ot_z_stream")
    if z.inflateInit2_(strm, 31, z.zlibVersion(), ffi.sizeof("ot_z_stream")) ~= Z_OK then
        fin:close() fout:close()
        return nil, "inflateInit2 failed"
    end
    local out = ffi.new("unsigned char[?]", CHUNK)
    local status, result = Z_OK, nil
    local written = 0
    while status ~= Z_STREAM_END and not result do
        local data = fin:read(CHUNK)
        if not data then
            result = "truncated gzip stream"
            break
        end
        strm.next_in = ffi.cast("const unsigned char *", data)
        strm.avail_in = #data
        repeat
            strm.next_out = out
            strm.avail_out = CHUNK
            status = z.inflate(strm, 0)
            if status ~= Z_OK and status ~= Z_STREAM_END then
                result = "corrupt gzip data (" .. status .. ")"
                break
            end
            local n = CHUNK - strm.avail_out
            local wok, werr = fout:write(ffi.string(out, n))
            if not wok then
                result = "cannot write: " .. tostring(werr)
                break
            end
            written = written + n
        until strm.avail_out ~= 0 or status == Z_STREAM_END
    end
    z.inflateEnd(strm)
    fin:close()
    -- A full disk often shows up only when the buffered data is flushed.
    local cok, cerr = fout:close()
    if not result and not cok then result = "cannot write: " .. tostring(cerr) end
    if not result and lfs.attributes(dst_path, "mode") == "file" and lfs.attributes(dst_path, "size") ~= written then
        result = "short write"
    end
    if result then
        if lfs.attributes(dst_path, "mode") == "file" then os.remove(dst_path) end
        return nil, result
    end
    return true
end

function Download.sha256File(path)
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    return require("ffi/sha2").sha256(data)
end

local function defaultFetch(url, dst_path)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local f, err = io.open(dst_path, "wb")
    if not f then return nil, err end
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local code, _, status = socket.skip(1, http.request{ url = url, sink = ltn12.sink.file(f) })
    socketutil:reset_timeout()
    if code ~= 200 then
        os.remove(dst_path)
        return nil, "download failed: " .. tostring(status or code)
    end
    return true
end

--[[--
Free bytes on the filesystem holding `dir`, or nil if unknown.
KOReader up to v2026.07 returns (total, free) from util.df; later releases
add a third value, the space available to unprivileged users.
--]]
function Download.freeBytes(dir)
    local ok, ffiutil = pcall(require, "ffi/util")
    if not ok or type(ffiutil.df) ~= "function" then return nil end
    local dok, total, free, avail = pcall(ffiutil.df, dir)
    if not dok or not total then return nil end
    return avail or free
end

--[[--
Free space needed to download again, one after another, models that are already
installed: `list` of {size = new model size, old_bytes = what the old copy takes}.
Each old copy stays until its replacement is in place.
--]]
function Download.spaceToReplace(list)
    local peak, grown = 0, 0
    for _i, m in ipairs(list) do
        peak = math.max(peak, grown + m.size * DOWNLOAD_ROOM)
        grown = grown + m.size * INSTALLED_SIZE - (m.old_bytes or 0)
    end
    return math.max(peak, grown)
end

local function basename(url)
    return url:match("([^/]+)%.gz$") or url:match("[^/]+$")
end

--[[--
Installs `entry` (a Catalog entry) into `<models_dir>/<pair>/`.
opts: fetch(url, dst) -> true|nil,err; free_bytes(dir) -> number|nil;
json_encode(t) -> string; on_progress(text) optional.
--]]
function Download.install(entry, models_dir, opts)
    opts = opts or {}
    local fetch = opts.fetch or defaultFetch
    local free_bytes = opts.free_bytes or Download.freeBytes
    local json_encode = opts.json_encode or require("json").encode
    local progress = opts.on_progress or function() end

    if lfs.attributes(models_dir, "mode") ~= "directory" then
        local ok, err = lfs.mkdir(models_dir)
        if not ok then return nil, "cannot create " .. models_dir .. ": " .. tostring(err) end
    end
    local needed = math.ceil((entry.size or 0) * DOWNLOAD_ROOM)
    local free = free_bytes(models_dir)
    -- Unknown free space must not block the download: the write fails cleanly if it's short.
    if free and free < needed then
        return nil, string.format("not enough free space (need %d MB)", math.ceil(needed / 1048576))
    end

    local partial = Models.partialDir(models_dir, entry.pair)
    if lfs.attributes(partial) then Models.removeTree(partial) end
    local ok, err = lfs.mkdir(partial)
    if not ok then return nil, "cannot create " .. partial .. ": " .. tostring(err) end

    local function fail(msg)
        Models.removeTree(partial)
        return nil, msg
    end

    for _, kind in ipairs({ "model", "vocab", "shortlist" }) do
        local url = entry.files[kind].url
        local name = basename(url)
        progress(name)
        local gz_path = partial .. "/" .. name .. ".gz"
        local fok, ferr = fetch(url, gz_path)
        if not fok then return fail(ferr or "download failed") end
        local gok, gerr = Download.gunzip(gz_path, partial .. "/" .. name)
        os.remove(gz_path)
        if not gok then return fail(name .. ": " .. gerr) end
        if (lfs.attributes(partial .. "/" .. name, "size") or 0) == 0 then
            return fail(name .. ": empty file")
        end
        if kind == "model" and entry.files.model.sha256
                and Download.sha256File(partial .. "/" .. name) ~= entry.files.model.sha256 then
            return fail(name .. ": checksum mismatch")
        end
    end

    local manifest = {}
    for k, v in pairs(entry) do manifest[k] = v end
    manifest.installed_at = os.time()
    local mf = io.open(partial .. "/manifest.json", "wb")
    if not mf then return fail("cannot write manifest") end
    local wok = mf:write(json_encode(manifest))
    local cok = mf:close()
    if not wok or not cok then return fail("cannot write manifest") end

    local final = models_dir .. "/" .. entry.pair
    if lfs.attributes(final) then
        local rok, rerr = Models.removeTree(final)
        if not rok then return fail("cannot replace old model: " .. tostring(rerr)) end
    end
    local rok, rerr = os.rename(partial, final)
    if not rok then return fail("cannot install: " .. tostring(rerr)) end
    return true
end

return Download
