-- The Professions window's title bar (Theme.Window.Create): the window title "Profesiones · <profession>", the gear
-- control that edits the house cut and the data age (the same keys and labels as the configuration page), and no
-- Escape registration (the window closes with the Blizzard profession window). The source checks complement the frame
-- tests in advisor_shell.lua / advisor_ganancia.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Advisor = Agio.UI.ProfitAdvisor
	AssertTrue(type(Advisor) == "table", "the advisor module is loaded")

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	Test("Advisor title bar: Profesiones · <profession>, gear menu and no Escape close", function()
		local src = ReadSource("Agio_Professions/UI/Advisor.lua")
		AssertTrue(src:find("escape = false", 1, true) ~= nil, "the shell is built with escape = false")
		AssertTrue(src:find("RegisterEscClose", 1, true) == nil, "the advisor never registers for Escape")
		AssertTrue(src:find("frame.titleText, TitleText", 1, true) ~= nil, "the title text is TitleText (Profesiones · <profession>)")
		AssertTrue(src:find("adv_gear_tip", 1, true) ~= nil, "the gear control has its tooltip")
		AssertTrue(src:find("ShowGear", 1, true) ~= nil, "the gear opens the settings menu")
		AssertTrue(src:find("profHubAHFeePct", 1, true) ~= nil, "the gear writes the house cut key")
		AssertTrue(src:find("profHubMinDataAgeDays", 1, true) ~= nil, "the gear writes the data age key")
		local title = Agio.Strings.Entry("prof", "adv_title_prof")
		AssertTrue(title and title.es ~= nil and title.en ~= nil, "the title format has es and en")
		AssertTrue(title.es:find("%s", 1, true) ~= nil, "the title format takes the profession")
		AssertEq(Agio.Strings.T("prof", "adv_title"), Agio.Strings.T("prof", "hub_title"), "the window is titled Profesiones, as the hub")
		AssertTrue(Agio.Strings.T("prof", "adv_title_prof", "X") == Agio.Strings.T("prof", "adv_title") .. " · X", "the title with a profession is the window title, a dot and the profession")
	end)
end
