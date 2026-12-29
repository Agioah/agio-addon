-- Offline tests for the live house readings (Core/HouseLatest.lua): the last reading of every house, the own one included,
-- its 90-day retention, the event HOUSE_PRICES_UPDATED, the readings of a search answer and of a browse, the Full Scan with
-- the house fixed at its start (Data/AuctionScanner.lua), History365.RecordScan with a fixed house, and the own house of the
-- house prices (PriceEngine.GetHousePrices). Loaded by tests/run.lua after tests/house_prices.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local HouseLatest = Agio.HouseLatest
	local PE = Agio.PriceEngine
	local History = Agio.History365
	local AH = Agio.AH
	local Scanner = Agio.AuctionScanner
	local Query = Agio.AH.Query
	local Api = Agio.AH.Api
	local Bridge = Agio.MarketProvider

	local DAY = 86400
	local TODAY = 20440        -- the fixed UTC day key of the clock tests (WithNow)
	local NOW = TODAY * DAY + 43200
	local SERIES = "us.normal.horde" -- the active series of the offline tests (tests/run.lua)
	local CLIENT_NAMES = { "UnitExists", "UnitFactionGroup", "UnitName" }
	local HOUSE_EVENT = Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED
	local FINISHED_EVENT = Agio.Contracts.EVENTS.FULL_SCAN_FINISHED
	local ITEM = 990031      -- items of these tests: no fixture or other test uses them
	local KEY = "i:990031"

	local function Today()
		return Agio.HistoryStore.TodayKey()
	end

	-- Runs fn with a fresh core saved table (Agio.db), restored after.
	local function WithDb(fn)
		local saved = Agio.db
		Agio.db = {}
		local ok, err = pcall(fn)
		Agio.db = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the active region.ruleset stubbed, restored after.
	local function WithScope(scope, fn)
		local saved = Bridge.GetActiveRegionRuleset
		Bridge.GetActiveRegionRuleset = function() return scope end
		local ok, err = pcall(fn)
		Bridge.GetActiveRegionRuleset = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the player's faction (the character registry), restored after.
	local function WithFaction(faction, fn)
		local characters = Agio.Characters
		local saved = characters.GetCurrent
		characters.GetCurrent = function() return { faction = faction } end
		local ok, err = pcall(fn)
		characters.GetCurrent = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the clock fixed at NOW, restored after.
	local function WithNow(fn)
		local saved = _G.time
		_G.time = function() return NOW end
		local ok, err = pcall(fn)
		_G.time = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn and returns the Agio.Log calls of one module and event as { level, data } (the real log still runs).
	local function CaptureLogs(mod, evt, fn)
		local real = Agio.Log
		local seen = {}
		Agio.Log = function(level, m, e, msg, data, ...)
			if m == mod and e == evt then
				seen[#seen + 1] = { level = level, data = data }
			end
			return real(level, m, e, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = real
		if not ok then
			error(err, 0)
		end
		return seen
	end

	-- Subscribes to an event; the returned list receives the first argument of every emit (the payload). The listener stays
	-- for the rest of the run, so each test reads only its own list.
	local function Listen(name)
		local got = {}
		Agio.Events.On(name, function(payload)
			got[#got + 1] = payload
		end)
		return got
	end

	-- Sets the client's answer for the auctioneer: "neutral" (no faction group) or "faction" (Horde).
	local function SetNpc(house)
		_G.UnitExists = function(unit) return unit == "npc" end
		_G.UnitFactionGroup = function(unit)
			if unit == "npc" and house == "faction" then
				return "Horde"
			end
			return nil
		end
		_G.UnitName = function() return "Thrall" end
	end

	-- Runs fn with the client's names saved and restored, and the window closed after.
	local function WithClient(fn)
		local saved = {}
		for i = 1, #CLIENT_NAMES do
			saved[CLIENT_NAMES[i]] = _G[CLIENT_NAMES[i]]
		end
		local ok, err = pcall(fn)
		for i = 1, #CLIENT_NAMES do
			_G[CLIENT_NAMES[i]] = saved[CLIENT_NAMES[i]]
		end
		AH.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- A fresh history store for the test (the bookkeeping of the scans starts empty).
	local function FreshHistory()
		_G.AgioHistoryStore = nil
		_G.AgioHistoryStore = {}
		History.ResetLRU()
		History.EnsureDB()
	end

	-- Store: every house, the own one included -------------------------------------------------------------------

	Test("Live store: RecordFor keeps the time it is given, reads no open house and logs nothing per item", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithScope("us.normal", function()
				WithClient(function()
					SetNpc("faction")
					AH.HandleShow()
					local logs = CaptureLogs("house", "reading.routed", function()
						AssertEq(HouseLatest.RecordFor("neutral", KEY, 5000, 1000), true, "a reading of another house is stored")
						AssertEq(HouseLatest.RecordFor("horde", KEY, 6000, 2000), true, "a reading of the own house is stored")
						AssertEq(HouseLatest.RecordFor("horde", KEY, 6100), true, "without a time it is read now")
					end)
					AssertEq(#logs, 0, "the open house is not read and nothing is logged per item")
					local copper, t = HouseLatest.Get("neutral", KEY)
					AssertEq(copper, 5000, "the neutral reading")
					AssertEq(t, 1000, "with the time given")
					AssertEq(HouseLatest.Get("horde", ITEM), 6100, "the own house keeps its last reading")
					AssertTrue(select(2, HouseLatest.Get("horde", ITEM)) > 2000, "a reading without a time is read now")
					AssertEq(HouseLatest.RecordFor("horde", KEY, 0, 1), false, "a zero price is not stored")
				end)
			end)
		end)
	end)

	Test("Live store: RouteReading returns routed and the real stored flag, for the own house, another house and no house", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithClient(function()
						SetNpc("faction")
						AH.HandleShow()
						local routed, stored = HouseLatest.RouteReading(KEY, 6200)
						AssertEq(routed, false, "the own house is not routed away from the history")
						AssertEq(stored, true, "and its reading is stored")
						AH.HandleClosed()

						SetNpc("neutral")
						AH.HandleShow()
						local logs = CaptureLogs("house", "reading.routed", function()
							routed, stored = HouseLatest.RouteReading(KEY, 0)
						end)
						AssertEq(routed, true, "another house is routed")
						AssertEq(stored, false, "a zero price is not stored, and the log says so")
						AssertEq(#logs, 1, "one debug line for the routed reading")
						AssertEq(logs[1].data.stored, false, "the log reports the real stored flag")
						AssertEq(logs[1].data.house, "neutral", "and the house")
						routed, stored = HouseLatest.RouteReading(KEY, 4900)
						AssertEq(routed, true, "a neutral reading is routed")
						AssertEq(stored, true, "and stored")
						AH.HandleClosed()

						routed, stored = HouseLatest.RouteReading(KEY, 4900)
						AssertEq(routed, false, "no house open: not routed")
						AssertEq(stored, false, "and nothing stored")
					end)
				end)
			end)
		end)
	end)

	-- Retention: entries older than 90 days are dropped, once per bucket and session ------------------------------

	Test("Live store: an entry 91 days old is dropped, one 89 days old is kept, and the bucket is pruned once per session", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithScope("us.normal", function()
				WithNow(function()
					Agio.db.houseLatest = {
						["us.normal.neutral"] = {
							["i:" .. ITEM] = "1000:" .. (NOW - 91 * DAY),
							["i:" .. (ITEM + 1)] = "2000:" .. (NOW - 89 * DAY),
						},
					}
					local logs = CaptureLogs("house", "latest.pruned", function()
						AssertEq(HouseLatest.Get("neutral", ITEM), nil, "the 91-day-old entry is dropped")
						AssertEq(HouseLatest.Get("neutral", ITEM + 1), 2000, "the 89-day-old entry is kept")
					end)
					AssertEq(#logs, 1, "one prune line for the bucket")
					AssertEq(logs[1].level, "info", "at info level")
					AssertEq(logs[1].data.removed, 1, "with the count removed")
					AssertEq(logs[1].data.kept, 1, "and the count kept")

					-- The same session: an old entry written again is not pruned by the next access.
					Agio.db.houseLatest["us.normal.neutral"]["i:" .. ITEM] = "1000:" .. (NOW - 91 * DAY)
					local again = CaptureLogs("house", "latest.pruned", function()
						AssertEq(HouseLatest.Get("neutral", ITEM), 1000, "not pruned again in this session")
					end)
					AssertEq(#again, 0, "no second prune line in this session")

					-- A new session (the reset) prunes the bucket at its next access.
					HouseLatest.ResetForTests()
					AssertEq(HouseLatest.Get("neutral", ITEM), nil, "pruned at the first access of the new session")
				end)
			end)
		end)
		HouseLatest.ResetForTests()
	end)

	-- Notify: the event ------------------------------------------------------------------------------------------

	Test("Live notify: HOUSE_PRICES_UPDATED carries the house, the keys (nil for all), the source and the time", function()
		local got = Listen(HOUSE_EVENT)
		AssertEq(HOUSE_EVENT, "HOUSE_PRICES_UPDATED", "the event name")
		AssertEq(Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED, HOUSE_EVENT, "registered in the contracts")
		WithNow(function()
			local before = #got
			HouseLatest.Notify("neutral", nil, "fullscan")
			HouseLatest.Notify("horde", { KEY }, "search")
			HouseLatest.Notify("goblin", nil, "browse")
			AssertEq(#got - before, 2, "an unknown house emits nothing")
			local full = got[before + 1]
			AssertEq(full.house, "neutral", "the house")
			AssertEq(full.keys, nil, "keys nil: every item of the house")
			AssertEq(full.source, "fullscan", "the source")
			AssertEq(full.at, NOW, "the time of the emit")
			local search = got[before + 2]
			AssertEq(search.house, "horde", "the own house too")
			AssertEq(search.keys[1], KEY, "the keys given")
			AssertEq(search.source, "search", "the source")
		end)
	end)

	-- Search answers and browses: one event each ------------------------------------------------------------------


	-- Runs fn with the client's commodity answer of one item holding these rows (the rows the client lists, sorted by price).
	local function WithCommodityRows(rows, fn)
		local saved = _G.C_AuctionHouse
		_G.C_AuctionHouse = {
			GetNumCommoditySearchResults = function() return #rows end,
			GetCommoditySearchResultInfo = function(_, i) return rows[i] end,
		}
		local ok, err = pcall(fn)
		_G.C_AuctionHouse = saved
		if not ok then
			error(err, 0)
		end
	end

	Test("Live answers: a search answer emits one HOUSE_PRICES_UPDATED for the open house, own or other", function()
		FreshHistory()
		local got = Listen(HOUSE_EVENT)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithClient(function()
						SetNpc("neutral")
						AH.HandleShow()
						local before = #got
						WithCommodityRows({ { unitPrice = 4200 } }, function()
							Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", 990041)
						end)
						AssertEq(HouseLatest.Get("neutral", "i:990041"), 4200, "the answer's price, stored by the central recorder")
						AssertEq(#got - before, 1, "one event")
						AssertEq(got[before + 1].house, "neutral", "for the neutral house")
						AssertEq(got[before + 1].keys[1], "i:990041", "for the item of the answer")
						AssertEq(got[before + 1].source, "search", "from a search")
						AssertEq(Agio.PriceLatest.Get("i:990041"), nil, "the neutral answer never enters the player's history")
						AH.HandleClosed()

						SetNpc("faction")
						AH.HandleShow()
						before = #got
						WithCommodityRows({ { unitPrice = 3100 } }, function()
							Agio.Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", 990042)
						end)
						AssertEq(#got - before, 1, "the own house answer also emits one event")
						AssertEq(got[before + 1].house, "horde", "for the own house")
						AssertEq(Agio.PriceLatest.Get("i:990042").lowest, 3100, "and the own answer still enters the history")
						AssertEq(HouseLatest.Get("horde", "i:990042"), 3100, "and the own house keeps its reading")
						AH.HandleClosed()
					end)
				end)
			end)
		end)
	end)

	Test("Live answers: a browse emits one HOUSE_PRICES_UPDATED with the keys it recorded, and none without a price", function()
		FreshHistory()
		local got = Listen(HOUSE_EVENT)
		local savedGetBrowse = Api.GetBrowseResults
		local savedDisplay = Query.ResolveItemDisplay
		local savedLink = Api.GetItemLink
		Api.GetBrowseResults = function()
			return {
				{ itemKey = { itemID = 990051, itemLevel = 0, itemSuffix = 0 }, minPrice = 4000 },
				{ itemKey = { itemID = 990052, itemLevel = 0, itemSuffix = 0 }, minPrice = 0 },
				{ itemKey = { itemID = 990053, itemLevel = 0, itemSuffix = 0 }, minPrice = 2500 },
			}
		end
		Query.ResolveItemDisplay = function() return "Item", 1, 134400, true, false end
		Api.GetItemLink = function() return nil end
		local ok, err = pcall(function()
			WithDb(function()
				WithScope("us.normal", function()
					WithFaction("Horde", function()
						WithClient(function()
							SetNpc("neutral")
							AH.HandleShow()
							local before = #got
							Query.GetBrowseItems()
							AssertEq(#got - before, 1, "one event for the whole browse")
							AssertEq(got[before + 1].house, "neutral", "for the neutral house")
							AssertEq(#got[before + 1].keys, 2, "the two items that had a price")
							AssertEq(got[before + 1].keys[1], "i:990051", "the first")
							AssertEq(got[before + 1].keys[2], "i:990053", "the third")
							AssertEq(got[before + 1].source, "browse", "from a browse")
							AH.HandleClosed()

							SetNpc("faction")
							AH.HandleShow()
							before = #got
							Query.GetBrowseItems()
							AssertEq(#got - before, 1, "the own house browse emits one event too")
							AssertEq(got[before + 1].house, "horde", "for the own house")
							AssertEq(HouseLatest.Get("horde", "i:990053"), 2500, "the own readings are stored")
							AH.HandleClosed()
						end)
					end)
				end)
			end)
		end)
		Api.GetBrowseResults = savedGetBrowse
		Query.ResolveItemDisplay = savedDisplay
		Api.GetItemLink = savedLink
		if not ok then
			error(err, 0)
		end
	end)


	-- History365.RecordScan with a fixed house --------------------------------------------------------------------

	Test("History: RecordScan with a fixed house writes the player's history only for the own house, whatever window is open", function()
		FreshHistory()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithClient(function()
						local key1, key2 = "i:990061", "i:990062"
						SetNpc("neutral")
						AH.HandleShow()
						History.RecordScan(key1, 5000, 10, 3, Today(), nil, nil, "horde")
						AssertEq(Agio.PriceLatest.Get(key1).lowest, 5000, "fixed to the own house: written, though the neutral window is open")
						AssertEq(HouseLatest.Get("neutral", key1), nil, "the fixed house is not routed by the window")
						AH.HandleClosed()

						SetNpc("faction")
						AH.HandleShow()
						History.RecordScan(key2, 5000, 10, 3, Today(), nil, nil, "neutral")
						AssertEq(Agio.PriceLatest.Get(key2), nil, "fixed to the neutral house: the player's history takes nothing")
						AssertEq(HouseLatest.Get("neutral", key2), nil, "and HouseLatest is the caller's job, not RecordScan's")
						AssertEq(HouseLatest.Get("horde", key2), nil, "the own window does not change the fixed house")
						AH.HandleClosed()
					end)
				end)
			end)
		end)
	end)

	-- Full Scan: the house fixed at its start ----------------------------------------------------------------------

	-- Runs the client stubs of a replicate list of `count` items (first id `firstId`), with the timers queued: a list that
	-- is readable at once, the message system ready, and the scanner's own waiting timers left out of Drain.
	local function WithReplicate(rows, fn)
		local names = { "CanReplicate", "ReplicateItems", "CanReadReplicated", "GetNumReplicateItems", "GetReplicateItemRow", "IsMessageSystemReady" }
		local saved = {}
		for i = 1, #names do
			saved[names[i]] = Api[names[i]]
		end
		Api.CanReplicate = function() return true end
		Api.ReplicateItems = function() return true end
		Api.CanReadReplicated = function() return true end
		Api.GetNumReplicateItems = function() return #rows end
		Api.GetReplicateItemRow = function(index) return rows[index + 1] end
		Api.IsMessageSystemReady = function() return true end
		local savedTimer = _G.C_Timer
		local queue = {}
		_G.C_Timer = {
			After = function(sec, callback)
				queue[#queue + 1] = { sec = sec, fn = callback }
			end,
		}
		local ok, err = pcall(fn, queue)
		_G.C_Timer = savedTimer
		for i = 1, #names do
			Api[names[i]] = saved[names[i]]
		end
		if not ok then
			error(err, 0)
		end
	end

	-- Runs the queued timers in order. The waits of an own request (30 s and 120 s) are left out: a list that arrived makes
	-- them irrelevant. `before` runs before each timer and may change the window.
	local function Drain(queue, before)
		local i = 1
		while i <= #queue do
			local item = queue[i]
			i = i + 1
			if item.sec < 30 then
				if before then
					before()
				end
				item.fn()
			end
		end
	end

	-- One own Full Scan of `count` items from `firstId`, opened as `startHouse`. `switchWindow` runs once, the first time the
	-- scan is in its write phase: it may close the window or open another house. Returns the rows' keys and the events.
	local function RunOwnScan(startHouse, count, firstId, switchWindow)
		FreshHistory()
		Scanner.ResetForTests()
		local rows = {}
		for i = 1, count do
			rows[i] = { itemID = firstId + i - 1, count = 1, buyout = 1000 + i * 10 }
		end
		local finished = Listen(FINISHED_EVENT)
		local houses = Listen(HOUSE_EVENT)
		local switched = false
		local started, reason = nil, nil
		WithClient(function()
			Agio.AH.Gate.SetStateForTests(true, false)
			SetNpc(startHouse)
			AH.HandleShow()
			local ok, err = pcall(function()
				WithReplicate(rows, function(queue)
					started, reason = Scanner.StartFullScan()
					Scanner.HandleReplicateListForTests()
					Drain(queue, function()
						if not switched and Scanner.GetFullScanStatus().state == "writing" then
							switched = true
							switchWindow()
						end
					end)
				end)
			end)
			Agio.AH.Gate.SetStateForTests(false, false)
			AH.HandleClosed()
			if not ok then
				error(err, 0)
			end
		end)
		return { started = started, reason = reason, switched = switched, finished = finished, houses = houses, rows = rows }
	end

	-- Checks what a fixed-house scan wrote: its house has every row, the other house none, and the player's history
	-- (for the own house only) has the last row, which was written after the window changed.
	local function CheckScan(result, house, other, firstId, count)
		AssertEq(result.started, true, "the scan started")
		AssertEq(result.switched, true, "the window changed while the scan was writing")
		local lastKey = "i:" .. tostring(firstId + count - 1)
		local firstKey = "i:" .. tostring(firstId)
		AssertEq(HouseLatest.Get(house, firstKey), 1000 + 10, "the first row is the reading of the fixed house")
		AssertEq(HouseLatest.Get(house, lastKey), 1000 + count * 10, "the last row too, written after the change")
		AssertEq(HouseLatest.Get(other, firstKey), nil, "the other house gets none of the rows")
		AssertEq(HouseLatest.Get(other, lastKey), nil, "nor the last one")
		if house == "horde" then
			AssertEq(Agio.PriceLatest.Get(lastKey).lowest, 1000 + count * 10, "the own house's history gets the last row too")
		else
			AssertEq(Agio.PriceLatest.Get(lastKey), nil, "the neutral scan writes no player's history")
		end
		AssertEq(#result.finished, 1, "FULL_SCAN_FINISHED once")
		AssertEq(result.finished[1].outcome, "done", "the scan is done")
		AssertEq(result.finished[1].house, house, "FULL_SCAN_FINISHED carries the fixed house")
		local events = 0
		for i = 1, #result.houses do
			if result.houses[i].house == house then
				events = events + 1
				AssertEq(result.houses[i].keys, nil, "keys nil: every item of the house")
				AssertEq(result.houses[i].source, "fullscan", "from the Full Scan")
			end
		end
		AssertEq(events, 1, "HOUSE_PRICES_UPDATED once for the house, after the write")
		AssertEq(#result.houses, 1, "and nothing for the other house")
	end

	local COUNT = 450 -- more than FULL_SCAN_CHUNK (200), so the write phase takes several timer ticks

	-- Runs fn with the saved data, the region and the faction of the scan's tests, restored after.
	local function InScanScope(fn)
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", fn)
			end)
		end)
	end

	Test("Full Scan: the own house is fixed at the start; the window going to another house in the write phase does not move the rows", function()
		HouseLatest.ResetForTests()
		InScanScope(function()
			local result = RunOwnScan("faction", COUNT, 990100, function()
				AH.HandleClosed()
				SetNpc("neutral")
				AH.HandleShow()
			end)
			CheckScan(result, "horde", "neutral", 990100, COUNT)
		end)
	end)

	Test("Full Scan: the neutral house is fixed at the start; the window closing and the own house opening in the write phase do not move the rows", function()
		HouseLatest.ResetForTests()
		InScanScope(function()
			local result = RunOwnScan("neutral", COUNT, 990600, function()
				AH.HandleClosed()
				SetNpc("faction")
				AH.HandleShow()
			end)
			CheckScan(result, "neutral", "horde", 990600, COUNT)
		end)
	end)

	-- House prices: the own house takes the newer of its reading and its reference ------------------------------------

	Test("House prices: the own house's reading wins when it is at least as new as the reference's day, with its exact age", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						Agio.PriceLatest.Publish(SERIES, KEY, TODAY, { lowest = 4000, typical = 4500 })

						-- A reading 10 minutes old (today) is newer than the reference of today: it wins, to the second.
						HouseLatest.RecordFor("horde", KEY, 4700, NOW - 600)
						local own = PE.GetHousePrices(KEY).horde
						AssertEq(own.copper, 4700, "the reading wins")
						AssertEq(own.source, "scan", "with the scan source")
						AssertEq(own.ageSec, 600, "and its exact age")
						AssertEq(own.ageDays, 0, "whole days too")

						-- A reading from yesterday is older than the record of today (its lowest 4000): the record wins.
						HouseLatest.RecordFor("horde", KEY, 4700, (TODAY - 1) * DAY + 80000)
						own = PE.GetHousePrices(KEY).horde
						AssertEq(own.copper, 4000, "the reference (the record's lowest) wins over an older reading")
						AssertEq(own.source, "history", "with its own source")
						AssertEq(own.ageDays, 0, "dated today")
					end)
				end)
			end)
		end)
		HouseLatest.ResetForTests()
	end)

	Test("House prices: the own house uses its reading alone when there is no reference", function()
		HouseLatest.ResetForTests()
		WithDb(function()
			WithScope("us.normal", function()
				WithFaction("Horde", function()
					WithNow(function()
						HouseLatest.RecordFor("horde", KEY, 4700, NOW - 3 * DAY)
						local own = PE.GetHousePrices(KEY).horde
						AssertEq(own.copper, 4700, "the reading is the price")
						AssertEq(own.source, "scan", "from the scan")
						AssertEq(own.ageSec, 3 * DAY, "three days old, to the second")
					end)
				end)
			end)
		end)
		HouseLatest.ResetForTests()
	end)
end
