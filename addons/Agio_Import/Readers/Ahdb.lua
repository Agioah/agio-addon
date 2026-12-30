local Agio = _G.Agio
if not Agio or not Agio.Imports or not Agio.Imports.IsDetected("ahdb") then
	return
end

-- Read-only reader for AuctionDB (AHDB) saved prices. Never copies or caches the other addon's tables.

local HOUSE_NAMES = {
	horde = "Horde",
	alliance = "Alliance",
	neutral = "Neutral",
}

local RULESET_NAMES = {
	normal = "pve",
	pvp = "pvp",
	roleplay = "rp",
	roleplay_pvp = "rp-pvp",
	hardcore = "hardcore",
}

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

local function ResolveHouseKey(houseKey)
	local house = HOUSE_NAMES[houseKey]
	if not house then
		return nil
	end
	local mp = Agio.MarketProvider
	if not mp or type(mp.GetActiveRegionRuleset) ~= "function" then
		return nil
	end
	local scope = mp.GetActiveRegionRuleset()
	if type(scope) ~= "string" then
		return nil
	end
	local region, ruleset = scope:match("^([^.]+)%.(.+)$")
	if not region or not ruleset then
		return nil
	end
	local ahdbRuleset = RULESET_NAMES[ruleset]
	if not ahdbRuleset then
		return nil
	end
	local ahdbRegion = (region == "us") and "na" or region
	return ahdbRegion .. "-forever-" .. ahdbRuleset .. " " .. house
end

local function GetHouseTable(houseKey)
	local saved = rawget(_G, "AuctionDBForeverSaved")
	if saved == nil then
		return nil, nil
	end
	if type(saved) ~= "table" then
		return nil, "format"
	end
	local houses = saved.houses
	if houses == nil then
		return nil, nil
	end
	if type(houses) ~= "table" then
		return nil, "format"
	end
	local fullKey = ResolveHouseKey(houseKey)
	if not fullKey then
		return nil, nil
	end
	local houseTable = houses[fullKey]
	if houseTable == nil then
		return nil, nil
	end
	if type(houseTable) ~= "table" then
		return nil, "format"
	end
	return houseTable, nil
end

local function ParseToken(tok)
	if type(tok) ~= "string" or tok == "" then
		return nil
	end
	local s1, s2, s3, s4, s5 = tok:match("^([^,]+),([^,]+),([^,]+),([^,]+),?([^,]*)$")
	if not s1 then
		return nil
	end
	if s5 ~= "" then
		if s5:find(",", 1, true) or tonumber(s5) == nil then
			return nil
		end
	end
	local ts = tonumber(s1)
	local mn = tonumber(s2)
	local md = tonumber(s3)
	local qty = tonumber(s4)
	if not ts or not mn or not md or not qty then
		return nil
	end
	return ts, mn, md, qty
end

local function Positive(v)
	return (v and v > 0) and v or nil
end

local badEntries = 0
local badEntryWarned = false

local function NoteBadEntry(reason)
	badEntries = badEntries + 1
	if not badEntryWarned then
		badEntryWarned = true
		if Agio.Log then
			Agio.Log("warn", "imports", "ahdb.entry.malformed", "Skipped malformed AHDB item entry", {
				reason = reason,
				count = badEntries,
			})
		end
	end
end

local function ReadLastFromMap(tbl, itemID)
	if tbl == nil then
		return nil, nil
	end
	if type(tbl) ~= "table" then
		return nil, "format"
	end
	local raw = tbl[itemID]
	if raw == nil then
		return nil, nil
	end
	if type(raw) ~= "string" then
		NoteBadEntry("entry_type")
		return nil, nil
	end
	if raw == "" then
		return nil, nil
	end
	-- The greedy ".*" goes to the end first, so only the last entry is looked at (this runs for thousands of items).
	local last = raw:match("^.*%s(%S+)$") or raw
	local ts, mn, md, qty = ParseToken(last)
	if not ts then
		NoteBadEntry("bad_token")
		return nil, nil
	end
	return {
		lowest = Positive(mn),
		median = Positive(md),
		quantity = Positive(qty),
		at = ts,
	}, nil
end

