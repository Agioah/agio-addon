-- Token store for Agio.Theme (SPEC §5.1).
local Agio = _G.Agio or {}
_G.Agio = Agio
local ns = Agio

local Theme = ns.Theme or {}
ns.Theme = Theme

local data = ns.ThemeData or {}
local variations = data.variations or {}

local DEFAULT_VARIATION = "noche"
local DEFAULT_SKIN = "sobria"
local DEFAULT_NAVIGATION = "tabs"
local DEFAULT_ACCENT = "default"

-- The last colour of each skin in this session (never saved): the colour the player had there last.
local lastColour = {}

local EXTRA_COLORS = {
  houseHorde = { r = 0.8157, g = 0.2627, b = 0.2275, a = 1 },
  houseAlliance = { r = 0.2471, g = 0.4706, b = 0.8784, a = 1 },
  houseNeutral = { r = 0.8784, g = 0.6549, b = 0.1804, a = 1 },
}

-- The game's own item quality colours, for a client that has no ITEM_QUALITY_COLORS table. The same in every variation.
local QUALITY_COLORS = {
  [0] = { r = 0.6157, g = 0.6157, b = 0.6157, a = 1 }, -- 9D9D9D
  [1] = { r = 1, g = 1, b = 1, a = 1 }, -- FFFFFF
  [2] = { r = 0.1176, g = 1, b = 0, a = 1 }, -- 1EFF00
  [3] = { r = 0, g = 0.4392, b = 0.8667, a = 1 }, -- 0070DD
  [4] = { r = 0.6392, g = 0.2078, b = 0.9333, a = 1 }, -- A335EE
  [5] = { r = 1, g = 0.502, b = 0, a = 1 }, -- FF8000
  [6] = { r = 0.902, g = 0.8, b = 0.502, a = 1 }, -- E6CC80
  [7] = { r = 0, g = 0.8, b = 1, a = 1 }, -- 00CCFF
}

local listeners = {}
local generation = 0

-- The colour the look is painted with while Theme.WithColour runs (a preview of a dot), or nil for the colour the player chose.
---@type string|nil
local colourOverride = nil

--- The colour the player chose (uiVariation), never the override of a preview.
---@return string
local function ConfiguredVariation()
  local v = ns.Config and ns.Config.Get and ns.Config.Get("uiVariation") or DEFAULT_VARIATION
  if type(v) == "string" and variations[v] then
    return v
  end
  -- An imported skin whose record is gone (or not loaded yet) reads as the first installed colour of its shape (Skins.lua).
  if ns.Theme and ns.Theme.Skins then
    return ns.Theme.Skins.Fallback(v)
  end
  return DEFAULT_VARIATION
end

--- The colour on screen: the preview colour of Theme.WithColour while it runs, else the chosen colour.
---@return string
function Theme.Variation()
  if colourOverride then
    return colourOverride
  end
  return ConfiguredVariation()
end

Theme.ActiveKey = Theme.Variation

---@return string
function Theme.Navigation()
  local nav = ns.Config and ns.Config.Get and ns.Config.Get("uiNavigation") or DEFAULT_NAVIGATION
  if nav == "tabs" or nav == "side" or nav == "rail" then
    return nav
  end
  return DEFAULT_NAVIGATION
end

---@return string
function Theme.AccentKey()
  local acc = ns.Config and ns.Config.Get and ns.Config.Get("uiAccent") or DEFAULT_ACCENT
  if acc == "class" then
    return "class"
  end
  return DEFAULT_ACCENT
end

---@return table
function Theme.VariationData()
  return variations[Theme.Variation()] or variations[DEFAULT_VARIATION] or {}
end

---@return number|nil, number|nil, number|nil, number|nil
local function resolveClassColor()
  if type(_G.UnitClass) ~= "function" then
    return nil
  end
  local _, classFile = _G.UnitClass("player")
  if type(classFile) ~= "string" or classFile == "" then
    return nil
  end
  local palette = _G.RAID_CLASS_COLORS
  if type(palette) == "table" and type(palette[classFile]) == "table" then
    local c = palette[classFile]
    if type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" then
      return c.r, c.g, c.b, 1
    end
  end
  return nil
end

--- A colour token of the active skin as the escape code of a text colour ("|cffrrggbb").
---@param token string
---@return string
function Theme.ColorCode(token)
  local c = Theme.Token(token)
  return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

--- A token as a table ({ r, g, b, a } and named fields) for the windows that pass colours around.
---@param token string
---@param alpha number|nil
---@return table
function Theme.Token(token, alpha)
  local r, g, b, a = Theme.Get(token, alpha)
  return { r, g, b, a, r = r, g = g, b = b, a = a }
end

