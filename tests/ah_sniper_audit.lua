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
		Gate.CanSend = function() return opts.sendGate ~= false, Agio.Enums.PurchaseRefusal.BUSY end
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
			AssertTrue(oldGroup ~= nil and #oldGroup.auctions == 199, "one lower-profit old row is evicted so the list stays at 200")
			AssertTrue(newGroup ~= nil and #newGroup.auctions == 1, "the more profitable new row is added")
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

	Test("Sniper results: an answer removes the rows it does not confirm; an incomplete empty one removes them all", function()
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

			opts.offers = { Lot(1, 30, 1) }
			opts.fullItem = false
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			local kept = Engine.GetGroups()[1]
			AssertEq(#kept.auctions, 1, "an incomplete answer keeps the lot it offers and removes the one it does not")
			AssertEq(kept.auctions[1].auctionID, 1, "the row kept is the lot still offered")
			AssertTrue(kept.auctions[1].stale ~= true, "and that row is active, not stale")

			opts.offers = {}
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			AssertEq(#Engine.GetGroups(), 0, "an incomplete empty answer confirms nothing: the rows go")

			opts.offers = { Lot(1, 30, 1), Lot(2, 40, 1) }
			opts.fullItem = true
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, 100)
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			AssertEq(#Engine.GetGroups()[1].auctions, 2, "a complete answer captures the two lots again")

			opts.offers = {}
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

		-- Offer limit, resale rule and sellers (issue #185). Prices are copper: M = 1,000,000 copper is 100 g, and Pct(p) is p % of M.
		local M = 1000000
		local function Pct(p)
			return math.floor(p * M / 100 + 0.5)
		end
		-- One offer of another player at p % of the market, with qty units and an optional seller count.
		local function Off(id, p, qty, sellers)
			local count = qty or 1
			local unit = Pct(p)
			return {
				id = id, auctionID = id, searchIndex = id, unitPrice = unit, price = unit * count, qty = count,
				isMine = false, isMarket = false, ownerCount = sellers,
			}
		end
		-- Offers from pairs of percent and quantity: Book(50, 1, 95, 30) is one unit at 50 % and 30 units at 95 %.
		local nextBookId = 100
		local function Book(...)
			local args, out = { ... }, {}
			for i = 1, #args, 2 do
				nextBookId = nextBookId + 1
				out[#out + 1] = Off(nextBookId, args[i], args[i + 1])
			end
			return out
		end
		-- One complete answer of an item (or commodity) search through the Sniper; returns the groups.
		local function AnswerWith(env, item, commodity)
			Query.SearchItem(item.itemKey, "sniper")
			Engine.WaitAnswerForTests(item, M)
			env.handlers[commodity and "COMMODITY_SEARCH_RESULTS_UPDATED" or "ITEM_SEARCH_RESULTS_UPDATED"]()
			return Engine.GetGroups()
		end
		local function NonStackable(id)
			local item = Item(id, 1, false)
			item.maxStack = 1
			return item
		end
		local function Stackable(id)
			local item = Item(id, 1, false)
			item.maxStack = 20
			return item
		end

		Test("Sniper offer limit: exactly N offers under the max % show the item; one more hides it", function()
			local item = Stackable(940)
			local opts = { offers = { Off(1, 50), Off(2, 60), Off(3, 70) }, offerCommodity = false, fullItem = true, maxCrowdLots = 3 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item), 1, "three offers (50, 60, 70 %) show the item at N = 3")
				opts.offers = { Off(1, 50), Off(2, 60), Off(3, 70), Off(4, 75) }
				AssertEq(#AnswerWith(env, item), 0, "a fourth offer at 75 % hides it at N = 3")
			end)
		end)

		Test("Sniper offer limit: a stackable item over N hides too", function()
			local item = Stackable(941)
			local opts = { offers = { Off(1, 50, 5), Off(2, 60, 5), Off(3, 70, 5), Off(4, 75, 5) }, offerCommodity = false, fullItem = true, maxCrowdLots = 3 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item), 0, "four stackable offers are four lots: hidden at N = 3")
				Agio.Config.Set("sniperMaxCrowdLots", 4)
				AssertEq(#AnswerWith(env, item), 1, "exactly four shows at N = 4")
			end)
		end)

		Test("Sniper offer limit: one row of 7 units of a non-stackable item counts 7", function()
			local item = NonStackable(942)
			local opts = { offers = { Off(1, 50, 7), Off(2, 90, 8) }, offerCommodity = false, fullItem = true, maxCrowdLots = 3 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item), 0, "one row of 7 units hides the item at N = 3")
				Agio.Config.Set("sniperMaxCrowdLots", 7)
				AssertEq(#AnswerWith(env, item), 1, "exactly 7 units shows at N = 7")
			end)
		end)

		Test("Sniper offer limit: N = 0 shows every item", function()
			local item = Stackable(943)
			local opts = { offers = { Off(1, 50), Off(2, 60), Off(3, 70), Off(4, 75) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item), 1, "no limit shows the item with four offers")
			end)
		end)

		Test("Sniper offer limit: a later answer with fewer offers shows the item again; the lots it no longer offers leave", function()
			local item = Stackable(944)
			local opts = { offers = { Off(1, 50), Off(2, 60), Off(3, 70), Off(4, 75) }, offerCommodity = false, fullItem = true, maxCrowdLots = 3 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item), 0, "four offers hide the item at N = 3")
				opts.offers = { Off(1, 50), Off(2, 60) }
				opts.fullItem = false
				local groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "two offers now count 2: the item shows again")
				AssertEq(#groups[1].auctions, 2, "the two rows of the lots no longer offered are removed, the two offered stay")
				for i = 1, #groups[1].auctions do
					AssertEq(groups[1].auctions[i].crowdLots, 2, "every row takes the count of the newest answer")
				end
			end)
		end)

		Test("Sniper offer limit: a commodity offer counts its sellers", function()
			local item = Item(946, 1, true)
			local function Lot(id, p, sellers)
				return { id = id, searchIndex = id, unitPrice = Pct(p), price = Pct(p), qty = 1, isMarket = true, isMine = false, ownerCount = sellers }
			end
			local opts = { offers = { Lot(1, 50, 2), Lot(2, 60, 2) }, offerCommodity = true, fullCommodity = true, maxCrowdLots = 3 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item, true), 0, "2 + 2 sellers are 4 at N = 3")
				Agio.Config.Set("sniperMaxCrowdLots", 4)
				local groups = AnswerWith(env, item, true)
				AssertEq(#groups, 1, "exactly 4 sellers shows at N = 4")
				AssertEq(groups[1].auctions[1].owner, "", "a commodity lot has no seller name")
			end)
		end)

		Test("Sniper sellers: a row keeps its seller name and count, and the text reads the name, +N or the count", function()
			local item = Stackable(947)
			local opts = {
				offers = { { id = 1, auctionID = 1, searchIndex = 1, unitPrice = Pct(50), price = Pct(50), qty = 1, isMine = false, isMarket = false, seller = "Ann", ownerCount = 3 } },
				offerCommodity = false, fullItem = true, maxCrowdLots = 0,
			}
			WithEngineStub(opts, function(env)
				local groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "the item is listed")
				AssertEq(groups[1].auctions[1].owner, "Ann", "the row keeps the seller name")
				AssertEq(groups[1].auctions[1].ownerCount, 3, "and the count of its sellers")
			end)
			local View = Agio.UI.SniperView
			AssertTrue(View ~= nil and View.SellerPartForTests ~= nil, "the view exposes the seller text for tests")
			local T = Agio.Strings.T
			AssertEq(View.SellerPartForTests({ owner = "Ann", ownerCount = 3 }), " · " .. T("ah", "sniper_seller_more", "Ann", 2), "a name and two more sellers read Ann +2")
			AssertEq(View.SellerPartForTests({ owner = "Ann", ownerCount = 1 }), " · Ann", "one seller reads the name")
			AssertEq(View.SellerPartForTests({ owner = "", ownerCount = 1 }), " · " .. T("ah", "sniper_sellers_one"), "one seller count is singular")
			AssertEq(View.SellerPartForTests({ owner = "", ownerCount = 4 }), " · " .. T("ah", "sniper_sellers_many", 4), "four sellers read the count")
			AssertEq(View.SellerPartForTests({ owner = "", ownerCount = nil }), "", "an unknown seller shows nothing")
		end)

		Test("AuctionQueryService: an unknown or secret owner is never the Vendedor placeholder", function()
			local SECRET = {}
			local savedSecret = _G.issecretvalue
			local saved = {
				avail = Api.IsAvailable, has = Api.Has, canRead = Api.CanReadItemResults, num = Api.GetNumItemSearchResults,
				info = Api.GetItemSearchResultInfo, caps = Api.GetPurchaseCapabilities,
			}
			local rows = {
				{ buyoutAmount = 100, quantity = 1, auctionID = 1, owners = { "Ann", "Bob" } },
				{ buyoutAmount = 200, quantity = 1, auctionID = 2, owners = {} },
				{ buyoutAmount = 300, quantity = 1, auctionID = 3, owners = { SECRET } },
			}
			_G.issecretvalue = function(v) return v == SECRET end
			Api.IsAvailable = function() return true end
			Api.Has = function() return false end
			Api.CanReadItemResults = function() return true end
			Api.GetNumItemSearchResults = function() return #rows end
			Api.GetItemSearchResultInfo = function(_, i) return rows[i] end
			Api.GetPurchaseCapabilities = function() return {} end
			local ok, err = pcall(function()
				local offers = Query.GetSearchOffers({ itemID = 960, itemLevel = 0, itemSuffix = 0 }, false)
				AssertEq(#offers, 3, "three rows are read")
				AssertEq(offers[1].seller, "Ann", "the first readable name is the seller")
				AssertEq(offers[1].ownerCount, 2, "and the count of its owners")
				AssertEq(offers[2].seller, nil, "no owners: no seller")
				AssertEq(offers[3].seller, nil, "a secret owner: no seller")
				for i = 1, #offers do
					AssertTrue(offers[i].seller ~= "Vendedor", "the placeholder is never a seller")
				end
			end)
			_G.issecretvalue = savedSecret
			Api.IsAvailable, Api.Has, Api.CanReadItemResults = saved.avail, saved.has, saved.canRead
			Api.GetNumItemSearchResults, Api.GetItemSearchResultInfo, Api.GetPurchaseCapabilities = saved.num, saved.info, saved.caps
			if not ok then
				error(err, 0)
			end
		end)

		Test("Sniper resale: the owner's table gives the resale price and the normal-supply decision", function()
			local R = Engine.ResaleRuleForTests
			local cases = {
				{ name = "1 at 50", offers = Book(50, 1), resale = M, normal = false },
				{ name = "1 at 50, 30 at 95", offers = Book(50, 1, 95, 30), resale = Pct(95), normal = false },
				{ name = "1 at 50, 1 at 55, 30 at 90", offers = Book(50, 1, 55, 1, 90, 30), resale = Pct(90), normal = false },
				{ name = "1 at 70, 30 at 75", offers = Book(70, 1, 75, 30), resale = Pct(75), normal = false },
				{ name = "10 at 50, 1 at 90", offers = Book(50, 10, 90, 1), resale = Pct(90), normal = true },
			}
			for i = 1, #cases do
				local c = cases[i]
				local r = R(c.offers, M)
				AssertEq(r.resale, c.resale, "resale price of " .. c.name)
				AssertEq(r.normalSupply, c.normal, "normal supply of " .. c.name)
			end
		end)

		Test("Sniper resale: a tie picks the cheaper level; several units count in one row; own and over-market offers never count", function()
			local R = Engine.ResaleRuleForTests
			local tie = R(Book(50, 1, 80, 5, 90, 5), M)
			AssertEq(tie.resale, Pct(80), "equal wall levels: the cheaper one (80 %) is the resale price")
			local several = R(Book(50, 3, 90, 1), M)
			AssertEq(several.normalSupply, true, "one row of 3 units at 50 % is a normal-supply level")
			AssertEq(several.cheapUnits, 3, "the cheapest level counts the 3 units of the row")
			local two = R(Book(50, 2, 80, 5), M)
			AssertEq(two.normalSupply, false, "2 units at the cheapest level are not normal supply")
			AssertEq(two.resale, Pct(80), "the wall is the 80 % level")
			local own = Off(900, 30, 10)
			own.isMine = true
			local mine = { own }
			for _, o in ipairs(Book(50, 1, 95, 30)) do
				mine[#mine + 1] = o
			end
			AssertEq(R(mine, M).resale, Pct(95), "an own offer at 30 % never counts")
			AssertEq(R(Book(50, 1, 120, 30), M).resale, M, "an offer over the market never counts")
		end)

		Test("Sniper resale: the list applies the examples, the estimated profit uses the resale price", function()
			local item = NonStackable(950)
			local opts = { offers = {}, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				opts.offers = Book(50, 1)
				local groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "1 at 50 is listed")
				AssertEq(groups[1].auctions[1].resale, M, "with resale 100 %")

				opts.offers = Book(50, 1, 95, 30)
				groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "1 at 50 with 30 at 95 is listed")
				AssertEq(groups[1].auctions[1].resale, Pct(95), "with resale 95 %")
				AssertEq(groups[1].auctions[1].estProfit, Agio.Money.NetAfterCut(Pct(95)) - Pct(50), "the profit uses the resale price")

				opts.offers = Book(50, 1, 55, 1, 90, 30)
				groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "the 50 and 55 lots are listed with resale 90 %")
				AssertEq(#groups[1].auctions, 2, "the 90 lots are over the max %, so they are not rows")
				AssertEq(groups[1].auctions[1].resale, Pct(90), "with resale 90 %")

				opts.offers = Book(70, 1, 75, 30)
				AssertEq(#AnswerWith(env, item), 0, "1 at 70 with 30 at 75 is hidden: no margin")
				opts.offers = Book(50, 10, 90, 1)
				AssertEq(#AnswerWith(env, item), 0, "10 at 50 with 1 at 90 is hidden: normal supply")
			end)
		end)

		Test("Sniper resale: a tie lists the lots against the cheaper level", function()
			local item = NonStackable(951)
			local opts = { offers = Book(50, 1, 80, 5, 90, 5), offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				local groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "the 50 lot is listed")
				AssertEq(#groups[1].auctions, 1, "the 80 lot is hidden: no margin against the 80 % resale")
				AssertEq(groups[1].auctions[1].resale, Pct(80), "the resale is the cheaper wall")
			end)
		end)

		Test("Sniper resale: a stackable item keeps the market rule and the max %", function()
			local offers = { Off(1, 75) }
			WithEngineStub({ offers = offers, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				local groups = AnswerWith(env, Stackable(952))
				AssertEq(#groups, 1, "a stackable 75 % lot is listed (the max % is 80)")
				AssertEq(groups[1].auctions[1].resale, M, "its resale is the market")
				AssertEq(groups[1].auctions[1].estProfit, Agio.Money.NetAfterCut(M) - Pct(75), "its profit uses the market")
			end)
			WithEngineStub({ offers = { Off(1, 75) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				AssertEq(#AnswerWith(env, NonStackable(953)), 0, "the same lot of a non-stackable item is hidden: no margin at 75 %")
			end)
		end)

		Test("Sniper resale: allowed(M) is linear between its points and flat outside them", function()
			local A = Engine.AllowedPctForTests
			AssertEq(A(50), 10, "below 1 s: 10 %")
			AssertEq(A(100), 10, "at 1 s: 10 %")
			AssertEq(A(300), 20, "between 1 s and 5 s: halfway, 20 %")
			AssertEq(A(500), 30, "at 5 s: 30 %")
			AssertEq(A(1000), 50, "at 10 s: 50 %")
			AssertEq(A(2000), 52.5, "between 10 s and 50 s: 52.5 %")
			AssertEq(A(5000), 60, "at 50 s: 60 %")
			AssertEq(A(10000), 70, "at 1 g: 70 %")
			AssertTrue(math.abs(A(M) - 70.39616) < 0.001, "100 g is between 1 g and 2500 g: about 70.4 %")
			AssertEq(A(25000000), 80, "at 2500 g: 80 %")
			AssertEq(A(30000000), 80, "above 2500 g: 80 %")
		end)

		Test("Sniper resale: normal supply removes the rows, from a complete answer or a partial one", function()
			local item = NonStackable(954)
			local opts = { offers = { Off(1, 50), Off(2, 95, 30) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				AssertEq(#AnswerWith(env, item), 1, "the first answer lists the 50 % lot")
				opts.offers = { Off(1, 50), Off(2, 90, 30) }
				local groups = AnswerWith(env, item)
				AssertEq(groups[1].auctions[1].resale, Pct(90), "the row takes the new resale price")
				opts.offers = { Off(1, 50, 10), Off(3, 90, 1) }
				opts.fullItem = false
				groups = AnswerWith(env, item)
				AssertEq(#groups, 0, "a partial answer that makes it normal supply removes the row: it confirms no lot of it")
				-- Re-populate the row before testing that a complete normal-supply answer removes it too.
				opts.offers = { Off(1, 50), Off(2, 95, 30) }
				opts.fullItem = true
				AssertEq(#AnswerWith(env, item), 1, "a complete scarce answer lists the row again")
				opts.offers = { Off(1, 50, 10), Off(3, 90, 1) }
				opts.fullItem = true
				AssertEq(#AnswerWith(env, item), 0, "a complete answer that makes it normal supply removes the row")
			end)
		end)

		Test("Sniper resale: the purchase check refuses a lot the list would refuse", function()
			local item = NonStackable(955)
			local opts = { offers = Book(60, 1, 90, 30), offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				local groups = AnswerWith(env, item)
				AssertEq(#groups, 1, "60 % is listed against the 90 % resale")
				local ok = Engine.CheckBuy(groups[1].auctions[1], { maxPct = 80 })
				AssertEq(ok, true, "the purchase check accepts the same lot")
				opts.offers = Book(65, 1, 90, 30)
				AssertEq(#AnswerWith(env, item), 0, "the list hides 65 %")
			end)
			local lot = { isCommodity = false, maxStack = 1, unitPrice = Pct(65), buyout = Pct(65), count = 1, typical = M, resale = Pct(90) }
			local ok, reason = Engine.CheckBuy(lot, { maxPct = 80 })
			AssertEq(ok, false, "the purchase check refuses the lot the list refuses")
			AssertEq(reason, "over_threshold", "for the margin of its resale price")
			lot.maxStack = nil
			AssertEq((Engine.CheckBuy(lot, { maxPct = 80 })), true, "a stackable lot keeps the market rule")
		end)

		-- A captured row as ProcessSearchResults leaves it: a non-commodity lot by its auction id, a commodity lot by its search index.
		local function RowOf(item, auctionID, unit, category)
			return {
				key = item.key .. ":a:" .. tostring(auctionID), itemKeyStr = item.key, itemKey = item.itemKey, itemID = item.id,
				id = item.id, isCommodity = false, auctionID = auctionID, name = item.name, quality = item.quality, icon = item.icon,
				count = 1, unitPrice = unit, buyout = unit, typical = 100, pctMarket = unit, estProfit = 50, owner = "",
				category = category, stale = false, crowdLots = 0,
			}
		end
		local function CommodityRowOf(item, searchIndex, unit, category)
			local row = RowOf(item, nil, unit, category)
			row.key = item.key .. ":s:" .. tostring(searchIndex)
			row.isCommodity = true
			row.auctionID = nil
			row.searchIndex = searchIndex
			return row
		end
		local function CountSearches(env, itemID)
			local n = 0
			for i = 1, #env.searchCalls do
				if env.searchCalls[i].itemID == itemID then
					n = n + 1
				end
			end
			return n
		end

		Test("Sniper rechecks: a sold item the next browse no longer returns is searched again and its row goes", function()
			local item = Item(901, 30, false)
			local opts = { browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0, clock = 1000 }
			WithEngineStub(opts, function(env)
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				AssertEq(#Engine.GetGroups(), 1, "the first pass lists the lot")

				-- The next pass: the lot sold out and the browse no longer returns its item.
				opts.browseItems = {}
				opts.offers = {}
				opts.clock = 5000
				env.tick(nil, 1) -- the pass ends: the next one starts after the cycle pause
				opts.clock = 6000
				BrowseAndAnswer(env)
				AssertEq(select(2, Engine.GetState()), Agio.Strings.T("ah_sniper", "status_browse_done", "Uno", 0, 0),
					"the browse holds no item under the threshold")
				local _, queued = Engine.GetProgress()
				AssertEq(queued, 1, "the sold item is a candidate: a recheck from its row")
				SearchAndAnswer(env, false)
				AssertEq(CountSearches(env, 901), 2, "the sold item is searched again in the second pass")
				AssertEq(#Engine.GetGroups(), 0, "its complete empty answer removes the row")
			end)
		end)

		Test("Sniper rechecks: a row whose lot is still for sale survives the recheck; an item both browsed and listed is one candidate", function()
			local item = Item(901, 30, false)
			local opts = { browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0, clock = 1000 }
			WithEngineStub(opts, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				local _, queued = Engine.GetProgress()
				AssertEq(queued, 1, "the browsed item listed as a row is one candidate")
				SearchAndAnswer(env, false)
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "the lot still for sale stays listed")
				AssertEq(groups[1].auctions[1].auctionID, 1, "as the same row")
				AssertTrue(groups[1].auctions[1].stale ~= true, "and it is active")
			end)
		end)

		Test("Sniper rechecks: the rows of items cut by the 40-candidate cap are searched first, outside the cap", function()
			local browse, rows = {}, {}
			for i = 1, 45 do
				local item = Item(1000 + i, i <= 40 and 30 or 70, false)
				browse[#browse + 1] = item
				if i > 40 then
					rows[#rows + 1] = RowOf(item, i, 70, "Uno")
				end
			end
			WithEngineStub({ browseItems = browse, offers = {}, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests(rows)
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				AssertEq(select(2, Engine.GetState()), Agio.Strings.T("ah_sniper", "status_browse_done", "Uno", 45, 40),
					"40 candidates under the threshold are counted, the rechecks are not")
				local _, queued = Engine.GetProgress()
				AssertEq(queued, 45, "the five cut items come on top of the 40")
				env.tick(nil, 1)
				AssertEq(env.searchCalls[1].itemID, 1041, "the first search is a recheck of a cut item")
			end)
		end)

		Test("Sniper watchdog: an item search without an answer in time removes the item's rows", function()
			local item = Item(901, 30, false)
			WithEngineStub({ browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				env.tick(nil, 1)
				AssertEq(select(1, Engine.GetState()), "SEARCHING", "the item is being searched")
				AssertEq(#Engine.GetGroups(), 1, "its row is shown while the answer is awaited")
				env.timers[#env.timers].fn()
				AssertEq(#Engine.GetGroups(), 0, "no answer in time confirms nothing: the row goes")
				AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the scan goes on")
			end)
		end)

		Test("Sniper rechecks: a refused send keeps the rows and the scan waits to send it again", function()
			local item = Item(901, 30, false)
			local refused = { { sendResult = false }, { sendGate = false } }
			for i = 1, #refused do
				local opts = { browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
				opts.sendResult = refused[i].sendResult
				opts.sendGate = refused[i].sendGate
				WithEngineStub(opts, function(env)
					Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
					AssertEq(Engine.Start(), true, "the Sniper starts")
					BrowseAndAnswer(env)
					local timers = #env.timers
					env.tick(nil, 1)
					AssertEq(#Engine.GetGroups(), 1, "a refused send is not a missing answer: the row stays")
					AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the scan waits its turn and sends it again")
					AssertEq(#env.timers, timers, "no search was sent, so no watchdog was armed")
				end)
			end
		end)

		Test("Sniper: closing the Auction House empties the list, whatever the state of the scan", function()
			WithEngineStub({}, function(env)
				local item = Item(901, 30, false)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				env.handlers["AUCTION_HOUSE_CLOSED"]()
				AssertEq(#Engine.GetGroups(), 0, "closing the house empties the list")
				AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the scan keeps its place, waiting for the house")

				Engine.SetResultsForTests({ RowOf(item, 2, 30, "Uno") })
				Engine.Pause("paused by test")
				env.handlers["AUCTION_HOUSE_CLOSED"]()
				AssertEq(#Engine.GetGroups(), 0, "closing the house empties the list also when paused")
				AssertEq(select(1, Engine.GetState()), "PAUSED", "and the pause stays")

				Engine.SetResultsForTests({ RowOf(item, 3, 30, "Uno") })
				Engine.Stop("stopped by test")
				env.handlers["AUCTION_HOUSE_CLOSED"]()
				AssertEq(#Engine.GetGroups(), 0, "and when the scan is idle")
			end)
		end)

		Test("Sniper: deselecting a category removes only its rows; a threshold change keeps them, also while idle", function()
			local categories = {
				{ id = "1", name = "Uno", filters = { { classID = 1 } } },
				{ id = "2", name = "Dos", filters = { { classID = 2 } } },
			}
			WithEngineStub({ categories = categories, enabledCategories = { ["1"] = true, ["2"] = true } }, function(env)
				local a, b = Item(901, 30, false), Item(902, 30, false)
				Engine.SetResultsForTests({ RowOf(a, 1, 30, "Uno"), RowOf(b, 2, 30, "Dos") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				Agio.Config.Set("sniperCategories", { ["1"] = true })
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "the row of the deselected category goes")
				AssertEq(groups[1].itemID, 901, "the row of the category still selected stays")
				Agio.Config.Set("sniperMaxPct", 90)
				AssertEq(#Engine.GetGroups(), 1, "a threshold change keeps the rows")

				Engine.Stop("stopped by test")
				Engine.SetResultsForTests({ RowOf(a, 1, 30, "Uno"), RowOf(b, 2, 30, "Dos") })
				Agio.Config.Set("sniperCategories", { ["2"] = true })
				groups = Engine.GetGroups()
				AssertEq(#groups, 1, "a deselection while idle removes its rows too")
				AssertEq(groups[1].itemID, 902, "only the row of Dos is kept")
			end)
		end)

		Test("Sniper: a complete answer of another view removes the rows of the lots it does not hold; an incomplete one removes none", function()
			local item = Item(901, 30, false)
			local opts = { offers = { Lot(1, 31, 1) }, offerCommodity = false, fullItem = false, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno"), RowOf(item, 2, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
				AssertEq(#Engine.GetGroups()[1].auctions, 2, "an incomplete answer of another view removes nothing")

				opts.fullItem = true
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
				local groups = Engine.GetGroups()
				AssertEq(#groups[1].auctions, 1, "the complete answer removes the lot it does not hold")
				AssertEq(groups[1].auctions[1].auctionID, 1, "the lot it holds stays")
				AssertEq(groups[1].auctions[1].unitPrice, 30, "and keeps its price: the answer never reprices a row")
			end)
		end)

		Test("Sniper: an answer of another view that names no row reads nothing from the client", function()
			local item = Item(901, 30, false)
			local opts = { offers = { Lot(1, 31, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				local reads = 0
				local stubOffers = Query.GetSearchOffers
				Query.GetSearchOffers = function(...)
					reads = reads + 1
					return stubOffers(...)
				end
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, Item(777, 30, false).itemKey)
				AssertEq(reads, 0, "an answer of an item with no row is not read")
				AssertEq(#Engine.GetGroups(), 1, "and the row stays")
			end)
		end)

		Test("Sniper: a commodity answer of another view keeps only a lot with an exact live offer of another player", function()
			local item = Item(930, 30, true)
			local opts = {
				offers = {
					{ searchIndex = 1, unitPrice = 30, price = 30, qty = 1, isMarket = true, isMine = true },
					{ searchIndex = 2, unitPrice = 35, price = 35, qty = 1, isMarket = true, isMine = false },
					{ searchIndex = 3, unitPrice = 40, price = 40, qty = 1, isMarket = true, isMine = false },
				},
				offerCommodity = true, fullCommodity = true, maxCrowdLots = 0,
			}
			WithEngineStub(opts, function(env)
				Engine.SetResultsForTests({ CommodityRowOf(item, 1, 30, "Uno"), CommodityRowOf(item, 2, 35, "Uno"), CommodityRowOf(item, 3, 50, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				env.handlers["COMMODITY_SEARCH_RESULTS_UPDATED"](nil, 930)
				local auctions = Engine.GetGroups()[1].auctions
				AssertEq(#auctions, 1, "the lots at 30 (own only) and 50 (only a cheaper offer at 40 exists) are gone")
				AssertEq(auctions[1].unitPrice, 35, "only the lot at 35 with a matching live offer stays")
			end)
		end)

		Test("Sniper purchase: an offer gone removes the row; another failure keeps it", function()
			WithEngineStub({}, function(env)
				local item = Item(901, 30, false)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				local row = Engine.GetGroups()[1].auctions[1]
				Engine.BeginBuy()
				Engine.EndBuy(row, false, Agio.Enums.PurchaseRefusal.CANCELLED)
				AssertEq(#Engine.GetGroups(), 1, "a cancelled purchase keeps the row")
				Engine.BeginBuy()
				Engine.EndBuy(row, false, Agio.Enums.PurchaseRefusal.OFFER_GONE)
				AssertEq(#Engine.GetGroups(), 0, "a purchase refused as offer gone removes the row")
			end)
		end)

		Test("Buy: a non-commodity lot the house no longer lists is refused as offer gone", function()
			local savedHas, savedLive = Api.Has, Query.GetLiveAuctionRow
			local ok, reason
			Api.Has = function() return true end
			Query.GetLiveAuctionRow = function() return nil end
			local called, err = pcall(function()
				ok, reason = Agio.AH.Buy.BuySingle(5, 100, { itemID = 901, itemLevel = 0, itemSuffix = 0 }, "Item", 1,
					{ itemID = 901, auctionID = 5, price = 100, qty = 1 }, function() end)
			end)
			Api.Has, Query.GetLiveAuctionRow = savedHas, savedLive
			if not called then
				error(err, 0)
			end
			AssertEq(ok, false, "the purchase is not sent")
			AssertEq(reason, Agio.Enums.PurchaseRefusal.OFFER_GONE, "the vanished lot is an offer gone")
		end)

		Test("Sniper: an answer that cannot be read removes the rows of its item", function()
			local item = Item(901, 30, false)
			WithEngineStub({ browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				env.tick(nil, 1)
				Query.GetSearchOffers = function()
					error("the answer cannot be read", 0)
				end
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
				AssertEq(#Engine.GetGroups(), 0, "an answer that cannot be read confirms nothing: the row goes")
				AssertEq(select(1, Engine.GetState()), "WAIT_READY", "the scan goes on")
			end)
		end)

		Test("Sniper rows: only the live answer makes a row; a stored lowest and market never do", function()
			local item = Item(950, 30, false)
			WithEngineStub({ browseItems = { item }, offers = {}, fullItem = true, maxCrowdLots = 0 }, function(env)
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				AssertEq(#Engine.GetGroups(), 0, "an empty live answer gives no row, whatever the stored lowest (30) and market (100)")
			end)
			WithEngineStub({ browseItems = { item }, offers = { Lot(7, 35, 1) }, fullItem = true, maxCrowdLots = 0 }, function(env)
				AssertEq(Engine.Start(), true, "the Sniper starts")
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "a live lot makes its row")
				AssertEq(groups[1].auctions[1].unitPrice, 35, "the row's price is the live one, not the stored lowest (30)")
			end)
		end)

		Test("Sniper: an unanswered category browse (watchdog) removes old rows of that category only", function()
			local herbs = Item(961, 30, false)
			local other = Item(962, 30, false)
			WithEngineStub({ browseItems = {}, offers = {}, fullItem = true, maxCrowdLots = 0 }, function(env)
				local herbsRow = RowOf(herbs, 1, 30, "Uno")
				local otherRow = RowOf(other, 2, 30, "Dos")
				otherRow.category = "Ore"
				Engine.SetResultsForTests({ herbsRow, otherRow })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				env.tick(nil, 1)
				AssertEq(select(1, Engine.GetState()), "QUERYING", "the browse is waiting for an answer")
				AssertTrue(#env.timers >= 1, "the browse watchdog timer was armed")
				env.timers[#env.timers].fn()
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "only the other category keeps its row")
				AssertEq(groups[1].itemID, 962, "the timed-out category's row was removed")
			end)
		end)

		Test("Sniper purchase: GAME_ERROR removes the unconfirmed row and rechecks it live first; a lot still for sale comes back", function()
			local item = Item(971, 30, false)
			-- Case A: already sold (live answer omits it) -> stays gone.
			WithEngineStub({ browseItems = {}, offers = {}, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				local row = Engine.GetGroups()[1].auctions[1]
				Engine.BeginBuy()
				Engine.EndBuy(row, false, Agio.Enums.PurchaseRefusal.GAME_ERROR)
				AssertEq(#Engine.GetGroups(), 0, "the unconfirmed row is not shown as buyable after GAME_ERROR")
				env.tick(nil, 1)
				AssertEq(select(1, Engine.GetState()), "SEARCHING", "the item is searched live before any browse")
				AssertEq(#env.searchCalls, 1, "one priority search was sent")
				AssertEq(env.searchCalls[1].itemID, 971, "the searched item is the refused lot's item")
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
				AssertEq(#Engine.GetGroups(), 0, "the sold lot stays gone after the empty live answer")
			end)
			-- Case B: still for sale (e.g. not enough money) -> comes back with its original category.
			WithEngineStub({ browseItems = {}, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				local seeded = RowOf(item, 1, 30, "Uno")
				seeded.category = "Herbs"
				Engine.SetResultsForTests({ seeded })
				AssertEq(Engine.Start(), true, "the Sniper starts")
				local row = Engine.GetGroups()[1].auctions[1]
				Engine.BeginBuy()
				Engine.EndBuy(row, false, Agio.Enums.PurchaseRefusal.GAME_ERROR)
				AssertEq(#Engine.GetGroups(), 0, "the unconfirmed row leaves until confirmed live")
				env.tick(nil, 1)
				AssertEq(select(1, Engine.GetState()), "SEARCHING", "priority live recheck runs before anything else")
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "the lot still for sale comes back after the live answer confirms it")
				AssertEq(groups[1].auctions[1].category, "Herbs", "the restored row keeps its original category")
			end)
		end)

		Test("Buy: non-commodity OFFER_GONE marks list stale and shows exactly one offer_gone toast", function()
			local savedHas, savedLive, savedRefusal = Api.Has, Query.GetLiveAuctionRow, Agio.Kit.ShowRefusal
			local shown = {}
			Api.Has = function() return true end
			Query.GetLiveAuctionRow = function() return nil, true end
			Agio.Kit.ShowRefusal = function(key) shown[#shown + 1] = key end
			Agio.AH.Buy.ClearListStale("test")
			local ok, reason
			local called, err = pcall(function()
				ok, reason = Agio.AH.Buy.BuySingle(5, 100, { itemID = 901, itemLevel = 0, itemSuffix = 0 }, "Item", 1,
					{ itemID = 901, auctionID = 5, price = 100, qty = 1 }, function() end)
				Agio.UI.AHModals.ShowRefusal(reason)
			end)
			local stale = Agio.AH.Buy.IsListStale()
			Agio.AH.Buy.ClearListStale("test")
			Api.Has, Query.GetLiveAuctionRow, Agio.Kit.ShowRefusal = savedHas, savedLive, savedRefusal
			if not called then
				error(err, 0)
			end
			AssertEq(ok, false, "the purchase is not sent")
			AssertEq(reason, Agio.Enums.PurchaseRefusal.OFFER_GONE, "the reason is OFFER_GONE")
			AssertEq(stale, true, "the list on screen is marked out of date")
			AssertEq(#shown, 1, "exactly one toast is shown across buy service and AHModals")
			AssertEq(shown[1], "offer_gone", "the toast uses the existing offer_gone key")
		end)

		Test("Buy: non-commodity incomplete results report ROW_UNCONFIRMED with one toast and stale list", function()
			local savedHas, savedLive, savedRefusal = Api.Has, Query.GetLiveAuctionRow, Agio.Kit.ShowRefusal
			local shown = {}
			Api.Has = function() return true end
			Query.GetLiveAuctionRow = function() return nil, false end
			Agio.Kit.ShowRefusal = function(key) shown[#shown + 1] = key end
			Agio.AH.Buy.ClearListStale("test")
			local ok, reason
			local called, err = pcall(function()
				ok, reason = Agio.AH.Buy.BuySingle(5, 100, { itemID = 901, itemLevel = 0, itemSuffix = 0 }, "Item", 1,
					{ itemID = 901, auctionID = 5, price = 100, qty = 1 }, function() end)
				Agio.UI.AHModals.ShowRefusal(reason)
			end)
			local stale = Agio.AH.Buy.IsListStale()
			Agio.AH.Buy.ClearListStale("test")
			Api.Has, Query.GetLiveAuctionRow, Agio.Kit.ShowRefusal = savedHas, savedLive, savedRefusal
			if not called then
				error(err, 0)
			end
			AssertEq(ok, false, "the purchase is not sent")
			AssertEq(reason, Agio.Enums.PurchaseRefusal.ROW_UNCONFIRMED, "incomplete results do not say OFFER_GONE")
			AssertEq(stale, true, "the list on screen is marked out of date")
			AssertEq(#shown, 1, "exactly one toast is shown across buy service and AHModals")
			AssertEq(shown[1], "row_unconfirmed", "the toast uses row_unconfirmed")
		end)

		Test("Sniper recheck: waiting normal candidate is searched right after recheck ends in every way", function()
			local modes = { "answer", "empty", "watchdog", "refused", "pause_resume", "ah_closed" }
			for _, mode in ipairs(modes) do
				local itemA = Item(981, 30, false)
				local itemB = Item(982, 30, false)
				local itemR = Item(983, 30, false)
				local opts = {
					browseItems = { itemA, itemB },
					offers = {},
					offerCommodity = false,
					fullItem = true,
					maxCrowdLots = 0,
					clock = 1000,
					ahOpen = true,
				}
				WithEngineStub(opts, function(env)
					local seededR = RowOf(itemR, 3, 30, "Recheck")
					Engine.SetResultsForTests({ seededR })
					AssertEq(Engine.Start(), true, mode .. ": Sniper starts")
					BrowseAndAnswer(env)
					-- First search for itemA is refused: itemA stays in currentCandidate and candidateIdx moved past it.
					local origSearch = Query.SearchItem
					Query.SearchItem = function()
						return false, "throttled"
					end
					env.tick(nil, 1)
					AssertEq(select(1, Engine.GetState()), "WAIT_READY", mode .. ": refused itemA waits")
					Query.SearchItem = origSearch
					opts.clock = opts.clock + 5

					-- Queue a priority recheck for itemR while itemA waits.
					Engine.BeginBuy()
					Engine.EndBuy(seededR, false, Agio.Enums.PurchaseRefusal.GAME_ERROR)
					AssertEq(#Engine.GetGroups(), 0, mode .. ": itemR removed until confirmed")

					if mode == "refused" then
						-- Recheck send refused: stays queued and keeps itemA waiting; next send runs itemR then itemA.
						Query.SearchItem = function()
							return false, "throttled"
						end
						env.tick(nil, 1)
						Query.SearchItem = origSearch
						opts.clock = opts.clock + 5
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": itemR retried first")
						env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, itemR.itemKey)
					elseif mode == "pause_resume" then
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": itemR sent first")
						Engine.Pause("test")
						Engine.Resume()
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": paused itemR resent on resume")
						env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, itemR.itemKey)
					elseif mode == "ah_closed" then
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": itemR sent first")
						env.handlers["AUCTION_HOUSE_CLOSED"]()
						opts.ahOpen = true
					elseif mode == "watchdog" then
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": itemR sent first")
						env.timers[#env.timers].fn()
					elseif mode == "answer" then
						opts.offers = { Lot(3, 30, 1) }
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": itemR sent first")
						env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, itemR.itemKey)
						AssertEq(#Engine.GetGroups(), 1, mode .. ": live itemR restored")
					else
						env.tick(nil, 1)
						AssertEq(env.searchCalls[#env.searchCalls].itemID, 983, mode .. ": itemR sent first")
						env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, itemR.itemKey)
						AssertEq(#Engine.GetGroups(), 0, mode .. ": empty itemR stays gone")
					end

					-- Next step MUST search waiting itemA, never skip to itemB.
					env.tick(nil, 1)
					AssertEq(env.searchCalls[#env.searchCalls].itemID, 981, mode .. ": waiting candidate itemA searched right after recheck")
				end)
			end
		end)

		Test("Sniper recheck: queued between BiS item-key batches does not disturb batch order or phase", function()
			local ids = {}
			for i = 1, 60 do
				ids[i] = 10000 + i
			end
			local itemR = Item(990, 30, false)
			WithEngineStub({ browseItems = {}, offers = {}, offerCommodity = false, fullItem = true, maxCrowdLots = 0, enabledCategories = { bis_leveling = true } }, function(env)
				Agio.PriceEngine.GetBisLevelingItemIds = function() return ids end
				Agio.PriceEngine.GetBisLevelingClasses = function() return { { token = "WARRIOR", id = 1, itemCount = #ids } } end
				Agio.PriceEngine.GetBisLevelingItemIdsForClasses = function() return ids end
				Agio.PriceEngine.HasBisSyncList = function() return false end

				local seededR = RowOf(itemR, 1, 30, "BiSDeal")
				Engine.SetResultsForTests({ seededR })
				local keyBatches = {}
				local origSearchKeys = Query.SearchItemKeys
				Query.SearchItemKeys = function(batch)
					keyBatches[#keyBatches + 1] = #batch
					return true
				end
				local okCall, err = pcall(function()
					AssertEq(Engine.Start(), true, "BiS Sniper starts")
					env.tick(nil, 1)
					AssertEq(#keyBatches, 1, "first BiS batch sent")
					env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
					-- Between batch 1 and batch 2: queue a GAME_ERROR recheck.
					Engine.BeginBuy()
					Engine.EndBuy(seededR, false, Agio.Enums.PurchaseRefusal.GAME_ERROR)
					env.tick(nil, 1)
					AssertEq(env.searchCalls[#env.searchCalls].itemID, 990, "recheck runs before batch 2")
					env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, itemR.itemKey)
					env.tick(nil, 1)
					AssertEq(#keyBatches, 2, "second BiS batch runs right after recheck without losing browse phase")
					AssertEq(keyBatches[2], 10, "second BiS batch keeps the remaining 10 keys")
				end)
				Query.SearchItemKeys = origSearchKeys
				if not okCall then
					error(err, 0)
				end
			end)
		end)

		Test("Sniper #255 (3): disabling a subcategory or BiS class retires its rows at once", function()
			local categories = {
				{
					id = "7", name = "Trade Goods", filters = { { classID = 7 } },
					subCategories = {
						{ id = "7:7", name = "Metal", filters = { { classID = 7, subClassID = 7 } } },
						{ id = "7:9", name = "Herbs", filters = { { classID = 7, subClassID = 9 } } },
					},
				},
			}
			WithEngineStub({ categories = categories, enabledCategories = { ["7"] = true } }, function()
				local ore = RowOf(Item(991, 30, false), 1, 30, "Trade Goods")
				ore.classID, ore.subClassID = 7, 7
				local herb = RowOf(Item(992, 30, false), 2, 30, "Trade Goods")
				herb.classID, herb.subClassID = 7, 9
				Engine.SetResultsForTests({ ore, herb })
				Agio.Config.Set("sniperSubCategories", { ["7:9"] = false })
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "disabled subcategory row leaves immediately")
				AssertEq(groups[1].itemID, 991, "enabled subcategory row stays")
			end)
			WithEngineStub({ enabledCategories = { bis_leveling = true } }, function()
				local bisName = Agio.Strings.T("ah_sniper", "cat_bis_short")
				Agio.PriceEngine.GetBisLevelingItemIds = function() return { 111, 222 } end
				Agio.PriceEngine.GetBisLevelingClasses = function()
					return { { token = "WARRIOR", id = 1, itemCount = 1 }, { token = "MAGE", id = 2, itemCount = 1 } }
				end
				Agio.PriceEngine.GetBisLevelingItemIdsForClasses = function(cls)
					local out = {}
					if cls.WARRIOR ~= false then out[#out + 1] = 111 end
					if cls.MAGE ~= false then out[#out + 1] = 222 end
					return out
				end
				Agio.PriceEngine.HasBisSyncList = function() return false end
				AssertEq(Engine.Start(), true, "BiS Sniper starts")
				Engine.SetResultsForTests({ RowOf(Item(111, 30, false), 1, 30, bisName), RowOf(Item(222, 30, false), 2, 30, bisName) })
				Agio.Config.Set("sniperBisClasses", { MAGE = false })
				local groups = Engine.GetGroups()
				AssertEq(#groups, 1, "disabled BiS class row leaves immediately")
				AssertEq(groups[1].itemID, 111, "enabled BiS class row stays")
			end)
		end)

		Test("Sniper #255 (4): a complete answer from another view ends the Sniper wait so the watchdog never removes confirmed rows", function()
			local item = Item(993, 30, false)
			local opts = { browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "Sniper starts")
				BrowseAndAnswer(env)
				env.tick(nil, 1)
				AssertEq(select(1, Engine.GetState()), "SEARCHING", "Sniper waits for item 993")
				local watchdog = env.timers[#env.timers]
				local origOwner = Query.SearchOwner
				Query.SearchOwner = function() return "buy" end
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
				Query.SearchOwner = origOwner
				AssertEq(select(1, Engine.GetState()), "WAIT_READY", "complete answer from buy tab ends Sniper wait")
				watchdog.fn()
				AssertEq(#Engine.GetGroups(), 1, "old watchdog does not remove the row confirmed by the complete answer")
			end)
		end)

		Test("Sniper #255 (4, incomplete): an incomplete answer with offers from another view ends the wait and keeps the row", function()
			local item = Item(993, 30, false)
			local opts = { browseItems = { item }, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = false, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				Engine.SetResultsForTests({ RowOf(item, 1, 30, "Uno") })
				AssertEq(Engine.Start(), true, "Sniper starts")
				BrowseAndAnswer(env)
				env.tick(nil, 1)
				AssertEq(select(1, Engine.GetState()), "SEARCHING", "Sniper waits for item 993")
				local watchdog = env.timers[#env.timers]
				local origOwner = Query.SearchOwner
				Query.SearchOwner = function() return "buy" end
				env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
				Query.SearchOwner = origOwner
				AssertEq(select(1, Engine.GetState()), "WAIT_READY", "incomplete answer with offers from buy tab ends Sniper wait")
				watchdog.fn()
				AssertEq(#Engine.GetGroups(), 1, "watchdog does not remove the row held by the incomplete answer")
			end)
		end)

		Test("Sniper #255 (3, recheck): switching a category off drops its queued recheck so it cannot bring back a row", function()
			local itemDos = Item(995, 30, false)
			local categories = {
				{ id = "1", name = "Uno", filters = { { classID = 1 } } },
				{ id = "2", name = "Dos", filters = { { classID = 2 } } },
			}
			local opts = {
				categories = categories,
				enabledCategories = { ["1"] = true, ["2"] = true },
				browseItems = {},
				offers = { Lot(1, 30, 1) },
				offerCommodity = false,
				fullItem = true,
				maxCrowdLots = 0,
			}
			WithEngineStub(opts, function(env)
				local row = RowOf(itemDos, 1, 30, "Dos")
				Engine.SetResultsForTests({ row })
				AssertEq(Engine.Start(), true, "Sniper starts")
				Engine.BeginBuy(row)
				Engine.EndBuy(row, false, Agio.Enums.PurchaseRefusal.GAME_ERROR)
				AssertEq(#Engine.GetGroups(), 0, "row removed while recheck is queued")
				Agio.Config.Set("sniperCategories", { ["1"] = true, ["2"] = false })
				env.tick(nil, 1)
				AssertEq(#env.searchCalls, 0, "disabled category recheck sends no search")
				AssertEq(#Engine.GetGroups(), 0, "disabled category row never comes back")
			end)
		end)

		Test("Sniper #255 (6, live row): GetLiveAuctionRow scans past position 80", function()
			local savedAvail = Api.IsAvailable
			local savedHas = Api.Has
			local savedCanRead = Api.CanReadItemResults
			local savedNum = Api.GetNumItemSearchResults
			local savedInfo = Api.GetItemSearchResultInfo
			local savedHasFull = Api.HasFullItemSearchResults
			local itemKey = { itemID = 996, itemLevel = 0, itemSuffix = 0 }
			Api.IsAvailable = function() return true end
			Api.Has = function(name)
				return name == "GetItemSearchResultInfo" or savedHas(name)
			end
			Api.CanReadItemResults = function() return true end
			Api.GetNumItemSearchResults = function() return 100 end
			Api.GetItemSearchResultInfo = function(_, idx)
				return { auctionID = idx, buyoutAmount = 1000, quantity = 1 }
			end
			Api.HasFullItemSearchResults = function() return true end
			local row, complete = Query.GetLiveAuctionRow({ itemKey = itemKey, auctionID = 81, searchIndex = 1 })
			Api.IsAvailable = savedAvail
			Api.Has = savedHas
			Api.CanReadItemResults = savedCanRead
			Api.GetNumItemSearchResults = savedNum
			Api.GetItemSearchResultInfo = savedInfo
			Api.HasFullItemSearchResults = savedHasFull
			AssertTrue(row ~= nil or complete == false, "lot at position 81 is either found or not reported as proven gone")
		end)

		Test("Sniper #255 (6, coordinator): confirming a replaced Ask modal passes STALE_QUOTE to Sniper and triggers one live search", function()
			local Coordinator = Agio.MODULES.BuyCoordinator
			local item = Item(997, 30, true)
			local savedPresenter = Coordinator._presenterForTests
			local savedBuyComm = Agio.AH.Buy.StartCommodity
			local savedCancelComm = Agio.AH.Buy.CancelPendingCommodity
			local savedMarkStale = Agio.AH.Buy.MarkListStale
			local savedGetQuote = Agio.AH.Buy.GetQuote
			local savedStartComm = Agio.AH.Buy.StartCommodity
			local savedGetMoney = Api.GetMoney
			local modalConfirm = nil
			local refusals = {}
			local origHas = Api.Has
			local origStartComm = Api.StartCommoditiesPurchase
			local origCancelComm = Api.CancelCommoditiesPurchase
			local ok, err = pcall(function()
				WithEngineStub({ browseItems = {}, offers = { Lot(1, 30, 1) }, offerCommodity = true, fullItem = true, maxCrowdLots = 0 }, function(env)
					local row = RowOf(item, 1, 30, "Herbs")
					row.isCommodity = true
					row.unitPrice = 30
					row.buyout = 30
					Engine.SetResultsForTests({ row })
					AssertEq(Engine.Start(), true, "Sniper starts")
					Coordinator.SetPresenter({
						ConfirmPrompt = function(_, onConfirm)
							modalConfirm = onConfirm
							return { Close = function() end }
						end,
						CloseConfirm = function() end,
						ShowRefusal = function(reason) refusals[#refusals + 1] = reason end,
						Notify = function() end,
						AfterPurchase = function() end,
					})
					-- Keep the REAL Agio.AH.Buy.CancelPendingCommodity and StartCommodity:
					local stubHas = Api.Has
					Api.Has = function(name)
						if name == "StartCommoditiesPurchase" or name == "CancelCommoditiesPurchase" then
							return true
						end
						return stubHas(name)
					end
					Api.GetMoney = function() return 100000 end
					Api.StartCommoditiesPurchase = function() return true end
					Api.CancelCommoditiesPurchase = function() return true end
					Agio.AH.Buy.MarkListStale = function() end
					local offer = { itemID = 997, itemKey = item.itemKey, auctionID = 1, isCommodity = true, price = 30, unitPrice = 30, buyout = 30, qty = 1, quantity = 1 }
					-- Start a Sniper commodity buy that opens the Ask modal:
					Engine.BeginBuy(row)
					local origSavedMode = Agio.Config.Get("ahBuyMode")
					Agio.Config.Set("ahBuyMode", "ask")
					Coordinator.Click(item, offer, nil, nil, 1, function(purchased, reason)
						Engine.EndBuy(row, purchased, reason)
					end)
					-- Real COMMODITY_PRICE_UPDATED opens the Ask modal:
					Agio.Events.FireWoWEventForTests("COMMODITY_PRICE_UPDATED", 30, 30)
					AssertTrue(type(modalConfirm) == "function", "Ask modal opened for Sniper commodity")
					-- Replace the waiting quote via Reset (runs the REAL CancelPendingCommodity -> CANCELLED):
					Coordinator.Reset()
					-- Player confirms the stale modal:
					modalConfirm()
					Agio.Config.Set("ahBuyMode", origSavedMode)
					AssertEq(#refusals, 1, "one refusal notice shown for stale quote")
					AssertEq(refusals[1], Agio.Enums.PurchaseRefusal.STALE_QUOTE, "notice is STALE_QUOTE")
					-- Sniper must receive STALE_QUOTE and queue one live search even after the real CancelPendingCommodity drained attemptEnds:
					AssertEq(Agio.AH.Gate.IsBusy(), false, "gate is not busy after real CancelPendingCommodity")
					AssertEq(Agio.AH.Gate.IsPurchaseHeld(), false, "gate purchase hold is released after real CancelPendingCommodity")
					AssertEq(#Engine.GetGroups(), 0, "stale quote row was retired before recheck")
					env.tick(nil, 1)
					AssertEq(#env.searchCalls, 1, "confirming stale modal triggers one live Sniper search")
					AssertEq(env.searchCalls[1].itemID, 997, "live search is for the stale quote item")
				end)
			end)
			Agio.AH.Buy.StartCommodity = savedStartComm
			Api.GetMoney = savedGetMoney
			Agio.AH.Buy.StartCommodity = savedBuyComm
			Agio.AH.Buy.CancelPendingCommodity = savedCancelComm
			Agio.AH.Buy.MarkListStale = savedMarkStale
			Agio.AH.Buy.GetQuote = savedGetQuote
			if savedPresenter then
				Coordinator.SetPresenter(savedPresenter)
			end
			Api.Has = origHas
			Api.StartCommoditiesPurchase = origStartComm
			Api.CancelCommoditiesPurchase = origCancelComm
			if not ok then
				error(err, 0)
			end
		end)

		Test("Sniper #255 (5): resending a category browse resets the extra-page counter", function()
			local moreCalls = 0
			local origMore = Api.RequestMoreBrowseResults
			local opts = { fullBrowse = false, maxCrowdLots = 0 }
			WithEngineStub(opts, function(env)
				Api.RequestMoreBrowseResults = function() moreCalls = moreCalls + 1 end
				AssertEq(Engine.Start(), true, "Sniper starts")
				env.tick(nil, 1)
				-- First browse consumes all 3 extra pages, then pause and resume mid-browse.
				for _ = 1, 3 do
					env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				end
				AssertEq(moreCalls, 3, "first browse requested 3 extra pages")
				Engine.Pause("test")
				Engine.Resume()
				-- Resent category browse resets the counter and reads all 3 extra pages again.
				env.tick(nil, 1)
				for _ = 1, 4 do
					env.handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				end
				AssertEq(moreCalls, 6, "resumed browse also gets all 3 extra pages after counter reset")
				Api.RequestMoreBrowseResults = origMore
			end)
		end)

		Test("Sniper #255 (6): STALE_QUOTE and ROW_UNCONFIRMED recheck the item live instead of dropping it for good", function()
			for _, refusal in ipairs({ Agio.Enums.PurchaseRefusal.STALE_QUOTE, Agio.Enums.PurchaseRefusal.ROW_UNCONFIRMED }) do
				local item = Item(994, 30, false)
				WithEngineStub({ browseItems = {}, offers = { Lot(1, 30, 1) }, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
					local row = RowOf(item, 1, 30, "Herbs")
					Engine.SetResultsForTests({ row })
					AssertEq(Engine.Start(), true, refusal .. ": Sniper starts")
					Engine.BeginBuy()
					Engine.EndBuy(row, false, refusal)
					AssertEq(#Engine.GetGroups(), 0, refusal .. ": unconfirmed row leaves while rechecking")
					env.tick(nil, 1)
					AssertEq(env.searchCalls[#env.searchCalls].itemID, 994, refusal .. ": Sniper searches item live first")
					env.handlers["ITEM_SEARCH_RESULTS_UPDATED"](nil, item.itemKey)
					AssertEq(#Engine.GetGroups(), 1, refusal .. ": lot still for sale comes back after live answer")
				end)
			end
		end)

		Test("Sniper #255 (MAX_RESULTS): hard cap of 200 keeps most profitable rows and never evicts a row in purchase", function()
			local function CountRows()
				local groups = Engine.GetGroups()
				local n = 0
				local byID = {}
				for i = 1, #groups do
					for j = 1, #groups[i].auctions do
						n = n + 1
						byID[groups[i].auctions[j].itemID] = groups[i].auctions[j]
					end
				end
				return n, byID
			end
			local function SeedFull(worstProfit)
				local rows = {}
				for i = 1, 200 do
					local item = Item(5000 + i, 50, false)
					local row = RowOf(item, i, 50, "Ore")
					row.estProfit = worstProfit + (i - 1) * 10
					rows[i] = row
				end
				return rows
			end

			-- 1. 201st better row replaces the worst (total == 200).
			local better = Item(6001, 10, false)
			WithEngineStub({ browseItems = { better }, offers = { Lot(9001, 10, 1) }, market = 10000, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests(SeedFull(100))
				AssertEq(Engine.Start(), true, "better: Sniper starts")
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				local count, byID = CountRows()
				AssertEq(count, 200, "better: total never exceeds 200")
				AssertTrue(byID[6001] ~= nil, "better: 201st better row is added")
				AssertEq(byID[5001], nil, "better: worst row (profit 100) was replaced")
				AssertTrue(byID[5002] ~= nil, "better: second-worst row (profit 110) stayed")
			end)

			-- 2. 201st worse row is not added (total == 200).
			local worse = Item(6002, 50, false)
			WithEngineStub({ browseItems = { worse }, offers = { Lot(9002, 50, 1) }, market = 100, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests(SeedFull(100))
				AssertEq(Engine.Start(), true, "worse: Sniper starts")
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				local count, byID = CountRows()
				AssertEq(count, 200, "worse: total stays 200")
				AssertEq(byID[6002], nil, "worse: 201st worse row is not added")
				AssertTrue(byID[5001] ~= nil, "worse: existing worst row stayed")
			end)

			-- 3. A row whose purchase is in flight stays even when it is the worst row.
			local better2 = Item(6003, 10, false)
			WithEngineStub({ browseItems = { better2 }, offers = { Lot(9003, 10, 1) }, market = 10000, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				local seeded = SeedFull(100)
				Engine.SetResultsForTests(seeded)
				AssertEq(Engine.Start(), true, "protected: Sniper starts")
				Engine.BeginBuy(seeded[1])
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				local count, byID = CountRows()
				AssertEq(count, 200, "protected: total stays 200")
				AssertTrue(byID[6003] ~= nil, "protected: better row is added")
				AssertTrue(byID[5001] ~= nil, "protected: row in purchase stays even as the worst")
				AssertEq(byID[5002], nil, "protected: next-worst unprotected row was replaced instead")
				Engine.EndBuy(seeded[1], false, Agio.Enums.PurchaseRefusal.CANCELLED)
			end)

			-- 4. BeginBuy() without a row protects all existing rows and total still never exceeds 200.
			local better3 = Item(6004, 10, false)
			WithEngineStub({ browseItems = { better3 }, offers = { Lot(9004, 10, 1) }, market = 10000, offerCommodity = false, fullItem = true, maxCrowdLots = 0 }, function(env)
				Engine.SetResultsForTests(SeedFull(100))
				AssertEq(Engine.Start(), true, "any: Sniper starts")
				Engine.BeginBuy()
				BrowseAndAnswer(env)
				SearchAndAnswer(env, false)
				local count, byID = CountRows()
				AssertEq(count, 200, "any: total stays 200 while unspecified purchase is in flight")
				AssertEq(byID[6004], nil, "any: new row does not evict any row while unspecified purchase is in flight")
				AssertTrue(byID[5001] ~= nil, "any: existing worst row stayed")
				Engine.EndBuy(nil, false, Agio.Enums.PurchaseRefusal.CANCELLED)
			end)
		end)
end
