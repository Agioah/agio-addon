-- Offline tests for the R refresh of the Auction House, which stops everything in flight before it refreshes
-- (Agio.AH.Refresh.RequestRefresh): the gate's parked and held requests, the purchase hold and the busy flag (Gate.StopAll),
-- the posting waiting for its confirmation (Post.Dismiss, its modal closes on AH_POST_CANCELLED), the purchase the
-- window holds for the player (Coordinator.StopAll: the commodity cancelled on the client, the row reset) and then the
-- refresh itself, which still runs. The client, the clock, the timers and Agio.Log are faked. Loaded by tests/run.lua, which
-- passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate
	local Refresh = Agio.AH.Refresh
	local Post = Agio.AH.Post
	local Api = Agio.AH.Api
	local Buy = Agio.AH.Buy
	local Coord = Agio.MODULES.BuyCoordinator
	local Refusal = Agio.Enums.PurchaseRefusal
	local Source = Agio.Enums.RefreshSource

	local function ReadFile(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return text
	end

	local function Find(list, pred)
		for i = 1, #list do
			if pred(list[i]) then
				return list[i]
			end
		end
		return nil
	end

	-- Runs the timers armed so far (the safety poll re-arms itself; the test runs each batch once).
	local function RunTimers(h)
		local list = h.timers
		h.timers = {}
		for i = 1, #list do
			list[i]()
		end
	end

	-- Runs fn(h) with the fakes in place and restores every global and field it replaces, also when fn fails.
	local function WithFakes(fn)
		local h = {
			logs = {}, timers = {}, drops = {}, emitted = {}, performed = 0, sent = 0, commodityCancels = 0,
			ready = true, stateAtRefresh = nil,
		}
		local saved = {
			log = Agio.Log, timer = _G.C_Timer, getTime = _G.GetTime, ah = _G.C_AuctionHouse, enum = _G.Enum,
			loc = _G.ItemLocation, cont = _G.C_Container, open = Gate.IsAHOpen(), emit = Agio.Events.Emit,
			hasUnconfirmed = Buy.HasUnconfirmedCommodity,
		}

		Agio.Log = function(level, _, evt, _, data)
			h.logs[#h.logs + 1] = { level = level, evt = evt, data = data }
		end
		_G.C_Timer = { After = function(_, fn) h.timers[#h.timers + 1] = fn end }
		_G.GetTime = function() return 100 end
		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerItemInfo = function() return { itemID = 2589, itemName = "Linen Cloth", stackCount = 1500 } end,
		}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return h.ready end,
			GetItemCommodityStatus = function() return 1 end,
			GetAvailablePostCount = function() return 1200 end,
			SupportsCopperValues = function() return true end,
			-- The client holds the commodity posting for the player's confirmation.
			PostCommodity = function() return true end,
			CancelCommoditiesPurchase = function() h.commodityCancels = h.commodityCancels + 1 end,
		}
		Agio.Events.Emit = function(name, ...)
			if name == "AH_POST_CANCELLED" then
				h.emitted[#h.emitted + 1] = (...)
			end
			return saved.emit(name, ...)
		end

		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Refresh.Bind(nil)

		local ok, err = pcall(fn, h)

		Refresh.Bind(nil)
		Gate.ResetForTests()
		Gate.SetStateForTests(saved.open, false)
		Agio.Log, _G.C_Timer, _G.GetTime = saved.log, saved.timer, saved.getTime
		_G.C_AuctionHouse, _G.Enum, _G.ItemLocation, _G.C_Container = saved.ah, saved.enum, saved.loc, saved.cont
		Agio.Events.Emit = saved.emit
		Buy.HasUnconfirmedCommodity = saved.hasUnconfirmed
		if not ok then
			error(err, 0)
		end
	end

	local function ParkSearch(h)
		Gate.ParkUser("search", Refusal.THROTTLED, function()
			h.sent = h.sent + 1
			return true
		end, { onDrop = function(reason) h.drops = h.drops or {}; h.drops[#h.drops + 1] = reason end })
	end

	Test("R stop: Gate.StopAll drops the parked and the held request with its reason, ends the purchase hold and the busy flag, and sends nothing", function()
		WithFakes(function(h)
			h.ready = false
			local drops = {}
			local function onDrop(reason)
				drops[#drops + 1] = reason
			end
			Gate.ParkUser("search", Refusal.THROTTLED, function() h.sent = h.sent + 1; return true end, { onDrop = onDrop })
			Gate.ParkUser("refresh", Refusal.THROTTLED, function() h.sent = h.sent + 1; return true end,
				{ automatic = true, onDrop = onDrop })
			Gate.BeginPurchaseHold("commodity")
			Gate.SetStateForTests(nil, true)
			AssertEq(Gate.HasWaitingUser(), true, "a player request and the one behind it wait")

			local stopped = Gate.StopAll(Refusal.CANCELLED)
			AssertEq(stopped.parked, true, "the parked request is reported as stopped")
			AssertEq(stopped.held, true, "the held request is reported as stopped")
			AssertEq(stopped.busy, true, "the busy flag is reported as stopped")
			AssertEq(stopped.purchaseHold, true, "the purchase hold is reported as ended")
			AssertEq(#drops, 2, "both waiting requests get their onDrop")
			AssertEq(drops[1], Refusal.CANCELLED, "the parked one with the stop's reason")
			AssertEq(drops[2], Refusal.CANCELLED, "the held one with the stop's reason")
			AssertEq(Gate.HasWaitingUser(), false, "nothing waits any more")
			AssertEq(Gate.IsBusy(), false, "the busy flag is released")
			AssertEq(Gate.IsPurchaseHeld(), false, "the purchase hold is ended")

			h.ready = true
			RunTimers(h)
			AssertEq(h.sent, 0, "nothing that was stopped is sent once the client is ready")
		end)
	end)

	Test("R stop: Gate.StopAll on an idle gate stops nothing and reports nothing", function()
		WithFakes(function()
			local stopped = Gate.StopAll(Refusal.CANCELLED)
			AssertEq(stopped.parked, false, "no parked request")
			AssertEq(stopped.held, false, "no held request")
			AssertEq(stopped.busy, false, "no busy flag")
			AssertEq(stopped.purchaseHold, false, "no purchase hold")
		end)
	end)

	Test("R stop: Api.CancelCommoditiesPurchase calls the client, and is a guarded no-op without the function", function()
		WithFakes(function(h)
			AssertEq(Api.CancelCommoditiesPurchase(), true, "the client call goes through")
			AssertEq(h.commodityCancels, 1, "the client was asked once")
			_G.C_AuctionHouse = {}
			AssertEq(Api.CancelCommoditiesPurchase(), false, "a client without the function is answered false, nothing is called")
			AssertEq(h.commodityCancels, 1, "and nothing more was called")
		end)
	end)

	Test("R stop: Coordinator.StopAll cancels the commodity the client holds for the player, and touches nothing when none waits", function()
		WithFakes(function(h)
			Buy.HasUnconfirmedCommodity = function() return false end
			local none = Coord.StopAll(Refusal.CANCELLED)
			AssertEq(none.askModal, false, "no Ask Mode confirmation is open")
			AssertEq(none.commodityCancelled, false, "no commodity purchase is cancelled")
			AssertEq(none.rowReset, false, "no row waits for its Confirmar click")
			AssertEq(h.commodityCancels, 0, "the client is not asked")

			Buy.HasUnconfirmedCommodity = function() return true end
			local stopped = Coord.StopAll(Refusal.CANCELLED)
			AssertEq(stopped.commodityCancelled, true, "the commodity purchase the client holds is cancelled")
			AssertEq(h.commodityCancels, 1, "the client was asked once")
		end)
	end)

	Test("R stop: RequestRefresh stops the gate, the posting and the purchases first, then refreshes", function()
		WithFakes(function(h)
			-- The window binds its refresh and its purchase stop, as the AH window does.
			Refresh.Bind({
				perform = function()
					h.performed = h.performed + 1
					h.stateAtRefresh = {
						waiting = Gate.HasWaitingUser(), busy = Gate.IsBusy(), posting = Post.GetPending() ~= nil,
						hold = Gate.IsPurchaseHeld(),
					}
				end,
				stopBuys = function(reason)
					return Coord.StopAll(reason)
				end,
			})

			-- A posting the client holds for the player's confirmation (the gate stays free for it).
			local posted, why = Post.PostFromBag(0, 1, 8, 1000, 1514)
			AssertEq(posted, false, "the posting waits for its confirmation")
			AssertEq(why, Post.NEEDS_CONFIRMATION, "it is the confirmation that waits")

			-- A search parked behind the client's throttle, a purchase in flight and a commodity waiting for its click.
			h.ready = false
			ParkSearch(h)
			Gate.BeginPurchaseHold("commodity")
			Gate.SetStateForTests(nil, true)
			Buy.HasUnconfirmedCommodity = function() return true end

			local refreshed = Refresh.RequestRefresh(Source.HOTKEY)
			AssertEq(refreshed, true, "the refresh runs")
			AssertEq(h.performed, 1, "the window refreshed once")
			AssertEq(h.stateAtRefresh.waiting, false, "nothing waited at the refresh")
			AssertEq(h.stateAtRefresh.busy, false, "the busy flag was released before the refresh")
			AssertEq(h.stateAtRefresh.posting, false, "the posting waiting for its confirmation was dropped before the refresh")
			AssertEq(h.stateAtRefresh.hold, false, "the purchase hold ended before the refresh")
			AssertEq(h.drops[1], Refusal.CANCELLED, "the parked search got its drop with the stop's reason")
			AssertEq(Post.GetPending(), nil, "the posting is gone")
			AssertEq(h.emitted[1], "cancelled", "its modal is told to close")
			AssertEq(h.commodityCancels, 1, "the commodity purchase is cancelled on the client")

			local stop = Find(h.logs, function(entry) return entry.evt == "refresh.stop_all" end)
			AssertTrue(stop ~= nil, "one refresh.stop_all line is logged")
			AssertEq(stop.level, "info", "at info level")
			AssertEq(stop.data.source, Source.HOTKEY, "with the source of the refresh")
			AssertEq(stop.data.parkedRequest, true, "the parked request is counted")
			AssertEq(stop.data.busyCleared, true, "the busy flag is counted")
			AssertEq(stop.data.purchaseHoldEnded, true, "the purchase hold is counted")
			AssertEq(stop.data.postingCancelled, true, "the posting is counted")
			AssertEq(stop.data.commodityCancelled, true, "the commodity cancellation is counted")
		end)
	end)

	Test("R stop: a posting canceller that fails is logged, counts as nothing dropped, and R still refreshes", function()
		WithFakes(function(h)
			Refresh.Bind({
				perform = function() h.performed = h.performed + 1 end,
				stopBuys = function(reason) return Coord.StopAll(reason) end,
			})
			local savedDismiss = Post.Dismiss
			Post.Dismiss = function() error("synthetic dismiss failure") end
			local ok, err = pcall(Refresh.RequestRefresh, Source.BUTTON)
			Post.Dismiss = savedDismiss
			AssertEq(ok, true, "the refresh does not raise: " .. tostring(err))
			AssertEq(h.performed, 1, "the window refreshed")
			local failure = Find(h.logs, function(entry) return entry.evt == "refresh.posting_cancel" end)
			AssertTrue(failure ~= nil and failure.level == "error", "the canceller's error is logged")
			local stop = Find(h.logs, function(entry) return entry.evt == "refresh.stop_all" end)
			AssertTrue(stop ~= nil, "the stop is logged")
			AssertEq(stop.data.postingCancelled, false, "a failed canceller drops no posting")
		end)
	end)

	Test("R stop: with nothing in flight R still refreshes, and logs a stop that stopped nothing", function()
		WithFakes(function(h)
			Refresh.Bind({
				perform = function() h.performed = h.performed + 1 end,
				stopBuys = function(reason) return Coord.StopAll(reason) end,
			})
			AssertEq(Refresh.RequestRefresh(Source.BUTTON), true, "the refresh runs")
			AssertEq(h.performed, 1, "the window refreshed")
			local stop = Find(h.logs, function(entry) return entry.evt == "refresh.stop_all" end)
			AssertTrue(stop ~= nil, "the stop is logged")
			AssertEq(stop.data.parkedRequest, false, "no parked request was stopped")
			AssertEq(stop.data.postingCancelled, false, "no posting was cancelled")
			AssertEq(stop.data.commodityCancelled, false, "no commodity was cancelled")
		end)
	end)

	Test("R stop: without a bound window R refreshes nothing and stops nothing", function()
		WithFakes(function(h)
			Gate.ParkUser("search", Refusal.THROTTLED, function() return true end, {})
			AssertEq(Refresh.RequestRefresh(Source.BUTTON), false, "no window is bound")
			AssertEq(Gate.HasWaitingUser(), true, "the parked request is left alone")
			AssertEq(Find(h.logs, function(entry) return entry.evt == "refresh.stop_all" end), nil, "nothing is logged as stopped")
		end)
	end)

	Test("R stop: the window's R button and hotkey stop the purchases through the binding, and the posting modal closes on the event", function()
		local frame = ReadFile("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find("stopBuys = function(reason)", 1, true) ~= nil, "the AH window binds its purchase stop")
		AssertTrue(frame:find("return Purchase.StopAll(reason)", 1, true) ~= nil, "and the stop goes through the purchase door")
		local purchase = ReadFile("Agio_AH/Modules/Buy/Purchase.lua")
		AssertTrue(purchase:find("Coordinator().StopAll(reason)", 1, true) ~= nil, "and the door hands it to the buy coordinator")
		local buyView = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(buyView:find("Refresh.RequestRefresh(Agio.Enums.RefreshSource.BUTTON)", 1, true) ~= nil,
			"the Actualizar ofertas button above the offers still refreshes through RequestRefresh")
		AssertEq(frame:find("Refresh.RequestRefresh(RefreshSource.BUTTON)", 1, true), nil,
			"the title bar has no R button any more")
		AssertTrue(frame:find("Refresh.RequestRefresh(RefreshSource.HOTKEY)", 1, true) ~= nil, "the hotkey still refreshes through RequestRefresh")

		local refresh = ReadFile("Agio/Adapters/AH/AuctionRefreshService.lua")
		AssertTrue(refresh:find("StopInFlight(source or Source.BUTTON)", 1, true) ~= nil, "RequestRefresh stops everything before it refreshes")

		local sell = ReadFile("Agio_AH/UI/SellView.lua")
		AssertTrue(sell:find('Agio.Events.On("AH_POST_CANCELLED"', 1, true) ~= nil, "the sell view closes its posting modal on AH_POST_CANCELLED")

		local buy = ReadFile("Agio_AH/Modules/Services/AuctionBuyService.lua")
		AssertTrue(buy:find("Gate.StopAll(Refusal.AH_CLOSED)", 1, true) ~= nil, "the end of the session uses the same gate reset")
	end)

	Test("R stop: Gate.StopAll keeps the busy flag of a sent, unanswered purchase and still drops the waiting searches", function()
		WithFakes(function(h)
			h.ready = false
			ParkSearch(h)
			Gate.SetBusy(true, "bid")
			AssertEq(Gate.IsBusy(), true, "a bid is sent and unanswered")

			local stopped = Gate.StopAll(Refusal.CANCELLED)
			AssertEq(stopped.parked, true, "the parked search is reported as stopped")
			AssertEq(stopped.busy, false, "the busy flag of the sent purchase is not reported as released")
			AssertEq(stopped.kept, true, "the sent purchase is reported as kept")
			AssertEq(Gate.IsBusy(), true, "the busy flag stays up: the purchase's answer settles it")
			AssertEq(Gate.GetBusyKind(), "bid", "still the bid")
			AssertEq(#h.drops, 1, "the parked search gets its onDrop")
			AssertEq(h.drops[1], Refusal.CANCELLED, "with the stop's reason")
			AssertEq(Gate.HasWaitingUser(), false, "nothing waits any more")
		end)
	end)
end
