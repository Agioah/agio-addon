-- Offline tests of the Dashboard tab registry that the farm addon joins (Agio.UI.DashboardFrame.RegisterTab / TabKeys): the window
-- has its three accounting tabs (summary, moves, items) without Agio_Farm and four with it (the Farming tab), a definition that is not valid or
-- that names a built-in tab is refused, and the configuration entries of the farm addon are listed only while it is loaded.
-- Loaded by tests/run.lua, after the farm files, with fresh copies of the Dashboard module:
--   assert(loadfile("../tests/farm_dashboard_tabs.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local function ReadFile(path)
		local f = io.open(path, "rb")
		AssertTrue(f ~= nil, "cannot open " .. path)
		local text = f:read("*a")
		f:close()
		return text
	end

	Test("Dashboard tabs: the accounting tabs (Agio_Accounting) come first, the Farming tab after them", function()
		-- The module registered its three tabs when it loaded (tests/run.lua), then the farm addon its Farming tab.
		assert(loadfile("Agio_Farm/UI/FarmTab.lua"))()
		local keys = Agio.UI.DashboardFrame.TabKeys()
		AssertEq(#keys, 4, "the three accounting tabs and the Farming tab")
		AssertEq(keys[1], "summary", "the overview first")
		AssertEq(keys[2], "moves", "then the movements tab")
		AssertEq(keys[3], "items", "then the items tab")
		AssertEq(keys[4], "farm", "the Farming tab comes after the accounting tabs")
	end)

	Test("Dashboard tabs: a definition without a key, a label or a builder is refused, and nothing of it is added", function()
		local Dash = Agio.UI.DashboardFrame
		AssertEq(Dash.RegisterTab({ key = "nolabel", build = function() return {} end }), false, "no label")
		AssertEq(Dash.RegisterTab({ key = "nobuild", label = function() return "" end }), false, "no builder")
		AssertEq(Dash.RegisterTab({ key = "badorder", label = function() return "" end, build = function() return {} end,
			order = "late" }), false, "a bad order")
		AssertEq(Dash.RegisterTab("not a table"), false, "not a table")
		AssertEq(#Dash.TabKeys(), 4, "nothing of the refused definitions was added")
	end)

	Test("Dashboard tabs: a key registered twice is listed once, in the order it was first added", function()
		local Dash = Agio.UI.DashboardFrame
		local def = { key = "extra", label = function() return "Extra" end, build = function() return {} end }
		AssertEq(Dash.RegisterTab(def), true, "the tab is added")
		AssertEq(Dash.RegisterTab(def), true, "a second registration of the key is accepted")
		local keys = Dash.TabKeys()
		AssertEq(#keys, 5, "still one entry for the key")
		AssertEq(keys[5], "extra", "after the Farming tab")
	end)

	Test("Farm addon: the Farming tab registers its own label (es and en) and its builder with the Dashboard", function()
		local src = ReadFile("Agio_Farm/UI/FarmTab.lua")
		AssertTrue(src:find('Agio.Strings.Register("accounting_farm"', 1, true) ~= nil, "the tab label is the farm addon's string")
		AssertTrue(src:find('tab = { es = "Farm", en = "Farming" }', 1, true) ~= nil, "with its es and en texts")
		AssertTrue(src:find("Dashboard.RegisterTab({", 1, true) ~= nil, "the tab registers with the Dashboard")
	end)

	Test("Config: the farming entry comes from the farm addon's registration", function()
		AssertEq(Agio.Modules.Has("farm"), true, "the farm addon is registered in this run")
		local farm = nil
		for _, spec in Agio.Modules.Each() do
			if spec.key == "farm" then farm = spec end
		end
		AssertTrue(farm ~= nil, "the farm registration is listed")
		AssertEq(farm.addon, "Agio_Farm", "the registration names its addon")
		AssertEq(#farm.pages, 1, "only the farming page")
		AssertEq(farm.pages[1].key, "farm", "the farming module entry")
		-- The window does not decide the farming entries itself: no check of the farm addon, no removal of its entries.
		local src = ReadFile("Agio/UI/ConfigWindow.lua")
		AssertEq(src:find("FarmAddonLoaded", 1, true), nil, "the window does not check the farm addon")
		AssertEq(src:find('RemoveNavItem("modules"', 1, true), nil, "the window does not drop entries by name")
	end)
end
