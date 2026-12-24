-- Offline tests for the commodity confirm guard (Agio.AH.Buy.ConfirmCommodity): a confirm is sent only for the ready quote of
-- its item and quantity. Without one it is refused with NO_QUOTE before the gate's busy flag and the client call, and a pending
-- quote is left as it is (refused, not cancelled). The client calls are stubbed on C_AuctionHouse; the clock and Agio.Log are
-- faked. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Buy = Agio.AH.Buy
	local Gate = Agio.AH.Gate
	local Coord = Agio.MODULES.BuyCoordinator
	local BV = Agio.MODULES.BuyValidation
	local Refusal = Agio.Enums.PurchaseRefusal
	local State = Agio.Enums.BuyButtonState

	local realAH, realMoney, realLog, realLocale = _G.C_AuctionHouse, _G.GetMoney, Agio.Log, _G.GetLocale
	local realNotify, realGoblin = Agio.Kit.Notify, Agio.Config.Get("ahGoblinMode")
	local realReference, realConfirm = Agio.PriceEngine.GetReference, Buy.ConfirmCommodity

	local started, confirmed, events = {}, {}, {}

	local function Begin()
		started, confirmed, events = {}, {}, {}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			StartCommoditiesPurchase = function(itemID, qty) started[#started + 1] = { itemID = itemID, qty = qty } end,
			ConfirmCommoditiesPurchase = function(itemID, qty) confirmed[#confirmed + 1] = { itemID = itemID, qty = qty } end,
		}
		-- 1,000,000 gold: every quote in these tests is affordable.
		_G.GetMoney = function() return 10000000000 end
		Agio.Log = function(level, _, evt, _, data)
			events[#events + 1] = { level = level, evt = evt, data = data or {} }
		end
		Gate.SetStateForTests(nil, false)
	end

	local function End()
		Buy.CancelPendingCommodity()
		Coord.ResetForTests()
		Gate.SetStateForTests(nil, false)
		Buy.ConfirmCommodity = realConfirm
		_G.C_AuctionHouse, _G.GetMoney, Agio.Log, _G.GetLocale = realAH, realMoney, realLog, realLocale
		Agio.Kit.Notify = realNotify
		Agio.Config.Set("ahGoblinMode", realGoblin)
		Agio.PriceEngine.GetReference = realReference
	end

	-- A scenario: its own clean client state, restored even when one of its assertions fails (the harness goes on).
	local function Scenario(name, fn)
		Test(name, function()
			Begin()
			local ok, err = pcall(fn)
			End()
			if not ok then
				error(err, 0)
			end
		end)
	end

	local function LastEvent(evt)
		for i = #events, 1, -1 do
			if events[i].evt == evt then
				return events[i]
			end
		end
		return nil
	end

	local function CountEvents(evt)
		local n = 0
		for i = 1, #events do
			if events[i].evt == evt then
				n = n + 1
			end
		end
		return n
	end

	-- Asks the quote for itemID and qty, and the server answers it inside the ceiling: the quote is ready and waits for its confirm.
	local function ReadyQuote(itemID, qty)
		local asked = Buy.StartCommodity(itemID, qty, 250, nil, function() end, nil, "Lino")
		AssertEq(asked, true, "the quote is asked")
		Buy.HandleCommodityPrice(250, 250 * qty)
	end

	Scenario("Commodity confirm with no pending quote: refused with no_quote, the client is not called, the busy flag stays down", function()
		local ok, why = Buy.ConfirmCommodity(2589, 3)
		AssertEq(ok, false, "the confirm is not sent")
		AssertEq(why, Refusal.NO_QUOTE, "refused with NO_QUOTE")
		AssertEq(#confirmed, 0, "ConfirmCommoditiesPurchase is never called")
		AssertEq(Gate.IsBusy(), false, "the busy flag is not raised")
		local ev = LastEvent("confirm.no_quote")
		AssertTrue(ev ~= nil, "the refusal is logged")
		AssertEq(ev.level, "warn", "as a warning")
		AssertEq(ev.data.condition, "no_pending_quote", "the condition that failed is named")
		AssertEq(ev.data.itemID, 2589, "the log names the item")
		AssertEq(ev.data.qty, 3, "and the quantity")
	end)

	Scenario("Commodity confirm before the quote is ready: refused, nothing sent, and the asked quote stays pending", function()
		Buy.StartCommodity(2589, 3, 250, nil, function() end, nil, "Lino")
		-- The start raised the busy flag; a refused confirm leaves it as the start set it.
		local busy = Gate.IsBusy()
		AssertEq(busy, true, "the start holds the busy flag while the quote is asked")
		local ok, why = Buy.ConfirmCommodity(2589, 3)
		AssertEq(ok, false, "the confirm is not sent")
		AssertEq(why, Refusal.NO_QUOTE, "refused with NO_QUOTE")
		AssertEq(#confirmed, 0, "ConfirmCommoditiesPurchase is never called")
		AssertEq(Gate.IsBusy(), busy, "the busy flag is not touched by the refusal")
		AssertEq(Buy.HasUnconfirmedCommodity(), true, "the quote is kept: it still waits for COMMODITY_PRICE_UPDATED")
		AssertEq(LastEvent("confirm.no_quote").data.condition, "not_ready", "the log names the unanswered quote")
		-- The server answers later and the same confirm is then sent.
		Buy.HandleCommodityPrice(250, 750)
		AssertEq(Buy.ConfirmCommodity(2589, 3), true, "the confirm is sent once the quote is ready")
		AssertEq(#confirmed, 1, "ConfirmCommoditiesPurchase is called once")
	end)

	Scenario("Commodity confirm for another item than the ready quote: refused, and the quote is kept", function()
		ReadyQuote(2589, 3)
		local ok, why = Buy.ConfirmCommodity(2590, 3)
		AssertEq(ok, false, "the confirm is not sent")
		AssertEq(why, Refusal.NO_QUOTE, "refused with NO_QUOTE")
		AssertEq(#confirmed, 0, "ConfirmCommoditiesPurchase is never called")
		AssertEq(Gate.IsBusy(), false, "the busy flag is not raised")
		AssertEq(Buy.HasUnconfirmedCommodity(), true, "the quote for item 2589 is not cancelled by the mismatched confirm")
		AssertEq(LastEvent("confirm.no_quote").data.condition, "item_mismatch", "the log names the item mismatch")
		AssertEq(Buy.ConfirmCommodity(2589, 3), true, "the player's confirm of the right item still goes through")
		AssertEq(#confirmed, 1, "ConfirmCommoditiesPurchase is called once")
	end)

	Scenario("Commodity confirm for another quantity than the ready quote: refused, and the quote is kept", function()
		ReadyQuote(2589, 3)
		local ok, why = Buy.ConfirmCommodity(2589, 2)
		AssertEq(ok, false, "the confirm is not sent")
		AssertEq(why, Refusal.NO_QUOTE, "refused with NO_QUOTE")
		AssertEq(#confirmed, 0, "ConfirmCommoditiesPurchase is never called")
		AssertEq(Buy.HasUnconfirmedCommodity(), true, "the quote for quantity 3 is not cancelled by the mismatched confirm")
		AssertEq(LastEvent("confirm.no_quote").data.condition, "qty_mismatch", "the log names the quantity mismatch")
		AssertEq(Buy.ConfirmCommodity(2589, 3), true, "the confirm of the quoted quantity still goes through")
		AssertEq(#confirmed, 1, "ConfirmCommoditiesPurchase is called once")
	end)

	Scenario("Commodity confirm again after the quote was confirmed: refused, the client is not called twice", function()
		ReadyQuote(2589, 3)
		AssertEq(Buy.ConfirmCommodity(2589, 3), true, "the first confirm is sent")
		local ok, why = Buy.ConfirmCommodity(2589, 3)
		AssertEq(ok, false, "the second confirm is not sent")
		AssertEq(why, Refusal.NO_QUOTE, "refused with NO_QUOTE")
		AssertEq(#confirmed, 1, "ConfirmCommoditiesPurchase is still called once")
		AssertEq(LastEvent("confirm.no_quote").data.condition, "not_in_start_stage", "the log names the confirmed quote")
	end)

	Scenario("Commodity confirm with a ready matching quote: ConfirmCommoditiesPurchase is called once", function()
		ReadyQuote(2589, 3)
		local ok, why = Buy.ConfirmCommodity(2589, 3)
		AssertEq(ok, true, "the confirm is sent")
		AssertEq(why, nil, "with no refusal")
		AssertEq(#confirmed, 1, "ConfirmCommoditiesPurchase is called once")
		AssertEq(confirmed[1].itemID, 2589, "for the quoted item")
		AssertEq(confirmed[1].qty, 3, "and the quoted quantity")
		AssertEq(CountEvents("confirm.no_quote"), 0, "nothing is refused")
	end)

	Scenario("Commodity confirm refused with no_quote: one warn toast with its text in Spanish and English", function()
		local toasts = {}
		Agio.Kit.Notify = function(message, kind) toasts[#toasts + 1] = { message = message, kind = kind } end
		_G.GetLocale = function() return "esES" end
		Agio.UI.AHModals.ShowRefusal(Refusal.NO_QUOTE)
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].message, "La cotización aún no está lista; vuelve a intentarlo.", "the Spanish text")
		AssertEq(toasts[1].kind, "warn", "a warn toast")
		_G.GetLocale = function() return "enUS" end
		Agio.UI.AHModals.ShowRefusal(Refusal.NO_QUOTE)
		AssertEq(#toasts, 2, "the second refusal is one toast too")
		AssertEq(toasts[2].message, "The quote is not ready yet. Try again.", "the English text")
	end)

	Scenario("BuyCoordinator: a Quick confirm refused as no_quote shows the toast and returns the row to idle, both attempts ended once", function()
		Agio.Config.Set("ahGoblinMode", true)
		Agio.PriceEngine.GetReference = function() return nil end
		local refusals = {}
		Coord.SetPresenter({
			ShowRefusal = function(reason) refusals[#refusals + 1] = reason end,
			Notify = function() end,
		})
		local sentConfirms = 0
		Buy.ConfirmCommodity = function(itemID, qty)
			sentConfirms = sentConfirms + 1
			AssertEq(itemID, 2589, "the row confirms its own item")
			AssertEq(qty, 5, "and its own quantity")
			return false, Refusal.NO_QUOTE
		end
		local offer = { isCommodity = true, itemID = 2589, auctionID = 11, price = 250, qty = 5 }
		local item = { id = 2589, name = "Lino" }
		local key = BV.OfferKey(offer)
		local ends = {}
		local function EndOf(i)
			return function(purchased) ends[#ends + 1] = i .. ":" .. tostring(purchased) end
		end
		Coord.Click(item, offer, nil, nil, 5, EndOf(1))
		AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the quote is asked")
		Buy.HandleCommodityPrice(250, 1250)
		AssertEq(Coord.GetButtonState(key), State.PENDING_CONFIRM, "the quote is ready and waits for the row's Confirmar click")
		Coord.Click(item, offer, nil, nil, 5, EndOf(2))
		AssertEq(sentConfirms, 1, "the Confirmar click asks the service to confirm once")
		AssertEq(Coord.GetButtonState(key), State.IDLE, "the refusal returns the row to idle")
		AssertEq(#refusals, 1, "the refusal is shown once")
		AssertEq(refusals[1], Refusal.NO_QUOTE, "as no_quote")
		AssertEq(table.concat(ends, ","), "1:false,2:false", "both attempts end once, with no purchase")
	end)
end
