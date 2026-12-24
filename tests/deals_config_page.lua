-- Offline tests for the Arbitrage page of the configuration window, General tab (Agio_Deals/UI/ConfigDealsPage.lua):
-- the direction switches (at least one stays on), the direction and the type on open, and the sales filter. The page is
-- built against a recording builder: each control is captured with its read, write and enabled rules, and the test calls
-- them directly. The window itself is covered by tests/deals_window.lua. Loaded by tests/run.lua after the Deals
-- files (the faction house and the direction labels come from Agio_Deals).
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local AH = Agio.AH
	local Strings = Agio.Deals.Strings
	-- The page's own texts are in the "deals" namespace (ConfigDealsPage.lua); the expected text is the client-language one.
	local function A(key) return Agio.Strings.T("deals", key) end

	assert(loadfile("Agio_Deals/UI/ConfigDealsPage.lua"))()

	local PREF_KEYS = { "dealsDirections", "dealsOpenDirection", "dealsOnlyWithSales", "dealsOpenKind" }
	local NEUTRAL_TO_OWN = { key = "neutral_to_own", from = "neutral", to = "horde" }
	local OWN_TO_NEUTRAL = { key = "own_to_neutral", from = "horde", to = "neutral" }
	-- The page writes the arrow as a text of Agio's fonts, not as the texture of the window's label.
	local function PageLabel(dir)
		return (Strings.DirectionLabel(dir):gsub("|T.-|t", "›"))
	end
	local LABEL_NEUTRAL = PageLabel(NEUTRAL_TO_OWN)
	local LABEL_OWN = PageLabel(OWN_TO_NEUTRAL)

	-- Runs fn with the faction house set (nil: unknown) and the four preferences put back afterwards (also when fn fails).
	local function WithFaction(house, fn)
		local savedHouse = AH.PlayerHouseKey
		local saved = {}
		for i = 1, #PREF_KEYS do
			local v = Agio.Config.Get(PREF_KEYS[i])
			if type(v) == "table" then
				local copy = {}
				for k, x in pairs(v) do copy[k] = x end
				v = copy
			end
			saved[PREF_KEYS[i]] = v
		end
		AH.PlayerHouseKey = function() return house end
		local ok, err = pcall(fn)
		AH.PlayerHouseKey = savedHouse
		for i = 1, #PREF_KEYS do
			Agio.Config.Set(PREF_KEYS[i], saved[PREF_KEYS[i]])
		end
		if not ok then error(err, 0) end
	end

	-- Builds the Arbitrage page (General, then Columns) against a recording builder and returns the controls it laid out, in order.
	local function BuildPage()
		local controls = {}
		local b = {}
		function b.Section() end
		function b.Status() end
		function b.Custom() end
		function b.Note(text) controls[#controls + 1] = { kind = "note", text = text } end
		function b.Toggle(label, keys, getFn, setFn, opts)
			controls[#controls + 1] = { kind = "toggle", label = label, keys = keys, get = getFn, set = setFn, opts = opts or {} }
		end
		function b.Select(label, keys, values, formatFn, getFn, setFn, rowOpts)
			controls[#controls + 1] = {
				kind = "cycle", label = label, keys = keys, values = values, format = formatFn, get = getFn, set = setFn,
				enabled = rowOpts and rowOpts.isEnabledFn,
			}
		end
		function b.Seg(label, keys, options, getFn, setFn)
			controls[#controls + 1] = { kind = "seg", label = label, keys = keys, options = options, get = getFn, set = setFn }
		end
		local ctx = { CT = function(key) return key end, Theme = {} }
		local pages = Agio.UI.ConfigPages.Deals.Create(ctx).pages
		pages["deals"](b, nil, {})
		return controls
	end

	-- The control of a kind with this label, nil when there is none.
	local function Find(controls, kind, label)
		for _, c in ipairs(controls) do
			if c.kind == kind and c.label == label then return c end
		end
		return nil
	end

	local function Count(controls, kind)
		local n = 0
		for _, c in ipairs(controls) do
			if c.kind == kind then n = n + 1 end
		end
		return n
	end

	Test("Arbitrage config: DIRECTIONS has one switch per direction, labelled as the window labels them", function()
		WithFaction("horde", function()
			local controls = BuildPage()
			AssertEq(Count(controls, "toggle"), 3, "two direction switches and the sales filter")
			AssertTrue(Find(controls, "toggle", LABEL_NEUTRAL) ~= nil, "Blackwater -> Horda has a switch")
			AssertTrue(Find(controls, "toggle", LABEL_OWN) ~= nil, "Horda -> Blackwater has a switch")
			AssertEq(Find(controls, "toggle", LABEL_NEUTRAL).get(), true, "on by default")
		end)
	end)

	Test("Arbitrage config: a direction switch writes dealsDirections, and the other direction keeps its own value", function()
		WithFaction("horde", function()
			Agio.Config.Set("dealsDirections", { neutral_to_own = true, own_to_neutral = true })
			local controls = BuildPage()
			Find(controls, "toggle", LABEL_NEUTRAL).set(false)
			local prefs = Agio.Config.Get("dealsDirections")
			AssertEq(prefs.neutral_to_own, false, "neutral -> own is off")
			AssertEq(prefs.own_to_neutral, true, "own -> neutral is still on")
			AssertEq(Find(controls, "toggle", LABEL_NEUTRAL).get(), false, "the switch reads the saved value")
		end)
	end)

	Test("Arbitrage config: the last direction on is greyed out, and a write that would turn it off is refused", function()
		WithFaction("horde", function()
			Agio.Config.Set("dealsDirections", { neutral_to_own = true, own_to_neutral = true })
			local controls = BuildPage()
			local neutral = Find(controls, "toggle", LABEL_NEUTRAL)
			local own = Find(controls, "toggle", LABEL_OWN)
			AssertEq(neutral.opts.enabledFn(), true, "both on: the first switch can be turned off")
			AssertEq(own.opts.enabledFn(), true, "both on: the second switch can be turned off")
			own.set(false)
			AssertEq(neutral.opts.enabledFn(), false, "the second is off: the first is the last one on, greyed out")
			AssertEq(neutral.opts.hintFn(), A("cfg_deals_dir_last"), "the last one on explains why")
			AssertEq(own.opts.enabledFn(), true, "the off one can be turned on again")
			AssertEq(own.opts.hintFn(), A("cfg_deals_dir_help"), "the one that can change shows its help line")
			neutral.set(false)
			AssertEq(Agio.Config.Get("dealsDirections").neutral_to_own, true, "the last one on is not turned off")
			AssertEq(Agio.Config.Get("dealsDirections").own_to_neutral, false, "the other stays off")
		end)
	end)

	Test("Arbitrage config: the open direction cycles through the directions that are on, and its value is the one shown", function()
		WithFaction("horde", function()
			Agio.Config.Set("dealsDirections", { neutral_to_own = true, own_to_neutral = true })
			Agio.Config.Set("dealsOpenDirection", "own_to_neutral")
			local controls = BuildPage()
			local cycle = Find(controls, "cycle", A("cfg_deals_open_dir"))
			AssertTrue(cycle ~= nil, "the open direction is a cycle")
			AssertEq(cycle.get(), "own_to_neutral", "the saved direction is shown")
			AssertEq(cycle.format("own_to_neutral"), LABEL_OWN, "the label names both houses of the direction")
			cycle.set("neutral_to_own")
			AssertEq(Agio.Config.Get("dealsOpenDirection"), "neutral_to_own", "the cycle writes dealsOpenDirection")

			Agio.Config.Set("dealsDirections", { neutral_to_own = true, own_to_neutral = false })
			AssertEq(cycle.enabled("own_to_neutral"), false, "a direction that is off cannot be chosen")
			AssertEq(cycle.enabled("neutral_to_own"), true, "a direction that is on can be chosen")
			AssertEq(cycle.get(), "neutral_to_own", "a saved direction that is off reads as the first one on")
		end)
	end)

	Test("Arbitrage config: type on open is a choice of Componentes, Equipamiento or Otros, saved as dealsOpenKind; any unknown value reads as Otros", function()
		WithFaction("horde", function()
			Agio.Config.Set("dealsOpenKind", "others")
			local controls = BuildPage()
			local seg = Find(controls, "seg", A("cfg_deals_open_kind"))
			AssertTrue(seg ~= nil, "the type on open is a segmented choice")
			AssertEq(#seg.options, 3, "three options")
			AssertEq(seg.options[1].value, "components", "Componentes first")
			AssertEq(seg.options[2].value, "equipment", "then Equipamiento")
			AssertEq(seg.options[3].value, "others", "then Otros")
			AssertEq(seg.get(), "others", "the default is Otros")
			seg.set("components")
			AssertEq(Agio.Config.Get("dealsOpenKind"), "components", "the choice is saved")
			AssertEq(seg.get(), "components", "and read back")
			Agio.Config.Set("dealsOpenKind", "bogus")
			AssertEq(seg.get(), "others", "an unknown saved value shows Otros")
		end)
	end)

	Test("Arbitrage config: only items with sales is a switch that writes dealsOnlyWithSales", function()
		WithFaction("horde", function()
			Agio.Config.Set("dealsOnlyWithSales", false)
			local controls = BuildPage()
			local sales = Find(controls, "toggle", A("cfg_deals_only_sales"))
			AssertTrue(sales ~= nil, "the filter has a switch")
			AssertEq(sales.get(), false, "off by default")
			sales.set(true)
			AssertEq(Agio.Config.Get("dealsOnlyWithSales"), true, "the switch writes the preference")
		end)
	end)

	Test("Arbitrage config: without a known faction house the page shows a note and no direction controls", function()
		WithFaction(nil, function()
			local controls = BuildPage()
			AssertEq(Count(controls, "cycle"), 0, "no open direction without a direction")
			local note = nil
			for _, c in ipairs(controls) do
				if c.kind == "note" and c.text == A("cfg_deals_no_faction") then note = c end
			end
			AssertTrue(note ~= nil, "the note says the faction is not known")
			AssertTrue(Find(controls, "toggle", LABEL_NEUTRAL) == nil, "no switch for a direction that does not exist")
			AssertTrue(Find(controls, "seg", A("cfg_deals_open_kind")) ~= nil, "the type on open is still offered")
			AssertTrue(Find(controls, "toggle", A("cfg_deals_only_sales")) ~= nil, "the sales filter is still offered")
		end)
	end)
end
