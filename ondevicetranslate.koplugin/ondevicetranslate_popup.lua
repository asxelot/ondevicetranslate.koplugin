--[[--
Widgets shown by the Offline translation plugin.
--]]
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("ondevicetranslate_gettext")
local T = require("ffi/util").template

local Popup = {}

--- "Translating…" message; tapping it calls `on_cancel`. Close it with Popup.closeProgress.
function Popup.progress(on_cancel)
    local widget = InfoMessage:new{
        text = _("Translating offline…\n\nTap to cancel."),
        dismiss_callback = on_cancel,
    }
    UIManager:show(widget)
    UIManager:forceRePaint()
    return widget
end

function Popup.closeProgress(widget)
    if widget then
        widget.dismiss_callback = nil -- closing on completion is not a cancel
        UIManager:close(widget)
    end
end

-- Result window ---------------------------------------------------------------

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Layout = require("ondevicetranslate_layout")
local LineWidget = require("ui/widget/linewidget")
local MovableContainer = require("ui/widget/container/movablecontainer")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen

local ResultWindow = InputContainer:extend{
    title = nil,
    translation = nil,
    source = nil,
    src = nil, -- language codes, for hyphenation and text direction
    tgt = nil,
    buttons = nil,
    anchor = nil, -- {y=, h=} of the selection on screen, or nil to center
}

function ResultWindow:init()
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local width = math.floor(math.min(screen_w, screen_h) * 0.9)
    local pad = Size.padding.large
    local text_w = width - 2 * Size.border.window - 2 * pad
    local trans_face = Font:getFace("cfont", 22)
    local orig_face = Font:getFace("cfont", 18)

    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    if Device:isTouchDevice() then
        self.ges_events.TapClose = {
            GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h } },
        }
    end

    local title_bar = TitleBar:new{
        width = width - 2 * Size.border.window,
        align = "left",
        title = self.title,
        title_shrink_font_to_fit = true,
        with_bottom_line = true,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
    local button_table = ButtonTable:new{
        width = width - 2 * Size.border.window,
        buttons = self.buttons,
        zero_sep = true,
        show_parent = self,
    }

    -- Text heights, measured at the width a ScrollTextWidget leaves for text.
    local inner_w = text_w - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span
    local function measure(text, face)
        local w = TextBoxWidget:new{ text = text, face = face, width = inner_w, for_measurement_only = true }
        local h, line_h = w:getTextHeight(), w:getLineHeight()
        w:free()
        return h, line_h
    end
    local trans_h, trans_line = measure(self.translation, trans_face)
    local orig_h, orig_line = measure(self.source, orig_face)
    local gap = Size.padding.default
    local fixed = title_bar:getSize().h + button_table:getSize().h + 2 * Size.border.window + 4 * gap + Size.line.thin
    local avail = Layout.maxWindowHeight(screen_h) - fixed
    local t, o = Layout.splitHeights(trans_h, orig_h, avail)
    -- whole lines only, at least one of each
    t = math.max(trans_line, math.floor(t / trans_line) * trans_line)
    o = math.max(orig_line, math.floor(o / orig_line) * orig_line)

    local function textArea(text, face, height, lang, fgcolor)
        return ScrollTextWidget:new{
            text = text, face = face, width = text_w, height = height, lang = lang,
            auto_para_direction = true, fgcolor = fgcolor, dialog = self,
        }
    end
    local body = VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = gap },
        textArea(self.translation, trans_face, t, self.tgt),
        VerticalSpan:new{ width = gap },
        LineWidget:new{ background = Blitbuffer.COLOR_GRAY, dimen = Geom:new{ w = text_w, h = Size.line.thin } },
        VerticalSpan:new{ width = gap },
        textArea(self.source, orig_face, o, self.src, Blitbuffer.COLOR_DARK_GRAY),
        VerticalSpan:new{ width = gap },
    }
    local anchor = self.anchor
    self.movable = MovableContainer:new{
        anchor = anchor and function()
            return { y = anchor.y, h = anchor.h }, true -- below the selection if it fits, else above
        end,
        FrameContainer:new{
            background = Blitbuffer.COLOR_WHITE,
            bordersize = Size.border.window,
            radius = Size.radius.window,
            padding = 0,
            VerticalGroup:new{
                title_bar,
                FrameContainer:new{ bordersize = 0, padding = 0, padding_left = pad, padding_right = pad, body },
                button_table,
            },
        },
    }
    self[1] = CenterContainer:new{ dimen = Screen:getSize(), self.movable }
end

function ResultWindow:onShow()
    UIManager:setDirty(self, function() return "ui", self.movable.dimen end)
end

function ResultWindow:onCloseWidget()
    UIManager:setDirty(nil, function() return "flashui", self.movable.dimen end)
end

function ResultWindow:onClose()
    UIManager:close(self)
    return true
end

function ResultWindow:onTapClose(_arg, ges)
    if ges.pos:notIntersectWith(self.movable.dimen) then
        self:onClose()
    end
    return true
end

--[[--
Shows a translation near the selection. opts: source, translation, src, tgt
(codes), src_name, tgt_name, anchor ({y=, h=} on screen, optional),
on_google, on_languages.
--]]
function Popup.result(opts)
    local window
    window = ResultWindow:new{
        title = T("%1 → %2", opts.src_name or opts.src, opts.tgt_name or opts.tgt),
        translation = opts.translation,
        source = opts.source,
        src = opts.src,
        tgt = opts.tgt,
        anchor = opts.anchor,
        buttons = {
            {
                {
                    text = _("Copy"),
                    enabled = Device:hasClipboard(),
                    callback = function()
                        Device.input.setClipboardText(opts.translation)
                        UIManager:show(InfoMessage:new{ text = _("Translation copied."), timeout = 1 })
                    end,
                },
                {
                    text = _("Languages…"),
                    callback = function()
                        UIManager:close(window)
                        opts.on_languages()
                    end,
                },
                {
                    -- TRANSLATORS: Button that opens the same text in KOReader's Google translator, which needs the internet.
                    text = _("Google (online)"),
                    callback = function()
                        UIManager:close(window)
                        opts.on_google()
                    end,
                },
            },
        },
    }
    UIManager:show(window)
    return window
end

--- Shows `msg`; with `action` ({text, callback}) it offers that button next to Close.
function Popup.error(msg, action)
    if action then
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = msg,
            ok_text = action.text,
            ok_callback = action.callback,
            cancel_text = _("Close"),
        })
        return
    end
    UIManager:show(InfoMessage:new{ text = msg })
end

return Popup
