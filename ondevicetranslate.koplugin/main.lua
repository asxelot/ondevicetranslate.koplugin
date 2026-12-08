--[[--
Offline translation: translates selected text on the device with Mozilla's
tiny Bergamot models, run by a bundled slimt-server engine.

@module koplugin.ondevicetranslate
--]]
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("ondevicetranslate_gettext")
local T = require("ffi/util").template

local Case = require("ondevicetranslate_case")
local Catalog = require("ondevicetranslate_catalog")
local Collate = require("ondevicetranslate_collate")
local Download = require("ondevicetranslate_download")
local Engine = require("ondevicetranslate_engine")
local LangPair = require("ondevicetranslate_langpair")
local Memory = require("ondevicetranslate_memory")
local Models = require("ondevicetranslate_models")
local Picker = require("ondevicetranslate_picker")
local Popup = require("ondevicetranslate_popup")
local Targets = require("ondevicetranslate_targets")

local VERSION = "0.1.3"
local SOURCE_URL = "https://github.com/asxelot/ondevicetranslate.koplugin"
local SETTINGS_KEY = "ondevicetranslate"
local MiB = 1024 * 1024
-- Language picker: two columns, so a name fits next to its download size;
-- as many rows as fit on the screen, up to PICKER_MAX_ROWS.
local PICKER_COLUMNS = 2
local PICKER_MAX_ROWS = 9

local OnDeviceTranslate = WidgetContainer:extend{
    name = "ondevicetranslate",
    is_doc_only = true,
}

local function mb(bytes)
    return string.format("%d MB", math.ceil((bytes or 0) / MiB))
end

--- Download size of models of `bytes`, with their vocabulary and shortlist.
local function downloadMb(bytes)
    return mb((bytes or 0) * 1.25)
end

--- KOReader's current UI language ("uk", "pt_BR"), for sorting names.
local function uiLang()
    return require("gettext").current_lang
end

local function langName(code)
    return LangPair.displayName(code, require("ui/translator"), require("gettext"))
end

--[[--
Where the selection is on screen, `{y=, h=}`, so the result can open next to it;
nil when unknown. Mirrors ReaderHighlight:_getDialogAnchor.
--]]
local function selectionAnchor(highlight)
    local st = highlight.selected_text
    local boxes = st and (st.sboxes or st.pboxes)
    if type(boxes) ~= "table" or #boxes == 0 then return nil end
    local top, bottom
    for _i, box in ipairs(boxes) do
        if highlight.ui.paging then
            box = st.pos0 and st.pos0.page and highlight.view:pageToScreenTransform(st.pos0.page, box)
        end
        if box and box.y and box.h then
            top = math.min(top or box.y, box.y)
            bottom = math.max(bottom or box.y + box.h, box.y + box.h)
        end
    end
    return top and { y = top, h = bottom - top } or nil
end

function OnDeviceTranslate:init()
    self.settings = G_reader_settings:readSetting(SETTINGS_KEY) or {}
    self.data_dir = DataStorage:getDataDir() .. "/ondevicetranslate"
    self.models_dir = self.data_dir .. "/models"
    self.catalog_cache = self.data_dir .. "/catalog.json"
    self.log_path = self.data_dir .. "/engine.log"
    self.supported = not Device:isAndroid()

    self.ui.menu:registerToMainMenu(self)
    if not self.supported then return end

    if self.ui.highlight then
        self.ui.highlight:addToHighlightDialog("13_translate_offline", function(this)
            return {
                text = _("Translate offline"),
                callback = function()
                    local text = this.selected_text and this.selected_text.text
                    local ok, anchor = pcall(selectionAnchor, this)
                    this:onClose()
                    self:translate(text, ok and anchor or nil)
                end,
            }
        end)
    end
    if self.ui.dictionary and self.ui.dictionary.addToDictButtons then
        self.ui.dictionary:addToDictButtons{
            id = "translate_offline",
            text = _("Translate offline"),
            menu_text = _("Translate offline"),
            callback = function(popup)
                self:translate(popup.word)
            end,
        }
    end
end

function OnDeviceTranslate:saveSettings()
    G_reader_settings:saveSetting(SETTINGS_KEY, self.settings)
end

