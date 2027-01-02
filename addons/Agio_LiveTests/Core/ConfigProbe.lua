-- The real settings window as the live checks drive it (Configuration > Auction House, Ready-made lists): find the controls
-- by their marks, see a question and its text, close it and leave. Shared by the list checks, the memory check and Safety.

local _, LT = ...
LT = LT or {}

local Probe = {}
LT.ConfigProbe = Probe

local LOG = "live_tests"
local SECTION = "cfg_sec_ah_lists"

local announcements = 0
local listening = false

local function HasFn(tbl, key)
	return type(tbl) == "table" and type(tbl[key]) == "function"
end

local function Warn(event, message, data)
	local agio = _G.Agio
	if agio and agio.Log then
		agio.Log("warn", LOG, event, message, data)
	end
end

---@return table|nil
local function Window()
	local agio = _G.Agio
	return agio and agio.UI and agio.UI.ConfigWindow or nil
end

---@return table|nil
function Probe.Frame()
	local cw = Window()
	if not cw or not HasFn(cw, "GetFrame") then
		return nil
	end
	return cw.GetFrame()
end

---@return boolean
function Probe.Available()
	local cw = Window()
	return HasFn(cw, "SelectPage") and HasFn(cw, "GetFrame")
end

-- Every frame and region under `root`, `root` included.
local function Walk(root, visit, seen)
	if type(root) ~= "table" or seen[root] then
		return
	end
	seen[root] = true
	visit(root)
	for _, method in ipairs({ "GetRegions", "GetChildren" }) do
		if type(root[method]) == "function" then
			local list = { root[method](root) }
			for i = 1, #list do
				Walk(list[i], visit, seen)
			end
		end
	end
end

-- True when `w` and every parent below `root` are shown.
local function ShownBelow(w, root)
	local cur = w
	while cur and cur ~= root do
		if cur.IsShown and not cur:IsShown() then
			return false
		end
		cur = cur.GetParent and cur:GetParent() or nil
	end
	return true
end

local function FindWhere(root, test)
	local found = nil
	Walk(root, function(w)
		if not found and test(w) and ShownBelow(w, root) then
			found = w
		end
	end, {})
	return found
end

--- The shown control with the mark `_readyLists == mark` (a list key or "load").
---@param mark string
---@return table|nil
function Probe.Find(mark)
	local frame = Probe.Frame()
	if not frame then
		return nil
	end
	return FindWhere(frame, function(w)
		return w._readyLists == mark
	end)
end

--- The buttons of the question the window shows, or nil when it shows none. Also seen while the window itself is hidden:
--- a question left pending there comes back with it.
---@return table|nil cancel, table|nil ok
function Probe.Question()
	local frame = Probe.Frame()
	if not frame then
		return nil, nil
	end
	local cancel = FindWhere(frame, function(w)
		return w._agioConfirmCancel == true
	end)
	local ok = FindWhere(frame, function(w)
		return w._agioConfirmOk == true
	end)
	return cancel, ok
end

--- The texts of the whole box of the question (title bar and content), joined.
---@return string
function Probe.QuestionText()
	local cancel, ok = Probe.Question()
	local button = cancel or ok
	local content = button and button:GetParent()
	local box = content and content:GetParent()
	if not box then
		return ""
	end
	local texts = {}
	Walk(box, function(w)
		if w.GetText and ShownBelow(w, box) then
			local text = w:GetText()
			if type(text) == "string" and text ~= "" then
				texts[#texts + 1] = text
			end
		end
	end, {})
	return table.concat(texts, " ")
end

--- Presses a button as the player does: a disabled one does nothing.
---@param w table|nil
---@return boolean pressed
function Probe.Click(w)
	if not w or (w.IsEnabled and not w:IsEnabled()) then
		return false
	end
	local onClick = w.GetScript and w:GetScript("OnClick")
	if not onClick then
		return false
	end
	onClick(w, "LeftButton")
	return true
end

---@param card table
---@return boolean
function Probe.IsTicked(card)
	if card._active == true then
		return true
	end
	local mark = card.check and card.check.mark
	return mark ~= nil and mark:IsShown() == true
end

function Probe.Close()
	local frame = Probe.Frame()
	if frame and frame.Hide then
		frame:Hide()
	end
end

--- Opens the window anew on the Auction House page at the ready-made lists. A fresh open has nothing ticked.
---@return boolean shown the page is on screen with its Load button
function Probe.Open()
	local cw = Window()
	if not cw then
		return false
	end
	Probe.Close()
	if not cw.SelectPage("ah", "live_tests") then
		return false
	end
	if HasFn(cw, "RevealZone") and not cw.RevealZone("ah", { section = SECTION }) then
		return false
	end
	local frame = Probe.Frame()
	if not frame or (frame.IsShown and not frame:IsShown()) then
		return false
	end
	if HasFn(cw, "GetPageKey") and cw.GetPageKey() ~= "ah" then
		return false
	end
	return Probe.Find("load") ~= nil
end

--- Cancels a shown question and closes the window. Called before the real data comes back.
---@return boolean asked a question was shown
---@return boolean left the question could not be closed
function Probe.Leave()
	local cancel, ok = Probe.Question()
	local asked = cancel ~= nil or ok ~= nil
	if asked then
		Probe.Click(cancel)
		local frame = Probe.Frame()
		local content = frame and frame.content
		if content and HasFn(content, "CancelConfirm") then
			content:CancelConfirm()
		end
	end
	Probe.Close()
	local stillCancel, stillOk = Probe.Question()
	return asked, stillCancel ~= nil or stillOk ~= nil
end

--- How many times the lists were announced as changed since the first call (the listener is added on first use).
---@return integer
function Probe.Announcements()
	if not listening then
		local agio = _G.Agio
		if agio and agio.Events and HasFn(agio.Events, "On") then
			listening = true
			agio.Events.On("AH_LISTS_CHANGED", function()
				announcements = announcements + 1
			end)
		else
			Warn("probe.no_events", "The events of Agio are not available")
		end
	end
	return announcements
end
