-- Offline tests for the generic auction API (Agio.AuctionApi) and its bridge (Agio.AuctionatorBridge).
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/auctionator_bridge.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Bridge = Agio.AuctionatorBridge
	local Api = Agio.AuctionApi
	local SURFACE = Bridge.SURFACE_NAME

	local function WithCleanState(fn)
		local prevSurface = _G[SURFACE]
		local prevCAddOns = _G.C_AddOns
		local prevIsAddOnLoaded = _G.IsAddOnLoaded
		local prevCItem = _G.C_Item
		local prevGetPrice = Agio.PriceEngine.GetPrice
		local prevGetRef = Agio.PriceEngine.GetReference
		local prevGetVendorInfo = Agio.PriceEngine.GetVendorInfo
		local prevScanner = Agio.AuctionScanner
		local prevCatalog = Agio.ItemCatalog
		local prevAH = Agio.UI and Agio.UI.AHFrame
		local prevQuick = Agio.UI and Agio.UI.QuickBuyList
		local prevAgioDB = _G.AgioDB
		local prevDB = Agio.db

		local ok, err = pcall(fn)

		_G[SURFACE] = prevSurface
		_G.C_AddOns = prevCAddOns
		_G.IsAddOnLoaded = prevIsAddOnLoaded
		_G.C_Item = prevCItem
		Agio.PriceEngine.GetPrice = prevGetPrice
		Agio.PriceEngine.GetReference = prevGetRef
		Agio.PriceEngine.GetVendorInfo = prevGetVendorInfo
		Agio.AuctionScanner = prevScanner
		Agio.ItemCatalog = prevCatalog
		if Agio.UI then
			Agio.UI.AHFrame = prevAH
			Agio.UI.QuickBuyList = prevQuick
		end
		_G.AgioDB = prevAgioDB
		Agio.db = prevDB
		Api.ClearListenersForTests()
		if not (type(prevSurface) == "table" and envIsRealSurface(prevSurface)) then
			Bridge.Install()
		end
		if not ok then
			error(err, 0)
		end
	end

	function envIsRealSurface(surface)
		local api = type(surface) == "table" and type(surface.API) == "table" and surface.API.v1 or nil
		return api ~= nil and api._isAgioBridge ~= true
	end

	Test("AuctionatorBridge: Install creates the compatibility surface and resolves price data", function()
		WithCleanState(function()
			_G[SURFACE] = nil
			local installed = Bridge.Install()
			AssertEq(installed, true, "Install returns true when no other implementation exists")
			local surface = _G[SURFACE]
			AssertTrue(surface ~= nil and surface.API ~= nil and surface.API.v1 ~= nil, "API surface created")
			local v1 = surface.API.v1
			AssertEq(v1._isAgioBridge, true, "bridge marker set")

			local seenKeys = {}
			Agio.PriceEngine.GetReference = function(key)
				seenKeys[#seenKeys + 1] = key
				if key == "i:13468" then
					return 52000, 0
				elseif key == "i:2589" then
					return 450, 3
				elseif key == "i:777" then
					return 999, 1
				end
				return nil, nil
			end
			Agio.PriceEngine.GetVendorInfo = function(key)
				if key == "i:13468" then
					return { sell = 2500, buy = 10000 }
				elseif key == "i:2589" then
					return { sell = 0, buy = 0 }
				end
				return { sell = 0, buy = 0 }
			end

			local link13468 = "|cffffffff|Hitem:13468::::::::60:::::::|h[Black Lotus]|h|r"
			AssertEq(v1.GetAuctionPriceByItemID("TestCaller", 13468), 52000, "the latest lowest price")
			AssertEq(seenKeys[#seenKeys], "i:13468", "queried PriceEngine with i:13468")
			AssertEq(v1.GetAuctionPriceByItemLink("TestCaller", link13468), 52000, "extracts itemID from itemLink")
			AssertEq(v1.GetAuctionPriceByItemID("TestCaller", 2589), 450, "price of a second item")
			AssertEq(v1.GetAuctionPriceByItemID("TestCaller", 99999), nil, "nil when no positive price exists")

			AssertEq(v1.GetAuctionAgeByItemID("TestCaller", 13468), 0, "returns the age of the reference price (0)")
			AssertEq(v1.GetAuctionAgeByItemID("TestCaller", 2589), 3, "returns the age in days")
			AssertEq(v1.GetAuctionAgeByItemLink("TestCaller", link13468), 0, "age by itemLink delegates to itemID")
			AssertEq(v1.GetAuctionAgeByItemID("TestCaller", 99999), nil, "nil age when unknown")

			AssertEq(v1.GetVendorPriceByItemID("TestCaller", 13468), 2500, "returns positive vendor sell price")
			AssertEq(v1.GetVendorPriceByItemLink("TestCaller", link13468), 2500, "vendor by itemLink delegates to itemID")
			AssertEq(v1.GetVendorPriceByItemID("TestCaller", 2589), nil, "returns nil when vendor sell is 0")

			AssertEq(v1.GetDisenchantPriceByItemID("TestCaller", 13468), nil, "disenchant by itemID returns nil")
			AssertEq(v1.GetDisenchantPriceByItemLink("TestCaller", link13468), nil, "disenchant by itemLink returns nil")

			_G.C_Item = {
				GetItemInfoInstant = function(name)
					if name == "Black Lotus" then
						return 13468
					end
					return nil
				end,
			}
			AssertEq(v1.GetAuctionPriceByItemLink("TestCaller", "Black Lotus"), 52000, "resolves a bare item name through the client")
		end)
	end)

	Test("AuctionatorBridge: the full scan surface delegates to the scanner", function()
		WithCleanState(function()
			_G[SURFACE] = nil
			Bridge.Install()
			local started = 0
			local can = true
			Agio.AuctionScanner = {
				CanFullScan = function()
					return can, can and 0 or 600
				end,
				StartFullScan = function()
					started = started + 1
					return can, can and 0 or 600
				end,
			}
			local ref = _G[SURFACE].State and _G[SURFACE].State.FullScanFrameRef
			AssertTrue(ref ~= nil, "State.FullScanFrameRef exists")
			AssertEq(ref:CanInitiate(), true, "CanInitiate follows CanFullScan")
			can = false
			AssertEq(ref:CanInitiate(), false, "CanInitiate is false while the scan is blocked")
			local startedBlocked, errBlocked = pcall(ref.InitiateScan, ref)
			AssertEq(startedBlocked, false, "InitiateScan raises when the scan cannot start")
			AssertTrue(tostring(errBlocked):find("600", 1, true) ~= nil, "the refusal keeps the reason in the error")
			AssertEq(started, 1, "the scanner was asked once while blocked")
			can = true
			AssertEq(ref:InitiateScan(), true, "InitiateScan starts the full scan")
			AssertEq(started, 2, "the scanner started the scan")
		end)
	end)

	Test("AuctionatorBridge: RegisterForDBUpdate fires only when a Full Scan is done", function()
		WithCleanState(function()
			_G[SURFACE] = nil
			Bridge.Install()
			local api = _G[SURFACE].API.v1
			local calls = 0
			api.RegisterForDBUpdate("TestCaller", function()
				calls = calls + 1
			end)
			api.RegisterForDBUpdate("TestCaller", "not-a-function")

			Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 10 })
			AssertEq(calls, 1, "callback invoked on a scan that read the list")

			for _, outcome in ipairs({ "cancelled", "failed", "timeout", "empty" }) do
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = outcome, items = 0 })
			end
			AssertEq(calls, 1, "a scan that wrote nothing announces no update")

			Agio.Events.Emit("PRICE_HISTORY_CHANGED")
			AssertEq(calls, 1, "loading the price history announces no update")
		end)
	end)

	Test("AuctionatorBridge: skips and preserves another loaded implementation", function()
		WithCleanState(function()
			local realFn = function() return 12345 end
			local realV1 = { GetAuctionPriceByItemID = realFn }
			_G[SURFACE] = { API = { v1 = realV1 } }

			local installed = Bridge.Install()
			AssertEq(installed, false, "Install returns false when another implementation exists")
			AssertEq(_G[SURFACE].API.v1, realV1, "the other v1 table is not overwritten")
			AssertEq(_G[SURFACE].API.v1.GetAuctionPriceByItemID, realFn, "its method is untouched")
			AssertEq(_G[SURFACE].API.v1._isAgioBridge, nil, "no bridge marker added to the other table")

			_G[SURFACE] = nil
			_G.C_AddOns = {
				IsAddOnLoaded = function(name)
					return name == SURFACE
				end,
			}
			local installedWhenLoaded = Bridge.Install()
			AssertEq(installedWhenLoaded, false, "Install returns false when another add-on owns the surface")
			AssertEq(_G[SURFACE], nil, "does not create the surface when another add-on owns it")
		end)
	end)

	Test("AuctionatorBridge: search methods drive the Auction House window and shopping lists", function()
		WithCleanState(function()
			_G[SURFACE] = nil
			Bridge.Install()
			local api = _G[SURFACE].API.v1
			local shownItems, searchedTexts = {}, {}
			Agio.UI.AHFrame = {
				ShowBuyItem = function(id)
					shownItems[#shownItems + 1] = id
					return true
				end,
				SearchText = function(text)
					searchedTexts[#searchedTexts + 1] = text
					return true
				end,
			}
			Agio.ItemCatalog = {
				FindByName = function(name)
					if name == "Black Lotus" then
						return 13468
					end
					return nil
				end,
				SearchNames = function()
					return {}
				end,
			}
			AssertEq(api.MultiSearchAdvanced("TestCaller", { { searchString = "Black Lotus", isExact = true, quantity = 2 } }), true,
				"MultiSearchAdvanced handles an exact term")
			AssertEq(shownItems[1], 13468, "the exact term selects the resolved item in the Buy tab")
			AssertEq(api.MultiSearchAdvanced("TestCaller", { { searchString = "Unknown Herb", isExact = false } }), true,
				"MultiSearchAdvanced falls back to a text search")
			AssertEq(searchedTexts[1], "Unknown Herb", "the text search receives the term")

			local converted = api.ConvertToSearchString("TestCaller", { searchString = "Black Lotus", isExact = true, quantity = 2 })
			AssertEq(converted, "\"Black Lotus\"|2", "ConvertToSearchString quotes exact names and keeps the quantity")

			_G.AgioDB = {}
			Agio.db = nil
			Agio.Config.Init()
			local okCreate, created, createErr = pcall(api.CreateShoppingList, "TestCaller", "Caller List", { converted, "Unknown Herb" })
			AssertEq(okCreate, true, "CreateShoppingList accepts converted terms")
			AssertEq(created, true, "CreateShoppingList reports success")
			AssertTrue(createErr == nil, "CreateShoppingList reports no error")
			local lists = Agio.db.shoppingLists or {}
			local list
			for i = 1, #lists do
				if lists[i].name == "Caller List" then
					list = lists[i]
				end
			end
			AssertTrue(list ~= nil, "the list is stored")
			AssertEq(list.items[1] and list.items[1].id, 13468, "the exact term resolves to its item id")
			AssertEq(list.items[1] and list.items[1].want, 2, "the quantity becomes the wanted units")
			local unresolved = list.groups[1] and list.groups[1].items[1]
			AssertEq(unresolved and unresolved.term, "Unknown Herb", "an unresolved term is kept as a text record")

			local activated = nil
			Agio.UI.QuickBuyList = {
				SetActiveList = function(id) activated = id; return true end,
				Show = function() end,
			}
			AssertEq(api.MultiSearch("TestCaller", { "Black Lotus" }), true, "MultiSearch creates and focuses a list")
			AssertTrue(activated ~= nil, "the new shopping list becomes the active list")
			AssertEq(api.DeleteShoppingList("TestCaller", "TestCaller"), true, "DeleteShoppingList removes it")
			AssertEq(api.MultiSearchAdvanced("TestCaller", {}), false, "an empty search list is not handled")
		end)
	end)

	Test("AuctionatorBridge: EventBus and IncrementalScan publish ScanComplete rows", function()
		WithCleanState(function()
			local prevScope = Agio.MarketProvider.GetActiveRegionRuleset
			local prevGetCurrent = Agio.Characters.GetCurrent
			local prevCTimer = rawget(_G, "C_Timer")
			local okTest, errTest = pcall(function()
				_G[SURFACE] = nil
				Bridge.Install()

				local surface = _G[SURFACE]
				AssertTrue(type(surface.EventBus) == "table" and surface.EventBus._isAgioBridge == true,
					"Auctionator.EventBus installed with bridge marker")
				AssertEq(surface.IncrementalScan and surface.IncrementalScan.Events and surface.IncrementalScan.Events.ScanComplete,
					"incremental_scan_complete", "IncrementalScan.Events.ScanComplete exposed")

				local scanEvent = surface.IncrementalScan.Events.ScanComplete
				local received = {}
				local listener = {
					ReceiveEvent = function(_, eventName, rows)
						received[#received + 1] = { eventName = eventName, rows = rows }
					end,
				}
				local bus = surface.EventBus
				AssertEq(bus:RegisterSource(listener, "CheapUpgrades"), bus, "RegisterSource returns EventBus")
				AssertEq(bus:Register(listener, { scanEvent, scanEvent }), bus, "Register returns EventBus without duplicating")
				bus:Fire("ManualSource", scanEvent, { { itemKey = { itemID = 42, itemSuffix = 0 }, minPrice = 100, totalQuantity = 1 } })
				AssertEq(#received, 1, "Register deduplicates identical listener for the same event")
				AssertEq(received[1].eventName, scanEvent, "ReceiveEvent receives the event name")
				AssertEq(received[1].rows[1].minPrice, 100, "ReceiveEvent receives the payload")

				AssertEq(bus:Unregister(listener, { scanEvent }), bus, "Unregister returns EventBus")
				bus:Fire("ManualSource", scanEvent, {})
				AssertEq(#received, 1, "Unregister stops future event delivery")

				-- Populate active house readings in HouseLatest (numeric, string, suffixed, and absence)
				local now = (type(_G.time) == "function" and _G.time()) or 1700000000
				_G.AgioDB = {}
				Agio.db = {
					houseLatest = {
						["us.normal.horde"] = {
							[13468] = "52000:" .. tostring(now),
							["i:2589"] = "450:" .. tostring(now + 1),
							["i:777:42"] = "9900:" .. tostring(now + 2),
							["i:999"] = "-:" .. tostring(now + 3),
						},
					},
				}
				Agio.HouseLatest.ResetForTests()
				Agio.MarketProvider.GetActiveRegionRuleset = function() return "us.normal" end
				Agio.Characters.GetCurrent = function() return { faction = "Horde" } end

				received = {}
				bus:Register(listener, { scanEvent })
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 3 })
				AssertEq(#received, 1, "FULL_SCAN_FINISHED (done) publishes ScanComplete")

				local byId = {}
				for i = 1, #received[1].rows do
					local r = received[1].rows[i]
					byId[r.itemKey.itemID] = r
				end
				AssertEq(#received[1].rows, 3, "absence entries are skipped when exporting rows")
				AssertEq(byId[13468].itemKey.itemSuffix, 0, "numeric key defaults itemSuffix to 0")
				AssertEq(byId[13468].minPrice, 52000, "numeric key minPrice matches")
				AssertEq(byId[13468].totalQuantity, 1, "numeric key totalQuantity is 1")
				AssertEq(byId[2589].itemKey.itemSuffix, 0, "i:<id> defaults itemSuffix to 0")
				AssertEq(byId[2589].minPrice, 450, "i:<id> minPrice matches")
				AssertEq(byId[777].itemKey.itemSuffix, 42, "i:<id>:<suffix> preserves suffix")
				AssertEq(byId[777].minPrice, 9900, "i:<id>:<suffix> minPrice matches")
				AssertEq(byId[999], nil, "absence record is not exported")

				-- Non-done scan does not publish
				Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "cancelled", items = 0 })
				AssertEq(#received, 1, "cancelled scan does not publish ScanComplete")

				-- Opening the Auction House announces nothing, at once or deferred
				local scheduled = {}
				_G.C_Timer = {
					After = function(_, fn)
						scheduled[#scheduled + 1] = fn
					end,
				}
				Agio.Events.FireWoWEventForTests("AUCTION_HOUSE_SHOW")
				for i = 1, #scheduled do
					scheduled[i]()
				end
				AssertEq(#received, 1, "AUCTION_HOUSE_SHOW does not publish ScanComplete")
			end)
			_G.C_Timer = prevCTimer
			Agio.MarketProvider.GetActiveRegionRuleset = prevScope
			Agio.Characters.GetCurrent = prevGetCurrent
			Agio.HouseLatest.ResetForTests()
			if not okTest then
				error(errTest, 0)
			end
		end)
	end)
end
