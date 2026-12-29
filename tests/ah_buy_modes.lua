-- Offline tests for the purchase policy (BuyPolicy, BuyLot), the Sniper's direct lot (BuyModeSniper) and the BuyCoordinator
-- state machine, in both Ask Mode and Quick. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_buy_modes.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Lot, Policy, Sniper = Agio.MODULES.BuyLot, Agio.MODULES.BuyPolicy, Agio.MODULES.BuyModeSniper
	local Coord, BV = Agio.MODULES.BuyCoordinator, Agio.MODULES.BuyValidation
	local Valid, Confirm, BuyMode, State = Agio.Enums.BuyValidation, Agio.Enums.BuyConfirm, Agio.Enums.BuyMode, Agio.Enums.BuyButtonState
	local Refusal = Agio.Enums.PurchaseRefusal

	local function Offers()
		return {
			{ id = 1, auctionID = 11, itemID = 2589, price = 100, unitPrice = 100, qty = 5, isCommodity = true },
			{ id = 2, auctionID = 12, itemID = 2589, price = 120, unitPrice = 120, qty = 10, isCommodity = true },
		}
	end

	-- ---------------------------------------------------------------- Quantity and policy (both modes)
	Test("Quantity: every mode buys nothing from an empty field and asks for a quantity; a typed number buys from the cheapest row, 0 buys nothing", function()
		local offers = Offers()
		local item = { maxStack = 20 }
		local plan, why = BV.PlanRowPurchase(item, offers[2], offers, "")
		AssertEq(plan, nil, "an empty field plans nothing")
		AssertEq(why, Valid.QTY_REQUIRED, "and asks for a quantity (Ask Mode: a modal, Quick: a toast)")
		plan, why = BV.PlanRowPurchase(item, offers[2], offers, "7")
		AssertEq(why, Valid.OK, "a typed number plans")
		AssertEq(plan.units, 7, "exactly that many units")
		AssertEq(plan.lots[1].offer.auctionID, 11, "starting from the cheapest row")
		plan, why = BV.PlanRowPurchase(item, offers[2], offers, "0")
		AssertEq(why, Valid.EMPTY, "0 buys nothing")
		plan, why = BV.PlanRowPurchase({ maxStack = 1 }, offers[2], offers, "")
		AssertEq(why, Valid.OK, "a non-stackable item buys its single piece whatever the field says")
		AssertEq(plan.units, 1, "one piece")
		AssertEq(plan.lots[1].offer.auctionID, 12, "that very row")
	end)

	Test("BuyLot.CountText: the singular shows its number too", function()
		AssertEq(Lot.CountText("%d batch", "%d batches", 1), "1 batch", "one")
		AssertEq(Lot.CountText("%d batch", "%d batches", 3), "3 batches", "several")
	end)

	Test("BuyPolicy.Decide (Ask Mode): always one prompt, which becomes a warning over the safe-buy ceiling", function()
		local offer = Offers()[1]
		local d = Policy.Decide({ item = { name = "Lino" }, offer = offer, qty = 5, ask = true, safe = { needsConfirm = false } })
		AssertEq(d.confirm, Confirm.PROMPT, "Ask Mode confirms with the modal")
		AssertEq(d.mode, BuyMode.ASK, "the decision names its mode")
		AssertEq(d.prompt.severity, "info", "no warning below the ceiling")
		AssertEq(d.warning, false, "and no warning flag")
		AssertEq(d.totalPrice, 500, "total of the units")
		local warn = Policy.Decide({
			item = { name = "Lino" }, offer = offer, qty = 5, ask = true,
			safe = { needsConfirm = true, reason = "market_ceiling", info = { unitPrice = 100, pct = 130, limitPct = 120 } },
		})
		AssertEq(warn.confirm, Confirm.PROMPT, "still one prompt")
		AssertEq(warn.prompt.severity, "warn", "the same prompt carries the warning")
		AssertEq(warn.guard, "safe_buy_ceiling", "the ceiling is the warning")
	end)

	Test("BuyPolicy.Decide (Quick): every purchase waits for the row's Confirmar; the prompt is the same as the modal", function()
		local offer = Offers()[1]
		local plain = Policy.Decide({ item = { name = "Lino" }, offer = offer, qty = 5, ask = false, safe = { needsConfirm = false } })
		AssertEq(plain.confirm, Confirm.GUARD, "even without a warning, the row's Confirmar click confirms (#57)")
		AssertEq(plain.warning, false, "no warning")
		local money = 1000
		local guarded = Policy.Decide({ item = {}, offer = offer, qty = 5, money = money, ask = false, safe = { needsConfirm = false } })
		AssertEq(guarded.confirm, Confirm.GUARD, "500 of 1000 is over 25 %: the row's Confirmar asks")
		AssertEq(guarded.guard, "wallet_share_25", "the wallet guard")
		local asModal = Policy.Decide({ item = {}, offer = offer, qty = 5, money = money, ask = true, safe = { needsConfirm = false } })
		AssertEq(asModal.prompt.message, guarded.prompt.message, "the same question in both modes")
		AssertEq(asModal.confirm, Confirm.PROMPT, "only the presentation differs: the modal")
		local safe = Policy.Decide({
			item = {}, offer = offer, qty = 5, money = 100000, ask = false,
			safe = { needsConfirm = true, reason = "market_ceiling", info = { unitPrice = 100, pct = 130, limitPct = 120 } },
		})
		AssertEq(safe.guard, "safe_buy_ceiling", "the safe-buy ceiling is checked first")
		AssertEq(Lot.ExceedsWalletShare(0, 1000), false, "a zero cost never warns")
		AssertEq(Lot.ExceedsWalletShare(300, 0), false, "an unknown wallet never warns")
	end)

	-- ---------------------------------------------------------------- Sniper
	Test("BuyModeSniper.Decide: a captured lot is bought directly, with no prompt and no guard", function()
		local offer = { isSniper = true, isCommodity = true, price = 40, qty = 20 }
		local d = Sniper.Decide({ offer = offer })
		AssertEq(d.confirm, Confirm.NONE, "no confirmation")
		AssertEq(d.mode, BuyMode.SNIPER, "its own mode")
		AssertEq(d.units, 20, "the whole lot")
		AssertEq(d.totalPrice, 800, "its total")
	end)

	-- ---------------------------------------------------------------- Coordinator
	local function WithStubbedBuy(fn)
		local Buy = Agio.AH.Buy
		local orig = { Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity }
		local calls = {}
		local cbs = {}
		Buy.StartCommodity = function(itemID, qty, unitPrice, onReady, onComplete, _, _, allowPriceChange)
			calls[#calls + 1] = "start:" .. tostring(qty)
			cbs.onReady, cbs.onComplete, cbs.allowPriceChange = onReady, onComplete, allowPriceChange
			return true
		end
		Buy.ConfirmCommodity = function(itemID, qty)
			calls[#calls + 1] = "confirm:" .. tostring(qty)
			return true
		end
		Buy.BuySingle = function(auctionID, _, _, _, _, _, onComplete)
			calls[#calls + 1] = "single:" .. tostring(auctionID)
			cbs.onSingle = onComplete
			return true
		end
		Buy.CancelPendingCommodity = function() calls[#calls + 1] = "cancel" end
		Coord.ResetForTests()
		local ok, err = pcall(fn, calls, cbs)
		Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity = orig[1], orig[2], orig[3], orig[4]
		Coord.ResetForTests()
		if not ok then error(err, 0) end
	end

	-- A test that runs with the saved mode set and no market reference (the safe-buy ceiling does not apply to it).
	local function QuietTest(goblin, name, fn)
		Test(name, function()
			local PE = Agio.PriceEngine
			local savedRef = PE.GetReference
			PE.GetReference = function() return nil end
			Agio.Config.Set("ahGoblinMode", goblin)
			local ok, err = pcall(fn)
			PE.GetReference = savedRef
			Agio.Config.Set("ahGoblinMode", false)
			if not ok then error(err, 0) end
		end)
	end

	-- Runs fn with the market reference of every purchase set to `ref` (nil: no market), then restores it.
	local function WithMarket(ref, fn)
		local PE = Agio.PriceEngine
		local savedRef = PE.GetReference
		PE.GetReference = function() return ref end
		local ok, err = pcall(fn)
		PE.GetReference = savedRef
		if not ok then error(err, 0) end
	end

		-- Runs fn with the saved Goblin mode, the market reference of every purchase (nil: no market) and the safe-buy ceiling at
		-- 120 %, then restores all three even when fn fails.
		local function WithCase(goblin, ref, fn)
			local PE = Agio.PriceEngine
			local savedRef, savedPct = PE.GetReference, Agio.Config.Get("safeBuyMaxPctMarket")
			PE.GetReference = function() return ref end
			Agio.Config.Set("safeBuyMaxPctMarket", 120)
			Agio.Config.Set("ahGoblinMode", goblin)
			local ok, err = pcall(fn)
			PE.GetReference = savedRef
			Agio.Config.Set("safeBuyMaxPctMarket", savedPct)
			Agio.Config.Set("ahGoblinMode", false)
			if not ok then error(err, 0) end
		end

	Test("BuyCoordinator.ReadMode: Sniper lots are direct, otherwise the saved mode decides", function()
		Agio.Config.Set("ahGoblinMode", false)
		AssertEq(Coord.ReadMode({}), BuyMode.ASK, "Ask Mode")
		AssertEq(Coord.ReadMode({ isSniper = true }), BuyMode.SNIPER, "Sniper")
		Agio.Config.Set("ahGoblinMode", true)
		AssertEq(Coord.ReadMode({}), BuyMode.GOBLIN, "Goblin Mode")
		Agio.Config.Set("ahGoblinMode", false)
	end)

	QuietTest(true, "BuyCoordinator: a commodity goes IDLE -> IN_FLIGHT -> PENDING_CONFIRM -> IN_FLIGHT -> IDLE on the player's two clicks (Goblin)", function()
		WithStubbedBuy(function(calls, cbs)
			local offer = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 11, price = 100, qty = 5 }
			local item = { id = 2589, name = "Lino" }
			local key = BV.OfferKey(offer)
			local done = 0
			local seen = {}
			Agio.Events.On("AH_BUY_STATE", function(k, st) if k == key then seen[#seen + 1] = st end end)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "idle at the start")
			Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
			AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the quote is asked")
			Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
			AssertEq(#calls, 2, "a click while in flight is ignored (cancel from the reset, then one start)")
			cbs.onReady(true)
			AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote is ready: the button asks to confirm")
			Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
			AssertEq(calls[#calls], "confirm:5", "the second click confirms")
			AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
			cbs.onComplete(true)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
			AssertEq(done, 1, "onDone ran once, only after the server confirmed")
			AssertEq(table.concat(seen, ","), "IN_FLIGHT,PENDING_CONFIRM,IN_FLIGHT,IDLE", "every transition was published")
		end)
	end)

	Test("BuyCoordinator: a failed quote or a refused purchase returns the offer to IDLE and shows the refusal", function()
		WithStubbedBuy(function(_, cbs)
			local shown = {}
			Coord.SetPresenter({ ShowRefusal = function(r) shown[#shown + 1] = r end, Notify = function() end })
			local offer = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 11, price = 100, qty = 5 }
			local key = BV.OfferKey(offer)
			Coord.Click({ id = 2589 }, offer, nil, nil, 5)
			cbs.onReady(false)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "no quote: idle again")
			cbs.onComplete(false, Refusal.PRICE_CHANGED)
			AssertEq(shown[#shown], Refusal.PRICE_CHANGED, "the refusal is shown once")
			cbs.onComplete(false, Refusal.CANCELLED)
			AssertEq(#shown, 1, "a cancel is not shown")
		end)
	end)

	-- Sniper attempts: the window calls BeginBuy on every accepted click and passes its onEnd, so each accepted click must end
	-- exactly once or the Sniper's pause would never be balanced.
	local function EndsRecorder()
		local ends = {}
		local function EndOf(i)
			return function(purchased) ends[#ends + 1] = i .. ":" .. tostring(purchased) end
		end
		return ends, EndOf
	end

	QuietTest(true, "BuyCoordinator: Sniper: the quote click and its confirm click each end their attempt exactly once, with the purchase", function()
		WithStubbedBuy(function(calls, cbs)
			local offer = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 11, price = 100, qty = 5 }
			local item = { id = 2589, name = "Lino" }
			local key = BV.OfferKey(offer)
			local ends, EndOf = EndsRecorder()
			Coord.Click(item, offer, nil, nil, 5, EndOf(1))
			cbs.onReady(true)
			AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote is ready")
			Coord.Click(item, offer, nil, nil, 5, EndOf(2))
			AssertEq(calls[#calls], "confirm:5", "the second click confirms")
			AssertEq(#ends, 0, "no attempt ends before the server answers")
			cbs.onComplete(true)
			AssertEq(table.concat(ends, ","), "1:true,2:true", "both attempts end once, and the purchase counts for both")
			cbs.onComplete(true)
			AssertEq(#ends, 2, "a repeated completion ends nothing again")
		end)
	end)

	QuietTest(true, "BuyCoordinator: Sniper: a refused confirm ends both attempts once, with no purchase", function()
		WithStubbedBuy(function(calls, cbs)
			Coord.SetPresenter({ ShowRefusal = function() end, Notify = function() end })
			Agio.AH.Buy.ConfirmCommodity = function(_, qty)
				calls[#calls + 1] = "confirm:" .. tostring(qty)
				return false, Refusal.CALL_FAILED
			end
			local offer = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 11, price = 100, qty = 5 }
			local item = { id = 2589, name = "Lino" }
			local key = BV.OfferKey(offer)
			local ends, EndOf = EndsRecorder()
			Coord.Click(item, offer, nil, nil, 5, EndOf(1))
			cbs.onReady(true)
			Coord.Click(item, offer, nil, nil, 5, EndOf(2))
			AssertEq(Coord.GetButtonState(key), State.IDLE, "a refused confirm returns the row to idle")
			AssertEq(table.concat(ends, ","), "1:false,2:false", "both attempts end once, without a purchase")
		end)
	end)

	QuietTest(true, "BuyCoordinator: Sniper: a confirm refused as busy is never parked: its click ends at once, the quote stays for the next click", function()
		WithStubbedBuy(function(calls, cbs)
			local refusals, refuse = 0, true
			Coord.SetPresenter({ ShowRefusal = function() refusals = refusals + 1 end, Notify = function() end })
			Agio.AH.Buy.ConfirmCommodity = function(_, qty)
				calls[#calls + 1] = "confirm:" .. tostring(qty)
				if refuse then
					return false, Refusal.BUSY
				end
				return true
			end
			local offer = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 11, price = 100, qty = 5 }
			local item = { id = 2589, name = "Lino" }
			local key = BV.OfferKey(offer)
			local ends, EndOf = EndsRecorder()
			Coord.Click(item, offer, nil, nil, 5, EndOf(1))
			cbs.onReady(true)
			Coord.Click(item, offer, nil, nil, 5, EndOf(2))
			AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "refused for now: the quote stays ready")
			AssertEq(table.concat(ends, ","), "2:false", "the refused click ends at once; the quote's own attempt stays open")
			AssertEq(refusals, 0, "no refusal toast")
			refuse = false
			Coord.Click(item, offer, nil, nil, 5, EndOf(3))
			AssertEq(calls[#calls], "confirm:5", "the next click confirms")
			cbs.onComplete(true)
			AssertEq(table.concat(ends, ","), "2:false,1:true,3:true", "the quote's attempt and the confirming click end once, with the purchase")
		end)
	end)

		Test("BuyCoordinator: a non-commodity auction buys with one click in Goblin Mode (a Sniper lot under the ceiling) and needs its auctionID", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(true, nil, function()
					local notified = {}
					Coord.SetPresenter({ ShowRefusal = function() end, Notify = function(sev) notified[#notified + 1] = sev end })
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 21, price = 5000, qty = 1 }
					local key = BV.OfferKey(offer)
					local done = 0
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, function() done = done + 1 end)
					AssertEq(calls[#calls], "single:21", "BuySingle is called")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for AUCTION_HOUSE_PURCHASE_COMPLETED")
					cbs.onSingle(true)
					AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
					AssertEq(done, 1, "onDone only after the server confirmed")
					local noId = { isSniper = true, isCommodity = false, itemID = 2589, price = 5000, qty = 1 }
					Coord.Click({ id = 2589 }, noId, nil, nil)
					AssertEq(#calls, 1, "a row without an auctionID is never sent")
					AssertEq(notified[1], "warn", "and the player is told")
				end)
			end)
		end)

	-- Runs fn with Agio.Log captured: every entry is { level, evt, data }.
	local function CaptureLogs(fn)
		local prevLog, logs = Agio.Log, {}
		Agio.Log = function(level, _, evt, _, data)
			logs[#logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		local ok, err = pcall(fn, logs)
		Agio.Log = prevLog
		if not ok then error(err, 0) end
	end

	local function HasEvent(logs, evt)
		for _, entry in ipairs(logs) do
			if entry.evt == evt then return true end
		end
		return false
	end

	Test("BuyCoordinator: Ask Mode commodity asks the quote from the row click, and the modal opens only when it is ready", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", false)
			local shown, accept = {}, nil
			Coord.SetPresenter({
				ConfirmPrompt = function(prompt, onConfirm) shown[#shown + 1] = prompt; accept = onConfirm end,
				ShowRefusal = function() end, Notify = function() end,
			})
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(calls[#calls], "start:5", "the quote is asked straight from the click")
			AssertEq(#shown, 0, "no modal before the server answers")
			AssertEq(cbs.allowPriceChange, nil, "the quote never allows a price above the plan")
			AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the row waits (never Confirmar)")
			cbs.onReady(true, 100, 555, nil, false)
			AssertEq(#shown, 1, "the quote is ready: the modal opens once")
			AssertTrue(shown[1].message:find(Agio.Money.Format(555), 1, true) ~= nil, "the modal shows the quoted total")
			AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "still waiting for the player's Confirmar")
			AssertTrue(type(accept) == "function", "the modal hands its confirm callback")
		end)
	end)

	Test("BuyCoordinator: Ask Mode commodity: Confirmar sends the confirmation, and completion returns the row to IDLE", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", false)
			local accept, done = nil, 0
			Coord.SetPresenter({ ConfirmPrompt = function(_, onConfirm) accept = onConfirm end, ShowRefusal = function() end })
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			CaptureLogs(function(logs)
				Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
				cbs.onReady(true, 100, 500, nil, false)
				accept()
				AssertEq(calls[#calls], "confirm:5", "the modal's Confirmar confirms the quote")
				AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
				AssertEq(done, 0, "nothing is done before the server answers")
				cbs.onComplete(true)
				AssertEq(Coord.GetButtonState(key), State.IDLE, "done: the row shows Comprar again")
				AssertEq(done, 1, "onDone ran once, after the server confirmed")
				local order = {}
				for _, entry in ipairs(logs) do
					if entry.evt:sub(1, 4) == "ask." or entry.evt:sub(1, 6) == "quote." then order[#order + 1] = entry.evt end
				end
				AssertEq(table.concat(order, ","), "quote.start,quote.ready,ask.modal.shown,ask.confirmed",
					"each Ask step is logged in order")
				for _, entry in ipairs(logs) do
					if (entry.evt:sub(1, 4) == "ask." or entry.evt:sub(1, 6) == "quote.") and entry.evt ~= "quote.start" then
						AssertTrue(entry.data.duration ~= nil, entry.evt .. " carries its duration")
					end
				end
			end)
		end)
	end)

	Test("BuyCoordinator: Ask Mode commodity: Cancelar or closing drops the quote, buys nothing and shows no toast", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", false)
			local accept, cancel, refusals = nil, nil, 0
			Coord.SetPresenter({
				ConfirmPrompt = function(_, onConfirm, onCancel) accept, cancel = onConfirm, onCancel end,
				ShowRefusal = function() refusals = refusals + 1 end,
			})
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			CaptureLogs(function(logs)
				Coord.Click(item, offer, nil, nil, 5)
				cbs.onReady(true, 100, 500, nil, false)
				cancel()
				AssertEq(calls[#calls], "cancel", "the quote is dropped in the buy service")
				AssertEq(Coord.GetButtonState(key), State.IDLE, "back to Comprar")
				AssertEq(refusals, 0, "no toast for a cancel")
				AssertTrue(HasEvent(logs, "ask.cancelled"), "the cancel is logged")
				local sentBefore = #calls
				accept()
				AssertEq(#calls, sentBefore, "a late Confirmar after the cancel sends nothing")
			end)
		end)
	end)

	Test("BuyCoordinator: a quote above the plan or for another quantity is a hard stop in both modes", function()
		WithStubbedBuy(function(calls, cbs)
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local function Presenter(shown, refusals)
				return {
					ConfirmPrompt = function(prompt) shown[#shown + 1] = prompt end,
					ShowRefusal = function(reason) refusals[#refusals + 1] = reason end,
					Notify = function() end,
				}
			end
			-- Ask Mode: the accepted quote opens its modal; a re-quote above the plan closes it as a cancel.
			Agio.Config.Set("ahGoblinMode", false)
			local shown, refusals = {}, {}
			Coord.SetPresenter(Presenter(shown, refusals))
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local key = BV.OfferKey(offer)
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(cbs.allowPriceChange, nil, "the quote never allows a price above the plan")
			cbs.onReady(true, 100, 500, nil)
			AssertEq(#shown, 1, "the accepted quote opens the modal")
			cbs.onReady(false, 120, 600, Refusal.PRICE_CHANGED)
			cbs.onComplete(false, Refusal.PRICE_CHANGED)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "the row returns to Comprar")
			AssertEq(refusals[#refusals], Refusal.PRICE_CHANGED, "the player is told the price changed")
			AssertEq(shown[1].title, BV.Text("ask_title"), "the closed modal kept the original question, never a new total")
			AssertTrue(shown[1].message:find(Agio.Money.Format(600), 1, true) == nil, "the higher total was never shown")
			-- Quick: the same rejection leaves the row idle; no Confirmar for a higher price.
			Agio.Config.Set("ahGoblinMode", true)
			local quickShown, quickRefusals = {}, {}
			Coord.SetPresenter(Presenter(quickShown, quickRefusals))
			local otherRow = { isCommodity = true, itemID = 2589, auctionID = 32, price = 100, qty = 5, maxTotalCost = 500 }
			local otherKey = BV.OfferKey(otherRow)
			Coord.Click(item, otherRow, nil, nil, 5)
			AssertEq(calls[#calls], "start:5", "the Quick purchase asks for the quote")
			AssertEq(cbs.allowPriceChange, nil, "Quick never allows a price above the plan")
			cbs.onReady(false, 120, 600, Refusal.PRICE_CHANGED)
			cbs.onComplete(false, Refusal.PRICE_CHANGED)
			AssertEq(Coord.GetButtonState(otherKey), State.IDLE, "Quick never waits to confirm a higher price")
			AssertEq(#quickShown, 0, "Quick opens no modal")
			AssertEq(quickRefusals[#quickRefusals], Refusal.PRICE_CHANGED, "Quick is told the price changed")
			Agio.Config.Set("ahGoblinMode", false)
		end)
	end)

	Test("BuyCoordinator: Ask Mode commodity: a quote that fails leaves the row idle and opens no modal", function()
		WithStubbedBuy(function(_, cbs)
			Agio.Config.Set("ahGoblinMode", false)
			local shown = 0
			Coord.SetPresenter({ ConfirmPrompt = function() shown = shown + 1 end, ShowRefusal = function() end })
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
			local key = BV.OfferKey(offer)
			Coord.Click({ id = 2589, key = "i:2589", name = "Lino" }, offer, nil, nil, 5)
			cbs.onReady(false)
			AssertEq(shown, 0, "no quote, no modal")
			AssertEq(Coord.GetButtonState(key), State.IDLE, "idle again")
		end)
	end)

	Test("BuyCoordinator: Ask Mode commodity: Reset while the modal is open makes its Confirmar a no-op", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", false)
			local accept = nil
			Coord.SetPresenter({ ConfirmPrompt = function(_, onConfirm) accept = onConfirm end, ShowRefusal = function() end })
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
			Coord.Click({ id = 2589, key = "i:2589", name = "Lino" }, offer, nil, nil, 5)
			cbs.onReady(true, 100, 500, nil, false)
			Coord.Reset()
			accept()
			for _, call in ipairs(calls) do
				AssertTrue(call:find("confirm:", 1, true) == nil, "no confirmation after a reset")
			end
		end)
	end)

	Test("BuyCoordinator: Ask Mode non-commodity auction keeps the modal first and buys only after it is accepted", function()
		WithStubbedBuy(function(calls)
			Agio.Config.Set("ahGoblinMode", false)
			local accept = nil
			Coord.SetPresenter({ ConfirmPrompt = function(_, onConfirm) accept = onConfirm end, ShowRefusal = function() end })
			local offer = { isCommodity = false, itemID = 2589, auctionID = 41, price = 5000, qty = 1 }
			Coord.Click({ id = 2589, key = "i:2589", name = "Espada" }, offer, nil, nil, 1)
			AssertEq(#calls, 0, "the modal is shown first, nothing is bought")
			AssertTrue(type(accept) == "function", "the modal hands its confirm callback")
			accept()
			AssertEq(calls[#calls], "single:41", "accepting buys the auction")
		end)
	end)

	QuietTest(true, "BuyCoordinator: Quick item with a wallet warning confirmed while the gate is busy keeps its quote and buys on the next click", function()
		WithStubbedBuy(function(calls)
			local toasts = 0
			Coord.SetPresenter({ ShowRefusal = function() end, Notify = function() toasts = toasts + 1 end })
			local Gate = Agio.AH.Gate
			local savedIsBusy, savedMoney = Gate.IsBusy, _G.GetMoney
			local busy = false
			Gate.IsBusy = function() return busy end
			-- 5000 of 10000 copper is half the wallet: the Quick row shows its warning and waits for its Confirmar.
			_G.GetMoney = function() return 10000 end
			local ok, err = pcall(function()
				local offer = { isCommodity = false, itemID = 2589, auctionID = 42, price = 5000, qty = 1 }
				local item = { id = 2589, key = "i:2589", name = "Espada" }
				local key = BV.OfferKey(offer)
				Coord.Click(item, offer, nil, nil, 1)
				AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the wallet warning waits for Confirmar")
				AssertEq(#calls, 0, "nothing is bought yet")
				busy = true
				Coord.Click(item, offer, nil, nil, 1)
				AssertEq(#calls, 0, "nothing is bought while the gate is busy")
				AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote stays ready")
				busy = false
				Coord.Click(item, offer, nil, nil, 1)
				AssertEq(calls[#calls], "single:42", "the next click buys the auction")
			end)
			Gate.IsBusy, _G.GetMoney = savedIsBusy, savedMoney
			if not ok then error(err, 0) end
		end)
	end)

	Test("BuyCoordinator: Ask Mode commodity fails closed without a presenter, and nothing is quoted", function()
		WithStubbedBuy(function(calls)
			Agio.Config.Set("ahGoblinMode", false)
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
			CaptureLogs(function(logs)
				Coord.Click({ id = 2589, key = "i:2589", name = "Lino" }, offer, nil, nil, 5)
				AssertEq(#calls, 0, "with no presenter no quote is asked")
				AssertTrue(HasEvent(logs, "confirm.unavailable"), "and the refusal is logged")
			end)
		end)
	end)

	Test("AH buy: a client-blocked addon action is logged as a warning with the addon and function names", function()
		local prevIsSecret = _G.issecretvalue
		_G.issecretvalue = function(v) return v == "SECRET" end
		CaptureLogs(function(logs)
			Agio.AH.Buy.OnAddonActionBlocked("forbidden", "Agio_AH", "StartCommoditiesPurchase")
			AssertEq(#logs, 1, "one entry")
			AssertEq(logs[1].level, "warn", "a warning")
			AssertEq(logs[1].evt, "addon.action.blocked", "the blocked-action event")
			AssertEq(logs[1].data.addon, "Agio_AH", "the addon name")
			AssertEq(logs[1].data.func, "StartCommoditiesPurchase", "the function name")
			AssertEq(logs[1].data.kind, "forbidden", "forbidden or blocked")
			Agio.AH.Buy.OnAddonActionBlocked("blocked", "SECRET", 5)
			AssertEq(logs[2].data.addon, nil, "a secret addon name is never read")
			AssertEq(logs[2].data.func, nil, "a non-string function name is dropped")
		end)
		_G.issecretvalue = prevIsSecret
	end)

	Test("BuyCoordinator: the Ask flow texts are es and en", function()
		AssertEq(BV.TEXT.ask_price_changed_title, nil, "there is no 'price updated' prompt: a higher quote is rejected")
		AssertEq(BV.TEXT.ask_price_changed, nil, "and no text offers the new total")
	end)

	-- ---------------------------------------------------------------- Throttled confirm (the quote is kept)
	-- A presenter that accepts every modal at once, so the Goblin guard or prompt (if the wallet triggers one) passes.
	local function AcceptingPresenter(extra)
		local p = {
			ConfirmPrompt = function(_, onConfirm) onConfirm() end,
			ShowRefusal = function() end, Notify = function() end,
		}
		for k, v in pairs(extra or {}) do p[k] = v end
		return p
	end

		-- A Goblin second click the client refuses for now (busy): the quote stays ready, one busy toast, nothing is
		-- sent, and only the next click sends the confirm, once.
		local function GoblinRefusedConfirm(why)
			return function()
				WithStubbedBuy(function(calls, cbs)
					Agio.Config.Set("ahGoblinMode", true)
					local toasts, attempts, confirmed, done = {}, 0, 0, 0
					Coord.SetPresenter(AcceptingPresenter({
						Notify = function(sev, msg) toasts[#toasts + 1] = { sev = sev, msg = msg } end,
					}))
					Agio.AH.Buy.ConfirmCommodity = function(_, qty)
						attempts = attempts + 1
						calls[#calls + 1] = "confirm:" .. tostring(qty)
						if attempts == 1 then
							return false, why
						end
						confirmed = confirmed + 1
						return true
					end
					local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
					local item = { id = 2589, key = "i:2589", name = "Lino" }
					local key = BV.OfferKey(offer)
					local onDone = function() done = done + 1 end
					CaptureLogs(function(logs)
						Coord.Click(item, offer, nil, onDone, 5)
						AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the quote is asked")
						cbs.onReady(true, 100, 500, nil, false)
						AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote is ready: Confirmar")
						Coord.Click(item, offer, nil, onDone, 5)
						AssertEq(calls[#calls], "confirm:5", "the first confirm click is sent")
						AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "refused for now: the quote stays ready")
						AssertEq(#toasts, 1, "one busy toast")
						AssertEq(toasts[1].sev, "warn", "as a warning")
						AssertEq(toasts[1].msg, BV.Text("confirm_busy"), "with the busy text")
						AssertEq(done, 0, "nothing is done")
						AssertTrue(HasEvent(logs, "confirm.busy"), "the refusal is logged")
						Agio.Events.Emit("AH_THROTTLE_READY")
						AssertEq(confirmed, 0, "readiness sends nothing: the player's next click does")
						AssertEq(#toasts, 1, "no second toast")
						Coord.Click(item, offer, nil, onDone, 5)
						AssertEq(confirmed, 1, "the next click sends the confirm, once")
						AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
						Coord.Click(item, offer, nil, onDone, 5)
						AssertEq(confirmed, 1, "a click while in flight sends nothing")
						cbs.onComplete(true)
						AssertEq(done, 1, "onDone ran once")
						AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
					end)
				end)
			end
		end

		Test("BuyCoordinator: Goblin: a second click refused as busy keeps the quote, shows the busy toast and sends on the next click only", GoblinRefusedConfirm(Refusal.BUSY))

		Test("BuyCoordinator: Goblin with the real buy service: a confirm while the client is throttled is sent at the click, once", function()
			local Api, Buy = Agio.AH.Api, Agio.AH.Buy
			local saved = { Api.Has, Api.IsMessageSystemReady, Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase }
			local ready, started, sent = true, 0, {}
			Api.Has = function() return true end
			Api.IsMessageSystemReady = function() return ready end
			Api.StartCommoditiesPurchase = function() started = started + 1 return true end
			Api.ConfirmCommoditiesPurchase = function(itemID, qty) sent[#sent + 1] = itemID .. "x" .. qty return true end
			Agio.AH.Gate.SetStateForTests(nil, false)
			Coord.ResetForTests()
			Agio.Config.Set("ahGoblinMode", true)
			local refusals, done = {}, 0
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			local ok, err = pcall(function()
				Coord.SetPresenter(AcceptingPresenter({ ShowRefusal = function(r) refusals[#refusals + 1] = r end }))
				local onDone = function() done = done + 1 end
				Coord.Click(item, offer, nil, onDone, 5)
				AssertEq(started, 1, "the quote is asked")
				Buy.HandleCommodityPrice(100, 500)
				AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote is ready")
				ready = false
				CaptureLogs(function(logs)
					Coord.Click(item, offer, nil, onDone, 5)
					AssertEq(#sent, 1, "throttled: the confirm is sent at the click, the client queues it")
					AssertEq(sent[1], "2589x5", "for the quoted item and quantity")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
					AssertEq(HasEvent(logs, "confirm.busy"), false, "nothing is refused")
				end)
				ready = true
				Agio.Events.Emit("AH_THROTTLE_READY")
				AssertEq(#sent, 1, "readiness sends nothing more")
				Coord.Click(item, offer, nil, onDone, 5)
				AssertEq(#sent, 1, "a click while in flight sends nothing")
				AssertEq(started, 1, "no new quote was asked")
				Buy.OnCommodityPurchaseSucceeded()
				AssertEq(done, 1, "onDone ran once, after the server confirmed")
				AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
				AssertEq(#refusals, 0, "no refusal shown")
			end)
			Api.Has, Api.IsMessageSystemReady, Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase = saved[1], saved[2], saved[3], saved[4]
			Agio.Config.Set("ahGoblinMode", false)
			Coord.ResetForTests()
			if not ok then error(err, 0) end
		end)

		Test("Row button look: a ready quote keeps its normal look while the client is throttled, and its confirm is sent at the click", function()
			local Api, Buy, Grid = Agio.AH.Api, Agio.AH.Buy, Agio.UI.OfferGrid
			local saved = { Api.Has, Api.IsMessageSystemReady, Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase }
			local ready, sent = true, {}
			Api.Has = function() return true end
			Api.IsMessageSystemReady = function() return ready end
			Api.StartCommoditiesPurchase = function() return true end
			Api.ConfirmCommoditiesPurchase = function(itemID, qty) sent[#sent + 1] = itemID .. "x" .. qty return true end
			Agio.AH.Gate.SetStateForTests(nil, false)
			Coord.ResetForTests()
			Agio.Config.Set("ahGoblinMode", true)
			-- A row button as the view builds it: the label is the only element whose look could change.
			local label = { text = "", alpha = 1 }
			function label:SetText(t) self.text = t end
			function label:GetText() return self.text end
			function label:SetAlpha(a) self.alpha = a end
			function label:SetTextColor() end
			local btn = { _defaultLabel = "Comprar", _label = label }
			function btn:SetScript() end
			function btn:SetWidth() end
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			local confirmText = BV.Text("btn_confirm")
			local ok, err = pcall(function()
				Coord.SetPresenter(AcceptingPresenter())
				Coord.Click(item, offer, nil, function() end, 5)
				Buy.HandleCommodityPrice(100, 500)
				AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote is ready")
				Grid.BindBuyButton(btn, key)
				AssertEq(label.alpha, 1, "a ready quote with a free client looks normal")
				AssertEq(label.text, confirmText, "plain Confirmar label")

				ready = false
				Grid.BindBuyButton(btn, key)
				AssertEq(label.alpha, 1, "throttled: the confirm label keeps its look, the client queues the confirm")
				AssertEq(label.text, confirmText, "the label stays plain, no dots and no count")
				Coord.Click(item, offer, nil, function() end, 5)
				AssertEq(#sent, 1, "the confirm is sent while throttled, once")
				AssertEq(sent[1], "2589x5", "for the quoted item and quantity")
				AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
			end)
			Api.Has, Api.IsMessageSystemReady, Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase = saved[1], saved[2], saved[3], saved[4]
			Agio.AH.Gate.SetStateForTests(nil, false)
			Agio.Config.Set("ahGoblinMode", false)
			Coord.ResetForTests()
			if not ok then error(err, 0) end
		end)

	Test("BuyCoordinator: Goblin: a Comprar click with the same quantity confirms the ready quote; another quantity replaces it", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", true)
			Coord.SetPresenter(AcceptingPresenter())
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			Coord.Click(item, offer, nil, nil, 5)
			cbs.onReady(true, 100, 500, nil, false)
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(calls[#calls], "confirm:5", "the same quantity confirms the ready quote")
			local starts = 0
			for _, c in ipairs(calls) do
				if c:sub(1, 6) == "start:" then starts = starts + 1 end
			end
			AssertEq(starts, 1, "and no second quote is asked")
		end)
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", true)
			Coord.SetPresenter(AcceptingPresenter())
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			Coord.Click(item, offer, nil, nil, 5)
			cbs.onReady(true, 100, 500, nil, false)
			Coord.Click(item, offer, nil, nil, 3)
			AssertEq(calls[#calls - 1], "cancel", "another quantity drops the ready quote")
			AssertEq(calls[#calls], "start:3", "and asks a new quote for that quantity")
			for _, c in ipairs(calls) do
				AssertTrue(c:find("confirm:", 1, true) == nil, "nothing is confirmed with the old quote")
			end
			Agio.Config.Set("ahGoblinMode", false)
		end)
	end)

	Test("BuyCoordinator: Goblin: any other refusal of the confirm drops the quote and shows the refusal", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", true)
			local refusals = {}
			Coord.SetPresenter(AcceptingPresenter({ ShowRefusal = function(r) refusals[#refusals + 1] = r end }))
			Agio.AH.Buy.ConfirmCommodity = function(_, qty)
				calls[#calls + 1] = "confirm:" .. tostring(qty)
				return false, Refusal.CALL_FAILED
			end
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			Coord.Click(item, offer, nil, nil, 5)
			cbs.onReady(true, 100, 500, nil, false)
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(Coord.GetButtonState(key), State.IDLE, "back to Comprar")
			AssertEq(refusals[1], Refusal.CALL_FAILED, "the refusal is shown")
			Coord.Click(item, offer, nil, nil, 5)
			AssertEq(calls[#calls], "start:5", "the dropped quote is not confirmed again: a new quote is asked")
			Agio.Config.Set("ahGoblinMode", false)
		end)
	end)

		Test("BuyCoordinator: Ask Mode: a confirm the client queues while throttled is sent at the Confirmar click, once; the modal closes and nothing shows again", function()
			WithStubbedBuy(function(calls, cbs)
				Agio.Config.Set("ahGoblinMode", false)
				local shown, refusals, attempts, confirmed, done = {}, 0, 0, 0, 0
				Coord.SetPresenter({
					ConfirmPrompt = function(prompt, onConfirm) shown[#shown + 1] = { prompt = prompt, accept = onConfirm } end,
					ShowRefusal = function() refusals = refusals + 1 end, Notify = function() end,
				})
				Agio.AH.Buy.ConfirmCommodity = function(_, qty)
					attempts = attempts + 1
					calls[#calls + 1] = "confirm:" .. tostring(qty)
					confirmed = confirmed + 1
					return true
				end
				local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
				local item = { id = 2589, key = "i:2589", name = "Lino" }
				local key = BV.OfferKey(offer)
				CaptureLogs(function(logs)
					Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(#shown, 1, "the modal opens with the quote")
					shown[1].accept()
					AssertEq(attempts, 1, "the confirm is sent at the click")
					AssertEq(confirmed, 1, "the purchase is confirmed once")
					AssertEq(#shown, 1, "the modal does not show again")
					AssertEq(refusals, 0, "no toast")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the row waits for the server")
					AssertEq(done, 0, "nothing done yet")
					AssertEq(HasEvent(logs, "confirm.busy"), false, "nothing is refused")
					Agio.Events.Emit("AH_THROTTLE_READY")
					AssertEq(attempts, 1, "readiness sends nothing more")
					cbs.onComplete(true)
					AssertEq(done, 1, "onDone ran once, after the server confirmed")
					AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
					AssertEq(#shown, 1, "no modal was shown again")
				end)
			end)
		end)

		Test("BuyCoordinator: Ask Mode: a confirm refused as busy stays in the modal with the busy notice, and nothing is sent until the next Confirmar", function()
			WithStubbedBuy(function(calls, cbs)
				Agio.Config.Set("ahGoblinMode", false)
				local shown, busy, confirmed = {}, true, 0
				Coord.SetPresenter({
					ConfirmPrompt = function(prompt, onConfirm) shown[#shown + 1] = { prompt = prompt, accept = onConfirm } end,
					ShowRefusal = function() end, Notify = function() end,
				})
				Agio.AH.Buy.ConfirmCommodity = function(_, qty)
					calls[#calls + 1] = "confirm:" .. tostring(qty)
					if busy then
						return false, Refusal.BUSY
					end
					confirmed = confirmed + 1
					return true
				end
				local offer = { isCommodity = true, itemID = 2589, auctionID = 32, price = 100, qty = 5 }
				Coord.Click({ id = 2589, key = "i:2589", name = "Lino" }, offer, nil, nil, 5)
				cbs.onReady(true, 100, 500, nil, false)
				shown[1].accept()
				AssertEq(#shown, 2, "the modal shows again")
				AssertTrue(shown[2].prompt.message:find(BV.Text("confirm_busy"), 1, true) == 1, "with the busy notice first")
				Agio.Events.Emit("AH_THROTTLE_READY")
				AssertEq(calls[#calls], "confirm:5", "readiness sent nothing after the refused confirm")
				AssertEq(confirmed, 0, "nothing confirmed by readiness")
				busy = false
				shown[2].accept()
				AssertEq(confirmed, 1, "the next Confirmar sends it, once")
				local sentConfirms = 0
				for _, c in ipairs(calls) do
					if c:sub(1, 8) == "confirm:" then sentConfirms = sentConfirms + 1 end
				end
				AssertEq(sentConfirms, 2, "the refused confirm and the sent one, nothing else")
			end)
		end)

	Test("BuyCoordinator: Ask Mode: any other refusal of the confirm drops the quote, shows the refusal and no modal", function()
		WithStubbedBuy(function(calls, cbs)
			Agio.Config.Set("ahGoblinMode", false)
			local shown, refusals = {}, {}
			Coord.SetPresenter({
				ConfirmPrompt = function(prompt, onConfirm) shown[#shown + 1] = onConfirm end,
				ShowRefusal = function(r) refusals[#refusals + 1] = r end,
			})
			Agio.AH.Buy.ConfirmCommodity = function(_, qty)
				calls[#calls + 1] = "confirm:" .. tostring(qty)
				return false, Refusal.CALL_FAILED
			end
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			local key = BV.OfferKey(offer)
			Coord.Click(item, offer, nil, nil, 5)
			cbs.onReady(true, 100, 500, nil, false)
			shown[1]()
			AssertEq(#shown, 1, "no modal again")
			AssertEq(refusals[1], Refusal.CALL_FAILED, "the refusal is shown")
			AssertEq(Coord.GetButtonState(key), State.IDLE, "back to Comprar")
		end)
	end)

	-- ---------------------------------------------------------------- Goblin guard on a commodity: one modal, no modal buys
	-- Runs a Goblin commodity whose click the wallet guard stops (its cost 500 is over 25 % of `money`), with the real buy
	-- service and the client stubbed. The server quote is given by the test. Every modal's accept runs under a spy: a
	-- StartCommoditiesPurchase sent while a modal callback is on the stack fails the test. `fn(c)` gets the context.
	local function GoblinGuardedCommodity(money, fn)
		local Api, Buy = Agio.AH.Api, Agio.AH.Buy
		local saved = { Api.Has, Api.IsMessageSystemReady, Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase, _G.GetMoney }
		local PE = Agio.PriceEngine
		local savedRef = PE.GetReference
		local started, confirmed, shown, inModal, done, notes = {}, {}, {}, 0, 0, {}
		Api.Has = function() return true end
		Api.IsMessageSystemReady = function() return true end
		Api.StartCommoditiesPurchase = function(itemID, qty)
			AssertEq(inModal, 0, "StartCommoditiesPurchase is never sent from a modal callback")
			started[#started + 1] = tostring(itemID) .. "x" .. tostring(qty)
			return true
		end
		Api.ConfirmCommoditiesPurchase = function(itemID, qty)
			confirmed[#confirmed + 1] = tostring(itemID) .. "x" .. tostring(qty)
			return true
		end
		_G.GetMoney = function() return money end
		PE.GetReference = function() return nil end
		Agio.AH.Gate.SetStateForTests(nil, false)
		Coord.ResetForTests()
		Agio.Config.Set("ahGoblinMode", true)
		local ok, err = pcall(function()
			Coord.SetPresenter({
				ConfirmPrompt = function(prompt, onConfirm)
					shown[#shown + 1] = { prompt = prompt, accept = function()
						inModal = inModal + 1
						local acceptOk, acceptErr = pcall(onConfirm)
						inModal = inModal - 1
						if not acceptOk then error(acceptErr, 0) end
					end }
					return {}
				end,
				CloseConfirm = function() end,
				ShowRefusal = function() end,
				Notify = function(severity, message) notes[#notes + 1] = { severity = severity, message = message } end,
			})
			local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
			local item = { id = 2589, key = "i:2589", name = "Lino" }
			Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
			fn({
				Buy = Buy, started = started, confirmed = confirmed, shown = shown, done = function() return done end,
				notes = notes, offer = offer, item = item, key = BV.OfferKey(offer),
			})
		end)
		Api.Has, Api.IsMessageSystemReady, Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase, _G.GetMoney = saved[1], saved[2], saved[3], saved[4], saved[5]
		PE.GetReference = savedRef
		Agio.Config.Set("ahGoblinMode", false)
		Coord.ResetForTests()
		Agio.AH.Gate.SetStateForTests(nil, false)
		if not ok then error(err, 0) end
	end

	Test("Quick commodity over the wallet guard: the quote is asked from the row click, the warning opens no toast and no modal, and the row's Confirmar sends it", function()
		GoblinGuardedCommodity(1000, function(c)
			AssertEq(c.started[1], "2589x5", "the quote is asked from the row click")
			AssertEq(#c.shown, 0, "no modal before the server answers")
			c.Buy.HandleCommodityPrice(100, 500)
			AssertEq(#c.shown, 0, "Quick opens no modal, whatever the warning")
			AssertEq(Coord.GetButtonState(c.key), State.PENDING_CONFIRM, "the row waits for its Confirmar click")
			AssertEq(#c.notes, 0, "no toast: the red quote bar of the Buy tab carries the warning")
			AssertEq(#c.confirmed, 0, "nothing confirmed before the row's click")
			Coord.Click(c.item, c.offer, nil, nil, 5)
			AssertEq(c.confirmed[1], "2589x5", "the row's Confirmar sends the confirmation")
			AssertEq(#c.started, 1, "and never starts the purchase again")
			c.Buy.OnCommodityPurchaseSucceeded()
			AssertEq(c.done(), 1, "onDone ran once, after the server confirmed")
			AssertEq(Coord.GetButtonState(c.key), State.IDLE, "done")
		end)
	end)

	Test("Quick commodity below the share: the quote gets no warning, and the row's Confirmar is still the one confirmation", function()
		GoblinGuardedCommodity(1000, function(c)
			c.Buy.HandleCommodityPrice(40, 200)
			AssertEq(#c.shown, 0, "no modal in Quick")
			AssertEq(#c.notes, 0, "the quoted 200 is under 25 % of 1000: no warning toast")
			AssertEq(Coord.GetButtonState(c.key), State.PENDING_CONFIRM, "the row still waits for the Confirmar click")
			Coord.Click(c.item, c.offer, nil, nil, 5)
			AssertEq(c.confirmed[1], "2589x5", "the Confirmar click sends the confirmation")
			AssertEq(#c.started, 1, "the quote was asked once")
		end)
	end)

	-- ---------------------------------------------------------------- Sniper purchase attempts (onEnd)
	-- Runs fn with BuySingle replaced by `stub`, and restores it afterwards.
	local function WithBuySingle(stub, fn)
		local Buy = Agio.AH.Buy
		local orig = Buy.BuySingle
		Buy.BuySingle = stub
		Coord.ResetForTests()
		local ok, err = pcall(fn)
		Buy.BuySingle = orig
		Coord.ResetForTests()
		if not ok then error(err, 0) end
	end

		-- The Sniper's direct buys run in Goblin Mode with no market reference: no ceiling check and no Ask question.
		Test("Sniper attempt: a start the client queues is not refused: the button is in flight, a second click starts none, and the attempt ends with its result", function()
			WithCase(true, nil, function()
				local calls, ends, finish = 0, {}, nil
				WithBuySingle(function(_, _, _, _, _, _, onComplete)
					calls = calls + 1
					finish = onComplete
					return true
				end, function()
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 31, price = 5000, qty = 1 }
					local key = BV.OfferKey(offer)
					local function onEnd(purchased) ends[#ends + 1] = purchased end
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, nil, nil, onEnd)
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the start is sent and the row waits for its answer")
					AssertEq(calls, 1, "the start was sent once")
					AssertEq(#ends, 0, "the attempt stays open until its result")
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, nil, nil, onEnd)
					AssertEq(calls, 1, "a click while the button is in flight sends nothing")
					AssertEq(#ends, 0, "and ends nothing")
					finish(true)
					AssertEq(#ends, 1, "the attempt ends once")
					AssertEq(ends[1], true, "with the purchase")
				end)
			end)
		end)

		Test("Sniper attempt: a confirmed purchase ends with purchased true, once, after onDone", function()
			WithCase(true, nil, function()
				local cbs, order = nil, {}
				WithBuySingle(function(_, _, _, _, _, _, onComplete) cbs = onComplete return true end, function()
					Coord.SetPresenter({ ShowRefusal = function() end, Notify = function() end })
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 32, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, function() order[#order + 1] = "done" end, nil,
						function(purchased) order[#order + 1] = "end:" .. tostring(purchased) end)
					cbs(true)
					AssertEq(table.concat(order, ","), "done,end:true", "onDone first, then the attempt ends with purchased")
				end)
			end)
		end)

		Test("Sniper attempt: a refusal, a game error or the Auction House closing ends the attempt with purchased false", function()
			WithCase(true, nil, function()
				local cbs, ends = nil, {}
				WithBuySingle(function(_, _, _, _, _, _, onComplete) cbs = onComplete return true end, function()
					local shown = {}
					Coord.SetPresenter({ ShowRefusal = function(r) shown[#shown + 1] = r end, Notify = function() end })
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 33, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, nil, nil, function(p) ends[#ends + 1] = p end)
					cbs(false, Refusal.AH_CLOSED)
					AssertEq(#ends, 1, "the Auction House closing ends the attempt")
					AssertEq(ends[1], false, "without a purchase")
					AssertEq(#shown, 0, "a closing is not shown as a refusal")
				end)
				WithBuySingle(function(_, _, _, _, _, _, onComplete) cbs = onComplete return true end, function()
					local shown = {}
					Coord.SetPresenter({ ShowRefusal = function(r) shown[#shown + 1] = r end, Notify = function() end })
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 34, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, nil, nil, function(p) ends[#ends + 1] = p end)
					cbs(false, Refusal.GAME_ERROR)
					AssertEq(#ends, 2, "a game error ends the attempt")
					AssertEq(ends[2], false, "without a purchase")
					AssertEq(shown[1], Refusal.GAME_ERROR, "and the refusal is shown")
				end)
			end)
		end)

		Test("Sniper attempt: a refused start and a row without auctionID end the attempt with purchased false", function()
			WithCase(true, nil, function()
				local ends = {}
				WithBuySingle(function() return false, Refusal.ABORTED end, function()
					Coord.SetPresenter({ ShowRefusal = function() end, Notify = function() end })
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 35, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, name = "Espada" }, offer, nil, nil, nil, function(p) ends[#ends + 1] = p end)
					AssertEq(#ends, 1, "the refused start ends the attempt")
					AssertEq(ends[1], false, "without a purchase")
				end)
				WithBuySingle(function() return true end, function()
					Coord.SetPresenter({ ShowRefusal = function() end, Notify = function() end })
					local noId = { isSniper = true, isCommodity = false, itemID = 2589, price = 5000, qty = 1 }
					Coord.Click({ id = 2589 }, noId, nil, nil, nil, function(p) ends[#ends + 1] = p end)
					AssertEq(#ends, 2, "a row without auctionID ends its attempt")
					AssertEq(ends[2], false, "without a purchase")
				end)
			end)
		end)

		-- ---------------------------------------------------------------- Sniper in Ask Mode: every lot asks in the modal
		Test("Sniper in Ask Mode: a commodity lot under the ceiling asks in the modal with no warning and buys only after Confirmar", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(false, 100, function()
					local shown = {}
					Coord.SetPresenter({
						ConfirmPrompt = function(p, onConfirm) shown[#shown + 1] = { prompt = p, accept = onConfirm } end,
						ShowRefusal = function() end, Notify = function() end,
					})
					local offer = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 11, price = 100, qty = 5, maxTotalCost = 500 }
					local item = { id = 2589, key = "i:2589", name = "Lino" }
					local key = BV.OfferKey(offer)
					local ends, EndOf = EndsRecorder()
					Coord.Click(item, offer, nil, nil, 5, EndOf(1))
					AssertEq(calls[#calls], "start:5", "the quote is asked from the click")
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(#shown, 1, "the Ask modal opens with the quote")
					AssertEq(shown[1].prompt.severity, "info", "no warning under the ceiling")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the row never shows Confirmar")
					AssertEq(calls[#calls], "start:5", "nothing confirmed before Confirmar")
					shown[1].accept()
					AssertEq(calls[#calls], "confirm:5", "Confirmar sends the confirmation")
					cbs.onComplete(true)
					AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
					AssertEq(table.concat(ends, ","), "1:true", "the attempt ends once, bought")
				end)
			end)
		end)

		Test("Sniper in Ask Mode: an auction lot under the ceiling asks in the modal with no warning and buys only after Confirmar", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(false, 100, function()
					local shown = {}
					Coord.SetPresenter({
						ConfirmPrompt = function(p, onConfirm) shown[#shown + 1] = { prompt = p, accept = onConfirm } end,
						ShowRefusal = function() end, Notify = function() end,
					})
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 12, price = 100, qty = 1 }
					local item = { id = 2589, key = "i:2589", name = "Espada" }
					local key = BV.OfferKey(offer)
					local ends, EndOf = EndsRecorder()
					Coord.Click(item, offer, nil, nil, 1, EndOf(1))
					AssertEq(#shown, 1, "the Ask modal opens first")
					AssertEq(shown[1].prompt.severity, "info", "no warning under the ceiling")
					AssertEq(#calls, 0, "nothing bought before Confirmar")
					shown[1].accept()
					AssertEq(calls[#calls], "single:12", "Confirmar buys the auction")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
					cbs.onSingle(true)
					AssertEq(Coord.GetButtonState(key), State.IDLE, "done")
					AssertEq(table.concat(ends, ","), "1:true", "the attempt ends once, bought")
				end)
			end)
		end)

		Test("Sniper in Ask Mode: a lot over the ceiling asks in the modal with the over-price warning, commodity and auction alike", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(false, 50, function()
					local shown = {}
					Coord.SetPresenter({
						ConfirmPrompt = function(p, onConfirm) shown[#shown + 1] = { prompt = p, accept = onConfirm } end,
						ShowRefusal = function() end, Notify = function() end,
					})
					local ends, EndOf = EndsRecorder()
					local commodity = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 71, price = 100, qty = 5, maxTotalCost = 500 }
					Coord.Click({ id = 2589, key = "i:2589", name = "Lino" }, commodity, nil, nil, 5, EndOf(1))
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(#shown, 1, "the commodity asks")
					AssertEq(shown[1].prompt.severity, "warn", "with the over-price warning")
					AssertEq(shown[1].prompt.title, BV.Text("ask_market_title", 200), "under the warning title")
					AssertEq(calls[#calls], "start:5", "nothing confirmed before Confirmar")
					shown[1].accept()
					AssertEq(calls[#calls], "confirm:5", "Confirmar confirms the quote")
					cbs.onComplete(true)
					AssertEq(table.concat(ends, ","), "1:true", "the commodity attempt ends once, bought")

					local auction = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 72, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, key = "i:2589", name = "Espada" }, auction, nil, nil, 1, EndOf(2))
					AssertEq(#shown, 2, "the auction asks")
					AssertEq(shown[2].prompt.severity, "warn", "with the over-price warning")
					AssertEq(shown[2].prompt.title, BV.Text("ask_market_title", 10000), "under the warning title")
					AssertTrue(not table.concat(calls, ","):find("single:72", 1, true), "nothing bought before Confirmar")
					shown[2].accept()
					AssertEq(calls[#calls], "single:72", "Confirmar buys the auction")
					cbs.onSingle(true)
					AssertEq(table.concat(ends, ","), "1:true,2:true", "both attempts end once, bought")
				end)
			end)
		end)

		Test("Sniper in Goblin Mode: over the ceiling the lot waits for the row's Confirmar with a toast and no modal; under it the lot is bought directly", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(true, 1000, function()
					local modals, toasts = 0, {}
					Coord.SetPresenter({
						ConfirmPrompt = function() modals = modals + 1 end,
						ShowRefusal = function() end,
						Notify = function(severity) toasts[#toasts + 1] = severity end,
					})
					local over = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 81, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, key = "i:2589", name = "Espada" }, over, nil, nil, 1)
					AssertEq(modals, 0, "Quick opens no modal over the ceiling")
					AssertEq(toasts[1], "warn", "the over-ceiling warning is a toast")
					AssertEq(Coord.GetButtonState(BV.OfferKey(over)), State.PENDING_CONFIRM, "the row asks for its Confirmar click")
					AssertTrue(not table.concat(calls, ","):find("single:81", 1, true), "nothing bought before the row's click")
					Coord.Click({ id = 2589, key = "i:2589", name = "Espada" }, over, nil, nil, 1)
					AssertEq(calls[#calls], "single:81", "the row's Confirmar buys the lot")
					cbs.onSingle(true)
				end)
				WithCase(true, 6000, function()
					local toasts = 0
					Coord.SetPresenter({
						ConfirmPrompt = function() end, ShowRefusal = function() end,
						Notify = function() toasts = toasts + 1 end,
					})
					local under = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 82, price = 5000, qty = 1 }
					Coord.Click({ id = 2589, key = "i:2589", name = "Espada" }, under, nil, nil, 1)
					AssertEq(toasts, 0, "under the ceiling there is no warning")
					AssertEq(calls[#calls], "single:82", "the lot is bought directly")
				end)
			end)
		end)


		Test("Ask Mode: every purchase asks in the modal, and no PENDING_CONFIRM is ever published", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(false, 50, function()
					local shown, published = {}, {}
					Agio.Events.On("AH_BUY_STATE", function(_, st) published[#published + 1] = st end)
					Coord.SetPresenter({
						ConfirmPrompt = function(p, onConfirm, onCancel) shown[#shown + 1] = { prompt = p, accept = onConfirm, cancel = onCancel } end,
						ShowRefusal = function() end, Notify = function() end,
					})
					local item = { id = 2589, key = "i:2589", name = "Lino" }
					local commodity = { isCommodity = true, itemID = 2589, auctionID = 51, price = 100, qty = 5, maxTotalCost = 500 }
					Coord.Click(item, commodity, nil, nil, 5)
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(#shown, 1, "a commodity asks in the modal")
					shown[1].cancel("cancelled")
					local auction = { isCommodity = false, itemID = 2589, auctionID = 52, price = 100, qty = 1 }
					Coord.Click(item, auction, nil, nil, 1)
					AssertEq(#shown, 2, "an auction asks in the modal")
					shown[2].cancel("cancelled")
					local sniperCommodity = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 53, price = 100, qty = 5, maxTotalCost = 500 }
					Coord.Click(item, sniperCommodity, nil, nil, 5)
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(#shown, 3, "a Sniper commodity asks in the modal")
					shown[3].cancel("cancelled")
					local sniperAuction = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 54, price = 100, qty = 1 }
					Coord.Click(item, sniperAuction, nil, nil, 1)
					AssertEq(#shown, 4, "a Sniper auction asks in the modal")
					shown[4].cancel("cancelled")
					AssertTrue(not table.concat(calls, ","):find("single:", 1, true), "no auction was bought without Confirmar")
					for _, st in ipairs(published) do
						AssertTrue(st ~= State.PENDING_CONFIRM, "no PENDING_CONFIRM is published in Ask Mode")
					end
				end)
			end)
		end)

		Test("Ask Mode: Escape (a hide that is not an answer) cancels the quote with reason hidden; the row goes idle and the next Comprar asks again", function()
			WithStubbedBuy(function(calls, cbs)
				Agio.Config.Set("ahGoblinMode", false)
				local shown = {}
				Coord.SetPresenter({
					ConfirmPrompt = function(_, onConfirm, onCancel) shown[#shown + 1] = { accept = onConfirm, cancel = onCancel } end,
					ShowRefusal = function() end, Notify = function() end,
				})
				local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
				local item = { id = 2589, key = "i:2589", name = "Lino" }
				local key = BV.OfferKey(offer)
				CaptureLogs(function(logs)
					Coord.Click(item, offer, nil, nil, 5)
					cbs.onReady(true, 100, 500, nil, false)
					shown[1].cancel("hidden")
					AssertEq(Coord.GetButtonState(key), State.IDLE, "back to Comprar")
					AssertEq(calls[#calls], "cancel", "the quote is dropped in the buy service")
					local cancelled = nil
					for _, e in ipairs(logs) do
						if e.evt == "ask.cancelled" then cancelled = e end
					end
					AssertEq(cancelled and cancelled.data.reason, "hidden", "logged with the reason hidden")
					shown[1].accept()
					AssertEq(calls[#calls], "cancel", "a late Confirmar after the hide sends nothing")
					Coord.Click(item, offer, nil, nil, 5)
					AssertEq(calls[#calls], "start:5", "the next Comprar asks a new quote")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
				end)
			end)
		end)

		Test("Mode change: a saved mode change resets a pending Goblin quote; an unchanged value re-emitted resets nothing", function()
			WithStubbedBuy(function(calls, cbs)
				Agio.Config.Set("ahGoblinMode", true)
				local shown = {}
				Coord.SetPresenter({
					ConfirmPrompt = function(_, onConfirm, onCancel) shown[#shown + 1] = { accept = onConfirm, cancel = onCancel } end,
					ShowRefusal = function() end, Notify = function() end,
				})
				local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
				local item = { id = 2589, key = "i:2589", name = "Lino" }
				local key = BV.OfferKey(offer)
				CaptureLogs(function(logs)
					Coord.Click(item, offer, nil, nil, 5)
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the Goblin quote waits for its second click")
					Agio.Config.Set("ahGoblinMode", true)
					AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "an unchanged value resets nothing")
					AssertEq(calls[#calls], "start:5", "and drops nothing")
					Agio.Config.Set("ahGoblinMode", false)
					AssertEq(Coord.GetButtonState(key), State.IDLE, "the mode change resets the quote: the row is idle")
					AssertEq(calls[#calls], "cancel", "the quote is dropped in the buy service")
					AssertTrue(HasEvent(logs, "mode.changed"), "the reset is logged")
					Coord.Click(item, offer, nil, nil, 5)
					AssertEq(calls[#calls], "start:5", "the next Comprar in Ask Mode asks a new quote")
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(#shown, 1, "and the Ask modal opens for it")
					AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "no confirm was sent")
				end)
				Agio.Config.Set("ahGoblinMode", false)
			end)
		end)

		Test("Mode change: an open Ask modal is closed as a cancel when the mode changes, and a late Confirmar sends nothing", function()
			WithStubbedBuy(function(calls, cbs)
				Agio.Config.Set("ahGoblinMode", false)
				local shown, closes = {}, 0
				Coord.SetPresenter({
					ConfirmPrompt = function(_, onConfirm, onCancel) shown[#shown + 1] = { accept = onConfirm, cancel = onCancel } return {} end,
					CloseConfirm = function() closes = closes + 1 end,
					ShowRefusal = function() end, Notify = function() end,
				})
				local offer = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5 }
				local item = { id = 2589, key = "i:2589", name = "Lino" }
				local key = BV.OfferKey(offer)
				Coord.Click(item, offer, nil, nil, 5)
				cbs.onReady(true, 100, 500, nil, false)
				AssertEq(#shown, 1, "the modal is open")
				Agio.Config.Set("ahGoblinMode", true)
				AssertEq(closes, 1, "the modal is closed")
				AssertEq(Coord.GetButtonState(key), State.IDLE, "the row is idle")
				AssertEq(calls[#calls], "cancel", "the quote is dropped")
				local sent = #calls
				shown[1].accept()
				AssertEq(#calls, sent, "a late Confirmar sends nothing")
				Agio.Config.Set("ahGoblinMode", false)
			end)
		end)

		Test("Pending shortcut: a quote asked for a Sniper lot is not confirmed by a click that reads another mode", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(true, nil, function()
					Coord.SetPresenter(AcceptingPresenter())
					local sniper = { isSniper = true, isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
					local plain = { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, qty = 5, maxTotalCost = 500 }
					local item = { id = 2589, key = "i:2589", name = "Lino" }
					local key = BV.OfferKey(sniper)
					AssertEq(BV.OfferKey(plain), key, "both clicks are on the same row")
					Coord.Click(item, sniper, nil, nil, 5)
					cbs.onReady(true, 100, 500, nil, false)
					AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the Sniper quote waits for its click")
					Coord.Click(item, plain, nil, nil, 5)
					AssertEq(calls[#calls], "start:5", "a new quote is asked: the Sniper quote was not confirmed")
					for _, c in ipairs(calls) do
						AssertTrue(c:find("confirm:", 1, true) == nil, "nothing was confirmed")
					end
				end)
			end)
		end)

		Test("buy.safe.check: every purchase decision logs the safe-buy evaluation with its fields and no names", function()
			WithStubbedBuy(function(calls, cbs)
				WithCase(false, 1000, function()
					Coord.SetPresenter({
						ConfirmPrompt = function() end, ShowRefusal = function() end, Notify = function() end,
					})
					local offer = { isSniper = true, isCommodity = false, itemID = 2589, auctionID = 61, price = 5000, qty = 1 }
					local item = { id = 2589, key = "i:2589", name = "Espada" }
					CaptureLogs(function(logs)
						Coord.Click(item, offer, nil, nil, 1)
						local entry = nil
						for _, e in ipairs(logs) do
							if e.evt == "buy.safe.check" then entry = e end
						end
						AssertTrue(entry ~= nil, "the check is logged")
						AssertEq(entry.level, "info", "as info")
						local d = entry.data
						AssertEq(d.mode, BuyMode.SNIPER, "the offer's mode")
						AssertEq(d.savedMode, BuyMode.ASK, "the saved mode")
						AssertEq(d.decision, "prompt", "the decision: a prompt")
						AssertEq(d.needsConfirm, true, "over the ceiling")
						AssertEq(d.reason, "market_ceiling", "the reason")
						AssertEq(d.unitPrice, 5000, "the unit price")
						AssertEq(d.marketPrice, 1000, "the market reference")
						AssertEq(d.pct, 500, "the percent of the market")
						AssertEq(d.threshold, 120, "the saved threshold")
						AssertEq(d.isSniper, true, "a Sniper lot")
						AssertEq(d.isCommodity, false, "not a commodity")
						AssertEq(d.itemID, 2589, "the item id")
						AssertEq(d.qty, 1, "the quantity")
						for k, v in pairs(d) do
							AssertTrue(v ~= "Espada" and k ~= "name" and k ~= "itemName", "no name is logged (" .. tostring(k) .. ")")
						end
					end)
				end)
			end)
		end)

		Test("Ask Mode (non-commodity): mode change, R (StopAll) and AH_CLOSED close the open confirmation modal and end the click once", function()
			for _, trigger in ipairs({ "mode", "refresh", "ah_closed" }) do
				WithStubbedBuy(function(calls)
					WithCase(false, nil, function()
						local shown, closes = {}, 0
						Coord.SetPresenter({
							ConfirmPrompt = function(_, onConfirm, onCancel)
								shown[#shown + 1] = { accept = onConfirm, cancel = onCancel }
								return { id = #shown }
							end,
							CloseConfirm = function() closes = closes + 1 end,
							ShowRefusal = function() end, Notify = function() end,
						})
						local offer = { isCommodity = false, itemID = 2589, auctionID = 77, price = 500, qty = 1, hasBuyout = true }
						local item = { id = 2589, key = "i:2589", name = "Espada" }
						local ends = {}
						Coord.Click(item, offer, nil, nil, 1, function(purchased) ends[#ends + 1] = purchased end)
						AssertEq(#shown, 1, trigger .. ": non-commodity Ask modal opened")
						AssertEq(#calls, 0, trigger .. ": nothing sent yet")
						if trigger == "mode" then
							Agio.Config.Set("ahGoblinMode", true)
						elseif trigger == "refresh" then
							Coord.StopAll(Refusal.CANCELLED)
						else
							Agio.Events.Emit("AH_CLOSED")
						end
						AssertEq(closes, 1, trigger .. ": modal closed")
						AssertEq(#ends, 1, trigger .. ": onEnd ran once")
						AssertEq(ends[1], false, trigger .. ": with no purchase")
						local sent = #calls
						shown[1].accept()
						AssertEq(#calls, sent, trigger .. ": stale confirm click buys nothing")
					end)
				end)
			end
		end)
end
