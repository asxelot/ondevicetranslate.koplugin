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

--[[--
The tallest the result window may grow for `screen_h` pixels of screen: nine
tenths, so a long translation shows mostly without scrolling and the book still
peeks out around it. Short translations stay as small as their text.
--]]
function Layout.maxWindowHeight(screen_h)
    return math.floor(screen_h * 0.9)
end

return Layout
