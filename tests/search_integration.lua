-- Integration tests for wide and strict search across modules (#251, #255).
-- Loaded at the end of tests/run.lua after every module exists: no guards, no early returns.
return function(Test, AssertEq, AssertTrue, orderSeeds)
	local Finder = assert(Agio.UI.ItemFinder, "ItemFinder must be loaded")
	local BrowseIndex = assert(Agio.MODULES.BrowseIndex, "BrowseIndex must be loaded")
	local Catalog = assert(Agio.ItemCatalog, "ItemCatalog must be loaded")
	local Api = assert(Agio.AuctionApi, "AuctionApi must be loaded")
	local Alts = assert(Agio.MODULES.MailAlts, "MailAlts must be loaded")

	-- Issue #251 table (now including comma separator row "runa, lino").
	local ISSUE_CASES = {
		{ query = "LINGOTE", item = "Lingote de cobre" },
		{ query = "pocion", item = "Poción de sanación" },
		{ query = "runi; lino", item = "Paño de lino" },
		{ query = "runa, lino", item = "Paño de lino" },
		{ query = "lingote cobre", item = "Lingote de cobre" },
		{ query = "cobre lingote", item = "Lingote de cobre" },
		{ query = "bar copper", item = "Copper Bar" },
		{ query = "ling cob", item = "Lingote de cobre" },
		{ query = "lingote  cobre", item = "Lingote de cobre" },
		{ query = "lingotes de cobre", item = "Lingote de cobre" },
		{ query = "aceite zahori", item = "Aceite de zahorí" },
		{ query = "wizards oil", item = "Wizard's Oil" },
		{ query = "lingoe de cobre", item = "Lingote de cobre" },
		{ query = "coper bar", item = "Copper Bar" },
		{ query = "медный", item = "Медный слиток" },
	}

	Test("Search integration: ItemFinder, BrowseIndex and ItemCatalog match the issue #251 table", function()
		for i = 1, #ISSUE_CASES do
			local c = ISSUE_CASES[i]
			local id = 990000 + i
			local rankHits = Finder.Rank(c.query, { { id = id, name = c.item, units = 1 } })
			AssertEq(#rankHits, 1, string.format("ItemFinder.Rank failed: %q -> %q", c.query, c.item))

			local browseHits = nil
			BrowseIndex.StartNameSearch({ entries = { { id = id, name = c.item } } }, c.query, function(hits)
				browseHits = hits
			end, 10)
			AssertTrue(browseHits ~= nil and #browseHits == 1, string.format("BrowseIndex.StartNameSearch failed: %q -> %q", c.query, c.item))

			local isTypo = (c.query == "lingoe de cobre" or c.query == "coper bar")
			local catHits = Catalog.SearchSellable(c.query, {
				limit = 10,
				isKnown = function() return true end,
				extra = { { id = id, name = c.item } },
			})
			if isTypo then
				AssertEq(#catHits, 0, string.format("ItemCatalog.SearchSellable skips fuzzy for frame budget: %q", c.query))
			else
				AssertTrue(#catHits >= 1, string.format("ItemCatalog.SearchSellable failed: %q -> %q", c.query, c.item))
			end
		end
	end)

	Test("Search integration: SearchNames and AuctionApi.ResolveItemID stay strict", function()
		Catalog.StoreForTests(991001, { name = "Lingote de cobre", quality = 1, icon = 134400 })
		Catalog.BuildIndex()
		AssertEq(Catalog.IsIndexReady(), true, "ItemCatalog index must be ready")
		AssertEq(#Catalog.SearchNames("lingote de cobre", 5), 1, "SearchNames finds exact continuous substring")
		AssertEq(#Catalog.SearchNames("cobre lingote", 5), 0, "SearchNames does not reorder words")
		AssertEq(#Catalog.SearchNames("lingoe de cobre", 5), 0, "SearchNames does not apply fuzzy correction")
		AssertEq(Api.ResolveItemID("lingote de cobre"), 991001, "ResolveItemID resolves exact strict match")
		AssertEq(Api.ResolveItemID("cobre lingote"), nil, "ResolveItemID rejects reordered wide query")
		AssertEq(Api.ResolveItemID("lingoe de cobre"), nil, "ResolveItemID rejects fuzzy wide query")
	end)

	Test("Search integration: ItemFinder incremental narrowing matches fresh search letter by letter", function()
		local items = {
			{ id = 992001, name = "Axe Delirium", units = 1 },
			{ id = 992002, name = "Xarope Especial", units = 1 },
			{ id = 992003, name = "Barra de cobre", units = 1 },
			{ id = 992004, name = "Lingote de oro", units = 1 },
		}
		local owned = {}
		for i = 1, #items do
			owned[items[i].id] = 1
			Catalog.StoreForTests(items[i].id, { name = items[i].name, quality = 1, icon = 134400 })
		end
		Finder.SetOwnedForTests(owned)
		local function IdList(list)
			local out = {}
			for i = 1, #list do
				out[#out + 1] = tostring(list[i].id)
			end
			table.sort(out)
			return table.concat(out, ",")
		end
		local sequences = {
			{ "x", "x ", "x d", "x de" },
			{ "d", "de", "de ", "de c", "de co", "de cob" },
			{ "l", "li", "lin", "ling", "lingo", "lingot", "lingote" },
		}
		for s = 1, #sequences do
			local seq = sequences[s]
			-- Reset previous narrowing state between sequences.
			Finder.SearchForTests("zzzzqqqqxx")
			for k = 1, #seq do
				local q = seq[k]
				local got = Finder.SearchForTests(q)
				local fresh = Finder.Rank(q, items)
				AssertEq(IdList(got), IdList(fresh), string.format("incremental %q matches fresh search", q))
			end
		end
		Finder.SetOwnedForTests({})
	end)

	Test("Search integration: MailAlts.AddChoices finds typo match through FilterWide", function()
		local choices = Alts.AddChoices("Miner", "lingoe cobre", {
			rules = {},
			bag = { { itemID = 2840, name = "Lingote de cobre" } },
		})
		local found = false
		for i = 1, #choices do
			if choices[i].kind == "item" and choices[i].v == 2840 then
				found = true
			end
		end
		AssertTrue(found, "MailAlts.AddChoices finds typo match through FilterWide")
	end)

	Test("Search integration: MailAlts.AddChoices omits text rule when strict match finds nothing in bags (#251)", function()
		local choices = Alts.AddChoices("Miner", "cobre lingote", {
			rules = {},
			bag = { { itemID = 2840, name = "Lingote de cobre" } },
		})
		local hasItem, hasText = false, false
		for i = 1, #choices do
			if choices[i].kind == "item" and choices[i].v == 2840 then
				hasItem = true
			elseif choices[i].kind == "text" then
				hasText = true
			end
		end
		AssertTrue(hasItem, "wide match still offers the bag item")
		AssertEq(hasText, false, "text rule is not offered when strict match finds nothing in bags")
	end)

	Test("Search integration: MailAlts.AddChoices offers text rule when bags have no wide match (A5)", function()
		local choices = Alts.AddChoices("Miner", "lino", {
			rules = {},
			bag = {},
		})
		local hasText = false
		for i = 1, #choices do
			if choices[i].kind == "text" and choices[i].v == "lino" then
				hasText = true
			end
		end
		AssertEq(hasText, true, "text rule is offered with empty bags")
	end)

	Test("Search integration: MailAlts.AddChoices offers the text rule when the bags hold only a similar word (R4)", function()
		local function HasText(query, name)
			local choices = Alts.AddChoices("Miner", query, { rules = {}, bag = { { itemID = 2840, name = name } } })
			for i = 1, #choices do
				if choices[i].kind == "text" and choices[i].v == query then
					return true
				end
			end
			return false
		end
		AssertEq(HasText("cobre", "Cofre de roble"), true, "a chest found through a typing correction does not hide the rule")
		AssertEq(HasText("cuero", "Cuerno roto"), true, "nor does a horn")
		AssertEq(HasText("cobre", "Lingote de cobre"), true, "an item with the text keeps the rule")
		AssertEq(HasText("cobre lingote", "Lingote de cobre"), false, "the same words in another order hide it")
	end)

	Test("Search integration: MailAlts.TargetOf keeps saved text rules strict", function()
		local rules = {
			{ kind = "text", v = "lingote de cobre", alt = "Miner" },
			{ kind = "text", v = "cobre lingote", alt = "WrongAlt" },
		}
		local hit = Alts.TargetOf({ itemID = 2840, name = "Lingote de cobre" }, rules, "MarketAlt")
		local alt = type(hit) == "table" and hit.alt or hit
		AssertEq(alt, "Miner", "saved text rule routes strictly")
		local miss = Alts.TargetOf({ itemID = 2840, name = "Lingote de cobre" }, {
			{ kind = "text", v = "cobre lingote", alt = "WrongAlt" },
		}, "MarketAlt")
		local missAlt = type(miss) == "table" and miss.alt or miss
		AssertEq(missAlt, "MarketAlt", "reordered text rule does not match and falls back to market alt")
		local commaMiss = Alts.TargetOf({ itemID = 2589, name = "Paño de lino" }, {
			{ kind = "text", v = "runa, lino", alt = "WrongAlt" },
		}, "MarketAlt")
		local commaAlt = type(commaMiss) == "table" and commaMiss.alt or commaMiss
		AssertEq(commaAlt, "MarketAlt", "comma in saved text rule is NOT a separator")
	end)

	Test("Search integration: full item name with comma ranks first and comma resets narrowing", function()
		local full = "Thunderfury, Blessed Blade of the Windseeker"
		local items = {
			{ id = 996001, name = "Blessed Blade of the Windseeker", units = 1 },
			{ id = 996002, name = "Thunderfury Replica", units = 1 },
			{ id = 996003, name = full, units = 1 },
		}
		local ranked = Finder.Rank(full, items)
		AssertEq(#ranked, 3, "full name and both halves match")
		AssertEq(ranked[1].id, 996003, "ItemFinder.Rank puts full comma name first")

		local catHits = Catalog.SearchSellable(full, {
			limit = 10,
			isKnown = function() return true end,
			extra = items,
		})
		AssertEq(catHits[1].id, 996003, "ItemCatalog.SearchSellable puts full comma name first")

		Catalog.StoreForTests(996010, { name = "Paño de lino", quality = 1, icon = 134400 })
		Catalog.StoreForTests(996011, { name = "Barra de cobre", quality = 1, icon = 134400 })
		Finder.SetOwnedForTests({ [996010] = 1, [996011] = 1 })
		AssertEq(#Finder.SearchForTests("lino"), 1, "first query matches lino only")
		AssertEq(#Finder.SearchForTests("lino, cobre"), 2, "adding comma widens search instead of narrowing")
		Finder.SetOwnedForTests({})
	end)

	Test("Search integration: ItemFinder skips typing correction above MAX_FUZZY_POOL in Rank and SearchForTests", function()
		local limit = Finder.MAX_FUZZY_POOL
		local entries = { { id = 995001, name = "Lingote de cobre", units = 1 } }
		Catalog.StoreForTests(995001, { name = "Lingote de cobre", quality = 1, icon = 134400 })
		AssertEq(#Finder.Rank("lingoe cobre", entries), 1, "Rank runs fuzzy when pool <= MAX_FUZZY_POOL")

		local owned = { [995001] = 1 }
		Finder.SetOwnedForTests(owned)
		AssertEq(#Finder.SearchForTests("lingoe cobre"), 1, "SearchForTests runs fuzzy when pool <= MAX_FUZZY_POOL")

		for i = 2, limit + 1 do
			local id = 995000 + i
			local name = "Item " .. i
			entries[i] = { id = id, name = name, units = 1 }
			owned[id] = 1
			Catalog.StoreForTests(id, { name = name, quality = 1, icon = 134400 })
		end
		AssertEq(#Finder.Rank("lingoe cobre", entries), 0, "Rank skips fuzzy when pool > MAX_FUZZY_POOL")
		AssertEq(#Finder.Rank("cobre lingote", entries), 1, "Rank keeps normal wide match above MAX_FUZZY_POOL")

		Finder.SetOwnedForTests(owned)
		AssertEq(#Finder.SearchForTests("lingoe cobre"), 0, "SearchForTests skips fuzzy when pool > MAX_FUZZY_POOL")
		AssertEq(#Finder.SearchForTests("cobre lingote"), 1, "SearchForTests keeps normal wide match above MAX_FUZZY_POOL")
		Finder.SetOwnedForTests({})
	end)

	-- The queries an earlier test left without an answer get none any more: each test starts with no open question.
	local function CloseOpenBrowses(Query)
		local open = Query.OpenBrowses and Query.OpenBrowses() or {}
		while #open > 0 do
			Query.CloseBrowse(open[1])
		end
	end

	local function WithMultiSearchHarness(fn)
		local AH = assert(Agio.AH, "Agio.AH must be loaded")
		local Api = assert(AH.Api, "Agio.AH.Api must be loaded")
		local Query = assert(AH.Query, "Agio.AH.Query must be loaded")
		local Gate = assert(AH.Gate, "Agio.AH.Gate must be loaded")
		local AHFrame = assert(Agio.UI.AHFrame, "Agio.UI.AHFrame must be loaded")
		local f = AHFrame.BuildForTests()
		local buy = f and f._viewOf and f._viewOf("buy")
		assert(buy, "BuyView must be available")

		local savedBrowseMode = AH.IsBrowse()
		local savedKeys = Agio.PriceEngine.GetKnownItemKeys
		local savedRead = BrowseIndex.ReadKnown
		local savedRef = Agio.PriceEngine.GetReference
		local savedQueryBrowse = Query.Browse
		local savedSearchKeys = Api.SearchForItemKeys
		local savedGetBrowse = Api.GetBrowseResults
		local savedHasFull = Api.HasFullBrowseResults
		local savedReqMore = Api.RequestMoreBrowseResults
		local savedApiHas = Api.Has
		local savedTimer = _G.C_Timer
		local savedGetTime = _G.GetTime
		local clockBase = savedGetTime and savedGetTime() or 0
		local savedCanSend = Gate.CanSend
		local savedGetOpenHouse = AH.GetOpenHouse
		local savedGetOpenHouseKey = AH.GetOpenHouseKey
		local savedIsAvail = Api.IsAvailable
		local savedItemInfo = _G.C_Item

		-- Build 120 matching items (60 "lino" + 60 "cobre") + 1 full comma item name.
		local items = {}
		local keys = {}
		for i = 1, 60 do
			local id = 997000 + i
			items[id] = { name = "Lino prueba " .. i, classID = 7, subClassID = 5 }
			keys[#keys + 1] = "i:" .. id
		end
		for i = 1, 60 do
			local id = 997100 + i
			items[id] = { name = "Cobre prueba " .. i, classID = 7, subClassID = 7 }
			keys[#keys + 1] = "i:" .. id
		end
		for i = 1, 60 do
			local id = 997200 + i
			items[id] = { name = "Seda prueba " .. i, classID = 7, subClassID = 5 }
			keys[#keys + 1] = "i:" .. id
		end
		local tfId = 997999
		local tfName = "Thunderfury, Blessed Blade of the Windseeker"
		items[tfId] = { name = tfName, classID = 2, subClassID = 7 }
		keys[#keys + 1] = "i:" .. tfId

		local env = {
			AH = AH, Api = Api, Query = Query, Gate = Gate, buy = buy,
			tfId = tfId, tfName = tfName,
			savedQueryBrowse = savedQueryBrowse, savedApiHas = savedApiHas,
			clientResults = {}, clientFull = true,
			batchCalls = {}, browseCalls = {},
			moreHandler = nil, batchHandler = nil,
			gateTurns = 0, moreCalls = 0,
		}
		local queue = {}
		local function MakeRow(id)
			return {
				itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0 },
				minPrice = 1000 + (id % 100),
				totalQuantity = 5,
			}
		end
		env.MakeRow = MakeRow

		local savedCreateFrame = _G.CreateFrame
		local savedIsShown = rawget(buy, "IsShown")
		local ROW_READS = { GetWidth = 200, GetHeight = 200, GetStringWidth = 200, GetFrameLevel = 1, GetScale = 1, GetEffectiveScale = 1, GetAlpha = 1 }
		local function NewRow()
			local row = { _shown = true }
			return setmetatable(row, { __index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then return nil end
				if k:match("^Create") then return function() return NewRow() end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
				return function() return ROW_READS[k] end
			end })
		end

		local now, order = 0, 0
		local function After(seconds, cb)
			order = order + 1
			queue[#queue + 1] = { at = now + (seconds or 0), order = order, fn = cb }
		end
		env.EmitBrowseUpdated = function()
			After(0.3, function()
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			end)
		end
		env.RunTimers = function(limit)
			local guard = 0
			while #queue > 0 and guard < 5000 do
				guard = guard + 1
				local first = 1
				for i = 2, #queue do
					local a, b = queue[i], queue[first]
					if a.at < b.at or (a.at == b.at and a.order < b.order) then
						first = i
					end
				end
				if limit and queue[first].at > limit then
					break
				end
				local timer = table.remove(queue, first)
				now = math.max(now, timer.at)
				timer.fn()
			end
		end
		env.Now = function() return now end
		env.After = After
		env.items = items
		env.DrainTimers = function()
			env.RunTimers()
			for _ = 1, 20 do
				local before = #env.batchCalls + env.moreCalls
				buy:BrowseLoadStateForTests().wheel(nil, -1000)
				env.RunTimers()
				if #env.batchCalls + env.moreCalls == before then
					break
				end
			end
		end
		env.CountByKind = function()
			local live, unsold = 0, 0
			local list = buy:GetBrowseItems() or {}
			for i = 1, #list do
				if list[i].listPage == "known" then
					unsold = unsold + 1
				else
					live = live + 1
				end
			end
			return live, unsold
		end

		local ok, err = pcall(function()
			AH.SetBrowse(false)
			buy:ApplyBrowseMode(false)
			buy:SelectModeForTests("categories")
			AH.GetOpenHouse = function() return "alliance" end
			AH.GetOpenHouseKey = function() return "alliance" end
			Api.IsAvailable = function() return true end
			Api.Has = function(name)
				if name == "SearchForItemKeys" or name == "GetBrowseResults" or name == "HasFullBrowseResults" or name == "RequestMoreBrowseResults" then
					return true
				end
				return savedApiHas(name)
			end
			Gate.CanSend = function()
				env.gateTurns = env.gateTurns + 1
				return true
			end
			Agio.PriceEngine.GetKnownItemKeys = function() return keys end
			Agio.PriceEngine.GetReference = function() return 500, 0, "typical" end
			BrowseIndex.ReadKnown = function(id)
				local it = items[id]
				if not it then return nil end
				return it.name, it.classID, it.subClassID
			end
			_G.C_Item = {
				GetItemInfo = function(id)
					local it = items[id]
					if not it then return nil end
					return it.name, nil, 1, 1, 1, "Trade", "Cloth", 20, "", 134400
				end,
				GetItemNameByID = function(id)
					local it = items[id]
					return it and it.name or nil
				end,
				GetItemIconByID = function() return 134400 end,
				GetItemClassInfo = function(c) return "Class " .. tostring(c) end,
				GetItemSubClassInfo = function(c, s) return "Sub " .. c .. "." .. s end,
			}
			_G.C_Timer = { After = After }
			CloseOpenBrowses(Query)
			_G.GetTime = function() return clockBase + now end
			_G.CreateFrame = NewRow
			rawset(buy, "IsShown", function() return true end)
			Api.GetBrowseResults = function() return env.clientResults end
			Api.HasFullBrowseResults = function() return env.clientFull end
			Api.SearchForItemKeys = function(itemKeys)
				env.batchCalls[#env.batchCalls + 1] = itemKeys
				env.clientResults = {}
				env.clientFull = true
				if env.batchHandler then
					env.batchHandler(#env.batchCalls, itemKeys)
				end
				return true
			end
			Api.RequestMoreBrowseResults = function()
				env.moreCalls = env.moreCalls + 1
				if env.moreHandler then
					env.moreHandler()
				end
				return true
			end
			Query.Browse = function(text)
				env.browseCalls[#env.browseCalls + 1] = text
				return true
			end

			BrowseIndex.Invalidate("test_258")
			BrowseIndex.Get()
			env.DrainTimers()
			assert(BrowseIndex.Peek() ~= nil, "BrowseIndex must be ready")
			fn(env)
		end)

		AH.SetBrowse(savedBrowseMode)
		buy:ApplyBrowseMode(savedBrowseMode)
		Agio.PriceEngine.GetKnownItemKeys = savedKeys
		Agio.PriceEngine.GetReference = savedRef
		BrowseIndex.ReadKnown = savedRead
		Query.Browse = savedQueryBrowse
		Api.SearchForItemKeys = savedSearchKeys
		Api.GetBrowseResults = savedGetBrowse
		Api.HasFullBrowseResults = savedHasFull
		Api.RequestMoreBrowseResults = savedReqMore
		Api.Has = savedApiHas
		_G.C_Timer = savedTimer
		_G.GetTime = savedGetTime
		_G.CreateFrame = savedCreateFrame
		rawset(buy, "IsShown", savedIsShown)
		Gate.CanSend = savedCanSend
		AH.GetOpenHouse = savedGetOpenHouse
		AH.GetOpenHouseKey = savedGetOpenHouseKey
		Api.IsAvailable = savedIsAvail
		_G.C_Item = savedItemInfo
		BrowseIndex.Invalidate("test_258_done")
		if not ok then
			error(err, 0)
		end
	end

	Test("Search integration #258 (finding 2): several searches matching nothing stop loading", function()
		WithMultiSearchHarness(function(env)
			env.batchCalls, env.browseCalls = {}, {}
			env.buy:SearchText("zzzqqq; wwwkkk")
			env.DrainTimers()
			AssertEq(env.buy:IsListLoadingForTests(), false, "finding 2: several searches matching nothing stop loading")
			local liveF2, unsoldF2 = env.CountByKind()
			AssertEq(liveF2 + unsoldF2, 0, "finding 2: list is empty")
		end)
	end)

	Test("Search integration #258 (finding 3): lost batch is retried including after an empty first batch", function()
		WithMultiSearchHarness(function(env)
			-- 3a: batch 2 lost once, retried, batches 2 and 3 listed.
			env.batchCalls, env.browseCalls, env.moreCalls = {}, {}, 0
			local batch2Dropped = false
			env.batchHandler = function(_, itemKeys)
				if not batch2Dropped and #env.batchCalls == 2 then
					batch2Dropped = true
					return
				end
				for i = 1, #itemKeys do
					env.clientResults[#env.clientResults + 1] = env.MakeRow(itemKeys[i].itemID)
				end
				env.clientFull = true
				env.EmitBrowseUpdated()
			end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			local liveF3a, unsoldF3a = env.CountByKind()
			AssertEq(liveF3a, 120, "finding 3a: retried batch 2 and batch 3 list all 120 live items")
			AssertEq(unsoldF3a, 0, "finding 3a: no item is listed as unsold")

			-- 3b: batch 1 empty (full), batch 2 lost once, retried automatically.
			env.batchCalls, env.browseCalls, env.moreCalls = {}, {}, 0
			local batch1EmptyDone = false
			local batch2EmptyDropped = false
			env.batchHandler = function(_, itemKeys)
				if not batch1EmptyDone then
					batch1EmptyDone = true
					env.clientFull = true
					env.EmitBrowseUpdated()
					return
				end
				if not batch2EmptyDropped and #env.batchCalls == 2 then
					batch2EmptyDropped = true
					return
				end
				for i = 1, #itemKeys do
					env.clientResults[#env.clientResults + 1] = env.MakeRow(itemKeys[i].itemID)
				end
				env.clientFull = true
				env.EmitBrowseUpdated()
			end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			local liveF3b, unsoldF3b = env.CountByKind()
			AssertEq(liveF3b, 70, "finding 3b: after empty batch 1 and lost batch 2, batches 2 and 3 list 70 live items")
			AssertEq(unsoldF3b, 50, "finding 3b: 50 items from empty batch 1 join as unsold")
		end)
	end)

	Test("Search integration #258 (A2): ambiguous answer with one unsold item still lists the 29 live items", function()
		WithMultiSearchHarness(function(env)
			local savedSendBrowse = env.Api.SendBrowseQuery
			env.Query.Browse = env.savedQueryBrowse
			env.Api.SendBrowseQuery = function() return true end
			env.Api.Has = function(name)
				if name == "SearchForItemKeys" or name == "GetBrowseResults" or name == "HasFullBrowseResults"
					or name == "RequestMoreBrowseResults" or name == "SendBrowseQuery" then
					return true
				end
				return env.savedApiHas(name)
			end
			env.batchCalls, env.browseCalls = {}, {}
			env.batchHandler = function() end
			env.buy:SearchText("lino prueba 1")
			env.RunTimers(env.Now() + 1)
			env.buy:SearchText("lino prueba 1; cobre prueba 1")
			env.RunTimers(env.Now() + 1)
			local b1 = env.batchCalls[#env.batchCalls]
			-- Real answer arrives with 29 live items (1 not for sale) while the first query is still unanswered.
			env.clientResults = {}
			for i = 1, #b1 - 1 do
				env.clientResults[#env.clientResults + 1] = env.MakeRow(b1[i].itemID)
			end
			env.clientFull = true
			env.EmitBrowseUpdated()
			env.DrainTimers()
			local live, unsold = env.CountByKind()
			AssertEq(live, #b1 - 1, "A2: 29 live items are listed even when 1 item is not for sale")
			AssertEq(unsold, 0, "A2: nothing is listed as unsold from an ambiguous answer")
			env.Api.SendBrowseQuery = savedSendBrowse
		end)
	end)

	Test("Search integration #258 (A3): lost batch with unsold items retries a bounded number of times and lists batch 3", function()
		WithMultiSearchHarness(function(env)
			env.batchCalls, env.browseCalls, env.moreCalls = {}, {}, 0
			local batch2Dropped = false
			env.batchHandler = function(_, itemKeys)
				if not batch2Dropped and #env.batchCalls == 2 then
					batch2Dropped = true
					return
				end
				-- Leave 2 items unsold in every answered batch.
				for i = 1, math.max(0, #itemKeys - 2) do
					env.clientResults[#env.clientResults + 1] = env.MakeRow(itemKeys[i].itemID)
				end
				env.clientFull = true
				env.EmitBrowseUpdated()
			end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			local live = env.CountByKind()
			AssertTrue(live > 100, "A3: batches 1, 2 (retried) and 3 all list their live items (got " .. live .. ")")
			AssertEq(#env.batchCalls, 4, "A3: exactly 4 batch requests (b1, b2 lost, b2 retry, b3)")
		end)
	end)

	Test("Search integration #258 (A4): empty first batch and unanswered second batch end loading cleanly", function()
		WithMultiSearchHarness(function(env)
			env.batchCalls, env.browseCalls, env.moreCalls = {}, {}, 0
			local batch1Done = false
			env.batchHandler = function()
				if not batch1Done then
					batch1Done = true
					env.clientFull = true
					env.EmitBrowseUpdated()
					return
				end
				-- Batch 2 never answers.
			end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			AssertEq(env.buy:IsListLoadingForTests(), false, "A4: loading ends after bounded retries")
		end)
	end)

	-- The real Query.Browse of the harness, so that the ledger knows the questions of the single searches too.
	local function UseRealBrowse(env, onSend)
		env.Query.Browse = env.savedQueryBrowse
		env.Api.SendBrowseQuery = function(query)
			if onSend then
				onSend(query)
			end
			return true
		end
		env.Api.Has = function(name)
			if name == "SearchForItemKeys" or name == "GetBrowseResults" or name == "HasFullBrowseResults"
				or name == "RequestMoreBrowseResults" or name == "SendBrowseQuery" then
				return true
			end
			return env.savedApiHas(name)
		end
	end

	-- Runs `fn` with the toasts and the log lines of the batches collected, and puts the client calls back.
	local function WithBatchProbe(fn)
		WithMultiSearchHarness(function(env)
			local realSend, realNotify, realLog = env.Api.SendBrowseQuery, Agio.Kit.Notify, Agio.Log
			local toasts, logs = {}, {}
			Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
			Agio.Log = function(level, mod, event, message, data, ...)
				if type(event) == "string" and event:match("^browse%.multi%.") then
					logs[#logs + 1] = { level = level, event = event:match("^browse%.multi%.(.*)$"), data = data }
				end
				return realLog(level, mod, event, message, data, ...)
			end
			local ok, err = pcall(fn, env, toasts, logs)
			env.Api.SendBrowseQuery, Agio.Kit.Notify, Agio.Log = realSend, realNotify, realLog
			if not ok then
				error(err, 0)
			end
		end)
	end

	-- The answer the client holds from now on (`full`: true by default), and its event (a new answer by default).
	local function Deliver(env, ids, full, event)
		env.clientResults = {}
		for i = 1, #ids do
			env.clientResults[i] = env.MakeRow(ids[i])
		end
		env.clientFull = full ~= false
		Agio.Events.FireWoWEventForTests(event or "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	end

	local function IdsOfKeys(itemKeys)
		local out = {}
		for i = 1, #itemKeys do
			out[i] = itemKeys[i].itemID
		end
		return out
	end

	-- "lino prueba 1" finds the items 1 and 10 to 19.
	local LINO_1 = { 997001, 997010, 997011, 997012, 997013, 997014, 997015, 997016, 997017, 997018, 997019 }

	Test("Search batches #258 (R1): a late answer of an earlier text does not end the wait of batch 1 of 3", function()
		for _, gap in ipairs({ 0, 0.02, 0.5, 3 }) do
			WithBatchProbe(function(env, toasts)
				UseRealBrowse(env)
				env.batchHandler = function() end
				env.buy:SearchText("lino prueba 1")
				env.RunTimers(env.Now() + 0.1)
				env.buy:SearchText("lino, cobre")
				env.RunTimers(env.Now() + 0.1)
				AssertEq(#env.batchCalls, 1, "R1: batch 1 is asked")
				Deliver(env, LINO_1)
				if gap > 0 then
					env.RunTimers(env.Now() + gap)
				end
				AssertEq(#env.batchCalls, 1, "R1: batch 2 is not asked before the answer of batch 1")
				env.batchHandler = function(_, itemKeys)
					env.After(0.1, function() Deliver(env, IdsOfKeys(itemKeys)) end)
				end
				Deliver(env, IdsOfKeys(env.batchCalls[1]))
				env.DrainTimers()
				local live, unsold = env.CountByKind()
				AssertEq(live, 120, "R1: every item for sale is listed, with " .. gap .. " s between the two answers")
				AssertEq(unsold, 0, "R1: nothing is listed as unsold")
				AssertEq(#toasts, 0, "R1: and nothing is missing")
			end)
		end
	end)

	Test("Search batches #258 (R2): two late answers, or one that comes twice, list no item for sale as unsold", function()
		local cases = {
			{ name = "two late answers", earlier = { "lino prueba 1", "lino prueba 2" }, text = "lino prueba 1; lino prueba 2; cobre prueba 1" },
			{ name = "the event comes twice", earlier = { "lino prueba 1" }, text = "lino prueba 1; cobre prueba 1", twice = true },
		}
		for _, case in ipairs(cases) do
			WithBatchProbe(function(env)
				UseRealBrowse(env)
				env.batchHandler = function() end
				for i = 1, #case.earlier do
					env.buy:SearchText(case.earlier[i])
					env.RunTimers(env.Now() + 0.1)
				end
				env.buy:SearchText(case.text)
				env.RunTimers(env.Now() + 0.1)
				local wanted = IdsOfKeys(env.batchCalls[1])
				local function NoneUnsold(when)
					local _, unsold = env.CountByKind()
					AssertEq(unsold, 0, "R2, " .. case.name .. ": nothing is unsold " .. when)
				end
				Deliver(env, LINO_1)
				env.RunTimers(env.Now() + 0.2)
				NoneUnsold("after the first late answer")
				if case.twice then
					Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				else
					local second = { 997002 }
					for i = 20, 29 do
						second[#second + 1] = 997000 + i
					end
					Deliver(env, second)
				end
				env.RunTimers(env.Now() + 0.2)
				NoneUnsold("after the second event")
				Deliver(env, wanted)
				env.DrainTimers()
				local live = env.CountByKind()
				AssertEq(live, #wanted, "R2, " .. case.name .. ": every item for sale is listed")
				NoneUnsold("at the end")
			end)
		end
	end)

	Test("Search batches #258 (R3): a retry the client refuses is not a try", function()
		for _, seconds in ipairs({ 1.2, 1.8, 12 }) do
			WithBatchProbe(function(env, toasts)
				local realCanSend, blockedUntil = env.Gate.CanSend, 0
				env.Gate.CanSend = function(kind)
					if env.Now() < blockedUntil then
						return false, Agio.Enums.PurchaseRefusal.THROTTLED
					end
					return realCanSend(kind)
				end
				local lost = false
				env.batchHandler = function(n, itemKeys)
					if n == 2 and not lost then
						lost = true
						-- The wait is 6 s and the rest 5 s: the client is throttled when the retry goes out.
						env.After(10.9, function() blockedUntil = env.Now() + seconds end)
						return
					end
					env.After(0.1, function() Deliver(env, IdsOfKeys(itemKeys)) end)
				end
				env.buy:SearchText("lino, cobre")
				env.DrainTimers()
				local live = env.CountByKind()
				AssertEq(live, 120, "R3: all 120 items are listed, throttled for " .. seconds .. " s")
				AssertEq(#env.batchCalls, 4, "R3: batch 2 is asked twice")
				AssertEq(#toasts, 0, "R3: and nothing is missing")
			end)
		end
	end)

	Test("Search batches #258 (R6): after a batch that never answers the next one is asked, and the missing items are told", function()
		WithBatchProbe(function(env, toasts)
			local first, silentId = true, nil
			env.batchHandler = function(_, itemKeys)
				if first then
					first = false
					env.After(0.1, function() Deliver(env, {}) end)
					return
				end
				silentId = silentId or itemKeys[1].itemID
				if itemKeys[1].itemID ~= silentId then
					env.After(0.1, function() Deliver(env, IdsOfKeys(itemKeys)) end)
				end
			end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			local live, unsold = env.CountByKind()
			AssertEq(live, 20, "R6: the 20 items of batch 3 are listed")
			AssertEq(unsold, 50, "R6: only the items of the answered batch 1 are unsold")
			AssertEq(#env.batchCalls, 5, "R6: batch 1, batch 2 three times, batch 3")
			AssertEq(#toasts, 1, "R6: one message")
			AssertEq(toasts[1].kind, "warn", "R6: a warning")
			AssertEq(toasts[1].text, Agio.Strings.T("ah", "search_unanswered_many", 50), "R6: it says how many items had no answer")
			AssertEq(env.buy:IsListLoadingForTests(), false, "R6: the list no longer loads")
		end)
	end)

	Test("Search batches #258: a house that answers nothing ends the search after 6 requests, with one message", function()
		WithBatchProbe(function(env, toasts)
			env.batchHandler = function() end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			AssertEq(#env.batchCalls, 6, "6 requests with no answer")
			AssertEq(#env.buy:GetBrowseItems(), 0, "no row")
			AssertEq(env.buy:IsListLoadingForTests(), false, "the list no longer loads: it says that there was no answer")
			AssertEq(#toasts, 0, "and no toast repeats it")
		end)
	end)

	Test("Search batches #258: an answer that comes after the end brings its quotes, also over a row listed as unsold", function()
		WithBatchProbe(function(env)
			env.batchHandler = function(_, itemKeys)
				env.After(0.1, function() Deliver(env, { itemKeys[1].itemID }) end)
			end
			env.buy:SearchText("lino prueba 1; cobre prueba 1")
			env.DrainTimers()
			local live, unsold = env.CountByKind()
			local all = IdsOfKeys(env.batchCalls[1])
			AssertEq(live, 1, "one item for sale")
			AssertEq(unsold, #all - 1, "the others are unsold")
			Deliver(env, all)
			env.DrainTimers()
			live, unsold = env.CountByKind()
			AssertEq(live, #all, "every item has its quote")
			AssertEq(unsold, 0, "and no row without a quote is left")
		end)
	end)

	Test("Search batches #258: two empty answers in a row are asked again before the second batch counts as unsold", function()
		WithBatchProbe(function(env)
			env.batchHandler = function(n, itemKeys)
				if n == 1 then
					env.After(0.1, function() Deliver(env, {}) end)
					-- The event of batch 1 comes again once batch 2 is asked, and the first answer of batch 2 is lost.
					env.After(0.5, function() Deliver(env, {}) end)
				elseif n > 2 then
					env.After(0.1, function() Deliver(env, IdsOfKeys(itemKeys)) end)
				end
			end
			env.buy:SearchText("lino, cobre")
			env.DrainTimers()
			local live, unsold = env.CountByKind()
			AssertEq(live, 70, "the items of batches 2 and 3 are listed")
			AssertEq(unsold, 50, "only batch 1 is unsold")
			AssertEq(#env.batchCalls, 4, "batch 2 is asked twice")
		end)
	end)

	-- The real Sniper scanning one category, on the harness's clock, until `fn` ends. `answer()` is called for each of its
	-- queries. The gate is the harness's own.
	local function WithSniper(env, answer, fn)
		local Engine = Agio.MODULES.SniperEngine
		local saved = {
			register = Agio.Events.RegisterWoWEvent, frame = _G.CreateFrame, categories = env.Query.GetCategories,
			open = env.Gate.IsAHOpen, busy = env.Gate.IsBusy, held = env.Gate.IsPurchaseHeld, ready = env.Gate.IsReadyToSend,
			fire = Agio.Events.FireWoWEventForTests, selected = Agio.Config.Get("sniperCategories"),
		}
		local handlers, tick = {}, nil
		UseRealBrowse(env, function(query)
			if query.searchString == "" then
				answer()
			end
		end)
		local ok, err = pcall(function()
			Engine.ResetForTests()
			env.Query.GetCategories = function() return { { id = "1", name = "Uno", filters = { { classID = 2 } } } } end
			Agio.Config.Set("sniperCategories", { ["1"] = true })
			env.Gate.IsAHOpen = function() return true end
			env.Gate.IsBusy = function() return false end
			env.Gate.IsPurchaseHeld = function() return false end
			env.Gate.IsReadyToSend = function() return env.Gate.CanSend("sniper") == true end
			Agio.Events.RegisterWoWEvent = function(event, handler) handlers[event] = handler end
			_G.CreateFrame = function()
				return { SetScript = function(_, _, script) tick = script end }
			end
			AssertEq(Engine.Start(), true, "the Sniper starts")
			Agio.Events.RegisterWoWEvent, _G.CreateFrame = saved.register, saved.frame
			-- The Sniper listens after the Buy tab here, as when it is opened later.
			Agio.Events.FireWoWEventForTests = function(event, ...)
				saved.fire(event, ...)
				if handlers[event] then
					handlers[event](event, ...)
				end
			end
			local function Tick()
				if tick then
					tick(nil, 0.25)
					env.After(0.25, Tick)
				end
			end
			Tick()
			fn(Engine)
		end)
		tick = nil
		Engine.Stop("test")
		Engine.ResetForTests()
		Agio.Events.RegisterWoWEvent, _G.CreateFrame, env.Query.GetCategories = saved.register, saved.frame, saved.categories
		env.Gate.IsAHOpen, env.Gate.IsBusy, env.Gate.IsPurchaseHeld, env.Gate.IsReadyToSend = saved.open, saved.busy, saved.held, saved.ready
		Agio.Events.FireWoWEventForTests = saved.fire
		Agio.Config.Set("sniperCategories", saved.selected)
		if not ok then
			error(err, 0)
		end
	end

	-- Searches "lino, cobre" and scrolls to the end every second, until the search ends.
	local function SearchToTheEnd(env, logs)
		env.buy:SearchText("lino, cobre")
		local start = env.Now()
		for quarter = 1, 800 do
			env.RunTimers(start + quarter / 4)
			if #logs > 0 and logs[#logs].event == "ended" then
				return
			elseif quarter % 4 == 0 then
				env.buy:BrowseLoadStateForTests().wheel(nil, -1000)
			end
		end
		error("the search did not end", 0)
	end

	local function EvenIds(itemKeys)
		local ids = {}
		for i = 1, #itemKeys do
			if itemKeys[i].itemID % 2 == 0 then
				ids[#ids + 1] = itemKeys[i].itemID
			end
		end
		return ids
	end

	Test("Search batches #258 (N-1): with the Sniper scanning, every answer of the house is recognised", function()
		local cases = {
			{ name = "the same answer each time", oneAtATime = true, requests = 3 },
			{ name = "a lost answer", oneAtATime = true, requests = 3, lose = 2 },
			{ name = "no offers in its category", oneAtATime = true, requests = 3, empty = true },
			{ name = "several requests on their way", requests = 9 },
		}
		for _, case in ipairs(cases) do
			WithBatchProbe(function(env, toasts, logs)
				local busyUntil, asked = 0, 0
				env.Gate.CanSend = function()
					if case.oneAtATime and env.Now() < busyUntil then
						return false, Agio.Enums.PurchaseRefusal.THROTTLED
					end
					return true
				end
				env.batchHandler = function(_, itemKeys)
					busyUntil = env.Now() + 0.35
					env.After(0.3, function() Deliver(env, EvenIds(itemKeys)) end)
				end
				WithSniper(env, function()
					asked = asked + 1
					busyUntil = env.Now() + 0.55
					if asked ~= case.lose then
						env.After(0.5, function() Deliver(env, case.empty and {} or { 555001, 555002 }) end)
					end
				end, function()
					env.RunTimers(env.Now() + 20)
					AssertTrue(asked >= 3, case.name .. ": the Sniper scanned")
					SearchToTheEnd(env, logs)
					local live, unsold = env.CountByKind()
					AssertEq(live, 60, case.name .. ": every item for sale is listed")
					AssertEq(unsold, 60, case.name .. ": and every unsold one")
					AssertTrue(#env.batchCalls <= case.requests, case.name .. ": " .. #env.batchCalls .. " requests")
					AssertEq(#toasts, 0, case.name .. ": no message")
				end)
				AssertEq(#env.Query.OpenBrowses(), 0, case.name .. ": the stopped Sniper leaves no open question")
			end)
		end
	end)

	Test("Search batches #258 (N-1): every exit of a check and of a price refresh closes its question", function()
		WithBatchProbe(function(env)
			local Query = env.Query
			local function Common(extra)
				local deps = {
					now = env.Now, after = env.After, browse = Query.BrowseLedger, active = function() return true end,
					keyOf = function(key) return "i:" .. key.itemID end, apply = function() end, absent = function() end,
					onNobody = function() end, onFound = function() end, onSilent = function() end,
					send = extra,
				}
				return deps
			end
			-- Another question is open all the time, so the ledger closes none by itself.
			local function Open(name, expected)
				AssertEq(#Query.OpenBrowses(), expected, name)
			end
			env.batchHandler = function() end
			local key = { itemID = 997001, itemLevel = 0, itemSuffix = 0 }
			local function Pass(seconds)
				env.After(seconds, function() end)
				env.RunTimers(env.Now() + seconds)
			end
			local function Check(name, exit)
				Query.SearchItemKeys({ { itemID = 555001 } })
				local check = Agio.MODULES.OfferCheck.New(Common(function(k) return Query.SearchItemKeys({ k }) end))
				check.Sent(key)
				env.RunTimers(env.Now() + Agio.MODULES.OfferCheck.WAIT_SEC + 0.01)
				AssertEq(check.IsChecking(), true, name .. ": the check runs")
				local before = #Query.OpenBrowses()
				exit(check)
				AssertEq(check.IsChecking(), false, name .. ": the check ended")
				AssertTrue(#Query.OpenBrowses() < before, name .. ": its question is closed")
				Pass(30)
				Open(name, 0)
			end
			Check("found", function(check) check.Answer({ { key = "i:997001" } }, true) end)
			Check("superseded", function(check) check.SearchAnswered(key) end)
			Check("cancelled", function(check) check.Cancel("test") end)
			Check("new selection", function(check) check.Begin() end)
			Check("timeout", function() env.RunTimers(env.Now() + Agio.MODULES.OfferCheck.TIMEOUT_SEC) end)

			local function Refresh(name, exit)
				Query.SearchItemKeys({ { itemID = 555001 } })
				local run = Agio.MODULES.PriceRefresh.New(Common(function(keys) return Query.SearchItemKeys(keys) end))
				AssertEq(run.Start({ { key = "i:997001", itemKey = key } }, "test"), true, name .. ": the refresh starts")
				env.RunTimers(env.Now() + 0.01)
				Open(name .. ": the batch waits", 2)
				exit(run)
				Open(name .. ": its question is closed", 1)
				Pass(30)
			end
			Refresh("answered", function(run) run.Answer({ { key = "i:997001", minPrice = 5 } }, true) end)
			Refresh("stopped", function(run) run.Stop("test") end)
			Refresh("timeout", function() env.RunTimers(env.Now() + Agio.MODULES.PriceRefresh.STEP_TIMEOUT_SEC + 0.01) end)
		end)
	end)

	Test("Search batches #258 (N-1): the check of a clicked item leaves the batches their answers", function()
		WithBatchProbe(function(env, toasts, logs)
			UseRealBrowse(env)
			local OfferCheck = Agio.MODULES.OfferCheck
			local savedOpen, savedSearch, realHas = env.Gate.IsAHOpen, env.Api.SendSearchQuery, env.Api.Has
			env.Gate.IsAHOpen = function() return true end
			-- The client takes the search of the clicked item and never answers it.
			env.Api.SendSearchQuery = function() return true end
			env.Api.Has = function(name) return name == "SendSearchQuery" or realHas(name) end
			env.batchHandler = function(_, itemKeys)
				if #itemKeys == 1 then
					env.After(0.3, function() Deliver(env, { itemKeys[1].itemID }) end)
				else
					-- Batch 2 is answered after the check, which goes out later.
					env.After(#env.batchCalls == 2 and 2.3 or 0.5, function() Deliver(env, EvenIds(itemKeys)) end)
				end
			end
			local ok, err = pcall(function()
				env.buy:SearchText("lino, cobre")
				local start = env.Now()
				env.RunTimers(start + 1)
				env.buy:SelectItemById(env.buy:GetBrowseItems()[1].id)
				env.RunTimers(start + 1 + OfferCheck.WAIT_SEC + 0.1)
				AssertEq(#env.batchCalls, 3, "the check is asked while batch 2 waits")
				AssertEq(#env.batchCalls[3], 1, "for the clicked item")
				for _ = 1, 60 do
					env.buy:BrowseLoadStateForTests().wheel(nil, -1000)
					env.RunTimers(env.Now() + 1)
				end
				AssertEq(logs[#logs].event, "ended", "the search ends")
				AssertEq(#env.batchCalls, 4, "each batch is asked once, and the item too")
				local live, unsold = env.CountByKind()
				AssertEq(live, 60, "every item for sale is listed")
				AssertEq(unsold, 60, "and every unsold one")
				AssertEq(#toasts, 0, "no message")
			end)
			env.Gate.IsAHOpen, env.Api.SendSearchQuery = savedOpen, savedSearch
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Search batches #258 (N-1): what a listener closes does not change who could have sent the answer", function()
		WithBatchProbe(function(env)
			local Query = env.Query
			Query.SearchItemKeys({ { itemID = 1 } })
			local first = Query.BrowseLedger().sent
			Query.SearchItemKeys({ { itemID = 2 } })
			Deliver(env, {})
			AssertEq(Query.CloseBrowse(first), true, "the owner closes its question")
			AssertEq(#Query.OpenBrowses(), 1, "it is closed at once")
			AssertEq(#Query.OpenBrowsesAtAnswer(), 2, "and the other listeners of this answer still know of it")
			-- An answer with the items another open query asked for is not the owner's.
			Query.SearchItemKeys({ { itemID = 3 } })
			local mine = { first, Query.BrowseLedger().sent }
			Deliver(env, { 2 })
			Query.CloseAnsweredBrowse(mine)
			AssertEq(#mine, 1, "the answer of another query closes none of its own")
			Deliver(env, { 3 })
			Query.CloseAnsweredBrowse(mine)
			AssertEq(#mine, 0, "its own answer does")
		end)
	end)

	Test("Search batches #258 (N-2): a late page of an earlier search is no proof", function()
		for _, real in ipairs({ "complete", "lost", "partial" }) do
			WithBatchProbe(function(env)
				UseRealBrowse(env)
				env.batchHandler = function() end
				env.buy:SearchText("lino prueba 1")
				env.RunTimers(env.Now() + 0.1)
				Deliver(env, { 997001, 997010, 997011, 997012, 997013, 997014 }, false)
				env.RunTimers(env.Now() + 1)
				env.buy:BrowseLoadStateForTests().wheel(nil, -1000)
				env.RunTimers(env.Now() + 0.1)
				AssertEq(env.moreCalls, 1, real .. ": the next page is asked")
				env.buy:SearchText("lino prueba 1; cobre prueba 1")
				env.RunTimers(env.Now() + 0.1)
				local wanted = IdsOfKeys(env.batchCalls[1])
				Deliver(env, LINO_1, true, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
				env.RunTimers(env.Now() + 0.3)
				local live, unsold = env.CountByKind()
				AssertEq(live, #LINO_1, real .. ": the quotes of the late page are listed")
				AssertEq(unsold, 0, real .. ": and nothing is unsold")
				-- The next requests are answered.
				env.batchHandler = function(_, itemKeys)
					env.After(0.1, function() Deliver(env, IdsOfKeys(itemKeys)) end)
				end
				if real == "complete" then
					Deliver(env, wanted)
				elseif real == "partial" then
					env.moreHandler = function()
						env.After(0.1, function() Deliver(env, wanted, true, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED") end)
					end
					Deliver(env, LINO_1, false)
				end
				env.DrainTimers()
				live, unsold = env.CountByKind()
				AssertEq(live, #wanted, real .. ": every item for sale is listed at the end")
				AssertEq(unsold, 0, real .. ": nothing is unsold at the end")
			end)
		end
	end)

	-- Many orders of events. A model of the house answers each question on time, late (up to 14 s), twice, in part or never, and the
	-- client is throttled now and then. The client holds the last answer that came: a repeated event finds it there.
	-- With `mixed`, other modules ask too: each closes its question as the Sniper does, with its answer or after 6 s, and the house
	-- does not answer one that was given up. The earlier searches are answered in pages, and a page comes with its own event, also
	-- after the search that asked for it was replaced.
	local function PlayOrder(env, toasts, logs, seed, mixed)
		local state = seed * 7919 + 17
		local function Random(n) -- 0 to n - 1
			state = (state * 16807) % 2147483647
			return state % n
		end
		local SHARE = { 0, 30, 90, 100 }
		local share = SHARE[Random(4) + 1]
		local forSale = {}
		for id in pairs(env.items) do
			forSale[#forSale + 1] = id
		end
		table.sort(forSale)
		for i = 1, #forSale do
			local id = forSale[i]
			forSale[id] = Random(100) < share
		end
		local batches, order, rest = {}, {}, nil
		local throttledUntil, lostRun = 0, 0

		local PAGE = "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
		local OTHER_WAIT = 6
		local othersOpen = {}

		local function Arrive(rows, full, batch, event)
			if batch then
				batch.arrived = batch.arrived or full
				lostRun = 0
			end
			env.clientResults, env.clientFull = rows, full
			Agio.Events.FireWoWEventForTests(event or "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			if not event and #othersOpen > 0 then
				env.Query.CloseAnsweredBrowse(othersOpen)
			end
		end
		local function Rows(ids)
			local out = {}
			for i = 1, #ids do
				if forSale[ids[i]] then
					out[#out + 1] = env.MakeRow(ids[i])
				end
			end
			return out
		end
		local function Reply(rows, batch, limit)
			local fate = Random(10)
			if fate < 2 then
				return
			end
			local delay = fate < 7 and 0.05 + Random(100) / 100 or 1.5 + Random(125) / 10
			if limit and delay >= limit then
				return
			end
			local part = nil
			if (batch or mixed) and #rows > 10 and Random(4) == 0 then
				part = {}
				for i = 1, math.floor(#rows / 2) do
					part[i] = rows[i]
				end
			end
			env.After(delay, function()
				rest = part and { rows = rows, batch = batch } or nil
				Arrive(part or rows, part == nil, batch)
			end)
			if Random(4) == 0 then
				env.After(delay + 0.01 + Random(300) / 100, function()
					Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
				end)
			end
		end

		UseRealBrowse(env, function(query)
			if query.searchString == "" then
				return Reply(Random(3) == 0 and {} or { env.MakeRow(555001), env.MakeRow(555002 + Random(2)) }, nil, OTHER_WAIT)
			end
			local ids = {}
			local wanted = Agio.ItemMatch.Normalize(query.searchString)
			for i = 1, #forSale do
				local name = Agio.ItemMatch.Normalize(env.items[forSale[i]].name)
				if name:find(wanted, 1, true) then
					ids[#ids + 1] = forSale[i]
				end
			end
			Reply(Rows(ids), nil)
		end)
		env.Api.SearchForItemKeys = function(itemKeys)
			env.batchCalls[#env.batchCalls + 1] = itemKeys
			local ids = IdsOfKeys(itemKeys)
			local batch = batches[ids[1]]
			if not batch then
				batch = { ids = ids, asked = 0, arrived = false }
				batches[ids[1]], order[#order + 1] = batch, batch
			end
			batch.asked = batch.asked + 1
			lostRun = lostRun + 1
			Reply(Rows(ids), batch)
			return true
		end
		env.Api.RequestMoreBrowseResults = function()
			local more = rest
			rest = nil
			if more and Random(5) > 0 then
				env.After(0.05 + Random(200) / 100, function() Arrive(more.rows, true, more.batch, mixed and PAGE or nil) end)
			end
			return true
		end
		env.Gate.CanSend = function()
			if env.Now() < throttledUntil then
				return false, Agio.Enums.PurchaseRefusal.THROTTLED
			end
			return true
		end

		local at = "seed " .. seed .. ": "
		local function NoneForSaleIsUnsold()
			local list = env.buy:GetBrowseItems() or {}
			for i = 1, #list do
				if list[i].listPage == "known" and forSale[list[i].id] then
					error(at .. "item " .. list[i].id .. " is for sale and listed as unsold at " .. env.Now(), 0)
				end
			end
		end

		local EARLIER = { "lino prueba 1", "cobre", "seda prueba 2", "lino", "Thunderfury" }
		for _ = 1, Random(3) do
			env.buy:SearchText(EARLIER[Random(#EARLIER) + 1])
			env.RunTimers(env.Now() + Random(20) / 10)
			if mixed then
				env.buy:BrowseLoadStateForTests().wheel(nil, -1000)
			end
		end
		local TEXTS = { "lino prueba 1; cobre prueba 1", "lino; cobre prueba 1", "lino, cobre", "lino, cobre, seda" }
		local count = Random(4) + 1
		for i = #logs, 1, -1 do logs[i] = nil end
		env.buy:SearchText(TEXTS[count])
		local start = env.Now()
		for _ = 1, Random(3) do
			env.After(Random(200) / 10, function() throttledUntil = env.Now() + 0.3 + Random(20) / 10 end)
		end
		for _ = 1, mixed and 1 + Random(6) or 0 do
			env.After(Random(400) / 10, function()
				if env.Query.Browse("", { { classID = 2 } }, nil, "sniper") then
					local number = env.Query.BrowseLedger().sent
					othersOpen[#othersOpen + 1] = number
					env.After(OTHER_WAIT, function() env.Query.CloseBrowse(number) end)
				end
			end)
		end
		-- The player scrolls to the end of the list every second. The search must end within 400 s; the answers still on their way
		-- come in the 20 s after it.
		local quarter, stop = 0, 1600
		while quarter < stop do
			quarter = quarter + 1
			env.RunTimers(start + quarter / 4)
			NoneForSaleIsUnsold()
			if stop == 1600 and #logs > 0 and logs[#logs].event == "ended" then
				stop = quarter + 80
			elseif stop == 1600 and quarter % 4 == 0 then
				env.buy:BrowseLoadStateForTests().wheel(nil, -1000)
			end
		end
		env.RunTimers()
		NoneForSaleIsUnsold()

		local ended = 0
		for i = 1, #logs do
			local log = logs[i]
			if log.event == "ended" then
				ended = ended + 1
			elseif log.event == "answered" and log.data.how ~= "complete" then
				AssertEq(order[log.data.batch].arrived, true, at .. "batch " .. log.data.batch .. " is answered only by its own answer")
			end
		end
		AssertEq(env.buy:IsListLoadingForTests(), false, at .. "nothing loads any more")

		local live = {}
		local list = env.buy:GetBrowseItems() or {}
		for i = 1, #list do
			AssertEq(live[list[i].id], nil, at .. "an item is listed once")
			live[list[i].id] = list[i].listPage == "known" and "unsold" or "live"
		end
		local missing = 0
		for b = 1, #order do
			local batch, lacks = order[b], 0
			for i = 1, #batch.ids do
				if forSale[batch.ids[i]] and live[batch.ids[i]] ~= "live" then
					lacks = lacks + 1
				end
			end
			missing = missing + lacks
			AssertTrue(batch.asked <= 3, at .. "a batch is asked 3 times at most")
			if lacks > 0 then
				AssertTrue(batch.asked == 3 or lostRun >= 6, at .. "a batch is given up only after 3 requests that went out")
			end
		end
		if missing > 0 and #list > 0 then
			AssertEq(#toasts, 1, at .. "the missing items are told once")
			AssertTrue(tonumber(toasts[1].text:match("%d+") or 1) >= missing, at .. "and all of them are counted")
		elseif missing > 0 then
			AssertEq(#toasts, 0, at .. "the empty list says it")
		end
		AssertTrue(#toasts <= 1, at .. "never two messages")
		AssertEq(ended, 1, at .. "the search ends, once")
		return { missing = missing, asked = #env.batchCalls, toasts = #toasts, listed = #list }
	end

	-- AGIO_ORDER_SEEDS="201-2000" plays other orders than the usual ones.
	local firstSeed, lastSeed = (orderSeeds or "1-200"):match("^(%d+)%-(%d+)$")
	local seeds = {}
	for seed = tonumber(firstSeed), tonumber(lastSeed) do
		seeds[#seeds + 1] = seed
	end
	-- Orders that broke an earlier version of the rules: a repeated event taken as proof, and late rows with no message.
	for _, seed in ipairs(orderSeeds and {} or { 218, 665, 1329, 1560 }) do
		seeds[#seeds + 1] = seed
	end
	for _, mixed in ipairs({ false, true }) do
		Test("Search batches #258: in " .. #seeds .. " orders of late, repeated, lost and throttled answers" .. (mixed
			and ", with questions of other modules and late pages," or "") .. " no item is lost or wrong", function()
			local total = { missing = 0, asked = 0, toasts = 0, listed = 0 }
			for _, seed in ipairs(seeds) do
				WithBatchProbe(function(env, toasts, logs)
					local result = PlayOrder(env, toasts, logs, seed, mixed)
					for key, value in pairs(result) do
						total[key] = total[key] + value
					end
				end)
			end
			-- The orders are not all easy ones: some batches were given up, and most were not.
			AssertTrue(total.toasts > 0, "some orders lose a batch and tell it")
			AssertTrue(total.missing * 5 < total.listed, "most items are listed")
		end)
	end

	Test("Search integration #251 (finding 11): comma search normalizes at most SEARCH_SLICE names per frame", function()
		WithMultiSearchHarness(function(env)
			local normCalls = 0
			local savedNormWide = Agio.ItemMatch.NormalizeWide
			local idx = BrowseIndex.Peek()
			local savedKeysOnEntries = {}
			for i = 1, #idx.entries do
				savedKeysOnEntries[i] = idx.entries[i].searchKey
				idx.entries[i].searchKey = nil
			end
			local origLen = #idx.entries
			local targetLen = (BrowseIndex.SEARCH_SLICE or 400) + 50
			for i = origLen + 1, targetLen do
				idx.entries[i] = { id = 880000 + i, name = "Dummy item " .. i, classID = 7, subClassID = 1 }
			end
			Agio.ItemMatch.NormalizeWide = function(s)
				if type(s) == "string" and (s:match("^Dummy") or s:match("^Lino") or s:match("^Cobre") or s:match("^Thunderfury")) then
					normCalls = normCalls + 1
				end
				return savedNormWide(s)
			end
			env.buy:SearchText("nope, nada")
			local firstFrameNorms = normCalls
			Agio.ItemMatch.NormalizeWide = savedNormWide
			for i = targetLen, origLen + 1, -1 do
				idx.entries[i] = nil
			end
			for i = 1, origLen do
				idx.entries[i].searchKey = savedKeysOnEntries[i]
			end
			env.DrainTimers()
			AssertTrue(firstFrameNorms <= (BrowseIndex.SEARCH_SLICE or 400),
				"finding 11: comma search normalizes at most SEARCH_SLICE names in its first frame (got " .. firstFrameNorms .. ")")
		end)
	end)

	Test("Search integration #258: 120-item multi-batch live search uses real Query functions across full, empty, unanswered and partial batches", function()
		local AH = assert(Agio.AH, "Agio.AH must be loaded")
		local Api = assert(AH.Api, "Agio.AH.Api must be loaded")
		local Query = assert(AH.Query, "Agio.AH.Query must be loaded")
		local Gate = assert(AH.Gate, "Agio.AH.Gate must be loaded")
		local AHFrame = assert(Agio.UI.AHFrame, "Agio.UI.AHFrame must be loaded")
		local f = AHFrame.BuildForTests()
		local buy = f and f._viewOf and f._viewOf("buy")
		assert(buy, "BuyView must be available")

		local savedBrowseMode = AH.IsBrowse()
		local savedKeys = Agio.PriceEngine.GetKnownItemKeys
		local savedRead = BrowseIndex.ReadKnown
		local savedRef = Agio.PriceEngine.GetReference
		local savedQueryBrowse = Query.Browse
		local savedSearchKeys = Api.SearchForItemKeys
		local savedGetBrowse = Api.GetBrowseResults
		local savedHasFull = Api.HasFullBrowseResults
		local savedReqMore = Api.RequestMoreBrowseResults
		local savedApiHas = Api.Has
		local savedTimer = _G.C_Timer
		local savedGetTime = _G.GetTime
		local clockBase = savedGetTime and savedGetTime() or 0
		local savedCanSend = Gate.CanSend
		local savedGetOpenHouse = AH.GetOpenHouse
		local savedGetOpenHouseKey = AH.GetOpenHouseKey
		local savedIsAvail = Api.IsAvailable
		local savedItemInfo = _G.C_Item

		-- Build 120 matching items (60 "lino" + 60 "cobre") + 1 full comma item name.
		local items = {}
		local keys = {}
		for i = 1, 60 do
			local id = 997000 + i
			items[id] = { name = "Lino prueba " .. i, classID = 7, subClassID = 5 }
			keys[#keys + 1] = "i:" .. id
		end
		for i = 1, 60 do
			local id = 997100 + i
			items[id] = { name = "Cobre prueba " .. i, classID = 7, subClassID = 7 }
			keys[#keys + 1] = "i:" .. id
		end
		local tfId = 997999
		local tfName = "Thunderfury, Blessed Blade of the Windseeker"
		items[tfId] = { name = tfName, classID = 2, subClassID = 7 }
		keys[#keys + 1] = "i:" .. tfId

		local clientResults = {}
		local clientFull = true
		local batchCalls = {}
		local browseCalls = {}
		local queue = {}
		local moreHandler = nil
		local batchHandler = nil
		local gateTurns = 0
		local moreCalls = 0

		local function MakeRow(id)
			return {
				itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0 },
				minPrice = 1000 + (id % 100),
				totalQuantity = 5,
			}
		end

		-- A row the list builds while it scrolls: it keeps its shown state and accepts every other method.
		local savedCreateFrame = _G.CreateFrame
		local savedIsShown = rawget(buy, "IsShown")
		local ROW_READS = { GetWidth = 200, GetHeight = 200, GetStringWidth = 200, GetFrameLevel = 1, GetScale = 1, GetEffectiveScale = 1, GetAlpha = 1 }
		local function NewRow()
			local row = { _shown = true }
			return setmetatable(row, { __index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then return nil end
				if k:match("^Create") then return function() return NewRow() end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
				return function() return ROW_READS[k] end
			end })
		end

		-- Timers run in the order of their time, so an answer (0.3 s) comes before the limits of a wait (seconds).
		local now, order = 0, 0
		local function After(seconds, fn)
			order = order + 1
			queue[#queue + 1] = { at = now + (seconds or 0), order = order, fn = fn }
		end

		local function EmitBrowseUpdated()
			After(0.3, function()
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			end)
		end

		local function RunTimers(limit)
			local guard = 0
			while #queue > 0 and guard < 5000 do
				guard = guard + 1
				local first = 1
				for i = 2, #queue do
					local a, b = queue[i], queue[first]
					if a.at < b.at or (a.at == b.at and a.order < b.order) then
						first = i
					end
				end
				if limit and queue[first].at > limit then
					break
				end
				local timer = table.remove(queue, first)
				now = math.max(now, timer.at)
				timer.fn()
			end
		end

		-- Until every timer has run; then the player scrolls to the end, as long as that brings more requests.
		local function DrainTimers()
			RunTimers()
			for _ = 1, 20 do
				local before = #batchCalls + moreCalls
				buy:BrowseLoadStateForTests().wheel(nil, -1000)
				RunTimers()
				if #batchCalls + moreCalls == before then
					break
				end
			end
		end

		local function CountByKind()
			local live, unsold = 0, 0
			local list = buy:GetBrowseItems() or {}
			for i = 1, #list do
				if list[i].listPage == "known" then
					unsold = unsold + 1
				else
					live = live + 1
				end
			end
			return live, unsold
		end

		local ok, err = pcall(function()
			AH.SetBrowse(false)
			buy:ApplyBrowseMode(false)
			buy:SelectModeForTests("categories")
			AH.GetOpenHouse = function() return "alliance" end
			AH.GetOpenHouseKey = function() return "alliance" end
			Api.IsAvailable = function() return true end
			Api.Has = function(name)
				if name == "SearchForItemKeys" or name == "GetBrowseResults" or name == "HasFullBrowseResults" or name == "RequestMoreBrowseResults" then
					return true
				end
				return savedApiHas(name)
			end
			Gate.CanSend = function()
				gateTurns = gateTurns + 1
				return true
			end
			Agio.PriceEngine.GetKnownItemKeys = function() return keys end
			Agio.PriceEngine.GetReference = function() return 500, 0, "typical" end
			BrowseIndex.ReadKnown = function(id)
				local it = items[id]
				if not it then return nil end
				return it.name, it.classID, it.subClassID
			end
			_G.C_Item = {
				GetItemInfo = function(id)
					local it = items[id]
					if not it then return nil end
					return it.name, nil, 1, 1, 1, "Trade", "Cloth", 20, "", 134400
				end,
				GetItemNameByID = function(id)
					local it = items[id]
					return it and it.name or nil
				end,
				GetItemIconByID = function() return 134400 end,
				GetItemClassInfo = function(c) return "Class " .. tostring(c) end,
				GetItemSubClassInfo = function(c, s) return "Sub " .. c .. "." .. s end,
			}
			_G.C_Timer = { After = After }
			CloseOpenBrowses(Query)
			_G.GetTime = function() return clockBase + now end
			_G.CreateFrame = NewRow
			rawset(buy, "IsShown", function() return true end) -- the list only asks for more while the player sees it
			Api.GetBrowseResults = function() return clientResults end
			Api.HasFullBrowseResults = function() return clientFull end
			Api.SearchForItemKeys = function(itemKeys)
				batchCalls[#batchCalls + 1] = itemKeys
				-- Replace client results on every request, like the real WoW client.
				clientResults = {}
				clientFull = true
				if batchHandler then
					batchHandler(#batchCalls, itemKeys)
				end
				return true
			end
			Api.RequestMoreBrowseResults = function()
				moreCalls = moreCalls + 1
				if moreHandler then
					moreHandler()
				end
				return true
			end
			Query.Browse = function(text)
				browseCalls[#browseCalls + 1] = text
				return true
			end

			BrowseIndex.Invalidate("test_258")
			BrowseIndex.Get()
			DrainTimers()
			assert(BrowseIndex.Peek() ~= nil, "BrowseIndex must be ready")

			-- Scenario A: 120 items in 3 batches (50, 50, 20), all for sale.
			batchCalls, browseCalls, gateTurns = {}, {}, 0
			moreHandler = nil
			batchHandler = function(_, itemKeys)
				for i = 1, #itemKeys do
					clientResults[#clientResults + 1] = MakeRow(itemKeys[i].itemID)
				end
				clientFull = true
				EmitBrowseUpdated()
			end
			buy:SearchText("lino, cobre")
			DrainTimers()
			local liveA, unsoldA = CountByKind()
			AssertEq(#batchCalls, 3, "120 items send exactly 3 batches (50, 50, 20)")
			AssertEq(#browseCalls, 0, "multi-term does not call Query.Browse")
			AssertEq(gateTurns, 3, "each batch takes one turn of the gate")
			AssertEq(liveA, 120, "all 120 live items appear across 3 replaced batches")
			AssertEq(unsoldA, 0, "no live item is listed as unsold")

			-- Scenario B: batch 2 answers empty (full), batches 1 and 3 live.
			batchCalls, browseCalls = {}, {}
			batchHandler = function(n, itemKeys)
				if n ~= 2 then
					for i = 1, #itemKeys do
						clientResults[#clientResults + 1] = MakeRow(itemKeys[i].itemID)
					end
				end
				clientFull = true
				EmitBrowseUpdated()
			end
			buy:SearchText("lino; cobre")
			DrainTimers()
			local liveB, unsoldB = CountByKind()
			AssertEq(#batchCalls, 3, "empty middle batch still advances to batch 3")
			AssertEq(liveB, 70, "70 live items from batches 1 and 3 appear")
			AssertEq(unsoldB, 50, "50 items from empty full batch join as unsold")

			-- Scenario C: batch 2 never answers (timeout), even on retries.
			batchCalls, browseCalls = {}, {}
			local batch2FirstId = nil
			batchHandler = function(n, itemKeys)
				if n == 2 and itemKeys[1] then
					batch2FirstId = itemKeys[1].itemID
				end
				if batch2FirstId and itemKeys[1] and itemKeys[1].itemID == batch2FirstId then
					return -- unanswered
				end
				for i = 1, #itemKeys do
					clientResults[#clientResults + 1] = MakeRow(itemKeys[i].itemID)
				end
				clientFull = true
				EmitBrowseUpdated()
			end
			buy:SearchText("lino, cobre")
			DrainTimers()
			local liveC, unsoldC = CountByKind()
			AssertEq(liveC, 70, "batch 1 and batch 3 live items appear after batch 2 exhausts its retries")
			AssertEq(unsoldC, 0, "unanswered batch 2 items are NEVER listed as unsold")

			-- Scenario D: batch 2 returns partial (25 items, full=false), then rest on RequestMoreBrowseResults.
			batchCalls, browseCalls = {}, {}
			local pendingBatch2 = nil
			batchHandler = function(n, itemKeys)
				if n == 2 then
					pendingBatch2 = itemKeys
					for i = 1, 25 do
						clientResults[#clientResults + 1] = MakeRow(itemKeys[i].itemID)
					end
					clientFull = false
				else
					for i = 1, #itemKeys do
						clientResults[#clientResults + 1] = MakeRow(itemKeys[i].itemID)
					end
					clientFull = true
				end
				EmitBrowseUpdated()
			end
			moreHandler = function()
				if pendingBatch2 then
					for i = 26, #pendingBatch2 do
						clientResults[#clientResults + 1] = MakeRow(pendingBatch2[i].itemID)
					end
					pendingBatch2 = nil
					clientFull = true
					EmitBrowseUpdated()
				end
			end
			buy:SearchText("lino, cobre")
			DrainTimers()
			local liveD, unsoldD = CountByKind()
			AssertEq(#batchCalls, 3, "partial batch 2 completes before batch 3")
			AssertEq(liveD, 120, "all 120 live items including partial batch 2 appear")
			AssertEq(unsoldD, 0, "partial batch items are not listed as unsold")

			-- Scenario E: single stray-comma search & full comma item name keep Query.Browse.
			batchCalls, browseCalls = {}, {}
			buy:SearchText(",cobre,")
			DrainTimers()
			AssertEq(#browseCalls, 1, "stray-comma single search calls Query.Browse once")
			AssertEq(browseCalls[1], "cobre", "stray commas stripped")
			AssertEq(#batchCalls, 0, "single search does not call SearchItemKeys")

			batchCalls, browseCalls = {}, {}
			buy:SearchText(tfName)
			DrainTimers()
			AssertEq(#browseCalls, 1, "full comma item name calls Query.Browse once")
			AssertEq(browseCalls[1], tfName, "full comma item name sent as typed")
			AssertEq(#batchCalls, 0, "full comma item name does not split into SearchItemKeys")

			-- Scenario F: closing AH stops pending requests and clears loading state.
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end -- stay waiting
			buy:SearchText("lino, cobre")
			Agio.Events.Emit("AH_CLOSED") -- the event the view listens to: AHHouse sends it when the client closes the house
			local callsAfterClose = #batchCalls
			DrainTimers()
			AssertEq(#batchCalls, callsAfterClose, "no request goes out after AUCTION_HOUSE_CLOSED")
			AssertEq(buy:IsListLoadingForTests(), false, "loading rows are gone after AUCTION_HOUSE_CLOSED")

			-- Scenario G: late answers of another text are ignored (several->single, single->several, several->several).
			-- G1: several -> single
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end -- old multi batch stays unanswered
			buy:SearchText("lino, cobre")
			DrainTimers()
			buy:SearchText("Thunderfury")
			-- Late answer from old "lino, cobre" batch arrives first:
			clientResults = {}
			for i = 1, 50 do
				clientResults[#clientResults + 1] = MakeRow(997000 + i)
			end
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			local liveG1 = CountByKind()
			AssertEq(liveG1, 0, "several->single ignores late answer of old multi batch")
			-- Now the real answer for "Thunderfury" arrives:
			clientResults = { MakeRow(tfId) }
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			liveG1 = CountByKind()
			AssertEq(liveG1, 1, "several->single accepts its own real answer")

			-- G2: single -> several
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end -- new multi batch stays unanswered
			buy:SearchText("Thunderfury")
			buy:SearchText("lino; cobre")
			-- Late answer from old "Thunderfury" (not in lino/cobre batch) arrives:
			clientResults = { MakeRow(tfId) }
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			local liveG2 = CountByKind()
			AssertEq(liveG2, 0, "single->several ignores late answer of old single search")

			-- G3: several -> several
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end
			buy:SearchText("lino, cobre")
			DrainTimers()
			local oldItems = {}
			for i = 1, 50 do oldItems[i] = 997000 + i end
			buy:SearchText("Thunderfury, Copper")
			DrainTimers()
			clientResults = {}
			for i = 1, #oldItems do
				clientResults[#clientResults + 1] = MakeRow(oldItems[i])
			end
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			local liveG3 = CountByKind()
			AssertEq(liveG3, 0, "several->several ignores late answer of previous batch")

			-- G4: the late batch shares some items with the new one: still an answer of the old text.
			batchHandler = function() end
			buy:SearchText("lino, cobre")
			RunTimers(now + 1)
			local shared = batchCalls[#batchCalls]
			buy:SearchText("lino prueba 1, cobre")
			RunTimers(now + 1)
			clientResults = {}
			for i = 1, #shared do
				clientResults[#clientResults + 1] = MakeRow(shared[i].itemID)
			end
			EmitBrowseUpdated()
			RunTimers(now + 1)
			local liveG4, unsoldG4 = CountByKind()
			AssertEq(liveG4, 0, "a late batch that shares items with the new one is ignored")
			AssertEq(unsoldG4, 0, "and it lists nothing as unsold")

			-- G5: several searches answered, then cut down to one of them: its answer holds only items of the old batch.
			local function AnswerLino(count)
				clientResults = {}
				for i = 1, count do
					clientResults[i] = MakeRow(997000 + i)
				end
				clientFull = true
				EmitBrowseUpdated()
				DrainTimers()
			end
			batchHandler = function(_, itemKeys)
				for i = 1, #itemKeys do
					clientResults[#clientResults + 1] = MakeRow(itemKeys[i].itemID)
				end
				EmitBrowseUpdated()
			end
			buy:SearchText("lino, cobre")
			RunTimers(now + 1)
			buy:SearchText("lino")
			AnswerLino(40)
			local liveG5, unsoldG5 = CountByKind()
			AssertEq(liveG5, 40, "the answer of the shorter text is taken")
			AssertEq(unsoldG5, 20, "the items it does not hold are listed as unsold")

			-- G6: the same while the old batch has no answer: the quotes are taken, and nothing is called unsold.
			batchHandler = function() end
			buy:SearchText("lino, cobre")
			RunTimers(now + 1)
			buy:SearchText("lino")
			AnswerLino(40)
			local liveG6, unsoldG6 = CountByKind()
			AssertEq(liveG6, 40, "an answer that may be of either text gives its live quotes")
			AssertEq(unsoldG6, 0, "and lists nothing as unsold")

			-- #258 Finding 1: late answer of first text ("lino prueba 1") arriving after "lino prueba 1; cobre prueba 1"
			-- Use the real Query.Browse so BrowseLedger().clean reflects the unanswered first query.
			local mockBrowse = Query.Browse
			local savedSendBrowse = Api.SendBrowseQuery
			local savedCanReadBrowse = Api.CanReadBrowse
			Query.Browse = savedQueryBrowse
			Api.SendBrowseQuery = function() return true end
			Api.Has = function(name)
				if name == "SearchForItemKeys" or name == "GetBrowseResults" or name == "HasFullBrowseResults"
					or name == "RequestMoreBrowseResults" or name == "SendBrowseQuery" then
					return true
				end
				return savedApiHas(name)
			end

			-- Case 1a: full late answer whose items (997001 and 997010..997019) are all in the new batch.
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end
			buy:SearchText("lino prueba 1")
			RunTimers(now + 1)
			buy:SearchText("lino prueba 1; cobre prueba 1")
			RunTimers(now + 1)
			-- Late answer of first text (all 11 items of "lino prueba 1" are in the new batch):
			clientResults = { MakeRow(997001) }
			for i = 10, 19 do
				clientResults[#clientResults + 1] = MakeRow(997000 + i)
			end
			clientFull = true
			EmitBrowseUpdated()
			RunTimers(now + 1)
			local _, unsoldF1aBefore = CountByKind()
			AssertEq(unsoldF1aBefore, 0, "finding 1a: full late answer lists no item as unsold")
			-- Now real answer of second search arrives (all 30 items for sale):
			clientResults = {}
			local b1 = batchCalls[#batchCalls]
			for i = 1, #b1 do
				clientResults[#clientResults + 1] = MakeRow(b1[i].itemID)
			end
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			local liveF1a, unsoldF1a = CountByKind()
			AssertEq(liveF1a, #b1, "finding 1a: every live item is listed after the second answer")
			AssertEq(unsoldF1a, 0, "finding 1a: no item is listed as unsold after the second answer")

			-- Case 1b: empty late answer arriving after batch was sent.
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end
			buy:SearchText("lino prueba 1")
			RunTimers(now + 1)
			buy:SearchText("lino prueba 1; cobre prueba 1")
			RunTimers(now + 1)
			clientResults = {}
			clientFull = true
			EmitBrowseUpdated()
			RunTimers(now + 1)
			local _, unsoldF1bBefore = CountByKind()
			AssertEq(unsoldF1bBefore, 0, "finding 1b: empty late answer lists no item as unsold")
			clientResults = {}
			local b1b = batchCalls[#batchCalls]
			for i = 1, #b1b do
				clientResults[#clientResults + 1] = MakeRow(b1b[i].itemID)
			end
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			local liveF1b, unsoldF1b = CountByKind()
			AssertEq(liveF1b, #b1b, "finding 1b: every live item is listed after the second answer")
			AssertEq(unsoldF1b, 0, "finding 1b: no item is listed as unsold after the second answer")

			-- Case 1c: old answer arriving BEFORE the new batch is sent (during the sliced name search).
			batchCalls, browseCalls = {}, {}
			batchHandler = function() end
			buy:SearchText("lino prueba 1")
			RunTimers(now + 1)
			buy:SearchText("lino prueba 1; cobre prueba 1")
			-- Do NOT drain name search yet; deliver old answer immediately.
			clientResults = { MakeRow(997001) }
			clientFull = true
			Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
			RunTimers(now + 1)
			-- Now real answer for the new batch arrives:
			local b1c = batchCalls[#batchCalls]
			AssertTrue(b1c ~= nil and #b1c > 1, "finding 1c: batch was sent after the name search")
			clientResults = {}
			for i = 1, #b1c do
				clientResults[#clientResults + 1] = MakeRow(b1c[i].itemID)
			end
			clientFull = true
			EmitBrowseUpdated()
			DrainTimers()
			local liveF1c, unsoldF1c = CountByKind()
			AssertEq(liveF1c, #b1c, "finding 1c: every live item is listed after the second answer")
			AssertEq(unsoldF1c, 0, "finding 1c: no item is listed as unsold")

			Query.Browse = mockBrowse
			Api.SendBrowseQuery = savedSendBrowse
			Api.CanReadBrowse = savedCanReadBrowse
		end)

		AH.SetBrowse(savedBrowseMode)
		buy:ApplyBrowseMode(savedBrowseMode)
		Agio.PriceEngine.GetKnownItemKeys = savedKeys
		Agio.PriceEngine.GetReference = savedRef
		BrowseIndex.ReadKnown = savedRead
		Query.Browse = savedQueryBrowse
		Api.SearchForItemKeys = savedSearchKeys
		Api.GetBrowseResults = savedGetBrowse
		Api.HasFullBrowseResults = savedHasFull
		Api.RequestMoreBrowseResults = savedReqMore
		Api.Has = savedApiHas
		_G.C_Timer = savedTimer
		_G.GetTime = savedGetTime
		_G.CreateFrame = savedCreateFrame
		rawset(buy, "IsShown", savedIsShown)
		Gate.CanSend = savedCanSend
		AH.GetOpenHouse = savedGetOpenHouse
		AH.GetOpenHouseKey = savedGetOpenHouseKey
		Api.IsAvailable = savedIsAvail
		_G.C_Item = savedItemInfo
		BrowseIndex.Invalidate("test_258_done")
		if not ok then
			error(err, 0)
		end
	end)
end
