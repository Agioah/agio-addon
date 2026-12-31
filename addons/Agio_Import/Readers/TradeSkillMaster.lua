local Agio = _G.Agio
if not Agio or not Agio.Imports or not Agio.Imports.IsDetected("tradeskillmaster") then
	return
end

-- Read-only reader for TradeSkillMaster through the same reader interface as every other source.
-- Delegates API calls to Agio.MarketProvider so the external boundary stays isolated (tests/source_guard.lua).
-- Gives only the own house's lowest and typical price with its real desktop-app date; undated rows return nil.

local function IsOwnHouse(houseKey)
	local AH = Agio.AH
	if not AH or type(AH.PlayerHouseKey) ~= "function" then
		return false
	end
	local own = AH.PlayerHouseKey()
	return own ~= nil and houseKey == own
end

local function Provider()
	return Agio.MarketProvider ---@type table|nil
end

local function Read(houseKey, itemKey)
	if not IsOwnHouse(houseKey) then
		return nil
	end
	local mp = Provider()
	if not mp then
		return nil
	end
	local dlTime = (type(mp.GetExternalDownloadTime) == "function" and tonumber(mp.GetExternalDownloadTime())) or 0
	if dlTime <= 0 then
		return nil
	end
	local fn = mp.ReadExternalApiItem
	if type(fn) ~= "function" then
		return nil
	end
	local row = fn(itemKey)
	if type(row) ~= "table" then
		return nil
	end
	row.at = dlTime
	return row
end

Agio.Imports.Register("tradeskillmaster", {
	Read = Read,
})
