-- Tests for Agio.WebPrices (website price files, issue #109).
-- Uses synthetic data only.

return function(Test, AssertEq, AssertTrue, _loadFile)
	local COLS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfHour" }

	local function MakeHouse(overrides)
		local hour = math.floor((_G.time() - 3600) / 3600)
		local t = {
			schema = "agio.web_prices",
			schema_version = 1,
			region = "us",
			ruleset = "normal",
			faction = "horde",
			as_of_hour = hour,
			columns = COLS,
			packed = true,
			items = {
				[2589] = string.format("1000,1200,1100,25,10,%d", hour),
			},
			history = {},
		}
		if overrides then
			for k, v in pairs(overrides) do
				t[k] = v
			end
		end
		return t
	end

	local function WithStubNotify(fn)
		local savedKit = Agio.Kit
		local notices = {}
		Agio.Kit = setmetatable({
			Notify = function(text, kind)
				notices[#notices + 1] = { text = text, kind = kind }
			end,
		}, { __index = savedKit or {} })
		local ok, err = pcall(fn, notices)
		Agio.Kit = savedKit
		if not ok then
			error(err, 0)
		end
	end

	local function WithScope(region, ruleset, faction, fn)
		local savedChars = Agio.Characters
		local savedGetCVar = _G.GetCVar
		local savedGameRules = _G.C_GameRules
		local savedEnum = _G.Enum
		Agio.Characters = setmetatable({
			GetCurrent = function()
				return { name = "Tester", realm = ruleset, faction = faction }
			end,
			RulesetOf = function()
				return ruleset
			end,
		}, { __index = savedChars or {} })
		_G.GetCVar = function(name)
			if name == "Portal" then
				return region
			end
			return nil
		end
		_G.C_GameRules = nil
		_G.Enum = savedEnum
		Agio.MarketProvider.RefreshScopes()
		local ok, err = pcall(fn)
		Agio.Characters = savedChars
		_G.GetCVar = savedGetCVar
		_G.C_GameRules = savedGameRules
		_G.Enum = savedEnum
		Agio.MarketProvider.RefreshScopes()
		if not ok then
			error(err, 0)
		end
	end

	Test("WebPrices: validates schema, types and newer version with one notice each", function()
		Agio.WebPrices.ResetForTests()
		WithStubNotify(function(notices)
			AssertEq(Agio.WebPrices.Add("not a table"), false, "non-table rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ schema = "other" })), false, "bad schema rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ region = "xx" })), false, "bad region rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ as_of_hour = 0 })), false, "bad as_of_hour rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ columns = {} })), false, "empty columns rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ items = "bad" })), false, "bad items rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ history = "bad" })), false, "bad history rejected")
			AssertEq(#notices, 1, "only one invalid notice per session")

			AssertEq(Agio.WebPrices.Add(MakeHouse({ schema_version = 2 })), false, "newer version rejected")
			AssertEq(Agio.WebPrices.Add(MakeHouse({ schema_version = 3 })), false, "second newer version rejected")
			AssertEq(#notices, 2, "only one newer-version notice per session")
		end)
	end)

	Test("WebPrices: filters pending tables by scope and notifies other realm once naming agioah.com", function()
		Agio.WebPrices.ResetForTests()
		WithStubNotify(function(notices)
			AssertEq(Agio.WebPrices.Add(MakeHouse({ region = "eu", ruleset = "pvp", faction = "horde" })), true, "valid other-realm accepted before login")
			AssertEq(Agio.WebPrices.HasAnyHouse(), false, "pending until scope resolved")

			Agio.WebPrices.ApplyScope("us", "normal")
			AssertEq(Agio.WebPrices.HasAnyHouse(), false, "other realm dropped")
			AssertEq(#notices, 1, "one other-realm notice")
			AssertTrue(notices[1].text:find("agioah.com", 1, true) ~= nil, "notice names agioah.com")

			Agio.WebPrices.ApplyScope("us", "normal")
			AssertEq(#notices, 1, "other-realm notice shown once per session")
		end)
	end)

	Test("WebPrices: PRICEBOOK_PUBLISHED with empty placeholders keeps web prices", function()
		Agio.WebPrices.ResetForTests()
		local hour = math.floor((_G.time() - 3600) / 3600)
		WithScope("US", "Normal", "Horde", function()
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = hour,
				items = { [2589] = string.format("1000,1200,1100,25,10,%d", hour) },
			}))
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "neutral",
				as_of_hour = hour,
				items = { [2589] = string.format("1500,1600,1550,5,3,%d", hour) },
			}))
			-- Empty placeholders published when Agio_Prices/Agio_History/Agio_Houses load
			Agio.Pricebook.Set("status", {})
			Agio.Pricebook.Set("history", {})
			Agio.Pricebook.Set("houses", {})

			AssertEq(Agio.WebPrices.HasHouse("horde"), true, "horde still loaded")
			AssertEq(Agio.WebPrices.HasHouse("neutral"), true, "neutral still loaded")
			local pe = Agio.PriceEngine.GetPrice("i:2589")
			AssertEq(pe.lowest, 1000, "own price still answers")
			local neutral = Agio.PriceEngine.GetHouseStats("i:2589", "neutral")
			AssertEq(neutral.lowest, 1500, "neutral price still answers")
		end)
	end)

	Test("WebPrices: keeps own + neutral, exposes every own-house reader without Agio Sync", function()
		Agio.WebPrices.ResetForTests()
		local hour = math.floor((_G.time() - 7200) / 3600)
		local day = math.floor(hour / 24)
		WithScope("US", "Normal", "Horde", function()
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = hour,
				items = { [2589] = string.format("1000,1200,1100,25,10,%d", hour) },
			}))
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "neutral",
				as_of_hour = hour,
				items = { [2589] = string.format("1500,1600,1550,5,3,%d", hour) },
			}))

			local pe = Agio.PriceEngine.GetPrice("i:2589")
			AssertEq(pe.lowest, 1000, "own lowest from web")
			AssertEq(pe.typical, 1200, "own typical from web")
			AssertEq(pe.salesPerDay, 25, "own demand from web")
			AssertEq(pe.source, "web_prices", "source is web_prices")
			AssertEq(pe.typicalAgeDays, 0, "freshness uses web asOfHour")

			local ids = Agio.MarketProvider.GetHouseItemIds("horde")
			AssertEq(#ids, 1, "GetHouseItemIds count")
			AssertEq(ids[1], 2589, "GetHouseItemIds id")
			AssertEq(Agio.MarketProvider.GetHouseAsOfDay("horde"), day, "GetHouseAsOfDay own")
			AssertEq(Agio.MarketProvider.GetHouseAsOfHour("horde"), hour, "GetHouseAsOfHour own")

			local ownStats = Agio.PriceEngine.GetHouseStats("i:2589", "horde")
			AssertTrue(ownStats ~= nil, "GetHouseStats own present")
			AssertEq(ownStats.lowest, 1000, "GetHouseStats own lowest")
			AssertEq(Agio.PriceEngine.GetHouseReference("i:2589", "horde"), 1200, "GetHouseReference own")

			local neutral = Agio.PriceEngine.GetHouseStats("i:2589", "neutral")
			AssertTrue(neutral ~= nil, "neutral stats present")
			AssertEq(neutral.lowest, 1500, "neutral lowest from web")
			AssertEq(neutral.typical, 1600, "neutral typical from web")

			AssertEq(Agio.PriceEngine.HasMarketData("horde"), true, "HasMarketData horde true")
			AssertEq(Agio.PriceEngine.HasMarketData("neutral"), true, "HasMarketData neutral true")
			AssertEq(Agio.PriceEngine.HasMarketData("alliance"), false, "HasMarketData alliance false")

			local avail = Agio.PriceEngine.GetAvailability()
			AssertEq(avail.provider, true, "availability provider true")
			AssertEq(avail.providerSource, "web_prices", "availability providerSource is web_prices")
			AssertEq(Agio.Sync.IsPresent(), false, "Agio.Sync.IsPresent stays false")

			local savedLang = Agio.db.uiLanguage
			Agio.db.uiLanguage = "es"
			local esLabel = Agio.PriceEngine.SourceLabel("web_prices")
			Agio.db.uiLanguage = "en"
			local enLabel = Agio.PriceEngine.SourceLabel("web_prices")
			Agio.db.uiLanguage = savedLang
			AssertEq(esLabel, "Descarga web", "es source label")
			AssertEq(enLabel, "Web download", "en source label")
		end)
	end)

	Test("WebPrices: newest of own scan and web file wins for lowest without mixing sources", function()
		Agio.WebPrices.ResetForTests()
		local now = _G.time()
		local webOldHour = math.floor((now - 6 * 3600) / 3600)
		local webNewHour = math.floor((now - 600) / 3600)
		WithScope("US", "Normal", "Horde", function()
			-- Direction 1: web is older, scan is newer
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = webOldHour,
				items = { [2589] = string.format("1000,1200,1100,25,10,%d", webOldHour) },
			}))
			Agio.HouseLatest.RecordFor("horde", "i:2589", 900, now - 300)
			local pe1 = Agio.PriceEngine.GetPrice("i:2589")
			AssertEq(pe1.lowest, 900, "newer scan wins lowest")
			AssertEq(pe1.lowestSource, "scan", "lowestSource is scan")
			AssertEq(pe1.lowestAgeDays, 0, "lowestAgeDays from scan")

			-- Direction 2: web is newer, scan is older
			Agio.WebPrices.ResetForTests()
			Agio.WebPrices.ApplyScope("us", "normal")
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = webNewHour,
				items = { [2589] = string.format("1100,1300,1150,25,10,%d", webNewHour) },
			}))
			Agio.HouseLatest.RecordFor("horde", "i:2589", 800, now - 24 * 3600)
			local pe2 = Agio.PriceEngine.GetPrice("i:2589")
			AssertEq(pe2.lowest, 1100, "newer web wins lowest")
			AssertEq(pe2.typical, 1300, "web typical matches web item")
			AssertEq(pe2.typicalAgeDays, 0, "typicalAgeDays from web")
		end)
	end)

	Test("WebPrices: Agio Sync wins a house at the same hour, and does not hide the website history", function()
		Agio.WebPrices.ResetForTests()
		local today = math.floor(_G.time() / 86400)
		local hour = math.floor((_G.time() - 3600) / 3600)
		WithScope("US", "Normal", "Horde", function()
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = hour,
				items = { [2589] = string.format("1000,1200,1100,25,10,%d", hour) },
				history = { [2589] = string.format("|%d,1000,1200,5;%d,1050,1250,6", today - 1, today) },
			}))
			Agio.Pricebook.Set("active", {
				series = { region = "us", ruleset = "normal", faction = "horde" },
				as_of_date = "2026-12-25",
				items = {
					columns = COLS,
					packed = true,
					data = { [2589] = string.format("2000,2200,2100,40,20,%d", hour) },
				},
			})
			local pe = Agio.PriceEngine.GetPrice("i:2589")
			AssertEq(pe.lowest, 2000, "Agio Sync lowest wins")
			AssertEq(pe.typical, 2200, "Agio Sync typical wins")
			AssertEq(pe.source, "provider", "source is provider")

			AssertEq(Agio.MarketProvider.HasHistory(), true, "the history of the website is not hidden")
			AssertEq(#Agio.MarketProvider.GetHistoryPoints("i:2589").daily, 2, "its points are read")
			AssertEq(Agio.MarketProvider.HasWebHistory(), true, "HasWebHistory true: Agio Sync has no history")
		end)
	end)

	Test("WebPrices: serves 30D daily history through PriceEngine.GetSeries and leaves GetUsualPrice intact", function()
		Agio.WebPrices.ResetForTests()
		local today = math.floor(_G.time() / 86400)
		local hour = math.floor(_G.time() / 3600)
		local dailyParts = {}
		for d = today - 29, today do
			dailyParts[#dailyParts + 1] = string.format("%d,%d,%d,5", d, 1000 + (today - d) * 10, 1200 + (today - d) * 10)
		end
		WithScope("US", "Normal", "Horde", function()
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = hour,
				items = { [2589] = string.format("1000,1200,1100,25,10,%d", hour) },
				history = { [2589] = "|" .. table.concat(dailyParts, ";") },
			}))
			local series = Agio.PriceEngine.GetSeries("i:2589", "30D", today, hour)
			AssertTrue(#series >= 29, "30D daily series returned from web history")
			local avail = Agio.PriceEngine.GetAvailability()
			AssertEq(avail.pricebookHistory, true, "history available")
			AssertEq(avail.historySource, "web_prices", "historySource is web_prices")
			local market = Agio.PriceEngine.GetMarketValue("i:2589", { house = "horde" })
			AssertEq(market, 1200, "Sniper market reference reads web typical")
		end)
	end)

	Test("WebPrices: real Agio.Deals.Model builds own/neutral routes, applies 10h cutoff, keeps SyncPresent false", function()
		Agio.WebPrices.ResetForTests()
		local Model = Agio.Deals and Agio.Deals.Model
		AssertTrue(type(Model) == "table", "real Agio.Deals.Model is loaded")
		local now = _G.time()
		local freshHour = math.floor((now - 3600) / 3600)
		local staleHour = math.floor((now - 11 * 3600) / 3600)
		local ITEM_N2O = 995101
		local ITEM_O2N = 995102

		local savedTimer = _G.C_Timer
		_G.C_Timer = nil
		local ok, err = pcall(function()
			WithScope("US", "Normal", "Horde", function()
				-- Fresh web files: own (horde) + neutral, no Agio Sync
				Agio.WebPrices.Add(MakeHouse({
					region = "us",
					ruleset = "normal",
					faction = "horde",
					as_of_hour = freshHour,
					items = {
						[ITEM_N2O] = string.format("2000,2200,2100,15,5,%d", freshHour),
						[ITEM_O2N] = string.format("1000,1200,1100,10,4,%d", freshHour),
					},
				}))
				Agio.WebPrices.Add(MakeHouse({
					region = "us",
					ruleset = "normal",
					faction = "neutral",
					as_of_hour = freshHour,
					items = {
						[ITEM_N2O] = string.format("1000,1100,1050,4,2,%d", freshHour),
						[ITEM_O2N] = string.format("2000,2500,2300,6,3,%d", freshHour),
					},
				}))

				AssertEq(Model.SyncPresent(), false, "SyncPresent stays false with only web prices")
				local avail = Model.Availability()
				AssertEq(avail.houses.horde, true, "own house available")
				AssertEq(avail.houses.neutral, true, "neutral house available")
				AssertEq(avail.houses.alliance, false, "other faction has no data")
				AssertEq(avail.connected, false, "not connected to Agio Sync")

				local dirs = Model.Directions()
				AssertEq(#dirs, 2, "two directions for horde player")
				AssertEq(Model.DirectionReady(dirs[1], avail), true, "neutral_to_own ready")
				AssertEq(Model.DirectionReady(dirs[2], avail), true, "own_to_neutral ready")

				local n2oRows, n2oErr = nil, "not_called"
				Model.StartBuild("neutral", "horde", function(rows, failure)
					n2oRows, n2oErr = rows, failure
				end)
				AssertEq(n2oErr, nil, "neutral -> horde builds without error")
				AssertEq(#n2oRows, 1, "one profitable neutral -> horde row")
				AssertEq(n2oRows[1].id, ITEM_N2O, "right item for neutral -> horde")
				AssertEq(n2oRows[1].buy, 1000, "neutral buy price")
				AssertEq(n2oRows[1].sell, 2000, "horde sell price")
				AssertEq(n2oRows[1].net, 1900, "horde 5% cut applied")
				AssertEq(n2oRows[1].profit, 900, "exact neutral -> horde profit")

				local o2nRows, o2nErr = nil, "not_called"
				Model.StartBuild("horde", "neutral", function(rows, failure)
					o2nRows, o2nErr = rows, failure
				end)
				AssertEq(o2nErr, nil, "horde -> neutral builds without error")
				AssertEq(#o2nRows, 1, "one profitable horde -> neutral row")
				AssertEq(o2nRows[1].id, ITEM_O2N, "right item for horde -> neutral")
				AssertEq(o2nRows[1].buy, 1000, "horde buy price")
				AssertEq(o2nRows[1].sell, 2000, "neutral sell price")
				AssertEq(o2nRows[1].net, 1700, "neutral 15% cut applied")
				AssertEq(o2nRows[1].profit, 700, "exact horde -> neutral profit")

				-- Other faction has no data and builds cleanly with 0 rows and no error
				local otherRows, otherErr = nil, "not_called"
				Model.StartBuild("alliance", "horde", function(rows, failure)
					otherRows, otherErr = rows, failure
				end)
				AssertEq(otherErr, nil, "other faction build has no error")
				AssertEq(#otherRows, 0, "other faction has 0 rows")

				-- 11-hour-old web files exceed the 10-hour Deals cutoff
				Agio.WebPrices.ResetForTests()
				Agio.WebPrices.ApplyScope("us", "normal")
				Agio.WebPrices.Add(MakeHouse({
					region = "us",
					ruleset = "normal",
					faction = "horde",
					as_of_hour = staleHour,
					items = { [ITEM_N2O] = string.format("2000,2200,2100,15,5,%d", staleHour) },
				}))
				Agio.WebPrices.Add(MakeHouse({
					region = "us",
					ruleset = "normal",
					faction = "neutral",
					as_of_hour = staleHour,
					items = { [ITEM_N2O] = string.format("1000,1100,1050,4,2,%d", staleHour) },
				}))
				local staleRows, staleErr = nil, "not_called"
				Model.StartBuild("neutral", "horde", function(rows, failure)
					staleRows, staleErr = rows, failure
				end)
				AssertEq(staleErr, nil, "stale build has no error")
				AssertEq(#staleRows, 0, "11-hour-old file produces 0 current deals")
			end)
		end)
		_G.C_Timer = savedTimer
		if not ok then
			error(err, 0)
		end
	end)

	Test("WebPrices: real loadstring benchmark with 5,000 items and 30 days history", function()
		Agio.WebPrices.ResetForTests()
		local today = math.floor(_G.time() / 86400)
		local hour = math.floor(_G.time() / 3600)
		local dayBuf = {}
		for d = today - 29, today do
			dayBuf[#dayBuf + 1] = string.format("%d,1000,1200,5", d)
		end
		local histStr = "|" .. table.concat(dayBuf, ";")
		local rowStr = string.format("1000,1200,1100,12,8,%d", hour)
		local itemLines = {}
		local histLines = {}
		for i = 1, 5000 do
			local id = 10000 + i
			itemLines[i] = string.format("[%d]=%q", id, rowStr)
			histLines[i] = string.format("[%d]=%q", id, histStr)
		end
		local src = string.format(
			'local web=_G.Agio and _G.Agio.WebPrices; if not (web and web.Add) then return end\n'
				.. 'web.Add({schema="agio.web_prices",schema_version=1,region="us",ruleset="normal",faction="horde",'
				.. 'as_of_hour=%d,columns={"lowest","typical","longTerm","salesPerDay","listings","asOfHour"},packed=true,'
				.. 'items={%s},history={%s}})\n',
			hour,
			table.concat(itemLines, ","),
			table.concat(histLines, ",")
		)
		collectgarbage("collect")
		local memBefore = collectgarbage("count")
		-- The limit reads the machine's clock (run.lua keeps it, also with AGIO_TEST_JUMP). The addon's slices read
		-- debugprofilestop: it stands still during this test, as in the other slice tests (ah_browse, top_sellers), because
		-- the offline run has no C_Timer and would run every slice inside this call. Jumped reads would add 50 ms each (#265).
		local wallClock = _G.__realDebugprofilestop or _G.debugprofilestop
		AssertTrue(wallClock ~= nil, "the machine's clock is available for the limit")
		local realClock = _G.debugprofilestop
		_G.debugprofilestop = function()
			return 0
		end
		local t0 = wallClock()
		local ok, err = pcall(function()
			local chunk, loadErr = loadstring(src)
			AssertTrue(chunk ~= nil, "loadstring compiles: " .. tostring(loadErr))
			WithScope("US", "Normal", "Horde", function()
				chunk()
				local pe = Agio.PriceEngine.GetPrice("i:10001")
				AssertEq(pe.lowest, 1000, "lazy read works after loadstring")
			end)
		end)
		local t1 = wallClock()
		_G.debugprofilestop = realClock
		if not ok then
			error(err, 0)
		end
		local elapsedMs = t1 - t0
		local memDeltaKB = collectgarbage("count") - memBefore
		print(string.format("BENCH web_prices loadstring 5000x30d: %d bytes, %.2f ms, %.1f KB delta", #src, elapsedMs, memDeltaKB))
		AssertTrue(elapsedMs < 2000, "loadstring + Add + single read completes quickly")
	end)

	Test("WebPrices: GetItemPrices and GetHouseItemPrices agree when web row has no price and desktop app has one", function()
		Agio.WebPrices.ResetForTests()
		Agio.MarketProvider.ResetForTests()
		local now = _G.time()
		local hour = math.floor(now / 3600)
		local ITEM = 998877
		local KEY = "i:" .. ITEM
		WithScope("US", "Normal", "Horde", function()
			Agio.WebPrices.Add(MakeHouse({
				region = "us",
				ruleset = "normal",
				faction = "horde",
				as_of_hour = hour,
				items = {
					-- salesPerDay only: no lowest, typical, or longTerm
					[ITEM] = string.format(",,,3,0,%d", hour),
				},
			}))
			local block = string.format(
				'return {downloadTime=%d,fields={"itemString","minBuyout","marketValue"},data={{%d,4CK,4S8}}}',
				now, ITEM
			)
			-- 4*1024 + 12*32 + 20 = 4500 (4CK), 4*1024 + 28*32 + 8 = 5000 (4S8)
			Agio.MarketProvider.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Horde", block)
			Agio.MarketProvider.RefreshScopes()
			local fromItem = Agio.MarketProvider.GetItemPrices(KEY)
			local fromHouse = Agio.MarketProvider.GetHouseItemPrices("horde", KEY)
			AssertEq(fromItem and fromItem.lowest, 4500, "GetItemPrices falls back to desktop app price")
			AssertEq(fromHouse and fromHouse.lowest, fromItem and fromItem.lowest, "GetHouseItemPrices returns the same lowest price")
			AssertEq(fromHouse and fromHouse.typical, fromItem and fromItem.typical, "GetHouseItemPrices returns the same typical price")
			AssertEq(fromHouse and fromHouse.salesPerDay, fromItem and fromItem.salesPerDay, "GetHouseItemPrices returns the same salesPerDay")
		end)
	end)
end
