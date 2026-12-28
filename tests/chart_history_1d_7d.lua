-- Offline tests for:
--   1. PriceEngine.GetSeries in 1D/7D without Agio_History loaded + Full Scan storing hourly market points + Ensure load/redraw.
--   2. Horizontal reference line for Histórico when longTerm comes from pricebook_active (< 2 curve points) vs normal curve.
--   3. Clickable transparent legend (Mínimo, Mercado, Histórico) with alpha feedback and visible-only Y-range rescaling.
--   4. ChartWidget with no left Y-axis price labels and symmetric PLOT_PAD_L = 8.
--   5. IsHistoryAllItems() hiding "Pedir historial" in SideChartPanel.
--   7. Daily ranges (14D to 90D): every day has a historical average (stored, else the 60-day median) in SideChartPanel.
-- Loaded by tests/run.lua after SideChartPanel, ChartWidget, History365, and AuctionScanner.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PE = Agio.PriceEngine
	local H = Agio.History365
	local S = Agio.AuctionScanner
	local ChartWidget = Agio.UI.ChartWidget
	local SideChart = Agio.UI.SideChartPanel

	assert(PE and H and S and ChartWidget and SideChart, "chart_history_1d_7d: required modules must load first")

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

	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		_G.AgioHistoryStore = nil
		H.ResetLRU()
		S.ResetForTests()
		Agio.MarketProvider.ResetForTests()
		TestPricebook.Clear(TestAddonNs)
		TestPricebookHistory.Clear(TestAddonNs)
	end

	-- Stub widget tree capturing lines, points, texts, alpha, and clicks for ChartWidget & SideChartPanel tests.
	local function MakeWidgetHarness()
		local NewWidget
		local Methods = {}
		local Widget = {}

		function Methods:GetParent() return self.__parent end
		function Methods:GetFrameLevel() return self.__level end
		function Methods:SetFrameLevel(level) self.__level = level or 0 end
		function Methods:CreateTexture(_, layer) return NewWidget("Texture", layer, self) end
		function Methods:CreateMaskTexture(_, layer) return NewWidget("Texture", layer, self) end
		function Methods:CreateFontString(_, layer) return NewWidget("FontString", layer, self) end
		function Methods:CreateLine()
			local ln = NewWidget("Line", nil, self)
			ln.SetStartPoint = function(s, _, _, x, y) s.__sx, s.__sy = x, y end
			ln.SetEndPoint = function(s, _, _, x, y) s.__ex, s.__ey = x, y end
			ln.SetThickness = function(s, th) s.__thickness = th end
			ln.SetVertexColor = function(s, r, g, b, a) s.__rgba = { r, g, b, a } end
			ln.SetTexture = function() return true end
			self.__lines = self.__lines or {}
			self.__lines[#self.__lines + 1] = ln
			return ln
		end
		function Methods:SetScript(event, fn) self.__scripts[event] = fn end
		function Methods:GetScript(event) return self.__scripts[event] end
		function Methods:Show() self.__shown = true end
		function Methods:Hide() self.__shown = false end
		function Methods:IsShown() return self.__shown == true end
		function Methods:SetShown(shown) self.__shown = shown and true or false end
		function Methods:SetText(text) self.__text = tostring(text or "") end
		function Methods:GetText() return self.__text end
		function Methods:SetAlpha(alpha) self.__alpha = alpha end
		function Methods:GetAlpha() return self.__alpha end
		function Methods:SetWidth(w) self.__w = w or 0 end
		function Methods:SetHeight(h) self.__h = h or 0 end
		function Methods:SetSize(w, h) self.__w, self.__h = w or 0, h or 0 end
		function Methods:GetWidth() return self.__w or 0 end
		function Methods:GetHeight() return self.__h or 0 end
		function Methods:GetStringWidth() return #self.__text * 6 end
		function Methods:GetStringHeight() return 10 end
		function Methods:ClearAllPoints() self.__points = {} end
		function Methods:SetPoint(point, a, b, c, d)
			local rel, relPoint, x, y = a, b, c, d
			if a == nil or type(a) == "number" then
				rel, relPoint, x, y = nil, nil, a, b
			end
			self.__points[#self.__points + 1] = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
		end
		function Methods:GetPoints() return self.__points end

		Widget.__index = function(self, key)
			local m = Methods[key]
			if m then return m end
			if type(key) == "string" and key:match("^%u") then
				return function() end
			end
			return nil
		end

		function NewWidget(kind, layer, parent)
			local w = setmetatable({
				__kind = kind, __layer = layer, __parent = parent, __shown = true, __text = "",
				__w = 400, __h = 200, __alpha = 1, __scripts = {}, __children = {}, __points = {},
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
				local fs = NewWidget("FontString", nil, parent)
				fs.__role, fs.__size = role, size
				return fs
			end,
			Button = {
				Create = function(parent, opts)
					local b = NewWidget("Button", nil, parent)
					b.__label = type(opts) == "table" and opts.text or opts
					b.__onClick = type(opts) == "table" and opts.onClick or nil
					b:SetSize((type(opts) == "table" and opts.width) or 60, (type(opts) == "table" and opts.height) or 20)
					return b
				end,
			},
			Token = function(name)
				if name == "good" then return { 0.05, 0.82, 0.62, 1 } end
				return { 0.4, 0.6, 1, 1 }
			end,
			SetButtonActive = function(btn, active) btn.__active = active and true or false end,
			QualityColor = function() return 1, 1, 1 end,
			OnChange = function() end,
			OnFontsChanged = function() end,
		}

		return NewWidget, ThemeStub
	end

	-- -------------------------------------------------------------------------
	-- 1. GetSeries 1D/7D without Agio_History + Full Scan hourly storage
	-- -------------------------------------------------------------------------
	Test("GetSeries 1D/7D: serves pricebook_history points even when Agio_History is not loaded", function()
		Fresh()
		local today = Agio.HistoryStore.TodayKey()
		local hour = Agio.HistoryStore.HourKey()
		TestPricebookHistory.Set(TestAddonNs, {
			[88101] = {
				hourly = {
					{ key = hour - 30, typical = 900 }, -- only in 7D
					{ key = hour - 3, typical = 1100 },
					{ key = hour - 1, typical = 1250 },
				},
				daily = {
					{ key = today - 2, lowest = 800, typical = 950 },
					{ key = today - 1, lowest = 850, typical = 1000 },
				},
			},
		})

		local savedHistory = Agio.History365
		Agio.History365 = nil
		local ok, err = pcall(function()
			AssertEq(Agio.HistoryStore.IsLoaded(), false, "Agio_History is unloaded")

			-- 1D: 24 hourly slots, now-23 .. now (slot i is the hour now-24+i); the hour now-30 is outside, the others are readings.
			local s1d = PE.GetSeries("i:88101", "1D", today, hour)
			AssertEq(#s1d, 24, "1D is 24 hourly slots")
			AssertEq(s1d[21].typical, 1100, "1D keeps hour now-3 at slot 21")
			AssertEq(s1d[23].typical, 1250, "1D keeps hour now-1 at slot 23")
			AssertEq(s1d[22].typical, nil, "an hour with no sample is a gap, not an invented value")
			AssertEq(s1d[24].typical, nil, "the current hour has no sample: a gap")
			AssertTrue(s1d[1].axisLabel == nil, "1D has no axisLabel")

			-- 7D: 28 six-hour buckets; the three readings land in two or three of them, hour now-30 in the oldest.
			local s7d = PE.GetSeries("i:88101", "7D", today, hour)
			AssertEq(#s7d, 28, "7D is 28 six-hour buckets")
			local v7 = {}
			for _, pt in ipairs(s7d) do
				if pt.typical ~= nil then
					v7[#v7 + 1] = pt
				end
			end
			AssertTrue(#v7 == 2 or #v7 == 3, "7D holds the readings of two or three buckets")
			AssertEq(v7[1].typical, 900, "7D keeps the older hourly point in its bucket")
			AssertTrue(type(s7d[28].axisLabel) == "string" and s7d[28].axisLabel ~= "", "7D carries axisLabel")

			local s30d = PE.GetSeries("i:88101", "30D", today, hour)
			AssertEq(#s30d, 2, "30D returns daily points from pricebook_history without History365")
			AssertEq(s30d[1].lowest, 800, "30D lowest")
			AssertEq(s30d[2].typical, 1000, "30D typical")
		end)
		Agio.History365 = savedHistory
		TestPricebookHistory.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)

	Test("Full Scan: stores hourly market point from provider for relevant items (schema 4)", function()
		Fresh()
		local stamp = Agio.HistoryStore.HourKey() * 3600 + 600
		local today = Agio.HistoryStore.TodayKey(stamp)
		local hour = Agio.HistoryStore.HourKey(stamp)

		TestPricebook.Set(TestAddonNs, {
			[88102] = { lowest = 2100, typical = 2500 },
			[88103] = { lowest = 500, typical = 700 },
		})

		-- Only 88102 is relevant; 88103 is not.
		Agio.HistoryStore.RegisterRelevanceRule("tests", function(key)
			return key == "i:88102"
		end)
		Agio.HistoryStore.InvalidateRelevance()

		Agio.AH.Gate.SetStateForTests(true, false)
		local ok, err = pcall(function()
			local res = S.ProcessReplicateItemsForTests({
				{ itemID = 88102, count = 1, buyoutPrice = 2000 },
				{ itemID = 88103, count = 1, buyoutPrice = 450 },
			}, stamp)
			AssertEq(res.ok, true, "full scan completes")

			local recs88102 = H.ReadRecords("hourly", "us.normal.horde", "i:88102")
			AssertEq(Agio.HistoryCodec.UnpackMarket(recs88102[hour]), 2500, "relevant item gets hourly market point from provider")

			local s1d = PE.GetSeries("i:88102", "1D", today, hour)
			AssertEq(#s1d, 24, "1D series is the 24 hourly slots")
			AssertEq(s1d[24].typical, 2500, "the current hour carries the Full Scan market price")
			AssertEq(s1d[24].lowest, nil, "schema 4 hourly point keeps market only")

			local latest = Agio.PriceLatest.Get("i:88102")
			AssertEq(latest.lowest, 2000, "daily scan lowest is stored")
			AssertEq(latest.typical, nil, "daily scan record still does not invent/overwrite market")

			local recs88103 = H.ReadRecords("hourly", "us.normal.horde", "i:88103")
			AssertEq(next(recs88103), nil, "non-relevant item stores no hourly history")
		end)

		Agio.AH.Gate.SetStateForTests(false, false)
		Agio.HistoryStore.RegisterRelevanceRule("tests", function() return true end)
		Agio.HistoryStore.InvalidateRelevance()
		TestPricebook.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)

	Test("SideChartPanel: ensures Agio_History load on draw and redraws when loaded", function()
		Fresh()
		local NewWidget, ThemeStub = MakeWidgetHarness()
		local savedHistory = Agio.History365
		local ensured = 0
		local setDataCalls = 0
		local chartSpy = {
			Create = function(parent)
				local w = NewWidget("Frame", nil, parent)
				w.SetData = function(_, pts) setDataCalls = setDataCalls + 1; w.__lastSeries = pts end
				return w
			end,
		}

		WithStubs({
			CreateFrame = function(_, _, parent) return NewWidget("Frame", nil, parent) end,
			C_Timer = nil,
			C_AddOns = {
				LoadAddOn = function()
					ensured = ensured + 1
					Agio.History365 = savedHistory
					return true
				end,
			},
			GetItemIcon = function() return 111 end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
			{ tbl = Agio.UI, key = "ChartWidget", value = chartSpy },
		}, function()
			Agio.History365 = nil
			local panel = SideChart.Create(NewWidget("Frame"))
			panel:SetItem({ key = "i:88104", id = 88104, name = "Mineral", quality = 1, icon = "" })
			AssertEq(ensured, 1, "Agio_History loaded on demand from chart draw")
			AssertTrue(Agio.HistoryStore.IsLoaded(), "History365 is now loaded")
			AssertTrue(setDataCalls >= 1, "chart drew after loading History365")
		end)
		Agio.History365 = savedHistory
	end)

	-- -------------------------------------------------------------------------
	-- 2, 3, 4. ChartWidget: no left Y labels, PLOT_PAD_L=8, longTerm ref line,
	--          clickable legend & rescaling bounds to visible series
	-- -------------------------------------------------------------------------
	Test("ChartWidget: removes left Y labels (PLOT_PAD_L = 8) and draws horizontal longTerm reference line", function()
		Fresh()
		local NewWidget, ThemeStub = MakeWidgetHarness()
		local chart, plot, createdTexts
		createdTexts = {}
		local themeSpy = setmetatable({
			CreateText = function(parent, role, size)
				local fs = ThemeStub.CreateText(parent, role, size)
				createdTexts[#createdTexts + 1] = fs
				return fs
			end,
		}, { __index = setmetatable(ThemeStub, { __index = Agio.Theme }) })

		local createdFrames = 0
		WithStubs({
			CreateFrame = function(_, _, parent)
				local f = NewWidget("Frame", nil, parent)
				createdFrames = createdFrames + 1
				if createdFrames == 2 then plot = f end
				return f
			end,
		}, {
			{ tbl = Agio, key = "Theme", value = themeSpy },
		}, function()
			chart = ChartWidget.Create(NewWidget("Frame"))
			-- Plot TOPLEFT x-offset is 8 (symmetric to PLOT_PAD_R = 8)
			local topLeft = plot.__points[1]
			AssertEq(topLeft.x, 8, "PLOT_PAD_L is reduced to 8")

			-- Only 3 X-axis labels + 1 empty label + 4 tooltip rows = 8 FontStrings (no 3 Y-axis labels)
			AssertEq(#createdTexts, 8, "no left Y-axis price labels created")

			-- < 2 longTerm points, with longTermRef = 4000 -> draws horizontal reference line
			chart:SetData({
				{ label = "-2d", lowest = 1000, typical = 1200 },
				{ label = "-1d", lowest = 1100, typical = 1300 },
			}, nil, { longTermRef = 4000 })

			local visibleLines = {}
			for _, ln in ipairs(plot.__lines or {}) do
				if ln:IsShown() then
					visibleLines[#visibleLines + 1] = ln
				end
			end
			-- 1 segment for horizontal longTermRef + 1 for typical + 1 for lowest = 3 lines
			AssertEq(#visibleLines, 3, "draws horizontal reference line plus typical and lowest")
			local refLine = visibleLines[1]
			AssertEq(refLine.__sx, 0, "reference line starts at plot left (0)")
			AssertEq(refLine.__ex, 400 - 16, "reference line spans full plot width (w - 8 - 8)")
			AssertEq(refLine.__sy, refLine.__ey, "reference line is horizontal")

			-- >= 2 longTerm points -> draws normal daily curve instead of reference line
			chart:SetData({
				{ label = "-3d", lowest = 1000, typical = 1200, longTerm = 2000 },
				{ label = "-2d", lowest = 1100, typical = 1300, longTerm = 2400 },
				{ label = "-1d", lowest = 1150, typical = 1350, longTerm = 2100 },
			}, nil, { longTermRef = 4000 })
			-- A new data identity starts the reveal (Agio.Motion): the lines are checked once it has completed.
			Agio.Motion.TickForTests(2)
			local curvedCount = 0
			for _, ln in ipairs(plot.__lines or {}) do
				if ln:IsShown() then curvedCount = curvedCount + 1 end
			end
			AssertTrue(curvedCount > 3, "with >= 2 longTerm points, draws normal smooth curve")
		end)
	end)

	Test("ChartWidget + SideChartPanel: clickable transparent legend toggles series, dims label, and rescales Y bounds", function()
		Fresh()
		-- The legend works on the 30-day range: the Recommended download keeps it (the default, Light, keeps 7 days only).
		local downloadBefore = Agio.Config.Get("priceDownload")
		Agio.Config.Set("priceDownload", Agio.PriceDownload.Preset("recommended"))
		local NewWidget, ThemeStub = MakeWidgetHarness()
		local today = Agio.HistoryStore.TodayKey()
		TestPricebook.Set(TestAddonNs, { [88105] = { lowest = 1000, typical = 1200, longTerm = 5000 } })
		TestPricebookHistory.Set(TestAddonNs, {
			[88105] = {
				daily = {
					{ key = today - 2, lowest = 1000, typical = 1200 },
					{ key = today - 1, lowest = 1100, typical = 1300 },
				},
			},
		})

		local plotRef = nil
		local panel
		WithStubs({
			CreateFrame = function(kind, name, parent)
				local f = NewWidget(kind, name, parent)
				if kind == "Frame" and not plotRef and parent and parent.__kind == "Frame" then
					-- Capture the plot inside ChartWidget (its child of chart frame)
					if f.__parent and f.__parent.__parent and f.__parent.__parent ~= nil then
						-- Identified cleanly below via ChartWidget lines
					end
				end
				return f
			end,
			C_Timer = nil,
			GetItemIcon = function() return 111 end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
		}, function()
			panel = SideChart.Create(NewWidget("Frame"))
			panel:SetItem({ key = "i:88105", id = 88105, name = "Hierba", quality = 1, icon = "" })

			-- Find the legend buttons (children of the legend frame, created with CreateFrame("Button")) and the ChartWidget
			-- plot (the frame with __lines). The panel lays its content out in a scroll area, so both are searched through every
			-- descendant of the panel, not only its direct children.
			local legendBtns = {}
			local function Visit(node)
				for _, child in ipairs(node.__children or {}) do
					if child.__children and #child.__children == 3 and child.__children[1].__kind == "Button" then
						legendBtns = child.__children
					end
					if child.__lines then
						plotRef = child
					end
					Visit(child)
				end
			end
			Visit(panel)
			AssertEq(#legendBtns, 3, "three clickable legend buttons created")
			AssertTrue(plotRef ~= nil, "found ChartWidget plot")

			-- Buttons must be transparent with no backdrop/button textures (only 1 swatch texture + 1 fontstring)
			for _, b in ipairs(legendBtns) do
				AssertEq(b.__alpha, 1, "legend button starts at alpha 1")
				AssertEq(#b.__children, 2, "legend button holds only swatch texture and label (no border/bg)")
			end

			-- Measure lowest Y coordinate while longTermRef (5000) is visible (scale [~1000..5000])
			local function ActiveLines()
				local out = {}
				for _, ln in ipairs(plotRef.__lines) do
					if ln:IsShown() then out[#out + 1] = ln end
				end
				return out
			end
			local linesAll = ActiveLines()
			AssertEq(#linesAll, 3, "longTermRef + typical + lowest drawn")
			local lowestYWithRef = linesAll[3].__sy

			-- Click Histórico (3rd legend button) to hide longTerm
			legendBtns[3].__scripts.OnClick(legendBtns[3], "LeftButton")
			AssertEq(legendBtns[3]:GetAlpha(), 0.35, "hidden legend item dims to 0.35 alpha")
			AssertEq(legendBtns[1]:GetAlpha(), 1, "visible legend items keep alpha 1")

			local linesNoRef = ActiveLines()
			AssertEq(#linesNoRef, 2, "hiding Histórico removes the reference line")
			local lowestYWithoutRef = linesNoRef[2].__sy
			-- Without 5000 stretching the top bound, 1000->1300 uses the full height, so lowest (1000) vs typical (1300) rescales
			-- Specifically at i=1, lowest=1000 is near bottom padding, while typical=1200 jumps much higher on plot!
			local typicalYWithRef = linesAll[2].__ey -- typical=1300 when max=5000
			local typicalYWithoutRef = linesNoRef[1].__ey -- typical=1300 when max=1300
			AssertTrue(typicalYWithoutRef > typicalYWithRef + 50, "hiding Histórico rescales remaining series upward")
			AssertTrue(lowestYWithRef >= 0 and lowestYWithoutRef >= 0, "bounds remain valid")

			-- Click Histórico again to restore
			legendBtns[3].__scripts.OnClick(legendBtns[3], "LeftButton")
			AssertEq(legendBtns[3]:GetAlpha(), 1, "re-enabling restores alpha 1")
			AssertEq(#ActiveLines(), 3, "reference line returns")
		end)
		TestPricebook.Clear(TestAddonNs)
		TestPricebookHistory.Clear(TestAddonNs)
		Agio.Config.Set("priceDownload", downloadBefore)
	end)

	-- -------------------------------------------------------------------------
	-- 5. IsHistoryAllItems() hides "Pedir historial" row
	-- -------------------------------------------------------------------------
	Test("IsHistoryAllItems: reads all_items from active series and hides Request history button", function()
		Fresh()
		local NewWidget, ThemeStub = MakeWidgetHarness()
		local ITEM = { key = "i:88106", id = 88106, name = "Gema", quality = 2, icon = "" }

		AssertEq(PE.IsHistoryAllItems(), false, "false without pricebook_history")

		-- Active series with all_items = true
		TestPricebookHistory.Set(TestAddonNs, { [88106] = { daily = {} } }, nil, { all_items = true })
		AssertEq(PE.IsHistoryAllItems(), true, "true when active series has all_items = true")

		-- Another series with all_items = true is ignored
		TestPricebookHistory.Set(TestAddonNs, { [88106] = { daily = {} } },
			{ region = "EU", ruleset = "Normal", faction = "Alliance" }, { all_items = true })
		AssertEq(PE.IsHistoryAllItems(), false, "false for another series")

		-- Verify SideChartPanel hides requestRow/btn/status without Agio Sync or with all_items = true, and restores them
		-- when all_items = false and when Agio Sync comes back.
		local syncPresent = true
		WithStubs({
			CreateFrame = function(_, _, parent) return NewWidget("Frame", nil, parent) end,
			C_Timer = nil,
			GetItemIcon = function() return 111 end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
			{ tbl = Agio.UI, key = "ChartWidget", value = { Create = function(p) return NewWidget("Frame", nil, p) end } },
			{ tbl = Agio.Sync, key = "IsPresent", value = function() return syncPresent end },
		}, function()
			syncPresent = false
			TestPricebookHistory.Set(TestAddonNs, {}, nil, { all_items = false })
			local noSync = SideChart.Create(NewWidget("Frame"))
			noSync:SetItem(ITEM)
			local hiddenRow, hiddenBtn, hiddenStatus = noSync:GetRequestControls()
			AssertEq(hiddenRow:IsShown(), false, "requestRow hidden without Agio Sync")
			AssertEq(hiddenBtn:IsShown(), false, "requestBtn hidden without Agio Sync")
			AssertEq(hiddenStatus:IsShown(), false, "requestStatus hidden without Agio Sync")

			syncPresent = true
			TestPricebookHistory.Set(TestAddonNs, {}, nil, { all_items = true })
			local panel = SideChart.Create(NewWidget("Frame"))
			panel:SetItem(ITEM)
			local row, btn, status = panel:GetRequestControls()
			AssertEq(row:IsShown(), false, "requestRow hidden when all_items = true")
			AssertEq(btn:IsShown(), false, "requestBtn hidden when all_items = true")
			AssertEq(status:IsShown(), false, "requestStatus hidden when all_items = true")

			TestPricebookHistory.Set(TestAddonNs, {}, nil, { all_items = false })
			panel:Refresh()
			AssertEq(row:IsShown(), true, "requestRow shown again when all_items = false")
			AssertEq(btn:IsShown(), true, "requestBtn shown again when all_items = false")

			syncPresent = false
			Agio.Events.Emit(Agio.Contracts.EVENTS.SYNC_STATE_CHANGED, { present = false, reason = "no_status" })
			AssertEq(row:IsShown(), false, "requestRow hidden when Agio Sync goes away")
			AssertEq(btn:IsShown(), false, "requestBtn hidden when Agio Sync goes away")
			AssertEq(status:IsShown(), false, "requestStatus hidden when Agio Sync goes away")

			syncPresent = true
			Agio.Events.Emit(Agio.Contracts.EVENTS.SYNC_STATE_CHANGED, { present = true, reason = "fresh" })
			AssertEq(row:IsShown(), true, "requestRow back when Agio Sync returns")
			AssertEq(btn:IsShown(), true, "requestBtn back when Agio Sync returns")
		end)
		TestPricebookHistory.Clear(TestAddonNs)
	end)

	-- -------------------------------------------------------------------------
	-- 6. ChartWidget: a gap (a point with no value) breaks the curve; a lone reading is a short mark
	-- -------------------------------------------------------------------------
	Test("ChartWidget: a gap breaks the curve, no line bridges a missing point, a lone reading is a short mark", function()
		Fresh()
		local NewWidget, ThemeStub = MakeWidgetHarness()
		local plot
		local createdFrames = 0
		WithStubs({
			CreateFrame = function(_, _, parent)
				local f = NewWidget("Frame", nil, parent)
				createdFrames = createdFrames + 1
				if createdFrames == 2 then plot = f end
				return f
			end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
		}, function()
			local chart = ChartWidget.Create(NewWidget("Frame"))
			local function Shown()
				local out = {}
				for _, ln in ipairs(plot.__lines or {}) do
					if ln:IsShown() then
						out[#out + 1] = ln
					end
				end
				return out
			end

			chart:SetData({
				{ label = "a", typical = 1000 },
				{ label = "b" }, -- a gap
				{ label = "c", typical = 1100 },
				{ label = "d", typical = 1200 },
				{ label = "e" }, -- a gap
				{ label = "f", typical = 1300 },
			})
			Agio.Motion.TickForTests(2) -- the reveal of the new data has completed
			local lines = Shown()
			AssertEq(#lines, 3, "the lone reading a (a mark), the run c-d (one segment) and the lone reading f (a mark)")
			AssertTrue(lines[1].__ex <= 2, "the reading before the gap is a short mark, not a line to the point after the gap")
			AssertTrue(lines[2].__sx > 100, "the run c-d starts at its own point, after the gap")

			-- One reading is below the two-point minimum: no curve and no mark, the chart shows its empty state.
			chart:SetData({ { label = "a" }, { label = "b", typical = 1000 }, { label = "c" } })
			AssertEq(#Shown(), 0, "one reading draws nothing: the chart shows its empty state")
		end)
	end)

	-- -------------------------------------------------------------------------
	-- 7. Daily ranges (14D to 90D): every day has a historical average, the median of the daily prices of the 60 days that end
	--    on it, unless the day stores one. The real panel is drawn and the series it hands the chart is read.
	-- -------------------------------------------------------------------------
	local DAILY_ID = 88110
	local DAILY_ITEM = "i:88110"

	-- Opens the side chart on the item, picks the range and returns the series the chart was given for it.
	local function DrawnDailySeries(rangeId)
		local NewWidget, ThemeStub = MakeWidgetHarness()
		local drawn = nil
		local panel
		WithStubs({
			CreateFrame = function(_, _, parent) return NewWidget("Frame", nil, parent) end,
			C_Timer = nil,
			GetItemIcon = function() return 111 end,
		}, {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
			{ tbl = Agio.UI, key = "ChartWidget", value = { Create = function(parent)
				local w = NewWidget("Frame", nil, parent)
				w.SetData = function(_, pts) drawn = pts end
				return w
			end } },
		}, function()
			panel = SideChart.Create(NewWidget("Frame"))
			panel:SetItem({ key = DAILY_ITEM, id = DAILY_ID, name = "Hierba", quality = 1, icon = "" })
			panel:ChooseRangeForTests(rangeId)
		end)
		return drawn
	end

	-- Seeds `days` days of daily prices ending today: day i (1 is the oldest) has typical 1000 + 10 * i and lowest 900 + i.
	-- `skip` lists the day numbers with no reading (gaps); `stored` maps a day number to the longTerm the player stored for it.
	local function SeedDailyPrices(days, skip, stored)
		local today = Agio.HistoryStore.TodayKey()
		local daily = {}
		for i = 1, days do
			if not (skip and skip[i]) then
				daily[#daily + 1] = { key = today - (days - i), lowest = 900 + i, typical = 1000 + 10 * i }
			end
		end
		TestPricebookHistory.Set(TestAddonNs, { [DAILY_ID] = { daily = daily } })
		for i, hist in pairs(stored or {}) do
			H.RecordSnapshot(DAILY_ITEM, nil, nil, hist, today - (days - i))
		end
		return today
	end

	Test("Daily ranges: a stored longTerm stays, and every other day gets the 60-day median of the daily prices", function()
		Fresh()
		local before = Agio.Config.Get("priceDownload")
		Agio.Config.Set("priceDownload", Agio.PriceDownload.Preset("full"))
		local ok, err = pcall(function()
			SeedDailyPrices(30, nil, { [29] = 7777, [30] = 8888 })
			local series = DrawnDailySeries("30D")
			AssertEq(#series, 30, "30D draws the 30 days with a reading")
			for i = 1, 30 do
				AssertTrue(type(series[i].longTerm) == "number" and series[i].longTerm > 0, "day " .. i .. " has a historical average")
			end
			AssertEq(series[29].longTerm, 7777, "the stored longTerm of day 29 is kept")
			AssertEq(series[30].longTerm, 8888, "the stored longTerm of day 30 is kept")
			AssertEq(series[1].longTerm, 1010, "day 1: the median of its only price")
			AssertEq(series[2].longTerm, 1015, "day 2: the mean of its two prices, 1010 and 1020")
			AssertEq(series[15].longTerm, 1080, "day 15: the middle of its 15 prices")
			AssertEq(series[28].longTerm, 1145, "day 28: the mean of the 14th and 15th of its 28 prices")
		end)
		Agio.Config.Set("priceDownload", before)
		TestPricebookHistory.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)

	Test("Daily ranges: a day has the same average in 14D, 30D and 90D, and PriceEngine's series is not changed", function()
		Fresh()
		local before = Agio.Config.Get("priceDownload")
		Agio.Config.Set("priceDownload", Agio.PriceDownload.Preset("full"))
		local ok, err = pcall(function()
			local today = SeedDailyPrices(30, nil, { [29] = 7777 })
			local byDay = {}
			for _, rangeId in ipairs({ "14D", "30D", "90D" }) do
				for _, pt in ipairs(DrawnDailySeries(rangeId)) do
					if byDay[pt.at] == nil then
						byDay[pt.at] = pt.longTerm
					else
						AssertEq(pt.longTerm, byDay[pt.at], rangeId .. " gives the same average for day " .. pt.at)
					end
				end
			end
			AssertEq(byDay[today - 10], 1105, "day 20 is the mean of its 10th and 11th of 20 prices (same in every range)")
			AssertEq(byDay[today], 1155, "day 30 is the mean of the 15th and 16th of its 30 prices")
			AssertEq(byDay[today - 1], 7777, "the stored longTerm of day 29 is kept in every range")

			local source = PE.GetSeries(DAILY_ITEM, "30D")
			AssertEq(source[1].longTerm, nil, "PriceEngine keeps no average for a day without a stored one")
			AssertEq(source[29].longTerm, 7777, "PriceEngine keeps the stored longTerm")
		end)
		Agio.Config.Set("priceDownload", before)
		TestPricebookHistory.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)

	Test("Daily ranges: with nothing stored, every day of the range gets its median", function()
		Fresh()
		local before = Agio.Config.Get("priceDownload")
		Agio.Config.Set("priceDownload", Agio.PriceDownload.Preset("full"))
		local ok, err = pcall(function()
			SeedDailyPrices(30, nil, nil)
			local series = DrawnDailySeries("30D")
			AssertEq(#series, 30, "30D draws the 30 days with a reading")
			for i = 1, 30 do
				AssertTrue(type(series[i].longTerm) == "number", "day " .. i .. " has a historical average")
			end
			AssertEq(series[1].longTerm, 1010, "day 1: the median of its only price")
			AssertEq(series[30].longTerm, 1155, "day 30: the mean of the 15th and 16th of its 30 prices")
		end)
		Agio.Config.Set("priceDownload", before)
		TestPricebookHistory.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)

	Test("Daily ranges: a gap is no point and no zero; the median uses only the days with a price in the window", function()
		Fresh()
		local before = Agio.Config.Get("priceDownload")
		Agio.Config.Set("priceDownload", Agio.PriceDownload.Preset("full"))
		local ok, err = pcall(function()
			-- Days 11 to 13 and 21 to 30 have no reading: 17 days are drawn, the gaps are not points.
			local today = SeedDailyPrices(30, { [11] = true, [12] = true, [13] = true,
				[21] = true, [22] = true, [23] = true, [24] = true, [25] = true,
				[26] = true, [27] = true, [28] = true, [29] = true, [30] = true }, nil)
			local series = DrawnDailySeries("30D")
			AssertEq(#series, 17, "30D draws only the 17 days with a reading")
			local byDay = {}
			for _, pt in ipairs(series) do
				byDay[pt.at] = pt
			end
			AssertEq(byDay[today - 19], nil, "day 11 is a gap: no point")
			-- Day 14 window: days 1-10 and 14 (11 prices), the 6th is 1060.
			AssertEq(byDay[today - 16].longTerm, 1060, "day 14: the median of the 11 days with a price up to it")
			-- Day 20 window: days 1-10 and 14-20 (17 prices), the 9th is 1090.
			AssertEq(byDay[today - 10].longTerm, 1090, "day 20: the median of the 17 days with a price in its window")
		end)
		Agio.Config.Set("priceDownload", before)
		TestPricebookHistory.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)
end
