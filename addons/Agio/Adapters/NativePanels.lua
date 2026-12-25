local Agio = _G.Agio or {}
_G.Agio = Agio

-- Blizzard lays its windows out in slots: the first window takes the left slot, the next one the slot to its
-- right. When Agio replaces the Auction House or the mailbox it only hides the Blizzard window (alpha 0,
-- the session stays open), so that invisible window still holds the left slot and the other native windows
-- (professions, the profession book) end up in the middle of the screen next to an empty gap. While a
-- Blizzard window is parked like that, this module puts the other native windows into the left slot.
local NativePanels = {}
Agio.NativePanels = NativePanels

-- Native windows that move into the left slot, and the windows Agio parks (moves off screen).
local MOVABLE = { "ProfessionsFrame", "ProfessionsBookFrame" }
local PARKABLE = { "AuctionHouseFrame", "MailFrame" }

local LEFT_X, LEFT_Y = 16, -116 -- the left slot of Blizzard's UIPanel layout
local OFF_X, OFF_Y = -5000, 5000 -- far off screen

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

-- =====================================================================================================================
-- Parking: the one way Agio hides a Blizzard window it replaces (the Auction House, the mailbox). The window stays
-- shown, so the server session stays open; it is only moved off screen. A SetPoint hook keeps the spot the game gives
-- the window while it is parked (the panel manager places it right after it opens), so Unpark puts it back exactly
-- where the game wanted it. Alpha and mouse are not touched (an earlier build used alpha 0: Park and Unpark undo it).
-- =====================================================================================================================
local parked = {}        -- frame -> true while parked
local restoreAt = {}     -- frame -> { point, rel, relPoint, x, y }: the last spot the game gave it
local restoreClamp = {}  -- frame -> boolean: IsClampedToScreen() before parking (restored on Unpark)
local moving = {}        -- frame -> true while Agio itself moves it
local hookedPoint = {}

-- Functions run after every Park and Unpark (the back-to-Agio icons of UI/NativeReturn.lua refresh through it).
local changeListeners = {}

