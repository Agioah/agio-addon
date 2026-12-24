local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local Kit = {}
Agio.Kit = Kit

-- Visible texts of this file (es and en), resolved with Agio.Strings in the client language.
if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("kit", {
		toast_anchor_hint = { es = "Ancla de Toasts Agio — Arrastrar · Clic derecho para fijar", en = "Agio toast anchor — Drag · Right click to lock" },
		toast_anchor_locked = { es = "Posición de toasts fijada", en = "Toast position locked" },
		toast_anchor_reset = { es = "Posición de toasts restablecida", en = "Toast position reset" },
		modal_ok = { es = "Entendido", en = "Got it" },
		modal_cancel = { es = "Cancelar", en = "Cancel" },
		sev_info_title = { es = "Información", en = "Information" },
		sev_warn_title = { es = "Aviso", en = "Warning" },
		sev_error_title = { es = "Error", en = "Error" },
	})
end

---@param key string a key of the `kit` namespace
---@return string
local function KitText(key)
	return (Agio.Strings and Agio.Strings.T) and Agio.Strings.T("kit", key) or key
end

-- Grid text alignment. Hard-coded to the right for now: when it becomes a
-- preference this accessor will read the configuration, and every tabular grid
-- reads the same value instead of hard-coding an alignment in each window.
local GRID_TEXT_ALIGN = "RIGHT"
local GRID_HEADER_ALIGN = "CENTER"

---@return string alignment used by every grid header and cell
function Kit.GetGridTextAlign()
	return GRID_TEXT_ALIGN
end

---@return string alignment used by every grid column header
function Kit.GetGridHeaderAlign()
	return GRID_HEADER_ALIGN
end

local CIRCLE_DOT_TEX = "Interface\\AddOns\\Agio\\Media\\Shapes\\dot.png"

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"
local STOCK_FONT = "Fonts\\FRIZQT__.TTF"

local MAX_VISIBLE_TOASTS = 3
local TOAST_WIDTH = 340
local TOAST_MIN_HEIGHT = 34
local TOAST_GAP = 6
local TOAST_TOP_OFFSET = -90
local DEFAULT_TOAST_DURATION = 3.2

local TOAST_KINDS = {
	info = { colorKey = "info", cfgKey = "uiToastShowInfo", fallback = { 0.36, 0.72, 1.0, 1.0 } },
	success = { colorKey = "green", cfgKey = "uiToastShowSuccess", fallback = { 0.047, 0.824, 0.616, 1.0 } },
	warn = { colorKey = "warn", cfgKey = "uiToastShowWarn", fallback = { 1.0, 0.78, 0.25, 1.0 } },
	error = { colorKey = "red", cfgKey = "uiToastShowError", fallback = { 1.0, 0.30, 0.30, 1.0 } },
}

local toastState = {
	active = {},
	queue = {},
	pool = {},
	anchorFrame = nil,
	anchorUnlocked = false,
}

local DEFAULT_TOAST_ANCHOR = {
	point = "TOP",
	relPoint = "TOP",
	x = 0,
	y = TOAST_TOP_OFFSET,
}

-- The one animations gate (Agio.Motion, loaded before this file): the preference, or off while the session suppresses them.
local function AnimationsEnabled()
	if Agio.Motion and Agio.Motion.AnimationsEnabled then
		return Agio.Motion.AnimationsEnabled()
	end
	if Agio.db and Agio.db.uiAnimationsEnabled ~= nil then
		return Agio.db.uiAnimationsEnabled == true
	end
	if Agio.Config and Agio.Config.Get then
		return Agio.Config.Get("uiAnimationsEnabled") ~= false
	end
	return true
end

local function Token(token, alpha)
	local r, g, b, a = Agio.Theme.Get(token, alpha)
	return { r, g, b, a or 1 }
end

local function GetPalette()
	return {
		panel = Token("panel"),
		inset = Token("field"),
		border = Token("line"),
		accent = Token("acc"),
		green = Token("good"),
		red = Token("bad"),
		warn = Token("warn"),
		info = Token("info"),
		text = Token("text"),
		dim = Token("dim"),
		barBg = Token("shell"),
		barFill = Token("acc", 0.92),
	}
end

local function CreateStyledText(parent, role, size)
	if Agio.Theme and Agio.Theme.CreateText then
		return Agio.Theme.CreateText(parent, role, size)
	end
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	local pal = GetPalette()
	if fs.SetFont then
		Agio.SafeCall("kit", "text.setfont", fs.SetFont, fs, pal.font or STOCK_FONT, size or 11, pal.outline or "")
	end
	fs:SetTextColor(1, 1, 1, 1)
	return fs
end

---@param frameType string
---@param parent Frame|nil
---@return Frame
local function NewBackdropFrame(frameType, parent)
	return CreateFrame(frameType, nil, parent)
end

-- ============================================================================
-- 1. CreateProgressBar
-- ============================================================================

---@class AgioKitProgressBar: Frame
---@field SetLabel fun(self: AgioKitProgressBar, text: any)
---@field GetLabelHeight fun(self: AgioKitProgressBar): number
---@field SetLabelFitted fun(self: AgioKitProgressBar, text: string, maxWidth: number): string, number|nil
---@field SetIndeterminate fun(self: AgioKitProgressBar, enabled: boolean)
---@field SetValue fun(self: AgioKitProgressBar, current: number, max?: number, labelText?: string)
---@field Reset fun(self: AgioKitProgressBar)

---@param parent Frame
---@param opts table|nil
---@return AgioKitProgressBar|nil
function Kit.CreateProgressBar(parent, opts)
	if not parent or not _G.CreateFrame then
		return nil
	end
	local cfg = type(opts) == "table" and opts or {}
	local width = cfg.width or 220
	local height = cfg.height or 18
	local showPercent = (cfg.showPercent ~= false)
	local smooth = (cfg.smooth ~= false)

	local container = NewBackdropFrame("Frame", parent) --[[@as AgioKitProgressBar]]
	container:SetSize(width, height)
	Agio.Theme.Paint(container, "inset")

	local fill = container:CreateTexture(nil, "ARTWORK")
	fill:SetPoint("TOPLEFT", container, "TOPLEFT", 1, -1)
	fill:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 1, 1)
	fill:SetWidth(0.001)
	fill:Hide()

	local labelFS = CreateStyledText(container, "text", 10)
	labelFS:SetPoint("LEFT", container, "LEFT", 6, 0)
	labelFS:SetPoint("RIGHT", container, "RIGHT", showPercent and -38 or -6, 0)
	labelFS:SetJustifyH("LEFT")
	-- labelWrap: a long label wraps inside the bar instead of running past it; the window then sizes the bar to
	-- GetLabelHeight (a single-line label keeps the bar's height).
	labelFS:SetWordWrap(cfg.labelWrap == true)
	labelFS:SetText(cfg.label or "")

	local pctFS = CreateStyledText(container, "dim", 10)
	pctFS:SetPoint("RIGHT", container, "RIGHT", -6, 0)
	pctFS:SetJustifyH("RIGHT")
	pctFS:SetText(showPercent and "0%" or "")
	if not showPercent then
		pctFS:Hide()
	end

	local barState = {
		current = 0,
		target = 0,
		indeterminate = false,
		pulsePhase = 0,
		customColor = cfg.color,
	}

	local function ApplyFillColor()
		local pal = GetPalette()
		local c = barState.customColor or pal.barFill or pal.accent
		Agio.Theme.Color(fill, "fill", c[1], c[2], c[3], c[4] or 0.90)
	end
	-- The fill follows a palette change (the accent) at once; a bar with its own colour keeps it.
	Agio.Theme.OnChange(ApplyFillColor)

	local function RenderRatio(ratio)
		local clamped = ratio
		if clamped < 0 then
			clamped = 0
		elseif clamped > 1 then
			clamped = 1
		end
		local innerW = math.max(1, (container:GetWidth() or width) - 2)
		if clamped <= 0.001 then
			fill:Hide()
			return
		end
		fill:ClearAllPoints()
		fill:SetPoint("TOPLEFT", container, "TOPLEFT", 1, -1)
		fill:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 1, 1)
		fill:SetWidth(math.max(1, innerW * clamped))
		fill:Show()
	end

	-- The indeterminate segment at a phase of its travel (0 = at the start).
	local function RenderIndeterminate(phase)
		local innerW = math.max(1, (container:GetWidth() or width) - 2)
		local segW = math.max(16, innerW * 0.28)
		local travel = math.max(0, innerW - segW)
		local offset = travel * phase
		fill:ClearAllPoints()
		fill:SetPoint("TOPLEFT", container, "TOPLEFT", 1 + offset, -1)
		fill:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 1 + offset, 1)
		fill:SetWidth(segW)
		fill:Show()
	end

	local function OnUpdate(_, elapsed)
		-- The session suppresses every animation (QA, the viewer): the bar stops at its final state at once.
		if Agio.Motion and Agio.Motion.IsSuppressed and Agio.Motion.IsSuppressed() then
			container:SetScript("OnUpdate", nil)
			if barState.indeterminate then
				RenderIndeterminate(0)
			else
				barState.current = barState.target
				RenderRatio(barState.current)
			end
			return
		end
		if barState.indeterminate then
			barState.pulsePhase = (barState.pulsePhase + elapsed * 1.15) % 1
			RenderIndeterminate(barState.pulsePhase)
			return
		end

		local diff = barState.target - barState.current
		if math.abs(diff) <= 0.002 then
			barState.current = barState.target
			RenderRatio(barState.current)
			container:SetScript("OnUpdate", nil)
			return
		end
		local step = math.min(1, elapsed * 12)
		barState.current = barState.current + diff * step
		RenderRatio(barState.current)
	end

	ApplyFillColor()

	---@param text string
	function container:SetLabel(text)
		labelFS:SetText(tostring(text or ""))
	end

	--- Height of the label as drawn (it grows when a wrapping label takes more than one line).
	---@return number
	function container:GetLabelHeight()
		local h = labelFS.GetStringHeight and labelFS:GetStringHeight()
		return type(h) == "number" and math.ceil(h) or 0
	end

	--- Shows `text` in the label cut with an ellipsis so that it fits `maxWidth` at the current font (Theme.FitText).
	--- Returns the text shown and the width of the whole text (nil without a measure).
	---@param text string
	---@param maxWidth number
	---@return string shown
	---@return number|nil fullWidth
	function container:SetLabelFitted(text, maxWidth)
		return Agio.Theme.FitText(labelFS, text, maxWidth)
	end

	---@param enabled boolean
	function container:SetIndeterminate(enabled)
		barState.indeterminate = enabled == true
		if barState.indeterminate then
			barState.pulsePhase = 0
			if showPercent then
				pctFS:SetText("...")
			end
			self:SetScript("OnUpdate", OnUpdate)
		else
			self:SetScript("OnUpdate", nil)
			RenderRatio(barState.current)
		end
	end

	---@param current number
	---@param max number|nil
	---@param labelText string|nil
	function container:SetValue(current, max, labelText)
		if labelText ~= nil then
			labelFS:SetText(tostring(labelText))
		end
		local ratio = 0
		if type(max) == "number" and max > 0 then
			ratio = (tonumber(current) or 0) / max
		else
			ratio = tonumber(current) or 0
		end
		if ratio < 0 then
			ratio = 0
		elseif ratio > 1 then
			ratio = 1
		end

		barState.indeterminate = false
		barState.target = ratio

		if showPercent then
			pctFS:SetText(string.format("%d%%", math.floor(ratio * 100 + 0.5)))
		end

		if smooth and AnimationsEnabled() then
			self:SetScript("OnUpdate", OnUpdate)
		else
			barState.current = ratio
			self:SetScript("OnUpdate", nil)
			RenderRatio(ratio)
		end
	end

	function container:Reset()
		barState.indeterminate = false
		barState.current = 0
		barState.target = 0
		self:SetScript("OnUpdate", nil)
		fill:Hide()
		if showPercent then
			pctFS:SetText("0%")
		end
	end

	if container.HookScript then
		container:HookScript("OnSizeChanged", function()
			if not barState.indeterminate then
				RenderRatio(barState.current)
			end
		end)
	end

	return container
end

-- ============================================================================
-- 2. Notify (non-intrusive toasts with a queue of up to 3 visible)
-- ============================================================================

local function GetToastAnchor()
	local saved = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("toast")
	if type(saved) ~= "table" and Agio.db and type(rawget(Agio.db, "uiToastAnchor")) == "table" then
		saved = rawget(Agio.db, "uiToastAnchor")
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("toast", saved)
		end
		rawset(Agio.db, "uiToastAnchor", nil)
	end
	if type(saved) == "table" and type(saved.point) == "string" and type(saved.relPoint) == "string" then
		return {
			point = saved.point,
			relPoint = saved.relPoint,
			x = tonumber(saved.x) or 0,
			y = tonumber(saved.y) or TOAST_TOP_OFFSET,
		}
	end
	return {
		point = DEFAULT_TOAST_ANCHOR.point,
		relPoint = DEFAULT_TOAST_ANCHOR.relPoint,
		x = DEFAULT_TOAST_ANCHOR.x,
		y = DEFAULT_TOAST_ANCHOR.y,
	}
end

local function SaveToastAnchor(point, relPoint, x, y)
	local db = Agio.Config.Store()
	local anchor = {
		point = type(point) == "string" and point or DEFAULT_TOAST_ANCHOR.point,
		relPoint = type(relPoint) == "string" and relPoint or DEFAULT_TOAST_ANCHOR.relPoint,
		x = math.floor((tonumber(x) or 0) + 0.5),
		y = math.floor((tonumber(y) or TOAST_TOP_OFFSET) + 0.5),
	}
	if Agio.Config and Agio.Config.SaveLayout then
		Agio.Config.SaveLayout("toast", anchor)
	end
	rawset(db, "uiToastAnchor", nil)
	Agio.Log("info", "kit", "toast.anchor.saved", "Toast anchor position saved", anchor)
	return anchor
end

local function RepositionToasts()
	local anchor = GetToastAnchor()
	local growUp = anchor.point:sub(1, 6) == "BOTTOM"
	local dir = growUp and 1 or -1
	local offset = 0
	for i = 1, #toastState.active do
		local t = toastState.active[i]
		t:ClearAllPoints()
		t:SetPoint(anchor.point, UIParent, anchor.relPoint, anchor.x, anchor.y + (dir * offset))
		offset = offset + (t:GetHeight() or TOAST_MIN_HEIGHT) + TOAST_GAP
	end