function OnDeviceTranslate:ensureDataDir()
    if lfs.attributes(self.data_dir, "mode") ~= "directory" then
        lfs.mkdir(self.data_dir)
    end
end

function OnDeviceTranslate:getCatalog()
    if not self.catalog then
        self.catalog = Catalog.load(self.catalog_cache, self.path .. "/catalog-snapshot.json",
            { larger = self.settings.larger_models }) or { pairs = {} }
    end
    return self.catalog
end

function OnDeviceTranslate:getEngine()
    if self.engine then return self.engine end
    local binary = self.path .. "/bin/" .. jit.arch .. "/slimt-server"
    if lfs.attributes(binary, "mode") ~= "file" then
        return nil, T(_("This device (%1) is not supported: no engine binary at\n%2"), jit.arch, binary)
    end
    -- Zip extraction on non-FAT storage may drop the executable bit.
    os.execute("chmod +x '" .. binary:gsub("'", "'\\''") .. "' 2>/dev/null")
    self:ensureDataDir()
    local log_size = lfs.attributes(self.log_path, "size")
    if log_size and log_size > 256 * 1024 then os.remove(self.log_path) end
    self.engine = Engine.new{
        binary = binary,
        log_path = self.log_path,
        scheduler = {
            scheduleIn = function(sec, fn) UIManager:scheduleIn(sec, fn) end,
            unschedule = function(fn) UIManager:unschedule(fn) end,
        },
    }
    return self.engine
end

-- Languages ------------------------------------------------------------------

function OnDeviceTranslate:getBookSetting(key)
    return self.ui.doc_settings and self.ui.doc_settings:readSetting(key)
end

function OnDeviceTranslate:setBookSetting(key, value)
    if self.ui.doc_settings then
        self.ui.doc_settings:saveSetting(key, value)
    end
end

function OnDeviceTranslate:getSourceLang()
    local known = {}
    for _i, e in pairs(self:getCatalog().pairs) do
        known[e.src], known[e.tgt] = true, true
    end
    return LangPair.pickSource(self:getBookSetting("ondevicetranslate_src"),
        self.ui.doc_props and self.ui.doc_props.language, self.settings.source_lang, known)
end

--- Target languages in order of priority (Tools → Offline translation → Translate to).
function OnDeviceTranslate:getTargetList()
    local ok, Translator = pcall(require, "ui/translator")
    local translator_tgt = ok and LangPair.normalize(Translator:getTargetLanguage()) or nil
    return Targets.list(self.settings.target_langs, self.settings.target_lang, translator_tgt)
end

function OnDeviceTranslate:setTargetList(list)
    self.settings.target_langs = list
    self.settings.target_lang = nil -- the single language of older versions
    self:saveSettings()
end

--- The book's own target if one is set, else the first language in the list with a model.
function OnDeviceTranslate:getTargetLang()
    if self:getBookSetting("ondevicetranslate_tgt") then
        return self:getBookSetting("ondevicetranslate_tgt")
    end
    return Targets.pick(self:getSourceLang(), self:getTargetList(),
        Models.scan(self.models_dir), Catalog.available(self:getCatalog()))
end

