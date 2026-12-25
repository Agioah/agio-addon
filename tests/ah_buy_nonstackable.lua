-- Regression tests of the Auction House Buy tab for non-stackable items (issue #57).
-- These tests protect the rule that a non-stackable item is bought one auction per click: never as a commodity purchase, never
-- with a max or stack quantity, and a row's Comprar buys exactly the auction of that row. They also protect that the pre-quote
-- of a selected row is what its Comprar buys, and that Comprar selects its row without changing the purchase it makes.
-- Never delete or weaken them: a change of this rule is a new decision for the owner.
-- Owner decision (docs/spec/03 "Single-auction batch"): a middle click on such a row sets a batch like a stackable one, and while
-- that batch is active Comprar on its range buys the cheapest green auction instead of its own row. Those rules are tested in
-- tests/ah_buy_end_to_end.lua; the rules above still hold outside an active batch.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_buy_nonstackable.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Coord, BV = Agio.MODULES.BuyCoordinator, Agio.MODULES.BuyValidation
	local Purchase = Agio.AH.Purchase
	local Valid = Agio.Enums.BuyValidation

	local ITEM_ID = 2589

	local function ReadSource(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	-- Sets ahQtyUnit for fn and puts the saved value back afterwards.
	local function WithUnit(unit, fn)
		local saved = Agio.db.ahQtyUnit
		Agio.db.ahQtyUnit = unit
		local ok, err = pcall(fn)
		Agio.db.ahQtyUnit = saved
		if not ok then error(err, 0) end
	end

	-- The stack size the client reports for the item: 1 (non-stackable), 20 (stackable) or nil (not known yet).
	local function WithStackSize(size, fn)
		local info = Agio.ItemInfo
		local savedResolve, savedMax = info.Resolve, info.MaxStack
		info.Resolve = function() return size end
		info.MaxStack = function() return size end
		local ok, err = pcall(fn)
		info.Resolve, info.MaxStack = savedResolve, savedMax
		if not ok then error(err, 0) end
	end

	-- Individual auctions of one item, cheapest first: auction 42 (400) is the cheapest, auction 41 (900) is the dearer one.
	local function Auctions()
		return {
			{ isCommodity = false, itemID = ITEM_ID, auctionID = 42, price = 400, unitPrice = 400, qty = 1, hasBuyout = true },
			{ isCommodity = false, itemID = ITEM_ID, auctionID = 41, price = 900, unitPrice = 900, qty = 1, hasBuyout = true },
		}
	end

	-- Commodity rows of the same item (5 units at 100, 7 at 120).
	local function Commodities()
		return {
			{ isCommodity = true, itemID = ITEM_ID, price = 100, unitPrice = 100, qty = 5, hasBuyout = true },
			{ isCommodity = true, itemID = ITEM_ID, price = 120, unitPrice = 120, qty = 7, hasBuyout = true },
		}
	end

	-- Runs fn(env) with the buy service stubbed (the commodity quote and the single purchase are recorded), the Ask Mode
	-- presenter recording its modals, the purchase logs and toasts captured, and the player's money large enough that no
	-- wallet-share guard applies. Everything is restored afterwards.
	local function WithBuy(fn)
		local Buy = Agio.AH.Buy
		local saved = { Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity, _G.C_Timer }
		local savedPct = Agio.Config.Get("safeBuyMaxPctMarket")
		local savedMoney = Agio.Money.PlayerCopper
		local savedLog, savedNotify = Agio.Log, Agio.Kit.Notify
		local env = { calls = {}, singleQtys = {}, modals = {}, refusals = {}, toasts = {}, logs = {} }
		Buy.StartCommodity = function(_, qty)
			env.calls[#env.calls + 1] = "start:" .. tostring(qty)
			return true
		end
		Buy.ConfirmCommodity = function(_, qty)
			env.calls[#env.calls + 1] = "confirm:" .. tostring(qty)
			return true
		end
		Buy.BuySingle = function(auctionID, _, _, _, qty)
			env.calls[#env.calls + 1] = "single:" .. tostring(auctionID)
			env.singleQtys[#env.singleQtys + 1] = qty
			return true
		end
		Buy.CancelPendingCommodity = function() env.calls[#env.calls + 1] = "cancel" end
		_G.C_Timer = nil
		Agio.Money.PlayerCopper = function() return 1000000000 end
		Agio.Config.Set("ahGoblinMode", false)
		Agio.Config.Set("safeBuyMaxPctMarket", 120)
		Agio.Log = function(level, _, evt, msg, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, msg = tostring(msg or ""), data = data or {} }
		end
		Agio.Kit.Notify = function(message, kind) env.toasts[#env.toasts + 1] = { message = message, kind = kind } end
		Coord.ResetForTests()
		Coord.SetPresenter({
			ConfirmPrompt = function(prompt, onConfirm, onCancel)
				env.modals[#env.modals + 1] = { prompt = prompt, accept = onConfirm, cancel = onCancel }
				return { id = #env.modals }
			end,
			CloseConfirm = function() end,
			ShowRefusal = function(reason) env.refusals[#env.refusals + 1] = reason end,
			ShowOfferGone = function() end,
			Notify = function(severity, message) env.toasts[#env.toasts + 1] = { severity = severity, message = message } end,
			AfterPurchase = function() end,
		})
		local ok, err = pcall(fn, env)
		Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity, _G.C_Timer = saved[1], saved[2], saved[3], saved[4], saved[5]
		Agio.Config.Set("safeBuyMaxPctMarket", savedPct)
		Agio.Money.PlayerCopper = savedMoney
		Agio.Log, Agio.Kit.Notify = savedLog, savedNotify
		Coord.ResetForTests()
		if not ok then error(err, 0) end
	end

	-- ---------------------------------------------------------------------------
	-- Buy view fixture: a favourite item whose offers are the given list, one real Buy view and its Comprar buttons.
	-- ---------------------------------------------------------------------------

	-- A fake frame: records its scripts and text, and answers every other method with nothing. Font strings created by a
	-- frame are recorded in `sink`, so a test can read the quote the view paints.
	local function NewWidget(kind, sink)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		if sink then
			sink[#sink + 1] = w
		end
		return setmetatable(w, {
			__index = function(t, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				if k == "CreateTexture" or k == "CreateMaskTexture" then
					return function() return NewWidget("Texture") end
				end
				if k == "CreateFontString" then
					return function() return NewWidget("FontString", sink) end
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

	-- Builds a Buy view for the item 2589 with the given offers (in the order they are listed), the given commodity flag of the
	-- search and the given saved unit. The purchases the view hands to Purchase.Execute are captured in fx.buys.
	local function BuyFixture(offers, isComm)
		local fx = { buys = {}, sink = {}, buyButtons = {}, handlers = {} }
		local prevLists = Agio.db.shoppingLists
		local prevOffers = Agio.AH.Query.GetSearchOffers
		local prevRegister = Agio.Events.RegisterWoWEvent
		local prevFrame, prevButton, prevInline = _G.CreateFrame, Agio.Theme.Button.Create, Agio.Kit.CreateInlineNumber
		local prevNotify, prevLog = Agio.Kit.Notify, Agio.Log
		local prevTimer, prevAH = _G.C_Timer, _G.C_AuctionHouse
		Agio.db.shoppingLists = {}
		Agio.MODULES.BuyLists.AddItem(Agio.MODULES.BuyLists.FavoriteList(), ITEM_ID)
		Agio.AH.Query.GetSearchOffers = function() return offers, isComm end
		Agio.Events.RegisterWoWEvent = function(name, fn) fx.handlers[name] = fn end
		Agio.Kit.Notify = function() end
		Agio.Log = function() end
		_G.C_Timer = { After = function() end, NewTimer = function() return { Cancel = function() end } end }
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			SendSearchQuery = function() end,
			SendBrowseQuery = function() end,
			QueryOwnedAuctions = function() return true end,
		}
		_G.CreateFrame = function(kind) return NewWidget(kind, fx.sink) end
		local buyLabel = Agio.UI.OfferGrid.BuyButtonText(Agio.Enums.BuyButtonState.IDLE)
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = prevButton(parent, opts, ...)
			if type(opts) == "table" and opts.text == buyLabel and type(b) == "table" then
				fx.buyButtons[#fx.buyButtons + 1] = b
			end
			return b
		end
		Agio.Kit.CreateInlineNumber = function(...)
			local box = prevInline(...)
			if box then
				fx.qtyBox = box
			end
			return box
		end
		Agio.AH.Gate.SetAHOpen(true)
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Gate.ResetForTests()
		Agio.Events.Emit("AH_CLOSED")
		local function Restore()
			Agio.db.shoppingLists = prevLists
			Agio.AH.Query.GetSearchOffers = prevOffers
			Agio.Events.RegisterWoWEvent = prevRegister
			_G.CreateFrame, Agio.Theme.Button.Create, Agio.Kit.CreateInlineNumber = prevFrame, prevButton, prevInline
			Agio.Kit.Notify, Agio.Log = prevNotify, prevLog
			_G.C_Timer, _G.C_AuctionHouse = prevTimer, prevAH
			Agio.Events.Emit("AH_CLOSED")
		end
		local ok, root = pcall(function()
			return Agio.UI.BuyView.Create(NewWidget("Frame"), NewWidget("Frame"), function(request)
				fx.buys[#fx.buys + 1] = request
			end)
		end)
		Agio.Events.RegisterWoWEvent = prevRegister
		if not ok then
			Restore()
			error(root, 0)
		end
		fx.root, fx.restore = root, Restore
		root:Show()
		root:Refresh()
		-- Selects the item (the Buy tab opens on Categorías since D16) and shows its offers, as a player does.
		root:SelectItemById(ITEM_ID)
		fx.handlers.ITEM_SEARCH_RESULTS_UPDATED()
		return fx
	end

	-- Runs fn(fx) with a fresh Buy view; the globals of the fixture are restored even when an assertion fails.
	local function WithBuyView(offers, isComm, fn)
		local fx = BuyFixture(offers, isComm)
		local ok, err = pcall(fn, fx)
		fx.root:Hide()
		fx.restore()
		if not ok then error(err, 0) end
	end

	-- The Comprar button of the row at slot `index` (rows are drawn in the order of the offers).
	local function BuyButton(fx, index)
		local btn = fx.buyButtons[index]
		AssertTrue(btn ~= nil and btn:GetScript("OnClick") ~= nil, "a Comprar button for row " .. tostring(index))
		return btn
	end

	-- The row frame that owns a Comprar button (the frame the list draws and that takes the left click).
	local function RowOfButton(fx, btn)
		for _, w in ipairs(fx.sink) do
			if w._buy == btn then
				return w
			end
		end
		return nil
	end

	-- The quote the view paints on the selected row: its quantity and cost, or nil when no quote is shown.
	local function PaintedQuote(fx)
		local found = nil
		for _, w in ipairs(fx.sink) do
			if type(w._text) == "string" and w._text:find("|cff0CD272", 1, true) then
				found = w._text
			end
		end
		if not found then
			return nil, nil
		end
		return tonumber(found:match("|cff0CD272(%d+) ")), found
	end

	-- A readable description of the purchases a view sent, for comparing two runs.
	local function Describe(buys)
		local out = {}
		for i = 1, #buys do
			local r = buys[i]
			out[#out + 1] = table.concat({
				tostring(r.source), tostring(r.item and r.item.id), tostring(r.offer and r.offer.auctionID),
				tostring(r.offer and r.offer.isCommodity), tostring(r.offer and r.offer.price), tostring(r.qty),
			}, "|")
		end
		return table.concat(out, ";")
	end

	-- ---------------------------------------------------------------------------
	-- Rules and guards (no client)
	-- ---------------------------------------------------------------------------

	Test("Non-stackable: the single-auction rule covers a stack size of 1, and an unknown stack size with individual auctions only", function()
		local auction = Auctions()[1]
		local commodity = Commodities()[1]
		WithStackSize(1, function()
			AssertEq(BV.IsSingleAuctionRow({ id = ITEM_ID }, auction), true, "stack size 1: an individual auction is single")
			AssertEq(BV.IsSingleAuctionRow({ id = ITEM_ID }, commodity), true, "stack size 1: even a flagged commodity row is single")
		end)
		WithStackSize(nil, function()
			AssertEq(BV.IsSingleAuctionRow({ id = ITEM_ID }, auction), true, "stack size unknown: an individual auction is single")
			AssertEq(BV.IsSingleAuctionRow({ id = ITEM_ID }, commodity), false, "stack size unknown: a commodity row is not")
		end)
		WithStackSize(20, function()
			AssertEq(BV.IsSingleAuctionRow({ id = ITEM_ID }, auction), false, "stack size 20: an individual listing is a listing, not single")
			AssertEq(BV.IsSingleAuctionRow({ id = ITEM_ID }, commodity), false, "stack size 20: a commodity is not single")
		end)
	end)

	Test("Non-stackable: the guard refuses a commodity request of more than one unit on a single-auction row and nothing else", function()
		local auction, commodity = Auctions()[1], Commodities()[1]
		WithStackSize(1, function()
			AssertEq(BV.SingleAuctionRefusal({ id = ITEM_ID }, commodity, 5), "commodity_over_one", "5 units of a stack size 1 commodity are refused")
			AssertEq(BV.SingleAuctionRefusal({ id = ITEM_ID }, commodity, 1), nil, "one unit of it is allowed: one at a time")
			AssertEq(BV.SingleAuctionRefusal({ id = ITEM_ID }, auction, 3), nil, "an individual auction of it is allowed: it buys its own auction")
		end)
		WithStackSize(20, function()
			AssertEq(BV.SingleAuctionRefusal({ id = ITEM_ID }, commodity, 50), nil, "a stackable commodity is allowed")
		end)
	end)

	Test("Non-stackable: the quantity pills and the field stay hidden for a non-stackable item and for an item auction of an unknown stack size", function()
		WithStackSize(1, function()
			AssertEq(BV.ShowQuantity({ id = ITEM_ID, offers = Commodities() }), false, "stack size 1: no pills, even with commodity offers")
		end)
		WithStackSize(nil, function()
			AssertEq(BV.ShowQuantity({ id = ITEM_ID, offers = Auctions() }), false, "unknown stack size: all offers are individual auctions, no pills")
			AssertEq(BV.ShowQuantity({ id = ITEM_ID, offers = Commodities() }), true, "unknown stack size: commodity offers keep the pills")
		end)
		WithStackSize(20, function()
			AssertEq(BV.ShowQuantity({ id = ITEM_ID, offers = Commodities() }), true, "stack size 20: a stackable commodity has the pills")
		end)
	end)

	Test("Non-stackable: a stackable item's listings buy one listing per click, and its pre-quote is that listing, not the plan total", function()
		WithStackSize(20, function()
			local item = { id = ITEM_ID, name = "Lino" }
			local listings = Auctions()
			local qty, cost = BV.ClickQuote(item, listings[2], listings, "2", "stacks", listings[2].unitPrice)
			AssertEq(qty, 1, "two listings are planned, but the click buys one: its quantity")
			AssertEq(cost, 400, "and its cost is that listing's price (the cheapest of the plan)")
			local plan = BV.PlanRowPurchase(item, listings[2], listings, "2", "stacks", listings[2].unitPrice)
			AssertEq(plan.units, 2, "the plan itself still counts both listings")
		end)
	end)

	Test("Non-stackable: a commodity offer on a single-auction row is planned as one piece, never as a max", function()
		WithStackSize(1, function()
			local commodity = Commodities()[1]
			local plan = BV.PlanRowPurchase({ id = ITEM_ID }, commodity, { commodity }, "3", "max", 100)
			AssertEq(plan.units, 1, "stack size 1, commodity flag: one piece, whatever the field and the unit say")
		end)
		WithStackSize(nil, function()
			local offers = Auctions()
			local single = BV.PlanRowPurchase({ id = ITEM_ID }, offers[2], offers, "3", "max", 900)
			AssertEq(single.units, 1, "stack size unknown, individual auction: planned as its own piece")
			AssertEq(single.lots[1].offer, offers[2], "the clicked auction, never the cheapest")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The single purchase door (Purchase.Execute)
	-- ---------------------------------------------------------------------------

	Test("Non-stackable: an offer flagged commodity on a stack size 1 item is refused before any client call, with an error log", function()
		WithStackSize(1, function()
			WithBuy(function(env)
				local item = { id = ITEM_ID, key = "i:" .. ITEM_ID, name = "Arma", maxStack = 1 }
				local offer = Commodities()[1]
				local accepted = Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 5 })
				AssertEq(accepted, false, "the request is refused")
				AssertEq(#env.calls, 0, "no StartCommodity, no ConfirmCommodity, no BuySingle")
				local errors = 0
				for _, rec in ipairs(env.logs) do
					if rec.level == "error" and rec.evt == "purchase.single_auction_refused" then
						errors = errors + 1
						AssertEq(rec.data.reason, "commodity_over_one", "the log names the reason")
						AssertEq(rec.data.itemID, ITEM_ID, "the log names the item")
						AssertEq(rec.data.isCommodity, true, "the log names the offer's route")
						AssertEq(rec.data.qty, 5, "the log names the quantity")
					end
				end
				AssertEq(errors, 1, "one error log for the refusal")
				AssertEq(env.toasts[#env.toasts].kind, "error", "the player sees an error toast")
			end)
		end)
	end)

	Test("Non-stackable: Quick and Ask with qty 3 on an individual auction send exactly one single purchase, of that auction", function()
		WithStackSize(nil, function()
			for _, mode in ipairs({ { name = "Ask", goblin = false }, { name = "Quick", goblin = true } }) do
				WithBuy(function(env)
					Agio.Config.Set("ahGoblinMode", mode.goblin)
					local item = { id = ITEM_ID, key = "i:" .. ITEM_ID, name = "Arma" }
					local offer = Auctions()[2]
					Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 3 })
					if mode.goblin == false then
						AssertEq(#env.modals, 1, mode.name .. ": the Ask Mode confirmation is shown")
						AssertEq(#env.calls, 0, mode.name .. ": nothing is sent before the modal is accepted")
						env.modals[1].accept()
					else
						-- Quick: the first click only waits on the row (its Confirmar); it must not buy.
						AssertEq(#env.modals, 0, mode.name .. ": no modal, the confirmation is the row's Confirmar")
						AssertEq(#env.calls, 0, mode.name .. ": the first click does not buy")
						-- The row's Confirmar click is the second click: it sends the one purchase.
						Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 3 })
					end
					AssertEq(#env.calls, 1, mode.name .. ": exactly one purchase is sent")
					AssertEq(env.calls[1], "single:41", mode.name .. ": that row's auction, not commodity")
					AssertEq(env.singleQtys[1], 1, mode.name .. ": one piece, never the 3 asked for")
				end)
			end
		end)
	end)

	Test("Non-stackable: an item auction with quantity 5 still buys ONE piece (request, quote, plan and confirmation)", function()
		local offer = { isCommodity = false, itemID = ITEM_ID, auctionID = 44, price = 2000, unitPrice = 2000, qty = 5, hasBuyout = true, maxStack = 1 }
		local item = { id = ITEM_ID, key = "i:" .. ITEM_ID, name = "Arma", maxStack = 1 }
		WithStackSize(1, function()
			local qty, cost = BV.ClickQuote(item, offer, { offer }, "5", "max")
			AssertEq(qty, 1, "the pre-quote is one piece")
			AssertEq(cost, 2000, "at that row's whole buyout")
			local plan = BV.PlanRowPurchase(item, offer, { offer }, "5", "max")
			AssertEq(plan.units, 1, "the plan is one piece whatever the field and the saved unit say")
			AssertEq(BV.ComputeBuyQty(offer, 5, item), 1, "the coordinator computes one piece, never the row's 5")
			AssertEq(BV.ComputeBuyQty({ isCommodity = false, qty = 5, maxStack = 1 }, 5), 1, "the offer's own maxStack = 1 also gives one piece")
			WithUnit("max", function()
				WithBuyView({ offer }, nil, function(fx)
					fx.qtyBox:SetValue(5)
					BuyButton(fx, 1):GetScript("OnClick")()
					AssertEq(#fx.buys, 1, "one click, one request")
					AssertEq(fx.buys[1].offer.auctionID, 44, "for the clicked auction")
					AssertEq(fx.buys[1].qty, 1, "for one piece, not the whole row")
					AssertEq(PaintedQuote(fx), 1, "the row's quote says one piece")
				end)
			end)
			WithBuy(function(env)
				Agio.Config.Set("ahGoblinMode", false)
				Purchase.Execute({ source = "buy", item = item, offer = offer, qty = 5 })
				AssertEq(#env.modals, 1, "the Ask Mode confirmation is shown")
				AssertTrue(env.modals[1].prompt.message:find("x1", 1, true) ~= nil, "the confirmation asks for x1, not x5")
				env.modals[1].accept()
				AssertEq(env.singleQtys[1], 1, "BuySingle receives one piece, not the whole row")
			end)
		end)
	end)

	Test("Non-stackable: a commodity row with quantity 5 on a stack size 1 item is quoted and bought for ONE piece", function()
		local item = { id = ITEM_ID, key = "i:" .. ITEM_ID, name = "Arma", maxStack = 1 }
		local offer = { isCommodity = true, itemID = ITEM_ID, auctionID = 43, price = 300, unitPrice = 300, qty = 5, hasBuyout = true, maxStack = 1 }
		WithStackSize(1, function()
			local qty, cost = BV.ClickQuote(item, offer, { offer }, "5", "max")
			AssertEq(qty, 1, "the quote is one unit")
			AssertEq(cost, 300, "at its unit price")
			AssertEq(BV.ComputeBuyQty(offer, 5, item), 1, "the coordinator computes one unit")
			WithBuy(function(env)
				Agio.Config.Set("ahGoblinMode", false)
				Coord.Click(item, offer, nil, nil, 5)
				AssertEq(env.calls[#env.calls], "start:1", "the commodity quote asks for one unit, never the row's 5")
			end)
		end)
	end)

	Test("Non-stackable: an item auction of a non-stackable item in Max mode does not plan the rows above it", function()
		WithStackSize(1, function()
			WithUnit("max", function()
				local cheaper = { isCommodity = false, itemID = ITEM_ID, auctionID = 50, price = 100, unitPrice = 100, qty = 1, hasBuyout = true, maxStack = 1 }
				local clicked = { isCommodity = false, itemID = ITEM_ID, auctionID = 51, price = 900, unitPrice = 900, qty = 1, hasBuyout = true, maxStack = 1 }
				WithBuyView({ cheaper, clicked }, nil, function(fx)
					BuyButton(fx, 2):GetScript("OnClick")()
					AssertEq(#fx.buys, 1, "one click hands one request to the door")
					AssertEq(fx.buys[1].offer.auctionID, 51, "only the clicked row, never the cheaper row above")
					AssertEq(fx.buys[1].qty, 1, "one piece")
				end)
			end)
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The Buy view: one click, one request, the row's own auction
	-- ---------------------------------------------------------------------------

	Test("Non-stackable: a click on the Comprar of an individual auction sends one request for that auction, in units, max and stacks, with an empty field and with 3", function()
		for _, size in ipairs({ 1, "unknown" }) do
			WithStackSize(size ~= "unknown" and size or nil, function()
				for _, unit in ipairs({ "units", "max", "stacks" }) do
					WithUnit(unit, function()
						WithBuyView(Auctions(), nil, function(fx)
							for _, typed in ipairs({ 0, 3 }) do
								fx.buys = {}
								fx.qtyBox:SetValue(typed)
								BuyButton(fx, 2):GetScript("OnClick")()
								local label = tostring(size) .. "/" .. unit .. "/typed " .. typed
								AssertEq(#fx.buys, 1, label .. ": one click, one request")
								local r = fx.buys[1]
								AssertEq(r.offer.auctionID, 41, label .. ": the request is for the clicked row's auction")
								AssertEq(r.offer.isCommodity, false, label .. ": never a commodity purchase")
								AssertEq(r.qty, 1, label .. ": the quantity is the auction's own")
								AssertEq(r.source, "buy", label .. ": sent from the Buy tab")
							end
						end)
					end)
				end
			end)
		end
	end)

	Test("Non-stackable: an offer flagged commodity on a stack size 1 item reaches Purchase.Execute for one unit, never more", function()
		WithStackSize(1, function()
			WithUnit("max", function()
				local flagged = { { isCommodity = true, itemID = ITEM_ID, auctionID = 43, price = 1500, unitPrice = 300, qty = 5, hasBuyout = true } }
				WithBuyView(flagged, nil, function(fx)
					BuyButton(fx, 1):GetScript("OnClick")()
					AssertEq(#fx.buys, 1, "the view hands the row to the door")
					AssertEq(fx.buys[1].offer.isCommodity, true, "with the flagged route")
					AssertTrue((tonumber(fx.buys[1].qty) or 1) <= 1, "for one unit, whatever the Max unit says")
					WithBuy(function(env)
						local request = {}
						for k, v in pairs(fx.buys[1]) do request[k] = v end
						request.qty = 4
						AssertEq(Purchase.Execute(request), false, "the door refuses more than one unit of it")
						AssertEq(#env.calls, 0, "no client call")
					end)
				end)
			end)
		end)
	end)

	Test("Non-stackable: a stackable item's listings in stacks mode: the pre-quote equals what the click buys", function()
		WithStackSize(20, function()
			WithUnit("stacks", function()
				WithBuyView(Auctions(), nil, function(fx)
					fx.qtyBox:SetValue(2)
					local btn = BuyButton(fx, 2)
					btn:GetScript("OnClick")()
					AssertEq(#fx.buys, 1, "one click sends one listing")
					local r = fx.buys[1]
					local quoted = PaintedQuote(fx)
					AssertEq(quoted, r.qty, "the quoted quantity is the listing the click buys (not the two of the plan)")
					AssertTrue(select(2, PaintedQuote(fx)):find(Agio.Money.FormatCompact(r.offer.price), 1, true) ~= nil,
						"and the quoted cost is that listing's price")
				end)
			end)
		end)
	end)

	Test("Non-stackable: Comprar without a previous left click sends the same requests as with one, and selects its row", function()
		WithStackSize(1, function()
			WithUnit("units", function()
				local withoutClick, withClick
				WithBuyView(Auctions(), nil, function(fx)
					BuyButton(fx, 2):GetScript("OnClick")()
					withoutClick = Describe(fx.buys)
					AssertEq(PaintedQuote(fx), 1, "the row is selected: its quote shows after Comprar, with no left click before")
				end)
				WithBuyView(Auctions(), nil, function(fx)
					local row = RowOfButton(fx, BuyButton(fx, 2))
					AssertTrue(row ~= nil and row._scripts.OnClick ~= nil, "the row of the Comprar button takes a click")
					row:GetScript("OnClick")(nil, "LeftButton")
					fx.buys = {}
					BuyButton(fx, 2):GetScript("OnClick")()
					withClick = Describe(fx.buys)
				end)
				AssertEq(withoutClick, withClick, "the request sequence is the same with and without a previous left click")
			end)
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- Source guards
	-- ---------------------------------------------------------------------------

	Test("Non-stackable: the Comprar handler renders the offers only after its purchase call, and selects its row first", function()
		local src = ReadSource("Agio_AH/UI/BuyView.lua")
		local purchaseAt = src:find("local function buyRowClick()", 1, true)
		local handlerAt = src:find('row._buy:SetScript("OnClick"', purchaseAt or 1, true)
		AssertTrue(purchaseAt ~= nil and handlerAt ~= nil and purchaseAt < handlerAt, "the purchase body comes before its handler")
		local body = src:sub(purchaseAt, handlerAt - 1)
		AssertTrue(body:find("executePurchase(", 1, true) ~= nil, "the purchase body calls executePurchase")
		AssertTrue(body:find("RenderOffers()", 1, true) == nil, "the purchase body never renders the offers before the call")
		local handler = src:sub(handlerAt, handlerAt + 700)
		local selectAt = handler:find("leftHighlight = offer", 1, true)
		local callAt = handler:find("buyRowClick()", 1, true)
		local renderAt = handler:find("RenderOffers()", 1, true)
		AssertTrue(selectAt ~= nil and callAt ~= nil and renderAt ~= nil, "the handler selects, purchases and renders")
		AssertTrue(selectAt < callAt, "the row is selected before the purchase")
		AssertTrue(callAt < renderAt, "RenderOffers() comes after the purchase call")
	end)

	Test("Non-stackable: the Buy tab routes a single-auction row through the exact-row branch, never the plan", function()
		local src = ReadSource("Agio_AH/UI/BuyView.lua")
		AssertTrue(src:find("local singleRow = BV.IsSingleAuctionRow(selectedItem, offer)", 1, true) ~= nil,
			"the click's exact-row branch uses IsSingleAuctionRow")
		AssertTrue(src:find("local rowQty = singleRow and 1 or (offer.qty or 1)", 1, true) ~= nil,
			"a single-auction row always sends one piece, never the offer's quantity")
		AssertTrue(src:find("BV.ClickQuote(selectedItem, offer, offers, wanted, unit, ceiling)", 1, true) ~= nil,
			"the pre-quote is the click's quote")
	end)
end
