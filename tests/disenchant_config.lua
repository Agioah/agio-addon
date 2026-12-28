-- Offline tests of the disenchant preferences in the schema (Core/ConfigSchema.lua, Core/Config.lua): the line toggle
-- defaults on and sits on the Tooltips page, the disenchant line is the last tooltip line and of the default order, a
-- saved order without it gets it appended, and the removed preferences (the Shift detail and the Tooltips switch) are not
-- in the schema. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Schema = Agio.ConfigSchema

	Test("Disenchant config: the line toggle defaults on and is on the Tooltips page", function()
		local line = Schema.BY_KEY.tooltipShowDisenchant
		AssertTrue(line ~= nil, "the line toggle is in the schema")
		AssertEq(line.default, true, "the line is on by default")
		AssertEq(line.page, Agio.Enums.ConfigPage.TOOLTIPS, "the line toggle is on the Tooltips page")
	end)

	Test("Disenchant config: disenchant is the last tooltip line and of the default order", function()
		local last = Schema.TOOLTIP_LINES[#Schema.TOOLTIP_LINES]
		AssertEq(last.key, "disenchant", "the disenchant line is last")
		AssertEq(last.cfgKey, "tooltipShowDisenchant", "its toggle is the line toggle")
		AssertEq(Schema.DEFAULT_TOOLTIP_ORDER[#Schema.DEFAULT_TOOLTIP_ORDER], "disenchant", "last of the default order")
	end)

	Test("Disenchant config: a saved order without disenchant gets it at the end, the other lines keep their order", function()
		local saved = Agio.db
		Agio.db = { tooltipLineOrder = { "stock", "typical", "lowest", "demand", "vendorSell" } }
		local order = Agio.Config.GetTooltipLineOrder()
		Agio.db = saved
		AssertEq(#order, 7, "all seven lines")
		AssertEq(order[1], "stock", "the saved order is kept")
		AssertEq(order[2], "typical", "the saved order is kept")
		AssertEq(order[6], "marketStock", "the missing marketStock line is appended")
		AssertEq(order[7], "disenchant", "the missing disenchant line is appended at the end")
	end)

	Test("Disenchant config: the removed Shift detail and Tooltips switch are not preferences, and a saved unknown key does not break the load", function()
		AssertEq(Schema.BY_KEY.tooltipShowDisenchantDetail, nil, "the Shift detail is no preference")
		AssertEq(Schema.BY_KEY.tooltipEnabled, nil, "the Tooltips switch is the module switch of the addon")

		local savedDb, savedSaved = Agio.db, _G.AgioDB
		_G.AgioDB = { tooltipShowDisenchantDetail = false, tooltipEnabled = false, tooltipShowDisenchant = false }
		Agio.db = nil
		local ok, err = pcall(Agio.Config.Init)
		local db = Agio.db
		_G.AgioDB, Agio.db = savedSaved, savedDb
		AssertTrue(ok, "a saved unknown key does not break the load: " .. tostring(err))
		AssertEq(db.tooltipShowDisenchant, false, "the saved disenchant line toggle is kept")
	end)
end
