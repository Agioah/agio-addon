-- Frame helpers of Agio.Theme: the regions the engine owns on a frame, the template art it mutes, hover handlers, the
-- 1 px border, the popup box and the column header parts. Structure only: every colour comes from the caller, which reads
-- it from the token store (Store.lua). Paint.lua paints the windows' roles with these helpers.
local Agio = _G.Agio or {}
_G.Agio = Agio

local Theme = Agio.Theme or {}
Agio.Theme = Theme

local Parts = {}
Theme.Parts = Parts

-- Regions the engine made on a frame (frame -> { [part] = true }) and the template regions it muted
-- (region -> { owner, alpha, shown }). Both are weak: a frame that is gone drops out with its parts.
local owned = setmetatable({}, { __mode = "k" })
local muted = setmetatable({}, { __mode = "k" })

--- Records `part` as a region the engine owns on `owner`. Returns `part`.
---@generic T
---@param owner table|nil
---@param part T
---@return T
function Theme.Own(owner, part)
	if type(owner) ~= "table" or type(part) ~= "table" then
		return part
	end
	local rec = owned[owner]
	if not rec then
		rec = {}
		owned[owner] = rec
	end
	rec[part] = true
	return part
end

--- The texture named `name` that the engine draws on `frame`, created once and shown now.
---@param frame table
---@param name string
---@param layer string|nil
---@param sublevel number|nil
---@return table|nil
function Theme.Region(frame, name, layer, sublevel)
	if not frame or not frame.CreateTexture then
		return nil
	end
	frame._twRegions = frame._twRegions or {}
	local tex = frame._twRegions[name]
	if not tex then
		tex = frame:CreateTexture(nil, layer or "ARTWORK", nil, sublevel or 0)
		frame._twRegions[name] = tex
	end
	Theme.Own(frame, tex)
	tex:Show()
	return tex
end

--- Sets the opacity of the parts a paint made on `frame` itself (background, border, bands). The frame's children (text,
--- icons, content) keep theirs, so a window can fade its background. Kept on the frame: a repaint applies it again.
---@param frame table
---@param alpha number 0 to 1
---@return boolean
function Theme.SetBackgroundAlpha(frame, alpha)
	if not frame then
		return false
	end
	local a = math.max(0, math.min(1, tonumber(alpha) or 1))
	frame._twBgAlpha = a
	local function Fade(part)
		if type(part) ~= "table" then
			return
		end
		-- The texture keeps its token colour (including its alpha, such as the 9 % line border) and the window opacity
		-- multiplies it: SetAlpha would replace the token alpha in the client (the line border would turn opaque white).
		local base = part._twBaseColor
		if type(base) == "table" and part.SetVertexColor then
			part:SetVertexColor(base[1], base[2], base[3], (base[4] or 1) * a)
		elseif part.SetAlpha then
			part:SetAlpha(a)
		end
	end
	for _, tex in pairs(type(frame._twRegions) == "table" and frame._twRegions or {}) do
		Fade(tex)
	end
	for _, part in pairs(type(frame._twBase) == "table" and frame._twBase or {}) do
		Fade(part)
	end
	Fade(frame._agioBg)
	Fade(frame._agioBorder)
	Fade(frame._agioRule)
	Fade(frame._agioActiveLine)
	Fade(frame._agioBarRule)
	Fade(frame._agioAsideRule)
	-- The gradient keeps its own colours: the window opacity is the texture's alpha.
	if frame._agioGradient and frame._agioGradient.SetAlpha then
		frame._agioGradient:SetAlpha(a)
	end
	return true
end

--- Sets or clears (nil) the backdrop of `frame`.
---@param frame table
---@param backdrop table|nil
---@param bg table|nil RGBA
---@param border table|nil RGBA
---@return boolean
function Theme.SetBackdrop(frame, backdrop, bg, border)
	if not frame or not frame.SetBackdrop then
		return false
	end
	frame:SetBackdrop(backdrop)
	if backdrop and bg and frame.SetBackdropColor then
		frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
	end
	if backdrop and border and frame.SetBackdropBorderColor then
		frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
	end
	return true
end

