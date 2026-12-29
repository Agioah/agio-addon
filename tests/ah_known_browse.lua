-- Offline tests for the known rows of a Buy category (KnownBrowse, issue #231): a picked category lists the items Agio knows at
-- once, with their last known price, the browse query still goes out, and its answer is merged into those rows in place, spread
-- over frames. The merge rules and the spreading are tested with fake deps; the window is tested against a fake client (as
-- tests/ah_browse_retry.lua does): the browse query is recorded, the answer is fired by hand, C_Timer.After is queued and run
-- by the test. Only synthetic items are used (ids 920001 and up, made-up names). Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local KB = Agio.MODULES.KnownBrowse
	local BI = Agio.MODULES.BrowseIndex
	local Api = Agio.AH.Api
	local Query = Agio.AH.Query
	local Gate = Agio.AH.Gate

	-- ---------------------------------------------------------------------------
	-- The merge rules and the stale answers (no frame)
	-- ---------------------------------------------------------------------------
	Test("Known merge: an answer of another category is stale, an answer with one item of this category is not", function()
		local index = BI.Build({ "i:920001", "i:920002", "i:920003" }, function(id)
			if id == 920001 then return "Alfa", 7, 5 end
			if id == 920002 then return "Beta", 2, 1 end
			return "Gamma", nil, nil
		end)
		local seven = { { classID = 7 } }
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920002 } } }, index, seven), true,
			"only items of another class: a late answer of another category")
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920001 } }, { itemKey = { itemID = 920002 } } }, index, seven), false,
			"one item of this category is enough")
		AssertEq(KB.IsStale({ { itemKey = { itemID = 920003 } } }, index, seven), false,
			"an item with no known class is not evidence against the answer")
	end)
	local realGetBrowse, realHasFull = Api.GetBrowseResults, Api.HasFullBrowseResults
	local realPublish = Agio.PriceFeed.Publish

	local function RestoreAdapter()
		Api.GetBrowseResults, Api.HasFullBrowseResults = realGetBrowse, realHasFull
		Agio.PriceFeed.Publish = realPublish
	end

		Test("Browse answer in steps: the same rows and one price event as GetBrowseItems", function()
		local raw = {
			{ itemKey = { itemID = 920001, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = 4100, totalQuantity = 3 },
			{ itemKey = { itemID = 920002, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = 0, totalQuantity = 0 },
			{ itemKey = { itemID = 920003, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = 250, totalQuantity = 9 },
		}
		local ok, err = pcall(function()
			Api.GetBrowseResults = function() return raw end
			Api.HasFullBrowseResults = function() return true end
			local events = 0
			Agio.PriceFeed.Publish = function() events = events + 1 end
			local whole = Query.GetBrowseItems()
			AssertEq(events, 1, "GetBrowseItems publishes one price event")
			events = 0
			local session = Query.BeginBrowseAnswer()
			AssertEq(session.full, true, "the session holds what the client says about the results")
			local steps = 0
			while not Query.StepBrowseAnswer(session, 1, 1000) do
				steps = steps + 1
			end
			local stepped = Query.EndBrowseAnswer(session)
			AssertEq(steps, 2, "three entries, one a step")
			AssertEq(events, 1, "the session publishes one price event too")
			AssertEq(#stepped, #whole, "the same number of rows")
			for i = 1, #whole do
				AssertEq(stepped[i].id, whole[i].id, "row " .. i .. " is the same item")
				AssertEq(stepped[i].minPrice, whole[i].minPrice, "row " .. i .. " has the same price")
				AssertEq(stepped[i].totalQuantity, whole[i].totalQuantity, "row " .. i .. " has the same quantity")
			end
		end)
		RestoreAdapter()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Absent items: each gets 0 in one price event, never a nil", function()
		local ok, err = pcall(function()
			local events = {}
			Agio.PriceFeed.Publish = function(map, source) events[#events + 1] = { map = map, source = source } end
			AssertEq(Query.RecordBrowseAbsent({ "i:920002", "i:920003" }), 2, "two items recorded")
			AssertEq(#events, 1, "one price event")
			AssertEq(events[1].map["i:920002"], 0, "the first shows 0")
			AssertEq(events[1].map["i:920003"], 0, "the second shows 0")
			AssertEq(Query.RecordBrowseAbsent({}), 0, "nothing to record for no items")
		end)
		RestoreAdapter()
		if not ok then
			error(err, 0)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- The window: the Buy tab with the category rows, against the fake client
	-- ---------------------------------------------------------------------------
	local realCategories = Query.GetCategories
	local realReference = Agio.PriceEngine.GetReference
	local realListPrices = Agio.PriceEngine.GetListPrices
	local realKeys = Agio.PriceEngine.GetKnownItemKeys
	local realReadKnown = BI.ReadKnown
	local realCreateFrame, realTimer, realGetTime = _G.CreateFrame, _G.C_Timer, _G.GetTime
	local realNotify, realLog = Agio.Kit.Notify, Agio.Log
	local realAuctionHouse = _G.C_AuctionHouse

	local client, loading, captured
	local clock = 5000
	-- The last known prices of the synthetic items (the stored latest price, read through the price engine).
	local PRICES = {}
	-- The synthetic items of the index: class 7 (Alfa, Beta, Gamma) and class 2 (Delta).
	local NAMES = {
		[920001] = { "Alfa", 7, 5 },
		[920002] = { "Beta", 7, 5 },
		[920003] = { "Gamma", 7, 5 },
		[930001] = { "Delta", 2, 1 },
		[920004] = { "Epsilon", 7, 5 },
		[930002] = { "Zeta", 2, 1 },
	}
	local KEYS_ALL = { "i:920001", "i:920002", "i:920003", "i:930001" }
	-- The known keys the index reads (a test grows them the way a scan does: a new table, as the price engine gives).
	local keysNow = KEYS_ALL
	-- Counts BROWSE_INDEX_CHANGED: the list is told once per index change; a price update alone tells nothing (issue #154).
	local indexChanges = 0
	Agio.Events.On("BROWSE_INDEX_CHANGED", function() indexChanges = indexChanges + 1 end)
	local CATS = {
		{ id = "b:7", name = "Armas", filters = { { classID = 7 } }, subCategories = {} },
		{ id = "b:2", name = "Consumibles", filters = { { classID = 2 } }, subCategories = {} },
		{ id = "inv", name = "Por ranura", filters = { { classID = 7 } }, implicitFilter = 4, subCategories = {} },
	}

	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function(self) return NewWidget("Texture", self) end
				end
				if k == "IsShown" or k == "IsVisible" then
					return function(self) return self._shown end
				end
				if k == "Show" then
					return function(self) self._shown = true end
				end
				if k == "Hide" then
					return function(self) self._shown = false end
				end
				if k == "SetShown" then
					return function(self, v) self._shown = v and true or false end
				end
				if k == "SetText" then
					return function(self, v) self._text = tostring(v or "") end
				end
				if k == "GetText" then
					return function(self) return self._text end
				end
				if k == "SetScript" then
					return function(self, ev, fn) self._scripts[ev] = fn end
				end
				if k == "GetScript" then
					return function(self, ev) return self._scripts[ev] end
				end
				if k == "GetWidth" or k == "GetHeight" or k == "GetStringWidth" then
					return function() return 200 end
				end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then
					return function() return 100 end
				end
				if k == "GetFrameLevel" or k == "GetID" then
					return function() return 1 end
				end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then
					return function() return 1 end
				end
				if k == "IsEnabled" or k == "HasFocus" or k == "IsMouseOver" then
					return function() return false end
				end
				return function() end
			end,
		})
	end

	-- Runs the queued timers (the index build's frames, the merge's frames, the gate's polls) until none is left.
	local function RunAfters(limit)
		local runs = 0
		while #client.afters > 0 and runs < (limit or 400) do
			local a = table.remove(client.afters, 1)
			a.fn()
			runs = runs + 1
		end
		return runs
	end

	-- Runs the queued merge frames only (not the page waits of PAGE_WAIT_SEC, which a test runs on purpose or never).
		local function RunFramesOnly(limit)
			local runs = 0
			while runs < (limit or 400) do
				local idx = nil
				for i = 1, #client.afters do
					if client.afters[i].sec < KB.PAGE_WAIT_SEC then
						idx = i
						break
					end
				end
				if not idx then
					break
				end
				local a = table.remove(client.afters, idx)
				a.fn()
				runs = runs + 1
			end
			return runs
		end

		local builtViews = {} -- the views of the test: they stay subscribed to the events, so they are hidden and emptied at its end
	local wasOpen = false -- the gate's state before a window test; the later test files rely on it
	-- The kept category tree of the house (Agio.db.ahCategoryCopy) is written by an open Buy window: the later files of the suite
	-- (the Browse window tests read the browse tree from it) get the tree the file last saw, so it is put back at the end.
	local savedCategoryCopy = nil
	local function Begin()
		wasOpen = Gate.IsAHOpen()
		savedCategoryCopy = Agio.db.ahCategoryCopy
		Agio.Events.Emit("AH_CLOSED")
		Gate.SetAHOpen(true)
		client = { sent = {}, afters = {}, more = 0 }
		loading, captured = {}, { events = {}, toasts = {} }
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			SendSearchQuery = function(itemKey) client.sent[#client.sent + 1] = { kind = "search", itemKey = itemKey } end,
			SendBrowseQuery = function(query) client.sent[#client.sent + 1] = { kind = "browse", query = query } end,
			QueryOwnedAuctions = function() return true end,
				RequestMoreBrowseResults = function()
					client.more = client.more + 1
					return true
				end,
		}
		_G.C_Timer = {
			After = function(sec, fn) client.afters[#client.afters + 1] = { sec = sec, fn = fn } end,
			NewTimer = function(sec, fn) return { sec = sec, fn = fn, Cancel = function(self) self.cancelled = true end } end,
		}
		Agio.Kit.Notify = function(message, kind) captured.toasts[#captured.toasts + 1] = { message = message, kind = kind } end
		Agio.Log = function(level, _, evt, msg, data)
			captured.events[#captured.events + 1] = { level = level, evt = evt, data = data or {} }
		end
		Gate.SetStateForTests(nil, false)
		Gate.ResetForTests()
		_G.GetTime = function() return clock end
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		Query.GetCategories = function() return CATS end
		Agio.PriceEngine.GetReference = function(key, opts)
			if opts and opts.market then
				return nil
			end
			if PRICES[key] then
				return PRICES[key], nil, "lowest"
			end
			return nil
		end
		Agio.PriceEngine.GetListPrices = function(key, opts)
			local lowest, _, lowTag = Agio.PriceEngine.GetReference(key, opts)
			local market, _, marketTag = Agio.PriceEngine.GetReference(key, { market = true, house = opts and opts.house })
			return lowTag == "lowest" and lowest or nil, marketTag == "typical" and market or nil
		end
		Agio.MODULES.ListPrices.Forget()
		keysNow = KEYS_ALL
		Agio.PriceEngine.GetKnownItemKeys = function() return keysNow end
		BI.ReadKnown = function(id)
			local n = NAMES[id]
			if not n then
				return nil
			end
			return n[1], n[2], n[3]
		end
		BI.Invalidate("test")
	end

	local function End()
		Agio.db.ahCategoryCopy = savedCategoryCopy
		for i = 1, #builtViews do
			builtViews[i]:SelectItemForTests(nil)
			builtViews[i]:Hide()
		end
		builtViews = {}
		Agio.Events.Emit("AH_CLOSED")
		_G.C_AuctionHouse, _G.C_Timer, _G.CreateFrame, _G.GetTime = realAuctionHouse, realTimer, realCreateFrame, realGetTime
		Agio.Kit.Notify, Agio.Log = realNotify, realLog
		Query.GetCategories = realCategories
		Agio.PriceEngine.GetReference = realReference
		Agio.PriceEngine.GetListPrices = realListPrices
		Agio.MODULES.ListPrices.Forget()
		Agio.PriceEngine.GetKnownItemKeys = realKeys
		BI.ReadKnown = realReadKnown
		RestoreAdapter()
		Gate.SetAHOpen(wasOpen)
		Gate.ResetForTests()
		BI.Invalidate("test")
		PRICES = {}
	end

	-- Runs fn inside a fresh window session; the session is closed even when fn fails.
	local function InWindow(fn)
		Begin()
		local ok, err = pcall(fn)
		End()
		if not ok then
			error(err, 0)
		end
	end

	-- The Buy view in Categories, with the handlers of the browse events captured.
	local function BuildBuy()
		local handlers = {}
		local prevRegister = Agio.Events.RegisterWoWEvent
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		local ok, root = pcall(function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		end)
		Agio.Events.RegisterWoWEvent = prevRegister
		if not ok then
			error(root, 0)
		end
		builtViews[#builtViews + 1] = root
		root:SelectModeForTests("categories")
		return root, handlers
	end

	local function IdsOf(root)
		local ids = {}
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do
			ids[#ids + 1] = tostring(rows[i].id)
		end
		return table.concat(ids, ",")
	end

	local function RowOf(root, id)
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do
			if rows[i].id == id then
				return rows[i]
			end
		end
		return nil
	end

	local function LastLoading()
		return loading[#loading]
	end

	local function Events(evt)
		local out = {}
		for i = 1, #captured.events do
			if captured.events[i].evt == evt then
				out[#out + 1] = captured.events[i]
			end
		end
		return out
	end

	-- The client's answer: its browse results are `entries`, and its browse event fires.
	local function Answer(handlers, entries, full)
		Api.GetBrowseResults = function() return entries end
		Api.HasFullBrowseResults = function() return full ~= false end
		handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
	end

	local function Entry(id, minPrice, qty)
		return {
			itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
			minPrice = minPrice, totalQuantity = qty or 1,
		}
	end

	-- The loading states of the window are kept while a test runs (the listener is registered once).
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_LOADING_STATE", function(active, text)
			if loading then
				loading[#loading + 1] = { active = active, text = text }
			end
		end)
	end

	-- A list of the open house (owner decision 2026-12-29): loading rows, then only what the house answers, a page at a time.
	local function Pick(root, id)
		root:PickCategoryForTests(id or "b:7")
	end

	-- Runs the frames of an answer: not the waits of the pages (PAGE_WAIT_SEC, MORE_WAIT_SEC, the first page's).
	local function Frames()
		local left = {}
		local runs = 0
		while #client.afters > 0 and runs < 400 do
			local a = table.remove(client.afters, 1)
			if a.sec < 1 then
				a.fn()
				runs = runs + 1
			else
				left[#left + 1] = a
			end
		end
		client.afters = left
	end

	-- Runs the waits now queued, once.
	local function Waits()
		local due = client.afters
		client.afters = {}
		for i = 1, #due do
			due[i].fn()
		end
		Frames()
	end

	-- `count` items for sale from id `first`, the cheapest first.
	local function Stock(first, count)
		local out = {}
		for i = 1, count do
			out[i] = Entry(first + i - 1, 100 + i, 1)
		end
		return out
	end

	Test("Category of the open house: loading rows until the house answers, then only what is for sale", function()
		InWindow(function()
			PRICES = { ["i:920001"] = 1234, ["i:920002"] = 560 }
			local root, handlers = BuildBuy()
			BI.Get()
			Pick(root)
			AssertEq(#client.sent, 1, "one browse query goes out at the click")
			AssertEq(IdsOf(root), "", "no item Agio knows is listed before the answer")
			AssertEq(root:IsListLoadingForTests(), true, "the loading rows show")
			AssertEq(root:BrowseLoadStateForTests().empty, nil, "and no message")
			Answer(handlers, { Entry(920001, 900, 3), Entry(920002, 0, 0), Entry(920009, 800, 1) })
			Frames()
			AssertEq(root:IsListLoadingForTests(), false, "the loading rows leave with the answer")
			AssertEq(#root:GetBrowseItems(), 2, "an entry with no stock is not listed")
			AssertEq(RowOf(root, 920001).minPrice, 900, "the price is the house's")
			AssertEq(RowOf(root, 920003), nil, "a known item the house does not sell is not listed")
			AssertEq(LastLoading().active, false, "the footer's label ends")
			AssertEq(client.more, 0, "a full answer asks no page")
		end)
	end)

	Test("Category of the open house: nothing for sale says so; no answer says so and the click asks again", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			Pick(root)
			Answer(handlers, {})
			Frames()
			AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_category_none"), "nothing for sale")
			Pick(root, "b:2")
			AssertEq(root:IsCategoryListedForTests("b:2"), true, "its answer is on its way")
			Waits()
			AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_no_answer"), "the wait ends with a message")
			AssertEq(root:IsListLoadingForTests(), false, "and with no loading rows")
			AssertEq(root:IsCategoryListedForTests("b:2"), false, "a click asks again")
			Answer(handlers, { Entry(930001, 40, 2) })
			Frames()
			AssertEq(IdsOf(root), "930001", "an answer that comes late is still taken")
		end)
	end)

	Test("Category of the open house: the next page is asked near the end of the rows, and its rows never move the ones seen", function()
		InWindow(function()
			PRICES = {}
			Agio.PriceFeed.ClearLive("test")
			local root, handlers = BuildBuy()
			root:SetItemOrderForTests("price")
			local ok, err = pcall(function()
				Pick(root)
				local first = Stock(950001, 60)
				Answer(handlers, first, false)
				Frames()
				AssertEq(#root:GetBrowseItems(), 60, "the first page is listed")
				AssertEq(client.more, 0, "no page is asked while the player is at the top")
				local wheel = root:BrowseLoadStateForTests().wheel
				for _ = 1, 45 do
					wheel(nil, -1)
				end
				AssertEq(client.more, 1, "one page is asked near the end, once")
				local both = Stock(950001, 60)
				both[61], both[62] = Entry(950101, 7, 1), Entry(950102, 5, 1)
				Api.GetBrowseResults = function() return both end
				Api.HasFullBrowseResults = function() return true end
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED()
				Frames()
				local rows = root:GetBrowseItems()
				AssertEq(#rows, 62, "the new page joins")
				AssertEq(rows[1].id, 950001, "the first row stays first, although the new page is cheaper")
				AssertEq(rows[61].id .. "," .. rows[62].id, "950102,950101", "the new page is ordered in itself")
				wheel(nil, -1)
				AssertEq(client.more, 1, "a full answer asks nothing more")
			end)
			Agio.PriceFeed.ClearLive("test")
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Category of the open house: when another query took the client's results, the list's own query is sent again", function()
		InWindow(function()
			Agio.PriceFeed.ClearLive("test")
			local root, handlers = BuildBuy()
			Pick(root)
			Answer(handlers, Stock(950001, 60), false)
			Frames()
			Query.Browse("other", nil, nil, "sniper")
			local sent = #client.sent
			local wheel = root:BrowseLoadStateForTests().wheel
			for _ = 1, 45 do
				wheel(nil, -1)
			end
			AssertEq(client.more, 0, "no page of the other query is asked")
			AssertEq(#client.sent, sent + 1, "the category is asked again")
			Answer(handlers, Stock(950001, 61), true)
			Frames()
			AssertEq(#root:GetBrowseItems(), 61, "the rows already seen are not repeated")
		end)
	end)

	Test("Category of the open house: no page or browse query is sent while a purchase holds the gate", function()
		InWindow(function()
			Agio.PriceFeed.ClearLive("test")
			local root, handlers = BuildBuy()
			local ok, err = pcall(function()
				Pick(root)
				Answer(handlers, Stock(950001, 60), false)
				Frames()
				local before = IdsOf(root)
				local sent = #client.sent
				Gate.BeginPurchaseHold("confirm")
				AssertEq(Gate.IsPurchaseHeld(), true, "the purchase holds the gate")
				local wheel = root:BrowseLoadStateForTests().wheel
				for _ = 1, 45 do
					wheel(nil, -1)
				end
				AssertEq(client.more, 0, "no RequestMoreBrowseResults is sent during a purchase hold")
				AssertEq(#client.sent, sent, "no browse query is sent during a purchase hold")
				AssertEq(IdsOf(root), before, "the rows stay the same")
			end)
			Gate.EndPurchaseHold("test")
			Agio.PriceFeed.ClearLive("test")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Category of the open house: after the purchase hold ends and its wait runs, the next page is asked once and joins after the rows seen", function()
		InWindow(function()
			PRICES = {}
			Agio.PriceFeed.ClearLive("test")
			local root, handlers = BuildBuy()
			root:SetItemOrderForTests("price")
			local ok, err = pcall(function()
				Pick(root)
				Answer(handlers, Stock(950001, 60), false)
				Frames()
				local sent = #client.sent
				Gate.BeginPurchaseHold("confirm")
				local wheel = root:BrowseLoadStateForTests().wheel
				for _ = 1, 45 do
					wheel(nil, -1)
				end
				AssertEq(client.more, 0, "no page is asked while the purchase holds the gate")
				AssertEq(#client.sent, sent, "no browse query is sent while the purchase holds the gate")
				Gate.EndPurchaseHold("result")
				AssertEq(Gate.IsPurchaseHeld(), false, "the purchase hold ended")
				Waits()
				for _ = 1, 45 do
					wheel(nil, -1)
				end
				AssertEq(client.more, 1, "the next page is asked once after the hold ends and waits run")
				AssertEq(#client.sent, sent, "no extra browse query is sent")
				local both = Stock(950001, 60)
				both[61], both[62] = Entry(950101, 7, 1), Entry(950102, 5, 1)
				Api.GetBrowseResults = function() return both end
				Api.HasFullBrowseResults = function() return true end
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED()
				Frames()
				local rows = root:GetBrowseItems()
				AssertEq(#rows, 62, "the new page joins after the rows seen")
				AssertEq(rows[1].id, 950001, "the first row already seen stays first")
				AssertEq(rows[61].id .. "," .. rows[62].id, "950102,950101", "the new page goes after the rows on screen")
			end)
			Gate.EndPurchaseHold("test")
			Agio.PriceFeed.ClearLive("test")
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Category of the open house: when another query moved the ledger during a purchase hold, the list re-queries once it ends without duplicates or moving seen rows", function()
		InWindow(function()
			PRICES = {}
			Agio.PriceFeed.ClearLive("test")
			local root, handlers = BuildBuy()
			root:SetItemOrderForTests("price")
			local realLedger = Query.BrowseLedger
			local ok, err = pcall(function()
				Pick(root)
				Answer(handlers, Stock(950001, 60), false)
				Frames()
				local seenBefore = IdsOf(root)
				local sent = #client.sent
				local ledgerBump = 0
				Query.BrowseLedger = function()
					local l = realLedger()
					l.sent = l.sent + ledgerBump
					return l
				end
				Gate.BeginPurchaseHold("confirm")
				-- Another query replaced the client's results while the purchase held the gate.
				ledgerBump = 1
				local wheel = root:BrowseLoadStateForTests().wheel
				for _ = 1, 45 do
					wheel(nil, -1)
				end
				AssertEq(client.more, 0, "no page of the other query is asked during the hold")
				AssertEq(#client.sent, sent, "no browse query is sent while the purchase holds the gate")
				AssertEq(IdsOf(root), seenBefore, "the rows stay the same during the hold")
				Gate.EndPurchaseHold("result")
				Waits()
				for _ = 1, 45 do
					wheel(nil, -1)
				end
				AssertEq(client.more, 0, "no RequestMoreBrowseResults is sent for the replaced results")
				AssertEq(#client.sent, sent + 1, "the list's own query is sent once after the hold ends")
				local both = Stock(950001, 60)
				both[61], both[62] = Entry(950101, 7, 1), Entry(950102, 5, 1)
				Answer(handlers, both, true)
				Frames()
				local rows = root:GetBrowseItems()
				AssertEq(#rows, 62, "no item is listed twice")
				local seen = {}
				for i = 1, #rows do
					AssertEq(seen[rows[i].id], nil, "item " .. tostring(rows[i].id) .. " is not duplicated")
					seen[rows[i].id] = true
				end
				for i = 1, 60 do
					AssertEq(rows[i].id, 950000 + i, "seen row " .. i .. " did not move")
				end
				AssertEq(rows[61].id .. "," .. rows[62].id, "950102,950101", "new rows follow the seen rows")
			end)
			Query.BrowseLedger = realLedger
			Gate.EndPurchaseHold("test")
			Agio.PriceFeed.ClearLive("test")
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Category of the open house: the answer of another query, or of the category before, is not listed", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			BI.Get()
			Pick(root)
			Pick(root, "b:2")
			Answer(handlers, { Entry(920001, 111, 1), Entry(920002, 222, 1) })
			Frames()
			AssertEq(IdsOf(root), "", "the late answer of the category before is ignored")
			AssertEq(root:IsListLoadingForTests(), true, "the list keeps waiting for its own")
			Answer(handlers, { Entry(930001, 40, 2) })
			Frames()
			AssertEq(IdsOf(root), "930001", "its own answer is listed")
		end)
	end)

	Test("Category of the open house: another order of the house asks again while pages are missing, not once it is whole", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			root:SetItemOrderForTests("name")
			local ok, err = pcall(function()
				Pick(root)
				local byName = client.sent[1].query.sorts[1].sortOrder
				AssertEq(byName, Api.SortOrderName(), "the house gives the pages by name")
				Answer(handlers, Stock(950001, 60), false)
				Frames()
				root:SetItemOrderForTests("price")
				AssertEq(#client.sent, 2, "by price the house is asked again")
				AssertEq(client.sent[2].query.sorts[1].sortOrder, Api.SortOrderPrice(), "in that order")
				AssertEq(root:IsListLoadingForTests(), true, "with loading rows")
				Answer(handlers, Stock(950001, 60), true)
				Frames()
				root:SetItemOrderForTests("name")
				AssertEq(#client.sent, 2, "a whole list is ordered in place")
				AssertEq(#root:GetBrowseItems(), 60, "with all its rows")
			end)
			root:SetItemOrderForTests("")
			if not ok then error(err, 0) end
		end)
	end)

	Test("Category of the open house: a tab change keeps the rows and their pages; closing the house drops them", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			Pick(root)
			Answer(handlers, Stock(950001, 60), false)
			Frames()
			root:CancelParkedQuery("tab_changed")
			AssertEq(#root:GetBrowseItems(), 60, "the rows stay")
			AssertEq(root:IsCategoryListedForTests("b:7"), true, "and the list goes on")
			Agio.Events.Emit("AH_CLOSED")
			AssertEq(#root:GetBrowseItems(), 0, "a closed house has nothing for sale")
			AssertEq(root:IsCategoryListedForTests("b:7"), false, "the next opening asks again")
		end)
	end)

	Test("Text search of the open house: the house's items, then the known ones nobody sells, with their last price", function()
		InWindow(function()
			NAMES[920005] = { "Alfa menor", 7, 5 }
			keysNow = { "i:920001", "i:920002", "i:920005" }
			PRICES = { ["i:920005"] = 77 }
			local ok, err = pcall(function()
				local root, handlers = BuildBuy()
				root:SearchText("alfa")
				AssertEq(root:IsListLoadingForTests(), true, "loading rows while it searches")
				Answer(handlers, { Entry(920001, 900, 3) })
				Frames()
				AssertEq(IdsOf(root), "920001,920005", "the item without a quote comes after the ones for sale")
				AssertEq(RowOf(root, 920005).minPrice, 77, "with its last known price")
				AssertEq(RowOf(root, 920001).minPrice, 900, "and the one for sale keeps the house's")
				root:SearchText("nada")
				Answer(handlers, {})
				Frames()
				AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_search_none"), "nothing with that name")
			end)
			NAMES[920005] = nil
			if not ok then error(err, 0) end
		end)
	end)

	Test("Categories: the first opening of the session has none picked and asks for one; the last one stays for the session", function()
		InWindow(function()
			Agio.UI.BuyView.KeepCategoryForTests(nil)
			local root = BuildBuy()
			BI.Get()
			root:Refresh()
			AssertEq(IdsOf(root), "", "nothing is listed")
			AssertEq(root:BrowseLoadStateForTests().empty, Agio.Strings.T("ahnav", "empty_pick_category"), "the list asks for a category")
			AssertEq(#client.sent, 0, "and no query goes out")
			AssertEq(root:IsListLoadingForTests(), false, "no loading rows")
			root:PickCategoryForTests("b:7")
			AssertEq(Agio.Config.GetLayout("ah").buyCategoryId, nil, "the category is not saved for the next session")
			root:ApplyBrowseMode(true)
			AssertEq(IdsOf(root), "920001,920002,920003", "the category picked last is listed again in the same session")
			Agio.UI.BuyView.KeepCategoryForTests(nil)
		end)
	end)

	Test("Categories: a click on the category on screen reads nothing again; another one, a text or a lost query does", function()
		InWindow(function()
			local root, handlers = BuildBuy()
			BI.Get()
			AssertEq(root:IsCategoryListedForTests("b:7"), false, "nothing is listed yet")
			root:PickCategoryForTests("b:7")
			AssertEq(root:IsCategoryListedForTests("b:7"), true, "its answer is on its way: a second click waits for it")
			AssertEq(root:IsCategoryListedForTests("b:2"), false, "another category is read")
			Answer(handlers, { Entry(920001, 100, 3) })
			RunAfters()
			AssertEq(root:IsCategoryListedForTests("b:7"), true, "and once listed it is not read again")
			root:PickCategoryForTests("b:2")
			AssertEq(root:IsCategoryListedForTests("b:7"), false, "after another category it is read again")
			Agio.Events.Emit("AH_CLOSED")
			AssertEq(root:IsCategoryListedForTests("b:2"), false, "a query that lost its answer can be asked again")
		end)
	end)

	-- Issue #154: the normal Buy list of a category follows the index it reads. A category picked while the index knew less (or
	-- nothing) lists what a scan gives later, with no query; the rows, the selection and the list's place stay as they are.
	-- ---------------------------------------------------------------------------
		-- The category tree of the browse mode (issue #266): the client's tree while a house is open, kept for the browse mode
		-- (AgioDB.ahCategoryCopy); the live tree of the session, then the copy of the same language, then the index's tree.
		-- Synthetic categories only; the client's language and build are set by the test and put back at its end.
		-- ---------------------------------------------------------------------------
		local function Tree()
			return {
				{ id = "1", name = "Armas", filters = { { classID = 7 } }, subCategories = {
					{ id = "1:1", name = "Espadas", filters = { { classID = 7, subClassID = 5 } }, subCategories = {} },
					{ id = "1:2", name = "Hachas", filters = { { classID = 7, subClassID = 6 } }, subCategories = {} },
				} },
				{ id = "2", name = "Consumibles", filters = { { classID = 2 } }, subCategories = {} },
				{ id = "3", name = "Sin objetos", filters = {}, implicitFilter = 4, subCategories = {} },
			}
		end
		local TREE_TEXT = "1 Armas, 1:1 Espadas, 1:2 Hachas, 2 Consumibles, 3 Sin objetos"

		-- The rows of a category list as "id name, ..." (the order is part of what the tests check).
		local function TreeText(rows)
			local out = {}
			for i = 1, #rows do
				out[#out + 1] = rows[i].id .. " " .. rows[i].name
			end
			return table.concat(out, ", ")
		end

		-- True when a value holds plain data only (no function, no frame): what the saved copy must be.
		local function PlainOnly(v)
			local t = type(v)
			if t == "function" or t == "userdata" or t == "thread" then
				return false
			end
			if t == "table" then
				for k, x in pairs(v) do
					if not PlainOnly(k) or not PlainOnly(x) then
						return false
					end
				end
			end
			return true
		end

		-- Runs fn in a window session with the client's language (esES) and build (1.2.3.1) and the saved copy `opts.copy`;
		-- all of them are put back after it, also when fn fails.
		local function InTreeSession(opts, fn)
			local savedCopy = Agio.db.ahCategoryCopy
			local savedLocale, savedBuild = _G.GetLocale, Agio.ItemCatalog.ClientBuild
			_G.GetLocale = function() return "esES" end
			Agio.ItemCatalog.ClientBuild = function() return "1.2.3.1" end
			Agio.db.ahCategoryCopy = opts.copy
			local ok, err = pcall(function()
				InWindow(fn)
			end)
			Agio.db.ahCategoryCopy = savedCopy
			_G.GetLocale = savedLocale
			Agio.ItemCatalog.ClientBuild = savedBuild
			if not ok then
				error(err, 0)
			end
		end

		Test("Category tree: the browse mode lists the client's tree with the same ids, names and order as the house does", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				local root = BuildBuy()
				local house = TreeText(root:CategoryRowsForTests())
				AssertEq(house, TREE_TEXT, "the house shows the client's tree, in its order")
				root:ApplyBrowseMode(true)
				AssertEq(TreeText(root:CategoryRowsForTests()), house, "the browse mode live tree is the same tree")
			end)
		end)

		Test("Category tree: the kept copy serves the browse mode when no house is open, with the same rows as the house", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				local root = BuildBuy()
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the house shows the client's tree")
				local copy = Agio.db.ahCategoryCopy
				AssertTrue(type(copy) == "table" and copy.locale == "esES" and copy.build == "1.2.3.1",
					"the house kept its tree, tagged with the client's language and build")
				Query.GetCategories = function() return {} end
				root:ApplyBrowseMode(true)
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the browse mode reads the kept copy, the same rows")
				Query.GetCategories = function() return Tree() end
				root:ApplyBrowseMode(false)
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the house lists the same rows again")
			end)
		end)

		Test("Category tree: the choice order is the live tree, the copy of this build, the copy of another build, then the index", function()
			local index = function() return { { id = "b:7", name = "Indice", filters = {}, subCategories = {} } } end
			local older = { locale = "esES", build = "1.2.2.1", tree = BI.CopyCategoryTree(Tree()) }
			InTreeSession({ copy = { locale = "esES", build = "1.2.3.1", tree = BI.CopyCategoryTree(Tree()) } }, function()
				local _, s1 = BI.PickCategoryTree(Tree(), "esES", "1.2.3.1", index)
				AssertEq(s1, "live", "a live tree of this session wins")
				local _, s2 = BI.PickCategoryTree({}, "esES", "1.2.3.1", index)
				AssertEq(s2, "kept", "then the copy of this build")
				Agio.db.ahCategoryCopy = older
				local _, s3 = BI.PickCategoryTree({}, "esES", "1.2.3.1", index)
				AssertEq(s3, "kept_build", "then the copy of another build of the same language")
				Agio.db.ahCategoryCopy = nil
				local tree, s4 = BI.PickCategoryTree({}, "esES", "1.2.3.1", index)
				AssertEq(s4, "index", "the index's tree is the fallback before the first visit")
				AssertEq(tree[1].id, "b:7", "and it is the index's own tree")
			end)
		end)

		Test("Category tree: a copy of another build is shown in browse mode; a copy of another language is not", function()
			InTreeSession({ copy = { locale = "esES", build = "1.2.2.1", tree = BI.CopyCategoryTree(Tree()) } }, function()
				Query.GetCategories = function() return {} end
				local root = BuildBuy()
				root:ApplyBrowseMode(true)
				AssertEq(TreeText(root:CategoryRowsForTests()), TREE_TEXT, "the copy of another build is better than the index")
				Agio.db.ahCategoryCopy = { locale = "frFR", build = "1.2.3.1", tree = BI.CopyCategoryTree(Tree()) }
				root:ApplyBrowseMode(false)
				root:ApplyBrowseMode(true)
				AssertTrue(TreeText(root:CategoryRowsForTests()) ~= TREE_TEXT, "a copy of another language is not used: the index's tree shows instead")
			end)
		end)

		Test("Category tree: with no copy and no live tree the browse mode shows the index's tree", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return {} end
				local root = BuildBuy()
				root:ApplyBrowseMode(true)
				AssertTrue(TreeText(root:CategoryRowsForTests()) ~= TREE_TEXT, "the fallback before the first visit: the index's tree, not the client's")
			end)
		end)

		Test("Category tree: a damaged copy is ignored and logged once", function()
			InTreeSession({ copy = { locale = "esES", build = "1.2.3.1", tree = "junk" } }, function()
				BI.ResetForTests()
				local _, s1 = BI.PickCategoryTree({}, "esES", "1.2.3.1", function() return {} end)
				local _, s2 = BI.PickCategoryTree({}, "esES", "1.2.3.1", function() return {} end)
				AssertEq(s1, "index", "a damaged copy is not used")
				AssertEq(s2, "index", "and it is not used again")
				AssertEq(#Events("browse.categories.damaged"), 1, "the damage is logged once")
			end)
		end)

		Test("Category tree: the kept copy is written only when the tree changed, and holds plain data only", function()
			InTreeSession({}, function()
				local writes = 0
				local realSet = Agio.Config.SetCategoryCopy
				Agio.Config.SetCategoryCopy = function(copy)
					writes = writes + 1
					realSet(copy)
				end
				local ok, err = pcall(function()
					AssertEq(BI.KeepCategoryTree(Tree(), "esES", "1.2.3.1"), true, "the first tree is kept")
					AssertEq(BI.KeepCategoryTree(Tree(), "esES", "1.2.3.1"), false, "the same tree is not written again")
					local changed = Tree()
					changed[#changed + 1] = { id = "4", name = "Nuevo", filters = { { classID = 4 } }, subCategories = {} }
					AssertEq(BI.KeepCategoryTree(changed, "esES", "1.2.3.1"), true, "a changed tree is kept")
					AssertEq(writes, 2, "two writes in all")
					AssertEq(Agio.db.ahCategoryCopy.tree[4].name, "Nuevo", "the copy holds the changed tree")
					AssertEq(PlainOnly(Agio.db.ahCategoryCopy), true, "the copy holds no function and no frame")
				end)
				Agio.Config.SetCategoryCopy = realSet
				if not ok then
					error(err, 0)
				end
			end)
		end)

		Test("Category tree: the count of a parent is not the count of its first subcategory (the cache keeps every filter)", function()
			InTreeSession({}, function()
				-- Direct count over the fixture: an item counts once in a node when any of its filters matches it.
				local function Direct(filters)
					local n = 0
					for _, key in ipairs(KEYS_ALL) do
						local id = tonumber(key:match("(%d+)$"))
						local item = NAMES[id]
						if item then
							for _, f in ipairs(filters) do
								if f.classID == item[2] and (f.subClassID == nil or f.subClassID == item[3]) then
									n = n + 1
									break
								end
							end
						end
					end
					return n
				end
				local parentFilters = { { classID = 7, subClassID = 5 }, { classID = 2 } }
				local subFilters = { { classID = 7, subClassID = 5 } }
				Query.GetCategories = function()
					return { { id = "5", name = "Mixto", filters = parentFilters, subCategories = {
						{ id = "5:1", name = "Solo cinco", filters = subFilters, subCategories = {} },
					} } }
				end
				BI.Get()
				local root = BuildBuy()
				AssertEq(root:CategoryRowsForTests()[1].count, nil, "with the house open the tree shows no number")
				root:ApplyBrowseMode(true)
				root:CategoryRowsForTests()
				RunAfters()
				local rows = root:CategoryRowsForTests()
				AssertEq(rows[1].count, Direct(parentFilters), "the parent counts every item of its filters, once each")
				AssertEq(rows[2].count, Direct(subFilters), "the subcategory keeps its own count, not the parent's")
				AssertTrue(rows[1].count ~= rows[2].count, "the fixture tells the two apart")
			end)
		end)

		Test("Category tree: a category with only an implicit filter counts nothing and lists nothing offline", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				local root = BuildBuy()
				BI.Get()
				root:ApplyBrowseMode(true)
				root:CategoryRowsForTests()
				RunAfters()
				local found = nil
				for _, row in ipairs(root:CategoryRowsForTests()) do
					if row.id == "3" then
						found = row
					end
				end
				AssertTrue(found ~= nil, "the client's category is in the tree")
				AssertEq(found.count, 0, "its rule is only an implicit filter the offline index cannot apply: nothing is counted")
				root:PickCategoryForTests("3")
				AssertEq(IdsOf(root), "", "and nothing is listed offline (no wrong items)")
			end)
		end)

		Test("Category tree: a stored selection that the shown tree does not have selects nothing, without an error", function()
			InTreeSession({}, function()
				Query.GetCategories = function() return Tree() end
				Agio.UI.BuyView.KeepCategoryForTests("b:7")
				local root = BuildBuy()
				root:ApplyBrowseMode(true)
				AssertEq(IdsOf(root), "", "b:7 is not in the client's tree: nothing is selected or listed, and no error is raised")
				Agio.UI.BuyView.KeepCategoryForTests(nil)
			end)
		end)

end
