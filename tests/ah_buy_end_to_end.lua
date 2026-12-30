-- End-to-end tests of the Auction House Buy tab (issue #75): the real BuyView, the real Purchase.Execute, the real Query and the
-- real buy service run against a deterministic fake client. The client is the only thing faked: C_AuctionHouse (a small fake
-- auction house: item auctions and commodity rows, nothing random), C_Timer (captured; only the reload timer is run, by the test),
-- GetTime, CreateFrame (the widgets), the player's money, the stack sizes the client reports, and the confirmation surface (the
-- presenter of BuyCoordinator). Agio.AH.Buy, Agio.AH.Query, BuyCoordinator, BuyValidation and Purchase are never stubbed. The
-- client's answers are delivered through their named handlers (Buy.OnItemPurchaseCompleted, Buy.HandleCommodityPrice,
-- Buy.OnCommodityPurchaseSucceeded) and through the search events. WithClient restores every global even when a test fails.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_buy_end_to_end.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Coord = Agio.MODULES.BuyCoordinator
	local Buy = Agio.AH.Buy
	local Gate = Agio.AH.Gate
	local Events = Agio.Events
	local Enums = Agio.Enums

	local ITEM = 2589 -- a non-stackable weapon: item auctions
	local LISTING = 2592 -- a stackable item: its own listings (item auctions)
	local COMM = 2600 -- a stackable commodity
	local COMM_OTHER = 2603 -- another stackable commodity: selecting it empties the field
	local UNKNOWN = false -- the client and the catalog do not know the stack size

	local MODES = { { name = "Ask Mode", goblin = false }, { name = "Quick", goblin = true } }

	-- ---------------------------------------------------------------------------
	-- The fake auction house
	-- ---------------------------------------------------------------------------

	-- Rows are plain tables. PlaceBid takes one piece off an item auction, or the whole row of a listing (`listing`), and
	-- records every call; a bid for another auction or another amount is refused and recorded as not accepted. A commodity
	-- purchase takes its units cheapest first. Nothing answers by itself.
	local function NewAuctionHouse()
		local ah = { auctions = {}, commodities = {}, bids = {}, starts = {}, confirms = {}, searches = {} }

		function ah.AddAuction(itemID, auctionID, quantity, buyout, listing)
			ah.auctions[#ah.auctions + 1] = {
				itemID = itemID, auctionID = auctionID, quantity = quantity, buyoutAmount = buyout, listing = listing == true,
			}
		end

		function ah.AddCommodity(itemID, unitPrice, quantity)
			ah.commodities[#ah.commodities + 1] = { itemID = itemID, unitPrice = unitPrice, quantity = quantity }
		end

		function ah.Auction(auctionID)
			for _, row in ipairs(ah.auctions) do
				if row.auctionID == auctionID then
					return row
				end
			end
			return nil
		end

		function ah.RemoveAuction(auctionID)
			for i = #ah.auctions, 1, -1 do
				if ah.auctions[i].auctionID == auctionID then
					table.remove(ah.auctions, i)
				end
			end
		end

		-- The item's rows as the client lists them: cheapest first, ties by auctionID; a row with no quantity is gone.
		function ah.Auctions(itemID)
			local out = {}
			for _, row in ipairs(ah.auctions) do
				if row.itemID == itemID and row.quantity > 0 then
					out[#out + 1] = row
				end
			end
			table.sort(out, function(a, b)
				if a.buyoutAmount ~= b.buyoutAmount then
					return a.buyoutAmount < b.buyoutAmount
				end
				return a.auctionID < b.auctionID
			end)
			return out
		end

		function ah.CommodityRows(itemID)
			local out = {}
			for _, row in ipairs(ah.commodities) do
				if row.itemID == itemID and row.quantity > 0 then
					out[#out + 1] = row
				end
			end
			table.sort(out, function(a, b) return a.unitPrice < b.unitPrice end)
			return out
		end

		function ah.Units(itemID)
			local n = 0
			for _, row in ipairs(ah.CommodityRows(itemID)) do
				n = n + row.quantity
			end
			return n
		end

		-- What `qty` units cost bought cheapest first: the highest unit price used and the total. nil when not on sale.
		function ah.Quote(itemID, qty)
			local left, total, unit = qty, 0, 0
			for _, row in ipairs(ah.CommodityRows(itemID)) do
				if left <= 0 then
					break
				end
				local take = math.min(left, row.quantity)
				total = total + take * row.unitPrice
				unit = math.max(unit, row.unitPrice)
				left = left - take
			end
			if left > 0 then
				return nil
			end
			return unit, total
		end

		function ah.Take(itemID, qty)
			local left = qty
			for _, row in ipairs(ah.CommodityRows(itemID)) do
				if left <= 0 then
					break
				end
				local take = math.min(left, row.quantity)
				row.quantity = row.quantity - take
				left = left - take
			end
		end

		return ah
	end

	-- The client's C_AuctionHouse for the fake: the reads the views and the service make, and the purchase calls.
	local function ClientOf(ah)
		return {
			IsThrottledMessageSystemReady = function() return true end,
			SendSearchQuery = function(itemKey)
				ah.searches[#ah.searches + 1] = itemKey and itemKey.itemID
				return true
			end,
			SendBrowseQuery = function() return true end,
			SearchForItemKeys = function() return true end,
			QueryOwnedAuctions = function() return true end,
			GetNumOwnedAuctions = function() return 0 end,
			GetNumItemSearchResults = function(itemKey) return #ah.Auctions(itemKey.itemID) end,
			GetItemSearchResultInfo = function(itemKey, index)
				local row = ah.Auctions(itemKey.itemID)[index]
				if not row then
					return nil
				end
				return {
					auctionID = row.auctionID, quantity = row.quantity, buyoutAmount = row.buyoutAmount,
					-- The row's own item key: its level is the variant (a row of another level is another variant).
					itemKey = { itemID = row.itemID, itemLevel = row.level or 100, itemSuffix = 0 },
					containsOwnerItem = row.mine == true, owners = { "Vendedor" },
				}
			end,
			GetNumCommoditySearchResults = function(itemID) return #ah.CommodityRows(itemID) end,
			GetCommoditySearchResultInfo = function(itemID, index)
				local row = ah.CommodityRows(itemID)[index]
				if not row then
					return nil
				end
				return {
					unitPrice = row.unitPrice, quantity = row.quantity, numOwnerItems = 0,
					containsOwnerItem = false, totalNumberOfOwners = 1,
				}
			end,
			PlaceBid = function(auctionID, amount)
				local row = ah.Auction(auctionID)
				local ok = row ~= nil and row.quantity > 0 and row.buyoutAmount == amount
				ah.bids[#ah.bids + 1] = { auctionID = auctionID, amount = amount, accepted = ok }
				if not ok then
					return false
				end
				if row.listing then
					ah.RemoveAuction(auctionID)
				else
					row.quantity = row.quantity - 1
				end
				return true
			end,
			StartCommoditiesPurchase = function(itemID, qty)
				ah.starts[#ah.starts + 1] = { itemID = itemID, qty = qty }
				return ah.Quote(itemID, qty) ~= nil
			end,
			ConfirmCommoditiesPurchase = function(itemID, qty)
				local ok = ah.Quote(itemID, qty) ~= nil
				ah.confirms[#ah.confirms + 1] = { itemID = itemID, qty = qty, accepted = ok }
				if ok then
					ah.Take(itemID, qty)
				end
				return ok
			end,
		}
	end

	-- ---------------------------------------------------------------------------
	-- Widgets: a fake frame that records its scripts and text and answers every other method with nothing
	-- ---------------------------------------------------------------------------

	local function NewWidget(kind, sink)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		if sink then
			sink[#sink + 1] = w
		end
		return setmetatable(w, {
			__index = function(_, k)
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

	-- ---------------------------------------------------------------------------
	-- The client set up for one test
	-- ---------------------------------------------------------------------------

	-- The scenario running now: the purchases, refusals and logs of the run are recorded in it.
	local active = nil

	-- The completed purchases of the run, as Accounting receives them (AH_BUY_COMPLETED).
	Events.On(Agio.Contracts.EVENTS.AH_BUY_COMPLETED, function(buy)
		if active then
			active.completed[#active.completed + 1] = buy
		end
	end)

	-- The stack size the client reports for an item: `sizes[itemID]`, nil when the size is UNKNOWN (false).
	local function SizeOf(sizes, source)
		local id = nil
		if type(source) == "number" then
			id = source
		elseif type(source) == "table" then
			id = tonumber(source.itemID) or tonumber(source.id)
		elseif type(source) == "string" then
			id = tonumber(source:match("^i:(%d+)$"))
		end
		local size = id and sizes[id] or nil
		return size or nil
	end

	-- Runs fn(env) with the fake client: opts.goblin (Quick), opts.unit ("units" | "max" | "stacks") and opts.sizes
	-- ({ [itemID] = size or UNKNOWN }). Every global and setting it changes is restored afterwards, even when fn fails.
	local function WithClient(opts, fn)
		local ah = NewAuctionHouse()
		local info = Agio.ItemInfo
		local env = {
			ah = ah, goblin = opts.goblin == true, sizes = opts.sizes or {}, sink = {}, fx = { buyButtons = {} },
			modals = {}, refusals = {}, toasts = {}, logs = {}, completed = {}, timers = {}, views = {},
		}
		local saved = {
			client = _G.C_AuctionHouse, timer = _G.C_Timer, getTime = _G.GetTime, createFrame = _G.CreateFrame,
			log = Agio.Log, notify = Agio.Kit.Notify, inline = Agio.Kit.CreateInlineNumber, catalogGet = Agio.ItemCatalog.Get,
			segmented = Agio.Kit.CreateSegmented, button = Agio.Theme.Button.Create,
			money = Agio.Money.PlayerCopper, resolve = info.Resolve, maxStack = info.MaxStack,
			recordBuy = Agio.Accounting and Agio.Accounting.RecordBuy,
			goblin = Agio.Config.Get("ahGoblinMode"), unit = Agio.Config.Get("ahQtyUnit"),
			safe = Agio.Config.Get("safeBuyMaxPctMarket"), latest = Agio.db and Agio.db.latestPrices,
		}
		local buyLabel = Agio.UI.OfferGrid.BuyButtonText(Enums.BuyButtonState.IDLE)
		-- A new visit starts with no answer read before, and with no latest price of an earlier scenario (the prices the
		-- answers record). The saved table is put back afterwards.
		Agio.AH.Query.ForgetAnswers()
		if Agio.db then
			Agio.db.latestPrices = nil
		end

		active = env
		_G.C_AuctionHouse = ClientOf(ah)
		_G.C_Timer = {
			After = function(sec, fn) env.timers[#env.timers + 1] = { delay = sec, fn = fn } end,
			NewTimer = function() return { Cancel = function() end } end,
		}
		_G.GetTime = function() return 1000 end
		_G.CreateFrame = function(kind) return NewWidget(kind, env.sink) end
		Agio.Log = function(level, _, evt, msg, data)
			env.logs[#env.logs + 1] = { level = level, evt = evt, msg = tostring(msg or ""), data = data or {} }
		end
		Agio.Kit.Notify = function(message, kind) env.toasts[#env.toasts + 1] = { message = message, kind = kind } end
		Agio.Money.PlayerCopper = function() return 1000000000 end
		info.Resolve = function(source) return SizeOf(env.sizes, source) end
		-- The catalog answers first (ItemInfo.MaxStack): opts.catalog is what it knows, nothing else. The client (sizes) is the fallback.
		local catalogSizes = opts.catalog or {}
		Agio.ItemCatalog.Get = function(source)
			local size = SizeOf(catalogSizes, source)
			return size and { maxStack = size } or nil
		end
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = function() end
		end
		Agio.Config.Set("ahGoblinMode", env.goblin)
		Agio.Config.Set("ahQtyUnit", opts.unit or "units")
		Agio.Config.Set("safeBuyMaxPctMarket", 120)
		Agio.Kit.CreateInlineNumber = function(...)
			local box = saved.inline(...)
			if box then
				env.fx.qty = box
			end
			return box
		end
		Agio.Kit.CreateSegmented = function(...)
			local seg = saved.segmented(...)
			if seg then
				env.fx.selector = seg
			end
			return seg
		end
		Agio.Theme.Button.Create = function(parent, bopts, ...)
			local b = saved.button(parent, bopts, ...)
			if type(bopts) == "table" and bopts.text == buyLabel and type(b) == "table" then
				env.fx.buyButtons[#env.fx.buyButtons + 1] = b
			end
			return b
		end

		-- The confirmation surface: the Ask Mode prompts are recorded and the test accepts or cancels them.
		Coord.ResetForTests()
		Coord.SetPresenter({
			ConfirmPrompt = function(prompt, onConfirm, onCancel)
				env.modals[#env.modals + 1] = { prompt = prompt, accept = onConfirm, cancel = onCancel }
				return { id = #env.modals }
			end,
			CloseConfirm = function() end,
			ShowRefusal = function(reason) env.refusals[#env.refusals + 1] = reason end,
			ShowOfferGone = function() env.offerGone = (env.offerGone or 0) + 1 end,
			Notify = function(severity, message) env.toasts[#env.toasts + 1] = { severity = severity, message = message } end,
			AfterPurchase = function() end,
		})
		Gate.SetAHOpen(true)
		Gate.SetStateForTests(nil, false)
		Gate.ResetForTests()

		local ok, err = pcall(fn, env)

		for i = 1, #env.views do
			env.views[i]:Hide()
		end
		Events.Emit("AH_CLOSED")
		Gate.ResetForTests()
		active = nil
		_G.C_AuctionHouse, _G.C_Timer, _G.GetTime, _G.CreateFrame = saved.client, saved.timer, saved.getTime, saved.createFrame
		Agio.Log, Agio.Kit.Notify = saved.log, saved.notify
		Agio.Kit.CreateInlineNumber, Agio.Kit.CreateSegmented, Agio.Theme.Button.Create = saved.inline, saved.segmented, saved.button
		Agio.Money.PlayerCopper = saved.money
		info.Resolve, info.MaxStack = saved.resolve, saved.maxStack
		Agio.ItemCatalog.Get = saved.catalogGet
		if Agio.db then
			Agio.db.latestPrices = saved.latest
		end
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = saved.recordBuy
		end
		Agio.Config.Set("ahGoblinMode", saved.goblin == true)
		Agio.Config.Set("ahQtyUnit", saved.unit or "units")
		Agio.Config.Set("safeBuyMaxPctMarket", saved.safe or 120)
		Coord.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- ---------------------------------------------------------------------------
	-- The view and the client's answers
	-- ---------------------------------------------------------------------------

	local Answer -- forward declaration: delivers the search answer of an item (defined below)

	-- Builds the real Buy view with the real Purchase.Execute as its executor, shows it and selects the item as a click does.
	local function OpenView(env, itemID, unanswered)
		local root = Agio.UI.BuyView.Create(NewWidget("Frame", env.sink), NewWidget("Frame", env.sink), Agio.AH.Purchase.Execute)
		env.views[#env.views + 1] = root
		env.root = root
		root:Show()
		root:Refresh()
		root:SelectItemById(itemID)
		if not unanswered then
			Answer(env, itemID)
		end
	end

	-- The search answer of the item, as the client sends it: the commodity event for a commodity, the item event otherwise.
	Answer = function(env, itemID)
		if #env.ah.CommodityRows(itemID) > 0 then
			Events.FireWoWEventForTests("COMMODITY_SEARCH_RESULTS_UPDATED", itemID)
		else
			Events.FireWoWEventForTests("ITEM_SEARCH_RESULTS_UPDATED", { itemID = itemID })
		end
	end

	-- Runs the reload timers that are due (the coalescing window has passed): each one sends one search. Returns how many ran.
	local function RunReloads(env)
		local due, kept = {}, {}
		for _, t in ipairs(env.timers) do
			if t.delay == Buy.RELOAD_DELAY_SEC then
				due[#due + 1] = t.fn
			else
				kept[#kept + 1] = t
			end
		end
		env.timers = kept
		for _, fn in ipairs(due) do
			fn()
		end
		return #due
	end

	-- The list after a purchase: the reload runs and its answer arrives, so the rows and their quantities are read again.
	-- Returns how many searches of the item the reload sent (the timers of earlier views are run too, and they send none).
	local function Refresh(env, itemID)
		local before = #env.ah.searches
		RunReloads(env)
		local sent = 0
		for i = before + 1, #env.ah.searches do
			if env.ah.searches[i] == itemID then
				sent = sent + 1
			end
		end
		Answer(env, itemID)
		return sent
	end

	-- The reload timers without the client's answer: how many searches of the item they send.
	local function RunSearches(env, itemID)
		local before, sent = #env.ah.searches, 0
		RunReloads(env)
		for i = before + 1, #env.ah.searches do
			if env.ah.searches[i] == itemID then
				sent = sent + 1
			end
		end
		return sent
	end

	local function Qty(env)
		return env.fx.qty:GetValue()
	end

	local function SetQty(env, n)
		env.fx.qty:SetValue(n)
	end

	-- The Comprar of row `index` (rows are drawn in the order of the offers, the cheapest first).
	local function Comprar(env, index)
		local btn = env.fx.buyButtons[index]
		AssertTrue(btn ~= nil and btn:GetScript("OnClick") ~= nil, "a Comprar button for row " .. tostring(index))
		btn:GetScript("OnClick")()
	end

	-- The row frame that owns a Comprar button (the frame that takes the mouse clicks of the row).
	local function RowOf(env, index)
		local btn = env.fx.buyButtons[index]
		for _, w in ipairs(env.sink) do
			if w._buy == btn then
				return w
			end
		end
		return nil
	end

	-- A middle click on row `index` (the profit batch of Buy).
	local function MiddleClick(env, index)
		local row = RowOf(env, index)
		AssertTrue(row ~= nil and row:GetScript("OnClick") ~= nil, "the row " .. tostring(index) .. " takes a click")
		row:GetScript("OnClick")(nil, "MiddleButton")
	end

	-- A commodity quote: the server answers StartCommoditiesPurchase with the live price of the quantity asked.
	local function DeliverQuote(env, startsBefore)
		local starts = env.ah.starts
		if #starts > startsBefore then
			local s = starts[#starts]
			local unit, total = env.ah.Quote(s.itemID, s.qty)
			if unit then
				Buy.HandleCommodityPrice(unit, total, s.qty)
			end
		end
	end

	-- The server's answer to what was sent since `p`: a bid is completed by its auction, a confirmed commodity by its result.
	local function DeliverAnswer(env, p)
		for i = p.bids + 1, #env.ah.bids do
			if env.ah.bids[i].accepted then
				Buy.OnItemPurchaseCompleted(env.ah.bids[i].auctionID)
			end
		end
		for i = p.confirms + 1, #env.ah.confirms do
			if env.ah.confirms[i].accepted then
				Buy.OnCommodityPurchaseSucceeded()
			end
		end
	end

	-- The first click of a purchase of row `index`, as the player makes it. Ask Mode: the click asks for the confirmation.
	-- Quick: the click waits on the row for its Confirmar. Returns the counts that DeliverAnswer and FinishPurchase need.
	local function StartPurchase(env, index)
		local p = {
			modals = #env.modals, starts = #env.ah.starts, bids = #env.ah.bids, confirms = #env.ah.confirms,
		}
		Comprar(env, index)
		DeliverQuote(env, p.starts)
		if not env.goblin then
			AssertEq(#env.modals, p.modals + 1, "Ask Mode: the click opens one confirmation")
		end
		AssertEq(#env.ah.bids, p.bids, "the first click sends no PlaceBid")
		return p
	end

	-- The confirmation: Ask Mode accepts the prompt, Quick clicks the same row again. Then the client answers.
	local function FinishPurchase(env, index, p)
		if env.goblin then
			Comprar(env, index)
		else
			env.modals[#env.modals].accept()
		end
		DeliverAnswer(env, p)
	end

	local function Buy_(env, index)
		FinishPurchase(env, index, StartPurchase(env, index))
	end

	-- Seeds the commodity rows of COMM: 60 units at 100 and 60 at 120 (cheapest first).
	local function SeedCommodity(ah)
		ah.AddCommodity(COMM, 100, 60)
		ah.AddCommodity(COMM, 120, 60)
	end

	-- ---------------------------------------------------------------------------
	-- Item auctions (non-stackable and unknown stack size)
	-- ---------------------------------------------------------------------------

	Test("Buy end to end: a non-stackable row is bought as one piece of its own auction, for quantity 1 and 5, in Ask Mode and in Quick", function()
		for _, mode in ipairs(MODES) do
			for _, qty in ipairs({ 1, 5 }) do
				local label = mode.name .. ", quantity " .. qty
				WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
					env.ah.AddAuction(ITEM, 42, 1, 400, false)
					env.ah.AddAuction(ITEM, 41, qty, 900, false)
					OpenView(env, ITEM)
					Buy_(env, 2)
					AssertEq(#env.ah.bids, 1, label .. ": exactly one PlaceBid")
					AssertEq(env.ah.bids[1].auctionID, 41, label .. ": the row clicked, the dearer one, never the cheapest")
					AssertEq(env.ah.bids[1].amount, 900, label .. ": its exact buyout")
					AssertEq(#env.completed, 1, label .. ": the purchase completes")
					AssertEq(env.completed[1].qty, 1, label .. ": accounting says one piece")
					AssertEq(env.ah.Auction(41).quantity, qty - 1, label .. ": one piece left the row")
					AssertEq(env.ah.Auction(42).quantity, 1, label .. ": the cheapest row is untouched")
				end)
			end
		end
	end)

	Test("Buy end to end: an item auction of an unknown stack size is bought as one piece of its own auction, for quantity 1 and 5, in Ask Mode and in Quick", function()
		for _, mode in ipairs(MODES) do
			for _, qty in ipairs({ 1, 5 }) do
				local label = mode.name .. ", unknown size, quantity " .. qty
				WithClient({ goblin = mode.goblin, sizes = { [ITEM] = UNKNOWN } }, function(env)
					-- The rows are listed by their price per unit (buyout / quantity here): 41 is the second row in both cases.
					env.ah.AddAuction(ITEM, 42, 1, 400, false)
					env.ah.AddAuction(ITEM, 41, qty, qty == 1 and 900 or 2500, false)
					OpenView(env, ITEM)
					Buy_(env, 2)
					AssertEq(#env.ah.bids, 1, label .. ": exactly one PlaceBid")
					AssertEq(env.ah.bids[1].auctionID, 41, label .. ": that row's auction")
					AssertEq(env.ah.bids[1].amount, qty == 1 and 900 or 2500, label .. ": its exact buyout")
					AssertEq(env.completed[1] and env.completed[1].qty, 1, label .. ": accounting says one piece")
				end)
			end
		end
	end)

	Test("Buy end to end: a stackable item's own listing of quantity 5 is one PlaceBid for 5 units", function()
		for _, mode in ipairs(MODES) do
			local label = mode.name .. ", listing"
			WithClient({ goblin = mode.goblin, sizes = { [LISTING] = 20 } }, function(env)
				-- Listed by price per unit: 51 costs 200 a unit (1000 for 5), 52 costs 250 (500 for 2), so 51 is the first row.
				env.ah.AddAuction(LISTING, 52, 2, 500, true)
				env.ah.AddAuction(LISTING, 51, 5, 1000, true)
				OpenView(env, LISTING)
				Buy_(env, 1)
				AssertEq(#env.ah.bids, 1, label .. ": one PlaceBid")
				AssertEq(env.ah.bids[1].auctionID, 51, label .. ": that listing")
				AssertEq(env.ah.bids[1].amount, 1000, label .. ": its exact buyout")
				AssertEq(#env.completed, 1, label .. ": the purchase completes")
				AssertEq(env.completed[1].qty, 5, label .. ": 5 units recorded")
				AssertEq(env.ah.Auction(51), nil, label .. ": the listing is gone")
			end)
		end
	end)

	Test("Buy end to end: buying twice in a row from the same quantity 5 row, with the results refreshed between them, takes one piece each time", function()
		for _, mode in ipairs(MODES) do
			local label = mode.name .. ", quantity 5 twice"
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				env.ah.AddAuction(ITEM, 42, 1, 400, false)
				env.ah.AddAuction(ITEM, 41, 5, 900, false)
				OpenView(env, ITEM)
				Buy_(env, 2)
				AssertEq(Refresh(env, ITEM), 1, label .. ": one search of the item after the first purchase")
				AssertEq(env.ah.Auction(41).quantity, 4, label .. ": the row now holds 4")
				Buy_(env, 2)
				AssertEq(#env.ah.bids, 2, label .. ": two PlaceBids")
				AssertEq(env.ah.bids[2].auctionID, 41, label .. ": the same auction again")
				AssertEq(env.ah.bids[2].amount, 900, label .. ": its exact buyout")
				AssertEq(#env.completed, 2, label .. ": both complete")
				AssertEq(env.completed[2].qty, 1, label .. ": one piece the second time too")
				AssertEq(env.ah.Auction(41).quantity, 3, label .. ": three left")
				AssertEq(#env.refusals, 0, label .. ": no refusal")
			end)
		end
	end)

	Test("Buy end to end: a row that changed between the click and the confirmation (quantity, buyout or gone) sends no PlaceBid and gives one refusal", function()
		for _, mode in ipairs(MODES) do
			for _, change in ipairs({ "quantity", "buyout", "gone" }) do
				local label = mode.name .. ", changed: " .. change
				WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
					env.ah.AddAuction(ITEM, 42, 1, 400, false)
					env.ah.AddAuction(ITEM, 41, 1, 900, false)
					OpenView(env, ITEM)
					local p = StartPurchase(env, 2)
					if change == "quantity" then
						env.ah.Auction(41).quantity = 5
					elseif change == "buyout" then
						env.ah.Auction(41).buyoutAmount = 950
					else
						env.ah.RemoveAuction(41)
					end
					FinishPurchase(env, 2, p)
					AssertEq(#env.ah.bids, 0, label .. ": no PlaceBid at all")
					AssertEq(#env.completed, 0, label .. ": nothing completes")
					AssertEq(#env.refusals, 1, label .. ": one refusal")
				end)
			end
		end
	end)

	-- ---------------------------------------------------------------------------
	-- Commodities: the typed quantity and the middle-click batch
	-- ---------------------------------------------------------------------------

	Test("Buy end to end: a typed quantity stays after a completed purchase and after the reload, in units and in stacks, and serves a second purchase", function()
		for _, mode in ipairs(MODES) do
			for _, unit in ipairs({ "units", "stacks" }) do
				local label = mode.name .. ", " .. unit
				local typed = unit == "stacks" and 1 or 5
				local bought = unit == "stacks" and 20 or 5
				WithClient({ goblin = mode.goblin, unit = unit, sizes = { [COMM] = 20 } }, function(env)
					SeedCommodity(env.ah)
					OpenView(env, COMM)
					SetQty(env, typed)
					Buy_(env, 1)
					AssertEq(#env.completed, 1, label .. ": the purchase completes")
					AssertEq(env.completed[1].qty, bought, label .. ": the units bought")
					AssertEq(Qty(env), typed, label .. ": the field keeps its number after the purchase")
					AssertEq(Refresh(env, COMM), 1, label .. ": one search of the item after the purchase")
					AssertEq(Qty(env), typed, label .. ": and after the reload")
					Buy_(env, 1)
					AssertEq(#env.completed, 2, label .. ": a second purchase of the same quantity completes")
					AssertEq(env.completed[2].qty, bought, label .. ": the same quantity again")
					AssertEq(Qty(env), typed, label .. ": the field still holds it")
					AssertEq(env.ah.Units(COMM), 120 - 2 * bought, label .. ": the server took both")
				end)
			end
		end
	end)

	Test("Buy end to end: a quantity written by a middle-click batch stays after a completed purchase and after the reload", function()
		for _, mode in ipairs(MODES) do
			for _, unit in ipairs({ "units", "stacks" }) do
				local label = mode.name .. ", " .. unit
				WithClient({ goblin = mode.goblin, unit = unit, sizes = { [COMM] = 20 } }, function(env)
					SeedCommodity(env.ah)
					OpenView(env, COMM)
					MiddleClick(env, 2)
					local written = Qty(env)
					-- The batch is the 60 units of row 1: 60 in units, 3 stacks of 20 in stacks.
					AssertEq(written, unit == "stacks" and 3 or 60, label .. ": the batch writes its number in the field's unit")
					Buy_(env, 2)
					AssertEq(#env.completed, 1, label .. ": the batch purchase completes")
					AssertEq(Qty(env), written, label .. ": the field keeps the batch's number")
					Refresh(env, COMM)
					-- After the reload the number is never above the units on sale: 60 units are 3 stacks.
					local onSale = unit == "stacks" and 3 or 60
					AssertEq(Qty(env), math.min(written, onSale), label .. ": and after the reload, at most the units on sale")
				end)
			end
		end
	end)

	Test("Buy end to end: selecting another item empties the quantity field, and closing the Auction House empties it too", function()
		for _, unit in ipairs({ "units", "stacks" }) do
			local empty = unit == "stacks" and 1 or 0
			WithClient({ unit = unit, sizes = { [COMM] = 20, [COMM_OTHER] = 20 } }, function(env)
				SeedCommodity(env.ah)
				env.ah.AddCommodity(COMM_OTHER, 200, 60)
				OpenView(env, COMM)
				SetQty(env, unit == "stacks" and 2 or 5)
				env.root:SelectItemById(COMM_OTHER)
				Answer(env, COMM_OTHER)
				-- Units empty to 0. In stacks the view's own default (1) is read before the item's answer, when it is not yet
				-- known to be a commodity. The typed number is gone either way.
				if unit == "units" then
					AssertEq(Qty(env), 0, unit .. ": another item empties the field")
				else
					AssertTrue(Qty(env) ~= 2, unit .. ": another item empties the field")
				end
				SetQty(env, unit == "stacks" and 2 or 5)
				env.root:SelectItemById(COMM)
				Answer(env, COMM)
				AssertTrue(Qty(env) ~= 2, unit .. ": back to the first item, not the typed number")
				SetQty(env, unit == "stacks" and 2 or 5)
				Events.FireWoWEventForTests("AUCTION_HOUSE_CLOSED")
				AssertEq(Qty(env), 0, unit .. ": closing the Auction House empties it")
			end)
		end
	end)

	-- ---------------------------------------------------------------------------
	-- Middle click on a single-auction row (non-stackable items): the batch greens the rows, and a Comprar inside its range buys
	-- the cheapest green auction (owner rule, docs/spec/03 "Single-auction batch")
	-- ---------------------------------------------------------------------------

	-- The rows of the batch scenarios, one piece each, listed by buyout (the unit price of a non-stackable row). Against the
	-- target 1000 the resale net is 850 at 15 % and 950 at 5 %: 100, 300 and 500 are green, 2000 is dearer and outside the range.
	local function SeedBatchRows(env)
		env.ah.AddAuction(ITEM, 801, 1, 100, false)
		env.ah.AddAuction(ITEM, 802, 1, 300, false)
		env.ah.AddAuction(ITEM, 803, 1, 500, false)
		env.ah.AddAuction(ITEM, 804, 1, 1000, false)
		env.ah.AddAuction(ITEM, 805, 1, 2000, false)
	end

	-- The position of the row listed at `buyout` in the item's list (the view's rows are drawn in this order).
	local function RowAt(env, buyout)
		local rows = env.ah.Auctions(ITEM)
		for i, row in ipairs(rows) do
			if row.buyoutAmount == buyout then
				return i
			end
		end
		error("no row at " .. tostring(buyout), 2)
	end

	-- The auctionIDs of the PlaceBids sent so far, as a text (for the order of the purchases).
	local function BidIds(env)
		local ids = {}
		for i, bid in ipairs(env.ah.bids) do
			ids[i] = tostring(bid.auctionID)
		end
		return table.concat(ids, ",")
	end

	Test("Buy end to end: a middle click writes nothing in the quantity and buys nothing, and a second one clears the batch", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				AssertEq(Qty(env), 0, mode.name .. ": the batch writes nothing in Cantidad")
				AssertEq(#env.ah.bids, 0, mode.name .. ": and buys nothing")
				AssertEq(#env.modals, 0, mode.name .. ": no confirmation either")
				MiddleClick(env, RowAt(env, 1000))
				-- Cleared: the row of 500 buys its own auction, not the cheapest green one.
				Buy_(env, RowAt(env, 500))
				AssertEq(BidIds(env), "803", mode.name .. ": without a batch the row buys its own auction")
			end)
		end
	end)

	-- Runs `fn(targetRows)`; targetRows() lists the rows whose bar has the target's accent colour.
	local function WithRowPaint(env, fn)
		local Theme = Agio.Theme
		local realColor = Theme.Color
		local colors = {}
		Theme.Color = function(texture, role, r, g, b, a)
			colors[texture] = { r, g, b }
			return realColor(texture, role, r, g, b, a)
		end
		local ok, err = pcall(fn, function()
			local acc = Theme.Token("acc")
			local marked = {}
			for index = 1, #env.ah.Auctions(ITEM) do
				local row = RowOf(env, index)
				local color = row and row:IsShown() and colors[row._bar]
				if color and color[1] == acc[1] and color[2] == acc[2] and color[3] == acc[3] then
					marked[#marked + 1] = index
				end
			end
			return table.concat(marked, ",")
		end)
		Theme.Color = realColor
		if not ok then
			error(err, 0)
		end
	end

	Test("Buy end to end: the middle click marks every auction at the clicked price, and a click on any of them clears the batch", function()
		for _, mode in ipairs(MODES) do
			for clicked = 4, 6 do
				local label = mode.name .. ", clicked row " .. clicked
				WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
					env.ah.AddAuction(ITEM, 801, 1, 100, false)
					env.ah.AddAuction(ITEM, 802, 1, 300, false)
					env.ah.AddAuction(ITEM, 803, 1, 500, false)
					env.ah.AddAuction(ITEM, 804, 1, 1000, false)
					env.ah.AddAuction(ITEM, 805, 1, 1000, false)
					env.ah.AddAuction(ITEM, 806, 1, 1000, false)
					env.ah.AddAuction(ITEM, 807, 1, 2000, false)
					WithRowPaint(env, function(targetRows)
						OpenView(env, ITEM)
						MiddleClick(env, clicked)
						AssertEq(targetRows(), "4,5,6", label .. ": the three auctions at that price are the target")
						AssertEq(#env.ah.bids, 0, label .. ": nothing is bought")
						Buy_(env, 6)
						AssertEq(BidIds(env), "801", label .. ": the last of them buys the cheapest green auction")
						AssertEq(targetRows(), "3,4,5", label .. ": the mark follows the auctions when the bought row leaves")
						MiddleClick(env, 5)
						AssertEq(targetRows(), "", label .. ": a second click on any of them clears it")
					end)
				end)
			end
		end
	end)

	Test("Buy end to end: a Comprar inside a single-auction batch buys the cheapest green auction, from the last green row and from the target", function()
		for _, mode in ipairs(MODES) do
			for _, from in ipairs({ "the last green row", "the target" }) do
				local label = mode.name .. ", from " .. from
				WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
					SeedBatchRows(env)
					OpenView(env, ITEM)
					MiddleClick(env, RowAt(env, 1000))
					Buy_(env, from == "the target" and RowAt(env, 1000) or RowAt(env, 500))
					AssertEq(BidIds(env), "801", label .. ": one PlaceBid for the cheapest green auction")
					AssertEq(env.ah.bids[1].amount, 100, label .. ": its exact buyout")
					AssertEq(#env.completed, 1, label .. ": the purchase completes")
					AssertEq(env.completed[1].qty, 1, label .. ": accounting says one piece")
				end)
			end
		end
	end)

	Test("Buy end to end: purchases from one batch climb in price order and search again only when no green auction is left", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				for n = 1, 3 do
					Buy_(env, RowAt(env, 1000))
					AssertEq(RunSearches(env, ITEM), n == 3 and 1 or 0, mode.name .. ": searches after purchase " .. n)
				end
				AssertEq(BidIds(env), "801,802,803", mode.name .. ": the purchases climb in price order")
			end)
		end
	end)

	Test("Buy end to end: a purchase outside a batch searches the item again, as always", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				Buy_(env, RowAt(env, 100))
				AssertEq(RunSearches(env, ITEM), 1, mode.name .. ": one search after the purchase")
				-- A row outside the range of the batch is not a purchase of the batch.
				Answer(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 2000))
				AssertEq(RunSearches(env, ITEM), 1, mode.name .. ": one search after a purchase outside the range")
			end)
		end
	end)

	Test("Buy end to end: the auction bought from a batch leaves the list at once, and an old answer of the client does not bring it back", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 1000))
				-- The client still holds the bought auction (one piece) and reports its results again.
				env.ah.Auction(801).quantity = 1
				Answer(env, ITEM)
				-- Row 1 of the view is 802 now; the client's list still starts with 801.
				Buy_(env, 1)
				AssertEq(BidIds(env), "801,802", mode.name .. ": the bought auction is not listed again")
			end)
		end
	end)

	Test("Buy end to end: a batch purchase of an auction whose price changed buys nothing and searches the item again once", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				env.ah.Auction(801).buyoutAmount = 150
				Buy_(env, RowAt(env, 1000))
				AssertEq(#env.ah.bids, 0, mode.name .. ": the live check stops the purchase")
				AssertEq(RunSearches(env, ITEM), 1, mode.name .. ": one search for the list that changed")
				Answer(env, ITEM)
				Buy_(env, RowAt(env, 1000))
				AssertEq(env.ah.bids[1].amount, 150, mode.name .. ": the next click buys at the price read again")
			end)
		end
	end)

	Test("Buy end to end: a quantity 5 row of a single-auction batch is bought five times, one piece each, before the next row", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				env.ah.AddAuction(ITEM, 811, 5, 100, false)
				env.ah.AddAuction(ITEM, 812, 1, 1000, false)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				for n = 1, 4 do
					Buy_(env, RowAt(env, 1000))
					AssertEq(Refresh(env, ITEM), 1, mode.name .. ": a group of equal auctions is read again after each piece")
					AssertEq(env.ah.Auction(811).quantity, 5 - n, mode.name .. ": " .. n .. " piece(s) left the row")
				end
				Buy_(env, RowAt(env, 1000))
				AssertEq(BidIds(env), "811,811,811,811,811", mode.name .. ": five pieces of the same auction")
				AssertEq(env.ah.Auction(811).quantity, 0, mode.name .. ": the row has no piece left")
			end)
		end
	end)

	Test("Buy end to end: a click before the reload answer does not buy again an auction whose pieces were all bought", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 500))
				-- No reload yet: the view still lists 801 (already bought), so the next green auction is 802.
				Buy_(env, RowAt(env, 500))
				AssertEq(BidIds(env), "801,802", mode.name .. ": the exhausted auction is not repeated")
			end)
		end
	end)

	Test("Buy end to end: with no green auction left in the range, Comprar buys nothing and shows one toast, never the target", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				env.ah.AddAuction(ITEM, 821, 1, 1000, false)
				env.ah.AddAuction(ITEM, 822, 1, 2000, false)
				OpenView(env, ITEM)
				MiddleClick(env, 1)
				local toasts = #env.toasts
				Comprar(env, 1)
				AssertEq(#env.ah.bids, 0, mode.name .. ": no PlaceBid, not even for the target")
				AssertEq(#env.modals, 0, mode.name .. ": no confirmation")
				AssertEq(#env.toasts, toasts + 1, mode.name .. ": one toast")
			end)
		end
	end)

	Test("Buy end to end: a row outside the range of a batch buys its own auction", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 2000))
				AssertEq(BidIds(env), "805", mode.name .. ": the dearer row outside the range buys itself")
			end)
		end
	end)

	Test("Buy end to end: the player's own auctions are never picked nor green in a single-auction batch", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				env.ah.AddAuction(ITEM, 831, 1, 100, false)
				env.ah.Auction(831).mine = true
				env.ah.AddAuction(ITEM, 832, 1, 300, false)
				env.ah.AddAuction(ITEM, 833, 1, 1000, false)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 1000))
				AssertEq(BidIds(env), "832", mode.name .. ": the cheapest green auction that is not the player's")
			end)
		end
	end)

	Test("Buy end to end: in Quick, a second click confirms the auction quoted by the first, and aborts when that auction changed", function()
		for _, change in ipairs({ "unchanged", "changed buyout" }) do
			WithClient({ goblin = true, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				-- The view's row of 500 (the list of the view, before the server changes): the same button for both clicks.
				local row500 = RowAt(env, 500)
				local p = StartPurchase(env, row500)
				AssertEq(#env.ah.bids, 0, change .. ": the first click quotes, it sends nothing")
				-- A cheaper auction appears after the quote: the second click must not switch to it.
				env.ah.AddAuction(ITEM, 800, 1, 50, false)
				if change == "changed buyout" then
					env.ah.Auction(801).buyoutAmount = 120
				end
				FinishPurchase(env, row500, p)
				if change == "unchanged" then
					AssertEq(BidIds(env), "801", "the auction quoted first is confirmed, not the new cheaper one")
					AssertEq(#env.completed, 1, "the purchase completes")
				else
					AssertEq(BidIds(env), "", "the live check aborts: no PlaceBid")
					AssertEq(#env.refusals, 1, "one refusal")
				end
			end)
		end
	end)

	Test("Buy end to end: when the target's row is gone after a purchase, the batch is cleared and Comprar buys its own auction", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				SeedBatchRows(env)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 500))
				env.ah.RemoveAuction(804)
				Refresh(env, ITEM)
				Buy_(env, RowAt(env, 2000))
				AssertEq(BidIds(env), "801,805", mode.name .. ": no batch any more, the row buys its own auction")
			end)
		end
	end)

	Test("Buy end to end: the house cut decides the green rows: 5 % makes 900 green against 1000, 15 % does not", function()
		local prev = Agio.AH.GetOpenHouse
		local ok, err = pcall(function()
			for _, mode in ipairs(MODES) do
				for _, house in ipairs({ { name = "5 % (faction house)", open = "faction", greens = true }, { name = "15 % (neutral house)", open = "neutral", greens = false } }) do
					local label = mode.name .. ", " .. house.name
					Agio.AH.GetOpenHouse = function() return house.open end
					WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
						env.ah.AddAuction(ITEM, 841, 1, 900, false)
						env.ah.AddAuction(ITEM, 842, 1, 1000, false)
						OpenView(env, ITEM)
						MiddleClick(env, RowAt(env, 1000))
						if house.greens then
							Buy_(env, RowAt(env, 1000))
							AssertEq(BidIds(env), "841", label .. ": 900 is green, the cheapest is bought")
						else
							Comprar(env, RowAt(env, 1000))
							AssertEq(#env.ah.bids, 0, label .. ": 900 is not green, nothing is bought")
							AssertEq(#env.toasts >= 1, true, label .. ": the toast says so")
						end
					end)
				end
			end
		end)
		Agio.AH.GetOpenHouse = prev
		if not ok then
			error(err, 0)
		end
	end)

	Test("Buy end to end: a single-auction batch only greens and buys rows of the target's variant", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				env.ah.AddAuction(ITEM, 851, 1, 100, false)
				env.ah.Auction(851).level = 200
				env.ah.AddAuction(ITEM, 852, 1, 300, false)
				env.ah.AddAuction(ITEM, 853, 1, 1000, false)
				OpenView(env, ITEM)
				MiddleClick(env, RowAt(env, 1000))
				Buy_(env, RowAt(env, 1000))
				AssertEq(BidIds(env), "852", mode.name .. ": the cheaper row of another variant is not green, the same variant is bought")
			end)
		end
	end)
	-- ---------------------------------------------------------------------------
	-- The quantity bar of a non-stackable item and of an item whose stack size is not known (owner rule, docs/spec/03
	-- "Buy tab: quantity bar"): the Cantidad field and the Max and Stack pills stay hidden
	-- ---------------------------------------------------------------------------

	-- Whether the pills (Cantidad | Max | Stack) and the field are shown on the real view.
	local function Pills(env)
		return env.fx.selector.frame:IsShown() == true, env.fx.qty:IsShown() == true
	end

	Test("Buy end to end: a non-stackable item known only by the catalog shows no pills and no field, before and after the answer", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, catalog = { [ITEM] = 1 } }, function(env)
				env.ah.AddAuction(ITEM, 42, 1, 400, false)
				OpenView(env, ITEM, true)
				local pills, field = Pills(env)
				AssertEq(pills, false, mode.name .. ": no pills before the answer")
				AssertEq(field, false, mode.name .. ": no field before the answer")
				Answer(env, ITEM)
				pills, field = Pills(env)
				AssertEq(pills, false, mode.name .. ": no pills after the answer")
				AssertEq(field, false, mode.name .. ": no field after the answer")
			end)
		end
	end)

	Test("Buy end to end: an item of unknown stack size shows no pills before the answer, after an item-auction answer and after an empty answer", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin }, function(env)
				env.ah.AddAuction(ITEM, 42, 1, 400, false)
				env.ah.AddAuction(ITEM, 43, 1, 900, false)
				OpenView(env, ITEM, true)
				AssertEq(Pills(env), false, mode.name .. ": before the answer")
				Answer(env, ITEM)
				local pills, field = Pills(env)
				AssertEq(pills, false, mode.name .. ": after item auctions, no pills")
				AssertEq(field, false, mode.name .. ": after item auctions, no field")
				env.root:SelectItemById(ITEM)
				for _, row in ipairs(env.ah.auctions) do
					row.quantity = 0
				end
				Answer(env, ITEM)
				pills, field = Pills(env)
				AssertEq(pills, false, mode.name .. ": after an empty answer, no pills")
				AssertEq(field, false, mode.name .. ": after an empty answer, no field")
			end)
		end
	end)

	Test("Buy end to end: an item of unknown stack size shows its pills and field once the answer proves it is a commodity", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin }, function(env)
				SeedCommodity(env.ah)
				OpenView(env, COMM, true)
				AssertEq(Pills(env), false, mode.name .. ": before the answer, no pills")
				Answer(env, COMM)
				local pills, field = Pills(env)
				AssertEq(pills, true, mode.name .. ": the commodity answer shows the pills")
				AssertEq(field, true, mode.name .. ": and the field")
			end)
		end
	end)

	Test("Buy end to end: the pills and the field of a stackable commodity show in each of the three saved units", function()
		for _, unit in ipairs({ "units", "max", "stacks" }) do
			WithClient({ unit = unit, sizes = { [COMM] = 20 } }, function(env)
				SeedCommodity(env.ah)
				OpenView(env, COMM)
				local pills, field = Pills(env)
				AssertEq(pills, true, unit .. ": the pills show")
				-- Max reads no field (the number is the whole range up to the clicked row): the field shows in units and in stacks.
				AssertEq(field, unit ~= "max", unit .. ": the field shows, except in Max")
			end)
		end
	end)

	Test("Buy end to end: switching stackable, non-stackable, then stackable again shows, hides and shows the quantity bar", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [COMM] = 20, [ITEM] = 1 } }, function(env)
				SeedCommodity(env.ah)
				env.ah.AddAuction(ITEM, 42, 1, 400, false)
				OpenView(env, COMM)
				AssertEq(Pills(env), true, mode.name .. ": stackable: shown")
				env.root:SelectItemById(ITEM)
				Answer(env, ITEM)
				AssertEq(Pills(env), false, mode.name .. ": non-stackable: hidden")
				env.root:SelectItemById(COMM)
				Answer(env, COMM)
				AssertEq(Pills(env), true, mode.name .. ": stackable again: shown")
			end)
		end
	end)

	Test("Buy end to end: a commodity row of a non-stackable item, with no auctionID, is bought from a batch with no error", function()
		for _, mode in ipairs(MODES) do
			WithClient({ goblin = mode.goblin, sizes = { [ITEM] = 1 } }, function(env)
				env.ah.AddCommodity(ITEM, 100, 3)
				env.ah.AddCommodity(ITEM, 1000, 1)
				OpenView(env, ITEM)
				MiddleClick(env, 2)
				Buy_(env, 2)
				AssertEq(#env.ah.confirms, 1, mode.name .. ": one confirmation is sent")
				AssertEq(env.ah.confirms[1].qty, 1, mode.name .. ": for one piece")
				AssertEq(#env.completed, 1, mode.name .. ": the purchase completes")
				for _, entry in ipairs(env.logs) do
					AssertTrue(entry.level ~= "error", mode.name .. ": no error is logged: " .. entry.evt .. " " .. entry.msg)
				end
			end)
		end
	end)

	Test("Buy end to end: the pills appear when the client gives the stack size of the selected item, not of another one", function()
		WithClient({}, function(env)
			OpenView(env, COMM, true)
			AssertEq(Pills(env), false, "unknown size: hidden")
			env.sizes[COMM] = 20
			local item = env.root:GetSelectedItem()
			item.isCommodity = nil
			Events.Emit("ITEM_INFO_LOADED", COMM_OTHER)
			AssertEq(Pills(env), false, "another item's data does not lay the header out")
			Events.Emit("ITEM_INFO_LOADED", COMM)
			AssertEq(Pills(env), true, "the selected item's data shows them")
		end)
	end)
end