--- Hides a part of a Blizzard template (alpha 0 and hidden, so the client's own Show does not bring it back). The state it
--- had is recorded under `owner`. A region muted twice keeps the state of the first mute.
---@param region table|nil
---@param owner table|nil
function Theme.Mute(region, owner)
	if type(region) ~= "table" or not region.Hide then
		return
	end
	if muted[region] == nil then
		muted[region] = {
			owner = owner,
			alpha = region.GetAlpha and region:GetAlpha() or 1,
			shown = not (region.IsShown and region:IsShown() == false),
		}
	end
	if region.SetAlpha then
		region:SetAlpha(0)
	end
	region:Hide()
end

-- The keys only a Blizzard template frame carries (NineSlice of the panel templates, Left of the button, tab and edit box
-- templates). Plain frames of the addon never set them.
local TEMPLATE_MARKS = { "NineSlice", "Left" }

--- True when `frame` is a Blizzard template frame: `opts.template` decides when given, else the template parts tell.
---@param frame table|nil
---@param opts table|nil
---@return boolean
function Theme.IsTemplate(frame, opts)
	if type(opts) == "table" and opts.template ~= nil then
		return opts.template == true
	end
	if not frame then
		return false
	end
	for i = 1, #TEMPLATE_MARKS do
		if type(frame[TEMPLATE_MARKS[i]]) == "table" then
			return true
		end
	end
	return false
end

---@param fs table|nil
---@param r number
---@param g number
---@param b number
---@param a number|nil
function Theme.SetTextColor(fs, r, g, b, a)
	if fs and fs.SetTextColor then
		fs:SetTextColor(r, g, b, a or 1)
	end
end

---@param frame table
---@param l number
---@param r number
---@param t number
---@param b number
function Theme.SetTextInsets(frame, l, r, t, b)
	if frame and frame.SetTextInsets then
		frame:SetTextInsets(l, r, t, b)
	end
end

--- Installs the hover handlers of the paint that is active now: `enter(frame)` and `leave(frame)` run on the frame's own
--- OnEnter/OnLeave. A new paint replaces them.
---@param frame table
---@param enter fun(frame: table)|nil
---@param leave fun(frame: table)|nil
function Theme.Hover(frame, enter, leave)
	if not frame then
		return
	end
	frame._twHover = { enter = enter, leave = leave }
	if not frame._twHoverHooked and frame.HookScript then
		frame._twHoverHooked = true
		frame:HookScript("OnEnter", function(self)
			local h = self._twHover
			if h and h.enter then
				Agio.SafeCall("theme", "hover.enter", h.enter, self)
			end
		end)
		frame:HookScript("OnLeave", function(self)
			local h = self._twHover
			if h and h.leave then
				Agio.SafeCall("theme", "hover.leave", h.leave, self)
			end
		end)
	end
end

-- ----------------------------------------------------------------------------
-- Parts
-- ----------------------------------------------------------------------------

local FRAME_ART_LEVEL = 5
local BAR_LEVEL = FRAME_ART_LEVEL + 1
Parts.BAR_LEVEL = BAR_LEVEL

--- The label of a control: `opts.label`, the frame's label, or its font string.
---@param frame table
---@param opts table|nil
---@return table|nil
function Parts.Label(frame, opts)
	if type(opts) == "table" and opts.label then
		return opts.label
	end
	return frame.label or frame._label or (frame.GetFontString and frame:GetFontString()) or nil
end

--- A window's button that is disabled. A tab is not one: the client disables a selected tab too.
---@param frame table
---@return boolean
function Parts.DisabledButton(frame)
	return frame._twRole == "button" and frame.IsEnabled ~= nil and not frame:IsEnabled()
end

--- Raises a bar and every frame inside it to `level` or above.
---@param bar table|nil
---@param level number
function Parts.RaiseBar(bar, level, seen)
	if type(bar) ~= "table" or not bar.SetFrameLevel then
		return
	end
	-- Each frame is raised once per call: a child list that leads back to a frame already raised stops here.
	seen = seen or {}
	if seen[bar] then
		return
	end
	seen[bar] = true
	bar:SetFrameLevel(level)
	if type(bar.GetChildren) ~= "function" then
		return
	end
	local kids = { bar:GetChildren() }
	for i = 1, #kids do
		local kid = kids[i]
		if type(kid) == "table" and kid.GetFrameLevel and kid:GetFrameLevel() <= level then
			Parts.RaiseBar(kid, level + 1, seen)
		end
	end
end

--- The bars of a template window sit above its NineSlice art.
---@param frame table
function Parts.RaiseBarsOverTemplateArt(frame)
	local metal = frame.NineSlice
	if type(metal) ~= "table" or not metal.GetFrameLevel then
		return
	end
	local level = metal:GetFrameLevel() + 1
	Parts.RaiseBar(frame.titleBar, level)
	Parts.RaiseBar(frame.footerBar, level)
end

---@param frame table
function Parts.ClearBackdrop(frame)
	Theme.SetBackdrop(frame, nil)
end

---@param frame table
---@param names string[]
function Parts.MuteParts(frame, names)
	for i = 1, #names do
		Theme.Mute(frame[names[i]], frame)
	end
end

---@param frame table
---@param getters table list of { key, getterName }
function Parts.MuteStates(frame, getters)
	for i = 1, #getters do
		local getter = frame[getters[i][2]]
		if type(getter) == "function" then
			Theme.Mute(getter(frame), frame)
		end
	end
end

---@param frame table
---@param c table RGBA
function Parts.SetEdgeColor(frame, c)
	for _, name in ipairs({ "top", "bottom", "left", "right" }) do
		local tex = frame._twRegions and frame._twRegions["edge_" .. name]
		if tex then
			tex:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
		end
	end
	local ring = frame._twRegions and frame._twRegions.ring
	if ring then
		ring:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
	end
end

--- A 1 px border made of four edge textures.
---@param frame table
---@param c table RGBA
function Parts.Border(frame, c)
	local top = Theme.Region(frame, "edge_top", "BORDER", 2)
	local bottom = Theme.Region(frame, "edge_bottom", "BORDER", 2)
	local left = Theme.Region(frame, "edge_left", "BORDER", 2)
	local right = Theme.Region(frame, "edge_right", "BORDER", 2)
	if not (top and bottom and left and right) then
		return
	end
	top:ClearAllPoints()
	top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	top:SetHeight(1)
	bottom:ClearAllPoints()
	bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
	bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	bottom:SetHeight(1)
	left:ClearAllPoints()
	left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
	left:SetWidth(1)
	right:ClearAllPoints()
	right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	right:SetWidth(1)
	frame._twEdgeBase = c
	Parts.SetEdgeColor(frame, c)
end

--- A popup box: `fill` as its solid background, `veil` (optional) a tint over it, and a 1 px border in `edge`.
---@param frame table
---@param fill table RGBA
---@param edge table RGBA
---@param veil table|nil RGBA
function Parts.SolidBox(frame, fill, edge, veil)
	local bg = Theme.Region(frame, "popup_bg", "BACKGROUND", -8)
	local tint = Theme.Region(frame, "popup_veil", "BACKGROUND", -7)
	if not bg or not tint then
		return
	end
	bg:ClearAllPoints()
	bg:SetAllPoints(frame)
	bg:SetColorTexture(fill[1], fill[2], fill[3], fill[4] or 1)
	tint:ClearAllPoints()
	tint:SetAllPoints(frame)
	if veil then
		tint:SetColorTexture(veil[1], veil[2], veil[3], veil[4] or 1)
		tint:Show()
	else
		tint:Hide()
	end
	Parts.Border(frame, edge)
end

-- ----------------------------------------------------------------------------
-- Column header (role column_header): the label and its room for the sort mark.
-- ----------------------------------------------------------------------------

local COLUMN_LABEL_INSET = 6
local COLUMN_LABEL_ROOM = 16

Theme.Column = Theme.Column or {}
local Column = Theme.Column

--- The label of a column header: its text when `text` is given, and its place (clear of the sort mark when `sorted`).
---@param frame table
---@param text string|nil
---@param sorted boolean
---@return table|nil
function Column.Text(frame, text, sorted)
	local label = frame._label or frame.label
	if not label then
		return nil
	end
	if text ~= nil then
		label:SetText(text)
	end
	local right = sorted and -COLUMN_LABEL_ROOM or -COLUMN_LABEL_INSET
	label:ClearAllPoints()
	if label:GetJustifyH() == "RIGHT" then
		label:SetPoint("RIGHT", frame, "RIGHT", right, 0)
	else
		label:SetPoint("LEFT", frame, "LEFT", COLUMN_LABEL_INSET, 0)
		if sorted then
			label:SetPoint("RIGHT", frame, "RIGHT", right, 0)
		end
	end
	return label
end

-- ----------------------------------------------------------------------------
-- Title bar and tab row placements.
-- ----------------------------------------------------------------------------

local CLOSE_GAP = 6
local CENTERED_LOGO_GAP = 6

--- Places the title, the close and the logo of a title bar: the close at the bar's right, the title centred (or left at its
--- inset when the variation aligns titles left, token `tla`), and the logo `opts.logo` just left of the title (`true` paints
--- the look's "logo" mark, a string draws that icon, `false` hides the logo).
---@param _frame table
---@param bar table
---@param title table
---@param closeBtn table
---@param opts table|nil { closeInset = number, titleInset = number, logo = boolean|string, logoSize = number }
function Parts.TitleBar(_frame, bar, title, closeBtn, opts)
	local closeInset = Theme.TitleBar.Value("close_inset", type(opts) == "table" and opts.closeInset or 4)
	closeBtn:ClearAllPoints()
	closeBtn:SetPoint("RIGHT", bar, "RIGHT", -closeInset, 0)
	local y = Theme.TitleBar.ContentY()
	local logo = type(opts) == "table" and opts.logo or nil
	local size = type(opts) == "table" and opts.logoSize or 18
	local hasLogo = logo == true or type(logo) == "string"
	local left = Theme.Enum("tla") == "left"
	title:ClearAllPoints()
	if left then
		local inset = Theme.TitleBar.Value("title_inset", type(opts) == "table" and opts.titleInset or 10)
		local x = inset + (hasLogo and (size + CENTERED_LOGO_GAP) or 0)
		title:SetJustifyH("LEFT")
		title:SetPoint("LEFT", bar, "LEFT", x, y)
	else
		title:SetJustifyH("CENTER")
		title:SetPoint("CENTER", bar, "CENTER", 0, y)
	end
	if logo == true then
		if bar._twLogo then
			bar._twLogo:Hide()
		end
		local logoFrame = bar._twLogoFrame
		if not logoFrame then
			logoFrame = Theme.Own(bar, _G.CreateFrame("Frame", nil, bar))
			bar._twLogoFrame = logoFrame
		end
		logoFrame:ClearAllPoints()
		logoFrame:SetSize(size, size)
		logoFrame:SetPoint("RIGHT", title, "LEFT", -CENTERED_LOGO_GAP, 0)
		Theme.Paint(logoFrame, "logo")
		logoFrame:Show()
	elseif type(logo) == "string" then
		if bar._twLogoFrame then
			bar._twLogoFrame:Hide()
		end
		local tex = bar._twLogo
		if not tex then
			tex = Theme.Own(bar, bar:CreateTexture(nil, "OVERLAY"))
			bar._twLogo = tex
		end
		tex:ClearAllPoints()
		tex:SetSize(size, size)
		tex:SetPoint("RIGHT", title, "LEFT", -CENTERED_LOGO_GAP, 0)
		tex:Show()
		Theme.Icons.Apply(tex, logo)
	else
		if bar._twLogo then
			bar._twLogo:Hide()
		end
		if bar._twLogoFrame then
			bar._twLogoFrame:Hide()
		end
	end
end

--- The x offset of a control on the right of a title bar, clear of the close (negative).
---@param closeBtn table
---@param defaultInset number|nil
---@param gap number|nil
---@return number
function Parts.LeftOfClose(closeBtn, defaultInset, gap)
	local w = closeBtn:GetWidth() or 0
	local inset = Theme.TitleBar.Value("close_inset", defaultInset or 4)
	return -(inset + w + (gap or CLOSE_GAP))
end

--- Lays out the bottom tabs of a window inside its footer and returns the body's bottom inset.
---@param frame table the window
---@param row table the tab row
---@param footer table|nil the footer bar
---@param height number the footer's height
---@param pad table|nil { x, y }
---@return number bodyInset
function Parts.TabsInside(frame, row, footer, height, pad)
	local px = pad and pad.x or 0
	local py = pad and pad.y or 0
	if footer then
		footer:ClearAllPoints()
		footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 1, 1)
		footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
		footer:SetHeight(height)
	end
	if footer and row ~= footer then
		row:ClearAllPoints()
		row:SetPoint("BOTTOMLEFT", footer, "BOTTOMLEFT", px, py)
		row:SetPoint("BOTTOMRIGHT", footer, "BOTTOMRIGHT", -px, py)
	elseif not footer then
		Agio.Log("warn", "theme", "tabs.no_footer", "Tabs inside the window need a footer bar", { height = height })
	end
	return footer and (height + 1) or 8
end
