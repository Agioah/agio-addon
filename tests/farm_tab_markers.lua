-- Source checks of the expand / collapse markers of the Farming tab (Agio_Farm/UI/FarmTab.lua). The game font
-- draws no arrow glyphs (they show as "..." or a missing glyph), so a marker is the core plus / minus icon control with
-- its i18n tooltip, never a text character. Loaded by tests/run.lua:
--   assert(loadfile("../tests/farm_tab_markers.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local FARM_TAB = "Agio_Farm/UI/FarmTab.lua"

	local function ReadFile(path)
		local f = io.open(path, "rb")
		AssertTrue(f ~= nil, "cannot open " .. path)
		local text = f:read("*a")
		f:close()
		return text
	end

	Test("Farming tab markers: the file has no ▾ or ▸ (the game font draws neither)", function()
		local src = ReadFile(FARM_TAB)
		AssertEq(src:find("▾", 1, true), nil, "the Farming tab builds no ▾ marker")
		AssertEq(src:find("▸", 1, true), nil, "the Farming tab builds no ▸ marker")
	end)

	Test("Farming tab markers: a session row is the plus / minus icon control with its i18n tooltip", function()
		local src = ReadFile(FARM_TAB)
		AssertTrue(src:find('Agio.Kit.CreateIgnoreButton(row, MARK_BOX, T("tip_expand")', 1, true) ~= nil,
			"the marker is an icon-only control with its expand tooltip")
		AssertTrue(src:find('iconName = "plus"', 1, true) ~= nil, "a collapsed session shows the plus icon")
		AssertTrue(src:find('local glyph = data.open and "minus" or "plus"', 1, true) ~= nil,
			"an expanded session shows the minus icon")
		AssertTrue(src:find('row._marker._tooltip = T(data.open and "tip_collapse" or "tip_expand")', 1, true) ~= nil,
			"the tooltip follows the state of the session")
		AssertTrue(src:find("row._marker:Hide()", 1, true) ~= nil, "item rows hide the marker")
	end)

	Test("Farming tab markers: the expand and collapse tooltips exist in Spanish and English", function()
		local src = ReadFile(FARM_TAB)
		AssertTrue(src:find('tip_expand = { es = "Expandir", en = "Expand" }', 1, true) ~= nil,
			"the expand tooltip has its es and en texts")
		AssertTrue(src:find('tip_collapse = { es = "Contraer", en = "Collapse" }', 1, true) ~= nil,
			"the collapse tooltip has its es and en texts")
	end)
end
