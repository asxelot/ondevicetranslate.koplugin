--[[--
Line protocol spoken with slimt-server.

The engine prints `READY` once loaded, then one `OK <text>` or `ERR <msg>`
line per request line. Text is escaped: backslash -> `\\`, LF -> `\n`,
CR dropped.
--]]
local Protocol = {}

function Protocol.escape(s)
    return (s:gsub("\r", ""):gsub("\\", "\\\\"):gsub("\n", "\\n"))
end

function Protocol.unescape(s)
    return (s:gsub("\r", ""):gsub("\\([n\\])", function(c)
        return c == "n" and "\n" or "\\"
    end))
end

--- Returns kind ("READY", "OK", "ERR" or "?") and the unescaped payload.
function Protocol.parseLine(line)
    if line == "READY" then
        return "READY", ""
    end
    local kind, payload = line:match("^(%u+) (.*)$")
    if kind == "OK" or kind == "ERR" then
        return kind, Protocol.unescape(payload)
    end
    return "?", line
end

return Protocol
