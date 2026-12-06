--[[--
Layout arithmetic for the result window, kept free of widgets so it can be tested.
--]]
local Layout = {}

--[[--
Splits `avail` pixels between the translation (`trans_h` tall) and the original
(`orig_h` tall). Both show in full when they fit; otherwise the translation gets
at least two thirds, and either one takes what the other does not need.
Returns translation height, original height.
--]]
function Layout.splitHeights(trans_h, orig_h, avail)
    local t = math.min(trans_h, math.max(math.floor(avail * 2 / 3), avail - orig_h))
    local o = math.min(orig_h, avail - t)
    return t, o
end

return Layout
