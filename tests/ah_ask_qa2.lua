-- Offline tests for the Ask Mode confirmation (QA round 2, 2026-11-26): the modal closes as a cancel when the Auction House
-- closes or the tab changes, a confirm for a quote that is gone marks the list and says so, a price that moved while the
-- modal waits invalidates the quote, a failed confirm marks the list before its toast, and the R blink logs its start and
-- stop. The real Kit modal, AHModals, BuyCoordinator and the real purchase service run against a fake client. Loaded by
-- tests/run.lua:
--   assert(loadfile("../tests/ah_ask_qa2.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Coord = Agio.MODULES.BuyCoordinator
	local BV = Agio.MODULES.BuyValidation
	local Buy = Agio.AH.Buy
	local Gate = Agio.AH.Gate
	local State = Agio.Enums.BuyButtonState
	local Modals = Agio.UI.AHModals

	local saved = {}
	local clock, timers, logs, toasts, client, lastFrame, lastOpts

	-- A WoW widget stub: capitalised methods exist, plain fields (such as _ok or _body) are the caller's.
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
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "HookScript" then
						return function(self, ev, fn)
							local prev = self._scripts[ev]
							self._scripts[ev] = function(...)
								if prev then prev(...) end
								return fn(...)
							end
						end
					end
					if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local function Begin()
		saved = {
			CAH = _G.C_AuctionHouse, GetTime = _G.GetTime, Timer = _G.C_Timer, CreateFrame = _G.CreateFrame,
			Log = Agio.Log, Notify = Agio.Kit.Notify, ShowModal = Agio.Kit.ShowModal, Goblin = Agio.Config.Get("ahGoblinMode"),
		}
		clock, timers, logs, toasts = 100, {}, {}, {}
		client = { started = {}, confirmed = {}, offers = {} }
		_G.GetTime = function() return clock end
		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			StartCommoditiesPurchase = function(itemID, qty)
				client.started[#client.started + 1] = itemID .. ":" .. qty
				return true
			end,
			ConfirmCommoditiesPurchase = function(itemID, qty)
				client.confirmed[#client.confirmed + 1] = itemID .. ":" .. qty
				return true
			end,
			GetNumCommoditySearchResults = function() return #client.offers end,
			GetCommoditySearchResultInfo = function(_, i) return client.offers[i] end,
		}
		Agio.Log = function(level, _, evt, _, data)
			logs[#logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		Agio.Kit.Notify = function(message, kind)
			toasts[#toasts + 1] = { message = message, kind = kind }
		end
		-- The real Kit modal, watched: the frame and the options of the last modal shown.
		Agio.Kit.ShowModal = function(opts)
			lastOpts = opts
			lastFrame = saved.ShowModal(opts)
			return lastFrame
		end
		Agio.Config.Set("ahGoblinMode", false)
		Coord.ResetForTests()
		Coord.SetPresenter(Modals)
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Buy.ClearListStale("test")
	end

	local function End()
		pcall(function() Coord.Reset() end)
		Coord.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(nil, false)
		Buy.ClearListStale("test")
		_G.C_AuctionHouse, _G.GetTime, _G.C_Timer, _G.CreateFrame = saved.CAH, saved.GetTime, saved.Timer, saved.CreateFrame
		Agio.Log, Agio.Kit.Notify, Agio.Kit.ShowModal = saved.Log, saved.Notify, saved.ShowModal
		Agio.Config.Set("ahGoblinMode", saved.Goblin)
	end

	local function Scenario(fn)
		return function()
			Begin()
			local ok, err = pcall(fn)
			End()
			if not ok then
				error(err, 0)
			end
		end
	end

	local function Row(auctionID, unitPrice, quantity)
		return {
			auctionID = auctionID, unitPrice = unitPrice, quantity = quantity,
			numOwnerItems = 0, containsOwnerItem = false, totalNumberOfOwners = 1,
		}
	end

	local function Item()
		return { id = 2589, key = "i:2589", name = "Lino", itemKey = { itemID = 2589 } }
	end

	local function Offer()
		return { isCommodity = true, itemID = 2589, auctionID = 31, price = 100, unitPrice = 100, qty = 5, maxTotalCost = 500 }
	end

	-- The last log line of an event, and its index in the log.
	local function LastLog(evt)
		for i = #logs, 1, -1 do
			if logs[i].evt == evt then
				return logs[i], i
			end
		end
		return nil, nil
	end

	local function LastToastKey()
		local entry = LastLog("refusal.shown")
		return entry and entry.data.key or nil
	end

	-- Ask Mode: the row click asks the quote, the server answers at `total` (the limit is 500), the modal opens.
	local function OpenAskQuote(total)
		client.offers = { Row(31, 100, 5) }
		local offer = Offer()
		Coord.Click(Item(), offer, nil, nil, 5)
		Buy.HandleCommodityPrice(100, total or 500)
		return offer
	end

	local function ClickConfirm()
		lastFrame._ok._scripts.OnClick()
	end

	local function RunTimers()
		local list = timers
		timers = {}
		for i = 1, #list do
			list[i]()
		end
	end

	Test("Ask Mode: closing the Auction House closes its open confirmation as a cancel, and nothing is bought", Scenario(function()
		local offer = OpenAskQuote(500)
		AssertEq(lastFrame:IsShown(), true, "the Ask confirmation is on screen")
		Buy.OnAHClosed()
		AssertEq(lastFrame:IsShown(), false, "the modal closed with the Auction House")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		local closed = LastLog("ask.modal.closed")
		AssertEq(closed and closed.data.reason, "ah_closed", "ask.modal.closed names ah_closed")
		AssertEq(closed and closed.level, "info", "ask.modal.closed is info")
		AssertEq(#toasts, 0, "a close is not a refusal: no toast")
		AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.IDLE, "the row is idle again")
		AssertEq(LastLog("buy.cancelled") ~= nil, true, "the client-side purchase is logged as cancelled")
	end))

	Test("Ask Mode: changing the tab closes its open confirmation as a cancel (tab_changed)", Scenario(function()
		OpenAskQuote(500)
		-- The window's tab switch drops the quote, then closes the modal (AHFrame SelectTab).
		Coord.Reset()
		Coord.CloseAskModal("tab_changed")
		AssertEq(lastFrame:IsShown(), false, "the modal is closed")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		local closed = LastLog("ask.modal.closed")
		AssertEq(closed and closed.data.reason, "tab_changed", "ask.modal.closed names tab_changed")
		AssertEq(#toasts, 0, "no toast for a close")
		AssertEq(Coord.CloseAskModal("tab_changed"), false, "a second close finds nothing open")
	end))

	Test("Ask Mode: Escape (the client hides the modal, not an answer) cancels the quote with reason hidden; the row goes idle and the next Comprar asks again", Scenario(function()
		local offer = OpenAskQuote(500)
		AssertEq(lastFrame:IsShown(), true, "the Ask confirmation is on screen")
		-- Escape hides a frame listed in UISpecialFrames: the client hides it and runs its OnHide scripts, and no button is pressed.
		lastFrame._shown = false
		lastFrame._scripts.OnHide(lastFrame)
		AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.IDLE, "the row is idle again")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		AssertEq(#toasts, 0, "a dismissal is not a refusal: no toast")
		local cancelled = LastLog("ask.cancelled")
		AssertEq(cancelled and cancelled.data.reason, "hidden", "ask.cancelled names hidden")
		AssertEq(Gate.IsPurchaseHeld(), false, "the purchase hold is released")
		Coord.Click(Item(), offer, nil, nil, 5)
		AssertEq(#client.started, 2, "the next Comprar starts a new quote")
		Buy.HandleCommodityPrice(100, 500)
		AssertEq(lastFrame:IsShown(), true, "and its Ask confirmation is shown")
		ClickConfirm()
		AssertEq(#client.confirmed, 1, "its Confirmar sends the confirmation, once")
	end))

	Test("Kit.CloseModal: closes only the given modal, and its cancel runs once", Scenario(function()
		local cancels = 0
		local mine = { message = "primero", onCancel = function() cancels = cancels + 1 end }
		local frame = Agio.Kit.ShowModal(mine)
		AssertEq(Agio.Kit.CloseModal({ message = "otro" }), false, "another modal is not closed")
		AssertEq(frame:IsShown(), true, "and stays on screen")
		AssertEq(cancels, 0, "its cancel did not run")
		AssertEq(Agio.Kit.CloseModal(mine), true, "the given modal is closed")
		AssertEq(frame:IsShown(), false, "hidden")
		AssertEq(cancels, 1, "its cancel ran once")
		AssertEq(Agio.Kit.CloseModal(mine), false, "a closed modal is not closed twice")
		AssertEq(cancels, 1, "and its cancel does not run again")
	end))

	Test("Ask Mode: the offer vanishing closes its confirmation at once (quote_gone): list stale, one toast, nothing bought", Scenario(function()
		OpenAskQuote(500)
		Buy.ClearListStale("test")
		local before = #toasts
		-- COMMODITY_PRICE_UNAVAILABLE: the service marks the list, shows its one toast and completes the quote.
		Buy.OnCommodityPriceUnavailable()
		AssertEq(lastFrame:IsShown(), false, "the modal is closed at once")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		local closed = LastLog("ask.modal.closed")
		AssertEq(closed and closed.data.reason, "quote_gone", "ask.modal.closed names quote_gone")
		AssertEq(Buy.IsListStale(), true, "the list is marked out of date (R blinks)")
		AssertEq(#toasts, before + 1, "exactly one toast for the vanished offer")
		AssertEq(toasts[#toasts].message, Agio.Strings.T("ahnotice", "offer_gone"), "the offer-gone text")
		AssertEq(LastLog("ask.stale"), nil, "no stale confirm follows: the modal is gone")
		local _, staleAt = LastLog("list.stale")
		local _, toastAt = LastLog("refusal.shown")
		AssertTrue(staleAt ~= nil and toastAt ~= nil and staleAt < toastAt, "the list is marked before the toast")
	end))

	Test("Ask Mode: confirming a modal whose quote was dropped marks the list stale, then shows the offer-gone toast", Scenario(function()
		OpenAskQuote(500)
		-- The quote is dropped without closing the modal (a reset of the buy flow): the Confirmar that follows is stale.
		Coord.Reset()
		AssertEq(lastFrame:IsShown(), true, "the modal is still on screen")
		Buy.ClearListStale("test")
		local before = #toasts
		ClickConfirm()
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		AssertEq(LastLog("ask.stale") ~= nil, true, "the confirm is logged as stale")
		AssertEq(Buy.IsListStale(), true, "the list is marked out of date (R blinks)")
		AssertEq(#toasts, before + 1, "one toast for the stale confirm")
		AssertEq(toasts[#toasts].message, Agio.Strings.T("ahnotice", "offer_gone"), "the offer-gone text")
		AssertEq(LastToastKey(), "offer_gone", "the toast is the offer_gone refusal")
		local _, staleAt = LastLog("list.stale")
		local _, toastAt = LastLog("refusal.shown")
		AssertTrue(staleAt ~= nil and toastAt ~= nil and staleAt < toastAt, "the list is marked before the toast")
	end))

	Test("Ask Mode: a failed confirm marks the list stale before the failure toast, and keeps the generic text", Scenario(function()
		OpenAskQuote(500)
		Buy.ClearListStale("test")
		ClickConfirm()
		AssertEq(#client.confirmed, 1, "the confirmation is sent")
		Buy.OnCommodityPurchaseFailed()
		AssertEq(Buy.IsListStale(), true, "the list is marked out of date")
		local _, staleAt = LastLog("list.stale")
		local _, toastAt = LastLog("refusal.shown")
		AssertTrue(staleAt ~= nil and toastAt ~= nil and staleAt < toastAt, "marked before the toast")
		AssertEq(LastToastKey(), "failed", "the refusal is the generic failure")
		AssertEq(toasts[#toasts].message, Agio.Strings.T("ahnotice", "failed"), "the generic text is kept")
	end))

	Test("Ask Mode: fresh results that cost more than the quote close the modal, drop the purchase and say the price changed", Scenario(function()
		local offer = OpenAskQuote(500)
		client.offers = { Row(32, 120, 5) }
		Coord.OnSearchResults()
		RunTimers()
		AssertEq(lastFrame:IsShown(), false, "the modal is closed")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		local inv = LastLog("ask.quote.invalidated")
		AssertTrue(inv ~= nil, "the invalidated quote is logged")
		AssertEq(inv.level, "info", "info level")
		AssertEq(inv.data.expectedTotal, 500, "the quoted total")
		AssertEq(inv.data.freshTotal, 600, "the fresh cheapest total for the quantity")
		AssertEq(inv.data.qty, 5, "the quantity")
		AssertTrue(LastLog("buy.cancelled") ~= nil, "the pending purchase is cancelled")
		AssertEq(Buy.IsListStale(), true, "the list is marked out of date (R blinks)")
		AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.IDLE, "the row is idle")
		AssertEq(LastToastKey(), "price_changed", "the price changed toast")
		AssertEq(toasts[#toasts].message, Agio.Strings.T("ahnotice", "price_changed"), "its text")
		local _, staleAt = LastLog("list.stale")
		local _, toastAt = LastLog("refusal.shown")
		AssertTrue(staleAt < toastAt, "the list is marked before the toast")
	end))

	Test("Ask Mode: fresh results that still cover the quantity at or below the quote keep the confirmation", Scenario(function()
		OpenAskQuote(500)
		client.offers = { Row(31, 100, 5) }
		Coord.OnSearchResults()
		RunTimers()
		client.offers = { Row(33, 90, 5) }
		Coord.OnSearchResults()
		RunTimers()
		AssertEq(lastFrame:IsShown(), true, "the modal stays open")
		AssertEq(LastLog("ask.quote.invalidated"), nil, "no invalidation")
		AssertEq(Buy.IsListStale(), false, "the list is not marked")
		ClickConfirm()
		AssertEq(#client.confirmed, 1, "the quote still confirms")
	end))

	Test("Ask Mode: fresh results that cannot cover the quantity invalidate the quote", Scenario(function()
		OpenAskQuote(500)
		client.offers = { Row(34, 100, 2) }
		Coord.OnSearchResults()
		RunTimers()
		AssertEq(lastFrame:IsShown(), false, "the modal is closed")
		local inv = LastLog("ask.quote.invalidated")
		AssertTrue(inv ~= nil, "logged")
		AssertEq(inv.data.freshTotal, 0, "no fresh total: the offers do not cover the quantity")
		AssertEq(inv.data.qty, 5, "the quantity asked")
		AssertEq(LastToastKey(), "quantity_changed", "the player is told the quantity changed")
	end))

	Test("Ask Mode: a search that arrives with no quote open does nothing", Scenario(function()
		client.offers = { Row(35, 999, 5) }
		Coord.OnSearchResults()
		RunTimers()
		AssertEq(LastLog("ask.quote.invalidated"), nil, "nothing to invalidate")
		AssertEq(Buy.IsListStale(), false, "the list is not marked")
	end))

	Test("Ask Mode: a new quote above the plan closes the confirmation and buys nothing", Scenario(function()
		local offer = OpenAskQuote(500)
		AssertTrue(lastOpts.message:find(Agio.Money.Format(500), 1, true) ~= nil, "the first quoted total")
		-- The server answers again with a total over the plan: the hard ceiling closes the modal and buys nothing.
		Buy.HandleCommodityPrice(120, 600, 5)
		AssertEq(lastFrame:IsShown(), false, "the modal is closed")
		AssertTrue(lastOpts.message:find(Agio.Money.Format(600), 1, true) == nil, "the higher total is never offered")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		AssertEq(LastToastKey(), "price_changed", "the player is told the price changed")
		AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.IDLE, "the row is idle again")
		AssertEq(Buy.IsListStale(), true, "the list is marked out of date")
	end))

	Test("Ask Mode: a new quote for fewer units closes the confirmation and buys nothing", Scenario(function()
		local offer = OpenAskQuote(500)
		-- The quote covers one unit of the five requested: confirming the original quantity could fill the rest higher.
		Buy.HandleCommodityPrice(100, 500, 1)
		AssertEq(lastFrame:IsShown(), false, "the modal is closed")
		AssertEq(#client.confirmed, 0, "nothing is confirmed")
		AssertEq(LastToastKey(), "quantity_changed", "the player is told the quantity changed")
		AssertEq(Coord.GetButtonState(BV.OfferKey(offer)), State.IDLE, "the row is idle again")
	end))

	Test("AHModals: browsing refusal maps to its own ahnotice text, Notify keeps title, and ConfirmPrompt honors cancelText", Scenario(function()
		Modals.ShowRefusal(Agio.Enums.PurchaseRefusal.BROWSING)
		AssertEq(LastToastKey(), "browsing", "browsing refusal is not downgraded to call_failed")
		Modals.Notify("warn", "Body text", "Header title")
		AssertEq(toasts[#toasts].message, "Header title\nBody text", "Notify includes the title when provided")
		local handle = Modals.ConfirmPrompt({
			severity = "warn",
			title = "Cancel",
			message = "Body",
			cancelText = "Keep auction",
		}, function() end, function() end)
		AssertTrue(handle ~= nil and handle.cancelText == "Keep auction", "ConfirmPrompt honors cancelText override")
		Modals.CloseConfirm(handle)
	end))

	Test("Stale list: the mark and its clearing carry their reason to the listeners", Scenario(function()
		local staleReason, freshReason = nil, nil
		Agio.Events.On("AH_LIST_STALE", function(reason) staleReason = reason end)
		Agio.Events.On("AH_LIST_FRESH", function(reason) freshReason = reason end)
		Buy.MarkListStale("price_changed")
		AssertEq(staleReason, "price_changed", "AH_LIST_STALE names the reason")
		Buy.ClearListStale("results")
		AssertEq(freshReason, "results", "AH_LIST_FRESH names the reason")
	end))

	-- ---------------------------------------------------------------- wiring (source)
	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		return src
	end

	Test("Wiring: the window closes the Ask confirmation on a tab change and on hide, and the R blink logs its start and stop", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		local selectAt = frame:find("local function SelectTab(key)", 1, true)
		local resetAt = frame:find("Coordinator.Reset()", selectAt, true)
		local closeTabAt = frame:find('Coordinator.CloseAskModal("tab_changed")', selectAt, true)
		AssertTrue(selectAt and resetAt and closeTabAt, "SelectTab resets and closes the confirmation")
		AssertTrue(closeTabAt > resetAt, "the close follows the reset of the quote")
		AssertTrue(frame:find('Coordinator.CloseAskModal("ah_closed")', 1, true) ~= nil, "the window closes it when hidden")
		AssertTrue(frame:find('"list.blink.start"', 1, true) ~= nil, "the blink start is logged")
		AssertTrue(frame:find('"list.blink.stop"', 1, true) ~= nil, "the blink stop is logged")
	end)

	Test("Wiring: the Sell tab is built without the confirm callback, and no post_title text is left", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find("Agio.UI.SellView.Create(body, sideChart, Purchase.Execute)", 1, true) ~= nil,
			"three arguments: the purchase door is the only confirm callback")
		AssertEq(frame:find("post_title", 1, true), nil, "the window no longer asks for the post title")
		local validation = ReadSource("Agio_AH/Modules/Buy/BuyValidation.lua")
		AssertEq(validation:find("post_title", 1, true), nil, "the string key is removed")
	end)

	Test("Wiring: the Kit exposes CloseModal and the Ask confirmation keeps its handle", function()
		local kit = ReadSource("Agio/UI/Kit.lua")
		AssertTrue(kit:find("function Kit.CloseModal(opts)", 1, true) ~= nil, "Kit.CloseModal exists")
		local modals = ReadSource("Agio_AH/UI/AHModals.lua")
		AssertTrue(modals:find("function AHModals.CloseConfirm(handle)", 1, true) ~= nil, "AHModals.CloseConfirm exists")
		AssertTrue(modals:find("function AHModals.ShowOfferGone()", 1, true) ~= nil, "AHModals.ShowOfferGone exists")
	end)
end
