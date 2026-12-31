-- Offline tests for the gold check of the purchases and the confirm timeout (owner report 2026-11-27: a commodity purchase
-- without enough gold hung for 5 s, with no toast and the gate busy). A purchase the player cannot pay is never sent: no
-- busy flag is raised, the refusal is one warn toast (buy_not_enough_gold) and buy.refused is logged. A confirm with no
-- result releases the gate after the safety timeout (5 s), logged as buy.timeout with its stage, and the caller is told
-- it was unconfirmed (one error toast). The client, the clock, the money and the log are faked. Loaded by tests/run.lua:
--   assert(loadfile("../tests/buy_gold_check.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Buy = Agio.AH.Buy
	local Gate = Agio.AH.Gate
	local Refusal = Agio.Enums.PurchaseRefusal
	local Money = Agio.Money
	assert(Buy and Gate and Money and Agio.UI.AHModals, "buy gold check: the buy service, the gate, the money and the modals must be loaded first")

	-- The client: commodity and auction calls are recorded; the message system is always ready unless a test says so.
	local function Setup(copper, rows)
		local saved = { ah = _G.C_AuctionHouse, timer = _G.C_Timer, money = _G.GetMoney }
		local timers = {}
		local money = { value = copper }
		local ready = { value = true }
		local calls = {}
		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		_G.GetMoney = function() return money.value end
		_G.C_AuctionHouse = {
			StartCommoditiesPurchase = function(itemID, qty) calls[#calls + 1] = { name = "start", itemID = itemID, qty = qty } end,
			ConfirmCommoditiesPurchase = function(itemID, qty) calls[#calls + 1] = { name = "confirm", itemID = itemID, qty = qty } end,
			PlaceBid = function(auctionID, amount) calls[#calls + 1] = { name = "bid", auctionID = auctionID, amount = amount } end,
			IsThrottledMessageSystemReady = function() return ready.value end,
			GetNumItemSearchResults = function() return #(rows or {}) end,
			GetItemSearchResultInfo = function(_, index) return (rows or {})[index] end,
			SendSearchQuery = function() end,
		}
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		local function Restore()
			Buy.ClearPendingBuyQueue("test")
			_G.C_AuctionHouse, _G.C_Timer, _G.GetMoney = saved.ah, saved.timer, saved.money
			Gate.ResetForTests()
			Gate.SetStateForTests(nil, false)
		end
		return { calls = calls, money = money, ready = ready, timers = timers, restore = Restore }
	end

	-- Runs every safety timer armed so far, in order (a stale one does nothing, the way the gate checks its token).
	local function RunTimers(timers)
		local pending = {}
		for i = 1, #timers do
			pending[i] = timers[i]
		end
		for i = #timers, 1, -1 do
			timers[i] = nil
		end
		for _, fn in ipairs(pending) do
			fn()
		end
	end

	-- The log lines of the run, in order: { level, evt, data }.
	local function Capture(fn)
		local events = {}
		local realLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			events[#events + 1] = { level = level, evt = evt, data = data or {} }
			return realLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(fn)
		Agio.Log = realLog
		if not ok then
			error(err, 0)
		end
		return events
	end

	local function Last(events, evt)
		local found = nil
		for _, e in ipairs(events) do
			if e.evt == evt then
				found = e
			end
		end
		return found
	end

	-- Runs fn with the client set up as `setup` says, and puts the client back afterwards.
	local function WithClient(setup, fn)
		local ok, err = pcall(fn, setup)
		setup.restore()
		if not ok then
			error(err, 0)
		end
	end

	Test("Gold check: the balance is read from the client, and an unreadable balance never refuses a purchase", function()
		local saved = _G.GetMoney
		_G.GetMoney = function() return 100 end
		local enough, have = Money.CanAfford(100)
		AssertEq(enough, true, "exactly the total is enough")
		AssertEq(have, 100, "the balance is returned")
		enough, have = Money.CanAfford(101)
		AssertEq(enough, false, "one copper more than the player carries is not enough")
		AssertEq(have, 100, "the balance of the refusal is returned")
		_G.GetMoney = nil
		AssertEq(Money.CanAfford(10 ^ 9), true, "without GetMoney the balance is unknown: nothing is refused")
		_G.GetMoney = function() return "unreadable" end
		AssertEq(Money.CanAfford(5), true, "a balance that is not a number is not refused")
		_G.GetMoney = saved
	end)

	Test("Gold check: a commodity purchase whose list total the player cannot pay is not started, with no busy flag and buy.refused", function()
		WithClient(Setup(800), function(s)
			local started, reason
			local events = Capture(function()
				started, reason = Buy.StartCommodity(2447, 17, 50, function() end, function() end, nil, "Hierba")
			end)
			AssertEq(started, false, "the purchase is not started: 17 x 50c is 850c, the player has 800c")
			AssertEq(reason, Refusal.NOT_ENOUGH_GOLD, "the refusal names the gold")
			AssertEq(#s.calls, 0, "StartCommoditiesPurchase is never sent")
			AssertEq(Gate.IsBusy(), false, "no busy flag is raised, so nothing waits for a result")
			AssertEq(Buy.ClearPendingBuyQueue("probe"), false, "no purchase is pending")
			local refused = Last(events, "buy.refused")
			AssertTrue(refused ~= nil, "buy.refused is logged")
			AssertEq(refused.level, "warn", "a refusal before a send is a warn")
			AssertEq(refused.data.stage, "start", "it names the stage")
			AssertEq(refused.data.reason, "not_enough_gold", "it names the reason")
			AssertEq(refused.data.total, 850, "the total the list asked for")
			AssertEq(refused.data.have, 800, "the copper the player carries")
			AssertEq(refused.data.itemID, 2447, "the item is named")
		end)
	end)

	Test("Gold check: a commodity purchase the player can pay starts as before: the quote is asked and the gate is busy", function()
		WithClient(Setup(850), function(s)
			local started = Buy.StartCommodity(2447, 17, 50, function() end, function() end, nil, "Hierba")
			AssertEq(started, true, "the purchase starts with exactly the total in the purse")
			AssertEq(#s.calls, 1, "StartCommoditiesPurchase is sent once")
			AssertEq(s.calls[1].name, "start", "the start call")
			AssertEq(Gate.IsBusy(), true, "the request raises the busy flag")
		end)
	end)

	Test("Gold check: a confirm the player cannot pay drops the quote before any call: no confirm sent, no busy flag, buy.refused stage confirm", function()
		WithClient(Setup(850), function(s)
			local outcomes = {}
			local started = Buy.StartCommodity(2447, 17, 50, function() end, function(ok, why)
				outcomes[#outcomes + 1] = { ok = ok, why = why }
			end, nil, "Hierba")
			AssertEq(started, true, "the quote is asked")
			Buy.HandleCommodityPrice(50, 850)
			AssertEq(Gate.IsBusy(), false, "the quote is ready: waiting for the click is not busy")
			s.money.value = 800
			local ok, reason
			local events = Capture(function()
				ok, reason = Buy.ConfirmCommodity(2447, 17)
			end)
			AssertEq(ok, false, "the confirm is not sent")
			AssertEq(reason, Refusal.NOT_ENOUGH_GOLD, "the refusal names the gold")
			AssertEq(#s.calls, 1, "only the start was sent: ConfirmCommoditiesPurchase is never called")
			AssertEq(Gate.IsBusy(), false, "the busy flag is never raised by the refused confirm")
			AssertEq(Buy.ClearPendingBuyQueue("probe"), false, "the quote is dropped, nothing is pending")
			AssertEq(#outcomes, 0, "the service calls no completion: the caller shows the refusal once")
			local refused = Last(events, "buy.refused")
			AssertTrue(refused ~= nil, "buy.refused is logged")
			AssertEq(refused.data.stage, "confirm", "it names the confirm stage")
			AssertEq(refused.data.total, 850, "the quoted total")
			AssertEq(refused.data.have, 800, "the copper the player carries")
		end)
	end)

	Test("Gold check: a bid for an auction the player cannot pay is not sent: PlaceBid is never called and nothing is busy", function()
		local rows = { [1] = { auctionID = 7, quantity = 2, buyoutAmount = 500 } }
		local offer = { auctionID = 7, itemID = 2589, itemKey = { itemID = 2589 }, qty = 2, price = 500, unitPrice = 250, searchIndex = 1, hasBuyout = true }
		WithClient(Setup(400, rows), function(s)
			local sent, reason
			local events = Capture(function()
				sent, reason = Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer, function() end)
			end)
			AssertEq(sent, false, "the bid is not sent: the buyout is 500c, the player has 400c")
			AssertEq(reason, Refusal.NOT_ENOUGH_GOLD, "the refusal names the gold")
			AssertEq(#s.calls, 0, "PlaceBid is never called")
			AssertEq(Gate.IsBusy(), false, "no busy flag")
			local refused = Last(events, "buy.refused")
			AssertTrue(refused ~= nil and refused.data.stage == "bid", "buy.refused names the bid stage")
		end)
		WithClient(Setup(600, rows), function(s)
			local sent = Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer, function() end)
			AssertEq(sent, true, "with enough gold the bid goes out as before")
			AssertEq(s.calls[1] and s.calls[1].name, "bid", "PlaceBid is called")
		end)
	end)

	Test("Confirm timeout: a confirm with no result releases the gate after the safety timeout, logs buy.timeout and tells the caller once", function()
		local ok, err = pcall(WithClient, Setup(1000), function(s)
			local outcomes = {}
			Buy.StartCommodity(2447, 17, 50, function() end, function(ok, why)
				outcomes[#outcomes + 1] = { ok = ok, why = why }
			end, nil, "Hierba")
			Buy.HandleCommodityPrice(50, 850)
			RunTimers(s.timers)
			local events = Capture(function()
				AssertEq(Buy.ConfirmCommodity(2447, 17), true, "the confirm is sent")
				AssertEq(Gate.IsBusy(), true, "the confirm raises the busy flag while the server answers")
				RunTimers(s.timers)
			end)
			AssertEq(Gate.IsBusy(), false, "the gate is released when the bounded wait ends")
			AssertTrue(Gate.AH_BUSY_TIMEOUT <= 8, "the safety wait is at most 8 s")
			local timeout = Last(events, "buy.timeout")
			AssertTrue(timeout ~= nil, "buy.timeout is logged")
			AssertEq(timeout.level, "warn", "a timeout is a warn")
			AssertEq(timeout.data.stage, "confirm", "it names the confirm stage")
			AssertEq(timeout.data.kind, "commodity", "it names the request kind")
			AssertEq(Last(events, "buy.unconfirmed"), nil, "a confirm is not logged as an unconfirmed quote")
			AssertEq(#outcomes, 1, "the purchase ends once, at the timeout: a ready quote does not end it")
			AssertEq(outcomes[1].ok, false, "the caller is told the confirm did not complete")
			AssertEq(outcomes[1].why, Refusal.UNCONFIRMED, "the reason is unconfirmed, which the caller shows as one toast")
			AssertEq(Buy.ClearPendingBuyQueue("probe"), false, "nothing is pending after the timeout")
		end)
		-- The unanswered confirm is kept as a late record for a minute. The server's refusal ends it here, so a later test with
		-- its own clock never gets it as the answer of its own purchase.
		Buy.OnCommodityPurchaseFailed()
		if not ok then
			error(err, 0)
		end
	end)

	Test("Gold check: the refused click says what the purchase costs and what the player has", function()
		WithClient(Setup(800), function()
			local Coord = Agio.MODULES.BuyCoordinator
			local shown = nil
			Coord.Reset()
			Coord.SetPresenter({ ShowRefusal = function(...) shown = { ... } end, Notify = function() end })
			local ok, err = pcall(function()
				Coord.Click({ id = 2447, name = "Hierba" }, { itemID = 2447, price = 50, qty = 17, isCommodity = true }, nil, nil, 17)
				AssertTrue(shown ~= nil, "the refusal is shown")
				AssertEq(shown[1], Refusal.NOT_ENOUGH_GOLD, "it names the gold")
				local total, have = Buy.GetGoldShortage()
				AssertEq(have, 800, "what the player carries")
				AssertTrue(total > have, "the purchase costs more")
				AssertEq(shown[2], Agio.Money.Format(total), "the cost is passed to the message")
				AssertEq(shown[3], Agio.Money.Format(have), "and the balance too")
			end)
			Coord.Reset()
			Coord.SetPresenter(Agio.UI.AHModals)
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Refusals: buy_not_enough_gold is one warn toast in Spanish and English, and an unconfirmed confirm is one error toast", function()
		local prevNotify, prevLocale = Agio.Kit.Notify, _G.GetLocale
		local toasts = {}
		Agio.Kit.Notify = function(message, kind) toasts[#toasts + 1] = { message = message, kind = kind } end
		local ok, err = pcall(function()
			_G.GetLocale = function() return "esES" end
			Agio.UI.AHModals.ShowRefusal(Refusal.NOT_ENOUGH_GOLD)
			AssertEq(#toasts, 1, "one toast")
			AssertEq(toasts[1].message, "No tienes suficiente oro", "the Spanish text")
			AssertEq(toasts[1].kind, "warn", "a warn toast")
			_G.GetLocale = function() return "enUS" end
			Agio.UI.AHModals.ShowRefusal(Refusal.NOT_ENOUGH_GOLD)
			AssertEq(toasts[2].message, "You do not have enough gold", "the English text")
			Agio.UI.AHModals.ShowRefusal(Refusal.UNCONFIRMED)
			AssertEq(#toasts, 3, "the unconfirmed refusal is one toast")
			AssertEq(toasts[3].kind, "error", "and it is an error toast")
			_G.GetLocale = function() return "esES" end
			Agio.Kit.ShowRefusal("buy_not_enough_gold", "10g", "2g")
			AssertTrue(toasts[4].message:find("10g", 1, true) ~= nil and toasts[4].message:find("2g", 1, true) ~= nil, "es formatted gold amounts")
			_G.GetLocale = function() return "enUS" end
			Agio.Kit.ShowRefusal("buy_not_enough_gold", "10g", "2g")
			AssertTrue(toasts[5].message:find("10g", 1, true) ~= nil and toasts[5].message:find("2g", 1, true) ~= nil, "en formatted gold amounts")
			Agio.Kit.ShowRefusal("busy")
			AssertEq(toasts[6].message, Agio.Strings.T("ahnotice", "busy"), "busy without arg uses default text")
			Agio.Kit.ShowRefusal("busy", "post")
			AssertTrue(toasts[7].message:find("posting", 1, true) ~= nil, "busy with kind includes operation name in en")
		end)
		Agio.Kit.Notify, _G.GetLocale = prevNotify, prevLocale
		if not ok then
			error(err, 0)
		end
	end)
end
