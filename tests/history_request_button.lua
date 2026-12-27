-- Offline tests for the "Request history" button of the item chart (Agio_AH/UI/SideChartPanel.lua): pressing it marks
-- the item requested for good (the button stays marked, nothing unmarks it); its status text "Historial pedido · disponible
-- tras /reload" shows while the request waits for the next /reload (this session has no pricebook history of the item) and
-- hides once the session has it; selecting an item counts a view day for the history request list. The labels are i18n
-- keys (es and en). Loaded by tests/run.lua after SideChartPanel and the history request list:
--   assert(loadfile("../tests/history_request_button.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and Agio table the tests replace is restored, also when a test fails.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(Agio.UI and Agio.UI.SideChartPanel, "history_request_button: Agio_AH/UI/SideChartPanel.lua must load first")

	local ITEM_ID = 880300
	local ITEM = { key = "i:880300", id = ITEM_ID, name = "Piedra de prueba", quality = 1, icon = "" }

	-- Runs fn with GetLocale returning the given locale, the way the client reports it.
	local function WithLocale(locale, fn)
		local previous = _G.GetLocale
		_G.GetLocale = function() return locale end
		local ok, err = pcall(fn)
		_G.GetLocale = previous
		if not ok then
			error(err, 0)
		end
	end

	-- Replaces globals and Agio fields for fn, then restores them (also when fn fails).
	local function WithStubs(globals, fields, fn)
		local savedGlobals, savedFields = {}, {}
		for key, value in pairs(globals) do
			savedGlobals[key] = rawget(_G, key)
			_G[key] = value
		end
		for i = 1, #fields do
			savedFields[i] = fields[i].tbl[fields[i].key]
			fields[i].tbl[fields[i].key] = fields[i].value
		end
		local ok, result = pcall(fn)
		for i = #fields, 1, -1 do
			fields[i].tbl[fields[i].key] = savedFields[i]
		end
		for key in pairs(globals) do
			_G[key] = savedGlobals[key]
		end
		if not ok then
			error(result, 0)
		end
		return result
	end

	-- A frame tree that records children, text, shown state and the click handler of a button.
	local NewWidget
	local Methods = {}
	local Widget = {}
	function Methods:GetParent() return self.__parent end
	function Methods:GetFrameLevel() return self.__level end
	function Methods:SetFrameLevel(level) self.__level = level or 0 end
	function Methods:CreateTexture(_, layer) return NewWidget("Texture", layer, self) end
	function Methods:CreateMaskTexture(_, layer) return NewWidget("Texture", layer, self) end
	function Methods:CreateFontString(_, layer) return NewWidget("FontString", layer, self) end
	function Methods:SetScript(event, fn) self.__scripts[event] = fn end
	function Methods:Show() self.__shown = true end
	function Methods:Hide() self.__shown = false end
	function Methods:IsShown() return self.__shown == true end
	function Methods:SetShown(shown) self.__shown = shown and true or false end
	function Methods:SetText(text) self.__text = tostring(text or "") end
	function Methods:GetText() return self.__text end
	function Methods:SetHeight(height) self.__h = height or 0 end
	function Methods:GetHeight() return self.__h end
	function Methods:GetWidth() return self.__w or 0 end
	function Methods:SetWidth(width) self.__w = width or 0 end

	Widget.__index = function(self, key)
		local method = Methods[key]
		if method then
			return method
		end
		if type(key) == "string" and key:match("^%u") then
			return function() end
		end
		return nil
	end

	function NewWidget(kind, layer, parent)
		local w = setmetatable({
			__kind = kind, __layer = layer, __parent = parent, __shown = true, __text = "",
			__w = 0, __h = 0, __scripts = {}, __children = {},
			__level = (type(parent) == "table" and type(parent.__level) == "number") and (parent.__level + 1) or 1,
		}, Widget)
		if type(parent) == "table" and parent.__children then
			parent.__children[#parent.__children + 1] = w
		end
		return w
	end

	-- The active state of each button as the panel last set it (the test reads the request button's state from it).
	local activeState = {}
	local ThemeStub = {
		Paint = function() end,
		CreateText = function(parent, role, size)
			local w = NewWidget("FontString", nil, parent)
			w.__role, w.__size = role, size
			return w
		end,
		Button = {
			Create = function(parent, opts)
				local b = NewWidget("Button", nil, parent)
				b.__label = type(opts) == "table" and opts.text or opts
				b.__onClick = type(opts) == "table" and opts.onClick or nil
				return b
			end,
		},
		Token = function() return { 0.4, 0.6, 1, 1 } end,
		SetButtonActive = function(btn, active)
			activeState[btn] = active and true or false
		end,
		QualityColor = function() return 1, 1, 1 end,
		OnFontsChanged = function() end,
	}

	local function BuildPanel()
		return WithStubs({
			CreateFrame = function(_, _, parent) return NewWidget("Frame", nil, parent) end,
			C_Timer = { After = function() end },
			GetItemIcon = function() return 111 end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
			{
				tbl = Agio.UI, key = "ChartWidget",
				value = { Create = function(parent) return NewWidget("Frame", nil, parent) end },
			},
		}, function()
			return Agio.UI.SideChartPanel.Create(NewWidget("Frame"))
		end)
	end

	-- The request row is the frame of the panel that holds a button.
	-- The panel scrolls its content, so the row can sit at any depth: walk every descendant.
	local function RequestRow(panel)
		local want = Agio.Strings.T("ah", "chart_request_btn")
		local function Walk(frame)
			for _, child in ipairs(frame.__children or {}) do
				for _, grand in ipairs(child.__children or {}) do
					if grand.__kind == "Button" and grand.__label == want then
						return child, grand
					end
				end
				local row, btn = Walk(child)
				if row then
					return row, btn
				end
			end
		end
		local row, btn = Walk(panel)
		if row then
			return row, btn
		end
		error("history_request_button: the request row is missing")
	end

	-- The status text of the request row (the FontString the panel writes the waiting message to).
	local function StatusText(row)
		for _, child in ipairs(row.__children) do
			if child.__kind == "FontString" then
				return child
			end
		end
		error("history_request_button: the status text is missing")
	end

	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.History365.ResetLRU()
		_G.AgioHistoryStore = nil
		Agio.MarketProvider.ResetForTests()
		TestPricebookHistory.Clear(TestAddonNs)
		-- The request row is shown only with Agio Sync active.
		_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
	end

	Test("Request history: the button is marked once pressed, and nothing unmarks it", function()
		Fresh()
		WithLocale("esES", function()
			local panel = BuildPanel()
			panel:SetItem(ITEM)
			local row, button = RequestRow(panel)
			AssertEq(activeState[button], false, "not requested at first")
			button.__onClick()
			AssertEq(Agio.HistoryWanted.IsRequested(ITEM.key), true, "the press records the request")
			AssertEq(activeState[button], true, "the button is marked")
			button.__onClick()
			AssertEq(activeState[button], true, "a second press keeps the mark: there is no unmark")
			AssertEq(Agio.HistoryWanted.IsRequested(ITEM.key), true, "the request stays in the list")
			AssertEq(row.__shown, true, "the row shows with the item")
		end)
	end)

	Test("Request history: the status text shows while the request waits for the next /reload, then hides once history is in", function()
		Fresh()
		WithLocale("esES", function()
			local panel = BuildPanel()
			panel:SetItem(ITEM)
			local row, button = RequestRow(panel)
			local status = StatusText(row)
			AssertEq(status.__shown, false, "no status before the request")
			button.__onClick()
			AssertEq(status.__shown, true, "the status shows after the request")
			AssertEq(status.__text, "Historial pedido · disponible tras /reload", "the status text, in Spanish")

			local today = Agio.HistoryStore.TodayKey()
			TestPricebookHistory.Set(TestAddonNs, { [ITEM_ID] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } })
			panel:Refresh()
			AssertEq(Agio.PriceEngine.HasPricebookHistory(ITEM.key), true, "the session has the history now")
			AssertEq(status.__shown, false, "the status hides once the session has the history")
			AssertEq(activeState[button], true, "the mark stays")
			TestPricebookHistory.Clear(TestAddonNs)
		end)
	end)

	Test("Request history: the status text is in English for an English client", function()
		Fresh()
		WithLocale("enUS", function()
			local panel = BuildPanel()
			panel:SetItem(ITEM)
			local row, button = RequestRow(panel)
			button.__onClick()
			AssertEq(StatusText(row).__text, "History requested · available after /reload", "the status text, in English")
			AssertEq(button.__label, "Request history", "the button label, in English")
		end)
	end)

	Test("Request history: selecting an item counts a view day for the request list, a second select the same day does not", function()
		Fresh()
		WithLocale("esES", function()
			local panel = BuildPanel()
			panel:SetItem(ITEM)
			panel:SetItem(ITEM)
			local today = Agio.HistoryStore.TodayKey()
			AssertEq(Agio.HistoryWanted.CountViewDays(Agio.db.viewedDays[ITEM.key], today), 1, "one distinct view day")
		end)
	end)

	Test("Request history: without an item the row is hidden and nothing is requested", function()
		Fresh()
		WithLocale("esES", function()
			local panel = BuildPanel()
			local row = RequestRow(panel)
			AssertEq(row.__shown, false, "the row is hidden without an item")
			AssertEq(Agio.HistoryWanted.IsRequested(ITEM.key), false, "nothing is requested")
		end)
	end)

	Test("PriceEngine.HasPricebookHistory: true only for an item with a point of the active series", function()
		Fresh()
		local today = Agio.HistoryStore.TodayKey()
		AssertEq(Agio.PriceEngine.HasPricebookHistory(ITEM.key), false, "no history: false")
		TestPricebookHistory.Set(TestAddonNs, { [ITEM_ID] = { daily = { { key = today, lowest = 1000, typical = 1100 } } } })
		AssertEq(Agio.PriceEngine.HasPricebookHistory(ITEM.key), true, "a point of the item: true")
		AssertEq(Agio.PriceEngine.HasPricebookHistory("i:880301"), false, "another item: false")
		TestPricebookHistory.Clear(TestAddonNs)
	end)

	Test("Request history: a tooltip shown for an item with lines counts a view day", function()
		Fresh()
		Agio.History365.RecordSnapshot("i:880302", 9000, 10000, 9500, Agio.HistoryStore.TodayKey())
		local tip = { lines = {} }
		function tip:AddLine(text)
			self.lines[#self.lines + 1] = { left = text }
		end
		function tip:AddDoubleLine(left, right)
			self.lines[#self.lines + 1] = { left = left, right = right }
		end
		function tip:HookScript() end
		-- The decorator decorates the game tooltip only: the stand-in is put in its place for this test.
		local previous = _G.GameTooltip
		_G.GameTooltip = tip
		local ok, err = pcall(Agio.MODULES.ItemTooltip.DecorateForTests, tip, { id = 880302 })
		_G.GameTooltip = previous
		AssertTrue(ok, "the decorator runs: " .. tostring(err))
		AssertTrue(#tip.lines > 0, "the tooltip has Agio lines")
		local days = Agio.db.viewedDays and Agio.db.viewedDays["i:880302"]
		AssertEq(days ~= nil and Agio.HistoryWanted.CountViewDays(days, Agio.HistoryStore.TodayKey()), 1, "the tooltip view is one view day")
	end)
end
