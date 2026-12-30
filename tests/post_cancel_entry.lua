-- Offline tests for the one door of posting and cancelling (Agio.AH.Post): Submit (a posting from the bags), Confirm (the
-- Confirmar click, which re-reads the bag slot first), Dismiss (drops the posting the client holds) and Cancel (an owned
-- auction: one click outside Ask Mode, the Ask Mode confirmation first). Loaded by tests/run.lua:
--   assert(loadfile("../tests/post_cancel_entry.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local ITEM_ID = 2589
	local LINK = "|Hitem:2589|h[Linen Cloth]|h"

	-- Runs fn(h) with the posting service loaded on its own listeners. The client is a stub: every posting or cancel call is
	-- recorded in h.calls and nothing reaches the game. opts: needs (the client holds the posting for confirmation), goblin
	-- (Quick: the saved ahGoblinMode), presenter (false leaves the window's modals out), available (units the client allows),
	-- deposit (the copper the client reports for a posting's deposit; unset, the addon's own estimate applies), lang (the saved
	-- uiLanguage: "es" or "en").
	local function WithDoor(opts, fn)
		local h = {
			calls = {}, refusals = {}, logs = {}, prompts = {}, closed = {}, handlers = {}, goblin = opts.goblin == true,
			lang = opts.lang,
			slotInfo = { itemID = ITEM_ID, itemName = "Linen Cloth", stackCount = 1500, hyperlink = LINK },
		}
		local saved = {
			ah = _G.C_AuctionHouse, loc = _G.ItemLocation, cont = _G.C_Container, enum = _G.Enum, timer = _G.C_Timer,
			log = Agio.Log, refusal = Agio.Kit.ShowRefusal, register = Agio.Events.RegisterWoWEvent, on = Agio.Events.On,
			post = Agio.AH.Post, ledger = Agio.AH.PostLedger, config = Agio.Config and Agio.Config.Get,
		}
		local function Call(name, t)
			t.fn = name
			h.calls[#h.calls + 1] = t
		end

		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
			GetContainerItemInfo = function(bag, slot)
				if bag ~= 0 or slot ~= 1 or h.slotInfo == nil then
					return nil
				end
				local i = h.slotInfo
				return { itemID = i.itemID, itemName = i.itemName, stackCount = i.stackCount, hyperlink = i.hyperlink }
			end,
		}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			GetItemCommodityStatus = function() return opts.commodity and 1 or 0 end,
			PostCommodity = function(loc, dur, qty, price)
				Call("PostCommodity", { loc = loc, dur = dur, qty = qty, price = price })
				return opts.needs == true
			end,
			ConfirmPostCommodity = function(loc, dur, qty, price)
				Call("ConfirmPostCommodity", { loc = loc, dur = dur, qty = qty, price = price })
				return true
			end,
			PostItem = function(loc, dur, qty, bid)
				Call("PostItem", { loc = loc, dur = dur, qty = qty, bid = bid })
				return opts.needs == true
			end,
			ConfirmPostItem = function(loc, dur, qty, bid, buyout)
				Call("ConfirmPostItem", { loc = loc, dur = dur, qty = qty, bid = bid, buyout = buyout })
				return true
			end,
			CancelAuction = function(auctionID)
				Call("CancelAuction", { auctionID = auctionID })
				return true
			end,
			CalculateItemDeposit = function()
				return opts.deposit
			end,
		}
		if opts.available ~= nil then
			_G.C_AuctionHouse.GetAvailablePostCount = function() return opts.available end
		end
		_G.C_Timer = { After = function() end }
		Agio.Log = function(level, _, evt, _, data)
			h.logs[#h.logs + 1] = { level = level, evt = evt, data = data }
		end
		Agio.Kit.ShowRefusal = function(key) h.refusals[#h.refusals + 1] = key end
		Agio.Config = Agio.Config or {}
		Agio.Config.Get = function(key)
			if key == "ahGoblinMode" then return h.goblin end
			if key == "uiLanguage" then return h.lang end
			return nil
		end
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
		h.ledger = Agio.AH.PostLedger
		Agio.AH.Post, Agio.AH.PostLedger = saved.post, saved.ledger

		if opts.presenter ~= false then
			h.Post.SetPresenter({
				ConfirmPrompt = function(prompt, onConfirm, onCancel)
					local entry = { prompt = prompt, onConfirm = onConfirm, onCancel = onCancel }
					h.prompts[#h.prompts + 1] = entry
					return { handle = #h.prompts }
				end,
				CloseConfirm = function(handle)
					h.closed[#h.closed + 1] = handle
				end,
			})
		end

		-- Delivers an event to the listeners the service registered while it loaded (the name first, as the client does).
		function h.fire(name, ...)
			local list = h.handlers["on:" .. name] or {}
			for i = 1, #list do
				list[i](...)
			end
		end

		-- Delivers a client event to the listeners registered with RegisterWoWEvent (the event name first, as the client does).
		function h.fireWoW(name, ...)
			local list = h.handlers[name] or {}
			for i = 1, #list do
				list[i](name, ...)
			end
		end

		-- The item key the Sell list uses for the bag item (the bag scan keys its entries the same way).
		function h.key()
			return Agio.AH.Api.KeyString(Agio.AH.Api.MakeItemKey(ITEM_ID))
		end

		local ok, err = pcall(function()
			if not loadOk then
				error(loadErr, 0)
			end
			fn(h)
		end)

		_G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum = saved.ah, saved.loc, saved.cont, saved.enum
		_G.C_Timer = saved.timer
		Agio.Log, Agio.Kit.ShowRefusal = saved.log, saved.refusal
		Agio.Events.RegisterWoWEvent, Agio.Events.On = saved.register, saved.on
		if Agio.Config then
			Agio.Config.Get = saved.config
		end
		h.Post.SetPresenter(nil)
		Agio.AH.Gate.SetStateForTests(nil, false)
		if not ok then
			error(err, 0)
		end
	end

	local function LogsWith(h, level, evt)
		local n = 0
		for i = 1, #h.logs do
			if h.logs[i].level == level and h.logs[i].evt == evt then
				n = n + 1
			end
		end
		return n
	end

	-- Posting through the door ------------------------------------------------------------------------------------------------

	Test("Post door: Submit reads the bag at that moment, clamps the units to the client's cap and sends one PostItem", function()
		WithDoor({}, function(h)
			local ok, reason, applied = h.Post.Submit({ key = h.key(), qty = 900, durationHours = 12, unitPrice = 500 })
			AssertEq(ok, true, "the posting goes out")
			AssertEq(reason, nil, "no refusal")
			AssertEq(applied, 500, "the units are clamped to the fallback cap (no live count)")
			AssertEq(#h.calls, 1, "one client call")
			AssertEq(h.calls[1].fn, "PostItem", "the item route")
			AssertEq(h.calls[1].qty, 500, "the clamped quantity is the one posted")
		end)
	end)

	Test("Post door: Submit refuses an item that is no longer in the bags, with no client call", function()
		WithDoor({}, function(h)
			h.slotInfo = nil
			local ok, reason, applied = h.Post.Submit({ key = h.key(), qty = 10, durationHours = 12, unitPrice = 500 })
			AssertEq(ok, false, "nothing is posted")
			AssertEq(reason, "item_gone", "the item-gone refusal")
			AssertEq(applied, nil, "no units")
			AssertEq(#h.calls, 0, "no client call")
		end)
	end)

	-- Re-verification before the confirm --------------------------------------------------------------------------------------

	Test("Post door: Confirm is refused when the bag slot holds another item: no client call, one toast, a warn log, dropped", function()
		WithDoor({ needs = true }, function(h)
			local ok, why = h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 })
			AssertEq(why, h.Post.NEEDS_CONFIRMATION, "the client holds the posting")
			AssertEq(h.Post.GetPending() ~= nil, true, "the posting waits")
			h.slotInfo = { itemID = 9999, itemName = "Other", stackCount = 1500, hyperlink = "|Hitem:9999|h[Other]|h" }
			h.calls = {}

			local confirmed, reason = h.Post.Confirm()
			AssertEq(confirmed, false, "the confirmation is refused")
			AssertEq(reason, "post_slot_changed", "the slot-changed refusal")
			AssertEq(#h.calls, 0, "no client call: nothing is confirmed")
			AssertEq(#h.refusals, 1, "one toast")
			AssertEq(h.refusals[1], "post_slot_changed", "the slot-changed text")
			AssertEq(LogsWith(h, "warn", "post.slot_changed"), 1, "one structured warn log")
			AssertEq(h.Post.GetPending(), nil, "the held posting is dropped: the player selects the item again")
		end)
	end)

	Test("Post door: Confirm is refused when the bag slot holds fewer units than were posted", function()
		WithDoor({ needs = true }, function(h)
			h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 })
			h.slotInfo.stackCount = 300
			h.calls = {}

			local confirmed, reason = h.Post.Confirm()
			AssertEq(confirmed, false, "the confirmation is refused")
			AssertEq(reason, "post_fewer_units", "the fewer-units refusal")
			AssertEq(#h.calls, 0, "no client call")
			AssertEq(h.refusals[1], "post_fewer_units", "one toast")
			AssertEq(LogsWith(h, "warn", "post.slot_changed"), 1, "one structured warn log")
		end)
	end)

	Test("Post door: Confirm sends the same call with the same arguments when the bag slot still matches", function()
		WithDoor({ needs = true }, function(h)
			h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 })
			h.calls = {}

			local confirmed = h.Post.Confirm()
			AssertEq(confirmed, true, "the confirmation goes out")
			AssertEq(#h.calls, 1, "one client call")
			AssertEq(h.calls[1].fn, "ConfirmPostItem", "the confirm route of an item")
			AssertEq(h.calls[1].qty, 400, "the posted quantity")
			AssertEq(h.calls[1].buyout, 500, "the posted price (the item's buyout argument)")
			AssertEq(#h.refusals, 0, "no toast")
			AssertEq(h.Post.GetPending(), nil, "nothing waits any more")
		end)
	end)

	Test("Post door: a commodity is re-verified against the client's count, not only the slot's stack", function()
		WithDoor({ needs = true, commodity = true, available = 900 }, function(h)
			local _, why, applied = h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 })
			AssertEq(why, h.Post.NEEDS_CONFIRMATION, "the client holds the commodity posting")
			AssertEq(applied, 400, "400 units")
			h.slotInfo.stackCount = 100
			h.calls = {}
			AssertEq(select(1, h.Post.Confirm()), true, "the client still allows 900 units: the confirmation goes out")
			AssertEq(h.calls[1].fn, "ConfirmPostCommodity", "the commodity confirm route")
			AssertEq(#h.refusals, 0, "no toast")
		end)
	end)

	Test("Post door: Dismiss drops the posting the client holds, sends nothing, and a second Dismiss finds nothing", function()
		WithDoor({ needs = true }, function(h)
			h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 })
			AssertEq(h.Post.Dismiss(), true, "the posting is dropped")
			AssertEq(h.Post.GetPending(), nil, "nothing waits")
			AssertEq(h.Post.Dismiss(), false, "a second dismiss is a no-op")
			AssertEq(#h.calls, 1, "only the posting call itself, never a confirm")
		end)
	end)

	-- Cancelling an owned auction -----------------------------------------------------------------------------------------------

	local AUCTION = { auctionID = 77, itemKey = "i:2589", name = "Linen Cloth", qty = 5, unitPrice = 300 }

	Test("Cancel door: outside Ask Mode the cancellation is sent at once, with no modal", function()
		WithDoor({ goblin = true }, function(h)
			local sent = h.Post.Cancel(AUCTION)
			AssertEq(sent, true, "sent now")
			AssertEq(#h.calls, 1, "one client call")
			AssertEq(h.calls[1].fn, "CancelAuction", "the cancel route")
			AssertEq(h.calls[1].auctionID, 77, "the auction")
			AssertEq(#h.prompts, 0, "no confirmation in Quick")
		end)
	end)

	Test("Cancel door: in Ask Mode the confirmation modal shows the item, and the cancel is sent only from its Confirmar click", function()
		WithDoor({ goblin = false }, function(h)
			local sent = h.Post.Cancel(AUCTION)
			AssertEq(sent, false, "not sent yet")
			AssertEq(#h.calls, 0, "no client call before the player confirms")
			AssertEq(#h.prompts, 1, "one confirmation")
			local prompt = h.prompts[1].prompt
			AssertEq(prompt.title, Agio.Strings.T("ahcancel", "title"), "the cancel title")
			AssertEq(prompt.cancelText, Agio.Strings.T("ahcancel", "cancel_keep"), "the cancel button text")
			AssertTrue(prompt.message:find("Linen Cloth", 1, true) ~= nil, "the message names the item")
			AssertTrue(prompt.message:find("5", 1, true) ~= nil, "the message names the units")

			h.prompts[1].onConfirm()
			AssertEq(#h.calls, 1, "the Confirmar click sends it")
			AssertEq(h.calls[1].fn, "CancelAuction", "the cancel route")
			AssertEq(h.calls[1].auctionID, 77, "the auction")
		end)
	end)

	Test("Cancel door: in Ask Mode dismissing the confirmation sends nothing", function()
		WithDoor({ goblin = false }, function(h)
			h.Post.Cancel(AUCTION)
			h.prompts[1].onCancel("cancelled")
			AssertEq(#h.calls, 0, "nothing is cancelled")
			AssertEq(LogsWith(h, "info", "auction.cancel_dismissed"), 1, "the dismissal is logged")
		end)
	end)

	Test("Cancel door: in Ask Mode without the window's modal nothing is sent", function()
		WithDoor({ goblin = false, presenter = false }, function(h)
			local sent = h.Post.Cancel(AUCTION)
			AssertEq(sent, false, "not sent")
			AssertEq(#h.calls, 0, "no client call")
			AssertEq(LogsWith(h, "error", "auction.cancel_unavailable"), 1, "the missing confirmation is logged as an error")
		end)
	end)

	Test("Cancel door: the Auction House closing closes an open confirmation, and nothing is cancelled", function()
		WithDoor({ goblin = false }, function(h)
			h.Post.Cancel(AUCTION)
			h.fire("AH_CLOSED")
			AssertEq(#h.closed, 1, "the modal is closed")
			AssertEq(#h.calls, 0, "nothing is cancelled")
		end)
	end)

	Test("Cancel door: R closes an open confirmation through the refresh binding, and nothing is cancelled", function()
		WithDoor({ goblin = false }, function(h)
			h.Post.Cancel(AUCTION)
			local src = io.open("Agio_AH/Modules/Services/AuctionPostService.lua", "r")
			AssertTrue(src ~= nil, "the service source is readable")
			local text = src:read("*a")
			src:close()
			AssertTrue(text:find('CloseCancelConfirm("refresh")', 1, true) ~= nil, "the refresh binding closes the confirmation")
			h.Post.CloseCancelConfirm("refresh")
			AssertEq(#h.closed, 1, "the modal is closed")
			AssertEq(#h.calls, 0, "nothing is cancelled")
		end)
	end)

	Test("Cancel door: changing the purchase mode closes an open confirmation, and nothing is cancelled", function()
		WithDoor({ goblin = false }, function(h)
			h.Post.Cancel(AUCTION)
			h.goblin = true
			h.fire("CONFIG_CHANGED", "ahGoblinMode")
			AssertEq(#h.closed, 1, "the modal is closed")
			AssertEq(#h.calls, 0, "nothing is cancelled")
		end)
	end)

	-- The deposit a cancellation loses, shown only when Agio knows it ----------------------------------------------------------

	local POSTED = { auctionID = 77, itemKey = "i:2589", name = "Linen Cloth", qty = 400, unitPrice = 500 }
	local DEPOSIT = 4321 -- 43s 21c, the deposit the client reports for the posting

	-- Posts 400 units through the door and confirms the posting with its auction id, as the server does.
	local function PostConfirmed(h, auctionID)
		local ok = h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 })
		AssertEq(ok, true, "the posting goes out")
		h.fireWoW("AUCTION_HOUSE_AUCTION_CREATED", auctionID)
	end

	local function AskedMessage(h)
		return h.prompts[#h.prompts].prompt.message
	end

	local function LastLogData(h, evt)
		local data = nil
		for i = 1, #h.logs do
			if h.logs[i].evt == evt then
				data = h.logs[i].data
			end
		end
		return data
	end

	Test("Cancel door: the deposit of an auction Agio posted this session is shown in Ask Mode, in Spanish and English", function()
		local cases = {
			{ lang = "es", prefix = "Perderás el depósito: " },
			{ lang = "en", prefix = "You will lose the deposit: " },
		}
		for _, case in ipairs(cases) do
			WithDoor({ goblin = false, deposit = DEPOSIT, lang = case.lang }, function(h)
				PostConfirmed(h, 77)
				AssertEq(h.Post.Cancel(POSTED), false, "not sent yet")
				local line = Agio.Strings.T("ahcancel", "deposit", Agio.Money.Format(DEPOSIT))
				AssertEq(line:sub(1, #case.prefix), case.prefix, "the deposit line in " .. case.lang)
				AssertEq(AskedMessage(h), Agio.Strings.T("ahcancel", "message", "Linen Cloth", "400") .. "\n" .. line,
					"the message keeps the usual text and adds the deposit line (" .. case.lang .. ")")
				AssertEq(LastLogData(h, "auction.cancel_asked").depositKnown, true, "the log says the deposit is known")
			end)
		end
	end)

	Test("Cancel door: an auction Agio did not post this session keeps the message unchanged", function()
		WithDoor({ goblin = false, deposit = DEPOSIT }, function(h)
			h.Post.Cancel(POSTED)
			AssertEq(AskedMessage(h), Agio.Strings.T("ahcancel", "message", "Linen Cloth", "400"), "the message is unchanged")
			AssertEq(LastLogData(h, "auction.cancel_asked").depositKnown, false, "the log says the deposit is unknown")
		end)
	end)

	Test("Cancel door: a deposit the client could not calculate (the placeholder) is never shown", function()
		WithDoor({ goblin = false, deposit = nil }, function(h)
			PostConfirmed(h, 77)
			AssertEq(h.ledger.GetKnownDeposit(77, 400), nil, "the placeholder deposit is not known")
			h.Post.Cancel(POSTED)
			AssertEq(AskedMessage(h), Agio.Strings.T("ahcancel", "message", "Linen Cloth", "400"), "the message is unchanged")
		end)
	end)

	Test("Cancel door: a posting the server has not confirmed gives no deposit", function()
		WithDoor({ goblin = false, deposit = DEPOSIT }, function(h)
			AssertEq(h.Post.Submit({ key = h.key(), qty = 400, durationHours = 12, unitPrice = 500 }), true, "the posting goes out")
			h.Post.Cancel(POSTED)
			AssertEq(AskedMessage(h), Agio.Strings.T("ahcancel", "message", "Linen Cloth", "400"), "the message is unchanged")
			AssertEq(h.ledger.GetKnownDeposit(77, 400), nil, "nothing is known")
		end)
	end)

	Test("Cancel door: a quantity other than the posted one gives no deposit (a partly sold auction is not guessed)", function()
		WithDoor({ goblin = false, deposit = DEPOSIT }, function(h)
			PostConfirmed(h, 77)
			AssertEq(h.ledger.GetKnownDeposit(77, 300), nil, "no deposit for another quantity")
			AssertEq(h.ledger.GetKnownDeposit(77, nil), nil, "no deposit without a quantity")
			AssertEq(h.ledger.GetKnownDeposit(77, 400), DEPOSIT, "the posted quantity gives the deposit")
			h.Post.Cancel({ auctionID = 77, itemKey = "i:2589", name = "Linen Cloth", qty = 300, unitPrice = 500 })
			AssertEq(AskedMessage(h), Agio.Strings.T("ahcancel", "message", "Linen Cloth", "300"), "the message is unchanged")
			AssertEq(LastLogData(h, "auction.cancel_asked").depositKnown, false, "the log says the deposit is unknown")
		end)
	end)

	Test("Cancel door: a confirmed cancellation forgets the deposit of its auction", function()
		WithDoor({ goblin = false, deposit = DEPOSIT }, function(h)
			PostConfirmed(h, 77)
			h.calls = {}
			h.Post.Cancel(POSTED)
			h.prompts[1].onConfirm()
			AssertEq(#h.calls, 1, "the cancellation is sent")
			h.fireWoW("AUCTION_CANCELED", 77)
			AssertEq(h.ledger.GetKnownDeposit(77, 400), nil, "the entry is forgotten")

			h.Post.Cancel(POSTED)
			AssertEq(AskedMessage(h), Agio.Strings.T("ahcancel", "message", "Linen Cloth", "400"), "no deposit line any more")
			AssertEq(LastLogData(h, "auction.cancel_asked").depositKnown, false, "the log says the deposit is unknown")
		end)
	end)

	Test("Cancel door: a cancellation that is not confirmed keeps the deposit known", function()
		WithDoor({ goblin = false, deposit = DEPOSIT }, function(h)
			PostConfirmed(h, 77)
			h.calls = {}
			h.Post.Cancel(POSTED)
			h.prompts[1].onCancel("cancelled")
			AssertEq(#h.calls, 0, "nothing is cancelled")
			AssertEq(h.ledger.GetKnownDeposit(77, 400), DEPOSIT, "the deposit is still known")
		end)
	end)

	Test("i18n: the deposit line of the cancellation has its Spanish and English texts", function()
		local entry = Agio.Strings.Entry("ahcancel", "deposit")
		AssertTrue(entry ~= nil, "the key is registered")
		AssertEq(entry.es, "Perderás el depósito: %s", "the Spanish text (neutral, no voseo)")
		AssertEq(entry.en, "You will lose the deposit: %s", "the English text")
	end)

	Test("Cancel door: AUCTION_CANCELED frees the gate only when a matching cancel request owns the busy lock", function()
		WithDoor({ goblin = true }, function(h)
			-- While another request (bid/post/commodity) holds the busy lock, AUCTION_CANCELED must NOT free it.
			Agio.AH.Gate.SetStateForTests(true, false)
			Agio.AH.Gate.SetBusy(true, "bid")
			h.fireWoW("AUCTION_CANCELED", 77)
			AssertEq(Agio.AH.Gate.IsBusy(), true, "AUCTION_CANCELED does not free a bid busy lock")
			AssertEq(Agio.AH.Gate.GetBusyKind(), "bid", "busy kind stays bid")

			Agio.AH.Gate.SetStateForTests(true, false)
			AssertEq(h.Post.Cancel(AUCTION), true, "cancel 77 sent")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "cancel 77 owns the busy lock")
			AssertEq(Agio.AH.Gate.GetBusyKind(), "cancel", "busy kind is cancel")

			-- A stray AUCTION_CANCELED for another auctionID does not free cancel 77's busy lock.
			h.fireWoW("AUCTION_CANCELED", 88)
			AssertEq(Agio.AH.Gate.IsBusy(), true, "other auctionID keeps the busy lock")

			-- Matching auctionID frees it.
			h.fireWoW("AUCTION_CANCELED", 77)
			AssertEq(Agio.AH.Gate.IsBusy(), false, "matching AUCTION_CANCELED frees the busy lock")
		end)
	end)

	Test("Post door: ADDON_ACTION_BLOCKED during PostCommodity ends at once, frees gate, records nothing and notifies", function()
		WithDoor({ goblin = true, commodity = true }, function(h)
			local origPostCommodity = _G.C_AuctionHouse.PostCommodity
			local failed = 0
			local posted = 0
			local unsubFail = Agio.Events.On("AH_POST_FAILED", function() failed = failed + 1 end)
			local unsubPost = Agio.Events.On(Agio.Contracts.EVENTS.AH_AUCTION_POSTED, function() posted = posted + 1 end)
			_G.C_AuctionHouse.PostCommodity = function()
				h.fireWoW("ADDON_ACTION_BLOCKED", "Agio_AH", "PostCommodity()")
				return true, false
			end
			Agio.AH.Gate.SetStateForTests(true, false)
			local ok, reason = h.Post.Submit({ key = h.key(), qty = 5, durationHours = 24, unitPrice = 500 })
			_G.C_AuctionHouse.PostCommodity = origPostCommodity
			if unsubFail then unsubFail() end
			if unsubPost then unsubPost() end
			AssertEq(ok, false, "blocked PostCommodity returns false")
			AssertEq(reason, Agio.Enums.PostRefusal.POST_BLOCKED, "reason is post_blocked")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "gate is freed at once")
			AssertEq(failed, 1, "AH_POST_FAILED emitted")
			-- A late AUCTION_HOUSE_AUCTION_CREATED must record nothing.
			h.fireWoW("AUCTION_HOUSE_AUCTION_CREATED", 901)
			AssertEq(posted, 0, "blocked posting is not recorded")
		end)
	end)

	Test("Post door: ADDON_ACTION_BLOCKED during PostItem ends at once, frees gate, records nothing and notifies", function()
		WithDoor({ goblin = true, commodity = false }, function(h)
			local origPostItem = _G.C_AuctionHouse.PostItem
			local failed = 0
			local posted = 0
			local unsubFail = Agio.Events.On("AH_POST_FAILED", function() failed = failed + 1 end)
			local unsubPost = Agio.Events.On(Agio.Contracts.EVENTS.AH_AUCTION_POSTED, function() posted = posted + 1 end)
			_G.C_AuctionHouse.PostItem = function()
				h.fireWoW("ADDON_ACTION_BLOCKED", "Agio", "PostItem()")
				return true, false
			end
			Agio.AH.Gate.SetStateForTests(true, false)
			local ok, reason = h.Post.Submit({ key = h.key(), qty = 1, durationHours = 24, unitPrice = 500 })
			_G.C_AuctionHouse.PostItem = origPostItem
			if unsubFail then unsubFail() end
			if unsubPost then unsubPost() end
			AssertEq(ok, false, "blocked PostItem returns false")
			AssertEq(reason, Agio.Enums.PostRefusal.POST_BLOCKED, "reason is post_blocked")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "gate is freed at once")
			AssertEq(failed, 1, "AH_POST_FAILED emitted")
			h.fireWoW("AUCTION_HOUSE_AUCTION_CREATED", 902)
			AssertEq(posted, 0, "blocked posting is not recorded")
		end)
	end)

	Test("Cancel door: ADDON_ACTION_BLOCKED during CancelAuction ends at once, frees gate, records nothing and ignores foreign addons", function()
		WithDoor({ goblin = true }, function(h)
			local origCancel = _G.C_AuctionHouse.CancelAuction
			local cancelled = 0
			local unsubCancel = Agio.Events.On(Agio.Contracts.EVENTS.AH_AUCTION_CANCELLED, function() cancelled = cancelled + 1 end)
			local toasts = {}
			local origShow = Agio.Kit.ShowRefusal
			Agio.Kit.ShowRefusal = function(key) toasts[#toasts + 1] = key end

			-- Foreign addon or forbidden does not cancel a waiting CancelAuction.
			_G.C_AuctionHouse.CancelAuction = function()
				h.fireWoW("ADDON_ACTION_BLOCKED", "OtherAddon", "CancelAuction()")
				h.fireWoW("ADDON_ACTION_FORBIDDEN", "Agio_AH", "CancelAuction()")
				return true
			end
			Agio.AH.Gate.SetStateForTests(true, false)
			local sentOk = h.Post.Cancel(AUCTION)
			AssertEq(sentOk, true, "foreign/forbidden event does not abort cancel")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "gate stays busy for the cancel")
			AssertEq(#toasts, 0, "no blocked toast for foreign/forbidden")

			-- Own addon ADDON_ACTION_BLOCKED ends the cancel at once.
			Agio.AH.Gate.SetStateForTests(true, false)
			_G.C_AuctionHouse.CancelAuction = function()
				h.fireWoW("ADDON_ACTION_BLOCKED", "Agio_AH", "CancelAuction()")
				return true
			end
			local blockedOk, reason = h.Post.Cancel(AUCTION)
			_G.C_AuctionHouse.CancelAuction = origCancel
			Agio.Kit.ShowRefusal = origShow
			if unsubCancel then unsubCancel() end
			AssertEq(blockedOk, false, "blocked CancelAuction returns false")
			AssertEq(reason, Agio.Enums.PostRefusal.CANCEL_BLOCKED, "reason is cancel_blocked")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "gate is freed at once")
			AssertEq(toasts[1], "cancel_blocked", "cancel_blocked toast shown")
			-- A late AUCTION_CANCELED must record nothing.
			h.fireWoW("AUCTION_CANCELED", AUCTION.auctionID)
			AssertEq(cancelled, 0, "blocked cancellation is not recorded")
		end)
	end)

	Test("i18n: post_blocked and cancel_blocked texts exist in Spanish and English", function()
		local postEntry = Agio.Strings.Entry("ahnotice", "post_blocked")
		local cancelEntry = Agio.Strings.Entry("ahnotice", "cancel_blocked")
		AssertTrue(postEntry ~= nil and postEntry.es ~= nil and postEntry.en ~= nil, "post_blocked registered in es/en")
		AssertTrue(cancelEntry ~= nil and cancelEntry.es ~= nil and cancelEntry.en ~= nil, "cancel_blocked registered in es/en")
	end)
end