--- Calls `fn` after every Park and Unpark. Listeners run in the order they were added; an error is logged and skipped.
---@param fn fun()
function NativePanels.OnChanged(fn)
	if type(fn) == "function" then
		changeListeners[#changeListeners + 1] = fn
	end
end

local function NotifyChanged(f)
	for i = 1, #changeListeners do
		Agio.SafeCall("native", "panels.changed", changeListeners[i], f)
	end
end

local function FrameOf(frameOrName)
	if type(frameOrName) == "string" then
		return _G[frameOrName]
	end
	return frameOrName
end

local function MoveOff(f)
	moving[f] = true
	if type(f.SetClampedToScreen) == "function" then
		f:SetClampedToScreen(false)
	end
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", OFF_X, OFF_Y)
	moving[f] = nil
end

local function SaveClamp(f)
	if restoreClamp[f] == nil and type(f.IsClampedToScreen) == "function" then
		restoreClamp[f] = f:IsClampedToScreen() == true
	end
end

local function SaveSpot(f)
	local p, rel, rp, x, y = f:GetPoint(1)
	if p and not (x == OFF_X and y == OFF_Y) then
		restoreAt[f] = { point = p, rel = rel, relPoint = rp, x = x, y = y }
	end
end

local function ClearLegacyHide(f)
	if type(f.GetAlpha) == "function" and f:GetAlpha() == 0 then
		f:SetAlpha(1)
	end
	if type(f.EnableMouse) == "function" then
		f:EnableMouse(true)
	end
end

--- Parks a Blizzard window: moves it off screen without hiding it. Safe to call again while parked.
---@param frameOrName table|string
---@return boolean parked
function NativePanels.Park(frameOrName)
	local f = FrameOf(frameOrName)
	if not f or type(f.SetPoint) ~= "function" then
		return false
	end
	if not hookedPoint[f] and type(_G.hooksecurefunc) == "function" then
		hookedPoint[f] = true
		_G.hooksecurefunc(f, "SetPoint", function(self)
			if moving[self] or not parked[self] then
				return
			end
			-- The game placed the parked window: keep that spot and send the window off screen again.
			SaveSpot(self)
			MoveOff(self)
		end)
		if type(f.SetAllPoints) == "function" then
			_G.hooksecurefunc(f, "SetAllPoints", function(self)
				if moving[self] or not parked[self] then
					return
				end
				MoveOff(self)
			end)
		end
		if type(f.SetClampedToScreen) == "function" then
			_G.hooksecurefunc(f, "SetClampedToScreen", function(self, clamped)
				if moving[self] or not parked[self] then
					return
				end
				if clamped then
					restoreClamp[self] = true
					MoveOff(self)
				end
			end)
		end
	end
	if not parked[f] then
		parked[f] = true
		SaveSpot(f)
		SaveClamp(f)
	end
	ClearLegacyHide(f)
	MoveOff(f)
	NotifyChanged(f)
	return true
end

--- Puts a parked window back where the game last placed it (a default spot when it never placed it).
---@param frameOrName table|string
---@return boolean restored false when it was not parked
function NativePanels.Unpark(frameOrName)
	local f = FrameOf(frameOrName)
	if not f or not parked[f] then
		return false
	end
	parked[f] = nil
	ClearLegacyHide(f)
	local s = restoreAt[f]
	local prevClamp = restoreClamp[f]
	restoreClamp[f] = nil
	moving[f] = true
	f:ClearAllPoints()
	if s and s.point then
		f:SetPoint(s.point, s.rel or _G.UIParent, s.relPoint or s.point, s.x or 0, s.y or 0)
	else
		f:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", LEFT_X, LEFT_Y)
	end
	if prevClamp ~= nil and type(f.SetClampedToScreen) == "function" then
		f:SetClampedToScreen(prevClamp)
	end
	moving[f] = nil
	Agio.Log("info", "native", "panels.unpark", "Blizzard window back on screen", {
		frame = type(f.GetName) == "function" and f:GetName() or nil, saved = s ~= nil,
	})
	NotifyChanged(f)
	return true
end

--- Whether Agio has a Blizzard window parked.
---@param frameOrName table|string
---@return boolean
function NativePanels.IsParked(frameOrName)
	local f = FrameOf(frameOrName)
	return f ~= nil and parked[f] == true and type(f.IsShown) == "function" and f:IsShown() == true
end

local function IsParked(name)
	return NativePanels.IsParked(name)
end

--- True while a Blizzard window that Agio replaced still holds the left slot.
---@return boolean
function NativePanels.LeftSlotHeld()
	for i = 1, #PARKABLE do
		if IsParked(PARKABLE[i]) then
			return true
		end
	end
	return false
end

--- Moves the shown native windows into the left slot when a parked window holds it. Never in combat.
---@return number moved
function NativePanels.Apply()
	if InCombat() or not NativePanels.LeftSlotHeld() then
		return 0
	end
	local moved = 0
	for i = 1, #MOVABLE do
		local f = _G[MOVABLE[i]]
		if f and type(f.IsShown) == "function" and f:IsShown() and type(f.SetPoint) == "function" then
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", LEFT_X, LEFT_Y)
			moved = moved + 1
		end
	end
	if moved > 0 then
		Agio.Log("debug", "native", "panels.left", "Native windows moved to the left slot", { moved = moved })
	end
	return moved
end

local function ReenforceParked()
	for i = 1, #PARKABLE do
		local f = _G[PARKABLE[i]]
		if f and parked[f] and type(f.IsShown) == "function" and f:IsShown() then
			local clamped = type(f.IsClampedToScreen) == "function" and f:IsClampedToScreen() == true
			local _, _, _, x, y = f:GetPoint(1)
			if clamped or x ~= OFF_X or y ~= OFF_Y then
				if clamped then
					restoreClamp[f] = true
				end
				MoveOff(f)
			end
		end
	end
end

local function ApplyLater()
	local run = function()
		Agio.SafeCall("native", "panels.reenforce", ReenforceParked)
		Agio.SafeCall("native", "panels.apply", NativePanels.Apply)
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		-- Blizzard positions a window right after showing it: run after that, and once more for slow layouts.
		_G.C_Timer.After(0.05, run)
		_G.C_Timer.After(0.4, run)
	else
		run()
	end
end

local hooked = false
local function Install()
	if hooked then
		return
	end
	hooked = true
	if type(_G.hooksecurefunc) == "function" then
		if type(_G.UpdateUIPanelPositions) == "function" then
			_G.hooksecurefunc("UpdateUIPanelPositions", function()
				Agio.SafeCall("native", "panels.layout", NativePanels.Apply)
			end)
		end
		if type(_G.ToggleProfessionsBook) == "function" then
			_G.hooksecurefunc("ToggleProfessionsBook", ApplyLater)
		end
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	for _, ev in ipairs({ "TRADE_SKILL_SHOW", "AUCTION_HOUSE_SHOW", "MAIL_SHOW" }) do
		Agio.Events.RegisterWoWEvent(ev, ApplyLater)
	end
end

if Agio.OnReady then
	Agio.OnReady(Install)
end

return NativePanels