-- The accent tokens: with the default accent they are the colour's own tokens; with the class accent the fills and the
-- edges take the player's class colour, and the text of a primary button takes the `on` token.
local CLASS_ACCENT_TOKENS = { acc = true, acct = true, btp = true, btpl = true }

---@param token string
---@param alphaOverride number|nil
---@return number, number, number, number
function Theme.Get(token, alphaOverride)
  local vdata = Theme.VariationData()
  local colors = vdata.colors or {}

  if Theme.AccentKey() == "class" then
    if token == "btpt" then
      token = "on"
    elseif CLASS_ACCENT_TOKENS[token] then
      local r, g, b, a = resolveClassColor()
      if r then
        -- g and b come with r from the same class colour.
        ---@cast g number
        ---@cast b number
        if token == "acct" then
          a = 0.14
        end
        if type(alphaOverride) == "number" then
          a = alphaOverride
        end
        return r, g, b, a or 1
      end
    end
  end

  local c = colors[token] or EXTRA_COLORS[token]
  if not c then
    if token == "fill" then
      c = colors.panel2
    elseif token == "mark" then
      return Theme.Get("acc", alphaOverride)
    elseif token == "track" then
      c = colors.field
    elseif token == "glow" then
      return Theme.Get("acct", alphaOverride)
    end
  end
  if not c then
    return 1, 1, 1, alphaOverride or 1
  end
  return c.r, c.g, c.b, alphaOverride or c.a or 1
end

---@param token string
---@return number
function Theme.Num(token)
  local vdata = Theme.VariationData()
  local nums = vdata.numbers or {}
  local val = nums[token]
  if type(val) == "number" then
    return val
  end
  return 0
end

---@param token string
---@return string
function Theme.Enum(token)
  local vdata = Theme.VariationData()
  local enums = vdata.enums or {}
  local val = enums[token]
  if type(val) == "string" then
    return val
  end
  return ""
end

--- The skin of a colour (its shape: sizes, corners, font, title). An unknown colour reads as the default one.
---@param colour string|nil
---@return string
function Theme.SkinOf(colour)
  local vdata = variations[colour] or variations[DEFAULT_VARIATION] or {}
  return vdata.skin or DEFAULT_SKIN
end

--- The skin of the active colour: the skin follows from the colour, nothing asks for it.
---@return string
function Theme.Skin()
  return Theme.SkinOf(Theme.Variation())
end

--- The colours of a skin, in the order of the configuration (six each).
---@param skin string
---@return string[]
function Theme.SkinColours(skin)
  local entry = data.skins and data.skins[skin] or nil
  local order = entry and entry.order or nil
  if type(order) ~= "table" then
    return {}
  end
  local list = {}
  for i = 1, #order do
    list[i] = order[i]
  end
  return list
end

--- The last colour the player had in a skin during this session (never saved): the skin's first installed colour before it had one,
--- as the prototype's picker does (BUILT_IN order). A kept colour of the session is always the one it had.
---@param skin string
---@return string|nil
function Theme.LastColour(skin)
  Theme.RememberColour()
  -- A remembered colour that is no longer registered (an imported skin deleted) is not offered: the first installed one is.
  local remembered = lastColour[skin]
  if remembered and variations[remembered] then
    return remembered
  end
  if Theme.Skins and Theme.Skins.FirstInstalled then
    return Theme.Skins.FirstInstalled(skin)
  end
  return (data.skins and data.skins[skin] and data.skins[skin].reference) or nil
end

--- Forgets the colours remembered in this session: every skin is again as if the player had not used it yet. A new client session
--- starts that way; the tests use it to start from the same state.
function Theme.ForgetLastColours()
  for skin in pairs(lastColour) do
    lastColour[skin] = nil
  end
end

--- Records the chosen colour as the last one of its skin. Called when the colour changes and when the theme first reads it.
--- A colour shown by Theme.WithColour is a preview, not a choice, so nothing is recorded while it runs.
function Theme.RememberColour()
  if colourOverride then
    return
  end
  if not (ns.Config and ns.Config.Get) then
    return
  end
  local colour = ConfiguredVariation()
  lastColour[Theme.SkinOf(colour)] = colour
end

--- Runs `fn` with `colour` as the look on screen: Theme.Variation returns it while `fn` runs, so Get, Num, Enum, Gradient,
--- Skin and every paint of `fn` follow that colour (a preview of a dot). An unknown colour runs `fn` as it is. The previous
--- colour is restored ALWAYS, also when `fn` fails: the error is logged with its stack, and WithColour returns false and the
--- error. Nested calls restore the colour of the call they sit in.
---@param colour string|nil a colour of Agio.ThemeData.variations
---@param fn fun(): any
---@return boolean ok true when `fn` ran without error
---@return any result what `fn` returned, or the error message when it failed
function Theme.WithColour(colour, fn)
  if type(colour) ~= "string" or not variations[colour] then
    return true, fn()
  end
  local previous = colourOverride
  colourOverride = colour
  local ok, result = xpcall(fn, function(err)
    local stack = type(_G.debugstack) == "function" and _G.debugstack(2) or nil
    return { message = tostring(err), stack = stack }
  end)
  colourOverride = previous
  if ok then
    return true, result
  end
  local failure = type(result) == "table" and result or { message = tostring(result), stack = nil }
  if type(ns.Log) == "function" then
    ns.Log("error", "theme", "colour.preview_failed", "A preview of a colour failed", {
      colour = colour,
      error = failure.message,
      stack = failure.stack,
    })
  end
  return false, failure.message
