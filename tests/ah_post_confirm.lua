-- Offline tests for the posting cap (the client's live count), the whole-silver commodity price, and the confirmation of a
-- posting the client holds for the player (needsConfirmation): PostFromBag, Confirm, Dismiss and the events of
-- the posting (AUCTION_HOUSE_POST_WARNING, AUCTION_HOUSE_POST_ERROR, AUCTION_HOUSE_CLOSED). Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_post_confirm.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	-- Runs fn(h) with the posting modules loaded again on their own listeners (the events are captured here and nothing
	-- reaches the client). `opts`: available (units the client allows, nil = the function is missing), commodity (bool),
	-- needs (the client holds the posting for confirmation), fail (the posting call errors), stack (the bag slot's count).
	local function WithPosting(opts, fn)
		local h = { calls = {}, refusals = {}, timers = {}, hidden = {}, recorded = {}, logs = {}, handlers = {} }
		local saved = {
			ah = _G.C_AuctionHouse, loc = _G.ItemLocation, cont = _G.C_Container, enum = _G.Enum,
			timer = _G.C_Timer, hide = _G.StaticPopup_Hide, log = Agio.Log, refusal = Agio.Kit.ShowRefusal,
			register = Agio.Events.RegisterWoWEvent, on = Agio.Events.On, post = Agio.AH.Post, ledger = Agio.AH.PostLedger,
			accounting = Agio.Accounting, recordPost = Agio.Accounting and Agio.Accounting.RecordPost,
		}
		local function Record(name, t)
			h.calls[#h.calls + 1] = t
			t.fn = name
			return t
		end
		local function Fail(name)
			if opts.fail then
				error(name .. " failed in the client")
			end
		end

		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerItemInfo = function() return { itemID = 2589, itemName = "Linen Cloth", stackCount = opts.stack or 1500 } end,
		}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return opts.throttled ~= true end,
			GetItemCommodityStatus = function() return opts.commodity == false and 0 or 1 end,
			PostCommodity = function(loc, dur, qty, price)
				Record("PostCommodity", { loc = loc, dur = dur, qty = qty, price = price })
				Fail("PostCommodity")
				return opts.needs == true
			end,
			PostItem = function(loc, dur, qty, bid, buyout)
				Record("PostItem", { loc = loc, dur = dur, qty = qty, bid = bid, buyout = buyout })
				Fail("PostItem")
				return opts.needs == true
			end,
			ConfirmPostCommodity = function(loc, dur, qty, price)
				Record("ConfirmPostCommodity", { loc = loc, dur = dur, qty = qty, price = price })
			end,
			ConfirmPostItem = function(loc, dur, qty, bid, buyout)
				Record("ConfirmPostItem", { loc = loc, dur = dur, qty = qty, bid = bid, buyout = buyout })
			end,
		}
		if opts.available ~= nil then
			_G.C_AuctionHouse.GetAvailablePostCount = function() return opts.available end
		end
		if opts.supportsCopper ~= nil then
			_G.C_AuctionHouse.SupportsCopperValues = function() return opts.supportsCopper end
		end
		_G.C_Timer = { After = function(sec, fn) h.timers[#h.timers + 1] = { sec = sec, fn = fn } end }
		_G.StaticPopup_Hide = function(which) h.hidden[#h.hidden + 1] = which end
		Agio.Log = function(level, _, evt, _, data)
			h.logs[#h.logs + 1] = { level = level, evt = evt, data = data }
		end
		Agio.Kit.ShowRefusal = function(key) h.refusals[#h.refusals + 1] = key end
		Agio.Accounting = Agio.Accounting or {}
		Agio.Accounting.RecordPost = function(_, _, qty, price) h.recorded[#h.recorded + 1] = { qty = qty, unitPrice = price } end

		Agio.Events.RegisterWoWEvent = function(name, listener)
			h.handlers[name] = h.handlers[name] or {}
			h.handlers[name][#h.handlers[name] + 1] = listener
		end
		Agio.Events.On = function(name, listener)
			local key = "on:" .. name
			h.handlers[key] = h.handlers[key] or {}
			h.handlers[key][#h.handlers[key] + 1] = listener
		end
		local loadOk, loadErr = pcall(function()
			assert(loadfile("Agio_AH/Modules/Services/AuctionPostLedger.lua"))()
			assert(loadfile("Agio_AH/Modules/Services/AuctionPostService.lua"))()
		end)
		Agio.Events.RegisterWoWEvent, Agio.Events.On = saved.register, saved.on
		h.Post = Agio.AH.Post
		h.Ledger = Agio.AH.PostLedger
		Agio.AH.Post, Agio.AH.PostLedger = saved.post, saved.ledger

		-- Delivers a WoW event to the listeners captured while loading (the event name first, as the client does).
		function h.fire(name, ...)
			local list = h.handlers[name] or {}
			for i = 1, #list do
				list[i](name, ...)
			end
			list = h.handlers["on:" .. name] or {}
			for i = 1, #list do
				list[i](...)
			end
		end

		-- Runs the captured timers (the safety timeouts and the next-frame hides), as the client does after their delay.
		function h.runTimers()
			local list = h.timers
			h.timers = {}
			for i = 1, #list do
				list[i].fn()
			end
		end

		local ok, err = pcall(function()
			if not loadOk then
				error(loadErr, 0)
			end
			fn(h)
		end)

		_G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum = saved.ah, saved.loc, saved.cont, saved.enum
		_G.C_Timer, _G.StaticPopup_Hide = saved.timer, saved.hide
		Agio.Log, Agio.Kit.ShowRefusal = saved.log, saved.refusal
		if saved.accounting then
			saved.accounting.RecordPost = saved.recordPost
		end
		Agio.Accounting = saved.accounting
		Agio.Events.RegisterWoWEvent, Agio.Events.On = saved.register, saved.on
		Agio.AH.Gate.SetStateForTests(nil, false)
		if not ok then
			error(err, 0)
		end
	end

	Test("Posting cap: a commodity of 1000 with 1200 available goes out as one PostCommodity of 1000 units", function()
		WithPosting({ available = 1200, commodity = true }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 1000, 500), true, "the posting goes out")
			AssertEq(#h.calls, 1, "one client call")
			AssertEq(h.calls[1].fn, "PostCommodity", "the commodity route")
			AssertEq(h.calls[1].qty, 1000, "1000 units in one message, never split")
			AssertEq(h.calls[1].price, 500, "a whole-silver price is untouched")
		end)
	end)

	Test("Posting cap: a quantity above the client's live count is clamped to it, and logged", function()
		WithPosting({ available = 1200, commodity = true }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 1500, 500), true, "the posting goes out")
			AssertEq(h.calls[1].qty, 1200, "clamped to the 1200 the client allows")
			local clamp
			for i = 1, #h.logs do
				if h.logs[i].evt == "post.qty.clamped" then clamp = h.logs[i] end
			end
			AssertTrue(clamp ~= nil, "the clamp is logged")
			AssertEq(clamp.data.requested, 1500, "the request is logged")
			AssertEq(clamp.data.applied, 1200, "the applied units are logged")
			AssertEq(clamp.data.capSource, "client", "the live count is the source")
		end)
	end)

	Test("Posting price: without copper values the commodity price is whole silver (1514 posts 1600), with them it is posted as typed", function()
		WithPosting({ available = 1200, commodity = true, supportsCopper = false }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 10, 1514), true, "the commodity goes out")
			AssertEq(h.calls[1].price, 1600, "the client says no copper: rounded up to 1600")
		end)
		WithPosting({ available = 1200, commodity = true, supportsCopper = true }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 10, 1514), true, "the commodity goes out")
			AssertEq(h.calls[1].price, 1514, "the client takes copper: the price is untouched")
		end)
		WithPosting({ available = 1200, commodity = true }, function(h)
			AssertEq(Agio.AH.Api.SupportsCopperValues(), false, "a missing SupportsCopperValues counts as no copper")
			AssertEq(h.Post.PostFromBag(0, 1, 8, 10, 1514), true, "the commodity goes out")
			AssertEq(h.calls[1].price, 1600, "missing: rounded up to 1600")
		end)
	end)

	Test("Posting refusal: a throttled message system refuses the posting before any client call (as Blizzard's CanPostItem)", function()
		WithPosting({ available = 1200, commodity = true, throttled = true }, function(h)
			local ok, reason = h.Post.PostFromBag(0, 1, 8, 10, 1514)
			AssertEq(ok, false, "refused")
			AssertEq(reason, Agio.Enums.PurchaseRefusal.THROTTLED, "the throttle is the reason")
			AssertEq(#h.calls, 0, "no client call")
			AssertEq(h.Post.GetPending(), nil, "nothing pending")
		end)
	end)

	Test("Posting price: a commodity unit price is rounded up to whole silver without copper (1514 posts 1600); items keep their buyout", function()
		WithPosting({ available = 1200, commodity = true }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 10, 1514), true, "the commodity goes out")
			AssertEq(h.calls[1].price, 1600, "1514 copper is posted as 1600")
			AssertEq(h.Post.RoundCommodityPrice(1500), 1500, "an exact silver price is kept")
			AssertEq(h.Post.RoundCommodityPrice(50), 100, "a price under a silver is posted as one silver")
			local rounded
			for i = 1, #h.logs do
				if h.logs[i].evt == "post.price.rounded" then rounded = h.logs[i] end
			end
			AssertTrue(rounded ~= nil, "the rounding is logged")
			AssertEq(rounded.data.requested, 1514, "the requested price is logged")
			AssertEq(rounded.data.applied, 1600, "the applied price is logged")
		end)
		WithPosting({ available = 20, commodity = false, stack = 20 }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 10, 1514), true, "the item goes out")
			AssertEq(h.calls[1].fn, "PostItem", "the item route")
			AssertEq(h.calls[1].buyout, 1514, "an item keeps its buyout exactly")
		end)
	end)

	Test("Confirmation: a posting the client holds is not recorded, leaves the gate free and waits for the player", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			local ok, why = h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			AssertEq(ok, false, "nothing is posted yet")
			AssertEq(why, h.Post.NEEDS_CONFIRMATION, "the caller is told a confirmation is needed")
			local p = h.Post.GetPending()
			AssertTrue(p ~= nil, "the posting is kept")
			AssertEq(p.qty, 1000, "its units")
			AssertEq(p.unitPrice, 1600, "its rounded price")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "a waiting confirmation does not hold the gate")
			-- No timer of the posting: the clock neither releases the gate nor drops the posting.
			h.runTimers()
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate stays free after the timers")
			AssertEq(h.Post.GetPending() ~= nil, true, "the timers keep the posting")
			AssertEq(#h.recorded, 0, "nothing recorded before the confirmation")
			h.fire("AUCTION_HOUSE_AUCTION_CREATED")
			AssertEq(#h.recorded, 0, "a server answer for nothing sent records nothing")
		end)
	end)

	Test("Confirmation: while a posting waits, buy and search are allowed by the gate", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			local prevOpen = Agio.AH.Gate.IsAHOpen()
			Agio.AH.Gate.SetAHOpen(true)
			local ok, why = h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			AssertEq(ok, false, "the posting waits for the player")
			AssertEq(why, h.Post.NEEDS_CONFIRMATION, "it is the confirmation that waits")
			local searchOk = Agio.AH.Gate.CanSend("search")
			AssertEq(searchOk, true, "a search goes on while the posting waits")
			local buyOk = Agio.AH.Gate.CanSend("commodity")
			AssertEq(buyOk, true, "a purchase start goes on while the posting waits")
			AssertEq(h.Post.GetPending() ~= nil, true, "the posting is still waiting")
			Agio.AH.Gate.SetAHOpen(prevOpen)
		end)
	end)

	Test("Confirmation: a second posting while one waits cancels the first (state and modal event) and proceeds", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			local emitted = {}
			Agio.Events.On("AH_POST_CANCELLED", function(reason) emitted[#emitted + 1] = reason end)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			AssertEq(h.Post.GetPending().qty, 1000, "the first posting waits")

			local again, reason = h.Post.PostFromBag(0, 1, 8, 5, 1600)
			AssertEq(again, false, "the second posting is held for its own confirmation")
			AssertEq(reason, h.Post.NEEDS_CONFIRMATION, "the second posting is the one that waits")
			AssertEq(h.Post.GetPending().qty, 5, "only the second posting waits now")
			AssertEq(#emitted >= 1, true, "the first posting's modal is closed")
			AssertEq(emitted[#emitted], "replaced", "its close says it was replaced")
			AssertEq(#h.recorded, 0, "the cancelled posting is never recorded")
			local dropped = nil
			for i = 1, #h.logs do
				if h.logs[i].evt == "post.cancelled" then
					dropped = h.logs[i]
				end
			end
			AssertTrue(dropped ~= nil, "the cancellation is logged")
			AssertEq(dropped.data.reason, "replaced", "with its reason")
			AssertEq(dropped.data.qty, 1000, "and the units of the cancelled posting")
			local confirmed, sent = h.Post.Confirm()
			AssertEq(confirmed, true, "the second posting confirms")
			AssertEq(sent, nil, "no reason")
			AssertEq(h.calls[#h.calls].fn, "ConfirmPostCommodity", "the confirm call of the commodity")
			AssertEq(h.calls[#h.calls].qty, 5, "it carries the second posting's units")
		end)
	end)

	Test("Confirmation: the confirmation goes through the normal gate, refused while busy or throttled, and keeps waiting", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			local callsBefore = #h.calls

			Agio.AH.Gate.SetStateForTests(nil, true)
			local busyOk, busyWhy = h.Post.Confirm()
			AssertEq(busyOk, false, "a purchase in flight refuses the confirmation")
			AssertEq(busyWhy, Agio.Enums.PurchaseRefusal.BUSY, "the reason is busy")
			AssertEq(h.Post.GetPending() ~= nil, true, "the posting keeps waiting")
			AssertEq(#h.calls, callsBefore, "no confirm call was sent")
			Agio.AH.Gate.SetStateForTests(nil, false)

			_G.C_AuctionHouse.IsThrottledMessageSystemReady = function() return false end
			local throttledOk, throttledWhy = h.Post.Confirm()
			AssertEq(throttledOk, false, "a throttled client refuses the confirmation")
			AssertEq(throttledWhy, Agio.Enums.PurchaseRefusal.THROTTLED, "the reason is throttled")
			AssertEq(h.Post.GetPending() ~= nil, true, "the posting still keeps waiting")
			AssertEq(#h.calls, callsBefore, "still no confirm call")
			_G.C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end

			local confirmed = h.Post.Confirm()
			AssertEq(confirmed, true, "once the gate is free the confirmation goes out")
			AssertEq(h.calls[#h.calls].fn, "ConfirmPostCommodity", "with the same confirm call")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "the sent confirmation takes the timed busy flag of a posting")
			AssertEq(h.Post.GetPending(), nil, "nothing waits any more")
		end)
	end)

	Test("Confirmation: an unrelated game error does not drop a posting that waits for the player", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			Agio.Events.Emit("AH_REQUEST_FAILED")
			AssertEq(h.Post.GetPending() ~= nil, true, "the posting keeps waiting for the player")
			AssertEq(h.Post.Confirm(), true, "and its confirmation still goes out")
		end)
	end)

	Test("Post ledger: a posting confirmed after the 5 s busy timeout is still recorded; one held past 20 s is not", function()
		local savedTime = _G.GetTime
		local now = 100
		_G.GetTime = function() return now end
		local ok, err = pcall(function()
			WithPosting({ available = 1200, commodity = true }, function(h)
				h.Post.PostFromBag(0, 1, 8, 1000, 1600)
				now = now + 6
				h.fire("AH_BUSY_TIMEOUT", "post")
				h.fire("AUCTION_HOUSE_AUCTION_CREATED")
				AssertEq(#h.recorded, 1, "a late confirmation (6 s) records the posting")

				h.Post.PostFromBag(0, 1, 8, 500, 1600)
				now = now + 21
				h.fire("AH_BUSY_TIMEOUT", "post")
				h.fire("AUCTION_HOUSE_AUCTION_CREATED")
				AssertEq(#h.recorded, 1, "a held posting older than 20 s is not the one confirmed")
			end)
		end)
		_G.GetTime = savedTime
		if not ok then
			error(err, 0)
		end
	end)

	Test("Confirmation: Confirm sends the same call with the same arguments and records the posting once confirmed", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			local first = h.calls[1]
			local ok, reason = h.Post.Confirm()
			AssertEq(ok, true, "the confirmation goes out")
			AssertEq(reason, nil, "no reason")
			local confirm = h.calls[#h.calls]
			AssertEq(confirm.fn, "ConfirmPostCommodity", "the confirm call of the commodity")
			AssertEq(rawequal(confirm.loc, first.loc), true, "the same item location")
			AssertEq(confirm.dur, first.dur, "the same duration index")
			AssertEq(confirm.qty, 1000, "the same units")
			AssertEq(confirm.price, 1600, "the same rounded price")
			AssertEq(h.Post.GetPending(), nil, "no posting waits any more")
			AssertEq(#h.recorded, 0, "not recorded until the server confirms it")
			h.fire("AUCTION_HOUSE_AUCTION_CREATED")
			AssertEq(#h.recorded, 1, "recorded once the server confirms the posting")
			AssertEq(h.recorded[1].qty, 1000, "with its units")
			AssertEq(h.recorded[1].unitPrice, 1600, "and its price")
			AssertEq(h.Post.Confirm(), false, "a second confirmation finds nothing")
		end)
	end)

	Test("Confirmation: an item posting is confirmed with ConfirmPostItem (bid nil, the same buyout)", function()
		WithPosting({ available = 20, commodity = false, stack = 20, needs = true }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 10, 900), false, "held for confirmation")
			AssertEq(h.Post.Confirm(), true, "confirmed")
			local confirm = h.calls[#h.calls]
			AssertEq(confirm.fn, "ConfirmPostItem", "the item confirm call")
			AssertEq(confirm.bid, nil, "no bid")
			AssertEq(confirm.buyout, 900, "the same buyout")
			AssertEq(confirm.qty, 10, "the same units")
		end)
	end)

	Test("Confirmation: Dismiss drops the posting, records nothing and never releases another request's busy flag", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			Agio.AH.Gate.SetStateForTests(nil, true)
			AssertEq(h.Post.Dismiss(), true, "the posting is dropped")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "a purchase's busy flag is not released by dropping the posting")
			Agio.AH.Gate.SetStateForTests(nil, false)
			AssertEq(h.Post.GetPending(), nil, "nothing waits")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is released")
			local ok, reason = h.Post.Confirm()
			AssertEq(ok, false, "nothing to confirm")
			AssertEq(reason, "no_pending", "the reason says so")
			AssertEq(#h.calls, 1, "no confirm call was sent")
			h.fire("AUCTION_HOUSE_AUCTION_CREATED")
			AssertEq(#h.recorded, 0, "nothing recorded")
			AssertEq(h.Post.Dismiss(), false, "cancelling twice is a no-op")
		end)
	end)

	Test("Confirmation: a client call that fails leaves nothing pending and releases the gate", function()
		WithPosting({ available = 1200, commodity = true, fail = true }, function(h)
			local ok, reason = h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			AssertEq(ok, false, "the failed call posts nothing")
			AssertEq(reason, nil, "a failure is not a confirmation request")
			AssertEq(h.Post.GetPending(), nil, "nothing pending")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is released")
		end)
	end)

	Test("Confirmation: AUCTION_HOUSE_POST_ERROR drops the pending posting, releases the gate and shows post_error", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			h.fire("AUCTION_HOUSE_POST_ERROR")
			AssertEq(h.Post.GetPending(), nil, "the pending posting is dropped")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is released")
			AssertEq(h.refusals[#h.refusals], "post_error", "one refusal toast: post_error")
			AssertEq(h.Post.Confirm(), false, "a late confirmation finds nothing")
			AssertEq(#h.calls, 1, "no confirm call was sent")
		end)
	end)

	Test("Confirmation: AUCTION_HOUSE_POST_ERROR of a posting sent without a confirmation releases it too, and records nothing", function()
		WithPosting({ available = 1200, commodity = true }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 1000, 1514), true, "accepted: waits for the server")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "the gate waits for the server answer")
			h.fire("AUCTION_HOUSE_POST_ERROR")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is released")
			AssertEq(h.refusals[#h.refusals], "post_error", "the player is told")
			h.fire("AUCTION_HOUSE_AUCTION_CREATED")
			AssertEq(#h.recorded, 0, "the refused posting is never recorded")
		end)
	end)

	Test("Confirmation: AUCTION_HOUSE_CLOSED drops a waiting confirmation; the popups are hidden now and on the next frame", function()
		WithPosting({ available = 1200, commodity = true, needs = true }, function(h)
			h.Post.PostFromBag(0, 1, 8, 1000, 1514)
			h.fire("AUCTION_HOUSE_CLOSED")
			AssertEq(h.Post.GetPending(), nil, "the session ended: nothing waits")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the gate is released")

			h.fire("AUCTION_HOUSE_POST_WARNING")
			AssertEq(h.hidden[1], "AUCTION_HOUSE_POST_WARNING", "Blizzard's warning popup is hidden")
			AssertEq(h.hidden[2], "AUCTION_HOUSE_POST_ERROR", "and the error popup")
			local before = #h.hidden
			h.runTimers()
			AssertTrue(#h.hidden > before, "and hidden again on the next frame")
		end)
	end)

	Test("Confirmation: the Api passes the client's needsConfirmation through, and a failed call is not a confirmation", function()
		local Api = Agio.AH.Api
		local prevAH = _G.C_AuctionHouse
		local loc = { bag = 0, slot = 1 }
		_G.C_AuctionHouse = { PostCommodity = function() return true end, PostItem = function() return nil end }
		local ok, needs = Api.PostCommodity(loc, 2, 1, 100)
		AssertEq(ok, true, "the call went through")
		AssertEq(needs, true, "the client holds it for confirmation")
		ok, needs = Api.PostItem(loc, 2, 1, 100)
		AssertEq(ok, true, "the item call went through")
		AssertEq(needs, false, "no confirmation needed")
		_G.C_AuctionHouse = { PostCommodity = function() error("boom") end }
		ok, needs = Api.PostCommodity(loc, 2, 1, 100)
		AssertEq(ok, false, "a raised error is a failed call")
		AssertEq(needs, false, "and not a confirmation")
		_G.C_AuctionHouse = prevAH
	end)

	Test("Posting cap: without GetAvailablePostCount the fallback cap applies (500 for a commodity, the slot stack for an item)", function()
		WithPosting({ commodity = true, stack = 1500 }, function(h)
			AssertEq(h.Post.AvailableCap(0, 1), nil, "the live count is not reported")
			AssertEq(h.Post.PostFromBag(0, 1, 8, 1020, 500), true, "the commodity goes out")
			AssertEq(h.calls[1].qty, 500, "the fallback cap of 500 applies")
		end)
		WithPosting({ commodity = false, stack = 20 }, function(h)
			AssertEq(h.Post.PostFromBag(0, 1, 8, 1020, 900), true, "the item goes out")
			AssertEq(h.calls[1].qty, 20, "a PostItem never exceeds its slot")
		end)
	end)

	Test("Posting cap: the Sell planner's maximum is the client's live count of the bag slot, the fallback without it", function()
		local Planner = Agio.MODULES.SellPlanner
		WithPosting({ available = 1200, commodity = true }, function()
			local item = { bag = 0, slot = 1, isCommodity = true, bagQty = 1500 }
			AssertEq(Planner.MaxPostQty(item), 1200, "the live count is the maximum")
			AssertEq(Planner.PostDefaultQty(item), 1200, "Max opens on it")
			AssertEq(Planner.ClampPostQty(item, 1400), 1200, "a typed value above it is clamped to it")
		end)
		WithPosting({ commodity = true }, function()
			local item = { bag = 0, slot = 1, isCommodity = true, bagQty = 1500 }
			AssertEq(Planner.MaxPostQty(item), 500, "without the live count the fallback applies")
			AssertEq(Planner.MaxPostQty(), 500, "and without an item too")
		end)
	end)
end
