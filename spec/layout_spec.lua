describe("Layout.splitHeights", function()
    local Layout
    setup(function() Layout = require("ondevicetranslate_layout") end)

    it("shows both in full when they fit", function()
        assert.are.same({ 100, 50 }, { Layout.splitHeights(100, 50, 400) })
    end)
    it("gives a long translation the room a short original leaves", function()
        assert.are.same({ 350, 50 }, { Layout.splitHeights(1000, 50, 400) })
    end)
    it("gives a long original the room a short translation leaves", function()
        assert.are.same({ 100, 300 }, { Layout.splitHeights(100, 1000, 400) })
    end)
    it("gives the translation two thirds when both are long", function()
        assert.are.same({ 266, 134 }, { Layout.splitHeights(1000, 1000, 400) })
    end)
end)

describe("Layout.maxWindowHeight", function()
    local Layout
    setup(function() Layout = require("ondevicetranslate_layout") end)

    it("lets a long translation fill nine tenths of the screen", function()
        assert.are.equal(1483, Layout.maxWindowHeight(1648))
        assert.are.equal(720, Layout.maxWindowHeight(800))
    end)
end)
