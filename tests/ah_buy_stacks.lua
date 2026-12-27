-- Stacks mode of the Buy tab (ahQtyUnit = "stacks"): the quantity field counts whole stacks of the item's stack size. A
-- commodity buy is one purchase of stacks x maxStack units; an item listing is one stack, bought whole, one listing per
-- click. Covers the preference, the plans, the confirmation text, the middle-click lot, the unknown stack size and the
-- catalog's stack size. The header layout (the selector, the "× N" and the overlap at the largest text) is checked by
-- scripts/ui_smoke.lua. Loaded by tests/run.lua:
--   assert(loadfile("../tests/ah_buy_stacks.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Coord, BV, Lot = Agio.MODULES.BuyCoordinator, Agio.MODULES.BuyValidation, Agio.MODULES.BuyLot
	local Valid = Agio.Enums.BuyValidation

	local function ReadSource(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	-- Sets ahQtyUnit for fn and puts the saved value back afterwards.
	local function WithUnit(unit, fn)
		local saved = Agio.Config.Get("ahQtyUnit")
		Agio.Config.Set("ahQtyUnit", unit)
		local ok, err = pcall(fn)
		Agio.Config.Set("ahQtyUnit", saved)
		if not ok then error(err, 0) end
	end

	local item = { id = 2589, key = "i:2589", name = "Lino", maxStack = 20 }

	-- Commodity rows: unit prices, qty in units.
	local function Commodities()
		return {
			{ isCommodity = true, itemID = 2589, price = 100, unitPrice = 100, qty = 30 },
			{ isCommodity = true, itemID = 2589, price = 120, unitPrice = 120, qty = 30 },
		}
	end

	-- Item listings: `price` is the whole buyout, `unitPrice` the per-unit value, `qty` the units of the listing.
	local function Listings()
		return {
			{ isCommodity = false, itemID = 2589, auctionID = 11, price = 5000, unitPrice = 250, qty = 20 },
			{ isCommodity = false, itemID = 2589, auctionID = 12, price = 4000, unitPrice = 200, qty = 20 },
			{ isCommodity = false, itemID = 2589, auctionID = 13, price = 9000, unitPrice = 450, qty = 20 },
		}
	end

	-- Runs fn(env) with the buy service stubbed (the commodity quote and the single purchase are recorded) and the Ask Mode
	-- presenter recording its modals. Everything is restored afterwards.
	local function WithBuy(fn)
		local Buy = Agio.AH.Buy
		local saved = { Buy.StartCommodity, Buy.ConfirmCommodity, Buy.BuySingle, Buy.CancelPendingCommodity, _G.C_Timer }
		local savedPct = Agio.Config.Get("safeBuyMaxPctMarket")
		local env = { calls = {}, cbs = {}, modals = {}, refusals = {}, toasts = {} }
		Buy.StartCommodity = function(_, qty, _, onReady, onComplete, _, _, allowPriceChange)
			env.calls[#env.calls + 1] = "start:" .. tostring(qty)
			env.cbs.onReady, env.cbs.onComplete, env.cbs.allowPriceChange = onReady, onComplete, allowPriceChange
			return true
		end
		Buy.ConfirmCommodity = function(_, qty)
			env.calls[#env.calls + 1] = "confirm:" .. tostring(qty)
			return true
		end
		Buy.BuySingle = function(auctionID)
			env.calls[#env.calls + 1] = "single:" .. tostring(auctionID)
			return true
		end
		Buy.CancelPendingCommodity = function() env.calls[#env.calls + 1] = "cancel" end
		_G.C_Timer = nil
		Agio.Config.Set("ahGoblinMode", false)
		Agio.Config.Set("safeBuyMaxPctMarket", 120)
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
		Coord.ResetForTests()
		if not ok then error(err, 0) end
	end

	-- The sweep a row sends for a commodity plan, built as BuyView builds it (stacks carried for the confirmation text).
	local function SweepOf(plan)
		return {
			id = "rowplan:test", itemID = 2589, price = plan.maxUnitPrice, qty = plan.units, isCommodity = true,
			isFlipSweep = true, hasBuyout = true, maxTotalCost = plan.cost, stackCount = plan.stacks, stackSize = plan.stackSize,
			stateKey = BV.OfferKey(Commodities()[1]),
		}
	end

	Test("Stacks: the preference is units by default, is stored as typed and reads back", function()
		AssertEq(Agio.ConfigSchema.BY_KEY.ahQtyUnit.default, "units", "the schema default is MAX (units)")
		local saved = Agio.db.ahQtyUnit
		Agio.db.ahQtyUnit = nil
		AssertEq(Agio.Config.Get("ahQtyUnit"), "units", "unset, it reads as units")
		Agio.Config.Set("ahQtyUnit", "stacks")
		AssertEq(Agio.db.ahQtyUnit, "stacks", "the selector's choice is stored in the saved preferences")
		AssertEq(Agio.Config.Get("ahQtyUnit"), "stacks", "and reads back as stacks")
		Agio.db.ahQtyUnit = saved
	end)

	Test("Stacks: the unit is stacks only for a stackable item with a field; MAX and non-stackable items count units", function()
		WithUnit("stacks", function()
			AssertEq(BV.QtyUnit(item), "stacks", "a stackable commodity item counts stacks")
			AssertEq(BV.QtyUnit({ id = 1, maxStack = 1 }), "units", "a non-stackable item always counts units")
			AssertEq(BV.QtyUnit({ id = 1, maxStack = 20, isCommodity = false }), "units", "an item bought only as listings has no stacks field")
		end)
		WithUnit("units", function()
			AssertEq(BV.QtyUnit(item), "units", "MAX counts units")
		end)
	end)

	Test("Stacks: a commodity buy of N stacks is one purchase of N x maxStack units, and the modal says stacks", function()
		WithUnit("stacks", function()
			local plan, reason = BV.PlanRowPurchase(item, Commodities()[2], Commodities(), "2")
			AssertEq(reason, Valid.OK, "two stacks are planned")
			AssertEq(plan.units, 40, "two stacks of 20 are 40 units")
			AssertEq(plan.stacks, 2, "and two stacks")
			AssertEq(plan.stackSize, 20, "of the item's stack size")
			AssertEq(plan.cost, 30 * 100 + 10 * 120, "the cheapest units first, the last stack from the next row")
			WithBuy(function(env)
				Coord.Click(item, SweepOf(plan), nil, nil, plan.units)
				local function Count(prefix)
					local n = 0
					for _, c in ipairs(env.calls) do
						if c:sub(1, #prefix) == prefix then n = n + 1 end
					end
					return n
				end
				AssertEq(Count("start:"), 1, "one commodity quote for the 40 units")
				AssertEq(Count("start:40"), 1, "the quote asks for 40 units")
				env.cbs.onReady(true, nil, plan.cost, nil, false)
				AssertEq(#env.modals, 1, "the Ask Mode confirmation is shown once")
				AssertEq(env.modals[1].prompt.message:find(BV.Text("ask_question_stacks", 2, 40, "Lino", Agio.Money.Format(plan.cost)), 1, true) ~= nil,
					true, "the question names the stacks and the units")
				env.modals[1].accept()
				AssertEq(Count("confirm:"), 1, "one confirmation")
				AssertEq(Count("confirm:40"), 1, "the confirmation sends the 40 units")
				AssertEq(Count("start:"), 1, "one quote and one confirmation: one StartCommoditiesPurchase for the stacks")
			end)
		end)
	end)

	Test("Stacks: a single stack is named in the singular", function()
		local question = BV.Text("ask_question_stack", 1, 20, "Lino", Agio.Money.Format(5000))
		AssertTrue(question:find("1", 1, true) ~= nil and question:find("20", 1, true) ~= nil, "the count and the units are in the text")
		AssertEq(BV.TEXT.ask_question_stack.es, "¿Comprar %d pila (%d uds.) de %s por %s?", "the es singular")
		AssertEq(BV.TEXT.ask_question_stack.en, "Buy %d stack (%d units) of %s for %s?", "the en singular")
		AssertEq(BV.TEXT.ask_question_stacks.es, "¿Comprar %d pilas (%d uds.) de %s por %s?", "the es plural (the modal text)")
		AssertEq(BV.TEXT.ask_question_stacks.en, "Buy %d stacks (%d units) of %s for %s?", "the en plural (the modal text)")
	end)

	Test("Stacks: item listings are counted in listings, the cheapest first, and never split", function()
		WithUnit("stacks", function()
			local plan, reason = BV.PlanRowPurchase(item, Listings()[1], Listings(), "2")
			AssertEq(reason, Valid.OK, "two listings are planned")
			AssertEq(plan.listings, true, "a listings plan")
			AssertEq(plan.stacks, 2, "two listings are two stacks")
			AssertEq(plan.units, 40, "the two listings are 40 units")
			AssertEq(plan.lots[1].offer.auctionID, 12, "the cheapest per unit first")
			AssertEq(plan.lots[2].offer.auctionID, 11, "then the next one")
			AssertEq(plan.partial, false, "two listings exist")
			local partial = BV.PlanRowPurchase(item, Listings()[3], Listings(), "4")
			AssertEq(partial.partial, true, "four listings are asked, three exist: partial")
			AssertEq(partial.stacks, 3, "the three at or below the clicked row's price")
			AssertEq(partial.wantedStacks, 4, "the four asked")
		end)
	end)

	Test("Stacks: one listing per click, bought whole, with a one-stack confirmation", function()
		WithUnit("stacks", function()
			local plan = BV.PlanRowPurchase(item, Listings()[1], Listings(), "2")
			local purchase = BV.WithStacks(plan.lots[1].offer, 1, BV.StackSize(item))
			AssertEq(purchase.stackCount, 1, "the copy names one stack")
			AssertEq(plan.lots[1].offer.stackCount, nil, "the listing cache entry is not changed")
			WithBuy(function(env)
				Coord.Click(item, purchase, nil, nil, purchase.qty)
				AssertEq(#env.modals, 1, "the Ask Mode confirmation is shown for the listing")
				AssertEq(env.modals[1].prompt.message:find(BV.Text("ask_question_stack", 1, 20, "Lino", Agio.Money.Format(4000)), 1, true) ~= nil,
					true, "the question names one stack (singular)")
				env.modals[1].accept()
				AssertEq(env.calls[1], "single:12", "one PlaceBid for the listing bought")
				AssertEq(#env.calls, 1, "nothing else is sent: the other listings wait for their own clicks")
			end)
		end)
	end)

	Test("Stacks: an empty field buys nothing, and a non-stackable item keeps its single piece in stacks mode", function()
		WithUnit("stacks", function()
			local plan, reason = BV.PlanRowPurchase(item, Commodities()[1], Commodities(), "")
			AssertEq(plan, nil, "an empty field plans nothing")
			AssertEq(reason, Valid.QTY_REQUIRED, "and asks for a quantity")
			local zero, zeroReason = BV.PlanRowPurchase(item, Commodities()[1], Commodities(), "0")
			AssertEq(zero, nil, "zero stacks plans nothing")
			AssertEq(zeroReason, Valid.EMPTY, "zero is EMPTY")
			local single, singleReason = BV.PlanRowPurchase({ id = 9, maxStack = 1 }, Listings()[1], Listings(), "3")
			AssertEq(singleReason, Valid.OK, "a non-stackable row is planned")
			AssertEq(single.units, 1, "exactly its one piece, whatever the typed number")
		end)
	end)

	Test("Stacks: the units mode is unchanged (MAX counts units and a commodity plan is the typed units)", function()
		WithUnit("units", function()
			local plan = BV.PlanRowPurchase(item, Commodities()[2], Commodities(), "40")
			AssertEq(plan.units, 40, "40 units")
			AssertEq(plan.stacks, nil, "no stacks are counted")
			AssertEq(plan.wantedStacks, nil, "and no stacks wanted")
		end)
	end)

	Test("Stacks: a stack size that is not known yet buys nothing and says so", function()
		local itemInfo, catalog = Agio.ItemInfo, Agio.ItemCatalog
		local savedResolve, savedGet = itemInfo.Resolve, catalog.Get
		itemInfo.Resolve = function() return nil end
		catalog.Get = function() return nil end
		local unknown = { id = 999991, key = "i:999991", name = "Sin datos" }
		local ok, err = pcall(function()
			WithUnit("stacks", function()
				AssertEq(BV.StackSize(unknown), nil, "the size is unknown")
				-- While the size is unknown and no commodity offer proves a stackable item, the quantity bar stays hidden (docs/spec/03),
				-- and an item without the selector counts units: the stacks field is not shown for it.
				AssertEq(BV.QtyUnit(unknown), "units", "no selector for an unknown size: it counts units")
				-- A commodity offer proves the item is stackable: the stacks field shows, and a stacks purchase still waits for the size.
				unknown.offers = Commodities()
				AssertEq(BV.QtyUnit(unknown), "stacks", "a commodity offer shows the stacks field")
				local plan, reason = BV.PlanRowPurchase(unknown, Commodities()[1], Commodities(), "2")
				AssertEq(plan, nil, "no plan is made")
				AssertEq(reason, Valid.STACK_UNKNOWN, "the reason is STACK_UNKNOWN: the view shows its toast")
				local coordPlan, coordReason = Coord.PlanRow(unknown, Commodities()[1], Commodities(), "2")
				AssertEq(coordPlan, nil, "the coordinator plans nothing either")
				AssertEq(coordReason, Valid.STACK_UNKNOWN, "and gives the same reason")
			end)
		end)
		itemInfo.Resolve, catalog.Get = savedResolve, savedGet
		if not ok then error(err, 0) end
		AssertEq(BV.TEXT.toast_stack_unknown.es, "Leyendo el tamaño de la pila. Inténtalo de nuevo.", "the es toast")
		AssertEq(BV.TEXT.toast_stack_unknown.en, "Reading the stack size. Try again.", "the en toast")
	end)

	Test("Stacks: a partial commodity buy reports whole stacks and remainder accurately", function()
		WithUnit("stacks", function()
			local short = { { isCommodity = true, itemID = 2589, price = 100, unitPrice = 100, qty = 30 } }
			local plan = BV.PlanRowPurchase(item, short[1], short, "2")
			AssertEq(plan.partial, true, "40 units are asked, 30 exist")
			AssertEq(plan.units, 30, "the 30 that exist are bought")
			AssertEq(plan.stacks, 1, "30 units are 1 whole stack")
			AssertEq(plan.remainderUnits, 10, "and 10 remainder units")
			local text = BV.Text("toast_partial_stacks_rem", plan.stacks, plan.remainderUnits, plan.wantedStacks)
			local expected = {
				string.format(BV.TEXT.toast_partial_stacks_rem.es, 1, 10, 2),
				string.format(BV.TEXT.toast_partial_stacks_rem.en, 1, 10, 2),
			}
			AssertTrue(text == expected[1] or text == expected[2], "the partial toast counts whole stacks + remainder, in the client's language")
			AssertTrue(BV.TEXT.toast_partial_stacks.es:find("pilas", 1, true) ~= nil, "es says pilas")
			AssertTrue(BV.TEXT.toast_partial_stacks.en:find("stacks", 1, true) ~= nil, "en says stacks")
		end)
	end)

	Test("Stacks: the middle-click lot fills whole stacks of the profitable units", function()
		AssertEq(Lot.StacksOf(45, 20), 2, "45 profitable units are two whole stacks")
		AssertEq(Lot.StacksOf(40, 20), 2, "40 are exactly two")
		AssertEq(Lot.StacksOf(10, 20), 0, "less than a stack fills 0: the lot covers no whole stack")
		AssertEq(Lot.StacksOf(45, nil), 0, "an unknown stack size fills nothing")
		local src = ReadSource("Agio_AH/UI/BuyView.lua")
		AssertTrue(src:find("return Agio.MODULES.BuyLot.StacksOf(batch.units, size)", 1, true) ~= nil,
			"the lot fill of stacks mode writes the whole stacks (FieldValueOf)")
	end)

	Test("Stacks: the catalog's stack size reaches the offers and the item (ItemInfo.MaxStack reads the catalog first)", function()
		local itemInfo, catalog = Agio.ItemInfo, Agio.ItemCatalog
		local savedResolve, savedGet = itemInfo.Resolve, catalog.Get
		local asked = nil
		catalog.Get = function(source)
			asked = source
			return { maxStack = 20 }
		end
		itemInfo.Resolve = function() return nil end
		local got = itemInfo.MaxStack(2589)
		catalog.Get = function() return nil end
		local fromClient = itemInfo.MaxStack(2589)
		itemInfo.Resolve = function() return 5 end
		local fromResolve = itemInfo.MaxStack(2589)
		itemInfo.Resolve, catalog.Get = savedResolve, savedGet
		AssertEq(asked, 2589, "the catalog is asked for the item")
		AssertEq(got, 20, "the catalog's stack size is used")
		AssertEq(fromClient, nil, "with no catalog record and no client cache, nothing is guessed")
		AssertEq(fromResolve, 5, "the client's cache answers when the catalog does not know it")
		local src = ReadSource("Agio/Adapters/AH/AuctionQueryService.lua")
		AssertTrue(src:find("info.MaxStack(source)", 1, true) ~= nil, "MaxStackFor reads the core's ItemInfo.MaxStack (catalog first)")
	end)

	Test("Stacks: the Buy header's selector and its refusal are wired to the preference and the toasts", function()
		local src = ReadSource("Agio_AH/UI/BuyView.lua")
		AssertTrue(src:find('Agio.Config.Set("ahQtyUnit", key)', 1, true) ~= nil, "the selector writes ahQtyUnit through Agio.Config.Set")
		AssertTrue(src:find('ahQtyUnit" then', 1, true) ~= nil and src:find("OnQtyUnitChanged()", 1, true) ~= nil,
			"the selector reacts to CONFIG_CHANGED")
		AssertTrue(src:find('AhToast(BV.Text("toast_stack_unknown"), "warn")', 1, true) ~= nil, "an unknown stack size is a toast")
		AssertTrue(src:find("Agio.Kit.CreateSegmented(centerTop", 1, true) ~= nil, "the selector is the kit's segmented control")
	end)
end
