local Agio = _G.Agio or {}
_G.Agio = Agio

-- The QA window (opened from code with QA.Open): the numbered tests of the catalog, the status of the current one, and the controls Previous,
-- Next, Re-run and Close. Built on Agio.Theme: Theme.Window.Create, Theme.Button, Theme.Fields, Theme.Text.
local QA = Agio.QA or {}
Agio.QA = QA

local Theme = Agio.Theme
local Text = Theme.Text

local Window = {}
QA.Window = Window

local WINDOW_W, WINDOW_H = 540, 600
local ROW_H = 24
local FOOT_H = 186 -- the band under the list: status, the capture line and the three rows of controls

local frame = nil
local listChild = nil
local rows = {} -- { btn, index }
local skinText = nil
local currentText = nil
local statusText = nil
local captureText = nil -- the progress line of the capture run (Core/Capture.lua)
local captureBtn = nil -- "Capture all"
local codeBox = nil -- the capture code the player pastes (Core/CaptureCode.lua)
local codeBtn = nil -- "Capture the code"
local stopBtn = nil -- "Stop", shown while a capture run is in progress
local saveBtn = nil -- "Reload", or "Save and reload" when a run left its data; hidden during a run
local variationBtn = nil -- variation (skin) selector of the look under test
local flatBtn = nil -- "Colores planos": the flat colours of the captures, on by default (issue #227)
local hidingForCapture = false -- true while Suspend hides the frame (its OnHide must not tear the test down)
-- Dev mode: sizes. When on, every visible Agio window carries a small badge with its current size and its live min/max
-- bounds, so the owner can read them and tune the limits. The toggle lives in the QA window; the badges follow the
-- Theme.Windows.Frames registry (every window built by Theme.Window.Create).
local sizesBtn = nil
local sizesOn = false
local sizesSuspended = false
local sizesTicker = nil
local sizeBadges = setmetatable({}, { __mode = "k" }) -- target frame -> { frame, size, bounds }

--- The colours, in the order of the prototype (Agio.ThemeData.order, generated from the prototype).
local function VariationKeys()
	return Agio.ThemeData.order
end

--- The name of a skin (the shape) in the QA tester's language: Sobria, Recta or Redondeada.
---@param skin string
---@return string
local function SkinLabel(skin)
	return QA.Text("skin_" .. tostring(skin))
end

--- The label of the variation under test: its skin and its colour, as "Sobria · Noche cobre".
---@return string
local function VariationLabel()
	local key = Theme.Variation()
	local data = Agio.ThemeData.variations[key]
	local skin = data and data.skin or ""
	local picker = Theme.LookPicker
	local colour = (picker and type(picker.VariationLabel) == "function") and picker.VariationLabel(key) or key
	return SkinLabel(skin) .. " · " .. colour
end

--- Cycles the variation (skin) of the look under test; the change repaints the windows live.
local function CycleVariation()
	if not (Agio.Config and Agio.Config.Set) then
		return
	end
	local keys = VariationKeys()
	local current = Theme.Variation()
	local index = 1
	for i = 1, #keys do
		if keys[i] == current then
			index = i
			break
		end
	end
	Agio.Config.Set("uiVariation", keys[(index % #keys) + 1])
	Window.Refresh()
end

--- The look line of the window: the variation, accent and navigation under test.
---@return string
function Window.SkinLine()
	return QA.Text("skin_line", Theme.LookPicker.Caption())
end

--- The two texts of a size badge for a window of width x height with bounds minW x minH - maxW x maxH.
---@param width number
---@param height number
---@param minW number
---@param minH number
---@param maxW number
---@param maxH number
---@return string sizeText
---@return string boundsText
function Window.SizeText(width, height, minW, minH, maxW, maxH)
	local w = math.floor((tonumber(width) or 0) + 0.5)
	local h = math.floor((tonumber(height) or 0) + 0.5)
	return QA.Text("size_badge", w, h),
		QA.Text("size_badge_bounds",
			math.floor((tonumber(minW) or 0) + 0.5), math.floor((tonumber(minH) or 0) + 0.5),
			math.floor((tonumber(maxW) or 0) + 0.5), math.floor((tonumber(maxH) or 0) + 0.5))
end

local function HideSizeBadges()
	for _, entry in pairs(sizeBadges) do
		entry.frame:Hide()
	end
end

local function StopSizesTicker()
	if sizesTicker and type(sizesTicker.Cancel) == "function" then
		sizesTicker:Cancel()
	end
	sizesTicker = nil
end

local function StartSizesTicker()
	if sizesTicker then
		return
	end
	local timer = _G.C_Timer
	if type(timer) == "table" and type(timer.NewTicker) == "function" then
		sizesTicker = timer.NewTicker(0.25, function()
			if sizesOn and not sizesSuspended then
				Window.RefreshSizeBadges()
			end
		end)
	end
end

local function EnsureSizeBadge(info)
	local target = info.frame
	if not target then
		return nil
	end
	local entry = sizeBadges[target]
	if entry then
		return entry
	end
	local badge = CreateFrame("Frame", nil, target)
	Theme.Paint(badge, "popup", { kind = "box" })
	local sizeText = Text.Create(badge, "text", 11)
	sizeText:SetJustifyH("CENTER")
	local boundsText = Text.Create(badge, "dim", 9)
	boundsText:SetJustifyH("CENTER")
	entry = { frame = badge, size = sizeText, bounds = boundsText }
	sizeBadges[target] = entry
	if target.HookScript and not target._qaSizesHooked then
		target._qaSizesHooked = true
		target:HookScript("OnSizeChanged", function()
			if sizesOn and not sizesSuspended then
				Window.RefreshSizeBadges()
			end
		end)
	end
	return entry
end

--- Updates the size badges of every visible Agio window (created/launched by the sizes toggle or its ticker). The
--- badge sits just below the bottom-right corner, by the resize grip, and follows live resizes.
function Window.RefreshSizeBadges()
	if not sizesOn or sizesSuspended then
		return
	end
	local seen = {}
	local list = (Theme.Windows and type(Theme.Windows.Frames) == "function" and Theme.Windows.Frames()) or {}
	for i = 1, #list do
		local info = list[i]
		local target = info.frame
		if target and not seen[target] and (not target.IsShown or target:IsShown()) then
			seen[target] = true
			local entry = EnsureSizeBadge(info)
			if entry then
				local bounds = target._agioResizeBounds or { info.minW, info.minH, info.maxW, info.maxH }
				local sizeLine, boundsLine = Window.SizeText(target:GetWidth() or 0, target:GetHeight() or 0,
					bounds[1] or 0, bounds[2] or 0, bounds[3] or 0, bounds[4] or 0)
				entry.size:SetText(sizeLine)
				entry.bounds:SetText(boundsLine)
				local sizeW = entry.size:GetStringWidth() or 0
				local boundsW = entry.bounds:GetStringWidth() or 0
				local badgeW = math.max(60, math.ceil(math.max(sizeW, boundsW) + 16))
				local badge = entry.frame
				badge:ClearAllPoints()
				badge:SetSize(badgeW, 31)
				-- Just below the bottom-right corner, by the resize grip, so it never covers the window's controls.
				badge:SetPoint("TOPRIGHT", target, "BOTTOMRIGHT", 0, -6)
				if badge.SetFrameLevel then
					local level = (target.GetFrameLevel and target:GetFrameLevel()) or 0
					badge:SetFrameLevel(level + 40)
				end
				entry.size:ClearAllPoints()
				entry.size:SetPoint("TOPLEFT", badge, "TOPLEFT", 8, -4)
				entry.bounds:ClearAllPoints()
				entry.bounds:SetPoint("TOPLEFT", badge, "TOPLEFT", 8, -18)
				badge:Show()
			end
		end
	end
	for target, entry in pairs(sizeBadges) do
		if not seen[target] then
			entry.frame:Hide()
		end
	end
end

local function DisableSizes()
	sizesOn = false
	sizesSuspended = false
	StopSizesTicker()
	HideSizeBadges()
end

--- Turns the dev size overlay on or off. The button in the QA window calls this.
---@param on boolean
function Window.SetSizesOn(on)
	if on then
		sizesOn = true
		sizesSuspended = false
		Window.RefreshSizeBadges()
		StartSizesTicker()
	else
		DisableSizes()
	end
	Window.Refresh()
end

--- Toggles the dev size overlay.
function Window.ToggleSizes()
	Window.SetSizesOn(not sizesOn)
end

--- True while the dev size overlay is on.
---@return boolean
function Window.SizesOn()
	return sizesOn
end

--- Number of size badges currently built (inspection/tests).
---@return integer
function Window.SizeBadgeCount()
	local n = 0
	for _ in pairs(sizeBadges) do
		n = n + 1
	end
	return n
end

--- The display name of a test (its qa string key, with its format arguments).
local function NameOf(test)
	return QA.Text(test.name, unpack(test.nameArgs or {}))
end

--- The text of the status line for the current state.
local function StatusLine()
	local active = QA.active
	if active.status == "notice" then
		return QA.Text("status_notice", active.message)
	elseif active.status == "error" then
		return QA.Text("status_error")
	elseif active.status == "running" then
		return QA.Text("status_running")
	elseif active.status == "shown" then
		return QA.Text("status_shown")
	end
	return QA.Text("status_idle")
end

--- Redraws the rows (the current one marked), the title line and the status line.
function Window.Refresh()
	if not frame then
		return
	end
	local active = QA.active
	for i = 1, #rows do
		local row = rows[i]
		local test = QA.Catalog[row.index]
		local prefix = (row.index == active.index) and "> " or ""
		if row.btn._label and test then
			Agio.Theme.Text.SetComposed(row.btn._label, function() return prefix .. row.index .. ". " .. NameOf(test) end)
		end
	end
	if skinText then
		skinText:SetText(Window.SkinLine())
	end
	if currentText then
		local test = QA.Catalog[active.index]
		local name = test and NameOf(test) or ""
		currentText:SetText(QA.Text("current", active.index, #QA.Catalog, name))
	end
	if statusText then
		statusText:SetText(StatusLine())
	end
	local capture = QA.Capture
	if captureText and capture then
		captureText:SetText(capture.Line())
	end
	if codeBox and codeBtn and capture then
		codeBox:SetShown(not capture.Running())
		codeBtn:SetShown(not capture.Running())
	end
	if captureBtn and capture then
		if capture.Running() then
			captureBtn:Hide()
			if stopBtn then
				stopBtn:Show()
			end
		else
			captureBtn:Show()
			if stopBtn then
				stopBtn:Hide()
			end
		end
	end
	if saveBtn and capture then
		saveBtn:SetText(QA.Text(capture.HasResult() and "btn_save" or "btn_reload"))
		Text.FitButton(saveBtn, 160)
		saveBtn:SetShown(not capture.Running())
	end
	if variationBtn then
		variationBtn:SetText(QA.Text("btn_variation", VariationLabel()))
		Text.FitButton(variationBtn, 160)
	end
	if flatBtn and capture then
		flatBtn:SetText(QA.Text("btn_flat"))
		Text.FitButton(flatBtn, 160)
		if Theme.SetButtonActive then
			Theme.SetButtonActive(flatBtn, capture.Flat())
		end
	end
	if sizesBtn then
		sizesBtn:SetText(QA.Text(sizesOn and "btn_dev_sizes_on" or "btn_dev_sizes"))
		if Theme.SetButtonActive then
			Theme.SetButtonActive(sizesBtn, sizesOn)
		end
		Text.FitButton(sizesBtn, 160)
	end
end

local function Build()
	local f = Theme.Window.Create({
		key = "qaWindow",
		name = "AgioQAFrame",
		title = QA.Text("title"),
		header = false,
		nav = false,
		width = WINDOW_W,
		height = WINDOW_H,
		layoutKey = "qaWindow",
		minW = 380,
		minH = 420,
		maxW = 760,
		maxH = 900,
	})

	local box = Theme.Panels.Create(f, "inset")
	box:SetPoint("TOPLEFT", 8, -(Theme.TitleBar.Bottom() + 8))
	box:SetPoint("BOTTOMRIGHT", -8, FOOT_H)

	local scroll = Theme.Panels.CreateScrollFrame(box)
	scroll:SetPoint("TOPLEFT", 6, -6)
	scroll:SetPoint("BOTTOMRIGHT", -24, 6)

	local rowWidth = WINDOW_W - 56
	listChild = CreateFrame("Frame", nil, scroll)
	listChild:SetWidth(rowWidth)
	listChild:SetHeight(math.max(1, #QA.Catalog) * ROW_H)
	listChild:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
	scroll:SetScrollChild(listChild)

	rows = {}
	for i = 1, #QA.Catalog do
		local index = i
		local btn = Theme.Button.Create(listChild, {
			text = "",
			width = rowWidth,
			height = ROW_H - 2,
			onClick = function()
				QA.RunTest(index)
			end,
		})
		btn:SetPoint("TOPLEFT", listChild, "TOPLEFT", 0, -(index - 1) * ROW_H)
		rows[#rows + 1] = { btn = btn, index = index }
	end

	skinText = Text.Create(f, "title", 12)
	skinText:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 4, -6)
	skinText:SetWidth(WINDOW_W - 24)
	skinText:SetJustifyH("LEFT")

	currentText = Text.Create(f, "text", 11)
	currentText:SetPoint("TOPLEFT", skinText, "BOTTOMLEFT", 0, -4)
	currentText:SetWidth(WINDOW_W - 24)
	currentText:SetJustifyH("LEFT")

	statusText = Text.Create(f, "text", 10)
	statusText:SetPoint("TOPLEFT", currentText, "BOTTOMLEFT", 0, -4)
	statusText:SetWidth(WINDOW_W - 24)
	statusText:SetJustifyH("LEFT")

	-- Two rows of controls at the bottom: Previous, Next, Re-run on the first; Close on the second.
	local firstRow = {
		{ key = "btn_prev", onClick = function() QA.Step(-1) end },
		{ key = "btn_next", onClick = function() QA.Step(1) end },
		{ key = "btn_rerun", onClick = function() QA.Rerun() end },
	}
	local secondRow = {
		{ key = "btn_close", onClick = function() QA.Close() end },
	}
	local function Lay(items, y)
		local x = 12
		for i = 1, #items do
			local btn = Theme.Button.Create(f, { text = QA.Text(items[i].key), width = 96, height = 22, onClick = items[i].onClick })
			Text.FitButton(btn, 96)
			btn:SetPoint("BOTTOMLEFT", x, y)
			x = x + btn:GetWidth() + 6
		end
	end
	Lay(firstRow, 40)
	Lay(secondRow, 12)

	-- The automatic capture run: one click starts it; "Save and reload" appears when its data is ready to be written.
	captureText = Text.Create(f, "text", 11)
	captureText:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 116)
	captureText:SetWidth(WINDOW_W - 24)
	captureText:SetJustifyH("LEFT")

	captureBtn = Theme.Button.Create(f, { text = QA.Text("btn_capture"), width = 160, height = 22, onClick = function()
		if QA.Capture then
			QA.Capture.Start(nil, QA.Capture.Flat())
		end
	end })
	Text.FitButton(captureBtn, 160)
	captureBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 90)

	stopBtn = Theme.Button.Create(f, { text = QA.Text("btn_stop"), width = 160, height = 22, onClick = function()
		if QA.Capture and QA.Capture.Stop then
			QA.Capture.Stop()
		end
	end })
	Text.FitButton(stopBtn, 160)
	stopBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 90)
	stopBtn:Hide()

	saveBtn = Theme.Button.Create(f, { text = QA.Text("btn_save"), width = 160, height = 22, onClick = function()
		if QA.Capture then
			QA.Capture.SaveAndReload()
		end
	end })
	Text.FitButton(saveBtn, 160)
	saveBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 178, 90)

	-- The redesign matrix (D25): the open test in the 3 navigations, in Spanish, with the settings restored.
	local matrixBtn = Theme.Button.Create(f, { text = QA.Text("btn_capture_matrix"), width = 160, height = 22, onClick = function()
		if QA.Capture and QA.Capture.StartMatrix then
			QA.Capture.StartMatrix(nil, QA.Capture.Flat())
		end
	end })
	Text.FitButton(matrixBtn, 160)
	matrixBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 344, 90)

	-- Only the captures a code names: the viewer or a review session gives the code, the player pastes it here.
	codeBox = Theme.Fields.CreateSearchBox(f, { width = 160, height = 22, placeholder = QA.Text("code_placeholder") })
	codeBox:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 64)
	codeBtn = Theme.Button.Create(f, { text = QA.Text("btn_capture_code"), width = 160, height = 22, onClick = function()
		codeBox:ClearFocus()
		if QA.Capture then
			QA.Capture.StartCode(codeBox:GetText() or "", QA.Capture.Flat())
		end
	end })
	Text.FitButton(codeBtn, 160)
	codeBtn:SetPoint("LEFT", codeBox, "RIGHT", 6, 0)

	-- The flat colours of the captures (issue #227): on by default; the switch is a session value and is not saved.
	flatBtn = Theme.Button.Create(f, { text = QA.Text("btn_flat"), width = 160, height = 22, onClick = function()
		if QA.Capture and QA.Capture.SetFlat then
			QA.Capture.SetFlat(not QA.Capture.Flat())
		end
		QA.Refresh()
	end })
	Text.FitButton(flatBtn, 160)
	flatBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 178, 40)

	-- Variation (skin) selector: cycles the active variation; the captures record the one it shows.
	variationBtn = Theme.Button.Create(f, { text = "", width = 160, height = 22, onClick = CycleVariation })
	Text.FitButton(variationBtn, 160)
	variationBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 344, 40)

	-- Dev mode: sizes (the toggle that overlays the current size and min/max bounds on every visible Agio window).
	sizesBtn = Theme.Button.Create(f, { text = QA.Text("btn_dev_sizes"), width = 160, height = 22, onClick = function()
		Window.ToggleSizes()
	end })
	Text.FitButton(sizesBtn, 160)
	sizesBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 344, 12)

	if Theme.OnChange then
		Theme.OnChange(function()
			if frame then
				Window.Refresh()
			end
		end)
	end

	Theme.Window.RegisterEscClose(f)
	-- Closing the window by any way (the X, Escape) tears the test down and restores the real data. The hide that a
	-- capture asks for (Suspend) is not a close: the test stays on screen for the screenshot.
	f:HookScript("OnHide", function()
		if hidingForCapture then
			return
		end
		QA.Dismiss()
	end)
	f:Hide()
	return f