--- Menu items for the target list: one per language (tap to move or remove it), then "Add language…".
function OnDeviceTranslate:targetMenuItems()
    local items = {}
    local function refresh(touchmenu_instance)
        touchmenu_instance.item_table = self:targetMenuItems()
        touchmenu_instance:updateItems()
    end
    local list = self:getTargetList()
    for i, code in ipairs(list) do
        table.insert(items, {
            text = T("%1. %2", i, langName(code)),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local dialog
                local function apply(new_list)
                    UIManager:close(dialog)
                    self:setTargetList(new_list)
                    refresh(touchmenu_instance)
                end
                dialog = ButtonDialog:new{
                    title = langName(code),
                    buttons = {
                        { { text = _("Move up"), enabled = i > 1,
                            callback = function() apply(Targets.move(list, i, -1)) end } },
                        { { text = _("Move down"), enabled = i < #list,
                            callback = function() apply(Targets.move(list, i, 1)) end } },
                        { { text = _("Remove"), enabled = #list > 1,
                            callback = function() apply(Targets.remove(list, i)) end } },
                    },
                }
                UIManager:show(dialog)
            end,
        })
    end
    items[#items].separator = true
    table.insert(items, {
        text = _("Add language…"),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            self:pickLanguage(_("Add language…"), nil, function(code)
                if not code then return end
                self:setTargetList(Targets.add(self:getTargetList(), code))
                refresh(touchmenu_instance)
            end, { side = "tgt", list = self:getTargetList() })
        end,
    })
    return items
end

--- All language codes that appear in the catalog, sorted by display name in the UI language.
function OnDeviceTranslate:catalogLanguages()
    local seen, list = {}, {}
    for _i, e in pairs(self:getCatalog().pairs) do
        for _j, code in ipairs({ e.src, e.tgt }) do
            if not seen[code] then
                seen[code] = true
                table.insert(list, code)
            end
        end
    end
    return Collate.sort(list, uiLang(), langName)
end

--[[--
Shows the catalog languages a page at a time; calls on_pick(code), with nil for
the `auto_text` button. `opts.side` ("src" or "tgt") and `opts.other` (the
language on the other side) let each button show whether its models are
installed or how much they download; `opts.current` opens on its page.
--]]
--- Language rows that fit on one picker page, measured with KOReader's own widgets.
local function pickerRows(title)
    local ButtonTable = require("ui/widget/buttontable")
    local Size = require("ui/size")
    local Screen = Device.screen
    local row = { { text = "Ag" }, { text = "Ag" } }
    local one = ButtonTable:new{ width = Screen:getWidth(), buttons = { row } }
    local two = ButtonTable:new{ width = Screen:getWidth(), buttons = { row, row } }
    local probe = ButtonDialog:new{ title = title, buttons = { row } }
    -- ButtonDialog leaves this much around its buttons before it starts to scroll.
    local reserved = probe.top_to_content_offset + Size.padding.buttontable + Size.margin.default
    local row_h = two:getSize().h - one:getSize().h
    local first_h = one:getSize().h - row_h -- table padding that comes with the first row
    one:free() two:free() probe:free()
    local fixed_rows = 2 -- the "auto" row and the page row
    return Picker.rowsThatFit(Screen:getHeight(), reserved + first_h, row_h, fixed_rows, PICKER_MAX_ROWS)
end

function OnDeviceTranslate:pickLanguage(title, auto_text, on_pick, opts)
    opts = opts or {}
    local installed = Models.scan(self.models_dir)
    local catalog = self:getCatalog()
    local function statusOf(code)
        if opts.list then
            return Picker.listStatus(code, installed, opts.list)
        elseif opts.other and opts.side == "tgt" then
            return Picker.status(opts.other, code, installed, catalog)
        elseif opts.other and opts.side == "src" then
            return Picker.status(code, opts.other, installed, catalog)
        end
    end
    local entries = Picker.arrange(self:catalogLanguages(), statusOf)
    local rows = pickerRows(title)
    local pages = Picker.paginate(entries, PICKER_COLUMNS * rows)
    local dialog
    local show
    local function choose(code)
        UIManager:close(dialog)
        on_pick(code)
    end
    local function build(n)
        local buttons, row = {}, {}
        if auto_text then
            table.insert(buttons, { { text = auto_text, callback = function() choose(nil) end } })
        end
        for _i, e in ipairs(pages[n]) do
            table.insert(row, {
                text = Picker.label(langName(e.code), e.status, downloadMb),
                font_bold = e.code == opts.current,
                enabled = e.enabled,
                callback = function() choose(e.code) end,
            })
            if #row == PICKER_COLUMNS then
                table.insert(buttons, row)
                row = {}
            end
        end
        if #row > 0 then
            while #row < PICKER_COLUMNS do table.insert(row, { text = "", enabled = false }) end
            table.insert(buttons, row)
        end
        if #pages > 1 then
            local function go(to)
                return function()
                    UIManager:close(dialog)
                    show(to)
                end
            end
            table.insert(buttons, {
                { icon = "chevron.left", enabled = n > 1, callback = go(n - 1) },
                { text = T("%1 / %2", n, #pages), enabled = false },
                { icon = "chevron.right", enabled = n < #pages, callback = go(n + 1) },
            })
        end
        return ButtonDialog:new{ title = title, buttons = buttons }
    end
    function show(n)
        dialog = build(n)
        UIManager:show(dialog)
    end
    -- A UI plugin may draw taller buttons than measured: drop rows until a page
    -- fits without scrolling (ButtonDialog scrolls through a cropping_widget).
    local key = function(e) return e.code end
    local probe = build(Picker.pageOf(pages, opts.current, key))
    while probe.cropping_widget and rows > 3 do
        probe:free()
        rows = rows - 1
        pages = Picker.paginate(entries, PICKER_COLUMNS * rows)
        probe = build(Picker.pageOf(pages, opts.current, key))
    end
    dialog = probe
    UIManager:show(dialog)
end

-- Translation ------------------------------------------------------------------

--- Translates `text`; `anchor` ({y=, h=}) places the result next to the selection.
function OnDeviceTranslate:translate(text, anchor)
    if not self.supported then return end
    text = text and text:gsub("^%s+", ""):gsub("%s+$", "")
    if not text or text == "" then return end

    local src, tgt = self:getSourceLang(), self:getTargetLang()
    local installed = Models.scan(self.models_dir)
    local catalog = self:getCatalog()
    local r = LangPair.resolve(src, tgt, installed, Catalog.available(catalog))
    local languages = {
        text = _("Languages…"),
        callback = function() self:chooseBookLanguages(function() self:translate(text, anchor) end) end,
    }

    if r.kind == "same" then
        Popup.error(_("Source and target language are the same.\nChange them with Languages… or in Tools → Offline translation."), languages)
        return
    elseif r.kind == "unavailable" then
        if not src then
            Popup.error(_("The book's language is unknown.\nChoose it with Languages… or set a source language in Tools → Offline translation."), languages)
        else
            Popup.error(T(_("No offline model for %1 → %2."), langName(src), langName(tgt)), languages)
        end
        return
    elseif r.kind == "missing" then
        local pair = r.missing[1]
        local e = catalog.pairs[pair]
        -- TRANSLATORS: %1 and %2 are language names, %3 a size such as "21 MB".
        local question = T(_("%1 → %2 needs a download of about %3.\n\nDownload now?"),
            langName(src), langName(tgt), downloadMb(e and e.size or 0))
        UIManager:show(ConfirmBox:new{
            text = question,
            ok_text = _("Download"),
            ok_callback = function()
                self:downloadPairs(r.missing, function() self:translate(text, anchor) end)
            end,
        })
        return
    end

    local spec = { key = table.concat(r.pairs, "+"), models = {} }
    local model_bytes = 0
    for _i, pair in ipairs(r.pairs) do
        local m = installed[pair]
        table.insert(spec.models, { dir = m.dir, model = m.model, vocab = m.vocab, shortlist = m.shortlist })
        model_bytes = model_bytes + (lfs.attributes(m.dir .. "/" .. m.model, "size") or 0)
    end

    local run = function() self:runTranslation(spec, text, src, tgt, anchor) end
    local engine = self:getEngine()
    local need = Memory.need(model_bytes)
    local avail = Memory.read()
    if engine and Memory.shouldWarn{ available = avail, need = need, key = spec.key,
                                     running_key = engine:runningKey(), running_bytes = engine:rss() } then
        UIManager:show(ConfirmBox:new{
            text = T(_("Free memory is low (%1 free, about %2 needed). KOReader could be closed by the system.\n\nTranslate anyway?"),
                mb(avail), mb(need)),
            ok_text = _("Translate"),
            ok_callback = run,
        })
        return
    end
    run()
end

function OnDeviceTranslate:runTranslation(spec, text, src, tgt, anchor)
    local engine, err = self:getEngine()
    if not engine then
        Popup.error(err)
        return
    end
    local handle
    local progress = Popup.progress(function()
        if handle then handle:cancel() end
    end)
    handle = engine:translate(spec, Case.forModel(text), function(ok, result)
        Popup.closeProgress(progress)
        if ok then
            Popup.result{
                source = text, translation = result, src = src, tgt = tgt,
                src_name = langName(src), tgt_name = langName(tgt), anchor = anchor,
                on_google = function()
                    require("ui/translator"):showTranslation(text, true, src, tgt)
                end,
                on_languages = function()
                    self:chooseBookLanguages(function() self:translate(text, anchor) end)
                end,
            }
        elseif result == "cancelled" or result == "empty" then
            return
        elseif result == "timeout" then
            Popup.error(_("Offline translation took too long and was stopped."))
        else
            logger.warn("OnDeviceTranslate: engine error:", result)
            Popup.error(T(_("Offline translation failed:\n%1"), result))
        end
    end)
end

function OnDeviceTranslate:chooseBookLanguages(on_done)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Languages for this book"),
        buttons = {
            { {
                -- TRANSLATORS: Button in the per-book language dialog; %1 is a language name, e.g. "From: English".
                text = T(_("From: %1"), langName(self:getSourceLang())),
                callback = function()
                    UIManager:close(dialog)
                    -- TRANSLATORS: Title of a language picker, and its first button: use the language from the book's metadata.
                    self:pickLanguage(_("Translate from"), _("Book language"), function(code)
                        self:setBookSetting("ondevicetranslate_src", code)
                        self:chooseBookLanguages(on_done)
                    end, { side = "src", other = self:getTargetLang(), current = self:getBookSetting("ondevicetranslate_src") })
                end,
            } },
            { {
                text = T(_("To: %1"), langName(self:getTargetLang())),
                callback = function()
                    UIManager:close(dialog)
                    -- TRANSLATORS: "Default" button: use the target language set in the plugin menu.
                    self:pickLanguage(_("Translate to"), _("Default"), function(code)
                        self:setBookSetting("ondevicetranslate_tgt", code)
                        self:chooseBookLanguages(on_done)
                    end, { side = "tgt", other = self:getSourceLang(), current = self:getBookSetting("ondevicetranslate_tgt") })
                end,
            } },
            { {
                text = _("Translate again"),
                callback = function()
                    UIManager:close(dialog)
                    on_done()
                end,
            } },
        },
    }
    UIManager:show(dialog)
end

-- Models ---------------------------------------------------------------------

--- Downloads the given pairs one after another, then calls on_success.
function OnDeviceTranslate:downloadPairs(pairs_list, on_success)
    local catalog = self:getCatalog()
    self:ensureDataDir()
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            Models.removePartials(self.models_dir)
            for _i, pair in ipairs(pairs_list) do
                local e = catalog.pairs[pair]
                if not e then
                    Popup.error(T(_("No model for %1 in the model list."), pair))
                    return
                end
                local models_dir = self.models_dir
                local completed, ok, err = Trapper:dismissableRunInSubprocess(function()
                    return Download.install(e, models_dir)
                end, T(_("Downloading %1 → %2 (%3)…"), langName(e.src), langName(e.tgt), downloadMb(e.size)))
                if not completed then
                    -- The killed subprocess can't clean up; it may take a moment to die, so sweep twice.
                    Models.removePartials(models_dir)
                    UIManager:scheduleIn(3, function() Models.removePartials(models_dir) end)
                    Popup.error(_("Download cancelled."))
                    return
                end
                if not ok then
                    Popup.error(T(_("Download failed:\n%1"), tostring(err)))
                    return
                end
            end
            UIManager:show(InfoMessage:new{ text = _("Model installed."), timeout = 2 })
            if on_success then on_success() end
        end)
    end)
end

function OnDeviceTranslate:refreshCatalog()
    self:ensureDataDir()
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            local completed, raw = Trapper:dismissableRunInSubprocess(function()
                local http = require("socket.http")
                local ltn12 = require("ltn12")
                local socket = require("socket")
                local socketutil = require("socketutil")
                local sink = {}
                socketutil:set_timeout()
                local code = socket.skip(1, http.request{ url = Catalog.URL, sink = ltn12.sink.table(sink) })
                socketutil:reset_timeout()
                if code ~= 200 then return "" end
                return table.concat(sink)
            end, _("Fetching the model list…"), true)
            if not completed then return end
            local ok, err = Catalog.store(self.catalog_cache, raw or "")
            if ok then
                self.catalog = nil
                local n = 0
                for _i in pairs(self:getCatalog().pairs) do n = n + 1 end
                UIManager:show(InfoMessage:new{ text = T(_("Model list updated: %1 language pairs."), n), timeout = 2 })
            else
                Popup.error(T(_("Could not update the model list:\n%1"), tostring(err)))
            end
        end)
    end)
