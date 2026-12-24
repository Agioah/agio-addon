local Agio = _G.Agio or {}
_G.Agio = Agio

-- The QA memory window (Agio_QA, development only). Agio.QA.Memory.Open() shows it and starts a report (Core/Memory.lua).
-- The report is a multi-line text in a scroll frame: the player selects it with Ctrl+A and copies it with Ctrl+C. While
-- the walk runs, the status line shows its progress per slice. Buttons: Re-run and Close. Built on Theme.Window.Create,
-- Theme.Button, Theme.Panels and Theme.Text.
local QA = Agio.QA or {}
Agio.QA = QA

local Theme = Agio.Theme
local Text = Theme.Text

local Memory = QA.Memory or {}
QA.Memory = Memory

local Window = {}
QA.MemoryWindow = Window

local WINDOW_W, WINDOW_H = 640, 520
local FOOT_H = 46 -- the band under the text box: the two buttons
local BOX_TEXT_SIZE = 10
local LINE_H = 13 -- height of one line of the report, for the scroll child

---@type Frame|nil
local frame = nil
---@type FontString|nil
local statusText = nil
---@type EditBox|nil
local edit = nil
local reportText = ""
---@type table|nil the run whose callbacks may still update the window
local runToken = nil

--- Builds the window once (hidden). Its report box is read-only in practice: an edit typed by the player is put back.
local function Build()
	local f = Theme.Window.Create({
		key = "qaMemoryWindow",
		name = "AgioQAMemoryFrame",
		title = QA.Text("mem_title"),
		header = false,
		nav = false,
		width = WINDOW_W,
		height = WINDOW_H,
		layoutKey = "qaMemoryWindow",
		minW = 420,
		minH = 340,
		maxW = 900,
		maxH = 900,
	})

	statusText = Text.Create(f, "title", 12)
	statusText:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -(Theme.TitleBar.Bottom() + 4))
	statusText:SetWidth(WINDOW_W - 24)
	statusText:SetJustifyH("LEFT")

	local hint = Text.Create(f, "dim", 10)
	hint:SetPoint("TOPLEFT", statusText, "BOTTOMLEFT", 0, -4)
	hint:SetWidth(WINDOW_W - 24)
	hint:SetJustifyH("LEFT")
	hint:SetText(QA.Text("mem_hint"))

	local box = Theme.Panels.Create(f, "inset")
	box:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", -4, -6)
	box:SetPoint("BOTTOMRIGHT", -8, FOOT_H)

	local scroll = Theme.Panels.CreateScrollFrame(box)
	scroll:SetPoint("TOPLEFT", 6, -6)
	scroll:SetPoint("BOTTOMRIGHT", -24, 6)

	edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetWidth(WINDOW_W - 60)
	edit:SetHeight(LINE_H)
	edit:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
	Text.Apply(edit, "text", BOX_TEXT_SIZE)
	edit:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)
	edit:SetScript("OnTextChanged", function(self, userInput)
		if userInput and self:GetText() ~= reportText then
			self:SetText(reportText)
		end
	end)
	scroll:SetScrollChild(edit)

	local rerun = Theme.Button.Create(f, { text = QA.Text("mem_rerun"), width = 96, height = 22, onClick = function()
		Window.Run()
	end })
	Text.FitButton(rerun, 96)
	rerun:SetPoint("BOTTOMLEFT", 12, 12)
	local close = Theme.Button.Create(f, { text = QA.Text("mem_close"), width = 96, height = 22, onClick = function()
		Window.Hide()
	end })
	Text.FitButton(close, 96)
	close:SetPoint("BOTTOMLEFT", rerun, "BOTTOMRIGHT", 6, 0)

	Theme.Window.RegisterEscClose(f)
	-- Closing the window by any way (the X, Escape, a skin change) stops a run still walking.
	f:HookScript("OnHide", function()
		Memory.Cancel()
	end)
	f:Hide()
	return f
end

--- Shows the report text in the box and sizes the scroll child to its lines.
---@param text string
local function ShowText(text)
	reportText = text
	-- The box exists once the window is built; nothing is shown before that.
	if not edit then
		return
	end
	edit:SetText(text)
	local _, newlines = text:gsub("\n", "")
	edit:SetHeight(math.max(LINE_H, (newlines + 2) * LINE_H))
	edit:SetCursorPosition(0)
end

--- Starts a report and shows its progress. A run still walking is cancelled first (Re-run, or the window closed).
function Window.Run()
	if not frame or not statusText then
		return
	end
	local status = statusText
	Memory.Cancel()
	local token = {}
	runToken = token
	ShowText("")
	status:SetText(QA.Text("mem_running", 0))
	local job = Memory.Report({
		onProgress = function(objects)
			if runToken == token then
				status:SetText(QA.Text("mem_running", objects))
			end
		end,
		onDone = function(lines, err)
			if runToken ~= token or err == "cancelled" then
				return
			end
			runToken = nil
			if lines then
				ShowText(table.concat(lines, "\n"))
				status:SetText(QA.Text("mem_ready"))
			else
				status:SetText(QA.Text("mem_error"))
			end
		end,
	})
	if not job and runToken == token then
		runToken = nil
		status:SetText(QA.Text("mem_error"))
	end
end

--- Shows the window (built on the first call).
function Window.Show()
	if not _G.CreateFrame then
		return
	end
	if not frame then
		frame = Build()
	end
	frame:Show()
end

--- Hides the window (its OnHide stops a run still walking).
function Window.Hide()
	if frame then
		frame:Hide()
	end
end

Agio.Theme.Windows.Register("qa_memory_window", { close = function() Window.Hide() end })

--- Opens the QA memory window and starts a report. The development build has no slash command for it: the owner runs
--- /run C_AddOns.LoadAddOn("Agio_QA") Agio.QA.Memory.Open()
function Memory.Open()
	if not _G.CreateFrame then
		Agio.Log("warn", "qa", "memory.unavailable", "The memory report needs the client UI", {})
		return
	end
	Window.Show()
	Window.Run()
	Agio.Log("info", "qa", "memory.window.open", "QA memory window opened", {})
end
