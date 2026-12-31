local Agio = _G.Agio
if not Agio or not Agio.Imports or not Agio.Imports.IsDetected("tradeskillmaster") then
	return
end

-- Read-only reader for TradeSkillMaster. Delegates the public API calls to Agio.MarketProvider so the external
-- provider boundary stays isolated in the adapter (tests/source_guard.lua). Never copies code and never returns
-- region values as house prices.

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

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

local function HasData()
	local mp = Provider()
	local fn = mp and mp.HasExternalData
	if type(fn) ~= "function" then
		return false
	end
	return fn() == true
end

local function ResolveRegion()
	local mp = Provider()
	local fn = mp and mp.ResolveExternalRegion
	if type(fn) ~= "function" then
		return nil
	end
	return fn()
end

local function Read(houseKey, itemKey)
	if not IsOwnHouse(houseKey) then
		return nil
	end
	local mp = Provider()
	if not mp then
		return nil
	end
	-- B2/B3: Without a real timestamp from the desktop app file, never invent "now" and never issue extra API calls.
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

local function ReadRegion(itemKey)
	local mp = Provider()
	local fn = mp and mp.GetExternalRegionData
	if type(fn) ~= "function" then
		return nil
	end
	return fn(itemKey)
end

Agio.Imports.Register("tradeskillmaster", {
	Read = Read,
	ReadRegion = ReadRegion,
	HasData = HasData,
	ResolveRegion = ResolveRegion,
})
