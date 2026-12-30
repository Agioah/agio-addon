-- Offline tests for the Auction House throttle (QA round 2, 2026-11-26): an R press refused by the client's throttle is
-- parked in the gate's one slot and sent on readiness (its results clear the stale mark); a burst of searches after a
-- posting collapses into ONE search; a search is dropped when the Sell tab is left; the diagnostics of a blocked client
-- action and of a posting. The real Query, Post and Gate code runs against a fake C_AuctionHouse. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_throttle_qa2.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Gate = Agio.AH.Gate
	local Refusal = Agio.Enums.PurchaseRefusal

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		return src
	end

	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(_, k)
				-- Only WoW widget methods (capitalised) exist; plain fields such as _label stay nil.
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
				if k == "GetNumber" then return function(self) return tonumber(self._text) or 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				return function() end
			end,
		})
	end

	local function Ore(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id },
			offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
		}
	end

	local function Logs(env, evt)
		local out = {}
		for i = 1, #env.logs do
			if env.logs[i].evt == evt then
				out[#out + 1] = env.logs[i]
			end
		end
		return out
	end

	local function LastLog(env, evt)
		local list = Logs(env, evt)
		return list[#list]
	end

	-- The Sell tab built on the fake client. Its Publicar button is found by its label, like a player's click.
	local function OpenSell(env)
		local v = { edits = {} }
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			if kind == "EditBox" then
				v.edits[#v.edits + 1] = w
			end
			return w
		end
		local buttons = {}
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = env.createButton(parent, opts, ...)
			if type(b) == "table" then
				b._testLabel = type(opts) == "table" and opts.text or opts
				buttons[#buttons + 1] = b
			end
			return b
		end
		local ok, root = pcall(Agio.UI.SellView.Create, NewWidget("Frame"), NewWidget("Frame"), function() end)
		AssertTrue(ok, "the Sell view builds on the fake client: " .. tostring(root))
		v.root = root
		root:SetShown(true) -- the Sell tab is on screen
		local postLabel = Agio.Strings.T("ah", "sell_post")
		for i = 1, #buttons do
			if buttons[i]._testLabel == postLabel then
				v.postBtn = buttons[i]
			end
		end
		AssertTrue(v.postBtn ~= nil, "the Sell tab has its Publicar button")
		v.Show = function(items)
			env.bags = items
			root:Refresh()
			-- The listing the first show sends (the auto-selected row) is loaded before the test starts.
			env.wire = {}
		end
		v.Publicar = function()
			v.postBtn:GetScript("OnClick")()
		end
		return v
	end

	-- Runs fn(env) with the fake client, the bags, the toasts and the log captured. Everything is restored afterwards.
	local function WithAH(fn)
		local saved = {
			ahApi = _G.C_AuctionHouse, itemLocation = _G.ItemLocation, getTime = _G.GetTime, createFrame = _G.CreateFrame,
			inCombat = _G.InCombatLockdown, log = Agio.Log, register = Agio.Events.RegisterWoWEvent, notify = Agio.Kit.Notify,
			scan = Agio.AH.Post.ScanSellableBags, find = Agio.AH.Post.FindSellableBag, post = Agio.AH.Post.PostFromBag,
			deposit = Agio.AH.Post.CalculateDeposit, offers = Agio.AH.Query.GetSearchOffers,
			answer = Agio.AH.Query.RecordSearchAbsent, vendor = Agio.PriceEngine.VendorVsAuction,
			createButton = Agio.Theme.Button.Create, bagInfo = Agio.AH.Api.GetContainerItemInfo,
			location = Agio.AH.Api.ItemLocationFromBagSlot,
		}
		local env = {
			bags = {}, handlers = {}, logs = {}, toasts = {}, wire = {}, posts = {}, ready = true, clock = 100,
			createButton = saved.createButton,
		}
		_G.C_AuctionHouse = {
			-- The client's send: the item searched is recorded. Readiness is the throttle flag of the fake client.
			SendSearchQuery = function(key)
				env.wire[#env.wire + 1] = key
				return true
			end,
			IsThrottledMessageSystemReady = function() return env.ready end,
			PostItem = function() return false end, -- accepted: no confirmation needed
		}
		_G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
		_G.GetTime = function() return env.clock end
		_G.InCombatLockdown = function() return env.combat == true end
		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data or {} }
		end
		Agio.Events.RegisterWoWEvent = function(name, handler) env.handlers[name] = handler end
		Agio.Kit.Notify = function(message, kind)
			env.toasts[#env.toasts + 1] = { message = message, kind = kind }
		end
		Agio.AH.Api.GetContainerItemInfo = function() return { itemID = 201, itemName = "Ore", stackCount = 37 } end
		Agio.AH.Api.ItemLocationFromBagSlot = function(bag, slot) return { bag = bag, slot = slot } end
		Agio.AH.Post.ScanSellableBags = function() return env.bags end
		Agio.AH.Post.FindSellableBag = function(key)
			for i = 1, #env.bags do
				if env.bags[i].key == key then
					return env.bags[i]
				end
			end
			return nil
		end
		-- The posting itself is faked for the Sell tests (env.realPost = false); the real one runs when env.realPost is set.
		Agio.AH.Post.PostFromBag = function(bag, slot, duration, qty, unit, context)
			if env.realPost then
				return saved.post(bag, slot, duration, qty, unit, context)
			end
			env.posts[#env.posts + 1] = { context = context, qty = qty }
			return true
		end
		Agio.AH.Post.CalculateDeposit = function() return 0 end
		Agio.AH.Query.GetSearchOffers = function() return {}, false end
		Agio.AH.Query.RecordSearchAbsent = function() end
		Agio.PriceEngine.VendorVsAuction = function() return nil end
		Gate.ResetForTests()
		Gate.SetStateForTests(true, false)
		Agio.AH.Buy.ClearListStale("test_reset")

		local ok, err = pcall(fn, env)

		Agio.AH.Buy.ClearListStale("test_reset")
		Gate.ResetForTests()
		Gate.SetStateForTests(false, false)
		_G.C_AuctionHouse, _G.ItemLocation, _G.GetTime, _G.CreateFrame = saved.ahApi, saved.itemLocation, saved.getTime, saved.createFrame
		_G.InCombatLockdown, Agio.Log, Agio.Events.RegisterWoWEvent, Agio.Kit.Notify = saved.inCombat, saved.log, saved.register, saved.notify
		Agio.AH.Post.ScanSellableBags, Agio.AH.Post.FindSellableBag, Agio.AH.Post.PostFromBag = saved.scan, saved.find, saved.post
		Agio.AH.Post.CalculateDeposit, Agio.AH.Query.GetSearchOffers, Agio.AH.Query.RecordSearchAbsent = saved.deposit, saved.offers, saved.answer
		Agio.PriceEngine.VendorVsAuction, Agio.Theme.Button.Create = saved.vendor, saved.createButton
		Agio.AH.Api.GetContainerItemInfo, Agio.AH.Api.ItemLocationFromBagSlot = saved.bagInfo, saved.location
		AssertTrue(ok, tostring(err))
	end

	Test("an R press refused by the throttle is parked, sent once on readiness, and its results clear the stale mark", function()
		WithAH(function(env)
			local v = OpenSell(env)
			v.Show({ Ore(201, 37) })
			Agio.AH.Buy.MarkListStale("price_changed")
			-- The window is on the Sell tab: the mark belongs to it.
			Agio.AH.Buy.SetStaleTab("sell")
			AssertTrue(Agio.AH.Buy.IsListStale(), "the list on screen is out of date")

			env.ready = false
			v.root:QuickRefresh()
			AssertEq(#env.wire, 0, "nothing reaches the client while it is throttled")
			AssertTrue(LastLog(env, "search.r.parked") ~= nil, "the R press is logged as parked")
			AssertTrue(Agio.AH.Buy.IsListStale(), "the mark stays until the results of the item arrive")

			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#env.wire, 1, "the parked R search is sent once, on readiness")
			AssertEq(env.wire[1].itemID, 201, "for the selected item")
			AssertTrue(LastLog(env, "search.r.sent") ~= nil, "the sent R search is logged")

			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			AssertEq(Agio.AH.Buy.IsListStale(), false, "the results of the item clear the stale mark")
			AssertTrue(LastLog(env, "list.fresh") ~= nil, "the clearing is logged")
		end)
	end)

	Test("a burst of searches after a posting collapses into ONE search sent on readiness, with the collapsed count logged", function()
		WithAH(function(env)
			local v = OpenSell(env)
			local first, second = Ore(201, 37), Ore(202, 5)
			v.Show({ first, second })
			AssertEq(v.root:GetSelectedItem().key, "i:201", "the first row is selected")

			env.ready = false
			v.Publicar()
			AssertEq(#env.posts, 1, "the posting was started")
			-- The posting is confirmed: the bags keep only the second item, and the client repeats its confirmation burst.
			env.bags = { second }
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			for _ = 1, 3 do
				env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			end
			local refusedSearches = 0
			for _, l in ipairs(Logs(env, "request.refused")) do
				if l.data.kind == "search" then
					refusedSearches = refusedSearches + 1
				end
			end
			AssertEq(refusedSearches, 1, "one search is refused by the throttle, not one per request")
			AssertEq(#env.wire, 0, "nothing is sent while the client is throttled")

			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#env.wire, 1, "one search is sent on readiness")
			AssertEq(env.wire[1].itemID, 202, "for the item selected after the posting (latest wins)")
			local collapsed = LastLog(env, "search.collapsed")
			AssertTrue(collapsed ~= nil, "the collapse is logged")
			AssertEq(collapsed.data.collapsed, 3, "the three repeated requests were folded into the parked one")
			AssertEq(collapsed.data.count, 4, "four requests in total became one search")
		end)
	end)

	Test("a parked search is dropped when the Sell tab is left: nothing is sent later", function()
		WithAH(function(env)
			local v = OpenSell(env)
			v.Show({ Ore(201, 37) })
			env.ready = false
			v.root:QuickRefresh()
			AssertEq(v.root:CancelParkedQuery("tab_changed"), true, "the parked search is cancelled")
			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#env.wire, 0, "nothing is sent after the tab was left")
			local dropped = LastLog(env, "search.dropped")
			AssertTrue(dropped ~= nil, "the drop is logged")
			AssertEq(dropped.data.cancelled, true, "as a dismissal")
			AssertEq(v.root:CancelParkedQuery("tab_changed"), false, "a second cancel finds nothing")
		end)
	end)

	Test("the gate remembers the last request it let through, with its age", function()
		WithAH(function(env)
			local kind, age = Gate.LastCall()
			AssertEq(kind, nil, "nothing was sent yet")
			AssertEq(age, nil, "no age either")
			env.clock = 100
			AssertTrue((Gate.CanSend("post")), "a posting may pass the gate")
			env.clock = 102.5
			kind, age = Gate.LastCall()
			AssertEq(kind, "post", "the kind of the last request")
			AssertEq(age, 2.5, "its age in seconds")
		end)
	end)

	Test("a blocked client action logs whether the player was in combat and the last request the gate let through", function()
		WithAH(function(env)
			Gate.CanSend("post")
			env.combat = true
			env.clock = 101
			Agio.AH.Buy.OnAddonActionBlocked("blocked", "Agio", "fn()")
			local l = LastLog(env, "addon.action.blocked")
			AssertTrue(l ~= nil, "the blocked action is logged")
			AssertEq(l.level, "warn", "as a warning")
			AssertEq(l.data.inCombat, true, "in combat at the block")
			AssertEq(l.data.lastCallKind, "post", "the last request the gate let through")
			AssertEq(l.data.lastCallAgeSec, 1, "sent one second before")
		end)
	end)

	Test("a posting logs its context: the click it came from, its age, the combat state and the throttle state", function()
		WithAH(function(env)
			env.realPost = true
			env.clock = 200
			env.combat = false
			AssertTrue(Agio.AH.Post.PostFromBag(0, 1, 8, 1, 5000, { trigger = "click", clickAt = 199.5 }), "the posting is sent")
			local c = LastLog(env, "post.context")
			AssertTrue(c ~= nil, "the context is logged")
			AssertEq(c.level, "info", "at info")
			AssertEq(c.data.trigger, "click", "started by a click")
			AssertEq(c.data.sinceClick, 0.5, "half a second after the click")
			AssertEq(c.data.inCombat, false, "not in combat")
			AssertEq(c.data.throttled, false, "not throttled when it was sent")
			AssertEq(c.data.isCommodity, false, "a non-commodity item")

			Gate.SetStateForTests(nil, false)
			Agio.AH.Post.PostFromBag(0, 1, 8, 1, 5000)
			local other = LastLog(env, "post.context")
			AssertEq(other.data.trigger, "other", "no context means another trigger")
			AssertEq(other.data.sinceClick, nil, "and no click age")
		end)
	end)

	-- Automatic requests never go ahead of a player request (gate level, fake send functions).
	local function Item(id)
		return { itemID = id }
	end

	Test("an automatic search waits behind a parked player request and is sent right after it", function()
		WithAH(function(env)
			env.ready = false
			local order = {}
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "R"; return true end, { itemKey = Item(201) })
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "auto"; return true end,
				{ automatic = true, itemKey = Item(202) })
			AssertTrue(Gate.HasWaitingUser(), "requests wait for the client")
			AssertEq(#order, 0, "nothing is sent while the client is throttled")
			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(table.concat(order, ","), "R,auto", "the player request first, the automatic one right after")
			AssertEq(Gate.HasWaitingUser(), false, "nothing waits any more")
		end)
	end)

	Test("an automatic search of the item the parked player request searches is dropped, not sent twice", function()
		WithAH(function(env)
			env.ready = false
			local order, dropped = {}, nil
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "R"; return true end, { itemKey = Item(201) })
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "auto"; return true end, {
				automatic = true, itemKey = Item(201),
				onDrop = function(reason, info) dropped = { reason = reason, cancelled = info.cancelled } end,
			})
			AssertTrue(dropped ~= nil, "the automatic search is dropped at once")
			AssertEq(dropped.reason, Refusal.REPLACED, "as superseded")
			AssertEq(dropped.cancelled, true, "a dismissal")
			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(table.concat(order, ","), "R", "only the player request is sent")
			AssertTrue(LastLog(env, "user.park.superseded") ~= nil, "the drop is logged")
		end)
	end)

	Test("a player request replaces a parked automatic search, which is dropped", function()
		WithAH(function(env)
			env.ready = false
			local order, dropped = {}, nil
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "auto"; return true end, {
				automatic = true, itemKey = Item(202),
				onDrop = function(reason) dropped = reason end,
			})
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "R"; return true end, { itemKey = Item(201) })
			AssertEq(dropped, Refusal.REPLACED, "the automatic search is replaced by the player's")
			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(table.concat(order, ","), "R", "only the player request is sent")
		end)
	end)

	Test("automatic searches collapse: the latest is sent, and its info counts the ones it replaced", function()
		WithAH(function(env)
			env.ready = false
			local order, sentInfo = {}, nil
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "a"; return true end,
				{ automatic = true, itemKey = Item(201) })
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "b"; return true end,
				{ automatic = true, itemKey = Item(202) })
			Gate.ParkUser("search", Refusal.THROTTLED, function() order[#order + 1] = "c"; return true end, {
				automatic = true, itemKey = Item(203), onSent = function(info) sentInfo = info end,
			})
			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(table.concat(order, ","), "c", "the latest automatic search is the one sent")
			AssertEq(sentInfo.collapsed, 2, "it replaced two waiting ones")
		end)
	end)

	Test("after a posting, the automatic search waits behind a parked R press and is sent after it", function()
		WithAH(function(env)
			local v = OpenSell(env)
			local a, b = Ore(201, 37), Ore(202, 5)
			v.Show({ a, b })
			env.ready = false
			v.root:QuickRefresh()
			AssertEq(#env.wire, 0, "the R press waits for the client")
			v.Publicar()
			AssertEq(#env.posts, 1, "the posting was started")
			env.bags = { b }
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(#env.wire, 0, "the automatic search does not go ahead of the player's R")
			AssertTrue(LastLog(env, "user.park.held") ~= nil, "it is held behind the R press")
			env.ready = true
			Agio.Events.Emit("AH_THROTTLE_READY")
			AssertEq(#env.wire, 2, "both searches are sent once readiness comes back")
			AssertEq(env.wire[1].itemID, 201, "the player's R first")
			AssertEq(env.wire[2].itemID, 202, "the automatic search of the item selected after the posting, right after")
		end)
	end)

	-- The Auction House frame (AHFrame) cannot be built offline: its R blink follows the tab that holds the stale list.
	-- These guards keep the three pieces of that rule in place: the blink stops when that tab is left, it is re-evaluated on
	-- return, and the Buy tab's R press is logged as parked and sent.
	Test("the R blink stops when the tab holding the stale list is left, and is re-evaluated on return", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find('StopStaleLook("tab_changed")', 1, true) ~= nil, "leaving the owner tab stops the blink (tab_changed)")
		AssertTrue(frame:find("staleTab = activeTab", 1, true) ~= nil, "the blink remembers the tab it was raised in")
		AssertTrue(frame:find('ShowStaleLook("tab_returned")', 1, true) ~= nil, "returning re-evaluates the mark")
		AssertTrue(frame:find("Agio.AH.Buy.IsListStale()", 1, true) ~= nil, "the re-evaluation reads the stale state")
		AssertTrue(frame:find("sellView:CancelParkedQuery", 1, true) ~= nil, "leaving the Sell tab drops its parked search")
		local buy = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(buy:find('"search.r.parked"', 1, true) ~= nil, "the Buy tab logs a parked R press")
		AssertTrue(buy:find('"search.r.sent"', 1, true) ~= nil, "the Buy tab logs the R press sent on readiness")
	end)
end