end

local function StyleToastAnchorFrame(frame)
	if not frame then
		return
	end
	local pal = GetPalette()
	Agio.Theme.Paint(frame, "popup", { kind = "toast" })
	local rim = pal.accent
	if frame.SetBackdropBorderColor and rim then
		frame:SetBackdropBorderColor(rim[1], rim[2], rim[3], 1)
	end
	if frame._stripe and rim then
		Agio.Theme.Color(frame._stripe, "line", rim[1], rim[2], rim[3], 1)
	end
	if frame._label and pal.text then
		frame._label:SetTextColor(pal.text[1], pal.text[2], pal.text[3], 1)
	end
end

-- A palette change (the accent) restyles the toast anchor at once, shown or not.
Agio.Theme.OnChange(function()
	if toastState.anchorFrame then
		StyleToastAnchorFrame(toastState.anchorFrame)
	end
end)

local function EnsureToastAnchorFrame()
	if toastState.anchorFrame then
		return toastState.anchorFrame
	end
	if not _G.CreateFrame or not _G.UIParent then
		return nil
	end

	---@class AgioKitToastAnchor: Frame
	---@field _stripe Texture
	---@field _label FontString
	local f = NewBackdropFrame("Frame", UIParent)
	f:SetSize(TOAST_WIDTH, TOAST_MIN_HEIGHT + 6)
	f:SetFrameStrata("DIALOG")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")

	local stripe = f:CreateTexture(nil, "ARTWORK")
	stripe:SetWidth(3)
	stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
	f._stripe = stripe

	local lbl = CreateStyledText(f, "text", 10)
	lbl:SetPoint("LEFT", f, "LEFT", 10, 0)
	lbl:SetPoint("RIGHT", f, "RIGHT", -10, 0)
	lbl:SetJustifyH("CENTER")
	lbl:SetText(KitText("toast_anchor_hint"))
	f._label = lbl

	f:SetScript("OnDragStart", function(self)
		if self.Raise then self:Raise() end
		self:StartMoving()
	end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		SaveToastAnchor(point, relPoint, x, y)
		RepositionToasts()
	end)
	f:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" then
			Kit.SetToastAnchorUnlocked(false)
		end
	end)

	f:Hide()
	toastState.anchorFrame = f
	return f
end

---@return boolean
function Kit.IsToastAnchorUnlocked()
	return toastState.anchorUnlocked == true
end

---@param unlocked boolean
---@param silent boolean|nil suppress the locked toast (used by Reset, which shows its own single toast)
function Kit.SetToastAnchorUnlocked(unlocked, silent)
	local want = unlocked == true
	local wasUnlocked = toastState.anchorUnlocked == true
	toastState.anchorUnlocked = want

	local f = EnsureToastAnchorFrame()
	if not f then
		return
	end

	if want then
		local anchor = GetToastAnchor()
		StyleToastAnchorFrame(f)
		f:ClearAllPoints()
		f:SetPoint(anchor.point, UIParent, anchor.relPoint, anchor.x, anchor.y)
		f:Show()
		if f.Raise then f:Raise() end
		Agio.Log("info", "kit", "toast.anchor.unlocked", "Toast anchor unlocked for positioning")
	else
		f:Hide()
		if wasUnlocked then
			local point, _, relPoint, x, y = f:GetPoint(1)
			if point then
				SaveToastAnchor(point, relPoint, x, y)
			end
			RepositionToasts()
			if silent ~= true then
				Kit.Notify(KitText("toast_anchor_locked"), "success", 2.5)
			end
		end
	end
end

---@return boolean
function Kit.ToggleToastAnchor()
	Kit.SetToastAnchorUnlocked(not Kit.IsToastAnchorUnlocked())
	return Kit.IsToastAnchorUnlocked()
end

function Kit.ResetToastAnchor()
	local anchor = SaveToastAnchor(
		DEFAULT_TOAST_ANCHOR.point,
		DEFAULT_TOAST_ANCHOR.relPoint,
		DEFAULT_TOAST_ANCHOR.x,
		DEFAULT_TOAST_ANCHOR.y
	)
	if toastState.anchorFrame then
		StyleToastAnchorFrame(toastState.anchorFrame)
		toastState.anchorFrame:ClearAllPoints()
		toastState.anchorFrame:SetPoint(anchor.point, UIParent, anchor.relPoint, anchor.x, anchor.y)
	end
	if toastState.anchorUnlocked then
		Kit.SetToastAnchorUnlocked(false, true)
	end
	RepositionToasts()
	Kit.Notify(KitText("toast_anchor_reset"), "info", 2.5)
end

local function AcquireToastFrame()
	local n = #toastState.pool
	if n > 0 then
		local reused = toastState.pool[n]
		toastState.pool[n] = nil
		return reused
	end

	---@class AgioKitToast: Frame
	---@field _stripe Texture the colour stripe at the left edge
	---@field _msg FontString the message
	---@field _kind string|nil the kind of the toast (info, success, warn, error)
	---@field _token number|nil the dismiss token of the toast
	---@field _coin Frame|nil the sale notice's coin (SaleNotice), hidden when the toast is shown again
	local f = NewBackdropFrame("Frame", UIParent)
	f:SetSize(TOAST_WIDTH, TOAST_MIN_HEIGHT)
	f:SetFrameStrata("TOOLTIP")
	f:EnableMouse(false)

	local stripe = f:CreateTexture(nil, "ARTWORK")
	stripe:SetWidth(3)
	stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
	f._stripe = stripe

	local msgFS = CreateStyledText(f, "text", 11)
	msgFS:SetPoint("LEFT", f, "LEFT", 12, 0)
	msgFS:SetPoint("RIGHT", f, "RIGHT", -12, 0)
	msgFS:SetJustifyH("LEFT")
	if msgFS.SetWordWrap then
		msgFS:SetWordWrap(true)
	end
	f._msg = msgFS
	f:Hide()
	return f
end

local ProcessToastQueue