end

--[[--
Asks before deleting model `m`, then redraws `touchmenu_instance`; `rebuild`
returns the menu's new items when the list itself changes (Installed models).
--]]
function OnDeviceTranslate:confirmDelete(m, touchmenu_instance, rebuild)
    UIManager:show(ConfirmBox:new{
        text = T(_("Delete the %1 model (%2)?"), m.pair, mb(m.bytes)),
        ok_text = _("Delete"),
        ok_callback = function()
            if self.engine then self.engine:stop() end
            local ok, err = Models.delete(self.models_dir, m.pair)
            if not ok then Popup.error(tostring(err)) end
            if touchmenu_instance then
                if rebuild then touchmenu_instance.item_table = rebuild() end
                touchmenu_instance:updateItems()
            end
        end,
    })
end

--[[--
Switches between the small and the larger models. Turning larger models on asks
first, since they are slower and need more memory; either way, installed models
of the other size are then offered for download again.
--]]
function OnDeviceTranslate:setLargerModels(on, touchmenu_instance)
    local function apply()
        self.settings.larger_models = on or nil
        self:saveSettings()
        self.catalog = nil
        self:stopEngine()
        if touchmenu_instance then touchmenu_instance:updateItems() end
        self:offerRedownload()
    end
    if not on then
        apply()
        return
    end
    UIManager:show(ConfirmBox:new{
        text = _("Larger models translate better, but they are slower: each sentence takes about twice as long. They also need about twice the memory and download size; on a device with little free memory the system could close KOReader.\n\nOnly some language pairs have a larger model; the others have just one size.\n\nUse larger models?"),
        ok_callback = apply,
    })
