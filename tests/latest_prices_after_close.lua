-- Offline tests for #201: every price an item read stores stays the most recent one after the Auction House closes. Each source
-- of a price (a browse, an item search of the selected item or of another one, a commodity search, a refresh run, My Auctions,
-- the Sniper, a Full Scan) reads P at a time T; then the house closes, and PriceEngine.GetPrice, GetReference, GetHouseQuote and
-- GetHousePrices give P. An Agio Sync row older than T does not win; a newer one does. A reading survives a save and a load of
-- the store. The client's answers are stubbed (C_AuctionHouse); the house is opened and closed for real (AH.HandleShow,
-- AH.HandleClosed). Loaded by tests/run.lua after tests/latest_price.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local HouseLatest = Agio.HouseLatest
	local PriceLatest = Agio.PriceLatest
	local PE = Agio.PriceEngine
	local Feed = Agio.PriceFeed
	local Query = Agio.AH.Query
	local Bridge = Agio.MarketProvider
	local AH = Agio.AH

	local ITEM = 990301
	local KEY = "i:990301"
	local OTHER = 990302
	local KEY_OTHER = "i:990302"
	local HOUR = 3600
	local DAY = 86400
	local PRICE = 4000          -- the price P read in the house
	local SYNC_OLD = 3000       -- an Agio Sync row older than the reading
	local SYNC_NEW = 3100       -- an Agio Sync row newer than the reading
	local ITEM_KEY = { itemID = ITEM, itemLevel = 0, itemSuffix = 0 }
	local HOUSE_COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }
	local CLIENT = { "UnitExists", "UnitFactionGroup", "UnitName", "C_AuctionHouse" }

	-- Runs fn with one value of a table replaced, restored after (also when fn fails).
	local function With(owner, name, value, fn)
		local saved = owner[name]
		owner[name] = value
		local ok, err = pcall(fn)
		owner[name] = saved
		if not ok then
			error(err, 0)
		end
	end

	-- The clock of the test: the client time (_G.time) reads it, so a reading is made at the time set by SetClock.
	local clock = 0
	local function SetClock(t)
		clock = t
	end

	-- Runs fn with an empty store (Agio.db), the us.normal scope, the player a Horde character, the clock at `now`, and the
	-- client's names and the Agio Sync files restored after. Every price state is cleared before and after fn.
	local function Isolated(fn)
		local now = 1800000000 - (1800000000 % HOUR) + 1200
		local ns = _G.TestAddonNs
		local savedHouses, savedTime = ns.PricebookHouses, _G.time
		local saved = {}
		for _, name in ipairs(CLIENT) do
			saved[name] = _G[name]
		end
		local function Clear()
			TestPricebook.Clear(ns)
			ns.PricebookHouses = nil
			Feed.ClearLive("test")
			AH.ResetForTests()
		end
		local ok, err = pcall(function()
			With(Agio, "db", {}, function()
				With(Bridge, "GetActiveRegionRuleset", function() return "us.normal" end, function()
					With(Agio.Characters, "GetCurrent", function() return { faction = "Horde" } end, function()
						_G.time = function() return clock end
						SetClock(now)
						Clear()
						fn(now)
						Clear()
					end)
				end)
			end)
		end)
		_G.time = savedTime
		ns.PricebookHouses = savedHouses
		for _, name in ipairs(CLIENT) do
			_G[name] = saved[name]
		end
		if not ok then
			error(err, 0)
		end
	end

	-- Opens the house as the client does: "faction" (the player's Horde house) or "neutral" (Blackwater).
	local function Open(house)
		_G.UnitExists = function(unit) return unit == "npc" end
		_G.UnitFactionGroup = function(unit)
			if unit == "npc" and house == "faction" then
				return "Horde"
			end
			return nil
		end
		_G.UnitName = function() return "Thrall" end
		AH.HandleShow()
	end

	-- Runs fn with the client's auction API stubbed by `api`, restored after.
	local function WithApi(api, fn)
		With(_G, "C_AuctionHouse", api, fn)
	end

	-- The Agio Sync pricebook of the own house with ITEM: dated by its day, or by its hour (asOfHour) when one is given.
	local function PricebookRow(lowest, day, hour)
		local row = { lowest = lowest, typical = 3500 }
		if hour then
			row.asOfHour = hour
			TestPricebook.Set(TestAddonNs, { [ITEM] = row }, os.date("!%Y-%m-%d", hour * HOUR))
		else
			TestPricebook.Set(TestAddonNs, { [ITEM] = row }, os.date("!%Y-%m-%d", day * DAY))
		end
	end

	-- The Agio Sync houses file with ITEM in the neutral house: dated by its day, or by its hour (asOfHour) when one is given.
	local function NeutralFile(lowest, day, hour)
		local dayOfRow = day or math.floor(hour * HOUR / DAY)
		return {
			schema = "agio_vault.pricebook_houses",
			schema_version = 1,
			region = "us",
			ruleset = "normal",
			houses = {
				neutral = {
					as_of_date = os.date("!%Y-%m-%d", dayOfRow * DAY),
					external_key = "test",
					columns = HOUSE_COLUMNS,
					data = { [ITEM] = { lowest, lowest, 0, 0, 0, day or 0, 0, hour or 0 } },
				},
			},
		}
	end

	-- The client's answers. A browse answer lists ITEM at its minimum; an item search lists one auction of ITEM at its buyout
	-- (one unit: the buyout is the unit price); a commodity search lists the unit price.
	local function ReadBrowse(price)
		WithApi({
			GetBrowseResults = function() return { { itemKey = ITEM_KEY, minPrice = price, totalQuantity = 5 } } end,
			HasFullBrowseResults = function() return true end,
		}, function()
			Query.GetBrowseItems()
		end)
	end

	local function ReadItemSearch(price, itemKey)
		WithApi({
			GetNumItemSearchResults = function() return 1 end,
			GetItemSearchResultInfo = function() return { buyoutAmount = price, quantity = 1, auctionID = 1 } end,
		}, function()
			Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", itemKey)
		end)
	end

	local function ReadCommoditySearch(price)
		WithApi({
			GetNumCommoditySearchResults = function() return 1 end,
			GetCommoditySearchResultInfo = function() return { unitPrice = price, quantity = 3 } end,
		}, function()
			Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", ITEM)
		end)
	end

	-- The sources of a price of the open house. Each one stores the reading P of ITEM, made at the clock time it is called at.
	local SOURCES = {
		{ name = "browse", read = function(price) ReadBrowse(price) end },
		-- A refresh run asks by browse too: its batches are browse answers (the run itself is not started here).
		{ name = "refresh run", read = function(price) ReadBrowse(price) end },
		{ name = "item search of the selected item", read = function(price) ReadItemSearch(price, ITEM_KEY) end },
		-- The answer names ITEM; the recorder reads the answer's own item, whichever item the window shows.
		{ name = "item search while another item is shown", read = function(price) ReadItemSearch(price, ITEM_KEY) end },
		{ name = "commodity search", read = function(price) ReadCommoditySearch(price) end },
		-- My Auctions and the Sniper ask by item search as well (their own paths are covered by their own tests).
		{ name = "My Auctions scan", read = function(price) ReadItemSearch(price, ITEM_KEY) end },
		{ name = "Sniper", read = function(price) ReadItemSearch(price, ITEM_KEY) end },
		{ name = "Full Scan", read = function(price, at)
			HouseLatest.RecordFor("horde", KEY, price, at)
			HouseLatest.MarkFullScan("horde", at)
		end },
	}

	-- The checks of the own house: P is the lowest, the reference, the house quote and the house prices.
	local function AssertOwnHouse(price, label)
		AssertEq(PE.GetPrice(KEY).lowest, price, label .. ": GetPrice gives the reading")
		local ref, _, tag = PE.GetReference(KEY)
		AssertEq(ref, price, label .. ": GetReference gives the reading")
		AssertEq(tag, "lowest", label .. ": GetReference tags it as the lowest")
		local quote = PE.GetHouseQuote(KEY, "horde")
		AssertEq(quote and quote.lowest, price, label .. ": GetHouseQuote gives the reading")
		local houses = PE.GetHousePrices(KEY)
		AssertEq(houses.horde and houses.horde.copper, price, label .. ": GetHousePrices gives the reading")
	end

	-- The house closes at `now`: the live prices are forgotten (AH_HOUSE_CHANGED); the stored reading is what the prices read then.
	local function CloseHouse(now)
		SetClock(now)
		AH.HandleClosed()
		AssertEq(next(Feed.Live()), nil, "the close forgets the live prices")
	end

	for _, src in ipairs(SOURCES) do
		Test("Latest after close (" .. src.name .. "): the read price is still the price after the close, over an older Agio Sync row", function()
			Isolated(function(now)
				local at = now - 2 * HOUR
				-- The row is dated the day before the reading: older than it, whatever the hour.
				PricebookRow(SYNC_OLD, math.floor(at / DAY) - 1)
				Open("faction")
				SetClock(at)
				src.read(PRICE, at)
				CloseHouse(now)
				AssertOwnHouse(PRICE, src.name)
			end)
		end)

		Test("Latest after close (" .. src.name .. "): a newer Agio Sync row of the own house wins after the close", function()
			Isolated(function(now)
				local at = now - 2 * HOUR
				-- The row is made in the hour of now: after the reading.
				PricebookRow(SYNC_NEW, nil, math.floor(now / HOUR))
				Open("faction")
				SetClock(at)
				src.read(PRICE, at)
				CloseHouse(now)
				local pe = PE.GetPrice(KEY)
				AssertEq(pe.lowest, SYNC_NEW, src.name .. ": the newer row is the lowest")
				AssertEq(pe.lowestSource, "provider", src.name .. ": the lowest comes from the pricebook")
			end)
		end)
	end

	Test("Latest after close (neutral house): the neutral reading is its quote after the close, over an older and then a newer file row", function()
		Isolated(function(now)
			local at = now - 2 * HOUR
			_G.TestAddonNs.PricebookHouses = NeutralFile(SYNC_OLD, math.floor(at / DAY) - 1)
			Open("neutral")
			SetClock(at)
			ReadBrowse(PRICE)
			CloseHouse(now)
			local quote = PE.GetHouseQuote(KEY, "neutral")
			AssertEq(quote and quote.lowest, PRICE, "the neutral reading after the close, over the older file row")
			AssertEq(quote and quote.lowestSource, "scan", "the lowest is the reading")
			AssertEq(PE.GetReference(KEY, { house = "neutral" }), PRICE, "the neutral reference (buy lists, Deals) gives the reading")
			AssertEq(PE.GetPrice(KEY).lowest, nil, "the neutral reading never enters the own house's price")
			AssertEq(PriceLatest.Get(KEY), nil, "nor the player's latest price")
			_G.TestAddonNs.PricebookHouses = NeutralFile(SYNC_NEW, nil, math.floor(now / HOUR))
			AssertEq(PE.GetHouseQuote(KEY, "neutral").lowest, SYNC_NEW, "a newer file row of the neutral house wins")
		end)
	end)

	Test("Latest after close: an empty answer that is not an absence of the item keeps the stored price", function()
		Isolated(function(now)
			local at = now - 2 * HOUR
			PricebookRow(SYNC_OLD, math.floor(at / DAY) - 1)
			Open("faction")
			SetClock(at)
			ReadItemSearch(PRICE, ITEM_KEY)
			-- An empty answer of another item, and an empty commodity answer: neither says that ITEM is not sold.
			WithApi({
				GetNumItemSearchResults = function() return 0 end,
				GetNumCommoditySearchResults = function() return 0 end,
			}, function()
				Agio.Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", { itemID = OTHER, itemLevel = 0, itemSuffix = 0 })
				Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", ITEM)
			end)
			CloseHouse(now)
			AssertOwnHouse(PRICE, "after the empty answers")
			AssertEq(HouseLatest.Get("horde", KEY_OTHER), nil, "the item of the empty answer is not written")
		end)
	end)

	Test("Latest after close: an item search answer stores the item it names, and no other item", function()
		Isolated(function(now)
			Open("faction")
			SetClock(now - HOUR)
			ReadItemSearch(5000, { itemID = OTHER, itemLevel = 0, itemSuffix = 0 })
			CloseHouse(now)
			AssertEq(HouseLatest.Get("horde", KEY_OTHER), 5000, "the answer's own item is stored")
			AssertEq(HouseLatest.Get("horde", KEY), nil, "the item shown is not written by another item's answer")
		end)
	end)

	Test("Latest after close: a reading survives a save and a load of the store", function()
		Isolated(function(now)
			local at = now - 2 * HOUR
			Open("faction")
			SetClock(at)
			ReadCommoditySearch(PRICE)
			CloseHouse(now)
			local function Copy(v)
				if type(v) ~= "table" then
					return v
				end
				local out = {}
				for k, x in pairs(v) do
					out[k] = Copy(x)
				end
				return out
			end
			-- What the saved variables hold at logout, and what the store holds again at the next login.
			Agio.db = Copy(Agio.db)
			local copper, time = HouseLatest.Get("horde", KEY)
			AssertEq(copper, PRICE, "the reading after the load")
			AssertEq(time, at, "with the time it was read")
			PricebookRow(SYNC_OLD, math.floor(at / DAY) - 1)
			AssertOwnHouse(PRICE, "after the load")
		end)
	end)
end