local function DismissToast(toast)
	local idx = nil
	for i = 1, #toastState.active do
		if toastState.active[i] == toast then
			idx = i
			break
		end
	end
	if not idx then
		return
	end
	table.remove(toastState.active, idx)
	RepositionToasts()

	local function Recycle()
		toast:Hide()
		toast:SetScript("OnUpdate", nil)
		toastState.pool[#toastState.pool + 1] = toast
		ProcessToastQueue()
	end

	if Agio.Motion and Agio.Motion.FadeOut then
		Agio.Motion.FadeOut(toast, 0.22, true)
		if _G.C_Timer and _G.C_Timer.After then
			_G.C_Timer.After(0.24, Recycle)
		else
			Recycle()
		end
	else
		Recycle()
	end
end

local function ScheduleToastDismiss(toast, duration)
	if _G.C_Timer and _G.C_Timer.After then
		local token = (toast._token or 0) + 1
		toast._token = token
		local dismiss = function()
			if toast._token == token then
				DismissToast(toast)
			end
		end
		_G.C_Timer.After(duration, Agio.Guard("kit", "toast.dismiss", dismiss) or dismiss)
		return
	end
	local elapsedAcc = 0
	toast:SetScript("OnUpdate", function(self, elapsed)
		elapsedAcc = elapsedAcc + elapsed
		if elapsedAcc >= duration then
			self:SetScript("OnUpdate", nil)
			DismissToast(self)
		end
	end)
end

-- The colours of a toast (its stripe by kind, its text) from the live palette.
local function PaintToastColours(toast)
	local pal = GetPalette()
	local spec = TOAST_KINDS[toast._kind] or TOAST_KINDS.info
	local accent = pal[spec.colorKey] or spec.fallback
	if pal.text and toast._msg.SetTextColor then
		toast._msg:SetTextColor(pal.text[1], pal.text[2], pal.text[3], pal.text[4] or 1)
	end
	Agio.Theme.Color(toast._stripe, "line", accent[1], accent[2], accent[3], 1)
end

-- A palette change (the accent) re-tints the toasts on screen at once.
Agio.Theme.OnChange(function()
	for i = 1, #toastState.active do
		PaintToastColours(toastState.active[i])
	end
end)

local function ShowToastItem(item)
	local toast = AcquireToastFrame()
	toast._kind = item.kind

	Agio.Theme.Toast.Apply(toast, toast._kind)
	PaintToastColours(toast)
	-- A pooled toast starts as a plain one: its text takes the default place and a sale's coin is hidden (SaleNotice).
	toast._msg:ClearAllPoints()
	toast._msg:SetPoint("LEFT", toast, "LEFT", 12, 0)
	toast._msg:SetPoint("RIGHT", toast, "RIGHT", -12, 0)
	local coin = rawget(toast, "_coin") -- the field itself: a fake frame answers any other key
	if coin then
		coin:Hide()
	end
	toast._msg:SetText(item.message)
	if item.onShown then
		Agio.SafeCall("kit", "toast.onShown", item.onShown, toast)
	end

	local textH = (toast._msg.GetStringHeight and toast._msg:GetStringHeight()) or 14
	toast:SetHeight(math.max(TOAST_MIN_HEIGHT, math.ceil(textH) + 16))
	toast:EnableMouse(false)

	toastState.active[#toastState.active + 1] = toast
	RepositionToasts()

	if Agio.Motion and Agio.Motion.FadeIn then
		Agio.Motion.FadeIn(toast, 0.18)
		if Agio.Motion.SlideY then
			Agio.Motion.SlideY(toast, -8, 0.18)
		end
	else
		toast:SetAlpha(1)
		toast:Show()
	end

	ScheduleToastDismiss(toast, item.duration)
end

ProcessToastQueue = function()
	while #toastState.active < MAX_VISIBLE_TOASTS and #toastState.queue > 0 do
		local nextItem = table.remove(toastState.queue, 1)
		ShowToastItem(nextItem)
	end
end

--- Dismisses every toast on screen and drops the queued ones, so the next Notify is shown at once (the QA capture of a
--- toast frames its own toast, not an older one that still stands on screen).
function Kit.ClearToasts()
	for i = #toastState.queue, 1, -1 do
		toastState.queue[i] = nil
	end
	local shown = {}
	for i = 1, #toastState.active do
		shown[i] = toastState.active[i]
	end
	for i = 1, #shown do
		DismissToast(shown[i])
	end
end

--- The first toast currently on screen (the QA capture frames the toast alone), or nil when none is shown.
---@return Frame|nil
function Kit.GetVisibleToastFrame()
	for i = 1, #toastState.active do
		local toast = toastState.active[i]
		if toast and (not toast.IsShown or toast:IsShown()) then
			return toast
		end
	end
	return nil
end

---@param message string
---@param kind string|nil
---@param duration number|nil
---@param opts table|nil optional: onShown(toast) runs once the toast is on screen (it may animate its parts)
function Kit.Notify(message, kind, duration, opts)
	local text = tostring(message or "")
	if text == "" then
		return
	end
	local normKind = (type(kind) == "string" and TOAST_KINDS[kind:lower()]) and kind:lower() or "info"
	local dur = (type(duration) == "number" and duration > 0) and duration or DEFAULT_TOAST_DURATION

	if Agio.db and Agio.db.uiToastsEnabled == false then
		Agio.Log("debug", "kit", "notify.suppressed", "Toast suppressed", { kind = normKind, reason = "uiToastsEnabled=false" })
		return
	end

	local kindCfgKey = TOAST_KINDS[normKind] and TOAST_KINDS[normKind].cfgKey
	if kindCfgKey and Agio.db and Agio.db[kindCfgKey] == false then
		Agio.Log("debug", "kit", "notify.suppressed_kind", "Toast suppressed for its kind", { kind = normKind, cfgKey = kindCfgKey })
		return
	end

	-- The text itself is not logged: it is a player-facing text (the key it came from is not passed here).
	Agio.Log("debug", "kit", "notify", "Toast queued", { kind = normKind, duration = dur })

	if not _G.CreateFrame or not _G.UIParent then
		return
	end

	toastState.queue[#toastState.queue + 1] = {
		message = text,
		kind = normKind,
		duration = dur,
		onShown = type(opts) == "table" and type(opts.onShown) == "function" and opts.onShown or nil,
	}
	ProcessToastQueue()
end

---@class AgioKitButton: AgioThemeButton
---@field _label FontString the label of a wait button
---@field _defaultLabel string|nil the label a button returns to when its wait ends
---@field _twWait table|nil the state of the "..." animation (StartButtonWait)

-- ============================================================================
-- 4. Item tooltips (one delegate for every window) & pending-button dots
-- ============================================================================

local function IsSecretValue(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val)
end

--- Shows the normal Blizzard item tooltip for an item descriptor. Every Agio window uses
--- this helper, so TooltipDataProcessor (Agio_Tooltips) decorates the tooltip with exactly
--- the lines enabled in Configuración -> Tooltips; no window builds its own price lines.
--- Accepts { link, itemLink, itemID, id, bag, slot }. Bag items prefer SetBagItem (full item
--- context) and fall back to the link, then to SetItemByID / "item:<id>" while uncached.
---@param owner Frame
---@param item table|nil
---@return boolean shown
function Kit.ShowItemTooltip(owner, item)
	local tip = _G.GameTooltip
	if not owner or type(item) ~= "table" or not tip or type(tip.SetOwner) ~= "function" then
		return false
	end
	tip:SetOwner(owner, "ANCHOR_RIGHT")

	local bag = (not IsSecretValue(item.bag)) and tonumber(item.bag) or nil
	local slot = (not IsSecretValue(item.slot)) and tonumber(item.slot) or nil
	if bag and slot and type(tip.SetBagItem) == "function" then
		local okBag = Agio.SafeCall("kit", "tooltip.bagItem", tip.SetBagItem, tip, bag, slot)
		if okBag then
			tip:Show()
			return true
		end
	end

	local rawLink = (not IsSecretValue(item.link)) and item.link or nil
	if not rawLink and not IsSecretValue(item.itemLink) then
		rawLink = item.itemLink
	end
	local link = (type(rawLink) == "string" and rawLink ~= "") and rawLink or nil
	if link and type(tip.SetHyperlink) == "function" then
		local okLink = Agio.SafeCall("kit", "tooltip.hyperlink", tip.SetHyperlink, tip, link)
		if okLink then
			tip:Show()
			return true
		end
	end

	local rawId = (not IsSecretValue(item.itemID)) and item.itemID or nil
	if not rawId and not IsSecretValue(item.id) then
		rawId = item.id
	end
	if not rawId and type(item.itemKey) == "table" and not IsSecretValue(item.itemKey.itemID) then
		rawId = item.itemKey.itemID
	end
	local id = tonumber(rawId)
	if id and id > 0 then
		local okId
		if type(tip.SetItemByID) == "function" then
			okId = Agio.SafeCall("kit", "tooltip.itemID", tip.SetItemByID, tip, id)
		elseif type(tip.SetHyperlink) == "function" then
			okId = Agio.SafeCall("kit", "tooltip.itemLink", tip.SetHyperlink, tip, "item:" .. tostring(id))
		end
		if okId then
			tip:Show()
			return true
		end
	end
	return false
end

function Kit.HideItemTooltip()
	if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
		_G.GameTooltip:Hide()
	end
end

-- ---------------------------------------------------------------------------
-- Grid column tooltips. The header of a grid column shows its full name and what it means ("<name>: <meaning>"). Every
-- grid header (the Auction House offers, the accounting table, the profit advisor, the arbitrage list and the configuration
-- preview) uses these two helpers, so the text and the look are the same in every window.
-- ---------------------------------------------------------------------------

--- The text of a column tooltip: "<name>: <meaning>", or the name alone when the meaning is empty; nil without a name.
---@param name string|nil
---@param meaning string|nil
---@return string|nil
function Kit.ColumnTipText(name, meaning)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	if type(meaning) ~= "string" or meaning == "" then
		return name
	end
	return name .. ": " .. meaning
end

local function HideColumnTip()
	if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
		_G.GameTooltip:Hide()
	end
end

--- Shows the column tooltip while the mouse is over a grid header. `textFn()` is read on every hover (a language change
--- needs no rewire) and returns the text, or nil for no tooltip. The frame's own scripts stay (HookScript), so the hover
--- paint of a header keeps working. Returns false when the frame cannot take a hook.
---@param frame Frame
---@param textFn fun(): string|nil
---@return boolean installed
function Kit.InstallColumnTip(frame, textFn)
	if not frame or type(frame.HookScript) ~= "function" or type(textFn) ~= "function" then
		return false
	end
	if type(frame.EnableMouse) == "function" then
		frame:EnableMouse(true)
	end
	frame:HookScript("OnEnter", function(self)
		local text = textFn()
		local tip = _G.GameTooltip
		if type(text) ~= "string" or text == "" or not tip or type(tip.SetOwner) ~= "function" then
			return
		end
		tip:SetOwner(self, "ANCHOR_TOP")
		tip:SetText(text, 1, 1, 1, 1, true)
		tip:Show()
	end)
	frame:HookScript("OnLeave", HideColumnTip)
	frame:HookScript("OnHide", HideColumnTip)
	return true
end

-- ---------------------------------------------------------------------------
-- Unified compact message modal with a real severity (info, warn, error).
-- Every module shows its warnings, errors and confirmations through this one component, as the prototype's confirm: the
-- "A" title bar, the title (the severity's default when none is given), the body (one or two short lines,
-- Kit.CompactModalBody) and the buttons. No severity badge is drawn; the severity goes to Agio.Log with the message.
-- ---------------------------------------------------------------------------
local MODAL_WIDTH = 440
local MODAL_MAX_CHARS = 160

local MODAL_SEVERITIES = {
	info = { title = "sev_info_title" },
	warn = { title = "sev_warn_title" },
	error = { title = "sev_error_title" },
}

local modalFrame = nil
local modalActiveOpts = nil

--- The message modal frame while it is shown (the QA capture frames the modal alone), or nil.
---@return Frame|nil
function Kit.GetModalFrame()
	if modalFrame and (not modalFrame.IsShown or modalFrame:IsShown()) then
		return modalFrame
	end
	return nil
end

-- Visible text of a WoW rich string: colour codes, item links (keeping the label), textures and the
-- plain colour reset are removed before measuring or cutting. A modal never shows raw escapes.
---@param text any
---@return string
function Kit.StripRichText(text)
	local s = tostring(text or "")
	s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
	s = s:gsub("|H.-|h(.-)|h", "%1")
	s = s:gsub("|T.-|t", "")
	s = s:gsub("|r", "")
	return s
end

--- Visible characters of a UTF-8 string: every byte that is not a continuation byte (0x80-0xBF) starts one.
---@param s string
---@return number
local function Utf8Length(s)
	local _, continuation = s:gsub("[\128-\191]", "")
	return #s - continuation
end

--- Byte offset that ends the first `count` UTF-8 characters of `s` (never inside a multi-byte sequence).
---@param s string
---@param count number
---@return number
local function Utf8ByteOffset(s, count)
	local chars = 0
	for i = 1, #s do
		local b = s:byte(i)
		if b < 0x80 or b >= 0xC0 then
			chars = chars + 1
			if chars > count then
				return i - 1
			end
		end
	end
	return #s
end

--- Collapses whitespace and trims a message to a compact modal line (max 160 visible UTF-8 characters by default).
--- Rich text is stripped first and multi-byte UTF-8 sequences are never cut in half.
--- The complete text is always available in Agio.Log; the modal never shows a wall of text.
---@param text any
---@param limit number|nil
---@return string
function Kit.CompactMessage(text, limit)
	local s = Kit.StripRichText(text):gsub("%s+", " ")
	s = s:gsub("^%s+", ""):gsub("%s+$", "")
	local maxChars = math.max(24, math.floor(tonumber(limit) or MODAL_MAX_CHARS))
	if Utf8Length(s) > maxChars then
		local cut = s:sub(1, Utf8ByteOffset(s, maxChars))
		local head = cut:match("^(.*)%s%S*$")
		if head and Utf8Length(head) >= math.floor(maxChars * 0.5) then
			cut = head
		end
		cut = cut:gsub("[%s,;:%.%-]+$", "")
		s = cut .. "…"
	end
	return s
end

--- Compacts a modal body line by line: each line keeps its own cap (the first line is the guard or message text, a
--- following line such as the estimate of a purchase has its own limit). Empty lines are dropped.
---@param text any
---@return string
function Kit.CompactModalBody(text)
	local lines = {}
	for line in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
		local compact = Kit.CompactMessage(line)
		if compact ~= "" then
			lines[#lines + 1] = compact
		end
	end
	return table.concat(lines, "\n")
end

---@param severity string|nil
---@return table spec the severity's look (label, title, colours)
---@return string key the severity name in lower case
function Kit.GetModalSeverity(severity)
	local key = type(severity) == "string" and severity:lower() or "info"
	return MODAL_SEVERITIES[key] or MODAL_SEVERITIES.info, key
end

--- Sets the frame height from the measured body: the body plus the allowance for the title, the buttons and the
--- margins, never below 150. No fixed maximum, so the text never overflows at any uiFontOffset.
local MODAL_MIN_HEIGHT = 150
local MODAL_HEIGHT_ALLOWANCE = 108
local function MeasureModal(f)
	local textH = (f._body.GetStringHeight and f._body:GetStringHeight()) or 28
	f:SetHeight(math.max(MODAL_MIN_HEIGHT, math.ceil(textH) + MODAL_HEIGHT_ALLOWANCE))
end

---@class AgioKitMessageModal: Frame
---@field titleBar Frame
---@field _content Frame
---@field _close Button
---@field _title FontString
---@field _body FontString
---@field _ok AgioThemeButton
---@field _cancel AgioThemeButton

local function BuildModal()
	if modalFrame or not _G.CreateFrame then
		return modalFrame
	end
	local Theme = Agio.Theme
	if not Theme then
		return nil
	end
	local f = _G.CreateFrame("Frame", "AgioMessageModal", _G.UIParent) --[[@as AgioKitMessageModal]]
	if not f then
		return nil
	end
	f:SetSize(MODAL_WIDTH, 158)
	f:SetPoint("CENTER", 0, 40)
	f:SetFrameStrata("DIALOG")
	f:EnableMouse(true)

	if f.GetName and f:GetName() and _G.UISpecialFrames then table.insert(_G.UISpecialFrames, f:GetName()) end

	-- The modal is a window: its title bar holds the badge, the title and the close, placed by the skin as on every window
	-- (Agio.Theme.TitleBar.Place), and the skin raises it above its frame art. The body and the buttons live on a content
	-- frame above the window's fill; text drawn on the frame itself sits under the skin's parts (the title hidden by the
	-- metal band, the body dimmed by the fill).
	local bar = _G.CreateFrame("Frame", nil, f)
	bar:SetHeight(Agio.Theme.TitleBar.Height())
	bar:SetPoint("TOPLEFT", 1, -1)
	bar:SetPoint("TOPRIGHT", -1, -1)
	f.titleBar = bar

	local content = _G.CreateFrame("Frame", nil, f)
	content:SetAllPoints(f)
	content:SetFrameLevel(f:GetFrameLevel() + 2)
	f._content = content

	-- The close of the window: closing is a cancel, as Escape (the OnHide hook below runs onCancel with "hidden").
	local closeBtn = Agio.Theme.Button.CreateClose(bar, function()
		f:Hide()
	end)
	f._close = closeBtn

	local title = Agio.Theme.Text.Create(bar, "bar_title", Agio.Theme.TitleBar.Value("title_size", 12))
	title:SetWordWrap(false)
	Agio.Theme.TitleBar.Place(f, bar, title, closeBtn, { titleInset = 10, closeInset = 4 })
	f._title = title

	local body = Theme.CreateText(content, "text", 11)
	body:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 13, -10)
	body:SetPoint("RIGHT", content, "RIGHT", -14, 0)
	body:SetJustifyH("LEFT")
	body:SetWordWrap(true)
	f._body = body

	local okBtn = Theme.Button.Create(content, { text = KitText("modal_ok"), width = 100, height = 22, variant = "primary" })
	okBtn:SetPoint("BOTTOMRIGHT", -12, 10)
	f._ok = okBtn

	local cancelBtn = Theme.Button.Create(content, {
		text = KitText("modal_cancel"),
		width = 88,
		height = 22,
		onClick = function() f:Hide() end,
	})
	cancelBtn:SetPoint("RIGHT", okBtn, "LEFT", -6, 0)
	cancelBtn:Hide()
	f._cancel = cancelBtn
	Theme.Paint(f, "popup", { kind = "modal" })

	-- Closed without an answer (Escape through UISpecialFrames, or the client hiding the frame): the same as Cancelar. The
	-- answers clear the active record before they hide the frame, so only a hide that is not an answer reaches this hook.
	f:HookScript("OnHide", function()
		local opts = modalActiveOpts
		if not opts then
			return
		end
		modalActiveOpts = nil
		if type(opts.onCancel) == "function" then
			Agio.SafeCall("kit", "modal.hidden", opts.onCancel, "hidden")
		end
	end)
	f:Hide()
	modalFrame = f
	-- A font change while the modal is open re-lays it out (the body grows or shrinks with uiFontOffset).
	if type(Theme.OnFontsChanged) == "function" then
		Theme.OnFontsChanged(function()
			if f:IsShown() then
				MeasureModal(f)
			end
		end)
	end
	-- A theme change re-places its title bar with the variation's height and measures it again. The modal answers what the
	-- player asked for (a confirmation, a refusal), so it is not one of the windows a combat start keeps closed.
	Agio.Theme.Windows.Register("message_modal", {
		frame = f,
		combat = true,
		relayout = function()
			bar:SetHeight(Agio.Theme.TitleBar.Height())
			Agio.Theme.TitleBar.Place(f, bar, title, closeBtn, { titleInset = 10, closeInset = 4 })
			MeasureModal(f)
		end,
	})
	return f
end

-- Texts of the refusals (Kit.ShowRefusal). Every refused or failed auction request is shown with one of these,
-- as a toast (Kit.ShowRefusal), or in the modal of Kit.ShowRefusalModal.
if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ahnotice", {
		title = { es = "No se pudo completar", en = "Could not complete" },
		title_input = { es = "Cantidad", en = "Quantity" },
		ok = { es = "Aceptar", en = "OK" },
		throttled = {
			es = "La casa de subastas está ocupada con otra petición. Vuelve a intentarlo cuando termine.",
			en = "The auction house is busy with another request. Try again when it finishes.",
		},
		busy = {
			es = "Hay una compra o publicación en curso. Espera a que termine.",
			en = "A purchase or posting is still in progress. Wait for it to finish.",
		},
		busy_op = {
			es = "Hay una operación en curso (%s). Espera a que termine.",
			en = "An operation is still in progress (%s). Wait for it to finish.",
		},
		busy_kind_bid = { es = "compra", en = "purchase" },
		busy_kind_commodity = { es = "compra", en = "purchase" },
		busy_kind_post = { es = "publicación", en = "posting" },
		busy_kind_cancel = { es = "cancelación", en = "cancellation" },
		call_failed = {
			es = "La subasta no aceptó la petición. Espera un momento y vuelve a intentarlo.",
			en = "The auction house did not accept the request. Wait a moment and try again.",
		},
		aborted = {
			es = "La compra se canceló: la subasta cambió o ya no tiene compra directa.",
			en = "The purchase was cancelled: the auction changed or no longer has a buyout.",
		},
		unconfirmed = {
			es = "El servidor no confirmó la compra. No se sabe si se realizó: revisa la subasta antes de volver a comprar.",
			en = "The server did not confirm the purchase. It is unknown whether it went through: check the auction before buying again.",
		},
		game_error = {
			es = "La subasta rechazó la compra. Revisa la lista y vuelve a intentarlo.",
			en = "The auction house refused the purchase. Check the list and try again.",
		},
		failed = {
			es = "La compra falló.",
			en = "The purchase failed.",
		},
		dropped = {
			es = "WoW descartó la compra: la casa de subastas está saturada. Vuelve a intentarlo.",
			en = "WoW dropped the purchase: the auction house is busy. Try again.",
		},
		buy_not_enough_gold = {
			es = "No tienes suficiente oro",
			en = "You do not have enough gold",
		},
		buy_not_enough_gold_amounts = {
			es = "No tienes suficiente oro: cuesta %s y tienes %s.",
			en = "You do not have enough gold: it costs %s and you have %s.",
		},
		buy_blocked = {
			es = "El juego bloqueó la compra; no se compró nada.",
			en = "The game blocked the purchase; nothing was bought.",
		},
		price_changed = {
			es = "El precio cambió.",
			en = "The price changed.",
		},
		quantity_changed = {
			es = "La cantidad disponible cambió antes de confirmar. Pulsa R para actualizarla.",
			en = "The available quantity changed before confirmation. Press R to refresh.",
		},
		unavailable = {
			es = "La oferta ya no está disponible.",
			en = "The offer is no longer available.",
		},
		api_missing = {
			es = "Esta acción no está disponible en esta versión del cliente.",
			en = "This action is not available in this client version.",
		},
		browsing = {
			es = "Modo consulta: abre la Casa de Subastas para comprar, publicar o cancelar.",
			en = "Browse mode: open the Auction House to buy, post, or cancel.",
		},
		index_desync = {
			es = "La lista de la subasta cambió durante la compra. Pulsa R para actualizarla y vuelve a comprar.",
			en = "The auction list changed during the purchase. Press R to refresh it and buy again.",
		},
		no_quote = {
			es = "La cotización aún no está lista; vuelve a intentarlo.",
			en = "The quote is not ready yet. Try again.",
		},
		ah_unavailable = {
			es = "La casa de subastas no está abierta.",
			en = "The auction house is not open.",
		},
		no_item_ids = {
			es = "No hay materiales con ID de objeto para buscar.",
			en = "No materials with an item ID to search.",
		},
		post_rejected = {
			es = "No se pudo publicar %s: la subasta no aceptó la publicación. Espera un momento y vuelve a intentarlo.",
			en = "Could not post %s: the auction house did not accept it. Wait a moment and try again.",
		},
		post_unconfirmed = {
			es = "No se recibió confirmación al publicar %s, pero puede que sí se haya publicado. Revisa tus subastas antes de volver a intentarlo.",
			en = "No confirmation was received when posting %s, but it may have been posted. Check your auctions before trying again.",
		},
		post_error = {
			es = "La subasta rechazó la publicación. Revisa tus subastas antes de volver a publicar.",
			en = "The auction house rejected the posting. Check your auctions before posting again.",
		},
		post_slot_changed = {
			es = "El objeto ya no está en esa posición de la bolsa; vuelve a seleccionarlo.",
			en = "The item is no longer in that bag slot; select it again.",
		},
		post_fewer_units = {
			es = "Ya no quedan suficientes unidades en la bolsa para publicar esa cantidad; vuelve a intentarlo.",
			en = "There are no longer enough units in your bags to post that quantity; try again.",
		},
		item_gone = {
			es = "%s ya no está en las bolsas; no se publicó.",
			en = "%s is no longer in your bags; nothing was posted.",
		},
		cancel_failed = {
			es = "No se pudo cancelar la subasta. Espera un momento y vuelve a intentarlo.",
			en = "The auction could not be cancelled. Wait a moment and try again.",
		},
		offer_gone = {
			es = "La oferta ya no está disponible.",
			en = "The offer is no longer available.",
		},
		sniper_stopped_busy = {
			es = "Se detuvo la búsqueda del Sniper: hay una compra o publicación en curso.",
			en = "The Sniper search stopped: a purchase or posting is in progress.",
		},
		sniper_stopped_throttled = {
			es = "Se detuvo la búsqueda del Sniper: la casa de subastas está ocupada. Vuelve a iniciarlo cuando termine.",
			en = "The Sniper search stopped: the auction house is busy. Start it again when it finishes.",
		},
		qty_required = {
			es = "Indica la cantidad que quieres comprar.",
			en = "Enter a quantity to buy.",
		},
		qty_zero = {
			es = "Con 0 no se compra nada. Escribe una cantidad mayor que 0.",
			en = "With 0 nothing is bought. Type a quantity greater than 0.",
		},
		no_offers = {
			es = "No hay ofertas disponibles para esa cantidad.",
			en = "No offers are available for that quantity.",
		},
		qty_not_aligned = {
			es = "Esa cantidad no coincide con los lotes disponibles (algunos se venden completos). Prueba con otra cantidad.",
			en = "That quantity does not match the available lots (some are sold as whole stacks). Try another quantity.",
		},
	})
