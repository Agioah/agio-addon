local Agio = _G.Agio or {}
_G.Agio = Agio

-- The flat test palette of the QA captures (issue #227, Data/FlatPalette.lua). A capture run with the flat colours on sets the
-- palette in memory over the colours of the look it captures: the colour tokens of the palette, no gradients, and no soft
-- shadows. The chart and status colours (acc and its text on, good, bad, hist, warn, info) keep the look's own colours. Only the in-memory
-- Agio.ThemeData entry of the look changes: the configuration and the SavedVariables are never written, and a /reload leaves
-- nothing behind.
--
-- The original tables of the look (its colours, gradients and shadows) are kept and put back by identity, so the restored look is
-- exactly the one the addon loaded. Apply and Restore repaint the open frames (Theme._RepaintAll).
local QA = Agio.QA or {}
Agio.QA = QA

local Flat = QA.FlatColours or {}
QA.FlatColours = Flat

local LOG = "qa"

-- The colours of the look that the palette never replaces (the chart and status tokens).
local KEPT = { acc = true, on = true, good = true, bad = true, hist = true, warn = true, info = true }

-- The change in place: the look's entry and the tables it held before Apply (nil when nothing is applied).
local applied = nil

local function Repaint()
	if Agio.Theme and Agio.Theme._RepaintAll then
		Agio.SafeCall(LOG, "flat.repaint", Agio.Theme._RepaintAll)
	end
end

--- The look whose colours the flat palette replaces now, or nil.
---@return string|nil
function Flat.Active()
	return applied and applied.variation or nil
end

--- Puts back the colours, gradients and shadows the look had before Apply, by identity. Returns false when nothing is applied.
---@return boolean restored
function Flat.Restore()
	local saved = applied
	if not saved then
		return false
	end
	applied = nil
	saved.look.colors = saved.colors
	saved.look.gradients = saved.gradients
	saved.look.shadows = saved.shadows
	Agio.Log("info", LOG, "flat.restore", "Flat colours removed: the look's own colours are back", { variation = saved.variation })
	Repaint()
	return true
end

--- Sets the flat palette over one look in memory. A look that is already flat stays so; another look is restored first. Returns
--- false, with a log, when the look or the palette is missing: the caller then runs the captures without the flat colours.
---@param variation string
---@return boolean applied
function Flat.Apply(variation)
	if applied and applied.variation == variation then
		return true
	end
	Flat.Restore()
	local data = Agio.ThemeData
	local look = data and data.variations and data.variations[variation]
	local palette = QA.FlatPalette and QA.FlatPalette.colors
	if type(look) ~= "table" or type(palette) ~= "table" then
		Agio.Log("error", LOG, "flat.unavailable", "The flat palette or the look is not available", { variation = variation })
		return false
	end
	local saved = { variation = variation, look = look, colors = look.colors, gradients = look.gradients, shadows = look.shadows }
	local colors = {}
	for token, c in pairs(look.colors or {}) do
		colors[token] = c
	end
	local count = 0
	for token, c in pairs(palette) do
		if not KEPT[token] then
			colors[token] = { r = c.r, g = c.g, b = c.b, a = c.a }
			count = count + 1
		end
	end
	local shadows = {}
	for key, value in pairs(look.shadows or {}) do
		shadows[key] = value
	end
	shadows.wsh = {}
	shadows.psh = {}
	look.colors = colors
	look.gradients = {}
	look.shadows = shadows
	applied = saved
	Agio.Log("info", LOG, "flat.apply", "Flat colours applied in memory to the look", { variation = variation, tokens = count })
	Repaint()
	return true
end
