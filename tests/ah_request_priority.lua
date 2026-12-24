-- Offline tests for the Auction House gate and the purchase priority. Every browsing request the player makes is held in ONE
-- slot while the client is throttled or a purchase is in flight, and is sent on readiness. A purchase (a start or a confirm)
-- is never refused for the throttle: the client queues it, and the client's DROPPED event ends a purchase in flight as
-- failed (refusal DROPPED). A purchase still refused BUSY while another purchase is in flight is never parked: the
-- quote or the Ask modal stays on screen. The clock, the client throttle, the timers and Agio.Log are faked. Loaded by
-- tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate
	local Api = Agio.AH.Api
	local Coord = Agio.MODULES.BuyCoordinator
	local BV = Agio.MODULES.BuyValidation
	local Refusal = Agio.Enums.PurchaseRefusal
	local State = Agio.Enums.BuyButtonState
	local Buy = Agio.AH.Buy

	local realGetTime, realTimer, realLog, realNotify = _G.GetTime, _G.C_Timer, Agio.Log, Agio.Kit.Notify
	local realIsReady, realHas = Api.IsMessageSystemReady, Api.Has
	local realStart, realConfirm = Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase
	local realGoblin = Agio.Config.Get("ahGoblinMode")

	local clock, timers, logs, toasts, ready, started, confirmed = 100, {}, {}, {}, true, {}, {}

	local function Advance(sec)
		clock = clock + sec
	end

	-- Runs the timers armed so far (a timer armed by a running timer waits for the next run).
	local function RunTimers()
		local list = timers
		timers = {}
		for _, t in ipairs(list) do
			t.fn()
		end
		return #list
	end

	local function Events(evt)
		local out = {}
		for i = 1, #logs do
			if logs[i].evt == evt then
				out[#out + 1] = logs[i]
			end
		end
		return out
	end

	local function Count(evt)
		return #Events(evt)
	end

	local function Last(evt)
		local list = Events(evt)
		return list[#list]
	end

	local function Begin()
		clock, timers, logs, toasts, ready, started, confirmed = 100, {}, {}, {}, true, {}, {}
		_G.GetTime = function() return clock end
		_G.C_Timer = { After = function(sec, fn) timers[#timers + 1] = { sec = sec, fn = fn } end }
		Agio.Log = function(level, _, evt, msg, data)
			logs[#logs + 1] = { level = level, evt = evt, msg = tostring(msg or ""), data = data or {} }
		end
		Agio.Kit.Notify = function(message, kind) toasts[#toasts + 1] = { message = message, kind = kind } end
		Api.IsMessageSystemReady = function() return ready end
		Api.Has = function() return true end
		Api.StartCommoditiesPurchase = function(itemID, qty)
			started[#started + 1] = { itemID = itemID, qty = qty }
			return true
		end
		Api.ConfirmCommoditiesPurchase = function(itemID, qty)
			confirmed[#confirmed + 1] = { itemID = itemID, qty = qty }
			return true
		end
		Agio.Config.Set("ahGoblinMode", false)
		Coord.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(nil, false)
	end

	local function End()
		pcall(function() Coord.Reset() end)
		Coord.ResetForTests()
		Gate.ResetForTests()
		Gate.SetStateForTests(nil, false)
		_G.GetTime, _G.C_Timer, Agio.Log, Agio.Kit.Notify = realGetTime, realTimer, realLog, realNotify
		Api.IsMessageSystemReady, Api.Has = realIsReady, realHas
		Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase = realStart, realConfirm
		Agio.Config.Set("ahGoblinMode", realGoblin)
	end

	-- An Ask Mode commodity offer (its quote is asked from the row click) and the item it belongs to.
	local function Offer(itemID, price)
		return { isCommodity = true, itemID = itemID, auctionID = itemID * 10, price = price, qty = 5, maxTotalCost = 500 }
	end

	local function ItemOf(itemID, name)
		return { id = itemID, key = "i:" .. tostring(itemID), name = name }
	end

	local function Presenter(refusals, prompts)
		return {
			ConfirmPrompt = function(prompt, onConfirm, onCancel)
				if prompts then
					prompts[#prompts + 1] = { prompt = prompt, onConfirm = onConfirm, onCancel = onCancel }
				end
			end,
			ShowRefusal = function(reason) refusals[#refusals + 1] = reason end,
			Notify = function() end,
		}
	end

	Test("Gate: a player request is refused only by a purchase in flight or by the throttle; no quiet window or background queue exists", function()
		Begin()
		AssertEq(Gate.CanSend("search"), true, "sent when the client is ready and idle")
		Gate.SetStateForTests(nil, true)
		local ok, reason = Gate.CanSend("search")
		AssertEq(ok, false, "held while a purchase is in flight")
		AssertEq(reason, Refusal.BUSY, "by the purchase in flight")
		Gate.SetStateForTests(nil, false)
		ready = false
		local _, throttled = Gate.CanSend("search")
		AssertEq(throttled, Refusal.THROTTLED, "by the throttle")
		AssertEq(Count("request.refused"), 2, "each refusal is logged")
		AssertEq(Gate.Defer, nil, "no background queue")
		AssertEq(Gate.NoteUserAction, nil, "no quiet window")
		AssertEq(Gate.CancelBackground, nil, "no background cancel")
		AssertEq(Gate.BACKGROUND_QUIET_SECONDS, nil, "no quiet constant")
		AssertEq(Agio.Enums.RequestPriority, nil, "no request priority enum")
		AssertEq(Refusal.QUIET, nil, "no quiet refusal")
		End()
	end)

	Test("Gate: a purchase is never refused for the throttle, but a purchase in flight still refuses it BUSY; the other kinds keep the throttle", function()
		Begin()
		ready = false
		local ok, reason = Gate.CanSend("commodity")
		AssertEq(ok, true, "a purchase start is sent while the client is throttled: the client queues it")
		AssertEq(reason, nil, "no refusal")
		AssertEq(Gate.CanSend("bid"), true, "a purchase confirm is sent while the client is throttled too")
		Gate.SetStateForTests(nil, true)
		local _, busyReason = Gate.CanSend("commodity")
		AssertEq(busyReason, Refusal.BUSY, "a purchase in flight still refuses another purchase as busy")
		Gate.SetStateForTests(nil, false)
		local _, searchReason = Gate.CanSend("search")
		AssertEq(searchReason, Refusal.THROTTLED, "a search is still refused by the throttle")
		local _, postReason = Gate.CanSend("post")
		AssertEq(postReason, Refusal.THROTTLED, "a posting is still refused by the throttle")
		End()
	end)

	Test("Purchase start while the client is throttled is sent at once: the client queues it, the row waits for the answer, no toast", function()
		Begin()
		ready = false
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		local key = BV.OfferKey(offer)
		Coord.Click(item, offer, nil, function() end, 5)
		AssertEq(#started, 1, "the throttled start is sent: the client queues it")
		AssertEq(started[1].itemID, 2589, "for the clicked item")
		AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the row waits for the answer, not for the throttle")
		AssertEq(Gate.GetBusyKind(), "commodity", "the start holds the busy flag")
		AssertEq(Count("request.refused"), 0, "nothing is refused")
		AssertEq(Count("buy.wait_ready"), 0, "there is no wait state")
		AssertEq(#toasts, 0, "no toast")
		AssertEq(#refusals, 0, "no refusal shown")
		End()
	end)

	Test("Purchase quote and confirm while the client is throttled: the confirm is sent once at the click, nothing is refused", function()
		Begin()
		local refusals, prompts = {}, {}
		Coord.SetPresenter(Presenter(refusals, prompts))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		local key = BV.OfferKey(offer)
		Coord.Click(item, offer, nil, function() end, 5)
		Buy.HandleCommodityPrice(100, 500)
		AssertEq(#prompts, 1, "the Ask Mode confirmation opens with the quote")
		ready = false
		prompts[1].onConfirm()
		AssertEq(#confirmed, 1, "throttled: the confirm is sent (the client queues it)")
		AssertEq(#prompts, 1, "no modal shows again")
		AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "waiting for the server")
		AssertEq(Count("request.refused"), 0, "nothing is refused")
		AssertEq(#refusals, 0, "no refusal shown")
		End()
	end)

	Test("Throttle queued is logged at info with the busy kind and changes nothing", function()
		Begin()
		ready = false
		Coord.SetPresenter(Presenter({}))
		Buy.OnThrottleQueued()
		AssertEq(Count("throttle.queued"), 1, "logged")
		AssertEq(Last("throttle.queued").level, "info", "as info")
		AssertEq(Last("throttle.queued").data.busyKind, "none", "with no purchase in flight")
		Coord.Click(ItemOf(2589, "Lino"), Offer(2589, 100), nil, function() end, 5)
		Buy.OnThrottleQueued()
		AssertEq(Last("throttle.queued").data.busyKind, "commodity", "with the purchase in flight")
		AssertEq(#started, 1, "the purchase was sent, not refused")
		AssertEq(Gate.IsBusy(), true, "the busy flag stays until the answer")
		End()
	end)

	Test("Throttle dropped during a commodity purchase start: the purchase ends as failed with DROPPED, the row goes idle and the player is told once", function()
		Begin()
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		local key = BV.OfferKey(offer)
		Coord.Click(item, offer, nil, function() end, 5)
		AssertEq(Gate.GetBusyKind(), "commodity", "the start is in flight")
		Buy.OnThrottleDropped()
		AssertEq(Gate.IsBusy(), false, "the busy flag is released")
		AssertEq(Gate.IsPurchaseHeld(), false, "the purchase hold ends")
		AssertEq(Coord.GetButtonState(key), State.IDLE, "the row goes back to idle")
		AssertEq(#refusals, 1, "the player is told once")
		AssertEq(refusals[1], Refusal.DROPPED, "with the DROPPED refusal")
		AssertEq(Count("throttle.dropped"), 1, "logged")
		AssertEq(Last("throttle.dropped").level, "warn", "as a warning")
		AssertEq(Last("throttle.dropped").data.busyKind, "commodity", "with the busy kind")
		AssertEq(Last("throttle.dropped").data.purchaseInFlight, true, "as a purchase in flight")
		AssertEq(#started, 1, "nothing is sent again")
		AssertEq(#confirmed, 0, "nothing is confirmed")
		End()
	end)

	Test("Throttle dropped during a commodity confirm: the confirmed purchase ends as failed with DROPPED and the row goes idle", function()
		Begin()
		local refusals, prompts = {}, {}
		Coord.SetPresenter(Presenter(refusals, prompts))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		local key = BV.OfferKey(offer)
		Coord.Click(item, offer, nil, function() end, 5)
		Buy.HandleCommodityPrice(100, 500)
		prompts[1].onConfirm()
		AssertEq(#confirmed, 1, "the confirm is in flight")
		AssertEq(Coord.GetButtonState(key), State.IN_FLIGHT, "the row waits for the answer")
		Buy.OnThrottleDropped()
		AssertEq(Gate.IsBusy(), false, "the busy flag is released")
		AssertEq(Coord.GetButtonState(key), State.IDLE, "the row goes back to idle")
		AssertEq(refusals[#refusals], Refusal.DROPPED, "the player is told DROPPED")
		AssertEq(#refusals, 1, "once")
		AssertEq(#confirmed, 1, "nothing is confirmed again")
		End()
	end)

	Test("Throttle dropped with nothing in flight changes nothing: it is logged only, and a search in flight is not ended", function()
		Begin()
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals))
		Buy.OnThrottleDropped()
		AssertEq(Count("throttle.dropped"), 1, "logged")
		AssertEq(Last("throttle.dropped").data.purchaseInFlight, false, "no purchase in flight")
		AssertEq(#refusals, 0, "no refusal shown")
		AssertEq(Gate.IsBusy(), false, "busy unchanged")
		AssertEq(Gate.IsPurchaseHeld(), false, "no hold")
		AssertEq(Count("buy.cancelled"), 0, "no purchase cancelled")
		Gate.SetBusy(true, "post")
		Buy.OnThrottleDropped()
		AssertEq(Gate.IsBusy(), true, "a posting in flight is not ended by a drop")
		AssertEq(Gate.GetBusyKind(), "post", "and keeps its kind")
		AssertEq(#refusals, 0, "still no refusal shown")
		End()
	end)

	Test("Start refused for good: shown once, the button is idle", function()
		Begin()
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals))
		local offer, item = Offer(2592, 120), ItemOf(2592, "Other")
		local key = BV.OfferKey(offer)
		Api.Has = function() return false end
		Coord.Click(item, offer, nil, function() end, 5)
		AssertEq(Coord.GetButtonState(key), State.IDLE, "a refused start is not a wait")
		AssertEq(refusals[#refusals], Refusal.API_MISSING, "the failure is shown once")
		AssertEq(#started, 0, "nothing was bought")
		End()
	end)

		Test("Confirm: a confirm the busy flag refused is not sent by the busy timeout or the poll; the next Confirmar sends it once", function()
			Begin()
			local refusals, prompts = {}, {}
			Coord.SetPresenter(Presenter(refusals, prompts))
			local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
			Coord.Click(item, offer, nil, function() end, 5)
			Buy.HandleCommodityPrice(100, 500)
			AssertEq(#prompts, 1, "the Ask Mode confirmation opens with the quote")
			-- Another request holds the busy flag when the player confirms; its safety timeout releases it.
			Gate.SetBusy(true, "search")
			prompts[1].onConfirm()
			AssertEq(#confirmed, 0, "busy: nothing confirmed")
			AssertEq(#prompts, 2, "the modal shows again with the notice")
			AssertEq(Last("confirm.busy").data.reason, Refusal.BUSY, "logged as busy")
			Advance(Gate.AH_BUSY_TIMEOUT + 0.1)
			RunTimers()
			AssertEq(Count("busy.timeout"), 1, "the busy flag ended by its safety timeout")
			AssertEq(Gate.IsBusy(), false, "and it is clear")
			AssertEq(#confirmed, 0, "the timeout sends nothing")
			AssertEq(#prompts, 2, "and shows no modal")
			RunTimers()
			AssertEq(#confirmed, 0, "the poll sends nothing")
			prompts[2].onConfirm()
			AssertEq(#confirmed, 1, "the next Confirmar sends it, once")
			local busyToasts = 0
			for _, t in ipairs(toasts) do
				if t.message == BV.Text("confirm_busy") then busyToasts = busyToasts + 1 end
			end
			AssertEq(busyToasts, 0, "no busy toast: the notice is in the modal")
			End()
		end)

	Test("Replay: a purchase start with no quote, a search parked on busy, busy.timeout fires: the parked search is sent, not stuck", function()
		Begin()
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		local key = BV.OfferKey(offer)
		Coord.Click(item, offer, nil, function() end, 5)
		AssertEq(#started, 1, "the purchase start was sent")
		AssertEq(Gate.IsBusy(), true, "the purchase holds the busy flag, no quote ever comes")
		local searched, dropped = 0, nil
		local _, busyReason = Gate.CanSend("search")
		AssertEq(busyReason, Refusal.BUSY, "the player's search is refused busy")
		Gate.ParkUser("search", busyReason, function()
			local ok, reason = Gate.CanSend("search")
			if not ok then
				return false, reason
			end
			searched = searched + 1
			return true
		end, { onDrop = function(reason, info) dropped = { reason = reason, info = info } end })
		Advance(Gate.AH_BUSY_TIMEOUT + 0.1)
		RunTimers()
		AssertEq(Gate.IsBusy(), false, "the busy flag was released by its timeout")
		AssertEq(Count("busy.timeout"), 1, "the timeout is logged")
		AssertEq(searched, 1, "the parked search was sent by the timeout, not stuck")
		AssertEq(Last("user.park.sent").data.trigger, "busy_timeout", "resumed by the busy timeout")
		AssertEq(dropped, nil, "nothing dropped")
		AssertEq(Coord.GetButtonState(key), State.IDLE, "the purchase button is back to idle")
		AssertEq(#refusals, 1, "the purchase that never got its answer is told once")
		AssertEq(refusals[1], Refusal.UNCONFIRMED, "as unconfirmed")
		AssertEq(RunTimers(), 0, "nothing is left waiting: no timer keeps running")
		End()
	end)

	Test("Player slot: a newer player request replaces the parked one (REPLACED), and only the newest is sent", function()
		Begin()
		ready = false
		local sent, dropped = {}, {}
		local function Send(name)
			return function()
				local ok, reason = Gate.CanSend(name)
				if not ok then
					return false, reason
				end
				sent[#sent + 1] = name
				return true
			end
		end
		Gate.ParkUser("search", Refusal.THROTTLED, Send("first"), { onDrop = function(r, info) dropped[#dropped + 1] = { r, info.cancelled } end })
		Gate.ParkUser("search", Refusal.THROTTLED, Send("second"), { onDrop = function(r, info) dropped[#dropped + 1] = { r, info.cancelled } end })
		AssertEq(dropped[1][1], Refusal.REPLACED, "the older one is replaced")
		AssertEq(dropped[1][2], true, "as a dismissal")
		ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#sent, 1, "exactly one request is sent")
		AssertEq(sent[1], "second", "the newest")
		End()
	end)

	Test("Player slot: closing the Auction House drops the parked request silently", function()
		Begin()
		ready = false
		local sent, dropped = {}, nil
		Gate.ParkUser("search", Refusal.THROTTLED, function()
			sent[#sent + 1] = "search"
			return true
		end, { onDrop = function(r, info) dropped = { r, info } end })
		Gate.CancelUser(Refusal.AH_CLOSED)
		ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#sent, 0, "nothing is sent after the close")
		AssertEq(dropped[1], Refusal.AH_CLOSED, "the request ends with the close")
		AssertEq(dropped[2].cancelled, true, "as a cancellation")
		AssertEq(#toasts, 0, "no toast")
		End()
	end)

	Test("Player slot: a parked request that never gets ready times out at the hard deadline and its caller is told", function()
		Begin()
		ready = false
		local dropped = nil
		Gate.ParkUser("search", Refusal.THROTTLED, function() return false, Refusal.THROTTLED end, {
			onDrop = function(r, info) dropped = { reason = r, info = info } end,
		})
		for _ = 1, 40 do
			Advance(0.25)
			RunTimers()
		end
		AssertEq(dropped.reason, Refusal.THROTTLED, "dropped with its refusal")
		AssertEq(dropped.info.timeout, true, "by the hard timeout")
		AssertEq(Last("user.park.timeout").data.kind, "search", "logged")
		AssertEq(RunTimers(), 0, "nothing waits")
		End()
	end)

	Test("Safety poll covers the busy flag: a busy flag that clears without any event releases the parked search", function()
		Begin()
		local searched = 0
		Gate.SetStateForTests(nil, true)
		Gate.ParkUser("search", Refusal.BUSY, function()
			local ok, reason = Gate.CanSend("search")
			if not ok then
				return false, reason
			end
			searched = searched + 1
			return true
		end, {})
		Gate.SetStateForTests(nil, false)
		AssertEq(searched, 0, "nothing happens until the poll runs")
		RunTimers()
		AssertEq(searched, 1, "the poll sent it once the flag is clear")
		AssertEq(Last("user.park.sent").data.trigger, "poll", "by the poll")
		End()
	end)

	-- ---------------------------------------------------------------- A parked search is never displaced by a purchase
	-- A request that sends `name` through the gate (it passes Gate.CanSend itself, as the real requests do).
	local function SendAs(name, sent, dropped)
		return function()
			local ok, reason = Gate.CanSend(name)
			if not ok then
				return false, reason
			end
			sent[#sent + 1] = name
			return true
		end, { onDrop = function(r, info) if dropped then dropped[#dropped + 1] = { name = name, reason = r, cancelled = info.cancelled } end end }
	end

		Test("Purchase never parked: the gate refuses a purchase at once, logs user.park.refused_buy and holds nothing", function()
			Begin()
			ready = false
			local sent, dropped = {}, {}
			local send, handlers = SendAs("confirm", sent, dropped)
			Gate.ParkUser("buy", Refusal.THROTTLED, send, handlers)
			AssertEq(#dropped, 1, "the caller is told at once")
			AssertEq(dropped[1].name, "confirm", "the purchase")
			AssertEq(dropped[1].reason, Refusal.THROTTLED, "with its refusal")
			AssertEq(Count("user.park.refused_buy"), 1, "logged as refused")
			AssertEq(Last("user.park.refused_buy").level, "warn", "as a warning")
			AssertEq(Count("user.park"), 0, "nothing is parked")
			AssertEq(Gate.HasWaitingUser(), false, "nothing waits")
			ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#sent, 0, "readiness sends nothing")
			End()
		end)

		Test("Parked search: a refused purchase does not displace the parked search, which is sent alone on readiness", function()
			Begin()
			ready = false
			local sent, dropped = {}, {}
			local search, searchHandlers = SendAs("search", sent, dropped)
			Gate.ParkUser("search", Refusal.THROTTLED, search, searchHandlers)
			local confirm, confirmHandlers = SendAs("confirm", sent, dropped)
			Gate.ParkUser("buy", Refusal.THROTTLED, confirm, confirmHandlers)
			AssertEq(#dropped, 1, "only the refused purchase is dropped")
			AssertEq(dropped[1].name, "confirm", "the purchase")
			ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(table.concat(sent, ","), "search", "the parked search is sent; the purchase never is")
			End()
		end)

		Test("Parked search: closing the Auction House drops it, and a purchase refused meanwhile is never sent", function()
			Begin()
			ready = false
			local sent, dropped = {}, {}
			local search, searchHandlers = SendAs("search", sent, dropped)
			Gate.ParkUser("search", Refusal.THROTTLED, search, searchHandlers)
			local confirm, confirmHandlers = SendAs("confirm", sent, dropped)
			Gate.ParkUser("buy", Refusal.THROTTLED, confirm, confirmHandlers)
			Gate.CancelUser(Refusal.AH_CLOSED)
			ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#sent, 0, "nothing is sent after the close")
			AssertEq(#dropped, 2, "both requests end")
			AssertEq(dropped[2].reason, Refusal.AH_CLOSED, "the search ends with the close")
			End()
		end)

		Test("Parked search: a cancel filtered to the search drops it and leaves nothing waiting", function()
			Begin()
			ready = false
			local sent, dropped = {}, {}
			local search, handlers = SendAs("search", sent, dropped)
			Gate.ParkUser("search", Refusal.THROTTLED, search, handlers)
			Gate.CancelUser(Refusal.CANCELLED, function(kind) return kind == "search" end)
			AssertEq(#dropped, 1, "the search is dropped")
			AssertEq(dropped[1].cancelled, true, "as a cancel")
			AssertEq(Gate.HasWaitingUser(), false, "nothing waits")
			ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#sent, 0, "nothing is sent")
			End()
		end)

	Test("Browsing queries are refused once the Auction House is closed, and the refusal is logged as closed", function()
		Begin()
		Gate.SetAHOpen(true)
		AssertEq(Gate.CanSend("search"), true, "a query is sent while the window is open and the client is ready")
		Gate.SetAHOpen(false)
		local ok, reason = Gate.CanSend("search")
		AssertEq(ok, false, "a search is refused once the window is closed")
		AssertEq(reason, Refusal.AH_CLOSED, "with the reason closed")
		AssertEq(Last("request.refused").data.reason, Refusal.AH_CLOSED, "and logged with it")
		AssertEq(Gate.CanSend("bid"), true, "a purchase is not refused by the closed flag itself (the buy service owns its end)")
		Gate.SetAHOpen(true)
		End()
	end)
end
