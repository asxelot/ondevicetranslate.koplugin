describe("Case.forModel", function()
    local Case
    setup(function() Case = require("ondevicetranslate_case") end)

    it("writes an all-caps heading in title case", function()
        assert.are.equal("The New Praetorian Guard", Case.forModel("THE NEW PRAETORIAN GUARD"))
        assert.are.equal("Chapter Nine", Case.forModel("CHAPTER NINE"))
        assert.are.equal("Chapter 9", Case.forModel("CHAPTER 9"))
    end)

    it("writes a run of capitals inside a sentence in title case", function()
        assert.are.equal("He shouted: Stop The Car Now!", Case.forModel("He shouted: STOP THE CAR NOW!"))
    end)

    it("keeps acronyms in ordinary text", function()
        assert.are.equal("The FBI arrested him in New York.", Case.forModel("The FBI arrested him in New York."))
        assert.are.equal("Ukraine joined NATO and the EU.", Case.forModel("Ukraine joined NATO and the EU."))
    end)

    it("keeps a short word on its own, which is likely an acronym", function()
        assert.are.equal("NATO", Case.forModel("NATO"))
        assert.are.equal("FBI", Case.forModel("FBI"))
    end)

    it("changes a longer word on its own", function()
        assert.are.equal("Guard", Case.forModel("GUARD"))
    end)

    it("handles Cyrillic and Greek", function()
        assert.are.equal("Новая Преторианская Гвардия", Case.forModel("НОВАЯ ПРЕТОРИАНСКАЯ ГВАРДИЯ"))
        assert.are.equal("Розділ Дев'ятий", Case.forModel("РОЗДІЛ ДЕВ'ЯТИЙ"))
        assert.are.equal("Κεφάλαιο Ένατο", Case.forModel("ΚΕΦΆΛΑΙΟ ΈΝΑΤΟ"))
    end)

    it("keeps letters after an apostrophe in lower case", function()
        assert.are.equal("Don't Stop", Case.forModel("DON'T STOP"))
        assert.are.equal("Don’t Stop", Case.forModel("DON’T STOP"))
    end)

    it("leaves ordinary text, uncased scripts and empty text alone", function()
        assert.are.equal("Where is the station?", Case.forModel("Where is the station?"))
        assert.are.equal("駅はどこですか", Case.forModel("駅はどこですか"))
        assert.are.equal("", Case.forModel(""))
    end)
end)
