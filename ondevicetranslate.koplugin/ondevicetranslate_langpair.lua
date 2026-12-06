--[[--
Language codes and choosing which installed models translate src -> tgt.
--]]
local LangPair = {}

-- ISO 639-2 (bibliographic and terminology), legacy and English names for the
-- catalog languages, plus a few common ones without tiny models.
local ALIASES = {}
for code, names in pairs({
    az = "aze azerbaijani", be = "bel belarusian", bn = "ben bengali bangla", bs = "bos bosnian",
    ca = "cat catalan", cs = "ces cze czech", da = "dan danish", el = "ell gre greek",
    en = "eng english", fa = "fas per persian farsi", fi = "fin finnish", gu = "guj gujarati",
    he = "heb iw hebrew", hi = "hin hindi", hr = "hrv croatian", hu = "hun hungarian",
    id = "ind in indonesian", ja = "jpn japanese", kn = "kan kannada", ko = "kor korean",
    lt = "lit lithuanian", lv = "lav latvian", ml = "mal malayalam", ms = "msa may malay",
    nb = "nob bokmal no nor norwegian", nn = "nno nynorsk", ro = "ron rum romanian",
    ru = "rus russian", sk = "slk slo slovak", sl = "slv slovenian slovene", sq = "sqi alb albanian",
    sr = "srp serbian", sv = "swe swedish", ta = "tam tamil", te = "tel telugu",
    tr = "tur turkish", uk = "ukr ukrainian", vi = "vie vietnamese", zh = "zho chi chinese",
    pl = "pol polish", de = "deu ger german", fr = "fra fre french", es = "spa spanish",
}) do
    for name in names:gmatch("%S+") do ALIASES[name] = code end
end

--- "en-GB" -> "en", "pt_BR" -> "pt", "UKR" -> "uk", "en, fr" -> "en"; nil for empty input.
function LangPair.normalize(code)
    if type(code) ~= "string" then return nil end
    code = code:lower():match("^%s*(%a+)")
    if not code then return nil end
    return ALIASES[code] or code
end

--[[--
Source language: the per-book choice, else book metadata the catalog knows
(`known` is a set of codes), else the setting, else the metadata as is
(so a "no model" message can still name it).
--]]
function LangPair.pickSource(book_choice, metadata, setting, known)
    if book_choice then return book_choice end
    local meta = LangPair.normalize(metadata)
    if meta and known[meta] then return meta end
    return setting or meta
end

--[[--
Decides how to translate `src` -> `tgt`, always with one direct model (never
through English with two: that needs twice the memory of small devices).

`installed` and `available` are sets keyed by "xx-yy". Returns one of
`{kind="same"}`, `{kind="direct", pairs={..}}`, `{kind="missing", missing={..}}`
or `{kind="unavailable"}`.
--]]
function LangPair.resolve(src, tgt, installed, available)
    if not src or not tgt then return { kind = "unavailable" } end
    if src == tgt then return { kind = "same" } end
    local direct = src .. "-" .. tgt
    if installed[direct] then return { kind = "direct", pairs = { direct } } end
    if available[direct] then return { kind = "missing", missing = { direct } } end
    return { kind = "unavailable" }
end

-- English names, as in KOReader's catalog, of catalog languages KOReader's translator lacks.
local EXTRA_NAMES = { nb = "Norwegian Bokmål", nn = "Norwegian Nynorsk", hbs = "Serbo-Croatian" }

--[[--
Name of language `code` in the current UI language. `translator` is KOReader's
ui/translator, whose names are fixed in the language KOReader started in, so the
English name goes through `gettext` (KOReader's) again.
--]]
function LangPair.displayName(code, translator, gettext)
    if not code then return "?" end
    local name, known = translator:getLanguageName(code, code)
    if not known and EXTRA_NAMES[code] then name = EXTRA_NAMES[code] end
    if not name or name == "" then return code end
    return gettext(name)
end

return LangPair
