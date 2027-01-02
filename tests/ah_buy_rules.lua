-- Offline tests for the Auction House buy modules (Agio_AH/Modules/Buy/*, SellPlanner, ShoppingLists) and for the
-- Buy and Sell views that use them: quantity, Max button, favorites search, category scope, click
-- actions and the reset after a purchase. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local BV = Agio.MODULES.BuyValidation
	local Lot = Agio.MODULES.BuyLot
	local Policy = Agio.MODULES.BuyPolicy
	local Planner = Agio.MODULES.SellPlanner
	local Lists = Agio.MODULES.ShoppingLists
	local Grid = Agio.UI.OfferGrid
	local Coord = Agio.MODULES.BuyCoordinator
	local BuyMode = Agio.Enums.BuyMode
	local RowAction = Agio.Enums.RowClickAction
	-- The row plan: the same in every mode (Ask Mode and Quick differ only in how the purchase is confirmed).
	local function PlanRow(item, offer, offers, qtyText)
		return BV.PlanRowPurchase(item, offer, offers, qtyText)
	end
	local Cfg = Agio.Config
	Cfg.Init()

	local commodity = { isCommodity = true, qty = 162, price = 1000 }
	local stack = { isCommodity = false, qty = 20, price = 50000 }

	-- ---------------------------------------------------------------------------
	-- Quantity and confirmation flow
	-- ---------------------------------------------------------------------------
	Test("Buy modules: quantity visibility follows the item stackability", function()
		AssertEq(BV.ShowQuantity({ maxStack = 20 }), true, "stackable shows Cantidad")
		AssertEq(BV.ShowQuantity({ maxStack = 1 }), false, "non-stackable hides Cantidad")
	end)

	Test("BuyCoordinator: ReadMode follows the live config and keeps the Sniper direct", function()
		Cfg.Set("ahGoblinMode", false)
		Cfg.Set("ahAskMode", true)
		AssertEq(Coord.ReadMode({}), BuyMode.ASK, "Ask Mode")
		Cfg.Set("ahAskMode", false)
		AssertEq(Cfg.Get("ahGoblinMode"), true, "turning Ask Mode off turns Goblin Mode on")
		AssertEq(Coord.ReadMode({}), BuyMode.GOBLIN, "Ask off is Goblin Mode: there is no direct buy")
		Cfg.Set("ahAskMode", true)
		Cfg.Set("ahGoblinMode", true)
		AssertEq(Coord.ReadMode({}), BuyMode.GOBLIN, "goblin")
		AssertEq(Coord.ReadMode({ isSniper = true }), BuyMode.SNIPER, "the Sniper buys directly")
		AssertEq(Coord.ReadMode({ isSellTab = true }), BuyMode.GOBLIN, "the Sell tab follows Goblin Mode")
		Cfg.Set("ahGoblinMode", false)
		AssertEq(Cfg.Get("ahAskMode"), true, "turning Goblin Mode off turns Ask Mode on")
		AssertEq(Coord.ReadMode({ isSellTab = true }), BuyMode.ASK, "the Sell tab asks in Ask Mode")

		local seen = {}
		Agio.Events.On("CONFIG_CHANGED", function(key, value)
			if key == "ahAskMode" or key == "ahGoblinMode" then
				seen[key] = value
			end
		end)
		Cfg.Set("ahGoblinMode", true)
		Cfg.Set("ahAskMode", false)
		AssertEq(seen.ahGoblinMode, true, "CONFIG_CHANGED carries ahGoblinMode")
		AssertEq(seen.ahAskMode, false, "CONFIG_CHANGED carries ahAskMode")
		Cfg.Set("ahGoblinMode", false)
		Cfg.Set("ahAskMode", true)
	end)

	Test("Buy modules: a non-stackable row buys exactly that row, never the cheapest", function()
		local rows = {
			{ id = 1, isCommodity = false, qty = 1, price = 100 },
			{ id = 2, isCommodity = false, qty = 1, price = 50 },
		}
		local plan, reason = PlanRow({ maxStack = 1 }, rows[1], rows, "10")
		AssertEq(reason, "ok", "plan exists")
		AssertEq(plan.units, 1, "exactly one piece")
		AssertEq(plan.lots[1].offer.id, 1, "the clicked row is kept")
		AssertEq(plan.cost, 100, "its own price, not the cheapest")
		AssertEq(plan.exact, true, "marked as an exact-row purchase")
	end)

	Test("Buy tab: the quantity field is the same in every mode: one neutral placeholder and tooltip, no mode switch rewrites them", function()
		AssertEq(BV.TEXT.qty_placeholder.es, "Cant.", "the placeholder is neutral in Spanish")
		AssertEq(BV.TEXT.qty_placeholder.en, "Qty", "and in English")
		AssertEq(BV.TEXT.qty_placeholder_ask, nil, "there is no Quick-only placeholder any more")
		AssertEq(BV.TEXT.qty_placeholder.es:find("M", 1, true), nil, "no Máx/Max placeholder in any mode")
		AssertTrue(BV.TEXT.qty_tip_buy.es ~= nil and BV.TEXT.qty_tip_zero.es ~= nil, "one tooltip for the field in every mode")
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(view:find('placeholder = Agio.MODULES.BuyValidation.Text("qty_placeholder")', 1, true) ~= nil, "the field takes the one placeholder")
		AssertTrue(view:find('"qty_tip_buy"', 1, true) ~= nil and view:find('"qty_tip_zero"', 1, true) ~= nil, "the field takes the one tooltip")
		AssertEq(view:find("ahGoblinMode", 1, true), nil, "BuyView does not read the mode for the field, the legend or the lot")
		AssertEq(view:find("SyncAmountHint", 1, true), nil, "the field needs no re-sync on a mode switch")
		AssertEq(view:find("ApplyModePreferences", 1, true), nil, "the window has no mode-dependent preferences step")
	end)

	Test("Buy modules: every mode buys nothing from an empty field and asks for a quantity; a typed N is exact from the cheapest row", function()
		local rows = {
			{ id = 1, isCommodity = true, qty = 2, price = 100 },
			{ id = 2, isCommodity = true, qty = 11, price = 120 },
			{ id = 3, isCommodity = true, qty = 10, price = 200 },
		}
		local none, reason = PlanRow({ maxStack = 20 }, rows[2], rows, "")
		AssertEq(none, nil, "an empty field plans nothing, so nothing is bought")
		AssertEq(reason, "qty_required", "and asks for a quantity")
		local exact = PlanRow({ maxStack = 20 }, rows[2], rows, "7")
		AssertEq(exact.units, 7, "a typed 7 is exactly 7")
		AssertEq(exact.lots[1].offer.id, 1, "from the cheapest row")
		AssertEq(exact.lots[1].take, 2, "the cheapest row gives its 2")
		AssertEq(exact.lots[2].take, 5, "then 5 from the next row")
	end)

	Test("Buy modules: the clicked row's unit price is the ceiling; 0 buys nothing; an empty field is refused", function()
		local rows = {
			{ id = 1, isCommodity = true, qty = 2, price = 100 },
			{ id = 2, isCommodity = true, qty = 11, price = 120 },
			{ id = 3, isCommodity = true, qty = 10, price = 200 },
		}
		local typed = PlanRow({ maxStack = 20 }, rows[2], rows, "5")
		AssertEq(typed.units, 5, "typed quantity honored exactly")
		AssertEq(typed.lots[1].offer.id, 1, "starts at the cheapest row")
		AssertEq(typed.cost, 560, "2 x 100 + 3 x 120 from the cheapest")
		AssertEq(typed.maxUnitPrice, 120, "the clicked row is the ceiling")
		local capped = PlanRow({ maxStack = 20 }, rows[2], rows, "23")
		AssertEq(capped.units, 13, "only the 13 units at or below the clicked row's 120 are bought")
		AssertEq(capped.partial, true, "the rest is left aside: the price never rises")
		AssertEq(capped.maxUnitPrice, 120, "the plan never pays above the clicked row")
		local higher = PlanRow({ maxStack = 20 }, rows[3], rows, "23")
		AssertEq(higher.units, 23, "clicking the 200 row allows all 23")
		AssertEq(higher.partial, false, "fully covered")
		AssertEq(higher.maxUnitPrice, 200, "the ceiling is the row that was clicked")
		local over = PlanRow({ maxStack = 20 }, rows[2], rows, "99")
		AssertEq(over.units, 13, "more than on sale at the ceiling buys what exists")
		AssertEq(over.partial, true, "and says it is partial")
		local empty, emptyReason = PlanRow({ maxStack = 20 }, rows[2], rows, "")
		AssertEq(empty, nil, "an empty field buys nothing, in every mode")
		AssertEq(emptyReason, "qty_required", "it is refused as qty_required")
		local zero, zeroReason = PlanRow({ maxStack = 20 }, rows[2], rows, "0")
		AssertEq(zero, nil, "0 buys nothing")
		AssertEq(zeroReason, "empty", "0 is reported as empty")
	end)

	Test("Buy tab: the Cantidad field starts empty on every item, keeps its number after a completed purchase, and is never restored across items", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertEq(view:find("qtyByItem", 1, true), nil, "no per-item quantity memory is kept (qtyByItem removed, ah-quantity-max-default)")
		AssertTrue(view:find('quickQtyBox:SetValue(StacksMode() and 1 or 0)', 1, true) ~= nil, "switching item empties the field or defaults to 1 in stacks mode")
		AssertEq(view:find('quickQtyBox:SetText(item and (qtyByItem[item.key]', 1, true), nil, "no typed value is restored for another item")
		local after = view:match("local function AfterPurchaseDone%(%)(.-)\n\tend")
		AssertTrue(after ~= nil and after:find("ClearHighlights()", 1, true) ~= nil, "a completed purchase drops the highlights and the batch")
		AssertEq(after and after:find("ResetAmountToDefault()", 1, true), nil, "a completed purchase keeps the field's number (owner rule): it is never reset")
		AssertTrue(view:find("toast_partial", 1, true) ~= nil, "a partial purchase says how many units it bought")
		AssertEq(view:find("toast_qty_required", 1, true), nil, "the old empty-buys-nothing toast is gone")
		AssertEq(BV.Text("qty_placeholder"), "Cant.", "the placeholder is the neutral Cant.")
		AssertTrue(BV.TEXT.qty_placeholder.en == "Qty", "and Qty in English")
	end)

	Test("Buy modules: the cumulative walk is gone: only the profit batch exists", function()
		local rows = {
			{ qty = 2 },
			{ qty = 11 },
			{ qty = 7 },
		}
		AssertEq(BV.CumulativeUnits, nil, "the cumulative walk is gone: only the profit batch exists")
	end)

	-- ---------------------------------------------------------------------------
	-- Profit-only Max batch: the core AH cut helper owns P_net (5 % / 15 %)
	-- ---------------------------------------------------------------------------
	Test("Buy modules: the profit batch uses the core AH cut helper and skips non-profitable rows", function()
		AssertEq(Lot.NetAfterCut(10000), Agio.CalcAHNet(10000), "P_net calls the core helper, not a local formula")
		AssertEq(Lot.NetAfterCut(10000), 9500, "5 % faction cut")
		-- The cut follows the open house (Core/AHHouse.lua): the neutral house is open here.
		local prevOpenHouse = Agio.AH.GetOpenHouse
		Agio.AH.GetOpenHouse = function() return "neutral" end
		AssertEq(Lot.NetAfterCut(10000), 8500, "15 % neutral cut through the same core helper")
		Agio.AH.GetOpenHouse = prevOpenHouse

		local offers = {
			{ qty = 2, price = 9000 },   -- profit (2400 under the 12000 target's net)
			{ qty = 5, price = 9600 },   -- profit (1800)
			{ qty = 3, price = 9600 },   -- profit (1800)
			{ qty = 10, price = 12000 }, -- target row, no margin after the cut
		}
		local batch = Lot.ProfitBatch(offers, 4)
		AssertEq(batch.targetPrice, 12000, "the clicked row sets the resale target")
		AssertEq(batch.netTarget, Agio.CalcAHNet(12000), "P_net uses the core helper")
		AssertEq(batch.units, 10, "only rows 1..3 are profitable (2 + 5 + 3)")
		AssertEq(batch.cost, 2 * 9000 + 5 * 9600 + 3 * 9600, "cost of the profitable rows only")
		AssertEq(batch.rows[4], nil, "the target row has no margin after the cut")
		AssertEq(batch.rows[1], batch.netTarget - 9000, "FLIP = P_net - unitPrice")
		AssertEq(batch.rows[2], batch.netTarget - 9600, "FLIP for row 2")
		AssertTrue(batch.profit > 0 and batch.roiPct > 0, "net profit and ROI are computed")

		local noMargin = Lot.ProfitBatch({ { qty = 1, price = 950 }, { qty = 1, price = 960 } }, 2)
		AssertEq(noMargin.units, 0, "a batch with no profitable row sums nothing")
		AssertEq(next(noMargin.rows), nil, "and paints nothing")
	end)

	Test("Buy modules: a row's profit at the highlighted/middle-click target uses the same calculation as ProfitBatch", function()
		local offers = {
			{ qty = 2, price = 9000 },
			{ qty = 5, price = 9600 },
			{ qty = 3, price = 9600 },
			{ qty = 10, price = 12000 },
		}
		local batch = Lot.ProfitBatch(offers, 4)
		AssertEq(Lot.RowProfitAtTarget(offers[1], 12000), batch.rows[1] * offers[1].qty, "row 1 total profit uses P_net - unit price")
		AssertEq(Lot.RowProfitAtTarget(offers[2], 12000), batch.rows[2] * offers[2].qty, "row 2 total profit")
		AssertEq(Lot.RowProfitAtTarget(offers[4], 12000), (Agio.CalcAHNet(12000) - 12000) * offers[4].qty, "the target row has the cut as a loss")
		AssertEq(Lot.RowProfitAtTarget(offers[1], 0), nil, "no target price: no profit")
		local stack = { qty = 20, price = 10000, unitPrice = 500, isCommodity = false }
		AssertEq(Lot.RowProfitAtTarget(stack, 1000), Agio.CalcAHNet(1000) * 20 - 10000, "a non-commodity stack costs its whole buyout")
	end)

	Test("Buy modules: the profit batch targets the UNIT price of non-commodity offers", function()
		local rows = {
			{ qty = 2, price = 18000, unitPrice = 9000 },
			{ qty = 4, price = 24000, unitPrice = 6000 },
			{ qty = 1, price = 15000, unitPrice = 15000 }, -- target row (whole-stack buyout in price)
		}
		local batch = Lot.ProfitBatch(rows, 3)
		AssertEq(batch.targetPrice, 15000, "the target is the unit price, not the stack buyout")
		AssertEq(batch.netTarget, Agio.CalcAHNet(15000), "P_net from the core helper")
		AssertEq(batch.units, 6, "the two cheaper lots are profitable")
		AssertEq(batch.cost, 9000 * 2 + 6000 * 4, "cost uses the unit price times the lot quantity")
		AssertEq(batch.rows[3], nil, "the target lot has no margin after the cut")
	end)

	Test("Buy modules: strict buyout validation rejects a missing, changed or rotated auction", function()
		local expected = { auctionID = 7, itemID = 2589, qty = 3, buyout = 300 }
		local ok, reason, amount = BV.ValidateBuyout(expected, { auctionID = 7, itemID = 2589, quantity = 3, buyoutAmount = 300 })
		AssertEq(ok, true, "same auction, item, quantity and buyout")
		AssertEq(reason, "ok", "reason ok")
		AssertEq(amount, 300, "the exact whole-stack buyout is returned")

		ok, reason = BV.ValidateBuyout(expected, { auctionID = 7, itemID = 2589, quantity = 3, buyoutAmount = 0 })
		AssertEq(ok, false, "no buyout -> abort")
		AssertEq(reason, "no_buyout", "no_buyout")
		ok, reason = BV.ValidateBuyout(expected, nil)
		AssertEq(ok, false, "no live row -> abort")
		AssertEq(reason, "no_live_row", "no_live_row")
		ok, reason = BV.ValidateBuyout(expected, { auctionID = 7, itemID = 2589, quantity = 3, buyoutAmount = 350 })
		AssertEq(ok, false, "a different amount -> abort, never a bid")
		AssertEq(reason, "buyout_changed", "buyout_changed")
		ok, reason = BV.ValidateBuyout(expected, { auctionID = 8, itemID = 2589, quantity = 3, buyoutAmount = 300 })
		AssertEq(ok, false, "a rotated auctionID -> abort")
		AssertEq(reason, "auction_mismatch", "auction_mismatch")
		ok, reason = BV.ValidateBuyout(expected, { auctionID = 7, itemID = 2590, quantity = 3, buyoutAmount = 300 })
		AssertEq(ok, false, "a different item -> abort")
		AssertEq(reason, "item_mismatch", "item_mismatch")
		ok, reason = BV.ValidateBuyout(expected, { auctionID = 7, itemID = 2589, quantity = 4, buyoutAmount = 300 })
		AssertEq(ok, false, "a changed quantity -> abort")
		AssertEq(reason, "qty_mismatch", "qty_mismatch")
	end)

	Test("Buy modules: nothing on sale blocks the row plan", function()
		local plan, reason = PlanRow({ maxStack = 20 }, { qty = 5, price = 10 }, {}, "5")
		AssertEq(plan, nil, "no plan")
		AssertEq(reason, "unavailable", "reason")
	end)

	-- ---------------------------------------------------------------------------
	-- Category scope: a text search is global
	-- ---------------------------------------------------------------------------
	Test("Buy modules: a text search ignores the selected category; an empty query keeps it", function()
		local f, i = Lists.SearchScope("fire", { "cat" }, "impl")
		AssertEq(f, nil, "text search drops the category filter")
		AssertEq(i, nil, "text search drops the implicit filter")
		f, i = Lists.SearchScope("   ", { "cat" }, "impl")
		AssertEq(f[1], "cat", "blank text keeps the category")
		AssertEq(i, "impl", "blank text keeps the implicit filter")
	end)

	-- ---------------------------------------------------------------------------
	-- Click actions: the middle click is a true no-op when disabled (Buy and Sell rows share it)
	-- ---------------------------------------------------------------------------
	Test("Buy modules: row clicks: left selects, middle marks the radar in both modes", function()
		AssertEq(Grid.RowClickAction("LeftButton", true), RowAction.SELECT, "left click selects (goblin)")
		AssertEq(Grid.RowClickAction("LeftButton", false), RowAction.SELECT, "left click selects (normal)")
		AssertEq(Grid.RowClickAction("MiddleButton", true), RowAction.RADAR, "Goblin Mode: middle marks the radar")
		AssertEq(Grid.RowClickAction("MiddleButtonUp", true), RowAction.RADAR, "Goblin Mode: middle up marks the radar")
		AssertEq(Grid.RowClickAction("MiddleButton", false), RowAction.RADAR, "Ask Mode: middle marks the radar too")
		AssertEq(Grid.RowClickAction("MiddleButtonUp", nil), RowAction.RADAR, "the mode does not matter")
	end)

	Test("Sell tab: the row click compares the action with the enum values, not with lowercase strings", function()
		local h = assert(io.open("Agio_AH/UI/SellView.lua", "rb")); local view = (h:read("*a"):gsub("\r\n", "\n")); h:close()
		AssertEq(view:find("Agio.Enums.RowClickAction.RADAR", 1, true) ~= nil, true, "the Sell row marks the radar through the enum")
		AssertEq(view:find("action == \"radar\"", 1, true), nil, "no lowercase radar comparison")
		AssertEq(view:find("action == \"none\"", 1, true), nil, "no lowercase none comparison")
	end)

	-- ---------------------------------------------------------------------------
	-- Confirmation: units and total for more than one unit
	-- ---------------------------------------------------------------------------
	Test("Buy modules: totals and no extra unit confirmation (quick purchases)", function()
		AssertEq(BV.NeedsUnitConfirm, nil, "no multi-unit confirmation rule exists any more")
		AssertEq(BV.TotalCost(commodity, 9), 9000, "commodity total is unit price times units")
		AssertEq(BV.TotalCost(stack, 20), 50000, "a whole auction costs its price")
		AssertEq(BV.TotalCost({ isFlipSweep = true, isCommodity = true, price = 10, maxTotalCost = 77 }, 7), 77, "sweep total")
	end)

	-- ---------------------------------------------------------------------------
	-- UI wiring: the Max button follows the preference, live, in the Buy and Sell tabs
	-- ---------------------------------------------------------------------------
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(t, k)
				-- Only WoW widget methods (capitalised) exist; plain fields such as _label stay nil.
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

	-- Builds a view with a fake client. Each Theme button is tagged with its label so the Max button
	-- can be found by its text.
	local function BuildView(buildFn)
		local prevCreateFrame = _G.CreateFrame
		local prevCreateButton = Agio.Theme.Button.Create
		local buttons, edits = {}, {}
		-- Every EditBox the view creates, in creation order: the text boxes and the inline numeric fields alike.
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			if kind == "EditBox" then
				edits[#edits + 1] = w
			end
			return w
		end
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = prevCreateButton(parent, opts, ...)
			if type(b) == "table" then
				b._testLabel = type(opts) == "table" and opts.text or opts
				buttons[#buttons + 1] = b
			end
			return b
		end
		local ok, result = pcall(buildFn, NewWidget("Frame"), NewWidget("Frame"), function() end)
		_G.CreateFrame = prevCreateFrame
		Agio.Theme.Button.Create = prevCreateButton
		AssertTrue(ok, "the view builds with the fake client: " .. tostring(result))
		-- The first edit box created by the Buy view is its search box.
		return result, buttons, edits
	end

	-- Runs fn with the fake frames in place: a selection builds rows and boxes after the view is built.
	local function WithFrames(fn)
		local prev = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		local ok, err = pcall(fn)
		_G.CreateFrame = prev
		AssertTrue(ok, tostring(err))
	end

	-- A user edit of the quantity field: the text the client holds after the keystroke, with its scripts and hooks.
	local function UserType(box, text)
		box._text = text
		if box._scripts.OnTextChanged then
			box._scripts.OnTextChanged(box, true)
		end
	end

	Test("Buy quantity: the field holds the units on sale of the selected item, 0212391293 is held to them, and fewer offers lower it", function()
		WithFrames(function()
		local root = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		local offers = {
			{ isCommodity = true, itemID = 2589, price = 100, unitPrice = 100, qty = 5 },
			{ isCommodity = true, itemID = 2589, price = 120, unitPrice = 120, qty = 7 },
			{ isCommodity = true, itemID = 2589, price = 150, unitPrice = 150, qty = 9 },
		}
		local item = { id = 2589, key = "i:2589", name = "Lino", maxStack = 20, isCommodity = true, itemKey = { itemID = 2589 }, offers = offers }
		root:SelectItemForTests(item)
		local box = root:QuantityBoxForTests()
		UserType(box.editBox, "0212391293")
		AssertEq(box.editBox:GetText(), "21", "the field shows the 21 units on sale, not the typed number")
		AssertEq(box:GetValue(), 21, "and reads 21")
		box:SetValue(21)
		item.offers = { offers[1] }
		root:SelectItemForTests(item)
		AssertEq(box:GetValue(), 5, "the same item with fewer units on sale lowers the field to them")
		AssertEq(box.editBox:GetText(), "5", "and shows 5")
		root:Hide() -- a shown view would search on every later Full Scan (the listeners stay registered)
		end)
	end)

	Test("Buy quantity: while the offers are not read, the field holds the copper limit and does not block typing", function()
		WithFrames(function()
		local root = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		local item = { id = 2590, key = "i:2590", name = "Hierba", maxStack = 20, isCommodity = true, itemKey = { itemID = 2590 } }
		root:SelectItemForTests(item)
		local box = root:QuantityBoxForTests()
		UserType(box.editBox, "212391293")
		AssertEq(box:GetValue(), 212391293, "a number under the safe limit is kept while nothing is read")
		root:Hide() -- a shown view would search on every later Full Scan (the listeners stay registered)
		end)
	end)

	Test("Buy quantity: in stacks mode the field counts the stacks that make the units on sale", function()
		WithFrames(function()
		local savedUnit = Agio.db.ahQtyUnit
		Agio.db.ahQtyUnit = "stacks"
		local root
		local ok, err = pcall(function()
			root = BuildView(function(parent, side, onBuy)
				return Agio.UI.BuyView.Create(parent, side, onBuy)
			end)
			local offers = {
				{ isCommodity = true, itemID = 2591, price = 100, unitPrice = 100, qty = 15 },
				{ isCommodity = true, itemID = 2591, price = 120, unitPrice = 120, qty = 10 },
			}
			local item = { id = 2591, key = "i:2591", name = "Pieza", maxStack = 20, isCommodity = true, itemKey = { itemID = 2591 }, offers = offers }
			root:SelectItemForTests(item)
			local box = root:QuantityBoxForTests()
			AssertEq(box:GetValue(), 1, "stacks mode opens on one stack")
			UserType(box.editBox, "0212391293")
			AssertEq(box:GetValue(), 2, "25 units on sale are 2 stacks of 20: the field holds 2")
		end)
		Agio.db.ahQtyUnit = savedUnit
		if root then root:Hide() end -- hidden even when an assertion failed: a shown view searches on every Full Scan
		AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Buy quantity: an item of a materials search opens in units with what is left to buy, and a purchase lowers it", function()
		WithFrames(function()
		local savedUnit = Agio.db.ahQtyUnit
		Agio.db.ahQtyUnit = "max"
		local root
		local ok, err = pcall(function()
			root = BuildView(function(parent, side, onBuy)
				return Agio.UI.BuyView.Create(parent, side, onBuy)
			end)
			local function Item(id, wanted)
				return { id = id, key = "i:" .. id, name = "Lino", maxStack = 20, isCommodity = true, itemKey = { itemID = id }, wantedQty = wanted,
					offers = { { isCommodity = true, itemID = id, price = 100, unitPrice = 100, qty = 15 } } }
			end
			local box = root:QuantityBoxForTests()
			root:SelectItemForTests(Item(2592, 12))
			AssertEq(Agio.Config.Get("ahQtyUnit"), "units", "the field is on Cantidad, whatever unit was used before")
			AssertEq(box:GetValue(), 12, "with the 12 units that are missing")
			root:SelectItemForTests(Item(2593, 40))
			AssertEq(box:GetValue(), 15, "never more than the units on sale")
			root:SelectItemForTests(Item(2594, nil))
			AssertEq(box:GetValue(), 0, "an item of any other list starts empty, as always")
		end)
		Agio.db.ahQtyUnit = savedUnit
		if root then root:Hide() end
		AssertTrue(ok, tostring(err))
		end)
	end)

	Test("Buy tab: has no Max button", function()
		local _, buttons = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		for i = 1, #buttons do
			AssertEq(buttons[i]._testLabel ~= "Máx", true, "no button labelled Máx in the Buy tab")
		end
	end)

	-- ---------------------------------------------------------------------------
	-- Favorites search: the old favorites-only filter is gone (Favorites is a buy list)
	-- ---------------------------------------------------------------------------
	Test("Buy modules: the favorites-only filter helper is gone; SearchScope stays for categories", function()
		AssertEq(Lists.FilterFavorites, nil, "no favorites-only filter helper")
		AssertEq(Lists.GetFavoritesScope, nil, "no favorites scope helper")
		AssertEq(type(Lists.SearchScope), "function", "the category search scope helper stays")
	end)

	-- ---------------------------------------------------------------------------
	-- Category scope: a text search is global
	-- ---------------------------------------------------------------------------
	Test("Buy modules: a text search ignores the selected category; an empty query keeps it", function()
		local f, i = Lists.SearchScope("fire", { "cat" }, "impl")
		AssertEq(f, nil, "text search drops the category filter")
		AssertEq(i, nil, "text search drops the implicit filter")
		f, i = Lists.SearchScope("   ", { "cat" }, "impl")
		AssertEq(f[1], "cat", "blank text keeps the category")
		AssertEq(i, "impl", "blank text keeps the implicit filter")
	end)

	-- ---------------------------------------------------------------------------
	-- Click actions: the middle click is a true no-op when disabled (Buy and Sell rows share it)
	-- ---------------------------------------------------------------------------
	Test("Buy modules: row clicks: left selects, middle marks the radar in both modes", function()
		AssertEq(Grid.RowClickAction("LeftButton", true), RowAction.SELECT, "left click selects (goblin)")
		AssertEq(Grid.RowClickAction("LeftButton", false), RowAction.SELECT, "left click selects (normal)")
		AssertEq(Grid.RowClickAction("MiddleButton", true), RowAction.RADAR, "Goblin Mode: middle marks the radar")
		AssertEq(Grid.RowClickAction("MiddleButtonUp", true), RowAction.RADAR, "Goblin Mode: middle up marks the radar")
		AssertEq(Grid.RowClickAction("MiddleButton", false), RowAction.RADAR, "Ask Mode: middle marks the radar too")
		AssertEq(Grid.RowClickAction("MiddleButtonUp", nil), RowAction.RADAR, "the mode does not matter")
	end)

	Test("Sell tab: the row click compares the action with the enum values, not with lowercase strings", function()
		local h = assert(io.open("Agio_AH/UI/SellView.lua", "rb")); local view = (h:read("*a"):gsub("\r\n", "\n")); h:close()
		AssertEq(view:find("Agio.Enums.RowClickAction.RADAR", 1, true) ~= nil, true, "the Sell row marks the radar through the enum")
		AssertEq(view:find("action == \"radar\"", 1, true), nil, "no lowercase radar comparison")
		AssertEq(view:find("action == \"none\"", 1, true), nil, "no lowercase none comparison")
	end)

	-- ---------------------------------------------------------------------------
	-- Confirmation: units and total for more than one unit
	-- ---------------------------------------------------------------------------
	Test("Buy modules: totals and no extra unit confirmation (quick purchases)", function()
		AssertEq(BV.NeedsUnitConfirm, nil, "no multi-unit confirmation rule exists any more")
		AssertEq(BV.TotalCost(commodity, 9), 9000, "commodity total is unit price times units")
		AssertEq(BV.TotalCost(stack, 20), 50000, "a whole auction costs its price")
		AssertEq(BV.TotalCost({ isFlipSweep = true, isCommodity = true, price = 10, maxTotalCost = 77 }, 7), 77, "sweep total")
	end)

	-- ---------------------------------------------------------------------------
	-- UI wiring: the Max button follows the preference, live, in the Buy and Sell tabs
	-- ---------------------------------------------------------------------------
	local function NewWidget(kind)
		local w = { _kind = kind, _shown = true, _text = "", _scripts = {} }
		return setmetatable(w, {
			__index = function(t, k)
				-- Only WoW widget methods (capitalised) exist; plain fields such as _label stay nil.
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

	-- Builds a view with a fake client. Each Theme button is tagged with its label so the Max button
	-- can be found by its text.
	local function BuildView(buildFn)
		local prevCreateFrame = _G.CreateFrame
		local prevCreateButton = Agio.Theme.Button.Create
		local buttons, edits = {}, {}
		-- Every EditBox the view creates, in creation order: the text boxes and the inline numeric fields alike.
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			if kind == "EditBox" then
				edits[#edits + 1] = w
			end
			return w
		end
		Agio.Theme.Button.Create = function(parent, opts, ...)
			local b = prevCreateButton(parent, opts, ...)
			if type(b) == "table" then
				b._testLabel = type(opts) == "table" and opts.text or opts
				buttons[#buttons + 1] = b
			end
			return b
		end
		local ok, result = pcall(buildFn, NewWidget("Frame"), NewWidget("Frame"), function() end)
		_G.CreateFrame = prevCreateFrame
		Agio.Theme.Button.Create = prevCreateButton
		AssertTrue(ok, "the view builds with the fake client: " .. tostring(result))
		-- The first edit box created by the Buy view is its search box.
		return result, buttons, edits
	end

	Test("Buy tab: has no Max button", function()
		local _, buttons = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		for i = 1, #buttons do
			AssertEq(buttons[i]._testLabel ~= "Máx", true, "no button labelled Máx in the Buy tab")
		end
	end)

	Test("Buy tab: the tabs are Categorías and Más vendidos; a text search queries the auction house in Categorías", function()
		local prevLayout = Agio.db.windowLayout and Agio.db.windowLayout.ah
		local savedTab = prevLayout and prevLayout.buyListTab or nil
		if prevLayout then prevLayout.buyListTab = nil end
		local prevCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		local prev = { avail = Agio.AH.Api.IsAvailable, browse = Agio.AH.Query.Browse, ready = Agio.AH.Gate.IsReadyToSend }
		Agio.AH.Gate.IsReadyToSend = function() return true end
		Agio.AH.Api.IsAvailable = function() return true end
		local calls = {}
		Agio.AH.Query.Browse = function(q) calls[#calls + 1] = tostring(q); return true end
		local ok, err = pcall(function()
			local _, buttons, edits = BuildView(function(parent, side, onBuy)
				return Agio.UI.BuyView.Create(parent, side, onBuy)
			end)
			local labels = {}
			for i = 1, #buttons do labels[#labels + 1] = buttons[i]._testLabel end
			local all = table.concat(labels, ",")
			AssertTrue(all:find("Categorías", 1, true) or all:find("Categories", 1, true), "Categorías tab exists")
			AssertTrue(all:find("Más vendidos", 1, true) or all:find("Top sellers", 1, true), "Más vendidos tab exists")
			AssertEq(all:find("Favoritos", 1, true), nil, "no Favoritos tab in Spanish")
			AssertEq(all:find("Favorites", 1, true), nil, "no Favorites tab in English")
			local search = edits[1]
			AssertTrue(search ~= nil, "the Buy view has a search box")
			search:SetText("#2")
			search:GetScript("OnTextChanged")(search, true)
			search:GetScript("OnEnterPressed")(search)
			AssertEq(#calls, 1, "a text search sends the browse query in Categorías")
			AssertEq(calls[1], "#2", "with the typed text")
		end)
		Agio.AH.Api.IsAvailable, Agio.AH.Query.Browse, Agio.AH.Gate.IsReadyToSend = prev.avail, prev.browse, prev.ready
		_G.CreateFrame = prevCreateFrame
		if prevLayout then prevLayout.buyListTab = savedTab end
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell tab: the buy-amount box has no Max button (only the post quantity keeps its own)", function()
		local _, buttons = BuildView(function(parent, side, onBuy)
			local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
		end)
		local count = 0
		for i = 1, #buttons do
			if buttons[i]._testLabel == "Máx" then count = count + 1 end
		end
		AssertEq(count, 1, "one Máx remains: the quantity to post")
	end)

	-- ---------------------------------------------------------------------------
	-- UI rule (AGENTS.md, docs/spec/03): the AH Comprar / Confirmar buttons are plain text.
	-- Scans every Lua file listed in the module TOC, so a future dynamic label fails here.
	-- ---------------------------------------------------------------------------
	Test("AH UI: Comprar and Confirmar buttons never show numbers, counters or dynamic quantities", function()
		local tocFile = assert(io.open("Agio_AH/Agio_AH.toc", "r"), "cannot open the AH TOC")
		local toc = tocFile:read("*a")
		tocFile:close()

		local function CheckLabel(path, lineNo, word, body, after)
			AssertTrue(body:find("%d") == nil, path .. ":" .. lineNo .. ": number in a " .. word .. " label: " .. body)
			AssertTrue(body:find("%%") == nil, path .. ":" .. lineNo .. ": format specifier in a " .. word .. " label: " .. body)
			AssertTrue(body:find("[%(%[%]]") == nil, path .. ":" .. lineNo .. ": counter in a " .. word .. " label: " .. body)
			AssertTrue(after:match("^%s*%.%.") == nil, path .. ":" .. lineNo .. ": dynamically built " .. word .. " label")
		end

		local scanned = 0
		for entry in toc:gmatch("[^\r\n]+") do
			entry = entry:gsub("^%s+", ""):gsub("%s+$", "")
			if entry:match("%.lua$") then
				local path = "Agio_AH/" .. entry:gsub("\\", "/")
				local fh = assert(io.open(path, "r"), "cannot open " .. path)
				local src = fh:read("*a")
				fh:close()
				scanned = scanned + 1
				local lineNo = 0
				for line in (src .. "\n"):gmatch("([^\n]*)\n") do
					lineNo = lineNo + 1
					line = line:gsub("\r$", "")
					local code = line:gsub("%-%-.*$", "") -- comments are not labels
					for _, quote in ipairs({ '"', "'" }) do
						for _, word in ipairs({ "Comprar", "Confirmar" }) do
							local pattern = quote .. "(" .. word .. "[^" .. quote .. "]*)" .. quote
							local from = 1
							while true do
								local _, closeAt, body = code:find(pattern, from)
								if not closeAt then break end
								from = closeAt + 1
								CheckLabel(path, lineNo, word, body, code:sub(closeAt + 1))
							end
						end
					end
				end
			end
		end
		AssertTrue(scanned > 0, "the AH TOC lists at least one Lua file")
	end)

	-- Every buy/confirm label update goes through the static helper. A count, tostring(),
	-- string.format() or concatenation would fail here, and the AH row button never shows dots.
	Test("AH UI: buy and confirm labels are static and never show waiting dots", function()
		local files = {
			"Agio_AH/UI/OfferGrid.lua", "Agio_AH/UI/BuyView.lua", "Agio_AH/UI/BuyHeader.lua", "Agio_AH/UI/BuyFlipBar.lua",
			"Agio_AH/Modules/Buy/BuyQueries.lua", "Agio_AH/UI/AHFrame.lua",
			"Agio_AH/UI/SellView.lua", "Agio_AH/UI/SniperView.lua",
		}
		local binds = 0
		for i = 1, #files do
			local fh = assert(io.open(files[i], "r"), "cannot open " .. files[i])
			local src = fh:read("*a")
			fh:close()
			AssertEq(src:find('SetText("...")', 1, true), nil, files[i] .. ": dots label")
			AssertEq(src:find('SetText(".")', 1, true), nil, files[i] .. ": single-dot label")
			AssertEq(src:find("StartButtonWait", 1, true), nil, files[i] .. ": waiting dots on an AH button")
			AssertEq(src:find("_pending", 1, true), nil, files[i] .. ": no purchase state hangs from a frame")
			AssertEq(src:find('== "Confirmar"', 1, true), nil, files[i] .. ": no decision from the visible text")
			AssertEq(src:find('== "Comprar"', 1, true), nil, files[i] .. ": no decision from the visible text")
			for _ in src:gmatch("BindBuyButton%(") do binds = binds + 1 end
		end
		AssertTrue(binds > 0, "the rows bind their buttons to the offer state")
		local function ReadSource(path)
			local fh = assert(io.open(path, "r"), "cannot open " .. path)
			local text = fh:read("*a")
			fh:close()
			return text
		end
		local grid = ReadSource("Agio_AH/UI/OfferGrid.lua")
		AssertTrue(grid:find('BV.Text("btn_confirm")', 1, true) ~= nil, "the confirm label is the plain i18n key")
		AssertTrue(grid:find('BV.Text("btn_buy")', 1, true) ~= nil, "the buy label is the plain i18n key")
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(frame:find("AH_BUSY_TIMEOUT", 1, true) ~= nil, "the busy timeout releases the pending purchase")
		AssertTrue(frame:find("Coordinator.Reset()", 1, true) ~= nil, "through the coordinator")
		local coord = ReadSource("Agio_AH/Modules/Buy/BuyCoordinator.lua")
		AssertTrue(coord:find("local states", 1, true) ~= nil, "the pending state is keyed by the offer, not a volatile index")
	end)

	-- ---------------------------------------------------------------------------
	-- Stackable (maxStack > 1) vs non-stackable (maxStack == 1)
	-- ---------------------------------------------------------------------------
	Test("Buy modules: maxStack 1 is non-stackable, maxStack > 1 is stackable and always bulk-buyable", function()
		local prevItem, prevGlobalInfo = _G.C_Item, _G.GetItemInfo
		Agio.ItemInfo.ResetForTests()
		_G.C_Item = {
			GetItemInfo = function(id)
				if id == 11 then
					return "Hierba", nil, 1, 1, 1, "", "", 20
				end
				if id == 12 then
					return "Espada", nil, 2, 1, 1, "", "", 1
				end
				return nil
			end,
		}
		AssertEq(Agio.ItemInfo.Resolve(11), 20, "the 8th GetItemInfo return is maxStack (stackable)")
		AssertEq(Agio.ItemInfo.Resolve(12), 1, "maxStack 1 from the client (non-stackable)")
		AssertEq(Agio.ItemInfo.Classify(12), "non_stackable", "client maxStack 1 is non-stackable")
		AssertEq(Agio.ItemInfo.Resolve(13), nil, "an uncached item returns nil and is asked once")
		_G.C_Item = prevItem
		Agio.ItemInfo.ResetForTests()
		AssertEq(Agio.ItemInfo.Resolve({ maxStack = 1 }), 1, "ItemInfo reads an explicit maxStack")
		-- A client table answer names the stack count itemStackCount (and older answers maxStack): both are read.
		_G.C_Item = { GetItemInfo = function() return { itemName = "Espada", itemStackCount = 1 } end }
		Agio.ItemInfo.ResetForTests()
		AssertEq(Agio.ItemInfo.Resolve(12), 1, "a table answer with itemStackCount = 1 resolves non-stackable")
		-- C_Item with no answer falls back to the legacy global.
		_G.C_Item = { GetItemInfo = function() return nil end }
		_G.GetItemInfo = function() return "Espada", nil, 2, 1, 1, "", "", 1 end
		Agio.ItemInfo.ResetForTests()
		AssertEq(Agio.ItemInfo.Resolve(12), 1, "the legacy GetItemInfo answer resolves non-stackable when C_Item is empty")
		_G.GetItemInfo = prevGlobalInfo
		_G.C_Item = prevItem
		Agio.ItemInfo.ResetForTests()
		AssertEq(Agio.ItemInfo.Classify({ maxStack = 1 }), "non_stackable", "maxStack 1 is non-stackable")
		AssertEq(Agio.ItemInfo.Classify({ maxStack = 20 }), "stackable", "maxStack 20 is stackable")
		AssertTrue(BV.IsNonStackable({ maxStack = 1 }), "weapon/armor/recipe/pet/mount/bag")
		AssertEq(BV.IsNonStackable({ maxStack = 20 }), false, "materials, ore, herbs, cloth, consumables")
		AssertEq(BV.IsNonStackable({}), false, "uncached metadata keeps the legacy stackable behaviour")
		-- The purchase route follows the offer: an item auction has no market-wide quantity, even
		-- when the item is stackable or its maxStack is still uncached.
		AssertEq(BV.ShowQuantity({ maxStack = 20, isCommodity = false }), false, "item auctions hide Cantidad")
		AssertEq(BV.ShowQuantity({ maxStack = 20, isCommodity = true }), true, "commodities keep Cantidad")
		AssertEq(BV.ShowQuantity({ isCommodity = false }), false, "an uncached item auction hides Cantidad")
	end)

	Test("Buy modules: cheapest-first purchase walks the offers until the quantity is covered", function()
		local offers = {
			{ id = 1, isCommodity = true, qty = 10, price = 100 },
			{ id = 2, isCommodity = true, qty = 5, price = 100 },
			{ id = 3, isCommodity = true, qty = 100, price = 200 },
		}
		local plan, reason = BV.PlanCheapestPurchase(offers, 12)
		AssertEq(reason, "ok", "plan exists")
		AssertEq(plan.units, 12, "covers the asked quantity")
		AssertEq(plan.cost, 1200, "exact cost at the cheapest prices")
		AssertEq(plan.maxUnitPrice, 100, "safe-buy ceiling is the highest unit used")
		AssertEq(plan.partial, false, "fully covered")
		AssertEq(#plan.lots, 2, "two price levels used")
		AssertEq(plan.lots[1].offer.id, 2, "same price: the smaller lot goes first")
		AssertEq(plan.lots[1].take, 5, "small lot fully taken")
		AssertEq(plan.lots[2].take, 7, "then part of the bigger lot")

		local partial = BV.PlanCheapestPurchase({ { isCommodity = true, qty = 3, price = 50 } }, 10)
		AssertEq(partial.units, 3, "buys what exists")
		AssertEq(partial.partial, true, "reports a partial fill")
		AssertEq(BV.PlanCheapestPurchase(offers, 0), nil, "no quantity, no plan")
		AssertEq(BV.PlanCheapestPurchase({}, 5), nil, "no offers, no plan")
	end)

	Test("Buy modules: cheapest-first purchase never splits a non-commodity auction", function()
		local offers = {
			{ id = 1, isCommodity = false, qty = 5, price = 100 },
			{ id = 2, isCommodity = false, qty = 1, price = 120 },
			{ id = 3, isCommodity = false, qty = 2, price = 130 },
		}
		local plan = BV.PlanCheapestPurchase(offers, 2)
		AssertEq(plan.units, 1, "only lots that fit are taken, never split")
		AssertEq(plan.cost, 120, "bought the single-unit lot")
		AssertEq(plan.maxUnitPrice, 120, "ceiling is that lot's price")
		AssertEq(#plan.lots, 1, "one atomic auction")
		AssertEq(plan.lots[1].offer.id, 2, "the 5-unit lot that would overshoot is skipped")
	end)

	-- ---------------------------------------------------------------------------
	-- UI wiring for the new rules
	-- ---------------------------------------------------------------------------
	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = (fh:read("*a"):gsub(string.char(13), ""))
		fh:close()
		return src
	end

	Test("i18n: the wallet warning and the new purchase toast have es and en, with the percentage derived from the ratio", function()
		local prevLocale = _G.GetLocale
		local function In(locale, fn)
			_G.GetLocale = function() return locale end
			local ok, err = pcall(fn)
			_G.GetLocale = prevLocale
			assert(ok, err)
		end
		local pct = math.floor(Lot.WALLET_SPEND_WARN_RATIO * 100 + 0.5)
		AssertEq(pct, 25, "the ratio is 25 %")
		for _, key in ipairs({ "wallet_warning", "toast_no_auction_id" }) do
			AssertTrue(type(BV.TEXT[key].es) == "string" and BV.TEXT[key].es ~= "", key .. " has es")
			AssertTrue(type(BV.TEXT[key].en) == "string" and BV.TEXT[key].en ~= "", key .. " has en")
		end
		In("esMX", function()
			AssertTrue(Lot.WalletWarningText():find("El gasto supera el " .. pct .. "% de tu oro", 1, true) ~= nil, "es warning")
			AssertTrue(BV.Text("toast_no_auction_id"):find("Esta subasta no se puede comprar", 1, true) ~= nil, "es toast")
		end)
		In("enUS", function()
			AssertTrue(Lot.WalletWarningText():find("Spend is over " .. pct .. "% of your gold", 1, true) ~= nil, "en warning")
			AssertTrue(BV.Text("toast_no_auction_id"):find("cannot be bought", 1, true) ~= nil, "en toast")
		end)
		-- The number follows the constant: a different ratio changes the text with no edit to the string.
		local prevRatio = Lot.WALLET_SPEND_WARN_RATIO
		AssertEq(BV.Text("unknown_key"), "unknown_key", "an unknown key returns itself")
		AssertEq(prevRatio, Lot.WALLET_SPEND_WARN_RATIO, "the ratio is untouched")
		local src = ReadSource("Agio_AH/Modules/Buy/BuyLot.lua")
		AssertTrue(src:find("WALLET_SPEND_WARN_RATIO * 100", 1, true) ~= nil, "the percentage is computed from the ratio")
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertEq(frame:find("Esta subasta no se puede comprar", 1, true), nil, "the toast text is not fixed in AHFrame")
	end)

	Test("Sell tab: every selection opens on the maximum; a typed quantity lasts only while the item stays selected", function()
		local prevScan = Agio.AH.Post.ScanSellableBags
		local oreA = { key = "i:101", id = 101, name = "Ore A", maxStack = 20, bagQty = 37, quality = 1, icon = 134400 }
		local oreB = { key = "i:102", id = 102, name = "Ore B", maxStack = 20, bagQty = 12, quality = 1, icon = 134400 }
		local bags = { oreA }
		Agio.AH.Post.ScanSellableBags = function() return bags end
		local ok, err = pcall(function()
			local root, _, edits = BuildView(function(parent, side, onBuy)
				local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
			end)
			local function QtyBox()
				for i = 1, #edits do
					local text = edits[i]:GetText()
					if text == "37" or text == "5" or text == "12" then
						return edits[i]
					end
				end
			end
			local function Type(box, text)
				box:SetText(text)
				box:GetScript("OnTextChanged")(box, true)
			end
			local function Show(items)
				bags = items
				local prevCreate = _G.CreateFrame
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local okR, errR = pcall(root.Refresh, root)
				_G.CreateFrame = prevCreate
				assert(okR, errR)
			end
			Show({ oreA })
			local box = QtyBox()
			AssertTrue(box ~= nil, "the quantity box opens on a stack")
			AssertEq(box:GetText(), "37", "default: the whole bag, not the max stack")

			-- A typed value lasts while the item stays selected; coming back to the item opens on its maximum.
			Type(box, "5")
			Show({ oreB })
			AssertEq(box:GetText(), "12", "another item opens on its own default")
			Show({ oreA })
			AssertEq(box:GetText(), "37", "the typed quantity is not kept: the item opens on its maximum again")

			-- Clearing the box (empty or only spaces) and selecting the item again still opens on the maximum.
			Type(box, "")
			Show({ oreB })
			Show({ oreA })
			AssertEq(box:GetText(), "37", "an emptied box returns to the default")
			Type(box, "5")
			Type(box, "   ")
			Show({ oreB })
			Show({ oreA })
			AssertEq(box:GetText(), "37", "a box of spaces returns to the default")
		end)
		Agio.AH.Post.ScanSellableBags = prevScan
		AssertTrue(ok, tostring(err))
	end)

	Test("Buy tab: a row of an item auction is bought directly, never as a commodity", function()
		local src = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(src:find("offer.isCommodity == false", 1, true) ~= nil, "the row route follows the offer type")
		AssertTrue(src:find("lot.offer.isCommodity ~= true", 1, true) ~= nil,
			"a plan that reaches an item auction falls back to the direct lot")
		AssertEq(src:find("if Agio.MODULES.BuyValidation.IsNonStackable(selectedItem) then", 1, true), nil,
			"maxStack alone no longer decides the purchase route")
	end)

	Test("Sell tab: the posting quantity opens on the maximum every time the item is selected", function()
		-- The default is the whole bag, capped at the posting limit; a non-stackable item posts one piece.
		AssertEq(Planner.PostDefaultQty(nil), 1, "no item, one unit")
		AssertEq(Planner.PostDefaultQty({ maxStack = 1, bagQty = 5 }), 1, "a non-stackable item posts one piece")
		AssertEq(Planner.PostDefaultQty({ maxStack = 20, bagQty = 37 }), 37, "the whole bag, not the max stack")
		AssertEq(Planner.PostDefaultQty({ maxStack = 20, bagQty = 25 }), 25, "more than one stack is offered whole")
		AssertEq(Planner.PostDefaultQty({ maxStack = 20, bagQty = 520 }), 500, "520 in the bags opens on the posting limit")
		AssertEq(Planner.PostDefaultQty({ maxStack = 20, bagQty = 1000 }), 500, "1000 in the bags opens on the posting limit")
		AssertEq(Planner.PostDefaultQty({ bagQty = 9 }), 9, "an uncached item keeps the whole bag")
		AssertEq(Planner.PostDefaultQty({ bagQty = 1500 }), 500, "an uncached item is capped too")
		AssertEq(Planner.PostDefaultQty({ maxStack = 20, bagQty = 0 }), 1, "an empty item still offers one unit")

		local src = ReadSource("Agio_AH/UI/SellView.lua")
		AssertTrue(src:find("PostDefaultQty", 1, true) ~= nil, "the Sell tab uses the core default")
		AssertEq(src:find("qtyEdited", 1, true), nil, "the typed quantity is no longer remembered per item")
		AssertEq(src:find('qtyBox:SetText(tostring(math.min(it.bagQty or 1, 1)))', 1, true), nil,
			"selecting an item no longer forces 1")
	end)


	Test("Lists and tables: the rows, the empty states and the swap buttons follow the prototype", function()
		local buyNav = ReadSource("Agio_AH/UI/BuyNavPanel.lua")
		local buyView = assert(loadfile("../tests/buy_view_source.lua"))()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		local bags = ReadSource("Agio_AH/UI/SellBagsPanel.lua")
		local sniper = ReadSource("Agio_AH/UI/SniperView.lua")
		local auctions = ReadSource("Agio_AH/UI/AuctionsView.lua")
		local quick = ReadSource("Agio_AH/UI/QuickBuyList.lua")
		local grid = ReadSource("Agio_AH/UI/OfferGrid.lua")

		-- The swap buttons keep one width: the row buttons fit to both labels, Publicar to the wider label plus its icon.
		AssertTrue(grid:find("Agio.Kit.FitButtonToLabels(btn, OfferGrid.BuyLabels(), width)", 1, true) ~= nil,
			"a row buy button is fitted to both its labels")
		AssertTrue(sell:find("Agio.Kit.LabelsWidth({ Text(\"sell_post\"), Text(\"sell_post_confirm\") }, 74, POST_ICON_PAD", 1, true) ~= nil,
			"Publicar and Confirmar share the width of the wider label")
		AssertTrue(sell:find("local POST_ICON_PAD = 50", 1, true) ~= nil, "the send icon and the padding are room in that width")

		-- The category tree and the item list are lists: one panel each, rows as tall as the variation's row height.
		AssertTrue(buyNav:find('Theme.Paint(N.navBox, "panel")', 1, true) ~= nil, "the category tree is one panel")
		AssertTrue(buyNav:find('Theme.Paint(N.itemsBox, "panel")', 1, true) ~= nil, "the item list is one panel")
		AssertTrue(buyNav:find("local NAV_ROW_H = 24", 1, true) ~= nil, "the tree rows are the prototype's 24 px")
		AssertTrue(buyNav:find('return Agio.Theme.Num("rowh") or 30', 1, true) ~= nil, "the item rows take the variation's row height")
		AssertEq(buyNav:find("ITEM_ROW_H = 25", 1, true), nil, "the fixed 25 px item row is gone")
		AssertTrue(buyView:find("OfferGrid.BindListRow(btn, true)", 1, true) ~= nil, "the item rows are list rows")
		AssertTrue(buyView:find("OfferGrid.PaintListRow(btn, idx % 2 == 0, isSel and true or false)", 1, true) ~= nil,
			"the item rows are striped and show the selection as a table row")
		AssertTrue(buyView:find("OfferGrid.PaintListRow(btn, (slot + catScrollOffset) % 2 == 0, btn._navActive)", 1, true) ~= nil,
			"the category rows are striped and show the selection as a table row")
		AssertEq(buyView:find('btn:SetScript("OnEnter"', 1, true), nil, "the tree row has no hand-made hover any more")
		AssertTrue(bags:find('Theme.Paint(N.bagsBox, "panel")', 1, true) ~= nil, "the bags are one list panel")
		AssertTrue(sell:find("OfferGrid.PaintListRow(row, idx % 2 == 0, isSel)", 1, true) ~= nil, "the bag rows are striped")
		AssertTrue(quick:find("Agio.UI.OfferGrid.BindListRow(row, true)", 1, true) ~= nil, "the buy-list rows are list rows")
		AssertTrue(quick:find('Theme.Paint(ui.box, "panel")', 1, true) ~= nil, "the buy list is one panel")
		AssertTrue(quick:find('K.ROW_H = Theme.Num("rowh") or 34', 1, true) ~= nil, "the buy-list rows take the variation's row height")

		-- No "all items" list: a category list with no category picked is empty and asks for one.
		AssertEq(buyView:find("BI.All(", 1, true), nil, "the Buy tab reads no whole-catalogue list")
		AssertTrue(buyView:find('NavText("empty_pick_category"), "bag"', 1, true) ~= nil, "the item list asks for a category")
		AssertEq(buyNav:find("all_items", 1, true), nil, "the 'all items' string is gone")

		-- Empty tables and lists: the message and its icon sit in the middle of the area under the header.
		AssertTrue(buyNav:find("OfferGrid.CreateListEmpty(N.itemsBox)", 1, true) ~= nil, "the item list's empty state is the shared one")
		AssertTrue(bags:find("OfferGrid.CreateListEmpty(N.bagsBox)", 1, true) ~= nil, "the bags' empty state is the shared one")
		AssertTrue(sniper:find("OfferGrid.CreateListEmpty(listBox)", 1, true) ~= nil, "the Sniper's empty state is the shared one")
		AssertTrue(auctions:find("OfferGrid.CreateListEmpty(listBox)", 1, true) ~= nil, "the Auctions' empty state is the shared one")
		AssertTrue(grid:find("body:SetPoint(\"CENTER\", frame, \"CENTER\", 0, 0)", 1, true) ~= nil, "the empty group is centred in the list")

		-- The Sniper table: 8 px in each cell, and the item name gives way with an ellipsis.
		AssertTrue(sniper:find("local CELL_PAD = 8", 1, true) ~= nil, "the cells have 8 px of padding")
		AssertTrue(sniper:find("Agio.Theme.Text.Fit(row._name, row._nameRender, row._nameRoom)", 1, true) ~= nil,
			"the item name is cut with an ellipsis to its column")
		AssertTrue(sniper:find("widths[j] - CELL_PAD", 1, true) ~= nil, "the numbers keep the cell padding on the right")
	end)

	Test("Sniper view: the two thresholds are shared selects, 110 wide and fixed, and Ver fits its own label", function()
		local view = ReadSource("Agio_AH/UI/SniperView.lua")
		AssertEq(view:find("FitButtonToLabels(pctBtn", 1, true), nil, "the max % threshold is no longer a button that cycles")
		AssertEq(view:find("FitButtonToLabels(crowdBtn", 1, true), nil, "the crowd threshold is no longer a button that cycles")
		AssertTrue(view:find("local pctSel = Theme.Choice.CreateSelect(cfgCard, pctItems", 1, true) ~= nil, "the max % threshold is a select")
		AssertTrue(view:find("local crowdSel = Theme.Choice.CreateSelect(cfgCard, crowdItems", 1, true) ~= nil, "the crowd threshold is a select")
		AssertTrue(view:find('ThresholdRow(2, "sniper_crowd_label", crowdSel)', 1, true) ~= nil,
			"the crowd select is a threshold row like the others")
		AssertTrue(view:find("local SELECT_W = 110", 1, true) ~= nil, "the threshold selects are 110 wide (.sel, the prototype's w 110)")
		AssertTrue(view:find("minWidth = SELECT_W,", 1, true) ~= nil, "the selects take SELECT_W as their minimum width")
		AssertTrue(view:find("fixedWidth = true,", 1, true) ~= nil, "the selects keep their width when the value changes")
		AssertEq(view:find("NextStepValue", 1, true), nil, "the step cycle is gone")
		AssertEq(view:find("NextCrowdStep", 1, true), nil, "the crowd cycle is gone")
		AssertTrue(view:find("FitButtonToLabels(row._ver, { Text(\"sniper_view\") }, 44)", 1, true) ~= nil,
			"Ver is sized to its own label, not to Comprar")
		AssertEq(view:find("FitButtonToLabels(row._ver, Agio.UI.OfferGrid.BuyLabels(), 64)", 1, true), nil,
			"Ver no longer borrows the Comprar width")
		local count, pos = 0, 1
		while true do
			local found = view:find('row._ver:SetScript("OnClick"', pos, true)
			if not found then
				break
			end
			count = count + 1
			pos = found + 1
		end
		AssertEq(count, 1, "Ver binds its click once, when the pooled row is created")
	end)

	Test("Sniper view: the two selects write their preferences, and the engine restarts on them", function()
		local view = ReadSource("Agio_AH/UI/SniperView.lua")
		local engine = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		-- The Sniper window is the one writer of the thresholds (AGENTS.md, the Sniper exception): each select writes its key.
		AssertTrue(view:find('Agio.Config.Set("sniperMaxPct", id)', 1, true) ~= nil,
			"the max % select writes sniperMaxPct with the option it was given")
		AssertTrue(view:find('Agio.Config.Set("sniperMaxCrowdLots", id)', 1, true) ~= nil,
			"the crowd select writes sniperMaxCrowdLots with the option it was given")
		AssertEq(view:find("Engine.SetMaxPct", 1, true), nil, "the window no longer calls the engine's setters")
		AssertEq(view:find("Engine.SetMinProfit", 1, true), nil, "the window no longer calls the engine's setters")
		AssertEq(view:find("sniperMinProfit", 1, true), nil, "the retired profit preference is not written by the window")
		AssertEq(view:find("Engine.SetMaxCrowd", 1, true), nil, "the window no longer calls the engine's setters")
		AssertEq(view:find("Engine.GetConfig", 1, true), nil, "the window reads the selection and thresholds, not the old config table")
		-- The engine reads the three thresholds at each use and restarts its scan when one of them changes.
		AssertTrue(engine:find('sniperMaxPct = true, sniperMaxCrowdLots = true', 1, true) ~= nil,
			"the engine listens to the threshold preferences")
		AssertTrue(engine:find('Agio.Events.On("CONFIG_CHANGED"', 1, true) ~= nil, "the engine listens to CONFIG_CHANGED")
		AssertTrue(engine:find("RestartRun()", 1, true) ~= nil, "a preference change restarts the scan")
	end)

	Test("Sniper view and AH window: BiS class rows and the breathing glow connections", function()
		local engine = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		local view = ReadSource("Agio_AH/UI/SniperView.lua")
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		local motion = ReadSource("Agio/UI/Motion.lua")
		local scan = ReadSource("Agio_AH/UI/FullScanStatus.lua")
		AssertEq(engine:find("function SniperEngine.SetBisClass", 1, true), nil, "the engine writes no selection: SetBisClass is gone")
		AssertTrue(engine:find("GetBisLevelingItemIdsForClasses", 1, true) ~= nil, "the filtered IDs come from PriceEngine")
		AssertTrue(view:find("Engine.GetSelection", 1, true) ~= nil, "the Sniper window reads the selection")
		-- A class, subcategory or parent row changes the selection through the rules and the one write path of the configuration.
		AssertTrue(view:find("Rules.SetBisClass(sel, classes, it.cls.token", 1, true) ~= nil, "a class row toggles its class")
		AssertTrue(view:find("Rules.SetSubCategory(sel, catsNow, it.cat.id, it.sub.id", 1, true) ~= nil, "a subcategory row toggles its subcategory")
		AssertTrue(view:find("Rules.SetAllBisClasses(sel, classes", 1, true) ~= nil, "the parent dot selects or clears every class")
		AssertTrue(view:find("Rules.SetAllSubCategories(sel, catsNow, cat.id", 1, true) ~= nil, "the parent dot selects or clears every subcategory")
		AssertTrue(view:find("Agio.Config.ChangeSniperSelection(change)", 1, true) ~= nil, "every selection write goes through Config.ChangeSniperSelection")
		AssertEq(view:find("Engine.SetBisClass", 1, true), nil, "the window does not call the engine's selection setters")
		AssertEq(view:find("Engine.SetSubCategory", 1, true), nil, "the window does not call the engine's selection setters")
		AssertEq(view:find("row._expand", 1, true), nil, "no separate expand button: the parent row expands on click")
		AssertTrue(engine:find("subCategories", 1, true) ~= nil, "the engine reads the real Buyer subcategories")
		local configAH = ReadSource("Agio/UI/Config/ConfigAH.lua")
		AssertEq(configAH:find("SniperSelectionSection", 1, true), nil, "the Auction House page has no Sniper section (the Sniper window sets it)")
		AssertEq(configAH:find("Agio.Config.ChangeSniperSelection", 1, true), nil, "the configuration page writes no Sniper selection")
		AssertTrue(view:find("SetBisExpandedForTests", 1, true) ~= nil, "the expansion is testable")
		AssertTrue(motion:find("function Motion.SetPulse", 1, true) ~= nil, "the reusable pulse API exists")
		AssertTrue(motion:find('SetBlendMode("ADD")', 1, true) ~= nil, "the glow uses an ADD overlay")
		AssertTrue(frame:find("Agio.Motion.SetPulse(sniperTabBtn", 1, true) ~= nil, "the Sniper tab breathes while active")
		AssertTrue(frame:find("Agio.Motion.SetPulse(fullScanBtn", 1, true) ~= nil, "the Full Scan button breathes while scanning")
		AssertTrue(scan:find("function FullScan.IsRunning", 1, true) ~= nil, "the scan exposes its running phase")
		AssertTrue(frame:find("fullScanRunning and 1.0", 1, true) ~= nil, "the running scan button is never dimmed")
	end)

	Test("Sniper: the scan keeps going by itself; a buy or an expansion never pauses it, and a refused step waits", function()
		local view = ReadSource("Agio_AH/UI/SniperView.lua")
		local engine = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		AssertEq(view:find("Engine.Pause", 1, true), nil, "expanding, buying or viewing never pauses the scan")
		AssertEq(engine:find("pausedForBuy", 1, true), nil, "no pause bookkeeping around a purchase")
		AssertEq(engine:find("StopOnRefusal", 1, true), nil, "a refusal never stops the scan")
		AssertTrue(engine:find("local function WaitTurn", 1, true) ~= nil, "a refused step waits and resends")
		AssertTrue(engine:find('"status_waiting_turn"', 1, true) ~= nil, "the wait is a registered status text")
		local from = engine:find("function SniperEngine.Resume()", 1, true)
		local to = from and engine:find("function SniperEngine.Stop(", from, true)
		AssertTrue(from ~= nil and to ~= nil, "Resume and Stop are found")
		local body = engine:sub(from, to - 1)
		AssertEq(body:find("candidates = {}", 1, true), nil, "Resume keeps the candidate list")
		AssertEq(body:find('phase = "browse"', 1, true), nil, "Resume does not restart the browse phase")
		AssertEq(body:find("candidateIdx = 0", 1, true), nil, "Resume does not rewind the last item")
		AssertEq(engine:find("RemoveResultsOf", 1, true), nil, "an answer no longer removes the shown rows of the item")
		AssertTrue(engine:find("CopyResultFields", 1, true) ~= nil, "an answer updates the shown row in place")
		AssertTrue(engine:find("maxCrowdLots", 1, true) ~= nil, "the crowd filter lives in the Sniper config")
		AssertEq(view:find("AHFrame.ShowBuyItem", 1, true), nil, "the view reads the window through Agio.UI.AHFrame")
		AssertTrue(view:find("AH.ShowBuyItem", 1, true) ~= nil, "the group row's Ver button loads the item in the Buy tab")
	end)

	Test("Sell tab: a bag refresh that removes the selected item selects the row at its position, never row 1, with no search", function()
		local prevScan, prevSearch = Agio.AH.Post.ScanSellableBags, Agio.AH.Query.SearchItem
		local prevRegister, prevGetTime = Agio.Events.RegisterWoWEvent, _G.GetTime
		local prevNotify = Agio.Kit and Agio.Kit.Notify
		local searches = {}
		local function Ore(id, qty)
			return {
				key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
				bag = 0, slot = id, itemKey = { itemID = id }, offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
			}
		end
		local bags = { Ore(201, 37), Ore(202, 12), Ore(203, 5) }
		Agio.AH.Post.ScanSellableBags = function() return bags end
		Agio.AH.Query.SearchItem = function(k) searches[#searches + 1] = k.itemID return true end
		Agio.Events.RegisterWoWEvent = function() end
		_G.GetTime = function() return 100 end
		if Agio.Kit then Agio.Kit.Notify = function() end end
		local ok, err = pcall(function()
			local root = BuildView(function(parent, side, onBuy)
				local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
			end)
			local function Show(items)
				bags = items
				local prevCreate = _G.CreateFrame
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local okR, errR = pcall(root.Refresh, root)
				_G.CreateFrame = prevCreate
				assert(okR, errR)
			end
			local function SelectedKey()
				local sel = root:GetSelectedItem()
				return sel and sel.key or nil
			end
			Show({ Ore(201, 37), Ore(202, 12), Ore(203, 5) })
			AssertEq(SelectedKey(), "i:201", "the first row is selected on the first draw")
			root:SelectItemForTests(Ore(202, 12))
			AssertEq(SelectedKey(), "i:202", "the middle row is selected")
			Show({ Ore(201, 37), Ore(203, 5) })
			AssertEq(SelectedKey(), "i:203", "202 left the bags: the row at its position (203), never row 1")
			AssertEq(searches[#searches], 203, "the row now selected searches its auctions, so its prices load")
			Show({ Ore(201, 37) })
			AssertEq(SelectedKey(), "i:201", "203 left the bags past the end: the last row")
			AssertEq(#searches, 3, "the first show searches the first row, then each refresh-driven selection sends its search once")
			AssertEq(searches[1], 201, "the first row, auto-selected on the first show, is searched")
			AssertEq(searches[3], 201, "the last row searches its auctions")
		end)
		Agio.AH.Post.ScanSellableBags, Agio.AH.Query.SearchItem = prevScan, prevSearch
		Agio.Events.RegisterWoWEvent = prevRegister
		_G.GetTime = prevGetTime
		if Agio.Kit then Agio.Kit.Notify = prevNotify end
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell tab: a confirmed posting reveals the row it selects, and a hidden selection keeps its row", function()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		local body = sell:match("local function AdvancePostedSelection%(posted%)(.-)\n\tend\n")
		AssertTrue(body ~= nil, "AdvancePostedSelection is read")
		AssertTrue(body:find("revealSelection = true", 1, true) ~= nil, "the list scrolls to the row selected after a posting")
		AssertTrue(body:find("NextSellIndex(bagItems, posted.key, posted.index)", 1, true) ~= nil,
			"the same item keeps its row while listed, else the row at its position")
		AssertEq(sell:find("selectedItem = matched or bagItems[1]", 1, true), nil, "a refresh never selects row 1 in passing")
		AssertEq(sell:find("if selectedItem and selectedItem.key == it.key then", 1, true), nil,
			"hiding the selected item keeps its position (RenderBags selects it)")
	end)

	Test("Sell posting: one click sends one message; the confirmation never sends a second one, and no timer posts", function()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		AssertEq(sell:find("PostSaleBatch", 1, true), nil, "there is no batch loop")
		AssertEq(sell:find("sell_post_batch", 1, true), nil, "there is no batch progress notice")
		AssertEq(sell:find("NextBatchQty", 1, true), nil, "there is no batch size rule")
		local postAt = sell:find("local function PostNow(item, duration, unit, qty, clickAt)", 1, true)
		local confirmedAt = sell:find('RegisterWoWEvent("AUCTION_HOUSE_AUCTION_CREATED"', 1, true)
		AssertTrue(postAt ~= nil and confirmedAt ~= nil and postAt < confirmedAt, "one posting function, before the confirmation handler")
		AssertEq(sell:sub(postAt, confirmedAt - 1):find("C_Timer", 1, true), nil, "the posting path never waits on a timer")
		AssertEq(sell:sub(confirmedAt, confirmedAt + 500):find("PostNow", 1, true), nil, "the confirmation posts nothing")
		AssertEq(sell:find("askConfirm", 1, true), nil, "no modal: the NPC-pays-more warning arms Publicar instead")
		AssertTrue(sell:find("if npcWarn and npcWarn.key == item.key", 1, true) ~= nil, "the armed second click posts")
	end)

	Test("Buy modules: MaxPostQty is the bridge constant, and ClampPostQty bounds what one posting carries", function()
		AssertEq(Agio.AH.Post.MAX_POST_QTY, 500, "the bridge owns the posting cap")
		AssertEq(Planner.MaxPostQty(), 500, "the rules read the bridge constant")
		local prevCap = Agio.AH.Post.MAX_POST_QTY
		Agio.AH.Post.MAX_POST_QTY = nil
		AssertEq(Planner.MaxPostQty(), 500, "without the bridge the cap falls back to 500")
		Agio.AH.Post.MAX_POST_QTY = prevCap

		AssertEq(Planner.ClampPostQty(nil, 5), 1, "no item, one unit")
		AssertEq(Planner.ClampPostQty({ maxStack = 1, bagQty = 5 }, 3), 1, "a non-stackable item always posts one piece")

		-- Commodities: the typed value, bounded by the bag and the cap; the slot does not apply.
		local comm = { isCommodity = true, maxStack = 200, bagQty = 1500, slotQty = 20 }
		AssertEq(Planner.ClampPostQty(comm, 1200), 500, "over the cap is clamped to 500")
		AssertEq(Planner.ClampPostQty(comm, 50), 50, "a typed value under the cap is kept")
		AssertEq(Planner.ClampPostQty(comm, 0), 1, "zero posts one unit")
		AssertEq(Planner.ClampPostQty(comm, math.huge), 500, "the Máx value is the cap")
		AssertEq(Planner.ClampPostQty({ isCommodity = true, bagQty = 30 }, 99), 30, "never more than the bag holds")
		AssertEq(Planner.ClampPostQty(comm, 40.7), 40, "fractions are floored")

		-- Item auctions: one slot posts, so the stack at that slot bounds the quantity too.
		local item = { isCommodity = false, bagQty = 60, slotQty = 20 }
		AssertEq(Planner.ClampPostQty(item, 40), 20, "an item auction stops at the slot's stack")
		AssertEq(Planner.ClampPostQty(item, 10), 10, "a smaller value is kept")
		AssertEq(Planner.ClampPostQty({ isCommodity = false, bagQty = 60 }, 40), 40, "without a slot stack only the bag bounds it")
		AssertEq(Planner.ClampPostQty({ isCommodity = nil, bagQty = 60, slotQty = 20 }, 40), 40,
			"the slot stack only binds known item auctions")
	end)

	Test("AH adapters: PostFromBag without a live count sends at most the fallback MAX_POST_QTY (500) to a commodity posting, in one message", function()
		local prevAH, prevLoc, prevCont, prevEnum = _G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordPost
		local prevNumBags = _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS
		local posted, deposits, recorded, warned = nil, {}, nil, {}
		local prevLog = Agio.Log
		Agio.Log = function(level, _, evt, _, data)
			if evt == "post.qty.clamped" then
				warned[#warned + 1] = { level = level, requested = data.requested, applied = data.applied }
			end
		end
		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerItemInfo = function() return { itemID = 2589, itemName = "Linen Cloth", stackCount = 1500 } end,
		}
		_G.C_AuctionHouse = {
			GetItemCommodityStatus = function() return 1 end,
			CalculateCommodityDeposit = function(_, _, qty) deposits[#deposits + 1] = qty return 0 end,
			PostCommodity = function(_, _, qty, price) posted = { kind = "commodity", qty = qty, price = price } end,
		}
		if Agio.Accounting then
			Agio.Accounting.RecordPost = function(_, _, qty) recorded = qty end
		end
		local ok, err = pcall(function()
			AssertEq(Agio.AH.Post.PostFromBag(0, 1, 12, 1020, 500), true, "the commodity posting goes out")
			AssertEq(posted and posted.kind, "commodity", "PostCommodity is the route")
			AssertEq(posted.qty, 500, "1020 units are clamped to one 500-unit message, never split")
			AssertEq(posted.price, 500, "the unit price is untouched")
			AssertEq(deposits[1], 500, "the deposit is computed for the units actually posted")
			AssertEq(recorded, nil, "the accounting does not record the posting before the server confirms it")
			AssertEq(#warned, 1, "one clamp warning")
			AssertEq(warned[1].level, "warn", "the clamp is logged as a warning")
			AssertEq(warned[1].requested, 1020, "the warning carries the requested units")
			AssertEq(warned[1].applied, 500, "the warning carries the applied units")

			-- 300 units go out as one message of 300: nothing is clamped and nothing is logged.
			posted, warned = nil, {}
			Agio.AH.Gate.SetStateForTests(nil, false)
			AssertEq(Agio.AH.Post.PostFromBag(0, 1, 12, 300, 500), true, "a posting under the cap goes out")
			AssertEq(posted.qty, 300, "300 units post one message of 300")
			AssertEq(#warned, 0, "no warning within the cap")
		end)
		-- The posting's own busy flag (it waits for AUCTION_HOUSE_AUCTION_CREATED) is released by the test, not by the buy reset.
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Buy.CancelPendingCommodity()
		_G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum = prevAH, prevLoc, prevCont, prevEnum
		_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = prevNumBags
		if Agio.Accounting then Agio.Accounting.RecordPost = prevRecord end
		Agio.Log = prevLog
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: a unit price above the copper limit never reaches the posting call, and a total above it is never bought", function()
		local prevAH, prevLoc, prevCont, prevEnum = _G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum
		local prevLog = Agio.Log
		Agio.Log = function() end
		local postCalls, buyCalls = 0, 0
		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerItemInfo = function() return { itemID = 2589, itemName = "Linen Cloth", stackCount = 1500 } end,
		}
		_G.C_AuctionHouse = {
			GetItemCommodityStatus = function() return 1 end,
			CalculateCommodityDeposit = function() return 0 end,
			PostCommodity = function() postCalls = postCalls + 1 end,
			StartCommoditiesPurchase = function() buyCalls = buyCalls + 1 return true end,
		}
		local ok, err = pcall(function()
			Agio.AH.Gate.SetStateForTests(nil, false)
			AssertEq(Agio.AH.Post.PostFromBag(0, 1, 12, 10, Agio.Money.MAX_COPPER + 1), false, "a unit price above the limit is refused")
			AssertEq(postCalls, 0, "no posting call reaches the client")
			Agio.AH.Gate.SetStateForTests(nil, false)
			local bought, reason = Agio.AH.Buy.StartCommodity(2589, 10, Agio.Money.MAX_COPPER + 1, nil, nil, nil, "Linen Cloth")
			AssertEq(bought, false, "a commodity total above the copper limit is not started")
			AssertEq(reason, Agio.Enums.PurchaseRefusal.NOT_ENOUGH_GOLD, "the refusal is the one of an unaffordable total")
			AssertEq(buyCalls, 0, "no purchase call reaches the client")
			Agio.AH.Gate.SetStateForTests(nil, false)
		end)
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Buy.CancelPendingCommodity()
		_G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum = prevAH, prevLoc, prevCont, prevEnum
		Agio.Log = prevLog
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: PostFromBag on an item auction without a live count sends at most the fallback (500) and never more than the slot holds", function()
		local prevAH, prevLoc, prevCont, prevEnum = _G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordPost
		local prevLog = Agio.Log
		Agio.Log = function() end
		local posted, deposits = nil, {}
		local stack = 1500
		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerItemInfo = function() return { itemID = 2592, itemName = "Crafted Gear", stackCount = stack } end,
		}
		_G.C_AuctionHouse = {
			GetItemCommodityStatus = function() return 0 end,
			CalculateItemDeposit = function(_, _, qty) deposits[#deposits + 1] = qty return 0 end,
			PostItem = function(_, _, qty, _, price) posted = { qty = qty, price = price } end,
		}
		if Agio.Accounting then Agio.Accounting.RecordPost = function() end end
		local ok, err = pcall(function()
			AssertEq(Agio.AH.Post.PostFromBag(5, 3, 12, 1020, 900), true, "the item auction goes out")
			AssertEq(posted.qty, 500, "PostItem gets at most 500 units, in one message")
			AssertEq(posted.price, 900, "the buyout is untouched")
			AssertEq(deposits[1], 500, "the item deposit is computed for the posted units")

			-- PostItem takes only the item at this slot: a smaller stack caps the posting.
			stack = 20
			Agio.AH.Gate.SetStateForTests(nil, false)
			AssertEq(Agio.AH.Post.PostFromBag(5, 3, 12, 1020, 900), true, "a small slot still posts")
			AssertEq(posted.qty, 20, "1020 requested, the 20 in this slot are posted")
		end)
		-- The posting's own busy flag (it waits for AUCTION_HOUSE_AUCTION_CREATED) is released by the test, not by the buy reset.
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Buy.CancelPendingCommodity()
		_G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum = prevAH, prevLoc, prevCont, prevEnum
		if Agio.Accounting then Agio.Accounting.RecordPost = prevRecord end
		Agio.Log = prevLog
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: ScanSellableBags includes the reagent bag and sums the stacks of one item", function()
		local prevCont, prevLoc, prevAH, prevNumBags = _G.C_Container, _G.ItemLocation, _G.C_AuctionHouse, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS
		local contents = {
			[0] = {
				[1] = { itemID = 2589, itemName = "Linen Cloth", stackCount = 15 },
				[2] = { itemID = 2589, itemName = "Linen Cloth", stackCount = 10 },
				[3] = { itemID = 2589, itemName = "Linen Cloth", stackCount = 50, isLocked = true },
				[4] = { itemID = 2770, itemName = "Copper Ore", stackCount = 5, isLocked = true },
			},
			[5] = { [1] = { itemID = 2589, itemName = "Linen Cloth", stackCount = 7 }, [2] = { itemID = 2592, itemName = "Crafted Gear", stackCount = 3 } },
		}
		_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
		_G.C_Container = {
			GetContainerNumSlots = function(bag)
				local n = 0
				for _ in pairs(contents[bag] or {}) do n = n + 1 end
				return n
			end,
			GetContainerItemInfo = function(bag, slot) return contents[bag] and contents[bag][slot] end,
		}
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_AuctionHouse = {
			IsSellItemValid = function() return true end,
			GetItemCommodityStatus = function() return 0 end,
		}
		local ok, err = pcall(function()
			local items = Agio.AH.Post.ScanSellableBags()
			local byId = {}
			for _, it in ipairs(items) do byId[it.id] = it end
			AssertEq(#items, 2, "two items: the reagent bag adds the second one")
			AssertTrue(byId[2592] ~= nil, "the reagent bag's item is listed")
			AssertEq(byId[2592].bag, 5, "it is found in bag 5")
			AssertEq(byId[2592].bagQty, 3, "its bag count")
			AssertEq(byId[2592].slotQty, 3, "its slot stack")
			AssertEq(byId[2589].bagQty, 32, "the stacks across bags are summed (15 + 10 + 7); the locked stack is left out")
			AssertEq(byId[2589].slotQty, 15, "the slot stack is the first slot's stack")
			AssertEq(byId[2589].bag, 0, "the entry points at the first slot found")
			AssertEq(byId[2770], nil, "an item whose only stack is locked is not sellable")
		end)
		_G.C_Container, _G.ItemLocation, _G.C_AuctionHouse, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = prevCont, prevLoc, prevAH, prevNumBags
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: LastBagIndex falls back to Enum.BagIndex.ReagentBag when the bag count is missing", function()
		local prevEnum, prevNumBags = _G.Enum, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS
		local ok, err = pcall(function()
			_G.Enum = { BagIndex = { ReagentBag = 5 } }
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil
			AssertEq(Agio.AH.Api.LastBagIndex(), 5, "the reagent bag is the last bag")
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 3
			AssertEq(Agio.AH.Api.LastBagIndex(), 5, "the larger of the bag count and the reagent bag")
			_G.Enum = nil
			_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil
			AssertEq(Agio.AH.Api.LastBagIndex(), 4, "without the enum the fallback stays 4")
		end)
		_G.Enum, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = prevEnum, prevNumBags
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: PostFromBag refuses a locked bag slot without posting", function()
		local prevAH, prevLoc, prevCont, prevEnum = _G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum
		local prevLog = Agio.Log
		Agio.Log = function() end
		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = {
			GetContainerItemInfo = function() return { itemID = 2589, itemName = "Linen Cloth", stackCount = 5, isLocked = true } end,
		}
		local posted = false
		_G.C_AuctionHouse = {
			GetItemCommodityStatus = function() return 0 end,
			PostItem = function() posted = true end,
		}
		local ok, err = pcall(function()
			local sent, reason = Agio.AH.Post.PostFromBag(0, 1, 8, 5, 500)
			AssertEq(sent, false, "the locked slot is not posted")
			AssertEq(reason, Agio.Enums.PostRefusal.ITEM_GONE, "refused as the item being gone")
			AssertEq(posted, false, "no client posting call is made")
			AssertEq(Agio.AH.Post.ScanSellableBags and #Agio.AH.Post.ScanSellableBags(), 0, "the locked item is not listed for sale")
		end)
		Agio.AH.Gate.SetStateForTests(nil, false)
		_G.C_AuctionHouse, _G.ItemLocation, _G.C_Container, _G.Enum = prevAH, prevLoc, prevCont, prevEnum
		Agio.Log = prevLog
		AssertTrue(ok, tostring(err))
	end)

	Test("Buy modules: the Goblin advisor warns when the batch costs more than 25 % of the money", function()
		AssertEq(Lot.WALLET_SPEND_WARN_RATIO, 0.25, "the ratio is one named constant")
		AssertEq(Lot.ExceedsWalletShare(250, 1000), false, "exactly 25 % does not warn")
		AssertEq(Lot.ExceedsWalletShare(251, 1000), true, "more than 25 % warns")
		AssertEq(Lot.ExceedsWalletShare(0, 1000), false, "no spend, no warning")
		AssertEq(Lot.ExceedsWalletShare(500, 0), false, "an unreadable wallet never warns")
		AssertEq(Lot.ExceedsWalletShare(500, nil), false, "no money value, no warning")
		AssertEq(Lot.ExceedsWalletShare(nil, 1000), false, "no cost, no warning")

		local keep = _G.GetMoney
		_G.GetMoney = function() return 123456 end
		local pocket = Agio.Money.PlayerCopper()
		_G.GetMoney = nil
		local none = Agio.Money.PlayerCopper()
		_G.GetMoney = keep
		AssertEq(pocket, 123456, "the wallet comes from GetMoney through the core")
		AssertEq(none, 0, "without the client the wallet is 0, so nothing warns")

		local buy = assert(loadfile("../tests/buy_view_source.lua"))()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		AssertTrue(buy:find("ExceedsWalletShare", 1, true) ~= nil, "the Buy advisor shows the warning")
		AssertTrue(sell:find("ExceedsWalletShare", 1, true) ~= nil, "the Sell advisor shows the warning")
		AssertTrue(buy:find("PlayerCopper", 1, true) ~= nil, "the advisor reads the core wallet")
		AssertEq(buy:find("El gasto supera el 25", 1, true), nil, "the warning text is not fixed in the Buy view")
		AssertEq(sell:find("El gasto supera el 25", 1, true), nil, "the warning text is not fixed in the Sell view")
		AssertTrue(buy:find("WalletWarningText", 1, true) ~= nil, "the Buy advisor uses the localized warning")
		AssertTrue(sell:find("WalletWarningText", 1, true) ~= nil, "the Sell advisor uses the localized warning")

		-- The bar itself turns red: the payload is the same green/red palette in both tabs.
		local okBg, okEdge = Grid.AdvisorBarColors(false)
		local warnBg, warnEdge = Grid.AdvisorBarColors(true)
		AssertEq(okBg[1], 0.047, "a normal batch keeps the emerald background")
		AssertEq(okBg[2], 0.824, "emerald green")
		AssertEq(okBg[4], 0.13, "emerald background alpha")
		AssertEq(okEdge[4], 0.85, "emerald edge alpha")
		AssertEq(warnBg[1], 1.0, "the warning background is red")
		AssertEq(warnBg[2], 0.302, "red green channel")
		AssertEq(warnBg[3], 0.302, "red blue channel")
		AssertEq(warnEdge[4], 0.85, "the red edge keeps the alpha")
		AssertTrue(warnBg[1] ~= okBg[1], "the bar really changes colour")
		AssertTrue(buy:find("AdvisorBarColors", 1, true) ~= nil, "the Buy bar is painted from the palette")
		AssertTrue(sell:find("AdvisorBarColors", 1, true) ~= nil, "the Sell bar is painted from the palette")
	end)

	Test("ShoppingLists: SetFavorite drives the star and the Favorites buy list from one click", function()
		local Lists = Agio.MODULES.ShoppingLists
		local prevLists = Agio.db.shoppingLists
		Agio.db.shoppingLists = {}
		AssertEq(Lists.IsFavorite(12360), false, "no star initially")
		AssertEq(Lists.SetFavorite(12360, true), true, "star on")
		AssertEq(Lists.IsFavorite(12360), true, "IsFavorite agrees with the star")
		AssertTrue(Agio.MODULES.BuyLists.ListHasItem(Agio.MODULES.BuyLists.FavoriteList(), 12360), "the item is in the Favorites list")
		AssertEq(Lists.SetFavorite(12360, false), false, "star off")
		AssertEq(Lists.IsFavorite(12360), false, "removed from Favoritos")
		-- The ribbon and its toggle are the shared component (FavoriteRibbon, #250): the star writes the local list there.
		local src = ReadSource("Agio_AH/UI/FavoriteRibbon.lua")
		AssertTrue(src:find("Lists.SetFavorite(id, nextFavorite)", 1, true) ~= nil, "the star click writes the local list")
		AssertTrue(assert(loadfile("../tests/buy_view_source.lua"))():find("OfferGrid.PaintFavoriteMark(btn, btn._favOn)", 1, true) ~= nil
			or ReadSource("Agio_AH/UI/FavoriteRibbon.lua"):find("OfferGrid.PaintFavoriteMark(row, row._favOn)", 1, true) ~= nil,
			"the list ribbon reads the local favorite")
		AssertTrue(src:find('nextFavorite and "favorite_added" or "favorite_removed"', 1, true) ~= nil,
			"the star toasts like the prototype")
		Agio.db.shoppingLists = prevLists
	end)

	Test("Buy tab: the favorite ribbon is filled in the accent, and an empty white outline otherwise", function()
		local function Tex()
			return {
				SetTexture = function(self, path) self.path = path end,
				SetVertexColor = function(self, r, g, b, a) self.color = { r, g, b, a } end,
				SetSize = function(self, w) self.w = w end,
			}
		end
		local row = { _favTex = Tex(), _favBase = Tex() }
		Agio.UI.OfferGrid.PaintFavoriteMark(row, true)
		local r, g, b = Agio.Theme.Get("acc")
		AssertEq(row._favTex.path, Agio.Theme.Icons.Path("ribbon_fill"), "a favorite is the filled ribbon")
		AssertEq(table.concat({ row._favTex.color[1], row._favTex.color[2], row._favTex.color[3] }, ","),
			table.concat({ r, g, b }, ","), "in the accent")
		AssertTrue(row._favBase.w > 16, "with a dark edge around it")
		Agio.UI.OfferGrid.PaintFavoriteMark(row, false)
		AssertEq(row._favTex.path, Agio.Theme.Icons.Path("ribbon"), "any other item is the outline")
		AssertEq(row._favTex.color[1], 1, "in white")
		AssertEq(row._favBase.w, 16, "over a dark fill of its own size")
	end)

	Test("Buy tab: no top-bar Comprar; Cantidad is stackable-only and rows own the buttons", function()
		local src = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertEq(src:find('Theme.Button.Create(centerTop, { text = "Comprar"', 1, true), nil, "no top-bar Comprar button")
		AssertEq(src:find("amountLbl", 1, true), nil, "no separate Cantidad/Pilas text label: the pill names the mode")
		AssertTrue(src:find("selector:SetShown(pills)", 1, true) ~= nil, "the pills hide for non-stackables (ShowQuantity)")
		AssertTrue(src:find("quickQtyBox:Hide()", 1, true) ~= nil, "the field hides only where the purchase has no typed number")
		AssertTrue(src:find("row._buy:Show()", 1, true) ~= nil, "every row owns Comprar/Confirmar")
		AssertTrue(src:find("BuyCoordinator.PlanRow", 1, true) ~= nil, "row buys use the cheapest-first plan")
		AssertTrue(src:find("ProfitBatch", 1, true) ~= nil, "Goblin wheel uses the profit batch")
		AssertTrue(src:find("NetAfterCut", 1, true) ~= nil, "the batch net comes from BuyLot.NetAfterCut (core helper)")
		AssertEq(src:find("ahGoblinMode", 1, true), nil, "the lot does not depend on the mode (Ask and Quick alike)")
		AssertTrue(src:find("LeftButton", 1, true) ~= nil and src:find("leftHighlight = offer", 1, true) ~= nil,
			"left click highlights one row")
		AssertTrue(src:find("ToggleLotRange(offer)", 1, true) ~= nil,
			"the middle click sets the FLIP target and fills Cantidad")
		AssertEq(src:find("SetFlipTarget", 1, true), nil,
			"the left click never sets the FLIP target")
		AssertEq(src:find("fillQuantity", 1, true), nil,
			"only the middle click fills Cantidad")
		AssertTrue(src:find("Agio.UI.OfferGrid.CreateBuyButton(row._view, 0, ", 1, true) ~= nil,
			"the row button is as wide as its label")
		AssertTrue(src:find("local buyW = Agio.UI.OfferGrid.BuyWidth(0)", 1, true) ~= nil, "the column follows the plain buy label")
		AssertEq(src:find("FitBuyButton", 1, true), nil, "the layout no longer re-fits the row button: its width is pinned to both labels")
		AssertTrue(src:find("SetWordWrap(false)", 1, true) ~= nil, "the row label never wraps")
		AssertEq(src:find("CumulativeUnits", 1, true), nil, "no cumulative walk is left")
		AssertEq(src:find("StartButtonWait", 1, true), nil, "the AH row button never shows waiting dots")
		AssertEq(src:find("qtyByItem", 1, true), nil, "Cantidad is not remembered per item key (qtyByItem removed)")
		AssertTrue(src:find("offer.hasBuyout == false", 1, true) ~= nil, "a row without a buyout is dimmed and inert")
	end)

	-- The row buy button keeps one width in both states: the widest of "Comprar" and "Confirmar" at the current text scale
	-- (Kit.FitButtonToLabels: the label at the Kit's measure, plus 16 px of padding).
	-- The fake client measures a label at 0.6 x its font size per character (the size the skin gives the label), so the
	-- expected widths are exact and the font offset change is visible in them.
	Test("Buy tab: the row buy button follows its label at the current text scale, and the column never moves", function()
		local prevCreateFrame = _G.CreateFrame
		local Text = Agio.Theme.Text
		local origOffset = Agio.Config.Get("uiFontOffset")
		local State = Agio.Enums.BuyButtonState
		local function Measured(text, size)
			return math.ceil(#tostring(text) * size * 0.6)
		end
		local function Fake(kind)
			local w = NewWidget(kind)
			rawset(w, "CreateFontString", function() return Fake("FontString") end)
			rawset(w, "SetFont", function(self, _, size) self._fontSize = size end)
			rawset(w, "GetStringWidth", function(self) return #tostring(self._text or "") * (self._fontSize or 10) * 0.6 end)
			rawset(w, "SetWidth", function(self, v) self._width = v end)
			rawset(w, "GetWidth", function(self) return self._width or 0 end)
			return w
		end

		-- The measuring font string is made by the client on first use: an earlier test's fake client must not make it.
		Agio.Kit.ResetLabelMeasureForTests()
		_G.CreateFrame = Fake
		local ok, err = pcall(function()
			Agio.Config.Set("uiFontOffset", 1); Text.SetOffset(1)
			local buy, confirm = Grid.BuyButtonText(State.IDLE), Grid.BuyButtonText(State.PENDING_CONFIRM)
			AssertEq(buy, "Comprar", "the default label is Comprar (es)")
			AssertEq(confirm, "Confirmar", "the pending label is Confirmar (es)")
			AssertEq(Grid.BuyLabels()[1], buy, "the labels list starts with the plain label")
			AssertEq(Grid.BuyLabels()[2], confirm, "and ends with the confirm label")
			-- The width the row button keeps at an offset: the wider of its two labels plus the 16 px Kit pads a label with,
			-- never below minW. Confirmar is the wider label, so both states share it.
			local function Needs(offset, minW)
				local widest = math.max(Measured(buy, 11 + offset), Measured(confirm, 11 + offset))
				return math.max(minW, widest + 16)
			end

			local btn = Grid.CreateBuyButton(Fake("Frame"), 60, 18)
			local idleW = btn:GetWidth()
			AssertEq(btn._label:GetText(), buy, "the button shows Comprar")
			AssertEq(idleW, Needs(1, 60), "the button is as wide as the wider label at offset 1, never below 60")

			Grid.RenderBuyButton(btn, State.PENDING_CONFIRM, true)
			AssertEq(btn._label:GetText(), confirm, "pending: the button shows Confirmar")
			AssertEq(btn:GetWidth(), idleW, "Confirmar: the button keeps its width (it does not grow)")

			Grid.RenderBuyButton(btn, State.IDLE, true)
			AssertEq(btn:GetWidth(), idleW, "back to Comprar: the same width")

			-- The buy column is the same width in both states: a pending button never moves the columns.
			AssertEq(Grid.BuyWidth(0), Needs(1, 0), "the column is the wider buy label")
			Grid.RenderBuyButton(btn, State.PENDING_CONFIRM, true)
			AssertEq(Grid.BuyWidth(0), Needs(1, 0), "a pending button leaves the column as it was")
			Grid.RenderBuyButton(btn, State.IDLE, true)

			-- A font offset change re-measures: the button (Kit.FitButtonToLabels) and the column follow the new text scale.
			Agio.Config.Set("uiFontOffset", 3); Text.SetOffset(3)
			AssertEq(btn:GetWidth(), Needs(3, 60), "offset 3: the button measures both labels again")
			Grid.RenderBuyButton(btn, State.PENDING_CONFIRM, true)
			AssertEq(btn:GetWidth(), Needs(3, 60), "offset 3, pending: the same width")
			AssertTrue(Needs(3, 60) > idleW, "a larger text scale makes the button wider")
			AssertEq(Grid.BuyWidth(0), Needs(3, 0), "the column follows the text scale")

			-- Every row of the Buy and Sell tabs and the Sniper use the same helper (guard against a fixed width coming back).
			local function Src(path)
				local fh = assert(io.open(path, "rb"))
				local text = fh:read("*a"):gsub("\r\n", "\n")
				fh:close()
				return text
			end
			AssertTrue(Src("Agio_AH/UI/SellView.lua"):find("OfferGrid.BuyWidth(0)", 1, true) ~= nil,
				"the Sell competition column is measured from the buy labels")
			AssertTrue(Src("Agio_AH/UI/SniperView.lua"):find("OfferGrid.BuyWidth(64)", 1, true) ~= nil,
				"the Sniper column is measured from the buy labels")
		end)
		Agio.Config.Set("uiFontOffset", origOffset); Text.SetOffset(origOffset)
		_G.CreateFrame = prevCreateFrame
		Agio.Kit.ResetLabelMeasureForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("AH adapters: winning an auction clears the pending queue and warns /reload once", function()
		AssertEq(Agio.AH.Buy.IsAuctionWonMessage(string.format(_G.ERR_AUCTION_WON_S, "[Lino]")), true, "Spanish won message")
		AssertEq(Agio.AH.Buy.IsAuctionWonMessage("You have won an auction for Linen Cloth."), false, "the client's text only: English is not matched on a Spanish client")
		AssertEq(Agio.AH.Buy.IsAuctionWonMessage(string.format(_G.AUCTION_REMOVED_MAIL_SUBJECT, "[Lino]")), false, "an unrelated message is ignored")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage("Este objeto ya no está disponible."), true, "the client's no-longer-available alert")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage("This item is no longer available."), false, "the English text is not the client's on a Spanish client")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage("The price has changed."), false, "a literal text the client does not send is not matched")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage("El precio ha cambiado."), false, "a literal Spanish text the client does not send is not matched")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage("That auction is no longer available."), false, "an unrelated line is not matched")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage(string.format(_G.ERR_AUCTION_WON_S, "[Lino]")), false, "a won message is not a desync")
		AssertEq(Agio.AH.Buy.IsIndexDesyncMessage(nil), false, "nil is safe")

		-- A pending commodity buy is dropped; the second clear reports nothing pending.
		local prevAH = _G.C_AuctionHouse
		_G.C_AuctionHouse = { StartCommoditiesPurchase = function() end }
		Agio.AH.Buy.StartCommodity(2589, 5, 100, function() end, function() end)
		AssertEq(Agio.AH.Buy.ClearPendingBuyQueue("test"), true, "the pending queue is cleared")
		AssertEq(Agio.AH.Buy.ClearPendingBuyQueue("test"), false, "nothing pending the second time")
		_G.C_AuctionHouse = prevAH

		-- A price change marks the list out of date (R blinks) and shows no toast: the refused purchase is the modal. A stale
		-- list with no purchase pending is a modal too. Nothing is refreshed or sent by itself.
		local prevNotify, prevRefusal, prevGetTime = Agio.Kit.Notify, Agio.Kit.ShowRefusal, _G.GetTime
		local clock = 100
		_G.GetTime = function() return clock end
		local notified, refusals, staleAnnounced = 0, {}, 0
		Agio.Kit.Notify = function() notified = notified + 1 end
		Agio.Kit.ShowRefusal = function(key) refusals[#refusals + 1] = key end
		Agio.AH.Buy.SetRecentAuctionWinForTests(0)
		Agio.AH.Buy.ClearListStale("test")
		Agio.Events.On("AH_LIST_STALE", function() staleAnnounced = staleAnnounced + 1 end)
		Agio.AH.Buy.NotifyReloadHint("price_changed")
		Agio.AH.Buy.NotifyReloadHint("price_changed")
		AssertEq(Agio.AH.Buy.IsListStale(), true, "the list is marked out of date")
		AssertEq(staleAnnounced, 1, "the mark is announced once")
		clock = clock + 10
		Agio.AH.Buy.NotifyReloadHint("index_desync")
		AssertEq(refusals[1], "index_desync", "the stale list is shown in a modal")
		AssertEq(notified, 0, "no toast for either notice")
		Agio.AH.Buy.ClearListStale("test")
		Agio.Kit.Notify, Agio.Kit.ShowRefusal, _G.GetTime = prevNotify, prevRefusal, prevGetTime
	end)

	Test("Buy tab: the Cantidad hint says an empty field buys nothing and 0 buys nothing, in every mode", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertEq(view:find("desde la más barata", 1, true), nil, "the Cantidad tooltip no longer says empty buys the row stack")
		AssertEq(view:find('SetText("Auto")', 1, true), nil, "the Cantidad placeholder is no longer Auto")
		AssertTrue(BV.Text("qty_tip_zero"):find("0 no compra", 1, true) ~= nil, "the tooltip says 0 buys nothing")
		AssertEq(BV.TEXT.qty_tip_buy.es:find("Máx", 1, true), nil, "no Máx/Max in the tooltip of any mode")
		AssertEq(BV.TEXT.qty_tip_buy.en:find("Max", 1, true), nil, "and no Max in English")
		AssertTrue(BV.TEXT.qty_tip_zero.en:find("buys nothing", 1, true) ~= nil, "the English tooltip says it too")
	end)

	Test("AH adapters: a ready commodity quote is not cancelled by the 5 s busy timeout", function()
		local prevAH, prevTimer = _G.C_AuctionHouse, _G.C_Timer
		local timers, timeoutEvents, readyCalls = {}, 0, 0
		_G.C_AuctionHouse = { StartCommoditiesPurchase = function() end }
		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		Agio.Events.On("AH_BUSY_TIMEOUT", function() timeoutEvents = timeoutEvents + 1 end)
		local function RunTimers()
			local pending = timers
			timers = {}
			for _, fn in ipairs(pending) do fn() end
		end

		-- The quote arrives: the player now has to click "Confirmar" on the row, which can take longer
		-- than the safety timeout. The pending purchase must survive it.
		Agio.AH.Buy.StartCommodity(2589, 5, 100, function(ok) if ok then readyCalls = readyCalls + 1 end end, function() end)
		AssertEq(Agio.AH.Gate.IsBusy(), true, "busy while the quote is requested")
		Agio.AH.Buy.HandleCommodityPrice(100, 500)
		AssertEq(readyCalls, 1, "the row button is told the quote is ready")
		AssertEq(Agio.AH.Gate.IsBusy(), false, "waiting for the confirm click is not a busy request")
		RunTimers()
		AssertEq(timeoutEvents, 0, "the safety timeout does not reset the row button after the quote")
		AssertEq(Agio.AH.Buy.ClearPendingBuyQueue("test"), true, "the ready purchase is still pending for the click")

		-- No quote ever arrives: the safety timeout still releases the button (and logs a warn that
		-- names the request kind, so a bid timeout and a quote timeout can be told apart).
		timers = {}
		local prevLog, timeoutKind = Agio.Log, nil
		Agio.Log = function(level, mod, event, _, data)
			if event == "busy.timeout" then timeoutKind = data and data.kind end
			return prevLog(level, mod, event, _, data)
		end
		Agio.AH.Buy.StartCommodity(2589, 5, 100, function() end, function() end)
		RunTimers()
		Agio.Log = prevLog
		AssertEq(timeoutEvents, 1, "a request that never gets a quote still times out")
		AssertEq(timeoutKind, "commodity", "the timeout warn names the request kind")
		Agio.AH.Buy.ClearPendingBuyQueue("test")

		_G.C_AuctionHouse, _G.C_Timer = prevAH, prevTimer
	end)

	Test("BuyLists: a fresh store starts with only the fixed Favorites list, with no injected example items", function()
		local prevLists = Agio.db.shoppingLists
		Agio.db.shoppingLists = nil
		Agio.db.favorites = nil
		local all = Agio.MODULES.BuyLists.GetLists()
		AssertEq(#all, 1, "only the fixed Favorites list exists")
		AssertEq(all[1].id, "favorites", "Favorites has its fixed id")
		AssertEq(#all[1].items, 0, "no example items are injected")
		AssertTrue(Agio.db.favorites == nil, "no legacy account favorites store is created")
		local src = ReadSource("Agio_AH/Modules/BuyLists.lua")
		AssertEq(src:find("MockData", 1, true), nil, "BuyLists never reads the mock catalog")
		local cfg = ReadSource("Agio/Core/ConfigSchema.lua")
		AssertTrue(cfg:find('F("shoppingLists", Kind.TABLE, Page.STATE, nil)', 1, true) ~= nil, "Config defaults to no lists")
		Agio.db.shoppingLists = prevLists
	end)

	Test("Buy tab: the advisor is informational only (no top-bar button) and the mode defaults are in Config", function()
		local _, buttons = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		local buyButtons = 0
		for i = 1, #buttons do
			if buttons[i]._testLabel == "Comprar" then
				buyButtons = buyButtons + 1
			end
		end
		AssertEq(buyButtons, 0, "the advisor is informational: the row Comprar buttons are the only ones")
		AssertEq(Cfg.Get("ahAskMode"), true, "Ask Mode defaults to true")
		AssertEq(Cfg.Get("ahGoblinMode"), false, "Goblin Mode defaults to false")
		AssertEq(Cfg.Get("ahBuyQtyMode"), nil, "the old quantity mode is gone")
	end)

	Test("BuyCoordinator: Ask Mode and Quick confirm the same purchase; the Confirmar click is the one physical confirmation, the modal is Ask only", function()
		local src = ReadSource("Agio_AH/Modules/Buy/BuyCoordinator.lua")
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(src:find("function Coordinator.ReadMode", 1, true) ~= nil, "the coordinator reads the mode hierarchy")
		AssertTrue(src:find("decision.confirm == Confirm.NONE", 1, true) ~= nil, "a purchase with no warning under Quick executes directly")
		AssertEq(src:find("autoConfirm", 1, true), nil, "no automatic confirmation from an event handler")
		AssertTrue(src:find("Agio.AH.Buy.ConfirmCommodity(itemID, q.qty)", 1, true) ~= nil,
			"both the modal's Confirmar and the row's Confirmar send the confirmation through the same call")
		AssertTrue(frame:find("Coordinator.SetPresenter(Agio.UI.AHModals)", 1, true) ~= nil, "the window wires the presenter")
		local modals = ReadSource("Agio_AH/UI/AHModals.lua")
		AssertTrue(modals:find("Kit.ShowModal", 1, true) ~= nil, "Ask Mode uses the unified modal")
		AssertEq(src:find("GuardModal", 1, true), nil, "no guard modal exists: Quick shows its warning on the row, Ask in its one modal")
		AssertEq(modals:find("GuardModal", 1, true), nil, "the presenter has no guard modal")
		-- The Sniper returns before the policy decision; a commodity is routed to the quote path before the policy runs.
		local clickAt = src:find("function Coordinator.Click", 1, true)
		AssertTrue(clickAt ~= nil, "Click exists")
		local sniperAt = src:find("mode == BuyMode.SNIPER and not ask", clickAt, true)
		local decideAt = src:find("DecidePurchase(item, offer, radar, qty, nil, ask)", clickAt, true)
		AssertTrue(sniperAt ~= nil and decideAt ~= nil and sniperAt < decideAt, "the Sniper lot under Quick returns before the policy")
		local commodityAt = src:find("if offer.isCommodity then", clickAt, true)
		local requestAt = src:find("RequestCommodity(item, offer, radar, onDone, qty, onEnd, mode, ask)", clickAt, true)
		AssertTrue(commodityAt ~= nil and requestAt ~= nil and commodityAt < decideAt and requestAt < decideAt,
			"every commodity goes through the one quote path before the policy runs")
		local _, quotesInClick = src:sub(clickAt):gsub("StartCommodity%(", "")
		AssertEq(quotesInClick, 0, "Click never asks for a quote itself")
		local _, quotesInFile = src:gsub("StartCommodity%(", "")
		AssertEq(quotesInFile, 1, "the one quote request is made once, in RequestCommodity, for both modes")
		AssertEq(src:find("allowPriceChange", 1, true), nil, "no commodity purchase allows a quote above its plan")
	end)

	Test("Commodity confirm: a call the client refuses locally marks the list stale; a missing API is refused with its reason", function()
		local prevAH = _G.C_AuctionHouse
		Agio.AH.Gate.SetStateForTests(nil, false)
		Agio.AH.Buy.ClearListStale("test")
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			StartCommoditiesPurchase = function() end,
			-- The client call is void: a failed call is one that raises (the Api wrapper reports it as not called).
			ConfirmCommoditiesPurchase = function() error("client refused the call") end,
		}
		-- A confirm is sent only for a ready quote (ConfirmCommodity refuses it otherwise): the quote is asked and answered first.
		Agio.AH.Buy.StartCommodity(2589, 3, 250, nil, function() end, nil, "Lino")
		Agio.AH.Buy.HandleCommodityPrice(250, 750)
		local ok, why = Agio.AH.Buy.ConfirmCommodity(2589, 3)
		AssertEq(ok, false, "the local call failed")
		AssertEq(why, Agio.Enums.PurchaseRefusal.CALL_FAILED, "with the refusal reason")
		AssertEq(Agio.AH.Buy.IsListStale(), true, "the list on screen is marked out of date, as after COMMODITY_PURCHASE_FAILED")
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end }
		Agio.AH.Buy.ClearListStale("test")
		local ok2, why2 = Agio.AH.Buy.ConfirmCommodity(2589, 3)
		AssertEq(ok2, false, "without the API nothing is sent")
		AssertEq(why2, Agio.Enums.PurchaseRefusal.API_MISSING, "and the reason is named")
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
	end)

	Test("BuyCoordinator: every log line names the coordinator's module (ah.buy.coordinator), never the bare ah module", function()
		local src = ReadSource("Agio_AH/Modules/Buy/BuyCoordinator.lua")
		AssertTrue(src:find('local LOG = "ah.buy.coordinator"', 1, true) ~= nil, "the file names its log module once")
		local bare = 0
		for line in src:gmatch("[^\n]+") do
			if line:find("Agio.Log(", 1, true) and line:find('"ah",', 1, true) then
				bare = bare + 1
			end
		end
		AssertEq(bare, 0, "no Agio.Log call passes the bare module ah")
	end)

	Test("Sell tab: the box shows the cap when a larger value is typed, and Máx offers the cap", function()
		local prevScan = Agio.AH.Post.ScanSellableBags
		local cloth = { key = "i:103", id = 103, name = "Cloth", maxStack = 200, bagQty = 1500, quality = 1, icon = 134400 }
		Agio.AH.Post.ScanSellableBags = function() return { cloth } end
		local ok, err = pcall(function()
			local root, buttons, edits = BuildView(function(parent, side, onBuy)
				local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
			end)
			local prevCreate = _G.CreateFrame
			_G.CreateFrame = function(kind) return NewWidget(kind) end
			local okR, errR = pcall(root.Refresh, root)
			_G.CreateFrame = prevCreate
			assert(okR, errR)

			local box
			for i = 1, #edits do
				if edits[i]:GetText() == "500" then box = edits[i] end
			end
			AssertTrue(box ~= nil, "the box opens on the posting cap of 500, the whole bag is 1500")
			-- A typed value is applied on Enter (or when the field loses focus).
			local function Type(text)
				box:SetText(text)
				box:GetScript("OnEnterPressed")(box)
			end
			Type("1200")
			AssertEq(box:GetText(), "500", "a typed value over the cap is shown as the cap")
			Type("40")
			AssertEq(box:GetText(), "40", "a typed value under the cap is kept")

			local maxBtn
			for i = 1, #buttons do
				if buttons[i]._testLabel == "Máx" then maxBtn = buttons[i] end
			end
			AssertTrue(maxBtn ~= nil, "the Sell tab has a Máx button")
			maxBtn:GetScript("OnClick")()
			AssertEq(box:GetText(), "500", "Máx offers the cap, not the whole bag")
		end)
		Agio.AH.Post.ScanSellableBags = prevScan
		AssertTrue(ok, tostring(err))
	end)

	Test("Buy modules: NextSellIndex keeps a listed item's row, and the same position once sold out", function()
		local A, B, C = { key = "i:1" }, { key = "i:2" }, { key = "i:3" }
		AssertEq(Planner.NextSellIndex({ A, B, C }, "i:2", 2), 2, "a listed item stays on its row")
		AssertEq(Planner.NextSellIndex({ A, B, C }, "i:3", 3), 3, "a listed last item stays on its row")
		AssertEq(Planner.NextSellIndex({ A, C }, "i:2", 2), 2, "a sold out row: the row now at the same position")
		AssertEq(Planner.NextSellIndex({ A, B }, "i:3", 3), 2, "a sold out last row: the new last row")
		AssertEq(Planner.NextSellIndex({ A }, "i:1", 1), 1, "the only row stays selected")
		AssertEq(Planner.NextSellIndex({ A }, "i:9", 4), 1, "a sold out row past the end: the last row")
		AssertEq(Planner.NextSellIndex({}, "i:1", 1), nil, "an empty list selects nothing")
	end)

	Test("Sell tab: a confirmed posting keeps the same item while it has units, else selects the next row, never after 20 seconds", function()
		local prevScan, prevPost, prevSearch = Agio.AH.Post.ScanSellableBags, Agio.AH.Post.PostFromBag, Agio.AH.Query.SearchItem
		local prevRegister, prevGetTime = Agio.Events.RegisterWoWEvent, _G.GetTime
		local prevNotify = Agio.Kit and Agio.Kit.Notify
		local clock, handlers, searches = 100, {}, {}
		local function Ore(id, qty)
			return {
				key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
				bag = 0, slot = id, itemKey = { itemID = id }, offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
			}
		end
		local bags = { Ore(201, 37), Ore(202, 12), Ore(203, 5) }
		Agio.AH.Post.ScanSellableBags = function() return bags end
		Agio.AH.Post.PostFromBag = function() return true end
		Agio.AH.Query.SearchItem = function(k) searches[#searches + 1] = k.itemID return true end
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		_G.GetTime = function() return clock end
		if Agio.Kit then Agio.Kit.Notify = function() end end
		local ok, err = pcall(function()
			local root, buttons, edits = BuildView(function(parent, side, onBuy)
				local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
			end)
			-- The edit boxes read their numbers from the text, as the client does.
			for i = 1, #edits do
				edits[i].GetNumber = function(self) return tonumber(self._text) or 0 end
			end
			local postBtn
			for i = 1, #buttons do
				if buttons[i]._testLabel == "Publicar" then postBtn = buttons[i] end
			end
			AssertTrue(postBtn ~= nil, "the Sell tab has a Publicar button")
			local function Publicar()
				postBtn:GetScript("OnClick")()
			end
			local function Show(items)
				bags = items
				local prevCreate = _G.CreateFrame
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local okR, errR = pcall(root.Refresh, root)
				_G.CreateFrame = prevCreate
				assert(okR, errR)
			end
			local function Fire()
				handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			end
			local function SelectedKey()
				local sel = root:GetSelectedItem()
				return sel and sel.key or nil
			end

			Show({ Ore(201, 37), Ore(202, 12), Ore(203, 5) })
			AssertEq(SelectedKey(), "i:201", "the first row is selected")
			-- The item still has units in the bags: it stays selected and its quantity opens on its default again.
			Publicar()
			Fire()
			AssertEq(SelectedKey(), "i:201", "the same item stays selected while it has units in the bags")
			AssertEq(edits[1]:GetText(), "37", "its quantity box opens on its default (the whole bag)")

			-- Its stack is gone: the row now at the same position is selected.
			Publicar()
			Show({ Ore(202, 12), Ore(203, 5) })
			Fire()
			AssertEq(SelectedKey(), "i:202", "201 sold out: the row at the same position")
			AssertEq(searches[#searches], 202, "the new selection searches its auctions")
			local sent202 = 0
			for _, k in ipairs(searches) do
				if k == 202 then sent202 = sent202 + 1 end
			end
			AssertEq(sent202, 1, "the refresh and the confirmation do not both search the same new selection")
			AssertEq(edits[1]:GetText(), "12", "the quantity box opens on the new item's maximum")

			Publicar()
			Show({ Ore(203, 5) })
			Fire()
			AssertEq(SelectedKey(), "i:203", "202 sold out: the row at the same position")

			Publicar()
			Show({ Ore(201, 37) })
			Fire()
			AssertEq(SelectedKey(), "i:201", "203 sold out past the end: the last row")

			-- A confirmation after the window is not this posting's: the selection stays.
			Show({ Ore(201, 37), Ore(202, 12) })
			Publicar()
			clock = clock + 21
			Fire()
			AssertEq(SelectedKey(), "i:201", "a late confirmation does not move the selection to the next row")

			-- Nothing left to sell: no row is selected.
			Publicar()
			Show({})
			Fire()
			AssertEq(SelectedKey(), nil, "an empty list selects nothing")
		end)
		Agio.AH.Post.ScanSellableBags, Agio.AH.Post.PostFromBag, Agio.AH.Query.SearchItem = prevScan, prevPost, prevSearch
		Agio.Events.RegisterWoWEvent = prevRegister
		_G.GetTime = prevGetTime
		if Agio.Kit then Agio.Kit.Notify = prevNotify end
		AssertTrue(ok, tostring(err))
	end)

	Test("Sell tab: one posting in flight disables Publicar, the generic busy timeout does not settle it, and the position is read at post time", function()
		local prevScan, prevPost, prevSearch = Agio.AH.Post.ScanSellableBags, Agio.AH.Post.PostFromBag, Agio.AH.Query.SearchItem
		local prevRegister, prevGetTime = Agio.Events.RegisterWoWEvent, _G.GetTime
		local prevNotify = Agio.Kit and Agio.Kit.Notify
		local clock, handlers, posts, bags = 100, {}, {}, {}
		local function Ore(id, qty, slot)
			return {
				key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 20, bagQty = qty, quality = 1, icon = 134400,
				bag = 0, slot = slot, itemKey = { itemID = id },
				offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
			}
		end
		Agio.AH.Post.ScanSellableBags = function() return bags end
		Agio.AH.Post.PostFromBag = function(bag, slot, _, qty)
			posts[#posts + 1] = { bag = bag, slot = slot, qty = qty }
			return true
		end
		Agio.AH.Query.SearchItem = function() return true end
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		_G.GetTime = function() return clock end
		if Agio.Kit then Agio.Kit.Notify = function() end end
		Agio.AH.Gate.SetStateForTests(nil, false)
		local ok, err = pcall(function()
			local root, buttons, edits = BuildView(function(parent, side, onBuy)
				local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
			end)
			for i = 1, #edits do
				edits[i].GetNumber = function(self) return tonumber(self._text) or 0 end
			end
			local postBtn
			for i = 1, #buttons do
				if buttons[i]._testLabel == "Publicar" then postBtn = buttons[i] end
			end
			AssertTrue(postBtn ~= nil, "the Sell tab has a Publicar button")
			local disabled = false
			postBtn.Disable = function() disabled = true end
			postBtn.Enable = function() disabled = false end
			local function Publicar() postBtn:GetScript("OnClick")() end
			local function Show(items)
				bags = items
				local prevCreate = _G.CreateFrame
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local okR, errR = pcall(root.Refresh, root)
				_G.CreateFrame = prevCreate
				assert(okR, errR)
			end
			local function SelectedKey()
				local sel = root:GetSelectedItem()
				return sel and sel.key or nil
			end

			Show({ Ore(201, 37, 1), Ore(202, 12, 2) })
			AssertEq(SelectedKey(), "i:201", "the first row is selected")

			Publicar()
			AssertEq(#posts, 1, "the first click posts")
			AssertEq(disabled, true, "Publicar is disabled while the posting awaits its confirmation")
			Publicar()
			AssertEq(#posts, 1, "a click while in flight sends nothing")

			-- The generic busy timeout (5 s) does not settle the posting: Publicar stays disabled until the server confirms it.
			Agio.Events.Emit("AH_BUSY_TIMEOUT")
			AssertEq(disabled, true, "the busy timeout leaves Publicar disabled while the posting waits")
			handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(SelectedKey(), "i:201", "the confirmed stack stays selected")

			-- The item's stack moved to another slot after the row was selected: the posting uses the current slot.
			bags = { Ore(201, 37, 9), Ore(202, 12, 2) }
			Publicar()
			AssertEq(posts[#posts].slot, 9, "the posting is sent from the slot found at post time")
			AssertEq(posts[#posts].qty, 37, "the quantity is clamped to the stack found now")
			Agio.Events.Emit("AH_REQUEST_FAILED")
			AssertEq(disabled, true, "an unrelated game error leaves the posting in flight")
			handlers["AUCTION_HOUSE_AUCTION_CREATED"]()
			AssertEq(disabled, false, "the server's confirmation settles it")

			-- The item is gone from the bags: nothing is posted.
			local before = #posts
			bags = { Ore(202, 12, 2) }
			Publicar()
			AssertEq(#posts, before, "a missing item is not posted")
			AssertEq(SelectedKey(), "i:202", "the list refreshes onto the item that is left")

			-- A failed call leaves Publicar enabled and no posting in flight.
			Agio.AH.Post.PostFromBag = function() return false end
			bags = { Ore(202, 12, 2) }
			Publicar()
			AssertEq(disabled, false, "a rejected posting leaves Publicar enabled")
		end)
		Agio.AH.Post.ScanSellableBags, Agio.AH.Post.PostFromBag, Agio.AH.Query.SearchItem = prevScan, prevPost, prevSearch
		Agio.Events.RegisterWoWEvent = prevRegister
		_G.GetTime = prevGetTime
		if Agio.Kit then Agio.Kit.Notify = prevNotify end
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	-- A stack of more than one posting is posted in parts: each Publicar posts the next 500 (or what is left), and a
	-- confirmed part keeps the selection, the quantity and the price, and searches nothing.
	local function SellStackHarness(onReady)
		local prevScan, prevPost, prevSearch = Agio.AH.Post.ScanSellableBags, Agio.AH.Post.PostFromBag, Agio.AH.Query.SearchItem
		local prevRegister, prevGetTime = Agio.Events.RegisterWoWEvent, _G.GetTime
		local prevNotify = Agio.Kit and Agio.Kit.Notify
		local prevTimer, prevReady = _G.C_Timer, Agio.AH.Gate.IsReadyToSend
		local clock, handlers, posts, searches, bags = 100, {}, {}, {}, {}
		local function Ore(id, qty, slot)
			return {
				key = "i:" .. id, id = id, name = "Ore " .. id, maxStack = 200, bagQty = qty, quality = 1, icon = 134400,
				bag = 0, slot = slot, itemKey = { itemID = id },
				offers = { { id = id, price = 5000, qty = 1, unitPrice = 5000 } },
			}
		end
		Agio.AH.Post.ScanSellableBags = function() return bags end
		Agio.AH.Post.PostFromBag = function(bag, slot, _, qty, price)
			posts[#posts + 1] = { slot = slot, qty = qty, price = price }
			return true
		end
		Agio.AH.Query.SearchItem = function(k) searches[#searches + 1] = k.itemID return true end
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		_G.GetTime = function() return clock end
		if Agio.Kit then Agio.Kit.Notify = function() end end
		Agio.AH.Gate.SetStateForTests(nil, false)
		local timers = {}
		local ready = true
		_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
		Agio.AH.Gate.IsReadyToSend = function() return ready end
		local ok, err = pcall(function()
			local root, buttons, edits = BuildView(function(parent, side, onBuy)
				local view = Agio.UI.SellView.Create(parent, side, onBuy)
				view:SetShown(true) -- the tab is on screen
				return view
			end)
			for i = 1, #edits do
				edits[i].GetNumber = function(self) return tonumber(self._text) or 0 end
			end
			local postBtn
			for i = 1, #buttons do
				if buttons[i]._testLabel == "Publicar" then postBtn = buttons[i] end
			end
			AssertTrue(postBtn ~= nil, "the Sell tab has a Publicar button")
			local disabled = false
			postBtn.Disable = function() disabled = true end
			postBtn.Enable = function() disabled = false end
			local function Publicar() postBtn:GetScript("OnClick")() end
			local function Show(items)
				bags = items
				local prevCreate = _G.CreateFrame
				_G.CreateFrame = function(kind) return NewWidget(kind) end
				local okR, errR = pcall(root.Refresh, root)
				_G.CreateFrame = prevCreate
				assert(okR, errR)
			end
			local function Confirm() handlers["AUCTION_HOUSE_AUCTION_CREATED"]() end
			local function SelectedKey()
				local sel = root:GetSelectedItem()
				return sel and sel.key or nil
			end
			local function RunTimers()
				local list = timers
				timers = {}
				for _, fn in ipairs(list) do fn() end
			end
			onReady({
				Ore = Ore, Show = Show, Publicar = Publicar, Confirm = Confirm, SelectedKey = SelectedKey,
				QtyText = function() return edits[1]:GetText() end, Disabled = function() return disabled end,
				RunTimers = RunTimers, posts = posts, searches = searches,
				SetBags = function(items) bags = items end, SetReady = function(v) ready = v end,
			})
		end)
		Agio.AH.Post.ScanSellableBags, Agio.AH.Post.PostFromBag, Agio.AH.Query.SearchItem = prevScan, prevPost, prevSearch
		Agio.Events.RegisterWoWEvent = prevRegister
		_G.GetTime = prevGetTime
		if Agio.Kit then Agio.Kit.Notify = prevNotify end
		_G.C_Timer = prevTimer
		Agio.AH.Gate.IsReadyToSend = prevReady
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end

	Test("Sell tab: a stack of 1200 is posted 500, 500, then 200 with the same quantity rule and price, and sold out moves on", function()
		SellStackHarness(function(h)
			h.Show({ h.Ore(201, 1200, 1), h.Ore(202, 5, 2) })
			AssertEq(h.SelectedKey(), "i:201", "the first row is selected")
			AssertEq(h.QtyText(), "500", "the box opens on one posting's maximum")

			h.Publicar()
			AssertEq(#h.posts, 1, "the first press posts")
			AssertEq(h.posts[1].qty, 500, "the first part is 500")
			local searchesBefore = #h.searches
			h.SetBags({ h.Ore(201, 700, 1), h.Ore(202, 5, 2) })
			h.Confirm()
			AssertEq(h.SelectedKey(), "i:201", "a confirmed part keeps the stack selected while it has units")
			AssertEq(h.QtyText(), "500", "a confirmed part keeps the quantity")
			AssertEq(#h.searches, searchesBefore, "a confirmed part searches nothing (the message slot stays free for the next Publicar)")

			h.Publicar()
			AssertEq(h.posts[2].qty, 500, "the second press posts the next 500")
			h.SetBags({ h.Ore(201, 200, 1), h.Ore(202, 5, 2) })
			h.Confirm()
			AssertEq(h.QtyText(), "200", "fewer than a stack left: the box shows what the next press posts")

			h.Publicar()
			AssertEq(h.posts[3].qty, 200, "the remainder is posted on the third press")
			h.SetBags({ h.Ore(202, 5, 2) })
			local before = #h.searches
			h.Confirm()
			AssertEq(h.SelectedKey(), "i:202", "sold out: the row at the same position is selected")
			AssertEq(#h.searches, before + 1, "the row now selected searches its auctions once")
			for i = 1, #h.posts do
				AssertEq(h.posts[i].price, h.posts[1].price, "every part keeps the price the player set")
			end
			AssertTrue(h.posts[1].price > 0, "the price is the one that was posted")
		end)
	end)

	Test("Sell tab: after a confirmed part, Publicar waits for the client to be ready, and the wait posts nothing", function()
		SellStackHarness(function(h)
			h.Show({ h.Ore(201, 1200, 1) })
			h.Publicar()
			AssertEq(h.Disabled(), true, "Publicar is disabled while the part awaits its confirmation")
			h.SetBags({ h.Ore(201, 700, 1) })
			h.SetReady(false)
			h.Confirm()
			AssertEq(h.Disabled(), true, "the client is still throttled: Publicar waits")
			h.RunTimers()
			AssertEq(h.Disabled(), true, "a poll while throttled keeps Publicar disabled")
			AssertEq(#h.posts, 1, "waiting posts nothing")
			h.SetReady(true)
			h.RunTimers()
			AssertEq(h.Disabled(), false, "ready: Publicar is enabled again")
			AssertEq(#h.posts, 1, "the poll that enabled Publicar posts nothing")
			h.Publicar()
			AssertEq(h.posts[2].qty, 500, "the next press posts the next 500")
		end)
	end)

	Test("Sell tab: non-stackable items post exactly one piece and keep quick sell", function()
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		AssertTrue(sell:find("IsNonStackable", 1, true) ~= nil, "the Sell tab checks maxStack")
		AssertTrue(sell:find("PostQty", 1, true) ~= nil, "posting quantity goes through the rule")
		AssertTrue(sell:find("SetUnitPrice(offer.unitPrice or offer.price)", 1, true) ~= nil,
			"quick sell copies the row's unit price")
		AssertEq(sell:find("ahMiddleClickRadar", 1, true), nil, "the middle-click preference is gone")
		AssertEq(sell:find("ahRowPaintSell", 1, true), nil, "the row-paint preference is gone")
		AssertTrue(sell:find('Agio.Config.Get("ahGoblinMode")', 1, true) ~= nil,
			"the middle click of the radar is governed by Goblin Mode")
		-- Same advisor as the Buy tab: informational only, no buttons and no quantity cap.
		AssertEq(sell:find("flipBuyBtn", 1, true), nil, "no Comprar button in the Sell advisor")
		AssertEq(sell:find("flipClearBtn", 1, true), nil, "no X button in the Sell advisor")
		AssertEq(sell:find("Comprar todo", 1, true), nil, "no Comprar todo in the Sell advisor")
		AssertEq(sell:find("Comprar cant.", 1, true), nil, "no Comprar cant. in the Sell advisor")
		AssertEq(sell:find("quickQtyBox", 1, true), nil, "the duplicate COMPETENCIA quantity input is gone")
		AssertTrue(sell:find("FlipRadar.Toggle(radar, selectedItem.id, unit)", 1, true) ~= nil,
			"the middle click sets the Flip Radar target")
		AssertEq(sell:find("radar.targetPrice = unit", 1, true), nil,
			"a primary click on a competition row never sets the FLIP target")
		AssertTrue(sell:find("%d uds", 1, true) ~= nil and sell:find("%d lotes", 1, true) ~= nil,
			"the advisor summary shows units and stacks")
		-- Goblin Mode buys only the green radar batch, never the target row above the cut.
		AssertTrue(sell:find("FlipRadar.BuildSweepOffer(eval, selectedItem, nil)", 1, true) ~= nil,
			"the row Comprar buys the profitable sweep in Goblin Mode")
	end)

	Test("Sniper: independent of the Buy quantity, Ask/Goblin modes and multi-row selection", function()
		local sniper = ReadSource("Agio_AH/UI/SniperView.lua")
		AssertTrue(sniper:find("flipQtyInput", 1, true) == nil, "sniper never reads the Buy quantity field")
		AssertTrue(sniper:find("RowSelection", 1, true) == nil, "sniper never paints a Buy range")
		AssertTrue(sniper:find("ResolveQty", 1, true) == nil and sniper:find("PlanRow", 1, true) == nil, "sniper never uses the Buy tab quantity rules")
		AssertTrue(sniper:find("CheckBuy", 1, true) ~= nil, "sniper validates its own threshold")
	end)

	Test("SniperEngine: only the cheapest commodity lot of a group can be bought; an item auction is bought by its id", function()
		local Engine = Agio.MODULES.SniperEngine
		local cheap = { key = "i:5:a", isCommodity = true, unitPrice = 50, count = 20, buyout = 1000, typical = 100 }
		local dear = { key = "i:5:b", isCommodity = true, unitPrice = 70, count = 5, buyout = 350, typical = 100 }
		local stack = { key = "i:5:c", isCommodity = false, unitPrice = 60, count = 3, buyout = 180, typical = 100 }
		local group = { auctions = { cheap, dear, stack } }
		local ok, reason = Engine.CanBuyNow(cheap, group)
		AssertEq(ok, true, "the cheapest commodity lot is buyable")
		AssertEq(reason, "ok", "reason ok")
		ok, reason = Engine.CanBuyNow(dear, group)
		AssertEq(ok, false, "a commodity lot that is not the cheapest cannot be bought as that lot")
		AssertEq(reason, "not_cheapest", "reason not_cheapest")
		AssertEq(Engine.CanBuyNow(stack, group), true, "an item auction is bought by its auction id, not by rank")
		AssertEq(Engine.CanBuyNow(nil, group), false, "no auction, no buy")
	end)

	Test("SniperEngine: a non-commodity stack is validated by its whole-stack buyout, not by unit x count", function()
		local Engine = Agio.MODULES.SniperEngine
		local cfg = { maxPct = 80 }
		-- 100 for 3 units: the per-unit price is rounded down to 33, so unit x count (99) is not the buyout.
		local ok, reason = Engine.CheckBuy({ isCommodity = false, unitPrice = 33, count = 3, buyout = 100, typical = 150 }, cfg)
		AssertEq(ok, true, "a rounded unit price is still a valid item auction lot")
		AssertEq(reason, "ok", "reason ok")
		AssertEq(Engine.CapturedLotIntact({ isCommodity = false, unitPrice = 33, count = 3, buyout = 100 }), true,
			"the item auction lot keeps its buyout")
		AssertEq(Engine.CapturedLotIntact({ isCommodity = true, unitPrice = 33, count = 3, buyout = 100 }), false,
			"a commodity lot must still be unit x count")
	end)

	Test("SniperEngine: the captured lot is validated against the Sniper thresholds", function()
		local Engine = Agio.MODULES.SniperEngine
		local cfg = { maxPct = 80 }
		local ok, reason = Engine.CheckBuy({ unitPrice = 80, count = 1, typical = 100, buyout = 80 }, cfg)
		AssertEq(ok, true, "80% of the market is under the threshold")
		AssertEq(reason, "ok", "reason")
		ok, reason = Engine.CheckBuy({ unitPrice = 90, count = 1, typical = 100, buyout = 90 }, cfg)
		AssertEq(ok, false, "90% is over the 80% threshold")
		AssertEq(reason, "over_threshold", "over_threshold")
		ok, reason = Engine.CheckBuy({ unitPrice = 120, count = 1, typical = 100, buyout = 120 }, { maxPct = 200 })
		AssertEq(ok, false, "a lot that leaves no profit is rejected")
		AssertEq(reason, "below_profit", "below_profit")
		ok, reason = Engine.CheckBuy({ unitPrice = 70, count = 2, typical = 100, buyout = 100 }, cfg)
		AssertEq(ok, false, "a buyout that no longer matches unit x count is not a valid lot")
		AssertEq(reason, "bad_lot", "bad_lot")
		AssertEq(Engine.CheckBuy(nil, cfg), false, "no auction is never bought")
		local offer = Engine.ToOffer({ offerId = 7, itemID = 2589, isCommodity = false, count = 3, unitPrice = 70, buyout = 210 })
		AssertEq(offer.qty, 3, "the offer keeps the captured lot quantity")
		AssertEq(offer.price, 70, "the offer keeps the captured unit price")
		AssertEq(offer.buyout, 210, "the offer keeps the captured whole-stack buyout")
	end)

	-- ---------------------------------------------------------------------------
	-- Strict buyout: the bridge sends the exact whole-stack amount and never bids
	-- ---------------------------------------------------------------------------
	-- Purchase outcomes, the request gate and the posting position (Agio.AH.Buy). The named handlers are driven
	-- directly: the client's events are not available offline.
	-- Runs fn with Agio.Log captured into `events` (the caller's table, so fn can read it).
	local function CaptureLog(events, fn)
		local prevLog = Agio.Log
		Agio.Log = function(level, _, evt, _, data)
			events[#events + 1] = { level = level, evt = evt, data = data or {} }
		end
		local ok, err = pcall(fn)
		Agio.Log = prevLog
		return ok, err
	end

	local function LastEvent(events, evt)
		for i = #events, 1, -1 do
			if events[i].evt == evt then return events[i] end
		end
		return nil
	end

	local function StubAuction(rows, calls, ready)
		_G.C_AuctionHouse = {
			PlaceBid = function(auctionID, amount) calls[#calls + 1] = { auctionID = auctionID, amount = amount } end,
			IsThrottledMessageSystemReady = function() return ready.value end,
			GetNumItemSearchResults = function() return #rows end,
			GetItemSearchResultInfo = function(_, index) return rows[index] end,
			SendSearchQuery = function() end,
			StartCommoditiesPurchase = function() end,
		}
	end

	Test("Refusals: every refusal of a player action is one toast with its es or en text and its severity, never a modal", function()
		local prevNotify, prevModal, prevLocale = Agio.Kit.Notify, Agio.Kit.ShowModal, _G.GetLocale
		local toasts, modals = {}, 0
		Agio.Kit.Notify = function(message, kind) toasts[#toasts + 1] = { message = message, kind = kind } end
		Agio.Kit.ShowModal = function() modals = modals + 1 end
		-- Severity table: error only for a real fault (the call failed, the outcome is unknown, a posting or a cancel
		-- was not accepted); warn for every purchase the market refused or outdated, and for every refusal before a send.
		local severity = {
			throttled = "warn", busy = "warn", call_failed = "error", aborted = "warn", unconfirmed = "error",
			game_error = "warn", failed = "warn", price_changed = "warn", quantity_changed = "warn", offer_gone = "warn",
			unavailable = "warn", api_missing = "warn", browsing = "warn", index_desync = "warn", ah_unavailable = "warn",
			no_item_ids = "warn", post_rejected = "error", post_unconfirmed = "error", post_fewer_units = "warn",
			item_gone = "warn", cancel_failed = "error", qty_not_aligned = "warn",
			sniper_stopped_busy = "warn", sniper_stopped_throttled = "warn",
		}
		local ok, err = pcall(function()
			for locale, want in pairs({ esES = "ocupada", enUS = "busy" }) do
				_G.GetLocale = function() return locale end
				Agio.Kit.ShowRefusal("throttled")
				AssertTrue(toasts[#toasts].message:find(want, 1, true) ~= nil, "the " .. locale .. " text is shown")
			end
			for key, want in pairs(severity) do
				_G.GetLocale = function() return "enUS" end
				local before = #toasts
				Agio.Kit.ShowRefusal(key, "Lino")
				AssertEq(#toasts, before + 1, key .. " shows one toast")
				local shown = toasts[#toasts]
				AssertTrue(type(shown.message) == "string" and shown.message ~= "" and shown.message ~= key, key .. " has text")
				AssertEq(shown.kind, want, key .. " has its severity")
			end
			AssertEq(modals, 0, "no refusal of a player action opens a modal")
			local count = 0
			for _ in pairs(severity) do count = count + 1 end
			AssertEq(#toasts, count + 2, "one toast per refusal key (the throttled text was shown in es and en)")
		end)
		Agio.Kit.Notify, Agio.Kit.ShowModal, _G.GetLocale = prevNotify, prevModal, prevLocale
		AssertTrue(ok, tostring(err))
	end)

	Test("No automatic retries: the AH UI never queues or re-sends a request", function()
		local buy = assert(loadfile("../tests/buy_view_source.lua"))()
		local auctions = ReadSource("Agio_AH/UI/AuctionsView.lua")
		local sniper = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		local sell = ReadSource("Agio_AH/UI/SellView.lua")
		AssertEq(buy:find("SendOrQueueQuery", 1, true), nil, "the Buy tab has no query queue")
		AssertEq(buy:find("FlushPendingQuery", 1, true), nil, "nothing flushes a queue")
		AssertEq(buy:find("RegisterWoWEvent(\"AUCTION_HOUSE_THROTTLED_SYSTEM_READY\"", 1, true), nil,
			"the Buy tab does not register the client's throttle event (the core emits AH_THROTTLE_READY)")
		AssertEq(buy:find("FlushPendingReagentSearch", 1, true), nil, "a parked reagent search is not resumed")
		AssertEq(auctions:find("After(1.5", 1, true), nil, "the undercut scan has no 1.5 s timer (the step waits for its result)")
		AssertEq(auctions:find("After(0.15", 1, true), nil, "the undercut scan has no 0.15 s pacing timer")
		AssertEq(auctions:find("PlaceBid", 1, true), nil, "the undercut scan never buys")
		AssertEq(sniper:find("Reintentando", 1, true), nil, "the Sniper does not retry a refused search")
		AssertEq(sell:find("AlertWarn(message)", 1, true) ~= nil, true, "the vendor warning is the only non-request notice left")
	end)

	Test("Labels: an auction without an item name shows the client-language default (Subasta es, Auction en)", function()
		local prevAH, prevLocale = _G.C_AuctionHouse, _G.GetLocale
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordBuy
		local calls, recorded = {}, {}
		local ready = { value = true }
		StubAuction({ [1] = { auctionID = 7, quantity = 2, buyoutAmount = 500 } }, calls, ready)
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = function(_, name) recorded[#recorded + 1] = name end
		end
		local offer = {
			auctionID = 7, itemID = 2589, itemKey = { itemID = 2589 },
			qty = 2, price = 500, unitPrice = 250, searchIndex = 1, hasBuyout = true,
		}
		local function BuyWithoutName(locale)
			_G.GetLocale = function() return locale end
			Agio.AH.Gate.SetStateForTests(nil, false)
			AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", nil, 2, offer), true, "the purchase is sent")
			Agio.AH.Buy.OnItemPurchaseCompleted(7)
		end
		local ok, err = pcall(function()
			BuyWithoutName("esMX")
			BuyWithoutName("enUS")
		end)
		_G.C_AuctionHouse = prevAH
		_G.GetLocale = prevLocale
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = prevRecord
		end
		assert(ok, err)
		AssertEq(recorded[1], "Subasta", "the Spanish client records the Spanish default name")
		AssertEq(recorded[2], "Auction", "the English client records the English default name")

		-- The owned-auction list names an item it cannot resolve: the auction default without a key, and the item number
		-- (Objeto #id / Item #id) when the key is known but has no name.
		local prevOwnedAH = _G.C_AuctionHouse
		local key = { itemID = 2589 }
		local cases = {
			{ locale = "enUS", itemKey = nil, expected = "Auction" },
			{ locale = "enUS", itemKey = key, expected = "Item #2589" },
			{ locale = "esMX", itemKey = key, expected = "Objeto #2589" },
		}
		local ownedOk, ownedErr = pcall(function()
			for _, c in ipairs(cases) do
				_G.C_AuctionHouse = {
					GetNumOwnedAuctions = function() return 1 end,
					GetOwnedAuctionInfo = function()
						return { saleStatus = 0, buyoutAmount = 500, quantity = 2, timeLeftSeconds = 3600, itemKey = c.itemKey }
					end,
				}
				_G.GetLocale = function() return c.locale end
				local owned = Agio.AH.Query.GetOwnedList()
				AssertEq(owned[1] and owned[1].name, c.expected, "owned row name on " .. c.locale)
			end
		end)
		_G.GetLocale = prevLocale
		_G.C_AuctionHouse = prevOwnedAH
		assert(ownedOk, ownedErr)
	end)

	Test("Purchase: a bought auction completes only on its own AUCTION_HOUSE_PURCHASE_COMPLETED and is recorded once", function()
		local prevAH = _G.C_AuctionHouse
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordBuy
		local calls, recorded, outcomes = {}, {}, {}
		local ready = { value = true }
		StubAuction({ [1] = { auctionID = 7, quantity = 2, buyoutAmount = 500 } }, calls, ready)
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = function(_, _, qty, amount) recorded[#recorded + 1] = { qty = qty, amount = amount } end
		end
		local offer = {
			auctionID = 7, itemID = 2589, itemKey = { itemID = 2589 },
			qty = 2, price = 500, unitPrice = 250, searchIndex = 1, hasBuyout = true,
		}
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer, function(done, why)
				outcomes[#outcomes + 1] = { done = done, why = why }
			end), true, "the purchase is sent")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "the purchase is in flight")
			AssertEq(#recorded, 0, "nothing is recorded at send time")
			Agio.AH.Buy.OnItemPurchaseCompleted(99)
			AssertEq(Agio.AH.Gate.IsBusy(), true, "a completion for another auction keeps waiting")
			AssertEq(#outcomes, 0, "no outcome for another auction")
			Agio.AH.Buy.OnItemPurchaseCompleted(7)
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the completion releases busy")
			AssertEq(#outcomes, 1, "one outcome")
			AssertEq(outcomes[1].done, true, "the outcome is a success")
			Agio.AH.Buy.OnItemPurchaseCompleted(7)
			AssertEq(#outcomes, 1, "the callback runs once")
			AssertEq(#recorded, 1, "recorded once, at completion")
			AssertEq(recorded[1].amount, 500, "recorded at the buyout")
			AssertEq(LastEvent(events, "buy.item.completed").data.auctionID, 7, "completion logged with its auction")
			AssertEq(LastEvent(events, "buy.item.unmatched").level, "warn", "a foreign completion is logged")
			AssertEq(LastEvent(events, "buy.item.copper_amount").data.copper, 500, "a copper buyout is logged with its copper part")
		end)
		_G.C_AuctionHouse = prevAH
		if Agio.Accounting then Agio.Accounting.RecordBuy = prevRecord end
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Purchase: without its answer the safety timeout logs buy.unconfirmed with its kind and stage, and records nothing", function()
		local prevAH = _G.C_AuctionHouse
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordBuy
		local calls, recorded, outcomes = {}, {}, {}
		local ready = { value = true }
		StubAuction({ [1] = { auctionID = 7, quantity = 2, buyoutAmount = 500 } }, calls, ready)
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = function() recorded[#recorded + 1] = true end
		end
		local offer = {
			auctionID = 7, itemID = 2589, itemKey = { itemID = 2589 },
			qty = 2, price = 500, unitPrice = 250, searchIndex = 1, hasBuyout = true,
		}
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer, function(done, why)
				outcomes[#outcomes + 1] = { done = done, why = why }
			end), true, "the purchase is sent")
			Agio.AH.Buy.OnBusyTimeout("bid")
			local unconfirmed = LastEvent(events, "buy.unconfirmed")
			AssertEq(unconfirmed.data.kind, "bid", "the timeout names the bid, not unknown")
			AssertEq(unconfirmed.data.stage, "bid", "the timeout names the stage")
			AssertEq(unconfirmed.data.auctionID, 7, "the timeout names the auction")
			AssertEq(outcomes[1].done, false, "the caller is told it did not complete")
			AssertEq(outcomes[1].why, "unconfirmed", "the reason is unconfirmed")
			AssertEq(#recorded, 0, "a purchase that never completed is not recorded")
			Agio.AH.Buy.OnItemPurchaseCompleted(7)
			AssertEq(#outcomes, 1, "a late completion does not call the cleared purchase again")
		end)
		_G.C_AuctionHouse = prevAH
		if Agio.Accounting then Agio.Accounting.RecordBuy = prevRecord end
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Requests: a purchase is sent while the message system is throttled (the client queues it), a search is refused while throttled and yields to a purchase in flight", function()
		local prevAH = _G.C_AuctionHouse
		local calls, searches = {}, 0
		local ready = { value = false }
		-- The window is open (AUCTION_HOUSE_SHOW in the game): the requests are refused by the client state, not by the close.
		Agio.AH.Gate.SetAHOpen(true)
		StubAuction({ [1] = { auctionID = 7, quantity = 2, buyoutAmount = 500 } }, calls, ready)
		_G.C_AuctionHouse.SendSearchQuery = function() searches = searches + 1 end
		_G.C_AuctionHouse.StartCommoditiesPurchase = function() calls.commodity = (calls.commodity or 0) + 1 end
		local offer = { auctionID = 7, itemID = 2589, itemKey = { itemID = 2589 }, qty = 2, price = 500, hasBuyout = true }
		local key = { itemID = 2589 }
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			local sent, reason = Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer)
			AssertEq(sent, true, "a purchase is sent while throttled: the client queues it")
			AssertEq(reason, nil, "with no refusal")
			AssertEq(#calls, 1, "PlaceBid is called once")
			AssertEq(Agio.AH.Query.SearchItem(key), false, "a search waits for the purchase in flight")
			AssertEq(LastEvent(events, "request.deferred_for_buy").data.reason, "busy", "the search refusal says busy")
			AssertEq(searches, 0, "no search reaches the client next to the purchase")
			local started, startReason = Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, nil, nil, "Lino")
			AssertEq(started, false, "a second purchase while one is in flight is refused")
			AssertEq(startReason, "busy", "as busy, not throttled")
			AssertEq(calls.commodity, nil, "StartCommoditiesPurchase is not called while a purchase is in flight")
			Agio.AH.Buy.ClearPendingBuyQueue("test")

			ready.value = false
			AssertEq(Agio.AH.Query.SearchItem(key), false, "a search is not sent while the client is throttled")
			AssertEq(searches, 0, "SendSearchQuery is not called while throttled")
			AssertEq(LastEvent(events, "request.refused").data.reason, "throttled", "the search refusal says throttled")

			ready.value = true
			Agio.AH.Gate.SetStateForTests(nil, false)
			AssertEq(Agio.AH.Query.SearchItem(key), true, "a search is sent once the client is ready and idle")
			AssertEq(searches, 1, "one search sent")
		end)
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Commodity purchase: the start and confirm steps are logged, and only the result event completes it", function()
		local prevAH = _G.C_AuctionHouse
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordBuy
		local confirmed, outcomes, recorded = nil, {}, {}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			StartCommoditiesPurchase = function() end,
			ConfirmCommoditiesPurchase = function(itemID, qty) confirmed = { itemID = itemID, qty = qty } end,
		}
		if Agio.Accounting then
			Agio.Accounting.RecordBuy = function(_, _, qty, total) recorded[#recorded + 1] = { qty = qty, total = total } end
		end
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			local started = Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function(done, why)
				outcomes[#outcomes + 1] = { done = done, why = why }
			end, nil, "Lino")
			AssertEq(started, true, "the start is sent")
			AssertEq(LastEvent(events, "commodity.start").data.stage, "start", "the start step is logged")
			Agio.AH.Buy.HandleCommodityPrice(250, 500)
			AssertEq(Agio.AH.Gate.IsBusy(), false, "the quote releases busy while the player confirms")
			local done = Agio.AH.Buy.ConfirmCommodity(2589, 2)
			AssertEq(done, true, "the confirm is sent")
			AssertEq(confirmed.qty, 2, "the confirm carries the quantity")
			AssertEq(LastEvent(events, "commodity.confirm").data.stage, "confirm", "the confirm step is logged")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "the confirm is in flight")
			Agio.AH.Buy.OnCommodityPurchaseSucceeded()
			AssertEq(LastEvent(events, "buy.commodity.completed").data.qty, 2, "the completion is logged")
			AssertEq(#outcomes, 1, "one outcome")
			AssertEq(outcomes[1].done, true, "success")
			AssertEq(#recorded, 1, "recorded once")
			Agio.AH.Buy.OnCommodityPurchaseSucceeded()
			AssertEq(#outcomes, 1, "a repeated result does nothing")
		end)
		_G.C_AuctionHouse = prevAH
		if Agio.Accounting then Agio.Accounting.RecordBuy = prevRecord end
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Commodity purchase: a timeout in the start stage is named by its stage and clears the flow", function()
		local prevAH = _G.C_AuctionHouse
		local outcomes = {}
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			StartCommoditiesPurchase = function() end,
		}
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, function(done, why)
				outcomes[#outcomes + 1] = { done = done, why = why }
			end, nil, nil, "Lino")
			Agio.AH.Buy.OnBusyTimeout("commodity")
			local unconfirmed = LastEvent(events, "buy.unconfirmed")
			AssertEq(unconfirmed.data.kind, "commodity", "the timeout names the commodity kind")
			AssertEq(unconfirmed.data.stage, "start", "the timeout names the start stage")
			Agio.AH.Buy.OnCommodityPurchaseSucceeded()
			AssertEq(#outcomes, 0, "the cleared flow never completes")
		end)
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Posting: PostFromBag sends nothing while throttled or while another request is in flight", function()
		local prevAH, prevEnum, prevLoc, prevCont = _G.C_AuctionHouse, _G.Enum, _G.ItemLocation, _G.C_Container
		local posted = 0
		_G.Enum = { ItemCommodityStatus = { Commodity = 1, Item = 0 } }
		_G.ItemLocation = { CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end }
		_G.C_Container = { GetContainerItemInfo = function() return { itemID = 2589, itemName = "Linen", stackCount = 9 } end }
		local ready = { value = false }
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return ready.value end,
			GetItemCommodityStatus = function() return 1 end,
			PostCommodity = function() posted = posted + 1 end,
		}
		Agio.AH.Gate.SetStateForTests(nil, false)
		local ok, err, events = pcall(function()
			local events = {}
			local ok2, err2 = CaptureLog(events, function()
				local sent, reason = Agio.AH.Post.PostFromBag(0, 1, 12, 5, 100)
				AssertEq(sent, false, "a throttled posting is not sent")
				AssertEq(reason, "throttled", "the reason is throttled")
				AssertEq(posted, 0, "PostCommodity is never called while throttled")
				ready.value = true
				Agio.AH.Gate.SetStateForTests(nil, true)
				local sent2, reason2 = Agio.AH.Post.PostFromBag(0, 1, 12, 5, 100)
				AssertEq(sent2, false, "a posting waits for the purchase in flight")
				AssertEq(reason2, "busy", "the reason is busy")
				AssertEq(posted, 0, "nothing is sent while busy")
				AssertEq(LastEvent(events, "request.refused").data.kind, "post", "the refusal names the posting")
			end)
			AssertTrue(ok2, tostring(err2))
		end)
		_G.C_AuctionHouse, _G.Enum, _G.ItemLocation, _G.C_Container = prevAH, prevEnum, prevLoc, prevCont
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Posting: the bag position is resolved again at post time, and a missing item is not posted", function()
		local prevScan = Agio.AH.Post.ScanSellableBags
		local entries = { { key = "i:201", bag = 0, slot = 4, bagQty = 7, slotQty = 7 } }
		Agio.AH.Post.ScanSellableBags = function() return entries end
		local events = {}
		local ok, err = CaptureLog(events, function()
			local found = Agio.AH.Post.FindSellableBag("i:201")
			AssertEq(found.slot, 4, "the current slot is returned, not one stored earlier")
			entries = { { key = "i:202", bag = 1, slot = 2, bagQty = 3, slotQty = 3 } }
			AssertEq(Agio.AH.Post.FindSellableBag("i:201"), nil, "an item no longer in the bags is not found")
			AssertEq(LastEvent(events, "bag.item_gone").level, "warn", "the missing item is logged")
		end)
		Agio.AH.Post.ScanSellableBags = prevScan
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: BuyItem sends the exact whole-stack buyout and aborts without one", function()
		local prevAH = _G.C_AuctionHouse
		local prevGet = _G.GetAuctionItemInfo
		_G.GetAuctionItemInfo = nil
		local calls = {}
		local rows = {
			[1] = { auctionID = 7, quantity = 2, buyoutAmount = 500 },
			[2] = { auctionID = 7, quantity = 2, buyoutAmount = 500 },
		}
		_G.C_AuctionHouse = {
			PlaceBid = function(auctionID, amount)
				calls[#calls + 1] = { auctionID = auctionID, amount = amount }
			end,
			GetNumItemSearchResults = function()
				return #rows
			end,
			GetItemSearchResultInfo = function(_, index)
				return rows[index]
			end,
		}
		local offer = {
			auctionID = 7, itemID = 2589, itemKey = { itemID = 2589 },
			qty = 2, price = 500, unitPrice = 250, searchIndex = 1, hasBuyout = true,
		}
		AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer), true, "buyout purchase accepted")
		AssertEq(#calls, 1, "PlaceBid called once")
		AssertEq(calls[1].auctionID, 7, "same auction")
		AssertEq(calls[1].amount, 500, "the whole-stack buyout is sent, never the unit price")

		-- A rotated index returns another auction at index 1: the bridge must scan by auctionID
		-- instead of verifying against the wrong row.
		calls = {}
		Agio.AH.Gate.SetStateForTests(nil, false)
		rows[1] = { auctionID = 99, quantity = 2, buyoutAmount = 500 }
		-- The previous purchase is ended first: a bid still waiting for its answer keeps the auction purchase pending.
		Agio.AH.Buy.CancelPendingSingle(Agio.Enums.PurchaseRefusal.CANCELLED)
		AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer), true, "the rotated index is found by auctionID")
		AssertEq(#calls, 1, "PlaceBid called once after the scan")
		AssertEq(calls[1].auctionID, 7, "the scanned auction is the one bought")
		AssertEq(calls[1].amount, 500, "its live buyout is sent")

		calls = {}
		rows[2].buyoutAmount = 0
		-- The previous purchase is ended first: a bid still waiting for its answer keeps the auction purchase pending.
		Agio.AH.Buy.CancelPendingSingle(Agio.Enums.PurchaseRefusal.CANCELLED)
		AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer), false, "no buyout aborts")
		AssertEq(#calls, 0, "PlaceBid is never called for a missing buyout")

		rows[2].buyoutAmount = 550
		AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer), false, "a different amount aborts")
		AssertEq(#calls, 0, "a bid is never sent")

		rows[2].buyoutAmount = 500
		rows[2].auctionID = 8
		AssertEq(Agio.AH.Buy.BuySingle(7, 500, "i:2589", "Lino", 2, offer), false, "a rotated auction aborts")
		AssertEq(#calls, 0, "no bid on a rotated index")

		_G.C_AuctionHouse = prevAH
		_G.GetAuctionItemInfo = prevGet
		Agio.AH.Buy.CancelPendingCommodity()
	end)

	-- Regression (AgioLogDB: 34 x buyout.abort no_live_row): the offer the AH really builds goes through
	-- Contracts.MakeOffer, which used to drop the itemKey table, and AHFrame handed BuyItem a string key. The
	-- live-row read needs a key table, so no item auction ever reached PlaceBid.
	Test("AH adapters: a MakeOffer item auction reaches PlaceBid with the table key and with the rebuilt fallback", function()
		local prevAH = _G.C_AuctionHouse
		local prevGet = _G.GetAuctionItemInfo
		_G.GetAuctionItemInfo = nil
		local calls, readKeys = {}, {}
		local rows = { [1] = { auctionID = 183168262, quantity = 14, buyoutAmount = 8500 } }
		_G.C_AuctionHouse = {
			PlaceBid = function(auctionID, amount)
				calls[#calls + 1] = { auctionID = auctionID, amount = amount }
			end,
			GetNumItemSearchResults = function() return #rows end,
			GetItemSearchResultInfo = function(key, index)
				readKeys[#readKeys + 1] = key
				return rows[index]
			end,
		}
		local clientKey = { itemID = 252792, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
		local function Built(withKey)
			return Agio.Contracts.MakeOffer({
				id = 183168262, auctionID = 183168262, itemID = 252792, itemKey = withKey and clientKey or nil,
				isCommodity = false, qty = 14, price = 8500, unitPrice = 607, hasBuyout = true, searchIndex = 1,
			})
		end
		local function Reset() calls, readKeys = {}, {} end
		local ok, err = pcall(function()
			-- MakeOffer keeps the table and the normalized string key side by side.
			local offer = Built(true)
			AssertEq(offer.itemKey, clientKey, "MakeOffer keeps the client item key table")
			AssertEq(type(offer.key), "string", "the normalized string key is untouched")
			AssertEq(Agio.Contracts.MakeOffer({ itemID = 5, itemKey = "i:5" }).itemKey, nil, "a string itemKey is not kept as a table")

			-- 1. AHFrame hands over the table (item.itemKey).
			Agio.AH.Gate.SetStateForTests(nil, false)
			-- The previous purchase is ended first: a bid still waiting for its answer keeps the auction purchase pending.
			Agio.AH.Buy.CancelPendingSingle(Agio.Enums.PurchaseRefusal.CANCELLED)
			AssertEq(Agio.AH.Buy.BuySingle(offer.auctionID, offer.price, clientKey, "Item", offer.qty, offer), true, "table key: accepted")
			AssertEq(#calls, 1, "table key: PlaceBid called once")
			AssertEq(calls[1].auctionID, 183168262, "table key: same auction")
			AssertEq(calls[1].amount, 8500, "table key: the whole-stack buyout, never the unit price")
			AssertEq(readKeys[1], clientKey, "table key: the live row is read with that table")

			-- 2. Only the string key arrives and the offer has no table: rebuilt with MakeItemKey.
			Reset()
			Agio.AH.Gate.SetStateForTests(nil, false)
			local bare = Built(false)
			AssertEq(bare.itemKey, nil, "the bare offer carries no table")
			-- The previous purchase is ended first: a bid still waiting for its answer keeps the auction purchase pending.
			Agio.AH.Buy.CancelPendingSingle(Agio.Enums.PurchaseRefusal.CANCELLED)
			AssertEq(Agio.AH.Buy.BuySingle(bare.auctionID, bare.price, "i:252792", "Item", bare.qty, bare), true, "fallback: accepted")
			AssertEq(#calls, 1, "fallback: PlaceBid called once")
			AssertEq(calls[1].amount, 8500, "fallback: the whole-stack buyout")
			AssertEq(type(readKeys[1]), "table", "fallback: the key is rebuilt as a table")
			AssertEq(readKeys[1].itemID, 252792, "fallback: rebuilt from the offer item id")

			-- 3. Still strict: a missing row or a changed buyout never becomes a bid.
			Reset()
			rows[1] = nil
			-- The previous purchase is ended first: a bid still waiting for its answer keeps the auction purchase pending.
			Agio.AH.Buy.CancelPendingSingle(Agio.Enums.PurchaseRefusal.CANCELLED)
			AssertEq(Agio.AH.Buy.BuySingle(offer.auctionID, offer.price, clientKey, "Item", offer.qty, offer), false, "no live row aborts")
			AssertEq(#calls, 0, "no live row: no PlaceBid")
			rows[1] = { auctionID = 183168262, quantity = 14, buyoutAmount = 9000 }
			AssertEq(Agio.AH.Buy.BuySingle(offer.auctionID, offer.price, clientKey, "Item", offer.qty, offer), false, "a changed buyout aborts")
			AssertEq(#calls, 0, "changed buyout: no PlaceBid")
			AssertEq(Agio.AH.Buy.BuySingle(bare.auctionID, bare.price, "i:252792", "Item", bare.qty, bare), false, "fallback path also aborts on a changed buyout")
			AssertEq(#calls, 0, "fallback changed buyout: no PlaceBid")
		end)
		_G.C_AuctionHouse = prevAH
		_G.GetAuctionItemInfo = prevGet
		Agio.AH.Buy.CancelPendingCommodity()
		AssertTrue(ok, tostring(err))
	end)

	Test("AH adapters: a non-stackable item auction shows its buyout as the unit price, a stackable one divides", function()
		local prevAH = _G.C_AuctionHouse
		local prevResolve = Agio.ItemInfo.Resolve
		local rows = { [1] = { auctionID = 11, quantity = 14, buyoutAmount = 8500 } }
		_G.C_AuctionHouse = {
			GetNumItemSearchResults = function() return #rows end,
			GetItemSearchResultInfo = function(_, index) return rows[index] end,
		}
		local ok, err = pcall(function()
			Agio.ItemInfo.Resolve = function() return 1 end
			local offers = Agio.AH.Query.GetSearchOffers({ itemID = 252792, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, false)
			AssertEq(#offers, 1, "one offer")
			AssertEq(offers[1].price, 8500, "the whole buyout is the price")
			AssertEq(offers[1].unitPrice, 8500, "non-stackable: the unit price is the buyout, not buyout / quantity")
			AssertEq(offers[1].qty, 14, "the reported quantity is untouched (the buyout validation compares it)")

			Agio.ItemInfo.Resolve = function() return 20 end
			offers = Agio.AH.Query.GetSearchOffers({ itemID = 2589, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, false)
			AssertEq(offers[1].unitPrice, math.floor(8500 / 14), "stackable: buyout / quantity as before")
		end)
		Agio.ItemInfo.Resolve = prevResolve
		_G.C_AuctionHouse = prevAH
		AssertTrue(ok, tostring(err))
	end)

	Test("BuyCoordinator: the item auction purchase hands the item key table to BuySingle", function()
		local coord = ReadSource("Agio_AH/Modules/Buy/BuyCoordinator.lua")
		AssertTrue(coord:find("item and (item.itemKey or item.key or item.id)", 1, true) ~= nil,
			"BuySingle receives item.itemKey first")
	end)

	Test("AH adapters: offers never take minBid as a price and item links never pass a bare itemID", function()
		local src = ReadSource("Agio/Adapters/AH/AuctionQueryService.lua")
			.. ReadSource("Agio_AH/Modules/Services/AuctionBuyService.lua")
			.. ReadSource("Agio/Adapters/AH/AuctionApi.lua")
		AssertEq(src:find("SafeNum(r.minBid)", 1, true), nil, "minBid is not a price fallback")
		AssertTrue(src:find("buyoutValidator(expected, live)", 1, true) ~= nil, "the buyout guard runs before PlaceBid")
		AssertTrue(src:find("item.linkLocation", 1, true) ~= nil, "the link is resolved from an ItemLocation")

		local prevItem, prevLoc = _G.C_Item, _G.ItemLocation
		local numericCall = false
		_G.C_Item = {
			GetItemLink = function(loc)
				if type(loc) ~= "table" then
					numericCall = true
					error("Usage: GetItemLink(itemLocation)")
				end
				return "|Hitem:2589|h"
			end,
			GetItemInfo = function()
				return "Lino", nil, 1, 1, 1, "", "", 20, nil, nil, nil, nil, nil, nil, nil, nil, "|Hitem:2589|h"
			end,
		}
		_G.ItemLocation = { CreateFromItemID = function(id) return { itemID = id } end }
		AssertEq(Agio.AH.Api.GetItemLink(2589), "|Hitem:2589|h", "link from the item location")
		_G.ItemLocation = nil
		_G.C_Item.GetItemInfo = function()
			return "Lino", "|Hitem:2589|h", 1
		end
		AssertEq(Agio.AH.Api.GetItemLink(2589), "|Hitem:2589|h", "link from GetItemInfo when no location exists")
		AssertEq(numericCall, false, "GetItemLink was never called with a bare itemID")
		_G.C_Item, _G.ItemLocation = prevItem, prevLoc
	end)

	-- ---------------------------------------------------------------------------
	-- Unified compact modal with a real severity
	-- ---------------------------------------------------------------------------
	Test("Kit: compact messages and INFO / AVISO / ERROR severities", function()
		local Kit = Agio.Kit
		AssertEq(Kit.CompactMessage("  uno   dos  "), "uno dos", "whitespace collapsed")
		AssertEq(Kit.CompactMessage("|cffffd1001g 20s 5c|r"), "1g 20s 5c", "colour codes are stripped")
		AssertEq(Kit.CompactMessage("|Hitem:2589|h[Lino]|h x5"), "[Lino] x5", "item links keep their label")
		AssertEq(Kit.CompactMessage("|TInterface\\Icons\\INV_Misc_Coin_02:16|t listo"), "listo", "textures are stripped")
		-- E23: the cap is 160 visible UTF-8 characters (a character is not a byte); a longer text is cut and ends with "…".
		local function Chars(s)
			local _, continuation = s:gsub("[\128-\191]", "")
			return #s - continuation
		end
		local ascii160 = string.rep("a", 160)
		AssertEq(Kit.CompactMessage(ascii160), ascii160, "160 ASCII characters are shown unchanged")
		local accented160 = string.rep("ñ", 160)
		AssertEq(Kit.CompactMessage(accented160), accented160, "160 accented characters are shown unchanged (not counted in bytes)")
		local long = string.rep("palabra ", 60)
		local short = Kit.CompactMessage(long)
		AssertTrue(Chars(short) <= 161, "a long text keeps at most 160 characters plus the ellipsis")
		AssertTrue(short:find("…", 1, true) ~= nil, "a long text is trimmed with an ellipsis")
		local cut161 = Kit.CompactMessage(string.rep("ó", 161))
		AssertTrue(Chars(cut161) <= 161 and cut161:sub(-3) == "…", "161 accented characters are cut with an ellipsis")

		-- Modal body: each line keeps its own cap; empty lines are dropped (the estimate line is a second line).
		AssertEq(Kit.CompactModalBody("uno\n\ndos"), "uno\ndos", "empty body lines are dropped")
		local guardLine = string.rep("ñ", 170)
		local estimate = "Compra estimada: 3 × 1g = 3g."
		local body = Kit.CompactModalBody(guardLine .. "\n" .. estimate)
		local firstLine, secondLine = body:match("^(.-)\n(.*)$")
		AssertTrue(firstLine ~= nil and Chars(firstLine) <= 161, "the guard text is capped at 160 characters")
		AssertEq(secondLine, estimate, "the estimate line keeps its own text and is not cut by the guard cap")

		-- UTF-8: multi-byte characters are never cut in half.
		local function ValidUtf8(s)
			local i = 1
			while i <= #s do
				local b = s:byte(i)
				local n
				if b < 0x80 then n = 1
				elseif b >= 0xC2 and b <= 0xDF then n = 2
				elseif b >= 0xE0 and b <= 0xEF then n = 3
				elseif b >= 0xF0 and b <= 0xF4 then n = 4
				else return false end
				for j = 1, n - 1 do
					local c = s:byte(i + j)
					if not c or c < 0x80 or c > 0xBF then return false end
				end
				i = i + n
			end
			return true
		end
		local accented = string.rep("ñ", 120)
		AssertTrue(ValidUtf8(Kit.CompactMessage(accented, 31)), "the truncation never splits a UTF-8 sequence")
		AssertTrue(ValidUtf8(Kit.CompactMessage("Comprar Paño de lino por 1g 20s 5c", 24)), "mixed text stays valid")

		local spec, key = Kit.GetModalSeverity("warn")
		AssertEq(key, "warn", "warn maps to the warn severity")
		AssertEq(spec.title, "sev_warn_title", "the warn title is a kit text key")
		spec, key = Kit.GetModalSeverity("error")
		AssertEq(key, "error", "error maps to the error severity")
		AssertEq(spec.title, "sev_error_title", "the error title is a kit text key")
		spec = Kit.GetModalSeverity("info")
		AssertEq(spec.title, "sev_info_title", "the info title is a kit text key")
		local src = ReadSource("Agio/UI/Kit.lua")
		AssertTrue(src:find("_badge", 1, true) == nil and src:find("sev_warn_label", 1, true) == nil,
			"the modal draws no severity badge, as the prototype's confirm")
		AssertTrue(src:find("Agio.Log", 1, true) ~= nil, "the full detail is logged, not shown")
		AssertTrue(src:find('title = "sev_warn_title"', 1, true) ~= nil and src:find('title = "sev_error_title"', 1, true) ~= nil,
			"each severity carries its own title key")
		AssertTrue(src:find("modalActiveOpts", 1, true) ~= nil, "replacing a modal cancels the previous request")
	end)

	Test("Kit: a modal that cannot be built is fail-closed", function()
		local Kit = Agio.Kit
		local prevTheme = Agio.Theme
		Agio.Theme = nil
		local confirmed = 0
		local f = Kit.ShowModal({ severity = "warn", message = "x", onConfirm = function() confirmed = confirmed + 1 end })
		Agio.Theme = prevTheme
		AssertEq(f, nil, "no modal frame")
		AssertEq(confirmed, 0, "a missing modal never auto-confirms")
	end)

	Test("Kit: an open confirmation is cancelled when a new modal replaces it", function()
		local Kit = Agio.Kit
		local prevCreate = _G.CreateFrame
		_G.CreateFrame = function(kind) return NewWidget(kind) end
		local cancelled = 0
		Kit.ShowModal({ message = "primero", onCancel = function() cancelled = cancelled + 1 end })
		Kit.ShowModal({ message = "segundo" })
		_G.CreateFrame = prevCreate
		AssertEq(cancelled, 1, "the previous onCancel ran before the replacement")
	end)

	Test("Confirmation guards: wallet share is strictly above 25 %, the first triggered guard is the one warning, the percent rounds", function()
		local function Decide(cost, money, safeTriggered)
			local safe = { needsConfirm = safeTriggered == true, reason = "market_ceiling", info = { unitPrice = cost, pct = 130, limitPct = 120 } }
			return Policy.Decide({ item = { name = "Lino" }, offer = { isCommodity = false, price = cost, qty = 1 }, qty = 1,
				totalPrice = cost, money = money, ask = false, safe = safe })
		end
		AssertEq(Lot.ExceedsWalletShare(25, 100), false, "exactly 25 % shows no guard")
		AssertEq(Lot.ExceedsWalletShare(26, 100), true, "above 25 % triggers the wallet guard")
		AssertEq(Decide(25, 100, false).guard, nil, "no guard at 25 %")
		AssertEq(Decide(26, 100, false).guard, "wallet_share_25", "the wallet guard triggers above 25 %")
		AssertEq(Decide(26, 100, true).guard, "safe_buy_ceiling", "both guards: the safe-buy ceiling is the one warning (first in order)")
		AssertEq(Decide(1, 100, true).guard, "safe_buy_ceiling", "the safe-buy ceiling alone triggers its guard")
		AssertEq(Lot.SpendPct(150, 100), 150, "the percent of gold is shown as an integer")
		AssertEq(Lot.SpendPct(1, 3), 33, "the percent rounds to the nearest integer")
		AssertEq(Lot.SpendPct(5, 0), 0, "an unknown wallet never shows a percent")
	end)

	Test("Confirmation guards: the final es and en texts fill every placeholder and fit the 160 cap (E15, E16, E25)", function()
		local function Chars(s)
			local _, continuation = s:gsub("[\128-\191]", "")
			return #s - continuation
		end
		local prevLocale = _G.GetLocale
		-- Sample values of spec-delta.md: total 123g 45s 67c, unit 12g 34s 56c, qty 250, pct 150, threshold 150.
		for _, locale in ipairs({ "esES", "enUS" }) do
			_G.GetLocale = function() return locale end
			local wallet = Policy.Decide({ item = { name = "Lino" }, offer = { isCommodity = true, price = 4938, qty = 250 }, qty = 250,
				totalPrice = 1234567, money = 2000000, ask = false, safe = { needsConfirm = false } })
			local ceiling = Policy.Decide({ item = { name = "Lino" }, offer = { isCommodity = true, price = 123456, qty = 250 }, qty = 250,
				totalPrice = 1234567, money = 100000000, ask = false,
				safe = { needsConfirm = true, reason = "market_ceiling", info = { unitPrice = 123456, pct = 150, limitPct = 150 } } })
			for id, d in pairs({ wallet_share_25 = wallet, safe_buy_ceiling = ceiling }) do
				AssertEq(d.guard, id, locale .. " " .. id .. ": the guard is the one triggered")
				for line in d.prompt.message:gmatch("[^\n]+") do
					AssertEq(line:find("%s", 1, true), nil, locale .. " " .. id .. ": no %s left unfilled")
					AssertEq(line:find("%d", 1, true), nil, locale .. " " .. id .. ": no %d left unfilled")
					-- Visible characters: the coin colour codes of Money.Format are stripped before the cap (spec-delta.md).
					AssertTrue(Chars(Agio.Kit.StripRichText(line)) <= 160, locale .. " " .. id .. ": the line fits the 160 cap")
				end
			end
			AssertEq(wallet.prompt.title, BV.Text("ask_wallet_title", 62), locale .. ": the title names the share of the gold")
			AssertEq(ceiling.prompt.title, BV.Text("ask_market_title", 150), locale .. ": the title names the price over the market")
			AssertEq(ceiling.prompt.message, BV.Text("ask_question", "Lino", 250, Agio.Money.Format(1234567)), locale .. ": the message is the question alone")
		end
		_G.GetLocale = prevLocale
	end)

	Test("Goblin guards: the Sniper never uses the guard list, the safe-buy threshold or a modal, and a refusal never stops it", function()
		local sniper = ReadSource("Agio_AH/Modules/SniperEngine.lua")
		AssertEq(sniper:find("sniper_refused", 1, true), nil, "the removed sniper_refused key is not used (C22)")
		AssertEq(sniper:find("sniper_stopped_busy", 1, true), nil, "a refused step does not stop the Sniper")
		AssertEq(sniper:find("sniper_stopped_throttled", 1, true), nil, "a refused step does not stop the Sniper")
		AssertEq(sniper:find("ShowModal", 1, true), nil, "the Sniper opens no modal (E11, E17)")
		AssertEq(sniper:find("FirstGoblinGuard", 1, true), nil, "the Sniper never evaluates the Goblin guards (E11)")
		AssertEq(sniper:find("safeBuyMaxPctMarket", 1, true), nil, "the Sniper has no safe-buy threshold (E11)")
	end)

	Test("Modal: 440 wide, height follows the measured body (min 150, no 210 clamp), re-measured on font changes (E24, E26)", function()
		local src = ReadSource("Agio/UI/Kit.lua")
		AssertTrue(src:find("local MODAL_WIDTH = 440", 1, true) ~= nil, "MODAL_WIDTH is 440")
		AssertTrue(src:find("local MODAL_MAX_CHARS = 160", 1, true) ~= nil, "MODAL_MAX_CHARS is 160")
		AssertEq(src:find("math.min(210", 1, true), nil, "no fixed 210 height clamp")
		AssertTrue(src:find("local MODAL_MIN_HEIGHT = 150", 1, true) ~= nil, "the minimum height is 150")
		AssertTrue(src:find("MeasureModal(f)", 1, true) ~= nil, "the modal is measured when it is shown")
		AssertTrue(src:find("Theme.OnFontsChanged(function()\n", 1, true) ~= nil and src:find("MeasureModal(f)", 1, true) ~= nil,
			"the modal is re-measured on font changes while it is shown")
		AssertTrue(src:find("Kit.CompactModalBody(opts.message)", 1, true) ~= nil, "the body is capped line by line")
	end)

	Test("Buy tab: the Goblin advisor is informational only and clears on AH close", function()
		local src = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertEq(src:find("flipBuyBtn", 1, true), nil, "no Comprar button in the advisor")
		AssertEq(src:find("flipClearBtn", 1, true), nil, "no X button in the advisor")
		AssertEq(src:find("Comprar todo", 1, true), nil, "no Comprar todo in the Buy advisor")
		AssertEq(src:find("Comprar cant.", 1, true), nil, "no Comprar cant. in the Buy advisor")
		AssertTrue(src:find("%d uds", 1, true) ~= nil and src:find("%d lotes", 1, true) ~= nil,
			"the summary shows units and stacks")
		AssertTrue(src:find("ganancia", 1, true) ~= nil, "the summary shows the estimated profit")
		AssertEq(src:find("ROI", 1, true), nil, "the advisor no longer shows ROI")
		AssertTrue(src:find('RegisterWoWEvent("AUCTION_HOUSE_CLOSED"', 1, true) ~= nil,
			"closing the AH ends the session")
		AssertEq(src:find("qtyByItem", 1, true), nil, "no saved quantity exists to clear on close")
		AssertTrue(src:find('role = "target"', 1, true) ~= nil, "the target row is marked in FLIP")
		AssertTrue(src:find("local isTarget = activeBatch", 1, true) ~= nil, "the target row is painted")
		AssertTrue(src:find("local value = FieldValueOf(batch)", 1, true) ~= nil and src:find("wanted = tostring(value)", 1, true) ~= nil,
			"Goblin row Comprar buys only the profitable batch amount, in the field's unit (units, or whole stacks in stacks mode)")
	end)

	Test("AHFrame: R runs at once (no cooldown, no automatic refresh); a refresh that is never refused shows no toast", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		local svc = ReadSource("Agio/Adapters/AH/AuctionRefreshService.lua")
		AssertTrue(view:find("Refresh.RequestRefresh(Agio.Enums.RefreshSource.BUTTON)", 1, true) ~= nil,
			"the offers refresh button is a player refresh (never the frame argument of OnClick)")
		AssertEq(frame:find("Refresh.RequestRefresh(RefreshSource.BUTTON)", 1, true), nil,
			"the title bar has no R button any more")
		AssertTrue(frame:find("Refresh.RequestRefresh(RefreshSource.HOTKEY)", 1, true) ~= nil, "the R key is a player refresh")
		AssertEq(svc:find("REFRESH_COOLDOWN", 1, true), nil, "no cooldown in the refresh service")
		AssertEq(svc:find("AH_AUTO_REFRESH", 1, true), nil, "no automatic refresh event")
		AssertEq(svc:find("ShowRefusal", 1, true), nil, "navigation never shows a refusal toast")
		AssertEq(Agio.AH.Refresh.REFRESH_COOLDOWN, nil, "the cooldown constant is gone")
		AssertEq(Agio.AH.Refresh.RequestAutoRefresh, nil, "the automatic refresh is gone")
		AssertTrue(ReadSource("Agio_AH/UI/AHModals.lua"):find("if reason == Refusal.OFFER_GONE then", 1, true) ~= nil,
			"the offer-gone case is one toast, shown by the buy service")
	end)

	Test("Commodity cancel: cancel, AH close and index desync each log buy.cancelled with the reason and call the callbacks once", function()
		local prevAH = _G.C_AuctionHouse
		local reasons = { "cancelled", "ah_closed", "index_desync" }
		local ok, err = pcall(function()
			_G.C_AuctionHouse = {
				IsThrottledMessageSystemReady = function() return true end,
				StartCommoditiesPurchase = function() end,
			}
			for _, reason in ipairs(reasons) do
				Agio.AH.Gate.SetStateForTests(nil, false)
				local readyCalls, doneCalls = {}, {}
				local events = {}
				local okC, errC = CaptureLog(events, function()
					AssertEq(Agio.AH.Buy.StartCommodity(2589, 2, 250, function(done, why)
						readyCalls[#readyCalls + 1] = { done = done, why = why }
					end, function(done, why)
						doneCalls[#doneCalls + 1] = { done = done, why = why }
					end, nil, "Lino"), true, "the start is sent")
					if reason == "cancelled" then
						Agio.AH.Buy.CancelPendingCommodity()
					elseif reason == "ah_closed" then
						Agio.AH.Buy.OnAHClosed()
					else
						Agio.AH.Buy.ClearPendingBuyQueue("index_desync")
					end
					local cancelled = LastEvent(events, "buy.cancelled")
					AssertTrue(cancelled ~= nil, reason .. " logs buy.cancelled")
					AssertEq(cancelled.level, "warn", reason .. " is a warn")
					AssertEq(cancelled.data.reason, reason, reason .. " names its reason")
					AssertEq(cancelled.data.stage, "start", reason .. " names the stage")
					AssertEq(cancelled.data.itemID, 2589, reason .. " names the item")
					AssertEq(#doneCalls, 1, reason .. " calls the completion callback once")
					AssertEq(doneCalls[1].done, false, reason .. " reports ok = false")
					AssertEq(doneCalls[1].why, reason, reason .. " passes the reason")
					AssertEq(#readyCalls, 1, reason .. " calls the quote callback once (no quote had arrived)")
					AssertEq(readyCalls[1].done, false, reason .. " quote callback reports ok = false")
					AssertEq(Agio.AH.Gate.IsBusy(), false, reason .. " releases busy")
					Agio.AH.Buy.ClearPendingBuyQueue("again")
					AssertEq(#doneCalls, 1, reason .. " does not call the callback again")
				end)
				AssertTrue(okC, tostring(errC))
			end
		end)
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Commodity cancel: a quote that already arrived is not called again on cancel; the completion callback runs once", function()
		local prevAH = _G.C_AuctionHouse
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, StartCommoditiesPurchase = function() end }
		Agio.AH.Gate.SetStateForTests(nil, false)
		local readyCalls, doneCalls = 0, {}
		local ok, err = pcall(function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, function(done) if done then readyCalls = readyCalls + 1 end end, function(done, why)
				doneCalls[#doneCalls + 1] = { done = done, why = why }
			end, nil, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(250, 500)
			AssertEq(readyCalls, 1, "the quote was delivered")
			Agio.AH.Buy.CancelPendingCommodity()
			AssertEq(readyCalls, 1, "the quote callback is not called again")
			AssertEq(#doneCalls, 1, "the completion callback runs once")
			AssertEq(doneCalls[1].why, "cancelled", "with the cancelled reason")
		end)
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Offer gone: exactly one toast (offer_gone, through ShowRefusal), no direct toast, one automatic refresh, callbacks with the reason", function()
		local prevAH, prevRefusal, prevNotify, prevGetTime = _G.C_AuctionHouse, Agio.Kit.ShowRefusal, Agio.Kit.Notify, _G.GetTime
		local clock = 500
		_G.GetTime = function() return clock end
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, StartCommoditiesPurchase = function() end }
		local refusals, notified, doneCalls = {}, 0, {}
		Agio.Kit.ShowRefusal = function(key) refusals[#refusals + 1] = key end
		Agio.Kit.Notify = function() notified = notified + 1 end
		local stales = 0
		Agio.Events.On("AH_LIST_STALE", function() stales = stales + 1 end)
		Agio.AH.Buy.ClearListStale("test")
		Agio.AH.Buy.SetRecentAuctionWinForTests(0)
		Agio.AH.Gate.SetStateForTests(nil, false)
		local ok, err = pcall(function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function(done, why)
				doneCalls[#doneCalls + 1] = { done = done, why = why }
			end, nil, "Lino")
			Agio.AH.Buy.OnCommodityPriceUnavailable()
			AssertEq(#refusals, 1, "one toast")
			AssertEq(refusals[1], "offer_gone", "the toast is the offer_gone text")
			AssertEq(notified, 0, "the bridge never calls Kit.Notify with its own text")
			AssertEq(stales, 1, "the list is marked out of date")
			AssertEq(#doneCalls, 1, "the completion callback runs once")
			AssertEq(doneCalls[1].why, "offer_gone", "with the offer_gone reason")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "busy is released")
			Agio.AH.Buy.OnCommodityPriceUnavailable()
			AssertEq(#refusals, 1, "a second event with nothing pending shows nothing")
		end)
		Agio.AH.Buy.ClearListStale("test")
		Agio.Kit.ShowRefusal, Agio.Kit.Notify, _G.GetTime, _G.C_AuctionHouse = prevRefusal, prevNotify, prevGetTime, prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Purchase failed at confirm: the callback gets failed, the list is marked out of date, nothing is sent again", function()
		local Buy, Refusal = Agio.AH.Buy, Agio.Enums.PurchaseRefusal
		local prevAH, prevGetTime = _G.C_AuctionHouse, _G.GetTime
		local clock = 900
		_G.GetTime = function() return clock end
		local sent = 0
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return true end,
			StartCommoditiesPurchase = function() sent = sent + 1 end,
			ConfirmCommoditiesPurchase = function() sent = sent + 1 end,
		}
		local stales = 0
		Agio.Events.On("AH_LIST_STALE", function() stales = stales + 1 end)
		Agio.AH.Buy.ClearListStale("test")
		Agio.AH.Buy.SetRecentAuctionWinForTests(0)
		Agio.AH.Gate.SetStateForTests(nil, false)
		-- One quote, one confirm, and the server's COMMODITY_PURCHASE_FAILED for it.
		local function FailedPurchase()
			local results = {}
			Buy.StartCommodity(2589, 2, 250, function() end, function(done, why)
				results[#results + 1] = { done = done, why = why }
			end, nil, "Lino", false)
			Buy.HandleCommodityPrice(200, 400)
			AssertTrue(Buy.ConfirmCommodity(2589, 2), "the confirm is sent")
			Buy.OnCommodityPurchaseFailed()
			return results
		end
		local ok, err = pcall(function()
			-- A price change marked the list a moment ago; the failure right after it still counts (it is not swallowed).
			Buy.NotifyReloadHint(Refusal.PRICE_CHANGED)
			AssertEq(stales, 1, "the price change marks the list out of date")
			local first = FailedPurchase()
			AssertEq(#first, 1, "the completion runs once")
			AssertEq(first[1].done, false, "the purchase is not done")
			AssertEq(first[1].why, Refusal.FAILED, "with the failed reason (the toast says the list refreshes)")
			AssertEq(Agio.AH.Buy.IsListStale(), true, "the failure keeps the list marked out of date")
			AssertEq(sent, 2, "start and confirm of this purchase only: nothing is sent again")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "busy is released")
			Buy.OnCommodityPurchaseFailed()
			AssertEq(sent, 2, "nothing is sent again")
			clock = clock + 1
			FailedPurchase()
			AssertEq(sent, 4, "each purchase was sent once, by the player's own confirm")
			clock = clock + 5
			FailedPurchase()
			AssertEq(sent, 6, "a later purchase is sent once as well")
		end)
		_G.C_AuctionHouse, _G.GetTime = prevAH, prevGetTime
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Refusal texts: no ahnotice text names the log or the registro, in es and en, and every key has both", function()
		local prevLocale = _G.GetLocale
		local fh = assert(io.open("Agio/UI/Kit.lua", "r"), "cannot open Kit.lua")
		local src = fh:read("*a")
		fh:close()
		local block = src:match('Agio%.Strings%.Register%("ahnotice", {(.-)\n\t}%)')
		AssertTrue(block ~= nil, "the ahnotice namespace is registered in Kit.lua")
		local keys = {}
		for key in block:gmatch("\n\t\t([%w_]+) = {") do
			keys[#keys + 1] = key
		end
		AssertTrue(#keys >= 20, "the namespace lists its keys")
		local ok, err = pcall(function()
			for _, key in ipairs(keys) do
				for _, locale in ipairs({ "esES", "enUS" }) do
					_G.GetLocale = function() return locale end
					local text = Agio.Strings.T("ahnotice", key, "Lino")
					AssertTrue(text ~= key, key .. " has a " .. locale .. " text")
					local lower = " " .. string.lower(text) .. " "
					AssertEq(lower:find("registro", 1, true), nil, key .. " (" .. locale .. ") does not name the registro")
					AssertEq(lower:find("[^%a]log[^%a]"), nil, key .. " (" .. locale .. ") does not name the log")
				end
			end
		end)
		_G.GetLocale = prevLocale
		AssertTrue(ok, tostring(err))
	end)

	Test("Commodity quote: every quote is logged as buy.quote with the list total, the quote and whether it was accepted", function()
		local prevAH, prevGetTime, prevLog = _G.C_AuctionHouse, _G.GetTime, Agio.Log
		local clock = 900
		_G.GetTime = function() return clock end
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, StartCommoditiesPurchase = function() end }
		Agio.AH.Buy.SetRecentAuctionWinForTests(0)
		Agio.AH.Gate.SetStateForTests(nil, false)
		local logs = {}
		Agio.Log = function(level, _, evt, _, data) logs[#logs + 1] = { level = level, evt = evt, data = data } end
		local function Quotes()
			local out = {}
			for _, l in ipairs(logs) do
				if l.evt == "buy.quote" then out[#out + 1] = l end
			end
			return out
		end
		local ok, err = pcall(function()
			-- Accepted: the list said 2 x 250 = 500; the server quotes 400 (200 a unit), within the list price.
			Agio.AH.Buy.StartCommodity(2589, 2, 250, function() end, function() end, nil, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(200, 400)
			local q = Quotes()
			AssertEq(#q, 1, "the accepted quote is logged once")
			AssertEq(q[1].level, "info", "at info level")
			AssertEq(q[1].data.itemID, 2589, "with the item")
			AssertEq(q[1].data.qty, 2, "and the units")
			AssertEq(q[1].data.expectedTotal, 500, "with the list total it was checked against")
			AssertEq(q[1].data.quotedTotal, 400, "and the quoted total")
			AssertEq(q[1].data.quotedUnitPrice, 200, "and the quoted unit price")
			AssertEq(q[1].data.accepted, true, "flagged as accepted")
			Agio.AH.Buy.CancelPendingCommodity()

			-- Rejected: the ceiling is 500 (maxTotalCost) and the server quotes 600, so the purchase is refused.
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function() end, 500, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(300, 600)
			q = Quotes()
			AssertEq(#q, 2, "the rejected quote is logged too")
			AssertEq(q[2].data.expectedTotal, 500, "with the ceiling it was checked against")
			AssertEq(q[2].data.quotedTotal, 600, "and the quoted total")
			AssertEq(q[2].data.quotedUnitPrice, 300, "and the quoted unit price")
			AssertEq(q[2].data.accepted, false, "flagged as rejected")
			local failed = nil
			for _, l in ipairs(logs) do
				if l.evt == "buy.failed" then failed = l end
			end
			AssertTrue(failed ~= nil and failed.level == "warn", "the rejection is still logged as buy.failed at warn")
		end)
		Agio.Log = prevLog
		Agio.AH.Buy.CancelPendingCommodity()
		_G.C_AuctionHouse, _G.GetTime = prevAH, prevGetTime
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Price changed: the quote above the ceiling clears the purchase, calls its callback with price_changed and marks the list", function()
		local prevAH, prevGetTime = _G.C_AuctionHouse, _G.GetTime
		local clock = 900
		_G.GetTime = function() return clock end
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, StartCommoditiesPurchase = function() end }
		Agio.AH.Buy.SetRecentAuctionWinForTests(0)
		Agio.AH.Gate.SetStateForTests(nil, false)
		local stales, doneCalls = 0, {}
		Agio.Events.On("AH_LIST_STALE", function() stales = stales + 1 end)
		Agio.AH.Buy.ClearListStale("test")
		local ok, err = pcall(function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function(done, why)
				doneCalls[#doneCalls + 1] = { done = done, why = why }
			end, nil, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(300, 600)
			AssertEq(#doneCalls, 1, "the callback runs once")
			AssertEq(doneCalls[1].why, "price_changed", "with price_changed")
			AssertEq(stales, 1, "the list is marked out of date")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "nothing is re-quoted: busy is released")
			Agio.AH.Buy.HandleCommodityPrice(300, 600)
			AssertEq(#doneCalls, 1, "a repeated quote does not re-buy")
		end)
		Agio.AH.Buy.ClearListStale("test")
		_G.C_AuctionHouse, _G.GetTime = prevAH, prevGetTime
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Price changed: a quote above the ceiling or for another quantity is rejected, never delivered", function()
		local prevAH, prevGetTime = _G.C_AuctionHouse, _G.GetTime
		local Refusal = Agio.Enums.PurchaseRefusal
		local clock = 900
		_G.GetTime = function() return clock end
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, StartCommoditiesPurchase = function() end }
		Agio.AH.Buy.SetRecentAuctionWinForTests(0)
		Agio.AH.Gate.SetStateForTests(nil, false)
		local delivered, outcomes = {}, {}
		local ok, err = pcall(function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, function(done, unit, total)
				if done then delivered[#delivered + 1] = { unit = unit, total = total } end
			end, function(done, why)
				outcomes[#outcomes + 1] = { done = done, why = why }
			end, nil, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(300, 600, 2)
			AssertEq(#delivered, 0, "the quote above the ceiling is never delivered")
			AssertEq(outcomes[#outcomes].why, Refusal.PRICE_CHANGED, "it is rejected with price_changed")

			-- The same price for fewer units than requested is rejected as quantity_changed: the confirm would fill the rest higher.
			Agio.AH.Buy.StartCommodity(2589, 2, 250, function(done) if done then delivered[#delivered + 1] = {} end end,
				function(done, why) outcomes[#outcomes + 1] = { done = done, why = why } end, nil, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(250, 250, 1)
			AssertEq(#delivered, 0, "the short quote is not delivered")
			AssertEq(outcomes[#outcomes].why, Refusal.QUANTITY_CHANGED, "the quantity mismatch is rejected with quantity_changed")

			-- The same quantity at or below the plan is accepted.
			Agio.AH.Buy.StartCommodity(2589, 2, 250, function(done, unit, total)
				if done then delivered[#delivered + 1] = { unit = unit, total = total } end
			end, function(done, why) outcomes[#outcomes + 1] = { done = done, why = why } end, 500, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(250, 500, 2)
			AssertEq(#delivered, 1, "the quote within the ceiling is delivered")
			AssertEq(delivered[1].total, 500, "with its total")
			Agio.AH.Buy.CancelPendingCommodity()
		end)
		_G.C_AuctionHouse, _G.GetTime = prevAH, prevGetTime
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("AH buy: ADDON_ACTION_FORBIDDEN and ADDON_ACTION_BLOCKED are registered and logged as addon.action.blocked", function()
		local src = ReadSource("Agio_AH/Modules/Services/AuctionBuyService.lua")
		AssertTrue(src:find('RegisterWoWEvent("ADDON_ACTION_FORBIDDEN"', 1, true) ~= nil, "forbidden calls are registered")
		AssertTrue(src:find('RegisterWoWEvent("ADDON_ACTION_BLOCKED"', 1, true) ~= nil, "blocked calls are registered")
		AssertTrue(src:find('"addon.action.blocked"', 1, true) ~= nil, "and logged as a warning")
	end)

	Test("CHAT_MSG_SYSTEM: a won auction message does not cancel a pending commodity purchase", function()
		local prevAH = _G.C_AuctionHouse
		_G.C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, StartCommoditiesPurchase = function() end }
		Agio.AH.Gate.SetStateForTests(nil, false)
		local ok, err = pcall(function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function() end, nil, "Lino")
			AssertEq(Agio.AH.Gate.IsBusy(), true, "the purchase is in flight")
			Agio.AH.Buy.OnSystemMessage(string.format(_G.ERR_AUCTION_WON_S, "[Lino]"))
			AssertEq(Agio.AH.Gate.IsBusy(), true, "the pending purchase is still in flight after the won message")
			AssertEq(Agio.AH.Buy.ClearPendingBuyQueue("test"), true, "the purchase was still pending")
		end)
		_G.C_AuctionHouse = prevAH
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Purchase completed with no addon purchase pending: buy.item.idle (debug) only, nothing recorded, busy unchanged", function()
		local prevRecord = Agio.Accounting and Agio.Accounting.RecordBuy
		local recorded = 0
		if Agio.Accounting then Agio.Accounting.RecordBuy = function() recorded = recorded + 1 end end
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			Agio.AH.Buy.OnItemPurchaseCompleted(42)
			local idle = LastEvent(events, "buy.item.idle")
			AssertTrue(idle ~= nil, "the idle completion is logged")
			AssertEq(idle.level, "debug", "at debug level")
			AssertEq(idle.data.auctionID, 42, "with the auction id")
			AssertEq(Agio.AH.Gate.IsBusy(), false, "busy is not changed")
			AssertEq(recorded, 0, "nothing is recorded in accounting")
			Agio.AH.Buy.OnItemPurchaseCompleted("secret-value")
			AssertEq(LastEvent(events, "buy.item.idle").data.auctionID, nil, "a non-number id is logged as nil")
		end)
		if Agio.Accounting then Agio.Accounting.RecordBuy = prevRecord end
		AssertTrue(ok, tostring(err))
	end)

	Test("Commodity confirm while throttled: the client queues it, so it is sent once and nothing is refused", function()
		local prevAH = _G.C_AuctionHouse
		local ready = { value = true }
		local confirmed = 0
		_G.C_AuctionHouse = {
			IsThrottledMessageSystemReady = function() return ready.value end,
			StartCommoditiesPurchase = function() end,
			ConfirmCommoditiesPurchase = function() confirmed = confirmed + 1 end,
		}
		Agio.AH.Gate.SetStateForTests(nil, false)
		local events = {}
		local ok, err = CaptureLog(events, function()
			Agio.AH.Buy.StartCommodity(2589, 2, 250, nil, function() end, nil, "Lino")
			Agio.AH.Buy.HandleCommodityPrice(250, 500)
			ready.value = false
			local sent, reason = Agio.AH.Buy.ConfirmCommodity(2589, 2)
			AssertEq(sent, true, "the confirm is sent while throttled: the client queues it")
			AssertEq(reason, nil, "with no refusal")
			AssertEq(confirmed, 1, "ConfirmCommoditiesPurchase is called once")
			AssertEq(LastEvent(events, "request.refused"), nil, "nothing is refused")
		end)
		_G.C_AuctionHouse = prevAH
		Agio.AH.Buy.ClearPendingBuyQueue("test")
		Agio.AH.Gate.SetStateForTests(nil, false)
		AssertTrue(ok, tostring(err))
	end)

	Test("Quick: a typed number over the units on sale buys what exists and says so; the row's own quantity is never used", function()
		local short = { { id = 1, isCommodity = true, qty = 2, price = 100 }, { id = 2, isCommodity = true, qty = 5, price = 120 } }
		local clicked = { id = 2, isCommodity = true, qty = 9, price = 120 }
		local none, emptyReason = PlanRow({ maxStack = 20 }, clicked, short, "", true)
		AssertEq(none, nil, "an empty field plans nothing: the row's own N of 9 is not bought")
		AssertEq(emptyReason, "qty_required", "it asks for a quantity")
		local partial = PlanRow({ maxStack = 20 }, clicked, short, "9", true)
		AssertEq(partial.units, 7, "the list holds 7 units: those are bought")
		AssertEq(partial.partial, true, "the plan is partial")
		AssertEq(partial.wanted, 9, "and it knows the N that was asked")
		AssertEq(partial.cost, 2 * 100 + 5 * 120, "the spend is the cheapest rows' price")
	end)

	Test("Quick: a typed number with no units on sale plans nothing (unavailable), in the same way as Ask Mode", function()
		local clicked = { id = 2, isCommodity = true, qty = 5, price = 120 }
		local none, reason = PlanRow({ maxStack = 20 }, clicked, {}, "9", true)
		AssertEq(none, nil, "nothing is planned")
		AssertEq(reason, "unavailable", "the no-units reason the view maps to no_offers")
	end)

	Test("Ask Mode: a typed number's plan reports the typed N for the partial text, and an empty box never plans", function()
		local rows = { { id = 1, isCommodity = true, qty = 2, price = 100 } }
		local plan = PlanRow({ maxStack = 20 }, rows[1], rows, "9", false)
		AssertEq(plan.units, 2, "only the 2 on sale are bought")
		AssertEq(plan.wanted, 9, "the requested N is kept for the toast")
		AssertEq(PlanRow({ maxStack = 20 }, rows[1], rows, "", false), nil, "Ask Mode never plans an empty box")
	end)

	Test("toast_partial: the final es and en texts take (obtained, requested)", function()
		local prevLocale = _G.GetLocale
		_G.GetLocale = function() return "esES" end
		AssertEq(BV.Text("toast_partial", 5, 11), "Solo hay 5 de 11 unidades en venta.", "es text")
		_G.GetLocale = function() return "enUS" end
		AssertEq(BV.Text("toast_partial", 5, 11), "Only 5 of 11 units are on sale.", "en text")
		_G.GetLocale = prevLocale
		AssertEq(BV.TEXT.toast_partial.es, "Solo hay %d de %d unidades en venta.", "the es key")
		AssertEq(BV.TEXT.toast_partial.en, "Only %d of %d units are on sale.", "the en key")
	end)

	Test("Item auction: it is one whole stack, never split by a number and not shown with a Cantidad box", function()
		local stackRow = { id = 9, isCommodity = false, qty = 20, price = 50000 }
		AssertEq(BV.ShowQuantity({ maxStack = 20, isCommodity = false }), false, "an item auction has no Cantidad box")
		AssertEq(BV.PlanCheapestPurchase({ stackRow }, 5), nil, "a number below the stack cannot split it")
		local whole, reason = BV.PlanCheapestPurchase({ stackRow }, 20)
		AssertEq(reason, "ok", "the whole stack is bought")
		AssertEq(whole.units, 20, "the maximum is the whole stack")
		AssertEq(whole.partial, false, "not partial")
	end)

	Test("Buy tab: Ask Mode's three quantity refusals are modals, every other quantity refusal is a toast, no units refreshes nothing by itself", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(view:find("local ASK_QTY_MODALS = { qty_required = true, qty_zero = true, no_offers = true }", 1, true) ~= nil,
			"exactly the three Ask Mode quantity modals")
		AssertTrue(view:find("if quick ~= true and ASK_QTY_MODALS[key] then", 1, true) ~= nil, "the modal is Ask Mode only")
		AssertTrue(view:find("Agio.Kit.ShowRefusalModal(key)", 1, true) ~= nil, "the modal uses the modal helper")
		AssertTrue(view:find("ShowQuantityRefusal(refusalKey, quick)", 1, true) ~= nil, "the row plan passes the mode (Quick shows a toast)")
		AssertTrue(view:find('ShowQuantityRefusal("qty_not_aligned", quick)', 1, true) ~= nil, "qty_not_aligned is a toast in both modes")
		AssertEq(view:find("ReloadNoUnits", 1, true), nil, "no units reloads nothing by itself")
		AssertEq(view:find("AH_AUTO_REFRESH", 1, true), nil, "no automatic refresh in the Buy tab")
		AssertTrue(view:find('AhToast(BV.Text("toast_partial", plan.units, plan.wanted), "warn")', 1, true) ~= nil,
			"the partial toast has no mode check and warns about available units")
		AssertEq(view:find("qtyByItem", 1, true), nil, "no write-only per-item quantity state")
	end)

	-- ---------------------------------------------------------------------------
	-- Favorites: the fixed Favorites buy list (owner decision D17) and the Buy tab's stars
	-- ---------------------------------------------------------------------------
	-- Each test undoes what it changed, also when an assertion fails, so the tests after it start from the same state.
	local undoStack = {}
	local function OnUndo(fn)
		undoStack[#undoStack + 1] = fn
	end
	local function Undoable(fn)
		return function()
			local mark = #undoStack
			-- The Buy view renders its list after the build too (scope changes, live answers): the fake client stays on.
			local prevCreateFrame = _G.CreateFrame
			_G.CreateFrame = function(kind) return NewWidget(kind) end
			local ok, err = pcall(fn)
			_G.CreateFrame = prevCreateFrame
			for i = #undoStack, mark + 1, -1 do
				local undo = undoStack[i]
				undoStack[i] = nil
				undo()
			end
			if not ok then
				error(err, 0)
			end
		end
	end

	-- Runs fn with a fake connected character (the names are test names; the addon reads them through Agio.Characters).
	-- Returns the character key the addon uses for it.
	local function WithCharacter(name, fn)
		local prevName, prevRealm = _G.UnitName, _G.GetRealmName
		OnUndo(function()
			_G.UnitName, _G.GetRealmName = prevName, prevRealm
		end)
		_G.UnitName = function() return name end
		_G.GetRealmName = function() return "Scope Test Realm" end
		local key = Agio.Characters.AccountingKey()
		if fn then
			fn(key)
		end
		return key
	end

	-- Empties the buy lists for the test and restores the store afterwards.
	local function SaveFavoritesState()
		local prev = Agio.db.shoppingLists
		Agio.db.shoppingLists = {}
		OnUndo(function()
			Agio.db.shoppingLists = prev
		end)
	end

	-- Builds the Buy view. Returns its root, the handlers of its live events (the WoW events and config changes)
	-- and the frames its first render made, so a test can reach the list rows.
	local function BuildFavoritesView()
		local handlers = {}
		local prevRegister, prevOn = Agio.Events.RegisterWoWEvent, Agio.Events.On
		Agio.Events.RegisterWoWEvent = function(name, fn) handlers[name] = fn end
		Agio.Events.On = function(name, fn)
			handlers[name] = fn
			return prevOn(name, fn)
		end
		local ok, root, buttons, edits = pcall(BuildView, function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		Agio.Events.RegisterWoWEvent, Agio.Events.On = prevRegister, prevOn
		AssertTrue(ok, "the Buy view builds: " .. tostring(root))
		local made = {}
		local prevCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			made[#made + 1] = w
			return w
		end
		root:Refresh()
		_G.CreateFrame = prevCreateFrame
		return root, handlers, made, buttons, edits
	end

	-- The list row of an item among the frames a render made. The row's star button is row._favBtn.
	local function FavoriteRow(made, id)
		for _, w in ipairs(made) do
			if w._favBtn and w._item and w._item.id == id then
				return w
			end
		end
		return nil
	end

	-- Stubs the client calls the Buy view makes while it is open; the live answer is set by each test.
	local function StubLiveFavorites()
		local prev = {
			avail = Agio.AH.Api.IsAvailable, browse = Agio.AH.Query.GetBrowseItems,
			query = Agio.AH.Query.Browse, ready = Agio.AH.Gate.IsReadyToSend,
		}
		Agio.AH.Api.IsAvailable = function() return true end
		Agio.AH.Gate.IsReadyToSend = function() return true end
		Agio.AH.Query.Browse = function() return true end
		Agio.AH.Query.GetBrowseItems = function() return {} end
		OnUndo(function()
			Agio.AH.Api.IsAvailable, Agio.AH.Query.GetBrowseItems = prev.avail, prev.browse
			Agio.AH.Query.Browse, Agio.AH.Gate.IsReadyToSend = prev.query, prev.ready
		end)
	end

	-- The item ids of the rows the list shows, sorted and joined with commas.
	local function RowIds(root)
		local ids = {}
		local rows = root:GetBrowseItems() or {}
		for i = 1, #rows do ids[#ids + 1] = tostring(rows[i].id) end
		table.sort(ids)
		return table.concat(ids, ",")
	end

	local function LiveEntry(id, minPrice, level)
		return {
			id = id, key = "i:" .. tostring(id), name = "Live " .. tostring(id), minPrice = minPrice,
			itemKey = { itemID = id, itemLevel = level or 0, itemSuffix = 0, battlePetSpeciesID = 0 },
			totalQuantity = 1, offers = {}, units = 1, isCommodity = true,
		}
	end

	-- Fakes stepped browse answers (GetBrowseItems and Begin/Step/End) and queues zero-second C_Timer.After callbacks.
	-- BuyView captures StepBrowseAnswer and EndBrowseAnswer when the query is sent, so callers install this before OnEnterPressed.
	local function WithBrowseAnswer(fn)
		local Q = Agio.AH.Query
		local current = {}
		local prevGet, prevBegin, prevStep, prevEnd = Q.GetBrowseItems, Q.BeginBrowseAnswer, Q.StepBrowseAnswer, Q.EndBrowseAnswer
		local prevTimer = _G.C_Timer
		local queued = {}
		_G.C_Timer = {
			After = function(sec, cb)
				if sec == 0 then
					queued[#queued + 1] = cb
				end
			end,
		}
		Q.GetBrowseItems = function() return current end
		Q.BeginBrowseAnswer = function() return { raw = {}, items = current, full = true } end
		Q.StepBrowseAnswer = function() return true end
		Q.EndBrowseAnswer = function(s) return s.items end
		local function Answer(handler, entries)
			current = entries
			handler()
			local runs = 0
			while #queued > 0 and runs < 400 do
				local cb = table.remove(queued, 1)
				cb()
				runs = runs + 1
			end
		end
		local ok, err = pcall(fn, Answer)
		Q.GetBrowseItems, Q.BeginBrowseAnswer, Q.StepBrowseAnswer, Q.EndBrowseAnswer = prevGet, prevBegin, prevStep, prevEnd
		_G.C_Timer = prevTimer
		if not ok then error(err, 0) end
	end

	Test("Favorites fixed list: one account list with the star in a fixed list; no scope keys are read or written", Undoable(function()
		SaveFavoritesState()
		local ShoppingLists = Agio.MODULES.ShoppingLists
		local BuyLists = Agio.MODULES.BuyLists
		local fav = BuyLists.FavoriteList()
		AssertEq(fav.id, "favorites", "the fixed Favorites list exists")
		AssertEq(ShoppingLists.SetFavorite(2589, true), true, "the star adds an item")
		AssertTrue(BuyLists.HasItem(fav, 2589), "the item sits in the Favorites root")
		AssertEq(ShoppingLists.IsFavorite(2589), true, "IsFavorite reads the fixed list")
		local group = BuyLists.CreateGroup(fav, "Mallas")
		BuyLists.MoveItem(fav, group, 2589)
		AssertEq(ShoppingLists.IsFavorite(2589), true, "an item in a group of Favorites is a favorite")
		AssertEq(ShoppingLists.SetFavorite(2589, false), false, "the star removes it from the group")
		AssertEq(#group.items, 0, "the group is empty now")
		AssertEq(Agio.db.favorites, nil, "no legacy account favorites table is read")
		AssertEq(Agio.db.favoritesByChar, nil, "no legacy per-character favorites table is read")
	end))

	Test("Favorites: another connected character reads the same fixed account list", Undoable(function()
		SaveFavoritesState()
		local ShoppingLists = Agio.MODULES.ShoppingLists
		WithCharacter("Alpha", function()
			ShoppingLists.SetFavorite(2590, true)
		end)
		WithCharacter("Bravo", function()
			AssertEq(ShoppingLists.IsFavorite(2590), true, "another character reads the same list")
		end)
		WithCharacter("Alpha", function()
			AssertEq(ShoppingLists.IsFavorite(2590), true, "the first reads it too")
		end)
	end))

	-- Counts the calls the view makes to the client's request functions (the Agio.AH.Api and Agio.AH.Query functions whose
	-- name starts with a request verb) while fn runs. The wrappers are removed afterwards.
	-- Lua patterns have no alternation: each request verb is its own anchored pattern.
	local REQUEST_VERBS = { "^Send", "^Request", "^Search", "^Browse", "^Set", "^Place", "^Start", "^Confirm", "^Cancel", "^Post", "^Buy", "^Bid", "^Query" }
	local function IsRequestName(name)
		for i = 1, #REQUEST_VERBS do
			if name:match(REQUEST_VERBS[i]) then
				return true
			end
		end
		return false
	end
	local function CountClientRequests(fn)
		local calls, saved = 0, {}
		for _, tbl in ipairs({ Agio.AH.Api, Agio.AH.Query }) do
			for name, value in pairs(tbl) do
				if type(value) == "function" and IsRequestName(name) then
					saved[#saved + 1] = { tbl = tbl, name = name, fn = value }
					tbl[name] = function(...)
						calls = calls + 1
						return value(...)
					end
				end
			end
		end
		local ok, err = pcall(fn)
		for i = 1, #saved do
			saved[i].tbl[saved[i].name] = saved[i].fn
		end
		if not ok then error(err, 0) end
		return calls
	end

	-- Runs fn and returns the frames it created (a render of the list creates its rows and their star buttons).
	local function Capture(fn)
		local made = {}
		local prevCreateFrame = _G.CreateFrame
		_G.CreateFrame = function(kind)
			local w = NewWidget(kind)
			made[#made + 1] = w
			return w
		end
		local ok, err = pcall(fn)
		_G.CreateFrame = prevCreateFrame
		if not ok then error(err, 0) end
		return made
	end

	-- The mode button of the Buy view with its label in Spanish or English.
	local function ModeButton(buttons, esLabel, enLabel)
		for i = 1, #buttons do
			if buttons[i]._testLabel == esLabel or buttons[i]._testLabel == enLabel then
				return buttons[i]
			end
		end
		error("mode button not found: " .. tostring(enLabel))
	end

	-- Replaces the core ranking of Top sellers for fn: one row per id, in the order given.
	local function WithTopSellers(ids, fn)
		local PE = Agio.PriceEngine
		local prev, prevHas = PE.GetTopSellers, PE.HasSalesData
		PE.GetTopSellers = function()
			local out = {}
			for i = 1, #ids do
				out[i] = { key = "i:" .. tostring(ids[i]), reference = 1000 * i, typical = 900 * i, salesPerDay = 10 - i }
			end
			return out
		end
		-- The tab is offered only with sales data: the ranking given here has some.
		PE.HasSalesData = function() return #ids > 0 end
		local ok, err = pcall(fn)
		PE.GetTopSellers, PE.HasSalesData = prev, prevHas
		if not ok then error(err, 0) end
	end

	Test("Favorites: a list star never calls the client, and AH_LISTS_CHANGED refreshes the star", Undoable(function()
		SaveFavoritesState()
		StubLiveFavorites()
		local root, handlers, _, buttons, edits = BuildFavoritesView()
		for i = 1, #buttons do
			local label = buttons[i]._testLabel
			if label == "Categorías" or label == "Categories" then
				buttons[i]:GetScript("OnClick")()
				break
			end
		end
		WithBrowseAnswer(function(Answer)
			local search = edits[1]
			search:SetText("abc")
			search:GetScript("OnEnterPressed")(search)
			local made = Capture(function()
				Answer(handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, { LiveEntry(2589, 100) })
			end)
			local row = FavoriteRow(made, 2589)
			AssertTrue(row, "the category row shows its star")
			local calls = CountClientRequests(function()
				row._favBtn:GetScript("OnClick")()
			end)
			AssertEq(calls, 0, "the star made no request to the client")
			AssertEq(Lists.IsFavorite(2589), true, "the star added the item to the Favorites list")
			AssertEq(RowIds(root), "2589", "the star keeps the category rows")
			AssertTrue(handlers.AH_LISTS_CHANGED ~= nil, "the Buy view listens for buy list changes")
			handlers.AH_LISTS_CHANGED()
			AssertEq(RowIds(root), "2589", "a list change keeps the rows")
			local row2 = FavoriteRow(made, 2589) or row
			AssertTrue(row2, "the row is still there")
		end)
	end))
	Test("Top sellers: the rows are the ranking; a browse-results event or a star click never replaces them", Undoable(function()
		SaveFavoritesState()
		StubLiveFavorites()
		WithCharacter("Alpha", function()
			WithTopSellers({ 2589, 2590 }, function()
				local root, handlers, _, buttons = BuildFavoritesView()
				local made = Capture(function()
					ModeButton(buttons, "Más vendidos", "Top sellers"):GetScript("OnClick")()
					root:Refresh()
				end)
				AssertEq(RowIds(root), "2589,2590", "the rows are the ranking")
				Agio.AH.Query.GetBrowseItems = function()
					return { LiveEntry(4001, 5), LiveEntry(4002, 6) }
				end
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
				AssertEq(RowIds(root), "2589,2590", "the client's browse results never replace the ranking")
				local row = FavoriteRow(made, 2590)
				AssertTrue(row, "the ranking row shows its star")
				local calls = CountClientRequests(function()
					row._favBtn:GetScript("OnClick")()
				end)
				AssertEq(calls, 0, "the star made no request to the client")
				AssertEq(Lists.IsFavorite(2590), true, "the star wrote the Agio store")
				AssertEq(RowIds(root), "2589,2590", "the star keeps the ranking")
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
				AssertEq(RowIds(root), "2589,2590", "a later browse event keeps the ranking too")
			end)
		end)
	end))

	Test("Categories: only the answer to this view's own query fills the list; later browse events and stars leave the rows", Undoable(function()
		SaveFavoritesState()
		StubLiveFavorites()
		local sent = {}
		Agio.AH.Query.Browse = function(q)
			sent[#sent + 1] = q
			return true
		end
		WithCharacter("Alpha", function()
			WithBrowseAnswer(function(Answer)
				local root, handlers, _, buttons, edits = BuildFavoritesView()
				ModeButton(buttons, "Categorías", "Categories"):GetScript("OnClick")()
				AssertEq(RowIds(root), "", "Categories starts with no rows")
				local search = edits[1]
				search:SetText("abc")
				search:GetScript("OnEnterPressed")(search)
				AssertEq(#sent, 1, "the text search sends one browse query")
				local made = Capture(function()
					Answer(handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, { LiveEntry(2589, 100) })
				end)
				AssertEq(RowIds(root), "2589", "the answer to the query fills the list")
				Answer(handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, { LiveEntry(4001, 5) })
				AssertEq(RowIds(root), "2589", "a later browse event, not asked by this view, leaves the rows")
				local row = FavoriteRow(made, 2589)
				AssertTrue(row, "the category row shows its star")
				local calls = CountClientRequests(function()
					row._favBtn:GetScript("OnClick")()
				end)
				AssertEq(calls, 0, "the star made no request to the client")
				AssertEq(RowIds(root), "2589", "a star click keeps the rows")
				handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
				AssertEq(RowIds(root), "2589", "still unchanged after the star")
			end)
		end)
	end))

	Test("Categories: a live answer lists the items of the category", Undoable(function()
		SaveFavoritesState()
		StubLiveFavorites()
		WithCharacter("Alpha", function()
			WithBrowseAnswer(function(Answer)
				local root, handlers, _, buttons, edits = BuildFavoritesView()
				ModeButton(buttons, "Categorías", "Categories"):GetScript("OnClick")()
				local search = edits[1]
				search:SetText("abc")
				search:GetScript("OnEnterPressed")(search)
				Answer(handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, { LiveEntry(2590, 100, 0), LiveEntry(2591, 90, 35) })
				AssertEq(RowIds(root), "2590,2591", "the category answer lists its items")
			end)
		end)
	end))

	Test("D16 buyListTab: the last chosen tab is saved and restored; an unknown value reads as cats; ratios survive", Undoable(function()
		-- The tab is offered only with sales data: this test has some.
		local PEsales = Agio.PriceEngine
		local realHasSales = PEsales.HasSalesData
		PEsales.HasSalesData = function() return true end
		OnUndo(function() PEsales.HasSalesData = realHasSales end)
		local prevLayout = Agio.db.windowLayout and Agio.db.windowLayout.ah
		local saved = {}
		if type(prevLayout) == "table" then
			for k, v in pairs(prevLayout) do saved[k] = v end
		end
		OnUndo(function()
			if type(Agio.db.windowLayout) == "table" then Agio.db.windowLayout.ah = prevLayout end
		end)
		StubLiveFavorites()
		Agio.db.windowLayout = Agio.db.windowLayout or {}
		Agio.db.windowLayout.ah = { buyListTab = "bogus", col1Ratio = 0.3, col3Ratio = 0.4 }
		local ok, err = pcall(function()
			local _, _, _, buttons = BuildFavoritesView()
			AssertEq(ModeButton(buttons, "Categorías", "Categories")._active, true, "an unknown saved value reads as cats")
			ModeButton(buttons, "Más vendidos", "Top sellers"):GetScript("OnClick")()
			local layout = Agio.Config.GetLayout("ah")
			AssertEq(layout.buyListTab, "top", "choosing Top sellers saves top")
			AssertEq(layout.col1Ratio, 0.3, "the column ratio is kept")
			AssertEq(layout.col3Ratio, 0.4, "the side ratio is kept")
			local _, _, _, buttons2 = BuildFavoritesView()
			AssertEq(ModeButton(buttons2, "Más vendidos", "Top sellers")._active, true, "a new view restores Top sellers")
			ModeButton(buttons2, "Categorías", "Categories"):GetScript("OnClick")()
			AssertEq(Agio.Config.GetLayout("ah").buyListTab, "cats", "choosing Categorías saves cats")
			Agio.db.windowLayout.ah.buyListTab = "other"
			local _, _, _, buttons3 = BuildFavoritesView()
			AssertEq(ModeButton(buttons3, "Categorías", "Categories")._active, true, "any other saved value reads as cats")
		end)
		AssertTrue(ok, tostring(err))
	end))

	Test("Favorites: a star toggles the fixed list and the two clicks toast added and removed", Undoable(function()
		SaveFavoritesState()
		StubLiveFavorites()
		local toasts = {}
		local prevNotify = Agio.Kit.Notify
		Agio.Kit.Notify = function(text, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
		OnUndo(function() Agio.Kit.Notify = prevNotify end)
		local root, handlers, _, buttons, edits = BuildFavoritesView()
		ModeButton(buttons, "Categorías", "Categories"):GetScript("OnClick")()
		WithBrowseAnswer(function(Answer)
			local search = edits[1]
			search:SetText("abc")
			search:GetScript("OnEnterPressed")(search)
			local made = Capture(function()
				Answer(handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, { LiveEntry(2589, 100) })
			end)
			local row = FavoriteRow(made, 2589)
			AssertTrue(row, "the category row shows its star")
			local calls = CountClientRequests(function()
				row._favBtn:GetScript("OnClick")()
			end)
			AssertEq(calls, 0, "the star made no request to the client")
			AssertEq(Lists.IsFavorite(2589), true, "the star added the item to Favorites")
			AssertTrue(toasts[#toasts] and toasts[#toasts].text == Agio.Strings.T("ah", "favorite_added", "Live 2589"), "added toast")
			AssertEq(RowIds(root), "2589", "the star keeps the category rows")
			-- The second click on the refreshed row removes it from Favorites and toasts.
			local made2 = Capture(function() root:Refresh() end)
			local row2 = FavoriteRow(made2, 2589) or row
			row2._favBtn:GetScript("OnClick")()
			AssertEq(Lists.IsFavorite(2589), false, "the second click removes it")
			AssertTrue(toasts[#toasts] and toasts[#toasts].text == Agio.Strings.T("ah", "favorite_removed", "Live 2589"), "removed toast")
		end)
	end))
	Test("Favorites: a list star never calls the client, and the star and the Favoritos list read the fixed list", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		local api = ReadSource("Agio/Adapters/AH/AuctionApi.lua")
		local query = ReadSource("Agio/Adapters/AH/AuctionQueryService.lua")
		AssertEq(view:find("CheckItemFavorite", 1, true), nil, "the client's favorite does not turn a star on")
		AssertEq(view:find("Agio.db.favorites", 1, true), nil, "the Buy view reads the lists through ShoppingLists only")
		AssertTrue(view:find("local function IsFavoriteEntry(it)\r\n\t\treturn IsLocalFavorite(it)", 1, true) ~= nil
			or view:find("local function IsFavoriteEntry(it)\n\t\treturn IsLocalFavorite(it)", 1, true) ~= nil,
			"the star is the active list")
		-- The client's own favorites are never read or written, in any of the three files.
		for _, src in ipairs({ view, api, query }) do
			AssertEq(src:find("SetFavoriteItem", 1, true), nil, "the client's favorites are never written")
			AssertEq(src:find("SearchForFavorites", 1, true), nil, "the client's favorites query is never sent")
		end
		AssertEq(view:find("Agio.AH.Query.SetFavorite", 1, true), nil, "the star never calls a client favorite query")
		AssertEq(api:find("SetFavorite", 1, true), nil, "the API has no client favorite call")
		AssertEq(query:find("SetFavorite", 1, true), nil, "the query has no client favorite call")
		AssertEq(query:find("SearchFavoriteKeys", 1, true), nil, "no Favoritos batch query: the batch is the price refresh's")
		AssertTrue(api:find("SearchForItemKeys", 1, true) ~= nil, "the API's item-key search carries the price refresh batches")
		AssertEq(view:find("AUCTION_HOUSE_FAVORITES_UPDATED", 1, true), nil, "the Buy view does not follow the client's favorites")
		AssertTrue(ReadSource("Agio_AH/UI/FavoriteRibbon.lua"):find("Lists.SetFavorite(id, nextFavorite)", 1, true) ~= nil,
			"the star writes the active list")
		local home = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertTrue(home:find("Model.FavoriteList", 1, true) ~= nil, "the login prewarm reads the Favorites buy list items")
		AssertEq(home:find("Agio.db.favorites", 1, true), nil, "the login prewarm reads no legacy favorites store")
	end)

	Test("Buy listings: an empty cell stays empty, never a dash, and every listing price is the compact form", function()
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertEq(view:find('"-"', 1, true), nil, "the Buy listings never show a dash")
		AssertEq(view:find("Agio.Money.Format(", 1, true), nil, "the Buy listings use FormatCompact, never the full amount")
		AssertTrue(view:find('FormatCell(key, ctx, "")', 1, true) ~= nil, "the Buy grid leaves an empty cell empty")
		local columns = ReadSource("Agio_AH/Modules/OfferColumns.lua")
		AssertEq(columns:find("Money.Format(", 1, true), nil, "the offer columns price with FormatCompact")
		local none = {}
		AssertEq(Agio.MODULES.OfferColumns.FormatCell("owners", none, ""), "", "no owners: an empty cell")
		AssertEq(Agio.MODULES.OfferColumns.FormatCell("roiPct", none, ""), "", "no return: an empty cell")
	end)

	-- ---------------------------------------------------------------------------
	-- Comprar: "Actualizar ofertas" above the offers (prototype ah.js; the title bar has no R button)
	-- ---------------------------------------------------------------------------
	Test("Comprar: Actualizar ofertas sits above the offers with its R key hint, tooltip and refresh click", Undoable(function()
		local prevRefresh = Agio.AH.Refresh.RequestRefresh
		local prevTip = _G.GameTooltip
		local requested, tipText, tipShown = nil, nil, false
		Agio.AH.Refresh.RequestRefresh = function(source)
			requested = source
			return true
		end
		_G.GameTooltip = {
			SetOwner = function() end,
			SetText = function(_, text) tipText = text end,
			Show = function() tipShown = true end,
			Hide = function() tipShown = false end,
		}
		OnUndo(function()
			Agio.AH.Refresh.RequestRefresh = prevRefresh
			_G.GameTooltip = prevTip
		end)
		local root = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		local btn = root:OffersRefreshButtonForTests()
		AssertTrue(btn ~= nil, "the offers refresh button exists")
		AssertEq(btn._label:GetText(), Agio.Strings.T("ah", "offers_refresh"), "the label is Actualizar ofertas")
		AssertEq(btn._keyText:GetText(), "R", "the key hint is R")
		AssertTrue(btn._icon ~= nil, "the button carries the refresh icon")
		AssertTrue(btn:IsShown(), "shown in the normal mode")
		btn:GetScript("OnEnter")()
		AssertEq(tipShown, true, "hover shows the tooltip")
		AssertEq(tipText, Agio.Strings.T("ah", "offers_refresh_tip"), "the tooltip names the R key")
		AssertTrue(tostring(tipText):find("R", 1, true) ~= nil, "the tooltip mentions R")
		btn:GetScript("OnLeave")()
		AssertEq(tipShown, false, "leaving hides the tooltip")
		btn:GetScript("OnClick")()
		AssertEq(requested, Agio.Enums.RefreshSource.BUTTON, "a click refreshes the offers as the button source")
	end))

	Test("Comprar: Actualizar ofertas hides in browse mode and blinks red while the offers are stale", Undoable(function()
		local prevBlink, prevStop = Agio.Motion.Blink, Agio.Motion.StopBlink
		local prevAvail = Agio.AH.Api.IsAvailable
		local blinks, stops, blinkFrame, blinkColor = 0, 0, nil, nil
		Agio.Motion.Blink = function(frame, color)
			blinks = blinks + 1
			blinkFrame, blinkColor = frame, color
		end
		Agio.Motion.StopBlink = function()
			stops = stops + 1
		end
		OnUndo(function()
			Agio.Motion.Blink, Agio.Motion.StopBlink = prevBlink, prevStop
			Agio.AH.Api.IsAvailable = prevAvail
		end)
		Agio.AH.Api.IsAvailable = function() return false end
		local root = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		local btn = root:OffersRefreshButtonForTests()
		AssertEq(root:IsOffersStale(), false, "the offers start current")
		root:SetOffersStale(true)
		AssertEq(root:IsOffersStale(), true, "the offers are marked stale")
		AssertEq(blinks, 1, "the button blinks once")
		AssertEq(blinkFrame, btn, "the offers refresh button blinks")
		AssertEq(blinkColor[1], select(1, Agio.Theme.Get("bad")), "with the theme red")
		root:SetOffersStale(true)
		AssertEq(blinks, 1, "a repeated mark does not restart the blink")
		root:SetOffersStale(false)
		AssertEq(root:IsOffersStale(), false, "the offers are current again")
		AssertEq(stops, 1, "the blink stops")
		root:ApplyBrowseMode(true)
		AssertEq(btn:IsShown(), false, "hidden in browse mode (Ver subasta)")
		root:ApplyBrowseMode(false)
		AssertEq(btn:IsShown(), true, "shown again in the normal mode")
	end))

	Test("Comprar: the AH title bar has no R button and the stale blink lives on the offers refresh", function()
		local frame = ReadSource("Agio_AH/UI/AHFrame.lua")
		AssertEq(frame:find("ah_btn_refresh", 1, true), nil, "the R title string is gone")
		AssertEq(frame:find("refreshBtn", 1, true), nil, "no title-bar refresh button is created")
		AssertEq(frame:find("RequestRefresh(RefreshSource.BUTTON)", 1, true), nil, "the button refresh moved to the offers button")
		AssertTrue(frame:find("buyView:SetOffersStale(true)", 1, true) ~= nil, "AH_LIST_STALE marks the offers stale")
		AssertTrue(frame:find("buyView:SetOffersStale(false)", 1, true) ~= nil, "AH_LIST_FRESH clears the stale mark")
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(view:find("RequestRefresh(Agio.Enums.RefreshSource.BUTTON)", 1, true) ~= nil,
			"the offers button asks through RequestRefresh")
		AssertTrue(view:find('offers_refresh = { es = "Actualizar ofertas", en = "Refresh offers" }', 1, true) ~= nil,
			"both label texts exist")
		AssertTrue(view:find("offers_refresh_tip = {", 1, true) ~= nil, "the tooltip key exists")
	end)

	Test("Buy left column: the mode switch is one full-row segmented control, and the item list has one order menu", function()
		local function ReadSource(path)
			local fh = assert(io.open(path, "r"), "cannot open " .. path)
			local text = fh:read("*a")
			fh:close()
			return text
		end
		local nav = ReadSource("Agio_AH/UI/BuyNavPanel.lua")
		local kit = ReadSource("Agio/UI/Kit.lua")
		local view = assert(loadfile("../tests/buy_view_source.lua"))()
		local quick = ReadSource("Agio_AH/UI/QuickBuyList.lua")
		AssertTrue(nav:find("Agio.Kit.CreateSegmented(N.left, {", 1, true) ~= nil, "the mode switch is the kit's segmented control")
		AssertTrue(nav:find("fill = true,", 1, true) ~= nil, "it spans the full row with equal buttons")
		AssertTrue(nav:find("MODE_SWITCH_H = 28", 1, true) ~= nil, "the switch is 28 px high, its border included")
		AssertEq(nav:find("btnMode", 1, true), nil, "no chip buttons remain")
		AssertTrue(kit:find("function control:SetOptionShown(key, shown)", 1, true) ~= nil, "an option can be hidden")
		AssertTrue(view:find("N.modeSeg:IsOptionShown(\"categories\")", 1, true) ~= nil, "the categories tab state reads the switch")
		AssertEq(nav:find("ItemSortToggles", 1, true), nil, "the Buy header has no column sort toggles")
		AssertEq(view:find("ldir", 1, true), nil, "no sort direction remains in the Buy view")
		local buyView = assert(loadfile("../tests/buy_view_source.lua"))()
		AssertTrue(buyView:find("local itemOrder = ValidOrderKey(initLayout.itemOrder)", 1, true) ~= nil,
			"the Buy list order is restored from the Auction House layout")
		AssertTrue(buyView:find('Agio.Config.SaveLayout("ah", { itemOrder = itemOrder, itemOrderDir = itemOrderDir })', 1, true) ~= nil,
			"the chosen Buy list order is saved in the Auction House layout")
		local reset = buyView:match("function root:ResetItemSort%(%)(.-)\n\tend")
		AssertTrue(reset ~= nil, "ResetItemSort is read")
		AssertEq(reset:find('itemOrder = ""', 1, true), nil, "closing the Auction House keeps the saved order")
		AssertTrue(view:find("ItemListSort.SortByOrder(part, itemOrder, function(item) return valueOf[item] end, itemOrderDir == \"desc\")", 1, true) ~= nil,
			"the Buy list is sorted by the order menu")
		AssertTrue(nav:find("Agio.MODULES.ItemListSort.ORDERS", 1, true) ~= nil, "the header menu lists the shared orders")
		AssertTrue(nav:find('Agio.Strings.T("ahorder", "order_header")', 1, true) ~= nil, "the header menu has the shared header")
		AssertTrue(view:find("local minimum = Agio.MODULES.ListPrices.Shown(item, liveMins)", 1, true) ~= nil,
			"the Precio order sorts by the minimum the row shows")
		AssertEq(view:find("ItemPrice", 1, true), nil, "no reference-price sort remains in the Buy view")
		AssertTrue(quick:find("Agio.MODULES.ItemListSort.ORDERS", 1, true) ~= nil, "the quick buy list uses the same orders")
		AssertEq(quick:find('T("order_', 1, true), nil, "the quick buy list reads the shared order texts")
	end)

	Test("BuyFlipBar (#219): dims after 0.35 s under continuous throttle polling and brightens on ready", Undoable(function()
		local prevTimer = _G.C_Timer
		local prevTime = _G.GetTime
		local prevReady = Agio.AH.Api.IsMessageSystemReady
		local now = 100
		local timers = {}
		local ready = false
		_G.GetTime = function() return now end
		_G.C_Timer = {
			After = function(sec, cb)
				timers[#timers + 1] = { at = now + sec, cb = cb, done = false }
			end,
		}
		Agio.AH.Api.IsMessageSystemReady = function() return ready end
		Agio.AH.Gate.ResetForTests()
		Agio.AH.Gate.SetStateForTests(true, false)
		OnUndo(function()
			_G.C_Timer = prevTimer
			_G.GetTime = prevTime
			Agio.AH.Api.IsMessageSystemReady = prevReady
			Agio.AH.Gate.ResetForTests()
		end)
		local function Advance(sec)
			local target = now + sec
			while true do
				local nextIdx, nextAt = nil, nil
				for i = 1, #timers do
					local t = timers[i]
					if not t.done and t.at <= target and (nextAt == nil or t.at < nextAt) then
						nextIdx, nextAt = i, t.at
					end
				end
				if not nextIdx then break end
				now = nextAt
				timers[nextIdx].done = true
				timers[nextIdx].cb()
			end
			now = target
		end
		local center = Agio.Theme and CreateFrame("Frame")
		local hint = CreateFrame("Frame", nil, center)
		hint:SetShown(true)
		local bar = Agio.UI.BuyFlipBar.Create(center, hint)
		local onShow = hint:GetScript("OnShow")
		local onHide = hint:GetScript("OnHide")
		OnUndo(function()
			if onHide then onHide(hint) end
			hint:SetShown(false)
		end)
		if onShow then onShow(hint) end
		Advance(0.20)
		AssertEq(bar.IsDimmed(), false, "stays bright before 0.35 s")
		Advance(0.30)
		AssertEq(bar.IsDimmed(), true, "dims after 0.35 s even while SyncBusy polls every 0.25 s")
		Advance(2.0)
		AssertEq(bar.IsDimmed(), true, "stays dimmed while throttle continues")
		ready = true
		Agio.Events.Emit("AH_THROTTLE_READY")
		AssertEq(bar.IsDimmed(), false, "brightens when the auction house is ready again")
	end))

	Test("Far-below (#221): Sell tooltip keeps user price text when player edited price, and Buy excludes other variants", Undoable(function()
		local prevPlace = Agio.UI.OfferGrid.PlacePriceWarning
		local prevVariant = Agio.AH.Query.VariantOf
		local prevOffers = Agio.AH.Query.GetSearchOffers
		local prevScan = Agio.AH.Post.ScanSellableBags
		local prevFind = Agio.AH.Post.FindSellableBag
		local prevPost = Agio.AH.Post.PostFromBag
		local prevOpen = Agio.AH.Gate.IsAHOpen()
		local buyRoot, sellRoot = nil, nil
		local calls = {}
		Agio.UI.OfferGrid.PlacePriceWarning = function(row, cell, show, tipTitle, tipBody)
			calls[#calls + 1] = { show = show, title = tipTitle, body = tipBody }
			return prevPlace(row, cell, show, tipTitle, tipBody)
		end
		OnUndo(function()
			if buyRoot then
				buyRoot:SelectItemForTests(nil)
				buyRoot:Hide()
			end
			if sellRoot then
				sellRoot:Hide()
			end
			Agio.AH.Gate.ResetForTests()
			Agio.AH.Gate.SetAHOpen(prevOpen)
			Agio.UI.OfferGrid.PlacePriceWarning = prevPlace
			Agio.AH.Query.VariantOf = prevVariant
			Agio.AH.Query.GetSearchOffers = prevOffers
			Agio.AH.Post.ScanSellableBags = prevScan
			Agio.AH.Post.FindSellableBag = prevFind
			Agio.AH.Post.PostFromBag = prevPost
		end)
		local item = {
			key = "i:9100", id = 9100, name = "Test Cloak", maxStack = 1, bagQty = 1, quality = 2, icon = 134400,
			bag = 0, slot = 1, isCommodity = false,
			itemKey = { itemID = 9100, itemLevel = 20, itemSuffix = 0 },
			offers = {
				{ id = 1, unitPrice = 1000, price = 1000, qty = 1, variant = "5:12", hasBuyout = true },
				{ id = 2, unitPrice = 2000, price = 2000, qty = 1, variant = "20:0", hasBuyout = true },
				{ id = 3, unitPrice = 10000, price = 10000, qty = 1, variant = "20:0", hasBuyout = true },
				{ id = 4, unitPrice = 10500, price = 10500, qty = 1, variant = "20:0", hasBuyout = true },
				{ id = 5, unitPrice = 11000, price = 11000, qty = 1, variant = "20:0", hasBuyout = true },
			},
		}
		-- 1.4: verify BuyView does NOT flag offer #1 (variant 5:12) but DOES flag offer #2 (variant 20:0).
		calls = {}
		buyRoot = BuildView(function(parent, side, onBuy)
			return Agio.UI.BuyView.Create(parent, side, onBuy)
		end)
		buyRoot:SelectItemForTests(item)
		local flagged = {}
		for i = 1, #calls do
			if calls[i].show ~= nil then
				flagged[#flagged + 1] = calls[i].show
			end
		end
		AssertTrue(#flagged >= 2, "BuyView rendered price warning checks for offers")
		AssertEq(flagged[1], false, "other variant (5:12) does not get the far-below triangle")
		AssertEq(flagged[2], true, "own variant bait offer (20:0) gets the far-below triangle")

		-- 1.5: verify SellView tooltip when price is auto-stepped vs edited by player.
		Agio.AH.Post.ScanSellableBags = function() return { item } end
		Agio.AH.Post.FindSellableBag = function() return item end
		Agio.AH.Query.GetSearchOffers = function() return item.offers, false end
		sellRoot = BuildView(function(parent, side, onBuy)
			return Agio.UI.SellView.Create(parent, side, onBuy)
		end)
		calls = {}
		sellRoot:SelectItemForTests(item)
		local autoBody = nil
		for i = 1, #calls do
			if calls[i].show and calls[i].body then
				autoBody = calls[i].body
			end
		end
		local expectedAuto = string.format(Agio.Strings.T("ah", "price_far_below_sell"), Agio.Money.FormatCompact(10000))
		AssertEq(autoBody, expectedAuto, "auto-stepped tooltip names the stepped price")
		-- Now simulate player typing another price in the Sell price input.
		local priceInput = sellRoot:PriceBoxForTests()
		local goldBox = priceInput and priceInput.gold or nil
		AssertTrue(goldBox ~= nil, "SellView price input exposes gold box")
		local onText = goldBox:GetScript("OnTextChanged")
		AssertTrue(onText ~= nil, "gold box has OnTextChanged hook")
		calls = {}
		goldBox:SetText("12")
		onText(goldBox, true)
		local keptBody = nil
		for i = 1, #calls do
			if calls[i].show and calls[i].body then
				keptBody = calls[i].body
			end
		end
		AssertTrue(keptBody == Agio.Strings.T("ah", "price_far_below_sell_kept"),
			"player-edited tooltip says price was kept, got: " .. tostring(keptBody))
	end))
end
