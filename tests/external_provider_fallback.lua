-- Offline tests for the optional external desktop-app fallback inside Agio.MarketProvider.
return function(ctx)
	local Test, AssertEq, AssertTrue = ctx.Test, ctx.AssertEq, ctx.AssertTrue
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

	-- The clock of these tests: some hours after the newest file they use, which is so inside the 14-day limit.
	local NOW = 1728010800

	-- Runs `body` as a Horde character of the Normal house in the US, with no other price addon. Login(false) forgets who the
	-- character is, as before the login. Everything is restored, also after an error.
	local function WithCharacter(body)
		local names = { "time", "C_GameRules", "GetCVar", "C_CVar", "C_AddOns", "IsAddOnLoaded", API }
		local before = {}
		for i = 1, #names do
			before[names[i]] = rawget(_G, names[i])
		end
		local historyStore = rawget(_G, "AgioHistoryStore")
		local getCurrent = Agio.Characters.GetCurrent
		local known = true
		local ok, err = pcall(function()
			_G.C_GameRules, _G.C_CVar, _G.C_AddOns, _G[API] = nil, nil, nil, nil
			_G.IsAddOnLoaded = function() return false end
			_G.time = function() return NOW end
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
		_G.AgioHistoryStore = historyStore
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

	Test("Desktop-app data: the other addon is asked for the demand only, and only when nobody else has it (#230)", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728000000, DATA, { { 13468, 222, 2, 223 } }))
			Bridge.IngestExternalAppData("AUCTIONDB_REGION_SALE", REGION, Block(1728000000, SALE, { { 13464, 1, 2500, 5 } }))
			local asked = {}
			_G[API] = {
				GetCustomPriceValue = function(source, item)
					asked[#asked + 1] = item .. " " .. source
					return 777
				end,
			}
			AssertEq(Bridge.GetItemPrices("i:13468").typical, 223, "the file has the price")
			local got = Bridge.GetItemPrices("i:13464")
			AssertEq(got and got.typical, nil, "an undated price of the addon never enters here")
			AssertEq(got and got.salesPerDay, 2.5, "the file has the region's demand")
			AssertEq(#asked, 0, "so the addon is not asked")
			got = Bridge.GetItemPrices("i:13465")
			AssertEq(got and got.salesPerDay, 777, "an item the file does not know: the demand of the addon")
			AssertEq(got and (got.lowest or got.typical or got.longTerm), nil, "and no price")
			AssertEq(table.concat(asked, ","), "i:13465 DBRegionSoldPerDay", "with one call")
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
		if not ok then
			error(err, 0)
		end
	end)

	Test("External desktop-app keys feed GetAllItemKeys and RunPassiveScanSync into PriceLatest and History365", function()
		local gate = Agio.AH.Gate
		AssertTrue(type(gate.IsAHOpen) == "function" and type(gate.SetAHOpen) == "function", "the Auction House gate is loaded")
		local prevAhOpen = gate.IsAHOpen()
		gate.SetAHOpen(false)
		local ok, err = pcall(WithCharacter, function()
			Bridge.ResetForTests()
			Agio.AuctionScanner.ResetForTests()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1727913600, DATA, { { 13468, 140000, 12, 150000 }, { 13464, 42000, 1, 42000 } }))
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_SCAN_STAT", HOUSE, Block(1727913600, { "marketValue" }, { { 13468, 155000 } }))
			local keys = Bridge.GetAllItemKeys()
			AssertEq(#keys, 2, "two deduplicated external keys returned")
			AssertEq(keys[1], "i:13464", "first sorted key")
			AssertEq(keys[2], "i:13468", "second sorted key")

			AssertTrue(Bridge.GetActiveSeriesId() ~= nil, "a series is active under the test character")
			AssertTrue(Agio.AuctionScanner.RunPassiveScanForTests ~= nil, "the passive scan test entry point is loaded")
			AssertTrue(Agio.AuctionScanner.RunExternalIngestForTests ~= nil, "the external ingest test entry point is loaded")
			AssertTrue(Agio.History365 ~= nil and Agio.History365.MarkViewed ~= nil, "History365.MarkViewed is loaded")
			AssertTrue(Agio.HistoryStore ~= nil and Agio.HistoryStore.MarkRelevant ~= nil, "HistoryStore.MarkRelevant is loaded")
			AssertTrue(Agio.PriceLatest ~= nil and Agio.PriceLatest.Get ~= nil, "PriceLatest.Get is loaded")
			AssertTrue(Agio.History365.GetSeries ~= nil, "History365.GetSeries is loaded")

			Agio.History365.MarkViewed("i:13468", 20000)
			Agio.HistoryStore.MarkRelevant("i:13468")
			local res = Agio.AuctionScanner.RunPassiveScanForTests(20005)
			AssertEq(res and res.recorded, 0, "the passive scan never dates an old file with today")
			local ingested = Agio.AuctionScanner.RunExternalIngestForTests()
			AssertEq(ingested and ingested.recorded, 2, "the file's own day has both items")
			AssertEq(ingested and ingested.day, 19999, "the day of the file")
			local latest = Agio.PriceLatest.Get("i:13468")
			AssertEq(latest and latest.typical, 155000, "PriceLatest updated from external app")
			local hist = Agio.History365.GetSeries("i:13468", "14D", 20000)
			AssertEq(type(hist) == "table" and #hist >= 1, true, "History365 recorded relevant external item")
		end)
		Bridge.ResetForTests()
		Agio.AuctionScanner.ResetForTests()
		gate.SetAHOpen(prevAhOpen)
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
			AssertEq(Bridge.GetItemPrices("i:765"), nil, "a commodity price of the region is not a price of the house")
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
		if not ok then
			error(err, 0)
		end
	end)

	Test("Global AppHelper hook is installed again when the external addon loads after Agio (its ADDON_LOADED)", function()
		local hookKey = string.char(84, 83, 77) .. "_APPHELPER_LOAD_DATA"
		local prev = rawget(_G, hookKey)
		local ok, err = pcall(WithCharacter, function()
			Bridge.ResetForTests()
			Bridge.InstallExternalAppHook()
			-- The external addon defines its own global when its files run, after Agio's hook: that replaces the hook.
			_G[hookKey] = function() end
			Agio.Events.FireWoWEventForTests("ADDON_LOADED", "Agio_Mail")
			AssertEq(Bridge.GetItemPrices("i:13464"), nil, "another addon's ADDON_LOADED does not reinstall the hook")
			Agio.Events.FireWoWEventForTests("ADDON_LOADED", string.char(84, 114, 97, 100, 101, 83, 107, 105, 108, 108, 77, 97, 115, 116, 101, 114))
			_G[hookKey]("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Horde",
				Block(1728003600, DATA, { { 13464, 100, 5, 180 } }))
			local got = Bridge.GetItemPrices("i:13464")
			AssertEq(got and got.lowest, 100, "the hook is back: the payload is ingested")
		end)
		_G[hookKey] = prev
		Bridge.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("downloadTime-tracked ingestion deduplicates and coexists with user scans", function()
		local gate = Agio.AH.Gate
		AssertTrue(type(gate.IsAHOpen) == "function" and type(gate.SetAHOpen) == "function", "the Auction House gate is loaded")
		local prevAhOpen = gate.IsAHOpen()
		gate.SetAHOpen(false)
		local ok, err = pcall(WithCharacter, function()
			Bridge.ResetForTests()
			Agio.AuctionScanner.ResetForTests()
			AssertTrue(Agio.AuctionScanner.RunExternalIngestForTests ~= nil, "the external ingest test entry point is loaded")
			AssertTrue(Agio.History365 ~= nil and Agio.History365.MarkViewed ~= nil, "History365.MarkViewed is loaded")

			local dl1 = 1728000000 -- 2024-10-04 00:00:00 UTC -> day 20000, hour 480000
			local day1 = math.floor(dl1 / 86400)
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE,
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
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE,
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
		Agio.AuctionScanner.ResetForTests()
		gate.SetAHOpen(prevAhOpen)
		if not ok then
			error(err, 0)
		end
	end)

	-- The price engine and the history of the tests below. Each item of these tests has its own id, so no other test reads it.
	local PE = Agio.PriceEngine
	local H = Agio.History365

	-- Runs body with Agio Sync present: its pricebook holds `rows` (the Pricebook.Set shape) and its status says that it synced
	-- `ageDays` days ago. Restored after, also after an error.
	local function WithSyncBook(rows, ageDays, body)
		TestPricebook.Set(TestAddonNs, rows)
		TestAddonNs.PricebookClientStatus = { last_sync_unix = _G.time() - ageDays * 86400 }
		local ok, err = pcall(body)
		TestAddonNs.PricebookClientStatus = nil
		TestPricebook.Clear(TestAddonNs)
		if not ok then
			error(err, 0)
		end
	end

	-- A fresh history for the test body (WithCharacter restores the store of the others afterwards), as tests/price_local.lua
	-- starts its own: a stored day is then read as the test writes it.
	local function FreshHistory()
		_G.AgioHistoryStore = nil
		H.ResetLRU()
	end

	Test("Desktop-app market value is aged by its file: an old one is not fresh, without Agio Sync", function()
		WithCharacter(function()
			FreshHistory()
			local today = H.TodayKey()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(_G.time() - 10 * 86400, DATA, { { 13471, 222, 2, 223 } }))
			H.RecordSnapshot("i:13471", nil, 4500, 4200, today)
			local pe = PE.GetPrice("i:13471", today)
			AssertEq(pe.lowest, 222, "the lowest of the file")
			AssertEq(pe.lowestAgeDays, 10, "the lowest is dated by the file")
			AssertEq(pe.typical, 4500, "today's stored value wins over the 10-day-old file")
			AssertEq(pe.typicalSource, "stored", "the stale file is not a fresh provider value")
			AssertEq(pe.longTermSource, "stored", "the stale longTerm is not fresh either")
		end)
	end)

	Test("Desktop-app market value without stored data: its file's age is the age of the market value", function()
		WithCharacter(function()
			FreshHistory()
			local today = H.TodayKey()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(_G.time() - 10 * 86400, DATA, { { 13481, 222, 2, 223 } }))
			local pe = PE.GetPrice("i:13481", today)
			AssertEq(pe.typical, 223, "the file's market value is the last resort")
			AssertEq(pe.typicalSource, "provider", "source")
			AssertEq(pe.typicalAgeDays, 10, "aged by the file, without Agio Sync")
		end)
	end)

	Test("Desktop-app market value is aged by its file: a file of 2 days is fresh and wins", function()
		WithCharacter(function()
			FreshHistory()
			local today = H.TodayKey()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(_G.time() - 2 * 86400, DATA, { { 13472, 222, 2, 223 } }))
			H.RecordSnapshot("i:13472", nil, 4500, 4200, today)
			local pe = PE.GetPrice("i:13472", today)
			AssertEq(pe.typicalAgeDays, 2, "the file's age")
			AssertEq(pe.typical, 223, "a fresh file keeps the provider's market value")
			AssertEq(pe.typicalSource, "provider", "the provider source")
		end)
	end)

	Test("Desktop-app market value is aged by its file even when Agio Sync is present and synced more recently", function()
		WithCharacter(function()
			FreshHistory()
			local today = H.TodayKey()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(_G.time() - 10 * 86400, DATA, { { 13473, 222, 2, 223 } }))
			-- Agio Sync holds another item and synced 1 day ago: its age must not stand for the file's item.
			WithSyncBook({ [99473] = { typical = 1024 } }, 1, function()
				local pe = PE.GetPrice("i:13473", today)
				AssertEq(pe.typical, 223, "the file's market value")
				AssertEq(pe.typicalSource, "provider", "source")
				AssertEq(pe.typicalAgeDays, 10, "the file's age, not the 1 day of Agio Sync")
				AssertEq(pe.lowestAgeDays, 10, "the lowest is dated by the file too")
			end)
		end)
	end)

	Test("Desktop-app data: a price with no date is no price, and it takes no age from Agio Sync (#230)", function()
		WithCharacter(function()
			FreshHistory()
			local today = H.TodayKey()
			_G[API] = {
				GetCustomPriceValue = function(source, item)
					if item ~= "i:13477" then
						return nil
					end
					return ({ DBMinBuyout = 900, DBMarket = 950 })[source]
				end,
			}
			WithSyncBook({ [99477] = { typical = 1024 } }, 1, function()
				local pe = PE.GetPrice("i:13477", today)
				AssertEq(pe.typical, nil, "the API's undated market value")
				AssertEq(pe.lowest, nil, "the API's undated lowest")
				AssertEq(pe.typicalAgeDays, nil, "no price, no age")
			end)
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(0, DATA, { { 13482, 222, 2, 223 } }))
			AssertEq(PE.GetPrice("i:13482", today).lowest, nil, "a file with no date")
		end)
	end)

	Test("Desktop-app file: 14 days are the limit, for the own house and for the other faction's (#230)", function()
		for _, case in ipairs({ { days = 14, counts = true }, { days = 15, counts = false }, { days = 20, counts = false } }) do
			WithCharacter(function()
				FreshHistory()
				local at = NOW - case.days * 86400
				local name = case.days .. " days"
				Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(at, DATA, { { 13483, 222, 2, 223 } }))
				Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Alliance", Block(at, DATA, { { 13483, 333, 2, 334 } }))
				Bridge.IngestExternalAppData("AUCTIONDB_REGION_SALE", REGION, Block(at, SALE, { { 13483, 1, 2500, 5 } }))
				local pe = PE.GetPrice("i:13483", H.TodayKey())
				AssertEq(pe.lowest, case.counts and 222 or nil, name .. ": the lowest")
				AssertEq(pe.typical, case.counts and 223 or nil, name .. ": the market value")
				AssertEq(pe.lowestAgeDays, case.counts and case.days or nil, name .. ": its age")
				AssertEq(pe.salesPerDay, 2.5, name .. ": the demand is no price and stays")
				local own, other = PE.GetHouseQuote("i:13483", "horde"), PE.GetHouseQuote("i:13483", "alliance")
				AssertEq(own and own.lowest, case.counts and 222 or nil, name .. ": the own house")
				AssertEq(other and other.lowest, case.counts and 333 or nil, name .. ": the other house")
				AssertEq(PE.HasMarketData("horde"), case.counts, name .. ": market data of the own house")
				AssertEq(PE.HasMarketData("alliance"), case.counts, name .. ": market data of the other house")
				AssertEq(#Bridge.GetExternalHouseKeys("horde"), case.counts and 1 or 0, name .. ": the items of the house")
			end)
		end
	end)

	Test("Desktop-app file: a region block gives neither a price nor a date to the house (#230)", function()
		WithCharacter(function()
			FreshHistory()
			local ingest = Bridge.IngestExternalAppData
			AssertEq(ingest("AUCTIONDB_COMMODITY_DATA", REGION, Block(NOW, DATA, { { 13484, 55, 1, 66 }, { 13485, 55, 1, 66 } })), false, "not kept")
			ingest("AUCTIONDB_COMMODITY_SCAN_STAT", REGION, Block(NOW, { "marketValue" }, { { 13484, 66 } }))
			ingest("AUCTIONDB_COMMODITY_HISTORICAL", REGION, Block(NOW, { "historical" }, { { 13484, 77 } }))
			local pe = PE.GetPrice("i:13484", H.TodayKey())
			AssertEq(pe.lowest or pe.typical or pe.longTerm, nil, "only region blocks: no price")
			AssertEq(PE.GetHouseQuote("i:13484", "horde"), nil, "nor a quote of the house")
			AssertEq(PE.HasMarketData("horde"), false, "nor market data")
			ingest("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(NOW - 3 * 86400, DATA, { { 13485, 1000, 1, 1100 } }))
			pe = PE.GetPrice("i:13485", H.TodayKey())
			AssertEq(pe.lowest, 1000, "the price of the house block")
			AssertEq(pe.lowestAgeDays, 3, "with the date of the house block")
		end)
	end)

	Test("Agio Sync with only demand for an item: the desktop-app prices fill it and Sync's demand is kept", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728003600, DATA, { { 13474, 222, 2, 223 } }))
			WithSyncBook({ [13474] = { salesPerDay = 3 } }, 1, function()
				local got = Bridge.GetItemPrices("i:13474")
				AssertEq(got and got.lowest, 222, "the desktop-app lowest")
				AssertEq(got and got.typical, 223, "the desktop-app market value")
				AssertEq(got and got.fromApp, true, "the prices are the desktop app's")
				AssertEq(got and got.source, "provider", "source")
				AssertEq(got and got.asOfHour, 480001, "dated by the file")
				AssertEq(got and got.salesPerDay, 3, "Agio Sync's demand is kept")
				AssertEq(TestAddonNs.PricebookData.items.data[13474][4], 3, "the Agio Sync row is not changed")
				AssertEq(TestAddonNs.PricebookData.items.data[13474][1], 0, "the Agio Sync row still has no lowest")
			end)
		end)
	end)

	Test("Agio Sync with a price wins as a whole: no price of the desktop app is mixed into it", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728003600, DATA, { { 13475, 222, 2, 223 } }))
			WithSyncBook({ [13475] = { lowest = 5000 } }, 1, function()
				local got = Bridge.GetItemPrices("i:13475")
				AssertEq(got and got.lowest, 5000, "Agio Sync's lowest")
				AssertEq(got and got.typical, nil, "no market value of the desktop app")
				AssertEq(got and got.fromApp, nil, "not a desktop-app row")
				AssertEq(got and got.source, "provider", "source")
			end)
		end)
	end)

	Test("The own house figures follow the same rule: a Sync row with only listings or demand does not hide the desktop-app prices", function()
		WithCharacter(function()
			Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", HOUSE, Block(1728003600, DATA, { { 13476, 222, 2, 223 }, { 13478, 333, 4, 334 } }))
			WithSyncBook({ [13476] = { listings = 9 }, [13478] = { salesPerDay = 3 } }, 1, function()
				local listed = Bridge.GetHouseItemPrices("horde", "i:13476")
				AssertEq(listed and listed.lowest, 222, "the desktop-app lowest of the own house")
				AssertEq(listed and listed.typical, 223, "the desktop-app market value")
				AssertEq(listed and listed.listings, 2, "the listings of the desktop-app row, not Sync's 9")
				AssertEq(listed and listed.asOfHour, 480001, "dated by the file")

				local demand = Bridge.GetHouseItemPrices("horde", "i:13478")
				AssertEq(demand and demand.lowest, 333, "the desktop-app lowest of the own house")
				AssertEq(demand and demand.salesPerDay, 3, "Agio Sync's demand is kept")
			end)
		end)
	end)

	Test("The own house keeps an Agio Sync row with only listings when the desktop app has no price for the item", function()
		WithCharacter(function()
			WithSyncBook({ [13479] = { listings = 9 } }, 1, function()
				local listed = Bridge.GetHouseItemPrices("horde", "i:13479")
				AssertEq(listed and listed.listings, 9, "Agio Sync's listings stay when there is no other row")
				AssertEq(listed and listed.lowest, nil, "no price")
			end)
		end)
	end)

	Test("Desktop-app price API: the sales per day are the API's own value, never divided", function()
		WithCharacter(function()
			_G[API] = {
				GetCustomPriceValue = function(source, item)
					if item ~= "i:13480" then
						return nil
					end
					return ({ DBMinBuyout = 900, DBRegionSoldPerDay = 7.5 })[source]
				end,
			}
			local got = Bridge.GetItemPrices("i:13480")
			AssertEq(got and got.lowest, nil, "the API's price comes only through Agio.Imports")
			AssertEq(got and got.salesPerDay, 7.5, "units per day as the API gives them")
			AssertEq(got and got.fromApp, true, "a desktop-app row")
			AssertEq(got and got.asOfHour, nil, "undated")
		end)
	end)

	Test("Sales data: Agio Sync's units sold per day alone answer true, and so do the desktop app's (TradeSkillMaster) alone", function()
		local PE = Agio.PriceEngine
		WithCharacter(function()
			PE.ResetForTests()
			AssertEq(PE.HasSalesData(), false, "nothing loaded: no sales data")
			WithSyncBook({ [13474] = { salesPerDay = 3 } }, 1, function()
				Bridge.ResetForTests()
				PE.ResetForTests()
				AssertEq(PE.HasSalesData(), true, "Agio Sync alone")
				AssertEq(#PE.GetTopSellers(), 1, "the ranking lists the item Sync sells")
			end)
			Bridge.ResetForTests()
			PE.ResetForTests()
			AssertEq(PE.HasSalesData(), false, "Agio Sync taken away: no sales data")
			Bridge.IngestExternalAppData("AUCTIONDB_REGION_SALE", REGION, Block(1728000000, SALE, { { 13464, 41000, 11410, 5 } }))
			PE.ResetForTests()
			AssertEq(PE.HasSalesData(), true, "the desktop app alone")
			AssertEq(PE.GetTopSellers()[1] and PE.GetTopSellers()[1].key, "i:13464", "the ranking lists the item the app sells")
		end)
	end)

	-- The item key list (GetAllItemKeys): a build after a data change equals a full build. Added keys are merged into the last
	-- list, a dropped key sorts the list in full, and unchanged data keeps the same list.
	local function ReferenceKeys(rows)
		local out, seen = {}, {}
		for id in pairs(rows) do
			local key = Agio.ItemKey.Normalize(id)
			if key and not seen[key] then
				seen[key] = true
				out[#out + 1] = key
			end
		end
		table.sort(out)
		return out
	end
	local function SameList(a, b)
		if #a ~= #b then
			return false
		end
		for i = 1, #a do
			if a[i] ~= b[i] then
				return false
			end
		end
		return true
	end
	local function PublishBook(rows)
		TestPricebook.Set(TestAddonNs, rows)
		Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "active" })
	end

	Test("Item keys: a build after a data change equals a full build, keys added, dropped or kept", function()
		Bridge.ResetForTests()
		local rows = {}
		for id = 100, 299 do
			rows[id] = { lowest = 10 }
		end
		PublishBook(rows)
		local first = Bridge.GetAllItemKeys()
		AssertTrue(SameList(first, ReferenceKeys(rows)), "the first build is the full list")
		AssertTrue(Bridge.GetAllItemKeys() == first, "unchanged data: the same list, not built again")
		for id = 150, 180 do
			rows[id + 1000] = { lowest = 10 }
		end
		rows[5] = { lowest = 10 }
		rows[9000] = { lowest = 10 }
		PublishBook(rows)
		AssertTrue(SameList(Bridge.GetAllItemKeys(), ReferenceKeys(rows)), "keys added in the middle and at both ends are merged in order")
		for id = 100, 120 do
			rows[id] = nil
		end
		rows[7777] = { lowest = 10 }
		PublishBook(rows)
		AssertTrue(SameList(Bridge.GetAllItemKeys(), ReferenceKeys(rows)), "dropped keys leave the list, the new one is in it")
		rows[7777] = nil
		PublishBook(rows)
		AssertTrue(SameList(Bridge.GetAllItemKeys(), ReferenceKeys(rows)), "a drop alone")
		TestPricebook.Clear(TestAddonNs)
		Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "active" })
		AssertEq(#Bridge.GetAllItemKeys(), 0, "no pricebook, no keys")
		Bridge.ResetForTests()
	end)

	-- The known keys (PriceEngine.GetKnownItemKeys): the union of the pricebook keys and the latest-price keys, sorted once.
	-- The same two lists give the same array; a write to either gives the union again (no stale list).
	Test("Known keys: the union of the pricebook and the latest prices, sorted; a write to either gives the union again", function()
		Bridge.ResetForTests()
		local series = Bridge.GetActiveSeriesId and Agio.MarketProvider.GetActiveSeriesId()
		local rows = {}
		for id = 100, 199 do
			rows[id] = { lowest = 10 }
		end
		PublishBook(rows)
		local function Union(latest)
			local all = {}
			for _, k in ipairs(ReferenceKeys(rows)) do all[#all + 1] = k end
			for _, k in ipairs(latest) do all[#all + 1] = k end
			local out, seen = {}, {}
			for _, k in ipairs(all) do
				if not seen[k] then
					seen[k] = true
					out[#out + 1] = k
				end
			end
			table.sort(out)
			return out
		end
		local function Latest()
			return Agio.PriceLatest.Keys()
		end
		Agio.PriceLatest.Put(series, "i:150", { day = 100, lowest = 10 })
		Agio.PriceLatest.Put(series, "i:5000", { day = 100, lowest = 10 })
		Agio.PriceLatest.Put(series, "i:99", { day = 100, lowest = 10 })
		local first = PE.GetKnownItemKeys()
		AssertTrue(SameList(first, Union(Latest())), "the union, sorted, with the shared key once")
		AssertTrue(PE.GetKnownItemKeys() == first, "the same lists: the same array")
		Agio.PriceLatest.Put(series, "i:4242", { day = 100, lowest = 10 })
		local second = PE.GetKnownItemKeys()
		AssertTrue(second ~= first, "a new latest price: a new union")
		AssertTrue(SameList(second, Union(Latest())), "the new key is in the union, in order")
		Agio.PriceLatest.Put(series, "i:99", nil)
		AssertTrue(SameList(PE.GetKnownItemKeys(), Union(Latest())), "a removed latest price leaves the union")
		rows = {}
		PublishBook(rows)
		AssertTrue(SameList(PE.GetKnownItemKeys(), Union(Latest())), "an empty pricebook: the latest prices alone")
		Agio.PriceLatest.Reset(series)
		AssertEq(#PE.GetKnownItemKeys(), 0, "nothing known after a reset")
		Bridge.ResetForTests()
	end)

	-- ItemKey.Normalize keeps the results of string keys (a repaint reads each row several times): a memo hit is the same
	-- answer as a fresh parse, nil stays nil, and the memo empties itself when it is full.
	Test("Item key normalization: a repeated string gives the same key as a fresh parse; nil and names stay nil", function()
		local ItemKey = Agio.ItemKey
		local inputs = { "i:920001", "i:920001:7", "p:4411", "name:Synthetic Ore", "i:920001", "junk", 920002, "920002" }
		for round = 1, 3 do
			for _, raw in ipairs(inputs) do
				local first = ItemKey.Normalize(raw)
				AssertEq(ItemKey.Normalize(raw), first, "the same answer on every read: " .. tostring(raw) .. " round " .. round)
			end
		end
		AssertEq(ItemKey.Normalize("i:920001"), "i:920001", "a plain key")
		AssertEq(ItemKey.Normalize("i:920001:7"), "i:920001:7", "a random-enchant key keeps its suffix")
		AssertEq(ItemKey.Normalize("p:4411"), "p:4411", "a pet key")
		AssertEq(ItemKey.Normalize("name:Synthetic Ore"), nil, "a name is not a key")
		AssertEq(ItemKey.Normalize("junk"), nil, "junk is nil, and stays nil on the next read")
		AssertEq(ItemKey.Normalize("junk"), nil, "junk again")
		for i = 1, 4200 do
			ItemKey.Normalize("i:" .. tostring(930000 + i))
		end
		AssertEq(ItemKey.Normalize("i:920001"), "i:920001", "after the memo was emptied the answer is the same")
	end)
end
