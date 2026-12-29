local Agio = _G.Agio
if not Agio or not Agio.Imports or not Agio.Imports.IsDetected("auctionator") then
	return
end

-- Read-only reader for Auctionator's real Database. Never reads Agio's compatibility bridge, never copies tables.

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

local function ParsePlainItemID(itemKey)
	if type(itemKey) ~= "string" then
		return nil
	end
	local idStr = itemKey:match("^i:(%d+)$")
	if not idStr then
		return nil
	end
	return tonumber(idStr)
end

local function IsOwnHouse(houseKey)
	local AH = Agio.AH
	if not AH or type(AH.PlayerHouseKey) ~= "function" then
		return false
	end
	local own = AH.PlayerHouseKey()
	return own ~= nil and houseKey == own
end

local function GetDbAndBase()
	local root = rawget(_G, "Auctionator")
	if type(root) ~= "table" then
		return nil, nil, nil
	end
	local db = root.Database
	if type(db) ~= "table" then
		return nil, nil, nil
	end
	local constants = root.Constants
	local scanDay0 = type(constants) == "table" and constants.SCAN_DAY_0 or nil
	if type(scanDay0) ~= "number"
		or type(db.GetPrice) ~= "function"
		or type(db.GetPriceAge) ~= "function"
		or type(db.GetPriceHistory) ~= "function" then
		return nil, nil, "format"
	end
	return db, scanDay0, nil
end

local function Read(houseKey, itemKey)
	if not IsOwnHouse(houseKey) then
		return nil
	end
	local itemID = ParsePlainItemID(itemKey)
	if not itemID then
		return nil
	end
	local db, scanDay0, err = GetDbAndBase()
	if err then
		return nil, err
	end
	if not db then
		return nil
	end
	local dbKey = tostring(itemID)
	local price = db:GetPrice(dbKey)
	if type(price) ~= "number" or price <= 0 then
		return nil
	end
	local age = db:GetPriceAge(dbKey)
	if type(age) ~= "number" or age < 0 then
		return nil
	end
	local now = NowSec()
	local at = now
	if age > 0 then
		local todayRawDay = math.floor((now - scanDay0) / 86400)
		local midDay = scanDay0 + (todayRawDay - age) * 86400 + 43200
		at = math.min(now, midDay)
	end
	return {
		lowest = price,
		median = nil,
		quantity = nil,
		at = at,
		houseUncertain = true,
	}
end

local function ReadPoints(houseKey, itemKey)
	if not IsOwnHouse(houseKey) then
		return nil
	end
	local itemID = ParsePlainItemID(itemKey)
	if not itemID then
		return nil
	end
	local db, scanDay0, err = GetDbAndBase()
	if err then
		return nil, err
	end
	if not db then
		return nil
	end
	local history = db:GetPriceHistory(tostring(itemID))
	if type(history) ~= "table" or #history == 0 then
		return nil
	end
	local now = NowSec()
	local byDay = {}
	for i = 1, #history do
		local entry = history[i]
		if type(entry) == "table" and type(entry.rawDay) == "number" then
			local t = math.min(now, scanDay0 + entry.rawDay * 86400 + 43200)
			local dayKey = math.floor(t / 86400)
			if not byDay[dayKey] then
				local lowest = (type(entry.minSeen) == "number" and entry.minSeen > 0) and entry.minSeen or nil
				local qty = (type(entry.available) == "number" and entry.available > 0) and entry.available or nil
				if lowest or qty then
					byDay[dayKey] = {
						key = dayKey,
						lowest = lowest,
						typical = nil,
						quantity = qty,
					}
				end
			end
		end
	end
	local keys = {}
	for k in pairs(byDay) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	if #keys == 0 then
		return nil
	end
	local daily = {}
	for i = 1, #keys do
		daily[i] = byDay[keys[i]]
	end
	return { hourly = {}, daily = daily }
end

Agio.Imports.Register("auctionator", {
	Read = Read,
	ReadPoints = ReadPoints,
})
