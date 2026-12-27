-- Tests of the window transparency (issue #238, DECISIONS "Window transparency"): the two preferences (uiTransparency, off by
-- default, and uiTransparencyPct, 5 to 30 in steps of 5, 15 by default), the factors of the fill (a window 1 - p/100, a
-- container inside it 1 - 2p/100, the token alpha multiplied and never replaced), the colours with the switch off (exactly
-- today's), no accumulation over toggles and theme changes, the gradient of a window, the opaque overlays, Farm's own
-- opacity, the session suppression (Theme.SetOpaque, QA.HoldMotion) that is never written, the Welcome's skip and finish,
-- and the row of the Appearance page (order, disabled state, search) and its texts.
-- Loaded by tests/run.lua after tests/config_search.lua (the configuration window kit) and the Welcome:
--   assert(loadfile("../tests/window_transparency.lua"))()(Test, AssertEq, AssertTrue)
-- The frames are small stubs: a texture records its last vertex colour, colour and gradient; a frame knows its parent.

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Theme = Agio.Theme
local Welcome = Agio.Welcome
assert(Theme and Theme.Paint and Agio.Config and Agio.ConfigSchema, "window_transparency: the theme and the configuration must be loaded first")

local EPS = 1e-9

local function Near(a, b, msg)
	AssertTrue(type(a) == "number" and math.abs(a - b) < EPS, string.format("%s (expected %s, got %s)", msg, tostring(b), tostring(a)))
end

-- A texture: records the vertex colour (SetVertexColor, the token colours), the colour (SetColorTexture) and the gradient.
local function NewTex()
	local t = { shown = true }
	return setmetatable(t, { __index = function(self, k)
		if k == "SetVertexColor" then
			return function(_, r, g, b, a) self.vertex = { r, g, b, a } end
		elseif k == "SetColorTexture" then
			return function(_, r, g, b, a) self.color = { r, g, b, a } end
		elseif k == "SetGradient" then
			return function(_, _, lo, hi) self.gradient = { lo = lo, hi = hi } end
		elseif k == "Show" then
			return function() self.shown = true end
		elseif k == "Hide" then
			return function() self.shown = false end
		elseif k == "GetHeight" or k == "GetWidth" then
			return function() return 100 end
		elseif type(k) == "string" and k:match("^%u") then
			return function(s) return s end
		end
		return nil
	end })
end

-- A frame with a parent and children. Its methods are the painter's (textures, sizes, parent); other capitalised ones are no-ops.
local function NewFrame(parent)
	local f = { __parent = parent, __children = {} }
	if parent then
		parent.__children[#parent.__children + 1] = f
	end
	return setmetatable(f, { __index = function(self, k)
		if k == "GetParent" then
			return function(s) return s.__parent end
		elseif k == "CreateTexture" then
			return function() return NewTex() end
		elseif k == "CreateMaskTexture" then
			return function() return NewTex() end
		elseif k == "GetHeight" or k == "GetWidth" then
			return function() return 100 end
		elseif type(k) == "string" and k:match("^%u") then
			return function(s) return s end
		end
		return nil
	end })
end

-- The alpha a texture ends with: its vertex colour, or the colour of a texture that is only coloured (the aside, the veil).
local function AlphaOf(tex)
	if tex == nil then return nil end
	if tex.vertex then return tex.vertex[4] end
	if tex.color then return tex.color[4] end
	return nil
end

-- The alpha of the background (`_agioBg`) of a frame, after its paint.
local function BgAlpha(frame)
	return AlphaOf(frame._agioBg)
end

-- Saves the preferences of the look and the transparency, runs `body`, and puts them back (also when it fails).
local KEYS = { "uiTransparency", "uiTransparencyPct", "uiVariation" }
local function WithPrefs(body)
	local saved = {}
	for i, key in ipairs(KEYS) do
		saved[i] = Agio.Config.Get(key)
	end
	local ok, err = pcall(body)
	for i, key in ipairs(KEYS) do
		Agio.Config.Set(key, saved[i])
	end
	Theme.SetOpaque(false)
	if not ok then
		error(err, 0)
	end
end

local function Transparent(on, pct)
	Agio.Config.Set("uiTransparency", on == true)
	Agio.Config.Set("uiTransparencyPct", pct or 15)
end

-- A window with its content: a container (panel) in it, and a menu with a panel of its own over the window.
local function Build()
	local win = NewFrame(nil)
	Theme.Paint(win, "window")
	local panel = NewFrame(win)
	Theme.Paint(panel, "panel")
	return win, panel
end

-- ---------------------------------------------------------------------------
-- The preferences: defaults, the degree, the schema
-- ---------------------------------------------------------------------------
Test("transparency: the switch is off by default and the degree is 15 %, from 5 to 30 in steps of 5", function()
	local on = Agio.ConfigSchema.BY_KEY.uiTransparency
	local pct = Agio.ConfigSchema.BY_KEY.uiTransparencyPct
	AssertTrue(on and on.kind == Agio.Enums.ConfigKind.BOOLEAN and on.default == false, "uiTransparency is a boolean that defaults to off")
	AssertTrue(pct and pct.kind == Agio.Enums.ConfigKind.NUMBER and pct.default == 15, "uiTransparencyPct is a number that defaults to 15")
	AssertEq(pct.min, 5, "the degree starts at 5")
	AssertEq(pct.max, 30, "the degree ends at 30")
	AssertEq(pct.step, 5, "the degree moves in steps of 5")
	AssertEq(on.page, pct.page, "both preferences sit on the Appearance page")
	AssertEq(on.page, Agio.Enums.ConfigPage.UI, "they are on the Appearance page")
	AssertEq(Agio.Config.Sanitize("uiTransparencyPct", 17), 15, "17 rounds to the step 15")
	AssertEq(Agio.Config.Sanitize("uiTransparencyPct", 2), 5, "a degree below 5 is clamped to 5")
	AssertEq(Agio.Config.Sanitize("uiTransparencyPct", 99), 30, "a degree above 30 is clamped to 30")
	AssertEq(Agio.Config.Sanitize("uiTransparencyPct", "x"), 15, "a value that is not a number reads as the default")
	AssertEq(Agio.Config.Sanitize("uiTransparencyPct", 25), 25, "a valid step is kept")
end)

Test("transparency: the alphas are 1 - p/100 for a window, 0.4 for a panel and 0.75 for the frame, at 5, 15 and 30 %", function()
	WithPrefs(function()
		local cases = { { 5, 0.95 }, { 15, 0.85 }, { 30, 0.70 } }
		for _, c in ipairs(cases) do
			Transparent(true, c[1])
			local w, panel, frame = Theme.TransparencyFactors()
			Near(w, c[2], "the window alpha at " .. c[1] .. " %")
			Near(panel, 0.40, "the panel alpha at " .. c[1] .. " % (0.6 p over the window)")
			Near(frame, 0.75, "the frame alpha at " .. c[1] .. " % (0.25 p over the window)")
		end
		Transparent(false, 15)
		local w, panel, frame = Theme.TransparencyFactors()
		AssertEq(w, 1, "off: the window is opaque")
		AssertEq(panel, 1, "off: the panels are opaque")
		AssertEq(frame, 1, "off: the frame is opaque")
	end)
end)

-- ---------------------------------------------------------------------------
-- The painting: off is today's colours, on multiplies the alpha, no accumulation
-- ---------------------------------------------------------------------------
Test("transparency: with the switch off a window and its panels paint exactly the token colours", function()
	WithPrefs(function()
		Transparent(false, 15)
		local win, panel = Build()
		local wr, wg, wb, wa = Theme.Get("win")
		local vr, vg, vb, va = unpack(win._agioBg.vertex)
		AssertTrue(vr == wr and vg == wg and vb == wb and va == wa, "the window fill is the token colour")
		local pr, pg, pb, pa = Theme.Get("panel")
		local v = panel._agioBg.vertex
		AssertTrue(v[1] == pr and v[2] == pg and v[3] == pb and v[4] == pa, "the panel fill is the token colour")
	end)
end)

Test("transparency: on, a window's fill is its token alpha times 1 - p/100 and a panel's times 0.4, in every colour", function()
	WithPrefs(function()
		-- One colour of each skin and a gradient one (the full list costs a repaint of every frame per colour).
		for _, id in ipairs({ "noche", "obsidiana", "medianoche", "aurora", "gruvbox" }) do
			Agio.Config.Set("uiVariation", id)
			Transparent(true, 15)
			local _, _, _, wa = Theme.Get("win")
			local _, _, _, pa = Theme.Get("panel")
			local win, panel = Build()
			Near(BgAlpha(win), wa * 0.85, "the window of " .. id .. " takes 1 - 15 %")
			Near(BgAlpha(panel), pa * 0.40, "the panel of " .. id .. " takes 0.4 (0.6 p over the window)")
		end
	end)
end)

Test("transparency: a translucent panel fill (a white at 3 %) keeps its own alpha: the factor multiplies it, never replaces it", function()
	WithPrefs(function()
		-- Stands for a panel token that is white at 3 % (no colour has one today): the painter reads the token through Theme.Get.
		local realGet = Theme.Get
		Theme.Get = function(token, alphaOverride)
			if token == "panel" then
				return 1, 1, 1, alphaOverride or 0.03
			end
			return realGet(token, alphaOverride)
		end
		local ok, err = pcall(function()
			Transparent(true, 30)
			local _, panel = Build()
			Near(BgAlpha(panel), 0.03 * 0.40, "the 3 % panel keeps 3 % of the container factor")
			Transparent(false, 30)
			Theme.Paint(panel, "panel")
			Near(BgAlpha(panel), 0.03, "off: the 3 % panel is its own 3 %")
		end)
		Theme.Get = realGet
		if not ok then error(err, 0) end
	end)
end)

Test("transparency: repeated toggles and theme changes do not accumulate the factor", function()
	WithPrefs(function()
		Agio.Config.Set("uiVariation", "noche")
		local _, _, _, wa = Theme.Get("win")
		local win, panel = Build()
		for _ = 1, 4 do
			Transparent(true, 15)
			Transparent(false, 15)
		end
		Transparent(true, 15)
		Near(BgAlpha(win), wa * 0.85, "after the toggles the window has one factor")
		Agio.Config.Set("uiVariation", "clasica")
		Agio.Config.Set("uiVariation", "noche")
		Agio.Config.Set("uiVariation", "obsidiana")
		local _, _, _, oa = Theme.Get("win")
		Near(BgAlpha(win), oa * 0.85, "after the theme changes the window still has one factor")
		Near(BgAlpha(panel), select(4, Theme.Get("panel")) * 0.40, "and the panel one")
		Transparent(false, 15)
		local _, _, _, pa = Theme.Get("panel")
		Near(BgAlpha(panel), pa, "off again: the panel is its token colour")
	end)
end)

Test("transparency: a translucent window paints no gradient (one flat fill); an opaque one keeps it (medianoche has one)", function()
	WithPrefs(function()
		Agio.Config.Set("uiVariation", "medianoche")
		local gradient = Theme.Gradient("win")
		AssertTrue(type(gradient) == "table", "medianoche has a window gradient")
		local savedCreate = _G.CreateColor
		_G.CreateColor = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
		local ok, err = pcall(function()
			Transparent(true, 15)
			local win = NewFrame(nil)
			Theme.Paint(win, "window")
			-- On: the gradient is hidden, the flat fill is the whole window at the window's factor.
			AssertTrue(win._agioGradient.shown == false, "on: the window has no gradient")
			Near(BgAlpha(win), select(4, Theme.Get("win")) * 0.85, "on: the one flat fill takes the factor")
			-- The opaque window (a window that is not see-through) keeps its gradient at the token's own colours.
			local opaque = NewFrame(nil)
			Theme.Paint(opaque, "window", { opaque = true })
			AssertTrue(opaque._agioGradient.shown == true, "opaque: the gradient is painted")
			Near(opaque._agioGradient.gradient.hi.a, gradient.from.a or 1, "opaque: the gradient is the token's own")
			Near(opaque._agioGradient.gradient.lo.a, gradient.to.a or 1, "opaque: the bottom colour is the token's own")
			-- Off: the gradient comes back at the token's own colours.
			Transparent(false, 15)
			Theme.Paint(win, "window")
			AssertTrue(win._agioGradient.shown == true, "off: the gradient is painted")
			Near(win._agioGradient.gradient.hi.a, gradient.from.a or 1, "off: the gradient is the token's own")
		end)
		_G.CreateColor = savedCreate
		if not ok then error(err, 0) end
	end)
end)

Test("transparency: the title bar of a translucent window has the flat fill (no gradient); an opaque window keeps its gradient, and so does its bar", function()
	WithPrefs(function()
		Agio.Config.Set("uiVariation", "medianoche")
		local _, _, _, own = Theme.Get("win")
		local savedCreate = _G.CreateColor
		_G.CreateColor = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
		local ok, err = pcall(function()
			-- On, the bar is painted before its window (its first paint has no window mark yet): the window's first paint
			-- repaints the bar with the mark, so the bar takes the window's flat fill at the frame share.
			Transparent(true, 15)
			local win = NewFrame(nil)
			local bar = NewFrame(win)
			Theme.Paint(bar, "titlebar")
			Theme.Paint(win, "window")
			AssertTrue(win._agioGradient.shown == false, "translucent: the window has no gradient")
			AssertTrue(bar._agioBg.shown == true, "translucent: the bar has a fill")
			-- The frame share over the window: 1 - (25 % of p) / p = 0.75 of the bar's own alpha.
			Near(BgAlpha(bar), own * 0.75, "translucent: the bar's fill is the frame share")

			-- An opaque window keeps its gradient, and its bar shows it (no fill of its own).
			local owin = NewFrame(nil)
			local obar = NewFrame(owin)
			Theme.Paint(owin, "window", { opaque = true })
			Theme.Paint(obar, "titlebar")
			AssertTrue(owin._agioGradient.shown == true, "opaque window: the gradient is painted")
			AssertTrue(not (obar._agioBg and obar._agioBg.shown), "opaque window: its bar has no fill, the gradient shows through")

			-- The session suppression (SetOpaque) paints the translucent window opaque, with its gradient and no bar fill.
			Theme.SetOpaque(true)
			Theme.Paint(win, "window")
			Theme.Paint(bar, "titlebar")
			AssertTrue(win._agioGradient.shown == true, "SetOpaque: the window has its gradient")
			AssertTrue(not (bar._agioBg and bar._agioBg.shown), "SetOpaque: the bar shows the gradient")
			Theme.SetOpaque(false)

			-- Off: the window and its bar are as they are without the transparency (the bar has no fill over the gradient).
			Transparent(false, 15)
			Theme.Paint(win, "window")
			Theme.Paint(bar, "titlebar")
			AssertTrue(win._agioGradient.shown == true, "off: the window has its gradient")
			AssertTrue(not (bar._agioBg and bar._agioBg.shown), "off: the bar shows the gradient, as in the start")
			Near(BgAlpha(win), own, "off: the window's flat fill is the token's own")
		end)
		_G.CreateColor = savedCreate
		if not ok then error(err, 0) end
	end)
end)

-- ---------------------------------------------------------------------------
-- The overlays stay opaque; the in-window panels do not
-- ---------------------------------------------------------------------------
Test("transparency: menus, popups, toasts, modals, tooltips and dialogs stay opaque, even inside a window", function()
	WithPrefs(function()
		Transparent(true, 30)
		local win = NewFrame(nil)
		Theme.Paint(win, "window")
		local _, _, _, wa = Theme.Get("win")
		local _, _, _, pa = Theme.Get("panel")
		-- The overlays paint their fill at alpha 1 (menu, dialog, tooltip, popup box and toast); a modal is the window's
		-- look with its own token alpha. Neither takes a factor.
		local kinds = {
			{ "menu", nil, 1 }, { "dialog", nil, 1 }, { "tooltip", nil, 1 },
			{ "popup", { kind = "box" }, 1 }, { "popup", { kind = "toast" }, 1 }, { "popup", { kind = "modal" }, wa },
		}
		for _, k in ipairs(kinds) do
			local over = NewFrame(win)
			Theme.Paint(over, k[1], k[2])
			local inner = NewFrame(over)
			Theme.Paint(inner, "panel")
			Near(BgAlpha(over), k[3], k[1] .. " keeps its opaque fill")
			Near(BgAlpha(inner), pa, "a panel inside a " .. k[1] .. " stays its token colour")
		end
		-- The window itself is still translucent.
		Near(BgAlpha(win), wa * 0.70, "the window is not affected by its overlays")
	end)
end)

Test("transparency: a popup section is an in-window panel; a panel over the real UI with no window is opaque", function()
	WithPrefs(function()
		Transparent(true, 15)
		local win = NewFrame(nil)
		Theme.Paint(win, "window")
		local section = NewFrame(win)
		Theme.Paint(section, "popup", { kind = "section" })
		local _, _, _, pa = Theme.Get("panel")
		Near(BgAlpha(section), pa * 0.40, "a section inside the window takes the panel alpha")
		local alone = NewFrame(nil)
		Theme.Paint(alone, "panel")
		Near(BgAlpha(alone), pa, "a panel with no window above it is opaque")
		local ui = NewFrame(nil)
		local p = NewFrame(ui)
		Theme.Paint(p, "panel")
		Near(BgAlpha(p), pa, "a panel on the real UI is opaque")
	end)
end)

Test("transparency: a panel painted before its window is marked is repainted with the factor once the window is painted", function()
	WithPrefs(function()
		Transparent(true, 15)
		local win = NewFrame(nil)
		local panel = NewFrame(win)
		Theme.Paint(panel, "panel")
		local _, _, _, pa = Theme.Get("panel")
		Near(BgAlpha(panel), pa, "before the window is painted the panel is opaque")
		Theme.Paint(win, "window")
		Near(BgAlpha(panel), pa * 0.40, "the window's paint gives its content the panel alpha")
	end)
end)

Test("transparency levels: over the window the panels show 0.6 p of the game and the frame 0.25 p, at 5, 15 and 30 %", function()
	WithPrefs(function()
		for _, pct in ipairs({ 5, 15, 30 }) do
			Transparent(true, pct)
			local win = NewFrame(nil)
			Theme.Paint(win, "window")
			local panel = NewFrame(win)
			Theme.Paint(panel, "panel")
			local bar = NewFrame(win)
			Theme.Paint(bar, "titlebar")
			local aside = NewFrame(win)
			Theme.Paint(aside, "aside")
			local side = NewFrame(win)
			Theme.Paint(side, "nav.side")
			local rail = NewFrame(win)
			Theme.Paint(rail, "nav.rail")
			local tabs = NewFrame(win)
			Theme.Paint(tabs, "nav.tabs")
			local footer = NewFrame(win)
			Theme.Paint(footer, "footer")
			local seeWin = 1 - BgAlpha(win)
			Near(seeWin, pct / 100, "the window shows p of the game at " .. pct .. " %")
			Near(seeWin * (1 - BgAlpha(panel)), 0.6 * pct / 100, "a panel shows 0.6 p at " .. pct .. " %")
			Near(seeWin * (1 - BgAlpha(bar)), 0.25 * pct / 100, "the title bar shows 0.25 p at " .. pct .. " %")
			Near(seeWin * (1 - BgAlpha(aside)), 0.25 * pct / 100, "the side panel shows 0.25 p at " .. pct .. " %")
			for name, frame in pairs({ side = side, rail = rail, tabs = tabs, footer = footer }) do
				Near(seeWin * (1 - BgAlpha(frame)), 0.25 * pct / 100, "the " .. name .. " shows 0.25 p at " .. pct .. " %")
			end
		end
	end)
end)

Test("transparency levels: a panel inside a panel or a side panel adds nothing; a frame inside a panel takes its own share", function()
	WithPrefs(function()
		Transparent(true, 20)
		local win = NewFrame(nil)
		Theme.Paint(win, "window")
		local outer = NewFrame(win)
		Theme.Paint(outer, "panel")
		local inner = NewFrame(outer)
		Theme.Paint(inner, "panel")
		AssertEq(BgAlpha(inner), 0, "a panel inside a panel is transparent: the outer one gives the level")
		local deeper = NewFrame(inner)
		Theme.Paint(deeper, "panel")
		AssertEq(BgAlpha(deeper), 0, "a panel three levels down is transparent too")
		local aside = NewFrame(win)
		Theme.Paint(aside, "aside")
		local inAside = NewFrame(aside)
		Theme.Paint(inAside, "panel")
		AssertEq(BgAlpha(inAside), 0, "a panel inside the side panel shows what the side panel shows (0.25 p), at most")
		local bar = NewFrame(outer)
		Theme.Paint(bar, "titlebar")
		Near(BgAlpha(bar), 1 - 0.25 / 0.6, "a frame over a panel: 1 - 0.25 / 0.6 of its alpha")
	end)
end)

Test("transparency levels: with the switch off the frame, the side panel and the title bar paint their token colours", function()
	WithPrefs(function()
		Transparent(false, 15)
		local win = NewFrame(nil)
		Theme.Paint(win, "window")
		local bar = NewFrame(win)
		Theme.Paint(bar, "titlebar")
		local _, _, _, wa = Theme.Get("win")
		AssertEq(BgAlpha(bar), wa, "the title bar is its token colour with the switch off")
		local aside = NewFrame(win)
		Theme.Paint(aside, "aside")
		AssertEq(BgAlpha(aside), 1, "the side panel is opaque with the switch off")
	end)
end)

Test("transparency levels: with the session suppression (Theme.SetOpaque) the window, the panels and the frame are opaque", function()
	WithPrefs(function()
		Transparent(true, 30)
		Theme.SetOpaque(true)
		local win = NewFrame(nil)
		Theme.Paint(win, "window")
		local panel = NewFrame(win)
		Theme.Paint(panel, "panel")
		local bar = NewFrame(win)
		Theme.Paint(bar, "titlebar")
		local _, _, _, pa = Theme.Get("panel")
		local _, _, _, wa = Theme.Get("win")
		AssertEq(BgAlpha(win), wa, "the window is opaque")
		AssertEq(BgAlpha(panel), pa, "the panel is opaque")
		AssertEq(BgAlpha(bar), wa, "the title bar is opaque")
		Theme.SetOpaque(false)
		Near(BgAlpha(panel), pa * 0.40, "released: the panel takes its alpha again")
	end)
end)

Test("transparency levels: a selected or highlighted row is solid, its tint laid over the panel colour (on); its token tint off", function()
	WithPrefs(function()
		Transparent(true, 15)
		local win, panel = Build()
		local pr, pg, pb = Theme.Get("panel")
		local ar, ag, ab, aa = Theme.Get("acct")
		local row = NewFrame(panel)
		Theme.Paint(row, "table.row", { selected = true })
		local v = row._agioBg.vertex
		Near(v[4], 1, "a selected row is solid")
		Near(v[1], ar * aa + pr * (1 - aa), "the selected row's red is its tint over the panel")
		Near(v[2], ag * aa + pg * (1 - aa), "the selected row's green is its tint over the panel")
		Near(v[3], ab * aa + pb * (1 - aa), "the selected row's blue is its tint over the panel")
		local hr, hg, hb, ha = Theme.Get("hover")
		local hover = NewFrame(panel)
		Theme.Paint(hover, "table.row", { hover = true })
		Near(hover._agioBg.vertex[4], 1, "a highlighted row is solid")
		Near(hover._agioBg.vertex[1], hr * ha + pr * (1 - ha), "the highlighted row's red is its tint over the panel")
		-- A texture with no parent of its own (the stub's GetParent would return the texture itself).
		local tex = NewTex()
		tex.GetParent = function() return nil end
		Theme.Selection(tex, 1)
		Near(tex.color[4], 1, "the selection tint of a row is solid on")
		Near(tex.color[1], ar * aa + pr * (1 - aa), "the selection tint is the accent over the panel")
		local tint = NewTex()
		Theme.Color(tint, "rowHover", 0, 0, 0, 1)
		Near(tint.color[4], 1, "the highlight tint of a row is solid on")
		Transparent(false, 15)
		Theme.Paint(row, "table.row", { selected = true })
		Near(row._agioBg.vertex[4], aa, "off: the selected row keeps the accent's own alpha")
		Theme.Selection(tex, 1)
		Near(tex.color[4], aa, "off: the selection tint keeps the accent's own alpha")
	end)
end)

-- ---------------------------------------------------------------------------
-- Farm, the look preview and the session suppression
-- ---------------------------------------------------------------------------
Test("transparency: Farm keeps its own opacity: its window and children take no factor, and its alpha is not doubled", function()
	WithPrefs(function()
		Transparent(true, 30)
		local _, _, _, wa = Theme.Get("win")
		local _, _, _, pa = Theme.Get("panel")
		local farm = NewFrame(nil)
		Theme.Paint(farm, "window")
		local child = NewFrame(farm)
		Theme.Paint(child, "panel")
		Theme.SetOwnOpacity(farm)
		Near(BgAlpha(farm), wa, "the farm window keeps its token colour")
		Near(BgAlpha(child), pa, "the farm's panels keep their token colour")
		Theme.SetBackgroundAlpha(farm, 0.5)
		Near(BgAlpha(farm), wa * 0.5, "the farm's own fade multiplies its token alpha once")
	end)
end)

Test("transparency: the look preview stays opaque (a sample, not a window)", function()
	WithPrefs(function()
		Transparent(true, 30)
		local _, _, _, wa = Theme.Get("win")
		local preview = NewFrame(nil)
		Theme.Paint(preview, "window", { opaque = true })
		local inner = NewFrame(preview)
		Theme.Paint(inner, "panel")
		Near(BgAlpha(preview), wa, "the preview window is its token colour")
		local _, _, _, pa = Theme.Get("panel")
		Near(BgAlpha(inner), pa, "its panel is its token colour")
	end)
end)

Test("transparency: the session suppression (Theme.SetOpaque) paints opaque and returns when released; the preference is never written", function()
	WithPrefs(function()
		Transparent(true, 15)
		local win, panel = Build()
		local _, _, _, wa = Theme.Get("win")
		Near(BgAlpha(win), wa * 0.85, "the window is translucent before the suppression")
		Theme.SetOpaque(true)
		AssertTrue(Theme.IsOpaque(), "the suppression is on")
		Near(BgAlpha(win), wa, "the window is opaque while suppressed")
		Near(BgAlpha(panel), select(4, Theme.Get("panel")), "the panel is opaque while suppressed")
		AssertEq(Agio.Config.Get("uiTransparency"), true, "the switch is not written by the suppression")
		AssertEq(Agio.Config.Get("uiTransparencyPct"), 15, "the degree is not written by the suppression")
		Theme.SetOpaque(false)
		AssertTrue(not Theme.IsOpaque(), "the suppression is released")
		Near(BgAlpha(win), wa * 0.85, "the player's transparency returns")
	end)
end)

Test("transparency: the QA tester holds the opacity with its motion hold and releases it; the setting is never written", function()
	WithPrefs(function()
		local QA = Agio.QA
		AssertTrue(QA ~= nil and QA.HoldMotion ~= nil, "the QA tester is loaded")
		Transparent(true, 25)
		QA.HoldMotion(true)
		AssertTrue(Theme.IsOpaque(), "the QA hold makes the windows opaque")
		AssertEq(Agio.Config.Get("uiTransparency"), true, "the QA hold does not write the switch")
		AssertEq(Agio.Config.Get("uiTransparencyPct"), 25, "the QA hold does not write the degree")
		QA.HoldMotion(false)
		AssertTrue(not Theme.IsOpaque(), "the player's transparency returns when the QA is dismissed")
		AssertEq(Agio.Config.Get("uiTransparencyPct"), 25, "the degree is still the player's")
	end)
end)

Test("transparency: a change of the switch or the degree repaints the open window at once", function()
	WithPrefs(function()
		Transparent(false, 15)
		local win = NewFrame(nil)
		Theme.Paint(win, "window")
		local _, _, _, wa = Theme.Get("win")
		Near(BgAlpha(win), wa, "off: the window is opaque")
		Agio.Config.Set("uiTransparency", true)
		Near(BgAlpha(win), wa * 0.85, "the switch repaints the window")
		Agio.Config.Set("uiTransparencyPct", 30)
		Near(BgAlpha(win), wa * 0.70, "the degree repaints the window")
		Agio.Config.Set("uiTransparency", false)
		Near(BgAlpha(win), wa, "the switch off repaints the window opaque")
	end)
end)

-- ---------------------------------------------------------------------------
-- The Welcome: a skip restores the saved values, finishing keeps them
-- ---------------------------------------------------------------------------
Test("transparency: the Welcome's skip restores the saved transparency, a choice kept by the draft is saved at the finish", function()
	WithPrefs(function()
		AssertTrue(Welcome and Welcome.ForTests, "the Welcome's test hooks are loaded")
		local T = Welcome.ForTests
		T.reset()
		Transparent(false, 15)
		local draft = T.freshDraft()
		AssertEq(draft.savedTransparency.on, false, "the draft saves the switch as it was")
		AssertEq(draft.savedTransparency.pct, 15, "the draft saves the degree as it was")
		T.setDraft(draft)
		T.chooseTransparency("uiTransparency", true)
		T.chooseTransparency("uiTransparencyPct", 25)
		AssertEq(Agio.Config.Get("uiTransparency"), true, "a choice applies at once")
		AssertEq(Agio.Config.Get("uiTransparencyPct"), 25, "the degree applies at once")
		T.hidden()
		AssertEq(Agio.Config.Get("uiTransparency"), false, "a skip restores the saved switch")
		AssertEq(Agio.Config.Get("uiTransparencyPct"), 15, "a skip restores the saved degree")

		local kept = T.freshDraft()
		T.setDraft(kept)
		T.chooseTransparency("uiTransparency", true)
		T.chooseTransparency("uiTransparencyPct", 20)
		kept.lists = nil
		T.commit()
		AssertEq(Agio.Config.Get("uiTransparency"), true, "finishing saves the switch")
		AssertEq(Agio.Config.Get("uiTransparencyPct"), 20, "finishing saves the degree")
		T.reset()
	end)
end)

-- ---------------------------------------------------------------------------
-- The Appearance page: the row under the colour, its disabled state, its search
-- ---------------------------------------------------------------------------
local kit = _G.__configWindowKit
if kit then
	local WithClient, LoadConfigWindow = kit.WithClient, kit.LoadConfigWindow
	local Subtree = kit.Subtree

	local function Open()
		LoadConfigWindow()
		Agio.UI.OpenConfig("test")
		local content = Agio.UI.ConfigWindow.GetFrame().content
		AssertTrue(content and content._searchBox, "the configuration window has no search box")
		return content
	end

	local function Close()
		Agio.UI.ToggleConfig("test")
	end

	local function Type(content, text)
		content._searchBox:SetText(text)
		content._searchBox:GetScript("OnTextChanged")(content._searchBox)
	end

	local function RowIndex(content, key)
		for i, entry in ipairs(content._pageRows["ui"] or {}) do
			if entry.searchKey == key then return i end
		end
		return nil
	end

	Test("transparency: the row sits right under the colour, and the degree is dimmed while the switch is off", function()
		WithPrefs(function()
			WithClient(function()
				Transparent(false, 15)
				local content = Open()
				local section = Agio.UI.ConfigText("cfg_sec_style")
				local look = Agio.UI.ConfigWindow.SearchKey("ui", section, Agio.UI.ConfigText("cfg_look_label"))
				local transp = Agio.UI.ConfigWindow.SearchKey("ui", section, Agio.UI.ConfigText("cfg_transp_label"))
				local accent = Agio.UI.ConfigWindow.SearchKey("ui", section, Agio.UI.ConfigText("cfg_accent_label"))
				-- The rows of a page exist once it is on screen.
				content:SelectPage("ui")
				local iLook, iTransp, iAccent = RowIndex(content, look), RowIndex(content, transp), RowIndex(content, accent)
				AssertTrue(iLook ~= nil and iTransp ~= nil and iAccent ~= nil, "the look, the transparency and the accent rows exist")
				AssertEq(iTransp, iLook + 1, "the transparency row is right under the colour")
				AssertTrue(iAccent > iTransp, "the accent row comes after the transparency row")

				local row = content._pageRows["ui"][iTransp].frame
				local function DimCount()
					local n = 0
					for _, w in ipairs(Subtree(row)) do
						if w.__alpha == 0.4 then n = n + 1 end
					end
					return n
				end
				AssertTrue(DimCount() >= 1, "the degree is dimmed while the switch is off")
				Agio.Config.Set("uiTransparency", true)
				AssertEq(DimCount(), 0, "the degree is live while the switch is on")
				Close()
			end)
		end)
	end)

	Test("transparency: the search finds the row by its Spanish and English keywords", function()
		WithPrefs(function()
			WithClient(function()
				local content = Open()
				Type(content, "transparencia")
				local found = false
				for _, r in ipairs(content:GetSearchResults()) do
					if r.entry.label == Agio.UI.ConfigText("cfg_transp_label") then found = true end
				end
				AssertTrue(found, "the Spanish word finds the transparency row")
				-- The English words find the row when the texts are English (the keywords are per language).
				local previous = Agio.Config.Get("uiLanguage")
				Agio.Config.Set("uiLanguage", "en")
				Type(content, "window transparency")
				found = false
				for _, r in ipairs(content:GetSearchResults()) do
					if r.entry.label == Agio.UI.ConfigText("cfg_transp_label") then found = true end
				end
				Agio.Config.Set("uiLanguage", previous)
				AssertTrue(found, "the English words find the transparency row")
				Close()
			end)
		end)
	end)
end

-- ---------------------------------------------------------------------------
-- The texts: both languages, no voseo
-- ---------------------------------------------------------------------------
Test("transparency: the texts of the row and of the Welcome exist in es (neutral) and en", function()
	local VOSEO = { "podés", "tenés", "querés", "elegí", "mirá", "poné", "vos " }
	local function Check(ns, key)
		local entry = Agio.Strings.Entry(ns, key)
		AssertTrue(entry and type(entry.es) == "string" and entry.es ~= "" and type(entry.en) == "string" and entry.en ~= "",
			ns .. "." .. key .. " has no es and en text")
		for _, word in ipairs(VOSEO) do
			AssertTrue(not entry.es:lower():find(word, 1, true), ns .. "." .. key .. " has voseo in es")
		end
	end
	Check("cfg", "cfg_transp_label")
	Check("cfg", "cfg_transp_help")
	Check("cfg", "cfg_kw_transp")
	Check("welcome", "s3_transp")
	AssertEq(Agio.Strings.Entry("cfg", "cfg_transp_help").en, "Shows the game behind the backgrounds. Farm has its own on its page.",
		"the hint in English")
end)

-- Restores the session suppression and the preferences whatever the tests above did.
Theme.SetOpaque(false)
end
