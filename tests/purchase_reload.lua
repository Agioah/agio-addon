-- Offline tests for the reload of a list after a confirmed purchase (AH_PURCHASE_SUCCEEDED). The purchase service runs for
-- real (commodity and item auction paths), the Buy and Sell views are built as in tests/ah_browse_retry.lua, and the
-- client is a fake: C_AuctionHouse records every search, and the reload timer (Buy.RELOAD_DELAY_SEC) is captured and run
-- by the test, never by the clock. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function() return 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local client, captured, clock, reloadTimers, views, bags
	local saved = {}

	-- The bags the Sell tab scans: its selection is the bag item it rebuilds from this list (RenderBags).
	local function SetBags(list)
		bags = list
	end

	-- Begins one test: a clean gate, an open window, a ready client and captures. Views of earlier tests are dropped by
	-- AH_CLOSED here and hidden by End, so they never answer a purchase of this file.
	local function Begin()
		saved.C_AuctionHouse, saved.C_Timer, saved.GetTime = _G.C_AuctionHouse, _G.C_Timer, _G.GetTime
		saved.CreateFrame = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		saved.ScanSellableBags = Agio.AH.Post.ScanSellableBags
		bags = {}
		Agio.AH.Post.ScanSellableBags = function() return bags end
		saved.Log, saved.Notify, saved.ShowModal = Agio.Log, Agio.Kit.Notify, Agio.Kit.ShowModal
		saved.RecordBuy = Agio.Accounting and Agio.Accounting.RecordBuy
		Agio.Events.Emit("AH_CLOSED")
		Agio.AH.Gate.SetAHOpen(true)
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Gate.ResetForTests()
		client = { ready = true, sent = {} }
		captured = { events = {}, toasts = {} }
		reloadTimers = {}
		views = {}
		clock = 1000
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return client.ready end,
			SendSearchQuery = function(itemKey)
				client.sent[#client.sent + 1] = { kind = "search", itemID = itemKey and itemKey.itemID }
			end,
			StartCommoditiesPurchase = function() end,
			ConfirmCommoditiesPurchase = function() end,
			PlaceBid = function(auctionID)
				client.sent[#client.sent + 1] = { kind = "bid", auctionID = auctionID }
			end,
			GetNumItemSearchResults = function() return 1 end,
			GetItemSearchResultInfo = function(_, index)
				if index == 1 then return { auctionID = 7, quantity = 2, buyoutAmount = 500 } end
				return nil
			end,
		}
		-- Only the reload timer is kept; the gate's own timers (busy timeout, park poll) are not run by these tests.
		_G.C_Timer = {
			After = function(sec, fn)
				if sec == Agio.AH.Buy.RELOAD_DELAY_SEC then
					reloadTimers[#reloadTimers + 1] = fn
				end
			end,
			NewTimer = function() return { Cancel = function() end } end,
		}
		_G.GetTime = function() return clock end
		Agio.Log = function(level, _, evt, msg, data)
			captured.events[#captured.events + 1] = { level = level, evt = evt, msg = tostring(msg or ""), data = data or {} }
		end
		Agio.Kit.Notify = function(message, kind) captured.toasts[#captured.toasts + 1] = { message = message, kind = kind } end
		Agio.Kit.ShowModal = function() end
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = function() end
		end
	end

	-- Ends one test: the views built by it are hidden (they stay registered for the events of later tests), and the
	-- clients, clocks and captures are restored.
	local function End()
		Agio.Events.Emit("AH_CLOSED")
		for i = 1, #views do
			views[i]:Hide()
		end
		Agio.AH.Gate.ResetForTests()
		_G.C_AuctionHouse, _G.C_Timer, _G.GetTime = saved.C_AuctionHouse, saved.C_Timer, saved.GetTime
		_G.CreateFrame = saved.CreateFrame
		Agio.AH.Post.ScanSellableBags = saved.ScanSellableBags
		Agio.Log, Agio.Kit.Notify, Agio.Kit.ShowModal = saved.Log, saved.Notify, saved.ShowModal
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = saved.RecordBuy
		end
	end

	-- Runs a test body between Begin and End, and restores the client even when the body fails.
	local function Scenario(fn)
		return function()
			Begin()
			local ok, err = pcall(fn)
			End()
			assert(ok, err)
		end
	end

	-- Runs the reload timers that are pending (the coalescing window has passed).
	local function RunReloads()
		local pending = reloadTimers
		reloadTimers = {}
		for i = 1, #pending do
			pending[i]()
		end
	end

	local function Events(evt)
		local out = {}
		for i = 1, #captured.events do
			if captured.events[i].evt == evt then out[#out + 1] = captured.events[i] end
		end
		return out
	end

	local function Last(evt)
		local list = Events(evt)
		return list[#list]
	end

	-- Searches the client was sent for one item.
	local function Searches(itemID)
		local n = 0
		for i = 1, #client.sent do
			if client.sent[i].kind == "search" and client.sent[i].itemID == itemID then n = n + 1 end
		end
		return n
	end

	local function Item(id)
		return { key = "i:" .. id, id = id, itemKey = { itemID = id }, name = "Item " .. id, offers = {}, quality = 1 }
	end

	local function BagItem(id)
		return {
			key = "i:" .. id, id = id, itemKey = { itemID = id }, name = "Item " .. id,
			bagQty = 5, count = 5, maxStack = 20, offers = {}, quality = 1,
		}
	end

	local function NewBuy()
		local root = Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		views[#views + 1] = root
		return root
	end

	local function NewSell()
		local root = Agio.UI.SellView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
		root:SetShown(true) -- the Sell tab is on screen
		views[#views + 1] = root
		return root
	end

	-- A commodity purchase of `itemID` that the server confirms: the quote is asked, confirmed, then succeeds.
	local function CommoditySucceeds(itemID)
		AssertEq(Agio.AH.Buy.StartCommodity(itemID, 1, 100, nil, function() end, nil, "Item"), true, "the commodity purchase starts")
		Agio.AH.Buy.HandleCommodityPrice(100, 100)
		AssertEq(Agio.AH.Buy.ConfirmCommodity(itemID, 1), true, "the commodity confirm is sent")
		Agio.AH.Buy.OnCommodityPurchaseSucceeded()
	end

	Test("Purchase reload: a commodity success reloads the selected Buy item once, through a coalesced timer", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990001))
		CommoditySucceeds(990001)
		AssertEq(#client.sent, 0, "no search at the success itself: the reload waits for its timer")
		RunReloads()
		AssertEq(Searches(990001), 1, "exactly one search for the selected item")
		AssertEq(#client.sent, 1, "and nothing else")
		local e = Last("purchase.reload")
		AssertTrue(e ~= nil, "purchase.reload is logged")
		AssertEq(e.level, "info", "purchase.reload is info")
		AssertEq(e.data.tab, "buy", "tab is buy")
		AssertEq(e.data.itemKey, "i:990001", "itemKey names the item")
		AssertEq(e.data.reason, "success", "reason is success")
	end))

	Test("Purchase reload: an item auction won reloads the selected Buy item once", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990002))
		local offer = {
			auctionID = 7, itemID = 990002, itemKey = { itemID = 990002 },
			qty = 2, price = 500, unitPrice = 250, searchIndex = 1, hasBuyout = true,
		}
		AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:990002", "Item 990002", 2, offer), true, "the buyout is sent")
		Agio.AH.Buy.OnItemPurchaseCompleted(7)
		AssertEq(#client.sent, 1, "only the bid so far: the reload waits for its timer")
		RunReloads()
		AssertEq(Searches(990002), 1, "one search for the selected item after the win")
		AssertEq(Last("purchase.reload").data.tab, "buy", "logged for the buy tab")
	end))

	Test("Purchase reload: two successes in a row coalesce into one search", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990003))
		CommoditySucceeds(990003)
		CommoditySucceeds(990003)
		RunReloads()
		AssertEq(Searches(990003), 1, "two quick successes make one search")
		AssertEq(#Events("purchase.reload"), 1, "one purchase.reload line")
	end))

	Test("Purchase reload: a failure or a price change never reloads the list, and R keeps blinking", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990004))
		AssertEq(Agio.AH.Buy.StartCommodity(990004, 1, 100, nil, function() end, nil, "Item"), true, "the purchase starts")
		Agio.AH.Buy.OnCommodityPurchaseFailed()
		RunReloads()
		AssertEq(Searches(990004), 0, "a failed purchase sends no search")
		AssertTrue(Agio.AH.Buy.IsListStale(), "the list is stale after a failure (R blinks)")

		AssertEq(Agio.AH.Buy.StartCommodity(990004, 1, 100, nil, function() end, nil, "Item"), true, "a second purchase starts")
		Agio.AH.Buy.HandleCommodityPrice(500, 500)
		RunReloads()
		AssertEq(Searches(990004), 0, "a price change above the ceiling sends no search")
		AssertEq(#Events("purchase.reload"), 0, "no purchase.reload is logged")
	end))

	Test("Purchase reload: a purchase is never parked, so the reload after a success goes out on its own timer, once", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990005))
		AssertEq(Agio.AH.Buy.StartCommodity(990005, 1, 100, nil, function() end, nil, "Item"), true, "the purchase starts")
		-- A purchase another part of the addon asks to park is refused at once: nothing waits in the player slot.
		local refused = nil
		Agio.AH.Gate.ParkUser("buy", Agio.Enums.PurchaseRefusal.THROTTLED, function()
			client.sent[#client.sent + 1] = { kind = "buy" }
			return true
		end, { onDrop = function(reason) refused = reason end })
		AssertEq(refused, Agio.Enums.PurchaseRefusal.THROTTLED, "the parked purchase is refused at once")
		AssertEq(#Events("user.park.refused_buy"), 1, "and logged as refused")
		AssertEq(#Events("user.park"), 0, "nothing is parked")
		Agio.AH.Buy.HandleCommodityPrice(100, 100)
		AssertEq(Agio.AH.Buy.ConfirmCommodity(990005, 1), true, "the commodity confirm is sent")
		Agio.AH.Buy.OnCommodityPurchaseSucceeded()
		RunReloads()
		AssertEq(Searches(990005), 1, "the reload searches the selected item once")
		AssertEq(#client.sent, 1, "and nothing else was sent: the refused purchase never is")
		AssertEq(client.sent[1].kind, "search", "the only request is the reload")
	end))

	Test("Purchase reload: a Sell-tab purchase reloads the selected Sell item once", Scenario(function()
		SetBags({ BagItem(990007) })
		local sell = NewSell()
		sell:SelectItemForTests(BagItem(990007))
		CommoditySucceeds(990007)
		RunReloads()
		AssertEq(Searches(990007), 1, "one search for the Sell item")
		AssertEq(Last("purchase.reload").data.tab, "sell", "logged for the sell tab")
	end))

	Test("Purchase reload: a Sell-tab success does not reload the Buy tab unless that item is selected there", Scenario(function()
		SetBags({ BagItem(990009) })
		local buy = NewBuy()
		local sell = NewSell()
		buy:SelectItemForTests(Item(990008))
		sell:SelectItemForTests(BagItem(990009))
		CommoditySucceeds(990009)
		RunReloads()
		AssertEq(Searches(990009), 1, "the Sell item is reloaded once")
		AssertEq(Searches(990008), 0, "the Buy tab, which selects another item, is not reloaded")

		CommoditySucceeds(990008)
		RunReloads()
		AssertEq(Searches(990008), 1, "a success of the item selected in the Buy tab reloads it")
		AssertEq(Searches(990009), 1, "and the Sell item is not searched again")
	end))

	Test("Purchase reload: a hidden list is not reloaded", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990010))
		buy:Hide()
		CommoditySucceeds(990010)
		RunReloads()
		AssertEq(Searches(990010), 0, "no search while the Buy tab is not on screen")
		AssertEq(#Events("purchase.reload"), 0, "no purchase.reload for a list that was not reloaded")
	end))

	Test("Purchase reload: closing the Auction House cancels a pending reload", Scenario(function()
		local buy = NewBuy()
		buy:SelectItemForTests(Item(990011))
		CommoditySucceeds(990011)
		Agio.Events.Emit("AH_CLOSED")
		RunReloads()
		AssertEq(Searches(990011), 0, "no search after the window closed")
	end))
end