end

--- Shows the window (built on the first call) and redraws it.
function Window.Show()
	if not _G.CreateFrame then
		return
	end
	QA.HoldMotion(true)
	if not frame then
		frame = Build()
	end
	frame:Show()
	Window.Refresh()
	Agio.Log("debug", "qa", "window.shown", "QA window shown", { tests = #QA.Catalog })
end

--- Hides the window (its OnHide tears the test down).
function Window.Hide()
	if sizesOn then
		DisableSizes()
	end
	if frame then
		frame:Hide()
	end
end

--- Hides only the window's frame for a screenshot: the test it shows stays up (Core/Capture.lua).
function Window.Suspend()
	if not frame or not frame:IsShown() then
		return
	end
	if sizesOn then
		sizesSuspended = true
		HideSizeBadges()
	end
	hidingForCapture = true
	frame:Hide()
	hidingForCapture = false
end

--- Shows the window again after a capture and redraws it.
function Window.Resume()
	QA.HoldMotion(true)
	if not frame then
		return
	end
	if not frame:IsShown() then
		frame:Show()
	end
	if sizesOn then
		sizesSuspended = false
		Window.RefreshSizeBadges()
	end
	Window.Refresh()
end

Agio.Theme.Windows.Register("qa_window", { close = function() Window.Hide() end })

--- True while the window is shown.
function Window.IsShown()
	return frame ~= nil and frame:IsShown()
end

-- The core loads this addon after login when its window was open (the dev-tool reopen in Agio/Core/Init.lua). The tester then
-- opens itself as it was left: its own saved state decides, and only in a development build.
do
	local st = QA.LoadState()
	if Agio.DEV_MODE == true and st.open == true then
		Agio.SafeCall("qa", "window.reopen", QA.Open)
	end
end
