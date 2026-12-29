-- Offline tests for the Professions profit cut "Auto" (preference profHubAHFeePct, 0 = Auto): the default, the live cut of
-- the open house, the manual 5 / 10 / 15 overrides, the Hub's price rules, the segmented values and labels, and the neutral net
-- line of the advisor row tooltip. Loaded by tests/run.lua after the advisor modules:
--   assert(loadfile("../tests/prof_cut_auto.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Cfg = Agio.Config
	local Model = Agio.MODULES.AdvisorModel
	local HubPrices = Agio.MODULES.HubPrices
	local HS = Agio.UI.HubSettings
	local Advisor = Agio.UI.ProfitAdvisor
	local AH = Agio.AH
	local Strings = Agio.Strings

	-- Runs fn with the given house open (nil: closed). Only Agio.AH.GetOpenHouse is replaced.
	local function AtHouse(house, fn)
		local saved = AH.GetOpenHouse
		AH.GetOpenHouse = function() return house end
		local ok, err = pcall(fn)
		AH.GetOpenHouse = saved
		if not ok then
			error(err, 0)
		end
	end

	-- Runs fn with the AH cut preference set to value; the saved value is put back afterwards.
	local function WithCutPref(value, fn)
		local saved = Cfg.Get("profHubAHFeePct")
		Cfg.Set("profHubAHFeePct", value)
		local ok, err = pcall(fn)
		Cfg.Set("profHubAHFeePct", saved)
		if not ok then
			error(err, 0)
		end
	end

	local function CutRow()
		for _, sec in ipairs(HS.SECTIONS) do
			for _, row in ipairs(sec.rows) do
				if row.key == "profHubAHFeePct" then
					return row
				end
			end
		end
		error("the AH cut row is missing from the Professions page")
	end

	local function ReadSource(path)
		local fh = assert(io.open(path, "r"), "cannot open " .. path)
		local src = fh:read("*a")
		fh:close()
		return src
	end

	Test("Profit cut Auto: the default is 0 (Auto) in the schema and on the Professions page", function()
		AssertEq(Agio.ConfigSchema.BY_KEY.profHubAHFeePct.default, 0, "schema default is Auto")
		AssertEq(CutRow().default, 0, "the page's default is Auto")
	end)

	Test("Profit cut Auto: at the open neutral house the advisor cut is 15 %, closed or at a faction house 5 %", function()
		WithCutPref(0, function()
			AtHouse("neutral", function()
				AssertEq(Model.PriceOptions().cutPct, 15, "neutral house: 15 %")
			end)
			AtHouse("faction", function()
				AssertEq(Model.PriceOptions().cutPct, 5, "faction house: 5 %")
			end)
			AtHouse(nil, function()
				AssertEq(Model.PriceOptions().cutPct, 5, "Auction House closed: 5 %")
			end)
		end)
	end)

	Test("Profit cut Auto: the cut is read live, so opening and closing the house changes the options at once", function()
		WithCutPref(0, function()
			AtHouse(nil, function()
				AssertEq(Model.PriceOptions().cutPct, 5, "closed first")
			end)
			AtHouse("neutral", function()
				AssertEq(Model.PriceOptions().cutPct, 15, "then open at the neutral house, without a reload")
			end)
		end)
	end)

	Test("Profit cut Auto: a manual 5, 10 or 15 overrides Auto at every house", function()
		WithCutPref(10, function()
			AtHouse("neutral", function()
				AssertEq(Model.PriceOptions().cutPct, 10, "manual 10 at the neutral house")
			end)
			AtHouse(nil, function()
				AssertEq(Model.PriceOptions().cutPct, 10, "manual 10 while closed")
			end)
		end)
		WithCutPref(5, function()
			AtHouse("neutral", function()
				AssertEq(Model.PriceOptions().cutPct, 5, "manual 5 at the neutral house")
			end)
		end)
		WithCutPref(15, function()
			AtHouse(nil, function()
				AssertEq(Model.PriceOptions().cutPct, 15, "manual 15 while closed")
			end)
		end)
	end)

	Test("Profit cut Auto: the Hub's price rules follow Auto too, and a manual cut is kept", function()
		AtHouse("neutral", function()
			AssertEq(HubPrices.Prefs({}).cutPct, 15, "no cut given: the open neutral house")
			AssertEq(HubPrices.Prefs({ cutPct = 10 }).cutPct, 10, "a given cut is kept")
		end)
		AtHouse(nil, function()
			AssertEq(HubPrices.Prefs(nil).cutPct, 5, "no cut given while closed: 5 %")
		end)
	end)

	Test("Profit cut Auto: the Professions page shows Automático, 5 %, 10 %, 15 % as one segmented control", function()
		local row = CutRow()
		AssertEq(row.kind, "seg", "the cut is a segmented control, not a cycle button")
		AssertEq(table.concat(row.values, ","), "0,5,10,15", "the segmented values")
		AssertEq(HS.Coerce(row, "0"), 0, "a string 0 is Auto")
		AssertEq(HS.Label(row, 0), Strings.T("prof", "settings_cut_auto"), "Auto is labelled by its string")
		AssertEq(HS.Label(row, 10), "10 %", "a manual value keeps its suffix, as the prototype writes it")
		local auto = Strings.Entry("prof", "settings_cut_auto")
		AssertTrue(auto ~= nil and auto.es ~= nil and auto.en ~= nil, "Auto has es and en")
		local tip = Strings.Entry("prof", "adv_tip_net_neutral")
		AssertTrue(tip ~= nil and tip.es ~= nil and tip.en ~= nil, "the tooltip line has es and en")
	end)

	Test("Profit cut Auto: the advisor row tooltip shows the net at Blackwater (15 %) of an auction sale", function()
		local row = { sale = 10000, saleChannel = "auction" }
		local line = Advisor.TooltipNetLine(row)
		AssertTrue(type(line) == "string", "a line for an auction sale")
		AssertTrue(line:find("(15%)", 1, true) ~= nil, "the label names the neutral house and its 15 %")
		AssertTrue(line:find(Agio.Money.FormatCompact(8500), 1, true) ~= nil, "the value is the net after 15 % (8500c)")
		AtHouse("faction", function()
			AssertTrue(Advisor.TooltipNetLine(row):find(Agio.Money.FormatCompact(8500), 1, true) ~= nil,
				"the neutral line does not depend on the house that is open")
		end)
	end)

	Test("Profit cut Auto: no neutral net line for a vendor sale, an empty sale or no row", function()
		AssertEq(Advisor.TooltipNetLine({ sale = 10000, saleChannel = "vendor" }), nil, "vendor sale: no line")
		AssertEq(Advisor.TooltipNetLine({ sale = 0, saleChannel = "auction" }), nil, "no sale price: no line")
		AssertEq(Advisor.TooltipNetLine(nil), nil, "no row: no line")
	end)

	Test("Profit cut Auto: the advisor tooltip adds the line and the window refreshes when the house opens or closes", function()
		local adv = ReadSource("Agio_Professions/UI/Advisor.lua")
		local tbl = ReadSource("Agio_Professions/UI/RecipesTable.lua")
		AssertTrue(tbl:find("deps.TooltipNetLine(selfRow._row)", 1, true) ~= nil, "the row tooltip adds the neutral line")
		AssertTrue(adv:find('RegisterWoWEvent("AUCTION_HOUSE_SHOW", OnHouseChange)', 1, true) ~= nil, "opening the house rebuilds the rows")
		AssertTrue(adv:find('RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnHouseChange)', 1, true) ~= nil, "closing the house rebuilds the rows")
		local overlay = ReadSource("Agio_Professions/UI/ProfessionsOverlay.lua")
		AssertTrue(overlay:find("Overlay.ClearCache()", 1, true) ~= nil, "the overlay profit texts are not kept across the house change")
	end)
end
