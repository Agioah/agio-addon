-- Font resolver for Agio.Theme (SPEC §7, D4, D5).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local FONT_DIR = "Interface\\AddOns\\Agio\\Media\\Fonts\\"

local FAMILY_FILES = {
  Inter = {
    [400] = FONT_DIR .. "Inter-Regular.ttf",
    [500] = FONT_DIR .. "Inter-Medium.ttf",
    [600] = FONT_DIR .. "Inter-SemiBold.ttf",
    [700] = FONT_DIR .. "Inter-Bold.ttf",
    [800] = FONT_DIR .. "Inter-ExtraBold.ttf",
  },
  Manrope = {
    [400] = FONT_DIR .. "Manrope-Regular.ttf",
    [500] = FONT_DIR .. "Manrope-Medium.ttf",
    [600] = FONT_DIR .. "Manrope-SemiBold.ttf",
    [700] = FONT_DIR .. "Manrope-Bold.ttf",
    [800] = FONT_DIR .. "Manrope-ExtraBold.ttf",
  },
}

-- The client has no letter spacing: the fonts of the spaced texts carry it in their advances (the private design tools, fit_fonts.py).
-- `caps` is the capital label (.lb) and `title` / `wide` the heading of the skins that space it (--tls).
local TRACKED_FILES = {
  caps = {
    Inter = FONT_DIR .. "Inter-Bold-Caps.ttf",
    Manrope = FONT_DIR .. "Manrope-Bold-Caps.ttf",
  },
  title = {
    Inter = { [700] = FONT_DIR .. "Inter-Bold-Title.ttf" },
  },
  wide = {
    Inter = { [700] = FONT_DIR .. "Inter-Bold-Wide.ttf" },
  },
}

