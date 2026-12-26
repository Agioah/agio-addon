-- Parity of the two buy modes: Ask Mode and Quick (ahGoblinMode) run the same purchase and differ only in how the player
-- confirms it: Ask Mode in one modal, Quick with the row's own Confirmar button (the red quote bar warns in both). Every check runs the
-- same scenario in both modes and compares what the client, the presenter and the row see. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_buy_mode_parity.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Coord, BV, Lot = Agio.MODULES.BuyCoordinator, Agio.MODULES.BuyValidation, Agio.MODULES.BuyLot
	local State, Refusal = Agio.Enums.BuyButtonState, Agio.Enums.PurchaseRefusal
	local Valid = Agio.Enums.BuyValidation

	local item = { id = 2589, key = "i:2589", name = "Lino" }

	local function Commodity(auctionID)
		return { isCommodity = true, itemID = 2589, auctionID = auctionID, price = 100, qty = 5, maxTotalCost = 500 }
	end

	local function Single(auctionID, price)
		return { isCommodity = false, itemID = 2589, auctionID = auctionID, price = price, qty = 1 }
	end

	-- Runs fn(env) in one mode with the buy service stubbed and the market reference set to `market` (nil: none). env records
	-- what the client was asked, the presenter's modals and toasts and the refusals. Everything is restored afterwards.
	local function InMode(quick, market, fn)
		local Buy, PE, Query = Agio.AH.Buy, Agio.PriceEngine, Agio.AH.Query
		local savedPct = Agio.Config.Get("safeBuyMaxPctMarket")
		local saved = {
			Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity,
			Query.GetSearchOffers, PE.GetReference, _G.C_Timer,
		}
		local env = { calls = {}, cbs = {}, modals = {}, toasts = {}, refusals = {}, closes = 0, fresh = nil }
		Buy.StartCommodity = function(_, qty, _, onReady, onComplete, _, _, allowPriceChange)
			env.calls[#env.calls + 1] = "start:" .. tostring(qty)
			env.cbs.onReady, env.cbs.onComplete, env.cbs.allowPriceChange = onReady, onComplete, allowPriceChange
			return true
		end
		Buy.ConfirmCommodity = function(_, qty)
			env.calls[#env.calls + 1] = "confirm:" .. tostring(qty)
			return true
		end
		Buy.BuySingle = function(auctionID, _, _, _, _, _, onComplete)
			env.calls[#env.calls + 1] = "single:" .. tostring(auctionID)
			env.cbs.onSingle = onComplete
			return true
		end
		Buy.CancelPendingCommodity = function() env.calls[#env.calls + 1] = "cancel" end
		Query.GetSearchOffers = function() return env.fresh or {} end
		PE.GetReference = function() return market end
		Agio.Config.Set("safeBuyMaxPctMarket", 120)
		Agio.Config.Set("ahGoblinMode", quick)
		_G.C_Timer = nil
		Coord.ResetForTests()
		Coord.SetPresenter({
			ConfirmPrompt = function(prompt, onConfirm, onCancel)
				env.modals[#env.modals + 1] = { prompt = prompt, accept = onConfirm, cancel = onCancel }
				return { id = #env.modals }
			end,
			CloseConfirm = function() env.closes = env.closes + 1 end,
			ShowRefusal = function(reason) env.refusals[#env.refusals + 1] = reason end,
			ShowOfferGone = function() end,
			Notify = function(severity, message) env.toasts[#env.toasts + 1] = { severity = severity, message = message } end,
			AfterPurchase = function() end,
		})
		local ok, err = pcall(fn, env)
		Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity = saved[1], saved[2], saved[3], saved[4]
		Query.GetSearchOffers, PE.GetReference, _G.C_Timer = saved[5], saved[6], saved[7]
		Agio.Config.Set("safeBuyMaxPctMarket", savedPct)
		Agio.Config.Set("ahGoblinMode", false)
		Coord.ResetForTests()
		if not ok then error(err, 0) end
	end

	-- Both modes, one after the other: fn(env, quick).
	local function BothModes(market, fn)
		for _, quick in ipairs({ false, true }) do
			InMode(quick, market, function(env) fn(env, quick) end)
		end
	end

	local function Confirm(env, quick, offer)
		if quick then
			Coord.Click(item, offer, nil, nil, 5)
		else
			env.modals[#env.modals].accept()
		end
	end

	Test("Parity: an empty quantity field buys nothing and asks for a quantity in both modes", function()
		BothModes(nil, function(env, quick)
			local offer = Commodity(31)
			local plan, reason = Coord.PlanRow(item, offer, { offer }, "")
			AssertEq(plan, nil, (quick and "Quick" or "Ask") .. ": an empty field plans nothing")
			AssertEq(reason, Valid.QTY_REQUIRED, (quick and "Quick" or "Ask") .. ": and asks for a quantity")
			AssertEq(#env.calls, 0, (quick and "Quick" or "Ask") .. ": the client is never asked")
		end)
	end)

	Test("Parity: the profitable lot is mode-neutral: the same batch, and no mode is read for it", function()
		local offers = {
			{ id = 1, qty = 4, price = 900, unitPrice = 900, isCommodity = true },
			{ id = 2, qty = 6, price = 950, unitPrice = 950, isCommodity = true },
			{ id = 3, qty = 3, price = 1400, unitPrice = 1400, isCommodity = true },
		}
		local first = Lot.ProfitBatch(offers, 3)
		local second = Lot.ProfitBatch(offers, 3)
		AssertEq(first.units, second.units, "the same batch units every time")
		AssertTrue(first.units > 0, "a profitable lot exists")
		local file = assert(io.open("Agio_AH/Modules/Buy/BuyLot.lua", "rb"))
		local source = file:read("*a")
		file:close()
		AssertEq(source:find("ahGoblinMode", 1, true), nil, "BuyLot never reads the mode")
		AssertEq(source:find("Agio.Config", 1, true), nil, "BuyLot reads no preference")
	end)

	Test("Parity: a commodity quote above the plan or for another quantity is rejected in both modes, with nothing sent", function()
		BothModes(nil, function(env, quick)
			local offer = Commodity(31)
			local key = BV.OfferKey(offer)
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(env.cbs.allowPriceChange, nil, "the quote never allows a price above the plan")
			env.cbs.onReady(false, 120, 600, Refusal.PRICE_CHANGED)
			env.cbs.onComplete(false, Refusal.PRICE_CHANGED)
			AssertEq(env.calls[#env.calls], "start:5", "only the quote was asked")
			AssertEq(Coord.GetButtonState(key), State.IDLE, "the row is idle: no Confirmar for a higher price")
			AssertEq(#env.modals, 0, (quick and "Quick" or "Ask") .. ": no modal shows the higher total")
			AssertEq(env.refusals[#env.refusals], Refusal.PRICE_CHANGED, "the player is told the price changed")
			AssertTrue(table.concat(env.calls, ","):find("confirm:", 1, true) == nil, "no confirmation was sent")
		end)
	end)

	Test("Parity: a price that moves after the quote aborts the purchase in both modes", function()
		BothModes(nil, function(env, quick)
			local offer = Commodity(31)
			local key = BV.OfferKey(offer)
			Coord.Click(item, offer, nil, nil, 5)
			env.cbs.onReady(true, 100, 500, nil, false)
			AssertEq(Coord.GetButtonState(key), quick and State.PENDING_CONFIRM or State.IN_FLIGHT, "the quote waits")
			-- The fresh cheapest offers cost more for the same quantity than the quoted total.
			env.fresh = { { id = 9, qty = 5, price = 120, unitPrice = 120, isCommodity = true } }
			Coord.OnSearchResults(2589)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "the row is idle, nothing bought")
			AssertEq(env.calls[#env.calls], "cancel", "the quote is dropped in the buy service")
			AssertEq(env.closes, quick and 0 or 1, "Ask Mode closes its modal as a cancel; Quick had no modal")
			AssertEq(env.refusals[#env.refusals], Refusal.PRICE_CHANGED, "the player is told the price changed")
			AssertTrue(table.concat(env.calls, ","):find("confirm:", 1, true) == nil, "no confirmation was sent")
			-- A late click on the row (Quick) or Confirmar in the modal (Ask) sends nothing.
			if quick then
				Coord.Click(item, offer, nil, nil, 5)
			else
				env.modals[#env.modals].accept()
			end
			AssertTrue(table.concat(env.calls, ","):find("confirm:", 1, true) == nil, "a late confirmation sends nothing")
		end)
	end)

	Test("Parity: over the price limit the modal is short, Quick opens no toast, and the red quote bar says the limit", function()
		-- A single listing 50 % over a market of 1000 is over the safe-buy ceiling (120 %).
		local single = Single(41, 5000)
		InMode(false, 1000, function(env)
			Coord.Click(item, single, nil, nil, 1)
			AssertEq(#env.modals, 1, "Ask Mode: one modal")
			AssertEq(env.modals[1].prompt.title, BV.Text("ask_market_title", 500), "the title says how far over the market it is")
			AssertEq(env.modals[1].prompt.message, BV.Text("ask_question", item.name, 1, Agio.Money.Format(5000)), "the message is the question alone")
			AssertEq(env.modals[1].prompt.severity, "warn", "as a warning")
		end)
		InMode(true, 1000, function(env)
			Coord.Click(item, single, nil, nil, 1)
			AssertEq(#env.modals, 0, "Quick: no modal")
			AssertEq(#env.toasts, 0, "Quick: no toast")
			local bar = Coord.PriceWarning(item, nil, 1, 5000)
			AssertTrue(bar ~= nil and bar:find(BV.Text("bar_market", 500, 120), 1, true) ~= nil, "the bar says the price and the limit")
			AssertEq(Coord.PriceWarning(item, nil, 1, 1100), nil, "110 % is under the limit: no warning")
			AssertEq(Coord.PriceWarning(item, nil, 0, 0), nil, "nothing quoted: no warning")
		end)
	end)

	Test("Parity: a plain single listing under the ceiling waits for the row's Confirmar in Quick and is asked first in Ask Mode", function()
		local auction = Single(42, 1000)
		InMode(true, nil, function(env)
			Coord.Click(item, auction, nil, nil, 1)
			AssertEq(#env.calls, 0, "Quick sends nothing on the first click (#57)")
			AssertEq(#env.modals, 0, "with no modal")
			AssertEq(#env.toasts, 0, "and no toast: there is no warning")
			Coord.Click(item, auction, nil, nil, 1)
			AssertEq(env.calls[#env.calls], "single:42", "the Confirmar click buys")
		end)
		InMode(false, nil, function(env)
			Coord.Click(item, auction, nil, nil, 1)
			AssertEq(#env.calls, 0, "Ask Mode sends nothing before the modal is confirmed")
			AssertEq(#env.modals, 1, "Ask Mode asks first")
			env.modals[1].accept()
			AssertEq(env.calls[#env.calls], "single:42", "and buys when the modal is confirmed")
		end)
	end)

	Test("Parity: a single listing over the ceiling waits for its confirmation in both modes (the modal in Ask, the row's Confirmar in Quick)", function()
		local auction = Single(43, 5000)
		local key = BV.OfferKey(auction)
		BothModes(1000, function(env, quick)
			Coord.Click(item, auction, nil, nil, 1)
			AssertEq(#env.calls, 0, (quick and "Quick" or "Ask") .. ": nothing is bought before the confirmation")
			if quick then
				AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "Quick: the row asks for its Confirmar click")
			else
				AssertEq(#env.modals, 1, "Ask Mode: the modal asks")
			end
			Confirm(env, quick, auction)
			AssertEq(env.calls[#env.calls], "single:43", (quick and "Quick" or "Ask") .. ": the confirmation buys the lot")
			env.cbs.onSingle(true)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
		end)
	end)

	Test("Parity: a commodity quote is asked from the row click in both modes, through the same client call", function()
		BothModes(nil, function(env, quick)
			local offer = Commodity(31)
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(env.calls[#env.calls], "start:5", (quick and "Quick" or "Ask") .. ": the quote is asked from the click")
			AssertEq(env.cbs.allowPriceChange, nil, (quick and "Quick" or "Ask") .. ": the quote never allows a higher price")
		end)
	end)
end
