-- Offline tests for the Sell tab: Publicar while a posting is pending, and the prices of the sell list.
-- Publicar: a press while the posting is in flight posts nothing; Publicar stays disabled until the server confirms the posting
-- (AUCTION_HOUSE_AUCTION_CREATED), a posting error ends it (AH_POST_FAILED, or a game error of the posting's own request), and
-- a safety timeout of 20 s ends it when nothing answers. The generic busy timeout (5 s) and the game errors of other requests
-- do not. A posting the client holds reads Confirmar and is enabled for that one click; a stack posted in parts re-enables
-- Publicar only after each part's confirmation.
-- Sell list: a row shows the market value (GetReference, market first) and the AH minimum (GetPrice lowest) without one; the list
-- and the selected item's competition repaint on FULL_SCAN_FINISHED and on an idle FULL_SCAN_STATE, and a search answer's
-- minimum shows from the next frame (the store commits it in a deferred call), and a selection shows the fresh minimum.
-- The posting service is replaced by a fake that keeps the contract of Agio.AH.Post (PostFromBag, GetPending, Confirm,
-- Dismiss); the price store and the search answer are fakes of the core contracts; the view itself is the real SellView.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_sell_post_pending.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Post = Agio.AH.Post
	local Gate = Agio.AH.Gate

	-- A widget of the fake client. Enable, Disable and IsEnabled keep the state the real button keeps.
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateFontString" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "GetWidth" or k == "GetHeight" then return function() return 200 end end
				if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 0 end end
				if k == "GetFrameLevel" or k == "GetID" then return function() return 1 end end
				if k == "GetScale" or k == "GetEffectiveScale" or k == "GetAlpha" then return function() return 1 end end
				if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown end end
				if k == "Show" then return function(self) self._shown = true end end
				if k == "Hide" then return function(self) self._shown = false end end
				if k == "SetShown" then return function(self, v) self._shown = (v and true) or false end end
				if k == "SetText" then return function(self, v) self._text = tostring(v or "") end end
				if k == "GetText" then return function(self) return self._text end end
				if k == "GetNumber" then return function() return 0 end end
				if k == "HasFocus" then return function() return false end end
				if k == "SetScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
				if k == "GetScript" then return function(self, ev) return self._scripts[ev] end end
				if k == "HookScript" then
					return function(self, ev, fn)
						local prev = self._scripts[ev]
						self._scripts[ev] = function(...)
							if prev then prev(...) end
							return fn(...)
						end
					end
				end
				-- A texture keeps the icon it was given (the flight copies it); every widget has a centre on screen (#256).
				if k == "SetTexture" then return function(self, v) self._texture = v end end
				if k == "GetTexture" then return function(self) return self._texture end end
				if k == "GetCenter" then return function() return 300, 400 end end
				if k == "Enable" then return function(self) self._enabled = true end end
				if k == "Disable" then return function(self) self._enabled = false end end
				if k == "IsEnabled" then return function(self) return self._enabled ~= false end end
				return function() end
			end,
		})
	end

	local function Ore(id, qty)
		return {
			key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
			bag = 0, slot = id, itemKey = { itemID = id }, offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
		}
	end

	local function Text(key)
		return Agio.Strings.T("ah", key)
	end

	-- The text a bag row shows for a copper amount (the list's own formatting).
	local function Money(copper)
		return Agio.Money.FormatCompact(copper)
	end
	local NO_PRICE = "\226\128\148" -- the em dash the list shows for an item without a price

	local function HasEvent(env, evt)
		for i = 1, #env.logs do
			if env.logs[i].evt == evt then return true end
		end
		return false
	end

	local function LastLog(env, evt)
		for i = #env.logs, 1, -1 do
			if env.logs[i].evt == evt then return env.logs[i] end
		end
		return nil
	end

	-- Builds the Sell view over fake bags, a fake posting service and a fake price store, runs fn(env) and restores every
	-- global it touched. setup(env), when given, runs before the first draw of the list (it sets env.prices and the answers).
	-- env.needs: the client holds each posting for the player's confirmation. env.bags: the bag items.
	local function WithSell(fn, setup)
		local PE = Agio.PriceEngine
		local saved = {
			create = _G.CreateFrame, getTime = _G.GetTime, timer = _G.C_Timer, log = Agio.Log, notify = Agio.Kit.Notify,
			refusal = Agio.Kit.ShowRefusal, register = Agio.Events.RegisterWoWEvent, themeButton = Agio.Theme.Button.Create,
			setActive = Agio.Theme.SetButtonActive, search = Agio.AH.Query.SearchItem, scan = Post.ScanSellableBags,
			fromBag = Post.PostFromBag, getPending = Post.GetPending, confirm = Post.Confirm,
			cancel = Post.Dismiss, isBusy = Gate.IsBusy, isReady = Gate.IsReadyToSend,
			getPrice = PE.GetPrice, getReference = PE.GetReference, getOffers = Agio.AH.Query.GetSearchOffers,
			recordAnswer = Agio.AH.Query.RecordSearchAnswer,
		}
		local env = {
			needs = false, gateRefuse = false, busy = false, ready = true, clock = 100, bags = {},
			posts = {}, confirms = {}, held = nil, cancelled = 0, logs = {}, refusals = {}, notes = {},
			handlers = {}, timers = {}, delays = {}, repaints = 0,
			-- The price store of the fake: key -> { lowest, typical }; nil keeps the real PriceEngine.
			prices = nil,
			-- The minimum a search answer stores for an item key (the store commits it in a deferred call, as RecordLiveMin).
			answerLowest = nil, answers = {}, answerOffers = nil,
		}
		_G.GetTime = function() return env.clock end
		-- The flight anchors its copies to UIParent (SaleMotion); the Sell tests have no client frame of their own.
		local savedUIParent = _G.UIParent
		_G.UIParent = _G.UIParent or NewWidget("Frame")
		-- Each timer keeps its delay: the 20 s safety timeout and the one-frame calls are told apart.
		_G.C_Timer = {
			After = function(delay, fn)
				env.timers[#env.timers + 1] = fn
				env.delays[fn] = delay
			end,
		}
		-- Runs the queued timers that match `filter` (all when nil), in the order they were queued. Timers queued meanwhile wait.
		env.runTimers = function(filter)
			local queue = env.timers
			env.timers = {}
			local kept, fired = {}, 0
			for i = 1, #queue do
				local fn = queue[i]
				if not filter or filter(fn) then
					fired = fired + 1
					fn()
				else
					kept[#kept + 1] = fn
				end
			end
			for i = 1, #env.timers do
				kept[#kept + 1] = env.timers[i]
			end
			env.timers = kept
			return fired
		end
		-- Runs the first `count` queued timers with that delay (all of them when count is nil).
		env.runDelay = function(delay, count)
			local left = count
			return env.runTimers(function(fn)
				if env.delays[fn] ~= delay then
					return false
				end
				if left ~= nil then
					if left <= 0 then return false end
					left = left - 1
				end
				return true
			end)
		end
		env.countDelay = function(delay)
			local n = 0
			for i = 1, #env.timers do
				if env.delays[env.timers[i]] == delay then n = n + 1 end
			end
			return n
		end
		-- The price the list shows for an item key (nil when there is no such bag row).
		env.rowPrice = function(key)
			local items, texts = env.root:GetBagItems(), env.root:GetBagRowPrices()
			for i = 1, #items do
				if items[i].key == key then return texts[i] end
			end
			return nil
		end

		Agio.Log = function(level, _, evt, _, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, data = data }
		end
		Agio.Kit.Notify = function(message, kind) env.notes[#env.notes + 1] = { message = message, kind = kind } end
		Agio.Kit.ShowRefusal = function(key) env.refusals[#env.refusals + 1] = key end
		Agio.AH.Query.SearchItem = function() return true end
		Agio.Events.RegisterWoWEvent = function(name, fn) env.handlers[name] = fn end
		Post.ScanSellableBags = function() return env.bags end
		Gate.IsBusy = function() return env.busy end
		Gate.IsReadyToSend = function() return env.ready end
		Post.PostFromBag = function(bag, slot, dur, qty, unit)
			env.posts[#env.posts + 1] = { bag = bag, slot = slot, qty = qty, unit = unit, dur = dur }
			if env.needs then
				env.held = { name = "Ore", qty = qty, unitPrice = unit, durationHours = dur }
				return false, Post.NEEDS_CONFIRMATION
			end
			return true
		end
		Post.GetPending = function()
			if not env.held then return nil end
			return { name = env.held.name, qty = env.held.qty, unitPrice = env.held.unitPrice, durationHours = env.held.durationHours }
		end
		Post.Confirm = function()
			if not env.held then return false, "no_pending" end
			if env.gateRefuse then return false, Agio.Enums.PurchaseRefusal.BUSY end
			env.confirms[#env.confirms + 1] = env.held
			env.held = nil
			return true
		end
		Post.Dismiss = function()
			if not env.held then return false end
			env.held = nil
			env.cancelled = env.cancelled + 1
			Agio.Events.Emit("AH_POST_CANCELLED", "cancelled")
			return true
		end
		-- The price source of the list: the store's minimums when the test sets them, else the real PriceEngine.
		PE.GetPrice = function(key, ...)
			if env.prices then
				local p = env.prices[key]
				return { lowest = p and p.lowest or nil, typical = p and p.typical or nil, source = "test" }
			end
			return saved.getPrice(key, ...)
		end
		PE.GetReference = function(key, ...)
			if env.prices then
				-- The core contract: the latest lowest first, else the market; with market = true the market first.
				local opts = ...
				local p = env.prices[key]
				if not p then return nil end
				if opts and opts.market and p.typical then return p.typical, 0, "typical" end
				if p.lowest then return p.lowest, 0, "lowest" end
				if p.typical then return p.typical, 0, "typical" end
				return nil
			end
			return saved.getReference(key, ...)
		end
		Agio.AH.Query.GetSearchOffers = function()
			return env.answerOffers or {}, false
		end
		Agio.AH.Query.RecordSearchAnswer = function(itemKey)
			local key = "i:" .. tostring(itemKey.itemID)
			env.answers[#env.answers + 1] = key
			local copper = env.answerLowest and env.answerLowest[key]
			if copper then
				-- The store keeps the reading in a deferred commit (History365.RecordLiveMin: C_Timer.After(0)).
				_G.C_Timer.After(0, function()
					env.prices[key] = env.prices[key] or {}
					env.prices[key].lowest = copper
				end)
				return copper
			end
			return 0
		end

		local buttons = {}
		_G.CreateFrame = function(kind)
			return NewWidget(kind)
		end
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = saved.themeButton(parent, opts, ...)
			if type(b) == "table" then
				b._testLabel = type(opts) == "table" and opts.text or opts
				buttons[#buttons + 1] = b
			end
			return b
		end
		Agio.Theme.SetButtonActive = function(btn, active)
			env.repaints = env.repaints + 1
			return saved.setActive(btn, active)
		end

		local restoreFeed = Agio.PriceFeed.SwapForTests()
		local ok, err = pcall(function()
			-- The side panel's header icon: the texture the form shows for the picked item (the fallback of a flight, #256).
			local side = NewWidget("Frame")
			local sideTex = NewWidget("Texture")
			local sideHolder = NewWidget("Frame")
			sideTex.GetParent = function() return sideHolder end
			sideTex.GetTexture = function() return env.sideIcon end
			side.GetIconTexture = function() return sideTex end
			local root = Agio.UI.SellView.Create(NewWidget("Frame"), side, function() end)
			root:SetShown(true)
			env.root = root
			env.priceBox = root:PriceBoxForTests()
			env.qtyBox = root:QuantityBoxForTests()
			env.buttons = buttons
			local postBtn
			for i = 1, #buttons do
				if buttons[i]._testLabel == Text("sell_post") then postBtn = buttons[i] end
			end
			AssertTrue(postBtn ~= nil, "the Sell tab has a Publicar button")
			env.postBtn = postBtn
			env.press = function() postBtn:GetScript("OnClick")() end
			env.label = function() return postBtn._label:GetText() end
			env.enabled = function() return postBtn:IsEnabled() end
			env.show = function(items)
				env.bags = items
				root.Refresh(root)
			end
			if setup then setup(env) end
			env.show({ Ore(201, 37), Ore(202, 12) })
			AssertEq(root:GetSelectedItem() and root:GetSelectedItem().key, "i:201", "the first row is selected")
			fn(env)
		end)

		restoreFeed()
		_G.CreateFrame = saved.create
		_G.GetTime = saved.getTime
		_G.UIParent = savedUIParent
		_G.C_Timer = saved.timer
		Agio.Log = saved.log
		Agio.Kit.Notify = saved.notify
		Agio.Kit.ShowRefusal = saved.refusal
		Agio.Events.RegisterWoWEvent = saved.register
		Agio.Theme.Button.Create = saved.themeButton
		Agio.Theme.SetButtonActive = saved.setActive
		Agio.AH.Query.SearchItem = saved.search
		Agio.AH.Query.GetSearchOffers = saved.getOffers
		Agio.AH.Query.RecordSearchAnswer = saved.recordAnswer
		PE.GetPrice = saved.getPrice
		PE.GetReference = saved.getReference
		Post.ScanSellableBags = saved.scan
		Post.PostFromBag = saved.fromBag
		Post.GetPending = saved.getPending
		Post.Confirm = saved.confirm
		Post.Dismiss = saved.cancel
		Gate.IsBusy = saved.isBusy
		Gate.IsReadyToSend = saved.isReady
		AssertTrue(ok, tostring(err))
	end

	Test("Sell posting: a second press while the posting is in flight posts nothing and Publicar is disabled", function()
		WithSell(function(env)
			env.press()
			AssertEq(#env.posts, 1, "the first press posts")
			AssertEq(env.enabled(), false, "Publicar is disabled while the posting is in flight")
			AssertEq(env.label(), Text("sell_post"), "the label stays Publicar")
			-- A press that still reaches the handler (the disabled button is not clicked in the client) is refused.
			env.press()
			env.press()
			AssertEq(#env.posts, 1, "a second press while in flight posts nothing")
			AssertTrue(HasEvent(env, "post.click_refused"), "the refused press is logged")
			AssertEq(env.enabled(), false, "still disabled")
		end)
	end)

	Test("Sell posting: Publicar comes back once the server confirms the posting (AUCTION_HOUSE_AUCTION_CREATED)", function()
		WithSell(function(env)
			env.press()
			AssertEq(env.enabled(), false, "disabled after the press")
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), true, "enabled once the posting is confirmed")
			AssertEq(env.label(), Text("sell_post"), "Publicar again")
			env.press()
			AssertEq(#env.posts, 2, "the next press posts the next posting")
		end)
	end)

	Test("Sell posting: a posting error re-enables Publicar: AH_POST_FAILED, and a game error that ended the posting's own request", function()
		WithSell(function(env)
			env.press()
			Agio.Events.Emit("AH_POST_FAILED")
			AssertEq(env.enabled(), true, "enabled after the client refused the posting")
			AssertEq(LastLog(env, "post.settled").data.reason, "post_error", "the settle is a posting error")
			env.press()
			AssertEq(#env.posts, 2, "a refused posting can be posted again")
			AssertEq(env.enabled(), false, "disabled again")
			Agio.Events.Emit("AH_REQUEST_FAILED", "post")
			AssertEq(env.enabled(), true, "a game error that ended the posting's own request re-enables Publicar")
			AssertEq(LastLog(env, "post.settled").data.reason, "post_error", "the settle is a posting error")
		end)
	end)

	Test("Sell posting: a game error of another request does not re-enable Publicar", function()
		WithSell(function(env)
			env.press()
			Agio.Events.Emit("AH_REQUEST_FAILED")
			AssertEq(env.enabled(), false, "a game error with no request kind leaves the posting in flight")
			Agio.Events.Emit("AH_REQUEST_FAILED", "bid")
			AssertEq(env.enabled(), false, "a purchase's game error leaves the posting in flight")
			Agio.Events.Emit("AH_REQUEST_FAILED", "commodity")
			AssertEq(env.enabled(), false, "a commodity purchase's game error leaves it in flight too")
			AssertEq(#env.posts, 1, "nothing else is posted")
			AssertEq(env.countDelay(20), 1, "the posting is still waiting on its safety timeout")
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), true, "the server's confirmation settles it")
		end)
	end)

	Test("Sell posting: the generic busy timeout (AH_BUSY_TIMEOUT, 5 s) does not re-enable Publicar; the confirmation still does", function()
		WithSell(function(env)
			env.press()
			env.clock = 106
			Agio.Events.Emit("AH_BUSY_TIMEOUT", "post")
			AssertEq(env.enabled(), false, "the busy timeout leaves Publicar disabled")
			AssertEq(env.label(), Text("sell_post"), "and the label stays Publicar")
			AssertTrue(HasEvent(env, "post.busy_timeout.ignored"), "the ignored busy timeout is logged")
			AssertTrue(LastLog(env, "post.settled") == nil, "the posting is not settled by it")
			env.press()
			AssertEq(#env.posts, 1, "a press still posts nothing")
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), true, "the server's confirmation re-enables Publicar")
		end)
	end)

	Test("Sell posting: the 20 s safety timeout re-enables Publicar with a warn and a toast, and does not wait for anything else", function()
		WithSell(function(env)
			env.press()
			AssertEq(env.countDelay(20), 1, "the posting arms one 20 s safety timeout")
			AssertEq(env.enabled(), false, "disabled while the posting is in flight")
			AssertEq(env.runDelay(20), 1, "the 20 s safety timeout fires")
			AssertEq(env.enabled(), true, "Publicar comes back after the safety timeout")
			AssertEq(env.label(), Text("sell_post"), "as Publicar")
			local settled = LastLog(env, "post.settled")
			AssertEq(settled.level, "warn", "the safety timeout is logged as a warn")
			AssertEq(settled.data.reason, "safety_timeout", "with its reason")
			AssertEq(env.refusals[#env.refusals], "post_unconfirmed", "the player is told the posting is unconfirmed")
			-- A late confirmation changes nothing about the posts: the next press posts the next one.
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(#env.posts, 1, "nothing was posted by the timeout or the late confirmation")
			env.press()
			AssertEq(#env.posts, 2, "Publicar posts again after the timeout")
		end)
	end)

	Test("Sell posting: a stale safety timeout of a settled posting does not settle the next part", function()
		WithSell(function(env)
			env.press()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), true, "part 1 is confirmed")
			env.press()
			AssertEq(#env.posts, 2, "part 2 is posted")
			AssertEq(env.enabled(), false, "disabled while part 2 is in flight")
			-- The first 20 s timer is part 1's: it must not settle part 2.
			AssertEq(env.runDelay(20, 1), 1, "part 1's safety timer fires")
			AssertEq(env.enabled(), false, "part 2 is still in flight")
			AssertEq(env.runDelay(20, 1), 1, "part 2's own safety timer fires")
			AssertEq(env.enabled(), true, "part 2 settles by its own timeout")
		end)
	end)

	Test("Sell posting: a confirmation step shows Confirmar, enabled for that click only, then disabled until confirmed", function()
		WithSell(function(env)
			env.needs = true
			env.press()
			AssertEq(#env.posts, 1, "the press asks the client; nothing is confirmed yet")
			AssertEq(#env.confirms, 0, "nothing is confirmed before the click")
			AssertEq(env.label(), Text("sell_post_confirm"), "the button reads Confirmar")
			AssertEq(env.enabled(), true, "Confirmar is enabled for the confirmation click")

			env.press()
			AssertEq(#env.confirms, 1, "the Confirmar click confirms the posting, once")
			AssertEq(env.enabled(), false, "disabled from the confirmation click until the posting settles")
			AssertEq(env.label(), Text("sell_post"), "back to Publicar while in flight")
			env.press()
			AssertEq(#env.confirms, 1, "a second press confirms nothing")
			AssertEq(#env.posts, 1, "and posts nothing")

			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), true, "enabled once the server confirms it")
			AssertEq(env.label(), Text("sell_post"), "Publicar again")
		end)
	end)

	Test("Sell posting: a confirmation refused for now keeps the posting waiting, Confirmar enabled, and the next click confirms it", function()
		WithSell(function(env)
			env.needs = true
			env.press()
			env.gateRefuse = true
			env.press()
			AssertEq(#env.confirms, 0, "the refused confirmation sends nothing")
			AssertEq(env.label(), Text("sell_post_confirm"), "Confirmar stays")
			AssertEq(env.enabled(), true, "and stays enabled")
			AssertEq(env.refusals[#env.refusals], Agio.Enums.PurchaseRefusal.BUSY, "the player is told why")
			env.gateRefuse = false
			env.press()
			AssertEq(#env.confirms, 1, "the next Confirmar sends it, once")
		end)
	end)

	Test("Sell posting: a posting waiting for its confirmation is dropped when another item is selected, and nothing is confirmed", function()
		WithSell(function(env)
			env.needs = true
			env.press()
			AssertEq(env.label(), Text("sell_post_confirm"), "Confirmar while the client holds the posting")
			env.root:SelectItemForTests(Ore(202, 12))
			AssertEq(env.cancelled, 1, "the held posting is cancelled")
			AssertEq(env.label(), Text("sell_post"), "Publicar again for the new item")
			AssertEq(env.enabled(), true, "enabled for the new item")
			AssertEq(#env.confirms, 0, "nothing is confirmed")
		end)
	end)

	Test("Sell posting: a stack posted in parts re-enables Publicar only after each part's confirmation", function()
		WithSell(function(env)
			env.needs = true
			-- Part 1: the client asks, the player confirms, the server confirms.
			env.press()
			env.press()
			AssertEq(#env.confirms, 1, "part 1 confirmed")
			AssertEq(env.enabled(), false, "disabled while part 1 waits for the server")
			env.press()
			AssertEq(#env.posts, 1, "a press while part 1 waits posts nothing")
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.root:GetSelectedItem().key, "i:201", "the stack stays selected")
			AssertEq(env.enabled(), true, "enabled for part 2 once part 1 is confirmed")
			AssertEq(env.label(), Text("sell_post"), "Publicar for part 2")

			-- Part 2: asked again, confirmed again, and Publicar waits for its server confirmation too.
			env.press()
			AssertEq(#env.posts, 2, "part 2 is asked to the client")
			AssertEq(env.label(), Text("sell_post_confirm"), "Confirmar for part 2")
			env.press()
			AssertEq(#env.confirms, 2, "part 2 confirmed")
			AssertEq(env.enabled(), false, "disabled while part 2 waits")
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), true, "enabled once part 2 is confirmed")
		end)
	end)

	Test("Sell posting: after a settled posting Publicar stays disabled until the client can take another request", function()
		WithSell(function(env)
			env.press()
			env.ready = false
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.enabled(), false, "a confirmed posting may sit in the client's throttle: Publicar waits")
			AssertTrue(#env.timers > 0, "the wait polls the client")
			env.ready = true
			local pending = env.timers
			env.timers = {}
			for i = 1, #pending do pending[i]() end
			AssertEq(env.enabled(), true, "enabled once the client is ready")
		end)
	end)

	-- Publicar's disabled reason as the player reads it: the first line of its advice tooltip (the reason when it is disabled,
	-- else the advice title). The tooltip is captured where the client would draw it.
	local function PostReason(env)
		local tooltip = Agio.Theme.Tooltip
		local saved = tooltip.ShowLines
		local shown = nil
		tooltip.ShowLines = function(_, lines) shown = lines end
		local ok, err = pcall(function() env.postBtn:GetScript("OnEnter")(env.postBtn) end)
		tooltip.ShowLines = saved
		AssertTrue(ok, tostring(err))
		return shown and shown[1] or nil
	end

	-- Types `text` into a box the way the player does: the new text, then the change event of a user edit.
	local function TypeInto(box, text)
		box:SetText(text)
		box:GetScript("OnTextChanged")(box, true)
	end
	local function TypePrice(env, gold, silver, copper)
		TypeInto(env.priceBox.gold, tostring(gold))
		TypeInto(env.priceBox.silver, tostring(silver))
		TypeInto(env.priceBox.copper, tostring(copper))
	end
	local function TypeQty(env, text)
		TypeInto(env.qtyBox.editBox, text)
	end
	local function ButtonLabelled(env, label)
		for i = #env.buttons, 1, -1 do
			if env.buttons[i]._testLabel == label then return env.buttons[i] end
		end
		return nil
	end
	local function QtyReason(env)
		return string.format(Text("sell_post_bad_qty"), Agio.MODULES.SellPlanner.PostDefaultQty(env.root:GetSelectedItem()))
	end

	Test("Sell posting: a price of 0 disables Publicar with its reason in the tooltip, and a price restores it", function()
		WithSell(function(env)
			TypePrice(env, 0, 0, 0)
			AssertEq(env.enabled(), false, "Publicar is disabled with no price per unit")
			AssertEq(env.label(), Text("sell_post"), "the label stays Publicar")
			AssertEq(PostReason(env), Text("sell_post_no_price"), "the reason is the first line of the tooltip")
			TypePrice(env, 0, 0, 5)
			AssertEq(env.enabled(), true, "a price of 5 copper enables it again")
			AssertTrue(PostReason(env) ~= Text("sell_post_no_price"), "and the reason is gone")
		end)
	end)

	Test("Sell posting: a blank or zero quantity disables Publicar with the range reason on each keystroke, and a value restores it", function()
		WithSell(function(env)
			TypeQty(env, "")
			AssertEq(env.enabled(), false, "a blank quantity disables Publicar at once, with no commit")
			AssertEq(PostReason(env), QtyReason(env), "the reason names the range 1 to N")
			TypeQty(env, "0")
			AssertEq(env.enabled(), false, "a zero quantity disables it too")
			AssertEq(PostReason(env), QtyReason(env), "the same reason")
			TypeQty(env, "3")
			AssertEq(env.enabled(), true, "a quantity of 3 enables it")
			AssertTrue(PostReason(env) ~= QtyReason(env), "and the reason is gone")
		end)
	end)

	Test("Sell posting: the price is checked before the quantity, and a press posts nothing when neither is set", function()
		WithSell(function(env)
			TypeQty(env, "")
			TypePrice(env, 0, 0, 0)
			AssertEq(PostReason(env), Text("sell_post_no_price"), "the price reason comes first")
			env.press()
			AssertEq(#env.posts, 0, "a press that still reaches the handler posts nothing")
			AssertTrue(HasEvent(env, "post.click_no_price"), "the refused press is logged as no price")
		end)
	end)

	Test("Sell posting: a press with a blank quantity posts nothing and logs it, the price being set", function()
		WithSell(function(env)
			TypeQty(env, "")
			env.press()
			AssertEq(#env.posts, 0, "nothing is posted at the quantity the box does not show")
			AssertTrue(HasEvent(env, "post.click_qty_invalid"), "the refused press is logged")
		end)
	end)

	Test("Sell posting: Máx and Usar repaint Publicar after the boxes were emptied (every route of the fields)", function()
		WithSell(function(env)
			TypeQty(env, "")
			AssertEq(env.enabled(), false, "blank quantity: disabled")
			ButtonLabelled(env, Text("sell_max")):GetScript("OnClick")(ButtonLabelled(env, Text("sell_max")))
			AssertEq(env.enabled(), true, "Máx fills the quantity and enables Publicar")
			TypePrice(env, 0, 0, 0)
			AssertEq(env.enabled(), false, "a zero price disables it")
			local use = ButtonLabelled(env, Text("sell_rec_use"))
			if use and use:IsShown() then
				use:GetScript("OnClick")(use)
				AssertEq(env.enabled(), true, "Usar puts the recommended price back and enables Publicar")
			else
				TypePrice(env, 0, 0, 5)
				AssertEq(env.enabled(), true, "without a recommendation the price is typed back")
			end
		end)
	end)

	Test("Sell posting: selecting another item repaints Publicar, which opens on that item's price", function()
		WithSell(function(env)
			TypePrice(env, 0, 0, 0)
			AssertEq(env.enabled(), false, "disabled on the first item")
			env.root:SelectItemForTests(Ore(202, 12))
			AssertEq(env.enabled(), true, "the second item opens on its own price, and Publicar is enabled")
			AssertTrue(PostReason(env) ~= Text("sell_post_no_price"), "with no reason")
		end)
	end)

	Test("Sell posting: a held posting (Confirmar) is never disabled; a quantity the box stops reading drops it", function()
		WithSell(function(env)
			env.needs = true
			env.press()
			AssertEq(env.label(), Text("sell_post_confirm"), "the client holds the posting")
			AssertEq(env.enabled(), true, "Confirmar is enabled")
			TypeQty(env, "")
			AssertEq(env.cancelled, 1, "the held posting is dropped: nothing is confirmed")
			AssertEq(#env.confirms, 0, "nothing was confirmed")
			AssertEq(env.label(), Text("sell_post"), "back to Publicar")
			AssertEq(env.enabled(), false, "disabled with the quantity reason")
			AssertEq(PostReason(env), QtyReason(env), "the reason is the range")
			AssertEq(LastLog(env, "post.confirm.dropped").data.reason, "quantity_unset", "the drop is logged with its reason")
		end)
	end)

	Test("Sell posting: a held posting whose price is set to 0 is dropped and Publicar names the price", function()
		WithSell(function(env)
			env.needs = true
			env.press()
			AssertEq(env.label(), Text("sell_post_confirm"), "the client holds the posting")
			TypePrice(env, 0, 0, 0)
			AssertEq(env.cancelled, 1, "the held posting is dropped")
			AssertEq(env.enabled(), false, "disabled")
			AssertEq(PostReason(env), Text("sell_post_no_price"), "the price reason")
		end)
	end)

	Test("Sell posting: an armed NPC-pays-more warning (Confirmar) is never disabled; a blank quantity disarms it", function()
		local PE = Agio.PriceEngine
		local savedVendor = PE.VendorVsAuction
		PE.VendorVsAuction = function()
			return { vendorTotal = 3000, netAuction = 2500, gain = 500, vendorWins = true }
		end
		local ok, err = pcall(WithSell, function(env)
			env.press()
			AssertEq(env.label(), Text("sell_post_confirm"), "the warning is armed: Confirmar")
			AssertEq(env.enabled(), true, "armed: enabled")
			AssertEq(#env.posts, 0, "the first press posts nothing")
			TypeQty(env, "")
			AssertEq(LastLog(env, "post.npc_warn.disarmed").data.reason, "quantity_unset", "the blank quantity disarms it")
			AssertEq(env.label(), Text("sell_post"), "back to Publicar")
			AssertEq(env.enabled(), false, "disabled with the quantity reason")
			AssertEq(#env.posts, 0, "nothing was posted")
		end)
		PE.VendorVsAuction = savedVendor
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell posting: with no selected item Publicar keeps its behaviour: enabled, and a press posts nothing", function()
		WithSell(function(env)
			env.show({})
			AssertEq(env.root:GetSelectedItem(), nil, "no item is selected")
			AssertEq(env.enabled(), true, "enabled as before")
			env.press()
			AssertEq(#env.posts, 0, "a press posts nothing")
			AssertTrue(HasEvent(env, "post.click_no_item"), "logged")
		end)
	end)

	Test("Sell posting: every enable or disable of Publicar repaints it through the skin", function()
		WithSell(function(env)
			local before = env.repaints
			env.press()
			AssertTrue(env.repaints > before, "the disable is painted by the skin")
			AssertEq(env.label(), Text("sell_post"), "the Publicar label stays while the posting is in flight")
			local afterPress = env.repaints
			Agio.Events.Emit("AH_POST_FAILED")
			AssertTrue(env.repaints > afterPress, "the enable is painted by the skin")
		end)
	end)

	Test("Theme.SetActive: a primary button keeps the dark on-accent label, never the accent text on the accent fill", function()
		local src = assert(io.open("Agio/UI/Theme/Paint.lua", "rb"))
		local paint = (src:read("*a"):gsub("\r\n", "\n"))
		src:close()
		local body = paint:match("function Theme.SetActive%(frame, active%)(.-)\nend")
		AssertTrue(body ~= nil, "Theme.SetActive is read")
		AssertTrue(body:find('elseif frame._variant == "primary" then', 1, true) ~= nil,
			"the primary variant has its own label colour branch")
		AssertTrue(body:find('Theme.Text.Apply(frame._label, "button_on", "btpt")', 1, true) ~= nil,
			"the primary button label uses the text of the accent fill")
	end)

	-- The sell list's prices: the AH minimum, the reference without one, and their repaint.

	Test("Sell list: a row shows the market value when there is one, the AH minimum (GetPrice lowest) otherwise", function()
		WithSell(function(env)
			AssertEq(env.rowPrice("i:201"), Money(9000), "the market value, not the lowest of 4200")
			AssertEq(env.rowPrice("i:202"), Money(8300), "without a lowest, the market value too")
		end, function(env)
			env.prices = { ["i:201"] = { lowest = 4200, typical = 9000 }, ["i:202"] = { typical = 8300 } }
		end)
	end)

	Test("Sell list: a row with a lowest but no market value shows the lowest; with neither it shows a dash", function()
		WithSell(function(env)
			AssertEq(env.rowPrice("i:201"), Money(4200), "the lowest alone is the price")
			AssertEq(env.rowPrice("i:202"), NO_PRICE, "no lowest and no reference: a dash")
		end, function(env)
			env.prices = { ["i:201"] = { lowest = 4200 } }
		end)
	end)

	Test("Sell list: FULL_SCAN_FINISHED and an idle FULL_SCAN_STATE repaint the new minimums; a running scan does not", function()
		WithSell(function(env)
			AssertEq(env.rowPrice("i:201"), Money(4200), "the first minimum is shown")
			-- The scan stores new minimums; the list does not follow them by itself.
			env.prices["i:201"].lowest = 3100
			env.prices["i:202"].lowest = 650
			AssertEq(env.rowPrice("i:201"), Money(4200), "the list keeps the shown price until a repaint")
			Agio.Events.Emit("FULL_SCAN_STATE", { state = "waiting" })
			AssertEq(env.rowPrice("i:201"), Money(4200), "a scan that is still running does not repaint")
			Agio.Events.Emit("FULL_SCAN_FINISHED", { outcome = "done", items = 2 })
			AssertEq(env.rowPrice("i:201"), Money(3100), "the end of the scan shows the new minimum of the selected row")
			AssertEq(env.rowPrice("i:202"), Money(650), "and of the other row")
			env.prices["i:202"].lowest = 600
			Agio.Events.Emit("FULL_SCAN_STATE", { state = "idle" })
			AssertEq(env.rowPrice("i:202"), Money(600), "an idle scan state repaints too")
		end, function(env)
			env.prices = { ["i:201"] = { lowest = 4200 }, ["i:202"] = { lowest = 700 } }
		end)
	end)

	Test("Sell list: a search answer's minimum shows from the next frame, after the store's deferred commit", function()
		WithSell(function(env)
			AssertEq(env.rowPrice("i:201"), Money(4200), "the minimum before the answer")
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			AssertEq(#env.answers, 1, "the answer is recorded for the selected item")
			AssertEq(env.rowPrice("i:201"), Money(4200), "the store commits in the next frame: no repaint yet")
			-- The next frame: the store's commit (queued first), then the repaint.
			env.runTimers()
			AssertEq(env.rowPrice("i:201"), Money(3900), "the list shows the minimum the answer stored")
		end, function(env)
			env.prices = { ["i:201"] = { lowest = 4200 }, ["i:202"] = { lowest = 700 } }
			env.answerLowest = { ["i:201"] = 3900 }
		end)
	end)

	Test("Sell posting: Publicar posts at exactly the cheapest live offer, and there is no Undercut button", function()
		WithSell(function(env)
			for i = 1, #env.buttons do
				AssertTrue(tostring(env.buttons[i]._testLabel):lower():find("undercut", 1, true) == nil, "no Undercut button in Vender")
			end
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			env.press()
			AssertEq(#env.posts, 1, "one posting is sent")
			AssertEq(env.posts[1].unit, 3900, "at the price of the cheapest offer, not below it")
		end, function(env)
			env.prices = { ["i:201"] = { typical = 9000, lowest = 4200 } }
			env.answerOffers = { { id = 1, price = 3900, qty = 1, unitPrice = 3900 }, { id = 2, price = 5000, qty = 1, unitPrice = 5000 } }
		end)
	end)

	Test("Sell list: selecting an item updates the left row price with the live cheapest offer of its search answer", function()
		WithSell(function(env)
			AssertEq(env.rowPrice("i:201"), Money(9000), "the left row starts on the market price")
			env.handlers["ITEM_SEARCH_RESULTS_UPDATED"]()
			env.runTimers()
			AssertEq(env.rowPrice("i:201"), Money(3900), "the left row shows the live cheapest offer of the selected item")
		end, function(env)
			env.prices = { ["i:201"] = { typical = 9000, lowest = 4200 }, ["i:202"] = { typical = 8300, lowest = 700 } }
			env.answerOffers = { { id = 1, price = 3900, qty = 1, unitPrice = 3900 } }
		end)
	end)

	Test("Sell list: a live price from the Buy tab updates the left row too", function()
		WithSell(function(env)
			AssertEq(env.rowPrice("i:201"), Money(9000), "the row starts on the market price")
			Agio.PriceFeed.Publish({ ["i:201"] = 3300 }, "search")
			env.runTimers()
			AssertEq(env.rowPrice("i:201"), Money(3300), "the left row follows the live price of the Buy search answer")
		end, function(env)
			env.prices = { ["i:201"] = { typical = 9000, lowest = 4200 }, ["i:202"] = { typical = 8300, lowest = 700 } }
		end)
	end)

	Test("Sell list: selecting an item shows its fresh minimum", function()
		WithSell(function(env)
			env.prices["i:202"].lowest = 650
			AssertEq(env.rowPrice("i:202"), Money(700), "the stored minimum is not shown until the list is drawn")
			local second = nil
			for _, it in ipairs(env.root:GetBagItems()) do
				if it.key == "i:202" then second = it end
			end
			env.root:SelectItemForTests(second)
			AssertEq(env.root:GetSelectedItem().key, "i:202", "the second row is selected")
			AssertEq(env.rowPrice("i:202"), Money(650), "selecting it shows its fresh minimum")
		end, function(env)
			env.prices = { ["i:201"] = { lowest = 4200 }, ["i:202"] = { lowest = 700 } }
		end)
	end)

	Test("Sell box: the selection opens on the live minimum, then the market price, then the list's own price", function()
		local fh = assert(_G.io and _G.io.open and _G.io.open("Agio_AH/UI/SellView.lua", "rb") or nil, "SellView.lua is readable")
		local src = fh:read("*a")
		fh:close()
		AssertTrue(src:find("return liveMin or (remembered and remembered > 0 and remembered or nil) or market or BagPrice(it) or 0", 1, true) ~= nil,
			"the default price is the live minimum, then the remembered live price, then the market price")
		AssertTrue(src:find("refCopper = Agio.PriceEngine and Agio.PriceEngine.GetReference", 1, true) == nil,
			"the default price never reads the market reference directly")
	end)

	-- The posting flight (#256): the icon starts where the click found it and flies on the server's confirmation, whenever that
	-- comes. The flights are spied (the real SaleMotion runs underneath); the target is a frame the test can hide.
	local function WithFlight(fn)
		WithSell(function(env)
			local Flight = Agio.UI.SaleMotion
			-- Copies left by another test are landed first, so the counts below are this test's own.
			Agio.Motion.TickForTests(1)
			local realFly = Flight.FlyFrom
			local savedDb = Agio.db
			env.flights = {}
			env.aim = NewWidget("Frame")
			Flight.FlyFrom = function(start)
				local rec = { start = start and { x = start.x, y = start.y, icon = start.icon } or nil }
				env.flights[#env.flights + 1] = rec
				rec.ok = realFly(start) and true or false
				return rec.ok
			end
			Flight.SetTarget(function() return env.aim, nil end)
			Agio.db = { uiAnimationsEnabled = true }
			-- The reasons the flights wrote, in order (one debug line each).
			env.skipReasons = function()
				local out = {}
				for i = 1, #env.logs do
					local l = env.logs[i]
					if l.evt == "flight.skipped" then out[#out + 1] = l.data and l.data.reason end
				end
				return out
			end
			local ok, err = pcall(fn, env)
			Flight.FlyFrom = realFly
			Flight.SetTarget(nil)
			Agio.db = savedDb
			Agio.Motion.TickForTests(1)
			if not ok then error(err, 0) end
		end)
	end

	Test("Sale flight: the whole stack is posted and BAG_UPDATE_DELAYED comes first, so the row is gone: the icon still flies from the click", function()
		WithFlight(function(env)
			env.show({ Ore(201, 37) })
			env.press()
			env.bags = {}
			env.handlers["BAG_UPDATE_DELAYED"]()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(#env.flights, 1, "the confirmation starts one flight")
			AssertTrue(env.flights[1].start ~= nil, "the flight has the place the click recorded")
			AssertEq(env.flights[1].start.icon, 134400, "the copy shows the row's icon")
			AssertEq(env.flights[1].ok, true, "the flight starts")
			AssertEq(#Agio.UI.SaleMotion.FlyingCopies(), 1, "one copy is in the air")
			AssertEq(#env.skipReasons(), 0, "nothing is logged as skipped")
		end)
	end)

	Test("Sale flight: the confirmation comes first and BAG_UPDATE_DELAYED after: the icon flies from the same click's place", function()
		WithFlight(function(env)
			env.show({ Ore(201, 37) })
			env.press()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			env.bags = {}
			env.handlers["BAG_UPDATE_DELAYED"]()
			AssertEq(#env.flights, 1, "one flight, on the confirmation")
			AssertEq(env.flights[1].start.icon, 134400, "the copy shows the row's icon")
			AssertEq(env.flights[1].ok, true, "it flies")
		end)
	end)

	Test("Sale flight: two parts of one stack each fly from the same place, and each part's confirmation starts its own flight", function()
		WithFlight(function(env)
			env.show({ Ore(201, 37) })
			env.press()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			env.show({ Ore(201, 17) })
			env.press()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(#env.flights, 2, "each part's confirmation starts a flight")
			AssertEq(env.flights[1].start.x, env.flights[2].start.x, "the parts start at the same x")
			AssertEq(env.flights[1].start.y, env.flights[2].start.y, "the parts start at the same y")
			AssertEq(env.flights[1].start.icon, env.flights[2].start.icon, "the parts show the same icon")
			AssertEq(#Agio.UI.SaleMotion.FlyingCopies(), 2, "both copies fly")
		end)
	end)

	Test("Sale flight: with the client's confirmation (Confirmar) the flight starts from the place of the first click", function()
		WithFlight(function(env)
			env.needs = true
			env.show({ Ore(201, 37) })
			env.press()
			AssertEq(env.label(), Text("sell_post_confirm"), "the client holds the posting for Confirmar")
			env.press()
			AssertEq(#env.confirms, 1, "the held posting is confirmed")
			AssertEq(#env.flights, 0, "nothing flies before the server answers")
			env.bags = {}
			env.handlers["BAG_UPDATE_DELAYED"]()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(#env.flights, 1, "the server's answer starts the flight")
			AssertEq(env.flights[1].start.icon, 134400, "the copy shows the icon the click recorded")
		end)
	end)

	Test("Sale flight: the animations off write one reason, fly nothing and error on nothing", function()
		WithFlight(function(env)
			Agio.db = { uiAnimationsEnabled = false }
			env.show({ Ore(201, 37) })
			env.press()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(#env.flights, 1, "the confirmation asks for the flight")
			AssertEq(env.flights[1].ok, false, "no flight with the animations off")
			AssertEq(#Agio.UI.SaleMotion.FlyingCopies(), 0, "no copy is in the air")
			AssertEq(table.concat(env.skipReasons(), ","), "animations_off", "the reason is logged once")
		end)
	end)

	Test("Sale flight: a hidden target (the entry and its bar) writes no_aim, flies nothing and errors on nothing", function()
		WithFlight(function(env)
			env.aim._shown = false
			env.show({ Ore(201, 37) })
			env.press()
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.flights[1].ok, false, "no flight without a target on screen")
			AssertEq(#Agio.UI.SaleMotion.FlyingCopies(), 0, "no copy is in the air")
			AssertEq(table.concat(env.skipReasons(), ","), "no_aim", "the reason is logged once")
		end)
	end)

	Test("Sale flight: the window closed before the answer: no flight and no error, and the answer still settles the posting", function()
		WithFlight(function(env)
			env.show({ Ore(201, 37) })
			env.press()
			env.root:SetShown(false)
			env.aim._shown = false
			env.handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(env.flights[1].ok, false, "no flight into a closed window")
			AssertEq(#Agio.UI.SaleMotion.FlyingCopies(), 0, "no copy is in the air")
			AssertEq(table.concat(env.skipReasons(), ","), "no_aim", "the reason is logged once")
			AssertEq(env.enabled(), true, "Publicar comes back: the posting is settled")
		end)
	end)
end
