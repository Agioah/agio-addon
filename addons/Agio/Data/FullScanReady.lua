-- Full Scan ready notice: remembers when the next Full Scan cooldown ends (AgioDB.fullScanReadyAt) and shows one info
-- toast when it is due, if fullScanReadyNotice is enabled, the Auction House is closed and the player is out of combat.
local Agio = _G.Agio or {}
_G.Agio = Agio

local FullScanReady = {}
Agio.FullScanReady = FullScanReady

local TEXT_NS = "fullscan_ready"
local MAX_LATE_SEC = 900

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register(TEXT_NS, {
		ready = {
			es = "Ya puedes hacer otro Full Scan.",
			en = "You can run another Full Scan now.",
		},
	})
end

local timerGen = 0
local loginArmed = false
local waitingCombat = false
local eventsRegistered = false

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

local function InCombat()
	return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() == true
end

local function IsAHOpen()
	local gate = Agio.AH and Agio.AH.Gate
	return gate ~= nil and type(gate.IsAHOpen) == "function" and gate.IsAHOpen() == true
end

local function IsNoticeOn()
	return Agio.Config ~= nil and type(Agio.Config.Get) == "function" and Agio.Config.Get("fullScanReadyNotice") == true
end

local function GetDB()
	if type(Agio.db) == "table" then
		return Agio.db
	end
	if type(_G.AgioDB) == "table" then
		return _G.AgioDB
	end
	return nil
end

local function ClearStamp()
	local db = GetDB()
	if db then
		db.fullScanReadyAt = nil
	end
end

local function SetStamp(readyAt)
	local db = GetDB()
	if db then
		db.fullScanReadyAt = readyAt
	end
end

local function GetStamp()
	local db = GetDB()
	if not db then
		return nil
	end
	local val = tonumber(db.fullScanReadyAt)
	if val and val > 0 then
		return val
	end
	return nil
end

local function LogReady(shown, reason)
	if type(Agio.Log) == "function" then
		Agio.Log("info", "scanner", "fullscan.ready", "Full Scan ready check completed", {
			shown = shown == true,
			reason = reason,
		})
	end
end

local function CheckDue(readyAt, fromCombat)
	if not fromCombat then
		waitingCombat = false
	end
	local now = NowSec()
	if now - readyAt > MAX_LATE_SEC then
		waitingCombat = false
		ClearStamp()
		LogReady(false, "too_late")
		return
	end
	if not IsNoticeOn() then
		waitingCombat = false
		ClearStamp()
		LogReady(false, "disabled")
		return
	end
	if IsAHOpen() then
		waitingCombat = false
		ClearStamp()
		LogReady(false, "ah_open")
		return
	end
	if InCombat() then
		waitingCombat = true
		LogReady(false, "combat")
		return
	end
	waitingCombat = false
	ClearStamp()
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		local text = Agio.Strings and Agio.Strings.T(TEXT_NS, "ready") or "ready"
		Agio.Kit.Notify(text, "info")
	end
	LogReady(true, "shown")
end

--- Schedules the Full Scan ready notice for `readyAt` (unix seconds). A newer Arm replaces the older timer.
---@param readyAt number
function FullScanReady.Arm(readyAt)
	local target = tonumber(readyAt)
	if not target or target <= 0 then
		return
	end
	timerGen = timerGen + 1
	waitingCombat = false
	SetStamp(target)
	local gen = timerGen
	local delay = math.max(0, target - NowSec())
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(delay, function()
			if gen ~= timerGen then
				return
			end
			Agio.SafeCall("scanner", "fullscan.ready.timer", CheckDue, target, false)
		end)
	end
end

local function OnLogin()
	if loginArmed then
		return
	end
	loginArmed = true
	local stamp = GetStamp()
	if stamp then
		FullScanReady.Arm(stamp)
	end
end

local function OnRegenEnabled()
	if not waitingCombat then
		return
	end
	local stamp = GetStamp()
	if not stamp then
		waitingCombat = false
		return
	end
	CheckDue(stamp, true)
end

if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" and not eventsRegistered then
	eventsRegistered = true
	Agio.Events.RegisterWoWEvent("PLAYER_ENTERING_WORLD", OnLogin)
	Agio.Events.RegisterWoWEvent("PLAYER_REGEN_ENABLED", OnRegenEnabled)
end

function FullScanReady.ResetForTests()
	timerGen = timerGen + 1
	loginArmed = false
	waitingCombat = false
end

return FullScanReady
