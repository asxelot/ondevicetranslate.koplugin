local ok, _ = pcall(require, "ondevicetranslate_gettext")
if not ok then _ = require("gettext") end
return {
    fullname = _("Offline translation"),
    description = _([[Translates selected text on the device, without internet, using Mozilla's open translation models. Download a language pair once (about 20 MB) from Tools → Offline translation.]]),
}