end

-- Severity of each refusal or failure key: `error` only for a real fault (the addon's call failed, or the outcome of a
-- request is unknown). A purchase the market refused or outdated (the offer was taken or its price moved) is `warn`,
-- like every other refusal. Any other key is `warn`.
local REFUSAL_SEVERITY = {
	call_failed = "error", unconfirmed = "error", buy_blocked = "error",
	post_rejected = "error", post_unconfirmed = "error", post_error = "error", cancel_failed = "error",
}

local BUSY_KIND_KEYS = {
	bid = "busy_kind_bid",
	commodity = "busy_kind_commodity",
	post = "busy_kind_post",
	cancel = "busy_kind_cancel",
}

local INPUT_MODAL_KEYS = {
	qty_required = true,
	qty_zero = true,
}

--- A refused or failed auction request, shown to the player as one toast (Kit.Notify) with its severity. It is never a
--- modal and nothing is retried.
---@param key string a key of the `ahnotice` namespace (for example "throttled" or "unconfirmed")
---@param ... any optional format arguments (e.g. item name, formatted gold amounts, or busy operation kind)
function Kit.ShowRefusal(key, ...)
	local strings = Agio.Strings
	local arg = ...
	local message
	if not strings then
		message = tostring(key)
	elseif key == "buy_not_enough_gold" and select("#", ...) >= 2 and arg ~= nil and select(2, ...) ~= nil then
		message = strings.T("ahnotice", "buy_not_enough_gold_amounts", ...)
	elseif key == "busy" and type(arg) == "string" and arg ~= "" then
		local opKey = BUSY_KIND_KEYS[arg]
		local opName = opKey and strings.T("ahnotice", opKey) or arg
		message = strings.T("ahnotice", "busy_op", opName)
	else
		message = strings.T("ahnotice", key, arg or "")
	end
	local severity = REFUSAL_SEVERITY[key] or "warn"
	Agio.Log(severity, "ui.kit", "refusal.shown", "Auction request refusal shown as a toast", { key = key })
	Kit.Notify(message, severity)
end

--- The modal form of a refusal text: only the four modal kinds of the auction house use it (the Ask Mode quantity
--- modals qty_required, qty_zero and no_offers). One OK button.
---@param key string a key of the `ahnotice` namespace
---@param arg string|nil fills a %s of the text
---@return Frame|nil
function Kit.ShowRefusalModal(key, arg)
	local strings = Agio.Strings
	local titleKey = INPUT_MODAL_KEYS[key] and "title_input" or "title"
	local title = strings and strings.T("ahnotice", titleKey) or ""
	local message = strings and strings.T("ahnotice", key, arg or "") or tostring(key)
	Agio.Log("warn", "ui.kit", "refusal.modal", "Auction request refusal shown in a modal", { key = key })
	return Kit.ShowModal({
		severity = "warn",
		title = title,
		message = message,
		confirmText = strings and strings.T("ahnotice", "ok") or "",
	})
end

--- Shows the unified message modal. Closing it without an answer (Escape, the frame hidden by the client) is a cancel:
--- onCancel runs with the reason ("hidden"), as Cancelar runs it with "cancelled", Kit.CloseModal with "closed" and a
--- modal replaced by another with "replaced".
---@param opts table { severity, message, title, confirmText, cancelText, onConfirm, onCancel(reason: string) }
---@return Frame|nil
function Kit.ShowModal(opts)
	if type(opts) ~= "table" then
		return nil
	end
	local f = BuildModal()
	if not f then
		-- Fail-closed: without a modal there is no explicit confirmation. Log and do nothing; the
		-- caller must never auto-confirm a purchase because a frame could not be built.
		Agio.Log("error", "kit", "modal.unavailable", tostring(opts.message or ""), {
			severity = opts.severity,
			title = opts.title,
		})
		return nil
	end
	-- Replacing an open modal cancels the previous request explicitly (never silently loses it).
	if modalActiveOpts and f:IsShown() and modalActiveOpts ~= opts then
		local prev = modalActiveOpts
		modalActiveOpts = nil
		if type(prev.onCancel) == "function" then
			Agio.SafeCall("kit", "modal.cancelPrevious", prev.onCancel, "replaced")
		end
	end
	modalActiveOpts = opts
	local spec = Kit.GetModalSeverity(opts.severity)
	local message = Kit.CompactModalBody(opts.message)
	local title = tostring(opts.title or KitText(spec.title))
	f:SetWidth(MODAL_WIDTH)
	f._title:SetText(title)
	f._body:SetText(message)

	local hasCancel = type(opts.onCancel) == "function" or opts.cancelText ~= nil
	f._ok._label:SetText(tostring(opts.confirmText or KitText("modal_ok")))
	f._cancel:SetShown(hasCancel)
	if hasCancel then
		f._cancel._label:SetText(tostring(opts.cancelText or KitText("modal_cancel")))
	end
	-- An answer clears the active record before the frame hides, so the hide hook does not treat it as a dismissal.
	f._ok:SetScript("OnClick", function()
		if modalActiveOpts == opts then
			modalActiveOpts = nil
		end
		f:Hide()
		if type(opts.onConfirm) == "function" then
			opts.onConfirm()
		end
	end)
	f._cancel:SetScript("OnClick", function()
		if modalActiveOpts == opts then
			modalActiveOpts = nil
		end
		f:Hide()
		if type(opts.onCancel) == "function" then
			opts.onCancel("cancelled")
		end
	end)

	MeasureModal(f)
	if f.Raise then
		f:Raise()
	end
	f:Show()
	Agio.Log("debug", "kit", "modal.show", message, { severity = opts.severity or "info", title = title })
	return f
end

--- Closes the open modal only when it is the given opts table (the one Kit.ShowModal was called with): hides it and runs
--- its onCancel once. Any other modal, or none, is left alone.
---@param opts table
---@return boolean closed true when that modal was the open one
function Kit.CloseModal(opts)
	if type(opts) ~= "table" or modalActiveOpts ~= opts then
		return false
	end
	modalActiveOpts = nil
	if modalFrame then
		modalFrame:Hide()
	end
	if type(opts.onCancel) == "function" then
		Agio.SafeCall("kit", "modal.closed", opts.onCancel, "closed")
	end
	return true
end

