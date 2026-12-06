-- busted helper: run plugin modules outside KOReader.
package.path = "/w/ondevicetranslate.koplugin/?.lua;/w/spec/?.lua;/koreader/base/?.lua;" .. package.path

local noop = function() end
package.loaded.logger = { dbg = noop, info = noop, warn = noop, err = noop }
package.loaded.gettext = setmetatable({}, { __call = function(_, s) return s end })

local dkjson = require("dkjson")
package.loaded.json = {
    encode = function(t) return dkjson.encode(t) end,
    decode = function(s)
        local v, _, err = dkjson.decode(s)
        if err then error(err) end
        return v
    end,
}

package.loaded["libs/libkoreader-lfs"] = require("lfs")