end

--- The gradient of a token of the active colour (`win`, or `btp` with the default accent), or nil for a flat token.
--- Shape: { orientation = "VERTICAL"|"HORIZONTAL", from = {r,g,b,a}, to = {r,g,b,a}, length = number|nil }; VERTICAL runs
--- from the top (from) down to the bottom (to), HORIZONTAL from the left (from) to the right (to).
---@param token string
---@return table|nil
function Theme.Gradient(token)
  local gradients = Theme.VariationData().gradients or {}
  local g = gradients[token]
  if type(g) ~= "table" then
    return nil
  end
  if token == "btp" and Theme.AccentKey() == "class" then
    return nil
  end
  return g
end

--- The colour of an item quality, exactly the game's (ITEM_QUALITY_COLORS). Without a quality it is a common item's.
---@param quality number|nil
---@return number, number, number, number
function Theme.QualityColor(quality)
  local key = quality or 1
  local game = _G.ITEM_QUALITY_COLORS
  local q = type(game) == "table" and game[key] or QUALITY_COLORS[key] or QUALITY_COLORS[1]
  return q.r, q.g, q.b, 1
end

--- Every variation offers its own accent or the player's class colour.
---@return boolean
function Theme.HasAccentChoice()
  return true
end

---@return number
function Theme.Generation()
  return generation
end

--- Registers `fn(tokens, reason)`: called after every change of variation, accent, navigation, font offset or language.
---@param fn fun(tokens: table, reason: string|nil)
function Theme.OnChange(fn)
  if type(fn) == "function" then
    listeners[#listeners + 1] = fn
  end
end

--- Re-reads the tokens and repaints: every painted frame, every registered text, then the
--- listeners of OnChange (windows re-lay out their bars). No window closes (R-W8).
---@param reason string|nil
function Theme.NotifyChange(reason)
  local started = type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or nil
  generation = generation + 1
  if type(ns.Log) == "function" then
    ns.Log("info", "theme", "change.start", "Theme change started", {
      reason = reason,
      variation = Theme.Variation(),
      accent = Theme.AccentKey(),
      navigation = Theme.Navigation(),
    })
  end
  if Theme._RepaintAll then
    Theme._RepaintAll()
  end
  if Theme.Text and Theme.Text.Refresh then
    Theme.Text.Refresh()
  end
  for i = 1, #listeners do
    local ok, err = pcall(listeners[i], nil, reason)
    if not ok and type(ns.Log) == "function" then
      ns.Log("error", "theme", "on_change", "Theme listener failed", { error = tostring(err), stack = _G.debugstack and _G.debugstack() or nil })
    end
  end
  if type(ns.Log) == "function" then
    local endData = { reason = reason, listeners = #listeners, generation = generation }
    local duration = started and (_G.debugprofilestop() - started) or nil
    ns.Log("info", "theme", "change.end", "Theme change finished", endData, duration)
  end
end


-- The preferences that change the look, with the value the theme last applied. A CONFIG_CHANGED that leaves the value as it
-- was (the configuration window's Cancelar emits one per preference) repaints nothing.
local LOOK_KEYS = { uiVariation = true, uiAccent = true, uiNavigation = true, uiFontOffset = true, uiLanguage = true }
local applied = {}

local function CurrentValue(key)
  return ns.Config and ns.Config.Get and ns.Config.Get(key) or nil
end

--- Repaints when a look preference changed since the theme last applied it. Returns true when it repainted.
---@param key string
---@return boolean
function Theme.OnConfigChanged(key)
  if not LOOK_KEYS[key] then
    return false
  end
  local now = CurrentValue(key)
  if applied[key] ~= nil and applied[key] == now then
    return false
  end
  applied[key] = now
  if key == "uiVariation" then
    Theme.RememberColour()
  end
  Theme.NotifyChange(key)
  return true
end

-- The colour active at load is the last one of its skin too (the configuration may already be readable here).
Theme.RememberColour()

if ns.Events and ns.Events.On then
  ns.Events.On("CONFIG_CHANGED", function(key)
    Theme.OnConfigChanged(key)
  end)
end
