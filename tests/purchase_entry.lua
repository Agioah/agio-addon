-- The one door of the purchases (Agio.AH.Purchase). Every source (buy, sell_flip, sniper) reaches Purchase.Execute and the right
-- client path, through the real buy service: only the client's purchase functions (Agio.AH.Api) are stubbed, and they record
-- what the addon sends. The Ask modal and the Quick row are the presenter's and the row's state. Loaded by tests/run.lua:
--   assert(loadfile("../tests/purchase_entry.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Purchase = Agio.AH.Purchase
	local Coord, BV = Agio.MODULES.BuyCoordinator, Agio.MODULES.BuyValidation
	local Api, Query, PE, Buy = Agio.AH.Api, Agio.AH.Query, Agio.PriceEngine, Agio.AH.Buy
	local State, Refusal = Agio.Enums.BuyButtonState, Agio.Enums.PurchaseRefusal

	local item = { id = 2589, key = "i:2589", name = "Lino" }

	local function Commodity(price)
		return { isCommodity = true, itemID = 2589, auctionID = 31, price = price or 100, qty = 5, maxTotalCost = 500 }
	end

	local function Single(auctionID, price)
		return { isCommodity = false, itemID = 2589, auctionID = auctionID or 31, price = price or 500, qty = 1, searchIndex = 1,
			hasBuyout = true }
	end

	local function Sniper(auctionID)
		local offer = Single(auctionID, 500)
		offer.isSniper = true
		return offer
	end

	-- Runs fn(env) with the client stubbed and the purchase mode set (quick = Quick, otherwise Ask Mode). Everything is
	-- restored afterwards, also when fn fails. env.client lists what the addon sent to the client, env.modals the Ask
	-- confirmations shown, env.toasts the warnings and env.refusals the refusals.
	local function WithEnv(quick, fn)
		local saved = {
			Has = Api.Has, Ready = Api.IsMessageSystemReady, PlaceBid = Api.PlaceBid,
			Start = Api.StartCommoditiesPurchase, Confirm = Api.ConfirmCommoditiesPurchase,
			Cancel = Api.CancelCommoditiesPurchase, Live = Query.GetLiveAuctionRow, Offers = Query.GetSearchOffers,
			Ref = PE.GetReference, CancelPending = Buy.CancelPendingCommodity, Log = Agio.Log,
			Goblin = Agio.Config.Get("ahGoblinMode"), Pct = Agio.Config.Get("safeBuyMaxPctMarket"),
			GetMoney = _G.GetMoney, Timer = _G.C_Timer,
		}
		local acct = Agio.Accounting
		local savedRecordBuy = acct and acct.RecordBuy
		local env = { client = {}, modals = {}, toasts = {}, refusals = {}, closes = 0, gone = 0, logs = {}, cancelCalls = 0 }
		Agio.Log = function(level, module, event, message, data)
			env.logs[#env.logs + 1] = { level = level, module = module, event = event, data = data }
		end
		Api.Has = function() return true end
		Api.IsMessageSystemReady = function() return true end
		Api.PlaceBid = function(auctionID, amount)
			env.client[#env.client + 1] = "bid:" .. tostring(auctionID) .. ":" .. tostring(amount)
			return true
		end
		Api.StartCommoditiesPurchase = function(_, qty)
			env.client[#env.client + 1] = "start:" .. tostring(qty)
			return true
		end
		Api.ConfirmCommoditiesPurchase = function(_, qty)
			env.client[#env.client + 1] = "confirm:" .. tostring(qty)
			return true
		end
		Api.CancelCommoditiesPurchase = function()
			env.client[#env.client + 1] = "cancel"
			env.cancelCalls = env.cancelCalls + 1
			return true
		end
		Query.GetLiveAuctionRow = function(offer)
			return { auctionID = offer.auctionID, itemID = offer.itemID, quantity = offer.qty, buyoutAmount = offer.price }
		end
		Query.GetSearchOffers = function() return {} end
		PE.GetReference = function() return nil end
		if acct then
			acct.RecordBuy = function() end
		end
		_G.GetMoney = function() return 100000000 end
		_G.C_Timer = nil
		Agio.Config.Set("safeBuyMaxPctMarket", 120)
		Agio.Config.Set("ahGoblinMode", quick == true)
		Agio.AH.Gate.SetStateForTests(nil, false)
		Coord.ResetForTests()
		Coord.SetPresenter({
			ConfirmPrompt = function(prompt, onConfirm, onCancel)
				env.modals[#env.modals + 1] = { prompt = prompt, accept = onConfirm, cancel = onCancel }
				return { id = #env.modals }
			end,
			CloseConfirm = function() env.closes = env.closes + 1 end,
			ShowRefusal = function(reason) env.refusals[#env.refusals + 1] = reason end,
			ShowOfferGone = function() env.gone = env.gone + 1 end,
			Notify = function(severity, message) env.toasts[#env.toasts + 1] = { severity = severity, message = message } end,
			AfterPurchase = function() end,
		})
		local ok, err = pcall(fn, env)
		-- A purchase the test left in flight is ended locally (no client call) before the stubs go back.
		Buy.CancelPendingCommodity()
		Buy.CancelPendingSingle(Refusal.CANCELLED)
		Agio.Log = saved.Log
		Api.Has, Api.IsMessageSystemReady, Api.PlaceBid = saved.Has, saved.Ready, saved.PlaceBid
		Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase, Api.CancelCommoditiesPurchase = saved.Start, saved.Confirm, saved.Cancel
		Query.GetLiveAuctionRow, Query.GetSearchOffers, PE.GetReference = saved.Live, saved.Offers, saved.Ref
		Buy.CancelPendingCommodity = saved.CancelPending
		if acct then
			acct.RecordBuy = savedRecordBuy
		end
		_G.GetMoney, _G.C_Timer = saved.GetMoney, saved.Timer
		Agio.Config.Set("ahGoblinMode", saved.Goblin == true)
		Agio.Config.Set("safeBuyMaxPctMarket", saved.Pct)
		Agio.AH.Gate.SetStateForTests(nil, false)
		Coord.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function Modes(fn)
		for _, quick in ipairs({ false, true }) do
			WithEnv(quick, function(env) fn(env, quick) end)
		end
	end

	local function Has(env, prefix)
		for _, c in ipairs(env.client) do
			if c:sub(1, #prefix) == prefix then
				return true
			end
		end
		return false
	end

	local function Count(env, text)
		local n = 0
		for _, c in ipairs(env.client) do
			if c == text then
				n = n + 1
			end
		end
		return n
	end

	local function LogCount(env, event)
		local n = 0
		for _, l in ipairs(env.logs) do
			if l.event == event then
				n = n + 1
			end
		end
		return n
	end

	local function Accept(env)
		env.modals[#env.modals].accept()
	end

	-- ---------------------------------------------------------------------------
	-- Each source reaches the door and the right client path
	-- ---------------------------------------------------------------------------

	Test("Purchase door, buy source, Ask Mode: an item auction asks in its modal first, then one PlaceBid", function()
		WithEnv(false, function(env)
			local done = 0
			local accepted = Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1, onDone = function() done = done + 1 end })
			AssertEq(accepted, true, "the request is accepted")
			AssertEq(#env.modals, 1, "Ask Mode asks in its one modal")
			AssertEq(#env.client, 0, "nothing is sent before the confirmation")
			Accept(env)
			AssertEq(#env.client, 1, "one client call")
			AssertEq(env.client[1], "bid:31:500", "one PlaceBid with the whole-stack buyout")
			Buy.OnItemPurchaseCompleted(31)
			AssertEq(done, 1, "onDone runs once, after the server confirmed")
		end)
	end)

	Test("Purchase door, buy source, Quick: an item auction waits for the row's Confirmar, then sends one PlaceBid", function()
		WithEnv(true, function(env)
			local done = 0
			Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1, onDone = function() done = done + 1 end })
			AssertEq(#env.modals, 0, "Quick opens no modal")
			AssertEq(#env.client, 0, "the first click sends nothing (#57)")
			Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1, onDone = function() done = done + 1 end })
			AssertEq(env.client[1], "bid:31:500", "the Confirmar click sends one PlaceBid")
			AssertEq(#env.client, 1, "and nothing else")
			Buy.OnItemPurchaseCompleted(31)
			AssertEq(done, 1, "onDone once, after the server confirmed")
		end)
	end)

	Test("Purchase door, sell_flip source, Quick: a commodity asks its quote, waits for the row's Confirmar, then confirms once", function()
		WithEnv(true, function(env)
			local offer = Commodity()
			local key = BV.OfferKey(offer)
			local done = 0
			local req = { source = "sell_flip", item = item, offer = offer, radar = nil, qty = 5, onDone = function() done = done + 1 end }
			Purchase.Execute(req)
			AssertEq(env.client[#env.client], "start:5", "the first click asks the quote (StartCommoditiesPurchase)")
			Buy.HandleCommodityPrice(100, 500)
			AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote waits for the row's Confirmar")
			AssertEq(#env.modals, 0, "Quick opens no modal")
			Purchase.Execute(req)
			AssertEq(Count(env, "confirm:5"), 1, "the Confirmar click sends the confirmation once")
			Buy.OnCommodityPurchaseSucceeded()
			AssertEq(done, 1, "onDone once, after the server confirmed")
		end)
	end)

	Test("Purchase door, sniper source, Quick: a captured lot is bought directly and its onEnd reports the result", function()
		WithEnv(true, function(env)
			local ended = {}
			Purchase.Execute({ source = "sniper", item = item, offer = Sniper(31), onEnd = function(p) ended[#ended + 1] = p end })
			AssertEq(#env.modals, 0, "a Sniper lot under Quick has no modal")
			AssertEq(env.client[1], "bid:31:500", "one PlaceBid for the captured lot")
			Buy.OnItemPurchaseCompleted(31)
			AssertEq(#ended, 1, "the click ends once")
			AssertEq(ended[1], true, "with purchased = true")
		end)
	end)

	Test("Purchase door, sniper source, Ask Mode: a captured lot is asked in the modal first", function()
		WithEnv(false, function(env)
			Purchase.Execute({ source = "sniper", item = item, offer = Sniper(31), onEnd = function() end })
			AssertEq(#env.modals, 1, "Ask Mode asks the Sniper lot in its modal")
			AssertEq(#env.client, 0, "nothing sent before the confirmation")
			Accept(env)
			AssertEq(env.client[1], "bid:31:500", "then one PlaceBid")
		end)
	end)

	Test("Purchase door: the three views hand every purchase to Purchase.Execute with their own source", function()
		local function Read(path)
			local f = assert(io.open(path, "rb"), "cannot open " .. path)
			local s = f:read("*a")
			f:close()
			return s
		end
		local buy = Read("Agio_AH/UI/BuyView.lua")
		local sell = Read("Agio_AH/UI/SellView.lua")
		local sniper = Read("Agio_AH/UI/SniperView.lua")
		local frame = Read("Agio_AH/UI/AHFrame.lua")
		AssertTrue(buy:find('executePurchase({ source = "buy"', 1, true) ~= nil, "the Buy tab is source buy")
		AssertTrue(sell:find('executePurchase({ source = "sell_flip"', 1, true) ~= nil, "the Sell tab is source sell_flip")
		AssertTrue(sniper:find('executePurchase({ source = "sniper"', 1, true) ~= nil, "the Sniper is source sniper")
		AssertTrue(frame:find("Create(body, sideChart, Purchase.Execute)", 1, true) ~= nil, "the window wires the door")
		AssertEq(frame:find("Coordinator.Click", 1, true), nil, "the window no longer passes the coordinator click")
	end)

	-- ---------------------------------------------------------------------------
	-- Commodity: the confirmation decision and the ceiling
	-- ---------------------------------------------------------------------------

	Test("Purchase door, commodity over the ceiling: Ask Mode stops with the price-changed refusal and sends nothing", function()
		WithEnv(false, function(env)
			Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
			AssertEq(env.client[#env.client], "start:5", "the quote is asked")
			Buy.HandleCommodityPrice(120, 600, 5)
			AssertEq(#env.modals, 0, "no modal offers the higher total")
			AssertEq(env.refusals[#env.refusals], Refusal.PRICE_CHANGED, "the player is told the price changed")
			AssertEq(Count(env, "confirm:5"), 0, "nothing is confirmed")
		end)
	end)

	Test("Purchase door, commodity over the ceiling: Quick returns the row to Comprar with the refusal, no modal", function()
		WithEnv(true, function(env)
			local offer = Commodity()
			local key = BV.OfferKey(offer)
			Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 5 })
			Buy.HandleCommodityPrice(120, 600, 5)
			AssertEq(#env.modals, 0, "Quick opens no modal")
			AssertEq(Coord.GetButtonState(key), State.IDLE, "the row goes back to Comprar: no Confirmar for a higher price")
			AssertEq(env.refusals[#env.refusals], Refusal.PRICE_CHANGED, "the price changed refusal is shown")
			AssertEq(Count(env, "confirm:5"), 0, "nothing is confirmed")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Busy and double click
	-- ---------------------------------------------------------------------------

	Test("Purchase door: a second click on a purchase in flight sends nothing and starts no attempt", function()
		Modes(function(env, quick)
			local ends = 0
			Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1, onEnd = function() ends = ends + 1 end })
			if quick then
				-- Quick: the second click is the Confirmar that sends the purchase; the click after it meets the purchase in flight.
				Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1 })
				AssertEq(#env.client, 1, "Quick: the Confirmar click sends the purchase")
				ends = 0
			end
			local before = #env.client
			Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1, onEnd = function() ends = ends + 1 end })
			AssertEq(#env.client, before, (quick and "Quick" or "Ask") .. ": the second click calls nothing")
			AssertEq(ends, 0, (quick and "Quick" or "Ask") .. ": and its onEnd never runs")
		end)
	end)

	Test("Purchase door: a purchase of another offer while one is in flight is refused as busy, once", function()
		WithEnv(true, function(env)
			Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1 })
			Purchase.Execute({ source = "buy", item = item, offer = Single(31), qty = 1 })
			Purchase.Execute({ source = "buy", item = item, offer = Single(32), qty = 1 })
			AssertEq(Count(env, "bid:32:500"), 0, "the second purchase is never sent")
			AssertEq(env.refusals[#env.refusals], Refusal.BUSY, "the refusal names busy")
			AssertEq(#env.client, 1, "only the first PlaceBid")
		end)
	end)

	Test("Purchase door: a commodity quote in flight ignores a second click (its start is sent once)", function()
		Modes(function(env, quick)
			Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
			Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
			AssertEq(Count(env, "start:5"), 1, (quick and "Quick" or "Ask") .. ": StartCommoditiesPurchase is sent once")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Malformed requests
	-- ---------------------------------------------------------------------------

	Test("Purchase door: a malformed request, an unknown source or a kind of another route sends nothing and ends its click", function()
		WithEnv(true, function(env)
			local ends = {}
			local function End(p) ends[#ends + 1] = p end
			AssertEq(Purchase.Execute({ source = "buy", item = item, offer = nil, onEnd = End }), false, "no offer: refused")
			AssertEq(Purchase.Execute({ source = "quick_list", item = item, offer = Single(31), onEnd = End }), false, "unknown source: refused")
			AssertEq(Purchase.Execute({ source = "buy", item = item, offer = Single(31), kind = "commodity", onEnd = End }), false,
				"a kind that names another route: refused")
			AssertEq(#env.client, 0, "nothing is sent")
			AssertEq(#ends, 3, "each refused click ends once")
			AssertEq(ends[1], false, "with purchased = false")
			AssertEq(LogCount(env, "purchase.invalid"), 2, "the malformed requests are logged")
			AssertEq(LogCount(env, "purchase.kind_mismatch"), 1, "the kind mismatch is logged")
		end)
	end)

	Test("Purchase door: every accepted request logs its source, kind and item", function()
		WithEnv(true, function(env)
			Purchase.Execute({ source = "sniper", item = item, offer = Sniper(31) })
			local found = nil
			for _, l in ipairs(env.logs) do
				if l.event == "purchase.request" then
					found = l
				end
			end
			AssertTrue(found ~= nil, "purchase.request is logged")
			AssertEq(found.data.source, "sniper", "with the source")
			AssertEq(found.data.kind, "item", "and the route")
			AssertEq(found.data.itemID, 2589, "and the item")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Cancel: one place calls the client
	-- ---------------------------------------------------------------------------

	Test("Purchase door: StopAll cancels a held commodity through Buy.CancelPendingCommodity and the client once", function()
		WithEnv(false, function(env)
			local offer = Commodity()
			Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 5 })
			Buy.HandleCommodityPrice(100, 500)
			AssertEq(#env.modals, 1, "the quote is held by the modal")
			local calls = {}
			local original = Buy.CancelPendingCommodity
			Buy.CancelPendingCommodity = function(opts)
				calls[#calls + 1] = opts
				return original(opts)
			end
			local result = Purchase.StopAll("refresh")
			AssertEq(#calls, 1, "Buy.CancelPendingCommodity runs once for the stop")
			AssertEq(calls[1].client, true, "and asks the client")
			AssertEq(env.cancelCalls, 1, "the client is cancelled once")
			AssertEq(result.commodityCancelled, true, "the stop reports the cancel")
			AssertEq(result.askModal, true, "the modal closed as a cancel")
			AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.IDLE, "the row is idle")
			AssertEq(Count(env, "confirm:5"), 0, "nothing is bought")
			Purchase.StopAll("refresh")
			AssertEq(env.cancelCalls, 1, "a second stop cancels nothing more")
		end)
	end)

	Test("Purchase door: the reset path drops a waiting commodity locally and never calls the client", function()
		WithEnv(true, function(env)
			Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
			AssertEq(Buy.HasUnconfirmedCommodity(), true, "the quote waits")
			Buy.CancelPendingCommodity()
			AssertEq(env.cancelCalls, 0, "without the client option the client is not asked")
			AssertEq(Buy.HasUnconfirmedCommodity(), false, "the local flow is cleared")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- One confirm path for both surfaces
	-- ---------------------------------------------------------------------------

	Test("Purchase.ConfirmQuote: a quote that is no longer live sends nothing on either surface, and tells the player", function()
		-- Ask Mode surface: the modal is shown, then the quote is reset before its click.
		WithEnv(false, function(env)
			Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
			Buy.HandleCommodityPrice(100, 500)
			local accept = env.modals[1].accept
			Coord.Reset()
			accept()
			AssertEq(Count(env, "confirm:5"), 0, "modal: nothing is confirmed")
			AssertEq(#env.refusals, 1, "modal: one refusal is shown")
			AssertEq(env.refusals[1], Refusal.STALE_QUOTE, "modal: stale quote has its own reason")
			AssertEq(env.gone, 0, "modal: not reported as offer gone")
			AssertEq(Buy.IsListStale(), true, "modal: the list is marked out of date")
		end)
		-- Quick surface: the row's quote is reset, then its click is handed to the same path.
		WithEnv(true, function(env)
			local ended = {}
			local offer = Commodity()
			Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 5 })
			Buy.HandleCommodityPrice(100, 500)
			Coord.Reset()
			-- A quote that is not the live one (the one just reset): it is handed to the same path and sends nothing.
			local stale = { kind = "commodity", key = BV.OfferKey(offer), item = item, offer = offer, qty = 5, startedAt = 0 }
			Purchase.ConfirmQuote(stale, { surface = "row", onEnd = function(p) ended[#ended + 1] = p end })
			AssertEq(Count(env, "confirm:5"), 0, "row: nothing is confirmed")
			AssertEq(#ended, 1, "row: the click ends once")
			AssertEq(ended[1], false, "row: without a purchase")
		end)
	end)

	Test("Purchase.ConfirmQuote: a busy refusal keeps the quote on both surfaces and the next click sends it", function()
		-- Ask Mode: the modal is shown again with the busy notice; the next Confirmar sends it.
		WithEnv(false, function(env)
			Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
			Buy.HandleCommodityPrice(100, 500)
			Agio.AH.Gate.SetBusy(true, "bid")
			Accept(env)
			AssertEq(#env.modals, 2, "modal: the confirmation is shown again")
			AssertEq(Count(env, "confirm:5"), 0, "modal: nothing sent while busy")
			AssertEq(Coord.GetButtonState(BV.OfferKey(Commodity())), State.IN_FLIGHT, "modal: the quote is still live")
			Agio.AH.Gate.SetStateForTests(nil, false)
			Accept(env)
			AssertEq(Count(env, "confirm:5"), 1, "modal: the next Confirmar sends it")
		end)
		-- Quick: the row stays PENDING_CONFIRM, the click ends without a purchase, the next click sends it.
		WithEnv(true, function(env)
			local offer = Commodity()
			local ended = {}
			local req = { source = "buy", item = item, offer = offer, qty = 5, onEnd = function(p) ended[#ended + 1] = p end }
			Purchase.Execute(req)
			Buy.HandleCommodityPrice(100, 500)
			Agio.AH.Gate.SetBusy(true, "bid")
			Purchase.Execute(req)
			AssertEq(Count(env, "confirm:5"), 0, "row: nothing sent while busy")
			AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.PENDING_CONFIRM, "row: the quote stays ready")
			AssertEq(ended[#ended], false, "row: the busy click ends without a purchase")
			Agio.AH.Gate.SetStateForTests(nil, false)
			Purchase.Execute(req)
			AssertEq(Count(env, "confirm:5"), 1, "row: the next click sends it")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Races: a purchase sent and still unanswered is never cancelled or overtaken by another row
	-- ---------------------------------------------------------------------------

	-- Captures the events the purchase emits (AH_BUY_COMPLETED, ...) while fn runs; the emit is restored afterwards.
	local function WithEmits(fn)
		local emitted = {}
		local savedEmit = Agio.Events.Emit
		Agio.Events.Emit = function(name, ...)
			emitted[#emitted + 1] = { name = name, payload = (...) }
			return savedEmit(name, ...)
		end
		local ok, err = pcall(fn, emitted)
		Agio.Events.Emit = savedEmit
		if not ok then
			error(err, 0)
		end
	end

	local function Completed(emitted)
		local found = {}
		for _, e in ipairs(emitted) do
			if e.name == Agio.Contracts.EVENTS.AH_BUY_COMPLETED then
				found[#found + 1] = e.payload
			end
		end
		return found
	end

	Test("Purchase races: a commodity confirmed and sent is not cancelled by another row's click, and its result settles it", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				local doneA = 0
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5, onDone = function() doneA = doneA + 1 end })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				AssertEq(Count(env, "confirm:5"), 1, "A's confirmation is sent")
				local otherItem = { id = 2590, key = "i:2590", name = "Otro" }
				local otherOffer = { isCommodity = true, itemID = 2590, auctionID = 32, price = 100, qty = 5, maxTotalCost = 500 }
				local endsB = {}
				Purchase.Execute({ source = "buy", item = otherItem, offer = otherOffer, qty = 5,
					onEnd = function(p) endsB[#endsB + 1] = p end })
				AssertEq(Count(env, "start:5"), 1, "B's quote is not asked while A's confirmation is unanswered")
				AssertEq(env.cancelCalls, 0, "A is not cancelled on the client")
				AssertEq(Agio.AH.Gate.IsBusy(), true, "A keeps the busy flag")
				AssertEq(env.refusals[#env.refusals], Refusal.BUSY, "B is refused as busy")
				AssertEq(#endsB, 1, "B's click ends once")
				AssertEq(endsB[1], false, "without a purchase")
				Buy.OnCommodityPurchaseSucceeded()
				AssertEq(doneA, 1, "A's result settles A")
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "one purchase completed")
				AssertEq(completed[1].itemKey, "i:2589", "it is A's item, not B's")
				AssertEq(completed[1].qty, 5, "with A's quantity")
				AssertEq(completed[1].totalCopper, 500, "and A's total")
			end)
		end)
	end)

	Test("Purchase races: Coordinator.Reset leaves a confirmed commodity alone: no cancel, busy flag kept, its result still settles it", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				local done = 0
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5, onDone = function() done = done + 1 end })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				Coord.Reset()
				AssertEq(Agio.AH.Gate.IsBusy(), true, "the confirmed purchase keeps the busy flag")
				AssertEq(env.cancelCalls, 0, "and the client is not asked to cancel it")
				Buy.OnCommodityPurchaseSucceeded()
				AssertEq(done, 1, "its result still settles it")
				AssertEq(#Completed(emitted), 1, "and it is recorded once")
			end)
		end)
	end)

	Test("Purchase races: a bid sent and unanswered survives a gate stop, and a second bid is refused as busy and never sent", function()
		WithEnv(true, function(env)
			WithEmits(function(emitted)
				local results = {}
				local ok = Buy.BuySingle(31, 500, item.key, "Lino", 1, Single(31), function(done, why) results[#results + 1] = { done, why } end)
				AssertEq(ok, true, "the first bid is sent")
				Agio.AH.Gate.StopAll(Refusal.CANCELLED)
				AssertEq(Agio.AH.Gate.IsBusy(), true, "the stop keeps the busy flag of the sent bid")
				local ok2, why2 = Buy.BuySingle(32, 500, item.key, "Lino", 1, Single(32), function() end)
				AssertEq(ok2, false, "a second bid is not sent")
				AssertEq(why2, Refusal.BUSY, "it is refused as busy")
				AssertEq(Count(env, "bid:32:500"), 0, "PlaceBid is never called for it")
				Buy.OnItemPurchaseCompleted(31)
				AssertEq(#results, 1, "the first bid's callback runs once")
				AssertEq(results[1][1], true, "with its purchase")
				AssertEq(#Completed(emitted), 1, "and its purchase is recorded once")
			end)
		end)
	end)

	Test("Purchase races: BuySingle refuses while an auction purchase is pending, even when the busy flag was released", function()
		WithEnv(true, function(env)
			local ok = Buy.BuySingle(31, 500, item.key, "Lino", 1, Single(31), function() end)
			AssertEq(ok, true, "the first bid is sent")
			Agio.AH.Gate.SetBusy(false)
			local ok2, why2 = Buy.BuySingle(32, 500, item.key, "Lino", 1, Single(32), function() end)
			AssertEq(ok2, false, "the second bid is refused")
			AssertEq(why2, Refusal.BUSY, "as busy")
			AssertEq(Count(env, "bid:32:500"), 0, "PlaceBid is not called for it")
			AssertEq(Count(env, "bid:31:500"), 1, "the first bid is the only one sent")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Late answers: a purchase whose safety timeout ran out may still be answered by the server
	-- ---------------------------------------------------------------------------

	Test("Purchase late: a bid answered after its safety timeout is recorded once, and its callback is never called again", function()
		WithEnv(true, function(env)
			WithEmits(function(emitted)
				local results = {}
				local ok = Buy.BuySingle(31, 500, item.key, "Lino", 1, Single(31), function(done, why) results[#results + 1] = { done, why } end)
				AssertEq(ok, true, "the bid is sent")
				Buy.OnBusyTimeout("bid")
				AssertEq(#results, 1, "the timeout ends the attempt once")
				AssertEq(results[1][1], false, "as not purchased")
				AssertEq(results[1][2], Refusal.UNCONFIRMED, "with the unconfirmed refusal")
				Buy.OnItemPurchaseCompleted(31)
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "the late success is recorded once")
				AssertEq(completed[1].itemKey, "i:2589", "for the bought item")
				AssertEq(completed[1].name, "Lino", "with its name")
				AssertEq(completed[1].qty, 1, "and its quantity")
				AssertEq(completed[1].totalCopper, 500, "and the copper it took")
				AssertEq(#results, 1, "the callback is not called again")
				Buy.OnItemPurchaseCompleted(31)
				AssertEq(#Completed(emitted), 1, "a repeated answer records nothing more")
				AssertEq(LogCount(env, "buy.late_completion"), 1, "the late completion is logged once")
			end)
		end)
	end)

	Test("Purchase late: a commodity confirm answered after its safety timeout is recorded once, and its onEnd runs once", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				local ends, doneCount = {}, 0
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5,
					onDone = function() doneCount = doneCount + 1 end, onEnd = function(p) ends[#ends + 1] = p end })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				AssertEq(Count(env, "confirm:5"), 1, "the confirm is sent")
				Buy.OnBusyTimeout("commodity")
				AssertEq(#ends, 1, "the timeout ends the click once")
				AssertEq(ends[1], false, "without a purchase as far as the player is told")
				Buy.OnCommodityPurchaseSucceeded()
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "the late success is recorded once")
				AssertEq(completed[1].itemKey, "i:2589", "for the bought item")
				AssertEq(completed[1].qty, 5, "with its quantity")
				AssertEq(completed[1].totalCopper, 500, "and the quoted total")
				AssertEq(#ends, 1, "the click is not ended again")
				AssertEq(doneCount, 0, "onDone never runs for the timed-out attempt")
				Buy.OnCommodityPurchaseSucceeded()
				AssertEq(#Completed(emitted), 1, "a repeated answer records nothing more")
			end)
		end)
	end)

	Test("Purchase late: a late commodity answer is not taken by the next commodity start", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5 })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				Buy.OnBusyTimeout("commodity")
				-- The gate's own timeout clears the busy flag just before it calls OnBusyTimeout: the slot is free again.
				Agio.AH.Gate.SetBusy(false)
				local otherItem = { id = 2590, key = "i:2590", name = "Otro" }
				local otherOffer = { isCommodity = true, itemID = 2590, auctionID = 32, price = 100, qty = 5, maxTotalCost = 500 }
				Purchase.Execute({ source = "buy", item = otherItem, offer = otherOffer, qty = 5 })
				AssertEq(Count(env, "start:5"), 2, "the timeout released the gate: the next commodity is asked")
				Buy.OnCommodityPurchaseSucceeded()
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "the late answer records one purchase")
				AssertEq(completed[1].itemKey, "i:2589", "the late purchase, not the one that waits for its quote")
				AssertEq(Buy.HasUnconfirmedCommodity(), true, "the next commodity still waits for its quote")
				AssertEq(Agio.AH.Gate.IsBusy(), true, "and it keeps the gate")
			end)
		end)
	end)

	Test("Purchase late: unrelated UI_ERROR_MESSAGE while gate is busy keeps a late record for a bid in flight", function()
		WithEnv(true, function(env)
			WithEmits(function(emitted)
				local results = {}
				local ok = Buy.BuySingle(41, 500, item.key, "Lino", 1, Single(41), function(done, why) results[#results + 1] = { done, why } end)
				AssertEq(ok, true, "the bid is sent")
				AssertEq(Agio.AH.Gate.IsBusy(), true, "the gate is busy")
				Agio.Events.FireWoWEventForTests("UI_ERROR_MESSAGE", 0, "Spell is not ready yet")
				AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is freed")
				AssertEq(#results, 1, "the caller gets GAME_ERROR once")
				AssertEq(results[1][1], false, "reported as not completed")
				AssertEq(results[1][2], Refusal.GAME_ERROR, "with GAME_ERROR")
				Buy.OnItemPurchaseCompleted(41)
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "the late completion still records the purchase once")
				AssertEq(completed[1].totalCopper, 500, "with the bid amount")
				AssertEq(#results, 1, "the UI callback is not called again")
			end)
		end)
	end)

	Test("Purchase late: unrelated UI_ERROR_MESSAGE while gate is busy keeps a late record for a confirmed commodity", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				local ends = {}
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(), qty = 5, onEnd = function(p) ends[#ends + 1] = p end })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				AssertEq(Count(env, "confirm:5"), 1, "the confirm is sent")
				Agio.Events.FireWoWEventForTests("UI_ERROR_MESSAGE", 0, "You cannot do that while moving")
				AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is freed")
				AssertEq(#ends, 1, "the click ends once")
				AssertEq(ends[1], false, "with no purchase yet")
				Buy.OnCommodityPurchaseSucceeded()
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "the late success still records the commodity purchase once")
				AssertEq(completed[1].itemKey, "i:2589", "for the confirmed item")
				AssertEq(completed[1].totalCopper, 500, "and its quoted total")
			end)
		end)
	end)

	Test("Purchase late: a late commodity record does not steal the confirmation of a newer confirmed purchase", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(100), qty = 5 })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				Buy.OnBusyTimeout("commodity")
				Agio.AH.Gate.SetBusy(false)

				local newerItem = { id = 2590, key = "i:2590", name = "Otro" }
				local newerOffer = { isCommodity = true, itemID = 2590, auctionID = 32, price = 20, qty = 3, maxTotalCost = 60 }
				local newerDone = 0
				Purchase.Execute({ source = "buy", item = newerItem, offer = newerOffer, qty = 3, onDone = function() newerDone = newerDone + 1 end })
				Buy.HandleCommodityPrice(20, 60)
				Accept(env)
				AssertEq(Agio.AH.Gate.IsBusy(), true, "the newer confirm holds the gate")

				Buy.OnCommodityPurchaseSucceeded()
				local completed = Completed(emitted)
				AssertEq(#completed, 1, "one purchase completed")
				AssertEq(completed[1].itemKey, "i:2590", "the newer confirmed purchase settles, not the older late one")
				AssertEq(completed[1].totalCopper, 60, "with the newer total")
				AssertEq(newerDone, 1, "newer onDone ran")
				AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is freed for the newer confirm")

				Buy.OnCommodityPurchaseSucceeded()
				completed = Completed(emitted)
				AssertEq(#completed, 2, "a subsequent success still settles the older late record")
				AssertEq(completed[2].itemKey, "i:2589", "for the older item")
			end)
		end)
	end)

	Test("Purchase late: a late commodity record does not steal a failure of a newer confirmed purchase", function()
		WithEnv(false, function(env)
			WithEmits(function(emitted)
				Purchase.Execute({ source = "buy", item = item, offer = Commodity(100), qty = 5 })
				Buy.HandleCommodityPrice(100, 500)
				Accept(env)
				Buy.OnBusyTimeout("commodity")
				Agio.AH.Gate.SetBusy(false)

				local newerItem = { id = 2590, key = "i:2590", name = "Otro" }
				local newerOffer = { isCommodity = true, itemID = 2590, auctionID = 32, price = 20, qty = 3, maxTotalCost = 60 }
				local newerEnds = {}
				Purchase.Execute({ source = "buy", item = newerItem, offer = newerOffer, qty = 3,
					onEnd = function(p) newerEnds[#newerEnds + 1] = p end })
				Buy.HandleCommodityPrice(20, 60)
				Accept(env)

				Buy.OnCommodityPurchaseFailed()
				AssertEq(Agio.AH.Gate.IsBusy(), false, "the failure frees the newer confirm's gate")
				AssertEq(#newerEnds, 1, "the newer attempt ends once")
				AssertEq(newerEnds[1], false, "as failed")
				AssertEq(#Completed(emitted), 0, "nothing recorded")

				-- Clean up the remaining late record so later tests start with an empty late queue.
				Buy.OnCommodityPurchaseFailed()
			end)
		end)
	end)
end