end

--- Offers to download again the installed models that are not the size now chosen.
function OnDeviceTranslate:offerRedownload()
    local catalog = self:getCatalog()
    local installed = Models.scan(self.models_dir)
    local list = Catalog.toRedownload(catalog, installed)
    if #list == 0 then return end
    local names, bytes, replacing = {}, 0, {}
    for _i, pair in ipairs(list) do
        local e = catalog.pairs[pair]
        table.insert(names, T("%1 → %2", langName(e.src), langName(e.tgt)))
        bytes = bytes + e.size
        table.insert(replacing, { size = e.size, old_bytes = installed[pair].bytes })
    end
    local need = Download.spaceToReplace(replacing)
    local free = Download.freeBytes(self.models_dir)
    if free and free < need then
        -- TRANSLATORS: %1 is a list of language pairs, one per line; %2 and %3 sizes such as "80 MB".
        Popup.error(T(_("Models you already have keep their old size until they are downloaded again:\n\n%1\n\nThere is not enough free space to download them again now (about %2 needed, %3 free). Free some space, then download them again from Download models."),
            table.concat(names, "\n"), mb(need), mb(free)))
        return
    end
    UIManager:show(ConfirmBox:new{
        -- TRANSLATORS: %1 is a list of language pairs, one per line; %2 a size such as "80 MB".
        text = T(_("Models you already have keep their old size until they are downloaded again:\n\n%1\n\nDownload them again now (about %2)?"),
            table.concat(names, "\n"), downloadMb(bytes)),
        ok_text = _("Download"),
        ok_callback = function() self:downloadPairs(list) end,
    })
