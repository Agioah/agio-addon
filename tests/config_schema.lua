-- Offline tests for Agio.Enums and Agio.ConfigSchema (Core/Enums.lua, Core/ConfigSchema.lua) and for Config's validation
-- against them. Loaded by tests/run.lua:
--   assert(loadfile("../tests/config_schema.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Schema = Agio.ConfigSchema
	local Enums = Agio.Enums

	Test("Enums: every enum value is its name and the lists match the specified members", function()
		local expected = {
			BuyMode = 3, BuyButtonState = 3, PurchaseRefusal = 21, RefreshState = 3,
			RowClickAction = 3, SaleStatus = 2, BuyValidation = 7,
		}
		for name, count in pairs(expected) do
			local n = 0
			for k, v in pairs(Enums[name]) do
				AssertEq(v:upper(), k, name .. "." .. k .. " value is its name (refusals and validations are lowercase keys)")
				n = n + 1
			end
			AssertEq(n, count, name .. " member count")
		end
	end)

	Test("ConfigSchema: keys are unique, every field has a kind and page, and bounds are coherent", function()
		local seen = {}
		for _, f in ipairs(Schema.FIELDS) do
			AssertEq(seen[f.key], nil, "duplicate key " .. f.key)
			seen[f.key] = true
			AssertTrue(Enums.ConfigKind[f.kind] ~= nil, f.key .. " has a valid kind")
			AssertTrue(Enums.ConfigPage[f.page] ~= nil, f.key .. " has a valid page")
			if f.min ~= nil then
				AssertTrue(f.max ~= nil and f.min <= f.max, f.key .. " has coherent bounds")
			end
		end
		for _, line in ipairs(Schema.TOOLTIP_LINES) do
			AssertTrue(Schema.BY_KEY[line.cfgKey] ~= nil, line.key .. " tooltip line points to a declared boolean field")
			AssertTrue(type(line.labelKey) == "string", line.key .. " has an i18n label key")
		end
	end)

	Test("ConfigSchema: the old Favorites scope keys are gone; the current-shape Mail keys are declared", function()
		AssertEq(Schema.BY_KEY.ahFavoritesScope, nil, "the Favorites scope is gone")
		AssertEq(Schema.BY_KEY.favorites, nil, "the old per-account favorites map is gone")
		AssertEq(Schema.BY_KEY.favoritesByChar, nil, "the old per-character favorites map is gone")
		AssertEq(Schema.BY_KEY.favoriteGroups, nil, "the old favorite groups are gone")
		AssertEq(Schema.BY_KEY.mailAltMemory, nil, "the old per-alt SQL memory is gone")
		AssertEq(Schema.BY_KEY.mailAlts.page, Enums.ConfigPage.STATE, "the Mail alts rules are state, not a preference")
		AssertEq(Schema.BY_KEY.mailHistory.page, Enums.ConfigPage.STATE, "the Mail history is state")
		AssertEq(Schema.BY_KEY.mailRecents.page, Enums.ConfigPage.STATE, "the recent contacts are state")
		AssertEq(Schema.BY_KEY.mailFriendChars.page, Enums.ConfigPage.STATE, "the friends cache is state")
		AssertEq(Schema.BY_KEY.mailFavorites.page, Enums.ConfigPage.STATE, "the favorite contacts are state")
		AssertEq(Schema.BY_KEY.mailHiddenContacts.page, Enums.ConfigPage.STATE, "the hidden contacts are state")
	end)

	Test("Config validates against the schema: bounds, rounding and the Ask/Goblin exclusion", function()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		AssertEq(Agio.Config.Get("uiFontOffset"), 1, "default comes from the schema")
		Agio.Config.Set("uiFontOffset", 9)
		AssertEq(Agio.Config.Get("uiFontOffset"), 4, "clamped to max")
		Agio.Config.Set("uiFontOffset", 2.6)
		AssertEq(Agio.Config.Get("uiFontOffset"), 3, "rounded to an integer")
		AssertEq(Agio.Config.Get("ahCol1Ratio"), nil, "the Auction House column ratio is window layout, not a preference")
		AssertEq(Agio.Config.Get("ahCol3Ratio"), nil, "the second column ratio is window layout too")

		Agio.Config.Set("ahGoblinMode", true)
		AssertEq(Agio.Config.Get("ahAskMode"), false, "Goblin on turns Ask off")
		Agio.Config.Set("ahGoblinMode", false)
		AssertEq(Agio.Config.Get("ahAskMode"), true, "Goblin off turns Ask on")
		Agio.Config.Set("ahAskMode", false)
		AssertEq(Agio.Config.Get("ahGoblinMode"), true, "Ask off turns Goblin on")

		_G.AgioDB = { ahAskMode = true, ahGoblinMode = true }
		Agio.db = nil
		Agio.Config.Init()
		AssertEq(Agio.db.ahGoblinMode, true, "both on keeps Goblin")
		AssertEq(Agio.db.ahAskMode, false, "both on turns Ask off")
		_G.AgioDB = { ahAskMode = false, ahGoblinMode = false }
		Agio.db = nil
		Agio.Config.Init()
		AssertEq(Agio.db.ahAskMode, true, "both off becomes Ask")
		AssertEq(Agio.db.ahGoblinMode, false, "both off leaves Goblin off")
	end)

	Test("Config keeps the current tooltip lines: a saved order with avgCost sanitizes", function()
		_G.AgioDB = { tooltipLineOrder = { "avgCost", "typical", "lowest", "avgCost" } }
		Agio.db = nil
		Agio.Config.Init()
		AssertEq(Schema.BY_KEY.tooltipShowAvgCost, nil, "the schema no longer declares the toggle")
		local order = Agio.Config.GetTooltipLineOrder()
		AssertEq(#order, 7, "the saved order keeps the seven canonical lines (the disenchant line is appended)")
		AssertEq(order[1], "typical", "the first valid saved key keeps its place")
		for i = 1, #order do
			AssertTrue(order[i] ~= "avgCost", "avgCost is never part of the order")
		end
		AssertTrue(#Agio.MODULES.ItemTooltip.BuildLines(2589) <= 7, "the item tooltip builds from the sanitized order without error")
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
	end)
end
