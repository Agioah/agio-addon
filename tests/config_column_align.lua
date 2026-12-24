-- Offline tests of the alignment of the grid columns: each movable column is Izq. (l), Centro (c) or Der. (r), saved per
-- column (`<prefix>ColumnAlign`, and offerColumnAlign for the Auction House offer grid). They cover the core rules
-- (Core/GridColumns.lua: defaults, the fixed column, bad saved data, the justification of each alignment), the writes of
-- the configuration block (Agio/UI/Config/ConfigColumns.lua: one column, the page reset) and the layout the offer grid
-- and the configuration preview take from it (Agio_AH/Modules/OfferColumns.lua). Loaded by tests/run.lua, which passes its helpers.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local GC = Agio.GridColumns
	assert(GC, "config_column_align: Agio.GridColumns must be loaded first")
	assert(loadfile("Agio/UI/Config/ConfigColumns.lua"))()
	local W = Agio.UI.ConfigColumns.Writers

	local function AlignsOf(list)
		local out = {}
		for i = 1, #list do out[i] = list[i].key .. "=" .. tostring(list[i].align) end
		return table.concat(out, ",")
	end

	-- Every grid's alignment back to its defaults (each test starts and ends with them).
	local function ResetAlign()
		Agio.Config.Init()
		for _, id in ipairs(GC.IDS) do
			local _, _, alignKey = GC.Keys(id)
			Agio.Config.Set(alignKey, GC.DefaultAlign(id))
		end
	end

	Test("Column alignment defaults: every movable column is right, the fixed column is left, each grid declares its key", function()
		ResetAlign()
		AssertEq(AlignsOf(GC.Visible("acc")), "name=l,sold=r,bought=r,avg_sale=r,avg_cost=r,margin=r,balance=r",
			"accounting: the item column left, the default visible columns right")
		AssertEq(AlignsOf(GC.Visible("prof")), "recipe=l,cost=r,sale=r,profit=r,mkt=r,perDay=r", "advisor: recipe left, numbers right")
		AssertEq(AlignsOf(GC.Visible("deals")), "name=l,buy=r,sell=r,profit=r,margin=r,age=r", "arbitrage: name left, numbers right")
		AssertEq(select(3, GC.Keys("acc")), "accColumnAlign", "the accounting alignment preference")
		AssertEq(select(3, GC.Keys("prof")), "profColumnAlign", "the advisor alignment preference")
		AssertEq(select(3, GC.Keys("deals")), "dealsColumnAlign", "the arbitrage alignment preference")
		AssertEq(GC.AlignOf("acc", "name"), "l", "the fixed column reads left")
		AssertEq(GC.AlignOf("acc", "bought"), "r", "a movable column reads its default")
		AssertEq(GC.AlignOf("acc", "nope"), "r", "an unknown column reads right")
		AssertEq(GC.AlignOf("nope", "bought"), "r", "an unknown grid reads right")
	end)

	Test("Column alignment: each alignment gives its justification, an unknown one justifies right", function()
		AssertEq(GC.Justify("l"), "LEFT", "l is left")
		AssertEq(GC.Justify("c"), "CENTER", "c is centre")
		AssertEq(GC.Justify("r"), "RIGHT", "r is right")
		AssertEq(GC.Justify("x"), "RIGHT", "an unknown alignment justifies right")
		AssertEq(GC.Justify(nil), "RIGHT", "a missing alignment justifies right")
	end)

	Test("Column alignment: a saved alignment is read per column and reaches the visible columns", function()
		ResetAlign()
		Agio.Config.Set("accColumnAlign", { bought = "c", spent = "l", sold = "x", lost = "bad" })
		AssertEq(GC.AlignOf("acc", "bought"), "c", "a saved centre is read")
		AssertEq(GC.AlignOf("acc", "spent"), "l", "a saved left is read")
		AssertEq(GC.AlignOf("acc", "sold"), "r", "an unknown saved value reads the default")
		AssertEq(GC.AlignOf("acc", "lost"), "r", "a saved value that is not an alignment reads the default")
		local visible = GC.Visible("acc")
		AssertEq(visible[3].key, "bought", "the order is unchanged")
		AssertEq(visible[3].align, "c", "the visible entry carries the alignment for the grids")
		AssertEq(visible[1].align, "l", "the fixed entry is left")
		ResetAlign()
	end)

	Test("Column alignment: a catalog column may give its own default", function()
		local id = "alignProbe"
		local ok = GC.Register(id, {
			prefKey = "alignProbeColumns", orderKey = "alignProbeColumnOrder", alignKey = "alignProbeColumnAlign",
			columns = {
				{ key = "name", labelKey = "col_item", fixed = true },
				{ key = "text", labelKey = "col_item", align = "l" },
				{ key = "num", labelKey = "col_item" },
			},
		})
		AssertEq(ok, true, "a probe grid with a catalog alignment registers")
		AssertEq(GC.AlignOf(id, "text"), "l", "the catalog default is the column's default")
		AssertEq(GC.AlignOf(id, "num"), "r", "a column without one is right")
		GC.ForgetForTests(id)
	end)

	Test("Column alignment writes: one column is saved, a refused one is not, the page reset puts every alignment back", function()
		ResetAlign()
		AssertEq(W.align("acc", "bought", "c"), true, "a movable column takes a new alignment")
		AssertEq(GC.AlignOf("acc", "bought"), "c", "the saved alignment is the one chosen")
		AssertEq(GC.AlignOf("acc", "spent"), "r", "the other columns keep theirs")
		AssertEq(W.align("acc", "name", "c"), false, "the fixed column cannot change its alignment")
		AssertEq(W.align("acc", "nope", "c"), false, "an unknown column cannot change")
		AssertEq(W.align("acc", "bought", "justify"), false, "an unknown alignment is refused")
		AssertEq(GC.AlignOf("acc", "bought"), "c", "the refused writes leave the saved alignment as it was")
		AssertEq(W.defaults("acc"), true, "the grid's reset writes its defaults")
		AssertEq(GC.AlignOf("acc", "bought"), "r", "the reset puts the alignment back to right")
	end)

	Test("Column alignment layout: the preview layout takes each column's justification (proportional layout)", function()
		local layout = Agio.UI.ConfigColumns.ProportionalLayout({
			{ key = "name", label = "OBJETO", weight = 2, align = "l" },
			{ key = "bought", label = "COMPRADOS", weight = 1, align = "c" },
			{ key = "spent", label = "GASTADO", weight = 1, align = "r" },
		}, 600, 12)
		AssertEq(layout[1].align, "LEFT", "the fixed column is left")
		AssertEq(layout[2].align, "CENTER", "a centred column is centred")
		AssertEq(layout[3].align, "RIGHT", "a right column is right")
	end)

	-- The Auction House offer grid keeps its own alignment (offerColumnAlign). Its module is loaded by tests/run.lua.
	local OC = Agio.MODULES and Agio.MODULES.OfferColumns
	Test("Offer grid alignment: the offer columns are right by default, a saved one is read and reaches the layout", function()
		AssertTrue(OC ~= nil, "the offer columns module is loaded")
		if not OC then return end
		OC.ResetDefaults()
		AssertEq(OC.AlignOf("price"), "r", "every offer column is right by default")
		AssertEq(OC.AlignOf("nope"), "r", "an unknown offer column reads right")
		AssertEq(OC.SetAlign("price", "l"), true, "a column takes a new alignment")
		AssertEq(OC.AlignOf("price"), "l", "the saved alignment is read back")
		AssertEq(OC.SetAlign("price", "x"), false, "an unknown alignment is refused")
		AssertEq(OC.SetAlign("nope", "c"), false, "an unknown column is refused")
		local layout = OC.ComputeLayout(600, 60)
		local found = nil
		for i = 1, #layout do
			if layout[i].key == "price" then found = layout[i] end
		end
		AssertTrue(found ~= nil, "the price column is in the layout while it is shown")
		if found then AssertEq(found.align, "LEFT", "the layout justifies the column as it is saved") end
		OC.ResetDefaults()
		AssertEq(OC.AlignOf("price"), "r", "the grid's reset puts the alignment back to right")
	end)
end
