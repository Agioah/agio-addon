-- Offline tests for the optional external desktop-app fallback inside Agio.MarketProvider.
return function(ctx)
	local Test, AssertEq = ctx.Test, ctx.AssertEq
	local Bridge = Agio.MarketProvider

	local HOUSE, REGION = "Normal-Horde", "Forever-US"
	local API = string.char(84, 83, 77) .. "_API"

	-- A block as the desktop app writes it: the numbers in base 32, the ids and the item strings as they are.
	local DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUV"
	local function Base32(n)
		local out = ""
		repeat
			local d = n % 32
			out = DIGITS:sub(d + 1, d + 1) .. out
			n = math.floor(n / 32)
		until n == 0
		return out
	end
	local function Block(downloadTime, fields, rows)
		local names, data = { '"itemString"' }, {}
		for i = 1, #fields do
			names[#names + 1] = '"' .. fields[i] .. '"'
		end
		for i = 1, #rows do
			local cells = { type(rows[i][1]) == "string" and ('"' .. rows[i][1] .. '"') or tostring(rows[i][1]) }
			for c = 2, #rows[i] do
				cells[c] = Base32(rows[i][c])
			end
			data[i] = "{" .. table.concat(cells, ",") .. "}"
		end
		return "return {downloadTime=" .. downloadTime .. ",fields={" .. table.concat(names, ",") .. "},data={"
			.. table.concat(data, ",") .. "}}"
	end
	local DATA = { "minBuyout", "numAuctions", "marketValueRecent" }
	local SALE = { "regionSale", "regionSoldPerDay", "regionSalePercent" }

	-- Runs `body` as a Horde character of the Normal house in the US, with no other price addon. Login(false) forgets who the
	-- character is, as before the login. Everything is restored, also after an error.
	local function WithCharacter(body)
		local names = { "C_GameRules", "GetCVar", "C_CVar", "C_AddOns", "IsAddOnLoaded", API }
		local before = {}
		for i = 1, #names do
			before[names[i]] = rawget(_G, names[i])
		end
		local getCurrent = Agio.Characters.GetCurrent
		local known = true
		local ok, err = pcall(function()
			_G.C_GameRules, _G.C_CVar, _G.C_AddOns, _G[API] = nil, nil, nil, nil
			_G.IsAddOnLoaded = function() return false end
			_G.GetCVar = function(name) return name == "Portal" and "US" or nil end
			Agio.Characters.GetCurrent = function()
				return known and { faction = "Horde", realm = "Normal" } or {}
			end
			Bridge.ResetForTests()
			body(function(value)
				known = value
				Bridge.RefreshScopes()
			end)
		end)
		Agio.Characters.GetCurrent = getCurrent
		for i = 1, #names do
			_G[names[i]] = before[names[i]]
		end
		Bridge.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	Test("Desktop-app data: only the character's house is read, whatever loads first", function()
		WithCharacter(function(Login)
			Login(false)
			local ingest = Bridge.IngestExternalAppData
			ingest("AUCTIONDB_NON_COMMODITY_DATA", "PvP-Horde", Block(1728000000, DATA, { { 13468, 111, 1, 112 }, { 999, 5, 1, 5 } }))
			ingest("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728000000, DATA, { { 13468, 222, 2, 223 } }))
			ingest("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Alliance", Block(1728090000, DATA, { { 13468, 333, 3, 334 } }))
			ingest("AUCTIONDB_NON_COMMODITY_DATA", "Roleplay PvP-Horde", Block(1728000000, DATA, { { 13468, 444, 4, 445 } }))
			AssertEq(Bridge.GetItemPrices("i:13468"), nil, "no price while the house is unknown")
			AssertEq(Bridge.GetExternalDownloadTime(), 0, "no download time while the house is unknown")

			Login(true)
			local got = Bridge.GetItemPrices("i:13468")
			AssertEq(got and got.lowest, 222, "the character's house")
			AssertEq(got and got.listings, 2, "its listings")
			AssertEq(Bridge.GetItemPrices("i:999"), nil, "an item of another house has no price")
			AssertEq(Bridge.GetExternalDownloadTime(), 1728000000, "the time of the house, not of a newer one")
			AssertEq(got and got.asOfHour, 480000, "the age of the price")
		end)
	end)

	Test("Desktop-app data: the region gives the sales per day, never a price", function()
		WithCharacter(function()
			local ingest = Bridge.IngestExternalAppData
			AssertEq(ingest("AUCTIONDB_REGION_STAT", REGION, Block(1728000000, { "regionMarketValue" }, { { 13464, 42000 } })), false,
				"the region's average is not kept")
			ingest("AUCTIONDB_REGION_SALE", REGION, Block(1728000000, SALE, { { 13464, 41000, 11410, 5 }, { 2, 0, 0, 0 } }))
			ingest("AUCTIONDB_REGION_SALE", "Forever-HC-US", Block(1728000000, SALE, { { 13464, 1, 99000, 5 } }))
			local got = Bridge.GetItemPrices("i:13464")
			AssertEq(got and got.salesPerDay, 11.41, "units per day, stored times 1000")
			AssertEq(got and (got.lowest or got.typical or got.longTerm), nil, "no price")
			AssertEq(got and got.asOfHour, nil, "no price age")
			AssertEq(Bridge.GetExternalDownloadTime(), 0, "the region has no house price to record")
			AssertEq(Bridge.GetItemPrices("i:2"), nil, "a row of zeros says nothing")
		end)
	end)

	Test("Desktop-app data: the other faction's house has its own prices, the neutral house has none", function()
		WithCharacter(function()
			local ingest = Bridge.IngestExternalAppData
			ingest("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728000000, DATA, { { 13468, 222, 2, 223 } }))
			ingest("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Alliance", Block(1728003600, DATA, { { 13468, 333, 3, 334 }, { 999, 5, 1, 6 } }))
			ingest("AUCTIONDB_NON_COMMODITY_DATA", "PvP-Alliance", Block(1728007200, DATA, { { 13468, 1, 1, 1 } }))
			local horde = Bridge.GetHouseItemPrices("horde", "i:13468")
			local alliance = Bridge.GetHouseItemPrices("alliance", "i:13468")
			AssertEq(horde and horde.lowest, 222, "the own house")
			AssertEq(alliance and alliance.lowest, 333, "the other faction's house, same ruleset")
			AssertEq(alliance and alliance.asOfHour, 480001, "with its own age")
			AssertEq(Bridge.GetHouseItemPrices("neutral", "i:13468"), nil, "the file has no neutral house")
			AssertEq(Bridge.GetItemPrices("i:999"), nil, "an item only the other house has is not a price of the own one")
			AssertEq(Bridge.GetExternalDownloadTime(), 1728000000, "nor its time")
		end)
	end)

	Test("Desktop-app data: another item level never gives its price to the plain item", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728000000, DATA, {
				{ 285282, 500, 1, 500 }, { "i:285282::i1", 9000, 1, 9000 }, { "i:169434::i45", 310, 1, 420 }, { "p:138:i25", 99, 1, 99 },
			}))
			local got = Bridge.GetItemPrices("i:285282")
			AssertEq(got and got.lowest, 500, "the plain item keeps its price")
			AssertEq(Bridge.GetItemPrices("i:169434"), nil, "an item with only a variant has no price")
			AssertEq(Bridge.GetItemPrices("i:285282:77"), nil, "a random enchant is another item")
			AssertEq(#Bridge.GetExternalItemKeys(), 1, "one item")
		end)
	end)

	Test("Desktop-app data: a price above the 32-bit range is read whole", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728000000, DATA, { { 13468, 99999999999, 1, 1 } }))
			local got = Bridge.GetItemPrices("i:13468")
			AssertEq(got and got.lowest, 99999999999, "copper")
		end)
	end)

	Test("Desktop-app data: an item without a price of the house asks the other addon", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728000000, DATA, { { 13468, 222, 2, 223 } }))
			Bridge.IngestExternalAppData("AUCTIONDB_REGION_SALE", REGION, Block(1728000000, SALE, { { 13464, 1, 2500, 5 } }))
			local asked = {}
			_G[API] = {
				GetCustomPriceValue = function(source, item)
					asked[item] = true
					return source == "DBMarket" and 777 or nil
				end,
			}
			AssertEq(Bridge.GetItemPrices("i:13468").typical, 223, "the file has the price")
			AssertEq(asked["i:13468"], nil, "so the addon is not asked")
			local got = Bridge.GetItemPrices("i:13464")
			AssertEq(got and got.typical, 777, "the addon's price of the house")
			AssertEq(got and got.salesPerDay, 2.5, "with the region's demand")
		end)
	end)

	Test("External compatibility bridge installs when absent and respects an existing addon", function()
		local surfaceKey = string.char(84, 83, 77) .. "_API"
		local prev = _G[surfaceKey]
		local prevIsLoaded = _G.IsAddOnLoaded
		local prevCAddOns = _G.C_AddOns
		local ok, err = pcall(function()
			_G[surfaceKey] = nil
			_G.IsAddOnLoaded = function() return false end
			_G.C_AddOns = nil

			AssertEq(Bridge.InstallExternalApiBridge(), true, "bridge installed when absent")
			AssertEq(type(_G[surfaceKey]), "table", "surface created")
			AssertEq(_G[surfaceKey]._isAgioBridge, true, "marker set")
			AssertEq(_G[surfaceKey].ToItemString(13468), "i:13468", "ToItemString works")
			AssertEq(_G[surfaceKey].IsCustomPriceValid("DBMarket"), true, "DBMarket valid")
			AssertEq(_G[surfaceKey].IsCustomPriceValid("invalid"), false, "invalid rejected")

			local real = { _isAgioBridge = nil }
			_G[surfaceKey] = real
			AssertEq(Bridge.InstallExternalApiBridge(), false, "bridge skipped when real surface exists")
			AssertEq(_G[surfaceKey], real, "real surface untouched")
		end)
		_G[surfaceKey] = prev
		_G.IsAddOnLoaded = prevIsLoaded
		_G.C_AddOns = prevCAddOns
		if prevAhOpen and gate and gate.SetAHOpen then
			gate.SetAHOpen(true)
		end
		if not ok then
			error(err, 0)
		end
	end)

	Test("External desktop-app keys feed GetAllItemKeys and RunPassiveScanSync into PriceLatest and History365", function()
		local gate = Agio.AH and Agio.AH.Gate
		local prevAhOpen = gate and gate.IsAHOpen and gate.IsAHOpen() or false
		if gate and gate.SetAHOpen then
			gate.SetAHOpen(false)
		end
		local ok, err = pcall(WithCharacter, function()
			Bridge.ResetForTests()
			if Agio.AuctionScanner and Agio.AuctionScanner.ResetForTests then
				Agio.AuctionScanner.ResetForTests()
			end
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1727913600, DATA, { { 13468, 140000, 12, 150000 }, { 13464, 42000, 1, 42000 } }))
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_SCAN_STAT", HOUSE, Block(1727913600, { "marketValue" }, { { 13468, 155000 } }))
			local keys = Bridge.GetAllItemKeys()
			AssertEq(#keys, 2, "two deduplicated external keys returned")
			AssertEq(keys[1], "i:13464", "first sorted key")
			AssertEq(keys[2], "i:13468", "second sorted key")

			local series = Bridge.GetActiveSeriesId and Bridge.GetActiveSeriesId()
			if series and Agio.AuctionScanner and Agio.AuctionScanner.RunPassiveScanForTests then
				if Agio.History365 and Agio.History365.MarkViewed then
					Agio.History365.MarkViewed("i:13468", 20000)
				end
				if Agio.HistoryStore and Agio.HistoryStore.MarkRelevant then
					Agio.HistoryStore.MarkRelevant("i:13468")
				end
				local res = Agio.AuctionScanner.RunPassiveScanForTests(20005)
				AssertEq(res and res.recorded, 0, "the passive scan never dates an old file with today")
				local ingested = Agio.AuctionScanner.RunExternalIngestForTests()
				AssertEq(ingested and ingested.recorded, 2, "the file's own day has both items")
				AssertEq(ingested and ingested.day, 19999, "the day of the file")
				if Agio.PriceLatest and Agio.PriceLatest.Get then
					local latest = Agio.PriceLatest.Get("i:13468")
					AssertEq(latest and latest.typical, 155000, "PriceLatest updated from external app")
				end
				if Agio.History365 and Agio.History365.GetSeries then
					local hist = Agio.History365.GetSeries("i:13468", "14D", 20000)
					AssertEq(type(hist) == "table" and #hist >= 1, true, "History365 recorded relevant external item")
				end
			end
		end)
		Bridge.ResetForTests()
		if Agio.AuctionScanner and Agio.AuctionScanner.ResetForTests then
			Agio.AuctionScanner.ResetForTests()
		end
		if prevAhOpen and gate and gate.SetAHOpen then
			gate.SetAHOpen(true)
		end
		if not ok then
			error(err, 0)
		end
	end)

	Test("Desktop-app data: the blocks of one house merge into one row per item", function()
		WithCharacter(function()
			local ingest = Bridge.IngestExternalAppData
			AssertEq(ingest("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728003600, DATA, { { 13468, 1000, 2, 2000 }, { 13464, 7, 1, 8 } })), true, "kept")
			ingest("AUCTIONDB_NON_COMMODITY_SCAN_STAT", HOUSE, Block(1728000000, { "marketValue" }, { { 13468, 2500 } }))
			ingest("AUCTIONDB_NON_COMMODITY_HISTORICAL", HOUSE, Block(1728000000, { "historical" }, { { 13468, 3000 } }))
			ingest("AUCTIONDB_COMMODITY_DATA", REGION, Block(1728000000, DATA, { { 765, 12, 9, 13 } }))
			AssertEq(ingest("APP_INFO", "Global", "return {}"), false, "a block that is not a price")
			AssertEq(ingest("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, nil), false, "a block without data")
			ingest("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, "return {downloadTime=9999999999}")

			local got = Bridge.GetItemPrices("i:13468")
			AssertEq(got and got.lowest, 1000, "minBuyout")
			AssertEq(got and got.typical, 2500, "marketValue")
			AssertEq(got and got.recent, 2000, "marketValueRecent")
			AssertEq(got and got.longTerm, 3000, "historical")
			AssertEq(got and got.listings, 2, "numAuctions")
			AssertEq(got and got.source, "provider", "source")
			AssertEq(Bridge.GetItemPrices("i:13464").typical, 8, "the recent value when there is no market value")
			AssertEq(Bridge.GetItemPrices("i:765").lowest, 12, "a commodity of the region-wide house")
			AssertEq(Bridge.GetExternalDownloadTime(), 1728003600, "the newest price block; a broken one does not count")
		end)
	end)

	Test("Global AppHelper hook forwards to existing handler and ingests payloads", function()
		local hookKey = string.char(84, 83, 77) .. "_APPHELPER_LOAD_DATA"
		local prev = rawget(_G, hookKey)
		local forwarded = 0
		local ok, err = pcall(WithCharacter, function()
			Bridge.ResetForTests()
			_G[hookKey] = function()
				forwarded = forwarded + 1
			end
			Bridge.InstallExternalAppHook()
			_G[hookKey]("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Horde",
				Block(1728003600, DATA, { { 13464, 100, 5, 180 } }))
			AssertEq(forwarded, 1, "existing handler still called")
			local got = Bridge.GetItemPrices("i:13464")
			AssertEq(got and got.lowest, 100, "hook ingested payload")
		end)
		_G[hookKey] = prev
		Bridge.ResetForTests()
		if prevAhOpen and gate and gate.SetAHOpen then
			gate.SetAHOpen(true)
		end
		if not ok then
			error(err, 0)
		end
	end)

	Test("downloadTime-tracked ingestion deduplicates and coexists with user scans", function()
		local gate = Agio.AH and Agio.AH.Gate
		local prevAhOpen = gate and gate.IsAHOpen and gate.IsAHOpen() or false
		if gate and gate.SetAHOpen then
			gate.SetAHOpen(false)
		end
		local ok, err = pcall(WithCharacter, function()
			Bridge.ResetForTests()
			if Agio.AuctionScanner and Agio.AuctionScanner.ResetForTests then
				Agio.AuctionScanner.ResetForTests()
			end
			if not (Agio.AuctionScanner and Agio.AuctionScanner.RunExternalIngestForTests and Agio.History365) then
				return
			end

			local dl1 = 1728000000 -- 2024-10-04 00:00:00 UTC -> day 20000, hour 480000
			local day1 = math.floor(dl1 / 86400)
			Bridge.IngestExternalAppData("AUCTIONDB_COMMODITY_DATA", REGION,
				[[return {downloadTime=1728000000,fields={"itemString","minBuyout","numAuctions","marketValueRecent"},data={{13468,1000,3,2000}}}]])
			Agio.History365.MarkViewed("i:13468", day1)

			local r1 = Agio.AuctionScanner.RunExternalIngestForTests()
			AssertEq(r1.skipped, false, "first ingest ran")
			AssertEq(r1.recorded, 1, "recorded 1 item")

			local r2 = Agio.AuctionScanner.RunExternalIngestForTests()
			AssertEq(r2.skipped, true, "same downloadTime skipped")
			AssertEq(r2.reason, "already_ingested", "deduplicated by downloadTime")

			-- User scan on the same day writes totalQty & listings
			Agio.History365.RecordScan("i:13468", 900, 45, 7, day1)

			-- Newer downloadTime (next hour) updates hourly & daily mkt while preserving user scan qty/listings
			Bridge.IngestExternalAppData("AUCTIONDB_COMMODITY_DATA", REGION,
				[[return {downloadTime=1728003600,fields={"itemString","minBuyout","numAuctions","marketValueRecent"},data={{13468,1100,4,2500}}}]])
			local r3 = Agio.AuctionScanner.RunExternalIngestForTests()
			AssertEq(r3.skipped, false, "newer downloadTime ingested")
			AssertEq(r3.recorded, 1, "recorded updated item")

			local latest = Agio.PriceLatest.Get("i:13468")
			AssertEq(latest and latest.totalQty, 45, "user scan totalQty preserved")
			AssertEq(latest and latest.listings, 7, "user scan listings preserved")
			AssertEq(latest and latest.typical, tonumber("2500", 32), "newer marketValueRecent updated")
		end)
		Bridge.ResetForTests()
		if Agio.AuctionScanner and Agio.AuctionScanner.ResetForTests then
			Agio.AuctionScanner.ResetForTests()
		end
		if prevAhOpen and gate and gate.SetAHOpen then
			gate.SetAHOpen(true)
		end
		if not ok then
			error(err, 0)
		end
	end)
end
