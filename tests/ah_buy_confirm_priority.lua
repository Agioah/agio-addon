-- Offline tests for the purchase priority on the Auction House throttle. A purchase in flight (from its start until its result
-- or cancel) holds the throttle for itself: the browsing queries (search, browse, owned, favorites) are deferred and parked,
-- never sent, so the Confirmar of the purchase goes out at once. A confirm parked by the client's throttle is sent before
-- any parked query, and the queries are sent when the purchase ends. A quote that waits for its click holds for
-- Gate.PURCHASE_QUOTE_HOLD_SECONDS at most. The same hold covers the Full Scan start (refused as busy, no replicate
-- request) and the Sniper's steps and next page (waiting in the gate, sent once after the hold, never after a Pause).
-- The clock, the client throttle, the timers and Agio.Log are faked. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate
	local Api = Agio.AH.Api
	local Coord = Agio.MODULES.BuyCoordinator
	local Refusal = Agio.Enums.PurchaseRefusal
	local Buy = Agio.AH.Buy

	local realGetTime, realTimer, realLog, realNotify = _G.GetTime, _G.C_Timer, Agio.Log, Agio.Kit.Notify
	local realIsReady, realHas = Api.IsMessageSystemReady, Api.Has
	local realStart, realConfirm = Api.StartCommoditiesPurchase, Api.ConfirmCommoditiesPurchase
	local realGoblin = Agio.Config.Get("ahGoblinMode")

	local clock, timers, logs, toasts, ready, started, confirmed = 100, {}, {}, {}, true, {}, {}

	local function Advance(sec)
		clock = clock + sec
	end

	-- Runs the timers that are due on the fake clock (a timer armed by a running timer waits for the next run).
	local function RunTimers()
		local due, later = {}, {}
		for _, t in ipairs(timers) do
			if t.at <= clock then
				due[#due + 1] = t
			else
				later[#later + 1] = t
			end
		end
		timers = later
		for _, t in ipairs(due) do
			t.fn()
		end
		return #due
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
		_G.C_Timer = { After = function(sec, fn) timers[#timers + 1] = { at = clock + sec, fn = fn } end }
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

	-- A scenario: its own clean client state, and the state is restored even when one of its assertions fails (the
	-- harness then goes on with the next test).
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

	-- Clicks Comprar on an Ask Mode commodity offer and receives its quote: the confirmation modal is on screen.
	local function QuotedPurchase(prompts)
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals, prompts))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		Coord.Click(item, offer, nil, function() end, 5)
		Buy.HandleCommodityPrice(100, 500)
		AssertEq(#prompts, 1, "the Ask Mode confirmation opens with the quote")
		return offer, item
	end

	-- A request that sends a browsing search through the gate, as the views do; a refused one is parked in the player slot.
	local function SearchRequest(name, sent)
		return function()
			local ok, reason = Gate.CanSend("search")
			if not ok then
				return false, reason
			end
			sent[#sent + 1] = name
			return true
		end
	end

	-- Asks for a search the way the Auction House views do: sent now, or parked until the gate lets it go. Returns the refusal.
	local function AskSearch(name, sent)
		local send = SearchRequest(name, sent)
		local ok, reason = send()
		if not ok then
			Gate.ParkUser("search", reason, send, {})
		end
		return reason
	end

	Scenario("Purchase priority: a search asked while a quote waits for its confirm is deferred, and the confirm goes out at once", function()
		local prompts, sent = {}, {}
		QuotedPurchase(prompts)
		AssertEq(Gate.IsPurchaseHeld(), true, "the quoted purchase holds the auction throttle")
		AssertEq(Gate.IsBusy(), false, "the quote released the busy flag (the server holds the quote)")
		local reason = AskSearch("search", sent)
		AssertEq(reason, Refusal.BUSY, "the search is refused while the purchase holds the throttle")
		AssertEq(#sent, 0, "the search is not sent")
		AssertEq(Count("request.deferred_for_buy"), 1, "the deferral is logged")
		AssertEq(Last("request.deferred_for_buy").data.purchaseKind, "quote", "with the purchase it waits for")
		AssertEq(Last("request.deferred_for_buy").data.kind, "search", "and the request kind")
		AssertTrue(Last("request.deferred_for_buy").data.heldSec ~= nil, "and how long the purchase has held")
		prompts[1].onConfirm()
		AssertEq(#confirmed, 1, "the confirm goes out at once, past the parked search")
		AssertEq(confirmed[1].qty, 5, "for the quoted quantity")
		AssertEq(#sent, 0, "the search still waits: the confirm holds the throttle now")
		AssertEq(#started, 1, "one purchase was started")
		Buy.OnCommodityPurchaseSucceeded()
		AssertEq(Gate.IsPurchaseHeld(), false, "the purchase result ends the hold")
		AssertEq(table.concat(sent, ","), "search", "the parked search is sent after the purchase result")
		AssertEq(Last("buy.priority.released").data.reason, "result", "the release names the result")
		AssertEq(Last("buy.priority.released").data.kind, "confirm", "and the kind of the hold it ends")
		AssertEq(Count("user.park.sent"), 1, "the parked search is logged as sent on readiness")
	end)

	Scenario("Purchase priority: a confirm the client's throttle would refuse is sent at the click (the client queues it), and the search is sent after the purchase result", function()
		-- Every request that reaches the client is recorded in `order`: the confirm and the search.
		local prompts, order = {}, {}
		QuotedPurchase(prompts)
		AssertEq(AskSearch("search", order), Refusal.BUSY, "the search is deferred behind the quoted purchase")
		Api.ConfirmCommoditiesPurchase = function()
			order[#order + 1] = "confirm"
			return true
		end
		ready = false
		prompts[1].onConfirm()
		AssertEq(table.concat(order, ","), "confirm", "throttled: the confirm is sent at the click, the client queues it")
		AssertEq(#prompts, 1, "no modal shows again")
		AssertEq(Count("user.park"), 1, "only the search is parked")
		AssertEq(Last("user.park").data.kind, "search", "no confirm is parked")
		AssertEq(Count("confirm.busy"), 0, "no refusal is logged")
		ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(table.concat(order, ","), "confirm", "readiness sends nothing more: the search waits for the purchase")
		Buy.OnCommodityPurchaseSucceeded()
		AssertEq(table.concat(order, ","), "confirm,search", "the search is sent after the purchase result")
		AssertEq(Gate.HasWaitingUser(), false, "nothing waits any more")
	end)

	Scenario("Purchase priority: a parked search waits through the whole purchase and is sent when it is cancelled", function()
		local prompts, sent = {}, {}
		QuotedPurchase(prompts)
		AssertEq(AskSearch("search", sent), Refusal.BUSY, "deferred")
		ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(#sent, 0, "a ready client does not let the search go during the quote")
		Coord.Reset()
		AssertEq(Gate.IsPurchaseHeld(), false, "the cancel ends the hold")
		AssertEq(table.concat(sent, ","), "search", "the parked search is sent after the cancel")
		AssertEq(Last("buy.priority.released").data.reason, "cancelled", "the release names the cancel")
	end)

	Scenario("Purchase priority: a quote nobody confirms holds the throttle for the quote window only, then the search goes and the quote stays", function()
		local prompts, sent = {}, {}
		QuotedPurchase(prompts)
		AssertEq(AskSearch("search", sent), Refusal.BUSY, "deferred while the quote waits")
		-- The parked search does not age while the quote holds: it is still waiting past its own park timeout.
		for _ = 1, 38 do
			Advance(0.25)
			RunTimers()
		end
		AssertEq(Gate.IsPurchaseHeld(), true, "still held inside the quote window")
		AssertEq(#sent, 0, "the search still waits inside the window")
		AssertEq(Count("user.park.timeout"), 0, "the search is not dropped by the park timeout")
		Advance(1)
		RunTimers()
		AssertEq(Gate.IsPurchaseHeld(), false, "the window ended the hold")
		AssertEq(Last("buy.priority.released").data.reason, "window_timeout", "the release names the window")
		AssertEq(table.concat(sent, ","), "search", "the search is sent")
		prompts[1].onConfirm()
		AssertEq(#confirmed, 1, "the quote is still there: its confirm still goes out")
	end)

	Scenario("Purchase priority: a purchase start with no quote yet holds the searches; the busy timeout ends the hold and sends them", function()
		local refusals = {}
		Coord.SetPresenter(Presenter(refusals))
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		Coord.Click(item, offer, nil, function() end, 5)
		AssertEq(#started, 1, "the quote is asked")
		local sent = {}
		AssertEq(AskSearch("search", sent), Refusal.BUSY, "the search is deferred during the start")
		Advance(Gate.AH_BUSY_TIMEOUT + 0.1)
		RunTimers()
		AssertEq(Gate.IsPurchaseHeld(), false, "the busy timeout ended the hold")
		AssertEq(Last("buy.priority.released").data.reason, "busy_timeout", "named as the busy timeout")
		AssertEq(table.concat(sent, ","), "search", "the search is sent")
	end)

	Scenario("Purchase priority: bids, posts and cancels are not held by a purchase in flight, only the browsing queries", function()
		local prompts = {}
		QuotedPurchase(prompts)
		AssertEq(Gate.CanSend("bid"), true, "a purchase bid is not deferred")
		AssertEq(Gate.CanSend("post"), true, "a posting is not deferred")
		AssertEq(Gate.CanSend("cancel"), true, "an auction cancel is not deferred")
		AssertEq(Gate.CanSend("commodity"), true, "a purchase request is not deferred")
		AssertEq(Gate.CanSend("browse"), false, "a browse is deferred")
		AssertEq(Gate.CanSend("owned"), false, "an owned list request is deferred")
	end)

	Scenario("Purchase priority: a search deferred during a purchase is never dropped by the park timeout while the purchase holds", function()
		local prompts, sent = {}, {}
		QuotedPurchase(prompts)
		AskSearch("search", sent)
		for _ = 1, 36 do
			Advance(0.25)
			RunTimers()
		end
		AssertEq(Count("user.park.timeout"), 0, "no park timeout while the quote holds")
		AssertEq(Gate.HasWaitingUser(), true, "the search still waits")
	end)

	-- The Full Scan start is a request of the same kind: a purchase in flight refuses it as busy (the notice a busy start
	-- gets today), it sends no replicate request, and the deferral is logged with its kind.
	Scenario("Purchase priority: a Full Scan start during a purchase hold is refused as busy and sends no replicate request", function()
		local wasOpen = Gate.IsAHOpen()
		Gate.SetStateForTests(true, false)
		local replicated = 0
		local realReplicate = Api.ReplicateItems
		Api.ReplicateItems = function()
			replicated = replicated + 1
			return true
		end
		local ok, err = pcall(function()
			Gate.BeginPurchaseHold("commodity")
			local started, reason = Agio.AuctionScanner.StartFullScan()
			AssertEq(started, false, "the Full Scan start is refused during the purchase hold")
			AssertEq(reason, Refusal.BUSY, "refused as busy, the same notice as a busy start")
			AssertEq(replicated, 0, "no replicate request is sent")
			AssertEq(Agio.AuctionScanner.GetFullScanStatus().state, "idle", "the scan never starts")
			AssertEq(Count("request.deferred_for_buy"), 1, "the deferral is logged")
			AssertEq(Last("request.deferred_for_buy").data.kind, "fullscan", "with the Full Scan kind")
			AssertTrue(Last("request.deferred_for_buy").data.heldSec ~= nil, "and how long the purchase has held")
			AssertEq(Last("fullscan.blocked").data.reason, Refusal.BUSY, "the block is logged with its reason")
			AssertEq(Last("fullscan.blocked").data.purchaseHeld, true, "and the purchase that holds it")
			Gate.EndPurchaseHold("result")
			local _, why = Agio.AuctionScanner.CanFullScan()
			AssertTrue(why ~= Refusal.BUSY, "once the hold ends the Full Scan is no longer refused as busy")
		end)
		Api.ReplicateItems = realReplicate
		Gate.SetStateForTests(wasOpen, false)
		if not ok then
			error(err, 0)
		end
	end)

	-- The Sniper over a fake client: one category, its browse and its next pages counted, its event handlers and the tick
	-- of its own frame captured (the Sniper runs its steps from that tick). `fire` delivers a browse-results event.
	-- `restore` puts every client function back and forgets the run.
	local function SniperRig()
		local Engine = Agio.MODULES.SniperEngine
		local rig = { browses = 0, mores = 0, fullPage = false, tick = nil, handlers = {}, wasOpen = Gate.IsAHOpen() }
		local saved = {
			avail = Api.IsAvailable, full = Api.HasFullBrowseResults, more = Api.RequestMoreBrowseResults,
			send = Api.SendBrowseQuery, cats = Agio.AH.Query.GetCategories, items = Agio.AH.Query.GetBrowseItems,
			frame = _G.CreateFrame, cfg = Agio.db.sniperCategories, register = Agio.Events.RegisterWoWEvent,
		}
		Agio.Events.RegisterWoWEvent = function(name, fn)
			rig.handlers[name] = fn
		end
		function rig.fire()
			rig.handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
		end
		Engine.ResetForTests()
		Api.IsAvailable = function() return true end
		Api.HasFullBrowseResults = function() return rig.fullPage end
		Api.RequestMoreBrowseResults = function()
			rig.mores = rig.mores + 1
			return true
		end
		Api.SendBrowseQuery = function()
			rig.browses = rig.browses + 1
			return true
		end
		Agio.AH.Query.GetCategories = function() return { { id = "1", name = "Hierbas", filters = {} } } end
		Agio.AH.Query.GetBrowseItems = function() return {} end
		Agio.Config.Set("sniperCategories", { ["1"] = true })
		_G.CreateFrame = function()
			return {
				RegisterEvent = function() end,
				SetScript = function(_, script, fn)
					if script == "OnUpdate" then
						rig.tick = fn
					end
				end,
			}
		end
		function rig.restore()
			pcall(function() Engine.Stop("test") end)
			Engine.ResetForTests()
			Agio.Events.RegisterWoWEvent = saved.register
			Api.IsAvailable, Api.HasFullBrowseResults, Api.RequestMoreBrowseResults = saved.avail, saved.full, saved.more
			Api.SendBrowseQuery, Agio.AH.Query.GetCategories, Agio.AH.Query.GetBrowseItems = saved.send, saved.cats, saved.items
			_G.CreateFrame, Agio.db.sniperCategories = saved.frame, saved.cfg
			Gate.SetStateForTests(rig.wasOpen, false)
		end
		return rig
	end

	-- Runs fn with a Sniper rig and restores the rig even when an assertion fails.
	local function WithSniper(fn)
		local rig = SniperRig()
		local ok, err = pcall(fn, rig)
		rig.restore()
		if not ok then
			error(err, 0)
		end
	end

	-- Starts the Sniper and lets its first category browse go out (the tick runs the first step).
	local function StartSniper(rig)
		Gate.SetStateForTests(true, false)
		AssertEq(Agio.MODULES.SniperEngine.Start(), true, "the Sniper starts")
		AssertTrue(rig.tick ~= nil, "the Sniper's tick is captured")
	end

	Scenario("Purchase priority: the Sniper's next page during a purchase hold is sent once, after the hold ends", function()
		WithSniper(function(rig)
			local Engine = Agio.MODULES.SniperEngine
			-- A category browse that comes while a purchase holds the throttle waits; it goes out after the hold.
			StartSniper(rig)
			Gate.BeginPurchaseHold("commodity")
			rig.tick(nil, 1)
			AssertEq(rig.browses, 0, "the category browse waits while the purchase holds")
			Gate.EndPurchaseHold("result")
			rig.tick(nil, 1)
			AssertEq(rig.browses, 1, "the category browse goes out once the hold ends")
			-- The first page arrives and the client holds more: the next page is asked during a new hold.
			Gate.BeginPurchaseHold("commodity")
			rig.fire()
			AssertEq(rig.mores, 0, "the next page is not sent during the hold")
			AssertEq(Gate.HasWaitingUser(), true, "the page waits in the gate")
			AssertEq(Last("request.deferred_for_buy").data.kind, "sniper", "logged as deferred with the Sniper kind")
			AssertTrue(Last("request.deferred_for_buy").data.heldSec ~= nil, "and how long the purchase has held")
			AssertEq(Engine.GetState(), "QUERYING", "the Sniper keeps waiting on its page, it does not move on")
			for _ = 1, 10 do
				Advance(0.25)
				RunTimers()
			end
			AssertEq(rig.mores, 0, "the page is still held after the poll cycles")
			Gate.EndPurchaseHold("result")
			AssertEq(rig.mores, 1, "the page is sent once the hold ends")
			AssertEq(Gate.HasWaitingUser(), false, "nothing waits any more")
			AssertEq(Last("user.park.sent").data.kind, "sniper", "the gate logs the page as sent")
			-- The page's results arrive: the category ends on them, with no second page and no second browse.
			rig.fullPage = true
			rig.fire()
			for _ = 1, 40 do
				Advance(0.25)
				RunTimers()
			end
			AssertEq(rig.mores, 1, "no duplicate page")
			AssertEq(rig.browses, 1, "no re-browse of the category")
			AssertEq(Gate.EndPurchaseHold("result"), false, "no hold is left to send anything again")
		end)
	end)

	Scenario("Blocked purchase: a blocked call of Agio ends the pending commodity purchase at once, with one error toast", function()
		-- The real presenter: the toast is the one the player sees (AHModals.ShowRefusal -> Kit.ShowRefusal -> Kit.Notify).
		Coord.SetPresenter(Agio.UI.AHModals)
		local offer, item = Offer(2589, 100), ItemOf(2589, "Lino")
		local key = Agio.MODULES.BuyValidation.OfferKey(offer)
		local done = 0
		Coord.Click(item, offer, nil, function() done = done + 1 end, 5)
		AssertEq(#started, 1, "the quote is asked from the row click")
		AssertEq(Coord.GetButtonState(key), Agio.Enums.BuyButtonState.IN_FLIGHT, "waiting for the quote")
		-- Another addon's blocked call is not our purchase: the purchase keeps waiting.
		Buy.OnAddonActionBlocked("blocked", "OtherAddon", "StartCommoditiesPurchase")
		AssertEq(Coord.GetButtonState(key), Agio.Enums.BuyButtonState.IN_FLIGHT, "another addon's block leaves the purchase waiting")
		AssertEq(#toasts, 0, "and shows nothing")
		Buy.OnAddonActionBlocked("blocked", "Agio_AH", "StartCommoditiesPurchase")
		AssertEq(Coord.GetButtonState(key), Agio.Enums.BuyButtonState.IDLE, "the row is idle at once, not after the safety timeout")
		AssertEq(Gate.IsPurchaseHeld(), false, "the purchase hold is released")
		AssertEq(Gate.IsBusy(), false, "the busy flag is released")
		AssertEq(done, 0, "nothing was bought")
		AssertEq(Last("buy.cancelled").data.reason, "blocked", "the purchase ends with reason blocked")
		AssertEq(Last("addon.action.blocked").data.purchasePending, true, "the block names the purchase it ended")
		AssertEq(#toasts, 1, "one toast")
		AssertEq(toasts[1].kind, "error", "as an error")
		AssertEq(toasts[1].message, Agio.Strings.T("ahnotice", "buy_blocked"), "with the buy_blocked text")
		Advance(10)
		RunTimers()
		AssertEq(#toasts, 1, "the safety timeout shows no second toast")
		AssertEq(Count("buy.unconfirmed") + Count("buy.timeout"), 0, "and no timeout fires for the ended purchase")
	end)

	Scenario("Purchase priority: a Sniper Pause while its next page waits for a purchase ends the wait, the page is never sent", function()
		WithSniper(function(rig)
			local Engine = Agio.MODULES.SniperEngine
			StartSniper(rig)
			rig.tick(nil, 1)
			AssertEq(rig.browses, 1, "the category browse is sent")
			Gate.BeginPurchaseHold("commodity")
			rig.fire()
			AssertEq(Gate.HasWaitingUser(), true, "the page waits in the gate")
			Engine.Pause("test")
			AssertEq(Gate.HasWaitingUser(), false, "the Pause drops the page's wait")
			AssertEq(Engine.GetState(), "PAUSED", "the Sniper is paused")
			Gate.EndPurchaseHold("result")
			AssertEq(rig.mores, 0, "the paused page is never sent after the hold")
			AssertEq(Count("browse.page_dropped"), 0, "a Pause is not a dropped page: nothing is finished behind its back")
		end)
	end)
end
