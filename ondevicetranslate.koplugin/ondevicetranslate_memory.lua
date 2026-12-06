--[[--
Free memory and how much the engine needs.
--]]
local Memory = {}

local MiB = 1024 * 1024

--- Bytes available from /proc/meminfo text; kernels before 3.14 lack MemAvailable.
function Memory.available(meminfo)
    if type(meminfo) ~= "string" then return nil end
    local avail = meminfo:match("MemAvailable:%s+(%d+)")
    if avail then return tonumber(avail) * 1024 end
    local free = meminfo:match("MemFree:%s+(%d+)")
    if not free then return nil end
    local buffers = meminfo:match("Buffers:%s+(%d+)") or 0
    local cached = meminfo:match("\nCached:%s+(%d+)") or 0
    return (tonumber(free) + tonumber(buffers) + tonumber(cached)) * 1024
end

function Memory.read()
    local f = io.open("/proc/meminfo", "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return Memory.available(data)
end

--[[--
Whether to warn before starting an engine for `key`.
opts: available (bytes or nil), need, key, running_key, running_bytes.
Starting a different pair stops the running engine first, so its memory counts as free.
--]]
function Memory.shouldWarn(opts)
    if not opts.available then return false end
    if opts.running_key == opts.key then return false end
    local reclaim = opts.running_key and (opts.running_bytes or 0) or 0
    return opts.available + reclaim < opts.need
end

--- Estimated engine peak for models totalling `model_bytes` (measured: pivot 166 MiB for 2 × 16.3 MiB).
function Memory.need(model_bytes)
    return model_bytes * 4 + 40 * MiB
end

return Memory
