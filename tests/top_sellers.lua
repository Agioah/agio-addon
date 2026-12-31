-- Offline tests of the Buy tab's "Más vendidos" data: the core ranking (Agio.PriceEngine.GetTopSellers) with its cache per
-- provider data load, the rows the mode shows (Agio.MODULES.TopSellers), the hidden items kept in the account
-- (Agio.Config), the row price rules (Agio.MODULES.ListPrices) and the % MKT figure shared with the offers grid.
-- The provider is replaced by a stand-in for these checks and restored afterwards. Loaded by tests/run.lua:
--   assert(loadfile("../tests/top_sellers.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local TopSellers = Agio.MODULES.TopSellers
	local ListPrices = Agio.MODULES.ListPrices
	local Config = Agio.Config
	local Schema = Agio.ConfigSchema

	-- Every stand-in gets its own data version, so a cached ranking of an earlier stand-in is never reused.
	local versionSeq = 5000

	-- rows: item key -> { sold = units per day, typical = copper, lowest = copper } (every field optional).
	local function FakeProvider(rows)
		versionSeq = versionSeq + 1
		local provider = { reads = 0, version = versionSeq }
		function provider.GetAllItemKeys()
			local out = {}
			for key in pairs(rows) do
				out[#out + 1] = key
			end
			table.sort(out)
			return out
		end
		function provider.GetItemPrices(key)
			provider.reads = provider.reads + 1
			local r = rows[key]
			if not r then
				return nil
			end
			return { lowest = r.lowest, typical = r.typical, salesPerDay = r.sold, source = "provider" }
		end
		function provider.GetStats()
			return { blocks = 1, rows = 0, downloadTime = 0 }
		end
		-- The series the scan writes to (the one the offline history uses, see tests/run.lua).
		function provider.GetActiveSeriesId()
			return Agio.TestSeriesId
		end
		function provider.GetDataVersion()
			return provider.version
		end
		-- A new version that no other stand-in has (a version reused by a later stand-in would read a stale cache).
		function provider.Bump()
			versionSeq = versionSeq + 1
			provider.version = versionSeq
		end
		return provider
	end

	-- Runs fn with `provider` as Agio.MarketProvider and puts the real provider back, also when fn fails.
	local function WithProvider(provider, fn)
		local real = Agio.MarketProvider
		Agio.MarketProvider = provider
		local ok, err = pcall(fn)
		Agio.MarketProvider = real
		if not ok then
			error(err, 0)
		end
	end

	local function Key(n)
		return "i:" .. tostring(910000 + n)
	end

	local function Keys(list)
		local out = {}
		for i = 1, #list do
			out[i] = list[i].key
		end
		return table.concat(out, ",")
	end

	-- ---------------------------------------------------------------- ranking
	-- A figure in the colour of a theme token.
	local function InToken(token, text)
		local c = Agio.Theme.Token(token)
		return string.format("|cff%02x%02x%02x%s|r", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5), text)
	end

	Test("Top sellers: ranked by units sold per day, ties by item key; items without sales are left out", function()
		local rows = {
			[Key(1)] = { sold = 5, typical = 1000 },
			[Key(2)] = { sold = 9, typical = 2000 },
			[Key(3)] = { sold = 5, lowest = 300 },
			[Key(4)] = {},
			[Key(5)] = { sold = 0, typical = 500 },
		}
		WithProvider(FakeProvider(rows), function()
			local list = PE.GetTopSellers()
			AssertEq(Keys(list), Key(2) .. "," .. Key(1) .. "," .. Key(3), "9 first, then the tie of 5 by key, no item without sales")
			AssertEq(list[1].salesPerDay, 9, "the sold figure is kept")
		end)
	end)

	Test("Top sellers: no price filter; an item with sales but no price is listed with no reference", function()
		local rows = {
			[Key(6)] = { sold = 2 },
			[Key(7)] = { sold = 1, typical = 700 },
		}
		WithProvider(FakeProvider(rows), function()
			local list = PE.GetTopSellers()
			AssertEq(#list, 2, "both items with sales are listed")
			AssertEq(list[1].key, Key(6), "the unpriced item ranks by its sales")
			AssertEq(list[1].lowest, nil, "no row price without a price")
			AssertEq(list[1].typical, nil, "and no market value")
		end)
	end)

	Test("Top sellers: the row price is the minimum buyout, the market value is only the % MKT figure (never a fallback)", function()
		local rows = {
			[Key(8)] = { sold = 3, typical = 1200, lowest = 900 },
			[Key(9)] = { sold = 2, lowest = 800 },
		}
		WithProvider(FakeProvider(rows), function()
			local list = PE.GetTopSellers()
			AssertEq(list[1].lowest, 900, "the row price is the minimum buyout, not the market value")
			AssertEq(list[1].typical, 1200, "the market value is kept for the % MKT figure")
			AssertEq(list[2].lowest, 800, "the minimum buyout is the price of an item without market value")
			AssertEq(list[2].typical, nil, "no market value: the % MKT figure stays empty, the price is not compared with itself")
		end)
	end)

	-- Reproduces the owner's report: after a Full Scan every Top sellers row showed % MKT 100 %. The Buy rows build their
	-- price from the entry (BuyView: minPrice) and compare it with the entry's market value; the scan stored a minimum of
	-- 800 and the market is 1000, so the row must show 80 %, not 100 % (the row price is the market value itself).
	Test("Full scan % MKT: after a scan the row shows its latest minimum against the market, not 100 %", function()
		local OC = Agio.MODULES.OfferColumns
		local key = Key(20)
		local rows = { [key] = { sold = 4, typical = 1000, lowest = 900 } }
		WithProvider(FakeProvider(rows), function()
			-- The ranking is read (and cached) before the scan: the same entry must show the scan's values afterwards.
			local before = PE.GetTopSellers()[1]
			AssertEq(before.lowest, 900, "before the scan the row price is the provider minimum")
			Agio.History365.RecordScan(key, 800, 30, 5, Agio.History365.TodayKey())
			local e = PE.GetTopSellers()[1]
			AssertEq(e.lowest, 800, "after the scan the same cached entry shows the scan minimum")
			AssertEq(e.typical, 1000, "the market value is unchanged by the scan")
			local price = ListPrices.Shown({ key = e.key, minPrice = e.lowest }, {})
			AssertEq(OC.FormatPctColor(price, e.typical), InToken("good", "80%"), "the row price is the scan minimum, so 80 %")
		end)
	end)

	Test("Top sellers: no provider data gives an empty ranking", function()
		local real = Agio.MarketProvider
		Agio.MarketProvider = nil
		local list = PE.GetTopSellers()
		Agio.MarketProvider = real
		AssertEq(#list, 0, "no adapter, no ranking")
		WithProvider(FakeProvider({}), function()
			AssertEq(#PE.GetTopSellers(), 0, "an empty provider, no ranking")
		end)
	end)

	Test("Top sellers: the ranking has no cap (the mode takes 50); the cache holds per provider data load", function()
		local rows = {}
		for i = 1, 60 do
			rows[Key(100 + i)] = { sold = 100 - i }
		end
		local provider = FakeProvider(rows)
		WithProvider(provider, function()
			local first = PE.GetTopSellers()
			AssertEq(#first, 60, "every item with sales is in the ranking")
			local reads = provider.reads
			local again = PE.GetTopSellers()
			AssertTrue(again == first, "the same load answers from the cache")
			AssertEq(provider.reads, reads, "and reads the provider no more")
			provider.Bump()
			local reloaded = PE.GetTopSellers()
			AssertTrue(reloaded ~= first, "a new data version rebuilds the ranking")
			AssertTrue(provider.reads > reads, "by reading the provider again")
			AssertEq(#reloaded, 60, "with the same items")
		end)
	end)

	-- ---------------------------------------------------------------- rows
	Test("Top sellers rows: the first 50 of the ranking; a hidden item is skipped and the 51st takes its place", function()
		local ranking = {}
		for i = 1, 60 do
			ranking[i] = { key = Key(200 + i), salesPerDay = 61 - i }
		end
		local all = TopSellers.Visible(ranking, nil)
		AssertEq(#all, 50, "the mode shows 50 rows")
		AssertEq(all[1].key, Key(201), "from the top of the ranking")
		AssertEq(all[50].key, Key(250), "down to the 50th")
		local hidden = { [Key(201)] = true, [Key(203)] = true }
		local shown = TopSellers.Visible(ranking, function(e) return hidden[e.key] == true end)
		AssertEq(#shown, 50, "still 50 rows with two hidden")
		AssertEq(shown[1].key, Key(202), "the first visible row is the second of the ranking")
		AssertEq(shown[50].key, Key(252), "and the 51st and 52nd fill the bottom")
	end)

	Test("Top sellers rows: a ranking shorter than 50 shows what it has; the input is never changed", function()
		local ranking = { { key = Key(301) }, { key = Key(302) }, { key = Key(303) } }
		local shown = TopSellers.Visible(ranking, function(e) return e.key == Key(302) end)
		AssertEq(#shown, 2, "two items left")
		AssertEq(#ranking, 3, "the ranking keeps its three entries")
		AssertEq(#TopSellers.Visible({}, nil), 0, "an empty ranking gives no rows")
	end)

	-- ---------------------------------------------------------------- hidden items (account state)
	Test("Top sellers hidden items: hide and restore one by one; kept in the account and apart from the Sell list", function()
		Agio.db = Agio.db or {}
		Agio.db.ahHiddenTopSellers = nil
		AssertEq(Config.IsTopSellerHidden(910001), false, "not hidden at first")
		AssertEq(Config.HideTopSeller(910001, "Lino"), true, "hide succeeds")
		AssertEq(Config.HideTopSeller(910002, "Lana"), true, "a second hide succeeds")
		AssertEq(Config.IsTopSellerHidden(910001), true, "910001 is hidden")
		AssertEq(Config.IsSellItemHidden(910001), false, "the Sell list does not hide it")
		AssertEq(Agio.db.ahHiddenTopSellers[910001].name, "Lino", "the entry is stored in the account under its own key")
		AssertEq(#Config.GetHiddenTopSellers(), 2, "two hidden items listed")
		AssertEq(Config.UnhideTopSeller(910001), true, "restore one succeeds")
		AssertEq(Config.IsTopSellerHidden(910001), false, "910001 is back in the list")
		AssertEq(Config.UnhideTopSeller(910001), false, "a second restore of it changes nothing")
		AssertEq(Config.UnhideTopSeller(910002), true, "the last one is restored too")
		AssertEq(#Config.GetHiddenTopSellers(), 0, "nothing hidden afterwards")
		AssertEq(Config.HideTopSeller(nil, "x"), false, "an item without an id is not hidden")
		Agio.db.ahHiddenTopSellers = nil
	end)

	Test("Top sellers hidden items: the list is state of the account, not a preference of the configuration", function()
		AssertEq(Schema.BY_KEY.ahHiddenTopSellers.page, Agio.Enums.ConfigPage.STATE, "the stored list is state")
		AssertEq(Schema.BY_KEY.ahHiddenTopSellers.kind, Schema.BY_KEY.ahHiddenSellItems.kind,
			"stored like the hidden Sell items (a table of item ids)")
	end)

	Test("Top sellers hidden items: saved in the account (AgioDB), kept across sessions and characters, restore works after a reload", function()
		Agio.db.ahHiddenTopSellers = nil
		AssertEq(Config.HideTopSeller(910003, "Hilo"), true, "hide succeeds")
		AssertEq(Config.HideTopSeller(910004, "Tela"), true, "a second hide succeeds")

		-- AgioDB is an account-wide SavedVariable: it is written at logout and read back by the next login, whatever
		-- the character. The copy stands for the file on disk.
		local function Copy(t)
			local out = {}
			for k, v in pairs(t) do
				out[k] = type(v) == "table" and Copy(v) or v
			end
			return out
		end
		_G.AgioDB = Copy(_G.AgioDB)
		Agio.db = nil
		Config.Init()
		AssertEq(Config.IsTopSellerHidden(910003), true, "910003 is still hidden after the reload")
		AssertEq(Config.IsTopSellerHidden(910004), true, "910004 is still hidden after the reload")
		AssertEq(#Config.GetHiddenTopSellers(), 2, "both kept in the account")

		AssertEq(Config.UnhideTopSeller(910003), true, "restore one works after the reload")
		Agio.db = nil
		Config.Init()
		AssertEq(Config.IsTopSellerHidden(910003), false, "the restore is saved too")
		AssertEq(Config.IsTopSellerHidden(910004), true, "the other item stays hidden")
		AssertEq(Config.UnhideTopSeller(910004), true, "the last one is restored after the reload")
		AssertEq(#Config.GetHiddenTopSellers(), 0, "nothing hidden afterwards")
	end)

	-- ---------------------------------------------------------------- row prices
	Test("List prices: the live minimum of an opened item is shown, the listed price stands until then", function()
		local live = {}
		local item = { key = Key(400), minPrice = 200, offers = {} }
		AssertEq(ListPrices.Shown(item, live), 200, "the listed price before the item is opened")
		live[item.key] = ListPrices.CheapestUnit({ { unitPrice = 150, price = 999 } })
		AssertEq(ListPrices.Shown(item, live), 150, "the cheapest live offer after the item is opened")
		local rebuilt = { key = Key(400), minPrice = 200 }
		AssertEq(ListPrices.Shown(rebuilt, live), 150, "a rebuilt row keeps the live minimum")
		AssertEq(ListPrices.Shown({ key = Key(401), minPrice = 200 }, live), 200, "other items keep their own price")
	end)

	Test("List prices: no live offer shows 0 (the dash), and the cheapest offer is the first one listed", function()
		local live = {}
		AssertEq(ListPrices.CheapestUnit(nil), 0, "no offers list, 0")
		AssertEq(ListPrices.CheapestUnit({}), 0, "no offer, 0")
		AssertEq(ListPrices.CheapestUnit({ { price = 80 } }), 80, "an offer without unitPrice uses its price")
		AssertEq(ListPrices.CheapestUnit({ { unitPrice = 40, price = 200 }, { unitPrice = 90 } }), 40, "the first offer wins")
		live[Key(402)] = 0
		AssertEq(ListPrices.Shown({ key = Key(402), minPrice = 500 }, live), 0, "an opened item with no offers shows 0")
		AssertEq(ListPrices.Shown({ key = Key(403) }, live), 0, "an item without any price shows 0")
	end)

	Test("% MKT figure: the offers grid and the Top sellers rows share one colouring; unknown values give a dash", function()
		local OC = Agio.MODULES.OfferColumns
		AssertEq(OC.FormatPctColor(900, 1000), InToken("good", "90%"), "below 95 % is green")
		AssertEq(OC.FormatPctColor(1000, 1000), InToken("text", "100%"), "95 to 105 % is white")
		AssertEq(OC.FormatPctColor(1100, 1000), InToken("warn", "110%"), "to 120 % is gold")
		AssertEq(OC.FormatPctColor(1500, 1000), InToken("bad", "150%"), "above 120 % is red")
		AssertEq(OC.FormatPctColor(1000, nil), nil, "no reference: no value, the caller decides the empty cell")
		AssertEq(OC.FormatPctColor(nil, 1000), nil, "no price: no value")
	end)

	-- ---------------------------------------------------------------- warm-up (login prewarm)
	-- A queueing C_Timer: the test runs the queued steps itself, one frame each. The profiler clock stands still, so a step
	-- ends by its number of keys and never by the time a busy PC takes.
	local function WithTimer(fn)
		local realTimer, realClock = _G.C_Timer, _G.debugprofilestop
		local queue = {}
		_G.C_Timer = { After = function(_, cb) queue[#queue + 1] = cb end }
		_G.debugprofilestop = function() return 0 end
		local ok, err = pcall(fn, queue)
		_G.C_Timer, _G.debugprofilestop = realTimer, realClock
		if not ok then
			error(err, 0)
		end
	end

	-- Runs the next queued step (one frame). Returns false when nothing is queued.
	local function Tick(queue)
		local cb = table.remove(queue, 1)
		if not cb then
			return false
		end
		cb()
		return true
	end

	-- Runs the queued steps until none is left; fails when the warm-up does not end.
	local function Drain(queue)
		local steps = 0
		while Tick(queue) do
			steps = steps + 1
			if steps > 100 then
				error("the warm-up does not end")
			end
		end
		return steps
	end

	-- 650 items (more than two steps of 300 keys), some tied on units sold per day.
	local function BigRows(shift)
		local rows = {}
		for i = 1, 650 do
			rows[Key(1000 + i)] = { sold = ((i * 7 + shift) % 53) + 1, typical = 100 + i }
		end
		return rows
	end

	local function SameRanking(a, b, msg)
		AssertEq(Keys(a), Keys(b), msg .. ": the same items in the same order")
		for i = 1, #a do
			AssertEq(a[i].salesPerDay, b[i].salesPerDay, msg .. ": sold per day of row " .. i)
			AssertEq(a[i].lowest, b[i].lowest, msg .. ": row price of row " .. i)
			AssertEq(a[i].typical, b[i].typical, msg .. ": market of row " .. i)
		end
	end

	Test("Top sellers warm-up: the chunked ranking equals the synchronous build; onDone gets it", function()
		local direct = nil
		WithProvider(FakeProvider(BigRows(0)), function()
			direct = PE.GetTopSellers()
		end)
		WithTimer(function(queue)
			local got = nil
			WithProvider(FakeProvider(BigRows(0)), function()
				PE.WarmTopSellers(function(list)
					got = list
				end)
				AssertEq(got, nil, "nothing is built in the call itself")
				AssertEq(#queue, 1, "the first chunk waits for the next frame")
				local steps = Drain(queue)
				AssertTrue(steps >= 3, "650 items take at least three chunks (ran " .. steps .. ")")
				AssertTrue(got ~= nil, "onDone received the ranking")
				AssertTrue(PE.GetTopSellers() == got, "GetTopSellers answers the same cached list")
				SameRanking(got, direct, "warm-up")
			end)
		end)
	end)

	Test("Top sellers warm-up: a data version change mid-warm-up restarts it for the new data and keeps onDone", function()
		local rows = BigRows(0)
		local provider = FakeProvider(rows)
		local got, calls = nil, 0
		WithTimer(function(queue)
			WithProvider(provider, function()
				PE.WarmTopSellers(function(list)
					calls = calls + 1
					got = list
				end)
				AssertTrue(Tick(queue), "the first chunk is queued")
				AssertEq(got, nil, "not ready after one chunk")
				rows[Key(1001)] = { sold = 999, typical = 5 } -- the provider data changes mid-warm-up
				provider.Bump()
				Drain(queue)
				AssertEq(calls, 1, "onDone runs once, when the restarted warm-up ends")
				AssertEq(got[1].key, Key(1001), "the changed data ranks first")
			end)
		end)
		local expected = nil
		WithProvider(FakeProvider(rows), function()
			expected = PE.GetTopSellers()
		end)
		SameRanking(got, expected, "restarted warm-up")
	end)

	Test("Top sellers warm-up: without a warm-up GetTopSellers builds synchronously; a cached ranking starts nothing", function()
		WithTimer(function(queue)
			WithProvider(FakeProvider(BigRows(3)), function()
				local list = PE.GetTopSellers()
				AssertEq(#list, 650, "every item with sales is ranked")
				AssertEq(#queue, 0, "nothing is scheduled")
				local answered = false
				PE.WarmTopSellers(function(cached)
					answered = cached == list
				end)
				AssertTrue(answered, "a cached ranking answers onDone at once")
				AssertEq(#queue, 0, "and starts no warm-up")
			end)
		end)
	end)

	Test("Top sellers warm-up: a GetTopSellers call during the warm-up drops it and answers its onDone", function()
		WithTimer(function(queue)
			local calls, got = 0, nil
			WithProvider(FakeProvider(BigRows(5)), function()
				PE.WarmTopSellers(function(list)
					calls = calls + 1
					got = list
				end)
				Tick(queue)
				local list = PE.GetTopSellers()
				AssertEq(calls, 1, "the waiting onDone is answered with the built ranking")
				AssertTrue(got == list, "with the same list")
				AssertEq(#list, 650, "complete")
				Drain(queue)
				AssertEq(calls, 1, "the dropped warm-up does nothing more")
				AssertTrue(PE.GetTopSellers() == list, "and the cache holds")
			end)
		end)
	end)

	Test("Top sellers warm-up: without the client's timer the ranking is built at once", function()
		local realTimer = _G.C_Timer
		_G.C_Timer = nil
		local ok, err = pcall(function()
			WithProvider(FakeProvider(BigRows(7)), function()
				local got = nil
				PE.WarmTopSellers(function(list)
					got = list
				end)
				AssertEq(#got, 650, "built synchronously, onDone at once")
				AssertTrue(PE.GetTopSellers() == got, "and cached")
			end)
		end)
		_G.C_Timer = realTimer
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------- sales data (the "Más vendidos" offer)
	Test("Sales data: no provider, or a provider with no units sold per day, answers false", function()
		WithProvider(nil, function()
			AssertEq(PE.HasSalesData(), false, "no provider")
		end)
		WithProvider(FakeProvider({ [Key(1)] = { typical = 1000 }, [Key(2)] = {} }), function()
			PE.ResetForTests()
			AssertEq(PE.HasSalesData(), false, "prices but no units sold")
		end)
	end)

	Test("Sales data: one item with units sold per day answers true, and the answer follows the provider data version", function()
		local rows = { [Key(1)] = { typical = 1000 }, [Key(2)] = { sold = 0.5 } }
		local provider = FakeProvider(rows)
		WithProvider(provider, function()
			PE.ResetForTests()
			AssertEq(PE.HasSalesData(), true, "one item sold")
			rows[Key(2)] = nil
			provider.Bump()
			AssertEq(PE.HasSalesData(), false, "the new data version has no sales: false")
			rows[Key(1)] = { sold = 3 }
			provider.Bump()
			AssertEq(PE.HasSalesData(), true, "and true again when the data have sales")
		end)
	end)

	Test("Sales data: while the ranking is built in chunks the answer is nil; onReady gets the answer once it is built", function()
		WithTimer(function(queue)
			WithProvider(FakeProvider(BigRows(0)), function()
				PE.ResetForTests()
				local ready = 0
				AssertEq(PE.HasSalesData(function() ready = ready + 1 end), nil, "the ranking is not built yet")
				AssertEq(ready, 0, "onReady waits for the warm-up")
				Drain(queue)
				AssertEq(ready, 1, "onReady ran once the ranking was built")
				AssertEq(PE.HasSalesData(), true, "the answer is then read from the cached ranking")
			end)
		end)
	end)

	-- ---------------------------------------------------------------- neutral / other houses
	local function FakeHouseProvider(ownRows, houses)
		local provider = FakeProvider(ownRows)
		provider.houseSalesReads = 0
		provider.housePriceReads = 0
		function provider.GetHouseItemIds(houseKey)
			local data = houses[houseKey]
			if not data then
				return {}
			end
			local ids = {}
			for id in pairs(data) do
				ids[#ids + 1] = id
			end
			table.sort(ids)
			return ids
		end
		function provider.GetHouseSalesPerDay(houseKey, id)
			provider.houseSalesReads = provider.houseSalesReads + 1
			local data = houses[houseKey]
			local row = data and data[id] or nil
			return row and row.sold or nil
		end
		function provider.GetHouseItemPrices(houseKey, key)
			provider.housePriceReads = provider.housePriceReads + 1
			local id = Agio.ItemKey.ToID(key)
			local data = houses[houseKey]
			local row = id and data and data[id] or nil
			if not row then
				return nil
			end
			return { lowest = row.lowest, typical = row.typical, salesPerDay = row.sold }
		end
		return provider
	end

	Test("Neutral top sellers: ranked by neutral house sales via GetHouseSalesPerDay, never regional sales", function()
		local ownRows = {
			["i:910001"] = { sold = 500, typical = 100 },
			["i:910002"] = { sold = 400, typical = 100 },
		}
		local neutral = {
			[910001] = { sold = 2, typical = 200 },
			[910002] = { sold = 15, typical = 300 },
			[910003] = { typical = 400 }, -- no neutral sales, must be left out
		}
		local provider = FakeHouseProvider(ownRows, { neutral = neutral })
		WithProvider(provider, function()
			PE.ResetForTests()
			local ownList = PE.GetTopSellers()
			local neutralList = PE.GetTopSellers("neutral")
			AssertEq(Keys(ownList), "i:910001,i:910002", "own house keeps its regional ranking")
			AssertEq(Keys(neutralList), "i:910002,i:910001", "neutral house ranks by its own sales")
			AssertEq(neutralList[1].salesPerDay, 15, "neutral sold figure is kept")
			AssertTrue(provider.houseSalesReads >= 3, "GetHouseSalesPerDay was used")
			AssertEq(provider.housePriceReads, 0, "GetHouseItemPrices was not used to build the ranking")
		end)
	end)

	Test("Neutral top sellers: own and neutral caches and warm-ups are separate and do not cancel each other", function()
		local ownRows = BigRows(0)
		local neutral = {}
		for i = 1, 350 do
			neutral[920000 + i] = { sold = 1000 - i }
		end
		local provider = FakeHouseProvider(ownRows, { neutral = neutral })
		WithTimer(function(queue)
			WithProvider(provider, function()
				PE.ResetForTests()
				local ownGot, neutralGot = nil, nil
				PE.WarmTopSellers(function(list) ownGot = list end)
				PE.WarmTopSellers(function(list) neutralGot = list end, "neutral")
				AssertEq(#queue, 2, "both warm-ups schedule their own chunks")
				Drain(queue)
				AssertTrue(ownGot ~= nil and neutralGot ~= nil, "both warm-ups finish without cancelling each other")
				AssertEq(#ownGot, 650, "own ranking complete")
				AssertEq(#neutralGot, 350, "neutral ranking complete")
				AssertTrue(PE.GetTopSellers() == ownGot, "own cache holds")
				AssertTrue(PE.GetTopSellers("neutral") == neutralGot, "neutral cache holds")
				local ownHouse = Agio.AH and Agio.AH.PlayerHouseKey and Agio.AH.PlayerHouseKey() or nil
				if ownHouse then
					AssertTrue(PE.GetTopSellers(ownHouse) == ownGot, "explicit own house key shares the own cache")
				end
			end)
		end)
	end)

	Test("Neutral top sellers: no data answers false and follows the provider data version", function()
		local houses = {}
		local provider = FakeHouseProvider({}, houses)
		WithProvider(provider, function()
			PE.ResetForTests()
			AssertEq(PE.HasSalesData(nil, "neutral"), false, "no neutral data -> false")
			houses.neutral = { [930001] = { sold = 3 } }
			provider.Bump()
			AssertEq(PE.HasSalesData(nil, "neutral"), true, "new data version with neutral sales -> true")
			local first = PE.GetTopSellers("neutral")
			AssertEq(Keys(first), "i:930001", "neutral item ranked")
			houses.neutral[930002] = { sold = 9 }
			provider.Bump()
			local second = PE.GetTopSellers("neutral")
			AssertTrue(second ~= first, "data version change rebuilds neutral ranking")
			AssertEq(Keys(second), "i:930002,i:930001", "updated neutral sales take effect")
		end)
	end)

	Test("Neutral top sellers: ranking keeps at most the best 1,000 entries", function()
		local neutral = {}
		for i = 1, 1050 do
			neutral[940000 + i] = { sold = i }
		end
		local provider = FakeHouseProvider({}, { neutral = neutral })
		WithProvider(provider, function()
			PE.ResetForTests()
			local list = PE.GetTopSellers("neutral")
			AssertEq(#list, 1000, "capped at 1,000 entries")
			AssertEq(list[1].salesPerDay, 1050, "best item is first")
			AssertEq(list[1000].salesPerDay, 51, "1,000th best item is last")
		end)
	end)

	Test("Neutral top sellers: incremental trim above 4,000 items equals a full sort cut to 1,000 (ties included)", function()
		local neutral = {}
		local expected = {}
		for i = 1, 4505 do
			local id = 950000 + i
			-- Deliberate ties across the 4,000 trim boundary and the 1,000 cut boundary.
			local sold = ((i * 37) % 120) + 1
			neutral[id] = { sold = sold }
			expected[#expected + 1] = { key = "i:" .. tostring(id), salesPerDay = sold }
		end
		table.sort(expected, function(a, b)
			if a.salesPerDay ~= b.salesPerDay then
				return a.salesPerDay > b.salesPerDay
			end
			return a.key < b.key
		end)
		for i = #expected, 1001, -1 do
			expected[i] = nil
		end
		local provider = FakeHouseProvider({}, { neutral = neutral })
		WithProvider(provider, function()
			PE.ResetForTests()
			local list = PE.GetTopSellers("neutral")
			AssertEq(#list, 1000, "trimmed to 1,000 entries")
			AssertEq(Keys(list), Keys(expected), "matches full sort cut to 1,000 with ties")
			AssertEq(list[1].salesPerDay, expected[1].salesPerDay, "top sold value matches")
			AssertEq(list[1000].salesPerDay, expected[1000].salesPerDay, "1,000th sold value matches")
		end)
	end)

	Test("Buy tab list: the name takes the room its row's figures leave", function()
		local Nav = Agio.UI.BuyNavPanel
		local cols = { iconX = -5, pctX = -30, priceX = -80 }
		local C = Nav.COLUMN
		AssertEq(Nav.NameEdge(cols, true, 40, 30), 80 + 40 + C.COL_GAP, "with a price: up to the price text, not its whole column")
		AssertEq(Nav.NameEdge(cols, true, 0, 30), 30 + 30 + C.COL_GAP, "without a price: up to the %")
		AssertEq(Nav.NameEdge(cols, true, 0, 0), 5 + C.ICON + C.COL_GAP, "with neither: up to the hide icon")
		AssertEq(Nav.NameEdge(cols, false, 0, 0), 30, "a plain list with neither: up to the row's edge")
		AssertEq(Nav.HasPct({ { marketPrice = 0 }, {} }), false, "no market value in the list: no % column")
		AssertEq(Nav.HasPct({ {}, { marketPrice = 5 } }), true, "one is enough to keep the column")
	end)
end