local function Read(houseKey, itemKey)
	local itemID = ParsePlainItemID(itemKey)
	if not itemID then
		return nil
	end
	local houseTable, err = GetHouseTable(houseKey)
	if err then
		return nil, err
	end
	if not houseTable then
		return nil
	end
	local row, rowErr = ReadLastFromMap(houseTable.items, itemID)
	if rowErr then
		return nil, rowErr
	end
	if row then
		return row
	end
	local dailyRow, dailyErr = ReadLastFromMap(houseTable.daily, itemID)
	if dailyErr then
		return nil, dailyErr
	end
	return dailyRow
end

local function LowerMedian(list)
	local n = #list
	if n == 0 then
		return nil
	end
	table.sort(list)
	return list[math.floor((n + 1) / 2)]
end

local function SortPoints(map)
	local keys = {}
	for k in pairs(map) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	local out = {}
	for i = 1, #keys do
		out[i] = map[keys[i]]
	end
	return out
end

local function ReadPoints(houseKey, itemKey)
	local itemID = ParsePlainItemID(itemKey)
	if not itemID then
		return nil
	end
	local houseTable, err = GetHouseTable(houseKey)
	if err then
		return nil, err
	end
	if not houseTable then
		return nil
	end
	local itemsMap = houseTable.items
	local dailyMap = houseTable.daily
	if itemsMap ~= nil and type(itemsMap) ~= "table" then
		return nil, "format"
	end
	if dailyMap ~= nil and type(dailyMap) ~= "table" then
		return nil, "format"
	end

	local rawItems = itemsMap and itemsMap[itemID] or nil
	local rawDaily = dailyMap and dailyMap[itemID] or nil
	if rawItems ~= nil and type(rawItems) ~= "string" then
		NoteBadEntry("entry_type")
		rawItems = nil
	end
	if rawDaily ~= nil and type(rawDaily) ~= "string" then
		NoteBadEntry("entry_type")
		rawDaily = nil
	end
	if (not rawItems or rawItems == "") and (not rawDaily or rawDaily == "") then
		return nil
	end

	local dailyByKey = {}
	if rawDaily and rawDaily ~= "" then
		for tok in rawDaily:gmatch("%S+") do
			local ts, mn, md, qty = ParseToken(tok)
			if not ts then
				NoteBadEntry("bad_token")
			else
				local dayKey = math.floor(ts / 86400)
				dailyByKey[dayKey] = {
					key = dayKey,
					lowest = Positive(mn),
					typical = Positive(md),
					quantity = Positive(qty),
				}
			end
		end
	end

	local hourlyByKey = {}
	local rollup = {} -- dayKey -> { mins = {}, meds = {}, qtys = {} }
	if rawItems and rawItems ~= "" then
		for tok in rawItems:gmatch("%S+") do
			local ts, mn, md, qty = ParseToken(tok)
			if not ts then
				NoteBadEntry("bad_token")
			else
				local lowest = Positive(mn)
				local typical = Positive(md)
				local quantity = Positive(qty)
				local hourKey = math.floor(ts / 3600)
				hourlyByKey[hourKey] = {
					key = hourKey,
					lowest = lowest,
					typical = typical,
					quantity = quantity,
				}
				local dayKey = math.floor(ts / 86400)
				if not dailyByKey[dayKey] then
					local bucket = rollup[dayKey]
					if not bucket then
						bucket = { min = nil, meds = {}, qtySum = 0, qtyCount = 0 }
						rollup[dayKey] = bucket
					end
					if lowest and (not bucket.min or lowest < bucket.min) then
						bucket.min = lowest
					end
					if typical then
						bucket.meds[#bucket.meds + 1] = typical
					end
					if quantity then
						bucket.qtySum = bucket.qtySum + quantity
						bucket.qtyCount = bucket.qtyCount + 1
					end
				end
			end
		end
	end

	for dayKey, bucket in pairs(rollup) do
		local qtyAvg = bucket.qtyCount > 0 and math.floor(bucket.qtySum / bucket.qtyCount + 0.5) or nil
		dailyByKey[dayKey] = {
			key = dayKey,
			lowest = bucket.min,
			typical = LowerMedian(bucket.meds),
			quantity = qtyAvg,
		}
	end

	local hourly = SortPoints(hourlyByKey)
	local daily = SortPoints(dailyByKey)
	if #hourly == 0 and #daily == 0 then
		return nil
	end
	return { hourly = hourly, daily = daily }
end

Agio.Imports.Register("ahdb", {
	Read = Read,
	ReadPoints = ReadPoints,
})
