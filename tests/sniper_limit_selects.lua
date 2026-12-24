-- Offline tests of the Sniper's two limits as selects (issue #267): "% Mercado máx." and "Oferta máx." open a menu with every
-- option (not a button that cycles), the current option is marked, a stored value outside the list is shown as it is, the
-- market options take the market colours (closed box and menu, read at each draw, so a palette change repaints them), and the
-- selects keep their place and width when the value changes. Both languages.
-- Loaded by tests/run.lua: assert(loadfile("../tests/sniper_limit_selects.lua"))()(Test, AssertEq, AssertTrue)
return function(SuiteTest, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Theme = Agio.Theme

	-- The menu is one frame shared by the whole suite: one built on this file's fake client must not reach another test.
	local function Test(name, body)
		SuiteTest(name, function()
			Theme.Menu.ResetForTests()
			local ok, err = pcall(body)
			Theme.Menu.ResetForTests()
			if not ok then
				error(err, 0)
			end
		end)
	end

	local function NOOP() end

	-- A fake client frame: text, size and points are kept; the colour of a text is recorded; every other method does nothing.
	local Methods = {}
	function Methods.SetText(self, value) self._text = tostring(value or "") end
	function Methods.GetText(self) return self._text end
	-- A measure that depends on the text, so a longer label is a wider one (the widths of the selects are compared).
	function Methods.GetStringWidth(self) return 6 * #tostring(self._text or "") end
	function Methods.SetWidth(self, value) self._w = value end
	function Methods.GetFrameLevel() return 1 end
	function Methods.GetWidth(self) return self._w or 0 end
	function Methods.SetHeight(self, value) self._h = value end
	function Methods.SetSize(self, w, h) self._w, self._h = w, h end
	function Methods.SetPoint(self, point, rel, relPoint, x, y)
		self._points[#self._points + 1] = { point, rel, relPoint, x or 0, y or 0 }
	end
	function Methods.ClearAllPoints(self) self._points = {} end
	function Methods.SetScript(self, event, fn) self._scripts[event] = fn end
	function Methods.Show(self) self._shown = true end
	function Methods.Hide(self) self._shown = false end
	function Methods.SetShown(self, on) self._shown = on and true or false end
	function Methods.IsShown(self) return self._shown == true end
	function Methods.SetTextColor(self, r, g, b, a) self._colour = { r, g, b, a or 1 } end
	function Methods.CreateFontString(self) return _G.CreateFrame("FontString", nil, self) end
	function Methods.CreateTexture(self) return _G.CreateFrame("Texture", nil, self) end
	function Methods.CreateMaskTexture(self) return _G.CreateFrame("Texture", nil, self) end

	local function NewWidget(kind, parent)
		local w = { _kind = kind, _parent = parent, _text = "", _scripts = {}, _points = {}, _shown = true, _w = 100, _h = 30 }
		return setmetatable(w, {
			__index = function(_, k)
				if type(k) ~= "string" or not k:match("^%u") then
					return nil
				end
				return Methods[k] or NOOP
			end,
		})
	end

	-- Runs fn with the fake client, the Sniper window built on it, and the Sniper's two selects (market, then crowd).
	-- Everything is restored afterwards; the preferences the test changes are restored too.
	local function WithWindow(fn)
		local saved = {
			createFrame = _G.CreateFrame,
			uiparent = _G.UIParent,
			getLocale = _G.GetLocale,
			createSelect = Theme.Choice.CreateSelect,
			categories = Agio.AH.Query.GetCategories,
			db = _G.AgioDB,
			agioDb = Agio.db,
		}
		local locale = "esMX"
		local ok, err = pcall(function()
			_G.CreateFrame = function(kind, _, parent) return NewWidget(kind or "Frame", parent) end
			_G.UIParent = NewWidget("Frame")
			_G.GetLocale = function() return locale end
			Agio.AH.Query.GetCategories = function() return {} end
			local selects = {}
			Theme.Choice.CreateSelect = function(parent, items, activeId, onSelect, opts)
				local sel = saved.createSelect(parent, items, activeId, onSelect, opts)
				selects[#selects + 1] = sel
				return sel
			end
			_G.AgioDB = {}
			Agio.db = nil
			Agio.Config.Init()
			if not (Agio.UI and Agio.UI.SniperView and Agio.UI.SniperView.Create) then
				assert(loadfile("Agio_AH/UI/SniperView.lua"))()
			end
			local root = Agio.UI.SniperView.Create(NewWidget("Frame"), NewWidget("Frame"), function() end)
			fn({
				root = root,
				market = selects[1],
				crowd = selects[2],
				setLocale = function(value) locale = value end,
			})
		end)
		_G.CreateFrame, _G.UIParent, _G.GetLocale = saved.createFrame, saved.uiparent, saved.getLocale
		Theme.Choice.CreateSelect = saved.createSelect
		Agio.AH.Query.GetCategories = saved.categories
		_G.AgioDB, Agio.db = saved.db, saved.agioDb
		if not ok then
			error(err, 0)
		end
	end

	-- The menu is one frame for the whole addon, so its rows may come from a window built on another fake client: a row label
	-- records the colour it is painted with here, whichever client made it.
	local function RecordColour(label)
		if rawget(label, "_recording") then
			return
		end
		rawset(label, "_recording", true)
		rawset(label, "SetTextColor", function(self, r, g, b, a)
			self._colour = { r, g, b, a or 1 }
		end)
	end

	-- Opens a select (its click) and returns the item rows of the menu it shows. The menu is drawn twice: the first draw creates
	-- and records the rows, the second one records the colours the rows are drawn with.
	local function OpenMenu(select)
		select._scripts.OnClick(select)
		local menu = Theme.Menu.Active()
		for i = 1, #menu._rows do
			RecordColour(menu._rows[i]._label)
		end
		Theme.Menu.Hide()
		select._scripts.OnClick(select)
		menu = Theme.Menu.Active()
		local items = {}
		for i = 1, #menu._rows do
			local row = menu._rows[i]
			if row._kind == "item" and row:IsShown() then
				items[#items + 1] = row
			end
		end
		return items
	end

	-- Picks the option with this id from the menu of a select: the menu rows follow the select's items in order.
	local function Choose(select, id)
		local rows = OpenMenu(select)
		for i, item in ipairs(select._items) do
			if item.id == id then
				AssertEq(rows[i]._label:GetText() ~= "", true, "the menu row of " .. tostring(id) .. " has its text")
				rows[i]._item.onClick()
				return
			end
		end
		error("the select has no option " .. tostring(id))
	end

	-- The market colour of a percentage, by the scale of the addon (PctToken in SniperView): the token of its tone.
	local function MarketToken(pct)
		if pct < 95 then
			return "good"
		elseif pct <= 105 then
			return "text"
		elseif pct <= 120 then
			return "warn"
		end
		return "bad"
	end

	local function SameRGB(colour, token)
		local r, g, b = Theme.Get(token)
		return colour ~= nil and math.abs(colour[1] - r) < 0.001 and math.abs(colour[2] - g) < 0.001 and math.abs(colour[3] - b) < 0.001
	end

	Test("Sniper limits: the market threshold is a select with 50 to 90 %, the crowd limit one with no limit, 3, 5 and 10", function()
		WithWindow(function(env)
			AssertTrue(env.market ~= nil and env.crowd ~= nil, "the window has both selects")
			local values = {}
			for i, item in ipairs(env.market._items) do
				values[i] = item.id
				AssertEq(item.label, item.id .. "%", "the market option " .. item.id .. " reads with its %")
			end
			AssertEq(table.concat(values, ","), "50,60,70,80,85,90", "the market options are the steps of MAX_PCT_STEPS")
			local crowd = {}
			for i, item in ipairs(env.crowd._items) do
				crowd[i] = item.id
			end
			AssertEq(table.concat(crowd, ","), "0,3,5,10", "the crowd options are the steps of CROWD_STEPS")
			AssertEq(env.crowd._items[1].label(), "Sin límite", "no limit reads in Spanish")
		end)
	end)

	Test("Sniper limits: opening a select lists every option and marks the current one", function()
		WithWindow(function(env)
			local rows = OpenMenu(env.market)
			AssertEq(#rows, 6, "the market menu lists its six options")
			local marked = {}
			for _, row in ipairs(rows) do
				if row._active then
					marked[#marked + 1] = row._label:GetText()
				end
			end
			AssertEq(table.concat(marked, ","), "80%", "the current option is the one marked")
			Theme.Menu.Hide()
			AssertEq(#OpenMenu(env.crowd), 4, "the crowd menu lists its four options")
			Theme.Menu.Hide()
		end)
	end)

	Test("Sniper limits: choosing an option writes its preference, the select shows it and the menu marks it", function()
		WithWindow(function(env)
			Choose(env.market, 90)
			AssertEq(Agio.Config.Get("sniperMaxPct"), 90, "the option is stored as sniperMaxPct")
			AssertEq(env.market._label:GetText(), "90%", "the closed select shows the chosen option")
			local marked = {}
			for _, row in ipairs(OpenMenu(env.market)) do
				if row._active then
					marked[#marked + 1] = row._label:GetText()
				end
			end
			AssertEq(table.concat(marked, ","), "90%", "the menu marks the chosen option only")
			Theme.Menu.Hide()

			Choose(env.crowd, 5)
			AssertEq(Agio.Config.Get("sniperMaxCrowdLots"), 5, "the crowd option is stored as sniperMaxCrowdLots")
			AssertEq(env.crowd._label:GetText(), "5", "the crowd select shows its chosen option")
			Theme.Menu.Hide()
		end)
	end)

	Test("Sniper limits: a stored value outside the list is shown as it is, and the menu marks nothing", function()
		WithWindow(function(env)
			Agio.Config.Set("sniperMaxPct", 75)
			Agio.Config.Set("sniperMaxCrowdLots", 7)
			env.root:Refresh()
			AssertEq(env.market._label:GetText(), "75%", "a stored 75 reads as 75%")
			AssertEq(env.crowd._label:GetText(), "7", "a stored 7 reads as 7")
			local marked = 0
			for _, row in ipairs(OpenMenu(env.market)) do
				if row._active then
					marked = marked + 1
				end
			end
			Theme.Menu.Hide()
			AssertEq(marked, 0, "no option of the menu is marked for a value outside it")
		end)
	end)

	Test("Sniper limits: a preference changed elsewhere (Configuración) updates the selects at once", function()
		WithWindow(function(env)
			Agio.Config.Set("sniperMaxPct", 60)
			AssertEq(env.market._active, 60, "the market select follows CONFIG_CHANGED")
			AssertEq(env.market._label:GetText(), "60%", "and shows the new value")
			Agio.Config.Set("sniperMaxCrowdLots", 10)
			AssertEq(env.crowd._label:GetText(), "10", "the crowd select follows CONFIG_CHANGED")
		end)
	end)

	Test("Sniper limits: the selects keep their place and width when the value changes", function()
		WithWindow(function(env)
			local widthAt, pointAt = {}, {}
			for _, value in ipairs({ 50, 90, 85 }) do
				Choose(env.market, value)
				widthAt[#widthAt + 1] = env.market:GetWidth()
				pointAt[#pointAt + 1] = env.market._points[1][1] .. env.market._points[1][3] .. env.market._points[1][4]
			end
			AssertEq(widthAt[1] == widthAt[2] and widthAt[2] == widthAt[3], true, "the market select keeps its width")
			AssertEq(pointAt[1] == pointAt[2] and pointAt[2] == pointAt[3], true, "and its place")
			AssertTrue(env.market:GetWidth() >= 110, "the select is 110 wide at least (.sel, the prototype's w 110)")

			local crowdWidth = {}
			for _, value in ipairs({ 0, 3, 10 }) do
				Choose(env.crowd, value)
				crowdWidth[#crowdWidth + 1] = env.crowd:GetWidth()
			end
			AssertEq(crowdWidth[1] == crowdWidth[2] and crowdWidth[2] == crowdWidth[3], true,
				"the crowd select keeps its width, as wide as its widest option ('Sin límite')")
			Theme.Menu.Hide()
		end)
	end)

	Test("Sniper limits: each market option takes its market colour in the closed select and in the menu", function()
		WithWindow(function(env)
			local recorded = env.market._label
			local values = { 50, 60, 70, 80, 85, 90 }
			for _, value in ipairs(values) do
				env.market:SetValue(value)
				AssertTrue(SameRGB(recorded._colour, MarketToken(value)),
					"the closed select of " .. value .. "% has the " .. MarketToken(value) .. " colour")
			end
			-- The menu: its rows take the colour each time they are drawn, so the last drawing is the one checked.
			local rows = OpenMenu(env.market)
			AssertEq(#rows, #values, "the menu draws one row per option")
			for i, value in ipairs(values) do
				AssertTrue(SameRGB(rows[i]._label._colour, MarketToken(value)), "the menu row " .. value .. "% has the " .. MarketToken(value) .. " colour")
			end
			Theme.Menu.Hide()
		end)
	end)

	Test("Sniper limits: the market colours follow a palette change, in the closed select and in the menu", function()
		WithWindow(function(env)
			local savedVariation = Agio.Config.Get("uiVariation")
			local ok, err = pcall(function()
				Agio.Config.Set("uiVariation", "noche")
				Theme.NotifyChange("uiVariation")
				local before = { Theme.Get("good") }
				env.market:SetValue(80)
				AssertTrue(SameRGB(env.market._label._colour, "good"), "the closed select takes the good colour of noche")

				Agio.Config.Set("uiVariation", "obsidiana")
				Theme.NotifyChange("uiVariation")
				local after = { Theme.Get("good") }
				AssertTrue(math.abs(before[1] - after[1]) > 0.001 or math.abs(before[2] - after[2]) > 0.001 or math.abs(before[3] - after[3]) > 0.001,
					"the two palettes have different good colours")
				AssertTrue(SameRGB(env.market._label._colour, "good"), "the closed select repaints with the new palette at once")
				local rows = OpenMenu(env.market)
				AssertTrue(#rows > 0, "the menu opens")
				AssertTrue(SameRGB(rows[1]._label._colour, "good"), "the menu takes the new palette")
				Theme.Menu.Hide()
			end)
			Agio.Config.Set("uiVariation", savedVariation)
			Theme.NotifyChange("uiVariation")
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("Sniper limits: the crowd option has no colour, the plain text colour in the box and in the menu", function()
		WithWindow(function(env)
			env.crowd:SetValue(10)
			AssertTrue(SameRGB(env.crowd._label._colour, "text"), "the crowd box is in the plain text colour")
			local rows = OpenMenu(env.crowd)
			AssertEq(#rows, 4, "the crowd menu draws its four rows")
			for i, row in ipairs(rows) do
				-- The marked option is in the accent colour, as every menu marks it; the others are in the plain text colour.
				local token = row._active and "acc" or "text"
				AssertTrue(SameRGB(row._label._colour, token), "the crowd row " .. tostring(env.crowd._items[i].id) .. " is in the " .. token .. " colour")
			end
			Theme.Menu.Hide()
		end)
	end)

	Test("Sniper limits: the labels follow the language, in Spanish and in English, in the box and in the menu", function()
		WithWindow(function(env)
			env.crowd:SetValue(0)
			AssertEq(env.crowd._label:GetText(), "Sin límite", "Spanish: no limit")
			local rows = OpenMenu(env.crowd)
			AssertEq(rows[1]._label:GetText(), "Sin límite", "Spanish: the first option of the menu")
			Theme.Menu.Hide()

			local savedLanguage = Agio.Config.Get("uiLanguage")
			local ok, err = pcall(function()
				Agio.Config.Set("uiLanguage", "en")
				AssertEq(env.crowd._label:GetText(), "No limit", "English: the box follows the language")
				AssertEq(env.crowd._items[1].label(), "No limit", "English: the option follows the language")
				local englishRows = OpenMenu(env.crowd)
				AssertEq(englishRows[1]._label:GetText(), "No limit", "English: the menu follows the language")
				Theme.Menu.Hide()
				AssertEq(env.market._label:GetText(), "80%", "the market labels keep their %")
			end)
			Agio.Config.Set("uiLanguage", savedLanguage)
			if not ok then
				error(err, 0)
			end
		end)
	end)
end