end

-- Menu -----------------------------------------------------------------------

function OnDeviceTranslate:downloadMenu()
    local items = {}
    local rank = {}
    for i, code in ipairs(self:catalogLanguages()) do rank[code] = i end
    local function byName(a, b) return (rank[a] or 0) < (rank[b] or 0) end
    for _i, group in ipairs(Catalog.groupBySource(self:getCatalog(), byName)) do
        local sub = {}
        for _j, e in ipairs(group.entries) do
            table.insert(sub, {
                text_func = function()
                    local installed = Models.scan(self.models_dir)[e.pair]
                    local text = T("%1 → %2 · %3", langName(e.src), langName(e.tgt), downloadMb(e.size))
                    -- TRANSLATORS: Tag after a model in the download list: Mozilla has not marked this model as released.
                    if e.preview then text = text .. " · " .. _("preview") end
                    if installed then text = text .. " · ✓" end
                    return text
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local installed = Models.scan(self.models_dir)[e.pair]
                    if installed then
                        self:confirmDelete(installed, touchmenu_instance)
                    else
                        self:downloadPairs({ e.pair }, function()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                    end
                end,
            })
        end
        -- TRANSLATORS: Download menu entry grouping models by source language, e.g. "From English".
        table.insert(items, { text = T(_("From %1"), langName(group.src)), sub_item_table = sub })
    end
    return items
end

function OnDeviceTranslate:installedMenu()
    local items = {}
    local installed = Models.scan(self.models_dir)
    local function title(pair)
        local src, tgt = pair:match("^(%l+)%-(%l+)$")
        return T("%1 → %2", langName(src), langName(tgt))
    end
    local names = {}
    for pair in pairs(installed) do table.insert(names, pair) end
    Collate.sort(names, uiLang(), title)
    for _i, pair in ipairs(names) do
        local m = installed[pair]
        table.insert(items, {
            text = T("%1 · %2", title(pair), mb(m.bytes)),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                self:confirmDelete(m, touchmenu_instance, function() return self:installedMenu() end)
            end,
        })
    end
    if #items == 0 then
        table.insert(items, { text = _("No models installed yet."), enabled = false })
    end
    return items
end

function OnDeviceTranslate:addToMainMenu(menu_items)
    if not self.supported then
        menu_items.offline_translation = {
            text = _("Offline translation"),
            sorting_hint = "tools",
            callback = function()
                Popup.error(_("Offline translation is not supported on Android yet."))
            end,
        }
        return
    end
    menu_items.offline_translation = {
        text = _("Offline translation"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text_func = function()
                    local names = {}
                    for _i, code in ipairs(self:getTargetList()) do table.insert(names, langName(code)) end
                    -- TRANSLATORS: %1 is a list of languages in order of priority, e.g. "Ukrainian, English".
                    return T(_("Translate to: %1"), table.concat(names, ", "))
                end,
                help_text = _("Each translation goes to the first language in this list that has a model for the book's language."),
                sub_item_table_func = function() return self:targetMenuItems() end,
            },
            {
                text_func = function()
                    return T(_("Source language: %1"), self.settings.source_lang
                        -- TRANSLATORS: Lower case; shown as the value in "Source language: %1".
                        and langName(self.settings.source_lang) or _("book language"))
                end,
                help_text = _("Used when the book does not say which language it is in."),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    self:pickLanguage(_("Source language"), _("Book language"), function(code)
                        self.settings.source_lang = code
                        self:saveSettings()
                        touchmenu_instance:updateItems()
                    end, { side = "src", other = self:getTargetLang(), current = self.settings.source_lang })
                end,
                separator = true,
            },
            {
                text = _("Download models"),
                sub_item_table_func = function() return self:downloadMenu() end,
            },
            {
                text = _("Installed models"),
                sub_item_table_func = function() return self:installedMenu() end,
            },
            {
                text = _("Larger models (better, slower)"),
                checked_func = function() return self.settings.larger_models == true end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    self:setLargerModels(not self.settings.larger_models, touchmenu_instance)
                end,
            },
            {
                text = _("Install from a computer"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = T(_("Copy a model folder (for example en-uk) containing model.*.bin, vocab.*.spm and lex.*.bin into:\n\n%1\n\nUse tools/fetch-model.py from %2 to download one on a computer."),
                            self.models_dir, SOURCE_URL),
                    })
                end,
            },
            {
                text = _("Refresh model list"),
                keep_menu_open = true,
                callback = function() self:refreshCatalog() end,
                separator = true,
            },
            {
                text = _("About"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = T(_("Offline translation %1\n\nTranslation runs on this device with Mozilla's Firefox Translations models and the slimt engine (GPL-2.0).\n\nSource code: %2"),
                            VERSION, SOURCE_URL),
                    })
                end,
            },
        },
    }
end

-- Lifecycle ------------------------------------------------------------------

function OnDeviceTranslate:stopEngine()
    if self.engine then self.engine:stop() end
end

function OnDeviceTranslate:onSuspend() self:stopEngine() end
function OnDeviceTranslate:onCloseDocument() self:stopEngine() end
function OnDeviceTranslate:onExit() self:stopEngine() end
function OnDeviceTranslate:onCloseWidget() self:stopEngine() end

return OnDeviceTranslate
