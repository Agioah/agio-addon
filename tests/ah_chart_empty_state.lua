-- Offline behaviour tests for the Auction House chart panel's empty state (Agio_AH/UI/SideChartPanel.lua):
-- without a selected item the panel stays shown and draws only the shared message (same role and size as the offers
-- empty state, scalable through Theme.CreateText); selecting an item restores every content part; clearing the
-- selection shows the message again. The message follows the client language (es / en).
-- Loaded by tests/run.lua after SideChartPanel:
--   assert(loadfile("../tests/ah_chart_empty_state.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and Agio table the tests replace is restored, also when a test fails.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(Agio.UI and Agio.UI.SideChartPanel, "ah_chart_empty_state: Agio_AH/UI/SideChartPanel.lua must load first")

	local ES_TEXT = "Selecciona un objeto para ver su historial de precios"
	local EN_TEXT = "Select an item to see its price history"
	local ITEM = { key = "test:empty-state", id = 5, name = "Piedra férrea", quality = 1, icon = "" }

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

	-- ---------------------------------------------------------------------------
	-- Widget stub: a frame tree with the visibility and text the panel reads back. Every widget records its
	-- children, so a test can count what the panel shows.
	-- ---------------------------------------------------------------------------
	local NewWidget
	local Methods = {}
	local Widget = {}

	function Methods:GetParent() return self.__parent end
	function Methods:GetFrameLevel() return self.__level end
	function Methods:SetFrameLevel(level) self.__level = level or 0 end
	function Methods:GetDrawLayer() return self.__layer, 0 end
	function Methods:SetAlpha(alpha) self.__alpha = alpha or 1 end
	function Methods:GetAlpha() return self.__alpha end
	function Methods:SetTexture(tex)
		self.__texture = (tex ~= nil and tex ~= "" and tex ~= 0) and tex or nil
	end
	function Methods:GetTexture() return self.__texture end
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
	function Methods:SetSize(width, height) self.__w, self.__h = width or 0, height or 0 end
	function Methods:SetWidth(width) self.__w = width or 0 end
	function Methods:SetHeight(height) self.__h = height or 0 end
	function Methods:GetWidth() return self.__w end
	function Methods:GetHeight() return self.__h end

	-- Every other WoW widget method (SetPoint, SetJustifyH, SetData, GetStringWidth, ...) is a no-op.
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
			__w = 0, __h = 0, __alpha = 1, __texture = nil, __scripts = {}, __children = {},
			__level = (type(parent) == "table" and type(parent.__level) == "number") and (parent.__level + 1) or 1,
		}, Widget)
		if type(parent) == "table" and parent.__children then
			parent.__children[#parent.__children + 1] = w
		end
		return w
	end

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
		Token = function(name)
			if name == "good" then return { 0.047, 0.824, 0.616, 1 } end
			if name == "dim" then return { 1, 1, 1, 0.5 } end
			if name == "houseHorde" then return { 0.8157, 0.2627, 0.2275, 1 } end
			if name == "houseAlliance" then return { 0.2471, 0.4706, 0.8784, 1 } end
			if name == "houseNeutral" then return { 0.8784, 0.6549, 0.1804, 1 } end
			return { 0.4, 0.6, 1, 1 }
		end,
		SetButtonActive = function() end,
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

	-- The one message label of the panel: the dim 11 text, the role and size of the offers empty state.
	local function MessageLabel(panel)
		local found = nil
		for _, child in ipairs(panel.__children) do
			if child.__role == "dim" and child.__size == 11 then
				AssertTrue(found == nil, "the panel has exactly one dim 11 message label")
				found = child
			end
		end
		AssertTrue(found ~= nil, "the panel has a dim 11 message label")
		return found
	end

	local function ShownChildren(panel)
		local count = 0
		for _, child in ipairs(panel.__children) do
			if child:IsShown() then
				count = count + 1
			end
		end
		return count
	end

	Test("ah chart empty state: without a selection the panel stays shown and draws only the icon and the message (es)", function()
		WithLocale("esES", function()
			local panel = BuildPanel()
			local label = MessageLabel(panel)
			AssertTrue(not panel:HasItem(), "no item is selected")
			AssertTrue(panel:IsShown(), "the panel stays shown: its tab decides the column")
			AssertTrue(label:IsShown(), "the message is shown")
			AssertEq(label:GetText(), ES_TEXT, "the shared Spanish message")
			AssertEq(ShownChildren(panel), 2,
				"only the chart icon and the message are shown: the scroll area that holds the header, the chart and the stats is hidden")
		end)
	end)

	Test("ah chart empty state: the message follows the client language (en)", function()
		local panel
		WithLocale("esES", function() panel = BuildPanel() end)
		WithLocale("enUS", function() panel:Refresh() end)
		AssertEq(MessageLabel(panel):GetText(), EN_TEXT, "the English message after a refresh in an English client")
	end)

	Test("ah chart empty state: selecting an item hides the message and the icon and shows every content part again", function()
		-- Agio Sync is present for this test: the house row is one of the content parts, and it exists only with Sync.
		_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
		WithLocale("esES", function()
			local panel = BuildPanel()
			local label = MessageLabel(panel)
			panel:SetItem(ITEM)
			AssertTrue(panel:HasItem(), "the item is selected")
			AssertTrue(not label:IsShown(), "the message is hidden")
			-- Only the message and the empty icon stay hidden: the scroll area holds every content part (header, period, chart,
			-- legend, house prices, stats, metric tiles and the NPC line), and the neutral stats block is inside it.
			AssertEq(ShownChildren(panel), #panel.__children - 2,
				"every content part is shown again: the scroll area holds the header, the chart, the house prices and the stats")
		end)
	end)

	Test("ah chart empty state: clearing the selection shows the message and hides the content again", function()
		WithLocale("esES", function()
			local panel = BuildPanel()
			local label = MessageLabel(panel)
			panel:SetItem(ITEM)
			panel:SetItem(nil)
			AssertTrue(not panel:HasItem(), "no item is selected any more")
			AssertTrue(panel:IsShown(), "the panel stays shown")
			AssertTrue(label:IsShown(), "the message is shown again")
			AssertEq(label:GetText(), ES_TEXT, "the same message")
			AssertEq(ShownChildren(panel), 2, "the content is hidden again: only the icon and the message")
		end)
	end)

	Test("ah price panel: the minimal period picker marks ranges without history and toasts when chosen", function()
		local Say = function(key, ...) return Agio.Strings.T("ah", key, ...) end
		WithLocale("esES", function()
			local savedPD = Agio.Config.Get("priceDownload")
			local savedNotify = Agio.Kit.Notify
			local savedOpen = Agio.AH.GetOpenHouse
			local toasts = {}
			Agio.Config.Set("priceDownload", {
				historyRange = "30D", historyItems = "own",
				houses = { neutral = true, other = false },
			})
			Agio.Kit.Notify = function(message, kind)
				toasts[#toasts + 1] = { message = message, kind = kind }
			end
			Agio.AH.GetOpenHouse = function() return "faction" end
			local ok, err = pcall(function()
				local panel = BuildPanel()
				panel:SetItem(ITEM)
				local picker, items = panel:GetRangePicker()
				AssertTrue(picker ~= nil, "the panel has the minimal period picker")
				AssertEq(#items, 6, "the six ranges are in the menu")
				AssertEq(items[1].id, "1D", "1D first")
				AssertEq(items[6].id, "90D", "90D last")
				AssertEq(items[1].label, Say("range_1d"), "the menu label is Ultimo dia")
				AssertEq(items[6].label, Say("range_90d"), "the menu label is Ultimos 90 dias")
				AssertEq(picker._label:GetText(), Say("range_30d"), "the picker shows the range")
				AssertEq(picker._tooltip, Say("range_change_tip"), "the picker tooltip")
				AssertEq(picker._opts.header, Say("range_period"), "the menu header")
				AssertEq(items[4].key, nil, "30D is downloaded")
				AssertEq(items[6].key, Say("range_no_history"), "90D is marked Sin historial")
				AssertEq(items[5].key, Say("range_no_history"), "60D is marked Sin historial too")

				panel:ChooseRangeForTests("90D")
				AssertEq(#toasts, 1, "choosing a range without history shows one toast")
				AssertEq(toasts[1].kind, "info", "the toast is informational")
				AssertTrue(toasts[1].message:find(Say("range_90d"), 1, true) ~= nil, "the toast names the range")
				AssertTrue(toasts[1].message:find(Say("chart_range_not_downloaded"), 1, true) ~= nil,
					"the toast says where to enable the history")
				AssertEq(picker._active, "30D", "the chosen range stays 30D")
				AssertEq(picker._label:GetText(), Say("range_30d"), "the picker label stays 30D")

				panel:ChooseRangeForTests("7D")
				AssertEq(#toasts, 1, "a downloaded range shows no toast")
				AssertEq(picker._active, "7D", "the range changes to 7D")
				AssertEq(picker._label:GetText(), Say("range_7d"), "the picker label follows the range")

				Agio.Config.Set("priceDownload", { historyRange = "7D", historyItems = "own",
					houses = { neutral = true, other = false } })
				panel:Refresh()
				AssertEq(items[2].key, nil, "7D is downloaded with historyRange 7D")
				AssertEq(items[4].key, Say("range_no_history"), "30D is Sin historial with historyRange 7D")
			end)
			Agio.Config.Set("priceDownload", savedPD)
			Agio.Kit.Notify = savedNotify
			Agio.AH.GetOpenHouse = savedOpen
			if not ok then error(err, 0) end
		end)
	end)

	Test("ah price panel: no row of range buttons, compact metric row and tight boxes", function()
		local fh = assert(io.open("Agio_AH/UI/SideChartPanel.lua", "rb"))
		local src = (fh:read("*a"):gsub("\r\n", "\n"))
		fh:close()
		AssertEq(src:find("Theme.Button.Create(rangeBar", 1, true), nil, "no row of range buttons on the range bar")
		AssertTrue(src:find("CreateMinimalPicker(rangeBar", 1, true) ~= nil, "the chart period uses the minimal picker")
		AssertTrue(src:find("local METRIC_H = 40", 1, true) ~= nil, "the metric boxes are compact (40 px)")
		AssertTrue(src:find("local METRIC_GAP = 4", 1, true) ~= nil, "the three metric boxes share one row")
		AssertTrue(src:find("local CARD_ROW_GAP = 1", 1, true) ~= nil, "the stat rows are tight")
		local function Says(key, en)
			local s = Agio.Strings.Entry("ah", key)
			AssertTrue(type(s) == "table" and s.es ~= nil and s.en ~= nil, key .. " has es and en")
			if en ~= nil then AssertEq(s.en, en, key .. " English text") end
		end
		Says("metric_hist_market", "HISTORICAL")
		Says("metric_demand_day", "SALES/DAY")
		Says("metric_demand_hour", "SALES/H")
		Says("range_period", "Period")
		Says("range_change_tip", "Change the period")
		Says("range_no_history", "No history")
		Says("range_1d", "Last day")
		Says("range_90d", "Last 90 days")
	end)
end
