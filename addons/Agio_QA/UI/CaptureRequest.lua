local Agio = _G.Agio or {}
_G.Agio = Agio

-- The automatic part of the viewer's full review (Agio_QA, development only, issue #222). The viewer writes a request in the
-- DevMode.lua of the deployed addon: Agio.DEV_REQUEST = { tool = "qa", id = <number>, code = <capture code or nil>, lang = <"en" or nil>, flat = <false or nil> }. flat = false asks for the real colours; a missing field means the flat colours (issue #227). The next
-- reload loads this addon (Agio.DevTools.ReopenAfterLogin), which takes the captures by itself: those of the code, or every
-- catalog test in the three looks without one, in English when the request says so and in Spanish otherwise. A request runs once: AgioQADB.lastRequest keeps the id of the last one.
--
-- The client writes the captures to disk at a reload, and a reload needs a key or a click. So the end of the run is a
-- full-screen notice that takes any of them: the viewer presses its reload key (Agio.DevTools.BindReload), or the player does.
local QA = Agio.QA or {}
Agio.QA = QA

local Request = QA.CaptureRequest or {}
QA.CaptureRequest = Request

local LOG = "qa"
local START_S = 5 -- the other addons finish their login work before the first capture
-- A modifier alone is not a press: the player may be switching to another program (Alt+Tab).
local IGNORED = { LALT = true, RALT = true, LCTRL = true, RCTRL = true, LSHIFT = true, RSHIFT = true, LMETA = true, RMETA = true, TAB = true,
	PRINTSCREEN = true, UNKNOWN = true }

local notice = nil ---@type Frame|nil

--- What a key does on the notice: "close", "save" or nil (nothing).
---@param key string
---@return string|nil
function Request.ActionOf(key)
	if key == "ESCAPE" then
		return "close"
	end
	return not IGNORED[key] and "save" or nil
end

local function Save()
	if notice then
		notice:Hide()
	end
	QA.Capture.SaveAndReload()
end

local function BuildNotice()
	local f = CreateFrame("Frame", nil, _G.UIParent)
	f:SetAllPoints(_G.UIParent)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:EnableMouse(true)
	f:EnableKeyboard(true)
	f:SetScript("OnMouseDown", Save)
	f:SetScript("OnKeyDown", function(_, key)
		local action = Request.ActionOf(key)
		if action == "save" then
			Save()
		elseif action == "close" then
			f:Hide()
		end
	end)
	local box = CreateFrame("Frame", nil, f)
	box:SetSize(460, 120)
	box:SetPoint("CENTER")
	Agio.Theme.Paint(box, "popup", { kind = "box" })
	for _, line in ipairs({ { "request_done", "title", 16, -22 }, { "request_press", "text", 12, -56 }, { "request_escape", "dim", 10, -88 } }) do
		local text = Agio.Theme.Text.Create(box, line[2], line[3])
		text:SetPoint("TOP", box, "TOP", 0, line[4])
		text:SetWidth(430)
		text:SetJustifyH("CENTER")
		text:SetText(QA.Text(line[1]))
	end
	f:Hide()
	return f
end

--- Shows the notice that saves the captures at the next key or click.
function Request.AskReload()
	notice = notice or BuildNotice()
	notice:Show()
end

--- True while the notice is on screen.
---@return boolean
function Request.Asking()
	return notice ~= nil and notice:IsShown() == true
end

--- Starts the captures of a request. Returns false when the run did not start.
---@param request table
---@return boolean started
function Request.Start(request)
	QA.Open()
	local started
	-- A request without the field is a flat run: only flat = false asks for the look's own colours (issue #227).
	local flat = request.flat ~= false
	if type(request.code) == "string" then
		started = QA.Capture.StartCode(request.code, flat)
	else
		started = QA.Capture.Start(request.lang, flat)
	end
	if started then
		QA.Capture.OnEnd(Request.AskReload)
	end
	Agio.Log(started and "info" or "warn", LOG, "request.start", started and "Requested captures started" or "Requested captures not started", {
		id = request.id,
		withCode = type(request.code) == "string",
		lang = request.lang == "en" and "en" or "es",
		flat = flat,
	})
	return started
end

--- Takes the pending request, once. Returns true when it will run.
---@return boolean pending
function Request.Take()
	local request = Agio.DevTools.Request("qa")
	if not request then
		return false
	end
	_G.AgioQADB = _G.AgioQADB or {}
	if _G.AgioQADB.lastRequest == request.id then
		Agio.Log("debug", LOG, "request.done", "The capture request was already taken", { id = request.id })
		return false
	end
	_G.AgioQADB.lastRequest = request.id
	Agio.Kit.Notify(QA.Text("request_start", START_S), "info", START_S)
	_G.C_Timer.After(START_S, function()
		Agio.SafeCall("qa", "request.start", Request.Start, request)
	end)
	return true
end

-- The reload key does nothing in the middle of a run: it would lose the captures.
Agio.DevTools.HoldReload = QA.Capture.Running

Agio.SafeCall("qa", "request.take", Request.Take)
