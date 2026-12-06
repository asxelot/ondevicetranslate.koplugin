-- Plugin files that use gettext's `_` must not shadow it with a loop variable:
-- `for _, x in ...` turns `_()` inside the loop into "attempt to call a number value".
describe("plugin sources", function()
    local lfs = require("libs/libkoreader-lfs")
    local dir = "/w/ondevicetranslate.koplugin"
    for name in lfs.dir(dir) do
        if name:match("%.lua$") then
            it(name .. " does not shadow gettext _", function()
                local f = assert(io.open(dir .. "/" .. name))
                local src = f:read("*a")
                f:close()
                if src:find('local _ = require%("gettext"%)') then
                    local line = 0
                    for l in (src .. "\n"):gmatch("(.-)\n") do
                        line = line + 1
                        assert.is_nil(l:match("for%s+_%s*[,=]") or l:match("function%s*%(%s*_%s*[,)]"),
                            name .. ":" .. line .. " shadows _: " .. l)
                    end
                end
            end)
        end
    end
end)