-- The scripts the bundled fonts cannot draw (issue #147). Korean and Chinese have no bundled font at all: the text takes the
-- client's own font for the script, which is the client's standard font when the client itself runs in that language, else
-- the file the client ships for it. A file the client lacks is retried and then falls back to the standard font (Text.lua).
-- Russian is in the full Bold files, but not in the spaced subsets (TRACKED_FILES): those are not used for it.
local SCRIPT_FONTS = {
	ko = { locale = "koKR", file = "Fonts\\2002.TTF" },
	zhCN = { locale = "zhCN", file = "Fonts\\ARKai_C.ttf" },
	zhTW = { locale = "zhTW", file = "Fonts\\bLEI00D.ttf" },
}

---@return string the language the texts are shown in
local function ShownLanguage()
	local strings = ns.Strings
	if strings and type(strings.Lang) == "function" then
		return strings.Lang()
	end
	return "en"
end

---@param lang string
---@return string|nil the client's own font for a script the bundled fonts lack; nil for every other language
local function ScriptFile(lang)
	local script = SCRIPT_FONTS[lang]
	if not script then
		return nil
	end
	local client = (type(_G.GetLocale) == "function") and _G.GetLocale() or nil
	if client == script.locale and type(_G.STANDARD_TEXT_FONT) == "string" and _G.STANDARD_TEXT_FONT ~= "" then
		return _G.STANDARD_TEXT_FONT
	end
	return script.file
end

---@param role string|nil
---@param family string
---@param weight number
---@return string|nil the spaced font of a role in the active skin, when it has one
local function TrackedFile(role, family, weight)
  if role == "label" or role == "caps" then
    return TRACKED_FILES.caps[family]
  elseif role == "title" or role == "h2" then
    local spacing = Theme.Num("tls")
    local files = spacing > 0.5 and TRACKED_FILES.wide[family] or (spacing > 0 and TRACKED_FILES.title[family]) or nil
    return files and files[weight] or nil
  end
  return nil
end

-- The weight of each role. The client draws Inter lighter than the browser draws the prototype's 400/500/600/700, so each
-- role is one step heavier than its prototype weight (body 400 -> 500, label 500 -> 600, the semibold roles 600 -> 700);
-- the sizes are the prototype's.
local ROLES = {
  body = { size = 13, weight = 500, kind = "font" },
  -- The prototype's 500 at 13 px (the label of a settings row).
  strong = { size = 13, weight = 600, kind = "font" },
  tab = { size = 13, weight = 500, kind = "font" },
  small = { size = 12, weight = 500, kind = "font" },
  label = { size = 11, weight = 600, kind = "font" },
  -- The small figures of a dense box: 12 px semibold, and the 10 px and 9 px lines around them.
  small_strong = { size = 12, weight = 700, kind = "font" },
  -- The name of the open item over its offers: 15 px semibold in the text family.
  item_title = { size = 15, weight = 700, kind = "font" },
  fine = { size = 11, weight = 500, kind = "font" },
  tiny = { size = 10, weight = 500, kind = "font" },
  tiny_caps = { size = 9, weight = 700, kind = "font" },
  button = { size = 13, weight = 700, kind = "font" },
  -- Dark text on the accent keeps the prototype's 600: the client draws it no lighter than the browser there.
  button_on = { size = 13, weight = 600, kind = "font" },
  button_small_on = { size = 12, weight = 600, kind = "font" },
  caps = { size = 11, weight = 700, kind = "font" },
  header = { size = 11, weight = 700, kind = "font" },
  -- The heading sizes are the skin's tokens (tfs for the title, hfs for h2); both are semibold in the prototype (600).
  h2 = { size = 20, weight = 700, kind = "font" },
  title = { size = 14, weight = 700, kind = "font" },
  -- The prototype's .bt.sm: 12 px, regular.
  button_small = { size = 12, weight = 500, kind = "font" },
  logo = { size = 10, weight = 800, kind = "font" },
  kpi = { size = 22, weight = 700, kind = "font" },
  rail = { size = 9.5, weight = 700, kind = "font" },
}

---@param family string|nil
---@param weight number
---@return string, boolean
local function resolveFile(family, weight)
  local map = FAMILY_FILES[family or "Inter"] or FAMILY_FILES.Inter
  if map[weight] then
    return map[weight], false
  end
  -- A weight the family lacks takes the nearest one it has (Manrope has no 800: 700). A lighter substitute is drawn with a
  -- shadow to stand in for the weight (per D4); a heavier one needs none.
  local best = nil
  for w in pairs(map) do
    if best == nil or math.abs(w - weight) < math.abs(best - weight) then
      best = w
    end
  end
  if best then
    return map[best], best < weight
  end
  return _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", true
end

---@param role string|nil
---@return string family
---@return number weight
---@return number finalSize
function Theme.FontMetaOf(role)
  local spec = ROLES[role or "body"] or ROLES.body
  local vdata = Theme.VariationData and Theme.VariationData() or {}
  local fonts = vdata.fonts or {}
  local family = fonts[spec.kind] or fonts.font or "Inter"
  local size = spec.size
  if role == "title" then
    size = Theme.Num("tfs") > 0 and Theme.Num("tfs") or size
  elseif role == "h2" then
    size = Theme.Num("hfs") > 0 and Theme.Num("hfs") or size
  end
  local offset = 1
  if ns.Config and ns.Config.Get then
    local v = ns.Config.Get("uiFontOffset")
    if type(v) == "number" then
      offset = v
    end
  end
  local finalSize = math.max(8, math.floor((size - 1 + offset) + 0.5))
  return family, spec.weight, finalSize
end

--- The language whose script the bundled fonts cannot draw (SCRIPT_FONTS), or nil. A select item names it (its `script`), so
--- its own name is drawn in the client's font for that script whatever the language shown.
---@param lang string|nil
---@return string|nil
function Theme.ScriptFontOf(lang)
  if lang and SCRIPT_FONTS[lang] then
    return lang
  end
  return nil
end

---@param role string|nil
---@param script string|nil the language whose script the text is in (a select item's own name), or nil for the language shown
---@return string, number, string, boolean
function Theme.FontFor(role, script)
  local spec = ROLES[role or "body"] or ROLES.body
  local family, weight, finalSize = Theme.FontMetaOf(role)
  local lang = ShownLanguage()
  local scriptFile = ScriptFile(script or lang)
  if scriptFile then
    return scriptFile, finalSize, "", false
  end
  local tracked = lang ~= "ru" and TrackedFile(role, family, weight) or nil
  if tracked then
    return tracked, finalSize, "", false
  end
  local path, isShadowFallback = resolveFile(family, weight)
  return path, finalSize, "", isShadowFallback
end
