-- Copyable report window for `/ag qa report`.
-- Built lazily only when the player runs `/ag qa report` (zero cost at login).
-- Uses Agio.Theme helpers when available; avoids Blizzard templates and direct color textures.

local _, LT = ...
LT = LT or {}

local ReportWindow = {}
LT.ReportWindow = ReportWindow

local frame = nil
local editBox = nil

local function BuildWindow()
	if frame or type(_G.CreateFrame) ~= "function" then
		return frame
	end
	local Strings = LT.Strings
	local agio = _G.Agio
	local theme = agio and agio.Theme or nil
	local parent = _G.UIParent
	local f = _G.CreateFrame("Frame", "AgioLiveTestsReportFrame", parent)
	if not f then
		return nil
	end
	f:SetSize(640, 420)
	f:SetPoint("CENTER", parent, "CENTER", 0, 0)
	if type(f.SetFrameStrata) == "function" then
		f:SetFrameStrata("DIALOG")
	end
	if type(f.EnableMouse) == "function" then
		f:EnableMouse(true)
	end
	if theme and type(theme.Paint) == "function" then
		local okPaint, errPaint = pcall(theme.Paint, f, "panel")
		if not okPaint and agio and agio.Log then
			agio.Log("warn", "live_tests", "report.paint.failed", tostring(errPaint))
		end
	end

	local title = nil
	if theme and theme.Text and type(theme.Text.Create) == "function" then
		local ok, fs = pcall(theme.Text.Create, f, "title", 14)
		if ok and fs then
			title = fs
		end
	end
	if not title and type(f.CreateFontString) == "function" then
		title = f:CreateFontString(nil, "OVERLAY")
	end
	if title then
		title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
		title:SetText(Strings.T("report_title"))
	end

	local hint = nil
	if theme and theme.Text and type(theme.Text.Create) == "function" then
		local ok, fs = pcall(theme.Text.Create, f, "dim", 11)
		if ok and fs then
			hint = fs
		end
	end
	if not hint and type(f.CreateFontString) == "function" then
		hint = f:CreateFontString(nil, "OVERLAY")
	end
	if hint then
		hint:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -38)
		hint:SetText(Strings.T("report_hint"))
	end

	local closeBtn = nil
	if theme and theme.Button and type(theme.Button.Create) == "function" then
		local ok, btn = pcall(theme.Button.Create, f, {
			text = Strings.T("report_close"),
			width = 80,
			height = 24,
			onClick = function()
				f:Hide()
			end,
		})
		if ok and btn then
			closeBtn = btn
		end
	end
	if not closeBtn then
		closeBtn = _G.CreateFrame("Button", nil, f)
		closeBtn:SetSize(80, 24)
		closeBtn:SetScript("OnClick", function()
			f:Hide()
		end)
	end
	if closeBtn then
		closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -12)
	end

	local eb = _G.CreateFrame("EditBox", nil, f)
	eb:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -62)
	eb:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 16)
	if type(eb.SetMultiLine) == "function" then
		eb:SetMultiLine(true)
	end
	if type(eb.SetAutoFocus) == "function" then
		eb:SetAutoFocus(true)
	end
	-- An edit box with no font shows no text.
	if theme and theme.Text and type(theme.Text.Apply) == "function" then
		theme.Text.Apply(eb, "text", 12)
	end
	eb:SetScript("OnEscapePressed", function()
		f:Hide()
	end)

	frame = f
	editBox = eb
	return f
end

---@param text string
function ReportWindow.Show(text)
	local f = BuildWindow()
	if not f or not editBox then
		return
	end
	editBox:SetText(tostring(text or ""))
	f:Show()
	if type(editBox.SetFocus) == "function" then
		editBox:SetFocus()
	end
	if type(editBox.HighlightText) == "function" then
		editBox:HighlightText()
	end
end
