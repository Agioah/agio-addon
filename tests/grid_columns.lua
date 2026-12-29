-- Offline tests of the grid columns (Core/GridColumns.lua) and of the configuration writes that change them
-- (Agio/UI/Config/ConfigColumns.lua): the defaults of the three grids, show and hide, the order, the fixed first
-- column, the rule that one movable column stays visible and bad saved data.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local GC = Agio.GridColumns
	assert(GC, "grid_columns: Agio.GridColumns must be loaded first")
	assert(loadfile("Agio/UI/Config/ConfigColumns.lua"))()
	local W = Agio.UI.ConfigColumns.Writers

	local function Keys(list)
		local out = {}
		for i = 1, #list do out[i] = list[i].key end
		return table.concat(out, ",")
	end

	-- Every grid's saved values back to their defaults (each test starts and ends with them).
	local function ResetAll()
		Agio.Config.Init()
		for _, id in ipairs(GC.IDS) do
			local prefKey, orderKey = GC.Keys(id)
			Agio.Config.Set(prefKey, GC.DefaultVisible(id))
			Agio.Config.Set(orderKey, GC.DefaultOrder(id))
		end
	end

	Test("GridColumns defaults: every grid shows its visible columns in the order it had, the fixed column first", function()
		ResetAll()
		AssertEq(Keys(GC.Visible("acc")), "name,sold,bought,avg_sale,avg_cost,margin,balance",
			"accounting: the fixed item column, then the six visible-by-default columns of the prototype in their order")
		AssertEq(GC.IsVisible("acc", "avg_sale"), true, "venta prom. starts shown")
		AssertEq(GC.IsVisible("acc", "avg_cost"), true, "compra prom. starts shown")
		AssertEq(GC.IsVisible("acc", "margin"), true, "margen starts shown")
		AssertEq(GC.IsVisible("acc", "spent"), false, "gastado starts hidden")
		AssertEq(GC.IsVisible("acc", "received"), false, "cobrado starts hidden")
		AssertEq(GC.IsVisible("acc", "held"), false, "tienes starts hidden")
		AssertEq(GC.IsVisible("acc", "stock"), false, "pendiente starts hidden")
		AssertEq(GC.IsVisible("acc", "expired"), false, "expirados starts hidden")
		AssertEq(GC.IsVisible("acc", "lost"), false, "perdido starts hidden")
		AssertEq(#GC.Movable("acc"), 12, "twelve movable columns in the accounting catalog")
		AssertEq(#GC.Visible("prof"), 5, "advisor: every column shown by default")
		AssertEq(#GC.Visible("deals"), 6, "deals: net and sales start hidden by default")
		AssertEq(GC.FixedKey("acc"), "name", "accounting fixed key")
		AssertEq(GC.FixedKey("prof"), "recipe", "advisor fixed key")
		AssertEq(GC.FixedKey("deals"), "name", "arbitrage fixed key")
		AssertEq(GC.Keys("acc"), "accColumns", "accounting visibility preference")
		AssertEq(select(2, GC.Keys("prof")), "profColumnOrder", "advisor order preference")
		AssertEq(GC.Keys("nope"), nil, "an unknown grid has no keys")
	end)

	Test("GridColumns deals: a new player sees Neto and Ventas hidden, a player who saved the columns keeps them", function()
		ResetAll()
		AssertEq(GC.IsVisible("deals", "net"), false, "neto starts hidden (prototype default)")
		AssertEq(GC.IsVisible("deals", "sales"), false, "ventas starts hidden (prototype default)")
		AssertEq(GC.IsVisible("deals", "profit"), true, "ganancia starts shown")
		Agio.Config.Set("dealsColumns", { buy = true, sell = true, net = true, profit = true, margin = true, sales = false, age = true })
		AssertEq(GC.IsVisible("deals", "net"), true, "a saved neto is kept")
		AssertEq(GC.IsVisible("deals", "sales"), false, "a saved ventas stays hidden")
		ResetAll()
	end)

	Test("GridColumns hide and show: a movable column leaves the visible list and comes back in its place", function()
		ResetAll()
		local map = GC.VisibilityAfter("acc", "bought", false)
		AssertTrue(map ~= nil, "hiding a movable column is allowed")
		AssertTrue(W.visibility("acc", "bought", false), "the configuration write hides it")
		AssertEq(GC.IsVisible("acc", "bought"), false, "bought is hidden")
		AssertEq(Keys(GC.Visible("acc")), "name,sold,avg_sale,avg_cost,margin,balance", "the list lacks bought")
		AssertTrue(W.visibility("acc", "bought", true), "the configuration write shows it again")
		AssertEq(Keys(GC.Visible("acc")), "name,sold,bought,avg_sale,avg_cost,margin,balance", "back in place")
		AssertTrue(W.visibility("acc", "spent", true), "a hidden-by-default column can be shown")
		AssertEq(Keys(GC.Visible("acc")), "name,sold,bought,avg_sale,avg_cost,margin,balance,spent", "spent appears in its catalog place")
		ResetAll()
	end)

	Test("GridColumns order: a move changes the order of the visible list and the fixed column stays first", function()
		ResetAll()
		-- Show spent first (hidden by default) and move it (index 7 of the movable order) to the end.
		AssertTrue(W.visibility("acc", "spent", true), "spent is shown")
		local order = GC.OrderAfter("acc", 7, 12)
		AssertTrue(order ~= nil, "a move inside the list is allowed")
		AssertTrue(W.order("acc", 7, 12), "the configuration write moves it")
		local visible = GC.Visible("acc")
		AssertEq(visible[1].key, "name", "the fixed column is still first")
		AssertEq(visible[#visible].key, "spent", "spent is last now")
		AssertEq(GC.OrderAfter("acc", 3, 3), nil, "a move onto itself changes nothing")
		AssertEq(GC.OrderAfter("acc", 0, 3), nil, "an index out of range changes nothing")
		ResetAll()
	end)

	Test("GridColumns fixed column: the item, recipe or name column is never hidden, moved or offered", function()
		ResetAll()
		for _, id in ipairs(GC.IDS) do
			local fixed = GC.FixedKey(id)
			local map, reason = GC.VisibilityAfter(id, fixed, false)
			AssertEq(map, nil, id .. ": the fixed column cannot be hidden")
			AssertEq(reason, "fixed_or_unknown", id .. ": refused as fixed")
			AssertEq(GC.IsVisible(id, fixed), true, id .. ": the fixed column is visible")
			for _, col in ipairs(GC.Movable(id)) do
				AssertTrue(col.key ~= fixed, id .. ": the fixed column is not a movable chip")
			end
		end
		AssertEq(select(2, GC.VisibilityAfter("acc", "unknown_key", true)), "fixed_or_unknown", "an unknown key is refused")
		ResetAll()
	end)

	Test("GridColumns keeps one movable column visible: hiding the last one is refused", function()
		ResetAll()
		local movable = GC.Movable("deals")
		for i = 1, #movable - 1 do
			AssertTrue(W.visibility("deals", movable[i].key, false), "hiding " .. movable[i].key .. " is allowed")
		end
		local map, reason = GC.VisibilityAfter("deals", movable[#movable].key, false)
		AssertEq(map, nil, "the last visible movable column cannot be hidden")
		AssertEq(reason, "last_visible", "refused as the last one")
		AssertEq(GC.IsVisible("deals", movable[#movable].key), true, "it stays visible")
		AssertEq(#GC.Visible("deals"), 2, "the name and one column")
		ResetAll()
	end)

	Test("GridColumns bad saved data reads as the defaults: junk values, unknown names, duplicates and an all-hidden map", function()
		ResetAll()
		Agio.Config.Set("accColumns", "junk")
		AssertEq(#GC.Visible("acc"), 7, "a non-table visibility map reads as the defaults")
		Agio.Config.Set("accColumns", { bought = false, zzz = true, spent = "yes" })
		AssertEq(GC.IsVisible("acc", "bought"), false, "a saved false is kept")
		AssertEq(GC.IsVisible("acc", "margin"), true, "a non-boolean takes the default")
		AssertEq(GC.IsVisible("acc", "sold"), true, "a missing name takes the default")
		AssertEq(GC.IsVisible("acc", "zzz"), false, "an unknown name is not a column")
		Agio.Config.Set("accColumns", { bought = false, spent = false, sold = false, received = false, balance = false,
			avg_sale = false, avg_cost = false, stock = false, held = false, margin = false, expired = false, lost = false })
		AssertEq(#GC.Visible("acc"), 7, "a map that hides every movable column reads as the defaults")
		Agio.Config.Set("accColumnOrder", "junk")
		AssertEq(Keys(GC.Visible("acc")), "name,sold,bought,avg_sale,avg_cost,margin,balance", "junk order: the default")
		Agio.Config.Set("accColumnOrder", { "lost", "nope", "lost", 7, "bought" })
		local order = GC.GetOrder("acc")
		AssertEq(order[1], "lost", "the saved first key leads")
		AssertEq(order[2], "bought", "the next valid key follows")
		AssertEq(#order, 12, "unknown and repeated keys dropped, the missing ones appended")
		local seen, dup = {}, false
		for _, k in ipairs(order) do
			if seen[k] then dup = true end
			seen[k] = true
		end
		AssertEq(dup, false, "no key is repeated")
		Agio.Config.Set("profColumns", { cost = false, sale = false, profit = false, mkt = false })
		AssertEq(Keys(GC.Visible("prof")), "recipe,cost,sale,profit,mkt", "the advisor's all-hidden map reads as the defaults")
		ResetAll()
	end)

	Test("GridColumns: a saved order or map that names the removed advisor column perDay is ignored, with no error", function()
		ResetAll()
		Agio.Config.Set("profColumnOrder", { "perDay", "mkt", "profit", "sale", "cost" })
		Agio.Config.Set("profColumns", { perDay = false, cost = true, sale = true, profit = true, mkt = true })
		local keys = Keys(GC.Visible("prof"))
		AssertEq(keys:find("perDay", 1, true), nil, "the removed column is not shown")
		AssertTrue(keys:find("mkt", 1, true) ~= nil, "the other columns are still shown")
		ResetAll()
	end)

	Test("GridColumns reset: the configuration reset restores every column and the default order of a grid", function()
		ResetAll()
		W.visibility("prof", "cost", false)
		W.order("prof", 1, 4)
		W.defaults("prof")
		AssertEq(Keys(GC.Visible("prof")), "recipe,cost,sale,profit,mkt", "the reset shows all and restores the order")
		ResetAll()
	end)

	Test("GridColumns live: a change is written through the configuration and read by the next Visible call", function()
		ResetAll()
		local seen = {}
		local listener = function(key) seen[#seen + 1] = key end
		Agio.Events.On("CONFIG_CHANGED", listener)
		W.visibility("deals", "profit", false)
		local found = false
		for _, k in ipairs(seen) do
			if k == "dealsColumns" then found = true end
		end
		AssertTrue(found, "CONFIG_CHANGED carries dealsColumns")
		AssertEq(GC.IsVisible("deals", "profit"), false, "the grid reads the new value at once")
		ResetAll()
	end)

	Test("GridColumns registration: the advisor and arbitrage grids are registered by their modules, the core keeps only accounting", function()
		AssertTrue(GC.IDS[1] == "acc", "the core grid is listed first")
		local listed = {}
		for _, id in ipairs(GC.IDS) do listed[id] = true end
		AssertTrue(listed.prof and listed.deals, "prof and deals are listed once their modules registered them")
		local _, dealsOrderKey = GC.Keys("deals")
		AssertEq(dealsOrderKey, "dealsColumnOrder", "deals reads its order preference from the Deals module")
	end)

	Test("GridColumns registration: the core source names no optional grid (prof, arb and their preferences)", function()
		local f = assert(io.open("Agio/Core/GridColumns.lua", "r"), "cannot open the core grid catalog")
		local text = f:read("*a")
		f:close()
		AssertEq(text:find('"prof"', 1, true), nil, "no prof grid in the core")
		AssertEq(text:find('"deals"', 1, true), nil, "no deals grid in the core")
		AssertEq(text:find("profColumn", 1, true), nil, "no advisor preference in the core")
		AssertEq(text:find("dealsColumn", 1, true), nil, "no Deals preference in the core")
	end)

	Test("GridColumns registration: a refused spec leaves no grid behind and a valid one is listed until forgotten", function()
		local before = #GC.IDS
		local bad = {
			{ id = "deals", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = { { key = "a", labelKey = "k", fixed = true } } } },
			{ id = "", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = { { key = "a", labelKey = "k", fixed = true } } } },
			{ id = "probeBad", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = {} } },
			{ id = "probeBad", spec = { prefKey = "x", orderKey = "y", columns = { { key = "a", labelKey = "k", fixed = true } } } },
			{ id = "probeBad", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = {
				{ key = "a", labelKey = "k", fixed = true }, { key = "b", labelKey = "k", align = "justify" } } } },
			{ id = "probeBad", spec = { orderKey = "y", alignKey = "yAlign", columns = { { key = "a", labelKey = "k", fixed = true } } } },
			{ id = "probeBad", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = { { key = "a", labelKey = "k" } } } },
			{ id = "probeBad", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = {
				{ key = "a", labelKey = "k", fixed = true }, { key = "a", labelKey = "k2" } } } },
			{ id = "probeBad", spec = { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = {
				{ key = "a", labelKey = "k", fixed = true }, { key = "b", labelKey = "k2", fixed = true } } } },
		}
		for _, case in ipairs(bad) do
			AssertEq(GC.Register(case.id, case.spec), false, "refused: " .. tostring(case.id))
		end
		AssertEq(#GC.IDS, before, "no refused grid is listed")
		AssertEq(GC.Keys("probeBad"), nil, "no refused grid has keys")

		AssertEq(GC.Register("probeGood", { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = {
			{ key = "a", labelKey = "k", fixed = true } } }), true, "a probe grid without default registers")
		GC.ForgetForTests("probeGood")
		AssertEq(GC.Register("probeBad", { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = {
			{ key = "a", labelKey = "k", fixed = true }, { key = "b", labelKey = "k2", default = "yes" } } }), false,
			"a non-boolean default is refused")
		AssertEq(GC.Register("probeGood", { prefKey = "probeGoodColumns", orderKey = "probeGoodColumnOrder", alignKey = "probeGoodColumnAlign", columns = {
			{ key = "name", labelKey = "col_item", fixed = true, weight = 2 }, { key = "extra", labelKey = "col_extra" } } }), true,
			"a valid grid registers")
		AssertEq(GC.Register("probeGood", { prefKey = "x", orderKey = "y", alignKey = "yAlign", columns = { { key = "a", labelKey = "k", fixed = true } } }),
			false, "a second registration of the same id is refused")
		AssertEq(GC.Register("deals", { prefKey = "dealsColumns", orderKey = "dealsColumnOrder", alignKey = "dealsColumnAlign", columns = { { key = "a", labelKey = "k", fixed = true } } }),
			false, "an existing grid cannot be replaced")
		local _, arbOrder = GC.Keys("deals")
		AssertEq(arbOrder, "dealsColumnOrder", "the refused replacement leaves arb as it was")
		AssertEq(GC.FixedKey("probeGood"), "name", "the valid grid has its fixed column")
		AssertEq(Keys(GC.Visible("probeGood")), "name,extra", "every movable column without default=false is shown")
		local probeCols = GC.Catalog("probeGood")
		AssertEq(probeCols[2].default, true, "the catalog reports the default visibility")
		local _, probeOrder = GC.Keys("probeGood")
		AssertEq(probeOrder, "probeGoodColumnOrder", "its order preference is its own")
		GC.ForgetForTests("probeGood")
		AssertEq(#GC.IDS, before, "forgotten: the listing is back to what it was")
		AssertEq(GC.Keys("probeGood"), nil, "forgotten: the grid has no keys")
		GC.ForgetForTests("acc")
		AssertTrue(GC.FixedKey("acc") == "name", "the core accounting grid is never forgotten")
	end)
end