--- Closes the message modal whatever owns it, as the QA tester does when it isolates a test from a modal left open by
--- the player or by an earlier state (reason is passed to the modal's onCancel). Returns true when a modal was open.
---@param reason string|nil
---@return boolean closed
function Kit.CloseOpenModal(reason)
	local opts = modalActiveOpts
	local shown = modalFrame ~= nil and (not modalFrame.IsShown or modalFrame:IsShown())
	if not opts and not shown then
		return false
	end
	modalActiveOpts = nil
	if modalFrame and modalFrame.Hide then
		modalFrame:Hide()
	end
	if opts and type(opts.onCancel) == "function" then
		Agio.SafeCall("kit", "modal.dismissed", opts.onCancel, reason or "closed")
	end
	return true
end

--- Shorthand: Kit.Alert("warn", "short text", { title = ... }).
---@param severity string
---@param message any
---@param opts table|nil
---@return Frame|nil
function Kit.Alert(severity, message, opts)
	local o = {}
	if type(opts) == "table" then
		for k, v in pairs(opts) do
			o[k] = v
		end
	end
	o.severity = severity
	o.message = message
	return Kit.ShowModal(o)
end

-- Waiting dots: one module-level OnUpdate for every buy/confirm button, a numeric accumulator
-- and a shared label table. No closure or table is created per frame.
local WAIT_DOTS = { ".", "..", "..." }
local WAIT_STEP_SEC = 0.35

local function WaitDotsOnUpdate(btn, elapsed)
	local st = btn._twWait
	if not st or not st.active then
		return
	end
	st.acc = st.acc + (elapsed or 0)
	if st.acc < WAIT_STEP_SEC then
		return
	end
	st.acc = 0
	st.step = (st.step % #WAIT_DOTS) + 1
	local label = btn._label
	if label and label.SetText then
		label:SetText(WAIT_DOTS[st.step])
	end
end

--- Animates "." -> ".." -> "..." on a buy/confirm button while the client or the server is
--- working. The static label is restored by Kit.StopButtonWait.
---@param btn Button|nil
function Kit.StartButtonWait(btn)
	---@cast btn AgioKitButton
	if not btn or type(btn.SetScript) ~= "function" then
		return
	end
	if btn._label and btn._label.SetText then
		btn._label:SetText(WAIT_DOTS[1])
	end
	local st = btn._twWait
	if not st then
		st = { acc = 0, step = 1, active = true }
		btn._twWait = st
	else
		st.acc = 0
		st.step = 1
		st.active = true
	end
	btn:SetScript("OnUpdate", WaitDotsOnUpdate)
end

--- Stops the dots and restores a plain label (the given one, or the button's _defaultLabel).
---@param btn Button|nil
---@param label string|nil
function Kit.StopButtonWait(btn, label)
	---@cast btn AgioKitButton
	if not btn then
		return
	end
	local st = btn._twWait
	if st then
		st.active = false
		st.acc = 0
	end
	if type(btn.SetScript) == "function" then
		btn:SetScript("OnUpdate", nil)
	end
	local text = label or btn._defaultLabel
	if text and btn._label and btn._label.SetText then
		btn._label:SetText(text)
	end
end

---@param btn Button|nil
---@return boolean
function Kit.IsButtonWaiting(btn)
	---@cast btn AgioKitButton
	local st = btn and btn._twWait
	return type(st) == "table" and st.active == true
end

-- Buttons whose label switches among a fixed set (a buy button: "Comprar" and, pending, "Confirmar"). Their width is the
-- widest of those labels plus the button padding, so a switch never resizes them. The width is pinned on the button
-- (Skin.Widgets keeps a pinned width on every label change) and measured again on every font change (scalable text rule).
local LABEL_FIT_PAD = 16 -- padding around a label, as Text.FitButton
local LABEL_FIT_SIZE = 11 -- role "text" size of a button label (Skin.Widgets BUTTON_TEXT_SIZE)
local labelFits = setmetatable({}, { __mode = "k" }) -- btn -> { labels = {...}, minW = number }
local labelFitsHooked = false
local labelMeasure = nil -- hidden FontString with the font of a button label, used only to measure

---@return table|nil
local function LabelMeasure()
	if labelMeasure then
		return labelMeasure
	end
	if not (Agio.Theme and Agio.Theme.Text and _G.CreateFrame) then
		return nil
	end
	local holder = _G.CreateFrame("Frame")
	labelMeasure = Agio.Theme.Text.Create(holder, "text", LABEL_FIT_SIZE)
	labelMeasure:SetAlpha(0) -- measures only, never drawn (as the quick list's measuring string)
	return labelMeasure
end

--- Drops the measuring font string, so the next measure is made by the client in place (offline tests swap the client).
function Kit.ResetLabelMeasureForTests()
	labelMeasure = nil
end

--- Width a button needs for its widest label (plus the padding), never below `minW`, at the current font offset. Without
--- a measure (a stub client) it is `minW`.
---@param labels string[]
---@param minW number|nil
---@param pad number|nil the padding around the label (the default button's one without it)
---@param role string|nil the font role of the label (the default button's one without it)
---@return number
function Kit.LabelsWidth(labels, minW, pad, role)
	local floor = minW or 0
	local fs = LabelMeasure()
	if not fs or type(labels) ~= "table" then
		return floor
	end
	if role then
		Agio.Theme.Text.Apply(fs, role, "text")
	else
		Agio.Theme.Text.Apply(fs, "text", LABEL_FIT_SIZE)
	end
	local widest = nil
	for i = 1, #labels do
		fs:SetText(tostring(labels[i] or ""))
		local w = Agio.Theme.Text.Measure(fs, nil)
		if type(w) == "number" and (widest == nil or w > widest) then
			widest = w
		end
	end
	if widest == nil then
		return floor
	end
	return math.max(floor, widest + (pad or LABEL_FIT_PAD))
end

---@param btn table
local function ApplyLabelFit(btn)
	local set = labelFits[btn]
	if not set then
		return
	end
	local w = Kit.LabelsWidth(set.labels, set.minW)
	btn._twPinnedWidth = w -- the button keeps this width on every label change
	btn:SetWidth(w)
end

--- Sizes a button to the widest of `labels` (never narrower than `minW`) and keeps that width while its label switches.
--- `labels` lists every text the button can show; the width then never depends on the one showing. Re-measured on every
--- font change.
---@param btn table  a button made by Theme.CreateButton / Theme.Button.Create
---@param labels string[]
---@param minW number|nil
function Kit.FitButtonToLabels(btn, labels, minW)
	if not btn or type(btn.SetWidth) ~= "function" then
		return
	end
	labelFits[btn] = { labels = labels, minW = minW or 0 }
	if not labelFitsHooked and Agio.Theme and Agio.Theme.Text and Agio.Theme.Text.OnFontsChanged then
		labelFitsHooked = true
		Agio.Theme.Text.OnFontsChanged(function()
			for b in pairs(labelFits) do
				ApplyLabelFit(b)
			end
		end)
	end
	ApplyLabelFit(btn)
end

-- ============================================================================
-- 5. CreateRoundCheck (16x16 centered circular checkbox)
-- ============================================================================

-- The circle is a generated white dot PNG tinted by Theme.Color: it needs no client mask texture, so it draws the same
-- in the game and in the viewer.
local function SetCircleTexture(tex)
	if tex and tex.SetTexture then
		tex:SetTexture(CIRCLE_DOT_TEX)
	end
end

---@param parent Frame
---@param opts table|nil { checked = boolean, enabled = boolean, size = number, onChange = fun(checked: boolean) }
---@return AgioKitCheck|nil
function Kit.CreateRoundCheck(parent, opts)
	if not parent or not _G.CreateFrame then
		return nil
	end
	local cfg = type(opts) == "table" and opts or {}
	local size = tonumber(cfg.size) or 16
	local innerSize = math.max(8, size - 2)
	local dotSize = math.max(6, math.floor(size * 0.5))

	---@class AgioKitCheck: Button
	---@field SetChecked fun(self: AgioKitCheck, checked: boolean)
	---@field GetChecked fun(self: AgioKitCheck): boolean
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(size, size)

	local ring = btn:CreateTexture(nil, "BACKGROUND")
	ring:SetSize(size, size)
	ring:SetPoint("CENTER", btn, "CENTER", 0, 0)
	SetCircleTexture(ring)

	local fill = btn:CreateTexture(nil, "BORDER")
	fill:SetSize(innerSize, innerSize)
	fill:SetPoint("CENTER", btn, "CENTER", 0, 0)
	SetCircleTexture(fill)

	local dot = btn:CreateTexture(nil, "ARTWORK")
	dot:SetSize(dotSize, dotSize)
	dot:SetPoint("CENTER", btn, "CENTER", 0, 0)
	SetCircleTexture(dot)

	local st = {
		checked = cfg.checked == true,
		enabled = cfg.enabled ~= false,
		hovered = false,
		pressed = false,
	}

	local function Render()
		local pal = GetPalette()
		local acc = pal.accent or { 0.863, 0.655, 0.498, 1 }
		local brd = pal.border or { 0.25, 0.25, 0.25, 1 }
		local ins = pal.inset or { 0.05, 0.05, 0.05, 0.9 }
		local alphaMul = st.enabled and 1.0 or 0.45

		if st.checked then
			Agio.Theme.Color(ring, "mark", acc[1], acc[2], acc[3], 0.95 * alphaMul)
			Agio.Theme.Color(fill, "fill", ins[1], ins[2], ins[3], 0.95 * alphaMul)
			Agio.Theme.Color(dot, "mark", acc[1], acc[2], acc[3], 1.0 * alphaMul)
			dot:Show()
		else
			if st.hovered and st.enabled then
				Agio.Theme.Color(ring, "mark", acc[1], acc[2], acc[3], 0.70)
			else
				Agio.Theme.Color(ring, "mark", brd[1], brd[2], brd[3], 0.95 * alphaMul)
			end
			Agio.Theme.Color(fill, "fill", ins[1], ins[2], ins[3], 0.92 * alphaMul)
			dot:Hide()
		end
	end
	-- The accent of the check is read at each paint: a palette change repaints it at once.
	Agio.Theme.OnChange(Render)

	local function Refresh()
		Render()
	end

	---@param checked boolean
	function btn:SetChecked(checked)
		st.checked = checked == true
		Refresh()
	end

	---@return boolean
	function btn:GetChecked()
		return st.checked == true
	end

	---@param enabled boolean
	function btn:SetEnabled(enabled)
		st.enabled = enabled ~= false
		if self.EnableMouse then
			self:EnableMouse(st.enabled)
		end
		Refresh()
	end

	btn:SetScript("OnEnter", function()
		st.hovered = true
		Refresh()
	end)
	btn:SetScript("OnLeave", function()
		st.hovered = false
		st.pressed = false
		Refresh()
	end)
	btn:SetScript("OnMouseDown", function()
		if not st.enabled then
			return
		end
		st.pressed = true
		Refresh()
	end)
	btn:SetScript("OnMouseUp", function()
		st.pressed = false
		Refresh()
	end)
	btn:SetScript("OnClick", function()
		if not st.enabled then
			return
		end
		st.pressed = false
		st.checked = not st.checked
		Refresh()
		if type(cfg.onChange) == "function" then
			Agio.SafeCall("kit", "roundCheck.onChange", cfg.onChange, st.checked)
		end
	end)

	Refresh()
	return btn
end
Agio.UI.CreateRoundCheck = Kit.CreateRoundCheck

--- A solid round dot of `size` px on `parent` (the round check's circle mask). The caller places it and tints it through
--- Agio.Theme.Color, so its colour is the skin's; the mask is the one of the round check.
---@param parent Frame
---@param size number side of the dot in px
---@param layer string|nil draw layer (default ARTWORK)
---@return Texture|nil
function Kit.CreateRoundDot(parent, size, layer)
	if not parent or not parent.CreateTexture then
		return nil
	end
	local dot = parent:CreateTexture(nil, layer or "ARTWORK")
	dot:SetSize(size, size)
	SetCircleTexture(dot)
	return dot
end

-- ============================================================================
-- 5b. CreateIgnoreButton (the eye with a slash: hide, remove, block or ignore)
-- ============================================================================

-- Every icon is registered once in UI/Theme/Icons.lua (a prototype glyph) and reused by name (`Agio.Kit.Icons.blocked`),
-- never by a literal path. "blocked" (the prototype's eyeoff glyph) is the single icon of every hide, remove,
-- block and ignore action; "person_blocked" is the same glyph, named for blocking or hiding people.
-- plus: expands a collapsed row; minus: collapses an expanded row; sort_arrow: points down (flip the texcoords for up).
Kit.Icons = Agio.Theme.Icons.Textures
local IGNORE_ICON_TEX = Kit.Icons.blocked
local IGNORE_REST_ALPHA = 0.45
local IGNORE_HOVER_GLOW = 0.6

---Icon-only button for the actions that hide, remove, block or ignore something. It has no frame and no background:
---the bundled icon fills the button, dimmed at rest and at full brightness on hover. The caller passes the translated
---tooltip text and sets the size from its row.
---@param parent Frame
---@param size number side of the square button, in pixels
---@param tooltip string translated text shown on hover
---@param onClick fun(self: Button)|nil
---@param opts table|nil { icon: string (texture path, default Kit.Icons.blocked; use another Kit.Icons entry for a specific glyph), iconName: string (a registry name of UI/Theme/Icons.lua, redrawn on every theme change; takes precedence over icon), iconSize: number (glyph side, default the button size: a smaller glyph keeps the click area), restAlpha: number (default 0.45), hoverAlpha: number (default 1), glow: number (extra white added on hover by an additive copy of the icon, default 0.6, 0 for none) }
---@return Button
function Kit.CreateIgnoreButton(parent, size, tooltip, onClick, opts)
	---@class AgioKitIconButton: Button
	---@field _tooltip string|nil the translated text of the hover tooltip
	---@field _restAlpha number the glyph alpha at rest
	---@field _hoverAlpha number the glyph alpha on hover
	---@field _glow number the extra white added on hover (0 for none)
	---@field _icon Texture the glyph
	---@field _glowTex Texture the additive copy of the glyph
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(size, size)
	btn:RegisterForClicks("LeftButtonUp")
	btn._tooltip = tooltip
	local cfg = type(opts) == "table" and opts or {}
	btn._restAlpha = tonumber(cfg.restAlpha) or IGNORE_REST_ALPHA
	btn._hoverAlpha = tonumber(cfg.hoverAlpha) or 1
	btn._glow = tonumber(cfg.glow) or IGNORE_HOVER_GLOW
	local iconSize = tonumber(cfg.iconSize) or size
	local iconTex = type(cfg.icon) == "string" and cfg.icon or IGNORE_ICON_TEX
	-- A registry icon follows the skin layer (Bind redraws it after every skin change); a path is drawn as it is.
	local iconName = type(cfg.iconName) == "string" and cfg.iconName or nil
	local function DrawGlyph(tex, opts)
		if iconName then
			Agio.Theme.Icons.Bind(tex, iconName, opts)
		else
			tex:SetTexture(iconTex)
		end
	end

	local icon = btn:CreateTexture(nil, "ARTWORK")
	icon:SetSize(iconSize, iconSize)
	icon:SetPoint("CENTER")
	DrawGlyph(icon, { tint = "text" })
	icon:SetAlpha(btn._restAlpha)
	btn._icon = icon

	-- An additive copy of the icon on top: on hover it adds white, so the glyph reads whiter than its plain white.
	local glow = btn:CreateTexture(nil, "OVERLAY")
	glow:SetSize(iconSize, iconSize)
	glow:SetPoint("CENTER")
	DrawGlyph(glow)
	glow:SetBlendMode("ADD")
	glow:Hide()
	btn._glowTex = glow

	btn:SetScript("OnEnter", function(self)
		self._icon:SetAlpha(self._hoverAlpha)
		if self._glow > 0 then
			self._glowTex:SetAlpha(self._glow)
			self._glowTex:Show()
		end
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" and type(self._tooltip) == "string" and self._tooltip ~= "" then
			tip:SetOwner(self, "ANCHOR_LEFT")
			tip:SetText(self._tooltip)
			tip:Show()
		end
	end)
	btn:SetScript("OnLeave", function(self)
		self._icon:SetAlpha(self._restAlpha)
		self._glowTex:Hide()
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)
	if onClick then
		btn:SetScript("OnClick", onClick)
	end
	return btn
end

-- ============================================================================
-- 6. CreateSlider (compact integer slider)
-- ============================================================================

---@class AgioKitSlider: Frame
---@field SetValue fun(self: AgioKitSlider, val: number, silent: boolean|nil)
---@field GetValue fun(self: AgioKitSlider): number
---@field SetRange fun(self: AgioKitSlider, minVal: number, maxVal: number, stepVal: number|nil)
---@field SetEnabled fun(self: AgioKitSlider, on: boolean)

---@param parent Frame
---@param opts table|nil { min, max, step, value, width, height, formatValue, onChange }
---@return AgioKitSlider|nil
function Kit.CreateSlider(parent, opts)
	if not parent or not _G.CreateFrame then
		return nil
	end
	local cfg = type(opts) == "table" and opts or {}
	local width = tonumber(cfg.width) or 180
	local height = tonumber(cfg.height) or 22

	local st = {
		min = tonumber(cfg.min) or 0,
		max = tonumber(cfg.max) or 4,
		step = math.max(1, math.floor(tonumber(cfg.step) or 1)),
		value = tonumber(cfg.value) or tonumber(cfg.min) or 0,
		dragging = false,
	}

	local function Snap(val)
		local n = tonumber(val) or st.min
		if n < st.min then n = st.min end
		if n > st.max then n = st.max end
		local steps = math.floor(((n - st.min) / st.step) + 0.5)
		local snapped = st.min + (steps * st.step)
		if snapped > st.max then snapped = st.max end
		if snapped < st.min then snapped = st.min end
		return snapped
	end
	st.value = Snap(st.value)

	local wrap = CreateFrame("Frame", nil, parent) --[[@as AgioKitSlider]]
	wrap:SetSize(width, height)

	local valLbl = CreateStyledText(wrap, "accent", 10)
	valLbl:SetPoint("RIGHT", wrap, "RIGHT", 0, 0)
	valLbl:SetWidth(42)
	valLbl:SetJustifyH("RIGHT")

	local track = CreateFrame("Button", nil, wrap)
	track:SetHeight(16)
	track:SetPoint("LEFT", wrap, "LEFT", 0, 0)
	track:SetPoint("RIGHT", valLbl, "LEFT", -8, 0)

	local trackBg = track:CreateTexture(nil, "BACKGROUND")
	trackBg:SetHeight(4)
	trackBg:SetPoint("LEFT", track, "LEFT", 0, 0)
	trackBg:SetPoint("RIGHT", track, "RIGHT", 0, 0)

	local trackFill = track:CreateTexture(nil, "ARTWORK")
	trackFill:SetHeight(4)
	trackFill:SetPoint("LEFT", trackBg, "LEFT", 0, 0)
	trackFill:SetWidth(1)

	local thumb = track:CreateTexture(nil, "OVERLAY")
	thumb:SetSize(12, 12)
	SetCircleTexture(thumb)

	local function FormatVal(v)
		if type(cfg.formatValue) == "function" then
			local ok, formatted = Agio.SafeCall("kit", "slider.formatValue", cfg.formatValue, v)
			if ok and formatted ~= nil then
				return tostring(formatted)
			end
		end
		return tostring(v)
	end

	local function Render()
		-- The fill and the round thumb take the accent; a disabled slider is grey (the prototype's range control).
		local key = st.enabled == false and "muted" or "acc"
		local tr, tg, tb = Agio.Theme.Get("muted")
		Agio.Theme.Color(trackBg, "fill", tr, tg, tb, 0.35)
		local fr, fg, fb = Agio.Theme.Get(key)
		Agio.Theme.Color(trackFill, "fill", fr, fg, fb, 1)
		Agio.Theme.Color(thumb, key)

		local span = math.max(1, st.max - st.min)
		local ratio = math.max(0, math.min(1, (st.value - st.min) / span))
		local tw = math.max(16, track:GetWidth() or (width - 50))
		local thumbX = math.floor(ratio * (tw - 12) + 0.5)

		trackFill:SetWidth(math.max(1, thumbX + 6))
		thumb:ClearAllPoints()
		thumb:SetPoint("LEFT", track, "LEFT", thumbX, 0)
		valLbl:SetText(FormatVal(st.value))
	end
	-- The accent of the fill and the thumb is read at each paint: a palette change repaints them at once.
	Agio.Theme.OnChange(Render)

	local function UpdateFromCursor()
		local scale = track:GetEffectiveScale()
		local left = track:GetLeft()
		local tw = track:GetWidth()
		if not scale or scale <= 0 or not left or not tw or tw <= 12 then
			return
		end
		local cx = select(1, _G.GetCursorPosition()) / scale
		local ratio = math.max(0, math.min(1, (cx - left - 6) / (tw - 12)))
		local nextVal = Snap(st.min + ratio * (st.max - st.min))
		if nextVal ~= st.value then
			st.value = nextVal
			Render()
			if type(cfg.onChange) == "function" then
				Agio.SafeCall("kit", "slider.onChange", cfg.onChange, st.value)
			end
		end
	end

	track:SetScript("OnMouseDown", function(_, mouseBtn)
		if mouseBtn ~= "LeftButton" or st.enabled == false then
			return
		end
		st.dragging = true
		UpdateFromCursor()
	end)
	track:SetScript("OnMouseUp", function()
		st.dragging = false
	end)
	track:SetScript("OnHide", function()
		st.dragging = false
	end)
	track:SetScript("OnUpdate", function()
		if not st.dragging then
			return
		end
		if _G.IsMouseButtonDown and not _G.IsMouseButtonDown("LeftButton") then
			st.dragging = false
			return
		end
		UpdateFromCursor()
	end)
	track:SetScript("OnSizeChanged", Render)

	---@param val number
	---@param silent boolean|nil
	function wrap:SetValue(val, silent)
		local nextVal = Snap(val)
		local changed = (nextVal ~= st.value)
		st.value = nextVal
		Render()
		if changed and not silent and type(cfg.onChange) == "function" then
			Agio.SafeCall("kit", "slider.onChange", cfg.onChange, st.value)
		end
	end

	---@return number
	function wrap:GetValue()
		return st.value
	end

	---@param minVal number
	---@param maxVal number
	---@param stepVal number|nil
	function wrap:SetRange(minVal, maxVal, stepVal)
		st.min = tonumber(minVal) or st.min
		st.max = tonumber(maxVal) or st.max
		if stepVal ~= nil then
			st.step = math.max(1, math.floor(tonumber(stepVal) or 1))
		end
		st.value = Snap(st.value)
		Render()
	end

	--- A disabled slider keeps its value but takes no mouse input and is drawn faded.
	---@param on boolean
	function wrap:SetEnabled(on)
		st.enabled = on ~= false
		track:EnableMouse(st.enabled)
		wrap:SetAlpha(st.enabled and 1 or 0.4)
		if not st.enabled then
			st.dragging = false
		end
		Render()
	end

	Render()
	return wrap
end
Agio.UI.CreateSlider = Kit.CreateSlider

-- ============================================================================
-- 7. CreateSegmented, CreateSlimScrollBar & CreateSlimScrollFrame
-- ============================================================================

--- Horizontal segmented control: one Theme button per option, auto-sized from GetStringWidth and
--- re-measured when the global text size changes. It adds no background or border of its own, so it
--- matches the mode switchers already used by the Buy and Sell views.
--- With `fill`, the control takes no width of its own: the caller anchors the holder (`frame`) and the shown
--- buttons share its width equally, each `height` high (the prototype's full-row segmented control).
--- An option can be hidden with SetOptionShown; the others take its room.
---@param parent Frame
---@param opts table { options = { { key = string, label = string }, ... }, height = number|nil,
---                    gap = number|nil, minButtonWidth = number|nil, padding = number|nil,
---                    activeKey = string|nil, onSelect = fun(key:string)|nil, fill = boolean|nil }
---@return table|nil control { frame, buttons, SetSelected, GetSelected, Layout, SetOptionShown, IsOptionShown }
function Kit.CreateSegmented(parent, opts)
	opts = type(opts) == "table" and opts or {}
	local options = type(opts.options) == "table" and opts.options or {}
	if not parent or #options == 0 then
		return nil
	end
	local Theme = Agio.Theme
	local height = tonumber(opts.height) or 20
	-- Prototype .sg: one bordered box with the options side by side; 11 px on each side of a label.
	local edge = 1
	local minW = tonumber(opts.minButtonWidth) or 0
	local pad = 2 * (tonumber(opts.padding) or 11)
	local fill = opts.fill == true
	local current = opts.activeKey or options[1].key

	local holder = CreateFrame("Frame", nil, parent)
	holder:SetHeight(height + 2 * edge)
	Theme.Paint(holder, "inset")

	local buttons = {}
	local control = { frame = holder, buttons = buttons, current = current }

	local function Measure(btn)
		local label = btn and btn._label
		if not label or type(label.GetStringWidth) ~= "function" then
			return 0
		end
		local ok, w = Agio.SafeCall("kit", "segmented.width", label.GetStringWidth, label)
		if ok then
			return tonumber(w) or 0
		end
		return 0
	end

	local function Layout()
		local shownEntries = {}
		for i = 1, #buttons do
			local entry = buttons[i]
			entry.button:SetShown(entry.shown)
			if entry.shown then
				shownEntries[#shownEntries + 1] = entry
			end
		end
		if fill then
			local total = holder:GetWidth() or 0
			local n = #shownEntries
			if total < 1 or n == 0 then
				return
			end
			local share = (total - 2 * edge) / n
			for i = 1, n do
				local btn = shownEntries[i].button
				btn:ClearAllPoints()
				btn:SetSize(share, height)
				btn:SetPoint("LEFT", holder, "LEFT", edge + (i - 1) * share, 0)
			end
			return
		end
		local x = edge
		for i = 1, #shownEntries do
			local entry = shownEntries[i]
			local w = math.max(minW, math.ceil(Measure(entry.button) + pad))
			entry.button:ClearAllPoints()
			entry.button:SetSize(w, height)
			entry.button:SetPoint("LEFT", holder, "LEFT", x, 0)
			x = x + w
		end
		holder:SetWidth(math.max(1, x + edge))
	end

	local function Paint()
		if not (Theme and Theme.SetButtonActive) then
			return
		end
		for i = 1, #buttons do
			Theme.SetButtonActive(buttons[i].button, buttons[i].key == current)
		end
	end

	function control:SetSelected(key, silent)
		if key == nil then return end
		current = key
		control.current = key
		Paint()
		if not silent and type(opts.onSelect) == "function" then
			opts.onSelect(key)
		end
	end

	--- Shows or hides one option; the shown options take the room of the hidden one.
	---@param key string
	---@param shown boolean
	function control:SetOptionShown(key, shown)
		for i = 1, #buttons do
			if buttons[i].key == key then
				buttons[i].shown = shown and true or false
			end
		end
		Layout()
	end

	---@param key string
	---@return boolean
	function control:IsOptionShown(key)
		for i = 1, #buttons do
			if buttons[i].key == key then
				return buttons[i].shown == true
			end
		end
		return false
	end

	control.Layout = Layout

	for i = 1, #options do
		local def = options[i]
		-- The "seg" role: the active option is filled with the accent and its label is dark, for every caller (prototype .sg).
		local btn = Theme.Button.Create(holder, { text = def.label or def.key or "", width = minW, height = height, role = "seg", variant = opts.small and "small" or nil })
		buttons[i] = { key = def.key, button = btn, shown = true }
		btn:SetScript("OnClick", function()
			control:SetSelected(def.key)
		end)
	end

	if fill then
		holder:SetScript("OnSizeChanged", function() Layout() end)
	end

	Paint()
	Layout()
	if Theme and Theme.OnFontsChanged then
		Theme.OnFontsChanged(Layout)
	end
	if Theme and Theme.OnChange then
		Theme.OnChange(function()
			Layout()
			Paint()
		end)
	end
	return control
end

-- Inline numeric input: the value reads as plain text, with no box. A thin underline shows on hover so the value looks
-- editable; a click edits it in place through an EditBox styled like the text. Enter or leaving the field commits,
-- Esc restores the last value. The width is measured from the text (GetStringWidth), so a long value such as
-- 1.000.000 is never cut off, and it is measured again on every change and on every change of the text size.
-- Modes: "integer" (a quantity, grouped with dots; 0 is blank so the placeholder shows), "percent" (0-100, shown as
-- "15%") and "gold" (a copper amount typed as three separate fields, gold, silver and copper, each followed by its
-- coin-coloured unit letter; an empty part shows "--", and silver and copper stay in 0-99).
local INLINE_MIN_WIDTH = 24
local INLINE_MAX_WIDTH = 320
local INLINE_PADDING = 4
local INLINE_LINE_ALPHA = 0.85
local INLINE_DISABLED_ALPHA = 0.5
-- A boxed field (the number mode) is the prototype's .fd: 30 px high, 10 px side padding, a 1 px border that turns accent
-- while it has the focus. The padding is the text inset; the other modes keep their underline.
local INLINE_BOX_H = 30
local INLINE_BOX_INSET = 10
local INLINE_PART_PLACEHOLDER = "--"
-- Gap between a gold part and its unit letter, and between a unit letter and the next part.
local GOLD_LETTER_GAP = 1
local GOLD_UNIT_GAP = 6
-- The parts of a gold amount, in reading order.
local GOLD_UNITS = { "gold", "silver", "copper" }

-- format: value -> the text shown; parse: typed text -> value, or nil when the text is not a value of the mode.
-- An empty text is 0 in every mode. live: the text is read and shown grouped on every keystroke (see Retype).
-- clamp (optional): the text while the player types or pastes -> the text to show, or nil to leave it as typed (a text
-- with letters reads as no value). defaultMax: the maximum when the window gives none (every number field has one).
local INLINE_MODES = {
	integer = {
		boxed = true,
		defaultMax = Agio.Money.MAX_COPPER,
		format = function(n) return n > 0 and Agio.Money.GroupThousands(n) or "" end,
		parse = function(text)
			local digits = text:gsub("[%s%.]", "")
			if digits == "" then
				return 0
			end
			return digits:match("^%d+$") and tonumber(digits) or nil
		end,
		clamp = function(text, maxValue)
			if text:find("[^%d%.%s]") then
				return nil
			end
			local digits = text:gsub("[%s%.]", "")
			local value = math.min(tonumber(digits) or 0, maxValue)
			return value > 0 and Agio.Money.GroupThousands(math.floor(value)) or ""
		end,
	},
	-- One part of a gold amount: the digits only, separators stripped and re-applied while typing.
	goldPart = {
		live = true,
		format = function(n) return n > 0 and Agio.Money.GroupThousands(n) or "" end,
		parse = function(text)
			return (Agio.Money.ReadTypedAmount(text))
		end,
	},
	percent = {
		defaultMax = 100,
		format = function(n) return string.format("%.0f%%", n) end,
		parse = function(text)
			local digits = text:gsub("[%s%%]", "")
			if digits == "" then
				return 0
			end
			return digits:match("^%d+$") and tonumber(digits) or nil
		end,
	},
}

-- One editable number: the EditBox shows the formatted value and types the mode's text. cfg holds the field options
-- (see Kit.CreateInlineNumber), plus min, max, minWidth, maxWidth, onNext (Enter moves on; without it Enter leaves the
-- field), onChange (live mode: called with the value on every keystroke that changes it) and onResize (called after
-- every re-layout, so a parent can follow the width).
---@param parent Frame
---@param cfg table
---@param mode table one of INLINE_MODES
---@return AgioKitInlineField input the field itself, with GetValue, SetValue, SetEnabled, SetPlaceholder, HasFocus, ClearFocus
local function BuildInlineField(parent, cfg, mode)
	local Theme = Agio.Theme
	local role = cfg.role or "text"
	local live = mode.live == true
	local size = cfg.size or 11
	local minValue = tonumber(cfg.min) or 0
	local maxValue = tonumber(cfg.max) or mode.defaultMax or Agio.Money.MAX_COPPER
	local minWidth = tonumber(cfg.minWidth) or INLINE_MIN_WIDTH
	local maxWidth = tonumber(cfg.maxWidth) or INLINE_MAX_WIDTH
	local placeholder = cfg.placeholder
	local current = 0
	-- The value last confirmed (SetValue or a commit): what Esc restores.
	local committed = 0
	local hovered = false
	local enabled = true

	---@class AgioKitInlineField: Frame
	---@field editBox EditBox the EditBox that takes the typing
	---@field hint FontString the placeholder text
	local input = CreateFrame("Frame", nil, parent)
	local boxed = mode.boxed == true
	local inset = boxed and INLINE_BOX_INSET or 0

	-- Invisible probe: the text as the client measures it. It is never shown.
	local probe = Theme.CreateText(input, role, size)
	probe:SetPoint("LEFT", input, "LEFT", inset, 0)
	probe:SetAlpha(0)

	local hint = Theme.CreateText(input, "dim", size)
	hint:SetPoint("LEFT", input, "LEFT", inset, 0)

	local edit = CreateFrame("EditBox", nil, input)
	edit:SetAllPoints(input)
	edit:SetAutoFocus(false)
	edit:SetTextInsets(inset, inset, 0, 0)
	Theme.Text.Apply(edit, role, size)
	-- The EditBox that takes the typing, and the placeholder text (the tests read both).
	input.editBox = edit
	input.hint = hint

	local line = input:CreateTexture(nil, "OVERLAY")
	line:SetHeight(1)
	line:SetPoint("BOTTOMLEFT", input, "BOTTOMLEFT", 0, 0)
	line:SetPoint("BOTTOMRIGHT", input, "BOTTOMRIGHT", 0, 0)
	line:Hide()

	local function PaintLine()
		Agio.Theme.Color(line, "acc", INLINE_LINE_ALPHA)
	end
	PaintLine()
	Theme.OnChange(PaintLine)

	-- The boxed field's frame: the field role, its border accent while the EditBox has the focus.
	local function PaintBox()
		if boxed then
			Theme.Paint(input, "field", { focus = edit:HasFocus() })
		end
	end
	PaintBox()

	local function Clamp(n)
		if n < minValue then
			n = minValue
		end
		if n > maxValue then
			n = maxValue
		end
		return n
	end

	-- The value as the text reads now, or nil when the text is not a value of the mode.
	local function Typed()
		local parsed = mode.parse(edit:GetText() or "")
		if parsed == nil then
			return nil
		end
		return Clamp(math.floor(parsed))
	end

	-- Width and height follow the measured text (the placeholder while the field is empty).
	local function Layout()
		local text = edit:GetText() or ""
		local blank = text == ""
		probe:SetText(blank and (placeholder or "") or text)
		hint:SetText(placeholder or "")
		hint:SetShown(blank and placeholder ~= nil)
		local measured = Theme.MeasureText(probe, nil)
		local width = measured and (measured + INLINE_PADDING + 2 * inset) or minWidth
		input:SetWidth(math.max(minWidth, math.min(maxWidth, width)))
		if boxed then
			input:SetHeight(INLINE_BOX_H)
		else
			local lineH = probe:GetStringHeight()
			input:SetHeight(math.max(18, (type(lineH) == "number" and math.ceil(lineH) or 0) + 4))
		end
		if type(cfg.onResize) == "function" then
			cfg.onResize()
		end
	end

	local function Render()
		edit:SetText(mode.format(current))
		Layout()
	end

	-- Live mode, on every keystroke the player types: the digits are read, the text is shown grouped at once and the
	-- caret keeps its digits. The value is reported when it changed.
	local function Retype()
		local text = edit:GetText() or ""
		local caret = edit:GetCursorPosition()
		caret = math.min(type(caret) == "number" and caret or #text, #text)
		local value, shown = Agio.Money.ReadTypedAmount(text, maxValue)
		if shown ~= text then
			edit:SetText(shown)
			edit:SetCursorPosition(Agio.Money.CaretAfterDigits(shown, Agio.Money.CountDigits(text:sub(caret + 1))))
		end
		local changed = value ~= current
		current = value
		Layout()
		if changed and type(cfg.onChange) == "function" then
			cfg.onChange(value)
		end
	end

	-- A user edit (a keystroke or a paste) is corrected at once for a mode with a clamp: the text is shown within the maximum,
	-- without leading zeros, and the caret keeps its digits. Nothing is committed here.
	local function Fit()
		if not mode.clamp then
			return
		end
		local text = edit:GetText() or ""
		local shown = mode.clamp(text, maxValue)
		if not shown or shown == text then
			return
		end
		local caret = edit:GetCursorPosition()
		caret = math.min(type(caret) == "number" and caret or #text, #text)
		edit:SetText(shown)
		edit:SetCursorPosition(Agio.Money.CaretAfterDigits(shown, Agio.Money.CountDigits(text:sub(caret + 1))))
	end

	local function Commit()
		local value = Typed()
		if value == nil then
			Render()
			return
		end
		local changed = value ~= current
		current = value
		committed = value
		Render()
		-- A live field reports every confirmed part, so its owner can compare the total with the last commit.
		if (changed or live) and type(cfg.onCommit) == "function" then
			cfg.onCommit(value)
		end
	end

	local function RefreshLine()
		line:SetShown(not boxed and enabled and (hovered or edit:HasFocus()))
		PaintBox()
	end

	edit:SetScript("OnEnter", function()
		hovered = true
		RefreshLine()
		if type(cfg.onEnter) == "function" then
			cfg.onEnter(input)
		end
	end)
	edit:SetScript("OnLeave", function()
		hovered = false
		RefreshLine()
		if type(cfg.onLeave) == "function" then
			cfg.onLeave(input)
		end
	end)
	edit:SetScript("OnTextChanged", function(_, userInput)
		if live and userInput then
			Retype()
		else
			if userInput then
				Fit()
			end
			Layout()
		end
	end)
	edit:SetScript("OnEditFocusGained", function(self)
		self:HighlightText()
		RefreshLine()
	end)
	edit:SetScript("OnEditFocusLost", function()
		Commit()
		RefreshLine()
	end)
	edit:SetScript("OnEnterPressed", function(self)
		Commit()
		if type(cfg.onNext) == "function" then
			cfg.onNext()
		else
			self:ClearFocus()
		end
	end)
	edit:SetScript("OnEscapePressed", function(self)
		-- A live field has typed values already in the total: Esc takes the total back to the last confirmed value.
		local changed = current ~= committed
		current = committed
		Render()
		if live and changed and type(cfg.onChange) == "function" then
			cfg.onChange(current)
		end
		self:ClearFocus()
	end)

	---@return number the value as typed (the committed value while the text is not a value of the mode)
	function input:GetValue()
		return Typed() or current
	end

	---@param value number|nil clamped to min and max; shown in the field, no commit
	function input:SetValue(value)
		current = Clamp(math.floor(tonumber(value) or 0))
		committed = current
		Render()
	end

	---@param max number|nil the new maximum (nil: the mode's default). A value above it is shown at the maximum at once, with
	---no notification, as SetValue does; the typed text is corrected on the next edit or commit.
	function input:SetMax(max)
		maxValue = tonumber(max) or mode.defaultMax or Agio.Money.MAX_COPPER
		local before = current
		current = Clamp(current)
		committed = Clamp(committed)
		if current ~= before then
			Render()
		end
	end

	---@param text string|nil shown while the field is empty
	function input:SetPlaceholder(text)
		placeholder = text
		Layout()
	end

	---@param on boolean
	function input:SetEnabled(on)
		enabled = on == true
		edit:EnableMouse(enabled)
		if not enabled then
			edit:ClearFocus()
		end
		input:SetAlpha(enabled and 1 or INLINE_DISABLED_ALPHA)
		RefreshLine()
	end

	function input:HasFocus()
		return edit:HasFocus()
	end

	function input:ClearFocus()
		edit:ClearFocus()
	end

	Theme.OnFontsChanged(Layout)
	input:SetValue(cfg.value)
	return input
end

-- A gold amount: three fields side by side, each followed by its coin-coloured unit letter ("12g 40s 05c" reads
-- "12 g 40 s 5 c"). Every part is live: its digits are grouped as they are typed, and the total is kept within the
-- copper limit and within the window's cap (SetMaxCopper). Enter and Tab move from gold to silver to copper; leaving
-- the last part leaves the amount. The amount empties itself (Reset) when its parent window hides.
-- opts.onChange(copper) runs on every keystroke that changes the total; opts.onCommit(copper) runs when a part is
-- confirmed or left and the total differs from the last commit.
-- Its API: GetValue, SetValue (copper, no notification), SetMaxCopper, Reset, SetEnabled, HasFocus and ClearFocus.
local function BuildGoldAmount(parent, opts)
	local Theme = Agio.Theme
	local Money = Agio.Money
	---@class AgioKitGoldAmount: Frame
	---@field parts table the three part fields (gold, silver, copper)
	---@field letters table the unit letter after each part
	local amount = CreateFrame("Frame", nil, parent)
	local fields = {} -- the three part fields, in GOLD_UNITS order
	local letters = {} -- the unit letter after each part, in GOLD_UNITS order
	local cap = nil -- the window's cap in copper; nil keeps the copper limit only
	local liveTotal = 0 -- the total last reported through onChange
	local committedTotal = 0 -- the total last reported through onCommit

	-- The total of the parts, clamped to the cap and the copper limit. When the clamp changes it, the parts are
	-- rewritten to show what the amount holds (the silver and copper of a clamped gold amount, for example).
	local function Settle()
		local total = Money.ClampCopper(Money.FromParts(fields[1]:GetValue(), fields[2]:GetValue(), fields[3]:GetValue()), cap)
		local g, s, c = Money.ToParts(total)
		local target = { g, s, c }
		for i, field in ipairs(fields) do
			if field:GetValue() ~= target[i] then
				field:SetValue(target[i])
			end
		end
		return total
	end

	-- A part changed by the player (every keystroke): the total is reported when it changed.
	local function PartChanged()
		local total = Settle()
		if total ~= liveTotal then
			liveTotal = total
			if type(opts.onChange) == "function" then
				opts.onChange(total)
			end
		end
	end

	-- A part confirmed or left: the total is reported when it differs from the last commit.
	local function PartCommitted()
		local total = Settle()
		if total ~= committedTotal then
			committedTotal = total
			if type(opts.onCommit) == "function" then
				opts.onCommit(total)
			end
		end
	end

	-- Enter and Tab go to the next part; the last part gives up the focus.
	local function Advance(index)
		local nextField = fields[index + 1]
		if nextField then
			nextField.editBox:SetFocus()
		else
			fields[index].editBox:ClearFocus()
		end
	end

	-- The parts are anchored to each other, so only the amount's own size is set here.
	local function Relayout()
		local width, height = 0, 0
		for i, field in ipairs(fields) do
			width = width + (field:GetWidth() or 0)
			height = math.max(height, field:GetHeight() or 0)
			if letters[i] then
				width = width + GOLD_LETTER_GAP + (Theme.MeasureText(letters[i], 0) or 0)
			end
			if i < #fields then
				width = width + GOLD_UNIT_GAP
			end
		end
		amount:SetWidth(width)
		amount:SetHeight(height)
	end

	for i, unit in ipairs(GOLD_UNITS) do
		local index = i
		local field = BuildInlineField(amount, {
			role = opts.role,
			size = opts.size,
			min = 0,
			max = unit == "gold" and Money.MAX_GOLD or Money.MAX_SUBUNIT,
			placeholder = INLINE_PART_PLACEHOLDER,
			onChange = PartChanged,
			onCommit = PartCommitted,
			onNext = function() Advance(index) end,
			onResize = Relayout,
		}, INLINE_MODES.goldPart)
		local letter = Theme.CreateText(amount, opts.role or "text", opts.size or 11)
		letter:SetText(Money.COLORS[unit] .. Money.LETTERS[unit] .. "|r")
		if i == 1 then
			field:SetPoint("LEFT", amount, "LEFT", 0, 0)
		else
			field:SetPoint("LEFT", letters[i - 1], "RIGHT", GOLD_UNIT_GAP, 0)
		end
		letter:SetPoint("LEFT", field, "RIGHT", GOLD_LETTER_GAP, 0)
		field.editBox:SetScript("OnTabPressed", function() Advance(index) end)
		fields[i] = field
		letters[i] = letter
	end
	Theme.OnFontsChanged(Relayout)
	Relayout()

	-- The three part fields (gold, silver, copper) and their unit letters: the tests read both.
	amount.parts = fields
	amount.letters = letters

	---@return number copper the amount as typed, clamped to the cap and the copper limit
	function amount:GetValue()
		return Settle()
	end

	---@param copper number|nil shown in the three parts, clamped to the cap and the copper limit, no notification
	function amount:SetValue(copper)
		local total = Money.ClampCopper(copper, cap)
		local g, s, c = Money.ToParts(total)
		fields[1]:SetValue(g)
		fields[2]:SetValue(s)
		fields[3]:SetValue(c)
		liveTotal = total
		committedTotal = total
	end

	---@param copper number|nil the most the amount may hold (the mail window passes what the character can send after the
	---postage); nil keeps only the copper limit. The total is clamped at once and onChange runs when it changed.
	function amount:SetMaxCopper(copper)
		cap = tonumber(copper)
		PartChanged()
	end

	-- Empties the amount: every part shows its placeholder and the value is 0. onChange runs when the value changed.
	function amount:Reset()
		local before = liveTotal
		amount:ClearFocus()
		amount:SetValue(0)
		if before ~= 0 and type(opts.onChange) == "function" then
			opts.onChange(0)
		end
	end

	---@param on boolean
	function amount:SetEnabled(on)
		for i, field in ipairs(fields) do
			field:SetEnabled(on)
			letters[i]:SetAlpha(on and 1 or INLINE_DISABLED_ALPHA)
		end
	end

	function amount:HasFocus()
		for _, field in ipairs(fields) do
			if field:HasFocus() then
				return true
			end
		end
		return false
	end

	function amount:ClearFocus()
		for _, field in ipairs(fields) do
			field:ClearFocus()
		end
	end

	-- The window that holds the amount empties it when it hides, so reopening shows empty parts. A hidden parent also
	-- hides its children, so the parent's own OnHide is the one signal.
	if parent and type(parent.HookScript) == "function" then
		parent:HookScript("OnHide", function() amount:Reset() end)
	end

	amount:SetValue(opts.value)
	return amount
end

---@param parent Frame
---@param opts table { mode = "gold"|"integer"|"percent", value = number|nil, min = number|nil, max = number|nil,
---                    placeholder = string|nil (not used by "gold"), role = string|nil, size = number|nil,
---                    minWidth = number|nil, maxWidth = number|nil, onCommit = fun(value: number)|nil,
---                    onEnter = fun(input: Frame)|nil, onLeave = fun(input: Frame)|nil }
--- "gold" takes value (copper), role, size, onChange (every keystroke that changes the total) and onCommit (a part
-- confirmed or left, when the total differs from the last commit); its methods also include SetMaxCopper and Reset.
---@return AgioKitInlineField|AgioKitGoldAmount|nil input the field (a gold amount in mode "gold"), with GetValue, SetValue, SetEnabled, HasFocus, ClearFocus
function Kit.CreateInlineNumber(parent, opts)
	opts = type(opts) == "table" and opts or {}
	local Theme = Agio.Theme
	if not (parent and Theme) then
		return nil
	end
	if opts.mode == "gold" then
		return BuildGoldAmount(parent, opts)
	end
	local mode = INLINE_MODES[opts.mode]
	if not mode then
		return nil
	end
	return BuildInlineField(parent, opts, mode)
end

---@param parent Frame
---@param opts table|nil { width = number, onScroll = fun(offset: number) }
---@return AgioSlimScrollBar|nil
function Kit.CreateSlimScrollBar(parent, opts)
	if not parent or not _G.CreateFrame then
		return nil
	end
	local cfg = type(opts) == "table" and opts or {}
	local barW = tonumber(cfg.width) or 5

	---@class AgioKitSlimScrollBar: AgioSlimScrollBar
	local track = CreateFrame("Frame", nil, parent)
	track:SetWidth(barW)

	local trackBg = track:CreateTexture(nil, "BACKGROUND")
	trackBg:SetAllPoints()
	Agio.Theme.Color(trackBg, "track", 1, 1, 1, 0.05)

	local thumb = CreateFrame("Button", nil, track)
	thumb:SetWidth(barW)
	thumb:SetHeight(24)
	local thumbTex = thumb:CreateTexture(nil, "ARTWORK")
	thumbTex:SetAllPoints()
	thumb:EnableMouse(true)
	-- The bar is a few px wide: the thumb grabs 4 px more on each side, so a press beside it still starts the drag.
	thumb:SetHitRectInsets(-4, -4, 0, 0)
	thumb:Hide()

	local st = {
		total = 0,
		visible = 0,
		maxOffset = 0,
		offset = 0,
		dragging = false,
		hovered = false,
		dragStartY = 0,
		dragStartOffset = 0,
	}

	local function Render()
		local pal = GetPalette()
		local acc = pal.accent or { 0.863, 0.655, 0.498, 1 }

		-- The slim scrollbar stays visible whenever the content overflows (not only while the pointer is over its column
		-- or while it is dragged), matching the prototype's always-visible vertical scrollbars.
		if st.maxOffset <= 0 then
			thumb:Hide()
			trackBg:Hide()
			return
		end

		trackBg:Show()
		Agio.Theme.Color(trackBg, "accent", 1, 1, 1, 0.08)
		local trackH = math.max(24, track:GetHeight() or st.visible or 100)
		local ratio = st.total > 0 and (st.visible / st.total) or 1
		local thumbH = math.max(20, math.min(trackH, math.floor(trackH * ratio)))
		local travel = math.max(1, trackH - thumbH)
		local pct = st.maxOffset > 0 and (st.offset / st.maxOffset) or 0
		local topY = -math.floor(pct * travel)

		local alpha = st.dragging and 0.95 or (st.hovered and 0.9 or 0.82)
		Agio.Theme.Color(thumbTex, "accent", acc[1], acc[2], acc[3], alpha)
		thumb:ClearAllPoints()
		thumb:SetHeight(thumbH)
		thumb:SetPoint("TOP", track, "TOP", 0, topY)
		-- Callers raise the track after it is built and a child does not follow: the thumb is put back above the track
		-- and whatever the track was raised over, so it gets the press.
		thumb:SetFrameLevel(track:GetFrameLevel() + 2)
		thumb:Show()
	end
	-- The accent of the thumb is read at each paint: a palette change repaints it at once.
	Agio.Theme.OnChange(Render)

	local function NotifyScroll()
		if type(cfg.onScroll) == "function" then
			Agio.SafeCall("kit", "slimScrollBar.onScroll", cfg.onScroll, st.offset)
		end
	end

	-- The release of the button ends the drag wherever it happens: the client's GLOBAL_MOUSE_UP is heard while a drag
	-- runs, besides the thumb's own OnMouseUp, which does not always arrive (a drag left running kept moving the list back
	-- to the cursor on every frame, so the mouse wheel seemed dead).
	-- It draws nothing and stays hidden: a hidden frame still receives its events.
	local upWatcher = CreateFrame("Frame", nil, track)
	upWatcher:Hide()

	local function StopDrag()
		if not st.dragging then
			return
		end
		st.dragging = false
		Agio.SafeCall("kit", "slimScrollBar.unwatchUp", upWatcher.UnregisterEvent, upWatcher, "GLOBAL_MOUSE_UP")
		Render()
	end

	upWatcher:SetScript("OnEvent", function(_, _, mouseBtn)
		if mouseBtn == nil or mouseBtn == "LeftButton" then
			StopDrag()
		end
	end)

	track:EnableMouse(true)
	track:SetScript("OnEnter", function()
		st.hovered = true
		Render()
	end)
	track:SetScript("OnLeave", function()
		st.hovered = thumb:IsMouseOver() == true
		Render()
	end)
	thumb:SetScript("OnEnter", function()
		st.hovered = true
		Render()
	end)
	thumb:SetScript("OnLeave", function()
		st.hovered = track:IsMouseOver() == true
		Render()
	end)
	thumb:SetScript("OnMouseDown", function(_, mouseBtn)
		if mouseBtn ~= "LeftButton" or st.maxOffset <= 0 then
			return
		end
		local scale = track:GetEffectiveScale()
		if not scale or scale <= 0 then
			return
		end
		st.dragging = true
		st.dragStartY = select(2, _G.GetCursorPosition()) / scale
		st.dragStartOffset = st.offset
		Agio.SafeCall("kit", "slimScrollBar.watchUp", upWatcher.RegisterEvent, upWatcher, "GLOBAL_MOUSE_UP")
		Render()
	end)
	thumb:SetScript("OnMouseUp", StopDrag)
	thumb:SetScript("OnHide", StopDrag)
	track:SetScript("OnHide", StopDrag)
	track:SetScript("OnSizeChanged", Render)
	thumb:SetScript("OnUpdate", function()
		if not st.dragging then
			return
		end
		-- The drag ends on the thumb's OnMouseUp (WoW sends it to the frame that got the press, wherever the cursor is),
		-- as the horizontal grid bar does. The button state is not polled: a poll that reads "up" ended every drag at once.
		local scale = track:GetEffectiveScale()
		if not scale or scale <= 0 or st.maxOffset <= 0 then
			return
		end
		local curY = select(2, _G.GetCursorPosition()) / scale
		local trackH = math.max(24, track:GetHeight() or 100)
		local thumbH = thumb:GetHeight() or 24
		local travel = math.max(1, trackH - thumbH)
		local deltaY = st.dragStartY - curY
		local nextOffset = math.max(0, math.min(st.maxOffset, st.dragStartOffset + (deltaY / travel) * st.maxOffset))
		if nextOffset ~= st.offset then
			st.offset = nextOffset
			Render()
			NotifyScroll()
		end
	end)

	---@param total number
	---@param visible number
	function track:SetRange(total, visible)
		st.total = math.max(0, tonumber(total) or 0)
		st.visible = math.max(0, tonumber(visible) or 0)
		st.maxOffset = math.max(0, math.floor(st.total - st.visible))
		if st.offset > st.maxOffset then
			st.offset = st.maxOffset
		end
		if st.offset < 0 then
			st.offset = 0
		end
		Render()
	end

	---@param offset number
	---@param silent boolean|nil
	function track:SetOffset(offset, silent)
		local clamped = math.max(0, math.min(st.maxOffset, tonumber(offset) or 0))
		local changed = (clamped ~= st.offset)
		st.offset = clamped
		Render()
		if changed and not silent then
			NotifyScroll()
		end
	end

	---@return number
	function track:GetOffset()
		return st.offset
	end

	---@return number
	function track:GetMaxOffset()
		return st.maxOffset
	end

	Render()
	return track
end
Agio.UI.CreateSlimScrollBar = Kit.CreateSlimScrollBar

---@param parent Frame
---@param opts table|nil { barWidth = number, wheelStep = number, onScroll = fun(offset: number) }
---@return AgioKitScrollContainer|nil container, ScrollFrame|nil scrollFrame, Frame|nil scrollChild, AgioSlimScrollBar|nil scrollBar
function Kit.CreateSlimScrollFrame(parent, opts)
	if not parent or not _G.CreateFrame then
		return nil, nil, nil, nil
	end
	local cfg = type(opts) == "table" and opts or {}
	local barW = tonumber(cfg.barWidth) or 5
	local wheelStep = tonumber(cfg.wheelStep) or 32
	local barReserve = barW + 1

	---@class AgioKitScrollContainer: Frame
	local container = CreateFrame("Frame", nil, parent)
	container:SetClipsChildren(true)

	local scrollFrame = CreateFrame("ScrollFrame", nil, container)
	scrollFrame:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
	scrollFrame:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -barReserve, 0)
	scrollFrame:EnableMouseWheel(true)

	local scrollChild = CreateFrame("Frame", nil, scrollFrame)
	scrollChild:SetSize(200, 200)
	-- Anchored at the scroll frame's top left: an unanchored child would be drawn at that corner by chance.
	scrollChild:SetPoint("TOPLEFT", scrollFrame, "TOPLEFT", 0, 0)
	scrollFrame:SetScrollChild(scrollChild)

	-- The same guard as above (no parent or no CreateFrame) makes the bar, so it is never nil here.
	local scrollBar = Kit.CreateSlimScrollBar(container, {
		width = barW,
		onScroll = function(offset)
			scrollFrame:SetVerticalScroll(offset)
			if type(cfg.onScroll) == "function" then
				Agio.SafeCall("kit", "slimScrollFrame.onScroll", cfg.onScroll, offset)
			end
		end,
	})
	---@cast scrollBar -nil
	scrollBar:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, 0)
	scrollBar:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", 0, 0)

	local contentH = 200

	local function SyncLayout(newContentH)
		if type(newContentH) == "number" and newContentH >= 0 then
			contentH = newContentH
		end
		local w = math.max(1, math.floor((container:GetWidth() or 200) - barReserve))
		local viewH = math.max(1, math.floor(scrollFrame:GetHeight() or container:GetHeight() or 200))
		scrollChild:SetWidth(w)
		scrollChild:SetHeight(math.max(viewH, contentH))
		scrollBar:SetRange(contentH, viewH)
		scrollFrame:SetVerticalScroll(scrollBar:GetOffset())
	end

	scrollFrame:SetScript("OnMouseWheel", function(_, delta)
		if scrollBar:GetMaxOffset() <= 0 then
			return
		end
		scrollBar:SetOffset(scrollBar:GetOffset() - (delta * wheelStep))
	end)
	container:SetScript("OnSizeChanged", function()
		SyncLayout()
	end)

	---@param totalHeight number
	function container:UpdateScroll(totalHeight)
		SyncLayout(totalHeight)
	end

	return container, scrollFrame, scrollChild, scrollBar
end
Agio.UI.CreateSlimScrollFrame = Kit.CreateSlimScrollFrame

-- ============================================================================
-- 8. CreateSwitch (the prototype's switch, .tg: 36 x 20, a 12 px knob)
-- ============================================================================

---@class AgioConfigSwitch: Button
---@field SetChecked fun(self: AgioConfigSwitch, checked: boolean)
---@field GetChecked fun(self: AgioConfigSwitch): boolean
---@field _restyle fun()

-- The prototype's switch (.tg): a 36 x 20 pill with a 12 px knob, filled with the accent when on. It is built from the
-- theme's painted roles and shapes, so it follows the variation and the accent like every other control.
local SWITCH_W = 36
local SWITCH_H = 20
local SWITCH_KNOB = 12
local SWITCH_INSET = 3

-- Every live switch, weakly held: one theme listener restyles them all (OnChange has no way to remove a listener, and a
-- search rebuilds its rows).
local liveSwitches = setmetatable({}, { __mode = "k" })
local switchListener = false
local function RestyleSwitches()
	for sw in pairs(liveSwitches) do
		sw._restyle()
	end
end

---@param parent Frame
---@param opts { checked: boolean|nil, onChange: fun(checked: boolean)|nil }|nil
---@return AgioConfigSwitch
function Kit.CreateSwitch(parent, opts)
	opts = opts or {}
	local sw = CreateFrame("Button", nil, parent) --[[@as AgioConfigSwitch]]
	sw:SetSize(SWITCH_W, SWITCH_H)
	local checked = opts.checked == true
	local knob = sw:CreateTexture(nil, "ARTWORK")
	knob:SetSize(SWITCH_KNOB, SWITCH_KNOB)

	local function Restyle()
		Agio.Theme.Paint(sw, "toggle", { active = checked })
		knob:ClearAllPoints()
		knob:SetPoint("LEFT", sw, "LEFT", checked and (SWITCH_W - SWITCH_KNOB - SWITCH_INSET) or SWITCH_INSET, 0)
		Agio.Theme.Shape.Apply(knob, "fill", SWITCH_KNOB)
		Agio.Theme.Color(knob, checked and "on" or "muted")
	end
	sw._restyle = Restyle
	liveSwitches[sw] = true
	if not switchListener then
		switchListener = true
		Agio.Theme.OnChange(RestyleSwitches)
	end
	Restyle()

	function sw:SetChecked(value)
		checked = value == true
		Restyle()
	end
	function sw:GetChecked()
		return checked
	end
	sw:SetScript("OnClick", function()
		checked = not checked
		Restyle()
		if opts.onChange then opts.onChange(checked) end
	end)
	return sw
end
