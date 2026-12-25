-- Offline tests for the Sniper audit (2026-12-05): search ownership between the Sniper and the Buy tab, a paused
-- scan surviving the Auction House closing, the Watchdog advancing instead of repeating an item, the crowd filter
-- counting every real offer, and captured results never disappearing while the scan goes on.
-- Loaded by tests/run.lua: assert(loadfile("../tests/ah_sniper_audit.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Engine = Agio.MODULES.SniperEngine
	local Query = Agio.AH.Query
	local Api = Agio.AH.Api
	local Gate = Agio.AH.Gate

	---@param id number
	---@param minPrice number
	---@param commodity boolean|nil
	---@return table
	local function Item(id, minPrice, commodity)
		return {
			id = id, key = "i:" .. tostring(id), itemKey = { itemID = id }, name = "Item " .. tostring(id),
			quality = 1, icon = 1, isCommodity = commodity == true, minPrice = minPrice,
		}
	end

	-- One lot of an item. The whole-stack buyout is unit price x quantity.
	local function Lot(auctionID, unit, qty, searchIndex)
		local count = qty or 1
		return {
			id = auctionID or searchIndex, auctionID = auctionID, searchIndex = searchIndex or auctionID,
			unitPrice = unit, price = unit * count, qty = count, isMarket = true, isMine = false,
		}
	end

	-- Runs fn with the Sniper's client, Auction House and clock stubbed. Everything is restored afterwards.
	local function WithEngineStub(opts, fn)
		opts = opts or {}
		local saved = {
			isAvailable = Api.IsAvailable, has = Api.Has, sendSearch = Api.SendSearchQuery,
			hasFullBrowse = Api.HasFullBrowseResults, requestMore = Api.RequestMoreBrowseResults,
			hasFullItem = Api.HasFullItemSearchResults, hasFullCommodity = Api.HasFullCommoditySearchResults,
			isAHOpen = Gate.IsAHOpen, isBusy = Gate.IsBusy, isPurchaseHeld = Gate.IsPurchaseHeld,
			isReady = Gate.IsReadyToSend, canSend = Gate.CanSend,
			getCategories = Query.GetCategories, browse = Query.Browse, getBrowse = Query.GetBrowseItems,
			getOffers = Query.GetSearchOffers,
			priceEngine = Agio.PriceEngine, register = Agio.Events.RegisterWoWEvent,
			createFrame = _G.CreateFrame, cTimer = _G.C_Timer, getTime = _G.GetTime,
			db = Agio.db, agioDB = _G.AgioDB, openHouse = Agio.AH.GetOpenHouseKey,
		}
		Agio.AH.GetOpenHouseKey = function() return "neutral" end
		local env = { handlers = {}, timers = {}, browseCalls = {}, searchCalls = {}, tick = nil }
		Api.IsAvailable = function() return true end
		Api.Has = function() return true end
		Api.SendSearchQuery = function(itemKey)
			env.searchCalls[#env.searchCalls + 1] = itemKey
			return opts.sendResult ~= false
		end
		Api.HasFullBrowseResults = function() return opts.fullBrowse ~= false end
		Api.RequestMoreBrowseResults = function() end
		Api.HasFullItemSearchResults = function() return opts.fullItem == true end
		Api.HasFullCommoditySearchResults = function() return opts.fullCommodity == true end
		Gate.IsAHOpen = function() return opts.ahOpen ~= false end
		Gate.IsBusy = function() return false end
		Gate.IsPurchaseHeld = function() return false end
		Gate.IsReadyToSend = function() return true end
		Gate.CanSend = function() return true end
		Query.GetCategories = function()
			return opts.categories or { { id = "1", name = "Uno", filters = { { classID = 1 } } } }
		end
		Query.Browse = function(_, filters)
			env.browseCalls[#env.browseCalls + 1] = { filters = filters }
			return opts.browseResult ~= false
		end
		Query.GetBrowseItems = function() return opts.browseItems or {} end
		Query.GetSearchOffers = function(_, isComm)
			local comm = opts.offerCommodity
			if comm == nil then
				comm = isComm
			end
			return opts.offers or {}, comm
		end
		Agio.PriceEngine = {
			GetReference = function() return opts.market or 100 end,
			GetMarketValue = function() return opts.market or 100, 0 end,
			GetUsualPrice = function() return nil, 0 end,
			GetBisLevelingItemIds = function() return nil end,
		}
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		_G.CreateFrame = function()
			return {
				SetScript = function(_, event, handler)
					if event == "OnUpdate" then
						env.tick = handler
					end
				end,
			}
		end
		_G.C_Timer = { After = function(sec, handler) env.timers[#env.timers + 1] = { sec = sec, fn = handler } end }
		_G.GetTime = function() return opts.clock or 1000 end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.Config.Set("sniperCategories", opts.enabledCategories or { ["1"] = true })
		Agio.Config.Set("sniperMaxPct", opts.maxPct or 80)
		Agio.Config.Set("sniperMaxCrowdLots", opts.maxCrowdLots or 0)
		Engine.ResetForTests()
		Engine.ClearResults()
		Query.ResetSearchOwnersForTests()

		local ok, err = pcall(fn, env)

		Engine.ResetForTests()
		Engine.ClearResults()
		Query.ResetSearchOwnersForTests()
		Api.IsAvailable, Api.Has, Api.SendSearchQuery = saved.isAvailable, saved.has, saved.sendSearch
		Api.HasFullBrowseResults, Api.RequestMoreBrowseResults = saved.hasFullBrowse, saved.requestMore
		Api.HasFullItemSearchResults, Api.HasFullCommoditySearchResults = saved.hasFullItem, saved.hasFullCommodity
		Gate.IsAHOpen, Gate.IsBusy, Gate.IsPurchaseHeld = saved.isAHOpen, saved.isBusy, saved.isPurchaseHeld
		Gate.IsReadyToSend, Gate.CanSend = saved.isReady, saved.canSend
		Query.GetCategories, Query.Browse, Query.GetBrowseItems, Query.GetSearchOffers =
			saved.getCategories, saved.browse, saved.getBrowse, saved.getOffers
		Agio.PriceEngine = saved.priceEngine
		Agio.AH.GetOpenHouseKey = saved.openHouse
		Agio.Events.RegisterWoWEvent = saved.register
		_G.CreateFrame, _G.C_Timer, _G.GetTime = saved.createFrame, saved.cTimer, saved.getTime
		Agio.db, _G.AgioDB = saved.db, saved.agioDB
		if not ok then
			error(err, 0)
		end
	end

	local function BrowseAndAnswer(env)
		env.tick(nil, 1)
		local handler = env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]
		AssertTrue(handler ~= nil, "the browse answer handler is bound")
		handler()
	end

	local function SearchAndAnswer(env, commodity)
		env.tick(nil, 1)
		local name = commodity and "COMMODITY_SEARCH_RESULTS_UPDATED" or "ITEM_SEARCH_RESULTS_UPDATED"
		local handler = env.handlers[name]
		AssertTrue(handler ~= nil, name .. " is bound")
		handler()
	end

	Test("AuctionQueryService: SearchOwner normalizes a table itemKey and its itemID to the same key", function()
		local savedHas, savedSend, savedCan = Api.Has, Api.SendSearchQuery, Gate.CanSend
		Api.Has = function() return true end
		Api.SendSearchQuery = function() return true end
		Gate.CanSend = function() return true end
		Query.ResetSearchOwnersForTests()
		local ok, err = pcall(function()
			local key = { itemID = 777, itemLevel = 0, itemSuffix = 0 }
			AssertEq(Query.SearchItem(key, "sniper"), true, "the search is sent")
			AssertEq(Query.SearchOwner(key), "sniper", "the table shape names its owner")
			AssertEq(Query.SearchOwner(777), "sniper", "the number itemID names the same owner")
			AssertEq(Query.SearchOwner("i:777"), "sniper", "the canonical string names the same owner")
			AssertEq(Query.SearchOwner({ itemID = 777 }), "sniper", "a table without suffix names the same owner")
			AssertEq(Query.SearchItem(key, "buy"), true, "a second search is sent")
			AssertEq(Query.SearchOwner(777), "buy", "the latest sender owns the answer")
			AssertEq(Query.SearchOwner(888), nil, "another item has no owner")
		end)
		Api.Has, Api.SendSearchQuery, Gate.CanSend = savedHas, savedSend, savedCan
		Query.ResetSearchOwnersForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Sniper: closing the Auction House keeps a paused scan paused", function()
		WithEngineStub({}, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			Engine.Pause("paused by test")
			AssertEq(select(1, Engine.GetState()), "PAUSED", "the Sniper is paused")
			AssertTrue(env.handlers["AUCTION_HOUSE_CLOSED"] ~= nil, "the close handler is bound")
			env.handlers["AUCTION_HOUSE_CLOSED"]()
			AssertEq(select(1, Engine.GetState()), "PAUSED", "closing the house does not resume a paused scan")
			env.tick(nil, 1)
			AssertEq(select(1, Engine.GetState()), "PAUSED", "the tick keeps it paused")
			Engine.Resume()
			AssertEq(Engine.IsActive(), true, "only Reanudar brings it back")
		end)
	end)

	Test("Sniper Watchdog: an unanswered search advances to the next candidate, never the same one", function()
		WithEngineStub({ browseItems = { Item(901, 30), Item(902, 40) } }, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			BrowseAndAnswer(env)
			env.tick(nil, 1)
			AssertEq(env.searchCalls[#env.searchCalls].itemID, 901, "the first candidate is searched")
			local watchdog = env.timers[#env.timers]
			AssertTrue(watchdog ~= nil, "the search armed its watchdog")
			watchdog.fn()
			AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the timeout releases the wait")
			env.tick(nil, 1)
			AssertEq(env.searchCalls[#env.searchCalls].itemID, 902, "the timeout moves to the next candidate")
		end)
	end)

	Test("Sniper Watchdog: an unanswered browse advances to the next category, never the same one", function()
		local categories = {
			{ id = "1", name = "Uno", filters = { { classID = 1 } } },
			{ id = "2", name = "Dos", filters = { { classID = 2 } } },
		}
		WithEngineStub({ categories = categories, enabledCategories = { ["1"] = true, ["2"] = true } }, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			env.tick(nil, 1)
			AssertEq(env.browseCalls[1].filters[1].classID, 1, "the first category is browsed")
			local watchdog = env.timers[#env.timers]
			AssertTrue(watchdog ~= nil, "the browse armed its watchdog")
			watchdog.fn()
			env.tick(nil, 1)
			AssertEq(env.browseCalls[2].filters[1].classID, 2, "the timeout moves to the next category")
		end)
	end)

	Test("Sniper crowd: offers over maxPct still count as competition around the best lot", function()
		local offers = { Lot(1, 30, 1) }
		for i = 2, 16 do
			offers[i] = Lot(i, 33, 1)
		end
		WithEngineStub({
			browseItems = { Item(900, 30, false) },
			offers = offers,
			offerCommodity = false,
			fullItem = true,
			maxPct = 32,
			maxCrowdLots = 10,
		}, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			BrowseAndAnswer(env)
			SearchAndAnswer(env, false)
			AssertEq(#Engine.GetGroups(), 0, "16 lots within 5 points hide the item")
			Agio.Config.Set("sniperMaxCrowdLots", 17)
			AssertEq(#Engine.GetGroups(), 1, "17 keeps the 16-lot item")
			Agio.Config.Set("sniperMaxCrowdLots", 0)
			local groups = Engine.GetGroups()
			AssertEq(#groups, 1, "0 turns the filter off")
			AssertEq(#groups[1].auctions, 1, "only the 30% lot is a row; the 33% lots are over maxPct")
		end)
	end)

	Test("Sniper progress: GetProgress reports the queue length and no candidate reviewed yet", function()
		Engine.ResetForTests()
		Engine.SetCandidatesForTests({ {}, {}, {} })
		local checked, queued = Engine.GetProgress()
		AssertEq(queued, 3, "the queue holds the three candidates")
		AssertEq(checked, 0, "nothing is reviewed before the scan starts")
	end)

	Test("Sniper config: the crowd limit is a preference, 0 by default", function()
		local savedDB, savedTWDB = Agio.db, _G.AgioDB
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		local ok, err = pcall(function()
			AssertEq(Engine.GetThresholds().maxCrowdLots, 0, "the crowd limit defaults to 0")
			Agio.Config.Set("sniperMaxCrowdLots", 10)
			AssertEq(Engine.GetThresholds().maxCrowdLots, 10, "an explicit 10 sticks")
			Agio.Config.Set("sniperMaxCrowdLots", 5)
			AssertEq(Engine.GetThresholds().maxCrowdLots, 5, "an explicit value stays")
		end)
		Agio.db, _G.AgioDB = savedDB, savedTWDB
		if not ok then
			error(err, 0)
		end
	end)

	Test("Sniper results: a lot over the soft cap never evicts an active shown row", function()
		local old = {}
		for i = 1, 200 do
			old[i] = {
				key = "i:900:a:" .. tostring(i), itemKeyStr = "i:900", itemKey = { itemID = 900 }, itemID = 900,
				id = 900, isCommodity = false, auctionID = i, name = "Viejo", quality = 1, icon = 1, count = 1,
				unitPrice = 50, buyout = 50, typical = 100, pctMarket = 50, estProfit = 50, owner = "",
				category = "Otra", stale = false, crowdLots = 0,
			}
		end
		local item = Item(901, 30, false)
		WithEngineStub({
			offers = { Lot(1, 30, 1) },
			offerCommodity = false,
			fullItem = true,
			maxCrowdLots = 0,
		}, function(env)
			Engine.SetResultsForTests(old)
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			local groups = Engine.GetGroups()
			AssertEq(#groups, 2, "the old item and the new one stay")
			local oldGroup, newGroup
			for i = 1, #groups do
				if groups[i].itemID == 900 then
					oldGroup = groups[i]
				elseif groups[i].itemID == 901 then
					newGroup = groups[i]
				end
			end
			AssertTrue(oldGroup ~= nil and #oldGroup.auctions == 200, "all 200 active old rows stay")
			AssertTrue(newGroup ~= nil and #newGroup.auctions == 1, "the new row is added")
		end)
	end)

	Test("Sniper results: over the soft cap only the oldest stale row is dropped", function()
		local old = {}
		for i = 1, 200 do
			old[i] = {
				key = "i:900:a:" .. tostring(i), itemKeyStr = "i:900", itemKey = { itemID = 900 }, itemID = 900,
				id = 900, isCommodity = false, auctionID = i, name = "Viejo", quality = 1, icon = 1, count = 1,
				unitPrice = 50, buyout = 50, typical = 100, pctMarket = 50, estProfit = 50, owner = "",
				category = "Otra", stale = false, crowdLots = 0,
			}
		end
		old[1].stale = true
		local item = Item(901, 30, false)
		WithEngineStub({
			offers = { Lot(1, 30, 1) },
			offerCommodity = false,
			fullItem = true,
			maxCrowdLots = 0,
		}, function(env)
			Engine.SetResultsForTests(old)
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			local groups = Engine.GetGroups()
			AssertEq(#groups, 2, "the old and new groups stay")
			for i = 1, #groups do
				if groups[i].itemID == 900 then
					AssertEq(#groups[i].auctions, 199, "the stale row is the one dropped")
				end
			end
		end)
	end)

	Test("Sniper results: an incomplete answer keeps the shown rows; a complete empty one removes them", function()
		local item = Item(920, 30, false)
		local opts = {
			offers = { Lot(1, 30, 1), Lot(2, 40, 1) },
			offerCommodity = false,
			fullItem = true,
			maxCrowdLots = 0,
		}
		WithEngineStub(opts, function(env)
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			AssertEq(#Engine.GetGroups()[1].auctions, 2, "the complete first answer captures two rows")

			opts.offers = {}
			opts.fullItem = false
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			local kept = Engine.GetGroups()[1]
			AssertEq(#kept.auctions, 2, "an incomplete empty answer keeps both rows")
			AssertTrue(kept.auctions[1].stale == true and kept.auctions[2].stale == true, "and marks them stale")

			opts.fullItem = true
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			AssertEq(#Engine.GetGroups(), 0, "a complete empty answer removes the item")
		end)
	end)

	Test("Sniper owner: a market lot has no owner name and is flagged isMarket; a listed lot keeps its seller", function()
		local item = Item(931, 30, true)
		local opts = {
			offers = {
				{ id = 1, searchIndex = 1, unitPrice = 30, price = 30, qty = 1, isMarket = true, isMine = false },
				{ id = 2, searchIndex = 2, unitPrice = 31, price = 31, qty = 1, seller = "Seller", isMine = false },
			},
			offerCommodity = true,
			fullCommodity = true,
			maxCrowdLots = 0,
		}
		WithEngineStub(opts, function(env)
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["COMMODITY_SEARCH_RESULTS_UPDATED"]()
			local byKey = {}
			local auctions = Engine.GetGroups()[1].auctions
			for i = 1, #auctions do
				byKey[auctions[i].key] = auctions[i]
			end
			local market, listed = byKey["i:931:s:1"], byKey["i:931:s:2"]
			AssertTrue(market ~= nil and listed ~= nil, "both lots are rows")
			AssertEq(market.owner, "", "a market lot has no owner name")
			AssertEq(market.isMarket, true, "the market lot is flagged")
			AssertEq(listed.owner, "Seller", "a listed lot keeps its seller")
			AssertEq(listed.isMarket, false, "a listed lot is not the market")
		end)
	end)

	Test("Sniper results: a commodity lot without auctionID keeps its row across answers (searchIndex key)", function()
		local item = Item(930, 30, true)
		local opts = {
			offers = {
				{ id = 1, searchIndex = 1, unitPrice = 30, price = 30, qty = 1, isMarket = true, isMine = false },
				{ id = 2, searchIndex = 2, unitPrice = 35, price = 35, qty = 1, isMarket = true, isMine = false },
			},
			offerCommodity = true,
			fullCommodity = true,
			maxCrowdLots = 0,
		}
		WithEngineStub(opts, function(env)
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["COMMODITY_SEARCH_RESULTS_UPDATED"]()
			local first
			local auctions = Engine.GetGroups()[1].auctions
			for i = 1, #auctions do
				if auctions[i].key == "i:930:s:1" then
					first = auctions[i]
				end
			end
			AssertTrue(first ~= nil, "the key uses the search index, not the array position")

			opts.offers = {
				{ id = 2, searchIndex = 2, unitPrice = 35, price = 35, qty = 1, isMarket = true, isMine = false },
				{ id = 1, searchIndex = 1, unitPrice = 31, price = 31, qty = 1, isMarket = true, isMine = false },
			}
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["COMMODITY_SEARCH_RESULTS_UPDATED"]()
			local second
			auctions = Engine.GetGroups()[1].auctions
			for i = 1, #auctions do
				if auctions[i].key == "i:930:s:1" then
					second = auctions[i]
				end
			end
			AssertTrue(second ~= nil, "the same search index still finds the row")
			AssertEq(second.unitPrice, 31, "the row is updated with the new price")
			AssertTrue(rawequal(first, second), "the same row table is updated in place")
		end)
	end)

	Test("Sniper browse: an ADDED page finishes the category instead of waiting for the watchdog", function()
		local opts = {
			browseItems = { Item(901, 30) },
			offers = { Lot(1, 30, 1) },
			offerCommodity = false,
			fullItem = true,
			fullBrowse = false,
			maxCrowdLots = 0,
		}
		WithEngineStub(opts, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			env.tick(nil, 1)
			local updated = env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]
			local added = env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_ADDED"]
			AssertTrue(updated ~= nil, "the updated event is bound")
			AssertTrue(added ~= nil, "the added page event is bound")
			updated()
			AssertEq(select(1, Engine.GetState()), "QUERYING", "the first page asks for more")
			opts.fullBrowse = true
			added()
			AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the added page finishes the browse")
			env.tick(nil, 1)
			AssertEq(env.searchCalls[#env.searchCalls].itemID, 901, "the candidate is searched after the page")
		end)
	end)

	Test("Sniper: changing a category starts a fresh scan from the first category", function()
		local categories = {
			{ id = "1", name = "Uno", filters = { { classID = 1 } } },
			{ id = "2", name = "Dos", filters = { { classID = 2 } } },
		}
		WithEngineStub({ categories = categories, enabledCategories = { ["1"] = true, ["2"] = true } }, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			env.tick(nil, 1)
			AssertEq(env.browseCalls[1].filters[1].classID, 1, "the first category is scanned")
			env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]()
			env.tick(nil, 1) -- no candidate: next category
			env.tick(nil, 1)
			AssertEq(env.browseCalls[2].filters[1].classID, 2, "the second category is scanned")

			-- A category change is a configuration change (the Sniper window writes the preference; the engine restarts on CONFIG_CHANGED).
			Agio.Config.ChangeSniperSelection(function(sel)
				return Agio.SniperSelection.SetCategory(sel, Engine.GetCategories(), "2", false, Engine.GetBisClasses())
			end)
			AssertEq(select(1, Engine.GetState()), "WAIT_READY", "a category change starts a new wait")
			AssertEq(select(2, Engine.GetState()), Agio.Strings.T("ah_sniper", "status_new_scan"),
				"the status says a new scan started")
			env.tick(nil, 1)
			AssertEq(env.browseCalls[3].filters[1].classID, 1, "the new scan restarts from the first category")
		end)
	end)

	Test("Sniper: the sniperCategories preference decides the categories scanned, and a change restarts on the new selection", function()
		local categories = {
			{ id = "1", name = "Uno", filters = { { classID = 1 } } },
			{ id = "2", name = "Dos", filters = { { classID = 2 } } },
		}
		WithEngineStub({ categories = categories, enabledCategories = { ["2"] = true } }, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			env.tick(nil, 1)
			AssertEq(env.browseCalls[1].filters[1].classID, 2, "only the category the preference holds is scanned")

			Agio.Config.Set("sniperCategories", { ["1"] = true })
			AssertEq(select(1, Engine.GetState()), "WAIT_READY", "a change of the preference starts a new wait")
			env.tick(nil, 1)
			AssertEq(env.browseCalls[2].filters[1].classID, 1, "the new selection is scanned from its first category")
		end)
	end)

	Test("Sniper: a threshold change restarts a running scan on the new threshold", function()
		local categories = {
			{ id = "1", name = "Uno", filters = { { classID = 1 } } },
		}
		WithEngineStub({ categories = categories, enabledCategories = { ["1"] = true } }, function(env)
			AssertEq(Engine.Start(), true, "the Sniper starts")
			env.tick(nil, 1)
			AssertEq(env.browseCalls[1].filters[1].classID, 1, "the category is scanned")
			env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]()
			AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the scan waits for its next step")

			-- The Sniper window writes sniperMaxPct; the engine restarts its scan at once (CONFIG_CHANGED).
			Agio.Config.Set("sniperMaxPct", 90)
			AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the scan is running again, waiting its turn")
			AssertEq(select(2, Engine.GetState()), Agio.Strings.T("ah_sniper", "status_new_scan"),
				"the status says a new scan started")
			AssertEq(Engine.GetThresholds().maxPct, 90, "the restarted scan reads the new threshold")
		end)
	end)
end
