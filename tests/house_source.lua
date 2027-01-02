-- Offline tests of the source that answers each house (docs/spec/02, "Which source answers a house"): the Agio Sync file, its saved
-- copy and the website download compete by date, one winner per house, and the history has its own winner.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/house_source.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Bridge, Pricebook, SavedPrices, WebPrices, PriceDates =
		Agio.MarketProvider, Agio.Pricebook, Agio.SavedPrices, Agio.WebPrices, Agio.PriceDates
	local Tables = assert(loadfile("../tests/fixtures/sync_tables.lua"))()
	local KEY, ID = "i:990100", 990100
	local COPIES = { "AgioPricesCopy", "AgioHousesCopy", "AgioRealmsCopy", "AgioHistoryCopy" }

	-- Today, so a copy is never from the future.
	local TODAY = math.floor(_G.time() / 86400)
	local function Iso(day)
		return os.date("!%Y-%m-%d", day * 86400)
	end

	-- A clean state for US Normal Horde, without the client's timer (the packing runs at once), restored after.
	local function Fresh(fn)
		local saved = {
			scope = Bridge.GetActiveRegionRuleset, timer = _G.C_Timer, load = Agio.AddonsAdapter.Load, current = Agio.Characters.GetCurrent, get = Agio.Config.Get,
			ns = {},
		}
		for _, field in ipairs({ "PricebookData", "PricebookHistory", "PricebookHouses", "PricebookClientStatus" }) do
			saved.ns[field] = _G.TestAddonNs[field]
			_G.TestAddonNs[field] = nil
		end
		local function Reset()
			Pricebook.ResetForTests()
			SavedPrices.ResetForTests()
			Bridge.ResetForTests()
			for _, name in ipairs(COPIES) do
				_G[name] = nil
			end
		end
		Reset()
		_G.C_Timer = nil
		Agio.AddonsAdapter.Load = function() return true end
		Bridge.GetActiveRegionRuleset = function() return "us.normal" end
		Agio.Characters.GetCurrent = function() return { faction = "Horde", realm = "Test" } end
		-- Every house is downloaded.
		Agio.Config.Get = function(key, ...)
			if key == "priceDownload" then
				return Agio.PriceDownload.Preset("full")
			end
			return saved.get(key, ...)
		end
		WebPrices.ApplyScope("us", "normal")
		local ok, err = pcall(fn)
		Reset()
		Bridge.GetActiveRegionRuleset, _G.C_Timer = saved.scope, saved.timer
		Agio.AddonsAdapter.Load, Agio.Characters.GetCurrent = saved.load, saved.current
		Agio.Config.Get = saved.get
		for field, value in pairs(saved.ns) do
			_G.TestAddonNs[field] = value
		end
		Bridge.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- The three sources of the own house (day offsets from today; nil: the source is missing).
	local function Own(file, copy, web)
		_G.AgioPricesCopy = copy and { format = 1, active = Tables.Active({ base = 2000, date = Iso(TODAY + copy) }) } or nil
		SavedPrices.Offer("Agio_Prices", { A = file and Tables.Active({ base = 1000, date = Iso(TODAY + file) }) or nil }, { active = "A" })
		SavedPrices.Settle("Agio_Prices")
		if web then
			WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY + web) * 24 + 5 }))
		end
	end

	-- The three sources of the neutral house.
	local function Neutral(file, copy, web)
		_G.AgioHousesCopy = copy and {
			format = 1, houses = Tables.Houses({ houses = { neutral = { base = 2000, date = Iso(TODAY + copy) } } }),
		} or nil
		local houses = file and { neutral = { base = 1000, date = Iso(TODAY + file) } } or {}
		SavedPrices.Offer("Agio_Houses", { H = Tables.Houses({ houses = houses }) }, { houses = "H" })
		SavedPrices.Settle("Agio_Houses")
		if web then
			WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY + web) * 24 + 5, faction = "neutral" }))
		end
	end

	-- The rule, written apart from the code: the newest day, and at the same day file, copy, web.
	local function Expected(file, copy, web)
		local base, best = nil, nil
		for _, source in ipairs({ { file, 1000 }, { copy, 2000 }, { web, 3000 } }) do
			if source[1] and (best == nil or source[1] > best) then
				best, base = source[1], source[2]
			end
		end
		return base, best
	end

	local OFFSETS = { false, -3, -2, -1 }

	Test("House source: every order of file, copy and website by date, for the own house, in every reader", function()
		for _, file in ipairs(OFFSETS) do
			for _, copy in ipairs(OFFSETS) do
				for _, web in ipairs(OFFSETS) do
					Fresh(function()
						Own(file, copy, web)
						local base, day = Expected(file, copy, web)
						local where = ("file %s, copy %s, web %s"):format(tostring(file), tostring(copy), tostring(web))
						local row = Bridge.GetItemPrices(KEY)
						AssertEq(row and row.lowest, base, where .. ": price")
						AssertEq(row and row.source, base and (base == 3000 and "web_prices" or "provider"), where .. ": source")
						local house = Bridge.GetHouseItemPrices("horde", KEY)
						AssertEq(house and house.lowest, base, where .. ": price of the house")
						AssertEq(#Bridge.GetHouseItemIds("horde"), base and 3 or 0, where .. ": items")
						AssertEq(#Bridge.GetAllItemKeys(), base and 3 or 0, where .. ": item keys")
						AssertEq(Bridge.GetHouseAsOfDay("horde"), day and TODAY + day, where .. ": day")
						AssertEq(Bridge.GetStats().source, base and (base == 3000 and "web_prices" or "provider"), where .. ": statistics")
					end)
				end
			end
		end
	end)

	Test("House source: every order of file, copy and website by date, for another house, in every reader", function()
		for _, file in ipairs(OFFSETS) do
			for _, copy in ipairs(OFFSETS) do
				for _, web in ipairs(OFFSETS) do
					Fresh(function()
						Neutral(file, copy, web)
						local base, day = Expected(file, copy, web)
						local where = ("file %s, copy %s, web %s"):format(tostring(file), tostring(copy), tostring(web))
						local row = Bridge.GetHouseItemPrices("neutral", KEY)
						AssertEq(row and row.lowest, base, where .. ": price")
						AssertEq(Bridge.GetHouseSalesPerDay("neutral", ID), base and 1.5, where .. ": units sold per day")
						AssertEq(#Bridge.GetHouseItemIds("neutral"), base and 3 or 0, where .. ": items")
						AssertEq(Bridge.GetHouseAsOfDay("neutral"), day and TODAY + day, where .. ": day")
						AssertEq(Bridge.GetHouseItemPrices("horde", KEY), nil, where .. ": the own house has no source")
					end)
				end
			end
		end
	end)

	Test("House source: a day and an hour of the same day are equal, two hours are compared", function()
		AssertEq(PriceDates.IsNewer({ hour = 48 }, { day = 2 }), false, "an hour does not beat its own day")
		AssertEq(PriceDates.IsNewer({ day = 2 }, { hour = 71 }), false, "nor the day its last hour")
		AssertEq(PriceDates.IsNewer({ hour = 72 }, { day = 2 }), true, "the next day does")
		AssertEq(PriceDates.IsNewer({ hour = 50 }, { hour = 49, day = 2 }), true, "two hours of one day")
		AssertEq(PriceDates.IsNewer({ hour = 50 }, {}), false, "no date is not older")
		AssertEq(PriceDates.IsNewer({}, { day = 2 }), false, "and not newer")
		for _, case in ipairs({ { 7, 1000, "the file has the newer hour" }, { 5, 1000, "the same hour" }, { 3, 3000, "the website has the newer hour" } }) do
			Fresh(function()
				local ns = { A = Tables.Active({ base = 1000, date = Iso(TODAY - 1), hour = (TODAY - 1) * 24 + case[1] }) }
				SavedPrices.Offer("Agio_Prices", ns, { active = "A" })
				SavedPrices.Settle("Agio_Prices")
				WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY - 1) * 24 + 5 }))
				AssertEq(Bridge.GetItemPrices(KEY).lowest, case[2], case[3])
			end)
		end
	end)

	Test("House source: an item that the winner does not have is not taken from the loser", function()
		Fresh(function()
			SavedPrices.Offer("Agio_Prices", { A = Tables.Active({ base = 1000, date = Iso(TODAY - 3), from = 990200 }) }, { active = "A" })
			SavedPrices.Settle("Agio_Prices")
			WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY - 1) * 24 }))
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 3000, "the website answers")
			AssertEq(Bridge.GetItemPrices("i:990200"), nil, "an item only in the older pricebook")
			AssertEq(Bridge.GetHouseItemPrices("horde", "i:990200"), nil, "and in the house read")
		end)
		Fresh(function()
			Neutral(-1, false, -3)
			WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY - 3) * 24, faction = "neutral", from = 990200 }))
			AssertEq(Bridge.GetHouseItemPrices("neutral", "i:990200"), nil, "an item only in the older website file")
			AssertEq(Bridge.GetHouseSalesPerDay("neutral", 990200), nil, "and its units sold")
		end)
	end)

	Test("House source: each house has its own winner", function()
		Fresh(function()
			Own(-1, false, -2)
			Neutral(-3, false, -2)
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "the own house: Agio Sync")
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY).lowest, 3000, "the neutral house: the website")
			WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY - 2) * 24, faction = "alliance" }))
			AssertEq(Bridge.GetHouseItemPrices("alliance", KEY).lowest, 3000, "a house that only the website has")
		end)
	end)

	Test("House source: a website download of another realm never answers", function()
		Fresh(function()
			Own(-3, false, false)
			WebPrices.Add(Tables.Web({ base = 3000, hour = TODAY * 24, ruleset = "pvp" }))
			WebPrices.Add(Tables.Web({ base = 3000, hour = TODAY * 24, region = "eu" }))
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "Agio Sync answers")
		end)
	end)

	Test("House source: a table that arrives in the middle of the session is compared again", function()
		Fresh(function()
			Own(-3, false, false)
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1000, "Agio Sync alone")
			WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY - 2) * 24 }))
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 3000, "a newer download")
			Pricebook.Set("active", Tables.Active({ base = 1500, date = Iso(TODAY - 1) }))
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1500, "a newer pricebook")
		end)
	end)

	Test("House source: the history has a winner of its own", function()
		local function Case(syncDay, webDay, webHistory, want, why)
			Fresh(function()
				Own(-1, false, false)
				if syncDay then
					SavedPrices.Offer("Agio_History", { H = Tables.History({ base = 1000, date = Iso(TODAY + syncDay) }) }, { history = "H" })
					SavedPrices.Settle("Agio_History")
				end
				WebPrices.Add(Tables.Web({ base = 3000, hour = (TODAY + webDay) * 24 + 5, history = webHistory }))
				local points = Bridge.GetHistoryPoints(KEY)
				AssertEq(points and points.daily[1].lowest, want, why)
				AssertEq(Bridge.HasHistory(), want ~= nil, why .. ": there is history")
				AssertEq(Bridge.HasWebHistory(), want == 3000, why .. ": from the website")
				AssertEq(Bridge.IsHistoryAllItems(), want == 1000, why .. ": of all the items")
			end)
		end
		Case(-2, -1, true, 3000, "a newer website history")
		Case(-1, -2, true, 1000, "an older website history")
		Case(-1, -1, true, 1000, "the same day")
		Case(-2, -1, false, 1000, "a newer website file without history")
		Case(nil, -3, true, 3000, "only the website has history, and Agio Sync the prices")
		Case(nil, -3, false, nil, "nobody has history")
	end)

	Test("House source: the choice is made once, not at each price read", function()
		Fresh(function()
			Own(-2, false, -1)
			Bridge.GetItemPrices(KEY)
			local compared, real = 0, PriceDates.IsNewer
			PriceDates.IsNewer = function(...)
				compared = compared + 1
				return real(...)
			end
			for i = 1, 50 do
				Bridge.GetItemPrices(KEY)
				Bridge.GetHouseItemPrices("horde", "i:" .. (ID + i % 3))
			end
			PriceDates.IsNewer = real
			AssertEq(compared, 0, "comparisons in 100 reads")
		end)
	end)

	Test("House source: Agio never changes the website tables", function()
		Fresh(function()
			local opts = { base = 3000, hour = (TODAY - 1) * 24, history = true }
			local web, untouched = Tables.Web(opts), Tables.Web(opts)
			-- The fields that two tables do not share, or nil.
			local function Difference(a, b)
				for _, pair in ipairs({ { a, b }, { b, a } }) do
					for k, v in pairs(pair[1]) do
						local other = pair[2][k]
						local inner = type(v) == "table" and type(other) == "table" and Difference(v, other)
						if inner or (type(v) ~= "table" and v ~= other) or type(v) ~= type(other) then
							return tostring(k)
						end
					end
				end
				return nil
			end
			Own(-2, -3, false)
			WebPrices.Add(web)
			Bridge.GetItemPrices(KEY)
			Bridge.GetHistoryPoints(KEY)
			Bridge.GetAllItemKeys()
			AssertEq(Difference(web, untouched), nil, "the website table")
			AssertTrue(_G.AgioPricesCopy ~= nil and _G.AgioPricesCopy.active.items.data[ID] == nil, "the copy holds the Agio Sync rows, packed")
			AssertEq(_G.AgioPricesCopy.web, nil, "and nothing of the website")
		end)
	end)
end
