-- Max mode of the Buy tab (ahQtyUnit = "max"): every unit from the cheapest offer up to and including the clicked row is bought,
-- with no typed number. It goes through the same single buy flow as units mode (the plan, the Ask Mode confirmation with the real
-- unit count, the price ceiling and the partial handling). Covers the plan, the empty field, the confirmation text, the invalid
-- saved preference (it reads as units) and the rule that only a stackable commodity has pills and a field (a non-stackable item
-- and an item auction have neither, and a click buys exactly its row). The header's layout is checked by scripts/ui_smoke.lua. Loaded by
-- tests/run.lua:
--   assert(loadfile("../tests/ah_buy_max.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Coord, BV = Agio.MODULES.BuyCoordinator, Agio.MODULES.BuyValidation
	local Valid = Agio.Enums.BuyValidation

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

	local item = { id = 2589, key = "i:2589", name = "Lino", maxStack = 20 }

	-- Commodity rows, cheapest first: 5 units at 100, 7 at 120, 9 at 150.
	local function Rows()
		return {
			{ isCommodity = true, itemID = 2589, price = 100, unitPrice = 100, qty = 5 },
			{ isCommodity = true, itemID = 2589, price = 120, unitPrice = 120, qty = 7 },
			{ isCommodity = true, itemID = 2589, price = 150, unitPrice = 150, qty = 9 },
		}
	end

	-- Item listings (non-commodity), one piece each, cheapest first.
	local function Listings()
		return {
			{ isCommodity = false, itemID = 9, auctionID = 41, price = 900, unitPrice = 900, qty = 1 },
			{ isCommodity = false, itemID = 9, auctionID = 42, price = 400, unitPrice = 400, qty = 1 },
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

	-- The sweep a row sends for a commodity plan, built as BuyView builds it.
	local function SweepOf(plan, offer)
		return {
			id = "rowplan:max", itemID = 2589, price = plan.maxUnitPrice, qty = plan.units, isCommodity = true,
			isFlipSweep = true, hasBuyout = true, maxTotalCost = plan.cost, stackCount = plan.stacks, stackSize = plan.stackSize,
			stateKey = BV.OfferKey(offer),
		}
	end

	Test("Max: the units from the cheapest offer up to and including the clicked row, cumulative over rows 1..N", function()
		local rows = Rows()
		AssertEq(BV.MaxUnits(rows, rows[1]), 5, "the first row alone: its 5 units")
		AssertEq(BV.MaxUnits(rows, rows[2]), 12, "rows 1 and 2: 5 + 7")
		AssertEq(BV.MaxUnits(rows, rows[3]), 21, "rows 1 to 3: 5 + 7 + 9")
		AssertEq(BV.MaxUnits(rows, { qty = 3, price = 1 }), 0, "a row that is not in the list counts nothing")
		WithUnit("max", function()
			local plan, reason = BV.PlanRowPurchase(item, rows[2], rows, "")
			AssertEq(reason, Valid.OK, "Max plans the clicked row's walk")
			AssertEq(plan.units, 12, "every unit up to row 2")
			AssertEq(plan.cost, 5 * 100 + 7 * 120, "the cheapest units first, at their own prices")
			AssertEq(#plan.lots, 2, "two offers are bought")
			AssertEq(plan.lots[1].offer, rows[1], "row 1 first")
			AssertEq(plan.lots[2].offer, rows[2], "then row 2, not row 3")
			AssertEq(plan.partial, false, "all of it is on sale")
		end)
	end)

	Test("Max: the Comprar of row 3 buys rows 1..3 through the same plan, and the field is never read", function()
		local rows = Rows()
		WithUnit("max", function()
			local plan = BV.PlanRowPurchase(item, rows[3], rows, "")
			AssertEq(plan.units, 21, "21 units up to the clicked row")
			local viaCoordinator, reason = Coord.PlanRow(item, rows[3], rows, "1", "max")
			AssertEq(reason, Valid.OK, "the coordinator plans the same way")
			AssertEq(viaCoordinator.units, 21, "and the same 21 units, whatever the field holds")
		end)
	end)

	Test("Max: an empty or zero field is no refusal, Max never needs a typed number", function()
		local rows = Rows()
		WithUnit("max", function()
			local empty, emptyReason = BV.PlanRowPurchase(item, rows[2], rows, "")
			AssertEq(emptyReason, Valid.OK, "an empty field does not refuse in Max")
			AssertEq(empty.units, 12, "the walk is planned all the same")
			local zero, zeroReason = BV.PlanRowPurchase(item, rows[2], rows, "0")
			AssertEq(zeroReason, Valid.OK, "a 0 field does not refuse in Max either")
			AssertEq(zero.units, 12, "and buys the same walk")
		end)
		-- The same empty field refuses in units mode: the refusal stays for the typed modes.
		WithUnit("units", function()
			local _, reason = BV.PlanRowPurchase(item, rows[2], rows, "")
			AssertEq(reason, Valid.QTY_REQUIRED, "units mode still asks for a quantity")
		end)
	end)

	Test("Max with Ask Mode: the confirmation shows the real unit count of the walk, and one Confirmar sends it", function()
		local rows = Rows()
		WithUnit("max", function()
			WithBuy(function(env)
				local plan = BV.PlanRowPurchase(item, rows[2], rows, "")
				Coord.Click(item, SweepOf(plan, rows[2]), nil, nil, plan.units)
				AssertEq(env.calls[2], "start:12", "one commodity quote for the 12 units up to row 2 (after the reset of the previous quote)")
				env.cbs.onReady(true, nil, plan.cost, nil, false)
				AssertEq(#env.modals, 1, "the Ask Mode confirmation is shown")
				AssertTrue(env.modals[1].prompt.message:find("Lino x12", 1, true) ~= nil, "the question names the 12 units")
				env.modals[1].accept()
				AssertEq(env.calls[#env.calls], "confirm:12", "the Confirmar sends the 12 units, once")
			end)
		end)
	end)

	Test("Max: the saved preference is max only for max; any other saved value reads as units", function()
		local saved = Agio.db.ahQtyUnit
		Agio.db.ahQtyUnit = "max"
		AssertEq(BV.SavedQtyUnit(), "max", "max is max")
		AssertEq(BV.QtyUnit(item), "max", "and a stackable commodity counts max")
		Agio.db.ahQtyUnit = "bogus"
		AssertEq(BV.SavedQtyUnit(), "units", "an unknown saved value reads as units")
		AssertEq(BV.QtyUnit(item), "units", "and the item counts units")
		Agio.db.ahQtyUnit = nil
		AssertEq(BV.SavedQtyUnit(), "units", "an unset value reads as units")
		Agio.db.ahQtyUnit = 7
		AssertEq(BV.SavedQtyUnit(), "units", "a non-string value reads as units")
		Agio.db.ahQtyUnit = saved
		AssertEq(Agio.ConfigSchema.BY_KEY.ahQtyUnit.choices[2], "max", "the schema lists max as a choice")
		AssertEq(Agio.ConfigSchema.BY_KEY.ahQtyUnit.default, "units", "and the default stays units")
	end)

	Test("No quantity: a non-stackable item has no pills and no field in stacks and max, and a click buys exactly its row", function()
		local nonStack = { id = 9, name = "Arma", maxStack = 1 }
		local listings = Listings()
		for _, unit in ipairs({ "units", "stacks", "max" }) do
			WithUnit(unit, function()
				AssertEq(BV.ShowQuantity(nonStack), false, unit .. ": a stack size of 1 shows no pills and no field")
				AssertEq(BV.QtyUnit(nonStack), "units", unit .. ": the item counts units whatever the saved unit")
				local plan, reason = BV.PlanRowPurchase(nonStack, listings[1], listings, "")
				AssertEq(reason, Valid.OK, unit .. ": no quantity is asked, so no refusal")
				AssertEq(plan.units, 1, unit .. ": exactly one piece")
				AssertEq(plan.lots[1].offer, listings[1], unit .. ": the clicked row, never the cheapest")
				AssertEq(plan.exact, true, unit .. ": marked as an exact-row purchase")
				WithBuy(function(env)
					Coord.Click(nonStack, listings[1], nil, nil, listings[1].qty)
					AssertEq(#env.modals, 1, unit .. ": the Ask Mode confirmation of the row is shown")
					env.modals[1].accept()
					AssertEq(env.calls[#env.calls], "single:41", unit .. ": one PlaceBid for that row")
					AssertEq(#env.calls, 1, unit .. ": nothing else is sent")
				end)
			end)
		end
	end)

	Test("No quantity: an item auction of a stackable item shows neither the pills nor the field, and buys its row in max", function()
		local auction = { id = 5, name = "Espada", maxStack = 20, isCommodity = false }
		AssertEq(BV.ShowQuantity(auction), false, "no pills and no field: one row is one lot")
		WithUnit("max", function()
			AssertEq(BV.QtyUnit(auction), "units", "an item auction follows units mode")
		end)
	end)

	Test("Pills: a stackable commodity shows them, and the header wires Cantidad, Max and Stack in that order", function()
		AssertEq(BV.ShowQuantity(item), true, "a stackable commodity has the pills")
		AssertEq(BV.TEXT.qty_unit_units.es, "Cantidad", "the first pill is Cantidad in Spanish")
		AssertEq(BV.TEXT.qty_unit_units.en, "Quantity", "and Quantity in English")
		AssertEq(BV.TEXT.qty_unit_max.es, "Max", "the second pill is Max")
		AssertEq(BV.TEXT.qty_unit_stacks.es, "Stack", "the third pill is Stack")
		local src = ReadSource("Agio_AH/UI/BuyView.lua")
		local units = src:find('{ key = "units", label = BV.Text("qty_unit_units") }', 1, true)
		local max = src:find('{ key = "max", label = BV.Text("qty_unit_max") }', 1, true)
		local stacks = src:find('{ key = "stacks", label = BV.Text("qty_unit_stacks") }', 1, true)
		AssertTrue(units ~= nil and max ~= nil and stacks ~= nil and units < max and max < stacks, "the pills are Cantidad, Max, Stack")
		AssertTrue(src:find("selector:SetShown(pills)", 1, true) ~= nil, "the pills are shown only where ShowQuantity holds")
		AssertTrue(src:find("if unit == \"max\" then", 1, true) ~= nil, "a lot in Max mode buys its units")
	end)
end
