-- Offline test of the language change on the windows built on the theme shell (issue #135): the Auction House window and the
-- Accounting (Dashboard) window re-read their title, the Dashboard's header subtitle, its period label and a nav label on
-- every change of the uiLanguage preference, es -> en -> es. Both files cache their window, so the test loads them again to build its own
-- windows, and puts the ones that were loaded back. Loaded by tests/run.lua.
--   assert(loadfile("../tests/window_language.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local AHFrame, Dashboard -- the modules loaded for this test

	-- The texts each window shows in each language (the registered es and en texts).
	local EXPECTED = {
		es = {
			ahTitle = "Casa de Subastas",
			ahBuyTab = "Comprar",
			dashTitle = "Contabilidad",
			dashPeriod = "Últimos 7 días",
			dashNav = "Visión general",
			dashSub = "movimientos",
		},
		en = {
			ahTitle = "Auction House",
			ahBuyTab = "Buy",
			dashTitle = "Accounting",
			dashPeriod = "Last 7 days",
			dashNav = "Overview",
			dashSub = "movements",
		},
	}

	-- Opens both windows and checks their texts against the language `lang`.
	local function CheckWindows(lang)
		local want = EXPECTED[lang]
		local ah = AHFrame.BuildForTests()
		AssertTrue(ah ~= nil, lang .. ": the Auction House window is built")
		ah:Show()
		AssertEq(ah.titleText:GetText(), want.ahTitle, lang .. ": the Auction House title")
		AssertEq(ah._browseHooks.tabs.buy._label:GetText(), want.ahBuyTab, lang .. ": the Auction House Buy tab")

		local dash = Dashboard.BuildForTests()
		AssertTrue(dash ~= nil, lang .. ": the Accounting window is built")
		dash:Show()
		AssertEq(dash.titleText:GetText(), want.dashTitle, lang .. ": the Accounting title")
		AssertEq(dash.periodPicker._label:GetText(), want.dashPeriod, lang .. ": the Accounting period label")
		AssertEq(dash.nav._buttons[1]._label:GetText(), want.dashNav, lang .. ": the Accounting first nav label")
		AssertTrue(dash.headerSub:GetText():find(want.dashSub, 1, true) ~= nil,
			lang .. ": the Accounting header subtitle is in " .. lang .. " (" .. dash.headerSub:GetText() .. ")")
	end

	Test("Window language (#135): the Auction House and the Accounting windows re-read their texts es -> en -> es", function()
		local saved = Agio.Config.Get("uiLanguage")
		local loadedAH, loadedDashboard = Agio.UI.AHFrame, Agio.UI.DashboardFrame
		local ok, err = pcall(function()
			assert(loadfile("Agio_AH/UI/AHFrame.lua"))()
			assert(loadfile("Agio/UI/DashboardFrame.lua"))()
			AHFrame, Dashboard = Agio.UI.AHFrame, Agio.UI.DashboardFrame
			Agio.Config.Set("uiLanguage", "es")
			CheckWindows("es")
			Agio.Config.Set("uiLanguage", "en")
			CheckWindows("en")
			Agio.Config.Set("uiLanguage", "es")
			CheckWindows("es")
		end)
		Agio.UI.AHFrame, Agio.UI.DashboardFrame = loadedAH, loadedDashboard
		Agio.Config.Set("uiLanguage", saved or "auto")
		if not ok then error(err, 0) end
	end)
end
