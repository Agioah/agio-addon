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

---@param family string|nil
---@return string[]
function Theme.FontFilesOf(family)
  local name = family or "Inter"
  local map = FAMILY_FILES[name] or FAMILY_FILES.Inter
  local weights = {}
  for w in pairs(map) do
    weights[#weights + 1] = w
  end
  table.sort(weights)
  local seen = {}
  local files = {}
  local function add(path)
    if type(path) == "string" and path ~= "" and not seen[path] then
      seen[path] = true
      files[#files + 1] = path
    end
  end
  for _, w in ipairs(weights) do
    add(map[w])
  end
  local caps = TRACKED_FILES.caps[name]
  if caps then
    add(caps)
  end
  local titleMap = TRACKED_FILES.title[name]
  if type(titleMap) == "table" then
    for _, path in pairs(titleMap) do
      add(path)
    end
  end
  local wideMap = TRACKED_FILES.wide[name]
  if type(wideMap) == "table" then
    for _, path in pairs(wideMap) do
      add(path)
    end
  end
  return files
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

---@param role string|nil
---@return string, number, string, boolean
function Theme.FontFor(role)
  local spec = ROLES[role or "body"] or ROLES.body
  local family, weight, finalSize = Theme.FontMetaOf(role)
  local tracked = TrackedFile(role, family, weight)
  if tracked then
    return tracked, finalSize, "", false
  end
  local path, isShadowFallback = resolveFile(family, weight)
  return path, finalSize, "", isShadowFallback
end
