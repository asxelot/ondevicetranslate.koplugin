describe("Memory", function()
    local Memory
    setup(function() Memory = require("ondevicetranslate_memory") end)
    local MiB = 1024 * 1024

    it("reads MemAvailable", function()
        assert.are.equal(1000 * 1024, Memory.available("MemTotal: 5000 kB\nMemFree: 10 kB\nMemAvailable: 1000 kB\n"))
    end)
    it("estimates free + buffers + cached on kernels without MemAvailable", function()
        assert.are.equal((100 + 20 + 300) * 1024,
            Memory.available("MemTotal: 5000 kB\nMemFree: 100 kB\nBuffers: 20 kB\nCached: 300 kB\nSwapCached: 7 kB\n"))
    end)
    it("is nil without usable data", function()
        assert.is_nil(Memory.available(nil))
        assert.is_nil(Memory.available("garbage"))
    end)
    describe("shouldWarn", function()
        it("warns when a new engine would not fit", function()
            assert.is_true(Memory.shouldWarn{ available = 100 * MiB, need = 170 * MiB, key = "ru-en+en-uk" })
        end)
        it("counts the memory a running engine for another pair gives back", function()
            -- Kindle: 108 MiB free with the en-uk engine (85 MiB) loaded; ru-en+en-uk needs 171 MiB.
            assert.is_false(Memory.shouldWarn{ available = 108 * MiB, need = 171 * MiB, key = "ru-en+en-uk",
                running_key = "en-uk", running_bytes = 85 * MiB })
        end)
        it("never warns when the engine for this pair is already loaded", function()
            assert.is_false(Memory.shouldWarn{ available = 10 * MiB, need = 170 * MiB, key = "en-uk",
                running_key = "en-uk", running_bytes = 85 * MiB })
        end)
        it("does not warn when free memory is unknown", function()
            assert.is_false(Memory.shouldWarn{ need = 170 * MiB, key = "en-uk" })
        end)
    end)
    it("needs four times the model bytes plus 40 MiB", function()
        assert.are.equal(4 * 10 * MiB + 40 * MiB, Memory.need(10 * MiB))
    end)
end)
