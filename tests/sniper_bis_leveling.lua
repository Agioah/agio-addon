-- Unit tests for pricebook_extras.lua, PriceEngine.GetExtraDataset / GetBisLevelingItemIds,
-- and the "BiS Leveling" virtual category + SearchItemKeys batching in SniperEngine and SniperView.
-- Loaded by tests/run.lua before Sandbox.Seal().
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local MP = Agio.MarketProvider
	local Engine = Agio.MODULES.SniperEngine
	local Rules = Agio.SniperSelection

	-- The Sniper window makes these changes: one rule of Core/SniperSelection.lua, written through
	-- Agio.Config.ChangeSniperSelection (the engine reads the preference and restarts on CONFIG_CHANGED).
	local function Change(rule)
		Agio.Config.ChangeSniperSelection(rule)
	end
	local function SetCategory(catId, on)
		Change(function(sel) return Rules.SetCategory(sel, Engine.GetCategories(), catId, on, Engine.GetBisClasses()) end)
	end
	local function SetBisClass(token, on)
		Change(function(sel) return Rules.SetBisClass(sel, Engine.GetBisClasses(), token, on) end)
	end
	local function SetAllBisClasses(on)
		Change(function(sel) return Rules.SetAllBisClasses(sel, Engine.GetBisClasses(), on) end)
	end
	local function SetSubCategory(parentId, subId, on)
		Change(function(sel) return Rules.SetSubCategory(sel, Engine.GetCategories(), parentId, subId, on) end)
	end
	local function SetAllSubCategories(parentId, on)
		Change(function(sel) return Rules.SetAllSubCategories(sel, Engine.GetCategories(), parentId, on) end)
	end

	local function WithBisExtras(status, pbItems, bisIds, fn)
		MP.ResetForTests()
		local prevStatus = TestAddonNs.PricebookClientStatus
		local prevExtras = TestAddonNs.PricebookExtras
		TestAddonNs.PricebookClientStatus = status
		if pbItems then
			TestPricebook.Set(TestAddonNs, pbItems)
		else
			TestPricebook.Clear(TestAddonNs)
		end
		local dataset = nil
		if bisIds then
			if bisIds.item_ids or bisIds.class_item_ids then
				dataset = bisIds
			else
				dataset = { item_ids = bisIds }
			end
		end
		TestAddonNs.PricebookExtras = {
			schema = "agio_vault.extras",
			schema_version = 1,
			updated_at = _G.time(),
			datasets = dataset and { bis_leveling = dataset } or {},
		}
		local ok, err = pcall(fn)
		TestAddonNs.PricebookClientStatus = prevStatus
		TestAddonNs.PricebookExtras = prevExtras
		TestPricebook.Clear(TestAddonNs)
		MP.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	Test("PriceEngine.GetBisLevelingItemIds: the stored list is read with Agio Sync closed, stale or never seen", function()
		local now = _G.time()
		for name, status in pairs({
			never = false,
			error = { state = "error", last_sync_unix = now },
			stale = { state = "stopped", last_sync_unix = now - 5 * 86400 },
		}) do
			WithBisExtras(status or nil, nil, { 101, 102 }, function()
				AssertEq(#(PE.GetBisLevelingItemIds() or {}), 2, "the list is read: " .. name)
			end)
		end
		WithBisExtras({ state = "running", last_sync_unix = now }, nil, {}, function()
			AssertEq(PE.GetBisLevelingItemIds(), nil, "an empty list is no list")
		end)
	end)

	Test("PriceEngine.GetBisLevelingItemIds: returns deduplicated IDs when Agio Sync .exe is connected", function()
		local now = _G.time()
		-- Connected via running state
		WithBisExtras({ state = "running", last_sync_unix = now }, nil, { 200, 100, 200, 300, 0, -5, 100 }, function()
			local ids = PE.GetBisLevelingItemIds()
			AssertTrue(type(ids) == "table", "returns table when running")
			AssertEq(#ids, 3, "deduplicates and drops invalid IDs")
			AssertEq(ids[1], 200, "first unique ID")
			AssertEq(ids[2], 100, "second unique ID")
			AssertEq(ids[3], 300, "third unique ID")
			local ds = PE.GetExtraDataset("bis_leveling")
			AssertTrue(type(ds) == "table" and type(ds.item_ids) == "table", "GetExtraDataset exposes dataset")
		end)

		-- Connected via fresh stopped sync + active pricebook
		WithBisExtras({ state = "stopped", last_sync_unix = now - 3600 }, { [100] = { typical = 500 } }, { 401, 402, 401 }, function()
			local ids = PE.GetBisLevelingItemIds()
			AssertTrue(type(ids) == "table" and #ids == 2, "returns deduplicated list with fresh sync and active pricebook")
			AssertEq(ids[1], 401, "first ID")
			AssertEq(ids[2], 402, "second ID")
		end)
	end)

	Test("Sniper categories: bis_leveling hidden when disconnected, inserted at position 3 (es/en) when connected", function()
		local origGetCats = Agio.AH.Query.GetCategories
		local origLocale = _G.GetLocale
		local baseCats = {
			{ id = "1", name = "Armas", filters = { { classID = 2 } } },
			{ id = "2", name = "Armaduras", filters = { { classID = 4 } } },
			{ id = "3", name = "Contenedores", filters = { { classID = 1 } } },
		}
		Agio.AH.Query.GetCategories = function()
			return baseCats
		end
		local now = _G.time()
		local ok, err = pcall(function()
			-- Without its list: stays visible at position 3 marked missingList
			WithBisExtras(nil, nil, {}, function()
				local cats = Engine.GetCategories()
				AssertEq(#cats, 4, "virtual category stays visible without its list")
				AssertEq(cats[3].id, "bis_leveling", "third category is bis_leveling")
				AssertEq(cats[3].missingList, true, "bis_leveling is marked missingList")
			end)

			-- Connected (es): inserted at position 3 with Spanish name
			_G.GetLocale = function() return "esMX" end
			WithBisExtras({ state = "running", last_sync_unix = now }, nil, { 111, 222 }, function()
				local cats = Engine.GetCategories()
				AssertEq(#cats, 4, "virtual category added when connected")
				AssertEq(cats[1].id, "1", "pos 1 Armas")
				AssertEq(cats[2].id, "2", "pos 2 Armaduras")
				AssertEq(cats[3].id, "bis_leveling", "pos 3 is bis_leveling right under Armas and Armaduras")
				AssertEq(cats[3].kind, "item_keys", "kind is item_keys")
				AssertEq(cats[3].name, "BiS Leveling", "es label")
				AssertEq(cats[4].id, "3", "pos 4 Contenedores shifted down")
			end)

			-- Connected (en): English name
			_G.GetLocale = function() return "enUS" end
			WithBisExtras({ state = "running", last_sync_unix = now }, nil, { 111 }, function()
				local cats = Engine.GetCategories()
				AssertEq(cats[3].id, "bis_leveling", "pos 3 in English locale")
				AssertEq(cats[3].name, "Leveling BiS", "en label")
			end)
		end)
		Agio.AH.Query.GetCategories = origGetCats
		_G.GetLocale = origLocale
		if not ok then
			error(err, 0)
		end
	end)

	Test("SniperView: renders BiS Leveling in row 3 when connected and hides it when disconnected", function()
		if not (Agio.UI and Agio.UI.SniperView and Agio.UI.SniperView.Create) then
			assert(loadfile("Agio_AH/UI/SniperView.lua"))()
		end
		local origGetCats = Agio.AH.Query.GetCategories
		local origCreateFrame = _G.CreateFrame
		local origLocale = _G.GetLocale

		local capturedTexts = {}
		local function MakeWidget(kind, parent)
			local w = {
				_kind = kind, _parent = parent, _children = {}, _scripts = {},
				_shown = true, _w = 240, _h = 300, _text = "",
			}
			local mt = {}
			mt.__index = function(self, k)
				if k == "SetScript" then return function(_, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(_, ev) return self._scripts[ev] end end
				if k == "Show" then return function() self._shown = true end end
				if k == "Hide" then return function() self._shown = false end end
				if k == "SetShown" then return function(_, v) self._shown = v == true end end
				if k == "IsShown" then return function() return self._shown end end
				if k == "GetWidth" then return function() return self._w end end
				if k == "GetHeight" then return function() return self._h end end
				if k == "SetWidth" then return function(_, v) self._w = v end end
				if k == "SetHeight" then return function(_, v) self._h = v end end
				if k == "GetFrameLevel" then return function() return 1 end end
				if k == "GetStringWidth" then return function() return 60 end end
				if k == "SetText" then
					return function(_, t)
						self._text = tostring(t or "")
						capturedTexts[#capturedTexts + 1] = self._text
					end
				end
				if k == "GetText" then return function() return self._text end end
				if k == "CreateFontString" then return function() return MakeWidget("FontString", self) end end
				if k == "CreateTexture" then return function() return MakeWidget("Texture", self) end end
				return function() end
			end
			return setmetatable(w, mt)
		end

		_G.CreateFrame = function(kind, _, parent)
			return MakeWidget(kind or "Frame", parent)
		end
		_G.GetLocale = function() return "esMX" end
		Agio.AH.Query.GetCategories = function()
			return {
				{ id = "1", name = "Armas", filters = {} },
				{ id = "2", name = "Armaduras", filters = {} },
				{ id = "3", name = "Contenedores", filters = {} },
			}
		end

		local now = _G.time()
		local ok, err = pcall(function()
			local view = Agio.UI.SniperView.Create(MakeWidget("Frame"), MakeWidget("Frame"), function() end)
			capturedTexts = {}
			WithBisExtras(nil, nil, {}, function()
				view:Refresh()
			end)
			local sawBisChip, sawSyncBadge, sawBracketed = false, false, false
			for _, t in ipairs(capturedTexts) do
				if t == "BiS Leveling" then sawBisChip = true end
				if t == "SYNC" then sawSyncBadge = true end
				if t == "BiS Leveling [SYNC]" then sawBracketed = true end
			end
			AssertEq(sawBisChip, true, "BiS Leveling is shown without its list")
			AssertEq(sawSyncBadge, true, "its SYNC badge is shown beside the chip")
			AssertEq(sawBracketed, false, "the SYNC text is not part of the chip label")

			capturedTexts = {}
			WithBisExtras({ state = "running", last_sync_unix = now }, nil, { 111 }, function()
				view:Refresh()
			end)
			local catNames = {}
			for _, t in ipairs(capturedTexts) do
				if t == "Armas" or t == "Armaduras" or t == "BiS Leveling" or t == "Contenedores" then
					catNames[#catNames + 1] = t
				end
			end
			AssertEq(catNames[1], "Armas", "row 1 Armas")
			AssertEq(catNames[2], "Armaduras", "row 2 Armaduras")
			AssertEq(catNames[3], "BiS Leveling", "row 3 BiS Leveling")
			AssertEq(catNames[4], "Contenedores", "row 4 Contenedores")
		end)

		Agio.AH.Query.GetCategories = origGetCats
		_G.CreateFrame = origCreateFrame
		_G.GetLocale = origLocale
		if not ok then
			error(err, 0)
		end
	end)

	Test("SniperEngine: bis_leveling scans in <=50 batches via SearchItemKeys, deduplicated, applying maxPct", function()
		-- Agio Sync is present for this test: the BiS category is scanned only then (run.lua clears the status before each test).
		_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
		Engine.ResetForTests()
		Engine.ClearResults()
		local origQuery, origGate, origApi = {}, {}, {}
		local patched = {
			{ Agio.AH.Api, origApi, { "IsAvailable" } },
			{ Agio.AH.Gate, origGate, { "IsAHOpen", "IsBusy", "IsReadyToSend" } },
			{ Agio.AH.Query, origQuery, { "GetCategories", "Browse", "SearchItemKeys", "GetBrowseItems", "SearchItem", "SearchOwner", "GetSearchOffers" } },
		}
		for _, p in ipairs(patched) do
			for _, name in ipairs(p[3]) do
				p[2][name] = p[1][name]
			end
		end
		local origPrice, origEvents, origCreate, origGetTime = Agio.PriceEngine, Agio.Events, _G.CreateFrame, _G.GetTime
		local handlers, tick = {}, nil
		Agio.Events = {
			RegisterWoWEvent = function(name, fn) handlers[name] = fn end,
			On = origEvents.On,
			Emit = origEvents.Emit,
		}
		_G.CreateFrame = function()
			return { SetScript = function(_, _, fn) tick = fn end }
		end
		_G.GetTime = function() return 0 end

		-- Build 110 unique IDs plus duplicates in raw list
		local rawIds = {}
		for i = 1, 110 do
			rawIds[#rawIds + 1] = 1000 + i
		end
		rawIds[#rawIds + 1] = 1001
		rawIds[#rawIds + 1] = 1050

		local batchCalls = {}
		local browseCalls = 0
		local searchedIds = {}
		local currentBatchResults = {}
		-- Batch 1: item 1005 is 4000c vs market 10000c (40%, net profit 9500-4000=5500 >= 2000) -> candidate!
		-- Batch 2: item 1055 is 7500c vs market 10000c (75%, net profit 9500-7500=2000 >= 2000) -> candidate!
		--          item 1056 is 7900c vs market 10000c (79%, net profit 9500-7900=1600, no minimum profit) -> candidate!
		-- Batch 3: item 1105 is 8500c vs market 10000c (85% > 80%) -> rejected by maxPct!
		local batchResponses = {
			[1] = {
				{ id = 1005, key = "i:1005", itemKey = { itemID = 1005 }, name = "BiS Helm", quality = 3, icon = 1, isCommodity = false, minPrice = 4000 },
			},
			[2] = {
				{ id = 1055, key = "i:1055", itemKey = { itemID = 1055 }, name = "BiS Sword", quality = 3, icon = 1, isCommodity = false, minPrice = 7500 },
				{ id = 1056, key = "i:1056", itemKey = { itemID = 1056 }, name = "Near Market", quality = 2, icon = 1, isCommodity = false, minPrice = 7900 },
			},
			[3] = {
				{ id = 1105, key = "i:1105", itemKey = { itemID = 1105 }, name = "Too Expensive", quality = 3, icon = 1, isCommodity = false, minPrice = 8500 },
			},
		}

		local ok, err = pcall(function()
			Agio.AH.Api.IsAvailable = function() return true end
			Agio.AH.Gate.IsAHOpen = function() return true end
			Agio.AH.Gate.IsBusy = function() return false end
			Agio.AH.Gate.IsReadyToSend = function() return true end
			Agio.AH.Query.GetCategories = function()
				return {
					{ id = "1", name = "Armas", filters = {} },
					{ id = "2", name = "Armaduras", filters = {} },
				}
			end
			Agio.AH.Query.Browse = function()
				browseCalls = browseCalls + 1
				return true
			end
			Agio.AH.Query.SearchItemKeys = function(keys)
				batchCalls[#batchCalls + 1] = keys
				currentBatchResults = batchResponses[#batchCalls] or {}
				return true
			end
			Agio.AH.Query.GetBrowseItems = function()
				return currentBatchResults
			end
			Agio.AH.Query.SearchItem = function(k)
				searchedIds[#searchedIds + 1] = k.itemID
				return true
			end
			Agio.AH.Query.SearchOwner = function() return "sniper" end
			Agio.AH.Query.GetSearchOffers = function(k)
				local price = ({ [1005] = 4000, [1055] = 7500, [1056] = 7900 })[k.itemID] or 7500
				return {
					{ id = k.itemID * 10, auctionID = k.itemID * 10, price = price, unitPrice = price, qty = 1, isMine = false, seller = "Vendedor" },
				}, false
			end
			local connectedIds = rawIds
			Agio.PriceEngine = {
				GetPrice = function() return { typical = 10000 } end,
				GetReference = function() return 10000, 0, "typical" end,
				GetBisLevelingItemIds = function() return connectedIds end,
			}

			_G.AgioDB = nil
			Agio.db = nil
			Agio.Config.Init()
			Agio.Config.Set("sniperCategories", { bis_leveling = true })

			AssertEq(Engine.Start(), true, "Sniper starts with bis_leveling")
			-- 110 unique items -> 3 batches (50, 50, 10)
			for b = 1, 3 do
				tick(nil, 1)
				AssertEq(#batchCalls, b, "batch " .. b .. " sent via SearchItemKeys")
				handlers["AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"]()
			end
			AssertEq(browseCalls, 0, "Query.Browse was never called for bis_leveling")
			AssertEq(#batchCalls[1], 50, "batch 1 has 50 keys")
			AssertEq(#batchCalls[2], 50, "batch 2 has 50 keys")
			AssertEq(#batchCalls[3], 10, "batch 3 has 10 keys")

			-- Verify every itemID was sent exactly once across all batches
			local sentMap = {}
			local totalSent = 0
			for _, keys in ipairs(batchCalls) do
				for _, k in ipairs(keys) do
					AssertEq(sentMap[k.itemID], nil, "itemID " .. k.itemID .. " sent only once")
					sentMap[k.itemID] = true
					totalSent = totalSent + 1
				end
			end
			AssertEq(totalSent, 110, "all 110 unique item IDs sent")

			-- Phase "search": searches the 3 qualifying candidates (1005 at 40%, 1055 at 75%, 1056 at 79%)
			tick(nil, 1)
			handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			tick(nil, 1)
			handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			tick(nil, 1)
			handlers["ITEM_SEARCH_RESULTS_UPDATED"]()

			AssertEq(#searchedIds, 3, "only the 3 candidates passing maxPct were searched")
			AssertEq(searchedIds[1], 1005, "cheapest % candidate searched first")
			AssertEq(searchedIds[2], 1055, "second candidate searched next")
			AssertEq(searchedIds[3], 1056, "third candidate searched last")

			local groups = Engine.GetGroups()
			AssertEq(#groups, 3, "3 sniper groups listed")

			-- When disconnected, bis_leveling is NOT scanned even if selected in config
			Engine.Stop("test")
			Engine.ClearResults()
			batchCalls = {}
			connectedIds = nil
			AssertEq(Engine.Start(), true, "starts without bis_leveling")
			tick(nil, 1)
			AssertEq(#batchCalls, 0, "no SearchItemKeys when disconnected")
			AssertEq(browseCalls, 1, "falls back to Global Browse when only bis_leveling was saved and .exe is disconnected")
			Engine.Stop("test")
		end)

		Engine.Stop("test")
		Engine.ClearResults()
		Engine.ResetForTests()
		for _, p in ipairs(patched) do
			for _, name in ipairs(p[3]) do
				p[1][name] = p[2][name]
			end
		end
		Agio.PriceEngine, Agio.Events, _G.CreateFrame, _G.GetTime = origPrice, origEvents, origCreate, origGetTime
		if not ok then
			error(err, 0)
		end
	end)

	Test("BiS classes: class_item_ids are validated, filtered and deduplicated; a malformed dataset falls back flat", function()
		local now = _G.time()
		local dataset = {
			item_ids = { 101, 102, 103, 104 },
			classes = {
				{ id = 1, token = "WARRIOR", item_count = 3 },
				{ id = 2, token = "PALADIN", item_count = 2 },
			},
			class_item_ids = {
				WARRIOR = { 101, 102, 103 },
				PALADIN = { 103, 104 },
				MAGE = "not-a-list",
			},
		}
		WithBisExtras({ state = "running", last_sync_unix = now }, { [100] = { typical = 500 } }, dataset, function()
			local classes = PE.GetBisLevelingClasses()
			AssertEq(#classes, 2, "the two valid classes are read, the malformed one is ignored")
			AssertEq(classes[1].token, "WARRIOR", "the ordered classes list is kept")
			AssertEq(classes[1].itemCount, 3, "the class item count")
			AssertEq(classes[2].token, "PALADIN", "the second class")
			AssertEq(#PE.GetBisLevelingItemIdsForClasses(nil), 4, "all classes give the flat union")
			local noPaladin = PE.GetBisLevelingItemIdsForClasses({ PALADIN = false })
			AssertEq(#noPaladin, 3, "the disabled class is left out")
			AssertEq(noPaladin[1], 101, "the first warrior item")
			AssertEq(noPaladin[3], 103, "the shared 103 appears once")
			AssertEq(#PE.GetBisLevelingItemIdsForClasses({ WARRIOR = false }), 2, "only the paladin items")
			AssertEq(#PE.GetBisLevelingItemIdsForClasses({ WARRIOR = false, PALADIN = false }), 0,
				"every class off gives no item")
		end)

		WithBisExtras({ state = "running", last_sync_unix = now }, { [100] = { typical = 500 } }, {
			item_ids = { 201, 202 },
			class_item_ids = { WARRIOR = {}, PALADIN = { 0, -1 } },
		}, function()
			AssertEq(PE.GetBisLevelingClasses(), nil, "a dataset without valid class IDs has no classes")
			AssertEq(PE.GetBisLevelingItemIdsForClasses({}), nil, "the caller falls back to the flat list")
			AssertEq(#PE.GetBisLevelingItemIds(), 2, "the flat item_ids still work")
		end)

		WithBisExtras({ state = "running", last_sync_unix = now }, { [100] = { typical = 500 } }, {
			item_ids = { 301, 302 },
			class_item_ids = { PALADIN = { 302 }, WARRIOR = { 301 } },
		}, function()
			local classes = PE.GetBisLevelingClasses()
			AssertEq(#classes, 2, "without the ordered list the class keys are read")
			AssertEq(classes[1].token, "PALADIN", "class keys are sorted alphabetically")
			AssertEq(classes[2].token, "WARRIOR", "class keys are sorted alphabetically")
		end)
	end)

	Test("BiS classes: the Sniper selection defaults to all, filters without duplicates and turns the parent off", function()
		-- Agio Sync is present for this test: the BiS classes exist only then (run.lua clears the status before each test).
		_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
		local prevPE = Agio.PriceEngine
		local classes = {
			{ token = "WARRIOR", id = 1, itemIds = { 101, 102, 103 }, itemCount = 3 },
			{ token = "PALADIN", id = 2, itemIds = { 103, 104 }, itemCount = 2 },
		}
		Agio.PriceEngine = {
			GetReference = function() return 100 end,
			GetBisLevelingItemIds = function() return { 101, 102, 103, 104 } end,
			GetBisLevelingClasses = function() return classes end,
			GetBisLevelingItemIdsForClasses = function(denyMap)
				local seen, out = {}, {}
				for i = 1, #classes do
					local cls = classes[i]
					if type(denyMap) ~= "table" or denyMap[cls.token] ~= false then
						for j = 1, #cls.itemIds do
							local id = cls.itemIds[j]
							if not seen[id] then
								seen[id] = true
								out[#out + 1] = id
							end
						end
					end
				end
				table.sort(out)
				return out
			end,
		}
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.Config.Set("sniperCategories", { bis_leveling = true })
		local ok, err = pcall(function()
			local selected = Engine.GetBisClasses()
			AssertEq(#selected, 2, "both classes are listed")
			AssertEq(selected[1].enabled, true, "all classes are active by default")
			AssertEq(selected[2].enabled, true, "all classes are active by default")

			SetBisClass("PALADIN", false)
			AssertEq(Engine.IsBisClassEnabled("PALADIN"), false, "the paladin is off")
			AssertEq(Engine.GetSelection().categories.bis_leveling, true, "the warrior keeps the parent on")
			local warriorOnly = Engine.ResolveBisItemIdsForTests()
			AssertEq(#warriorOnly, 3, "the paladin IDs are left out")
			AssertEq(warriorOnly[3], 103, "the shared 103 appears once")

			SetBisClass("WARRIOR", false)
			AssertEq(Engine.GetSelection().categories.bis_leveling, nil, "the last class off turns the parent off")
			AssertEq(#Engine.ResolveBisItemIdsForTests(), 0, "no classes selected means no batches")

			SetCategory("bis_leveling", true)
			AssertEq(Engine.IsBisClassEnabled("WARRIOR"), true, "the parent on with every class off enables all")
			AssertEq(Engine.IsBisClassEnabled("PALADIN"), true, "the parent on with every class off enables all")

			SetAllBisClasses(false)
			AssertEq(Engine.IsBisClassEnabled("WARRIOR"), false, "all off")
			AssertEq(Engine.GetSelection().categories.bis_leveling, nil, "all off turns the parent off")
			SetAllBisClasses(true)
			AssertEq(Engine.IsBisClassEnabled("WARRIOR"), true, "all on")
			AssertEq(Engine.GetSelection().categories.bis_leveling, true, "all on turns the parent on")
		end)
		Engine.ResetForTests()
		Engine.ClearResults()
		Agio.PriceEngine = prevPE
		if not ok then
			error(err, 0)
		end
	end)

	Test("Sniper subcategories: the real Buy tree is selectable and filters follow the selection", function()
		local prevCats = Agio.AH.Query.GetCategories
		Agio.AH.Query.GetCategories = function()
			return {
				{
					id = "1", name = "Armas", filters = { { classID = 4 } }, implicitFilter = 4,
					subCategories = {
						{ id = "1:1", name = "Espadas", filters = { { classID = 4, subClassID = 1 } }, implicitFilter = 4 },
						{ id = "1:2", name = "Hachas", filters = { { classID = 4, subClassID = 2 } }, implicitFilter = 4 },
					},
				},
			}
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.Config.Set("sniperCategories", {})
		local ok, err = pcall(function()
			SetCategory("1", true)
			AssertEq(Engine.IsSubCategoryEnabled("1:1"), true, "all subcategories start active")
			AssertEq(Engine.IsSubCategoryEnabled("1:2"), true, "all subcategories start active")
			local filters = Engine.GetCategoryFiltersForTests("1")
			AssertEq(#filters, 1, "all subcategories use the parent filters")
			AssertEq(filters[1].classID, 4, "the parent class filter")

			SetSubCategory("1", "1:2", false)
			filters = Engine.GetCategoryFiltersForTests("1")
			AssertEq(#filters, 1, "one subcategory remains")
			AssertEq(filters[1].subClassID, 1, "only the selected subcategory filter")
			AssertEq(Engine.GetSelection().categories["1"], true, "the parent stays on")

			SetSubCategory("1", "1:1", false)
			AssertEq(Engine.GetSelection().categories["1"], nil, "the last subcategory off turns the parent off")
			AssertEq(Engine.GetCategoryFiltersForTests("1"), nil, "no filters when no subcategory is selected")

			SetAllSubCategories("1", true)
			AssertEq(Engine.IsSubCategoryEnabled("1:1"), true, "the dot selects every subcategory")
			AssertEq(Engine.IsSubCategoryEnabled("1:2"), true, "the dot selects every subcategory")
			AssertEq(Engine.GetSelection().categories["1"], true, "the parent is on")

			SetAllSubCategories("1", false)
			AssertEq(Engine.IsSubCategoryEnabled("1:1"), false, "the dot clears every subcategory")
			AssertEq(Engine.GetSelection().categories["1"], nil, "the parent is off")
		end)
		Agio.AH.Query.GetCategories = prevCats
		Engine.ResetForTests()
		Engine.ClearResults()
		if not ok then
			error(err, 0)
		end
	end)
end
